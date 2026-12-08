"""
web.py – shared look & feel for the Hub and the Console.

`setup_ui(app, ...)` gives an app:
  • the shared templates (base layout, login, icons, macros) with the app's
    own templates taking priority – each app supplies its own `_nav.html`
  • the shared stylesheet at  url_for('ui.static', filename='app.css')
  • template filters: |local (UTC -> local time) and |ago ("5 min ago")
"""
from __future__ import annotations

from datetime import timedelta
from pathlib import Path

from flask import Blueprint, Flask
from jinja2 import ChoiceLoader, FileSystemLoader

UI_DIR = Path(__file__).resolve().parent / "ui"


def setup_ui(app: Flask, *, product: str, tagline: str) -> None:
    # App templates first, then the shared ones.
    app.jinja_loader = ChoiceLoader([
        app.jinja_loader,
        FileSystemLoader(str(UI_DIR / "templates")),
    ])
    app.register_blueprint(Blueprint(
        "ui", __name__, static_folder=str(UI_DIR / "static"),
        static_url_path="/ui/static"))

    offset = timedelta(hours=app.config.get("TZ_OFFSET_HOURS", 3))

    @app.context_processor
    def product_info():
        return {"product": product, "tagline": tagline}

    @app.template_filter("local")
    def local_time(value, fmt="%d %b %Y %H:%M"):
        """UTC datetime from the DB -> local (EAT) display string."""
        return "" if value is None else (value + offset).strftime(fmt)

    @app.template_filter("ago")
    def ago(value):
        """'5 min ago' style relative time."""
        if value is None:
            return "never"
        from .models import utcnow
        mins = int((utcnow() - value).total_seconds() // 60)
        if mins < 1:
            return "just now"
        if mins < 60:
            return f"{mins} min ago"
        if mins < 60 * 24:
            return f"{mins // 60} h ago"
        return f"{mins // (60 * 24)} d ago"

    @app.template_filter("filesize")
    def filesize(n):
        n = n or 0
        for unit in ("B", "KB", "MB", "GB"):
            if n < 1024:
                return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
            n /= 1024
        return f"{n:.1f} TB"
