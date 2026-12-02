@echo off
rem Water POS - backup_now
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0backup_db.ps1" %*
echo.
pause
