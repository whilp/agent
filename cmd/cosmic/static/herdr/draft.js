// The draft: what the next prompt carries besides its words. Files attached (the + glyph, a drop), copied first
// where the chat can read them, and comments (on an image's pixel, a file's words, or the chat's own words), each
// typed in the comment box beside what it is on. They go as lines before the prompt's words, cosmic's to read
// (doc/guides/internal/herdr-contract.md, what the mod types; Attach.expand), and only to the chat they were made
// for. It keeps them and the comment box, and asks the view that holds it (`host`) for the rest:
//   target(): the chat on screen (null: none); chat(): the chat on screen, null in a list; program(on): the program
//   that answers the contract's commands on machine `on`; say(note): the line's note; focusLine(), focusRoot(): the
//   keys to the line, to the view itself; popped(): the file the reader shows, or null; textPoint(file, mark, text):
//   the reader's comment on its file's words; send(terminal, text): a promise of the queued `hc send`'s result;
//   sending(cx): comments go now alone, so the reader goes and the log shows its end.

import { div } from "gpui-kit";
import { v_flex, h_flex, Popup, TextareaState, Textarea } from "gpui-base";
import { pickFiles, exec } from "herdr";
import { PIN, NOTE_W, utf8Bytes } from "./reader.js";
import { RADIUS } from "./ui.js";

const machineOf = (terminal) => terminal.includes("/") ? terminal.slice(0, terminal.indexOf("/")) : null;
// A file's path as the chat reads it: an attached file's copy on the chat's machine (`line`), else its own.
const sentPath = (file) => file.line ?? file.path;
// Comments as the prompt's lines: on an image, a file's words or the chat's own words; cosmic tells the model what
// each is on. One line each: its words end at the line's end. A note's words go only up to NOTE_WORDS_MOST bytes
// (else none: cosmic reads the bytes), a quote's up to QUOTE_MOST characters (all the model is shown).
const NOTE_WORDS_MOST = 4096;
const QUOTE_MOST = 300;
// About how wide the "Comment" button is (px), to keep it in the window.
const ASK_W = 80;
const pointLines = (points) => points.map((pt) => pt.kind === "chat"
  ? `[quote ${pt.who} ${JSON.stringify(Array.from(pt.words).slice(0, QUOTE_MOST).join(""))}] ${pt.text}\n`
  : pt.kind === "text"
  ? `[note ${sentPath(pt.file)} ${pt.start} ${pt.stop} ${JSON.stringify(pt.stop - pt.start > NOTE_WORDS_MOST ? "" : pt.words)}] ${pt.text}\n`
  : `[point ${sentPath(pt.file)} ${pt.x} ${pt.y}] ${pt.text}\n`).join("");
// Why comments kept for one chat are not sent to (or added to from) another.
const OTHER_CHATS = "these comments are another chat's: send them there or take them off";
// `words` on one line and cut, for a chip.
const chipWords = (words) => words.replace(/\s+/g, " ").trim().slice(0, 120);
// Where `words` are in `text` nearest the index `near` (UTF-16); -1 where they are not there.
const nearestIndex = (text, words, near) => {
  let best = -1;
  for (let at = text.indexOf(words); at >= 0; at = text.indexOf(words, at + 1)) {
    if (best < 0 || Math.abs(at - near) < Math.abs(best - near)) best = at;
    if (at >= near) break;
  }
  return best;
};

export class Draft {
  constructor(host) {
    this.host = host;
    this.files = []; // what the next prompt attaches: {path, kind, width, height, line?}, chips in the line
    this.filesFor = null; // the chat they were attached for
    this.points = []; // comments for the next prompt, chips in the line: {n, file, x, y, text} on an image, {kind
    // "text", file, start, stop, from, to, words, quote} on a file's words, {kind "chat", who, key, from, to, words, quote}
    this.pointsFor = null; // the chat they are for
    this.marking = null; // the comment box open: {x, y, kind?, n?} (n: a kept comment's, to edit it; ask: not yet asked for)
    // The comment box: Enter keeps the comment for the next prompt (a chip in the line), cmd-Enter sends it now.
    this.box = TextareaState.new({ placeholder: "", rows: 1 });
    this.box.set_auto_grow(1, 4);
    this.box.on("change", (_e, cx) => cx.notify());
    this.box.on("submit", (e, cx) => { if (!e?.shift) this.keep(!!e?.secondary, cx); });
  }

  // Whether it carries nothing.
  empty() {
    return this.files.length === 0 && this.points.length === 0;
  }

  // `text` with the files to attach as `[attach /path]` lines and the comments before it: cosmic reads each file
  // where the chat runs, so only paths go, never bytes. Null, with a note, where `terminal` (null: a chat starting)
  // cannot have them: the picker and a drop give this machine's paths, and a chat on another machine reads its own;
  // comments are on one chat's words and files.
  attached(terminal, text) {
    // A function (an ask's /allow) takes none: they wait for the next prompt.
    if (this.empty() || text.startsWith("/")) return text;
    // Files go to the chat they were attached for (cosmic sent them to its machine); another chat on another
    // machine cannot read them.
    if (this.files.length > 0 && this.filesFor !== terminal && (machineOf(this.filesFor ?? "") || machineOf(terminal ?? ""))) {
      this.host.say("these files were attached for another chat: take them off and attach them again");
      return null;
    }
    if (!this.pointsHere()) { this.host.say(OTHER_CHATS); return null; }
    return this.files.map((f) => `[attach ${sentPath(f)}]\n`).join("") + pointLines(this.points) + text;
  }

  // Takes what goes with `text` to `terminal`: {text (with its lines), files, points}, the draft left without them so
  // a second Enter while it sends cannot send them again; null (with a note) where they cannot go there.
  take(terminal, text) {
    const sent = this.attached(terminal, text);
    if (sent === null) return null;
    const taken = { text: sent, files: sent !== text ? this.files : [], points: sent !== text ? this.points : [] };
    if (taken.files.length > 0) this.files = [];
    if (taken.points.length > 0) { this.points = []; this.marking = null; }
    return taken;
  }

  // What `take` took, back where a send failed, before what was added since.
  giveBack(taken) {
    if (taken.files.length > 0) this.files = [...taken.files, ...this.files];
    if (taken.points.length > 0) this.renumber([...taken.points, ...this.points]);
  }

  // Whether Backspace on an empty line has something to take back: a comment (with `points`), else a file.
  droppable(points) {
    return (points && this.points.length > 0) || this.files.length > 0;
  }

  // Backspace on an empty line takes back the last comment (with `points`), then the files, as it would a character.
  dropLast(points) {
    if (points && this.points.length > 0) this.points.pop();
    else this.files.pop();
  }

  // File `i` taken off (its chip's ×).
  unfile(i) {
    this.files.splice(i, 1);
  }

  // Comment `i` taken off (its chip's ×).
  unpoint(i) {
    this.renumber(this.points.filter((_p, k) => k !== i));
  }

  // Adds `paths` (absolute, from the picker or a drop) to the files the next prompt attaches, for the chat on
  // screen. cosmic copies each first (`cosmic agent herdr attach --to`) where that chat can read it: into its data
  // folder, held in its sandbox or not, and on its machine where that is another. The chips are this machine's
  // copies; the prompt names each as `paths` gives it (`line`). A file it could not copy for a chat here keeps its
  // own path, and the chat says why it cannot read it.
  attach(paths, cx) {
    const given = (paths ?? []).filter((p) => typeof p === "string" && p.startsWith("/") && !p.includes("\n"));
    if (given.length === 0) return;
    const to = this.host.chat();
    if (this.files.length > 0 && this.filesFor !== to) { this.host.say("the files attached are another chat's: send or take them off first"); return cx.notify(); }
    this.host.focusLine();
    cx.spawn(async (cx) => {
      let copies = machineOf(to ?? "") ? [] : given.map((path) => ({ path }));
      try {
        const r = await exec(this.host.program(null), ["agent", "herdr", "attach", ...(to ? ["--to", to] : []), ...given]);
        const out = r.code === 0 ? JSON.parse(r.stdout) : null;
        const got = out?.files ?? out?.paths?.map((path) => ({ path }));
        if (Array.isArray(got) && got.length === given.length) copies = got.map((f, i) => ({ ...f, line: out.paths?.[i] ?? f.path }));
        else this.host.say((r.stderr || "cosmic could not copy the files").trim().split("\n").pop());
      } catch (e) {
        this.host.say(`cosmic could not copy the files: ${e}`);
      }
      if (copies.length > 0) this.filesFor = to;
      for (const f of copies) if (!this.files.some((had) => had.path === f.path)) this.files.push(f);
      cx.notify();
    });
  }

  // The + glyph: herdr's file picker, several at once.
  pickFiles(cx) {
    cx.spawn(async (cx) => {
      const got = await pickFiles({ prompt: "Attach to the prompt", multiple: true }).catch(() => null);
      if (got) this.attach(got, cx);
    });
  }

  // Opens the comment box at `at` (n: a kept comment's, to change it), with `text` in it; `at.ask` shows only a
  // "Comment" button, so words selected to copy keep the keys.
  mark(at, text, cx) {
    this.marking = at;
    this.box.set_value(text);
    if (!at.ask) {
      this.box.focus();
      // Focused again once the press that opened it is over and the box is drawn: the press (on the "Comment" button,
      // over selected words) lands its focus after this.
      cx.spawn(async (cx) => { await cx.sleep(50); if (this.marking === at) { this.box.focus(); cx.notify(); } });
    }
    cx.notify();
  }

  // Closes the comment box.
  unmark() {
    this.marking = null;
  }

  // Whether the next prompt's comments are for the chat on screen (or there are none): comments are on one chat's
  // words and files, and go to that chat alone.
  pointsHere() {
    return this.points.length === 0 || this.pointsFor === this.host.target();
  }

  // `points` as the next prompt's comments, numbered from 1 in order.
  renumber(points) {
    if (this.points.length === 0 && points.length > 0) this.pointsFor = this.host.target();
    this.points = points.map((pt, k) => ({ ...pt, n: k + 1 }));
  }

  // The comment in the box, kept: changed where it was kept, else added to the next prompt's (a chip in the line);
  // with `now`, sent at once alone. An empty kept one goes.
  keep(now, cx) {
    const mark = this.marking;
    const p = this.host.popped();
    if (!mark || (!p && mark.kind !== "chat")) return;
    const text = this.box.value().replace(/\s+/g, " ").trim();
    this.marking = null;
    if (p) this.host.focusRoot(); else this.host.focusLine();
    // A kept comment (mark.n), or one added to them, is the kept ones' chat's; one sent now alone goes anywhere.
    const elsewhere = () => { this.host.say(OTHER_CHATS); cx.notify(); };
    if (mark.n !== undefined) {
      if (!this.pointsHere()) return elsewhere();
      const i = this.points.findIndex((pt) => pt.n === mark.n);
      if (i < 0) return cx.notify();
      const rest = this.points.filter((_pt, k) => k !== i);
      if (!text) { this.renumber(rest); return cx.notify(); }
      const one = { ...this.points[i], text };
      if (now) { this.renumber(rest); return this.sendPoints([one], cx); }
      this.points[i] = one;
      return cx.notify();
    }
    if (!text) return cx.notify();
    const point = mark.kind === "chat" ? { kind: "chat", who: mark.who, key: mark.key, from: mark.from, to: mark.to,
        words: mark.words, quote: chipWords(mark.words), text }
      : mark.kind === "text" ? this.host.textPoint(p, mark, text) : { file: p, x: mark.x, y: mark.y, text };
    if (!point) return cx.notify();
    if (now) return this.sendPoints([{ ...point, n: 1 }], cx);
    if (!this.pointsHere()) return elsewhere();
    this.renumber([...this.points, point]);
    cx.notify();
  }

  // The next prompt's comments on the file at `path`, moved to where `text` (it changed) now holds their words (the
  // place nearest the old one), so their paint follows them; cosmic finds the words again too, so one whose words
  // went stays as it was.
  followWords(path, text) {
    this.points = this.points.map((pt) => {
      if (pt.kind !== "text" || pt.file.path !== path || text.slice(pt.from, pt.to) === pt.words) return pt;
      const from = nearestIndex(text, pt.words, pt.from);
      if (from < 0) return pt;
      const start = utf8Bytes(text.slice(0, from));
      return { ...pt, from, to: from + pt.words.length, start, stop: start + utf8Bytes(pt.words) };
    });
  }

  // Sends comments now, alone, to the chat on screen, in its queue of sends (after what was sent before them);
  // what popped out goes away, so the answer shows. A failed send gives them back.
  sendPoints(points, cx) {
    const terminal = this.host.target();
    if (!terminal) { this.host.say("open a chat first"); return cx.notify(); }
    this.host.sending(cx);
    cx.spawn(async (cx) => {
      const r = await this.host.send(terminal, pointLines(points).replace(/\n$/, ""));
      if (r.code !== 0) {
        this.host.say((r.stderr || r.stdout || "the send failed").trim());
        this.renumber([...points, ...this.points]);
      }
      cx.notify();
    });
  }

  // The comment box, beside its pin, inside the view: what is typed, and what Enter does.
  noteAt(t, mark, zm, vw, vh) {
    // On an image the box stands by its pin; on words, where the selection ended (in the window), or, with no place
    // known (a chip clicked), at the top right.
    const text = mark.kind === "text" || mark.kind === "chat";
    const w = Math.min(NOTE_W, vw - 16);
    // On the chat's words, the button and the box stand in the margin right of the words, level with the line the
    // selection ended on, where the room is: over the words, some of them painted through (Will).
    const chatY = mark.kind === "chat" && mark.y !== undefined ? mark.y - this.host.rootTop() : undefined;
    const margin = mark.kind === "chat" ? this.host.textRight() + 16 : Infinity;
    // Too narrow for the button there, it stands at the window's right edge on that line; for the box, below it.
    const aside = chatY !== undefined && (mark.ask || margin + w <= vw - 8);
    const x = aside ? Math.min(margin, vw - ASK_W - 8) + 20 : text ? (mark.x ?? vw - NOTE_W - 40) : zm.ox + mark.x * zm.z;
    const y = aside ? chatY - 12 : chatY !== undefined ? chatY + 12
      : text ? (mark.y ?? 60) + (mark.x === undefined ? 0 : 12) : zm.oy + mark.y * zm.z;
    const left = Math.max(8, Math.min(vw - (mark.ask ? ASK_W : w) - 8, text ? x - 20 : x + PIN));
    const top = Math.max(8, Math.min(vh - 96, text ? y : y - PIN / 2));
    const kept = mark.n !== undefined;
    const stop = (el) => el.on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_mouse_up("left", (_e, cx) => cx.stop_propagation())
      .on_click((_e, cx) => cx.stop_propagation());
    // Words selected in the chat may be for copying: a button asks first, and the keys stay where they were.
    // In a Popup's layer, above the window: drawn in the log's, the text painted over it and took its clicks (t4z).
    // A press opens the box: the selection it clears on the way may drop the ask before a click would come.
    if (mark.ask) {
      const button = stop(div().id("noteask").h(24).px(8).flex().items_center().text_size(12).line_height("16px")
        .rounded(RADIUS).border(1).border_color(t.accent).bg(t.surface).shadow_xl().cursor_pointer()
        .hover((s) => s.bg(t.hover)))
        .on_mouse_down("left", (_e, cx) => { cx.stop_propagation(); this.mark({ ...mark, ask: false }, "", cx); })
        .child("Comment");
      return Popup.new("noteask-at", div().size(1)).absolute().left(Math.round(left)).top(Math.round(top))
        .anchor("top_left").content(button);
    }
    // Over words, in a Popup's layer as the ask is: the text would paint over it.
    const over = (box) => text ? Popup.new("notebox-at", div().size(1)).absolute().left(Math.round(left)).top(Math.round(top))
      .anchor("top_left").content(box) : box.absolute().left(Math.round(left)).top(Math.round(top));
    return over(stop(v_flex().id("notebox").w(w).gap(4).p(8)
      .rounded(RADIUS).border(1).border_color(t.accent).bg(t.surface).shadow_xl())
      .child(div().relative().text_size(14)
        .when(!this.box.value(), (el) => el.child(div().absolute().top(0).left(0).size_full().text_color(t.muted)
          .child("What about here?")))
        .child(Textarea.new(this.box)))
      .child(h_flex().gap(8).text_size(12).text_color(t.dim)
        .child(div().child(kept ? "Enter keeps · ⌘Enter sends · empty deletes" : "Enter adds to the line · ⌘Enter sends now"))));
  }}
