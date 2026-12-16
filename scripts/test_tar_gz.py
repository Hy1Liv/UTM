#!/usr/bin/env python3
"""Host test for the pure C tar.gz extractor in ePhone/Services/TarGzExtract.c.

Compiles the extractor with the system C compiler and zlib, then checks:
  - regular files, directories and long paths (PAX path records) extract intact
  - an archive with a ".." path is rejected
  - a truncated gzip archive is rejected
Runs on Linux and macOS. The app build runs this before the Xcode archive.
"""

from __future__ import annotations

import io
import os
import pathlib
import subprocess
import sys
import tarfile
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = ROOT / "ePhone" / "Services" / "TarGzExtract.c"
HEADER_DIR = ROOT / "ePhone" / "Services"
HARNESS = r"""
#include <stdio.h>
#include <stdint.h>
#include "TarGzExtract.h"

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "usage: extractor archive.tar.gz destination\n");
        return 2;
    }
    char error[512];
    error[0] = '\0';
    int64_t count = ephone_extract_tar_gz(argv[1], argv[2], error, sizeof(error));
    if (count < 0) {
        fprintf(stderr, "%s\n", error);
        return 1;
    }
    printf("%lld\n", (long long)count);
    return 0;
}
"""


def make_archive(path: pathlib.Path, entries: list[tuple[str, bytes]]) -> None:
    with tarfile.open(path, "w:gz", format=tarfile.PAX_FORMAT) as archive:
        for name, data in entries:
            info = tarfile.TarInfo(name)
            info.size = len(data)
            info.mtime = 0
            info.mode = 0o644
            archive.addfile(info, io.BytesIO(data))


def run(extractor: pathlib.Path, archive: pathlib.Path, destination: pathlib.Path):
    return subprocess.run(
        [str(extractor), str(archive), str(destination)],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="ephone-tar-test-") as temporary:
        temp = pathlib.Path(temporary)
        harness = temp / "harness.c"
        harness.write_text(HARNESS, encoding="utf-8")
        extractor = temp / "extractor"
        compiler = os.environ.get("CC", "cc")
        compile_command = [
            compiler,
            "-O2",
            "-Wall",
            "-Wextra",
            "-I",
            str(HEADER_DIR),
            str(SOURCE),
            str(harness),
            "-lz",
            "-o",
            str(extractor),
        ]
        built = subprocess.run(compile_command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        if built.returncode != 0:
            print(built.stdout)
            print(built.stderr, file=sys.stderr)
            raise SystemExit("failed to compile TarGzExtract.c")

        # 1. Regular files, a directory and a path that needs a PAX record.
        long_folder = "images/" + ("long-folder-" * 8)
        entries = [
            ("images/Image", b"kernel-image-" * 2000),
            ("images/ramdisk.img", bytes(range(256)) * 700),
            (long_folder + "/note.txt", b"pax path record test\n"),
        ]
        valid = temp / "valid.tar.gz"
        make_archive(valid, entries)
        destination = temp / "valid-out"
        result = run(extractor, valid, destination)
        if result.returncode != 0:
            raise SystemExit(f"valid archive failed: {result.stderr.strip()}")
        if result.stdout.strip() != "3":
            raise SystemExit(f"expected 3 files, got {result.stdout.strip()!r}")
        for name, data in entries:
            extracted = destination / name
            if not extracted.is_file():
                raise SystemExit(f"missing extracted file: {name}")
            if extracted.read_bytes() != data:
                raise SystemExit(f"wrong bytes in extracted file: {name}")

        # 2. A path with ".." must fail and write nothing outside.
        unsafe = temp / "unsafe.tar.gz"
        make_archive(unsafe, [("../escape.txt", b"must not escape\n")])
        unsafe_destination = temp / "unsafe-out"
        result = run(extractor, unsafe, unsafe_destination)
        if result.returncode == 0:
            raise SystemExit("unsafe path archive was accepted")
        escaped = temp / "escape.txt"
        if escaped.exists():
            raise SystemExit("unsafe archive wrote outside the destination")

        # 3. A truncated gzip stream must fail, even after the tar end blocks.
        truncated = temp / "truncated.tar.gz"
        raw = valid.read_bytes()
        truncated.write_bytes(raw[:-12])
        truncated_destination = temp / "truncated-out"
        result = run(extractor, truncated, truncated_destination)
        if result.returncode == 0:
            raise SystemExit("truncated gzip archive was accepted")

    print("tar.gz extractor tests passed: valid, PAX long path, unsafe path, truncated gzip")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
