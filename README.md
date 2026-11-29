# Sistem Inspeksi Proyek Konstruksi — Basis Data III

> **Nama:** Muhammad Rafi Lazuardi &nbsp;|&nbsp; **NIM:** 230411100060 &nbsp;|&nbsp; **Kelas:** Basis Data — A
> **Dosen Pengampu:** Meidya Koeshardianto, S.Si., M.T.
> **Program Studi Teknik Informatika — Fakultas Teknik — Universitas Trunojoyo Madura — 2026**

Aplikasi web (PHP/PWA) untuk mencatat hasil inspeksi pelaksanaan proyek konstruksi, dijalankan di **tiga node** yang masing-masing memiliki SQL Server sendiri dan saling bertukar perubahan secara otomatis melalui **Merge Replication bawaan SQL Server**.

---

## Daftar Isi

1. [Pendahuluan](#bab-i--pendahuluan)
2. [Metodologi](#bab-ii--metodologi)
3. [Implementasi](#bab-iii--implementasi)
4. [Langkah Pemasangan](#langkah-pemasangan)

---

## BAB I — Pendahuluan

### Latar Belakang

Sistem Inspeksi Proyek Konstruksi adalah aplikasi web yang digunakan untuk mencatat dan mengelola hasil inspeksi pelaksanaan proyek konstruksi. Sistem ini dijalankan di tiga lokasi berbeda, yaitu kantor pusat sebagai pengendali data dan dua kantor lapangan (POS) sebagai pelaksana inspeksi di lokasi proyek. Setiap lokasi harus dapat mencatat data inspeksi secara mandiri, termasuk pada saat koneksi jaringan ke kantor pusat sedang terputus.

Pada awalnya sistem dirancang dengan satu basis data terpusat, sehingga seluruh lokasi harus terhubung setiap kali ingin menyimpan atau membaca data. Kondisi ini menjadi kendala karena jaringan di lokasi proyek tidak selalu tersedia. Sebagai solusi, sistem menggunakan basis data terdistribusi, yaitu setiap node menjalankan SQL Server sendiri dan saling bertukar perubahan secara otomatis melalui fitur **Merge Replication** bawaan SQL Server. Dengan demikian setiap node tetap dapat beroperasi saat offline dan seluruh perubahan data tersinkronisasi kembali ketika jaringan tersambung, tanpa melibatkan kode aplikasi dalam proses pemindahan data.

### Permasalahan

1. **Ketersediaan layanan saat jaringan putus** — cabang harus tetap dapat mencatat inspeksi ketika koneksi ke kantor pusat tidak tersedia.
2. **Konsolidasi data dari banyak node** — perubahan yang dikerjakan di beberapa lokasi harus terkumpul di pusat tanpa kehilangan maupun duplikasi data.
3. **Penyelesaian konflik** — ketika dua node mengubah data yang sama secara bersamaan diperlukan mekanisme penyelesaian konflik yang baku dan tercatat.
4. **Uniknya primary key** — data yang lahir di node berbeda saat offline harus tetap memiliki primary key unik ketika seluruh data disatukan.
5. **Kewenangan pemindahan data** — transfer antar node menjadi tanggung jawab basis data (replikasi), bukan aplikasi, agar prosesnya konsisten dan dapat dipantau.
6. **Inisialisasi dan pemantauan** — subscriber baru harus dapat diinisialisasi secara otomatis dan status sinkronisasi harus selalu terpantau.

---

## BAB II — Metodologi

### 2.1 ERD (Entity Relationship Diagram)

![ERD](docs/img/laporan-2.png)

### 2.2 PDM (Physical Data Model)

![PDM](docs/img/laporan-3.png)

### 2.3 Tipe Publikasi

Publikasi dibuat dengan `sp_addmergepublication` (tipe **Merge**) — terverifikasi dari metadata (`sysmergepublications`), kategori job merge agent (`REPL-Merge`), dan tabel agent (`MSmerge_agents`). **Snapshot** hanya terjadi saat inisialisasi subscriber. Tipe **Transactional** tidak dipakai pada tugas ini karena memerlukan koneksi yang selalu tersedia dari subscriber ke publisher, sedangkan node POS harus tetap dapat bekerja offline.

---

## BAB III — Implementasi

### 3.1 Topologi & Lingkungan Sistem

Sistem diimplementasikan dengan tiga node SQL Server: satu komputer **host** sebagai kantor pusat (**Publisher** sekaligus **Distributor**) dan dua mesin virtual sebagai cabang (**Subscriber**). Masing-masing node menjalankan database `InspeksiCentral` dan aplikasi web inspeksi (Laragon/PHP). Koneksi antar node memakai jaringan VirtualBox Host-Only subnet `192.168.56.0/24`:

| Node | Server SQL | Alamat IP | Peran |
|---|---|---|---|
| Host (kantor pusat) | `DESKTOP-REB8J16` | `192.168.56.1` | Publisher + Distributor |
| POS 1 | `VM-POS1` | `192.168.56.101` | Subscriber |
| POS 2 | `VM-POS2` | `192.168.56.102` | Subscriber |

TCP port `1433` dengan SQL Authentication; NIC NAT pada VM dipakai khusus akses internet.

### 3.2 Instalasi Fitur Replikasi

Pada kedua VM, fitur replikasi SQL Server dipasang ulang melalui `setup.exe /FEATURES=REPLICATION` (Summary.txt pos2 berstatus Passed). Di host, file `instapi150.dll` yang hilang disalin ke folder `Binn` — ini memperbaiki kegagalan inisialisasi `xprepl.dll Reason 2`. Server SQL di masing-masing VM diganti nama logis menjadi `VM-POS1` dan `VM-POS2` dengan `sp_dropserver`/`sp_addserver`, sehingga identitas subscriber konsisten dengan nama, bukan alamat IP.

### 3.3 Distributor & Folder Snapshot

Pada host dikonfigurasi Distributor dengan database sistem `distribution`. Folder snapshot `D:\ReplData` menyimpan file inisialisasi tiap artikel (`.sch`, `.bcp`, `.prc`), yang dipakai sekali saat subscriber pertama kali disinkronkan. File `.prc` berisi stored procedure internal `MSmerge_ins_sp_*`, `MSmerge_upd_sp_*`, `MSmerge_del_sp_*` yang dibuat SQL Server otomatis di subscriber.

### 3.4 Publikasi Merge & Artikel

Publikasi dibuat dengan `sp_addmergepublication` bertipe **Merge** (kompatibilitas level 150, retention 336 jam). **Tiga belas tabel** didaftarkan sebagai artikel: `project`, `supervisor`, `zona`, `inspection_report`, `inspection_detail`, `item_pekerjaan`, `checklist_item`, `safety_checklist`, `photo`, `pile_location`, `device`, `conflict_log`, `sync_applied_ops`. Tiap artikel menerima kolom `rowguid` untuk identitas baris global; kolom IDENTITY diberi perlakuan `NOT FOR REPLICATION` dan dialokasikan blok angka berbeda per node (pusat `1001–11001`, POS1 `81001–91001`, POS2 `101001–111001`).

### 3.5 Subscription Push & Penjadwalan

Kedua subscriber didaftarkan menggunakan **nama server** (`VM-POS1`, `VM-POS2`) — bukan alamat IP — melalui `sp_addmergesubscription` dengan `@subscriber_type = 'local'`. Pendaftaran memakai IP sempat menyebabkan galat 14050 karena identitas subscriber tidak cocok dengan `publishingservername()` pada fungsi `fn_MSmerge_islocalsubid`. Agent berjalan di publisher (**push**), dengan dua job SQL Agent:

- `DESKTOP-REB8J16-InspeksiCentral-Inspeksi-VM-POS1-4`
- `DESKTOP-REB8J16-InspeksiCentral-Inspeksi-VM-POS2-5`

dijadwalkan **tiap 1 menit** (`frequency_subday=4, interval=1`). Client alias registry `DBMSSOCN,192.168.56.10x,1433` memetakan nama subscriber ke alamat IP.

### 3.6 Uji Sinkronisasi, Konflik & Offline

Sinkron dua arah. Baris yang dibuat di POS1 (`TEST-REPL-DARI-POS1`) muncul di pusat dan POS2 dalam ≤1 menit; baris dari pusat (`TEST-DARI-PUSAT-KE-POS2`) muncul di kedua cabang. Bukti mekanisme berasal dari `distribution.dbo.MSmerge_history`: entri *Uploaded/Downloaded … change(s)* — dihasilkan database, bukan aplikasi.

### 3.7 Peran Aplikasi & Penonaktifan Sinkron Lama

Aplikasi PHP/PWA hanya melakukan INSERT/UPDATE lokal di node masing-masing. Scheduled Task Windows `Inspeksi-Node-Sync` di kedua VM dinonaktifkan dan trigger lama `trg_node_*` di-disable, sehingga seluruh perpindahan data ditangani sepenuhnya oleh Merge Agent. File `node_config.php` sengaja tidak disalin antar node karena berisi identitas berbeda (`node-central`, `node-pos1`, `node-pos2`).

---

## Langkah Pemasangan

### Prasyarat

| Komponen | Keterangan |
|---|---|
| Windows 10/11 | OS host & VM |
| SQL Server 2019 | fitur **Database Engine Services** + **Replication** |
| Laragon (atau XAMPP/WAMP) | Apache + PHP 8.x dengan ekstensi `sqlsrv`/`pdo_sqlsrv` |
| VirtualBox | untuk 2 VM cabang (opsional bila pakai 1 mesin saja) |
| SSMS / sqlcmd | untuk menjalankan skrip SQL |

### Langkah 1 — Pasang Database

**Opsi A: Restore backup (disarankan — data & replikasi sudah lengkap)**

```sql
RESTORE DATABASE InspeksiCentral
FROM DISK = 'C:\path\ke\230411100060_database.bak'
WITH REPLACE, RECOVERY;
```

Jalankan di SQL Server **tiap node** (host dan kedua VM).

**Opsi B: Bangun dari nol (skrip SQL)**

Jalankan berurutan di database `InspeksiCentral` pada tiap node:

```text
sql/sqlserver/01_schema.sql     -- CREATE TABLE semua tabel + FK
sql/sqlserver/02_seed.sql       -- data awal (master, item, checklist)
sql/sqlserver/03_procedures.sql -- stored procedure aplikasi (CREATE OR ALTER)
```

> ⚠️ **`04_node_sync.sql` (jalur sinkronisasi lama) TIDAK dijalankan** — sinkronisasi sepenuhnya ditangani Merge Replication. `01_schema.sql` juga **tidak** dijalankan ulang di node yang sudah punya tabel hasil replikasi (isinya DROP/CREATE).

Pastikan akun login SQL yang dipakai aplikasi (mis. `sa`) aktif dengan autentikasi SQL, dan TCP/IP port 1433 aktif di SQL Server Configuration Manager.

### Langkah 2 — Pasang Aplikasi

1. **Salin folder project** ke web root Laragon:

   ```text
   <laragon>\www\inspeksi\          (api/, web/, sql/, docs/)
   ```

2. **Konfigurasi koneksi database** — `api/config.php`:

   ```php
   define('DB_SERVER',   'localhost');   // SQL di mesin yang sama
   define('DB_DATABASE', 'InspeksiCentral');
   define('DB_USER',     'sa');
   define('DB_PASSWORD', 'Sa2019!');     // ganti sesuai instalasi
   ```

3. **Konfigurasi identitas node** — `api/node_config.php` (berbeda tiap node, jangan tertukar, **jangan disalin** antar mesin):

   | Node | `NODE_ROLE` | `NODE_ID` |
   |---|---|---|
   | Pusat (host) | `'CENTRAL'` | `'node-central'` |
   | POS 1 | `'POS'` | `'node-pos1'` |
   | POS 2 | `'POS'` | `'node-pos2'` |

4. **Buka aplikasi**: `http://localhost/inspeksi/web` — dashboard PWA siap dipakai (mode offline-first).

### Langkah 3 — Pasang Replikasi (topologi 3 node)

Jalankan di **host (publisher)**:

1. Aktifkan **SQL Server Agent** (harus running di ketiga node).
2. Buat Distributor + database `distribution` + folder snapshot (mis. `D:\ReplData`) — lewat SSMS *Distribute*, atau:
   ```sql
   EXEC sp_adddistributor @distributor = N'DESKTOP-REB8J16';
   ```
3. Buat publikasi **Merge** dengan 13 artikel (lihat bagian 3.4):
   ```sql
   USE InspeksiCentral;
   EXEC sp_addmergepublication
        @publication = N'Inspeksi',
        @publication_type = N'merge',
        @subscriber_type = N'local';
   -- lalu sp_addmergearticle untuk tiap tabel (13 artikel)
   ```
4. Daftarkan kedua subscriber **dengan nama server**, tipe **push**, jadwal **tiap 1 menit** (lihat bagian 3.5). Pastikan alias client `DBMSSOCN,192.168.56.10x,1433` terdaftar di registry tiap mesin.
5. Ambil **snapshot** pertama (right-click publication → *Create Snapshot*), lalu biarkan Merge Agent berjalan otomatis.

### Langkah 4 — Verifikasi

```sql
-- 1. Data identik di ketiga node? (jalankan di tiap node)
SELECT node    = @@SERVERNAME,
       laporan = (SELECT COUNT(*) FROM InspeksiCentral.dbo.inspection_report),
       proyek  = (SELECT COUNT(*) FROM InspeksiCentral.dbo.project);

-- 2. Riwayat transfer antar node (jalankan di host, db distribution)
USE distribution;
SELECT TOP 10
  waktu     = CONVERT(varchar(19), h.time, 120),
  subscriber = a.subscriber_name,
  catatan    = LEFT(h.comments, 70)
FROM MSmerge_history h
JOIN MSmerge_agents a ON a.id = h.agent_id
ORDER BY h.time DESC;
```

**Cara pakai aplikasi:** input inspeksi di node mana pun → klik **Sinkronkan** di node asal (push ke SQL lokal) → tunggu ≤1 menit (Merge Agent) → klik **Sinkronkan** di node lain → data tampil. Saat jaringan putus, data tetap tersimpan lokal dan terkirim otomatis saat tersambung.

---

## Struktur Repository

```text
├── api/                  # Endpoint PHP (push, pull, master, upload, dll.)
├── web/                  # PWA (index.html, css/, js/, manifest, service worker)
├── sql/sqlserver/        # Skrip skema, seed, dan stored procedure
├── deploy/               # Skrip instalasi node & catatan 2 VM
├── docs/img/             # Gambar ERD, PDM, dan screenshot laporan
└── README.md
```

---

*Laporan akhir lengkap (PDF) disertakan terpisah sesuai format pengumpulan.*
