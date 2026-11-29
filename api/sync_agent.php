<?php
// ============================================================
// sync_agent.php - Sinkronisasi NODE POS -> NODE PUSAT
//
// Dijalankan oleh Windows Task Scheduler (CLI), bukan browser:
//   php.exe sync_agent.php
//
// Alur tiap siklus:
//   1. PUSH  : node_outbox (PENDING/ERROR) -> CENTRAL_API/push.php
//   2. PULL  : CENTRAL_API/pull.php?since=token -> database lokal
//   3. Simpan token & status di node_state
//
// Aturan penting:
//   - Baris lokal yang masih PENDING/ERROR tidak pernah ditimpa pull.
//   - Perubahan hasil pull ditulis dengan SESSION_CONTEXT agent_apply=1
//     agar trigger outbox tidak merekamnya (mencegah looping).
//   - Operasi idempoten: op_id dipakai sebagai operation_id di server.
// ============================================================
declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    exit("sync_agent.php hanya boleh dijalankan dari CLI.\n");
}

require_once __DIR__ . '/helpers.php';
require_once __DIR__ . '/db.php';
require_once __DIR__ . '/node_config.php';

// ------------------------------------------------------------
// Log & lock
// ------------------------------------------------------------
$LOG_DIR  = __DIR__ . DIRECTORY_SEPARATOR . 'logs';
$LOG_FILE = $LOG_DIR . DIRECTORY_SEPARATOR . 'node_sync.log';
if (!is_dir($LOG_DIR)) @mkdir($LOG_DIR, 0777, true);
if (is_file($LOG_FILE) && filesize($LOG_FILE) > 2 * 1024 * 1024) {
    @rename($LOG_FILE, $LOG_FILE . '.old');
}

function nlog(string $msg): void
{
    global $LOG_FILE;
    $line = '[' . date('Y-m-d H:i:s') . '] ' . $msg . PHP_EOL;
    echo $line;
    @file_put_contents($LOG_FILE, $line, FILE_APPEND | LOCK_EX);
}

$lockPath = __DIR__ . DIRECTORY_SEPARATOR . 'sync_agent.lock';
$lockFp = @fopen($lockPath, 'c');
if ($lockFp === false || !flock($lockFp, LOCK_EX | LOCK_NB)) {
    nlog('Siklus sebelumnya masih berjalan, dilewati.');
    exit(0);
}

// ------------------------------------------------------------
// Util state
// ------------------------------------------------------------
function state_get($conn, string $key): ?string
{
    $s = sqlsrv_query($conn, "SELECT v FROM dbo.node_state WHERE k = ?", [$key]);
    if ($s && ($r = sqlsrv_fetch_array($s, SQLSRV_FETCH_ASSOC))) {
        return $r['v'];
    }
    return null;
}

function state_set($conn, string $key, ?string $val): void
{
    $u = sqlsrv_query($conn, "UPDATE dbo.node_state SET v = ?, updated_at = SYSDATETIME() WHERE k = ?", [$val, $key]);
    if ($u !== false && sqlsrv_rows_affected($u) > 0) return;
    sqlsrv_query($conn, "INSERT INTO dbo.node_state (k, v, updated_at) VALUES (?, ?, SYSDATETIME())", [$key, $val]);
}

// ------------------------------------------------------------
// HTTP helper (curl)
// ------------------------------------------------------------
function http_json(string $method, string $url, ?array $body = null, int $timeout = 30): array
{
    $ch = curl_init($url);
    $headers = ['Accept: application/json'];
    if (NODE_API_KEY !== '') $headers[] = 'X-API-Key: ' . NODE_API_KEY;
    if ($body !== null) $headers[] = 'Content-Type: application/json';

    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CUSTOMREQUEST  => $method,
        CURLOPT_CONNECTTIMEOUT => 5,
        CURLOPT_TIMEOUT        => $timeout,
        CURLOPT_HTTPHEADER     => $headers,
    ]);
    if ($body !== null) {
        curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($body, JSON_UNESCAPED_UNICODE));
    }

    $raw  = curl_exec($ch);
    $err  = curl_error($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    

    if ($raw === false || $err !== '') {
        return ['ok' => false, 'error' => $err !== '' ? $err : 'curl gagal'];
    }
    $data = json_decode((string)$raw, true);
    if (!is_array($data)) {
        return ['ok' => false, 'error' => 'Respons bukan JSON (HTTP ' . $code . ')'];
    }
    return $data;
}

function upload_photo_to_central(string $file, string $filename, string $photoId): array
{
    $ch = curl_init(CENTRAL_API . '/upload.php');
    $mime = function_exists('mime_content_type') ? (mime_content_type($file) ?: 'image/jpeg') : 'image/jpeg';
    $post = [
        'photo'    => new CURLFile($file, $mime, $filename),
        'photo_id' => $photoId,
        'filename' => $filename, // pertahankan nama agar URL sama di kedua node
    ];
    $headers = [];
    if (NODE_API_KEY !== '') $headers[] = 'X-API-Key: ' . NODE_API_KEY;
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_POST           => true,
        CURLOPT_POSTFIELDS     => $post,
        CURLOPT_CONNECTTIMEOUT => 5,
        CURLOPT_TIMEOUT        => 60,
        CURLOPT_HTTPHEADER     => $headers,
    ]);
    $raw = curl_exec($ch);
    $err = curl_error($ch);
    
    if ($raw === false || $err !== '') return ['ok' => false, 'error' => $err];
    $data = json_decode((string)$raw, true);
    return is_array($data) ? $data : ['ok' => false, 'error' => 'respons upload bukan JSON'];
}

// ------------------------------------------------------------
// Kolom yang boleh ditulis saat pull (harus sama dengan pull.php)
// ------------------------------------------------------------
$PULL_MAP = [
    'project' => [
        'pk' => 'project_id',
        'cols' => ['project_id','nama_project','lokasi','status','row_version','is_deleted'],
    ],
    'supervisor' => [
        'pk' => 'supervisor_id',
        'cols' => ['supervisor_id','nama','no_hp','project_id','row_version','is_deleted'],
    ],
    'zona' => [
        'pk' => 'zona_id',
        'cols' => ['zona_id','project_id','kode','nama','deskripsi','row_version','is_deleted'],
    ],
    'item_pekerjaan' => [
        'pk' => 'item_id',
        'cols' => ['item_id','kode','nama','kategori','satuan','row_version','is_deleted'],
    ],
    'checklist_item' => [
        'pk' => 'checklist_item_id',
        'cols' => ['checklist_item_id','kategori','kode','pertanyaan','urutan','aktif','row_version','is_deleted'],
    ],
    'inspection_report' => [
        'pk' => 'report_id',
        'cols' => ['report_id','project_id','supervisor_id','jenis_inspeksi','lokasi_tiang','catatan','hasil','inspected_at','status','row_version','is_deleted'],
    ],
    'inspection_detail' => [
        'pk' => 'detail_id',
        'cols' => ['detail_id','report_id','item_id','zona_id','uraian','volume','satuan','tingkat','tindakan','target_selesai','status_tindak','is_deleted'],
    ],
    'safety_checklist' => [
        'pk' => 'checklist_id',
        'cols' => ['checklist_id','report_id','item_kode','jawaban','catatan','is_deleted'],
    ],
    'photo' => [
        'pk' => 'photo_id',
        'cols' => ['photo_id','report_id','remote_url','keterangan','taken_at','is_deleted'],
    ],
    'pile_location' => [
        'pk' => 'pile_id',
        'cols' => ['pile_id','report_id','project_id','kode_tiang','koordinat','elevasi','kondisi','is_deleted'],
    ],
];

// ------------------------------------------------------------
// PUSH
// ------------------------------------------------------------
function push_outbox($conn, float &$t0): array
{
    $stats = ['sent' => 0, 'conflict' => 0, 'error' => 0, 'skipped' => 0];

    $sql = "SELECT TOP (" . (int)SYNC_BATCH . ") op_seq, op_id, entity, op_type, record_id,
                   base_version, payload, retry_count
            FROM dbo.node_outbox
            WHERE status IN ('PENDING','ERROR') AND retry_count < ?
            ORDER BY CASE WHEN entity = 'inspection_report' THEN 0 ELSE 1 END, op_seq";
    $stmt = sqlsrv_query($conn, $sql, [SYNC_MAX_RETRY]);
    if ($stmt === false) {
        nlog('PUSH: gagal membaca outbox: ' . db_err());
        return $stats;
    }

    $rows = [];
    while ($r = sqlsrv_fetch_array($stmt, SQLSRV_FETCH_ASSOC)) $rows[] = $r;
    if (!$rows) return $stats;

    $operations = [];
    $byOpId = [];
    foreach ($rows as $r) {
        $payload = json_decode((string)$r['payload'], true);
        if (!is_array($payload)) $payload = [];
        $opId = (string)$r['op_id'];

        // Foto: kirim file fisik dulu, nama file dipertahankan.
        if ($r['entity'] === 'photo' && strtoupper((string)$r['op_type']) !== 'DELETE') {
            $url = (string)($payload['remote_url'] ?? '');
            if ($url === '') {
                node_bump_retry($conn, $opId, 'remote_url foto kosong');
                $stats['skipped']++;
                continue;
            }
            $file = __DIR__ . DIRECTORY_SEPARATOR . str_replace(['/', '\\'], DIRECTORY_SEPARATOR, ltrim($url, '/\\'));
            if (!is_file($file)) {
                node_bump_retry($conn, $opId, 'file foto tidak ditemukan: ' . basename($url));
                $stats['skipped']++;
                continue;
            }
            $up = upload_photo_to_central($file, basename($file), (string)$r['record_id']);
            if (!($up['ok'] ?? false)) {
                node_bump_retry($conn, $opId, 'upload foto gagal: ' . ($up['error'] ?? 'unknown'));
                $stats['skipped']++;
                continue;
            }
        }

        $operations[] = [
            'operation_id' => $opId,
            'entity'       => (string)$r['entity'],
            'op_type'      => strtoupper((string)$r['op_type']),
            'record_id'    => (string)$r['record_id'],
            'base_version' => (int)$r['base_version'],
            'payload'      => $payload,
        ];
        $byOpId[$opId] = $r;
    }

    if (!$operations) return $stats;

    $res = http_json('POST', CENTRAL_API . '/push.php', [
        'device_id'  => NODE_ID,
        'operations' => $operations,
    ], 60);

    if (!($res['ok'] ?? false)) {
        nlog('PUSH: central tidak bisa dihubungi / menolak: ' . ($res['error'] ?? 'unknown'));
        return $stats;
    }

    $seen = [];
    foreach (($res['results'] ?? []) as $r) {
        $opId = (string)($r['operation_id'] ?? '');
        if (!isset($byOpId[$opId])) continue;
        $seen[$opId] = true;
        $status = strtoupper((string)($r['status'] ?? ''));

        if (in_array($status, ['APPLIED', 'DUPLICATE', 'IGNORED'], true)) {
            sqlsrv_query($conn,
                "UPDATE dbo.node_outbox SET status='SENT', sent_at=SYSDATETIME(), last_error=NULL WHERE op_id=?",
                [$opId]);
            $stats['sent']++;
        } elseif ($status === 'CONFLICT') {
            $resolution = (string)($r['resolution'] ?? 'MANUAL_REVIEW');
            $serverVer  = isset($r['new_version']) ? (int)$r['new_version'] : null;

            // CLIENT_WINS / SERVER_WINS sudah diputuskan otomatis oleh pusat:
            // tandai RESOLVED agar pull berikutnya menyelaraskan baris lokal.
            // MANUAL_REVIEW menunggu manajer; baris lokal tidak boleh ditimpa.
            $newStatus = in_array($resolution, ['CLIENT_WINS', 'SERVER_WINS'], true)
                ? 'RESOLVED' : 'CONFLICT';

            sqlsrv_query($conn,
                "UPDATE dbo.node_outbox
                 SET status=?, server_version=?, sent_at=SYSDATETIME(), last_error=?
                 WHERE op_id=?",
                [$newStatus, $serverVer, 'konflik di pusat: ' . $resolution, $opId]);
            $stats['conflict']++;
        } else {
            node_bump_retry($conn, $opId, (string)($r['error'] ?? $status));
            $stats['error']++;
        }
    }

    // Operasi yang tidak dibalas server -> coba lagi nanti.
    foreach ($byOpId as $opId => $r) {
        if (!isset($seen[$opId])) {
            node_bump_retry($conn, $opId, 'tidak ada balasan dari server');
            $stats['error']++;
        }
    }

    return $stats;
}

function node_bump_retry($conn, string $opId, string $err): void
{
    sqlsrv_query($conn,
        "UPDATE dbo.node_outbox
         SET retry_count = retry_count + 1, status='ERROR', last_error=?
         WHERE op_id = ?",
        [mb_substr($err, 0, 390), $opId]);
}

// ------------------------------------------------------------
// PULL
// ------------------------------------------------------------
function apply_row($conn, string $table, array $meta, array $row): string
{
    $pk = $meta['pk'];
    $pkVal = $row[$pk] ?? null;
    if ($pkVal === null || $pkVal === '') return 'skip';

    // Jangan timpa perubahan lokal yang belum terkirim, dan jangan buka
    // konflik MANUAL_REVIEW sebelum manajer memutuskan. Konflik dianggap
    // selesai bila versi baris dari pusat sudah lebih tinggi dari versi
    // server saat konflik terdeteksi.
    $q = sqlsrv_query($conn,
        "SELECT status, server_version FROM dbo.node_outbox
         WHERE record_id = ? AND status IN ('PENDING','ERROR','CONFLICT')",
        [$pkVal]);
    if ($q) {
        while ($o = sqlsrv_fetch_array($q, SQLSRV_FETCH_ASSOC)) {
            if (in_array($o['status'], ['PENDING', 'ERROR'], true)) return 'pending';
            if ($o['status'] === 'CONFLICT') {
                $sv = $o['server_version'] !== null ? (int)$o['server_version'] : 0;
                $rv = isset($row['row_version']) ? (int)$row['row_version'] : PHP_INT_MAX;
                if ($rv <= $sv) return 'conflict-wait';
            }
        }
    }

    $cols = $meta['cols'];
    $chk = sqlsrv_query($conn, "SELECT 1 FROM dbo.$table WHERE $pk = ?", [$pkVal]);
    $exists = ($chk && sqlsrv_fetch($chk));

    $params = [];
    foreach ($cols as $c) $params[] = $row[$c] ?? null;

    if ($exists) {
        $set = implode(', ', array_map(fn($c) => "$c = ?", $cols));
        $params[] = $pkVal;
        $stmt = sqlsrv_query($conn, "UPDATE dbo.$table SET $set WHERE $pk = ?", $params);
    } else {
        $place = implode(',', array_fill(0, count($cols), '?'));
        $stmt = sqlsrv_query($conn,
            "INSERT INTO dbo.$table (" . implode(',', $cols) . ") VALUES ($place)", $params);
    }

    if ($stmt === false) {
        throw new RuntimeException("apply $table gagal: " . db_err());
    }

    // Baris ini sudah berubah di pusat -> konflik lama dianggap selesai.
    sqlsrv_query($conn,
        "UPDATE dbo.node_outbox SET status='RESOLVED', sent_at=SYSDATETIME()
         WHERE record_id = ? AND status='CONFLICT'", [$pkVal]);

    return $exists ? 'updated' : 'inserted';
}

function pull_changes($conn, array $map): array
{
    $stats = ['applied' => 0, 'pending' => 0];
    $token = state_get($conn, 'last_pull_token') ?: '0';

    $res = http_json('GET', CENTRAL_API . '/pull.php?since=' . urlencode($token), null, 60);
    if (!($res['ok'] ?? false)) {
        nlog('PULL: gagal: ' . ($res['error'] ?? 'unknown'));
        return $stats;
    }

    sqlsrv_query($conn, "EXEC sys.sp_set_session_context @key=N'agent_apply', @value=1;");
    try {
        foreach ($map as $table => $meta) {
            foreach (($res[$table] ?? []) as $row) {
                $r = apply_row($conn, $table, $meta, $row);
                if ($r === 'pending' || $r === 'conflict-wait') $stats['pending']++;
                elseif ($r !== 'skip') $stats['applied']++;
            }
        }
        $newToken = (string)($res['new_token'] ?? '');
        if ($newToken !== '') state_set($conn, 'last_pull_token', $newToken);
    } finally {
        sqlsrv_query($conn, "EXEC sys.sp_set_session_context @key=N'agent_apply', @value=0;");
    }

    return $stats;
}

// ------------------------------------------------------------
// MAIN
// ------------------------------------------------------------
if (NODE_ROLE !== 'POS') {
    nlog('Role node = ' . NODE_ROLE . '. Agent tidak melakukan sinkronisasi.');
    exit(0);
}

$t0 = microtime(true);
try {
    $conn = db();

    // Cek pusat dulu agar tidak membakar retry saat jaringan mati.
    $ping = http_json('GET', CENTRAL_API . '/node_status.php', null, 8);
    if (!($ping['ok'] ?? false)) {
        nlog('Pusat tidak terjangkau (' . CENTRAL_API . '). Siklus dilewati.');
        state_set($conn, 'last_error', 'pusat tidak terjangkau');
        exit(0);
    }

    $push = push_outbox($conn, $t0);
    $pull = pull_changes($conn, $PULL_MAP);

    state_set($conn, 'last_sync_at', date('Y-m-d H:i:s'));
    state_set($conn, 'last_error', null);

    nlog(sprintf(
        'OK push(sent=%d conflict=%d error=%d skip=%d) pull(applied=%d pending=%d) %.2fs',
        $push['sent'], $push['conflict'], $push['error'], $push['skipped'],
        $pull['applied'], $pull['pending'], microtime(true) - $t0
    ));
} catch (Throwable $e) {
    nlog('FATAL: ' . $e->getMessage());
    try { if (isset($conn)) state_set($conn, 'last_error', $e->getMessage()); } catch (Throwable $x) {}
    exit(1);
} finally {
    flock($lockFp, LOCK_UN);
    fclose($lockFp);
}
