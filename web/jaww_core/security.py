"""
security.py – passwords, tablet tokens and access decorators.

* Passwords are stored as bcrypt hashes (also usable on the tablet for
  offline sign-in, since bcrypt is available in Dart).
* Tablets authenticate with a signed JWT ("Bearer" token).
* The web portal uses a normal Flask session cookie.
"""
from __future__ import annotations

from datetime import timedelta
from functools import wraps

import bcrypt
import jwt
from flask import current_app, g, jsonify, redirect, request, session, url_for

from .models import User, db, utcnow


# ------------------------------------------------------------------ passwords

def hash_password(plain: str) -> str:
    return bcrypt.hashpw(plain.encode(), bcrypt.gensalt(rounds=10)).decode()


def check_password(plain: str, hashed: str) -> bool:
    try:
        return bcrypt.checkpw(plain.encode(), hashed.encode())
    except ValueError:
        return False


def password_problem(plain: str) -> str | None:
    """Simple policy. Returns an error message or None."""
    if len(plain) < 8:
        return "Password must be at least 8 characters."
    if plain.isdigit() or plain.isalpha():
        return "Use a mix of letters and numbers."
    return None


def authenticate(username: str, password: str) -> User | None:
    """Returns the active user if the credentials match."""
    user = db.session.scalar(
        db.select(User).filter_by(username=username.strip().lower()))
    if user and user.active and check_password(password, user.password_hash):
        return user
    return None


# --------------------------------------------------------------- tablet tokens

def issue_token(user: User) -> str:
    now = utcnow()
    return jwt.encode(
        {
            "sub": user.username,
            "role": user.role,
            "iat": now,
            "exp": now + timedelta(days=current_app.config["TOKEN_DAYS"]),
        },
        current_app.config["SECRET_KEY"],
        algorithm="HS256",
    )


def api_auth_required(view):
    """Decorator for API routes: requires a valid Bearer token from an
    active user. Sets g.api_user."""

    @wraps(view)
    def wrapper(*args, **kwargs):
        header = request.headers.get("Authorization", "")
        if not header.startswith("Bearer "):
            return jsonify(error="missing token"), 401
        try:
            claims = jwt.decode(header[7:], current_app.config["SECRET_KEY"],
                                algorithms=["HS256"])
        except jwt.PyJWTError:
            return jsonify(error="invalid or expired token"), 401
        user = db.session.scalar(db.select(User).filter_by(username=claims["sub"]))
        if not user or not user.active:
            return jsonify(error="account disabled"), 401
        g.api_user = user
        return view(*args, **kwargs)

    return wrapper


# ------------------------------------------------------------- portal session

def current_portal_user() -> User | None:
    uid = session.get("uid")
    if uid is None:
        return None
    user = db.session.get(User, uid)
    return user if user and user.can_use_portal else None


def login_required(view):
    """Portal pages: admin or manager must be signed in."""

    @wraps(view)
    def wrapper(*args, **kwargs):
        user = current_portal_user()
        if user is None:
            return redirect(url_for("portal.login", next=request.path))
        g.user = user
        return view(*args, **kwargs)

    return wrapper


def admin_required(view):
    """Portal pages only administrators may use (e.g. user management)."""

    @wraps(view)
    @login_required
    def wrapper(*args, **kwargs):
        if g.user.role != "admin":
            return redirect(url_for("portal.home"))
        return view(*args, **kwargs)

    return wrapper
