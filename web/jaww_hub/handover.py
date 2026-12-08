"""
handover.py – moves staged data from the HUB to the lab CONSOLE.

  create_bundle()   new/changed records (+ photos, users, categories, devices,
                    sync log) -> numbered zip in web\\data
  make_pack()       several bundles in one zip, for a single download
  save_uploaded_receipts()  receipts uploaded from the lab -> web\\data\\receipts
  check_receipts()  applies those receipts: records become "in master"

How files travel (no OneDrive app needed on this PC):
  Hub Transfer page  --download-->  OneDrive in the browser / USB  -->  Console
  Console            --receipt -->  OneDrive in the browser / USB  -->  Hub upload
  run_cycle()       both of the above; called by the timer in run_hub.py and
                    by the buttons on the Transfer page
"""
from __future__ import annotations

import io
import json
import socket
import zipfile
from pathlib import Path

from flask import current_app

from jaww_core.bundles import (RECEIPT_FORMAT, bundle_name, jsonl,
                               read_receipts, receipt_name, write_bundle)
from jaww_core.models import (Bundle, Category, Device, Record, SyncBatch,
                              User, audit, db, utcnow)
from jaww_core.processing import record_to_payload


def transfer_dir() -> Path:
    return current_app.config["TRANSFER_DIR"]


def receipts_dir() -> Path:
    return transfer_dir() / "receipts"


def pending_count() -> int:
    """Records not yet written into any bundle (new or changed)."""
    return db.session.scalar(
        db.select(db.func.count(Record.id)).where(Record.exported_at.is_(None))) or 0


def create_bundle(actor: str) -> Bundle | None:
    """Writes the next bundle. Returns None when there is nothing new."""
    limit = current_app.config["MAX_RECORDS_PER_BUNDLE"]
    records = db.session.scalars(
        db.select(Record).where(Record.exported_at.is_(None))
        .order_by(Record.created_at).limit(limit)).all()
    if not records:
        return None

    last = db.session.scalar(db.select(db.func.max(Bundle.seq))) or 0
    seq = last + 1
    prev_batch = db.session.scalar(db.select(db.func.max(Bundle.last_batch_id))) or 0
    batches = db.session.scalars(
        db.select(SyncBatch).where(SyncBatch.id > prev_batch).order_by(SyncBatch.id)).all()

    # ---- photos that have actually arrived for these records
    files: dict[str, Path] = {}
    for rec in records:
        for m in rec.media:
            if m.received and m.stored_path and Path(m.stored_path).exists():
                files[f"photos/{rec.id}/{Path(m.stored_path).name}"] = Path(m.stored_path)

    # ---- everything else as JSON
    members = {
        "records.jsonl": jsonl(record_to_payload(r) for r in records),
        "categories.json": json.dumps([
            {"id": c.id, "name": c.name, "template": c.template,
             "icon_key": c.icon_key, "active": c.active, "built_in": c.built_in}
            for c in db.session.scalars(db.select(Category))], ensure_ascii=False).encode(),
        # No password hashes: the Console has its own sign-in.
        "users.json": json.dumps([
            {"username": u.username, "full_name": u.full_name, "role": u.role,
             "active": u.active}
            for u in db.session.scalars(db.select(User))], ensure_ascii=False).encode(),
        "devices.json": json.dumps([
            {"id": d.id, "label": d.label, "last_user": d.last_user,
             "first_seen_at": d.first_seen_at, "last_seen_at": d.last_seen_at}
            for d in db.session.scalars(db.select(Device))], default=str).encode(),
        "sync_batches.jsonl": jsonl(
            {"hub_batch_id": b.id, "received_at": b.received_at, "username": b.username,
             "device_id": b.device_id, "record_count": b.record_count,
             "accepted": b.accepted, "rejected": b.rejected, "error": b.error}
            for b in batches),
    }
    manifest = {
        "seq": seq,
        "previous_seq": last or None,
        "created_at": utcnow().isoformat() + "Z",
        "created_by": actor,
        "hub_host": socket.gethostname(),
        "counts": {"records": len(records), "photos": len(files),
                   "sync_batches": len(batches)},
    }

    name = bundle_name(seq)
    size, digest = write_bundle(transfer_dir() / name, manifest, members, files)

    now = utcnow()
    for rec in records:
        rec.exported_at, rec.bundle_seq = now, seq
    bundle = Bundle(seq=seq, file_name=name, created_at=now, created_by=actor,
                    record_count=len(records), photo_count=len(files),
                    size_bytes=size, sha256=digest,
                    last_batch_id=batches[-1].id if batches else prev_batch)
    db.session.add(bundle)
    audit(actor, "bundle.create", name, f"{len(records)} records, {len(files)} photos")
    db.session.commit()
    return bundle


def check_receipts() -> int:
    """Applies new receipts from the Console. Returns how many were new."""
    applied = 0
    for r in read_receipts(receipts_dir()):
        bundle = db.session.get(Bundle, r["seq"])
        if bundle is None or bundle.status == "imported":
            continue
        imported_at = utcnow()
        ok_ids = set(r.get("imported", []))
        # Confirm only records whose LATEST version was in this bundle; a
        # record edited again since then waits for a later receipt.
        for rec in db.session.scalars(
                db.select(Record).where(Record.bundle_seq == bundle.seq)):
            if rec.id in ok_ids and rec.exported_at is not None:
                rec.master_at = imported_at
        errors = r.get("errors") or []
        bundle.status = "imported" if not errors else "failed"
        bundle.imported_at = imported_at
        bundle.detail = (f"{len(ok_ids)} imported by {r.get('imported_by', '?')}"
                         + (f"; {len(errors)} errors: {errors[:5]}" if errors else ""))
        audit("console", "bundle.receipt", bundle.file_name, bundle.detail)
        applied += 1
    db.session.commit()
    return applied


def make_pack(bundles: list[Bundle]) -> Path:
    """Zips several bundle files into one 'pack' for a single download.
    Bundles are already compressed, so they are stored as-is."""
    folder = transfer_dir() / "packs"
    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.glob("*.zip"):  # keep only the latest pack
        old.unlink(missing_ok=True)
    path = folder / (f"jaww-pack-{bundles[0].seq:06d}-{bundles[-1].seq:06d}.zip")
    with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_STORED) as z:
        for b in bundles:
            src = transfer_dir() / b.file_name
            if src.exists():
                z.write(src, b.file_name)
    return path


def save_uploaded_receipts(files) -> tuple[int, list[str]]:
    """Saves receipt files uploaded in the browser into data\\receipts.
    Accepts single receipt-*.json files or a zip of them.
    Returns (saved_count, names_ignored)."""
    saved, bad = 0, []

    def keep(name: str, raw: bytes) -> None:
        nonlocal saved
        try:
            r = json.loads(raw.decode("utf-8"))
            assert r.get("format") == RECEIPT_FORMAT and isinstance(r.get("seq"), int)
        except Exception:  # noqa: BLE001 – anything unreadable is ignored
            bad.append(name)
            return
        receipts_dir().mkdir(parents=True, exist_ok=True)
        (receipts_dir() / receipt_name(r["seq"])).write_bytes(raw)
        saved += 1

    for f in files:
        name = f.filename or "file"
        raw = f.read()
        if name.lower().endswith(".zip"):
            try:
                with zipfile.ZipFile(io.BytesIO(raw)) as z:
                    for member in z.namelist():
                        if member.lower().endswith(".json"):
                            keep(member, z.read(member))
            except zipfile.BadZipFile:
                bad.append(name)
        else:
            keep(name, raw)
    return saved, bad


def run_cycle(actor: str = "auto") -> tuple[int, Bundle | None]:
    """Receipts first, then a new bundle if anything is waiting."""
    receipts = check_receipts()
    bundle = create_bundle(actor) if pending_count() else None
    return receipts, bundle
