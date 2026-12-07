@echo off
net session >nul 2>&1
if %errorLevel% neq 0 (
    powershell -NoProfile -Command "Start-Process cmd.exe -ArgumentList '/c \"\"%~f0\"\"' -Verb RunAs"
    exit /b
)

echo Cleaning up captive lab and mock ACS processes...
powershell -NoProfile -ExecutionPolicy Bypass -Command "& { . '%~dp0..\scripts\lab-helpers.ps1'; Stop-LabPortProcesses -TcpPorts @(7443,8443,9443) -ScriptPatterns @('mock_acs','captive_lab') -KillAnyOnPort; Remove-LabFirewallRules -Prefixes @('LocalLab') }"
powershell -NoProfile -Command "if (Test-Path '%~dp0captive-lab.pid') { Remove-Item '%~dp0captive-lab.pid' -Force }"

echo Restarting Windows Time service...
powershell -NoProfile -Command "Start-Service w32time -ErrorAction SilentlyContinue"

echo Cleanup complete.
timeout /t 2 >nul
