# ============================================================
# install-node.ps1 - Konfigurasi node Inspeksi (VM Pusat / Pos)
#
# Jalankan sebagai Administrator DI DALAM VM, setelah:
#   - SQL Server + database InspeksiCentral siap
#   - Laragon + PHP sqlsrv aktif
#   - folder aplikasi sudah dicopy ke C:\laragon\www\inspeksi
#
# Contoh VM POS (ke-1 atau ke-2, bedakan NodeId):
#   powershell -ExecutionPolicy Bypass -File C:\laragon\www\inspeksi\deploy\install-node.ps1 `
#     -Role POS -NodeId node-pos1 -CentralApi "http://192.168.56.1/inspeksi/api"
#
# Contoh di HOST (node PUSAT, tidak perlu dipanggil karena host memakai
# node_config.php default):
#   powershell -ExecutionPolicy Bypass -File C:\laragon\www\inspeksi\deploy\install-node.ps1 `
#     -Role CENTRAL -SkipTask
# ============================================================

param(
    [ValidateSet('CENTRAL', 'POS')]
    [string]$Role = 'POS',

    # ID unik tiap node. Harus beda antar VM: node-pos1, node-pos2, ...
    [string]$NodeId = 'node-pos1',

    [string]$CentralApi = 'http://192.168.56.1/inspeksi/api',

    [string]$SitePath = 'C:\laragon\www\inspeksi',

    [string]$PhpExe = '',

    [int]$IntervalMinutes = 2,

    [switch]$SkipTask
)

$ErrorActionPreference = 'Stop'

function Say($msg) { Write-Host "[inspeksi] $msg" -ForegroundColor Cyan }
function Warn($msg) { Write-Host "[peringatan] $msg" -ForegroundColor Yellow }

# --- 0. Cek admin ---
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw 'Jalankan PowerShell sebagai Administrator.'
}

# --- 1. Cek folder aplikasi ---
if (-not (Test-Path (Join-Path $SitePath 'api\sync_agent.php'))) {
    throw "Aplikasi tidak ditemukan di $SitePath. Copy folder proyek dulu."
}

# --- 2. Cari PHP CLI ---
if (-not $PhpExe) {
    $cmd = Get-Command php.exe -ErrorAction SilentlyContinue
    if ($cmd) {
        $PhpExe = $cmd.Source
    } else {
        $dirs = Get-ChildItem 'C:\laragon\bin\php' -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending
        foreach ($d in $dirs) {
            $candidate = Join-Path $d.FullName 'php.exe'
            if (Test-Path $candidate) { $PhpExe = $candidate; break }
        }
    }
}
if (-not $PhpExe -or -not (Test-Path $PhpExe)) {
    throw 'php.exe tidak ditemukan. Isi parameter -PhpExe dengan path lengkap.'
}
Say "PHP CLI: $PhpExe"
& $PhpExe -v | Select-Object -First 1 | ForEach-Object { Say $_ }

$mods = & $PhpExe -m
if ($mods -notcontains 'sqlsrv') {
    Warn 'Ekstensi sqlsrv BELUM aktif di PHP ini. API dan agent tidak akan jalan.'
    Warn 'Lihat deploy/README-2VM.md bagian 5.'
}

# --- 3. Zona waktu & firewall ---
try {
    Set-TimeZone -Id 'SE Asia Standard Time'
    Say 'Zona waktu: SE Asia Standard Time'
} catch {
    Warn "Gagal set zona waktu: $($_.Exception.Message)"
}

$rules = @(
    @{ Name = 'SQL 1433'; Port = 1433 },
    @{ Name = 'HTTP 80';  Port = 80 }
)
foreach ($r in $rules) {
    if (-not (Get-NetFirewallRule -DisplayName $r.Name -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName $r.Name -Direction Inbound -Protocol TCP `
            -LocalPort $r.Port -Action Allow | Out-Null
        Say "Firewall: izin port $($r.Port) dibuat."
    }
}

# --- 4. Tulis node_config.php (tanpa BOM) ---
$roleLine = if ($Role -eq 'POS') {
@"
define('NODE_ROLE', 'POS');          // 'POS' | 'CENTRAL'
define('NODE_ID',   '$NodeId');

// Alamat API node pusat (tanpa garis miring di akhir)
define('CENTRAL_API', '$CentralApi');
"@
} else {
@"
define('NODE_ROLE', 'CENTRAL');      // 'POS' | 'CENTRAL'
define('NODE_ID',   'node-central');

// Alamat API node pusat (tidak dipakai di node pusat)
define('CENTRAL_API', '$CentralApi');
"@
}

$config = @"
<?php
// ============================================================
// node_config.php - dibuat otomatis oleh deploy/install-node.ps1
// Role: $Role
// ============================================================

$roleLine

// Samakan dengan API_KEY di api/config.php bila kunci diaktifkan.
define('NODE_API_KEY', '');

// Batas operasi per siklus push, dan batas percobaan ulang.
define('SYNC_BATCH', 50);
define('SYNC_MAX_RETRY', 8);
"@

$configPath = Join-Path $SitePath 'api\node_config.php'
if (Test-Path $configPath) {
    Copy-Item $configPath "$configPath.bak" -Force
    Say 'node_config.php lama dibackup ke node_config.php.bak'
}
[System.IO.File]::WriteAllText($configPath, $config, (New-Object System.Text.UTF8Encoding($false)))
Say "node_config.php ditulis: role=$Role, node=$NodeId, central=$CentralApi"

# --- 5. Pastikan folder upload & log ada ---
foreach ($d in @('api\uploads', 'api\logs')) {
    $p = Join-Path $SitePath $d
    if (-not (Test-Path $p)) { New-Item -ItemType Directory -Force $p | Out-Null }
}

# --- 6. Cek API lokal ---
$localApi = 'http://localhost/inspeksi/api'
try {
    $r = Invoke-RestMethod "$localApi/pull.php?since=0" -TimeoutSec 10
    if ($r.ok) { Say 'API lokal OK (pull.php merespons).' }
} catch {
    Warn "API lokal belum merespons: $($_.Exception.Message)"
    Warn 'Pastikan Laragon jalan dan dokumen root mengarah ke C:\laragon\www.'
}

# --- 7. Cek pusat ---
if ($Role -eq 'POS') {
    try {
        $c = Invoke-RestMethod "$CentralApi/node_status.php" -TimeoutSec 8
        if ($c.ok) { Say "Pusat terjangkau: role=$($c.role), node=$($c.node_id)" }
    } catch {
        Warn "Pusat belum terjangkau: $($_.Exception.Message)"
        Warn 'Normal bila VM pusat belum siap; agent akan mencoba lagi nanti.'
    }
}

# --- 8. Scheduled task (POS) ---
if ($Role -eq 'POS' -and -not $SkipTask) {
    $scriptPath = Join-Path $SitePath 'api\sync_agent.php'
    $action = New-ScheduledTaskAction -Execute $PhpExe `
        -Argument ('"' + $scriptPath + '"') `
        -WorkingDirectory (Join-Path $SitePath 'api')
    $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) `
        -RepetitionInterval (New-TimeSpan -Minutes $IntervalMinutes) `
        -RepetitionDuration (New-TimeSpan -Days 3650)
    try {
        Register-ScheduledTask -TaskName 'Inspeksi-Node-Sync' `
            -Action $action -Trigger $trigger `
            -User 'SYSTEM' -RunLevel Highest `
            -Description 'Sinkronisasi node POS ke pusat (Inspeksi Konstruksi)' `
            -Force | Out-Null
        Say "Scheduled Task 'Inspeksi-Node-Sync' aktif tiap $IntervalMinutes menit."
    } catch {
        Warn "Gagal membuat Scheduled Task: $($_.Exception.Message)"
        Warn 'Buat manual, lihat README bagian 9.2.'
    }

    Say 'Menjalankan agent sekali untuk uji...'
    & $PhpExe $scriptPath
} elseif ($Role -eq 'CENTRAL') {
    Say 'Node pusat: sync agent tidak dijadwalkan (memang tidak perlu).'
}

Say 'Selesai. Baca deploy/README-2VM.md bagian 10-11 untuk demo.'
