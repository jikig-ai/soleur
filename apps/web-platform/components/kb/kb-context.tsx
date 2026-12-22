"use client";

import { createContext, useContext } from "react";
import type { TreeNode } from "@/server/kb-reader";
import type { KbSyncHistoryRow } from "@/components/kb/kb-sync-status";

export interface KbContextValue {
  tree: TreeNode | null;
  loading: boolean;
  error: "workspace-not-ready" | "not-found" | "unknown" | null;
  expanded: Set<string>;
  toggleExpanded: (path: string) => void;
  refreshTree: () => Promise<void>;
  // #4224 — last `kb_sync_history` row surfaced by `/api/kb/tree`.
  // `null` for never-synced operators. `KbContentHeader` reads this from
  // context and renders `<KbSyncStatus lastSync={...} />`.
  lastSync: KbSyncHistoryRow | null;
  // #4712 — `ready` + NULL install id (the #4706 silent-freeze class),
  // surfaced by `/api/kb/tree`. Gates the inline reconnect banner. Cleared by
  // `refreshTree()` after a successful reconnect (client-fetched state — NOT
  // `router.refresh()`).
  needsReconnect: boolean;
  // #14429 — `ready` workspace whose stored customer installation is unbound
  // (surfaced by `/api/kb/tree` for solo and team owners). Gates the G10
  // not-eligible banner without blocking local KB reading or Command Palette.
  connectionNotEligible?: boolean;
}

export const KbContext = createContext<KbContextValue | null>(null);

export function useKb(): KbContextValue {
  const ctx = useContext(KbContext);
  if (!ctx) throw new Error("useKb must be used within KbLayout");
  return ctx;
}
