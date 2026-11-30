import { readCredentialBrokerFlagDetailed } from "@/lib/feature-flags/server";
import type { VEND_FLAG_SUBREASONS } from "./vend-audit-keys";

/**
 * The `credential-broker` flag read (#11637, CLO A-2). The only reader that authorizes a vend (`getFeatureFlags` also returns
 * the flag's value, as it does every runtime flag's, and authorizes nothing). It decides what the answer means: ON only when Flagsmith itself answered `true` for this workspace. Absent, unreadable, answered from
 * the env mirror, or no Flagsmith client all mean OFF, so `FLAG_CREDENTIAL_BROKER=1` alone can never turn a vend on.
 *
 * It reports nothing itself: the decision surfaces a failed read as the refusal `flag-off` with a subreason, through
 * vend-audit.ts. The shared Flagsmith reader also reports a Flagsmith failure, as it does for every runtime flag, with the
 * role and the workspace id and no vend field (CLO L8).
 */

export type BrokerFlag = { readonly on: true } | { readonly on: false; readonly subreason: (typeof VEND_FLAG_SUBREASONS)[number] };

export async function resolveCredentialBrokerFlag({ workspaceId }: { workspaceId: string | null }): Promise<BrokerFlag> {
  if (!workspaceId) return { on: false, subreason: "no-workspace" };
  let read: { value: boolean; fellBack: boolean };
  try {
    read = await readCredentialBrokerFlagDetailed({
      // A constant: the flag is per workspace, and no person id reaches Flagsmith.
      userId: "credential-broker",
      role: "prd",
      orgId: workspaceId,
      email: null,
      subscriptionStatus: null,
    });
  } catch {
    return { on: false, subreason: "read-failed" };
  }
  if (read.fellBack !== false) return { on: false, subreason: "fell-back" };
  return read.value === true ? { on: true } : { on: false, subreason: "off" };
}
