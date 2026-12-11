/**
 * The B-1 seam and the broker posture of a cold dispatch (#11637 PR-3b2 Phase 6; CTO R6, R14, R19, R22, F2, F5 and the Phase 6
 * forks 1-8 of 2026-12-11; CLO AC-B4, AC-L15, P14).
 *
 * The one module the dispatcher reaches the broker through (dark-boundary: `cc-dispatcher.ts` -> `./credential-broker/b1-seam`,
 * one specifier). It holds:
 *
 *   - `b1Admit`, the production B-1 seam. Until PR-3c lands the B-1 lists it refuses EVERY session (`store-absent`): no admit
 *     literal, no override, no environment, no store (R14: there is no B-1 stub anywhere; the CI harness calls the spawn
 *     function directly from `test/**`). PR-3c replaces its body with the list reads, which still refuse when a list is absent
 *     or unreadable.
 *   - `resolveBrokerPosture`, resolved once before the session-env mint block (R6): the broker flag (read once, through
 *     `flag.ts`), then the seam, then the session's repository scope. A posture that is not `off` means the flag read on, so
 *     the dispatcher skips the unscoped session-env mint whatever follows (F2, AC-L15).
 *   - `startBrokerChain`, the ONE production call of `spawnEgressChain` (Guard 12), behind a single-use admission that only
 *     `resolveBrokerPosture` issues after the seam admitted. Without a channel-deps factory (production until PR-3c, CTO fork 2)
 *     it refuses `spawn-failed` before spawning anything.
 *   - `brokerSessionNoProxy`, the one per-session `NO_PROXY` value the env and the SandboxNetworkAccess arm both read (Guard 6
 *     row 4, R6), and `brokerFlagReadsOff`, the F5 warm re-read.
 *
 * It neither logs nor reports: every refusal goes through `refuseEgressChain`, which records the tombstone the notice hook
 * reads and mirrors `chain-refused` (Sentry for b1-refused, mint-failed and spawn-failed with only the workspace id and the
 * condition name; a pino line for scope-empty).
 */
import { randomBytes, randomUUID } from "node:crypto";

import { deriveApprovalHashKey } from "@/server/approval/hash-key";
import {
  egressChainStatus,
  refuseEgressChain,
  spawnEgressChain,
  type ChainRefusedStage,
  type EgressChainArm,
  type EgressChainChannelDeps,
} from "@/server/egress-chain";
import { noProxyMatches, WEB_EGRESS_NO_PROXY } from "@/server/sandbox-network-access";

import { resolveCredentialBrokerFlag } from "./flag";
import { GITHUB_INJECT_HOSTS } from "./inject-hosts";
import { BROKER_TOKEN_PERMISSIONS, sessionRepoScope, type SessionRepoScope } from "./session-scope";

// ---------------------------------------------------------------------------------------------------------------------------
// The seam
// ---------------------------------------------------------------------------------------------------------------------------

/** Why the seam refused: a closed set, the only B-1 detail that reaches Sentry (never a list member; CLO L8). */
export const B1_REFUSAL_CONDITIONS = Object.freeze(["store-absent"] as const);
export type B1RefusalCondition = (typeof B1_REFUSAL_CONDITIONS)[number];

export type B1Decision = { readonly admit: true } | { readonly admit: false; readonly condition: B1RefusalCondition };

const STORE_ABSENT: B1Decision = Object.freeze({ admit: false, condition: "store-absent" });

/** The production B-1 seam: refuses every session until PR-3c (P14, R14). */
export function b1Admit(session: { workspaceId: string }): B1Decision {
  void session;
  return STORE_ABSENT;
}

// ---------------------------------------------------------------------------------------------------------------------------
// The posture
// ---------------------------------------------------------------------------------------------------------------------------

export interface BrokerSessionInput {
  conversationId: string;
  workspaceId: string;
  requesterUserId: string;
  /** The server-resolved connected repository URL, or null. */
  repoUrl: string | null;
  /** The self-healed installation id, or null. */
  installationId: number | null;
}

/** Issued only by `resolveBrokerPosture` after the seam admitted; spent once by `startBrokerChain`. */
export interface BrokerAdmission extends Readonly<BrokerSessionInput> {
  readonly installationId: number;
  readonly scope: SessionRepoScope;
}

export type BrokerPosture =
  /** The flag did not read on (off or unresolvable): today's path, byte for byte. */
  | { kind: "off" }
  /** The flag read on and no chain will start (F2): today's mint-failed posture; `generation` is the refusal tombstone's. */
  | { kind: "refused"; stage: ChainRefusedStage; generation: number }
  | { kind: "admitted"; admission: BrokerAdmission };

const OFF: BrokerPosture = Object.freeze({ kind: "off" });

const admissions = new WeakSet<object>();

/** Records the refusal (tombstone and mirror) and reads its generation back in the same synchronous turn (CTO fork 5). */
function refused(conversationId: string, stage: ChainRefusedStage, extra?: { workspaceId: string; condition: B1RefusalCondition }) {
  refuseEgressChain(conversationId, stage, extra);
  return { kind: "refused" as const, stage, generation: egressChainStatus(conversationId)?.generation ?? 0 };
}

/**
 * The broker posture of a cold dispatch (R6). The caller reads it only for an entitled, repo-lifecycle, writable session (CTO
 * fork 4); never throws. Once the flag reads on the answer is never `off`: an unexpected failure is a `spawn-failed` refusal.
 */
export async function resolveBrokerPosture(s: BrokerSessionInput): Promise<BrokerPosture> {
  let on = false;
  try {
    on = (await resolveCredentialBrokerFlag({ workspaceId: s.workspaceId })).on === true;
  } catch {
    on = false; // resolveCredentialBrokerFlag maps its own failures to off; a throw here is the same
  }
  if (!on) return OFF;
  try {
    const decision = b1Admit({ workspaceId: s.workspaceId });
    if (!decision.admit) return refused(s.conversationId, "b1-refused", { workspaceId: s.workspaceId, condition: decision.condition });
    const scope = sessionRepoScope(s.repoUrl);
    if (s.installationId === null || scope === null) return refused(s.conversationId, "scope-empty");
    const admission: BrokerAdmission = Object.freeze({ ...s, installationId: s.installationId, scope });
    admissions.add(admission);
    return { kind: "admitted", admission };
  } catch {
    return refused(s.conversationId, "spawn-failed");
  }
}

// ---------------------------------------------------------------------------------------------------------------------------
// The chain
// ---------------------------------------------------------------------------------------------------------------------------

/** What the chain's channel binds to (B-7): the session's own ids, never a request field. */
export interface BrokerChannelBinding {
  sessionId: string;
  workspaceId: string;
  conversationId: string;
  requesterUserId: string;
}

export interface BrokerChainStartDeps {
  /** Spawns this session's forwarder in chain mode (`spawnEgressForwarder(..., { chain: true })`; R19). */
  spawnForwarder(): Promise<{ token: string; port: number; pid?: number }>;
  /** `armEgressForwarder`, injected (the import runs forwarder -> chain only). */
  armForwarder(conversationId: string, arm: EgressChainArm): Promise<void>;
  /** The dispatcher-side channel answers. PR-3c supplies the production factory (CTO fork 2); absent, the start refuses. */
  channelDepsFactory?: (binding: BrokerChannelBinding) => EgressChainChannelDeps;
}

export type BrokerChainOutcome =
  | {
      kind: "live";
      generation: number;
      /** The session CA certificate (public). The dispatcher copies it where sandboxed git can read it (CTO fork 9). */
      caCertPem: string;
      /** The per-session stand-in: `GH_TOKEN`, `GIT_INSTALLATION_TOKEN` and the handshake's `credentialStandIn` (F95, fork 8). */
      brokerPlaceholder: string;
      /** `brokerSessionNoProxy()`: the one value the env and the arm read. */
      noProxy: string;
      /** `GITHUB_INJECT_HOSTS`: the sandbox's `allowedDomains` and the SandboxNetworkAccess arm's exact allow set. */
      injectHosts: readonly string[];
      forwarder: { token: string; port: number; pid?: number };
    }
  /** No chain (F2). `disposed`: a teardown ended it while it started; its cause is on the tombstone. */
  | { kind: "refused"; stage: ChainRefusedStage | "disposed"; generation: number };

/** Never logged and never sent to Sentry; printable ASCII, no `gh*_` prefix (CTO fork 8). */
const standIn = (): string => `soleur-stand-in-${randomBytes(16).toString("hex")}`;

/**
 * Starts the admitted session's chain: the chain-mode forwarder, then `spawnEgressChain` with the forwarder's arm injected.
 * Live only after the forwarder acknowledged the arm line (R19). Never throws; a forged or spent admission spawns nothing.
 */
export async function startBrokerChain(admission: BrokerAdmission, deps: BrokerChainStartDeps): Promise<BrokerChainOutcome> {
  const conversationId = typeof admission?.conversationId === "string" ? admission.conversationId : "";
  if (!admissions.has(admission)) return refused(conversationId, "spawn-failed");
  admissions.delete(admission);
  if (!deps.channelDepsFactory) return refused(conversationId, "spawn-failed");
  try {
    const binding: BrokerChannelBinding = {
      sessionId: randomUUID(),
      workspaceId: admission.workspaceId,
      conversationId,
      requesterUserId: admission.requesterUserId,
    };
    const channel = deps.channelDepsFactory(binding);
    const subkey = deriveApprovalHashKey();
    const brokerPlaceholder = standIn();
    const forwarder = await deps.spawnForwarder();
    const outcome = await spawnEgressChain({
      conversationId,
      installationId: admission.installationId,
      repositories: admission.scope.repositories,
      tokenRepositoryNames: admission.scope.tokenRepositoryNames,
      permissions: BROKER_TOKEN_PERMISSIONS,
      session: { binding, repositories: [...admission.scope.repositories], credentialStandIn: brokerPlaceholder },
      subkey,
      forwarderPort: forwarder.port,
      armForwarder: deps.armForwarder,
      channel,
    });
    if (!outcome.ok) return { kind: "refused", stage: outcome.stage, generation: egressChainStatus(conversationId)?.generation ?? 0 };
    return { kind: "live", generation: outcome.generation, caCertPem: outcome.caCertPem, brokerPlaceholder, noProxy: brokerSessionNoProxy(), injectHosts: GITHUB_INJECT_HOSTS, forwarder };
  } catch {
    // spawnEgressChain never throws, so a throw is before it: the factory, the key, or the forwarder spawn.
    return refused(conversationId, "spawn-failed");
  }
}

// ---------------------------------------------------------------------------------------------------------------------------
// NO_PROXY and the warm re-read
// ---------------------------------------------------------------------------------------------------------------------------

/**
 * The brokerLive session's `NO_PROXY`: `WEB_EGRESS_NO_PROXY` without every entry an inject host matches (today `github.com`
 * and `*.github.com`), order kept. A wildcard cannot lose exactly four hosts, so the other `*.github.com` hosts go through
 * the forwarder to the gateway too, where the arm still denies them (`gateway-unverified`): no refusal narrows (CTO fork 7).
 */
export function brokerSessionNoProxy(base: string = WEB_EGRESS_NO_PROXY): string {
  return base
    .split(",")
    .filter((entry) => !GITHUB_INJECT_HOSTS.some((host) => noProxyMatches(host, entry) !== undefined))
    .join(",");
}

/** F5 (CTO fork 6): true only when the flag reads definitively off; an unresolvable read never disposes a live chain. */
export async function brokerFlagReadsOff(workspaceId: string): Promise<boolean> {
  try {
    const flag = await resolveCredentialBrokerFlag({ workspaceId });
    return flag.on === false && flag.subreason === "off";
  } catch {
    return false;
  }
}
