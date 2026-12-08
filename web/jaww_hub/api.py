"""
api.py – HUB: JSON endpoints used by the tablets.

Mounted twice:
  /api/v1/...   – the versioned paths (new app versions)
  /...          – the original paths the current app build already uses

Endpoints
  GET  /health            reachability check (no sign-in)
  POST /auth/login        {username, password} -> {token, user}
  GET  /sync/users        roster for offline sign-in on tablets
  POST /sync/push         {records:[...]} -> {accepted:[ids], rejected:[...]}
  POST /media/upload      multipart: record_id, field_key, file
  GET  /sync/categories   categories managed in the portal (app >= 1.1)
"""
from __future__ import annotations

import hashlib
import json

from flask import Blueprint, current_app, g, jsonify, request
from werkzeug.utils import secure_filename

from jaww_core.models import (Category, Device, Media, Record, SyncBatch,
                              SyncInbox, User, db, utcnow)
from jaww_core.processing import PayloadError, process_payload
from jaww_core.security import api_auth_required, authenticate, issue_token

api = Blueprint("api", __name__)


def _device_id() -> str:
    """Tablets send X-Device-Id (app ≥ 1.1). Older builds: one id per user."""
    return (request.headers.get("X-Device-Id")
            or f"legacy-{getattr(g, 'api_user', None) and g.api_user.username}")[:64]


def _touch_device(device_id: str, username: str) -> None:
    dev = db.session.get(Device, device_id) or Device(id=device_id)
    dev.last_user = username
    dev.last_ip = request.remote_addr
    dev.last_seen_at = utcnow()
    db.session.add(dev)


# ---------------------------------------------------------------------------

@api.get("/health")
def health():
    """Used by the app's "Test connection" button."""
    db.session.execute(db.text("SELECT 1"))
    return jsonify(status="ok", time=utcnow().isoformat() + "Z")


@api.post("/auth/login")
def login():
    body = request.get_json(silent=True) or {}
    user = authenticate(body.get("username", ""), body.get("password", ""))
    if user is None:
        return jsonify(error="wrong username or password"), 401
    user.last_login_at = utcnow()
    db.session.commit()
    return jsonify(
        token=issue_token(user),
        user={"username": user.username, "full_name": user.full_name,
              "role": user.role_label},
    )


@api.get("/sync/users")
@api_auth_required
def roster():
    """Active users + bcrypt hashes so any tablet can sign anyone in offline.
    Disabled users are listed with active=false so tablets lock them out."""
    users = db.session.scalars(db.select(User)).all()
    return jsonify(users=[
        {"username": u.username, "full_name": u.full_name,
         "role": u.role_label, "active": u.active,
         "password_hash": u.password_hash if u.active else None,
         "updated_at": u.updated_at.isoformat() + "Z"}
        for u in users
    ])


@api.get("/sync/categories")
@api_auth_required
def categories():
    """Categories managed in the portal; inactive ones are hidden on tablets."""
    cats = db.session.scalars(db.select(Category).order_by(Category.created_at)).all()
    return jsonify(categories=[
        {"id": c.id, "name": c.name, "template": c.template,
         "icon_key": c.icon_key, "active": c.active,
         "updated_at": c.updated_at.isoformat() + "Z"}
        for c in cats
    ])


@api.post("/sync/push")
@api_auth_required
def push():
    body = request.get_json(silent=True) or {}
    payloads = body.get("records")
    if not isinstance(payloads, list):
        return jsonify(error="records must be a list"), 400

    device_id = _device_id()
    batch = SyncBatch(username=g.api_user.username, device_id=device_id,
                      client_ip=request.remote_addr, record_count=len(payloads))
    db.session.add(batch)
    _touch_device(device_id, g.api_user.username)
    db.session.flush()  # batch.id

    accepted, rejected = [], []
    for p in payloads:
        rid = str((p or {}).get("id", ""))[:36]
        # 1. Stage the raw payload first – never lose what was sent.
        inbox = SyncInbox(batch_id=batch.id, record_id=rid,
                          payload=json.dumps(p, ensure_ascii=False))
        db.session.add(inbox)
        db.session.flush()
        # 2. Process it into the real tables, isolated in a savepoint so one
        #    bad record cannot spoil the rest of the batch.
        try:
            with db.session.begin_nested():
                process_payload(p, g.api_user.username, device_id)
            inbox.status, inbox.processed_at = "processed", utcnow()
            accepted.append(rid)
        except (PayloadError, Exception) as exc:  # noqa: BLE001
            inbox.status, inbox.error = "error", str(exc)[:500]
            rejected.append({"id": rid, "error": str(exc)[:200]})

    batch.accepted, batch.rejected = len(accepted), len(rejected)
    if rejected:
        batch.error = "; ".join(f"{r['id']}: {r['error']}" for r in rejected)[:2000]
    db.session.commit()
    return jsonify(accepted=accepted, rejected=rejected, batch_id=batch.id)


@api.post("/media/upload")
@api_auth_required
def upload_media():
    rid = request.form.get("record_id", "")[:36]
    field_key = request.form.get("field_key", "")[:64]
    file = request.files.get("file")
    if not file or not rid:
        return jsonify(error="record_id and file are required"), 400
    record = db.session.get(Record, rid)
    if record is None:
        return jsonify(error="unknown record; push the record first"), 404

    name = secure_filename(file.filename or "photo.jpg")
    folder = current_app.config["MEDIA_DIR"] / rid
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / name
    file.save(path)
    content = path.read_bytes()

    media = db.session.scalar(db.select(Media).filter_by(
        record_id=rid, field_key=field_key, file_name=file.filename)) or \
        db.session.scalar(db.select(Media).filter_by(record_id=rid, file_name=name))
    if media is None:  # not declared in the record – keep it anyway
        media = Media(record_id=rid, field_key=field_key, file_name=name)
        db.session.add(media)
    media.stored_path = str(path)
    media.size_bytes = len(content)
    media.sha256 = hashlib.sha256(content).hexdigest()
    media.received, media.received_at = True, utcnow()
    # A late photo changes the record: send it to the lab again with the photo.
    record.exported_at = None
    record.master_at = None
    db.session.commit()
    return jsonify(status="ok", media_id=media.id)
