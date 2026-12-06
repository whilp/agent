// The mod's ground: its imports from herdr and gpui, its constants and the pure helpers every part of it uses.
// The parts of the Cosmic view (views.js, chats.js, line.js, lists.js, log.js, foot.js, reader.js) each hold some
// of its methods; main.js joins them (mix).


import { View, div, image, PathBuilder, Background } from "gpui-kit";
import { v_flex, h_flex, ScrollHandle, TextareaState, Textarea, InputState, Input, TextView, EditorState, Editor } from "gpui-base";
import { shared, window as shown_window, agents as hostAgents, spaces as hostSpaces, panes, focused as hostFocused, theme, props, run, hc, readTextFile, writeTextFile, watchFolder, checking, nextCommand,
  commands, settings, terminals, setAgentOrder, exec, themes, knownAgents, pickFiles, openOverlay, closeOverlay,
  terminalRows, setShared } from "herdr";
// herdr's state, asked once a draw: each call crosses into the host, and a draw asked it dozens of times (renders
// near 70 ms, some interrupted). Outside a draw, each call asks afresh.
let frame = null;
export const agents = () => (frame ? (frame.agents ??= hostAgents()) : hostAgents());
export const spaces = () => (frame ? (frame.spaces ??= hostSpaces()) : hostSpaces());
export const focused = () => (frame ? (frame.focused === undefined ? (frame.focused = hostFocused()) : frame.focused) : hostFocused());
import { sky, seedOf, TWINKLE, meteor, streak, TAIL, spelled, drift, scattered } from "./sky.js";

export const MONO = "IBM Plex Mono";
// One left edge holds all text; what has a ground (a code view, a picked row) hangs out by its padding, PAD, so its
// text still starts there. Rules hang in the margin left of it; fold marks (▸/▾) stand at the right, after a line's words (Will).
export const PAD = 12;
export const EDITOR_INSET = 6;
// Two corners: RADIUS for rows, code, buttons and chips; the line's box, which holds them, takes RADIUS_BOX.
export const RADIUS = 8;
export const RADIUS_BOX = 12;
// Where a dot hangs, left of the edge, and where the rule beside open runs stands (as the prompt's does).
export const MARK = 12;
export const RULE = 16;
// The most lines of an ask's code shown above the line.
export const ASK_LINES = 6;
// How long a notification shows in place of the line under the input box, unless it says.
export const TOAST_MS = 6000;
// How long a prompt sent shows, once hc has typed it, before any view does (the chat may take it as a function and
// show none).
export const PENDING_MS = 15000;
// How long a chat started keeps the log on its first prompt, until its own view shows.
export const STARTING_MS = 4000;
// The height of the line under the input box, which a notification's bar stands in for.
export const FOOT_LINE = 18;
export const SANS = "IBM Plex Sans";
// The measure: 600 px holds about 75 characters of 16 px Plex Sans, inside the 45 to 90 a line that reads well;
// lines that long want a line height near 1.45.
export const MEASURE = 600;
export const LEADING = 1.45;
// The send button: a ring of RING px around the return glyph, filling as the context nears its target.
export const RING = 28;
export const STROKE = 2;
// The shadows over the log's top and bottom, which text scrolls under; the stars fade out on their own as they
// near the column (sky.js), so the column has no ground and the window's canvas shows through.
export const SHADE = 40;
// The most rows the line's box grows to before it scrolls.
export const LINE_ROWS = 10;
// A list's sky, as a share of a chat's context (a chat's grows with it), and how long a new screen's sky fades in.
export const LIST_SKY = 0.35;
export const SKY_IN = 700;
// The room left empty under the log's end: the bottom shade, and a line more, so the newest words come in clear of
// the shade, just above the box (30% of the window was too much: Will).
export const END_ROOM = SHADE + 24;
// The log draws only the newest LOG_TAIL entries, and LOG_TAIL more each time the person scrolls to its top: a render and a
// frame's layout cost grows with every row drawn (16 ms at 400 entries, 4 ms at 50), wherever the log is scrolled.
export const LOG_TAIL = 60;
// How near the log's top (px) a scroll draws the earlier entries.
export const NEAR_TOP = 200;
// The most entries the log draws, however far back the person scrolls: past ~1000 a render outruns herdr's deadline.
// Past it the window slides: drawing earlier entries stops drawing the newest, and scrolling down draws them again.
export const MOST_DRAWN = 480;
// Code: 14 px Plex Mono in a readonly editor sized to its lines, up to CODE_LINES (then it scrolls).
export const CODE_SIZE = 14;
export const CODE_LINE = 23; // the editor's line height at CODE_SIZE (measured)
export const CODE_LINES = 30;
export const RING_LEAST = 0.05; // the least context share the send ring draws
export const CODE_ADVANCE = CODE_SIZE * 0.6; // Plex Mono's advance is 600 of 1000 units

// How many lines `line` takes wrapped at `cols` columns, as the editor wraps: at spaces where it can.
export function wrapped(line, cols) {
  if (line.length <= cols) return 1;
  let n = 1;
  let used = 0;
  for (const word of line.split(/(?<= )/)) {
    let w = word.length;
    if (used + w > cols && used > 0) { n += 1; used = 0; }
    while (w > cols) { n += 1; w -= cols; }
    used += w;
  }
  return n;
}

// The code's indent, in spaces, for the editor's guides (one guide per indent, not per two spaces).
export function indentOf(text) {
  const steps = (text ?? "").split("\n").map((l) => l.match(/^ +(?=\S)/)?.[0].length ?? 0).filter((n) => n > 0);
  const least = steps.length ? Math.min(...steps) : 2;
  return Math.min(8, Math.max(1, least));
}
// How often this writes what it measured, at most.
export const PERF_EVERY_MS = 10000;
// The most rows "/" shows at once.
export const MOST_ROWS = 8;
// The key context of the line's box: the line's keys (props.line_keys) are bound in it, over the input's own.
export const LINE_BOX = "CosmicLine";
export const LINE_CONTEXT = `${LINE_BOX} > Input`;
// The most places back and forward keep.
export const MOST_PLACES = 50;
// Before any chat, where no view says what the line offers and the layout names nothing (a layout copied by hand):
// starting one is all it can do. The layout carries cosmic's list (Herdr.functions).
export const START = [{ call: "/agent new", act: "new", about: "Start an agent; the rest of the line is its first prompt", word: "may" }];

// A name as one word of the line: "Open Code" -> "open-code".
export const slug = (name) => String(name).toLowerCase().trim().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");

// "Sat 3:27 PM", in this machine's zone: written out, as toLocaleString's options are not kept by every engine.
// The lists' groups, most done first, by herdr's status: finished and not looked at, waiting for the next prompt,
// waiting on an answer mid-turn, working, and no status yet (nothing reported, or no agent). One word each (Will).
export const GROUPS = [{ status: "done", name: "Ready" }, { status: "idle", name: "Idle" },
  { status: "blocked", name: "Asking" }, { status: "working", name: "Working" },
  { status: null, name: "New" }];
// A window narrower than this (a phone, a split) is narrow: the column keeps room at its sides for the rule and the
// input box that hang left of the text.
export const NARROW = 560;

// The lists' order (Will): grouped by status as GROUPS lists them, and in a group by when last active, newest first
// (a working row is active now, so it goes first).
export const lastActive = (r) => r.done ?? (r.status === "working" ? Date.now() : r.since ?? 0);
export const ordered = (rows) => [...GROUPS.map((g) => g.status), undefined].flatMap((status) => rows
  .filter((r) => status === undefined ? !GROUPS.some((g) => g.status === r.status) : r.status === status)
  .sort((x, y) => lastActive(y) - lastActive(x)));
// How long ago ms-since-1970 `at` was (Will: every time shown is relative): "now", "4m ago", "2h ago", "3d ago".
export const ago = (at) => {
  const s = Math.max(0, (Date.now() - at) / 1000);
  return s < 60 ? "now" : s < 3600 ? `${Math.floor(s / 60)}m ago` : s < 86400 ? `${Math.floor(s / 3600)}h ago`
    : `${Math.floor(s / 86400)}d ago`;
};
// How many rows a list group shows at first, and how many more each "Show more" adds (Will: up to about 5).
export const LIST_PAGE = 5;
// How often the time a chat was last seen is written down, at most.
export const SEEN_KEEP_MS = 5000;
// The lists' short form of [`ago`] (Will): "now", "4m", "2h", "3d".
// "now" is a working chat's word (Will): one done under a minute ago says 1m.
export const short = (at) => { const s = ago(at).replace(/ ago$/, ""); return s === "now" ? "1m" : s; };
// The lists' time column, before the title (Will: time, a tab, the title): wide enough for "59m" at 14 px, its
// words at its right edge; then the column of the unseen dot (Will), and the title.
export const TIME_COL = 52;
export const DOT_COL = 12;
// Times shown age once a minute: a draw then, only while one is on screen.
export const AGE_EVERY_MS = 60000;
export const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
  "November", "December"];
export const WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
// The whole date and time, as hovering a time shows it: "Sunday, December 6, 2026, 5:47 AM" (QuickJS ignores
// toLocaleString's options, so it is built here).
export const fullDate = (d) => `${WEEKDAYS[d.getDay()]}, ${MONTHS[d.getMonth()]} ${d.getDate()}, ${d.getFullYear()}, ` +
  `${d.getHours() % 12 || 12}:${String(d.getMinutes()).padStart(2, "0")} ${d.getHours() < 12 ? "AM" : "PM"}`;

// `items` with a "/" between each two, as in the breadcrumb.
// An ask's summary as words and paths: "Read /a/b.tl" -> [["Read", false], ["/a/b.tl", true]], so paths draw in mono.
export const asked_words = (summary) => {
  const m = /^(.*?)\s((?:~|\.{0,2})\/\S.*)$/.exec(summary);
  return m ? [[m[1], false], [m[2], true]].filter(([w]) => w) : [[summary, false]];
};
export const SKY_FLOOR = 0.05;
export const WORD_PITCH = 4; // px between the stars that spell cosmic (sampled from Plex Mono at 80 px every 4 px)
export const WORD_SKY = 320; // stars in the full sky the word comes out of
export const WORD_IN = 450; // ms the full sky takes to fade in
export const WORD_FADE = 1200; // ms the rest of that sky takes to fade as the word shows
export const WORD_SHOWS = 700; // ms the word takes to show in the middle
export const WORD_SLIDE = 900; // ms it takes to slide down to the box
export const WORD_DRIFT = 2400; // ms its stars take to drift apart to the sides
export const WORD_REVEAL = 750; // ms from the start: the word shows in the middle
export const WORD_DOWN = 2150; // ms from the start: it slides down
export const WORD_APART = 3250; // ms from the start: its stars drift apart and the box shows
export const BOX_CENTER_FROM_FOOT = 80; // px from the window's foot to the middle of the line's box
// All of `rows`: the picker shows MOST_ROWS of them at a time, around the one picked ([`picker`]).
export const capped = (rows) => rows;
// What a command does, in its first clause, cut near 50 characters at a word.
export const clause = (about) => {
  const first = String(about ?? "").split(/(?<=[.;:])\s|\s[(—-]\s?/)[0].replace(/[.;:]$/, "");
  if (first.length <= 52) return first;
  return first.slice(0, 50).replace(/\s+\S*$/, "") + "…";
};
// `text` as letters and digits alone, to know a prompt sent in the entry that shows it.
export const bare = (text) => text.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "");
// Whether prompt `p`, sent, still shows: until PENDING_MS after hc gave it to the terminal.
export const fresh = (p) => p.sent === null || Date.now() - p.sent < PENDING_MS;
// The mark that folds or opens what is under a line: after its words, at the right, as every fold has it (Will). The glyph
// sits low in its line: a box of its own, centred on the words, lifts it to their middle.
export const foldMark = (t, open) => div().flex_none().h(12).flex().items_center().text_size(10).line_height(12).text_color(t.dim)
  .relative().top(1).child(open ? "▾" : "▸");
export const slashed = (items) => items.flatMap((item, i) => i === 0 ? [item] : [div().child("/"), item]);

export const RECT = () => PathBuilder.fill().move_to("0%", "0%").line_to("100%", "0%").line_to("100%", "100%").line_to("0%", "100%")
  .close().build();
export const clear = (color) => color.slice(0, 7) + "00";
// A box filled with a gradient at `angle` (90: left to right, 180: top to bottom) from `from` to `to`.
export const shade = (angle, from, to) => window.paint_path(RECT(), Background.linear_gradient(angle, from, to))
  .absolute().top(0).left(0).size_full();

// A terminal's view file name, as Herdr.file_name makes it.
export const fileOf = (terminal) => terminal.replace(/[^A-Za-z0-9_-]/g, "_");
// A chat on another machine has the address `<machine>/t3`; its files are on that machine, named by `t3`.
// The chat's shell (/shell, ctrl-`): the lines it holds (history and screen) that fill its sky as a chat's context
// target fills a chat's, and how often this counts them.
export const SHELL_TARGET = 2000;
export const SHELL_EVERY_MS = 500;
// The window that holds the shell, kept in shared state by this name, so a reload of this mod can take away the one
// the last load left. herdr keeps a named window where it was, so its name carries where it stands: a resize opens
// a new one in its place.
export const SHELL_WINDOW = "cosmic.shell.window";
// How far in from the box's border the shell's terminal starts, past its rounded corners.
export const SHELL_INSET = 6;
// The last name of path `p`: "/usr/bin/cosmic" -> "cosmic".
export const baseName = (p) => String(p).slice(String(p).lastIndexOf("/") + 1);
export const machineOf = (terminal) => terminal.includes("/") ? terminal.slice(0, terminal.indexOf("/")) : null;
export const localOf = (terminal) => terminal.includes("/") ? terminal.slice(terminal.indexOf("/") + 1) : terminal;
// The room a popped-out image leaves around it, px.
export const POP_MARGIN = 48;
// The popped image's zoom: at most this many times its own pixels; a wheel or pinch step's share per pixel.
export const ZOOM_MOST = 8;
export const ZOOM_PER_PX = 0.004;
// A press that moves more than this many px pans; less is a click (a comment).
export const DRAG_PX = 4;
// A comment's pin, and its box beside it.
export const PIN = 20;
export const NOTE_W = 280;
// A file's path as the chat reads it: an attached file's copy on the chat's machine (`line`), else its own.
export const sentPath = (file) => file.line ?? file.path;
// Comments as the prompt's lines (doc/guides/herdr-contract.md, what the mod types): on an image, a file's words or
// the chat's own words; cosmic tells the model what each is on (Attach.expand). One line each: its words end at the
// line's end.
// A note's words go only up to NOTE_WORDS_MOST bytes (else none: cosmic reads the bytes), a quote's up to QUOTE_MOST
// characters (all the model is shown).
export const NOTE_WORDS_MOST = 4096;
export const QUOTE_MOST = 300;
export const pointLines = (points) => points.map((pt) => pt.kind === "chat"
  ? `[quote ${pt.who} ${JSON.stringify(Array.from(pt.words).slice(0, QUOTE_MOST).join(""))}] ${pt.text}\n`
  : pt.kind === "text"
  ? `[note ${sentPath(pt.file)} ${pt.start} ${pt.stop} ${JSON.stringify(pt.stop - pt.start > NOTE_WORDS_MOST ? "" : pt.words)}] ${pt.text}\n`
  : `[point ${sentPath(pt.file)} ${pt.x} ${pt.y}] ${pt.text}\n`).join("");
// What a comment is on, for its chip's tooltip: the image and pixel, the file's lines and words, or whose words.
export const describe = (pt, name) => pt.kind === "chat" ? `${whose(pt.who)}, on "${pt.quote}"`
  : pt.kind === "text" ? `${name}${pt.line > 0 ? ` line ${pt.line}${pt.last_line > pt.line ? `-${pt.last_line}` : ""}` : ""}, on "${pt.quote}"`
  : `${name} at ${pt.x}, ${pt.y}`;
// Why comments kept for one chat are not sent to (or added to from) another.
export const OTHER_CHATS = "these comments are another chat's: send them there or take them off";
// `words` on one line and cut, for a chip.
export const chipWords = (words) => words.replace(/\s+/g, " ").trim().slice(0, 120);
// What a comment on the chat's own words names: whose words they are.
export const whose = (who) => who === "prompt" ? "your prompt" : "reply";
// The UTF-8 bytes of `s`: cosmic counts a text comment's place in bytes, a selection comes in UTF-16 units.
export const utf8Bytes = (s) => { let n = 0; for (const ch of s) { const c = ch.codePointAt(0); n += c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4; } return n; };
// Where `words` are in `text` nearest the index `near` (UTF-16); -1 where they are not there.
export const nearestIndex = (text, words, near) => {
  let best = -1;
  for (let at = text.indexOf(words); at >= 0; at = text.indexOf(words, at + 1)) {
    if (best < 0 || Math.abs(at - near) < Math.abs(best - near)) best = at;
    if (at >= near) break;
  }
  return best;
};
// The index in `source` of index `i` in `shown`, the same words that may lack the \r of each \r\n.
export const sourceIndex = (source, shown, i) => {
  if (source === shown) return i;
  let s = 0;
  for (let k = 0; k < i && s < source.length; k++, s++) {
    if (source[s] === "\r" && shown[k] !== "\r") s++;
  }
  return s;
};
// The reader's width, how often it looks again at the file it shows (it may change as the model edits it), and how
// long one look may take.
export const READER_W = 760;
export const READER_EVERY_MS = 1500;
export const DOC_WAIT = 10000;
export const layer = (path, color) => window.paint_path(path, color).absolute().top(0).left(0).size_full();
// Send-ring glyphs: each set draws send (idle, words typed), steer (a turn running, words typed), stop (a turn
// running, nothing typed). c is the ring's centre; strokes 1.5 px as the + is.
export const S = 1.5;
export const up = (c) => PathBuilder.stroke(S).move_to(c, c + 5).line_to(c, c - 5).move_to(c - 4, c - 1).line_to(c, c - 5).line_to(c + 4, c - 1).build();
export const square = (c) => PathBuilder.fill().add_polygon([[c - 4, c - 4], [c + 4, c - 4], [c + 4, c + 4], [c - 4, c + 4]], true).build();
export const star4 = (c, r, k) => PathBuilder.fill().add_polygon([[c, c - r], [c + k, c - k], [c + r, c], [c + k, c + k], [c, c + r], [c - k, c + k], [c - r, c], [c - k, c - k]], true).build();
// The c-star, cosmic's mark (Will): IBM Plex Mono Regular's "c" (its outline, traced from IBMPlexMono-Regular.ttf in
// font units, y down, ink box C_W by C_H) with the send ring's star in its bowl. One shape, used wherever the mark
// shows; cstar.svg beside this file is the same shape for anything outside the mod.
export const C_W = 432;
export const C_H = 540;
export const C_GLYPH = [["M",234,540],["Q",178,540,134.5,520.5],["Q",91,501,61.0,466.0],["Q",31,431,15.5,381.0],["Q",0,331,0,270],["Q",0,209,16.0,159.0],["Q",32,109,62.0,73.5],["Q",92,38,135.0,19.0],["Q",178,0,233,0],["Q",308,0,355.0,33.0],["Q",402,66,424,119],["L",360,153],["Q",346,113,313.5,91.0],["Q",281,69,233,69],["Q",198,69,170.5,80.5],["Q",143,92,124.0,113.0],["Q",105,134,95.5,163.0],["Q",86,192,86,226],["L",86,314],["Q",86,348,95.5,377.0],["Q",105,406,124.0,427.0],["Q",143,448,171.0,459.5],["Q",199,471,235,471],["Q",287,471,321.0,447.0],["Q",355,423,375,381],["L",432,420],["Q",409,472,360.5,506.0],["Q",312,540,234,540],["Z"]];
// The star's centre and size in the same units: the c's own centre, as large as its bowl holds.
export const C_STAR = [234, 270, 115, 32];
// The mark's paths in a box `size` px tall (and size wide: the ink is centred across it).
export const cstarPaths = (size) => {
  const s = size / C_H, dx = (size - C_W * s) / 2;
  const x = (u) => dx + u * s, y = (u) => u * s;
  let b = PathBuilder.fill();
  for (const [op, ...a] of C_GLYPH) {
    if (op === "M") b = b.move_to(x(a[0]), y(a[1]));
    else if (op === "L") b = b.line_to(x(a[0]), y(a[1]));
    else if (op === "Q") b = b.curve_to(x(a[2]), y(a[3]), x(a[0]), y(a[1]));
    else b = b.close();
  }
  const [cx, cy, r, k] = C_STAR;
  const X = x(cx), Y = y(cy), R = r * s, K = k * s;
  const star = PathBuilder.fill().add_polygon([[X, Y - R], [X + K, Y - K], [X + R, Y], [X + K, Y + K], [X, Y + R], [X - K, Y + K],
    [X - R, Y], [X - K, Y - K]], true).build();
  return [b.build(), star];
};
// The star alone (the c-star's, in a box `size` px square): the last-read rule's mark (Will: the star, no c).
export const starMark = (size, color) => div().relative().flex_none().size(size)
  .child(layer(star4(size / 2, size / 2, size / 2 * C_STAR[3] / C_STAR[2]), color));
export const cstar = (size, color) => div().relative().flex_none().size(size)
  .children(cstarPaths(size).map((path) => layer(path, color)));
// The set the ring draws (Will picks among them).
export const GLYPHS = "star";
// Dots drawn on each side of the last-read rule: enough for the widest column.
export const RULE_DOTS = 160;
export const GLYPH_SETS = {
  arrow: {
    send: (c) => [up(c)],
    // Bent: words that join the turn going on.
    steer: (c) => [PathBuilder.stroke(S).move_to(c - 4, c + 5).line_to(c - 4, c + 1).cubic_bezier_to(c + 4, c - 4, c - 4, c - 3, c - 1, c - 4)
      .build(), PathBuilder.stroke(S).move_to(c + 1, c - 7).line_to(c + 4, c - 4).line_to(c + 1, c - 1).build()],
    stop: (c) => [square(c)],
  },
  star: {
    send: (c) => [star4(c, 6, 1.6)],
    // A small star beside the large one's place: words that join.
    steer: (c) => [star4(c - 1.5, 4, 1.1), PathBuilder.fill().add_polygon([[c + 4.5, c - 6.5], [c + 5.2, c - 5.2], [c + 6.5, c - 4.5], [c + 5.2, c - 3.8], [c + 4.5, c - 2.5], [c + 3.8, c - 3.8], [c + 2.5, c - 4.5], [c + 3.8, c - 5.2]], true).build()],
    stop: (c) => [square(c)],
  },
  comet: {
    send: (c) => [up(c)],
    // A comet: a head and its tail, crossing into the turn.
    steer: (c) => [PathBuilder.fill().move_to(c + 3, c - 3).arc_to(2.5, 2.5, 0, false, true, c + 3, c + 2).arc_to(2.5, 2.5, 0, false, true, c + 3, c - 3).build(),
      PathBuilder.stroke(S).move_to(c + 1, c + 1).line_to(c - 5, c + 6).move_to(c + 2, c - 2).line_to(c - 4, c + 1).build()],
    stop: (c) => [square(c)],
  },
  rocket: {
    send: (c) => [PathBuilder.stroke(2).move_to(c - 5, c + 2).line_to(c, c - 3).line_to(c + 5, c + 2).build()],
    steer: (c) => [PathBuilder.stroke(2).move_to(c - 5, c + 4).line_to(c, c - 1).line_to(c + 5, c + 4).move_to(c - 5, c - 1).line_to(c, c - 6).line_to(c + 5, c - 1).build()],
    stop: (c) => [PathBuilder.fill().add_polygon([[c - 4, c - 4], [c - 1, c - 4], [c - 1, c + 4], [c - 4, c + 4]], true).add_polygon([[c + 1, c - 4], [c + 4, c - 4], [c + 4, c + 4], [c + 1, c + 4]], true).build()],
  },
};
export const now = () => Date.now();

// A tally of milliseconds: how many, their sum and the most.
export const tally = () => ({ n: 0, ms: 0, most: 0 });
export const count = (t, ms) => { t.n += 1; t.ms += ms; t.most = Math.max(t.most, ms); };
export const summed = (t) => ({ n: t.n, avg_ms: t.n ? +(t.ms / t.n).toFixed(2) : 0, most_ms: +t.most.toFixed(2) });

// render's frame: set while a draw runs, so herdr's state is asked once a draw.
export const framed = (f) => { frame = f; };

// Puts each part's methods on the view's prototype. A name taken twice is an error, not a silent replace (a
// second `show` once replaced show(mode) and broke /agents and /spaces).
export const mix = (View, ...parts) => {
  for (const part of parts) {
    for (const name of Object.keys(part)) {
      if (Object.prototype.hasOwnProperty.call(View.prototype, name)) throw new Error(`cosmic: two methods named ${name}`);
      Object.defineProperty(View.prototype, name, { value: part[name], writable: true, configurable: true });
    }
  }
};

export { View, div, image, PathBuilder, Background, v_flex, h_flex, ScrollHandle, TextareaState, Textarea, InputState, Input, TextView, EditorState, Editor, shared, shown_window, hostAgents, hostSpaces, panes, hostFocused, theme, props, run, hc, readTextFile, writeTextFile, watchFolder, checking, nextCommand, commands, settings, terminals, setAgentOrder, exec, themes, knownAgents, pickFiles, openOverlay, closeOverlay, terminalRows, setShared, sky, seedOf, TWINKLE, meteor, streak, TAIL, spelled, drift, scattered };
