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


class PrefixMiddleware:
    """Lets the app run behind a path prefix, e.g. the JupyterHub proxy
    (http://10.0.48.34:8000/user/ghanta/proxy/8070/). The proxy strips the
    prefix before forwarding; this puts it back into SCRIPT_NAME so every
    link and redirect the app generates includes it.

    The prefix comes from JAWW_URL_PREFIX, or per request from an
    X-Forwarded-Prefix header if a proxy sends one."""

    def __init__(self, wsgi_app, prefix: str = ""):
        self.wsgi_app = wsgi_app
        self.prefix = prefix.rstrip("/")

    def __call__(self, environ, start_response):
        prefix = (environ.get("HTTP_X_FORWARDED_PREFIX") or self.prefix).rstrip("/")
        if prefix:
            environ["SCRIPT_NAME"] = prefix
            path = environ.get("PATH_INFO", "")
            if path.startswith(prefix):  # proxy did NOT strip it
                environ["PATH_INFO"] = path[len(prefix):] or "/"
        return self.wsgi_app(environ, start_response)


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
