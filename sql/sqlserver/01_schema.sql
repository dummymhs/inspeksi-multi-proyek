-- ============================================================
-- 01_schema.sql
-- Skema database PUSAT - SQL Server 2019 (Developer)
-- Database: InspeksiCentral
--
-- Cara jalan (SSMS / sqlcmd):
--   CREATE DATABASE InspeksiCentral;
--   GO
--   USE InspeksiCentral;
--   GO
--   -- jalankan skrip ini
--
-- Modernisasi dibanding versi SQL Server 2000:
--   VARCHAR  -> NVARCHAR
--   TEXT     -> NVARCHAR(MAX)
--   DATETIME -> DATETIME2
--   TIMESTAMP-> ROWVERSION  (nama non-deprecated)
--   Memakai DEFAULT NEWID(), TRY/CATCH di stored procedure.
-- ============================================================

USE InspeksiCentral;
GO

-- ------------------------------------------------------------
-- BERSIHKAN TABEL LAMA (urutan anak -> induk, agar aman diulang)
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.inspection_detail','U') IS NOT NULL DROP TABLE dbo.inspection_detail;
IF OBJECT_ID('dbo.photo','U')             IS NOT NULL DROP TABLE dbo.photo;
IF OBJECT_ID('dbo.safety_checklist','U')  IS NOT NULL DROP TABLE dbo.safety_checklist;
IF OBJECT_ID('dbo.pile_location','U')     IS NOT NULL DROP TABLE dbo.pile_location;
IF OBJECT_ID('dbo.conflict_log','U')      IS NOT NULL DROP TABLE dbo.conflict_log;
IF OBJECT_ID('dbo.sync_applied_ops','U')  IS NOT NULL DROP TABLE dbo.sync_applied_ops;
IF OBJECT_ID('dbo.device','U')            IS NOT NULL DROP TABLE dbo.device;
IF OBJECT_ID('dbo.zona','U')              IS NOT NULL DROP TABLE dbo.zona;
IF OBJECT_ID('dbo.item_pekerjaan','U')    IS NOT NULL DROP TABLE dbo.item_pekerjaan;
IF OBJECT_ID('dbo.checklist_item','U')    IS NOT NULL DROP TABLE dbo.checklist_item;
IF OBJECT_ID('dbo.inspection_report','U') IS NOT NULL DROP TABLE dbo.inspection_report;
IF OBJECT_ID('dbo.supervisor','U')        IS NOT NULL DROP TABLE dbo.supervisor;
IF OBJECT_ID('dbo.project','U')           IS NOT NULL DROP TABLE dbo.project;
GO

-- ------------------------------------------------------------
-- DATA MASTER / REFERENSI
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.project','U') IS NOT NULL DROP TABLE dbo.project;
GO
CREATE TABLE dbo.project (
  project_id    UNIQUEIDENTIFIER NOT NULL CONSTRAINT df_project_id DEFAULT NEWID(),
  nama_project  NVARCHAR(150)    NOT NULL,
  lokasi        NVARCHAR(200)    NULL,
  status        NVARCHAR(15)     NULL CONSTRAINT df_project_status DEFAULT 'AKTIF',
  row_version   INT              NOT NULL CONSTRAINT df_project_rv DEFAULT 1,
  modified_at   DATETIME2(0)     NOT NULL CONSTRAINT df_project_mod DEFAULT SYSDATETIME(),
  is_deleted    BIT              NOT NULL CONSTRAINT df_project_del DEFAULT 0,
  db_timestamp  ROWVERSION       NOT NULL,
  CONSTRAINT pk_project PRIMARY KEY (project_id)
);
GO

IF OBJECT_ID('dbo.supervisor','U') IS NOT NULL DROP TABLE dbo.supervisor;
GO
CREATE TABLE dbo.supervisor (
  supervisor_id UNIQUEIDENTIFIER NOT NULL CONSTRAINT df_sup_id DEFAULT NEWID(),
  nama          NVARCHAR(100)    NOT NULL,
  no_hp         NVARCHAR(30)     NULL,
  project_id    UNIQUEIDENTIFIER NULL,
  row_version   INT              NOT NULL CONSTRAINT df_sup_rv DEFAULT 1,
  modified_at   DATETIME2(0)     NOT NULL CONSTRAINT df_sup_mod DEFAULT SYSDATETIME(),
  is_deleted    BIT              NOT NULL CONSTRAINT df_sup_del DEFAULT 0,
  db_timestamp  ROWVERSION       NOT NULL,
  CONSTRAINT pk_supervisor PRIMARY KEY (supervisor_id),
  CONSTRAINT fk_sup_project FOREIGN KEY (project_id) REFERENCES dbo.project(project_id)
);
GO

-- ------------------------------------------------------------
-- LAPORAN INSPEKSI
--   row_version : Optimistic Concurrency Control (dari klien)
--   modified_at : dasar kebijakan Last-Write-Wins
--   modified_by : pengawas terakhir mengubah (audit + konteks konflik)
--   is_deleted  : tombstone
--   db_timestamp: watermark delta pull (server -> klien)
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.inspection_report','U') IS NOT NULL DROP TABLE dbo.inspection_report;
GO
CREATE TABLE dbo.inspection_report (
  report_id      UNIQUEIDENTIFIER NOT NULL CONSTRAINT df_rep_id DEFAULT NEWID(),
  project_id     UNIQUEIDENTIFIER NOT NULL,
  supervisor_id  UNIQUEIDENTIFIER NOT NULL,
  jenis_inspeksi NVARCHAR(30)     NULL,   -- PONDASI | STRUKTUR | K3
  lokasi_tiang   NVARCHAR(50)     NULL,   -- ex: T-07
  catatan        NVARCHAR(MAX)    NULL,
  hasil          NVARCHAR(20)     NULL,   -- OK | PERLU_PERBAIKAN | KRITIS
  inspected_at   DATETIME2(0)     NOT NULL,
  status         NVARCHAR(10)     NULL CONSTRAINT df_rep_status DEFAULT 'DRAFT',
  row_version    INT              NOT NULL CONSTRAINT df_rep_rv DEFAULT 1,
  modified_at    DATETIME2(0)     NOT NULL CONSTRAINT df_rep_mod DEFAULT SYSDATETIME(),
  modified_by    UNIQUEIDENTIFIER NULL,
  is_deleted     BIT              NOT NULL CONSTRAINT df_rep_del DEFAULT 0,
  db_timestamp   ROWVERSION       NOT NULL,
  CONSTRAINT pk_inspection_report PRIMARY KEY (report_id),
  CONSTRAINT fk_rep_project FOREIGN KEY (project_id) REFERENCES dbo.project(project_id),
  CONSTRAINT fk_rep_supervisor FOREIGN KEY (supervisor_id) REFERENCES dbo.supervisor(supervisor_id)
);
GO
CREATE INDEX ix_report_project ON dbo.inspection_report (project_id);
CREATE INDEX ix_report_supervisor ON dbo.inspection_report (supervisor_id);
CREATE INDEX ix_report_tiang ON dbo.inspection_report (lokasi_tiang);
CREATE INDEX ix_report_state ON dbo.inspection_report (is_deleted);
GO

-- ------------------------------------------------------------
-- FOTO (metadata; file fisik di folder api/uploads)
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.photo','U') IS NOT NULL DROP TABLE dbo.photo;
GO
CREATE TABLE dbo.photo (
  photo_id     UNIQUEIDENTIFIER NOT NULL CONSTRAINT df_pho_id DEFAULT NEWID(),
  report_id    UNIQUEIDENTIFIER NOT NULL,
  remote_url   NVARCHAR(300)    NULL,
  keterangan   NVARCHAR(300)    NULL,
  taken_at     DATETIME2(0)     NULL,
  is_deleted   BIT              NOT NULL CONSTRAINT df_pho_del DEFAULT 0,
  db_timestamp ROWVERSION       NOT NULL,
  CONSTRAINT pk_photo PRIMARY KEY (photo_id),
  CONSTRAINT fk_pho_report FOREIGN KEY (report_id) REFERENCES dbo.inspection_report(report_id)
);
GO
CREATE INDEX ix_photo_report ON dbo.photo (report_id);
GO

-- ------------------------------------------------------------
-- CHECKLIST KESELAMATAN (K3)
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.safety_checklist','U') IS NOT NULL DROP TABLE dbo.safety_checklist;
GO
CREATE TABLE dbo.safety_checklist (
  checklist_id UNIQUEIDENTIFIER NOT NULL CONSTRAINT df_chk_id DEFAULT NEWID(),
  report_id    UNIQUEIDENTIFIER NOT NULL,
  item_kode    NVARCHAR(20)     NULL,   -- K3-01, K3-02, ...
  jawaban      NVARCHAR(10)     NULL,   -- YA | TIDAK | NA
  catatan      NVARCHAR(500)    NULL,
  is_deleted   BIT              NOT NULL CONSTRAINT df_chk_del DEFAULT 0,
  db_timestamp ROWVERSION       NOT NULL,
  CONSTRAINT pk_safety_checklist PRIMARY KEY (checklist_id),
  CONSTRAINT fk_chk_report FOREIGN KEY (report_id) REFERENCES dbo.inspection_report(report_id)
);
GO
CREATE INDEX ix_checklist_report ON dbo.safety_checklist (report_id);
GO

-- ------------------------------------------------------------
-- LOKASI TIANG PANCANG
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.pile_location','U') IS NOT NULL DROP TABLE dbo.pile_location;
GO
CREATE TABLE dbo.pile_location (
  pile_id      UNIQUEIDENTIFIER NOT NULL CONSTRAINT df_pile_id DEFAULT NEWID(),
  report_id    UNIQUEIDENTIFIER NULL,
  project_id   UNIQUEIDENTIFIER NULL,
  kode_tiang   NVARCHAR(50)     NULL,
  koordinat    NVARCHAR(50)     NULL,
  elevasi      FLOAT            NULL,
  kondisi      NVARCHAR(20)     NULL,   -- BAIK | RETAK | ROBOH
  is_deleted   BIT              NOT NULL CONSTRAINT df_pile_del DEFAULT 0,
  db_timestamp ROWVERSION       NOT NULL,
  CONSTRAINT pk_pile_location PRIMARY KEY (pile_id)
);
GO
CREATE INDEX ix_pile_report ON dbo.pile_location (report_id);
CREATE INDEX ix_pile_tiang ON dbo.pile_location (kode_tiang);
GO

-- ------------------------------------------------------------
-- ZONA / SEGMEN PROYEK  (master)
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.zona','U') IS NOT NULL DROP TABLE dbo.zona;
GO
CREATE TABLE dbo.zona (
  zona_id      UNIQUEIDENTIFIER NOT NULL CONSTRAINT df_zona_id DEFAULT NEWID(),
  project_id   UNIQUEIDENTIFIER NOT NULL,
  kode         NVARCHAR(20)     NOT NULL,   -- ex: Z-01
  nama         NVARCHAR(100)    NULL,
  deskripsi    NVARCHAR(300)    NULL,
  row_version  INT              NOT NULL CONSTRAINT df_zona_rv DEFAULT 1,
  modified_at  DATETIME2(0)     NOT NULL CONSTRAINT df_zona_mod DEFAULT SYSDATETIME(),
  is_deleted   BIT              NOT NULL CONSTRAINT df_zona_del DEFAULT 0,
  db_timestamp ROWVERSION       NOT NULL,
  CONSTRAINT pk_zona PRIMARY KEY (zona_id),
  CONSTRAINT fk_zona_project FOREIGN KEY (project_id) REFERENCES dbo.project(project_id)
);
GO
CREATE INDEX ix_zona_project ON dbo.zona (project_id);
GO

-- ------------------------------------------------------------
-- ITEM PEKERJAAN  (master)
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.item_pekerjaan','U') IS NOT NULL DROP TABLE dbo.item_pekerjaan;
GO
CREATE TABLE dbo.item_pekerjaan (
  item_id      UNIQUEIDENTIFIER NOT NULL CONSTRAINT df_item_id DEFAULT NEWID(),
  kode         NVARCHAR(20)     NOT NULL,   -- ex: IP-03
  nama         NVARCHAR(120)    NOT NULL,
  kategori     NVARCHAR(40)     NULL,       -- PERSIAPAN | PONDASI | STRUKTUR | FINISHING | K3
  satuan       NVARCHAR(20)     NULL,       -- m3, kg, m2, titik, ls
  row_version  INT              NOT NULL CONSTRAINT df_item_rv DEFAULT 1,
  modified_at  DATETIME2(0)     NOT NULL CONSTRAINT df_item_mod DEFAULT SYSDATETIME(),
  is_deleted   BIT              NOT NULL CONSTRAINT df_item_del DEFAULT 0,
  db_timestamp ROWVERSION       NOT NULL,
  CONSTRAINT pk_item_pekerjaan PRIMARY KEY (item_id)
);
GO
CREATE INDEX ix_item_kategori ON dbo.item_pekerjaan (kategori);
GO

-- ------------------------------------------------------------
-- TEMPLATE CHECKLIST  (master K3 & MUTU)
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.checklist_item','U') IS NOT NULL DROP TABLE dbo.checklist_item;
GO
CREATE TABLE dbo.checklist_item (
  checklist_item_id UNIQUEIDENTIFIER NOT NULL CONSTRAINT df_cli_id DEFAULT NEWID(),
  kategori     NVARCHAR(20)     NULL,       -- K3 | MUTU
  kode         NVARCHAR(20)     NOT NULL,   -- K3-01, MUTU-01
  pertanyaan   NVARCHAR(300)    NOT NULL,
  urutan       INT              NULL CONSTRAINT df_cli_urutan DEFAULT 0,
  aktif        BIT              NOT NULL CONSTRAINT df_cli_aktif DEFAULT 1,
  row_version  INT              NOT NULL CONSTRAINT df_cli_rv DEFAULT 1,
  modified_at  DATETIME2(0)     NOT NULL CONSTRAINT df_cli_mod DEFAULT SYSDATETIME(),
  is_deleted   BIT              NOT NULL CONSTRAINT df_cli_del DEFAULT 0,
  db_timestamp ROWVERSION       NOT NULL,
  CONSTRAINT pk_checklist_item PRIMARY KEY (checklist_item_id)
);
GO
CREATE INDEX ix_cli_kategori ON dbo.checklist_item (kategori);
GO

-- ------------------------------------------------------------
-- DETAIL TEMUAN  (anak dari inspection_report)
--   banyak temuan per laporan; menunjuk item pekerjaan & zona
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.inspection_detail','U') IS NOT NULL DROP TABLE dbo.inspection_detail;
GO
CREATE TABLE dbo.inspection_detail (
  detail_id      UNIQUEIDENTIFIER NOT NULL CONSTRAINT df_det_id DEFAULT NEWID(),
  report_id      UNIQUEIDENTIFIER NOT NULL,
  item_id        UNIQUEIDENTIFIER NULL,
  zona_id        UNIQUEIDENTIFIER NULL,
  uraian         NVARCHAR(MAX)    NULL,
  volume         FLOAT            NULL,
  satuan         NVARCHAR(20)     NULL,
  tingkat        NVARCHAR(20)     NULL,   -- RINGAN | SEDANG | BERAT
  tindakan       NVARCHAR(MAX)    NULL,   -- tindakan perbaikan
  target_selesai DATETIME2(0)     NULL,
  status_tindak  NVARCHAR(20)     NULL CONSTRAINT df_det_st DEFAULT 'TERBUKA', -- TERBUKA | PROSES | SELESAI
  is_deleted     BIT              NOT NULL CONSTRAINT df_det_del DEFAULT 0,
  db_timestamp   ROWVERSION       NOT NULL,
  CONSTRAINT pk_inspection_detail PRIMARY KEY (detail_id),
  CONSTRAINT fk_det_report FOREIGN KEY (report_id) REFERENCES dbo.inspection_report(report_id),
  CONSTRAINT fk_det_item FOREIGN KEY (item_id) REFERENCES dbo.item_pekerjaan(item_id),
  CONSTRAINT fk_det_zona FOREIGN KEY (zona_id) REFERENCES dbo.zona(zona_id)
);
GO
CREATE INDEX ix_detail_report ON dbo.inspection_detail (report_id);
CREATE INDEX ix_detail_item ON dbo.inspection_detail (item_id);
CREATE INDEX ix_detail_zona ON dbo.inspection_detail (zona_id);
GO

-- ------------------------------------------------------------
-- PENDUKUNG SINKRONISASI
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.device','U') IS NOT NULL DROP TABLE dbo.device;
GO
CREATE TABLE dbo.device (
  device_id     NVARCHAR(50)     NOT NULL,
  nama_device   NVARCHAR(100)    NULL,
  supervisor_id UNIQUEIDENTIFIER NULL,
  last_sync_at  DATETIME2(0)     NULL,
  registered_at DATETIME2(0)     NOT NULL CONSTRAINT df_dev_reg DEFAULT SYSDATETIME(),
  CONSTRAINT pk_device PRIMARY KEY (device_id)
);
GO

-- Idempotency: operation_id yang sudah diproses
IF OBJECT_ID('dbo.sync_applied_ops','U') IS NOT NULL DROP TABLE dbo.sync_applied_ops;
GO
CREATE TABLE dbo.sync_applied_ops (
  operation_id UNIQUEIDENTIFIER NOT NULL,
  device_id    NVARCHAR(50)     NULL,
  entity       NVARCHAR(40)     NULL,
  result       NVARCHAR(20)     NULL,
  processed_at DATETIME2(0)     NOT NULL CONSTRAINT df_ops_at DEFAULT SYSDATETIME(),
  CONSTRAINT pk_sync_applied_ops PRIMARY KEY (operation_id)
);
GO

-- Penengah konflik
IF OBJECT_ID('dbo.conflict_log','U') IS NOT NULL DROP TABLE dbo.conflict_log;
GO
CREATE TABLE dbo.conflict_log (
  conflict_id    INT IDENTITY(1,1) NOT NULL,
  entity         NVARCHAR(40)      NULL,
  record_id      UNIQUEIDENTIFIER  NULL,
  device_id      NVARCHAR(50)      NULL,
  supervisor_id  UNIQUEIDENTIFIER  NULL,
  base_version   INT               NULL,
  server_version INT               NULL,
  client_payload NVARCHAR(MAX)     NULL,
  server_payload NVARCHAR(MAX)     NULL,
  resolution     NVARCHAR(20)      NULL,
  resolved       BIT               NOT NULL CONSTRAINT df_conf_res DEFAULT 0,
  resolved_by    NVARCHAR(100)     NULL,
  resolved_at    DATETIME2(0)      NULL,
  detected_at    DATETIME2(0)      NOT NULL CONSTRAINT df_conf_at DEFAULT SYSDATETIME(),
  CONSTRAINT pk_conflict_log PRIMARY KEY (conflict_id)
);
GO
CREATE INDEX ix_conflict_unresolved ON dbo.conflict_log (resolved);
GO

PRINT 'Skema InspeksiCentral (SQL Server 2019) siap. Lanjut 02_seed.sql';
GO
