// ============================================================
// app.js - Logika UI PWA (8 halaman, router hash sederhana)
// ------------------------------------------------------------
// CATATAN: berkas ini hanya diubah pada bagian PRESENTASI
// (markup/kelas CSS yang di-render). Seluruh alur data,
// event handler, selector, dan perilaku sinkronisasi TIDAK
// diubah sama sekali.
// ============================================================
const $  = (id) => document.getElementById(id);
const $$ = (sel) => Array.from(document.querySelectorAll(sel));

function esc(s) {
  return String(s == null ? '' : s)
    .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
}
// Normalisasi flag is_deleted (bisa 1/0, '1'/'0', true/false) -> boolean
function normDeleted(v) { return v === true || v === 1 || v === '1'; }
function toast(msg) {
  const t = $('toast');
  t.textContent = msg; t.classList.add('show');
  clearTimeout(t._t);
  t._t = setTimeout(() => t.classList.remove('show'), 2600);
}
function fmtDT(v) {
  if (!v) return '-';
  const d = new Date(v);
  return isNaN(d) ? String(v) : d.toLocaleString('id-ID');
}
function badge(state) {
  return `<span class="badge ${esc(state)}">${esc(state || '?')}</span>`;
}

// ---------- Helper presentasi (ikon & state kosong) ----------
function ico(name, extra) {
  return `<svg class="ic ${extra || ''}" aria-hidden="true"><use href="#${name}"/></svg>`;
}
function rowEmpty(cols, icon, title, sub) {
  return `<tr><td colspan="${cols}">
    <div class="empty">${ico(icon)}<strong>${title}</strong>${sub ? `<span>${sub}</span>` : ''}</div>
  </td></tr>`;
}
function blockEmpty(icon, title, sub) {
  return `<div class="empty">${ico(icon)}<strong>${title}</strong>${sub ? `<span>${sub}</span>` : ''}</div>`;
}
// Menulis teks ke span di dalam pill tanpa menghapus ikon di dalamnya.
function pillText(el, text) {
  if (!el) return;
  const s = el.querySelector('[data-pill-text]');
  if (s) s.textContent = text; else el.textContent = text;
}

// ---------- Service Worker ----------
if ('serviceWorker' in navigator) {
  window.addEventListener('load', () => {
    navigator.serviceWorker.register('sw.js').catch((e) => console.warn('SW gagal:', e));
  });
}

// ---------- Status jaringan ----------
// "Online" ditentukan dengan MENGECEK API, bukan navigator.onLine.
// (Di VM, adapter host-only tetap "tersambung" walau internet NAT mati,
//  sehingga navigator.onLine bisa true padahal internet putus.)
let _netOk = null;   // true = API site terjangkau, false = tidak, null = belum dicek

async function updateNet() {
  let ok = false;
  let center = null;   // null = bukan node POS / tidak diketahui
  try {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 3500);
    const res = await fetch(`${API_BASE}/node_status.php`, { signal: ctrl.signal, cache: 'no-store' });
    clearTimeout(timer);
    if (res.ok) {
      const s = await res.json();
      ok = !!s.ok;
      if (s.role === 'POS') center = !!s.central_reachable;
    }
  } catch (e) {
    ok = false;
  }
  _netOk = ok;

  const el = $('netState');
  pillText(el, ok ? 'ONLINE' : 'OFFLINE');
  el.title = ok ? 'API site terjangkau' : 'API site tidak terjangkau (mode offline)';
  el.className = 'pill ' + (ok ? 'ok' : 'off');
  const useNet = el.querySelector('use');
  if (useNet) useNet.setAttribute('href', ok ? '#i-wifi' : '#i-wifi-off');

  const ce = $('centState');
  if (ce) {
    if (ok && center !== null) {
      ce.hidden = false;
      ce.textContent = center ? 'PUSAT: OK' : 'PUSAT: PUTUS';
      ce.className = 'pill ' + (center ? 'ok' : 'off');
      ce.title = center
        ? 'Internet site OK — node pusat terjangkau'
        : 'Internet site putus — perubahan mengantre di node_outbox, terkirim otomatis saat internet kembali';
    } else {
      ce.hidden = true;
    }
  }

  if (ok) queueAutoSync();
  await refreshStatus();
}
window.addEventListener('online', updateNet);
window.addEventListener('offline', updateNet);
setInterval(updateNet, 20000);   // cek berkala tiap 20 detik

function netOk() {
  // null dianggap aman (biar sync tetap dicoba saat baru buka halaman)
  return _netOk !== false;
}

let _autoSyncTimer = null;
function queueAutoSync() {
  clearTimeout(_autoSyncTimer);
  _autoSyncTimer = setTimeout(async () => {
    if (await isNetOk()) await doSync(true);
  }, 1500);
}
async function isNetOk() {
  if (_netOk === null) await updateNet();
  return _netOk === true;
}

// ---------- Router ----------
let currentRoute = 'dashboard';
const ROUTES = {
  dashboard:  renderDashboard,
  inspeksi:   renderInspeksi,
  laporan:    renderLaporan,
  proyek:     renderProyek,
  tiang:      renderTiang,
  galeri:     renderGaleri,
  konflik:    renderKonflik,
  pengaturan: renderPengaturan,
};

async function navigate(route) {
  if (!ROUTES[route]) route = 'dashboard';
  currentRoute = route;
  $$('.view').forEach((v) => v.classList.remove('active'));
  const view = $('view-' + route);
  if (view) view.classList.add('active');
  $$('#tabs button').forEach((b) => b.classList.toggle('active', b.dataset.route === route));
  if (location.hash.slice(1) !== route) location.hash = route;
  await ROUTES[route]();
}

// ---------- Helper form ----------
function fillSelect(el, items, valueKey, labelFn, opts = {}) {
  if (!el) return;
  const prev = opts.selected != null ? opts.selected : el.value;
  el.innerHTML = '';
  if (opts.placeholder) {
    const o = document.createElement('option');
    o.value = ''; o.textContent = opts.placeholder;
    el.appendChild(o);
  }
  for (const it of items || []) {
    const o = document.createElement('option');
    o.value = it[valueKey];
    o.textContent = labelFn(it);
    el.appendChild(o);
  }
  if (prev && el.querySelector(`option[value="${CSS.escape(prev)}"]`)) el.value = prev;
  else if (opts.defaultFirst && el.options.length) el.selectedIndex = 0;
}

// ============================================================
// 1. DASHBOARD
// ============================================================
async function renderDashboard() {
  const all       = await IDB.all('inspection_report');
  const reports   = all.filter((r) => !normDeleted(r.is_deleted)); // jangan hitung baris terhapus (tombstone)
  const pending   = await Sync.pendingCount();
  const conflicts = await IDB.count('conflict_local');
  const piles     = (await IDB.all('pile_location')).filter((r) => !normDeleted(r.is_deleted)).length;
  const photos    = (await IDB.all('photo')).filter((r) => !normDeleted(r.is_deleted)).length;
  const details   = (await IDB.all('inspection_detail')).filter((r) => !normDeleted(r.is_deleted)).length;
  const synced    = reports.filter((r) => r.sync_state === 'SYNCED').length;

  $('statGrid').innerHTML = `
    <div class="stat">
      <div class="stat-ico">${ico('i-file-text')}</div>
      <div class="stat-body"><div class="n">${reports.length}</div><div class="l">Laporan</div></div>
    </div>
    <div class="stat ${pending ? 'warn' : ''}">
      <div class="stat-ico ${pending ? 'is-warn' : 'is-slate'}">${ico('i-inbox')}</div>
      <div class="stat-body"><div class="n">${pending}</div><div class="l">Menunggu kirim</div></div>
    </div>
    <div class="stat">
      <div class="stat-ico">${ico('i-check')}</div>
      <div class="stat-body"><div class="n">${synced}</div><div class="l">Tersinkron</div></div>
    </div>
    <div class="stat ${conflicts ? 'danger' : ''}">
      <div class="stat-ico ${conflicts ? 'is-danger' : 'is-slate'}">${ico('i-alert')}</div>
      <div class="stat-body"><div class="n">${conflicts}</div><div class="l">Konflik</div></div>
    </div>
    <div class="stat">
      <div class="stat-ico is-info">${ico('i-layers')}</div>
      <div class="stat-body"><div class="n">${details}</div><div class="l">Temuan</div></div>
    </div>
    <div class="stat">
      <div class="stat-ico is-info">${ico('i-map-pin')}</div>
      <div class="stat-body"><div class="n">${piles}</div><div class="l">Tiang</div></div>
    </div>
    <div class="stat">
      <div class="stat-ico is-slate">${ico('i-camera')}</div>
      <div class="stat-body"><div class="n">${photos}</div><div class="l">Foto</div></div>
    </div>`;

  const tbody = $('dashRecent');
  const rec = reports.slice().sort((a, b) => (b.updated_at || '').localeCompare(a.updated_at || '')).slice(0, 5);
  if (!rec.length) {
    tbody.innerHTML = rowEmpty(4, 'i-file-text', 'Belum ada laporan', 'Mulai inspeksi baru untuk melihat ringkasannya di sini.');
    return;
  }
  tbody.innerHTML = rec.map((r) => `
    <tr>
      <td>${esc(r.lokasi_tiang || '-')}</td>
      <td class="hasil-${esc(r.hasil)}">${esc(r.hasil || '-')}</td>
      <td>${badge(r.sync_state)}</td>
      <td style="text-align:right"><button class="btn-link" data-open="${esc(r.report_id)}">${ico('i-eye')}Detail</button></td>
    </tr>`).join('');
  tbody.querySelectorAll('[data-open]').forEach((b) => (b.onclick = () => openReportModal(b.dataset.open)));
}

// ============================================================
// 2. INSPEKSI
// ============================================================
let _detailSeq = 0;

async function renderInspeksi() {
  const sups   = await IDB.all('supervisor');
  const projs  = await IDB.all('project');
  const zonas  = await IDB.all('zona');

  fillSelect($('fSupervisor'), sups, 'supervisor_id', (s) => s.nama, {
    placeholder: sups.length ? undefined : '(belum ada - Sinkronkan)', selected: await IDB.meta('supervisor_id'),
  });
  $('fSupervisor').onchange = () => IDB.meta('supervisor_id', $('fSupervisor').value);

  fillSelect($('fProject'), projs, 'project_id', (p) => p.nama_project, { defaultFirst: true });
  const fillZona = () => {
    const pid = $('fProject').value;
    const z = zonas.filter((x) => !x.is_deleted && (!pid || x.project_id === pid));
    fillSelect($('fZona'), z, 'zona_id', (x) => `${x.kode} - ${x.nama || ''}`, { placeholder: '(tanpa zona)' });
  };
  $('fProject').onchange = fillZona;

  await buildChecklist();
  $('fDetails').innerHTML = '';
  _detailSeq = 0;
  addDetailRow();
  fillZona();
}

async function buildChecklist() {
  const box = $('fChecklist');
  const items = (await IDB.all('checklist_item'))
    .filter((c) => !c.is_deleted && c.aktif !== 0)
    .sort((a, b) => (a.kategori || '').localeCompare(b.kategori || '') || (a.urutan || 0) - (b.urutan || 0));
  if (!items.length) {
    box.innerHTML = blockEmpty('i-check', 'Master checklist kosong', 'Jalankan Sinkronkan untuk menarik daftar checklist dari server.');
    return;
  }
  box.innerHTML = '';
  let lastKat = null;
  items.forEach((it) => {
    if (it.kategori !== lastKat) {
      lastKat = it.kategori;
      const h = document.createElement('div');
      h.className = 'chk-group';
      h.innerHTML = esc(it.kategori || 'UMUM');
      box.appendChild(h);
    }
    const row = document.createElement('div');
    row.className = 'chk-row';
    row.innerHTML = `<span class="lbl">${esc(it.kode)} - ${esc(it.pertanyaan)}</span>
      <select data-k="${esc(it.kode)}">
        <option value="YA">YA</option><option value="TIDAK">TIDAK</option><option value="NA">N/A</option>
      </select>`;
    box.appendChild(row);
  });
}

async function addDetailRow() {
  const items = (await IDB.all('item_pekerjaan')).filter((i) => !i.is_deleted);
  const zonas = (await IDB.all('zona')).filter((z) => !z.is_deleted);
  const id = 'd' + (++_detailSeq);
  const row = document.createElement('div');
  row.className = 'detail-row';
  row.dataset.id = id;
  row.innerHTML = `
    <button class="btn-link del" data-del="${id}" type="button">${ico('i-trash')}Hapus</button>
    <div class="detail-row-head"><span class="dot"></span>Temuan #${_detailSeq}</div>
    <div class="row">
      <div class="field"><label>Item Pekerjaan</label>
        <select class="d-item">
          <option value="">(pilih)</option>
          ${items.map((i) => `<option value="${esc(i.item_id)}" data-satuan="${esc(i.satuan || '')}">${esc(i.kode)} - ${esc(i.nama)}</option>`).join('')}
        </select></div>
      <div class="field"><label>Zona</label>
        <select class="d-zona">
          <option value="">(tanpa zona)</option>
          ${zonas.map((z) => `<option value="${esc(z.zona_id)}">${esc(z.kode)} - ${esc(z.nama || '')}</option>`).join('')}
        </select></div>
    </div>
    <div class="row">
      <div class="field"><label>Tingkat</label>
        <select class="d-tingkat"><option>RINGAN</option><option selected>SEDANG</option><option>BERAT</option></select></div>
      <div class="field"><label>Volume</label><input class="d-volume" type="number" step="any" placeholder="0"></div>
      <div class="field"><label>Satuan</label><input class="d-satuan" placeholder="m3"></div>
    </div>
    <div class="field"><label>Uraian Temuan</label>
      <textarea class="d-uraian" placeholder="Deskripsi temuan pada item ini..."></textarea></div>
    <div class="field"><label>Tindakan Perbaikan</label>
      <textarea class="d-tindakan" placeholder="Rencana/koreksi..."></textarea></div>
    <div class="row">
      <div class="field"><label>Target Selesai</label><input class="d-target" type="date"></div>
      <div class="field"><label>Status Tindak</label>
        <select class="d-status"><option>TERBUKA</option><option>PROSES</option><option>SELESAI</option></select></div>
    </div>`;
  $('fDetails').appendChild(row);

  const sel = row.querySelector('.d-item');
  sel.onchange = () => {
    const opt = sel.options[sel.selectedIndex];
    row.querySelector('.d-satuan').value = opt ? (opt.dataset.satuan || '') : '';
  };
  row.querySelector('[data-del]').onclick = () => {
    row.remove();
    if (!$('fDetails').children.length) addDetailRow();
  };
}

async function saveInspection() {
  const supervisor_id = $('fSupervisor').value;
  if (!supervisor_id) { toast('Pilih pengawas dulu (butuh data supervisor).'); return; }
  const project_id = $('fProject').value || null;
  if (!project_id) { toast('Pilih proyek dulu.'); return; }

  const nowISO = new Date().toISOString();
  const report_id = Sync.uuid();
  const tiang = $('fTiang').value.trim();
  const hasil = $('fHasil').value;

  const report = {
    report_id, project_id, supervisor_id,
    jenis_inspeksi: $('fJenis').value, lokasi_tiang: tiang,
    catatan: $('fCatatan').value.trim(), hasil,
    inspected_at: nowISO, status: 'FINAL',
    base_version: 0, server_version: 0, sync_state: 'PENDING',
    is_deleted: 0, created_at: nowISO, updated_at: nowISO,
  };
  await IDB.put('inspection_report', report);
  await Sync.enqueue('inspection_report', 'INSERT', report_id, 0, report);

  // Checklist
  for (const s of $$('#fChecklist select')) {
    const rec = { checklist_id: Sync.uuid(), report_id, item_kode: s.dataset.k,
                  jawaban: s.value, catatan: '', sync_state: 'PENDING', is_deleted: 0 };
    await IDB.put('safety_checklist', rec);
    await Sync.enqueue('safety_checklist', 'INSERT', rec.checklist_id, 0, rec);
  }

  // Detail temuan
  for (const row of $$('#fDetails .detail-row')) {
    const item_id  = row.querySelector('.d-item').value || null;
    const zona_id  = row.querySelector('.d-zona').value || null;
    const uraian   = row.querySelector('.d-uraian').value.trim();
    if (!item_id && !uraian) continue;
    const rec = {
      detail_id: Sync.uuid(), report_id, item_id, zona_id,
      uraian, volume: row.querySelector('.d-volume').value || null,
      satuan: row.querySelector('.d-satuan').value.trim() || null,
      tingkat: row.querySelector('.d-tingkat').value,
      tindakan: row.querySelector('.d-tindakan').value.trim() || null,
      target_selesai: row.querySelector('.d-target').value || null,
      status_tindak: row.querySelector('.d-status').value,
      sync_state: 'PENDING', is_deleted: 0,
    };
    await IDB.put('inspection_detail', rec);
    await Sync.enqueue('inspection_detail', 'INSERT', rec.detail_id, 0, rec);
  }

  // Foto
  const file = $('fFoto').files[0];
  if (file) {
    const rec = {
      photo_id: Sync.uuid(), report_id, remote_url: null,
      keterangan: (report.catatan || tiang || 'Foto inspeksi').slice(0, 200),
      taken_at: nowISO, sync_state: 'PENDING', is_deleted: 0, blob: file,
    };
    await IDB.put('photo', rec);
    await Sync.enqueue('photo', 'INSERT', rec.photo_id, 0, {
      photo_id: rec.photo_id, report_id, remote_url: null,
      keterangan: rec.keterangan, taken_at: nowISO,
    });
  }

  // Lokasi tiang
  if (tiang) {
    const kondisi = hasil === 'OK' ? 'BAIK' : (hasil === 'KRITIS' ? 'ROBOH' : 'RETAK');
    const rec = { pile_id: Sync.uuid(), report_id, project_id, kode_tiang: tiang,
                  koordinat: '', elevasi: null, kondisi, sync_state: 'PENDING', is_deleted: 0 };
    await IDB.put('pile_location', rec);
    await Sync.enqueue('pile_location', 'INSERT', rec.pile_id, 0, rec);
  }

  resetForm();
  await refreshStatus();
  toast('Tersimpan offline. Akan disinkronkan saat online.');
  if (netOk()) queueAutoSync();
  navigate('laporan');
}

function resetForm() {
  $('fTiang').value = '';
  $('fCatatan').value = '';
  $('fHasil').value = 'OK';
  $('fFoto').value = '';
  $$('#fChecklist select').forEach((s) => (s.value = 'YA'));
  $('fDetails').innerHTML = '';
  _detailSeq = 0;
  addDetailRow();
}

// ============================================================
// 3. LAPORAN
// ============================================================
let _photoUrlCache = [];
async function renderLaporan() {
  if (!$('rqSearch')._bound) {
    $('rqSearch')._bound = true;
    $('rqSearch').oninput = renderLaporan;
    $('rqStatus').onchange = renderLaporan;
    $('rqHasil').onchange = renderLaporan;
  }
  _photoUrlCache.forEach((u) => URL.revokeObjectURL(u));
  _photoUrlCache = [];
  const q = $('rqSearch').value.trim().toLowerCase();
  const fs = $('rqStatus').value;
  const fh = $('rqHasil').value;

  let rows = await IDB.all('inspection_report');
  rows = rows.filter((r) =>
    (!q || (r.lokasi_tiang || '').toLowerCase().includes(q)) &&
    (!fs || r.sync_state === fs) && (!fh || r.hasil === fh));
  rows.sort((a, b) => (b.updated_at || '').localeCompare(a.updated_at || ''));

  const tbody = $('reportRows');
  if (!rows.length) {
    tbody.innerHTML = rowEmpty(5, 'i-file-text', 'Belum ada laporan', 'Laporan yang Anda simpan akan muncul di sini.');
    return;
  }

  const htmlParts = [];
  for (const r of rows) {
    let img = '<span class="muted">-</span>';
    const photos = await IDB.allByIndex('photo', 'report_id', r.report_id);
    if (photos.length) {
      if (photos[0].blob) {
        const u = URL.createObjectURL(photos[0].blob); _photoUrlCache.push(u);
        img = `<img class="thumb" src="${u}" alt="">`;
      } else if (photos[0].remote_url) {
        img = `<img class="thumb" src="../api/${esc(photos[0].remote_url)}" alt="">`;
      }
    }
    htmlParts.push(`<tr>
      <td>${img}</td>
      <td>${esc(r.lokasi_tiang || '-')}<div class="muted">${esc(r.jenis_inspeksi || '')}</div></td>
      <td class="hasil-${esc(r.hasil)}">${esc(r.hasil || '-')}</td>
      <td>${badge(r.sync_state)}</td>
      <td style="text-align:right"><button class="btn-link" data-open="${esc(r.report_id)}">${ico('i-eye')}Detail</button></td>
    </tr>`);
  }
  tbody.innerHTML = htmlParts.join('');
  tbody.querySelectorAll('[data-open]').forEach((b) => (b.onclick = () => openReportModal(b.dataset.open)));
}

function closeModal() { $('modal').classList.remove('show'); }

async function openReportModal(report_id) {
  const r = await IDB.get('inspection_report', report_id);
  if (!r) return;
  const sup  = r.supervisor_id ? await IDB.get('supervisor', r.supervisor_id) : null;
  const proj = r.project_id ? await IDB.get('project', r.project_id) : null;
  const checks  = await IDB.allByIndex('safety_checklist', 'report_id', report_id);
  const details = await IDB.allByIndex('inspection_detail', 'report_id', report_id);
  const photos  = await IDB.allByIndex('photo', 'report_id', report_id);

  const items = {}; (await IDB.all('item_pekerjaan')).forEach((i) => (items[i.item_id] = i));
  const zonas = {}; (await IDB.all('zona')).forEach((z) => (zonas[z.zona_id] = z));

  let photosHtml = photos.map((p) => {
    const src = p.blob ? URL.createObjectURL(p.blob) : (p.remote_url ? `../api/${p.remote_url}` : '');
    return src ? `<img src="${src}" alt="">` : '';
  }).join('');

  let checksHtml = checks.length
    ? checks.map((c) => `<div class="chk-row"><span class="lbl">${esc(c.item_kode)}</span><b>${esc(c.jawaban)}</b></div>`).join('')
    : '<span class="muted">-</span>';

  let detailsHtml = details.length
    ? details.map((d) => {
        const it = items[d.item_id]; const zn = zonas[d.zona_id];
        return `<div class="detail-row">
          <div><b>${esc(it ? it.kode + ' - ' + it.nama : '(tanpa item)')}</b>
            <span class="tag ${esc(d.tingkat)}">${esc(d.tingkat || '-')}</span>
            ${zn ? `<span class="tag">${esc(zn.kode)}</span>` : ''}
            <span class="tag">${esc(d.status_tindak || '-')}</span></div>
          <div class="muted">${esc(d.uraian || '')}</div>
          ${d.tindakan ? `<div class="muted">Tindakan: ${esc(d.tindakan)}</div>` : ''}
          ${d.volume ? `<div class="muted">Volume: ${esc(d.volume)} ${esc(d.satuan || '')}</div>` : ''}
          ${d.target_selesai ? `<div class="muted">Target: ${esc((d.target_selesai || '').slice(0,10))}</div>` : ''}
        </div>`;
      }).join('')
    : '<span class="muted">Tidak ada temuan.</span>';

  $('modalBox').innerHTML = `
    <div class="modal-head">
      <div>
        <h2>Detail Laporan</h2>
        <p class="mono">${esc(r.report_id)}</p>
      </div>
      <button class="btn btn-ghost btn-sm" id="mClose" type="button">${ico('i-x')}Tutup</button>
    </div>
    <div class="kv" style="margin-top:14px">
      <b>Pengawas</b><span>${esc(sup ? sup.nama : r.supervisor_id || '-')}</span>
      <b>Proyek</b><span>${esc(proj ? proj.nama_project : r.project_id || '-')}</span>
      <b>Jenis</b><span>${esc(r.jenis_inspeksi || '-')}</span>
      <b>Lokasi Tiang</b><span>${esc(r.lokasi_tiang || '-')}</span>
      <b>Hasil</b><span class="hasil-${esc(r.hasil)}">${esc(r.hasil || '-')}</span>
      <b>Status Sync</b><span>${badge(r.sync_state)} <span class="muted">v${esc(r.server_version || 0)}</span></span>
      <b>Waktu</b><span>${fmtDT(r.inspected_at)}</span>
      <b>Catatan</b><span>${esc(r.catatan || '-')}</span>
    </div>

    <h3>Checklist</h3>${checksHtml}
    <h3>Detail Temuan</h3>${detailsHtml}
    <h3>Foto</h3><div class="photo-strip">${photosHtml || '<span class="muted">Tidak ada foto.</span>'}</div>

    <div class="modal-foot">
      <span class="muted">Tombstone = ditandai terhapus, tetap tersinkron ke server.</span>
      <button class="btn btn-danger btn-sm" id="mDel" type="button">${ico('i-trash')}Hapus Laporan</button>
    </div>`;

  $('mClose').onclick = closeModal;
  $('mDel').onclick = async () => { closeModal(); await deleteReport(report_id); };
  $('modal').classList.add('show');
}

async function deleteReport(report_id) {
  const rep = await IDB.get('inspection_report', report_id);
  if (!rep) return;
  rep.is_deleted = 1;
  rep.sync_state = 'PENDING';
  rep.updated_at = new Date().toISOString();
  await IDB.put('inspection_report', rep);
  await Sync.enqueue('inspection_report', 'DELETE', report_id, rep.base_version || 0, { report_id });
  await refreshStatus();
  await ROUTES[currentRoute]();
  toast('Ditandai terhapus (tombstone).');
  if (netOk()) queueAutoSync();
}

// ============================================================
// 4. PROYEK
// ============================================================
async function renderProyek() {
  const projs = (await IDB.all('project')).filter((p) => !p.is_deleted);
  const zonas = (await IDB.all('zona')).filter((z) => !z.is_deleted);
  const box = $('projectList');

  // Panel "Kelola Data Master" hanya untuk node pusat (PUBLISHER).
  let isPusat = false;
  try {
    const nr = await fetch(`${API_BASE}/node_status.php`, { cache: 'no-store' }).then((r) => r.json());
    isPusat = !!(nr.ok && nr.role === 'CENTRAL');
  } catch (e) { /* offline: anggap bukan pusat */ }

  const adminBar = isPusat ? `
      <div style="display:flex;gap:10px;flex-wrap:wrap;align-items:center;margin-bottom:14px">
        <button class="btn btn-primary btn-sm" id="btnAddProject" type="button">${ico('i-plus')}Tambah Proyek</button>
        <button class="btn btn-ghost btn-sm" id="btnAddSup" type="button">${ico('i-plus')}Tambah Pengawas</button>
        <span class="muted" style="font-size:12px">Khusus pusat (publisher) — terkirim ke cabang otomatis &le;1 menit.</span>
      </div>` : '';

  if (!projs.length) {
    box.innerHTML = adminBar + blockEmpty('i-folder', 'Belum ada data proyek', 'Jalankan Sinkronkan untuk menarik data proyek dari server.');
    if (isPusat) bindMasterButtons(projs);
    return;
  }
  box.innerHTML = adminBar + `<div class="proj-list">` + projs.map((p) => {
    const z = zonas.filter((x) => x.project_id === p.project_id);
    return `<div class="proj-card">
      <div class="proj-head">
        <div class="proj-ico">${ico('i-folder')}</div>
        <div class="proj-title">
          <b>${esc(p.nama_project)}</b>
          <span class="tag">${esc(p.status || '-')}</span>
        </div>
      </div>
      <div class="muted">${esc(p.lokasi || '')}</div>
      <div class="chips" style="margin-top:10px">
        ${z.length ? z.map((x) => `<span class="chip">${ico('i-map-pin', 'ic-sm')}${esc(x.kode)} - ${esc(x.nama || '')}</span>`).join('') : '<span class="muted">Belum ada zona</span>'}
      </div>
    </div>`;
  }).join('') + `</div>`;
  if (isPusat) bindMasterButtons(projs);
}

// --- data master: khusus pusat (publisher) ---
function bindMasterButtons(projs) {
  const b1 = $('btnAddProject'), b2 = $('btnAddSup');
  if (b1) b1.onclick = () => openMasterForm('project', projs);
  if (b2) b2.onclick = () => openMasterForm('supervisor', projs);
}

function openMasterForm(kind, projs) {
  const isProj = kind === 'project';
  $('modalBox').innerHTML = `
    <div class="modal-head">
      <div>
        <h2>${isProj ? 'Tambah Proyek' : 'Tambah Pengawas'}</h2>
        <p class="muted">Disimpan di pusat (publisher) &mdash; terkirim ke cabang otomatis &le;1 menit.</p>
      </div>
      <button class="btn btn-ghost btn-sm" id="mClose" type="button">${ico('i-x')}Tutup</button>
    </div>
    <div style="margin-top:14px">
      <div class="field">
        <label for="mfNama">${isProj ? 'Nama Proyek' : 'Nama Pengawas'}</label>
        <input id="mfNama" placeholder="${isProj ? 'mis. Gedung Tol Cisumdawu Seksi 3' : 'mis. Budi Pengawas'}">
      </div>
      ${isProj ? `
      <div class="field">
        <label for="mfLokasi">Lokasi</label>
        <input id="mfLokasi" placeholder="mis. Bandung">
      </div>` : `
      <div class="field">
        <label for="mfHp">No. HP</label>
        <input id="mfHp" placeholder="0812xxxxxxxx">
      </div>
      <div class="field">
        <label for="mfProj">Proyek</label>
        <select id="mfProj">
          <option value="">(tanpa proyek)</option>
          ${projs.map((p) => `<option value="${esc(p.project_id)}">${esc(p.nama_project)}</option>`).join('')}
        </select>
      </div>`}
    </div>
    <div class="modal-foot">
      <span class="muted">Hanya tersedia di node pusat.</span>
      <button class="btn btn-ghost btn-sm" id="mCancel" type="button">Batal</button>
      <button class="btn btn-primary btn-sm" id="mSave" type="button">${ico('i-check')}Simpan</button>
    </div>`;

  $('mClose').onclick = closeModal;
  $('mCancel').onclick = closeModal;
  $('mSave').onclick = async () => {
    const nama = ($('mfNama').value || '').trim();
    if (!nama) { toast('Nama wajib diisi.'); return; }
    const body = isProj
      ? { action: 'add_project', nama, lokasi: ($('mfLokasi').value || '').trim() }
      : { action: 'add_supervisor', nama, no_hp: ($('mfHp').value || '').trim(),
          project_id: $('mfProj').value || null };
    try {
      const res = await fetch(`${API_BASE}/master.php`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
      });
      const d = await res.json();
      if (!d.ok) { toast(d.error || 'Gagal menyimpan.'); return; }
      toast(d.message || 'Tersimpan di pusat.');
      closeModal();
      renderProyek();
    } catch (e) { toast('Error: ' + e.message); }
  };
  $('modal').classList.add('show');
}

// ============================================================
// 5. TIANG
// ============================================================
async function renderTiang() {
  if (!$('pileSearch')._bound) { $('pileSearch')._bound = true; $('pileSearch').oninput = renderTiang; }
  const q = $('pileSearch').value.trim().toLowerCase();
  const rows = (await IDB.all('pile_location'))
    .filter((p) => !p.is_deleted && (!q || (p.kode_tiang || '').toLowerCase().includes(q)))
    .sort((a, b) => (a.kode_tiang || '').localeCompare(b.kode_tiang || ''));
  const tbody = $('pileRows');
  if (!rows.length) {
    tbody.innerHTML = rowEmpty(4, 'i-map-pin', 'Belum ada data tiang', 'Titik tiang tercatat otomatis saat Anda mengisi lokasi tiang pada form inspeksi.');
    return;
  }
  tbody.innerHTML = rows.map((p) => `<tr>
    <td class="mono">${esc(p.kode_tiang || '-')}</td>
    <td>${esc(p.kondisi || '-')}</td>
    <td class="mono">${esc(p.koordinat || '-')}</td>
    <td>${esc(p.elevasi == null ? '-' : p.elevasi)}</td>
  </tr>`).join('');
}

// ============================================================
// 6. GALERI
// ============================================================
async function renderGaleri() {
  const photos = await IDB.all('photo');
  const reports = {}; (await IDB.all('inspection_report')).forEach((r) => (reports[r.report_id] = r));
  const box = $('gallery');
  if (!photos.length) {
    box.innerHTML = blockEmpty('i-image', 'Belum ada foto', 'Foto inspeksi yang Anda lampirkan akan tampil di galeri ini.');
    return;
  }
  box.innerHTML = photos.map((p) => {
    const src = p.blob ? URL.createObjectURL(p.blob) : (p.remote_url ? `../api/${p.remote_url}` : '');
    const rep = reports[p.report_id];
    const cap = `${rep ? rep.lokasi_tiang || '' : ''} ${p.keterangan || ''}`.trim() || 'Foto';
    return `<figure>${src ? `<img src="${src}" alt="">` : '<div style="height:112px;background:var(--surface-3)"></div>'}
      <figcaption>${esc(cap)}<span class="muted">${fmtDT(p.taken_at)}</span></figcaption></figure>`;
  }).join('');
}

// ============================================================
// 7. KONFLIK
// ============================================================
async function renderKonflik() {
  const box = $('conflictList');
  const local = await IDB.all('conflict_local');
  let html = '';
  if (local.length) {
    local.forEach((c) => {
      html += `<div class="conflict-item">
        <b>${esc(c.entity)}</b> — <span class="mono">${esc(c.record_id)}</span><br>
        <span class="muted">resolusi: ${esc(c.resolution)} • ${fmtDT(c.detected_at)}</span>
        <pre>${esc(c.local_payload || '')}</pre></div>`;
    });
  }
  if (netOk()) {
    try {
      const res = await fetch(`${API_BASE}/conflicts.php`);
      const data = await res.json();
      if (data.ok && data.conflicts.length) {
        data.conflicts.forEach((c) => {
          html += `<div class="conflict-item">
            <b>#${esc(c.conflict_id)} ${esc(c.entity)}</b> — <span class="mono">${esc(c.record_id)}</span><br>
            <span class="muted">oleh ${esc(c.nama_supervisor || c.supervisor_id)} • server v${esc(c.server_version)} vs base v${esc(c.base_version)}</span>
            <pre>Klien: ${esc(fmt(c.client_payload))}\nServer: ${esc(fmt(c.server_payload))}</pre>
            <button data-rc="${esc(c.conflict_id)}" class="btn-link" type="button">${ico('i-upload')}Pakai versi Klien</button>
            <button data-rs="${esc(c.conflict_id)}" class="btn-link" type="button">${ico('i-download')}Pertahankan Server</button>
          </div>`;
        });
      }
    } catch (e) { /* offline */ }
  }
  box.innerHTML = html || blockEmpty('i-shield', 'Tidak ada konflik', 'Semua perubahan antar-node berhasil digabungkan tanpa benturan.');
  box.querySelectorAll('[data-rc]').forEach((b) => (b.onclick = () => resolveConflict('use_client', b.dataset.rc)));
  box.querySelectorAll('[data-rs]').forEach((b) => (b.onclick = () => resolveConflict('use_server', b.dataset.rs)));
}

function fmt(s) { try { return typeof s === 'string' ? s : JSON.stringify(s); } catch (e) { return String(s); } }

async function resolveConflict(action, id) {
  try {
    const body = { action, conflict_id: Number(id), resolved_by: 'Manajer' };
    if (action === 'use_client') { body.catatan = 'Diselesaikan via aplikasi'; body.hasil = 'PERLU_PERBAIKAN'; }
    const res = await fetch(`${API_BASE}/conflicts.php`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
    });
    const data = await res.json();
    toast(data.ok ? data.message : (data.error || 'Gagal'));
    await doSync(true);
  } catch (e) { toast('Error: ' + e.message); }
}

// ============================================================
// 8. PENGATURAN
// ============================================================
async function renderPengaturan() {
  $('setDevice').textContent = await Sync.getDeviceId();
  const sup = await Sync.getSupervisorId();
  const supRec = sup ? await IDB.get('supervisor', sup) : null;
  $('setSup').textContent = supRec ? supRec.nama : (sup || '(belum dipilih)');
  $('setToken').textContent = (await IDB.meta('last_pull_token')) || '0';
  const last = await IDB.meta('last_sync_at');
  $('setLast').textContent = last ? fmtDT(last) : 'Belum pernah';
  $('setApi').textContent = API_BASE;

  try {
    const nr = await fetch(`${API_BASE}/node_status.php`).then((r) => r.json());
    if (nr.ok) {
      $('nodeRole').textContent = nr.role + (nr.node_id ? ' (' + nr.node_id + ')' : '');
      $('nodeCentral').textContent = nr.central_api || '-';
      const o = nr.outbox || {};
      const parts = Object.keys(o).map((k) => k + ': ' + o[k]);
      $('nodeOutbox').textContent = parts.length ? parts.join(', ') : 'kosong';
      $('nodeLast').textContent = nr.last_sync_at ? fmtDT(nr.last_sync_at) : 'Belum pernah';
      $('nodeErr').textContent = nr.last_error || '-';
    }
  } catch (e) { /* offline atau endpoint belum tersedia */ }

  const counts = [];
  for (const name of Object.keys(STORE_DEFS)) {
    try { counts.push(`<span class="chip">${esc(name)}: ${await IDB.count(name)}</span>`); } catch (e) {}
  }
  $('storeCounts').innerHTML = counts.join('');
}

// ============================================================
// STATUS & SYNC
// ============================================================
async function refreshStatus() {
  const pending = await Sync.pendingCount();
  const pe = $('pendingState');
  pillText(pe, 'Pending: ' + pending);
  pe.classList.toggle('warn', pending > 0);
  pe.classList.toggle('ok', pending === 0);

  const last = await IDB.meta('last_sync_at');
  pillText($('lastSync'), last ? 'Sync: ' + new Date(last).toLocaleTimeString('id-ID') : 'Belum sync');

  const conflicts = await IDB.count('conflict_local');
  $('conflictCount').textContent = conflicts;
  $('conflictBtn').classList.toggle('attention', conflicts > 0);
}

async function doSync(auto) {
  if (!_netOk) await updateNet();
  if (!_netOk) {
    if (!auto) toast('API tidak terjangkau — tetap tersimpan offline, terkirim otomatis saat online.');
    return;
  }
  $('syncBtn').disabled = true;
  try {
    const r = await Sync.fullSync();
    await refreshStatus();
    await ROUTES[currentRoute]();
    if (!auto) toast(r.error ? ('Error: ' + r.error) : 'Sinkronisasi selesai.');
  } finally {
    $('syncBtn').disabled = false;
  }
}

// ============================================================
// INIT & WIRING
// ============================================================
function wireGlobal() {
  $$('#tabs button').forEach((b) => (b.onclick = () => navigate(b.dataset.route)));
  $$('[data-goto]').forEach((b) => (b.onclick = () => navigate(b.dataset.goto)));
  $('syncBtn').onclick = () => doSync(false);
  $('conflictBtn').onclick = () => navigate('konflik');
  $('dashSync').onclick = () => doSync(false);
  $('saveBtn').onclick = saveInspection;
  $('resetBtn').onclick = resetForm;
  $('addDetail').onclick = addDetailRow;
  $('setSync').onclick = () => doSync(false);
  $('setMaster').onclick = async () => {
    await IDB.meta('last_pull_token', '0');
    toast('Menarik ulang seluruh data...');
    await doSync(false);
  };
  $('setClear').onclick = async () => {
    if (!confirm('Hapus SEMUA data lokal (termasuk perubahan yang belum terkirim)?')) return;
    for (const name of Object.keys(STORE_DEFS)) await IDB.clear(name);
    await IDB.meta('last_pull_token', '0');
    toast('Data lokal dihapus.');
    await refreshStatus();
    await ROUTES[currentRoute]();
  };
  window.addEventListener('hashchange', () => navigate(location.hash.slice(1) || 'dashboard'));
  $('modal').addEventListener('click', (e) => { if (e.target.id === 'modal') closeModal(); });
}

async function init() {
  await Sync.getDeviceId();
  wireGlobal();
  updateNet();
  await refreshStatus();
  await navigate(location.hash.slice(1) || 'dashboard');
}

init();
