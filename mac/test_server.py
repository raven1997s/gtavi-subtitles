import sqlite3
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from install_packs import install, install_base, install_police
from browser_input import BrowserInput
from server import Feed, SpeechTimeline, available_libraries, bind_server, blank, read_track
import errno
import time
from unittest.mock import patch


class SubtitleTest(unittest.TestCase):
    def test_police_alias(self):
        db = sqlite3.connect(":memory:")
        self.addCleanup(db.close)
        db.executescript("""
            CREATE TABLE tracks(n,canon_id); CREATE TABLE cue(canon_id,a,b,src,zh,speaker);
            INSERT INTO tracks VALUES(123,7); INSERT INTO cue VALUES(7,0,1,'Test','测试',NULL);
        """)
        title, cues = read_track(db, "police", 123)
        self.assertEqual(title, "警用电台")
        self.assertEqual(cues, [dict(a=0, b=1, src="Test", zh="测试", speaker="")])

    def test_reconnect_and_slow_client_get_full_track(self):
        feed = Feed()
        track = dict(status="locked", lib="music", track=1, title="A", pos=1.0, cues=[{"a": 0}])
        feed.publish(track)
        version, epoch, full = feed.next(-1, -1)
        self.assertEqual(full["cues"], track["cues"])
        feed.publish(track)
        version, epoch, update = feed.next(version, epoch)
        self.assertNotIn("cues", update)
        self.assertGreaterEqual(update["pos"], 1)
        feed.publish(blank("listening"))
        feed.publish(track)
        self.assertEqual(feed.next(version, epoch)[2]["cues"], track["cues"])
        self.assertEqual(feed.next(-1, -1)[2]["cues"], track["cues"])

    def test_speech_waits_for_engine_and_library_wins(self):
        feed = Feed()
        secondary = Feed()
        speech = SpeechTimeline(feed, secondary)
        speech.caption(0, 2, "dialogue")
        self.assertEqual(feed.state["status"], "listening")
        speech.advance({"time": 1, "locked": True})
        self.assertEqual(secondary.state["src"], "dialogue")
        speech.advance({"time": 2, "locked": False})
        self.assertEqual(feed.state["status"], "listening")
        speech.caption(2, 3, "another line")
        speech.advance({"time": 3, "locked": False})
        self.assertEqual(feed.state["src"], "another line")

    def test_recording_has_one_owner_and_ordered_pcm(self):
        source = BrowserInput(2)
        first = source.start()
        with self.assertRaises(ValueError):
            source.start()
        first.append(0, bytes(8))
        with self.assertRaises(ValueError):
            first.append(0, bytes(8))
        first.close()
        self.assertEqual(first.read(100), bytes(8))
        self.assertEqual(first.read(100), b"")
        source.release(first)
        self.assertNotEqual(source.start().id, first.id)

    def test_browser_input_custom_sample_rate(self):
        source = BrowserInput(2)
        rec = source.start(sample_rate=44100)
        self.assertEqual(rec.sample_rate, 44100)
        source.release(rec)
        with self.assertRaises(ValueError):
            source.start(sample_rate=1000)

    def test_partial_pack_install_is_discarded(self):
        with tempfile.TemporaryDirectory() as parent:
            root = Path(parent)
            archive = root / "missing.zip"
            with ZipFile(archive, "w") as z:
                z.writestr("radio/manifest.json", "{}")
            with self.assertRaises(ValueError):
                install(archive, archive, root / "packs")
            self.assertEqual(list(root.iterdir()), [archive])

    def test_install_base_then_add_police_and_available_libraries(self):
        import json
        with tempfile.TemporaryDirectory() as parent:
            root = Path(parent)
            base_zip = root / "base.zip"
            police_zip = root / "police.zip"
            with ZipFile(base_zip, "w") as z:
                for lib in ("radio", "music", "npc"):
                    z.writestr(f"{lib}/manifest.json", json.dumps({"id": lib, "format": "GSFPIDX1"}))
                    z.writestr(f"{lib}/fp_index.bin", b"GSFPIDX1xxxx")
                    z.writestr(f"{lib}/subtitles.sqlite", b"SQLite format 3\0xxxx")
            with ZipFile(police_zip, "w") as z:
                z.writestr("manifest.json", json.dumps({"id": "police", "format": "gs-police-pack-v1"}))
                z.writestr("fp_index.bin", b"GSFPIDX1xxxx")
                z.writestr("subtitles.sqlite", b"SQLite format 3\0xxxx")
                z.writestr("dct.entries.bin", b"entries")
                z.writestr("dct.packets.bin", b"packets")
            packs = root / "packs"
            install_base(base_zip, packs)
            self.assertEqual(available_libraries(packs), ["radio", "music", "npc"])
            install_police(police_zip, packs)
            self.assertEqual(available_libraries(packs), ["radio", "music", "npc", "police"])

    def test_speech_timeline_live_translation(self):
        class FakeTranslator:
            def translate(self, text):
                return f"译:{text}"

        feed = Feed()
        secondary = Feed()
        speech = SpeechTimeline(feed, secondary, translator=FakeTranslator())
        speech.caption(0, 2, "Hello Vice City")
        speech.advance({"time": 2, "locked": False})
        deadline = time.monotonic() + 2.0
        while time.monotonic() < deadline and not feed.state.get("zh"):
            time.sleep(0.02)
        self.assertEqual(feed.state["zh"], "译:Hello Vice City")

    def test_bind_server_port_fallback(self):
        attempts = []

        class FakeServer:
            def __init__(self, addr, handler):
                attempts.append(addr[1])
                if addr[1] == 8765:
                    raise OSError(errno.EADDRINUSE, "Address already in use")
                self.server_port = addr[1]

        with patch("server.SubtitleServer", FakeServer):
            srv = bind_server("0.0.0.0", 8765)
        self.assertEqual(srv.server_port, 8766)
        self.assertEqual(attempts, [8765, 8766])


if __name__ == "__main__":
    unittest.main()
