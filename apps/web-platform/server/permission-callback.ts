// canUseTool callback factory — extracted from the inline closure that
// previously lived in `agent-runner.ts`. Extraction lets unit tests
// exercise the 7 allow branches + deny-by-default without booting an
// entire SDK session (see #2335).
//
// The SDK's permission chain has 5 steps (hooks → deny rules →
// permission mode → allow rules → canUseTool). This factory implements
// step 5; the earlier layers are configured elsewhere (PreToolUse hook,
// settingSources: [], allowedTools, sandbox deny list).
//
// Allow-path contract: SDK v0.2.80 rejected bare `{ behavior: "allow" }`
// with `ZodError: invalid_union`. The `allow(toolInput)` helper
// unconditionally echoes the input as `updatedInput` — behaviorally a
// no-op, satisfies both permissive and strict variants of the schema.
// See learning 2026-04-15-sdk-v0.2.80-zoderror-allow-shape.md.
//
// DI boundary: pure/deterministic helpers (tool-tier lookup, path
// checks, review-gate parsing) are imported directly — injecting them
// would expand the test-context surface without buying any seam the
// caller actually uses. Only genuinely stateful collaborators
// (WS client, DB status updater, offline-notification, review gate
// resolver) are injected via `CanUseToolDeps`.

import { randomUUID } from "crypto";
import type {
  CanUseTool,
  PermissionResult,
} from "@anthropic-ai/claude-agent-sdk";

import { createChildLogger } from "./logger";
import { logPermissionDecision } from "./permission-log";
import {
  extractReviewGateInput,
  buildReviewGateResponse,
  type AgentSession,
} from "./review-gate";
import { getToolTier, buildGateCard, buildOfflineGateMessage, pluginToolPrefix, type ToolTier } from "./tool-tiers";
import { isApprovalRequiredTool } from "./approval/tools";
import { APPROVAL_SESSION_FULL_DENY, APPROVAL_UNAVAILABLE_DENY, approvalOverCapDeny, runApprovalGate } from "./approval/gate-flow";
import { overCapField } from "./approval/canonical";
import { reportApprovalOp } from "./approval/ops";
import type { ApprovalGateDeps } from "./approval/gate-types";
import {
  isFileTool,
  isSafeTool,
  extractToolPath,
  pathFieldsEscape,
  UNVERIFIED_PARAM_TOOLS,
} from "./tool-path-checker";
import { PATTERN_HINT, patternEscapesWorkspace } from "./tool-pattern-checker";
import { decideWorktreeTool } from "./worktree-tools";
import { isPathInWorkspace, UNRESOLVED_PATH_HINT } from "./sandbox";
import { isReadOnlyProviderPath, READ_ONLY_PROVIDER_TOOLS } from "./provider-path";
import { getProvidersPath } from "./plugin-path";
import {
  createGitCarrierDenyReporter,
  GIT_CARRIER_DENY_MESSAGE,
  gitCarrierMatch,
} from "./git-carrier-guard";
import type { NotificationPayload } from "./notifications";
import type { WSMessage } from "@/lib/types";
import {
  type BashApprovalCache,
  batchGrantablePrefix,
} from "./permission-callback-bash-batch";
import { reportSilentFallback, warnSilentFallback } from "./observability";
import {
  decideSandboxNetworkAccess,
  SANDBOX_NETWORK_ACCESS_TOOL,
  sandboxNetworkDenyMessage,
  type SandboxNetworkReason,
} from "./sandbox-network-access";
import { redactCommandForDisplay } from "@/lib/safety/redaction-allowlist";
import { isSupportAllowedSkill } from "./support-directive";
import { denySupport } from "./support-escalation";
import { SUPPORT_AGENT_SESSION_HINT } from "@/lib/support-handoff";
import type { Persona } from "./workspace-mode";
import type { ProtectedBranches } from "./destroy-ask-classifier";
import {
  detectDestroyAsk,
  buildDestroyAskQuestion,
  logDestroyOutcome,
  destroyRejectedMessage,
  destroyExpiredMessage,
} from "./destroy-ask-lane";

// Write-class file tools denied (with escalation record) on support personas —
// the read-class file tools (Read/Glob/Grep/LS/NotebookRead) stay on the normal
// containment flow because kb-search's corpus path needs them. MultiEdit is
// schema-removed AND not a FILE_TOOLS member (deny-by-default covers it), but
// listing it here is harmless future-proofing if it ever joins the set.
const SUPPORT_WRITE_FILE_TOOLS = new Set<string>([
  "Write",
  "Edit",
  "MultiEdit",
  "NotebookEdit",
]);

// The support deny message that names the concrete next surface — one site
// owns the literal so the model-relayed prose, the rendered link, and the
// directive can never drift.
const SUPPORT_BASH_DENY_MESSAGE = `This chat is read-only app help — I can't run that command. For engineering work, ${SUPPORT_AGENT_SESSION_HINT}.`;

const log = createChildLogger("permission");

// Exported so the inline-closure deletion assertion (negative-space
// delegation test) does not give false positives — see
// canusertool-decisions.test.ts.
export function allow(toolInput: Record<string, unknown>): Extract<PermissionResult, { behavior: "allow" }> {
  return { behavior: "allow" as const, updatedInput: toolInput };
}

// Bash pre-gate blocklist. Applied BEFORE the review-gate under the
// untrusted-user threat model introduced by the cc-soleur-go runner
// (Stage 2.11 of plan 2026-04-23-feat-cc-route-via-soleur-go-plan.md).
// The plugin surface brings `Bash` into scope; this regex catches the
// high-severity foot-guns callers have used to pivot into network or
// privilege escalation — curl/wget/nc pipelines, shell-interpreter
// re-entry, eval-style evaluation, base64-decoded payloads, Linux
// /dev/tcp back-channels, and sudo. A match denies outright; no user
// gate is offered, because legitimate workflow prompts never need these.
//
// Word-boundary anchors (`\b`) keep false positives down (e.g., a file
// named `evalent.ts` or a command mentioning "sudoku" should not match).
// Case-insensitive because shell commands are.
//
// Interpreter-flag arms (`node|python|python3|ruby|perl|deno|bun -e/-c`,
// `deno eval`) catch the same payload-execution surface as `sh -c` but
// via language interpreters that the soleur plugin sometimes legitimately
// invokes (`node script.ts`, `python -m pytest`). Plain interpreter
// invocations remain allowed; only the inline-eval flags `-e`/`-c` (and
// `deno eval`) are blocked outright. A previously-granted `node` or
// `python` batch grant cannot launder these.
export const BLOCKED_BASH_PATTERNS =
  /\b(?:curl|wget|ncat|nc|eval|sudo)\b|(?:sh|bash|node|python|python3|ruby|perl|deno|bun)\s+-(?:e|c)\b|deno\s+eval\b|base64\s+-d|\/dev\/tcp/i;

export function isBashCommandBlocked(command: string): boolean {
  if (typeof command !== "string" || command.length === 0) return false;
  return BLOCKED_BASH_PATTERNS.test(command);
}

// Safe-Bash allowlist regex grammar + `isBashCommandSafe` live in
// `./safe-bash.ts`. Re-exported here so existing downstream consumers
// keep working without an import-path churn. The near-miss telemetry
// WeakMap stays in THIS file because it is keyed by `CanUseToolContext`,
// which is declared below — moving it out would force a cyclic import.
import {
  isBashCommandSafe,
  SAFE_BASH_PATTERNS,
  SAFE_BASH_NEAR_MISS_PREFIX,
  firstRejectedGitFlag,
} from "./safe-bash";
export { isBashCommandSafe, SAFE_BASH_PATTERNS };

// Per-(canUseTool ctx) dedupe + budget for near-miss telemetry. Keyed
// via WeakMap so the state is GC'd when the conversation ends. Caps
// emitted events per-ctx at NEAR_MISS_PER_CTX_BUDGET to bound Sentry
// flood under prompt-injected loops emitting unique near-miss tokens
// (plan §R3). leadingToken is sliced to NEAR_MISS_LEADING_TOKEN_MAX
// chars to bound PII surface in glued-no-space commands.
const NEAR_MISS_PER_CTX_BUDGET = 32;
const NEAR_MISS_LEADING_TOKEN_MAX = 32;
type NearMissState = { seen: Set<string>; emitted: number };
const NEAR_MISS_STATE = new WeakMap<CanUseToolContext, NearMissState>();
// #9600 — separate dedupe + budget for the git-flag fall-through event (same cap, own key space).
const GIT_FALL_STATE = new WeakMap<CanUseToolContext, NearMissState>();

// Safe UX-flow tools surfaced by the soleur plugin that carry no path
// args and no command execution. Kept separate from `SAFE_TOOLS` in
// `tool-path-checker.ts` so the existing `canusertool-decisions`
// negative-space tests remain stable.
export const SOLEUR_GO_SAFE_UX_TOOLS: ReadonlySet<string> = new Set<string>([
  "ExitPlanMode",
]);

/** A compare-and-set precondition for a conversation-status write: the current status must be one of these. */
export interface StatusGuard {
  onlyIfStatusIn: ReadonlyArray<"active" | "waiting_for_user">;
}

/**
 * Stateful collaborators the callback depends on. Pure helpers
 * (tool-tier, path checks, review-gate parsing) are imported directly
 * at the top of this module — not injected — because they carry no
 * session state and their unit tests live in their own modules.
 */
export interface CanUseToolDeps {
  abortableReviewGate: (
    session: AgentSession,
    gateId: string,
    signal: AbortSignal,
    timeoutMs: number | undefined,
    options: string[],
    /**
     * P1 — gate kind. The first-run disclosure HOLD passes
     * `"autonomous_disclosure"` so the cc-dispatcher registers the gate under
     * that kind; the matching `autonomous_disclosure_response` is then the ONLY
     * frame that can release it. Omitted/`"review"` for every normal gate. A
     * cross-kind response frame is a no-op (see `resolveCcBashGate`).
     */
    gateKind?: "review" | "autonomous_disclosure",
  ) => Promise<string>;
  /**
   * feat-bash-autonomous-default-on — defense-in-depth consent re-check. The
   * disclosure-hold path calls this AFTER the gate resolves "proceed" to verify
   * the per-workspace ack was actually persisted before `allow()`. If the ack
   * is still null (e.g. a `review_gate_response` somehow released the gate
   * without writing the ack, or a transient ack-write fault), the command is
   * re-held/denied rather than allowed. Resolves the ISO ack timestamp or null.
   * Optional: when unwired (legacy runner / tests that don't exercise the hold)
   * the disclosure path is unreachable anyway (`bashAutonomous` false).
   */
  verifyAutonomousAck?: () => Promise<string | null>;
  /**
   * P1 — stale in-session ack snapshot fix. `autonomousAckAt` is frozen at
   * cold-start. After the owner acks the disclosure mid-dispatch, nothing
   * mutates that frozen value, so command #2 in the SAME conversation would
   * re-hold. When wired, this getter returns the LIVE in-session ack posture
   * (epoch ms | null) — flipped to non-null by the ws-handler on a successful
   * ack-release. The Bash branch consults this BEFORE the snapshot so a
   * post-ack command is friction-free. Unwired ⇒ falls back to the snapshot.
   */
  resolveAckPosture?: () => number | null;
  sendToClient: (userId: string, payload: WSMessage) => boolean;
  // #6802 (M4): returns whether the notification was delivered on at least one
  // channel. permission-callback's 3 call sites are fire-and-forget (they
  // dispatch tool/review_gate payloads, out of the statutory must-not-fail
  // fallback class) and ignore the return — but the injected-dependency type
  // wraps in Promise, so tsc rejects a `Promise<void>` slot for the widened fn.
  notifyOfflineUser: (
    userId: string,
    payload: NotificationPayload,
  ) => Promise<boolean>;
  updateConversationStatus: (
    conversationId: string,
    status: string,
    /**
     * Optional compare-and-set (#11303 / ADR-305): write `status` only when the row's CURRENT status is in this set,
     * so a late gate write can never overwrite a terminal state (`completed` / `failed`). A 0-rows outcome is the
     * success case, not a failure. Omitted = the unconditional write every other call site uses.
     */
    guard?: StatusGuard,
  ) => Promise<void>;
  /**
   * Optional per-(userId, conversationId) Bash command-prefix
   * batched-approval cache (#2921). When wired, the Bash review-gate
   * checks the cache BEFORE issuing a gate (cache hit → auto-approve)
   * and offers `Approve all <prefix>` as a third option that calls
   * `cache.grant(prefix)` on selection. Legacy runner does NOT wire
   * this — preserves the 2-option Bash gate for trusted-prompt domain
   * leaders.
   */
  bashApprovalCache?: BashApprovalCache;
  /**
   * Issue B part 2 — per-workspace "autonomous / trusted" toggle. When true,
   * the Bash branch auto-approves every NON-BLOCKED command (skips the
   * review-gate). `isBashCommandBlocked` stays AUTHORITATIVE even under
   * autonomy: the toggle bypasses ONLY the review-gate, NEVER the blocklist
   * (sudo/curl/wget/nc/sh -c/eval/base64 -d//dev/tcp). Off (undefined/false)
   * preserves the existing review-gate behavior. Threaded from cc-dispatcher
   * via `resolveBashAutonomous` (fail-closed false), analogous to
   * `bashApprovalCache`. Default-deny: a missing dep is non-autonomous.
   */
  bashAutonomous?: boolean;
  /**
   * feat-bash-autonomous-default-on — per-workspace first-run consent ack
   * timestamp (epoch ms) or `null`/`undefined` = NOT yet acked. Resolved by
   * `resolveAutonomousAck` (fail-closed null = HOLD). When `bashAutonomous` is
   * true but this is null AND the caller is the workspace owner, the FIRST
   * non-blocked Bash command is HELD behind a one-time disclosure ack instead
   * of auto-running. After the owner acks (the held gate resolves) the command
   * proceeds and all subsequent auto-runs are friction-free.
   */
  autonomousAckAt?: number | null;
  /**
   * feat-bash-autonomous-default-on — whether the caller owns the active
   * workspace. The soft-gate disclosure ack is an ownership-grade decision
   * (mirrors 097's owner-only write). A non-owner hitting the first auto-run on
   * an un-acked workspace falls through to the review-gate (treated as
   * not-autonomous) rather than being shown an ack button they cannot use.
   */
  isOwner?: boolean;
  /**
   * #9556 — whether the dispatching workspace had a connected repo when the
   * dispatch resolved it (`repoUrl !== null` in cc-dispatcher — the SAME read
   * every dispatch already performs, so zero added DB reads). The closure-local
   * `deny()` wrapper below stamps it onto every support escalation record so
   * the route's `support_handoff` frame carries it and the rendered copy can
   * degrade honestly for repo-less users. Optional: dep-less contexts (unit
   * tests, any future runner that builds deps without the field) leave it
   * unwired — the record stores `undefined`, the emitted frame omits the
   * field, and the copy falls back to the legacy caveat arm. `undefined` also
   * occurs on a WIRED dep whose dispatch-time read resolved degraded (a
   * transient blip, not an honest "no repo" — see cc-dispatcher), so in
   * production the flag is {true, false, undefined}, not a bare boolean.
   * (The legacy `agent-runner.ts` construction is NOT such a producer: it
   * hard-pins `command_center` and never sets `persona`, so it cannot reach
   * a support deny at all.)
   */
  repoConnected?: boolean;
  /**
   * #9776 / ADR-284 — the hosted must-ask lane's protected-branch resolver (union of the API default branch, the
   * local origin/HEAD and main/master; memoised per session record). Awaited only after a force, delete or mirror
   * push with a named destination is found. Unwired (legacy runner, tests) the lane fails toward ask: every such
   * push asks.
   */
  resolveProtectedBranches?: () => Promise<ProtectedBranches>;
  /**
   * #9776 — `owner/name` of the connected repo, from `parseConnectedRepo(repoUrl)` at dispatch. `ctx.repoOwner` /
   * `ctx.repoName` are empty strings on the cc path, so the lane's telemetry reads this instead. Pino only.
   */
  connectedRepoSlug?: string;
  /**
   * #4672 — the durable approval flow for the slice-1 gated tools (`APPROVAL_REQUIRED_TOOLS`). When present, the flag seam
   * it carries is read once per gate; off (or unreadable) falls through to the in-memory review card, which only the
   * workspace Owner may answer for an approval-required tool (#12597; its `viewerRole` is that check). ABSENT is a wiring
   * defect for those tools: they are denied with the static unavailable text and reported, never carded (ADR-309 addendum).
   * Exempt gated tools keep the card either way. Never wired to a module that can decide an approval (the agent shares
   * this process): see approval/decide.ts.
   */
  approval?: ApprovalGateDeps;
  /**
   * Set only by the cc dispatcher (ADR-309 addendum). When true, an `APPROVAL_REQUIRED_TOOLS` member that the approval
   * flow gave no verdict for (the `approval` dependency is absent, the flag is off, or the flag read failed) is DENIED
   * with the static unavailable text instead of falling through to the in-memory review card. Unset (the legacy runner and
   * every existing fixture), such a tool reaches the in-memory card only after the Owner check passes; a member, a failed
   * role read or an absent `approval` is the same static deny (#12597). See the ADR-309 Addendum.
   */
  approvalFailClosed?: boolean;
}

export interface CanUseToolContext {
  userId: string;
  conversationId: string;
  leaderId: string | undefined;
  workspacePath: string;
  /** Registered platform tool names (full `mcp__soleur_platform__*`). Allowlist. */
  platformToolNames: readonly string[];
  /** Plugin MCP server names from plugin.json. Allowlist for `mcp__plugin_soleur_<server>__*`. */
  pluginMcpServerNames: readonly string[];
  repoOwner: string;
  repoName: string;
  session: AgentSession;
  controllerSignal: AbortSignal;
  /**
   * Dispatch persona (feat-wire-concierge-support-chat, ADR-113). `"support"`
   * scopes the Skill surface to `SUPPORT_SKILL_ALLOWLIST` (default-deny). Undefined
   * = the Command Center default (every Skill flows through `isSafeTool`). This is
   * defense-in-depth for a model that emits a non-loaded skill despite the SDK
   * `Options.skills` filter; the deny returns a user-relayable message (NOT a
   * silent removal — ADR-070 reconciliation). Accepts the full `Persona` union
   * ("command_center" | "support"); only `"support"` scopes the Skill surface.
   */
  persona?: Persona;
  /**
   * #11303 — an explicit flag (never inferred from the prompt) for a session with no human to answer a card: the
   * auto-sync seam (`auto-sync-trigger.ts`) sets it. A gated platform tool is denied immediately with a static
   * message: no card, no `waiting_for_user` write, no offline notification.
   */
  nonInteractive?: boolean;
  /**
   * #12585 — the session's live egress-forwarder handle, as a liveness probe (cc-dispatcher passes
   * `isEgressForwarderLive(conversationId, token)`). Present ONLY when a forwarder was spawned for this Query: it is the
   * same expression that feeds `buildAgentEnv`'s `egressProxy`, never the grant boolean (CTO F1). Absent => every
   * `SandboxNetworkAccess` request is denied `not-entitled`. The legacy runner and the support persona never pass it.
   */
  sandboxNetworkEgress?: { isLive: () => boolean };
  /**
   * #11637 PR-3b2 Phase 6 (AC-B2, AC-L4; CTO fork 3): present ONLY when the session's broker chain went live. `isLive`
   * probes the chain per request (`isEgressChainLive`), `injectHosts` is the seam's exact allow set and `noProxy` the
   * session's one per-session value (Guard 6 row 4). Absent (flag off, or no chain) the decision is today's deny-only one.
   */
  sandboxNetworkBroker?: { isLive: () => boolean; injectHosts: readonly string[]; noProxy: string };
  /** #12585 — the web-egress GRANT, for the Sentry `granted` tag and the deny copy only; never a decision input (CTO T13). */
  webEgressGranted?: boolean;
  /** #12585 (CTO R1) — live probe: did a toggle-off revoke this session's grant? Revoked reports granted=false (copy and
   *  tag only, never the decision), so turning web access off neither pages the degraded alert nor says "isn't working". */
  webEgressRevoked?: () => boolean;
  deps: CanUseToolDeps;
}

/**
 * #12585 — denied SandboxNetworkAccess requests log pino warn lines; the Sentry mirror is deduplicated per Query
 * (closure state of one createCanUseTool instance, CTO T20) on (reason, matchedEntry). Two row shapes reach Better Stack:
 * the first per key comes from warnSilentFallback (root logger, `err: null`), repeats from this module's child logger.
 * Pino is capped per key (CTO R3): the first SANDBOX_NETWORK_LOG_CAP rows, then one row per 100 repeats carrying an
 * `occurrences` count (the alert threshold is `> 0`, so the cap cannot hide a page). The expected ungranted
 * not-entitled / egress-not-running deny is pino-only, no Sentry (CTO R2). No field carries the requested host, the
 * tool input or the user (CLO ruling 3): `matchedEntry` is a NO_PROXY list literal.
 */
const SANDBOX_NETWORK_DENIED = {
  feature: "cc-permissions",
  op: "sandbox-network-denied",
  message: "sandboxed network request denied",
} as const;
const SANDBOX_NETWORK_LOG_CAP = 20;
function createSandboxNetworkDenyReporter(): (
  reason: SandboxNetworkReason,
  matchedEntry: string | undefined,
  granted: boolean,
  subagent: boolean,
) => void {
  const counts = new Map<string, number>();
  return (reason, matchedEntry, granted, subagent) => {
    const key = `${reason}\u0000${matchedEntry ?? ""}`;
    const n = (counts.get(key) ?? 0) + 1;
    counts.set(key, n);
    const extra = { reason, granted, matchedEntry, subagent };
    const expected = !granted && (reason === "not-entitled" || reason === "egress-not-running");
    if (n > 1 || expected) {
      if (n > SANDBOX_NETWORK_LOG_CAP && n % 100 !== 0) return;
      const { feature, op, message } = SANDBOX_NETWORK_DENIED;
      const fields = n > SANDBOX_NETWORK_LOG_CAP ? { ...extra, occurrences: n } : extra;
      log.warn({ feature, op, ...fields }, message);
      return;
    }
    // warnSilentFallback writes the same pino warn line itself, then the Sentry warning.
    warnSilentFallback(null, { ...SANDBOX_NETWORK_DENIED, tags: { reason, granted: granted ? "true" : "false" }, extra });
  };
}

// Wording shared by every Bash deny the agent reads: the command did NOT run, and a retry or a respelling is the
// evasion the must-ask lane exists to stop (same wording as destroy-ask-lane's NO_RETRY).
const BASH_NOT_RUN_NO_RETRY =
  "The command was NOT run. Do not retry it and do not rephrase or respell it to get around the check. Tell the user what you were trying to do and ask how they want to proceed.";
const BASH_GATE_EXPIRED_MESSAGE = `The approval request for this Bash command expired without an answer. ${BASH_NOT_RUN_NO_RETRY}`;
const BASH_REJECTED_MESSAGE = `User rejected the Bash command. ${BASH_NOT_RUN_NO_RETRY}`;
// #11303 — the gated platform-tool deny texts: static (no tool input), plain "was not performed" wording, and an explicit
// no-retry instruction so the agent does not loop around the gate.
const PLATFORM_GATE_EXPIRED_MESSAGE =
  "The approval request expired before it was answered, so the action was not performed. Do not retry unless the user asks. Tell the user the action was not performed and ask how they want to proceed.";
const PLATFORM_GATE_REJECTED_MESSAGE =
  "User rejected the action. Do not retry unless the user asks. Tell the user the action was not performed and ask how they want to proceed.";
const PLATFORM_GATE_NON_INTERACTIVE_MESSAGE =
  "This action needs interactive approval and is not available in background sync. Do not retry.";
// Gated platform cards and Bash cards share ONE pending counter; past this many open cards (plus the slots reserved by
// approval requests that have no card yet, #12657) a further gated platform call is denied with APPROVAL_SESSION_FULL_DENY
// rather than stacking another card in front of the user.
const MAX_PENDING_GATES = 5;
const AUTONOMOUS_NOTICE_EXPIRED_MESSAGE =
  "The autonomous-mode notice was not answered, so this command was held and NOT run. Ask the user to open the notice and choose, then retry once.";

type GateClass = "bash" | "platform";
// Sentry op labels per gate class: each op has its own static message (never the shared default).
const GATE_STATUS_OPS = {
  bash: {
    hold: { op: "bash-gate-status-hold", message: "Bash gate: failed to mark the conversation waiting_for_user" },
    restore: { op: "bash-gate-status-restore", message: "Bash gate: failed to restore the conversation to active" },
  },
  platform: {
    hold: { op: "platform-gate-status-hold", message: "Platform tool gate: failed to mark the conversation waiting_for_user" },
    restore: { op: "platform-gate-status-restore", message: "Platform tool gate: failed to restore the conversation to active" },
  },
} as const satisfies Record<GateClass, Record<"hold" | "restore", { op: string; message: string }>>;
/**
 * The Sentry `op` the agent-runner status writer tags a guarded gate write with. Distinct ops so one Sentry dedup window
 * never hides the other half of the lifecycle: the hold is the write TO `waiting_for_user`, the restore is the write back.
 */
export function gateStatusWriteOp(status: string): "updateConversationStatusGateHold" | "updateConversationStatusGateRestore" {
  return status === "waiting_for_user" ? "updateConversationStatusGateHold" : "updateConversationStatusGateRestore";
}
// Hold: never revive a terminal row. Restore: waiting_for_user -> active ONLY (never overwrite completed/failed/other).
const HOLD_GUARD: StatusGuard = { onlyIfStatusIn: ["active", "waiting_for_user"] };
const RESTORE_GUARD: StatusGuard = { onlyIfStatusIn: ["waiting_for_user"] };

/**
 * #12597 (extends #12197 D1): the legacy card's Owner check, for every approval-required tool, may not hold a turn: it ends
 * at a deadline or on an abort (both throw). The deadline's Error carries `code: "role_read_timeout"`, so its Sentry report
 * (describeError ships `code`) tells a timeout from a failed read.
 */
export const OWNER_ROLE_READ_DEADLINE_MS = 5_000;
function readRoleBounded(
  read: () => Promise<"owner" | "member">,
  signals: (AbortSignal | undefined)[],
  ms: number = OWNER_ROLE_READ_DEADLINE_MS,
): Promise<"owner" | "member"> {
  return new Promise((resolve, reject) => {
    const live = signals.filter((x): x is AbortSignal => x !== undefined);
    const cleanup = () => {
      clearTimeout(timer);
      for (const x of live) x.removeEventListener("abort", onAbort);
    };
    const onAbort = () => {
      cleanup();
      reject(new Error("viewer role read aborted"));
    };
    const timer = setTimeout(() => {
      cleanup();
      reject(Object.assign(new Error("viewer role read timed out"), { code: "role_read_timeout" }));
    }, ms);
    for (const x of live) {
      if (x.aborted) return onAbort();
      x.addEventListener("abort", onAbort, { once: true });
    }
    read().then(
      (r) => {
        cleanup();
        resolve(r);
      },
      (err: unknown) => {
        cleanup();
        reject(err);
      },
    );
  });
}

export function createCanUseTool(ctx: CanUseToolContext): CanUseTool {
  const { deps } = ctx;
  // #9600 — one budgeted reporter per session for the `.git` file-tool deny below.
  const reportGitCarrierDeny = createGitCarrierDenyReporter();
  const reportSandboxNetworkDeny = createSandboxNetworkDenyReporter();
  // A throwing egress probe is mirrored once per Query per probe: a curl loop must not send one error per connection.
  const probeErrorsReported = new Set<string>();
  const reportProbeError = (err: unknown, op: string) => {
    if (probeErrorsReported.has(op)) return;
    probeErrorsReported.add(op);
    reportSilentFallback(err, { feature: "cc-permissions", op });
  };
  // #9556 — one injection point for the deny→handoff flag: every support deny
  // path THAT ESCALATES calls `deny(`, which stamps the dispatch-resolved
  // repo-connected state onto the escalation record. (The deliberately
  // NON-escalating support denies below — `AskUserQuestion`,
  // `TodoWrite`/`ExitPlanMode` and the other UX-signal belts — bypass `deny(`;
  // recording an escalation for them would emit a spurious support_handoff
  // frame, the very thing their "no interactive surface" comments forbid.)
  // This mirrors denySupport's own contract ("every present and future
  // ESCALATING support deny path gets record + telemetry for free") one level
  // up — a future deny site that calls `deny(` cannot forget the field.
  // The spread order makes deps.repoConnected authoritative even if a call site
  // passed its own; an unwired dep records `undefined` (the frame then omits
  // the field → legacy copy arm).
  const deny = (
    opts: Parameters<typeof denySupport>[0],
  ): ReturnType<typeof denySupport> =>
    denySupport({ ...opts, repoConnected: deps.repoConnected });
  // #10054 — the hold/await/restore lifecycle of every user-facing Bash gate (review card, first-run disclosure,
  // existing-workspace opt-out) lives HERE so a future gate cannot forget a half of it. These gates were dead code
  // until the SDK began calling canUseTool for sandboxed Bash. Guarantees:
  //   - a gate expiry/abort (abortableReviewGate rejects ONLY on timeout or abort) resolves to null => the caller
  //     DENIES; it never throws out of canUseTool and never allows;
  //   - the conversation status flips to waiting_for_user on the FIRST pending gate and back to active only when
  //     the LAST one resolves (parallel Bash calls stack cards; the first answer must not mark the turn active
  //     while another card is still waiting);
  //   - a status write that fails is mirrored to Sentry and never replaces the verdict.
  let pendingGates = 0;
  // #12657: slots taken by approval calls that passed the cap and are creating their request, before their card is held. A
  // separate counter on purpose: `pendingGates` decides the first and last status write, which a reservation must not move.
  // Each call moves its own slot from here to `pendingGates` in one step (see `releaseSlot` in the gated branch).
  let reservedGates = 0;
  const openGates = () => pendingGates + reservedGates;
  // #11303 — the platform-tool gate reuses this helper (one lifecycle path, shared pending counter). `gateClass` only
  // selects the Sentry op labels (`GATE_STATUS_OPS`); the status policy is the same for both classes (ADR-305):
  //   - the hold write is a compare-and-set (active|waiting_for_user -> waiting_for_user) so it can never revive a
  //     terminal row;
  //   - the restore runs only when the LAST pending gate resolves AND the session controller was not aborted, and it is a
  //     compare-and-set (waiting_for_user -> active only). On abort the restore does not write: a disconnect or Stop
  //     while a card is pending leaves the row `waiting_for_user`, which is resumable and which the 2-hour sweep
  //     completes. The abort branch of startAgentSession finalizes from `active` only by design (#3463), so it never
  //     overwrites that row;
  //   - an answer that arrives with the session already aborted (or aborted during the awaited restore write) is NOT
  //     honoured: the helper returns null, so every caller denies and none can reach `allow(...)` after an abort.
  const holdForUser = async (
    gateId: string,
    signal: AbortSignal,
    gateOptions: string[],
    holdOptions: { kind?: "autonomous_disclosure"; gateClass?: GateClass; wait?: () => Promise<string> } = {},
  ): Promise<string | null> => {
    const { kind, gateClass = "bash", wait } = holdOptions;
    const ops = GATE_STATUS_OPS[gateClass];
    const first = pendingGates++ === 0;
    // Register the gate BEFORE the status write so a fast Approve is never "not found" and an abort during a slow write is
    // observed. A rejection (timeout/abort only; review-gate.ts) becomes null here, so nothing can reject unobserved while
    // the write is awaited, and the caller DENIES; it never throws out of canUseTool and never allows.
    // #4672: the durable approval flow supplies its own verdict source (`wait`) and reuses everything else here; every
    // other caller passes none and gets the review-gate promise exactly as before.
    const verdict: Promise<string | null> = (async () =>
      wait
        ? await wait()
        : kind
          ? await deps.abortableReviewGate(ctx.session, gateId, signal, undefined, gateOptions, kind)
          : await deps.abortableReviewGate(ctx.session, gateId, signal, undefined, gateOptions))().catch(() => null);
    let selection: string | null = null;
    try {
      if (first) {
        try {
          await deps.updateConversationStatus(ctx.conversationId, "waiting_for_user", HOLD_GUARD);
        } catch (err) {
          warnSilentFallback(err, { feature: "cc-permissions", ...ops.hold });
        }
      }
      selection = await verdict;
    } finally {
      pendingGates -= 1;
      if (pendingGates === 0 && !ctx.controllerSignal.aborted) {
        try {
          await deps.updateConversationStatus(ctx.conversationId, "active", RESTORE_GUARD);
        } catch (err) {
          warnSilentFallback(err, { feature: "cc-permissions", ...ops.restore });
        }
      }
    }
    // Checked AFTER the restore write has settled, so an abort that lands while that write is awaited still denies.
    if (selection !== null && (signal?.aborted || ctx.controllerSignal.aborted)) return null;
    return selection;
  };
  // One expiry/abort deny for both gate classes. The Bash class stays at info (an expired Bash card is routine). The
  // platform class logs at warn ON PURPOSE: warn is the level that reaches Better Stack, and a gated write that was
  // neither approved nor rejected is the one signal an operator has that a card went unanswered.
  const gateExpiredDeny = (
    gateClass: GateClass,
    toolName: string,
    reason: string,
    message: string,
    fields: Record<string, unknown> = {},
  ): PermissionResult => {
    if (gateClass === "platform") {
      const aborted = reason === "aborted";
      log.warn(
        {
          sec: true,
          tool: toolName,
          tier: "gated",
          decision: aborted ? "platform-gate-aborted" : "platform-gate-expired",
          reason,
          repo: `${ctx.repoOwner}/${ctx.repoName}`,
          conversationId: ctx.conversationId,
          ...fields,
        },
        aborted
          ? "Platform tool gate aborted before an answer; denied"
          : "Platform tool gate expired without an answer; denied",
      );
      logPermissionDecision("canUseTool-platform-gated", toolName, "deny", aborted ? "gate aborted" : "gate expired");
    } else {
      log.info(
        { sec: true, tool: toolName, decision: "bash-gate-expired", reason, repo: `${ctx.repoOwner}/${ctx.repoName}` },
        "Bash gate expired without an answer; denied",
      );
      logPermissionDecision("canUseTool-bash", toolName, "deny", reason);
    }
    return { behavior: "deny" as const, message };
  };
  return async (toolName, toolInput, options): Promise<PermissionResult> => {
    const subagentCtx = options.agentID ? ` [subagent=${options.agentID}]` : "";

    // #12585 — the SDK's host-side sandbox proxy asks for every host a sandboxed command dials. FIRST branch, exact name,
    // every persona and subagent, never falls through (a later safe-set or MCP-prefix branch must not shadow it). Deny-all
    // by measurement (see server/sandbox-network-access.ts); the deny names its reason instead of "Tool not permitted".
    if (toolName === SANDBOX_NETWORK_ACCESS_TOOL) {
      let egress: { live: boolean } | undefined;
      if (ctx.sandboxNetworkEgress) {
        let live = false;
        try {
          live = ctx.sandboxNetworkEgress.isLive() === true;
        } catch (err) {
          live = false; // a throwing probe counts as not-live (CTO T4)
          reportProbeError(err, "sandbox-network-live-probe");
        }
        egress = { live };
      }
      // #11637 PR-3b2: the one allow, after the four existing denies, exact inject host on a live chain only.
      // The session's NO_PROXY rides with the broker handle it came from, so no non-null assertion is needed below.
      let broker: { live: boolean; injectHosts: readonly string[]; noProxy: string } | undefined;
      if (ctx.sandboxNetworkBroker) {
        let brokerLive = false;
        try {
          brokerLive = ctx.sandboxNetworkBroker.isLive() === true;
        } catch (err) {
          reportProbeError(err, "sandbox-network-broker-probe");
        }
        broker = { live: brokerLive, injectHosts: ctx.sandboxNetworkBroker.injectHosts, noProxy: ctx.sandboxNetworkBroker.noProxy };
      }
      const decision = broker
        ? decideSandboxNetworkAccess(toolInput, egress, broker.noProxy, { live: broker.live, injectHosts: broker.injectHosts })
        : decideSandboxNetworkAccess(toolInput, egress);
      if (decision.behavior === "allow") {
        logPermissionDecision("canUseTool-sandbox-network", toolName, "allow", decision.reason);
        return { behavior: "allow" as const, updatedInput: toolInput };
      }
      let revoked = false;
      try {
        revoked = ctx.webEgressRevoked?.() === true;
      } catch (err) {
        reportProbeError(err, "sandbox-network-revoked-probe");
      }
      const granted = ctx.webEgressGranted === true && !revoked;
      reportSandboxNetworkDeny(decision.reason, decision.matchedEntry, granted, Boolean(options.agentID));
      logPermissionDecision("canUseTool-sandbox-network", toolName, "deny", decision.reason);
      return { behavior: "deny" as const, message: sandboxNetworkDenyMessage(decision.reason, granted, revoked) };
    }

    // Defense-in-depth: catch any file tool that bypasses PreToolUse hooks.
    // Hooks are the primary enforcement (layer 1); this is layer 2. See #891.
    if (isFileTool(toolName)) {
      // Support persona (#9539): write-class file tools are schema-removed via
      // SUPPORT_EXTRA_DISALLOWED_TOOLS; a model emitting one anyway is an
      // engineering attempt — deny + record rather than letting the sandbox
      // reject the write AFTER a `diff`/`notebook_edit` frame already went to
      // the WS sink. Read-class file tools flow through containment below.
      if (ctx.persona === "support" && SUPPORT_WRITE_FILE_TOOLS.has(toolName)) {
        return deny({
          conversationId: ctx.conversationId,
          toolName,
          source: "tool",
          message: `This chat is read-only app help — I can't edit or write files. For engineering work, ${SUPPORT_AGENT_SESSION_HINT}.`,
        });
      }
      const filePath = extractToolPath(toolInput);
      const allowProviderReads = ctx.persona !== "support" && READ_ONLY_PROVIDER_TOOLS.has(toolName);
      const pathEscapes = pathFieldsEscape(
        toolInput,
        (p) =>
          isPathInWorkspace(p, ctx.workspacePath) ||
          (allowProviderReads &&
            isReadOnlyProviderPath(toolName, p, getProvidersPath())),
      );
      const patternEscapes = !pathEscapes && patternEscapesWorkspace(toolName, toolInput);
      if (pathEscapes || patternEscapes) {
        if (ctx.persona === "support") {
          return deny({
            conversationId: ctx.conversationId,
            toolName,
            source: "tool",
            message: `This chat is read-only app help — that path is outside my reach. For engineering work, ${SUPPORT_AGENT_SESSION_HINT}.`,
            detail: "outside workspace",
          });
        }
        logPermissionDecision(
          "canUseTool-file-tool",
          toolName,
          "deny",
          patternEscapes ? "glob pattern outside workspace" : "outside workspace",
        );
        return {
          behavior: "deny" as const,
          message: `Access denied: outside workspace${subagentCtx}. ${patternEscapes ? PATTERN_HINT : UNRESOLVED_PATH_HINT}`,
        };
      }
      if (
        !filePath &&
        (UNVERIFIED_PARAM_TOOLS as readonly string[]).includes(toolName) &&
        Object.keys(toolInput).length > 0
      ) {
        log.warn(
          { sec: true, toolName, inputKeys: Object.keys(toolInput) },
          "Tool invoked without recognized path parameter; SDK may have changed parameter names (see #891)",
        );
      }
      // #9600 — layer 2 of the `.git` carrier guard (layer 1 is the PreToolUse sandbox hook). A write into any
      // `.git` path plants a repo-local config that the auto-approved git reads would execute. The deny
      // message is plain; the agent can still reach `git config` through Bash, which takes the review card.
      const carrierMatch = gitCarrierMatch(toolName, toolInput, ctx.workspacePath);
      if (carrierMatch) {
        logPermissionDecision("canUseTool-file-tool", toolName, "deny", "git-carrier-path");
        reportGitCarrierDeny(toolName, "canUseTool", carrierMatch);
        return { behavior: "deny" as const, message: `${GIT_CARRIER_DENY_MESSAGE}${subagentCtx}` };
      }
      logPermissionDecision("canUseTool-file-tool", toolName, "allow");
      return allow(toolInput);
    }

    // Review gates: intercept AskUserQuestion
    if (toolName === "AskUserQuestion") {
      // Support persona (#9539): the gate below emits `review_gate` over
      // `deps.sendToClient` — the WS sink — which a support-panel user can
      // never answer (the SSE turn dies at the route cap while the gate
      // stalls for REVIEW_GATE_TIMEOUT_MS, then auto-allows with a
      // synthesized selection). Schema removal (`SUPPORT_EXTRA_DISALLOWED_
      // TOOLS`) is the primary lever; this belt covers a model emitting a
      // removed tool. NO escalation record — a clarifying question is not an
      // engineering attempt.
      if (ctx.persona === "support") {
        log.info(
          {
            sec: true,
            tool: toolName,
            decision: "deny-support-question",
            conversationId: ctx.conversationId,
          },
          "Support persona denied an interactive question (no gate surface)",
        );
        logPermissionDecision(
          "canUseTool-support-question",
          toolName,
          "deny",
          "no interactive surface",
        );
        return {
          behavior: "deny" as const,
          message:
            "This chat can't render interactive questions — ask the user directly in your reply text.",
        };
      }
      const gateId = randomUUID();
      const gate = extractReviewGateInput(toolInput);

      if (gate.isNewSchema) {
        const questions = toolInput.questions as unknown[];
        if (Array.isArray(questions) && questions.length > 1) {
          log.warn(
            { questionCount: questions.length },
            "AskUserQuestion received multiple questions; only the first is surfaced",
          );
        }
      }

      // Parse step progress from header (e.g., "Step 2 of 6: Configure DNS")
      const stepMatch = gate.header?.match(/^Step (\d+) of (\d+): .+$/);
      const stepProgress = stepMatch
        ? { current: Number(stepMatch[1]), total: Number(stepMatch[2]) }
        : undefined;

      const gateDelivered = deps.sendToClient(ctx.userId, {
        type: "review_gate",
        gateId,
        question: gate.question,
        header: gate.header,
        options: gate.options,
        descriptions: Object.keys(gate.descriptions).length > 0
          ? gate.descriptions
          : undefined,
        stepProgress,
      });

      if (!gateDelivered) {
        deps.notifyOfflineUser(ctx.userId, {
          type: "review_gate",
          conversationId: ctx.conversationId,
          agentName: ctx.leaderId ?? "Agent",
          question: gate.question,
        }).catch((err) =>
          log.error({ userId: ctx.userId, err }, "Offline notification failed"),
        );
      }

      await deps.updateConversationStatus(ctx.conversationId, "waiting_for_user");

      const selection = await deps.abortableReviewGate(
        ctx.session,
        gateId,
        ctx.controllerSignal,
        undefined,
        gate.options,
      );

      await deps.updateConversationStatus(ctx.conversationId, "active");

      logPermissionDecision(
        "canUseTool-review-gate",
        toolName,
        "allow",
        selection,
      );
      return {
        behavior: "allow" as const,
        updatedInput: buildReviewGateResponse(toolInput, selection),
      };
    }

    // Support persona (#9539): TodoWrite / ExitPlanMode are schema-removed
    // (SUPPORT_EXTRA_DISALLOWED_TOOLS) AND filtered from `allowedTools` for
    // support dispatches — either reaching here means a model emitted a
    // removed tool AND slipped the auto-approve filter, which is exactly the
    // case the AskUserQuestion belt hedges. Deny WITHOUT an escalation
    // record (a UX signal is not an engineering attempt).
    if (
      ctx.persona === "support" &&
      (toolName === "TodoWrite" ||
        toolName === "ExitPlanMode" ||
        SOLEUR_GO_SAFE_UX_TOOLS.has(toolName))
    ) {
      log.info(
        {
          sec: true,
          tool: toolName,
          decision: "deny-support-question",
          conversationId: ctx.conversationId,
        },
        "Support persona denied a UX-signal tool (no interactive surface)",
      );
      logPermissionDecision(
        "canUseTool-support-question",
        toolName,
        "deny",
        "no interactive surface",
      );
      return {
        behavior: "deny" as const,
        message:
          "This chat can't render interactive prompts — answer in plain text instead.",
      };
    }

    // ExitPlanMode: plan-preview-acknowledgment tool surfaced by the
    // soleur plugin. No filesystem path, no command execution — purely
    // a UX signal that the planning phase is complete. Stage 2.11.
    if (toolName === "ExitPlanMode" || SOLEUR_GO_SAFE_UX_TOOLS.has(toolName)) {
      logPermissionDecision("canUseTool-soleur-go-ux", toolName, "allow");
      return allow(toolInput);
    }

    // Bash: NEVER auto-approve. Stage 2.11 of plan
    // 2026-04-23-feat-cc-route-via-soleur-go-plan.md. The soleur plugin
    // brings Bash into scope under an untrusted-user threat model. Two
    // layers apply in order:
    //   (1) BLOCKED_BASH_PATTERNS regex — reject high-severity patterns
    //       (curl|wget|nc|sh -c|eval|base64 -d|/dev/tcp|sudo) outright.
    //   (2) Review-gate with a command preview — user must explicitly
    //       Approve before the command runs.
    if (toolName === "Bash") {
      const command = toolInput.command;
      if (typeof command !== "string" || command.length === 0) {
        logPermissionDecision(
          "canUseTool-bash",
          toolName,
          "deny",
          "missing or empty command",
        );
        return {
          behavior: "deny" as const,
          message: "Bash invocation missing a command argument",
        };
      }
      if (isBashCommandBlocked(command)) {
        // Support persona: a blocklisted attempt is still a write attempt —
        // deny with the handoff message AND record the escalation so the
        // turn ends with the "Ask an agent" affordance rather than a bare
        // pattern-mismatch dead-end.
        if (ctx.persona === "support") {
          return deny({
            conversationId: ctx.conversationId,
            toolName,
            source: "bash",
            message: SUPPORT_BASH_DENY_MESSAGE,
            detail: "BLOCKED_BASH_PATTERNS match",
          });
        }
        log.info(
          {
            sec: true,
            tool: toolName,
            decision: "deny-blocked-pattern",
            repo: `${ctx.repoOwner}/${ctx.repoName}`,
          },
          "Bash command matched BLOCKED_BASH_PATTERNS — denied",
        );
        logPermissionDecision(
          "canUseTool-bash",
          toolName,
          "deny",
          "BLOCKED_BASH_PATTERNS match",
        );
        return {
          behavior: "deny" as const,
          message:
            "This Bash command matches a blocked pattern (curl/wget/nc/sh -c/eval/base64 -d/sudo or similar) and is not permitted.",
        };
      }

      // Safe-Bash allowlist (plan: 2026-04-29). Auto-approve read-only
      // file/git/cwd inspection commands BEFORE the cache and the
      // review-gate. Faster than a cache hit (regex vs. Map lookup is
      // wash, but no cache wear) and removes nuisance prompts for
      // `pwd`/`ls`/`cat`/`git status` etc. that were forcing modal
      // interrupts in Command Center. The blocklist already ran above,
      // so curl/wget/nc/sudo/etc. cannot reach this branch.
      if (isBashCommandSafe(command)) {
        log.info(
          {
            sec: true,
            tool: toolName,
            decision: "auto-approved-safe-bash",
            repo: `${ctx.repoOwner}/${ctx.repoName}`,
          },
          "Bash command auto-approved via safe-bash allowlist",
        );
        logPermissionDecision(
          "canUseTool-bash",
          toolName,
          "allow",
          "safe-bash-allowlist",
        );
        return allow(toolInput);
      }

      // Near-miss telemetry hook (#3252). Step 3.5 of the Bash-branch
      // ordering: AFTER the safe-bash allowlist missed, BEFORE the
      // batched-approval cache lookup. Placement is load-bearing —
      // earlier would emit on blocklist-denied commands (sudo/curl);
      // moving past the cache check would silence drift signal once a
      // batched grant short-circuits subsequent identical invocations.
      // PII + flood guards: leadingToken is sliced to ≤32 chars and
      // deduped per-ctx with a 32-event-per-ctx budget cap.
      const trimmedCmd = command.trim();
      if (SAFE_BASH_NEAR_MISS_PREFIX.test(trimmedCmd)) {
        const leadingToken = trimmedCmd
          .split(/\s+/)[0]
          .slice(0, NEAR_MISS_LEADING_TOKEN_MAX);
        let nearMissState = NEAR_MISS_STATE.get(ctx);
        if (!nearMissState) {
          nearMissState = { seen: new Set(), emitted: 0 };
          NEAR_MISS_STATE.set(ctx, nearMissState);
        }
        if (
          nearMissState.emitted < NEAR_MISS_PER_CTX_BUDGET &&
          !nearMissState.seen.has(leadingToken)
        ) {
          nearMissState.seen.add(leadingToken);
          nearMissState.emitted += 1;
          warnSilentFallback(null, {
            feature: "cc-permissions",
            op: "safe-bash-near-miss",
            extra: { leadingToken },
          });
        }
      }

      // #9600 — closed git-flag grammar fall-through telemetry. A `git log|diff|show` segment that missed
      // the allowlist because of a flag outside GIT_READ_FLAG reaches the review card (or, for the support
      // persona, a hard deny); one budgeted, deduped event per (verb, rejected flag) measures that UX cost
      // so the list is widened by evidence (with a real-git table row), never by guess. Every `&&`
      // segment is examined (a leading `cd repo &&` must not hide it), the reported flag is the first
      // dash-token the grammar actually rejects, and its name is validated so agent-controlled text
      // is bounded: `--flag=value` is cut at `=`, an attached short-flag value (`-Sneedle`) is cut to the flag
      // letter, and a name that is not a plain flag name (<= 31 chars of [A-Za-z0-9-]) is reported as `other`.
      // Own budget (not the near-miss one): a loop of unique git flags must not silence near-miss.
      for (const segment of trimmedCmd.split("&&")) {
        const gitFall = /^\s*git\s+(log|diff|show)(?=\s|$)([\s\S]{0,256})/.exec(segment);
        if (!gitFall) continue;
        // Examine only the git part of the segment (a pipe, `;`, redirect or substitution ends it) and drop
        // a token cut by the 256-char cap, so a shell word or half a flag is never reported as a flag.
        let tail = gitFall[2].split(/[|;&<>$`()\\\n\r]/)[0];
        if (tail === gitFall[2] && gitFall[2].length === 256) tail = tail.replace(/\S+$/, "");
        const rejected = firstRejectedGitFlag(tail);
        if (rejected === null) continue;
        const cut = /^-[^-]/.test(rejected) ? rejected.slice(0, 2) : rejected.split("=")[0];
        const flag = /^--?[A-Za-z][A-Za-z0-9-]{0,30}$/.test(cut) ? cut : "other";
        const key = `${gitFall[1]}:${flag}`;
        let state = GIT_FALL_STATE.get(ctx);
        if (!state) {
          state = { seen: new Set(), emitted: 0 };
          GIT_FALL_STATE.set(ctx, state);
        }
        if (state.emitted < NEAR_MISS_PER_CTX_BUDGET && !state.seen.has(key)) {
          state.seen.add(key);
          state.emitted += 1;
          warnSilentFallback(null, {
            feature: "cc-permissions",
            op: "safe-bash-git-flag-fallthrough",
            extra: { verb: gitFall[1], flag },
          });
        }
        break;
      }

      // Support persona (#9539): a non-safe Bash command on a support turn
      // must never reach any interactive gate — every path below emits over
      // `deps.sendToClient`, the WS sink a support-panel user cannot answer:
      // the review-gate (stalls REVIEW_GATE_TIMEOUT_MS while the SSE turn
      // dies at the route cap), the autonomous-disclosure hold (a consent ack
      // granted on the WRONG surface), and — on an acked autonomous
      // workspace — the silent auto-allow itself (the command would EXECUTE
      // inside the read-only sandbox, still inside the WS-emit blast radius
      // of `notifyOfflineUser` + `waiting_for_user` writes). Deny here,
      // record the escalation, and let the route render the handoff
      // affordance at turn end.
      if (ctx.persona === "support") {
        return deny({
          conversationId: ctx.conversationId,
          toolName,
          source: "bash",
          message: SUPPORT_BASH_DENY_MESSAGE,
        });
      }

      // #9776 / ADR-284 — HOSTED MUST-ASK LANE. One chokepoint, placed AFTER the
      // blocklist deny (curl x && git push -f origin main still denies), the safe-bash
      // allow (no ask row is safe-bash: corpus invariant) and the support-persona deny,
      // and BEFORE the autonomous bypass, the first-run disclosure hold, the existing-
      // workspace opt-out hold and the batched-approval cache. A match RETURNS from here,
      // so none of those four routes can stand in for the Approve. The gate offers exactly
      // Approve and Reject; approval is this command only (no ack, no cache entry, no
      // `grant`); any selection other than the exact string `Approve` denies, so a forged
      // `Approve all <prefix>` frame cannot reach the cache. Reject, timeout and abort deny
      // and tell the agent not to retry or respell. A classifier error is itself a match.
      {
        const laneAckPosture = deps.resolveAckPosture
          ? deps.resolveAckPosture()
          : deps.autonomousAckAt;
        const destroyMatch = await detectDestroyAsk(
          {
            key: ctx,
            autonomous: Boolean(deps.bashAutonomous),
            isOwner: Boolean(deps.isOwner),
            acked: laneAckPosture != null,
            repo: deps.connectedRepoSlug ?? "",
            resolveProtectedBranches: deps.resolveProtectedBranches,
          },
          command,
        );
        if (destroyMatch) {
          const destroyGateId = randomUUID();
          const destroyQuestion = buildDestroyAskQuestion(destroyMatch, command);
          const destroyOptions = ["Approve", "Reject"];
          logPermissionDecision(
            "canUseTool-bash",
            toolName,
            "deny",
            "hosted-destroy-ask",
          );
          const destroyDelivered = deps.sendToClient(ctx.userId, {
            type: "review_gate",
            gateId: destroyGateId,
            question: destroyQuestion,
            options: destroyOptions,
          });
          if (!destroyDelivered) {
            deps.notifyOfflineUser(ctx.userId, {
              type: "review_gate",
              conversationId: ctx.conversationId,
              agentName: ctx.leaderId ?? "Agent",
              question: destroyQuestion,
            }).catch((err) =>
              log.error(
                { userId: ctx.userId, err },
                "Offline notification failed (destroy gate)",
              ),
            );
          }
          await deps.updateConversationStatus(
            ctx.conversationId,
            "waiting_for_user",
          );
          let destroySelection: string | null = null;
          try {
            destroySelection = await deps.abortableReviewGate(
              ctx.session,
              destroyGateId,
              options.signal,
              undefined,
              destroyOptions,
            );
          } catch {
            // review: swallowed — abortableReviewGate rejects ONLY on timeout or abort (review-gate.ts), so every rejection
            // here is an expiry. Fail closed (deny), never an allow; the outcome line below records it.
            destroySelection = null;
          } finally {
            await deps.updateConversationStatus(ctx.conversationId, "active");
          }
          if (destroySelection === null) {
            logDestroyOutcome("expired", destroyMatch, Boolean(deps.isOwner));
            logPermissionDecision(
              "canUseTool-bash",
              toolName,
              "deny",
              "destroy-ask-expired",
            );
            return {
              behavior: "deny" as const,
              message: destroyExpiredMessage(),
            };
          }
          if (destroySelection !== "Approve") {
            logDestroyOutcome("rejected", destroyMatch, Boolean(deps.isOwner));
            logPermissionDecision(
              "canUseTool-bash",
              toolName,
              "deny",
              "destroy-ask-rejected",
            );
            return {
              behavior: "deny" as const,
              message: destroyRejectedMessage(),
            };
          }
          logDestroyOutcome("approved", destroyMatch, Boolean(deps.isOwner));
          logPermissionDecision(
            "canUseTool-bash",
            toolName,
            "allow",
            "destroy-ask-approved",
          );
          return allow(toolInput);
        }
      }

      // Issue B part 2 — autonomous/trusted bypass. Placed AFTER the
      // blocklist (deny, above) and AFTER isBashCommandSafe + near-miss
      // telemetry (so the drift signal still fires) but BEFORE the
      // batched-cache/review-gate. When the workspace is autonomous, every
      // command that survived the blocklist auto-approves with no gate. The
      // blocklist remains authoritative: sudo/curl/wget/nc/sh -c/eval/
      // base64 -d//dev/tcp were already denied above and never reach here.
      if (deps.bashAutonomous) {
        // feat-bash-autonomous-default-on — FIRST-RUN CONSENT SOFT-GATE.
        // A default-ON workspace whose owner has NOT yet acked the disclosure
        // must HOLD the first non-blocked command (not silently auto-run it).
        // Owner only: a non-owner on an un-acked autonomous workspace falls
        // through to the review-gate below (treat as not-autonomous — no ack
        // button they can't use). The blocklist already ran above, so this
        // hold only ever fires for a command that survived the denylist.
        // P1 — consult the LIVE in-session ack posture first (flipped non-null
        // by the ws-handler on a successful ack-release) so command #2 after an
        // ack does not re-hold on the frozen cold-start snapshot. Fall back to
        // the snapshot when the getter is unwired.
        const livePosture = deps.resolveAckPosture
          ? deps.resolveAckPosture()
          : deps.autonomousAckAt;
        const unAcked = livePosture == null;
        if (unAcked && deps.isOwner) {
          const gateId = randomUUID();
          log.info(
            {
              sec: true,
              tool: toolName,
              decision: "autonomous-disclosure-hold",
              repo: `${ctx.repoOwner}/${ctx.repoName}`,
            },
            "Bash command HELD for first-run autonomous disclosure ack",
          );
          // Decision-log enum is binary (allow|deny); a HOLD is logged as a
          // (provisional) deny until the owner acks. The structured `log.info`
          // line above carries the `autonomous-disclosure-hold` decision tag
          // for the liveness grep.
          logPermissionDecision(
            "canUseTool-bash",
            toolName,
            "deny",
            "autonomous-disclosure-hold",
          );
          // Emit the disclosure frame (mirrors the review_gate emit). For a
          // default-ON workspace this is the single "Got it" ack surface;
          // `existingWorkspace` is reserved for the stored-`false` opt-out path
          // which fires through the review-gate branch (bashAutonomous false).
          deps.sendToClient(ctx.userId, {
            type: "autonomous_disclosure",
            gateId,
            existingWorkspace: false,
          });
          // Await the owner's ack via the same gate bridge the review-gate uses
          // (registered in `_ccBashGates`; resolved by the
          // `autonomous_disclosure_response` ws-handler case). The selection
          // distinguishes "Got it" / "Keep autonomous on" (proceed) from
          // "Ask me each time" (decline this run). P1 — the HOLD registers under
          // the autonomous_disclosure kind so a forged/cross `review_gate_response`
          // cannot release it; only the owner-checked
          // `autonomous_disclosure_response` (which writes the ack first) can.
          const selection = await holdForUser(
            gateId,
            options.signal,
            ["Got it"],
            { kind: "autonomous_disclosure" },
          );
          if (selection === null) {
            return gateExpiredDeny("bash", toolName, "autonomous-disclosure-expired", AUTONOMOUS_NOTICE_EXPIRED_MESSAGE);
          }

          if (selection === "Ask me each time") {
            logPermissionDecision(
              "canUseTool-bash",
              toolName,
              "deny",
              "autonomous-disclosure-declined",
            );
            return {
              behavior: "deny" as const,
              message: "User chose to approve each command; this run was held.",
            };
          }
          // Only the two documented proceed values release the hold; anything else is a deny (fail closed), so
          // an unexpected selection can never reach the allow path through an unwired verifyAutonomousAck.
          if (selection !== "Got it" && selection !== "Keep autonomous on") {
            logPermissionDecision("canUseTool-bash", toolName, "deny", "autonomous-disclosure-unexpected-selection");
            return {
              behavior: "deny" as const,
              message: AUTONOMOUS_NOTICE_EXPIRED_MESSAGE,
            };
          }
          // P1 defense-in-depth — the gate resolved "proceed", but consent is
          // only honored when the ack was ACTUALLY persisted. Re-read it before
          // allowing: a release that did not write the ack (cross-frame attempt
          // that slipped the kind check, or a transient ack-write fault) must
          // re-HOLD/deny rather than auto-run the command without recorded
          // consent. Fail-closed: a null/throwing re-check denies.
          if (deps.verifyAutonomousAck) {
            let persistedAck: string | null = null;
            try {
              persistedAck = await deps.verifyAutonomousAck();
            } catch (err) {
              warnSilentFallback(err, {
                feature: "cc-permissions",
                op: "autonomous-ack-verify",
              });
              persistedAck = null;
            }
            if (persistedAck == null) {
              log.warn(
                {
                  sec: true,
                  tool: toolName,
                  decision: "autonomous-disclosure-ack-unverified",
                  repo: `${ctx.repoOwner}/${ctx.repoName}`,
                },
                "Disclosure gate released but ack not persisted; re-holding (deny)",
              );
              logPermissionDecision(
                "canUseTool-bash",
                toolName,
                "deny",
                "autonomous-disclosure-ack-unverified",
              );
              return {
                behavior: "deny" as const,
                message:
                  "Consent acknowledgement was not recorded; the command was held. Please try again.",
              };
            }
          }
          log.info(
            {
              sec: true,
              tool: toolName,
              decision: "autonomous-disclosure-released",
              repo: `${ctx.repoOwner}/${ctx.repoName}`,
            },
            "First-run autonomous disclosure acked; releasing held command",
          );
          logPermissionDecision(
            "canUseTool-bash",
            toolName,
            "allow",
            "autonomous-disclosure-released",
          );
          return allow(toolInput);
        }
        if (unAcked && !deps.isOwner) {
          // Non-owner on an un-acked autonomous workspace: fall through to the
          // review-gate below (do NOT auto-bypass, do NOT surface an ack the
          // member can't grant).
        } else {
          log.info(
            {
              sec: true,
              tool: toolName,
              decision: "autonomous-bypass",
              repo: `${ctx.repoOwner}/${ctx.repoName}`,
            },
            "Bash command auto-approved via workspace autonomous toggle",
          );
          logPermissionDecision(
            "canUseTool-bash",
            toolName,
            "allow",
            "autonomous-bypass",
          );
          return allow(toolInput);
        }
      }

      // feat-bash-autonomous-default-on — EXISTING-workspace opt-out (P3 wire).
      // A pre-consent-model workspace stored `bash_autonomous=false` with NO ack:
      // the owner has never seen the autonomous disclosure. On their FIRST
      // non-blocked command, HOLD it once and surface the opt-out
      // (`existingWorkspace:true`):
      //   - "Keep autonomous on" ⇒ the ws-handler flips the toggle ON + writes
      //     the ack; this run proceeds (allow, after the ack re-check).
      //   - "Ask me each time"   ⇒ the ws-handler writes the ack (leaves the
      //     toggle off); this run FALLS THROUGH to the normal review-gate below
      //     (manual approve), and future commands stay on the review-gate.
      // Owner-only: a non-owner falls straight to the review-gate (no ack button
      // they can't grant). Reuses the kind-tagged gate registry + the ack
      // re-check. The blocklist already ran above, so this only holds a command
      // that survived the denylist.
      {
        const livePosture = deps.resolveAckPosture
          ? deps.resolveAckPosture()
          : deps.autonomousAckAt;
        if (
          !deps.bashAutonomous &&
          livePosture == null &&
          deps.isOwner
        ) {
          const gateId = randomUUID();
          log.info(
            {
              sec: true,
              tool: toolName,
              decision: "autonomous-disclosure-hold",
              repo: `${ctx.repoOwner}/${ctx.repoName}`,
            },
            "Bash command HELD for existing-workspace autonomous opt-out",
          );
          logPermissionDecision(
            "canUseTool-bash",
            toolName,
            "deny",
            "autonomous-disclosure-hold",
          );
          deps.sendToClient(ctx.userId, {
            type: "autonomous_disclosure",
            gateId,
            existingWorkspace: true,
          });
          const selection = await holdForUser(
            gateId,
            options.signal,
            ["Keep autonomous on", "Ask me each time"],
            { kind: "autonomous_disclosure" },
          );
          if (selection === null) {
            return gateExpiredDeny("bash", toolName, "autonomous-disclosure-expired", AUTONOMOUS_NOTICE_EXPIRED_MESSAGE);
          }

          if (selection === "Keep autonomous on") {
            // The ws-handler flipped the toggle + wrote the ack. Verify the ack
            // actually persisted (defense-in-depth) before allowing this run.
            if (deps.verifyAutonomousAck) {
              let persistedAck: string | null = null;
              try {
                persistedAck = await deps.verifyAutonomousAck();
              } catch (err) {
                warnSilentFallback(err, {
                  feature: "cc-permissions",
                  op: "autonomous-ack-verify-existing",
                });
                persistedAck = null;
              }
              if (persistedAck == null) {
                logPermissionDecision(
                  "canUseTool-bash",
                  toolName,
                  "deny",
                  "autonomous-disclosure-ack-unverified",
                );
                return {
                  behavior: "deny" as const,
                  message:
                    "Consent acknowledgement was not recorded; the command was held. Please try again.",
                };
              }
            }
            log.info(
              {
                sec: true,
                tool: toolName,
                decision: "autonomous-disclosure-released",
                repo: `${ctx.repoOwner}/${ctx.repoName}`,
              },
              "Existing-workspace opt-out: kept autonomous on; releasing command",
            );
            logPermissionDecision(
              "canUseTool-bash",
              toolName,
              "allow",
              "autonomous-disclosure-released",
            );
            return allow(toolInput);
          }
          // "Ask me each time" (or any non-keep selection): the ack is written
          // server-side; fall through to the review-gate below for THIS run.
          log.info(
            {
              sec: true,
              tool: toolName,
              decision: "autonomous-disclosure-opt-out",
              repo: `${ctx.repoOwner}/${ctx.repoName}`,
            },
            "Existing-workspace opt-out: ask-each-time; falling through to review-gate",
          );
        }
      }

      // #2921 batched-approval cache: pre-gate check (synchronous Map
      // lookup; no AbortSignal needed for cache hit). Blocklist already
      // ran above — curl/wget/nc/sh -c/eval/base64 -d/sudo cannot be
      // batched because they were denied before reaching this branch.
      if (deps.bashApprovalCache?.allow(command)) {
        log.info(
          {
            sec: true,
            tool: toolName,
            decision: "auto-approved-batch",
            repo: `${ctx.repoOwner}/${ctx.repoName}`,
          },
          "Bash command auto-approved via batch grant",
        );
        logPermissionDecision(
          "canUseTool-bash",
          toolName,
          "allow",
          "batch grant",
        );
        return allow(toolInput);
      }

      // Derive the prefix the user can grant in the gate. When the
      // cache dep is wired, augment the gate options array with
      // `Approve all <prefix>` so the user can collapse the modal cliff.
      const cachePrefix = deps.bashApprovalCache
        ? (batchGrantablePrefix(command) ?? "")
        : "";
      const gateOptions =
        deps.bashApprovalCache && cachePrefix
          ? ["Approve", `Approve all \`${cachePrefix}\``, "Reject"]
          : ["Approve", "Reject"];

      const gateId = randomUUID();
      // FIX 1 (P1) — redact BEFORE building the preview. The raw command can
      // carry `ghs_…` / `GH_TOKEN=<value>` / `Authorization: …` verbatim; the
      // shared `question` flows to BOTH sendToClient(review_gate) AND
      // notifyOfflineUser, so an un-redacted preview leaks the credential on
      // both sinks (the screenshot leak). redactCommandForDisplay is the same
      // emit-boundary gate used by the command_stream path (TR4).
      const redactedCommand = redactCommandForDisplay(command);
      const preview =
        redactedCommand.length > 200
          ? `${redactedCommand.slice(0, 200)}…`
          : redactedCommand;
      const question = `Run Bash command?\n\n\`${preview}\``;

      const gateDelivered = deps.sendToClient(ctx.userId, {
        type: "review_gate",
        gateId,
        question,
        options: gateOptions,
      });
      if (!gateDelivered) {
        deps.notifyOfflineUser(ctx.userId, {
          type: "review_gate",
          conversationId: ctx.conversationId,
          agentName: ctx.leaderId ?? "Agent",
          question,
        }).catch((err) =>
          log.error(
            { userId: ctx.userId, err },
            "Offline notification failed (bash gate)",
          ),
        );
      }

      const selection = await holdForUser(gateId, options.signal, gateOptions);
      if (selection === null) {
        return gateExpiredDeny("bash", toolName, "bash-review-gate-expired", BASH_GATE_EXPIRED_MESSAGE);
      }

      // Selection can be "Approve", "Approve all `<prefix>`", or "Reject".
      const approveAllOption =
        deps.bashApprovalCache && cachePrefix
          ? `Approve all \`${cachePrefix}\``
          : null;
      const isBatchedApprove =
        approveAllOption !== null && selection === approveAllOption;
      const isApprove = selection === "Approve" || isBatchedApprove;

      if (!isApprove) {
        logPermissionDecision(
          "canUseTool-bash",
          toolName,
          "deny",
          "user rejected",
        );
        return {
          behavior: "deny" as const,
          message: BASH_REJECTED_MESSAGE,
        };
      }

      if (isBatchedApprove && deps.bashApprovalCache && cachePrefix) {
        // Grant the prefix so subsequent matching commands hit the
        // cache (auto-approve, zero gate). 60-min TTL + revoke on
        // conversation cleanup.
        deps.bashApprovalCache.grant(cachePrefix);
        log.info(
          {
            sec: true,
            tool: toolName,
            decision: "user-approved-batch",
            prefix: cachePrefix,
            repo: `${ctx.repoOwner}/${ctx.repoName}`,
          },
          "Bash command approved via batch grant",
        );
      } else {
        log.info(
          {
            sec: true,
            tool: toolName,
            decision: "user-approved",
            repo: `${ctx.repoOwner}/${ctx.repoName}`,
          },
          "Bash command approved via review-gate",
        );
      }
      logPermissionDecision(
        "canUseTool-bash",
        toolName,
        "allow",
        isBatchedApprove ? "user approved (batch)" : "user approved",
      );
      return allow(toolInput);
    }

    // Agent tool: spawns subagents under the same SDK sandbox. Explicit
    // allow (replaces prior SAFE_TOOLS auto-allow) for auditability. See #910.
    if (toolName === "Agent") {
      // Support persona (#9539): `Agent` is schema-removed for support; an
      // emitted-despite-removal call is engineering fan-out on a read-only
      // turn — deny + record.
      if (ctx.persona === "support") {
        return deny({
          conversationId: ctx.conversationId,
          toolName,
          source: "tool",
          message: `This chat is read-only app help — I can't spawn engineering agents. For engineering work, ${SUPPORT_AGENT_SESSION_HINT}.`,
        });
      }
      if (subagentCtx) {
        log.info(
          { sec: true, agentId: options.agentID },
          "Agent tool invoked by subagent",
        );
      }
      logPermissionDecision("canUseTool-agent", toolName, "allow");
      return allow(toolInput);
    }

    // Support-persona Skill allowlist (feat-wire-concierge-support-chat, ADR-113).
    // Placed BEFORE the `isSafeTool` allow (which whitelists "Skill" wholesale) so
    // a support turn can only invoke a support-appropriate skill. Default-deny: a
    // Skill call is allowed only if the (bare↔FQN-normalized) name ∈
    // SUPPORT_SKILL_ALLOWLIST ({kb-search}); everything else denies with a clear,
    // model-relayable message (NOT a silent removal — ADR-070). Defense-in-depth
    // for the emit-a-non-loaded-skill case; the SDK `Options.skills` filter is the
    // primary lever. Non-support personas are unaffected (fall through to isSafeTool).
    if (ctx.persona === "support" && toolName === "Skill") {
      const requested =
        typeof (toolInput as { skill?: unknown }).skill === "string"
          ? ((toolInput as { skill: string }).skill)
          : "";
      if (isSupportAllowedSkill(requested)) {
        logPermissionDecision("canUseTool-support-skill", toolName, "allow", requested);
        return allow(toolInput);
      }
      return deny({
        conversationId: ctx.conversationId,
        toolName,
        source: "skill",
        message: `Support can only use app-help (knowledge-base search). For engineering work — building, fixing, or deploying — ${SUPPORT_AGENT_SESSION_HINT}.`,
        detail: requested || "(missing)",
      });
    }

    // #14551: EnterWorktree and ExitWorktree. The same verdict also runs as a PreToolUse hook, because the CLI does not ask here
    // for every form of the call. Support has no branch work at all.
    const worktree = decideWorktreeTool(toolName, toolInput, ctx.workspacePath);
    if (worktree && ctx.persona !== "support") {
      logPermissionDecision("canUseTool-worktree", toolName, worktree.behavior, worktree.behavior === "deny" ? worktree.reason : undefined);
      return worktree.behavior === "allow"
        ? allow(toolInput)
        : { behavior: "deny" as const, message: `${worktree.message}${subagentCtx}` };
    }

    // Safe SDK tools (no filesystem-path inputs). See tool-path-checker.ts.
    if (isSafeTool(toolName)) {
      logPermissionDecision("canUseTool-safe", toolName, "allow");
      return allow(toolInput);
    }

    // Tiered gating for in-process MCP server tools (#1926). Scoped to
    // `platformToolNames` (not blanket mcp__ prefix) so future MCP servers
    // never auto-allow without explicit review.
    if (ctx.platformToolNames.includes(toolName)) {
      // Support persona (#9539): a platform tool is repo-capable by
      // construction (its gated tier emits a `review_gate` on the WS sink;
      // its auto-approve tier executes unconditionally). For support
      // dispatches `platformToolNames` is empty — this belt is for a future
      // tool added to the list without a persona check.
      if (ctx.persona === "support") {
        return deny({
          conversationId: ctx.conversationId,
          toolName,
          source: "tool",
          message: `This chat is read-only app help — that integration isn't available here. For engineering work, ${SUPPORT_AGENT_SESSION_HINT}.`,
        });
      }
      const tier: ToolTier = getToolTier(toolName);

      if (tier === "blocked") {
        log.info(
          {
            sec: true,
            tool: toolName,
            tier,
            decision: "deny",
            repo: `${ctx.repoOwner}/${ctx.repoName}`,
          },
          "Platform tool blocked",
        );
        logPermissionDecision(
          "canUseTool-platform-blocked",
          toolName,
          "deny",
          "blocked tier",
        );
        return {
          behavior: "deny" as const,
          message: "This action is not allowed from cloud agents",
        };
      }

      if (tier === "gated") {
        // #11303 — a session with no human to answer (the auto-sync seam) gets an immediate static deny: no card, no
        // waiting_for_user write, no offline notification. The flag is set by the caller; it is never inferred.
        if (ctx.nonInteractive) {
          log.warn(
            { sec: true, tool: toolName, tier, decision: "platform-gate-non-interactive", repo: `${ctx.repoOwner}/${ctx.repoName}` },
            "Platform tool gate refused: non-interactive session",
          );
          logPermissionDecision("canUseTool-platform-gated", toolName, "deny", "non-interactive session");
          return { behavior: "deny" as const, message: PLATFORM_GATE_NON_INTERACTIVE_MESSAGE };
        }

        // The card is built BEFORE anything is sent or written. When the input cannot be shown in full the tool is denied
        // here (static text, no tool input in it): there is no Approve card, no status write, no notification.
        const gateCard = buildGateCard(toolName, toolInput);
        if ("deny" in gateCard) {
          log.warn(
            {
              sec: true,
              tool: toolName,
              tier,
              decision: "platform-gate-unreviewable",
              // The first field over its cap, by name. A hint, not the deny reason: the card counts UTF-16 units, so it can refuse
              // a text of many emoji that is under the cap here, and a malformed address is refused first.
              overCapField: isApprovalRequiredTool(toolName) ? (overCapField(toolName, toolInput)?.field ?? null) : null,
              conversationId: ctx.conversationId,
              repo: `${ctx.repoOwner}/${ctx.repoName}`,
            },
            "Platform tool gate refused: the input could not be shown in full for review",
          );
          logPermissionDecision("canUseTool-platform-gated", toolName, "deny", "input not reviewable");
          return { behavior: "deny" as const, message: gateCard.deny };
        }

        // #11534: an input over its cap is refused before a card exists, with the approval queue on or off, so nobody approves
        // a card the tool would then refuse. The report names the field, never the value or its length.
        const overCap = isApprovalRequiredTool(toolName) ? overCapField(toolName, toolInput) : null;
        if (overCap) {
          reportApprovalOp("invalidInput", null, {
            toolName,
            conversationId: ctx.conversationId,
            workspaceId: deps.approval?.workspaceId,
            userId: ctx.userId,
            extra: { stage: "cap", field: overCap.field },
          });
          logPermissionDecision("canUseTool-platform-gated", toolName, "deny", "input over its limit");
          return { behavior: "deny" as const, message: approvalOverCapDeny(toolName, overCap) };
        }

        // Stacked cards are bounded: Bash and platform gates count together, and so do reserved slots.
        if (openGates() >= MAX_PENDING_GATES) {
          log.warn(
            {
              sec: true,
              tool: toolName,
              tier,
              decision: "platform-gate-too-many-pending",
              held: pendingGates,
              reserved: reservedGates,
              conversationId: ctx.conversationId,
              repo: `${ctx.repoOwner}/${ctx.repoName}`,
            },
            "Platform tool gate refused: too many approvals are already waiting",
          );
          logPermissionDecision("canUseTool-platform-gated", toolName, "deny", "too many pending approvals");
          return { behavior: "deny" as const, message: APPROVAL_SESSION_FULL_DENY };
        }

        // #4672 — the durable, action-bound approval flow for the slice-1 tools. `null` = flag off or unreadable: fall
        // through to the in-memory review gate below (Owner only, #12597). Anything else is the final verdict (allow only on a
        // consumed approval; every error, timeout and abort is a static deny).
        if (deps.approval && isApprovalRequiredTool(toolName)) {
          // This call's reserved slot (#12657). Given back exactly once: when its card is held, or on any earlier exit.
          let reserved = false;
          const releaseSlot = () => {
            if (!reserved) return;
            reserved = false;
            reservedGates -= 1;
          };
          let approvalVerdict: PermissionResult | null;
          try {
            approvalVerdict = await runApprovalGate({
              toolName,
              toolInput,
              callSignal: options.signal,
              controllerSignal: ctx.controllerSignal,
              userId: ctx.userId,
              conversationId: ctx.conversationId,
              approval: deps.approval,
              sendToClient: deps.sendToClient,
              reserveSlot: () => {
                if (openGates() >= MAX_PENDING_GATES) {
                  log.warn(
                    {
                      sec: true,
                      tool: toolName,
                      tier,
                      decision: "platform-gate-too-many-pending",
                      stage: "reserve",
                      held: pendingGates,
                      reserved: reservedGates,
                      // No `repo`: Privacy Policy 4.15 does not list it (counsel review #11534, C1).
                      conversationId: ctx.conversationId,
                    },
                    "Platform tool gate refused: too many approvals are already waiting",
                  );
                  return false;
                }
                reservedGates += 1;
                reserved = true;
                return true;
              },
              // The reservation becomes the held card: holdForUser counts it before its first await.
              hold: (approvalId, signal, wait) => {
                releaseSlot();
                return holdForUser(approvalId, signal, [], { gateClass: "platform", wait });
              },
              allow,
              logDecision: (name, decision, reason) => logPermissionDecision("canUseTool-platform-gated", name, decision, reason),
            });
          } finally {
            releaseSlot();
          }
          if (approvalVerdict !== null) return approvalVerdict;
        }

        // cc only (`approvalFailClosed`): the approval flow gave no verdict for a required tool (the dependency is absent,
        // or the flag is off or unreadable), and on cc that tool is never answered from the in-memory card below (the ADR-309
        // addendum's per-runner decision: cc fails closed rather than falling back). Static text only, no tool input echoed. A missing dependency is a wiring defect and goes to Sentry
        // (existing op, told apart by `stage`); flag off or unreadable is a normal dormant state and a read failure is
        // mirrored by the flag seam (debounced per process by its report TTL), so those two only log.
        if (deps.approvalFailClosed && isApprovalRequiredTool(toolName)) {
          if (!deps.approval) {
            reportApprovalOp("gateFailed", null, {
              toolName,
              conversationId: ctx.conversationId,
              userId: ctx.userId,
              extra: { stage: "wiring-absent" },
            });
          }
          log.warn(
            {
              sec: true,
              tool: toolName,
              tier,
              decision: "platform-gate-approval-fail-closed",
              enforcing: deps.approval?.grants.enforcing ?? false,
              conversationId: ctx.conversationId,
              repo: `${ctx.repoOwner}/${ctx.repoName}`,
            },
            "Platform tool gate refused: the approval flow gave no verdict for an approval-required tool",
          );
          logPermissionDecision("canUseTool-platform-gated", toolName, "deny", "approval flow gave no verdict");
          return { behavior: "deny" as const, message: APPROVAL_UNAVAILABLE_DENY };
        }

        // #12597 (CTO ruling 2026-11-11, extends #12197 D1): the legacy runner. The approval flow gave no verdict (flag off or
        // unreadable, or no dependency), so the card below would go to the session's own user. For every approval-required
        // tool only the workspace Owner may answer it: a member, a failed or timed-out role read or a missing dependency is a
        // static deny (no card, no status write, no offline notification), and an Approve is honoured only if the role read
        // again after the answer is still Owner (see after the card). The Settings sentence PUSH_DISCLOSURE relies on this
        // for the push.
        //
        // One role read serves both Owner checks (before the card, and again after an Approve). It never throws: a failed or
        // timed-out read is "unavailable" and reported (`outcome` tells the two checks apart); an abort is not reported, and
        // each caller checks the signals itself right after.
        const readOwnerRole = async (
          approvalDeps: ApprovalGateDeps,
          outcome: "denied-no-card" | "denied-on-answer",
        ): Promise<"owner" | "member" | "unavailable"> => {
          try {
            return await readRoleBounded(() => approvalDeps.viewerRole(), [options.signal, ctx.controllerSignal]);
          } catch (err) {
            // An abort is not a failed read; the caller handles it.
            if (!(options.signal?.aborted === true || ctx.controllerSignal.aborted)) {
              reportApprovalOp("viewerRoleFailed", err, {
                toolName,
                conversationId: ctx.conversationId,
                workspaceId: approvalDeps.workspaceId,
                userId: ctx.userId,
                tags: { stage: "legacy-push-owner-check" },
                extra: { outcome },
              });
            }
            return "unavailable";
          }
        };
        // Set once the Owner check admits the call, so the answer-time re-read cannot drift from it.
        let ownerCheckedDeps: ApprovalGateDeps | undefined;
        if (isApprovalRequiredTool(toolName)) {
          let role: "owner" | "member" | "unavailable" = "unavailable";
          const approvalDeps = deps.approval;
          if (!approvalDeps) {
            // The legacy runner always builds the dependency, so its absence is a wiring defect (as on the cc branch above).
            reportApprovalOp("gateFailed", null, {
              toolName,
              conversationId: ctx.conversationId,
              userId: ctx.userId,
              extra: { stage: "wiring-absent" },
            });
          } else {
            role = await readOwnerRole(approvalDeps, "denied-no-card");
          }
          // Stop pressed (or the session ended) while the role was read: no card, no notification, no status write.
          if (options.signal?.aborted === true || ctx.controllerSignal.aborted) {
            return gateExpiredDeny("platform", toolName, "aborted", PLATFORM_GATE_EXPIRED_MESSAGE, {
              delivered: false,
              stage: "owner-role-read",
            });
          }
          if (role !== "owner") {
            log.warn(
              {
                sec: true,
                tool: toolName,
                tier,
                decision: "platform-gate-push-owner-required",
                role,
                conversationId: ctx.conversationId,
                repo: `${ctx.repoOwner}/${ctx.repoName}`,
              },
              "Platform tool gate refused: only the workspace Owner may approve an approval-required action when the approval flow gives no verdict",
            );
            logPermissionDecision("canUseTool-platform-gated", toolName, "deny", `owner required (${role})`);
            return { behavior: "deny" as const, message: APPROVAL_UNAVAILABLE_DENY };
          }
          // The role read is an await, so a call that passed the cap check above may find the cap full when it resumes (CTO
          // F10). Nothing is awaited from here to holdForUser's increment, so this re-check is exact; keep it that way.
          if (openGates() >= MAX_PENDING_GATES) {
            log.warn(
              {
                sec: true,
                tool: toolName,
                tier,
                decision: "platform-gate-too-many-pending",
                stage: "after-role-read",
                held: pendingGates,
                reserved: reservedGates,
                conversationId: ctx.conversationId,
                repo: `${ctx.repoOwner}/${ctx.repoName}`,
              },
              "Platform tool gate refused: too many approvals are already waiting",
            );
            logPermissionDecision("canUseTool-platform-gated", toolName, "deny", "too many pending approvals");
            return { behavior: "deny" as const, message: APPROVAL_SESSION_FULL_DENY };
          }
          ownerCheckedDeps = approvalDeps;
          // Card emission is otherwise logged only at info (not shipped): this warn is the production trace of every legacy
          // card issued for an approval-required tool (CTO O4).
          log.warn(
            {
              sec: true,
              tool: toolName,
              tier,
              decision: "platform-gate-legacy-card-issued",
              role,
              conversationId: ctx.conversationId,
              repo: `${ctx.repoOwner}/${ctx.repoName}`,
            },
            "Platform tool gate: legacy in-memory card issued to the workspace Owner (the approval flow gave no verdict)",
          );
        }

        const gateId = randomUUID();
        const question = gateCard.card;

        const toolGateDelivered = deps.sendToClient(ctx.userId, {
          type: "review_gate",
          gateId,
          question,
          options: ["Approve", "Reject"],
        });

        if (!toolGateDelivered) {
          deps.notifyOfflineUser(ctx.userId, {
            type: "review_gate",
            conversationId: ctx.conversationId,
            agentName: ctx.leaderId ?? "Agent",
            question: buildOfflineGateMessage(toolName, toolInput),
          }).catch((err) =>
            log.error(
              { userId: ctx.userId, err },
              "Offline notification failed (tool gate)",
            ),
          );
        }

        // #11303 — hold/await/restore through the shared helper: a timeout or abort resolves to null (deny), never a throw
        // that strands the conversation in waiting_for_user; parallel cards stack on the shared pending counter.
        const selection = await holdForUser(gateId, options.signal, ["Approve", "Reject"], { gateClass: "platform" });

        if (selection === null) {
          const aborted = options.signal?.aborted === true || ctx.controllerSignal.aborted;
          return gateExpiredDeny("platform", toolName, aborted ? "aborted" : "timeout", PLATFORM_GATE_EXPIRED_MESSAGE, {
            delivered: toolGateDelivered,
          });
        }

        const decision = selection === "Approve" ? "approved" : "rejected";
        log.info(
          {
            sec: true,
            tool: toolName,
            tier,
            decision,
            repo: `${ctx.repoOwner}/${ctx.repoName}`,
          },
          "Platform tool gated",
        );

        if (selection !== "Approve") {
          logPermissionDecision(
            "canUseTool-platform-gated",
            toolName,
            "deny",
            "user rejected",
          );
          return {
            behavior: "deny" as const,
            message: PLATFORM_GATE_REJECTED_MESSAGE,
          };
        }

        // #12597 (CTO S1): the Owner may have been demoted while the card waited. Read the role again before the Approve is
        // honoured, with the same deadline and the same fail-closed outcomes (a Reject performs nothing, so it skips this).
        // Keyed on the tool, not on `ownerCheckedDeps` alone, so losing the issue-time assignment fails closed.
        if (isApprovalRequiredTool(toolName)) {
          if (!ownerCheckedDeps) {
            // Unreachable today (the check before the card sets it for every approval-required tool): a wiring defect.
            reportApprovalOp("gateFailed", null, {
              toolName,
              conversationId: ctx.conversationId,
              userId: ctx.userId,
              extra: { stage: "owner-deps-absent-on-answer" },
            });
          }
          const answerRole = ownerCheckedDeps ? await readOwnerRole(ownerCheckedDeps, "denied-on-answer") : "unavailable";
          if (options.signal?.aborted === true || ctx.controllerSignal.aborted) {
            return gateExpiredDeny("platform", toolName, "aborted", PLATFORM_GATE_EXPIRED_MESSAGE, {
              delivered: toolGateDelivered,
              stage: "owner-role-answer",
            });
          }
          if (answerRole !== "owner") {
            log.warn(
              {
                sec: true,
                tool: toolName,
                tier,
                decision: "platform-gate-push-owner-required",
                role: answerRole,
                stage: "on-answer",
                conversationId: ctx.conversationId,
                repo: `${ctx.repoOwner}/${ctx.repoName}`,
              },
              "Platform tool gate refused: the approver's Owner role could not be confirmed after the Approve, so it is not honoured",
            );
            logPermissionDecision("canUseTool-platform-gated", toolName, "deny", `owner required on answer (${answerRole})`);
            return { behavior: "deny" as const, message: APPROVAL_UNAVAILABLE_DENY };
          }
        }

        logPermissionDecision(
          "canUseTool-platform-gated",
          toolName,
          "allow",
          "user approved",
        );
        return allow(toolInput);
      }

      // auto-approve: read-only tools pass through
      log.info(
        {
          sec: true,
          tool: toolName,
          tier,
          decision: "auto-approved",
          repo: `${ctx.repoOwner}/${ctx.repoName}`,
        },
        "Platform tool auto-approved",
      );
      logPermissionDecision("canUseTool-platform-auto", toolName, "allow");
      return allow(toolInput);
    }

    // Plugin MCP tools — allow only when the server is registered in
    // plugin.json. Explicit server-name matching (not blanket mcp__ prefix).
    // See learning: 2026-04-06-mcp-tool-canusertool-scope-allowlist.md
    if (ctx.pluginMcpServerNames.some((server) => toolName.startsWith(pluginToolPrefix(server)))) {
      log.info(
        { sec: true, toolName, agentId: options.agentID },
        "Plugin MCP tool invoked",
      );
      logPermissionDecision("canUseTool-plugin-mcp", toolName, "allow");
      return allow(toolInput);
    }

    // Deny-by-default: block unrecognized tools
    if (ctx.persona === "support") {
      return deny({
        conversationId: ctx.conversationId,
        toolName,
        source: "tool",
        message: `This chat is read-only app help — I can't do that here. For engineering work, ${SUPPORT_AGENT_SESSION_HINT}.`,
        detail: "unrecognized tool",
      });
    }
    logPermissionDecision(
      "canUseTool-deny-default",
      toolName,
      "deny",
      "unrecognized tool",
    );
    return {
      behavior: "deny" as const,
      message: "Tool not permitted in this environment",
    };
  };
}
