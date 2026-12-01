"use strict";
// The live answer, word by word. The server sends a reply only in whole Markdown blocks (a paragraph, a list,
// a closed code fence, a heading), rendered; app.js appends each one. Here each new block's words start hidden
// and show one after another, a light fade each. A code block, inline code and a picture show as one piece.
// The pace follows the stream: a steady rate, faster when words wait, so the reveal is never far behind.
// It is on unless <html data-reveal> is "off" (the /reveal function, kept in a cookie) or the reader asks for
// less motion. Replays and reloads come as messages, not deltas, so they show at once.
// To remove it: delete this file, its <script> in index.html, its FILES row in cmd/cosmic/agent/web/serve.tl, and the
// "Word reveal" block of app.css.
(() => {
  let live = document.getElementById("live");
  if (!live) return;
  const calm = matchMedia("(prefers-reduced-motion: reduce)");
  // The cookie /reveal sets; the page can read it, as it says nothing but the reader's choice.
  if (/(?:^|;\s*)agent_reveal=off(?:;|$)/.test(document.cookie)) document.documentElement.dataset.reveal = "off";
  const on = () => document.documentElement.dataset.reveal !== "off" && !calm.matches;
  // Words a second when none wait, and the most time the words that wait may take.
  const RATE = 70, BEHIND = 0.6;
  const WHOLE = new Set(["PRE", "CODE", "IMG", "SVG", "KBD", "HR", "BR"]);

  // The words of a block, each in a hidden span, in reading order; a whole piece is hidden as it is.
  function wrap(block, units) {
    if (WHOLE.has(block.tagName)) { block.classList.add("rq"); units.push(block); return; }
    for (const node of [...block.childNodes]) {
      if (node.nodeType === 1) { wrap(node, units); continue; }
      if (node.nodeType !== 3 || /^\s*$/.test(node.data)) continue;
      const out = document.createDocumentFragment();
      for (const part of node.data.split(/(\s+)/)) {
        if (part === "") continue;
        if (/^\s+$/.test(part)) { out.append(part); continue; }
        const w = document.createElement("span");
        w.className = "w rq";
        w.textContent = part;
        out.append(w);
        units.push(w);
      }
      node.replaceWith(out);
    }
  }

  // The words still to show, and each live block's words, for the hand-off to the message.
  let queue = [], at = 0, carry = 0, last = 0, frame = 0;
  const blocks = new Map();
  function tick(now) {
    const dt = last ? Math.min(now - last, 100) / 1000 : 0;
    last = now;
    const waiting = queue.length - at;
    carry += dt * Math.max(RATE, waiting / BEHIND);
    while (carry >= 1 && at < queue.length) { queue[at++].classList.remove("rq"); carry -= 1; }
    if (at < queue.length) { frame = requestAnimationFrame(tick); return; }
    queue = []; at = 0; carry = 0; last = 0; frame = 0;
  }
  function add(units) {
    queue.push(...units);
    if (!frame) frame = requestAnimationFrame(tick);
  }
  function flush() {
    while (at < queue.length) queue[at++].classList.remove("rq");
    if (frame) cancelAnimationFrame(frame);
    queue = []; at = 0; carry = 0; last = 0; frame = 0;
  }
  const shownOf = (units) => units.filter((u) => !u.classList.contains("rq")).length;

  let handoff = null;
  document.body.addEventListener("htmx:sseBeforeMessage", (ev) => {
    const e = ev.detail;
    if (!e || e.type !== "log" || !blocks.size) return;
    // What the reader has seen of each live block, before the message takes the live box's place.
    handoff = [...live.children].filter((n) => blocks.has(n)).map((n) => { const u = blocks.get(n); return { total: u.length, seen: shownOf(u) }; });
  });
  document.body.addEventListener("htmx:sseMessage", (ev) => {
    const e = ev.detail;
    if (!e) return;
    if (e.type === "delta") {
      if (!on()) return;
      for (const block of live.children) {
        if (blocks.has(block) || block.classList.contains("typing")) continue;
        const units = [];
        wrap(block, units);
        blocks.set(block, units);
        add(units);
      }
      return;
    }
    if (e.type !== "log" || live.childElementCount) return;
    const seen = handoff;
    handoff = null;
    if (!blocks.size) return;
    blocks.clear();
    flush();
    if (!seen || !on()) return;
    // The message's blocks are the live ones, rendered again, and the last, which had not ended: the words the
    // reader saw stay shown, and the rest go on from there.
    const msg = document.querySelector("#log > .msg.assistant.md:last-child");
    if (!msg) return;
    [...msg.children].forEach((block, i) => {
      const had = seen[i];
      if (had && had.seen >= had.total) return;
      block.classList.remove("late");
      const units = [];
      wrap(block, units);
      const keep = had ? had.seen : 0;
      units.slice(0, keep).forEach((u) => u.classList.remove("rq"));
      add(units.slice(keep));
    });
  });
  // Another session's view swapped in (app.js): its live box, and nothing of the old one's words left to show.
  document.body.addEventListener("htmx:load", (ev) => {
    if (!ev.detail || !ev.detail.elt || ev.detail.elt.id !== "view") return;
    live = document.getElementById("live") || live;
    blocks.clear();
    handoff = null;
    flush();
  });
  // Turned off, or less motion asked for, while words wait: they show at once.
  document.body.addEventListener("reveal", (ev) => {
    const mode = ev.detail && ev.detail.mode;
    if (mode) document.documentElement.dataset.reveal = mode;
    if (!on()) flush();
  });
  calm.addEventListener("change", () => { if (!on()) flush(); });
})();
