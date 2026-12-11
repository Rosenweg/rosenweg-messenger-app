// SPDX-License-Identifier: GPL-3.0-or-later
// Rosenweg Messenger (Web-Fassung) – Service Worker nur fuer Meldungen.
//
// Web-Push mit VAPID wie die PWA (pwa/sw.js): der message-store schickt
// {title, body, convId, msgId, kind, notfall}. Bei Direktnachrichten steht
// im Text nur „Neue verschlüsselte Nachricht“, nie der Klartext.
// Angemeldet von lib/plattform/browser_web.dart mit eigenem Bereich `push/`,
// damit der Service Worker von Flutter unberuehrt bleibt. Kein Cache.

// Basis der App: Bereich ohne das abschliessende "push/"
const APP = new URL('../', self.registration.scope).href;

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

// Ist ein Fenster der App sichtbar und vorn? Dann meldet die App selbst (Ton, Fenster).
async function appVorn() {
  const fenster = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
  return fenster.some((c) => c.url.startsWith(APP) && c.visibilityState === 'visible' && c.focused);
}

self.addEventListener('push', (event) => {
  let data = {};
  try { data = event.data ? event.data.json() : {}; } catch (e) { data = { body: event.data && event.data.text() }; }
  event.waitUntil((async () => {
    // Notfall immer; sonst nicht doppelt, wenn die App vorn ist
    if (!data.notfall && await appVorn()) return;
    await self.registration.showNotification(data.title || 'Rosenweg Messenger', {
      body: data.body || 'Neue Nachricht',
      icon: APP + 'icons/Icon-192.png',
      badge: APP + 'icons/Icon-192.png',
      tag: data.notfall ? ('notfall-' + data.msgId) : (data.convId || 'rw-msg'),
      // Notfall-Erinnerungen ersetzen die alte Meldung, klingeln aber erneut
      renotify: !!data.notfall,
      requireInteraction: data.kind === 'bcast',
      vibrate: data.notfall ? [600, 200, 600, 200, 600, 200, 1200] : [200, 100, 200],
      data: { convId: data.convId || null },
    });
  })());
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const convId = event.notification.data && event.notification.data.convId;
  event.waitUntil((async () => {
    const fenster = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const c of fenster) {
      if (!c.url.startsWith(APP) || !('focus' in c)) continue;
      if (convId) c.postMessage({ typ: 'chat', convId });
      return c.focus();
    }
    return self.clients.openWindow(APP + (convId ? ('?chat=' + encodeURIComponent(convId)) : ''));
  })());
});
