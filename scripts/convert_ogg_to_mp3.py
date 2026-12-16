#!/usr/bin/env python3
"""Create browser-compatible MP3 copies of bundled OGG assets.

Original OGG files are kept for native targets. HTML5's Project.xml asset rules
exclude OGG and include the generated MP3 files.
"""
import argparse
import pathlib
import shutil
import subprocess
import sys


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", nargs="?", default="assets", help="Asset directory to scan")
    args = parser.parse_args()
    root = pathlib.Path(args.root)
    if not root.is_dir():
        print(f"Audio conversion directory not found: {root}", file=sys.stderr)
        return 2
    if shutil.which("ffmpeg") is None:
        print("ffmpeg is required. Install it before converting OGG files.", file=sys.stderr)
        return 2

    converted = 0
    failed = []
    for source in root.rglob("*"):
        if not source.is_file() or source.suffix.lower() != ".ogg":
            continue
        target = source.with_suffix(".mp3")
        command = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", str(source), "-vn", "-codec:a", "libmp3lame", "-q:a", "2", str(target)]
        result = subprocess.run(command, check=False)
        if result.returncode != 0 or not target.is_file() or target.stat().st_size == 0:
            failed.append(str(source))
            if target.exists():
                target.unlink()
        else:
            converted += 1
            print(f"Converted: {source} -> {target}")

    print(f"OGG files converted: {converted}")
    if failed:
        print("Failed conversions:", *failed, sep="\\n", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
