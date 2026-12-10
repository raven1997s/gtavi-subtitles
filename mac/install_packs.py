"""Install the upstream release ZIPs into a subtitle library directory."""
import argparse
import json
from pathlib import Path
import shutil
import sys
import tempfile
import zipfile

BASE_LIBRARIES = ("radio", "music", "npc")
REQUIRED_FILES = {"manifest.json", "fp_index.bin", "subtitles.sqlite"}


def _extract_group(source, root, is_police):
    with zipfile.ZipFile(source) as archive:
        names = archive.namelist()
        for lib in (["police"] if is_police else list(BASE_LIBRARIES)):
            prefix = "" if is_police else lib + "/"
            mandatory = REQUIRED_FILES | ({"dct.entries.bin", "dct.packets.bin"} if is_police else set())
            optional = ({"spectral.entries.bin", "spectral.packets.bin"} if is_police else
                        {"conversations.bin"} if lib == "npc" else set())
            present = {name for name in optional if prefix + name in names}
            if is_police and present and present != optional:
                raise ValueError("警台频谱模板不完整")
            dest = root / lib
            dest.mkdir(parents=True)
            for name in sorted(mandatory | present):
                entry = prefix + name
                if names.count(entry) != 1 or archive.getinfo(entry).file_size == 0:
                    raise ValueError(f"{source} 的资源缺失、重复或为空：{entry}")
                with archive.open(entry) as src, (dest / name).open("xb") as out:
                    shutil.copyfileobj(src, out, 1024 * 1024)
            manifest = json.loads((dest / "manifest.json").read_text(encoding="utf-8"))
            expected_format = "gs-police-pack-v1" if is_police else "GSFPIDX1"
            if not isinstance(manifest, dict) or (manifest.get("id"), manifest.get("format")) != (lib, expected_format):
                raise ValueError(f"{lib} 的资源标识或格式不匹配")
            for name, magic, size_key in [("fp_index.bin", b"GSFPIDX1", "fp_index_bytes"),
                                          ("subtitles.sqlite", b"SQLite format 3\0", "subtitles_bytes")]:
                path = dest / name
                with path.open("rb") as f:
                    if f.read(len(magic)) != magic or manifest.get(size_key, path.stat().st_size) != path.stat().st_size:
                        raise ValueError(f"{lib}/{name} 的格式或大小与清单不符")


def install_base(base_zip, destination):
    destination = Path(destination)
    if destination.exists():
        raise ValueError(f"{destination} 已存在。升级时请用 --dest 指定新目录，启动时用 --packs 选择它。")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as stage:
        root = Path(stage) / "packs"
        _extract_group(base_zip, root, is_police=False)
        root.rename(destination)


def install_police(police_zip, destination):
    destination = Path(destination)
    for lib in BASE_LIBRARIES:
        if not (destination / lib / "fp_index.bin").is_file():
            raise ValueError(f"{destination} 缺少基础三库（{lib}），请先安装基础库。")
    target = destination / "police"
    if target.exists():
        raise ValueError(f"{target} 已存在，无需重复安装警台库。")
    with tempfile.TemporaryDirectory(dir=destination) as stage:
        root = Path(stage)
        _extract_group(police_zip, root, is_police=True)
        (root / "police").rename(target)


def install(base_zip, police_zip, destination):
    destination = Path(destination)
    if destination.exists():
        raise ValueError(f"{destination} 已存在。升级时请用 --dest 指定新目录，启动时用 --packs 选择它。")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as stage:
        root = Path(stage) / "packs"
        _extract_group(base_zip, root, is_police=False)
        _extract_group(police_zip, root, is_police=True)
        root.rename(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--base-only", action="store_true", help="仅安装基础三库（base_packs.zip）")
    mode.add_argument("--add-police", action="store_true", help="向已有基础库目录追加警台库（police_pack.zip）")
    parser.add_argument("archives", nargs="+", type=Path)
    parser.add_argument("--dest", type=Path, default=Path(__file__).resolve().parents[1] / "resources" / "mac")
    args = parser.parse_args()
    try:
        if args.base_only:
            if len(args.archives) != 1:
                parser.error("--base-only 需要且仅需要 1 个 base_packs.zip")
            install_base(args.archives[0], args.dest)
            print("基础三库准备完成", args.dest)
        elif args.add_police:
            if len(args.archives) != 1:
                parser.error("--add-police 需要且仅需要 1 个 police_pack.zip")
            install_police(args.archives[0], args.dest)
            print("警台扩展库准备完成", args.dest / "police")
        else:
            if len(args.archives) != 2:
                parser.error("完整安装需要传入 base_packs.zip 和 police_pack.zip")
            install(args.archives[0], args.archives[1], args.dest)
            print("四库准备完成", args.dest)
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        sys.exit(str(error))
