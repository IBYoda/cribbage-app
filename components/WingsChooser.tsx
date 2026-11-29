"use client";

import { chooserProgressText, selectedWingsChoice, wingsChoiceTiles, wingsUrl, type WingsChoice } from "@/lib/wings";

// THE PROFILE'S "WINGS EARNED" BOX (Walt's approved mockup, 2026-11-28): the
// Multiplayer box's look and heading, a small "Wings to show" label, then the
// tiles, 3 per row at phone width -- Automatic, No wings, then one per EARNED
// tier (its mini wings and its name; tiers not earned are not shown) -- the
// selected one with a gold outline, and the progress line under them. The
// page shows the box only once White is earned (showWingsChooser); the creator
// always gets it, with all ten tiers and no progress line. A tap only
// picks: the page previews it on the avatar and Save Profile saves it.
export function WingsChooser({
  count,
  creator,
  choice,
  onPick,
}: {
  count: number;
  creator: boolean;
  // The choice on screen: the pending pick, else the saved one.
  choice: WingsChoice | null;
  onPick: (choice: WingsChoice | null) => void;
}) {
  const selected = selectedWingsChoice(count, choice, creator);
  const progressText = chooserProgressText(count, creator);
  return (
    <section className="felt-panel flex w-full flex-col gap-3" aria-labelledby="wings-earned">
      <h2 id="wings-earned" className="font-display text-2xl font-bold italic">
        Wings Earned
      </h2>
      <p id="wings-to-show" className="text-sm">
        Wings to show
      </p>
      <div role="group" aria-labelledby="wings-to-show" className="grid grid-cols-3 gap-2">
        {wingsChoiceTiles(count, creator).map((tile) => {
          const on = tile.choice === selected;
          return (
            <button
              key={tile.choice ?? "automatic"}
              type="button"
              aria-pressed={on}
              data-wings-choice={tile.choice ?? "automatic"}
              onClick={() => onPick(tile.choice)}
              className={`wings-tile ${on ? "wings-tile--on" : ""}`}
            >
              {tile.tier && (
                // eslint-disable-next-line @next/next/no-img-element
                <img src={wingsUrl(tile.tier, "mini")} alt="" className="wings-tile__art" />
              )}
              <span className="text-sm font-bold leading-tight">{tile.label}</span>
              {tile.sub && <span className="text-[11px] leading-tight text-[var(--brass-light)]">{tile.sub}</span>}
            </button>
          );
        })}
      </div>
      {progressText && <p className="text-center text-sm">{progressText}</p>}
    </section>
  );
}
