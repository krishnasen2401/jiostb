# Isolated `25.1.9` (`2024 RILROOTCA`) ADB Unlock Test Folder

This folder is completely isolated from the main toolkit root so all test certs, logs, and PID files stay inside [`logs/`](logs/).

## What This Tests
In firmware **`25.1.9`** (`JMSC200A`), `TR069.apk` (`HttpClient`) sets `trustAllCerts` + `NullHostNameVerifier`, then enforces `pinningPublicKey()` against `assets/rootca.crt` (**`2024–2039` `CN=RILROOTCA`**, PubKey SHA-256 `0a1714c123dd0fcb329ef6c47b920808f6a16242f3ff2743e31f00bffb4c6807`).

[`acs_chain_2024_and_2009.pem`](acs_chain_2024_and_2009.pem) bundles:
1. Local leaf cert (`CN=acs.oss.jio.com`) + RSA private key
2. Legacy `2009–2036` `RILROOTCA` (`dfcd7ced...`)
3. New `2024–2039` `RILROOTCA` (`0a1714c1...`)

## How to Run
1. **Wi-Fi Hotspot (Recommended if Ethernet isn't detecting):**
   - Double-click **[`TEST_WIFI_HOTSPOT.bat`](TEST_WIFI_HOTSPOT.bat)** and choose **`[1] Live Mobile Hotspot Intercept`**.
   - This turns on Windows Mobile Hotspot **with real internet kept ON** (so the STB won't stall on `/generate_204`), binds `49.40.134.113/32` locally on the hotspot adapter, and starts the Mock ACS server.
   - Connect the Jio STB to the hotspot Wi-Fi, then **pull the 12V DC power plug for 5 seconds and plug it back in**.
2. **Direct Ethernet:**
   - Double-click **[`TEST_ETHERNET.bat`](TEST_ETHERNET.bat)** and cold power-cycle the STB.
3. **Cleanup:**
   - Press `Ctrl+C` in the terminal or run **[`STOP_AND_CLEANUP.bat`](STOP_AND_CLEANUP.bat)**.

Logs are saved only in [`logs/mock_acs.log`](logs/mock_acs.log) and [`logs/mock_acs_packets.log`](logs/mock_acs_packets.log).
