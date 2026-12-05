@echo off
rem Full copy of the microSD to the PC (only reads the card). Asks for administrator rights.
net session >nul 2>&1 && goto :admin
if "%~1"=="" (
    powershell -NoProfile -Command "Start-Process -Verb RunAs -FilePath '%~f0'"
) else (
    powershell -NoProfile -Command "Start-Process -Verb RunAs -FilePath '%~f0' -ArgumentList '%*'"
)
exit /b
:admin
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\backup-sd.ps1" %*
pause
