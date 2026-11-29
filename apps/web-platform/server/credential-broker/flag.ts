import { readCredentialBrokerFlagDetailed } from "@/lib/feature-flags/server";

/**
 * The `credential-broker` flag read (#11637, CLO A-2). The only reader of the flag, and the only place that decides what
 * its answer means: ON only when Flagsmith itself answered `true` for this workspace. Absent, unreadable, answered from
 * the env mirror, or no Flagsmith client all mean OFF, so `FLAG_CREDENTIAL_BROKER=1` alone can never turn a vend on.
 *
 * It reports nothing itself: a failed read surfaces only as the refusal `flag-off` with a subreason, through vend-audit.ts
 * (one emitter, no error text).
 */

export type BrokerFlagOffReason = "off" | "read-failed" | "fell-back" | "no-workspace";
export type BrokerFlag = { readonly on: true } | { readonly on: false; readonly subreason: BrokerFlagOffReason };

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
