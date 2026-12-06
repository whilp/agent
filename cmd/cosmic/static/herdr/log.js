// Drawing the log: entries, prose, run groups and their output, code views, copy lines and folds.

import { div, v_flex, h_flex, TextView, EditorState, Editor, theme, MONO, PAD, EDITOR_INSET, RADIUS, MARK, LEADING,
  SHADE, END_ROOM, LOG_TAIL, CODE_SIZE, CODE_LINE, CODE_LINES, CODE_ADVANCE, wrapped, indentOf, ago, fullDate,
  foldMark, slashed, starMark, cstar, RULE_DOTS } from "./base.js";

export const Log = {
  // A readonly code view of `text` in `lang`, colored from the theme: made once per key and text (an EditorState
  // can't be made in render), freed when its text changes.
  editor(key, lang, text) {
    const kept = this.editors.get(key);
    if (kept && kept.text === text) return kept.state;
    kept?.state.release();
    const t = theme();
    const state = EditorState.new({
      ...(lang ? { language: lang } : {}), value: text, readonly: true, font_family: MONO, font_size: CODE_SIZE,
      line_numbers: false, folding: false, soft_wrap: true, tab_size: indentOf(text),
      syntax: { keyword: t.ansi5, string: t.ansi2, "string.escape": t.ansi6, comment: t.dim, function: t.ansi4,
        type: t.ansi6, number: t.ansi3, constant: t.ansi3, boolean: t.ansi3, variable: t.foreground, operator: t.muted,
        punctuation: t.muted },
    });
    this.editors.set(key, { text, state });
    return state;
  },
  // Makes the code views this view shows (code parts, and the code and output of each open run) and frees the rest.
  // Keys hold the entries' ids, which stay as the chat grows, so a code view outlives the entries around it.
  keepEditors(terminal, view) {
    const used = new Set();
    const keep = (key, lang, text) => { this.editor(key, lang, text); used.add(key); };
    const live = this.live(terminal, view);
    // Only the entries the log draws have code views: a long chat would keep hundreds.
    const drawn = view ? this.windowed(terminal, view).drawn : [];
    const entries = live ? [...drawn, { id: "live", parts: live.parts }] : drawn;
    for (const e of entries) {
      (e.parts ?? []).forEach((p, j) => { if (p.kind === "code") keep(`${terminal}:${e.id}:${j}`, p.lang, p.text); });
      // A lone settled run is its own line, open with no group open around it.
      const lone = e.kind === "runs" && (e.runs ?? []).length === 1 && !e.running;
      if (e.kind !== "runs" || (!lone && !this.open[`${terminal}:${e.id}`])) continue;
      (e.runs ?? []).forEach((r) => {
        const key = `${terminal}:${r.id}`;
        if (!this.open[key]) return;
        keep(`${key}:code`, r.code?.lang ?? "lua", r.code?.text ?? "");
      });
    }
    for (const [key, kept] of this.editors) {
      if (key.startsWith(`${terminal}:`) && !used.has(key)) {
        kept.state.release();
        this.editors.delete(key);
      }
    }
  },
  log(t, v, terminal, cx) {
    // [block, element]: hovering a block (a prompt, a reply) shows its own line of time and Copy, nothing else's.
    const rows = [];
    // Another chat starts again from its newest entries, and from where the person last read it (Will): the rule.
    if (this.shown.terminal !== terminal) {
      this.tail = LOG_TAIL;
      this.skip = 0;
      this.rule = this.readTo[terminal] ? { terminal, entry: this.readTo[terminal] } : null;
      this.toRule = !!this.rule;
    }
    const w = this.windowed(terminal, v);
    // The newest entry on screen is where the person has read to (only with the newest entries drawn).
    const newest = w.all[w.all.length - 1];
    // A chat opened with nothing new past the place read to has no rule: kept, it would show up after that place
    // when the chat writes again, while the person reads it.
    if (this.rule?.terminal === terminal && newest && this.rule.entry === newest.id) this.rule = null;
    if (newest && w.all.length === w.to) this.readTo[terminal] = newest.id;
    // The rule, after the entry read to, where newer entries follow it in the window.
    // The person's own prompts after it are read (they wrote them): the rule goes after those.
    let readTo = this.rule?.terminal === terminal ? this.rule.entry : null;
    for (let i = w.all.findIndex((e) => e.id === readTo) + 1; readTo && i > 0 && i < w.all.length && w.all[i].kind === "you"; i++) readTo = w.all[i].id;
    const ruleAfter = readTo && newest && readTo !== newest.id && w.drawn.some((e) => e.id === readTo) ? readTo : null;
    // Only a rule drawn is somewhere to start; else the chat starts at its end.
    // Nothing unread when it opened: no rule, also not for entries that come while the person watches.
    if (this.toRule && !ruleAfter && newest) this.rule = null;
    if (this.toRule && !ruleAfter) this.toRule = false;
    // A window not full while pages wait (a chat shown anew, its view short since its last page): read the next.
    if (w.from === 0 && w.next && w.drawn.length < this.tail && !this.paging && !this.unreadable.has(`${terminal}:${w.next.file}`)) {
      this.paging = true;
      cx.spawn(async (cx) => {
        await this.readPage(terminal, w.next);
        this.paging = false;
        this.keepEditors(terminal, this.views[terminal] ?? v);
        cx.notify();
      });
    }
    const earlier = w.from + w.unread;
    const more = (key, words, act) => div().id(key).text_size(12).text_color(t.dim).cursor_pointer()
      .hover((s) => s.text_color(t.muted)).on_click((_e, cx) => act(cx)).child(words);
    if (earlier > 0) {
      rows.push([null, more("earlier", `Show ${earlier} earlier ${earlier === 1 ? "entry" : "entries"}`,
        (cx) => this.drawEarlier(v, cx, true))]);
    } else if (w.lost) rows.push([null, this.small(t, "Earlier entries not shown")]);
    // A prompt's rows are keyed by its words (and which time they come), not its id: a prompt waiting has another id
    // once the turn takes it, and its rows stay as they are.
    const keys = this.youKeys(w.all);
    for (const e of w.drawn) {
      const key = keys.get(e) ?? e.id;
      const block = e.kind === "you" || e.kind === "said" ? `${terminal}:${key}` : null;
      // Each row keyed by its entry, so rows keep their ids as earlier entries come in above them.
      if (e.kind === "you") rows.push([block, this.stamp(t, e, block, `stamp${terminal}:${key}`), `s:${key}`, e.id]);
      rows.push([block, this.entry(t, e, terminal), `e:${key}`, e.id]);
      if (e.kind === "said") rows.push([block, this.saidEnd(t, e, block, `end${terminal}:${e.id}`), `x:${e.id}`, e.id]);
      if (e.id === ruleAfter) rows.push([null, this.readRule(t), `rule:${terminal}`, "rule"]);
    }
    const turn = null;
    const later = w.all.length - w.to;
    if (later > 0) {
      rows.push([null, more("later", `Show ${later} newer ${later === 1 ? "entry" : "entries"}`, (cx) => this.drawLater(v, cx, true))]);
    }
    // The newest words show only with the newest entries.
    if (later > 0) v = { ...v, state: v.state === "working" ? "idle" : v.state, error: null, note: null };
    // Sent, not yet in the view: the words at once, dim, their rule dashed as a prompt waiting is.
    if (later === 0) {
      // Dimmer while hc still types it, a little less once the terminal has it.
      for (const p of this.pendingFor(terminal, v)) {
        // The room a prompt's time line takes, so the prompt stays where it is when the view takes it over.
        rows.push([null, div().h(16).mb(-10), `ps:${p.at}`]);
        rows.push([null, div().opacity(p.sent === null ? 0.4 : 0.6).child(this.entry(t, { kind: "you", id: `pending${p.at}`,
          waiting: true, parts: [{ kind: "text", text: p.text }] }, terminal)), `p:${p.at}`]);
      }
    }
    // Streaming words; a code block shows once it is whole, so it is highlighted from its first frame.
    const live = this.live(terminal, v);
    if (live?.parts?.length) rows.push([turn, this.parts(t, { kind: "said", id: "live", parts: live.parts }, `${terminal}:live`)]);
    if (live?.holding) rows.push([turn, this.small(t, `Writing code… ${live.holding} ${live.holding === 1 ? "line" : "lines"}`)]);
    // Waiting on the model with nothing else moving: cosmic's word, breathing, and the seconds since it began.
    if (!live && v.doing && v.state === "working" && later === 0) rows.push([turn, this.doing(t, v.doing, terminal, cx), "doing"]);
    if (v.state === "error" && v.error) rows.push([turn, this.failed(t, v, terminal)]);
    if (v.note) rows.push([turn, this.small(t, v.note)]);
    if (v.state === "ended") rows.push([turn, this.small(t, "This chat ended.")]);
    this.follow_tail(terminal, v, live);
    // Hovering a block shows its time and Copy line; leaving its row (for a gap, the room under the end) hides them.
    // A row left clears only where it is still the row hovered: the pointer may be on the next one already.
    const children = rows.map(([n, row, key], i) => {
      const id = key ? `row${key}` : `row${i}`;
      return this.measure().id(id).child(row).on_hover((over, cx) => {
        if (over) {
          this.hoveredRow = id;
          if (this.hovered !== n) { this.hovered = n; cx.notify(); }
        } else if (this.hoveredRow === id) {
          this.hoveredRow = null;
          if (this.hovered !== null) { this.hovered = null; cx.notify(); }
        }
      });
    });
    // Room under the end (Will): following, the newest words, sent or received, sit well above the box, not at its edge.
    children.push(div().flex_none().h(END_ROOM));
    children.push(div().h(0));
    if (this.end) {
      // Again a moment later, twice: a markdown row, or the line's box under an ask, can take its height frames later.
      this.end = false;
      const mark = children.length - 1;
      this.scroll.scroll_to_item(mark);
      cx.spawn(async (cx) => {
        for (const wait of [120, 280]) { await cx.sleep(wait); this.scroll.scroll_to_item(mark); cx.notify(); }
      });
    }
    // A chat opened again starts with its rule at the top (Will), and does not follow until the end is reached.
    if (this.toRule) {
      this.toRule = false;
      const at = rows.findIndex((row) => row[3] === "rule");
      if (at >= 0) {
        this.end = false;
        this.following = false;
        // A reveal scrolls the least it can: from the end, revealing the rule brings it to the top edge.
        this.scroll.scroll_to_item(children.length - 1);
        cx.spawn(async (cx) => {
          for (const wait of [60, 200]) { await cx.sleep(wait); this.scroll.scroll_to_item(at); cx.notify(); }
        });
      }
    }
    if (this.reveal) {
      // A fold opened: the row after its entry shows, so all that opened is on screen (or as much as fits).
      const at = rows.findIndex((row) => row[3] === this.reveal);
      this.reveal = null;
      if (at >= 0) {
        this.following = false;
        cx.spawn(async (cx) => {
          for (const wait of [30, 150]) { await cx.sleep(wait); this.scroll.scroll_to_item(at + 1); cx.notify(); }
        });
      }
    }
    if (this.grown !== null) {
      // The window moved: the entry drawn at its edge shows again (above, rows came in over it; below, after it).
      const at = rows.findIndex((row) => row[3] === this.grown);
      this.grown = null;
      if (at >= 0) this.scroll.scroll_to_item(at);
    }
    return v_flex().id("log").flex_1().min_h(0).overflow_y_scrollbar().track_scroll(this.scroll)
      // Scrolling down to the end reads what the mark pointed at.
      // The person scrolling decides whether the log follows: it does again once they reach the end. The offset moves
      // after the event, so it is read a moment later.
      .on_scroll_wheel((_e, cx) => cx.spawn(async (cx) => {
        await cx.sleep(30);
        this.following = this.skip === 0 && this.atEnd();
        this.drawEarlier(v, cx);
        this.drawLater(v, cx);
        if (this.following && this.unseen) { this.unseen = false; cx.notify(); }
      }))
      .on_hover((over, cx) => { if (!over && this.hovered !== null) { this.hovered = null; cx.notify(); } })
      .items_center().px(this.side()).pt(SHADE).pb(SHADE).gap(16).children(children);
  },
  // The line where the person last stopped reading (Will): what follows is new to them.
  // Dotted and quiet (Will): a run of 2 px dots on each side of the send ring's c-star, cut where the column ends.
  readRule(t) {
    const dots = (side) => h_flex().flex_1().min_w(0).overflow_hidden().gap(4).items_center()
      .when(side === "left", (el) => el.justify_end())
      .children(Array.from({ length: RULE_DOTS }, () => div().flex_none().size(2).rounded_full().bg(t.input)));
    return h_flex().items_center().py(4)
      .child(dots("left")).child(div().px(10).child(starMark(16, t.dim))).child(dots("right"));
  },
  // Keeps the end in sight as the chat writes, unless the person scrolled up to read; a chat shown anew starts at
  // its end. The last child is an empty mark, so revealing it shows the end of a row taller than the log.
  follow_tail(terminal, v, live) {
    const was = this.shown;
    // perf.seq counts the views written; updated is whole seconds, so two views in a second would look the same.
    const seen = { terminal, seq: v.perf?.seq ?? v.updated, live: live?.seq ?? 0, ask: v.ask?.n ?? 0 };
    this.shown = seen;
    if (was.terminal === seen.terminal && was.seq === seen.seq && was.live === seen.live) return;
    // An ask grows the line's box, so the log shrinks under it: show the end, the run it asks about.
    // Following holds from a scroll to the end until the person scrolls up: a size read here can be a frame old.
    // A chat opened again at its rule ([`log`]) starts there, not at its end.
    if (was.terminal !== terminal && this.toRule) { this.following = false; return; }
    if (was.terminal !== terminal || this.following || (seen.ask && seen.ask !== was.ask)) this.toEnd();
    // The person reads above: a quiet mark says new words wait below (newBelow).
    else this.unseen = true;
  },
  // A reply's line, with Copy for it: always its height, drawn only while the reply is hovered.
  saidEnd(t, e, block, key) {
    const shown = this.hovered === block || this.copied === key;
    // Close under the reply, so its line does not stack the log's gaps into a hole.
    return h_flex().h(16).mt(-10).gap(6).text_size(12).text_color(t.dim)
      // The time last (Will): hovered, it widens to the whole date, so nothing after it moves.
      .when(shown, (el) => el.children(slashed([this.copy(t, key, () => this.copied_text(e), "Copy reply"),
        ...(e.at ? [this.time(t, e.at, key)] : [])])));
  },
  // A prompt's line, its time and Copy: always its height, drawn only while the prompt is hovered.
  stamp(t, e, block, key) {
    const shown = this.hovered === block || this.copied === key;
    const items = [];
    // The time last: hovered, it widens to the whole date, so nothing after it moves.
    if (shown) items.push(this.copy(t, key, () => this.copied_text(e)));
    if (shown && e.at) items.push(this.time(t, e.at, key));
    return h_flex().h(16).mb(-10).gap(6).text_size(12).text_color(t.dim).children(slashed(items));
  },
  // A time (`at`, seconds): how long ago; hovered, the whole date. Last on its line, as it widens.
  time(t, at, key) {
    const d = new Date(at * 1000);
    return div().id(`time${key}`).hover((s) => s.text_color(t.muted))
      .on_hover((over, cx) => {
        if (over && this.overTime !== key) { this.overTime = key; cx.notify(); }
        else if (!over && this.overTime === key) { this.overTime = null; cx.notify(); }
      })
      .child(this.overTime === key ? fullDate(d) : ago(at * 1000));
  },
  // A line break written is a line break shown (markdown would join the lines): a prompt of several lines, or a
  // reply's short lines, keep their shape. Code comes in parts of its own, so no fence is touched.
  // Words selected in a reply or a prompt (`who`) open the comment box where the selection ended; the comments on
  // them not yet sent are painted.
  prose(key, text, who = null) {
    const kept = (text ?? "").replace(/([^\n])\n(?=[^\n])/g, "$1  \n");
    const view = TextView.markdown(key, kept).selectable(true).text_size(16).line_height(LEADING);
    if (!who) return view;
    const t = theme();
    return (this.pointsHere() ? this.points : []).filter((pt) => pt.kind === "chat" && pt.key === key && pt.from !== undefined)
      .reduce((el, pt) => el.highlight_range(pt.from, pt.to, t.selected), view)
      .on_selection_change((sel, cx) => {
        const words = (sel?.text ?? "").trim();
        if (this.popped) return;
        // A selection cleared takes its "Comment" button with it.
        if (!words) { if (this.marking?.ask) { this.marking = null; cx.notify(); } return; }
        this.mark(this.selected(sel, "chat", { who, key, words, ask: true }), "", cx);
      });
  },
  small(t, text) {
    return div().text_size(12).text_color(t.dim).child(text);
  },
  // "Thinking 4s": what the turn does while nothing else moves, breathing as "Running actions" does; the seconds
  // count up, so the draw comes again each second while it shows.
  doing(t, doing, terminal, cx) {
    const seconds = Math.max(0, Math.floor((Date.now() + (this.skews[terminal] ?? 0)) / 1000) - (doing.at ?? 0));
    const since = seconds < 1 ? "" : seconds < 60 ? `${seconds}s` : `${Math.floor(seconds / 60)}m ${seconds % 60}s`;
    if (!this.ticking) {
      this.ticking = true;
      cx.spawn(async (cx) => {
        const showing = () => {
          const t = this.target();
          const v = this.views[t];
          return !this.closed && this.mode === "chat" && this.skip === 0 && v?.doing && v.state === "working" && !this.live(t, v);
        };
        do { await cx.sleep(1000); cx.notify(); } while (showing());
        this.ticking = false;
      });
    }
    return h_flex().gap(6).items_center().text_size(12).text_color(t.dim)
      .child(div().id(`doing${terminal}`).child(div().loop("opacity", { from: 0.5, to: 1, period: 1600 })
        .child(h_flex().gap(6).items_center().child(cstar(14, t.dim)).child(doing.word))))
      .when(!!since, (el) => el.child(div().child(since)));
  },
  // Entry `e` of `terminal`'s chat, keyed by its id.
  entry(t, e, terminal) {
    const key = `${terminal}:${e.id}`;
    // Words given answering an ask say which ask they answer, above them. Its rule hangs in the margin, so its words
    // start where the replies, the line and the lines under it do.
    // A prompt that steered a turn (sent during it) has an accent rule; one not yet taken, a dashed rule.
    if (e.kind === "you") return div().ml(-16).pl(14).border_l(2).border_color(e.steered ? t.accent : t.input)
      .when(!!e.waiting, (el) => el.border_dashed())
      .when(!!e.asked, (el) => el.child(div().pb(4).text_size(12).text_color(t.dim).truncate().child(`OK? ${e.asked}`)))
      .when((e.files ?? []).length > 0, (el) => el.child(this.chips(t, e.files, false, key)
        .when((e.parts ?? []).length > 0 || (e.points ?? []).length > 0, (c) => c.pb(8))))
      .when((e.points ?? []).length > 0, (el) => el.child(this.sentPoints(t, e.points, key)
        .when((e.parts ?? []).length > 0, (c) => c.pb(8))))
      .child(this.parts(t, e, key));
    // Images a reply names follow its words as chips; a picture cosmic copied is a chip of its own.
    if (e.kind === "said") return (e.files ?? []).length === 0 ? this.parts(t, e, key)
      : v_flex().gap(8).child(this.parts(t, e, key)).child(this.chips(t, e.files, false, key));
    if (e.kind === "runs") return this.runs(t, e, terminal);
    if (e.kind === "picture") return e.file ? this.chips(t, [e.file], false, key) : this.small(t, "(picture)");
    // herdr's note about a helper (it exited, its turn ended): a quiet line, without the hc command it suggests.
    if (e.kind === "note") return this.small(t, e.text ?? "");
    return div();
  },
  // What Copy writes for entry `e`: the Markdown it came as, or each run's code.
  copied_text(e) {
    if (e.kind === "runs") return (e.runs ?? []).map((r) => r.code?.text ?? "").join("\n\n");
    return (e.parts ?? []).map((p) => p.kind === "code" ? "```" + (p.lang ?? "") + "\n" + p.text + "\n```" : p.text.trim()).join("\n\n");
  },
  // An entry's parts: prose as Markdown, code in a code view.
  parts(t, e, key) {
    const who = e.id === "live" ? null : e.kind === "said" ? "reply" : e.kind === "you" ? "prompt" : null;
    return v_flex().gap(12).children((e.parts ?? []).map((p, j) => {
      if (p.kind !== "code") return this.prose(`${e.kind}${key}:${j}`, p.text, who);
      const state = this.editors.get(`${key}:${j}`)?.state;
      return state ? this.code(t, `${key}:${j}`, state, p.text) : this.prose(`${e.kind}${key}:${j}`, "```\n" + p.text + "\n```");
    }));
  },
  // A code view on the surface color, as tall as its lines (up to CODE_LINES).
  // Copy floats at its top right while the pointer is over it, so nothing moves.
  code(t, key, state, text) {
    // Long lines wrap (Will: nothing cut at the box's edge), so the box is as tall as the lines the editor shows.
    const cols = Math.max(20, Math.floor(this.codeWidth() / CODE_ADVANCE) - 1);
    const total = text.split("\n").reduce((n, line) => n + wrapped(line, cols), 0);
    const all = this.open[`${key}:all`] === true;
    const lines = all ? total : Math.min(CODE_LINES, total);
    const selecting = this.selecting === key;
    const box = div().id(`code${key}`).relative().mx(-PAD).pl(PAD - EDITOR_INSET).pr(PAD).py(8).rounded(RADIUS).bg(t.surface)
      .on_hover((over, cx) => {
        if (over && this.overCode !== key) { this.overCode = key; cx.notify(); }
        else if (!over && (this.overCode === key || this.selecting === key)) {
          if (this.overCode === key) this.overCode = null;
          if (this.selecting === key) this.selecting = null;
          cx.notify();
        }
      })
      // The editor scrolls itself on the wheel, past its last line too, which would stop the log scrolling under
      // the pointer, and draws its own scrollbars. It is made twice as tall as its lines, under a box as tall as
      // them: with room to spare it has nothing to scroll, and the log takes the wheel. A cover over the code
      // keeps the pointer's clicks for selecting; a click lifts it until the pointer leaves.
      .child(div().relative().h(lines * CODE_LINE + 4).overflow_hidden()
        .child(div().h(2 * total * CODE_LINE + 8 * CODE_LINE).child(Editor.new(state)))
        .when(!selecting, (el) => el.child(div().id(`cover${key}`).absolute().top(0).left(0).size_full().cursor_text()
          .on_mouse_down("left", (_e, cx) => { this.selecting = key; cx.notify(); }))))
      .when(this.overCode === key || this.copied === key,
        (el) => el.child(div().absolute().top(6).right(8).px(6).rounded(RADIUS).bg(t.surface).child(this.copy(t, key, () => state.value()))));
    if (total <= CODE_LINES) return box;
    // Longer code shows its first CODE_LINES; a line under it shows the rest, as a run line opens its run.
    return v_flex().gap(6).child(box)
      .child(h_flex().id(`all${key}`).text_size(12).text_color(t.dim).cursor_pointer().hover((s) => s.text_color(t.muted))
        .on_click((_e, cx) => { this.open[`${key}:all`] = !all; cx.notify(); })
        .child(all ? "Show fewer lines" : `Show all ${total} lines`));
  },
  // Copy: one look for every block; a click writes `text()` (plain text, or the Markdown it was written in) to the
  // clipboard, and it says Copied for a moment.
  copy(t, key, text, label = "Copy") {
    const copied = this.copied === key;
    return div().id(`copy${key}`).text_size(12).text_color(copied ? t.accent : t.dim).cursor_pointer()
      .hover((s) => s.text_color(t.foreground))
      .on_click((_e, cx) => {
        cx.stop_propagation();
        cx.write_to_clipboard(text());
        this.copied = key;
        cx.notify();
        cx.spawn(async (cx) => { await cx.sleep(1500); if (this.copied === key) { this.copied = null; cx.notify(); } });
      })
      // As wide as its longer word, so "Copied" moves nothing after it (the time, last on the line).
      .relative()
      .child(div().opacity(0).child(label.length >= "Copied".length ? label : "Copied"))
      .child(div().absolute().left(0).top(0).child(copied ? "Copied" : label));
  },
  // Runs side by side: one line ("Ran 3 actions"), shut; a click lists them, and each run opens the same way.
  runs(t, e, terminal) {
    const key = `${terminal}:${e.id}`;
    const open = this.open[key] === true;
    // While they run, "Running actions" breathes softly in place of a count that would change with each run; it
    // settles once, into "Ran 3 actions / 4s".
    const cells = [e.running ? div().id(`breathe${key}`).child(div().loop("opacity", { from: 0.7, to: 1, period: 3200 })
      .child(e.title ?? "")) : div().child(e.title ?? "")];
    if (e.note) cells.push(div().child(e.note));
    if (e.asked) cells.push(div().child(e.asked));
    // Images the runs made or read show under the line, open or shut: chips that pop out.
    const files = (e.runs ?? []).flatMap((r) => r.files ?? []);
    const chips = (line) => files.length > 0 ? v_flex().gap(6).child(line).child(this.chips(t, files, false, key)) : line;
    // One action settled is its own line (Will: no "Ran 1 action" to open first): what it did, how it went.
    const runs = e.runs ?? [];
    if (runs.length === 1 && !e.running) {
      const r = runs[0];
      return chips(this.run(t, { ...r, asked: r.asked ?? e.asked, note: e.note }, terminal, e.id));
    }
    const line = this.fold(t, terminal, key, open, cells, e, e.id);
    const shown = chips(line);
    if (!open) return shown;
    // The runs keep the column's edge, as every line does.
    return v_flex().gap(6).child(shown)
      .children(runs.map((r) => this.run(t, r, terminal, e.id)));
  },
  // One run: its first line, shut; open, its code and what it gave.
  run(t, r, terminal, row) {
    const key = `${terminal}:${r.id}`;
    const open = this.open[key] === true;
    // What it did, as cosmic words it (prose: Plex Sans, not mono); then, only where it did not simply run, how it
    // went (why it failed).
    const status = r.status && r.status !== "ran" ? (r.status === "failed" && r.reason ? `failed: ${r.reason}` : r.status) : "";
    const cells = [div().truncate().min_w(0).child(r.summary ?? "")];
    if (status) cells.push(div().truncate().min_w(0).child(status));
    if (r.note) cells.push(div().flex_none().child(r.note));
    if (r.asked) cells.push(div().flex_none().child(r.asked));
    const line = this.fold(t, terminal, key, open, cells, r, row);
    const code = this.editors.get(`${key}:code`)?.state;
    if (!open || !code) return line;
    return v_flex().gap(6).child(line).child(this.code(t, `${key}:code`, code, r.code?.text ?? ""))
      .when(!!r.output, (el) => el.child(this.output(t, `${key}:out`, r.output)));
  },
  // A turn that failed: cosmic's one sentence, and where it has more (an API's answer), a "Details" line that opens it.
  failed(t, v, terminal) {
    const key = `${terminal}:error`;
    const open = this.open[key] === true;
    // Quiet, as Will asked: 14 px muted words, a small dot in the warning color hung in the margin, as a toast's is.
    const said = div().relative().text_size(14).line_height(LEADING).text_color(t.muted)
      .child(div().absolute().left(-MARK + 2).top(7).size(6).rounded(3).bg(t.blocked))
      .child(v.error);
    if (!v.error_detail) return said;
    const line = h_flex().id(`fold${key}`).relative().text_size(12).text_color(t.dim).cursor_pointer()
      .hover((s) => s.text_color(t.muted))
      .on_click((_e, cx) => { this.open[key] = !open; cx.notify(); })
      .gap(6).items_center().child("Details").child(foldMark(t, open));
    return v_flex().gap(6).child(said).child(line)
      .when(open, (el) => el.child(this.output(t, `${key}:out`, v.error_detail, "raw")));
  },
  // What a run gave: plain mono that wraps, under a quiet "output" with Copy on hover (why it failed is on its line); past CODE_LINES
  // lines, a line under it shows the rest, as under code.
  output(t, key, text, label = "output") {
    const lines = text.split("\n");
    const all = this.open[`${key}:all`] === true;
    const shown = all ? lines : lines.slice(0, CODE_LINES);
    const box = v_flex().id(`out${key}`).mx(-PAD).px(PAD).py(8).gap(4).rounded(RADIUS).bg(t.surface)
      .on_hover((over, cx) => {
        if (over && this.overCode !== key) { this.overCode = key; cx.notify(); }
        else if (!over && this.overCode === key) { this.overCode = null; cx.notify(); }
      })
      .child(h_flex().h(16).text_size(12).text_color(t.dim).child(label)
        .when(this.overCode === key || this.copied === key, (el) => el.child(div().ml_auto().child(this.copy(t, key, () => text)))))
      .child(div().font_family(MONO).text_size(CODE_SIZE).line_height(`${CODE_LINE}px`).text_color(t.muted).child(shown.join("\n")));
    if (lines.length <= CODE_LINES) return box;
    return v_flex().gap(6).child(box)
      .child(h_flex().id(`all${key}`).text_size(12).text_color(t.dim).cursor_pointer().hover((s) => s.text_color(t.muted))
        .on_click((_e, cx) => { this.open[`${key}:all`] = !all; cx.notify(); })
        .child(all ? "Show fewer lines" : `Show all ${lines.length} lines`));
  },
  // A line that opens and shuts what is under it: `cells` and how long `e` took, then ▸/▾; when it began and Copy
  // show while the line is hovered, at its far end, so nothing moves. Its code views are made on the click.
  fold(t, terminal, key, open, cells, e, row) {
    const shown = this.overFold === key;
    // Hovering how long it took adds when it began, in parens after it (Will).
    const took = `took${key}`;
    const when = e.at && this.overTime === took ? ` (${fullDate(new Date(e.at * 1000))})` : "";
    const facts = e.took ? [...cells, div().id(took).flex_none()
      .on_hover((over, cx) => {
        if (over && this.overTime !== took) { this.overTime = took; cx.notify(); }
        else if (!over && this.overTime === took) { this.overTime = null; cx.notify(); }
      })
      .child(e.took + when)] : cells;
    const ends = [];
    if (open && (shown || this.copied === key)) ends.push(this.copy(t, key, () => e.kind === "runs" ? this.copied_text(e) : e.code?.text ?? ""));
    return h_flex().id(`fold${key}`).relative().gap(6).items_center().text_size(12).text_color(t.dim)
      .on_hover((over, cx) => {
        if (over && this.overFold !== key) { this.overFold = key; cx.notify(); }
        else if (!over && this.overFold === key) { this.overFold = null; cx.notify(); }
      })
      .hover((s) => s.text_color(t.muted))
      .on_click((_ev, cx) => {
        this.open[key] = !open;
        // What opens shows: the log moves the least that shows its end (the row after it).
        if (!open) this.reveal = row ?? null;
        this.keepEditors(terminal, this.views[terminal]);
        cx.notify();
      })
      // The words start at the column's edge; the mark follows them, at the right (Will).
      .children(slashed(facts))
      .child(foldMark(t, open))
      .child(h_flex().gap(6).flex_none().ml_auto().children(slashed(ends)));
  },
};
