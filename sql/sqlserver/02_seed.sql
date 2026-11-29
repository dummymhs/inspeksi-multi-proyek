-- ============================================================
-- 02_seed.sql - data master untuk pengujian
-- SQL Server 2019. USE InspeksiCentral; GO
-- ============================================================

USE InspeksiCentral;
GO

-- Project
IF NOT EXISTS (SELECT 1 FROM dbo.project WHERE project_id = '11111111-1111-1111-1111-111111111111')
INSERT INTO dbo.project (project_id, nama_project, lokasi, status)
VALUES ('11111111-1111-1111-1111-111111111111',
        N'Gedung Tol Cisumdawu Seksi 2', N'Sumedang, Jawa Barat', N'AKTIF');
GO

-- Supervisors
IF NOT EXISTS (SELECT 1 FROM dbo.supervisor WHERE supervisor_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')
INSERT INTO dbo.supervisor (supervisor_id, nama, no_hp, project_id)
VALUES ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
        N'Budi Pengawas', N'0812-1111-2222',
        '11111111-1111-1111-1111-111111111111');
GO

IF NOT EXISTS (SELECT 1 FROM dbo.supervisor WHERE supervisor_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb')
INSERT INTO dbo.supervisor (supervisor_id, nama, no_hp, project_id)
VALUES ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
        N'Sari Pengawas', N'0813-3333-4444',
        '11111111-1111-1111-1111-111111111111');
GO

-- Devices
IF NOT EXISTS (SELECT 1 FROM dbo.device WHERE device_id = 'web-A')
INSERT INTO dbo.device (device_id, nama_device, supervisor_id)
VALUES ('web-A', N'Browser Budi', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
GO
IF NOT EXISTS (SELECT 1 FROM dbo.device WHERE device_id = 'web-B')
INSERT INTO dbo.device (device_id, nama_device, supervisor_id)
VALUES ('web-B', N'Browser Sari', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');
GO

-- Laporan yang sudah ada di server (untuk skenario konflik), T-07, row_version=3
IF NOT EXISTS (SELECT 1 FROM dbo.inspection_report WHERE report_id = '00000002-0000-0000-0000-000000000002')
INSERT INTO dbo.inspection_report (
  report_id, project_id, supervisor_id, jenis_inspeksi, lokasi_tiang,
  catatan, hasil, inspected_at, status, row_version, modified_at, modified_by)
VALUES (
  '00000002-0000-0000-0000-000000000002',
  '11111111-1111-1111-1111-111111111111',
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
  N'PONDASI', N'T-07',
  N'Inspeksi awal tiang T-07.', N'PERLU_PERBAIKAN',
  '2026-02-09T08:00:00', N'DRAFT',
  3, SYSDATETIME(), 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
GO

-- ------------------------------------------------------------
-- ZONA / SEGMEN
-- ------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM dbo.zona WHERE zona_id = '22222222-0000-0000-0000-000000000001')
INSERT INTO dbo.zona (zona_id, project_id, kode, nama, deskripsi) VALUES
  ('22222222-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111',
   N'Z-01', N'Zona A', N'STA 0+000 s/d 0+500');
GO
IF NOT EXISTS (SELECT 1 FROM dbo.zona WHERE zona_id = '22222222-0000-0000-0000-000000000002')
INSERT INTO dbo.zona (zona_id, project_id, kode, nama, deskripsi) VALUES
  ('22222222-0000-0000-0000-000000000002', '11111111-1111-1111-1111-111111111111',
   N'Z-02', N'Zona B', N'STA 0+500 s/d 1+000');
GO

-- ------------------------------------------------------------
-- ITEM PEKERJAAN
-- ------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM dbo.item_pekerjaan WHERE item_id = '33333333-0000-0000-0000-000000000001')
INSERT INTO dbo.item_pekerjaan (item_id, kode, nama, kategori, satuan) VALUES
  ('33333333-0000-0000-0000-000000000001', N'IP-01', N'Galian tanah pondasi',        N'PONDASI',   N'm3'),
  ('33333333-0000-0000-0000-000000000002', N'IP-02', N'Pekerjaan tiang pancang',     N'PONDASI',   N'titik'),
  ('33333333-0000-0000-0000-000000000003', N'IP-03', N'Pile cap beton',              N'PONDASI',   N'm3'),
  ('33333333-0000-0000-0000-000000000004', N'IP-04', N'Kolom beton bertulang',       N'STRUKTUR',  N'm3'),
  ('33333333-0000-0000-0000-000000000005', N'IP-05', N'Balok & plat lantai',         N'STRUKTUR',  N'm3'),
  ('33333333-0000-0000-0000-000000000006', N'IP-06', N'Pekerjaan pembesian',         N'STRUKTUR',  N'kg'),
  ('33333333-0000-0000-0000-000000000007', N'IP-07', N'Pemasangan bekisting',        N'STRUKTUR',  N'm2'),
  ('33333333-0000-0000-0000-000000000008', N'IP-08', N'Pekerjaan finishing / dinding', N'FINISHING', N'm2');
GO

-- ------------------------------------------------------------
-- TEMPLATE CHECKLIST (K3 & MUTU)
-- ------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM dbo.checklist_item WHERE checklist_item_id = '44444444-0000-0000-0000-000000000001')
INSERT INTO dbo.checklist_item (checklist_item_id, kategori, kode, pertanyaan, urutan, aktif) VALUES
  ('44444444-0000-0000-0000-000000000001', N'K3',   N'K3-01',   N'Pekerja memakai helm proyek',            1,  1),
  ('44444444-0000-0000-0000-000000000002', N'K3',   N'K3-02',   N'Safety belt tersedia & dipakai',         2,  1),
  ('44444444-0000-0000-0000-000000000003', N'K3',   N'K3-03',   N'Rambu/barikade K3 terpasang',            3,  1),
  ('44444444-0000-0000-0000-000000000004', N'K3',   N'K3-04',   N'APD lengkap (sarung tangan, sepatu)',    4,  1),
  ('44444444-0000-0000-0000-000000000005', N'K3',   N'K3-05',   N'P3K tersedia di lokasi',                 5,  1),
  ('44444444-0000-0000-0000-000000000006', N'K3',   N'K3-06',   N'Penerangan & jalur evakuasi jelas',      6,  1),
  ('44444444-0000-0000-0000-000000000007', N'MUTU', N'MUTU-01', N'Dimensi sesuai gambar kerja',            7,  1),
  ('44444444-0000-0000-0000-000000000008', N'MUTU', N'MUTU-02', N'Mutu beton sesuai spesifikasi (slump)',  8,  1),
  ('44444444-0000-0000-0000-000000000009', N'MUTU', N'MUTU-03', N'Tulangan terpasang sesuai gambar',       9,  1),
  ('44444444-0000-0000-0000-000000000010', N'MUTU', N'MUTU-04', N'Tidak ada retak/keropos pada beton',     10, 1);
GO

-- ------------------------------------------------------------
-- CONTOH DETAIL TEMUAN untuk laporan T-07 (00000002)
-- ------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM dbo.inspection_detail WHERE detail_id = '55555555-0000-0000-0000-000000000001')
INSERT INTO dbo.inspection_detail (
  detail_id, report_id, item_id, zona_id, uraian, volume, satuan,
  tingkat, tindakan, target_selesai, status_tindak) VALUES
  ('55555555-0000-0000-0000-000000000001',
   '00000002-0000-0000-0000-000000000002',
   '33333333-0000-0000-0000-000000000002',
   '22222222-0000-0000-0000-000000000001',
   N'Retak halus pada selimut tiang T-07.',
   1, N'titik', N'SEDANG',
   N'Grouting & perbaikan selimut beton.',
   '2026-02-12T00:00:00', N'TERBUKA');
GO

SELECT 'project' AS tabel, COUNT(*) AS jml FROM dbo.project
UNION ALL SELECT 'supervisor', COUNT(*) FROM dbo.supervisor
UNION ALL SELECT 'device', COUNT(*) FROM dbo.device
UNION ALL SELECT 'inspection_report', COUNT(*) FROM dbo.inspection_report
UNION ALL SELECT 'zona', COUNT(*) FROM dbo.zona
UNION ALL SELECT 'item_pekerjaan', COUNT(*) FROM dbo.item_pekerjaan
UNION ALL SELECT 'checklist_item', COUNT(*) FROM dbo.checklist_item
UNION ALL SELECT 'inspection_detail', COUNT(*) FROM dbo.inspection_detail;
GO

PRINT 'Seed selesai. Lanjut 03_procedures.sql';
GO
