@echo off
rem Installs the boot menu, KOReader and extras on the microSD over USB (ADB). See docs/en/guide.md, step 6.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\3-install.ps1" %*
pause
