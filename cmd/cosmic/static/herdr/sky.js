// The sky behind a chat: distant stars that start at the edges of the window and come in, denser and brighter, as
// the session's context nears its target (`share`, 0 to 1 and past it). Stars fade out as they near the column the
// chat is drawn in (`column`: its left and right edges), and none lie in it, so the text needs no ground of its own.
//
// Everything is drawn from fixed seeds, so the same share and size give the same sky; the paths are kept per
// size, share step and palette, so a frame that changes neither builds nothing.

import { PathBuilder } from "gpui-kit";

const STARS = 700;
const LEVELS = 5; // star brightness steps, one path each
const STEP = 0.02; // the share is drawn in steps of this
const FADE = 120; // px over which a star fades out toward the column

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

// Each star: the edge it starts from, where along it, how deep in (0 at the edge; most are near it), its size and
// its own brightness.
const stars = (() => {
  const r = seeded(7);
  return Array.from({ length: STARS }, () => ({
    side: Math.floor(r() * 4), along: r(), depth: Math.pow(r(), 1.8), size: r() < 0.88 ? 0.5 + r() * 0.5 : 1 + r() * 0.9,
    light: 0.35 + 0.65 * r(),
  }));
})();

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

let kept = { key: null, layers: [] };

// The sky's layers for a window of `w` by `h` px at `share`, in theme `t`: [path, color] pairs, back to front.
export function sky(w, h, share, t, column) {
  const f = Math.round(Math.max(0, Math.min(1.2, share)) / STEP) * STEP;
  const [left, right] = column ?? [w / 2, w / 2];
  const key = `${Math.round(w)}x${Math.round(h)}:${f}:${t.foreground}:${Math.round(left)}-${Math.round(right)}`;
  if (kept.key === key) return kept.layers;
  const layers = [];
  if (w > 0 && h > 0) {
    // How far in the sky reaches, as a share of half the window: a rim at first, all of it at the target.
    const reach = 0.06 + 0.94 * Math.min(1, f);
    const levels = Array.from({ length: LEVELS }, () => PathBuilder.fill());
    const used = new Array(LEVELS).fill(false);
    // Denser too: a quarter of the stars at first, all of them at the target.
    const shown = Math.round(STARS * (0.25 + 0.75 * Math.min(1, f)));
    for (const s of stars.slice(0, shown)) {
      if (s.depth > reach) continue;
      // Brighter the farther the sky has passed it, and by its own light.
      const a = Math.min(1, (reach - s.depth) / 0.3 + 0.15) * s.light * (0.2 + 0.8 * Math.min(1, f));
      const [x, y] = place(s.side, s.along, s.depth, w, h);
      const off = x < left ? left - x : x > right ? x - right : 0;
      const faded = a * Math.min(1, off / FADE);
      if (faded < 1 / LEVELS / 2) continue;
      const level = Math.min(LEVELS - 1, Math.floor(faded * LEVELS));
      ellipse(levels[level], x, y, s.size, s.size);
      used[level] = true;
    }
    levels.forEach((b, i) => { if (used[i]) layers.push([b.build(), alpha(t.foreground, (i + 1) / LEVELS)]); });
  }
  kept = { key, layers };
  return layers;
}
