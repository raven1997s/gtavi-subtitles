"""Serve bilingual subtitles from a Mac on the local network (Python 3.9+)."""
import argparse
from contextlib import ExitStack, closing
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import shutil
import signal
import socket
import sqlite3
import ssl
import subprocess
import sys
import threading
import time
from urllib.parse import urlsplit

HERE = Path(__file__).resolve().parent
LIBRARIES = ("radio", "music", "npc", "police")
WEB = HERE / "web"


def read_track(db, library, number):
    canon = library == "police" and any(
        row[1] == "canon_id" for row in db.execute("PRAGMA table_info(tracks)")
    )
    if canon:
        row = db.execute("SELECT canon_id FROM tracks WHERE n=?", (number,)).fetchone()
        title, key = "警用电台", "canon_id"
        cue_id = row[0] if row else None
    else:
        row = db.execute("SELECT title FROM tracks WHERE n=?", (number,)).fetchone()
        title, key, cue_id = (row[0] if row else ""), "n", number
    if row is None:
        return "", []
    records = db.execute(f"SELECT a,b,src,zh,speaker FROM cue WHERE {key}=? ORDER BY a", (cue_id,))
    return title or "", [dict(zip(("a", "b", "src", "zh", "speaker"), (a, b, src or "", zh or "", sp or "")))
                          for a, b, src, zh, sp in records]


def blank(status, message=""):
    return dict(status=status, lib="", track=0, title="", pos=0, cues=[], message=message)


class Feed:
    """Keep the latest timeline. A slow or reconnecting screen gets a fresh snapshot."""
    def __init__(self):
        self.changed = threading.Condition()
        self.version = 0
        self.epoch = 0
        self.state = blank("listening", "正在加载四个资源库")
        self.updated = time.monotonic()

    def publish(self, state):
        with self.changed:
            if (state["lib"], state["track"]) != (self.state["lib"], self.state["track"]):
                self.epoch += 1
            self.state = state
            self.updated = time.monotonic()
            self.version += 1
            self.changed.notify_all()

    def next(self, version, epoch):
        with self.changed:
            self.changed.wait_for(lambda: self.version != version, timeout=1.0)
            age = time.monotonic() - self.updated
            if self.state["status"] == "locked" and age > 2:
                return self.version, -1, blank("listening", "等待主机音频")
            if version == self.version:
                return version, epoch, None
            state = dict(self.state)
            if state["status"] == "locked":
                state["pos"] += age
            if epoch == self.epoch:
                state.pop("cues")
            return self.version, self.epoch, state


class SubtitleServer(ThreadingHTTPServer):
    tls = None

    def finish_request(self, request, address):
        request.settimeout(10)
        if self.tls:
            try:
                with self.tls.wrap_socket(request, server_side=True) as connection:
                    super().finish_request(connection, address)
            except (ssl.SSLError, TimeoutError, ConnectionError):
                return
        else:
            super().finish_request(request, address)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        path = urlsplit(self.path).path
        if path == "/events":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            version, epoch = -1, -1
            self.connection.settimeout(10)
            try:
                while True:
                    version, epoch, state = self.server.feed.next(version, epoch)
                    if state is None:
                        body = b": heartbeat\n\n"
                    else:
                        data = json.dumps(state, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
                        body = ("event: state\ndata: " + data + "\n\n").encode()
                    self.wfile.write(body)
                    self.wfile.flush()
            except (OSError, TimeoutError):
                return
        name = "index.html" if path == "/" else path[1:]
        media = {".html": "text/html; charset=utf-8", ".css": "text/css", ".js": "text/javascript",
                 ".webmanifest": "application/manifest+json", ".png": "image/png", ".svg": "image/svg+xml"}
        f = WEB / name
        if "/" in name or f.suffix not in media or not f.is_file() or f.is_symlink():
            self.send_error(404)
            return
        body = f.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", media[f.suffix])
        self.send_header("Cache-Control", "no-cache")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def stop_child(child):
    if child.poll() is None:
        child.terminate()
        try:
            child.wait(timeout=3)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()


def run_audio(args, feed):
    with ExitStack() as stack:
        dbs = {}
        for lib in LIBRARIES:
            uri = (args.packs / lib / "subtitles.sqlite").resolve().as_uri() + "?mode=ro"
            dbs[lib] = stack.enter_context(closing(sqlite3.connect(uri, uri=True)))
        cmd = [str(args.engine), str(args.packs), "48000", str(args.channels)]
        if args.police_fft:
            cmd.append("--police-fft")
        engine = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        stack.callback(stop_child, engine)
        stack.callback(engine.stdin.close)
        stack.callback(engine.stdout.close)
        first = engine.stdout.readline()
        if not first or not json.loads(first).get("ready"):
            raise RuntimeError("四库引擎启动失败，请检查终端诊断和资源版本。")
        if args.app_audio:
            capture_cmd = [str(HERE / "build" / "AppAudio"), args.app_audio]
        else:
            source = (["-re", "-i", str(args.file)] if args.file else
                      ["-f", "avfoundation", "-i", ":" + args.device])
            capture_cmd = [args.ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error", *source,
                           "-map", "0:a:0", "-ar", "48000", "-ac", str(args.channels), "-f", "s16le", "pipe:1"]
        capture = subprocess.Popen(capture_cmd, stdout=engine.stdin)
        stack.callback(stop_child, capture)
        engine.stdin.close()
        feed.publish(blank("listening"))
        last_key = None
        for line in engine.stdout:
            event = json.loads(line)
            if not event["locked"]:
                if last_key is not None:
                    feed.publish(blank("listening"))
                last_key = None
                continue
            lib, track = key = (event["lib"], event["track"])
            received = time.monotonic()
            if key != last_key:
                title, cues = read_track(dbs[lib], lib, track)
                last_key = key
            # The engine position belongs to the end of the input window, before matching.
            position = event["pos"] + (event["time"] - event["pos_time"]) + event["match_ms"] / 1000
            position += time.monotonic() - received
            feed.publish(dict(status="locked", lib=lib, track=track, pos=position,
                              title=title, cues=cues))
        if engine.wait() != 0:
            raise RuntimeError("识别引擎异常退出，请查看上方诊断。")
        if capture.wait(timeout=3) or not args.file:
            raise RuntimeError("音频输入已中断，请检查输入设备、权限或音频文件后重新启动。")


def main():
    parser = argparse.ArgumentParser(description="Mac 局域网四库字幕")
    parser.add_argument("--packs", type=Path, default=HERE.parent / "resources" / "mac")
    parser.add_argument("--engine", type=Path, default=HERE / "build" / "recognize")
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--file", type=Path, help="实时回放本地音视频作为识别输入")
    source.add_argument("--app-audio", metavar="BUNDLE_ID", help="采集正在运行的 Mac 应用声音（macOS 13+）")
    source.add_argument("--device", default="default", help="Mac 输入设备名称或编号")
    parser.add_argument("--channels", type=int, choices=range(1, 5), default=2)
    parser.add_argument("--police-fft", action="store_true", help="启用 Mac 警台 FFT 复核")
    parser.add_argument("--bind", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--cert", type=Path)
    parser.add_argument("--key", type=Path)
    args = parser.parse_args()
    if bool(args.cert) != bool(args.key):
        parser.error("--cert 和 --key 需要同时提供")
    args.ffmpeg = shutil.which("ffmpeg")
    if args.app_audio and args.channels != 2:
        parser.error("应用音频采集使用双声道，请使用 --channels 2")
    if args.app_audio and not (HERE / "build" / "AppAudio").is_file():
        parser.error("请用 mac/start.command --app-audio 构建并启动")
    if not args.app_audio and not args.ffmpeg:
        parser.error("请先安装 ffmpeg（brew install ffmpeg）")
    if not args.engine.is_file():
        parser.error("请通过 mac/start.command 构建并启动")
    if args.file and not args.file.is_file():
        parser.error("找不到音频文件")
    feed = Feed()
    with SubtitleServer((args.bind, args.port), Handler) as http:
        http.feed = feed
        if args.cert:
            tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            tls.load_cert_chain(args.cert, args.key)
            http.tls = tls
        host = args.bind
        if host == "0.0.0.0":
            try:
                host = subprocess.check_output(["scutil", "--get", "LocalHostName"], text=True).strip() + ".local"
            except (OSError, subprocess.CalledProcessError):
                host = socket.gethostname()
        print(f"同一局域网打开 {'https' if args.cert else 'http'}://{host}:{http.server_port}/", flush=True)
        serving = threading.Thread(target=http.serve_forever, daemon=True)
        serving.start()
        try:
            run_audio(args, feed)
            feed.publish(blank("ended", "回放结束"))
            print("回放结束，按 Ctrl+C 关闭服务。", flush=True)
            serving.join()
        except (RuntimeError, OSError, ValueError, sqlite3.Error, subprocess.SubprocessError) as err:
            feed.publish(blank("error", str(err)))
            print(err, file=sys.stderr)
            return 1
        finally:
            http.shutdown()
            serving.join()


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        pass
