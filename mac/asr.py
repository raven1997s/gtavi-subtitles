"""Bounded, local speech transcription for audio outside the reference libraries."""
import collections
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import wave


class SpeechFallback:
    """One producer feeds 48 kHz interleaved S16LE. Callback times are audio seconds."""

    RATE = 48000
    BLOCK = RATE // 20       # 50 ms
    MAX_BLOCKS = 140        # Cap a continuous utterance at seven seconds.
    QUIET_BLOCKS = 10

    def __init__(self, model, channels, on_caption, executable="whisper-cli", language="auto"):
        self.model = Path(model).expanduser().resolve()
        with self.model.open("rb") as f:
            if f.read(4) != b"lmgg":
                raise ValueError(f"Whisper 模型格式无法识别：{self.model}")
        self.executable = shutil.which(executable or "whisper-cli")
        if not self.executable:
            raise ValueError("找不到 whisper-cli，请安装 whisper.cpp 或关闭通用语音字幕。")
        if channels not in (1, 2, 3, 4):
            raise ValueError("通用语音字幕需要 1 至 4 个声道")
        self.channels = channels
        self.on_caption = on_caption
        self.language = language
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
        size = self.BLOCK * self.channels * 2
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
        active = max(samples) - min(samples) >= 64
        if not self._clip:
            if not active:
                self._pre.append(data)
                return
            self._clip.extend(b"".join(self._pre))
            self._pre.clear()
            self._start = start - len(self._clip) // (self.channels * 2)
        self._clip.extend(data)
        self._quiet = 0 if active else self._quiet + 1
        if self._quiet >= self.QUIET_BLOCKS or self._frames - self._start >= self.MAX_BLOCKS * self.BLOCK:
            self._submit()

    def _submit(self):
        if self._clip:
            with self._changed:
                if self._pending is not None:
                    self.dropped += 1
                    if self.dropped == 1:
                        print("语音转写跟不上输入，已跳过积压片段以恢复实时显示。", file=sys.stderr)
                self._pending = (self._start / self.RATE, self._frames / self.RATE, self._clip)
                self._changed.notify()
            self._clip = bytearray()
        self._quiet = 0

    def _decode(self, start, end, pcm, directory):
        wav = directory / "speech.wav"
        prefix = directory / "result"
        result = prefix.with_suffix(".json")
        with wave.open(str(wav), "wb") as f:
            f.setparams((self.channels, 2, self.RATE, 0, "NONE", "not compressed"))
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
        segments = json.loads(result.read_text(encoding="utf-8"))["transcription"]
        words = []
        for s in segments:
            text = s["text"].strip()
            if text and text != "[BLANK_AUDIO]" and any(c.isalnum() for c in text):
                words.append(text)
        if words:
            # Use the consumed interval, including its pauses, so the caller can
            # discard an utterance that overlapped an authoritative track.
            self.on_caption(start, end, " ".join(words))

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
            self._changed.notify()
        self._thread.join()
