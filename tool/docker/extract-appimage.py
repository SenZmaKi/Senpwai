"""Extract an AppImage without executing its launcher (also works under emulation)."""

import json
import struct
import subprocess
import sys
from pathlib import Path


image, destination, architecture, version = sys.argv[1:]
data = Path(image).read_bytes()
machine = struct.unpack_from("<H", data, 18)[0]
if data[:4] != b"\x7fELF" or machine != {"amd64": 62, "arm64": 183}[architecture]:
    raise SystemExit(f"AppImage architecture does not match {architecture}")
start = 0
while True:
    offset = data.find(b"hsqs", start)
    if offset < 0:
        raise SystemExit("No valid SquashFS payload found")
    result = subprocess.run(
        ["unsquashfs", "-s", "-o", str(offset), image], capture_output=True
    )
    if result.returncode == 0:
        subprocess.run(
            ["unsquashfs", "-no-progress", "-d", destination, "-o", str(offset), image],
            check=True,
        )
        break
    start = offset + 4
metadata = json.loads(
    (Path(destination) / "usr/bin/data/flutter_assets/version.json").read_text()
)
if metadata["version"] != version:
    raise SystemExit(f"Expected version {version}, found {metadata['version']}")
