"""
portal.py – CONSOLE web pages (lab network).

  /                 dashboard: totals, activity, categories, collectors, map
  /records          searchable master records (+ CSV export) and detail
  /health           data-quality checks + database status
  /import           upload a bundle/pack from the Hub (or import the inbox)
  /bundles          imported bundles, gaps, receipts to download for the Hub
  /access           admin: who may sign in to the Console

Roles: viewer = read-only; manager = + import; admin = + access management.
"""
from __future__ import annotations

import csv
import io
import json
import tempfile
from datetime import datetime, timedelta
from functools import wraps
from pathlib import Path

from flask import (Blueprint, Response, abort, current_app, flash, g,
                   redirect, render_template, request, send_file, session,
                   stream_with_context, url_for)
from sqlalchemy import func, or_

from jaww_core.bundles import receipt_name
from jaww_core.models import (Barcode, Bundle, Category, Device, FecesSample,
                              Media, Record, SyncBatch, User,
                              WastewaterSample, audit, db, utcnow)
from jaww_core.security import (admin_required, authenticate,
                                current_portal_user, hash_password,
                                login_required, password_problem)

from . import health as health_mod
from . import importer

portal = Blueprint("portal", __name__)


def manager_required(view):
    """Import and other data-changing actions: admin or manager only."""
    @wraps(view)
    @login_required
    def wrapper(*args, **kwargs):
        if g.user.role not in ("admin", "manager"):
            flash("Your account is read-only.", "error")
            return redirect(url_for("portal.home"))
        return view(*args, **kwargs)
    return wrapper


@portal.app_context_processor
def inject_globals():
    me = current_portal_user()
    if me is None:
        return {"me": None}
    cats = db.session.execute(
        db.select(Category, func.count(Record.id))
        .outerjoin(Record, Record.category_id == Category.id)
        .group_by(Category.id, Category.name, Category.template, Category.icon_key,
                  Category.active, Category.built_in, Category.created_at,
                  Category.updated_at)
        .order_by(Category.created_at)).all()
    return {"me": me, "nav_categories": cats,
            "demo_db": current_app.config["DEMO_DATABASE"],
            "can_import": me.role in ("admin", "manager")}


# ======================================================================= auth

@portal.route("/login", methods=["GET", "POST"])
def login():
    error = None
    if request.method == "POST":
        user = authenticate(request.form.get("username", ""),
                            request.form.get("password", ""))
        if user is None or not user.can_use_portal:
            error = ("Wrong username or password, or no Console access. "
                     "Ask an administrator to set your Console password.")
        else:
            session.clear()
            session["uid"] = user.id
            user.last_login_at = utcnow()
            db.session.commit()
            nxt = request.args.get("next", "")
            # script_root re-adds a proxy prefix (e.g. JupyterHub) if any.
            return redirect(request.script_root + nxt if nxt.startswith("/") and not nxt.startswith("//")
                            else url_for("portal.home"))
    return render_template("login.html", error=error)


@portal.get("/logout")
def logout():
    session.clear()
    return redirect(url_for("portal.login"))


# ================================================================== dashboard

def _bars(rows, top=10):
    """[(label, n)] -> [(label, n, pct)] for CSS bar lists."""
    rows = sorted(((l or "—", n) for l, n in rows), key=lambda t: -t[1])[:top]
    peak = max([n for _, n in rows] + [1])
    return [(l, n, round(n * 100 / peak)) for l, n in rows]


@portal.get("/")
@login_required
def home():
    total = db.session.scalar(db.select(func.count(Record.id))) or 0
    week = db.session.scalar(db.select(func.count(Record.id)).where(
        Record.created_at >= utcnow() - timedelta(days=7))) or 0
    collectors = db.session.scalar(
        db.select(func.count(func.distinct(Record.collected_by)))) or 0
    photos = db.session.scalar(
        db.select(func.count(Media.id)).filter_by(received=True)) or 0
    avg = round(db.session.scalar(db.select(func.avg(Record.completion))) or 0)

    # Records per day, last 30 days (grouped in Python: portable SQL).
    start = (utcnow() - timedelta(days=29)).date()
    per_day: dict = {}
    for d in db.session.scalars(db.select(Record.created_at).where(
            Record.created_at >= datetime.combine(start, datetime.min.time()))):
        per_day[d.date()] = per_day.get(d.date(), 0) + 1
    days = [start + timedelta(days=i) for i in range(30)]
    series = [(d, per_day.get(d, 0)) for d in days]
    peak = max([n for _, n in series] + [1])

    by_cat = _bars(db.session.execute(
        db.select(Category.name, func.count(Record.id))
        .join(Record, Record.category_id == Category.id).group_by(Category.name)).all())
    by_who = _bars(db.session.execute(
        db.select(Record.collected_by, func.count(Record.id))
        .group_by(Record.collected_by)).all())
    by_loc = _bars(db.session.execute(
        db.select(WastewaterSample.location, func.count(WastewaterSample.record_id))
        .group_by(WastewaterSample.location)).all())
    by_species = _bars(db.session.execute(
        db.select(FecesSample.species, func.count(FecesSample.record_id))
        .group_by(FecesSample.species)).all())

    # Map points (latest 1500 with GPS).
    points = [
        {"lat": r.latitude, "lon": r.longitude, "t": r.title, "c": r.category_id,
         "u": url_for("portal.record_detail", rid=r.id)}
        for r in db.session.scalars(
            db.select(Record).where(Record.latitude.is_not(None))
            .order_by(Record.created_at.desc()).limit(1500))
    ]
    last_import = db.session.scalar(
        db.select(Bundle).where(Bundle.imported_at.is_not(None))
        .order_by(Bundle.imported_at.desc()))
    issues = sum(c.count for c in health_mod.run_checks() if c.severity == "error")

    return render_template(
        "home.html", total=total, week=week, collectors=collectors, photos=photos,
        avg=avg, series=series, peak=peak, by_cat=by_cat, by_who=by_who,
        by_loc=by_loc, by_species=by_species, points=json.dumps(points).replace("</", "<\\/"),  # safe inside <script>
        last_import=last_import, issues=issues, gaps=importer.sequence_gaps())


# ==================================================================== records

def _filtered():
    """Records query from the request's filters (shared by list and CSV)."""
    a = request.args
    stmt = db.select(Record)
    if a.get("category"):
        stmt = stmt.filter_by(category_id=a["category"])
    if a.get("collector"):
        stmt = stmt.filter_by(collected_by=a["collector"])
    if a.get("project"):
        stmt = stmt.filter_by(project_id=a["project"])
    for key, op in (("from", "ge"), ("to", "le")):
        if a.get(key):
            try:
                d = datetime.strptime(a[key], "%Y-%m-%d")
            except ValueError:
                continue
            stmt = stmt.where(Record.created_at >= d) if op == "ge" else \
                stmt.where(Record.created_at < d + timedelta(days=1))
    if a.get("q"):
        like = f"%{a['q'].strip()}%"
        stmt = stmt.where(or_(
            Record.title.ilike(like), Record.project_id.ilike(like),
            Record.id.ilike(like), Record.notes.ilike(like),
            Record.id.in_(db.select(Barcode.record_id).where(Barcode.code.ilike(like)))))
    return stmt


@portal.get("/records")
@login_required
def records():
    page = max(request.args.get("page", 1, type=int), 1)
    per_page = 30
    stmt = _filtered()
    total = db.session.scalar(db.select(func.count()).select_from(stmt.subquery())) or 0
    items = db.session.scalars(stmt.order_by(Record.created_at.desc())
                               .offset((page - 1) * per_page).limit(per_page)).all()
    collectors = db.session.scalars(
        db.select(Record.collected_by).distinct().order_by(Record.collected_by)).all()
    projects = db.session.scalars(
        db.select(Record.project_id).where(Record.project_id.is_not(None))
        .distinct().order_by(Record.project_id)).all()
    cats = db.session.scalars(db.select(Category).order_by(Category.created_at)).all()
    category = db.session.get(Category, request.args.get("category", "")) \
        if request.args.get("category") else None
    return render_template("records.html", items=items, total=total, page=page,
                           pages=max((total + per_page - 1) // per_page, 1),
                           collectors=collectors, projects=projects, cats=cats,
                           category=category, a=request.args)


# CSV columns: common to all records, then the typed ones per category.
COMMON_COLS = ["id", "category_id", "title", "project_id", "project_code",
               "collected_by", "device_id", "created_at_utc", "start_time",
               "end_time", "latitude", "longitude", "gps_accuracy_m",
               "completion", "barcodes", "photos_received", "notes"]
TYPED = {
    "wastewater": (WastewaterSample, [c.name for c in WastewaterSample.__table__.c
                                      if c.name != "record_id"]),
    "feces": (FecesSample, [c.name for c in FecesSample.__table__.c
                            if c.name != "record_id"]),
}


@portal.get("/records.csv")
@login_required
def records_csv():
    """Exports the filtered records. With a Wastewater or Feces filter the
    typed columns are included; otherwise the raw answers JSON is added."""
    cat = db.session.get(Category, request.args.get("category", "")) \
        if request.args.get("category") else None
    typed = TYPED.get(cat.template) if cat else None
    header = COMMON_COLS + (typed[1] if typed else ["answers_json"])

    def rows():
        buf = io.StringIO()
        w = csv.writer(buf)
        w.writerow(header)
        yield "﻿" + buf.getvalue()  # BOM so Excel opens UTF-8 correctly
        for r in db.session.scalars(_filtered().order_by(Record.created_at)):
            buf.seek(0)
            buf.truncate()
            base = [r.id, r.category_id, r.title, r.project_id, r.project_code,
                    r.collected_by, r.device_id, r.created_at.isoformat(),
                    r.start_time, r.end_time, r.latitude, r.longitude,
                    r.gps_accuracy_m, r.completion,
                    "; ".join(b.code for b in r.barcodes),
                    sum(1 for m in r.media if m.received), r.notes]
            if typed:
                t = db.session.get(typed[0], r.id)
                extra = [getattr(t, c) if t else None for c in typed[1]]
            else:
                extra = [r.data_json]
            w.writerow(base + extra)
            yield buf.getvalue()

    name = f"jaww-{cat.id if cat else 'records'}-{utcnow():%Y%m%d}.csv"
    # stream_with_context keeps the request (filters) and DB session alive
    # while the rows are written, so big exports don't load into memory.
    return Response(stream_with_context(rows()), mimetype="text/csv",
                    headers={"Content-Disposition": f"attachment; filename={name}"})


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
    "edited_by": "Edited by (admin)",
}
HIDDEN_KEYS = {"barcodes", "gps_time", "weather_source", "latitude",
               "longitude", "gps_accuracy_m", "edited_at"}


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
        and not (isinstance(v, list) and v and str(v[0]).lower().endswith((".jpg", ".jpeg", ".png")))
    ]
    duplicates = {
        b.code: (db.session.scalar(
            db.select(func.count(func.distinct(Barcode.record_id)))
            .where(Barcode.code == b.code)) or 1) - 1
        for b in rec.barcodes
    }
    return render_template("record_detail.html", rec=rec, fields=fields,
                           duplicates=duplicates)


@portal.get("/media/<int:mid>")
@login_required
def media_file(mid):
    m = db.session.get(Media, mid) or abort(404)
    if not m.received or not m.stored_path or not Path(m.stored_path).exists():
        abort(404)
    return send_file(m.stored_path)


# ===================================================================== health

@portal.get("/health")
@login_required
def health():
    return render_template(
        "health.html", checks=health_mod.run_checks(),
        counts=health_mod.table_counts(), size=health_mod.database_size(),
        engine=db.engine.dialect.name, media_dir=current_app.config["MEDIA_DIR"])


# ===================================================================== import

@portal.route("/import", methods=["GET", "POST"])
@manager_required
def import_page():
    inbox: Path = current_app.config["INBOX_DIR"]
    inbox.mkdir(parents=True, exist_ok=True)
    results, error = [], None
    if request.method == "POST":
        files = []
        if request.form.get("source") == "inbox":
            files = [(p, p.name) for p in sorted(inbox.glob("*.zip"))]
            if not files:
                error = "The inbox folder has no .zip files."
        else:
            for f in request.files.getlist("files"):
                if not f.filename:
                    continue
                tmp = Path(tempfile.mkstemp(suffix=".zip")[1])
                f.save(tmp)
                files.append((tmp, f.filename))
            if not files and not error:
                error = "Choose a bundle or pack file first."
        for path, name in files:
            try:
                results.extend(importer.import_file(path, g.user.username, name))
                if path.parent == inbox:
                    path.unlink()  # imported: archive copy already kept
            except importer.ImportError_ as exc:
                db.session.rollback()
                error = (error + " " if error else "") + str(exc)
            finally:
                if path.parent != inbox:
                    path.unlink(missing_ok=True)
    pending = sorted(p.name for p in inbox.glob("*.zip"))
    return render_template("import.html", results=results, error=error,
                           inbox=inbox, pending=pending,
                           seqs=",".join(str(r.seq) for r in results))


# ============================================================ bundles/receipts

@portal.get("/bundles")
@login_required
def bundles():
    items = db.session.scalars(db.select(Bundle).order_by(Bundle.seq.desc())).all()
    batches = db.session.scalars(
        db.select(SyncBatch).order_by(SyncBatch.received_at.desc()).limit(30)).all()
    devices = db.session.scalars(db.select(Device).order_by(Device.last_seen_at.desc())).all()
    return render_template("bundles.html", items=items, gaps=importer.sequence_gaps(),
                           batches=batches, devices=devices)


@portal.get("/receipts/<int:seq>")
@login_required
def receipt_download(seq):
    path = current_app.config["RECEIPT_DIR"] / receipt_name(seq)
    if not path.exists():
        abort(404)
    return send_file(path, as_attachment=True, download_name=path.name)


@portal.get("/receipts.zip")
@login_required
def receipts_download():
    """?seqs=3,4,5  (or none = every receipt) as one zip for the Hub."""
    raw = request.args.get("seqs", "")
    seqs = [int(s) for s in raw.split(",") if s.strip().isdigit()] or \
        list(db.session.scalars(db.select(Bundle.seq)).all())
    if not seqs:
        flash("No receipts yet.", "error")
        return redirect(url_for("portal.bundles"))
    path = importer.receipts_zip(seqs)
    return send_file(path, as_attachment=True, download_name=path.name)


# ===================================================================== access

@portal.get("/access")
@admin_required
def access():
    users = db.session.scalars(
        db.select(User).order_by(User.active.desc(), User.full_name)).all()
    return render_template("access.html", users=users)


@portal.post("/access/<int:uid>/password")
@admin_required
def access_password(uid):
    user = db.session.get(User, uid) or abort(404)
    pw = request.form.get("password", "")
    if problem := password_problem(pw):
        flash(f"{user.username}: {problem}", "error")
    elif user.role not in current_app.config["PORTAL_ROLES"]:
        flash(f"{user.username} is a field collector: collectors use the tablet only.", "error")
    else:
        user.password_hash = hash_password(pw)
        audit(g.user.username, "console.password", user.username)
        db.session.commit()
        flash(f"Console password set for {user.full_name}.")
    return redirect(url_for("portal.access"))


@portal.post("/access/<int:uid>/revoke")
@admin_required
def access_revoke(uid):
    user = db.session.get(User, uid) or abort(404)
    if user.id == g.user.id:
        flash("You can't remove your own access.", "error")
    else:
        user.password_hash = ""
        audit(g.user.username, "console.revoke", user.username)
        db.session.commit()
        flash(f"Console access removed for {user.full_name}.")
    return redirect(url_for("portal.access"))


@portal.post("/access/viewer")
@admin_required
def access_add_viewer():
    """Read-only Console account for lab staff (not a Hub/tablet user)."""
    import re
    username = request.form.get("username", "").strip().lower()
    full_name = request.form.get("full_name", "").strip()
    pw = request.form.get("password", "")
    if not re.fullmatch(r"[a-z0-9._]{3,64}", username) or not full_name:
        flash("Enter a full name and a username (3+ letters, numbers, dots, underscores).", "error")
    elif db.session.scalar(db.select(User).filter_by(username=username)):
        flash("That username already exists.", "error")
    elif problem := password_problem(pw):
        flash(problem, "error")
    else:
        db.session.add(User(username=username, full_name=full_name, role="viewer",
                            password_hash=hash_password(pw)))
        audit(g.user.username, "console.viewer", username)
        db.session.commit()
        flash(f"Viewer {full_name} added.")
    return redirect(url_for("portal.access"))
