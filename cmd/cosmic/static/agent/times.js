"use strict";
// Times. The server stamps each prompt and reply with an empty <time class="ts" datetime> (when it came, in UTC;
// kept with the message, so a reload or a kept session shows the same). Here each stamp gets its words, in local
// time and short:
//   a prompt   "14:02 · 3m ago", and "2h later · " ahead of it after a long quiet gap;
//   a reply    "14:05 · +2m 10s", how long after the turn's prompt it came.
// The full date is its title. /times on (a cookie) shows every stamp; else the hovered or current cell's time is
// on its copy bar (app.js's "cellbar" event), and on a touch screen a tapped message shows its own.
// To remove it: delete this file, its <script> in index.html, its FILES row in agent_serve.tl, and the "Times"
// block of app.css.
(() => {
  const root = document.documentElement;
  const cookie = () => /(?:^|;\s*)agent_times=on(?:;|$)/.test(document.cookie);
  root.classList.toggle("times", cookie());
  // A gap this long or longer between a turn and the next prompt is named on the prompt.
  const QUIET = 15 * 60;
  const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const two = (n) => String(n).padStart(2, "0");

  // "14:02" today, "Sun 14:02" this week, "Nov 3 14:02" this year, else "Nov 3 2025".
  function clock(d, now) {
    const hm = two(d.getHours()) + ":" + two(d.getMinutes());
    if (d.toDateString() === now.toDateString()) return hm;
    if (now - d < 6 * 86400e3 && now >= d) return DAYS[d.getDay()] + " " + hm;
    const md = MONTHS[d.getMonth()] + " " + d.getDate();
    return d.getFullYear() === now.getFullYear() ? md + " " + hm : md + " " + d.getFullYear();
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
  const full = new Intl.DateTimeFormat(undefined, { weekday: "short", year: "numeric", month: "short", day: "numeric",
    hour: "2-digit", minute: "2-digit", second: "2-digit" });

  // A stamp opens a turn when it is a prompt's (not a steer's), a peer's message or a child's report.
  const opens = (t) => !!t.parentElement && (t.parentElement.matches(".msg.user:not(.steer), .msg.peer") ||
    !!t.closest("details.msg.report"));

  function fill() {
    const now = new Date();
    for (const log of document.querySelectorAll("#log, #past")) {
      let start = 0, last = 0;
      for (const t of log.querySelectorAll("time.ts")) {
        const at = Date.parse(t.getAttribute("datetime") || "");
        if (Number.isNaN(at)) continue;
        const d = new Date(at), s = at / 1000;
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
    }
    barTime();
  }

  // New stamps arrive with log events and kept-session pages; "ago" goes stale, so stamps are written again
  // now and then, and when one is about to show.
  let queued = false;
  const soon = () => { if (queued) return; queued = true; requestAnimationFrame(() => { queued = false; fill(); }); };
  document.body.addEventListener("htmx:afterSettle", soon);
  document.body.addEventListener("htmx:sseMessage", soon);
  document.addEventListener("pointerover", (ev) => { if (ev.target instanceof Element && ev.target.closest(".msg")) soon(); }, { passive: true });
  setInterval(() => { if (!document.hidden) fill(); }, 30e3);
  document.addEventListener("visibilitychange", () => { if (!document.hidden) fill(); });
  // The /times function, from its answer's HX-Trigger: the cookie is set already.
  document.body.addEventListener("times", (ev) => { root.classList.toggle("times", !!(ev.detail && ev.detail.on)); fill(); });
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
  // T, while browsing the log (a cell is current), shows or hides them all for this page.
  document.addEventListener("keydown", (ev) => {
    if (ev.key !== "t" || ev.metaKey || ev.ctrlKey || ev.altKey || ev.repeat) return;
    const at = ev.target;
    if (at instanceof Element && at.closest("input, textarea, select, [contenteditable], dialog")) return;
    if (!document.querySelector("#log .cur, #past .cur")) return;
    ev.preventDefault();
    ev.stopImmediatePropagation();
    root.classList.toggle("times");
    fill();
  }, true);
  fill();
})();
