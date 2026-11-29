<?php
// ============================================================
// node_config.php - Identitas node & tujuan sinkronisasi
//
// TOPOLOGI TUGAS INI:
//   HOST (PC asli, 192.168.56.1)     = KANTOR PUSAT  -> NODE_ROLE 'CENTRAL'
//   VM 1  (192.168.56.101, VM-POS1)  = SITE 1        -> POS, id 'node-pos1'
//   VM 2  (192.168.56.102, VM-POS2)  = SITE 2        -> POS, id 'node-pos2'
//
// Isi file ini BERBEDA di tiap node. Jangan tertukar.
// ============================================================

// --- node PUSAT (PC asli / host) ---
define('NODE_ROLE', 'CENTRAL');      // 'POS' | 'CENTRAL'
define('NODE_ID',   'node-central');

// Alamat API pusat (tanpa garis miring di akhir). Dipakai agent di node POS.
define('CENTRAL_API', 'http://192.168.56.1/inspeksi/api');

// Samakan dengan API_KEY di api/config.php bila kunci diaktifkan.
define('NODE_API_KEY', '');

// Batas operasi per siklus push, dan batas percobaan ulang.
define('SYNC_BATCH', 50);
define('SYNC_MAX_RETRY', 8);
