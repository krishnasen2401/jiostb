#Requires -RunAsAdministrator
param(
    [ValidateSet('wifi', 'ethernet')]
    [string]$Mode = 'wifi',
    [int]$ProxyPort = 8888,
    [string]$BlockExt = ''
)

$ErrorActionPreference = 'Continue'
if (-not $PSScriptRoot) {
    $PSScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition
}
$toolkitDir = Split-Path -Parent $PSScriptRoot
$repoRoot   = Split-Path -Parent $toolkitDir
. (Join-Path (Join-Path $repoRoot 'scripts') 'lab-helpers.ps1')

$logsDir     = Join-Path $toolkitDir 'logs'
$capturesDir = Join-Path $toolkitDir 'captures'
New-Item -Path $logsDir, $capturesDir -ItemType Directory -Force | Out-Null

$etlPath     = Join-Path $capturesDir 'capture.etl'
$pcapPath    = Join-Path $capturesDir 'capture.pcapng'
$reportPath  = Join-Path $logsDir 'packet_report.txt'
$livePath    = Join-Path $logsDir 'live_status.txt'
$dlLogPath   = Join-Path $logsDir 'download_urls.txt'
$proxyLog    = Join-Path $logsDir 'proxy_traffic.log'
$proxyPid    = Join-Path $logsDir 'proxy.pid'
$stopFlag    = Join-Path $toolkitDir 'stop.flag'

function Get-HotspotManager {
    try {
        [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime] | Out-Null
        $profile = [Windows.Networking.Connectivity.NetworkInformation,Windows.Networking.Connectivity,ContentType=WindowsRuntime]::GetInternetConnectionProfile()
        if ($profile) {
            return [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($profile)
        }
    } catch {}
    return $null
}

function Set-HotspotState {
    param([bool]$Enable)
    $tm = Get-HotspotManager
    if (-not $tm) { return $null }
    try {
        if ($Enable -and ($tm.TetheringOperationalState.ToString() -ne 'On')) {
            $op = $tm.StartTetheringAsync()
            for ($i = 0; $i -lt 30; $i++) {
                if ($op.Status.ToString() -ne 'Started') { break }
                Start-Sleep -Milliseconds 300
            }
        } elseif ((-not $Enable) -and ($tm.TetheringOperationalState.ToString() -eq 'On')) {
            $op = $tm.StopTetheringAsync()
            for ($i = 0; $i -lt 20; $i++) {
                if ($op.Status.ToString() -ne 'Started') { break }
                Start-Sleep -Milliseconds 250
            }
        }
    } catch {}
    return $tm
}

function Disable-AllIcsSharing {
    try {
        $netShare = New-Object -ComObject HNetCfg.HNetShare
        foreach ($conn in $netShare.EnumEveryConnection) {
            try {
                $cfg = $netShare.INetSharingConfigurationForINetConnection($conn)
                if ($cfg.SharingEnabled) { $cfg.DisableSharing() }
            } catch {}
        }
    } catch {}
}

function Restore-EthernetDhcp {
    param($Adapter)
    if (-not $Adapter) { return }
    try {
        Set-NetIPInterface -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -Dhcp Enabled -ErrorAction SilentlyContinue
        Set-NetIPInterface -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -Forwarding Enabled -ErrorAction SilentlyContinue
        foreach ($ip in @('192.168.50.1', '8.8.8.8', '142.250.190.46', '49.44.112.10')) {
            Get-NetIPAddress -InterfaceIndex $Adapter.ifIndex -IPAddress $ip -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
        }
        Get-NetRoute -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
        Set-DnsClientServerAddress -InterfaceIndex $Adapter.ifIndex -ResetServerAddresses -ErrorAction SilentlyContinue
    } catch {}
}

function Stop-ToolkitProxy {
    if (Test-Path $proxyPid) {
        $rawPid = (Get-Content $proxyPid -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($rawPid -and ($rawPid.ToString().Trim() -match '^\d+$')) {
            Stop-Process -Id ([int]$rawPid.ToString().Trim()) -Force -ErrorAction SilentlyContinue
        }
        Remove-Item $proxyPid -Force -ErrorAction SilentlyContinue
    }
    Stop-LabPortProcesses -TcpPorts @($ProxyPort) -ScriptPatterns @('proxy_server.py')
}

function Export-PacketCapture {
    if (-not (Test-Path $etlPath)) { return }
    & pktmon.exe etl2pcap $etlPath --out $pcapPath 2>$null | Out-Null
    $py = (Get-Command python -ErrorAction SilentlyContinue).Source
    if ($py -and (Test-Path $pcapPath)) {
        & $py (Join-Path $toolkitDir 'parse_pcap.py') $pcapPath $reportPath | Out-Null
    }
}

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  HOTSPOT + PROXY + PACKET TOOLKIT (MODE: $($Mode.ToUpper()))" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

# 1. Clean old conflicting labs, firewall blocks, and spoofed aliases
Write-Host "`n[1/5] Cleaning old lab listeners & leftover firewall blocks..." -ForegroundColor Yellow
& pktmon.exe stop 2>$null | Out-Null
& pktmon.exe filter remove 2>$null | Out-Null
Remove-Item $stopFlag -Force -ErrorAction SilentlyContinue
Stop-ToolkitProxy
Stop-LabPortProcesses -UdpPorts @(53,67,123) -TcpPorts @(53,80,443,7443,7547,8080,8443,9443) -ScriptPatterns @('fota_captive', 'captive_lab', 'captive_wifi_lab', 'mock_acs', 'fota_monitor')
Stop-LabPidFiles -BaseDir $repoRoot -FileNames @('fota-lab.pid', 'captive-lab.pid')
Remove-LabFirewallRules -Prefixes @('Jio-FOTA-Lab', 'Jio-Unlock-Lab', 'LocalLab-FOTA', 'LocalLab', 'HotspotToolkit')
Start-Service w32time -ErrorAction SilentlyContinue

$eth = Select-LabEthernetAdapter
if ($eth) { Restore-EthernetDhcp -Adapter $eth }
$hsOld = Get-LabHotspotAdapter -LabAddress '192.168.137.1'
if ($hsOld) {
    foreach ($ip in @('49.44.112.10', '142.250.190.46', '8.8.8.8')) {
        Get-NetIPAddress -InterfaceIndex $hsOld.ifIndex -IPAddress $ip -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
    }
}

# 2. Configure Internet Sharing (Wi-Fi Mobile Hotspot OR Ethernet ICS)
$ssid = 'N/A'
$pass = 'N/A'
if ($Mode -eq 'wifi') {
    Write-Host "[2/5] Starting Windows Mobile Hotspot (with normal Internet)..." -ForegroundColor Yellow
    Disable-AllIcsSharing
    $tm = Set-HotspotState -Enable $true
    if (-not $tm -or ($tm.TetheringOperationalState.ToString() -ne 'On')) {
        Write-Host "[!] Could not auto-start Mobile Hotspot. Press Win+A and turn Mobile Hotspot ON manually." -ForegroundColor Yellow
        for ($w = 0; $w -lt 60; $w++) {
            Start-Sleep -Seconds 1
            $tm = Get-HotspotManager
            if ($tm -and ($tm.TetheringOperationalState.ToString() -eq 'On')) { break }
        }
    }
    if ($tm) {
        $cfg = $tm.GetCurrentAccessPointConfiguration()
        $ssid = $cfg.Ssid
        $pass = $cfg.Passphrase
        Write-Host "[+] Hotspot SSID     : $ssid" -ForegroundColor Green
        Write-Host "[+] Hotspot Password : $pass" -ForegroundColor Green
    }
} else {
    Write-Host "[2/5] Configuring Ethernet Internet Sharing (Wi-Fi -> Ethernet ICS)..." -ForegroundColor Yellow
    if (-not $eth) {
        Write-Host "[!] No Ethernet adapter detected." -ForegroundColor Red
        exit 1
    }
    $wifi = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
        $_.Status -eq 'Up' -and ($_.Name -like 'Wi-Fi*' -or $_.PhysicalMediaType -eq 'Native 802.11' -or $_.MediaType -eq 'Native 802.11')
    } | Select-Object -First 1
    if (-not $wifi) {
        Write-Host "[!] No active Wi-Fi uplink found to share over Ethernet." -ForegroundColor Red
        exit 1
    }
    Set-HotspotState -Enable $false | Out-Null
    Stop-Service -Name 'icssvc' -Force -ErrorAction SilentlyContinue
    Disable-AllIcsSharing
    Stop-Service -Name 'SharedAccess' -Force -ErrorAction SilentlyContinue
    Restore-EthernetDhcp -Adapter $eth
    Start-Sleep -Seconds 1

    Set-Service -Name 'SharedAccess' -StartupType Manual -ErrorAction SilentlyContinue
    Start-Service -Name 'SharedAccess' -ErrorAction SilentlyContinue
    $netShare = New-Object -ComObject HNetCfg.HNetShare
    $pubConn = $null; $privConn = $null
    foreach ($conn in $netShare.EnumEveryConnection) {
        $props = $netShare.NetConnectionProps($conn)
        if ($props.Name -eq $wifi.Name) { $pubConn = $conn }
        if ($props.Name -eq $eth.Name)  { $privConn = $conn }
    }
    if (-not $pubConn -or -not $privConn) {
        Write-Host "[!] Could not bind HNetCfg.HNetShare between '$($wifi.Name)' and '$($eth.Name)'." -ForegroundColor Red
        exit 1
    }
    $netShare.INetSharingConfigurationForINetConnection($pubConn).EnableSharing(0)
    $netShare.INetSharingConfigurationForINetConnection($privConn).EnableSharing(1)
    Start-Sleep -Seconds 2
    if ($eth.Status -ne 'Up') {
        Write-Host "[!] Note: '$($eth.Name)' shows Disconnected — make sure Ethernet cable is plugged in and client is powered ON." -ForegroundColor Yellow
    } else {
        Write-Host "[+] Ethernet ICS ready on $($eth.Name) (192.168.137.1)." -ForegroundColor Green
    }
}

# 3. Allow Proxy + DNS + DHCP through Windows Firewall (no IPv6/443 blocking)
Write-Host "[3/5] Allowing Proxy (:$ProxyPort), DNS (:53), DHCP (:67) on Windows Firewall..." -ForegroundColor Yellow
if (Get-Command New-NetFirewallRule -ErrorAction SilentlyContinue) {
    New-NetFirewallRule -DisplayName 'HotspotToolkit-Allow-TCP' -Group 'HotspotToolkit' -Direction Inbound -Action Allow -Protocol TCP -LocalPort $ProxyPort,53 -Profile Any | Out-Null
    New-NetFirewallRule -DisplayName 'HotspotToolkit-Allow-UDP' -Group 'HotspotToolkit' -Direction Inbound -Action Allow -Protocol UDP -LocalPort 53,67 -Profile Any | Out-Null
}

# 4. Launch HTTP/HTTPS Monitor Proxy window
Write-Host "[4/5] Launching HTTP/HTTPS Monitor Proxy on 0.0.0.0:$ProxyPort..." -ForegroundColor Yellow
Remove-Item $proxyLog, $dlLogPath, $livePath, $reportPath -Force -ErrorAction SilentlyContinue
$python = (Get-Command python -ErrorAction Stop).Source
$proxyArgs = "`"$(Join-Path $toolkitDir 'proxy_server.py')`" --port $ProxyPort --traffic-log `"$proxyLog`" --downloads-log `"$dlLogPath`" --pid-file `"$proxyPid`""
if ($BlockExt) { $proxyArgs += " --block-ext `"$BlockExt`"" }
Start-Process -FilePath $python -ArgumentList $proxyArgs -WorkingDirectory $toolkitDir

# 5. Start PktMon full-packet capture
Write-Host "[5/5] Starting PktMon Packet Capture (DNS 53, HTTP 80, HTTPS 443, Alt 8443, Proxy $ProxyPort)..." -ForegroundColor Yellow
Remove-Item $etlPath, $pcapPath -Force -ErrorAction SilentlyContinue
& pktmon.exe filter add DNS53 -p 53 | Out-Null
& pktmon.exe filter add HTTP80 -t TCP -p 80 | Out-Null
& pktmon.exe filter add HTTPS443 -t TCP -p 443 | Out-Null
& pktmon.exe filter add ALT8443 -t TCP -p 8443 | Out-Null
& pktmon.exe filter add PROXY -t TCP -p $ProxyPort | Out-Null
& pktmon.exe start --capture --comp nics --pkt-size 0 --log-mode circular -s 512 -f $etlPath | Out-Null

Write-Host "`n==========================================================" -ForegroundColor Green
Write-Host "  HOTSPOT + PROXY + PACKET MONITOR RUNNING!" -ForegroundColor Green
if ($Mode -eq 'wifi') {
    Write-Host "  Wi-Fi SSID / Pass : $ssid / $pass" -ForegroundColor Cyan
}
Write-Host "  Optional Proxy    : 192.168.137.1:$ProxyPort (for full HTTP/download logs)" -ForegroundColor Cyan
Write-Host "  Live Proxy Log    : logs\proxy_traffic.log" -ForegroundColor Gray
Write-Host "  Download URLs Log : logs\download_urls.txt" -ForegroundColor Gray
Write-Host "  Keys: [S] Save live packet report now | [ENTER] / [Q] Stop & clean up" -ForegroundColor Yellow
Write-Host "==========================================================" -ForegroundColor Green

try {
    while ($true) {
        $nowStr = Get-Date -Format 'HH:mm:ss'
        $arpClients = (& arp.exe -a 2>$null | Select-String '192\.168\.137\.' | ForEach-Object { $_.Line.Trim() })
        $counters = (& pktmon.exe counters 2>&1 | Out-String)
        $dlTail = if (Test-Path $dlLogPath) { (Get-Content $dlLogPath -Tail 8 | Out-String) } else { '(none yet)' }
        @(
            "=== Hotspot Toolkit Live Status ($nowStr) | Mode: $($Mode.ToUpper()) ==="
            "Proxy: 192.168.137.1:$ProxyPort | SSID: $ssid"
            ""
            "[Connected 192.168.137.x ARP Clients]"
            $(if ($arpClients) { $arpClients -join "`r`n" } else { "(none detected yet)" })
            ""
            "[Recent Download / Redirect URLs]"
            $dlTail.Trim()
            ""
            "[PktMon Counters]"
            $counters.Trim()
        ) | Set-Content -Path $livePath -Encoding UTF8

        if (Test-Path $stopFlag) {
            Write-Host "`n[*] Stop flag detected. Shutting down cleanly..." -ForegroundColor Cyan
            break
        }
        if ([Console]::KeyAvailable) {
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq 'S') {
                Write-Host "`n[*] Exporting live packet snapshot without stopping hotspot..." -ForegroundColor Cyan
                & pktmon.exe stop 2>$null | Out-Null
                Export-PacketCapture
                if (Test-Path $reportPath) {
                    Write-Host "[+] Updated $reportPath" -ForegroundColor Green
                }
                & pktmon.exe start --capture --comp nics --pkt-size 0 --log-mode circular -s 512 -f $etlPath | Out-Null
            } elseif ($k.Key -eq 'Enter' -or $k.Key -eq 'Escape' -or $k.Key -eq 'Q') {
                Write-Host "`n[*] Stopping hotspot, proxy & exporting packet report..." -ForegroundColor Cyan
                break
            }
        }
        Start-Sleep -Seconds 3
    }
} finally {
    Write-Host "`n[*] Cleaning up..." -ForegroundColor Yellow
    Stop-ToolkitProxy
    if ($Mode -eq 'wifi') {
        Set-HotspotState -Enable $false | Out-Null
        Stop-Service -Name 'icssvc' -Force -ErrorAction SilentlyContinue
    } else {
        Disable-AllIcsSharing
        Stop-Service -Name 'SharedAccess' -Force -ErrorAction SilentlyContinue
        if ($eth) { Restore-EthernetDhcp -Adapter $eth }
    }
    Remove-LabFirewallRules -Prefixes @('HotspotToolkit')
    & pktmon.exe stop 2>$null | Out-Null
    & pktmon.exe filter remove 2>$null | Out-Null
    Export-PacketCapture
    Remove-Item $stopFlag -Force -ErrorAction SilentlyContinue
    Write-Host "[+] Done. Report: $reportPath | Proxy log: $proxyLog | Downloads: $dlLogPath" -ForegroundColor Green
}
