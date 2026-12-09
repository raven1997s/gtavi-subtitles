import struct
import sys
import tempfile
import unittest
from pathlib import Path
from threading import Event

from asr import SpeechFallback


class SpeechTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.model = Path(self.tmp.name) / "model.bin"
        self.model.write_bytes(b"lmgg")
        self.voice = struct.pack("<hhhh", 1000, -1000, -1000, 1000) * 1200
        self.quiet = bytes(len(self.voice))
        self.captions = []

    def make_worker(self, worker_type=SpeechFallback):
        worker = worker_type(self.model, 2, lambda *args: self.captions.append(args), sys.executable)
        self.addCleanup(worker.close)
        return worker

    def test_silence_does_not_launch_cli(self):
        worker = self.make_worker()
        worker.push(self.quiet * 40)
        worker.finish()
        self.assertIsNone(worker.error)
        self.assertEqual(self.captions, [])

    def test_fragmented_frames_and_end_flush(self):
        class Echo(SpeechFallback):
            def _decode(self, start, end, data, path):
                self.on_caption(start, end, bytes(data))
        worker = self.make_worker(Echo)
        voice = self.quiet * 5 + self.voice * 4
        for i in range(0, len(voice), 4093):
            worker.push(voice[i:i + 4093])
        worker.finish()
        self.assertEqual(self.captions, [(0.1, 0.45, self.quiet * 3 + self.voice * 4)])

    def test_slow_decoder_keeps_latest_waiting_clip(self):
        started, resume = Event(), Event()
        class Slow(SpeechFallback):
            def _decode(self, start, end, pcm, path):
                started.set()
                resume.wait(timeout=5)
                self.on_caption(start, end, "ok")
        worker = self.make_worker(Slow)
        pulse = self.voice * 4 + self.quiet * 10
        worker.push(pulse)
        self.assertTrue(started.wait(2))
        worker.push(pulse * 3)
        self.assertEqual(worker.dropped, 2)
        resume.set()
        worker.finish()
        self.assertEqual(self.captions, [(0, 0.7, "ok"), (2.1, 2.8, "ok")])

    def test_rejects_partial_frame(self):
        worker = self.make_worker()
        worker.push(b"x")
        with self.assertRaises(ValueError):
            worker.finish()
