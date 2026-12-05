// Cosmic: the whole chat with a cosmic agent, as one view and one line. The agent runs in a herdr-core
// terminal that nothing shows: it writes its session to <data>/agent/herdr/<terminal>.json, which this
// draws, and this sends what is typed with `hc send` (a bracketed paste the chat reads as one prompt).
// Written by `cosmic agent herdr`; a copy you edit stays yours (cosmic stops updating it).

import { View, div } from "gpui-kit";
import { v_flex, h_flex, ScrollHandle, InputState, Input, TextView } from "gpui-base";
import { agents, focused, theme, home, props, run, hc, readTextFile, watchFolder, checking } from "herdr";

const MONO = "IBM Plex Mono";
const SANS = "IBM Plex Sans";

// A terminal's file name, as the chat names it.
const fileOf = (terminal) => terminal.replace(/[^A-Za-z0-9_-]/g, "_") + ".json";
const base = (path) => (path ?? "").replace(/\/+$/, "").split("/").pop() || path || "";
const firstLine = (text) => (text ?? "").split("\n").find((l) => l.trim() !== "")?.trim() ?? "";

// The line's functions: what each does, for the rows "/" shows.
const FUNCTIONS = [
  ["new", "start a chat (the rest of the line is its first prompt)"],
  ["go", "show another chat: /go 2"],
  ["stop", "stop the turn (Esc does too)"],
  ["exit", "end this chat"],
];

export default class Cosmic extends View {
  init(_props, cx) {
    const p = props() ?? {};
    this.dir = p.dir && p.dir !== "@VIEWS@" ? p.dir : `${home()}/.local/share/cosmic/agent/herdr`;
    this.argv = Array.isArray(p.argv) && p.argv[0] !== "@PROGRAM@" ? p.argv : ["cosmic", "agent", "chat", "--new"];
    this.views = {};
    this.open = {};
    this.count = 0;
    this.note = "";
    this.typed = "";
    this.scroll = ScrollHandle.new();
    this.line = InputState.new({ placeholder: "Message cosmic, or / for functions" });
    this.line.on("change", (_e, cx) => { this.typed = this.line.value(); cx.notify(); });
    this.line.on("submit", (_e, cx) => this.submit(cx));
    if (checking()) return;
    cx.spawn(async (cx) => {
      for (;;) {
        let watch;
        try {
          watch = watchFolder(this.dir);
          this.watch = watch;
          await watch;
        } catch (_e) {
          break;
        }
        await this.reload();
        cx.notify();
      }
      // No watch (the folder is not there yet, or too many watches): read it every two seconds.
      cx.timer.every(2000, (cx) => cx.spawn(async (cx) => { await this.reload(); cx.notify(); }));
    });
  }

  close() {
    this.watch?.cancel();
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

  async load(terminal) {
    let text = null;
    try {
      text = await readTextFile(`${this.dir}/${fileOf(terminal)}`);
    } catch (_e) {
      text = null;
    }
    try {
      this.views[terminal] = text ? JSON.parse(text) : null;
    } catch (_e) {
      // A file read while it was written whole is never torn; a bad one keeps the last good view.
    }
  }

  async reload() {
    for (const t of Object.keys(this.views)) await this.load(t);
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
    const args = task ? { argv: this.argv, task } : { argv: this.argv };
    run(focused()?.space ? "tab.new" : "space.new", args);
    this.note = "";
    cx.notify();
  }

  submit(cx) {
    const text = this.line.value();
    if (!text.trim()) return;
    this.line.set_value("");
    this.typed = "";
    const call = text.match(/^\/(\w+)\s*(.*)$/s);
    const terminal = this.target();
    if (!call) {
      cx.spawn(async (cx) => this.send(text, cx));
    } else if (call[1] === "new") {
      this.start(call[2].trim(), cx);
    } else if (call[1] === "go") {
      const chats = this.chats();
      const n = Number(call[2]);
      const chosen = Number.isInteger(n) && n >= 1 ? chats[n - 1] : chats.find((a) => (this.title(a) ?? "").includes(call[2]));
      if (chosen) run("agent.focus", { terminal: chosen.address });
      else this.note = `no chat ${call[2]}`;
    } else if (call[1] === "stop" && terminal) {
      cx.spawn(async () => hc(["interrupt", terminal]));
    } else if (call[1] === "exit" && terminal) {
      cx.spawn(async (cx) => this.send("/exit", cx));
    } else {
      // Not the line's own: the chat's (it ignores what it does not know as a prompt).
      cx.spawn(async (cx) => this.send(text, cx));
    }
    cx.notify();
  }

  title(agent) {
    const v = this.views[agent.address];
    return v?.name ?? (v?.session ? `#${v.session}` : agent.address);
  }

  render(cx) {
    const t = theme();
    const terminal = this.target();
    if (terminal && this.views[terminal] === undefined) {
      this.views[terminal] = null;
      cx.spawn(async (cx) => { await this.load(terminal); cx.notify(); });
    }
    const view = terminal ? this.views[terminal] : null;
    return v_flex().id("root").size_full().bg(t.background).font_family(SANS)
      .on_key_down((e, cx) => {
        if (e.key === "escape" && view?.state === "working" && terminal) {
          cx.spawn(async () => hc(["interrupt", terminal]));
          cx.stop_propagation();
        }
      })
      .child(this.header(t, view, terminal))
      .child(view ? this.log(t, view) : this.empty(t))
      .child(this.picker(t))
      .child(this.bar(t, view));
  }

  header(t, v, terminal) {
    const chats = this.chats();
    const at = chats.findIndex((a) => a.address === terminal);
    const name = v ? (v.name ?? (v.session ? `#${v.session}` : "new")) : "";
    return h_flex().h(32).px(20).gap(6).items_center().border_b(1).border_color(t.border).text_size(14)
      .child(div().text_color(t.muted).child("cosmic"))
      .when(!!v, (el) => el
        .child(div().text_color(t.dim).child("/"))
        .child(div().text_color(t.muted).truncate().child(base(v.cwd)))
        .child(div().text_color(t.dim).child("/"))
        .child(div().text_color(t.foreground).font_semibold().truncate().child(name)))
      .child(div().flex_1())
      .when(chats.length > 1, (el) => el.child(div().text_size(12).text_color(t.dim).child(`${at + 1} of ${chats.length}`)));
  }

  log(t, v) {
    const rows = [];
    if (v.dropped) rows.push(div().text_size(12).text_color(t.dim).child(`${v.dropped} earlier entries not shown`));
    (v.entries ?? []).forEach((e, i) => rows.push(this.entry(t, e, i)));
    if (v.state === "working" && v.live) {
      rows.push(TextView.markdown("live", v.live).selectable(true).text_size(16).text_color(t.foreground));
    }
    if (v.state === "error" && v.error) rows.push(div().text_size(14).text_color(t.blocked).child(v.error));
    if (v.state === "ended") rows.push(div().text_size(12).text_color(t.dim).child("This chat ended."));
    if (rows.length !== this.count) {
      this.count = rows.length;
      if (rows.length > 0) this.scroll.scroll_to_item(rows.length - 1);
    }
    return v_flex().id("log").flex_1().min_h(0).overflow_y_scrollbar().track_scroll(this.scroll)
      .px(20).py(16).gap(20).children(rows);
  }

  entry(t, e, i) {
    if (e.kind === "you") {
      return div().id(`e${i}`).px(12).py(8).rounded(6).bg(t.surface).text_size(16).text_color(t.foreground)
        .child(TextView.markdown(`you${i}`, e.text).selectable(true));
    }
    if (e.kind === "said") {
      return div().id(`e${i}`).text_size(16).text_color(t.foreground)
        .child(TextView.markdown(`said${i}`, e.text).selectable(true));
    }
    if (e.kind === "picture") return div().id(`e${i}`).text_size(12).text_color(t.dim).child("(picture)");
    if (e.kind === "run") return this.run(t, e, i);
    return div().id(`e${i}`);
  }

  // A tool call: one line, shut; a click shows its code and what it gave.
  run(t, e, i) {
    const open = this.open[i] === true;
    const line = h_flex().id(`run${i}`).gap(8).items_center().text_size(12).text_color(e.error ? t.blocked : t.dim)
      .hover((s) => s.text_color(t.muted))
      .on_click((_ev, cx) => { this.open[i] = !open; cx.notify(); })
      .child(div().child(open ? "▾" : "▸"))
      .child(div().child(e.error ? "failed" : "ran"))
      .child(div().font_family(MONO).truncate().child(firstLine(e.code) || e.name));
    if (!open) return line;
    const box = (key, text) => div().font_family(MONO).text_size(12).text_color(t.muted)
      .child(TextView.markdown(`${key}${i}`, "```\n" + text.replace(/```/g, "``​`") + "\n```").selectable(true));
    return v_flex().id(`e${i}`).gap(6).child(line)
      .child(v_flex().px(12).py(8).gap(8).rounded(6).bg(t.surface)
        .child(box("code", e.code || ""))
        .when(!!e.output, (el) => el.child(box("out", e.output))));
  }

  // The rows "/" shows above the line: the functions, and for /go the chats.
  picker(t) {
    const typed = this.typed;
    if (!typed.startsWith("/")) return div();
    const word = typed.slice(1).split(/\s/)[0];
    const rows = [];
    if (word === "go" && typed.includes(" ") || typed === "/go") {
      this.chats().forEach((a, i) => rows.push(this.row(t, `go${i}`, `/go ${i + 1}`, this.title(a), a.status,
        () => { this.line.set_value(""); this.typed = ""; run("agent.focus", { terminal: a.address }); })));
    } else {
      for (const [name, about] of FUNCTIONS) {
        if (!name.startsWith(word)) continue;
        rows.push(this.row(t, `fn${name}`, `/${name}`, about, null, () => { this.line.set_value(`/${name} `); this.typed = `/${name} `; this.line.focus(); }));
      }
    }
    if (rows.length === 0) return div();
    return v_flex().px(12).py(6).gap(2).border_t(1).border_color(t.border).children(rows);
  }

  row(t, id, call, about, status, pick) {
    return h_flex().id(id).px(8).py(4).gap(12).rounded(6).items_center().text_size(14).hover((s) => s.bg(t.hover))
      .on_click((_e, cx) => { pick(); cx.notify(); })
      .child(div().font_family(MONO).text_color(t.foreground).child(call))
      .child(div().text_color(t.muted).truncate().child(about ?? ""))
      .when(!!status, (el) => el.child(div().flex_1()).child(div().text_size(12).text_color(t[status] ?? t.dim).child(status)));
  }

  bar(t, v) {
    const state = v ? ({ working: t.working, error: t.blocked, idle: t.idle, ended: t.dim }[v.state] ?? t.dim) : t.dim;
    return v_flex().px(12).pb(10).pt(8).gap(6)
      .child(div().px(12).py(8).rounded(12).border(1).border_color(t.input).bg(t.surface).text_size(16)
        .child(Input.new(this.line)))
      .child(h_flex().px(12).gap(10).text_size(12)
        .child(div().text_color(this.note ? t.blocked : t.dim).truncate().child(this.note))
        .child(div().flex_1())
        .when(!!v, (el) => el
          .child(div().text_color(t.dim).child(v.model ?? ""))
          .child(div().text_color(state).child(v.state ?? ""))));
  }

  empty(t) {
    return v_flex().flex_1().items_center().justify_center().gap(6)
      .child(div().text_size(14).text_color(t.muted).child("No cosmic chat yet."))
      .child(div().text_size(12).text_color(t.dim).child("Type a prompt to start one, or /new."));
  }
}
