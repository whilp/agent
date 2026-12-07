// What the cosmic mod's parts share: its type, corners and measure, the readonly code view, and the breadcrumb's "/".

import { div } from "gpui-kit";
import { EditorState } from "gpui-base";
import { theme } from "herdr";

export const MONO = "IBM Plex Mono";
export const SANS = "IBM Plex Sans";
// Two corners: RADIUS for rows, code, buttons and chips; the line's box, which holds them, takes RADIUS_BOX.
export const RADIUS = 8;
export const RADIUS_BOX = 12;
export const LEADING = 1.45;
// Code: 14 px Plex Mono.
export const CODE_SIZE = 14;

// The code's indent, in spaces, for the editor's guides (one guide per indent, not per two spaces).
export function indentOf(text) {
  const steps = (text ?? "").split("\n").map((l) => l.match(/^ +(?=\S)/)?.[0].length ?? 0).filter((n) => n > 0);
  const least = steps.length ? Math.min(...steps) : 2;
  return Math.min(8, Math.max(1, least));
}

// A readonly code view of `text` in `lang`, colored from the theme. An EditorState can't be made in render, and
// is freed (release) by whoever made it.
export function codeState(lang, text) {
  const t = theme();
  const state = EditorState.new({
    ...(lang ? { language: lang } : {}), value: text, readonly: true, font_family: MONO, font_size: CODE_SIZE,
    line_numbers: false, folding: false, soft_wrap: true, tab_size: indentOf(text),
    syntax: { keyword: t.ansi5, string: t.ansi2, "string.escape": t.ansi6, comment: t.dim, function: t.ansi4,
      type: t.ansi6, number: t.ansi3, constant: t.ansi3, boolean: t.ansi3, variable: t.foreground, operator: t.muted,
      punctuation: t.muted },
  });
  return state;
}

// A settled selection of words, as the comment box's mark: `kind` and `extra` say what the words are of.
export function selected(sel, kind, extra = {}) {
  const range = sel?.range ? { from: Math.min(sel.range.start, sel.range.end), to: Math.max(sel.range.start, sel.range.end) } : null;
  return { kind, ...range, ...extra, x: sel?.position?.x, y: sel?.position?.y };
}

// `items` with a "/" between each two, as in the breadcrumb.
export const slashed = (items) => items.flatMap((item, i) => i === 0 ? [item] : [div().child("/"), item]);
