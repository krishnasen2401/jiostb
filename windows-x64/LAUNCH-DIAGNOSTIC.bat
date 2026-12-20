@echo off
REM Double-click this file if JioSTB-Toolkit.exe appears to do nothing.
REM It self-elevates to Administrator (if needed), launches the toolkit,
REM and reports exactly what happened.
setlocal
cd /d "%~dp0"

REM --- Are we already Administrator? ---
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting administrator rights...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo Launching JioSTB-Toolkit.exe (elevated) ...
start /wait "" "%~dp0JioSTB-Toolkit.exe"
set CODE=%ERRORLEVEL%

echo.
echo The toolkit process exited with code: %CODE%
if "%CODE%"=="0" (
    echo Exit code 0 = the GUI ran and you closed it normally. Launch works.
) else (
    echo Non-zero exit = the program failed to start or crashed.
    echo.
    echo Recent Application-error events for JioSTB-Toolkit:
    powershell -NoProfile -Command "Get-WinEvent -FilterHashtable @{LogName='Application'; StartTime=(Get-Date).AddMinutes(-10)} -MaxEvents 300 -ErrorAction SilentlyContinue ^| Where-Object { $_.Message -match 'JioSTB' } ^| Select-Object -First 3 ^| ForEach-Object { $_.TimeCreated; $_.Message.Substring(0,[Math]::Min(400,$_.Message.Length)); '---' }"
)
echo.
pause
endlocal
