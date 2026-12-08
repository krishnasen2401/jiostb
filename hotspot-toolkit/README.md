# Hotspot + Proxy + Packet Capture Toolkit

A general-purpose Windows Wi-Fi Mobile Hotspot & Ethernet ICS sharing toolkit with live HTTP/HTTPS proxy logging and Windows `PktMon` packet capture.

## Launchers
- **`START_WIFI_HOTSPOT.bat`** *(Run as Admin)* — Shares PC internet over Windows Mobile Hotspot (`192.168.137.1`), starts the live HTTP/HTTPS proxy on `:8888`, and captures DNS (`53`), HTTP (`80`), HTTPS (`443`), and `:8443` packets.
- **`START_ETHERNET_HOTSPOT.bat`** *(Run as Admin)* — Shares PC Wi-Fi internet over the `Ethernet` port via Windows ICS (`192.168.137.1`), starts the proxy on `:8888`, and captures packets.
- **`START_PROXY_ONLY.bat`** *(No Admin needed)* — Starts only `proxy_server.py` on `0.0.0.0:8888` when you already have a working router/network.
- **`STOP_AND_CLEANUP.bat`** *(Run as Admin)* — Stops Hotspot/ICS, proxy, and `PktMon`, restores `Ethernet` to DHCP, clears old firewall blocks, and writes the parsed packet report.

## Output Files
- **`logs/proxy_traffic.log`** — Live HTTP requests, incoming response status/headers, and HTTPS `CONNECT host:port` tunnels (when client uses proxy `192.168.137.1:8888`).
- **`logs/download_urls.txt`** — Highlighted downloads (`.zip`, `.img`, `.bin`, `.apk`, `>= 1 MB`, `application/octet-stream`, redirects).
- **`logs/packet_report.txt`** — Parsed DNS queries/answers, plain-HTTP requests & responses, and TLS SNIs from `captures/capture.pcapng` (press **`S`** inside the controller window anytime to export a snapshot mid-session, or **`Enter`** / **`Q`** to stop cleanly).
- **`logs/live_status.txt`** — Connected `192.168.137.x` clients and `pktmon` counters updated every 3 seconds.
