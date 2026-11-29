<?php
// ============================================================
// helpers.php - utilitas bersama (CORS, JSON, validasi)
// ============================================================
require_once __DIR__ . '/config.php';

function cors()
{
    header('Access-Control-Allow-Origin: *');
    header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
    header('Access-Control-Allow-Headers: Content-Type, X-API-Key');
    if (($_SERVER['REQUEST_METHOD'] ?? '') === 'OPTIONS') {
        http_response_code(204);
        exit;
    }
}

function json_out($data, $code = 200)
{
    http_response_code($code);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode($data, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

function fail($message, $code = 400)
{
    json_out(['ok' => false, 'error' => $message], $code);
}

function json_body()
{
    $raw = file_get_contents('php://input');
    $data = json_decode($raw, true);
    if (!is_array($data)) {
        fail('Body bukan JSON yang valid.');
    }
    return $data;
}

function check_api_key()
{
    if (API_KEY === '') return; // nonaktif
    $key = $_SERVER['HTTP_X_API_KEY'] ?? ($_GET['api_key'] ?? '');
    if ($key !== API_KEY) {
        fail('API key tidak valid.', 401);
    }
}
