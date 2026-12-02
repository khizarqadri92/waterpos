@echo off
rem Water POS - 4_setup_backups
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup_backups.ps1" %*
echo.
pause
