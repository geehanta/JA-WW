"""
manage_hub.py – one-off HUB admin commands.

    python manage_hub.py create-admin     create the first portal administrator
    python manage_hub.py set-password     reset any user's password
    python manage_hub.py stats            quick table counts

Passwords are typed into a hidden prompt, so they never appear on screen,
in shell history or anywhere else.
"""
import getpass
import sys

from jaww_hub import create_app
from jaww_core.models import Record, SyncBatch, User, audit, db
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


def create_admin() -> None:
    username = input("Admin username (e.g. gotieno): ").strip().lower()
    full_name = input("Full name: ").strip()
    if db.session.scalar(db.select(User).filter_by(username=username)):
        sys.exit("That username already exists. Use set-password instead.")
    user = User(username=username, full_name=full_name or username, role="admin",
                password_hash=hash_password(ask_password()))
    db.session.add(user)
    audit("manage_hub.py", "user.create", username, "role=admin")
    db.session.commit()
    print(f"Created administrator '{username}'.")


def set_password() -> None:
    username = input("Username: ").strip().lower()
    user = db.session.scalar(db.select(User).filter_by(username=username))
    if user is None:
        sys.exit("No such user.")
    user.password_hash = hash_password(ask_password())
    audit("manage_hub.py", "user.password", username)
    db.session.commit()
    print("Password updated.")


def stats() -> None:
    for model in (User, Record, SyncBatch):
        n = db.session.scalar(db.select(db.func.count()).select_from(model))
        print(f"{model.__tablename__:>14}: {n}")


COMMANDS = {"create-admin": create_admin, "set-password": set_password,
            "stats": stats}

if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in COMMANDS:
        sys.exit(f"Usage: python manage_hub.py [{' | '.join(COMMANDS)}]")
    with create_app().app_context():
        COMMANDS[sys.argv[1]]()
