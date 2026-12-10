import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import tempfile
import threading
from unittest import TestCase, main
from unittest.mock import patch

import launch


class DownloadTest(TestCase):
    def test_interrupted_download_and_offline_reuse(self):
        data = b"example data"
        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                self.server.ranges.append(self.headers.get("Range"))
                self.send_response(206)
                self.send_header("Content-Range", "bytes 3-11/12")
                self.end_headers()
                self.wfile.write(data[3:])

            def log_message(self, *args):
                pass

        with tempfile.TemporaryDirectory() as tmp, HTTPServer(("127.0.0.1", 0), Handler) as server:
            server.ranges = []
            thread = threading.Thread(target=server.handle_request, daemon=True)
            thread.start()
            item = (f"http://127.0.0.1:{server.server_port}/model", len(data), hashlib.sha256(data).hexdigest())
            with patch.dict(launch.ASSETS, {"model": item}):
                root = Path(tmp)
                (root / "model.part").write_bytes(data[:3])
                self.assertEqual(launch.asset("model", root).read_bytes(), data)
                thread.join(2)
                self.assertEqual(server.ranges, ["bytes=3-"])
                self.assertEqual(launch.asset("model", root).read_bytes(), data)
                (root / "model").write_bytes(b"broken")
                with self.assertRaises(ValueError):
                    launch.asset("model", root)
                self.assertEqual((root / "model").read_bytes(), b"broken")

    def test_prepare_installs_base_then_adds_police(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            requested = []

            def fake_asset(name, directory):
                requested.append(name)
                p = directory / name
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(b"zip")
                return p

            def fake_install_base(archive, dest):
                for lib in ("radio", "music", "npc"):
                    d = dest / lib
                    d.mkdir(parents=True, exist_ok=True)
                    (d / "fp_index.bin").write_bytes(b"idx")

            def fake_install_police(archive, dest):
                self.assertEqual(archive.name, "police_pack.zip")
                (dest / "police").mkdir()
                (dest / "police" / "fp_index.bin").write_bytes(b"police idx")

            with patch.object(launch, "DATA", root), \
                 patch.object(launch, "asset", side_effect=fake_asset), \
                 patch.object(launch, "install_base", side_effect=fake_install_base), \
                 patch.object(launch, "install_police", side_effect=fake_install_police), \
                 patch.dict("os.environ", {"SUBTITLE_POLICE": "0", "SUBTITLE_ASR": "0"}):
                opts = launch.prepare([])
                self.assertEqual(requested, ["base_packs.zip"])
                self.assertEqual(opts, ["--packs", str(root / "mac")])
                with patch.dict("os.environ", {"SUBTITLE_POLICE": "1"}):
                    self.assertEqual(launch.prepare([]), opts)
                    self.assertEqual(launch.prepare([]), opts)
                self.assertEqual(requested, ["base_packs.zip", "police_pack.zip"])
                self.assertEqual((root / "mac/radio/fp_index.bin").read_bytes(), b"idx")


if __name__ == "__main__":
    main()
