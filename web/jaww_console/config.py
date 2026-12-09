"""
config.py – CONSOLE settings (lab network). Every value comes from an
environment variable or the .env file next to run_console.py.

Database
  • Production: the lab SQL Server. Set JAWW_SQL_SERVER, JAWW_SQL_DATABASE,
    JAWW_SQL_USER and JAWW_SQL_PASSWORD (a SQL login such as jaww_app).
  • Demo: if JAWW_SQL_SERVER is empty, a local SQLite file is used so the
    Console can be tried without SQL Server (a banner says so).
"""
import os
from pathlib import Path

from dotenv import load_dotenv
from sqlalchemy.engine import URL

WEB_DIR = Path(__file__).resolve().parent.parent  # folder with run_console.py
load_dotenv(WEB_DIR / ".env")

INSTANCE_DIR = WEB_DIR / "instance" / "console"
INSTANCE_DIR.mkdir(parents=True, exist_ok=True)


def _database_url():
    """SQL Server URL built from parts (special characters in the password
    are escaped safely), or the demo SQLite file."""
    server = os.environ.get("JAWW_SQL_SERVER", "").strip()
    if not server:
        return f"sqlite:///{(INSTANCE_DIR / 'console-demo.sqlite3').as_posix()}", True
    return URL.create(
        "mssql+pymssql",
        username=os.environ.get("JAWW_SQL_USER", "jaww_app"),
        password=os.environ.get("JAWW_SQL_PASSWORD", ""),
        host=server,
        port=int(os.environ.get("JAWW_SQL_PORT", "1433")),
        database=os.environ.get("JAWW_SQL_DATABASE", "JA_WW"),
        query={"charset": "utf8", "login_timeout": "15", "timeout": "120"},
    ), False


_DB_URL, _DEMO = _database_url()


def _dir(var: str, default: Path) -> Path:
    value = (os.environ.get(var) or "").strip()
    return Path(value) if value else default


class ConsoleConfig:
    # --- security -----------------------------------------------------------
    SECRET_KEY = os.environ.get("JAWW_SECRET_KEY", "dev-only-change-me")
    SESSION_COOKIE_HTTPONLY = True
    SESSION_COOKIE_SAMESITE = "Lax"
    # Who may sign in here. Viewers are read-only lab staff.
    PORTAL_ROLES = ("admin", "manager", "viewer")

    # --- master database ----------------------------------------------------
    SQLALCHEMY_DATABASE_URI = _DB_URL
    SQLALCHEMY_ENGINE_OPTIONS = {"pool_pre_ping": True, "pool_recycle": 1800}
    DEMO_DATABASE = _DEMO

    # --- folders --------------------------------------------------------------
    # Photos imported from bundles, e.g. /mnt/biostore/ghanta/ja_ww/photos
    MEDIA_DIR = _dir("JAWW_MEDIA_DIR", INSTANCE_DIR / "photos")
    # Optional drop folder: put bundle/pack zips here, then "Import from inbox"
    INBOX_DIR = _dir("JAWW_INBOX_DIR", INSTANCE_DIR / "inbox")
    # Receipts written after each import (download them for the Hub)
    RECEIPT_DIR = _dir("JAWW_RECEIPT_DIR", INSTANCE_DIR / "receipts")
    # Uploaded zips are kept here after import (audit trail)
    ARCHIVE_DIR = _dir("JAWW_ARCHIVE_DIR", INSTANCE_DIR / "imported")
    MAX_CONTENT_LENGTH = 1024 * 1024 * 1024  # 1 GB upload limit (big packs)

    # --- data-health thresholds (edit to suit the protocol) --------------------
    HEALTH = {
        "ph": (0.0, 14.0),
        "water_temp_c": (0.0, 45.0),
        "air_temp_c": (5.0, 45.0),
        "depth_cm": (0.0, 500.0),
        "gps_accuracy_m": 50.0,      # worse than this = poor fix
        "low_completion": 50,        # % below this = mostly empty form
        "quiet_tablet_days": 7,      # no sync for this long = flag
    }

    # --- server -------------------------------------------------------------
    PORT = int(os.environ.get("JAWW_CONSOLE_PORT", "8070"))
    # Set when opened through the JupyterHub proxy, e.g.
    #   /user/ghanta/proxy/8070
    URL_PREFIX = os.environ.get("JAWW_URL_PREFIX", "")
    TZ_OFFSET_HOURS = int(os.environ.get("JAWW_TZ_OFFSET_HOURS", "3"))
