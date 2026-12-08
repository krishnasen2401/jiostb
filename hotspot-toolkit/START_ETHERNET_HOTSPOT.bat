@echo off
net session >nul 2>&1
if %errorLevel% neq 0 (
    echo Requesting Administrator privileges...
    powershell -NoProfile -Command "Start-Process cmd.exe -ArgumentList '/k \"\"%~f0\"\"' -Verb RunAs"
    exit /b
)
cd /d "%~dp0"
call "%~dp0..\scripts\ensure-python.bat"
if %errorlevel% neq 0 exit /b 1

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\hotspot_core.ps1" -Mode ethernet
pause
