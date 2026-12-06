// The input line: the functions it offers, the forms that ask their args one at a time, answering asks, submitting,
// completion, keys and history.

import { div, props, run, seedOf, TWINKLE, spelled, drift, scattered, spaces, MOST_PLACES, START, slug, WORD_PITCH,
  WORD_SKY, WORD_IN, WORD_FADE, WORD_SHOWS, WORD_SLIDE, WORD_DRIFT, WORD_REVEAL, WORD_DOWN, WORD_APART,
  BOX_CENTER_FROM_FOOT } from "./base.js";

export const Line = {
  // The line's functions: the chat's, then the layout's it lacks (a chat started before the kit was updated).
  functions(view) {
    const own = view?.functions ?? [];
    const layout = props()?.functions;
    const offered = Array.isArray(layout) ? layout : START;
    const all = [...own, ...offered.filter((f) => !own.some((o) => o.call === f.call))];
    // A call before the longer calls that start with it (/agent before /agent new), else in cosmic's order.
    const firstWord = (f) => f.call.split(" ")[0];
    const order = [...new Set(all.map(firstWord))];
    return order.flatMap((w) => all.filter((f) => firstWord(f) === w).sort((a, b) => a.call.length - b.call.length));
  },
  // The function `text` runs and the words after its call: the longest call the text starts with (/agent new
  // before /agent). Null where it names none.
  named(text, view) {
    const t = text.replace(/^\s+/, "");
    let best = null;
    for (const f of this.functions(view)) {
      if ((t === f.call || t.startsWith(`${f.call} `) || t.startsWith(`${f.call}\n`)) && (!best || f.call.length > best.call.length)) best = f;
    }
    return best ? { fn: best, rest: t.slice(best.call.length).trim() } : null;
  },
  // The words `rest` gives `fn`'s arguments, in order: one that is `rest` takes the rest of the line.
  argsOf(fn, rest) {
    const values = [];
    let left = rest.trim();
    for (const a of fn.args ?? []) {
      if (!left) break;
      if (a.rest) { values.push(left); left = ""; break; }
      const m = left.match(/^(\S+)\s*(.*)$/s);
      values.push(m[1]);
      left = m[2];
    }
    return values;
  },
  // Runs `fn` with argument values `given`, else asks for those missing one at a time in the line (Will: the line
  // works as a form). `ask`: ask for every argument after those given, the ones it may go without too (a row taken
  // from the list); else only where one it needs is missing.
  begin(fn, given, ask, cx) {
    const args = fn.args ?? [];
    const missing = args.findIndex((a, i) => a.required && !given[i]);
    if (args.length === 0 || (missing < 0 && (!ask || given.length >= args.length))) {
      this.form = null;
      this.runFn(fn, given.filter(Boolean).join(" "), `${fn.call} ${given.join(" ")}`.trim(), cx);
      return cx.notify();
    }
    this.form = { fn, values: [...given], at: given.length };
    this.setLine("");
    this.focusLine();
    cx.notify();
  },
  // Whether the form asks for a secret now, so the masked box stands in for the line.
  secretAsked() {
    return !!this.form?.fn.args[this.form.at]?.secret;
  },
  // The keys go to the line, or to the masked box while the form asks for a secret.
  focusLine() {
    if (this.secretAsked()) this.secret.focus(); else this.line.focus();
  },
  // The form's answer to the argument it asks (typed, or a choice picked): the next is asked, or after the last the
  // function runs.
  answer(value, cx) {
    const f = this.form;
    const a = f.fn.args[f.at];
    const v = String(value ?? "").trim();
    if (a.required && !v) { this.note = a.ask; return cx.notify(); }
    // A choice it must be one of, unless a frontend may add its own (more) and knows it.
    if (v && a.choices && !a.more && !a.choices.some((c) => c.value === v)) {
      this.note = `${a.name}: one of ${a.choices.map((c) => c.value).join(", ")}`;
      return cx.notify();
    }
    f.values[f.at] = v;
    f.at += 1;
    this.setLine("");
    this.secret.set_value("");
    if (f.at >= f.fn.args.length) {
      this.form = null;
      this.runFn(f.fn, f.values.filter(Boolean).join(" "), `${f.fn.call} ${f.values.join(" ")}`.trim(), cx);
    }
    this.focusLine();
    cx.notify();
  },
  // The choices of `fn`'s argument `a` as rows, those `words` match: cosmic's, then, where it has `more`, herdr's
  // own (/theme: its themes, the one in use marked; else the agents its + menu starts that cosmic does not).
  choiceRows(fn, a, words, call) {
    const own = (a.choices ?? []).map((c) => ({ value: c.value, about: c.about }));
    // herdr's own start of an agent cosmic runs too (its Claude Code beside cosmic's claude) is left out.
    const more = !a.more ? [] : fn.act === "theme"
      ? this.picks("theme").map((r) => ({ value: r.value, about: r.about, current: r.current }))
      : this.programs().filter((p) => !own.some((c) => c.value === p.value || c.about.startsWith(p.name)));
    const w = words.toLowerCase();
    // Programs herdr knows but this machine lacks never show (Will: just omit them).
    more.splice(0, more.length, ...more.filter((p) => p.installed !== false));
    // By the start of its value, or of a word of what it is.
    return [...own, ...more].filter((c) => !w || c.value.toLowerCase().startsWith(w) ||
      c.about.toLowerCase().split(/[^a-z0-9]+/).some((x) => x.startsWith(w)))
      .map((c) => ({ call: call ? `${call} ${c.value}` : c.value, label: c.value, about: c.about, choice: c.value,
        current: !!c.current }));
  },
  // What the line does with what was typed: a function's act where it names one, else it is the chat's.
  submit(cx) {
    const text = this.line.value();
    // Enter on an empty line says yes to what the line asks; anything typed instead puts the question away.
    if (this.confirm) {
      const c = this.confirm;
      this.confirm = null;
      if (!text.trim()) { c.run(); cx.notify(); return; }
    }
    // The line asks for a function's argument (a form): what is typed, or the choice picked, answers it.
    if (this.form) {
      const row = this.rows(this.views[this.target()] ?? null)[this.pick];
      return this.answer(row?.choice ?? text, cx);
    }
    // /splash: the intro again, as cmd-shift-i plays it; for looking at it, so no list or guide names it.
    if (text.trim() === "/splash") {
      this.setLine("");
      this.replays += 1;
      this.replaying = true;
      cx.notify();
      return;
    }
    if (this.mode !== "chat" && !text.startsWith("/")) {
      const row = this.listRows()[this.at];
      if (row) return this.openRow(row, cx);
      // Nothing the filter keeps: the typed words stay as typed (no new line), and the line says why nothing opened.
      this.setLine(text);
      this.note = `nothing here matches "${text.trim()}"`;
      cx.notify();
      return;
    }
    const asking = this.views[this.target()]?.ask;
    if (!text.trim() && asking?.choices?.[0]) {
      cx.spawn(async (cx) => this.send(asking.choices[0].call, cx));
      return;
    }
    if (!text.trim() && this.files.length === 0 && this.points.length === 0) return;
    if (!text.trim()) {
      cx.spawn(async (cx) => this.send("", cx));
      return;
    }
    // Enter on a row the line names only in part takes that row, as a click does.
    const rows = this.rows(this.views[this.target()] ?? null);
    const row = rows[this.pick];
    if (row && !text.includes(" ") && row.call !== text) return this.take(row, cx);
    if (row?.go || row?.pick || row?.choice || (row?.act && row.call !== text.trim())) return this.take(row, cx);
    this.setLine("");
    const herdr = text.match(/^\/([a-z]+\.[a-z_.]+)\s*(.*)$/s);
    if (herdr) return this.command(herdr[1], herdr[2].trim(), cx);
    const view = this.views[this.target()] ?? null;
    const named = this.named(text, view);
    if (named?.fn.args) return this.begin(named.fn, this.argsOf(named.fn, named.rest), false, cx);
    if (named) this.runFn(named.fn, named.rest, text, cx);
    else cx.spawn(async (cx) => this.send(text, cx));
    cx.notify();
  },
  // Runs function `fn` on the words after its call (`rest`); `text` is the whole line, which the chat takes where
  // the function is the chat's own.
  runFn(fn, rest, text, cx) {
    const view = this.views[this.target()] ?? null;
    if (fn.call === "/rename" && this.mode !== "chat") {
      // In a list, /rename names a space (Will): the one picked in the spaces, else the space whose agents show.
      const row = this.mode === "spaces" ? this.listRows()[this.at] : null;
      const id = row?.open?.space ?? spaces().find((sp) => sp.active)?.id;
      if (!rest) this.note = "name it: /rename and the name";
      else if (id) run("space.rename", { id, name: rest });
    } else if (fn.act === "new" && fn.args) {
      // cosmic writes what each agent starts (the chat's own kind first, a chat like it); herdr's + menu the rest.
      const kind = rest.split(/\s+/)[0] ?? "";
      const prompt = rest.slice(kind.length).trim();
      const choice = (fn.args[0].choices ?? []).find((c) => c.value === kind);
      const program = choice ? null : this.programs().find((p) => p.value === kind || p.value === slug(kind));
      if (choice?.reuse && this.emptyTab()) {
        // The chat on screen is empty and of that kind (cosmic says so): it takes the prompt, so empty chats do not
        // pile up.
        if (prompt) cx.spawn(async (cx) => this.send(prompt, cx));
        this.show("chat", cx);
        this.toEnd();
      } else if (choice) {
        this.mode = "chat";
        this.start(prompt, cx, choice.argv, this.emptyTab());
      } else if (program) {
        // A new tab runs it: the chat shows it, and the keys come back to the line.
        this.mode = "chat";
        this.start("", cx, program.argv);
      } else this.note = `no agent ${kind}`;
    } else if (fn.act === "new" && fn.reuse && this.emptyTab()) {
      // An older chat's /new: as above, with its own argv.
      if (rest) cx.spawn(async (cx) => this.send(rest, cx));
      this.toEnd();
    } else if (fn.act === "new") {
      this.mode = "chat";
      this.start(rest, cx, fn.argv, this.emptyTab());
    } else if (fn.act === "help") {
      // A chat whose role is to help, its first prompt the question (or a tour where there is none).
      this.mode = "chat";
      this.start(rest || fn.first, cx, fn.argv, this.emptyTab());
    } else if (fn.act === "agents" && rest) {
      // /agent login, /agent 2: the agent of this space it names, by its title or its number in the list.
      const rows = this.goRows();
      const n = Number(rest);
      const words = rest.toLowerCase();
      const chosen = Number.isInteger(n) && n >= 1 ? this.numbered()[n - 1] : rows.find((r) => r.name.toLowerCase().includes(words)) ??
        rows.find((r) => words.split(/\s+/).every((w) => r.name.toLowerCase().includes(w)));
      if (chosen?.open.agent) { this.leave(() => run("agent.focus", { terminal: chosen.open.agent }), cx); this.show("chat", cx); }
      else if (chosen) this.openRow(chosen, cx);
      else this.note = `no agent here is called ${rest}`;
    } else if (fn.act === "spaces" && rest) {
      this.goSpace(rest, cx);
    } else if (fn.act === "agents" || fn.act === "tabs" || fn.act === "spaces") {
      // "tabs": a chat started before /tabs became /agents.
      this.show(fn.act === "tabs" ? "agents" : fn.act, cx);
    } else if (fn.act === "stop") {
      this.interrupt(cx);
    } else if (this.act(fn, rest, cx)) {
      // done
    } else {
      cx.spawn(async (cx) => this.send(text, cx));
    }
  },
  // Tab: the row picked goes into the line, with a space after where its function takes words.
  complete(cx) {
    const row = this.rows(this.views[this.target()] ?? null)[this.pick];
    if (!row) return;
    if (this.form && row.choice) this.setLine(row.choice);
    else if (row.go || (row.herdr && !row.herdr.args.some((a) => a.required))) this.setLine(row.call);
    else this.setLine(`${row.call} `);
    this.focusLine();
    cx.notify();
  },
  // Up or down ("up", "down") through the rows "/" lists, else through the list shown.
  step(key, rows, list) {
    if (rows.length > 0) {
      this.pick = (this.pick + (key === "down" ? 1 : rows.length - 1)) % rows.length;
    } else if (list && list.length > 0) {
      const step = key === "down" ? 1 : list.length - 1;
      let at = this.at;
      // Headings are passed over, but the one that folds the settled tabs.
      for (let i = 0; i < list.length; i++) {
        at = (at + step) % list.length;
        if (!list[at].heading || list[at].fold) break;
      }
      this.at = at;
    }
  },
  // An edit of the line by a key of cosmic's table (props.line_keys), made as the terminal chat makes it
  // (cosmic agent chat): words end at spaces, and the last kill waits for yank. The line keeps no
  // history: previous-history and next-history move through the rows or the list, as Up and Down do.
  edit(name, cx) {
    if (name === "previous-history" || name === "next-history") {
      const rows = this.rows(this.views[this.target()] ?? null);
      this.step(name === "previous-history" ? "up" : "down", rows, this.mode !== "chat" && rows.length === 0 ? this.listRows() : null);
      cx.notify();
      return;
    }
    const text = this.line.value();
    const space = (c) => /\s/.test(c);
    // Offsets are UTF-16, as JS strings and the input count: a character outside the BMP is two.
    const back = (i) => (i >= 2 && /[\uDC00-\uDFFF]/.test(text[i - 1]) ? i - 2 : Math.max(0, i - 1));
    const fwd = (i) => (i >= text.length ? i : /[\uD800-\uDBFF]/.test(text[i]) ? i + 2 : i + 1);
    const wordBack = (i) => { while (i > 0 && space(text[i - 1])) i--; while (i > 0 && !space(text[i - 1])) i--; return i; };
    const wordFwd = (i) => { while (i < text.length && space(text[i])) i++; while (i < text.length && !space(text[i])) i++; return i; };
    let at = Math.min(this.line.selected_range().end, text.length);
    let value = text;
    const start = text.lastIndexOf("\n", at - 1) + 1;
    const nl = text.indexOf("\n", at);
    const end = nl < 0 ? text.length : nl;
    const cut = (from, to, keep) => {
      if (keep && to > from) this.cut = text.slice(from, to);
      value = text.slice(0, from) + text.slice(to);
      at = from;
    };
    if (name === "forward-char") at = fwd(at);
    else if (name === "backward-char") at = back(at);
    else if (name === "beginning-of-line") at = start;
    else if (name === "end-of-line") at = end;
    else if (name === "forward-word") at = wordFwd(at);
    else if (name === "backward-word") at = wordBack(at);
    else if (name === "delete-char") cut(at, fwd(at), false);
    else if (name === "backward-delete-char") cut(back(at), at, false);
    else if (name === "kill-line") cut(at, end === at && end < text.length ? end + 1 : end, true);
    else if (name === "unix-line-discard") cut(start, at, true);
    else if (name === "unix-word-rubout" || name === "backward-kill-word") cut(wordBack(at), at, true);
    else if (name === "kill-word") cut(at, wordFwd(at), true);
    else if (name === "yank") { value = text.slice(0, at) + this.cut + text.slice(at); at += this.cut.length; }
    else if (name === "transpose-chars") {
      // At the end it swaps the last two, as readline does; else the one before the cursor and the one at it.
      const here = at >= text.length ? back(at) : at;
      const from = back(here), to = fwd(here);
      if (here > 0 && from < here && to > here) {
        value = text.slice(0, from) + text.slice(here, to) + text.slice(from, here) + text.slice(to);
        at = to;
      }
    }
    if (value !== text) { this.line.set_value(value); this.typed = value; }
    this.line.set_selected_range({ start: at, end: at });
    cx.notify();
  },
  // Where the mod is: a chat ("chat:<terminal>") or a list ("agents", "spaces"). Each new place is kept in order,
  // as a browser keeps pages, for back and forward (cmd-[ and cmd-]).
  place(terminal) {
    return this.mode === "chat" ? (terminal ? `chat:${terminal}` : null) : this.mode;
  },
  remember(terminal) {
    const p = this.place(terminal);
    if (!p) return;
    // Back or forward to a chat shows it once herdr has focused it: the places on the way are not kept.
    if (this.going) {
      if (this.going.place !== p && Date.now() - this.going.at < 1500) return;
      this.going = null;
    }
    if (this.places[this.placeAt] === p) return;
    this.places = [...this.places.slice(0, this.placeAt + 1), p].slice(-MOST_PLACES);
    this.placeAt = this.places.length - 1;
  },
  // Back (-1) or forward (1) one place, passing over chats closed since.
  travel(step, cx) {
    const open = (p) => !p.startsWith("chat:") || this.chats().some((a) => `chat:${a.address}` === p);
    let i = this.placeAt + step;
    while (i >= 0 && i < this.places.length && !open(this.places[i])) i += step;
    if (i < 0 || i >= this.places.length) return;
    this.placeAt = i;
    const p = this.places[i];
    this.going = { place: p, at: Date.now() };
    if (p.startsWith("chat:")) {
      const terminal = p.slice("chat:".length);
      if (this.mode !== "chat") this.show("chat", cx);
      if (terminal !== this.target()) this.leave(() => run("agent.focus", { terminal }), cx);
    } else {
      this.show(p, cx);
    }
    cx.notify();
  },
  // Up or Down in the box: through the rows "/" lists or the list shown, else to the line above or below, at the
  // same column where it is long enough.
  upDown(key, cx) {
    const rows = this.rows(this.views[this.target()] ?? null);
    const list = this.mode !== "chat" && rows.length === 0 ? this.listRows() : null;
    if (rows.length > 0 || list) { this.step(key, rows, list); cx.notify(); return; }
    const text = this.line.value();
    const at = Math.min(this.line.selected_range().end, text.length);
    const start = text.lastIndexOf("\n", at - 1) + 1;
    const col = at - start;
    let to = at;
    if (key === "up" && start > 0) {
      const prev = text.lastIndexOf("\n", start - 2) + 1;
      to = Math.min(prev + col, start - 1);
    } else if (key === "down") {
      const nl = text.indexOf("\n", at);
      if (nl >= 0) {
        const next = text.indexOf("\n", nl + 1);
        to = Math.min(nl + 1 + col, next < 0 ? text.length : next);
      }
    }
    this.line.set_selected_range({ start: to, end: to });
    cx.notify();
  },
  setLine(given) {
    // Words put back (a prompt that did not go) come without the newline the box's value ends in, which would
    // keep the box a line taller than its words.
    const text = String(given ?? "").replace(/\n+$/, "");
    this.line.set_value(text);
    // The box leaves its cursor where it was; what is set is typed on from its end.
    this.line.set_selected_range({ start: text.length, end: text.length });
    this.typed = text;
    this.pick = 0;
    this.at = 0;
  },
  // A row taken: a chat is shown; a pick runs its function; a command with nothing to ask runs; else its call waits
  // in the line for the rest.
  take(row, cx) {
    if (row.choice && this.form) {
      return this.answer(row.choice, cx);
    } else if (row.choice) {
      // A choice picked as its word is typed (/agent new cl): the line asks for the rest.
      const named = this.named(row.call, this.views[this.target()] ?? null);
      if (named) return this.begin(named.fn, this.argsOf(named.fn, named.rest), true, cx);
    } else if (row.act && row.args) {
      // A function that takes arguments asks for each in turn.
      return this.begin(row, [], true, cx);
    } else if (row.pick) {
      this.setLine("");
      if (row.act === "spaces") this.goSpace(row.label, cx);
      else this.act({ act: row.act }, row.call.slice(row.call.indexOf(" ") + 1), cx);
    } else if (row.go) {
      this.setLine("");
      this.leave(() => run("agent.focus", { terminal: row.go }), cx);
    } else if (row.open) {
      // Another program's agent in this space: herdr peeks at it, as /agents opens it.
      return this.openRow(row, cx);
    } else if (row.herdr && !row.herdr.args.some((a) => a.required)) {
      this.setLine("");
      run(row.herdr.name, {});
    } else if (row.act && row.word !== "must") {
      // A function that needs no words runs at once, as herdr's own do: Enter on /ag runs /agents.
      this.setLine(row.call);
      return this.submit(cx);
    } else {
      this.setLine(`${row.call} `);
      this.focusLine();
    }
    cx.notify();
  },
  // What the intro is played for: the app's start, once; again each time cmd-shift-i or /splash asks (replays).
  spellKey(_terminal) {
    return `start#${this.replays}`;
  },
  // The app opens in five steps (Will): black; a full sky fades in, quickly; "cosmic", in Plex Mono stars,
  // shows in the middle as the rest of that sky fades; it slides down to where the line's box is; its stars drift
  // apart to the sides, and the box fades in where it stood. Each step is a new target for native transitions, so
  // the mod draws only at the steps. The first key goes straight to the last step, and lands in the line.
  word(t, view, terminal) {
    // Asked for again (cmd-shift-i), it plays over any chat, as though it were empty.
    // Once, when the app starts (Will), over whatever chat shows.
    const empty = this.mode === "chat" && (!this.spelled || !!this.replaying);
    const key = this.spellKey(terminal);
    const now = Date.now();
    // Once per empty chat.
    if (this.spell?.key !== key) {
      this.spell = empty ? { key, at: now, leaving: 0 } : null;
      if (this.spell) this.spelled = true;
      if (this.spell) for (const ms of [30, WORD_REVEAL, WORD_DOWN, WORD_APART]) this.later?.(ms + 20);
    }
    if (this.spell && !this.spell.leaving && (this.mode !== "chat" || this.typed || now - this.spell.at >= WORD_APART)) {
      this.spell.leaving = now;
      this.later?.(WORD_DRIFT + 100);
    }
    if (this.spell?.leaving && now - this.spell.leaving > WORD_DRIFT) this.replaying = false;
    if (!this.spell || this.size.w <= 0 || (this.spell.leaving && now - this.spell.leaving > WORD_DRIFT)) return [];
    const since = now - this.spell.at;
    const stage = this.spell.leaving ? "apart" : since < 25 ? "black" : since < WORD_REVEAL ? "sky"
      : since < WORD_DOWN ? "middle" : "down";
    const seed = seedOf(view?.session ?? terminal ?? "cosmic");
    const star = (id, x, y, size, opacity, i) => div().id(id).absolute().left(x - size / 2).top(y - size / 2).size(size)
      .opacity(opacity)
      .child(div().size_full().rounded(size / 2).bg(t.foreground).loop("opacity", { ...TWINKLE[i % TWINKLE.length], to: 1 }));
    // The full sky: in at once, out as the word shows.
    const sky = stage === "apart" || stage === "down" ? [] : scattered(WORD_SKY, this.size.w, this.size.h, seed)
      .map(([x, y, size], i) => star(`sky${key}-${i}`, x, y, size, stage === "sky" ? 0.8 : 0, i)
        .transition("opacity", stage === "sky" ? { duration: WORD_IN, easing: "ease-out" }
          : { duration: WORD_FADE, easing: "ease-in-out" }));
    const { dots, cols, rows } = spelled();
    const pitch = WORD_PITCH;
    const [left, right] = this.column();
    const x0 = (left + right) / 2 - ((cols - 1) * pitch) / 2;
    const half = ((rows - 1) / 2) * pitch;
    // In the middle of the window, then where the line's box is.
    const y0 = stage === "down" || stage === "apart" ? this.size.h - BOX_CENTER_FROM_FOOT - half : this.size.h / 2 - half;
    const word = dots.map(([c, r], i) => {
      const [x, y] = stage === "apart" ? drift(i, this.size.w, this.size.h, this.column(), seed) : [x0 + c * pitch, y0 + r * pitch];
      const shown = stage === "middle" || stage === "down" ? 0.9 : 0;
      const move = stage === "apart" ? { duration: WORD_DRIFT, easing: "ease-out" } : { duration: WORD_SLIDE, easing: "ease-in-out" };
      return star(`word${key}-${i}`, x, y, 2, shown, i)
        .transition("left", move).transition("top", move)
        .transition("opacity", stage === "apart" ? { duration: WORD_DRIFT - 400, delay: 400, easing: "ease-in" }
          : { duration: WORD_SHOWS, easing: "ease-out" });
    });
    return [...sky, ...word];
  },
};
