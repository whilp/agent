"use strict";
// Events: what the page does and how fast, sent to the server in batches (POST /events/batch), which keeps
// them in events.db (cmd/cosmic/agent/web/events.tl) and shows them at /events/view. Nothing here is per element:
// one set of listeners on the document names whatever was used.
//   - An element's name is its data-a attribute where it (or an element around it) has one, else its tag,
//     id or first class, after the nearest container with an id ("results>button.item"). data-a="off" on an
//     element (or around it) keeps it out.
//   - Typed text is never sent: a field's value never, the palette's search by its length only.
// A batch goes every 5 s, at 40 events, and as the page is hidden (sendBeacon). localStorage
// "agent-events" = "off" turns it all off for this browser.
(() => {
  let off = false;
  try { off = localStorage.getItem("agent-events") === "off"; } catch (err) { /* no storage */ }
  if (off) return;
  const page = Math.random().toString(36).slice(2, 12);
  const queue = [];
  const EVERY = 5000, AT = 40, MOST = 400;
  let timer = 0;
  const now = () => performance.now();
  const round = (ms) => Math.round(ms * 10) / 10;

  function track(kind, name, ms, data) {
    if (!name) return;
    const e = { t: Date.now(), k: kind, n: String(name).slice(0, 100) };
    if (ms != null && isFinite(ms)) e.ms = round(ms);
    if (data) e.d = data;
    queue.push(e);
    if (queue.length > MOST) queue.splice(0, queue.length - MOST);
    if (queue.length >= AT) flush(false);
    else if (!timer) timer = setTimeout(() => flush(false), EVERY);
  }
  window.agentEvent = track;

  function session() {
    const view = document.getElementById("view");
    const s = view && view.dataset.session;
    const m = s || (location.pathname.match(/^\/s\/(\d+)/) || [])[1];
    return m ? Number(m) : null;
  }
  function flush(hidden) {
    clearTimeout(timer);
    timer = 0;
    if (!queue.length) return;
    const events = queue.splice(0, 200);
    const body = JSON.stringify({ page, session: session(), events });
    if (hidden && navigator.sendBeacon) {
      // A beacon carries no header of ours: the server takes a batch on the cookie and the Origin alone.
      if (navigator.sendBeacon("/events/batch", new Blob([body], { type: "text/plain" }))) return;
    }
    fetch("/events/batch", { method: "POST", body, keepalive: true, headers: { "x-agent-ui": "1", "content-type": "text/plain" } })
      .then((r) => { if (!r.ok && r.status >= 500) queue.unshift(...events.slice(0, MOST - queue.length)); })
      .catch(() => { queue.unshift(...events.slice(0, Math.max(0, MOST - queue.length))); });
    if (queue.length) timer = setTimeout(() => flush(false), EVERY);
  }

  // What an element is called.
  const INTERACTIVE = "button, a, [role=button], [role=option], summary, input, select, textarea, label, .srow, .chip, .item";
  function within(el) {
    for (let at = el.parentElement; at; at = at.parentElement) if (at.id) return at.id;
    return "";
  }
  function nameOf(el) {
    if (!(el instanceof Element)) return null;
    const tagged = el.closest("[data-a]");
    if (tagged) return tagged.dataset.a === "off" ? null : tagged.dataset.a;
    const hit = el.closest(INTERACTIVE) || el;
    const own = hit.tagName.toLowerCase() + (hit.id ? "#" + hit.id : hit.classList[0] ? "." + hit.classList[0] : "");
    const box = hit.id ? "" : within(hit);
    return box ? box + ">" + own : own;
  }
  function labelOf(el) {
    if (el.matches("input, textarea, select")) return undefined;
    const text = (el.getAttribute("aria-label") || el.querySelector(".label")?.textContent || el.textContent || el.title || "").trim();
    return text.replace(/\s+/g, " ").slice(0, 60) || undefined;
  }
  function groupOf(el) {
    for (let at = el.previousElementSibling; at; at = at.previousElementSibling) {
      if (at.classList.contains("group")) return at.textContent.trim();
    }
    return undefined;
  }

  // Clicks (and taps) on what can be used.
  document.addEventListener("click", (ev) => {
    const t = ev.target instanceof Element ? ev.target.closest(INTERACTIVE) : null;
    if (!t) return;
    const name = nameOf(t);
    if (!name) return;
    const d = { label: labelOf(t) };
    if (t.classList.contains("item")) {
      d.group = groupOf(t);
      const rows = [...t.parentElement.querySelectorAll(".item")];
      d.i = rows.indexOf(t);
      d.of = rows.length;
      const q = document.getElementById("q");
      if (q) d.qlen = q.value.length;
    }
    if (t.disabled) d.disabled = true;
    track("click", name, null, d);
  }, true);

  // Keys that do something: never a letter typed into a field.
  const KEYS = new Set(["Enter", "Escape", "Tab", "ArrowUp", "ArrowDown", "Backspace"]);
  document.addEventListener("keydown", (ev) => {
    const mod = ev.metaKey || ev.ctrlKey || ev.altKey;
    if (!mod && !KEYS.has(ev.key)) return;
    if (ev.key === "Backspace" && !mod && ev.target instanceof HTMLInputElement && ev.target.value) return;
    if (["Meta", "Control", "Alt", "Shift"].includes(ev.key)) return;
    const combo = (ev.metaKey ? "Meta+" : "") + (ev.ctrlKey ? "Ctrl+" : "") + (ev.altKey ? "Alt+" : "") + (ev.shiftKey && mod ? "Shift+" : "") +
      (ev.key.length === 1 ? ev.key.toLowerCase() : ev.key);
    track("key", combo, null, { in: nameOf(ev.target) || undefined });
  }, true);

  // Timings (an event's ms) are waits a person feels; how long something stayed open goes in its data instead.
// Dialogs (the palette, settings): open, and how long they were open. The palette also: how soon its rows
  // were in, and how soon each search's answer was.
  const opened = new Map();
  const results = document.getElementById("results"), q = document.getElementById("q");
  function rowsIn(start, warm) {
    track("picker", "open", now() - start, { warm, scope: (q && q.value.trim().split(/\s+/)[0]) || undefined });
  }
  for (const d of document.querySelectorAll("dialog")) {
    new MutationObserver(() => {
      const name = "dialog#" + (d.id || "?");
      if (d.open && !opened.has(d)) {
        const start = now();
        opened.set(d, start);
        track("open", name);
        if (d.id === "palette" && results) {
          let done = false;
          const seen = new MutationObserver(() => {
            if (done || !results.querySelector(".item, .empty")) return;
            done = true; seen.disconnect(); rowsIn(start, false);
          });
          seen.observe(results, { childList: true });
          requestAnimationFrame(() => requestAnimationFrame(() => {
            if (!done && results.querySelector(".item, .empty")) { done = true; seen.disconnect(); rowsIn(start, true); }
          }));
          setTimeout(() => seen.disconnect(), 10000);
        }
      } else if (!d.open && opened.has(d)) {
        track("close", name, null, { open_ms: Math.round(now() - opened.get(d)) });
        opened.delete(d);
      }
    }).observe(d, { attributes: true, attributeFilter: ["open"] });
  }
  let typedAt = 0;
  if (q) q.addEventListener("input", () => { typedAt = now(); });

  // htmx requests: each one's route, status and time, and what asked for it.
  const started = new WeakMap();
  const path = (detail) => {
    const p = (detail.requestConfig && detail.requestConfig.path) || (detail.pathInfo && detail.pathInfo.requestPath) || "";
    return p.split("?")[0];
  };
  document.body.addEventListener("htmx:beforeRequest", (ev) => { started.set(ev.detail.xhr, now()); });
  let sentAt = 0;
  document.body.addEventListener("htmx:afterRequest", (ev) => {
    const d = ev.detail, at = started.get(d.xhr);
    const verb = ((d.requestConfig && d.requestConfig.verb) || "get").toUpperCase();
    const p = path(d);
    const status = d.xhr ? d.xhr.status : 0;
    track("req", verb + " " + p, at != null ? now() - at : null, { status, by: nameOf(d.elt) || undefined });
    if (!d.successful) track("error", "req " + verb + " " + p, null, { status });
    if (p === "/ui/send" && d.successful) sentAt = now();
  });
  document.body.addEventListener("htmx:afterSettle", (ev) => {
    if (ev.detail && ev.detail.target === results && typedAt) {
      track("picker", "search", now() - typedAt, { qlen: q ? q.value.length : undefined });
      typedAt = 0;
    }
  });
  for (const name of ["htmx:sendError", "htmx:swapError", "htmx:targetError"]) {
    document.body.addEventListener(name, (ev) => track("error", name.slice(5), null, { path: ev.detail ? path(ev.detail) || undefined : undefined }));
  }
  // A part an event updates that the page does not have: which one, and what the page held then.
  const count = (id) => { const el = document.getElementById(id); return el ? el.childElementCount : -1; };
  document.body.addEventListener("htmx:oobErrorNoTarget", (ev) => {
    const d = ev.detail || {};
    track("error", "oobErrorNoTarget", null, { sel: String(d.target || "").slice(0, 80), log: count("log"), past: count("past"),
      logs: document.querySelectorAll("#log").length });
  });

  // The event stream: up and down, and how long it was down.
  let downAt = 0, firstUp = true;
  document.body.addEventListener("htmx:sseOpen", () => {
    if (firstUp) {
      firstUp = false;
      track("perf", "sse_open", now());
      // What the replay drew: the log's entries a moment after the stream opened.
      setTimeout(() => { if (log) track("perf", "log_entries", null, { n: log.childElementCount, users: log.querySelectorAll(":scope > .msg.user").length }); }, 1500);
    }
    else if (downAt) track("sse", "outage", now() - downAt);
    downAt = 0;
  });
  document.body.addEventListener("htmx:sseError", () => { if (!downAt) { downAt = now(); track("sse", "down"); } });

  // The log: how soon the first part of it was in, and how soon a reply showed after a send.
  let log = document.getElementById("log"), live = document.getElementById("live");
  let firstLog = true;
  // An empty session's log stays empty: it is shown once the stream's replay is in (its first message; nothing came in
  // the 300 ms after it). Without this, first_log waited for the session's first new part, seconds later.
  document.body.addEventListener("htmx:sseMessage", function once() {
    document.body.removeEventListener("htmx:sseMessage", once);
    const at = now();
    setTimeout(() => { if (firstLog && log && !log.childElementCount) { firstLog = false; track("perf", "first_log", at, { empty: true }); } }, 300);
  });
  const painted = new MutationObserver(() => {
    if (firstLog && log && log.childElementCount) { firstLog = false; track("perf", "first_log", now()); }
    // The reply, not the person's own message echoed back: live words, or a part of the log that is not theirs.
    const last = log && log.lastElementChild;
    const replied = (live && live.textContent.trim()) || (last && last.matches(".msg, details, .tool, .run") && !last.matches(".user, .from"));
    if (sentAt && replied) { track("reply", "first_paint", now() - sentAt); sentAt = 0; }
  });
  if (log) painted.observe(log, { childList: true });
  // The log going empty (or nearly) at once: what it held, and the event that did it.
  let held = 0, lastEvent = null;
  document.body.addEventListener("htmx:sseBeforeMessage", (ev) => {
    const e = ev.detail || {};
    const head = typeof e.data === "string" ? (e.data.match(/^<[a-z]+(?: (?:id|class|hx-swap-oob)="[^"]*")*/) || [""])[0] : "";
    lastEvent = { type: e.type, id: e.lastEventId, bytes: typeof e.data === "string" ? e.data.length : 0, head: head.slice(0, 120) };
  });
  const emptied = new MutationObserver(() => {
    const n = log.childElementCount;
    if (held >= 6 && n <= 1) track("error", "log_emptied", null, { before: held, after: n, event: lastEvent || undefined });
    held = n;
  });
  if (log) emptied.observe(log, { childList: true });
  if (live) painted.observe(live, { childList: true, characterData: true, subtree: true });
  // Another session's view swapped in (app.js): its log and live box are watched in place of the old ones.
  document.body.addEventListener("htmx:load", (ev) => {
    if (!ev.detail || !ev.detail.elt || ev.detail.elt.id !== "view") return;
    painted.disconnect();
    emptied.disconnect();
    log = document.getElementById("log");
    live = document.getElementById("live");
    held = 0;
    if (log) { painted.observe(log, { childList: true }); emptied.observe(log, { childList: true }); }
    if (live) painted.observe(live, { childList: true, characterData: true, subtree: true });
  });

  // The on-screen keyboard (app.js marks <html class="kb">), and toasts.
  let kb = document.documentElement.classList.contains("kb"), kbAt = now();
  new MutationObserver(() => {
    const up = document.documentElement.classList.contains("kb");
    if (up === kb) return;
    track("kb", up ? "show" : "hide", null, { after_ms: Math.round(now() - kbAt), h: window.visualViewport ? Math.round(visualViewport.height) : undefined });
    kb = up; kbAt = now();
  }).observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });
  const notice = document.getElementById("notice");
  if (notice) {
    new MutationObserver((list) => {
      for (const m of list) for (const n of m.addedNodes) {
        if (!(n instanceof Element)) continue;
        const bad = n.classList.contains("bad") || !!n.querySelector(".bad");
        track(bad ? "error" : "toast", "toast", null, { text: (n.textContent || "").trim().slice(0, 120) });
      }
    }).observe(notice, { childList: true });
  }

  // Errors of the page itself.
  addEventListener("error", (ev) => {
    if (!(ev instanceof ErrorEvent)) return;
    track("error", "js", null, { msg: String(ev.message).slice(0, 200), at: (ev.filename || "").split("/").pop() + ":" + ev.lineno });
  });
  addEventListener("unhandledrejection", (ev) => {
    track("reject", "promise", null, { msg: String(ev.reason && ev.reason.message || ev.reason).slice(0, 200) });
  });
  document.addEventListener("securitypolicyviolation", (ev) => {
    track("csp", ev.violatedDirective, null, { blocked: String(ev.blockedURI).slice(0, 120) });
  });

  const ver = (sel, attr) => { const el = document.querySelector(sel); const m = el && /[?&]v=([0-9a-f]+)/.exec(el.getAttribute(attr)); return m ? m[1] : undefined; };
  // The visit: what kind of screen, and how soon the page painted and was ready.
  const nav = performance.getEntriesByType("navigation")[0];
  track("view", location.pathname.replace(/\/\d+/g, "/:id"), null, {
    nav: nav ? nav.type : undefined, w: innerWidth, h: innerHeight, dpr: devicePixelRatio,
    touch: matchMedia("(pointer: coarse)").matches, app: matchMedia("(display-mode: standalone)").matches,
    theme: document.documentElement.dataset.theme, sw: !!(navigator.serviceWorker && navigator.serviceWorker.controller),
    net: navigator.connection ? navigator.connection.effectiveType : undefined,
    // What the page ran: its scripts' and styles' content versions (index.html names them "?v=<hash>"), and
    // whether the page itself came from the service worker's cache (no bytes over the network).
    js: ver("script[src^='/app.js']", "src"), css: ver("link[href^='/app.css']", "href"),
    cached: nav ? nav.transferSize === 0 && nav.decodedBodySize > 0 : undefined,
  });
  // The service worker's cache (its name carries its version), where one controls the page.
  if (navigator.serviceWorker && navigator.serviceWorker.controller && window.caches) {
    caches.keys().then((keys) => track("sw", "cache", null, { keys: keys.join(",").slice(0, 200) }), () => {});
  }
  let lcp = 0, longs = 0, longMs = 0;
  try { new PerformanceObserver((l) => { for (const e of l.getEntries()) lcp = e.startTime; }).observe({ type: "largest-contentful-paint", buffered: true }); } catch (err) { /* not here */ }
  try { new PerformanceObserver((l) => { for (const e of l.getEntries()) { longs++; longMs += e.duration; } }).observe({ type: "longtask", buffered: true }); } catch (err) { /* not here */ }
  addEventListener("load", () => setTimeout(() => {
    if (nav) {
      track("perf", "ttfb", nav.responseStart);
      track("perf", "dom_ready", nav.domContentLoadedEventEnd);
      track("perf", "load", nav.loadEventEnd || now());
    }
    for (const p of performance.getEntriesByType("paint")) track("perf", p.name === "first-contentful-paint" ? "fcp" : "first_paint", p.startTime);
    if (lcp) track("perf", "lcp", lcp);
    if (longs) track("perf", "long_tasks", longMs, { count: longs });
  }, 1500));

  // Hidden: how long it was shown, and the batch goes now.
  let shownAt = now();
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) { track("vis", "hidden", null, { shown_ms: Math.round(now() - shownAt) }); flush(true); }
    else { shownAt = now(); track("vis", "shown"); }
  });
  addEventListener("pagehide", () => flush(true));
})();
