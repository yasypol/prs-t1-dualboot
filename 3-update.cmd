@echo off
rem Copies the scripts, menu, plugins and patches again (keeps KOReader and its settings).
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\3-install.ps1" -Update %*
pause
