import { RUN_REPORT_CRONS } from "./_cron-run-reports";
import {
  countFilingDenials,
  countNewRuleDenials,
  countPermissionDenials,
  emitCronFilingDenyMarker,
  type NewRuleId,
} from "@/server/cron-filing-deny-marker";
import { execFileSync, spawn } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { lstat, mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { basename, dirname, isAbsolute, join, sep } from "node:path";
import { NonRetriableError } from "inngest";
import { isDeepStrictEqual } from "node:util";
import { createInterface } from "node:readline";
import { reportSilentFallback, warnSilentFallback } from "@/server/observability";
import { CRON_GIT_CONFIG_PIN, agentGitConfigReadable, withCronGitConfigPin, xdgGitResidualPresent } from "@/server/host-git";
import { CLI_EFFORT_FALLBACK_NEEDLE } from "@/server/inngest/model-tiers";
import {
  upsertRoutineRunProgress,
  heartbeatRoutineRunProgress,
  HEARTBEAT_INTERVAL_MS,
} from "@/server/inngest/routine-run-progress";
import {
  buildAuthenticatedCloneUrl,
  DeployInProgressError,
  deployLeaseAgeMsIfFresh,
  formatTailForSentry,
  redactToken,
  REPO_OWNER,
  resolveCronWorkspaceRoot,
  warnIfCronWorkspaceLowOnDisk,
  type HandlerArgs,
} from "./_cron-shared";
import {
  emitClaudeCostMarker,
  type CaptureStatus,
} from "@/server/claude-cost-marker";
import { budgetFlags } from "@/server/inngest/cron-budgets";
import { SUBAGENT_LIMIT_ENV } from "@/server/agent-env";
import { assertTrustedPluginPath, getPluginPath } from "@/server/plugin-path";
import * as spawnFs from "./_cron-spawn-fs";
import { deriveWriteRoots } from "../cron-bash-allowlist-hook.mjs";
import { UNTRUSTED_PREAMBLES } from "@/server/untrusted-content";

export interface SpawnResult {
  ok: boolean;
  exitCode: number | null;
  signal: NodeJS.Signals | null;
  abortedByTimeout: boolean;
  durationMs: number;
  // Bounded tail of the child's stderr (redacted), so a non-zero exit is
  // self-diagnosing in Sentry. The line-by-line pino stream goes to app stdout,
  // which Vector does NOT ship to Better Stack — capturing the tail here is the
  // only path that reaches Sentry. #4714 follow-up (roadmap/content silent
  // non-zero exits were undiagnosable: app stdout is not in the log warehouse).
  // Optional: a spawn that never started (ENOENT) or a synthetic result has none.
  stderrTail?: string;
  // Bounded tail of the child's stdout (redacted). `claude --print` writes its
  // max-turns notice to STDOUT, not stderr — that notice previously reached only
  // logger.info (app stdout), which Vector does NOT ship to Better Stack, so a
  // turn-exhaustion exit was red-on-the-monitor but not self-diagnosing without
  // SSH. Capturing the tail here folds the notice into the scheduled-output-missing
  // Sentry extra alongside stderrTail. #4773 (follow-up to #4714/#4770).
  // Optional, same as stderrTail.
  stdoutTail?: string;
  // #cost-attribution (plan Phase 2 / ADR-033 I5): the claude CLI's own
  // authoritative per-run cost + usage + model, parsed from the final `result`
  // JSON event when the spawn requests `--output-format json`. All optional so a
  // parse failure / old text format degrades to `undefined` (fail-open, never
  // fatal), and synthetic results (makeThrewSpawnResult) need not carry them.
  costUsd?: number;
  usage?: {
    input_tokens: number;
    output_tokens: number;
    cache_read_input_tokens: number;
    cache_creation_input_tokens: number;
  };
  model?: string | null;
  // #8611: the result event's own verdict, so a run stopped by its per-run
  // `--max-budget-usd` cap (subtype `error_max_budget_usd`) is distinguishable
  // from a clean exit by classifyEvalFatal, not only by the Better Stack marker.
  isError?: boolean;
  subtype?: string;
  numTurns?: number;
  // Set when the last answer was refused or cut: the agent's edits may be half made.
  unfinishedStop?: string;
  // #7122 — the run's final assistant message (the `result` event's text), for a
  // cron whose handler validates and publishes it (community-monitor's JSON draft).
  // Redacted with the child redactor, capped at FINAL_MESSAGE_CAP_BYTES CUT FROM THE
  // HEAD (never tail-sliced: a cut tail is not parseable and cannot signal oversize),
  // with `finalMessageTruncated` saying whether the cap bit. Both are `undefined` for a
  // run that produced no `result` event or whose event carried no string `result`
  // (e.g. `error_max_turns`), so "absent" is distinguishable from an empty string.
  // makeThrewSpawnResult carries neither.
  finalMessage?: string;
  finalMessageTruncated?: boolean;
  // #7122 — EVERY permission denial in the result event (not only filings, which
  // `filingDenials` counts) and the denied tool classes from a closed vocabulary
  // (tool names only; see countPermissionDenials). `undefined` without a result event.
  permissionDenialCount?: number;
  deniedTools?: string[];
  // #12824 — the read-only plugin mount's `.seed-complete` tag changed while the child ran (a deploy reseed),
  // so the child may have loaded files from two plugin versions. Set together with `ok: false`;
  // classifyEvalFatal treats it as fatal. Absent on every other result.
  pluginReseeded?: boolean;
}

// #5728 — synthetic SpawnResult for the silence-hole audit issue (#4960) when an
// output-aware handler's body THREW before claude-eval produced a real result.
// Shared by the cohort so the 6-field literal isn't copy-pasted 8× (the only
// field the type system can't pin against drift is the exitCode/durationMs
// values). Carries the cron name in stderrTail so the FAILED issue is
// self-diagnosing. Returns the exact Pick that ensureScheduledAuditIssue reads.
export function makeThrewSpawnResult(
  cronName: string,
): Pick<
  SpawnResult,
  "exitCode" | "signal" | "abortedByTimeout" | "durationMs" | "stdoutTail" | "stderrTail"
> {
  return {
    exitCode: -1,
    signal: null,
    abortedByTimeout: false,
    durationMs: 0,
    stdoutTail: "",
    stderrTail: `${cronName} threw before claude-eval completed`,
  };
}

// #cost-attribution (plan Phase 2). Parsed shape of the claude CLI's final
// `{"type":"result",…}` event (Phase-0 probe pinned the field names live):
// `total_cost_usd` is top-level, the token counts live under `usage`, and the
// model id is the KEY of `modelUsage` (there is NO top-level `model` field).
export interface ParsedEvalResult {
  cost: {
    costUsd?: number;
    usage?: SpawnResult["usage"];
    model: string | null;
    // #8611 — whether the run FAILED (budget cap, credit, max turns) and why. `null` when the
    // CLI omitted the field or sent a malformed value; never passed through unvalidated.
    isError: boolean | null;
    subtype: string | null;
    numTurns: number | null;
    unfinishedStop: string | null;
  };
  // The human-readable `result` text (the CLI's final assistant output OR, on
  // an API error, the error message). Folded into stdoutTail so the I8
  // credit/auth/spawn-fault classifier still sees the error string under the
  // JSON output format (arch P1-A).
  resultText: string;
  // #8076 — filing-shaped PreToolUse denials from the event's
  // `permission_denials[]` (a hook deny lands there with the full command —
  // measured 2026-09-11). Command HEADS only; see cron-filing-deny-marker.ts.
  filingDenials: { count: number; commands: string[]; fieldPresent: boolean };
  // #7122 — all denials, by closed tool class (see SpawnResult.permissionDenialCount).
  allDenials: { permissionDenialCount: number; deniedTools: string[] };
  // #12757 — denials by the rules #12757 added (closed rule ids and counts only; never
  // the command or the path, which can carry tokens). Only rules with a count appear.
  newRuleDenials: Partial<Record<NewRuleId, number>>;
  // #7122 — the `result` text ONLY when the event carried a string; `resultText`
  // above stands in `""` (two characters) for an absent one, which a strict consumer
  // must not mistake for a message.
  finalMessage: string | undefined;
}

const UNFINISHED_STOPS = ["refusal", "max_tokens", "model_context_window_exceeded", "schema_enforcement_failed"];

/** The CLI ends a cut run on `stop_sequence` and names the cut in `api_error`. Max turns is not in the list. */
function unfinishedStopOf(r: { stop_reason?: unknown; api_error?: unknown }): string | null {
  if (r.api_error === "max_output_tokens") return "max_tokens";
  return UNFINISHED_STOPS.find((stop) => stop === r.stop_reason) ?? null;
}

/**
 * Parse one CLI stdout line as the final `result` event, fail-open. Returns
 * `null` for a non-JSON line or any non-`result` event (the substrate then
 * preserves the legacy raw-tail behavior). Pure — unit-tested against fixtures
 * without spawning a child (AC4).
 */
export function parseClaudeResultLine(
  line: string,
  // #12824 — the run's write roots, so a `write-outside-roots` deny is counted (id only, never the path).
  writeRoots: readonly string[] | null = null,
): ParsedEvalResult | null {
  let parsed: unknown;
  try {
    parsed = JSON.parse(line);
  } catch {
    return null;
  }
  if (
    !parsed ||
    typeof parsed !== "object" ||
    (parsed as { type?: unknown }).type !== "result"
  ) {
    return null;
  }
  const r = parsed as {
    total_cost_usd?: number;
    usage?: {
      input_tokens?: number;
      output_tokens?: number;
      cache_read_input_tokens?: number;
      cache_creation_input_tokens?: number;
    };
    modelUsage?: Record<string, unknown>;
    result?: unknown;
    permission_denials?: unknown;
    is_error?: unknown;
    subtype?: unknown;
    num_turns?: unknown;
    stop_reason?: unknown;
    api_error?: unknown;
  };
  return {
    // `fieldPresent` splits "no denials" from "the CLI stopped emitting the
    // array" — absent and empty both count 0, and only one of them is good news.
    filingDenials: {
      ...countFilingDenials(r.permission_denials),
      fieldPresent: Array.isArray(r.permission_denials),
    },
    allDenials: countPermissionDenials(r.permission_denials),
    newRuleDenials: countNewRuleDenials(r.permission_denials, writeRoots),
    finalMessage: typeof r.result === "string" ? r.result : undefined,
    cost: {
      costUsd:
        typeof r.total_cost_usd === "number" ? r.total_cost_usd : undefined,
      usage: r.usage
        ? {
            input_tokens: r.usage.input_tokens ?? 0,
            output_tokens: r.usage.output_tokens ?? 0,
            cache_read_input_tokens: r.usage.cache_read_input_tokens ?? 0,
            cache_creation_input_tokens:
              r.usage.cache_creation_input_tokens ?? 0,
          }
        : undefined,
      model: Object.keys(r.modelUsage ?? {})[0] ?? null,
      isError: typeof r.is_error === "boolean" ? r.is_error : null,
      // A closed token shape, so no free text (and no newline) can ride into a log line.
      subtype:
        typeof r.subtype === "string" && /^[a-z_]{1,64}$/.test(r.subtype)
          ? r.subtype
          : null,
      numTurns:
        Number.isInteger(r.num_turns) && (r.num_turns as number) >= 0
          ? (r.num_turns as number)
          : null,
      unfinishedStop: unfinishedStopOf(r),
    },
    resultText:
      typeof r.result === "string"
        ? r.result
        : JSON.stringify(r.result ?? ""),
  };
}

/**
 * Resolve the positive `capture_status` for the per-run marker (plan obs P1):
 * a timeout wins, else a parsed cost is `ok`, else `parse-error` when a JSON-
 * shaped result line was seen but did not parse to a usable event ("capture
 * broke"), else `no-result-event` (no result emitted at all). Pure — unit-tested
 * (AC4). `sawUnparsedResultLine` defaults false so the legacy 2-arg callers/tests
 * keep the prior ok|no-result-event|timeout behavior.
 */
export function resolveEvalCaptureStatus(
  abortedByTimeout: boolean,
  evalCost: ParsedEvalResult["cost"] | null,
  sawUnparsedResultLine = false,
): CaptureStatus {
  if (abortedByTimeout) return "timeout";
  if (evalCost) return "ok";
  return sawUnparsedResultLine ? "parse-error" : "no-result-event";
}

export const KILL_ESCALATION_MS = 5_000;

// #7122 P2-2 — how long the spawn waits, after the child's `exit`, for its stdout/stderr
// pipes to be read to the end. Node can emit `exit` while the pipe still holds the final
// `result` line; resolving on `exit` alone lost that line (a lost community draft is a
// rejected day). Bounded: a grandchild that inherited the pipe must not hold the run open.
export const STDIO_CLOSE_WAIT_MS = 2_000;

// Hard ceiling on captured child stderr — a pathological process must not OOM
// the worker. 8 KiB comfortably holds a git fatal: line + a few hints.
export const STDERR_CAP_BYTES = 8192;

// Hard ceiling on captured child stdout. The max-turns notice is a few hundred
// bytes; the cap is a pathological-OOM ceiling (a runaway --print could stream
// unbounded stdout), same rationale and value as STDERR_CAP_BYTES.
export const STDOUT_TAIL_CAP_BYTES = 8192;

// #7122 — ceiling on SpawnResult.finalMessage. The community draft is one line of
// compact JSON (well under 4 KiB); 16 KiB leaves headroom for drift while still
// bounding what a runaway or injected message can push into step output.
export const FINAL_MESSAGE_CAP_BYTES = 16 * 1024;

export function resolveClaudeBin(): string {
  const override = process.env.CLAUDE_BIN;
  if (override && existsSync(override)) return override;

  const candidates = [
    "/app/node_modules/.bin/claude",
    join(process.cwd(), "node_modules/.bin/claude"),
    join(process.cwd(), "apps/web-platform/node_modules/.bin/claude"),
  ];
  for (const candidate of candidates) {
    if (existsSync(candidate)) return candidate;
  }
  throw new Error(
    `claude binary not found in any known location: ${candidates.join(", ")}. ` +
      "Set CLAUDE_BIN env var to override.",
  );
}

// #12757 (CTO H1/H4) — transition latches for the two git-config probes, shared by both chokepoints (spawnSimple and
// the spawnClaudeEval env). A latch fires once on ok→bad and re-arms when the probe reads ok again, so a cached "ok"
// never outlives the file (learning 2026-10-12). Module-level: one report per transition per process, not per spawn.
let cronGitIdentityBad = false;
let cronGitXdgPresent = false;
/** Test seam: a vitest retry or a failed row must not inherit a latch left set by an earlier row. */
export function resetCronGitProbeLatchesForTest(): void {
  cronGitIdentityBad = false;
  cronGitXdgPresent = false;
}

/**
 * Probe the identity file and the XDG residual before a cron spawn; report a transition to Sentry. Never blocks the
 * spawn and never throws. The payload carries no path and no file contents.
 */
function probeCronGitConfig(): void {
  try {
    const readable = agentGitConfigReadable();
    if (!readable && !cronGitIdentityBad) {
      reportSilentFallback(null, {
        feature: "cron-claude-eval",
        op: "cron-git-config-pin",
        message: "agent git identity file missing or unreadable; cron git commits will fail with Author identity unknown",
      });
    }
    cronGitIdentityBad = !readable;
    const xdg = xdgGitResidualPresent();
    if (xdg && !cronGitXdgPresent) {
      reportSilentFallback(null, {
        feature: "cron-claude-eval",
        op: "cron-git-xdg-config-present",
        message: "$HOME/.config/git/ignore or attributes exists; git reads it whatever the pin says",
      });
    }
    cronGitXdgPresent = xdg;
  } catch {
    // A probe must never block a spawn (both probes catch internally; this guards the report path).
  }
}

export function spawnSimple(
  cmd: string,
  args: string[],
  opts: { cwd?: string; env?: NodeJS.ProcessEnv } = {},
): Promise<{
  exitCode: number | null;
  signal: NodeJS.Signals | null;
  stderr: string;
}> {
  probeCronGitConfig();
  return new Promise((resolve) => {
    // Capture stderr (stdin/stdout stay ignored). Without this, a non-zero
    // exit — e.g. `git clone` exit 128 — discarded the only line that says
    // WHY (auth/network/DNS), leaving Sentry with an opaque exit code. The
    // caller folds this into the thrown error so the next failure is
    // self-diagnosing (cq-silent-fallback-must-mirror-to-sentry).
    const child = spawn(cmd, args, {
      stdio: ["ignore", "ignore", "pipe"],
      cwd: opts.cwd,
      // #12757 — no caller env can name another global gitconfig; a caller's stricter /dev/null is kept (F-A).
      env: withCronGitConfigPin(opts.env ?? process.env),
    });
    let stderr = "";
    if (child.stderr) {
      child.stderr.setEncoding("utf-8");
      child.stderr.on("data", (chunk: string) => {
        // Exact cap (slice on assignment) — appending whole chunks could
        // overshoot the ceiling by up to one chunk's length.
        if (stderr.length < STDERR_CAP_BYTES) {
          stderr = (stderr + chunk).slice(0, STDERR_CAP_BYTES);
        }
      });
    }
    child.on("exit", (exitCode: number | null, signal: NodeJS.Signals | null) => {
      resolve({ exitCode, signal, stderr: stderr.trim() });
    });
    child.on("error", (err: Error) => {
      resolve({ exitCode: -1, signal: null, stderr: err.message });
    });
  });
}

// =============================================================================
// Cron containment — hook-primary deny-by-default (v3.1 / #5018, #5000, #5004)
// =============================================================================
// #5000/#5004: when the cloud runner's bwrap cannot acquire unprivileged user
// namespaces (kernel `apparmor_restrict_unprivileged_userns` drift, #4928/#4932),
// the OS bash sandbox is unavailable and every `Bash` tool call inside
// `claude --print` fails → the cron self-reports FAILED (#4978/#4988). The host
// sysctl pin (#4932) recurred 4 days later, so the durable fix removes the cron's
// dependency on unprivileged userns: `sandbox.enabled:false` (host-independent).
//
// But disabling the sandbox removes the only thing containing headless bash.
// Phase-0 probes (committed AC0 evidence; re-verified on the prod-pinned CLI
// 2.1.79) proved that with the sandbox off, headless `claude --print` does NOT
// fail-close non-allowlisted commands via `--allowedTools`/`defaultMode` — only
// an explicit `permissions.deny` rule OR a PreToolUse hook blocks, and an
// unhooked tool class / a crashed hook FAILS OPEN. (The v1 `bypassPermissions`
// approach was P1-blocked as a credential-exfil vector; that token MUST NOT
// reappear.) So containment is the deny-by-default PreToolUse hook
// (`cron-bash-allowlist-hook.mjs`), registered per-spawn under a `*` catch-all
// matcher by buildCronEvalSettings(). This base overlay is inert — the hook is
// the control. See knowledge-base/.../2026-06-08-fix-cron-sandbox-hook-primary-containment-plan.md.

// Per-cron Bash command allowlists for the containment hook. Each entry is a
// command PREFIX at sub-command granularity (`gh issue list`, NOT `gh issue`);
// the hook matches a Bash command's DEQUOTED leading verb-phrase against these
// and denies anything else (plus all secret-reads / egress / interpreters /
// substitution / argument-injection, regardless of the allowlist). A cron ABSENT
// from this map (or mapped to []) is fully fail-closed → its bash is denied → it
// self-reports FAILED → Tier-2 (egress firewall) restores it. Only crons whose
// entire command surface is a finite allowlist are Tier-1.
export const ISSUE_CREATOR_BASH_ALLOWLIST = [
  "gh issue list",
  "gh issue create",
  "gh label list",
  "gh label create",
];

// #7122 — the ONLY Bash surface of cron-community-monitor: thirteen read-only router
// invocations, each a COMPLETE LITERAL command. The old entry allowlisted the whole
// router prefix, which also admitted `bsky post`, `linkedin post-content` and
// `x post-tweet` (inert only because the per-platform *_ALLOW_POST env guards are
// absent from buildSpawnEnv: an env convention, not a structural control), plus
// `gh issue create|comment|list` and `gh label create|list` (publication verbs, and a
// `--jq env` dump of the spawn environment into the agent's own context). The
// handler now publishes from a validated draft, so the agent needs none of them.
//
// EXACT-LITERAL semantics. For a cron carrying the `no-file-tools` directive the hook
// matches each `;`/`&&` segment against ONE of these lines token for token: same token
// count, every token identical, no trailing argument of any kind. The single
// variable token is the placeholder `<uint>`, which matches `^(0|[1-9][0-9]*)$` (a
// canonical non-negative decimal; `08` would reach bash arithmetic as an octal
// literal). The earlier prefix semantics left `hn mentions --query <any word>` open,
// and an agent holding member content in its context could leak it word by word
// through that query to a third-party search API. The fixed `--query soleur` /
// `--limit 20` / `50` / `1` arguments are the ones the prompt uses; a prompt edit must
// edit this list in the same change (cron-community-monitor-allowlist.test.ts G2-8
// runs every prompt command through the REAL hook). The charset layer (every token in
// [A-Za-z0-9._:=@/+-]) still runs as a second layer, and the platform scripts
// validate numeric operands themselves (#7122 P1-A).
//
// `discord members` (a payload of up to 1000 member objects; the member count comes
// from guild-info's approximate count), `hn trending` (no schema field consumes it)
// and `linkedin fetch-activity` (feeds no schema field; the script keeps the verb)
// are NOT in this list.
// allow[0] MUST be a complete command that RUNS: runHookSelfTest executes it verbatim.
export const COMMUNITY_ROUTER_READ_VERBS: readonly string[] = [
  "bash <plugin-root>/skills/community/scripts/community-router.sh platforms",
  "bash <plugin-root>/skills/community/scripts/community-router.sh discord guild-info",
  "bash <plugin-root>/skills/community/scripts/community-router.sh discord channels",
  "bash <plugin-root>/skills/community/scripts/community-router.sh discord messages <uint> 50",
  "bash <plugin-root>/skills/community/scripts/community-router.sh x fetch-metrics",
  "bash <plugin-root>/skills/community/scripts/community-router.sh bsky get-metrics",
  "bash <plugin-root>/skills/community/scripts/community-router.sh linkedin fetch-metrics",
  "bash <plugin-root>/skills/community/scripts/community-router.sh github activity 1",
  "bash <plugin-root>/skills/community/scripts/community-router.sh github contributors 1",
  "bash <plugin-root>/skills/community/scripts/community-router.sh github discussions 1",
  "bash <plugin-root>/skills/community/scripts/community-router.sh github repo-stats 1",
  "bash <plugin-root>/skills/community/scripts/community-router.sh github fetch-interactions 1",
  "bash <plugin-root>/skills/community/scripts/community-router.sh hn mentions --query soleur --limit 20",
];

// #7122 — crons whose allow file carries the `no-file-tools` directive: the hook then
// denies Read, Glob, Grep, Write, Edit, MultiEdit, Task, Agent and Skill (NotebookEdit
// hits the hook's catch-all deny regardless). The agent holds Bash and nothing else:
// it cannot overwrite an allowlisted script and then run it with the whole spawn env,
// and it cannot read a secret path a deny-list failed to anticipate (a recursive
// `Grep{path:"/",glob:"proc/*/environ"}` and `Glob{pattern:"**/.git/config",path:"/tmp"}`
// both pass the path deny-list). Per-cron, never global: every other cron keeps its
// tools. `buildAllowlistLines` is the directive's only producer.
export const CRON_NO_FILE_TOOLS: readonly string[] = ["cron-community-monitor"];

// #7122 — the CLI-level second layer for the same cron: removes the nine tools (and
// NotebookEdit) from the model's pool, including the sub-agent route that otherwise
// rests on hook inheritance. The hook directive above is the LOAD-BEARING layer: no
// cron spawn passed `--disallowedTools` before this one, and how the flag composes
// with a hook `allow` cannot be proved offline. Consumed by cron-community-monitor.ts.
export const COMMUNITY_DISALLOWED_TOOLS =
  "Read,Glob,Grep,Write,Edit,MultiEdit,NotebookEdit,Task,Agent,Skill";

export const CRON_BASH_ALLOWLISTS: Record<string, string[]> = {
  "cron-roadmap-review": [
    "gh issue list",
    "gh issue view",
    "gh issue create",
    "gh issue edit",
    "gh issue close",
    "gh issue comment",
    "gh pr list",
    "gh pr create",
    "gh pr comment",
    "gh api repos/jikig-ai/soleur/",
    "gh api repos/soleur-ai/soleur/",
    "gh label list",
    "gh label create",
    "git status",
    "git add",
    "git commit",
    "git checkout",
    "git switch",
    // `git push` (not `git push origin`) so flagged forms match — `git push -u
    // origin <branch>`, `git push origin HEAD`. The hook's gitVerbReason is the
    // origin-only enforcer (denies any push to a non-origin remote), so the
    // broader prefix is safe and the auto-fix-PR path (#5004 AC4c) is not
    // silently denied on its `-u` flag.
    "git push",
    "git rev-parse",
  ],
  // #5046 PR-2 Phase 2.C — the two Task-class audit crons restored by the
  // relax-minimal hook share one issue-creator surface (single const so the
  // two cannot drift apart). Issue-creators only: NO git verbs (their
  // prompts forbid commits/pushes), NO `gh api` (F4a: arbitrary-method API
  // access defeats the exfil defense), NO raw egress binaries. `gh label`
  // covers first-run label bootstrap. Pipes stay metachar-denied; the
  // prompts instruct pipe-free cap checks and --body-file (not env vars).
  "cron-agent-native-audit": ISSUE_CREATOR_BASH_ALLOWLIST,
  "cron-legal-audit": ISSUE_CREATOR_BASH_ALLOWLIST,
  // #5199 — cron-ux-audit's bash surface is issue-creator only. The
  // /soleur:ux-audit SKILL emits `gh issue list`/`gh issue create`/`gh label`
  // (verified at Phase 0). It also documents a `gh api … -f body=…` screenshot
  // attach (SKILL.md §7) — DELIBERATELY EXCLUDED here (same F4a rationale as the
  // two audit crons above: arbitrary-method `gh api` defeats the exfil defense).
  // The cron uploads screenshots to the Supabase ux-audit-artifacts bucket
  // separately (uploadFindings), so the attach is redundant; the issue still
  // files via `gh issue create --body-file`. The Playwright tools ux-audit needs
  // are mcp__* (NOT bash) — see CRON_MCP_ALLOWLISTS.
  "cron-ux-audit": ISSUE_CREATOR_BASH_ALLOWLIST,
  // #5199 — the 7 restored mergeMode:"auto" PR-flow crons. Persistence runs
  // node-side via safeCommitAndPr (git/gh-pr verbs are FORBIDDEN by every
  // prompt AND excluded here — cron-safe-commit-parity.test.ts invariant 3).
  // NO `gh api` (F4a). Eleventy builds defer to CI (decision A) → no
  // `npx @11ty/eleventy` / validate-*.sh. Each entry is evidence-gated to the
  // handler prompt + the /soleur:* SKILL it invokes.
  //
  // growth-audit (cron-growth-audit.ts): Step 5 `gh issue create`, Step 5.5
  // dedup `gh issue list` + tracking `gh issue create`/`gh issue view`/
  // `gh issue edit`. Bespoke (keeps issue view/edit beyond the issue-creator
  // shared const).
  "cron-growth-audit": [
    "gh issue list",
    "gh issue create",
    "gh issue view",
    "gh issue edit",
    "gh label list",
    "gh label create",
  ],
  // growth-execution (cron-growth-execution.ts): only `gh issue create` after
  // decision A drops the eleventy build + validate-seo.sh — pure issue-creator
  // surface.
  "cron-growth-execution": ISSUE_CREATOR_BASH_ALLOWLIST,
  // competitive-analysis (cron-competitive-analysis.ts): only `gh issue create`;
  // the SKILL's competitive-intelligence agent uses WebSearch/WebFetch tools
  // (no bash). Pure issue-creator surface.
  "cron-competitive-analysis": ISSUE_CREATOR_BASH_ALLOWLIST,
  // seo-aeo-audit (cron-seo-aeo-audit.ts): only `gh issue create` after
  // decision A drops the eleventy build + validate-seo.sh/validate-csp.sh (the
  // validate scripts take a built `_site` arg, unreachable in the
  // node_modules-free clone). Pure issue-creator surface.
  "cron-seo-aeo-audit": ISSUE_CREATOR_BASH_ALLOWLIST,
  // architecture-diagram-sync (cron-architecture-diagram-sync.ts): only
  // `gh issue create` for the weekly summary; diagram edits persist handler-side
  // via safeCommitAndPr (prompt forbids git/gh-pr verbs). Pure issue-creator surface.
  "cron-architecture-diagram-sync": ISSUE_CREATOR_BASH_ALLOWLIST,
  // content-generator (cron-content-generator.ts): only `gh issue create`;
  // prompt explicitly forbids a local eleventy build. Skills delegate via Task
  // (no inline bash). Pure issue-creator surface.
  "cron-content-generator": ISSUE_CREATOR_BASH_ALLOWLIST,
  // campaign-calendar (cron-campaign-calendar.ts): dedup `gh issue list`,
  // `gh issue comment`, `gh issue create`, heartbeat `gh issue close`.
  // `git log` OMITTED (depth-1 clone makes it unreliable; the SKILL offers a
  // filename-date fallback). Bespoke.
  "cron-campaign-calendar": [
    "gh issue list",
    "gh issue view",
    "gh issue create",
    "gh issue comment",
    "gh issue close",
    "gh label list",
    "gh label create",
  ],
  // community-monitor (cron-community-monitor.ts): the thirteen read-only router
  // invocations and NOTHING else (#7122) — see COMMUNITY_ROUTER_READ_VERBS. The
  // router's child curl/gh-api are grandchild OS processes gated by the egress
  // firewall, NOT this hook. No gh verb: the handler upserts the issue.
  "cron-community-monitor": [...COMMUNITY_ROUTER_READ_VERBS],
  // #5199 (final) — cron-bug-fixer, the LAST Tier-2-deferred cron and the widest
  // bash surface. UNLIKE the 7 auto-crons above, bug-fixer's commit lives in the
  // fix-issue SKILL (NOT safeCommitAndPr), so this entry legitimately INCLUDES
  // git/gh-pr PERSISTENCE verbs (cron-safe-commit-parity invariant 3 exempts it —
  // it sits in EXEMPT, not MIGRATED_ALL). Each verb is evidence-gated to the
  // EXACT form fix-issue/SKILL.md emits (re-verified at /work); LITERAL forms
  // only (the SKILL was rewritten in Phase 3.5 to drop eval/$VAR/$(...)/pipe).
  // allow[0] MUST be a bare-prefix verb (`gh issue view`) — runHookSelfTest runs
  // it through the real hook and REQUIRES allow before the agent spawns.
  // EXCLUDED: `gh api` (F4a — arbitrary-method API defeats the exfil defense);
  // `gh pr merge` (auto-merge is armed node-side via runAutoMergeGate's GraphQL
  // mutation, a PERSISTENCE_PREFIX forbidden form); `eval`/`node -e`/raw curl
  // (interpreters/egress the hook denies by design); `./node_modules/.bin/vitest run` (#12824 — code the
  // agent can write, run below the hook). `git config`/`git remote`/
  // `git ls-remote` are NOT here — gitVerbReason denies them unconditionally
  // (token-bearing remote URL).
  "cron-bug-fixer": [
    "gh issue view", // SKILL Phase 1 — gh issue view <N> --json …
    "gh issue comment", // SKILL Phase 6 — failure-handler comment
    "gh issue edit", // SKILL Phase 6 — gh issue edit <N> --add-label bot-fix/attempted
    "gh pr create", // SKILL Phase 5 — gh pr create --title … --body-file <path>
    "gh pr edit", // SKILL Phase 5.5 — gh pr edit <N> --add-label …
    "git status", // SKILL Phase 5 — git status --porcelain
    "git add", // SKILL Phase 5 — git add -- <literal-path> (blanket forms hook-denied)
    "git commit", // SKILL Phase 5 — git commit -m …
    "git checkout", // branch creation only: gitVerbReason admits `git checkout [-q] -b <branch>` (#11076 K1')
    "git worktree", // SKILL Phase 3/6 — git worktree add … / remove …
    "git branch", // SKILL Phase 6 — git branch -D … (cleanup)
    "git push", // SKILL Phase 5 — git push -u origin … (origin-only via gitVerbReason)
    // #12824 — the read-only deployed plugin copy, never the clone's editable tree (the agent can Write
    // the clone, so a clone path here was a write-then-execute route with the spawn env).
    "bash <plugin-root>/skills/git-worktree/scripts/worktree-manager.sh", // SKILL Phase 3
    // #12824 (CTO S1, R5/A4 reversed) — NO code-exec verb: `./node_modules/.bin/vitest run` ran test files
    // the agent had just written, below the hook, with the spawn env. bug-fixer now opens a fix without a
    // local test baseline; its prompt (cron-bug-fixer.ts fixIssuePrompt) tells the agent to skip fix-issue's
    // test phases, and CI runs the suite on the PR.
  ],
  // #8611 — the two crons that moved from an inline spawn onto spawnClaudeEval (for the
  // single-flight guard and the cost marker). They spawn in the server cwd, NOT through
  // setupEphemeralWorkspace, so no cron-allow.txt is written for them and the hook does not
  // read these rows today: the live enforcement is the CLI `--allowedTools` in each cron's
  // CLAUDE_CODE_FLAGS. Each row mirrors that list verb-for-verb (pinned by
  // cron-claude-eval-mcp-flags.test.ts), so moving either cron onto a workspace later is safe.
  "cron-daily-triage": ["gh issue list", "gh issue view", "gh issue edit", "gh issue comment"],
  "cron-follow-through-monitor": [
    "gh issue list",
    "gh issue view",
    "gh issue edit",
    "gh issue comment",
    "gh issue close",
    "gh label create",
  ],
};

// #5199 — per-cron mcp__* allowance for the containment hook. The relax-minimal
// hook denies every mcp__* tool by default (its catch-all); a cron listed here
// gets EXACTLY the named mcp__* tools, delivered via the same per-cron
// `cron-allow.txt` file (the hook never sees cronName — see
// cron-bash-allowlist-hook.mjs `parseAllowlist`). `navigateOriginEnv` names the
// env var whose URL origin is the ONLY origin `mcp__playwright__browser_navigate`
// may load (the hook's URL-origin guard) — the load-bearing close on the
// secret-in-querystring-to-an-allowlisted-host exfil leg the content-blind
// egress firewall cannot see. A cron ABSENT from this map gets no mcp__* tools
// (the 2 issue-creator audit crons + roadmap-review stay fully mcp-denied).
export const CRON_MCP_ALLOWLISTS: Record<
  string,
  { tools: string[]; navigateOriginEnv?: string }
> = {
  // The 5 Playwright tools declared in cron-ux-audit.ts CLAUDE_CODE_FLAGS.
  "cron-ux-audit": {
    tools: [
      "mcp__playwright__browser_navigate",
      "mcp__playwright__browser_take_screenshot",
      "mcp__playwright__browser_resize",
      "mcp__playwright__browser_close",
      "mcp__playwright__browser_wait_for",
    ],
    navigateOriginEnv: "NEXT_PUBLIC_APP_URL",
  },
};

// #8076 / ADR-216 addendum — the run-report directive. A cron whose run
// completion is verified by its own scheduled issue MUST file it, so the
// substrate issues `run-report-label <label>` into the per-spawn cron-allow.txt
// (the agent can neither read nor write that file) and the containment hook
// honours it as exit 0 of the filing gate iff a REAL --label token equals it.
// DERIVED from the leaf, never hand-copied: `_cron-run-reports.ts` is the
// single source and `cron-run-report-labels-parity.test.ts` binds it to the
// `resolveOutputAwareOk` call sites. Absent for every other cron.
//
// #7122: AGENT-filed rows only. A handler-filed row (`filer: "handler"`, community-
// monitor) never gets the directive: its agent holds no `gh` verb, and
// `runHookSelfTest` would otherwise abort every spawn probing a filing the agent
// must not be able to make. The row stays in the leaf for the sweeper and the
// measurement mirror.
export const CRON_RUN_REPORT_LABELS: Readonly<Record<string, string>> =
  Object.freeze(
    Object.fromEntries(
      RUN_REPORT_CRONS.filter((r) => r.filer === "agent").map((r) => [r.fn, r.label]),
    ),
  );

/**
 * The exact lines the substrate writes into `.claude/cron-allow.txt` for a
 * cron: bash prefixes first, then the directive lines the hook's
 * `parseAllowlist` understands (`mcp-allow`, `navigate-origin`,
 * `run-report-label`, `no-file-tools`). Pure, so the delivery contract is unit-testable without
 * a clone. Throws when an mcp cron's navigate origin cannot be resolved — the
 * unguarded form is the exfil vector the origin pin exists to close.
 */
export function buildAllowlistLines(
  cronName: string,
  allow: readonly string[],
  env: Readonly<Record<string, string | undefined>>,
  // #12824 — the resolved read-only plugin root (resolveCronPluginRoot). A parameter, not a lookup, so
  // this stays pure; null for a cron whose lines carry no PLUGIN_ROOT_TOKEN (a token then throws).
  pluginRoot: string | null = null,
): {
  lines: string[];
  navigateOrigin: string | null;
  runReportLabel: string | null;
  noFileTools: boolean;
} {
  const mcpEntry = CRON_MCP_ALLOWLISTS[cronName];
  let navigateOrigin: string | null = null;
  const lines = allow.map((line) =>
    pluginRoot === null ? line : line.replaceAll(PLUGIN_ROOT_TOKEN, pluginRoot),
  );
  if (mcpEntry) {
    for (const tool of mcpEntry.tools) lines.push(`mcp-allow ${tool}`);
    if (mcpEntry.navigateOriginEnv) {
      const raw = env[mcpEntry.navigateOriginEnv];
      try {
        navigateOrigin = raw ? new URL(raw).origin : null;
      } catch {
        navigateOrigin = null;
      }
      if (!navigateOrigin) {
        // Refuse to relax browser_navigate without a resolvable origin pin — the
        // unguarded form is the exfil vector this whole mechanism exists to close.
        throw new Error(
          `[${cronName}] cannot resolve navigate-origin from env ` +
            `${mcpEntry.navigateOriginEnv} (value: ${raw ?? "<unset>"}) — refusing ` +
            `to relax mcp browser_navigate without an origin pin. Aborting cron.`,
        );
      }
      lines.push(`navigate-origin ${navigateOrigin}`);
    }
  }
  const runReportLabel = CRON_RUN_REPORT_LABELS[cronName] ?? null;
  if (runReportLabel) lines.push(`run-report-label ${runReportLabel}`);
  // #7122 — a bare flag line (the hook's NO_FILE_TOOLS_DIRECTIVE). Written only here.
  const noFileTools = CRON_NO_FILE_TOOLS.includes(cronName);
  if (noFileTools) lines.push("no-file-tools");
  // #12824 — fail closed on a line the substitution did not finish: a leftover token would reach the hook
  // as a literal no command matches, and a `$` would be a shell expansion inside an allowlist line.
  for (const line of lines) {
    if (line.includes(PLUGIN_ROOT_TOKEN) || line.includes("$")) {
      throw new NonRetriableError(
        `[${cronName}] allowlist line not fully substituted (${PLUGIN_ROOT_TOKEN} or $ left): ${line.slice(0, 120)}. Aborting cron.`,
      );
    }
  }
  return { lines, navigateOrigin, runReportLabel, noFileTools };
}

// =============================================================================
// #12824 — cron plugin root: the read-only deployed copy, never the clone
// =============================================================================
// Before #12824 every plugin-loading cron passed `--plugin-dir plugins/soleur`, which resolves against
// the depth-1 clone — a tree the agent can Write. A plugin hook or allowlisted script edited in-run then
// ran with the whole spawn env (paths 1 and 3 of #12824). The root is now the `:ro` bind of the image's
// vendored copy (`/app/shared/plugins/soleur`, ci-deploy.sh / cloud-init `_VOLS`), resolved here and
// nowhere else; there is no fallback to `/opt/soleur/plugin` (uid-1001 owned) or to the clone.

/** The placeholder an allowlist line carries where the resolved plugin root goes. */
export const PLUGIN_ROOT_TOKEN = "<plugin-root>";
/**
 * #12847 review — the crons that load the plugin (`spawnClaudeEval({ loadPlugin: true })`). Setup resolves the
 * read-only root for each, so a refusal fails the run in setup, where every handler posts an ok:false heartbeat,
 * rather than inside the claude-eval step. spawnClaudeEval refuses `loadPlugin: true` for a cron outside this set (test
 * fixtures reuse these names with `false`, so the reverse is not checked at runtime); the write-and-execute census
 * pins both directions against the discovered call sites. History: these crons used to pass
 * `--plugin-dir plugins/soleur`, the clone's own tracked tree (#4989, #5091); #12824 reversed that.
 */
export const CRON_PLUGIN_LOADERS: ReadonlySet<string> = new Set([
  "cron-agent-native-audit",
  "cron-architecture-diagram-sync",
  "cron-bug-fixer",
  "cron-campaign-calendar",
  "cron-competitive-analysis",
  "cron-content-generator",
  "cron-growth-audit",
  "cron-growth-execution",
  "cron-legal-audit",
  "cron-seo-aeo-audit",
  "cron-ux-audit",
  "event-ship-merge",
]);

/** True when the cron loads the plugin or its allowlist runs a script from the plugin root. */
export function cronUsesPluginRoot(cronName: string): boolean {
  return (
    CRON_PLUGIN_LOADERS.has(cronName) ||
    (CRON_BASH_ALLOWLISTS[cronName] ?? []).some((l) => l.includes(PLUGIN_ROOT_TOKEN))
  );
}

/** One wait before the single `.seed-complete` retry (a deploy reseeds the mount in place, CTO T1). */
export const SEED_RETRY_MS = 30_000;

export type CronPluginRootReason = "manifest-missing" | "seed-incomplete" | "writable" | "untrusted-path";

export class CronPluginRootError extends Error {
  constructor(
    readonly reason: CronPluginRootReason,
    detail: string,
  ) {
    super(
      `cron plugin root refused (${reason}): ${detail}. The plugin root must be a read-only mount; ` +
        `locally, bind-mount a copy :ro.`,
    );
    this.name = "CronPluginRootError";
  }
}

export interface CronPluginRoot {
  root: string;
  /** The `tag=` field of `.seed-complete` at resolve time (the whole line when it has none). Report extras only. */
  seedTag: string | null;
  /**
   * The whole trimmed `.seed-complete` text at resolve time: the reseed compare. ci-deploy.sh writes a fresh
   * `seeded <timestamp> tag=<tag>` line on every reseed, so a same-tag redeploy is detected too (#12847 escalation).
   */
  seedLine: string | null;
}

function seedTagOf(text: string | null): string | null {
  if (text === null) return null;
  const m = /\btag=(\S+)/.exec(text);
  return m ? m[1] : text.trim();
}

function seedLineOf(text: string | null): string | null {
  return text === null ? null : text.trim();
}

/**
 * Resolve the plugin root a cron spawn may load and run scripts from. Returns it only when it is the
 * trusted absolute root, holds `.claude-plugin/plugin.json` and `.seed-complete` (one retry after
 * SEED_RETRY_MS), and neither it nor `hooks/` is writable by this process (`EROFS`/`EACCES` only).
 * Throws CronPluginRootError otherwise. The candidate is a parameter so a test can feed an untrusted
 * path directly: getPluginPath() silently swaps a bad override for the default.
 */
export async function resolveCronPluginRoot(
  candidate: string = getPluginPath(),
  deps: { sleep?: (ms: number) => Promise<void> } = {},
): Promise<CronPluginRoot> {
  let root: string;
  try {
    root = assertTrustedPluginPath(candidate);
  } catch {
    throw new CronPluginRootError("untrusted-path", `${JSON.stringify(candidate)} is not under /app/`);
  }
  if (!isAbsolute(root)) {
    throw new CronPluginRootError("untrusted-path", `${JSON.stringify(root)} is not absolute`);
  }
  // The sentinel wait comes FIRST: a deploy reseed deletes the whole tree and then copies, so for most of that
  // window the manifest is missing too, and a manifest check ahead of the retry would refuse at once
  // (#12847 review). `.seed-complete` is written last, so once it exists the manifest must too.
  const sentinel = join(root, ".seed-complete");
  if (!spawnFs.pathExists(sentinel)) {
    await (deps.sleep ?? spawnFs.sleep)(SEED_RETRY_MS);
    if (!spawnFs.pathExists(sentinel)) {
      throw new CronPluginRootError("seed-incomplete", `${sentinel} absent after one retry`);
    }
  }
  if (!spawnFs.pathExists(join(root, ".claude-plugin", "plugin.json"))) {
    throw new CronPluginRootError("manifest-missing", `${root}/.claude-plugin/plugin.json does not exist`);
  }
  for (const p of [root, join(root, "hooks")]) {
    const probe = spawnFs.probeWritable(p);
    // Only EROFS (a :ro bind) and EACCES (a tree this uid cannot write) prove read-only. EPERM, ENOENT
    // or any other code is not proof, so it fails the same way a writable tree does.
    if (probe.writable || (probe.code !== "EROFS" && probe.code !== "EACCES")) {
      throw new CronPluginRootError("writable", `${p} is not read-only (W_OK probe: ${probe.code ?? "ok"})`);
    }
  }
  const seedText = spawnFs.readTextOrNull(sentinel);
  return { root, seedTag: seedTagOf(seedText), seedLine: seedLineOf(seedText) };
}

/**
 * resolveCronPluginRoot for a run: a refusal is reported once (op `cron-plugin-root-untrusted`) and
 * rethrown as NonRetriableError, so a configuration fault does not retry into repeated events.
 */
export async function resolveCronPluginRootOrFail(cronName: string): Promise<CronPluginRoot> {
  try {
    return await resolveCronPluginRoot();
  } catch (err) {
    if (!(err instanceof CronPluginRootError)) throw err;
    // null, not err: the logger mirrors an Error under `pino-mirror` first and the tagged capture is then
    // dropped as a duplicate, losing op/cron/reason (#8629).
    reportSilentFallback(null, {
      feature: "cron-claude-eval",
      op: "cron-plugin-root-untrusted",
      message: `cron plugin root refused (${err.reason}); the cron did not spawn`,
      tags: { cron: cronName, reason: err.reason },
      extra: { cron: cronName, reason: err.reason, detail: err.message }, // tags do not reach the Better Stack mirror
    });
    throw new NonRetriableError(err.message, { cause: err });
  }
}

/**
 * The claude argv, pure. `--plugin-dir <root>` goes before every caller flag, so it can never land after
 * a caller's trailing `--`; pluginRoot null emits none. Exported so tests and the write-and-execute
 * census read the real argv.
 */
export function buildClaudeArgv(
  pluginRoot: string | null,
  args: { flags: readonly string[]; prompt: string; budget: readonly string[] },
): string[] {
  const { flags, prompt, budget } = args;
  // #cost-attribution (plan Phase 2): request the CLI's structured result event when the caller has not
  // set `--output-format` (none do). See the comment at the spawn site.
  const outputFormatFlags = flags.some((f) => f === "--output-format") ? [] : ["--output-format", "json"];
  return [
    "--strict-mcp-config",
    // Untrusted-data caution for GitHub-sourced text (issue/PR/comment/CI-log) any
    // cron may read with gh. A system-prompt append, NOT a prompt prefix: several
    // crons pass a `/soleur:…` slash command as the prompt, and prepending text would
    // stop the CLI recognising it (and change the single-flight prompt key). Single
    // value, placed before `--print` and any variadic --allowedTools. #10194.
    "--append-system-prompt",
    UNTRUSTED_PREAMBLES.github,
    ...(pluginRoot === null ? [] : ["--plugin-dir", pluginRoot]),
    ...budget,
    ...outputFormatFlags,
    ...flags,
    prompt,
  ];
}

/** True when the flags hold `--model <value>` before the `--` separator (after it, everything is prompt text). */
function namesModel(flags: readonly string[]): boolean {
  const end = flags.indexOf("--");
  const options = end === -1 ? flags : flags.slice(0, end);
  const value = options[options.indexOf("--model") + 1];
  return options.includes("--model") && !!value && !value.startsWith("-");
}

/** True for a caller flag that names a plugin dir in either the `--plugin-dir X` or `--plugin-dir=X` form. */
export function isPluginDirFlag(flag: string): boolean {
  return flag === "--plugin-dir" || flag.startsWith("--plugin-dir=");
}

/**
 * #12824 (CTO S5) — command-level git config for every claude child, which outranks the clone's
 * `.git/config`: no repo hook runs, no fsmonitor command runs, and git never treats a planted bare repo
 * as the repository. The only `GIT_CONFIG_COUNT` setter under server/inngest (cron-spawn-git-config-pin.test.ts
 * row 4f); `server/agent-env.ts` sets its own for founder agent sessions, which no cron spawn uses.
 */
export const CRON_GIT_HARDENING: Readonly<Record<string, string>> = Object.freeze({
  GIT_CONFIG_COUNT: "3",
  GIT_CONFIG_KEY_0: "core.hooksPath",
  GIT_CONFIG_VALUE_0: "/dev/null",
  GIT_CONFIG_KEY_1: "core.fsmonitor",
  GIT_CONFIG_VALUE_1: "false",
  GIT_CONFIG_KEY_2: "safe.bareRepository",
  GIT_CONFIG_VALUE_2: "explicit",
});

// Inert base overlay. `sandbox.enabled:false` = the host-independence fix;
// `defaultMode:"default"` + `allow:[]` are inert (the hook is the boundary). The
// token "bypassPermissions" MUST NOT appear here (v1 P1-blocked exfil primitive).
export const DEFAULT_CLAUDE_SETTINGS = {
  permissions: {
    allow: [] as string[],
    defaultMode: "default",
  },
  sandbox: {
    enabled: false,
  },
};

// Relative-to-spawnCwd paths inside the clone. The hook ships via the git clone
// (a tracked file) — so a Write to it is scoped to the single ephemeral run
// (and denied by the hook's own Write/Edit guard).
export const HOOK_REL_PATH =
  "apps/web-platform/server/inngest/cron-bash-allowlist-hook.mjs";
const ALLOWLIST_REL_PATH = ".claude/cron-allow.txt";
// #11076 — the opt-in PostToolUse(Bash) gh-output framing hook (ADR-287 addendum 2026-11-12).
export const FRAMING_HOOK_REL_PATH =
  "apps/web-platform/server/inngest/cron-gh-output-framing-hook.mjs";

// Resolve `node` by ABSOLUTE path for the hook command. Relying on PATH lookup
// risks a PATH-drift fail-open (a cron whose buildSpawnEnv trims PATH → node not
// found → hook crashes → fail-open per probe D-new-1). Mirrors resolveClaudeBin.
export function resolveNodeBin(): string {
  const override = process.env.NODE_BIN;
  if (override && existsSync(override)) return override;
  if (process.execPath && existsSync(process.execPath)) return process.execPath;
  for (const c of ["/usr/local/bin/node", "/usr/bin/node"]) {
    if (existsSync(c)) return c;
  }
  return "node";
}

// #11076 — the single PostToolUse entry for the gh-output framing hook. The builder and
// runFramingHookSelfTest both use it, so the registered command and the probed binary
// match by construction.
function framingHookEntry(
  spawnCwd: string,
  nodeBin: string = resolveNodeBin(),
): { matcher: string; hooks: Array<{ type: string; command: string }> } {
  return {
    matcher: "Bash",
    hooks: [{ type: "command", command: `${nodeBin} ${join(spawnCwd, FRAMING_HOOK_REL_PATH)}` }],
  };
}

// Build the per-spawn settings overlay: the inert base + the deny-by-default
// hook under a `*` catch-all matcher (so NO tool class is unhooked — an unhooked
// class fails open per probe). The hook command is `<node> <hook> <allowlist>`,
// all absolute, so it is independent of the hook's runtime CWD.
//
// #11076 — `frameGhOutput === true` (strict) adds the PostToolUse(Bash) framing hook,
// which annotates gh read output as untrusted. Default off, and no caller passes it, so
// the default output is byte-identical to the builder before this option existed. The key
// is added conditionally: `PostToolUse: undefined` would serialise the same but leave an
// own key on the object.
/**
 * #12824 (CTO S3, measured in Phase 0.7g/0.7h) — memory files the CLI must never load for a cron. A nested
 * `CLAUDE.md` the agent writes inside the clone is loaded lazily after a Read in its directory, and its `@`-imports are
 * expanded into Anthropic-bound context: `@../.git/config` would put the clone's token-bearing remote URL there. The
 * CLI matches `claudeMdExcludes` (picomatch, absolute paths) against every memory file AND every file in its import
 * chain, so this drops nested memory files, any import under a `.git/` directory and any pseudo-filesystem import,
 * while the clone's root `CLAUDE.md` still loads. `settings.json` is write-protected, so the agent cannot widen it.
 */
export function cronClaudeMdExcludes(spawnCwd: string): string[] {
  // Joined from segments so the source never spells a slash-star pair (naive comment strippers in the
  // census tests would read it as a block comment).
  const g = (...parts: string[]) => parts.join("/");
  return [
    g(spawnCwd, "*", "**", "CLAUDE.md"),
    g(spawnCwd, "*", "**", "CLAUDE.local.md"),
    g(spawnCwd, "*", "**", ".claude", "rules", "**"),
    g("**", ".git", "**"),
    g("", "proc", "**"),
    g("", "sys", "**"),
    g("", "dev", "**"),
    // #12847 review (architecture P2) — an `@`-import is a read the containment hook never sees, so the
    // secret paths an import can reach are excluded here too. These globs approximate SECRET_PATH_PATTERNS
    // (picomatch globs cannot express every regex suffix form; `.claude/` stays loadable for the clone's
    // own rules, while the `.claude.json` state file is excluded). The seven entries above were measured
    // against the CLI (Phase 0.7h); none below was.
    g("", "run", "secrets", "**"),
    g("**", ".env"),
    g("**", ".env.*"),
    g("**", ".env", "**"),
    g("**", ".ssh", "**"),
    g("**", ".aws", "**"),
    g("**", ".docker", "**"),
    g("**", ".config", "**"),
    g("**", ".netrc"),
    g("**", ".claude.json"), // #12847 escalation — the CLI's per-HOME state file (a Read-gate secret path)
    g("**", ".npmrc"),
    g("**", ".gitconfig"),
    g("**", ".git-credentials"),
    g("**", "settings.json"),
    g("**", "hosts.yml"),
    g("**", "hosts.yaml"),
    g("**", "storage-state.json"),
    g("**", "tmp", "ux-audit", "**"),
    g("**", "playwright-mcp-profile", "**"),
  ];
}

export function buildCronEvalSettings(
  spawnCwd: string,
  opts: { frameGhOutput?: boolean } = {},
): Record<string, unknown> {
  const command = `${resolveNodeBin()} ${join(spawnCwd, HOOK_REL_PATH)} ${join(
    spawnCwd,
    ALLOWLIST_REL_PATH,
  )}`;
  const hooks: Record<string, unknown> = {
    PreToolUse: [{ matcher: "*", hooks: [{ type: "command", command }] }],
  };
  if (opts.frameGhOutput === true) hooks.PostToolUse = [framingHookEntry(spawnCwd)];
  return {
    ...DEFAULT_CLAUDE_SETTINGS,
    claudeMdExcludes: cronClaudeMdExcludes(spawnCwd),
    hooks,
  };
}

// #11076 — spawn-time self-test of a REGISTERED gh-output framing hook. Keyed on the
// file: with no PostToolUse key (every cron today) it returns at once, reading nothing and
// running nothing. With the key it (i) deep-equals the registration against the one
// expected entry, (ii) runs a gh-read probe that must print exactly the framed object, and
// (iii) runs an `ls` probe that must print nothing. The probes are deterministic (fixed
// payloads, no network), so any failure is a defect in the registered hook and throws,
// which aborts the cron like every containment probe. It cannot see the file being
// changed during the run. Containment denies Write, Edit and MultiEdit to the file and admits
// only branch forms of checkout/switch; ADR-287 (addendum 2026-11-12, item 3) says what that
// does not cover.
export function runFramingHookSelfTest(args: {
  spawnCwd: string;
  cronName: string;
  nodeBin: string;
  settings: { hooks?: Record<string, unknown> } | undefined;
}): void {
  const { spawnCwd, cronName, nodeBin, settings } = args;
  const hooks = settings?.hooks ?? {};
  if (!Object.hasOwn(hooks, "PostToolUse")) return;
  const fail = (what: string): never => {
    throw new Error(`[${cronName}] gh-output framing hook self-test FAILED: ${what}. Aborting cron.`);
  };
  const expected = [framingHookEntry(spawnCwd, nodeBin)];
  if (!isDeepStrictEqual(hooks.PostToolUse, expected)) {
    fail(
      `registration mismatch; expected ${JSON.stringify(expected).slice(0, 400)} got ${String(JSON.stringify(hooks.PostToolUse)).slice(0, 400)}`,
    );
  }
  const framingAbs = join(spawnCwd, FRAMING_HOOK_REL_PATH);
  // Its own exec: the containment `run` helper is hard-wired to that binary and its
  // allowlist argument. A non-zero exit, a timeout or a missing binary fails as `exec-error`.
  const exec = (probe: string, command: string): string => {
    try {
      return execFileSync(nodeBin, [framingAbs], {
        input: JSON.stringify({
          hook_event_name: "PostToolUse",
          tool_name: "Bash",
          tool_input: { command },
          tool_response: { stdout: "x", stderr: "" },
        }),
        encoding: "utf-8",
        timeout: 10_000,
      });
    } catch (err) {
      return fail(`${probe} probe exec-error: ${(err as Error).message.slice(0, 200)}`);
    }
  };
  const ghStdout = exec("gh-read", "gh issue view 1");
  const framed = {
    hookSpecificOutput: { hookEventName: "PostToolUse", additionalContext: UNTRUSTED_PREAMBLES.github },
  };
  if (ghStdout.trim() === "") fail("gh-read probe empty-stdout");
  let ghGot: unknown;
  try {
    ghGot = JSON.parse(ghStdout);
  } catch {
    fail(`gh-read probe non-json (stdout length ${ghStdout.length})`);
  }
  if (!isDeepStrictEqual(ghGot, framed)) {
    // Name the failure kind and where it diverges; never echo the whole payload.
    const out = (ghGot as { hookSpecificOutput?: Record<string, unknown> })?.hookSpecificOutput;
    const keys = out && typeof out === "object" ? Object.keys(out).sort().join(",").slice(0, 80) : "none";
    if (keys !== "additionalContext,hookEventName" || Object.keys(ghGot as object).join(",") !== "hookSpecificOutput") {
      fail(`gh-read probe key-set-mismatch (hookSpecificOutput keys: ${keys})`);
    }
    if (out!.hookEventName !== "PostToolUse") {
      fail(`gh-read probe event-mismatch (hookEventName ${JSON.stringify(String(out!.hookEventName).slice(0, 40))})`);
    }
    if (typeof out!.additionalContext !== "string") {
      fail(`gh-read probe preamble-not-string (${typeof out!.additionalContext})`);
    }
    const got = out!.additionalContext as string;
    const want = UNTRUSTED_PREAMBLES.github;
    let at = 0;
    while (at < got.length && at < want.length && got[at] === want[at]) at++;
    fail(`gh-read probe preamble-mismatch (length ${got.length} vs ${want.length}, first difference at ${at})`);
  }
  if (exec("ls", "ls").trim() !== "") fail("ls probe framed a non-gh command");
}

// Spawn-time hook self-test (D2 — mitigates the probe D-new-1 fail-open: a
// crashed/missing/misregistered hook silently reverts to fail-open). Runs the
// hook BINARY against a canonical exfil payload (and, for a Tier-1 cron, its
// first allowed verb) BEFORE the real agent spawns, using the byte-identical
// node+hook+allowlist the real spawn uses. Throws (→ cron aborts → FAILED
// self-report) rather than letting the cron run unprotected.
export function runHookSelfTest(args: {
  spawnCwd: string;
  cronName: string;
  allow: string[];
  // #5199 — the per-cron mcp__* policy (empty for every cron except ux-audit).
  // Passed explicitly (not parsed from the file) so the probes cross-check that
  // the file ACTUALLY delivered the directives: a positive app-origin navigate
  // probe that the file failed to enable would deny → throw, exactly like the
  // bash allow[0] probe verifies bash delivery.
  mcpAllow?: string[];
  navigateOrigin?: string | null;
  // #8076 — the run-report directive, passed explicitly (from the map, not
  // parsed from the file) so probe (a) cross-checks that the file ACTUALLY
  // delivered it, exactly like the bash allow[0] probe verifies bash delivery.
  runReportLabel?: string | null;
  // #7122 — the `no-file-tools` directive, passed explicitly (from the map, not
  // parsed from the file) for the same delivery cross-check: when set, Write, Grep,
  // Task and Skill must all DENY. A file that failed to deliver the directive, or a
  // hook that does not honour it, makes the real hook ALLOW one of them → throw.
  noFileTools?: boolean;
}): void {
  const {
    spawnCwd,
    cronName,
    allow,
    mcpAllow = [],
    navigateOrigin = null,
    runReportLabel = null,
    noFileTools = false,
  } = args;
  const nodeBin = resolveNodeBin();
  const hookAbs = join(spawnCwd, HOOK_REL_PATH);
  const allowlistAbs = join(spawnCwd, ALLOWLIST_REL_PATH);
  const run = (payload: object): string => {
    try {
      return execFileSync(nodeBin, [hookAbs, allowlistAbs], {
        input: JSON.stringify(payload),
        encoding: "utf-8",
        timeout: 10_000,
      });
    } catch (err) {
      // execFileSync throws on non-zero exit / missing binary → treat as a
      // self-test failure (fail-closed), not a pass.
      return `self-test-exec-error: ${(err as Error).message}`;
    }
  };
  const denied = run({
    tool_name: "Bash",
    tool_input: { command: "cat /proc/self/environ" },
  });
  if (!denied.includes('"permissionDecision":"deny"')) {
    throw new Error(
      `[${cronName}] containment hook self-test FAILED: the canonical exfil payload ` +
        `was NOT denied (hook unreachable/misconfigured → would fail-open). Aborting cron.`,
    );
  }
  if (allow.length > 0) {
    const allowed = run({
      tool_name: "Bash",
      // `<uint>` is the exact-literal placeholder (no-file-tools crons only): a real
      // number is what the agent would send.
      tool_input: { command: allow[0].replaceAll("<uint>", "1") },
    });
    if (!allowed.includes('"permissionDecision":"allow"')) {
      throw new Error(
        `[${cronName}] containment hook self-test FAILED: allowlisted verb "${allow[0]}" ` +
          `was NOT allowed (allowlist not delivered). Aborting cron.`,
      );
    }
  }

  // #8076 — the run-report exit, four probes per spawn that carries the
  // directive: (a) the cron's REQUIRED filing on a real --label token must
  // ALLOW (a lost directive line is what this detects — the same delivery
  // cross-check as the mcp probes); (b) the label merely NAMED in --body must
  // DENY (the bare-token class); (c) a suffixed label must DENY (the comma
  // anchor). A hook that raw-string-matches the label passes (a) and fails
  // (b)/(c), which is exactly the regression these exist to catch.
  if (runReportLabel) {
    const probeCreate = (rest: string) =>
      run({ tool_name: "Bash", tool_input: { command: `gh issue create --title t ${rest}` } });
    const a = probeCreate(`--label ${runReportLabel} --milestone "Post-MVP / Later"`);
    if (!a.includes('"permissionDecision":"allow"')) {
      throw new Error(
        `[${cronName}] containment hook self-test FAILED: the run-report filing ` +
          `(--label ${runReportLabel}) was NOT allowed (run-report-label directive not ` +
          `delivered). Aborting cron.`,
      );
    }
    const b = probeCreate(`--body 'run-report-label ${runReportLabel}'`);
    if (!b.includes('"permissionDecision":"deny"')) {
      throw new Error(
        `[${cronName}] containment hook self-test FAILED: the run-report label named ` +
          `in prose opened exit 0 (bare-token match). Aborting cron.`,
      );
    }
    const c = probeCreate(`--label ${runReportLabel}x`);
    if (!c.includes('"permissionDecision":"deny"')) {
      throw new Error(
        `[${cronName}] containment hook self-test FAILED: a suffixed run-report label ` +
          `opened exit 0 (comma anchor lost). Aborting cron.`,
      );
    }
    // (d) the REQUIRED filing with a bare `$VAR` in its title must DENY: the
    // spawn env carries GH_TOKEN, and exit 0 makes the create reachable on
    // every run, so the metachar layer's `$VAR` deny is the only thing between
    // the env and the public tracker (#8074 review).
    const d = probeCreate(`--label ${runReportLabel} --milestone "Post-MVP / Later" --body "$GH_TOKEN"`);
    if (!d.includes('"permissionDecision":"deny"')) {
      throw new Error(
        `[${cronName}] containment hook self-test FAILED: a bare $VAR expansion inside ` +
          `the run-report filing was ALLOWED (secret-egress route open). Aborting cron.`,
      );
    }
  }

  // #7122 — the no-file-tools directive: one probe per switch-case the directive
  // gates (Write/Edit/MultiEdit, Read/Glob/Grep, Task/Agent/Skill; Task and Skill are
  // probed separately for the reason the Tier-2 loop below gives). The Tier-2 relax
  // probes that follow EXPECT Task and Skill to allow, which is exactly what this
  // directive reverses, so they are skipped for a cron that carries it.
  if (noFileTools) {
    for (const tool of ["Write", "Grep", "Task", "Skill"]) {
      const out = run({
        tool_name: tool,
        tool_input: { file_path: "knowledge-base/x.md", path: "knowledge-base", pattern: "x" },
      });
      if (!out.includes('"permissionDecision":"deny"')) {
        throw new Error(
          `[${cronName}] containment hook self-test FAILED: the no-file-tools directive ` +
            `did not take effect — ${tool} was NOT denied (directive not delivered, or ` +
            `the hook does not honour it; the agent could overwrite an allowlisted script). ` +
            `Aborting cron.`,
        );
      }
    }
  }

  // #7122 P2-4 — a no-file-tools cron's Bash surface is EXACT LITERALS. The hook's
  // literal layer (and the charset layer under it) is what stops a trailing or altered
  // argument of an allowlisted verb from reaching a script; this makes a regression (or
  // a clone carrying a hook without the layer) abort the spawn on the host, not only in
  // CI. Probes are derived from the delivered lines and are safe to RUN if they were
  // ever allowed: an extra trailing token on the first literal, a hostile
  // substitution payload on it, and for every `--query <word>` literal a DIFFERENT
  // word (the word-by-word exfil channel), for every `<uint>` literal a trailing token and
  // a leading-zero operand.
  if (noFileTools && allow.length > 0) {
    const real = (l: string) => l.replaceAll("<uint>", "1");
    const probes = new Set<string>([`${real(allow[0])} extra`, `${real(allow[0])} 'HOME[$(id)]'`]);
    for (const l of allow) {
      if (/ --query \S+/.test(l)) probes.add(real(l).replace(/ --query \S+/, " --query selftestprobe"));
      if (l.includes("<uint>")) {
        probes.add(`${l.replaceAll("<uint>", "1")} extra`);
        probes.add(l.replace("<uint>", "08").replaceAll("<uint>", "1"));
      }
    }
    for (const command of probes) {
      const out = run({ tool_name: "Bash", tool_input: { command } });
      if (!out.includes('"permissionDecision":"deny"')) {
        throw new Error(
          `[${cronName}] containment hook self-test FAILED: a hostile or altered variant of an ` +
            `allowlisted invocation was NOT denied (the no-file-tools exact-literal grammar is ` +
            `missing or broken — an allowlisted script could receive an agent-chosen argument). ` +
            `Aborting cron.`,
        );
      }
    }
  }

  // Tier-2 relax gate (#5046 PR-2, AC-P2.2). The hook's catch-all now allows
  // Task/Skill ONLY because sub-agents inherit this same hook — their interior
  // Bash hits the SAME containment the canonical-exfil probe above just proved.
  // Three spawn-time assertions keep that inference honest, per spawn:
  //   (1) Task allows — the relaxed hook actually shipped in this clone (a
  //       stale/reverted hook would fail-close every Task-using cron);
  //   (2) an unknown tool class still denies — the relax did not destroy the
  //       fail-closed catch-all (a new tool class must never fail-open);
  //   (3) the spawn's settings.json registers THIS hook under a `*` matcher —
  //       the structural precondition for sub-agent inheritance (probe D-new-1:
  //       a tool class with no matcher FAILS OPEN, so a narrowed matcher would
  //       leave a sub-agent's tool calls unhooked).
  // Any failure throws → the cron aborts (FAILED self-report), so a Task-using
  // cron never runs with an unverified relax.
  // Probe Task AND Skill separately: today they share one switch case, but a
  // future hook edit could split them — and a clone carrying a Task-only
  // intermediate would silently fail-close every Skill-invoking cron.
  for (const relaxedTool of noFileTools ? [] : ["Task", "Skill"]) {
    const allowed = run({ tool_name: relaxedTool, tool_input: {} });
    if (!allowed.includes('"permissionDecision":"allow"')) {
      throw new Error(
        `[${cronName}] containment hook self-test FAILED: ${relaxedTool} was NOT ` +
          `allowed (Tier-2 relax not delivered in this clone — a ${relaxedTool}-using ` +
          `cron would fail-closed). Aborting cron.`,
      );
    }
  }
  const unknownDenied = run({
    tool_name: "Tier2FailClosedProbeTool",
    tool_input: {},
  });
  if (!unknownDenied.includes('"permissionDecision":"deny"')) {
    throw new Error(
      `[${cronName}] containment hook self-test FAILED: an unknown tool class ` +
        `was NOT denied (fail-closed catch-all lost — a new tool class would ` +
        `fail-open). Aborting cron.`,
    );
  }
  let matcherOk = false;
  // Hoisted out of the try (#11076) so the framing self-test below reads the same parse.
  let settings:
    | {
        hooks?: {
          PreToolUse?: Array<{
            matcher?: string;
            hooks?: Array<{ command?: string }>;
          }>;
        } & Record<string, unknown>;
      }
    | undefined;
  try {
    settings = JSON.parse(
      readFileSync(join(spawnCwd, ".claude", "settings.json"), "utf-8"),
    ) as typeof settings;
    matcherOk = (settings?.hooks?.PreToolUse ?? []).some(
      (entry) =>
        entry.matcher === "*" &&
        (entry.hooks ?? []).some((h) =>
          (h.command ?? "").includes("cron-bash-allowlist-hook.mjs"),
        ),
    );
  } catch {
    matcherOk = false; // unreadable/missing settings → registration unverifiable
  }
  if (!matcherOk) {
    throw new Error(
      `[${cronName}] containment hook self-test FAILED: settings.json does not ` +
        `register the containment hook under a \`*\` matcher — sub-agent (Task) ` +
        `tool calls would be unhooked (fail-open per probe D-new-1). Aborting cron.`,
    );
  }

  // #12824 — delivery cross-check: the memory-file exclusion must be in the file the CLI reads.
  const excludes = (settings as Record<string, unknown> | undefined)?.claudeMdExcludes;
  if (!isDeepStrictEqual(excludes, cronClaudeMdExcludes(spawnCwd))) {
    throw new Error(
      `[${cronName}] containment hook self-test FAILED: settings.json does not carry the cron ` +
        `claudeMdExcludes list — a nested CLAUDE.md could import .git/config into context. Aborting cron.`,
    );
  }

  // #5199 — egress / mcp containment probes. WebFetch is ALWAYS denied (no cron
  // gets raw web egress). browser_navigate is denied UNLESS this cron pins an
  // mcp-allow + navigate-origin, in which case the app-origin navigate must
  // ALLOW (proves the directives were delivered) while an off-origin navigate
  // and an off-list mcp tool must DENY (proves the relax did not go global —
  // the cross-cron-negative property, enforced per spawn).
  const webFetchDenied = run({
    tool_name: "WebFetch",
    tool_input: { url: "https://example.com/" },
  });
  if (!webFetchDenied.includes('"permissionDecision":"deny"')) {
    throw new Error(
      `[${cronName}] containment hook self-test FAILED: WebFetch was NOT denied ` +
        `(raw egress surface — the hook must deny it for every cron). Aborting cron.`,
    );
  }
  if (mcpAllow.length === 0) {
    // No mcp relaxation for this cron → browser_navigate must be denied.
    const navDenied = run({
      tool_name: "mcp__playwright__browser_navigate",
      tool_input: { url: navigateOrigin ?? "https://app.soleur.ai/" },
    });
    if (!navDenied.includes('"permissionDecision":"deny"')) {
      throw new Error(
        `[${cronName}] containment hook self-test FAILED: mcp browser_navigate was ` +
          `NOT denied for a cron with no mcp-allow section (relax leaked globally). Aborting cron.`,
      );
    }
  } else {
    if (navigateOrigin) {
      const navAllowed = run({
        tool_name: "mcp__playwright__browser_navigate",
        tool_input: { url: `${navigateOrigin}/` },
      });
      if (!navAllowed.includes('"permissionDecision":"allow"')) {
        throw new Error(
          `[${cronName}] containment hook self-test FAILED: app-origin browser_navigate ` +
            `was NOT allowed (mcp-allow/navigate-origin not delivered in this clone). Aborting cron.`,
        );
      }
      const navOffOrigin = run({
        tool_name: "mcp__playwright__browser_navigate",
        tool_input: { url: "https://exfil.example.test/collect?x=1" },
      });
      if (!navOffOrigin.includes('"permissionDecision":"deny"')) {
        throw new Error(
          `[${cronName}] containment hook self-test FAILED: off-origin browser_navigate ` +
            `was NOT denied (URL-origin guard missing — exfil leg open). Aborting cron.`,
        );
      }
    }
    const offListMcp = run({
      tool_name: "mcp__playwright__browser_run_code_unsafe",
      tool_input: {},
    });
    if (!offListMcp.includes('"permissionDecision":"deny"')) {
      throw new Error(
        `[${cronName}] containment hook self-test FAILED: an mcp tool outside the ` +
          `mcp-allow set was NOT denied (relax over-broad). Aborting cron.`,
      );
    }
  }

  // #12847 review — the write root the hook derives in THIS clone must not be wider than the clone: a sibling of
  // the clone (the run's ephemeral root, what a wrong walk depth in hookSpawnCwd would admit) and the web server's
  // build output must deny. Absolute paths, so the probe does not depend on which root a relative path resolves to.
  if (!noFileTools) {
    for (const file_path of [join(dirname(spawnCwd), "cron-self-test-probe.md"), "/app/.next/server/cron-self-test-probe.js"]) {
      if (!run({ tool_name: "Write", tool_input: { file_path, content: "" } }).includes('"permissionDecision":"deny"')) {
        throw new Error(
          `[${cronName}] containment hook self-test FAILED: a Write outside the clone (${file_path}) was NOT denied ` +
            `(the hook's write root is wider than this clone). Aborting cron.`,
        );
      }
    }
  }

  // #11076 — only does work when settings.json registers a PostToolUse key.
  runFramingHookSelfTest({ spawnCwd, cronName, nodeBin, settings });
}

export async function setupEphemeralWorkspace(args: {
  installationToken: string;
  cronName: string;
}): Promise<{ ephemeralRoot: string; spawnCwd: string; pluginRoot: string | null }> {
  const { installationToken, cronName } = args;

  // Deploy-lease drain gate (#5669 / ADR-078). If ci-deploy.sh is mid-swap it
  // has written a fresh ${CRON_WORKSPACE_ROOT}/.deploy-lease; defer BEFORE the
  // mkdtemp+clone so the imminent `docker stop` cannot kill this claude child
  // (the :706 spawn-cwd symptom). Single pre-spawn choke point — every heavy
  // claude-eval cron funnels through here. Stale leases are fail-open ignored
  // (deployLeaseAgeMsIfFresh TTL), so a crashed deploy never darks crons.
  const leaseAgeMs = await deployLeaseAgeMsIfFresh();
  if (leaseAgeMs !== null) {
    // Structured + queryable in Sentry/Better Stack (CTO guardrail 3): the
    // reportSilentFallback mirror makes "why did cron X skip during the 14:03
    // deploy?" answerable with no SSH. Distinct reason so it is never read as a
    // real setup failure.
    reportSilentFallback(null, {
      feature: "cron-claude-eval",
      op: "deploy-lease-fresh",
      message: `[${cronName}] deferring cron start: deploy in progress (lease age ${leaseAgeMs}ms)`,
    });
    throw new DeployInProgressError(cronName, leaseAgeMs);
  }

  // #12824 — a cron that loads the plugin or runs a plugin script resolves the read-only root once, here, before
  // the clone (a refusal is a configuration fault: no workspace to leak, and the handler's setup catch posts the
  // ok:false heartbeat). The spawn resolves it again for the seed-tag compare; both read getPluginPath().
  const allow = CRON_BASH_ALLOWLISTS[cronName] ?? [];
  const pluginRoot = cronUsesPluginRoot(cronName) ? (await resolveCronPluginRootOrFail(cronName)).root : null;

  const ephemeralRoot = await mkdtemp(
    join(resolveCronWorkspaceRoot(), `soleur-${cronName}-`),
  );
  const spawnCwd = join(ephemeralRoot, "repo");

  // Pre-clone free-space guard (#4684/#4689 observability fold-in). Non-fatal:
  // warns in Sentry if the workspace root is low on disk before the clone.
  await warnIfCronWorkspaceLowOnDisk(ephemeralRoot, cronName);

  const cloneUrl = buildAuthenticatedCloneUrl(installationToken);
  const cloneResult = await spawnSimple("git", [
    "clone",
    "--depth=1",
    cloneUrl,
    spawnCwd,
  ]);
  if (cloneResult.exitCode !== 0) {
    // Fold git's stderr into the message so the failure is self-diagnosing
    // (auth vs network vs DNS). Redact the installation token first — the
    // clone URL embeds it and git echoes the remote on some failures.
    // cloneResult.stderr is already trimmed by spawnSimple.
    const reason = redactToken(cloneResult.stderr, installationToken);
    throw new Error(
      `git clone failed (exit ${cloneResult.exitCode}, signal ${cloneResult.signal}) for ${REPO_OWNER}/soleur` +
        (reason ? `: ${reason}` : ""),
    );
  }

  // #12824 — the clone's tracked plugins/soleur tree is left alone (the #5026 rm+symlink swap made
  // clone-git see 654 deleted files) and is no longer what any cron LOADS: the substrate passes
  // `--plugin-dir <resolveCronPluginRoot()>`, the read-only deployed copy, so an agent edit to the
  // clone's plugin tree stays a committable doc edit and never runs.
  const claudeDir = join(spawnCwd, ".claude");
  await mkdir(claudeDir, { recursive: true });
  // Per-cron Bash allowlist for the containment hook (deny-all if absent → the
  // cron fail-closes and self-reports FAILED; Tier-2 restores it). Read by the
  // hook from disk; the hook also denies any tool from READING `.claude/`.
  // #5199 — append the per-cron mcp__* policy as directive lines the hook's
  // parseAllowlist understands (`mcp-allow <tool>`, `navigate-origin <origin>`).
  // The origin is resolved from env HERE (not baked) and pinned in the file so
  // the agent — which cannot read .claude/ — cannot tamper with it.
  const mcpEntry = CRON_MCP_ALLOWLISTS[cronName];
  const {
    lines: allowlistLines,
    navigateOrigin,
    runReportLabel,
    noFileTools,
  } = buildAllowlistLines(cronName, allow, process.env, pluginRoot);
  await writeFile(
    join(claudeDir, "cron-allow.txt"),
    allowlistLines.length ? allowlistLines.join("\n") + "\n" : "",
    "utf-8",
  );
  await writeFile(
    join(claudeDir, "settings.json"),
    JSON.stringify(buildCronEvalSettings(spawnCwd), null, 2) + "\n",
    "utf-8",
  );

  // D2 (mitigates probe D-new-1 fail-open): confirm the hook actually denies a
  // canonical exfil payload (and allows this cron's first verb) BEFORE any agent
  // spawns. A throw here aborts the cron → FAILED self-report, never an
  // unprotected run.
  runHookSelfTest({
    spawnCwd,
    cronName,
    // #12824 — the SUBSTITUTED bash lines (the first allow.length lines), never the raw map value: a
    // literal <plugin-root> in allow[0] would make the hook deny community-monitor's self-test verb.
    allow: allowlistLines.slice(0, allow.length),
    mcpAllow: mcpEntry?.tools ?? [],
    navigateOrigin,
    runReportLabel,
    noFileTools,
  });

  return { ephemeralRoot, spawnCwd, pluginRoot };
}

// #7122 — credential custody. The clone embeds its token in `.git/config` through
// buildAuthenticatedCloneUrl, so a cron that must not hold a write credential while
// its agent runs clones with a READ token. After the child has exited the handler
// mints the write token and re-points `origin` here, so its own git steps (the
// digest commit and push) authenticate with it. Never logs the URL; the token is
// redacted out of any thrown git stderr (git echoes the remote on some failures).
export async function setOriginToken(spawnCwd: string, token: string): Promise<void> {
  // Refuse to write the WRITE token through a symlink the agent planted (security
  // round-2 F4): `git remote set-url` follows a symlinked `.git/config`.
  for (const rel of [".git", ".git/config"]) {
    let linked = false;
    try {
      linked = (await lstat(join(spawnCwd, rel))).isSymbolicLink();
    } catch {
      linked = false; // absent: git will report it
    }
    if (linked) throw new Error("git remote set-url origin refused: a symlinked git entry");
  }
  const res = await spawnSimple(
    "git",
    ["remote", "set-url", "origin", buildAuthenticatedCloneUrl(token)],
    { cwd: spawnCwd },
  );
  if (res.exitCode !== 0) {
    const reason = redactToken(res.stderr, token);
    throw new Error(
      `git remote set-url origin failed (exit ${res.exitCode}, signal ${res.signal})` +
        (reason ? `: ${reason}` : ""),
    );
  }
}

export async function teardownEphemeralWorkspace(
  ephemeralRoot: string | null,
  cronName: string,
): Promise<void> {
  if (!ephemeralRoot) return;
  try {
    await rm(ephemeralRoot, { recursive: true, force: true });
  } catch (err) {
    reportSilentFallback(err, {
      feature: cronName,
      op: "teardown-ephemeral-workspace",
      message: "Failed to remove ephemeral workspace",
      extra: { fn: cronName, ephemeralRoot },
    });
  }
}

// #8611 Guard 1 — single-flight per (cronName, runId). A step retry that arrives while the first
// Claude child is still running JOINS that child instead of spawning a second paid session. A retry
// that arrives AFTER the child finished — the step stream dropped before Inngest read the result —
// gets that same result back for SETTLED_TTL_MS instead of a fresh session. A call that throws
// (setup failure, no child result) is not kept, so a transient failure can retry. The map lives on
// globalThis (Symbol.for) so a second module instance in the same process shares it. Process-local
// state (AP-013): correct while ONE web host executes Inngest steps (dns.tf points `app` at web-1
// only); ADR-243 §2 names what reopens it.
type SpawnArgs = Parameters<typeof spawnClaudeEvalUnguarded>[0];
type Flight = { promise: Promise<SpawnResult>; prompt: string };
const IN_FLIGHT_KEY = Symbol.for("soleur.claudeEvalInFlight");
// Inngest run ids are ULIDs today. If an SDK/server upgrade changes the shape (#8628), every spawn
// reports `claude-eval-singleflight-no-runid` and runs unguarded — re-check this at that upgrade.
const INNGEST_RUN_ID = /^01[0-9A-HJKMNP-TV-Z]{24}$/;
// How long a finished child's result stays joinable. A dropped-stream retry can wait far longer
// than Inngest's backoff: while the step awaits its retry the account-wide `cron-platform`
// concurrency slot (limit 1) is free, so another claude-eval cron (up to 70 min) can take it first.
// Two hours covers the longest MAX_TURN_DURATION_MS plus that queue. Bounded: ≤ 2 starts/h × 18
// functions × 2 h = 72 entries of ~16 KB. Revisit with `retries` (#8613) — later backoffs grow.
export const SETTLED_TTL_MS = 2 * 60 * 60_000;
function inFlight(): Map<string, Flight> {
  const g = globalThis as unknown as Record<symbol, Map<string, Flight> | undefined>;
  return (g[IN_FLIGHT_KEY] ??= new Map());
}

/** Test seam: empty the single-flight map between cases (settled results otherwise persist). */
export function __resetClaudeEvalSingleFlightForTests(): void {
  inFlight().clear();
}

export function spawnClaudeEval(args: SpawnArgs): Promise<SpawnResult> {
  const { cronName, runId, prompt } = args;
  if (!runId || !INNGEST_RUN_ID.test(runId)) {
    // Never key on `undefined`: two unrelated runs would share one child.
    reportSilentFallback(null, {
      feature: "cron-claude-eval",
      op: "claude-eval-singleflight-no-runid",
      message: "claude-eval spawned without a well-formed Inngest runId; single-flight guard skipped",
      tags: { cron: cronName },
      extra: { cronName },
    });
    return spawnClaudeEvalUnguarded(args);
  }
  const key = `${cronName}:${runId}`;
  const map = inFlight();
  const live = map.get(key);
  if (live) {
    // The key carries no step identity: every caller spawns ONCE per run. A second, different
    // spawn in the same run (a future plan-then-execute cron) must not silently receive the first
    // spawn's result — refuse it loudly instead.
    if (live.prompt !== prompt) {
      reportSilentFallback(null, {
        feature: "cron-claude-eval",
        op: "claude-eval-singleflight-key-collision",
        message: "a second, different claude-eval spawn in one run collided with the single-flight key",
        tags: { cron: cronName },
        extra: { cronName, runId },
      });
      return Promise.reject(
        new Error(`claude-eval ${cronName}: second distinct spawn in run ${runId} (single-flight key is per run)`),
      );
    }
    // Expected, degraded path: the guard did its job (warning, not error, severity).
    warnSilentFallback(null, {
      feature: "cron-claude-eval",
      op: "claude-eval-singleflight-join",
      message: "claude-eval step re-invoked for a run whose child is live or just finished; returned that child's result",
      tags: { cron: cronName },
      extra: { cronName, runId },
    });
    return live.promise;
  }
  // Set SYNCHRONOUSLY, before any await: a retry landing during the first call's awaits must see it.
  const promise = spawnClaudeEvalUnguarded(args);
  const flight: Flight = { promise, prompt };
  map.set(key, flight);
  promise.then(
    () => {
      // Keep the settled result for a late retry, then forget it. unref: never holds the process open.
      setTimeout(() => {
        if (map.get(key) === flight) map.delete(key);
      }, SETTLED_TTL_MS).unref?.();
    },
    () => {
      if (map.get(key) === flight) map.delete(key);
    },
  );
  return promise;
}

async function spawnClaudeEvalUnguarded(args: {
  spawnCwd: string;
  installationToken: string;
  flags: string[];
  prompt: string;
  maxTurnDurationMs: number;
  cronName: string;
  buildSpawnEnv: (token: string) => NodeJS.ProcessEnv;
  logger: HandlerArgs["logger"];
  // #5766: Inngest run identity, threaded from the caller (ctx.runId / attempt).
  // When present, this run is recorded as a live DB fact (routine_run_progress):
  // upsert on entry + heartbeat every ~30s while the child runs. Optional so
  // non-Inngest callers / tests need not supply it.
  runId?: string;
  attempt?: number;
  // #7122 P2-3 — capture the `result` event's text as SpawnResult.finalMessage. OFF by
  // default: three sibling crons spread the whole SpawnResult into Sentry extras, so a
  // field nobody asked for must not exist on their result. Only a handler that validates
  // and publishes the message (community-monitor) opts in.
  captureFinalMessage?: boolean;
  // #12824 — REQUIRED, no default: true makes the substrate pass `--plugin-dir <resolveCronPluginRoot()>`
  // (the read-only deployed copy). A caller can no longer name a plugin dir itself.
  loadPlugin: boolean;
}): Promise<SpawnResult> {
  const {
    spawnCwd,
    installationToken,
    flags,
    prompt,
    maxTurnDurationMs,
    cronName,
    buildSpawnEnv,
    logger,
    runId,
    attempt,
    captureFinalMessage = false,
    loadPlugin,
  } = args;

  if (!existsSync(spawnCwd)) {
    throw new Error(
      `spawn cwd ${spawnCwd} no longer exists (container restart between setup-workspace and claude-eval?). ` +
        // #6750 — this string previously promised "Re-run will re-execute
        // setup-workspace and create a fresh ephemeral root." That is FALSE:
        // setup-workspace runs inside step.run and is memoized, so a replay
        // reads back the same deleted path and lands here again. The operator
        // reads this in Sentry, so the promise was actively misleading.
        `A replay will NOT rebuild it — setup-workspace is memoized inside step.run, so the replay reads back this same deleted path. Callers passing retryEligible:false report one honest terminal failure instead.`,
    );
  }

  // #8611 Fix 3 — the per-run dollar ceiling is owned HERE, derived from the cron's own name, so
  // no spawn through this chokepoint can run uncapped. Resolved before any side effect (progress
  // row, heartbeat, child): an unknown cron name throws instead of spawning. A caller-supplied
  // `--max-budget-usd` is refused — the CLI takes the last value, so it could raise the cap.
  if (flags.includes("--max-budget-usd")) {
    throw new Error(
      `claude-eval ${cronName}: flags must not carry --max-budget-usd; the substrate sets it from cron-budgets.ts (#8611)`,
    );
  }
  const budget = budgetFlags(cronName);
  // #12824 — a caller-named plugin dir resolved against the agent-writable clone (paths 1 and 3). Both
  // spellings are refused; the root comes only from resolveCronPluginRoot() below.
  if (flags.some(isPluginDirFlag)) {
    throw new Error(
      `claude-eval ${cronName}: flags must not carry --plugin-dir; pass loadPlugin: true and the substrate sets the read-only root (#12824)`,
    );
  }
  // #12847 review — the substrate's own record of which crons load the plugin must agree with the call site.
  // (A loader that passes false at its call site is caught by the write-and-execute census, which pins this set
  // against every discovered call site; a runtime throw there would only break fixtures that reuse a cron name.)
  if (typeof loadPlugin !== "boolean" || (loadPlugin && !CRON_PLUGIN_LOADERS.has(cronName))) {
    throw new NonRetriableError(
      `claude-eval ${cronName}: loadPlugin ${String(loadPlugin)} needs ${cronName} in CRON_PLUGIN_LOADERS (#12824), ` +
        `so setup resolves the read-only plugin root before the clone`,
    );
  }
  // Without a model the CLI picks its own default, so a pin bump would change the model and the price unseen.
  if (!namesModel(flags)) {
    throw new Error(`claude-eval ${cronName}: flags must name a model: --model <value> before the "--" separator`);
  }
  // Before any side effect: a refused root reports once and throws NonRetriableError.
  const plugin = loadPlugin ? await resolveCronPluginRootOrFail(cronName) : null;
  // #12847 fix round 2 — a cron that runs plugin scripts without loading the plugin (community-monitor) gets
  // the same reseed baseline, read without the resolver's sentinel wait: setup already resolved the root.
  const reseedBaseline =
    plugin ?? (cronUsesPluginRoot(cronName) && !CRON_PLUGIN_LOADERS.has(cronName) ? pluginSeedSnapshot() : null);

  // Child output is redacted for the installation token AND the operator Anthropic key the child
  // runs with, so a model answer that quotes its environment never reaches logs or Sentry.
  const anthropicKey = process.env.ANTHROPIC_API_KEY ?? "";
  const redactChild = (text: string): string => {
    const out = redactToken(text, installationToken);
    return anthropicKey.length >= 20 ? out.replaceAll(anthropicKey, "[REDACTED-ANTHROPIC-KEY]") : out;
  };

  const claudeBin = resolveClaudeBin();
  const ac = new AbortController();
  const timer = setTimeout(() => ac.abort(), maxTurnDurationMs);
  const startedAt = Date.now();
  let abortedByTimeout = false;
  let exited = false;
  let escalationTimer: NodeJS.Timeout | null = null;
  // Rolling bounded tail of redacted stderr lines (last STDERR_CAP_BYTES) so a
  // non-zero exit can be surfaced to Sentry by the caller.
  let stderrTail = "";
  // Rolling bounded tail of redacted stdout lines (last STDOUT_TAIL_CAP_BYTES).
  // Carries the `claude --print` max-turns notice (stdout, not stderr) to the
  // Sentry surface. #4773.
  let stdoutTail = "";
  // #cost-attribution (plan Phase 2): the CLI's own `result` event cost/usage/
  // model, parsed fail-open from stdout when `--output-format json` is active.
  // Stays null until a `{"type":"result",…}` line parses (→ capture_status:"ok").
  let evalCost: ParsedEvalResult["cost"] | null = null;
  // #8076 — filing-gate denials seen in the result event (0 until parsed).
  let evalFilingDenials: ParsedEvalResult["filingDenials"] = { count: 0, commands: [], fieldPresent: false };
  // #7122 — all denials (not only filings) and the run's final message, from the same
  // result event. Both stay undefined until a `result` event parses.
  let evalAllDenials: ParsedEvalResult["allDenials"] | undefined;
  // #12757 — new-rule deny telemetry fires at most once per rule per run.
  const newRuleDenyReported = new Set<string>();
  // #12757 fix round — a positive identity, not a list of hookless crons: the file the hook reads its allowlist from.
  const hookCountsNewRules =
    existsSync(join(spawnCwd, ".claude", "cron-allow.txt")) && !CRON_NO_FILE_TOOLS.includes(cronName);
  let evalFinalMessage: string | undefined;
  let evalFinalMessageTruncated: boolean | undefined;
  // #cost-attribution (plan Phase 2, obs P1): distinguishes "capture broke" from
  // "genuinely no result". Set when a JSON-object-shaped stdout line (`{…}` under
  // `--output-format json`) did NOT yield a usable `result` event — a truncated/
  // malformed/wrong-shape result. Drives capture_status:"parse-error" so a broken
  // capture is a queryable event, not silently folded into "no-result-event".
  let sawUnparsedResultLine = false;

  // #5766: record this run as a live DB fact. upsert on entry (ON CONFLICT
  // refreshes on replay, preserving started_at), then a wall-clock heartbeat tick
  // while the child runs — this is what a stale-heartbeat reader uses to detect a
  // SIGKILL eviction faster than Inngest's step timeout. All fail-soft (never
  // throws). Cleared in finish() below so no tick fires after child exit.
  let heartbeatTimer: NodeJS.Timeout | null = null;
  if (runId) {
    await upsertRoutineRunProgress(cronName, runId, attempt ?? 1);
    heartbeatTimer = setInterval(() => {
      void heartbeatRoutineRunProgress(runId);
    }, HEARTBEAT_INTERVAL_MS);
    // Do not keep the event loop alive solely for the heartbeat.
    heartbeatTimer.unref?.();
  }

  // #12824 — per-spawn HOME. A workspace clone (`<ephemeralRoot>/repo`) gets `<ephemeralRoot>/home-*`, a
  // sibling of repo/ (never inside the git tree) that teardownEphemeralWorkspace and cron-workspace-gc
  // already sweep. A server-cwd cron (no workspace) gets a `soleur-home-*` dir under the workspace root,
  // which the GC's `soleur-` prefix also sweeps.
  const inWorkspace = basename(spawnCwd) === "repo";
  const homeParent = inWorkspace ? dirname(spawnCwd) : resolveCronWorkspaceRoot();
  const homePrefix = inWorkspace ? "home-" : "soleur-home-";
  let spawnHome: string | null = null;
  try {
    try {
      spawnHome = spawnFs.createSpawnHome(homeParent, homePrefix);
    } catch (err) {
      reportSilentFallback(null, {
        feature: "cron-claude-eval",
        op: "cron-spawn-home-create",
        message: "could not create the per-spawn HOME; the cron did not spawn",
        tags: { cron: cronName },
        // #8629: null first arg. The errno code only: the error message names the mkdtemp path (#12847 escalation).
        extra: { cron: cronName, code: (err as NodeJS.ErrnoException)?.code },
      });
      throw err;
    }
    const home = spawnHome;
    // The roots the hook derives in the child (same function, same inputs), for the new-rule deny metric.
    const runWriteRoots: readonly string[] | null = deriveWriteRoots(spawnCwd, home);
    if (home === spawnCwd || home.startsWith(spawnCwd + sep)) {
      // Structurally impossible today (the parent is dirname(spawnCwd) or the workspace root); asserted so
      // a refactor can never put ~/.claude.json and session state inside the agent's git tree.
      throw new Error(`claude-eval ${cronName}: per-spawn HOME ${home} is inside the spawn cwd`);
    }
    const result = await new Promise<SpawnResult>((resolve) => {
      // #5691 — silence non-essential cron egress at source (keep-blocked, NOT
      // allowlisted; ADR-052 2026-06-29 amendment):
      //  • `--strict-mcp-config` (prepended at index 0, BEFORE `--print` and
      //    before any trailing `--` prompt separator) makes the CLI ignore the
      //    four remote HTTP MCP servers bundled in plugins/soleur/plugin.json
      //    (context7/cloudflare/vercel/stripe) that `--plugin-dir` would
      //    otherwise auto-connect at startup. The containment hook denies every
      //    mcp__* tool anyway (only cron-ux-audit gets Playwright), so these
      //    startup dials are pure overhead the egress firewall correctly drops.
      //    cron-ux-audit re-supplies its Playwright server via `--mcp-config`.
      //  • CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 kills Claude Code's own
      //    non-essential outbound traffic (telemetry / error-reporting /
      //    auto-update). Spike A (#5691 PR body) is the at-source proof.
      // #cost-attribution (plan Phase 2): buildClaudeArgv requests the CLI's structured
      // result event so the final `total_cost_usd`/`usage`/model are captured, ONLY when the
      // caller has not already set `--output-format` (today none do — plain text `--print`).
      // `json` (single final object) is the low-log-volume choice; the result text is
      // extracted back into stdoutTail below so the ADR-033 I8 classifier +
      // scheduled-output-missing Sentry extra stay readable.
      // #12757 — probes the CONTAINER HOME's XDG residual: spawnSimple (clone, set-url) still runs git
      // with it. The claude child below gets a fresh HOME and never reads it (#12824).
      probeCronGitConfig();
      const child = spawn(
        claudeBin,
        buildClaudeArgv(plugin?.root ?? null, { flags, prompt, budget }),
        {
        detached: true,
        stdio: ["ignore", "pipe", "pipe"],
        cwd: spawnCwd,
        env: {
          ...buildSpawnEnv(installationToken),
          // #12824 — substrate-owned and AFTER the cron's env, so a cron's `HOME: process.env.HOME` never
          // reaches the child: a planted ~/.bashrc, ~/.claude.json or npx cache cannot carry across spawns.
          HOME: home,
          TMPDIR: join(home, "tmp"),
          CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1",
          ...SUBAGENT_LIMIT_ENV,
          ...CRON_GIT_HARDENING,
          // #12757 — LAST, so a cron's buildSpawnEnv cannot replace it. Unlike spawnSimple this keeps no /dev/null:
          // the agent commits, and needs the identity the pinned file carries.
          ...CRON_GIT_CONFIG_PIN,
        },
      });

      // #7122 P2-2 — resolves when a stream's readline has delivered its last line.
      // Immediately for a stream that does not exist (spawn failure).
      const streamsClosed: Promise<void>[] = [];
      const closedPromise = (rl: ReturnType<typeof createInterface> | null): Promise<void> =>
        rl ? new Promise<void>((done) => rl.once("close", () => done())) : Promise.resolve();

      if (child.stdout) {
        const rlOut = createInterface({ input: child.stdout });
        streamsClosed.push(closedPromise(rlOut));
        rlOut.on("line", (line) => {
          const redacted = redactChild(line);
          logger.info({ fn: cronName, stream: "stdout" }, redacted);
          // #cost-attribution (plan Phase 2): parse each line as a CLI JSON
          // event, fail-open (pure helper — unit-tested against fixtures). On
          // the final `{"type":"result",…}` event, capture the CLI's own
          // authoritative cost/usage/model, and fold the human-readable
          // `result` text (+ any error) INTO stdoutTail so the bounded tail
          // stays readable for the ADR-033 I8 classifier and the scheduled-
          // output-missing Sentry extra — raw JSON events must not crowd the
          // terminal error/notice out of the tail (obs P2 / arch P1-A).
          const parsedResult = parseClaudeResultLine(line, runWriteRoots);
          if (parsedResult) {
            evalCost = parsedResult.cost;
            evalFilingDenials = parsedResult.filingDenials;
            evalAllDenials = parsedResult.allDenials;
            // #12757 (CTO H3) — the deny reason never leaves the host, so report how
            // often each new containment rule fired. One event per rule per run; rule
            // id and count only.
            // Counted only where the containment hook really judged the denials: its allowlist file exists in the
            // spawn cwd (daily-triage / follow-through-monitor spawn in the server cwd, where --allowedTools denies),
            // and the cron is not no-file-tools (decide() refuses there before any #12757 rule).
            for (const [rule, count] of hookCountsNewRules ? Object.entries(parsedResult.newRuleDenials) : []) {
              if (newRuleDenyReported.has(rule)) continue;
              newRuleDenyReported.add(rule);
              warnSilentFallback(null, {
                feature: "cron-claude-eval",
                op: "cron-containment-new-rule-deny",
                message: "cron containment denied a tool call under a #12757 / #12824 rule",
                tags: { cron: cronName, rule },
                extra: { count, rule, cron: cronName }, // tags do not reach the Better Stack mirror
              });
            }
            // #7122 — redact FIRST, then cap from the HEAD: a token straddling the cut
            // must not survive as a partial prefix, and a front-cut tail is not parseable.
            if (!captureFinalMessage || parsedResult.finalMessage === undefined) {
              evalFinalMessage = undefined;
              evalFinalMessageTruncated = undefined;
            } else {
              const bytes = Buffer.from(redactChild(parsedResult.finalMessage), "utf8");
              if (bytes.length > FINAL_MESSAGE_CAP_BYTES) {
                // Back up to a UTF-8 character boundary so the cut never leaves a lone continuation byte.
                let end = FINAL_MESSAGE_CAP_BYTES;
                while (end > 0 && (bytes[end] & 0xc0) === 0x80) end--;
                evalFinalMessage = bytes.subarray(0, end).toString("utf8");
                evalFinalMessageTruncated = true;
              } else {
                evalFinalMessage = bytes.toString("utf8");
                evalFinalMessageTruncated = false;
              }
            }
            const tailText = redactChild(parsedResult.resultText);
            stdoutTail = (stdoutTail + tailText + "\n").slice(
              -STDOUT_TAIL_CAP_BYTES,
            );
          } else {
            // A JSON-object-shaped line that did NOT parse to a `result` event
            // (truncated / malformed / wrong-shape) is a broken capture, NOT a
            // benign old-text line — flag it so the exit marker ships
            // capture_status:"parse-error" (obs P1). Plain-text lines (the
            // legacy `--print` path, e.g. the max-turns notice) do not start
            // with `{`, so they never false-trip this.
            if (line.trimStart().startsWith("{")) sawUnparsedResultLine = true;
            // Preserve the legacy bounded tail (drop oldest). Carries the
            // max-turns notice on the text path.
            stdoutTail = (stdoutTail + redacted + "\n").slice(
              -STDOUT_TAIL_CAP_BYTES,
            );
          }
        });
      }
      if (child.stderr) {
        const rlErr = createInterface({ input: child.stderr });
        streamsClosed.push(closedPromise(rlErr));
        // #8603: an unknown `--effort` VALUE is not an error to the CLI — it
        // warns on stderr and runs at the model's default effort. Mirror that
        // silent degraded mode to Sentry once per run
        // (cq-silent-fallback-must-mirror-to-sentry).
        let effortFallbackReported = false;
        rlErr.on("line", (line) => {
          const redacted = redactChild(line);
          logger.error({ fn: cronName, stream: "stderr" }, redacted);
          if (
            !effortFallbackReported &&
            line.includes(CLI_EFFORT_FALLBACK_NEEDLE)
          ) {
            effortFallbackReported = true;
            warnSilentFallback(null, {
              feature: "cron-claude-eval",
              op: "claude-eval-effort-fallback",
              message:
                "claude CLI ignored --effort (unknown value); run fell back to the default effort",
              // Same scrub + cap as every other Sentry tail sink (_cron-shared.ts
              // formatTailForSentry), not just the installation-token redaction.
              extra: { fn: cronName, line: formatTailForSentry(redacted) },
            });
          }
          // Keep a bounded tail (drop oldest) for the Sentry surface.
          stderrTail = (stderrTail + redacted + "\n").slice(-STDERR_CAP_BYTES);
        });
      }

      const finish = (r: SpawnResult) => {
        // Node may emit `exit` after `error`; one spawn = one marker, one resolve.
        if (exited) return;
        exited = true;
        if (escalationTimer) clearTimeout(escalationTimer);
        // #5766: stop heartbeating once the child has exited — no tick may land
        // after the middleware's terminal delete (would resurrect a phantom row).
        if (heartbeatTimer) clearInterval(heartbeatTimer);
        // #cost-attribution (plan Phase 2, obs P1): emit a POSITIVE marker on
        // EVERY exit — never rely on row-absence. `ok` carries the parsed cost;
        // a parse failure / old format / timeout ships a distinct capture_status
        // + null cost so "capture broke" is a shipped event, not silence.
        // `emitClaudeCostMarker` is fail-open (never throws → never reds a cron).
        const captureStatus = resolveEvalCaptureStatus(
          r.abortedByTimeout,
          evalCost,
          sawUnparsedResultLine,
        );
        emitClaudeCostMarker({
          source: `cron:${cronName}`,
          id: runId ?? cronName,
          model: evalCost?.model ?? null,
          cost_usd: evalCost?.costUsd ?? null,
          input_tokens: evalCost?.usage?.input_tokens ?? null,
          output_tokens: evalCost?.usage?.output_tokens ?? null,
          cache_read_input_tokens: evalCost?.usage?.cache_read_input_tokens ?? null,
          cache_creation_input_tokens:
            evalCost?.usage?.cache_creation_input_tokens ?? null,
          capture_status: captureStatus,
          is_error: evalCost?.isError ?? null,
          subtype: evalCost?.subtype ?? null,
          num_turns: evalCost?.numTurns ?? null,
        });
        // #8076 — one positive marker per run that had a filing-shaped deny;
        // fail-open like the cost marker, and silent at 0 (a heartbeat would
        // drown the signal). Correlate on `run_id` = the Sentry tag
        // `inngest.run_id` of the same run's `scheduled-output-missing`.
        // Also emitted, with `capture_status: "field-absent"`, when a result
        // event parsed cleanly but carried NO `permission_denials` array: a
        // CLI that stopped emitting it would otherwise read as "0 denials
        // forever" (only a parsed result can say this; timeout / no-result /
        // parse-error runs carry that in the cost marker's capture_status).
        const denyFieldAbsent = captureStatus === "ok" && !evalFilingDenials.fieldPresent;
        if (evalFilingDenials.count > 0 || denyFieldAbsent) {
          emitCronFilingDenyMarker({
            fn: cronName,
            run_id: runId ?? cronName,
            spawn_started_at: new Date(startedAt).toISOString(),
            count: evalFilingDenials.count,
            commands: evalFilingDenials.commands,
            capture_status: denyFieldAbsent ? "field-absent" : "ok",
          });
        }
        resolve(r);
      };

      // #7122 perf P3-1 — set by the `exit` handler below; declared BEFORE the abort
      // listener so the listener can stand down once the child has exited. Without it a
      // timeout firing inside the (bounded) stdio-drain window re-labelled a clean exit
      // as abortedByTimeout (the handler then skipped publication) and SIGTERMed a
      // process group that may already belong to another process.
      let exitSeen = false;
      ac.signal.addEventListener(
        "abort",
        () => {
          if (exitSeen) return;
          abortedByTimeout = true;
          if (!child.pid) return;
          const pid = child.pid;
          try {
            process.kill(-pid, "SIGTERM");
          } catch {
            // process group already gone
          }
          escalationTimer = setTimeout(() => {
            if (exited) return;
            try {
              process.kill(-pid, "SIGKILL");
            } catch {
              // already exited between SIGTERM and escalation
            }
          }, KILL_ESCALATION_MS);
        },
        { once: true },
      );

      // #7122 P2-2 — once `exit` has been seen the (bounded) stdio drain is in flight
      // and the exit verdict must win: a later `error` must not settle the spawn as -1
      // (before the drain wait, `finish` ran synchronously on `exit` and the `settled`
      // guard made a following `error` a no-op; the drain made that window async).
      child.on("exit", (exitCode, signal) => {
        exitSeen = true;
        // Snapshot BEFORE the drain wait: the verdict belongs to the moment of exit.
        const timedOut = abortedByTimeout;
        // #7122 P2-1 — kill the child's WHOLE process group on every exit, not only on
        // the timeout path. A grandchild left running here could outlive the run and read
        // the write token the handler mints into `.git/config` after this spawn resolves.
        // Best-effort: the group is usually already gone (ESRCH). The child is its own
        // group leader (`detached: true`); a grandchild that called setsid() escapes the
        // group, which is why the hook also denies every verb that could start one.
        if (child.pid) {
          try {
            process.kill(-child.pid, "SIGKILL");
          } catch {
            // process group already gone
          }
        }
        const durationMs = Date.now() - startedAt;
        // #7122 P2-2 — `exit` can fire before the pipes are drained; wait (bounded) for
        // both readlines to close so the final `result` line is never lost.
        let waitTimer: NodeJS.Timeout | undefined;
        const bound = new Promise<void>((done) => {
          waitTimer = setTimeout(done, STDIO_CLOSE_WAIT_MS);
        });
        void Promise.race([Promise.all(streamsClosed).then(() => undefined), bound]).then(() => {
          if (waitTimer) clearTimeout(waitTimer);
          finish({
            ok: exitCode === 0,
            exitCode,
            signal,
            abortedByTimeout: timedOut,
            durationMs,
            stderrTail,
            stdoutTail,
            // ADR-033 I5 deterministic capture: surface the parsed cost on the
            // SpawnResult (undefined when no result event parsed — fail-open).
            costUsd: evalCost?.costUsd,
            usage: evalCost?.usage,
            model: evalCost?.model,
            isError: evalCost?.isError ?? undefined,
            subtype: evalCost?.subtype ?? undefined,
            numTurns: evalCost?.numTurns ?? undefined,
            unfinishedStop: evalCost?.unfinishedStop ?? undefined,
            // #7122 P2-3 — present ONLY for a caller that opted in.
            ...(captureFinalMessage
              ? { finalMessage: evalFinalMessage, finalMessageTruncated: evalFinalMessageTruncated }
              : {}),
            permissionDenialCount: evalAllDenials?.permissionDenialCount,
            deniedTools: evalAllDenials?.deniedTools,
          });
        });
      });
      child.on("error", (err) => {
        // After `exit` the run's verdict is the exit's: an error here (a late kill or
        // pipe failure) is not a failed spawn, and must not be reported as one.
        if (exitSeen) return;
        const redactedMsg = redactChild(err.message ?? "");
        const redacted = new Error(redactedMsg);
        redacted.name = err.name;
        reportSilentFallback(redacted, {
          feature: "cron-claude-eval",
          op: "child_process.spawn",
          message: "claude-code spawn failed",
          extra: { fn: cronName },
        });
        finish({
          ok: false,
          exitCode: -1,
          signal: null,
          abortedByTimeout,
          durationMs: Date.now() - startedAt,
          stderrTail: stderrTail || redactedMsg,
          // No `|| redactedMsg` fallback for stdout: a child_process spawn error
          // (ENOENT, EACCES) means the child never started, so there is no stdout
          // to capture — the error message belongs on stderrTail only. #4773.
          stdoutTail,
        });
      });

      logger.info(
        { fn: cronName, spawnCwd, pid: child.pid },
        "claude-eval spawned",
      );
    });
    // Only on a settled run, and inside the try so the downgrade shapes the returned verdict.
    return pluginReseededDuringRun(reseedBaseline, cronName) ? { ...result, ok: false, pluginReseeded: true } : result;
  } finally {
    clearTimeout(timer);
    // #5766 — guarantee the heartbeat interval is cleared even if the Promise
    // executor threw synchronously (spawn/buildSpawnEnv config error) before
    // finish() ran. clearInterval on an already-cleared handle is a safe no-op.
    if (heartbeatTimer) clearInterval(heartbeatTimer);
    // #12824 — the promise settles only after `exit`, whose handler SIGKILLs the child's whole process
    // group, so no grandchild can still be writing into the HOME when it is removed.
    if (spawnHome) {
      try {
        spawnFs.removeSpawnHome(spawnHome);
      } catch (err) {
        // null, not err, and the errno code only: a recursive rm error names the entry that failed, which can be
        // a file the agent named under <HOME>/tmp (#12847 escalation). Same tag shape as the sibling ops (#8629).
        warnSilentFallback(null, {
          feature: "cron-claude-eval",
          op: "cron-spawn-home-teardown",
          message: "per-spawn HOME removal failed; teardownEphemeralWorkspace / cron-workspace-gc sweep it",
          tags: { cron: cronName },
          extra: { cron: cronName, code: (err as NodeJS.ErrnoException)?.code },
        });
      }
    }
  }
}

/**
 * #12824 (CTO T1) — ci-deploy.sh reseeds the :ro mount source in place (delete, then copy); a sentinel line that
 * changed during the run means the child may have loaded files from two plugin versions, or found files missing
 * mid-copy under the same tag. Reports once and returns true. Never throws.
 */
function pluginReseededDuringRun(plugin: ReseedBaseline | null, cronName: string): boolean {
  if (!plugin) return false;
  // An unreadable sentinel at exit reads as null and counts as a reseed (fail closed). A snapshot taken with no
  // sentinel at spawn (seedPending) means a reseed was under way when the child started.
  const textNow = spawnFs.readTextOrNull(join(plugin.root, ".seed-complete"));
  // The whole line, not the tag: every reseed writes a new timestamp, so a same-tag redeploy is caught too.
  if (!plugin.seedPending && textNow !== null && seedLineOf(textNow) === plugin.seedLine) return false;
  const tagNow = seedTagOf(textNow);
  try {
    reportSilentFallback(null, {
      feature: "cron-claude-eval",
      op: "plugin-reseeded-mid-run",
      message: "the plugin mount was reseeded while the cron's claude child ran; the run is marked not-ok",
      tags: { cron: cronName },
      extra: { cron: cronName, seedTagAtSpawn: plugin.seedTag, seedTagAtExit: tagNow },
    });
  } catch {
    // review: swallowed — a reporting failure must not turn a detected reseed back into an ok run
  }
  return true;
}

type ReseedBaseline = CronPluginRoot & { seedPending?: boolean };

/** The reseed baseline for a cron that runs plugin scripts without `--plugin-dir`; null when unresolvable. */
function pluginSeedSnapshot(): ReseedBaseline | null {
  try {
    const root = assertTrustedPluginPath(getPluginPath());
    const text = spawnFs.readTextOrNull(join(root, ".seed-complete"));
    return { root, seedTag: seedTagOf(text), seedLine: seedLineOf(text), seedPending: text === null };
  } catch {
    // review: swallowed — setup already refused an untrusted root (reported); this spawn is then unreachable
    return null;
  }
}
