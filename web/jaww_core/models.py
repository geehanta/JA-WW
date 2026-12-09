"""
models.py – the JA-WW database schema, shared by both applications.

  • HUB     (your PC, SQLite)   – staging copy + users/categories admin
  • CONSOLE (lab, SQL Server)   – master copy (JA_WW) + dashboards

Written with plain, portable SQLAlchemy types so the exact same models run
on SQLite and on SQL Server 2022.

Flow of synced data
    tablet ─▶ HUB  sync_batches (one row per sync call)
                   sync_inbox   (raw JSON exactly as received)
                   records + typed tables, barcodes, media
           ─▶ bundle zip in OneDrive ─▶ CONSOLE imports into SQL Server
           ◀─ receipt in OneDrive    ◀─ HUB marks records "in master"
"""
from __future__ import annotations

from datetime import datetime, timezone

from flask_sqlalchemy import SQLAlchemy
from sqlalchemy import (Boolean, DateTime, Float, ForeignKey, Integer, String,
                        Unicode, UnicodeText, true)
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, relationship


class Base(DeclarativeBase):
    pass


db = SQLAlchemy(model_class=Base)


def utcnow() -> datetime:
    """Naive UTC timestamp (SQL Server DATETIME2 has no time zone)."""
    return datetime.now(timezone.utc).replace(tzinfo=None)


# ============================================================== people & kit

class User(db.Model):
    """Collectors and portal staff. Created ONLY in the web portal.

    Roles
      admin      – portal (everything incl. users) + tablet app
      manager    – portal (data, dashboards, exports) + tablet app
      collector  – tablet app only
    """
    __tablename__ = "users"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    username: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    full_name: Mapped[str] = mapped_column(Unicode(120))
    role: Mapped[str] = mapped_column(String(20), default="collector")
    # bcrypt hash – the same hash is sent to tablets for offline sign-in.
    password_hash: Mapped[str] = mapped_column(String(100))
    active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow,
                                                 onupdate=utcnow)
    last_login_at: Mapped[datetime | None] = mapped_column(DateTime)

    # Roles managed in the HUB. ("viewer" exists only in the CONSOLE: lab
    # staff who may look at dashboards and records but change nothing.)
    ROLES = ("admin", "manager", "collector")

    @property
    def can_use_portal(self) -> bool:
        """Which roles may sign in to the web portal is set per app in
        config PORTAL_ROLES (Hub: admin, manager; Console: + viewer)."""
        from flask import current_app
        roles = current_app.config.get("PORTAL_ROLES", ("admin", "manager"))
        return bool(self.active and self.role in roles and self.password_hash)

    @property
    def role_label(self) -> str:
        return {"admin": "Administrator", "manager": "Data manager",
                "collector": "Field collector",
                "viewer": "Viewer (read-only)"}.get(self.role, self.role)


class Device(db.Model):
    """A tablet that has synced at least once."""
    __tablename__ = "devices"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    label: Mapped[str | None] = mapped_column(Unicode(120))
    last_user: Mapped[str | None] = mapped_column(String(64))
    last_ip: Mapped[str | None] = mapped_column(String(45))
    first_seen_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    last_seen_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)


class Category(db.Model):
    """Sampling category (Wastewater, Feces, …)."""
    __tablename__ = "categories"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    name: Mapped[str] = mapped_column(Unicode(120))
    template: Mapped[str] = mapped_column(String(32), default="basic")
    icon_key: Mapped[str] = mapped_column(String(32), default="science")
    # Inactive categories are hidden on tablets but their data is kept.
    active: Mapped[bool] = mapped_column(Boolean, default=True, server_default=true())
    built_in: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow,
                                                 onupdate=utcnow)

    TEMPLATES = {"wastewater": "Wastewater-style (water observations)",
                 "feces": "Feces-style (species & bags)",
                 "basic": "Basic (site, photo, bags, notes)"}
    ICONS = ("science", "drop", "paw", "bug", "eco", "soil")


# ==================================================================== syncing

class SyncBatch(db.Model):
    """One call to /sync/push from a tablet."""
    __tablename__ = "sync_batches"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    # CONSOLE only: the batch's id on the Hub (avoids importing it twice).
    hub_batch_id: Mapped[int | None] = mapped_column(Integer, index=True)
    received_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)
    username: Mapped[str] = mapped_column(String(64))
    device_id: Mapped[str | None] = mapped_column(String(64))
    client_ip: Mapped[str | None] = mapped_column(String(45))
    record_count: Mapped[int] = mapped_column(Integer, default=0)
    accepted: Mapped[int] = mapped_column(Integer, default=0)
    rejected: Mapped[int] = mapped_column(Integer, default=0)
    error: Mapped[str | None] = mapped_column(UnicodeText)


class SyncInbox(db.Model):
    """Staging area: every record payload exactly as the tablet sent it.

    Nothing is lost even if processing fails; failed rows can be fixed and
    re-processed later.
    """
    __tablename__ = "sync_inbox"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    batch_id: Mapped[int] = mapped_column(ForeignKey("sync_batches.id"), index=True)
    record_id: Mapped[str] = mapped_column(String(36), index=True)
    payload: Mapped[str] = mapped_column(UnicodeText)
    status: Mapped[str] = mapped_column(String(16), default="received")  # processed / error
    error: Mapped[str | None] = mapped_column(UnicodeText)
    received_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    processed_at: Mapped[datetime | None] = mapped_column(DateTime)


# ==================================================================== records

class Record(db.Model):
    """One saved form from a tablet. id = UUID made on the tablet."""
    __tablename__ = "records"

    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    category_id: Mapped[str] = mapped_column(ForeignKey("categories.id"), index=True)
    title: Mapped[str] = mapped_column(Unicode(200))
    collected_by: Mapped[str] = mapped_column(String(64), index=True)
    device_id: Mapped[str | None] = mapped_column(String(64))

    project_id: Mapped[str | None] = mapped_column(Unicode(120), index=True)
    project_code: Mapped[str | None] = mapped_column(Unicode(60))
    latitude: Mapped[float | None] = mapped_column(Float)
    longitude: Mapped[float | None] = mapped_column(Float)
    gps_accuracy_m: Mapped[float | None] = mapped_column(Float)
    start_time: Mapped[str | None] = mapped_column(String(5))  # HH:mm local
    end_time: Mapped[str | None] = mapped_column(String(5))
    completion: Mapped[int] = mapped_column(Integer, default=0)
    notes: Mapped[str | None] = mapped_column(UnicodeText)

    created_at: Mapped[datetime] = mapped_column(DateTime, index=True)   # on tablet (UTC)
    updated_at: Mapped[datetime] = mapped_column(DateTime)               # on tablet (UTC)
    first_received_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    last_received_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    sync_count: Mapped[int] = mapped_column(Integer, default=1)

    # Raw answers (JSON). Lossless copy of everything the tablet sent.
    data_json: Mapped[str] = mapped_column(UnicodeText)

    # ---- hand-over to the master database (used by the HUB) -----------------
    # Set when the record is written into a bundle; cleared again whenever the
    # record changes (re-sync, late photo) so it goes into the next bundle.
    exported_at: Mapped[datetime | None] = mapped_column(DateTime)
    bundle_seq: Mapped[int | None] = mapped_column(Integer)
    # Set when the CONSOLE's receipt confirms this version is in SQL Server.
    master_at: Mapped[datetime | None] = mapped_column(DateTime)

    category: Mapped[Category] = relationship()
    barcodes: Mapped[list["Barcode"]] = relationship(
        back_populates="record", cascade="all, delete-orphan")
    media: Mapped[list["Media"]] = relationship(
        back_populates="record", cascade="all, delete-orphan")


class WastewaterSample(db.Model):
    """Typed columns for wastewater records (1:1 with records)."""
    __tablename__ = "wastewater_samples"

    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), primary_key=True)
    location: Mapped[str | None] = mapped_column(Unicode(40))
    precipitation_24h: Mapped[str | None] = mapped_column(String(8))
    contamination: Mapped[str | None] = mapped_column(Unicode(200))   # "A; B"
    permanence: Mapped[str | None] = mapped_column(String(32))
    surroundings: Mapped[str | None] = mapped_column(Unicode(200))
    water_color: Mapped[str | None] = mapped_column(String(32))
    water_coloration: Mapped[str | None] = mapped_column(String(32))
    water_clarity: Mapped[str | None] = mapped_column(String(32))
    water_odor: Mapped[str | None] = mapped_column(Unicode(200))
    observed_flow: Mapped[str | None] = mapped_column(String(32))
    depth_cm: Mapped[float | None] = mapped_column(Float)
    water_temp_c: Mapped[float | None] = mapped_column(Float)
    water_ph: Mapped[float | None] = mapped_column(Float)
    air_temp_c: Mapped[float | None] = mapped_column(Float)
    humidity_pct: Mapped[float | None] = mapped_column(Float)
    wind_force_bft: Mapped[int | None] = mapped_column(Integer)
    wind_direction: Mapped[str | None] = mapped_column(String(4))
    weather: Mapped[str | None] = mapped_column(String(32))
    rain_24h_mm: Mapped[float | None] = mapped_column(Float)


class FecesSample(db.Model):
    """Typed columns for feces field-sampling records (1:1 with records)."""
    __tablename__ = "feces_samples"

    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), primary_key=True)
    species: Mapped[str | None] = mapped_column(Unicode(60))
    bags_collected: Mapped[int | None] = mapped_column(Integer)
    air_temp_c: Mapped[float | None] = mapped_column(Float)
    humidity_pct: Mapped[float | None] = mapped_column(Float)
    weather: Mapped[str | None] = mapped_column(String(32))
    rain_24h_mm: Mapped[float | None] = mapped_column(Float)


class Barcode(db.Model):
    """One bag barcode. Lets us spot the same bag used twice."""
    __tablename__ = "barcodes"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    code: Mapped[str] = mapped_column(Unicode(120), index=True)

    record: Mapped[Record] = relationship(back_populates="barcodes")


class Media(db.Model):
    """One photo. Created as 'expected' when the record arrives; marked
    received when the file itself is uploaded."""
    __tablename__ = "media"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    field_key: Mapped[str] = mapped_column(String(64))
    file_name: Mapped[str] = mapped_column(Unicode(200))
    stored_path: Mapped[str | None] = mapped_column(Unicode(400))
    size_bytes: Mapped[int | None] = mapped_column(Integer)
    sha256: Mapped[str | None] = mapped_column(String(64))
    received: Mapped[bool] = mapped_column(Boolean, default=False)
    received_at: Mapped[datetime | None] = mapped_column(DateTime)

    record: Mapped[Record] = relationship(back_populates="media")


class Bundle(db.Model):
    """HUB: one zip written to the OneDrive transfer folder.
    CONSOLE: one zip imported (same table, filled from the manifest)."""
    __tablename__ = "bundles"

    seq: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=False)
    file_name: Mapped[str] = mapped_column(String(80))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow)
    created_by: Mapped[str | None] = mapped_column(String(64))
    record_count: Mapped[int] = mapped_column(Integer, default=0)
    photo_count: Mapped[int] = mapped_column(Integer, default=0)
    size_bytes: Mapped[int] = mapped_column(Integer, default=0)
    sha256: Mapped[str | None] = mapped_column(String(64))
    # Highest sync_batches.id included, so the next bundle carries only newer.
    last_batch_id: Mapped[int] = mapped_column(Integer, default=0)
    status: Mapped[str] = mapped_column(String(16), default="written")  # written / imported / failed
    # HUB: last time the zip was downloaded from the Transfer page.
    downloaded_at: Mapped[datetime | None] = mapped_column(DateTime)
    imported_at: Mapped[datetime | None] = mapped_column(DateTime)
    detail: Mapped[str | None] = mapped_column(UnicodeText)


class AuditLog(db.Model):
    """Who did what in the portal (user changes, exports, …)."""
    __tablename__ = "audit_log"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, index=True)
    actor: Mapped[str] = mapped_column(String(64))
    action: Mapped[str] = mapped_column(String(60))
    target: Mapped[str | None] = mapped_column(Unicode(200))
    detail: Mapped[str | None] = mapped_column(UnicodeText)


def audit(actor: str, action: str, target: str | None = None,
          detail: str | None = None) -> None:
    """Adds an audit row to the current session (caller commits)."""
    db.session.add(AuditLog(actor=actor, action=action, target=target, detail=detail))


def add_missing_columns() -> None:
    """Tiny SQLite 'migration': adds columns introduced in newer versions to
    an existing database file, so upgrades never require deleting data.
    (SQL Server schemas are managed with T-SQL scripts instead.)"""
    from sqlalchemy import inspect
    engine = db.engine
    if engine.dialect.name != "sqlite":
        return
    insp = inspect(engine)
    with engine.begin() as conn:
        for table in Base.metadata.sorted_tables:
            if not insp.has_table(table.name):
                continue
            have = {c["name"] for c in insp.get_columns(table.name)}
            for col in table.columns:
                if col.name in have:
                    continue
                ddl = col.type.compile(engine.dialect)
                default = ""
                if isinstance(col.type, Boolean):  # NOT NULL needs a value
                    on = col.default is not None and col.default.arg is True
                    default = f" DEFAULT {1 if on else 0}"
                conn.exec_driver_sql(
                    f'ALTER TABLE "{table.name}" ADD COLUMN "{col.name}" {ddl}{default}')
