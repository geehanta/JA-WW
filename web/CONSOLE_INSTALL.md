# JA-WW Console – installation on the lab server

The Console runs on the **headnode `10.0.48.34`** (Linux) and stores data in
**SQL Server `10.0.49.214`, database `JA_WW`**. Commands below are typed in a
**Jupyter terminal** on the headnode (JupyterHub → New → Terminal).

Folder used below: `/mnt/biostore/ghanta/ja_ww` (change if you prefer).

---

## 0. Before you start (once)

| Who | What |
|---|---|
| DBA / you in SSMS | Run `sql/00_create_database_and_login.sql` (edit the password first), then `sql/01_create_tables.sql`. Needs **mixed-mode authentication** on the SQL Server. |
| IT | Open TCP **8070** on the headnode for the lab network, so colleagues can open `http://10.0.48.34:8070/portal`. Until then, use the JupyterHub proxy (step 6b). |

You need the database password you set in `00_create_database_and_login.sql`.

---

## 1. Upload and unpack

1. On your PC, connect to the wired network and open JupyterHub in the browser.
2. Upload `ja-ww-console.zip` with the Jupyter **Upload** button (to your home folder).
3. In a Jupyter terminal:

```bash
mkdir -p /mnt/biostore/ghanta/ja_ww
cd /mnt/biostore/ghanta/ja_ww
unzip -o ~/ja-ww-console.zip          # creates ./app
cd app
chmod +x start_console.sh stop_console.sh
mkdir -p ../photos ../inbox ../receipts ../imported
```

## 2. Install the Python packages

```bash
python3 --version                      # needs 3.10 or newer
python3 -m pip install --user -r requirements-console.txt
```

(If `pip` complains about an "externally managed environment", use
`python3 -m venv .venv && .venv/bin/pip install -r requirements-console.txt`
instead – the start script uses `.venv` automatically when it exists.)

## 3. Settings

```bash
cp .env.example .env
python3 -c "import secrets; print(secrets.token_hex(32))"   # copy the output
nano .env
```

In `.env` set:
- `JAWW_SECRET_KEY=` the value just printed
- `JAWW_SQL_PASSWORD=` the jaww_app password
- check `JAWW_SQL_SERVER=10.0.49.214`, `JAWW_SQL_DATABASE=JA_WW`, folder paths

Save (Ctrl+O, Enter, Ctrl+X), then protect it:

```bash
chmod 600 .env
```

## 4. Test the database connection

```bash
python3 manage_console.py check
```

Expected: `OK: connected to mssql database 'JA_WW' on 10.0.49.214.`
If it fails, see *Troubleshooting*.

## 5. Create your Console administrator

```bash
python3 manage_console.py create-admin
```

Use your Hub username (e.g. `hanta`) so imported data links to you. The
password is typed into a hidden prompt.

## 6. Start it

```bash
./start_console.sh            # starts in the background
./start_console.sh status     # is it running?
tail -f instance/console.log  # live log (Ctrl+C to stop watching)
./stop_console.sh             # stop
```

### 6a. Direct address (after IT opens port 8070)
`http://10.0.48.34:8070/portal`

### 6b. Through JupyterHub (works today, only for your Jupyter login)
Add this line to `.env`, then `./stop_console.sh && ./start_console.sh`:

```
JAWW_URL_PREFIX=/user/ghanta/proxy/8070
```

Open `http://10.0.48.34:8000/user/ghanta/proxy/8070/portal`.
(Remove the line again once you use the direct address.)

## 7. Keep it running (restart after reboots / crashes)

```bash
crontab -e
```

Add these two lines (adjust the path if you changed it):

```
@reboot      /mnt/biostore/ghanta/ja_ww/app/start_console.sh >/dev/null 2>&1
*/5 * * * *  /mnt/biostore/ghanta/ja_ww/app/start_console.sh >/dev/null 2>&1
```

`start_console.sh` does nothing when the Console is already running, so the
5-minute line simply restarts it if it ever stops.

---

## Everyday use: Hub → Console → Hub

1. **Hub** (your PC, Wi-Fi) → *Transfer to lab* → **Download** (one pack file).
2. Carry the file (OneDrive in the browser, or USB) to a PC on the wired network.
3. **Console** → *Import from Hub* → choose the file → **Import**.
   (Or copy zips into `/mnt/biostore/ghanta/ja_ww/inbox` and click
   *Import from the inbox folder*, or run
   `python3 manage_console.py import file.zip`.)
4. Click **Download receipts for the Hub**.
5. **Hub** → *Transfer to lab* → step 3 **Upload receipts**. Records show *In master*.

## Giving colleagues access

*Console access* page (admins):
- Hub administrators / data managers arrive with the first import – set a
  Console password for them there.
- **Add a read-only viewer** for lab staff who only need dashboards/records.
- Field collectors never sign in to the Console (tablet only).

## Updating to a new version

```bash
cd /mnt/biostore/ghanta/ja_ww
unzip -o ~/ja-ww-console.zip       # keeps your .env and instance/
cd app && ./stop_console.sh && ./start_console.sh
```

If a new version adds database columns, it comes with an updated
`sql/01_create_tables.sql` / upgrade script to run in SSMS.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Login failed for user 'jaww_app'` (18456) | Wrong password in `.env`, or mixed-mode authentication is off on the SQL Server. |
| `Adaptive Server connection failed` / timeout | The headnode can't reach `10.0.49.214:1433` – ask IT (firewall). Test: `timeout 5 bash -c '</dev/tcp/10.0.49.214/1433' && echo open` |
| `Invalid object name 'records'` | Run `sql/01_create_tables.sql` in SSMS (or grant `db_ddladmin` to jaww_app once). |
| Page loads without styling via JupyterHub | `JAWW_URL_PREFIX` missing or wrong in `.env`; restart after changing. |
| `Address already in use` | Something else uses 8070: set `JAWW_CONSOLE_PORT=8071` in `.env`. |
| Anything else | `tail -n 50 instance/console.log` and send it. |
