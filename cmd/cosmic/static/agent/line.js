"use strict";
// The line (part of the page script, after composer.js): notes, the prompt menu, "/" rows, OK?, pictures
// anywhere on the page, the placeholder, the secret lock and the running timer.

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
for (const name of ["wheel", "touchmove"]) document.addEventListener(name, (ev) => { if (inScroller(ev) && !menu.hidden) closeMenu(); }, { passive: true });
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

// "/" in the composer calls a function: the line grows up into the server's rows (cmd/cosmic/agent/web/line.tl), the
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
// One ask for rows is out at a time; a change of the line meanwhile asks again once it is back.
let slashOut = null, slashAgain = false;
function slashFetch() {
  if (secretFor) { slashClose(); return; }
  const query = slashQuery();
  if (query === null || val() === slashShut) { slashClose(); return; }
  slashShut = "";
  if (slashOut) { slashAgain = true; return slashOut; }
  const n = ++slashAsked;
  // htmx asks, with the page's headers and address. Its rows go in unless the rows were closed since, or a row
  // posts. What this answers settles once the rows are in, or are not coming.
  const ask = secretOf(query) ? query.replace(SECRET, "$1" + PLACE) : query;
  const handler = (_elt, info) => {
    if (n !== slashAsked || !info.xhr || info.xhr.status !== 200 || slashQuery() !== query || slash.querySelector(".htmx-request")) return;
    htmx.swap(slash, info.xhr.responseText, { swapStyle: htmx.config.defaultSwapStyle });
    slash.dataset.q = query;
    if (!slashRows().length) { slashClose(); return; }
    slash.hidden = false;
    form.classList.add("picking");
    slashPick(0);
  };
  const out = htmx.ajax("GET", "/ui/line", { source: slash, target: slash, values: { text: ask }, handler })
    .catch(() => {})
    .then(() => {
      slashOut = null;
      if (slashAgain) { slashAgain = false; return slashShow(); }
    });
  slashOut = out;
  return out;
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
// (Not the ask for the rows, which #slash makes itself.)
slash.addEventListener("htmx:beforeRequest", (ev) => { if (ev.target === slash) return; slashAsked++; slash.hidden = true; form.classList.remove("picking"); unstash(); if (!val()) try { localStorage.removeItem(DRAFT); } catch (err) { /* none */ } });
slash.addEventListener("htmx:afterRequest", (ev) => { if (ev.target !== slash) setTimeout(slashClose); });
slash.addEventListener("pointerdown", (ev) => ev.preventDefault());
slash.addEventListener("pointermove", (ev) => {
  const el = ev.target.closest(".item");
  if (el && !el.disabled) slashPick(slashRows().indexOf(el));
});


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
const PLAIN = box.placeholder;
// The placeholder says where words go: to the session, or on a kept page, to /continue first.
function placeholder() {
  if (asking) return;
  const id = keptId();
  // The session by its ref ("home/6"), as its bar names it; "#" and its id where the bar has none.
  const ref = document.querySelector("#pastbar .sid.ref")?.textContent;
  box.placeholder = id ? "Words here continue " + (ref || "#" + id) + " · / for functions" : PLAIN;
}
observe("past", placeholder, { childList: true });
// A kept session's page is a whole view (#view), swapped in: its bar comes with it.
document.body.addEventListener("htmx:afterSwap", placeholder);
setTimeout(placeholder);

// The line's OK? bar is the server's (View.ask, out of band, with its Run and No): the newest proposal not yet
// answered, its id in data-proposal. Here only its keys: Enter runs it, Esc and words say no.
let asking = null;
function askShow() {
  const bar = $("ask");
  const id = bar && !bar.hidden ? bar.dataset.proposal || null : null;
  if (id === asking) return;
  asking = id;
  form.classList.toggle("ask", !!id);
  if (!id) { placeholder(); return; }
  box.placeholder = "Enter runs it · Esc says no · words say no, and why";
}
function answer(yes) { if (asking) command(yes ? "approve" : "deny", asking); }
new MutationObserver(askShow).observe(form, { childList: true, subtree: true });
askShow();
setTimeout(placeholder);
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
// The lock and the services are the page's (Line.SERVICES, in #secret's data-services: each one's name and what
// its secret is called).
const lock = $("secret");
let SERVICES = {};
try { SERVICES = JSON.parse(lock.dataset.services || "{}"); } catch (err) { /* none */ }
lock.querySelector(".cancel").addEventListener("click", () => { secretOff(); box.focus(); });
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
  lock.querySelector(".what").textContent = label + " " + what;
  lock.hidden = false;
  box.focus();
}
function secretOff() {
  secretFor = null;
  form.classList.remove("secret");
  lock.hidden = true;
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
