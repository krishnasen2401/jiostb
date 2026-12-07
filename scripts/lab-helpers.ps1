# Shared PowerShell helpers compatible with Windows 7 (PowerShell 2.0+) and Windows 8/10/11

function Resolve-LabBaseDir {
    param([string]$ScriptDir)
    $d = $ScriptDir
    if (-not $d) { $d = (Get-Location).Path }
    $parent = Split-Path -Parent $d
    if ($parent -and (Test-Path $parent)) { return $parent }
    return (Get-Location).Path
}

function Stop-LabPidFiles {
    param([string]$BaseDir, [string[]]$FileNames)
    foreach ($fn in $FileNames) {
        $p = Join-Path $BaseDir $fn
        if (Test-Path $p) {
            $raw = (Get-Content $p -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($raw -and ($raw.ToString().Trim() -match '^\d+$')) {
                Stop-Process -Id ([int]$raw.ToString().Trim()) -Force -ErrorAction SilentlyContinue
            }
            Remove-Item $p -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-NetstatPidsByPort {
    param([string]$Proto, [int[]]$Ports)
    $pids = @{}
    $lines = & netstat.exe -ano -p $Proto 2>$null
    foreach ($line in $lines) {
        $trim = $line.Trim()
        if ($trim -notmatch "^$Proto\s+\S+:(\d+)\s+") { continue }
        $port = [int]$matches[1]
        if ($Ports -notcontains $port) { continue }
        $parts = $trim -split '\s+'
        $ownerRaw = $parts[$parts.Length - 1]
        if ($ownerRaw -match '^\d+$') {
            $pidVal = [int]$ownerRaw
            if ($pidVal -gt 4) { $pids[$pidVal] = $true }
        }
    }
    return @($pids.Keys)
}

function Stop-LabPortProcesses {
    param(
        [int[]]$UdpPorts = @(),
        [int[]]$TcpPorts = @(),
        [string[]]$ScriptPatterns = @(),
        [switch]$KillAnyOnPort
    )
    $useNativeNet = $null -ne (Get-Command Get-NetUDPEndpoint -ErrorAction SilentlyContinue)

    $portPids = @()
    if ($useNativeNet) {
        try {
            if ($UdpPorts.Count -gt 0) {
                $portPids += @(Get-NetUDPEndpoint -LocalPort $UdpPorts -ErrorAction SilentlyContinue | ForEach-Object { $_.OwningProcess })
            }
        } catch {}
        try {
            if ($TcpPorts.Count -gt 0) {
                $portPids += @(Get-NetTCPConnection -LocalPort $TcpPorts -ErrorAction SilentlyContinue | ForEach-Object { $_.OwningProcess })
            }
        } catch {}
    } else {
        try {
            if ($UdpPorts.Count -gt 0) { $portPids += Get-NetstatPidsByPort -Proto 'UDP' -Ports $UdpPorts }
            if ($TcpPorts.Count -gt 0) { $portPids += Get-NetstatPidsByPort -Proto 'TCP' -Ports $TcpPorts }
        } catch {}
    }

    foreach ($ownerPid in ($portPids | Select-Object -Unique)) {
        if ($ownerPid -and $ownerPid -gt 4 -and $ownerPid -ne $PID) {
            if ($KillAnyOnPort) {
                Stop-Process -Id $ownerPid -Force -ErrorAction SilentlyContinue
            } else {
                $proc = Get-Process -Id $ownerPid -ErrorAction SilentlyContinue
                if ($proc -and $proc.ProcessName -like '*python*') {
                    Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }

    if ($ScriptPatterns.Count -gt 0) {
        try {
            # Get-WmiObject works on both PowerShell 2.0 (Win7) and PowerShell 5.1 (Win10/11)
            $procs = Get-WmiObject Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                $_.Name -like '*python*' -and $_.ProcessId -ne $PID
            }
            foreach ($pr in $procs) {
                $cmd = [string]$pr.CommandLine
                foreach ($pat in $ScriptPatterns) {
                    if ($cmd -like "*$pat*") {
                        Stop-Process -Id $pr.ProcessId -Force -ErrorAction SilentlyContinue
                        break
                    }
                }
            }
        } catch {}
    }
}

function Show-QuickHealWarningIfPresent {
    param([string]$ActionHint = 'Re-run this script.')
    $qhProcesses = Get-Process -Name '*quickheal*', '*qh*', '*onlinent*', '*sclnt*' -ErrorAction SilentlyContinue
    $qhServices = Get-Service -Name '*quickheal*', '*qh*' -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' }
    if ($qhProcesses -or $qhServices) {
        $detectedName = if ($qhProcesses) { $qhProcesses[0].ProcessName } else { $qhServices[0].Name }
        Write-Host ''
        Write-Host '==========================================================' -ForegroundColor Yellow
        Write-Host "[!] Quick Heal Antivirus / Firewall detected ($detectedName)" -ForegroundColor Yellow
        Write-Host '    Quick Heal blocks Python from binding DNS Port 53 (WinError 10013).' -ForegroundColor Yellow
        Write-Host '    TO RESOLVE (2 clicks):' -ForegroundColor Cyan
        Write-Host "    1. Right-click the green 'Q' Quick Heal icon in the taskbar tray." -ForegroundColor Cyan
        Write-Host "    2. Click 'Pause Protection' -> Select '15 minutes' (or 30 mins)." -ForegroundColor Cyan
        Write-Host "    3. $ActionHint" -ForegroundColor Cyan
        Write-Host "==========================================================`n" -ForegroundColor Yellow
    }
}

function Get-LabEthernetAdapters {
    if (Get-Command Get-NetAdapter -ErrorAction SilentlyContinue) {
        return @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
            $_.PhysicalMediaType -ne 'Native 802.11' -and
            $_.PhysicalMediaType -ne 'BlueTooth' -and
            $_.MediaType -ne 'Native 802.11' -and
            $_.InterfaceDescription -notmatch 'Virtual|Hyper-V|Loopback|TAP|VPN|Host-Only|Bluetooth|Wi-Fi|Wireless|Direct|Tunnel|Tailscale' -and
            $_.Status -ne 'Disabled'
        })
    }

    # Windows 7 / WMI fallback (note: NetEnabled is False when cable is unplugged; ConfigManagerErrorCode 22 = disabled)
    $list = @()
    $excludeRe = 'Virtual|Hyper-V|Loopback|TAP|VPN|Host-Only|Bluetooth|Wi-Fi|Wireless|802\.11|Direct|Tunnel|Tailscale|WAN Miniport|Microsoft Kernel|ISATAP|Teredo'
    $wmiAdapters = Get-WmiObject Win32_NetworkAdapter -ErrorAction SilentlyContinue | Where-Object {
        $_.NetConnectionID -and
        $_.ConfigManagerErrorCode -eq 0 -and
        ($_.AdapterTypeId -eq 0 -or $_.PhysicalAdapter -eq $true) -and
        $_.Name -notmatch $excludeRe -and
        $_.NetConnectionID -notmatch $excludeRe
    }
    foreach ($w in $wmiAdapters) {
        $stat = if ($w.NetConnectionStatus -eq 2) { 'Up' } else { 'Disconnected' }
        $list += New-Object PSObject -Property @{
            Name                 = [string]$w.NetConnectionID
            InterfaceDescription = [string]$w.Name
            ifIndex              = [int]$w.InterfaceIndex
            Status               = $stat
        }
    }
    return @($list)
}

function Select-LabEthernetAdapter {
    $all = @(Get-LabEthernetAdapters)
    if ($all.Count -eq 0) {
        Write-Host '[!] ERROR: No wired or USB-to-Ethernet adapter found!' -ForegroundColor Red
        Write-Host '    Please connect your USB-to-Ethernet adapter or Ethernet cable and re-run.' -ForegroundColor Yellow
        return $null
    }
    if ($all.Count -eq 1) {
        $a = $all[0]
        Write-Host "[+] Automatically selected Ethernet Adapter: $($a.Name) ($($a.InterfaceDescription)) - Status: $($a.Status)" -ForegroundColor Green
        return $a
    }

    Write-Host ''
    Write-Host '==========================================================' -ForegroundColor Cyan
    Write-Host "Multiple Ethernet adapters detected ($($all.Count) found):" -ForegroundColor Cyan
    Write-Host '==========================================================' -ForegroundColor Cyan

    $defaultIdx = 0
    for ($i = 0; $i -lt $all.Count; $i++) {
        if ($all[$i].Status -eq 'Up') {
            $defaultIdx = $i
            break
        } elseif ($all[$i].InterfaceDescription -match 'USB|AX88|RTL815|ASIX|Dongle') {
            $defaultIdx = $i
        }
    }
    for ($i = 0; $i -lt $all.Count; $i++) {
        $a = $all[$i]
        $rec = if ($i -eq $defaultIdx) { ' [RECOMMENDED]' } else { '' }
        $stat = if ($a.Status -eq 'Up') { 'Up (Cable Connected)' } else { $a.Status }
        Write-Host "  [$($i+1)] $($a.Name) ($($a.InterfaceDescription)) - $stat$rec"
    }
    Write-Host ''
    $choice = Read-Host "Select adapter connected to your Jio STB [1-$($all.Count), default $($defaultIdx+1)]: "
    if (-not $choice -or -not ($choice -match '^\d+$')) {
        $sel = $defaultIdx
    } else {
        $parsed = [int]$choice - 1
        $sel = if ($parsed -ge 0 -and $parsed -lt $all.Count) { $parsed } else { $defaultIdx }
    }
    $picked = $all[$sel]
    Write-Host "[+] Selected Ethernet Adapter: $($picked.Name) ($($picked.InterfaceDescription))`n" -ForegroundColor Green
    return $picked
}

function Convert-PrefixToMask {
    param([int]$PrefixLength)
    switch ($PrefixLength) {
        24 { return '255.255.255.0' }
        32 { return '255.255.255.255' }
        16 { return '255.255.0.0' }
        default {
            $bits = ([uint32]::MaxValue) -shl (32 - $PrefixLength)
            return ("{0}.{1}.{2}.{3}" -f (($bits -shr 24) -band 255), (($bits -shr 16) -band 255), (($bits -shr 8) -band 255), ($bits -band 255))
        }
    }
}

function Disable-LabAdapterIPv6 {
    param($Adapter)
    if (-not $Adapter) { return }
    if (Get-Command Set-NetIPInterface -ErrorAction SilentlyContinue) {
        Set-NetIPInterface -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv6 -Forwarding Disabled -RouterDiscovery Disabled -ManagedAddressConfiguration Disabled -OtherStatefulConfiguration Disabled -Advertising Disabled -ErrorAction SilentlyContinue
    } else {
        $ifName = $Adapter.Name
        & netsh.exe interface ipv6 set interface "interface=$ifName" forwarding=disabled routerdiscovery=disabled managedaddress=disabled otherstateful=disabled advertise=disabled 2>$null | Out-Null
    }
}

function Set-LabAdapterStaticAndAliases {
    param(
        $Adapter,
        [string]$PrimaryIP,
        [int]$PrefixLength = 24,
        [string[]]$AliasIPs = @()
    )
    & netsh.exe interface portproxy reset | Out-Null
    Disable-LabAdapterIPv6 -Adapter $Adapter

    if (Get-Command New-NetIPAddress -ErrorAction SilentlyContinue) {
        Set-NetIPInterface -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -Forwarding Disabled -ErrorAction SilentlyContinue
        Get-NetRoute -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
        Get-NetIPAddress -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -ne '127.0.0.1' } | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
        Set-NetIPInterface -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -Dhcp Disabled -ErrorAction SilentlyContinue

        New-NetIPAddress -InterfaceIndex $Adapter.ifIndex -IPAddress $PrimaryIP -PrefixLength $PrefixLength -ErrorAction SilentlyContinue | Out-Null
        foreach ($alias in $AliasIPs) {
            New-NetIPAddress -InterfaceIndex $Adapter.ifIndex -IPAddress $alias -PrefixLength 32 -ErrorAction SilentlyContinue | Out-Null
        }
    } else {
        # Windows 7 / netsh fallback
        $mask = Convert-PrefixToMask -PrefixLength $PrefixLength
        $ifName = $Adapter.Name
        & netsh.exe interface ipv4 set interface "interface=$ifName" forwarding=disabled | Out-Null
        & netsh.exe interface ipv4 set address "name=$ifName" source=static "address=$PrimaryIP" "mask=$mask" gateway=none | Out-Null
        foreach ($alias in $AliasIPs) {
            & netsh.exe interface ipv4 add address "name=$ifName" "address=$alias" mask=255.255.255.255 | Out-Null
        }
    }
}

function Test-LabHasIP {
    param([string]$IPAddress)
    if (Get-Command Get-NetIPAddress -ErrorAction SilentlyContinue) {
        return $null -ne (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -eq $IPAddress })
    }
    $cfgs = Get-WmiObject Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -ErrorAction SilentlyContinue
    foreach ($c in $cfgs) {
        if ($c.IPAddress -contains $IPAddress) { return $true }
    }
    return $false
}

function Get-LabHotspotAdapter {
    param([string]$LabAddress = '192.168.137.1')
    if (Get-Command Get-NetAdapter -ErrorAction SilentlyContinue) {
        $hs = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
            $_.InterfaceDescription -like '*Hosted Network*' -or
            $_.InterfaceDescription -like '*Wi-Fi Direct*' -or
            $_.InterfaceDescription -like '*Virtual WiFi*' -or
            $_.Name -like 'Local Area Connection*' -or
            $_.Name -eq 'Wi-Fi 2'
        } | Select-Object -First 1
        if (-not $hs) {
            $ipEntry = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -eq $LabAddress } | Select-Object -First 1
            if ($ipEntry) {
                $hs = Get-NetAdapter -InterfaceIndex $ipEntry.InterfaceIndex -ErrorAction SilentlyContinue
            }
        }
        return $hs
    }

    # Windows 7 WMI fallback
    $w = Get-WmiObject Win32_NetworkAdapter -ErrorAction SilentlyContinue | Where-Object {
        $_.NetConnectionID -and (
            $_.Name -match 'Hosted Network|Wi-Fi Direct|Virtual WiFi' -or
            $_.NetConnectionID -like 'Local Area Connection\*' -or
            $_.NetConnectionID -eq 'Wi-Fi 2'
        )
    } | Select-Object -First 1
    if (-not $w) {
        $cfg = Get-WmiObject Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -ErrorAction SilentlyContinue | Where-Object {
            $_.IPAddress -contains $LabAddress
        } | Select-Object -First 1
        if ($cfg) {
            $w = Get-WmiObject Win32_NetworkAdapter -Filter "InterfaceIndex=$($cfg.InterfaceIndex)" -ErrorAction SilentlyContinue | Select-Object -First 1
        }
    }
    if ($w) {
        return New-Object PSObject -Property @{
            Name                 = [string]$w.NetConnectionID
            InterfaceDescription = [string]$w.Name
            ifIndex              = [int]$w.InterfaceIndex
        }
    }
    return $null
}

function Add-LabHotspotIPs {
    param(
        $Adapter,
        [string]$LabAddress = '192.168.137.1',
        [int]$PrefixLength = 24,
        [string[]]$AliasIPs = @()
    )
    Disable-LabAdapterIPv6 -Adapter $Adapter
    if (Get-Command Get-NetIPAddress -ErrorAction SilentlyContinue) {
        $currentIPs = @((Get-NetIPAddress -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).IPAddress)
        if ($currentIPs -notcontains $LabAddress) {
            New-NetIPAddress -InterfaceIndex $Adapter.ifIndex -IPAddress $LabAddress -PrefixLength $PrefixLength -ErrorAction SilentlyContinue | Out-Null
        }
        foreach ($alias in $AliasIPs) {
            if ($currentIPs -notcontains $alias) {
                New-NetIPAddress -InterfaceIndex $Adapter.ifIndex -IPAddress $alias -PrefixLength 32 -ErrorAction SilentlyContinue | Out-Null
            }
        }
    } else {
        $cfg = Get-WmiObject Win32_NetworkAdapterConfiguration -Filter "InterfaceIndex=$($Adapter.ifIndex)" -ErrorAction SilentlyContinue | Select-Object -First 1
        $currentIPs = if ($cfg -and $cfg.IPAddress) { @($cfg.IPAddress) } else { @() }
        $ifName = $Adapter.Name
        if ($currentIPs -notcontains $LabAddress) {
            $mask = Convert-PrefixToMask -PrefixLength $PrefixLength
            & netsh.exe interface ipv4 add address "name=$ifName" "address=$LabAddress" "mask=$mask" | Out-Null
        }
        foreach ($alias in $AliasIPs) {
            if ($currentIPs -notcontains $alias) {
                & netsh.exe interface ipv4 add address "name=$ifName" "address=$alias" mask=255.255.255.255 | Out-Null
            }
        }
    }
}

function Remove-LabFirewallRules {
    param([string[]]$Prefixes)
    if (Get-Command Get-NetFirewallRule -ErrorAction SilentlyContinue) {
        foreach ($p in $Prefixes) {
            Get-NetFirewallRule -DisplayName "$p*" -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
        }
        Get-NetFirewallRule -DisplayName 'Block 443 Noise' -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
    } else {
        $suffixes = @('Allow-UDP', 'Allow-TCP', 'Block-Port443', 'Allow-ICMP', 'Isolate-Subnet', 'Block-IPv6-Out', 'Block-IPv6-DHCP', 'Block-IPv6-RA', 'Block-IPv6-RS', 'Block-IPv6-InPorts')
        foreach ($p in $Prefixes) {
            foreach ($s in $suffixes) {
                & netsh.exe advfirewall firewall delete rule "name=$p-$s" | Out-Null
            }
        }
        & netsh.exe advfirewall firewall delete rule "name=Block 443 Noise" | Out-Null
    }
}

function Set-LabFirewallRules {
    param(
        [string]$Prefix,
        [switch]$AllowIcmp,
        [switch]$IsolateSubnet
    )
    Remove-LabFirewallRules -Prefixes @($Prefix)

    $ipv6NonLoopback = @('2000::/3', 'fc00::/7', 'fe80::/10', 'ff00::/8')

    if (Get-Command New-NetFirewallRule -ErrorAction SilentlyContinue) {
        New-NetFirewallRule -DisplayName "$Prefix-Allow-UDP" -Group $Prefix -Direction Inbound -Action Allow -Protocol UDP -LocalPort 53,67,123 -LocalAddress Any -RemoteAddress Any -Profile Any | Out-Null
        New-NetFirewallRule -DisplayName "$Prefix-Allow-TCP" -Group $Prefix -Direction Inbound -Action Allow -Protocol TCP -LocalPort 53,80,7443,7547,8080,8443,9443 -LocalAddress Any -RemoteAddress Any -Profile Any | Out-Null
        New-NetFirewallRule -DisplayName "$Prefix-Block-Port443" -Group $Prefix -Direction Inbound -Action Block -Protocol TCP -LocalPort 443 -LocalAddress Any -RemoteAddress Any -Profile Any | Out-Null
        New-NetFirewallRule -DisplayName "$Prefix-Block-IPv6-Out" -Group $Prefix -Direction Outbound -Action Block -Protocol Any -RemoteAddress $ipv6NonLoopback -Profile Any -ErrorAction SilentlyContinue | Out-Null
        New-NetFirewallRule -DisplayName "$Prefix-Block-IPv6-DHCP" -Group $Prefix -Direction Inbound -Action Block -Protocol UDP -LocalPort 546,547 -Profile Any -ErrorAction SilentlyContinue | Out-Null
        New-NetFirewallRule -DisplayName "$Prefix-Block-IPv6-RA" -Group $Prefix -Direction Inbound -Action Block -Protocol ICMPv6 -IcmpType 134 -Profile Any -ErrorAction SilentlyContinue | Out-Null
        New-NetFirewallRule -DisplayName "$Prefix-Block-IPv6-RS" -Group $Prefix -Direction Inbound -Action Block -Protocol ICMPv6 -IcmpType 133 -Profile Any -ErrorAction SilentlyContinue | Out-Null
        New-NetFirewallRule -DisplayName "$Prefix-Block-IPv6-InPorts" -Group $Prefix -Direction Inbound -Action Block -Protocol TCP -LocalPort 80,443,7443,7547,8080,8443,9443 -RemoteAddress $ipv6NonLoopback -Profile Any -ErrorAction SilentlyContinue | Out-Null
        if ($AllowIcmp) {
            New-NetFirewallRule -DisplayName "$Prefix-Allow-ICMP" -Group $Prefix -Direction Inbound -Action Allow -Protocol ICMPv4 -LocalAddress Any -RemoteAddress Any -Profile Any | Out-Null
        }
        if ($IsolateSubnet) {
            New-NetFirewallRule -DisplayName "$Prefix-Isolate-Subnet" -Group $Prefix -Direction Outbound -Action Block -Protocol Any -LocalAddress '192.168.50.0/24','49.44.112.10','142.250.190.46' -RemoteAddress '0.0.0.0-192.168.49.255','192.168.51.0-255.255.255.255' -Profile Any | Out-Null
        }
    } else {
        # Windows 7 / netsh advfirewall fallback
        $v6List = $ipv6NonLoopback -join ','
        & netsh.exe advfirewall firewall add rule "name=$Prefix-Allow-UDP" dir=in action=allow protocol=UDP localport=53,67,123 profile=any | Out-Null
        & netsh.exe advfirewall firewall add rule "name=$Prefix-Allow-TCP" dir=in action=allow protocol=TCP localport=53,80,7443,7547,8080,8443,9443 profile=any | Out-Null
        & netsh.exe advfirewall firewall add rule "name=$Prefix-Block-Port443" dir=in action=block protocol=TCP localport=443 profile=any | Out-Null
        & netsh.exe advfirewall firewall add rule "name=$Prefix-Block-IPv6-Out" dir=out action=block "remoteip=$v6List" profile=any | Out-Null
        & netsh.exe advfirewall firewall add rule "name=$Prefix-Block-IPv6-DHCP" dir=in action=block protocol=UDP localport=546,547 profile=any | Out-Null
        & netsh.exe advfirewall firewall add rule "name=$Prefix-Block-IPv6-RA" dir=in action=block protocol=icmpv6:134,any profile=any | Out-Null
        & netsh.exe advfirewall firewall add rule "name=$Prefix-Block-IPv6-RS" dir=in action=block protocol=icmpv6:133,any profile=any | Out-Null
        & netsh.exe advfirewall firewall add rule "name=$Prefix-Block-IPv6-InPorts" dir=in action=block protocol=TCP localport=80,443,7443,7547,8080,8443,9443 "remoteip=$v6List" profile=any | Out-Null
        if ($AllowIcmp) {
            & netsh.exe advfirewall firewall add rule "name=$Prefix-Allow-ICMP" dir=in action=allow protocol=icmpv4 profile=any | Out-Null
        }
        if ($IsolateSubnet) {
            & netsh.exe advfirewall firewall add rule "name=$Prefix-Isolate-Subnet" dir=out action=block localip=192.168.50.0/24,49.44.112.10,142.250.190.46 remoteip=0.0.0.0-192.168.49.255,192.168.51.0-255.255.255.255 profile=any | Out-Null
        }
    }
}
