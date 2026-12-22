"use client";

import { Button } from "@/components/ui/button";
import { usePendingAction } from "@/hooks/use-pending-action";
import type { KbSyncRow, LegacyKbSyncRow } from "@/server/session-sync";

// #4224 — single merged badge+button. Two primary states (synced / desync)
// plus an implicit in-flight overlay. Empty-state renders the synced variant
// with "Workspace ready" copy (Kieran #10 + Simplicity #1 — avoids a third
// dedicated state).
//
// Inline discriminator handles the heterogeneous JSONB array:
//   - legacy `{ date, count }` rows (recordKbSyncHistory)        → treated as synced
//   - new rich `{ at, trigger, ok, … }` rows (appendKbSyncRow)   → ok flag drives state
//
// The row types live in `@/server/session-sync` so the writer (the only
// other consumer today) and this reader cannot drift. Per DHH #2 +
// Simplicity #1, we do NOT extract a normalizer module — the
// discriminator stays inline; the types are pure import.

export type KbSyncHistoryRow = LegacyKbSyncRow | KbSyncRow;

type SyncErrorPayload = {
  error?: string;
  code?: string;
  status: number;
};

export interface KbSyncStatusProps {
  /** Latest entry from the user's `kb_sync_history` JSONB array, or null
   * for never-synced operators. */
  lastSync: KbSyncHistoryRow | null;
  /** Called after a successful manual sync. The caller is expected to
   * refetch the latest row + KB tree. */
  onSynced?: () => void;
  /** Called when /api/kb/sync returns a non-2xx response. */
  onError?: (err: SyncErrorPayload) => void;
}

type Variant = "synced" | "desync";

function discriminate(row: KbSyncHistoryRow | null): {
  variant: Variant;
  label: string;
} {
  // Guard the `in` operator against non-object JSONB values. `kb_sync_history`
  // is loosely typed at the wire boundary (`/api/kb/tree` forwards the row
  // unverified), so a primitive (`null`, `string`, `number`) or a future
  // shape can land here. Falling through to "Workspace ready" instead of
  // throwing a TypeError keeps the surrounding KB layout mounted.
  if (row === null || typeof row !== "object") {
    return { variant: "synced", label: "Workspace ready" };
  }
  // Legacy {date, count} rows always treated as synced — they predate the
  // ok/error_class schema and only convey the daily file count.
  if ("date" in row && "count" in row) {
    return { variant: "synced", label: `Synced ${row.date}` };
  }
  if ("ok" in row && row.ok && typeof row.at === "string") {
    return { variant: "synced", label: relativeLabel(row.at) };
  }
  if ("ok" in row && row.ok === false) {
    if (
      "error_class" in row &&
      row.error_class === "installation_not_bound"
    ) {
      return { variant: "desync", label: "Connection not enabled" };
    }
    return { variant: "desync", label: "Workspace out of sync" };
  }
  // Unknown shape (missing both legacy and new discriminators) — default to
  // synced rather than false-alarm desync; the row is the operator's most
  // recent kb_sync_history entry but we cannot prove it indicates a problem.
  return { variant: "synced", label: "Workspace ready" };
}

function relativeLabel(at: string): string {
  const ms = Date.now() - new Date(at).getTime();
  if (!Number.isFinite(ms) || ms < 0) return "Synced just now";
  const sec = Math.floor(ms / 1000);
  if (sec < 60) return "Synced just now";
  const min = Math.floor(sec / 60);
  if (min < 60) return `Synced ${min}m ago`;
  const hr = Math.floor(min / 60);
  if (hr < 24) return `Synced ${hr}h ago`;
  return `Synced ${Math.floor(hr / 24)}d ago`;
}

export function KbSyncStatus({ lastSync, onSynced, onError }: KbSyncStatusProps) {
  // feat-ui-action-feedback: usePendingAction replaces the hand-rolled
  // pending flag — pendingRef covers the click-to-render gap and pending
  // always releases on settle (failure surfaces via onError → caller).
  const sync = usePendingAction(async () => {
    try {
      const res = await fetch("/api/kb/sync", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: "{}",
      });
      if (!res.ok) {
        let payload: { error?: string; code?: string } = {};
        try {
          payload = await res.json();
        } catch {
          // ignore body parse errors
        }
        onError?.({ ...payload, status: res.status });
        return;
      }
      onSynced?.();
    } catch (err) {
      onError?.({
        status: 0,
        error: err instanceof Error ? err.message : String(err),
      });
    }
  });
  const pending = sync.pending;
  const { variant, label } = discriminate(lastSync);

  const chipClass =
    variant === "desync"
      ? "text-amber-800 dark:text-amber-400"
      : "text-soleur-text-secondary";

  return (
    <div className="inline-flex items-center gap-2">
      <span
        className={`text-xs ${chipClass}`}
        data-testid="kb-sync-chip"
        data-variant={variant}
      >
        {label}
      </span>
      <Button
        variant="outlined"
        type="button"
        onClick={() => sync.run()}
        loading={pending}
        loadingLabel="Syncing"
        aria-label="Sync now"
        // text-xs (no font-medium) matches the adjacent "Workspace ready" chip;
        // gold-fill (#c9a962) is the theme-consistent brand gold — gold-fg/gold-text
        // degrade to a muted brown (#9c7a2e/#7a5e1f) in dark mode.
        className="inline-flex items-center gap-1.5 rounded-lg border border-soleur-accent-gold-fill/40 px-2 py-1 text-xs text-soleur-accent-gold-fill transition-colors hover:border-soleur-accent-gold-fill hover:opacity-90 disabled:opacity-60"
      >
        Sync now
      </Button>
    </div>
  );
}
