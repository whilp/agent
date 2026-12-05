// The sky behind a chat: distant stars and nebulae that start at the edges of the window and come in, denser
// and brighter, as the session's context nears its target (`share`, 0 to 1 and past it).
//
// Everything is drawn from fixed seeds, so the same share and size give the same sky; the paths are kept per
// size, share step and palette, so a frame that changes neither builds nothing.

import { PathBuilder } from "gpui-kit";

const STARS = 700;
const NEBULAE = 7;
const RINGS = 12; // circles per nebula; stacked, their alphas make a soft falloff
const LEVELS = 5; // star brightness steps, one path each
const STEP = 0.02; // the share is drawn in steps of this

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

const nebulae = (() => {
  const r = seeded(11);
  return Array.from({ length: NEBULAE }, (_, i) => ({
    side: i % 4, along: 0.12 + r() * 0.76, depth: r() * 0.12, radius: 0.16 + r() * 0.2, hue: i % 3,
    // Lobes: a cloud is a few overlapping glows, each off the centre by a share of the radius, sized and shaped apart.
    lobes: Array.from({ length: 3 }, () => ({ dx: r() * 1.2 - 0.6, dy: r() * 1.2 - 0.6, size: 0.45 + r() * 0.55,
      stretch: 0.6 + r() * 0.8 })),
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
export function sky(w, h, share, t) {
  const f = Math.round(Math.max(0, Math.min(1.2, share)) / STEP) * STEP;
  const key = `${Math.round(w)}x${Math.round(h)}:${f}:${t.foreground}${t.accent}${t.ansi5}${t.ansi6}`;
  if (kept.key === key) return kept.layers;
  const layers = [];
  if (w > 0 && h > 0) {
    // How far in the sky reaches, as a share of half the window: a rim at first, all of it at the target.
    const reach = 0.06 + 0.94 * Math.min(1, f);
    const hues = [t.accent, t.ansi5, t.ansi6];
    for (const n of nebulae) {
      if (n.depth > reach) continue;
      const [x, y] = place(n.side, n.along, n.depth, w, h);
      const r = n.radius * Math.min(w, h) * (0.35 + 0.85 * Math.min(1, f));
      // Faint at first; at the target the rings stack to about half opacity at the centre.
      const strength = 0.003 + 0.022 * Math.min(1, f);
      for (const lobe of n.lobes) {
        const lx = x + lobe.dx * r, ly = y + lobe.dy * r, lr = r * lobe.size;
        for (let k = RINGS; k >= 1; k--) {
          const rk = (lr * k) / RINGS;
          layers.push([ellipse(PathBuilder.fill(), lx, ly, rk * lobe.stretch, rk).build(), alpha(hues[n.hue], strength)]);
        }
      }
    }
    const levels = Array.from({ length: LEVELS }, () => PathBuilder.fill());
    const used = new Array(LEVELS).fill(false);
    for (const s of stars) {
      if (s.depth > reach) continue;
      // Brighter the farther the sky has passed it, and by its own light.
      const a = Math.min(1, (reach - s.depth) / 0.3 + 0.15) * s.light * (0.45 + 0.55 * Math.min(1, f));
      const level = Math.min(LEVELS - 1, Math.floor(a * LEVELS));
      const [x, y] = place(s.side, s.along, s.depth, w, h);
      ellipse(levels[level], x, y, s.size, s.size);
      used[level] = true;
    }
    levels.forEach((b, i) => { if (used[i]) layers.push([b.build(), alpha(t.foreground, (i + 1) / LEVELS)]); });
  }
  kept = { key, layers };
  return layers;
}
