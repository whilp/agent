"use strict";
// Times. The server stamps each prompt and reply with an empty <time class="ts" datetime> (when it came, in UTC;
// kept with the message, so a reload or a kept session shows the same). Here each stamp gets its words, in local
// time and short:
//   a prompt   "14:02 · 3m ago", and "2h later · " ahead of it after a long quiet gap;
//   a reply    "14:05 · +2m 10s", how long after the turn's prompt it came.
// The full date, with the time zone, is its title.
// Days: where the local day changes between two stamps (and above the first, when it is not today), a quiet line
// names the day: "Today", "Yesterday", "Friday", "Sun, Nov 22", "Sun, Nov 22, 2025". It is a <div class="day">
// put in the log here, no cell, not selectable.
// Time zones: the server stamps UTC and learns the device's zone from the agent_tz cookie (set here). The page
// writes every time and day in the device's own zone, so a page in another zone (travel, a second device) shows
// its own local times. The title names the zone the time is in
// ("PST", or "PDT" for a summer stamp), so a DST change between two stamps shows.
// The server writes the reader's choices on <html>: data-times "on" (/times on) shows every stamp, data-clock
// "12" or "24" (/hours) writes the clock so, else the language's (lang) own way; else the hovered or current cell's time is
// on its copy bar (app.js's "cellbar" event), and on a touch screen a tapped message shows its own.
// To remove it: delete this file, its <script> in index.html, its FILES row in agent_serve.tl, and the "Times"
// block of app.css.
(() => {
  const root = document.documentElement;
  const shown = (on) => { root.dataset.times = on ? "on" : "off"; };
  const cookieSet = (name, value) => {
    if (document.cookie.split(/;\s*/).includes(name + "=" + encodeURIComponent(value))) return;
    document.cookie = name + "=" + encodeURIComponent(value) + "; path=/; max-age=" + (value ? 34560000 : 0) + "; SameSite=Strict" +
      (location.protocol === "https:" ? "; Secure" : "");
  };
  // Less motion, for the server too: it then sends replies whole (data-reveal "off") from the first paint.
  const calm = matchMedia("(prefers-reduced-motion: reduce)");
  const motion = () => { if (calm.matches) cookieSet("agent_motion", "reduce"); else if (/(?:^|;\s*)agent_motion=/.test(document.cookie)) cookieSet("agent_motion", ""); };
  motion();
  calm.addEventListener("change", motion);
  // The device's zone, for the server: a cookie rides on every request, the event stream's too (which carries no
  // headers of its own), so the server can write dates in the reader's zone (the session list) and know it.
  try {
    const tz = Intl.DateTimeFormat().resolvedOptions().timeZone;
    if (tz) cookieSet("agent_tz", tz);
  } catch { /* no zone: the server uses UTC */ }
  // A gap this long or longer between a turn and the next prompt is named on the prompt.
  const QUIET = 15 * 60;
  const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const two = (n) => String(n).padStart(2, "0");

  // "14:02" today, "Sun 14:02" this week, "Nov 3 14:02" this year, else "Nov 3 2025".
  // The clock: "14:02", or "2:02 PM" where the reader asked for 12 hours (or their language writes it so).
  let hours = null;
  function hm(d) {
    if (hours === null) {
      const c = root.dataset.clock;
      hours = c === "12" ? 12 : c === "24" ? 24 : (new Intl.DateTimeFormat(root.lang || undefined, { hour: "numeric" }).resolvedOptions().hour12 ? 12 : 24);
    }
    if (hours === 24) return two(d.getHours()) + ":" + two(d.getMinutes());
    return ((d.getHours() + 11) % 12 + 1) + ":" + two(d.getMinutes()) + (d.getHours() < 12 ? " AM" : " PM");
  }
  function clock(d, now) {
    const hm_ = hm(d);
    if (d.toDateString() === now.toDateString()) return hm_;
    if (now - d < 6 * 86400e3 && now >= d) return DAYS[d.getDay()] + " " + hm_;
    const md = MONTHS[d.getMonth()] + " " + d.getDate();
    return d.getFullYear() === now.getFullYear() ? md + " " + hm_ : md + " " + d.getFullYear();
  }
  // A span of seconds: "12s", "2m 10s", "1h 5m", "3d".
  function span(s) {
    s = Math.max(0, Math.round(s));
    if (s < 60) return s + "s";
    if (s < 3600) { const m = Math.floor(s / 60), r = s % 60; return m + "m" + (r ? " " + r + "s" : ""); }
    if (s < 86400) { const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60); return h + "h" + (m ? " " + m + "m" : ""); }
    return Math.floor(s / 86400) + "d";
  }
  // How long ago, coarse: "now", "3m", "5h", "2d".
  function ago(s) {
    if (s < 45) return "now";
    if (s < 3600) return Math.max(1, Math.round(s / 60)) + "m ago";
    if (s < 86400) return Math.round(s / 3600) + "h ago";
    return Math.round(s / 86400) + "d ago";
  }
  const full = new Intl.DateTimeFormat(root.lang || undefined, { weekday: "short", year: "numeric", month: "short", day: "numeric",
    hour: "2-digit", minute: "2-digit", second: "2-digit", timeZoneName: "short" });
  const WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
  const dayKey = (d) => d.getFullYear() * 10000 + d.getMonth() * 100 + d.getDate();
  // A day's name, from today's: "Today", "Yesterday", "Friday" this week, "Sun, Nov 22", "Sun, Nov 22, 2025".
  function dayName(d, now) {
    const midnight = (x) => new Date(x.getFullYear(), x.getMonth(), x.getDate());
    const days = Math.round((midnight(now) - midnight(d)) / 86400e3);
    if (days === 0) return "Today";
    if (days === 1) return "Yesterday";
    if (days > 1 && days < 7) return WEEKDAYS[d.getDay()];
    const md = DAYS[d.getDay()] + ", " + MONTHS[d.getMonth()] + " " + d.getDate();
    return d.getFullYear() === now.getFullYear() ? md : md + ", " + d.getFullYear();
  }
  // The log's own child that holds `t`; a prompt's "Ran N actions" row above it goes with it.
  function topOf(t, log) {
    let top = t;
    while (top.parentElement && top.parentElement !== log) top = top.parentElement;
    const before = top.previousElementSibling;
    return before && before.matches("details.calls") ? before : top;
  }

  // A stamp opens a turn when it is a prompt's (not a steer's), a peer's message or a child's report.
  const opens = (t) => !!t.parentElement && (t.parentElement.matches(".msg.user:not(.steer), .msg.peer") ||
    !!t.closest("details.msg.report"));

  function fill() {
    const now = new Date();
    const today = dayKey(now);
    for (const log of document.querySelectorAll("#log, #past")) {
      let start = 0, last = 0, day = 0;
      const lines = new Set();
      for (const t of log.querySelectorAll("time.ts")) {
        const at = Date.parse(t.getAttribute("datetime") || "");
        if (Number.isNaN(at)) continue;
        const d = new Date(at), s = at / 1000, key = dayKey(d);
        if (key !== day && (day !== 0 || key !== today)) {
          const top = topOf(t, log);
          let line = top.previousElementSibling;
          if (!line || !line.classList.contains("day")) {
            line = document.createElement("div");
            line.className = "day";
            line.setAttribute("aria-hidden", "true");
            top.before(line);
          }
          const name = dayName(d, now);
          if (line.textContent !== name) line.textContent = name;
          lines.add(line);
        }
        day = key;
        let text = clock(d, now);
        if (opens(t)) {
          const gap = last ? s - last : 0;
          text = (gap >= QUIET ? span(gap) + " later · " : "") + text + " · " + ago(now / 1000 - s);
          start = s;
        } else if (start) {
          text += " · +" + span(s - start);
        }
        last = s;
        if (t.textContent !== text) t.textContent = text;
        const title = full.format(d);
        if (t.title !== title) t.title = title;
      }
      // A day's line whose day went (a cleared log, a reply moved) goes too.
      for (const line of log.querySelectorAll(":scope > .day")) if (!lines.has(line)) line.remove();
    }
    barTime();
    applyOpened();
    // Read on another page past the New line: it goes.
    const read = document.getElementById("read"), line = document.getElementById("unread");
    if (read && line && Number(read.dataset.at || 0) >= Number(line.dataset.after || Infinity)) line.remove();
  }

  // New stamps arrive with log events and kept-session pages; "ago" goes stale, so stamps are written again
  // now and then, and when one is about to show.
  let queued = false;
  const soon = () => { if (queued) return; queued = true; requestAnimationFrame(() => { queued = false; fill(); }); };
  document.body.addEventListener("htmx:afterSettle", soon);
  document.body.addEventListener("htmx:sseMessage", soon);
  // A mouse only: on iOS a tap's hover that changes the page (a day's line, the New line) eats the tap.
  document.addEventListener("pointerover", (ev) => { if (ev.pointerType === "mouse" && ev.target instanceof Element && ev.target.closest(".msg")) soon(); }, { passive: true });
  // On a touch screen a tap on a message shows its time (one at a time); a second tap hides it.
  document.addEventListener("click", (ev) => {
    if (!matchMedia("(hover: none)").matches || !(ev.target instanceof Element)) return;
    const el = ev.target.closest("#log > .msg, #past > .msg");
    if (el && !el.querySelector(":scope > time.ts, :scope > summary > time.ts")) return;
    for (const one of document.querySelectorAll(".msg.stamped")) if (one !== el) one.classList.remove("stamped");
    if (el) { fill(); el.classList.toggle("stamped"); }
  });
  setInterval(() => { if (!document.hidden) fill(); }, 30e3);
  document.addEventListener("visibilitychange", () => { if (!document.hidden) fill(); });
  // The /times function, from its answer's HX-Trigger: the cookie is set already.
  document.body.addEventListener("times", (ev) => { shown(!!(ev.detail && ev.detail.on)); fill(); });
  // The /hours function: its cookie is set; the page writes its times again.
  document.body.addEventListener("clock", (ev) => { root.dataset.clock = (ev.detail && ev.detail.clock) || ""; hours = null; fill(); });
  // The copy bar of a cell: its time first, where it has one.
  let when = null, barCell = null;
  function barTime() {
    if (!when) return;
    const t = barCell && (barCell.querySelector(":scope > time.ts, :scope > summary > time.ts"));
    when.hidden = !t;
    if (t) { when.textContent = t.textContent; when.title = t.title; }
  }
  document.addEventListener("cellbar", (ev) => {
    const { bar, cell } = ev.detail || {};
    if (!bar) return;
    if (!when) { when = document.createElement("span"); when.className = "when"; bar.prepend(when); }
    barCell = cell;
    fill();
  });
  // T (the key table's "times", build/agent_keys.tl, which /keys changes), while browsing the log (a cell is
  // current), shows or hides them all for this page.
  let keys = window.agentKeys || {};
  document.body.addEventListener("keys", (ev) => { if (ev.detail && typeof ev.detail === "object") keys = ev.detail; });
  const keyOf = (ev) => { const k = ev.key === " " ? "Space" : ev.key;
    return (ev.ctrlKey ? "C-" : "") + (ev.metaKey ? "M-" : "") + (ev.altKey ? "A-" : "") + (ev.shiftKey && k.length > 1 ? "S-" : "") + k; };
  document.addEventListener("keydown", (ev) => {
    const list = Array.isArray(keys.times) ? keys.times : ["t"];
    if (ev.repeat || !list.includes(keyOf(ev))) return;
    const at = ev.target;
    if (at instanceof Element && at.closest("input, textarea, select, [contenteditable], dialog")) return;
    if (!document.querySelector("#log .cur, #past .cur")) return;
    ev.preventDefault();
    ev.stopImmediatePropagation();
    shown(root.dataset.times !== "on");
    fill();
  }, true);

  // The page's id: the server gives each connection one (<span id="page" data-page>); every request names it, so
  // the server can tell this page from the reader's others.
  const pageId = () => { const el = document.getElementById("page"); return (el && el.dataset.page) || ""; };
  document.body.addEventListener("htmx:configRequest", (ev) => { const id = pageId(); if (id && ev.detail && ev.detail.headers) ev.detail.headers["x-agent-page"] = id; });
  const post = (path, form) => fetch(path, { method: "POST", credentials: "same-origin", keepalive: true,
    headers: { "x-agent-ui": "1", "x-agent-page": pageId(), "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(form).toString() }).catch(() => {});

  // Reading. The log shown, its session, and the newest stamp scrolled into view: what the reader has seen of it.
  const shownLog = () => { const past = document.getElementById("past"); return past && past.childElementCount ? past : document.getElementById("log"); };
  // By its unique id (data-id), not the number its bar shows, which counts within its project.
  const sessionOf = (log) => {
    const el = log.id === "past" ? document.querySelector("#pastbar[data-id]") : document.querySelector("#session[data-id]");
    return el ? el.dataset.id : "";
  };
  const atOf = (t) => Math.floor(Date.parse(t.getAttribute("datetime") || "") / 1000) || 0;
  function newestSeen(log) {
    let best = 0;
    const bottom = innerHeight;
    for (const t of log.querySelectorAll("time.ts")) {
      const box = (t.closest(".msg, details") || t).getBoundingClientRect();
      if (box.top < bottom && atOf(t) > best) best = atOf(t);
    }
    return best;
  }
  const sent = {};
  let readTimer = 0;
  function read() {
    if (document.hidden || readTimer) return;
    readTimer = setTimeout(() => {
      readTimer = 0;
      if (document.hidden) return;
      const log = shownLog(), session = sessionOf(log), at = newestSeen(log);
      if (!session || !at || at <= (sent[session] || 0)) return;
      sent[session] = at;
      post("/ui/read", { session, at });
    }, 1500);
  }
  addEventListener("scroll", read, { capture: true, passive: true });
  document.body.addEventListener("htmx:sseMessage", read);
  // Away and back: a New line above the first message that came while the page was hidden.
  let leftAt = 0;
  document.addEventListener("visibilitychange", () => {
    const log = document.getElementById("log");
    if (document.hidden) {
      leftAt = 0;
      for (const t of log.querySelectorAll("time.ts")) leftAt = Math.max(leftAt, atOf(t));
      return;
    }
    const first = leftAt ? [...log.querySelectorAll("time.ts")].find((t) => atOf(t) > leftAt) : null;
    if (first) {
      const old = document.getElementById("unread");
      if (old) old.remove();
      const line = document.createElement("div");
      line.id = "unread";
      line.className = "unread";
      line.textContent = "New";
      line.dataset.after = String(atOf(first));
      topOf(first, log).before(line);
    }
    read();
  });

  // Open and shut by hand: a group of actions, a box's code or output. The server keeps it, so a reload and the
  // reader's other devices draw it so. Only a toggle soon after a key or a click is the reader's: one the page
  // parses open is not.
  // What the server drew before a box was opened (the events it keeps for a reload) the page opens here, from
  // <span id="opened" data-keys>, which the server sends each page and again when another page opens one.
  let handAt = 0;
  for (const name of ["pointerdown", "keydown"]) addEventListener(name, () => { handAt = Date.now(); }, { capture: true, passive: true });
  function boxKey(d) {
    if (d.matches("details.runs:not(.calls):not(.fns):not(.msg)")) {
      const first = d.querySelector(".tool[id^='t-']");
      return first ? "g:" + first.id : "";
    }
    if (d.matches("details.code, details.output")) {
      const tool = d.closest(".tool[id^='t-']");
      return tool ? tool.id + ":" + (d.classList.contains("code") ? "code" : "output") : "";
    }
    return "";
  }
  // Each box is set once, as it comes; all again only when the server's list changes (another page opened one).
  let opened = {}, openedText = "", seen = new WeakSet();
  function applyOpened() {
    const el = document.getElementById("opened");
    const text = (el && el.dataset.keys) || "";
    if (text !== openedText) {
      openedText = text;
      seen = new WeakSet();
      try { opened = JSON.parse(text || "{}") || {}; } catch { opened = {}; }
    }
    for (const d of document.querySelectorAll("#log details, #past details")) {
      if (seen.has(d)) continue;
      seen.add(d);
      const key = boxKey(d);
      if (key && key in opened && d.open !== !!opened[key]) d.open = !!opened[key];
    }
  }
  document.addEventListener("toggle", (ev) => {
    const d = ev.target;
    if (!(d instanceof HTMLDetailsElement) || Date.now() - handAt > 1500) return;
    const key = boxKey(d);
    if (!key) return;
    opened[key] = d.open;
    post("/ui/open", { key, open: d.open ? "1" : "0" });
  }, true);

  fill();
  read();
})();
