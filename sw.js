// Siempre pide la versión más reciente; la copia guardada solo se usa sin conexión.
// Las respuestas de la sala nunca se guardan aquí.
const C = 'a-fondo-5';
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(k => Promise.all(k.filter(x => x.startsWith('a-fondo-') && x !== C).map(x => caches.delete(x)))).then(() => self.clients.claim())));
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  e.respondWith(fetch(e.request, {cache: 'no-cache'}).then(r => { if (r.ok) { const c = r.clone(); e.waitUntil(caches.open(C).then(x => x.put(u.origin + u.pathname, c))); } return r; })
    .catch(async () => (await caches.match(u.origin + u.pathname)) || Response.error()));
});
// Avisos: solo dicen que hay algo que ver. Al tocarlos se abre la aplicación.
self.addEventListener('push', e => { let b = 'Hay novedades en vuestra sala.'; try { b = e.data.json().b || b; } catch {}
  e.waitUntil(self.registration.showNotification('A fondo', {body: b, icon: 'icon-192.png', badge: 'icon-192.png', tag: 'a-fondo', renotify: true, lang: 'es'})); });
self.addEventListener('notificationclick', e => { e.notification.close();
  e.waitUntil(clients.matchAll({type: 'window', includeUncontrolled: true}).then(L => { const c = L.find(x => x.url.startsWith(self.registration.scope)); return c ? c.focus() : clients.openWindow(self.registration.scope); })); });
