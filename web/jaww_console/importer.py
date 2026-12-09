"""
importer.py – loads Hub bundles into the master database and writes the
receipts that go back to the Hub.

Accepted files
  • a single bundle   jaww-bundle-000123.zip
  • a pack           jaww-pack-000120-000123.zip  (several bundles in one zip,
                     as downloaded from the Hub's Transfer page)

Rules that keep the master database correct
  1. Every bundle is verified (checksums) before anything is written.
  2. Bundles inside a pack are imported in sequence order.
  3. Re-importing a bundle is harmless: everything is an upsert.
  4. A record is never overwritten by an OLDER version of itself (e.g. if
     bundle 5 is imported after bundle 7) – the stale copy is skipped.
  5. Each record is imported in its own savepoint: one bad record can't
     spoil the rest; it is listed in the receipt's "errors".
  6. Missing bundle numbers (gaps) are reported on the Bundles page.
"""
from __future__ import annotations

import json
import shutil
import tempfile
import zipfile
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path

from flask import current_app

from jaww_core.bundles import open_bundle, sha256_bytes, write_receipt
from jaww_core.models import (Bundle, Category, Device, Media, Record,
                              SyncBatch, User, audit, db, utcnow)
from jaww_core.processing import PayloadError, process_payload


@dataclass
class BundleResult:
    """Outcome of importing one bundle (also the receipt's content)."""
    seq: int
    file_name: str
    imported: list[str] = field(default_factory=list)   # record ids now in master
    stale: list[str] = field(default_factory=list)      # older copies skipped
    errors: list[dict] = field(default_factory=list)    # {"id","error"}
    photos: int = 0
    already: bool = False                               # imported before
    receipt: Path | None = None


class ImportError_(Exception):
    """The file can't be imported at all (not a bundle, damaged, …)."""


# ----------------------------------------------------------------- utilities

def _parse_dt(value) -> datetime | None:
    if not value:
        return None
    try:
        d = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except ValueError:
        return None
    return d.astimezone(timezone.utc).replace(tzinfo=None) if d.tzinfo else d


def bundles_in(path: Path, workdir: Path) -> list[Path]:
    """Returns the bundle zip(s) inside `path` (a bundle or a pack)."""
    try:
        z = zipfile.ZipFile(path)
    except zipfile.BadZipFile as exc:
        raise ImportError_(f"{path.name}: not a zip file") from exc
    with z:
        names = z.namelist()
        if "manifest.json" in names:       # a single bundle
            return [path]
        inner = sorted(n for n in names if n.lower().endswith(".zip"))
        if not inner:
            raise ImportError_(f"{path.name}: contains no JA-WW bundles")
        out = []
        for n in inner:                    # a pack: extract each bundle
            target = workdir / Path(n).name
            with z.open(n) as src, open(target, "wb") as dst:
                shutil.copyfileobj(src, dst)
            out.append(target)
        return out


# -------------------------------------------------------------- the importer

def import_file(path: Path, actor: str, original_name: str | None = None
                ) -> list[BundleResult]:
    """Imports a bundle or pack file. Returns one result per bundle."""
    results: list[BundleResult] = []
    with tempfile.TemporaryDirectory() as tmp:
        bundle_paths = bundles_in(path, Path(tmp))
        # Verify and read every manifest first; import in sequence order.
        opened = []
        for bp in bundle_paths:
            try:
                manifest, z = open_bundle(bp)
            except (ValueError, KeyError, zipfile.BadZipFile) as exc:
                raise ImportError_(str(exc)) from exc
            opened.append((manifest["seq"], bp, manifest, z))
        opened.sort(key=lambda t: t[0])
        for _seq, bp, manifest, z in opened:
            with z:
                results.append(_import_bundle(bp.name, manifest, z, actor))

    # Keep a copy of what was imported (audit trail).
    archive = current_app.config["ARCHIVE_DIR"]
    archive.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path, archive / (original_name or path.name))
    return results


def _import_bundle(file_name: str, manifest: dict, z: zipfile.ZipFile,
                   actor: str) -> BundleResult:
    seq = int(manifest["seq"])
    res = BundleResult(seq=seq, file_name=file_name)
    previous = db.session.get(Bundle, seq)
    res.already = previous is not None and previous.status == "imported"

    # ---- reference data first: categories, users, devices -------------------
    for c in json.loads(z.read("categories.json")):
        cat = db.session.get(Category, c["id"]) or Category(id=c["id"])
        cat.name, cat.template = c["name"], c.get("template", "basic")
        cat.icon_key = c.get("icon_key", "science")
        cat.active = bool(c.get("active", True))
        cat.built_in = bool(c.get("built_in", False))
        db.session.add(cat)

    for u in json.loads(z.read("users.json")):
        user = db.session.scalar(db.select(User).filter_by(username=u["username"]))
        if user is None:
            # No password: Hub users can't sign in to the Console until an
            # administrator sets a Console password for them (Access page).
            user = User(username=u["username"], password_hash="")
            db.session.add(user)
        user.full_name = u.get("full_name") or u["username"]
        if user.role != "viewer":          # Console-only viewers keep their role
            user.role = u.get("role", "collector")
        user.active = bool(u.get("active", True))

    for d in json.loads(z.read("devices.json")):
        dev = db.session.get(Device, d["id"]) or Device(id=d["id"])
        dev.label = d.get("label") or dev.label
        dev.last_user = d.get("last_user")
        dev.first_seen_at = _parse_dt(d.get("first_seen_at")) or dev.first_seen_at or utcnow()
        dev.last_seen_at = _parse_dt(d.get("last_seen_at")) or utcnow()
        db.session.add(dev)
    db.session.flush()

    # ---- records (each in its own savepoint) ---------------------------------
    for line in z.read("records.jsonl").decode("utf-8").splitlines():
        if not line.strip():
            continue
        p = json.loads(line)
        rid = str(p.get("id", ""))[:36]
        try:
            existing = db.session.get(Record, rid)
            incoming = _parse_dt(p.get("updated_at"))
            if existing and incoming and existing.updated_at and existing.updated_at > incoming:
                res.stale.append(rid)      # master already has a newer version
                res.imported.append(rid)   # …which is fine for the Hub
                continue
            with db.session.begin_nested():
                process_payload(p, p.get("collected_by") or "unknown", p.get("device_id"))
            res.imported.append(rid)
        except (PayloadError, Exception) as exc:  # noqa: BLE001
            res.errors.append({"id": rid, "error": str(exc)[:300]})
    db.session.flush()

    # ---- photos ---------------------------------------------------------------
    media_root: Path = current_app.config["MEDIA_DIR"]
    for name in z.namelist():
        parts = name.split("/")
        if len(parts) != 3 or parts[0] != "photos" or not parts[2]:
            continue
        rid, fname = parts[1], parts[2]
        if rid not in res.imported or rid in res.stale:
            continue
        data = z.read(name)
        folder = media_root / rid
        folder.mkdir(parents=True, exist_ok=True)
        (folder / fname).write_bytes(data)
        m = db.session.scalar(db.select(Media).filter_by(record_id=rid, file_name=fname))
        if m is None:
            m = Media(record_id=rid, field_key="photo", file_name=fname)
            db.session.add(m)
        m.stored_path = str(folder / fname)
        m.size_bytes, m.sha256 = len(data), sha256_bytes(data)
        m.received, m.received_at = True, utcnow()
        res.photos += 1

    # ---- sync history from the Hub ----------------------------------------------
    for line in z.read("sync_batches.jsonl").decode("utf-8").splitlines():
        if not line.strip():
            continue
        b = json.loads(line)
        if db.session.scalar(db.select(SyncBatch).filter_by(hub_batch_id=b["hub_batch_id"])):
            continue
        db.session.add(SyncBatch(
            hub_batch_id=b["hub_batch_id"], received_at=_parse_dt(b["received_at"]) or utcnow(),
            username=b["username"], device_id=b.get("device_id"),
            record_count=b.get("record_count", 0), accepted=b.get("accepted", 0),
            rejected=b.get("rejected", 0), error=b.get("error")))

    # ---- bundle row + receipt ------------------------------------------------------
    bundle = previous or Bundle(seq=seq, file_name=file_name)
    bundle.file_name = file_name
    bundle.created_at = _parse_dt(manifest.get("created_at")) or utcnow()
    bundle.created_by = manifest.get("created_by")
    bundle.record_count = manifest.get("counts", {}).get("records", 0)
    bundle.photo_count = manifest.get("counts", {}).get("photos", 0)
    bundle.status = "imported" if not res.errors else "failed"
    bundle.imported_at = utcnow()
    bundle.detail = (f"{len(res.imported)} imported, {len(res.stale)} older copies skipped, "
                     f"{len(res.errors)} errors, {res.photos} photos")
    db.session.add(bundle)
    audit(actor, "bundle.import", file_name, bundle.detail)
    db.session.commit()

    res.receipt = write_receipt(current_app.config["RECEIPT_DIR"], {
        "seq": seq,
        "bundle_file": file_name,
        "imported": res.imported,
        "errors": res.errors,
        "imported_at": utcnow().isoformat() + "Z",
        "imported_by": actor,
    })
    return res


def receipts_zip(seqs: list[int]) -> Path:
    """Zips the receipts for these bundle numbers for one download."""
    from jaww_core.bundles import receipt_name
    folder: Path = current_app.config["RECEIPT_DIR"]
    out = folder / "downloads"
    out.mkdir(parents=True, exist_ok=True)
    for old in out.glob("*.zip"):
        old.unlink(missing_ok=True)
    path = out / f"jaww-receipts-{min(seqs):06d}-{max(seqs):06d}.zip"
    with zipfile.ZipFile(path, "w") as zf:
        for s in seqs:
            r = folder / receipt_name(s)
            if r.exists():
                zf.write(r, r.name)
    return path


def sequence_gaps() -> list[int]:
    """Bundle numbers below the highest imported one that never arrived."""
    seqs = set(db.session.scalars(db.select(Bundle.seq)).all())
    if not seqs:
        return []
    return [n for n in range(1, max(seqs)) if n not in seqs]
