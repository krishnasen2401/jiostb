# Jio STB `25.1.9` (`InuBbpVTZj.zip`) OTA Capture & `TR069.apk` TLS/Unlock Analysis

Detailed technical documentation of the captured **`JMSC200A` (`19.1.10 → 25.1.9`)** OTA provisioning sequence ([`hotspot-toolkit/captures/capture.pcapng`](hotspot-toolkit/captures/capture.pcapng)) and full reverse-engineering findings from the downloaded package **`InuBbpVTZj.zip`** (`SA002_19`).

---

## 1. How This OTA Request Differs from Standard / Older Jio STB OTAs

### Quick Comparison: Legacy Jio STB OTAs vs `19.1.10 → 25.1.9`

| Stage / Aspect | Legacy / Older Jio STB OTAs (`11.x`, `S002*` / `D002*` / early `21.x–23.x`) | Captured `JMSC200A` (`19.1.10 → 25.1.9`, `InuBbpVTZj.zip`) |
| :--- | :--- | :--- |
| **TR-069 TLS / Cert Validation** | Native `libtr069client.so` (uses `/etc/security/cacerts/` `eMudhra` `470af086.0`; `11.4.5+` locks `CURLOPT_CAPATH = NULL`) or older `2009–2036` `RILROOTCA` | Kotlin `TR069.apk` (`HttpClient`) sets `trustAllCerts` + `NullHostNameVerifier`, **ClientHello has zero SNI (`ALPN=http/1.1`)**, then `pinningPublicKey()` checks **`2024–2039` `assets/rootca.crt`** |
| **OTA Download Client** | Native C++ / recovery / `update_engine` range requests directly against payload | Kotlin `TR069.apk` (`TRDownloadManager`) pulls full `.zip` in Java (`Dalvik/2.1.0`) over **plain HTTP port 80** |
| **FOTA URL Namespace** | Franklin (`S002C_*`, `D002D_*`), early MSTB (`SA002_109`, `SA002_111`, `BA002_*`) | `http://fota.slv.kai.jiophone.net/BHTS/DIN1003/SA002_19/InuBbpVTZj.zip` (lower `DIN1003` / `SA002_19` bucket) |
| **OTA Payload Format** | Block `.new.dat.br` (`11.x`) or early OEM-split `SA002`/`BA002` `payload.bin` | Unified **`SDMC/JMSC200A/ohm` `CrAU v2` A/B `payload.bin`** (stored uncompressed inside ZIP; `13` partitions), even on Neolync (`RNOS...`) units |
| **Multi-boot / Retry Behavior** | Single fetch or `Range:` resume on interrupted chunk | Re-DHCP lease (`192.168.137.152`) re-issued full `GET` without `Range:` (`200 OK`, `811,455,257` bytes) |

### A. Wire-Level Request Flow (`capture.pcapng` & `packet_report.txt`)
1. **TLS Handshake to ACS Without SNI (`49.40.134.113:8443`):**
   - After resolving `acs.oss.jio.com` (`F1019`), `192.168.137.74` initiates TR-069 (`F1021`/`F1024`) with a **TLS `ClientHello` (`256` bytes) containing `ALPN=http/1.1` and zero SNI extension (`ext 0x0` absent)**, negotiating TLS 1.2 (`ServerHello 0303`).
   - Subsequent TR-069 SOAP/RPC exchanges (`F1051`–`F1148`, padded `ClientHello 517` bytes, still **no SNI**) end at `F1271` (`TLS_rec len=1368`), where the ACS issues the `Download` RPC.
   - `stb.dinj.jfdca.net` (`49.40.21.194`) was resolved via DNS (`F983`), but **zero TCP/UDP packets** were sent to it during the session.
2. **Java / Dalvik HTTP Pull Instead of Native `update_engine` / `libcurl`:**
   - At `F1379`–`F1386`, the box resolves `fota.slv.kai.jiophone.net` (`104.96.177.202`) and starts a **plain HTTP (port 80)** download:
     ```http
     GET /BHTS/DIN1003/SA002_19/InuBbpVTZj.zip HTTP/1.1
     User-Agent: Dalvik/2.1.0 (Linux; U; Android 11; JMSC200A Build/19.1.10)
     Host: fota.slv.kai.jiophone.net
     Connection: Keep-Alive
     Accept-Encoding: gzip
     ```
   - Akamai replies `HTTP/1.1 200 OK` (`Server: AkamaiNetStorage`, `Content-Length: 811455257`, `ETag: "57b99ea63479e20202537b9e2e467826:1791274017.942489"`).
   - **Key behavioral difference:** Older native C++ / recovery / A/B `update_engine` fetches use native clients or chunked HTTP range requests directly against `payload.bin`. Here, the Kotlin `TR069.apk` (`TRDownloadManager` / `FileTransferManager`) downloads the full `.zip` via Java `HttpURLConnection` (`Dalvik/2.1.0`) over cleartext HTTP port 80 before passing the payload to `update_engine`.
3. **Different URL Namespace (`SA002_19` / `DIN1003` vs `S002*` / `BA002_*`):**
   - Legacy Franklin boxes (`JHSC200` / `JHSD200`) pull from `S002C_*` / `D002D_*` (block `.new.dat.br` builds), and earlier MSTB A/B builds pulled from `SA002_109` / `SA002_111` / `BA002_*`.
   - AirFiber / `JMSC200A` units pull from `BHTS/DIN1003/SA002_19/InuBbpVTZj.zip` — notice `SA002_19` maps `DIN1003` rather than higher legacy `DIN537`/`DIN1002` indices.
4. **Unified `SDMC/JMSC200A/ohm` Image Served Across OEMs:**
   - Even on `JMSC200A` units with Neolync (`RNOS...`) hardware serials, the provisioned OTA identifies as `SDMC/JMSC200A/ohm:11/25.1.9/8:user/release-keys` (`ro.product.device=MSTB`, `ro.product.name=4KOTTSTB`), whereas earlier generations split SDMC (`SA002_*`) and Bluebank (`BA002_*`) OTA images.
5. **Re-request / Multi-boot Behavior Observed in Capture:**
   - After DHCP re-lease as `192.168.137.152`, the STB immediately re-requested the exact same `GET /BHTS/DIN1003/SA002_19/InuBbpVTZj.zip` (`F40139`, `F151971`) without a `Range:` header, alongside `GET http://api.jio.com/ftth/v2/users/me?app-name=RJIL_JioSTB` (`UA=okhttp/4.5.0`, `platform.name="Jio JMSC200A"`, receiving `403 Forbidden`), `jiotv.data.cdn.jio.com`, `siglyapi.jio.com`, `api-bs.jio.com`, and `api.stores.jio.com`.

---

## 2. Inside `InuBbpVTZj.zip` (`25.1.9`) — Build, Certs & Unlock Impact

### Archive Integrity & Identity
- **File:** `InuBbpVTZj.zip`
- **Size:** `811,455,257 bytes` (~773.9 MB)
- **SHA-256:** `c6db957c3c190308d616d287c78081889e40b5aa3d795b3c559122740a87df72`
- **Contents:** `payload.bin` (`811,450,774 bytes`, stored uncompressed, `CrAU v2`, `13` A/B partitions), `payload_properties.txt` (`METADATA_SIZE=56309`), `care_map.pb`, `META-INF/com/android/metadata`, and `META-INF/com/android/otacert` (matches `system/etc/security/otacerts.zip` -> `releasekey.x509.pem`, SHA-256 `41f86f7c4fa6b8ae136639907d8967a444912f47c55184e4fdb5f645089fe5bd`).
- **Build Date vs Security Patch:**
  - `ro.build.display.id=JioSTB-JMSC200A-25.1.9`
  - `ro.build.date=Fri Sep 18 07:08:27 IST 2026` (`ro.build.host=spot-instance`)
  - `ro.build.version.security_patch=2024-02-05`
  - `ro.build.version.base_os=JioOS-2.0`
  - `post-build=SDMC/JMSC200A/ohm:11/25.1.9/8:user/release-keys`

### `TR069.apk` (`25.1.9`) TLS Validation & MITM Findings
Inspected from extracted `/system/priv-app/TR069/TR069.apk` (`classes2.dex` -> `Lcom/jio/stb/networkutility/network/HttpClient;`):

1. **No System CA Validation (`eMudhra` / `acscerts` unused):**
   - `system/etc/security/cacerts/470af086.0` (`eMudhra`) and `/system/etc/security/acscerts/` are **absent** from `system.img` (while `c7e2a638.0`, `c907e29b.0`, and `c90bc37d.0` exist).
   - Unlike legacy `11.x` native `libtr069client.so` (which relies on system `/etc/security/cacerts`), `25.1.9`'s Kotlin `HttpClient` does not use the system CA store for ACS sessions.
2. **Two Different `RILROOTCA` Keys Inside `TR069.apk` Assets:**
   - `assets/acs_oss_jio_com.cer` (`CN=RILROOTCA`, `2009-10-14` to `2036-10-18`): PubKey SHA-256 `dfcd7ced71d1e7f96de2e1890f913e2c3f29755f6da757f034004b8c5e758dd5` *(used on TVs, JioBook, and `JTB810`)*
   - `assets/rootca.crt` (`CN=RILROOTCA`, `2024-08-06` to `2039-08-06`): PubKey SHA-256 `0a1714c123dd0fcb329ef6c47b920808f6a16242f3ff2743e31f00bffb4c6807` *(file SHA-256 `b810f7535a7d1505e1d8f0e74dbd06947a1458bea72f5b77308103f059677b5c`; selected when `Utility.isStb() == true` and `MODEL != JTB810`)*
   - Note: The repo's existing [`acs_chain.pem`](acs_chain.pem) and [`rilrootca.pem`](rilrootca.pem) currently embed only the **2009–2036** `RILROOTCA` (`dfcd7ced...`), **not** the new **2024–2039** `assets/rootca.crt` (`0a1714c1...`).
3. **`trustAllCerts` + `NullHostNameVerifier` + `pinningPublicKey()`:**
   - In `HttpClient.initCertificate(context)`, for STBs (`Utility.isStb()`), `mSslContext` is initialized with `this.trustAllCerts` (`HttpClient$trustAllCerts$1.checkServerTrusted` is a no-op `return-void`) and `NullHostNameVerifier.verify()` returns `true` unconditionally.
   - Then `httpsPost()` calls `pinningPublicKey(HttpsURLConnection, context)`, which iterates `HttpsURLConnection.getServerCertificates()` and succeeds if **any** certificate in the server-presented chain matches `assets/rootca.crt`'s public key and passes `!DeviceUtil.isValidityDateExpired(cert.getNotAfter())`.
   - **Implication:** Because `trustAllCerts` skips cryptographic signature validation between leaf and CA certs during the TLS handshake, serving a custom leaf certificate (whose private key the local ACS server holds) **plus the 2024–2039 `assets/rootca.crt` appended as a chain certificate** satisfies `pinningPublicKey()` without needing either `eMudhra` or the `RILROOTCA` private key — staged for isolated live testing in [`experiments/unlock-25-1-9-test/`](experiments/unlock-25-1-9-test/).

### Password / Secret Key Generation (`SecretKeyGeneration`)
- `SecretKeyGeneration.generatePasswordForNvidia` maps CPE secrets by `android.os.Build.MODEL`:
  - **`MODEL_JMSC200A` (`"JMSC200A"`):** Still uses `"ShahWieduu4cooja"` (unchanged).
  - Additional model keys observed in `TR069_25_1_9.apk`: `JTB810` (`ADav98YlVnBVPTBt` / `D3bhAs8CJciRv1ea`), `JMS200C` (`NarVLayUDWqHcQ6T` for `SEIRobotics`, `PTOvrMImSYjCLT2A` for `SDMC`), and `JSTQ820` (`K8f3Lm9Q2Zx7R5tP`).
- `SetParamData.parseInt` still honors TR-069 `SetParameterValues` on `Device.JioSTB.USB.USBDebugging` and `Device.JioSTB.USB.DebugValidityDate` to set `adb_enabled`.
