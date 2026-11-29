<?php
// ============================================================
// pull.php - endpoint PULL (server -> klien), delta sinkronisasi
// GET  /api/pull.php?since=<hex_token>
// atau POST JSON { "since": "00000000000001a3" }
//
// Balasan:
// { ok:true, project:[...], supervisor:[...], inspection_report:[...],
//   photo:[...], safety_checklist:[...], pile_location:[...],
//   new_token:"00000000000001f0" }
// ============================================================
require_once __DIR__ . '/helpers.php';
require_once __DIR__ . '/db.php';
cors();
check_api_key();

// token masuk (hex) -> binary
$sinceHex = $_GET['since'] ?? null;
if ($sinceHex === null && ($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    $b = json_body();
    $sinceHex = $b['since'] ?? null;
}

$sinceBin = 0x0000000000000000;
if ($sinceHex !== null && $sinceHex !== '' && $sinceHex !== '0') {
    $bin = @hex2bin(str_pad($sinceHex, 16, '0', STR_PAD_LEFT));
    if ($bin !== false && strlen($bin) === 8) $sinceBin = $bin;
}

$conn = db();
$sql  = "{CALL dbo.sp_sync_pull(?)}";
$stmt = sqlsrv_query($conn, $sql, [
    [$sinceBin, SQLSRV_PARAM_IN, SQLSRV_PHPTYPE_STRING(SQLSRV_ENC_BINARY)]
]);
if ($stmt === false) fail('Query pull gagal: ' . db_err(), 500);

function rowsToArray($stmt, $cols)
{
    $out = [];
    while ($row = sqlsrv_fetch_array($stmt, SQLSRV_FETCH_ASSOC)) {
        $item = [];
        foreach ($cols as $c) {
            $v = $row[$c] ?? null;
            if ($v instanceof DateTime) $v = $v->format('Y-m-d\TH:i:s');
            elseif (is_resource($v)) $v = bin2hex(stream_get_contents($v));
            elseif ($c === 'db_timestamp' && is_string($v)) $v = bin2hex($v);
            $item[$c] = $v;
        }
        $out[] = $item;
    }
    return $out;
}

// 1..10 result set data
$projectCols   = ['project_id','nama_project','lokasi','status','row_version','is_deleted','db_timestamp'];
$supCols       = ['supervisor_id','nama','no_hp','project_id','row_version','is_deleted','db_timestamp'];
$reportCols    = ['report_id','project_id','supervisor_id','jenis_inspeksi','lokasi_tiang','catatan','hasil','inspected_at','status','row_version','is_deleted','db_timestamp'];
$photoCols     = ['photo_id','report_id','remote_url','keterangan','taken_at','is_deleted','db_timestamp'];
$checkCols     = ['checklist_id','report_id','item_kode','jawaban','catatan','is_deleted','db_timestamp'];
$pileCols      = ['pile_id','report_id','project_id','kode_tiang','koordinat','elevasi','kondisi','is_deleted','db_timestamp'];
$zonaCols      = ['zona_id','project_id','kode','nama','deskripsi','row_version','is_deleted','db_timestamp'];
$itemCols      = ['item_id','kode','nama','kategori','satuan','row_version','is_deleted','db_timestamp'];
$clItemCols    = ['checklist_item_id','kategori','kode','pertanyaan','urutan','aktif','row_version','is_deleted','db_timestamp'];
$detailCols    = ['detail_id','report_id','item_id','zona_id','uraian','volume','satuan','tingkat','tindakan','target_selesai','status_tindak','is_deleted','db_timestamp'];

$project   = rowsToArray($stmt, $projectCols);
sqlsrv_next_result($stmt);
$supervisor = rowsToArray($stmt, $supCols);
sqlsrv_next_result($stmt);
$report    = rowsToArray($stmt, $reportCols);
sqlsrv_next_result($stmt);
$photo     = rowsToArray($stmt, $photoCols);
sqlsrv_next_result($stmt);
$checklist = rowsToArray($stmt, $checkCols);
sqlsrv_next_result($stmt);
$pile      = rowsToArray($stmt, $pileCols);
sqlsrv_next_result($stmt);
$zona      = rowsToArray($stmt, $zonaCols);
sqlsrv_next_result($stmt);
$item      = rowsToArray($stmt, $itemCols);
sqlsrv_next_result($stmt);
$clItem    = rowsToArray($stmt, $clItemCols);
sqlsrv_next_result($stmt);
$detail    = rowsToArray($stmt, $detailCols);
sqlsrv_next_result($stmt);

$newToken = '';
if ($row = sqlsrv_fetch_array($stmt, SQLSRV_FETCH_ASSOC)) {
    $tok = $row['new_token'] ?? null;
    if (is_resource($tok)) $tok = stream_get_contents($tok);
    $newToken = bin2hex($tok);
}

json_out([
    'ok'                => true,
    'project'           => $project,
    'supervisor'        => $supervisor,
    'inspection_report' => $report,
    'photo'             => $photo,
    'safety_checklist'  => $checklist,
    'pile_location'     => $pile,
    'zona'              => $zona,
    'item_pekerjaan'    => $item,
    'checklist_item'    => $clItem,
    'inspection_detail' => $detail,
    'new_token'         => $newToken,
]);
