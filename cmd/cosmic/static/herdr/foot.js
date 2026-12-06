// Drawing the line's box and what stands around it: the foot line, notifications, hints, asks and their choices,
// chips, the send ring and the shooting stars.

import { div, image, PathBuilder, Background, v_flex, h_flex, Textarea, Input, shared, shown_window, run, meteor,
  streak, TAIL, agents, spaces, MONO, RADIUS, RADIUS_BOX, ASK_LINES, TOAST_MS, FOOT_LINE, MEASURE, RING, STROKE,
  SHADE, RING_LEAST, LINE_BOX, NARROW, asked_words, bare, slashed, clear, shade, POP_MARGIN, ZOOM_PER_PX, DRAG_PX,
  layer, GLYPHS, GLYPH_SETS } from "./base.js";

export const Foot = {
  // A shooting star each time the shown chat's context passes another tenth of its target: drawn at its start, then
  // moved to its end by a native transition, so the script draws twice for each. None while the window is hidden.
  async shoot(cx) {
    if (this.meteor || !shown_window()?.visible || this.size.w === 0) return;
    this.meteor = { ...meteor(this.size.w, this.size.h, this.column(), Date.now()), moved: false };
    cx.notify();
    await cx.sleep(50);
    this.meteor.moved = true;
    cx.notify();
    await cx.sleep(2800);
    this.meteor = null;
    cx.notify();
  },
  // Whether `terminal`'s context passed another tenth since the last view read; the first read only takes note.
  passed(terminal, view) {
    const step = Math.floor((view?.context?.share ?? 0) * 10);
    const was = this.steps[terminal];
    this.steps[terminal] = Math.max(step, was ?? 0);
    return was !== undefined && step > was;
  },
  // Whether the window is narrow (NARROW).
  narrow() {
    return this.size.w > 0 && this.size.w < NARROW;
  },
  // The room at each side of the column, px: in a narrow window, enough for the input box's 17 px hang and a gap.
  side() {
    return this.narrow() ? 30 : 24;
  },
  // How far the input box hangs out of the column on each side, so what is typed starts where the replies do and the
  // send ring ends where they do: its border and padding.
  hang() {
    return 17;
  },
  // What the send ring is: stop while a turn runs (or is starting) and nothing is typed; steer while one runs and
  // words are; + (the file picker) with nothing to send; else send.
  ringKind(v) {
    const terminal = this.target();
    const running = this.mode === "chat" && !!v && (v.state === "working" || v.state === "blocked" ||
      this.pendingFor(terminal, v).length > 0);
    const nothing = !this.typed.trim() && this.files.length === 0 && this.points.length === 0;
    if (running) return nothing ? "stop" : "steer";
    return this.plusing(v) ? "plus" : "send";
  },
  // The send ring is a + (the file picker) while there is nothing to send: no words and no files.
  plusing(v) {
    // Only a chat takes files: a list shows send, as Enter opens its row.
    return this.mode === "chat" && !v?.ask && !this.typed.trim() && this.files.length === 0 && this.points.length === 0;
  },
  // The transcript column's left and right edges, px.
  column() {
    return [(this.size.w - MEASURE) / 2 - this.side(), (this.size.w + MEASURE) / 2 + this.side()];
  },
  close() {
    this.closed = true;
    for (const kept of this.editors.values()) kept.state.release();
    this.editors.clear();
    this.line.release?.();
    this.watch?.cancel();
  },
  // The shell's box: the line's own, grown up the column, in the terminal's ground so the two are one. The terminal
  // fills it; there is no line (Will: the user types right into the terminal).
  shellBox(t) {
    const r = this.shellRect();
    return div().absolute().left(r.left).top(r.top).w(r.width).h(r.bottom - r.top)
      .rounded(RADIUS_BOX).border(1).border_color(t.input).bg(t.background);
  },
  // The shooting star: a streak whose head leads, sliding from its start to its end and fading as it goes.
  shooting(t) {
    const m = this.meteor;
    const at = m.moved ? [m.x1, m.y1] : [m.x0, m.y0];
    const box = div().id(`meteor${m.id}`).absolute().w(TAIL).h(TAIL)
      .left(at[0] - (m.dir > 0 ? TAIL : 0)).top(at[1] - TAIL).opacity(m.moved ? 0 : 0.4)
      .transition("left", { duration: 2600, easing: "ease-out" }).transition("top", { duration: 2600, easing: "ease-out" })
      .transition("opacity", { duration: 1900, delay: 700, easing: "ease-in" });
    const from = clear(t.foreground), to = t.foreground;
    const angle = m.dir > 0 ? 90 : 270;
    return box.child(window.paint_path(streak(m), Background.linear_gradient(angle, from, to)).absolute().top(0).left(0).size_full());
  },
  // "↓ new" at the log's foot while words came in below what the person reads; a click goes to the end.
  newBelow(t) {
    return h_flex().absolute().bottom(8).left(0).w_full().justify_center()
      .child(div().id("new-below").px(8).text_size(12).text_color(t.dim).cursor_pointer()
        .hover((s) => s.text_color(t.foreground))
        .on_click((_e, cx) => { this.toEnd(); cx.notify(); })
        .child("↓ new"));
  },
  // A shadow across the column at the log's top or bottom edge, darkest at the edge.
  edge(t, at) {
    const band = div().relative().w(MEASURE + 64).h(SHADE)
      .child(at === "top" ? shade(180, t.canvas, clear(t.canvas)) : shade(180, clear(t.canvas), t.canvas));
    const row = h_flex().absolute().left(0).w_full().justify_center().child(band);
    return at === "top" ? row.top(0) : row.bottom(0);
  },
  // Each prompt entry of `all` (a chat's entries, its read pages' first) -> its rows' key: its words and which time
  // they come, counted over the whole chat, so a window moving or a prompt being taken keeps every key. Kept while
  // the entries are the same.
  youKeys(all) {
    const kept = this.keyed;
    if (kept && kept.all.length === all.length && kept.all[0] === all[0] && kept.all[all.length - 1] === all[all.length - 1]) {
      return kept.keys;
    }
    const keys = new Map();
    const count = {};
    for (const e of all) {
      if (e.kind !== "you") continue;
      const words = bare((e.parts ?? []).map((part) => part.text ?? "").join(" ")).slice(0, 80);
      count[words] = (count[words] ?? 0) + 1;
      keys.set(e, `you:${words}#${count[words]}`);
    }
    this.keyed = { all, keys };
    return keys;
  },
  // A column of the measure's width; the log and the foot centre it.
  measure() {
    return v_flex().w_full().max_w(MEASURE);
  },
  // The width code's text has in a code box: the column's.
  codeWidth() {
    return this.size.w > 0 ? Math.min(MEASURE, this.size.w - 2 * this.side()) : MEASURE;
  },
  // Below the log: the rows "/" offers, the line with its send ring, then the model and where this is.
  foot(t, v, terminal, rows) {
    const name = v?.title ?? "";
    // The middle crumb: the space of the chat shown, or the space whose tabs are listed.
    const space = this.mode === "chat" ? agents().find((a) => a.address === terminal)?.space_name ?? v?.place
      : spaces().find((sp) => sp.active)?.name;
    // Each crumb opens its level: cosmic the spaces, the place the agents of this space, the chat itself.
    const crumb = (id, text, mode, color) => div().id(id).truncate().cursor_pointer()
      .text_color(this.mode === mode ? t.foreground : color).hover((s) => s.text_color(t.foreground))
      .on_click((_e, cx) => this.show(mode, cx)).child(text);
    // One line under the box (Will): where this is, then the model as people say it (no "N of M", Will); what the
    // ring does, or a note, at its right. A toast takes the whole line.
    if (this.note !== this.noteSeen) {
      this.noteSeen = this.note;
      if (this.note) this.expire(this.note);
    }
    const toast = this.toast(t, v, terminal);
    const model = v?.model_name ?? v?.model;
    const facts = toast ?? h_flex().h(FOOT_LINE).gap(14).items_center().text_size(12).text_color(t.dim)
      .child(h_flex().min_w(0).gap(6)
        .child(crumb("crumb-spaces", "cosmic", "spaces", t.dim).flex_none())
        .when(!!space, (el) => el.child(div().child("/")).child(crumb("crumb-agents", space, "agents", t.dim)))
        .when(!!v && this.mode === "chat" && !this.shell, (el) => el.child(div().child("/")).child(crumb("crumb-chat", name, "chat", t.muted).min_w(0)))
        // On the shell: the chat's crumb goes back to it, and the shell is where you are.
        .when(!!v && this.mode === "chat" && !!this.shell, (el) => el.child(div().child("/"))
          .child(div().id("crumb-chat").min_w(0).truncate().cursor_pointer().text_color(t.muted).hover((s) => s.text_color(t.foreground))
            .on_click((_e, cx) => this.shellOff(cx)).child(name))
          .child(div().child("/")).child(div().flex_none().text_color(t.foreground).child("shell"))))
      // Which agent answers (Will): cosmic or Claude Code, then its model and effort; at the right, with how the chat
      // stands and which chat it is after it (Will: right aligned).
      .when(!!v && this.mode === "chat", (el) => el.child(h_flex().ml_auto().flex_none().gap(6)
        .child(div().child(v.agent ?? ""))
        .when(!!model, (el) => el.child(div().text_color(t.muted).child(model)))
        .when(!!v?.effort, (el) => el.child(div().child(v.effort)))))
      // No word for how the chat stands (Will): the log shows it working, an ask or an error.
      // A note that something went wrong is muted words after a small blocked dot, as an error in the log is (Will:
      // never orange words); one that tells what was done is dim.
      .when(!!this.note, (el) => el.child(h_flex().gap(6).items_center().when(!v || this.mode !== "chat", (el) => el.ml_auto()).min_w(0)
        .when(this.note !== this.okNote, (el) => el.child(div().flex_none().size(6).rounded_full().bg(t.blocked)))
        .child(div().min_w(0).truncate().text_color(this.note === this.okNote ? t.dim : t.muted).child(this.note))));
    // The bar: the rows, the line and the two lines under it, with no ground; a shadow above it (edge).
    return v_flex().items_center().px(this.side()).pb(14)
      .child(this.measure().pt(4).gap(6)
        .child(this.picker(t, rows))
        // The box hangs out by its border and padding on each side, as much: what is typed starts where the replies
        // do, and the send ring ends where they and the line under the box do (Will).
        .child(v_flex().id("box").mx(-this.hang())
          // Hidden while the word stands where it is; it fades in as the word's stars drift apart. The shell's box
          // stands in its place.
          .opacity(this.boxHidden(terminal) || this.shell ? 0 : 1)
          // Gone at once when a new chat opens; back slowly as the word's stars drift apart.
          .when(this.fading(terminal), (el) => el.transition("opacity", { duration: 700, delay: 250, easing: "ease-out" }))
          .rounded(RADIUS_BOX).border(1).border_color(v?.ask || this.confirm ? t.blocked : t.input)
          .child(this.asked(t, v))
          .when(this.files.length > 0, (el) => el.child(this.chips(t, this.files, true).pl(this.hang() - 1).pr(16).pt(8)))
          .when(this.points.length > 0, (el) => el.child(this.pointChips(t).pl(this.hang() - 1).pr(16).pt(8)))
          // The ring and the choices stay at the box's foot as it grows.
          .child(h_flex().px(this.hang() - 1).py(6).gap(8).items_end()
            // A click on the line is the line's: the root's own click handler would take the keys back.
            .child(this.lineEdits.reduce((el, name) => el.on_action(`cosmic-line.${name}`, (_e, cx) => this.edit(name, cx)),
              div().relative().flex_1().text_size(16).key_context(LINE_BOX)
                .on_action("cosmic-line.complete", (_e, cx) => this.complete(cx))
                .on_action("cosmic-line.up", (_e, cx) => this.upDown("up", cx))
                .on_action("cosmic-line.down", (_e, cx) => this.upDown("down", cx))
                .on_action("cosmic-line.back", (_e, cx) => this.travel(-1, cx))
                .on_action("cosmic-line.forward", (_e, cx) => this.travel(1, cx)))
              .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
              // Under the line, so a click on it is the line's.
              .when(!this.typed, (el) => el.child(div().absolute().top(0).left(0).size_full().flex().items_center()
                // Hovering the + says what it does, in the box's own words (Will): no words under the bar.
                .text_color(t.muted).truncate().child(!this.overSend ? this.hint(v) : this.plusing(v) ? "Attach files"
                  : this.ringKind(v) === "stop" ? this.functions(v).find((f) => f.act === "stop")?.about ?? this.hint(v) : this.hint(v))))
              .child(this.secretAsked() ? Input.new(this.secret) : Textarea.new(this.line)))
            .child(this.confirm ? this.choices(t, { choices: [{ label: this.confirm.yes, call: "" }, { label: "Keep", call: null }] })
              : v?.ask ? this.choices(t, v.ask) : this.ring(t, v, this.ringKind(v)))))
        // The lines under the box come last: hidden through the intro, in once the box is in.
        .child(v_flex().id("foot").gap(2).opacity(this.boxHidden(terminal) ? 0 : 1)
          .when(this.fading(terminal), (el) => el.transition("opacity", { duration: 600, delay: 1000, easing: "ease-out" }))
          .child(facts)));
  },
  // The newest notification (the layout's toast mod hands each on: toast.js), in place of the line under the input
  // box while it lasts: as wide as the box, with a dot of its level, its title and body; a click runs its action and lets it go. Null when
  // none is showing.
  toast(t, v, terminal) {
    const n = shared("cosmic.toast");
    if (!n?.at || n.at === this.toastGone) return null;
    // News of the chat on screen is on screen already: herdr's toast for it stays away.
    const about = n.action?.args?.terminal ?? n.action?.args?.address;
    const body = String(n.body ?? "");
    if (this.mode === "chat" && v && (about === terminal || (!about && v.title && body.endsWith(` / ${v.title}`)))) return null;
    const lasts = Number(n.timeout) > 0 ? Number(n.timeout) : TOAST_MS;
    if (Date.now() - n.at >= lasts) return null;
    if (this.toastTimed !== n.at) {
      // Draw again when it ends, so the line under the box comes back.
      this.toastTimed = n.at;
      this.later?.(lasts - (Date.now() - n.at) + 20);
    }
    // As wide as the input box, hung out as the box is: its dot sits in the margin, so its title starts at the
    // same left edge as the rest; it takes no more height than the line it stands for, so nothing moves.
    const dot = { error: t.blocked, warning: t.working, success: t.done, info: t.accent }[n.level] ?? t.accent;
    return h_flex().id("toast").mx(-this.hang()).h(FOOT_LINE + 6).my(-3).pl(6).pr(10).gap(5).items_center().text_size(12)
      .cursor_pointer().min_w(0).hover((s) => s.opacity(0.8))
      .on_click(() => {
        if (n.action?.name) run(n.action.name, n.action.args ?? {});
        this.toastGone = n.at;
      })
      .child(div().flex_none().size(6).rounded(3).bg(dot))
      .text_color(t.dim)
      .children(slashed([div().flex_none().text_color(t.foreground).child(n.title),
        ...(n.body ? [div().truncate().text_color(t.muted).child(String(n.body).split("\n", 1)[0])] : [])]));
  },
  // What the empty line says Enter does: answer an ask, filter a list, or message whoever answers here.
  hint(v) {
    if (this.form) return this.form.fn.args[this.form.at]?.ask ?? "";
    if (this.mode === "agents") return "Filter agents, or / for functions";
    if (this.mode === "spaces") return "Filter spaces, or / for functions";
    if (this.confirm) return `Enter: ${this.confirm.yes.toLowerCase()} / Esc: keep it`;
    if (v?.ask) return v.ask.typing ?? "Or type what to do instead";
    // An empty window says how to begin, where you type (Will: not in the middle).
    if (!v) return "Type a prompt to start a chat, or / for functions";
    return v.agent ? `Message ${v.agent}, or / for functions` : "Type a message, or / for functions";
  },
  // What waits for the person (a permission Claude Code asks for), at the top of the line's own box: its summary
  // and its code. Its choices stand where the send ring does ([`choices`]).
  asked(t, v) {
    if (this.form) {
      // A form (Will): the function, what is answered so far, and the argument asked now, above the line.
      const f = this.form;
      return h_flex().pl(this.hang() - 1).pr(16).pt(10).pb(8).gap(8).items_center().text_size(14).border_b(1)
        .border_color(t.input)
        .child(div().flex_none().font_family(MONO).text_color(t.accent).child(f.fn.call))
        .children(f.values.slice(0, f.at).map((v, i) => div().flex_none().font_family(MONO)
          .child(!v ? "–" : f.fn.args[i]?.secret ? "•".repeat(8) : v)))
        // As a usage line writes it: <name> where the function needs it, [name] where it may go without.
        .child(div().min_w(0).truncate().font_family(MONO).text_color(t.muted)
          .child(!f.fn.args[f.at] ? "" : f.fn.args[f.at].required ? `<${f.fn.args[f.at].name}>` : `[${f.fn.args[f.at].name}]`))
        .child(div().ml_auto().flex_none().text_size(12).text_color(t.dim).child(`${f.at + 1} of ${f.fn.args.length} / Esc: cancel`));
    }
    if (this.confirm) {
      return h_flex().pl(this.hang() - 1).pr(16).pt(10).pb(8).gap(8).items_center().text_size(14).border_b(1)
        .border_color(t.input)
        .child(div().flex_none().text_color(t.blocked).child("OK?"))
        .child(div().min_w(0).truncate().child(this.confirm.title))
        .child(div().flex_none().text_color(t.dim).child(this.confirm.about));
    }
    const ask = v?.ask;
    if (!ask) return div();
    const code = (ask.code?.text ?? "").split("\n");
    const shown = code.slice(0, ASK_LINES).join("\n") + (code.length > ASK_LINES ? "\n…" : "");
    const more = ask.waiting > 1 ? `${ask.waiting - 1} more waiting` : "";
    const summary = ask.summary ?? "";
    return v_flex().pl(this.hang() - 1).pr(16).pt(10).pb(8).gap(8).border_b(1).border_color(t.input)
      .child(h_flex().gap(8).items_center().text_size(14)
        .child(div().flex_none().text_color(t.blocked).child("OK?"))
        // The tool's name only where the summary does not start with it (Read /path says Read already).
        .when(!!ask.tool && !summary.startsWith(ask.tool), (el) => el.child(div().flex_none().text_color(t.dim).child(ask.tool)))
        .child(h_flex().min_w(0).gap(6).children(asked_words(summary).map(([text, path]) =>
          div().truncate().min_w(0).when(path, (el) => el.font_family(MONO)).child(text))))
        .when(!!more, (el) => el.child(div().ml_auto().flex_none().text_size(12).text_color(t.dim).child(more))))
      // Code that only repeats the summary's path (Read /a/b) is left out.
      .when(!!shown.trim() && !summary.endsWith(shown.trim()), (el) => el.child(div().font_family(MONO).text_size(12).text_color(t.muted)
        .whitespace_normal().child(shown)));
  },
  // An ask's choices, in place of the send ring: each sends its call to the chat as typing it would; the first is
  // marked, as Enter on an empty line takes it.
  choices(t, ask) {
    return h_flex().flex_none().gap(6).children((ask.choices ?? []).map((c, i) => div().id(`choice-${i}`).px(10)
      .h(RING).flex().items_center().rounded(RADIUS).border(1).border_color(i === 0 ? t.accent : t.input).text_size(14)
      .cursor_pointer().hover((s) => s.bg(t.hover)).tooltip(c.call ? (i === 0 ? `${c.call} (Enter)` : c.call) : i === 0 ? "Enter" : "Esc")
      .on_click((_e, cx) => {
        // The line's own OK? (/close): its first choice says yes, the other puts it away.
        if (this.confirm) {
          const yes = i === 0 ? this.confirm.run : null;
          this.confirm = null;
          yes?.();
          return cx.notify();
        }
        cx.spawn(async (cx) => this.send(c.call, cx));
      })
      .child(c.label)));
  },
  // Files as chips: each its name and size; in the line (`removable`) with a × that takes it back, in the log with
  // its path on hover and, where cosmic did not take it, why. `files` are paths (the line) or the view's files.
  chips(t, files, removable, key = "line") {
    if (!files || files.length === 0) return div();
    return h_flex().flex_wrap().gap(6).children(files.map((file, i) => {
      const name = file.name ?? String(file.path).split("/").filter(Boolean).pop() ?? file.path;
      const about = [file.size, file.why].filter(Boolean).join(", ");
      // An image cosmic copied pops out over the chat on a click ([`pop`]).
      // The line's files are this machine's copies; the log's are the chat's, fetched here where it is on another.
      const asset = removable || file.kind !== "image" ? file.asset : this.asset(file);
      const opens = (file.kind === "image" && file.width > 0 && file.height > 0 && !!asset) || (file.kind === "text" && !file.why);
      const popped = this.popped?.path === file.path;
      return h_flex().id(`file-${key}-${i}`).h(24).px(8).gap(6).items_center().rounded(RADIUS).border(1)
        .border_color(file.why ? t.blocked : popped ? t.accent : t.input).text_size(14).max_w(280)
        .tooltip(about ? `${file.path} (${about})` : file.path)
        .when(opens, (el) => el.cursor_pointer().hover((s) => s.bg(t.hover))
          .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
          .on_click((_e, cx) => { this.showFile(popped ? null : { ...file, asset }, cx); }))
        .child(div().min_w(0).truncate().child(name))
        .when(!!file.size, (el) => el.child(div().flex_none().text_size(12).text_color(t.dim).child(file.size)))
        .when(removable, (el) => el.child(div().id(`unfile-${i}`).flex_none().text_color(t.dim).cursor_pointer()
          .hover((s) => s.text_color(t.foreground))
          .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
          .on_click((_e, cx) => {
            if (popped) this.popped = null;
            this.files.splice(i, 1);
            cx.notify();
          })
          .child("×")));
    }));
  },
  // The image a chip popped out, over the whole chat on a wash of the canvas, at first whole and in its shape (never
  // past its own pixels, but a small one at up to twice). A pinch, or cmd/ctrl and the wheel, zooms about the pointer;
  // zoomed in, the wheel or a drag pans; a double click goes between whole and its own pixels. A click on the image
  // pins a comment there ([`keepPoint`]); a click beside it, or Esc, puts it away.
  pop(t) {
    const p = this.popped;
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
          this.marking = null;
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
        if (!hit && this.marking) { this.marking = null; this.handle.focus(); cx.notify(); return; }
        if (!hit) return this.showFile(null, cx);
        this.mark({ x: hit.x, y: hit.y }, "", cx);
      })
      .child(div().absolute().left(Math.round(zm.ox)).top(Math.round(zm.oy)).w(Math.round(w)).h(Math.round(h))
        .rounded(RADIUS).overflow_hidden().shadow_xl().child(image(p.asset).size_full()))
      .children(shown.map((pt) => this.pin(t, pt, zm, p)))
      .when(!!mark, (el) => el.child(this.noteAt(t, mark, zm, vw, vh)));
    const pct = Math.round(zm.z * 100);
    const words = [p.name ?? p.path.split("/").pop(), `${p.width}×${p.height}`, `${pct}%`];
    if (!mark) words.push(pins.length > 0 ? "click to comment again" : "click to comment");
    return div().id("pop").absolute().top(0).left(0).size_full()
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_click((_e, cx) => this.showFile(null, cx))
      .child(div().absolute().top(0).left(0).size_full().bg(t.canvas).opacity(0.85))
      .child(view)
      .child(div().absolute().left(POP_MARGIN).w(vw).bottom(POP_MARGIN - 20).flex().justify_center()
        .text_size(12).text_color(t.muted).child(words.join(" · ")));
  },
  // The send button: its glyph (send, steer, stop or +) inside a ring that fills clockwise with the context's share of its target, and turns
  // the blocked color past it.
  ring(t, v, kind = "send") {
    const share = Math.max(0, v?.context?.share ?? 0);
    const c = RING / 2;
    const r = c - STROKE;
    const circle = PathBuilder.stroke(STROKE).move_to(c, STROKE).arc_to(r, r, 0, false, true, c, RING - STROKE)
      .arc_to(r, r, 0, false, true, c, STROKE).build();
    let fill = null;
    if (share >= 1) {
      fill = circle;
    } else if (share >= RING_LEAST) {
      // Under a twentieth the arc is a speck that reads as a stray dot, not a measure: none until then.
      const angle = 2 * Math.PI * share;
      fill = PathBuilder.stroke(STROKE).move_to(c, STROKE)
        .arc_to(r, r, 0, share > 0.5, true, c + r * Math.sin(angle), c - r * Math.cos(angle)).build();
    }
    // The glyphs, drawn (fonts lack some, and fall back to color emoji). With nothing to send ("swap"), the ring
    // offers the file picker: a plus.
    const glyphs = kind === "plus" ? [PathBuilder.stroke(1.5).move_to(c - 5, c).line_to(c + 5, c).move_to(c, c - 5).line_to(c, c + 5).build()]
      : GLYPH_SETS[GLYPHS][kind](c);
    return div().id("send").relative().size(RING).flex_none().cursor_pointer()
      // What it does and how full the context is show in the line under the box while it is hovered ([`foot`]).
      .on_hover((over, cx) => { this.overSend = over; cx.notify(); })
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_click((_e, cx) => kind === "plus" ? this.pickFiles(cx) : kind === "stop" ? this.interrupt(cx) : this.submit(cx))
      .child(layer(circle, t.input))
      .when(!!fill, (el) => el.child(layer(fill, share >= 1 ? t.blocked : t.accent)))
      .children(glyphs.map((glyph) => layer(glyph, this.overSend ? t.foreground : t.muted)));
  },
  // Whether the box and the lines under it fade (true) or snap (false) to their opacity. A transition animates only
  // when it is already there before the change, so it starts a moment after the chat opens: the box snaps hidden
  // when a new chat opens, and fades in when the word's stars drift apart.
  fading(terminal) {
    return !!this.spell && this.spell.key === this.spellKey(terminal) && Date.now() - this.spell.at > 100;
  },
  // Whether the word "cosmic" stands where the line's box is, so the box waits hidden.
  boxHidden(terminal) {
    return !!this.spell && this.spell.key === this.spellKey(terminal) && !this.spell.leaving;
  },
};
