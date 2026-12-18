import type { OwningInstallationOutcome } from "@/server/reachable-installations";

/**
 * The reachability probe of a covering installation the caller is not known to
 * reach faulted or ran out of time. Only a repository some installation covers
 * gets that far, so a route answering a caller refuses it exactly like
 * `not-visible`; the cron and the re-check script treat it as transient like
 * any other indeterminate stage.
 *
 * No runtime imports on purpose (the type import is erased): route tests mock `reachable-installations`, and
 * this predicate must stay the real one there.
 */
export const COVERED_PROBE_STAGE = "covered-probe" as const;

export function isCoveredProbeFault(
  outcome: OwningInstallationOutcome,
): outcome is { outcome: "indeterminate"; stage: typeof COVERED_PROBE_STAGE } {
  return outcome.outcome === "indeterminate" && outcome.stage === COVERED_PROBE_STAGE;
}
