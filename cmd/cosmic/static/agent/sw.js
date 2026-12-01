"use strict";
// Keeps the page's shell, so the installed app opens (and says the server is gone) when the server is not running.
// The page names its scripts and styles by their content ("/app.js?v=<hash>"): such a URL is one version of its
// file for good, so it comes from the cache at once, with no wait on the network, and is never stale. htmx, under
// /_web/ at a path that names its version, the same. The page itself ("/") asks the network first, a moment, then
// the cached copy. Events, commands, fragments and sessions always go to the network.
const CACHE = "cosmic-agent-v9";
const SHELL = ["/", "/manifest.webmanifest", "/icon.svg", "/icon-192.png",
  "/plex-sans-400.woff2", "/plex-sans-400i.woff2", "/plex-sans-600.woff2", "/plex-mono-400.woff2", "/plex-mono-600.woff2"];
const NAMED = ["/boot.js", "/end.js", "/app.js", "/composer.js", "/line.js", "/cells.js", "/reveal.js", "/times.js", "/events.js", "/app.css"];

self.addEventListener("install", (ev) => {
  ev.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL)).then(() => self.skipWaiting()));
});

self.addEventListener("activate", (ev) => {
  ev.waitUntil(caches.keys()
    .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
    .then(() => self.clients.claim()));
});

// A file kept by its URL: from the cache, else the network (and kept). A new version of a named file lets the older go.
function kept(req, url) {
  return caches.match(req).then((hit) => hit || fetch(req).then((res) => {
    // The server says "immutable" only where the file's content is the hash the URL names. A page older than the
    // files (a cached "/" from before a deploy) asks for hashes the server no longer has: it answers with today's
    // file, which must not be kept under the old name, or that page would run it for good.
    const named = NAMED.includes(url.pathname);
    if (res.ok && (!named || /immutable/.test(res.headers.get("cache-control") || ""))) {
      const copy = res.clone();
      caches.open(CACHE).then(async (c) => {
        if (named) for (const old of await c.keys()) { const u = new URL(old.url); if (u.pathname === url.pathname && u.search !== url.search) c.delete(old); }
        c.put(req, copy);
      });
    }
    return res;
  }));
}

self.addEventListener("fetch", (ev) => {
  const url = new URL(ev.request.url);
  if (ev.request.method !== "GET" || url.origin !== self.location.origin) return;
  if (url.pathname.startsWith("/_web/") || (NAMED.includes(url.pathname) && url.searchParams.has("v"))) { ev.respondWith(kept(ev.request, url)); return; }
  if (!SHELL.includes(url.pathname)) return;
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
  // Fonts and icons: from the cache at once, fetched again behind it for the next launch.
  ev.respondWith(caches.match(ev.request).then((hit) => {
    if (hit) { ev.waitUntil(fresh.catch(() => {})); return hit; }
    return fresh.catch(() => caches.match(ev.request));
  }));
});
