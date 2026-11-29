-- ============================================================
-- 04_node_sync.sql
-- Objek sinkronisasi NODE -> NODE (khusus VM POS / cabang)
--
-- JALANKAN HANYA DI NODE POS, SETELAH 01/02/03.
-- Node PUSAT tidak perlu outbox karena perubahan pusat
-- didistribusikan lewat delta pull (rowversion).
--
-- Isi:
--   node_outbox  : antrian operasi lokal (pola outbox)
--   node_state   : token pull & status agent
--   trigger      : 5 tabel transaksi -> node_outbox
--
-- Trigger TIDAK merekam perubahan yang ditulis oleh agent
-- sendiri (session context agent_apply = 1), sehingga tidak
-- terjadi echo / looping sinkronisasi.
-- ============================================================

USE InspeksiCentral;
GO

IF OBJECT_ID('dbo.inspection_report','U') IS NULL
BEGIN
  RAISERROR('Tabel belum ada. Jalankan 01_schema.sql lebih dulu.', 16, 1);
  RETURN;
END
GO

-- ------------------------------------------------------------
-- Antrian operasi keluar (outbox)
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.node_outbox','U') IS NULL
BEGIN
  CREATE TABLE dbo.node_outbox (
    op_seq       BIGINT IDENTITY(1,1) NOT NULL,
    op_id        UNIQUEIDENTIFIER NOT NULL CONSTRAINT df_outbox_opid DEFAULT NEWID(),
    entity       NVARCHAR(40)  NOT NULL,
    op_type      NVARCHAR(10)  NOT NULL,          -- INSERT | UPDATE | DELETE
    record_id    UNIQUEIDENTIFIER NOT NULL,
    base_version INT           NOT NULL CONSTRAINT df_outbox_base DEFAULT 0,
    payload      NVARCHAR(MAX) NULL,              -- JSON baris (untuk push.php)
    status       NVARCHAR(20)  NOT NULL CONSTRAINT df_outbox_status DEFAULT 'PENDING',
                                                   -- PENDING | SENT | CONFLICT | RESOLVED | ERROR
    server_version INT         NULL,              -- versi server saat konflik terdeteksi
    retry_count  INT           NOT NULL CONSTRAINT df_outbox_retry DEFAULT 0,
    last_error   NVARCHAR(400) NULL,
    created_at   DATETIME2(0)  NOT NULL CONSTRAINT df_outbox_created DEFAULT SYSDATETIME(),
    sent_at      DATETIME2(0)  NULL,
    CONSTRAINT pk_node_outbox PRIMARY KEY (op_seq)
  );
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_node_outbox_status' AND object_id = OBJECT_ID('dbo.node_outbox'))
  CREATE INDEX ix_node_outbox_status ON dbo.node_outbox (status, op_seq);
GO

-- Migrasi aman untuk database yang dibuat sebelum kolom server_version ada.
IF COL_LENGTH('dbo.node_outbox','server_version') IS NULL
  ALTER TABLE dbo.node_outbox ADD server_version INT NULL;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_node_outbox_record' AND object_id = OBJECT_ID('dbo.node_outbox'))
  CREATE INDEX ix_node_outbox_record ON dbo.node_outbox (record_id, status);
GO

-- ------------------------------------------------------------
-- State node (token pull, status terakhir)
-- ------------------------------------------------------------
IF OBJECT_ID('dbo.node_state','U') IS NULL
BEGIN
  CREATE TABLE dbo.node_state (
    k          NVARCHAR(50)  NOT NULL CONSTRAINT pk_node_state PRIMARY KEY,
    v          NVARCHAR(MAX) NULL,
    updated_at DATETIME2(0)  NOT NULL CONSTRAINT df_node_state_upd DEFAULT SYSDATETIME()
  );
END
GO

-- ------------------------------------------------------------
-- Trigger outbox per tabel transaksi
--   INSERT : base_version = 0
--   UPDATE : base_version = row_version SEBELUM perubahan
--   DELETE : payload hanya PK (push.php mengubah is_deleted = 1)
-- ------------------------------------------------------------

-- 1. inspection_report
CREATE OR ALTER TRIGGER dbo.trg_node_report
ON dbo.inspection_report AFTER INSERT, UPDATE, DELETE
AS
BEGIN
  SET NOCOUNT ON;
  IF ISNULL(CAST(SESSION_CONTEXT(N'agent_apply') AS INT), 0) = 1 RETURN;

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'inspection_report', 'DELETE', d.report_id, d.row_version,
         (SELECT d.report_id AS report_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM deleted d
  WHERE NOT EXISTS (SELECT 1 FROM inserted i WHERE i.report_id = d.report_id);

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'inspection_report', 'INSERT', i.report_id, 0,
         (SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM inserted i
  WHERE NOT EXISTS (SELECT 1 FROM deleted d WHERE d.report_id = i.report_id);

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'inspection_report', CASE WHEN i.is_deleted = 1 AND d.is_deleted = 0 THEN 'DELETE' ELSE 'UPDATE' END, i.report_id, d.row_version,
         (SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM inserted i
  JOIN deleted d ON d.report_id = i.report_id;
END
GO

-- 2. inspection_detail
CREATE OR ALTER TRIGGER dbo.trg_node_detail
ON dbo.inspection_detail AFTER INSERT, UPDATE, DELETE
AS
BEGIN
  SET NOCOUNT ON;
  IF ISNULL(CAST(SESSION_CONTEXT(N'agent_apply') AS INT), 0) = 1 RETURN;

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'inspection_detail', 'DELETE', d.detail_id, 0,
         (SELECT d.detail_id AS detail_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM deleted d
  WHERE NOT EXISTS (SELECT 1 FROM inserted i WHERE i.detail_id = d.detail_id);

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'inspection_detail', 'INSERT', i.detail_id, 0,
         (SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM inserted i
  WHERE NOT EXISTS (SELECT 1 FROM deleted d WHERE d.detail_id = i.detail_id);

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'inspection_detail', CASE WHEN i.is_deleted = 1 AND d.is_deleted = 0 THEN 'DELETE' ELSE 'UPDATE' END, i.detail_id, 0,
         (SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM inserted i
  JOIN deleted d ON d.detail_id = i.detail_id;
END
GO

-- 3. photo
CREATE OR ALTER TRIGGER dbo.trg_node_photo
ON dbo.photo AFTER INSERT, UPDATE, DELETE
AS
BEGIN
  SET NOCOUNT ON;
  IF ISNULL(CAST(SESSION_CONTEXT(N'agent_apply') AS INT), 0) = 1 RETURN;

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'photo', 'DELETE', d.photo_id, 0,
         (SELECT d.photo_id AS photo_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM deleted d
  WHERE NOT EXISTS (SELECT 1 FROM inserted i WHERE i.photo_id = d.photo_id);

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'photo', 'INSERT', i.photo_id, 0,
         (SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM inserted i
  WHERE NOT EXISTS (SELECT 1 FROM deleted d WHERE d.photo_id = i.photo_id);

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'photo', CASE WHEN i.is_deleted = 1 AND d.is_deleted = 0 THEN 'DELETE' ELSE 'UPDATE' END, i.photo_id, 0,
         (SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM inserted i
  JOIN deleted d ON d.photo_id = i.photo_id;
END
GO

-- 4. safety_checklist
CREATE OR ALTER TRIGGER dbo.trg_node_checklist
ON dbo.safety_checklist AFTER INSERT, UPDATE, DELETE
AS
BEGIN
  SET NOCOUNT ON;
  IF ISNULL(CAST(SESSION_CONTEXT(N'agent_apply') AS INT), 0) = 1 RETURN;

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'safety_checklist', 'DELETE', d.checklist_id, 0,
         (SELECT d.checklist_id AS checklist_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM deleted d
  WHERE NOT EXISTS (SELECT 1 FROM inserted i WHERE i.checklist_id = d.checklist_id);

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'safety_checklist', 'INSERT', i.checklist_id, 0,
         (SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM inserted i
  WHERE NOT EXISTS (SELECT 1 FROM deleted d WHERE d.checklist_id = i.checklist_id);

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'safety_checklist', CASE WHEN i.is_deleted = 1 AND d.is_deleted = 0 THEN 'DELETE' ELSE 'UPDATE' END, i.checklist_id, 0,
         (SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM inserted i
  JOIN deleted d ON d.checklist_id = i.checklist_id;
END
GO

-- 5. pile_location
CREATE OR ALTER TRIGGER dbo.trg_node_pile
ON dbo.pile_location AFTER INSERT, UPDATE, DELETE
AS
BEGIN
  SET NOCOUNT ON;
  IF ISNULL(CAST(SESSION_CONTEXT(N'agent_apply') AS INT), 0) = 1 RETURN;

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'pile_location', 'DELETE', d.pile_id, 0,
         (SELECT d.pile_id AS pile_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM deleted d
  WHERE NOT EXISTS (SELECT 1 FROM inserted i WHERE i.pile_id = d.pile_id);

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'pile_location', 'INSERT', i.pile_id, 0,
         (SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM inserted i
  WHERE NOT EXISTS (SELECT 1 FROM deleted d WHERE d.pile_id = i.pile_id);

  INSERT dbo.node_outbox (entity, op_type, record_id, base_version, payload)
  SELECT 'pile_location', CASE WHEN i.is_deleted = 1 AND d.is_deleted = 0 THEN 'DELETE' ELSE 'UPDATE' END, i.pile_id, 0,
         (SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
  FROM inserted i
  JOIN deleted d ON d.pile_id = i.pile_id;
END
GO

PRINT 'Objek node sync (outbox + trigger) siap. Jalankan hanya di node POS.';
GO
