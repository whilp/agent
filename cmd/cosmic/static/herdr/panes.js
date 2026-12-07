// One chat per herdr pane (Will: chat = terminal). The cosmic layout gives each pane of the shown tab a header that is
// this mod, taller than any pane (HEADER_PX), so it covers the pane's terminal: herdr draws one copy per pane, with
// props().pane and props().terminal, and keeps its tabs, panes, splits, sidebar and agents as they are. A header has
// a fixed height, so the copy works out its pane's real height from the tab's split tree, which herdr keeps in the
// machine's core document "herdr-app", and draws in that much. The same copy can show the pane's own terminal (the
// chat drawn by ChatTerm, as the phone shows it) in a window laid over the pane, and back (cmd-j).

import { props, panes, focused, openOverlay, closeOverlay, exec, run, settings, checking } from "herdr";

// TODO: draw in the header's own height once herdr has a header that fills its pane ("height": "fill") or a pane
// cover mod; until then the rect comes from the split tree, read on a timer.
// TODO: a window open when the mod reloads (a kit upgrade) stays until herdr-app restarts: herdr gives no way to find
// it again; close it on reload once herdr can (a keyed window reopens at its old place, so these are unkeyed).
// TODO: the shell (shell.js) and the reader place their windows in window px as if the chat filled the window: in a
// split pane they land off by the pane's left edge; offset them by rect().x.
// The header's height in the layout: more than any pane is tall.
export const HEADER_PX = 100000;
// How often the split tree is read again: herdr changes it on a split, a close or a drag of a divider.
const TREE_EVERY_MS = 1500;

// Where `pane` is in a split tree `node` laid out in rect {x, y, w, h}, `gap` px between panes: its rect, else null.
export function paneRect(node, pane, rect, gap) {
  if (!node) return null;
  if (node.type === "block") return node.id === pane ? rect : null;
  const kids = node.children ?? [];
  const weights = kids.map((k) => Number(k.size?.weight) || 1);
  const sum = weights.reduce((a, b) => a + b, 0) || 1;
  const across = node.type === "column" ? rect.h : rect.w;
  const avail = across - gap * Math.max(0, kids.length - 1);
  let at = node.type === "column" ? rect.y : rect.x;
  for (let i = 0; i < kids.length; i++) {
    const len = avail * weights[i] / sum;
    const kid = node.type === "column" ? { x: rect.x, y: at, w: rect.w, h: len } : { x: at, y: rect.y, w: len, h: rect.h };
    const got = paneRect(kids[i], pane, kid, gap);
    if (got) return got;
    at += len + gap;
  }
  return null;
}

export class PaneView {
  // `host`: above(): px of the layout above the tab block; gap(): px between panes; border(): a pane frame's border;
  // later(ms): draw again.
  constructor(host) {
    this.host = host;
    this.pane = props()?.pane ?? null;
    this.terminal = props()?.terminal ?? null;
    this.tree = null; // the tab's split tree that holds this pane
    this.asking = false;
    this.window = null; // the terminal window over the pane: {id, w, h}
    this.width = 0; // the pane's width, as herdr lays the header out
  }

  // A header copy: herdr gave it a pane.
  on() {
    return !!this.pane;
  }

  // Whether this copy's pane has the keyboard: herdr's focused pane, or its terminal window.
  focused() {
    const f = focused();
    if (this.window && f?.terminal === this.terminal && !f?.pane) return true;
    return !!panes().find((p) => p.pane === this.pane)?.focused;
  }

  // Reads the split trees again (`hc connect`, doc.get "herdr-app"), one ask at a time.
  read(cx) {
    if (this.asking || checking()) return;
    this.asking = true;
    const ask = JSON.stringify({ jsonrpc: "2.0", id: 1, method: "doc.get", params: { name: "herdr-app" } });
    cx.spawn(async (cx) => {
      try {
        const r = await exec("sh", ["-c", `printf '%s\\n' '${ask}' | hc connect`], { timeout: 5000 });
        const doc = JSON.parse(r.stdout.split("\n").find((l) => l.includes('"result"')) ?? "{}")?.result?.value;
        const tabs = (doc?.spaces ?? []).flatMap((sp) => sp.tabs ?? []);
        const has = (n) => n && (n.id === this.pane || (n.children ?? []).some(has));
        const tree = tabs.find((tab) => has(tab.root))?.root ?? null;
        if (JSON.stringify(tree) !== JSON.stringify(this.tree)) { this.tree = tree; cx.notify(); }
      } catch (e) {
        console.log(`cosmic: pane tree: ${e}`);
      } finally {
        this.asking = false;
      }
    });
  }

  start(cx) {
    if (!this.on()) return;
    this.read(cx);
    cx.timer.every(TREE_EVERY_MS, (cx) => this.read(cx));
  }

  // Where the pane's inside is in the window (script px), from the window's size and the tree; null until known.
  // The cosmic layout's tab block fills the window under the strip (layout.json).
  rect(size) {
    if (!this.tree || !size?.width || !size?.height) return null;
    const zoom = Number(settings()?.zoom) || 1;
    const above = this.host.above();
    const got = paneRect(this.tree, this.pane, { x: 0, y: above, w: size.width / zoom, h: size.height / zoom - above },
      this.host.gap());
    if (!got) return null;
    // Every pane has its frame and so its header, a lone one too (layout.json "lone": true): herdr draws a frame's
    // header only where it draws the frame.
    const b = this.host.border();
    return { x: Math.round(got.x + b), y: Math.round(got.y + b), w: Math.floor(got.w - 2 * b), h: Math.floor(got.h - 2 * b) };
  }

  // The pane's terminal over it (`r`: the pane's rect in the window), or the chat again. A header's window stands
  // where `at` says in the window, so it goes where the pane is. Unkeyed: a keyed window reopens where it was.
  toggle(r, cx) {
    if (this.window) return this.close();
    if (!this.terminal || !r?.w || !r?.h) return;
    const t = this.terminal;
    const id = `cosmic-pane-${t}`;
    this.window = { id: openOverlay({ kind: "window", width: r.w, height: r.h, at: { x: r.x, y: r.y }, frame: "none",
      layout: { id: `${id}-l`, type: "column", children: [{ id: `${id}-b`, type: "block", content: { terminal: t } }] } }), r };
    run("pane.focus", { pane: this.pane });
    cx.notify();
  }

  close() {
    if (!this.window) return;
    try { closeOverlay(this.window.id); } catch (_e) { /* gone already */ }
    this.window = null;
  }

  // The window follows the pane: opened again where the pane moved or changed size.
  place(r, cx) {
    if (!this.window || !r || JSON.stringify(this.window.r) === JSON.stringify(r)) return;
    this.close();
    this.toggle(r, cx);
  }
}
