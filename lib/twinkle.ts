// THE TWINKLE (diamond and prismatic wings, Walt 2026-11-29): tiny bright
// four-point glints that pop in, peak and fade at fixed spots on the
// feathers, like light catching the facets of a cut stone. Drawn by
// components/Wings.tsx (WingsTwinkle) with the CSS in app/globals.css
// (.wings-twinkle). Pure, no React; tested by scripts/test-phase3.ts.

// ============================ TUNING ========================================
// Change these and reload; nothing else needs touching.

// How many glints per wing set: the Profile and the splash (full art), the
// plates, tags, header, Home and leaderboard (mini art at 2x or more), and the
// smallest wings (the 3-player plates, 1.4x, about 39px wide).
export const TWINKLE_COUNT = { full: 7, mini: 4, small: 2 } as const;
// Below this wings scale the mini art counts as "small".
export const TWINKLE_SMALL_SCALE = 1.7;

// One glint's cycle, in seconds: each spot has its own length in this range
// and its own start, so they never flash together.
export const TWINKLE_CYCLE_MIN_S = 2.2;
export const TWINKLE_CYCLE_MAX_S = 4.8;
// The flash's shape inside a cycle (pop in by 7%, hold, gone by 26%, dark
// for the rest) is the @keyframes wings-twinkle in app/globals.css.

// The glint's size (the length of its rays), per tier: a share of the wings'
// width, held between a floor and a ceiling in px so it reads on a plate and
// stays fine on the Profile. (2026-11-29: 25% smaller than the first pass,
// which was 0.2 / 12 / 34 for both.)
export const TWINKLE_SIZE: Record<"diamond" | "prism", { share: number; minPx: number; maxPx: number }> = {
  diamond: { share: 0.15, minPx: 9, maxPx: 26 },
  prism: { share: 0.15, minPx: 9, maxPx: 26 },
};
// Its brightness at the peak (opacity, 0 to 1).
export const TWINKLE_PEAK = 1;

// PRISMATIC'S GLINT COLOURS, from the feather under each one (its measured
// hue, saturation and lightness, in TWINKLE_SPOTS): the glow and rays are that
// colour pushed a little -- saturation x this boost (never past the patch's own
// range), lightness up by these points -- so a pale icy feather gets a pale
// tint and a strong one its strong colour. The core is always white.
export const TWINKLE_PRISM_SAT_BOOST = 1.15;
export const TWINKLE_PRISM_GLOW_LIGHTEN = 10;
export const TWINKLE_PRISM_RAY_LIGHTEN = 15;
export const TWINKLE_PRISM_LIGHT_MAX = 97;

// ============================================================================

export type TwinkleKind = "diamond" | "prism";

// THE SPOTS, in % of the art's width and height (the 1075 x 695 canvas), on
// solid feather (opaque for about 2.4% of the width all round, read from
// full-diamond.webp and full-prismatic.webp, which share silver's outline;
// the glints are not clipped to the wings, so the centre must be on one) and outside the
// avatar. In order of distance from the avatar: the first two (one per wing)
// stay clear of the avatar even on the 1.4x wings, the first four on the 2x
// ones; the rest show only at full size. Each has its own cycle position in
// [0, 1) (spread across the range above) and start (a share of a cycle).
// PRISMATIC'S also carry the colour of the feather under them AS IT APPEARS:
// the average colour of a small patch round the spot (radius 14 of the 1075
// units, alpha-weighted) in full-prismatic.webp, as hue (degrees), saturation
// and lightness (0-100), with satMax the patch's own saturation range (90th
// percentile of its pixels). Measured once by a script (2026-11-29) and kept
// here as plain numbers: nothing is read from the image at runtime. (The first
// pass took the hue alone and drew it at full saturation, so a pale patch got
// a vivid glint.) Diamond's hue is unused: its colour is fixed in the CSS.
type Spot = {
  x: number;
  y: number;
  cycle: number;
  start: number;
  hue: number;
  sat?: number;
  light?: number;
  satMax?: number;
};

export const TWINKLE_SPOTS: Record<TwinkleKind, readonly Spot[]> = {
  diamond: [
    { x: 9.3, y: 37.4, cycle: 0.35, start: 0.1, hue: 0 },
    { x: 96.4, y: 36.5, cycle: 0.8, start: 0.55, hue: 0 },
    { x: 79.1, y: 76.3, cycle: 0.15, start: 0.3, hue: 0 },
    { x: 20.5, y: 73.7, cycle: 0.6, start: 0.8, hue: 0 },
    { x: 26.6, y: 46.9, cycle: 0.95, start: 0.45, hue: 0 },
    { x: 75.2, y: 44.3, cycle: 0.05, start: 0.7, hue: 0 },
    { x: 10.4, y: 59.0, cycle: 0.5, start: 0.2, hue: 0 },
  ],
  prism: [
    // Right wing, outer middle feathers: mid teal.
    { x: 88.0, y: 49.0, cycle: 0.4, start: 0.05, hue: 173, sat: 42, light: 54, satMax: 100 },
    // Left wing, outer upper feathers: mid blue.
    { x: 14.0, y: 43.0, cycle: 0.85, start: 0.6, hue: 217, sat: 43, light: 54, satMax: 100 },
    // Left wing, lower feathers: olive yellow-green.
    { x: 19.5, y: 66.0, cycle: 0.2, start: 0.35, hue: 74, sat: 53, light: 44, satMax: 85 },
    // Right wing, lower feathers: pale yellow.
    { x: 81.1, y: 71.8, cycle: 0.65, start: 0.85, hue: 60, sat: 58, light: 71, satMax: 100 },
    // Right wing, inner middle feathers: soft blue.
    { x: 76.5, y: 49.9, cycle: 0.9, start: 0.25, hue: 212, sat: 49, light: 62, satMax: 100 },
    // Left wing, inner middle feathers: muted teal-green.
    { x: 22.0, y: 55.0, cycle: 0.1, start: 0.7, hue: 165, sat: 34, light: 50, satMax: 95 },
    // Right wing, outer upper feathers: pale periwinkle.
    { x: 86.5, y: 41.5, cycle: 0.55, start: 0.15, hue: 226, sat: 50, light: 71, satMax: 100 },
  ],
};

// How many glints a wing set gets: full art, else by its scale.
export function twinkleCount(size: "full" | "mini", scale: number): number {
  if (size === "full") return TWINKLE_COUNT.full;
  return scale < TWINKLE_SMALL_SCALE ? TWINKLE_COUNT.small : TWINKLE_COUNT.mini;
}

// The glint's size in px for this tier's wings this wide.
export function twinkleSizePx(kind: TwinkleKind, artWidth: number): number {
  const { share, minPx, maxPx } = TWINKLE_SIZE[kind];
  return Math.round(Math.min(maxPx, Math.max(minPx, artWidth * share)));
}

// A Prismatic glint's glow and ray colours from its spot's measured colour
// (the rule above), as CSS hsl() and the numbers behind them.
export function prismGlintColours(spot: Spot): { glow: string; ray: string; sat: number; glowLight: number; rayLight: number } {
  const sat = Math.round(Math.min((spot.sat ?? 0) * TWINKLE_PRISM_SAT_BOOST, spot.satMax ?? spot.sat ?? 0));
  const glowLight = Math.min((spot.light ?? 0) + TWINKLE_PRISM_GLOW_LIGHTEN, TWINKLE_PRISM_LIGHT_MAX);
  const rayLight = Math.min((spot.light ?? 0) + TWINKLE_PRISM_RAY_LIGHTEN, TWINKLE_PRISM_LIGHT_MAX);
  return {
    glow: `hsl(${spot.hue} ${sat}% ${glowLight}%)`,
    ray: `hsl(${spot.hue} ${sat}% ${rayLight}%)`,
    sat,
    glowLight,
    rayLight,
  };
}

// The glints to draw: position, cycle length and start (negative, so each is
// already part-way through on the first frame), and, for Prismatic, the glow
// and ray colours (Diamond's come from the CSS).
export type Twinkle = { x: number; y: number; durS: number; delayS: number; glow?: string; ray?: string };

export function twinkles(kind: TwinkleKind, count: number): Twinkle[] {
  return TWINKLE_SPOTS[kind].slice(0, count).map((s) => {
    const durS = +(TWINKLE_CYCLE_MIN_S + s.cycle * (TWINKLE_CYCLE_MAX_S - TWINKLE_CYCLE_MIN_S)).toFixed(2);
    const timing = { x: s.x, y: s.y, durS, delayS: -+(s.start * durS).toFixed(2) };
    if (kind !== "prism") return timing;
    const { glow, ray } = prismGlintColours(s);
    return { ...timing, glow, ray };
  });
}
