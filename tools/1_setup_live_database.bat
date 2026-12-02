@echo off
rem Water POS - 1_setup_live_database
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup_live.ps1" %*
echo.
pause
