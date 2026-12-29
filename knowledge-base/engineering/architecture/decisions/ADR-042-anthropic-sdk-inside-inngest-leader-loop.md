---
title: Anthropic SDK inside Inngest function bodies — leader-loop topology
status: accepted
date: 2026-05-25
related: [4379, 4124, 4378]
related_adrs: [ADR-030, ADR-041, ADR-251]
related_plans:
  - knowledge-base/project/plans/archive/20261013-014038-2026-05-25-feat-anthropic-leader-loop-pr-b-plan.md
related_specs:
  - knowledge-base/project/specs/archive/20261013-014038-feat-4379-anthropic-leader-loop/spec.md
brand_survival_threshold: single-user incident
---

# ADR-042: Anthropic SDK inside Inngest function bodies — leader-loop topology

## Status

**Accepted** (2026-05-25, PR #4379).

Lands in the same PR as ADR-041 and migration 069 per `requires_adr: true` in the PR-B plan frontmatter. This ADR is the load-bearing precondition for the first raw `@anthropic-ai/sdk` `messages.create` site to land inside `apps/web-platform/server/` — until this ADR is accepted, the deferred-stub shape from PR-A (#4378) stands.

## Context

PR-A (`#4378`, commit `7d5620a5`) shipped the operator-clicked "Spawn agent / Fix link" substrate: an `agent.spawn.requested` Inngest event, the `agent-on-spawn-requested.ts` function with `resolve-installation → post-acknowledgment → mark-acknowledged → persist-failure` step sequence, the `action_sends` WORM table with mig 064's reshape admitting UPDATEs on `acknowledged_at`/`artifact_url`/`failure_reason`, and the `createGitHubAppClient` factory with per-Octokit-call audit. The function is *acknowledgment-only*: every operator click produces a pre-templated PR comment or `soleur/acknowledged` issue label. No autonomous AI output.

PR-B replaces the body of `step.run("post-acknowledgment", …)` (`agent-on-spawn-requested.ts:149-174`) with a per-turn loop driven by `anthropic.messages.create` with tool-use rounds. The loop spans 5 per-action-class registries and enforces a $2.00 per-spawn cost ceiling, a flat 8-turn ceiling, and BYOK lease + cap gates (see ADR-041 for cap enforcement). This is the **first raw `@anthropic-ai/sdk` call site inside `apps/web-platform/server/`** — all existing Anthropic traffic flows through `@anthropic-ai/claude-agent-sdk` `query()` (sub-process, ADR-033) or type-only imports (e.g., `soleur-go-runner.ts:91`).

Functional-discovery (plan-time 2026-05-25) evaluated three reusable substrates and rejected each:

| Substrate | Rejection rationale |
|---|---|
| `@anthropic-ai/claude-agent-sdk` (`query()`) | Claude-Code-style harness (filesystem/shell/MCP); no per-turn token-usage hooks for `persistTurnCost`; no native cost-cap short-circuit. Owns its own permission model — incompatible with our per-class tool allowlist. |
| Vercel AI SDK `ToolLoopAgent` | Provider-abstraction; loses Anthropic-specific cache-aware accounting (`cache_read_input_tokens` + `cache_creation_input_tokens`) the dashboard depends on. Step-count cap only, no cost cap. |
| Temporal `agentic-loop` cookbook | Separate workflow substrate; would fork the Inngest-vs-Temporal substrate decision (ADR-030) for one feature. |

The leader loop is therefore custom — a thin wrapper around `anthropic.messages.create` (~40 lines per the Temporal cookbook precedent). The architectural risk is in the *Inngest integration*, not the SDK call itself.

**Brand-survival threshold: single-user incident.** Operator (`ops@jikigai.com`) is the sole dogfooder; cross-tenant guard inherited from PR-A; cost runaway is operator-funded (BYOK) but a single runaway during dogfood is brand-survival-relevant — the operator IS the brand at this stage.

## Decision

**The leader-loop topology pins five load-bearing invariants. Each invariant is enforced by a sentinel test that fails CI if drift is detected.**

### I1 — Per-turn `step.run` topology

For each turn `n` in `[1..maxTurns]`, the Inngest function body issues:

1. `step.run("turn-${n}-cap-check", …)` — pre-call BYOK cap gate via `recordByokUseAndCheckCap` (see ADR-041).
2. `step.run("turn-${n}-precheck-cost-ceiling", …)` — per-spawn $2.00 ceiling check against cumulative `byok_audit` rows.
3. `step.run("turn-${n}-cancel-check", …)` — operator-set `action_sends.cancellation_requested_at` short-circuit.
4. `step.run("turn-${n}-progress-write", …)` — UPDATE `current_turn = ${n}`, `current_turn_started_at = now()`. Triggers Supabase Realtime fanout.
5. `step.run("turn-${n}-claude", …)` — opens `runWithByokLease`, calls `anthropic.messages.create`, awaits `persistTurnCost`.
6. `step.run("turn-${n}-tool-${i}", …)` per tool_use block — invokes the GitHub tool via `createGitHubAppClient` Octokit.

Step names are deterministic and keyed off `actionSendId` + turn index. **Inngest replay determinism** memoizes successful step results: on retry, only failed steps re-run. This is the cost-correct shape per Inngest replay semantics — a transient SDK error in turn 5 does NOT re-bill turns 1-4.

**Sentinel test**: `apps/web-platform/test/server/inngest/agent-on-spawn-requested-leader-loop.test.ts` replays a forced-fail turn-2 and asserts only turn-2 re-runs. The same file's "Guard 2 — deterministic rejections are returned from the step" block pins the two terminal outcomes below.

> **Amended 2026-09-24 (leader-loop prompt-caching fix).** `turn-${n}-claude` now has two terminal outcomes, `AnthropicTurnResult | TurnRejection`. A deterministic API rejection (any 4xx other than 408/409/429) and a missing key (`MissingByokKeyError`) are **returned** from the step as plain JSON (`{ rejected, status, message, stack }`), not thrown, so they are never step failures and never retried. The reason: a thrown error reaches the handler as an Inngest `StepError` whose `status` is dropped and whose custom `name` is rewritten to `"Error"`, so the handler could not tell a rejection from a timeout, and `retries: 3` re-sent the same rejected request three more times. The status is read on the live error inside the step, before the key is billed; everything after `messages.create` resolves stays outside that `try`. Transient failures (408/409/429, 5xx, connection errors, lease `fetch_failed`/`escape`) are still thrown and retried as before. Lease `decrypt_failed` is deterministic but is still thrown, by stated exception; it costs nothing and classifies correctly through its string `cause`, which does survive the round-trip. A deterministic 400 for an exhausted credit balance or the founder's own spend cap is classified as `byok_lease_unavailable`, not as a rejected request. A rejection appears as a *completed* step in the Inngest UI; the dead-letter log line and the Sentry event are the signal. Precedent for "returned = terminal, thrown = retried": `apps/web-platform/server/inngest/middleware/run-log.ts` (#5674, a returned `{ ok:false }`).

> **Amended 2026-09-25 (#8783, #8803).** A transient that is still THROWN now carries its `FailureReason` as a string own-property `cause`: inside the step, `tagTransientAnthropicError` reads the live error and throws a fresh Error with its message, stack and that `cause`. That is the one field that survives the StepError round-trip, and `ByokLeaseError` already relies on it. A 429 is tagged `anthropic_rate_limited`. A 408, 409 or 5xx, or any error that is `instanceof APIConnectionError`, is tagged `anthropic_timeout`. The check is `instanceof`, not `name`, because the SDK sets `name === "Error"` on both connection classes. The error is still thrown and retried 3 times; only the label of the final failure changes. The handler's classifier now matches positively only: a lease `cause`, or a transient tag. Any other thrown error is `leader_internal_error`, which pages. This newly pages any error in `turn-${n}-claude` that is neither a lease error nor a tagged Anthropic transient, for example a post-billing cost-write failure or a `TypeError`: defects on our side that used to read as an Anthropic timeout. Rejected alternative: #8783's final-attempt `TurnRejection` keyed on `ctx.maxAttempts`, because that field is optional in SDK 3.54.2, so the final attempt cannot be known.

> **Amended 2026-12-28 (#14551):** see point 1 of the amendment of that date below.

### I2 — BYOK lease opens INSIDE each SDK-calling `step.run`

`runWithByokLease({ workspaceContextUserId, keyOwnerUserId }, fn)` (`byok-lease.ts:338`) uses AsyncLocalStorage to attach the operator's BYOK key to SDK calls inside the callback. **The ALS context CANNOT escape a `step.run` boundary** — Inngest serializes step results to durable storage; the next step starts with a fresh callback frame, no ALS context. Therefore:

- The lease MUST be acquired inside the `step.run("turn-${n}-claude", …)` callback, NOT outside.
- The lease scope MUST close BEFORE the `step.run` returns.
- On retry, ONLY the failing turn re-acquires the lease (matches `cfo-on-payment-failed.ts:198-217` precedent).

The reference impl at `cfo-on-payment-failed.ts:198-217` is currently a stub returning `{tokenCount:0, unitCostCents:0}` (carries the `byok-audit-writer-sweep: out-of-scope` marker). PR-B does real work and therefore the marker is absent; the `byok-audit-writer-sweep` lint (`apps/web-platform/test/server/byok-audit-writer-sweep.test.ts`) asserts a real `persistTurnCost(` call inside the new lease scope.

**Lease envelope inequality** (per learning `2026-05-24-token-cache-margin-vs-consumer-budget-envelope.md`): each per-turn lease must satisfy `lease.remaining_at_entry ≥ remaining_turns_max_wall_clock + slack`. For 8 turns × ~60s budget with slack, the lease factory must mint with `minRemainingMs ≥ 90s` floor on the per-turn re-acquisition.

**Sentinel test**: existing `byok-audit-writer-sweep.test.ts` covers the new lease site (SERVER_DIR scope). No marker comment; real `persistTurnCost` call asserted.

### I3 — Per-class enumerated tool allowlist

Each leader prompt module (`apps/web-platform/server/inngest/leader-prompts/{class}.ts`) exports an explicit `tools: AnthropicToolDef[]` array. The dispatcher inside `turn-${n}-tool-${i}` resolves the model's tool name against the per-class allowlist; an out-of-allowlist call short-circuits with `failure_reason = "leader_tool_invalid"`.

Per-class allowlists:

| Class | Tools |
|---|---|
| `engineering.pr_review_pending` | `createPullRequestReviewComment`, `createComment` |
| `engineering.ci_failed` | `createComment` |
| `triage.p0p1_issue` | `addLabels`, `createComment` |
| `security.cve_alert` | `createBranch`, `createBlob`, `createCommit`, `createPullRequest`, `createComment` |
| `knowledge.kb_drift` | `createBranch`, `createBlob`, `createCommit` |

All tool implementations route through `createGitHubAppClient(installationId, founderId)`. **NEVER `probeOctokit` (audit-skipping); NEVER raw `new Octokit()`.**

The system prompt for each class MUST enumerate the available tools by name. Per learning `2026-05-05-baseline-prompt-must-declare-capabilities-or-model-fabricates-missing-tools.md`, omitting the tool list from the system prompt leads to the model fabricating tool calls outside the allowlist.

**Sentinel tests**:

- `apps/web-platform/test/server/inngest/leader-prompts/tool-surface.test.ts` — `grep -nE "probeOctokit\(|new Octokit\(" leader-prompts/ agent-on-spawn-requested.ts` returns 0.
- `apps/web-platform/test/server/inngest/leader-prompts/prompt-version-stability.test.ts` — each module's system prompt enumerates its tools.

> **Amended 2026-12-28 (#14551):** see point 4 of the amendment of that date below.

### I4 — Prompt versioning pinned at loop start

Each leader-prompt module exports `promptVersion: "v${number}.${number}.${number}"` — a **developer-maintained version string** bumped on every material edit to systemPrompt / userPromptTemplate / tools. At loop start (`turn-1-progress-write`), the active module's `promptVersion` is written to `action_sends.prompt_version`. In-flight runs are deterministic against the prompt-version they started with.

**Why developer-maintained instead of hashed source**: JS engine `.toString()` of arrow functions varies across Node major versions (whitespace, comment preservation). A `sha256(systemPrompt + userPromptTemplate.toString() + …)` hash would silently diverge between CI (Node 22) and prod (Node 24), breaking in-flight replay determinism on runtime upgrades. The manual bump trades type-checker enforcement (developers can forget to bump) for runtime stability (Kieran review M6, 2026-05-25).

**Sentinel test**: prompt-version-stability test asserts the type narrows to `\`v${number}.${number}.${number}\``.

> **Amended 2026-12-28 (#14551):** see points 2 and 3 of the amendment of that date below.

### I5 — `cache_control: ephemeral` ON; cache tokens load-bearing in `persistTurnCost`

All Anthropic calls use `cache_control: { type: "ephemeral" }` markers on the system prompt + tool definitions *(placement superseded 2026-09-24 — see the amendment below)*. The `cache_read_input_tokens` + `cache_creation_input_tokens` fields from the SDK response MUST flow through `persistTurnCost(...)`'s usage object. Per learning `2026-05-12-stub-handlers-as-silent-undercount-vectors.md`, omitting these fields under-counts dashboard input cost by ~90% (with caching ON, the bulk of "real" input tokens land in `cache_read_input_tokens`).

`persistTurnCost` is **awaited** inside the per-turn `step.run` (Kieran review B2 fix); the cost row commits before the next step's progress-write triggers the Supabase Realtime fanout. This makes the Today card's cumulative cost display read the just-completed turn deterministically (no race window).

**Sentinel test**: `byok-audit-writer-sweep` lint + `agent-on-spawn-requested-leader-loop.test.ts` assertion that mocked SDK calls returning cache fields propagate to the RPC call args, plus the same file's "Guard 1 — leader-loop cache breakpoints" block (≤ 4 and exactly 2 breakpoints per request, for every class in `LEADER_PROMPTS` and every turn).

> **Amended 2026-09-24 (leader-loop prompt-caching fix).** Marker placement is now **one explicit marker on the last system block plus top-level automatic caching** (`cache_control` on the request), never one per tool definition. The Messages API caps a request at 4 breakpoints, the automatic one included, and `security.cve_alert` has 5 tools, so per-tool markers made every one of its turns a 400. Render order is tools → system → messages, so the system marker already covers the tools, though today tools + system sit below every leader model's minimum cacheable length, so that marker is inert until prompts grow and the real caching comes from the automatic breakpoint, which moves forward each turn so calls 2..N read the growing conversation from cache. Both markers keep the 5-minute default TTL, which `MODEL_PRICING`'s cache-write rate assumes. If the TTL ever changes, change both, and keep the explicit marker's TTL ≥ the top-level one (a 1-hour automatic entry after a 5-minute marker is a 400).

> **Amended 2026-12-28 (#14551):** see point 5 of the amendment of that date below.

### I6 — Every leader-loop run ends in a terminal `action_sends` state, with four tracked exceptions

*Added 2026-09-25 (#8803).* For failures the handler catches, the body writes the terminal state through `persistFailure`. A run the body did not finish is settled by `agent-on-spawn-settle`. That covers a retry-exhausted throw from one of the steps with no try/catch, a synchronous throw, the `timeouts.finish` cutoff (built from `FINISH_TIMEOUT_MS`) and an Inngest-level cancel. The settle function is reached two ways: from the handler's `onFailure`, which forwards `agent.spawn.orphaned`, and from the `inngest/function.cancelled` listener. It writes `leader_internal_error` (paged) with a conditional, founder-scoped UPDATE. The one exception is a cancel that lands before the timeout on a row where the founder had clicked Stop; that row gets `cancelled_by_operator`. The dead-letter message carries the lifecycle (`(failed)`, `(cancelled)`, `(timed_out)` or `(settle_failed)`), so each cause gets its own Sentry issue. The exceptions, all tracked in #8839: a run Inngest loses; a `persist-failure` write that fails inside `persistFailure`; and a settle or `onFailure` forward that exhausts its retries (both page `(settle_failed)`, but nothing is written). The fleet-wide rule, and the measured server semantics behind it, are in [ADR-251](ADR-251-inngest-terminal-record-handles-both-lifecycle-signals.md). Triage: `knowledge-base/engineering/operations/runbooks/spawn-dead-letter-triage.md`.

## Consequences

### Positive

- **Replay-safe**: per-turn `step.run` topology + Inngest memoization = no double-billing on retry.
- **Cap-safe**: ADR-041's pre-call gate runs inside each turn's step; never bypassed.
- **Tool-safe**: per-class allowlist + system-prompt enumeration kills the fabricated-tool risk.
- **Cache-correct**: dashboard cost reads match Anthropic Console (no 90% under-count).
- **Prompt-stable**: in-flight runs deterministic against `promptVersion` pin even across leader-prompt edits.

### Negative / accepted trade-offs

- **First raw `@anthropic-ai/sdk` site in `server/`**. PR-A's invariant I4 ("No Anthropic SDK in PR-A") is deliberately reversed in PR-B. The `byok-audit-writer-sweep` lint widens to cover the new site without the `out-of-scope` marker.
- **Developer-maintained `promptVersion`**: relies on developer discipline to bump; mitigation = code-review checklist item + test failure on type-narrowing violations.
- **Per-turn lease re-acquisition** is counterintuitive (cannot span turns). ADR-041 + this ADR explicitly document. Code comments at the lease-opening site reference both ADRs.
- **No fallback to `@anthropic-ai/claude-agent-sdk` `query()`** if `messages.create` fails at runtime — by design (single substrate; failure paths route through the `failure_reason` taxonomy in ADR-041's AC10).

### Sentinel test suite (load-bearing)

| Sentinel | Path | Asserts |
|---|---|---|
| Loop replay determinism | `test/server/inngest/agent-on-spawn-requested-leader-loop.test.ts` | I1 |
| Deterministic rejections returned, not retried (Guard 2, 2026-09-24) | `test/server/inngest/agent-on-spawn-requested-leader-loop.test.ts` | I1 |
| BYOK audit writer sweep | `test/server/byok-audit-writer-sweep.test.ts` (existing, widened scope) | I2 + I5 |
| Cache-breakpoint cap and placement (Guard 1, 2026-09-24) | `test/server/inngest/agent-on-spawn-requested-leader-loop.test.ts` | I5 |
| Tool surface allowlist | `test/server/inngest/leader-prompts/tool-surface.test.ts` | I3 |
| Prompt version stability | `test/server/inngest/leader-prompts/prompt-version-stability.test.ts` | I3 + I4 |
| ADR ordinal guard | `scripts/check-adr-ordinals.sh` | this ADR + ADR-041 exist with required headings |

## Alternatives Considered

1. **Adopt `@anthropic-ai/claude-agent-sdk`** — rejected; per-turn cost-cap + per-class tool allowlist + cache-aware token persistence are not first-class hooks in that SDK.
2. **Adopt Vercel AI SDK `ToolLoopAgent`** — rejected; provider-abstraction loses Anthropic-specific cache token accounting that the dashboard depends on.
3. **Move to Temporal `agentic-loop`** — rejected; forks the Inngest-vs-Temporal substrate decision (ADR-030) for one feature.
4. **Hash-based `promptVersion`** — rejected; JS engine `.toString()` is runtime-dependent (Kieran review M6).
5. **`persistTurnCost` fire-and-forget** — rejected; Kieran review B2 surfaced the cost-vs-Realtime race that the await closes.
6. **Inngest Realtime (`step.realtime.publish()`)** for in-flight progress channel — deferred to a follow-up issue post-PR-B per Reality-Check Findings row 3 (brainstorm locked Supabase Realtime).
7. **`cache_control` on every tool definition** — rejected 2026-09-24: exceeds the 4-breakpoint cap at ≥ 3 tools once automatic caching takes a slot (`security.cve_alert` has 5), and tools + system is below the minimum cacheable length anyway.
8. **Carrying a rejection verdict across the step boundary in the thrown error** (a custom error `name`, or a message tag plus `NonRetriableError`) — rejected 2026-09-24: Inngest's error serialization rewrites custom names to `"Error"` and drops `status`, so a name carrier does not survive. A string `cause` or a message tag does survive, but needs a parser, a membership check and a serializer fixture; a returned value is memoized as-is and needs none of them.

## References

- Spec: `knowledge-base/project/specs/archive/20261013-014038-feat-4379-anthropic-leader-loop/spec.md`
- Brainstorm: `knowledge-base/project/brainstorms/archive/20261013-014038-2026-05-25-pr-b-anthropic-leader-loop-brainstorm.md`
- Plan: `knowledge-base/project/plans/archive/20261013-014038-2026-05-25-feat-anthropic-leader-loop-pr-b-plan.md`
- PR-A substrate (merged): #4378 (commit `7d5620a5`)
- Reference Inngest impls: `apps/web-platform/server/inngest/functions/cfo-on-payment-failed.ts:198-217`, `github-on-event.ts:208`
- BYOK lease: `apps/web-platform/server/byok-lease.ts:338`
- Cost writer: `apps/web-platform/server/cost-writer.ts:72-160`
- BYOK lint: `apps/web-platform/test/server/byok-audit-writer-sweep.test.ts`
- PR-A function body: `apps/web-platform/server/inngest/functions/agent-on-spawn-requested.ts:149-228`
- Critical learnings:
  - `2026-05-12-stub-handlers-as-silent-undercount-vectors.md` (I5)
  - `2026-05-05-baseline-prompt-must-declare-capabilities-or-model-fabricates-missing-tools.md` (I3)
  - `2026-05-24-token-cache-margin-vs-consumer-budget-envelope.md` (I2 envelope inequality)
  - `2026-05-19-inngest-substrate-five-bug-cascade.md` (smoke-test dev Inngest)
  - `2026-05-12-pr-a1-implementation-and-multi-reviewer-convergence.md` (onText cumulative — out of scope for v1 non-streaming)

## Amendment — 2026-12-25 (#14514)

Reconciles stale per-spawn ceiling figures and spend-limit semantics recorded in the original 2026-05-25 text (OD-08 / `#14514`):

1. **Per-spawn cost ceiling SSOT (`$2.00` → `$2.60`):** The `$2.00` figure in `## Context` and `### I1` (step 2, `turn-${n}-precheck-cost-ceiling`) is superseded. The live per-spawn ceiling was raised to `$2.60` in `#5849` (anchored to `ADR-041`) and extracted in `#14514` to the zero-import shared module `apps/web-platform/lib/leader-loop-constants.ts` (`PER_SPAWN_COST_CEILING_CENTS = 260`), re-exported by `apps/web-platform/server/inngest/leader-prompts/constants.ts` so both server enforcement and client UI copy (`components/dashboard/failure-reason-copy.ts`) share one single source of truth.
2. **Stop-subsequent-turns enforcement semantics:** `turn-${n}-cap-check` and `turn-${n}-precheck-cost-ceiling` run **before** dispatching turn `n` against previously persisted `audit_byok_use` rows. Once either the rolling 1-hour BYOK spend limit (`ADR-041`) or the `$2.60` per-spawn ceiling is reached, Soleur stops starting subsequent turns — it cannot abort a turn already dispatched to Anthropic. The turn that trips the ceiling (or any turn already in progress when an operator clicks Stop) completes and bills directly to the customer's Anthropic account.
3. **Cache-aware recording vs. provider billing authority (`## Consequences → Positive → Cache-correct`):** The note that dashboard cost reads `"match Anthropic Console"` specifically describes fixing the ~90% cache-read under-count by persisting `cache_read_input_tokens` and `cache_creation_input_tokens`. It is not a guarantee of exact invoice parity: Soleur displays recorded spend for completed SDK responses, whereas the Anthropic Console and invoice remain the billing source of truth (excluding in-flight turns, direct non-Soleur key usage, unpriced models, transient write drops, and late provider adjustments or taxes).

## Amendment — 2026-12-28 (#14551): the prompt is pinned per run

The API now checks the thinking blocks it returned earlier against the `system`, `tools` and messages of the next request. A deploy between two turns of one run could change those, because every replay rebuilt them from the live leader module. The rules below supersede the sentences they name.

1. **I1, new step:** `pin-leader-prompt` runs once per run, right after the kill-switch check and before turn 1. It memoizes the system prompt, the tool definitions, `promptVersion` and the rendered first user message.
2. **I4, how the pin works:** every turn builds its request from that step's result, and `turn-1-progress-write` stores the pinned version in `action_sends.prompt_version`, not the active module's. Until this change, "in-flight runs are deterministic" was true only while no deploy landed. A run that was already in flight when the step shipped records its pin on its next replay and keeps it from there.
3. **What stays live:** `model`, `effort` and `max_tokens`. The API's check ignores them, and a fix to the model should reach a run in flight.
4. **I3, two checks:** a tool outside the pinned list still ends the run with `leader_tool_invalid`, now before the tool step. A tool that is pinned but that the live module has since dropped returns an error result to the model and does not run, so removing a tool takes effect at once.
5. **I5, where the markers sit:** `buildLeaderTurnRequest` in `leader-prompts/turn-request.ts` owns both `cache_control` markers, `max_tokens` and `output_config`. It has no Inngest import, so the model comparison sends the same request as production. The placement rule itself is unchanged.
6. **Effort is explicit:** each leader module must state its `effort`, so a new default at a model launch cannot change it unseen. `null` means the request carries no `output_config`; the Haiku classes use it.

**Data:** the pin holds fixed prompt text plus the owner, repository and number (or source reference) that the triggering event already carries, so Inngest stores nothing new. If a later change passes `scrubbedContent` to `userPromptTemplate`, the pin step would store that content too, and this needs a fresh look.
