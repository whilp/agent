// The chats in herdr: tabs, spaces and folders, starting a chat, sending and attaching to one, prompts sent that no
// view shows yet, and the chat's shell.

import { run, hc, writeTextFile, exec, pickFiles, openOverlay, closeOverlay, setShared, agents, spaces, focused,
  STARTING_MS, FOOT_LINE, MEASURE, ordered, SEEN_KEEP_MS, bare, fresh, SHELL_WINDOW, SHELL_INSET, baseName,
  machineOf, sentPath, pointLines, OTHER_CHATS } from "./base.js";

export const Chats = {
  // The chat's shell, in the column (/shell, ctrl-`): on where it is off, else off.
  toggleShell(cx) {
    if (this.shell) return this.shellOff(cx);
    const chat = this.mode === "chat" ? this.target() : null;
    if (!chat) { this.note = "open a chat first: /shell is the chat's own"; cx.notify(); return; }
    const on = machineOf(chat);
    this.shell = { chat, address: null, lines: 0, since: Date.now() };
    this.setLine("");
    cx.notify();
    cx.spawn(async (cx) => {
      try {
        // cosmic finds the chat's shell, or starts one in its folder (doc/guides/herdr-contract.md, shell).
        const r = await exec(this.program(on), ["agent", "herdr", "shell", on ? chat.slice(on.length + 1) : chat], { on });
        const out = JSON.parse(r.stdout || "{}");
        if (!out.shell) throw new Error(out.error ?? (r.stderr || "no shell").trim());
        if (this.shell?.chat !== chat) return;
        this.shell.address = on ? `${on}/${out.shell}` : out.shell;
        this.placeShell();
        this.handle.focus();
      } catch (e) {
        if (this.shell?.chat === chat) this.shell = null;
        this.note = `cosmic could not start the shell: ${e.message ?? e}`;
      }
      cx.notify();
    });
  },
  shellOff(cx) {
    if (this.shell?.window) closeOverlay(this.shell.window);
    setShared(SHELL_WINDOW, null);
    this.shell = null;
    this.focusLine();
    cx.notify();
  },
  // Where the shell stands: the line's box, grown up to the top of the column (window-relative px).
  shellRect() {
    const w = Math.min(MEASURE, this.size.w - 2 * this.side());
    const left = Math.round((this.size.w - w) / 2 - this.hang());
    // The box's bottom: above the line under it (FOOT_LINE), the gap over it and the bar's padding.
    // As wide as the box, which hangs out as much on each side.
    return { left, top: 24, width: w + 2 * this.hang(), bottom: this.size.h - 14 - FOOT_LINE - 6 };
  },
  // The shell's terminal in a window over the box: a mod cannot hold a terminal, a window's layout can. It has no
  // bar to drag it by, so it stays where it is put.
  placeShell() {
    const sh = this.shell;
    if (!sh?.address || this.size.w === 0) return;
    const r = this.shellRect();
    const at = { x: r.left + SHELL_INSET, y: r.top + SHELL_INSET };
    const width = r.width - 2 * SHELL_INSET, height = r.bottom - r.top - 2 * SHELL_INSET;
    const key = `cosmic-shell:${at.x},${at.y},${width},${height}`;
    if (sh.window && sh.key === key) return;
    const id = openOverlay({ kind: "window", key, frame: "none", at, width, height,
      layout: { id: "cosmic-shell", type: "column", children: [{ id: "cosmic-shell-terminal", type: "block",
        content: { terminal: sh.address } }] } });
    if (sh.window && sh.window !== id) closeOverlay(sh.window);
    sh.window = id;
    sh.key = key;
    setShared(SHELL_WINDOW, id);
  },
  // Whether herdr's agent `a` is a chat cosmic writes a view of: it reports the layout's app, or a view was read.
  mine(a) {
    return (!!this.app && a.app === this.app) || !!this.views[a.address];
  },
  // The program that answers the contract's commands (`agent herdr wait` and the rest) on machine `on`: the layout's,
  // by its path here; on another machine, by its name, as that machine's PATH finds it.
  program(on) {
    const p = this.argv?.[0] ?? "";
    return on ? baseName(p) : p;
  },
  // Where image() finds the picture of `file`, an image of the chat on screen: the view's asset, for a chat on this
  // machine; for one on another, a copy here that cosmic fetches once (`cosmic agent herdr fetch`), null till then.
  asset(file) {
    const on = machineOf(this.target() ?? "");
    if (!on || !file?.path) return file?.asset ?? null;
    const key = `${on}:${file.path}`;
    if (this.fetched[key] === undefined) { this.fetched[key] = null; this.toFetch.add(key); }
    return this.fetched[key] || null;
  },
  // Fetches the images asset() asked for (a draw cannot wait for them), and draws again as each comes.
  fetchAssets(cx) {
    for (const key of this.toFetch) {
      this.toFetch.delete(key);
      const on = key.slice(0, key.indexOf(":"));
      const path = key.slice(on.length + 1);
      cx.spawn(async (cx) => {
        try {
          const r = await exec(this.program(null), ["agent", "herdr", "fetch", "--on", on, path], { timeout: 80000 });
          this.fetched[key] = JSON.parse(r.stdout || "{}").asset ?? "";
        } catch (_e) {
          this.fetched[key] = "";
        }
        cx.notify();
      });
    }
  },
  // The chats cosmic writes views of, in herdr's agent order.
  chats() {
    return agents().filter((a) => this.mine(a));
  },
  // The space this is in: the shown chat's, else the one herdr has active.
  space() {
    const id = agents().find((a) => a.address === this.target())?.space;
    return spaces().find((sp) => sp.id === id) ?? spaces().find((sp) => sp.active) ?? spaces()[0];
  },
  // What /go picks from (Will): the agents of this space only, in the lists' order, those of settled tabs last;
  // a row each as /agents makes them ({name, about, status, open}).
  goRows() {
    // Kept a moment: the line under the box and the picker both ask on each draw, and each row asks herdr for its
    // terminals, which a space of many tabs makes slow.
    const now = Date.now();
    if (this.goKept && now - this.goKept.at < 500) return this.goKept.rows;
    const tabs = this.space()?.tabs ?? [];
    // In the lists' order (Will), so /go N is the Nth row /agents shows; settled tabs last.
    const rows = [...ordered(tabs.filter((tab) => !tab.settled).flatMap((tab) => this.agentRows(tab))),
      ...ordered(tabs.filter((tab) => tab.settled).flatMap((tab) => this.agentRows(tab)))];
    this.goKept = { at: now, rows };
    return rows;
  },
  // This space's agents in tab order, settled tabs last: what /agent N counts.
  numbered() {
    // Kept a moment, as goRows is: each draw asks.
    const now = Date.now();
    if (this.numberedKept && now - this.numberedKept.at < 500) return this.numberedKept.rows;
    const tabs = this.space()?.tabs ?? [];
    const rows = [...tabs.filter((tab) => !tab.settled), ...tabs.filter((tab) => tab.settled)].flatMap((tab) => this.agentRows(tab));
    this.numberedKept = { at: now, rows };
    return rows;
  },
  // The chat shown: the agent herdr shows (agent.focus, agent.next), where it is cosmic's; else the first chat.
  target() {
    const chats = this.chats();
    const shown = focused()?.agent;
    // Else a chat of the space herdr shows (after /space), else the first.
    const active = spaces().find((sp) => sp.active)?.id;
    return chats.find((a) => a.address === shown)?.address ?? chats.find((a) => a.space === active)?.address ??
      chats[0]?.address ?? null;
  },
  // A chat's title: its view's, else (its view not read yet, as after a restart) the name herdr shows for its tab,
  // which the mod keeps as the chat's title.
  title(agent) {
    const tab = spaces().flatMap((sp) => sp.tabs).find((x) => x.id === agent.tab);
    return this.views[agent.address]?.title ?? (tab?.named ? tab.name : null) ?? "New chat";
  },
  async send(text, cx) {
    const terminal = this.target();
    if (!terminal) return this.start(text, cx);
    // A chat that asks (bridge mode) reports blocked, which hc send refuses to type into lest it answer a dialog on
    // the screen; a cosmic chat has no screen dialog, and what is typed is its answer.
    const sent = this.attached(terminal, text);
    // Refused (its files or comments are another chat's): what was typed goes back into the line.
    if (sent === null) { if (text && !this.line.value()) this.setLine(text); return cx.notify(); }
    // The files go with this prompt at once, so a second Enter while hc sends cannot send them again; a failed send
    // gives them back.
    const files = sent !== text ? this.files : [];
    if (files.length > 0) this.files = [];
    const points = sent !== text ? this.points : [];
    if (points.length > 0) { this.points = []; this.marking = null; }
    // What the person sends, they want to see answered: the log goes to its end, wherever they had scrolled.
    // While the chat asks, a line typed answers it (cosmic says what it does): it is no prompt to show.
    const shown = text.startsWith("/") || this.views[terminal]?.ask ? null : this.pend(terminal, text);
    if (shown) { this.toEnd(); cx.notify(); }
    // One hc send at a time to a terminal, in the order given: an Esc right after Enter types /stop after the prompt.
    const before = this.sends[terminal] ?? Promise.resolve();
    let done = () => {};
    const mine = new Promise((resolve) => { done = resolve; });
    this.sends[terminal] = mine;
    await before;
    const r = await hc(["send", "--force", terminal, sent]).catch((e) => ({ code: 1, stderr: String(e), stdout: "" }));
    done();
    if (this.sends[terminal] === mine) delete this.sends[terminal];
    if (shown) shown.sent = Date.now();
    this.note = r.code === 0 ? "" : (r.stderr || r.stdout || "the send failed").trim();
    if (r.code !== 0 && shown) {
      // It never went: its words come back to the line, where nothing else was typed meanwhile.
      this.pending = this.pending.filter((p) => p !== shown);
      if (!this.typed) this.setLine(text.replace(/\n$/, ""));
    }
    if (r.code !== 0 && files.length > 0) this.files = [...files, ...this.files];
    if (r.code !== 0 && points.length > 0) this.renumber([...points, ...this.points]);
    cx.notify();
  },
  // `text` with the files to attach as `[attach /path]` lines before it: cosmic reads each where the chat runs
  // (Attach.expand), so only paths go, never bytes. Null, with a note, where the chat cannot read them: the picker and
  // a drop give this machine's paths, and a chat on another machine reads its own.
  attached(terminal, text) {
    // A function (an ask's /allow) takes no files: they wait for the next prompt.
    if ((this.files.length === 0 && this.points.length === 0) || text.startsWith("/")) return text;
    // Files go to the chat they were attached for (cosmic sent them to its machine); another chat on another
    // machine cannot read them.
    if (this.files.length > 0 && this.filesFor !== terminal && (machineOf(this.filesFor ?? "") || machineOf(terminal ?? ""))) {
      this.note = "these files were attached for another chat: take them off and attach them again";
      return null;
    }
    // Comments are on one chat's words and files: they go to that chat alone.
    if (!this.pointsHere()) { this.note = OTHER_CHATS; return null; }
    return this.files.map((f) => `[attach ${sentPath(f)}]\n`).join("") + pointLines(this.points) + text;
  },
  // Adds `paths` (absolute, from the picker or a drop) to the files the next prompt attaches, for the chat on
  // screen. cosmic copies each first (`cosmic agent herdr attach --to`) where that chat can read it: into its data
  // folder, held in its sandbox or not, and on its machine where that is another. The chips are this machine's
  // copies; the prompt names each as `paths` gives it (`line`). A file it could not copy for a chat here keeps its
  // own path, and the chat says why it cannot read it.
  attach(paths, cx) {
    const given = (paths ?? []).filter((p) => typeof p === "string" && p.startsWith("/") && !p.includes("\n"));
    if (given.length === 0) return;
    const to = this.mode === "chat" ? this.target() : null;
    if (this.files.length > 0 && this.filesFor !== to) { this.note = "the files attached are another chat's: send or take them off first"; return cx.notify(); }
    this.focusLine();
    cx.spawn(async (cx) => {
      let copies = machineOf(to ?? "") ? [] : given.map((path) => ({ path }));
      try {
        const r = await exec(this.program(null), ["agent", "herdr", "attach", ...(to ? ["--to", to] : []), ...given]);
        const out = r.code === 0 ? JSON.parse(r.stdout) : null;
        const got = out?.files ?? out?.paths?.map((path) => ({ path }));
        if (Array.isArray(got) && got.length === given.length) copies = got.map((f, i) => ({ ...f, line: out.paths?.[i] ?? f.path }));
        else this.note = (r.stderr || "cosmic could not copy the files").trim().split("\n").pop();
      } catch (e) {
        this.note = `cosmic could not copy the files: ${e}`;
      }
      if (copies.length > 0) this.filesFor = to;
      for (const f of copies) if (!this.files.some((had) => had.path === f.path)) this.files.push(f);
      cx.notify();
    });
  },
  // The + glyph: herdr's file picker, several at once.
  pickFiles(cx) {
    cx.spawn(async (cx) => {
      const got = await pickFiles({ prompt: "Attach to the prompt", multiple: true }).catch(() => null);
      if (got) this.attach(got, cx);
    });
  },
  // A new chat in a tab of the space shown, or in a space of its own where none is open.
  // The tab of the chat on screen where it is empty (cosmic says so) and alone in its tab, else null: an empty chat
  // left behind closes, so /go does not fill with chats that never began.
  emptyTab() {
    const terminal = this.target();
    if (!terminal || !this.views[terminal]?.empty) return null;
    const tab = agents().find((a) => a.address === terminal)?.tab;
    if (!tab || agents().filter((a) => a.tab === tab).length !== 1) return null;
    return tab;
  },
  // Does `go` (it shows another chat), then closes the chat left where it was empty.
  leave(go, cx) {
    const empty = this.emptyTab();
    go();
    if (empty && this.target() !== null) run("tab.close", { id: empty, confirmed: true });
    this.refocus(cx);
  },
  // Asks cosmic where folder `path` is (on the space's machine), then calls `then` with it; else says why not.
  folderOf(path, cx, then) {
    const on = spaces().find((sp) => sp.active)?.machine ?? null;
    cx.spawn(async (cx) => {
      try {
        const r = await exec(this.program(on), ["agent", "herdr", "folder", path], { on });
        const out = JSON.parse(r.stdout || "{}");
        // The callback's cx is this one: the caller's is gone by the time cosmic answers.
        if (out.folder) then(out.folder, cx);
        else this.note = out.error ?? (r.stderr || "cosmic could not find the folder").trim();
      } catch (e) {
        this.note = `cosmic could not find the folder: ${e}`;
      }
      cx.notify();
    });
  },
  // The chat on screen is seen now; kept beside the views at most every SEEN_KEEP_MS.
  markSeen(address) {
    if (!address) return;
    const now = Date.now();
    this.seen[address] = now;
    if (!this.dir) return;
    if (this.seenKept && now - this.seenKept < SEEN_KEEP_MS) {
      // Kept again once the wait is over, so the last place read is kept too (a restart starts from it), not only
      // one drawn after another wait.
      if (!this.seenDue) {
        this.seenDue = true;
        this.later?.(SEEN_KEEP_MS - (now - this.seenKept) + 50);
      }
      return;
    }
    this.seenDue = false;
    this.seenKept = now;
    const text = JSON.stringify(this.seen);
    writeTextFile(`${this.dir}/chats.seen`, text, this.seenText).then(() => { this.seenText = text; }).catch(() => {});
    const places = JSON.stringify(this.readTo);
    if (places !== this.placeText) {
      writeTextFile(`${this.dir}/chats.place`, places, this.placeText).then(() => { this.placeText = places; }).catch(() => {});
    }
  },
  // Whether `address` did something since the person last saw it: its last turn ended after, or it works now.
  unseenSince(address, status) {
    const v = this.views[address];
    const last = status === "working" ? Date.now() : v?.done ? v.done * 1000 : null;
    return last !== null && last > (this.seen[address] ?? 0) + 1000;
  },
  // Keeps the spaces' folders beside the views, where the next start of the mod finds them.
  keepFolders() {
    if (!this.dir) return;
    const text = JSON.stringify(this.folders);
    const path = `${this.dir}/spaces.folders`;
    writeTextFile(path, text, this.foldersText).then(() => { this.foldersText = text; }).catch(() => {});
  },
  // herdr focuses the terminal of a chat it shows (agent.focus, tab.new, space.select); the keys come back to the
  // line once it has, and again a moment later where herdr was slow, so typing goes on in the line (Will).
  refocus(cx) {
    cx?.spawn(async (cx) => {
      await cx.sleep(400);
      this.focusLine();
      cx.notify();
      await cx.sleep(600);
      this.focusLine();
      cx.notify();
    });
  },
  // Whether a chat can't start in `folder` (empty: the home folder) on this machine: a cosmic chat refuses a folder
  // that holds where cosmic keeps its files (props.dir, under the home folder), the home folder itself above all.
  holdsCosmic(folder) {
    if (!this.dir) return false;
    const f = (folder ?? "").replace(/\/+$/, "");
    return f === "" || (this.dir + "/").startsWith(f + "/");
  },
  // The folder a new chat of the shown space starts in: its /folder, else where the focused terminal is, else the
  // space's own (empty: the home folder).
  startFolder() {
    const sp = spaces().find((x) => x.active);
    return this.folders[sp?.id ?? ""] ?? focused()?.cwd ?? sp?.folder ?? "";
  },
  start(task, cx, argv, closing) {
    // A chat can't start in the home folder (herdr's first space is there): rather than a chat that dies at once,
    // the line asks where this space's chats start (/folder), then starts this one there.
    if (!spaces().find((x) => x.active)?.machine && this.holdsCosmic(this.startFolder())) {
      const fn = this.functions(this.views[this.target()] ?? null).find((f) => f.act === "folder");
      if (fn) {
        this.after = { task, argv, closing };
        // Behind the question, this space's list (not a chat of another space the screen showed last).
        this.mode = "agents";
        this.begin(fn, [], true, cx);
        this.note = "chats can't start in your home folder: pick a project folder";
        return cx.notify();
      }
    }
    // The words alone show at once, as they will in the chat: the files go as lines cosmic reads and shows as chips.
    const words = task;
    if (this.files.length > 0) {
      // A new chat on another machine has no address yet to send the files to: they go with a prompt to it later.
      if (spaces().find((sp) => sp.active)?.machine) {
        this.note = "files go to a chat on another machine once it has started: send them with its next prompt";
        return cx.notify();
      }
      task = this.attached(null, task ?? "");
      if (task === null) return cx.notify();
      this.files = [];
    }
    let using = argv ?? this.argv;
    if (!using) { this.note = "this layout names nothing to start: run cosmic agent herdr to install it"; return cx.notify(); }
    // On another machine the tool is the one its PATH finds, not this machine's path to it.
    const machine = spaces().find((sp) => sp.active)?.machine;
    if (machine) using = [baseName(using[0]), ...using.slice(1)];
    // A space given a folder (/folder) starts its new chats there; else herdr starts them where the focused one is.
    const folder = this.folders[spaces().find((sp) => sp.active)?.id ?? ""];
    run(focused()?.space ? "tab.new" : "space.new", { argv: using, ...(task ? { task } : {}), ...(folder ? { folder } : {}) });
    const first = words && !words.startsWith("/") ? this.pend(null, words) : null;
    if (first) {
      // Until the new chat shows, the log shows the prompt alone, not the chat it was started from; herdr's watch
      // can take half a second to name a new file, so its first view is read as soon as it is there.
      const from = this.target();
      // herdr may show another of the chats there were while it makes the tab: none of them is the new one.
      const starting = { from, at: first.at, had: new Set(this.chats().map((a) => a.address)) };
      this.startedFrom = starting;
      cx.spawn(async (cx) => {
        let came = false;
        for (let i = 0; i < STARTING_MS / 100 && !came; i++) {
          await cx.sleep(100);
          const t = this.target();
          if (!t || t === from || starting.had.has(t)) continue;
          came = true;
          // The prompt is the new chat's now: its view takes it from there.
          first.terminal = t;
          if (!this.views[t]?.entries?.length) { await this.load(t); cx.notify(); }
        }
        // A later /new has its own; one that never came gives its words back to the line, and says so.
        if (this.startedFrom === starting) this.startedFrom = null;
        if (!came && !this.chats().some((a) => !starting.had.has(a.address))) {
          this.pending = this.pending.filter((p) => p !== first);
          if (!this.typed) this.setLine(words);
          this.note = "the new chat did not start";
        }
        cx.notify();
      });
    }
    // The empty chat it was started from closes once the new one is up.
    if (closing) cx.spawn(async (cx) => { await cx.sleep(600); run("tab.close", { id: closing, confirmed: true }); });
    this.note = "";
    this.toEnd();
    this.refocus(cx);
    cx.notify();
  },
  // Keeps `text`, just sent to `terminal` (null: a chat starting), to draw until a view shows it.
  pend(terminal, text) {
    const words = text.trim();
    if (!words) return null;
    // `sent`: when hc gave it to the terminal (a chat starting: at once); hc waits while the chat reads nothing.
    const p = { terminal, text: words, at: Date.now(), sent: terminal === null ? Date.now() : null };
    this.pending.push(p);
    return p;
  },
  // Drops the prompts sent that `view` of `terminal` now shows (taken or waiting). Each prompt shown answers one
  // sent, oldest first, and only one that came since it was sent: the same words sent twice are two. Their words are
  // compared as letters and digits (the entry's parts drop fences and breaks), the words of a prompt taken with files
  // or comments ending the entry's; a prompt of no letters or digits (emoji) compares as typed.
  shownPending(terminal, view) {
    if (!view) return;
    this.pending = this.pending.filter(fresh);
    const mine = this.pending.filter((p) => this.owns(terminal, p));
    if (mine.length === 0) return;
    const skew = this.skews[terminal] ?? 0;
    const said = (view.entries ?? []).filter((e) => e.kind === "you").map((e) => {
      const text = (e.parts ?? []).map((part) => part.text ?? "").join(" ");
      return { at: e.at ?? 0, words: bare(text), text: text.trim(), used: false };
    });
    const taken = new Set();
    for (const p of mine) {
      const words = bare(p.text);
      const since = Math.floor((p.at + skew) / 1000) - 2;
      const e = said.find((e) => !e.used && e.at >= since &&
        (words ? e.words === words || e.words.endsWith(words) : e.text === p.text));
      if (e) { e.used = true; taken.add(p); }
    }
    if (taken.size > 0) this.pending = this.pending.filter((p) => !taken.has(p));
  },
  // The prompts sent to `terminal` that its view `v` does not show yet; a chat starting shows its own where it has none.
  pendingFor(terminal, v) {
    // A chat's first prompt shows in the log of the chat starting ("starting") until that chat is known, then in it.
    // Never for long: a prompt the chat took but shows otherwise (a function it reads) goes after PENDING_MS.
    return this.pending.filter((p) => fresh(p) && (terminal === "starting" ? p.terminal === null : this.owns(terminal, p)));
  },
  // Whether prompt `p` is `terminal`'s: sent to it, or the first prompt of the chat starting where `terminal` is a
  // chat that was not there when it started (its view may come before the start's poll knows it).
  owns(terminal, p) {
    if (p.terminal !== null) return p.terminal === terminal;
    const s = this.startedFrom;
    return !!s && !!terminal && terminal !== s.from && !s.had.has(terminal);
  },
  // Whether a chat starts while `terminal`, one of the chats there were, shows, with its first prompt sent: the log
  // shows that prompt alone.
  starting(terminal) {
    const s = this.startedFrom;
    return !!s && (s.from === terminal || s.had.has(terminal)) && Date.now() - s.at < STARTING_MS &&
      this.pending.some((p) => p.terminal === null && p.at >= s.at);
  },
  // Stops the shown chat's turn: the chat reads /stop as its stop key (a cosmic chat's terminal reads whole lines,
  // so herdr's own stop key, a lone Esc, would wait for Enter); bridge mode takes it as Esc.
  interrupt(cx) {
    const terminal = this.target();
    const state = this.views[terminal]?.state;
    // Right after Enter the view may not say working yet: a prompt sent and not yet shown is a turn starting.
    const starting = terminal && this.pendingFor(terminal, this.views[terminal]).length > 0;
    if (!(terminal && (state === "working" || state === "blocked" || starting))) return;
    // Stop stops what waits too (the chat drops the prompts typed during the turn): their words come back to the
    // line, to send again or put away, rather than run as a turn of their own the moment this one stops.
    const pend = this.pendingFor(terminal, this.views[terminal]);
    const waiting = (this.views[terminal]?.entries ?? []).filter((e) => e.kind === "you" && e.waiting)
      .map((e) => (e.parts ?? []).filter((p) => p.kind === "text").map((p) => p.text).join("").trim());
    const words = [...waiting, ...pend.map((p) => p.text.trim())].filter((w, i, all) => w && all.indexOf(w) === i);
    if (state === "working" && words.length > 0) {
      this.pending = this.pending.filter((p) => !pend.includes(p));
      if (!this.typed.trim()) this.setLine(words.join("\n"));
    }
    cx.spawn(async (cx) => this.send("/stop", cx));
  },
};
