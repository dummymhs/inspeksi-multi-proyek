// ============================================================
// sw.js - Service Worker
// Menyimpan "app shell" agar aplikasi bisa dibuka saat offline.
// ============================================================
const CACHE = 'inspeksi-shell-v5';
const SHELL = [
  './',
  './index.html',
  './manifest.json',
  './css/app.css',
  './js/db.js',
  './js/sync.js',
  './js/app.js',
  './icons/icon.svg'
];

self.addEventListener('install', (e) => {
  e.waitUntil(
    caches.open(CACHE).then((c) => c.addAll(SHELL)).then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (e) => {
  e.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k)))
    ).then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (e) => {
  const url = new URL(e.request.url);

  // Jangan cache panggilan API / upload -> selalu ke jaringan
  if (url.pathname.includes('/api/')) return;

  // Hanya tangani GET
  if (e.request.method !== 'GET') return;

  // Cache-first untuk app shell, fallback ke jaringan
  e.respondWith(
    caches.match(e.request).then((cached) => {
      if (cached) return cached;
      return fetch(e.request).then((res) => {
        const copy = res.clone();
        caches.open(CACHE).then((c) => c.put(e.request, copy)).catch(() => {});
        return res;
      }).catch(() => cached);
    })
  );
});
