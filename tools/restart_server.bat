@echo off
rem Water POS - restart_server
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0restart_server.ps1" %*
echo.
pause
