#Requires -RunAsAdministrator
$ErrorActionPreference = 'SilentlyContinue'
if (-not $PSScriptRoot) { $PSScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition }
. (Join-Path $PSScriptRoot 'lab-helpers.ps1')
$base = Resolve-LabBaseDir -ScriptDir $PSScriptRoot

Write-Host "==========================================================" -ForegroundColor Yellow
Write-Host "         STOPPING JIO STB RESEARCH LAB SERVERS             " -ForegroundColor Yellow
Write-Host "==========================================================" -ForegroundColor Yellow

# 1. Kill listening processes on lab ports & python scripts
Stop-LabPortProcesses -UdpPorts @(53, 67, 123) -TcpPorts @(53, 67, 80, 443, 7443, 8080, 8443, 9443) -ScriptPatterns @('fota_captive_lab', 'fota_monitor_acs', 'captive_wifi_lab', 'captive_lab', 'mock_acs') -KillAnyOnPort

# 2. Clean pid files
Get-ChildItem -Path $base -Filter "*.pid" | Remove-Item -Force -ErrorAction SilentlyContinue

# 3. Clean up firewall rules
Remove-LabFirewallRules -Prefixes @('Jio-FOTA-Lab', 'LocalLab', 'LocalLab-WifiHotspot')

# 5. Restart w32time
Start-Service w32time -ErrorAction SilentlyContinue

Write-Host "[+] All lab processes stopped and ports freed." -ForegroundColor Green
