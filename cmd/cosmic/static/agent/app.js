"use strict";
// The page is htmx: the server renders every message, tool box, status and palette row, and the
// SSE extension swaps them in. This script does only what htmx does not: the keys of the
// command palette, keeping the log at its end, the composer's Enter and height, and the reload
// when the page's files change.
const $ = (id) => document.getElementById(id);
const scroller = $("scroller"), box = $("text"), form = $("form"), palette = $("palette"), q = $("q");
const results = $("results"), settings = $("settings"), jump = $("jump"), notice = $("notice");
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
let stuck = true;
const atEnd = () => scroller.scrollTop + scroller.clientHeight >= scroller.scrollHeight - 48;
scroller.addEventListener("scroll", () => { stuck = atEnd(); jump.hidden = stuck; }, { passive: true });
new MutationObserver(() => {
  if (stuck) scroller.scrollTop = scroller.scrollHeight;
  else jump.hidden = false;
}).observe(scroller, { childList: true, subtree: true, characterData: true });
jump.addEventListener("click", () => { scroller.scrollTop = scroller.scrollHeight; stuck = true; jump.hidden = true; });

// The on-screen keyboard: iOS keeps the layout viewport and shrinks only the visual one, and pans
// the page up to show the focused field. The body follows the visual viewport's height and the
// page is pinned back to the top, so the header stays and the composer sits right above the keys.
// The composer's height is a variable too, for what floats over the log.
const vv = window.visualViewport;
function fit() {
  if (vv) {
    const root = document.documentElement.style;
    document.body.style.height = Math.round(vv.height) + "px";
    root.setProperty("--vvh", Math.round(vv.height) + "px");
  }
  if (scrollY) scrollTo(0, 0);
  document.documentElement.style.setProperty("--form-h", form.offsetHeight + "px");
  // With the keyboard up there is no home indicator under the composer.
  document.documentElement.classList.toggle("kb", !!vv && innerHeight - vv.height > 120);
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
const SCROLLS = "#scroller, #past, #results, #chips, #settings-body, pre, .returned, .msg.md table";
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
const modelChip = $("model-chip"), effortChip = $("effort-chip"), meter = $("ctx");
function showModel() {
  const meta = $("meta");
  if (!meta) return;
  // The server names the model as people say it ("Sonnet 4.5"); the id is in the title.
  const id = meta.dataset.model || "";
  const name = meta.dataset.name || id;
  if (modelChip.textContent !== name) modelChip.textContent = name;
  modelChip.title = id ? id + " (change the model)" : "Change the model";
  const effort = meta.dataset.effort || "";
  effortChip.textContent = effort || "effort";
  effortChip.classList.toggle("unset", !effort);
  const used = Number(meta.dataset.context || 0), all = Number(meta.dataset.window || 200000);
  const share = all > 0 ? Math.min(1, used / all) : 0;
  meter.hidden = used <= 0;
  meter.style.setProperty("--used", Math.round(share * 100) + "%");
  meter.classList.toggle("full", share >= 0.8);
  meter.title = Math.round(share * 100) + "% of the context (" + used.toLocaleString() + " of " + all.toLocaleString() + " tokens)";
  meter.setAttribute("aria-label", meter.title);
}
new MutationObserver(showModel).observe($("top"), { childList: true, subtree: true, characterData: true, attributes: true });
showModel();

// The connection: a dot in the header, and a reload when the server lost the events we had.
const link = $("link");
document.body.addEventListener("htmx:sseOpen", () => { link.className = "up"; link.title = "connected"; });
document.body.addEventListener("htmx:sseError", () => { link.className = "down"; link.title = "reconnecting…"; });
// A phone that slept or lost its network often holds a dead event stream: when the page is back
// or the network is, and the stream is not up a moment later, reload (the draft is kept).
let wakeTimer = 0;
function wake() {
  clearTimeout(wakeTimer);
  wakeTimer = setTimeout(() => { if (link.className !== "up" && navigator.onLine !== false) location.reload(); }, 3000);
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
  if (leftAt && Date.now() - leftAt > STALE_MS) { location.reload(); return; }
  fit();
  setTimeout(fit, 300);
  wake();
});
addEventListener("online", wake);
// The browser knows the network is gone before the stream says so.
addEventListener("offline", () => { link.className = "down"; link.title = "offline"; });
addEventListener("pageshow", (ev) => { if (ev.persisted) { fit(); location.reload(); } });

// The composer: Enter sends (Shift+Enter, or any Enter on a touch screen, adds a line); it grows
// with its text, and keeps a draft across reloads.
function grow() {
  box.style.height = "auto";
  box.style.height = Math.min(box.scrollHeight, innerHeight * 0.4) + "px";
}
const DRAFT = "agent-draft";
try { box.value = localStorage.getItem(DRAFT) || ""; } catch (err) { /* no storage */ }
grow();
box.addEventListener("input", () => {
  grow();
  try { localStorage.setItem(DRAFT, box.value); } catch (err) { /* no storage */ }
});
box.addEventListener("keydown", (ev) => {
  if (ev.key === "Enter" && !ev.shiftKey && !ev.isComposing && !coarse) {
    ev.preventDefault();
    if (box.value.trim() || chips.childElementCount) htmx.trigger(form, "submit");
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
form.addEventListener("htmx:afterRequest", (ev) => {
  if (ev.target !== form || !ev.detail.successful) return;
  box.value = "";
  grow();
  try { localStorage.removeItem(DRAFT); } catch (err) { /* no storage */ }
  chips.replaceChildren();
  notice.replaceChildren();
  stuck = true;
});

// A slash command in the composer is the page's own, not a prompt: "/sessions" (or "/list") opens
// the session list, whatever the keyboard.
form.addEventListener("htmx:beforeRequest", (ev) => {
  if (ev.target !== form) return;
  const m = box.value.trim().match(/^\/(sessions|list)$/i);
  if (!m) return;
  ev.preventDefault();
  box.value = "";
  grow();
  try { localStorage.removeItem(DRAFT); } catch (err) { /* no storage */ }
  openSessions();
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

// The command palette: ⌘K or Ctrl+K opens it; the server searches; arrows move, Enter runs.
function items() { return [...results.querySelectorAll(".item:not([disabled])")]; }
function pick(i) {
  const all = items();
  all.forEach((el, j) => el.setAttribute("aria-selected", String(j === i)));
  if (all[i]) all[i].scrollIntoView({ block: "nearest" });
}
function picked() { return items().findIndex((el) => el.getAttribute("aria-selected") === "true"); }
// `start` is the search it opens on ("session ", "model "): its rows (fetched ahead) are in before the
// dialog is shown, so the first paint is the picker itself, not the full list and then the scope.
function openPalette(start = "") {
  if (palette.open) { palette.close(); return; }
  if (settings.open) settings.close();
  q.value = start;
  waiting = false;
  // On a touch screen the keyboard would cover the list: the field wakes (and the keyboard comes) on a tap.
  q.readOnly = coarse;
  warmed(start);
  palette.showModal();
  if (coarse) q.blur(); else q.focus();
  htmx.trigger(q, "palette");
}
$("open-palette").addEventListener("click", () => openPalette());
modelChip.addEventListener("click", () => openPalette("model "));
effortChip.addEventListener("click", () => openPalette("effort "));
meter.addEventListener("click", () => say(meter.title));
// The session picker: the palette's "session " scope (its rows carry model, size, cost and day; the
// "All sessions" row there opens the full list page).
function openSessions() { if (palette.open) palette.close(); openPalette("session "); }
$("sessions-link").addEventListener("click", openSessions);
q.addEventListener("click", () => { if (q.readOnly) { q.readOnly = false; q.blur(); q.focus(); } });
document.addEventListener("keydown", (ev) => {
  if ((ev.metaKey || ev.ctrlKey) && !ev.altKey && ev.key.toLowerCase() === "k") { ev.preventDefault(); openPalette(); }
});
// The group a row is under: the nearest group title before it.
function groupOf(el) {
  for (let at = el && el.previousElementSibling; at; at = at.previousElementSibling) {
    if (at.classList.contains("group")) return at.textContent.trim();
  }
  return "";
}
function search(text) { q.value = text; warmed(text); htmx.trigger(q, "palette"); }

// The pickers people open most are fetched ahead, so the palette shows rows at once; the server's
// fresh answer replaces them a moment later.
const warm = new Map();
let shownHtml = null;
const WARM = ["", "session ", "model ", "effort "];
function prefetch() {
  for (const text of WARM) {
    let base = {};
    try { base = JSON.parse(document.body.getAttribute("hx-headers") || "{}"); } catch (err) { /* none */ }
    fetch("/ui/palette?q=" + encodeURIComponent(text), { headers: { ...base, "HX-Request": "true", "HX-Current-URL": location.href } })
      .then((r) => r.ok ? r.text() : null).then((html) => { if (html != null) warm.set(text, html); }).catch(() => {});
  }
}
function warmed(text) {
  moved = -1;
  const html = warm.get(text);
  // Never under a request on its way: htmx would abort it.
  if (html == null || document.querySelector("#palette .htmx-request")) return;
  shownHtml = html;
  // htmx makes the nodes (and wires their attributes): the script writes no markup itself.
  htmx.swap(results, html, { swapStyle: htmx.config.defaultSwapStyle });
  pick(0);
}
setTimeout(prefetch, 800);
palette.addEventListener("close", () => setTimeout(prefetch, 300));
q.addEventListener("keydown", (ev) => {
  const n = items().length;
  const ctrl = ev.ctrlKey && !ev.metaKey && !ev.altKey;
  if (ev.key === "Escape") { ev.preventDefault(); palette.close(); }
  else if (ev.key === "ArrowDown" || (ctrl && ev.key === "n")) { ev.preventDefault(); pick((picked() + 1) % n); moved = picked(); }
  else if (ev.key === "ArrowUp" || (ctrl && ev.key === "p")) { ev.preventDefault(); pick((picked() - 1 + n) % n); moved = picked(); }
  else if (ev.key === "Tab" && !ev.shiftKey) {
    // Tab drills into the picked row's group: the search is then that group's alone.
    ev.preventDefault();
    const g = groupOf(items()[Math.max(0, picked())]);
    if (g && !results.querySelector(".scope")) search(g.toLowerCase() + " ");
  }
  else if (ev.key === "Backspace" && results.querySelector(".scope") && /^\s*[a-z]+:?\s+$/i.test(q.value)) {
    // Backspace on a bare scope leaves it at once.
    ev.preventDefault(); search("");
  }
  else if (ev.key === "Enter") {
    ev.preventDefault();
    // Rows for what was typed may still be on their way: run the pick once they are in.
    if (shownFor !== q.value || results.querySelector(".htmx-added")) {
      waiting = true;
      if (asked !== q.value) htmx.trigger(q, "palette");
    } else runPicked();
  }
});
let asked = null, shownFor = null, waiting = false;
function runPicked() {
  const one = items()[Math.max(0, picked())];
  if (one) one.click();
}
q.addEventListener("htmx:configRequest", (ev) => { asked = ev.detail.parameters.q; });
// A fresh answer keeps a pick the keys moved to (rows shown ahead from the prefetch may have been
// moved through already); else the first row.
let moved = -1;
q.addEventListener("input", () => { moved = -1; });
results.addEventListener("htmx:afterSwap", () => pick(moved >= 0 ? Math.min(moved, items().length - 1) : 0));
function settled() {
  shownFor = asked;
  if (waiting && shownFor === q.value) { waiting = false; runPicked(); }
}
results.addEventListener("htmx:afterSettle", settled);
// An answer that is the very rows already shown (from the prefetch) swaps nothing: no repaint, no blip.
results.addEventListener("htmx:beforeSwap", (ev) => {
  if (ev.detail.target !== results) return;
  if (ev.detail.serverResponse !== shownHtml) { shownHtml = ev.detail.serverResponse; return; }
  ev.detail.shouldSwap = false;
  settled();
});
results.addEventListener("pointermove", (ev) => {
  const el = ev.target.closest(".item");
  if (el && !el.disabled) pick(items().indexOf(el));
});
// A row runs a request: the palette closes once its answer is in, so nothing flashes between the
// palette and what replaces it (the settings dialog opens first, then the palette goes).
results.addEventListener("htmx:afterRequest", () => { palette.close(); });
palette.addEventListener("close", () => { if (!settings.open && !coarse) box.focus(); });
for (const d of [palette, settings]) {
  d.addEventListener("click", (ev) => { if (ev.target === d) d.close(); });
}
// Settings open once their form is in.
document.body.addEventListener("htmx:afterSwap", (ev) => {
  const t = ev.detail && ev.detail.target;
  if (!t) return;
  if (t.id === "settings-body" && !settings.open) { settings.showModal(); palette.close(); }
  if (t.id === "past") { $("past").scrollTop = 0; stuck = true; scroller.scrollTop = scroller.scrollHeight; }
});

// Where the page's files are read from a directory (serve --assets), an edit to one reloads the page.
(async function watch() {
  let seen = null;
  for (;;) {
    try {
      const res = await fetch("/version", { cache: "no-store" });
      const now = res.ok ? (await res.text()).trim() : "";
      if (now === "") return;
      if (seen !== null && now !== seen) { location.reload(); return; }
      // The app's files may have come from the cache at launch: if the server's are newer than
      // the ones this page last ran, load again once the cache has them.
      if (seen === null) {
        let ran = null;
        try { ran = localStorage.getItem("agent-version"); localStorage.setItem("agent-version", now); } catch (err) { /* no storage */ }
        if (ran !== null && ran !== now) { setTimeout(() => location.reload(), 600); return; }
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
