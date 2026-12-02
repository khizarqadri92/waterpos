@echo off
rem Water POS - 2_build_app
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build_app.ps1" %*
echo.
pause
