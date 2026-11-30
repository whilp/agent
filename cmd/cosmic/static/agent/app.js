"use strict";
// The page is htmx: the server renders every message, tool box, status and "/" row, and the
// SSE extension swaps them in. This script does only what htmx does not: the keys of the
// line's "/" calls, keeping the log at its end, the composer's Enter and height, and the reload
// when the page's files change.
const $ = (id) => document.getElementById(id);
const scroller = $("scroller"), box = $("text"), form = $("form");
const jump = $("jump"), notice = $("notice");
// The composer's text; .typed on its box lights Send.
const val = () => box.value;
function typed() { box.closest(".field").classList.toggle("typed", val().trim() !== ""); }
function setVal(text) { box.value = text; typed(); }
// The caret to the end of the text.
function caretEnd() { box.setSelectionRange(box.value.length, box.value.length); }
const coarse = matchMedia("(pointer: coarse), (hover: none)").matches || navigator.maxTouchPoints > 0;

// Themes: the page's colors are tokens of app.css, one block a theme. The server sets
// <html data-theme> from a cookie, and a palette Theme row sets the cookie and sends a "theme"
// event; here the bar's color follows.
function theme(name) {
  if (name) document.documentElement.dataset.theme = name;
  const bg = getComputedStyle(document.documentElement).getPropertyValue("--bg").trim();
  for (const m of document.querySelectorAll('meta[name="theme-color"]')) m.content = bg;
}
theme();
document.body.addEventListener("theme", (ev) => theme(ev.detail && ev.detail.name));
matchMedia("(prefers-color-scheme: light)").addEventListener("change", () => theme());

// The log stays at its end while the reader is there; if they scrolled up, a button offers the end.
// It follows new content by easing toward the end, one step a frame, not by snapping: a block that
// arrives whole would otherwise move the page by its full height in one frame.
let stuck = true, following = 0;
const calm = matchMedia("(prefers-reduced-motion: reduce)");
const atEnd = () => scroller.scrollTop + scroller.clientHeight >= scroller.scrollHeight - 48;
const stopFollow = () => { if (following) { cancelAnimationFrame(following); following = 0; } };
const goal = () => scroller.scrollHeight - scroller.clientHeight;
function follow() {
  // A long way (a session just opened, its earlier cells put above) is a jump at once, before the page paints,
  // even while an ease is on its way: the log shows its end, never a scroll to it. A block or two is an ease.
  if (calm.matches || goal() - scroller.scrollTop > scroller.clientHeight) { stopFollow(); scroller.scrollTop = goal(); return; }
  if (following) return;
  const step = () => {
    const left = goal() - scroller.scrollTop;
    if (!stuck || left <= 0.5 || left > scroller.clientHeight) { following = 0; if (stuck) scroller.scrollTop = goal(); return; }
    scroller.scrollTop += Math.max(1, Math.ceil(left * 0.2));
    following = requestAnimationFrame(step);
  };
  following = requestAnimationFrame(step);
}
// Our own easing fires scroll events too; they must not decide whether the reader is at the end.
scroller.addEventListener("scroll", () => { if (following) return; stuck = atEnd(); jump.hidden = stuck; }, { passive: true });
// The reader's hand takes over at once.
for (const name of ["wheel", "touchstart", "keydown", "pointerdown"]) scroller.addEventListener(name, stopFollow, { passive: true });
// A copy bar moving from cell to cell (below) is no new content: it neither scrolls nor shows ↓ Latest.
const inBar = (n) => { const el = n instanceof Element ? n : n.parentElement; return !!el && !!el.closest("#cellbar, #codebar"); };
const barMove = (r) => inBar(r.target) || (r.type === "childList" && [...r.addedNodes, ...r.removedNodes].every((n) => n.id === "cellbar" || n.id === "codebar"));
new MutationObserver((records) => {
  if (records.every(barMove)) return;
  if (stuck) follow();
  else jump.hidden = false;
}).observe(scroller, { childList: true, subtree: true, characterData: true });

// The live answer. The server sends only the blocks that just ended and htmx appends them, so the blocks
// already shown are never rebuilt (no flash, a selection stays, nothing moves). They fade in one after another.
const live = $("live");
let shown = 0;
document.body.addEventListener("htmx:sseBeforeMessage", (ev) => {
  const e = ev.detail;
  if (ev.target === live && e && e.type === "log") shown = [...live.children].filter((n) => !n.classList.contains("typing")).length;
});
// When the message replaces the live box, the blocks the reader saw stay as they were; the ones that had not
// settled (the last, which has no blank line after it) fade in, as the live ones did.
document.body.addEventListener("htmx:sseMessage", (ev) => {
  const e = ev.detail;
  if (!e || e.type !== "log" || !shown || live.childElementCount) { if (e && e.type === "log") shown = 0; return; }
  const last = document.querySelector("#log > .msg.assistant.md:last-child");
  if (last) [...last.children].slice(shown).forEach((n) => n.classList.add("late"));
  shown = 0;
});
jump.addEventListener("click", () => { scroller.scrollTop = scroller.scrollHeight; stuck = true; jump.hidden = true; });
// A page that opens gets the log's end first, then its earlier cells, put above. A reader not at the end keeps
// the cells they look at where they are (Safari has no scroll anchoring of its own).
let above = null;
document.body.addEventListener("htmx:sseBeforeMessage", (ev) => {
  const e = ev.detail;
  above = e && e.type === "log" && typeof e.data === "string" && e.data.startsWith('<div id="log" hx-swap-oob="afterbegin">') ?
    { top: scroller.scrollTop, height: scroller.scrollHeight } : null;
});
document.body.addEventListener("htmx:sseMessage", () => {
  if (above && !stuck) scroller.scrollTop = above.top + scroller.scrollHeight - above.height;
  above = null;
});

// The on-screen keyboard: iOS keeps the layout viewport and shrinks only the visual one, and pans
// the page up to show the focused field. The body follows the visual viewport's height and the
// page is pinned back to the top, so the header stays and the composer sits right above the keys.
// The composer's height is a variable too, for what floats over the log.
const vv = window.visualViewport;
let tallest = 0;
function fit() {
  if (vv && box.value) grow(); // the line's cap follows the keyboard
  if (vv) {
    const root = document.documentElement.style;
    document.body.style.height = Math.round(vv.height) + "px";
    root.setProperty("--vvh", Math.round(vv.height) + "px");
  }
  if (scrollY) scrollTo(0, 0);
  document.documentElement.style.setProperty("--form-h", form.offsetHeight + "px");
  // With the keyboard up there is no home indicator under the composer, so no inset under it. iOS may shrink
  // innerHeight with the keyboard too, so the test is against the tallest the viewport has been.
  const typing = document.activeElement && document.activeElement.matches("textarea, input");
  if (vv) tallest = typing ? Math.max(tallest, Math.round(vv.height)) : Math.round(vv.height);
  document.documentElement.classList.toggle("kb", !!vv && Math.max(tallest, innerHeight) - vv.height > 120);
  if (stuck) scroller.scrollTop = scroller.scrollHeight;
}
// Only a resize (the keyboard) refits; iOS's own panning while a swipe settles must not be fought,
// or the page and iOS take turns moving it and it oscillates.
if (vv) vv.addEventListener("resize", fit);
addEventListener("resize", fit);
new ResizeObserver(fit).observe(form);

// A swipe on what does not scroll (the header, the composer's bar, a short composer) must not drag
// the whole page: iOS would rubber-band it, and the page would bob while the viewport settles.
// Only the log, lists, code and a composer with more text than shows may take a swipe.
const SCROLLS = "#scroller, #past, #slash, #chips, pre, .returned, .msg.md table";
// A scroller at its end must not take a swipe further either: iOS would bounce it, and the bounce
// pulls the visual viewport (and the composer) along. So a swipe past an end is stopped, and on the
// log, a swipe down with the keyboard up puts the keyboard away, as in Messages.
let touchY = 0, touchX = 0;
document.addEventListener("touchstart", (ev) => { touchY = ev.touches[0].clientY; touchX = ev.touches[0].clientX; }, { passive: true });
document.addEventListener("touchmove", (ev) => {
  const t = ev.target;
  if (!(t instanceof Element)) return;
  const dy = ev.touches[0].clientY - touchY, dx = ev.touches[0].clientX - touchX;
  if (t === box) { if (box.scrollHeight > box.clientHeight + 1) return; ev.preventDefault(); return; }
  // A swipe down anywhere on the log (a code block in it too) puts the keyboard away.
  if (dy > 24 && Math.abs(dy) > Math.abs(dx) && document.activeElement === box && t.closest("#scroller, #past")) box.blur();
  if (!t.closest(SCROLLS)) { ev.preventDefault(); return; }
  if (Math.abs(dx) > Math.abs(dy)) return;
  // A block inside the log (a code block, an output) that cannot go further this way (at its end, or one that
  // scrolls only sideways) hands the swipe to the scroller around it, as iOS would: only when none of them can
  // move is the swipe stopped. Stopping it at the inner block left the log stuck under a screenful of output.
  for (let el = t.closest(SCROLLS); el; el = el.parentElement && el.parentElement.closest(SCROLLS)) {
    const canY = el.scrollHeight > el.clientHeight + 1 && getComputedStyle(el).overflowY !== "visible";
    if (!canY) continue;
    const top = el.scrollTop <= 0, end = el.scrollTop + el.clientHeight >= el.scrollHeight - 1;
    if ((dy > 0 && !top) || (dy < 0 && !end)) return;
  }
  ev.preventDefault();
}, { passive: false });

// Send and Stop do not take the focus from the text, so the keyboard stays up after a send.
// (On the form, since the server swaps #actions whole.)
form.addEventListener("pointerdown", (ev) => {
  if (ev.target instanceof Element && ev.target.closest("#actions button") && document.activeElement === box) ev.preventDefault();
});

// The model, beside the picture button: what the header says, and a tap opens the model picker.
// (The server swaps #meta whole, so watch the header and read it afresh.)
const modelChip = $("model-chip"), effortChip = $("effort-chip"), stats = $("stats");
function showModel() {
  // A kept session's page shows that session's model and effort, from its bar; the live session's are not its.
  const own = document.querySelector("#past #pastbar[data-model]");
  const meta = own || $("meta");
  if (!meta) return;
  form.classList.toggle("kept", !!own);
  // The server names the model as people say it ("Sonnet 4.5"); the id is in the title.
  const id = meta.dataset.model || "";
  const name = meta.dataset.name || id;
  // The model's name beside its icon; the effort is four bars, as many filled as the level (outlined for auto).
  const label = name || "";
  modelChip.hidden = label === "";
  if (modelChip.lastElementChild.textContent !== label) modelChip.lastElementChild.textContent = label;
  modelChip.title = id ? id + " (change the model)" : "Change the model";
  const effort = meta.dataset.effort || "";
  const level = effort || "auto";
  const filled = { low: 1, medium: 2, high: 3, xhigh: 4, max: 4 }[level] || 0;
  effortChip.dataset.level = level;
  effortChip.querySelectorAll("rect").forEach((bar, i) => bar.classList.toggle("on", i < filled));
  effortChip.title = "effort " + level + " (change how hard the next turn thinks)";
  effortChip.setAttribute("aria-label", effortChip.title);
  effortChip.classList.toggle("unset", !effort);
  if (own) {
    modelChip.title = (id ? id + " · " : "") + "/continue first to change it";
    effortChip.title = "effort " + level + " · /continue first to change it";
  }
  showStats();
}
// The footer's indicators, in whole percent: the context against the session's target length (a setting), the
// share of input read from the cache, and the budget spent. The meta has the first two; the balance fragment
// (#bal, in the hidden #st-load) has the target and the budget; the budget's title has its details.
function showStats() {
  // A kept session's page leaves out the live session's context and cache; the budget is the account's.
  const meta = form.classList.contains("kept") ? null : $("meta"), bal = $("bal");
  const used = Number(meta && meta.dataset.context || 0);
  const target = Number(bal && bal.dataset.target || 250000);
  const hit = meta && meta.dataset.cache !== undefined && meta.dataset.cache !== "" ? Number(meta.dataset.cache) : null;
  const budget = bal && bal.dataset.budget !== undefined && bal.dataset.budget !== "" ? Number(bal.dataset.budget) : null;
  // Each write only where it changes: the header is watched (showModel), and on a phone #stats lives in it.
  const put = (id, text, title, warn) => {
    const el = $(id);
    if (el.hidden !== (text === "")) el.hidden = text === "";
    if (el.lastElementChild.textContent !== text) el.lastElementChild.textContent = text;
    if (el.title !== title) el.title = title;
    if (el.classList.contains("warn") !== !!warn) el.classList.toggle("warn", !!warn);
  };
  const pct = used > 0 ? Math.round(100 * used / target) : null;
  const dash = Math.min(100, pct || 0) + " 100";
  const ring = $("ring");
  if (ring.dataset.dash !== dash) { ring.dataset.dash = dash; ring.style.strokeDasharray = dash; }
  put("st-ctx", pct === null ? "" : pct + "%",
    "context: " + used.toLocaleString() + " tokens; the target is " + target.toLocaleString() + " (setting CONTEXT_TARGET)", pct !== null && pct >= 100);
  put("st-cache", hit === null ? "" : hit + "%", "cache: share of input tokens read from the cache", false);
  put("st-budget", budget === null ? "" : budget + "%", "budget: " + (bal ? bal.dataset.left || "" : ""), budget !== null && budget >= 80);
  const none = $("st-ctx").hidden && $("st-cache").hidden && $("st-budget").hidden;
  if (stats.hidden !== none) stats.hidden = none;
}
document.body.addEventListener("htmx:afterSwap", (ev) => { if (ev.target && ev.target.id === "st-load") showStats(); });
// A phone's composer bar has no room for them: there the indicators sit at the header's right end.
const phone = matchMedia("(pointer: coarse), (hover: none), (max-width: 600px)");
function placeStats() {
  const home = phone.matches ? $("top") : document.querySelector("#form .bar");
  const before = phone.matches ? null : $("file");
  if (stats.parentElement !== home || stats.nextElementSibling !== before) home.insertBefore(stats, before);
}
phone.addEventListener("change", placeStats);
placeStats();
new MutationObserver(showModel).observe($("top"), { childList: true, subtree: true, characterData: true, attributes: true });
new MutationObserver(showModel).observe($("past"), { childList: true });
showModel();

// The connection: a dot in the header, and a reload when the server lost the events we had.
const link = $("link");
// A reload while the server is down (a deploy, a restart) shows what is in front of it instead, and
// Tailscale Serve answers 502 with no body: a blank page with no script to bring it back. So the page
// reloads only once the server answers.
let reloading = false;
async function reload() {
  if (reloading) return;
  reloading = true;
  for (let wait = 500; ; wait = Math.min(wait * 2, 4000)) {
    try { if ((await fetch("/version", { cache: "no-store" })).status < 500) break; } catch (err) { /* not up yet */ }
    await new Promise((done) => setTimeout(done, wait));
  }
  location.reload();
}
document.body.addEventListener("htmx:sseOpen", () => { link.className = "up"; link.title = "connected"; link.textContent = ""; });
// The log out of step with the server: an event updates a part the page does not have (htmx drops it with
// oobErrorNoTarget), or the server says it lost events the page had not had yet (an SSE "reset"). The page then
// shows less than the session holds, at worst an empty log, and only a reload set it right: so it reloads itself
// (the log replays, the draft stays), at most once a minute. Not for the replay as the stream opens, which may hold
// updates of parts older than what the server keeps.
let inEvent = false, openAt = 0;
function resync(why) {
  let last = 0;
  try { last = Number(sessionStorage.getItem("agent-resync") || 0); sessionStorage.setItem("agent-resync", String(Date.now())); } catch (err) { /* no storage */ }
  if (Date.now() - last < 60000) return;
  if (window.agentEvent) window.agentEvent("sse", "resync", null, { why });
  reload();
}
document.body.addEventListener("htmx:sseOpen", (ev) => {
  openAt = Date.now();
  const source = ev.detail && ev.detail.source;
  if (source && !source.agentReset) { source.agentReset = true; source.addEventListener("reset", () => resync("reset")); }
});
document.body.addEventListener("htmx:sseBeforeMessage", () => { inEvent = true; setTimeout(() => { inEvent = false; }); });
document.body.addEventListener("htmx:oobErrorNoTarget", () => { if (inEvent && Date.now() - openAt > 3000) resync("missing"); });
document.body.addEventListener("htmx:sseError", () => { link.className = "down"; link.title = "reconnecting…"; link.textContent = "offline"; });
// A phone that slept or lost its network often holds a dead event stream: when the page is back
// or the network is, and the stream is not up a moment later, reload (the draft is kept).
let wakeTimer = 0;
function wake() {
  clearTimeout(wakeTimer);
  wakeTimer = setTimeout(() => { if (link.className !== "up" && navigator.onLine !== false) reload(); }, 3000);
}
// The page's event stream (the sse extension makes it through htmx.createEventSource), so it can be opened afresh.
let stream = null;
const makeStream = htmx.createEventSource || ((url) => new EventSource(url, { withCredentials: true }));
htmx.createEventSource = (url) => { stream = makeStream(url); return stream; };
// A new stream, in place: the server sends a fresh one the log afresh (it clears it, then the session's end), so
// the page needs no reload of its files. The extension opens the new one half a second after the old one fails.
function reopen() {
  const s = stream;
  if (!s || typeof s.onerror !== "function") { reload(); return; }
  s.close();
  // At once, not after the extension's half-second wait, and with no "error" in the console: nothing failed.
  const later = window.setTimeout, said = console.error;
  window.setTimeout = (fn) => later(fn, 0);
  console.error = () => {};
  try { s.onerror(new Event("error")); } finally { window.setTimeout = later; console.error = said; }
}
// Another live (or asleep) session, in place: the server's answer to /go names it (X-Agent-Switch), and the page
// takes its address, its headers and a new event stream, which brings its log, header and buttons (and wakes an
// asleep one). No file is loaded again, so a switch on a phone costs a round trip, not a page load.
function switchTo(url, id) {
  history.pushState({ agentSwitch: true }, "", url);
  let headers = {};
  try { headers = JSON.parse(document.body.getAttribute("hx-headers") || "{}"); } catch (err) { /* none */ }
  if (id) { headers["x-agent-session"] = id; document.body.dataset.session = id; }
  else { delete headers["x-agent-session"]; delete document.body.dataset.session; }
  document.body.setAttribute("hx-headers", JSON.stringify(headers));
  scroller.setAttribute("sse-connect", id ? "/ui/events?s=" + id : "/ui/events");
  slashClose();
  closeMenu();
  findClose();
  unmark();
  $("past").replaceChildren();
  $("log").replaceChildren();
  $("live").replaceChildren();
  stuck = true;
  jump.hidden = true;
  if (window.agentEvent) window.agentEvent("nav", "switch", null, { to: id ? "s" : "root" });
  reopen();
}
document.body.addEventListener("htmx:beforeOnLoad", (ev) => {
  const xhr = ev.detail && ev.detail.xhr;
  if (!xhr || !stream) return;
  const to = xhr.getResponseHeader("HX-Redirect"), id = xhr.getResponseHeader("X-Agent-Switch");
  if (!to || id === null || !(to === "/" || /^\/s\/\d+$/.test(to)) || (id !== "" && to !== "/s/" + id)) return;
  ev.preventDefault();
  switchTo(to, id);
});
// Back and Forward over switches load the page that address names.
addEventListener("popstate", (ev) => { if (!(ev.state && ev.state.htmx)) location.reload(); });
// Leaving the app: drop the composer's focus (the draft is kept), or iOS brings the keyboard back
// over an old page on return. Coming back after a while: the event stream is surely dead, so it is opened
// afresh, which brings the log up to date; no reload of the page (wake() still reloads if it does not come up).
let leftAt = 0;
const STALE_MS = 20000;
document.addEventListener("visibilitychange", () => {
  if (document.hidden) {
    leftAt = Date.now();
    if (document.activeElement === box) box.blur();
    return;
  }
  if (leftAt && Date.now() - leftAt > STALE_MS) reopen();
  fit();
  setTimeout(fit, 300);
  wake();
});
addEventListener("online", wake);
// The browser knows the network is gone before the stream says so.
addEventListener("offline", () => { link.className = "down"; link.title = "offline"; });
addEventListener("pageshow", (ev) => { if (ev.persisted) { fit(); reload(); } });

// The composer: Enter sends (Shift+Enter, or any Enter on a touch screen, adds a line); it grows
// with its text, and keeps a draft across reloads.
function grow() {
  box.style.height = "auto";
  // The visual viewport: iOS's keyboard shrinks only it, so a share of innerHeight would put the line under the keys.
  box.style.height = Math.min(box.scrollHeight, (window.visualViewport ? visualViewport.height : innerHeight) * 0.4) + "px";
}
const DRAFT = "agent-draft";
// Secrets: "/connect <service> <token>" is the one way a secret comes in, and the token goes only in the body of
// that one POST. Never in a URL (the line asks for its rows with "<secret>" in its place, and the row's post puts
// the token back from the line), never in the draft kept in storage, never in a prompt to the model. The server
// shows and keeps none of it.
let secretFor = null; // the service the line takes a secret for (below)
const SECRET = /^(\s*\/?connect\s+(\S+)\s+)(?!off\s*$)(\S+)\s*$/i;
const PLACE = "<secret>";
function secretOf(text) { const m = SECRET.exec(text); return m && m[3] !== PLACE ? { service: m[2], secret: m[3] } : null; }
function keepDraft(text) {
  if (secretFor) return;
  try { if (secretOf(text)) localStorage.removeItem(DRAFT); else localStorage.setItem(DRAFT, text); } catch (err) { /* no storage */ }
}
try { const kept = localStorage.getItem(DRAFT) || ""; setVal(secretOf(kept) ? "" : kept); } catch (err) { /* no storage */ }
grow();
box.addEventListener("input", () => {
  grow();
  typed();
  keepDraft(val());
});
box.addEventListener("keydown", (ev) => {
  if (ev.key === "Enter" && !ev.shiftKey && !ev.isComposing && !coarse) {
    ev.preventDefault();
    if (val().trim() || chips.childElementCount) htmx.trigger(form, "submit");
  }
});

// Pictures: paste (a screenshot, a copied image), drop, or the Image button (on a phone: the photo library
// or the camera). Each is shrunk here to what the model reads well (1568 px at most, under 900 KB), sent to
// the server, and shown as a chip; the chip's hidden field sends it with the message. A send clears the chips.
const chips = $("chips"), attach = $("attach"), file = $("file");
const MAX_EDGE = 1568, MAX_BYTES = 900 * 1024, MAX_PICTURES = 6;
const KINDS = ["image/jpeg", "image/png", "image/gif", "image/webp"];
function blobOf(canvas, type, quality) {
  return new Promise((done) => canvas.toBlob(done, type, quality));
}
async function shrink(blob) {
  let bitmap = null;
  try { bitmap = await createImageBitmap(blob, { imageOrientation: "from-image" }); } catch (err) { /* not decodable here */ }
  if (!bitmap) {
    if (KINDS.includes(blob.type) && blob.size <= MAX_BYTES) return blob;
    throw new Error("this browser cannot read that picture");
  }
  let edge = Math.min(1, MAX_EDGE / Math.max(bitmap.width, bitmap.height));
  if (edge === 1 && blob.size <= MAX_BYTES && KINDS.includes(blob.type)) { bitmap.close(); return blob; }
  for (let quality = 0.85; ; ) {
    const canvas = document.createElement("canvas");
    canvas.width = Math.max(1, Math.round(bitmap.width * edge));
    canvas.height = Math.max(1, Math.round(bitmap.height * edge));
    const g = canvas.getContext("2d");
    g.fillStyle = "#fff";
    g.fillRect(0, 0, canvas.width, canvas.height);
    g.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
    const out = await blobOf(canvas, "image/jpeg", quality);
    if (out && out.size <= MAX_BYTES) { bitmap.close(); return out; }
    if (quality > 0.6) quality -= 0.15; else edge *= 0.75;
    if (edge < 0.1) { bitmap.close(); throw new Error("that picture is too large"); }
  }
}
// A chip: the picture's thumbnail (the server holds it), the field that sends its sha, and a remove button.
function chip(sha) {
  const el = document.createElement("span");
  el.className = "chip";
  const img = document.createElement("img");
  img.src = "/ui/img/" + sha;
  img.alt = "a picture";
  const field = document.createElement("input");
  field.type = "hidden";
  field.name = "image";
  field.value = sha;
  const x = document.createElement("button");
  x.type = "button";
  x.className = "unpic";
  x.setAttribute("aria-label", "Remove the picture");
  x.textContent = "✕";
  el.append(img, field, x);
  return el;
}
async function addPictures(files) {
  const list = [...files].filter((f) => f.type.startsWith("image/"));
  for (const f of list) {
    if (chips.childElementCount >= MAX_PICTURES) { say("At most " + MAX_PICTURES + " pictures to a message."); return; }
    const wait = document.createElement("span");
    wait.className = "chip busy";
    chips.append(wait);
    try {
      const res = await fetch("/ui/image", { method: "POST", body: await shrink(f), headers: { "x-agent-ui": "1" } });
      if (!res.ok) throw new Error("the server answered " + res.status);
      wait.replaceWith(chip((await res.text()).trim()));
    } catch (err) {
      wait.remove();
      say("The picture was not added: " + err.message + ".");
    }
  }
}
box.addEventListener("paste", (ev) => {
  const data = ev.clipboardData;
  if (!data) return;
  const pics = [...data.files].filter((f) => f.type.startsWith("image/"));
  // Text that comes with a picture (copied from a page) is what the person pastes; a screenshot has none.
  if (!pics.length || data.getData("text/plain")) return;
  ev.preventDefault();
  addPictures(pics);
});
for (const name of ["dragenter", "dragover"]) {
  form.addEventListener(name, (ev) => {
    if ([...(ev.dataTransfer ? ev.dataTransfer.types : [])].includes("Files")) { ev.preventDefault(); form.classList.add("drop"); }
  });
}
form.addEventListener("dragleave", (ev) => { if (!form.contains(ev.relatedTarget)) form.classList.remove("drop"); });
form.addEventListener("drop", (ev) => {
  form.classList.remove("drop");
  if (!ev.dataTransfer || !ev.dataTransfer.files.length) return;
  ev.preventDefault();
  addPictures(ev.dataTransfer.files);
});
attach.addEventListener("click", () => file.click());
file.addEventListener("change", () => { addPictures(file.files); file.value = ""; });
chips.addEventListener("click", (ev) => {
  const x = ev.target.closest(".unpic");
  if (x) { x.closest(".chip").remove(); box.focus(); }
});
// A message waits for a picture on its way.
form.addEventListener("htmx:confirm", (ev) => {
  if (ev.target !== form || !chips.querySelector(".busy")) return;
  ev.preventDefault();
  say("A picture is still being added.");
});
// A send shows at once: the text leaves the composer and sits in the log as a pending message, without
// waiting for the server's answer (a round trip, a long one on a phone's network). The server's own
// copy of the message replaces it; a send that fails puts the text back.
let sent = null;
const log = $("log");
function dropPending() { for (const p of log.querySelectorAll(".msg.sending")) p.remove(); }
// A kept session's page has the line too. Words sent there keep the draft and run /continue: the session goes
// live, its page opens with the draft still in the line, and Enter sends it.
function keptId() { const bar = document.querySelector("#past #pastbar[data-kept]"); return bar ? bar.dataset.kept : null; }
form.addEventListener("htmx:beforeRequest", (ev) => {
  if (ev.target !== form || secretFor || !keptId() || !slash.hidden || val().trim().startsWith("/")) return;
  ev.preventDefault();
  if (val().trim() !== "") command("continue", keptId());
});
form.addEventListener("htmx:beforeRequest", (ev) => {
  if (ev.target !== form || ev.defaultPrevented) return;
  const text = val();
  if (secretFor) { ev.preventDefault(); secretSave(); return; }
  // A secret typed after /connect goes to /connect, never to the model as a prompt.
  const found = secretOf(text);
  if (found) {
    ev.preventDefault();
    setVal("");
    grow();
    keepDraft("");
    command("connect", found.service + " " + found.secret);
    return;
  }
  if (/^\s*\/(sessions|list)\s*$/i.test(text)) return; // the page's own command, below
  sent = text;
  if (text.trim() !== "") {
    const one = document.createElement("div");
    one.className = "msg sending";
    const said = document.createElement("div");
    said.className = "said";
    said.textContent = text.trim();
    one.append(said);
    log.append(one);
    setTimeout(() => one.remove(), 20000);
  }
  setVal("");
  grow();
  try { localStorage.removeItem(DRAFT); } catch (err) { /* no storage */ }
  stuck = true;
});
// The server's message is in the log after the pending one: the pending one goes. (Watched in the DOM: the SSE
// extension swaps without an afterSwap event on the log.)
new MutationObserver(() => {
  for (const p of log.querySelectorAll(".msg.sending")) {
    let n = p.nextElementSibling;
    while (n && !n.matches(".msg.user")) n = n.nextElementSibling;
    if (n) p.remove();
  }
}).observe(log, { childList: true });
form.addEventListener("htmx:afterRequest", (ev) => {
  if (ev.target !== form) return;
  if (!ev.detail.successful) {
    dropPending();
    if (sent && val() === "") { setVal(sent); grow(); keepDraft(val()); }
    return;
  }
  chips.replaceChildren();
  notice.replaceChildren();
  stuck = true;
});


// A request that failed with no fragment of its own (the server is down, say) says so.
document.body.addEventListener("htmx:sendError", () => say("The server did not answer. Is it running?"));
document.body.addEventListener("htmx:responseError", (ev) => say("The server answered " + ev.detail.xhr.status + "."));
function say(text) {
  const d = document.createElement("div");
  d.className = "note bad";
  d.textContent = text;
  notice.replaceChildren(d);
}
// A toast goes on a click, or by itself after a while: it fades out first.
let noticeTimer = 0;
function dismiss() {
  clearTimeout(noticeTimer);
  const t = notice.firstElementChild;
  if (!t || t.classList.contains("leaving")) return;
  t.classList.add("leaving");
  setTimeout(() => { if (notice.firstElementChild === t) notice.replaceChildren(); }, 170);
}
new MutationObserver(() => {
  clearTimeout(noticeTimer);
  if (notice.childElementCount) noticeTimer = setTimeout(dismiss, 6000);
}).observe(notice, { childList: true });
notice.addEventListener("click", dismiss);

// A copy button (the GitHub sign-in's code): selects the code beside it and puts it on the clipboard.
document.addEventListener("click", (ev) => {
  const b = ev.target instanceof Element ? ev.target.closest("button.copy[data-copy]") : null;
  if (!b) return;
  const code = b.previousElementSibling;
  if (code) { const r = document.createRange(); r.selectNodeContents(code); const s = getSelection(); s.removeAllRanges(); s.addRange(r); }
  const said = (ok) => { b.textContent = ok ? "Copied" : "Selected"; setTimeout(() => { b.textContent = "Copy code"; }, 2000); };
  const text = b.dataset.copy || "";
  if (navigator.clipboard && window.isSecureContext) navigator.clipboard.writeText(text).then(() => said(true), () => said(document.execCommand("copy")));
  else said(document.execCommand("copy"));
});

// The footer's words and ⌘K put a call in the line ("/" below): the model, the effort, another session.
$("fn").addEventListener("click", () => line("/"));
// On a kept session's page the chips are that session's, which changes once it is live: they offer /continue.
modelChip.addEventListener("click", () => line(form.classList.contains("kept") ? "/continue" : "/model "));
effortChip.addEventListener("click", () => line(form.classList.contains("kept") ? "/continue" : "/effort "));
document.addEventListener("keydown", (ev) => {
  if (bound(ev, "go")) { ev.preventDefault(); line("/go "); }
  // The project's sessions in Ctrl+1..9's order, one step before or after the one shown (wrapping round), and the
  // pages shown before, as the browser's Back and Forward.
  else if (bound(ev, "session-before")) { ev.preventDefault(); stepSession("before"); }
  else if (bound(ev, "session-after")) { ev.preventDefault(); stepSession("after"); }
  else if (bound(ev, "back")) { ev.preventDefault(); history.back(); }
  else if (bound(ev, "forward")) { ev.preventDefault(); history.forward(); }
  // Ctrl+1 is the meta session, Ctrl+2..Ctrl+9 the other sessions, lowest number first. ⌘digit stays the browser's
  // (its tabs). A slot with no session, or the one shown, answers 204: the page stays.
  const slot = /^Digit([1-9])$/.exec(ev.code || "");
  if (slot && ev.ctrlKey && !ev.metaKey && !ev.altKey && !ev.shiftKey) { ev.preventDefault(); location.assign("/slot/" + slot[1] + "?at=" + encodeURIComponent(location.pathname)); }
});
function stepSession(way) { location.assign("/step/" + way + "?at=" + encodeURIComponent(location.pathname)); }
// A function's result goes at the end of the log ("you ran /sessions"): the log follows it there.
document.body.addEventListener("htmx:afterSwap", (ev) => {
  const t = ev.detail && ev.detail.target;
  if (!t) return;
  if (t.id === "log" && ev.detail.elt && ev.detail.elt.closest && ev.detail.elt.closest("#slash")) { stuck = true; scroller.scrollTop = scroller.scrollHeight; }
  if (t.id === "past") { $("past").scrollTop = 0; stuck = true; scroller.scrollTop = scroller.scrollHeight; }
});

// Where the page's files are read from a directory (serve --assets), an edit to one reloads the page.
(async function watch() {
  let seen = null;
  for (;;) {
    try {
      const res = await fetch("/version", { cache: "no-store" });
      // A proxy's 502 while the server restarts is not an answer: ask again.
      if (res.status >= 500) throw new Error(String(res.status));
      const now = res.ok ? (await res.text()).trim() : "";
      if (now === "") return;
      if (seen !== null && now !== seen) { reload(); return; }
      // No second load at launch for a newer file: the page names its scripts and styles by their content
      // ("/app.js?v=<hash>"), so what it runs is what the server sent it.
      seen = now;
    } catch (err) { /* the server is restarting: try again */ }
    await new Promise((done) => setTimeout(done, 700));
  }
})();

if ("serviceWorker" in navigator) navigator.serviceWorker.register("/sw.js").catch(() => {});

// A turn that failed for a while ("try again in 20 s") offers Retry once the wait is over.
function arm() {
  const b = document.querySelector("#log button.retry[data-wait]:not([data-armed]), #resume button[data-wait]");
  if (!b || b.dataset.armed) return;
  b.dataset.armed = "1";
  let left = Number(b.dataset.wait) || 0;
  const tick = () => {
    if (!b.isConnected) return;
    b.disabled = left > 0;
    b.textContent = left > 0 ? "Retry in " + left + " s" : "Retry";
    if (left-- > 0) setTimeout(tick, 1000);
  };
  tick();
}
new MutationObserver(arm).observe(scroller, { childList: true });
new MutationObserver(arm).observe(log, { childList: true });

// ---- Moves: the prompt menu, "/" in the composer, keys between turns, pictures anywhere on the page.

// A short note that is not an error (a copy done, say).
function tell(text) {
  const d = document.createElement("div");
  d.className = "note";
  d.textContent = text;
  notice.replaceChildren(d);
}
function draft(text) {
  setVal(text);
  grow();
  keepDraft(text);
  maybeSecret();
}
// A /connect row carries "<secret>": the token goes in from the line as the row posts, and the line empties.
document.body.addEventListener("htmx:configRequest", (ev) => {
  const p = ev.detail.parameters;
  const arg = p && typeof p.arg === "string" ? p.arg : "";
  if (ev.detail.path !== "/ui/do" || p.cmd !== "connect" || !arg.endsWith(" " + PLACE)) return;
  const found = secretOf(val());
  if (!found) { ev.preventDefault(); return; }
  p.arg = arg.slice(0, -PLACE.length) + found.secret;
  setVal("");
  grow();
  keepDraft("");
});
// The page's own request, as a palette row would send it (its headers come from the body's hx-headers).
function command(cmd, arg) {
  return htmx.ajax("POST", "/ui/do", { source: document.body, values: { cmd, arg }, swap: "none" });
}

// The prompt menu: a long press on one of your prompts (or a right click, where nothing is selected) offers
// to copy it, to edit it and send it again, and to fork a new session from just before it.
const menu = document.createElement("div");
menu.id = "menu";
menu.setAttribute("role", "menu");
menu.hidden = true;
document.body.append(menu);
let menuFor = null;
const promptOf = (el) => el instanceof Element ? el.closest("#log .msg.user, #past .msg.user") : null;
function promptText(el) {
  const said = el.querySelector(".said");
  // Its words only: not its time stamp (times.js), not its copy bar.
  const copy = (said || el).cloneNode(true);
  for (const t of copy.querySelectorAll("time.ts, #cellbar, #codebar")) t.remove();
  return copy.textContent.trim();
}
function menuItem(label, run) {
  const b = document.createElement("button");
  b.type = "button";
  b.setAttribute("role", "menuitem");
  b.textContent = label;
  b.addEventListener("click", () => { const at = menuFor; closeMenu(); if (at) run(at); });
  return b;
}
function forkArg(el) {
  if (el.dataset.seq) return el.dataset.session + " seq " + el.dataset.seq;
  if (el.dataset.turn) return "turn " + el.dataset.turn;
  return "";
}
function openMenu(el, x, y) {
  menuFor = el;
  el.classList.add("held");
  const items = [
    menuItem("Copy", async (at) => {
      const text = promptText(at);
      try { await navigator.clipboard.writeText(text); }
      catch (err) {
        // Not a secure page, or no permission: the old way.
        const t = document.createElement("textarea");
        t.value = text; document.body.append(t); t.select();
        try { document.execCommand("copy"); } catch (e) { /* none */ }
        t.remove();
      }
      tell("Copied.");
    }),
    menuItem("Edit and resend", (at) => { draft(promptText(at)); box.focus(); caretEnd(); }),
  ];
  if (forkArg(el)) {
    items.push(menuItem("Fork from here", (at) => {
      // The fork opens with this prompt in its composer, to send as it is or changed.
      draft(promptText(at));
      command("fork", forkArg(at));
    }));
  }
  menu.replaceChildren(...items);
  menu.hidden = false;
  const w = menu.offsetWidth, h = menu.offsetHeight;
  menu.style.left = Math.max(8, Math.min(x, innerWidth - w - 8)) + "px";
  menu.style.top = Math.max(8, Math.min(y, (vv ? vv.height : innerHeight) - h - 8)) + "px";
  if (!coarse) items[0].focus();
}
function closeMenu() {
  if (menuFor) menuFor.classList.remove("held");
  menuFor = null;
  menu.hidden = true;
}
document.addEventListener("pointerdown", (ev) => { if (!menu.hidden && !menu.contains(ev.target)) closeMenu(); }, true);
document.addEventListener("keydown", (ev) => { if (ev.key === "Escape" && !menu.hidden) { ev.preventDefault(); closeMenu(); } });
for (const name of ["wheel", "touchmove"]) scroller.addEventListener(name, () => { if (!menu.hidden) closeMenu(); }, { passive: true });
document.addEventListener("contextmenu", (ev) => {
  const el = promptOf(ev.target);
  if (!el || ev.target.closest("a") || String(getSelection() || "") !== "") return;
  ev.preventDefault();
  openMenu(el, ev.clientX, ev.clientY);
});
// The long press: held still for half a second. (iOS sends no contextmenu event.)
let pressTimer = 0, pressAt = null;
document.addEventListener("touchstart", (ev) => {
  clearTimeout(pressTimer);
  const el = promptOf(ev.target);
  if (!el || ev.touches.length !== 1 || ev.target.closest("a")) return;
  pressAt = { x: ev.touches[0].clientX, y: ev.touches[0].clientY };
  pressTimer = setTimeout(() => {
    pressAt = null;
    if (navigator.vibrate) navigator.vibrate(10);
    openMenu(el, ev.touches[0].clientX, ev.touches[0].clientY + 12);
  }, 500);
}, { passive: true });
document.addEventListener("touchmove", (ev) => {
  if (pressAt && Math.hypot(ev.touches[0].clientX - pressAt.x, ev.touches[0].clientY - pressAt.y) > 10) clearTimeout(pressTimer);
}, { passive: true });
for (const name of ["touchend", "touchcancel"]) document.addEventListener(name, () => clearTimeout(pressTimer), { passive: true });

// "/" in the composer calls a function: the line grows up into the server's rows (build/agent_line.tl), the
// functions whose names fit, then once a space follows a name, its argument values. Arrows (or Ctrl+N/P) move,
// Tab or Enter on a function puts "/name " in the line, Enter on a value runs it, Esc closes (and gives back
// what the line held before ⌘K or a chip put a call in it). A line that matches no row is sent as it is.
const slash = document.createElement("div");
slash.id = "slash";
slash.setAttribute("role", "listbox");
slash.hidden = true;
form.querySelector(".field").prepend(slash);
let slashAsked = 0, slashShut = "";
const slashRows = () => [...slash.querySelectorAll(".item:not([disabled])")];
function slashPick(i) {
  const all = slashRows();
  all.forEach((el, j) => el.setAttribute("aria-selected", String(j === i)));
  // Only the rows scroll: scrollIntoView would pan the page too, and on iOS, with the keyboard up, it moves the line.
  const el = all[i];
  if (!el) return;
  const top = el.getBoundingClientRect().top - slash.getBoundingClientRect().top - slash.clientTop + slash.scrollTop, bottom = top + el.offsetHeight;
  if (top < slash.scrollTop) slash.scrollTop = top;
  else if (bottom > slash.scrollTop + slash.clientHeight) slash.scrollTop = bottom - slash.clientHeight;
}
const slashPicked = () => slashRows().findIndex((el) => el.getAttribute("aria-selected") === "true");
function slashQuery() {
  const m = val().match(/^\/([^\n]*)$/);
  return m ? m[1] : null;
}
// Closing (or running a row) also drops any rows still on their way, so a late answer does not open them again.
function slashClose() { slashAsked++; slash.hidden = true; slash.replaceChildren(); form.classList.remove("picking"); }
// What the line held before a call was put in it: Esc, or the call's run, gives it back.
let stash = null;
function line(text) {
  if (stash === null && !val().startsWith("/")) stash = val();
  draft(text);
  box.focus();
  caretEnd();
  slashShow();
}
function unstash() { const s = stash; stash = null; draft(s || ""); }
function fill(row) { draft(row.dataset.fill); box.focus(); caretEnd(); slashShow(); }
// The rows' latest fetch: Tab or Enter pressed while it is out waits for its rows, so a fast "/cl" Tab
// completes from the rows of "/cl", not of "/c".
let slashNow = null;
function slashShow() { slashNow = slashFetch(); return slashNow; }
async function slashFetch() {
  if (secretFor) { slashClose(); return; }
  const query = slashQuery();
  if (query === null || val() === slashShut) { slashClose(); return; }
  slashShut = "";
  const n = ++slashAsked;
  let base = {};
  try { base = JSON.parse(document.body.getAttribute("hx-headers") || "{}"); } catch (err) { /* none */ }
  let html = null;
  try {
    const ask = secretOf(query) ? query.replace(SECRET, "$1" + PLACE) : query;
    const res = await fetch("/ui/line?text=" + encodeURIComponent(ask), { headers: { ...base, "HX-Request": "true", "HX-Current-URL": location.href } });
    html = res.ok ? await res.text() : null;
  } catch (err) { /* the server is away */ }
  if (n !== slashAsked || html === null || slashQuery() === null || slash.querySelector(".htmx-request")) return;
  if (html.trim() === "") { slashClose(); return; }
  htmx.swap(slash, html, { swapStyle: htmx.config.defaultSwapStyle });
  slash.dataset.q = query;
  if (!slashRows().length) { slashClose(); return; }
  slash.hidden = false;
  form.classList.add("picking");
  slashPick(0);
}
box.addEventListener("input", slashShow);
box.addEventListener("blur", () => setTimeout(() => { if (document.activeElement !== box && !slash.matches(":hover")) slashClose(); }, 150));
box.addEventListener("keydown", (ev) => {
  if (slash.hidden || ev.isComposing) return;
  if ((ev.key === "Tab" || ev.key === "Enter") && !ev.shiftKey && slashNow && slash.dataset.q !== slashQuery()) {
    ev.preventDefault(); ev.stopImmediatePropagation();
    const wait = slashNow, key = ev.key;
    slashNow = null;
    wait.then(() => box.dispatchEvent(new KeyboardEvent("keydown", { key, bubbles: true, cancelable: true })));
    return;
  }
  const n = slashRows().length;
  const ctrl = ev.ctrlKey && !ev.metaKey && !ev.altKey;
  let used = true;
  if (ev.key === "Escape") { if (stash !== null) { unstash(); slashClose(); } else { slashShut = val(); slashClose(); } }
  else if (n && (ev.key === "ArrowDown" || (ctrl && ev.key === "n"))) slashPick((slashPicked() + 1) % n);
  else if (n && (ev.key === "ArrowUp" || (ctrl && ev.key === "p"))) slashPick((slashPicked() - 1 + n) % n);
  else if (ev.key === "Tab" && !ev.shiftKey && n) {
    // Tab completes, shell style: a function's name, or the picked value's whole call, goes in the line.
    const row = slashRows()[Math.max(0, slashPicked())];
    if (row.dataset.fill) fill(row);
    else if (row.dataset.complete) { draft(row.dataset.complete); caretEnd(); slashShow(); }
  }
  else if (ev.key === "Enter" && !ev.shiftKey && n) slashRows()[Math.max(0, slashPicked())].click();
  else used = false;
  if (used) { ev.preventDefault(); ev.stopImmediatePropagation(); }
}, true);
// A function row fills the line; any other row runs, and the "/" line was a call, not a prompt.
slash.addEventListener("click", (ev) => {
  const row = ev.target instanceof Element ? ev.target.closest(".item[data-fill]") : null;
  if (row) { ev.preventDefault(); fill(row); }
});
// Send (a tap on a phone) with rows open runs the picked row, as Enter does: the line is a call.
form.addEventListener("htmx:beforeRequest", (ev) => {
  if (ev.target !== form || slash.hidden || !slashRows().length) return;
  ev.preventDefault();
  const row = slashRows()[Math.max(0, slashPicked())];
  setTimeout(() => row.click());
});
// A row that runs hides the rows at once, so a key pressed before its answer goes to the line or the log; its
// element stays until the answer, for htmx.
slash.addEventListener("htmx:beforeRequest", () => { slashAsked++; slash.hidden = true; form.classList.remove("picking"); unstash(); if (!val()) try { localStorage.removeItem(DRAFT); } catch (err) { /* none */ } });
slash.addEventListener("htmx:afterRequest", () => setTimeout(slashClose));
slash.addEventListener("pointerdown", (ev) => ev.preventDefault());
slash.addEventListener("pointermove", (ev) => {
  const el = ev.target.closest(".item");
  if (el && !el.disabled) slashPick(slashRows().indexOf(el));
});

// Keys in the log. The log is a column of cells: each prompt, answer, run group (and, while a group is open,
// each of its snippets), report and result, and the live answer. One cell at a time is the current one: it
// has the focus and a muted outline (class "cur"). From the line, ArrowUp (or Ctrl+P) with the caret at the
// start goes to the last cell; Esc on an empty line goes to the prompt at the top of the view. In the log:
//   ArrowUp, ArrowDown (Ctrl+P, Ctrl+N)  the cell above, below; below the last is the line again
//   g, G (Home, End)                     the first, the last cell
//   j, k                                 the next, the last prompt
//   Space, Enter                         open or shut the cell (a group, a report, a snippet's boxes)
//   Shift+Space                          the cell's next level open: a group, then its actions' boxes, then shut
//   z, Z                                 the whole log's next (previous) level open, the same way
//   o                                    open or shut every tool box of the cell's turn
//   /                                    find cells by words or a pattern; then n goes to the match above, N below
//   Esc, e                               back to the line; any other key types in the line
const shownLog = () => ($("past").childElementCount ? $("past") : $("log"));
const scrolls = () => ($("past").childElementCount ? $("past") : scroller);
function turns() { return [...shownLog().querySelectorAll(":scope > .msg.user")]; }
function cells() {
  const log = shownLog(), out = [];
  for (const el of log.children) {
    if (!el.getClientRects().length || el.classList.contains("day") || el.id === "unread") continue; // a day's or New line (times.js) is no cell
    out.push(el);
    if (el.matches("details.runs[open]")) out.push(...el.querySelectorAll(":scope > .runbody > .tool"));
  }
  const live = $("live");
  if (log.id === "log" && live.childNodes.length && live.getClientRects().length) out.push(live);
  return out;
}
const cur = () => document.querySelector("#log .cur, #past .cur, #live.cur");
function unmark() { for (const el of document.querySelectorAll(".cur, .hit")) el.classList.remove("cur", "hit"); }
function mark(el, keep) {
  if (!el) return;
  for (const one of document.querySelectorAll(".cur")) if (one !== el) one.classList.remove("cur");
  el.classList.add("cur");
  if (!el.hasAttribute("tabindex")) el.tabIndex = -1;
  if (!keep) el.focus({ preventScroll: true });
  el.scrollIntoView({ block: "nearest" });
  if (scrolls() === scroller) { stuck = atEnd(); jump.hidden = stuck; }
}
// The current cell's place among the cells; a snippet of a group shut since is at its group.
function curIndex(all) {
  const el = cur();
  if (!el) return -1;
  const i = all.indexOf(el);
  if (i >= 0) return i;
  const group = el.closest("details.runs");
  return group ? all.indexOf(group) : all.length;
}
function toLine() {
  findClose();
  unmark();
  findRe = null;
  box.focus();
}
function step(d) {
  const all = cells();
  if (!all.length) return;
  const i = curIndex(all);
  if (i + d >= all.length) { toLine(); if (scrolls() === scroller) { scroller.scrollTop = scroller.scrollHeight; stuck = true; jump.hidden = true; } return; }
  mark(all[Math.max(0, Math.min(i + d, all.length - 1))]);
}
// A cell's own boxes: the details in it that sit in no other details in it.
function ownBoxes(el) { return [...el.querySelectorAll("details")].filter((d) => { const up = d.parentElement.closest("details"); return !up || !el.contains(up); }); }
// Levels: a box's level is 1 and one more for each box it sits in (a group, then an action's code or output).
// Open to level k: every box of level k or less is open, every deeper one shut. The level open now is the
// deepest k whose boxes, and all above them, are open; the next is k + 1, and after the deepest, all shut.
function levels(root, own) {
  const out = [];
  for (const d of root.querySelectorAll("details")) {
    let k = 1;
    for (let up = d.parentElement.closest("details"); up && root.contains(up); up = up.parentElement.closest("details")) k++;
    out.push([d, k]);
  }
  if (own && root.matches("details")) { for (const one of out) one[1]++; out.unshift([root, 1]); }
  return out;
}
function cycle(boxes, dir) {
  if (!boxes.length) return;
  const deepest = Math.max(...boxes.map(([, k]) => k));
  let at = 0;
  while (at < deepest && boxes.every(([d, k]) => k > at + 1 || d.open)) at++;
  const to = dir > 0 ? (at >= deepest ? 0 : at + 1) : (at <= 0 ? deepest : at - 1);
  for (const [d, k] of boxes) d.open = k <= to;
  return to;
}
function cycleCell(el) { cycle(levels(el, true), 1); }
function cycleLog(dir) {
  const log = shownLog();
  cycle(levels(log, false).filter(([d]) => d.closest(".tool, .runs, .msg.report")), dir);
  const el = cur();
  if (el && el.isConnected) {
    if (!el.getClientRects().length) { const group = el.closest("details.runs"); if (group) mark(group); }
    else el.scrollIntoView({ block: "nearest" });
  }
}
function toggle(el) {
  if (el.matches("details")) { el.open = !el.open; return; }
  const boxes = ownBoxes(el);
  const open = boxes.some((d) => !d.open);
  for (const d of boxes) d.open = open;
}
// The turn a cell is in: the last prompt at or above it.
function turnOf(el) {
  const top = el && el.id !== "live" ? el.closest("#log > *, #past > *") : null, all = turns();
  if (!top) return all.length - 1;
  let at = -1;
  all.forEach((p, k) => { if (p === top || (p.compareDocumentPosition(top) & Node.DOCUMENT_POSITION_FOLLOWING)) at = k; });
  return at;
}
// The prompt at the top of the view: the last prompt at or above it.
function turnAt() {
  const all = turns(), top = scrolls().getBoundingClientRect().top + 4;
  let at = -1;
  all.forEach((el, i) => { if (el.getBoundingClientRect().top <= top + 1) at = i; });
  return at;
}
// What a turn holds: what comes after its prompt, up to the next.
function turnParts(i) {
  const all = turns(), out = [];
  for (let el = all[i] ? all[i].nextElementSibling : shownLog().firstElementChild; el && !el.matches(".msg.user"); el = el.nextElementSibling) out.push(el);
  return out;
}
// A selection in the log stays until the reader changes it. Something the reader did not do (Safari dropped it a few
// seconds after it was made) gets it back, if its text is still in the page. Each loss goes to the events.
let heldSel = null, handAt = 0;
for (const name of ["pointerdown", "keydown", "touchstart"]) addEventListener(name, () => { handAt = Date.now(); }, { capture: true, passive: true });
document.addEventListener("selectionchange", () => {
  const sel = getSelection();
  const r = sel.rangeCount ? sel.getRangeAt(0) : null;
  const inLog = (n) => !!n && !!(n.nodeType === 1 ? n : n.parentElement).closest("#log, #live, #past");
  if (r && !r.collapsed && inLog(r.startContainer) && inLog(r.endContainer)) { heldSel = r.cloneRange(); return; }
  const was = heldSel;
  heldSel = null;
  if (!was || Date.now() - handAt < 500) return;
  const a = document.activeElement;
  if (a instanceof Element && a.matches("input, textarea, [contenteditable]")) return;
  const whole = was.startContainer.isConnected && was.endContainer.isConnected;
  if (window.agentEvent) window.agentEvent("select", "lost", null, { kept: whole, after_ms: Date.now() - handAt });
  if (!whole) return;
  sel.removeAllRanges();
  sel.addRange(was);
});

// Find: "/" in the log opens a field over the line. Its words are a pattern (a JavaScript regular expression;
// words that are none are found as they are), with no capitals in it, of either case. Each key goes to the
// nearest matching cell at or above where the find began; ArrowUp and ArrowDown (Ctrl+P, Ctrl+N) go to the
// match above and below. Enter keeps the match and gives the keys back to the log, where n and N go on; Esc
// goes back to where the find began.
const finder = document.createElement("div");
finder.id = "find";
finder.hidden = true;
const findLabel = document.createElement("span");
findLabel.className = "lbl";
findLabel.textContent = "find";
const findBox = document.createElement("input");
findBox.type = "text";
findBox.id = "find-q";
findBox.autocomplete = "off";
findBox.spellcheck = false;
findBox.setAttribute("aria-label", "Find in the log");
findBox.placeholder = "words or a pattern · ↑↓ matches · Enter keeps · Esc";
const findCount = document.createElement("span");
findCount.className = "count";
finder.append(findLabel, findBox, findCount);
form.querySelector(".field").prepend(finder);
let findRe = null, findFrom = null;
function pattern(q) {
  if (!q) return null;
  const flags = q === q.toLowerCase() ? "i" : "";
  try { return new RegExp(q, flags); } catch (err) { return new RegExp(q.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), flags); }
}
// An open group's words are its row's: its snippets are cells of their own.
function cellText(el) { return textOf(el.matches("details.runs[open]") ? el.querySelector(":scope > summary") : el); }
function findShow() {
  for (const el of document.querySelectorAll(".hit")) el.classList.remove("hit");
  if (!findRe) { findCount.textContent = ""; return; }
  const all = cells().filter((el) => findRe.test(cellText(el)));
  for (const el of all) el.classList.add("hit");
  const at = all.indexOf(cur());
  findCount.textContent = all.length ? (at >= 0 ? at + 1 + "/" : "") + all.length : "none";
}
// The first match from cell `from` on, going `dir` (-1 up, 1 down), round the ends.
function findGo(dir, from, keep) {
  if (!findRe) return false;
  const all = cells(), n = all.length;
  for (let k = 0; k < n; k++) {
    const i = (((from + dir * k) % n) + n) % n;
    if (findRe.test(cellText(all[i]))) { mark(all[i], keep); findShow(); return true; }
  }
  findShow();
  return false;
}
function findOpen() {
  findFrom = cur();
  finder.hidden = false;
  form.classList.add("finding");
  findBox.value = "";
  findCount.textContent = "";
  findBox.focus();
}
function findClose() { finder.hidden = true; form.classList.remove("finding"); }
findBox.addEventListener("input", () => {
  findRe = pattern(findBox.value);
  const all = cells(), from = findFrom ? all.indexOf(findFrom) : all.length - 1;
  if (!findGo(-1, from < 0 ? all.length - 1 : from, true) && findFrom) mark(findFrom, true);
});
findBox.addEventListener("keydown", (ev) => {
  if (ev.isComposing) return;
  let used = true;
  if (ev.key === "Enter") { findClose(); const el = cur(); if (el) mark(el); else toLine(); }
  else if (ev.key === "Escape") { findClose(); findRe = null; findShow(); if (findFrom) mark(findFrom); else toLine(); }
  else if (bound(ev, "up")) findGo(-1, curIndex(cells()) - 1, true);
  else if (bound(ev, "down")) findGo(1, curIndex(cells()) + 1, true);
  else used = false;
  if (used) { ev.preventDefault(); ev.stopPropagation(); }
});
findBox.addEventListener("blur", () => setTimeout(() => { if (document.activeElement !== findBox) findClose(); }, 0));

// ⌘A (Ctrl+A) selects the transcript, not the header or the line. A field with words in it keeps its own
// select-all. The line lets go of the focus so ⌘C copies the log; the next key typed goes back to the line.
document.addEventListener("keydown", (ev) => {
  if (!(ev.metaKey || ev.ctrlKey) || ev.altKey || ev.shiftKey || ev.key.toLowerCase() !== "a") return;
  const t = ev.target;
  if (t instanceof HTMLTextAreaElement || t instanceof HTMLInputElement) { if (t.value) return; }
  else if (t instanceof Element && t.closest("[contenteditable], dialog")) return;
  const log = shownLog();
  if (!log.childElementCount) return;
  ev.preventDefault();
  if (t instanceof HTMLElement && t !== document.body) t.blur();
  const range = document.createRange();
  range.setStartBefore(log.firstChild);
  const live = $("live");
  if (log.id === "log" && live.childNodes.length) range.setEndAfter(live.lastChild); else range.setEndAfter(log.lastChild);
  const sel = getSelection();
  sel.removeAllRanges();
  sel.addRange(range);
});
// Keys off the line: in the log when a cell is current (above), else any printable key types in the line.
// Which key does what is the table /keys.js sets (build/agent_keys.tl), with the reader's own keys from /keys.
let KEYS = window.agentKeys || {};
document.body.addEventListener("keys", (ev) => { if (ev.detail && typeof ev.detail === "object") KEYS = ev.detail; });
// A key as the table writes it: modifiers, then the key's name ("C-p", "S-Space", "G", "/").
function keyOf(ev) {
  const k = ev.key === " " ? "Space" : ev.key;
  return (ev.ctrlKey ? "C-" : "") + (ev.metaKey ? "M-" : "") + (ev.altKey ? "A-" : "") + (ev.shiftKey && k.length > 1 ? "S-" : "") + k;
}
function bound(ev, action) { const list = KEYS[action]; return Array.isArray(list) && list.includes(keyOf(ev)); }
const LOG_ACTIONS = ["up", "down", "first", "last", "next-prompt", "last-prompt", "level", "toggle", "log-level", "log-level-back",
  "turn-boxes", "find", "find-up", "find-down", "copy", "copy-rich", "line", "left", "right"];
const MOVES = ["up", "down", "next-prompt", "last-prompt", "find-up", "find-down"];
function act(name, el) {
  if (name === "up") step(-1);
  else if (name === "down") step(1);
  else if (name === "first") mark(cells()[0]);
  else if (name === "last") { const all = cells(); mark(all[all.length - 1]); }
  else if (name === "level") cycleCell(el);
  else if (name === "toggle") toggle(el);
  else if (name === "log-level" || name === "log-level-back") cycleLog(name === "log-level" ? 1 : -1);
  else if (name === "line") toLine();
  else if (name === "left" || name === "right") stepSession(name === "left" ? "before" : "after");
  else if (name === "find") findOpen();
  else if (name === "find-up" || name === "find-down") {
    if (!findRe) return false;
    const d = name === "find-up" ? -1 : 1;
    findGo(d, curIndex(cells()) + d);
  } else if (name === "copy" || name === "copy-rich") copyCell(el, name === "copy-rich");
  else if (name === "next-prompt" || name === "last-prompt") {
    const all = turns(), at = turnOf(el), here = el === all[at];
    if (name === "last-prompt") mark(all[Math.max(0, here ? at - 1 : at)]);
    else if (at + 1 < all.length) mark(all[at + 1]);
    else { const every = cells(); mark(every[every.length - 1]); }
  } else if (name === "turn-boxes") {
    const boxes = turnParts(Math.max(0, turnOf(el))).flatMap((one) => [...(one.matches("details") ? [one] : []), ...one.querySelectorAll("details")])
      .filter((d) => d.closest(".tool, .runs, .msg.report"));
    const open = boxes.some((d) => !d.open);
    for (const d of boxes) d.open = open;
  } else return false;
  return true;
}
document.addEventListener("keydown", (ev) => {
  const t = ev.target;
  if (t instanceof Element && t.closest("input, textarea, select, [contenteditable], dialog")) return;
  if (!menu.hidden) return;
  const key = ev.key, el = cur();
  if (el) {
    for (const name of LOG_ACTIONS.filter((n) => bound(ev, n))) {
      if (ev.repeat && !MOVES.includes(name)) { ev.preventDefault(); return; }
      if (act(name, el)) { ev.preventDefault(); return; }
    }
  }
  if (ev.metaKey || ev.ctrlKey || ev.altKey || ev.repeat) return;
  if (key === " " && !el && t instanceof Element && t.closest("button, a, summary")) return; // Space presses what has the focus
  if (key.length === 1) {
    ev.preventDefault();
    unmark();
    findRe = null;
    box.focus();
    const at = box.value.length;
    box.setRangeText(key, at, at, "end");
    box.dispatchEvent(new Event("input", { bubbles: true }));
  }
});
// From the line into the log: the "log" keys with the caret at the start (so a long line still moves its caret
// up) go to the last cell; the "browse" keys on an empty line (no rows, no OK?) to the prompt at the top.
box.addEventListener("keydown", (ev) => {
  if (ev.defaultPrevented || ev.isComposing || !slash.hidden || !bound(ev, "log")) return;
  if (box.selectionStart !== 0 || box.selectionEnd !== 0) return;
  const all = cells();
  if (!all.length) return;
  ev.preventDefault();
  mark(all[all.length - 1]);
});
box.addEventListener("keydown", (ev) => {
  if (!bound(ev, "browse") || ev.defaultPrevented || val() !== "" || !slash.hidden || asking) return;
  const all = turns();
  if (!all.length) return;
  ev.preventDefault();
  const at = turnAt();
  mark(all[at < 0 ? all.length - 1 : at]);
});
// A click or a tap lets go of the current cell.
document.addEventListener("pointerdown", (ev) => {
  if (!(ev.target instanceof Element) || ev.target.closest("#find, #cellbar")) return;
  const el = cur();
  if (el && !el.contains(ev.target)) unmark();
}, true);

// Copy a cell: as Markdown (c, or "md" on the bar a hovered cell shows) or as rich text (C, or "html"), which
// puts the cell's HTML and its Markdown both on the clipboard, so a rich editor takes the one, a plain field
// the other. A code block in an answer shows "copy" for its code alone. The Markdown is made here from what
// the cell shows: headings, lists, quotes, tables, links, emphasis, and code as fences with their language.
function mdOf(node) {
  const inline = (n) => [...n.childNodes].map(mdInline).join("");
  function mdInline(n) {
    if (n.nodeType === 3) return n.nodeValue.replace(/\s+/g, " ");
    if (n.nodeType !== 1 || SKIP.test(n.tagName) || n.id === "cellbar" || n.id === "codebar") return "";
    const tag = n.tagName.toLowerCase(), inner = () => inline(n);
    if (tag === "br") return "  \n";
    if (tag === "strong" || tag === "b") return "**" + inner().trim() + "**";
    if (tag === "em" || tag === "i") return "*" + inner().trim() + "*";
    if (tag === "del" || tag === "s") return "~~" + inner().trim() + "~~";
    if (tag === "code") { const c = n.textContent; return c.includes("`") ? "`` " + c + " ``" : "`" + c + "`"; }
    if (tag === "a") { const h = n.getAttribute("href") || ""; return h && !h.startsWith("#") ? "[" + inner().trim() + "](" + h + ")" : inner(); }
    if (tag === "img") return "![" + (n.getAttribute("alt") || "") + "](" + (n.getAttribute("src") || "") + ")";
    if (BLOCK.test(n.tagName)) return " " + block(n).trim() + " ";
    return inner();
  }
  function fence(pre) {
    const code = pre.querySelector("code"), m = /language-([\w+-]+)/.exec(code ? code.className : "");
    const text = textOf(pre).replace(/\n$/, "");
    const ticks = "`".repeat(Math.max(3, ...[...text.matchAll(/`+/g)].map((x) => x[0].length + 1)));
    return ticks + (m ? m[1] : "") + "\n" + text + "\n" + ticks;
  }
  function list(n, ordered, depth) {
    let i = Number(n.getAttribute("start") || 1);
    return [...n.children].filter((li) => li.tagName === "LI").map((li) => {
      const mark = ordered ? i++ + ". " : "- ", pad = " ".repeat(mark.length);
      const body = blocks(li, depth + 1).trim().split("\n").join("\n" + pad);
      return mark + body;
    }).join("\n");
  }
  function table(n) {
    const rows = [...n.querySelectorAll("tr")].map((tr) => [...tr.children].map((c) => inline(c).trim().replace(/\|/g, "\\|")));
    if (!rows.length) return "";
    const width = Math.max(...rows.map((r) => r.length)), line = (r) => "| " + Array.from({ length: width }, (_, k) => r[k] || "").join(" | ") + " |";
    return [line(rows[0]), "|" + " --- |".repeat(width), ...rows.slice(1).map(line)].join("\n");
  }
  function block(n, depth = 0) {
    const tag = n.tagName.toLowerCase();
    const h = /^h([1-6])$/.exec(tag);
    if (h) return "#".repeat(Number(h[1])) + " " + inline(n).trim();
    if (tag === "pre") return fence(n);
    if (tag === "ul" || tag === "ol") return list(n, tag === "ol", depth);
    if (tag === "blockquote") return blocks(n, depth).trim().split("\n").map((l) => (l ? "> " + l : ">")).join("\n");
    if (tag === "table") return table(n);
    if (tag === "hr") return "---";
    if (tag === "summary") return inline(n).trim();
    if (tag === "p") return inline(n).trim();
    return blocks(n, depth);
  }
  // A run of inline nodes is one paragraph; each block child is its own, a blank line between.
  function blocks(n, depth = 0) {
    const out = [];
    let run = "";
    const flush = () => { if (run.trim()) out.push(run.trim()); run = ""; };
    for (const c of n.childNodes) {
      if (c.nodeType === 1 && (SKIP.test(c.tagName) || c.id === "cellbar" || c.id === "codebar")) continue;
      if (c.nodeType === 1 && (BLOCK.test(c.tagName) || c.tagName === "DIV" || c.tagName === "DETAILS")) { flush(); const b = block(c, depth); if (b.trim()) out.push(b.replace(/\s+$/, "")); }
      else run += mdInline(c);
    }
    flush();
    return out.join(depth ? "\n" : "\n\n");
  }
  return block(node).replace(/\n{3,}/g, "\n\n").trim() + "\n";
}
const BLOCK = /^(P|H[1-6]|PRE|UL|OL|LI|BLOCKQUOTE|TABLE|HR|SUMMARY|DIV|DETAILS|SECTION)$/;
const SKIP = /^(BUTTON|INPUT|TEMPLATE|SCRIPT|STYLE|SVG|svg|TIME)$/;
// The cell's HTML for a rich paste: its boxes open, no buttons or ids, the live classes kept for any styles.
function htmlOf(el) {
  const c = el.cloneNode(true);
  for (const d of [c, ...c.querySelectorAll("details")]) if (d.tagName === "DETAILS") d.setAttribute("open", "");
  for (const one of c.querySelectorAll("button, input, template, script, time.ts, #cellbar, #codebar")) one.remove();
  for (const one of [c, ...c.querySelectorAll("[id], [tabindex], [hx-swap-oob]")]) { one.removeAttribute("id"); one.removeAttribute("tabindex"); one.removeAttribute("hx-swap-oob"); }
  c.classList.remove("cur", "hit");
  // Read out, never written in: XMLSerializer gives the markup (the page itself takes markup from the server only).
  return new XMLSerializer().serializeToString(c).replace(/ xmlns="http:\/\/www\.w3\.org\/1999\/xhtml"/g, "");
}
// The copy event writes what is asked (any page, http too, in a key's or a click's turn); else the async API.
async function clip(plain, html) {
  let done = false;
  const on = (ev) => { ev.preventDefault(); ev.clipboardData.setData("text/plain", plain); if (html) ev.clipboardData.setData("text/html", html); done = true; };
  document.addEventListener("copy", on);
  try { document.execCommand("copy"); } catch (err) { /* none */ }
  document.removeEventListener("copy", on);
  if (done) return true;
  try {
    if (html && window.ClipboardItem) await navigator.clipboard.write([new ClipboardItem({ "text/plain": new Blob([plain], { type: "text/plain" }), "text/html": new Blob([html], { type: "text/html" }) })]);
    else await navigator.clipboard.writeText(plain);
    return true;
  } catch (err) { say("The clipboard said no: " + err.message); return false; }
}
function flash(el, text) {
  if (!el) return;
  if (!el.dataset.label) el.dataset.label = el.textContent;
  el.textContent = text;
  el.classList.add("done");
  clearTimeout(el.flashTimer);
  el.flashTimer = setTimeout(() => { el.textContent = el.dataset.label; el.classList.remove("done"); }, 900);
}
async function copyCell(el, rich, button) {
  const ok = await clip(mdOf(el), rich ? htmlOf(el) : null);
  if (!ok) return;
  if (button) flash(button, "copied");
  else { cellBar(el); flash(cellbar.querySelector(rich ? ".html" : ".md"), "copied"); }
}
// The bars: one for the cell under the pointer (or the current cell), one for a code block under it. They sit
// over the page, not in the cell, so a find or a select-all of the log does not take their words.
function barButton(cls, text, title) { const b = document.createElement("button"); b.type = "button"; b.className = cls; b.textContent = text; b.title = title; return b; }
const cellbar = document.createElement("div");
cellbar.id = "cellbar";
cellbar.hidden = true;
cellbar.append(barButton("md", "md", "Copy as Markdown (c)"), barButton("html", "html", "Copy as rich text (C)"));
const codebar = document.createElement("div");
codebar.id = "codebar";
codebar.hidden = true;
codebar.append(barButton("code", "copy", "Copy the code"));
document.body.append(cellbar, codebar);
let barCell = null, barPre = null;
// A bar goes in its cell (a shut group's in its row), at the top left, in the gap above the cell: it scrolls
// with the cell, as the cell's own part, and nothing moves it.
function place(bar, el) {
  // The live answer is redrawn as it streams: it has no bar.
  if (el.id === "live") { bar.hidden = true; return; }
  const cls = bar === cellbar ? "barhost" : "codehost";
  const host = el.matches("details") ? el.querySelector(":scope > summary") || el : el;
  for (const one of document.querySelectorAll("." + cls)) if (one !== host) one.classList.remove(cls);
  host.classList.add(cls);
  if (bar.parentElement !== host) host.append(bar);
  bar.hidden = false;
}
// A cell's words, not its bars'.
function textOf(el) {
  if (!el.querySelector("#cellbar, #codebar")) return el.textContent;
  const c = el.cloneNode(true);
  for (const one of c.querySelectorAll("#cellbar, #codebar")) one.remove();
  return c.textContent;
}
function cellBar(el) {
  barCell = el;
  if (el) place(cellbar, el); else { cellbar.hidden = true; for (const one of document.querySelectorAll(".barhost")) one.classList.remove("barhost"); }
  // times.js puts the cell's time on the bar.
  document.dispatchEvent(new CustomEvent("cellbar", { detail: { bar: cellbar, cell: el } }));
}
function codeBar(pre) { barPre = pre; if (pre) place(codebar, pre); else { codebar.hidden = true; for (const one of document.querySelectorAll(".codehost")) one.classList.remove("codehost"); } }
const fine = matchMedia("(hover: hover) and (pointer: fine)");
function cellUnder(t) {
  if (!(t instanceof Element) || t.closest("#cellbar, #codebar")) return undefined;
  const all = cells();
  for (let el = t; el && el !== document.body; el = el.parentElement) if (all.includes(el)) return el;
  return null;
}
document.addEventListener("pointerover", (ev) => {
  if (!fine.matches) return;
  const el = cellUnder(ev.target);
  if (el === undefined) return;
  // The gap between cells is the cell below's, across the whole width: its bar is there (pointermove, below).
  if (el === null && ev.target instanceof Element && ev.target.closest("#scroller, #past")) gapHover(ev);
  else if (el !== barCell) cellBar(el || cur());
  const pre = ev.target.closest(".md pre");
  if (pre !== barPre) codeBar(pre);
});
// The cell whose top is just below the pointer, within the gap: the pointer is on that cell's own band.
let gapAsk = 0;
function gapHover(ev) {
  const y = ev.clientY;
  cancelAnimationFrame(gapAsk);
  gapAsk = requestAnimationFrame(() => {
    const gap = parseFloat(getComputedStyle(scrolls()).rowGap) || 32;
    const below = cells().find((el) => { const r = el.getBoundingClientRect(); return r.top >= y - 1 && r.top - y <= gap + 1; });
    if (below && below !== barCell) cellBar(below);
  });
}
for (const t of [scroller, $("past")]) t.addEventListener("pointermove", (ev) => { if (fine.matches && (ev.target === t || ev.target.id === "log")) gapHover(ev); }, { passive: true });
cellbar.addEventListener("click", (ev) => {
  const b = ev.target instanceof Element ? ev.target.closest("button") : null;
  ev.preventDefault(); // in a group's row, a click would open or shut the group
  if (b && barCell) copyCell(barCell, b.classList.contains("html"), b);
});
codebar.addEventListener("click", async (ev) => {
  ev.preventDefault();
  if (barPre && await clip(textOf(barPre).replace(/\n$/, ""), null)) flash(codebar.firstElementChild, "copied");
});
for (const b of [cellbar, codebar]) b.addEventListener("pointerdown", (ev) => ev.preventDefault());
// The current cell shows its bar too, so the keys' copy has a place to say "copied".
// Only a change of the current cell moves the bar: other class changes (the pointer hidden while typing, say) leave it.
let barCur = null;
new MutationObserver(() => {
  const el = cur();
  if (el === barCur) return;
  barCur = el;
  if (el && el !== barCell) cellBar(el);
})
  .observe(document.body, { subtree: true, attributes: true, attributeFilter: ["class"] });

// Pictures anywhere on the page: a paste where no field has the focus, or a drop off the composer, adds them
// as the composer's own paste and drop do.
document.addEventListener("paste", (ev) => {
  const t = ev.target;
  if (t === box || (t instanceof Element && t.closest("input, textarea, [contenteditable]"))) return;
  const data = ev.clipboardData;
  const pics = data ? [...data.files].filter((f) => f.type.startsWith("image/")) : [];
  if (!pics.length) return;
  ev.preventDefault();
  addPictures(pics);
  box.focus();
});
const hasFiles = (ev) => [...(ev.dataTransfer ? ev.dataTransfer.types : [])].includes("Files");
document.addEventListener("dragover", (ev) => { if (hasFiles(ev) && !ev.defaultPrevented) { ev.preventDefault(); form.classList.add("drop"); } });
document.addEventListener("dragleave", (ev) => { if (!ev.relatedTarget) form.classList.remove("drop"); });
document.addEventListener("drop", (ev) => {
  form.classList.remove("drop");
  if (ev.defaultPrevented || !ev.dataTransfer || !ev.dataTransfer.files.length) return;
  ev.preventDefault();
  addPictures(ev.dataTransfer.files);
  box.focus();
});

// OK?: the newest pending proposal in the log (a session asks to change a config or start a session) takes the
// line. Enter on an empty line (or Run) approves it, Esc (or No) denies it, and words sent deny it and go to the
// session as a message, so it hears why. The card's answer swaps it out of pending, and the line is itself again.
const ask = $("ask"), PLAIN = box.placeholder;
// The placeholder says where words go: to the session, or on a kept page, to /continue first.
function placeholder() {
  if (asking) return;
  const id = keptId();
  // The session by its ref ("home/6"), as its bar names it; "#" and its id where the bar has none.
  const ref = document.querySelector("#pastbar .sid.ref")?.textContent;
  box.placeholder = id ? "Words here continue " + (ref || "#" + id) + " · / for functions" : PLAIN;
}
new MutationObserver(placeholder).observe($("past"), { childList: true });

let asking = null;
function pendingProposal() {
  const all = $("log").querySelectorAll(".msg.proposal[data-proposal]:not(.done)");
  return all.length ? all[all.length - 1] : null;
}
function askPart(tag, cls, text) { const e = document.createElement(tag); e.className = cls; e.textContent = text; return e; }
function askShow() {
  const card = pendingProposal();
  const id = card ? card.dataset.proposal : null;
  if (id === asking) return;
  asking = id;
  form.classList.toggle("ask", !!id);
  ask.hidden = !id;
  if (!id) { ask.replaceChildren(); placeholder(); return; }
  const run = askPart("button", "run", "Run"), no = askPart("button", "no", "No");
  run.type = no.type = "button";
  run.addEventListener("click", () => answer(true));
  no.addEventListener("click", () => answer(false));
  // What it does, and under it why the session asks.
  const text = document.createElement("span");
  text.className = "asktext";
  text.append(askPart("span", "what", card.dataset.what || "proposal #" + id));
  if (card.dataset.why) text.append(askPart("span", "why", card.dataset.why));
  ask.replaceChildren(askPart("span", "okq", "OK?"), text, run, no);
  box.placeholder = "Enter runs it · Esc says no · words say no, and why";
}
function answer(yes) { if (asking) command(yes ? "approve" : "deny", asking); }
new MutationObserver(askShow).observe($("log"), { childList: true, subtree: true, attributes: true, attributeFilter: ["class"] });
askShow();
placeholder();
box.addEventListener("keydown", (ev) => {
  if (!asking || secretFor || !slash.hidden || ev.isComposing) return;
  if (ev.key === "Enter" && !ev.shiftKey && val().trim() === "") { ev.preventDefault(); ev.stopImmediatePropagation(); answer(true); }
  else if (ev.key === "Escape") { ev.preventDefault(); answer(false); }
}, true);
form.addEventListener("htmx:beforeRequest", (ev) => {
  if (ev.target !== form || !asking || secretFor || !slash.hidden) return;
  if (val().trim() === "") { ev.preventDefault(); answer(true); } else answer(false);
});
// Hide the mouse pointer while typing and after 3 s without movement. Fine pointers only.
(() => {
  if (!matchMedia("(hover: hover) and (pointer: fine)").matches) return;
  const body = document.body;
  let timer = 0, lx = -1, ly = -1;
  const hide = () => { clearTimeout(timer); body.classList.add("nocursor"); };
  const idle = () => { clearTimeout(timer); timer = setTimeout(hide, 3000); };
  addEventListener("mousemove", (ev) => {
    if (ev.screenX === lx && ev.screenY === ly) return;
    lx = ev.screenX; ly = ev.screenY;
    body.classList.remove("nocursor");
    idle();
  }, true);
  addEventListener("mousedown", () => { body.classList.remove("nocursor"); idle(); }, true);
  addEventListener("keydown", (ev) => {
    if (ev.metaKey || ev.ctrlKey || ev.altKey || ["Shift", "Control", "Alt", "Meta"].includes(ev.key)) return;
    hide();
  }, true);
  idle();
})();

// The line takes a secret: "/connect <service> " (typed, or completed with Tab) locks it for that one value. A lock
// and the service's name show over it, the text is masked, spaces are dropped, and nothing of it is kept as a draft
// or asked of the server for rows. Enter (or Send) saves it with /connect; Esc, or Backspace on an empty line, leaves.
// As build/agent_line.tl's Line.SERVICES and serve's CONNECT: each one /connect saves a secret for.
const SERVICES = { github: ["GitHub", "token"], openrouter: ["OpenRouter", "key"], anthropic: ["Anthropic", "key"],
  "anthropic-admin": ["Anthropic admin", "key"] };
const lock = document.createElement("div");
lock.id = "secret";
lock.hidden = true;
box.before(lock);
function lockIcon() {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("class", "ico");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("aria-hidden", "true");
  const body = document.createElementNS(ns, "rect");
  for (const [k, v] of Object.entries({ x: "3", y: "7", width: "10", height: "7", rx: "1.5" })) body.setAttribute(k, v);
  const shackle = document.createElementNS(ns, "path");
  shackle.setAttribute("d", "M5.5 7V5a2.5 2.5 0 0 1 5 0v2");
  svg.append(body, shackle);
  return svg;
}
function maybeSecret() {
  if (secretFor) return;
  const m = /^\s*\/connect\s+(\S+)\s$/i.exec(val());
  const service = m && m[1].toLowerCase();
  if (service && SERVICES[service]) secretOn(service);
}
function secretOn(service) {
  const [label, what] = SERVICES[service];
  secretFor = service;
  stash = null;
  slashClose();
  setVal("");
  grow();
  try { localStorage.removeItem(DRAFT); } catch (err) { /* no storage */ }
  form.classList.add("secret");
  box.spellcheck = false;
  box.setAttribute("autocomplete", "off");
  box.setAttribute("autocapitalize", "off");
  box.placeholder = "Paste the " + label + " " + what + ". It is saved, never shown or sent to the model.";
  const name = document.createElement("span");
  name.className = "what";
  name.textContent = label + " " + what;
  const cancel = document.createElement("button");
  cancel.type = "button";
  cancel.textContent = "Cancel";
  cancel.addEventListener("click", () => { secretOff(); box.focus(); });
  lock.replaceChildren(lockIcon(), name, cancel);
  lock.hidden = false;
  box.focus();
}
function secretOff() {
  secretFor = null;
  form.classList.remove("secret");
  lock.hidden = true;
  lock.replaceChildren();
  box.spellcheck = true;
  box.removeAttribute("autocomplete");
  box.removeAttribute("autocapitalize");
  setVal("");
  grow();
  placeholder();
}
function secretSave() {
  const service = secretFor, value = val().replace(/\s+/g, "");
  secretOff();
  if (service && value) command("connect", service + " " + value);
}
box.addEventListener("input", () => {
  if (!secretFor) { maybeSecret(); return; }
  const v = val().replace(/\s+/g, "");
  if (v !== val()) setVal(v);
});
box.addEventListener("keydown", (ev) => {
  if (!secretFor || ev.isComposing) return;
  if (ev.key === "Enter") { ev.preventDefault(); ev.stopImmediatePropagation(); secretSave(); }
  else if (ev.key === "Escape" || (ev.key === "Backspace" && val() === "")) { ev.preventDefault(); ev.stopImmediatePropagation(); secretOff(); }
}, true);


// A running row of actions counts its time: "Running actions (12s)". The server draws the start (Unix seconds,
// data-since) and the time when it drew it; this counts on each second, as View.took writes a time.
function took(secs) {
  if (secs < 1) return "<1s";
  if (secs < 60) return secs + "s";
  if (secs < 3600) { const m = Math.floor(secs / 60), r = secs % 60; return m + "m" + (r ? " " + r + "s" : ""); }
  const h = Math.floor(secs / 3600), m = Math.floor((secs % 3600) / 60);
  return h + "h" + (m ? " " + m + "m" : "");
}
setInterval(() => {
  const now = Math.floor(Date.now() / 1000);
  for (const el of document.querySelectorAll(".gs.running .since[data-since]")) {
    const text = took(Math.max(0, now - Number(el.dataset.since)));
    if (el.textContent !== text) el.textContent = text;
  }
}, 1000);
