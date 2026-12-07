// The feed: the views cosmic writes, read as it writes them (doc/guides/internal/chat-protocol.md, herdr-contract.md).
// Each chat's view is a file in the layout's folder (props.dir), or in its machine's for a chat on another one,
// with the words it streams beside it (.live.json) and its older turns in pages (.p<n>.json). It watches the folder
// here, and asks cosmic on another machine to say when a file there changed (`cosmic agent herdr wait`). It keeps
// what it read, and what reading cost (props.perf), and asks the view that holds it (`host`) for the rest:
//   target(): the chat on screen (null: none); need(terminal): how many entries the log wants of `terminal` (0 for a
//   chat not on screen), so pages are read to fill it; changed(terminal, view): a new view was read; streamed(terminal):
//   its streaming words changed; forget(terminal): herdr no longer has that chat; notify(cx): something read changed.

import { agents, readTextFile, writeTextFile, watchFolder, exec } from "herdr";

// How often the view writes what it measured, at most.
export const PERF_EVERY_MS = 10000;

// A terminal's view file name, as Herdr.file_name makes it.
export const fileOf = (terminal) => terminal.replace(/[^A-Za-z0-9_-]/g, "_");
// The last name of path `p`: "/usr/bin/cosmic" -> "cosmic".
export const baseName = (p) => String(p).slice(String(p).lastIndexOf("/") + 1);
// A chat on another machine has the address `<machine>/t3`; its files are on that machine, named by `t3`.
export const machineOf = (terminal) => terminal.includes("/") ? terminal.slice(0, terminal.indexOf("/")) : null;
export const localOf = (terminal) => terminal.includes("/") ? terminal.slice(terminal.indexOf("/") + 1) : terminal;

const now = () => Date.now();
// A tally of milliseconds: how many, their sum and the most.
const tally = () => ({ n: 0, ms: 0, most: 0 });
const count = (t, ms) => { t.n += 1; t.ms += ms; t.most = Math.max(t.most, ms); };
const summed = (t) => ({ n: t.n, avg_ms: t.n ? +(t.ms / t.n).toFixed(2) : 0, most_ms: +t.most.toFixed(2) });

export class Feed {
  // `p`: the layout's props, all the mod knows of cosmic.
  constructor(host, p) {
    this.host = host;
    this.dir = typeof p.dir === "string" ? p.dir : null;
    this.perfDir = typeof p.perf === "string" ? p.perf : null;
    this.argv = Array.isArray(p.argv) && p.argv.length > 0 ? p.argv : null;
    // The app name the chats cosmic writes views of report to herdr (OSC 7501), whatever agent answers in them.
    this.app = typeof p.app === "string" ? p.app : null;
    // Every app name a chat of any kind reports (bridge mode: claude-code, as Claude Code alone does too).
    this.apps = Array.isArray(p.apps) ? p.apps.filter((x) => typeof x === "string") : [];
    this.views = {}; // terminal -> its view, null while none is read
    this.dirs = {}; // machine -> its views folder, as its cosmic says (`cosmic agent herdr wait`)
    this.polling = new Set(); // the machines whose views a long poll follows
    this.texts = {}; // terminal -> the text last parsed, to skip parsing an unchanged file
    this.seqs = {}; // terminal -> the perf.seq of the newest view or live words read
    // terminal -> the number of the newest view read begun, and of the newest one drawn.
    this.loads = {};
    this.loaded = {};
    this.skews = {}; // terminal on another machine -> ms its clock is ahead of this one's
    this.lives = {}; // terminal -> the words streaming in (its .live.json), null when none
    this.liveTexts = {}; // terminal -> the live text last parsed
    this.pages = {}; // terminal -> file -> {bytes, entries, earlier}: the pages read (a page never changes)
    this.paging = false; // a page is being read
    this.unreadable = new Set(); // terminal:file of pages that could not be read, not tried again on their own
    this.perf = { since: now(), read: tally(), parse: tally(), lag: tally(), render: tally(), written: {} };
    this.watch = null;
    this.closed = false;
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
        watch = this.dir ? watchFolder(this.dir) : null;
      } catch (_e) {
        watch = null;
      }
      this.watch = watch;
      if (all) {
        this.prune();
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
      if (!all) await this.named(Object.keys(this.views), new Set(paths.map((path) => path.split("/").pop())), cx);
    }
  }

  // Reads again those of `terminals` whose view or streaming words are among the file names `named` (null: all),
  // and tells the host where any were.
  async named(terminals, named, cx) {
    const has = (t, suffix) => !named || named.has(`${fileOf(localOf(t))}${suffix}`);
    const changed = terminals.filter((t) => has(t, ".json"));
    const streamed = terminals.filter((t) => has(t, ".live.json"));
    for (const t of streamed) await this.loadLive(t);
    if (changed.length > 0) await this.reload(changed);
    if (changed.length + streamed.length > 0) this.host.notify(cx);
  }

  // Lets go of what it holds for chats herdr no longer has (it reads a chat's view again when one shows up).
  prune() {
    const live = new Set(agents().map((a) => a.address));
    const target = this.host.target();
    for (const t of Object.keys(this.views)) {
      if (live.has(t) || t === target) continue;
      for (const map of [this.views, this.texts, this.seqs, this.lives, this.liveTexts]) delete map[t];
      this.host.forget(t);
    }
  }

  // Where `terminal`'s file ending in `suffix` is: {path, on}; null for a chat on a machine whose folder is not
  // known yet (its long poll reads the views once it knows).
  where(terminal, suffix) {
    const on = machineOf(terminal);
    if (!on) return this.dir ? { path: `${this.dir}/${fileOf(terminal)}${suffix}`, on: undefined } : null;
    const dir = this.dirs[on];
    if (!dir) return null;
    return { path: `${dir}/${fileOf(localOf(terminal))}${suffix}`, on };
  }

  // Follows the views on another machine, where watchFolder cannot: its cosmic answers when one changed (or after
  // 50 s), naming the files, and those are read with readTextFile there. The first answer gives the folder. Where
  // cosmic there cannot answer (missing, or too old for `herdr wait`), it asks again every 5 s.
  poll(on, cx) {
    if (this.polling.has(on)) return;
    this.polling.add(on);
    cx.spawn(async (cx) => {
      let since = null;
      // It ends once no chat is left on that machine; a new one starts it again.
      while (!this.closed && agents().some((a) => this.maybeMine(a) && machineOf(a.address) === on)) {
        let r = null;
        try {
          const args = ["agent", "herdr", "wait", ...(since === null ? [] : ["--since", String(since)])];
          const out = await exec(this.program(on), args, { on, timeout: 70000 });
          r = out.code === 0 ? JSON.parse(out.stdout) : null;
        } catch (_e) {
          r = null;
        }
        if (!r?.dir) { await cx.sleep(5000); continue; }
        const first = !this.dirs[on];
        this.dirs[on] = r.dir;
        since = r.now;
        const mine = Object.keys(this.views).filter((t) => machineOf(t) === on);
        await this.named(mine, first ? null : new Set(r.changed ?? []), cx);
      }
      this.polling.delete(on);
      delete this.dirs[on];
    });
  }

  async reload(terminals) {
    for (const t of terminals) {
      await this.load(t);
      await this.loadLive(t);
    }
  }

  // `terminal`'s view, read once: a promise of the read where none was begun yet, else null.
  want(terminal) {
    if (this.views[terminal] !== undefined) return null;
    this.views[terminal] = null;
    return this.load(terminal);
  }

  // Lag only for words newer than the last read (a view, or live words, numbered alike): a reread of an old file is
  // not lag.
  counted(terminal, seq, atMs) {
    if (seq <= (this.seqs[terminal] ?? 0)) return;
    if (atMs) count(this.perf.lag, now() - atMs);
    this.seqs[terminal] = seq;
  }

  // The words a chat streams go to a small file beside its view ({seq, at_ms, parts, holding}), so a stream never
  // rewrites the view; an empty file is no stream.
  async loadLive(terminal) {
    const at = this.where(terminal, ".live.json");
    if (!at) return;
    const text = await readTextFile(at.path, { on: at.on }).catch(() => null);
    if (text === this.liveTexts[terminal]) return;
    this.liveTexts[terminal] = text;
    try {
      const live = text ? JSON.parse(text) : null;
      this.counted(terminal, live?.seq ?? 0, live?.at_ms);
      this.lives[terminal] = live;
      this.host.streamed(terminal);
    } catch (_e) {
      // A bad file keeps the last good words.
    }
  }

  // The words streaming in now for `terminal`'s view `v`, or null: only words newer than the view count.
  live(terminal, v) {
    const live = this.lives[terminal];
    if (!live || v?.state !== "working" || (live.seq ?? 0) <= (v.perf?.seq ?? 0)) return null;
    return live;
  }

  async load(terminal) {
    let text = null;
    const at = this.where(terminal, ".json");
    if (!at) return;
    // Reads may overlap (the watch, a chat starting, a slow read on another machine): numbered as they begin, one
    // that began earlier never replaces one that began later.
    const gen = (this.loads[terminal] = (this.loads[terminal] ?? 0) + 1);
    const started = now();
    try {
      text = await readTextFile(at.path, { on: at.on });
    } catch (_e) {
      text = null;
    }
    count(this.perf.read, now() - started);
    if (text === this.texts[terminal] && this.views[terminal] !== undefined) return;
    const parsing = now();
    try {
      const view = text ? JSON.parse(text) : null;
      count(this.perf.parse, now() - parsing);
      // The pages first, so the log never draws the view without the turns it just moved to one.
      await this.catchUp(terminal, view);
      if ((this.loaded[terminal] ?? 0) > gen) return;
      this.loaded[terminal] = gen;
      this.texts[terminal] = text;
      this.views[terminal] = view;
      // How far the clock of a chat on another machine is ahead of this one: a view is read after it was written,
      // so each reading is at most the skew, and the largest is kept. A chat here shares this clock.
      if (view?.perf?.at_ms && machineOf(terminal)) {
        this.skews[terminal] = Math.max(this.skews[terminal] ?? -Infinity, view.perf.at_ms - Date.now());
      }
      this.counted(terminal, view?.perf?.seq ?? 0, view?.perf?.at_ms);
      this.host.changed(terminal, view);
    } catch (_e) {
      // The chat replaces the file whole, so a read is never torn; a bad file keeps the last good view.
    }
  }

  // How far `terminal`'s clock is ahead of this one's, ms (0 for a chat here).
  skew(terminal) {
    return this.skews[terminal] ?? 0;
  }

  // A draw took `ms`, for the perf it writes.
  rendered(ms) {
    count(this.perf.render, ms);
  }

  // What this measured since it last wrote, for the chat shown; nothing where nothing happened.
  async writePerf() {
    const p = this.perf;
    const terminal = this.host.target();
    if (!terminal || !this.perfDir || p.read.n + p.render.n === 0) return;
    const text = JSON.stringify({ v: 1, terminal, from_ms: p.since, to_ms: now(), read: summed(p.read),
      parse: summed(p.parse), lag: summed(p.lag), render: summed(p.render),
      entries: this.views[terminal]?.entries?.length ?? 0, bytes: this.texts[terminal]?.length ?? 0 });
    const path = `${this.perfDir}/${fileOf(terminal)}.ui.json`;
    try {
      await writeTextFile(path, text, p.written[path] ?? null);
      p.written[path] = text;
    } catch (_e) {
      // Another copy wrote it, or there is no folder yet: take what is there as the snapshot to replace next.
      p.written[path] = await readTextFile(path).catch(() => null);
    }
    Object.assign(p, { since: now(), read: tally(), parse: tally(), lag: tally(), render: tally() });
  }

  // `terminal`'s entries as far back as its pages are read (the view `v`'s after its pages'), how many earlier ones
  // wait in pages not read (`unread`, the newest of those pages `next`), and whether entries before the first are
  // left out (`lost`).
  entries(terminal, v) {
    const listed = v.pages ?? [];
    const read = this.pages[terminal] ?? {};
    const older = [];
    let i = listed.length - 1;
    // Pages count from the newest back, only while each is read, so the entries run on without a gap.
    for (; i >= 0; i--) {
      const page = read[listed[i].file];
      if (!page || page.bytes !== listed[i].bytes) break;
      older.unshift(...page.entries);
    }
    const all = older.length ? [...older, ...(v.entries ?? [])] : v.entries ?? [];
    let unread = 0;
    for (let j = 0; j <= i; j++) unread += listed[j].entries;
    const lost = listed.length ? (read[listed[0].file]?.earlier ?? false) : !!v.earlier;
    return { all, unread, next: i >= 0 ? listed[i] : null, lost };
  }

  // Reads page `ref` of `terminal`'s chat, once.
  async readPage(terminal, ref) {
    const at = this.where(terminal, ref.file.slice(ref.file.lastIndexOf(".p")));
    if (!at) return false;
    const text = await readTextFile(at.path, { on: at.on }).catch(() => null);
    try {
      const page = text ? JSON.parse(text) : null;
      if (!page) { this.unreadable.add(`${terminal}:${ref.file}`); return false; }
      (this.pages[terminal] ??= {})[ref.file] = { bytes: ref.bytes, entries: page.entries ?? [], earlier: !!page.earlier };
      return true;
    } catch (_e) {
      this.unreadable.add(`${terminal}:${ref.file}`);
      return false;
    }
  }

  // Reads page `ref` for the log, one page at a time; then `after(read, cx)`, read false where it could not be.
  // False where a page is being read already.
  page(terminal, ref, cx, after) {
    if (this.paging) return false;
    this.paging = true;
    cx.spawn(async (cx) => {
      const read = await this.readPage(terminal, ref);
      this.paging = false;
      after(read, cx);
    });
    return true;
  }

  // Reads the pages of `terminal`'s view `v` its window needs: those newer than a page read already (a view moves its
  // older turns to a new page as it grows, so the log keeps drawing what it drew) and, for the chat shown, enough to
  // fill the window.
  async catchUp(terminal, v) {
    const listed = v?.pages ?? [];
    if (!listed.length) return;
    const read = this.pages[terminal] ?? {};
    const has = (ref) => read[ref.file]?.bytes === ref.bytes;
    const oldest = listed.findIndex(has);
    let need = this.host.need(terminal) - (v.entries?.length ?? 0);
    for (let i = listed.length - 1; i >= 0; i--) {
      if (!has(listed[i]) && !((oldest >= 0 && i > oldest) || need > 0)) break;
      if (!has(listed[i]) && !(await this.readPage(terminal, listed[i]))) break;
      need -= listed[i].entries;
    }
  }

  // Whether herdr's agent `a` is a chat cosmic writes a view of: it reports cosmic's app, or a view was read. One
  // that reports another kind's app (claude-code) is ours only once its view is read, as Claude Code alone reports
  // the same: until a read is tried, it may be.
  mine(a) {
    return (!!this.app && a.app === this.app) || !!this.views[a.address] ||
      (this.apps.includes(a.app) && this.views[a.address] === undefined);
  }

  // Whether `a` may be a chat cosmic writes a view of, on a machine whose views are followed by asking cosmic there.
  maybeMine(a) {
    return (!!this.app && a.app === this.app) || this.apps.includes(a.app) || !!this.views[a.address];
  }

  // The program that answers the contract's commands (`agent herdr wait` and the rest) on machine `on`: the layout's,
  // by its path here; on another machine, by its name, as that machine's PATH finds it.
  program(on) {
    const p = this.argv?.[0] ?? "";
    return on ? baseName(p) : p;
  }
}
