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


if __name__ == "__main__":
    main()
