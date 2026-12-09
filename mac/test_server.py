import sqlite3
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from install_packs import install
from server import Feed, blank, read_track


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

    def test_partial_pack_install_is_discarded(self):
        with tempfile.TemporaryDirectory() as parent:
            root = Path(parent)
            archive = root / "missing.zip"
            with ZipFile(archive, "w") as z:
                z.writestr("radio/manifest.json", "{}")
            with self.assertRaises(ValueError):
                install(archive, archive, root / "packs")
            self.assertEqual(list(root.iterdir()), [archive])


if __name__ == "__main__":
    unittest.main()
