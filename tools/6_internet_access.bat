@echo off
rem Water POS - 6_internet_access  (add -Try for a temporary test address, -Remove to stop)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0internet_access.ps1" %*
echo.
pause
