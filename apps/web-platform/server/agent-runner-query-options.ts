// Canonical SDK Options builder shared between the legacy domain-leader
// runner (`agent-runner.ts startAgentSession`) and the cc-soleur-go
// `realSdkQueryFactory` in `cc-dispatcher.ts`. Drift-guarded by
// `agent-runner-query-options.test.ts` (#2922).
//
// Why a helper: the prior inline `query({ options: {...} })` literal at
// each call site was identical for ~12 fields and divergent for ~5.
// Two consumers maintaining independent literals routinely drift on a
// shared field (sandbox profile, settingSources guard) until a review
// catches it. The helper makes the shared shape canonical; per-call
// divergence flows through the args interface.
//
// Per-call overrides are expressed as INPUT FIELDS, not post-build
// patches. Keeping the canonical shape immutable means a reader of any
// call site sees exactly what the SDK receives.
//
// SubagentStart payload divergence (Enhancement #5): legacy strips
// `[\r\n]`; cc strips control chars + Unicode separators + adds
// `ccPath: true`. Both shapes are intentional. The
// `subagentStartPayloadOverride` arg lets the cc path swap the
// sanitizer + extra log fields without forking the helper.

import type {
  CanUseTool,
  HookCallback,
  Options as SDKOptions,
} from "@anthropic-ai/claude-agent-sdk";

import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";

import * as Sentry from "@sentry/nextjs";

import { AGENT_DEFAULT_MODEL } from "./agent-model-defaults";
import { buildAgentEnv, type AgentCredential } from "./agent-env";
import { agentSessionTmpDir } from "./agent-session-tmp";
import { makeSandboxedSpawn, outerWrapEnabled } from "./agent-outer-wrap";
import { assertShimEnforced } from "./agent-shim-enforcement";
import { applyModelRelay } from "./model-relay";
import { resolveWorkspaceMode, type WorkspaceMode } from "./workspace-mode";
import { assertTrustedPluginPath, getPluginPath } from "./plugin-path";
import { mirrorWarnWithDebounce, warnSilentFallback } from "./observability";
import { isPreApprovable, parsePluginWildcard } from "./tool-tiers";
import { buildAgentSandboxConfig } from "./agent-runner-sandbox-config";
import {
  checkSeccompAgreement,
  isSameArtifactPath,
  sandboxPostureOf,
  SECCOMP_BASE_ARTIFACT,
  SECCOMP_SELECTOR_ENV,
  unixdenyArtifactPath,
  usesUnixDenyArtifact,
} from "./agent-sandbox-seccomp";
import { createSandboxHook } from "./sandbox-hook";
import { createContextQueriesHook } from "./context-queries-hook";
import { createPhaseSurfaceHook } from "./phase-surface-hook";
import {
  createAttachmentReadFramingHook,
  createGhBashFramingHook,
  createUntrustedContentHook,
} from "./untrusted-content";
import { createGitLockMarkerHook } from "./git-lock-marker-telemetry";
import { createWorktreeEnterHintHook, createWorktreeToolGuardHook } from "./worktree-tools";
import { createChildLogger } from "./logger";

const log = createChildLogger("agent-query-options");

/** Legacy (`agent-runner.ts`) SubagentStart payload — strips `[\r\n]`. */
function defaultSubagentSanitize(v: unknown): string {
  return String(v ?? "")
    .replace(/[\r\n]/g, " ")
    .slice(0, 200);
}

/**
 * Pinned `disallowedTools` for both legacy + cc paths. Was previously
 * exposed as an `args.disallowedTools` override that no consumer wired;
 * removed per review-finding YAGNI. If a future caller needs a different
 * list, reintroduce the arg with a real test.
 */
const CANONICAL_DISALLOWED_TOOLS: readonly string[] = ["WebSearch", "WebFetch"];

export interface SubagentStartPayloadOverride {
  /** Replaces the default `[\r\n]` strip when the cc path needs Unicode-line + control-char hardening. */
  sanitizer?: (v: unknown) => string;
  /** Extra structured log fields merged into every SubagentStart record (e.g. `{ ccPath: true }`). */
  extraLogFields?: Record<string, unknown>;
  /** Override the log message; default is "Subagent started". */
  logMessage?: string;
}

export interface AgentQueryOptionsArgs {
  workspacePath: string;
  pluginPath: string;
  /**
   * Execution mode (feat-wire-concierge-support-chat, ADR-113). Binds cwd + the
   * sandbox write-set together so the half-wired state is unrepresentable:
   *  - `command_center` → cwd = workspacePath, sandbox allowWrite = [workspacePath];
   *  - `support`        → cwd = pluginPath (read-only docs root), allowWrite = [].
   * REQUIRED (no safe default — the two personas have opposite danger directions;
   * see workspace-mode.ts). The legacy runner passes
   * `resolveWorkspaceMode("command_center")` (byte-identical to the prior
   * `cwd: workspacePath` + `allowWrite:[workspacePath]` behavior).
   */
  mode: WorkspaceMode;
  /**
   * The resolved agent credential (`{ value, scheme }`). Threaded as a
   * single object — NOT a bare key string — so `buildAgentEnv` injects
   * exactly one auth var; a forgotten scheme is a TYPE error, not a silent
   * wrong-var (feat-operator-cc-oauth Phase 3).
   */
  credential: AgentCredential;
  serviceTokens: Record<string, string>;
  /**
   * Optional freshly-minted GitHub App installation token, injected as
   * `GH_TOKEN` into the agent env (Issue A — Concierge gh-auth). Per-call
   * divergent (the cc path mints it per-dispatch; the legacy runner leaves
   * it undefined), so it is NOT part of the shared-field drift snapshot.
   * Never logged. See `buildAgentEnv` `BuildAgentEnvOptions.ghToken`.
   */
  ghToken?: string;
  /**
   * Optional absolute path to the in-sandbox GIT_ASKPASS helper script,
   * written by the cc path under the user's `workspacePath` (plan item 1).
   * When set alongside `ghToken`, threaded into `buildAgentEnv` so raw `git`
   * push/fetch/pull in the sandbox authenticates. The askpass token IS the
   * installation token (`ghToken`), passed as `gitInstallationToken`.
   * Per-call divergent (cc path sets it per-dispatch; legacy runner leaves it
   * undefined), so NOT part of the shared-field drift snapshot. Never logged.
   */
  gitAskpassScriptPath?: string;
  /**
   * feat-open-web-egress (#9534) — the dispatch's live egress forwarder.
   * Present ONLY when the workspace's `web_egress` grant resolved true AND
   * the forwarder spawn succeeded (fail-closed: the dispatcher omits the
   * field on any failure — a dead proxy URL would strand the session's API
   * calls against a refused listener). Carrying the live handle rather than
   * a bare boolean makes the "entitled but unproxied" half-state
   * unrepresentable (ADR-051 both-or-nothing precedent). Effects:
   *  - env: `HTTP(S)_PROXY` credentialed URL → steers in-process WebFetch
   *    AND the SRT-chained sandboxed path (Phase-0 spike, spec TR7);
   *  - sandbox: `allowWebEgress` → credentials.envVars deny census +
   *    denyRead additions;
   *  - disallowedTools: `WebFetch` drops out (Phase-0 verified WebFetch
   *    honors process-env proxy). `WebSearch` stays disallowed in Phase A.
   */
  webEgress?: { workspaceId: string; token: string; port: number };
  /**
   * #10455 (a) — the resolved runtime flag `agent-sandbox-unix-deny` (`resolveSandboxUnixDeny()`,
   * default and fail-closed value OFF). With it ON, a session that has no egress at all is spawned
   * with the AF_UNIX-deny seccomp artifact. Both runners resolve it once per query, just before this
   * builder; an omitted value is OFF (today's posture).
   */
  sandboxUnixDeny?: boolean;
  /**
   * #11637 PR-3b2 Phase 6 (R6, AC-B1, AC-B2; CTO forks 3, 9, 10): present ONLY when the session's broker chain is live. The
   * env gets the stand-in, the session CA copy and the per-session NO_PROXY (`buildAgentEnv` `brokerLive`); the sandbox
   * allows exactly `injectHosts` and lets the five stand-in names through. Never with `ghToken`; requires `webEgress` and
   * `gitAskpassScriptPath`. Absent (flag off, or no chain) the options are today's.
   */
  brokerLive?: { brokerPlaceholder: string; caBundlePath: string; noProxy: string; injectHosts: readonly string[] };
  /**
   * #11637 PR-3e (CTO E11, N5; CLO L7, K7): a session whose broker chain was refused, with web access on and a known
   * installation. Its sandboxed commands reach the hosts a session with a token reaches (`ENTITLED_EGRESS_DOMAINS`), and carry
   * no credential. It opens hosts only: the env, the credential deny census and `NO_PROXY` are those of the closed session.
   * Requires `webEgress`; never with `ghToken` or `brokerLive`. The dispatcher decides it (`OPEN` in cc-dispatcher.ts).
   */
  uncredentialedGithubReads?: boolean;
  /** #11637 PR-3b2 (CTO fork 9, AC-L6): the egress-chain root, denied to sandboxed reads whenever the flag read on. */
  brokerChainRoot?: string;
  /**
   * #11637 PR-3b2 (F1, R11; CTO fork 5): the chain notice hook (`createEgressChainNoticeHook`), passed whenever the flag
   * read on. One shared instance registered for Bash under both the post-tool event and its failure twin; additive
   * `additionalContext` only, never a rewrite (ADR-287 single rewriter). Absent: no entry is added.
   */
  egressChainNoticeHook?: HookCallback;
  systemPrompt: string;
  /** SDK chain step 5 — the canUseTool callback. Required. */
  // biome-ignore lint/suspicious/noExplicitAny: SDK CanUseTool is a typed callable; helper accepts the SDK's type
  canUseTool: CanUseTool;
  /** Defaults to `AGENT_DEFAULT_MODEL` (server/agent-model-defaults.ts; matches both legacy + cc paths today). */
  model?: string;
  /** Defaults to "default" (matches both paths). */
  permissionMode?: SDKOptions["permissionMode"];
  /** When set, threads through to options.resume. */
  resumeSessionId?: string;
  /**
   * Tenant workspace id — the rollout-flag cohort key for the outer wrap
   * (#5863). Optional; when absent the builder derives it from
   * `basename(workspacePath)` (the legacy caller has no id in scope and the
   * path is `<root>/<id>` under both resolver arms).
   */
  workspaceId?: string;
  /** Session id — `op:tenant-outer-wrap` log correlation only. */
  sessionId?: string;
  /** Per-call MCP server registration. Legacy: `{ soleur_platform: ... }` when platform tools register; cc: `{}`. */
  mcpServers?: Record<string, unknown>;
  /**
   * Per-call allowedTools list = the SDK PRE-APPROVAL list (legacy: `buildAllowedTools` output, i.e. auto-approve platform
   * tool names + plugin MCP wildcards; cc: built-in auto-approve tools). The SDK approves a bare entry before it consults
   * `canUseTool`, so `assertAllowedToolsPreApprovalSafe` rejects anything else that looks like an `mcp__` entry (#11303).
   */
  allowedTools?: string[];
  /**
   * Per-call disallowedTools extension (#3338). Merged with the canonical
   * `[WebSearch, WebFetch]` list. The cc path passes `["Edit", "Write"]`
   * (`CC_PATH_DISALLOWED_TOOLS`, cc-dispatcher.ts) so the model cannot emit
   * those tools — Bash is intentionally NOT disallowed (it flows through the
   * permission-callback Bash gate / safe-bash / autonomous bypass instead).
   * `allowedTools` is auto-approve only per SDK semantics (sdk.d.ts:858-862),
   * so the only way to actually restrict the model's tool surface is
   * `disallowedTools` (or the `tools` option). Legacy path leaves this undefined.
   */
  extraDisallowedTools?: readonly string[];
  /** Legacy: 50; cc: omitted (cost-cap is enforced at the runner level). */
  maxTurns?: number;
  /** Legacy: 5.0; cc: omitted. */
  maxBudgetUsd?: number;
  /** Override the default SubagentStart hook payload (cc path uses Unicode-hardened sanitize + ccPath: true). */
  subagentStartPayloadOverride?: SubagentStartPayloadOverride;
  /**
   * Cancellation surface for the SDK iterator and any in-flight HTTP
   * fetch / hook callbacks (`abortController?: AbortController` per
   * `node_modules/@anthropic-ai/claude-agent-sdk/sdk.d.ts:816`). Wired
   * by `startAgentSession` in `agent-runner.ts` so user-initiated Stop
   * propagates beyond the for-await loop boundary
   * (feat-abort-conversation-web PR1, plan §1.6).
   */
  abortController?: AbortController;
  /**
   * Opt in to the L3 phase-surface hint (#5772 lever 1, ADR-070). When true, a
   * fail-open `PostToolUse(Skill)` hook injects the current phase's additive
   * surface hint as `additionalContext`. ONLY the cc-soleur-go Concierge router
   * (the eval-covered workflow-routing path) sets this; the legacy domain-leader
   * runner leaves it undefined (no workflow-phase concept), so the fail-CLOSED
   * deferred lever 2 never inherits a "both-callers-always-on" default. Additive
   * hint only — never touches `canUseTool`/`disallowedTools`.
   */
  enablePhaseSurfaceHint?: boolean;
  /**
   * Opt in to the declarative `context_queries` context-injection hook (#6046,
   * ADR-086 — the web-parity port of the CLI `.claude/hooks/skill-context-queries.sh`).
   * When true, a fail-open `PostToolUse(Skill)` hook resolves the invoked skill's
   * SKILL.md `context_queries:` frontmatter to committed `knowledge-base/`
   * artifacts and injects a POINTER (a Read-directive) as `additionalContext`.
   * Registered INDEPENDENTLY of `enablePhaseSurfaceHint` (both use matcher
   * "Skill"; the SDK delivers both `additionalContext` values). ONLY the
   * cc-soleur-go Concierge router sets this; the legacy domain-leader runner
   * leaves it undefined so the AC5 drift snapshot stays byte-identical. Additive
   * pointer only — never touches `canUseTool`/`disallowedTools`.
   */
  enableContextQueries?: boolean;
  /**
   * #4671 / ADR-287 — when true AND `webEgress` is present (the only way the built-in
   * WebFetch is enabled for a hosted session), a fail-open `PostToolUse(WebFetch)` hook
   * classifies fetched content with the heuristic scorer and ANNOTATES flagged results
   * (`additionalContext`). Resolved per session from the `untrusted-content-classify`
   * Flagsmith flag by the cc dispatcher; crons never pass `webEgress`, so they are
   * untouched. Annotate-only: never blocks. The same flag (with web egress) also gates the
   * static framing notes after `gh` Bash reads, successful or failed, and chat-attachment reads (#11076,
   * #10194): three hooks. Outside this builder, and without web egress, the same Flagsmith flag also
   * labels long-PDF text in prompts and board write results (ADR-287 addendum 2026-12-28).
   */
  enableUntrustedContentClassify?: boolean;
  /**
   * #4671 / ADR-287 — subordinate to `enableUntrustedContentClassify` (a no-op without
   * it). When true the same hook also rewrites a FLAGGED WebFetch result into the
   * data-only envelope via `updatedToolOutput`. Resolved from the `untrusted-content-wrap`
   * flag. The single PostToolUse output rewriter (a second one would compete
   * last-write-wins, ADR-287); the two framing notes are additive and never rewrite.
   */
  enableUntrustedContentWrap?: boolean;
  /** Metadata-only telemetry context for the WebFetch hook and the two framing hooks (never content). */
  untrustedContentTelemetry?: { workspaceId?: string; sessionId?: string };
  /**
   * TR3 tool-attempt telemetry (#5843, ADR-070 amendment). When set, this single
   * fail-open `PreToolUse` hook (minted per query by `createToolAttemptCollector`
   * in the cc dispatcher) is registered as a SEPARATE, matcher-less PreToolUse
   * entry — matcher-less so it captures the FULL tool surface (`Skill`/`Task`/
   * `mcp__*`/`Read`/`Bash`/...), not just the sandbox subset. ONLY the
   * cc-soleur-go path passes it (its `flush()` fires from `handleCcCloseQuery`);
   * the legacy runner leaves it undefined so the AC5 drift snapshot stays
   * byte-identical. Never mutates `canUseTool`/`disallowedTools`; the collector's
   * hook always returns `{}` (observe-only). Passed as the hook (not a boolean)
   * because the paired `flush()` handle must escape to the close chokepoint.
   */
  toolAttemptPreToolUseHook?: HookCallback;
  /**
   * SDK-native skill scope (sdk.d.ts:1867 — `skills?: string[] | 'all'`). When
   * set, ONLY the listed skills are loaded into the main-session system prompt;
   * every other discovered skill is hidden from the model's context (a context
   * filter, not a sandbox). Omit to load every discovered skill (the Command
   * Center default). The support persona passes `["kb-search"]`
   * (`SUPPORT_SKILLS_OPTION`) as the PRIMARY scope lever, paired with the
   * `createCanUseTool` default-deny for the emit-a-non-loaded-skill case.
   * feat-wire-concierge-support-chat Phase 3; ADR-113.
   */
  skills?: string[];
}

/** The Bash family after trim + lower-casing: bare `bash`, or `bash(...)` with optional whitespace before the paren. */
const BASH_FAMILY_RE = /^bash(\s*\(|$)/;

/** An offending allowedTools entry is echoed in the error at most this many characters (it is a server-built string). */
const ENTRY_ECHO_MAX = 120;

/**
 * #11303 — fail-closed second line of defence behind `buildAllowedTools`.
 *
 * The SDK auto-approves a bare `allowedTools` entry BEFORE it consults `canUseTool`, so a gated platform tool (or the bare
 * server entry `mcp__soleur_platform`, or `mcp__*`, or a rule-content form such as `...email_send(*)`) in this list silently
 * removes its review gate. Allowlist, not denylist: any entry that looks like an MCP entry after trimming and lower-casing
 * must be (a) an exact FQN that passes the shared keep-rule `isPreApprovable` (looked up with no trimming or normalising), or
 * (b) a valid plugin wildcard (`parsePluginWildcard`); everything else throws. The Bash family (`Bash`, `Bash(...)`, any
 * case) throws too: a pre-approved Bash skips the Bash review gate. Entries that are not MCP or Bash entries (`Read`,
 * `WebFetch`, ...) pass; a full non-MCP allowlist is a follow-up. `permissionMode` may only be undefined or `"default"`:
 * `bypassPermissions`, `acceptEdits`, `dontAsk` and `plan` all decide before `canUseTool`. The message names the offending
 * entry only (a server-controlled string), never a tool input.
 */
export function assertAllowedToolsPreApprovalSafe(args: {
  allowedTools?: readonly string[];
  permissionMode?: SDKOptions["permissionMode"];
}): void {
  if (args.permissionMode !== undefined && args.permissionMode !== "default") {
    throw new Error(
      `buildAgentQueryOptions: permissionMode ${JSON.stringify(String(args.permissionMode).slice(0, 40))} would pre-approve tools ahead of canUseTool; only "default" is allowed`,
    );
  }
  for (const entry of args.allowedTools ?? []) {
    const normalised = entry.trim().toLowerCase();
    if (BASH_FAMILY_RE.test(normalised)) {
      throw new Error(
        `buildAgentQueryOptions: allowedTools entry would pre-approve Bash ahead of canUseTool: ${JSON.stringify(entry.slice(0, ENTRY_ECHO_MAX))}`,
      );
    }
    // #12585 (CTO R6) — a SandboxNetworkAccess entry would pre-approve sandboxed hosts ahead of the deny-only arm.
    if (normalised === "sandboxnetworkaccess" || normalised.startsWith("sandboxnetworkaccess(")) {
      throw new Error(
        `buildAgentQueryOptions: allowedTools entry would pre-approve SandboxNetworkAccess ahead of canUseTool: ${JSON.stringify(entry.slice(0, ENTRY_ECHO_MAX))}`,
      );
    }
    if (!normalised.startsWith("mcp__")) continue;
    if (!isPreApprovable(entry) && parsePluginWildcard(entry) === null) {
      throw new Error(
        `buildAgentQueryOptions: allowedTools entry would pre-approve a tool ahead of canUseTool: ${JSON.stringify(entry.slice(0, ENTRY_ECHO_MAX))}`,
      );
    }
  }
}

/**
 * Build the canonical SDK Options object both consumers pass to
 * `query({ prompt, options })`. The returned object is structurally
 * identical for shared fields; divergent fields originate from `args`.
 *
 * Drift-guard: `agent-runner-query-options.test.ts` snapshots the
 * shared-field stable serialization. A field drop here trips that test.
 */
export function buildAgentQueryOptions(
  args: AgentQueryOptionsArgs,
  // biome-ignore lint/suspicious/noExplicitAny: SDK Options has many optional fields not all present in our subset
): SDKOptions & Record<string, any> {
  // First, and on the one path every session shares: none starts in production unless the CLI is made to use the bwrap shim
  // (agent-shim-enforcement.ts). The callers check earlier too, to save the setup work.
  assertShimEnforced();
  // #11303 — before any side effect (temp dirs, env): a pre-approval that would skip canUseTool fails the session start.
  assertAllowedToolsPreApprovalSafe(args);
  // #11637 PR-3e: the credential deny census is keyed on the forwarder, so without it these hosts would open uncensused; and a
  // session that holds a token is not a refused one. With `brokerLive`, buildAgentSandboxConfig throws.
  if (args.uncredentialedGithubReads === true && (args.webEgress === undefined || args.ghToken)) {
    throw new Error("buildAgentQueryOptions: uncredentialedGithubReads needs the egress forwarder and no token");
  }
  const subagentOverride = args.subagentStartPayloadOverride;
  const sanitizeFn = subagentOverride?.sanitizer ?? defaultSubagentSanitize;
  const extraLogFields = subagentOverride?.extraLogFields ?? {};
  const logMessage = subagentOverride?.logMessage ?? "Subagent started";
  const worktreeEnterHint = createWorktreeEnterHintHook(args.workspacePath);
  // #11076, #10194 / ADR-287: one instance (it holds no state) for both events; no entry without web egress and the flag.
  const ghFramingEntry =
    args.webEgress && args.enableUntrustedContentClassify
      ? [{ matcher: "Bash", hooks: [createGhBashFramingHook({ ...args.untrustedContentTelemetry })] }]
      : [];

  // Loaded-gun guard, computed ONCE (Slice A + Slice B). Both factories source
  // args.pluginPath from getPluginPath() (an absolute /app/ platform path).
  // assertTrustedPluginPath throws LOUDLY if a future regression threads a
  // connected-repo workspace path — which would both (a) re-execute the
  // untrusted repo's hooks.json in-process AND (b) inject an untrusted
  // CLAUDE_PLUGIN_ROOT the deployed skills would shell out to. Validating BEFORE
  // buildAgentEnv (below) means an untrusted value fails CLOSED — it can never
  // reach the agent env NOR the plugins: binding of a live dispatch (AC7b).
  // Test-tolerant (mirrors getPluginPath's VITEST/NODE_ENV=test bypass).
  const trustedPluginPath = assertTrustedPluginPath(args.pluginPath);

  // ADR-113 — cwd + sandbox write-set derived from the ONE mode value so a docs
  // cwd can never pair with a non-empty write-set. Support runs at the trusted,
  // boot-validated plugin root (read-only); Command Center at the workspace.
  const resolvedCwd =
    args.mode.cwdSource === "plugin" ? trustedPluginPath : args.workspacePath;
  const sandboxReadOnly = args.mode.sandboxWrite === "none";
  // ADR-113 — support containment: obscure the internal `knowledge-base/`
  // (confidential operator KB) from the read-only support session. The deployed
  // repo root is the plugin root's grandparent (`getPluginPath()` =
  // `<root>/plugins/soleur`), so the internal KB is `<root>/knowledge-base`. Only
  // computed for the support (read-only) mode; Command Center passes nothing.
  const denyReadExtra = sandboxReadOnly
    ? [path.resolve(trustedPluginPath, "..", "..", "knowledge-base")]
    : undefined;

  // biome-ignore lint/suspicious/noExplicitAny: SDK Options is a wide union; partial-shape build avoids re-asserting every key
  // #5863 (arm F): flag-gated mountns-only outer wrap around the whole CLI
  // process — the only boundary that covers the file-tool tier. The flag is
  // read per spawn (dispatch-time), so in-flight sessions keep their birth
  // mount table and a flip only affects new spawns.
  const outerWrap = outerWrapEnabled(
    args.workspaceId ?? path.basename(args.workspacePath),
  );

  // The session env is built once so the outer wrap reads the same HOME
  // the child receives (narrow `~/.claude` binds key off it).
  const agentEnv = buildAgentEnv(args.credential, args.serviceTokens, {
    ghToken: args.ghToken,
    // In-sandbox raw-git credential path (item 1). The askpass token IS the
    // installation token (`ghToken`); `buildAgentEnv` injects the GIT_* set
    // only when BOTH the path and token are present (both-or-nothing).
    gitAskpassScriptPath: args.gitAskpassScriptPath,
    gitInstallationToken: args.ghToken,
    // Deployed plugin root → CLAUDE_PLUGIN_ROOT for the agent's `bash`
    // shell-outs (Slice B). The assertTrustedPluginPath-validated value (an
    // absolute /app/ platform path) is threaded so the deployed skills'
    // bare `"${CLAUDE_PLUGIN_ROOT}/…"` anchors (ADR-179 A18) run the platform copy, never
    // the untrusted connected-repo copy. Proven to reach the bwrap-sandboxed
    // bash via env inheritance (F2, AC7a — plugin-root-propagation gate).
    pluginPath: trustedPluginPath,
    // feat-open-web-egress (#9534) — per-session credentialed proxy env.
    // Set only for the entitled+verified dispatch (see field doc); beats
    // the ambient allowlist copy inside buildAgentEnv.
    egressProxy: args.webEgress,
    // #11637 PR-3b2: the flag-on row (stand-in, CA copy, per-session NO_PROXY); undefined => today's env.
    ...(args.brokerLive
      ? { brokerLive: { brokerPlaceholder: args.brokerLive.brokerPlaceholder, caBundlePath: args.brokerLive.caBundlePath, noProxy: args.brokerLive.noProxy } }
      : {}),
    // #10445: per-tenant CLI temp base; the sandbox config denies its shared root.
    claudeTmpDir: agentSessionTmpDir(args.workspaceId ?? path.basename(args.workspacePath)),
    // #10455 (a): the resolved `agent-sandbox-unix-deny` flag (default OFF). The SAME value feeds the
    // sandbox config below, and `checkSeccompAgreement` checks the pair before the query is built.
    sandboxUnixDeny: args.sandboxUnixDeny,
  });
  applyModelRelay(agentEnv);
  const buildAgentEnvHome = agentEnv.HOME ?? "/home/soleur";

  const opts: any = {
    cwd: resolvedCwd,
    model: args.model ?? AGENT_DEFAULT_MODEL,
    permissionMode: args.permissionMode ?? "default",
    // settingSources: [] — defense-in-depth alongside `patchWorkspacePermissions`.
    // Prevents the SDK from loading `.claude/settings.json` whose
    // `permissions.allow` would bypass `canUseTool` (chain step 4 before step 5).
    settingSources: [],
    // Load-bearing for the SDK `tool_progress` mid-tool heartbeats that re-arm
    // the per-block idle watchdog in BOTH runners (soleur-go-runner.ts:2194 and
    // agent-runner.ts:1901). Flipping this off silently stops those heartbeats
    // and resurrects premature `runner_runaway` on long single-tool turns.
    includePartialMessages: true,
    disallowedTools: [
      // feat-open-web-egress (#9534) — WebFetch drops out ONLY when the
      // workspace grant resolved true AND the forwarder is live (the
      // webEgress handle's presence IS the Phase-0-verified condition —
      // the spike confirmed in-process WebFetch honors process-env
      // HTTP_PROXY). WebSearch stays disallowed in Phase A (server-side
      // tool; needs no egress and coupling it to the grant is scope creep).
      ...(args.webEgress
        ? CANONICAL_DISALLOWED_TOOLS.filter((t) => t !== "WebFetch")
        : CANONICAL_DISALLOWED_TOOLS),
      ...(args.extraDisallowedTools ?? []),
    ],
    systemPrompt: args.systemPrompt,
    env: agentEnv,
    // Sandbox literal lives in `buildAgentSandboxConfig` so legacy + cc
    // share the same shape — identical except for the derived
    // `network.allowedDomains` below (drift-guarded by
    // `agent-runner-helpers.test.ts`).
    //
    // A token always brings GitHub egress with it, same family as the
    // askpass both-or-nothing guard in buildAgentEnv: an entitled
    // installation token without network egress is the #5041-followup bug
    // (in-sandbox gh dead at the proxy with `Post "...": Forbidden`).
    // Egress without a token: a live broker chain's inject hosts, and a
    // refused broker session's `uncredentialedGithubReads` (#11637 PR-3e),
    // so that public repositories stay readable with the flag on. The legacy
    // startAgentSession passes neither → its sandbox stays fully closed.
    sandbox: buildAgentSandboxConfig(args.workspacePath, {
      sandboxUnixDeny: args.sandboxUnixDeny,
      allowGithubEgress: Boolean(args.ghToken) || args.uncredentialedGithubReads === true,
      // ADR-113 — support persona runs read-only (allowWrite:[]) so a
      // cwd=pluginPath session cannot write into the shared platform plugin root.
      readOnly: sandboxReadOnly,
      // ADR-113 — obscure the internal knowledge base from support (tool-level).
      denyReadExtra,
      // feat-open-web-egress (#9534) — credential quarantine for the
      // entitled session (envVars deny census + denyRead additions).
      // Derived from the live handle, never a separately-threaded flag.
      allowWebEgress: args.webEgress !== undefined,
      // #11637 PR-3b2: set only when the flag read on / the chain is live; absent keys keep the config byte-identical.
      ...(args.brokerChainRoot ? { brokerChainRoot: args.brokerChainRoot } : {}),
      ...(args.brokerLive ? { brokerLiveHosts: args.brokerLive.injectHosts } : {}),
    }),
    // Loaded-gun guard: both factories source args.pluginPath from getPluginPath()
    // (an absolute /app/ platform path). assertTrustedPluginPath fails LOUDLY if a
    // future regression threads a connected-repo workspace path here — which would
    // silently re-execute the untrusted repo's hooks.json in-process (the
    // connected-repo-shadow security hole this PR closes). Test-tolerant.
    plugins: [{ type: "local" as const, path: trustedPluginPath }],
    ...(outerWrap
      ? {
          spawnClaudeCodeProcess: makeSandboxedSpawn(
            sandboxReadOnly
              ? // Support persona: nothing under the workspaces root is bound;
                // cwd is the plugin root and the CLI runs read-only there.
                {
                  sessionId: args.sessionId,
                  cwd: resolvedCwd,
                  pluginPath: trustedPluginPath,
                  home: buildAgentEnvHome,
                }
              : {
                  sessionId: args.sessionId,
                  workspacePath: args.workspacePath,
                  cwd: resolvedCwd,
                  pluginPath: trustedPluginPath,
                  home: buildAgentEnvHome,
                },
          ),
        }
      : {}),
    hooks: {
      PreToolUse: [
        {
          // LS and NotebookEdit added for #891 path validation.
          // NotebookRead included defensively (SDK may route via Read).
          // Support persona (sandboxReadOnly) is excluded from baked provider-pack reads (#14052).
          matcher: "Read|Write|Edit|Glob|Grep|LS|NotebookRead|NotebookEdit|Bash",
          hooks: [
            createSandboxHook(args.workspacePath, {
              allowProviderReads: !sandboxReadOnly,
            }),
          ],
        },
        // TR3 tool-attempt telemetry (#5843, ADR-070). Separate gated entry — NOT
        // a modification of the sandbox matcher (preserves the AC5 drift snapshot).
        // Matcher-less so it captures the FULL surface (`Skill`/`Task`/`mcp__*`/
        // `Read`/`Bash`/...) — the sandbox regex above only lists the fs/exec
        // subset. Observe-only + fail-open (always returns `{}`). cc-only opt-in.
        ...(args.toolAttemptPreToolUseHook
          ? [{ hooks: [args.toolAttemptPreToolUseHook] }]
          : []),
        // #14551: deny-only. `EnterWorktree({name})` never reaches canUseTool, so the verdict runs here too.
        { matcher: "EnterWorktree|ExitWorktree", hooks: [createWorktreeToolGuardHook(args.workspacePath)] },
      ],
      // Defense-in-depth: log subagent spawns for audit visibility.
      // If a future SDK version stops routing subagent tool calls
      // through canUseTool, these logs provide evidence. See #910.
      SubagentStart: [
        {
          hooks: [
            async (input: unknown) => {
              const subInput = input as Record<string, unknown>;
              log.info(
                {
                  sec: true,
                  agentId: sanitizeFn(subInput.agent_id),
                  agentType: sanitizeFn(subInput.agent_type),
                  ...extraLogFields,
                },
                logMessage,
              );
              return {};
            },
          ],
        },
      ],
      // PostToolUse hooks (all fail-open; none touches the tool floor. All but the
      // optional WebFetch hook below are observe/additive-only; that one may also, behind a
      // flag, REWRITE a flagged WebFetch result via updatedToolOutput — ADR-287):
      //   - ALWAYS: the #4826 git-lock marker mirror (matcher "Bash"). Observe-only;
      //     re-emits the in-sandbox SOLEUR_GIT_LOCK_*/"worktree wedge" markers to the
      //     server-side logger (→ Better Stack + Sentry breadcrumb), closing ADR-081's
      //     "blind sandbox stdout, not mirrored to any queryable sink" gap. Path-agnostic
      //     (a wedge can happen on any dispatch), so it is unconditional, not opt-in.
      //   - Flag-gated (web egress AND the classify flag): a second matcher "Bash" entry that adds
      //     the static github data-only note after read-style `gh` commands, and a matcher "Read"
      //     entry that adds the attachment note after a read under `attachments/` (#11076). Additive
      //     `additionalContext` only; neither rewrites, so the single-rewriter rule below holds. The gh
      //     note is also registered on PostToolUseFailure below (#10194).
      //   - Per-caller opt-ins (matcher "Skill"), each additive `additionalContext`:
      //     the L3 phase-surface hint (#5772 lever 1, ADR-070) and the declarative
      //     context_queries injection (#6046, ADR-086). Both use matcher "Skill"; the SDK
      //     runs parallel matching hooks and delivers both values. Only the cc-soleur-go
      //     Concierge router opts in.
      PostToolUse: [
        // The second hook (#14551) names the EnterWorktree call that helps after a git command failed on the read-only
        // .git/worktrees. Additive only.
        { matcher: "Bash", hooks: [createGitLockMarkerHook(args.workspacePath), worktreeEnterHint] },
        // #11076 / ADR-287 addenda — static data-only framing notes after read-style `gh` commands
        // run through Bash and after reads of chat attachments. SEPARATE entries (the git-lock entry
        // above is untouched), under the same predicate as the WebFetch hook below. Annotate-only:
        // they never rewrite output.
        ...(args.webEgress && args.enableUntrustedContentClassify
          ? [
              ...ghFramingEntry,
              {
                matcher: "Read",
                hooks: [
                  createAttachmentReadFramingHook({
                    ...args.untrustedContentTelemetry,
                    workspacePath: args.workspacePath,
                  }),
                ],
              },
            ]
          : []),
        ...(args.enablePhaseSurfaceHint
          ? [{ matcher: "Skill", hooks: [createPhaseSurfaceHook()] }]
          : []),
        ...(args.enableContextQueries
          ? [{ matcher: "Skill", hooks: [createContextQueriesHook(args.workspacePath)] }]
          : []),
        // #4671 / ADR-287 — heuristic injection scan of WebFetch results. Installed only
        // when the session actually has web egress (WebFetch is otherwise disallowed) AND
        // the per-session classify flag is on. Exactly ONE hook may emit
        // `updatedToolOutput`; this is it.
        ...(args.webEgress && args.enableUntrustedContentClassify
          ? [
              {
                matcher: "WebFetch",
                hooks: [
                  createUntrustedContentHook({
                    wrap: args.enableUntrustedContentWrap === true,
                    ...args.untrustedContentTelemetry,
                  }),
                ],
              },
            ]
          : []),
        // #11637 PR-3b2 (F1, R11): the chain notice, once per generation and agent; additive only.
        ...(args.egressChainNoticeHook ? [{ matcher: "Bash", hooks: [args.egressChainNoticeHook] }] : []),
      ],
      // #11637 PR-3b2 (F1): a git or gh that failed because the chain died still reaches the notice. Same shared instance.
      // #14551: the worktree hint is needed there too, on every session.
      PostToolUseFailure: [
        { matcher: "Bash", hooks: [worktreeEnterHint, ...(args.egressChainNoticeHook ? [args.egressChainNoticeHook] : [])] },
        // #10194: a failed gh read gets the same note.
        ...ghFramingEntry,
      ],
    },
    canUseTool: args.canUseTool,
  };

  if (args.resumeSessionId) opts.resume = args.resumeSessionId;
  // SDK-native skill scope. Set ONLY when provided so the Command Center /
  // legacy default (load every skill) stays byte-identical and off the T4
  // drift snapshot. Support passes `["kb-search"]`.
  if (args.skills !== undefined) opts.skills = args.skills;
  if (args.mcpServers !== undefined) opts.mcpServers = args.mcpServers;
  if (args.allowedTools !== undefined) opts.allowedTools = args.allowedTools;
  if (args.maxTurns !== undefined) opts.maxTurns = args.maxTurns;
  if (args.maxBudgetUsd !== undefined) opts.maxBudgetUsd = args.maxBudgetUsd;
  if (args.abortController !== undefined) opts.abortController = args.abortController;

  // #10455 (a): spawn-time agreement, FAIL-SAFE (ADR-075 addendum 2026-10-19). The selector in `env` and the
  // posture recorded on `sandbox` were derived from the same arguments a few lines above. A disagreement
  // is mirrored to Sentry and never thrown: a throw here would fail every tenant query start, and the
  // weaker posture is today's base artifact. The only correction is TOWARD the base artifact: an
  // unixdeny selector on a session that is not variant-eligible (e.g. an ambient incident-time
  // SOLEUR_BWRAP_SECCOMP_BPF equal to the unixdeny path on an egress session, which would break the SDK's
  // socat UNIX-CONNECT bridges). Never the other direction.
  const disagreement = checkSeccompAgreement(opts.env, opts.sandbox);
  if (disagreement) {
    // Debounced: a persistent disagreement (an ambient override on every egress session) would otherwise emit one
    // warning per query for every tenant. `global` is an in-process dedup token, never emitted.
    mirrorWarnWithDebounce(
      null,
      { feature: "agent-sandbox", op: "seccomp-agreement", message: disagreement },
      "global",
      "agent-sandbox-seccomp-agreement",
    );
  }
  const posture = sandboxPostureOf(opts.sandbox);
  const variantEligible = posture !== undefined && usesUnixDenyArtifact(posture.hasEgress, posture.unixDenyFlag);
  if (isSameArtifactPath(opts.env[SECCOMP_SELECTOR_ENV], unixdenyArtifactPath()) && !variantEligible) {
    opts.env[SECCOMP_SELECTOR_ENV] = SECCOMP_BASE_ARTIFACT;
  }
  return opts;
}

// ---------------------------------------------------------------------------
// Boot self-probe — is the outer-wrap interpose wired into
// buildAgentQueryOptions output? (#5863 T3.4)
//
// Failure mode this covers (plan Observability): "SDK stops calling
// spawnClaudeCodeProcess (silent unwrapped spawn)". What we control is the
// install half — flag on must produce a real `spawnClaudeCodeProcess` on the
// options object — so the probe builds REAL options against a throwaway
// workspace and asserts the key. The per-session `op:"tenant-outer-wrap"`
// log is the complementary proof the wrap actually ran; binary reachability
// is folded into the in-image canary replay instead of a redundant probe row.
// ---------------------------------------------------------------------------

export interface OuterWrapInterposeProbe {
  /** AGENT_OUTER_WRAP=1 (the rollout flag read at probe time). */
  flagOn: boolean;
  /** opts.spawnClaudeCodeProcess came back as a function. */
  installed: boolean;
  /** !flagOn || installed — flag-off is a legal posture, not a failure. */
  ok: boolean;
  error?: string;
}

/**
 * Measure — never throw — the interpose wiring. When the rollout flag is
 * set, builds canonical options for a throwaway workspace (real
 * `buildAgentQueryOptions` → real `outerWrapEnabled` → real
 * `makeSandboxedSpawn` argv construction) and asserts
 * `opts.spawnClaudeCodeProcess` came back as a function. An allowlisted
 * cohort rollout probes with the allowlist's first entry so the measurement
 * reflects a workspace that IS in the cohort. `env`/`deps` are injection
 * seams for tests.
 */
export function probeOuterWrapInterpose(
  env: Record<string, string | undefined> = process.env,
  deps: {
    buildOptions?: typeof buildAgentQueryOptions;
    pluginPath?: string;
    makeWorkspace?: () => string;
  } = {},
): OuterWrapInterposeProbe {
  const flagOn = env.AGENT_OUTER_WRAP === "1";
  if (!flagOn) return { flagOn, installed: false, ok: true };

  const root = (deps.makeWorkspace ?? (() => mkdtempSync(path.join(tmpdir(), "aow-interpose-"))))();
  // The flag is process-global at dispatch by design — the build reads
  // process.env, so the probe applies the flag env it was handed, then
  // restores. Boot-time single-threaded: no concurrent spawn can observe it.
  const prevFlag = process.env.AGENT_OUTER_WRAP;
  const prevAllow = process.env.AGENT_OUTER_WRAP_WORKSPACES;
  process.env.AGENT_OUTER_WRAP = "1";
  try {
    // A cohort allowlist means "only THESE workspaces wrap" — probe with a
    // member so the measured arm is the one the rollout will actually take.
    const allowed = env.AGENT_OUTER_WRAP_WORKSPACES?.split(",")
      .map((s) => s.trim())
      .filter(Boolean)[0];
    // Mirror the INJECTED env exactly — an omitted allowlist must DELETE an
    // ambient process.env value, not leak it into the measured build.
    if (env.AGENT_OUTER_WRAP_WORKSPACES === undefined) {
      delete process.env.AGENT_OUTER_WRAP_WORKSPACES;
    } else {
      process.env.AGENT_OUTER_WRAP_WORKSPACES = env.AGENT_OUTER_WRAP_WORKSPACES;
    }
    const build = deps.buildOptions ?? buildAgentQueryOptions;
    const opts = build({
      workspacePath: root,
      workspaceId: allowed ?? "boot-interpose-probe",
      pluginPath: deps.pluginPath ?? getPluginPath(),
      mode: resolveWorkspaceMode("command_center"),
      // The probe never spawns — the credential is a structural dummy and
      // only flows into the composed env map.
      credential: { value: "boot-interpose-probe", scheme: "api_key" },
      serviceTokens: {},
      systemPrompt: "boot interpose probe",
      canUseTool: (async () => ({
        behavior: "allow" as const,
        updatedInput: {},
      })) as CanUseTool,
    });
    const installed =
      typeof (opts as { spawnClaudeCodeProcess?: unknown }).spawnClaudeCodeProcess ===
      "function";
    return { flagOn, installed, ok: installed };
  } catch (err) {
    return { flagOn, installed: false, ok: false, error: String(err) };
  } finally {
    if (prevFlag === undefined) delete process.env.AGENT_OUTER_WRAP;
    else process.env.AGENT_OUTER_WRAP = prevFlag;
    if (prevAllow === undefined) delete process.env.AGENT_OUTER_WRAP_WORKSPACES;
    else process.env.AGENT_OUTER_WRAP_WORKSPACES = prevAllow;
    try {
      rmSync(root, { recursive: true, force: true });
    } catch {
      // best-effort cleanup — tmpfs leak of one empty dir is not a finding.
    }
  }
}

/**
 * Emit the interpose verdict once at boot — same fork as
 * `verifyAgentSandboxHardening`: `log.info` + Sentry info on success, a
 * warnSilentFallback on a flagged-but-unwired build. Called un-awaited from
 * the server `listen` callback in production; never throws.
 */
export function verifyOuterWrapInterpose(): void {
  try {
    const p = probeOuterWrapInterpose();
    if (p.ok) {
      log.info(
        { feature: "agent-sandbox", op: "outer-wrap-selfprobe", ...p },
        p.flagOn
          ? "agent-sandbox: outer-wrap interpose installed (spawnClaudeCodeProcess wired)"
          : "agent-sandbox: outer-wrap flag off — interpose not expected",
      );
      if (p.flagOn) {
        // Only the flag-on arm mirrors to Sentry: flag-off is the shipped
        // default posture during dark-launch and must not create events.
        try {
          Sentry.captureMessage("agent sandbox outer-wrap interpose installed", {
            level: "info",
            tags: { event_type: "agent-sandbox-outer-wrap-probe" },
            extra: { ...p },
          });
        } catch {
          // Sentry must never break the probe.
        }
      }
      return;
    }
    warnSilentFallback(null, {
      feature: "agent-sandbox",
      op: "outer-wrap-selfprobe",
      message:
        "agent sandbox outer-wrap self-probe: flag on but spawnClaudeCodeProcess missing from buildAgentQueryOptions output",
      extra: { ...p },
    });
  } catch (err) {
    warnSilentFallback(err, {
      feature: "agent-sandbox",
      op: "outer-wrap-selfprobe",
      message: "agent sandbox outer-wrap self-probe threw",
    });
  }
}
