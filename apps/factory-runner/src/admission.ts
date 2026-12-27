/**
 * Admission (ADR-352 D13 and the dispatch decision order): only synthetic `tenant-staging-*`
 * tenants are admitted (signed `422 tenant_not_admitted` otherwise), and at most
 * {@link ADMISSION_CAP} stages run at once (unsigned `429 runner_busy` with `Retry-After`).
 * The running count is read from the store inside the dispatch transaction, so it cannot race
 * an insert.
 */

import { ADMISSION_CAP, SYNTHETIC_TENANT_RE } from "../../factory-orchestrator/contract/runner-wire.ts";
import type { RunnerStore } from "./store.ts";

/** `Retry-After` seconds sent with `429 runner_busy`. */
export const RUNNER_BUSY_RETRY_AFTER_SEC = 30;

/**
 * Whether a raw tenant id may run on this runner (D13). The raw id is used only here, in
 * memory, and is never stored or logged.
 */
export function isTenantAdmitted(tenantId: string): boolean {
  return SYNTHETIC_TENANT_RE.test(tenantId);
}

/** The current admission: running count, cap, and whether a new stage fits. */
export function admissionSnapshot(store: RunnerStore): { readonly running: number; readonly cap: number; readonly full: boolean } {
  const running = store.countRunning();
  return { running, cap: ADMISSION_CAP, full: running >= ADMISSION_CAP };
}

/** The `/health` admission label, `n/4`. */
export function admissionLabel(running: number): string {
  return `${running}/${ADMISSION_CAP}`;
}
