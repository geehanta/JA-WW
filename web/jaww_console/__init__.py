"""
JA-WW CONSOLE – runs on the lab network next to the master SQL Server.

  • imports bundles carried over from the Hub (and writes receipts back)
  • dashboards, records browser + CSV export, data-health checks
  • read-only viewer accounts for lab staff
"""
from __future__ import annotations

import logging

from flask import Flask, redirect, url_for

from jaww_core.models import add_missing_columns, db
from jaww_core.web import PrefixMiddleware, setup_ui

from .config import ConsoleConfig

log = logging.getLogger("jaww.console")


def create_app(config: type[ConsoleConfig] = ConsoleConfig) -> Flask:
    app = Flask(__name__)
    app.config.from_object(config)
    for key in ("MEDIA_DIR", "INBOX_DIR", "RECEIPT_DIR", "ARCHIVE_DIR"):
        app.config[key].mkdir(parents=True, exist_ok=True)

    db.init_app(app)
    setup_ui(app, product="JA-WW Console", tagline="Lab data console")

    from .portal import portal
    app.register_blueprint(portal, url_prefix="/portal")

    @app.get("/")
    def root():
        return redirect(url_for("portal.home"))

    @app.get("/health")
    def health_ping():
        db.session.execute(db.text("SELECT 1"))
        return {"status": "ok"}

    # Works both directly (http://host:8070/) and behind the JupyterHub
    # proxy (set JAWW_URL_PREFIX=/user/<you>/proxy/8070).
    app.wsgi_app = PrefixMiddleware(app.wsgi_app, app.config["URL_PREFIX"])

    with app.app_context():
        try:
            db.create_all()        # no-op when the T-SQL script made the tables
            add_missing_columns()  # SQLite demo upgrades only
        except Exception as exc:   # noqa: BLE001
            # Typically: the SQL login may read/write but not create tables.
            # Run sql/01_create_tables.sql once (or grant db_ddladmin).
            log.error("Could not create/verify tables: %s", exc)
            raise
    return app
