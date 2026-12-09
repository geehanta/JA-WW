"""
health.py – data-quality checks run against the master database.

Each check returns a Check with a count, a severity and up to 50 example
records (with links), so problems can be found and fixed at the source.
Thresholds live in config.HEALTH.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import timedelta

from flask import current_app
from sqlalchemy import and_, func, or_

from jaww_core.models import (Barcode, Bundle, Device, FecesSample, Media,
                              Record, WastewaterSample, db, utcnow)

from .importer import sequence_gaps

LIMIT = 50


@dataclass
class Check:
    key: str
    title: str
    explain: str
    severity: str  # "error" | "warn" | "info"
    count: int = 0
    rows: list[tuple] = field(default_factory=list)  # (record, detail)

    @property
    def ok(self) -> bool:
        return self.count == 0


def _records_check(key, title, explain, severity, where, detail=lambda r: "") -> Check:
    count = db.session.scalar(db.select(func.count(Record.id)).where(where)) or 0
    rows = db.session.scalars(
        db.select(Record).where(where).order_by(Record.created_at.desc()).limit(LIMIT)).all()
    return Check(key, title, explain, severity, count, [(r, detail(r)) for r in rows])


def _range_check(key, title, model, column, lo, hi, unit) -> Check:
    stmt = (db.select(Record, column)
            .join(model, model.record_id == Record.id)
            .where(column.is_not(None), or_(column < lo, column > hi)))
    rows = db.session.execute(stmt.order_by(Record.created_at.desc()).limit(LIMIT)).all()
    count = db.session.scalar(db.select(func.count()).select_from(stmt.subquery())) or 0
    rng = f"{lo:g}–{hi:g}{(' ' + unit) if unit else ''}"
    return Check(key, title, f"Values outside {rng}: likely typing or meter errors.",
                 "warn", count, [(r, f"{v:g} {unit}".strip()) for r, v in rows])


def run_checks() -> list[Check]:
    h = current_app.config["HEALTH"]
    checks: list[Check] = []

    checks.append(_records_check(
        "project", "Missing Project-ID",
        "Project-ID is the only required field; these records can't be linked to a project.",
        "error", or_(Record.project_id.is_(None), Record.project_id == "")))

    # Barcodes used on more than one record.
    dupes = db.session.execute(
        db.select(Barcode.code, func.count(func.distinct(Barcode.record_id)))
        .group_by(Barcode.code)
        .having(func.count(func.distinct(Barcode.record_id)) > 1)).all()
    dupe_codes = {code: n for code, n in dupes}
    rows = []
    if dupe_codes:
        for b in db.session.scalars(
                db.select(Barcode).where(Barcode.code.in_(list(dupe_codes)[:200]))
                .order_by(Barcode.code).limit(LIMIT)).all():
            rows.append((b.record, f"{b.code} (on {dupe_codes[b.code]} records)"))
    checks.append(Check("barcodes", "Duplicate bag barcodes",
                        "The same barcode on different samples: a bag was re-used or a scan went to the wrong record.",
                        "error", len(dupe_codes), rows))

    checks.append(_range_check("ph", "pH out of range", WastewaterSample,
                               WastewaterSample.water_ph, *h["ph"], ""))
    checks.append(_range_check("wtemp", "Water temperature out of range", WastewaterSample,
                               WastewaterSample.water_temp_c, *h["water_temp_c"], "°C"))
    checks.append(_range_check("depth", "Depth out of range", WastewaterSample,
                               WastewaterSample.depth_cm, *h["depth_cm"], "cm"))
    checks.append(_range_check("atemp", "Air temperature out of range", WastewaterSample,
                               WastewaterSample.air_temp_c, *h["air_temp_c"], "°C"))

    checks.append(_records_check(
        "nogps", "No GPS position",
        "Location was off or no fix was obtained; the sample can't be mapped.",
        "warn", Record.latitude.is_(None)))
    acc = h["gps_accuracy_m"]
    checks.append(_records_check(
        "gpsacc", f"Poor GPS accuracy (worse than ±{acc:.0f} m)",
        "Position may be off by more than the sampling-site size.",
        "info", Record.gps_accuracy_m > acc,
        lambda r: f"±{r.gps_accuracy_m:.0f} m"))

    # Photos declared in a record but never received.
    mrows = db.session.scalars(
        db.select(Media).where(Media.received.is_(False)).limit(LIMIT)).all()
    mcount = db.session.scalar(
        db.select(func.count(Media.id)).where(Media.received.is_(False))) or 0
    checks.append(Check("photos", "Photos expected but not received",
                        "The tablet recorded a photo but the file never reached the master. "
                        "Usually it is still on the tablet or Hub: sync again.",
                        "warn", mcount, [(m.record, m.field_key) for m in mrows]))

    low = h["low_completion"]
    checks.append(_records_check(
        "complete", f"Mostly empty forms (below {low}% complete)",
        "Optional fields were skipped; check with the collector if this is expected.",
        "info", Record.completion < low, lambda r: f"{r.completion}%"))

    checks.append(_records_check(
        "species", "Feces sample without species",
        "Species is the key variable for feces samples.",
        "warn", and_(Record.category_id == "feces",
                     ~Record.id.in_(db.select(FecesSample.record_id)
                                    .where(FecesSample.species.is_not(None))))))

    # Bundles that never arrived / failed.
    gaps = sequence_gaps()
    checks.append(Check("gaps", "Missing bundles",
                        "Bundle numbers that were skipped: download them again from the Hub "
                        "(Transfer page → Download) and import.",
                        "error", len(gaps), [(None, f"Bundle #{n}") for n in gaps[:LIMIT]]))
    failed = db.session.scalars(db.select(Bundle).filter_by(status="failed")).all()
    checks.append(Check("failed", "Bundles imported with errors",
                        "Some records in these bundles could not be imported; see the detail.",
                        "error", len(failed), [(None, f"#{b.seq}: {b.detail}") for b in failed]))

    quiet = h["quiet_tablet_days"]
    since = utcnow() - timedelta(days=quiet)
    qdev = db.session.scalars(db.select(Device).where(Device.last_seen_at < since)).all()
    checks.append(Check("tablets", f"Tablets quiet for {quiet}+ days",
                        "No sync from these tablets recently: data may be waiting on them.",
                        "info", len(qdev),
                        [(None, f"{d.label or d.id} · last user {d.last_user}") for d in qdev]))
    return checks


def table_counts() -> list[tuple[str, int]]:
    """Row counts for the database status card."""
    from jaww_core.models import Base
    out = []
    for t in Base.metadata.sorted_tables:
        out.append((t.name, db.session.scalar(db.select(func.count()).select_from(t)) or 0))
    return out


def database_size() -> str | None:
    """Size of the master database (SQL Server or SQLite), if available."""
    engine = db.engine
    try:
        if engine.dialect.name == "mssql":
            mb = db.session.scalar(db.text(
                "SELECT CAST(SUM(size) * 8.0 / 1024 AS DECIMAL(12,1)) FROM sys.database_files"))
            return f"{mb} MB"
        if engine.dialect.name == "sqlite":
            from pathlib import Path
            p = Path(engine.url.database)
            return f"{p.stat().st_size / 1024 / 1024:.1f} MB" if p.exists() else None
    except Exception:  # noqa: BLE001 – permission or driver differences
        return None
    return None
