@echo off
REM Starts the JA-WW Hub. Double-click, or run from a terminal.
cd /d "%~dp0"
call .venv\Scripts\activate.bat
python run_hub.py
pause
