"use strict";
// The log's cells (part of the page script, after line.js): keys between cells, find, copy, and the bars.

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
  // The whole log: its earlier pages come one after another (app.js), and each found again as it arrives.
  if (window.agentOlderAll) window.agentOlderAll();
  findFrom = cur();
  finder.hidden = false;
  form.classList.add("finding");
  findBox.value = "";
  findCount.textContent = "";
  findBox.focus();
}
function findClose() { finder.hidden = true; form.classList.remove("finding"); }
document.body.addEventListener("htmx:load", (ev) => { if (ev.detail.elt && ev.detail.elt.id === "older" && findRe) findShow(); });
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
// Which key does what is the table /keys.js sets (cmd/cosmic/agent/web/keys.tl), with the reader's own keys from /keys.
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
