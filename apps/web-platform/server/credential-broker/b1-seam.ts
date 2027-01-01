/**
 * The B-1 seam and the broker posture of a cold dispatch (#11637 PR-3b2 Phase 6; CTO R6, R14, R19, R22, F2, F5 and the Phase 6
 * forks 1-8 of 2026-12-11; CLO AC-B4, AC-L15, P14).
 *
 * The one module the dispatcher reaches the broker through (dark-boundary: `cc-dispatcher.ts` -> `./credential-broker/b1-seam`,
 * one specifier). It holds:
 *
 *   - `b1Admit`, the production B-1 seam (#11637 PR-3c). Delegates unconditionally to `b1-store.ts` (`readB1Admission` ->
 *     migration 202's atomic `check_credential_broker_b1_admission` RPC): zero admit literals, zero env/global/override
 *     bypasses, and fail-closed (`store-absent` / `store-unreadable`) when the stores are absent or unreadable.
 *   - `resolveBrokerPosture`, resolved once before the session-env mint block (R6). Any posture but `off` makes the dispatcher
 *     skip the unscoped session-env mint, whatever follows (F2, AC-L15); its doc lists the cases.
 *   - `startBrokerChain`, the ONE production call of `spawnEgressChain` (Guard 12), behind a single-use admission that only
 *     `resolveBrokerPosture` issues after the seam admitted. Receives the production `channelDepsFactory` from
 *     `createBrokerChannelDepsFactory` (`channel-deps.ts`, PR-3c); if omitted, refuses `spawn-failed` before spawning anything.
 *   - `brokerSessionNoProxy`, the one per-session `NO_PROXY` value the env and the SandboxNetworkAccess arm both read (Guard 6
 *     row 4, R6), and `brokerFlagReadsOff`, the F5 warm re-read.
 *
 * It logs nothing itself, and reports one family only. Every refusal goes through `refuseEgressChain`, which records the
 * tombstone the notice hook reads and mirrors `chain-refused`: Sentry for b1-refused, mint-failed, spawn-failed and
 * repository-fork-network; a pino info line only (log-only) for scope-empty, web-off and flag-unreadable. Each event
 * carries the conversation id in `extra`; a B-1 refusal adds the workspace id and the condition name, and a `spawn-failed`
 * raised here, before any spawn, adds the `step` it failed at (`PRE_SPAWN_STEPS`, never error text). A scope-empty refusal
 * passes the dispatcher's "repository not connected" read to the tombstone's notice marker only, never to the report (CTO R8).
 *
 * The one family it reports (CTO R2, fr2 R2) is an unreadable flag read: see `reportBrokerFlagUnreadable`.
 *
 * Exports beyond those above (review fr2 AR2-1): `reportBrokerFlagUnreadable` (called by `resolveBrokerPosture` and
 * `verifyBrokerMirrorBootPosture`), `verifyBrokerMirrorBootPosture` (CPO P6-a / CTO-2 limb 1 boot-time mirror check),
 * `readBrokerFlagForDispatch` (the dispatcher's cold-dispatch flag leg; a throw is a failed read),
 * `brokerSpawnInput` (the pure spawn input `startBrokerChain` passes, exported for its identity pin), `B1_REFUSAL_CONDITIONS`
 * and `PRE_SPAWN_STEPS` (closed sets), the re-exported `BROKER_LIVE_PROMPT_ADDENDUM` and `isUsableDefaultBranch`, and `__sessionScopeOrRefuseForTests`:
 * a test seam only; it records the scope-empty tombstone and can dispose a live chain as `superseded`; its one production
 * caller is `resolveBrokerPosture`.
 */
import { randomBytes, randomUUID } from "node:crypto";

import { flagsmithClientConfigured } from "@/lib/feature-flags/server";
import { isUuid } from "@/lib/is-uuid";
import { deriveApprovalHashKey } from "@/server/approval/hash-key";
import {
  egressChainStatus,
  refuseEgressChain,
  spawnEgressChain,
  type ChainRefusedStage,
  type EgressChainArm,
  type EgressChainChannelDeps,
  type EgressChainSpawnInput,
} from "@/server/egress-chain";
import { mirrorWarnWithDebounce, mirrorWithDebounce } from "@/server/observability";
import { noProxyMatches, WEB_EGRESS_NO_PROXY } from "@/server/sandbox-network-access";

import { B11_NOTICE_VERSION } from "./b1-notice-version";
import { readB1Admission, type B1Decision, type B1RefusalCondition } from "./b1-store";
import { credentialBrokerMirrorOn, resolveCredentialBrokerFlag, type BrokerFlag } from "./flag";
import { GITHUB_INJECT_HOSTS } from "./inject-hosts";
import { BROKER_TOKEN_PERMISSIONS, sessionRepoScope, withDefaultBranch, type SessionRepoScope } from "./session-scope";

// Review R-B: the live chain's prompt section is agent-facing broker copy and lives with the rest of it; re-exported here
// because the dispatcher's one broker specifier is this module (dark-boundary).
export { BROKER_LIVE_PROMPT_ADDENDUM } from "./vend-agent-text";
export { isUsableDefaultBranch } from "./session-scope";
export { B1_REFUSAL_CONDITIONS, type B1Decision, type B1RefusalCondition } from "./b1-store";
export { createBrokerChannelDepsFactory, type CreateBrokerChannelDepsFactoryOptions } from "./channel-deps";

// ---------------------------------------------------------------------------------------------------------------------------
// The seam
// ---------------------------------------------------------------------------------------------------------------------------

export interface B1AdmitSession {
  workspaceId: string;
  requesterUserId: string;
  repositories: readonly string[];
}

/**
 * The production B-1 seam (#11637 PR-3c, AC-C1, AC-L10, CTO T2): 1-parameter async wrapper delegating unconditionally
 * to `readB1Admission` with `B11_NOTICE_VERSION`. Zero env/global/store bypasses and zero admitting literal here.
 */
export async function b1Admit(session: B1AdmitSession): Promise<B1Decision> {
  return readB1Admission({
    workspaceId: session.workspaceId,
    requesterUserId: session.requesterUserId,
    repositories: session.repositories,
    expectedNoticeVersion: B11_NOTICE_VERSION,
  });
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
  /**
   * The dispatcher read the repository as not connected, on a read that was not degraded (`repoUrl === null &&
   * !repoUrlResult.degraded`): the same test that picks the prompt's GH_NO_NETWORK section. Rides a scope-empty refusal's
   * notice marker only (CTO R8).
   */
  repoNotConnected: boolean;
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

/**
 * Where a `spawn-failed` raised by this module (before `spawnEgressChain` ran) failed: a closed set, sent as `extra.step`
 * (observability P3-1; the runbook's `spawn-step-failed` line exists only for a failure inside the spawn).
 */
export const PRE_SPAWN_STEPS = Object.freeze(["posture", "admission", "no-channel-deps", "channel-deps", "hash-key", "forwarder-spawn"] as const);
export type PreSpawnStep = (typeof PRE_SPAWN_STEPS)[number];

const admissions = new WeakSet<object>();

/** Records the refusal (tombstone and mirror) and reads its generation back in the same synchronous turn (CTO fork 5). */
function refused(
  conversationId: string,
  stage: ChainRefusedStage,
  extra?: { workspaceId: string; condition: B1RefusalCondition } | { step: PreSpawnStep },
  notice?: { repoNotConnected: boolean },
) {
  refuseEgressChain(conversationId, stage, extra, notice);
  return { kind: "refused" as const, stage, generation: egressChainStatus(conversationId)?.generation ?? 0 };
}

/** The opaque in-process debounce key of the unreadable-flag report (never emitted). */
const FLAG_UNREADABLE_DEBOUNCE_KEY = "broker-posture";

/**
 * CTO R2 (amended by CTO fr2 R2): an unreadable broker flag read, reported once per process per mirror value per subreason per
 * `MIRROR_DEBOUNCE_MS` window, with no workspace or conversation id. Mirror 1: error level (either subreason), and the posture
 * calls it only for a session it refuses (#13946 P-1); the boot check calls it at server start. Mirror 0: a warn
 * for `read-failed` only (a swallowed exception); a fallen-back read is silent there, because the Flagsmith reader already warns
 * or no Flagsmith is configured. The mirror value is in the fingerprint, the debounce class and the tags (`mirror`, `subreason`, both
 * closed sets), so a mirror-0 warning never joins or holds back a mirror-1 outage, and an alert can filter on `mirror:1`.
 * Never throws.
 */
export function reportBrokerFlagUnreadable(subreason: "read-failed" | "fell-back", mirror: boolean): void {
  if (!mirror && subreason === "fell-back") return;
  try {
    let flagsmithConfigured = false;
    try {
      flagsmithConfigured = flagsmithClientConfigured();
    } catch {
      flagsmithConfigured = false;
    }
    const ctx = {
      feature: "egress-chain",
      op: "flag-unreadable",
      tags: { mirror: mirror ? "1" : "0", subreason },
      extra: { flagsmith_configured: flagsmithConfigured },
      fingerprint: ["egress-chain-flag-unreadable", mirror ? "mirror-1" : "mirror-0", subreason],
      message: mirror
        ? "credential-broker: the broker flag could not be read with the mirror at 1; repo-lifecycle sessions of a workspace that is or may be enrolled get no GitHub credential"
        : "credential-broker: the broker flag read failed with the mirror at 0; the session keeps today's credential",
    };
    const errorClass = `egress-chain-flag-unreadable:mirror-${mirror ? 1 : 0}:${subreason}`;
    if (mirror) mirrorWithDebounce(null, ctx, FLAG_UNREADABLE_DEBOUNCE_KEY, errorClass);
    else mirrorWarnWithDebounce(null, ctx, FLAG_UNREADABLE_DEBOUNCE_KEY, errorClass);
  } catch {
    // A reporter fault never changes the posture.
  }
}

/**
 * CPO P6-a / CTO-2 limb (1) (#13946): boot-time mirror posture self-check.
 * Fires `reportBrokerFlagUnreadable("fell-back", true)` when the broker env mirror is on and no Flagsmith client is
 * configured (or its check throws), so a misconfigured container pages via `egress-chain-flag-unreadable` immediately
 * at boot without affecting `/health` or non-broker routes. Silent no-op when the mirror is off or Flagsmith is
 * configured. Never throws.
 */
export function verifyBrokerMirrorBootPosture(): void {
  try {
    if (!credentialBrokerMirrorOn()) return;
    let configured = false;
    try {
      configured = flagsmithClientConfigured();
    } catch {
      configured = false;
    }
    if (!configured) reportBrokerFlagUnreadable("fell-back", true);
  } catch {
    // Report-only boot check; never crashes server startup.
  }
}

/**
 * The cold dispatch's one broker flag read (CTO R1, R3): a leg of the dispatcher's cold-dispatch `Promise.all`, for every
 * repo-lifecycle session, whatever the web-access grant says. Never throws: a throw is a failed read.
 */
export async function readBrokerFlagForDispatch(workspaceId: string): Promise<BrokerFlag> {
  try {
    return await resolveCredentialBrokerFlag({ workspaceId });
  } catch {
    return { on: false, subreason: "read-failed" };
  }
}

/** What the dispatcher read for the posture in its cold-dispatch `Promise.all` (CTO R1, R3), and one read the posture asks it for. */
export interface BrokerPostureReads {
  /** `resolveCredentialBrokerFlag` for the session's workspace, read once for every repo-lifecycle session. */
  flag: BrokerFlag;
  /** The workspace's web-access grant as the same dispatch read it (`resolveWebEgress`; false on a failed read). */
  webEntitled: boolean;
  /**
   * The repository's default branch from GitHub, or null when it could not be read or used (#14893). Called once, and only after
   * the seam and the scope admitted the session, so a session without the broker makes no such read.
   */
  readDefaultBranch: (installationId: number, repository: string) => Promise<string | null>;
}

/**
 * Whether the B-1 store itself says that this workspace is not in its list (#13946 P-1). Asked only when the flag is unreadable
 * at mirror 1. False for every other answer, an admitting one and a failed read included, so the caller refuses. A malformed id
 * is never asked about: the store answers `workspace-not-listed` for one, which here would clear the session. It returns no
 * admission and logs no condition (CLO condition, r3).
 *
 * A workspace that is not listed keeps today's unscoped token here, so the order matters. ON: list the workspace, flip (mirror,
 * then flag), then release both web hosts; the broker counts as on only when both run that release. OFF: flag off, then delist.
 * The release is part of the order: a running process keeps its boot-time mirror, and a session that started `off` keeps its
 * token until it ends (ADR-325, amendment of 2026-12-29, #13946).
 */
async function storeSaysNotListed(s: BrokerSessionInput): Promise<boolean> {
  if (!isUuid(s.workspaceId)) return false;
  try {
    const decision = await b1Admit({
      workspaceId: s.workspaceId,
      requesterUserId: s.requesterUserId,
      repositories: sessionRepoScope(s.repoUrl)?.repositories ?? [],
    });
    return !decision.admit && decision.condition === "workspace-not-listed";
  } catch {
    return false;
  }
}

/**
 * The broker posture of a cold dispatch (R6; CTO R1 amending fork 4). The caller passes it the flag read and the web-access
 * grant for every repo-lifecycle, writable session; its own reads are the B-1 store's and, once admitted, the default branch's.
 * It never throws. It is `off` (today's session) in three cases: the flag reads definitively off; an unreadable read meets
 * the env mirror at 0; an unreadable read meets the mirror at 1 and the store says the workspace is not listed (#13946 P-1),
 * whatever the web access. Otherwise no unscoped session-env token is minted (F2, AC-L15):
 *   - any other fell-back or failed read while the mirror `FLAG_CREDENTIAL_BROKER` is 1: `flag-unreadable`, never admitted;
 *   - flag on, web access off (or its read failed): `web-off`;
 *   - flag on: the seam, then the scope. An unexpected failure is a `spawn-failed` refusal.
 */
export async function resolveBrokerPosture(s: BrokerSessionInput, reads: BrokerPostureReads): Promise<BrokerPosture> {
  const flag = reads.flag;
  if (flag.on !== true) {
    if (flag.subreason !== "read-failed" && flag.subreason !== "fell-back") return OFF;
    let mirror = false;
    try {
      mirror = credentialBrokerMirrorOn();
    } catch {
      mirror = false;
    }
    if (mirror && (await storeSaysNotListed(s))) return OFF;
    reportBrokerFlagUnreadable(flag.subreason, mirror);
    return mirror ? refused(s.conversationId, "flag-unreadable") : OFF;
  }
  try {
    if (reads.webEntitled !== true) return refused(s.conversationId, "web-off");
    const scope = sessionRepoScope(s.repoUrl);
    const decision = await b1Admit({
      workspaceId: s.workspaceId,
      requesterUserId: s.requesterUserId,
      repositories: scope?.repositories ?? [],
    });
    if (!decision.admit) return refused(s.conversationId, "b1-refused", { workspaceId: s.workspaceId, condition: decision.condition });
    const r = sessionScopeOrRefuse(s);
    if ("kind" in r) return r;
    // A failed read is an unknown default branch, not a refused chain: the session keeps its reads, and its pushes are refused.
    const defaultBranch = await reads.readDefaultBranch(r.installationId, r.scope.repositories[0]).catch(() => null);
    const admission: BrokerAdmission = Object.freeze({ ...s, installationId: r.installationId, scope: withDefaultBranch(r.scope, defaultBranch) });
    admissions.add(admission);
    return { kind: "admitted", admission };
  } catch {
    return refused(s.conversationId, "spawn-failed", { step: "posture" });
  }
}

/**
 * The scope check after the seam admitted: the session's repository scope with its installation id (narrowed to a number by
 * the null check, review fr2 TS2-1), or the recorded `scope-empty` refusal. Only this refusal carries the "repository not
 * connected" notice marker (CTO R8). It issues no admission (a scope is not spawnable: `startBrokerChain` accepts only an
 * admission `resolveBrokerPosture` issued). Not exported (CTO fr2 R6): recording the refusal can dispose a live chain as
 * `superseded`, so its one production caller is `resolveBrokerPosture`.
 */
function sessionScopeOrRefuse(
  s: BrokerSessionInput,
): { scope: SessionRepoScope; installationId: number } | Extract<BrokerPosture, { kind: "refused" }> {
  const scope = sessionRepoScope(s.repoUrl);
  if (s.installationId === null || scope === null) {
    return refused(s.conversationId, "scope-empty", undefined, { repoNotConnected: s.repoNotConnected });
  }
  return { scope, installationId: s.installationId };
}

/** Test seam only (CTO fr2 R6): the scope check, which records the scope-empty tombstone. Never import it from production. */
export const __sessionScopeOrRefuseForTests = sessionScopeOrRefuse;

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
  /** The dispatcher-side channel answers (`createBrokerChannelDepsFactory`, PR-3c); absent, the start refuses. */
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
  /** No chain (F2). `disposed`: a teardown ended it while it started; its cause is on the tombstone. `chainCap`: the tombstone's marker. */
  | { kind: "refused"; stage: ChainRefusedStage | "disposed"; generation: number; chainCap?: true };

/** Never logged and never sent to Sentry; printable ASCII, no `gh*_` prefix (CTO fork 8). */
const standIn = (): string => `soleur-stand-in-${randomBytes(16).toString("hex")}`;

/** What `startBrokerChain` adds to the admission for the spawn. */
export interface BrokerSpawnParts {
  binding: BrokerChannelBinding;
  subkey: Buffer;
  brokerPlaceholder: string;
  forwarderPort: number;
  armForwarder: EgressChainSpawnInput["armForwarder"];
  channel: EgressChainChannelDeps;
}

/**
 * The scoped chain's spawn input (review TD P2-2): the mint posts `tokenRepositoryNames` with exactly
 * `BROKER_TOKEN_PERMISSIONS` (by identity), and reads `repositories` back as its allowlist. Pure; spawns nothing.
 */
export function brokerSpawnInput(admission: BrokerAdmission, p: BrokerSpawnParts): EgressChainSpawnInput {
  return {
    conversationId: admission.conversationId,
    installationId: admission.installationId,
    repositories: admission.scope.repositories,
    tokenRepositoryNames: admission.scope.tokenRepositoryNames,
    permissions: BROKER_TOKEN_PERMISSIONS,
    session: { binding: p.binding, repositories: [...admission.scope.repositories], defaultBranch: admission.scope.defaultBranch, credentialStandIn: p.brokerPlaceholder },
    subkey: p.subkey,
    forwarderPort: p.forwarderPort,
    armForwarder: p.armForwarder,
    channel: p.channel,
  };
}

/**
 * Starts the admitted session's chain: the chain-mode forwarder, then `spawnEgressChain` with the forwarder's arm injected.
 * Live only after the forwarder acknowledged the arm line (R19). Never throws; a forged or spent admission spawns nothing.
 */
export async function startBrokerChain(admission: BrokerAdmission, deps: BrokerChainStartDeps): Promise<BrokerChainOutcome> {
  const conversationId = typeof admission?.conversationId === "string" ? admission.conversationId : "";
  if (!admissions.has(admission)) return refused(conversationId, "spawn-failed", { step: "admission" });
  admissions.delete(admission);
  if (!deps.channelDepsFactory) return refused(conversationId, "spawn-failed", { step: "no-channel-deps" });
  let step: PreSpawnStep = "channel-deps";
  try {
    const binding: BrokerChannelBinding = {
      sessionId: randomUUID(),
      workspaceId: admission.workspaceId,
      conversationId,
      requesterUserId: admission.requesterUserId,
    };
    const channel = deps.channelDepsFactory(binding);
    step = "hash-key";
    const subkey = deriveApprovalHashKey();
    const brokerPlaceholder = standIn();
    step = "forwarder-spawn";
    const forwarder = await deps.spawnForwarder();
    const outcome = await spawnEgressChain(
      brokerSpawnInput(admission, { binding, subkey, brokerPlaceholder, forwarderPort: forwarder.port, armForwarder: deps.armForwarder, channel }),
    );
    if (!outcome.ok) {
      const at = egressChainStatus(conversationId);
      return { kind: "refused", stage: outcome.stage, generation: at?.generation ?? 0, ...(at?.chainCap ? { chainCap: true as const } : {}) };
    }
    return { kind: "live", generation: outcome.generation, caCertPem: outcome.caCertPem, brokerPlaceholder, noProxy: brokerSessionNoProxy(), injectHosts: GITHUB_INJECT_HOSTS, forwarder };
  } catch {
    // spawnEgressChain never throws, so a throw is before it: the factory, the key, or the forwarder spawn (`step` says which).
    return refused(conversationId, "spawn-failed", { step });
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
