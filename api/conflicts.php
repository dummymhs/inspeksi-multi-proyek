<?php
// ============================================================
// conflicts.php - manajer meninjau & menyelesaikan konflik
//
// GET  /api/conflicts.php               -> daftar konflik belum selesai
// POST /api/conflicts.php               -> selesaikan konflik
//   Body JSON:
//     { "action":"use_client", "conflict_id":1,
//       "catatan":"...", "hasil":"PERLU_PERBAIKAN", "resolved_by":"Manajer" }
//     { "action":"use_server", "conflict_id":1, "resolved_by":"Manajer", "alasan":"..." }
// ============================================================
require_once __DIR__ . '/helpers.php';
require_once __DIR__ . '/db.php';
cors();
check_api_key();

$conn = db();

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'GET') {
    $stmt = sqlsrv_query($conn, "{CALL dbo.sp_get_open_conflicts}");
    if ($stmt === false) fail('Gagal ambil konflik: ' . db_err(), 500);
    $out = [];
    while ($row = sqlsrv_fetch_array($stmt, SQLSRV_FETCH_ASSOC)) {
        foreach ($row as $k => $v) {
            if ($v instanceof DateTime) $row[$k] = $v->format('Y-m-d\TH:i:s');
        }
        $out[] = $row;
    }
    json_out(['ok' => true, 'conflicts' => $out]);
}

$b = json_body();
$action = $b['action'] ?? '';
$cid    = (int)($b['conflict_id'] ?? 0);
$by     = $b['resolved_by'] ?? 'Manajer';
if ($cid <= 0) fail('conflict_id wajib.');

if ($action === 'use_client') {
    $stmt = sqlsrv_query($conn, "{CALL dbo.sp_resolve_use_client(?,?,?,?)}", [
        [$cid, SQLSRV_PARAM_IN],
        [$b['catatan'] ?? null, SQLSRV_PARAM_IN],
        [$b['hasil'] ?? null, SQLSRV_PARAM_IN],
        [$by, SQLSRV_PARAM_IN],
    ]);
    if ($stmt === false) fail('Gagal resolusi: ' . db_err(), 500);
    json_out(['ok' => true, 'message' => 'Konflik diselesaikan dengan versi KLIEN.']);
} elseif ($action === 'use_server') {
    $stmt = sqlsrv_query($conn, "{CALL dbo.sp_resolve_use_server(?,?,?)}", [
        [$cid, SQLSRV_PARAM_IN],
        [$by, SQLSRV_PARAM_IN],
        [$b['alasan'] ?? null, SQLSRV_PARAM_IN],
    ]);
    if ($stmt === false) fail('Gagal resolusi: ' . db_err(), 500);
    json_out(['ok' => true, 'message' => 'Konflik diselesaikan dengan versi SERVER.']);
} else {
    fail('action tidak dikenal (use_client | use_server).');
}
