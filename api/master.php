<?php
// ============================================================
// master.php - tambah data master (proyek & pengawas)
//               KHUSUS node pusat (PUBLISHER).
//
// POST JSON:
//   { "action":"add_project", "nama":"...", "lokasi":"..." }
//   { "action":"add_supervisor", "nama":"...", "no_hp":"...",
//     "project_id":"<uuid>|null" }
//
// Data ditulis langsung ke SQL lokal pusat; Merge Replication
// meneruskannya ke subscriber (<=1 menit). Aplikasi di node lain
// memuatnya lewat tombol "Sinkronkan".
// ============================================================
require_once __DIR__ . '/helpers.php';
require_once __DIR__ . '/db.php';
require_once __DIR__ . '/node_config.php';
cors();
check_api_key();

// --- penjaga: hanya pusat yang boleh menulis data master ---
if (NODE_ROLE !== 'CENTRAL') {
    fail('Hanya node pusat (publisher) yang boleh menambah data master.', 403);
}

$in   = json_body();
$action = $in['action'] ?? '';
$nama = trim((string)($in['nama'] ?? ''));
if ($nama === '') fail('Nama wajib diisi.', 400);

$uuidRe = '/^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/';

if ($action === 'add_project') {
    $lokasi = trim((string)($in['lokasi'] ?? ''));
    $stmt = sqlsrv_query(
        db(),
        'INSERT INTO dbo.project (nama_project, lokasi) VALUES (?, ?)',
        [
            $nama,
            [$lokasi !== '' ? $lokasi : null, SQLSRV_PARAM_IN, SQLSRV_PHPTYPE_STRING(SQLSRV_ENC_CHAR)],
        ]
    );
    if ($stmt === false) fail('Gagal menyimpan proyek: ' . db_err(), 500);
    json_out(['ok' => true, 'message' => 'Proyek "' . $nama . '" ditambahkan di pusat.']);

} elseif ($action === 'add_supervisor') {
    $noHp = trim((string)($in['no_hp'] ?? ''));
    $pid  = $in['project_id'] ?? null;
    if ($pid !== null && !preg_match($uuidRe, (string)$pid)) $pid = null;
    $pidParam = [$pid, SQLSRV_PARAM_IN, SQLSRV_PHPTYPE_STRING(SQLSRV_ENC_CHAR)];

    $stmt = sqlsrv_query(
        db(),
        'INSERT INTO dbo.supervisor (nama, no_hp, project_id) VALUES (?, ?, ?)',
        [
            $nama,
            [$noHp !== '' ? $noHp : null, SQLSRV_PARAM_IN, SQLSRV_PHPTYPE_STRING(SQLSRV_ENC_CHAR)],
            $pidParam,
        ]
    );
    if ($stmt === false) fail('Gagal menyimpan pengawas: ' . db_err(), 500);
    json_out(['ok' => true, 'message' => 'Pengawas "' . $nama . '" ditambahkan di pusat.']);

} else {
    fail('Aksi tidak dikenal.', 400);
}
