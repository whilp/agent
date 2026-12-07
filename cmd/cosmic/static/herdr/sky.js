// The sky behind a chat: distant stars that start at the edges of the window and come in, denser and brighter, as
// the session's context nears its target (`share`, 0 to 1 and past it). Stars fade out as they near the column the
// chat is drawn in (`column`: its left and right edges), and none lie in it, so the text needs no ground of its own.
//
// Each chat has its own sky, from its own seed (the session's id): the same chat, share and size give the same
// sky. The paths are kept per seed, size, share step and palette, so a frame that changes none builds nothing.
//
// `Sky`, at the end, draws it: one screen's sky and the fades between, the shooting stars, and the intro that spells
// cosmic in stars. It keeps what it shows and asks the view that holds it (`host`) for the rest:
//   size(): the window's {w, h}; column(): the column's left and right edges; later(ms): draws again ms from now;
//   visible(): whether the window shows; chat(): whether a chat shows (not a list); quiet(): whether the intro
//   gives way (a list shows, or something is typed); above(): px of the window's strip above the view, which the sky
//   runs up into.

import { PathBuilder, div, Background } from "gpui-kit";

const STARS = 700;
const LEVELS = 5; // star brightness steps, one path each
const STEP = 0.02; // the share is drawn in steps of this
const FADE = 60; // px over which a star fades out toward the column
const GROUPS = 9; // twinkle groups: each pulses on its own period, so the stars never pulse together
// Each group's twinkle: its opacity swings between `from` and 1 every `period` ms (there and back). The periods are
// slow (5 to 16 s) and not multiples of each other, so the groups drift in and out of step; some swing deep, some
// barely.
export const TWINKLE = Array.from({ length: GROUPS }, (_, g) => ({
  from: [0.35, 0.7, 0.5, 0.8, 0.42, 0.62, 0.3, 0.75, 0.55][g], period: Math.round(5200 + 1370 * g + 400 * Math.sin(g * 2.3)),
}));
const CLUSTERS = 9; // knots of stars in each sky
const CLUSTERED = 0.32; // the share of stars that lie in a knot
// Waves of light that pass across the sky: a soft band (BANDS nested strips, each `width` px) sweeps along `axis`
// and back every `period` ms, lighting the stars under it; its strength swells between `from` and `to` every
// `swell` ms, so no two passes look alike.
export const WAVES = [
  { axis: "x", period: 34000, swell: 47000, from: 0.05, to: 0.6 },
  { axis: "y", period: 52000, swell: 29000, from: 0, to: 0.5 },
];
export const BANDS = [260, 150, 70];

// mulberry32: a small seeded random source.
function seeded(seed) {
  let s = seed >>> 0;
  return () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = Math.imul(s ^ (s >>> 15), 1 | s);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

// Each star of the sky of `seed`: the edge it starts from, where along it, how deep in (0 at the edge; most are near
// it), its size, its own brightness and its twinkle group. About a third lie in knots: close round a centre, mostly
// twinkling together.
let field = { seed: null, stars: [] };
function stars(seed) {
  if (field.seed === seed) return field.stars;
  const r = seeded(seed);
  const gauss = () => (r() + r() + r() - 1.5) / 1.5;
  const knots = Array.from({ length: CLUSTERS }, () => ({
    side: Math.floor(r() * 4), along: 0.05 + 0.9 * r(), depth: Math.pow(r(), 1.6) * 0.9,
    spread: 0.035 + 0.05 * r(), group: Math.floor(r() * GROUPS),
  }));
  const made = Array.from({ length: STARS }, () => {
    const size = r() < 0.88 ? 0.5 + r() * 0.5 : 1 + r() * 0.9, light = 0.35 + 0.65 * r();
    if (r() < CLUSTERED) {
      const k = knots[Math.floor(r() * CLUSTERS)];
      return {
        side: k.side, along: Math.max(0, Math.min(1, k.along + gauss() * k.spread)),
        depth: Math.max(0, k.depth + Math.abs(gauss()) * k.spread * 1.6 * (r() < 0.5 ? -1 : 1)), size, light: Math.min(1, light + 0.2),
        group: r() < 0.75 ? k.group : Math.floor(r() * GROUPS),
      };
    }
    return { side: Math.floor(r() * 4), along: r(), depth: Math.pow(r(), 1.8), size, light, group: Math.floor(r() * GROUPS) };
  });
  field = { seed, stars: made };
  return made;
}

// A seed of `text` (FNV-1a), for a chat named by something other than a number.
export function seedOf(text) {
  let h = 0x811c9dc5;
  for (const c of String(text)) h = Math.imul(h ^ c.codePointAt(0), 0x01000193) >>> 0;
  return h;
}

// A point `depth` (share of half the window) in from `side`, `along` it.
function place(side, along, depth, w, h) {
  if (side === 0) return [along * w, depth * h * 0.5];
  if (side === 1) return [w - depth * w * 0.5, along * h];
  if (side === 2) return [along * w, h - depth * h * 0.5];
  return [depth * w * 0.5, along * h];
}

// A closed ellipse as part of `b`.
function ellipse(b, x, y, rx, ry) {
  return b.move_to(x + rx, y).arc_to(rx, ry, 0, false, true, x - rx, y).arc_to(rx, ry, 0, false, true, x + rx, y).close();
}

const alpha = (color, a) => color.slice(0, 7) + Math.round(Math.max(0, Math.min(1, a)) * 255).toString(16).padStart(2, "0");

// The last few skies built, by key: a crossfade draws two levels of one sky at once.
const kept = new Map();

// The sky's layers for a window of `w` by `h` px at `share`, in theme `t`: [path, color, group] triples; `group`
// indexes TWINKLE. `layers.glow` holds the same stars again as [path, color] pairs by brightness, without the
// twinkle, for the waves to light.
export function sky(w, h, share, t, column, seed = 7) {
  const f = Math.round(Math.max(0, Math.min(1.2, share)) / STEP) * STEP;
  const [left, right] = column ?? [w / 2, w / 2];
  const key = `${seed}:${Math.round(w)}x${Math.round(h)}:${f}:${t.foreground}:${Math.round(left)}-${Math.round(right)}`;
  const had = kept.get(key);
  if (had) return had;
  const layers = [];
  layers.glow = [];
  if (w > 0 && h > 0) {
    // How far in the sky reaches, as a share of half the window: a rim at first, all of it at the target.
    const reach = 0.06 + 0.94 * Math.min(1, f);
    const levels = Array.from({ length: LEVELS * GROUPS }, () => PathBuilder.fill());
    const used = new Array(LEVELS * GROUPS).fill(false);
    // Denser too: a quarter of the stars at first, all of them at the target.
    const shown = Math.round(STARS * (0.25 + 0.75 * Math.min(1, f)));
    const glow = Array.from({ length: LEVELS }, () => PathBuilder.fill());
    const lit = new Array(LEVELS).fill(false);
    for (const s of stars(seed).slice(0, shown)) {
      if (s.depth > reach) continue;
      // Brighter the farther the sky has passed it, and by its own light.
      const a = Math.min(1, (reach - s.depth) / 0.3 + 0.15) * s.light * (0.2 + 0.8 * Math.min(1, f));
      const [x, y] = place(s.side, s.along, s.depth, w, h);
      const off = x < left ? left - x : x > right ? x - right : 0;
      const faded = a * Math.min(1, off / FADE);
      if (faded < 1 / LEVELS / 2) continue;
      const level = Math.min(LEVELS - 1, Math.floor(faded * LEVELS));
      const slot = s.group * LEVELS + level;
      ellipse(levels[slot], x, y, s.size, s.size);
      used[slot] = true;
      ellipse(glow[level], x, y, s.size, s.size);
      lit[level] = true;
    }
    levels.forEach((b, i) => {
      if (used[i]) layers.push([b.build(), alpha(t.foreground, ((i % LEVELS) + 1) / LEVELS), Math.floor(i / LEVELS)]);
    });
    layers.glow = glow.flatMap((b, i) => lit[i] ? [[b.build(), alpha(t.foreground, 0.4 + 0.6 * (i + 1) / LEVELS)]] : []);
  }
  kept.set(key, layers);
  if (kept.size > 4) kept.delete(kept.keys().next().value);
  return layers;
}

// A shooting star: where it starts and ends (px), away from the column, and the streak it draws. `seed` picks it.
export function meteor(w, h, column, seed) {
  const r = seeded(seed);
  const [left, right] = column;
  const leftSide = r() < 0.5 && left > 160 || right > w - 160;
  const lo = leftSide ? 0 : right + 40, hi = leftSide ? left - 40 : w;
  const x0 = lo + r() * Math.max(0, hi - lo), y0 = r() * h * 0.4;
  // Down and away from the column, 25 to 45 degrees below level.
  const angle = (25 + r() * 20) * Math.PI / 180, run = 100 + r() * 100;
  const dir = leftSide ? -1 : 1;
  return { id: seed, x0, y0, x1: x0 + dir * Math.cos(angle) * run, y1: y0 + Math.sin(angle) * run, dir, angle };
}

// The streak of meteor `m`, in a box TAIL px square: a line from its tail to its head, fading toward the tail.
export const TAIL = 60;
export function streak(m) {
  const dx = Math.cos(m.angle) * TAIL * 0.95, dy = Math.sin(m.angle) * TAIL * 0.95;
  const head = m.dir > 0 ? [TAIL, TAIL] : [0, TAIL];
  return PathBuilder.stroke(1).move_to(head[0] - m.dir * dx, head[1] - dy).line_to(head[0], head[1]).build();
}

// "cosmic" in stars, for an empty chat: IBM Plex Mono Regular's glyphs (the kit's own font) drawn at 80 px and
// sampled every 4 px, a star where the glyph covers 40% of the cell (traced by a script, not by hand). The first c is
// the c-star (Will): five stars in its bowl draw the mark's star (cstar.svg), clear of the c's ends.
const WORD = [
  "                                                     #",
  "                                                    ##",
  "                                                    ##",
  "",
  "",
  "  #####       #####       ######   ## ### ###    #####        #####",
  " ###  ##     ### ###     ##   ###  ### ### ##    #####       ###  ##",
  " #     #    ##     ##   ##         ##   #   #       ##       #     #",
  "##          ##     ##   ##         ##   #   ##      ##      ##",
  "##   #      ##     ##    ######    ##   #   ##      ##      ##",
  "##  ###     ##     ##     ######   ##   #   ##      ##      ##",
  "##   #      ##     ##          ##  ##   #   ##      ##      ##",
  "##     #    ##     ##          ##  ##   #   ##      ##      ##     #",
  " ##   ###    ##   ##    ###    ##  ##   #   ##      ##       ##   ###",
  "  ######     #######     #######   ##   #   ##   #########    ######",
  "    ##          #          ###                                  ##",
];
// The word's stars as [col, row], and how many columns and rows it spans.
export function spelled() {
  const dots = [];
  WORD.forEach((row, y) => [...row].forEach((c, x) => { if (c === "#") dots.push([x, y]); }));
  return { dots, cols: Math.max(...WORD.map((r) => r.length)), rows: WORD.length };
}

// The stars of the full sky the word comes out of: `n` of them over the whole window, each [x, y, size], from `seed`.
export function scattered(n, w, h, seed = 7) {
  const r = seeded(seed * 7 + 3);
  const knots = Array.from({ length: CLUSTERS }, () => [r() * w, r() * h, 18 + r() * 50]);
  const size = () => r() < 0.85 ? 1 + r() : 2 + r();
  return Array.from({ length: n }, () => {
    if (r() >= CLUSTERED) return [r() * w, r() * h, size()];
    const [kx, ky, spread] = knots[Math.floor(r() * CLUSTERS)];
    const a = r() * Math.PI * 2, d = spread * Math.sqrt(-2 * Math.log(1 - r() * 0.95));
    return [Math.max(0, Math.min(w, kx + Math.cos(a) * d)), Math.max(0, Math.min(h, ky + Math.sin(a) * d)), size()];
  });
}

// Where star `i` of the word goes when the chat begins: out in the sky beside the column, left or right.
export function drift(i, w, h, column, seed = 7) {
  const r = seeded(seed * 131 + i * 7919);
  const [left, right] = column ?? [w / 2, w / 2];
  const leftSide = r() < 0.5;
  const band = leftSide ? [8, Math.max(8, left - FADE)] : [Math.min(w - 8, right + FADE), w - 8];
  return [band[0] + r() * (band[1] - band[0]), 8 + r() * (h - 16)];
}

const SKY_IN = 700; // ms a new screen's sky takes to fade in
const SKY_BURST = 450; // ms a dropped sky's stars take to flare before it fades to its new level
const SKY_FADE = 2400; // ms a sky takes to fade to its new level after a jump (a compacted chat)
const WORD_PITCH = 4; // px between the stars that spell cosmic (sampled from Plex Mono at 80 px every 4 px)
const WORD_SKY = 320; // stars in the full sky the word comes out of
const WORD_IN = 450; // ms the full sky takes to fade in
const WORD_FADE = 1200; // ms the rest of that sky takes to fade as the word shows
const WORD_SHOWS = 700; // ms the word takes to show in the middle
const WORD_SLIDE = 900; // ms it takes to slide down to the box
export const WORD_DRIFT = 2400; // ms its stars take to drift apart to the sides
const WORD_REVEAL = 750; // ms from the start: the word shows in the middle
const WORD_DOWN = 2150; // ms from the start: it slides down
const WORD_APART = 3250; // ms from the start: its stars drift apart and the box shows
const BOX_CENTER_FROM_FOOT = 80; // px from the window's foot to the middle of the line's box (main.js foot)

const layer = (path, color) => window.paint_path(path, color).absolute().top(0).left(0).size_full();
const full = () => div().absolute().top(0).left(0).size_full();

// The sky's stars: each twinkle group's paths in a box that pulses natively (a path itself takes no motion), then
// the waves. A wave is a strip that slides across the window and back (a native loop on `left` or `top`) and clips
// the stars' glow; the glow inside slides the other way on the same clock, so the stars stay put and only the
// light moves. Nested strips of different widths make the band's edges soft.
export function starsOf(layers, w, h) {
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
const clear = (color) => color.slice(0, 7) + "00";

export class Sky {
  // `fixed`: a share to draw every sky at, in place of the screen's (the layout's props.sky, to look at it).
  constructor(host, fixed = null) {
    this.host = host;
    this.fixed = fixed;
    this.id = null; // the sky shown: each screen has its own
    this.since = 0; // when it began to show, so its stars fade in
    this.level = null; // {id, level, share}: the share last drawn, in STEP steps
    this.fade = null; // {share, at, burst}: a jump in the same sky, crossfading from the old share
    this.steps = {}; // terminal -> the tenths of its context target passed, for the shooting stars
    this.due = false; // the chat shown passed another tenth: a shooting star at the next change drawn
    this.meteor = null; // the shooting star crossing now: meteor()'s, and whether it moved to its end yet
    this.spell = null; // the intro playing: {key, at, leaving}
    this.spelled = false; // the intro played once (the app's start)
    this.replays = 0; // how many times the intro was asked for again (cmd-shift-i, /splash)
    this.replaying = false;
  }

  get size() { return this.host.size(); }

  // Whether `terminal`'s context passed another tenth since its last view read (the first read only takes note);
  // where it is the chat `shown`, a shooting star is due.
  passed(terminal, view, shown) {
    const step = Math.floor((view?.context?.share ?? 0) * 10);
    const was = this.steps[terminal];
    this.steps[terminal] = Math.max(step, was ?? 0);
    if (was !== undefined && step > was && shown) this.due = true;
  }

  // Lets go of what it keeps for `terminal`, a chat herdr no longer has.
  forget(terminal) {
    delete this.steps[terminal];
  }

  // The shooting star that is due, if one is.
  shootIfDue(cx) {
    if (!this.due) return;
    this.due = false;
    cx.spawn(async (cx) => this.shoot(cx));
  }

  // A shooting star each time the shown chat's context passes another tenth of its target: drawn at its start, then
  // moved to its end by a native transition, so the script draws twice for each. None while the window is hidden.
  async shoot(cx) {
    const { w, h } = this.size;
    if (this.meteor || !this.host.visible() || w === 0) return;
    this.meteor = { ...meteor(w, h, this.host.column(), Date.now()), moved: false };
    cx.notify();
    await cx.sleep(50);
    this.meteor.moved = true;
    cx.notify();
    await cx.sleep(2800);
    this.meteor = null;
    cx.notify();
  }

  // The intro again, to look at it.
  replay() {
    this.replays += 1;
    this.replaying = true;
  }

  // The layers behind the screen: its sky at `share` (seeded by `id`, each screen its own), a shooting star, and
  // the intro (its stars seeded by `seedId`, the chat's).
  render(t, share, id, seedId) {
    const { w } = this.size;
    // The sky runs up past the view's top into the layout's strip above it (host.above()), which draws its top part
    // from what `drawn` says (bar.js Strip); here it is drawn whole and the part above is cut off.
    const above = this.host.above();
    const h = this.size.h + above;
    share = this.fixed ?? share;
    const later = (ms) => this.host.later(ms);
    // A new screen's stars fade in.
    if (id !== this.id) {
      this.id = id;
      this.since = Date.now();
      later(40);
    }
    const shown = Date.now() - this.since >= 30;
    // A jump in the same sky (a compacted chat's share drops at once) crossfades from the old level to the new one
    // over SKY_FADE, instead of the stars blinking out; the share's small steps as a chat grows draw in place.
    const level = Math.round(Math.min(1.2, share) / STEP);
    // A drop first flares: the old stars burst bright for SKY_BURST, then fade.
    if (this.level?.id === id && Math.abs(level - this.level.level) > 2) {
      const burst = level < this.level.level ? SKY_BURST : 0;
      this.fade = { share: this.level.share, at: Date.now(), burst };
      for (const ms of [40, burst, burst + 40, burst + SKY_FADE + 50]) if (ms > 0) later(ms);
    }
    this.level = { id, level, share };
    const since = this.fade ? Date.now() - this.fade.at : Infinity;
    const fade = this.fade && since < this.fade.burst + SKY_FADE ? this.fade : null;
    const flaring = !!fade && since >= 30 && since < fade.burst;
    const faded = !!fade && since >= fade.burst + 30;
    const column = this.host.column();
    this.drawn = { id, share, column, w, h, above };
    const skyEl = div().id(`sky${id}`).absolute().top(-above).left(0).w(w).h(h).opacity(shown ? 1 : 0)
      .transition("opacity", { duration: SKY_IN, easing: "ease-out" })
      .when(!!fade, (el) => {
        const old = sky(w, h, fade.share, t, column, seedOf(id));
        return el.child(div().id(`skyold${fade.at}`).absolute().top(0).left(0).size_full()
          .opacity(faded ? 0 : 1).transition("opacity", { duration: SKY_FADE, easing: "ease-in-out" })
          .children(starsOf(old, w, h))
          // The burst: every star lit at once, in fast, then out with the rest.
          .when(fade.burst > 0, (el) => el.child(div().id(`skyburst${fade.at}`).absolute().top(0).left(0).size_full()
            .opacity(flaring ? 1 : 0).transition("opacity", flaring ? { duration: fade.burst, easing: "ease-out" }
              : { duration: SKY_FADE / 2, easing: "ease-in" })
            .children([...old.glow, ...old.glow].map(([path, color]) => layer(path, color))))));
      })
      .child(div().id(`skynew${this.fade?.at ?? 0}`).absolute().top(0).left(0).size_full()
        .opacity(fade && !faded ? 0 : 1).transition("opacity", { duration: SKY_FADE, easing: "ease-in-out" })
        .children(starsOf(sky(w, h, share, t, column, seedOf(id)), w, h)));
    return [skyEl, ...(this.meteor ? [this.shooting(t)] : []), ...this.word(t, seedId)];
  }

  // The shooting star: a streak whose head leads, sliding from its start to its end and fading as it goes.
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

  // Whether the box and the lines under it fade (true) or snap (false) to their opacity. A transition animates only
  // when it is already there before the change, so it starts a moment after the intro starts: the box snaps hidden
  // when it starts, and fades in when the word's stars drift apart.
  fading() {
    return !!this.spell && this.spell.key === this.key() && Date.now() - this.spell.at > 100;
  }

  // Whether the word "cosmic" stands where the line's box is, so the box waits hidden.
  boxHidden() {
    return !!this.spell && this.spell.key === this.key() && !this.spell.leaving;
  }

  // What the intro is played for: the app's start, once; again each time it is asked for (replays).
  key() {
    return `start#${this.replays}`;
  }

  // The app opens in five steps (Will): black; a full sky fades in, quickly; "cosmic", in Plex Mono stars,
  // shows in the middle as the rest of that sky fades; it slides down to where the line's box is; its stars drift
  // apart to the sides, and the box fades in where it stood. Each step is a new target for native transitions, so
  // the mod draws only at the steps. The first key goes straight to the last step, and lands in the line.
  word(t, seedId) {
    const { w, h } = this.size;
    const later = (ms) => this.host.later(ms);
    // Once, when the app starts (Will), over whatever chat shows; asked for again, it plays over any chat.
    const empty = this.host.chat() && (!this.spelled || this.replaying);
    const key = this.key();
    const now = Date.now();
    if (this.spell?.key !== key) {
      this.spell = empty ? { key, at: now, leaving: 0 } : null;
      if (this.spell) this.spelled = true;
      if (this.spell) for (const ms of [30, WORD_REVEAL, WORD_DOWN, WORD_APART]) later(ms + 20);
    }
    if (this.spell && !this.spell.leaving && (this.host.quiet() || now - this.spell.at >= WORD_APART)) {
      this.spell.leaving = now;
      later(WORD_DRIFT + 100);
    }
    if (this.spell?.leaving && now - this.spell.leaving > WORD_DRIFT) this.replaying = false;
    if (!this.spell || w <= 0 || (this.spell.leaving && now - this.spell.leaving > WORD_DRIFT)) return [];
    const since = now - this.spell.at;
    const stage = this.spell.leaving ? "apart" : since < 25 ? "black" : since < WORD_REVEAL ? "sky"
      : since < WORD_DOWN ? "middle" : "down";
    const seed = seedOf(seedId);
    const star = (id, x, y, size, opacity, i) => div().id(id).absolute().left(x - size / 2).top(y - size / 2).size(size)
      .opacity(opacity)
      .child(div().size_full().rounded(size / 2).bg(t.foreground).loop("opacity", { ...TWINKLE[i % TWINKLE.length], to: 1 }));
    // The full sky: in at once, out as the word shows.
    const full = stage === "apart" || stage === "down" ? [] : scattered(WORD_SKY, w, h, seed)
      .map(([x, y, size], i) => star(`sky${key}-${i}`, x, y, size, stage === "sky" ? 0.8 : 0, i)
        .transition("opacity", stage === "sky" ? { duration: WORD_IN, easing: "ease-out" }
          : { duration: WORD_FADE, easing: "ease-in-out" }));
    const { dots, cols, rows } = spelled();
    const pitch = WORD_PITCH;
    const column = this.host.column();
    const [left, right] = column;
    const x0 = (left + right) / 2 - ((cols - 1) * pitch) / 2;
    const half = ((rows - 1) / 2) * pitch;
    // In the middle of the window, then where the line's box is.
    const y0 = stage === "down" || stage === "apart" ? h - BOX_CENTER_FROM_FOOT - half : h / 2 - half;
    const word = dots.map(([c, r], i) => {
      const [x, y] = stage === "apart" ? drift(i, w, h, column, seed) : [x0 + c * pitch, y0 + r * pitch];
      const shown = stage === "middle" || stage === "down" ? 0.9 : 0;
      const move = stage === "apart" ? { duration: WORD_DRIFT, easing: "ease-out" } : { duration: WORD_SLIDE, easing: "ease-in-out" };
      return star(`word${key}-${i}`, x, y, 2, shown, i)
        .transition("left", move).transition("top", move)
        .transition("opacity", stage === "apart" ? { duration: WORD_DRIFT - 400, delay: 400, easing: "ease-in" }
          : { duration: WORD_SHOWS, easing: "ease-out" });
    });
    return [...full, ...word];
  }
}
