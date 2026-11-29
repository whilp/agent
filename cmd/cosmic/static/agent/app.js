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
function follow() {
  if (following) return;
  const goal = () => scroller.scrollHeight - scroller.clientHeight;
  // A long way (a session just opened) is a jump; a block or two is an ease.
  if (calm.matches || goal() - scroller.scrollTop > scroller.clientHeight) { scroller.scrollTop = goal(); return; }
  const step = () => {
    const left = goal() - scroller.scrollTop;
    if (!stuck || left <= 0.5) { following = 0; if (stuck) scroller.scrollTop = goal(); return; }
    scroller.scrollTop += Math.max(1, Math.ceil(left * 0.2));
    following = requestAnimationFrame(step);
  };
  following = requestAnimationFrame(step);
}
// Our own easing fires scroll events too; they must not decide whether the reader is at the end.
scroller.addEventListener("scroll", () => { if (following) return; stuck = atEnd(); jump.hidden = stuck; }, { passive: true });
// The reader's hand takes over at once.
for (const name of ["wheel", "touchstart", "keydown", "pointerdown"]) scroller.addEventListener(name, stopFollow, { passive: true });
new MutationObserver(() => {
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

// The on-screen keyboard: iOS keeps the layout viewport and shrinks only the visual one, and pans
// the page up to show the focused field. The body follows the visual viewport's height and the
// page is pinned back to the top, so the header stays and the composer sits right above the keys.
// The composer's height is a variable too, for what floats over the log.
const vv = window.visualViewport;
let tallest = 0;
function fit() {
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
  const el = t.closest(SCROLLS);
  if (!el) { ev.preventDefault(); return; }
  if (Math.abs(dx) > Math.abs(dy)) return;
  const top = el.scrollTop <= 0, end = el.scrollTop + el.clientHeight >= el.scrollHeight - 1;
  if ((dy > 0 && top) || (dy < 0 && end)) ev.preventDefault();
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
// (#bal, in the hidden #st-load) has the target and the budget. A tap shows the budget's details.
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
// Leaving the app: drop the composer's focus (the draft is kept), or iOS brings the keyboard back
// over an old page on return. Coming back after a while: the event stream is surely dead and the
// page may be stale, so load it afresh (the log replays once; the draft stays).
let leftAt = 0;
const STALE_MS = 20000;
document.addEventListener("visibilitychange", () => {
  if (document.hidden) {
    leftAt = Date.now();
    if (document.activeElement === box) box.blur();
    return;
  }
  if (leftAt && Date.now() - leftAt > STALE_MS) { reload(); return; }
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
  box.style.height = Math.min(box.scrollHeight, innerHeight * 0.4) + "px";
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
  if ((ev.metaKey || ev.ctrlKey) && !ev.altKey && ev.key.toLowerCase() === "k") { ev.preventDefault(); line("/go "); }
  // ⌘1 (Ctrl+1) is the meta session, ⌘2..⌘9 the other sessions, lowest number first. A browser tab may keep ⌘digit
  // for its tabs; Ctrl+digit then does the same. A slot with no session answers 204, and the page stays.
  const slot = /^Digit([1-9])$/.exec(ev.code || "");
  if (slot && (ev.metaKey || ev.ctrlKey) && !ev.altKey && !ev.shiftKey) { ev.preventDefault(); location.assign("/slot/" + slot[1]); }
});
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
      // The app's files may have come from the cache at launch: if the server's are newer than
      // the ones this page last ran, load again once the cache has them.
      if (seen === null) {
        let ran = null;
        try { ran = localStorage.getItem("agent-version"); localStorage.setItem("agent-version", now); } catch (err) { /* no storage */ }
        if (ran !== null && ran !== now) { setTimeout(reload, 600); return; }
      }
      seen = now;
    } catch (err) { /* the server is restarting: try again */ }
    await new Promise((done) => setTimeout(done, 700));
  }
})();

if ("serviceWorker" in navigator) navigator.serviceWorker.register("/sw.js").catch(() => {});

// A turn that failed for a while ("try again in 20 s") offers Retry once the wait is over.
function arm() {
  const b = document.querySelector("#resume button[data-wait]");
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
  return (said || el).textContent.trim();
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
  if (all[i]) all[i].scrollIntoView({ block: "nearest" });
}
const slashPicked = () => slashRows().findIndex((el) => el.getAttribute("aria-selected") === "true");
function slashQuery() {
  const m = val().match(/^\/([^\n]*)$/);
  return m ? m[1] : null;
}
function slashClose() { slash.hidden = true; slash.replaceChildren(); form.classList.remove("picking"); }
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
async function slashShow() {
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
  if (!slashRows().length) { slashClose(); return; }
  slash.hidden = false;
  form.classList.add("picking");
  slashPick(0);
}
box.addEventListener("input", slashShow);
box.addEventListener("blur", () => setTimeout(() => { if (document.activeElement !== box && !slash.matches(":hover")) slashClose(); }, 150));
box.addEventListener("keydown", (ev) => {
  if (slash.hidden || ev.isComposing) return;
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
slash.addEventListener("htmx:beforeRequest", () => { unstash(); if (!val()) try { localStorage.removeItem(DRAFT); } catch (err) { /* none */ } });
slash.addEventListener("htmx:afterRequest", () => setTimeout(slashClose));
slash.addEventListener("pointerdown", (ev) => ev.preventDefault());
slash.addEventListener("pointermove", (ev) => {
  const el = ev.target.closest(".item");
  if (el && !el.disabled) slashPick(slashRows().indexOf(el));
});

// Keys on a desktop, where no field has the focus: j and k go to the next and the last prompt, o opens (or
// closes) the tool boxes of the turn shown, e goes to the composer.
const shownLog = () => ($("past").childElementCount ? $("past") : $("log"));
const scrolls = () => ($("past").childElementCount ? $("past") : scroller);
function turns() { return [...shownLog().querySelectorAll(":scope > .msg.user")]; }
// The turn the keys went to while its prompt shows (near the end, a prompt cannot scroll to the top); else
// the turn at the top of the view: the last prompt at or above it.
function turnAt() {
  const all = turns(), view = scrolls().getBoundingClientRect(), top = view.top + 4;
  const marked = all.findIndex((el) => el.classList.contains("at"));
  if (marked >= 0) {
    const r = all[marked].getBoundingClientRect();
    if (r.top >= view.top - 2 && r.top < view.bottom - 20) return marked;
  }
  let at = -1;
  all.forEach((el, i) => { if (el.getBoundingClientRect().top <= top + 1) at = i; });
  return at;
}
function goTurn(i) {
  const all = turns();
  if (!all.length) return;
  const el = all[Math.max(0, Math.min(i, all.length - 1))];
  for (const one of shownLog().querySelectorAll(".msg.user.at")) one.classList.remove("at");
  el.classList.add("at");
  el.scrollIntoView({ block: "start" });
  if (scrolls() === scroller) { stuck = atEnd(); jump.hidden = stuck; }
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
document.addEventListener("keydown", (ev) => {
  if (ev.metaKey || ev.ctrlKey || ev.altKey || ev.repeat) return;
  const t = ev.target;
  if (t instanceof Element && t.closest("input, textarea, select, [contenteditable], dialog")) return;
  if (!menu.hidden) return;
  const key = ev.key;
  // Browsing (a prompt is marked: Esc on an empty line marks one) gives j, k, o and e to the log. Any other
  // printable key, and every one when not browsing, goes to the line: typing anywhere types there.
  const browsing = !!shownLog().querySelector(".msg.user.at");
  if (key === " " && t instanceof Element && t.closest("button, a, summary")) return; // Space presses what has the focus
  if (key.length === 1 && !(browsing && "jkoe".includes(key))) {
    ev.preventDefault();
    for (const one of shownLog().querySelectorAll(".msg.user.at")) one.classList.remove("at");
    box.focus();
    const at = box.value.length;
    box.setRangeText(key, at, at, "end");
    box.dispatchEvent(new Event("input", { bubbles: true }));
    return;
  }
  if (!browsing) return;
  if (key === "j" || key === "k") {
    ev.preventDefault();
    const at = turnAt(), all = turns();
    // On the last prompt's turn, j goes to the end.
    if (key === "j" && at >= all.length - 1 && scrolls() === scroller) { scroller.scrollTop = scroller.scrollHeight; stuck = true; jump.hidden = true; return; }
    goTurn(key === "j" ? at + 1 : (at < 0 ? 0 : (all[at] && all[at].getBoundingClientRect().top < scrolls().getBoundingClientRect().top - 2 ? at : at - 1)));
  } else if (key === "o") {
    ev.preventDefault();
    const boxes = turnParts(Math.max(0, turnAt())).flatMap((el) => [...(el.matches("details") ? [el] : []), ...el.querySelectorAll("details")])
      .filter((d) => d.closest(".tool, .runs, .msg.report"));
    const open = boxes.some((d) => !d.open);
    for (const d of boxes) d.open = open;
  } else if (key === "e") {
    ev.preventDefault();
    for (const one of shownLog().querySelectorAll(".msg.user.at")) one.classList.remove("at");
    box.focus();
  }
});
// Esc on an empty line (no rows, no OK?) leaves it to browse the log: the prompt at the top is marked, and j, k,
// o and e work until a key types into the line again.
box.addEventListener("keydown", (ev) => {
  if (ev.key !== "Escape" || ev.defaultPrevented || val() !== "" || !slash.hidden || asking) return;
  const all = turns();
  if (!all.length) return;
  box.blur();
  const at = turnAt();
  goTurn(at < 0 ? all.length - 1 : at);
});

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
  box.placeholder = id ? "Words here continue #" + id + " · / for functions" : PLAIN;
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
  ask.replaceChildren(askPart("span", "okq", "OK?"), askPart("span", "what", card.dataset.what || "proposal #" + id), run, no);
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
const SERVICES = { github: ["GitHub", "token"], openrouter: ["OpenRouter", "key"], anthropic: ["Anthropic", "key"] };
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

