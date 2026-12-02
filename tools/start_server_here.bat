@echo off
rem Water POS - start_server_here
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0start_server.ps1" %*
echo.
pause
