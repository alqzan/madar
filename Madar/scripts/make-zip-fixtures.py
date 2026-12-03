#!/usr/bin/env python3
"""Builds the small ZIP fixture read by StreamingZIPTests with Python's own zipfile.

Output: Madar/Packages/MadarCore/Tests/MadarCoreTests/Fixtures/streaming-zip64-v1.zip

Every member is written with force_zip64=True so the local headers carry ZIP64 extra fields.
The expected contents are the constants below; the Swift test repeats them literally, so a
change here must be mirrored in StreamingZIPTests.swift (the test fails if they differ).
"""
import os
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "Packages", "MadarCore", "Tests", "MadarCoreTests", "Fixtures", "streaming-zip64-v1.zip")

# (archive name, compression, expected bytes)
MEMBERS = [
    ("stored-ascii.txt", zipfile.ZIP_STORED, "stored line one\nstored line two\n".encode("utf-8")),
    ("يوميات/ملاحظة-١.txt", zipfile.ZIP_DEFLATED, ("سطر متكرر من يوميات مدار\n" * 200).encode("utf-8")),
    ("emoji-🌙.txt", zipfile.ZIP_STORED, "هلال 🌙\n".encode("utf-8")),
    ("empty-deflated.txt", zipfile.ZIP_DEFLATED, b""),
]


def main() -> int:
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with zipfile.ZipFile(OUT, "w") as archive:
        for name, method, content in MEMBERS:
            info = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
            info.compress_type = method
            with archive.open(info, "w", force_zip64=True) as handle:
                handle.write(content)
    print("wrote", OUT, os.path.getsize(OUT), "bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
