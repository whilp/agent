// The lists the line shows: /agents, /spaces and the /go picker, their rows, and what picking a row does.

import { div, v_flex, h_flex, panes, run, commands, settings, terminals, setAgentOrder, themes, knownAgents, agents,
  spaces, focused, MONO, PAD, RADIUS, SHADE, MOST_ROWS, slug, GROUPS, ordered, LIST_PAGE, short, TIME_COL, DOT_COL,
  capped, clause, foldMark, slashed, clear } from "./base.js";

export const Lists = {
  // Shows `mode`: "chat", "agents" (of the shown space) or "spaces". The line stays, and in a list filters it.
  show(mode, cx) {
    if (this.shell) this.shellOff(cx);
    // Leaving the chat for a list: coming back opens it anew (its rule, its window), as another chat would.
    if (mode !== "chat") this.shown = {};
    this.mode = mode;
    this.at = Math.max(0, mode === "chat" ? 0 : this.listRows().findIndex((r) => r.active));
    this.focusLine();
    cx.notify();
  },
  // The list shown, filtered by what is typed (not a function): for "spaces", each space (grouped by its most done
  // tab, its line that of its latest tab); for "agents", each agent of
  // the shown space (a piece of work), its agents folded into its one row. Rows come in groups by herdr's status,
  // most done first (GROUPS), each under a heading; settled tabs fold at the end.
  // A row: {key, name, about (the line under it), since (ms), agents (addresses), active, open: what Enter does},
  // or a heading {key, heading, name, fold?: the key it folds}.
  listRows() {
    const words = this.typed.startsWith("/") || this.form ? "" : this.typed.trim().toLowerCase();
    const space = spaces().find((sp) => sp.active) ?? spaces()[0];
    let rows = [];
    let settled = [];
    if (this.mode === "spaces") {
      rows = this.spaceRows();
    } else if (this.mode === "agents") {
      // One row per agent (Will): herdr's tabs and panes are layout, an agent is the work. A tab with no agent (a
      // shell) is herdr's tab bar's to show; a settled tab's agents fold at the end.
      const tabs = space?.tabs ?? [];
      const rowsOf = (tab) => this.agentRows(tab);
      rows = tabs.filter((tab) => !tab.settled).flatMap(rowsOf);
      settled = tabs.filter((tab) => tab.settled).flatMap(rowsOf);
    }
    const match = (r) => !words || [r.name, r.about].join(" ").toLowerCase().includes(words);
    const out = [];
    // Lists hold what is there, no "New" rows (Will): /agent new and /space new start one, from the palette.
    // Each group (Will): "Name / count" and its fold mark, which folds or unfolds it; open, it shows LIST_PAGE rows,
    // then a row that shows LIST_PAGE more. Settled tabs start folded. Typing to filter shows every match.
    const group = (key, name, these, open) => {
      if (these.length === 0) return;
      const unfolded = !!words || (this.open[key] ?? open);
      out.push({ key, heading: true, name, count: these.length, fold: key, unfolded });
      if (!unfolded) return;
      const most = words ? these.length : this.paged[key] ?? LIST_PAGE;
      out.push(...these.slice(0, most));
      const left = these.length - most;
      // Then the page's toggle (Will): "Show N more ▸", and once more than a page shows and none is left, "Show less ▾".
      if (left > 0) out.push({ key: `more:${key}`, more: key, name: `Show ${Math.min(left, LIST_PAGE)} more`, agents: [] });
      else if (most > LIST_PAGE) out.push({ key: `more:${key}`, more: key, less: true, name: "Show less", agents: [] });
    };
    for (const g of GROUPS) group(`group:${g.status}`, g.name, ordered(rows.filter((r) => r.status === g.status && match(r))), true);
    group(`settled:${space?.id}`, "Settled", ordered(settled.filter(match)), false);
    return out;
  },
  // A tab's one row: its name (else its agents' names), how long it has been in its status, and what its latest
  // agent works on: a cosmic chat's last prompt (the view's `about`), another agent's title.
  tabRow(tab, only) {
    const all = terminals();
    const helped = new Set(all.filter((x) => x.parent).map((x) => x.address));
    const mine = only ? [only] : agents().filter((a) => a.tab === tab.id && !helped.has(a.address));
    const pane = panes().find((p) => p.tab === tab.id && p.terminal);
    const named = (a) => this.mine(a) ? this.title(a) : a.pane_name ?? a.program?.name ?? a.title;
    // When a terminal last changed: its status, else when it ended or began (herdr's own times start only at the
    // app's start, or at an agent's first report).
    const changed = (address) => {
      const x = all.find((y) => y.address === address);
      return x ? x.status_ms ?? x.finished_ms ?? x.created_ms ?? null : null;
    };
    const lead = mine.reduce((x, y) => ((y.since ?? 0) > (x?.since ?? 0) ? y : x), null);
    const about = (a) => this.mine(a) ? this.views[a.address]?.about ?? "" :
      a.title && a.title !== named(a) ? a.title : a.program?.name ?? "";
    const folder = (cwd) => (cwd ?? "").replace(/\/+$/, "").split("/").pop() || "~";
    // An agent's own name first (a cosmic chat's title): a tab's name may lag behind it, or be another's.
    const name = mine.length === 1 && this.mine(mine[0]) ? named(mine[0]) : tab.named && !only ? tab.name : mine.length > 0 ? mine.map(named).join(" / ") : pane?.program?.name ?? tab.name;
    // The time the list shows (Will): since the last action finished. A cosmic chat writes when its last turn ended
    // (view.done); another agent's is herdr's, when its status last changed. Working, it is "now" (null).
    const status = (only ? only.status : null) ?? tab.status ?? null;
    const doneOf = (a) => this.mine(a) && this.views[a.address]?.done ? this.views[a.address].done * 1000 : null;
    const done = status === "working" ? null : (lead ? doneOf(lead) : null) ??
      (lead ? lead.since ?? changed(lead.address) : tab.changed_at ?? changed(pane?.terminal)) ?? null;
    const since = tab.status === "working" ? tab.working_since ?? lead?.since :
      lead ? lead.since ?? changed(lead.address) : tab.changed_at ?? changed(pane?.terminal);
    const open = mine.length === 1 && this.mine(mine[0]) ? { tab: tab.id, agent: mine[0].address } :
      mine.length === 1 ? { tab: tab.id, terminal: mine[0].address } :
      mine.length === 0 ? { tab: tab.id, terminal: pane?.terminal ?? null } : { tab: tab.id };
    const unseen = mine.some((a) => this.mine(a) && this.unseenSince(a.address, (only ? only.status : null) ?? a.status ?? status));
    return { key: tab.id, name, status, since: since ?? null, done, unseen, agents: mine.map((a) => a.address),
      active: mine.some((a) => a.address === this.target()), open,
      about: lead ? about(lead) : [pane?.program?.name, folder(pane?.cwd)].filter(Boolean).join(" / ") };
  },
  // Each space's row: grouped by its most done tab, its line that of its latest tab.
  spaceRows() {
    return spaces().map((sp) => {
      const tabs = sp.tabs.filter((tab) => !tab.settled).map((tab) => this.tabRow(tab));
      const latest = tabs.reduce((x, y) => ((y.since ?? 0) > (x?.since ?? 0) ? y : x), null);
      const status = GROUPS.find((g) => tabs.some((r) => r.status === g.status))?.status ?? null;
      const working = tabs.some((r) => r.status === "working");
      const done = working ? null : tabs.reduce((x, y) => Math.max(x, y.done ?? 0), 0) || null;
      return { key: sp.id, name: sp.name, status, active: sp.active, since: latest?.since ?? null, done,
        unseen: tabs.some((r) => r.unseen),
        about: latest?.about || latest?.name || "", agents: [], open: { space: sp.id } };
    });
  },
  // A tab's agents, a row each, as tabRow makes them: helpers stay folded into the agent that started them.
  agentRows(tab) {
    const helped = new Set(terminals().filter((x) => x.parent).map((x) => x.address));
    const mine = agents().filter((a) => a.tab === tab.id && !helped.has(a.address));
    if (mine.length <= 1) return mine.length === 1 ? [this.tabRow(tab)] : [];
    return mine.map((a) => ({ ...this.tabRow(tab, a), key: a.address }));
  },
  // Names each tab that holds one cosmic chat after the chat, as herdr's own tab bar and sidebar show it. A name
  // that is not a chat's title is the person's, and stays. A tab named after a chat that now holds more agents
  // goes back to herdr's own name.
  nameTabs() {
    const all = agents();
    const titled = (a) => {
      const title = this.mine(a) ? this.views[a.address]?.title : null;
      return title && title !== "New chat" && title !== "new" && !title.startsWith("#") ? title : null;
    };
    for (const tab of spaces().flatMap((sp) => sp.tabs)) {
      const mine = all.filter((a) => a.tab === tab.id);
      const titles = mine.map(titled).filter(Boolean);
      // A name the mod gave (a title the chat had before it was named) is ours too.
      const ours = !tab.named || titles.includes(tab.name) || this.renamed[tab.id] === tab.name;
      if (!ours) continue;
      const want = mine.length === 1 ? titles[0] ?? null : null;
      const name = want && tab.name !== want ? want : !want && tab.named && mine.length > 1 ? "" : null;
      // Asked once: herdr's state catches up a render or two later.
      if (name === null || this.renamed[tab.id] === name) continue;
      this.renamed[tab.id] = name;
      run("tab.rename", { id: tab.id, name });
    }
  },
  // Folds or unfolds what `row` folds (the settled tabs).
  toggle(row, cx) {
    if (!row?.fold) return;
    this.open[row.fold] = !row.unfolded;
    // The picked row stays the one it was, as rows come and go above or below it.
    const at = this.listRows().findIndex((r) => r.key === this.pickedKey);
    if (at >= 0) this.at = at;
    cx.notify();
  },
  // A list row opened: a space shows its agents; a tab with a cosmic chat shows the chat; another tab is peeked at.
  openRow(row, cx) {
    if (!row) return;
    if (row.heading) return this.toggle(row, cx);
    // "Show N more": the group's next page; the pick stays on the row that took this one's place.
    if (row.more) {
      this.paged[row.more] = row.less ? LIST_PAGE : (this.paged[row.more] ?? LIST_PAGE) + LIST_PAGE;
      return cx.notify();
    }
    this.setLine("");
    if (row.open.space) {
      run("space.select", { id: row.open.space });
      this.show("agents", cx);
      this.refocus(cx);
    } else if (row.open.agent) {
      this.leave(() => run("agent.focus", { terminal: row.open.agent }), cx);
      this.show("chat", cx);
    } else if (row.open.terminal) {
      run("terminal.peek", { terminal: row.open.terminal });
    } else {
      run("tab.select", { id: row.open.tab });
    }
    cx.notify();
  },
  // Runs herdr command `name`: its first argument is `rest`, or all of them where `rest` is a JSON object.
  command(name, rest, cx) {
    const about = commands().find((c) => c.name === name);
    if (!about) {
      this.note = `no command ${name}`;
    } else {
      let args = {};
      if (rest.startsWith("{")) {
        try { args = JSON.parse(rest); } catch (_e) { this.note = "the arguments are not JSON"; cx.notify(); return; }
      } else if (rest && about.args[0]) {
        args = { [about.args[0].name]: rest };
      }
      run(name, args);
      this.note = "";
    }
    cx.notify();
  },
  // The rows "/" offers for what is typed: in a form, the choices of the argument asked; for "/agent ", the
  // functions under it and this space's agents; for "/space ", those and the spaces; a function's argument's choices
  // as its word is typed; else cosmic's functions, then herdr's commands (its palette), whose name or words match.
  rows(view) {
    if (this.form) {
      const a = this.form.fn.args[this.form.at];
      return a?.choices || a?.more ? capped(this.choiceRows(this.form.fn, a, this.typed.trim(), null)) : [];
    }
    const typed = this.typed;
    if (!typed.startsWith("/")) return [];
    const [word, ...more] = typed.split(/\s+/);
    const words = more.join(" ").toLowerCase();
    // The functions whose call the line has started into (/agent n: /agent new).
    const under = typed.includes(" ") ? this.functions(view).filter((f) => f.call.includes(" ") && f.call.startsWith(typed.replace(/\s+/g, " ")) && f.call !== typed.trim()) : [];
    const named = this.named(typed, view);
    // (A space after the call, not the newline Enter leaves in the box as it submits.)
    if (named?.fn.args && (named.rest !== "" || / $/.test(typed))) {
      // An argument's choices as it is typed: /agent new cl lists claude.
      const given = named.rest.split(/\s+/);
      const a = named.fn.args[0];
      if ((named.rest === "" || (given.length === 1 && !/\s$/.test(typed))) && (a?.choices || a?.more)) return capped(this.choiceRows(named.fn, a, given[0], named.fn.call));
      return [];
    }
    if (word === "/agent" && typed.includes(" ") && named?.fn.call === "/agent") {
      // Chats are named by their views: read those not read yet, and draw again once read.
      for (const a of this.chats()) {
        if (this.mine(a) && this.views[a.address] === undefined) {
          this.views[a.address] = null;
          this.load(a.address).then(() => this.later?.(0));
        }
      }
      return [...under, ...this.goRows().map((r, i) => ({ call: `/agent ${i + 1}`, about: r.name, status: r.status,
        go: r.open.agent ?? null, open: r.open, row: r }))
        .filter((r) => !words || r.about.toLowerCase().includes(words) || r.call === `/agent ${words}`)];
    }
    // A function that picks from a list (a theme, a space) lists it as the rest of the line is typed.
    const fn = named?.fn;
    if (fn && (fn.act === "theme" || fn.act === "spaces") && typed.includes(" ")) {
      return capped([...under, ...this.picks(fn.act).filter((r) => !words || r.call.toLowerCase().includes(words) ||
        r.about.toLowerCase().includes(words))]);
    }
    if (under.length > 0) return capped(under);
    if (more.length > 0 && more.some((w) => w)) return [];
    const q = word.slice(1).toLowerCase();
    // Only what can be done now: /stop while a turn runs.
    const busy = view?.state === "working" || view?.state === "blocked" || !!view?.ask;
    const own = this.functions(view).filter((f) => f.call.slice(1).startsWith(q) && (f.act !== "stop" || busy));
    // herdr's commands by a part of their name, or by a word of what they do that starts with 4 letters or more typed.
    const theirs = q.length === 0 ? [] : commands()
      .filter((c) => c.name.startsWith(q) || c.name.split(".").some((part) => part.startsWith(q)) ||
        (q.length >= 4 && c.about.toLowerCase().split(/[^a-z0-9]+/).some((w) => w.startsWith(q))))
      .map((c, i) => ({ call: `/${c.name}`, about: clause(c.about), herdr: c, divider: i === 0 && own.length > 0 }));
    return capped([...own, ...theirs]);
  },
  // The agents herdr's + menu (programs.json) can start, as choices {value, about, argv}: installed ones first, those
  // not installed marked (asked of the shell once, then kept).
  programs() {
    if (!this.known) {
      this.known = [];
      knownAgents().then((list) => { this.known = list; this.later?.(0); }).catch(() => { this.known = null; });
    }
    return [...(this.known ?? [])].sort((a, b) => Number(b.installed) - Number(a.installed))
      .map((p) => ({ value: slug(p.name), name: p.name, argv: p.run, installed: !!p.installed,
        about: `${p.name}${p.installed ? "" : " / not installed"}` }));
  },
  // What /theme and /space pick from, as rows {call, about, act, pick, value}: herdr's themes, the current one
  // marked; the spaces.
  picks(act) {
    if (act === "spaces") {
      // Each space by its name, with what its latest agent works on, as the space list shows them.
      const rows = this.spaceRows();
      return rows.map((r) => ({ call: `/space ${r.name}`, label: r.name, act, pick: true, value: r.key, current: r.active,
        about: r.about, status: r.status }));
    }
    const now = settings()?.theme;
    // herdr shows the theme of the system's lightness: one of the other lightness says when it would show.
    const dark = settings()?.appearance !== "light";
    return themes().map((th) => ({ call: `/theme ${th.name}`, label: th.name, act, pick: true, value: th.name, current: th.name === now,
      about: [th.light ? "light" : "dark", th.name === now ? "in use" : "",
        th.light === dark ? `shows while the system is ${th.light ? "light" : "dark"}` : ""].filter(Boolean).join(" / ") }));
  },
  // The space `rest` names (all of its name, else a part): its latest chat shows; a space with none lists its agents.
  goSpace(rest, cx) {
    const words = rest.toLowerCase();
    const rows = this.spaceRows();
    const chosen = rows.find((r) => r.name.toLowerCase() === words) ?? rows.find((r) => r.name.toLowerCase().includes(words));
    if (!chosen) { this.note = `no space ${rest}: /space new makes one`; return; }
    const tabs = spaces().find((sp) => sp.id === chosen.key)?.tabs ?? [];
    const chats = tabs.filter((tab) => !tab.settled).flatMap((tab) => this.agentRows(tab)).filter((r) => r.open.agent);
    const latest = chats.reduce((x, y) => ((y.since ?? 0) > (x?.since ?? 0) ? y : x), null);
    run("space.select", { id: chosen.key });
    if (latest) {
      run("agent.focus", { terminal: latest.open.agent });
      this.show("chat", cx);
    } else this.show("agents", cx);
    this.goKept = null;
    this.numberedKept = null;
    this.refocus(cx);
  },
  // A function's act on what follows its call: run, rename, close, theme, zoom, settings. False where it is none of
  // those.
  act(fn, rest, cx) {
    const tab = agents().find((a) => a.address === this.target())?.tab ?? focused()?.tab;
    if (fn.act === "new_space") {
      // A space in the folder, its first chat what the layout starts (Will: /space new asks for the folder).
      if (!rest) this.note = "name a folder: /space new ~/src/api";
      else this.folderOf(rest, cx, (folder, cx) => {
        if (this.argv) run("space.new", { folder, argv: this.argv });
        this.mode = "chat";
        this.refocus(cx);
      });
    } else if (fn.act === "folder") {
      // The space picked in /spaces, else the one shown, starts its new chats in the folder from now on.
      const row = this.mode === "spaces" ? this.listRows()[this.at] : null;
      const id = row?.open?.space ?? spaces().find((sp) => sp.active)?.id;
      const name = spaces().find((sp) => sp.id === id)?.name ?? "this space";
      if (!rest) this.note = "name it: /folder and a folder";
      else if (id) this.folderOf(rest, cx, (folder, cx) => {
        if (!spaces().find((sp) => sp.id === id)?.machine && this.holdsCosmic(folder)) {
          this.note = `chats can't start in ${folder}, where cosmic keeps its files: pick a project folder`;
          return;
        }
        this.folders = { ...this.folders, [id]: folder };
        this.keepFolders();
        this.note = this.okNote = `${name}: new chats start in ${folder}`;
        // The chat the line held back (start, in the home folder) starts now, there.
        const after = this.after;
        this.after = null;
        if (after) { this.mode = "chat"; this.start(after.task, cx, after.argv, after.closing); }
      });
    } else if (fn.act === "rename") {
      if (!rest) this.note = "name it: /rename and the name";
      else if (tab) run("tab.rename", { id: tab, name: rest });
    } else if (fn.act === "close") {
      // Closing ends the tab's terminals, which cannot be undone: the line asks OK? first, as an ask does.
      const name = this.views[this.target()]?.title;
      if (tab) this.confirm = { title: name ? `Close “${name}”?` : "Close this tab?", about: "Its terminals end.",
        yes: "Close", run: () => run("tab.close", { id: tab, confirmed: true }) };
    } else if (fn.act === "theme") {
      // herdr keeps a light and a dark theme, and shows the one the system's appearance asks for.
      const light = themes().find((th) => th.name === rest)?.light;
      if (rest) run("app.theme", { name: rest });
      else this.setLine("/theme ");
      if (light !== undefined) this.note = `${rest} is now the ${light ? "light" : "dark"} theme: it shows while the system is ${light ? "light" : "dark"}`;
    } else if (fn.act === "zoom") {
      const command = { in: "app.zoom_in", out: "app.zoom_out", reset: "app.zoom_reset" }[rest];
      if (command) run(command, {});
      else this.note = "/zoom in, out or reset";
    } else if (fn.act === "settings") {
      run("app.settings", {});
    } else if (fn.act === "shell") {
      this.toggleShell(cx);
    } else {
      return false;
    }
    return true;
  },
  // The rows above the line, the one Enter and Tab take marked.
  picker(t, all) {
    if (all.length === 0) return div();
    // MOST_ROWS at a time: the window moves only as far as it must to show the row picked, so Up and Down (Ctrl-P,
    // Ctrl-N) go through every row and wrap at the ends.
    const top = Math.min(Math.max(0, this.rowTop ?? 0, this.pick - MOST_ROWS + 1), this.pick, Math.max(0, all.length - MOST_ROWS));
    this.rowTop = top;
    const rows = all.slice(top, top + MOST_ROWS);
    const hidden = all.length - rows.length;
    // One column for the calls, as wide as the longest shown, so what they do lines up (mono: 0.6 em a letter).
    const longest = Math.max(...rows.map((r) => String(r.label ?? r.call).length));
    const callWidth = Math.max(88, Math.ceil(longest * 0.6 * 14) + 4);
    return v_flex().gap(2).children(rows.flatMap((row, i) => [
      // herdr's own commands follow cosmic's under a rule that names them.
      ...(row.divider ? [h_flex().gap(8).items_center().pt(4).text_size(12).text_color(t.dim)
        .child(div().child("herdr")).child(div().flex_1().h(1).bg(t.input))] : []),
      row.row ? this.listRow(t, row.row, top + i === this.pick, (cx) => this.take(row, cx), `go${top + i}`) :
      h_flex().id(`row-${row.call}`).mx(-PAD).px(PAD).py(4).gap(12).rounded(RADIUS)
      .items_center().text_size(14).when(top + i === this.pick, (el) => el.bg(t.selected)).hover((s) => s.bg(t.hover))
      .on_click((_e, cx) => this.take(row, cx))
      // A pick shows its name alone: the line above says what it picks for.
      .child(div().flex_none().w(callWidth).font_family(MONO).child(row.label ?? row.call))
      .child(div().flex_1().text_color(t.muted).truncate().child(row.about ?? ""))
      // In the lists' words, so a chat's status reads the same everywhere.
      .when(!!row.status, (el) => el.child(div().text_size(12).text_color(t[row.status] ?? t.dim)
        .child(GROUPS.find((g) => g.status === row.status)?.name ?? row.status)))]))
      .when(hidden > 0, (el) => el.child(div().pt(2).text_size(12).text_color(t.dim)
        .child(`${top + 1}–${top + rows.length} of ${all.length}: ↑↓ or keep typing`)));
  },
  // The spaces, or the agents of the shown space, in the column: one row each, its status at the right.
  list(t, cx) {
    // The chats listed are named by their views: read those not read yet.
    for (const a of agents()) {
      if (this.mine(a) && this.views[a.address] === undefined) {
        this.views[a.address] = null;
        cx.spawn(async (cx) => { await this.load(a.address); cx.notify(); });
      }
    }
    const rows = this.listRows();
    this.at = Math.min(this.at, Math.max(0, rows.length - 1));
    // A heading that folds nothing is never the picked row.
    while (rows[this.at]?.heading && !rows[this.at].fold && this.at < rows.length - 1) this.at++;
    this.pickedKey = rows[this.at]?.key;
    // agent.next and agent.prev follow the list, as herdr asks of a mod that lists agents.
    if (this.mode === "agents") setAgentOrder(rows.flatMap((r) => r.agents ?? []));
    // No line above the rows (Will): the line's placeholder says what typing does, the footer where the list is.
    return v_flex().id("list").flex_1().min_h(0).overflow_y_scrollbar().items_center().px(this.side()).pt(SHADE).pb(SHADE)
      .child(this.measure()
        // While the line offers rows of its own (a form, "/"), the pick is there: the list shows none.
        .children(rows.map((row, i) => this.listRow(t, row, i === this.at && !this.form && !this.typed.startsWith("/")))));
  },
  // One list row (Will): how long since its last action finished ("now", "3m"), a tab, the title; under the title,
  // lined up with it, one lighter line of what it works on, cut with an ellipsis. A heading is a small dim line; the
  // settled one folds (▸/▾). `open` is what a click does (the list opens the row; /go's picker takes it), `key` its id.
  listRow(t, row, picked, open = (cx) => this.openRow(row, cx), key = `list-${row.key}`) {
    if (row.heading) {
      // A group's name stands out a little from the rows' dim times (Will): muted, not dim, and 600; then its count
      // and the mark that folds it (Will: "Ready / 6 ▾").
      return h_flex().id(key).mx(-PAD).mt(12).py(4).px(PAD).gap(6).items_center().text_size(12).text_color(t.muted)
        .rounded(RADIUS).cursor_pointer().hover((s) => s.text_color(t.foreground)).when(picked, (e) => e.bg(t.selected))
        .on_click((_e, cx) => this.toggle(row, cx))
        .children(slashed([div().font_weight(600).child(row.name), div().child(String(row.count))]))
        .child(foldMark(t, row.unfolded));
    }
    if (row.more) {
      return h_flex().id(key).mx(-PAD).px(PAD).py(4).pl(PAD + TIME_COL + DOT_COL).gap(6).items_center().rounded(RADIUS)
        .cursor_pointer().text_size(14).text_color(t.dim).hover((s) => s.text_color(t.foreground).bg(t.hover))
        .when(picked, (el) => el.bg(t.selected)).on_click((_e, cx) => open(cx))
        .child(div().child(row.name)).child(foldMark(t, !!row.less));
    }
    // Working, the time is "now", in the working color; else how long ago (blank, never run). Too narrow for the hover's full date.
    const when = row.done ? short(row.done) : row.status === "working" ? "now" : "";
    // Two lines (Will): the time chip and the title on the first; the line under the title
    // starts where the title does.
    return v_flex().id(key).mx(-PAD).px(PAD).py(8).gap(2).rounded(RADIUS).cursor_pointer()
      .when(picked, (el) => el.bg(t.selected)).hover((s) => s.bg(t.hover))
      .on_click((_e, cx) => open(cx))
      .child(h_flex().items_center()
        // The time is a chip (Will), the title's size so the two line up: edged in the accent while the row has
        // activity the person has not seen (since they last had the chat on screen), else bare and dim.
        .child(div().flex_none().w(TIME_COL).flex().justify_end()
          .child(div().px(5).rounded(RADIUS).border(1).text_size(16)
            .border_color(row.unseen ? t.accent : clear(t.accent))
            .text_color(row.unseen ? t.foreground : row.done ? t.dim : t[row.status] ?? t.dim).child(when || " ")))
        .child(div().flex_none().w(DOT_COL))
        .child(div().flex_1().min_w(0).truncate().text_size(16).text_color(t.foreground).child(row.name)))
      .when(!!row.about, (el) => el.child(div().pl(TIME_COL + DOT_COL).truncate().text_size(14).text_color(t.muted)
        .child(row.about)));
  },
  // No chat here, or a new one that has nothing yet: what the line below does, in the middle of the sky.
  // No chat here, or a new one with nothing yet: the log is empty sky ([`word`] spells cosmic in it); the line says
  // how to begin ([`hint`]).
  empty(_t, _view, _cx) {
    return div().flex_1();
  },
};
