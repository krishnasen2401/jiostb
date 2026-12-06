#Requires -RunAsAdministrator
$ErrorActionPreference = 'Continue'
if (-not $PSScriptRoot) {
    $PSScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition
}
if (-not $PSScriptRoot) {
    $PSScriptRoot = (Get-Location).Path
}
. (Join-Path $PSScriptRoot 'lab-helpers.ps1')
$base = Resolve-LabBaseDir -ScriptDir $PSScriptRoot
$adapterName = 'Ethernet'
$labAddress = '192.168.50.1'
$labPrefix = 24

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "       JIO STB FOTA & TR-069 ETHERNET RESEARCH LAB         " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

# 1. Clean up old processes & ports
Write-Host "`n[1/5] Cleaning up old processes & freeing ports..." -ForegroundColor Yellow
Stop-LabPortProcesses -UdpPorts @(53,67,123) -TcpPorts @(53,80,443,7443,7547,8080,8443,9443) -ScriptPatterns @('fota_captive', 'captive_lab', 'mock_acs')
Stop-LabPidFiles -BaseDir $base -FileNames @('fota-lab.pid', 'captive-lab.pid')

# 2. Stop w32time for NTP port 123 & SharedAccess for DNS port 53
Write-Host "[2/5] Stopping Windows Time Service (w32time)..." -ForegroundColor Yellow
Stop-Service w32time -ErrorAction SilentlyContinue

Write-Host "      Stopping Windows Mobile Hotspot / ICS service (SharedAccess)..." -ForegroundColor Yellow
Stop-Service -Name "SharedAccess" -Force -ErrorAction SilentlyContinue

Show-QuickHealWarningIfPresent -ActionHint 'Re-run this lab script.'

# 3. Configure Ethernet Interface (with USB-to-Ethernet support)
Write-Host "[3/5] Detecting Ethernet / USB-to-Ethernet Adapter..." -ForegroundColor Yellow
$adapter = Select-LabEthernetAdapter
if (-not $adapter) {
    Read-Host "Press Enter to exit..."
    exit 1
}

$adapterName = $adapter.Name
Write-Host "[+] Configuring Adapter: $adapterName ($($adapter.InterfaceDescription)) to $labAddress..." -ForegroundColor Green
Set-LabAdapterStaticAndAliases -Adapter $adapter -PrimaryIP $labAddress -PrefixLength $labPrefix -AliasIPs @('8.8.8.8', '142.250.190.46', '49.44.112.10')

# 4. Windows Firewall Rules
Write-Host "[4/5] Updating Windows Firewall rules for Lab..." -ForegroundColor Yellow
Set-LabFirewallRules -Prefix 'Jio-FOTA-Lab' -AllowIcmp

# 5. Launch Services
Write-Host "[5/5] Launching FOTA Monitor ACS and Captive Responder..." -ForegroundColor Green
$python = (Get-Command python -ErrorAction Stop).Source

# Start monitor ACS in a separate console window for live logging
Start-Process -FilePath $python -ArgumentList (Join-Path $base 'fota_monitor_acs.py') -WorkingDirectory $base

Write-Host "`n>>> Starting Universal Captive Responder on Ethernet..." -ForegroundColor Cyan
& $python (Join-Path $base 'fota_captive_lab.py') --mode ethernet
