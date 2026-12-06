// Following the views: the folders cosmic writes chats' views to, the polls that watch them, reading a view and its
// older pages, and the perf this keeps.

import { readTextFile, writeTextFile, watchFolder, exec, agents, LOG_TAIL, NEAR_TOP, MOST_DRAWN, fileOf, machineOf,
  localOf, now, tally, count, summed } from "./base.js";

export const Views = {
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
      if (!all) {
        const named = new Set(paths.map((path) => path.split("/").pop()));
        const changed = Object.keys(this.views).filter((t) => named.has(`${fileOf(t)}.json`));
        const streamed = Object.keys(this.views).filter((t) => named.has(`${fileOf(t)}.live.json`));
        for (const t of streamed) await this.loadLive(t);
        if (changed.length > 0) await this.reload(changed);
        if (changed.length + streamed.length > 0) {
          cx.notify();
          if (this.shooting_due) {
            this.shooting_due = false;
            cx.spawn(async (cx) => this.shoot(cx));
          }
        }
      }
    }
  },
  // Lets go of what it holds for chats herdr no longer has (it reads a chat's view again when one shows up).
  prune() {
    const live = new Set(agents().map((a) => a.address));
    const target = this.target();
    for (const t of Object.keys(this.views)) {
      if (live.has(t) || t === target) continue;
      for (const map of [this.views, this.texts, this.seqs, this.lives, this.liveTexts, this.steps]) delete map[t];
    }
  },
  // Where `terminal`'s file ending in `suffix` is: {path, on}; null for a chat on a machine whose folder is not
  // known yet (its long poll reads the views once it knows).
  where(terminal, suffix) {
    const on = machineOf(terminal);
    if (!on) return this.dir ? { path: `${this.dir}/${fileOf(terminal)}${suffix}`, on: undefined } : null;
    const dir = this.dirs[on];
    if (!dir) return null;
    return { path: `${dir}/${fileOf(localOf(terminal))}${suffix}`, on };
  },
  // Follows the views on another machine, where watchFolder cannot: its cosmic answers when one changed (or after
  // 50 s), naming the files, and those are read with readTextFile there. The first answer gives the folder. Where
  // cosmic there cannot answer (missing, or too old for `herdr wait`), it asks again every 5 s.
  poll(on, cx) {
    if (this.polling.has(on)) return;
    this.polling.add(on);
    cx.spawn(async (cx) => {
      let since = null;
      // It ends once no chat is left on that machine; a new one starts it again.
      while (!this.closed && agents().some((a) => this.mine(a) && machineOf(a.address) === on)) {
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
        const named = new Set(r.changed ?? []);
        const changed = first ? mine : mine.filter((t) => named.has(`${fileOf(localOf(t))}.json`));
        const streamed = first ? mine : mine.filter((t) => named.has(`${fileOf(localOf(t))}.live.json`));
        for (const t of streamed) await this.loadLive(t);
        if (changed.length > 0) await this.reload(changed);
        if (changed.length + streamed.length > 0) cx.notify();
      }
      this.polling.delete(on);
      delete this.dirs[on];
    });
  },
  async reload(terminals) {
    for (const t of terminals) {
      await this.load(t);
      await this.loadLive(t);
    }
  },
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
      const seq = live?.seq ?? 0;
      if (live?.at_ms && seq > (this.seqs[terminal] ?? 0)) count(this.perf.lag, now() - live.at_ms);
      if (seq > (this.seqs[terminal] ?? 0)) this.seqs[terminal] = seq;
      this.lives[terminal] = live;
      this.keepEditors(terminal, this.views[terminal]);
    } catch (_e) {
      // A bad file keeps the last good words.
    }
  },
  // The words streaming in now for `terminal`'s view `v`, or null: only words newer than the view count.
  live(terminal, v) {
    const live = this.lives[terminal];
    if (!live || v?.state !== "working" || (live.seq ?? 0) <= (v.perf?.seq ?? 0)) return null;
    return live;
  },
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
      this.shownPending(terminal, view);
      if (this.passed(terminal, view) && terminal === this.target()) this.shooting_due = true;
      this.keepEditors(terminal, view);
      // Lag only for a view newer than the last one read: a reread of an old file is not lag.
      const seq = view?.perf?.seq ?? 0;
      if (view?.perf?.at_ms && seq > (this.seqs[terminal] ?? 0)) count(this.perf.lag, now() - view.perf.at_ms);
      if (seq > (this.seqs[terminal] ?? 0)) this.seqs[terminal] = seq;
    } catch (_e) {
      // The chat replaces the file whole, so a read is never torn; a bad file keeps the last good view.
    }
  },
  // What this measured since it last wrote, for the chat shown; nothing where nothing happened.
  async writePerf() {
    const p = this.perf;
    const terminal = this.target();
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
  },
  // Shows the log's end at the next draw, and drops the mark that new words wait below.
  toEnd() {
    // The end is the newest entries: a window slid back comes home.
    if (this.skip > 0) { this.skip = 0; this.tail = LOG_TAIL; }
    this.end = true;
    this.unseen = false;
    this.following = true;
  },
  // `terminal`'s entries as far back as its pages are read (the view's after its pages'), the window of them the log
  // draws (`drawn`, from `from`), how many earlier ones wait in pages not read (`unread`, the newest of those pages
  // `next`), and whether entries before the first are left out.
  windowed(terminal, v) {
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
    const to = Math.max(0, all.length - this.skip);
    const from = Math.max(0, to - this.tail);
    let unread = 0;
    for (let j = 0; j <= i; j++) unread += listed[j].entries;
    const lost = listed.length ? (read[listed[0].file]?.earlier ?? false) : !!v.earlier;
    return { all, from, to, drawn: all.slice(from, to), unread, next: i >= 0 ? listed[i] : null, lost };
  },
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
  },
  // Reads the pages of `terminal`'s view `v` its window needs: those newer than a page read already (a view moves its
  // older turns to a new page as it grows, so the log keeps drawing what it drew) and, for the chat shown, enough to
  // fill the window.
  async catchUp(terminal, v) {
    const listed = v?.pages ?? [];
    if (!listed.length) return;
    const read = this.pages[terminal] ?? {};
    const has = (ref) => read[ref.file]?.bytes === ref.bytes;
    const oldest = listed.findIndex(has);
    let need = terminal === this.target() ? this.tail + this.skip - (v.entries?.length ?? 0) : 0;
    for (let i = listed.length - 1; i >= 0; i--) {
      if (!has(listed[i]) && !((oldest >= 0 && i > oldest) || need > 0)) break;
      if (!has(listed[i]) && !(await this.readPage(terminal, listed[i]))) break;
      need -= listed[i].entries;
    }
  },
  // Near the log's top, draws LOG_TAIL more of the chat's earlier entries, reading a page for them where its view
  // has no more; past MOST_DRAWN it stops drawing as many of the newest.
  drawEarlier(v, cx, asked) {
    const terminal = this.target();
    if (!terminal || this.grown !== null || this.paging) return;
    if (!asked && this.scroll.offset().y > NEAR_TOP) return;
    const w = this.windowed(terminal, v);
    if (w.from === 0 && w.next) {
      this.paging = true;
      cx.spawn(async (cx) => {
        const read = await this.readPage(terminal, w.next);
        this.paging = false;
        if (read) this.drawEarlier(this.views[terminal] ?? v, cx, true);
      });
      return;
    }
    if (w.from === 0) return;
    this.grown = w.drawn[0]?.id ?? null;
    const more = Math.min(LOG_TAIL, w.from);
    this.tail += more;
    if (this.tail > MOST_DRAWN) {
      this.skip += this.tail - MOST_DRAWN;
      this.tail = MOST_DRAWN;
    }
    this.keepEditors(terminal, v);
    cx.notify();
  },
  // Near the log's end while the newest entries are not drawn (the window slid back), draws LOG_TAIL of them again.
  drawLater(v, cx, asked) {
    const terminal = this.target();
    if (!terminal || this.skip === 0 || this.grown !== null) return;
    if (!asked && !this.atEnd()) return;
    const w = this.windowed(terminal, v);
    this.grown = w.drawn[w.drawn.length - 1]?.id ?? null;
    this.skip = Math.max(0, this.skip - LOG_TAIL);
    this.keepEditors(terminal, v);
    cx.notify();
  },
  // Whether the log shows its end (within a line).
  atEnd() {
    const o = this.scroll.offset();
    return o.y + this.scroll.viewport_size().height >= this.scroll.content_size().height - 48;
  },
};
