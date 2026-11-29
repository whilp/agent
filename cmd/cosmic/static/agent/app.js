"use strict";
// The page is htmx: the server renders every message, tool box, status and palette row, and the
// SSE extension swaps them in. This script does only what htmx does not: the keys of the
// command palette, keeping the log at its end, the composer's Enter and height, and the reload
// when the page's files change.
const $ = (id) => document.getElementById(id);
// The composer's element, as the settings chose it (a cookie, so it is this browser's): iOS treats each its own
// way, the bar over the keyboard among them. The page has a text area; another kind takes its place here.
(function chooseInput() {
  const m = document.cookie.match(/(?:^|;\s*)agent_input=([^;]*)/);
  const kind = m ? decodeURIComponent(m[1]) : "textarea";
  const old = document.getElementById("text");
  document.documentElement.dataset.input = kind;
  if (!old || kind === "textarea") return;
  if (kind === "textarea-plain") {
    for (const [k, v] of [["autocomplete", "off"], ["autocorrect", "off"], ["autocapitalize", "off"], ["spellcheck", "false"]]) old.setAttribute(k, v);
    return;
  }
  let el = null;
  if (kind === "plaintext" || kind === "rich") {
    el = document.createElement("div");
    el.setAttribute("contenteditable", kind === "rich" ? "true" : "plaintext-only");
    el.setAttribute("role", "textbox");
    el.setAttribute("aria-multiline", "true");
    el.setAttribute("aria-label", old.placeholder);
    el.dataset.placeholder = old.placeholder;
  } else if (kind === "search" || kind === "text") {
    el = document.createElement("input");
    el.type = kind;
    el.name = "text";
    el.placeholder = old.placeholder;
    el.autocomplete = "off";
    el.setAttribute("enterkeyhint", "send");
  }
  if (!el) return;
  el.id = "text";
  old.replaceWith(el);
})();
const scroller = $("scroller"), box = $("text"), form = $("form"), palette = $("palette"), q = $("q");
const results = $("results"), settings = $("settings"), jump = $("jump"), notice = $("notice");
// The composer's text, whatever its element: an editable div has no value.
const editable = !("value" in box);
const val = () => editable ? box.innerText.replace(/\n$/, "") : box.value;
function typed() {
  if (editable && box.textContent === "") box.replaceChildren();
  box.closest(".field").classList.toggle("typed", val().trim() !== "");
}
function setVal(text) {
  if (editable) box.textContent = text; else box.value = text;
  typed();
}
// The caret to the end of the text.
function caretEnd() {
  if (!editable) { box.setSelectionRange(box.value.length, box.value.length); return; }
  const range = document.createRange();
  range.selectNodeContents(box);
  range.collapse(false);
  const sel = getSelection();
  sel.removeAllRanges();
  sel.addRange(range);
}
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
  const typing = document.activeElement && document.activeElement.matches("textarea, input, [contenteditable]");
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
  // "effort high", or "effort auto" while the model picks its own.
  const level = effort || "auto";
  if (effortChip.dataset.level !== level) {
    const tag = document.createElement("span");
    tag.textContent = "effort ";
    effortChip.replaceChildren(tag, level);
    effortChip.dataset.level = level;
  }
  effortChip.classList.toggle("unset", !effort);
  const used = Number(meta.dataset.context || 0), all = Number(meta.dataset.window || 200000);
  const share = all > 0 ? Math.min(1, used / all) : 0;
  meter.hidden = used <= 0;
  meter.style.setProperty("--used", Math.round(share * 100) + "%");
  meter.classList.toggle("full", share >= 0.8);
  meter.dataset.pct = Math.round(share * 100) + "%";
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
  if (box.tagName !== "TEXTAREA") return; // an editable div grows by itself; a field is one line
  box.style.height = "auto";
  box.style.height = Math.min(box.scrollHeight, innerHeight * 0.4) + "px";
}
const DRAFT = "agent-draft";
try { setVal(localStorage.getItem(DRAFT) || ""); } catch (err) { /* no storage */ }
grow();
box.addEventListener("input", () => {
  grow();
  typed();
  try { localStorage.setItem(DRAFT, val()); } catch (err) { /* no storage */ }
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
  // An editable div takes what is pasted as text, never as markup.
  if (box.getAttribute("contenteditable") === "true" && !pics.length) {
    ev.preventDefault();
    document.execCommand("insertText", false, data.getData("text/plain"));
    return;
  }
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
form.addEventListener("htmx:beforeRequest", (ev) => {
  if (ev.target !== form || ev.defaultPrevented) return;
  const text = val();
  if (/^\s*\/(sessions|list|lab)\s*$/i.test(text)) return; // the page's own command, below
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
// The server's message is in the log after the pending one: the pending one goes (in the same paint).
document.body.addEventListener("htmx:afterSwap", (ev) => {
  if (!ev.detail || ev.detail.target !== log) return;
  for (const p of log.querySelectorAll(".msg.sending")) {
    let n = p.nextElementSibling;
    while (n && !n.matches(".msg.user")) n = n.nextElementSibling;
    if (n) p.remove();
  }
});
form.addEventListener("htmx:afterRequest", (ev) => {
  if (ev.target !== form) return;
  if (!ev.detail.successful) {
    dropPending();
    if (sent && val() === "") { setVal(sent); grow(); try { localStorage.setItem(DRAFT, val()); } catch (err) { /* no storage */ } }
    return;
  }
  chips.replaceChildren();
  notice.replaceChildren();
  stuck = true;
});

// The form sends the composer's text whatever its element (an editable div is no form field).
form.addEventListener("htmx:configRequest", (ev) => { if (ev.target === form) ev.detail.parameters.text = val(); });

// A slash command in the composer is the page's own, not a prompt: "/sessions" (or "/list") opens
// the session list, whatever the keyboard; "/lab" opens the composer lab.
form.addEventListener("htmx:beforeRequest", (ev) => {
  if (ev.target !== form) return;
  const m = val().trim().match(/^\/(sessions|list|lab)$/i);
  if (!m) return;
  // "/lab" opens the composer lab (lab.html), in the installed app's own window.
  if (m[1].toLowerCase() === "lab") { ev.preventDefault(); setVal(""); location.href = "/lab.html"; return; }
  ev.preventDefault();
  setVal("");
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
  // The plain palette is a search: its field takes the keyboard at once. iOS raises the keyboard only for a
  // focus inside the tap's own handler, so this runs before any await or swap. A scoped list (the model, the
  // effort, the sessions) is picked by a tap: there the keyboard would cover it, so its field wakes on a tap.
  const quiet = coarse && start !== "";
  q.readOnly = quiet;
  warmed(start);
  palette.showModal();
  if (quiet) q.blur(); else q.focus();
  htmx.trigger(q, "palette");
}
$("open-palette").addEventListener("click", () => openPalette());
modelChip.addEventListener("click", () => openPalette("model "));
effortChip.addEventListener("click", () => openPalette("effort "));
// A tap on the meter shows its share in place, and another hides it: no toast.
meter.addEventListener("click", () => meter.classList.toggle("show"));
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
// A row that only does something (a model, a stop, a resume: it swaps nothing in) closes the palette as it is tapped,
// not a round trip later. A row that opens a page or settings waits for it, and shows that it is working.
results.addEventListener("htmx:beforeRequest", (ev) => {
  const row = ev.detail && ev.detail.elt;
  if (row && row.matches && row.matches(".item[hx-post]")) palette.close();
});
palette.addEventListener("close", () => { if (!settings.open && !coarse) box.focus(); });
for (const d of [palette, settings]) {
  d.addEventListener("click", (ev) => { if (ev.target === d) d.close(); });
}
// Settings open once their form is in.
document.body.addEventListener("htmx:afterSwap", (ev) => {
  const t = ev.detail && ev.detail.target;
  if (!t) return;
  if (t.id === "settings-body" && !settings.open) { settings.showModal(); palette.close(); }
  if (t.id === "settings-body") {
    // A picker row names one setting (?at=): show it, and put the cursor in its field.
    const at = t.querySelector(".at");
    if (at) {
      at.scrollIntoView({ block: "center" });
      const f = at.querySelector("input:not([type=hidden]), .pick.on, button");
      if (f && !coarse) f.focus();
    }
  }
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
  try { localStorage.setItem(DRAFT, text); } catch (err) { /* no storage */ }
}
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

// "/" in the composer: a line that starts with it shows the palette's rows for the words after it, over
// the composer. Arrows (or Ctrl+N/P) move, Tab goes into the row's group, Enter runs the row, Esc closes.
// A line that matches no row is sent as it is.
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
function slashClose() { slash.hidden = true; slash.replaceChildren(); }
async function slashShow() {
  const query = slashQuery();
  if (query === null || val() === slashShut || /^(sessions|list|lab)$/i.test(query.trim())) { slashClose(); return; }
  slashShut = "";
  const n = ++slashAsked;
  let base = {};
  try { base = JSON.parse(document.body.getAttribute("hx-headers") || "{}"); } catch (err) { /* none */ }
  let html = null;
  try {
    const res = await fetch("/ui/palette?q=" + encodeURIComponent(query), { headers: { ...base, "HX-Request": "true", "HX-Current-URL": location.href } });
    html = res.ok ? await res.text() : null;
  } catch (err) { /* the server is away */ }
  if (n !== slashAsked || html === null || slashQuery() === null || slash.querySelector(".htmx-request")) return;
  htmx.swap(slash, html, { swapStyle: htmx.config.defaultSwapStyle });
  // A row that makes something of any words (a new child) fits every line: here only when asked for by name,
  // so a line such as "/etc/hosts is gone" is sent as a prompt.
  if (!/^\s*(new|child)\b/i.test(query)) {
    for (const g of slash.querySelectorAll(".group")) {
      if (g.textContent.trim() !== "New") continue;
      for (let el = g.nextElementSibling; el && !el.matches(".group"); ) { const next = el.nextElementSibling; el.remove(); el = next; }
      g.remove();
    }
  }
  if (!slashRows().length) { slashClose(); return; }
  slash.hidden = false;
  slashPick(0);
}
box.addEventListener("input", slashShow);
box.addEventListener("blur", () => setTimeout(() => { if (document.activeElement !== box && !slash.matches(":hover")) slashClose(); }, 150));
box.addEventListener("keydown", (ev) => {
  if (slash.hidden || ev.isComposing) return;
  const n = slashRows().length;
  const ctrl = ev.ctrlKey && !ev.metaKey && !ev.altKey;
  let used = true;
  if (ev.key === "Escape") { slashShut = val(); slashClose(); }
  else if (n && (ev.key === "ArrowDown" || (ctrl && ev.key === "n"))) slashPick((slashPicked() + 1) % n);
  else if (n && (ev.key === "ArrowUp" || (ctrl && ev.key === "p"))) slashPick((slashPicked() - 1 + n) % n);
  else if (ev.key === "Tab" && !ev.shiftKey && n) {
    const g = groupOf(slashRows()[Math.max(0, slashPicked())]);
    if (g && !slash.querySelector(".scope")) { draft("/" + g.toLowerCase() + " "); slashShow(); }
  }
  else if (ev.key === "Enter" && !ev.shiftKey && n) slashRows()[Math.max(0, slashPicked())].click();
  else used = false;
  if (used) { ev.preventDefault(); ev.stopImmediatePropagation(); }
}, true);
// A row ran: the "/" line was a command, not a prompt.
slash.addEventListener("htmx:beforeRequest", () => { draft(""); try { localStorage.removeItem(DRAFT); } catch (err) { /* none */ } });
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
document.addEventListener("keydown", (ev) => {
  if (ev.metaKey || ev.ctrlKey || ev.altKey || ev.repeat) return;
  const t = ev.target;
  if (t instanceof Element && t.closest("input, textarea, select, [contenteditable], dialog")) return;
  if (palette.open || settings.open || !menu.hidden) return;
  const key = ev.key;
  if (key === "j" || key === "k") {
    ev.preventDefault();
    const at = turnAt(), all = turns();
    // On the last prompt's turn, j goes to the end.
    if (key === "j" && at >= all.length - 1 && scrolls() === scroller) { scroller.scrollTop = scroller.scrollHeight; stuck = true; jump.hidden = true; return; }
    goTurn(key === "j" ? at + 1 : (at < 0 ? 0 : (all[at] && all[at].getBoundingClientRect().top < scrolls().getBoundingClientRect().top - 2 ? at : at - 1)));
  } else if (key === "o") {
    ev.preventDefault();
    const boxes = turnParts(Math.max(0, turnAt())).flatMap((el) => [...(el.matches("details") ? [el] : []), ...el.querySelectorAll("details")])
      .filter((d) => d.closest(".tool, .msg.report"));
    const open = boxes.some((d) => !d.open);
    for (const d of boxes) d.open = open;
  } else if (key === "e") {
    ev.preventDefault();
    box.focus();
  }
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
