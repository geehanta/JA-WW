"""
bundles.py – the file format that carries data from the HUB to the CONSOLE
through the OneDrive transfer folder, plus the receipts that come back.

Transfer folder layout (e.g. OneDrive\\JA-WW Transfer):
    jaww-bundle-000001.zip     written by the Hub
    jaww-bundle-000002.zip
    receipts\\
        receipt-000001.json    written by the Console after importing

Inside a bundle zip:
    manifest.json        format, seq, counts, sha256 of every other member
    records.jsonl        one record per line, in the tablet payload shape
    categories.json      all categories (names, templates, active flag)
    users.json           all users WITHOUT password hashes
    devices.json         tablets and when they last synced
    sync_batches.jsonl   sync calls since the previous bundle
    photos/<record_id>/<file>.jpg

Bundles are incremental (only new/changed records) and numbered. Importing
the same bundle twice is harmless because every import is an upsert.
"""
from __future__ import annotations

import hashlib
import json
import os
import zipfile
from pathlib import Path

FORMAT = "jaww-bundle/1"
RECEIPT_FORMAT = "jaww-receipt/1"


def bundle_name(seq: int) -> str:
    return f"jaww-bundle-{seq:06d}.zip"


def receipt_name(seq: int) -> str:
    return f"receipt-{seq:06d}.json"


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def jsonl(rows) -> bytes:
    return "\n".join(json.dumps(r, ensure_ascii=False, default=str)
                     for r in rows).encode("utf-8")


def write_bundle(dest: Path, manifest: dict, members: dict[str, bytes],
                 files: dict[str, Path]) -> tuple[int, str]:
    """Writes the zip safely and returns (size_bytes, sha256).

    The zip is first written as <name>.part and only renamed when complete,
    so OneDrive (and the Console) never see a half-written bundle.
    """
    checksums = {name: sha256_bytes(data) for name, data in members.items()}
    for arc, path in files.items():
        checksums[arc] = sha256_file(path)
    manifest = {**manifest, "format": FORMAT, "checksums": checksums}

    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    with zipfile.ZipFile(tmp, "w", compression=zipfile.ZIP_DEFLATED) as z:
        z.writestr("manifest.json", json.dumps(manifest, indent=2, default=str))
        for name, data in members.items():
            z.writestr(name, data)
        for arc, path in files.items():
            # Photos are already JPEG-compressed: store, don't deflate again.
            z.write(path, arc, compress_type=zipfile.ZIP_STORED)
    os.replace(tmp, dest)  # atomic rename within the same folder
    return dest.stat().st_size, sha256_file(dest)


def open_bundle(path: Path) -> tuple[dict, zipfile.ZipFile]:
    """Opens a bundle and verifies every checksum. Raises ValueError if the
    file is not a JA-WW bundle or is damaged (e.g. partly synced)."""
    z = zipfile.ZipFile(path)
    manifest = json.loads(z.read("manifest.json"))
    if manifest.get("format") != FORMAT:
        raise ValueError(f"{path.name}: not a {FORMAT} file")
    for name, expected in manifest.get("checksums", {}).items():
        if sha256_bytes(z.read(name)) != expected:
            raise ValueError(f"{path.name}: {name} is damaged (checksum mismatch)")
    return manifest, z


def write_receipt(folder: Path, receipt: dict) -> Path:
    """CONSOLE: writes receipts/receipt-NNNNNN.json."""
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / receipt_name(receipt["seq"])
    tmp = path.with_suffix(".json.part")
    tmp.write_text(json.dumps({**receipt, "format": RECEIPT_FORMAT}, indent=2,
                              default=str), encoding="utf-8")
    os.replace(tmp, path)
    return path


def read_receipts(folder: Path) -> list[dict]:
    """HUB: all receipts found in receipts/ (ignores half-synced files)."""
    out = []
    for p in sorted(folder.glob("receipt-*.json")):
        try:
            r = json.loads(p.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        if r.get("format") == RECEIPT_FORMAT and isinstance(r.get("seq"), int):
            out.append(r)
    return out
