"""Download and verify the pinned public data files for the native Mac app."""
import fcntl
import hashlib
from pathlib import Path
import signal
import subprocess
import sys
import time

# This module is bundled next to the same installer that the command line uses.
from install_packs import install, install_base, install_police

SIZES = {
    "base_packs.zip": 147961270,
    "police_pack.zip": 2011477971,
    "ggml-base-q5_1.bin": 59707625,
    "ggml-silero-v6.2.0.bin": 885098,
}

RELEASE = "https://github.com/cuicui-V5/gtavi-radio-zh-android/releases/download/packs-v1.0.0/"
BASE = ("base_packs.zip", RELEASE + "base_packs.zip", "be2e6f7664e0bc108a032cc64dbd43ee98b78ce669a952e0a42bd400a98784de")
POLICE = ("police_pack.zip", RELEASE + "police_pack.zip", "abaf4c7a00a527493d84e43d99b2c3a21cbfcda61f1878af184e16807331525f")
MODEL = ("ggml-base-q5_1.bin", "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base-q5_1.bin",
         "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898")

VAD = ("ggml-silero-v6.2.0.bin", "https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v6.2.0.bin",
       "2aa269b785eeb53a82983a20501ddf7c1d9c48e33ab63a41391ac6c9f7fb6987")


def fetch(asset, directory, base_offset=0, grand_total=None):
    name, url, digest = asset
    total_bytes = SIZES[name]
    overall = grand_total or total_bytes
    file = directory / name
    part = file.with_name(name + ".part")
    if file.is_file():
        with file.open("rb") as previous:
            if hashlib.file_digest(previous, "sha256").hexdigest() == digest:
                return file
        file.unlink()
    with subprocess.Popen(["/usr/bin/curl", "--fail", "--silent", "--show-error", "--location", "--retry", "3",
                           "--retry-all-errors", "--continue-at", "-",
                           "--connect-timeout", "15", "--speed-limit", "1024", "--speed-time", "120",
                           "--output", str(part), url]) as curl:
        try:
            while curl.poll() is None:
                size = part.stat().st_size if part.exists() else 0
                pct = min(99.5, (base_offset + min(size, total_bytes)) * 100.0 / overall)
                print(f"PROGRESS {pct:.1f} 正在下载 {name} · {size / 1048576:.1f} / {total_bytes / 1048576:.1f} MiB", flush=True)
                time.sleep(1)
            if curl.returncode:
                raise ValueError("下载未完成，请检查网络或手动选择本地文件。")
        finally:
            if curl.poll() is None:
                curl.terminate()
    with part.open("rb") as data:
        if hashlib.file_digest(data, "sha256").hexdigest() != digest:
            part.unlink()
            raise ValueError(f"{name} 的校验值与发行版不一致，请重试。")
    part.replace(file)
    return file


def main():
    action, path = sys.argv[1:]
    destination = Path(path)
    destination.parent.mkdir(parents=True, exist_ok=True)
    tmp = destination.parent / ".downloads"
    tmp.mkdir(exist_ok=True)
    with (tmp / "download.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if action == "base":
            base = fetch(BASE, tmp)
            print("PROGRESS 99.8 下载完成，正在校验并安装基础三库…", flush=True)
            install_base(base, destination)
            base.unlink()
        elif action == "police":
            police = fetch(POLICE, tmp)
            print("PROGRESS 99.8 下载完成，正在校验并安装警台扩展包…", flush=True)
            install_police(police, destination)
            police.unlink()
        elif action == "packs":
            total = SIZES[BASE[0]] + SIZES[POLICE[0]]
            base = fetch(BASE, tmp, base_offset=0, grand_total=total)
            police = fetch(POLICE, tmp, base_offset=SIZES[BASE[0]], grand_total=total)
            print("PROGRESS 99.8 下载完成，正在校验并安装四库…", flush=True)
            install(base, police, destination)
            base.unlink()
            police.unlink()
        elif action == "model":
            total = SIZES[MODEL[0]] + SIZES[VAD[0]]
            model = fetch(MODEL, tmp, base_offset=0, grand_total=total)
            vad = fetch(VAD, tmp, base_offset=SIZES[MODEL[0]], grand_total=total)
            vad.replace(destination.with_name(VAD[0]))
            model.replace(destination)
        else:
            raise ValueError("未知安装选项")


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        main()
    except (ValueError, OSError) as exc:
        sys.exit(str(exc))
