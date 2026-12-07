// The rows the line offers to pick a chat or a space from ("/agent ", "/space "): herdr's spaces, and the agents of
// the shown space. There is no list page (Will: chat = terminal; herdr's tabs, panes and sidebar hold the chats, the
// line is the palette). An agent is the work, so a tab's agents are a row each (its helpers folded in), and a space a
// row of its tabs. It keeps the sessions services keep and asks the view that holds it (`host`) for the rest:
//   agents(), spaces(): herdr's, as the view asks them once a draw; mine(a): whether agent `a` is a chat cosmic writes
//   a view of; title(a): a chat's title; viewOf(a): its view (null: not read); target(): the chat on screen;
//   program(on): the program that answers the contract's commands on machine `on` ("" where the layout names none);
//   say(note): the line's note; later(ms): draws again then; setLine(text): the line's words; seed(text, cx): the
//   line's words, to type on; refocus(cx): the keys back to the view; start(task, cx, argv, closing),
//   leave(go, cx): as the view does them.

import { terminals, panes, run, exec, checking } from "herdr";

// The statuses' order, most done first, by herdr's status: finished and not looked at, waiting for the next prompt,
// waiting on an answer mid-turn, working, and no status yet (nothing reported, or no agent). One word each (Will).
export const GROUPS = [{ status: "done", name: "Ready" }, { status: "idle", name: "Idle" },
  { status: "blocked", name: "Asking" }, { status: "working", name: "Working" },
  { status: null, name: "New" }];
// How often "/agent " asks cosmic again for the sessions services keep (cosmic agent herdr sessions).
export const KEPT_EVERY_MS = 15000;
// How long rows asked for on each draw are kept: the line under the box and the picker both ask, and each row asks
// herdr for its terminals, which a space of many tabs makes slow.
const KEEP_MS = 500;

// The rows' order (Will): grouped by status as GROUPS lists them, and in a group by when last active, newest first
// (a working row is active now, so it goes first).
const lastActive = (r) => r.done ?? (r.status === "working" ? Date.now() : r.since ?? 0);
const ordered = (rows) => [...GROUPS.map((g) => g.status), undefined].flatMap((status) => rows
  .filter((r) => status === undefined ? !GROUPS.some((g) => g.status === r.status) : r.status === status)
  .sort((x, y) => lastActive(y) - lastActive(x)));
// The one of `xs` that began last (its `since`), or null.
const latest = (xs) => xs.reduce((x, y) => ((y.since ?? 0) > (x?.since ?? 0) ? y : x), null);
// The last name of folder `cwd`, "~" for none.
const folderName = (cwd) => (cwd ?? "").replace(/\/+$/, "").split("/").pop() || "~";

export class Lists {
  constructor(host) {
    this.host = host;
    this.kept = []; // the sessions services keep, as cosmic last said ([`fetchKept`])
    this.keptOn = null; // the machine and folder they are of: "<machine>|<folder>"
    this.keptAsking = false;
    this.keptWanted = false; // the space changed: ask at the next draw
    this.cache = {}; // name -> {at, rows}: rows kept KEEP_MS
  }

  // `make()`, kept KEEP_MS under `name`.
  cached(name, make) {
    const now = Date.now();
    const kept = this.cache[name];
    if (kept && now - kept.at < KEEP_MS) return kept.rows;
    const rows = make();
    this.cache[name] = { at: now, rows };
    return rows;
  }

  // The space this is in: the shown chat's, else the one herdr has active.
  space() {
    const id = this.host.agents().find((a) => a.address === this.host.target())?.space;
    const spaces = this.host.spaces();
    return spaces.find((sp) => sp.id === id) ?? spaces.find((sp) => sp.active) ?? spaces[0];
  }

  // `space`'s agents, a row each: those of its tabs at work (`open`), and of its settled tabs (`settled`).
  agentsOf(space) {
    const tabs = space?.tabs ?? [];
    return { open: tabs.filter((tab) => !tab.settled).flatMap((tab) => this.agentRows(tab)),
      settled: tabs.filter((tab) => tab.settled).flatMap((tab) => this.agentRows(tab)) };
  }

  // What "/agent " picks from (Will): the agents of this space only, pinned first, then by status, those of settled
  // tabs after; then the sessions a service keeps that no tab holds ("Not open"). A row each ({name, about, status,
  // open}).
  goRows() {
    return this.cached("go", () => {
      const { open, settled } = this.agentsOf(this.space());
      return [...ordered(open.filter((r) => r.pinned)), ...ordered(open.filter((r) => !r.pinned)), ...ordered(settled),
        ...this.keptRows()];
    });
  }

  // This space's agents in tab order, settled tabs last: what /agent N counts.
  numbered() {
    return this.cached("numbered", () => {
      const { open, settled } = this.agentsOf(this.space());
      return [...open, ...settled];
    });
  }

  // The agent of this space `rest` names, by its number in tab order or its title (all its words); else undefined.
  named(rest) {
    const rows = this.goRows();
    const n = Number(rest);
    const words = rest.toLowerCase();
    return Number.isInteger(n) && n >= 1 ? this.numbered()[n - 1] : rows.find((r) => r.name.toLowerCase().includes(words)) ??
      rows.find((r) => words.split(/\s+/).every((w) => r.name.toLowerCase().includes(w)));
  }

  // The rows of the kept sessions no terminal holds (cosmic's, Claude Code's, a service's): a terminal holds one where
  // its label names it (cosmic.session, which the chat sets once its agent names the session) or its command line
  // resumes it. Read with `cosmic agent herdr sessions` now and then, never in a draw.
  keptRows() {
    const held = new Set();
    for (const x of terminals()) {
      if (x.state === "finished") continue;
      if (x.labels?.["cosmic.session"]) held.add(x.labels["cosmic.session"]);
      const argv = x.argv ?? [];
      for (const flag of ["--resume", "--session"]) {
        const at = argv.indexOf(flag);
        if (at >= 0 && argv[at + 1]) held.add(argv[at + 1]);
      }
    }
    // The sessions the shown space's machine knows for its folder (its cosmic, its service): asked for again when
    // the space changes.
    const space = this.host.spaces().find((sp) => sp.active);
    const on = space?.machine ?? null;
    const where = `${on ?? ""}|${space?.folder ?? ""}`;
    if (this.keptOn !== where) { this.kept = []; this.keptOn = where; this.keptWanted = true; this.host.later(0); }
    return this.kept.filter((k) => !held.has(k.id)).map((k) => ({ key: `kept:${on ?? ""}:${k.kind}:${k.id}`,
      name: k.title || "Untitled", about: `${k.kind} · ${k.state}`, status: null, since: k.at, done: k.at,
      unseen: false, agents: [], active: false, open: { argv: k.argv } }));
  }

  // Asks cosmic on the shown space's machine for the sessions services keep (`cosmic agent herdr sessions`), one
  // ask at a time; the list draws again with them. Their argv is that machine's, as a new tab there starts it. A
  // kind that could not say shows in the line's note.
  fetchKept(cx) {
    if (this.keptAsking || !this.host.program(null) || checking()) return;
    this.keptAsking = true;
    const space = this.host.spaces().find((sp) => sp.active);
    const on = space?.machine ?? null;
    // The space's folder: cosmic's and Claude Code's sessions are kept by the folder they began in.
    const folder = space?.folder ? ["--folder", space.folder] : [];
    cx.spawn(async (cx) => {
      try {
        const r = await exec(this.host.program(on), ["agent", "herdr", "sessions", ...folder], { on, timeout: 20000 });
        const out = JSON.parse(r.stdout || "{}");
        // An answer for a machine no longer shown is dropped.
        const now = this.host.spaces().find((sp) => sp.active);
        const where = `${on ?? ""}|${space?.folder ?? ""}`;
        if (`${now?.machine ?? ""}|${now?.folder ?? ""}` === where) { this.kept = out.sessions ?? []; this.keptOn = where; }
        const trouble = (out.errors ?? [])[0];
        if (trouble) this.host.say(`${trouble.kind} sessions: ${trouble.error}`);
      } catch (e) {
        console.log(`cosmic: sessions: ${e}`);
      } finally {
        this.keptAsking = false;
        this.cache = {};
        cx.notify();
      }
    });
  }

  // Asks for the kept sessions where the space changed since the last draw.
  fetchKeptIfWanted(cx) {
    if (!this.keptWanted) return;
    this.keptWanted = false;
    this.fetchKept(cx);
  }

  // The agents of `tab` a row stands for: helpers (a terminal another started) stay folded into their agent.
  // `all`: herdr's terminals.
  heads(tab, all = terminals()) {
    const helped = new Set(all.filter((x) => x.parent).map((x) => x.address));
    return this.host.agents().filter((a) => a.tab === tab.id && !helped.has(a.address));
  }

  // A tab's one row: its name (else its agents' names), how long it has been in its status, and what its latest
  // agent works on: a cosmic chat's last prompt (the view's `about`), another agent's title.
  tabRow(tab, only) {
    const h = this.host;
    const all = terminals();
    const mine = only ? [only] : this.heads(tab, all);
    const pane = panes().find((p) => p.tab === tab.id && p.terminal);
    const named = (a) => h.mine(a) ? h.title(a) : a.pane_name ?? a.program?.name ?? a.title;
    // When a terminal last changed: its status, else when it ended or began (herdr's own times start only at the
    // app's start, or at an agent's first report).
    const changed = (address) => {
      const x = all.find((y) => y.address === address);
      return x ? x.status_ms ?? x.finished_ms ?? x.created_ms ?? null : null;
    };
    const lead = latest(mine);
    const about = (a) => h.mine(a) ? h.viewOf(a)?.about ?? "" :
      a.title && a.title !== named(a) ? a.title : a.program?.name ?? "";
    // An agent's own name first (a cosmic chat's title): a tab's name may lag behind it, or be another's.
    const name = mine.length === 1 && h.mine(mine[0]) ? named(mine[0]) : tab.named && !only ? tab.name : mine.length > 0 ? mine.map(named).join(" / ") : pane?.program?.name ?? tab.name;
    // The time the list shows (Will): since the last action finished. A cosmic chat writes when its last turn ended
    // (view.done); another agent's is herdr's, when its status last changed. Working, it is "now" (null).
    const status = (only ? only.status : null) ?? tab.status ?? null;
    const doneOf = (a) => h.mine(a) && h.viewOf(a)?.done ? h.viewOf(a).done * 1000 : null;
    const done = status === "working" ? null : (lead ? doneOf(lead) : null) ??
      (lead ? lead.since ?? changed(lead.address) : tab.changed_at ?? changed(pane?.terminal)) ?? null;
    const since = tab.status === "working" ? tab.working_since ?? lead?.since :
      lead ? lead.since ?? changed(lead.address) : tab.changed_at ?? changed(pane?.terminal);
    const open = mine.length === 1 && h.mine(mine[0]) ? { tab: tab.id, agent: mine[0].address } :
      mine.length === 1 ? { tab: tab.id, terminal: mine[0].address } :
      mine.length === 0 ? { tab: tab.id, terminal: pane?.terminal ?? null } : { tab: tab.id };
    // Unseen: herdr's "done", which every client shares (herdr.seen).
    const unseen = mine.some((a) => h.mine(a) && ((only ? only.status : null) ?? a.status ?? status) === "done");
    const pinned = mine.some((a) => a.pinned);
    return { key: tab.id, name, status, since: since ?? null, done, unseen, pinned, agents: mine.map((a) => a.address),
      active: mine.some((a) => a.address === h.target()), open,
      about: lead ? about(lead) : [pane?.program?.name, folderName(pane?.cwd)].filter(Boolean).join(" / ") };
  }

  // Each space's row: grouped by its most done tab, its line that of its latest tab.
  spaceRows() {
    return this.host.spaces().map((sp) => {
      const tabs = sp.tabs.filter((tab) => !tab.settled).map((tab) => this.tabRow(tab));
      const last = latest(tabs);
      const status = GROUPS.find((g) => tabs.some((r) => r.status === g.status))?.status ?? null;
      const working = tabs.some((r) => r.status === "working");
      const done = working ? null : tabs.reduce((x, y) => Math.max(x, y.done ?? 0), 0) || null;
      return { key: sp.id, name: sp.name, status, active: sp.active, since: last?.since ?? null, done,
        unseen: tabs.some((r) => r.unseen),
        about: last?.about || last?.name || "", agents: [], open: { space: sp.id } };
    });
  }

  // A tab's agents, a row each, as tabRow makes them.
  agentRows(tab) {
    const mine = this.heads(tab);
    if (mine.length <= 1) return mine.length === 1 ? [this.tabRow(tab)] : [];
    return mine.map((a) => ({ ...this.tabRow(tab, a), key: a.address }));
  }

  // The space `rest` names (all of its name, else a part): its latest chat shows; a space with none offers its
  // agents in the line.
  goSpace(rest, cx) {
    const words = rest.toLowerCase();
    const rows = this.spaceRows();
    const chosen = rows.find((r) => r.name.toLowerCase() === words) ?? rows.find((r) => r.name.toLowerCase().includes(words));
    if (!chosen) { this.host.say(`no space ${rest}: /space new makes one`); return; }
    const space = this.host.spaces().find((sp) => sp.id === chosen.key);
    const last = latest(this.agentsOf(space).open.filter((r) => r.open.agent));
    run("space.select", { id: chosen.key });
    this.cache = {};
    if (last) {
      run("agent.focus", { terminal: last.open.agent });
      this.host.refocus(cx);
    } else this.host.seed("/agent ", cx);
  }

  // A row picked: a space shows (goSpace); a tab with a cosmic chat shows the chat; a session no tab holds opens in a
  // new tab; another tab is peeked at.
  openRow(row, cx) {
    const h = this.host;
    if (!row) return;
    h.setLine("");
    if (row.open.space) {
      this.goSpace(row.name, cx);
    } else if (row.open.argv) {
      h.start("", cx, row.open.argv, null);
    } else if (row.open.agent) {
      h.leave(() => run("agent.focus", { terminal: row.open.agent }), cx);
    } else if (row.open.terminal) {
      run("terminal.peek", { terminal: row.open.terminal });
    } else {
      run("tab.select", { id: row.open.tab });
    }
    cx.notify();
  }
}
