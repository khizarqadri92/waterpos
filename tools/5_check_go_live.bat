@echo off
rem Water POS - 5_check_go_live
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0check_go_live.ps1" %*
echo.
pause
