// The sky behind a chat: distant stars that start at the edges of the window and come in, denser and brighter, as
// the session's context nears its target (`share`, 0 to 1 and past it). Stars fade out as they near the column the
// chat is drawn in (`column`: its left and right edges), and none lie in it, so the text needs no ground of its own.
//
// Each chat has its own sky, from its own seed (the session's id): the same chat, share and size give the same
// sky. The paths are kept per seed, size, share step and palette, so a frame that changes none builds nothing.

import { PathBuilder } from "gpui-kit";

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
// the c-star (Will): five stars in its bowl draw the mark's star (main.js cstar), clear of the c's ends.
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
