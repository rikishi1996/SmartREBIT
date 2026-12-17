import argparse
import os
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile


IGNORED = {".git", ".work", ".secrets", ".dart_tool", ".gradle", ".symlinks", "__pycache__",
           "build", "dist", "target", "ephemeral", "jniLibs"}
TEMP_FILES = {".flutter-plugins", ".flutter-plugins-dependencies", "data.bin", "local.properties", "key.properties"}


def archive(archive_file: ZipFile, source: Path, prefix: str) -> None:
    for folder, dirs, names in os.walk(source):
        dirs[:] = sorted(name for name in dirs if name not in IGNORED)
        for name in sorted(names):
            path = Path(folder) / name
            if name in IGNORED or name in TEMP_FILES or path.is_symlink() or path.suffix.lower() in {
                ".obj", ".pdb", ".ipdb", ".iobj", ".ilk", ".tlog", ".jks", ".keystore", ".p12"
            }:
                continue
            archive_file.write(path, f"{prefix}/{path.relative_to(source).as_posix()}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("upstream", type=Path)
    parser.add_argument("release", type=Path)
    parser.add_argument("--android", action="store_true")
    args = parser.parse_args()
    name = "SmartREBIT-Android-Sorgenti.zip" if args.android else "SmartREBIT-Sorgenti.zip"
    target = args.release / name
    pending = target.with_suffix(".part")
    with ZipFile(pending, "w", ZIP_DEFLATED) as output:
        archive(output, args.upstream, "rustdesk")
        archive(output, Path(__file__).resolve().parents[1], "smartrebit")
    pending.replace(target)
