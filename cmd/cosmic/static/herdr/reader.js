// The reader: a file or picture shown in the column, the points and notes put on it, and sending them as comments.

import { div, v_flex, h_flex, Textarea, TextView, Editor, hc, exec, RADIUS, RADIUS_BOX, LEADING, baseName, machineOf,
  POP_MARGIN, ZOOM_MOST, PIN, NOTE_W, pointLines, describe, OTHER_CHATS, chipWords, whose, utf8Bytes, nearestIndex,
  sourceIndex, READER_W, DOC_WAIT } from "./base.js";

export const Reader = {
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
  },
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
        this.mark({ x: pt.x, y: pt.y, n: pt.n }, pt.text, cx);
      })
      .child(String(pt.n));
  },
  // Opens the comment box at `at` (n: a kept comment's, to change it), with `text` in it; `at.ask` shows only a
  // "Comment" button, so words selected to copy keep the keys.
  mark(at, text, cx) {
    this.marking = at;
    this.noteBox.set_value(text);
    if (!at.ask) this.noteBox.focus();
    cx.notify();
  },
  // Whether the next prompt's comments are for the chat on screen (or there are none): comments are on one chat's
  // words and files, and go to that chat alone.
  pointsHere() {
    return this.points.length === 0 || this.pointsFor === this.target();
  },
  // `points` as the next prompt's comments, numbered from 1 in order.
  renumber(points) {
    if (this.points.length === 0 && points.length > 0) this.pointsFor = this.target();
    this.points = points.map((pt, k) => ({ ...pt, n: k + 1 }));
  },
  // The comment box, beside its pin, inside the view: what is typed, and what Enter does.
  noteAt(t, mark, zm, vw, vh) {
    // On an image the box stands by its pin; on words, where the selection ended (in the window), or, with no place
    // known (a chip clicked), at the top right.
    const text = mark.kind === "text" || mark.kind === "chat";
    const x = text ? (mark.x ?? vw - NOTE_W - 40) : zm.ox + mark.x * zm.z;
    const y = text ? (mark.y ?? 60) + (mark.x === undefined ? 0 : 12) : zm.oy + mark.y * zm.z;
    const w = Math.min(NOTE_W, vw - 16);
    const left = Math.max(8, Math.min(vw - w - 8, text ? x - 20 : x + PIN));
    const top = Math.max(8, Math.min(vh - 96, text ? y : y - PIN / 2));
    const kept = mark.n !== undefined;
    const stop = (el) => el.on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_mouse_up("left", (_e, cx) => cx.stop_propagation())
      .on_click((_e, cx) => cx.stop_propagation());
    // Words selected in the chat may be for copying: a button asks first, and the keys stay where they were.
    if (mark.ask) {
      return stop(div().id("noteask").absolute().left(Math.round(left)).top(Math.round(top)).h(24).px(8).flex().items_center()
        .rounded(RADIUS).border(1).border_color(t.accent).bg(t.surface).shadow_xl().text_size(12).cursor_pointer()
        .hover((s) => s.bg(t.hover)))
        .on_click((_e, cx) => { cx.stop_propagation(); this.mark({ ...mark, ask: false }, "", cx); })
        .child("Comment");
    }
    return stop(v_flex().id("notebox").absolute().left(Math.round(left)).top(Math.round(top)).w(w).gap(4).p(8)
      .rounded(RADIUS).border(1).border_color(t.accent).bg(t.surface).shadow_xl())
      .child(div().relative().text_size(14)
        .when(!this.noteBox.value(), (el) => el.child(div().absolute().top(0).left(0).size_full().text_color(t.muted)
          .child("What about here?")))
        .child(Textarea.new(this.noteBox)))
      .child(h_flex().gap(8).text_size(12).text_color(t.dim)
        .child(div().child(kept ? "Enter keeps · ⌘Enter sends · empty deletes" : "Enter adds to the line · ⌘Enter sends now")));
  },
  // The comment in the box, kept: changed where it was kept, else added to the next prompt's (a chip in the line);
  // with `now`, sent at once alone. An empty kept one goes.
  keepPoint(now, cx) {
    const mark = this.marking;
    const p = this.popped;
    if (!mark || (!p && mark.kind !== "chat")) return;
    const text = this.noteBox.value().replace(/\s+/g, " ").trim();
    this.marking = null;
    if (p) this.handle.focus(); else this.focusLine();
    // A kept comment (mark.n), or one added to them, is the kept ones' chat's; one sent now alone goes anywhere.
    const elsewhere = () => { this.note = OTHER_CHATS; cx.notify(); };
    if (mark.n !== undefined) {
      if (!this.pointsHere()) return elsewhere();
      const i = this.points.findIndex((pt) => pt.n === mark.n);
      if (i < 0) return cx.notify();
      const rest = this.points.filter((_pt, k) => k !== i);
      if (!text) { this.renumber(rest); return cx.notify(); }
      const one = { ...this.points[i], text };
      if (now) { this.renumber(rest); return this.sendPoints([one], cx); }
      this.points[i] = one;
      return cx.notify();
    }
    if (!text) return cx.notify();
    const point = mark.kind === "chat" ? { kind: "chat", who: mark.who, key: mark.key, from: mark.from, to: mark.to,
        words: mark.words, quote: chipWords(mark.words), text }
      : mark.kind === "text" ? this.textPoint(p, mark, text) : { file: p, x: mark.x, y: mark.y, text };
    if (!point) return cx.notify();
    if (now) return this.sendPoints([{ ...point, n: 1 }], cx);
    if (!this.pointsHere()) return elsewhere();
    this.renumber([...this.points, point]);
    cx.notify();
  },
  // A comment on the reader's words from `mark.from` to `mark.to` (UTF-16, as the selection gives them): its place
  // in bytes and its words for cosmic, which finds them again if the file changes, and its words cut, for its chip.
  // A code view's offsets are in its own words, which may have no \r of the file's \r\n: those are mapped to the file.
  textPoint(p, mark, text) {
    const source = this.doc?.path === p.path ? this.doc.data?.text : null;
    if (typeof source !== "string") return null;
    const shown = this.doc.data.kind === "markdown" ? null : this.editors.get(`doc:${p.path}`)?.state.value();
    const from = shown ? sourceIndex(source, shown, mark.from) : mark.from;
    const to = shown ? sourceIndex(source, shown, mark.to) : mark.to;
    const words = source.slice(from, to);
    const start = utf8Bytes(source.slice(0, from));
    return { kind: "text", file: p, start, stop: start + utf8Bytes(words), from, to, words,
      quote: chipWords(words), text };
  },
  // Shows `file` over the chat (an image, or a text file in the reader), or nothing: every way in or out goes here.
  // (Not `show`: that shows a mode, and a second method of one name replaces the first.)
  showFile(file, cx) {
    for (const [key, kept] of this.editors) {
      if (key.startsWith("doc:") && key !== `doc:${file?.path}`) { kept.state.release(); this.editors.delete(key); }
    }
    const was = this.popped?.path;
    this.popped = file;
    this.marking = null;
    this.marked = null;
    if (file?.kind === "image" && was !== file.path) this.zoom = null;
    if (file?.kind !== "text") this.doc = null;
    else if (this.doc?.path !== file.path || was !== file.path) {
      this.doc = { path: file.path, data: null, error: "", loading: false };
      cx.spawn(async (cx) => this.loadDoc(file.path, cx));
    }
    if (!file) this.focusLine();
    cx.notify();
  },
  // The text file at `path`, as cosmic reads it (`cosmic agent herdr doc`, where the chat runs), for the reader; kept
  // as it was where it has not changed (`--since` its mtime: cosmic then sends no text). One read at a time, for at
  // most DOC_WAIT; one that ends after the reader moved on is dropped.
  async loadDoc(path, cx) {
    const doc = this.doc;
    if (doc?.path !== path || doc.loading) return;
    doc.loading = true;
    const terminal = this.target();
    const on = terminal ? machineOf(terminal) : null;
    const since = doc.data ? ["--since", String(doc.data.mtime)] : [];
    let data = null, error = "";
    try {
      const r = await exec(this.program(on), ["agent", "herdr", "doc", ...since, path],
        on ? { on, timeout: DOC_WAIT } : { timeout: DOC_WAIT });
      if (r.code !== 0) error = (r.stderr || r.stdout || "cosmic agent herdr doc failed").trim();
      else data = JSON.parse(r.stdout);
      if (data?.error) { error = data.error; data = null; }
    } catch (e) {
      error = String(e.message ?? e);
    }
    doc.loading = false;
    if (this.doc !== doc || this.popped?.path !== path) return;
    if (data?.same || (data && doc.data && doc.data.mtime === data.mtime && doc.data.text === data.text)) return;
    if (!data && doc.data) return; // a failed read again keeps what shows
    this.doc = { path, data, error, loading: false };
    if (!data) return cx.notify();
    this.followWords(path, data.text);
    if (data.kind !== "markdown") {
      // A code view already open takes the new words in place (its scroll stays); a selection made in the old
      // words opens no box.
      const key = `doc:${path}`;
      const kept = this.editors.get(key);
      if (kept) { kept.state.set_value(data.text); kept.text = data.text; this.marked = null; }
      else this.editor(key, data.kind === "code" ? data.lang : null, data.text);
    }
    cx.notify();
  },
  // The next prompt's comments on the file at `path`, moved to where `text` (it changed) now holds their words (the
  // place nearest the old one), so their paint follows them; cosmic finds the words again too, so one whose words
  // went stays as it was.
  followWords(path, text) {
    this.points = this.points.map((pt) => {
      if (pt.kind !== "text" || pt.file.path !== path || text.slice(pt.from, pt.to) === pt.words) return pt;
      const from = nearestIndex(text, pt.words, pt.from);
      if (from < 0) return pt;
      const start = utf8Bytes(text.slice(0, from));
      return { ...pt, from, to: from + pt.words.length, start, stop: start + utf8Bytes(pt.words) };
    });
  },
  // A settled selection of words, as the comment box's mark: `kind` and `extra` say what the words are of.
  selected(sel, kind, extra = {}) {
    const range = sel?.range ? { from: Math.min(sel.range.start, sel.range.end), to: Math.max(sel.range.start, sel.range.end) } : null;
    return { kind, ...range, ...extra, x: sel?.position?.x, y: sel?.position?.y };
  },
  // The reader: a text file over the chat, in the column's measure, as cosmic says it is: Markdown drawn, code
  // highlighted, else plain. Select words to comment on them: a box opens where the selection ends (Enter keeps the
  // comment for the next prompt, cmd-Enter sends it now). The comments not yet sent are painted on Markdown; sent ones
  // live in the chat. A click beside it, or Esc, puts it away.
  reader(t) {
    const p = this.popped;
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
    if (!data) body = this.small(t, d?.error ? `cosmic could not open it: ${d.error}` : "Opening…");
    else if (data.kind === "markdown") {
      // Keyed by path alone, so a reload keeps the scroll; the selection settles on mouse up, double or triple click.
      body = pending.reduce((el, pt) => el.highlight_range(pt.from, pt.to, t.selected),
        TextView.markdown(`doc:${p.path}`, data.text).selectable(true).text_size(16).line_height(LEADING)
          .on_selection_change((sel, cx) => {
            if (!sel?.range || sel.range.start === sel.range.end) return;
            this.mark(this.selected(sel, "text"), "", cx);
          }));
    } else {
      const state = this.editors.get(`doc:${p.path}`)?.state;
      // The editor fills the reader and scrolls itself; it keeps the mouse, so the release is watched on the window,
      // and a selection a box already opened for opens none again.
      body = !state ? this.small(t, "Opening…") : div().id("doccode").size_full().text_size(14)
        .on_window_mouse_up("left", (e, cx) => {
          if (this.marking || this.popped?.path !== p.path) return;
          const r = state.selected_range();
          if (!r || r.start === r.end) return;
          const at = `${r.start}:${r.end}`;
          if (this.marked === at) return;
          this.marked = at;
          this.mark({ kind: "text", from: Math.min(r.start, r.end), to: Math.max(r.start, r.end), x: e.position.x, y: e.position.y }, "", cx);
        })
        .child(Editor.new(state));
    }
    return div().id("pop").absolute().top(0).left(0).size_full()
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_click((_e, cx) => this.showFile(null, cx))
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
      .when(!!this.marking, (el) => el.child(this.noteAt(t, this.marking, null, this.size.w, this.size.h)));
  },
  // Sends comments now, alone, to the chat on screen; what popped out goes away, so the answer shows.
  sendPoints(points, cx) {
    const terminal = this.target();
    if (!terminal) { this.note = "open a chat first"; return cx.notify(); }
    this.showFile(null, cx);
    this.toEnd();
    cx.spawn(async (cx) => {
      const r = await hc(["send", "--force", terminal, pointLines(points).replace(/\n$/, "")]);
      if (r.code !== 0) {
        this.note = (r.stderr || r.stdout || "the send failed").trim();
        this.renumber([...points, ...this.points]);
      }
      cx.notify();
    });
  },
  // One comment's chip: its number, what it is on, its words; what it is on, whole, on hover. `open` (a click) and
  // `remove` (its ×) where given.
  commentChip(t, pt, id, name, open, remove) {
    return h_flex().id(id).h(24).px(6).gap(6).items_center().rounded(RADIUS).border(1)
      .border_color(t.input).text_size(14).max_w(360).tooltip(`${describe(pt, name)}: ${pt.text}`)
      .when(!!open, (el) => el.cursor_pointer().hover((s) => s.bg(t.hover))
        .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
        .on_click((_e, cx) => open(cx)))
      .child(div().flex_none().size(16).rounded(8).bg(t.accent).flex().items_center().justify_center()
        .text_size(10).font_weight(600).text_color(t.canvas).child(String(pt.n)))
      .child(div().flex_none().text_size(12).text_color(t.dim).child(name))
      .child(div().min_w(0).truncate().child(pt.text))
      .when(!!remove, (el) => el.child(div().id(`un${id}`).flex_none().text_color(t.dim).cursor_pointer()
        .hover((s) => s.text_color(t.foreground))
        .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
        .on_click((_e, cx) => { cx.stop_propagation(); remove(cx); })
        .child("×")));
  },
  // A sent prompt's comments, as chips: a click opens the file they are on (an image with that prompt's pins).
  sentPoints(t, points, key) {
    return h_flex().flex_wrap().gap(6).children(points.map((pt, i) => {
      const asset = pt.kind === undefined ? this.asset(pt) : null;
      const open = pt.kind === "text" ? (cx) => this.showFile({ path: pt.path, name: pt.name, kind: "text" }, cx)
        : pt.kind !== "chat" && asset && pt.width > 0 && pt.height > 0 ? (cx) => this.showFile({ path: pt.path,
          name: pt.name, kind: "image", width: pt.width, height: pt.height, asset,
          pins: points.filter((o) => o.kind === undefined && o.path === pt.path) }, cx)
        : null;
      return this.commentChip(t, pt, `sent-${key}-${i}`, pt.kind === "chat" ? whose(pt.who) : pt.name, open, null);
    }));
  },
  // The comments for the next prompt, as chips in the line: a click opens the box again where it is, × takes it back.
  pointChips(t) {
    return h_flex().flex_wrap().gap(6).children(this.points.map((pt, i) => {
      const name = pt.kind === "chat" ? whose(pt.who) : pt.file.name ?? baseName(pt.file.path);
      const open = (cx) => {
        if (pt.kind !== "chat") this.showFile(pt.file, cx);
        this.mark(pt.kind ? { kind: pt.kind, n: pt.n } : { x: pt.x, y: pt.y, n: pt.n }, pt.text, cx);
      };
      const remove = (cx) => { this.renumber(this.points.filter((_p, k) => k !== i)); cx.notify(); };
      return this.commentChip(t, pt, `point-${i}`, name, open, remove);
    }));
  },
};
