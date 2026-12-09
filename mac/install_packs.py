"""Install the upstream release ZIPs into a new four-library directory."""
import argparse
import json
from pathlib import Path
import shutil
import sys
import tempfile
import zipfile


def install(base_zip, police_zip, destination):
    if destination.exists():
        raise ValueError(f"{destination} 已存在。升级时请用 --dest 指定新目录，启动时用 --packs 选择它。")
    destination.parent.mkdir(parents=True, exist_ok=True)
    required = {"manifest.json", "fp_index.bin", "subtitles.sqlite"}
    with tempfile.TemporaryDirectory(dir=destination.parent) as stage:
        root = Path(stage) / "packs"
        for source, is_police in [(base_zip, False), (police_zip, True)]:
            with zipfile.ZipFile(source) as archive:
                names = archive.namelist()
                for lib in (["police"] if is_police else ["radio", "music", "npc"]):
                    prefix = "" if is_police else lib + "/"
                    mandatory = required | ({"dct.entries.bin", "dct.packets.bin"} if is_police else set())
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
        root.rename(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base_zip", type=Path)
    parser.add_argument("police_zip", type=Path)
    parser.add_argument("--dest", type=Path, default=Path(__file__).resolve().parents[1] / "resources" / "mac")
    args = parser.parse_args()
    try:
        install(args.base_zip, args.police_zip, args.dest)
        print("四库准备完成", args.dest)
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        sys.exit(str(error))
