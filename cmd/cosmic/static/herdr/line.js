// The line: the box under the chat where prompts, functions and a form's answers are typed, and the masked box that
// takes its place where a form asks for a secret. It edits as readline does, by cosmic's table of keys
// (props.line_keys, which the terminal chat reads too). It keeps what is typed (`typed`, either box's) and asks the
// view that holds it (`host`) for the rest:
//   onTyped(): the words changed by typing; onSubmit(cx): Enter in the line; onSecret(value, cx): Enter in the masked
//   box; secretAsked(): whether the masked box stands in for the line; onKey(name, cx): a line key that is the view's
//   ("complete", "up", "down", "back", "forward", "previous-history", "next-history"), true where it took it (Up and
//   Down it does not take are the box's own).

import { div } from "gpui-kit";
import { TextareaState, Textarea, InputState, Input } from "gpui-base";

// The most rows the line's box grows to before it scrolls.
const LINE_ROWS = 10;
// The key context of the line's box: the line's keys are bound in it, over the input's own.
const LINE_BOX = "CosmicLine";
// The line's context while Up and Down move through rows ("/" lists them, or a list shows): only there are they
// cosmic's. Elsewhere the box keeps them, and moves by the lines it draws, a wrapped line's too (t4z).
const LINE_PICK = "CosmicLinePick";
const LINE_CONTEXT = `${LINE_BOX} > Input`;
const PICK_CONTEXT = `${LINE_PICK} > Input`;

// Edit `name` (a readline edit's name) of `text` with the cursor at `at` (UTF-16, as JS strings and the input count:
// a character outside the BMP is two), `cut` what the last kill cut: {text, at, cut} after it. Words end at spaces,
// and the last kill waits for yank, as the terminal chat has them (cosmic agent chat). An edit it does not know
// changes nothing.
export function readline(name, text, at, cut) {
  const space = (c) => /\s/.test(c);
  const back = (i) => (i >= 2 && /[\uDC00-\uDFFF]/.test(text[i - 1]) ? i - 2 : Math.max(0, i - 1));
  const fwd = (i) => (i >= text.length ? i : /[\uD800-\uDBFF]/.test(text[i]) ? i + 2 : i + 1);
  const wordBack = (i) => { while (i > 0 && space(text[i - 1])) i--; while (i > 0 && !space(text[i - 1])) i--; return i; };
  const wordFwd = (i) => { while (i < text.length && space(text[i])) i++; while (i < text.length && !space(text[i])) i++; return i; };
  at = Math.min(at, text.length);
  let value = text;
  const start = text.lastIndexOf("\n", at - 1) + 1;
  const nl = text.indexOf("\n", at);
  const end = nl < 0 ? text.length : nl;
  const kill = (from, to, keep) => {
    if (keep && to > from) cut = text.slice(from, to);
    value = text.slice(0, from) + text.slice(to);
    at = from;
  };
  if (name === "forward-char") at = fwd(at);
  else if (name === "backward-char") at = back(at);
  else if (name === "beginning-of-line") at = start;
  else if (name === "end-of-line") at = end;
  else if (name === "forward-word") at = wordFwd(at);
  else if (name === "backward-word") at = wordBack(at);
  else if (name === "delete-char") kill(at, fwd(at), false);
  else if (name === "backward-delete-char") kill(back(at), at, false);
  else if (name === "kill-line") kill(at, end === at && end < text.length ? end + 1 : end, true);
  else if (name === "unix-line-discard") kill(start, at, true);
  else if (name === "unix-word-rubout" || name === "backward-kill-word") kill(wordBack(at), at, true);
  else if (name === "kill-word") kill(at, wordFwd(at), true);
  else if (name === "yank") { value = text.slice(0, at) + cut + text.slice(at); at += cut.length; }
  else if (name === "transpose-chars") {
    // At the end it swaps the last two, as readline does; else the one before the cursor and the one at it.
    const here = at >= text.length ? back(at) : at;
    const from = back(here), to = fwd(here);
    if (here > 0 && from < here && to > here) {
      value = text.slice(0, from) + text.slice(here, to) + text.slice(from, here) + text.slice(to);
      at = to;
    }
  }
  return { text: value, at, cut };
}

// Where Up or Down ("up", "down") takes the cursor at `at` in `text`: the line above or below, at the same column
// where it is long enough; where there is none, it stays. (Where the box takes Up and Down itself, it moves by the
// lines it draws instead.)
export function lineMove(key, text, at) {
  at = Math.min(at, text.length);
  const start = text.lastIndexOf("\n", at - 1) + 1;
  const col = at - start;
  if (key === "up" && start > 0) {
    const prev = text.lastIndexOf("\n", start - 2) + 1;
    return Math.min(prev + col, start - 1);
  }
  if (key === "down") {
    const nl = text.indexOf("\n", at);
    if (nl >= 0) {
      const next = text.indexOf("\n", nl + 1);
      return Math.min(nl + 1 + col, next < 0 ? text.length : next);
    }
  }
  return at;
}

export class Line {
  // `keys`: cosmic's table, keystroke -> the readline edit it makes.
  constructor(host, keys) {
    this.host = host;
    this.keys = keys;
    this.edits = [...new Set(Object.values(keys))];
    this.typed = ""; // what is typed, in the line or the masked box
    this.cut = ""; // what the line's last kill cut, for yank
    // The line draws no placeholder of its own: the view gives the words ([`render`]), which say what Enter does.
    // A box that grows with what is written (Will), up to LINE_ROWS rows, then scrolls; long lines wrap.
    this.box = TextareaState.new({ placeholder: "", rows: 1 });
    this.box.set_auto_grow(1, LINE_ROWS);
    this.box.on("change", (_e, cx) => {
      const value = this.box.value();
      if (value !== this.typed) host.onTyped();
      this.typed = value;
      cx.notify();
    });
    // Enter sends; shift-Enter starts a new line in the box (the box adds it, and tells of it as a shifted submit).
    this.box.on("submit", (e, cx) => { if (!e?.shift) host.onSubmit(cx); });
    // Where a form asks for a secret (an API key), a one-line box that draws dots takes the line's place (a
    // textarea cannot mask): what is typed never shows.
    this.secret = InputState.new({ placeholder: "" });
    this.secret.set_masked(true);
    this.secret.on("change", (_e, cx) => { this.typed = this.secret.value(); cx.notify(); });
    this.secret.on("submit", (_e, cx) => {
      const value = this.secret.value();
      this.secret.set_value("");
      if (host.secretAsked()) host.onSecret(value, cx);
    });
  }

  // Binds the line's keys in the line's own context, so they win over the input's defaults (ctrl-a selects all on
  // Linux) and touch no other input of herdr's. alt-[ and alt-] there go back and forward, as they do elsewhere in
  // the layout (keys.json), and not indent; cmd-[ and cmd-] stay herdr's (agent.prev, agent.next on macOS).
  bind(cx) {
    try {
      cx.bind_keys([...[LINE_CONTEXT, PICK_CONTEXT].flatMap((context) => [
        ...Object.entries(this.keys).map(([keystroke, edit]) => ({ keystroke, action: `cosmic-line.${edit}`, context })),
        // Tab completes the row picked (the input's own Tab indents).
        { keystroke: "tab", action: "cosmic-line.complete", context },
        { keystroke: "alt-[", action: "cosmic-line.back", context },
        { keystroke: "alt-]", action: "cosmic-line.forward", context }]),
        // Up and Down move through the rows "/" lists or the list shown; with none, they are the box's own.
        { keystroke: "up", action: "cosmic-line.up", context: PICK_CONTEXT },
        { keystroke: "down", action: "cosmic-line.down", context: PICK_CONTEXT }]);
    } catch (e) {
      console.log(`cosmic: the line's keys: ${e}`);
    }
  }

  // The line's words (not the masked box's).
  value() {
    return this.box.value();
  }

  // `given` in the line, to type on from its end; the words set.
  set(given) {
    // Words put back (a prompt that did not go) come without the newline the box's value ends in, which would
    // keep the box a line taller than its words.
    const text = String(given ?? "").replace(/\n+$/, "");
    this.box.set_value(text);
    // The box leaves its cursor where it was; what is set is typed on from its end.
    this.box.set_selected_range({ start: text.length, end: text.length });
    this.typed = text;
    return text;
  }

  // Empties the masked box.
  clearSecret() {
    this.secret.set_value("");
  }

  // The keys go to the line, or to the masked box while the form asks for a secret.
  focus() {
    if (this.host.secretAsked()) this.secret.focus(); else this.box.focus();
  }

  release() {
    this.box.release?.();
  }

  // An edit of the line by a key of cosmic's table. The line keeps no history: previous-history and next-history
  // are the view's (they move through its rows, as Up and Down do).
  edit(name, cx) {
    if (name === "previous-history" || name === "next-history") { this.host.onKey(name, cx); cx.notify(); return; }
    const text = this.box.value();
    const r = readline(name, text, this.box.selected_range().end, this.cut);
    this.cut = r.cut;
    if (r.text !== text) { this.box.set_value(r.text); this.typed = r.text; }
    this.box.set_selected_range({ start: r.at, end: r.at });
    cx.notify();
  }

  // Up or Down, bound only while rows show: the view's first (its rows), else to the line above or below.
  upDown(key, cx) {
    if (this.host.onKey(key, cx)) return;
    const text = this.box.value();
    const to = lineMove(key, text, this.box.selected_range().end);
    this.box.set_selected_range({ start: to, end: to });
    cx.notify();
  }

  // The line in the view: the box (or the masked box), its keys, and, while nothing is typed, `words` under it in
  // theme `t`'s muted color, so a click on them is the line's.
  render(t, words, picking) {
    const key = (name) => (_e, cx) => this.host.onKey(name, cx);
    return this.edits.reduce((el, name) => el.on_action(`cosmic-line.${name}`, (_e, cx) => this.edit(name, cx)),
      div().relative().flex_1().text_size(16).key_context(picking ? LINE_PICK : LINE_BOX)
        .on_action("cosmic-line.complete", key("complete"))
        .on_action("cosmic-line.up", (_e, cx) => this.upDown("up", cx))
        .on_action("cosmic-line.down", (_e, cx) => this.upDown("down", cx))
        .on_action("cosmic-line.back", key("back"))
        .on_action("cosmic-line.forward", key("forward")))
      // A click on the line is the line's: the root's own click handler would take the keys back.
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .when(!this.typed, (el) => el.child(div().absolute().top(0).left(0).size_full().flex().items_center()
        .text_color(t.muted).truncate().child(words)))
      .child(this.host.secretAsked() ? Input.new(this.secret) : Textarea.new(this.box));
  }
}
