"use strict";
// Keeps the page's shell, so the installed app opens (and says the server is gone) when the
// server is not running. It asks the network first, so a page never runs an old script while
// the server is up. htmx, under /_web/ at a path that names its version, is kept as it is first
// fetched. Events, commands, fragments and sessions always go to the network.
const CACHE = "cosmic-agent-v6";
const SHELL = ["/", "/app.js", "/reveal.js", "/times.js", "/events.js", "/app.css", "/icon.svg", "/icon-192.png", "/manifest.webmanifest",
  "/plex-sans-400.woff2", "/plex-sans-400i.woff2", "/plex-sans-600.woff2", "/plex-mono-400.woff2", "/plex-mono-600.woff2"];

self.addEventListener("install", (ev) => {
  ev.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL)).then(() => self.skipWaiting()));
});

self.addEventListener("activate", (ev) => {
  ev.waitUntil(caches.keys()
    .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
    .then(() => self.clients.claim()));
});

self.addEventListener("fetch", (ev) => {
  const url = new URL(ev.request.url);
  if (ev.request.method !== "GET" || url.origin !== self.location.origin) return;
  if (url.pathname.startsWith("/_web/")) {
    ev.respondWith(caches.match(ev.request).then((hit) => hit || fetch(ev.request).then((res) => {
      if (res.ok) { const copy = res.clone(); caches.open(CACHE).then((c) => c.put(ev.request, copy)); }
      return res;
    })));
    return;
  }
  if (!SHELL.includes(url.pathname)) return;
  // The page's files come from the cache at once (so the app paints at launch, with no wait on the
  // network), and are fetched again behind it for the next launch. The page itself ("/") waits for
  // the network a moment, since the server paints its theme; past that, the cached copy.
  const fresh = fetch(ev.request).then((res) => {
    if (res.ok) { const copy = res.clone(); caches.open(CACHE).then((c) => c.put(ev.request, copy)); }
    return res;
  });
  if (url.pathname === "/") {
    const late = new Promise((done) => setTimeout(done, 1200)).then(() => caches.match(ev.request));
    // A proxy's error while the server restarts (Tailscale Serve: 502, no body) is no page: the cached one is.
    const page = fresh.then((res) => res.ok ? res : caches.match(ev.request).then((hit) => hit || res), () => caches.match(ev.request));
    ev.respondWith(Promise.race([page, late.then((hit) => hit || page)]));
    return;
  }
  ev.respondWith(caches.match(ev.request).then((hit) => {
    if (hit) { ev.waitUntil(fresh.catch(() => {})); return hit; }
    return fresh.catch(() => caches.match(ev.request));
  }));
});
