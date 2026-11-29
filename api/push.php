<?php
// ============================================================
// push.php - endpoint PUSH (klien -> server)
// POST JSON:
// {
//   "device_id": "web-A",
//   "operations": [
//     { "operation_id":"uuid", "entity":"inspection_report",
//       "op_type":"INSERT|UPDATE|DELETE", "record_id":"uuid",
//       "base_version":0, "payload": { ... } }
//   ]
// }
// Balasan:
// { "ok":true, "results":[ {operation_id, status, new_version, resolution} ] }
// ============================================================
require_once __DIR__ . '/helpers.php';
require_once __DIR__ . '/db.php';
cors();
check_api_key();

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('Gunakan POST.', 405);

$body      = json_body();
$device_id = $body['device_id'] ?? 'unknown';
$ops       = $body['operations'] ?? [];

if (!is_array($ops)) fail('operations harus array.');

$conn = db();
$results = [];

// Kolom per entitas anak (selain inspection_report)
$childMap = [
    'photo'            => ['pk' => 'photo_id',     'cols' => ['report_id', 'remote_url', 'keterangan', 'taken_at']],
    'safety_checklist' => ['pk' => 'checklist_id', 'cols' => ['report_id', 'item_kode', 'jawaban', 'catatan']],
    'pile_location'    => ['pk' => 'pile_id',      'cols' => ['report_id', 'project_id', 'kode_tiang', 'koordinat', 'elevasi', 'kondisi']],
    'inspection_detail'=> ['pk' => 'detail_id',    'cols' => ['report_id', 'item_id', 'zona_id', 'uraian', 'volume', 'satuan', 'tingkat', 'tindakan', 'target_selesai', 'status_tindak']],
];

// Kolom bertipe tanggal yang perlu dikonversi dari ISO ke format SQL
$dateCols = ['taken_at', 'target_selesai'];

function toSqlDate($v)
{
    if ($v === null || $v === '') return null;
    $ts = strtotime($v);
    return $ts ? date('Y-m-d H:i:s', $ts) : null;
}

foreach ($ops as $op) {
    $operation_id = $op['operation_id'] ?? '';
    $entity       = $op['entity'] ?? '';
    $op_type      = strtoupper($op['op_type'] ?? 'INSERT');
    $record_id    = $op['record_id'] ?? '';
    $base_version = (int)($op['base_version'] ?? 0);
    $payload      = $op['payload'] ?? [];
    if (is_string($payload)) $payload = json_decode($payload, true) ?: [];
    $payloadJson  = json_encode($payload, JSON_UNESCAPED_UNICODE);

    if ($operation_id === '' || $record_id === '' || $entity === '') {
        $results[] = ['operation_id' => $operation_id, 'status' => 'INVALID',
                      'error' => 'operation_id/record_id/entity wajib'];
        continue;
    }

    // ---------- IDEMPOTENCY (semua entitas) ----------
    $chk = sqlsrv_query($conn, "SELECT 1 FROM dbo.sync_applied_ops WHERE operation_id = ?", [$operation_id]);
    if ($chk && sqlsrv_fetch($chk)) {
        $results[] = ['operation_id' => $operation_id, 'status' => 'DUPLICATE'];
        continue;
    }

    try {
        if ($entity === 'inspection_report') {
            // ---------- REPORT: pakai stored procedure (OCC + konflik) ----------
            $sql = "{CALL dbo.sp_sync_push_report(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)}";
            $result = ''; $newver = 0; $resolution = null;
            $params = [
                [$operation_id, SQLSRV_PARAM_IN],
                [$device_id,    SQLSRV_PARAM_IN],
                [$op_type,      SQLSRV_PARAM_IN],
                [$record_id,    SQLSRV_PARAM_IN],
                [$base_version, SQLSRV_PARAM_IN],
                [$payload['project_id']     ?? null, SQLSRV_PARAM_IN],
                [$payload['supervisor_id']  ?? null, SQLSRV_PARAM_IN],
                [$payload['jenis_inspeksi'] ?? null, SQLSRV_PARAM_IN],
                [$payload['lokasi_tiang']   ?? null, SQLSRV_PARAM_IN],
                [$payload['catatan']        ?? null, SQLSRV_PARAM_IN],
                [$payload['hasil']          ?? null, SQLSRV_PARAM_IN],
                [toSqlDate($payload['inspected_at'] ?? null), SQLSRV_PARAM_IN],
                [$payload['status']         ?? null, SQLSRV_PARAM_IN],
                [toSqlDate($payload['modified_at'] ?? null),  SQLSRV_PARAM_IN],
                [$payloadJson, SQLSRV_PARAM_IN],
                [&$result,     SQLSRV_PARAM_OUT, SQLSRV_PHPTYPE_STRING(SQLSRV_ENC_CHAR)],
                [&$newver,     SQLSRV_PARAM_OUT, SQLSRV_PHPTYPE_INT],
                [&$resolution, SQLSRV_PARAM_OUT, SQLSRV_PHPTYPE_STRING(SQLSRV_ENC_CHAR)],
            ];
            $stmt = sqlsrv_query($conn, $sql, $params);
            if ($stmt === false) {
                $results[] = ['operation_id' => $operation_id, 'status' => 'ERROR', 'error' => db_err()];
                continue;
            }
            $results[] = [
                'operation_id' => $operation_id,
                'status'       => $result,
                'new_version'  => (int)$newver,
                'resolution'   => $resolution,
            ];
        } elseif (isset($childMap[$entity])) {
            // ---------- ENTITAS ANAK: upsert sederhana ----------
            $meta = $childMap[$entity];
            $pk   = $meta['pk'];
            $recId = $payload[$pk] ?? $record_id;

            $existsStmt = sqlsrv_query($conn, "SELECT 1 FROM dbo.$entity WHERE $pk = ?", [$recId]);
            $exists = $existsStmt && sqlsrv_fetch($existsStmt);

            if ($op_type === 'DELETE') {
                $u = sqlsrv_query($conn, "UPDATE dbo.$entity SET is_deleted=1 WHERE $pk = ?", [$recId]);
                if ($u === false) { $results[] = ['operation_id'=>$operation_id,'status'=>'ERROR','error'=>db_err()]; continue; }
            } elseif (!$exists) {
                $cols = $meta['cols'];
                $place = implode(',', array_fill(0, count($cols)+1, '?'));
                $colList = $pk . ',' . implode(',', $cols);
                $vals = [$recId];
                foreach ($cols as $c) {
                    $v = $payload[$c] ?? null;
                    if (in_array($c, $dateCols)) $v = toSqlDate($v);
                    $vals[] = $v;
                }
                $ins = sqlsrv_query($conn, "INSERT INTO dbo.$entity ($colList) VALUES ($place)", $vals);
                if ($ins === false) { $results[] = ['operation_id'=>$operation_id,'status'=>'ERROR','error'=>db_err()]; continue; }
            } else {
                $cols = $meta['cols'];
                $set = implode(',', array_map(fn($c) => "$c = ?", $cols));
                $vals = [];
                foreach ($cols as $c) {
                    $v = $payload[$c] ?? null;
                    if (in_array($c, $dateCols)) $v = toSqlDate($v);
                    $vals[] = $v;
                }
                $vals[] = $recId;
                $upd = sqlsrv_query($conn, "UPDATE dbo.$entity SET $set WHERE $pk = ?", $vals);
                if ($upd === false) { $results[] = ['operation_id'=>$operation_id,'status'=>'ERROR','error'=>db_err()]; continue; }
            }
            $results[] = ['operation_id' => $operation_id, 'status' => 'APPLIED'];
        } else {
            $results[] = ['operation_id' => $operation_id, 'status' => 'UNSUPPORTED_ENTITY'];
            continue;
        }

        // Rekam idempotency (entitas anak; report sudah direkam SP)
        if ($entity !== 'inspection_report') {
            sqlsrv_query($conn,
                "INSERT INTO dbo.sync_applied_ops (operation_id, device_id, entity, result, processed_at)
                 VALUES (?,?,?,?,SYSDATETIME())",
                [$operation_id, $device_id, $entity, 'APPLIED']);
        }
    } catch (Throwable $e) {
        $results[] = ['operation_id' => $operation_id, 'status' => 'ERROR', 'error' => $e->getMessage()];
    }
}

json_out(['ok' => true, 'results' => $results]);
