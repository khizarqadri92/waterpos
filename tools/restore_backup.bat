@echo off
rem Water POS - restore_backup
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0restore_backup.ps1" %*
echo.
pause
