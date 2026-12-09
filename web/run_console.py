"""
run_console.py – starts the JA-WW CONSOLE (lab network).

    python3 run_console.py            (normally via ./start_console.sh)

Open   http://<server>:8070/portal
or, through JupyterHub, http://10.0.48.34:8000/user/<you>/proxy/8070/portal
(set JAWW_URL_PREFIX=/user/<you>/proxy/8070 in .env for that).
"""
import logging
import socket

from waitress import serve

from jaww_console import create_app

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
app = create_app()

if __name__ == "__main__":
    port = app.config["PORT"]
    db = "DEMO SQLite" if app.config["DEMO_DATABASE"] else \
        f"SQL Server {app.config['SQLALCHEMY_DATABASE_URI'].host}/" \
        f"{app.config['SQLALCHEMY_DATABASE_URI'].database}"
    print("\n  JA-WW CONSOLE is running")
    print(f"  Open      : http://{socket.gethostname()}:{port}/portal")
    print(f"  Database  : {db}")
    print(f"  Photos    : {app.config['MEDIA_DIR']}")
    print(f"  Inbox     : {app.config['INBOX_DIR']}\n")
    serve(app, host="0.0.0.0", port=port, threads=8)
