"""
config.py – HUB settings. Every value comes from an environment variable
(or web\\.env), with safe defaults for your PC.
"""
import os
from pathlib import Path

from dotenv import load_dotenv

WEB_DIR = Path(__file__).resolve().parent.parent  # the web\ folder
load_dotenv(WEB_DIR / ".env")

INSTANCE_DIR = WEB_DIR / "instance" / "hub"  # local data (not in git)
INSTANCE_DIR.mkdir(parents=True, exist_ok=True)


class HubConfig:
    # --- security -----------------------------------------------------------
    SECRET_KEY = os.environ.get("JAWW_SECRET_KEY", "dev-only-change-me")
    SESSION_COOKIE_HTTPONLY = True
    SESSION_COOKIE_SAMESITE = "Lax"
    # How long a tablet sign-in stays valid (tablets work offline for days).
    TOKEN_DAYS = int(os.environ.get("JAWW_TOKEN_DAYS", "30"))

    # --- staging database (SQLite file on this PC) ----------------------------
    SQLALCHEMY_DATABASE_URI = os.environ.get(
        "JAWW_HUB_DATABASE_URL",
        f"sqlite:///{(INSTANCE_DIR / 'hub.sqlite3').as_posix()}")
    SQLALCHEMY_ENGINE_OPTIONS = {"pool_pre_ping": True}

    # --- files --------------------------------------------------------------
    MEDIA_DIR = Path(os.environ.get("JAWW_MEDIA_DIR", INSTANCE_DIR / "media"))
    MAX_CONTENT_LENGTH = 25 * 1024 * 1024  # 25 MB per upload

    # Local transfer folder on this PC:
    #   web\data\                 bundles written here (download them from the
    #                             Transfer page, carry via OneDrive web / USB)
    #   web\data\receipts\        receipts uploaded back from the lab Console
    # Can point anywhere (e.g. a synced folder) by setting JAWW_TRANSFER_DIR.
    _td = (os.environ.get("JAWW_TRANSFER_DIR") or "").strip()
    # A web link (https://...) is not a folder – fall back to web\data.
    TRANSFER_DIR = Path(_td) if _td and not _td.lower().startswith("http") \
        else WEB_DIR / "data"

    # Write a bundle automatically every N minutes when there is new data
    # (0 = only when you click "Create bundle now").
    AUTO_BUNDLE_MINUTES = int(os.environ.get("JAWW_AUTO_BUNDLE_MINUTES", "30"))
    # Safety cap so one bundle never gets huge; the rest goes in the next one.
    MAX_RECORDS_PER_BUNDLE = int(os.environ.get("JAWW_MAX_RECORDS_PER_BUNDLE", "500"))

    # --- server -------------------------------------------------------------
    PORT = int(os.environ.get("JAWW_HUB_PORT", "5060"))
    TZ_OFFSET_HOURS = int(os.environ.get("JAWW_TZ_OFFSET_HOURS", "3"))
