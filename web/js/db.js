// ============================================================
// db.js - Lapisan database lokal (IndexedDB) untuk PWA
// Semua data offline disimpan di sini. Ini "database lokal"
// pengganti SQLite pada versi tablet.
// ============================================================
const DB_NAME = 'inspeksi_db';
const DB_VERSION = 2;

const STORE_DEFS = {
  project:            { keyPath: 'project_id' },
  supervisor:         { keyPath: 'supervisor_id' },
  zona:               { keyPath: 'zona_id',
                        indexes: { project_id: 'project_id' } },
  item_pekerjaan:     { keyPath: 'item_id',
                        indexes: { kategori: 'kategori' } },
  checklist_item:     { keyPath: 'checklist_item_id',
                        indexes: { kategori: 'kategori' } },
  inspection_report:  { keyPath: 'report_id',
                        indexes: { sync_state: 'sync_state', project_id: 'project_id', lokasi_tiang: 'lokasi_tiang' } },
  photo:              { keyPath: 'photo_id',
                        indexes: { report_id: 'report_id', sync_state: 'sync_state' } },
  safety_checklist:   { keyPath: 'checklist_id',
                        indexes: { report_id: 'report_id', sync_state: 'sync_state' } },
  pile_location:      { keyPath: 'pile_id',
                        indexes: { report_id: 'report_id', sync_state: 'sync_state' } },
  inspection_detail:  { keyPath: 'detail_id',
                        indexes: { report_id: 'report_id', sync_state: 'sync_state' } },
  sync_outbox:        { keyPath: 'op_id', autoIncrement: true,
                        indexes: { created_at: 'created_at' } },
  sync_metadata:      { keyPath: 'key' },
  conflict_local:     { keyPath: 'conflict_id', autoIncrement: true },
};

let _db = null;

function idbOpen() {
  return new Promise((resolve, reject) => {
    if (_db) return resolve(_db);
    const req = indexedDB.open(DB_NAME, DB_VERSION);
    req.onupgradeneeded = (e) => {
      const db = e.target.result;
      for (const [name, def] of Object.entries(STORE_DEFS)) {
        let store;
        if (!db.objectStoreNames.contains(name)) {
          store = db.createObjectStore(name, { keyPath: def.keyPath, autoIncrement: !!def.autoIncrement });
        } else {
          store = e.target.transaction.objectStore(name);
        }
        if (def.indexes) {
          for (const [idxName, keyPath] of Object.entries(def.indexes)) {
            if (!store.indexNames.contains(idxName)) store.createIndex(idxName, keyPath, { unique: false });
          }
        }
      }
    };
    req.onsuccess = () => { _db = req.result; resolve(_db); };
    req.onerror = () => reject(req.error);
  });
}

function tx(store, mode) {
  return idbOpen().then((db) => db.transaction(store, mode).objectStore(store));
}

function reqProm(request) {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

const IDB = {
  async put(store, obj)            { return reqProm((await tx(store, 'readwrite')).put(obj)); },
  async add(store, obj)            { return reqProm((await tx(store, 'readwrite')).add(obj)); },
  async get(store, key)            { return reqProm((await tx(store, 'readonly')).get(key)); },
  async all(store)                 { return reqProm((await tx(store, 'readonly')).getAll()); },
  async del(store, key)            { return reqProm((await tx(store, 'readwrite')).delete(key)); },
  async clear(store)               { return reqProm((await tx(store, 'readwrite')).clear()); },
  async count(store)               { return reqProm((await tx(store, 'readonly')).count()); },

  async allByIndex(store, index, value) {
    const s = await tx(store, 'readonly');
    return reqProm(s.index(index).getAll(value));
  },

  async putMany(store, arr) {
    const db = await idbOpen();
    return new Promise((resolve, reject) => {
      const t = db.transaction(store, 'readwrite');
      const s = t.objectStore(store);
      arr.forEach((o) => s.put(o));
      t.oncomplete = () => resolve(arr.length);
      t.onerror = () => reject(t.error);
    });
  },

  // metadata (key-value)
  async meta(key, val) {
    if (val === undefined) {
      const r = await IDB.get('sync_metadata', key);
      return r ? r.value : null;
    }
    return IDB.put('sync_metadata', { key, value: val });
  },
};

window.IDB = IDB;
