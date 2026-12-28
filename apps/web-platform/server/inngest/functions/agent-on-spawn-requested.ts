// PR-B (#4379) — Inngest function `agent-on-spawn-requested`.
//
// Consumes `agent.spawn.requested` events emitted by the dashboard /send
// route AFTER `writeActionSend` and BEFORE the `messages.status` archive
// flip.
//
// PR-A (#4124, merged #4378 commit 7d5620a5) shipped a deterministic
// acknowledgment stub. PR-B replaces the body of `post-acknowledgment`
// with a per-turn Anthropic-SDK leader-prompt loop driven by
// `anthropic.messages.create` with tool-use rounds (per ADR-042).
//
// LOAD-BEARING INVARIANTS (PR-A I1/I2/I3/I5 inherited; I4 deliberately
// REVERSED — this is the first raw `@anthropic-ai/sdk` site in
// apps/web-platform/server/):
//   I1 — `installationId` is server-resolved INSIDE step 1 via
//        `resolveInstallationIdForWorkspace` (service-role read of the
//        workspaces installation credential) keyed by the SERVER-DERIVED
//        `founderId` (the user's solo workspace id; ADR-038 N2 / ADR-044).
//        The event payload type OMITS `installationId`; any consumer
//        reading `event.data.installationId` fails `tsc`.
//   I2 — Every Octokit call routes through `createGitHubAppClient(
//        installationId, founderId)` (PA-16 factory hook).
//   I3 — Idempotency key = `event.data.actionSendId`. Inngest's
//        `step.run` memoization makes the loop replay-safe: re-runs
//        return cached step results without re-invoking the SDK or
//        the cost-writer.
//   I5 — UPDATE on `action_sends` uses the service-role client.
//        Mig 067's columns (current_turn, reversal_handles,
//        cancellation_requested_at, prompt_version, undone_at,
//        current_turn_started_at) are admitted by the WORM trigger
//        because the trigger's BEFORE UPDATE OF list excludes them
//        (default-admit on non-listed columns).

import { createHash } from "node:crypto";

import Anthropic, { APIConnectionError } from "@anthropic-ai/sdk";

import { inngest } from "@/server/inngest/client";
import { getServiceClient } from "@/lib/supabase/service";
import { createGitHubAppClient } from "@/server/github/app-client";
import { assertCustomerInstallationBound } from "@/server/github/customer-bindings";
import { resolveWorkspaceRepoMetadataForWorkspace } from "@/server/resolve-installation-id-for-workspace";
import { assertWorkspaceBound } from "@/server/workspace-binding-gate";
import type { FailureReason } from "@/lib/failure-reason";
import {
  reportSpawnDeadLetter,
  reportSpawnPersistFailed,
  type SpawnLifecycle,
} from "@/server/spawn-dead-letter";
import { sanitizeToolNameForLog } from "@/lib/tool-name-sanitize";
import { warnSilentFallback } from "@/server/observability";
import { runWithByokLease, type ByokLeaseError } from "@/server/byok-lease";
import { isAnthropicCreditExhausted } from "@/server/anthropic-credit";
import { recordByokUseAndCheckCap } from "@/server/byok-cap-rpc";
import { persistTurnCostAwaitable } from "@/server/cost-writer";
import { refusalCategory, safeStopReason } from "@/server/anthropic-stop-report";
import { notifyOfflineUser, isCostBreakerReason } from "@/server/notifications";
import { ACTION_CLASSES, type ActionClass } from "@/server/scope-grants/action-class-map";
import {
  LEADER_MAX_TURNS,
  PER_SPAWN_COST_CEILING_CENTS,
  SONNET_MODEL,
  HAIKU_MODEL,
  type LeaderActionClass,
  type LeaderPromptModule,
} from "@/server/inngest/leader-prompts";
import {
  LEADER_PROMPTS,
  isKnownLeaderActionClass,
} from "@/server/inngest/leader-prompts";
import {
  buildLeaderTurnRequest,
  type LeaderPromptPin,
} from "@/server/inngest/leader-prompts/turn-request";

// UUIDv5 namespace for the per-spawn conversationId (AC6). LOAD-BEARING —
// regenerating this constant silently shifts every in-flight loop's
// conversationId and breaks cumulative-cost queries that filter by
// derived `conversation_id`. Pinned verbatim by
// `conversation-namespace-stability.test.ts`.
const CONVERSATION_NAMESPACE = "9b6dc8f1-3a7e-4c2b-8d4f-5a2e9c1b7d3e";

/**
 * UUIDv5 (sha1-namespace) per RFC 4122 §4.3. Inlined to avoid pulling
 * `uuid` + `@types/uuid` as a webplat dep — the algorithm is small and
 * the namespace is pinned at module-load (no test-only branches).
 */
function uuidv5(name: string, namespace: string): string {
  const hex = namespace.replace(/-/g, "");
  const nsBytes = Buffer.from(hex, "hex");
  const hash = createHash("sha1")
    .update(nsBytes)
    .update(Buffer.from(name, "utf8"))
    .digest();
  const bytes = Buffer.from(hash.subarray(0, 16));
  bytes[6] = (bytes[6] & 0x0f) | 0x50; // version 5
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant RFC 4122
  const h = bytes.toString("hex");
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20, 32)}`;
}

// Per-model unit pricing in USD per token. Cache-read tokens bill at 10% of
// input (5% on Sonnet and Opus 5.5 and 5.6); cache-creation tokens at 125% of input FOR THE 5-MINUTE TTL used by
// buildLeaderTurnRequest — the 1-hour TTL bills at 200% instead. The code prices
// the combined `usage.cache_creation_input_tokens` at the 5m rate (the SDK also
// returns a per-TTL split in `usage.cache_creation.ephemeral_{5m,1h}_input_tokens`,
// which is not read here), so if any call here ever passes
// `cache_control: { ttl: "1h" }` this row silently under-attributes cache writes
// by 37.5% with the pricing pin still green. (Checked: neither marker in
// that builder — the system block's nor the top-level request field's — passes a
// `ttl`, so the 5m default applies; the Guard 1 exact-shape test in
// agent-on-spawn-requested-leader-loop.test.ts pins that.)
// Verified against https://platform.claude.com/docs/en/about-claude/pricing.md
// on 2026-07-24; sonnet row re-verified 2026-09-29 at the Sonnet 5.5 launch;
// both rows re-verified 2026-10-08 at the Haiku 5.5 launch; sonnet row 2026-12-28 at the move to 5.6.
//
// VERIFY EACH ROW AGAINST ITS KEY, not against the previous row. The haiku
// entry carried Haiku *3.5*'s retired table ($0.80/$4/$0.08/$1) under the
// Haiku *4.5* key from 2026-05-25 until 2026-07-24 — a whole wrong model's
// row, not rounding drift, uniformly under-attributing 20%. These values
// flow through `write_byok_audit` into `audit_byok_use`, which is WORM
// (migration 037 raises P0001 on UPDATE/DELETE), so a wrong row is not just
// wrong going forward: every row already written is permanently
// uncorrectable, and both BYOK cap layers sum that column.
//
// SONNET IS NO LONGER TIME-VARYING. $2/$10 shipped as an "introductory" rate
// through 2026-08-31 with a rise to $3/$15 scheduled for 2026-09-01; Anthropic
// cancelled that increase and $2/$10 is now the standard price. #6942 held this
// row at the scheduled $3/$15 so it would become correct on Sep 1 without a
// second edit — it is discharged by the cancellation, not by the date passing.
//
// PER_SPAWN_COST_CEILING_CENTS does NOT track this row, and an earlier version
// of this comment was wrong to say it did. It claimed the ceiling was
// "calibrated in $3/$15 space" so ceiling and attribution shared one assumed
// rate. The ceiling is a real-dollar promise rendered to the founder by
// costBreakerCopy, and Layer 3 (8 turns × 4096 max_tokens, ≈$0.33 worst-case) is
// what bounds work — so correcting this row makes the ceiling finally mean its
// own label rather than desynchronizing anything. It stays at 260; see its
// docstring in leader-prompts/constants.ts.
//
// THE REGIME BOUNDARY IS UNDATED IN THE DATA. `audit_byok_use` carries no model
// or rate column, so a row written at $3/$15 is indistinguishable from one
// written at $2/$10, and migration 037 makes both permanent. The only partition
// key is `created_at` against this row's change date — 2026-09-03, #7774. Both
// cap layers self-heal across it (Layer 1's window is 1 rolling hour, Layer 2's
// is a single spawn, and straddling rows are the over-attributed ones, so a trip
// can only be early). Reporting does not: every lifetime aggregate spanning the
// boundary — workspace_cost_aggregate, the Today cost route, the audit page —
// permanently blends a 50%-over-attributed Sonnet segment with a correct one,
// error bounded by a third of pre-boundary Sonnet cents. Do not present those
// totals as reconcilable against the founder's Anthropic invoice.
//
// Values are pinned by model-tiers.test.ts so a drift must be deliberate.
interface PricingCard {
  inputPerToken: number;
  outputPerToken: number;
  cacheReadPerToken: number;
  cacheCreatePerToken: number;
}
// A model with prompt-length-tiered pricing (Haiku 5.5) carries the SHORT card at the
// top level and a second card in `longPrompt`. The long card applies when the turn's
// prompt tokens (input + cache read + cache creation) are STRICTLY GREATER than
// `aboveTokens`, following the pricing page's "over 100,000 tokens". The page does not
// say whether cached tokens count toward the threshold; counting them is a superset,
// which can only over-attribute (the safe direction for a cap input).
interface ModelPricing extends PricingCard {
  longPrompt?: PricingCard & { aboveTokens: number };
}
// Keys are computed properties referencing the SSOT model-ID constants
// (leader-prompts/constants.ts) so a key can never drift out of byte-identity
// with `leaderModule.model` — a lookup miss silently billed at zero before
// #9648 B-0 (the `?? {all-zeros}` fallback). Parity is CI-guarded by
// model-tiers.test.ts (#5106). Opus is intentionally absent: `leaderModule
// .model` is `AnthropicModelId` (sonnet|haiku), the only value flowing
// through `MODEL_PRICING[…]`, so opus never reaches this lookup.
// The `Partial<>` typing keeps the miss arm type-meaningful, not comment-guarded.
export const MODEL_PRICING: Partial<Record<string, ModelPricing>> = {
  // Claude Sonnet 5.6: $2 input / $10 output / $0.10 cache-read / $2.50 5m cache-write.
  // The pricing page lists the same four prices for Sonnet 5.5 (read 2026-12-28).
  // Input, output and cache-write carried over unchanged from Sonnet 5 at the 5.5
  // launch (2026-09-28; verified 2026-09-29 against
  // https://platform.claude.com/docs/en/about-claude/pricing.md and the launch
  // post, which state Sonnet 5.5 is "priced the same as Sonnet 5"). Sonnet 5's
  // own history: $2/$10 was "introductory" through 2026-08-31 with a scheduled
  // rise to $3/$15 on 2026-09-01 that Anthropic CANCELLED. Holding $3/$15
  // over-attributes cost 50%, tripping the BYOK cap early.
  //
  // CACHE READ CORRECTED 2026-10-08: $0.20 -> $0.10. The launch carry-over was wrong
  // on this one field: Sonnet 5.5 (and Opus 5.5) cache hits are priced at 0.05x base
  // input, not Sonnet 5's 0.1x. The pricing page says so twice (the model-table
  // footnote, and the prompt-caching paragraph: "$0.10 USD on Claude Sonnet 5.5").
  // Same WORM-ledger regime-boundary caveat as the 2026-09-03 note: rows written
  // before this change used $0.20 and cannot be told apart from later ones, so rolling
  // cap windows blend across it, and the error is toward over-attribution.
  [SONNET_MODEL]: {
    inputPerToken: 2 / 1_000_000,
    outputPerToken: 10 / 1_000_000,
    cacheReadPerToken: 0.1 / 1_000_000,
    cacheCreatePerToken: 2.5 / 1_000_000,
  },
  // Claude Haiku 5.5, prompt up to 100,000 tokens: $0.10 input / $0.50 output /
  // $0.01 cache-read / $0.125 5m cache-write. Prompt over 100,000 tokens (the
  // `longPrompt` card): $0.50 / $2.50 / $0.05 / $0.625. Verified 2026-10-08 against
  // https://platform.claude.com/docs/en/about-claude/pricing.md (rows "Claude Haiku
  // 5.5 (for prompts up to 100,000 tokens)" and "(... over 100,000 tokens)").
  // Haiku 4.5's row ($1 / $5 / $0.10 / $1.25) was removed with the swap: the key
  // set must equal the AnthropicModelId union, and `leaderModule.model` is read
  // per step, so no in-flight turn can look up 4.5 after the deploy.
  [HAIKU_MODEL]: {
    inputPerToken: 0.1 / 1_000_000,
    outputPerToken: 0.5 / 1_000_000,
    cacheReadPerToken: 0.01 / 1_000_000,
    cacheCreatePerToken: 0.125 / 1_000_000,
    longPrompt: {
      aboveTokens: 100_000,
      inputPerToken: 0.5 / 1_000_000,
      outputPerToken: 2.5 / 1_000_000,
      cacheReadPerToken: 0.05 / 1_000_000,
      cacheCreatePerToken: 0.625 / 1_000_000,
    },
  },
};

/**
 * #9648 B-0 — price a turn against MODEL_PRICING. A model absent from the
 * map returns NaN: the "unpriced" sentinel that makes both cost writers
 * fail closed (no $0 WORM row) and alert Sentry. Never substitutes 0.
 */
export function resolveTurnCostUsd(
  model: string,
  usage: {
    input_tokens: number;
    output_tokens: number;
    cache_read_input_tokens: number;
    cache_creation_input_tokens: number;
  },
): number {
  const base = MODEL_PRICING[model];
  if (!base) return Number.NaN;
  const promptTokens =
    usage.input_tokens +
    usage.cache_read_input_tokens +
    usage.cache_creation_input_tokens;
  const pricing: PricingCard =
    base.longPrompt && promptTokens > base.longPrompt.aboveTokens
      ? base.longPrompt
      : base;
  return (
    usage.input_tokens * pricing.inputPerToken +
    usage.output_tokens * pricing.outputPerToken +
    usage.cache_read_input_tokens * pricing.cacheReadPerToken +
    usage.cache_creation_input_tokens * pricing.cacheCreatePerToken
  );
}

/** `{ category }` for a refusal turn that names one (allowlisted), else `{}`. */
function refusalCategoryExtra(turn: unknown): { category?: string } {
  const t = turn as { stop_reason?: unknown; stop_details?: unknown };
  const category = refusalCategory(t.stop_reason, t.stop_details);
  return category ? { category } : {};
}

interface AgentSpawnRequestedEvent {
  name: "agent.spawn.requested";
  data: {
    founderId: string;
    messageId: string;
    actionClass: ActionClass;
    sourceRef: string;
    actionSendId: string;
    // NO installationId — server-resolved inside step 1.
  };
}

interface HandlerArgs {
  event: AgentSpawnRequestedEvent;
  step: {
    run<T>(name: string, cb: () => Promise<T>): Promise<T>;
  };
  logger: {
    warn: (...args: unknown[]) => void;
    info: (...args: unknown[]) => void;
    error: (...args: unknown[]) => void;
  };
  // Inngest's zero-based attempt of the current execution (#8611: carried on the turn's cost
  // marker). Optional so direct test invocations need not supply it.
  attempt?: number;
}

interface ReversalHandle {
  kind:
    | "pr_review_comment"
    | "pr_comment"
    | "issue_label"
    | "issue_comment"
    | "branch"
    | "pr";
  owner: string;
  repo: string;
  // Per-kind identifying fields. Optional union — the dashboard's undo
  // route enforces the per-kind discriminated shape.
  commentId?: number;
  prNumber?: number;
  issueNumber?: number;
  labelName?: string;
  branchRef?: string;
  /** The run's installation: the undo route may be called from a workspace with another one. */
  installationId?: number;
}

interface ToolUseBlock {
  type: "tool_use";
  id: string;
  name: string;
  input: Record<string, unknown>;
}

interface MessageContentText {
  type: "text";
  text: string;
}

type AnthropicContentBlock = ToolUseBlock | MessageContentText | { type: string };

// The `turn-${n}-claude` step's second terminal outcome (ADR-042 §I1): a
// deterministic failure it returns instead of throwing. Plain JSON, so Inngest
// memoizes it and never retries the step.
interface TurnRejection {
  // A constant tag, so no field the API ever adds to a response can be read
  // as a rejection.
  kind: "turn_rejection";
  rejected: NonNullable<ReturnType<typeof classifyLiveRejection>>;
  status: number | null;
  // The model the request named. Absent on a rejection memoized before this field.
  model?: string;
  message: string;
  stack: string;
}

function isTurnRejection(
  r: AnthropicTurnResult | TurnRejection,
): r is TurnRejection {
  return (r as { kind?: unknown }).kind === "turn_rejection";
}

interface AnthropicTurnResult {
  id: string;
  model?: string;
  stop_reason: "end_turn" | "tool_use" | "max_tokens" | string;
  content: AnthropicContentBlock[];
  usage: {
    input_tokens: number;
    output_tokens: number;
    cache_read_input_tokens?: number | null;
    cache_creation_input_tokens?: number | null;
  };
}

interface ToolResult {
  type: "tool_result";
  tool_use_id: string;
  content: string;
  is_error?: boolean;
}

export async function agentOnSpawnRequestedHandler({
  event,
  step,
  logger,
  attempt,
}: HandlerArgs): Promise<
  | { acknowledged: true; artifactUrl: string }
  | { acknowledged: false; failureReason: string }
> {
  const { founderId, messageId, actionClass, sourceRef, actionSendId } =
    event.data;

  // Step 1: resolve installation_id (I1).
  let installationId: number;
  try {
    installationId = await step.run("resolve-installation", async () => {
      // Service-role read of the user's solo workspace install credential
      // (workspaces.github_installation_id keyed id=founderId). Resolver
      // mirrors db-error → null to Sentry; a null result (not-connected,
      // not-found, or read error) throws → github_installation_unauthorized.
      const metadata = await resolveWorkspaceRepoMetadataForWorkspace(
        founderId,
        getServiceClient(),
      );
      if (metadata === null) {
        // No founder id in the text: this message reaches Sentry and Better
        // Stack verbatim via the dead-letter report (#8719).
        throw new Error("agent-on-spawn: founder has no github_installation_id");
      }
      // D2: repo_url + null is a typed refusal; no-repo + null retains the
      // existing dead-letter path below. Either way, messages.create is unreached.
      await assertWorkspaceBound(metadata);
      const install = metadata.github_installation_id;
      if (install === null) {
        throw new Error("agent-on-spawn: founder has no github_installation_id");
      }
      if (metadata.repo_url === null) {
        await assertCustomerInstallationBound(install);
      }
      return install;
    });
  } catch (err) {
    return persistFailure(step, {
      actionSendId,
      reversalHandles: [],
      reason: "github_installation_unauthorized",
      err,
      founderId,
      messageId,
      actionClass,
      sourceRef,
      logger,
    });
  }

  // Resolve the leader prompt module for this class. Unknown class OR
  // operator/CTO-disabled class → fail-closed via `leader_class_disabled`.
  //
  // Runtime kill switch (per-class dogfood escape hatch): `LEADER_CLASSES_DISABLED`
  // is a comma-separated list of `LeaderActionClass` values that the loop
  // refuses to run. Set via Doppler (`prd`) to short-circuit a misbehaving
  // class without redeploy. The operator-facing copy in
  // `failure-reason-copy.ts` ("Autonomous agent for this card class is not
  // enabled yet. CTO has been notified.") is already shipped.
  const disabledClasses = (process.env.LEADER_CLASSES_DISABLED ?? "")
    .split(",")
    .map((s) => s.trim())
    .filter((s) => s.length > 0);
  const leaderModule: LeaderPromptModule | undefined = isKnownLeaderActionClass(
    actionClass,
  )
    ? LEADER_PROMPTS[actionClass]
    : undefined;
  if (!leaderModule || disabledClasses.includes(actionClass)) {
    return persistFailure(step, {
      actionSendId,
      reversalHandles: [],
      reason: "leader_class_disabled",
      err: new Error(
        leaderModule
          ? `class ${actionClass} disabled via LEADER_CLASSES_DISABLED`
          : `no leader module for class ${actionClass}`,
      ),
      founderId,
      messageId,
      actionClass,
      sourceRef,
      logger,
    });
  }

  // Pin the prompt for the whole run: a deploy between two turns must not change
  // the system prompt, the tools or the first message, because the API checks
  // them against the thinking blocks it returned earlier (ADR-042 §I4). Build
  // nothing it covers outside this step. Model and effort stay live: that check
  // ignores them, and a model fix should reach a run in flight. A run older than
  // this step records its pin on the next replay.
  const pin = await step.run(
    "pin-leader-prompt",
    async (): Promise<LeaderPromptPin> => {
      // For kb_drift shapes that carry no GitHub target, owner/repo/number are
      // omitted: the template assembles a synthetic context from sourceRef alone.
      const parsed = tryParseSourceRef(sourceRef);
      return {
        systemPrompt: leaderModule.systemPrompt,
        tools: leaderModule.tools,
        promptVersion: leaderModule.promptVersion,
        userPrompt: leaderModule.userPromptTemplate({
          actionClass: actionClass as LeaderActionClass,
          sourceRef,
          owner: parsed?.owner,
          repo: parsed?.repo,
          number: parsed?.number,
        }),
      };
    },
  );

  // Mint conversationId deterministically (AC6) — stable across replays
  // and reproducible from `actionSendId`. Not persisted.
  const conversationId = uuidv5(actionSendId, CONVERSATION_NAMESPACE);
  const leaderId = `agent.spawn.requested:${actionClass}`;

  // Initial messages array — the assistant turn appends per loop iteration.
  const messages: Anthropic.MessageParam[] = [
    { role: "user", content: pin.userPrompt },
  ];

  // Tool surface allowlist (AC8) — per-class enumerated. Out-of-allowlist
  // tool calls short-circuit with `failure_reason = "leader_tool_invalid"`.
  const allowedTools = new Set(pin.tools.map((t) => t.name));

  // Per-spawn reversal handles ledger (AC9 — multi-artifact array).
  const reversalHandles: ReversalHandle[] = [];
  // For reports about a turn that was answered: a deploy can change the live
  // model between that answer and the report.
  let answeredBy: string = leaderModule.model;

  // Spawn-entry pause gate (feat-l5-runaway-guard PR-A, P0-A). Before the
  // turn loop — and therefore before ANY Anthropic call or audit_byok_use
  // row — refuse to run for a founder whose account is paused. This is the
  // SOLE working-pause guard: the cap RPC does NOT backstop the paused case
  // (#5919 made its kill_tripped exactly-once via `FOUND`, which correctly
  // does not re-trip an already-paused caller). So this gate FAILS CLOSED on
  // a users-read error (CTO ruling on the #5767-vs-#5919 fork) — matching the
  // fail-closed posture of the two adjacent steps (turn-1 cap-check throws on
  // RPC error; precheck-cost-ceiling fail-closes on cumulative-read error).
  let pauseState: { pausedAt: string | null; capCents: number | null };
  try {
    pauseState = await step.run("check-runtime-pause", async () => {
      const sb = getServiceClient();
      const { data, error } = await sb
        .from("users")
        .select("runtime_paused_at, runtime_cost_cap_cents")
        .eq("id", founderId)
        .maybeSingle();
      if (error) {
        // Fail-closed: an unverifiable pause state must not admit a possibly-
        // paused founder into the loop.
        throw new Error(`check-runtime-pause read failed: ${error.message}`);
      }
      const row = data as
        | { runtime_paused_at: string | null; runtime_cost_cap_cents: number | null }
        | null;
      return {
        pausedAt: row?.runtime_paused_at ?? null,
        capCents: row?.runtime_cost_cap_cents ?? null,
      };
    });
  } catch (err) {
    // Read error → halt (fail-closed). run_paused keeps the Resume-button UX;
    // persistFailure's reportSpawnDeadLetter mirrors it to Sentry (observable
    // without SSH, cq-silent-fallback-must-mirror-to-sentry).
    return persistFailure(step, {
      actionSendId,
      reversalHandles,
      reason: "run_paused",
      err,
      founderId,
      messageId,
      actionClass,
      sourceRef,
      logger,
    });
  }
  if (pauseState.pausedAt) {
    // No cost-breaker notification here (F3): the founder was already paged by
    // the byok_cap_exceeded breach that SET the pause; the Today card renders
    // this run_paused halt + a Resume button, so re-paging every subsequent
    // blocked spawn would be a notification storm from the guard itself.
    return persistFailure(step, {
      actionSendId,
      reversalHandles,
      reason: "run_paused",
      err: new Error("spawn refused: founder account is paused"),
      founderId,
      messageId,
      actionClass,
      sourceRef,
      logger,
    });
  }

  // Window anchor for the Layer-2 ceiling: `action_sends.clicked_at`, the row's
  // insert time (the table has no `created_at`; reading one failed every spawn
  // from #7774 until #8803's review). Read from the DB, NOT `new Date()`:
  // an Inngest replay re-executes this function body, so a wall-clock anchor
  // would re-derive a different window on every retry and make the ceiling
  // non-deterministic. `step.run` memoizes the DB value, so replays reuse the
  // one the first attempt saw.
  const spawnWindowStart = await step.run(
    "read-action-send-created-at",
    async () => {
      const sb = getServiceClient();
      const { data, error } = await sb
        .from("action_sends")
        .select("clicked_at")
        .eq("id", actionSendId)
        .single();
      if (error || !data?.clicked_at) {
        // Fail closed, matching the adjacent cap-check and precheck steps: a
        // missing anchor would otherwise silently widen the window back to
        // "all of history", which is the defect this read exists to close.
        throw new Error(
          `agent-on-spawn: could not read action_sends.clicked_at for ${actionSendId}: ${
            error?.message ?? "no row"
          }`,
        );
      }
      return data.clicked_at as string;
    },
  );

  // The leader prompt loop. Layer-3 backstop (LEADER_MAX_TURNS = 8 turns,
  // per ADR-041); the primary gates are the Layer-1 cap-check + Layer-2
  // cost ceiling.
  for (let n = 1; n <= LEADER_MAX_TURNS; n++) {
    // Step: turn-n-cap-check (Layer 1, AC4).
    let capResult: { cumulativeCents: number; killTripped: boolean };
    try {
      capResult = await step.run(`turn-${n}-cap-check`, async () => {
        return recordByokUseAndCheckCap({
          invocationId: `${actionSendId}-turn-${n}`,
          founderId,
          workspaceId: founderId,
          agentRole: "agent.spawn.requested",
          tokenCount: 0,
          unitCostCents: 0,
        });
      });
    } catch (err) {
      // P2-H: a transient cap-check DB error is NOT a budget breach. Use a
      // distinct reason so the operator alert reads "we couldn't verify your
      // budget", not a false "you exceeded your cap". Fail-closed (no
      // Anthropic call) is preserved — only the reason/copy differs.
      return persistFailure(step, {
        actionSendId,
        reversalHandles,
        reason: "cap_check_unavailable",
        err,
        founderId,
        messageId,
        actionClass,
        sourceRef,
        logger,
        extra: { turn: n, model: leaderModule.model },
        notify: {
          whichWindow: "cap-1h",
          cumulativeCents: null,
          ceilingCents: pauseState.capCents,
        },
      });
    }
    if (capResult.killTripped) {
      return persistFailure(step, {
        actionSendId,
        reversalHandles,
        reason: "byok_cap_exceeded",
        err: new Error("BYOK cap kill-trip"),
        founderId,
        messageId,
        actionClass,
        sourceRef,
        logger,
        extra: { turn: n, model: leaderModule.model },
        notify: {
          whichWindow: "cap-1h",
          cumulativeCents: capResult.cumulativeCents,
          ceilingCents: pauseState.capCents,
        },
      });
    }

    // Step: turn-n-precheck-cost-ceiling (Layer 2, AC15).
    //
    // `.gt("created_at", spawnWindowStart)` is what makes this PER-SPAWN. Note
    // `leaderId` is `agent.spawn.requested:${actionClass}` — an action CLASS,
    // constant across every spawn a founder ever makes of that class — so the
    // two `.eq` filters alone summed the founder's LIFETIME spend for the class.
    // Once that crossed 260¢ every later spawn of the class failed at turn 1
    // with `cost_ceiling_exceeded`, permanently, and `audit_byok_use` is WORM
    // (migration 037 raises P0001 on UPDATE/DELETE) so the balance could not be
    // trimmed. The step name, the constant name, the failure message and
    // `whichWindow: "spawn"` all already claimed per-spawn scope; only the query
    // did not. Predicate shape mirrors the windowed sibling in
    // app/api/dashboard/today/[id]/cost/route.ts, which keeps the
    // (founder_id, agent_role, created_at) index usable.
    //
    // No upper bound, deliberately — unlike that sibling, which bounds with
    // `.lte(created_at, acknowledged_at ?? now)` because it renders a settled
    // total. This gate asks "what has THIS spawn spent so far", and every row
    // after the anchor belongs to it.
    const cumulativeCents = await step.run(
      `turn-${n}-precheck-cost-ceiling`,
      async () => {
        const sb = getServiceClient();
        const result = (await sb
          .from("audit_byok_use")
          .select("unit_cost_cents")
          .eq("founder_id", founderId)
          .eq("agent_role", leaderId)
          .gt("created_at", spawnWindowStart)) as {
          data: { unit_cost_cents: number | null }[] | null;
          error: { message: string } | null;
        };
        if (result.error) {
          // Fail-closed on cumulative cost read error.
          throw new Error(
            `agent-on-spawn: audit_byok_use sum failed: ${result.error.message}`,
          );
        }
        return (result.data ?? []).reduce(
          (sum, row) => sum + (row.unit_cost_cents ?? 0),
          0,
        );
      },
    );
    if (cumulativeCents >= PER_SPAWN_COST_CEILING_CENTS) {
      return persistFailure(step, {
        actionSendId,
        reversalHandles,
        reason: "cost_ceiling_exceeded",
        err: new Error(
          `per-spawn cost ceiling reached at turn ${n} (${cumulativeCents}¢)`,
        ),
        founderId,
        messageId,
        actionClass,
        sourceRef,
        logger,
        extra: { turn: n, model: leaderModule.model },
        notify: {
          whichWindow: "spawn",
          cumulativeCents,
          ceilingCents: PER_SPAWN_COST_CEILING_CENTS,
        },
      });
    }

    // Step: turn-n-cancel-check (AC13).
    const cancelled = await step.run(
      `turn-${n}-cancel-check`,
      async () => {
        const sb = getServiceClient();
        const { data } = await sb
          .from("action_sends")
          .select("cancellation_requested_at")
          .eq("id", actionSendId)
          .maybeSingle();
        const row = data as
          | { cancellation_requested_at: string | null }
          | null;
        return Boolean(row?.cancellation_requested_at);
      },
    );
    if (cancelled) {
      return persistFailure(step, {
        actionSendId,
        reversalHandles,
        reason: "cancelled_by_operator",
        err: new Error("operator clicked Stop"),
        founderId,
        messageId,
        actionClass,
        sourceRef,
        logger,
      });
    }

    // Step: turn-n-progress-write (Realtime fanout source).
    await step.run(`turn-${n}-progress-write`, async () => {
      const sb = getServiceClient();
      const patch: Record<string, unknown> = {
        current_turn: n,
        current_turn_started_at: new Date().toISOString(),
      };
      if (n === 1) {
        patch.prompt_version = pin.promptVersion;
      }
      const { error } = await sb
        .from("action_sends")
        .update(patch)
        .eq("id", actionSendId);
      if (error) {
        throw error;
      }
    });

    // Step: turn-n-claude — opens the BYOK lease inside the step so ALS
    // cannot escape and idempotency under replay is preserved (ADR-042).
    let stepResult: AnthropicTurnResult | TurnRejection;
    try {
      stepResult = await step.run(`turn-${n}-claude`, async () => {
        return runWithByokLease(
          {
            workspaceContextUserId: founderId,
            keyOwnerUserId: founderId,
          },
          async (lease): Promise<AnthropicTurnResult | TurnRejection> => {
            // Pre-billing only: nothing after `create` resolves may be read as
            // a rejection, because by then the founder's key has been billed.
            let sdkResult: AnthropicTurnResult;
            try {
              // Raw-REST consumer (`new Anthropic({apiKey})`) — MUST use the
              // api_key row; an oauth_token cannot authenticate the REST API.
              const apiKey = await lease.getRestApiKey();
              const client = new Anthropic({ apiKey });
              sdkResult = (await client.messages.create(
                buildLeaderTurnRequest(
                  pin,
                  leaderModule.model,
                  leaderModule.effort,
                  messages,
                ),
              )) as unknown as AnthropicTurnResult;
            } catch (err) {
              // A deterministic failure is RETURNED, not thrown: Inngest
              // memoizes a returned value and never retries it, while a thrown
              // error is retried 3 times and reaches the handler as a StepError
              // with `status` and custom `name` stripped (ADR-042 §I1).
              const rejected = classifyLiveRejection(err);
              // Still retried; only the label of the final failure changes (#8783).
              if (rejected === null) throw tagTransientAnthropicError(err);
              const status = (err as { status?: unknown }).status;
              return {
                kind: "turn_rejection",
                rejected,
                status: typeof status === "number" ? status : null,
                model: leaderModule.model,
                message: String((err as Error).message),
                stack: (err as Error).stack ?? "",
              };
            }

            const usage = sdkResult.usage;
            const cacheRead = usage.cache_read_input_tokens ?? 0;
            const cacheCreate = usage.cache_creation_input_tokens ?? 0;
            const totalCostUsd = resolveTurnCostUsd(leaderModule.model, {
              input_tokens: usage.input_tokens,
              output_tokens: usage.output_tokens,
              cache_read_input_tokens: cacheRead,
              cache_creation_input_tokens: cacheCreate,
            });

            await persistTurnCostAwaitable(
              founderId,
              conversationId,
              leaderId,
              founderId,
              {
                totalCostUsd,
                usage: {
                  input_tokens: usage.input_tokens,
                  output_tokens: usage.output_tokens,
                  cache_read_input_tokens: cacheRead,
                  cache_creation_input_tokens: cacheCreate,
                },
              },
              // Cost-attribution marker (plan Phase 1). The leader loop knows
              // its model directly from the leader module config (the same
              // value that keys MODEL_PRICING above).
              // turn + attempt (#8611): attempt > 0 here means this step re-ran after
              // billing the founder's key once — the 72h rollback trigger's signal.
              { source: "leader-loop", model: leaderModule.model, turn: n, attempt },
            );
            return sdkResult;
          },
        );
      });
    } catch (err) {
      const reason = classifyAnthropicOrLeaseError(err);
      return persistFailure(step, {
        actionSendId,
        reversalHandles,
        reason,
        err,
        founderId,
        messageId,
        actionClass,
        sourceRef,
        logger,
        extra: { turn: n, model: leaderModule.model },
      });
    }
    if (isTurnRejection(stepResult)) {
      return persistFailure(step, {
        actionSendId,
        reversalHandles,
        reason: stepResult.rejected,
        // Rebuilt so Sentry gets the SDK's own message and stack.
        err: Object.assign(new Error(stepResult.message), {
          stack: stepResult.stack,
        }),
        founderId,
        messageId,
        actionClass,
        sourceRef,
        logger,
        extra: { status: stepResult.status, turn: n, model: stepResult.model ?? leaderModule.model },
      });
    }
    const turnResult: AnthropicTurnResult = stepResult;
    answeredBy = turnResult.model ?? leaderModule.model;

    // Handle stop_reason. Only end_turn and tool_use continue; any other stop
    // is terminal here. Falling through would append an assistant message with
    // no user turn after it, and the next request would 400 as a prefill.
    if (
      turnResult.stop_reason !== "end_turn" &&
      turnResult.stop_reason !== "tool_use"
    ) {
      return persistFailure(step, {
        actionSendId,
        reversalHandles,
        reason:
          turnResult.stop_reason === "refusal"
            ? "leader_refused"
            : "leader_response_truncated",
        err: new Error(`stop_reason=${safeStopReason(turnResult.stop_reason)} on turn ${n}`),
        founderId,
        messageId,
        actionClass,
        sourceRef,
        logger,
        // A refusal names its category (KNOWN_REFUSAL_CATEGORIES), allowlisted by
        // the shared helper: never model- or user-authored text. The Haiku
        // docs document no server-side fallback (not live-probed), so the dead letter is
        // the place this refusal becomes visible.
        extra: {
          turn: n,
          model: answeredBy,
          stop_reason: safeStopReason(turnResult.stop_reason),
          ...refusalCategoryExtra(turnResult),
        },
      });
    }

    // Collect tool-use blocks and validate against the per-class allowlist.
    const toolUseBlocks: ToolUseBlock[] = [];
    for (const block of turnResult.content) {
      if (block.type === "tool_use") {
        const tu = block as ToolUseBlock;
        if (!allowedTools.has(tu.name)) {
          // The name is model-chosen: sanitize it everywhere it is logged.
          const tool = sanitizeToolNameForLog(tu.name);
          return persistFailure(step, {
            actionSendId,
            reversalHandles,
            reason: "leader_tool_invalid",
            err: new Error(`tool ${tool} not in allowlist for ${actionClass}`),
            founderId,
            messageId,
            actionClass,
            sourceRef,
            logger,
            extra: { turn: n, model: answeredBy, tool },
          });
        }
        toolUseBlocks.push(tu);
      }
    }

    // Execute tool calls via createGitHubAppClient (I2).
    const toolResults: ToolResult[] = [];
    for (let i = 0; i < toolUseBlocks.length; i++) {
      const tu = toolUseBlocks[i];
      const result = await step.run(`turn-${n}-tool-${i}`, async (): Promise<ToolExecResult> => {
        // The pin can hold a tool that a later deploy took away from this class,
        // and executeTool serves every class, so ask the live module too.
        if (!leaderModule.tools.some((t) => t.name === tu.name)) {
          warnSilentFallback(null, {
            feature: "spawn-agent",
            op: "leader-tool-withdrawn",
            message: "agent-on-spawn: the model called a tool that a deploy removed during the run",
            tags: { tool: sanitizeToolNameForLog(tu.name) },
          });
          const left = leaderModule.tools.map((t) => t.name).filter((name) => allowedTools.has(name));
          return {
            content: JSON.stringify({
              error:
                `tool ${tu.name} was removed during this run and will not come back. Do not call it again. ` +
                `Still available: ${left.join(", ") || "none"}`,
            }),
            isError: true,
          };
        }
        return executeTool(
          installationId,
          founderId,
          tu,
          actionClass as LeaderActionClass,
        );
      });
      toolResults.push({
        type: "tool_result",
        tool_use_id: tu.id,
        content: result.content,
        is_error: result.isError,
      });
      const made = result.handles ?? (result.handle ? [result.handle] : []);
      reversalHandles.push(...made.map((handle) => ({ ...handle, installationId })));
    }

    // Loop control: end_turn → write artifact + ack. tool_use → next turn.
    if (turnResult.stop_reason === "end_turn") {
      const artifactUrl =
        reversalHandles.length > 0
          ? deriveArtifactUrl(reversalHandles[0])
          : "";
      try {
        await step.run("mark-acknowledged", async () => {
          const sb = getServiceClient();
          const { error } = await sb
            .from("action_sends")
            .update({
              acknowledged_at: new Date().toISOString(),
              artifact_url: artifactUrl,
              reversal_handles: reversalHandles,
            })
            .eq("id", actionSendId);
          if (error) {
            throw error;
          }
        });
      } catch (err) {
        return persistFailure(step, {
          actionSendId,
          reversalHandles,
          reason: "acknowledgment_persist_failed",
          err,
          founderId,
          messageId,
          actionClass,
          sourceRef,
          logger,
        });
      }
      return { acknowledged: true, artifactUrl };
    }

    // tool_use → append assistant content + tool_result blocks for next turn.
    messages.push({
      role: "assistant",
      // The response's own blocks, sent back as they came.
      content: turnResult.content as Anthropic.ContentBlockParam[],
    });
    if (toolResults.length > 0) {
      messages.push({
        role: "user",
        content: toolResults,
      });
    }
  }

  // Loop exhausted without end_turn → max-turns failure.
  return persistFailure(step, {
    actionSendId,
    reversalHandles,
    reason: "leader_max_turns_exceeded",
    err: new Error(`leader loop exhausted ${LEADER_MAX_TURNS} turns`),
    founderId,
    messageId,
    actionClass,
    sourceRef,
    logger,
    extra: { model: answeredBy },
    notify: {
      // A turn-count halt carries no trustworthy dollar figure.
      whichWindow: "spawn",
      cumulativeCents: null,
      ceilingCents: null,
    },
  });
}

// --- Helpers ----------------------------------------------------------------

interface ToolExecResult {
  content: string;
  isError: boolean;
  handle?: ReversalHandle;
  /** For a tool that leaves several things to undo, or none. */
  handles?: ReversalHandle[];
}

async function executeTool(
  installationId: number,
  founderId: string,
  tu: ToolUseBlock,
  actionClass: LeaderActionClass,
): Promise<ToolExecResult> {
  const octokit = await createGitHubAppClient("customer", installationId, founderId);
  const input = tu.input;
  try {
    switch (tu.name) {
      case "createComment": {
        const { owner, repo, issue_number, body } = input as {
          owner: string;
          repo: string;
          issue_number: number;
          body: string;
        };
        const { data } = (await octokit.request(
          "POST /repos/{owner}/{repo}/issues/{issue_number}/comments",
          { owner, repo, issue_number, body },
        )) as { data: { id: number; html_url: string } };
        // Per AC9: issue-targeted classes (triage.p0p1_issue,
        // knowledge.kb_drift) emit `issue_comment` handles; PR-targeted
        // classes (engineering.{pr_review_pending,ci_failed}) emit
        // `pr_comment` handles. The GitHub API endpoint is the same; the
        // kind distinguishes the reversal verb path the dashboard undo
        // route uses.
        const isIssueClass =
          actionClass === "triage.p0p1_issue" ||
          actionClass === "knowledge.kb_drift";
        return {
          content: JSON.stringify({ id: data.id, html_url: data.html_url }),
          isError: false,
          handle: {
            kind: isIssueClass ? "issue_comment" : "pr_comment",
            owner,
            repo,
            commentId: data.id,
            issueNumber: issue_number,
          },
        };
      }
      case "createPullRequestReviewComment": {
        const { owner, repo, pull_number, body, path, line, side, commit_id } =
          input as {
            owner: string;
            repo: string;
            pull_number: number;
            body: string;
            path: string;
            line: number;
            side?: string;
            commit_id?: string;
          };
        const { data } = (await octokit.request(
          "POST /repos/{owner}/{repo}/pulls/{pull_number}/comments",
          {
            owner,
            repo,
            pull_number,
            body,
            path,
            line,
            commit_id: commit_id ?? "",
            side: (side === "LEFT" || side === "RIGHT" ? side : "RIGHT") as
              | "LEFT"
              | "RIGHT",
          },
        )) as { data: { id: number; html_url: string } };
        return {
          content: JSON.stringify({ id: data.id, html_url: data.html_url }),
          isError: false,
          handle: {
            kind: "pr_review_comment",
            owner,
            repo,
            commentId: data.id,
            prNumber: pull_number,
          },
        };
      }
      case "addLabels": {
        const { owner, repo, issue_number, labels } = input as {
          owner: string;
          repo: string;
          issue_number: number;
          labels: string[];
        };
        // Undo must leave a label that was there before, so read first. Labels ignore case.
        const { data: issue } = (await octokit.request(
          "GET /repos/{owner}/{repo}/issues/{issue_number}",
          { owner, repo, issue_number },
        )) as { data: { labels?: (string | { name?: string })[] } };
        const seen = new Set(
          (issue.labels ?? []).map((l) => (typeof l === "string" ? l : (l.name ?? "")).toLowerCase()),
        );
        const handles = labels
          .filter((name) => !seen.has(name.toLowerCase()) && seen.add(name.toLowerCase()))
          .map((labelName): ReversalHandle => ({ kind: "issue_label", owner, repo, issueNumber: issue_number, labelName }));
        try {
          const { data } = (await octokit.request(
            "POST /repos/{owner}/{repo}/issues/{issue_number}/labels",
            { owner, repo, issue_number, labels },
          )) as { data: { name: string }[] };
          return { content: JSON.stringify({ added: data.map((l) => l.name) }), isError: false, handles };
        } catch (err) {
          // Without a clear no, GitHub may have added them, and a second try would then read them as there before.
          const status = (err as { status?: number } | null)?.status ?? 0;
          return { ...toolError(err), ...(status >= 400 && status < 500 ? {} : { handles }) };
        }
      }
      case "createBranch": {
        const { owner, repo, branch_name, sha } = input as {
          owner: string;
          repo: string;
          branch_name: string;
          sha: string;
        };
        const { data } = (await octokit.request(
          "POST /repos/{owner}/{repo}/git/refs",
          { owner, repo, ref: `refs/heads/${branch_name}`, sha },
        )) as { data: { ref: string } };
        return {
          content: JSON.stringify({ ref: data.ref }),
          isError: false,
          handle: { kind: "branch", owner, repo, branchRef: branch_name },
        };
      }
      case "createBlob": {
        const { owner, repo, content, encoding } = input as {
          owner: string;
          repo: string;
          content: string;
          encoding?: string;
        };
        const { data } = (await octokit.request(
          "POST /repos/{owner}/{repo}/git/blobs",
          { owner, repo, content, encoding: encoding ?? "utf-8" },
        )) as { data: { sha: string } };
        return {
          content: JSON.stringify({ sha: data.sha }),
          isError: false,
        };
      }
      case "createCommit": {
        const params = input as {
          owner: string;
          repo: string;
          message: string;
          tree: string;
          parents?: string[];
        };
        const { data } = (await octokit.request(
          "POST /repos/{owner}/{repo}/git/commits",
          params,
        )) as { data: { sha: string } };
        return {
          content: JSON.stringify({ sha: data.sha }),
          isError: false,
        };
      }
      default:
        return {
          content: JSON.stringify({ error: `unknown tool ${tu.name}` }),
          isError: true,
        };
    }
  } catch (err) {
    return toolError(err);
  }
}

function toolError(err: unknown): ToolExecResult {
  const message = err instanceof Error ? err.message : String(err);
  const status = (err as { status?: number } | null)?.status;
  return { content: JSON.stringify({ error: message, status }), isError: true };
}

function deriveArtifactUrl(handle: ReversalHandle): string {
  switch (handle.kind) {
    case "pr_review_comment":
    case "pr_comment":
    case "issue_comment":
      return `https://github.com/${handle.owner}/${handle.repo}/issues/${handle.issueNumber ?? handle.prNumber ?? 0}#issuecomment-${handle.commentId ?? 0}`;
    case "issue_label":
      return `https://github.com/${handle.owner}/${handle.repo}/issues/${handle.issueNumber ?? 0}`;
    case "branch":
      return `https://github.com/${handle.owner}/${handle.repo}/tree/${handle.branchRef ?? ""}`;
    case "pr":
      return `https://github.com/${handle.owner}/${handle.repo}/pull/${handle.prNumber ?? 0}`;
  }
}

interface ParsedSourceRef {
  owner: string;
  repo: string;
  number: number;
}

function tryParseSourceRef(sourceRef: string): ParsedSourceRef | null {
  const m = sourceRef.match(/^(?:pr|issue|secret-scan)-([^:]+):([^:]+):(\d+)$/);
  if (!m) return null;
  return { owner: m[1], repo: m[2], number: parseInt(m[3], 10) };
}

// 408, 409 and 429 are transient: the SDK retries them itself, and Inngest
// retries whatever still fails. Every other 4xx fails the same way on retry.
const TRANSIENT_4XX = new Set([408, 409, 429]);

// Classifies the LIVE error inside the `turn-${n}-claude` step. `status` and a
// custom `name` do not survive Inngest's StepError serialization, so this is
// the only place they can be read. Returns null for anything retryable, which
// the step rethrows. Never `instanceof Anthropic.APIError`: the leader-loop
// suite mocks the SDK without it.
function classifyLiveRejection(
  err: unknown,
): "byok_lease_unavailable" | "anthropic_request_rejected" | null {
  const { name, status, message } = (err ?? {}) as {
    name?: unknown;
    status?: unknown;
    message?: unknown;
  };
  if (name === "MissingByokKeyError") return "byok_lease_unavailable";
  if (typeof status !== "number" || status < 400 || status >= 500) return null;
  if (TRANSIENT_4XX.has(status)) return null;
  // The founder's account, not the request: an invalid key, billing, missing
  // permission, an exhausted credit balance or the founder's own spend cap.
  // The last two arrive as 400 invalid_request_error, not 402.
  if (
    status === 401 ||
    status === 402 ||
    status === 403 ||
    isAnthropicCreditExhausted(String(message ?? "")) ||
    /specified API usage limits/i.test(String(message ?? ""))
  ) {
    return "byok_lease_unavailable";
  }
  // A request built wrong (400/404/413/422…).
  return "anthropic_request_rejected";
}

// The labels a thrown transient Anthropic error carries across the step
// boundary (#8783). The tag IS the FailureReason, so the classifier below needs
// no translation table.
const TRANSIENT_ANTHROPIC_CAUSES: readonly string[] = [
  "anthropic_rate_limited",
  "anthropic_timeout",
] as const satisfies readonly FailureReason[];

// `ByokLeaseError.cause` values (server/byok-lease.ts). `oauth_unusable` is defensive exhaustiveness: this path leases through
// `getRestApiKey()` only, which never reads the operator subscription row, so the cause cannot reach it today.
// Exhaustive by construction (#11599): a `Record` keyed on every `ByokLease` cause fails `tsc` when a cause is added
// without a decision here, where `satisfies` on an array only checks membership.
const BYOK_LEASE_CAUSE_MAP: Record<ByokLeaseError["cause"], true> = {
  fetch_failed: true,
  decrypt_failed: true,
  escape: true,
  subscription_limit: true,
  oauth_unusable: true,
  auth_mode_unresolved: true,
  auth_mode_unavailable: true,
};
const BYOK_LEASE_CAUSES: ReadonlySet<string> = new Set(Object.keys(BYOK_LEASE_CAUSE_MAP));

// Tags a retryable LIVE error inside `turn-${n}-claude` with its FailureReason,
// while `status` and the SDK class are still readable: it returns a fresh Error
// with the SDK's message and stack and a string own-property `cause`, the one
// field that survives Inngest's StepError serialization (ADR-042 §I1,
// 2026-09-25 amendment). Runs only when classifyLiveRejection returned null, so
// the 408/409/5xx arm mirrors that function's TRANSIENT_4XX and `< 500` bounds. Connection errors are
// matched by `instanceof`, never `name`: the SDK sets `name === "Error"` on
// both connection classes, and Next.js minifies `constructor.name`. Anything
// else (e.g. a ByokLeaseError, whose own cause must survive) is returned as-is.
function tagTransientAnthropicError(err: unknown): unknown {
  const status = (err as { status?: unknown } | null)?.status;
  let cause: "anthropic_rate_limited" | "anthropic_timeout" | null = null;
  if (status === 429) {
    cause = "anthropic_rate_limited";
  } else if (
    (typeof status === "number" && (status === 408 || status === 409 || status >= 500)) ||
    err instanceof APIConnectionError
  ) {
    cause = "anthropic_timeout";
  }
  if (cause === null) return err;
  const tagged = new Error(String((err as Error).message), { cause });
  tagged.stack = (err as Error).stack ?? tagged.stack;
  return tagged;
}

// Classifies what reaches the handler's catch: in production an Inngest
// StepError carrying only message, stack and a string `cause`. Positive match
// only (#8803): a failure no arm identifies is OUR defect and pages, rather
// than reading as an Anthropic timeout.
function classifyAnthropicOrLeaseError(err: unknown): FailureReason {
  const cause = (err as { cause?: unknown } | null)?.cause;
  if (typeof cause === "string") {
    if (BYOK_LEASE_CAUSES.has(cause)) return "byok_lease_unavailable";
    if (TRANSIENT_ANTHROPIC_CAUSES.includes(cause)) return cause as FailureReason;
  }
  return "leader_internal_error";
}

async function persistFailure(
  step: HandlerArgs["step"],
  args: {
    actionSendId: string;
    /** What the run already wrote to GitHub. Undo needs it, also when the run failed. */
    reversalHandles: readonly ReversalHandle[];
    reason: FailureReason;
    err: unknown;
    founderId: string;
    messageId: string;
    actionClass: ActionClass;
    sourceRef: string;
    logger: HandlerArgs["logger"];
    /**
     * Cost-breaker notification context (feat-l5-runaway-guard PR-A). Present
     * only at the cost/turn-cap/pause call sites; its presence + a reason in
     * COST_BREAKER_NOTIFY_REASONS is what triggers the single notify call.
     */
    notify?: {
      whichWindow: "spawn" | "cap-1h";
      cumulativeCents: number | null;
      ceilingCents: number | null;
    };
    /** Extra discriminators for the dead-letter line (e.g. status, turn, model). */
    extra?: Record<string, unknown>;
  },
): Promise<{ acknowledged: false; failureReason: string }> {
  const { actionSendId, reversalHandles, reason, err } = args;

  // Single notification site (AC3), BEFORE the action_sends UPDATE. Wrapped in
  // its OWN memoized step.run so Inngest fires it EXACTLY ONCE across function
  // replays/retries
  // (a raw side-effect here re-executes on every replay → duplicate founder
  // pages) AND awaits completion so the push/email isn't torn down at a later
  // step boundary. `notifyOfflineUser` never throws (it mirrors its own send
  // failures to Sentry via op=notify-cost-breaker), so the step always
  // succeeds and can never mask the terminal state write. `isCostBreakerReason`
  // means cancelled_by_operator / run_paused / infra reasons never page.
  const notify = args.notify;
  if (notify && isCostBreakerReason(reason)) {
    await step.run("notify-cost-breaker", () =>
      notifyOfflineUser(args.founderId, {
        type: "cost_breaker_tripped",
        reason,
        which_window: notify.whichWindow,
        context: {
          cumulativeCents: notify.cumulativeCents,
          ceilingCents: notify.ceilingCents,
        },
      }),
    );
  }

  try {
    await step.run("persist-failure", async () => {
      const sb = getServiceClient();
      const { error } = await sb
        .from("action_sends")
        .update({
          failure_reason: reason,
          ...(reversalHandles.length > 0
            ? { reversal_handles: reversalHandles, artifact_url: deriveArtifactUrl(reversalHandles[0]) }
            : {}),
        })
        .eq("id", actionSendId);
      if (error) {
        throw error;
      }
    });
  } catch (persistErr) {
    // Reported to Sentry + pino with a hashed founder id, never via the Inngest
    // ctx logger (not pino, so it would log the raw id) (#8719).
    reportSpawnPersistFailed({
      reason,
      actionSendId,
      founderId: args.founderId,
      err: persistErr,
    });
  }

  // After the memoized steps, so a replay never re-reports — the file's own
  // settle-side convention (#8841); a notify-cost-breaker step exhaustion
  // propagates to onFailure→settle, which reports that run's dead-letter via
  // the settle path (lifecycle `failed`). Message path with a `reason` tag, so
  // sentry_alert.spawn_agent_dead_letter can match it (#8719); never throws
  // (server/spawn-dead-letter.ts).
  reportSpawnDeadLetter({
    reason,
    actionClass: args.actionClass,
    err,
    extra: {
      ...args.extra,
      founderId: args.founderId,
      messageId: args.messageId,
      sourceRef: args.sourceRef,
      actionSendId,
    },
  });
  return { acknowledged: false, failureReason: reason };
}

// --- Lifecycle settle (#8803) ---
//
// A run the handler never finished leaves no terminal state: a retry-exhausted
// throw (six steps have no try/catch, and a synchronous throw lands here too),
// the `finish` timeout, or an Inngest-level cancel. The Today card would stay on
// "Working" and nobody would be paged. Inngest reports these through two
// DIFFERENT signals, measured on v1.45.1 and v1.53.0 (#12787):
//   - a failure past retries fires `onFailure` (`inngest/function.failed`);
//   - the finish timeout AND an API/dashboard cancel fire only
//     `inngest/function.cancelled` — `onFailure` never sees them.
// Both route to ONE settle function with retries and idempotency. `onFailure`
// only FORWARDS, because the SDK pins its `-failure` function to a single retry
// with no idempotency, so a brief DB blip there would leave the card stuck.
// ADR-042 §I6; the fleet rule is ADR-251.

/** `timeouts.finish` is built from this, so the `timed_out` hint cannot drift from it. */
export const FINISH_TIMEOUT_MS = 10 * 60_000;

// Covers an in-flight step request on web-1 that Inngest does not abort when it
// cancels: in async mode at most ONE step request is in flight per run, and
// every `action_sends` writer in the loop is a single UPDATE, so 2 minutes
// outlasts it. A forwarded failure skips it — that run has already ended.
const SETTLE_GRACE = "2m";

const REQUESTED_FUNCTION_ID = "agent-on-spawn-requested";
const ORPHANED_EVENT = "agent.spawn.orphaned";
const CANCELLED_EVENT = "inngest/function.cancelled";

// The fixed message for an envelope that fails validation. It keeps the Sentry
// issue title and grouping bounded: a forged value never becomes message text.
// (The correlation middleware still attaches the envelope as scope extra, which
// the scrubber hashes by key only; see the #8803 review.)
const INVALID_ENVELOPE_MESSAGE = "agent-on-spawn-settle: lifecycle envelope failed validation";

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
// Inngest run ids are ULIDs (measured on v1.45.1 and v1.53.0; ADR-251). Required: the settle
// function's idempotency key is the run id, so a missing one would collapse
// every such settle onto one key.
const RUN_ID_RE = /^[0-9A-HJKMNP-TV-Z]{26}$/;

// The SDK's cancelled payload type omits `data.event`, and neither lifecycle
// type carries `ts`, so every field here is read through a narrowed local shape
// and guarded.
interface LifecycleEnvelope {
  id?: unknown;
  name?: unknown;
  ts?: unknown;
  data?: {
    event?: unknown;
    run_id?: unknown;
    error?: unknown;
    ts?: unknown;
  };
}

interface OnFailureArgs {
  event: LifecycleEnvelope;
  step: {
    sendEvent(
      id: string,
      payload: { name: string; data: Record<string, unknown> },
    ): Promise<unknown>;
  };
}

interface SettleArgs {
  event: LifecycleEnvelope;
  step: HandlerArgs["step"] & {
    sleep(id: string, duration: string): Promise<unknown>;
  };
  attempt?: number;
}

type SettleLifecycle = Exclude<SpawnLifecycle, "settle_failed" | "stale_working">;

interface SettleTarget {
  actionSendId: string;
  founderId: string;
  messageId: string;
  // A cancel provably before the finish timeout: only then can a pending Stop
  // be what ended the run.
  stopEligible: boolean;
  // Optional atomic re-verification of the sweep's age predicate: appended as
  // an OR filter on the settle UPDATE so a row freshened between select and
  // update (a late-starting run's first turn write) writes 0 rows instead of
  // being settled (TOCTOU, review P2). ISO string; null/absent = unchanged.
  staleBeforeIso?: string;
}

function asString(v: unknown): string | null {
  return typeof v === "string" ? v : null;
}

function asNumber(v: unknown): number | null {
  return typeof v === "number" && Number.isFinite(v) ? v : null;
}

function asRecord(v: unknown): Record<string, unknown> | null {
  return typeof v === "object" && v !== null ? (v as Record<string, unknown>) : null;
}

/** A known ActionClass, else "unknown": a forged class never mints Sentry issues. */
function knownActionClass(v: unknown): string {
  const raw = asString(v);
  return raw !== null && (ACTION_CLASSES as readonly string[]).includes(raw) ? raw : "unknown";
}

/** The run id when it has the ULID shape Inngest issues, else null. */
function runIdOrNull(v: unknown): string | null {
  const raw = asString(v);
  return raw !== null && RUN_ID_RE.test(raw) ? raw : null;
}

/**
 * `onFailure` for `agent-on-spawn-requested`: forward the failed run to
 * `agent-on-spawn-settle`. Reads `event.data.*` — the failure envelope is not
 * the original event, and the ctx `runId` is this function's own run.
 */
export async function agentOnSpawnRequestedOnFailure({ event, step }: OnFailureArgs): Promise<void> {
  const data = event.data ?? {};
  const error = asRecord(data.error) ?? {};
  // The failure envelope's own `id` equals the failed run's id (measured on
  // v1.45.1 and v1.53.0), so it backs up a missing `data.run_id`.
  const runId = asString(data.run_id) ?? asString(event.id);
  try {
    await step.sendEvent("forward-orphan", {
      name: ORPHANED_EVENT,
      data: {
        event: data.event ?? null,
        run_id: runId,
        error: {
          name: asString(error.name) ?? "Error",
          message: asString(error.message) ?? "",
        },
        ts: asNumber(event.ts),
      },
    });
  } catch (err) {
    // Reached only once the forward exhausted its retries (the SDK gives this
    // function one). The settle function will never run, so this is the page.
    reportSpawnDeadLetter({
      reason: "leader_internal_error",
      actionClass: knownActionClass(asRecord(asRecord(data.event)?.data)?.actionClass),
      err,
      lifecycle: "settle_failed",
      extra: { failedRunId: runIdOrNull(runId) },
    });
  }
}

/**
 * Settle a run the handler never finished. Never throws: a settle failure is
 * itself paged as `(settle_failed)`, because the card may still show "Working".
 */
export async function agentOnSpawnSettleHandler({
  event,
  step,
  attempt,
}: SettleArgs): Promise<{ settled: boolean }> {
  const isCancel = event.name === CANCELLED_EVENT;
  const data = event.data ?? {};
  const original = asRecord(data.event);
  const originalData = asRecord(original?.data);
  const failedRunId = runIdOrNull(data.run_id);
  const actionClass = knownActionClass(originalData?.actionClass);

  // Queued-to-lifecycle-event span. Measured from when the event was QUEUED, not
  // when the run started, which skews toward `timed_out`: fine for an operator hint.
  const endTs = isCancel ? asNumber(event.ts) : asNumber(data.ts);
  const startTs = asNumber(original?.ts);
  const elapsedMs = endTs !== null && startTs !== null ? endTs - startTs : null;
  const lifecycle: SettleLifecycle = !isCancel
    ? "failed"
    : elapsedMs !== null && elapsedMs >= FINISH_TIMEOUT_MS
      ? "timed_out"
      : "cancelled";

  const actionSendId = asString(originalData?.actionSendId);
  const founderId = asString(originalData?.founderId);
  const messageId = asString(originalData?.messageId);
  const valid =
    original?.name === "agent.spawn.requested" &&
    actionSendId !== null &&
    UUID_RE.test(actionSendId) &&
    founderId !== null &&
    UUID_RE.test(founderId) &&
    messageId !== null &&
    UUID_RE.test(messageId) &&
    failedRunId !== null;

  if (!valid) {
    // Validated before any step, so this runs once and pages once.
    reportSpawnDeadLetter({
      reason: "leader_internal_error",
      actionClass,
      err: new Error(INVALID_ENVELOPE_MESSAGE),
      lifecycle: "settle_failed",
      extra: { failedRunId, elapsedMs },
    });
    return { settled: false };
  }

  const target: SettleTarget = {
    actionSendId,
    founderId,
    messageId,
    // A missing timestamp cannot prove the cancel came before the timeout, so
    // it takes the paged side rather than honouring a pending Stop.
    stopEligible: lifecycle === "cancelled" && elapsedMs !== null,
  };
  const extra = {
    founderId,
    messageId,
    sourceRef: asString(originalData?.sourceRef),
    actionSendId,
    failedRunId,
    elapsedMs,
  };

  if (isCancel) await step.sleep("settle-grace", SETTLE_GRACE);

  let outcome: { wrote: boolean; reason: FailureReason };
  try {
    outcome = await settleOrphanedSpawn(step, target, attempt ?? 0);
  } catch (err) {
    // Reached only once the step exhausted its retries: one page.
    reportSpawnDeadLetter({
      reason: "leader_internal_error",
      actionClass,
      err,
      lifecycle: "settle_failed",
      extra,
    });
    return { settled: false };
  }

  // After the memoized step, so a replay never re-reports (unlike
  // persistFailure's own report, #8841). Reported only for rows THIS settle wrote.
  if (outcome.wrote) {
    const forwarded = asRecord(data.error);
    reportSpawnDeadLetter({
      reason: outcome.reason,
      actionClass,
      err: isCancel
        ? new Error(lifecycle === "timed_out" ? "run cancelled at the finish timeout" : "run cancelled")
        : {
            name: asString(forwarded?.name) ?? "Error",
            message: asString(forwarded?.message) ?? "",
          },
      lifecycle,
      extra,
    });
  }
  return { settled: outcome.wrote };
}

/**
 * The one memoized step. Every query is scoped to the founder, so a forged or
 * mismatched envelope matches zero rows and reports nothing.
 *
 * EXPORTED for `cron-agent-spawn-stale-settle` (#8839): the sweep settles each
 * stale row through THIS path — never a second write path — passing its own
 * per-row `stepId` (step ids must be unique within a run; the settle step name
 * is otherwise fixed for the lifecycle caller).
 */
export async function settleOrphanedSpawn(
  step: HandlerArgs["step"],
  target: SettleTarget,
  attempt: number,
  stepId = "settle-orphaned-spawn",
): Promise<{ wrote: boolean; reason: FailureReason }> {
  return step.run(stepId, async () => {
    const sb = getServiceClient();
    const { actionSendId, founderId, messageId } = target;

    // A cancel before the finish timeout, after the founder clicked Stop, is
    // the Stop honoured. Everything else is a defect and pages: a crash is a
    // defect whatever the founder asked, and a timeout with a pending Stop is a
    // hang (Stop only sets the column; nothing cancels the run on it). A read
    // error takes the paged side.
    let reason: FailureReason = "leader_internal_error";
    if (target.stopEligible) {
      const { data, error } = await sb
        .from("action_sends")
        .select("cancellation_requested_at")
        .eq("id", actionSendId)
        .eq("user_id", founderId)
        .eq("message_id", messageId)
        .maybeSingle();
      const row = data as { cancellation_requested_at: string | null } | null;
      if (!error && row?.cancellation_requested_at) reason = "cancelled_by_operator";
    }

    // Report on the rows THIS UPDATE returned: zero rows covers every no-op —
    // a terminal state already recorded, a concurrent writer that won, a gone
    // row, or an envelope that is not that founder's.
    const updateBase = sb
      .from("action_sends")
      .update({ failure_reason: reason })
      .eq("id", actionSendId)
      .eq("user_id", founderId)
      .eq("message_id", messageId)
      .is("failure_reason", null)
      .is("acknowledged_at", null)
      .is("undone_at", null);
    const updateQ = target.staleBeforeIso
      ? updateBase.or(
          `and(current_turn_started_at.is.null,created_at.lt.${target.staleBeforeIso}),current_turn_started_at.lt.${target.staleBeforeIso}`,
        )
      : updateBase;
    const { data: written, error } = await updateQ.select("id");
    if (error) {
      // The code only: a PostgREST message can echo a value.
      throw new Error(
        `settle-orphaned-spawn: action_sends update failed (code ${(error as { code?: string }).code ?? "unknown"})`,
      );
    }
    if ((written ?? []).length > 0) return { wrote: true, reason };

    // A retry after a write that committed but whose step then failed: the
    // UPDATE now sees zero rows, so read back. A rare double page (when
    // persistFailure had written the same reason) beats silence.
    if (attempt > 0) {
      const { data } = await sb
        .from("action_sends")
        .select("failure_reason")
        .eq("id", actionSendId)
        .eq("user_id", founderId)
        .eq("message_id", messageId)
        .maybeSingle();
      if ((data as { failure_reason: string | null } | null)?.failure_reason === reason) {
        return { wrote: true, reason };
      }
    }
    return { wrote: false, reason };
  });
}

export const agentOnSpawnSettle = inngest.createFunction(
  {
    id: "agent-on-spawn-settle",
    retries: 3,
    // Both payloads carry the ORPHANED run's id; one settle per run.
    idempotency: "event.data.run_id",
    triggers: [
      {
        event: CANCELLED_EVENT,
        // Literal `==`, so it never matches the SDK's own `…-failure` id. Built
        // from the client id, which the SDK prefixes onto every function id.
        if: `event.data.function_id == '${inngest.id}-${REQUESTED_FUNCTION_ID}'`,
      },
      { event: ORPHANED_EVENT },
    ],
  } as unknown as Parameters<typeof inngest.createFunction>[0],
  agentOnSpawnSettleHandler as unknown as Parameters<typeof inngest.createFunction>[1],
);

// --- end lifecycle settle ---

export const agentOnSpawnRequested = inngest.createFunction(
  {
    id: REQUESTED_FUNCTION_ID,
    idempotency: "event.data.actionSendId",
    retries: 3,
    // AC7 — 10-minute timeout. 8 turns × 60s per-turn budget + 2 min
    // for step replay + DB writes.
    timeouts: {
      // Queue bound: a run that has not STARTED within the finish bound is
      // cancelled, which settles its row through the evented path BEFORE the
      // stale-Working sweep's 15m bound can settle it — a queued-never-started
      // run can then never execute turns against a settled row (#8839 review).
      start: `${FINISH_TIMEOUT_MS / 60_000}m`,
      finish: `${FINISH_TIMEOUT_MS / 60_000}m`,
    },
    // #8803: a run that fails past its retries is forwarded to
    // agent-on-spawn-settle; a timeout or cancel reaches it directly.
    onFailure: agentOnSpawnRequestedOnFailure,
    triggers: { event: "agent.spawn.requested" },
  } as unknown as Parameters<typeof inngest.createFunction>[0],
  agentOnSpawnRequestedHandler as unknown as Parameters<typeof inngest.createFunction>[1],
);
