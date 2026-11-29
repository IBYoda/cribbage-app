"use client";

import { useEffect, useId, useState, useSyncExternalStore, type CSSProperties, type ReactNode } from "react";
import { useAmbientMotion } from "@/components/table/useAmbientMotion";
import { TWINKLE_PEAK, twinkleCount, twinkleSizePx, twinkles, type TwinkleKind } from "@/lib/twinkle";
import {
  FLAMES_URL,
  WINGS_BADGE,
  WINGS_HALO,
  badgeSize,
  emberUrl,
  flamesForPointer,
  readWingsOn,
  wingsEffect,
  wingsBox,
  wingsOverhang,
  wingsUrl,
  writeWingsOn,
  type WingsEffect,
  type WingsPlacement,
  type WingsTier,
} from "@/lib/wings";

// A PLAYER'S WINGS, round whatever avatar is its child: an Avatar, or the
// Profile's own image. Drawn behind it, hidden from screen readers, and never in
// the way of a tap. No tier or mode "none": the child alone, exactly as before.
// The art's place is worked out from the avatar's size (wingsBox, lib/wings.ts),
// so it never moves anything; the only room taken is mini's margin.
//
// size: the avatar's diameter in px. The Beer Board can't use this (no HTML in
// its SVG): MugWings, components/table/BeerBoard.tsx, draws the same art there.
//
// flush: no margin of its own (a Teams pair: ScoreStrip puts it on the pair's
// outside edges). lift: an avatar with no wings beside one with them, raised
// over their art so a partner's wing never hides it. No layout either way.
export function WingsFrame({
  tier,
  placement,
  size,
  flush = false,
  lift = false,
  children,
}: {
  tier: WingsTier | null | undefined;
  placement: WingsPlacement;
  size: number;
  flush?: boolean;
  lift?: boolean;
  children: ReactNode;
}) {
  const { mode, scale } = placement;
  if (!tier || mode === "none") return lift ? <span className="wings-lift">{children}</span> : <>{children}</>;
  const margin = mode === "mini" && !flush ? wingsOverhang(size, scale) : 0;
  return (
    <span
      className={`wings-frame wings-frame--${mode}`}
      style={{ "--wings-d": `${size}px`, ...(margin ? { marginInline: margin } : {}) } as CSSProperties}
    >
      {mode !== "badge" && (
        <span className="wings-art" aria-hidden="true" style={artBox(size, scale)}>
          {mode === "mini" ? (
            <MiniArt tier={tier} scale={scale} width={size * scale} />
          ) : (
            <FullArt tier={tier} scale={scale} width={size * scale} />
          )}
        </span>
      )}
      <span className="wings-avatar">{children}</span>
      {mode === "badge" && (
        <span
          className="wings-badge"
          aria-hidden="true"
          style={{ width: badgeSize(size), height: badgeSize(size), background: WINGS_BADGE[tier] }}
        />
      )}
    </span>
  );
}

function artBox(size: number, scale: number): CSSProperties {
  const { width, height, left, top } = wingsBox(size, scale);
  return { width, height, left, top };
}

// At a table burning wings (black only) just breathe: the ember layer's slow
// pulse; diamond and prismatic twinkle (WingsTwinkle). The creator's ears are
// the plain picture. scale and width: the wings' size, for the twinkle.
function MiniArt({ tier, scale, width }: { tier: WingsTier; scale: number; width: number }) {
  const motion = useAmbientMotion();
  const effect = wingsEffect(tier);
  return (
    <>
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={wingsUrl(tier, "mini")} alt="" className="wings-img" />
      {effect === "flames" && (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={emberUrl("mini")} alt="" className={`wings-img wings-ember ${motion ? "wings-ember--on" : ""}`} />
      )}
      {motion && twinkleKind(effect) && (
        <WingsTwinkle size="mini" scale={scale} width={width} kind={twinkleKind(effect)!} />
      )}
    </>
  );
}

// Full size: burning wings get the flames; the others their art over a soft
// glow -- except the creator's ears, which have no glow (WINGS_HALO null) --
// and diamond and prismatic their twinkle on top.
function FullArt({ tier, scale, width }: { tier: WingsTier; scale: number; width: number }) {
  const motion = useAmbientMotion();
  const effect = wingsEffect(tier);
  if (effect === "flames") return <FlamingWingsFx tier={tier} />;
  const halo = WINGS_HALO[tier];
  return (
    <>
      {halo && <span className="wings-halo" style={{ "--wings-halo": halo } as CSSProperties} />}
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src={wingsUrl(tier, "full")} alt="" className="wings-img" />
      {motion && twinkleKind(effect) && (
        <WingsTwinkle size="full" scale={scale} width={width} kind={twinkleKind(effect)!} />
      )}
    </>
  );
}

const twinkleKind = (effect: WingsEffect | null): TwinkleKind | null =>
  effect === "twinkle-diamond" ? "diamond" : effect === "twinkle-prism" ? "prism" : null;

// THE TWINKLE (diamond and prismatic; the numbers are in lib/twinkle.ts):
// four-point glints, each centred on solid feather (spots picked from the art
// itself), popping in, peaking and fading on its own cycle. Not masked: a white
// glint clipped to diamond's near-white feathers can't be seen (the CSS says
// more). CSS only (app/globals.css, .wings-twinkle): transform and opacity, no
// timers. Drawn only while motion is on, so with it off the wings are exactly
// the plain art.
function WingsTwinkle({
  size,
  scale,
  width,
  kind,
}: {
  size: "full" | "mini";
  scale: number;
  width: number;
  kind: TwinkleKind;
}) {
  return (
    <span
      className={`wings-twinkle wings-twinkle--${kind}`}
      data-wings-effect={`twinkle-${kind}`}
      style={
        {
          "--twinkle-size": `${twinkleSizePx(kind, width)}px`,
          opacity: TWINKLE_PEAK,
        } as CSSProperties
      }
    >
      {twinkles(kind, twinkleCount(size, scale)).map((t, i) => (
        <span
          key={i}
          className="wings-glint"
          style={
            {
              left: `${t.x}%`,
              top: `${t.y}%`,
              animationDuration: `${t.durS}s`,
              animationDelay: `${t.delayS}s`,
              ...(t.glow ? { "--twinkle-glow": t.glow, "--twinkle-ray": t.ray } : {}),
            } as CSSProperties
          }
        />
      ))}
    </span>
  );
}

// BURNING WINGS AT FULL SIZE (the black tier only): Profile and the milestone only, because it is
// about 160 moving shapes (about 100 on a touch screen). Fetched rather than bundled, so a table never carries
// the flames it doesn't draw. Until they arrive, or if they don't, it is the
// wings and their glow. Motion off: the same picture, still.
type Flame = { class: string; d: string; grad: "fl" | "fl2"; dur: number; delay: number };
type Ember = { cx: number; cy: number; r: number; dur: number; delay: number };
type Stop = [offset: number, color: string, opacity: number];
type FlameData = {
  viewBox: string;
  back: Flame[];
  front: Flame[];
  embers: Ember[];
  gradients: Record<"fl" | "fl2", Stop[]>;
  blur: number;
};

let flamesRead: Promise<FlameData | null> | null = null;

function readFlames() {
  flamesRead ??= fetch(FLAMES_URL)
    .then((response) => (response.ok ? (response.json() as Promise<FlameData>) : null))
    .catch(() => null);
  return flamesRead;
}

// A touch screen, read live: fewer flames there (flamesForPointer, lib/wings.ts).
const COARSE_POINTER = "(pointer: coarse)";

function subscribeCoarsePointer(onChange: () => void) {
  const query = window.matchMedia(COARSE_POINTER);
  query.addEventListener("change", onChange);
  return () => query.removeEventListener("change", onChange);
}

function useCoarsePointer(): boolean {
  return useSyncExternalStore(
    subscribeCoarsePointer,
    () => window.matchMedia(COARSE_POINTER).matches,
    () => false
  );
}

function FlamingWingsFx({ tier }: { tier: WingsTier }) {
  const uid = useId();
  const motion = useAmbientMotion();
  const coarse = useCoarsePointer();
  const [flames, setFlames] = useState<FlameData | null>(null);
  useEffect(() => {
    let cancelled = false;
    readFlames().then((data) => {
      if (!cancelled) setFlames(data);
    });
    return () => {
      cancelled = true;
    };
  }, []);

  const shown = flames ? flamesForPointer(flames, coarse) : null;
  const fill = (grad: "fl" | "fl2") => `url(#${uid}-${grad})`;
  const flame = (f: Flame, i: number) => (
    <path
      key={i}
      className={f.class === "flame fi" ? "wings-flame wings-flame--inner" : "wings-flame"}
      d={f.d}
      fill={fill(f.grad)}
      style={{ animationDuration: `${f.dur}s`, animationDelay: `${f.delay}s` }}
    />
  );
  return (
    <>
      <span className="wings-halo" style={{ "--wings-halo": WINGS_HALO[tier] ?? undefined } as CSSProperties} />
      <svg
        viewBox="0 0 1075 695"
        className={`wings-fx ${motion ? "wings-fx--on" : ""}`}
        aria-hidden="true"
        focusable="false"
      >
        {flames && (
          <defs>
            <filter id={`${uid}-blur`} x="-10%" y="-10%" width="120%" height="120%">
              <feGaussianBlur stdDeviation={flames.blur} />
            </filter>
            {(["fl", "fl2"] as const).map((grad) => (
              <linearGradient key={grad} id={`${uid}-${grad}`} x1="0" y1="1" x2="0" y2="0">
                {flames.gradients[grad].map(([offset, color, opacity]) => (
                  <stop key={offset} offset={offset} stopColor={color} stopOpacity={opacity} />
                ))}
              </linearGradient>
            ))}
          </defs>
        )}
        {flames && (
          <g opacity={0.8} filter={`url(#${uid}-blur)`}>
            {flames.back.map(flame)}
          </g>
        )}
        <image href={wingsUrl(tier, "full")} width={1075} height={695} />
        <image href={emberUrl("full")} width={1075} height={695} className="wings-glow" />
        {shown && (
          <g>
            {shown.front.map(flame)}
            {shown.embers.map((e, i) => (
              <circle
                key={i}
                className="wings-spark"
                cx={e.cx}
                cy={e.cy}
                r={e.r}
                fill="#ffb347"
                style={{ animationDuration: `${e.dur}s`, animationDelay: `${e.delay}s` }}
              />
            ))}
          </g>
        )}
      </svg>
    </>
  );
}

// Loads a tier's full art ahead of a moment that lasts only seconds. Resolves
// when it's ready, or anyway after a moment.
export function preloadFullWings(tier: WingsTier): Promise<unknown> {
  const load = (url: string) => {
    const image = new Image();
    image.src = url;
    return image.decode().catch(() => {});
  };
  const ready = Promise.all(
    wingsEffect(tier) === "flames"
      ? [load(wingsUrl(tier, "full")), load(emberUrl("full")), readFlames()]
      : [load(wingsUrl(tier, "full"))]
  );
  return Promise.race([ready, new Promise((resolve) => setTimeout(resolve, 1500))]);
}

// THE SETTING, read live (as Card animations and Sound).
const WINGS_SETTING_EVENT = "nobs:wings-change";

function subscribeWingsSetting(onChange: () => void) {
  window.addEventListener("storage", onChange);
  window.addEventListener(WINGS_SETTING_EVENT, onChange);
  return () => {
    window.removeEventListener("storage", onChange);
    window.removeEventListener(WINGS_SETTING_EVENT, onChange);
  };
}

export function useWingsOn(): boolean {
  return useSyncExternalStore(subscribeWingsSetting, readWingsOn, () => true);
}

export function setWingsOn(on: boolean) {
  writeWingsOn(on);
  window.dispatchEvent(new Event(WINGS_SETTING_EVENT));
}
