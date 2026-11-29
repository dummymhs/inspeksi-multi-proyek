<?php
// ============================================================
// config.php - Konfigurasi backend Sync API
// Sistem Inspeksi Proyek Konstruksi
// ============================================================

// --- Koneksi SQL Server 2019 (VM Windows Server) ---
// Jika Laragon jalan di HOST dan SQL Server di VM:
//   gunakan IP Host-Only VM, mis. 192.168.56.101
// Jika SQL Server satu mesin dengan Laragon:
//   gunakan 127.0.0.1\SQLEXPRESS atau localhost,1433
define('DB_SERVER',   'localhost');        // SQL Server di PC yang sama
define('DB_DATABASE', 'InspeksiCentral');
define('DB_USER',     'sa');
define('DB_PASSWORD', 'Sa2019!');          // ganti sesuai password sa

// --- Upload foto ---
define('UPLOAD_DIR', __DIR__ . DIRECTORY_SEPARATOR . 'uploads');
define('UPLOAD_URL', 'uploads');            // relatif terhadap /api

// --- Keamanan sederhana (opsional) ---
// Set API key bila ingin menolak request tanpa kunci. Kosongkan utk nonaktif.
define('API_KEY', '');                       // mis. 'konstruksi-2026'
