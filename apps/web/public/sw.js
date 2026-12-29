// Service worker: makes the app installable, keeps the app itself available offline (the last version opened), opens
// the right conversation when a notification is clicked, and keeps photos and other
// attachments once they've loaded (they never change), so scrolling back through a conversation doesn't download
// them again. Message data is not cached here; the app keeps that itself and clears both on sign-out.
const SHELL = 'mh-shell-v3';
const MEDIA = 'mh-media-v1';
const MEDIA_LIMIT = 1500;
// Scripts and styles kept from recent versions of the app.
const ASSET_LIMIT = 8;

self.addEventListener('install', (event) => {
  event.waitUntil(caches.open(SHELL).then((c) => c.addAll(['/', '/manifest.webmanifest'])));
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys().then((keys) => Promise.all(keys.filter((k) => k !== SHELL && k !== MEDIA).map((k) => caches.delete(k)))),
  );
  self.clients.claim();
});

let trimming = false;
async function trimMedia() {
  if (trimming) return;
  trimming = true;
  try {
    const cache = await caches.open(MEDIA);
    const keys = await cache.keys();
    // Oldest entries first: Cache Storage keeps insertion order.
    for (const req of keys.slice(0, Math.max(0, keys.length - MEDIA_LIMIT))) await cache.delete(req);
  } finally {
    trimming = false;
  }
}

async function media(request) {
  const cache = await caches.open(MEDIA);
  const hit = await cache.match(request);
  if (hit) return hit;
  const res = await fetch(request);
  // Only complete, successful files are kept (not failures or partial video ranges).
  if (res.status === 200 && !request.headers.has('range')) {
    cache.put(request, res.clone()).then(trimMedia).catch(() => {});
  }
  return res;
}

// Build files have a hash in their name, so a cached one is never out of date.
async function asset(request) {
  const cache = await caches.open(SHELL);
  const hit = await cache.match(request);
  if (hit) return hit;
  const res = await fetch(request);
  if (res.status === 200) {
    const copy = res.clone();
    cache.put(request, copy)
      .then(() => cache.keys())
      .then((keys) => {
        const assets = keys.filter((k) => new URL(k.url).pathname.startsWith('/assets/'));
        return Promise.all(assets.slice(0, Math.max(0, assets.length - ASSET_LIMIT)).map((k) => cache.delete(k)));
      })
      .catch(() => {});
  }
  return res;
}

// The newest page from the hub, or the last one it sent when it can't be reached.
async function page(request) {
  try {
    const res = await fetch(request);
    if (res.status === 200 && !res.redirected && res.headers.get('content-type')?.includes('text/html')) {
      const copy = res.clone();
      caches.open(SHELL).then((c) => c.put('/', copy)).catch(() => {});
    }
    return res;
  } catch (e) {
    const saved = await caches.match('/');
    if (saved) return saved;
    throw e;
  }
}

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const tid = event.notification.data?.tid;
  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(async (windows) => {
      const win = windows.find((w) => w.visibilityState === 'visible') ?? windows[0];
      if (!win) return self.clients.openWindow(tid ? `/#/t/${tid}` : '/');
      if (tid) win.postMessage({ type: 'open', tid });
      return win.focus();
    }),
  );
});

self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url);
  if (event.request.method !== 'GET' || url.origin !== location.origin) return;
  if (url.pathname.startsWith('/api/attachments/')) {
    event.respondWith(media(event.request));
    return;
  }
  if (url.pathname.startsWith('/api/')) return;
  if (url.pathname.startsWith('/assets/')) event.respondWith(asset(event.request));
  else if (event.request.mode === 'navigate') event.respondWith(page(event.request));
});
