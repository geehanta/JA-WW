"""
manage_console.py – Console admin commands (run on the server).

    python3 manage_console.py check            test the database connection
    python3 manage_console.py create-admin     first Console administrator
    python3 manage_console.py set-password     Console password for any user
    python3 manage_console.py import FILE...   import bundle/pack zips
    python3 manage_console.py stats            row counts

Passwords are typed into a hidden prompt (never on screen or in history).
"""
import getpass
import sys
from pathlib import Path

from jaww_console import create_app
from jaww_core.models import User, audit, db
from jaww_core.security import hash_password, password_problem


def ask_password() -> str:
    while True:
        pw = getpass.getpass("Password: ")
        if problem := password_problem(pw):
            print(f"  {problem}")
            continue
        if getpass.getpass("Repeat password: ") != pw:
            print("  Passwords don't match.")
            continue
        return pw


def check() -> None:
    db.session.execute(db.text("SELECT 1"))
    print(f"OK: connected to {db.engine.dialect.name} database "
          f"'{db.engine.url.database}' on {db.engine.url.host or 'local file'}.")


def create_admin() -> None:
    username = input("Admin username (use your Hub username, e.g. hanta): ").strip().lower()
    user = db.session.scalar(db.select(User).filter_by(username=username))
    if user and user.password_hash:
        sys.exit("That user already has Console access. Use set-password to change it.")
    if user is None:
        user = User(username=username,
                    full_name=input("Full name: ").strip() or username,
                    role="admin", password_hash="")
        db.session.add(user)
    user.role = "admin"
    user.password_hash = hash_password(ask_password())
    audit("manage_console.py", "console.admin", username)
    db.session.commit()
    print(f"'{username}' can now sign in to the Console as administrator.")


def set_password() -> None:
    username = input("Username: ").strip().lower()
    user = db.session.scalar(db.select(User).filter_by(username=username))
    if user is None:
        sys.exit("No such user (users arrive with the first Hub import).")
    if user.role == "collector":
        sys.exit("Field collectors use the tablet only.")
    user.password_hash = hash_password(ask_password())
    audit("manage_console.py", "console.password", username)
    db.session.commit()
    print("Password updated.")


def do_import(files) -> None:
    from jaww_console.importer import ImportError_, import_file
    if not files:
        sys.exit("Usage: python3 manage_console.py import FILE.zip [...]")
    for f in files:
        try:
            for r in import_file(Path(f), "manage_console.py"):
                print(f"Bundle #{r.seq}: {len(r.imported)} records, {r.photos} photos, "
                      f"{len(r.stale)} older copies skipped, {len(r.errors)} errors "
                      f"-> receipt {r.receipt}")
        except ImportError_ as exc:
            db.session.rollback()
            print(f"{f}: {exc}")


def stats() -> None:
    from jaww_console.health import table_counts
    for name, n in table_counts():
        print(f"{name:>20}: {n}")


if __name__ == "__main__":
    cmds = {"check": check, "create-admin": create_admin,
            "set-password": set_password, "stats": stats}
    if len(sys.argv) < 2 or (sys.argv[1] not in cmds and sys.argv[1] != "import"):
        sys.exit("Usage: python3 manage_console.py [check | create-admin | "
                 "set-password | import FILE... | stats]")
    with create_app().app_context():
        if sys.argv[1] == "import":
            do_import(sys.argv[2:])
        else:
            cmds[sys.argv[1]]()
