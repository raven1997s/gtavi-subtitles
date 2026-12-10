"""Bounded, local speech transcription for audio outside the reference libraries."""
import collections
import io
import json
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
from urllib.error import URLError
from urllib.request import ProxyHandler, Request, build_opener
import uuid
import wave


_open_local = build_opener(ProxyHandler({})).open


def _free_local_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def _encode_wav_bytes(channels, rate, pcm):
    buf = io.BytesIO()
    with wave.open(buf, "wb") as f:
        f.setparams((channels, 2, rate, 0, "NONE", "not compressed"))
        f.writeframes(pcm)
    return buf.getvalue()


def _extract_caption_text(payload):
    if not isinstance(payload, dict):
        return ""
    if isinstance(payload.get("transcription"), list):
        words = []
        for s in payload["transcription"]:
            text = str(s.get("text", "")).strip()
            if text and text != "[BLANK_AUDIO]" and any(c.isalnum() for c in text):
                words.append(text)
        return " ".join(words)
    text = str(payload.get("text", "")).strip()
    if text and text != "[BLANK_AUDIO]" and any(c.isalnum() for c in text):
        return text
    return ""


class SpeechFallback:
    """One producer feeds interleaved S16LE. Callback times are audio seconds."""

    RATE = 48000
    MAX_BLOCKS = 140        # Cap a continuous utterance at seven seconds.
    QUIET_BLOCKS = 10

    def __init__(self, model, channels, on_caption, executable="whisper-cli", language="auto", rate=48000):
        self.model = Path(model).expanduser().resolve()
        with self.model.open("rb") as f:
            if f.read(4) != b"lmgg":
                raise ValueError(f"Whisper 模型格式无法识别：{self.model}")
        self.executable = shutil.which(executable or "whisper-cli")
        if not self.executable:
            raise ValueError("找不到 whisper-cli / whisper-server，请安装 whisper.cpp 或关闭通用语音字幕。")
        if channels not in (1, 2, 3, 4):
            raise ValueError("通用语音字幕需要 1 至 4 个声道")
        if not (8000 <= int(rate) <= 192000):
            raise ValueError("不支持的转写采样率")
        self.rate = int(rate)
        self.block_frames = max(1, self.rate // 20)  # 50 ms
        self.channels = channels
        self.on_caption = on_caption
        self.language = language
        self.server_mode = "whisper-server" in Path(self.executable).name.lower()
        self._server_proc = None
        self._server_port = None
        self._remainder = bytearray()
        self._frames = 0
        self._pre = collections.deque(maxlen=3)  # Preserve quiet word onsets.
        self._clip = bytearray()
        self._start = 0
        self._quiet = 0
        self._changed = threading.Condition()
        self._pending = None
        self._finished = False
        self._cancelled = False
        self._child = None
        self.error = None
        self.dropped = 0
        self._thread = threading.Thread(target=self._worker, name="speech-fallback", daemon=True)
        self._thread.start()

    def push(self, data):
        if self.error or self._finished or self._cancelled:
            return
        self._remainder.extend(data)
        size = self.block_frames * self.channels * 2
        used = len(self._remainder) // size * size
        for i in range(0, used, size):
            self._block(self._remainder[i:i + size])
        del self._remainder[:used]

    def _block(self, data):
        start = self._frames
        self._frames += len(data) // (self.channels * 2)
        # Skip digital silence before invoking the model. The optional Silero model
        # and Whisper's no-speech gate handle non-quiet background audio.
        samples = memoryview(data).cast("h")[::17]
        active = bool(samples) and (max(samples) - min(samples) >= 64)
        if not self._clip:
            if not active:
                self._pre.append(data)
                return
            self._clip.extend(b"".join(self._pre))
            self._pre.clear()
            self._start = start - len(self._clip) // (self.channels * 2)
        self._clip.extend(data)
        self._quiet = 0 if active else self._quiet + 1
        if self._quiet >= self.QUIET_BLOCKS or self._frames - self._start >= self.MAX_BLOCKS * self.block_frames:
            self._submit()

    def _submit(self):
        if self._clip:
            with self._changed:
                if self._pending is not None:
                    self.dropped += 1
                    if self.dropped == 1:
                        print("语音转写跟不上输入，已跳过积压片段以恢复实时显示。", file=sys.stderr)
                self._pending = (self._start / self.rate, self._frames / self.rate, self._clip)
                self._changed.notify()
            self._clip = bytearray()
        self._quiet = 0

    def _ensure_server(self):
        if self._server_proc is not None and self._server_proc.poll() is None:
            return
        port = _free_local_port()
        cmd = [
            self.executable, "-m", str(self.model), "-l", self.language,
            "-t", "2", "-bs", "1", "-bo", "1", "-sns",
            "--host", "127.0.0.1", "--port", str(port),
        ]
        vad = self.model.with_name("ggml-silero-v6.2.0.bin")
        if vad.is_file():
            cmd.extend(("--vad", "-vm", str(vad)))
        with self._changed:
            if self._cancelled:
                return
            proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
            self._server_proc = proc
            self._server_port = port
        error_tail = collections.deque(maxlen=2)

        def read_errors():
            # Drain inference logs continuously while keeping only a short diagnostic tail.
            with proc.stderr:
                while chunk := proc.stderr.read1(4096):
                    error_tail.append(chunk)

        reader = threading.Thread(target=read_errors, name="whisper-stderr", daemon=True)
        reader.start()
        deadline = time.monotonic() + 20.0
        while time.monotonic() < deadline:
            if self._cancelled:
                return
            if proc.poll() is not None:
                reader.join(timeout=1)
                err = b"".join(tuple(error_tail)).decode(errors="replace").strip()[-800:]
                raise RuntimeError(err or "whisper-server 启动失败")
            try:
                with _open_local(f"http://127.0.0.1:{port}/", timeout=0.5) as resp:
                    if resp.status < 500:
                        return
            except (OSError, URLError):
                time.sleep(0.1)
        raise RuntimeError("whisper-server 启动超时")

    def _decode_server(self, start, end, pcm):
        self._ensure_server()
        if self._cancelled:
            return
        wav_bytes = _encode_wav_bytes(self.channels, self.rate, pcm)
        boundary = f"----gamesub-{uuid.uuid4().hex}"
        body = (
            f"--{boundary}\r\n"
            f'Content-Disposition: form-data; name="file"; filename="speech.wav"\r\n'
            f"Content-Type: audio/wav\r\n\r\n"
        ).encode("utf-8") + wav_bytes + (
            f"\r\n--{boundary}\r\n"
            f'Content-Disposition: form-data; name="response_format"\r\n\r\njson\r\n'
            f"--{boundary}--\r\n"
        ).encode("utf-8")
        req = Request(
            f"http://127.0.0.1:{self._server_port}/inference",
            data=body,
            headers={"Content-Type": f"multipart/form-data; boundary={boundary}"},
            method="POST",
        )
        try:
            with _open_local(req, timeout=45) as resp:
                payload = json.loads(resp.read().decode("utf-8", errors="replace"))
        except (OSError, URLError, ValueError) as exc:
            if self._cancelled:
                return
            raise RuntimeError(f"whisper-server 推理失败：{exc}") from exc
        text = _extract_caption_text(payload)
        if text:
            self.on_caption(start, end, text)

    def _decode(self, start, end, pcm, directory):
        if self.server_mode:
            self._decode_server(start, end, pcm)
            return
        wav = directory / "speech.wav"
        prefix = directory / "result"
        result = prefix.with_suffix(".json")
        with wave.open(str(wav), "wb") as f:
            f.setparams((self.channels, 2, self.rate, 0, "NONE", "not compressed"))
            f.writeframes(pcm)
        cmd = [self.executable, "-m", str(self.model), "-l", self.language, "-t", "2",
               "-bs", "1", "-bo", "1", "-sns", "-np", "-oj", "-of", str(prefix), "-f", str(wav)]
        vad = self.model.with_name("ggml-silero-v6.2.0.bin")
        if vad.is_file():
            cmd.extend(("--vad", "-vm", str(vad)))
        with self._changed:
            if self._cancelled:
                return
            self._child = child = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        try:
            _, stderr = child.communicate(timeout=45)
        except subprocess.TimeoutExpired:
            child.kill()
            child.communicate()
            raise RuntimeError("Whisper 单段转写超时")
        finally:
            with self._changed:
                self._child = None
        if self._cancelled:
            return
        if child.returncode or not result.is_file():
            raise RuntimeError(stderr.decode(errors="replace").strip()[-800:] or "Whisper 未生成字幕文件")
        payload = json.loads(result.read_text(encoding="utf-8"))
        text = _extract_caption_text(payload)
        if text:
            # Use the consumed interval, including its pauses, so the caller can
            # discard an utterance that overlapped an authoritative track.
            self.on_caption(start, end, text)

    def _stop_server(self):
        with self._changed:
            proc = self._server_proc
            self._server_proc = None
            self._server_port = None
        if proc is not None and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()

    def _worker(self):
        try:
            while True:
                with self._changed:
                    self._changed.wait_for(lambda: self._pending or self._finished or self._cancelled)
                    if self._cancelled or self._pending is None:
                        return
                    job, self._pending = self._pending, None
                with tempfile.TemporaryDirectory(prefix="gamesub-speech-") as tmp:
                    self._decode(*job, Path(tmp))
        except Exception as e:
            self.error = str(e)
            print(f"通用语音字幕已停止：{e}", file=sys.stderr)
        finally:
            self._stop_server()

    def finish(self):
        """Flush the last file/stream utterance; no more producer calls after EOF."""
        if not self._finished and not self._cancelled and not self.error:
            if len(self._remainder) % (2 * self.channels):
                raise ValueError("不完整的 PCM 采样帧")
            if self._remainder:
                self._block(self._remainder)
            self._submit()
        with self._changed:
            self._finished = True
            self._changed.notify()
        self._thread.join()

    def close(self):
        """Cancel queued captions, terminate active inference and remove temporary audio."""
        with self._changed:
            self._cancelled = True
            self._pending = None
            if self._child is not None:
                self._child.kill()
            if self._server_proc is not None:
                self._server_proc.terminate()
            self._changed.notify()
        self._thread.join()
