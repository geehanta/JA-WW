"""
portal.py – HUB admin portal (server-rendered HTML).

Pages
  /login, /logout
  /                   overview: what arrived, what's waiting, hand-over state
  /records            staged records (to check a sync)  + detail with photos
  /sync               sync monitor: tablets, batches, rejected records, photos
  /transfer           bundles to download for the lab, upload receipts back
  /users              admin only: add, edit role, disable, reset password
  /categories         admin only: add / rename / deactivate categories

Dashboards and data analysis live in the lab CONSOLE, not here.
"""
from __future__ import annotations

import json
import re
from datetime import timedelta

from flask import (Blueprint, abort, current_app, flash, g, redirect,
                   render_template, request, send_file, session, url_for)
from sqlalchemy import func, or_

from jaww_core.models import (Barcode, Bundle, Category, Device, Media, Record,
                              SyncBatch, SyncInbox, User, audit, db, utcnow)
from jaww_core.security import (admin_required, authenticate,
                                current_portal_user, hash_password,
                                login_required, password_problem)

from . import handover

portal = Blueprint("portal", __name__)


@portal.app_context_processor
def inject_globals():
    """Badge counts for the sidebar."""
    if current_portal_user() is None:
        return {"me": None}
    errors = db.session.scalar(
        db.select(func.count(SyncInbox.id)).filter_by(status="error")) or 0
    not_in_master = db.session.scalar(
        db.select(func.count(Record.id)).where(Record.master_at.is_(None))) or 0
    return {"me": current_portal_user(), "nav_sync_errors": errors,
            "nav_not_in_master": not_in_master}


# ======================================================================= auth

@portal.route("/login", methods=["GET", "POST"])
def login():
    error = None
    if request.method == "POST":
        user = authenticate(request.form.get("username", ""),
                            request.form.get("password", ""))
        if user is None:
            error = "Wrong username or password."
        elif not user.can_use_portal:
            error = "Your account can only sign in on the tablet app."
        else:
            session.clear()
            session["uid"] = user.id
            user.last_login_at = utcnow()
            db.session.commit()
            nxt = request.args.get("next", "")
            # Only relative redirects (prevents open-redirect abuse).
            # script_root re-adds a proxy prefix (e.g. JupyterHub) if any.
            return redirect(request.script_root + nxt if nxt.startswith("/") and not nxt.startswith("//")
                            else url_for("portal.home"))
    return render_template("login.html", error=error)


@portal.get("/logout")
def logout():
    session.clear()
    return redirect(url_for("portal.login"))


# =================================================================== overview

@portal.get("/")
@login_required
def home():
    count = lambda stmt: db.session.scalar(stmt) or 0  # noqa: E731
    since = utcnow() - timedelta(days=1)
    stats = {
        "staged": count(db.select(func.count(Record.id))),
        "today": count(db.select(func.count(Record.id))
                       .where(Record.last_received_at >= since)),
        "waiting_bundle": handover.pending_count(),
        "waiting_master": count(db.select(func.count(Record.id)).where(
            Record.exported_at.is_not(None), Record.master_at.is_(None))),
        "in_master": count(db.select(func.count(Record.id))
                           .where(Record.master_at.is_not(None))),
        "photos_missing": count(db.select(func.count(Media.id)).filter_by(received=False)),
        "rejected": count(db.select(func.count(SyncInbox.id)).filter_by(status="error")),
        "collectors": count(db.select(func.count(User.id))
                            .filter_by(role="collector", active=True)),
    }
    last_bundle = db.session.scalar(db.select(Bundle).order_by(Bundle.seq.desc()))
    last_receipt = db.session.scalar(
        db.select(Bundle).where(Bundle.imported_at.is_not(None))
        .order_by(Bundle.imported_at.desc()))
    batches = db.session.scalars(
        db.select(SyncBatch).order_by(SyncBatch.received_at.desc()).limit(6)).all()
    devices = db.session.scalars(
        db.select(Device).order_by(Device.last_seen_at.desc()).limit(6)).all()
    return render_template("home.html", s=stats, last_bundle=last_bundle,
                           last_receipt=last_receipt, batches=batches,
                           devices=devices, now=utcnow())


# ============================================================ staged records

@portal.get("/records")
@login_required
def records():
    q = request.args.get("q", "").strip()
    cat = request.args.get("category", "")
    state = request.args.get("state", "")
    page = max(request.args.get("page", 1, type=int), 1)
    per_page = 25

    stmt = db.select(Record)
    if cat:
        stmt = stmt.filter_by(category_id=cat)
    if state == "waiting":
        stmt = stmt.where(Record.master_at.is_(None))
    elif state == "master":
        stmt = stmt.where(Record.master_at.is_not(None))
    if q:
        like = f"%{q}%"
        stmt = stmt.where(or_(
            Record.title.ilike(like), Record.project_id.ilike(like),
            Record.collected_by.ilike(like), Record.id.ilike(like),
            Record.id.in_(db.select(Barcode.record_id).where(Barcode.code.ilike(like)))))

    total = db.session.scalar(db.select(func.count()).select_from(stmt.subquery())) or 0
    items = db.session.scalars(
        stmt.order_by(Record.last_received_at.desc())
        .offset((page - 1) * per_page).limit(per_page)).all()
    cats = db.session.scalars(db.select(Category).order_by(Category.created_at)).all()
    return render_template("records.html", items=items, total=total, page=page,
                           pages=max((total + per_page - 1) // per_page, 1),
                           q=q, cat=cat, state=state, cats=cats)


# Friendly labels, in form order, for the record detail page.
FIELD_LABELS = {
    "location": "Sampling location", "project_id": "Project-ID",
    "project_code": "Project code", "start_time": "Start", "end_time": "End",
    "precipitation_24h": "Precipitation last 24 h",
    "contamination": "Contamination sources", "permanence": "Permanence",
    "surroundings": "Surroundings", "water_color": "Water colour",
    "water_coloration": "Coloration", "water_clarity": "Clarity",
    "water_odor": "Odour", "observed_flow": "Observed flow",
    "depth_cm": "Depth (cm)", "water_temp_c": "Water temp (°C)",
    "water_ph": "pH", "species": "Species", "bags_collected": "Bags collected",
    "sample_description": "Sample description",
    "air_temp": "Air temp (°C)", "humidity": "Humidity (%)",
    "wind_force_bft": "Wind force (Bft)", "wind_direction": "Wind direction",
    "weather": "Weather", "rain_24h_mm": "Rain last 24 h (mm)",
    "notes": "Notes", "personnel_id": "Personnel ID",
}
# Shown in their own cards, or internal.
HIDDEN_KEYS = {"barcodes", "gps_time", "weather_source", "latitude",
               "longitude", "gps_accuracy_m"}


@portal.get("/records/<rid>")
@login_required
def record_detail(rid):
    rec = db.session.get(Record, rid) or abort(404)
    data = json.loads(rec.data_json or "{}")
    photo_keys = {m.field_key for m in rec.media}
    order = {k: i for i, k in enumerate(FIELD_LABELS)}
    fields = [
        (FIELD_LABELS.get(k, k.replace("_", " ").capitalize()),
         "; ".join(map(str, v)) if isinstance(v, list) else v)
        for k, v in sorted(data.items(), key=lambda kv: order.get(kv[0], 999))
        if k not in HIDDEN_KEYS and k not in photo_keys and v not in (None, "", [])
    ]
    history = db.session.scalars(
        db.select(SyncInbox).filter_by(record_id=rid)
        .order_by(SyncInbox.received_at.desc())).all()
    duplicates = {
        b.code: (db.session.scalar(
            db.select(func.count(Barcode.id)).where(Barcode.code == b.code)) or 1) - 1
        for b in rec.barcodes
    }
    return render_template("record_detail.html", rec=rec, fields=fields,
                           history=history, duplicates=duplicates)


@portal.get("/media/<int:mid>")
@login_required
def media_file(mid):
    m = db.session.get(Media, mid) or abort(404)
    if not m.received or not m.stored_path:
        abort(404)
    return send_file(m.stored_path)


# =============================================================== sync monitor

@portal.get("/sync")
@login_required
def sync_log():
    batches = db.session.scalars(
        db.select(SyncBatch).order_by(SyncBatch.received_at.desc()).limit(50)).all()
    devices = db.session.scalars(
        db.select(Device).order_by(Device.last_seen_at.desc())).all()
    errors = db.session.scalars(
        db.select(SyncInbox).filter_by(status="error")
        .order_by(SyncInbox.received_at.desc()).limit(50)).all()
    missing = db.session.scalars(
        db.select(Media).filter_by(received=False).limit(50)).all()
    return render_template("sync.html", batches=batches, devices=devices,
                           errors=errors, missing=missing, now=utcnow())


@portal.post("/sync/device/<path:did>")
@login_required
def device_label(did):
    """Give a tablet a friendly name, e.g. 'Tablet 3 – Kisumu team'."""
    dev = db.session.get(Device, did) or abort(404)
    dev.label = request.form.get("label", "").strip()[:120] or None
    db.session.commit()
    return redirect(url_for("portal.sync_log"))


# =================================================================== transfer

@portal.get("/transfer")
@login_required
def transfer():
    folder = handover.transfer_dir()
    bundles = db.session.scalars(
        db.select(Bundle).order_by(Bundle.seq.desc()).limit(50)).all()
    to_carry = [b for b in bundles if b.status != "imported"]
    return render_template(
        "transfer.html", folder=folder, bundles=bundles, to_carry=to_carry,
        pending=handover.pending_count(),
        auto_minutes=current_app.config["AUTO_BUNDLE_MINUTES"])


@portal.get("/transfer/download/<int:seq>")
@login_required
def transfer_download(seq):
    """Download one bundle zip (to upload to OneDrive in the browser / USB)."""
    bundle = db.session.get(Bundle, seq) or abort(404)
    path = handover.transfer_dir() / bundle.file_name
    if not path.exists():
        abort(404)
    bundle.downloaded_at = utcnow()
    db.session.commit()
    return send_file(path, as_attachment=True, download_name=bundle.file_name)


@portal.get("/transfer/download-waiting")
@login_required
def transfer_download_waiting():
    """All bundles the lab hasn't confirmed yet, in one zip – one download,
    one upload. The Console accepts this 'pack' as well as single bundles."""
    waiting = db.session.scalars(
        db.select(Bundle).where(Bundle.status != "imported").order_by(Bundle.seq)).all()
    if not waiting:
        flash("Nothing to download: every bundle is confirmed by the lab.")
        return redirect(url_for("portal.transfer"))
    pack = handover.make_pack(waiting)
    for b in waiting:
        b.downloaded_at = utcnow()
    db.session.commit()
    return send_file(pack, as_attachment=True, download_name=pack.name)


@portal.post("/transfer/receipts/upload")
@login_required
def transfer_receipt_upload():
    """Upload receipt-NNNNNN.json files downloaded from the lab Console."""
    saved, bad = handover.save_uploaded_receipts(request.files.getlist("files"))
    n = handover.check_receipts()
    msg = f"{saved} receipt file(s) saved, {n} applied."
    if bad:
        msg += f" Ignored (not JA-WW receipts): {', '.join(bad)}."
    flash(msg, "error" if bad and not saved else "message")
    return redirect(url_for("portal.transfer"))


@portal.post("/transfer/run")
@login_required
def transfer_run():
    receipts = handover.check_receipts()
    bundle = handover.create_bundle(g.user.username)
    msg = []
    if receipts:
        msg.append(f"{receipts} receipt(s) applied")
    msg.append(f"Wrote {bundle.file_name} ({bundle.record_count} records, "
               f"{bundle.photo_count} photos)" if bundle else "No new data to bundle")
    flash(". ".join(msg) + ".")
    return redirect(url_for("portal.transfer"))


@portal.post("/transfer/receipts")
@login_required
def transfer_receipts():
    n = handover.check_receipts()
    flash(f"{n} new receipt(s) applied." if n else "No new receipts yet.")
    return redirect(url_for("portal.transfer"))


@portal.post("/transfer/resend/<int:seq>")
@admin_required
def transfer_resend(seq):
    """Puts a bundle's records back in the queue (e.g. the bundle file was
    lost or the Console reported errors)."""
    bundle = db.session.get(Bundle, seq) or abort(404)
    n = 0
    for rec in db.session.scalars(db.select(Record).filter_by(bundle_seq=seq)):
        if rec.master_at is None:
            rec.exported_at = None
            n += 1
    audit(g.user.username, "bundle.resend", bundle.file_name, f"{n} records")
    db.session.commit()
    flash(f"{n} record(s) from {bundle.file_name} will go in the next bundle.")
    return redirect(url_for("portal.transfer"))


# ====================================================================== users

@portal.get("/users")
@admin_required
def users():
    items = db.session.scalars(
        db.select(User).order_by(User.active.desc(), User.full_name)).all()
    return render_template("users.html", items=items)


@portal.route("/users/new", methods=["GET", "POST"])
@portal.route("/users/<int:uid>", methods=["GET", "POST"])
@admin_required
def user_edit(uid=None):
    user = db.session.get(User, uid) if uid else None
    if uid and user is None:
        abort(404)
    errors = []
    if request.method == "POST":
        f = request.form
        username = f.get("username", "").strip().lower()
        full_name = f.get("full_name", "").strip()
        role = f.get("role", "collector")
        password = f.get("password", "")
        active = f.get("active") == "on"

        if not full_name:
            errors.append("Full name is required.")
        if role not in User.ROLES:
            errors.append("Choose a valid role.")
        if user is None:
            if not re.fullmatch(r"[a-z0-9._]{3,64}", username):
                errors.append("Username: 3+ letters, numbers, dots or underscores.")
            elif db.session.scalar(db.select(User).filter_by(username=username)):
                errors.append("That username is already taken.")
            if problem := password_problem(password):
                errors.append(problem)
        elif password and (problem := password_problem(password)):
            errors.append(problem)
        if user is not None and user.id == g.user.id and (not active or role != "admin"):
            errors.append("You can't remove your own admin access.")

        if not errors:
            if user is None:
                user = User(username=username, password_hash=hash_password(password))
                db.session.add(user)
                action = "user.create"
            else:
                action = "user.update"
                if password:
                    user.password_hash = hash_password(password)
                    action = "user.update+password"
            user.full_name, user.role, user.active = full_name, role, active
            user.updated_at = utcnow()  # tablets refresh their roster
            audit(g.user.username, action, user.username, f"role={role} active={active}")
            db.session.commit()
            flash(f"Saved {user.full_name}. Tablets pick this up on their next sync.")
            return redirect(url_for("portal.users"))

    return render_template("user_edit.html", user=user, errors=errors,
                           form=request.form if request.method == "POST" else None)


# ================================================================= categories

@portal.get("/categories")
@admin_required
def categories():
    rows = db.session.execute(
        db.select(Category, func.count(Record.id))
        .outerjoin(Record, Record.category_id == Category.id)
        .group_by(Category.id, Category.name, Category.template, Category.icon_key,
                  Category.active, Category.built_in, Category.created_at,
                  Category.updated_at)
        .order_by(Category.created_at)).all()
    return render_template("categories.html", rows=rows)


@portal.route("/categories/new", methods=["GET", "POST"])
@portal.route("/categories/<cid>", methods=["GET", "POST"])
@admin_required
def category_edit(cid=None):
    cat = db.session.get(Category, cid) if cid else None
    if cid and cat is None:
        abort(404)
    errors = []
    if request.method == "POST":
        f = request.form
        name = f.get("name", "").strip()
        icon = f.get("icon_key", "science")
        template = f.get("template", "basic")
        active = f.get("active") == "on"
        if not name:
            errors.append("Name is required.")
        if template not in Category.TEMPLATES:
            errors.append("Choose a form template.")
        if icon not in Category.ICONS:
            icon = "science"
        if cat is None:
            # Readable, stable id from the name, e.g. "soil_sampling".
            new_id = re.sub(r"[^a-z0-9]+", "_", name.lower()).strip("_")[:60] or "category"
            if db.session.get(Category, new_id):
                errors.append("A category with this name already exists.")
        if not errors:
            if cat is None:
                cat = Category(id=new_id, built_in=False)
                db.session.add(cat)
            cat.name, cat.icon_key, cat.active = name, icon, active
            if not cat.built_in:  # built-ins keep their purpose-made form
                cat.template = template
            cat.updated_at = utcnow()
            audit(g.user.username, "category.save", cat.id, f"active={active}")
            db.session.commit()
            flash(f"Saved {cat.name}. Tablets pick this up on their next sync.")
            return redirect(url_for("portal.categories"))
    return render_template("category_edit.html", cat=cat, errors=errors,
                           form=request.form if request.method == "POST" else None,
                           templates=Category.TEMPLATES, icons=Category.ICONS)
