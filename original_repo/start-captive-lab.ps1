#Requires -RunAsAdministrator
$ErrorActionPreference = 'Continue'
if (-not $PSScriptRoot) {
    $PSScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition
}
if (-not $PSScriptRoot) {
    $PSScriptRoot = (Get-Location).Path
}
$base = $PSScriptRoot
$helpersPath = Join-Path (Split-Path -Parent $base) 'scripts\lab-helpers.ps1'
if (-not (Test-Path $helpersPath)) {
    Write-Host "[!] ERROR: Shared helper missing at $helpersPath" -ForegroundColor Red
    Read-Host "Press Enter to exit..."
    exit 1
}
. $helpersPath

$adapterName = 'Ethernet'
$labAddress = '192.168.50.1'
$labPrefix = 24

Write-Host "Cleaning up lingering lab / mock ACS processes..."
Stop-LabPortProcesses -UdpPorts @(53,67,123) -TcpPorts @(53,80,443,7443,7547,8080,8443,9443) -ScriptPatterns @('captive_lab', 'mock_acs') -KillAnyOnPort
Stop-LabPidFiles -BaseDir $base -FileNames @('captive-lab.pid')

Write-Host "Stopping Windows Time Service (w32time) to free Port 123..."
Stop-Service w32time -Force -ErrorAction SilentlyContinue
& net.exe stop w32time /y 2>$null | Out-Null

Write-Host "Stopping Windows Mobile Hotspot / ICS service (SharedAccess) to free Port 53..."
Stop-Service -Name "SharedAccess" -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1

# Detect adapter
$adapter = Select-LabEthernetAdapter
if (-not $adapter) {
    Read-Host "Press Enter to exit..."
    exit 1
}

$adapterName = $adapter.Name
Write-Host "[+] Using Ethernet Adapter: $adapterName ($($adapter.InterfaceDescription))"

Set-LabAdapterStaticAndAliases -Adapter $adapter -PrimaryIP $labAddress -PrefixLength $labPrefix -AliasIPs @('8.8.8.8', '142.250.190.46', '49.44.112.10')
Start-Sleep -Seconds 2

Set-LabFirewallRules -Prefix 'LocalLab' -AllowIcmp -IsolateSubnet

$python = (Get-Command python -ErrorAction Stop).Source
$env:CAPTIVE_BIND_IP = '0.0.0.0'
Write-Host "Starting Mock ACS Server (mock_acs.py)..."
Start-Process -FilePath $python -ArgumentList (Join-Path $base 'mock_acs.py') -WorkingDirectory $base
Write-Host "Starting isolated captive lab (captive_lab.py) on '$adapterName' at $labAddress"
& $python (Join-Path $base 'captive_lab.py')
