<?php
// ============================================================
// db.php - koneksi ke SQL Server 2019 via ekstensi sqlsrv
//
// PRASYARAT: PHP harus punya ekstensi "sqlsrv" (Microsoft
// Drivers for PHP for SQL Server). Lihat README bagian instalasi.
// ============================================================
require_once __DIR__ . '/config.php';

function db()
{
    static $conn = null;
    if ($conn !== null) return $conn;

    if (!function_exists('sqlsrv_connect')) {
        http_response_code(500);
        header('Content-Type: application/json');
        echo json_encode([
            'ok' => false,
            'error' => 'Ekstensi sqlsrv belum aktif. Install Microsoft Drivers for PHP for SQL Server.'
        ]);
        exit;
    }

    $info = [
        'Driver'   => 'ODBC Driver 18 for SQL Server',
        'Database' => DB_DATABASE,
        'UID'      => DB_USER,
        'PWD'      => DB_PASSWORD,
        'CharacterSet' => 'UTF-8',
        'TrustServerCertificate' => true,
        'Encrypt'  => false,
    ];

    $conn = sqlsrv_connect(DB_SERVER, $info);
    if ($conn === false) {
        http_response_code(500);
        header('Content-Type: application/json');
        echo json_encode([
            'ok' => false,
            'error' => 'Gagal konek SQL Server.',
            'detail' => sqlsrv_errors()
        ]);
        exit;
    }
    return $conn;
}

function db_err()
{
    $e = sqlsrv_errors();
    if (!$e) return 'unknown';
    $out = [];
    foreach ($e as $x) $out[] = $x['message'];
    return implode(' | ', $out);
}
