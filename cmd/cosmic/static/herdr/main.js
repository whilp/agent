// Cosmic: the whole chat with a cosmic agent (or Claude Code in bridge mode), as one view and one line. The agent
// runs in a herdr-core terminal that nothing shows: it writes its session as a view in the folder the layout names
// (props.dir), which this draws, and this sends what is typed with `hc send` (a bracketed paste the chat reads as one
// prompt). All this knows of cosmic is doc/guides/internal/herdr-contract.md.
//
// Layers: cosmic decides what a chat says and offers (entries as Markdown, run summaries, the context's share,
// the place, the line's functions: Herdr.view in cosmic). This draws it and does what only
// herdr can: watch the folder, send keys, start and show chats. Colors are theme() names only, so any herdr
// theme restyles it; the layout picks one.
//
// Perf: each view says when cosmic wrote it and what the one before cost (perf). This keeps what reading,
// parsing and drawing cost here, and the lag from cosmic's write to its draw, in the layout's perf folder (props.perf),
// as <terminal>.ui.json, beside cosmic's own lines (<terminal>.jsonl, one a turn).
//
// Written by `cosmic agent herdr`; a copy you edit stays yours (cosmic stops updating it).

import { View, div, PathBuilder, Background } from "gpui-kit";
import { v_flex, h_flex, Popup, ScrollHandle, TextareaState, Textarea, InputState, Input, TextView, Editor } from "gpui-base";
import { shared, window as shown_window, agents as hostAgents, spaces as hostSpaces, panes, focused as hostFocused, theme, props, run, hc, readTextFile, writeTextFile, watchFolder, checking, nextCommand,
  commands, settings, terminals, setAgentOrder, exec, themes, knownAgents, pickFiles, openOverlay, closeOverlay,
  terminalRows, setShared, layoutOptions, layout as hostLayout } from "herdr";
// herdr's state, asked once a draw: each call crosses into the host, and a draw asked it dozens of times (renders
// near 70 ms, some interrupted). Outside a draw, each call asks afresh.
let frame = null;
const agents = () => (frame ? (frame.agents ??= hostAgents()) : hostAgents());
const spaces = () => (frame ? (frame.spaces ??= hostSpaces()) : hostSpaces());
const focused = () => (frame ? (frame.focused === undefined ? (frame.focused = hostFocused()) : frame.focused) : hostFocused());
import { Reader, PIN, NOTE_W, DOC_WAIT, READER_EVERY_MS, utf8Bytes } from "./reader.js";
import { MONO, RADIUS, RADIUS_BOX, LEADING, CODE_SIZE, codeState, selected } from "./ui.js";
import { sky, seedOf, TWINKLE, WAVES, BANDS, meteor, streak, TAIL, spelled, drift, scattered } from "./sky.js";

// One left edge holds all text; what has a ground (a code view, a picked row) hangs out by its padding, PAD, so its
// text still starts there. Rules hang in the margin left of it; fold marks (▸/▾) stand at the right, after a line's words (Will).
const PAD = 12; const EDITOR_INSET = 6;
// Where a dot hangs, left of the edge, and where the rule beside open runs stands (as the prompt's does).
const MARK = 12;
const RULE = 16;
// The most lines of an ask's code shown above the line.
const ASK_LINES = 6;
// How long a notification shows in place of the line under the input box, unless it says.
const TOAST_MS = 6000;
// How long a prompt sent shows, once hc has typed it, before any view does (the chat may take it as a function and
// show none).
const PENDING_MS = 15000;
// What the line says where a new chat would start in the home folder, which a cosmic chat refuses (herdr's first
// space is there): herdr keeps each space's folder, so the way on is a space in a project folder.
const HOME_NOTE = "chats can't start in your home folder: make a space for a project with /space new ~/src/api";
// How long a chat started keeps the log on its first prompt, until its own view shows.
const STARTING_MS = 4000;
// The height of the line under the input box, which a notification's bar stands in for.
const FOOT_LINE = 18;
const SANS = "IBM Plex Sans";
// The layout's stack that shows the chat or its own terminal (layout.json), its two children, and the shared state
// the bar sets when it goes back to the chat.
const VIEW_STACK = "main";
const VIEW_CHAT = "chat";
const VIEW_TERMINAL = "term";
const VIEW_BELOW = "below";
const VIEW_BELOW_BODY = "below-body";
const VIEW_BACK = "cosmic.view.back";
const VIEW_COMMAND = "cosmic.view.command";
// How often /agent asks cosmic again for the sessions services keep (cosmic agent herdr sessions).
const KEPT_EVERY_MS = 15000;
// The measure: 600 px holds about 75 characters of 16 px Plex Sans, inside the 45 to 90 a line that reads well;
// lines that long want a line height near 1.45.
const MEASURE = 600;
// The send button: a ring of RING px around the return glyph, filling as the context nears its target.
const RING = 28;
const STROKE = 2;
// The shadows over the log's top and bottom, which text scrolls under; the stars fade out on their own as they
// near the column (sky.js), so the column has no ground and the window's canvas shows through.
const SHADE = 40;
// The most rows the line's box grows to before it scrolls.
const LINE_ROWS = 10;
// A list's sky, as a share of a chat's context (a chat's grows with it), and how long a new screen's sky fades in.
const LIST_SKY = 0.35;
const SKY_IN = 700;
const SKY_BURST = 450; // ms a dropped sky's stars take to flare before it fades to its new level
const SKY_FADE = 2400; // ms a sky takes to fade to its new level after a jump (a compacted chat)
// The log draws only the newest LOG_TAIL entries, and LOG_TAIL more each time the person scrolls to its top: a render and a
// frame's layout cost grows with every row drawn (16 ms at 400 entries, 4 ms at 50), wherever the log is scrolled.
const LOG_TAIL = 60;
// The window's top strip, under the macOS buttons, where the layout draws no system title bar: the sky goes up into
// it and dragging it moves the window (layout.json).
const TOP_BAR = 36;
// How near the log's top (px) a scroll draws the earlier entries.
const NEAR_TOP = 200;
// The most entries the log draws, however far back the person scrolls: past ~1000 a render outruns herdr's deadline.
// Past it the window slides: drawing earlier entries stops drawing the newest, and scrolling down draws them again.
const MOST_DRAWN = 480;
// How many chats keep their scroll place (a handle each, made in init: none can be made while drawing).
const SPOTS = 12;
const SETTLE_MS = 400;
const CODE_LINE = 23; // the editor's line height at CODE_SIZE (measured)
const CODE_LINES = 30;
const RING_LEAST = 0.05; // the least context share the send ring draws
const CODE_ADVANCE = CODE_SIZE * 0.6; // Plex Mono's advance is 600 of 1000 units

// How many lines `line` takes wrapped at `cols` columns, as the editor wraps: at spaces where it can.
function wrapped(line, cols) {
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

// How often this writes what it measured, at most.
const PERF_EVERY_MS = 10000;
// The most rows "/" shows at once.
const MOST_ROWS = 8;
// The key context of the line's box: the line's keys (props.line_keys) are bound in it, over the input's own.
const LINE_BOX = "CosmicLine";
// The line's context while Up and Down move through rows ("/" lists them, or a list shows): only there are they
// cosmic's. Elsewhere the box keeps them, and moves by the lines it draws, a wrapped line's too (t4z).
const LINE_PICK = "CosmicLinePick";
const LINE_CONTEXT = `${LINE_BOX} > Input`;
const PICK_CONTEXT = `${LINE_PICK} > Input`;
// The most places back and forward keep.
const MOST_PLACES = 50;
// Before any chat, where no view says what the line offers and the layout names nothing (a layout copied by hand):
// starting one is all it can do. The layout carries cosmic's list (Herdr.functions).
const START = [{ call: "/tab new", act: "new", about: "Start an agent; the rest of the line is its first prompt", word: "may" }];

// A name as one word of the line: "Open Code" -> "open-code".
const slug = (name) => String(name).toLowerCase().trim().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");

// "Sat 3:27 PM", in this machine's zone: written out, as toLocaleString's options are not kept by every engine.
// The lists' groups, most done first, by herdr's status: finished and not looked at, waiting for the next prompt,
// waiting on an answer mid-turn, working, and no status yet (nothing reported, or no agent). One word each (Will).
const GROUPS = [{ status: "done", name: "Ready" }, { status: "idle", name: "Idle" },
  { status: "blocked", name: "Asking" }, { status: "working", name: "Working" },
  { status: null, name: "New" }];
// A window narrower than this (a phone, a split) is narrow: the column keeps room at its sides for the rule and the
// input box that hang left of the text.
const NARROW = 560;

// The lists' order (Will): grouped by status as GROUPS lists them, and in a group by when last active, newest first
// (a working row is active now, so it goes first).
const lastActive = (r) => r.done ?? (r.status === "working" ? Date.now() : r.since ?? 0);
const ordered = (rows) => [...GROUPS.map((g) => g.status), undefined].flatMap((status) => rows
  .filter((r) => status === undefined ? !GROUPS.some((g) => g.status === r.status) : r.status === status)
  .sort((x, y) => lastActive(y) - lastActive(x)));
// How long ago ms-since-1970 `at` was (Will: every time shown is relative): "now", "4m ago", "2h ago", "3d ago".
const ago = (at) => {
  const s = Math.max(0, (Date.now() - at) / 1000);
  return s < 60 ? "now" : s < 3600 ? `${Math.floor(s / 60)}m ago` : s < 86400 ? `${Math.floor(s / 3600)}h ago`
    : `${Math.floor(s / 86400)}d ago`;
};
// How many rows a list group shows at first, and how many more each "Show more" adds (Will: up to about 5).
const LIST_PAGE = 5;
// How often the time a chat was last seen is written down, at most.
const SEEN_KEEP_MS = 5000;
// The lists' short form of [`ago`] (Will): "now", "4m", "2h", "3d".
// "now" is a working chat's word (Will): one done under a minute ago says 1m.
const short = (at) => { const s = ago(at).replace(/ ago$/, ""); return s === "now" ? "1m" : s; };
// The lists' time column, before the title (Will: time, a tab, the title): wide enough for "59m" at 14 px, its
// words at its right edge; then the column of the unseen dot (Will), and the title.
const TIME_COL = 52;
const DOT_COL = 12;
// Times shown age once a minute: a draw then, only while one is on screen.
const AGE_EVERY_MS = 60000;
const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
  "November", "December"];
const WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
// The whole date and time, as hovering a time shows it: "Sunday, December 6, 2026, 5:47 AM" (QuickJS ignores
// toLocaleString's options, so it is built here).
const fullDate = (d) => `${WEEKDAYS[d.getDay()]}, ${MONTHS[d.getMonth()]} ${d.getDate()}, ${d.getFullYear()}, ` +
  `${d.getHours() % 12 || 12}:${String(d.getMinutes()).padStart(2, "0")} ${d.getHours() < 12 ? "AM" : "PM"}`;

// `items` with a "/" between each two, as in the breadcrumb.
// An ask's summary as words and paths: "Read /a/b.tl" -> [["Read", false], ["/a/b.tl", true]], so paths draw in mono.
const asked_words = (summary) => {
  const m = /^(.*?)\s((?:~|\.{0,2})\/\S.*)$/.exec(summary);
  return m ? [[m[1], false], [m[2], true]].filter(([w]) => w) : [[summary, false]];
};
const SKY_FLOOR = 0.05;
const WORD_PITCH = 4; // px between the stars that spell cosmic (sampled from Plex Mono at 80 px every 4 px)
const WORD_SKY = 320; // stars in the full sky the word comes out of
const WORD_IN = 450; // ms the full sky takes to fade in
const WORD_FADE = 1200; // ms the rest of that sky takes to fade as the word shows
const WORD_SHOWS = 700; // ms the word takes to show in the middle
const WORD_SLIDE = 900; // ms it takes to slide down to the box
const WORD_DRIFT = 2400; // ms its stars take to drift apart to the sides
const WORD_REVEAL = 750; // ms from the start: the word shows in the middle
const WORD_DOWN = 2150; // ms from the start: it slides down
const WORD_APART = 3250; // ms from the start: its stars drift apart and the box shows
const BOX_CENTER_FROM_FOOT = 80; // px from the window's foot to the middle of the line's box
// All of `rows`: the picker shows MOST_ROWS of them at a time, around the one picked ([`picker`]).
const capped = (rows) => rows;
// What a command does, in its first clause, cut near 50 characters at a word.
const clause = (about) => {
  const first = String(about ?? "").split(/(?<=[.;:])\s|\s[(—-]\s?/)[0].replace(/[.;:]$/, "");
  if (first.length <= 52) return first;
  return first.slice(0, 50).replace(/\s+\S*$/, "") + "…";
};
// `text` as letters and digits alone, to know a prompt sent in the entry that shows it.
const bare = (text) => text.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "");
// Whether prompt `p`, sent, still shows: until PENDING_MS after hc gave it to the terminal.
const fresh = (p) => p.sent === null || Date.now() - p.sent < PENDING_MS;
// The mark that folds or opens what is under a line: after its words, at the right, as every fold has it (Will). The glyph
// sits low in its line: a box of its own, centred on the words, lifts it to their middle.
const foldMark = (t, open) => div().flex_none().h(12).flex().items_center().text_size(10).line_height(12).text_color(t.dim)
  .relative().top(1).child(open ? "▾" : "▸");
const slashed = (items) => items.flatMap((item, i) => i === 0 ? [item] : [div().child("/"), item]);

const RECT = () => PathBuilder.fill().move_to("0%", "0%").line_to("100%", "0%").line_to("100%", "100%").line_to("0%", "100%")
  .close().build();
const clear = (color) => color.slice(0, 7) + "00";
// A box filled with a gradient at `angle` (90: left to right, 180: top to bottom) from `from` to `to`.
const shade = (angle, from, to) => window.paint_path(RECT(), Background.linear_gradient(angle, from, to))
  .absolute().top(0).left(0).size_full();

// A terminal's view file name, as Herdr.file_name makes it.
const fileOf = (terminal) => terminal.replace(/[^A-Za-z0-9_-]/g, "_");
// A chat on another machine has the address `<machine>/t3`; its files are on that machine, named by `t3`.
// The chat's shell (/shell, ctrl-`): the lines it holds (history and screen) that fill its sky as a chat's context
// target fills a chat's, and how often this counts them.
const SHELL_TARGET = 2000;
const SHELL_EVERY_MS = 500;
// The window that holds the shell, kept in shared state by this name, so a reload of this mod can take away the one
// the last load left. herdr keeps a named window where it was, so its name carries where it stands: a resize opens
// a new one in its place.
const SHELL_WINDOW = "cosmic.shell.window";
// How far in from the box's border the shell's terminal starts, past its rounded corners.
const SHELL_INSET = 6;
// The last name of path `p`: "/usr/bin/cosmic" -> "cosmic".
const baseName = (p) => String(p).slice(String(p).lastIndexOf("/") + 1);
const machineOf = (terminal) => terminal.includes("/") ? terminal.slice(0, terminal.indexOf("/")) : null;
const localOf = (terminal) => terminal.includes("/") ? terminal.slice(terminal.indexOf("/") + 1) : terminal;
// A file's path as the chat reads it: an attached file's copy on the chat's machine (`line`), else its own.
const sentPath = (file) => file.line ?? file.path;
// Comments as the prompt's lines (doc/guides/internal/herdr-contract.md, what the mod types): on an image, a file's words or
// the chat's own words; cosmic tells the model what each is on (Attach.expand). One line each: its words end at the
// line's end.
// A note's words go only up to NOTE_WORDS_MOST bytes (else none: cosmic reads the bytes), a quote's up to QUOTE_MOST
// characters (all the model is shown).
const NOTE_WORDS_MOST = 4096;
const QUOTE_MOST = 300;
const pointLines = (points) => points.map((pt) => pt.kind === "chat"
  ? `[quote ${pt.who} ${JSON.stringify(Array.from(pt.words).slice(0, QUOTE_MOST).join(""))}] ${pt.text}\n`
  : pt.kind === "text"
  ? `[note ${sentPath(pt.file)} ${pt.start} ${pt.stop} ${JSON.stringify(pt.stop - pt.start > NOTE_WORDS_MOST ? "" : pt.words)}] ${pt.text}\n`
  : `[point ${sentPath(pt.file)} ${pt.x} ${pt.y}] ${pt.text}\n`).join("");
// What a comment is on, for its box shown whole: the image and pixel, the file's lines and words, or whose words.
const describe = (pt, name) => pt.kind === "chat" ? `${whose(pt.who)}, on "${pt.quote}"`
  : pt.kind === "text" ? `${name}${pt.line > 0 ? ` line ${pt.line}${pt.last_line > pt.line ? `-${pt.last_line}` : ""}` : ""}, on "${pt.quote}"`
  : `${name} at ${pt.x}, ${pt.y}`;
// Why comments kept for one chat are not sent to (or added to from) another.
const OTHER_CHATS = "these comments are another chat's: send them there or take them off";
// `words` on one line and cut, for a chip.
const chipWords = (words) => words.replace(/\s+/g, " ").trim().slice(0, 120);
// What a comment on the chat's own words names: whose words they are.
const whose = (who) => who === "prompt" ? "your prompt" : "reply";
// Where `words` are in `text` nearest the index `near` (UTF-16); -1 where they are not there.
const nearestIndex = (text, words, near) => {
  let best = -1;
  for (let at = text.indexOf(words); at >= 0; at = text.indexOf(words, at + 1)) {
    if (best < 0 || Math.abs(at - near) < Math.abs(best - near)) best = at;
    if (at >= near) break;
  }
  return best;
};
const layer = (path, color) => window.paint_path(path, color).absolute().top(0).left(0).size_full();
// Send-ring glyphs: each set draws send (idle, words typed), steer (a turn running, words typed), stop (a turn
// running, nothing typed). c is the ring's centre; strokes 1.5 px as the + is.
const S = 1.5;
const up = (c) => PathBuilder.stroke(S).move_to(c, c + 5).line_to(c, c - 5).move_to(c - 4, c - 1).line_to(c, c - 5).line_to(c + 4, c - 1).build();
const square = (c) => PathBuilder.fill().add_polygon([[c - 4, c - 4], [c + 4, c - 4], [c + 4, c + 4], [c - 4, c + 4]], true).build();
const star4 = (c, r, k) => PathBuilder.fill().add_polygon([[c, c - r], [c + k, c - k], [c + r, c], [c + k, c + k], [c, c + r], [c - k, c + k], [c - r, c], [c - k, c - k]], true).build();
// The c-star, cosmic's mark (Will): IBM Plex Mono Regular's "c" (its outline, traced from IBMPlexMono-Regular.ttf in
// font units, y down, ink box C_W by C_H) with the send ring's star in its bowl. One shape, used wherever the mark
// shows; cstar.svg beside this file is the same shape for anything outside the mod.
const C_W = 432;
const C_H = 540;
const C_GLYPH = [["M",234,540],["Q",178,540,134.5,520.5],["Q",91,501,61.0,466.0],["Q",31,431,15.5,381.0],["Q",0,331,0,270],["Q",0,209,16.0,159.0],["Q",32,109,62.0,73.5],["Q",92,38,135.0,19.0],["Q",178,0,233,0],["Q",308,0,355.0,33.0],["Q",402,66,424,119],["L",360,153],["Q",346,113,313.5,91.0],["Q",281,69,233,69],["Q",198,69,170.5,80.5],["Q",143,92,124.0,113.0],["Q",105,134,95.5,163.0],["Q",86,192,86,226],["L",86,314],["Q",86,348,95.5,377.0],["Q",105,406,124.0,427.0],["Q",143,448,171.0,459.5],["Q",199,471,235,471],["Q",287,471,321.0,447.0],["Q",355,423,375,381],["L",432,420],["Q",409,472,360.5,506.0],["Q",312,540,234,540],["Z"]];
// The star's centre and size in the same units: the c's own centre, as large as its bowl holds.
const C_STAR = [234, 270, 115, 32];
// The mark's paths in a box `size` px tall (and size wide: the ink is centred across it).
const cstarPaths = (size) => {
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
const starMark = (size, color) => div().relative().flex_none().size(size)
  .child(layer(star4(size / 2, size / 2, size / 2 * C_STAR[3] / C_STAR[2]), color));
const cstar = (size, color) => div().relative().flex_none().size(size)
  .children(cstarPaths(size).map((path) => layer(path, color)));
// The set the ring draws (Will picks among them).
const GLYPHS = "star";
// Dots drawn on each side of the last-read rule: enough for the widest column.
const RULE_DOTS = 160;
const GLYPH_SETS = {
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
const now = () => Date.now();

// A tally of milliseconds: how many, their sum and the most.
const tally = () => ({ n: 0, ms: 0, most: 0 });
const count = (t, ms) => { t.n += 1; t.ms += ms; t.most = Math.max(t.most, ms); };
const summed = (t) => ({ n: t.n, avg_ms: t.n ? +(t.ms / t.n).toFixed(2) : 0, most_ms: +t.most.toFixed(2) });

export default class Cosmic extends View {
  init(_props, cx) {
    const p = props() ?? {};
    // The terminal's bar (props.role "bar", under the chat's own terminal in the layout's stack): it draws one line
    // and takes the layout's commands while the terminal shows, as the chat's copy is hidden then.
    if (p.role === "bar") return this.initBar(cx);
    // The margins beside the terminal under the line (props.role "pad"), which keep it the width of the chat's box.
    if (p.role === "pad") { this.pad = true; return; }
    // The layout's props are all the mod knows of cosmic (doc/guides/internal/herdr-contract.md): `cosmic agent herdr`
    // writes them. Without them there is nothing to read, and the line says how to get them.
    this.dir = typeof p.dir === "string" ? p.dir : null;
    this.perfDir = typeof p.perf === "string" ? p.perf : null;
    this.argv = Array.isArray(p.argv) && p.argv.length > 0 ? p.argv : null;
    // The app name the chats cosmic writes views of report to herdr (OSC 7501), whatever agent answers in them.
    this.app = typeof p.app === "string" ? p.app : null;
    // Every app name a chat of any kind reports (bridge mode: claude-code, as Claude Code alone does too).
    this.apps = Array.isArray(p.apps) ? p.apps.filter((x) => typeof x === "string") : [];
    this.views = {}; // terminal -> its view, null while none is read
    this.dirs = {}; // machine -> its views folder, as its cosmic says (`cosmic agent herdr wait`)
    this.polling = new Set(); // the machines whose views a long poll follows
    this.steps = {}; // terminal -> the tenths of its context target passed, for the shooting stars
    this.editors = new Map(); // key -> { text, state }: the code views, made outside render and freed when gone
    this.texts = {}; // terminal -> the text last parsed, to skip parsing an unchanged file
    this.seqs = {}; // terminal -> the perf.seq of the view last read
    // Prompts sent that no view shows yet, drawn at once at the log's end ({terminal, text, at}; terminal null: the
    // first prompt of a chat starting), so Enter shows its words before hc and the chat answer.
    this.pending = [];
    // terminal -> the number of the newest view read begun, and of the newest one drawn.
    this.loads = {};
    this.loaded = {};
    this.skews = {}; // terminal on another machine -> ms its clock is ahead of this one's
    this.sends = {}; // terminal -> the hc send to it going on, which the next waits for

    this.lives = {}; // terminal -> the words streaming in (its .live.json), null when none
    this.liveTexts = {}; // terminal -> the live text last parsed
    this.renamed = {}; // tab id -> "" once looked at (unnameTabs)
    this.open = {}; // terminal:entry id -> a run group or run shown open; also folds in the lists
    this.paged = {}; // a list group's key -> how many of its rows show (LIST_PAGE more at each "Show more")
    this.hovered = null; // the block under the pointer (a prompt, a reply), whose time and Copy show
    this.hoveredRow = null; // the id of the row under the pointer: leaving it, and no other, clears `hovered`
    this.overTime = null; // the time under the pointer, which shows its whole date
    this.overCode = null; // the code view under the pointer, whose Copy shows
    this.copied = null; // the code view just copied, which says so for a moment
    this.overFold = null; // the run line under the pointer, whose start time and Copy show
    this.shown = {};
    this.tail = LOG_TAIL; // how many entries the log draws (grows on a scroll to its top, up to MOST_DRAWN)
    this.skip = 0; // how many of the newest entries the log does not draw, scrolled back past MOST_DRAWN
    this.grown = null; // the id of an entry drawn before the window moved, to show it again after
    this.pages = {}; // terminal -> file -> {bytes, entries, earlier}: the pages read (a page never changes)
    this.paging = false; // a page is being read
    this.unreadable = new Set(); // terminal:file of pages that could not be read, not tried again on their own
    this.note = this.dir && this.argv ? "" : "this layout lacks the contract's props: run cosmic agent herdr to install it";
    this.okNote = null; // a note that tells what was done (drawn dim), not what went wrong
    this.reveal = null; // the entry id of a row whose fold just opened: the log shows what opened
    // Where the person last read each chat (Will): address -> the id of the newest entry they had on screen, kept
    // beside the views. A chat opened again draws a rule after that entry and starts there ([`log`]).
    this.readTo = {};
    this.placeText = null;
    if (this.dir && !checking()) readTextFile(`${this.dir}/chats.place`).then((text) => {
      this.placeText = text;
      try { this.readTo = { ...(text ? JSON.parse(text) : {}), ...this.readTo }; } catch (_e) { /* kept as is */ }
    }).catch(() => {});
    this.rule = null; // {terminal, entry}: the place the chat on screen was read to when it opened
    this.toRule = false; // the next draw shows the rule, not the end
    this.landing = null; // the chat just opened, until the person scrolls: pages read for it keep its place in sight
    this.typed = "";
    this.fetched = {}; // machine:path -> where herdr finds a copy here of an image of a chat there; null while asked, "" for none
    this.toFetch = new Set(); // machine:path of the images to fetch at the next draw
    this.files = []; // what the next prompt attaches (the + glyph, a drop): {path, kind, width, height}, chips in the line
    this.popped = null; // the file shown over the chat (a chip clicked): an image {path, width, height, asset}, or text
    this.points = []; // comments for the next prompt, chips in the line: {n, file, x, y, text} on an image, {kind
    // "text", file, start, stop, from, to, words, quote} on a file's words, {kind "chat", who, key, from, to, words, quote}
    this.sentOpen = null; // the sent comment shown whole under its prompt's chips: its chip's id
    this.marking = null; // the comment box open: {x, y, kind?, n?} (n: a kept comment's, to edit it; ask: not yet asked for)
    // What shows a popped file (this.popped) over the chat: the reader, which keeps its own zoom, words and code view.
    this.reader = new Reader({
      size: () => this.size,
      points: () => this.points,
      marking: () => this.marking,
      mark: (at, text, cx) => this.mark(at, text, cx),
      unmark: (cx) => { this.marking = null; this.handle.focus(); cx.notify(); },
      close: (cx) => this.showFile(null, cx),
      noteAt: (t, mark, zm, vw, vh) => this.noteAt(t, mark, zm, vw, vh),
      readDoc: (path, since) => this.readDoc(path, since),
      moved: (path, text) => this.followWords(path, text),
    });
    this.pick = 0; // the row Enter and Tab take
    this.mode = "chat"; // what the log shows: the chat, the agents of the shown space ("agents"), or the spaces
    this.at = 0; // the list row Enter opens
    this.size = { w: 0, h: 0 };
    this.sky = Number(p.sky) || null; // a share to draw the sky at, in place of the chat's (to look at it)
    this.perf = { since: now(), read: tally(), parse: tally(), lag: tally(), render: tally(), written: {} };
    // Each chat keeps its own scroll handle, so a chat opened again draws where it was at its first frame, with no
    // scroll to see (Will): spots holds terminal -> {scroll, first, drawn, newest, count, used}, the oldest giving
    // its handle up past SPOTS chats.
    this.scrolls = Array.from({ length: SPOTS }, () => ScrollHandle.new());
    this.scroll = this.scrolls[0];
    this.spots = new Map();
    this.restored = null; // {end, fresh}: the chat just opened draws at its kept place
    this.settling = 0; // when a chat opened anew began: its log is hidden until it shows its end or rule (scroll
    // requests land a frame after the draw, so its first frame would show its top)
    // The line draws its own placeholder ([`hint`]), which says what Enter does here.
    // A box that grows with what is written (Will), up to LINE_ROWS rows, then scrolls; long lines wrap.
    this.line = TextareaState.new({ placeholder: "", rows: 1 });
    this.line.set_auto_grow(1, LINE_ROWS);
    this.line.on("change", (_e, cx) => {
      const value = this.line.value();
      // A note answers what was last done: typing something else ends it (Will: it stayed).
      if (value !== this.typed && this.dir) this.note = "";
      this.typed = value;
      cx.notify();
    });
    // Enter sends; shift-Enter starts a new line in the box (the box adds it, and tells of it as a shifted submit).
    this.line.on("submit", (e, cx) => { if (!e?.shift) this.submit(cx); });
    // Where a form asks for a secret (an API key), a one-line box that draws dots takes the line's place (a
    // textarea cannot mask): what is typed never shows.
    this.secret = InputState.new({ placeholder: "" });
    this.secret.set_masked(true);
    this.secret.on("change", (_e, cx) => { this.typed = this.secret.value(); cx.notify(); });
    this.secret.on("submit", (_e, cx) => {
      const value = this.secret.value();
      this.secret.set_value("");
      if (this.secretAsked()) this.answer(value, cx);
    });
    // A comment on the popped image: Enter keeps it for the next prompt (a chip in the line), cmd-Enter sends it now.
    this.noteBox = TextareaState.new({ placeholder: "", rows: 1 });
    this.noteBox.set_auto_grow(1, 4);
    this.noteBox.on("change", (_e, cx) => cx.notify());
    this.noteBox.on("submit", (e, cx) => { if (!e?.shift) this.keepPoint(!!e?.secondary, cx); });
    // Typing anywhere in the pane types in the line: a click elsewhere leaves the keys with the root, which hands
    // the first printable key to the line. The root's handler also sees the keys the line takes (they bubble up),
    // so it acts only while the root itself holds them: InputState sends no focus or blur events (herdr-app 0.1.20),
    // so ask the root's handle.
    this.handle = cx.focus_handle();
    // The keys that edit the line, as readline has them: cosmic's table (props.line_keys), which the terminal chat
    // reads too. Bound in the line's own context, so they win over the input's defaults (ctrl-a selects all on
    // Linux) and touch no other input of herdr's. alt-[ and alt-] there go back and forward, as they do elsewhere
    // in the layout (keys.json), and not indent; cmd-[ and cmd-] stay herdr's (agent.prev, agent.next on macOS).
    const keys = p.line_keys && typeof p.line_keys === "object" ? p.line_keys : {};
    this.lineEdits = [...new Set(Object.values(keys))];
    this.cut = ""; // what the line's last kill cut, for yank
    this.places = []; // what the mod showed, in order ("chat:<terminal>", "agents", "spaces"), for back and forward
    this.placeAt = -1;
    this.going = null; // the place back or forward goes to, until it shows: {place, at}
    this.replays = 0; // how many times the intro was asked for again (cmd-shift-i)
    this.shell = null; // the chat's shell on screen: {chat, address, lines, since, window}
    if (checking()) return;
    // A shell window a reload of this mod left behind goes.
    const left = shared(SHELL_WINDOW);
    if (typeof left === "string") {
      try { closeOverlay(left); } catch (_e) { /* gone already */ }
      setShared(SHELL_WINDOW, null);
    }
    try {
      cx.bind_keys([...[LINE_CONTEXT, PICK_CONTEXT].flatMap((context) => [
        ...Object.entries(keys).map(([keystroke, edit]) => ({ keystroke, action: `cosmic-line.${edit}`, context })),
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
    cx.spawn(async (cx) => this.follow(cx));
    // Draws again `ms` from now (a notification's end).
    this.later = (ms) => cx.spawn(async (cx) => { await cx.sleep(ms); cx.notify(); });
    // A note goes after TOAST_MS, as a toast does, unless another took its place (the layout's own trouble stays).
    this.expire = (note) => cx.spawn(async (cx) => {
      await cx.sleep(TOAST_MS);
      if (this.note === note && this.dir) { this.note = ""; cx.notify(); }
    });
    // herdr's palette and picker keys, in the cosmic layout (keys.json "layout:cosmic"), open the line instead.
    cx.spawn(async (cx) => {
      for (;;) this.layoutCommand(await nextCommand(), cx);
    });
    // A command the bar handed on (it took the key while the chat's terminal showed in place of the chat); one from
    // before this copy started is old.
    this.handedAt = shared(VIEW_COMMAND)?.at ?? 0;
    this.backAt = shared(VIEW_BACK);
    // The sessions services keep (/agent's Not open), asked for while /agent shows ([`keptRows`]).
    cx.timer.every(KEPT_EVERY_MS, (cx) => { if (this.mode === "agents") this.fetchKept(cx); });
    cx.timer.every(PERF_EVERY_MS, (cx) => cx.spawn(async () => this.writePerf()));
    // The reader's file, again: a change (the model edited it) shows.
    cx.timer.every(READER_EVERY_MS, (cx) => {
      this.reader.again(cx);
    });
    cx.timer.every(AGE_EVERY_MS, (cx) => { if (this.mode !== "chat" || this.hovered !== null) cx.notify(); });
    // The shell's sky: the most lines it has held. A shell that ended goes, and the chat shows again.
    cx.timer.every(SHELL_EVERY_MS, (cx) => {
      const sh = this.shell;
      if (!sh?.address) return;
      if (Date.now() - sh.since > 2000 && !terminals().some((x) => x.address === sh.address && x.state !== "finished")) {
        this.shellOff(cx);
        return;
      }
      const total = terminalRows(sh.address, 0, 1)?.total ?? 0;
      if (total - sh.lines >= SHELL_TARGET * 0.02) { sh.lines = total; cx.notify(); }
    });
  }

  // The chat's shell, in the column (/shell, ctrl-`): on where it is off, else off.
  toggleShell(cx) {
    if (this.shell) return this.shellOff(cx);
    const chat = this.mode === "chat" ? this.target() : null;
    if (!chat) { this.note = "open a chat first: /shell is the chat's own"; cx.notify(); return; }
    const on = machineOf(chat);
    this.shell = { chat, address: null, lines: 0, since: Date.now() };
    this.setLine("");
    cx.notify();
    cx.spawn(async (cx) => {
      try {
        // cosmic finds the chat's shell, or starts one in its folder (doc/guides/internal/herdr-contract.md, shell).
        const r = await exec(this.program(on), ["agent", "herdr", "shell", on ? chat.slice(on.length + 1) : chat], { on });
        const out = JSON.parse(r.stdout || "{}");
        if (!out.shell) throw new Error(out.error ?? (r.stderr || "no shell").trim());
        if (this.shell?.chat !== chat) return;
        this.shell.address = on ? `${on}/${out.shell}` : out.shell;
        this.placeShell();
        this.handle.focus();
      } catch (e) {
        if (this.shell?.chat === chat) this.shell = null;
        this.note = `cosmic could not start the shell: ${e.message ?? e}`;
      }
      cx.notify();
    });
  }

  shellOff(cx) {
    if (this.shell?.window) closeOverlay(this.shell.window);
    setShared(SHELL_WINDOW, null);
    this.shell = null;
    this.focusLine();
    cx.notify();
  }

  // Where the shell stands: the line's box, grown up to the top of the column (window-relative px).
  shellRect() {
    const w = Math.min(MEASURE, this.size.w - 2 * this.side());
    const left = Math.round((this.size.w - w) / 2 - this.hang());
    // The box's bottom: above the line under it (FOOT_LINE), the gap over it and the bar's padding.
    // As wide as the box, which hangs out as much on each side.
    return { left, top: 24, width: w + 2 * this.hang(), bottom: this.size.h - 14 - FOOT_LINE - 6 };
  }

  // The shell's terminal in a window over the box: a mod cannot hold a terminal, a window's layout can. It has no
  // bar to drag it by, so it stays where it is put.
  placeShell() {
    const sh = this.shell;
    if (!sh?.address || this.size.w === 0) return;
    const r = this.shellRect();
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

  // A shooting star each time the shown chat's context passes another tenth of its target: drawn at its start, then
  // moved to its end by a native transition, so the script draws twice for each. None while the window is hidden.
  async shoot(cx) {
    if (this.meteor || !shown_window()?.visible || this.size.w === 0) return;
    this.meteor = { ...meteor(this.size.w, this.size.h, this.column(), Date.now()), moved: false };
    cx.notify();
    await cx.sleep(50);
    this.meteor.moved = true;
    cx.notify();
    await cx.sleep(2800);
    this.meteor = null;
    cx.notify();
  }

  // A readonly code view of `text` in `lang`, colored from the theme: made once per key and text (an EditorState
  // can't be made in render), freed when its text changes.
  editor(key, lang, text) {
    const kept = this.editors.get(key);
    if (kept && kept.text === text) return kept.state;
    kept?.state.release();
    const state = codeState(lang, text);
    this.editors.set(key, { text, state });
    return state;
  }

  // Makes the code views this view shows (code parts, and the code and output of each open run) and frees the rest.
  // Keys hold the entries' ids, which stay as the chat grows, so a code view outlives the entries around it.
  keepEditors(terminal, view) {
    const used = new Set();
    const keep = (key, lang, text) => { this.editor(key, lang, text); used.add(key); };
    const live = this.live(terminal, view);
    // Only the entries the log draws have code views: a long chat would keep hundreds.
    const drawn = view ? this.windowed(terminal, view).drawn : [];
    const entries = live ? [...drawn, { id: "live", parts: live.parts }] : drawn;
    for (const e of entries) {
      (e.parts ?? []).forEach((p, j) => { if (p.kind === "code") keep(`${terminal}:${e.id}:${j}`, p.lang, p.text); });
      // A lone settled run is its own line, open with no group open around it.
      const lone = e.kind === "runs" && (e.runs ?? []).length === 1 && !e.running;
      if (e.kind !== "runs" || (!lone && !this.open[`${terminal}:${e.id}`])) continue;
      (e.runs ?? []).forEach((r) => {
        const key = `${terminal}:${r.id}`;
        if (!this.open[key]) return;
        // A run with parts (a command laid out, its heredocs) shows each in its own box; else its code.
        if (r.parts?.length) r.parts.forEach((p, j) => keep(`${key}:part${j}`, p.lang, p.text));
        else keep(`${key}:code`, r.code?.lang ?? "lua", r.code?.text ?? "");
      });
    }
    for (const [key, kept] of this.editors) {
      if (key.startsWith(`${terminal}:`) && !used.has(key)) {
        kept.state.release();
        this.editors.delete(key);
      }
    }
  }

  // Whether `terminal`'s context passed another tenth since the last view read; the first read only takes note.
  passed(terminal, view) {
    const step = Math.floor((view?.context?.share ?? 0) * 10);
    const was = this.steps[terminal];
    this.steps[terminal] = Math.max(step, was ?? 0);
    return was !== undefined && step > was;
  }

  // Whether the window is narrow (NARROW).
  narrow() {
    return this.size.w > 0 && this.size.w < NARROW;
  }

  // The room at each side of the column, px: in a narrow window, enough for the input box's 17 px hang and a gap.
  side() {
    return this.narrow() ? 30 : 24;
  }

  // How far the input box hangs out of the column on each side, so what is typed starts where the replies do and the
  // send ring ends where they do: its border and padding.
  // layout.json's terminal under the line starts as wide as the box (MEASURE + 2 * 17 = 634); drawn() keeps it so.
  hang() {
    return 17;
  }

  // What the send ring is: stop while a turn runs (or is starting) and nothing is typed; steer while one runs and
  // words are; + (the file picker) with nothing to send; else send.
  ringKind(v) {
    const terminal = this.target();
    const running = this.mode === "chat" && !!v && (v.state === "working" || v.state === "blocked" ||
      this.pendingFor(terminal, v).length > 0);
    const nothing = !this.typed.trim() && this.files.length === 0 && this.points.length === 0;
    if (running) return nothing ? "stop" : "steer";
    return this.plusing(v) ? "plus" : "send";
  }

  // The send ring is a + (the file picker) while there is nothing to send: no words and no files.
  plusing(v) {
    // Only a chat takes files: a list shows send, as Enter opens its row.
    return this.mode === "chat" && !v?.ask && !this.typed.trim() && this.files.length === 0 && this.points.length === 0;
  }

  // The transcript column's left and right edges, px.
  column() {
    return [(this.size.w - MEASURE) / 2 - this.side(), (this.size.w + MEASURE) / 2 + this.side()];
  }

  close() {
    if (this.bar || this.pad) return;
    this.closed = true;
    for (const kept of this.editors.values()) kept.state.release();
    this.editors.clear();
    this.line.release?.();
    this.watch?.cancel();
  }

  // Reads what the chats write as they write it. A watch reads only the files it names; a new watch, a
  // batch naming the folder, and a released watch read them all (watches can be reclaimed). Where there
  // is no watch (no folder yet, or no room), it looks again every two seconds.
  async follow(cx) {
    let all = true;
    while (!this.closed) {
      let watch = null;
      try {
        watch = this.dir ? watchFolder(this.dir) : null;
      } catch (_e) {
        watch = null;
      }
      this.watch = watch;
      if (all) {
        this.prune();
        await this.reload(Object.keys(this.views));
        cx.notify();
      }
      if (!watch) {
        await cx.sleep(2000);
        all = true;
        continue;
      }
      let paths = [];
      try {
        paths = await watch;
      } catch (_e) {
        paths = [];
      }
      all = paths.length === 0 || paths.includes(this.dir);
      if (!all) {
        const named = new Set(paths.map((path) => path.split("/").pop()));
        const changed = Object.keys(this.views).filter((t) => named.has(`${fileOf(t)}.json`));
        const streamed = Object.keys(this.views).filter((t) => named.has(`${fileOf(t)}.live.json`));
        for (const t of streamed) await this.loadLive(t);
        if (changed.length > 0) await this.reload(changed);
        if (changed.length + streamed.length > 0) {
          cx.notify();
          if (this.shooting_due) {
            this.shooting_due = false;
            cx.spawn(async (cx) => this.shoot(cx));
          }
        }
      }
    }
  }

  // Lets go of what it holds for chats herdr no longer has (it reads a chat's view again when one shows up).
  prune() {
    const live = new Set(agents().map((a) => a.address));
    const target = this.target();
    for (const t of Object.keys(this.views)) {
      if (live.has(t) || t === target) continue;
      for (const map of [this.views, this.texts, this.seqs, this.lives, this.liveTexts, this.steps]) delete map[t];
    }
  }

  // Where `terminal`'s file ending in `suffix` is: {path, on}; null for a chat on a machine whose folder is not
  // known yet (its long poll reads the views once it knows).
  where(terminal, suffix) {
    const on = machineOf(terminal);
    if (!on) return this.dir ? { path: `${this.dir}/${fileOf(terminal)}${suffix}`, on: undefined } : null;
    const dir = this.dirs[on];
    if (!dir) return null;
    return { path: `${dir}/${fileOf(localOf(terminal))}${suffix}`, on };
  }

  // Follows the views on another machine, where watchFolder cannot: its cosmic answers when one changed (or after
  // 50 s), naming the files, and those are read with readTextFile there. The first answer gives the folder. Where
  // cosmic there cannot answer (missing, or too old for `herdr wait`), it asks again every 5 s.
  poll(on, cx) {
    if (this.polling.has(on)) return;
    this.polling.add(on);
    cx.spawn(async (cx) => {
      let since = null;
      // It ends once no chat is left on that machine; a new one starts it again.
      while (!this.closed && agents().some((a) => this.maybeMine(a) && machineOf(a.address) === on)) {
        let r = null;
        try {
          const args = ["agent", "herdr", "wait", ...(since === null ? [] : ["--since", String(since)])];
          const out = await exec(this.program(on), args, { on, timeout: 70000 });
          r = out.code === 0 ? JSON.parse(out.stdout) : null;
        } catch (_e) {
          r = null;
        }
        if (!r?.dir) { await cx.sleep(5000); continue; }
        const first = !this.dirs[on];
        this.dirs[on] = r.dir;
        since = r.now;
        const mine = Object.keys(this.views).filter((t) => machineOf(t) === on);
        const named = new Set(r.changed ?? []);
        const changed = first ? mine : mine.filter((t) => named.has(`${fileOf(localOf(t))}.json`));
        const streamed = first ? mine : mine.filter((t) => named.has(`${fileOf(localOf(t))}.live.json`));
        for (const t of streamed) await this.loadLive(t);
        if (changed.length > 0) await this.reload(changed);
        if (changed.length + streamed.length > 0) cx.notify();
      }
      this.polling.delete(on);
      delete this.dirs[on];
    });
  }

  async reload(terminals) {
    for (const t of terminals) {
      await this.load(t);
      await this.loadLive(t);
    }
  }

  // The words a chat streams go to a small file beside its view ({seq, at_ms, parts, holding}), so a stream never
  // rewrites the view; an empty file is no stream.
  async loadLive(terminal) {
    const at = this.where(terminal, ".live.json");
    if (!at) return;
    const text = await readTextFile(at.path, { on: at.on }).catch(() => null);
    if (text === this.liveTexts[terminal]) return;
    this.liveTexts[terminal] = text;
    try {
      const live = text ? JSON.parse(text) : null;
      const seq = live?.seq ?? 0;
      if (live?.at_ms && seq > (this.seqs[terminal] ?? 0)) count(this.perf.lag, now() - live.at_ms);
      if (seq > (this.seqs[terminal] ?? 0)) this.seqs[terminal] = seq;
      this.lives[terminal] = live;
      this.keepEditors(terminal, this.views[terminal]);
    } catch (_e) {
      // A bad file keeps the last good words.
    }
  }

  // The words streaming in now for `terminal`'s view `v`, or null: only words newer than the view count.
  live(terminal, v) {
    const live = this.lives[terminal];
    if (!live || v?.state !== "working" || (live.seq ?? 0) <= (v.perf?.seq ?? 0)) return null;
    return live;
  }

  async load(terminal) {
    let text = null;
    const at = this.where(terminal, ".json");
    if (!at) return;
    // Reads may overlap (the watch, a chat starting, a slow read on another machine): numbered as they begin, one
    // that began earlier never replaces one that began later.
    const gen = (this.loads[terminal] = (this.loads[terminal] ?? 0) + 1);
    const started = now();
    try {
      text = await readTextFile(at.path, { on: at.on });
    } catch (_e) {
      text = null;
    }
    count(this.perf.read, now() - started);
    if (text === this.texts[terminal] && this.views[terminal] !== undefined) return;
    const parsing = now();
    try {
      const view = text ? JSON.parse(text) : null;
      count(this.perf.parse, now() - parsing);
      // The pages first, so the log never draws the view without the turns it just moved to one.
      await this.catchUp(terminal, view);
      if ((this.loaded[terminal] ?? 0) > gen) return;
      this.loaded[terminal] = gen;
      this.texts[terminal] = text;
      this.views[terminal] = view;
      // How far the clock of a chat on another machine is ahead of this one: a view is read after it was written,
      // so each reading is at most the skew, and the largest is kept. A chat here shares this clock.
      if (view?.perf?.at_ms && machineOf(terminal)) {
        this.skews[terminal] = Math.max(this.skews[terminal] ?? -Infinity, view.perf.at_ms - Date.now());
      }
      this.shownPending(terminal, view);
      if (this.passed(terminal, view) && terminal === this.target()) this.shooting_due = true;
      this.keepEditors(terminal, view);
      // Lag only for a view newer than the last one read: a reread of an old file is not lag.
      const seq = view?.perf?.seq ?? 0;
      if (view?.perf?.at_ms && seq > (this.seqs[terminal] ?? 0)) count(this.perf.lag, now() - view.perf.at_ms);
      if (seq > (this.seqs[terminal] ?? 0)) this.seqs[terminal] = seq;
    } catch (_e) {
      // The chat replaces the file whole, so a read is never torn; a bad file keeps the last good view.
    }
  }

  // What this measured since it last wrote, for the chat shown; nothing where nothing happened.
  async writePerf() {
    const p = this.perf;
    const terminal = this.target();
    if (!terminal || !this.perfDir || p.read.n + p.render.n === 0) return;
    const text = JSON.stringify({ v: 1, terminal, from_ms: p.since, to_ms: now(), read: summed(p.read),
      parse: summed(p.parse), lag: summed(p.lag), render: summed(p.render),
      entries: this.views[terminal]?.entries?.length ?? 0, bytes: this.texts[terminal]?.length ?? 0 });
    const path = `${this.perfDir}/${fileOf(terminal)}.ui.json`;
    try {
      await writeTextFile(path, text, p.written[path] ?? null);
      p.written[path] = text;
    } catch (_e) {
      // Another copy wrote it, or there is no folder yet: take what is there as the snapshot to replace next.
      p.written[path] = await readTextFile(path).catch(() => null);
    }
    Object.assign(p, { since: now(), read: tally(), parse: tally(), lag: tally(), render: tally() });
  }

  // Whether herdr's agent `a` is a chat cosmic writes a view of: it reports cosmic's app, or a view was read. One
  // that reports another kind's app (claude-code) is ours only once its view is read, as Claude Code alone reports
  // the same: until a read is tried, it may be.
  mine(a) {
    return (!!this.app && a.app === this.app) || !!this.views[a.address] ||
      (this.apps.includes(a.app) && this.views[a.address] === undefined);
  }

  // Whether `a` may be a chat cosmic writes a view of, on a machine whose views are followed by asking cosmic there.
  maybeMine(a) {
    return (!!this.app && a.app === this.app) || this.apps.includes(a.app) || !!this.views[a.address];
  }

  // The program that answers the contract's commands (`agent herdr wait` and the rest) on machine `on`: the layout's,
  // by its path here; on another machine, by its name, as that machine's PATH finds it.
  program(on) {
    const p = this.argv?.[0] ?? "";
    return on ? baseName(p) : p;
  }

  // Where image() finds the picture of `file`, an image of the chat on screen: the view's asset, for a chat on this
  // machine; for one on another, a copy here that cosmic fetches once (`cosmic agent herdr fetch`), null till then.
  asset(file) {
    const on = machineOf(this.target() ?? "");
    if (!on || !file?.path) return file?.asset ?? null;
    const key = `${on}:${file.path}`;
    if (this.fetched[key] === undefined) { this.fetched[key] = null; this.toFetch.add(key); }
    return this.fetched[key] || null;
  }

  // Fetches the images asset() asked for (a draw cannot wait for them), and draws again as each comes.
  fetchAssets(cx) {
    for (const key of this.toFetch) {
      this.toFetch.delete(key);
      const on = key.slice(0, key.indexOf(":"));
      const path = key.slice(on.length + 1);
      cx.spawn(async (cx) => {
        try {
          const r = await exec(this.program(null), ["agent", "herdr", "fetch", "--on", on, path], { timeout: 80000 });
          this.fetched[key] = JSON.parse(r.stdout || "{}").asset ?? "";
        } catch (_e) {
          this.fetched[key] = "";
        }
        cx.notify();
      });
    }
  }

  // The chats cosmic writes views of, in herdr's agent order.
  chats() {
    return agents().filter((a) => this.mine(a));
  }

  // The space this is in: the shown chat's, else the one herdr has active.
  space() {
    const id = agents().find((a) => a.address === this.target())?.space;
    return spaces().find((sp) => sp.id === id) ?? spaces().find((sp) => sp.active) ?? spaces()[0];
  }

  // What /go picks from (Will): the agents of this space only, in the lists' order, those of settled tabs last;
  // a row each as /agents makes them ({name, about, status, open}).
  goRows() {
    // Kept a moment: the line under the box and the picker both ask on each draw, and each row asks herdr for its
    // terminals, which a space of many tabs makes slow.
    const now = Date.now();
    if (this.goKept && now - this.goKept.at < 500) return this.goKept.rows;
    const tabs = this.space()?.tabs ?? [];
    // In the lists' order (Will), so /go N is the Nth row /agents shows; settled tabs last.
    const rows = [...ordered(tabs.filter((tab) => !tab.settled).flatMap((tab) => this.agentRows(tab))),
      ...ordered(tabs.filter((tab) => tab.settled).flatMap((tab) => this.agentRows(tab)))];
    this.goKept = { at: now, rows };
    return rows;
  }

  // This space's agents in tab order, settled tabs last: what /agent N counts.
  numbered() {
    // Kept a moment, as goRows is: each draw asks.
    const now = Date.now();
    if (this.numberedKept && now - this.numberedKept.at < 500) return this.numberedKept.rows;
    const tabs = this.space()?.tabs ?? [];
    const rows = [...tabs.filter((tab) => !tab.settled), ...tabs.filter((tab) => tab.settled)].flatMap((tab) => this.agentRows(tab));
    this.numberedKept = { at: now, rows };
    return rows;
  }

  // The chat shown: the agent herdr shows (agent.focus, agent.next), where it is cosmic's; else the first chat.
  target() {
    const chats = this.chats();
    const shown = focused()?.agent;
    // Else a chat of the space herdr shows (after /space), else the first.
    const active = spaces().find((sp) => sp.active)?.id;
    return chats.find((a) => a.address === shown)?.address ?? chats.find((a) => a.space === active)?.address ??
      chats[0]?.address ?? null;
  }

  // A chat's title: its view's, else (its view not read yet, as after a restart) the name herdr shows for its tab,
  // which the mod keeps as the chat's title.
  title(agent) {
    const tab = spaces().flatMap((sp) => sp.tabs).find((x) => x.id === agent.tab);
    return this.views[agent.address]?.title ?? (tab?.named ? tab.name : null) ?? "New chat";
  }

  async send(text, cx) {
    const terminal = this.target();
    if (!terminal) return this.start(text, cx);
    // A chat that asks (bridge mode) reports blocked, which hc send refuses to type into lest it answer a dialog on
    // the screen; a cosmic chat has no screen dialog, and what is typed is its answer.
    const sent = this.attached(terminal, text);
    // Refused (its files or comments are another chat's): what was typed goes back into the line.
    if (sent === null) { if (text && !this.line.value()) this.setLine(text); return cx.notify(); }
    // The files go with this prompt at once, so a second Enter while hc sends cannot send them again; a failed send
    // gives them back.
    const files = sent !== text ? this.files : [];
    if (files.length > 0) this.files = [];
    const points = sent !== text ? this.points : [];
    if (points.length > 0) { this.points = []; this.marking = null; }
    // What the person sends, they want to see answered: the log goes to its end, wherever they had scrolled.
    // While the chat asks, a line typed answers it (cosmic says what it does): it is no prompt to show.
    const shown = text.startsWith("/") || this.views[terminal]?.ask ? null : this.pend(terminal, text);
    if (shown) { this.toEnd(); cx.notify(); }
    // One hc send at a time to a terminal, in the order given: an Esc right after Enter types /stop after the prompt.
    const before = this.sends[terminal] ?? Promise.resolve();
    let done = () => {};
    const mine = new Promise((resolve) => { done = resolve; });
    this.sends[terminal] = mine;
    await before;
    const r = await hc(["send", "--force", terminal, sent]).catch((e) => ({ code: 1, stderr: String(e), stdout: "" }));
    done();
    if (this.sends[terminal] === mine) delete this.sends[terminal];
    if (shown) shown.sent = Date.now();
    this.note = r.code === 0 ? "" : (r.stderr || r.stdout || "the send failed").trim();
    if (r.code !== 0 && shown) {
      // It never went: its words come back to the line, where nothing else was typed meanwhile.
      this.pending = this.pending.filter((p) => p !== shown);
      if (!this.typed) this.setLine(text.replace(/\n$/, ""));
    }
    if (r.code !== 0 && files.length > 0) this.files = [...files, ...this.files];
    if (r.code !== 0 && points.length > 0) this.renumber([...points, ...this.points]);
    cx.notify();
  }

  // `text` with the files to attach as `[attach /path]` lines before it: cosmic reads each where the chat runs
  // (Attach.expand), so only paths go, never bytes. Null, with a note, where the chat cannot read them: the picker and
  // a drop give this machine's paths, and a chat on another machine reads its own.
  attached(terminal, text) {
    // A function (an ask's /allow) takes no files: they wait for the next prompt.
    if ((this.files.length === 0 && this.points.length === 0) || text.startsWith("/")) return text;
    // Files go to the chat they were attached for (cosmic sent them to its machine); another chat on another
    // machine cannot read them.
    if (this.files.length > 0 && this.filesFor !== terminal && (machineOf(this.filesFor ?? "") || machineOf(terminal ?? ""))) {
      this.note = "these files were attached for another chat: take them off and attach them again";
      return null;
    }
    // Comments are on one chat's words and files: they go to that chat alone.
    if (!this.pointsHere()) { this.note = OTHER_CHATS; return null; }
    return this.files.map((f) => `[attach ${sentPath(f)}]\n`).join("") + pointLines(this.points) + text;
  }

  // Adds `paths` (absolute, from the picker or a drop) to the files the next prompt attaches, for the chat on
  // screen. cosmic copies each first (`cosmic agent herdr attach --to`) where that chat can read it: into its data
  // folder, held in its sandbox or not, and on its machine where that is another. The chips are this machine's
  // copies; the prompt names each as `paths` gives it (`line`). A file it could not copy for a chat here keeps its
  // own path, and the chat says why it cannot read it.
  attach(paths, cx) {
    const given = (paths ?? []).filter((p) => typeof p === "string" && p.startsWith("/") && !p.includes("\n"));
    if (given.length === 0) return;
    const to = this.mode === "chat" ? this.target() : null;
    if (this.files.length > 0 && this.filesFor !== to) { this.note = "the files attached are another chat's: send or take them off first"; return cx.notify(); }
    this.focusLine();
    cx.spawn(async (cx) => {
      let copies = machineOf(to ?? "") ? [] : given.map((path) => ({ path }));
      try {
        const r = await exec(this.program(null), ["agent", "herdr", "attach", ...(to ? ["--to", to] : []), ...given]);
        const out = r.code === 0 ? JSON.parse(r.stdout) : null;
        const got = out?.files ?? out?.paths?.map((path) => ({ path }));
        if (Array.isArray(got) && got.length === given.length) copies = got.map((f, i) => ({ ...f, line: out.paths?.[i] ?? f.path }));
        else this.note = (r.stderr || "cosmic could not copy the files").trim().split("\n").pop();
      } catch (e) {
        this.note = `cosmic could not copy the files: ${e}`;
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

  // A new chat in a tab of the space shown, or in a space of its own where none is open.
  // The tab of the chat on screen where it is empty (cosmic says so) and alone in its tab, else null: an empty chat
  // left behind closes, so /go does not fill with chats that never began.
  emptyTab() {
    const terminal = this.target();
    if (!terminal || !this.views[terminal]?.empty) return null;
    const tab = agents().find((a) => a.address === terminal)?.tab;
    if (!tab || agents().filter((a) => a.tab === tab).length !== 1) return null;
    return tab;
  }

  // Does `go` (it shows another chat), then closes the chat left where it was empty.
  leave(go, cx) {
    const empty = this.emptyTab();
    go();
    if (empty && this.target() !== null) run("tab.close", { id: empty, confirmed: true });
    this.refocus(cx);
  }

  // Asks cosmic where folder `path` is (on the space's machine), then calls `then` with it; else says why not.
  folderOf(path, cx, then) {
    const on = spaces().find((sp) => sp.active)?.machine ?? null;
    cx.spawn(async (cx) => {
      try {
        const r = await exec(this.program(on), ["agent", "herdr", "folder", path], { on });
        const out = JSON.parse(r.stdout || "{}");
        // The callback's cx is this one: the caller's is gone by the time cosmic answers.
        if (out.folder) then(out.folder, cx);
        else this.note = out.error ?? (r.stderr || "cosmic could not find the folder").trim();
      } catch (e) {
        this.note = `cosmic could not find the folder: ${e}`;
      }
      cx.notify();
    });
  }

  // The chat on screen is seen now: herdr keeps that (shareSeen), and the place it is read to is kept beside the
  // views at most every SEEN_KEEP_MS, as this screen's own state.
  markSeen(address) {
    if (!address) return;
    const now = Date.now();
    this.shareSeen(address);
    if (!this.dir) return;
    if (this.seenKept && now - this.seenKept < SEEN_KEEP_MS) {
      // Kept again once the wait is over, so the last place read is kept too (a restart starts from it), not only
      // one drawn after another wait.
      if (!this.seenDue) {
        this.seenDue = true;
        this.later?.(SEEN_KEEP_MS - (now - this.seenKept) + 50);
      }
      return;
    }
    this.seenDue = false;
    this.seenKept = now;
    const places = JSON.stringify(this.readTo);
    if (places !== this.placeText) {
      writeTextFile(`${this.dir}/chats.place`, places, this.placeText).then(() => { this.placeText = places; }).catch(() => {});
    }
  }

  // The chat on screen is seen where herdr keeps it (its herdr.seen label), so every client shows it read: herdr-app
  // marks only terminals it draws, and this layout draws none. Only a chat herdr calls done needs it, once at a time.
  shareSeen(address) {
    if (checking() || this.sharingSeen?.[address]) return;
    if (agents().find((a) => a.address === address)?.status !== "done") return;
    this.sharingSeen = { ...(this.sharingSeen ?? {}), [address]: true };
    exec(this.program(null), ["agent", "herdr", "seen", address], { timeout: 15000 })
      .catch(() => {})
      .finally(() => { delete this.sharingSeen[address]; });
  }

  // Whether a chat did something the person has not seen: herdr's "done", which every client shares (herdr.seen).
  doneUnseen(status) {
    return status === "done";
  }

  // One of the layout's commands (keys.json "layout:cosmic", Herdr.KEYS), from its key or handed on by the bar.
  layoutCommand(c, cx) {
    // cmd-n: a new chat as cosmic's defaults say (the layout's argv, `cosmic agent new`).
    if (c === "start") { this.mode = "chat"; this.start("", cx, this.argv, this.emptyTab()); return; }
    // cmd-t and cmd-l: the space's agents, the spaces; again, back to the chat.
    if (c === "agents" || c === "spaces") { this.show(this.mode === c ? "chat" : c, cx); return; }
    if (c === "back" || c === "forward") { this.travel(c === "back" ? -1 : 1, cx); return; }
    // ctrl-`: the chat's shell, and back.
    if (c === "shell") { this.toggleShell(cx); return; }
    // cmd-j: the chat's own terminal, under the line or in place of the chat, and back.
    if (c === "view") { this.toTerminal(cx); return; }
    // cmd-shift-i: the empty chat's intro once more, to look at it.
    if (c === "intro") { this.replays += 1; this.replaying = true; cx.notify(); return; }
    // Each key that would open a herdr dialog opens the line at the function that does its work (Herdr.KEYS).
    const at = { palette: "/", help: "/help ", picker: "/agent ", rename: "/rename ", close: "/close" }[c];
    if (c === "new") { const fn = this.functions(this.views[this.target()] ?? null).find((f) => f.act === "new"); if (fn) this.begin(fn, [], true, cx); }
    else if (at !== undefined) this.setLine(at);
    else if (c !== "focus") return; // focus: the line takes the keys
    this.focusLine();
    cx.notify();
  }

  // The chat's own terminal (herdr's agent block, which shows the agent herdr focuses: the chat on screen), where
  // the layout's option "terminal" puts it: under the chat's line (the block "below", shown or hidden; the line keeps
  // the keys, a click gives them to the terminal), or in place of the chat (the stack's other child, with its bar).
  // herdr counts that terminal seen and focused itself while it shows.
  toTerminal(cx) {
    const below = (layoutOptions().terminal ?? "below") === "below";
    try {
      // Under the line: cmd-j hides it from anywhere (a list too); it shows the chat on screen's terminal.
      if (below && this.belowShown()) { run("layout.hide", { id: VIEW_BELOW }); this.refocus(cx); return; }
      const terminal = this.target();
      if (!terminal || this.mode !== "chat") { this.note = "No chat on screen to show the terminal of"; cx.notify(); return; }
      if (below) {
        run("agent.focus", { terminal });
        run("layout.show", { id: VIEW_BELOW });
        this.refocus(cx);
      } else {
        // The stack's child first, so the keys go to a terminal that shows.
        run("layout.select", { stack: VIEW_STACK, child: VIEW_TERMINAL });
        run("agent.focus", { terminal });
      }
    } catch (e) { this.note = `cosmic could not show the terminal: ${e.message ?? e}`; cx.notify(); }
  }

  // belowShown, asked once a draw.
  belowShownNow() {
    if (!frame) return this.belowShown();
    if (frame.below === undefined) frame.below = this.belowShown();
    return frame.below;
  }

  // Whether the terminal under the line shows (layout() has the layout as written, with the person's clicks).
  belowShown() {
    const find = (n) => n?.id === VIEW_BELOW ? n : (n?.children ?? []).map(find).find(Boolean) ?? null;
    const node = find(hostLayout());
    return !!node && node.hidden !== true;
  }

  initBar(cx) {
    this.bar = true;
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
  drawBar(_cx) {
    const t = theme();
    const f = hostFocused();
    const a = f?.agent ? hostAgents().find((x) => x.address === f.agent) : null;
    const where = [a?.space_name, a?.title].filter((x) => !!x);
    return h_flex().id("bar").size_full().px(12).gap(6).items_center().justify_between().bg(t.canvas).font_family(SANS)
      .text_size(12).text_color(t.dim)
      .child(h_flex().gap(6).min_w(0).truncate().children(slashed(["cosmic", ...where].map((w, i, all) =>
        i === all.length - 1 ? div().text_color(t.foreground).child(w) : div().child(w)))))
      .child(div().id("to-chat").flex_none().cursor_pointer().hover((s) => s.text_color(t.foreground))
        .on_click((_e, cx) => { this.toChat(); cx.notify(); })
        .child(shown_window()?.platform === "macos" ? "Chat  ⌘J" : "Chat  Ctrl+Shift+J"));
  }

  // herdr focuses the terminal of a chat it shows (agent.focus, tab.new, space.select); the keys come back to the
  // line once it has, and again a moment later where herdr was slow, so typing goes on in the line (Will).
  refocus(cx) {
    cx?.spawn(async (cx) => {
      await cx.sleep(400);
      this.focusLine();
      cx.notify();
      await cx.sleep(600);
      this.focusLine();
      cx.notify();
    });
  }

  // Whether a chat can't start in `folder` (empty: the home folder) on this machine: a cosmic chat refuses a folder
  // that holds where cosmic keeps its files (props.dir, under the home folder), the home folder itself above all.
  holdsCosmic(folder) {
    if (!this.dir) return false;
    const f = (folder ?? "").replace(/\/+$/, "");
    return f === "" || (this.dir + "/").startsWith(f + "/");
  }

  // The folder herdr starts a new chat of the shown space in: where its focused terminal is, else the space's own
  // (empty: the home folder). The mod keeps no folders of its own: a space's folder is herdr's.
  startFolder() {
    const sp = spaces().find((x) => x.active);
    return focused()?.cwd ?? sp?.folder ?? "";
  }

  start(task, cx, argv, closing) {
    // A chat can't start in the home folder (herdr's first space is there): rather than a chat that dies at once,
    // the note says to make a space in a project folder, and the prompt stays in the line.
    if (!spaces().find((x) => x.active)?.machine && this.holdsCosmic(this.startFolder())) {
      if (task && !task.startsWith("/")) this.setLine(task);
      this.note = HOME_NOTE;
      return cx.notify();
    }
    // The words alone show at once, as they will in the chat: the files go as lines cosmic reads and shows as chips.
    const words = task;
    if (this.files.length > 0) {
      // A new chat on another machine has no address yet to send the files to: they go with a prompt to it later.
      if (spaces().find((sp) => sp.active)?.machine) {
        this.note = "files go to a chat on another machine once it has started: send them with its next prompt";
        return cx.notify();
      }
      task = this.attached(null, task ?? "");
      if (task === null) return cx.notify();
      this.files = [];
    }
    let using = argv ?? this.argv;
    if (!using) { this.note = "this layout names nothing to start: run cosmic agent herdr to install it"; return cx.notify(); }
    // On another machine the tool is the one its PATH finds, not this machine's path to it.
    const machine = spaces().find((sp) => sp.active)?.machine;
    if (machine) using = [baseName(using[0]), ...using.slice(1)];
    // herdr starts it in the space's folder (where the focused terminal is).
    run(focused()?.space ? "tab.new" : "space.new", { argv: using, ...(task ? { task } : {}) });
    const first = words && !words.startsWith("/") ? this.pend(null, words) : null;
    if (first) {
      // Until the new chat shows, the log shows the prompt alone, not the chat it was started from; herdr's watch
      // can take half a second to name a new file, so its first view is read as soon as it is there.
      const from = this.target();
      // herdr may show another of the chats there were while it makes the tab: none of them is the new one.
      const starting = { from, at: first.at, had: new Set(this.chats().map((a) => a.address)) };
      this.startedFrom = starting;
      cx.spawn(async (cx) => {
        let came = false;
        for (let i = 0; i < STARTING_MS / 100 && !came; i++) {
          await cx.sleep(100);
          const t = this.target();
          if (!t || t === from || starting.had.has(t)) continue;
          came = true;
          // The prompt is the new chat's now: its view takes it from there.
          first.terminal = t;
          if (!this.views[t]?.entries?.length) { await this.load(t); cx.notify(); }
        }
        // A later /new has its own; one that never came gives its words back to the line, and says so.
        if (this.startedFrom === starting) this.startedFrom = null;
        if (!came && !this.chats().some((a) => !starting.had.has(a.address))) {
          this.pending = this.pending.filter((p) => p !== first);
          if (!this.typed) this.setLine(words);
          this.note = "the new chat did not start";
        }
        cx.notify();
      });
    }
    // The empty chat it was started from closes once the new one is up.
    if (closing) cx.spawn(async (cx) => { await cx.sleep(600); run("tab.close", { id: closing, confirmed: true }); });
    this.note = "";
    this.toEnd();
    this.refocus(cx);
    cx.notify();
  }

  // Keeps `text`, just sent to `terminal` (null: a chat starting), to draw until a view shows it.
  pend(terminal, text) {
    const words = text.trim();
    if (!words) return null;
    // `sent`: when hc gave it to the terminal (a chat starting: at once); hc waits while the chat reads nothing.
    const p = { terminal, text: words, at: Date.now(), sent: terminal === null ? Date.now() : null };
    this.pending.push(p);
    return p;
  }

  // Drops the prompts sent that `view` of `terminal` now shows (taken or waiting). Each prompt shown answers one
  // sent, oldest first, and only one that came since it was sent: the same words sent twice are two. Their words are
  // compared as letters and digits (the entry's parts drop fences and breaks), the words of a prompt taken with files
  // or comments ending the entry's; a prompt of no letters or digits (emoji) compares as typed.
  shownPending(terminal, view) {
    if (!view) return;
    this.pending = this.pending.filter(fresh);
    const mine = this.pending.filter((p) => this.owns(terminal, p));
    if (mine.length === 0) return;
    const skew = this.skews[terminal] ?? 0;
    const said = (view.entries ?? []).filter((e) => e.kind === "you").map((e) => {
      const text = (e.parts ?? []).map((part) => part.text ?? "").join(" ");
      return { at: e.at ?? 0, words: bare(text), text: text.trim(), used: false };
    });
    const taken = new Set();
    for (const p of mine) {
      const words = bare(p.text);
      const since = Math.floor((p.at + skew) / 1000) - 2;
      const e = said.find((e) => !e.used && e.at >= since &&
        (words ? e.words === words || e.words.endsWith(words) : e.text === p.text));
      if (e) { e.used = true; taken.add(p); }
    }
    if (taken.size > 0) this.pending = this.pending.filter((p) => !taken.has(p));
  }

  // The prompts sent to `terminal` that its view `v` does not show yet; a chat starting shows its own where it has none.
  pendingFor(terminal, v) {
    // A chat's first prompt shows in the log of the chat starting ("starting") until that chat is known, then in it.
    // Never for long: a prompt the chat took but shows otherwise (a function it reads) goes after PENDING_MS.
    return this.pending.filter((p) => fresh(p) && (terminal === "starting" ? p.terminal === null : this.owns(terminal, p)));
  }

  // Whether prompt `p` is `terminal`'s: sent to it, or the first prompt of the chat starting where `terminal` is a
  // chat that was not there when it started (its view may come before the start's poll knows it).
  owns(terminal, p) {
    if (p.terminal !== null) return p.terminal === terminal;
    const s = this.startedFrom;
    return !!s && !!terminal && terminal !== s.from && !s.had.has(terminal);
  }

  // Whether a chat starts while `terminal`, one of the chats there were, shows, with its first prompt sent: the log
  // shows that prompt alone.
  starting(terminal) {
    const s = this.startedFrom;
    return !!s && (s.from === terminal || s.had.has(terminal)) && Date.now() - s.at < STARTING_MS &&
      this.pending.some((p) => p.terminal === null && p.at >= s.at);
  }

  // The room the top strip takes: none under a system title bar.
  topBar() {
    return shown_window()?.titlebar === "none" ? TOP_BAR : 0;
  }

  // Shows the log's end at the next draw, and drops the mark that new words wait below.
  toEnd() {
    // The end is the newest entries: a window slid back comes home.
    if (this.skip > 0) { this.skip = 0; this.tail = LOG_TAIL; }
    this.end = true;
    this.unseen = false;
    this.following = true;
  }

  // `terminal`'s entries as far back as its pages are read (the view's after its pages'), the window of them the log
  // draws (`drawn`, from `from`), how many earlier ones wait in pages not read (`unread`, the newest of those pages
  // `next`), and whether entries before the first are left out.
  windowed(terminal, v) {
    const listed = v.pages ?? [];
    const read = this.pages[terminal] ?? {};
    const older = [];
    let i = listed.length - 1;
    // Pages count from the newest back, only while each is read, so the entries run on without a gap.
    for (; i >= 0; i--) {
      const page = read[listed[i].file];
      if (!page || page.bytes !== listed[i].bytes) break;
      older.unshift(...page.entries);
    }
    const all = older.length ? [...older, ...(v.entries ?? [])] : v.entries ?? [];
    const to = Math.max(0, all.length - this.skip);
    const from = Math.max(0, to - this.tail);
    let unread = 0;
    for (let j = 0; j <= i; j++) unread += listed[j].entries;
    const lost = listed.length ? (read[listed[0].file]?.earlier ?? false) : !!v.earlier;
    return { all, from, to, drawn: all.slice(from, to), unread, next: i >= 0 ? listed[i] : null, lost };
  }

  // Reads page `ref` of `terminal`'s chat, once.
  async readPage(terminal, ref) {
    const at = this.where(terminal, ref.file.slice(ref.file.lastIndexOf(".p")));
    if (!at) return false;
    const text = await readTextFile(at.path, { on: at.on }).catch(() => null);
    try {
      const page = text ? JSON.parse(text) : null;
      if (!page) { this.unreadable.add(`${terminal}:${ref.file}`); return false; }
      (this.pages[terminal] ??= {})[ref.file] = { bytes: ref.bytes, entries: page.entries ?? [], earlier: !!page.earlier };
      return true;
    } catch (_e) {
      this.unreadable.add(`${terminal}:${ref.file}`);
      return false;
    }
  }

  // Reads the pages of `terminal`'s view `v` its window needs: those newer than a page read already (a view moves its
  // older turns to a new page as it grows, so the log keeps drawing what it drew) and, for the chat shown, enough to
  // fill the window.
  async catchUp(terminal, v) {
    const listed = v?.pages ?? [];
    if (!listed.length) return;
    const read = this.pages[terminal] ?? {};
    const has = (ref) => read[ref.file]?.bytes === ref.bytes;
    const oldest = listed.findIndex(has);
    let need = terminal === this.target() ? this.tail + this.skip - (v.entries?.length ?? 0) : 0;
    for (let i = listed.length - 1; i >= 0; i--) {
      if (!has(listed[i]) && !((oldest >= 0 && i > oldest) || need > 0)) break;
      if (!has(listed[i]) && !(await this.readPage(terminal, listed[i]))) break;
      need -= listed[i].entries;
    }
  }

  // Near the log's top, draws LOG_TAIL more of the chat's earlier entries, reading a page for them where its view
  // has no more; past MOST_DRAWN it stops drawing as many of the newest.
  drawEarlier(v, cx, asked) {
    const terminal = this.target();
    if (!terminal || this.grown !== null || this.paging) return;
    if (!asked && this.scroll.offset().y > NEAR_TOP) return;
    const w = this.windowed(terminal, v);
    if (w.from === 0 && w.next) {
      this.paging = true;
      cx.spawn(async (cx) => {
        const read = await this.readPage(terminal, w.next);
        this.paging = false;
        if (read) this.drawEarlier(this.views[terminal] ?? v, cx, true);
      });
      return;
    }
    if (w.from === 0) return;
    this.grown = w.drawn[0]?.id ?? null;
    const more = Math.min(LOG_TAIL, w.from);
    this.tail += more;
    if (this.tail > MOST_DRAWN) {
      this.skip += this.tail - MOST_DRAWN;
      this.tail = MOST_DRAWN;
    }
    this.keepEditors(terminal, v);
    cx.notify();
  }

  // Near the log's end while the newest entries are not drawn (the window slid back), draws LOG_TAIL of them again.
  drawLater(v, cx, asked) {
    const terminal = this.target();
    if (!terminal || this.skip === 0 || this.grown !== null) return;
    if (!asked && !this.atEnd()) return;
    const w = this.windowed(terminal, v);
    this.grown = w.drawn[w.drawn.length - 1]?.id ?? null;
    this.skip = Math.max(0, this.skip - LOG_TAIL);
    this.keepEditors(terminal, v);
    cx.notify();
  }

  // Whether the log shows its end (within a line).
  atEnd(scroll = this.scroll) {
    const o = scroll.offset();
    return o.y + scroll.viewport_size().height >= scroll.content_size().height - 48;
  }

  // Opens `terminal` at the place it was last drawn (its handle keeps the offset; the window starts at the same
  // entry, so the offset shows the same rows), or says it cannot.
  restore(terminal, v) {
    const p = this.spots.get(terminal);
    if (!p || !p.first) return false;
    const all = this.windowed(terminal, v).all;
    const from = all.findIndex((e) => e.id === p.first);
    if (from < 0) return false;
    // A window that drew the newest entries draws the ones written since, under them.
    const to = p.newest ? all.length : Math.min(all.length, from + p.drawn);
    if (to - from > MOST_DRAWN) return false;
    this.tail = to - from;
    this.skip = all.length - to;
    this.scroll = p.scroll;
    p.used = Date.now();
    this.restored = { end: p.newest && this.atEnd(p.scroll), fresh: all.length > p.count };
    return true;
  }

  // A scroll handle for `terminal` opened anew: one no chat keeps, else the one of the chat opened longest ago.
  freshScroll(terminal) {
    this.spots.delete(terminal);
    const kept = new Set([...this.spots.values()].map((p) => p.scroll));
    const free = this.scrolls.find((h) => !kept.has(h));
    if (free) return free;
    let old = null;
    for (const [k, p] of this.spots) if (!old || p.used < old[1].used) old = [k, p];
    this.spots.delete(old[0]);
    return old[1].scroll;
  }

  // Stops the shown chat's turn: the chat reads /stop as its stop key (a cosmic chat's terminal reads whole lines,
  // so herdr's own stop key, a lone Esc, would wait for Enter); bridge mode takes it as Esc.
  interrupt(cx) {
    const terminal = this.target();
    const state = this.views[terminal]?.state;
    // Right after Enter the view may not say working yet: a prompt sent and not yet shown is a turn starting.
    const starting = terminal && this.pendingFor(terminal, this.views[terminal]).length > 0;
    if (!(terminal && (state === "working" || state === "blocked" || starting))) return;
    // Stop stops what waits too (the chat drops the prompts typed during the turn): their words come back to the
    // line, to send again or put away, rather than run as a turn of their own the moment this one stops.
    const pend = this.pendingFor(terminal, this.views[terminal]);
    const waiting = (this.views[terminal]?.entries ?? []).filter((e) => e.kind === "you" && e.waiting)
      .map((e) => (e.parts ?? []).filter((p) => p.kind === "text").map((p) => p.text).join("").trim());
    const words = [...waiting, ...pend.map((p) => p.text.trim())].filter((w, i, all) => w && all.indexOf(w) === i);
    if (state === "working" && words.length > 0) {
      this.pending = this.pending.filter((p) => !pend.includes(p));
      if (!this.typed.trim()) this.setLine(words.join("\n"));
    }
    cx.spawn(async (cx) => this.send("/stop", cx));
  }

  // The line's functions: the chat's, then the layout's it lacks (a chat started before the kit was updated).
  functions(view) {
    const own = view?.functions ?? [];
    const layout = props()?.functions;
    const offered = Array.isArray(layout) ? layout : START;
    const all = [...own, ...offered.filter((f) => !own.some((o) => o.call === f.call))];
    // A call before the longer calls that start with it (/space before /space new), else in cosmic's order.
    const firstWord = (f) => f.call.split(" ")[0];
    const order = [...new Set(all.map(firstWord))];
    return order.flatMap((w) => all.filter((f) => firstWord(f) === w).sort((a, b) => a.call.length - b.call.length));
  }

  // The function `text` runs and the words after its call: the longest call the text starts with (/tab new
  // before /agent). Null where it names none.
  named(text, view) {
    const t = text.replace(/^\s+/, "");
    let best = null;
    for (const f of this.functions(view)) {
      if ((t === f.call || t.startsWith(`${f.call} `) || t.startsWith(`${f.call}\n`)) && (!best || f.call.length > best.call.length)) best = f;
    }
    return best ? { fn: best, rest: t.slice(best.call.length).trim() } : null;
  }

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
  }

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
  }

  // Whether the form asks for a secret now, so the masked box stands in for the line.
  secretAsked() {
    return !!this.form?.fn.args[this.form.at]?.secret;
  }

  // The keys go to the line, or to the masked box while the form asks for a secret.
  focusLine() {
    if (this.secretAsked()) this.secret.focus(); else this.line.focus();
  }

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
  }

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
  }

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
  }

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
  }

  // Tab: the row picked goes into the line, with a space after where its function takes words.
  complete(cx) {
    const row = this.rows(this.views[this.target()] ?? null)[this.pick];
    if (!row) return;
    if (this.form && row.choice) this.setLine(row.choice);
    else if (row.go || (row.herdr && !row.herdr.args.some((a) => a.required))) this.setLine(row.call);
    else this.setLine(`${row.call} `);
    this.focusLine();
    cx.notify();
  }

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
  }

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
  }

  // Where the mod is: a chat ("chat:<terminal>") or a list ("agents", "spaces"). Each new place is kept in order,
  // as a browser keeps pages, for back and forward (alt-[ and alt-]).
  place(terminal) {
    return this.mode === "chat" ? (terminal ? `chat:${terminal}` : null) : this.mode;
  }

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
  }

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
  }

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
  }

  // `text` in the line, to type on from its end, as a key that opens a function does.
  seed(text, cx) {
    this.setLine(text);
    this.focusLine();
    cx.notify();
  }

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
  }

  // Shows `mode`: "chat", "agents" (of the shown space) or "spaces". The line stays, and in a list filters it.
  show(mode, cx) {
    if (this.shell) this.shellOff(cx);
    if (mode === "agents") this.fetchKept(cx);
    // Leaving the chat for a list: coming back opens it anew (its rule, its window), as another chat would.
    if (mode !== "chat") this.shown = {};
    this.mode = mode;
    this.at = Math.max(0, mode === "chat" ? 0 : this.listRows().findIndex((r) => r.active));
    this.focusLine();
    cx.notify();
  }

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
    // Lists hold what is there, no "New" rows (Will): /tab new and /space new start one, from the palette.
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
    // Pinned rows first (herdr's pin, terminal.pin: every client shows it), then the rest by status.
    group("group:pinned", "Pinned", ordered(rows.filter((r) => r.pinned && match(r))), true);
    for (const g of GROUPS) group(`group:${g.status}`, g.name, ordered(rows.filter((r) => !r.pinned && r.status === g.status && match(r))), true);
    // Sessions a kind's service keeps that no pane holds (cosmic agent herdr sessions): herdr knows only its panes.
    if (this.mode === "agents") group("group:kept", "Not open", this.keptRows().filter(match), true);
    group(`settled:${space?.id}`, "Settled", ordered(settled.filter(match)), false);
    return out;
  }

  // The rows of the kept sessions no terminal holds (cosmic's, Claude Code's, a service's): a terminal holds one where
  // its label names it (cosmic.session, which the chat sets once its agent names the session) or its command line
  // resumes it. Read
  // with `cosmic agent herdr sessions` now and then, never in a draw.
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
    const space = spaces().find((sp) => sp.active);
    const on = space?.machine ?? null;
    const where = `${on ?? ""}|${space?.folder ?? ""}`;
    if ((this.keptOn ?? null) !== where) { this.kept = []; this.keptOn = where; this.keptWanted = true; this.later?.(0); }
    return (this.kept ?? []).filter((k) => !held.has(k.id)).map((k) => ({ key: `kept:${on ?? ""}:${k.kind}:${k.id}`,
      name: k.title || "Untitled", about: `${k.kind} · ${k.state}`, status: null, since: k.at, done: k.at,
      unseen: false, agents: [], active: false, open: { argv: k.argv } }));
  }

  // Asks cosmic on the shown space's machine for the sessions services keep (`cosmic agent herdr sessions`), one
  // ask at a time; the list draws again with them. Their argv is that machine's, as a new tab there starts it. A
  // kind that could not say shows in the line's note.
  fetchKept(cx) {
    if (this.keptAsking || !this.argv || checking()) return;
    this.keptAsking = true;
    const space = spaces().find((sp) => sp.active);
    const on = space?.machine ?? null;
    // The space's folder: cosmic's and Claude Code's sessions are kept by the folder they began in.
    const folder = space?.folder ? ["--folder", space.folder] : [];
    cx.spawn(async (cx) => {
      try {
        const r = await exec(this.program(on), ["agent", "herdr", "sessions", ...folder], { on, timeout: 20000 });
        const out = JSON.parse(r.stdout || "{}");
        // An answer for a machine no longer shown is dropped.
        const now = spaces().find((sp) => sp.active);
        const where = `${on ?? ""}|${space?.folder ?? ""}`;
        if (`${now?.machine ?? ""}|${now?.folder ?? ""}` === where) { this.kept = out.sessions ?? []; this.keptOn = where; }
        const trouble = (out.errors ?? [])[0];
        if (trouble && this.mode === "agents") this.note = `${trouble.kind} sessions: ${trouble.error}`;
      } catch (e) {
        console.log(`cosmic: sessions: ${e}`);
      } finally {
        this.keptAsking = false;
        cx.notify();
      }
    });
  }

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
    const unseen = mine.some((a) => this.mine(a) && this.doneUnseen((only ? only.status : null) ?? a.status ?? status));
    const pinned = mine.some((a) => a.pinned);
    return { key: tab.id, name, status, since: since ?? null, done, unseen, pinned, agents: mine.map((a) => a.address),
      active: mine.some((a) => a.address === this.target()), open,
      about: lead ? about(lead) : [pane?.program?.name, folder(pane?.cwd)].filter(Boolean).join(" / ") };
  }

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
  }

  // A tab's agents, a row each, as tabRow makes them: helpers stay folded into the agent that started them.
  agentRows(tab) {
    const helped = new Set(terminals().filter((x) => x.parent).map((x) => x.address));
    const mine = agents().filter((a) => a.tab === tab.id && !helped.has(a.address));
    if (mine.length <= 1) return mine.length === 1 ? [this.tabRow(tab)] : [];
    return mine.map((a) => ({ ...this.tabRow(tab, a), key: a.address }));
  }

  // herdr's tab bar names an unnamed tab after its agent's live title, which a chat writes (OSC 2), so the mod names
  // no tab. A tab an older kit named after its one chat (the chat's title) goes back to herdr's own name, once.
  unnameTabs() {
    const all = agents();
    for (const tab of spaces().flatMap((sp) => sp.tabs)) {
      if (!tab.named || this.renamed[tab.id] !== undefined) continue;
      const mine = all.filter((a) => a.tab === tab.id);
      const title = mine.length === 1 && this.mine(mine[0]) ? this.views[mine[0].address]?.title : null;
      if (!title) continue;
      this.renamed[tab.id] = "";
      if (tab.name === title) run("tab.rename", { id: tab.id, name: "" });
    }
  }

  // Folds or unfolds what `row` folds (the settled tabs).
  toggle(row, cx) {
    if (!row?.fold) return;
    this.open[row.fold] = !row.unfolded;
    // The picked row stays the one it was, as rows come and go above or below it.
    const at = this.listRows().findIndex((r) => r.key === this.pickedKey);
    if (at >= 0) this.at = at;
    cx.notify();
  }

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
    } else if (row.open.argv) {
      // A session no pane holds: a new tab resumes it, and the chat shows it.

      this.start("", cx, row.open.argv, null);
      this.show("chat", cx);
    } else if (row.open.agent) {
      this.leave(() => run("agent.focus", { terminal: row.open.agent }), cx);
      this.show("chat", cx);
    } else if (row.open.terminal) {
      run("terminal.peek", { terminal: row.open.terminal });
    } else {
      run("tab.select", { id: row.open.tab });
    }
    cx.notify();
  }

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
  }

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
    // The functions whose call the line has started into (/ta: /tab new).
    const under = typed.includes(" ") ? this.functions(view).filter((f) => f.call.includes(" ") && f.call.startsWith(typed.replace(/\s+/g, " ")) && f.call !== typed.trim()) : [];
    const named = this.named(typed, view);
    // (A space after the call, not the newline Enter leaves in the box as it submits.)
    if (named?.fn.args && (named.rest !== "" || / $/.test(typed))) {
      // An argument's choices as it is typed: /tab new cl lists claude.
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
      // The agents first, so the first row, the one picked, is the one active last (t4z).
      return [...this.goRows().map((r, i) => ({ call: `/agent ${i + 1}`, about: r.name, status: r.status,
        go: r.open.agent ?? null, open: r.open, row: r }))
        .filter((r) => !words || r.about.toLowerCase().includes(words) || r.call === `/agent ${words}`), ...under];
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
  }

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
  }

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
  }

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
  }

  // A function's act on what follows its call: run, rename, close, theme, zoom, settings. False where it is none of
  // those.
  act(fn, rest, cx) {
    const tab = agents().find((a) => a.address === this.target())?.tab ?? focused()?.tab;
    if (fn.act === "new_space") {
      // A space in the folder, its first chat what the layout starts (Will: /space new asks for the folder).
      if (!rest) this.note = "name a folder: /space new ~/src/api";
      else this.folderOf(rest, cx, (folder, cx) => {
        if (!spaces().find((sp) => sp.active)?.machine && this.holdsCosmic(folder)) {
          this.note = `chats can't start in ${folder}, where cosmic keeps its files: pick a project folder`;
          return;
        }
        if (this.argv) run("space.new", { folder, argv: this.argv });
        this.mode = "chat";
        this.refocus(cx);
      });
    } else if (fn.act === "terminal") {
      this.toTerminal(cx);
    } else if (fn.act === "pin") {
      // herdr's pin (Will: use herdr's state): every herdr client shows it, the phone's list too.
      const terminal = this.target();
      const pinned = !agents().find((a) => a.address === terminal)?.pinned;
      if (!terminal) this.note = "No chat on screen to pin";
      else {
        run("terminal.pin", { terminal, pinned });
        this.note = this.okNote = pinned ? "Pinned: it leads /agent and herdr's lists" : "Unpinned";
      }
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
  }

  // A row taken: a chat is shown; a pick runs its function; a command with nothing to ask runs; else its call waits
  // in the line for the rest.
  take(row, cx) {
    if (row.choice && this.form) {
      return this.answer(row.choice, cx);
    } else if (row.choice) {
      // A choice picked as its word is typed (/tab new cl): the line asks for the rest.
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
  }

  render(cx) {
    if (this.bar) return this.drawBar(cx);
    if (this.pad) return div().size_full().bg(theme().canvas);
    frame = {};
    // The images the draw asked for go after it ([`asset`]).
    try { return this.drawn(cx); } finally { frame = null; this.fetchAssets(cx); }
  }

  drawn(cx) {
    const started = now();
    // The log's height changed (the terminal under the line shown or hidden, its edge dragged, the window resized):
    // a log that showed its end shows it still, as the scroll keeps its offset from the top.
    const tall = this.scroll?.viewport_size?.().height ?? 0;
    if (tall !== this.logTall) { if (this.following && this.logTall) this.toEnd(); this.logTall = tall; }
    // The log's rows grew (a page read above, a reply's markdown or picture taking its height late): a log that
    // follows shows its end again, or a chat opened again stops part way up its history (t4z).
    const grew = this.scroll?.content_size?.().height ?? 0;
    if (grew !== this.logGrew) { if (this.following && this.logGrew) this.toEnd(); this.logGrew = grew; }
    // Back from the chat's terminal (the bar): the line takes the keys again.
    const back = shared(VIEW_BACK);
    if (back && back !== this.backAt) { this.backAt = back; this.refocus(cx); }
    // The terminal under the line is as wide as the line's box, centered (layout.json's pads share what it leaves):
    // a layout cannot say "at most 634, else the window less margins", so the mod sizes it as the window changes.
    const box = this.size.w > 0 ? this.shellRect().width : 0;
    if (box > 0 && box !== this.belowWide) { this.belowWide = box; run("layout.resize", { id: VIEW_BELOW_BODY, px: box }); }
    // /agent shows another machine's space: its sessions are asked for after this draw.
    if (this.keptWanted) { this.keptWanted = false; this.fetchKept(cx); }
    // A command the bar handed on: done here once.
    const handed = shared(VIEW_COMMAND);
    if (handed?.at && handed.at !== this.handedAt) { this.handedAt = handed.at; cx.spawn(async (cx) => this.layoutCommand(handed.c, cx)); }
    const t = theme();
    const terminal = this.target();
    this.remember(terminal);
    // The chat on screen is seen (Will: the lists' unseen dot).
    if (this.mode === "chat" && terminal) this.markSeen(terminal);
    if (terminal && this.views[terminal] === undefined) {
      this.views[terminal] = null;
      cx.spawn(async (cx) => { await this.load(terminal); cx.notify(); });
    }
    const view = terminal ? this.views[terminal] : null;
    // Chats on other machines: a long poll each follows their views.
    for (const a of agents()) {
      const on = this.maybeMine(a) ? machineOf(a.address) : null;
      if (on) this.poll(on, cx);
    }
    this.unnameTabs();
    // The shell is the chat's: another chat, or a list, takes the column back.
    if (this.shell && (this.mode !== "chat" || terminal !== this.shell.chat)) cx.spawn(async (cx) => this.shellOff(cx));
    const shell = this.shell && this.mode === "chat" && terminal === this.shell.chat ? this.shell : null;
    const rows = shell ? [] : this.rows(view);
    // New rows start on the first, or on the one in use (the theme now).
    if (this.typed !== this.pickedFor) {
      this.pickedFor = this.typed;
      this.rowTop = 0;
      this.pick = Math.max(0, rows.findIndex((r) => r.current));
      // /agent's top row is the agent active last; where that is the chat shown, start on the one below it (t4z).
      if (rows.length > 1 && rows[0].call?.startsWith("/agent ") && rows[0].go && rows[0].go === this.target()) this.pick = 1;
    }
    this.pick = Math.min(this.pick, Math.max(0, rows.length - 1));
    // A few stars from the start, so an empty chat has its sky too.
    // A chat's sky shows how much of its context it uses; a list's is a quiet one of its own (Will).
    // The shell's sky fills as it prints, as a chat's does as its context fills (Will).
    const share = this.sky ?? (shell ? Math.max(SKY_FLOOR, shell.lines / SHELL_TARGET)
      : this.mode === "chat" ? Math.max(SKY_FLOOR, view?.context?.share ?? 0) : LIST_SKY);
    // Each screen its own sky (Will): a chat's seeded by its session, else its terminal; a space's agents by the
    // space; the spaces by their own. A new screen's stars fade in.
    const skyId = shell ? `${view?.session ?? terminal}:shell` : this.mode === "chat" ? view?.session ?? terminal ?? "cosmic"
      : this.mode === "agents" ? `agents:${spaces().find((sp) => sp.active)?.id ?? ""}` : "spaces";
    if (skyId !== this.skyId) {
      this.skyId = skyId;
      this.skySince = Date.now();
      this.later?.(40);
    }
    const skyIn = Date.now() - (this.skySince ?? 0) >= 30;
    // A jump in the same sky (a compacted chat's share drops at once) crossfades from the old level to the new one
    // over SKY_FADE, instead of the stars blinking out; the share's small steps as a chat grows draw in place.
    const level = Math.round(Math.min(1.2, share) / 0.02);
    // A drop first flares: the old stars burst bright for SKY_BURST, then fade.
    if (this.skyLevel?.id === skyId && Math.abs(level - this.skyLevel.level) > 2) {
      const burst = level < this.skyLevel.level ? SKY_BURST : 0;
      this.skyFade = { share: this.skyLevel.share, at: Date.now(), burst };
      for (const ms of [40, burst, burst + 40, burst + SKY_FADE + 50]) if (ms > 0) this.later?.(ms);
    }
    this.skyLevel = { id: skyId, level, share };
    const since = this.skyFade ? Date.now() - this.skyFade.at : Infinity;
    const fade = this.skyFade && since < this.skyFade.burst + SKY_FADE ? this.skyFade : null;
    const flaring = !!fade && since >= 30 && since < fade.burst;
    const faded = !!fade && since >= fade.burst + 30;
    const tree = div().id("root").relative().size_full().bg(t.canvas).font_family(SANS).text_color(t.foreground)
      .on_size_change((size, cx) => {
        const zoom = Number(settings()?.zoom) || 1;
        const w = size.width / zoom, h = size.height / zoom;
        if (w !== this.size.w || h !== this.size.h) { this.size = { w, h }; this.placeShell(); cx.notify(); }
      })
      .track_focus(this.handle)
      // Files dropped anywhere on the window are attached to the next prompt.
      .on_drop((e, cx) => this.attach(e.paths, cx))
      .on_mouse_down("left", (e, cx) => {
        if (!this.handle.is_focused()) this.handle.focus();
        // The block drags the window (window_drag): only from the top strip, so a press on the chat stays the chat's.
        const zoom = Number(settings()?.zoom) || 1;
        if ((e.position?.y ?? Infinity) / zoom > this.topBar()) cx.stop_propagation();
      })
      .on_key_down((e, cx) => {
        const m = e.modifiers ?? {};
        const atRoot = this.handle.is_focused();
        // The shell takes every key (Esc and Ctrl-C too) until a click gives its terminal the keyboard itself: herdr
        // has no command that focuses a window's terminal. ctrl-` (keys.json) comes back to the chat.
        if (shell?.address) {
          const mods = ["control", "alt", "shift", "platform"].filter((k) => m[k]).map((k) => ({ control: "ctrl", platform: "cmd" })[k] ?? k);
          run("terminal.send_key", { keys: [...mods, e.key].join("-"), terminal: shell.address });
          cx.stop_propagation();
          return;
        }
        // The comment box keeps its keys; only Esc, which closes it, goes on.
        if (this.marking && !this.marking.ask && e.key !== "escape") return;
        if (atRoot && e.key.length === 1 && !m.control && !m.platform && !m.alt) {
          this.setLine(this.typed + (e.key_char ?? e.key));
          this.focusLine();
          cx.stop_propagation();
          cx.notify();
          return;
        }
        // Enter with the keys at the root does what it does in the line (an ask's first choice on an empty line).
        if (atRoot && e.key === "enter" && this.mode === "chat") {
          this.submit(cx);
          cx.stop_propagation();
          return;
        }
        const list = this.mode !== "chat" && rows.length === 0 ? this.listRows() : null;
        if (e.key === "escape" && this.marking) {
          // Esc in a comment's box drops a new comment (its pin goes) and leaves a kept one as it was.
          this.marking = null;
          if (this.popped) this.handle.focus(); else this.focusLine();
        } else if (e.key === "backspace" && !this.typed && this.points.length > 0 && this.mode === "chat" && !this.popped) {
          // Backspace on an empty line takes back the last comment, then the files, as it would a character.
          this.points.pop();
        } else if (e.key === "backspace" && !this.typed && this.files.length > 0 && this.mode === "chat") {
          // Backspace on an empty line takes back the last file, as it would a character.
          this.files.pop();
        } else if (e.key === "escape" && this.note && this.dir) {
          // Esc puts a note away first.
          this.note = "";
          cx.stop_propagation();
          cx.notify();
        } else if (e.key === "escape" && this.popped) {
          this.showFile(null, cx);
        } else if (e.key === "escape" && this.confirm) {
          this.confirm = null;
        } else if (e.key === "escape" && this.form) {
          // Esc puts the form away, whatever it has asked so far.
          this.form = null;
          this.secret.set_value("");
          this.setLine("");
        } else if (e.key === "backspace" && !this.typed && this.form) {
          // Backspace on an empty line goes back to the argument before (the first: the form goes).
          // A secret given before is asked again from empty: it never goes back into the line.
          if (this.form.at > 0) {
            this.form.at -= 1;
            this.setLine(this.secretAsked() ? "" : this.form.values[this.form.at] ?? "");
            this.form.values.length = this.form.at;
          }
          else this.form = null;
        } else if (e.key === "escape" && rows.length > 0) {
          this.setLine("");
        } else if (e.key === "escape" && list) {
          if (this.typed) this.setLine("");
          // Through show, so the list opens on the tab in use.
          else this.show(this.mode === "agents" ? "chat" : "agents", cx);
        } else if ((e.key === "right" || e.key === "left") && list && list[this.at]?.fold && !this.typed
          && !!this.open[list[this.at].fold] === (e.key === "left")) {
          this.toggle(list[this.at], cx);
        } else if ((e.key === "down" || e.key === "up") && list && list.length > 0) {
          this.step(e.key, rows, list);
        } else if (e.key === "escape" && this.typed && this.mode === "chat") {
          // Esc steps back one thing at a time: the rows, then what is typed, then the turn.
          this.setLine("");
        } else if (e.key === "escape" && (view?.state === "working" || view?.state === "blocked" ||
          (terminal && this.pendingFor(terminal, view).length > 0))) {
          this.interrupt(cx);
        } else if ((e.key === "down" || e.key === "up") && rows.length > 0) {
          this.step(e.key, rows, list);
        } else if (e.key === "tab" && rows[this.pick]) {
          this.complete(cx);
        } else {
          return;
        }
        cx.stop_propagation();
        cx.notify();
      })
      .child(div().id(`sky${skyId}`).absolute().top(0).left(0).size_full().opacity(skyIn ? 1 : 0)
        .transition("opacity", { duration: SKY_IN, easing: "ease-out" })
        .when(!!fade, (el) => {
          const old = sky(this.size.w, this.size.h, fade.share, t, this.column(), seedOf(skyId));
          return el.child(div().id(`skyold${fade.at}`).absolute().top(0).left(0).size_full()
            .opacity(faded ? 0 : 1).transition("opacity", { duration: SKY_FADE, easing: "ease-in-out" })
            .children(this.stars(old))
            // The burst: every star lit at once, in fast, then out with the rest.
            .when(fade.burst > 0, (el) => el.child(div().id(`skyburst${fade.at}`).absolute().top(0).left(0).size_full()
              .opacity(flaring ? 1 : 0).transition("opacity", flaring ? { duration: fade.burst, easing: "ease-out" }
                : { duration: SKY_FADE / 2, easing: "ease-in" })
              .children([...old.glow, ...old.glow].map(([path, color]) => layer(path, color))))));
        })
        .child(div().id(`skynew${this.skyFade?.at ?? 0}`).absolute().top(0).left(0).size_full()
          .opacity(fade && !faded ? 0 : 1).transition("opacity", { duration: SKY_FADE, easing: "ease-in-out" })
          .children(this.stars(sky(this.size.w, this.size.h, share, t, this.column(), seedOf(skyId))))))
      .when(!!this.meteor, (el) => el.child(this.shooting(t)))
      .children(this.word(t, view, terminal))
      // The shell's box, the line's grown to the column's top, under the window that holds the terminal.
      .when(!!shell, (el) => el.child(this.shellBox(t)))
      // A chat's log runs up under the top strip, its top shade fading it there (t4z); a list starts below it.
      .child(v_flex().absolute().top(0).left(0).size_full().pt(this.mode === "chat" && !shell ? 0 : this.topBar())
        .child(v_flex().relative().flex_1().min_h(0)
          // Through the intro the chat waits unseen, and fades in with the box.
          .child(div().id("page").flex_1().min_h(0).flex().flex_col().opacity(this.boxHidden(terminal) ? 0 : 1)
            .when(this.fading(terminal), (el) => el.transition("opacity", { duration: WORD_DRIFT, easing: "ease-out" }))
            .child(shell ? div() : this.mode !== "chat" ? this.list(t, cx) : this.starting(terminal) ? this.log(t, { entries: [], state: "idle" }, "starting", cx)
              : view && !view.empty ? this.log(t, view, terminal, cx)
              : this.pendingFor(terminal, view).length > 0 ? this.log(t, view ?? { entries: [], state: "idle" }, terminal, cx)
              : this.empty(t, view, cx)))
          // Text scrolling up goes under a shadow from the top; text scrolling down, under one above the bar. The
          // shell has none: nothing scrolls under them, and they would darken its box (Will).
          .when(!shell, (el) => el.child(this.edge(t, "top")).child(this.edge(t, "bottom")))
          .when(this.mode === "chat" && !shell && !!this.unseen, (el) => el.child(this.newBelow(t))))
        .child(this.foot(t, view, terminal, rows)))
      .when(!!this.popped, (el) => el.child(this.reader.render(t)))
      .when(!this.popped && this.marking?.kind === "chat", (el) => el.child(this.noteAt(t, this.marking, null, this.size.w, this.size.h)));
    count(this.perf.render, now() - started);
    return tree;
  }

  // The shell's box: the line's own, grown up the column, in the terminal's ground so the two are one. The terminal
  // fills it; there is no line (Will: the user types right into the terminal).
  shellBox(t) {
    const r = this.shellRect();
    return div().absolute().left(r.left).top(r.top).w(r.width).h(r.bottom - r.top)
      .rounded(RADIUS_BOX).border(1).border_color(t.input).bg(t.background);
  }

  // The shooting star: a streak whose head leads, sliding from its start to its end and fading as it goes.
  // The sky's stars: each twinkle group's paths in a box that pulses natively (a path itself takes no motion), then
  // the waves. A wave is a strip that slides across the window and back (a native loop on `left` or `top`) and clips
  // the stars' glow; the glow inside slides the other way on the same clock, so the stars stay put and only the
  // light moves. Nested strips of different widths make the band's edges soft.
  stars(layers) {
    const { w, h } = this.size;
    const full = () => div().absolute().top(0).left(0).size_full();
    const twinkles = layers.map(([path, color, group]) => full().loop("opacity", { ...TWINKLE[group], to: 1 })
      .child(layer(path, color)));
    const waves = layers.glow.length === 0 ? [] : WAVES.map((wave) => {
      const x = wave.axis === "x", span = x ? w : h;
      const strips = BANDS.map((band) => {
        const move = { from: -band, to: span, period: wave.period, easing: "linear" };
        const back = { from: band, to: -span, period: wave.period, easing: "linear" };
        const strip = div().absolute().top(0).left(0).overflow_hidden().opacity(1 / BANDS.length);
        const inner = div().absolute().top(0).left(0).w(w).h(h).children(layers.glow.map(([p, c]) => layer(p, c)));
        return x ? strip.w(band).h(h).loop("left", move).child(inner.loop("left", back))
          : strip.w(w).h(band).loop("top", move).child(inner.loop("top", back));
      });
      return full().loop("opacity", { from: wave.from, to: wave.to, period: wave.swell }).children(strips);
    });
    return [...twinkles, ...waves];
  }

  shooting(t) {
    const m = this.meteor;
    const at = m.moved ? [m.x1, m.y1] : [m.x0, m.y0];
    const box = div().id(`meteor${m.id}`).absolute().w(TAIL).h(TAIL)
      .left(at[0] - (m.dir > 0 ? TAIL : 0)).top(at[1] - TAIL).opacity(m.moved ? 0 : 0.4)
      .transition("left", { duration: 2600, easing: "ease-out" }).transition("top", { duration: 2600, easing: "ease-out" })
      .transition("opacity", { duration: 1900, delay: 700, easing: "ease-in" });
    const from = clear(t.foreground), to = t.foreground;
    const angle = m.dir > 0 ? 90 : 270;
    return box.child(window.paint_path(streak(m), Background.linear_gradient(angle, from, to)).absolute().top(0).left(0).size_full());
  }

  // "↓ new" at the log's foot while words came in below what the person reads; a click goes to the end.
  newBelow(t) {
    return h_flex().absolute().bottom(8).left(0).w_full().justify_center()
      .child(div().id("new-below").px(8).text_size(12).text_color(t.dim).cursor_pointer()
        .hover((s) => s.text_color(t.foreground))
        .on_click((_e, cx) => { this.toEnd(); cx.notify(); })
        .child("↓ new"));
  }

  // A shadow across the column at the log's top or bottom edge, darkest at the edge.
  edge(t, at) {
    const band = div().relative().w(MEASURE + 64).h(SHADE)
      .child(at === "top" ? shade(180, t.canvas, clear(t.canvas)) : shade(180, clear(t.canvas), t.canvas));
    const row = h_flex().absolute().left(0).w_full().justify_center().child(band);
    return at === "top" ? row.top(0) : row.bottom(0);
  }

  // Each prompt entry of `all` (a chat's entries, its read pages' first) -> its rows' key: its words and which time
  // they come, counted over the whole chat, so a window moving or a prompt being taken keeps every key. Kept while
  // the entries are the same.
  youKeys(all) {
    const kept = this.keyed;
    if (kept && kept.all.length === all.length && kept.all[0] === all[0] && kept.all[all.length - 1] === all[all.length - 1]) {
      return kept.keys;
    }
    const keys = new Map();
    const count = {};
    for (const e of all) {
      if (e.kind !== "you") continue;
      const words = bare((e.parts ?? []).map((part) => part.text ?? "").join(" ")).slice(0, 80);
      count[words] = (count[words] ?? 0) + 1;
      keys.set(e, `you:${words}#${count[words]}`);
    }
    this.keyed = { all, keys };
    return keys;
  }

  // A column of the measure's width; the log and the foot centre it.
  measure() {
    return v_flex().w_full().max_w(MEASURE);
  }

  // The width code's text has in a code box: the column's.
  codeWidth() {
    return this.size.w > 0 ? Math.min(MEASURE, this.size.w - 2 * this.side()) : MEASURE;
  }

  log(t, v, terminal, cx) {
    // [block, element]: hovering a block (a prompt, a reply) shows its own line of time and Copy, nothing else's.
    const rows = [];
    // Another chat starts again from its newest entries, and from where the person last read it (Will): the rule.
    // A chat drawn before opens where it was (its rule after the place read, if newer entries came), at once.
    if (this.shown.terminal !== terminal) {
      this.rule = this.readTo[terminal] ? { terminal, entry: this.readTo[terminal] } : null;
      this.restored = null;
      this.toRule = false;
      this.settling = 0;
      if (!this.restore(terminal, v)) {
        this.tail = LOG_TAIL;
        this.skip = 0;
        this.toRule = !!this.rule;
        this.scroll = this.freshScroll(terminal);
        this.landing = terminal;
        // Hidden at most SETTLE_MS: a chat whose view never comes still shows.
        const at = this.settling = Date.now();
        cx.spawn(async (cx) => { await cx.sleep(SETTLE_MS); if (this.settling === at) { this.settling = 0; cx.notify(); } });
      }
    }
    const w = this.windowed(terminal, v);
    // The newest entry on screen is where the person has read to (only with the newest entries drawn).
    const newest = w.all[w.all.length - 1];
    // A chat opened with nothing new past the place read to has no rule: kept, it would show up after that place
    // when the chat writes again, while the person reads it.
    if (this.rule?.terminal === terminal && newest && this.rule.entry === newest.id) this.rule = null;
    if (newest && w.all.length === w.to) this.readTo[terminal] = newest.id;
    // The rule, after the entry read to, where newer entries follow it in the window.
    // The person's own prompts after it are read (they wrote them): the rule goes after those.
    let readTo = this.rule?.terminal === terminal ? this.rule.entry : null;
    for (let i = w.all.findIndex((e) => e.id === readTo) + 1; readTo && i > 0 && i < w.all.length && w.all[i].kind === "you"; i++) readTo = w.all[i].id;
    const ruleAfter = readTo && newest && readTo !== newest.id && w.drawn.some((e) => e.id === readTo) ? readTo : null;
    // Only a rule drawn is somewhere to start; else the chat starts at its end.
    // Nothing unread when it opened: no rule, also not for entries that come while the person watches.
    if (this.toRule && !ruleAfter && newest) this.rule = null;
    if (this.toRule && !ruleAfter) this.toRule = false;
    // A window not full while pages wait (a chat shown anew, its view short since its last page): read the next.
    if (w.from === 0 && w.next && w.drawn.length < this.tail && !this.paging && !this.unreadable.has(`${terminal}:${w.next.file}`)) {
      this.paging = true;
      cx.spawn(async (cx) => {
        await this.readPage(terminal, w.next);
        this.paging = false;
        this.keepEditors(terminal, this.views[terminal] ?? v);
        // The page's entries come in above what shows, so a chat just opened would slide off its end (or its rule):
        // until the person scrolls, it shows that place again (t4z).
        if (this.landing === terminal && this.target() === terminal) {
          if (this.rule?.terminal === terminal && !this.following) this.toRule = true;
          else this.toEnd();
        }
        cx.notify();
      });
    }
    const earlier = w.from + w.unread;
    const more = (key, words, act) => div().id(key).text_size(12).text_color(t.dim).cursor_pointer()
      .hover((s) => s.text_color(t.muted)).on_click((_e, cx) => act(cx)).child(words);
    if (earlier > 0) {
      rows.push([null, more("earlier", `Show ${earlier} earlier ${earlier === 1 ? "entry" : "entries"}`,
        (cx) => this.drawEarlier(v, cx, true))]);
    } else if (w.lost) rows.push([null, this.small(t, "Earlier entries not shown")]);
    // A prompt's rows are keyed by its words (and which time they come), not its id: a prompt waiting has another id
    // once the turn takes it, and its rows stay as they are.
    const keys = this.youKeys(w.all);
    for (const e of w.drawn) {
      const key = keys.get(e) ?? e.id;
      const block = e.kind === "you" || e.kind === "said" ? `${terminal}:${key}` : null;
      // Each row keyed by its entry, so rows keep their ids as earlier entries come in above them.
      if (e.kind === "you") rows.push([block, this.stamp(t, e, block, `stamp${terminal}:${key}`), `s:${key}`, e.id]);
      rows.push([block, this.entry(t, e, terminal), `e:${key}`, e.id]);
      if (e.kind === "said") rows.push([block, this.saidEnd(t, e, block, `end${terminal}:${e.id}`), `x:${e.id}`, e.id]);
      if (e.id === ruleAfter) rows.push([null, this.readRule(t), `rule:${terminal}`, "rule"]);
    }
    const turn = null;
    const later = w.all.length - w.to;
    if (later > 0) {
      rows.push([null, more("later", `Show ${later} newer ${later === 1 ? "entry" : "entries"}`, (cx) => this.drawLater(v, cx, true))]);
    }
    // The newest words show only with the newest entries.
    if (later > 0) v = { ...v, state: v.state === "working" ? "idle" : v.state, error: null, note: null };
    // Sent, not yet in the view: the words at once, dim, their rule dashed as a prompt waiting is.
    if (later === 0) {
      // Dimmer while hc still types it, a little less once the terminal has it.
      for (const p of this.pendingFor(terminal, v)) {
        // The room a prompt's time line takes, so the prompt stays where it is when the view takes it over.
        rows.push([null, div().h(16).mb(-10), `ps:${p.at}`]);
        rows.push([null, div().opacity(p.sent === null ? 0.4 : 0.6).child(this.entry(t, { kind: "you", id: `pending${p.at}`,
          waiting: true, parts: [{ kind: "text", text: p.text }] }, terminal)), `p:${p.at}`]);
      }
    }
    // Streaming words; a code block shows once it is whole, so it is highlighted from its first frame.
    const live = this.live(terminal, v);
    if (live?.parts?.length) rows.push([turn, this.parts(t, { kind: "said", id: "live", parts: live.parts }, `${terminal}:live`)]);
    if (live?.holding) rows.push([turn, this.small(t, `Writing code… ${live.holding} ${live.holding === 1 ? "line" : "lines"}`)]);
    // Waiting on the model with nothing else moving: cosmic's word, breathing, and the seconds since it began.
    if (!live && v.doing && v.state === "working" && later === 0) rows.push([turn, this.doing(t, v.doing, terminal, cx), "doing"]);
    if (v.state === "error" && v.error) rows.push([turn, this.failed(t, v, terminal)]);
    if (v.note) rows.push([turn, this.small(t, v.note)]);
    if (v.link) rows.push([turn, this.small(t, v.link.said)]);
    if (v.state === "ended") rows.push([turn, this.small(t, "This chat ended.")]);
    this.follow_tail(terminal, v, live);
    // Hovering a block shows its time and Copy line; leaving its row (for a gap, the room under the end) hides them.
    // A row left clears only where it is still the row hovered: the pointer may be on the next one already.
    const children = rows.map(([n, row, key], i) => {
      const id = key ? `row${key}` : `row${i}`;
      return this.measure().id(id).child(row).on_hover((over, cx) => {
        if (over) {
          this.hoveredRow = id;
          if (this.hovered !== n) { this.hovered = n; cx.notify(); }
        } else if (this.hoveredRow === id) {
          this.hoveredRow = null;
          if (this.hovered !== null) { this.hovered = null; cx.notify(); }
        }
      });
    });
    // Under the end, the log's gap and its shade alone: more room left a hole above the box (t4z).
    children.push(div().h(0));
    if (this.end) {
      // Again a moment later, twice: a markdown row, or the line's box under an ask, can take its height frames later.
      this.end = false;
      const mark = children.length - 1;
      const scroll = this.scroll;
      scroll.scroll_to_item(mark);
      const settle = w.drawn.length ? this.settling : 0;
      cx.spawn(async (cx) => {
        // Shown once the end is on screen.
        if (settle) { await cx.sleep(40); if (this.settling === settle) { this.settling = 0; cx.notify(); } }
        // Only the chat it was for: another chat opened since keeps its own place.
        for (const wait of [120, 280]) { await cx.sleep(wait); if (this.scroll !== scroll) return; scroll.scroll_to_item(mark); cx.notify(); }
      });
    }
    // A chat opened again starts with its rule at the top (Will), and does not follow until the end is reached.
    if (this.toRule) {
      this.toRule = false;
      const at = rows.findIndex((row) => row[3] === "rule");
      if (at >= 0) {
        this.end = false;
        this.following = false;
        // A reveal scrolls the least it can: from the end, revealing the rule brings it to the top edge. The log
        // stays hidden until the rule is there, so no scroll shows.
        const settle = this.settling = this.settling || Date.now();
        const scroll = this.scroll;
        scroll.scroll_to_item(children.length - 1);
        cx.spawn(async (cx) => {
          await cx.sleep(40);
          if (this.scroll !== scroll) return;
          scroll.scroll_to_item(at);
          cx.notify();
          await cx.sleep(32);
          if (this.settling === settle) { this.settling = 0; cx.notify(); }
          // Again later: a markdown row can take its height frames later.
          await cx.sleep(150);
          if (this.scroll !== scroll) return;
          scroll.scroll_to_item(at);
          cx.notify();
        });
      }
    }
    // Where the chat is drawn, kept for when it is opened again.
    const spot = this.spots.get(terminal);
    this.spots.set(terminal, { scroll: this.scroll, first: w.drawn[0]?.id ?? null, drawn: w.drawn.length,
      newest: w.to === w.all.length, count: w.all.length, used: spot?.used ?? Date.now() });
    if (this.reveal) {
      // A fold opened: the row after its entry shows, so all that opened is on screen (or as much as fits).
      const at = rows.findIndex((row) => row[3] === this.reveal);
      this.reveal = null;
      if (at >= 0) {
        this.following = false;
        const scroll = this.scroll;
        cx.spawn(async (cx) => {
          for (const wait of [30, 150]) { await cx.sleep(wait); if (this.scroll !== scroll) return; scroll.scroll_to_item(at + 1); cx.notify(); }
        });
      }
    }
    if (this.grown !== null) {
      // The window moved: the entry drawn at its edge shows again (above, rows came in over it; below, after it).
      const at = rows.findIndex((row) => row[3] === this.grown);
      this.grown = null;
      if (at >= 0) this.scroll.scroll_to_item(at);
    }
    return v_flex().id("log").flex_1().min_h(0).overflow_y_scrollbar().track_scroll(this.scroll).opacity(this.settling ? 0 : 1)
      // Scrolling down to the end reads what the mark pointed at.
      // The person scrolling decides whether the log follows: it does again once they reach the end. The offset moves
      // after the event, so it is read a moment later.
      .on_scroll_wheel((_e, cx) => cx.spawn(async (cx) => {
        this.landing = null;
        await cx.sleep(30);
        this.following = this.skip === 0 && this.atEnd();
        this.drawEarlier(v, cx);
        this.drawLater(v, cx);
        if (this.following && this.unseen) { this.unseen = false; cx.notify(); }
      }))
      .on_hover((over, cx) => { if (!over && this.hovered !== null) { this.hovered = null; cx.notify(); } })
      .items_center().px(this.side()).pt(SHADE + this.topBar()).pb(SHADE).gap(16).children(children);
  }

  // The line where the person last stopped reading (Will): what follows is new to them.
  // Dotted and quiet (Will): a run of 2 px dots on each side of the send ring's c-star, cut where the column ends.
  readRule(t) {
    const dots = (side) => h_flex().flex_1().min_w(0).overflow_hidden().gap(4).items_center()
      .when(side === "left", (el) => el.justify_end())
      .children(Array.from({ length: RULE_DOTS }, () => div().flex_none().size(2).rounded_full().bg(t.input)));
    return h_flex().items_center().py(4)
      .child(dots("left")).child(div().px(10).child(starMark(16, t.dim))).child(dots("right"));
  }

  // Keeps the end in sight as the chat writes, unless the person scrolled up to read; a chat shown anew starts at
  // its end. The last child is an empty mark, so revealing it shows the end of a row taller than the log.
  follow_tail(terminal, v, live) {
    const was = this.shown;
    // perf.seq counts the views written; updated is whole seconds, so two views in a second would look the same.
    const seen = { terminal, seq: v.perf?.seq ?? v.updated, live: live?.seq ?? 0, ask: v.ask?.n ?? 0 };
    this.shown = seen;
    if (was.terminal === seen.terminal && was.seq === seen.seq && was.live === seen.live) return;
    // An ask grows the line's box, so the log shrinks under it: show the end, the run it asks about.
    // Following holds from a scroll to the end until the person scrolls up: a size read here can be a frame old.
    // A chat opened again at its rule ([`log`]) starts there, not at its end.
    if (was.terminal !== terminal && this.toRule) { this.following = false; return; }
    // A chat opened at its kept place follows only if it showed its end and nothing came since; else new words
    // wait below, under the rule, with the quiet mark.
    if (was.terminal !== terminal && this.restored) {
      const r = this.restored;
      this.restored = null;
      this.following = r.end && !r.fresh;
      this.unseen = r.fresh;
      return;
    }
    if (was.terminal !== terminal || this.following || (seen.ask && seen.ask !== was.ask)) this.toEnd();
    // The person reads above: a quiet mark says new words wait below (newBelow).
    else this.unseen = true;
  }

  // A reply's line, with Copy for it: always its height, drawn only while the reply is hovered.
  saidEnd(t, e, block, key) {
    const shown = this.hovered === block || this.copied === key;
    // Close under the reply, and taking no room (its bottom margin gives its height back), so the gap to the next
    // block is the log's own gap, as between other blocks.
    return h_flex().h(16).mt(-12).mb(-16).gap(6).text_size(12).text_color(t.dim)
      // The time last (Will): hovered, it widens to the whole date, so nothing after it moves.
      .when(shown, (el) => el.children(slashed([this.copy(t, key, () => this.copied_text(e), "Copy reply"),
        ...(e.at ? [this.time(t, e.at, key)] : [])])));
  }

  // A prompt's line, its time and Copy: always its height, drawn only while the prompt is hovered.
  stamp(t, e, block, key) {
    const shown = this.hovered === block || this.copied === key;
    const items = [];
    // The time last: hovered, it widens to the whole date, so nothing after it moves.
    if (shown) items.push(this.copy(t, key, () => this.copied_text(e)));
    if (shown && e.at) items.push(this.time(t, e.at, key));
    return h_flex().h(16).mb(-10).gap(6).text_size(12).text_color(t.dim).children(slashed(items));
  }

  // A time (`at`, seconds): how long ago; hovered, the whole date. Last on its line, as it widens.
  time(t, at, key) {
    const d = new Date(at * 1000);
    return div().id(`time${key}`).hover((s) => s.text_color(t.muted))
      .on_hover((over, cx) => {
        if (over && this.overTime !== key) { this.overTime = key; cx.notify(); }
        else if (!over && this.overTime === key) { this.overTime = null; cx.notify(); }
      })
      .child(this.overTime === key ? fullDate(d) : ago(at * 1000));
  }

  // A line break written is a line break shown (markdown would join the lines): a prompt of several lines, or a
  // reply's short lines, keep their shape. Code comes in parts of its own, so no fence is touched.
  // Words selected in a reply or a prompt (`who`) open the comment box where the selection ended; the comments on
  // them not yet sent are painted.
  prose(key, text, who = null) {
    const kept = (text ?? "").replace(/([^\n])\n(?=[^\n])/g, "$1  \n");
    const view = TextView.markdown(key, kept).selectable(true).text_size(16).line_height(LEADING);
    if (!who) return view;
    const t = theme();
    return (this.pointsHere() ? this.points : []).filter((pt) => pt.kind === "chat" && pt.key === key && pt.from !== undefined)
      .reduce((el, pt) => el.highlight_range(pt.from, pt.to, t.selected), view)
      .on_selection_change((sel, cx) => {
        const words = (sel?.text ?? "").trim();
        if (this.popped) return;
        // A selection cleared takes its "Comment" button with it.
        if (!words) { if (this.marking?.ask) { this.marking = null; cx.notify(); } return; }
        this.mark(selected(sel, "chat", { who, key, words, ask: true }), "", cx);
      });
  }

  small(t, text) {
    return div().text_size(12).text_color(t.dim).child(text);
  }

  // "Thinking 4s": what the turn does while nothing else moves, breathing as "Running actions" does; the seconds
  // count up, so the draw comes again each second while it shows.
  doing(t, doing, terminal, cx) {
    const seconds = Math.max(0, Math.floor((Date.now() + (this.skews[terminal] ?? 0)) / 1000) - (doing.at ?? 0));
    const since = seconds < 1 ? "" : seconds < 60 ? `${seconds}s` : `${Math.floor(seconds / 60)}m ${seconds % 60}s`;
    if (!this.ticking) {
      this.ticking = true;
      cx.spawn(async (cx) => {
        const showing = () => {
          const t = this.target();
          const v = this.views[t];
          return !this.closed && this.mode === "chat" && this.skip === 0 && v?.doing && v.state === "working" && !this.live(t, v);
        };
        do { await cx.sleep(1000); cx.notify(); } while (showing());
        this.ticking = false;
      });
    }
    return h_flex().gap(6).items_center().text_size(12).text_color(t.dim)
      .child(div().id(`doing${terminal}`).child(div().loop("opacity", { from: 0.5, to: 1, period: 1600 })
        .child(doing.word)))
      .when(!!since, (el) => el.child(div().child(since)));
  }

  // Entry `e` of `terminal`'s chat, keyed by its id.
  entry(t, e, terminal) {
    const key = `${terminal}:${e.id}`;
    // Words given answering an ask say which ask they answer, above them. Its rule hangs in the margin, so its words
    // start where the replies, the line and the lines under it do.
    // A prompt that steered a turn (sent during it) has an accent rule; one not yet taken, a dashed rule.
    if (e.kind === "you") return div().ml(-16).pl(14).border_l(2).border_color(e.steered ? t.accent : t.input)
      .when(!!e.waiting, (el) => el.border_dashed())
      .when(!!e.asked, (el) => el.child(div().pb(4).text_size(12).text_color(t.dim).truncate().child(`OK? ${e.asked}`)))
      .when((e.files ?? []).length > 0, (el) => el.child(this.chips(t, e.files, false, key)
        .when((e.parts ?? []).length > 0 || (e.points ?? []).length > 0, (c) => c.pb(8))))
      .when((e.points ?? []).length > 0, (el) => el.child(this.sentPoints(t, e.points, key)
        .when((e.parts ?? []).length > 0, (c) => c.pb(8))))
      .child(this.parts(t, e, key));
    // Images a reply names follow its words as chips; a picture cosmic copied is a chip of its own.
    if (e.kind === "said") return (e.files ?? []).length === 0 ? this.parts(t, e, key)
      : v_flex().gap(8).child(this.parts(t, e, key)).child(this.chips(t, e.files, false, key));
    if (e.kind === "runs") return this.runs(t, e, terminal);
    if (e.kind === "picture") return e.file ? this.chips(t, [e.file], false, key) : this.small(t, "(picture)");
    // herdr's note about a helper (it exited, its turn ended): a quiet line, without the hc command it suggests.
    if (e.kind === "note") return this.small(t, e.text ?? "");
    return div();
  }

  // What Copy writes for entry `e`: the Markdown it came as, or each run's code.
  copied_text(e) {
    if (e.kind === "runs") return (e.runs ?? []).map((r) => r.code?.text ?? "").join("\n\n");
    return (e.parts ?? []).map((p) => p.kind === "code" ? "```" + (p.lang ?? "") + "\n" + p.text + "\n```" : p.text.trim()).join("\n\n");
  }

  // An entry's parts: prose as Markdown, code in a code view.
  parts(t, e, key) {
    const who = e.id === "live" ? null : e.kind === "said" ? "reply" : e.kind === "you" ? "prompt" : null;
    return v_flex().gap(12).children((e.parts ?? []).map((p, j) => {
      if (p.kind !== "code") return this.prose(`${e.kind}${key}:${j}`, p.text, who);
      const state = this.editors.get(`${key}:${j}`)?.state;
      return state ? this.code(t, `${key}:${j}`, state, p.text) : this.prose(`${e.kind}${key}:${j}`, "```\n" + p.text + "\n```");
    }));
  }

  // A code view on the surface color, as tall as its lines (up to CODE_LINES).
  // Copy floats at its top right while the pointer is over it, so nothing moves.
  code(t, key, state, text, label = null) {
    // Long lines wrap (Will: nothing cut at the box's edge), so the box is as tall as the lines the editor shows.
    const cols = Math.max(20, Math.floor(this.codeWidth() / CODE_ADVANCE) - 1);
    const total = text.split("\n").reduce((n, line) => n + wrapped(line, cols), 0);
    const all = this.open[`${key}:all`] === true;
    const lines = all ? total : Math.min(CODE_LINES, total);
    const selecting = this.selecting === key;
    const box = div().id(`code${key}`).relative().mx(-PAD).pl(PAD - EDITOR_INSET).pr(PAD).py(8).rounded(RADIUS).bg(t.surface)
      .on_hover((over, cx) => {
        if (over && this.overCode !== key) { this.overCode = key; cx.notify(); }
        else if (!over && (this.overCode === key || this.selecting === key)) {
          if (this.overCode === key) this.overCode = null;
          if (this.selecting === key) this.selecting = null;
          cx.notify();
        }
      })
      // The editor scrolls itself on the wheel, past its last line too, which would stop the log scrolling under
      // the pointer, and draws its own scrollbars. It is made twice as tall as its lines, under a box as tall as
      // them: with room to spare it has nothing to scroll, and the log takes the wheel. A cover over the code
      // keeps the pointer's clicks for selecting; a click lifts it until the pointer leaves.
      .when(!!label, (el) => el.child(h_flex().h(16).pl(EDITOR_INSET).text_size(12).text_color(t.dim).truncate().child(label)))
      .child(div().relative().h(lines * CODE_LINE + 4).overflow_hidden()
        .child(div().h(2 * total * CODE_LINE + 8 * CODE_LINE).child(Editor.new(state)))
        .when(!selecting, (el) => el.child(div().id(`cover${key}`).absolute().top(0).left(0).size_full().cursor_text()
          .on_mouse_down("left", (_e, cx) => { this.selecting = key; cx.notify(); }))))
      .when(this.overCode === key || this.copied === key,
        (el) => el.child(div().absolute().top(6).right(8).px(6).rounded(RADIUS).bg(t.surface).child(this.copy(t, key, () => state.value()))));
    if (total <= CODE_LINES) return box;
    // Longer code shows its first CODE_LINES; a line under it shows the rest, as a run line opens its run.
    return v_flex().gap(6).child(box)
      .child(h_flex().id(`all${key}`).text_size(12).text_color(t.dim).cursor_pointer().hover((s) => s.text_color(t.muted))
        .on_click((_e, cx) => { this.open[`${key}:all`] = !all; cx.notify(); })
        .child(all ? "Show fewer lines" : `Show all ${total} lines`));
  }


  // Copy: one look for every block; a click writes `text()` (plain text, or the Markdown it was written in) to the
  // clipboard, and it says Copied for a moment.
  copy(t, key, text, label = "Copy") {
    const copied = this.copied === key;
    return div().id(`copy${key}`).text_size(12).text_color(copied ? t.accent : t.dim).cursor_pointer()
      .hover((s) => s.text_color(t.foreground))
      .on_click((_e, cx) => {
        cx.stop_propagation();
        cx.write_to_clipboard(text());
        this.copied = key;
        cx.notify();
        cx.spawn(async (cx) => { await cx.sleep(1500); if (this.copied === key) { this.copied = null; cx.notify(); } });
      })
      // As wide as the word it shows: room kept for "Copied" left a hole after "Copy" (t4z).
      .child(copied ? "Copied" : label);
  }

  // Runs side by side: one line ("Ran 3 actions"), shut; a click lists them, and each run opens the same way.
  runs(t, e, terminal) {
    const key = `${terminal}:${e.id}`;
    const open = this.open[key] === true;
    // While they run, "Running actions" breathes softly in place of a count that would change with each run; it
    // settles once, into "Ran 3 actions / 4s".
    const cells = [e.running ? div().id(`breathe${key}`).child(div().loop("opacity", { from: 0.7, to: 1, period: 3200 })
      .child(e.title ?? "")) : div().child(e.title ?? "")];
    if (e.note) cells.push(div().child(e.note));
    if (e.asked) cells.push(div().child(e.asked));
    // Images the runs made or read show under the line, open or shut: chips that pop out.
    const files = (e.runs ?? []).flatMap((r) => r.files ?? []);
    const chips = (line) => files.length > 0 ? v_flex().gap(6).child(line).child(this.chips(t, files, false, key)) : line;
    // One action settled is its own line (Will: no "Ran 1 action" to open first): what it did, how it went.
    const runs = e.runs ?? [];
    if (runs.length === 1 && !e.running) {
      const r = runs[0];
      return chips(this.run(t, { ...r, asked: r.asked ?? e.asked, note: e.note }, terminal, e.id));
    }
    const line = this.fold(t, terminal, key, open, cells, e, e.id);
    const shown = chips(line);
    if (!open) return shown;
    // The runs keep the column's edge, as every line does.
    return v_flex().gap(6).child(shown)
      .children(runs.map((r) => this.run(t, r, terminal, e.id)));
  }

  // One run: its first line, shut; open, its code and what it gave.
  run(t, r, terminal, row) {
    const key = `${terminal}:${r.id}`;
    const open = this.open[key] === true;
    // What it did, in words (Sans: the model's prose; the command shows when it opens: Will, "too much on the
    // line"); then how it ended, as cosmic words it ("exit 1: …", "in background"), else, only where it
    // did not simply run, how it went. How the person answered its ask is on the group's line, not each run's.
    const status = r.ending ?? (r.status && r.status !== "ran" ? (r.status === "failed" && r.reason ? `failed: ${r.reason}` : r.status) : "");
    const cells = [div().truncate().min_w(0).child(r.summary ?? "")];
    // A failed run's ending is one step brighter than the line: no dot, no colour (Will).
    if (status) cells.push(div().truncate().min_w(0).when(r.status === "failed", (el) => el.text_color(t.muted)).child(status));
    if (r.note) cells.push(div().flex_none().child(r.note));
    const line = this.fold(t, terminal, key, open, cells, r, row);
    if (!open) return line;
    const boxes = r.parts?.length
      ? r.parts.map((p, j) => {
        const state = this.editors.get(`${key}:part${j}`)?.state;
        // The one box of a plain command needs no label; "in DIR" and the heredocs' names say something.
        const label = r.parts.length > 1 || p.label !== "command" ? p.label : null;
        return state ? this.code(t, `${key}:part${j}`, state, p.text, label) : null;
      }).filter((b) => b)
      : [this.editors.get(`${key}:code`)?.state].filter((s) => s).map((s) => this.code(t, `${key}:code`, s, r.code?.text ?? ""));
    if (!boxes.length) return line;
    return v_flex().gap(6).child(line).children(boxes)
      .when(!!r.output, (el) => el.child(this.output(t, `${key}:out`, r.output, "output", r.output_from === "end")));
  }

  // A turn that failed: cosmic's one sentence, and where it has more (an API's answer), a "Details" line that opens it.
  failed(t, v, terminal) {
    const key = `${terminal}:error`;
    const open = this.open[key] === true;
    // Quiet, as Will asked: 14 px muted words, a small dot in the warning color hung in the margin, as a toast's is.
    const said = div().relative().text_size(14).line_height(LEADING).text_color(t.muted)
      .child(div().absolute().left(-MARK + 2).top(7).size(6).rounded(3).bg(t.blocked))
      .child(v.error);
    if (!v.error_detail) return said;
    const line = h_flex().id(`fold${key}`).relative().text_size(12).text_color(t.dim).cursor_pointer()
      .hover((s) => s.text_color(t.muted))
      .on_click((_e, cx) => { this.open[key] = !open; cx.notify(); })
      .gap(6).items_center().child("Details").child(foldMark(t, open));
    return v_flex().gap(6).child(said).child(line)
      .when(open, (el) => el.child(this.output(t, `${key}:out`, v.error_detail, "raw")));
  }

  // What a run gave: plain mono that scrolls right, under a quiet "output" with Copy on hover (why it failed is on its line); past CODE_LINES
  // lines, a line under it shows the rest, as under code.
  output(t, key, text, label = "output", fromEnd = false) {
    const lines = text.split("\n");
    const all = this.open[`${key}:all`] === true;
    // A failed run's output shows its end, where the error is; "Show all" then sits above it.
    const shown = all ? lines : fromEnd ? lines.slice(-CODE_LINES) : lines.slice(0, CODE_LINES);
    const box = v_flex().id(`out${key}`).mx(-PAD).px(PAD).py(8).gap(4).rounded(RADIUS).bg(t.surface)
      .on_hover((over, cx) => {
        if (over && this.overCode !== key) { this.overCode = key; cx.notify(); }
        else if (!over && this.overCode === key) { this.overCode = null; cx.notify(); }
      })
      .child(h_flex().h(16).text_size(12).text_color(t.dim).child(label)
        .when(this.overCode === key || this.copied === key, (el) => el.child(div().ml_auto().child(this.copy(t, key, () => text)))))
      // Lines keep their shape (a test runner's ==== rules, tables): no wrap, nothing cut, the box scrolls right (Will).
      .child(h_flex().id(`outx${key}`).overflow_x_scroll().child(div().flex_none().font_family(MONO).text_size(CODE_SIZE)
        .line_height(`${CODE_LINE}px`).text_color(t.muted).whitespace_nowrap().child(shown.join("\n"))));
    if (lines.length <= CODE_LINES) return box;
    const more = h_flex().id(`all${key}`).text_size(12).text_color(t.dim).cursor_pointer().hover((s) => s.text_color(t.muted))
      .on_click((_e, cx) => { this.open[`${key}:all`] = !all; cx.notify(); })
      .child(all ? "Show fewer lines" : `Show all ${lines.length} lines`);
    return fromEnd ? v_flex().gap(6).child(more).child(box) : v_flex().gap(6).child(box).child(more);
  }

  // A line that opens and shuts what is under it: `cells` and how long `e` took, then ▸/▾; when it began and Copy
  // show while the line is hovered, at its far end, so nothing moves. Its code views are made on the click.
  fold(t, terminal, key, open, cells, e, row) {
    const shown = this.overFold === key;
    // Hovering how long it took adds when it began, in parens after it (Will).
    const took = `took${key}`;
    const when = e.at && this.overTime === took ? ` (${fullDate(new Date(e.at * 1000))})` : "";
    const facts = e.took ? [...cells, div().id(took).flex_none()
      .on_hover((over, cx) => {
        if (over && this.overTime !== took) { this.overTime = took; cx.notify(); }
        else if (!over && this.overTime === took) { this.overTime = null; cx.notify(); }
      })
      .child(e.took + when)] : cells;
    const ends = [];
    if (open && (shown || this.copied === key)) ends.push(this.copy(t, key, () => e.kind === "runs" ? this.copied_text(e) : e.code?.text ?? ""));
    return h_flex().id(`fold${key}`).relative().gap(6).items_center().text_size(12).text_color(t.dim)
      .on_hover((over, cx) => {
        if (over && this.overFold !== key) { this.overFold = key; cx.notify(); }
        else if (!over && this.overFold === key) { this.overFold = null; cx.notify(); }
      })
      .hover((s) => s.text_color(t.muted))
      .on_click((_ev, cx) => {
        this.open[key] = !open;
        // What opens shows: the log moves the least that shows its end (the row after it).
        if (!open) this.reveal = row ?? null;
        this.keepEditors(terminal, this.views[terminal]);
        cx.notify();
      })
      // The words start at the column's edge; the mark follows them, at the right (Will).
      .children(slashed(facts))
      .child(foldMark(t, open))
      .child(h_flex().gap(6).flex_none().ml_auto().children(slashed(ends)));
  }

  // Below the log: the rows "/" offers, the line with its send ring, then the model and where this is.
  foot(t, v, terminal, rows) {
    const name = v?.title ?? "";
    // The middle crumb: the space of the chat shown, or the space whose tabs are listed.
    const space = this.mode === "chat" ? agents().find((a) => a.address === terminal)?.space_name ?? v?.place
      : spaces().find((sp) => sp.active)?.name;
    // Each crumb opens its level: cosmic the spaces, the place the agents of this space, the chat itself.
    const crumb = (id, text, mode, color) => div().id(id).truncate().cursor_pointer()
      .text_color(this.mode === mode ? t.foreground : color).hover((s) => s.text_color(t.foreground))
      .on_click((_e, cx) => this.show(mode, cx)).child(text);
    // One line under the box (Will): where this is, then the model as people say it (no "N of M", Will); what the
    // ring does, or a note, at its right. A toast takes the whole line.
    if (this.note !== this.noteSeen) {
      this.noteSeen = this.note;
      if (this.note) this.expire(this.note);
    }
    const toast = this.toast(t, v, terminal);
    const model = v?.model_name ?? v?.model;
    const facts = toast ?? h_flex().h(FOOT_LINE).gap(14).items_center().text_size(12).text_color(t.dim)
      .child(h_flex().min_w(0).gap(6)
        .child(crumb("crumb-spaces", "cosmic", "spaces", t.dim).flex_none())
        .when(!!space, (el) => el.child(div().child("/")).child(crumb("crumb-agents", space, "agents", t.dim)))
        // The chat's own crumb names it: a click starts "/rename " in the line (t4z).
        .when(!!v && this.mode === "chat" && !this.shell, (el) => el.child(div().child("/")).child(div().id("crumb-chat").min_w(0)
          .truncate().cursor_pointer().text_color(t.foreground).hover((s) => s.text_color(t.muted))
          .on_click((_e, cx) => this.seed("/rename ", cx)).child(name)))
        // On the shell: the chat's crumb goes back to it, and the shell is where you are.
        .when(!!v && this.mode === "chat" && !!this.shell, (el) => el.child(div().child("/"))
          .child(div().id("crumb-chat").min_w(0).truncate().cursor_pointer().text_color(t.muted).hover((s) => s.text_color(t.foreground))
            .on_click((_e, cx) => this.shellOff(cx)).child(name))
          .child(div().child("/")).child(div().flex_none().text_color(t.foreground).child("shell"))))
      // Which agent answers (Will): cosmic or Claude Code, then its model and effort; at the right, with how the chat
      // stands and which chat it is after it (Will: right aligned).
      .when(!!v && this.mode === "chat", (el) => el.child(h_flex().ml_auto().flex_none().gap(6)
        .child(div().child(v.agent ?? ""))
        // The model and effort start the command that changes them in the line (t4z).
        .when(!!model, (el) => el.child(div().id("foot-model").cursor_pointer().text_color(t.muted)
          .hover((s) => s.text_color(t.foreground)).on_click((_e, cx) => this.seed("/model ", cx)).child(model)))
        .when(!!v?.effort, (el) => el.child(div().id("foot-effort").cursor_pointer()
          .hover((s) => s.text_color(t.foreground)).on_click((_e, cx) => this.seed("/effort ", cx)).child(v.effort)))))
      // No word for how the chat stands (Will): the log shows it working, an ask or an error.
      // A note that something went wrong is muted words after a small blocked dot, as an error in the log is (Will:
      // never orange words); one that tells what was done is dim.
      .when(!!this.note, (el) => el.child(h_flex().gap(6).items_center().when(!v || this.mode !== "chat", (el) => el.ml_auto()).min_w(0)
        .when(this.note !== this.okNote, (el) => el.child(div().flex_none().size(6).rounded_full().bg(t.blocked)))
        .child(div().min_w(0).truncate().text_color(this.note === this.okNote ? t.dim : t.muted).child(this.note))));
    // The bar: the rows, the line and the two lines under it, with no ground; a shadow above it (edge).
    return v_flex().items_center().px(this.side()).pb(14)
      .child(this.measure().pt(4).gap(6)
        .child(this.picker(t, rows))
        // The box hangs out by its border and padding on each side, as much: what is typed starts where the replies
        // do, and the send ring ends where they and the line under the box do (Will).
        .child(v_flex().id("box").mx(-this.hang())
          // Hidden while the word stands where it is; it fades in as the word's stars drift apart. The shell's box
          // stands in its place.
          .opacity(this.boxHidden(terminal) || this.shell ? 0 : 1)
          // Gone at once when a new chat opens; back slowly as the word's stars drift apart.
          .when(this.fading(terminal), (el) => el.transition("opacity", { duration: 700, delay: 250, easing: "ease-out" }))
          .rounded(RADIUS_BOX).border(1).border_color(v?.ask || this.confirm ? t.blocked : t.input)
          .child(this.asked(t, v))
          .when(this.files.length > 0, (el) => el.child(this.chips(t, this.files, true).pl(this.hang() - 1).pr(16).pt(8)))
          .when(this.points.length > 0, (el) => el.child(this.pointChips(t).pl(this.hang() - 1).pr(16).pt(8)))
          // The ring and the choices stay at the box's foot as it grows.
          .child(h_flex().px(this.hang() - 1).py(6).gap(8).items_end()
            // A click on the line is the line's: the root's own click handler would take the keys back.
            .child(this.lineEdits.reduce((el, name) => el.on_action(`cosmic-line.${name}`, (_e, cx) => this.edit(name, cx)),
              div().relative().flex_1().text_size(16).key_context(rows.length > 0 || this.mode !== "chat" ? LINE_PICK : LINE_BOX)
                .on_action("cosmic-line.complete", (_e, cx) => this.complete(cx))
                .on_action("cosmic-line.up", (_e, cx) => this.upDown("up", cx))
                .on_action("cosmic-line.down", (_e, cx) => this.upDown("down", cx))
                .on_action("cosmic-line.back", (_e, cx) => this.travel(-1, cx))
                .on_action("cosmic-line.forward", (_e, cx) => this.travel(1, cx)))
              .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
              // Under the line, so a click on it is the line's.
              .when(!this.typed, (el) => el.child(div().absolute().top(0).left(0).size_full().flex().items_center()
                // Hovering the + says what it does, in the box's own words (Will): no words under the bar.
                .text_color(t.muted).truncate().child(!this.overSend ? this.hint(v) : this.plusing(v) ? "Attach files"
                  : this.ringKind(v) === "stop" ? this.functions(v).find((f) => f.act === "stop")?.about ?? this.hint(v) : this.hint(v))))
              .child(this.secretAsked() ? Input.new(this.secret) : Textarea.new(this.line)))
            .child(this.confirm ? this.choices(t, { choices: [{ label: this.confirm.yes, call: "" }, { label: "Keep", call: null }] })
              : v?.ask ? this.choices(t, v.ask) : this.ring(t, v, this.ringKind(v)))))
        // The lines under the box come last: hidden through the intro, in once the box is in.
        .child(v_flex().id("foot").gap(2).opacity(this.boxHidden(terminal) ? 0 : 1)
          .when(this.fading(terminal), (el) => el.transition("opacity", { duration: 600, delay: 1000, easing: "ease-out" }))
          .child(facts)));
  }

  // The newest notification (the layout's toast mod hands each on: toast.js), in place of the line under the input
  // box while it lasts: as wide as the box, with a dot of its level, its title and body; a click runs its action and lets it go. Null when
  // none is showing.
  toast(t, v, terminal) {
    const n = shared("cosmic.toast");
    if (!n?.at || n.at === this.toastGone) return null;
    // News of the chat on screen is on screen already: herdr's toast for it stays away.
    const about = n.action?.args?.terminal ?? n.action?.args?.address;
    const body = String(n.body ?? "");
    if (this.mode === "chat" && v && (about === terminal || (!about && v.title && body.endsWith(` / ${v.title}`)))) return null;
    const lasts = Number(n.timeout) > 0 ? Number(n.timeout) : TOAST_MS;
    if (Date.now() - n.at >= lasts) return null;
    if (this.toastTimed !== n.at) {
      // Draw again when it ends, so the line under the box comes back.
      this.toastTimed = n.at;
      this.later?.(lasts - (Date.now() - n.at) + 20);
    }
    // As wide as the input box, hung out as the box is: its dot sits in the margin, so its title starts at the
    // same left edge as the rest; it takes no more height than the line it stands for, so nothing moves.
    const dot = { error: t.blocked, warning: t.working, success: t.done, info: t.accent }[n.level] ?? t.accent;
    return h_flex().id("toast").mx(-this.hang()).h(FOOT_LINE + 6).my(-3).pl(6).pr(10).gap(5).items_center().text_size(12)
      .cursor_pointer().min_w(0).hover((s) => s.opacity(0.8))
      .on_click(() => {
        if (n.action?.name) run(n.action.name, n.action.args ?? {});
        this.toastGone = n.at;
      })
      .child(div().flex_none().size(6).rounded(3).bg(dot))
      .text_color(t.dim)
      .children(slashed([div().flex_none().text_color(t.foreground).child(n.title),
        ...(n.body ? [div().truncate().text_color(t.muted).child(String(n.body).split("\n", 1)[0])] : [])]));
  }

  // What the empty line says Enter does: answer an ask, filter a list, or message whoever answers here.
  hint(v) {
    if (this.form) return this.form.fn.args[this.form.at]?.ask ?? "";
    if (this.mode === "agents") return "Filter agents, or / for functions";
    if (this.mode === "spaces") return "Filter spaces, or / for functions";
    if (this.confirm) return `Enter: ${this.confirm.yes.toLowerCase()} / Esc: keep it`;
    if (v?.ask) return v.ask.typing ?? "Or type what to do instead";
    // An empty window says how to begin, where you type (Will: not in the middle).
    if (!v) return "Type a prompt to start a chat, or / for functions";
    return v.agent ? `Message ${v.agent}, or / for functions` : "Type a message, or / for functions";
  }

  // What waits for the person (a permission Claude Code asks for), at the top of the line's own box: its summary
  // and its code. Its choices stand where the send ring does ([`choices`]).
  asked(t, v) {
    if (this.form) {
      // A form (Will): the function, what is answered so far, and the argument asked now, above the line.
      const f = this.form;
      return h_flex().pl(this.hang() - 1).pr(16).pt(10).pb(8).gap(8).items_center().text_size(14).border_b(1)
        .border_color(t.input)
        .child(div().flex_none().font_family(MONO).text_color(t.accent).child(f.fn.call))
        .children(f.values.slice(0, f.at).map((v, i) => div().flex_none().font_family(MONO)
          .child(!v ? "–" : f.fn.args[i]?.secret ? "•".repeat(8) : v)))
        // As a usage line writes it: <name> where the function needs it, [name] where it may go without.
        .child(div().min_w(0).truncate().font_family(MONO).text_color(t.muted)
          .child(!f.fn.args[f.at] ? "" : f.fn.args[f.at].required ? `<${f.fn.args[f.at].name}>` : `[${f.fn.args[f.at].name}]`))
        .child(div().ml_auto().flex_none().text_size(12).text_color(t.dim).child(`${f.at + 1} of ${f.fn.args.length} / Esc: cancel`));
    }
    if (this.confirm) {
      return h_flex().pl(this.hang() - 1).pr(16).pt(10).pb(8).gap(8).items_center().text_size(14).border_b(1)
        .border_color(t.input)
        .child(div().flex_none().text_color(t.blocked).child("OK?"))
        .child(div().min_w(0).truncate().child(this.confirm.title))
        .child(div().flex_none().text_color(t.dim).child(this.confirm.about));
    }
    const ask = v?.ask;
    if (!ask) return div();
    const code = (ask.code?.text ?? "").split("\n");
    const shown = code.slice(0, ASK_LINES).join("\n") + (code.length > ASK_LINES ? "\n…" : "");
    const more = ask.waiting > 1 ? `${ask.waiting - 1} more waiting` : "";
    const summary = ask.summary ?? "";
    return v_flex().pl(this.hang() - 1).pr(16).pt(10).pb(8).gap(8).border_b(1).border_color(t.input)
      .child(h_flex().gap(8).items_center().text_size(14)
        .child(div().flex_none().text_color(t.blocked).child("OK?"))
        // The tool's name only where the summary does not start with it (Read /path says Read already).
        .when(!!ask.tool && !summary.startsWith(ask.tool), (el) => el.child(div().flex_none().text_color(t.dim).child(ask.tool)))
        .child(h_flex().min_w(0).gap(6).children(asked_words(summary).map(([text, path]) =>
          div().truncate().min_w(0).when(path, (el) => el.font_family(MONO)).child(text))))
        .when(!!more, (el) => el.child(div().ml_auto().flex_none().text_size(12).text_color(t.dim).child(more))))
      // Code that only repeats the summary's path (Read /a/b) is left out, and so is all of it while the chat's
      // terminal shows under the line: it shows the code right there, and the ask once is enough.
      .when(!!shown.trim() && !summary.endsWith(shown.trim()) && !this.belowShownNow(), (el) => el.child(div().font_family(MONO).text_size(12).text_color(t.muted)
        .whitespace_normal().child(shown)));
  }

  // An ask's choices, in place of the send ring: each sends its call to the chat as typing it would; the first is
  // marked, as Enter on an empty line takes it.
  choices(t, ask) {
    return h_flex().flex_none().gap(6).children((ask.choices ?? []).map((c, i) => div().id(`choice-${i}`).px(10)
      .h(RING).flex().items_center().rounded(RADIUS).border(1).border_color(i === 0 ? t.accent : t.input).text_size(14)
      .cursor_pointer().hover((s) => s.bg(t.hover)).tooltip(c.call ? (i === 0 ? `${c.call} (Enter)` : c.call) : i === 0 ? "Enter" : "Esc")
      .on_click((_e, cx) => {
        // The line's own OK? (/close): its first choice says yes, the other puts it away.
        if (this.confirm) {
          const yes = i === 0 ? this.confirm.run : null;
          this.confirm = null;
          yes?.();
          return cx.notify();
        }
        cx.spawn(async (cx) => this.send(c.call, cx));
      })
      .child(c.label)));
  }

  // Files as chips: each its name and size; in the line (`removable`) with a × that takes it back, in the log with
  // its path on hover and, where cosmic did not take it, why. `files` are paths (the line) or the view's files.
  chips(t, files, removable, key = "line") {
    if (!files || files.length === 0) return div();
    return h_flex().flex_wrap().gap(6).children(files.map((file, i) => {
      const name = file.name ?? String(file.path).split("/").filter(Boolean).pop() ?? file.path;
      const about = [file.size, file.why].filter(Boolean).join(", ");
      // An image cosmic copied pops out over the chat on a click ([`pop`]).
      // The line's files are this machine's copies; the log's are the chat's, fetched here where it is on another.
      const asset = removable || file.kind !== "image" ? file.asset : this.asset(file);
      const opens = (file.kind === "image" && file.width > 0 && file.height > 0 && !!asset) || (file.kind === "text" && !file.why);
      const popped = this.popped?.path === file.path;
      return h_flex().id(`file-${key}-${i}`).h(24).px(8).gap(6).items_center().rounded(RADIUS).border(1)
        .border_color(file.why ? t.blocked : popped ? t.accent : t.input).text_size(14).max_w(280)
        .tooltip(about ? `${file.path} (${about})` : file.path)
        .when(opens, (el) => el.cursor_pointer().hover((s) => s.bg(t.hover))
          .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
          .on_click((_e, cx) => { this.showFile(popped ? null : { ...file, asset }, cx); }))
        .child(div().min_w(0).truncate().child(name))
        .when(!!file.size, (el) => el.child(div().flex_none().text_size(12).text_color(t.dim).child(file.size)))
        .when(removable, (el) => el.child(div().id(`unfile-${i}`).flex_none().text_color(t.dim).cursor_pointer()
          .hover((s) => s.text_color(t.foreground))
          .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
          .on_click((_e, cx) => {
            if (popped) this.popped = null;
            this.files.splice(i, 1);
            cx.notify();
          })
          .child("×")));
    }));
  }




  // Opens the comment box at `at` (n: a kept comment's, to change it), with `text` in it; `at.ask` shows only a
  // "Comment" button, so words selected to copy keep the keys.
  mark(at, text, cx) {
    this.marking = at;
    this.noteBox.set_value(text);
    if (!at.ask) {
      this.noteBox.focus();
      // Focused again once the press that opened it is over and the box is drawn: the press (on the "Comment" button,
      // over selected words) lands its focus after this.
      cx.spawn(async (cx) => { await cx.sleep(50); if (this.marking === at) { this.noteBox.focus(); cx.notify(); } });
    }
    cx.notify();
  }

  // Whether the next prompt's comments are for the chat on screen (or there are none): comments are on one chat's
  // words and files, and go to that chat alone.
  pointsHere() {
    return this.points.length === 0 || this.pointsFor === this.target();
  }

  // `points` as the next prompt's comments, numbered from 1 in order.
  renumber(points) {
    if (this.points.length === 0 && points.length > 0) this.pointsFor = this.target();
    this.points = points.map((pt, k) => ({ ...pt, n: k + 1 }));
  }

  // The comment box, beside its pin, inside the view: what is typed, and what Enter does.
  noteAt(t, mark, zm, vw, vh) {
    // On an image the box stands by its pin; on words, where the selection ended (in the window), or, with no place
    // known (a chip clicked), at the top right.
    const text = mark.kind === "text" || mark.kind === "chat";
    const x = text ? (mark.x ?? vw - NOTE_W - 40) : zm.ox + mark.x * zm.z;
    const y = text ? (mark.y ?? 60) + (mark.x === undefined ? 0 : 12) : zm.oy + mark.y * zm.z;
    const w = Math.min(NOTE_W, vw - 16);
    const left = Math.max(8, Math.min(vw - w - 8, text ? x - 20 : x + PIN));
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
        .when(!this.noteBox.value(), (el) => el.child(div().absolute().top(0).left(0).size_full().text_color(t.muted)
          .child("What about here?")))
        .child(Textarea.new(this.noteBox)))
      .child(h_flex().gap(8).text_size(12).text_color(t.dim)
        .child(div().child(kept ? "Enter keeps · ⌘Enter sends · empty deletes" : "Enter adds to the line · ⌘Enter sends now"))));
  }

  // The comment in the box, kept: changed where it was kept, else added to the next prompt's (a chip in the line);
  // with `now`, sent at once alone. An empty kept one goes.
  keepPoint(now, cx) {
    const mark = this.marking;
    const p = this.popped;
    if (!mark || (!p && mark.kind !== "chat")) return;
    const text = this.noteBox.value().replace(/\s+/g, " ").trim();
    this.marking = null;
    if (p) this.handle.focus(); else this.focusLine();
    // A kept comment (mark.n), or one added to them, is the kept ones' chat's; one sent now alone goes anywhere.
    const elsewhere = () => { this.note = OTHER_CHATS; cx.notify(); };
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
      : mark.kind === "text" ? this.reader.textPoint(p, mark, text) : { file: p, x: mark.x, y: mark.y, text };
    if (!point) return cx.notify();
    if (now) return this.sendPoints([{ ...point, n: 1 }], cx);
    if (!this.pointsHere()) return elsewhere();
    this.renumber([...this.points, point]);
    cx.notify();
  }


  // Shows `file` over the chat (an image, or a text file in the reader), or nothing: every way in or out goes here.
  // (Not `show`: that shows a mode, and a second method of one name replaces the first.)
  showFile(file, cx) {
    this.popped = file;
    this.marking = null;
    this.reader.show(file, cx);
    if (!file) this.focusLine();
    cx.notify();
  }

  // The text file at `path` as cosmic reads it (`cosmic agent herdr doc`, where the chat runs), for the reader:
  // {data, error}. `since`, the mtime it last read, has cosmic send no text where the file did not change. One read
  // takes at most DOC_WAIT.
  async readDoc(path, since) {
    const terminal = this.target();
    const on = terminal ? machineOf(terminal) : null;
    const after = since !== null ? ["--since", String(since)] : [];
    let data = null, error = "";
    try {
      const r = await exec(this.program(on), ["agent", "herdr", "doc", ...after, path],
        on ? { on, timeout: DOC_WAIT } : { timeout: DOC_WAIT });
      if (r.code !== 0) error = (r.stderr || r.stdout || "cosmic agent herdr doc failed").trim();
      else data = JSON.parse(r.stdout);
      if (data?.error) { error = data.error; data = null; }
    } catch (e) {
      error = String(e.message ?? e);
    }
    return { data, error };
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



  // Sends comments now, alone, to the chat on screen; what popped out goes away, so the answer shows.
  sendPoints(points, cx) {
    const terminal = this.target();
    if (!terminal) { this.note = "open a chat first"; return cx.notify(); }
    this.showFile(null, cx);
    this.toEnd();
    cx.spawn(async (cx) => {
      const r = await hc(["send", "--force", terminal, pointLines(points).replace(/\n$/, "")]);
      if (r.code !== 0) {
        this.note = (r.stderr || r.stdout || "the send failed").trim();
        this.renumber([...points, ...this.points]);
      }
      cx.notify();
    });
  }

  // One comment's chip: its number, what it is on, its words. `open` (a click), `remove` (its ×) and `shown` (its
  // box open) where given.
  commentChip(t, pt, id, name, open, remove, shown = false) {
    return h_flex().id(id).h(24).px(6).gap(6).items_center().rounded(RADIUS).border(1)
      .border_color(shown ? t.accent : t.input).text_size(14).max_w(360)
      .when(!!open, (el) => el.cursor_pointer().hover((s) => s.bg(t.hover))
        .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
        .on_click((_e, cx) => open(cx)))
      .child(div().flex_none().size(16).rounded(8).bg(t.accent).flex().items_center().justify_center()
        .text_size(10).font_weight(600).text_color(t.canvas).child(String(pt.n)))
      .child(div().flex_none().text_size(12).text_color(t.dim).child(name))
      .child(div().min_w(0).truncate().child(pt.text))
      .when(!!remove, (el) => el.child(div().id(`un${id}`).flex_none().text_color(t.dim).cursor_pointer()
        .hover((s) => s.text_color(t.foreground))
        .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
        .on_click((_e, cx) => { cx.stop_propagation(); remove(cx); })
        .child("×")));
  }

  // A sent prompt's comments, as chips: a click shows the comment box again, whole and not to edit, under them (a
  // second click shuts it); a comment on a file has a link there that opens the file (an image with that prompt's
  // pins).
  sentPoints(t, points, key) {
    const ids = points.map((_pt, i) => `sent-${key}-${i}`);
    const at = ids.indexOf(this.sentOpen);
    const nameOf = (pt) => pt.kind === "chat" ? whose(pt.who) : pt.name;
    const chips = h_flex().flex_wrap().gap(6).children(points.map((pt, i) =>
      this.commentChip(t, pt, ids[i], nameOf(pt), (cx) => {
        this.sentOpen = this.sentOpen === ids[i] ? null : ids[i];
        cx.notify();
      }, null, at === i)));
    if (at < 0) return chips;
    const pt = points[at];
    const asset = pt.kind === undefined ? this.asset(pt) : null;
    const opens = pt.kind === "text" ? (cx) => this.showFile({ path: pt.path, name: pt.name, kind: "text" }, cx)
      : pt.kind !== "chat" && asset && pt.width > 0 && pt.height > 0 ? (cx) => this.showFile({ path: pt.path,
        name: pt.name, kind: "image", width: pt.width, height: pt.height, asset,
        pins: points.filter((o) => o.kind === undefined && o.path === pt.path) }, cx)
      : null;
    return v_flex().gap(6).child(chips)
      .child(v_flex().id(`${ids[at]}-box`).max_w(NOTE_W).gap(4).p(8).rounded(RADIUS).border(1).border_color(t.accent)
        .bg(t.surface)
        .child(div().text_size(14).child(pt.text))
        .child(h_flex().gap(8).text_size(12).text_color(t.dim)
          .child(div().min_w(0).child(describe(pt, nameOf(pt))))
          .when(!!opens, (el) => el.child(div().id(`${ids[at]}-open`).flex_none().text_color(t.accent).cursor_pointer()
            .hover((s) => s.text_color(t.foreground))
            .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
            .on_click((_e, cx) => opens(cx))
            .child("Open")))));
  }

  // The comments for the next prompt, as chips in the line: a click opens the box again where it is, × takes it back.
  pointChips(t) {
    return h_flex().flex_wrap().gap(6).children(this.points.map((pt, i) => {
      const name = pt.kind === "chat" ? whose(pt.who) : pt.file.name ?? baseName(pt.file.path);
      const open = (cx) => {
        if (pt.kind !== "chat") this.showFile(pt.file, cx);
        this.mark(pt.kind ? { kind: pt.kind, n: pt.n } : { x: pt.x, y: pt.y, n: pt.n }, pt.text, cx);
      };
      const remove = (cx) => { this.renumber(this.points.filter((_p, k) => k !== i)); cx.notify(); };
      return this.commentChip(t, pt, `point-${i}`, name, open, remove);
    }));
  }

  // The send button: its glyph (send, steer, stop or +) inside a ring that fills clockwise with the context's share of its target, and turns
  // the blocked color past it.
  ring(t, v, kind = "send") {
    const share = Math.max(0, v?.context?.share ?? 0);
    const c = RING / 2;
    const r = c - STROKE;
    const circle = PathBuilder.stroke(STROKE).move_to(c, STROKE).arc_to(r, r, 0, false, true, c, RING - STROKE)
      .arc_to(r, r, 0, false, true, c, STROKE).build();
    let fill = null;
    if (share >= 1) {
      fill = circle;
    } else if (share >= RING_LEAST) {
      // Under a twentieth the arc is a speck that reads as a stray dot, not a measure: none until then.
      const angle = 2 * Math.PI * share;
      fill = PathBuilder.stroke(STROKE).move_to(c, STROKE)
        .arc_to(r, r, 0, share > 0.5, true, c + r * Math.sin(angle), c - r * Math.cos(angle)).build();
    }
    // The glyphs, drawn (fonts lack some, and fall back to color emoji). With nothing to send ("swap"), the ring
    // offers the file picker: a plus.
    const glyphs = kind === "plus" ? [PathBuilder.stroke(1.5).move_to(c - 5, c).line_to(c + 5, c).move_to(c, c - 5).line_to(c, c + 5).build()]
      : GLYPH_SETS[GLYPHS][kind](c);
    return div().id("send").relative().size(RING).flex_none().cursor_pointer()
      // What it does and how full the context is show in the line under the box while it is hovered ([`foot`]).
      .on_hover((over, cx) => { this.overSend = over; cx.notify(); })
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_click((_e, cx) => kind === "plus" ? this.pickFiles(cx) : kind === "stop" ? this.interrupt(cx) : this.submit(cx))
      .child(layer(circle, t.input))
      .when(!!fill, (el) => el.child(layer(fill, share >= 1 ? t.blocked : t.accent)))
      .children(glyphs.map((glyph) => layer(glyph, this.overSend ? t.foreground : t.muted)));
  }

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
  }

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
  }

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
  }

  // No chat here, or a new one that has nothing yet: what the line below does, in the middle of the sky.
  // No chat here, or a new one with nothing yet: the log is empty sky ([`word`] spells cosmic in it); the line says
  // how to begin ([`hint`]).
  empty(_t, _view, _cx) {
    return div().flex_1();
  }

  // Whether the box and the lines under it fade (true) or snap (false) to their opacity. A transition animates only
  // when it is already there before the change, so it starts a moment after the chat opens: the box snaps hidden
  // when a new chat opens, and fades in when the word's stars drift apart.
  fading(terminal) {
    return !!this.spell && this.spell.key === this.spellKey(terminal) && Date.now() - this.spell.at > 100;
  }

  // Whether the word "cosmic" stands where the line's box is, so the box waits hidden.
  boxHidden(terminal) {
    return !!this.spell && this.spell.key === this.spellKey(terminal) && !this.spell.leaving;
  }

  // What the intro is played for: the app's start, once; again each time cmd-shift-i or /splash asks (replays).
  spellKey(_terminal) {
    return `start#${this.replays}`;
  }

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
  }

}
