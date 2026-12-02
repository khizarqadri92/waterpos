@echo off
rem Water POS updater - double-click to apply the newest update_*.zip
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" %*
echo.
pause
