"""
run_hub.py – starts the JA-WW HUB on this PC.

    python run_hub.py          (or double-click start_hub.bat)

Tablets use   http://<this PC's Wi-Fi IP>:5060
Portal        http://localhost:5060/portal
"""
import logging
import socket
import threading
import time

from waitress import serve

from jaww_hub import create_app
from jaww_hub import handover

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
log = logging.getLogger("jaww.hub")
app = create_app()


def lan_ip() -> str:
    """Best guess of this PC's Wi-Fi/LAN address, for the start-up banner."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))
        return s.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        s.close()


def auto_handover(minutes: int) -> None:
    """Background loop: apply lab receipts and write a bundle when there is
    new data, every `minutes` minutes."""
    while True:
        time.sleep(minutes * 60)
        try:
            with app.app_context():
                receipts, bundle = handover.run_cycle("auto")
            if receipts or bundle:
                log.info("auto hand-over: %s receipt(s), %s", receipts,
                         bundle.file_name if bundle else "no new bundle")
        except Exception:  # keep the loop alive whatever happens
            log.exception("auto hand-over failed")


if __name__ == "__main__":
    port = app.config["PORT"]
    minutes = app.config["AUTO_BUNDLE_MINUTES"]
    if minutes > 0:
        threading.Thread(target=auto_handover, args=(minutes,), daemon=True).start()
    print("\n  JA-WW HUB is running")
    print(f"  Portal on this PC : http://localhost:{port}/portal")
    print(f"  Tablet server URL : http://{lan_ip()}:{port}")
    print(f"  Transfer folder   : {app.config['TRANSFER_DIR']}")
    print(f"  Auto bundle every : {minutes or 'off'} min")
    print("  Press Ctrl+C to stop.\n")
    serve(app, host="0.0.0.0", port=port, threads=8)
