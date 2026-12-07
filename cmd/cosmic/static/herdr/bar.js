// The views of the cosmic layout that are not the chat (props.role names which): the bar under the chat's own
// terminal ("bar"), the margins beside the terminal under the line ("pad"), and the strip over the chat that drags
// the window ("top"). Each is drawn by the mod's one view
// (main.js), which hands itself to one of these where its role says so. They need nothing of the chat's: the bar
// talks to it through herdr's shared state (VIEW_BACK, VIEW_COMMAND), which the chat watches.

import { div } from "gpui-kit";
import { h_flex, TextView } from "gpui-base";
import { window as shown_window, agents, focused, theme, run, checking, nextCommand, setShared, shared } from "herdr";
import { SANS, LEADING, slashed } from "./ui.js";
import { sky, starsOf, seedOf } from "./sky.js";

// The pinned table head the chat shares ({id, md, height, side, width}, or null): the strip over the chat draws its
// top part, so the head sits flush with the window's top (Will); the chat draws what is left under it.
export const PIN = "cosmic.pin";

// The layout's stack that shows the chat or its own terminal (layout.json), and its chat child.
export const VIEW_STACK = "main";
const VIEW_CHAT = "chat";
// The shared state the bar sets when it goes back to the chat, and the layout command it hands on to the chat.
export const VIEW_BACK = "cosmic.view.back";
export const VIEW_COMMAND = "cosmic.view.command";
// The chat's sky as last drawn ({id, share, column, w, h, above}: Sky.drawn), which the strip draws the top of.
export const VIEW_SKY = "cosmic.view.sky";
// The strip over the chat (layout.json chat-top): it drags the window, so the chat's own block need not (a press
// the chat stopped to keep it from dragging would stop its word selection too).
export const STRIP = 36;

// The terminal's bar (under the chat's own terminal in the layout's stack): it draws one line and takes the
// layout's commands while the terminal shows, as the chat's copy is hidden then.
export class Bar {
  start(cx) {
    if (checking()) return;
    cx.spawn(async (cx) => {
      for (;;) {
        const c = await nextCommand();
        // Every layout command goes back to the chat; the chat's copy does any but cmd-j itself.
        this.toChat();
        if (c !== "view") setShared(VIEW_COMMAND, { c, at: Date.now() });
        cx.notify();
      }
    });
  }

  // Back to the chat: the stack's chat child, and the chat's line takes the keys (it watches VIEW_BACK).
  toChat() {
    try {
      run("layout.select", { stack: VIEW_STACK, child: VIEW_CHAT });
      setShared(VIEW_BACK, Date.now());
    } catch (e) { console.log(`cosmic bar: ${e}`); }
  }

  // One line under the terminal, as the chat has under its box: where it is, and the way back.
  render() {
    const t = theme();
    const f = focused();
    const a = f?.agent ? agents().find((x) => x.address === f.agent) : null;
    const where = [a?.space_name, a?.title].filter((x) => !!x);
    return h_flex().id("bar").size_full().px(12).gap(6).items_center().justify_between().bg(t.canvas).font_family(SANS)
      .text_size(12).text_color(t.dim)
      .child(h_flex().gap(6).min_w(0).truncate().children(slashed(["cosmic", ...where].map((w, i, all) =>
        i === all.length - 1 ? div().text_color(t.foreground).child(w) : div().child(w)))))
      .child(div().id("to-chat").flex_none().cursor_pointer().hover((s) => s.text_color(t.foreground))
        .on_click((_e, cx) => { this.toChat(); cx.notify(); })
        .child(shown_window()?.platform === "macos" ? "Chat  ⌘J" : "Chat  Ctrl+Shift+J"));
  }
}

// The margins beside the terminal under the line, which keep it the width of the chat's box: the canvas alone.
export class Pad {
  start(_cx) {}

  render() {
    return div().size_full().bg(theme().canvas);
  }
}

// The strip over the chat: the top STRIP px of the chat's sky, which the chat draws whole and cuts off at its own top,
// so the stars run on up to the window's edge; and over them a pinned table head's top part (PIN).
export class Strip {
  start(_cx) {}

  render() {
    const t = theme();
    const d = shared(VIEW_SKY);
    const pin = shared(PIN);
    return div().id("strip").size_full().relative().overflow_hidden().bg(t.canvas)
      .when(!!d && d.w > 0 && d.h > 0, (el) => el.child(div().id(`strip-sky${d.id}`).absolute().top(STRIP - d.above).left(0)
        .w(d.w).h(d.h).children(starsOf(sky(d.w, d.h, d.share, t, d.column, seedOf(d.id)), d.w, d.h))))
      .when(!!pin?.md, (el) => el.child(h_flex().absolute().top(0).left(0).w_full().justify_center().px(pin.side)
        .child(div().w_full().max_w(pin.width).h(pin.height).overflow_hidden().bg(t.canvas)
          .child(TextView.markdown(`${pin.id}:pin`, pin.md).text_size(16).line_height(LEADING)))));
  }
}
