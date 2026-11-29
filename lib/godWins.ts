import { supabase } from "@/lib/supabase";
import {
  displayTier,
  idBatches,
  parseWingsChoice,
  shownTier,
  tierForCount,
  type GodWinsTier,
  type WingsChoice,
  type WingsTier,
} from "@/lib/wings";

// HOW MANY TIMES EACH PLAYER HAS BEATEN GOD, from get_god_wins()
// (docs/sql/god-wins.sql), for their wings -- and WHICH WINGS EACH ONE CHOSE
// to show (profiles.wings_choice, docs/sql/wings-choice-part1.sql), read for
// the same ids beside it: one small select of the profiles, same batches.
// Read with the member and profile reads, so wings arrive with the avatar.
// Cached for the session; no realtime: a God table has one human, so nobody
// can earn a tier in front of another player, and they see it at their next
// table. A player's own new choice is put in the cache when it saves
// (setMyWingsChoice), so their own plates and Home show it at once.
//
// Never throws, and never breaks a screen. Until the SQL has been run (or if a
// read fails) the answer just has no entry, which means no wings; a choice
// that can't be read is Automatic. A failed read holds off for a while: the
// browser logs every failed request, and the safety poll would otherwise
// repeat it.

// tier: what the count earned. choice: the stored choice (null when Automatic
// or unread; choiceKnown says which). shown: what the wings show, through
// shownTier (the clamp, "none", the creator's ears).
export type GodWins = {
  count: number;
  tier: GodWinsTier | null;
  choice: WingsChoice | null;
  choiceKnown: boolean;
  shown: WingsTier | null;
};

const RETRY_AFTER_MS = 5 * 60 * 1000;

const cache = new Map<string, number>();
let heldUntil = 0;
const choices = new Map<string, WingsChoice | null>();
let choicesHeldUntil = 0;

// Only real user ids are sent (dev previews use made-up ones, which would
// fail the read and hold everyone's choices off).
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// fresh: past the cache, for the signed-in player's own win.
export async function getGodWins(
  ids: readonly string[],
  options: { fresh?: boolean } = {}
): Promise<Map<string, GodWins>> {
  const wanted = [...new Set(ids)];
  const missing = options.fresh ? wanted : wanted.filter((id) => !cache.has(id));
  await Promise.all([
    missing.length > 0 && (options.fresh || Date.now() >= heldUntil) ? Promise.all(idBatches(missing).map(readBatch)) : null,
    readChoices(wanted, options.fresh === true),
  ]);
  const found = new Map<string, GodWins>();
  for (const id of wanted) {
    const count = cache.get(id);
    if (count === undefined) continue;
    const tier = tierForCount(count);
    const choice = choices.get(id) ?? null;
    found.set(id, { count, tier, choice, choiceKnown: choices.has(id), shown: shownTier(id, tier, choice) });
  }
  return found;
}

// A player's wings from a getGodWins answer: its shown tier, or with no
// entry (the count couldn't be read) only the creator's ears.
export function wingsShownFor(userId: string, found: GodWins | undefined): WingsTier | null {
  return found ? found.shown : displayTier(userId, null);
}

// THE CHOICES ALONE, for screens that already have the count (the
// leaderboard's beat_god): only the ids whose choice could be read.
export async function getWingsChoices(ids: readonly string[]): Promise<Map<string, WingsChoice | null>> {
  const wanted = [...new Set(ids)];
  await readChoices(wanted, false);
  const found = new Map<string, WingsChoice | null>();
  for (const id of wanted) if (choices.has(id)) found.set(id, choices.get(id) ?? null);
  return found;
}

// After the signed-in player's own save.
export function setMyWingsChoice(userId: string, choice: WingsChoice | null) {
  choices.set(userId, choice);
}

async function readBatch(ids: string[]) {
  try {
    const { data, error } = await supabase.rpc("get_god_wins", { p_user_ids: ids });
    if (error) {
      heldUntil = Date.now() + RETRY_AFTER_MS;
      return;
    }
    // A player with no wins has no row.
    for (const id of ids) cache.set(id, 0);
    for (const row of (data ?? []) as { user_id: string; god_wins: number }[]) cache.set(row.user_id, row.god_wins);
  } catch {
    heldUntil = Date.now() + RETRY_AFTER_MS;
  }
}

async function readChoices(wanted: string[], fresh: boolean) {
  const missing = wanted.filter((id) => UUID.test(id) && (fresh || !choices.has(id)));
  if (missing.length === 0 || (!fresh && Date.now() < choicesHeldUntil)) return;
  await Promise.all(idBatches(missing).map(readChoiceBatch));
}

async function readChoiceBatch(ids: string[]) {
  try {
    const { data, error } = await supabase.from("profiles").select("id, wings_choice").in("id", ids);
    if (error) {
      choicesHeldUntil = Date.now() + RETRY_AFTER_MS;
      return;
    }
    // No profile row: Automatic.
    for (const id of ids) choices.set(id, null);
    for (const row of (data ?? []) as { id: string; wings_choice: unknown }[]) choices.set(row.id, parseWingsChoice(row.wings_choice));
  } catch {
    choicesHeldUntil = Date.now() + RETRY_AFTER_MS;
  }
}
