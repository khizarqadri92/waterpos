@echo off
rem Water POS - stop_server
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0stop_server.ps1" %*
echo.
pause
