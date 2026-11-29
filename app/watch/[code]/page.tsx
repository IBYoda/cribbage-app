"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import type { Session } from "@supabase/supabase-js";
import Link from "next/link";
import { useParams, useRouter } from "next/navigation";
import { supabase } from "@/lib/supabase";
import { CardRoomFrame } from "@/components/brand/CardRoomFrame";
import { TableView, type SpectateProps } from "@/components/table/TableView";
import { nicknameStepHref } from "@/lib/nickname";
import { fetchNeedsNickname } from "@/lib/profileNickname";
import { setLobbyNotice } from "@/lib/lobbyNotice";
import { GENERIC_ERROR_TEXT, notFoundText, tableHref, tableIdFromSearch } from "@/lib/oneTable";
import { type JoinPreview } from "@/lib/joinConfirm";
import { TableConfirm } from "@/components/brand/TableConfirm";
import {
  callSpectatorHeartbeat,
  callStopWatching,
  callTablePreview,
  callWatchTable,
  type WatchAnswer,
  type WatchTicket,
} from "@/lib/spectatorData";
import {
  followGame,
  heartbeatStep,
  rewatchStep,
  tableToStopWatching,
  TABLE_CLOSED_TEXT,
  WATCH_RETRY_MS,
  watchHref,
  watchRefusal,
  type RewatchOutcome,
} from "@/lib/spectators";

// THE WATCH PAGE (PRD item 40, parts B and C): a signed-in player watches a
// multiplayer table that allows spectators -- read-only.
//
// HARD RULES (scripts/test-phase3.ts scans this file and lib/spectatorData.ts):
//   * A spectator is NEVER a table_members row: nothing here writes a table,
//     and the only RPCs are watch_table, stop_watching, spectator_heartbeat
//     and get_spectator_reveals (lib/spectatorData.ts).
//   * The table is the players' own (components/table/TableView.tsx) in its
//     spectating mode: Seat 1 at the bottom, every hand face-down with its
//     count, every action off, hands and the crib only through
//     get_spectator_reveals. Sounds from Seat 1's side (cut cards, discards,
//     plays, the end of a game), and the deal sound with the deal animation
//     (square table): the deal, the discard tosses and the starter's slide
//     show as for a player, every card face-down (no faces passed).
//
// THE FLOW. watch_table(code): let in -> the table, with or without a live
// game (no game: the table's own waiting room, read-only). The OLD
// watch_table refuses "no game yet" instead -> a waiting screen that asks
// again every WATCH_RETRY_MS (kept until spectators-join-or-watch.sql is
// live). Seated here -> the player's own seat. Anything else -> its message
// and Back to home.
//
// STAYING (part C). Once watching, the spectator stays on the table through
// the game's end (the players' game-over screen, every action off) and a
// return to the waiting room (read-only), and follows the table's next game
// (followGame: watch_table again, quietly, for the new game). Only the host
// removing them sends them home ("The host removed you from this table.").
// The table closing shows a calm "This table has closed" screen with Back
// home, and the heartbeat stops (the table view is gone). The heartbeat
// (heartbeatStep) rides the table's safety poll and runs when the tab shows
// or the device comes back online. Closing the tab needs nothing: the place
// lapses after 90 s.

type WatchState =
  | { kind: "loading" }
  | { kind: "waiting" }
  | { kind: "watching"; ticket: WatchTicket }
  | { kind: "refused"; text: string; login: boolean; tableCode?: string; tableId?: string }
  | { kind: "confirm"; preview: JoinPreview }
  | { kind: "closed" };

export default function WatchPage() {
  const params = useParams<{ code: string }>();
  const code = params.code;
  const router = useRouter();
  const [session, setSession] = useState<Session | null>(null);
  const [authRead, setAuthRead] = useState(false);
  const [state, setState] = useState<WatchState>({ kind: "loading" });
  // The place being watched (watch_table's answer: the table and the game
  // followed now), and whether this page has already left the table view.
  const ticketRef = useRef<WatchTicket | null>(null);
  const exitedRef = useRef(false);
  // LEAVING WITHOUT A LINGERING PLACE (moderation M5a test finding): once
  // the person has asked to stop (Leave, or this page going away), nothing
  // here may watch again -- no heartbeat, no quiet rewatch, no new
  // watch_table. A heartbeat that reached the server after stop_watching's
  // delete answers "not_watching", and its rewatch used to INSERT the place
  // again after the person had gone home. And the stop waits for any
  // watch_table still in flight, so a late "in" is removed too.
  const stopRequestedRef = useRef(false);
  const watchInFlightRef = useRef<Promise<WatchAnswer> | null>(null);
  // Every watch_table call goes through here, so a stop can wait for it.
  const trackedWatch = useCallback((watchCode: string, tableId: string | null) => {
    const call = callWatchTable(watchCode, tableId);
    watchInFlightRef.current = call;
    void call
      .catch(() => null)
      .finally(() => {
        if (watchInFlightRef.current === call) watchInFlightRef.current = null;
      });
    return call;
  }, []);
  // Stop watching for good: wait for a watch_table in flight, then
  // stop_watching for the table it (or the ticket) holds. Best effort: if it
  // fails, the place lapses after 90 s as before.
  const stopWatchingAfterPending = useCallback(async () => {
    const pending = watchInFlightRef.current;
    const late = pending ? await pending.catch(() => null) : null;
    const tableId = tableToStopWatching(ticketRef.current?.tableId ?? null, late);
    if (tableId) await callStopWatching(tableId).catch(() => {});
  }, []);
  // THE TABLE, by id (step 3 slice B): the link's ?t= (every in-app Watch),
  // or the one the watch confirm previewed. Every watch_table call -- the
  // first, the waiting retries, the quiet rewatches -- passes it, so a code
  // that now belongs to another table never makes this a spectator there.
  const heldIdRef = useRef<string | null>(null);
  // "Watch" on the confirm screen: run the watch again, now by id.
  const [watchGo, setWatchGo] = useState(0);

  // Signed in, and the nickname step first if this player has none (the
  // host will see spectators by name).
  useEffect(() => {
    let cancelled = false;
    supabase.auth.getSession().then(async ({ data }) => {
      if (cancelled) return;
      if (data.session && (await fetchNeedsNickname(data.session.user.id)) === true) {
        if (!cancelled) router.replace(nicknameStepHref(watchHref(code, tableIdFromSearch(window.location.search))));
        return;
      }
      if (cancelled) return;
      setSession(data.session);
      setAuthRead(true);
    });
    return () => {
      cancelled = true;
    };
  }, [code, router]);

  // WATCH_TABLE: once signed in, and again every WATCH_RETRY_MS while there
  // is no game yet.
  //   * With the table's id (?t=, or after the confirm): watch_table by id.
  //     No row means THAT table is gone: "This table has closed."
  //   * A bare /watch/<code> (typed, a shared or old link): the preview first
  //     -- "Watch table NNNN hosted by X?" (changes nothing, ends nothing; a
  //     wrong code counts toward the lockout) -- and only its Watch watches.
  useEffect(() => {
    if (!session) return;
    let cancelled = false;
    let timer: number | null = null;
    const attempt = async () => {
      const held = heldIdRef.current ?? tableIdFromSearch(window.location.search);
      if (!held) {
        const answer = await callTablePreview(code);
        if (cancelled) return;
        if (answer === null) {
          setState({ kind: "refused", text: GENERIC_ERROR_TEXT, login: false });
          return;
        }
        if ("refusal" in answer) {
          const r = answer.refusal;
          setState(
            r.kind === "already_at_table"
              ? { kind: "refused", text: r.text, login: false, tableCode: r.tableCode, tableId: r.tableId }
              : { kind: "refused", text: r.text, login: false }
          );
          return;
        }
        if (answer.outcome === "not_found") {
          setState({ kind: "refused", text: notFoundText(code), login: false });
          return;
        }
        if (answer.outcome === "already_seated") {
          // Seated there: the player's own seat, by id.
          router.replace(tableHref(code, answer.preview.tableId));
          return;
        }
        heldIdRef.current = answer.preview.tableId;
        setState({ kind: "confirm", preview: answer.preview });
        return;
      }
      heldIdRef.current = held;
      if (stopRequestedRef.current) return;
      const result = await trackedWatch(code, held);
      if (cancelled || stopRequestedRef.current) return;
      if ("ok" in result) {
        ticketRef.current = result.ok;
        setState({ kind: "watching", ticket: result.ok });
        return;
      }
      if ("closed" in result) {
        setState({ kind: "closed" });
        return;
      }
      const refusal = watchRefusal(result.refused);
      if (refusal.kind === "seated") {
        router.replace(tableHref(code, held));
        return;
      }
      if (refusal.kind === "waiting") {
        setState({ kind: "waiting" });
        timer = window.setTimeout(attempt, WATCH_RETRY_MS);
        return;
      }
      // Never raw server text: watchRefusal shows "other" as the generic
      // message; the details go to the console.
      if (refusal.kind === "other") console.error("[watch_table] unexpected refusal:", result.refused);
      setState({
        kind: "refused",
        text: refusal.text,
        login: refusal.kind === "login",
        tableCode: result.goTo?.code ?? refusal.tableCode,
        tableId: result.goTo?.tableId,
      });
    };
    attempt();
    return () => {
      cancelled = true;
      if (timer !== null) window.clearTimeout(timer);
    };
  }, [session, code, router, watchGo, trackedWatch]);

  // THIS PAGE GOING AWAY without Leave (the Back button, a link, a route
  // change -- including while watch_table is still in flight): the same
  // stop, so no place is left behind. Not after a removal or a closed
  // table (stop_watching never deletes a removed place; an ended table's
  // place is harmless). Closing the tab can't run this: that place still
  // lapses after 90 s. The setup resets the flag, so React's development
  // double mount doesn't leave it set.
  useEffect(() => {
    stopRequestedRef.current = false;
    return () => {
      if (stopRequestedRef.current) return;
      stopRequestedRef.current = true;
      void stopWatchingAfterPending();
    };
  }, [stopWatchingAfterPending]);

  // LEAVING THE TABLE VIEW, once: home (only for a removal), the closed
  // screen, or a refusal's screen.
  const leave = useCallback(
    (outcome: { kind: "home"; text: string | null } | { kind: "closed" } | { kind: "screen"; text: string; tableCode?: string }) => {
      if (exitedRef.current) return;
      exitedRef.current = true;
      if (outcome.kind === "home") {
        if (outcome.text) setLobbyNotice(outcome.text);
        router.replace("/");
      } else if (outcome.kind === "closed") {
        setState({ kind: "closed" });
      } else {
        setState({ kind: "refused", text: outcome.text, login: false, tableCode: outcome.tableCode });
      }
    },
    [router]
  );

  // A QUIET watch_table: after not_watching, or to follow a new game. In ->
  // STAY, the ticket moves on (a NULL game id too: the waiting room or
  // between games); refused -> rewatchOutcome ("no game yet" stays).
  const rewatch = useCallback(async () => {
    // Never after a stop: that is how a left place came back.
    if (stopRequestedRef.current || exitedRef.current) return;
    // By the ticket's id: if that table has gone, closed -- never the table
    // that holds the code now.
    const again = await trackedWatch(code, ticketRef.current?.tableId ?? heldIdRef.current);
    if (stopRequestedRef.current) return;
    if ("ok" in again) ticketRef.current = again.ok;
    const outcome: RewatchOutcome = rewatchStep(again);
    if (outcome.kind !== "continue") leave(outcome);
  }, [code, leave, trackedWatch]);

  // THE HEARTBEAT (heartbeatStep, lib/spectators.ts). One at a time; none
  // once the table view is gone. The table view AWAITS it before reading
  // (step 3 slice D: a private table is readable by a current spectator
  // only), so a call while one is in flight waits for that one.
  const beatingRef = useRef(false);
  const beatInFlightRef = useRef<Promise<void> | null>(null);
  const heartbeat = useCallback(async () => {
    const ticket = ticketRef.current;
    if (beatingRef.current) return beatInFlightRef.current ?? undefined;
    if (!ticket || beatingRef.current || exitedRef.current || stopRequestedRef.current) return;
    beatingRef.current = true;
    const beat = (async () => {
      try {
        const step = heartbeatStep(await callSpectatorHeartbeat(ticket.tableId));
        // Asked to stop meanwhile: its answer changes nothing (a
        // "not_watching" from after the stop must not rewatch).
        if (stopRequestedRef.current || step.kind === "continue") return;
        if (step.kind === "rewatch") await rewatch();
        else leave(step);
      } finally {
        beatingRef.current = false;
        beatInFlightRef.current = null;
      }
    })();
    beatInFlightRef.current = beat;
    return beat;
  }, [rewatch, leave]);

  // FOLLOWING THE GAME: the table view reports the live game on screen; a
  // new one (followGame) is watched quietly -- watch_table again, so the
  // place is fresh for it, and the ticket's game moves on. The reveals
  // already read the game on screen.
  const onLiveGame = useCallback(
    (gameId: string) => {
      const ticket = ticketRef.current;
      if (!ticket || exitedRef.current || stopRequestedRef.current || !followGame(ticket.gameId, gameId)) return;
      ticketRef.current = { ...ticket, gameId };
      void rewatch();
    },
    [rewatch]
  );

  // The table view's props, with the ticket's table (read by id).
  const watchingTableId = state.kind === "watching" ? state.ticket.tableId : "";
  const spectate: SpectateProps = useMemo(
    () => ({
      tableId: watchingTableId,
      heartbeat: () => heartbeat(),
      onLiveGame,
      onTableEnded: () => leave({ kind: "closed" }),
      onStop: () => {
        if (exitedRef.current || stopRequestedRef.current) return;
        // Stop FIRST (no heartbeat or rewatch from here on), then remove
        // the place once any watch_table in flight has answered, then home.
        stopRequestedRef.current = true;
        void stopWatchingAfterPending().then(() => leave({ kind: "home", text: null }));
      },
    }),
    [heartbeat, onLiveGame, leave, watchingTableId, stopWatchingAfterPending]
  );

  if (!authRead && state.kind === "loading") {
    return (
      <main className="table-loading flex flex-1 items-center justify-center">
        <p>Loading...</p>
      </main>
    );
  }

  if (!session || (state.kind === "refused" && state.login)) {
    return (
      <CardRoomFrame backHome={false}>
        <p>You need to be logged in to watch a table.</p>
        <Link href="/login" className="peg-btn peg-btn--brass">
          Log in
        </Link>
      </CardRoomFrame>
    );
  }

  if (state.kind === "waiting") {
    return (
      <CardRoomFrame backHome={false}>
        <p role="status">Waiting for the next game...</p>
        <p className="text-sm">Table {code}. You&apos;ll be watching as soon as it starts.</p>
        <Link href="/" className="peg-btn peg-btn--ghost">
          Back to home
        </Link>
      </CardRoomFrame>
    );
  }

  // THE TABLE CLOSED: calm, no redirect, no more heartbeats.
  if (state.kind === "closed") {
    return (
      <CardRoomFrame backHome={false}>
        <p role="status">{TABLE_CLOSED_TEXT}</p>
        <p className="text-sm">Table {code} is no longer open. Thanks for watching.</p>
        <Link href="/" className="peg-btn peg-btn--brass">
          Back home
        </Link>
      </CardRoomFrame>
    );
  }

  // THE WATCH CONFIRM (step 3 slice B): a bare /watch/<code>. Watch watches
  // exactly the previewed table, by id (and the URL then carries it).
  if (state.kind === "confirm") {
    const previewed = state.preview;
    return (
      <CardRoomFrame backHome={false}>
        <TableConfirm
          preview={previewed}
          mode="watch"
          onWatch={() => {
            heldIdRef.current = previewed.tableId;
            router.replace(watchHref(code, previewed.tableId), { scroll: false });
            setState({ kind: "loading" });
            setWatchGo((g) => g + 1);
          }}
        />
      </CardRoomFrame>
    );
  }

  if (state.kind === "refused") {
    return (
      <CardRoomFrame backHome={false}>
        <p>{state.text}</p>
        {/* Already at another table: straight to it (Walt's decision). */}
        {state.tableCode && (
          <Link href={tableHref(state.tableCode, state.tableId)} className="peg-btn peg-btn--brass">
            Go to table {state.tableCode}
          </Link>
        )}
        <Link href="/" className={state.tableCode ? "peg-btn peg-btn--ghost" : "peg-btn peg-btn--brass"}>
          Back to home
        </Link>
      </CardRoomFrame>
    );
  }

  if (state.kind === "watching") return <TableView spectate={spectate} />;

  return (
    <main className="table-loading flex flex-1 items-center justify-center">
      <p>Loading...</p>
    </main>
  );
}
