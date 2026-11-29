"use strict";
// The composer lab (/lab.html): the agent page's header, log and composer with no server behind them, to try
// the on-screen keyboard alone. The URL picks a layout (how the page meets the keyboard) and an element (what
// the text is typed into); the Lab button lists them. A HUD shows the viewport's numbers; "Mark" sends the
// last 3 s of them to the events store (cmd-k Events, kind "lab"), "Copy" puts them on the clipboard.
//   layout=current  app.js as of this commit: body follows the visual viewport, page pinned to the top, swipes guarded
//   layout=none     no script at all: app.css and iOS alone
//   layout=follow   as current, but the page rides iOS's pan (translate by visualViewport.pageTop), never fights it
//   layout=doc      the document scrolls, as a long form does; iOS brings the composer into view itself
//   layout=top      the composer sits under the header, so a focus never needs a pan
//   layout=sheet    a tap on the composer opens a writing sheet that starts at the top of the screen
//   layout=prompt   a tap on the composer opens the browser's own prompt() box
//   el=textarea | textarea-plain | plaintext | rich | text | search    keep=0 lets Send take the focus
const $ = (id) => document.getElementById(id);
const P = new URLSearchParams(location.search);
const LAYOUTS = ["current", "none", "follow", "doc", "top", "sheet", "prompt"];
const ELEMENTS = ["textarea", "textarea-plain", "plaintext", "rich", "text", "search"];
const layout = LAYOUTS.includes(P.get("layout")) ? P.get("layout") : "current";
const kind = ELEMENTS.includes(P.get("el")) ? P.get("el") : "textarea";
const keep = P.get("keep") !== "0";
const track = (name, data) => { if (window.agentEvent) window.agentEvent("lab", name, null, Object.assign({ layout, el: kind }, data || {})); };
document.documentElement.classList.add("lab-" + layout);

// The element, as app.js's chooseInput builds it.
(function chooseInput() {
  const old = $("text");
  if (layout === "sheet" || layout === "prompt") {
    const tap = document.createElement("div");
    tap.id = "text";
    tap.className = "tap";
    tap.dataset.placeholder = old.placeholder;
    tap.setAttribute("role", "button");
    old.replaceWith(tap);
    return;
  }
  if (kind === "textarea") return;
  if (kind === "textarea-plain") {
    for (const [k, v] of [["autocomplete", "off"], ["autocorrect", "off"], ["autocapitalize", "off"], ["spellcheck", "false"]]) old.setAttribute(k, v);
    return;
  }
  let el;
  if (kind === "plaintext" || kind === "rich") {
    el = document.createElement("div");
    el.setAttribute("contenteditable", kind === "rich" ? "true" : "plaintext-only");
    el.setAttribute("role", "textbox");
    el.setAttribute("aria-multiline", "true");
    el.dataset.placeholder = old.placeholder;
  } else {
    el = document.createElement("input");
    el.type = kind;
    el.placeholder = old.placeholder;
    el.autocomplete = "off";
    el.setAttribute("enterkeyhint", "send");
  }
  el.id = "text";
  old.replaceWith(el);
})();

const scroller = $("scroller"), log = $("log"), box = $("text"), form = $("form"), jump = $("jump"), hud = $("hud");
const editable = !("value" in box);
const val = () => editable ? box.innerText.replace(/\n$/, "") : box.value;
const setVal = (t) => { if (editable) box.textContent = t; else box.value = t; grow(); };
const coarse = matchMedia("(pointer: coarse), (hover: none)").matches || navigator.maxTouchPoints > 0;
const vv = window.visualViewport;

// ---- The log: enough to scroll, and a reply after each send.
const WORDS = "the keyboard rises and the page should stay still while the composer rides right on top of the keys".split(" ");
function para(n, seed) {
  const out = [];
  for (let i = 0; i < n; i++) out.push(WORDS[(i * 7 + seed * 3) % WORDS.length]);
  return out.join(" ") + ".";
}
function add(cls, text) {
  const d = document.createElement("div");
  d.className = "msg " + cls;
  d.textContent = text;
  log.append(d);
  mirror();
  return d;
}
for (let i = 0; i < 14; i++) { add("user", "prompt " + (i + 1) + ": " + para(8, i)); add("assistant md", para(40 + (i % 3) * 20, i + 5)); }
let stuck = true;
const atEnd = () => scroller.scrollTop + scroller.clientHeight >= scroller.scrollHeight - 48;
scroller.addEventListener("scroll", () => { stuck = atEnd(); jump.hidden = stuck; }, { passive: true });
new MutationObserver(() => { if (stuck) scroller.scrollTop = scroller.scrollHeight; }).observe(log, { childList: true, subtree: true });
jump.addEventListener("click", () => { scroller.scrollTop = scroller.scrollHeight; stuck = true; jump.hidden = true; });
requestAnimationFrame(() => { scroller.scrollTop = scroller.scrollHeight; if (layout === "doc") scrollTo(0, document.body.scrollHeight); });

function send(text) {
  text = (text || "").trim();
  if (!text) return;
  add("user", text);
  const t0 = performance.now();
  setTimeout(() => add("assistant md", "reply to “" + text.slice(0, 40) + "”: " + para(30, text.length)), 500);
  // Did the keyboard stay? Check once the send's own focus moves are done.
  setTimeout(() => track("send", { kept: document.activeElement === box || document.activeElement === sheetText, ms: Math.round(performance.now() - t0) }), 80);
}

// ---- The composer: grows with its text; Enter sends on a desktop; Send keeps the focus when keep=1.
function grow() {
  if (box.tagName !== "TEXTAREA") return;
  box.style.height = "auto";
  box.style.height = Math.min(box.scrollHeight, innerHeight * 0.4) + "px";
}
box.addEventListener("input", grow);
box.addEventListener("keydown", (ev) => {
  if (ev.key === "Enter" && !ev.shiftKey && !ev.isComposing && (!coarse || box.tagName === "INPUT")) { ev.preventDefault(); submit(); }
});
form.addEventListener("submit", (ev) => { ev.preventDefault(); submit(); });
function submit() { const t = val(); setVal(""); send(t); }
if (keep) {
  form.addEventListener("pointerdown", (ev) => {
    if (ev.target instanceof Element && ev.target.closest("#actions button") && document.activeElement === box) ev.preventDefault();
  });
}

// ---- Layouts.
const root = document.documentElement;
let tallest = 0;
// "current" and "follow": the body follows the visual viewport's height (app.js's fit()).
function fit() {
  if (vv) {
    document.body.style.height = Math.round(vv.height) + "px";
    root.style.setProperty("--vvh", Math.round(vv.height) + "px");
  }
  if (layout === "current" && scrollY) scrollTo(0, 0);
  root.style.setProperty("--form-h", form.offsetHeight + "px");
  const typing = document.activeElement && document.activeElement.matches("textarea, input, [contenteditable]");
  if (vv) tallest = typing ? Math.max(tallest, Math.round(vv.height)) : Math.round(vv.height);
  root.classList.toggle("kb", !!vv && Math.max(tallest, innerHeight) - vv.height > 120);
  if (stuck) scroller.scrollTop = scroller.scrollHeight;
}
// "follow": iOS pans the visual viewport over the page to show the focused field; instead of scrolling back,
// the body moves with the visual viewport, so on the screen nothing moves.
let followRaf = 0;
function follow() {
  cancelAnimationFrame(followRaf);
  followRaf = requestAnimationFrame(() => { document.body.style.transform = "translateY(" + Math.round(vv.pageTop) + "px)"; });
}
if (layout === "current" || layout === "follow") {
  if (vv) vv.addEventListener("resize", fit);
  addEventListener("resize", fit);
  new ResizeObserver(fit).observe(form);
  fit();
  if (layout === "follow" && vv) { vv.addEventListener("scroll", follow); vv.addEventListener("resize", follow); }
  guardSwipes();
}
if (layout === "top" || layout === "sheet") {
  const size = () => root.style.setProperty("--vvh", Math.round(vv ? vv.height : innerHeight) + "px");
  if (vv) vv.addEventListener("resize", size);
  size();
  if (layout === "top" && vv) {
    vv.addEventListener("resize", () => { document.body.style.height = Math.round(vv.height) + "px"; });
  }
}

// app.js's swipe guard: a swipe on what does not scroll does not drag the page, nor one past a scroller's end.
function guardSwipes() {
  const SCROLLS = "#scroller, pre";
  let y0 = 0, x0 = 0;
  document.addEventListener("touchstart", (ev) => { y0 = ev.touches[0].clientY; x0 = ev.touches[0].clientX; }, { passive: true });
  document.addEventListener("touchmove", (ev) => {
    const t = ev.target;
    if (!(t instanceof Element)) return;
    const dy = ev.touches[0].clientY - y0, dx = ev.touches[0].clientX - x0;
    if (t === box) { if (box.scrollHeight > box.clientHeight + 1) return; ev.preventDefault(); return; }
    if (dy > 24 && Math.abs(dy) > Math.abs(dx) && document.activeElement === box && t.closest("#scroller")) box.blur();
    const el = t.closest(SCROLLS);
    if (!el) { ev.preventDefault(); return; }
    if (Math.abs(dx) > Math.abs(dy)) return;
    const top = el.scrollTop <= 0, end = el.scrollTop + el.clientHeight >= el.scrollHeight - 1;
    if ((dy > 0 && top) || (dy < 0 && end)) ev.preventDefault();
  }, { passive: false });
}

// "sheet": the writing sheet. iOS raises the keyboard only for a focus inside the tap's own handler.
function mirror() {
  const sheet = $("sheet"), sheetLog = $("sheet-log");
  if (!sheet || sheet.hidden) return;
  const last = [...log.children].slice(-4).map((m) => { const d = document.createElement("div"); d.className = m.className; d.textContent = m.textContent; return d; });
  sheetLog.replaceChildren(...last);
  sheetLog.scrollTop = sheetLog.scrollHeight;
}
const sheet = $("sheet"), sheetText = $("sheet-text"), sheetNote = $("sheet-note");
if (layout === "sheet") {
  box.addEventListener("click", () => { sheet.hidden = false; sheetText.focus(); mirror(); track("sheet-open"); });
  $("sheet-close").addEventListener("click", () => { sheetText.blur(); sheet.hidden = true; });
  const sheetSend = () => { const t = sheetText.value; sheetText.value = ""; send(t); sheetNote.textContent = "sent"; setTimeout(() => { sheetNote.textContent = ""; }, 900); };
  $("sheet-send").addEventListener("pointerdown", (ev) => { if (keep && document.activeElement === sheetText) ev.preventDefault(); });
  $("sheet-send").addEventListener("click", sheetSend);
  sheetText.addEventListener("keydown", (ev) => { if (ev.key === "Enter" && !ev.shiftKey && !coarse) { ev.preventDefault(); sheetSend(); } });
  if (vv) vv.addEventListener("scroll", () => { sheet.style.transform = "translateY(" + Math.round(vv.pageTop) + "px)"; });
}
// "prompt": the browser's own text box. One line, but iOS draws it natively: no page under the keys to move.
if (layout === "prompt") {
  box.addEventListener("click", () => {
    const t = prompt("Ask the agent", "");
    track("prompt", { got: t != null });
    if (t != null) send(t);
  });
}

// ---- The HUD: the viewport's numbers, each frame. gap > 0 is space between the composer and the keys;
// gap < 0 is composer hidden under them. "moves" counts reversals of the composer's top in the last 3 s:
// a bob or an oscillation shows as a count that climbs while no one types.
const ring = [];
let hudOn = false;
try { hudOn = localStorage.getItem("lab-hud") !== "off"; } catch (err) { /* no storage */ }
function sample() {
  const r = form.getBoundingClientRect();
  const vh = vv ? vv.height : innerHeight, vt = vv ? vv.offsetTop : 0, pt = vv ? vv.pageTop : scrollY;
  const s = { t: Math.round(performance.now()), vh: Math.round(vh), vt: Math.round(vt), pt: Math.round(pt), sy: Math.round(scrollY),
    ih: innerHeight, top: Math.round(r.top), bot: Math.round(r.bottom), gap: Math.round(vt + vh - r.bottom),
    f: document.activeElement === box || document.activeElement === sheetText ? 1 : 0 };
  const last = ring[ring.length - 1];
  if (!last || last.vh !== s.vh || last.vt !== s.vt || last.sy !== s.sy || last.top !== s.top || last.f !== s.f) ring.push(s);
  while (ring.length && ring[0].t < s.t - 3000) ring.shift();
  return s;
}
function moves() {
  let n = 0, dir = 0;
  for (let i = 1; i < ring.length; i++) {
    const d = ring[i].top - ring[i - 1].top;
    if (Math.abs(d) < 1) continue;
    const sgn = Math.sign(d);
    if (dir && sgn !== dir) n++;
    dir = sgn;
  }
  return n;
}
function frame() {
  const s = sample();
  if (hudOn) {
    const m = moves();
    hud.hidden = false;
    hud.classList.toggle("bad", m > 2 || (s.f && Math.abs(s.gap) > 2 && layout !== "top" && layout !== "sheet"));
    hud.textContent = layout + " · " + kind + (keep ? "" : " · keep=0") +
      "\nvv h " + s.vh + " top " + s.vt + " page " + s.pt + "\ninner " + s.ih + " scrollY " + s.sy +
      "\ncomposer " + s.top + "–" + s.bot + "\ngap " + s.gap + "  moves " + m + (root.classList.contains("kb") ? "  kb" : "") +
      "\nfocus " + (s.f ? "yes" : "no") + "  " + (standalone ? "standalone" : "browser");
  } else hud.hidden = true;
  requestAnimationFrame(frame);
}
const standalone = navigator.standalone === true || matchMedia("(display-mode: standalone)").matches;
requestAnimationFrame(frame);
$("hud-toggle").addEventListener("click", () => {
  hudOn = !hudOn;
  try { localStorage.setItem("lab-hud", hudOn ? "on" : "off"); } catch (err) { /* no storage */ }
});
// The numbers a while after a focus, when the keyboard has settled: what the page ends at.
document.addEventListener("focusin", () => {
  setTimeout(() => { const s = sample(); track("settled", { vh: s.vh, vt: s.vt, sy: s.sy, ih: s.ih, top: s.top, gap: s.gap, moves: moves() }); }, 700);
});
track("open", { standalone, ua: navigator.userAgent.slice(0, 160), w: screen.width, h: screen.height });

// The samples, compact: "t:vh/vt/sy/top/gap/f" each, newest last.
const compact = () => ring.map((s) => (s.t % 100000) + ":" + s.vh + "/" + s.vt + "/" + s.sy + "/" + s.top + "/" + s.gap + "/" + s.f).join(" ");
function mark() {
  const all = compact();
  const parts = all.match(/.{1,800}(\s|$)/g) || [""];
  parts.slice(-4).forEach((p, i) => track("mark", { part: i, moves: moves(), s: p.trim() }));
  note("Marked: the last 3 s went to Events.");
}
async function copy() {
  const text = layout + " " + kind + " " + navigator.userAgent + "\n" + compact();
  try { await navigator.clipboard.writeText(text); note("Copied."); } catch (err) { note("Copy failed: " + err.message); }
}

// ---- Dictation: the browser's speech recognition (where there is one) writes into the composer.
let rec = null;
function dictate() {
  const R = window.SpeechRecognition || window.webkitSpeechRecognition;
  if (!R) { note("No speech recognition here."); track("dictate", { ok: false }); return; }
  if (rec) { rec.stop(); return; }
  rec = new R();
  rec.interimResults = true;
  rec.continuous = true;
  const start = val() ? val() + " " : "";
  rec.onresult = (ev) => { let t = ""; for (const r of ev.results) t += r[0].transcript; setVal(start + t); };
  rec.onerror = (ev) => { note("Dictation: " + ev.error); track("dictate", { ok: false, why: ev.error }); };
  rec.onend = () => { rec = null; note("Dictation ended."); };
  rec.start();
  track("dictate", { ok: true });
  note("Listening… tap Dictate again to stop.");
}

// ---- The Lab panel: each choice is a link (a reload with the new URL).
const lab = $("lab"), body = $("lab-body");
let noteEl = null;
function note(t) { if (noteEl) noteEl.textContent = t; track("note", { t }); }
function link(params, label, on) {
  const a = document.createElement("a");
  const p = new URLSearchParams({ layout, el: kind });
  if (!keep) p.set("keep", "0");
  for (const [k, v] of Object.entries(params)) { if (v == null) p.delete(k); else p.set(k, v); }
  a.href = "/lab.html?" + p.toString();
  a.textContent = label;
  if (on) a.className = "on";
  return a;
}
function group(title, nodes) {
  const h = document.createElement("h3");
  h.textContent = title;
  const d = document.createElement("div");
  d.className = "opts";
  d.append(...nodes);
  body.append(h, d);
}
function button(label, fn) {
  const b = document.createElement("button");
  b.type = "button";
  b.textContent = label;
  b.addEventListener("click", fn);
  return b;
}
group("Layout", LAYOUTS.map((l) => link({ layout: l }, l, l === layout)));
group("Element", ELEMENTS.map((e) => link({ el: e }, e, e === kind)));
group("Send keeps the keyboard", [link({ keep: null }, "yes", keep), link({ keep: "0" }, "no", !keep)]);
const acts = document.createElement("div");
acts.className = "acts";
acts.append(button("Mark", () => { mark(); }), button("Copy", copy), button("Dictate", () => { lab.close(); dictate(); }));
const back = document.createElement("a");
back.href = "/";
back.textContent = "Back to the agent";
const h = document.createElement("h3");
h.textContent = "Do";
noteEl = document.createElement("p");
body.append(h, acts, noteEl, back);
// Mark from the header too, without taking the focus (so the keyboard stays as it was).
$("mark").addEventListener("pointerdown", (ev) => ev.preventDefault());
$("mark").addEventListener("click", mark);
$("open-lab").addEventListener("click", () => { lab.showModal(); });
$("lab-close").addEventListener("click", () => lab.close());
