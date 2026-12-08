#Requires -RunAsAdministrator
$ErrorActionPreference = 'Continue'
if (-not $PSScriptRoot) {
    $PSScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition
}
$toolkitDir = Split-Path -Parent $PSScriptRoot
$repoRoot   = Split-Path -Parent $toolkitDir
. (Join-Path (Join-Path $repoRoot 'scripts') 'lab-helpers.ps1')

$logsDir     = Join-Path $toolkitDir 'logs'
$capturesDir = Join-Path $toolkitDir 'captures'
$etlPath     = Join-Path $capturesDir 'capture.etl'
$pcapPath    = Join-Path $capturesDir 'capture.pcapng'
$reportPath  = Join-Path $logsDir 'packet_report.txt'
$proxyPid    = Join-Path $logsDir 'proxy.pid'
$stopFlag    = Join-Path $toolkitDir 'stop.flag'

New-Item -Path $stopFlag -ItemType File -Force | Out-Null
Start-Sleep -Seconds 2

if (Test-Path $proxyPid) {
    $rawPid = (Get-Content $proxyPid -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($rawPid -and ($rawPid.ToString().Trim() -match '^\d+$')) {
        Stop-Process -Id ([int]$rawPid.ToString().Trim()) -Force -ErrorAction SilentlyContinue
    }
    Remove-Item $proxyPid -Force -ErrorAction SilentlyContinue
}
Stop-LabPortProcesses -TcpPorts @(8888) -ScriptPatterns @('proxy_server.py')

try {
    [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime] | Out-Null
    $profile = [Windows.Networking.Connectivity.NetworkInformation,Windows.Networking.Connectivity,ContentType=WindowsRuntime]::GetInternetConnectionProfile()
    if ($profile) {
        $tm = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($profile)
        if ($tm.TetheringOperationalState.ToString() -eq 'On') {
            $op = $tm.StopTetheringAsync()
            for ($i = 0; $i -lt 20; $i++) {
                if ($op.Status.ToString() -ne 'Started') { break }
                Start-Sleep -Milliseconds 250
            }
        }
    }
} catch {}
Stop-Service -Name 'icssvc' -Force -ErrorAction SilentlyContinue

try {
    $netShare = New-Object -ComObject HNetCfg.HNetShare
    foreach ($conn in $netShare.EnumEveryConnection) {
        try {
            $cfg = $netShare.INetSharingConfigurationForINetConnection($conn)
            if ($cfg.SharingEnabled) { $cfg.DisableSharing() }
        } catch {}
    }
} catch {}
Stop-Service -Name 'SharedAccess' -Force -ErrorAction SilentlyContinue

$eth = Select-LabEthernetAdapter
if ($eth) {
    Set-NetIPInterface -InterfaceIndex $eth.ifIndex -AddressFamily IPv4 -Dhcp Enabled -ErrorAction SilentlyContinue
    foreach ($ip in @('192.168.50.1', '8.8.8.8', '142.250.190.46', '49.44.112.10')) {
        Get-NetIPAddress -InterfaceIndex $eth.ifIndex -IPAddress $ip -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
    }
    Set-DnsClientServerAddress -InterfaceIndex $eth.ifIndex -ResetServerAddresses -ErrorAction SilentlyContinue
}

Remove-LabFirewallRules -Prefixes @('Jio-FOTA-Lab', 'Jio-Unlock-Lab', 'LocalLab-FOTA', 'LocalLab', 'HotspotToolkit')
& pktmon.exe stop 2>$null | Out-Null
& pktmon.exe filter remove 2>$null | Out-Null

if ((Test-Path $etlPath) -and (-not (Test-Path $reportPath))) {
    & pktmon.exe etl2pcap $etlPath --out $pcapPath 2>$null | Out-Null
    $py = (Get-Command python -ErrorAction SilentlyContinue).Source
    if ($py -and (Test-Path $pcapPath)) {
        New-Item -Path $logsDir -ItemType Directory -Force | Out-Null
        & $py (Join-Path $toolkitDir 'parse_pcap.py') $pcapPath $reportPath
    }
}
Remove-Item $stopFlag -Force -ErrorAction SilentlyContinue
Write-Host "[+] Hotspot, proxy, and packet capture stopped and cleaned up." -ForegroundColor Green
