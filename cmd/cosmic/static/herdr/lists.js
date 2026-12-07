// The lists: herdr's spaces, and the agents of the shown space, as rows (/space, /agent, /go). herdr's tabs and panes
// are layout; an agent is the work, so a tab's agents are a row each (its helpers folded in), and a space a row of its
// tabs. Rows come in groups by herdr's status, each folding, a page at a time. It keeps the rows' state (the row
// picked, the groups folded, how many rows each shows, the sessions services keep) and asks the view that holds it
// (`host`) for the rest:
//   agents(), spaces(): herdr's, as the view asks them once a draw; mine(a): whether agent `a` is a chat cosmic writes
//   a view of; title(a): a chat's title; viewOf(a): its view (null: not read); target(): the chat on screen;
//   program(on): the program that answers the contract's commands on machine `on` ("" where the layout names none);
//   mode(): "agents", "spaces" or "chat"; words(): what is typed to filter the list ("" for none); say(note): the
//   line's note; later(ms): draws again then; setLine(text): the line's words; refocus(cx): the keys back to the
//   view; start(task, cx, argv, closing), show(mode, cx), leave(go, cx): as the view does them.

import { terminals, panes, run, exec, checking } from "herdr";

// The lists' groups, most done first, by herdr's status: finished and not looked at, waiting for the next prompt,
// waiting on an answer mid-turn, working, and no status yet (nothing reported, or no agent). One word each (Will).
export const GROUPS = [{ status: "done", name: "Ready" }, { status: "idle", name: "Idle" },
  { status: "blocked", name: "Asking" }, { status: "working", name: "Working" },
  { status: null, name: "New" }];
// How often /agent asks cosmic again for the sessions services keep (cosmic agent herdr sessions).
export const KEPT_EVERY_MS = 15000;
// How many rows a list group shows at first, and how many more each "Show more" adds (Will: up to about 5).
const LIST_PAGE = 5;
// How long rows asked for on each draw are kept: the line under the box and the picker both ask, and each row asks
// herdr for its terminals, which a space of many tabs makes slow.
const KEEP_MS = 500;

// The lists' order (Will): grouped by status as GROUPS lists them, and in a group by when last active, newest first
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
    this.at = 0; // the list row Enter opens
    this.pickedKey = null; // that row's key, so it stays picked as rows come and go around it
    this.folds = {}; // a group's key -> whether it shows open (else its own default)
    this.paged = {}; // a group's key -> how many of its rows show (LIST_PAGE more at each "Show more")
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

  // What /go picks from (Will): the agents of this space only, in the lists' order (so /go N is the Nth row /agents
  // shows), those of settled tabs last; a row each as /agents makes them ({name, about, status, open}).
  goRows() {
    return this.cached("go", () => {
      const { open, settled } = this.agentsOf(this.space());
      return [...ordered(open), ...ordered(settled)];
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

  // The list shown, filtered by what is typed: for "spaces", each space (grouped by its most done tab, its line that
  // of its latest tab); for "agents", each agent of the shown space (a piece of work), its agents folded into its one
  // row. Rows come in groups by herdr's status, most done first (GROUPS), each under a heading; settled tabs fold at
  // the end.
  // A row: {key, name, about (the line under it), since (ms), agents (addresses), active, open: what Enter does},
  // or a heading {key, heading, name, fold?: the key it folds}.
  rows() {
    const words = this.host.words();
    const mode = this.host.mode();
    const space = this.host.spaces().find((sp) => sp.active) ?? this.host.spaces()[0];
    let rows = [];
    let settled = [];
    if (mode === "spaces") {
      rows = this.spaceRows();
    } else if (mode === "agents") {
      // One row per agent (Will): herdr's tabs and panes are layout, an agent is the work. A tab with no agent (a
      // shell) is herdr's tab bar's to show; a settled tab's agents fold at the end.
      ({ open: rows, settled } = this.agentsOf(space));
    }
    const match = (r) => !words || [r.name, r.about].join(" ").toLowerCase().includes(words);
    const out = [];
    // Lists hold what is there, no "New" rows (Will): /tab new and /space new start one, from the palette.
    // Each group (Will): "Name / count" and its fold mark, which folds or unfolds it; open, it shows LIST_PAGE rows,
    // then a row that shows LIST_PAGE more. Settled tabs start folded. Typing to filter shows every match.
    const group = (key, name, these, open) => {
      if (these.length === 0) return;
      const unfolded = !!words || (this.folds[key] ?? open);
      out.push({ key, heading: true, name, count: these.length, fold: key, unfolded });
      if (!unfolded) return;
      const most = words ? these.length : this.paged[key] ?? LIST_PAGE;
      out.push(...these.slice(0, most));
      const left = these.length - most;
      // Then the page's toggle (Will): "Show N more ▸", and once more than a page shows and none is left, "Show less ▾".
      if (left > 0) out.push({ key: `more:${key}`, more: key, name: `Show ${Math.min(left, LIST_PAGE)} more`, agents: [] });
      else if (most > LIST_PAGE) out.push({ key: `more:${key}`, more: key, less: true, name: "Show less", agents: [] });
    };
    // Pinned rows first (herdr's pin, terminal.pin: every client shows it), then the rest by status.
    group("group:pinned", "Pinned", ordered(rows.filter((r) => r.pinned && match(r))), true);
    for (const g of GROUPS) group(`group:${g.status}`, g.name, ordered(rows.filter((r) => !r.pinned && r.status === g.status && match(r))), true);
    // Sessions a kind's service keeps that no pane holds (cosmic agent herdr sessions): herdr knows only its panes.
    if (mode === "agents") group("group:kept", "Not open", this.keptRows().filter(match), true);
    group(`settled:${space?.id}`, "Settled", ordered(settled.filter(match)), false);
    return out;
  }

  // The row picked kept in `rows`, the list drawn: a heading that folds nothing is never the picked row.
  pickIn(rows) {
    this.at = Math.min(this.at, Math.max(0, rows.length - 1));
    while (rows[this.at]?.heading && !rows[this.at].fold && this.at < rows.length - 1) this.at++;
    this.pickedKey = rows[this.at]?.key;
  }

  // The pick moved by Up or Down (`key`) through `rows`: headings are passed over, but those that fold.
  step(key, rows) {
    if (rows.length === 0) return;
    const step = key === "down" ? 1 : rows.length - 1;
    let at = this.at;
    for (let i = 0; i < rows.length; i++) {
      at = (at + step) % rows.length;
      if (!rows[at].heading || rows[at].fold) break;
    }
    this.at = at;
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
        if (trouble && this.host.mode() === "agents") this.host.say(`${trouble.kind} sessions: ${trouble.error}`);
      } catch (e) {
        console.log(`cosmic: sessions: ${e}`);
      } finally {
        this.keptAsking = false;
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

  // The space `rest` names (all of its name, else a part): its latest chat shows; a space with none lists its agents.
  goSpace(rest, cx) {
    const words = rest.toLowerCase();
    const rows = this.spaceRows();
    const chosen = rows.find((r) => r.name.toLowerCase() === words) ?? rows.find((r) => r.name.toLowerCase().includes(words));
    if (!chosen) { this.host.say(`no space ${rest}: /space new makes one`); return; }
    const space = this.host.spaces().find((sp) => sp.id === chosen.key);
    const last = latest(this.agentsOf(space).open.filter((r) => r.open.agent));
    run("space.select", { id: chosen.key });
    if (last) {
      run("agent.focus", { terminal: last.open.agent });
      this.host.show("chat", cx);
    } else this.host.show("agents", cx);
    this.cache = {};
    this.host.refocus(cx);
  }

  // Folds or unfolds what `row` folds (a group).
  toggle(row, cx) {
    if (!row?.fold) return;
    this.folds[row.fold] = !row.unfolded;
    // The picked row stays the one it was, as rows come and go above or below it.
    const at = this.rows().findIndex((r) => r.key === this.pickedKey);
    if (at >= 0) this.at = at;
    cx.notify();
  }

  // A list row opened: a space shows its agents; a tab with a cosmic chat shows the chat; another tab is peeked at.
  openRow(row, cx) {
    const h = this.host;
    if (!row) return;
    if (row.heading) return this.toggle(row, cx);
    // "Show N more": the group's next page; the pick stays on the row that took this one's place.
    if (row.more) {
      this.paged[row.more] = row.less ? LIST_PAGE : (this.paged[row.more] ?? LIST_PAGE) + LIST_PAGE;
      return cx.notify();
    }
    h.setLine("");
    if (row.open.space) {
      run("space.select", { id: row.open.space });
      h.show("agents", cx);
      h.refocus(cx);
    } else if (row.open.argv) {
      // A session no pane holds: a new tab resumes it, and the chat shows it.
      h.start("", cx, row.open.argv, null);
      h.show("chat", cx);
    } else if (row.open.agent) {
      h.leave(() => run("agent.focus", { terminal: row.open.agent }), cx);
      h.show("chat", cx);
    } else if (row.open.terminal) {
      run("terminal.peek", { terminal: row.open.terminal });
    } else {
      run("tab.select", { id: row.open.tab });
    }
    cx.notify();
  }
}
