// Cosmic: the whole chat with a cosmic agent, as one view and one line. The agent runs in a herdr-core
// terminal that nothing shows: it writes its session to <data>/agent/herdr/<terminal>.json, which this
// draws, and this sends what is typed with `hc send` (a bracketed paste the chat reads as one prompt).
// Written by `cosmic agent herdr`; a copy you edit stays yours (cosmic stops updating it).

import { View, div } from "gpui-kit";
import { v_flex, h_flex, ScrollHandle, InputState, Input, TextView } from "gpui-base";
import { agents, focused, theme, home, props, run, hc, readTextFile, watchFolder, checking } from "herdr";

const MONO = "IBM Plex Mono";
const SANS = "IBM Plex Sans";
// The measure: 600 px holds about 75 characters of 16 px Plex Sans, inside the 45 to 90 a line that reads well;
// lines that long want a line height near 1.45.
const MEASURE = 600;
const LEADING = 1.45;

// A terminal's file name, as the chat names it.
const fileOf = (terminal) => terminal.replace(/[^A-Za-z0-9_-]/g, "_") + ".json";
const base = (path) => (path ?? "").replace(/\/+$/, "").split("/").pop() || path || "";
const firstLine = (text) => (text ?? "").split("\n").find((l) => l.trim() !== "")?.trim() ?? "";
const fenced = (text) => "```\n" + text.replace(/```/g, "``​`") + "\n```";

// The line's own functions; any other "/" line goes to the chat.
const FUNCTIONS = [
  ["new", "start a chat; the rest of the line is its first prompt"],
  ["go", "show another chat: /go 2"],
  ["stop", "stop the turn (Esc does too)"],
];

export default class Cosmic extends View {
  init(_props, cx) {
    const p = props() ?? {};
    this.dir = p.dir && p.dir !== "@VIEWS@" ? p.dir : `${home()}/.local/share/cosmic/agent/herdr`;
    this.argv = Array.isArray(p.argv) && p.argv[0] !== "@PROGRAM@" ? p.argv : ["cosmic", "agent", "chat", "--new"];
    this.views = {}; // terminal -> its view, null while none is read
    this.texts = {}; // terminal -> the text last parsed, to skip parsing an unchanged file
    this.open = {}; // terminal + entry index -> a run row shown open
    this.shown = {};
    this.note = "";
    this.typed = "";
    this.scroll = ScrollHandle.new();
    this.line = InputState.new({ placeholder: "Message cosmic, or / for functions" });
    this.line.on("change", (_e, cx) => { this.typed = this.line.value(); cx.notify(); });
    this.line.on("submit", (_e, cx) => this.submit(cx));
    if (!checking()) cx.spawn(async (cx) => this.follow(cx));
  }

  close() {
    this.closed = true;
    this.watch?.cancel();
  }

  // Reads what the chats write as they write it. A watch reads only the files it names; a new watch, a
  // batch naming the folder, and a released watch read them all (watches can be reclaimed). Where there
  // is no watch (no folder yet, or no room), it looks again every two seconds.
  async follow(cx) {
    let all = true;
    while (!this.closed) {
      let watch = null;
      try {
        watch = watchFolder(this.dir);
      } catch (_e) {
        watch = null;
      }
      this.watch = watch;
      if (all) {
        await this.reload(Object.keys(this.views));
        cx.notify();
      }
      if (!watch) {
        await cx.sleep(2000);
        all = true;
        continue;
      }
      let paths = [];
      try {
        paths = await watch;
      } catch (_e) {
        paths = [];
      }
      all = paths.length === 0 || paths.includes(this.dir);
      if (!all) {
        const named = new Set(paths.map((path) => path.split("/").pop()));
        const changed = Object.keys(this.views).filter((t) => named.has(fileOf(t)));
        if (changed.length > 0) {
          await this.reload(changed);
          cx.notify();
        }
      }
    }
  }

  async reload(terminals) {
    for (const t of terminals) await this.load(t);
  }

  async load(terminal) {
    let text = null;
    try {
      text = await readTextFile(`${this.dir}/${fileOf(terminal)}`);
    } catch (_e) {
      text = null;
    }
    if (text === this.texts[terminal] && this.views[terminal] !== undefined) return;
    this.texts[terminal] = text;
    try {
      this.views[terminal] = text ? JSON.parse(text) : null;
    } catch (_e) {
      // The chat replaces the file whole, so a read is never torn; a bad file keeps the last good view.
    }
  }

  // The cosmic chats, in herdr's agent order.
  chats() {
    return agents().filter((a) => a.app === "cosmic" || this.views[a.address]);
  }

  // The chat shown: the agent herdr shows (agent.focus, agent.next), where it is cosmic's; else the first chat.
  target() {
    const chats = this.chats();
    const shown = focused()?.agent;
    return chats.find((a) => a.address === shown)?.address ?? chats[0]?.address ?? null;
  }

  title(agent) {
    const v = this.views[agent.address];
    return v?.name ?? (v?.session ? `#${v.session}` : agent.address);
  }

  async send(text, cx) {
    const terminal = this.target();
    if (!terminal) return this.start(text, cx);
    const r = await hc(["send", terminal, text]);
    this.note = r.code === 0 ? "" : (r.stderr || r.stdout || "the send failed").trim();
    cx.notify();
  }

  // A new chat in a tab of the space shown, or in a space of its own where none is open.
  start(task, cx) {
    run(focused()?.space ? "tab.new" : "space.new", task ? { argv: this.argv, task } : { argv: this.argv });
    this.note = "";
    cx.notify();
  }

  interrupt(cx) {
    const terminal = this.target();
    if (terminal) cx.spawn(async () => hc(["interrupt", terminal]));
  }

  submit(cx) {
    const text = this.line.value();
    if (!text.trim()) return;
    this.setLine("");
    const call = text.match(/^\/(\w+)\s*(.*)$/s);
    const fn = call ? call[1] : null;
    if (fn === "new") {
      this.start(call[2].trim(), cx);
    } else if (fn === "go") {
      const chats = this.chats();
      const n = Number(call[2]);
      const chosen = Number.isInteger(n) && n >= 1 ? chats[n - 1] : chats.find((a) => this.title(a).includes(call[2]));
      if (chosen) run("agent.focus", { terminal: chosen.address });
      else this.note = `no chat ${call[2]}`;
    } else if (fn === "stop") {
      this.interrupt(cx);
    } else {
      // A prompt, or a "/" line the chat knows (/exit).
      cx.spawn(async (cx) => this.send(text, cx));
    }
    cx.notify();
  }

  setLine(text) {
    this.line.set_value(text);
    this.typed = text;
  }

  render(cx) {
    const t = theme();
    const terminal = this.target();
    if (terminal && this.views[terminal] === undefined) {
      this.views[terminal] = null;
      cx.spawn(async (cx) => { await this.load(terminal); cx.notify(); });
    }
    const view = terminal ? this.views[terminal] : null;
    return v_flex().id("root").size_full().bg(t.background).font_family(SANS).text_color(t.foreground)
      .on_key_down((e, cx) => {
        if (e.key === "escape" && view?.state === "working") {
          this.interrupt(cx);
          cx.stop_propagation();
        }
      })
      .child(this.header(t, view, terminal))
      .child(view ? this.log(t, view, terminal, cx) : this.empty(t))
      .child(this.foot(t, view));
  }

  // A column of the measure's width, centred.
  column() {
    return v_flex().w_full().max_w(MEASURE);
  }

  header(t, v, terminal) {
    const chats = this.chats();
    const at = chats.findIndex((a) => a.address === terminal);
    const crumbs = h_flex().w_full().max_w(MEASURE).h(40).gap(6).items_center().text_size(14).text_color(t.muted)
      .child(div().child("cosmic"))
      .when(!!v, (el) => el
        .child(div().text_color(t.dim).child("/"))
        .child(div().truncate().child(base(v.cwd)))
        .child(div().text_color(t.dim).child("/"))
        .child(div().text_color(t.foreground).truncate().child(v.name ?? (v.session ? `#${v.session}` : "new"))))
      .child(div().flex_1())
      .when(chats.length > 1, (el) => el.child(div().text_size(12).text_color(t.dim).child(`${at + 1} of ${chats.length}`)));
    return v_flex().items_center().px(24).child(crumbs);
  }

  log(t, v, terminal, cx) {
    const rows = [];
    if (v.dropped) rows.push(this.small(t, `${v.dropped} earlier entries not shown`));
    (v.entries ?? []).forEach((e, i) => rows.push(this.entry(t, e, `${terminal}:${i}`)));
    if (v.state === "working" && v.live) rows.push(this.prose(`${terminal}:live`, v.live));
    if (v.state === "error" && v.error) rows.push(div().text_size(14).text_color(t.blocked).child(v.error));
    if (v.state === "ended") rows.push(this.small(t, "This chat ended."));
    this.follow_tail(terminal, v);
    const children = rows.map((row) => this.column().child(row));
    children.push(div().h(0));
    if (this.end) {
      // Again a moment later: a markdown row can take its height a frame after it is first drawn.
      this.end = false;
      const mark = children.length - 1;
      this.scroll.scroll_to_item(mark);
      cx.spawn(async (cx) => { await cx.sleep(120); this.scroll.scroll_to_item(mark); cx.notify(); });
    }
    return v_flex().id("log").flex_1().min_h(0).overflow_y_scrollbar().track_scroll(this.scroll)
      .items_center().px(24).pt(16).pb(16).gap(16).children(children);
  }

  // Keeps the end in sight as the chat writes, unless the person scrolled up to read; a chat shown anew starts at
  // its end. The last child is an empty mark, so revealing it shows the end of a row taller than the log.
  follow_tail(terminal, v) {
    const was = this.shown;
    const now = { terminal, updated: v.updated, live: (v.live ?? "").length };
    this.shown = now;
    if (was.terminal === now.terminal && was.updated === now.updated && was.live === now.live) return;
    const o = this.scroll.offset();
    const at_end = o.y + this.scroll.viewport_size().height >= this.scroll.content_size().height - 48;
    if (was.terminal !== terminal || at_end) this.end = true;
  }

  prose(key, text) {
    return TextView.markdown(key, text).selectable(true).text_size(16).line_height(LEADING);
  }

  small(t, text) {
    return div().text_size(12).text_color(t.dim).child(text);
  }

  entry(t, e, key) {
    if (e.kind === "you") {
      return div().px(16).py(10).rounded(8).bg(t.surface).child(this.prose(`you${key}`, e.text));
    }
    if (e.kind === "said") return this.prose(`said${key}`, e.text);
    if (e.kind === "run") return this.run(t, e, key);
    if (e.kind === "picture") return this.small(t, "(picture)");
    return div();
  }

  // A tool call: one line, shut; a click shows its code and what it gave.
  run(t, e, key) {
    const open = this.open[key] === true;
    const line = h_flex().id(`run${key}`).gap(8).items_center().text_size(12).text_color(e.error ? t.blocked : t.dim)
      .hover((s) => s.text_color(t.muted))
      .on_click((_ev, cx) => { this.open[key] = !open; cx.notify(); })
      .child(div().child(open ? "▾" : "▸"))
      .child(div().child(e.error ? "failed" : "ran"))
      .child(div().font_family(MONO).truncate().child(firstLine(e.code) || e.name));
    if (!open) return line;
    const box = (part, text) => TextView.markdown(`${part}${key}`, fenced(text)).selectable(true)
      .font_family(MONO).text_size(12).text_color(t.muted);
    return v_flex().gap(6).child(line)
      .child(v_flex().px(12).py(8).gap(8).rounded(8).bg(t.surface)
        .child(box("code", e.code || ""))
        .when(!!e.output, (el) => el.child(box("out", e.output))));
  }

  // Below the log: the rows "/" offers, the line, and one quiet line of state.
  foot(t, v) {
    const state = v ? ({ working: t.working, error: t.blocked, idle: t.idle }[v.state] ?? t.dim) : t.dim;
    return v_flex().items_center().px(24).pb(12)
      .child(this.column().gap(6)
        .child(this.picker(t))
        .child(div().px(16).py(10).rounded(12).border(1).border_color(t.input).bg(t.surface).text_size(16)
          .child(Input.new(this.line)))
        .child(h_flex().px(16).gap(12).text_size(12).text_color(t.dim)
          .child(div().text_color(this.note ? t.blocked : t.dim).truncate().child(this.note))
          .child(div().flex_1())
          .when(!!v, (el) => el.child(div().child(v.model ?? "")).child(div().text_color(state).child(v.state ?? "")))));
  }

  // The rows "/" shows above the line: the functions, and for /go the chats.
  picker(t) {
    const typed = this.typed;
    if (!typed.startsWith("/")) return div();
    const word = typed.slice(1).split(/\s/)[0];
    const rows = [];
    if (word === "go") {
      this.chats().forEach((a, i) => rows.push(this.row(t, `go${i}`, `/go ${i + 1}`, this.title(a), a.status,
        () => { this.setLine(""); run("agent.focus", { terminal: a.address }); })));
    } else {
      for (const [name, about] of FUNCTIONS) {
        if (name.startsWith(word)) {
          rows.push(this.row(t, `fn${name}`, `/${name}`, about, null, () => { this.setLine(`/${name} `); this.line.focus(); }));
        }
      }
    }
    if (rows.length === 0) return div();
    return v_flex().py(4).gap(2).children(rows);
  }

  row(t, id, call, about, status, pick) {
    return h_flex().id(id).px(12).py(4).gap(12).rounded(8).items_center().text_size(14).hover((s) => s.bg(t.hover))
      .on_click((_e, cx) => { pick(); cx.notify(); })
      .child(div().w(64).font_family(MONO).child(call))
      .child(div().text_color(t.muted).truncate().child(about ?? ""))
      .when(!!status, (el) => el.child(div().flex_1()).child(div().text_size(12).text_color(t[status] ?? t.dim).child(status)));
  }

  empty(t) {
    return v_flex().flex_1().items_center().justify_center().gap(6)
      .child(div().text_size(16).text_color(t.muted).child("No cosmic chat yet."))
      .child(this.small(t, "Type a prompt to start one, or /new."));
  }
}
