import struct
import sys
import tempfile
import unittest
from pathlib import Path
from textwrap import dedent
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

    def test_custom_sample_rate_44100(self):
        class Echo(SpeechFallback):
            def _decode(self, start, end, data, path):
                self.on_caption(start, end, len(data))

        worker = Echo(self.model, 2, lambda *args: self.captions.append(args), sys.executable, rate=44100)
        self.addCleanup(worker.close)
        chunk = struct.pack("<hhhh", 1000, -1000, -1000, 1000) * 1102 + b"\x00\x00\x00\x00"
        self.assertEqual(len(chunk), 8820)
        worker.push(chunk * 4)
        worker.finish()
        self.assertEqual(len(self.captions), 1)
        self.assertAlmostEqual(self.captions[0][1], 0.2, places=3)

    def test_whisper_server_keeps_replying_with_verbose_logs(self):
        server = self.model.with_name("fake-whisper-server")
        server.write_text(f"#!{sys.executable}\n" + dedent('''
            from http.server import BaseHTTPRequestHandler, HTTPServer
            import sys

            class Handler(BaseHTTPRequestHandler):
                def do_GET(self):
                    self.send_response(200)
                    self.end_headers()

                def do_POST(self):
                    self.rfile.read(int(self.headers['Content-Length']))
                    sys.stderr.buffer.write(b'x' * (2 * 1024 * 1024))
                    sys.stderr.buffer.flush()
                    self.send_response(200)
                    self.end_headers()
                    self.wfile.write(b'{"text":"Speech caption"}')

            port = int(sys.argv[sys.argv.index('--port') + 1])
            HTTPServer(('127.0.0.1', port), Handler).serve_forever()
        '''), encoding="utf-8")
        server.chmod(0o755)
        received = Event()
        worker = SpeechFallback(self.model, 2, lambda *_: received.set(), str(server))
        self.addCleanup(worker.close)
        for _ in range(2):
            received.clear()
            worker.push(self.voice * 4 + self.quiet * 10)
            self.assertTrue(received.wait(5), worker.error or "whisper-server blocked replying")

    def test_whisper_server_response_and_translator(self):
        import io
        import json
        from unittest.mock import patch
        from urllib.error import URLError
        from translator import LiveTranslator

        class FakeResp(io.BytesIO):
            def __enter__(self):
                return self
            def __exit__(self, *args):
                return False

        worker = self.make_worker()
        worker._server_port = 9999
        with patch.object(worker, "_ensure_server", return_value=None), \
             patch("asr._open_local", return_value=FakeResp(json.dumps({"text": "Hello Vice City"}).encode())):
            worker._decode_server(0.0, 1.0, self.voice * 4)
        self.assertEqual(self.captions, [(0.0, 1.0, "Hello Vice City")])

        tr = LiveTranslator("http://localhost/v1", "test-model")
        payload = json.dumps({"choices": [{"message": {"content": "你好罪恶都市"}}]}).encode()
        with patch("translator.urlopen", return_value=FakeResp(payload)):
            self.assertEqual(tr.translate("Hello Vice City"), "你好罪恶都市")
        with patch("translator.urlopen", side_effect=URLError("offline")):
            self.assertEqual(tr.translate("Hello Vice City"), "")
