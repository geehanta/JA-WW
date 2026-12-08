# JA-WW web apps

Two small Flask apps that share one core:

| App | Runs on | Purpose |
|---|---|---|
| **Hub** (`jaww_hub`) | Your PC, on the Wi-Fi with the tablets | Tablet sync API, users, categories, sync monitor, staging database, bundles in `web\data` |
| **Console** (`jaww_console`, next) | Lab network (10.0.x) | Imports bundles into SQL Server `JA_WW`, dashboards, data health, writes receipts back |

```
Tablets ⇄ HUB (SQLite) ──download bundles──▶ OneDrive (browser) / USB ──▶ CONSOLE import ──▶ SQL Server JA_WW
                     ◀──upload receipts ◀────────────────────────────── CONSOLE receipts
```

## Layout
```
web/
  jaww_core/      shared: models, processing, security, bundle format, UI
  jaww_hub/       the Hub app (api.py, portal.py, handover.py, templates/)
  run_hub.py      start the Hub          start_hub.bat  (double-click)
  manage_hub.py   create-admin | set-password | stats
  .env.example    settings template -> copy to .env
  instance/hub/   created on first run: hub.sqlite3 + photos (not in git)
  data/           bundles (+ receipts/) - the transfer folder (not in git)
```

## Hub API (tablets)
| Method | Path | Purpose |
|---|---|---|
| GET  | /health | reachability |
| POST | /auth/login | `{username,password}` -> `{token,user}` |
| GET  | /sync/users | user roster for offline sign-in |
| GET  | /sync/categories | categories managed in the portal |
| POST | /sync/push | `{records:[...]}` -> `{accepted, rejected}` |
| POST | /media/upload | multipart `record_id`, `field_key`, `file` |

All paths also exist under `/api/v1/`.

## Bundles and receipts
See `jaww_core/bundles.py` for the exact format. Bundles are numbered,
incremental and checksummed; importing one twice is harmless. The Console
gives you `receipt-NNNNNN.json` files; upload them on the Hub's Transfer page
and the Hub marks those records "in master". Records edited after bundling wait for a later receipt.
