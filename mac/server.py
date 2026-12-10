"""Serve bilingual subtitles from a Mac on the local network (Python 3.9+)."""
import argparse
from contextlib import ExitStack, closing
import errno
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import secrets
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

from browser_input import BrowserInput

HERE = Path(__file__).resolve().parent
BASE_LIBRARIES = ("radio", "music", "npc")
LIBRARIES = ("radio", "music", "npc", "police")
WEB = HERE / "web"


def detect_lan_ipv4():
    """Return the active local network IPv4 address without sending network traffic."""
    for target in (("192.0.2.1", 80), ("10.255.255.255", 1)):
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
                s.connect(target)
                ip = s.getsockname()[0]
                if ip and not ip.startswith("127."):
                    return ip
        except OSError:
            continue
    return None


def bind_server(bind_host, port, strict_port=False):
    """Bind SubtitleServer on port, falling back up to +10 ports on EADDRINUSE."""
    limit = 1 if (strict_port or port == 0) else 11
    last_err = None
    for offset in range(limit):
        candidate = port + offset
        try:
            server = SubtitleServer((bind_host, candidate), Handler)
            if offset > 0:
                print(f"端口 {port} 已被占用，已自动改用端口 {candidate}。", flush=True)
            return server
        except OSError as err:
            last_err = err
            if err.errno != errno.EADDRINUSE or offset == limit - 1:
                raise
    raise last_err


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
            if self.state["status"] == "transcribing" and age > 5:
                return self.version, -1, blank("listening")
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
    input = None
    speech = None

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

    def do_POST(self):
        source = self.server.input
        if not source or not secrets.compare_digest(self.headers.get("Authorization", ""), "Bearer " + source.token):
            self.send_error(403)
            return
        try:
            action = urlsplit(self.path).path
            length = int(self.headers.get("Content-Length", "0"))
            if action == "/input/start" and length == 0:
                rate_header = self.headers.get("X-Sample-Rate")
                sample_rate = int(rate_header) if rate_header else 48000
                rec = source.start(sample_rate=sample_rate)
                body = json.dumps({"session": rec.id, "channels": rec.channels, "sample_rate": rec.sample_rate}).encode()
            else:
                rec = source.current
                if rec is None or self.headers.get("X-Session") != rec.id:
                    raise ValueError("请重新开始收音")
                if action == "/input/stop" and length == 0:
                    rec.close()
                elif action == "/input/pcm" and 0 < length <= 48000 and length % (rec.channels * 2) == 0:
                    data = self.rfile.read(length)
                    if len(data) != length:
                        raise ValueError("音频数据不完整")
                    rec.append(int(self.headers.get("X-Sequence", "-1")), data)
                else:
                    raise ValueError("音频请求无效")
                body = b""
            code = 200
        except (ValueError, OSError) as err:
            body, code = str(err).encode(), 409
        self.send_response(code)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = urlsplit(self.path).path
        if path in ("/events", "/speech-events"):
            stream = self.server.feed if path == "/events" else self.server.speech
            if stream is None:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            version, epoch = -1, -1
            self.connection.settimeout(10)
            try:
                while True:
                    version, epoch, state = stream.next(version, epoch)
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
        if self.server.input and path in ("/input", "/input/", "/input/control.js", "/input/pcm.js"):
            name = path.rsplit("/", 1)[-1] if path.endswith(".js") else "index.html"
            f = HERE / "input" / name
        else:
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


class SpeechTimeline:
    """Publish ASR only after the library engine has examined the same audio."""
    def __init__(self, feed, speech=None, translator=None):
        self.feed = feed
        self.speech = speech
        self.translator = translator
        self.lock = threading.Lock()
        self.time = 0.0
        self.last_locked = -1.0
        self.pending = None
        self._seq = 0

    def caption(self, start, end, text):
        cleaned = text.strip()
        with self.lock:
            if self.speech is not None and cleaned:
                self.speech.publish(dict(blank("transcribing"), src=cleaned, zh=""))
            self.pending = (start, end, cleaned)
            self._flush()

    def advance(self, event):
        with self.lock:
            self.time = event["time"]
            if event["locked"]:
                self.last_locked = self.time
            self._flush()

    def _translate_async(self, seq, src):
        zh = self.translator.translate(src)
        if not zh:
            return
        with self.lock:
            if seq != self._seq:
                return
            if self.feed.state.get("status") == "transcribing" and self.feed.state.get("src") == src:
                self.feed.publish(dict(blank("transcribing"), src=src, zh=zh))

    def _flush(self):
        if not self.pending:
            return
        start, end, text = self.pending
        if self.time + 0.001 < end:
            return
        self.pending = None
        if start >= self.last_locked and self.time - end <= 15 and text:
            self._seq += 1
            seq = self._seq
            self.feed.publish(dict(blank("transcribing"), src=text, zh=""))
            if self.translator is not None:
                threading.Thread(
                    target=self._translate_async,
                    args=(seq, text),
                    name="live-translate",
                    daemon=True,
                ).start()


def available_libraries(packs):
    libs = list(BASE_LIBRARIES)
    if (packs / "police" / "fp_index.bin").is_file() and (packs / "police" / "subtitles.sqlite").is_file():
        libs.append("police")
    return libs


def run_audio(args, feed, recording=None, speech=None, translator=None):
    with ExitStack() as stack:
        dbs = {}
        for lib in available_libraries(args.packs):
            uri = (args.packs / lib / "subtitles.sqlite").resolve().as_uri() + "?mode=ro"
            dbs[lib] = stack.enter_context(closing(sqlite3.connect(uri, uri=True)))
        sample_rate = recording.sample_rate if recording else 48000
        cmd = [str(args.engine), str(args.packs), str(sample_rate), str(args.channels)]
        if args.police_fft and "police" in dbs:
            cmd.append("--police-fft")
        engine = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        stack.callback(engine.stdin.close)
        stack.callback(engine.stdout.close)
        stack.callback(stop_child, engine)
        first = engine.stdout.readline()
        if not first or not json.loads(first).get("ready"):
            raise RuntimeError("字幕识别引擎启动失败，请检查终端诊断和资源版本。")
        timeline = SpeechTimeline(feed, speech, translator=translator)
        worker = None
        if args.asr_model:
            from asr import SpeechFallback
            worker = SpeechFallback(model=args.asr_model, channels=args.channels, on_caption=timeline.caption,
                                    executable=args.whisper_cli, language=args.asr_language, rate=sample_rate)
            stack.callback(worker.close)
        capture = None
        stream = None
        if recording:
            stream = recording
            stack.callback(recording.close)
        elif args.pcm_stdin:
            stream = sys.stdin.buffer
        elif args.app_audio:
            capture_cmd = [str(HERE / "build" / "AppAudio"), args.app_audio]
        else:
            source = (["-re", "-i", str(args.file)] if args.file else
                      ["-f", "avfoundation", "-i", ":" + args.device])
            capture_cmd = [args.ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error", *source,
                           "-map", "0:a:0", "-ar", "48000", "-ac", str(args.channels), "-f", "s16le", "pipe:1"]
        if stream is None:
            capture = subprocess.Popen(capture_cmd, stdout=subprocess.PIPE if worker else engine.stdin)
            if worker:
                stream = capture.stdout
                stack.callback(stream.close)
            stack.callback(stop_child, capture)
        pump_errors = []
        if stream is None:
            engine.stdin.close()
        else:
            def pump():
                try:
                    while True:
                        block = stream.read(4800 * args.channels * 2)
                        if not block:
                            break
                        engine.stdin.write(block)
                        engine.stdin.flush()
                        if worker:
                            worker.push(block)
                except (OSError, ValueError, RuntimeError) as err:
                    pump_errors.append(err)
                finally:
                    try:
                        engine.stdin.close()
                    except OSError:
                        pass
            feeder = threading.Thread(target=pump, daemon=True)
            feeder.start()
        feed.publish(blank("listening"))
        last_key = None
        warned = False
        last_level_emit = 0.0
        for line in engine.stdout:
            event = json.loads(line)
            if getattr(args, "emit_level", False) and "level_db" in event:
                now_mono = time.monotonic()
                if now_mono - last_level_emit >= 0.25:
                    last_level_emit = now_mono
                    print(f"LEVEL {float(event['level_db']):.1f}", flush=True)
            if not event["locked"]:
                if worker and worker.error and not warned:
                    feed.publish(blank("listening", "通用语音转写已停止，请检查主机日志。字幕库仍在监听。"))
                    warned = True
                elif last_key is not None:
                    feed.publish(blank("listening"))
                last_key = None
                timeline.advance(event)
                continue
            timeline.advance(event)
            lib, track = key = (event["lib"], event["track"])
            if lib not in dbs:
                continue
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
        if stream is not None:
            feeder.join(timeout=1)
        if pump_errors:
            raise RuntimeError(f"音频流中断：{pump_errors[0]}")
        if worker:
            worker.finish()
            if feed.state["status"] == "transcribing":
                time.sleep(max(0, 3 - (time.monotonic() - feed.updated)))
        if capture and (capture.wait(timeout=3) or not args.file):
            raise RuntimeError("音频输入已中断，请检查输入设备、权限或音频文件后重新启动。")


def main():
    parser = argparse.ArgumentParser(description="Mac 局域网四库字幕")
    parser.add_argument("--packs", type=Path, default=HERE.parent / "resources" / "mac")
    parser.add_argument("--engine", type=Path, default=HERE / "build" / "recognize")
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--browser-input", action="store_true", help="在宿主浏览器中授权麦克风")
    source.add_argument("--pcm-stdin", action="store_true", help="从标准输入读取 48 kHz PCM16LE")
    source.add_argument("--file", type=Path, help="实时回放本地音视频作为识别输入")
    source.add_argument("--app-audio", metavar="BUNDLE_ID", help="采集正在运行的 Mac 应用声音（macOS 13+）")
    source.add_argument("--device", default="default", help="Mac 输入设备名称或编号")
    parser.add_argument("--asr-model", type=Path, help="启用库外人声转写所用的 whisper.cpp 模型")
    parser.add_argument("--whisper-cli", default="whisper-cli", help="whisper.cpp 可执行程序（支持 whisper-server / whisper-cli）")
    parser.add_argument("--asr-language", default="auto", help="语种代码，默认自动识别")
    parser.add_argument("--translate-url", default="", help="可选：OpenAI 兼容翻译接口地址")
    parser.add_argument("--translate-model", default="", help="可选：翻译模型名称")
    parser.add_argument("--translate-key", default="", help="可选：翻译 API Key（建议用 SUBTITLE_TRANSLATE_KEY 环境变量）")
    parser.add_argument("--channels", type=int, choices=range(1, 5), default=2)
    parser.add_argument("--police-fft", action="store_true", help="启用 Mac 警台 FFT 复核")
    parser.add_argument("--emit-level", action="store_true", help="定期输出实时音量供图形界面展示")
    parser.add_argument("--bind", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--strict-port", action="store_true", help="端口被占用时不自动切换端口")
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
    if not (args.app_audio or args.pcm_stdin or args.browser_input) and not args.ffmpeg:
        parser.error("请先安装 ffmpeg（brew install ffmpeg）")
    if not args.engine.is_file():
        parser.error("请通过 mac/start.command 构建并启动")
    if args.file and not args.file.is_file():
        parser.error("找不到音频文件")
    if args.asr_model and (not args.asr_model.is_file() or not shutil.which(args.whisper_cli)):
        parser.error("转写需要可读的 whisper.cpp 模型和 whisper-cli / whisper-server 可执行程序")
    translator = None
    if args.translate_url and args.translate_model:
        from translator import LiveTranslator
        key = args.translate_key or os.environ.get("SUBTITLE_TRANSLATE_KEY", "")
        translator = LiveTranslator(args.translate_url, args.translate_model, api_key=key)
    feed = Feed()
    with bind_server(args.bind, args.port, strict_port=args.strict_port) as http:
        http.feed = feed
        http.speech = Feed()
        speech_idle = blank("listening", "等待人声" if args.asr_model else "主机未启用通用人声转写")
        http.speech.publish(speech_idle)
        if args.cert:
            tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            tls.load_cert_chain(args.cert, args.key)
            http.tls = tls
        proto = "https" if args.cert else "http"
        host = args.bind
        secondary_host = None
        if host == "0.0.0.0":
            try:
                local_host = subprocess.check_output(["scutil", "--get", "LocalHostName"], text=True).strip() + ".local"
            except (OSError, subprocess.CalledProcessError):
                local_host = socket.gethostname()
            if args.browser_input and sys.platform.startswith("linux"):
                host = "<运行 Docker 的电脑局域网 IP>"
            else:
                lan_ip = detect_lan_ipv4()
                if lan_ip:
                    host = lan_ip
                    if local_host and local_host != lan_ip:
                        secondary_host = local_host
                else:
                    host = local_host
        print(f"同一局域网打开 {proto}://{host}:{http.server_port}/", flush=True)
        if secondary_host:
            print(f"备用局域网地址 {proto}://{secondary_host}:{http.server_port}/", flush=True)
        serving = threading.Thread(target=http.serve_forever, daemon=True)
        serving.start()
        try:
            if args.browser_input:
                http.input = BrowserInput(args.channels)
                print(f"在主机浏览器开始收音：{proto}://localhost:{http.server_port}/input#{http.input.token}", flush=True)
                while True:
                    feed.publish(blank("listening", "等待主机浏览器开始收音"))
                    recording = http.input.wait()
                    try:
                        run_audio(args, feed, recording, http.speech, translator=translator)
                    finally:
                        http.input.release(recording)
                        http.speech.publish(speech_idle)
            run_audio(args, feed, speech=http.speech, translator=translator)
            http.speech.publish(blank("ended", "收音已结束"))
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
