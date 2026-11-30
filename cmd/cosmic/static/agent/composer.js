"use strict";
// The composer (part of the page script, after app.js, sharing its globals): Enter and height, drafts,
// secrets, pictures, sending and what is pending, toasts, and the retry arm.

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
async function addPictures(files) {
  const list = [...files].filter((f) => f.type.startsWith("image/"));
  for (const f of list) {
    if (chips.childElementCount >= MAX_PICTURES) { say("At most " + MAX_PICTURES + " pictures to a message."); return; }
    const wait = document.createElement("span");
    wait.className = "chip busy";
    chips.append(wait);
    try {
      const res = await fetch("/ui/image", { method: "POST", body: await shrink(f), headers: { "x-agent-ui": "1", "HX-Current-URL": location.href } });
      if (!res.ok) throw new Error("the server answered " + res.status);
      // The server's chip for it (its thumbnail, the field that sends it, a remove button) takes the wait's place.
      const html = await res.text();
      wait.remove();
      htmx.swap(chips, html, { swapStyle: "beforeend" });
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
let log = $("log");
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
observe("log", () => {
  for (const p of log.querySelectorAll(".msg.sending")) {
    let n = p.nextElementSibling;
    while (n && !n.matches(".msg.user")) n = n.nextElementSibling;
    if (n) p.remove();
  }
}, { childList: true });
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
  if (slot && ev.ctrlKey && !ev.metaKey && !ev.altKey && !ev.shiftKey) { ev.preventDefault(); goSession("/slot/" + slot[1]); }
});
// The server answers with the session's address (HX-Location), or 204 where the page stays.
function goSession(path) { htmx.ajax("GET", path + "?at=" + encodeURIComponent(location.pathname), { swap: "none" }); }
function stepSession(way) { goSession("/step/" + way); }
// A function's result goes at the end of the log ("you ran /sessions"): the log follows it there.
document.body.addEventListener("htmx:afterSwap", (ev) => {
  const t = ev.detail && ev.detail.target;
  if (!t) return;
  if (t.id === "log" && ev.detail.elt && ev.detail.elt.closest && ev.detail.elt.closest("#slash")) { stuck = true; scroller.scrollTop = scroller.scrollHeight; }
  if (t.id === "past") { $("past").scrollTop = 0; stuck = true; scroller.scrollTop = scroller.scrollHeight; }
});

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
observe("scroller", arm, { childList: true });
observe("log", arm, { childList: true });

