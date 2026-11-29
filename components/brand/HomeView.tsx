"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import type { Session } from "@supabase/supabase-js";
import { supabase } from "@/lib/supabase";
import { clearLobbyNotice, peekLobbyNotice } from "@/lib/lobbyNotice";
import {
  loadJoinableTables,
  loadMyTables,
  loadWatchableTables,
  type JoinableTable,
  type MyTable,
  type WatchableTable,
} from "@/lib/openTables";
import { HomeMenu, type OpenTablesState } from "@/components/brand/HomeMenu";
import { LandingView } from "@/components/brand/LandingView";
import { NicknameStep } from "@/components/brand/NicknameStep";
import { needsNickname } from "@/lib/nickname";
import { preloadFullWings, useWingsOn } from "@/components/Wings";
import { Splash, useSplash } from "@/components/table/Splash";
import { getGodWins, wingsShownFor, type GodWins } from "@/lib/godWins";
import { claimHomeWingsMoment, type WingsTier } from "@/lib/wings";

// How often Open Tables re-reads while the tab is visible (was 15 s; 45 s
// to cut request volume -- the Refresh button reads at once).
const REFRESH_MS = 45_000;

// THE SIGNED-IN HOME: reads what the main menu shows, then renders HomeMenu.
// Read-only, through the existing RLS, and each part can fail on its own:
//   * the profile (nickname, avatar) -- falls back to the email's name; no
//     profile row or a blank nickname shows the Pick-a-nickname step
//     (NicknameStep) instead of the menu, straight to the menu once saved;
//   * admin_users, the player's own row only -- the Admin link shows only if
//     that read succeeds and finds the row;
//   * "Open Tables" (lib/openTables.ts): the open tables the player is
//     seated at, and the public tables they could join -- two independent
//     reads, refreshed every 45 seconds while the tab is visible.
// Nothing here touches the Appearance settings or the game tables' data.
export function HomeView({ session, onLogout }: { session: Session; onLogout: () => void }) {
  const userId = session.user.id;
  const emailName = session.user.email?.split("@")[0] ?? "player";

  const [nickname, setNickname] = useState<string | null>(null);
  const [avatarUrl, setAvatarUrl] = useState<string | null>(null);
  const [isAdmin, setIsAdmin] = useState(false);
  // The nickname gate: "pending" until the profile read answers, "needs"
  // for no profile row or a blank nickname (the Pick-a-nickname step shows
  // instead of the menu), "ok" otherwise -- a failed read included, so a
  // player is never stuck behind a read that didn't work.
  const [gate, setGate] = useState<"pending" | "needs" | "ok">("pending");

  useEffect(() => {
    let cancelled = false;

    supabase
      .from("profiles")
      .select("nickname, avatar_url")
      .eq("id", userId)
      .maybeSingle()
      .then(
        ({ data, error }) => {
          if (cancelled) return;
          if (error) {
            setGate("ok");
            return;
          }
          setGate(needsNickname(data) ? "needs" : "ok");
          if (!data) return;
          setNickname(data.nickname?.trim() || null);
          setAvatarUrl(data.avatar_url ?? null);
        },
        () => {
          if (!cancelled) setGate("ok");
        }
      );

    supabase
      .from("admin_users")
      .select("user_id")
      .eq("user_id", userId)
      .maybeSingle()
      .then(({ data, error }) => {
        if (!cancelled) setIsAdmin(!error && !!data);
      });

    return () => {
      cancelled = true;
    };
  }, [userId]);

  const openTables = useOpenTables(userId);

  // My wings for the greeting, and my God-win count. A player's first read
  // anywhere is what sets the milestone's starting point (initSeenTier).
  const wingsOn = useWingsOn();
  // My God wins and wings choice (lib/godWins.ts); the greeting shows what
  // my choice gives (wingsShownFor).
  const [myWins, setMyWins] = useState<GodWins | undefined>(undefined);
  const [myCount, setMyCount] = useState<number | null>(null);
  useEffect(() => {
    let cancelled = false;
    getGodWins([userId]).then((found) => {
      const mine = found.get(userId);
      if (cancelled || !mine) return;
      setMyWins(mine);
      setMyCount(mine.count);
    });
    return () => {
      cancelled = true;
    };
  }, [userId]);

  // HOME'S WINGS CATCH-UP (claimHomeWingsMoment, lib/wings.ts): a count of
  // exactly one of the ten-tier ladder's new milestones whose splash this
  // device hasn't shown, at a table or here, shows it once, over the menu
  // (never over the nickname step). Claimed, the seen tier written, before it
  // shows. Like the table's milestone, not held back by "Show wings": it is
  // the player's own. Every other count is only noted, silently. Not cancelled
  // with the effect: the claim is already made, and the key stops a repeat.
  const { splash, showWings, dismiss: dismissSplash } = useSplash({ noZero: true });
  const homeMomentRef = useRef(false);
  const menuShown = gate === "ok";
  useEffect(() => {
    if (!menuShown || myCount === null || homeMomentRef.current) return;
    homeMomentRef.current = true;
    const tier = claimHomeWingsMoment(userId, myCount);
    if (!tier) return;
    const moment = { tier, count: myCount, name: nickname ?? emailName, url: avatarUrl };
    preloadFullWings(tier).then(() => showWings(`wings:home:${userId}:${myCount}`, moment));
  }, [menuShown, myCount, userId, nickname, emailName, avatarUrl, showWings]);

  // Until the profile read answers: the card room as it was while the
  // session was read (LandingView, buttons held back), so a player without
  // a nickname never sees the menu flash past on the way to the step.
  if (gate === "pending") return <LandingView signedOut={false} />;

  if (gate === "needs") {
    return (
      <NicknameStep
        userId={userId}
        onSaved={(saved) => {
          setNickname(saved);
          setGate("ok");
        }}
        onLogout={onLogout}
      />
    );
  }

  return (
    <>
      <LobbyNotice />
      <HomeMenu
        name={nickname ?? emailName}
        avatarUrl={avatarUrl}
        wings={wingsOn ? wingsShownFor(userId, myWins) : null}
        isAdmin={isAdmin}
        openTables={openTables}
        onLogout={onLogout}
      />
      <Splash splash={splash} onDone={dismissSplash} />
    </>
  );
}

// The Open Tables list's data. Every REFRESH_MS while the tab is visible,
// paused while it's hidden, at once when it comes back; one refresh at a
// time; each read keeps its last good rows if it fails, so nothing already
// on screen is wiped or flickers.
function useOpenTables(userId: string): OpenTablesState {
  const [mine, setMine] = useState<MyTable[] | null>(null);
  const [joinable, setJoinable] = useState<JoinableTable[] | null>(null);
  const [watchable, setWatchable] = useState<WatchableTable[] | null>(null);
  const [hostWings, setHostWings] = useState<Record<string, WingsTier | null>>({});
  const wingsOn = useWingsOn();
  const [failed, setFailed] = useState(false);
  const [refreshing, setRefreshing] = useState(false);
  const [readAt, setReadAt] = useState(0);
  const inFlight = useRef(false);
  const mounted = useRef(true);

  // Starts a refresh; state changes only when its answers arrive (in the
  // promise callback), so this can run straight from the effect below. A
  // thrown error counts as a failed read, so inFlight can't get stuck.
  const refresh = useCallback(() => {
    if (inFlight.current) return;
    inFlight.current = true;
    Promise.all([
      loadMyTables(userId).catch(() => null),
      // With their wings, so each row arrives whole: the hosts of the
      // joinable and the watchable rows (PRD item 40), in one read.
      Promise.all([loadJoinableTables(userId).catch(() => null), loadWatchableTables(userId).catch(() => null)]).then(
        async ([rows, watchRows]) => ({
          rows,
          watchRows,
          wins: await getGodWins([...(rows ?? []), ...(watchRows ?? [])].flatMap((t) => t.hostId ?? [])),
        })
      ),
    ]).then(([nextMine, { rows: nextJoinable, watchRows: nextWatchable, wins }]) => {
      inFlight.current = false;
      if (!mounted.current) return;
      setRefreshing(false);
      if (nextMine) setMine(nextMine);
      if (nextJoinable || nextWatchable) {
        // Every host, so the creator's show even when the count can't be read.
        setHostWings(
          Object.fromEntries(
            [...(nextJoinable ?? []), ...(nextWatchable ?? [])].flatMap((t) =>
              t.hostId ? [[t.hostId, wingsShownFor(t.hostId, wins.get(t.hostId))]] : []
            )
          )
        );
      }
      if (nextJoinable) {
        setJoinable(nextJoinable);
        setReadAt(Date.now());
      }
      if (nextWatchable) setWatchable(nextWatchable);
      setFailed(nextMine === null || nextJoinable === null || nextWatchable === null);
    });
  }, [userId]);

  // The Refresh button: "Refreshing..." until the answer. Ignored while a
  // refresh (timed or not) is already running.
  const onRefresh = useCallback(() => {
    if (inFlight.current) return;
    setRefreshing(true);
    refresh();
  }, [refresh]);

  useEffect(() => {
    mounted.current = true;
    let timer: number | null = null;
    const start = () => {
      if (timer === null) timer = window.setInterval(refresh, REFRESH_MS);
    };
    const stop = () => {
      if (timer !== null) window.clearInterval(timer);
      timer = null;
    };
    const onVisibility = () => {
      if (document.visibilityState === "visible") {
        refresh();
        start();
      } else {
        stop();
      }
    };

    refresh();
    if (document.visibilityState === "visible") start();
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      mounted.current = false;
      stop();
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [refresh]);

  return { mine, joinable, watchable, failed, refreshing, readAt, onRefresh, hostWings: wingsOn ? hostWings : {} };
}

// A ONE-TIME MESSAGE from the page that sent the player home (lib/
// lobbyNotice.ts) -- e.g. the watch page: "The host removed you from this
// table." Read once when the menu first shows, cleared at once, gone after a
// few seconds or on a tap. Over the menu, so nothing below moves.
function LobbyNotice() {
  const [text, setText] = useState<string | null>(() => peekLobbyNotice());
  useEffect(() => {
    clearLobbyNotice();
    const t = window.setTimeout(() => setText(null), 8000);
    return () => window.clearTimeout(t);
  }, []);
  if (!text) return null;
  return (
    <div role="status" className="lobby-notice">
      <span>{text}</span>
      <button type="button" onClick={() => setText(null)} className="tap-40 px-1 text-sm underline" aria-label="Dismiss">
        OK
      </button>
    </div>
  );
}
