// The line as a form (Will): a function's arguments asked one at a time in the line, each answered by what is typed
// or a choice picked, then the function runs; and the line's own OK? (/close), which Enter on an empty line says yes
// to. It keeps the form and the question, and draws them at the top of the line's box. It asks the view that holds
// it (`host`) for the rest:
//   run(fn, rest, text, cx): runs function `fn` on the words after its call (`text` the whole line); setLine(text):
//   the line's words; focusLine(): the keys to the line (or the masked box); clearSecret(): empties the masked box;
//   say(note): the line's note.

import { div } from "gpui-kit";
import { h_flex } from "gpui-base";
import { MONO } from "./ui.js";

export class Form {
  constructor(host) {
    this.host = host;
    this.open = null; // the form: {fn, values (the answers so far), at (the argument asked now)}
    this.confirm = null; // the line's OK?: {title, about, yes (its button's word), run}
  }

  // Runs `fn` with argument values `given`, else asks for those missing one at a time in the line. `ask`: ask for
  // every argument after those given, the ones it may go without too (a row taken from the list); else only where
  // one it needs is missing.
  begin(fn, given, ask, cx) {
    const args = fn.args ?? [];
    const missing = args.findIndex((a, i) => a.required && !given[i]);
    if (args.length === 0 || (missing < 0 && (!ask || given.length >= args.length))) {
      this.open = null;
      this.host.run(fn, given.filter(Boolean).join(" "), `${fn.call} ${given.join(" ")}`.trim(), cx);
      return cx.notify();
    }
    this.open = { fn, values: [...given], at: given.length };
    this.host.setLine("");
    this.host.focusLine();
    cx.notify();
  }

  // The argument the form asks now, or null.
  asked() {
    return this.open ? this.open.fn.args[this.open.at] ?? null : null;
  }

  // Whether the form asks for a secret now, so the masked box stands in for the line.
  secretAsked() {
    return !!this.asked()?.secret;
  }

  // The form's answer to the argument it asks (typed, or a choice picked): the next is asked, or after the last the
  // function runs.
  answer(value, cx) {
    const f = this.open;
    const a = f.fn.args[f.at];
    const v = String(value ?? "").trim();
    if (a.required && !v) { this.host.say(a.ask); return cx.notify(); }
    // A choice it must be one of, unless a frontend may add its own (more) and knows it.
    if (v && a.choices && !a.more && !a.choices.some((c) => c.value === v)) {
      this.host.say(`${a.name}: one of ${a.choices.map((c) => c.value).join(", ")}`);
      return cx.notify();
    }
    f.values[f.at] = v;
    f.at += 1;
    this.host.setLine("");
    this.host.clearSecret();
    if (f.at >= f.fn.args.length) {
      this.open = null;
      this.host.run(f.fn, f.values.filter(Boolean).join(" "), `${f.fn.call} ${f.values.join(" ")}`.trim(), cx);
    }
    this.host.focusLine();
    cx.notify();
  }

  // Backspace on an empty line goes back to the argument before (the first: the form goes). A secret given before
  // is asked again from empty: it never goes back into the line.
  back() {
    const f = this.open;
    if (f.at > 0) {
      f.at -= 1;
      this.host.setLine(this.secretAsked() ? "" : f.values[f.at] ?? "");
      f.values.length = f.at;
    } else this.open = null;
  }

  // Esc puts the form away, whatever it has asked so far.
  cancel() {
    this.open = null;
    this.host.clearSecret();
    this.host.setLine("");
  }

  // The line asks OK? before `run` (title, what it does, and its yes button's word).
  ask(title, about, yes, run) {
    this.confirm = { title, about, yes, run };
  }

  // Enter with `text` in the line while it asks OK?: on an empty line, yes; anything typed instead puts the question
  // away. True where it said yes (Enter did that and no more).
  confirmed(text, cx) {
    const c = this.confirm;
    if (!c) return false;
    this.confirm = null;
    if (text.trim()) return false;
    c.run();
    cx.notify();
    return true;
  }

  // The OK?'s choices, where the send ring stands: yes, then Keep.
  choices() {
    return { choices: [{ label: this.confirm.yes, call: "" }, { label: "Keep", call: null }] };
  }

  // Esc: the OK? goes, and nothing is done.
  keep() {
    this.confirm = null;
  }

  // Choice `i` of the OK? clicked: the first says yes, the other puts it away.
  choose(i) {
    const yes = i === 0 ? this.confirm.run : null;
    this.confirm = null;
    yes?.();
  }

  // What the empty line says while the form asks: the argument's question; null with no form.
  hint() {
    return this.open ? this.asked()?.ask ?? "" : null;
  }

  // What the empty line says while it asks OK?; null with no question.
  confirmHint() {
    return this.confirm ? `Enter: ${this.confirm.yes.toLowerCase()} / Esc: keep it` : null;
  }

  // The top of the line's box, its words starting `pad` px in: the form (Will: the function, what is answered so
  // far, and the argument asked now), or the OK?'s question; null with neither.
  header(t, pad) {
    const top = () => h_flex().pl(pad).pr(16).pt(10).pb(8).gap(8).items_center().text_size(14).border_b(1).border_color(t.input);
    const f = this.open;
    if (f) {
      const a = f.fn.args[f.at];
      return top()
        .child(div().flex_none().font_family(MONO).text_color(t.accent).child(f.fn.call))
        .children(f.values.slice(0, f.at).map((v, i) => div().flex_none().font_family(MONO)
          .child(!v ? "–" : f.fn.args[i]?.secret ? "•".repeat(8) : v)))
        // As a usage line writes it: <name> where the function needs it, [name] where it may go without.
        .child(div().min_w(0).truncate().font_family(MONO).text_color(t.muted)
          .child(!a ? "" : a.required ? `<${a.name}>` : `[${a.name}]`))
        .child(div().ml_auto().flex_none().text_size(12).text_color(t.dim).child(`${f.at + 1} of ${f.fn.args.length} / Esc: cancel`));
    }
    if (this.confirm) {
      return top()
        .child(div().flex_none().text_color(t.blocked).child("OK?"))
        .child(div().min_w(0).truncate().child(this.confirm.title))
        .child(div().flex_none().text_color(t.dim).child(this.confirm.about));
    }
    return null;
  }
}
