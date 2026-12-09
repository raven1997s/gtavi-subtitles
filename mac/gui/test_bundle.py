"""Smoke-test a mounted app with no Homebrew tools; optionally verify known and unknown audio."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
from urllib.request import urlopen

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("app", type=Path)
parser.add_argument("--packs", type=Path)
parser.add_argument("--model", type=Path)
parser.add_argument("--known", type=Path, help="reference clip expected to lock")
parser.add_argument("--unknown", type=Path, help="spoken clip expected to transcribe")
args = parser.parse_args()
res = args.app.resolve() / "Contents" / "Resources"
env = {"HOME": os.path.expanduser("~"), "LANG": "en_US.UTF-8", "PATH": f"{res}/bin:/usr/bin:/bin:/usr/sbin:/sbin"}
python = str(res / "python/bin/python3")
entry = [python, "-E", "-B", "-u", str(res / "server.py")]
subprocess.run(["codesign", "--verify", "--deep", "--strict", str(args.app)], check=True)
subprocess.run(entry + ["--help"], env=env, check=True, stdout=subprocess.DEVNULL)
for fixture, status in [(args.known, "locked"), (args.unknown, "transcribing")]:
    if fixture is None:
        continue
    if not args.packs or not args.model:
        parser.error("audio validation requires --packs and --model")
    cmd = entry + ["--port", "0", "--bind", "127.0.0.1", "--packs", str(args.packs.resolve()),
                   "--asr-model", str(args.model.resolve()), "--police-fft", "--file", str(fixture.resolve())]
    child = subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, text=True)
    try:
        address = child.stdout.readline().strip().split()[-1]
        seen = False
        with urlopen(address + "events", timeout=15) as events:
            for raw in events:
                if not raw.startswith(b"data: "):
                    continue
                event = json.loads(raw[6:])
                if event["status"] == status:
                    if status == "transcribing":
                        seen |= bool(event.get("src", "").strip())
                    else:
                        seen |= any(c.get("src") and c.get("zh") for c in event.get("cues", []))
                if event["status"] in ("error", "ended"):
                    break
        if not seen:
            sys.exit(f"{fixture}: missing {status} caption")
        print(f"Verified {fixture.name}: {status}", flush=True)
    finally:
        child.terminate()
        child.wait(timeout=12)
