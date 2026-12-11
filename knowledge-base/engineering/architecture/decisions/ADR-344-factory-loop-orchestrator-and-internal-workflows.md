---
title: Factory Loop Orchestrator, Internal Workflows, and Swappable Provider Factories (OrchestratorFactory & RuntimeFactory)
status: proposed
date: 2026-12-11
issue: 13980
related: [13980, 11556, 11681, 8611, 5736]
amends: []
supersedes: none
related_adrs: [ADR-030-inngest-as-durable-trigger-layer, ADR-075-agent-sandbox-tenant-read-isolation, ADR-100, ADR-309, ADR-325-egress-credential-injection-is-a-property-of-the-hop, ADR-331-tunnel-and-access-gate-live-in-the-zone-owning-account, ADR-337-adopt-local-hybrid-kb-semantic-retrieval, ADR-339-report-only-review-seats-run-under-a-required-credential-strip-prefix]
brand_survival_threshold: single-user incident
---

# ADR-344: Factory Loop Orchestrator, Internal Workflows, and Swappable Provider Factories (`OrchestratorFactory` & `RuntimeFactory`)

Brainstorm: `knowledge-base/project/brainstorms/2026-12-11-factory-loop-orchestrator-and-workflows-brainstorm.md` (`Ref #13980`).
Excalidraw Architecture & Sequence Diagrams:

- Logical Architecture Stack (5-Layer Authority Model): <https://app.excalidraw.com/s/GsZKtODg2s/7wc0J72drpj>
- Feature / Bug Fix Full Loop: <https://app.excalidraw.com/s/GsZKtODg2s/9d5K4eRgUbh>
- Parallel Agents & Red-Main Andon Cord: <https://app.excalidraw.com/s/GsZKtODg2s/1qryOP1EPiJ>

> **Status: `proposed` (ADR-seed).** Parked behind Epic `#13980`'s off-ICP soft freeze until Pilot #1–3 stage-spend telemetry triggers implementation or Partner #6+ / 24x7 SLA requires moving off Soleur's singleton Inngest host.

## Context

Soleur's current autonomous engineering lifecycle self-orchestrates multi-phase workflows (`go` -> `brainstorm` -> `plan` -> `work` -> `review` -> `compound` -> `ship`) inside long-lived LLM sessions governed by large prose skills (`commands/go.md` ~101 KB, `skills/brainstorm/SKILL.md` ~144 KB, `AGENTS.rules.md` ~42 KB) and **49 non-test hook scripts** in `.claude/hooks/`. This creates four structural limitations:

1. **Context compaction amnesia & prose-policing overhead:** Long multi-phase sessions forget earlier workflow steps after compaction, forcing incremental hook additions to enforce phase ordering.
2. **Token & retry cost drag:** Finance flagged Segment B active-month cost-to-serve at `44.9–46.4%` (above the `<40%` target) before retry waste (`51%` duplicate cron spend measured prior to `#8611`) or founder-escalation time.
3. **Missing outer backward-loop & Andon-cord automation:** `DECLARED_TRANSITIONS` (`plugins/soleur/lib/workflow-fidelity.ts`) models forward handoffs but lacks deterministic `ci_gate -> Implement`, `Review -> Implement`, `Review -> Plan`, and automated `main`-broken pause/repair loops — even though parallel agent sessions on `jikig-ai/soleur` already trigger red-main collisions (`#5951`, `#12610`, `#12733`) and merge-queue stalls (`#14008`, `#13994`, `#13988`, `#13963`).
4. **Orchestrator SPOF & SSPL 1.0 licensing risk:** Soleur's current self-hosted Inngest server (`apps/web-platform/infra/cloud-init-inngest.yml`) runs as a **singleton host** with host-local Redis AOF (`/mnt/data`) and uses the **SSPL 1.0**-licensed `inngest/inngest` binary — acceptable for internal crons and Partners 1–5 under a Mon–Fri CET business-hours SLA, but unsuitable as an unguarded single point of failure for 24/7 multi-tenant customer orchestration.

External benchmarks reviewed on 2026-12-11:

- **Warp Open Factory Spec (`v0.1`, MIT):** ~25–30% overlap (declarative authoring layer only); omits isolation, redaction, spend caps, WORM audit, and tenant deploys. Parked (Option A) and logged in `knowledge-base/product/competitive-intelligence/tier-3-warp-factories.md`.
- **Uber PortCon Factory Deck (Nov 2026):** Validated *"Think in loops, not phases"*, single unified agent + skills (avoiding separate agent islands), warm inner loops for prompt-cache reuse (`-50%` session cost), deterministic CI failure classification before waking agents, dedicated read-only Review harness, SHA-pinned approvals, reusable main-repair loop, and *gate-first, then grade* benchmarks.

## Decision

### 0. Logical Architecture Layers & Persistent AI CTO Invariants

Soleur's foundational product principle is a **Persistent AI CTO** that accompanies the customer's product throughout its lifetime, independently of individual sessions, models, orchestrator backends, and agent harnesses. **Resetting execution context between stages is desirable. Resetting engineering context is not.**

The logical architecture is explicitly separated into **five distinct layers** — provider factories are **abstraction boundaries, not independent sources of engineering authority**:

| Layer | Component | Responsibility |
|---|---|---|
| **1. Founder** | Founder (`app.soleur.ai`) | Business objectives · requirements · approvals (4 authenticated SHA-pinned cards) |
| **2. Persistent AI CTO** *(Phase 2+: Dept Leaders)* | **Persistent AI CTO** owning **Canonical project knowledge & memory** | Engineering strategy · prioritization · technical decisions · customer relationship. Holds and curates **Canonical project knowledge & memory** (*Architecture · history · roadmap · constraints · operational knowledge* via Soleur KB + `ADR-337`). |
| **3. Factory Loop Orchestrator** | **Factory Loop Orchestrator** backed by **`OrchestratorFactory`** | Deterministic state machine · transitions · scheduling · recovery · budgets · approvals (`Inngest v4 \| CF Workflows \| Restate`). Holds zero engineering authority, zero customer relationship, and zero domain memory. |
| **4. Workflows & Stage Execution** | **Workflow definitions** (`Stages, policies and transitions`) + **Stage executor** (`Bounded execution and verification`) | Declarative internal stage graphs (`Brainstorm \| Plan \| Implement \| Review(RO) \| Compound \| Ship`) and bounded stage execution/verification (`ci_gate`, `Main Guard` Andon Cord). |
| **5. Provider Factories** | **`AgentHarnessFactory`** + **`RuntimeFactory`** | Swappable agent harnesses (`Claude Code \| Codex \| Grok \| Devin \| OpenCode`) and isolated compute runtimes (`Task VM \| bwrap \| Kubernetes \| managed sandboxes / CF Sandbox`). |

**Explicit Architectural Invariants (load-bearing):**

1. **Orchestrator replaceability without identity/memory loss:** The Factory Loop Orchestrator (`OrchestratorFactory`) MUST be replaceable (e.g., Inngest v4 → Cloudflare Workflows + Durable Objects or Restate) without changing the identity, canonical knowledge, or engineering objectives of the Persistent AI CTO.
2. **Scoped, versioned project context on every stage dispatch:** Every short-lived stage execution MUST receive a **scoped, versioned project context projection (`projectContextRef`)** derived from the Persistent AI CTO's canonical project knowledge & memory **in addition to** the task-specific `artifactManifest`. Fresh execution sessions clear conversational noise while preserving engineering continuity — preventing short-lived sessions from reintroducing the exact context loss the Persistent AI CTO exists to eliminate.
3. **Provider factories hold zero engineering authority:** `OrchestratorFactory`, `AgentHarnessFactory`, and `RuntimeFactory` are pure swap/isolation seams; all engineering strategy, architectural constraints, and prioritization originate solely from the Persistent AI CTO (bounded by Founder approvals).

### 1. Durable Execution State Machine & Internal Workflows Contract

Extract deterministic workflow routing out of LLM prose into the **Factory Loop Orchestrator** executing **internal-only** declarative **Workflow definitions** (`plugins/soleur/workflows/*.yaml` referencing modular `stages/*.md` shared with CLI `SKILL.md` wrappers) via the **Stage executor**.

**Separation of stage vs. lifecycle status:** `RunState` explicitly separates **what** the workflow is doing (`stage: Stage`) from its **recoverable execution lifecycle status** (`status: RunStatus`), so asynchronous waits, crash recovery, retries, cancellations, and escalations are modeled as first-class durable states:

```ts
type Stage = "brainstorm" | "plan" | "implement" | "ci_gate" | "review" | "compound" | "ship";

type RunStatus =
  | "queued"            // admitted; waiting for initial dispatch or concurrency slot
  | "running"           // stage actively executing inside Stage executor
  | "waiting_approval"  // suspended on ADR-309 authenticated web-app approval card
  | "waiting_ci"        // suspended awaiting external CI suite webhook for headSha
  | "paused_andon"      // suspended at ship gate while repoState.mainHealth === "red"
  | "completed"         // terminal: shipped and verified live
  | "escalated"         // terminal: breaker tripped; Knowledge-only diff + action-required
  | "cancelled"         // terminal: explicitly cancelled by Founder or AI CTO
  | "failed";           // terminal: unrecoverable infrastructure/invariant error

type ProjectContextRef = {
  kbSha: string;                  // exact canonical KB commit SHA curated by Persistent AI CTO
  sliceIds: string[];             // stage-scoped arch, history, roadmap, constraints & ops slices
  constraintsDigest: string;      // hash of active ADRs / non-negotiable engineering constraints
};

type WaitState = {
  kind: "approval" | "ci" | "andon_release";
  correlationId: string;          // approvalId, checkSuiteId/headSha, or repoId
  sinceIso: string;
  expiresAtIso: string;           // deterministic wait-timeout deadline
};

type TerminalReason = {
  kind:
    | "completed"
    | "retry_cap"
    | "budget_cap"
    | "ttl_exceeded"
    | "approval_rejected"
    | "infra_error"
    | "user_cancelled"
    | "andon_escalation";
  summary: string;
  knowledgeDiffSha?: string;      // set when escalated with a Knowledge-only diff
};

type WorkflowStageSpec = {
  stage: Stage;
  mode: "ro" | "rw";              // review = "ro" (no shell, no writes, fixed turn/time cap)
  skills: string[];               // modular stages/*.md loaded into unified runner
  contextSlices: string[];        // required canonical KB slices injected from Persistent AI CTO
  modelTier: "fast" | "balanced" | "frontier";
  maxTurns: number;
  maxCents: number;
};

type RunState = {
  runId: string;
  tenantId: string;
  projectId: string;
  repoId: string;
  stateVersion: number;           // monotonic optimistic-concurrency guard against stale replays
  idempotencyKey: string;         // canonical logical key: `${tenantId}:${runId}:${stage}:${attempt}:${operationId}`
  stage: Stage;                   // WHAT the workflow is doing (or where it paused/terminated)
  status: RunStatus;              // EXECUTION STATUS of the durable run
  headSha: string | null;         // current PR branch head SHA (null prior to first push)
  reviewPassedSha: string | null; // must equal headSha before compound/ship; cleared on any new push
  approvals: Partial<Record<ApprovalType, ApprovalRecord>>; // typed approvals enforced by trusted layer (§1.7)
  projectContextRef: ProjectContextRef; // REQUIRED: versioned engineering context preserved across resets
  waitingFor: WaitState | null;   // non-null iff status in waiting_approval | waiting_ci | paused_andon
  terminalReason: TerminalReason | null; // non-null iff status in completed | escalated | cancelled | failed
  counters: { implRetries: number; replanCount: number; ciRetries: number };
  spentCents: number;             // synced to real-time credit/cap ledger
  timestamps: { createdAtIso: string; updatedAtIso: string; deadlineAtIso: string };
  artifactManifest: { planPath?: string; findingsPath?: string; failureClass?: string };
};
```

**Durable state transitions & recovery rules:**

| Current `(stage, status)` | Event / Condition | Next `(stage, status)` | Required Invariant / Side Effect |
|---|---|---|---|
| `(brainstorm, queued)` | Spend cap ok & dispatched | `(brainstorm, running)` | Increment `stateVersion`; inject `projectContextRef` |
| `(plan, running)` | Plan artifact ready; spec approval required | `(plan, waiting_approval)` | Open typed `spec` approval card (`artifactDigest = planDigest`); set `waitingFor(approval)` |
| `(plan, waiting_approval)` | `spec` approved in auth web session | `(implement, running)` | Store `approvals.spec`; clear `waitingFor`; reset execution context |
| `(plan, waiting_approval)` | Rejected, revoked, or wait timeout expired | `(plan, escalated)` or `(plan, cancelled)` | Set `terminalReason(approval_rejected \| ttl_exceeded)`; notify AI CTO |
| `(implement, running)` | Branch pushed (`newHeadSha`) | `(ci_gate, waiting_ci)` | Update `headSha = newHeadSha`; **clear `reviewPassedSha` and SHA-bound `implementation`/`deployment` approvals only (`spec` & `spend_cap` survive — §1.7)**; set `waitingFor(ci)` |
| `(ci_gate, waiting_ci)` | `INFRA_FAIL` (flake / rate limit) | `(ci_gate, waiting_ci)` or `(ci_gate, escalated)` | `$0` LLM deterministic backoff; escalate on `expiresAtIso` timeout |
| `(ci_gate, waiting_ci)` | `CODE_FAIL` (`ciRetries < 2`) | `(implement, running)` | Increment `ciRetries`; attach `failureClass` to `artifactManifest` |
| `(ci_gate, waiting_ci)` | `GREEN` for `headSha` | `(review, running)` | Clear `waitingFor`; dispatch RO Review with `projectContextRef` + `headSha` |
| `(review, running)` | `PASS(headSha)` | `(compound, running)` | Pin `reviewPassedSha = headSha` |
| `(review, running)` | `CODE_FIX` (`implRetries < 2`) | `(implement, running)` | Increment `implRetries`; attach `findingsPath` |
| `(review, running)` | `DESIGN_FLAW` (`replanCount < 1`) | `(plan, running)` | Increment `replanCount`; route to Persistent AI CTO for plan revision |
| `(compound, running)` | KB learnings committed; high-risk release | `(ship, waiting_approval)` | Open typed `deployment` approval card pinned to `headSha` + `releaseManifestDigest`; set `waitingFor(approval)` |
| `(ship, waiting_approval)` | `deployment` approved for `headSha` | `(ship, running)` | Trusted layer verifies valid, unexpired, unrevoked `approvals.deployment` matching `(tenantId, projectId, runId, headSha, artifactDigest, policyVersion)` and `reviewPassedSha === headSha` |
| `(ship, running)` | Any of `repoHealth`, `deployHealth`, or `serviceHealth` unhealthy/stale for `mainSha` | `(ship, paused_andon)` | Set `waitingFor(andon_release)`; suspend normal merges until fresh 3-signal green; route `serviceHealth` failures to incident workflow |
| `(ship, paused_andon)` | Fresh 3-signal green verified for new `mainSha` | `(ci_gate, waiting_ci)` or `(ship, running)` | Rebase/revalidate affected queued PR against new `mainSha`; if `headSha` changes, clear `reviewPassedSha` + SHA-bound `implementation`/`deployment` approvals (`spec`/`spend_cap` survive) and re-enter `ci_gate` |
| `(ship, running)` | Merged (with valid `fencingToken`), Tenant GHA deploy green & service health verified | `(ship, completed)` | Set `terminalReason(completed)`; clear `waitingFor`; notify AI CTO → Founder |
| `(any, active)` | Retry cap, `spentCents >= maxCents`, or `now >= deadlineAtIso` | `(current, escalated)` | Commit Knowledge-only diff (`knowledgeDiffSha`), open `action-required`, notify AI CTO |
| `(any, non-terminal)` | Founder / AI CTO cancel | `(current, cancelled)` | Abort active stage handle; set `terminalReason(user_cancelled)` |
| `(any, non-terminal)` | Unrecoverable runtime/storage fault | `(current, failed)` | Emit Sentry + WORM audit event; set `terminalReason(infra_error)` |

**Core invariants:**

1. **Orthogonal `stage` vs. `status` & monotonic recovery:** Every state transition MUST advance `stateVersion` atomically and verify `waitingFor` / `terminalReason` invariants (`waitingFor !== null` iff `status` is a waiting/paused state; `terminalReason !== null` iff `status` is terminal). Duplicate or out-of-order callbacks carrying a stale `stateVersion` or mismatched `headSha` MUST be ignored idempotently.
2. **Reset execution context, never engineering context:** Fast deterministic checks (`lint`, `typecheck`, `unit-test`, `<=3` tries) execute inside one warm `Implement` session to protect prompt-cache hits. Execution context resets strictly at outer boundaries (`Plan | Implement | Review(RO) | Compound`), while **every** stage receives both a fresh scoped, versioned `projectContextRef` (from the Persistent AI CTO's canonical KB) and the compact task-specific `artifactManifest` (never raw prior transcripts).
3. **One unified RW runner + one stripped-down RO Review harness enforced outside the LLM (§2.1):** Avoid separate per-role agent islands (Uber Slide 4); isolate `review` in `mode: "ro"` with filesystem, credential, network, tool-invocation, and cross-tenant boundaries enforced at the **Trusted Execution Boundary outside the LLM** (`Read/Grep/Diff/LoadSkill/SubmitFindings` only, zero shell/writes, credential-stripped per `ADR-339`, fixed budget, changed-lines severity verdict).
4. **Deterministic CI Gate (`$0` infra filter):** Classify `infra | flake | rate_limit` without waking an LLM; only `compile | test | lint | conflict` routes `ci_gate -> implement` (`ciRetries < 2`).
5. **Bounded backward loops & Knowledge-only escape hatch:** `review` emits `PASS(headSha) -> compound`, `CODE_FIX -> implement` (`implRetries < 2`), or `DESIGN_FLAW -> plan` (`replanCount < 1`). Tripping any retry, budget (`maxCents`), or TTL (`deadlineAtIso`) breaker transitions cleanly to `status: "escalated"`: opens `action-required`, notifies the Persistent AI CTO, and commits a **Knowledge-only diff** (`knowledgeDiffSha`, never broken code).
6. **Typed approval & selective invalidation enforced by the trusted execution layer (§1.7):** Every `Review PASS` pins `reviewPassedSha = headSha` (cleared on any push/rebase). Founder approvals (`ADR-309`, authenticated web session only) are **typed** (`spec`, `implementation`, `deployment`, `spend_cap`) and bound to `(tenantId, projectId, runId, artifactDigest, headSha?, policyVersion, approvedBy, expiresAt, revokedAt)`. The **trusted execution layer** enforces them programmatically — never an agent. Code pushes invalidate SHA-bound `implementation`/`deployment` approvals, **not** unchanged `spec` or `spend_cap` approvals, avoiding approval fatigue for non-technical founders.
7. **Loop 5 — Automated `Main Guard` Andon Cord (hardened per §1.6):** Serialize normal merges behind fresh SHA-bound 3-signal health (`repoHealth`, `deployHealth`, `serviceHealth`), enforce **monotonic fencing tokens** on the trusted merge path, authorize repair on a **separate `repair_lane`** that cannot deadlock behind the normal gate, require **rollback safety classification** before any revert (forbidding auto-revert on DB migrations or irreversible side effects), and **revalidate every queued PR** against the post-repair base before merging.
8. **Zero secrets/PII/code in orchestrator payloads:** Orchestrator event and step state carries tenant/repo IDs, `headSha`, counters, `projectContextRef`, and `artifactManifest` pointers only — never raw secrets, PII, or source code blobs. Persist at most **1 audit/summary row per outer stage transition** off the Postgres hot path (`Ref #5736`).

### 1.5 Idempotency, Crash-Recovery & Effectively-Once Side-Effect Guarantees

Durable orchestration provides **at-least-once** step execution, **not** exactly-once external side effects. Without explicit idempotency and reconciliation, a crash between an external action (e.g., agent pushes a commit, triggers a deploy, deducts credits, or merges a PR) and recording completion in `RunState` causes retries that duplicate commits, double-charge credits, or spam customer notifications.

**Objective:** Achieve **effectively-once business outcomes** over at-least-once infrastructure. **These guarantees MUST hold independently of the chosen `OrchestratorFactory` provider** (Inngest v4, Cloudflare Workflows + Durable Objects, Restate, or Temporal).

**Six mandatory engineering guarantees:**

1. **Stable hierarchical idempotency keys:** Every logical external operation MUST derive a deterministic, stable key:
   - Per-attempt stage/tool operations: `${tenantId}:${runId}:${stage}:${attempt}:${operationId}`
   - Per-SHA / per-run non-repeatable business effects (credit settlement, approval card creation, PR merge, deploy dispatch): `${tenantId}:${runId}:${operationId}:${headSha}` so cross-attempt retries collapse onto the same business key.
2. **Atomic state transitions with Optimistic Concurrency Control (OCC):** Every `RunState` mutation MUST execute as an atomic Compare-And-Swap (`WHERE run_id = $1 AND state_version = $2`, or single-threaded Durable Object / Virtual Object transaction) advancing `stateVersion = stateVersion + 1`. Conflicting concurrent writers MUST fail closed and re-read before acting.
3. **Durable event inbox deduplication:** Every inbound asynchronous callback (GitHub check-suite webhooks, `ADR-309` approval decisions, `main.green` signals, stage-completion callbacks) MUST record `(tenantId, providerEventId | idempotencyKey)` in a durable deduplication inbox before mutating `RunState`; replayed deliveries no-op cleanly.
4. **Transactional outbox (or provider-equivalent atomic step journal):** Outbound notifications, WORM audit records, and downstream side-effect dispatches MUST be persisted atomically with the `RunState` transition (transactional outbox / durable step journal) and relayed idempotently by `idempotencyKey` — never fire-and-forget before state commit.
5. **Reconcile-before-retry against external systems:** Whenever crash/timeout recovery wakes an ambiguous in-flight stage (`status: "running"` or interrupted dispatch), the Orchestrator MUST run a read-only **external reconciliation probe** before re-executing the operation. If the external effect already landed, adopt its result and advance `RunState` rather than re-running.
6. **Explicit compensation for partially completed operations:** Every side-effect class MUST define a bounded rollback, release, or cleanup action for partial failures so crashes never leak compute, hold locked credits, or leave broken commits on a customer branch.

**External side-effect reconciliation & compensation matrix:**

| Side-Effect Class | Idempotency Key Scope | Reconcile-Before-Retry Probe | Compensation Strategy |
|---|---|---|---|
| **Git push & Draft PR (`implement` / `compound`)** | `${tenantId}:${runId}:${stage}:${attempt}:git-push` (embedded as commit trailer `Soleur-Op-Key`) | Inspect remote task branch tip & PR commits for matching `Soleur-Op-Key`. If already pushed, adopt `headSha` and advance directly to `(ci_gate, waiting_ci)` without re-running agent | If crashed attempt left unfinalized/corrupt commits on disposable task branch, reset branch to recorded `baseSha` before retry; on breaker trip commit clean Knowledge-only diff |
| **Credit / spend ledger (`credit_ledger`)** | `${tenantId}:${runId}:${stage}:${attempt}:credit-settle` (`UNIQUE (tenant_id, idempotency_key)`) | Check ledger for existing row; `INSERT ... ON CONFLICT DO NOTHING` returns existing settlement (zero double-deduction) | `reserve -> settle -> release` protocol: reserve `maxCents` pre-dispatch; settle actual `spentCents` & release delta on completion; release unused hold on crash/cancel |
| **GitHub merge / queue (`ship`)** | `${tenantId}:${runId}:merge:${headSha}` + `fencingToken` + GraphQL `expectedHeadOid: headSha` | Query PR merge/queue state & `headSha`; verify `fencingToken === currentFencingToken`; if already merged/queued for `headSha`, advance without re-enqueueing | On post-merge repo/deploy/service degradation, compensate via Loop 5 `Main Guard` (§1.6): rollback-safety-classified safe revert, feature-flag disable, or forward-fix + incident workflow |
| **Tenant GHA deploy (`ADR-030` A)** | `${tenantId}:${runId}:deploy:${headSha}` (passed in `workflow_dispatch` inputs) | Query recent GHA runs on target workflow for matching `headSha` + `runId`; if running/succeeded, attach & await instead of re-dispatching | Feature flags + fix-forward (`ADR-030` A); never double-trigger non-idempotent migrations |
| **Approval cards (`ADR-309`) & customer notifications** | `${tenantId}:${runId}:${stage}:notify:${headSha}` | Lookup existing active card/notification by `idempotencyKey`; reuse existing `approvalId` instead of creating duplicates | Supersede stale cards automatically when `headSha` changes (never leave orphaned approvable cards) |
| **Sandbox compute lease (`RuntimeFactory`)** | `${tenantId}:${runId}:${stage}:${attempt}:lease` | Query active lease by `idempotencyKey` before provisioning new sandbox | Hard lease TTL + background reaper tied to `runId`/`attempt` prevents orphaned paid compute |

### 1.6 Automated Main Guard, Three-Signal Health & Andon Cord

Parallel agent execution makes repository coordination a first-class architectural concern even for a single-founder customer. A bare per-repository lock and a boolean `mainHealth` flag are insufficient; the Main Guard enforces **three independent health conditions** and **five distributed-coordination mitigations**:

```ts
type HealthVerdict = "healthy" | "degraded" | "unhealthy" | "unknown";

type HealthSignal = {
  verdict: HealthVerdict;
  mainSha: string;                // exact main commit SHA this observation applies to
  observedAtIso: string;          // timestamp of probe/webhook
  ttlSeconds: number;             // stale once now > observedAtIso + ttlSeconds (fail closed)
};

type RollbackClass =
  | "safe_auto_revert"            // pure stateless code/config change; verified safe to git revert
  | "feature_flag_disable"        // guarded by runtime flag; mitigate immediately via flag flip
  | "forward_fix_only";           // touches DB migrations, ledger/billing, auth, or irreversible side effects

type RepoGuardState = {
  repoId: string;
  currentMainSha: string;
  currentFencingToken: number;    // strictly monotonic; enforced by trusted merge path
  normalMergesPaused: boolean;
  activeRepairLease: { runId: string; fencingToken: number; expiresAtIso: string } | null;
  repoHealth: HealthSignal;       // 1. Repository health (main CI build, lint, tests, branch invariants)
  deployHealth: HealthSignal;     // 2. Deployment health (Tenant GHA deploy, migrations, canary probe)
  serviceHealth: HealthSignal;    // 3. Customer-facing service health (uptime, Sentry/Better Stack SLOs)
};
```

**Three independent health conditions (green CI ≠ healthy production):**

1. **Repository health (`repoHealth`):** `main` branch CI build, lint, test suites, and repo invariants for `currentMainSha`.
2. **Deployment health (`deployHealth`):** Tenant GitHub Actions deploy pipeline, migration step, and post-deploy health/canary checks for `currentMainSha`.
3. **Customer-facing service health (`serviceHealth`):** Live production uptime, error-rate spikes, and SLO monitors (Better Stack / Sentry). **When a merged change passes `repoHealth` (CI green) and `deployHealth` yet degrades `serviceHealth`, Main Guard pulls the Andon Cord (`normalMergesPaused = true`) AND triggers the production incident workflow (`soleur:incident` classification/PIR, feature-flag kill or rollback-classified mitigation, business-hours human escalation, and Persistent AI CTO plain-English founder notice).**

**Five mandatory Main Guard mitigations:**

| Failure Mode | Mandatory Mitigation |
|---|---|
| **Stale green-main status** | Bind every `HealthSignal` to `{ mainSha, observedAtIso, ttlSeconds }`. Normal merge admission MUST verify `signal.mainSha === currentMainSha` AND `now <= observedAtIso + ttlSeconds` across all three signals — stale or mismatched observations fail closed. |
| **Concurrent workers after lease expiry** | Issue a strictly monotonic **`fencingToken`** on every ship or repair lease. The **trusted merge path** (GitHub App merge/enqueue boundary) MUST reject any call whose `fencingToken < repoGuardState.currentFencingToken`, preventing zombie workers from merging after lease expiry. |
| **Repair workflow blocked by its own guard (deadlock)** | Define a **separately authorized `repair_lane`** (`AuthorizationLane = "normal" \| "repair"`). Normal merges block whenever `normalMergesPaused === true`, whereas the single active `main_repair` run holding `activeRepairLease.fencingToken` is exclusively authorized to submit hotfix/revert PRs (`enqueuePullRequest(jump: true)`) without deadlocking behind the normal gate. |
| **Previously approved PR incompatible after repair** | After repair lands a new `currentMainSha`, every affected queued PR MUST be **rebased and revalidated against the new base**. Because rebasing changes `headSha`, Invariant 6 automatically clears `reviewPassedSha` and SHA-bound `implementation`/`deployment` approvals (while preserving unchanged `spec`/`spend_cap` approvals per §1.7), forcing fresh CI + RO Review (and fresh `deployment` approval only if required by `policyVersion`). |
| **Unsafe automatic revert** | Classify every candidate commit's `RollbackClass` before any automated mitigation. Any commit touching **database schema/data migrations, billing/ledger schemas, auth/session boundaries, or irreversible external side effects** MUST be classified `forward_fix_only` (or `feature_flag_disable` where flagged) — **automatic `git revert` is strictly forbidden** unless `rollbackClass === "safe_auto_revert"`. |

### 1.7 Typed Approval & Deployment Authorization Contract

SHA-pinning alone is necessary but insufficient: approving a feature specification is not equivalent to approving its code diff, production deployment, or a spend-cap increase — and invalidating *every* prior approval on a minor code fix creates approval fatigue that undermines Soleur's value proposition as an autonomous engineering department.

```ts
type ApprovalType = "spec" | "implementation" | "deployment" | "spend_cap";

type ApprovalRecord = {
  approvalId: string;
  tenantId: string;               // prevents cross-tenant authorization replay
  projectId: string;              // scopes authorization to one customer product/repo
  runId: string;                  // associates approval with a specific workflow run
  approvalType: ApprovalType;     // maps 1:1 to the 4 founder approval semantics
  artifactDigest: string;         // SHA-256 digest of exact spec, diff summary, release manifest, or cap delta
  headSha: string | null;         // required for code-bound approvals (implementation, deployment); null for spec/spend_cap
  policyVersion: string;          // version of risk/authorization policy active at decision time
  approvedBy: string;             // authenticated founder user ID (AAL2/MFA web session per ADR-309)
  approvedAtIso: string;
  expiresAtIso: string;           // prevents stale authorization
  revokedAtIso: string | null;    // supports explicit withdrawal before execution
};
```

**Trusted-layer enforcement invariant:** Agents NEVER interpret whether an approval satisfies a gate. Before executing any privileged action (dispatching `implement` on a gated spec, raising a tenant spend cap, merging a protected PR, or dispatching a high-risk Tenant GHA deployment), the **trusted execution layer** (`OrchestratorFactory` gate, GitHub App merge/deploy boundary, and `credit_ledger` service) MUST programmatically verify all of:

1. `record.tenantId === ctx.tenantId && record.projectId === ctx.projectId && record.runId === ctx.runId`
2. `record.approvalType === requiredType`
3. `record.artifactDigest === currentArtifactDigest` (and `record.headSha === currentHeadSha` for code-bound types)
4. `record.policyVersion === activePolicyVersion` (policy tightening fails closed)
5. `record.revokedAtIso === null && now <= record.expiresAtIso`

**Selective invalidation rules (preventing unnecessary founder interruptions):**

| `approvalType` | Bound To | Survives Minor Code Fix / Lint / Rebase? | Invalidated When |
|---|---|---|---|
| **`spec`** | `artifactDigest` (spec/plan hash); `headSha: null` | **Yes** — minor implementation fixes, CI retries, and conflict-free rebases do **not** force re-approving the feature spec | `DESIGN_FLAW` replan changes `planDigest`, scope expands, `policyVersion` tightens, expired, or revoked |
| **`spend_cap`** | `artifactDigest` (cap-delta payload); `headSha: null` | **Yes** — survives all code iterations within the approved budget ceiling | Additional budget increase requested beyond approved cap, expired, or revoked |
| **`implementation`** | `headSha` + `artifactDigest` (PR diff/risk digest) | **No** (unless `policyVersion` explicitly allows non-functional lint/format delta with clean RO Review) | Any substantive push or rebase changing `headSha`, expired, or revoked |
| **`deployment`** | `headSha` + `artifactDigest` (release manifest + migration plan) + `reviewPassedSha === headSha` | **No** — strictly revision-pinned for high-risk releases (low-risk changes auto-ship behind feature flags without prompting) | Any push or post-repair rebase changing `headSha` or release manifest, `policyVersion` change, expired, or revoked |

### 2. Swappable-Provider Factory Principle (`OrchestratorFactory`, `RuntimeFactory`, `AgentHarnessFactory`)

Whenever Soleur depends on an infrastructure or execution concept with swappable providers, isolate it behind a typed Factory interface from Day 1 so swapping backends minimizes customer migration risk and prevents vendor lock-in:

| Factory Interface | Responsibility | Current / Day-1 Backend | Planned / Candidate Backends |
|---|---|---|---|
| **`OrchestratorFactory`** | Outer loop durability, `dispatchStage`, `waitForEvent`, `acquireRepoShipLock`, `setMainHealth`, `recordStageTelemetry` | **Self-hosted Inngest v4** (build thin `OrchestratorFactory` adapter *now* even for Inngest so switching later is low-risk for customers) | **Cloudflare Workflows + Durable Objects (`jurisdiction: "eu"`)** *(primary Post-Pilot candidate)*; **Restate** (3-node Hetzner EU Raft cluster — self-hosted fallback); Temporal |
| **`RuntimeFactory`** | Compute/sandbox lifecycle & scoped workspace mount only (declares verified `RuntimeCapabilities`; **does NOT own Soleur security policy — see §2.1**) | **Host `bwrap` / Task VM** (`ADR-075`, `ADR-325`) | **Kubernetes**, **Cloudflare Sandbox**, Daytona, E2B |
| **`AgentHarnessFactory`** | Coding-agent runtime dispatch & streaming (`agent-engine-adapter-factory.ts` + `agent-engine-contract.ts`) | **Claude Code (`claude-code-v1`)** | Codex, Grok Build, Devin, OpenCode, Antigravity |

**Substrate sequencing under `OrchestratorFactory`:**

- **Partners 1–5 (current → Jan–Feb 2027 funding gate):** Introduce the thin **`OrchestratorFactory`** interface wrapping existing self-hosted **Inngest v4** (minimizing customer migration risk when switching backends later; Mon–Fri CET business-hours SLA). Keep Wave 3's real-time credit/cap ledger recording `workflow_stage` and `retry_reason` per run.
- **Post-Pilot #1–3 Substrate Selection Gate (required before Partner #6+ or 24/7 SLA):** Do **not** build multi-node HA on SSPL-1.0 self-hosted Inngest without first running a 1–2 day `OrchestratorFactory` spike comparing:
  1. **Cloudflare Workflows + Durable Objects (`jurisdiction: "eu"`) — Primary Candidate:** Managed HA/failover (eliminates singleton VM + Redis SPOF), zero new sub-processor (`Cloudflare Inc` is already in `article-30-register.md` under DPF + SCCs + CBPR), zero SSPL copyleft risk, `$0` CPU while waiting on `waitForEvent`, and native single-threaded `MainGuardDO` per-repo ship locks + Andon Cord. Must verify mTLS/Cloudflare Tunnel (`ADR-331`) dispatch to sandbox runtimes, per-step limits, and Art. 30 activity registration + `soleur:gdpr-gate`.
  2. **Restate (`restatedev/restate`, 3-node Hetzner EU Raft cluster) — Self-Hosted Fallback:** Built-in Raft HA in a single Rust binary (no Redis SPOF), Virtual Objects matching `MainGuard`, BSL 1.1 with explicit SaaS/DSL carve-out, zero US-importer transfer if kept strictly on Hetzner EU.

### 2.1 Soleur-Owned Security Policy, Trusted Execution Boundary & Runtime Capability Admission

**Replacing a runtime provider MUST NOT implicitly replace Soleur's security model.** `bwrap` (shared kernel namespace), hardened containers (gVisor/Kata), dedicated Task VMs/microVMs, and managed sandboxes (`Cloudflare Sandbox`, `Daytona`, `E2B`) provide materially different isolation guarantees and **cannot be treated as interchangeable from a security perspective**.

Security enforcement is strictly separated into three layers:

1. **Soleur-Owned Security Policy (immutable across provider swaps):** Owns tenant authorization, credential policy (hop-level egress injection per `ADR-325`, zero customer prod creds inside sandboxes), pre-LLM secret & PII redaction, network egress allowlists, off-hot-path WORM audit logging, and real-time spending limits.
2. **Trusted Execution Boundary (enforces policy independently of both the LLM and the runtime provider):** Sits *outside* every agent session and runtime adapter. Enforces authentication, authorization, redaction, egress proxying, credit-cap checks, and WORM audit capture uniformly regardless of which `RuntimeProvider` executes the workload.
3. **`RuntimeFactory` / `RuntimeProvider` Capability Admission (fail-closed):** Every runtime provider MUST declare a verifiable `RuntimeCapabilities` contract, and Soleur MUST **reject (fail-closed)** any provider that cannot satisfy a project's `ProjectSecurityProfile`:

```ts
type IsolationTier =
  | "namespace_bwrap"             // shared kernel namespace (Partners 1-5 only w/ ADR-075 cross-tenant canary)
  | "hardened_container_gvisor"   // user-space kernel / Kata isolation (required at >=5 concurrent tenants)
  | "microvm_dedicated"           // hardware/hypervisor per-task Task VM isolation
  | "managed_sandbox";            // third-party managed isolate/container (e.g. CF Sandbox, Daytona, E2B)

type RuntimeCapabilities = {
  providerId: string;
  isolationTier: IsolationTier;
  egressProxyEnforceable: boolean;      // all outbound traffic forced through Soleur egress/redaction hop
  zeroHostCredentialMount: boolean;     // no host/prod/other-tenant creds mounted in runtime env
  ephemeralPerTask: boolean;            // fresh disposable filesystem destroyed on task exit
  readOnlyMountSupported: boolean;      // OS/RPC-level read-only enforcement for RO Review harness
  crossTenantCanaryVerified: boolean;   // verified against ADR-075 cross-tenant read canary
  dataResidencyRegion: "eu" | "us" | "global";
  dpaApprovedSubprocessor: boolean;     // true only when Art. 30 / DPA / ZDR posture is cleared
};
```

**Minimum security contract (all runtime providers):** Every admitted provider MUST satisfy `egressProxyEnforceable === true`, `zeroHostCredentialMount === true`, `crossTenantCanaryVerified === true`, and `dpaApprovedSubprocessor === true`, PLUS `isolationTier >= project.requiredIsolationTier` and `dataResidencyRegion` compliance. Any mismatch rejects the provider at dispatch time before a sandbox is leased.

**Read-Only Review Harness — Enforced Outside the LLM:** The `mode: "ro"` Review harness MUST enforce all five restrictions at the **Trusted Execution Boundary** (OS/RPC/network layer), never relying on prompt compliance:

| Control Plane Surface | Non-LLM Enforcement Requirement |
|---|---|
| **Filesystem access** | Read-only filesystem mount or read-only code-read RPC (write syscalls and file-mutation endpoints absent) |
| **Credentials** | Credential-stripped execution environment (`ADR-339`) — zero Git push tokens, zero deploy/cloud/DB keys |
| **Network access** | Deny-all egress except the trusted code-read endpoint and Soleur's redacted LLM gateway |
| **Tool invocation** | Hard runtime tool allowlist (`Read`, `Grep`, `Diff`, `LoadSkill`, `SubmitFindings` only — shell/exec/write tools unregistered) |
| **Cross-tenant artifact isolation** | Hard scoping to `(tenantId, projectId, runId, headSha)` at the boundary; other tenants' repos, KBs, artifacts, and secrets are structurally unreachable |

### 3. Explicit Day-1 Non-Goals & Unlock Triggers

- **Explicitly skipped:** Custom `uber/submitqueue`, peak traffic-shaping, Devpod fleets, Emulator Grids, Context Graphs, Mastra, Temporal (pre-Series A), and building an open-source Warp OFS runtime.
- **Hard-parked to Phase 2+ (`Post-MVP / Later`):** Customizable per-department workflows and community workflow marketplace (unlocks only after `>=10` retained Segment B partners, `>60%` gross margin, and validated 2nd-department pull).
- **Unlock triggers for implementing `(a)+(b-i)+(c)` post-Pilot #1–3:**
  - *Orchestrator + Internal Workflows:* Active-month COGS `>=40%` after 30 pilot days, compaction/retry loops `>=15%` of run spend, or one stage driving `>=30%` of burn / founder rescues.
  - *Stage Evals (SHA-pinned replay benchmarks + gate-first LLM judge scorers in `eval-harness/`):* Unattended engineering pass-rate `<80%` on repeated tasks or `>=2` silent workflow/hook regressions per partner-month.

## Consequences

### Positive

- Eliminates ~60% of orchestration-policing hook/prose drag once implemented while keeping non-negotiable containment hooks (`git-commit-secret-scan.sh`, `guardrails.sh`, `bare-root-cwd-guard.sh`, `cla-signed-author-gate.sh`, `cron-bash-allowlist-hook.mjs`).
- Avoids locking Soleur's core multi-tenant customer orchestrator into a singleton Redis SPOF or SSPL 1.0 server license.
- Protects `#13980`'s soft freeze and Jan–Feb 2027 funding timeline by gating build effort on real Pilot #1–3 stage-spend telemetry.

### Negative / Risks

- Maintaining the `OrchestratorFactory` and `RuntimeFactory` abstractions adds a small upfront interface layer before implementation begins.
- Moving to Cloudflare Workflows + Durable Objects introduces managed-platform vendor dependency (mitigated by `OrchestratorFactory` + Restate self-hosted fallback) and requires updating `article-30-register.md` and running `soleur:gdpr-gate` prior to production cutover.

## Alternatives Considered

| Alternative | Why Rejected / Deferred |
|---|---|
| **Build OSS Warp OFS `v0.1` runtime** | Targets 10+ engineer platform teams (opposite ICP), violates `#13980` soft freeze, kingmakes a competitor's `v0.1` MIT spec (no patent grant), collides with BSL 1.1 / CLA boundaries. |
| **Scale self-hosted OSS Inngest v4 to HA** | No native OSS cluster consensus (requires external HA Redis Sentinel/Cluster + HA Postgres + LB), zero self-hosted SLA, and **SSPL 1.0** license ambiguity for customer-facing workflow SaaS. |
| **Adopt Mastra Workflows** | Not installed; duplicates durable orchestration; fast-churn framework lock-in. |
| **Adopt Temporal (Self-Hosted or Cloud)** | Heavy multi-service self-hosted ops footprint for a 4-person team; strict replay-determinism + `Continue-As-New` boilerplate; Temporal Cloud adds a net-new US sub-processor and action-metered cost. |
| **Adopt DBOS on primary Supabase Postgres** | Directly risks `Ref #5736` Postgres WAL saturation unless isolated onto a separate dedicated HA Postgres instance; weaker virtual-object lock ergonomics than Cloudflare DO / Restate. |
