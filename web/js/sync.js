// ============================================================
// sync.js - Mesin sinkronisasi PWA <-> Sync API (PHP)
//   PUSH  : kirim operasi dari sync_outbox
//   PULL  : tarik perubahan delta dari server
// ============================================================

// Sesuaikan bila lokasi folder berbeda. Dari /web/ menuju /api/.
const API_BASE = '../api';

const Sync = (function () {

  async function getDeviceId() {
    let id = await IDB.meta('device_id');
    if (!id) {
      id = 'web-' + Math.random().toString(36).slice(2, 8);
      await IDB.meta('device_id', id);
    }
    return id;
  }

  async function getSupervisorId() { return IDB.meta('supervisor_id'); }

  // Tulis operasi ke outbox (idempotency key = UUID)
  async function enqueue(entity, opType, recordId, baseVersion, payload) {
    const op = {
      operation_id: uuid(),
      entity,
      op_type: opType,
      record_id: recordId,
      base_version: baseVersion || 0,
      payload: payload || {},
      created_at: new Date().toISOString(),
      retry_count: 0,
    };
    return IDB.add('sync_outbox', op);
  }

  async function pendingCount() { return IDB.count('sync_outbox'); }

  async function uploadPhoto(photo) {
    const fd = new FormData();
    fd.append('photo', photo.blob, photo.photo_id + '.jpg');
    fd.append('photo_id', photo.photo_id);
    const res = await fetch(`${API_BASE}/upload.php`, { method: 'POST', body: fd });
    const data = await res.json();
    if (!data.ok) throw new Error(data.error || 'upload gagal');
    return data.remote_url;
  }

  // ---------- PUSH ----------
  async function pushOutbox() {
    const ops = await IDB.all('sync_outbox');
    if (!ops.length) return { pushed: 0 };

    const byOpId = {};
    ops.forEach((o) => (byOpId[o.operation_id] = o));

    const operations = [];
    for (const op of ops) {
      let payload = op.payload || {};
      // Foto: upload file dulu agar payload punya remote_url
      if (op.entity === 'photo' && !payload.remote_url) {
        const ph = await IDB.get('photo', op.record_id);
        if (ph && ph.blob) {
          try {
            const url = await uploadPhoto(ph);
            ph.remote_url = url;
            await IDB.put('photo', ph);
            payload = Object.assign({}, payload, { remote_url: url });
          } catch (e) {
            await bumpRetry(op, e.message);
            continue; // skip op ini, coba lagi nanti
          }
        }
      }
      operations.push({
        operation_id: op.operation_id,
        entity: op.entity,
        op_type: op.op_type,
        record_id: op.record_id,
        base_version: op.base_version,
        payload,
      });
    }

    const res = await fetch(`${API_BASE}/push.php`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ device_id: await getDeviceId(), operations }),
    });
    const data = await res.json();
    if (!data.ok) throw new Error(data.error || 'push gagal');

    let conflictHits = 0;
    for (const r of data.results) {
      const op = byOpId[r.operation_id];
      if (!op) continue;

      if (r.status === 'APPLIED' || r.status === 'DUPLICATE' || r.status === 'IGNORED') {
        // update status lokal
        if (op.entity === 'inspection_report') {
          const rep = await IDB.get('inspection_report', op.record_id);
          if (rep) {
            rep.sync_state = 'SYNCED';
            if (r.new_version) { rep.server_version = r.new_version; rep.base_version = r.new_version; }
            await IDB.put('inspection_report', rep);
          }
        } else {
          const rec = await IDB.get(op.entity, op.record_id);
          if (rec) { rec.sync_state = 'SYNCED'; await IDB.put(op.entity, rec); }
        }
        await IDB.del('sync_outbox', op.op_id);
      } else if (r.status === 'CONFLICT') {
        conflictHits++;
        if (op.entity === 'inspection_report') {
          const rep = await IDB.get('inspection_report', op.record_id);
          if (rep) {
            rep.sync_state = 'CONFLICT';
            if (r.new_version) rep.server_version = r.new_version;
            await IDB.put('inspection_report', rep);
          }
          await IDB.add('conflict_local', {
            entity: op.entity, record_id: op.record_id,
            local_payload: JSON.stringify(op.payload),
            resolution: r.resolution || 'MANUAL_REVIEW',
            resolved: 0, detected_at: new Date().toISOString(),
          });
        }
        await IDB.del('sync_outbox', op.op_id);
      } else {
        await bumpRetry(op, r.error || r.status);
      }
    }
    return { pushed: data.results.length, conflicts: conflictHits };
  }

  async function bumpRetry(op, errMsg) {
    op.retry_count = (op.retry_count || 0) + 1;
    op.last_error = errMsg;
    await IDB.put('sync_outbox', op);
  }

  // ---------- PULL ----------
  async function pullChanges() {
    const token = (await IDB.meta('last_pull_token')) || '0';
    const res = await fetch(`${API_BASE}/pull.php?since=${encodeURIComponent(token)}`);
    const data = await res.json();
    if (!data.ok) throw new Error(data.error || 'pull gagal');

    await upsertRef('project', data.project, 'project_id');
    await upsertRef('supervisor', data.supervisor, 'supervisor_id');
    await upsertRef('zona', data.zona, 'zona_id');
    await upsertRef('item_pekerjaan', data.item_pekerjaan, 'item_id');
    await upsertRef('checklist_item', data.checklist_item, 'checklist_item_id');
    await upsertReport(data.inspection_report);
    await upsertChild('photo', data.photo, 'photo_id');
    await upsertChild('safety_checklist', data.safety_checklist, 'checklist_id');
    await upsertChild('pile_location', data.pile_location, 'pile_id');
    await upsertChild('inspection_detail', data.inspection_detail, 'detail_id');

    if (data.new_token) await IDB.meta('last_pull_token', data.new_token);
    await IDB.meta('last_sync_at', new Date().toISOString());
    return { pulled: true, token: data.new_token };
  }

  async function upsertRef(store, rows, pk) {
    if (!rows || !rows.length) return;
    for (const r of rows) { r.is_deleted = normBit(r.is_deleted); await IDB.put(store, r); }
  }

  async function upsertReport(rows) {
    if (!rows || !rows.length) return;
    for (const r of rows) {
      r.is_deleted = normBit(r.is_deleted);
      const local = await IDB.get('inspection_report', r.report_id);
      if (local && (local.sync_state === 'PENDING' || local.sync_state === 'CONFLICT')) {
        continue; // jangan timpa perubahan lokal yang belum terkirim
      }
      r.sync_state = 'SYNCED';
      r.base_version = r.row_version;
      r.server_version = r.row_version;
      await IDB.put('inspection_report', r);
    }
  }

  async function upsertChild(store, rows, pk) {
    if (!rows || !rows.length) return;
    for (const r of rows) {
      r.is_deleted = normBit(r.is_deleted);
      const local = await IDB.get(store, r[pk]);
      if (local && local.sync_state === 'PENDING') continue;
      // jaga blob foto lokal
      if (store === 'photo' && local && local.blob) r.blob = local.blob;
      r.sync_state = 'SYNCED';
      await IDB.put(store, r);
    }
  }

  function normBit(v) { return (v === true || v === 1 || v === '1') ? 1 : 0; }

  // ---------- FULL SYNC ----------
  async function fullSync() {
    const out = { push: null, pull: null, error: null };
    try {
      out.push = await pushOutbox();
      out.pull = await pullChanges();
    } catch (e) {
      out.error = e.message;
    }
    return out;
  }

  function uuid() {
    if (crypto.randomUUID) return crypto.randomUUID();
    return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
      const r = (Math.random() * 16) | 0;
      const v = c === 'x' ? r : (r & 0x3) | 0x8;
      return v.toString(16);
    });
  }

  return { getDeviceId, getSupervisorId, enqueue, pendingCount, pushOutbox, pullChanges, fullSync, uuid };
})();

window.Sync = Sync;
