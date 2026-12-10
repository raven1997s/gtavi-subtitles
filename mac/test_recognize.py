"""Round-trip generated audio through the actual four-library PCM CLI."""
import array
import itertools
import json
import math
from pathlib import Path
import random
import sqlite3
import struct
import subprocess
import sys
import tempfile
import zlib

RATE = 11025
WIDTH = 176
N_BLOCKS = 320
LIBRARIES = ("radio", "music", "npc", "police")


def make_audio(seed):
    # Two changing cosine coefficients per block give a reproducible WVT1
    # reference and its matching PCM, without shipping recordings or databases.
    rng = random.Random(seed)
    basis = [[math.sqrt(2 / WIDTH) * math.cos(math.pi * (x + 0.5) * k / WIDTH)
              for x in range(WIDTH)] for k in range(1, 122)]
    pcm = array.array("f")
    quantized = bytearray()
    for block in range(N_BLOCKS):
        if block % 5 == 0:
            first, second = rng.sample(range(1, 122), 2)
        pcm.extend(0.125 * (6 * a + 3 * b) for a, b in zip(basis[first - 1], basis[second - 1]))
        nibbles = [7] * WIDTH
        nibbles[first], nibbles[second] = 13, 10
        quantized.extend(a | (b << 4) for a, b in zip(nibbles[::2], nibbles[1::2]))
    header = struct.pack("<4sBBHIIHH", b"WVT1", 0, 4, WIDTH, len(pcm), N_BLOCKS, WIDTH, 4)
    payload = bytes(2 * N_BLOCKS) + struct.pack("<e", 0.125) * N_BLOCKS + quantized
    return pcm, header + zlib.compress(payload)


def make_pack(path, seed, extract):
    path.mkdir()
    pcm, packet = make_audio(seed)
    raw = path / "ref.f32"
    raw.write_bytes(pcm.tobytes())
    output = subprocess.check_output([extract, "extract", raw], text=True)
    pairs = [tuple(map(int, line.split())) for line in output.splitlines()]
    pairs.sort(key=lambda pair: (pair[1], pair[0]))
    offsets, posts = array.array("I"), array.array("I")
    for h, group in itertools.groupby(pairs, lambda pair: pair[1]):
        offsets.extend(array.array("I", [len(posts)]) * (h + 1 - len(offsets)))
        posts.extend((1 << 16) | t for t, _ in group)
    offsets.extend(array.array("I", [len(posts)]) * ((1 << 20) + 1 - len(offsets)))
    header = struct.pack("<8s10I2Q", b"GSFPIDX1", 1, RATE, 512, 256, 70, 20, 16, 240,
                         1, 0, len(posts), 64 + len(offsets) * 4)
    (path / "fp_index.bin").write_bytes(header + offsets.tobytes() + posts.tobytes())
    with sqlite3.connect(path / "subtitles.sqlite") as db:
        db.execute("CREATE TABLE tracks (n INTEGER PRIMARY KEY, duration REAL)")
        db.execute("INSERT INTO tracks VALUES (1, ?)", (len(pcm) / RATE,))
    if path.name == "police":
        (path / "dct.entries.bin").write_bytes(bytes(12) + struct.pack("<QI", 0, len(packet)))
        (path / "dct.packets.bin").write_bytes(packet)
    return array.array("h", (round(x * 32767) for x in pcm)).tobytes()


def main(recognize, extract):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        tracks = [make_pack(root / name, seed, extract) for seed, name in enumerate(LIBRARIES)]
        args = [recognize, root, str(RATE), "1"]
        for lib, pcm in zip(LIBRARIES, tracks):
            flags = [[], ["--police-fft"]] if lib == "police" else [[]]
            for flag in flags:
                lines = subprocess.check_output(args + flag, input=pcm).splitlines()
                ready, *steps = map(json.loads, lines)
                assert ready == {"ready": True, "libraries": list(LIBRARIES)}, ready
                assert all(isinstance(s.get("level_db"), (int, float)) for s in steps)
                locks = [s for s in steps if s["locked"]]
                assert locks and all((s["lib"], s["track"]) == (lib, 1) for s in locks), (lib, locks)
                assert all(0 < s["pos_time"] <= s["time"] for s in locks)
                assert all(s["pos_time"] == 0 for s in steps if not s["locked"])
                assert all(0 <= s["pos"] <= len(pcm) / (RATE * 2) + .25 for s in locks)
                assert math.isclose(steps[-1]["time"], len(pcm) / (RATE * 2))
                assert [s["time"] for s in steps] == sorted({s["time"] for s in steps})
        # During a brief gap the tracker can retain an older position anchor.
        # The client needs the original timestamp to advance that same subtitle clock.
        coasting = subprocess.check_output(args, input=tracks[0] + bytes(RATE * 4)).splitlines()[1:]
        assert any(e["locked"] and e["time"] - e["pos_time"] > 0.20 for e in map(json.loads, coasting))
        bad = subprocess.run(args, input=b"\0", capture_output=True)
        assert bad.returncode and b"Truncated PCM" in bad.stderr
        # Police library is optional: removing it should still start with the three base libraries.
        (root / "police" / "fp_index.bin").unlink()
        base_lines = subprocess.check_output(args, input=tracks[0]).splitlines()
        base_ready, *base_steps = map(json.loads, base_lines)
        assert base_ready == {"ready": True, "libraries": ["radio", "music", "npc"]}, base_ready
        assert any(s["locked"] and (s["lib"], s["track"]) == ("radio", 1) for s in base_steps)
        # Missing a required base library must still fail before emitting ready.
        (root / "radio" / "fp_index.bin").unlink()
        bad = subprocess.run(args, input=b"", capture_output=True)
        assert bad.returncode and b"radio" in bad.stderr and not bad.stdout


if __name__ == "__main__":
    main(*sys.argv[1:])
