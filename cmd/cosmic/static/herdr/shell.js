// The chat's shell (/shell, ctrl-`): a terminal in the chat's folder, in the column where the chat was. cosmic finds
// it or starts it (`cosmic agent herdr shell`); a mod cannot hold a terminal, so it shows in a window over the line's
// box grown up the column, and the keys the view takes go on to it. Its sky fills as it prints, as a chat's does as
// its context fills. It keeps the shell on screen and asks the view that holds it (`host`) for the rest:
//   chat(): the chat on screen, or null (a list); program(on): the program that answers the contract's commands on
//   machine `on`; rect(): where the shell stands ({left, top, width, bottom}, window px; null before the window has a size); say(note): the line's note;
//   clearLine(): empties the line; focusLine(): the keys back to the line; focusRoot(): the keys to the view itself.

import { div } from "gpui-kit";
import { shared, setShared, exec, run, terminals, terminalRows, openOverlay, closeOverlay } from "herdr";
import { RADIUS_BOX } from "./ui.js";

// The lines it holds (history and screen) that fill its sky as a chat's context target fills a chat's, and how
// often this counts them.
const SHELL_TARGET = 2000;
export const SHELL_EVERY_MS = 500;
// The window that holds the shell, kept in shared state by this name, so a reload of this mod can take away the one
// the last load left. herdr keeps a named window where it was, so its name carries where it stands: a resize opens
// a new one in its place.
const SHELL_WINDOW = "cosmic.shell.window";
// How far in from the box's border the shell's terminal starts, past its rounded corners.
const SHELL_INSET = 6;

export class Shell {
  constructor(host) {
    this.host = host;
    this.on = null; // the shell on screen: {chat, address, lines, since, window, key}
  }

  // A shell window a reload of this mod left behind goes.
  dropLeft() {
    const left = shared(SHELL_WINDOW);
    if (typeof left !== "string") return;
    try { closeOverlay(left); } catch (_e) { /* gone already */ }
    setShared(SHELL_WINDOW, null);
  }

  // Every SHELL_EVERY_MS: the most lines it has held, for its sky. A shell that ended goes, and the chat shows again.
  tick(cx) {
    const sh = this.on;
    if (!sh?.address) return;
    if (Date.now() - sh.since > 2000 && !terminals().some((x) => x.address === sh.address && x.state !== "finished")) {
      this.off(cx);
      return;
    }
    const total = terminalRows(sh.address, 0, 1)?.total ?? 0;
    if (total - sh.lines >= SHELL_TARGET * 0.02) { sh.lines = total; cx.notify(); }
  }

  // How full its sky is: the lines it held, as a share of SHELL_TARGET.
  share() {
    return (this.on?.lines ?? 0) / SHELL_TARGET;
  }

  // On where it is off, else off.
  toggle(cx) {
    if (this.on) return this.off(cx);
    const chat = this.host.chat();
    if (!chat) { this.host.say("open a chat first: /shell is the chat's own"); cx.notify(); return; }
    const on = chat.includes("/") ? chat.slice(0, chat.indexOf("/")) : null;
    this.on = { chat, address: null, lines: 0, since: Date.now() };
    this.host.clearLine();
    cx.notify();
    cx.spawn(async (cx) => {
      try {
        // cosmic finds the chat's shell, or starts one in its folder (doc/guides/internal/herdr-contract.md, shell).
        const r = await exec(this.host.program(on), ["agent", "herdr", "shell", on ? chat.slice(on.length + 1) : chat], { on });
        const out = JSON.parse(r.stdout || "{}");
        if (!out.shell) throw new Error(out.error ?? (r.stderr || "no shell").trim());
        if (this.on?.chat !== chat) return;
        this.on.address = on ? `${on}/${out.shell}` : out.shell;
        this.place();
        this.host.focusRoot();
      } catch (e) {
        if (this.on?.chat === chat) this.on = null;
        this.host.say(`cosmic could not start the shell: ${e.message ?? e}`);
      }
      cx.notify();
    });
  }

  off(cx) {
    if (this.on?.window) closeOverlay(this.on.window);
    setShared(SHELL_WINDOW, null);
    this.on = null;
    this.host.focusLine();
    cx.notify();
  }

  // The shell's terminal in a window over the box: a mod cannot hold a terminal, a window's layout can. It has no
  // bar to drag it by, so it stays where it is put; the window resized, it is put again.
  place() {
    const sh = this.on;
    const r = this.host.rect();
    if (!sh?.address || !r) return;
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
  }

  // Key event `e`, which the view took, to the shell: it takes every key (Esc and Ctrl-C too) until a click gives
  // its terminal the keyboard itself (herdr has no command that focuses a window's terminal). False before it has a
  // terminal. ctrl-` (keys.json) is the layout's, and comes back to the chat.
  forward(e, cx) {
    const address = this.on?.address;
    if (!address) return false;
    const m = e.modifiers ?? {};
    const mods = ["control", "alt", "shift", "platform"].filter((k) => m[k]).map((k) => ({ control: "ctrl", platform: "cmd" })[k] ?? k);
    run("terminal.send_key", { keys: [...mods, e.key].join("-"), terminal: address });
    cx.stop_propagation();
    return true;
  }

  // The shell's box: the line's own, grown up the column, in the terminal's ground so the two are one. The terminal
  // fills it; there is no line (Will: the user types right into the terminal).
  box(t) {
    const r = this.host.rect();
    if (!r) return div();
    return div().absolute().left(r.left).top(r.top).w(r.width).h(r.bottom - r.top)
      .rounded(RADIUS_BOX).border(1).border_color(t.input).bg(t.background);
  }
}
