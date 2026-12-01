"use strict";
// The page is htmx: the server renders every message, tool box, status and "/" row, and the
// SSE extension swaps them in. This script does only what htmx does not: the keys of the
// line's "/" calls, keeping the log at its end, the composer's Enter and height, and the reload
// when the page's files change.
const $ = (id) => document.getElementById(id);
const box = $("text"), form = $("form");
// The session's view (#view: #past, and #scroller with #log, #live and #resume) is swapped whole when the page goes
// to another session (htmx, by the server's HX-Location). Its parts are found again then, and what watches them
// (observe below) watches the new ones.
let scroller = $("scroller");
const watching = [];
function observe(id, fn, options) {
  const o = new MutationObserver(fn);
  watching.push({ o, id, options });
  const el = $(id);
  if (el) o.observe(el, options);
  return o;
}
const inScroller = (ev) => ev.target instanceof Node && scroller.contains(ev.target);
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
// A page whose log came with it (the server's first paint) shows it now, at its end (app.css hides it till then).
document.documentElement.classList.add("ready");
scroller.scrollTop = goal();
// Our own easing fires scroll events too; they must not decide whether the reader is at the end.
document.addEventListener("scroll", (ev) => { if (ev.target !== scroller || following) return; stuck = atEnd(); jump.hidden = stuck; }, { passive: true, capture: true });
// The reader's hand takes over at once.
for (const name of ["wheel", "touchstart", "keydown", "pointerdown"]) document.addEventListener(name, (ev) => { if (inScroller(ev)) stopFollow(); }, { passive: true });
// A copy bar moving from cell to cell (below) is no new content: it neither scrolls nor shows ↓ Latest.
const inBar = (n) => { const el = n instanceof Element ? n : n.parentElement; return !!el && !!el.closest("#cellbar, #codebar"); };
const barMove = (r) => inBar(r.target) || (r.type === "childList" && [...r.addedNodes, ...r.removedNodes].every((n) => n.id === "cellbar" || n.id === "codebar"));
observe("scroller", (records) => {
  if (records.every(barMove)) return;
  if (stuck) follow();
  else jump.hidden = false;
}, { childList: true, subtree: true, characterData: true });

// The live answer. The server sends only the blocks that just ended and htmx appends them, so the blocks
// already shown are never rebuilt (no flash, a selection stays, nothing moves). They fade in one after another.
let live = $("live");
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
// A long log comes a page at a time: #older, above the log, fetches the page before what it has (the server puts it
// above, with the next #older). The first fetches as the page loads; each after that when it nears the view, two
// screens ahead, so a reader scrolling back seldom waits. The reader not at the end stays where they were.
let near = null, allOlder = false;
function watchOlder() {
  if (near) near.disconnect();
  const el = $("older");
  if (!el || !el.hasAttribute("hx-get")) return;
  if (allOlder) { setTimeout(() => { if (el.isConnected) htmx.trigger(el, "near"); }); return; }
  // Made afresh each time: a switch to another session (below) brings another #scroller.
  near = new IntersectionObserver((seen) => {
    for (const one of seen) if (one.isIntersecting && one.target.isConnected) htmx.trigger(one.target, "near");
  }, { root: $("scroller"), rootMargin: "200% 0px 0px 0px" });
  near.observe(el);
}
// htmx swaps a response at once, after htmx:beforeSwap: a microtask from there runs once the page is put above.
document.body.addEventListener("htmx:beforeSwap", (ev) => {
  if (!ev.detail.elt || ev.detail.elt.id !== "older" || stuck) return;
  const was = { top: scroller.scrollTop, height: scroller.scrollHeight };
  queueMicrotask(() => { if (!stuck) scroller.scrollTop = was.top + scroller.scrollHeight - was.height; });
});
document.body.addEventListener("htmx:load", (ev) => {
  const el = ev.detail.elt;
  if (el && el.id === "view") allOlder = false;
  if (el && (el.id === "older" || el.id === "view")) watchOlder();
});
// Find (cells.js) looks through the whole log: every earlier page is fetched, one after another, from then on.
window.agentOlderAll = () => { allOlder = true; watchOlder(); };
watchOlder();

// The on-screen keyboard: iOS keeps the layout viewport and shrinks only the visual one, and pans
// the page up to show the focused field. The body follows the visual viewport's height and the
// page is pinned back to the top, so the header stays and the composer sits right above the keys.
// The composer's height is a variable too, for what floats over the log.
const vv = window.visualViewport;
let tallest = 0;
// iOS's home-screen app with a translucent status bar draws the page from the screen's top, under the status bar,
// but reports a viewport (innerHeight, 100dvh) short by the status bar's inset: 812 of 874 on an iPhone 16 Pro.
// The body then ends that inset above the screen's bottom, an empty band under the composer. When the screen is
// taller than the viewport by the top inset alone, the body is the screen's height. Elsewhere this is 0: the
// stylesheet's 100dvh stands.
const STANDALONE = navigator.standalone === true || matchMedia("(display-mode: standalone)").matches;
const inset = document.createElement("div");
inset.style.cssText = "position:fixed;visibility:hidden;pointer-events:none;height:env(safe-area-inset-top)";
document.body.appendChild(inset);
function screenHeight() {
  if (!STANDALONE || !screen.height) return 0;
  const portrait = innerHeight >= innerWidth;
  const full = portrait ? Math.max(screen.width, screen.height) : Math.min(screen.width, screen.height);
  const top = inset.offsetHeight;
  const gap = full - innerHeight;
  return top > 0 && gap > 0 && Math.abs(gap - top) <= 2 ? full : 0;
}
function fit() {
  if (vv && box.value) grow(); // the line's cap follows the keyboard
  // With the keyboard up there is no home indicator under the composer, so no inset under it. iOS may shrink
  // innerHeight with the keyboard too, so the test is against the tallest the viewport has been.
  const typing = !!document.activeElement && document.activeElement.matches("textarea, input");
  if (vv) tallest = typing ? Math.max(tallest, Math.round(vv.height)) : Math.round(vv.height);
  const kb = !!vv && Math.max(tallest, innerHeight) - vv.height > 120;
  document.documentElement.classList.toggle("kb", kb);
  // The body follows the visual viewport only while the keyboard is up. A field can have the focus with no keyboard
  // (the page puts it in the line as it opens; iOS shows no keys for that), and iOS (the home-screen app most) may
  // send no resize as the keyboard goes: a height kept from then left the composer above the bottom. Otherwise the
  // body is the screen's height where iOS reports a viewport short of it (screenHeight), else the stylesheet's 100dvh.
  const root = document.documentElement.style;
  const full = screenHeight();
  if (kb && typing) {
    document.body.style.height = Math.round(vv.height) + "px";
    root.setProperty("--vvh", Math.round(vv.height) + "px");
  } else if (full) {
    document.body.style.height = full + "px";
    root.removeProperty("--vvh");
  } else {
    document.body.style.removeProperty("height");
    root.removeProperty("--vvh");
  }
  if (scrollY) scrollTo(0, 0);
  document.documentElement.style.setProperty("--form-h", form.offsetHeight + "px");
  if (stuck) scroller.scrollTop = scroller.scrollHeight;
}
// Only a resize (the keyboard) refits; iOS's own panning while a swipe settles must not be fought,
// or the page and iOS take turns moving it and it oscillates.
if (vv) vv.addEventListener("resize", fit);
addEventListener("resize", fit);
new ResizeObserver(fit).observe(form);
// The keyboard going: fit once the focus has left, and again once its animation is done.
document.addEventListener("focusout", () => { setTimeout(fit, 0); setTimeout(fit, 400); });
document.addEventListener("focusin", () => setTimeout(fit, 0));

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

// The model and effort buttons and the context, cache and budget indicators are the server's (View.chips,
// View.meter, View.budget), swapped in out of band. A tap on a button puts its data-line in the composer.
const stats = $("stats");
document.addEventListener("click", (ev) => {
  const b = ev.target instanceof Element ? ev.target.closest("#form button[data-line]") : null;
  if (b) line(b.dataset.line);
});
// The context meter (#st-ctx, the server's) is drawn as Send's round border: its share goes to --ctx on the form, and
// past the target the ring is red (ctx-warn). #stats itself is hidden.
function ctxRing() {
  const ring = $("ring"), meter = $("st-ctx");
  const pct = ring && meter && !meter.hidden ? parseFloat(ring.getAttribute("stroke-dasharray")) || 0 : 0;
  form.style.setProperty("--ctx", String(Math.max(0, Math.min(100, pct))));
  form.classList.toggle("ctx-warn", !!meter && meter.classList.contains("warn"));
  const send = $("send");
  if (send && meter && meter.title) send.title = (send.getAttribute("aria-label") || "Send") + " (Enter) · " + meter.title;
}
new MutationObserver(ctxRing).observe(stats, { childList: true, subtree: true, attributes: true });
new MutationObserver(ctxRing).observe(form, { childList: true, subtree: true, attributeFilter: ["id"] });
ctxRing();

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
  if (source && !source.agentReset) {
    source.agentReset = true;
    source.addEventListener("reset", () => resync("reset"));
    // The page's files changed (serve --assets, an edit): load them again. The page names its scripts and styles by
    // their content, so what it runs is what the server sent it.
    source.addEventListener("reload", () => reload());
  }
});
document.body.addEventListener("htmx:sseBeforeMessage", () => { inEvent = true; setTimeout(() => { inEvent = false; }); });
// While #older still has earlier parts to fetch, an update of one of them finds nothing: no matter, they come as they
// are now.
document.body.addEventListener("htmx:oobErrorNoTarget", () => {
  const partial = $("older") && $("older").hasAttribute("hx-get");
  if (inEvent && !partial && Date.now() - openAt > 3000) resync("missing");
});
document.body.addEventListener("htmx:sseError", () => { link.className = "down"; link.title = "reconnecting…"; link.textContent = "offline"; });
// A phone that slept or lost its network often holds a dead event stream: when the page is back
// or the network is, and the stream is not up a moment later, reload (the draft is kept).
let wakeTimer = 0;
// A kept session's page has no event stream: nothing comes, so there is nothing to be connected to.
const streamless = () => !document.querySelector("[sse-connect]");
function keptLink() { if (streamless()) { link.className = "up"; link.title = "read only"; link.textContent = ""; } }
keptLink();
function wake() {
  if (streamless()) return;
  clearTimeout(wakeTimer);
  wakeTimer = setTimeout(() => { if (link.className !== "up" && navigator.onLine !== false) reload(); }, 3000);
}
// Another session, in place: the server's answer to /go (and Ctrl+1..9) is an HX-Location, and htmx swaps in that
// session's #view, whose new event stream brings its log, header and buttons (and wakes an asleep one). The SSE
// extension closes the old stream as its element goes. No file is loaded again, so a switch on a phone costs a
// round trip, not a page load. What the old view had open (a menu, "/", a search) closes; the new one follows its end.
document.body.addEventListener("htmx:beforeSwap", (ev) => {
  const t = ev.detail && ev.detail.target;
  if (!t || t.id !== "view") return;
  slashClose();
  closeMenu();
  findClose();
  unmark();
});
document.body.addEventListener("htmx:load", (ev) => {
  const el = ev.detail && ev.detail.elt;
  if (!el || el.id !== "view") return;
  scroller = $("scroller");
  log = $("log");
  live = $("live");
  for (const w of watching) { w.o.disconnect(); const at = $(w.id); if (at) w.o.observe(at, w.options); }
  stuck = true;
  jump.hidden = true;
  scroller.scrollTop = goal();
  shown = 0;
  above = null;
  keptLink();
  if (window.agentEvent) window.agentEvent("nav", "switch", null, { to: el.dataset.session ? "s" : "root" });
  placeholder();
  askShow();
  arm();
});
// The view of the page's own address again, with a new event stream: the server sends the log afresh. How it
// swaps (the whole #view, from the page) is #view's own hx-swap and hx-select.
function refreshView() { htmx.ajax("GET", location.pathname, { source: "#view", target: "#view" }); }
// A page drawn before its log started over (a context cleared, a log past its limits) asks for earlier parts the
// server no longer names so: it draws its view again.
document.body.addEventListener("agentStale", () => refreshView());
// A page left open while its session goes on grows without end: every cell the stream sends stays. Once its log
// passes MAX_CELLS cells (or the page MAX_NODES elements), and the reader is at its end with nothing going on, the
// view is drawn again: its end, and #older for the rest, as a page that loads afresh. Nothing the reader sees moves.
const MAX_CELLS = 600, MAX_NODES = 40000;
let trimTimer = 0;
function trimLater() { clearTimeout(trimTimer); trimTimer = setTimeout(trim, 5000); }
function trim() {
  if (streamless() || ($("log").childElementCount <= MAX_CELLS && document.getElementsByTagName("*").length <= MAX_NODES)) return;
  const busy = $("send") && $("send").getAttribute("aria-label") === "Steer";
  const sel = getSelection();
  const quiet = stuck && !document.hidden && !busy && !live.childElementCount && (!sel || sel.isCollapsed) &&
    !document.querySelector("#log .cur") && (!$("slash") || $("slash").hidden) && $("past").childElementCount === 0;
  if (!quiet) { trimLater(); return; }
  if (window.agentEvent) window.agentEvent("log", "trim", null, { cells: $("log").childElementCount, nodes: document.getElementsByTagName("*").length });
  refreshView();
}
document.body.addEventListener("htmx:sseMessage", trimLater);
// Back and Forward: no copies of old views are kept (a view is its event stream), so a step back loads its page.
htmx.config.historyCacheSize = 0;
htmx.config.refreshOnHistoryMiss = true;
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
  if (leftAt && Date.now() - leftAt > STALE_MS) refreshView();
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
