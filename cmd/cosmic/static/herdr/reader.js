// The reader: a file popped out over the chat (a chip clicked). An image shows whole, to zoom, pan and pin comments
// on; a text file shows in the column's measure (cosmic reads it, `cosmic agent herdr doc`), Markdown drawn, code
// highlighted, to select words and comment on them. It keeps what it shows (the file, its words, the zoom, its code
// view) and asks the view that holds it (`host`) for the rest:
//   size(): the window's {w, h}; points(): the next prompt's comments; marking(): where the comment box is open;
//   mark(at, text, cx): opens the comment box; unmark(cx): closes it, the keys back on the reader;
//   close(cx): puts the reader away; noteAt(t, mark, zm, vw, vh): draws the comment box;
//   readDoc(path, since): a promise of {data, error}, the file as cosmic reads it where the chat runs (since: the
//   mtime it last read, so cosmic sends no text where it did not change); moved(path, text): the file's words changed,
//   so comments on them follow.

import { div, image } from "gpui-kit";
import { v_flex, h_flex, TextView, Editor } from "gpui-base";
import { RADIUS, RADIUS_BOX, LEADING, codeState, selected } from "./ui.js";

// The room a popped-out image leaves around it, px.
export const POP_MARGIN = 48;
// The popped image's zoom: at most this many times its own pixels; a wheel or pinch step's share per pixel.
const ZOOM_MOST = 8;
const ZOOM_PER_PX = 0.004;
// A press that moves more than this many px pans; less is a click (a comment).
const DRAG_PX = 4;
// A comment's pin, and its box beside it.
export const PIN = 20;
export const NOTE_W = 280;
// The UTF-8 bytes of `s`: cosmic counts a text comment's place in bytes, a selection comes in UTF-16 units.
export const utf8Bytes = (s) => { let n = 0; for (const ch of s) { const c = ch.codePointAt(0); n += c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4; } return n; };
// The reader's width, how often it looks again at the file it shows (it may change as the model edits it), and how
// long one look may take.
const READER_W = 760;
export const READER_EVERY_MS = 1500;
export const DOC_WAIT = 10000;
// The index in `source` of index `i` in `shown`, the same words that may lack the \r of each \r\n.
const sourceIndex = (source, shown, i) => {
  if (source === shown) return i;
  let s = 0;
  for (let k = 0; k < i && s < source.length; k++, s++) {
    if (source[s] === "\r" && shown[k] !== "\r") s++;
  }
  return s;
};

const chipWords = (words) => words.replace(/\s+/g, " ").trim().slice(0, 120);
const small = (t, text) => div().text_size(12).text_color(t.dim).child(text);

export class Reader {
  constructor(host) {
    this.host = host;
    this.file = null; // what shows: an image {path, width, height, asset, pins?}, or text {path, name}
    this.zoom = null; // how the image shows: {path, z, ox, oy}, z its scale, ox/oy its corner in the view
    this.drag = null; // a press on the image: {x, y, moved}
    this.doc = null; // the text file: {path, data (cosmic's doc), error, loading}
    this.marked = null; // the code view's selection a box last opened for, so a later mouse-up opens none for it
    this.code = null; // the text file's code view: {path, state}
  }

  get size() { return this.host.size(); }
  get points() { return this.host.points(); }
  get marking() { return this.host.marking(); }

  // Shows `file` (null: nothing), loading a text file's words.
  show(file, cx) {
    if (this.code && this.code.path !== file?.path) this.keepCode(null, null);
    const was = this.file?.path;
    this.file = file;
    this.marked = null;
    if (file?.kind === "image" && was !== file.path) this.zoom = null;
    if (file?.kind !== "text") this.doc = null;
    else if (this.doc?.path !== file.path || was !== file.path) {
      this.doc = { path: file.path, data: null, error: "", loading: false };
      cx.spawn(async (cx) => this.loadDoc(file.path, cx));
    }
  }

  // Looks at the text file again: a change (the model edited it) shows.
  again(cx) {
    if (this.file?.kind === "text" && !this.doc?.loading) cx.spawn(async (cx) => this.loadDoc(this.file.path, cx));
  }

  // The code view of the file at `path`, freeing the one before.
  keepCode(path, state) {
    this.code?.state.release();
    this.code = state ? { path, state } : null;
  }

  // What shows, over the whole chat.
  render(t) {
    return this.pop(t);
  }

  // The text file at `path`, as cosmic reads it (`cosmic agent herdr doc`, where the chat runs), for the reader; kept
  // as it was where it has not changed (`--since` its mtime: cosmic then sends no text). One read at a time, for at
  // most DOC_WAIT; one that ends after the reader moved on is dropped.
  // The image a chip popped out, over the whole chat on a wash of the canvas, at first whole and in its shape (never
  // past its own pixels, but a small one at up to twice). A pinch, or cmd/ctrl and the wheel, zooms about the pointer;
  // zoomed in, the wheel or a drag pans; a double click goes between whole and its own pixels. A click on the image
  // pins a comment there (the host keeps it); a click beside it, or Esc, puts it away.
  pop(t) {
    const p = this.file;
    if (p.kind === "text") return this.reader(t);
    const vw = Math.max(1, this.size.w - 2 * POP_MARGIN), vh = Math.max(1, this.size.h - 2 * POP_MARGIN - 28);
    const fit = Math.min(Math.max(p.width, p.height) < 320 ? 2 : 1, vw / p.width, vh / p.height);
    if (this.zoom?.path !== p.path) this.zoom = this.placed(p, vw, vh, fit, fit, vw / 2, vh / 2);
    const zm = this.zoom;
    const w = p.width * zm.z, h = p.height * zm.z;
    const zoomTo = (z, x, y, cx) => { this.zoom = this.placed(p, vw, vh, fit, z, x, y); cx.notify(); };
    const at = (e) => e.local_position ?? { x: vw / 2, y: vh / 2 };
    // The point of the image under (x, y) of the view, in its pixels; null off it.
    const pixel = (x, y) => {
      const px = Math.round((x - zm.ox) / zm.z), py = Math.round((y - zm.oy) / zm.z);
      return px >= 0 && py >= 0 && px < p.width && py < p.height ? { x: px, y: py } : null;
    };
    // A sent prompt's comments show as pins too, to look at; the next prompt's open again on a click.
    const pins = [...(p.pins ?? []).map((pt) => ({ ...pt, open: true, sent: true })), ...this.points.filter((pt) => pt.kind !== "chat" && pt.file.path === p.path)];
    const mark = this.marking;
    const shown = mark && mark.n === undefined ? [...pins, { n: this.points.length + 1, x: mark.x, y: mark.y, open: true }] : pins;
    const view = div().id("popview").absolute().left(POP_MARGIN).top(POP_MARGIN).w(vw).h(vh).overflow_hidden()
      .on_scroll_wheel((e, cx) => {
        const m = e.modifiers ?? {};
        if (m.platform || m.control) return zoomTo(zm.z * Math.exp(e.delta.y * ZOOM_PER_PX), at(e).x, at(e).y, cx);
        this.zoom = this.placed(p, vw, vh, fit, zm.z, null, null, zm.ox + e.delta.x, zm.oy + e.delta.y);
        cx.notify();
      })
      .on_pinch((e, cx) => zoomTo(zm.z * (1 + e.delta), at(e).x, at(e).y, cx))
      .on_mouse_down("left", (e, cx) => {
        cx.stop_propagation();
        if (e.click_count === 2) {
          this.drag = null;
          this.host.unmark(cx);
          return zoomTo(Math.abs(zm.z - fit) < 0.01 ? Math.max(1, fit * 2) : fit, at(e).x, at(e).y, cx);
        }
        this.drag = { x: e.position.x, y: e.position.y, moved: false };
      })
      .on_mouse_move((e, cx) => {
        const d = this.drag;
        if (!d || e.pressed_button !== "left") return;
        const dx = e.position.x - d.x, dy = e.position.y - d.y;
        if (!d.moved && Math.hypot(dx, dy) < DRAG_PX) return;
        d.moved = true;
        d.x = e.position.x;
        d.y = e.position.y;
        this.zoom = this.placed(p, vw, vh, fit, zm.z, null, null, zm.ox + dx, zm.oy + dy);
        cx.notify();
      })
      .on_mouse_up("left", (e, cx) => {
        const d = this.drag;
        this.drag = null;
        cx.stop_propagation();
        if (!d || d.moved) return;
        const hit = pixel(at(e).x, at(e).y);
        if (!hit && this.marking) { this.host.unmark(cx); return; }
        if (!hit) return this.host.close(cx);
        this.host.mark({ x: hit.x, y: hit.y }, "", cx);
      })
      .child(div().absolute().left(Math.round(zm.ox)).top(Math.round(zm.oy)).w(Math.round(w)).h(Math.round(h))
        .rounded(RADIUS).overflow_hidden().shadow_xl().child(image(p.asset).size_full()))
      .children(shown.map((pt) => this.pin(t, pt, zm, p)))
      .when(!!mark, (el) => el.child(this.host.noteAt(t, mark, zm, vw, vh)));
    const pct = Math.round(zm.z * 100);
    const words = [p.name ?? p.path.split("/").pop(), `${p.width}×${p.height}`, `${pct}%`];
    if (!mark) words.push(pins.length > 0 ? "click to comment again" : "click to comment");
    return div().id("pop").absolute().top(0).left(0).size_full()
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_click((_e, cx) => this.host.close(cx))
      .child(div().absolute().top(0).left(0).size_full().bg(t.canvas).opacity(0.85))
      .child(view)
      .child(div().absolute().left(POP_MARGIN).w(vw).bottom(POP_MARGIN - 20).flex().justify_center()
        .text_size(12).text_color(t.muted).child(words.join(" · ")));
  }

  // Where the popped image stands at scale `z` (between whole and ZOOM_MOST), the point (x, y) of the view kept
  // where it is; or, with x null, its corner moved to (ox, oy). Smaller than the view it is centered; larger, it
  // covers the view.
  placed(p, vw, vh, fit, z, x, y, ox, oy) {
    const before = this.zoom?.path === p.path ? this.zoom : { z: fit, ox: (vw - p.width * fit) / 2, oy: (vh - p.height * fit) / 2 };
    const scale = Math.min(Math.max(z, Math.min(fit, 1)), Math.max(ZOOM_MOST, fit));
    let left = ox ?? before.ox, top = oy ?? before.oy;
    if (x !== null && x !== undefined) {
      left = x - ((x - before.ox) / before.z) * scale;
      top = y - ((y - before.oy) / before.z) * scale;
    }
    const w = p.width * scale, h = p.height * scale;
    left = w <= vw ? (vw - w) / 2 : Math.min(0, Math.max(vw - w, left));
    top = h <= vh ? (vh - h) / 2 : Math.min(0, Math.max(vh - h, top));
    return { path: p.path, z: scale, ox: left, oy: top };
  }

  // A comment's pin on the popped image, its number in a dot; a click on a kept one opens its box again.
  pin(t, pt, zm, p) {
    const x = zm.ox + pt.x * zm.z, y = zm.oy + pt.y * zm.z;
    return div().id(`${pt.sent ? "sent" : "next"}-pin-${pt.n}`).absolute().left(Math.round(x - PIN / 2)).top(Math.round(y - PIN / 2)).size(PIN)
      .rounded(PIN / 2).bg(pt.sent ? t.muted : t.accent).border(2).border_color(t.canvas).shadow_xl()
      .flex().items_center().justify_center().text_size(12).font_weight(600).text_color(t.canvas)
      .cursor_pointer()
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_mouse_up("left", (_e, cx) => {
        cx.stop_propagation();
        this.drag = null;
        if (pt.open) return;
        this.host.mark({ x: pt.x, y: pt.y, n: pt.n }, pt.text, cx);
      })
      .child(String(pt.n));
  }

  // A comment on the reader's words from `mark.from` to `mark.to` (UTF-16, as the selection gives them): its place
  // in bytes and its words for cosmic, which finds them again if the file changes, and its words cut, for its chip.
  // A code view's offsets are in its own words, which may have no \r of the file's \r\n: those are mapped to the file.
  textPoint(p, mark, text) {
    const source = this.doc?.path === p.path ? this.doc.data?.text : null;
    if (typeof source !== "string") return null;
    const shown = this.doc.data.kind === "markdown" ? null : this.code?.state.value();
    const from = shown ? sourceIndex(source, shown, mark.from) : mark.from;
    const to = shown ? sourceIndex(source, shown, mark.to) : mark.to;
    const words = source.slice(from, to);
    const start = utf8Bytes(source.slice(0, from));
    return { kind: "text", file: p, start, stop: start + utf8Bytes(words), from, to, words,
      quote: chipWords(words), text };
  }

  // The text file at `path`, as cosmic reads it (`cosmic agent herdr doc`, where the chat runs), for the reader; kept
  // as it was where it has not changed (`--since` its mtime: cosmic then sends no text). One read at a time, for at
  // most DOC_WAIT; one that ends after the reader moved on is dropped.
  async loadDoc(path, cx) {
    const doc = this.doc;
    if (doc?.path !== path || doc.loading) return;
    doc.loading = true;
    const { data, error } = await this.host.readDoc(path, doc.data ? doc.data.mtime : null);
    doc.loading = false;
    if (this.doc !== doc || this.file?.path !== path) return;
    if (data?.same || (data && doc.data && doc.data.mtime === data.mtime && doc.data.text === data.text)) return;
    if (!data && doc.data) return; // a failed read again keeps what shows
    this.doc = { path, data, error, loading: false };
    if (!data) return cx.notify();
    this.host.moved(path, data.text);
    if (data.kind !== "markdown") {
      // A code view already open takes the new words in place (its scroll stays); a selection made in the old
      // words opens no box.
      if (this.code?.path === path) { this.code.state.set_value(data.text); this.marked = null; }
      else this.keepCode(path, codeState(data.kind === "code" ? data.lang : null, data.text));
    }
    cx.notify();
  }

  // The reader: a text file over the chat, in the column's measure, as cosmic says it is: Markdown drawn, code
  // highlighted, else plain. Select words to comment on them: a box opens where the selection ends (Enter keeps the
  // comment for the next prompt, cmd-Enter sends it now). The comments not yet sent are painted on Markdown; sent ones
  // live in the chat. A click beside it, or Esc, puts it away.
  reader(t) {
    const p = this.file;
    const d = this.doc?.path === p.path ? this.doc : null;
    const data = d?.data;
    const w = Math.min(READER_W, this.size.w - 2 * Math.min(POP_MARGIN, 16));
    const left = Math.round((this.size.w - w) / 2);
    const top = Math.min(POP_MARGIN, 24);
    const h = Math.max(120, this.size.h - 2 * top);
    const pending = this.points.filter((pt) => pt.kind === "text" && pt.file.path === p.path);
    const words = [data?.name ?? p.name ?? p.path.split("/").pop()];
    if (data?.lines !== undefined) words.push(`${data.lines} ${data.lines === 1 ? "line" : "lines"}`);
    if (!this.marking) words.push(pending.length > 0 ? "select words to comment again" : "select words to comment");
    let body;
    if (!data) body = small(t, d?.error ? `cosmic could not open it: ${d.error}` : "Opening…");
    else if (data.kind === "markdown") {
      // Keyed by path alone, so a reload keeps the scroll; the selection settles on mouse up, double or triple click.
      body = pending.reduce((el, pt) => el.highlight_range(pt.from, pt.to, t.selected),
        TextView.markdown(`doc:${p.path}`, data.text).selectable(true).text_size(16).line_height(LEADING)
          .on_selection_change((sel, cx) => {
            if (!sel?.range || sel.range.start === sel.range.end) return;
            this.host.mark(selected(sel, "text"), "", cx);
          }));
    } else {
      const state = this.code?.state;
      // The editor fills the reader and scrolls itself; it keeps the mouse, so the release is watched on the window,
      // and a selection a box already opened for opens none again.
      body = !state ? small(t, "Opening…") : div().id("doccode").size_full().text_size(14)
        .on_window_mouse_up("left", (e, cx) => {
          if (this.marking || this.file?.path !== p.path) return;
          const r = state.selected_range();
          if (!r || r.start === r.end) return;
          const at = `${r.start}:${r.end}`;
          if (this.marked === at) return;
          this.marked = at;
          this.host.mark({ kind: "text", from: Math.min(r.start, r.end), to: Math.max(r.start, r.end), x: e.position.x, y: e.position.y }, "", cx);
        })
        .child(Editor.new(state));
    }
    return div().id("pop").absolute().top(0).left(0).size_full()
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_click((_e, cx) => this.host.close(cx))
      .child(div().absolute().top(0).left(0).size_full().bg(t.canvas).opacity(0.85))
      .child(v_flex().id("reader").absolute().left(left).top(top).w(w).h(h).rounded(RADIUS_BOX).border(1)
        .border_color(t.input).bg(t.canvas).shadow_xl()
        .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
        .on_click((_e, cx) => cx.stop_propagation())
        .child(h_flex().flex_none().px(24).py(10).gap(8).border_b(1).border_color(t.input).text_size(12).text_color(t.muted)
          .child(div().truncate().child(words.join(" / "))))
        .child(data && data.kind !== "markdown"
          ? div().id("docbody").flex_1().min_h(0).px(18).py(12).child(body)
          : div().id("docbody").flex_1().min_h(0).overflow_y_scroll().px(24).py(16).child(body)))
      .when(!!this.marking, (el) => el.child(this.host.noteAt(t, this.marking, null, this.size.w, this.size.h)));
  }
}
