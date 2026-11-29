<?php
// ============================================================
// upload.php - upload foto dari PWA
// POST multipart/form-data:
//   field "photo"    : file gambar
//   field "photo_id" : UUID (opsional, untuk penamaan)
//
// Balasan: { ok:true, remote_url:"uploads/xxxx.jpg" }
// ============================================================
require_once __DIR__ . '/helpers.php';
cors();
check_api_key();

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('Gunakan POST.', 405);
if (!isset($_FILES['photo'])) fail('File foto tidak ditemukan (field: photo).');

$file = $_FILES['photo'];
if ($file['error'] !== UPLOAD_ERR_OK) fail('Upload gagal (kode ' . $file['error'] . ').');

$allowed = ['image/jpeg' => 'jpg', 'image/png' => 'png', 'image/webp' => 'webp'];
$finfo = finfo_open(FILEINFO_MIME_TYPE);
$mime  = finfo_file($finfo, $file['tmp_name']);
if (!isset($allowed[$mime])) fail('Tipe file tidak diizinkan: ' . $mime);

if (!is_dir(UPLOAD_DIR)) @mkdir(UPLOAD_DIR, 0777, true);

$photoId = preg_replace('/[^a-zA-Z0-9\-]/', '', $_POST['photo_id'] ?? '');
if ($photoId === '') $photoId = bin2hex(random_bytes(8));
$name = $photoId . '_' . time() . '.' . $allowed[$mime];

// Sync agent antar-node mengirim "filename" agar nama file (dan URL)
// identik di node POS dan PUSAT. Klien PWA tidak mengirim field ini.
$forced = basename(str_replace('\\', '/', $_POST['filename'] ?? ''));
if ($forced !== '' && preg_match('/^[a-zA-Z0-9._-]{1,120}$/', $forced)) {
    $forcedExt = strtolower(pathinfo($forced, PATHINFO_EXTENSION));
    if ($forcedExt === $allowed[$mime]) $name = $forced;
}
$dest = UPLOAD_DIR . DIRECTORY_SEPARATOR . $name;

if (!move_uploaded_file($file['tmp_name'], $dest)) fail('Gagal menyimpan file.', 500);

json_out(['ok' => true, 'remote_url' => UPLOAD_URL . '/' . $name]);
