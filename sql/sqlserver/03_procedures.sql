-- ============================================================
-- 03_procedures.sql
-- Stored procedure sinkronisasi + penengah konflik.
-- SQL Server 2019. USE InspeksiCentral; GO
--
-- Prosedur:
--   sp_sync_push_report      : push 1 operasi (idempotency + OCC + konflik)
--   sp_get_sync_token        : watermark (MIN_ACTIVE_ROWVERSION / @@DBTS)
--   sp_sync_pull             : delta pull ke klien
--   sp_get_open_conflicts    : daftar konflik menunggu manajer
--   sp_resolve_use_client    : manajer pilih versi klien
--   sp_resolve_use_server    : manajer pilih versi server
-- ============================================================

USE InspeksiCentral;
GO

-- ------------------------------------------------------------
-- Catat konflik
-- ------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_log_conflict
  @entity         NVARCHAR(40),
  @record_id      UNIQUEIDENTIFIER,
  @device_id      NVARCHAR(50),
  @supervisor_id  UNIQUEIDENTIFIER,
  @base_version   INT,
  @server_version INT,
  @client_payload NVARCHAR(MAX),
  @server_payload NVARCHAR(MAX),
  @resolution     NVARCHAR(20)
AS
BEGIN
  SET NOCOUNT ON;
  INSERT INTO dbo.conflict_log (
    entity, record_id, device_id, supervisor_id,
    base_version, server_version,
    client_payload, server_payload,
    resolution, resolved, resolved_by, resolved_at, detected_at)
  VALUES (
    @entity, @record_id, @device_id, @supervisor_id,
    @base_version, @server_version,
    @client_payload, @server_payload,
    @resolution,
    CASE WHEN @resolution = 'MANUAL_REVIEW' THEN 0 ELSE 1 END,
    CASE WHEN @resolution = 'MANUAL_REVIEW' THEN NULL ELSE 'SYSTEM' END,
    CASE WHEN @resolution = 'MANUAL_REVIEW' THEN NULL ELSE SYSDATETIME() END,
    SYSDATETIME());
END
GO

-- ------------------------------------------------------------
-- PUSH satu operasi inspection_report
-- ------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_sync_push_report
  @operation_id   UNIQUEIDENTIFIER,
  @device_id      NVARCHAR(50),
  @op_type        NVARCHAR(10),         -- INSERT | UPDATE | DELETE
  @report_id      UNIQUEIDENTIFIER,
  @base_version   INT = 0,
  @project_id     UNIQUEIDENTIFIER = NULL,
  @supervisor_id  UNIQUEIDENTIFIER = NULL,
  @jenis_inspeksi NVARCHAR(30) = NULL,
  @lokasi_tiang   NVARCHAR(50) = NULL,
  @catatan        NVARCHAR(MAX) = NULL,
  @hasil          NVARCHAR(20) = NULL,
  @inspected_at   DATETIME2(0) = NULL,
  @status         NVARCHAR(10) = NULL,
  @modified_at    DATETIME2(0) = NULL,
  @payload        NVARCHAR(MAX) = NULL,
  @result         NVARCHAR(20) OUTPUT,  -- APPLIED | CONFLICT | DUPLICATE | IGNORED
  @new_version    INT OUTPUT,
  @resolution     NVARCHAR(20) OUTPUT    -- CLIENT_WINS | SERVER_WINS | MANUAL_REVIEW
AS
BEGIN
  SET NOCOUNT ON;
  SET @resolution = NULL;
  SET @new_version = 0;
  IF @modified_at IS NULL SET @modified_at = SYSDATETIME();

  BEGIN TRY
    -- (1) IDEMPOTENCY
    IF EXISTS (SELECT 1 FROM dbo.sync_applied_ops WHERE operation_id = @operation_id)
    BEGIN
      SET @result = 'DUPLICATE';
      RETURN;
    END

    DECLARE @cur_version INT, @srv_modified DATETIME2(0),
            @srv_supervisor UNIQUEIDENTIFIER, @srv_hasil NVARCHAR(20),
            @srv_catatan NVARCHAR(MAX), @srv_tiang NVARCHAR(50),
            @srv_payload NVARCHAR(MAX), @exists INT;

    SELECT @exists = COUNT(*) FROM dbo.inspection_report WHERE report_id = @report_id;

    IF @op_type = 'DELETE'
    BEGIN
      IF @exists = 0 SET @result = 'IGNORED';
      ELSE
      BEGIN
        UPDATE dbo.inspection_report
        SET is_deleted = 1, row_version = row_version + 1,
            modified_at = @modified_at, modified_by = @supervisor_id
        WHERE report_id = @report_id;
        SELECT @new_version = row_version FROM dbo.inspection_report WHERE report_id = @report_id;
        SET @result = 'APPLIED';
      END
    END
    ELSE IF @exists = 0
    BEGIN
      INSERT INTO dbo.inspection_report (
        report_id, project_id, supervisor_id, jenis_inspeksi, lokasi_tiang,
        catatan, hasil, inspected_at, status,
        row_version, modified_at, modified_by, is_deleted)
      VALUES (
        @report_id, @project_id, @supervisor_id, @jenis_inspeksi, @lokasi_tiang,
        @catatan, @hasil, @inspected_at, @status,
        1, @modified_at, @supervisor_id, 0);
      SET @new_version = 1;
      SET @result = 'APPLIED';
    END
    ELSE
    BEGIN
      SELECT @cur_version    = row_version,
             @srv_modified   = modified_at,
             @srv_supervisor = modified_by,
             @srv_hasil      = hasil,
             @srv_catatan    = catatan,
             @srv_tiang      = lokasi_tiang
      FROM dbo.inspection_report WHERE report_id = @report_id;

      IF @cur_version = @base_version
      BEGIN
        UPDATE dbo.inspection_report
        SET project_id     = ISNULL(@project_id, project_id),
            supervisor_id  = ISNULL(@supervisor_id, supervisor_id),
            jenis_inspeksi = ISNULL(@jenis_inspeksi, jenis_inspeksi),
            lokasi_tiang   = ISNULL(@lokasi_tiang, lokasi_tiang),
            catatan        = ISNULL(@catatan, catatan),
            hasil          = ISNULL(@hasil, hasil),
            inspected_at   = ISNULL(@inspected_at, inspected_at),
            status         = ISNULL(@status, status),
            row_version    = row_version + 1,
            modified_at    = @modified_at,
            modified_by    = @supervisor_id
        WHERE report_id = @report_id;
        SET @new_version = @cur_version + 1;
        SET @result = 'APPLIED';
      END
      ELSE
      BEGIN
        -- KONFLIK
        SET @srv_payload =
            '{"catatan":"' + ISNULL(@srv_catatan,'') + '","hasil":"' +
            ISNULL(@srv_hasil,'') + '","lokasi_tiang":"' + ISNULL(@srv_tiang,'') + '"}';

        -- Kebijakan resolusi
        IF @srv_supervisor = @supervisor_id
          SET @resolution = CASE WHEN @modified_at >= @srv_modified THEN 'CLIENT_WINS' ELSE 'SERVER_WINS' END;
        ELSE IF (@hasil = 'KRITIS') OR (@srv_hasil = 'KRITIS')
          SET @resolution = 'MANUAL_REVIEW';
        ELSE IF @srv_tiang = @lokasi_tiang
          SET @resolution = 'MANUAL_REVIEW';
        ELSE
          SET @resolution = CASE WHEN @modified_at > @srv_modified THEN 'CLIENT_WINS' ELSE 'SERVER_WINS' END;

        IF @resolution = 'CLIENT_WINS'
        BEGIN
          UPDATE dbo.inspection_report
          SET catatan = ISNULL(@catatan, catatan),
              hasil = ISNULL(@hasil, hasil),
              status = ISNULL(@status, status),
              inspected_at = ISNULL(@inspected_at, inspected_at),
              row_version = row_version + 1,
              modified_at = @modified_at,
              modified_by = @supervisor_id
          WHERE report_id = @report_id;
          SET @new_version = @cur_version + 1;
        END
        ELSE IF @resolution = 'SERVER_WINS'
        BEGIN
          -- Sentuh baris agar perubahan ini ikut terambil oleh node lain
          -- melalui delta pull (rowversion berubah).
          UPDATE dbo.inspection_report
          SET row_version = row_version + 1,
              modified_at = @modified_at
          WHERE report_id = @report_id;
          SET @new_version = @cur_version + 1;
        END
        ELSE
        BEGIN
          -- MANUAL_REVIEW: jangan ubah data sampai manajer memutuskan.
          SET @new_version = @cur_version;
        END

        EXEC dbo.sp_log_conflict
             'inspection_report', @report_id, @device_id, @supervisor_id,
             @base_version, @cur_version, @payload, @srv_payload, @resolution;

        SET @result = 'CONFLICT';
      END
    END

    -- (5) rekam operasi
    INSERT INTO dbo.sync_applied_ops (operation_id, device_id, entity, result, processed_at)
    VALUES (@operation_id, @device_id, 'inspection_report', @result, SYSDATETIME());

    UPDATE dbo.device SET last_sync_at = SYSDATETIME() WHERE device_id = @device_id;
  END TRY
  BEGIN CATCH
    SET @result = 'ERROR';
    -- lemparkan ke atas agar klien tahu
    DECLARE @msg NVARCHAR(4000) = ERROR_MESSAGE();
    RAISERROR(@msg, 16, 1);
  END CATCH
END
GO

-- ------------------------------------------------------------
-- Token sinkronisasi
-- ------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_get_sync_token
  @token BINARY(8) OUTPUT
AS
BEGIN
  SET NOCOUNT ON;
  SELECT @token = @@DBTS;
END
GO

-- ------------------------------------------------------------
-- PULL delta
-- ------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_sync_pull
  @since_token ROWVERSION = NULL
AS
BEGIN
  SET NOCOUNT ON;
  IF @since_token IS NULL SET @since_token = 0x0000000000000000;

  SELECT project_id, nama_project, lokasi, status, row_version, is_deleted, db_timestamp
  FROM dbo.project WHERE db_timestamp > @since_token ORDER BY db_timestamp;

  SELECT supervisor_id, nama, no_hp, project_id, row_version, is_deleted, db_timestamp
  FROM dbo.supervisor WHERE db_timestamp > @since_token ORDER BY db_timestamp;

  SELECT report_id, project_id, supervisor_id, jenis_inspeksi, lokasi_tiang,
         catatan, hasil, inspected_at, status, row_version, is_deleted, db_timestamp
  FROM dbo.inspection_report WHERE db_timestamp > @since_token ORDER BY db_timestamp;

  SELECT photo_id, report_id, remote_url, keterangan, taken_at, is_deleted, db_timestamp
  FROM dbo.photo WHERE db_timestamp > @since_token ORDER BY db_timestamp;

  SELECT checklist_id, report_id, item_kode, jawaban, catatan, is_deleted, db_timestamp
  FROM dbo.safety_checklist WHERE db_timestamp > @since_token ORDER BY db_timestamp;

  SELECT pile_id, report_id, project_id, kode_tiang, koordinat, elevasi, kondisi, is_deleted, db_timestamp
  FROM dbo.pile_location WHERE db_timestamp > @since_token ORDER BY db_timestamp;

  SELECT zona_id, project_id, kode, nama, deskripsi, row_version, is_deleted, db_timestamp
  FROM dbo.zona WHERE db_timestamp > @since_token ORDER BY db_timestamp;

  SELECT item_id, kode, nama, kategori, satuan, row_version, is_deleted, db_timestamp
  FROM dbo.item_pekerjaan WHERE db_timestamp > @since_token ORDER BY db_timestamp;

  SELECT checklist_item_id, kategori, kode, pertanyaan, urutan, aktif, row_version, is_deleted, db_timestamp
  FROM dbo.checklist_item WHERE db_timestamp > @since_token ORDER BY db_timestamp;

  SELECT detail_id, report_id, item_id, zona_id, uraian, volume, satuan,
         tingkat, tindakan, target_selesai, status_tindak, is_deleted, db_timestamp
  FROM dbo.inspection_detail WHERE db_timestamp > @since_token ORDER BY db_timestamp;

  SELECT @@DBTS AS new_token;
END
GO

-- ------------------------------------------------------------
-- Manajer: daftar & resolusi konflik
-- ------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_get_open_conflicts
AS
BEGIN
  SET NOCOUNT ON;
  SELECT c.conflict_id, c.entity, c.record_id, c.device_id, c.supervisor_id,
         s.nama AS nama_supervisor, c.base_version, c.server_version,
         c.client_payload, c.server_payload, c.resolution, c.detected_at
  FROM dbo.conflict_log c
  LEFT JOIN dbo.supervisor s ON s.supervisor_id = c.supervisor_id
  WHERE c.resolved = 0
  ORDER BY c.detected_at DESC;
END
GO

CREATE OR ALTER PROCEDURE dbo.sp_resolve_use_client
  @conflict_id INT, @catatan NVARCHAR(MAX) = NULL, @hasil NVARCHAR(20) = NULL, @resolved_by NVARCHAR(100)
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @record_id UNIQUEIDENTIFIER, @client_payload NVARCHAR(MAX);
  SELECT @record_id = record_id, @client_payload = client_payload
  FROM dbo.conflict_log WHERE conflict_id = @conflict_id;
  IF @record_id IS NULL
  BEGIN RAISERROR('conflict_id tidak ditemukan.', 16, 1); RETURN; END

  -- Pakai isi payload klien yang tersimpan; parameter hanya menimpa bila diisi.
  UPDATE dbo.inspection_report
  SET catatan = COALESCE(@catatan, JSON_VALUE(@client_payload, '$.catatan'), catatan),
      hasil   = COALESCE(@hasil,   JSON_VALUE(@client_payload, '$.hasil'),   hasil),
      row_version = row_version + 1,
      modified_at = SYSDATETIME()
  WHERE report_id = @record_id;

  UPDATE dbo.conflict_log
  SET resolution = 'CLIENT_WINS', resolved = 1,
      resolved_by = @resolved_by, resolved_at = SYSDATETIME()
  WHERE conflict_id = @conflict_id;
END
GO

CREATE OR ALTER PROCEDURE dbo.sp_resolve_use_server
  @conflict_id INT, @resolved_by NVARCHAR(100), @alasan NVARCHAR(300) = NULL
AS
BEGIN
  SET NOCOUNT ON;
  DECLARE @record_id UNIQUEIDENTIFIER;
  SELECT @record_id = record_id FROM dbo.conflict_log WHERE conflict_id = @conflict_id;

  -- Sentuh baris agar keputusan SERVER_WINS ikut ter-pull oleh node lain.
  IF @record_id IS NOT NULL
    UPDATE dbo.inspection_report
    SET row_version = row_version + 1, modified_at = SYSDATETIME()
    WHERE report_id = @record_id;

  UPDATE dbo.conflict_log
  SET resolution = 'SERVER_WINS', resolved = 1,
      resolved_by = @resolved_by, resolved_at = SYSDATETIME()
  WHERE conflict_id = @conflict_id;
END
GO

PRINT 'Stored procedure sinkronisasi & konflik siap.';
GO
