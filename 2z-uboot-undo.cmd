@echo off
rem U-Boot through the serial port, mode undo (see docs/en/guide.md, step 5).
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\2-uboot.ps1" -Mode undo %*
pause
