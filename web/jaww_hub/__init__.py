"""
JA-WW HUB – runs on your PC (on the Wi-Fi with the tablets).

  • tablet sync API              (/api/v1/... and the original root paths)
  • admin portal                 (/portal: users, categories, sync monitor)
  • staging database             (SQLite, holds data until the lab confirms)
  • hand-over to the lab         (bundles -> OneDrive -> Console, receipts back)
"""
from __future__ import annotations

from flask import Flask, redirect, url_for

from jaww_core.models import add_missing_columns, db
from jaww_core.processing import seed_categories
from jaww_core.web import setup_ui

from .config import HubConfig


def create_app(config: type[HubConfig] = HubConfig) -> Flask:
    app = Flask(__name__)
    app.config.from_object(config)
    app.config["MEDIA_DIR"].mkdir(parents=True, exist_ok=True)
    app.config["TRANSFER_DIR"].mkdir(parents=True, exist_ok=True)

    db.init_app(app)
    setup_ui(app, product="JA-WW Hub", tagline="Field data hub")

    from .api import api
    from .portal import portal
    # Tablet API: versioned paths + the root paths the first app build uses.
    app.register_blueprint(api, url_prefix="/api/v1")
    app.register_blueprint(api, url_prefix="", name="api_legacy")
    app.register_blueprint(portal, url_prefix="/portal")

    @app.get("/")
    def root():
        return redirect(url_for("portal.home"))

    with app.app_context():
        db.create_all()          # new tables
        add_missing_columns()    # new columns in existing tables (upgrades)
        seed_categories()        # Wastewater + Feces always exist

    return app
