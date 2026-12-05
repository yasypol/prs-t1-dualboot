@echo off
rem Writes the jpa image (or a backup: 1-write-sd.cmd -Image <file>) to the microSD. Asks for administrator rights.
net session >nul 2>&1 && goto :admin
if "%~1"=="" (
    powershell -NoProfile -Command "Start-Process -Verb RunAs -FilePath '%~f0'"
) else (
    powershell -NoProfile -Command "Start-Process -Verb RunAs -FilePath '%~f0' -ArgumentList '%*'"
)
exit /b
:admin
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\1-write-sd.ps1" %*
pause
