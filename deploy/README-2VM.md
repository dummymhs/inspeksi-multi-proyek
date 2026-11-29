# Deploy 2 VM — host pusat + 2 VM pos

Panduan dari nol sampai demo. Topologi yang dipakai:

- **PC asli (host)** = KANTOR PUSAT. Laragon + SQL Server `InspeksiCentral`
  sudah jalan di sini (`http://localhost/inspeksi/`).
- **VM 1 + VM 2** = SITE POS PROYEK. Masing-masing replika lokal
  (SQL Server + API + PWA) yang menyinkron ke pusat.

> Semua perintah PowerShell di dalam VM dijalankan **as Administrator**.

---

## 0. Arsitektur

```
                 +--------------------------------------+
                 |  HOST - KANTOR PUSAT                 |
                 |  Windows 11 + Laragon                |
                 |  DB  : InspeksiCentral               |
                 |  API : http://192.168.56.1/inspeksi/api |
                 +-----------------+--------------------+
                       ^           ^
     push+pull HTTP    |           |    push+pull HTTP
     (agent tiap 2 m)  |           |    (agent tiap 2 m)
             +---------+----+  +---+----------+
             | VM 1 - POS 1 |  | VM 2 - POS 2 |
             | 192.168.56.101 | | 192.168.56.102 |
             | VM-POS1      |  | VM-POS2      |
             | DB+API+PWA   |  | DB+API+PWA   |
             +------+-------+  +------+-------+
                    ^                 ^
          Tablet pengawas site 1     Tablet pengawas site 2
          (tanpa internet)           (tanpa internet)

     MANAJER di host: http://localhost/inspeksi/web/
```

| Node | IP host-only | Nama komputer | Peran |
|---|---|---|---|
| Host | `192.168.56.1` | - | PUSAT (DB pusat + API pusat) |
| VM 1 | `192.168.56.101` | `VM-POS1` | SITE 1 (pos) |
| VM 2 | `192.168.56.102` | `VM-POS2` | SITE 2 (pos) |

Alur data:

1. Tablet/browser pengawas di site mengisi data → push ke API **site**-nya
   sendiri (VM POS). Tetap jalan tanpa internet.
2. VM POS mengantrekan perubahan di `node_outbox`, lalu `sync_agent.php`
   mengirimkannya ke API pusat (`http://192.168.56.1/inspeksi/api`) saat pusat
   terjangkau, dan menarik delta (perubahan) dari pusat ke database lokalnya.

Jadi ada **dua lapis offline**: klien (IndexedDB) dan site (outbox node).

> Nama database sengaja dibuat sama (`InspeksiCentral`) di tiap node agar
> skrip `01`–`03` bisa dipakai apa adanya. Yang membedakan node hanya
> `api/node_config.php` dan IP-nya.

> Istilah yang tepat untuk sistem ini: **synchronize antar-node secara
> aplikasi** (outbox + delta pull), **bukan** Publisher/Subscriber
> bawaan SQL Server. Pusat ≈ "publisher" (sumber master + kolektor), site pos
> ≈ "subscriber" — tetap bisa menulis data lokal.

---

## 1. Persiapan host (PC asli)

Host sudah siap (Laragon + SQL Server + aplikasi). Yang perlu ditambah:

### 1.1 Buka firewall untuk API pusat

```powershell
New-NetFirewallRule -DisplayName "Inspeksi API dari VM" `
  -Direction Inbound -Protocol TCP -LocalPort 80 `
  -RemoteAddress 192.168.56.0/24 -Action Allow
```

**Jangan** buka `1433` di host. VM pos cukup berkomunikasi via HTTP.

### 1.2 Pastikan IP host-only

```powershell
Get-NetIPAddress -AddressFamily IPv4 |
  Where-Object { $_.IPAddress -like "192.168.56.*" }
```

Harus ada `192.168.56.1`. Kalau tidak ada, di VirtualBox buka
**Tools → Network Manager → Host-only Networks** dan buat/cek adapter.

### 1.3 Uji HTTP dari VM

Setelah 1 VM pos hidup dan Laragon jalan, di VM:

```powershell
Invoke-RestMethod http://192.168.56.1/inspeksi/api/pull.php?since=0 |
  Select-Object ok
```

`ok : True` = API pusat terjangkau dari VM.

### 1.4 `node_config.php` di host

```php
define('NODE_ROLE', 'CENTRAL');
define('NODE_ID',   'node-central');
```

Sudah seperti ini (default). Jangan diubah pada VM pusat.

---

## 2. Buat 2 VM POS (ulangi untuk VM1 lalu VM2)

VirtualBox → **New**:

| Setting | Nilai |
|---|---|
| Name | `inspeksi-pos1` / `inspeksi-pos2` |
| Type / Version | Microsoft Windows / Windows 2022 (64-bit) |
| RAM | 4096 MB |
| CPU | 2 |
| Disk | 40 GB VDI dynamic |

**Settings → Network** per VM:

- **Adapter 1**: Enable, Attached to **NAT** (internet untuk install)
- **Adapter 2**: Enable, **Host-only Adapter** → `VirtualBox Host-Only Ethernet Adapter`

Install Windows Server 2022 **Desktop Experience** — **bukan Server Core**.

Di daftar edisi saat install, pilih yang ada tulisan
`(Desktop Experience)`, bukan pilihan paling atas. Kalau salah pilih(Core),
installer GUI (SQL Server, SSMS, Laragon) tidak bisa jalan; GUI tidak bisa
ditambahkan tanpa reinstall.

Setelah masuk desktop:

1. **Devices → Insert Guest Additions CD Image** → jalankan
   `VBoxWindowsAdditions-amd64.exe` → reboot.
2. **Devices → Shared Clipboard → Bidirectional** dan
   **Devices → Drag and Drop → Bidirectional**.
3. **Devices → Shared Folders** → tambahkan folder di host yang berisi
   installer (SQL Server, SSMS, Laragon, ODBC, PHP drivers).

### 2.1 Rename + matikan SConfig

```powershell
Rename-Computer -NewName "VM-POS1"   # VM2: "VM-POS2"
Set-SConfig -AutoLaunch $false
Restart-Computer
```

### 2.2 IP statis & firewall per VM

```powershell
Get-NetAdapter
Get-NetIPConfiguration |
  Format-List InterfaceAlias,IPv4Address,IPv4DefaultGateway
```

Adapter **Host-Only** = yang IP-nya `169.254.x.x` dan **tanpa** gateway
(biasanya `Ethernet 2`).

**VM 1:**

```powershell
netsh interface ip set address name="Ethernet 2" static 192.168.56.101 255.255.255.0
Set-NetIPInterface -InterfaceAlias "Ethernet 2" -InterfaceMetric 20
```

**VM 2:**

```powershell
netsh interface ip set address name="Ethernet 2" static 192.168.56.102 255.255.255.0
Set-NetIPInterface -InterfaceAlias "Ethernet 2" -InterfaceMetric 20
```

Lalu (kedua VM):

```powershell
Enable-NetFirewallRule -DisplayGroup "File and Printer Sharing"
New-NetFirewallRule -DisplayName "SQL 1433" -Direction Inbound -Protocol TCP -LocalPort 1433 -Action Allow
New-NetFirewallRule -DisplayName "HTTP 80"  -Direction Inbound -Protocol TCP -LocalPort 80  -Action Allow

Set-TimeZone -Id "SE Asia Standard Time"
w32tm /resync

ipconfig /all
```

Hasil benar: satu adapter DHCP `10.0.2.15` (internet), satu adapter statis
`.101`/`.102` tanpa gateway.

### 2.3 Tes jaringan

Dari VM ke host (ping ke host sering diblokir firewall host; **yang penting
port HTTP**, bukan ping):

```powershell
Invoke-RestMethod http://192.168.56.1/inspeksi/api/node_status.php |
  ConvertTo-Json
```

harus menampilkan `"role":"CENTRAL"`.

Antar VM (opsional, hanya untuk cek host-only): `ping 192.168.56.102` dari VM1.

### 2.4 Snapshot

VirtualBox → VM → **Machine → Take Snapshot** → nama `bersih-pos1`
(dst. `bersih-pos2`).

---

## 3. Install SQL Server + SSMS (di kedua VM)

> Versi yang dipakai: **SQL Server 2019 Developer** — sama dengan host pusat
> (`@@VERSION` host: `15.0.2000.5, Developer Edition`). Installer:
> `SQL2019-SSEI-Dev.exe` (bootstrapper) dari folder shared `installers`.
> Jangan pakai Server 2022 biar versi tiap node seragam.

1. Copy installer SQL Server dari host via Shared Folder (`\\vboxsvr\installers`).
   Kalau belum ada ISO, jalankan `SQL2019-SSEI-Dev.exe` → pilih
   **Download Media → ISO** (butuh internet NAT), atau pakai ISO yang sudah ada.
2. Mount ISO → jalankan `setup.exe` → **Custom** → centang
   **Database Engine Services** saja.
3. **Default instance** `MSSQLSERVER`.
4. Authentication = **Mixed Mode**; password `sa` = `Sa2019!` (samakan di 2 VM);
   tambahkan user Windows kamu sebagai SQL Server administrator.
5. Install **SSMS** — versi terbaru berupa **stub installer `vs_SSMS.exe`**
   (Visual Studio Installer), butuh internet NAT saat install: jalankan
   `vs_SSMS.exe` → di Visual Studio Installer pilih **Install**. Sambungan
   internet VM (Adapter 1 / NAT) harus aktif saat langkah ini.

Aktifkan TCP/IP:

- SQL Server Configuration Manager → SQL Server Network Configuration →
  Protocols for MSSQLSERVER → **TCP/IP = Enabled**
- Properties → tab IP Addresses → **IPAll** → TCP Port `1433`
  (TCP Dynamic Ports dikosongkan)
- Restart service **SQL Server (MSSQLSERVER)**

Tes di VM:

```powershell
sqlcmd -S localhost -U sa -P "Sa2019!" -C -Q "SELECT @@VERSION"
```

---

## 4. Install Laragon + ekstensi `sqlsrv` (di kedua VM)

1. Install **Laragon** (MySQL boleh terpasang tapi tidak dipakai).
2. Jalankan **Start All**. Document root otomatis `C:\laragon\www`.
3. Install **Microsoft ODBC Driver 18 for SQL Server**.
4. Install **Visual C++ Redistributable 2015–2022 x64** (biasanya sudah).
5. Copy **Microsoft Drivers for PHP for SQL Server** — versi & build DLL harus
   **Pas** dengan PHP Laragon, ceknya `php.exe -i | findstr "Thread"`:
   kalau `Thread Safety = enabled` → pakai **TS** (mis. `php_sqlsrv_81_ts_x64.dll`),
   kalau `disabled` → **NTS** (mis. `php_sqlsrv_83_nts_x64.dll`).
   Catatan lapangan: Laragon di VM-POS1 = PHP 8.1 + **TS**:
   `php_sqlsrv_81_ts_x64.dll` + `php_pdo_sqlsrv_81_ts_x64.dll`.
6. Copy DLL ke `C:\laragon\bin\php\<versi>\ext\`.
7. Edit `php.ini` Laragon: tambahkan `extension=sqlsrv`.
8. Restart Laragon.
9. Verifikasi:

```powershell
C:\laragon\bin\php\<versi>\php.exe -m | findstr sqlsrv
```

Harus muncul `sqlsrv`.

---

## 5. Copy aplikasi ke VM

Folder sumber di host:

```
D:\Kuliah\Semester 7\Basdat\Sistem_Inspeksi_Konstruksi_Web
```

(`D:\laragon\www\inspeksi` adalah **junction** ke folder itu — file-nya sama.)

Copy via Shared Folder atau zip → extract ke `C:\laragon\www\inspeksi`.

Pastikan `api\uploads` bisa ditulis (biasanya sudah).

---

## 6. Setup database (di kedua VM)

SSMS → connect `localhost` (`sa`):

```sql
CREATE DATABASE InspeksiCentral;
```

Jalankan berurutan:

| Urutan | File | Keterangan |
|---|---|---|
| 1 | `sql/sqlserver/01_schema.sql` | DDL |
| 2 | `sql/sqlserver/02_seed.sql` | data master |
| 3 | `sql/sqlserver/03_procedures.sql` | stored procedure sync/konflik |
| 4 | `sql/sqlserver/04_node_sync.sql` | **wajib di VM POS** (outbox + trigger) |

Cek:

```sql
USE InspeksiCentral;
SELECT name FROM sys.triggers;         -- harus ada 5 trigger trg_node_*
SELECT name FROM sys.tables ORDER BY name;
```

---

## 7. Konfigurasi node

### `api/config.php` (kedua VM)

```php
define('DB_SERVER',   'localhost');
define('DB_DATABASE', 'InspeksiCentral');
define('DB_USER',     'sa');
define('DB_PASSWORD', 'Sa2019!');
```

### `api/node_config.php`

**VM 1 (pos1):**

```php
define('NODE_ROLE', 'POS');
define('NODE_ID',   'node-pos1');
define('CENTRAL_API', 'http://192.168.56.1/inspeksi/api');
```

**VM 2 (pos2):**

```php
define('NODE_ROLE', 'POS');
define('NODE_ID',   'node-pos2');
define('CENTRAL_API', 'http://192.168.56.1/inspeksi/api');
```

### Uji API tiap VM

```powershell
Invoke-RestMethod "http://localhost/inspeksi/api/pull.php?since=0" |
  Select-Object ok
Invoke-RestMethod "http://localhost/inspeksi/api/node_status.php" |
  ConvertTo-Json
```

`node_status.php` harus menampilkan `"role":"POS"` dan `node_id` sesuai VM.

---

## 8. Aktifkan sync agent (di kedua VM POS)

Uji manual dulu:

```powershell
C:\laragon\bin\php\<versi>\php.exe C:\laragon\www\inspeksi\api\sync_agent.php
```

Log sukses:

```
[YYYY-MM-DD hh:mm:ss] OK push(sent=2 conflict=0 error=0 skip=0) pull(applied=5 pending=0) 0.3s
```

Log file: `api\logs\node_sync.log`.

Atau pakai skrip otomatis (menulis `node_config.php`, membuat firewall rule,
membuat Scheduled Task, lalu menjalankan agent sekali):

```powershell
powershell -ExecutionPolicy Bypass `
  -File C:\laragon\www\inspeksi\deploy\install-node.ps1 `
  -Role POS `
  -NodeId node-pos1 `
  -CentralApi "http://192.168.56.1/inspeksi/api"
```

(Skrip otomatis membuat Scheduled Task `Inspeksi-Node-Sync` tiap 2 menit.)

Cek:

```powershell
Get-ScheduledTask Inspeksi-Node-Sync
Get-Content C:\laragon\www\inspeksi\api\logs\node_sync.log -Tail 10
```

> Agent pakai lock file, jadi dua jadwal tumpang tindih tidak merusak data.

---

## 9. Akses PWA

Service Worker hanya aktif di secure context (`https://` atau `http://localhost`).

- **Pusat** (host): `http://localhost/inspeksi/web/` — sudah secure context.
- **POS**: buat **Port Forwarding** lewat NAT adapter agar host bisa akses
  `localhost` yang diteruskan ke VM.

  VM 1: NAT → Advanced → Port Forwarding
  | Name | Host port | Guest port |
  |---|---|---|
  | http-pos1 | 8080 | 80 |

  VM 2:
  | Name | Host port | Guest port |
  |---|---|---|
  | http-pos2 | 8081 | 80 |

- Lalu dari browser host:
  - Site 1: `http://localhost:8080/inspeksi/web/`
  - Site 2: `http://localhost:8081/inspeksi/web/`
  - Pusat : `http://localhost/inspeksi/web/`

> Untuk tablet fisik di jaringan yang sama, Service Worker **tidak akan
> aktif** karena origin bukan localhost/HTTPS. Untuk demo cukup pakai
> localhost port forwarding. Catat keterbatasan ini di laporan — ini
> menunjukkan pemahaman Service Worker.

---

## 10. Skenario demo

### Demo A — offline tablet (per site)

1. Buka `http://localhost:8080/inspeksi/web/` (site 1), pilih **Budi**.
2. DevTools (F12) → **Network → Offline**.
3. Isi laporan (tiang, hasil, catatan, foto), simpan.
4. DevTools → **Online**. PWA push ke API site tersebut.
5. Halaman **Pengaturan** → "Sinkronisasi Node (POS → Pusat)" menunjukkan
   outbox. Setelah agent jalan, outbox kosong dan `last_sync_at` terisi.
6. Di pusat (`http://localhost/inspeksi/web/`) laporan muncul.

### Demo B — site tanpa internet

1. VirtualBox VM 1 → **Devices → Network** → matikan centang
   **Cable Connected** di **Adapter 1 (NAT)**. Site dianggap kehilangan
   internet. Host-Only tetap hidup agar browser host bisa akses PWA site ini.
2. Isi beberapa laporan. Cek di VM:

```sql
USE InspeksiCentral;
SELECT status, COUNT(*) FROM node_outbox GROUP BY status;
```

Outbox menumpuk; belum ada di pusat.

3. Aktifkan lagi **Cable Connected**.
4. Tunggu ≤ 2 menit (atau jalankan agent manual).
5. Outbox jadi `SENT`, data muncul di pusat.

### Demo C — konflik antar site (poin nilai terpenting)

Buat laporan dengan **lokasi_tiang sama** di dua site berbeda:

1. Site 1 (`localhost:8080`): pilih **Budi**, tiang `T-07`, hasil `SESUAI`,
   catatan "kondisi normal" → simpan → agent sync → pusat punya versi Budi.
2. Site 2 (`localhost:8081`): pilih **Sari**, tiang `T-07` (sama), hasil
   `PERLU_PERBAIKAN`, catatan "beton retak, perlu perbaikan" → simpan
   → agent sync.
3. Saat site 2 push, **base_version-nya basi** dibanding pusat →
   pusat menandai `MANUAL_REVIEW` (asal `modified_by` beda antar versi).
4. Buka pusat → halaman **Konflik** → ada konflik Budi vs Sari.
5. Coba **Pakai versi Klien** atau **Pertahankan Server**.
6. Tunggu agent di site 1/2 → resolusi ter-propagate ke kedua site,
   `conflict_log` tercatat di pusat.

### Demo D — idempotensi & tombstone

- Kirim dua kali operasi yang sama → `DUPLICATE`, tidak ada baris ganda.
- Hapus laporan di site → `is_deleted = 1` di pusat (tombstone, bukan hilang fisik).

---

## 11. Troubleshooting

| Gejala | Penyebab & solusi |
|---|---|
| `Pusat tidak terjangkau (http://192.168.56.1/...)` di agent | firewall host memblokir port 80 (lihat 1.1), Laragon tidak jalan, atau IP salah |
| `Invoke-RestMethod` dari VM → 404 | URL harus `http://192.168.56.1/inspeksi/api/...`; default vhost Laragon serve `C:\laragon\www` |
| ping VM ↔ host gagal | normal; host sering blok ICMP. Gunakan `Test-NetConnection 192.168.56.1 -Port 80` |
| Konflik otomatis `CLIENT_WINS` | `modified_by` dua versi sama (kebijakan LWW). Untuk demo `MANUAL_REVIEW` pakai dua pengawas berbeda |
| Agent tidak jalan otomatis | path `php.exe` salah, task belum terdaftar, atau `sync_agent.php` error. Lihat `node_sync.log` |
| `sqlsrv` tidak terdeteksi | DLL tidak pas versi PHP (harus NTS x64), `extension=sqlsrv` belum ada, Laragon belum restart |
| `Login failed for user 'sa'` | Mixed Mode belum aktif atau password salah (cek via SSMS → Properties → Security) |
| Respons API 500 | lihat log Apache/PHP atau `api/logs`; jalankan `php.exe -l` file itu untuk cek sintaks |
| Install SQL Server gagal / nunggu lama | cukup centang Database Engine Services saja; install SSMS terpisah |
| Konflik antar site tidak muncul di pusat | pastikan `modified_by` beda pengawas dan semua site sudah sync sebelum diresolusi |

---

## 12. Reset untuk demo ulang

Hapus isi node outbox/token di tiap VM pos:

```sql
USE InspeksiCentral;
DELETE FROM node_outbox;
DELETE FROM node_state WHERE k IN ('last_pull_token','last_error');
```

Ulangi pull penuh:

```sql
UPDATE node_state SET v='0' WHERE k='last_pull_token';
```

Reset DB penuh (menghapus semua, hati-hati):

```sql
USE master;
ALTER DATABASE InspeksiCentral SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
DROP DATABASE InspeksiCentral;
```

Lalu re-run `01` → `02` → `03` → `04`.

Tablet: PWA → Pengaturan → **Hapus Data Lokal**.

---

## 13. Checklist akhir per VM POS

- [ ] Rename komputer `VM-POS1` / `VM-POS2`
- [ ] Adapter NAT + Host-Only, IP `.101` / `.102` tanpa gateway
- [ ] Firewall `1433` + `80` + File and Printer Sharing
- [ ] Timezone `SE Asia Standard Time`
- [ ] Snapshot `bersih-pos1` / `bersih-pos2` dibuat
- [ ] SQL Server jalan, TCP/IP `1433` aktif, Mixed Mode, `Sa2019!`
- [ ] `sqlsrv` aktif di `php -m`
- [ ] `InspeksiCentral` + skrip `01`–`04` (04 **wajib** di pos)
- [ ] `config.php` benar (`localhost`), `node_config.php` role `POS`
- [ ] `pull.php?since=0` dan `node_status.php` mengembalikan JSON POS
- [ ] `sync_agent.php` manual sukses
- [ ] Scheduled Task `Inspeksi-Node-Sync` aktif
- [ ] Dari VM, `Invoke-RestMethod http://192.168.56.1/inspeksi/api/node_status.php` = role `CENTRAL`
- [ ] PWA bisa dibuka via `localhost:8080` / `8081`
- [ ] Demo A–D dijalankan + screenshot: dashboard, outbox, konflik, log agent
