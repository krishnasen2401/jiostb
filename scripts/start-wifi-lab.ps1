#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
if (-not $PSScriptRoot) { $PSScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition }
. (Join-Path $PSScriptRoot 'lab-helpers.ps1')
$base = Resolve-LabBaseDir -ScriptDir $PSScriptRoot
$adapterName = '*Wi-Fi*'
$labAddress = '192.168.137.1'

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "     JIO STB FOTA & TR-069 WI-FI HOTSPOT RESEARCH LAB      " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

# 1. Clean up old processes & ports
Write-Host "`n[1/4] Cleaning up old processes & freeing ports..." -ForegroundColor Yellow
Stop-LabPortProcesses -UdpPorts @(53,67,123) -TcpPorts @(53,80,443,7443,8443,9443) -ScriptPatterns @('captive_wifi_lab', 'mock_acs', 'fota_captive')

# 2. Stop w32time & Virtual IP on Hotspot Interface
Write-Host "[2/4] Freeing UDP 123 (w32time) & setting up Fake ACS IP Aliases on Hotspot..." -ForegroundColor Yellow
Stop-Service w32time -Force -ErrorAction SilentlyContinue
Set-Service w32time -StartupType Disabled -ErrorAction SilentlyContinue
$hotspotAdapter = Get-LabHotspotAdapter -LabAddress $labAddress

if ($hotspotAdapter) {
    Add-LabHotspotIPs -Adapter $hotspotAdapter -LabAddress $labAddress -PrefixLength 24 -AliasIPs @('49.44.112.10', '142.250.190.46')
    Write-Host "[+] Virtual IP aliases configured on: $($hotspotAdapter.Name)" -ForegroundColor Green
} else {
    Write-Host "[!] Note: Enable Windows Mobile Hotspot in Windows Settings before running if not already active." -ForegroundColor Yellow
}

# 3. Windows Firewall Rules
Write-Host "[3/4] Updating Windows Firewall rules..." -ForegroundColor Yellow
Set-LabFirewallRules -Prefix 'Jio-FOTA-Lab'

# 4. Launch Services
Write-Host "[4/4] Launching FOTA Monitor ACS and Captive Responder..." -ForegroundColor Green
$python = (Get-Command python -ErrorAction Stop).Source

Start-Process -FilePath $python -ArgumentList (Join-Path $base 'fota_monitor_acs.py') -WorkingDirectory $base

Write-Host "`n>>> Starting Universal Captive Responder on Wi-Fi Hotspot..." -ForegroundColor Cyan
& $python (Join-Path $base 'fota_captive_lab.py') --mode wifi
