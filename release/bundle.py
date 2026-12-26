#!/usr/bin/env python3
"""Build a reproducible v0.4.5 desktop bundle from the checked files in release/."""
import hashlib
from pathlib import Path
from zipfile import ZipFile, ZipInfo

root = Path(__file__).resolve().parent
archive = root / "TradingAgent-Desktop-0.4.5.zip"
sums = (root / "SHA256SUMS").read_text(encoding="ascii").splitlines(keepends=True)
entries = [line for line in sums if line.split()[1] != archive.name]
with ZipFile(archive, "w") as out:
    def add(name, data):
        info = ZipInfo(f"{archive.stem}/{name}", date_time=(2026, 12, 26, 12, 0, 0))
        info.create_system = 3
        info.external_attr = 0o100644 << 16
        out.writestr(info, data)

    for record in entries:
        digest, name = record.split()
        if Path(name).name != name:
            raise ValueError("Expected a filename")
        data = (root / name).read_bytes()
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError(name)
        add(name, data)
    add("SHA256SUMS", "".join(entries).encode("ascii"))
