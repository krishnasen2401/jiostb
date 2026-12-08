#Requires -RunAsAdministrator
param(
    [ValidateSet('wifi_live', 'wifi_captive', 'ethernet_captive', 'stop')]
    [string]$Mode = 'wifi_live',
    [switch]$FerroStb,
    [switch]$Local401
)

$ErrorActionPreference = 'Continue'
if (-not $PSScriptRoot) {
    $PSScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition
}
$testDir   = Split-Path -Parent $PSScriptRoot
$repoRoot  = Split-Path -Parent (Split-Path -Parent $testDir)
$logsDir   = Join-Path $testDir 'logs'
$helpers   = Join-Path (Join-Path $repoRoot 'scripts') 'lab-helpers.ps1'

New-Item -Path $logsDir -ItemType Directory -Force | Out-Null
if (Test-Path $helpers) {
    . $helpers
}

$aliasFile = Join-Path $logsDir 'active_aliases.txt'

function Enable-WinRtHotspot {
    try {
        [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime] | Out-Null
        $profile = [Windows.Networking.Connectivity.NetworkInformation,Windows.Networking.Connectivity,ContentType=WindowsRuntime]::GetInternetConnectionProfile()
        if (-not $profile) { return $false }
        $tm = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($profile)
        if (-not $tm) { return $false }
        if ($tm.TetheringOperationalState.ToString() -ne 'On') {
            $op = $tm.StartTetheringAsync()
            for ($i = 0; $i -lt 30; $i++) {
                if ($op.Status.ToString() -ne 'Started') { break }
                Start-Sleep -Milliseconds 300
            }
        }
        return ($tm.TetheringOperationalState.ToString() -eq 'On')
    } catch {
        return $false
    }
}

function Stop-TestProcesses {
    Stop-LabPortProcesses -UdpPorts @(53,67,123) -TcpPorts @(53,80,443,7443,7547,8080,8443,9443) -ScriptPatterns @('run_test_acs', 'run_test_captive', 'mock_acs', 'captive_lab', 'captive_wifi_lab')
    Stop-LabPidFiles -BaseDir $logsDir -FileNames @('test_acs.pid', 'captive-wifi-lab.pid', 'captive-lab.pid')
}

function Remove-TestNetworkState {
    if (Test-Path $aliasFile) {
        $lines = Get-Content $aliasFile -ErrorAction SilentlyContinue
        foreach ($line in $lines) {
            if ($line -match '^(\d+)\|(.+)$') {
                $ifIdx = [int]$matches[1]
                $ipAddr = $matches[2].Trim()
                Get-NetIPAddress -InterfaceIndex $ifIdx -IPAddress $ipAddr -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
            }
        }
        Remove-Item $aliasFile -Force -ErrorAction SilentlyContinue
    }
    foreach ($ip in @('49.40.134.113', '49.44.112.10')) {
        Get-NetIPAddress -AddressFamily IPv4 -IPAddress $ip -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
    }
    Get-NetFirewallRule -DisplayName 'JioTest2519-*' -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
}

if ($Mode -eq 'stop') {
    Write-Host "[*] Stopping isolated 25.1.9 test listeners and cleaning aliases/firewall..." -ForegroundColor Yellow
    Stop-TestProcesses
    Remove-TestNetworkState
    Write-Host "[+] Cleanup complete." -ForegroundColor Green
    exit 0
}

$python = (Get-Command python -ErrorAction Stop).Source
$acsScript = Join-Path $testDir 'run_test_acs.py'
$capScript = Join-Path $testDir 'run_test_captive.py'

$extraAcsArgs = @()
if ($FerroStb) { $extraAcsArgs += '--ferrostb' }
if ($Local401) { $extraAcsArgs += '--local-401' }

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  25.1.9 / 2024-RILROOTCA ISOLATED UNLOCK TEST" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  Test Folder : $testDir"
Write-Host "  Logs Folder : $logsDir"
Write-Host "  Cert Chain  : acs_chain_2024_and_2009.pem (Leaf + 2009 + 2024 RILROOTCA)"
Write-Host "==========================================================" -ForegroundColor Cyan

Stop-TestProcesses
Remove-TestNetworkState
Show-QuickHealWarningIfPresent -ActionHint 'Re-run this test script.'

# Open firewall for TR-069 CWMP + DNS/HTTP/NTP
try {
    New-NetFirewallRule -DisplayName 'JioTest2519-TCP' -Direction Inbound -Protocol TCP -LocalPort @(53,80,7443,7547,8080,8443,9443) -Action Allow -Profile Any -ErrorAction SilentlyContinue | Out-Null
    New-NetFirewallRule -DisplayName 'JioTest2519-UDP' -Direction Inbound -Protocol UDP -LocalPort @(53,67,123) -Action Allow -Profile Any -ErrorAction SilentlyContinue | Out-Null
    New-NetFirewallRule -DisplayName 'JioTest2519-ICMP' -Direction Inbound -Protocol ICMPv4 -Action Allow -Profile Any -ErrorAction SilentlyContinue | Out-Null
} catch {}

if ($Mode -eq 'wifi_live') {
    # 1. Resolve real acs.oss.jio.com BEFORE attaching local alias
    $acsIps = @('49.40.134.113')
    try {
        $resolved = [System.Net.Dns]::GetHostAddresses('acs.oss.jio.com') |
            Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } |
            ForEach-Object { $_.IPAddressToString }
        if ($resolved) {
            $acsIps = @($resolved + '49.40.134.113' | Select-Object -Unique)
        }
    } catch {}
    $interceptIps = @($acsIps + '49.44.112.10' | Select-Object -Unique)

    # 2. Ensure Windows Mobile Hotspot is ON
    Write-Host "`n[1/3] Enabling Windows Mobile Hotspot (preserving internet access)..." -ForegroundColor Yellow
    $hsReady = Enable-WinRtHotspot
    Start-Sleep -Seconds 2
    $hotspotAdapter = Get-LabHotspotAdapter -LabAddress '192.168.137.1'
    if (-not $hotspotAdapter) {
        Write-Host "[!] Could not detect active Windows Mobile Hotspot adapter automatically." -ForegroundColor Red
        Write-Host "    Turn Mobile Hotspot ON in Settings -> Network & internet -> Mobile hotspot, then re-run." -ForegroundColor Yellow
        Remove-TestNetworkState
        exit 1
    }
    Write-Host "[+] Hotspot Adapter: $($hotspotAdapter.Name) ($($hotspotAdapter.InterfaceDescription))" -ForegroundColor Green

    # 3. Disable IPv6 RA/RouterDiscovery & attach ACS intercept IPs cleanly
    Write-Host "[2/3] Attaching local ACS intercept IP(s): $($interceptIps -join ', ')..." -ForegroundColor Yellow
    Disable-LabAdapterIPv6 -Adapter $hotspotAdapter
    $aliasLines = @()
    foreach ($ip in $interceptIps) {
        New-NetIPAddress -InterfaceIndex $hotspotAdapter.ifIndex -IPAddress $ip -PrefixLength 32 -SkipAsSource $true -ErrorAction SilentlyContinue | Out-Null
        $aliasLines += "$($hotspotAdapter.ifIndex)|$ip"
    }
    $aliasLines | Set-Content -Path $aliasFile -Encoding Ascii

    Write-Host "[3/3] Starting Mock ACS (2024+2009 RILROOTCA) in this window..." -ForegroundColor Green
    Write-Host ""
    Write-Host ">>> ACTION: Connect STB to Mobile Hotspot, then pull 12V DC plug for 5s and plug back in! <<<" -ForegroundColor Yellow
    Write-Host ">>> Press Ctrl+C when finished to cleanly remove intercept IPs and firewall rules. <<<" -ForegroundColor Cyan
    Write-Host ""

    try {
        & $python $acsScript @extraAcsArgs
    } finally {
        Write-Host "`n[*] Cleaning up intercept IPs & firewall rules..." -ForegroundColor Yellow
        Stop-TestProcesses
        Remove-TestNetworkState
    }
    exit 0
}

if ($Mode -eq 'wifi_captive') {
    Stop-Service w32time -Force -ErrorAction SilentlyContinue
    Stop-Service SharedAccess -Force -ErrorAction SilentlyContinue
    $hotspotAdapter = Get-LabHotspotAdapter -LabAddress '192.168.137.1'
    if ($hotspotAdapter) {
        Add-LabHotspotIPs -Adapter $hotspotAdapter -LabAddress '192.168.137.1' -PrefixLength 24 -AliasIPs @('8.8.8.8', '142.250.190.46', '49.44.112.10', '49.40.134.113')
        @("$($hotspotAdapter.ifIndex)|49.40.134.113") | Set-Content -Path $aliasFile -Encoding Ascii
    }
    $env:CAPTIVE_BIND_IP = '0.0.0.0'
    $acsArgLine = "`"$acsScript`" " + ($extraAcsArgs -join ' ')
    Start-Process -FilePath $python -ArgumentList $acsArgLine -WorkingDirectory $testDir
    try {
        & $python $capScript --mode wifi
    } finally {
        Stop-TestProcesses
        Remove-TestNetworkState
    }
    exit 0
}

if ($Mode -eq 'ethernet_captive') {
    Stop-Service w32time -Force -ErrorAction SilentlyContinue
    Stop-Service SharedAccess -Force -ErrorAction SilentlyContinue
    $adapter = Select-LabEthernetAdapter
    if (-not $adapter) {
        Remove-TestNetworkState
        exit 1
    }
    Set-LabAdapterStaticAndAliases -Adapter $adapter -PrimaryIP '192.168.50.1' -PrefixLength 24 -AliasIPs @('8.8.8.8', '142.250.190.46', '49.44.112.10', '49.40.134.113')
    @("$($adapter.ifIndex)|49.40.134.113") | Set-Content -Path $aliasFile -Encoding Ascii
    $env:CAPTIVE_BIND_IP = '0.0.0.0'
    $acsArgLine = "`"$acsScript`" " + ($extraAcsArgs -join ' ')
    Start-Process -FilePath $python -ArgumentList $acsArgLine -WorkingDirectory $testDir
    try {
        & $python $capScript --mode ethernet
    } finally {
        Stop-TestProcesses
        Remove-TestNetworkState
    }
    exit 0
}
