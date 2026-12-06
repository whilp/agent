// Cosmic: the whole chat with a cosmic agent (or Claude Code in bridge mode), as one view and one line. The agent
// runs in a herdr-core terminal that nothing shows: it writes its session as a view in the folder the layout names
// (props.dir), which this draws, and this sends what is typed with `hc send` (a bracketed paste the chat reads as one
// prompt). All this knows of cosmic is doc/guides/herdr-contract.md.
//
// Layers: cosmic decides what a chat says and offers (entries as Markdown, run summaries, the context's share,
// the place, the line's functions: Herdr.view in cosmic). This draws it and does what only
// herdr can: watch the folder, send keys, start and show chats. Colors are theme() names only, so any herdr
// theme restyles it; the layout picks one.
//
// Perf: each view says when cosmic wrote it and what the one before cost (perf). This keeps what reading,
// parsing and drawing cost here, and the lag from cosmic's write to its draw, in the layout's perf folder (props.perf),
// as <terminal>.ui.json, beside cosmic's own lines (<terminal>.jsonl, one a turn).
//
// Written by `cosmic agent herdr`; a copy you edit stays yours (cosmic stops updating it).

import { View, div, v_flex, ScrollHandle, TextareaState, InputState, shared, theme, props, run, readTextFile,
  checking, nextCommand, settings, terminals, closeOverlay, terminalRows, setShared, sky, seedOf, TWINKLE, agents,
  spaces, TOAST_MS, SANS, LINE_ROWS, LIST_SKY, SKY_IN, LOG_TAIL, PERF_EVERY_MS, LINE_CONTEXT, AGE_EVERY_MS,
  SKY_FLOOR, WORD_DRIFT, SHELL_TARGET, SHELL_EVERY_MS, SHELL_WINDOW, machineOf, READER_EVERY_MS, layer, now, tally,
  count, framed, mix } from "./base.js";
import { Views } from "./views.js";
import { Chats } from "./chats.js";
import { Line } from "./line.js";
import { Lists } from "./lists.js";
import { Log } from "./log.js";
import { Foot } from "./foot.js";
import { Reader } from "./reader.js";

export default class Cosmic extends View {
  init(_props, cx) {
    const p = props() ?? {};
    // The layout's props are all the mod knows of cosmic (doc/guides/herdr-contract.md): `cosmic agent herdr`
    // writes them. Without them there is nothing to read, and the line says how to get them.
    this.dir = typeof p.dir === "string" ? p.dir : null;
    this.perfDir = typeof p.perf === "string" ? p.perf : null;
    this.argv = Array.isArray(p.argv) && p.argv.length > 0 ? p.argv : null;
    // The app name the chats cosmic writes views of report to herdr (OSC 7501), whatever agent answers in them.
    this.app = typeof p.app === "string" ? p.app : null;
    this.views = {}; // terminal -> its view, null while none is read
    this.dirs = {}; // machine -> its views folder, as its cosmic says (`cosmic agent herdr wait`)
    this.polling = new Set(); // the machines whose views a long poll follows
    this.steps = {}; // terminal -> the tenths of its context target passed, for the shooting stars
    this.editors = new Map(); // key -> { text, state }: the code views, made outside render and freed when gone
    this.texts = {}; // terminal -> the text last parsed, to skip parsing an unchanged file
    this.seqs = {}; // terminal -> the perf.seq of the view last read
    // Prompts sent that no view shows yet, drawn at once at the log's end ({terminal, text, at}; terminal null: the
    // first prompt of a chat starting), so Enter shows its words before hc and the chat answer.
    this.pending = [];
    // terminal -> the number of the newest view read begun, and of the newest one drawn.
    this.loads = {};
    this.loaded = {};
    this.skews = {}; // terminal on another machine -> ms its clock is ahead of this one's
    this.sends = {}; // terminal -> the hc send to it going on, which the next waits for

    this.lives = {}; // terminal -> the words streaming in (its .live.json), null when none
    this.liveTexts = {}; // terminal -> the live text last parsed
    this.renamed = {}; // tab id -> the name last asked for (nameTabs)
    this.open = {}; // terminal:entry id -> a run group or run shown open; also folds in the lists
    this.paged = {}; // a list group's key -> how many of its rows show (LIST_PAGE more at each "Show more")
    this.hovered = null; // the block under the pointer (a prompt, a reply), whose time and Copy show
    this.hoveredRow = null; // the id of the row under the pointer: leaving it, and no other, clears `hovered`
    this.overTime = null; // the time under the pointer, which shows its whole date
    this.overCode = null; // the code view under the pointer, whose Copy shows
    this.copied = null; // the code view just copied, which says so for a moment
    this.overFold = null; // the run line under the pointer, whose start time and Copy show
    this.shown = {};
    this.tail = LOG_TAIL; // how many entries the log draws (grows on a scroll to its top, up to MOST_DRAWN)
    this.skip = 0; // how many of the newest entries the log does not draw, scrolled back past MOST_DRAWN
    this.grown = null; // the id of an entry drawn before the window moved, to show it again after
    this.pages = {}; // terminal -> file -> {bytes, entries, earlier}: the pages read (a page never changes)
    this.paging = false; // a page is being read
    this.unreadable = new Set(); // terminal:file of pages that could not be read, not tried again on their own
    this.note = this.dir && this.argv ? "" : "this layout lacks the contract's props: run cosmic agent herdr to install it";
    this.okNote = null; // a note that tells what was done (drawn dim), not what went wrong
    this.reveal = null; // the entry id of a row whose fold just opened: the log shows what opened
    this.after = null; // a chat held back while the line asks where its space's chats start ({task, argv, closing})
    this.folders = {}; // space id -> the folder its new chats start in (/folder), kept beside the views
    this.foldersText = null;
    if (this.dir && !checking()) readTextFile(`${this.dir}/spaces.folders`).then((text) => {
      this.foldersText = text;
      try { this.folders = text ? JSON.parse(text) : {}; } catch (_e) { this.folders = {}; }
    }).catch(() => {});
    // When the person last saw each chat (Will): address -> ms, kept beside the views. A list row whose last
    // activity is newer shows a dot.
    this.seen = {};
    this.seenText = null;
    if (this.dir && !checking()) readTextFile(`${this.dir}/chats.seen`).then((text) => {
      this.seenText = text;
      try { this.seen = { ...(text ? JSON.parse(text) : {}), ...this.seen }; } catch (_e) { /* kept as is */ }
    }).catch(() => {});
    // Where the person last read each chat (Will): address -> the id of the newest entry they had on screen, kept
    // beside the views. A chat opened again draws a rule after that entry and starts there ([`log`]).
    this.readTo = {};
    this.placeText = null;
    if (this.dir && !checking()) readTextFile(`${this.dir}/chats.place`).then((text) => {
      this.placeText = text;
      try { this.readTo = { ...(text ? JSON.parse(text) : {}), ...this.readTo }; } catch (_e) { /* kept as is */ }
    }).catch(() => {});
    this.rule = null; // {terminal, entry}: the place the chat on screen was read to when it opened
    this.toRule = false; // the next draw shows the rule, not the end
    this.typed = "";
    this.fetched = {}; // machine:path -> where herdr finds a copy here of an image of a chat there; null while asked, "" for none
    this.toFetch = new Set(); // machine:path of the images to fetch at the next draw
    this.files = []; // what the next prompt attaches (the + glyph, a drop): {path, kind, width, height}, chips in the line
    this.popped = null; // the file shown over the chat (a chip clicked): an image {path, width, height, asset}, or text
    this.zoom = null; // how the popped image shows: {path, z, ox, oy}, z its scale, ox/oy its corner in the view
    this.drag = null; // a press on the popped image: {x, y, moved}
    this.points = []; // comments for the next prompt, chips in the line: {n, file, x, y, text} on an image, {kind
    // "text", file, start, stop, from, to, words, quote} on a file's words, {kind "chat", who, key, from, to, words, quote}
    this.marking = null; // the comment box open: {x, y, kind?, n?} (n: a kept comment's, to edit it; ask: not yet asked for)
    this.doc = null; // the text file the reader shows: {path, data (cosmic's doc), error, loading}
    this.marked = null; // the code reader's selection a box last opened for, so a later mouse-up opens none for it
    this.pick = 0; // the row Enter and Tab take
    this.mode = "chat"; // what the log shows: the chat, the agents of the shown space ("agents"), or the spaces
    this.at = 0; // the list row Enter opens
    this.size = { w: 0, h: 0 };
    this.sky = Number(p.sky) || null; // a share to draw the sky at, in place of the chat's (to look at it)
    this.perf = { since: now(), read: tally(), parse: tally(), lag: tally(), render: tally(), written: {} };
    this.scroll = ScrollHandle.new();
    // The line draws its own placeholder ([`hint`]), which says what Enter does here.
    // A box that grows with what is written (Will), up to LINE_ROWS rows, then scrolls; long lines wrap.
    this.line = TextareaState.new({ placeholder: "", rows: 1 });
    this.line.set_auto_grow(1, LINE_ROWS);
    this.line.on("change", (_e, cx) => {
      const value = this.line.value();
      // A note answers what was last done: typing something else ends it (Will: it stayed).
      if (value !== this.typed && this.dir) this.note = "";
      this.typed = value;
      cx.notify();
    });
    // Enter sends; shift-Enter starts a new line in the box (the box adds it, and tells of it as a shifted submit).
    this.line.on("submit", (e, cx) => { if (!e?.shift) this.submit(cx); });
    // Where a form asks for a secret (an API key), a one-line box that draws dots takes the line's place (a
    // textarea cannot mask): what is typed never shows.
    this.secret = InputState.new({ placeholder: "" });
    this.secret.set_masked(true);
    this.secret.on("change", (_e, cx) => { this.typed = this.secret.value(); cx.notify(); });
    this.secret.on("submit", (_e, cx) => {
      const value = this.secret.value();
      this.secret.set_value("");
      if (this.secretAsked()) this.answer(value, cx);
    });
    // A comment on the popped image: Enter keeps it for the next prompt (a chip in the line), cmd-Enter sends it now.
    this.noteBox = TextareaState.new({ placeholder: "", rows: 1 });
    this.noteBox.set_auto_grow(1, 4);
    this.noteBox.on("change", (_e, cx) => cx.notify());
    this.noteBox.on("submit", (e, cx) => { if (!e?.shift) this.keepPoint(!!e?.secondary, cx); });
    // Typing anywhere in the pane types in the line: a click elsewhere leaves the keys with the root, which hands
    // the first printable key to the line. The root's handler also sees the keys the line takes (they bubble up),
    // so it acts only while the root itself holds them: InputState sends no focus or blur events (herdr-app 0.1.20),
    // so ask the root's handle.
    this.handle = cx.focus_handle();
    // The keys that edit the line, as readline has them: cosmic's table (props.line_keys), which the terminal chat
    // reads too. Bound in the line's own context, so they win over the input's defaults (ctrl-a selects all on
    // Linux) and touch no other input of herdr's. cmd-[ and cmd-] there go back and forward, as they do elsewhere
    // in the layout (keys.json), and not indent.
    const keys = p.line_keys && typeof p.line_keys === "object" ? p.line_keys : {};
    this.lineEdits = [...new Set(Object.values(keys))];
    this.cut = ""; // what the line's last kill cut, for yank
    this.places = []; // what the mod showed, in order ("chat:<terminal>", "agents", "spaces"), for back and forward
    this.placeAt = -1;
    this.going = null; // the place back or forward goes to, until it shows: {place, at}
    this.replays = 0; // how many times the intro was asked for again (cmd-shift-i)
    this.shell = null; // the chat's shell on screen: {chat, address, lines, since, window}
    if (checking()) return;
    // A shell window a reload of this mod left behind goes.
    const left = shared(SHELL_WINDOW);
    if (typeof left === "string") {
      try { closeOverlay(left); } catch (_e) { /* gone already */ }
      setShared(SHELL_WINDOW, null);
    }
    try {
      cx.bind_keys([...Object.entries(keys).map(([keystroke, edit]) => ({ keystroke, action: `cosmic-line.${edit}`, context: LINE_CONTEXT })),
        // Tab completes the row picked (the input's own Tab indents).
        { keystroke: "tab", action: "cosmic-line.complete", context: LINE_CONTEXT },
        { keystroke: "cmd-[", action: "cosmic-line.back", context: LINE_CONTEXT },
        { keystroke: "cmd-]", action: "cosmic-line.forward", context: LINE_CONTEXT },
        // Up and Down move through the rows "/" lists, else from line to line in the box (the box keeps them).
        { keystroke: "up", action: "cosmic-line.up", context: LINE_CONTEXT },
        { keystroke: "down", action: "cosmic-line.down", context: LINE_CONTEXT }]);
    } catch (e) {
      console.log(`cosmic: the line's keys: ${e}`);
    }
    cx.spawn(async (cx) => this.follow(cx));
    // Draws again `ms` from now (a notification's end).
    this.later = (ms) => cx.spawn(async (cx) => { await cx.sleep(ms); cx.notify(); });
    // A note goes after TOAST_MS, as a toast does, unless another took its place (the layout's own trouble stays).
    this.expire = (note) => cx.spawn(async (cx) => {
      await cx.sleep(TOAST_MS);
      if (this.note === note && this.dir) { this.note = ""; cx.notify(); }
    });
    // herdr's palette and picker keys, in the cosmic layout (keys.json "layout:cosmic"), open the line instead.
    cx.spawn(async (cx) => {
      for (;;) {
        const c = await nextCommand();
        // cmd-n: a new chat as cosmic's defaults say (the layout's argv, `cosmic agent new`).
        if (c === "start") { this.mode = "chat"; this.start("", cx, this.argv, this.emptyTab()); continue; }
        // cmd-t and cmd-l: the space's agents, the spaces; again, back to the chat.
        if (c === "agents" || c === "spaces") { this.show(this.mode === c ? "chat" : c, cx); continue; }
        if (c === "back" || c === "forward") { this.travel(c === "back" ? -1 : 1, cx); continue; }
        // ctrl-`: the chat's shell, and back.
        if (c === "shell") { this.toggleShell(cx); continue; }
        // cmd-shift-i: the empty chat's intro once more, to look at it.
        if (c === "intro") { this.replays += 1; this.replaying = true; cx.notify(); continue; }
        // Each key that would open a herdr dialog opens the line at the function that does its work (Herdr.KEYS).
        const at = { palette: "/", help: "/help ", picker: "/agent ", rename: "/rename ", close: "/close" }[c];
        if (c === "new") { const fn = this.functions(this.views[this.target()] ?? null).find((f) => f.act === "new"); if (fn) this.begin(fn, [], true, cx); }
        else if (at !== undefined) this.setLine(at);
        else if (c !== "focus") continue; // focus: the line takes the keys
        this.focusLine();
        cx.notify();
      }
    });
    cx.timer.every(PERF_EVERY_MS, (cx) => cx.spawn(async () => this.writePerf()));
    // The reader's file, again: a change (the model edited it) shows.
    cx.timer.every(READER_EVERY_MS, (cx) => {
      if (this.popped?.kind === "text" && !this.doc?.loading) cx.spawn(async (cx) => this.loadDoc(this.popped.path, cx));
    });
    cx.timer.every(AGE_EVERY_MS, (cx) => { if (this.mode !== "chat" || this.hovered !== null) cx.notify(); });
    // The shell's sky: the most lines it has held. A shell that ended goes, and the chat shows again.
    cx.timer.every(SHELL_EVERY_MS, (cx) => {
      const sh = this.shell;
      if (!sh?.address) return;
      if (Date.now() - sh.since > 2000 && !terminals().some((x) => x.address === sh.address && x.state !== "finished")) {
        this.shellOff(cx);
        return;
      }
      const total = terminalRows(sh.address, 0, 1)?.total ?? 0;
      if (total - sh.lines >= SHELL_TARGET * 0.02) { sh.lines = total; cx.notify(); }
    });
  }
  render(cx) {
    framed({});
    // The images the draw asked for go after it ([`asset`]).
    try { return this.drawn(cx); } finally { framed(null); this.fetchAssets(cx); }
  }
  drawn(cx) {
    const started = now();
    const t = theme();
    const terminal = this.target();
    this.remember(terminal);
    // The chat on screen is seen (Will: the lists' unseen dot).
    if (this.mode === "chat" && terminal) this.markSeen(terminal);
    if (terminal && this.views[terminal] === undefined) {
      this.views[terminal] = null;
      cx.spawn(async (cx) => { await this.load(terminal); cx.notify(); });
    }
    const view = terminal ? this.views[terminal] : null;
    // Chats on other machines: a long poll each follows their views.
    for (const a of agents()) {
      const on = this.mine(a) ? machineOf(a.address) : null;
      if (on) this.poll(on, cx);
    }
    this.nameTabs();
    // The shell is the chat's: another chat, or a list, takes the column back.
    if (this.shell && (this.mode !== "chat" || terminal !== this.shell.chat)) cx.spawn(async (cx) => this.shellOff(cx));
    const shell = this.shell && this.mode === "chat" && terminal === this.shell.chat ? this.shell : null;
    const rows = shell ? [] : this.rows(view);
    // New rows start on the first, or on the one in use (the theme now).
    if (this.typed !== this.pickedFor) {
      this.pickedFor = this.typed;
      this.rowTop = 0;
      this.pick = Math.max(0, rows.findIndex((r) => r.current));
    }
    this.pick = Math.min(this.pick, Math.max(0, rows.length - 1));
    // A few stars from the start, so an empty chat has its sky too.
    // A chat's sky shows how much of its context it uses; a list's is a quiet one of its own (Will).
    // The shell's sky fills as it prints, as a chat's does as its context fills (Will).
    const share = this.sky ?? (shell ? Math.max(SKY_FLOOR, shell.lines / SHELL_TARGET)
      : this.mode === "chat" ? Math.max(SKY_FLOOR, view?.context?.share ?? 0) : LIST_SKY);
    // Each screen its own sky (Will): a chat's seeded by its session, else its terminal; a space's agents by the
    // space; the spaces by their own. A new screen's stars fade in.
    const skyId = shell ? `${view?.session ?? terminal}:shell` : this.mode === "chat" ? view?.session ?? terminal ?? "cosmic"
      : this.mode === "agents" ? `agents:${spaces().find((sp) => sp.active)?.id ?? ""}` : "spaces";
    if (skyId !== this.skyId) {
      this.skyId = skyId;
      this.skySince = Date.now();
      this.later?.(40);
    }
    const skyIn = Date.now() - (this.skySince ?? 0) >= 30;
    const tree = div().id("root").relative().size_full().bg(t.canvas).font_family(SANS).text_color(t.foreground)
      .on_size_change((size, cx) => {
        const zoom = Number(settings()?.zoom) || 1;
        const w = size.width / zoom, h = size.height / zoom;
        if (w !== this.size.w || h !== this.size.h) { this.size = { w, h }; this.placeShell(); cx.notify(); }
      })
      .track_focus(this.handle)
      // Files dropped anywhere on the window are attached to the next prompt.
      .on_drop((e, cx) => this.attach(e.paths, cx))
      .on_mouse_down("left", () => { if (!this.handle.is_focused()) this.handle.focus(); })
      .on_key_down((e, cx) => {
        const m = e.modifiers ?? {};
        const atRoot = this.handle.is_focused();
        // The shell takes every key (Esc and Ctrl-C too) until a click gives its terminal the keyboard itself: herdr
        // has no command that focuses a window's terminal. ctrl-` (keys.json) comes back to the chat.
        if (shell?.address) {
          const mods = ["control", "alt", "shift", "platform"].filter((k) => m[k]).map((k) => ({ control: "ctrl", platform: "cmd" })[k] ?? k);
          run("terminal.send_key", { keys: [...mods, e.key].join("-"), terminal: shell.address });
          cx.stop_propagation();
          return;
        }
        // The comment box keeps its keys; only Esc, which closes it, goes on.
        if (this.marking && !this.marking.ask && e.key !== "escape") return;
        if (atRoot && e.key.length === 1 && !m.control && !m.platform && !m.alt) {
          this.setLine(this.typed + (e.key_char ?? e.key));
          this.focusLine();
          cx.stop_propagation();
          cx.notify();
          return;
        }
        // Enter with the keys at the root does what it does in the line (an ask's first choice on an empty line).
        if (atRoot && e.key === "enter" && this.mode === "chat") {
          this.submit(cx);
          cx.stop_propagation();
          return;
        }
        const list = this.mode !== "chat" && rows.length === 0 ? this.listRows() : null;
        if (e.key === "escape" && this.marking) {
          // Esc in a comment's box drops a new comment (its pin goes) and leaves a kept one as it was.
          this.marking = null;
          if (this.popped) this.handle.focus(); else this.focusLine();
        } else if (e.key === "backspace" && !this.typed && this.points.length > 0 && this.mode === "chat" && !this.popped) {
          // Backspace on an empty line takes back the last comment, then the files, as it would a character.
          this.points.pop();
        } else if (e.key === "backspace" && !this.typed && this.files.length > 0 && this.mode === "chat") {
          // Backspace on an empty line takes back the last file, as it would a character.
          this.files.pop();
        } else if (e.key === "escape" && this.note && this.dir) {
          // Esc puts a note away first.
          this.note = "";
          cx.stop_propagation();
          cx.notify();
        } else if (e.key === "escape" && this.popped) {
          this.showFile(null, cx);
        } else if (e.key === "escape" && this.confirm) {
          this.confirm = null;
        } else if (e.key === "escape" && this.form) {
          // Esc puts the form away, whatever it has asked so far; a prompt it held back comes back to the line.
          const after = this.after;
          this.form = null;
          this.after = null;
          this.secret.set_value("");
          this.setLine(after?.task && !after.task.startsWith("/") ? after.task : "");
        } else if (e.key === "backspace" && !this.typed && this.form) {
          // Backspace on an empty line goes back to the argument before (the first: the form goes).
          // A secret given before is asked again from empty: it never goes back into the line.
          if (this.form.at > 0) {
            this.form.at -= 1;
            this.setLine(this.secretAsked() ? "" : this.form.values[this.form.at] ?? "");
            this.form.values.length = this.form.at;
          }
          else this.form = null;
        } else if (e.key === "escape" && rows.length > 0) {
          this.setLine("");
        } else if (e.key === "escape" && list) {
          if (this.typed) this.setLine("");
          // Through show, so the list opens on the tab in use.
          else this.show(this.mode === "agents" ? "chat" : "agents", cx);
        } else if ((e.key === "right" || e.key === "left") && list && list[this.at]?.fold && !this.typed
          && !!this.open[list[this.at].fold] === (e.key === "left")) {
          this.toggle(list[this.at], cx);
        } else if ((e.key === "down" || e.key === "up") && list && list.length > 0) {
          this.step(e.key, rows, list);
        } else if (e.key === "escape" && this.typed && this.mode === "chat") {
          // Esc steps back one thing at a time: the rows, then what is typed, then the turn.
          this.setLine("");
        } else if (e.key === "escape" && (view?.state === "working" || view?.state === "blocked" ||
          (terminal && this.pendingFor(terminal, view).length > 0))) {
          this.interrupt(cx);
        } else if ((e.key === "down" || e.key === "up") && rows.length > 0) {
          this.step(e.key, rows, list);
        } else if (e.key === "tab" && rows[this.pick]) {
          this.complete(cx);
        } else {
          return;
        }
        cx.stop_propagation();
        cx.notify();
      })
      .child(div().id(`sky${skyId}`).absolute().top(0).left(0).size_full().opacity(skyIn ? 1 : 0)
        .transition("opacity", { duration: SKY_IN, easing: "ease-out" })
        .children(sky(this.size.w, this.size.h, share, t, this.column(), seedOf(skyId))
          // The twinkle runs natively on a box around each group's path (a path itself takes no motion).
          .map(([path, color, group]) => div().absolute().top(0).left(0).size_full()
            .loop("opacity", { ...TWINKLE[group], to: 1 }).child(layer(path, color)))))
      .when(!!this.meteor, (el) => el.child(this.shooting(t)))
      .children(this.word(t, view, terminal))
      // The shell's box, the line's grown to the column's top, under the window that holds the terminal.
      .when(!!shell, (el) => el.child(this.shellBox(t)))
      .child(v_flex().absolute().top(0).left(0).size_full()
        .child(v_flex().relative().flex_1().min_h(0)
          // Through the intro the chat waits unseen, and fades in with the box.
          .child(div().id("page").flex_1().min_h(0).flex().flex_col().opacity(this.boxHidden(terminal) ? 0 : 1)
            .when(this.fading(terminal), (el) => el.transition("opacity", { duration: WORD_DRIFT, easing: "ease-out" }))
            .child(shell ? div() : this.mode !== "chat" ? this.list(t, cx) : this.starting(terminal) ? this.log(t, { entries: [], state: "idle" }, "starting", cx)
              : view && !view.empty ? this.log(t, view, terminal, cx)
              : this.pendingFor(terminal, view).length > 0 ? this.log(t, view ?? { entries: [], state: "idle" }, terminal, cx)
              : this.empty(t, view, cx)))
          // Text scrolling up goes under a shadow from the top; text scrolling down, under one above the bar. The
          // shell has none: nothing scrolls under them, and they would darken its box (Will).
          .when(!shell, (el) => el.child(this.edge(t, "top")).child(this.edge(t, "bottom")))
          .when(this.mode === "chat" && !shell && !!this.unseen, (el) => el.child(this.newBelow(t))))
        .child(this.foot(t, view, terminal, rows)))
      .when(!!this.popped, (el) => el.child(this.pop(t)))
      .when(!this.popped && this.marking?.kind === "chat", (el) => el.child(this.noteAt(t, this.marking, null, this.size.w, this.size.h)));
    count(this.perf.render, now() - started);
    return tree;
  }
}

mix(Cosmic, Views, Chats, Line, Lists, Log, Foot, Reader);
