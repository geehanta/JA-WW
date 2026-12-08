"""
processing.py – turns a raw record payload (from sync_inbox) into rows in
records, wastewater_samples / feces_samples, barcodes and media.

Every step is an UPSERT keyed by the tablet's record UUID, so a record that
is synced again (e.g. after an edit) simply updates the existing rows.

Used by BOTH apps:
  • HUB     – when a tablet pushes records
  • CONSOLE – when a bundle is imported into SQL Server
so the master tables are filled by exactly the same rules.
"""
from __future__ import annotations

import json
from datetime import datetime, timezone

from .models import (Barcode, Category, FecesSample, Media, Record,
                     WastewaterSample, db, utcnow)

# Built-in categories, created automatically the first time they are seen.
KNOWN_CATEGORIES = {
    "wastewater": ("Wastewater Sampling", "wastewater", "drop"),
    "feces": ("Feces Field Sampling", "feces", "paw"),
}


class PayloadError(ValueError):
    """The payload is unusable (missing id, bad JSON shape, …)."""


# ------------------------------------------------------------------- helpers

def _dt(value) -> datetime:
    """ISO-8601 string from the tablet → naive UTC datetime."""
    if not value:
        return utcnow()
    try:
        d = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except ValueError:
        return utcnow()
    if d.tzinfo is not None:  # convert to UTC, then drop the zone
        d = d.astimezone(timezone.utc).replace(tzinfo=None)
    return d


def _num(value) -> float | None:
    try:
        return None if value in (None, "") else float(value)
    except (TypeError, ValueError):
        return None


def _int(value) -> int | None:
    n = _num(value)
    return None if n is None else int(round(n))


def _str(value, limit: int | None = None) -> str | None:
    if value in (None, ""):
        return None
    s = str(value).strip()
    return s[:limit] if limit else s


def _join(value) -> str | None:
    """Multi-select list → "A; B" for the typed tables."""
    if isinstance(value, list):
        return "; ".join(str(v) for v in value) or None
    return _str(value)


# ---------------------------------------------------------------- processing

def ensure_category(category_id: str) -> Category:
    cat = db.session.get(Category, category_id)
    if cat is None:
        name, template, icon = KNOWN_CATEGORIES.get(
            category_id, (category_id.replace("_", " ").title(), "basic", "science"))
        cat = Category(id=category_id, name=name, template=template, icon_key=icon,
                       built_in=category_id in KNOWN_CATEGORIES)
        db.session.add(cat)
        db.session.flush()
    return cat


def seed_categories() -> None:
    """Makes sure the built-in study categories exist (called at start-up)."""
    for cid in KNOWN_CATEGORIES:
        ensure_category(cid)
    db.session.commit()


def record_to_payload(rec: Record) -> dict:
    """The inverse of process_payload: a stored record back into the payload
    shape the tablets send. Bundles carry records in this shape so the
    CONSOLE can import them with process_payload()."""
    return {
        "id": rec.id,
        "category_id": rec.category_id,
        "title": rec.title,
        "completion": rec.completion,
        "latitude": rec.latitude,
        "longitude": rec.longitude,
        "collected_by": rec.collected_by,
        "device_id": rec.device_id,
        "created_at": rec.created_at.isoformat() + "Z",
        "updated_at": rec.updated_at.isoformat() + "Z",
        "data": json.loads(rec.data_json or "{}"),
    }


def process_payload(p: dict, username: str, device_id: str | None) -> Record:
    """Upserts one record payload. Raises PayloadError if unusable."""
    rid = _str(p.get("id"))
    cid = _str(p.get("category_id"))
    if not rid or len(rid) > 36:
        raise PayloadError("missing or invalid id")
    if not cid:
        raise PayloadError("missing category_id")
    data = p.get("data")
    if not isinstance(data, dict):
        raise PayloadError("data must be an object")

    ensure_category(cid)

    rec = db.session.get(Record, rid)
    is_new = rec is None
    if is_new:
        rec = Record(id=rid, first_received_at=utcnow(), sync_count=0)
        db.session.add(rec)

    # ---- common columns
    rec.category_id = cid
    rec.title = _str(p.get("title"), 200) or cid
    rec.collected_by = _str(p.get("collected_by"), 64) or username
    rec.device_id = device_id
    rec.project_id = _str(data.get("project_id"), 120)
    rec.project_code = _str(data.get("project_code"), 60)
    rec.latitude = _num(p.get("latitude", data.get("latitude")))
    rec.longitude = _num(p.get("longitude", data.get("longitude")))
    rec.gps_accuracy_m = _num(data.get("gps_accuracy_m"))
    rec.start_time = _str(data.get("start_time"), 5)
    rec.end_time = _str(data.get("end_time"), 5)
    rec.completion = _int(p.get("completion")) or 0
    rec.notes = _str(data.get("notes"))
    rec.created_at = _dt(p.get("created_at"))
    rec.updated_at = _dt(p.get("updated_at"))
    rec.last_received_at = utcnow()
    rec.sync_count = (rec.sync_count or 0) + 1
    rec.data_json = json.dumps(data, ensure_ascii=False)
    rec.exported_at = None  # changed → goes into the next bundle again
    rec.master_at = None    # …and the master copy is now out of date

    # ---- typed table for the category's template
    template = ensure_category(cid).template
    if template == "wastewater":
        row = db.session.get(WastewaterSample, rid) or WastewaterSample(record_id=rid)
        row.location = _str(data.get("location"), 40)
        row.precipitation_24h = _str(data.get("precipitation_24h"), 8)
        row.contamination = _join(data.get("contamination"))
        row.permanence = _str(data.get("permanence"), 32)
        row.surroundings = _join(data.get("surroundings"))
        row.water_color = _str(data.get("water_color"), 32)
        row.water_coloration = _str(data.get("water_coloration"), 32)
        row.water_clarity = _str(data.get("water_clarity"), 32)
        row.water_odor = _join(data.get("water_odor"))
        row.observed_flow = _str(data.get("observed_flow"), 32)
        row.depth_cm = _num(data.get("depth_cm"))
        row.water_temp_c = _num(data.get("water_temp_c"))
        row.water_ph = _num(data.get("water_ph"))
        row.air_temp_c = _num(data.get("air_temp"))
        row.humidity_pct = _num(data.get("humidity"))
        row.wind_force_bft = _int(data.get("wind_force_bft"))
        row.wind_direction = _str(data.get("wind_direction"), 4)
        row.weather = _str(data.get("weather"), 32)
        row.rain_24h_mm = _num(data.get("rain_24h_mm"))
        db.session.add(row)
    elif template == "feces":
        row = db.session.get(FecesSample, rid) or FecesSample(record_id=rid)
        row.species = _str(data.get("species"), 60)
        row.bags_collected = _int(data.get("bags_collected"))
        row.air_temp_c = _num(data.get("air_temp"))
        row.humidity_pct = _num(data.get("humidity"))
        row.weather = _str(data.get("weather"), 32)
        row.rain_24h_mm = _num(data.get("rain_24h_mm"))
        db.session.add(row)

    # ---- barcodes: replace with the tablet's current list
    codes = data.get("barcodes") or []
    rec.barcodes = [Barcode(code=str(c)[:120]) for c in dict.fromkeys(codes) if c]

    # ---- media: any list of *.jpg names is a photo field
    expected = {
        (key, str(name))
        for key, val in data.items()
        if isinstance(val, list)
        for name in val
        if str(name).lower().endswith((".jpg", ".jpeg", ".png"))
    }
    existing = {(m.field_key, m.file_name): m for m in rec.media}
    for key_name, m in existing.items():
        if key_name not in expected:
            rec.media.remove(m)  # photo deleted on the tablet
    for key, name in expected - existing.keys():
        rec.media.append(Media(field_key=key, file_name=name, received=False))

    return rec
