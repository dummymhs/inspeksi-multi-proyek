<?php
// ============================================================
// node_status.php - status sinkronisasi node (dibaca PWA)
//
// GET /api/node_status.php
// {
//   ok:true, role:"POS", node_id:"node-pos",
//   outbox:{PENDING:2,SENT:10,CONFLICT:1},
//   last_pull_token:"...", last_sync_at:"...", last_error:null,
//   central_reachable:true
// }
// ============================================================
require_once __DIR__ . '/helpers.php';
require_once __DIR__ . '/db.php';
require_once __DIR__ . '/node_config.php';
cors();
check_api_key();

$out = [
    'ok'                => true,
    'role'              => NODE_ROLE,
    'node_id'           => NODE_ID,
    'central_api'       => NODE_ROLE === 'POS' ? CENTRAL_API : null,
    'central_reachable' => null,
    'outbox'            => new stdClass(),
    'last_pull_token'   => null,
    'last_sync_at'      => null,
    'last_error'        => null,
];

if (NODE_ROLE === 'POS') {
    $conn = db();

    // cek langsung: apakah node pusat terjangkau saat ini?
    $centralOk = null;
    if (defined('CENTRAL_API') && CENTRAL_API && function_exists('curl_init')) {
        $ch = curl_init(CENTRAL_API . '/node_status.php');
        curl_setopt_array($ch, [
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_FOLLOWLOCATION => true,
            CURLOPT_CONNECTTIMEOUT_MS => 2500,
            CURLOPT_TIMEOUT_MS        => 3500,
        ]);
        $body = curl_exec($ch);
        $code = curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
        curl_close($ch);
        $centralOk = ($body !== false && $code >= 200 && $code < 300);
    }

    $hasOutbox = sqlsrv_query($conn, "SELECT 1 FROM sys.objects WHERE object_id = OBJECT_ID('dbo.node_outbox') AND type = 'U'");
    if ($hasOutbox && sqlsrv_fetch($hasOutbox)) {
        $s = sqlsrv_query($conn, "SELECT status, COUNT(*) AS c FROM dbo.node_outbox GROUP BY status");
        $counts = [];
        if ($s) {
            while ($r = sqlsrv_fetch_array($s, SQLSRV_FETCH_ASSOC)) {
                $counts[$r['status']] = (int)$r['c'];
            }
        }
        $out['outbox'] = $counts ?: new stdClass();
    }

    $s = sqlsrv_query($conn, "SELECT k, v FROM dbo.node_state WHERE k IN ('last_pull_token','last_sync_at','last_error')");
    if ($s) {
        while ($r = sqlsrv_fetch_array($s, SQLSRV_FETCH_ASSOC)) {
            $out[$r['k']] = $r['v'];
        }
    }

    $out['central_reachable'] = $centralOk;
}

json_out($out);
