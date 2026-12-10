"""Prepare immutable releases once, then replace this process with the subtitle host."""
import fcntl
import hashlib
import http.client
import os
from pathlib import Path
import sys
import time
from urllib.error import URLError
from urllib.request import Request, urlopen

APP = Path(__file__).resolve().parents[1] / "mac"
sys.path.insert(0, str(APP))
from install_packs import BASE_LIBRARIES, install, install_base, install_police

DATA = Path("/data")
RELEASE = "https://github.com/cuicui-V5/gtavi-radio-zh-android/releases/download/packs-v1.0.0"
ASSETS = {
    "base_packs.zip": (RELEASE + "/base_packs.zip", 147961270,
                       "be2e6f7664e0bc108a032cc64dbd43ee98b78ce669a952e0a42bd400a98784de"),
    "police_pack.zip": (RELEASE + "/police_pack.zip", 2011477971,
                        "abaf4c7a00a527493d84e43d99b2c3a21cbfcda61f1878af184e16807331525f"),
    "ggml-base-q5_1.bin": ("https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base-q5_1.bin", 59707625,
                           "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898"),
    "ggml-silero-v6.2.0.bin": ("https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v6.2.0.bin", 885098,
                               "2aa269b785eeb53a82983a20501ddf7c1d9c48e33ab63a41391ac6c9f7fb6987"),
}


def checked(path, size, sha):
    if path.stat().st_size != size:
        return False
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest() == sha


def asset(name, directory):
    url, size, sha = ASSETS[name]
    path = directory / name
    if path.is_file():
        if not checked(path, size, sha):
            raise ValueError(f"{path} 的大小或 SHA-256 校验失败，请替换文件。")
        return path
    directory.mkdir(parents=True, exist_ok=True)
    part = path.with_suffix(path.suffix + ".part")
    for attempt in range(3):
        try:
            offset = part.stat().st_size if part.exists() else 0
            if offset > size:
                part.unlink()
                offset = 0
            if offset < size:
                headers = {"Accept-Encoding": "identity"}
                if offset:
                    headers["Range"] = f"bytes={offset}-"
                print(f"正在下载 {name}（{offset // 1048576} / {size // 1048576} MiB）", flush=True)
                with urlopen(Request(url, headers=headers), timeout=60) as res:
                    if res.status == 206:
                        expected = f"bytes {offset}-{size - 1}/{size}"
                        if res.getheader("Content-Range") != expected:
                            raise ValueError(f"服务器返回的下载范围错误：{name}")
                    elif res.status == 200:
                        offset = 0
                    else:
                        raise OSError(f"HTTP {res.status}")
                    with part.open("ab" if offset else "wb") as out:
                        while block := res.read(1024 * 1024):
                            out.write(block)
            if part.stat().st_size < size:
                raise OSError(f"{name} 下载中断")
            if not checked(part, size, sha):
                part.unlink()
                raise ValueError(f"{name} 的 SHA-256 校验失败")
            part.replace(path)
            return path
        except (OSError, ValueError, URLError, http.client.HTTPException):
            if attempt == 2:
                raise
            time.sleep(2 ** attempt)


def prepare(args):
    def supplied(flag):
        return any(x == flag or x.startswith(flag + "=") for x in args)
    opts = []
    DATA.mkdir(parents=True, exist_ok=True)
    with (DATA / ".prepare.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not supplied("--packs"):
            packs = DATA / "mac"
            cache = DATA / ".download"
            want_police = os.environ.get("SUBTITLE_POLICE", "1") != "0"
            archives = []
            if not packs.exists():
                if want_police:
                    archives = [asset(name, DATA if (DATA / name).exists() else cache)
                                for name in ("base_packs.zip", "police_pack.zip")]
                    print("正在校验并安装四库…", flush=True)
                    install(*archives, packs)
                else:
                    archives = [asset("base_packs.zip", DATA if (DATA / "base_packs.zip").exists() else cache)]
                    print("正在校验并安装基础三库…", flush=True)
                    install_base(archives[0], packs)
            elif (want_police and not (packs / "police").exists()
                  and all((packs / lib / "fp_index.bin").is_file() for lib in BASE_LIBRARIES)):
                name = "police_pack.zip"
                archives = [asset(name, DATA if (DATA / name).exists() else cache)]
                print("正在校验并追加警台库…", flush=True)
                install_police(archives[0], packs)
            for f in archives:
                if f.parent == cache:
                    f.unlink()
            required_libs = BASE_LIBRARIES + ("police",) if want_police else BASE_LIBRARIES
            for lib in required_libs:
                if not (packs / lib / "fp_index.bin").is_file():
                    raise ValueError(f"{packs}/{lib} 不完整，请传入完整资源或指定新的 SUBTITLE_DATA 目录。")
            opts.extend(["--packs", str(packs)])
        if not supplied("--asr-model") and os.environ.get("SUBTITLE_ASR", "1") != "0":
            model = asset("ggml-base-q5_1.bin", DATA)
            asset("ggml-silero-v6.2.0.bin", DATA)
            opts.extend(["--asr-model", str(model)])
    return opts


if __name__ == "__main__":
    args = sys.argv[1:]
    try:
        defaults = [] if "--help" in args or "-h" in args else prepare(args)
    except (OSError, ValueError, http.client.HTTPException) as exc:
        sys.exit(f"字幕资源初始化失败：{exc}。修复后重新运行 docker compose up。")
    os.execv(sys.executable, [sys.executable, str(APP / "server.py"), "--engine", "/usr/local/bin/recognize", *defaults, *args])
