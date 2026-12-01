"use strict";
// The page's first script, run before the others (not deferred): it reports trouble at once, so a page that never
// comes up still says why. events.js batches and starts late; this sends each report as it happens.
//   - a script, style or font that does not load (an "error" event on its element, seen in the capture phase)
//   - an error thrown by a script, and a promise rejected with no handler
//   - a page still not up 10 s after this script ran (no "ready" class, the link dot not "up"): which files it got
// Each goes to POST /events/batch (kind "error", or "boot" for the lines each page sends as it starts and loads), which the
// server keeps in events.db and writes to its log. A thrown error also shows on the page, in #notice.
(() => {
  const page = Math.random().toString(36).slice(2, 12);
  const start = Date.now();
  let sent = 0;
  const seen = new Set();
  function send(kind, name, data) {
    const key = kind + " " + name + " " + JSON.stringify(data);
    if (seen.has(key) || sent >= 30) return;
    seen.add(key);
    sent++;
    const body = JSON.stringify({ page, events: [{ t: Date.now(), k: kind, n: String(name).slice(0, 100), d: data }] });
    try {
      fetch("/events/batch", { method: "POST", body, keepalive: true, headers: { "x-agent-ui": "1", "content-type": "text/plain" } })
        .catch(() => { if (navigator.sendBeacon) navigator.sendBeacon("/events/batch", new Blob([body], { type: "text/plain" })); });
    } catch (err) {
      if (navigator.sendBeacon) navigator.sendBeacon("/events/batch", new Blob([body], { type: "text/plain" }));
    }
  }
  const file = (url) => String(url || "").replace(location.origin, "").slice(0, 120);
  // The first error on the page, where it can be read on a phone with no console (the first is the cause; what
  // follows it is mostly its fallout).
  let shown = false;
  function show(text) {
    if (shown) return;
    shown = true;
    const put = () => {
      const notice = document.getElementById("notice");
      if (!notice) return;
      const d = document.createElement("div");
      d.className = "note bad";
      d.textContent = "Page error: " + text;
      notice.replaceChildren(d);
    };
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", put, { once: true }); else put();
  }
  addEventListener("error", (ev) => {
    const el = ev.target;
    if (el instanceof Element && el !== document.documentElement) {
      const url = el.src || el.href || "";
      send("error", "boot.load", { tag: el.tagName.toLowerCase(), url: file(url), ms: Date.now() - start });
      show("could not load " + file(url));
      return;
    }
    if (!(ev instanceof ErrorEvent)) return;
    const at = file(ev.filename).split("?")[0] + ":" + ev.lineno + ":" + ev.colno;
    const msg = String(ev.message).slice(0, 300);
    send("error", "boot.js", { msg, at, stack: ev.error && ev.error.stack ? String(ev.error.stack).slice(0, 500) : undefined });
    show(msg + " (" + at + ")");
  }, true);
  addEventListener("unhandledrejection", (ev) => {
    const r = ev.reason;
    send("error", "boot.reject", { msg: String(r && r.message || r).slice(0, 300), stack: r && r.stack ? String(r.stack).slice(0, 500) : undefined });
  });
  document.addEventListener("securitypolicyviolation", (ev) => {
    send("error", "boot.csp", { dir: ev.violatedDirective, blocked: file(ev.blockedURI) });
  });
  const facts = () => {
    const link = document.getElementById("link");
    return {
      ready: document.documentElement.classList.contains("ready"), link: link ? link.className : null,
      htmx: typeof window.htmx, events: typeof window.agentEvent, keys: typeof window.agentKeys,
      sw: !!(navigator.serviceWorker && navigator.serviceWorker.controller),
      app: matchMedia("(display-mode: standalone)").matches, ua: navigator.userAgent.slice(0, 160),
      scripts: [...document.scripts].map((s) => file(s.src).split("/").pop()).filter(Boolean).join(" ").slice(0, 300),
    };
  };
  // It ran: the first sign of the page, sent before any other file is asked for.
  send("boot", "start", { sw: !!(navigator.serviceWorker && navigator.serviceWorker.controller), ua: navigator.userAgent.slice(0, 160) });
  addEventListener("load", () => send("boot", "load", { ms: Date.now() - start, ...facts() }));
  // Not up 10 s after this script ran, whether or not the page loaded (a file that never answers holds back every
  // deferred script, and the load event): what the page got, and how far it is.
  setTimeout(() => {
    const f = facts();
    if (f.ready && f.link === "up") return;
    const got = performance.getEntriesByType("resource").map((e) => file(e.name).split("/").pop() + " " + Math.round(e.duration)).join(", ");
    send("error", "boot.stuck", { ...f, state: document.readyState, got: got.slice(0, 400) });
  }, 10000);
})();
