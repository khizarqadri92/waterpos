@echo off
rem Water POS - collects why the server does not start into tools\diagnose_report.txt
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0diagnose_server.ps1"
echo.
pause
