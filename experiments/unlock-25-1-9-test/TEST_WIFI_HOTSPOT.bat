@echo off
net session >nul 2>&1
if %errorLevel% neq 0 (
    echo Requesting Administrator privileges...
    powershell -NoProfile -Command "Start-Process cmd.exe -ArgumentList '/k \"\"%~f0\"\"' -Verb RunAs"
    exit /b
)
cd /d "%~dp0"

echo ==========================================================
echo   25.1.9 / 2024 RILROOTCA TEST - WI-FI HOTSPOT MODE
echo ==========================================================
echo   [1] Live Mobile Hotspot Intercept (Keeps Real Internet ON - RECOMMENDED)
echo   [2] Offline Wi-Fi Captive Lab (DNS Spoof, No Internet)
echo.
set WMODE=1
set /p WMODE="Select Wi-Fi test mode [1-2, default 1]: "

set PS_MODE=wifi_live
if "%WMODE%"=="2" set PS_MODE=wifi_captive

echo.
echo   Protocol Option:
echo   [1] Standard Zero-401 (GenieACS headers) [RECOMMENDED]
echo   [2] FerroSTB Parity Mode
echo   [3] Offline Local 401 Digest Challenge
set PCHOICE=1
set /p PCHOICE="Enter choice [1-3, default 1]: "

set EXTRA_FLAGS=
if "%PCHOICE%"=="2" set EXTRA_FLAGS=-FerroStb
if "%PCHOICE%"=="3" set EXTRA_FLAGS=-Local401

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\test_unlock_core.ps1" -Mode %PS_MODE% %EXTRA_FLAGS%
pause
