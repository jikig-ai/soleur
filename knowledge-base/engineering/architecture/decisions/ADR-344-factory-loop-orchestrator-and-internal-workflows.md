---
title: Factory Loop Orchestrator, Internal Workflows, and Swappable Provider Factories (OrchestratorFactory & RuntimeFactory)
status: proposed
date: 2026-12-11
issue: 13980
related: [13980, 11556, 11681, 8611, 5736]
amends: []
supersedes: none
related_adrs: [ADR-030-inngest-as-durable-trigger-layer, ADR-030-multi-tenant-deploy-substrate, ADR-075-agent-sandbox-tenant-read-isolation, ADR-100-inngest-dedicated-single-host-singleton-control-plane, ADR-309-durable-action-bound-approval-requests, ADR-325-egress-credential-injection-is-a-property-of-the-hop, ADR-331-tunnel-and-access-gate-live-in-the-zone-owning-account, ADR-337-adopt-local-hybrid-kb-semantic-retrieval, ADR-339-report-only-review-seats-run-under-a-required-credential-strip-prefix]
brand_survival_threshold: single-user incident
---

# ADR-344: Factory Loop Orchestrator, Internal Workflows, and Swappable Provider Factories (`OrchestratorFactory` & `RuntimeFactory`)

Brainstorm: `knowledge-base/project/brainstorms/2026-12-11-factory-loop-orchestrator-and-workflows-brainstorm.md` (`Ref #13980`).
Excalidraw Architecture & Sequence Diagrams:

- Logical Architecture Stack (5-Layer Authority Model): <https://app.excalidraw.com/s/GsZKtODg2s/7wc0J72drpj>
- Feature / Bug Fix Full Loop: <https://app.excalidraw.com/s/GsZKtODg2s/9d5K4eRgUbh>
- Parallel Agents & Red-Main Andon Cord: <https://app.excalidraw.com/s/GsZKtODg2s/1qryOP1EPiJ>

> **Status: `proposed` (ADR-seed).** Parked behind Epic `#13980`'s off-ICP soft freeze for full build-out until triggered by **Safety**, **Reliability**, or **Economics** thresholds (§3), while customer-critical safety prerequisites apply immediately regardless of architecture.

## Context

Soleur's current autonomous engineering lifecycle self-orchestrates multi-phase workflows (`go` -> `brainstorm` -> `plan` -> `work` -> `review` -> `compound` -> `ship`) inside long-lived LLM sessions governed by large prose skills (`commands/go.md` ~101 KB, `skills/brainstorm/SKILL.md` ~144 KB, `AGENTS.rules.md` ~42 KB) and **49 non-test hook scripts** in `.claude/hooks/`. This creates four structural limitations:

1. **Context compaction amnesia & prose-policing overhead:** Long multi-phase sessions forget earlier workflow steps after compaction, forcing incremental hook additions to enforce phase ordering.
2. **Token & retry cost drag:** Finance flagged Segment B active-month cost-to-serve at `44.9–46.4%` (above the `<40%` target) before retry waste (`51%` duplicate cron spend measured prior to `#8611`) or founder-escalation time.
3. **Missing outer backward-loop & Andon-cord automation:** `DECLARED_TRANSITIONS` (`plugins/soleur/lib/workflow-fidelity.ts`) models forward handoffs but lacks deterministic `ci_gate -> Implement`, `Review -> Implement`, `Review -> Plan`, and automated `main`-broken pause/repair loops — even though parallel agent sessions on `jikig-ai/soleur` already trigger red-main collisions (`#5951`, `#12610`, `#12733`) and merge-queue stalls (`#14008`, `#13994`, `#13988`, `#13963`).
4. **Orchestrator SPOF & licensing nuance:** Soleur's current self-hosted Inngest server (`apps/web-platform/infra/cloud-init-inngest.yml`, pinned to `inngest v1.53.0` per `inngest-cli.provenance.md`, SDK `inngest@^4.26.0`) runs as a **singleton host** (`ADR-100`) with host-local Redis AOF (`/mnt/data`). Its server license is **SSPL 1.0 with an irrevocable 3-year Grant of Future License to Apache-2.0** (`inngest/inngest` LICENSE) — current releases (`<3` years old) still warrant CLO / IP counsel review for SaaS exposure, and even Partner #1 requires verified backup, restoration, and state-reconciliation procedures.

External benchmarks reviewed on 2026-12-11:

- **Warp Open Factory Spec (`v0.1`, MIT):** Moderate overlap at the declarative authoring layer; the specification omits runtime isolation, redaction, spend caps, WORM audit, and tenant deploys (though Warp's commercial Enterprise platform advertises several of those controls). Parked (Option A) and logged in `knowledge-base/product/competitive-intelligence/tier-3-warp-factories.md`.
- **Uber PortCon Factory Deck (Nov 2026):** Validated *"Think in loops, not phases"*, single unified agent + skills (avoiding separate agent islands), warm inner loops for prompt-cache reuse (`-50%` session cost), deterministic CI failure classification before waking agents, dedicated read-only Review harness, SHA-pinned approvals, reusable main-repair loop, and *gate-first, then grade* benchmarks.

## Decision

### 0. Logical Architecture Layers & Persistent AI CTO Invariants

Soleur's foundational product principle is a **Persistent AI CTO** that accompanies the customer's product throughout its lifetime, independently of individual sessions, models, orchestrator backends, and agent harnesses. **Resetting execution context between stages is desirable. Resetting engineering context is not.**

The logical architecture is explicitly separated into **five distinct layers** — provider factories are **abstraction boundaries, not independent sources of engineering authority**:

| Layer | Component | Responsibility |
|---|---|---|
| **1. Founder** | Founder (`app.soleur.ai`) | Business objectives · requirements · approvals (4 authenticated SHA-pinned cards) |
| **2. Persistent AI CTO** *(Phase 2+: Dept Leaders)* | **Persistent AI CTO** owning **Canonical project knowledge & memory** | Engineering strategy · prioritization · technical decisions · customer relationship. Holds and curates **Canonical project knowledge & memory** (*Architecture · history · roadmap · constraints · operational knowledge* via Soleur KB + `ADR-337`). |
| **3. Factory Loop Orchestrator** | **Factory Loop Orchestrator** backed by **`OrchestratorFactory`** | Deterministic state machine · transitions · scheduling · recovery · budgets · approvals (`Inngest \| CF Workflows \| Restate`). Holds zero engineering authority, zero customer relationship, and zero domain memory. |
| **4. Workflows & Stage Execution** | **Workflow definitions** (`Stages, policies and transitions`) + **Stage executor** (`Bounded execution and verification`) | Declarative internal stage graphs (**Sync delivery:** `Brainstorm \| Plan \| Implement \| CI Gate \| Review(RO) \| Ship`; **Async offline:** `Compound & Forensics`) and bounded stage execution/verification (`ci_gate`, `Main Guard` Andon Cord). |
| **5. Provider Factories** | **`AgentHarnessFactory`** + **`RuntimeFactory`** | Swappable agent harnesses (`Claude Code \| Codex \| Grok \| Devin \| OpenCode`) and isolated compute runtimes (`Task VM \| bwrap \| Kubernetes \| managed sandboxes / CF Sandbox`). |

**Explicit Architectural Invariants (load-bearing):**

1. **Orchestrator replaceability without identity/memory loss:** The Factory Loop Orchestrator (`OrchestratorFactory`) MUST be replaceable (e.g., Inngest → Cloudflare Workflows + Durable Objects or Restate) without changing the identity, canonical knowledge, or engineering objectives of the Persistent AI CTO.
2. **Scoped, versioned project context on every stage dispatch:** Every short-lived stage execution MUST receive a **scoped, versioned project context projection (`projectContextRef`)** derived from the Persistent AI CTO's canonical project knowledge & memory **in addition to** the task-specific `artifactManifest`. Fresh execution sessions clear conversational noise while preserving engineering continuity — preventing short-lived sessions from reintroducing the exact context loss the Persistent AI CTO exists to eliminate.
3. **Provider factories hold zero engineering authority:** `OrchestratorFactory`, `AgentHarnessFactory`, and `RuntimeFactory` are pure swap/isolation seams; all engineering strategy, architectural constraints, and prioritization originate solely from the Persistent AI CTO (bounded by Founder approvals).

### 1. Durable Execution State Machine & Internal Workflows Contract

Extract deterministic workflow routing out of LLM prose into the **Factory Loop Orchestrator** executing **internal-only** declarative **Workflow definitions** (`plugins/soleur/workflows/*.yaml` referencing modular `stages/*.md` shared with CLI `SKILL.md` wrappers) via the **Stage executor**.

**Separation of stage vs. lifecycle status:** `RunState` explicitly separates **what** the workflow is doing (`stage: Stage`) from its **recoverable execution lifecycle status** (`status: RunStatus`), so asynchronous waits, crash recovery, retries, cancellations, and escalations are modeled as first-class durable states:

```ts
type DeliveryStage = "brainstorm" | "plan" | "implement" | "ci_gate" | "review" | "ship";
type BackgroundWorkflow = "compound_event" | "forensics_batch"; // runs async off ArtifactStore (§1.8)
type Stage = DeliveryStage;

type RunStatus =
  | "created"           // persisted in RunStateRepository; not yet admitted to a queue
  | "queued"            // admitted; waiting for initial dispatch or concurrency slot
  | "running"           // stage actively executing inside Stage executor
  | "waiting_approval"  // suspended on ADR-309 authenticated web-app approval card
  | "waiting_ci"        // suspended awaiting external CI suite webhook for headSha
  | "retry_scheduled"   // deterministic backoff timer armed before next stageAttempt
  | "paused_andon"      // suspended at ship gate while any 3-signal Main Guard health check is non-green
  | "completed"         // terminal: shipped and verified live
  | "escalated"         // terminal: breaker tripped; execution evidence persisted + action-required
  | "cancelled"         // terminal: explicitly cancelled by Founder or AI CTO
  | "timed_out"         // terminal: wall-clock deadlineAtIso or wait expiresAtIso exceeded
  | "failed";           // terminal: unrecoverable infrastructure/invariant error

type ProjectContextRef = {
  kbSha: string;                  // exact canonical KB commit SHA curated by Persistent AI CTO
  sliceIds: string[];             // stage-scoped arch, history, roadmap, constraints & ops slices
  constraintsDigest: string;      // hash of active ADRs / non-negotiable engineering constraints
};

type WaitState = {
  kind: "approval" | "ci" | "andon_release";
  approvalType?: ApprovalType;    // REQUIRED iff kind === "approval" (disambiguates spec/implementation/deployment vs spend_cap)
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
  evidenceRef?: string;           // tenant-scoped ArtifactStore ref for execution evidence (§1.8)
  proposedLearningPr?: string;    // optional quarantined draft PR for validated KB promotion (§1.8)
};

type ActiveStatus = "created" | "queued" | "running" | "retry_scheduled";
type WaitingStatus = "waiting_approval" | "waiting_ci" | "paused_andon";
type NonTerminalStatus = ActiveStatus | WaitingStatus;
type TerminalStatus = "completed" | "escalated" | "cancelled" | "timed_out" | "failed";

type WorkflowStateRef = {
  stage: Stage;
  status: RunStatus;
};

type WorkflowFromMatcher =
  | WorkflowStateRef
  | { stage: Stage | "any"; status: NonTerminalStatus | "active" | "waiting" | "non_terminal" };

type WorkflowTransitionRule = {
  ruleId: string;
  from: WorkflowFromMatcher;      // terminal statuses are forbidden in `from` (enforced at load time)
  to: WorkflowStateRef | { stage: "current"; status: RunStatus };
  event: string;                  // explicit trigger event / callback name
  predicate: string;              // deterministic code predicate validating structured stage evidence
  requiresApproval?: ApprovalType;
};

type WorkflowStageSpec = {
  stage: Stage;
  mode: "ro" | "rw";              // review = "ro" (enforced outside LLM — §2.1)
  requiresEphemeralRuntime: boolean; // true for all agent stages; admitted at Trusted Boundary (§2.1)
  skills: string[];               // modular stages/*.md loaded into unified runner
  contextSlices: string[];        // required canonical KB slices injected from Persistent AI CTO
  requiredPermissions: string[];  // explicit capability/scope list validated at Trusted Boundary
  artifactContracts: { inputSchema: string; outputSchema: string };
  modelTier: "fast" | "balanced" | "frontier";
  maxTurns: number;
  maxCents: number;
  timeoutSeconds: number;
};

type WorkflowDefinition = {
  workflowId: string;
  workflowVersion: string;        // IMMUTABLE: in-flight runs stay pinned to their starting version
  entryConditions: string[];      // e.g. approved spec, valid projectContextRef, spend cap ok
  stages: Record<Stage, WorkflowStageSpec>;
  allowedTransitions: WorkflowTransitionRule[];
  completionCriteria: string[];   // deterministic checks required before status: "completed"
  retryPolicy: { maxImplRetries: number; maxReplanCount: number; maxCiRetries: number };
  failurePolicy: "escalate_with_evidence" | "compensate_and_fail";
};

type RunState = {
  runId: string;
  tenantId: string;
  projectId: string;
  repoId: string;
  providerId: string;             // pins run to its originating OrchestratorProvider (§2.2)
  workflowId: string;
  workflowVersion: string;        // immutable workflow version pinned at run creation
  stateVersion: number;           // monotonic optimistic-concurrency guard against stale replays
  idempotencyKey: string;         // canonical logical key: `${tenantId}:${runId}:${stage}:${attempt}:${operationId}`
  stage: Stage;                   // WHAT the workflow is doing (or where it paused/terminated)
  status: RunStatus;              // EXECUTION STATUS of the durable run
  stageAttempt: number;           // monotonic attempt counter for current stage
  baseSha: string;                // base commit SHA on target branch (used for safe retry reset)
  headSha: string | null;         // current PR branch head SHA (null prior to first push)
  reviewPassedSha: string | null; // must equal headSha before ship; cleared on any new push (never mutated by async compounding)
  approvals: Partial<Record<ApprovalType, ApprovalRecord>>; // typed approvals enforced by trusted layer (§1.7)
  projectContextRef: ProjectContextRef; // REQUIRED: versioned engineering context preserved across resets
  budgetRef: string;              // correlation ID in BudgetLedger
  waitingFor: WaitState | null;   // non-null iff status in waiting_approval | waiting_ci | paused_andon
  terminalReason: TerminalReason | null; // non-null iff status in completed | escalated | cancelled | timed_out | failed
  counters: { implRetries: number; replanCount: number; ciRetries: number };
  spentCents: number;             // synced to real-time credit/cap ledger
  timestamps: { createdAtIso: string; updatedAtIso: string; deadlineAtIso: string };
  artifactManifest: { planPath?: string; findingsPath?: string; failureClass?: string };
};
```

**Declarative workflow determinism & immutable versioning:**

- **LLMs propose; deterministic code authorizes:** Agents produce structured evidence and proposed verdicts (`PASS`, `CODE_FIX`, `DESIGN_FLAW`), while deterministic transition predicates in `WorkflowDefinition` validate that evidence (CI check status, schema validity, `headSha` match, approval verification) before authorizing any stage transition or merge. An LLM returning `PASS` is never by itself sufficient authorization to merge a change.
- **Concrete `(stage, status)` transition compilation, typed approval events & terminal closure:** At workflow-load time, any wildcard `WorkflowFromMatcher` (`active`, `waiting`, `non_terminal`) compiles into concrete `(stage, status) -> (stage, status)` edges keyed by `event`. Every normative transition row MUST map to a unique edge, terminal statuses (`completed`, `escalated`, `cancelled`, `timed_out`, `failed`) MUST have zero outgoing edges, and callbacks targeting a valid `stage` with a mismatched `RunStatus` MUST be rejected idempotently. Approval callbacks MUST use typed event names (`approval.<approvalType>.approved` / `approval.<approvalType>.rejected`) AND match `waitingFor.approvalType`, ensuring a `spend_cap` approval can never satisfy a `spec`, `implementation`, or `deployment` gate in the same `(stage, waiting_approval)` state.
- **Immutable workflow versions:** Every run pins `(workflowId, workflowVersion)` at creation. Editing a workflow definition creates a new version for future runs and MUST never silently alter the semantics of an in-flight run.

**Durable state transitions & recovery rules:**

| Current `(stage, status)` | Event / Condition | Next `(stage, status)` | Required Invariant / Side Effect |
|---|---|---|---|
| `(entryStage, created)` *(where `entryStage` is `brainstorm` for features, or `plan` \| `implement` for scoped bug fixes)* | `run.admitted` (entry conditions & `BudgetLedger` reserve ok) | `(entryStage, queued)` | Persist `RunState` with pinned `(workflowId, workflowVersion, providerId)`; advance `stateVersion` |
| `(entryStage, queued)` | `stage.dispatched` (concurrency slot acquired) | `(entryStage, running)` | Increment `stateVersion`; inject `projectContextRef`; set `stageAttempt = 1` |
| `(brainstorm, running)` | `brainstorm.completed` (brainstorm artifact validated) | `(plan, running)` | Persist brainstorm path to `artifactManifest`; reset execution context; re-inject `projectContextRef` |
| `(plan, running)` | `plan.ready` (spec approval required by `policyVersion`) | `(plan, waiting_approval)` | Open typed `spec` approval card (`artifactDigest = planDigest`); set `waitingFor(approval, approvalType: "spec")` |
| `(plan, waiting_approval)` | `approval.spec.approved` (verified in auth web session) | `(implement, running)` | Verify `waitingFor.approvalType === "spec"`; store `approvals.spec`; clear `waitingFor`; reset execution context |
| `(plan, waiting_approval)` | `approval.spec.rejected`, revoked, or wait timeout expired | `(plan, escalated)` or `(plan, cancelled)` | Set `terminalReason(approval_rejected \| ttl_exceeded)`; notify AI CTO |
| `(implement, running)` | `git.branch_pushed` (`newHeadSha`) | `(ci_gate, waiting_ci)` | Update `headSha = newHeadSha`; **clear `reviewPassedSha` and SHA-bound `implementation`/`deployment` approvals only (`spec` & `spend_cap` survive — §1.7)**; set `waitingFor(ci)` |
| `(ci_gate, waiting_ci)` | `ci.infra_fail` (flake / rate limit, before `expiresAtIso`) | `(ci_gate, retry_scheduled)` | `$0` LLM deterministic backoff timer armed; increment `stageAttempt`; clear `waitingFor` |
| `(ci_gate, retry_scheduled)` | `retry.timer_fired` | `(ci_gate, waiting_ci)` | Re-poll / re-trigger CI suite for `headSha`; set `waitingFor(ci)` |
| `(ci_gate, waiting_ci)` | `ci.code_fail` (`ciRetries < 2`) | `(implement, running)` | Increment `ciRetries`; attach `failureClass` to `artifactManifest` |
| `(ci_gate, waiting_ci)` | `ci.green` for `headSha` | `(review, running)` | Clear `waitingFor`; dispatch RO Review with `projectContextRef` + `headSha` |
| `(review, running)` | `review.passed` (`headSha`); `policyVersion` requires neither `implementation` nor `deployment` approval (low-risk auto-ship) | `(ship, running)` | Pin `reviewPassedSha = headSha`; enter Main Guard directly (no `headSha`-mutating sync step) |
| `(review, running)` | `review.passed` (`headSha`); `policyVersion` skips `implementation` approval, requires `deployment` approval (high-risk release) | `(ship, waiting_approval)` | Pin `reviewPassedSha = headSha`; open typed `deployment` approval card pinned to `headSha` + `releaseManifestDigest`; set `waitingFor(approval, approvalType: "deployment")` |
| `(review, running)` | `review.passed` (`headSha`); `policyVersion` requires `implementation` approval (e.g. sensitive diff or founder code-review policy) | `(review, waiting_approval)` | Pin `reviewPassedSha = headSha`; open typed `implementation` approval card pinned to `headSha` + `diffRiskDigest`; set `waitingFor(approval, approvalType: "implementation")` |
| `(review, waiting_approval)` | `approval.implementation.approved` for `headSha` + `diffRiskDigest`; low-risk release | `(ship, running)` | Verify `waitingFor.approvalType === "implementation"`, valid/unexpired/unrevoked `approvals.implementation` matching `(tenantId, projectId, runId, headSha, artifactDigest, policyVersion)`, and `reviewPassedSha === headSha`; clear `waitingFor` |
| `(review, waiting_approval)` | `approval.implementation.approved` for `headSha` + `diffRiskDigest`; high-risk release (`deployment` approval required) | `(ship, waiting_approval)` | Verify `waitingFor.approvalType === "implementation"`, `approvals.implementation`, and `reviewPassedSha === headSha`; open typed `deployment` approval card pinned to `headSha` + `releaseManifestDigest`; set `waitingFor(approval, approvalType: "deployment")` |
| `(review, waiting_approval)` | `approval.implementation.rejected`, revoked, or superseded by `git.branch_pushed` (`newHeadSha`) | `(review, escalated)` or `(ci_gate, waiting_ci)` | On reject/revoke set `terminalReason(approval_rejected)` & notify AI CTO; on new push clear `reviewPassedSha` + `approvals.implementation` and re-enter `(ci_gate, waiting_ci)` |
| `(review, running)` | `review.code_fix` (`implRetries < 2`) | `(implement, running)` | Increment `implRetries`; attach `findingsPath` |
| `(review, running)` | `review.design_flaw` (`replanCount < 1`) | `(plan, running)` | Increment `replanCount`; route to Persistent AI CTO for plan revision |
| `(ship, waiting_approval)` | `approval.deployment.approved` for `headSha` | `(ship, running)` | Verify `waitingFor.approvalType === "deployment"`, valid/unexpired/unrevoked `approvals.deployment` matching `(tenantId, projectId, runId, headSha, artifactDigest, policyVersion)`, and `reviewPassedSha === headSha` |
| `(ship, running)` | Any of `repoHealth`, `deployHealth`, or `serviceHealth` unhealthy/stale for `mainSha` | `(ship, paused_andon)` | Set `waitingFor(andon_release)`; suspend normal merges until fresh 3-signal green; route `serviceHealth` failures to incident workflow |
| `(ship, paused_andon)` | Fresh 3-signal green verified for new `mainSha` | `(ci_gate, waiting_ci)` or `(ship, running)` | Rebase/revalidate affected queued PR against new `mainSha`; if `headSha` changes, clear `reviewPassedSha` + SHA-bound `implementation`/`deployment` approvals (`spec`/`spend_cap` survive) and re-enter `ci_gate` |
| `(ship, running)` | Enqueued/merged via trusted merge service (`reviewPassedSha === headSha` verified at enqueue + `merge_group` CI green on synthetic commit + valid `fencingToken`), Tenant GHA deploy green & service health verified | `(ship, completed)` | Set `terminalReason(completed)`; clear `waitingFor`; stream pre-redacted execution evidence to `ArtifactStore` (`$0` LLM) & emit `run.completed` for async `Compound & Forensics` (§1.8); notify AI CTO → Founder |
| `(any, running)` | `budget.threshold_reached` (`spentCents >= maxCents` and policy permits founder top-up) | `(current, waiting_approval)` | Open typed `spend_cap` approval card (`artifactDigest = capDeltaDigest`, `headSha: null`); set `waitingFor(approval, approvalType: "spend_cap")` |
| `(current, waiting_approval)` | `approval.spend_cap.approved` in auth web session | `(current, running)` | Verify `waitingFor.approvalType === "spend_cap"`; trusted `BudgetLedger` verifies `approvals.spend_cap`, raises run ceiling, preserves prior approvals, clears `waitingFor` |
| `(any, active)` | Retry cap tripped, hard budget ceiling hit, or `approval.spend_cap.rejected` | `(current, escalated)` | Persist pre-redacted execution evidence to `ArtifactStore` (`evidenceRef`), emit `run.terminated` for async `Compound & Forensics`, open `action-required`, notify AI CTO; never auto-promote unvalidated learnings into canonical KB (§1.8) |
| `(any, active \| waiting)` | `now >= deadlineAtIso` or wait `expiresAtIso` exceeded | `(current, timed_out)` | Abort active handle; persist `evidenceRef` & emit `run.terminated`; notify AI CTO |
| `(any, non_terminal)` | Founder / AI CTO cancel | `(current, cancelled)` | Abort active stage handle; set `terminalReason(user_cancelled)` |
| `(any, non_terminal)` | Unrecoverable runtime/storage fault | `(current, failed)` | Emit Sentry + WORM audit event; set `terminalReason(infra_error)` |

**Core invariants:**

1. **Orthogonal `stage` vs. `status` & monotonic recovery:** Every state transition MUST advance `stateVersion` atomically and verify `waitingFor` / `terminalReason` invariants (`waitingFor !== null` iff `status` is a waiting/paused state; `terminalReason !== null` iff `status` is terminal). Duplicate or out-of-order callbacks carrying a stale `stateVersion` or mismatched `headSha` MUST be ignored idempotently.
2. **Reset execution context, never engineering context:** Fast deterministic checks (`lint`, `typecheck`, `unit-test`, `<=3` tries) execute inside one warm `Implement` session to protect prompt-cache hits. Execution context resets strictly at outer delivery boundaries (`Plan | Implement | Review(RO)`), while **every** stage receives both a fresh scoped, versioned `projectContextRef` (from the Persistent AI CTO's canonical KB) and the compact task-specific `artifactManifest` (never raw prior transcripts). Knowledge compounding runs asynchronously offline off `ArtifactStore` (§1.8), keeping `Ship` fast and preventing `headSha` mutation after review.
3. **One unified RW runner + one stripped-down RO Review harness enforced outside the LLM (§2.1):** Avoid separate per-role agent islands (Uber Slide 4); isolate `review` in `mode: "ro"` with filesystem, credential, network, tool-invocation, and cross-tenant boundaries enforced at the **Trusted Execution Boundary outside the LLM** (`Read/Grep/Diff/LoadSkill/SubmitFindings` only, zero shell/writes, credential-stripped per `ADR-339`, fixed budget, changed-lines severity verdict).
4. **Deterministic CI Gate (`$0` infra filter):** Classify `infra | flake | rate_limit` without waking an LLM; only `compile | test | lint | conflict` routes `ci_gate -> implement` (`ciRetries < 2`).
5. **Bounded backward loops & async two-tier knowledge escape hatch (§1.8):** `review` emits structured evidence for deterministic routing (`PASS(headSha) -> ship` directly or via policy-required `implementation`/`deployment` approval, `CODE_FIX -> implement` with `implRetries < 2`, or `DESIGN_FLAW -> plan` with `replanCount < 1`). Tripping a retry or budget (`maxCents`) breaker transitions cleanly to `status: "escalated"` (or `timed_out` on `deadlineAtIso`): automatically persists **pre-redacted execution evidence** to the tenant-scoped internal `ArtifactStore`, emits `run.terminated` for async forensics, opens `action-required`, notifies the Persistent AI CTO, and NEVER auto-merges unvalidated findings into canonical project memory.
6. **Typed approval & selective invalidation enforced by the trusted execution layer (§1.7):** Every `Review PASS` pins `reviewPassedSha = headSha` (cleared on any push/rebase). Founder approvals (`ADR-309`, authenticated web session only) are **typed** (`spec`, `implementation`, `deployment`, `spend_cap`) and bound to `(tenantId, projectId, runId, artifactDigest, headSha?, policyVersion, approvedBy, expiresAt, revokedAt)`. The **trusted execution layer** enforces them programmatically — never an agent. Code pushes invalidate SHA-bound `implementation`/`deployment` approvals, **not** unchanged `spec` or `spend_cap` approvals, avoiding approval fatigue for non-technical founders.
7. **Loop 5 — Automated `Main Guard` Andon Cord (hardened per §1.6):** Serialize normal merges behind fresh SHA-bound 3-signal health (`repoHealth`, `deployHealth`, `serviceHealth`), enforce **monotonic fencing tokens** on the trusted merge path, authorize repair on a **separate `repair_lane`** that cannot deadlock behind the normal gate, require **rollback safety classification** before any revert (forbidding auto-revert on DB migrations or irreversible side effects), and **revalidate every queued PR** against the post-repair base before merging.
8. **Zero secrets/PII/code in orchestrator payloads:** Orchestrator event and step state carries tenant/repo IDs, `headSha`, counters, `projectContextRef`, and `artifactManifest` pointers only — never raw secrets, PII, or source code blobs. Persist at most **1 audit/summary row per outer stage transition** off the Postgres hot path (`Ref #5736`).

### 1.5 Idempotency, Crash-Recovery & Effectively-Once Side-Effect Guarantees

Durable orchestration provides **at-least-once** step execution, **not** exactly-once external side effects. Without explicit idempotency and reconciliation, a crash between an external action (e.g., agent pushes a commit, triggers a deploy, deducts credits, or merges a PR) and recording completion in `RunState` causes retries that duplicate commits, double-charge credits, or spam customer notifications.

**Objective:** Achieve **effectively-once business outcomes** over at-least-once infrastructure. **These guarantees MUST hold independently of the chosen `OrchestratorProvider`** (Inngest, Cloudflare Workflows + Durable Objects, Restate, or Temporal).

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
| **Git push & Draft PR (`implement` / async `compound_event`)** | `${tenantId}:${runId}:${stage}:${attempt}:git-push` (embedded as commit trailer `Soleur-Op-Key`) | Inspect remote task branch tip & PR commits for matching `Soleur-Op-Key`. If already pushed, adopt `headSha` and advance directly to `(ci_gate, waiting_ci)` without re-running agent | If crashed attempt left unfinalized/corrupt commits on disposable task branch, reset branch to recorded `baseSha` before retry; on breaker trip persist redacted execution evidence to `ArtifactStore` (`$0` LLM) for async forensics (never push unvalidated KB diffs to the feature branch) |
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
  revisionSha: string;            // exact commit SHA this observation applies to (currentMainSha for repoHealth; deployedSha for deployHealth/serviceHealth)
  observedAtIso: string;          // timestamp of probe/webhook
  ttlSeconds: number;             // stale once now > observedAtIso + ttlSeconds (fail closed)
};

type RollbackClass =
  | "safe_auto_revert"            // pure stateless code/config change; verified safe to git revert
  | "feature_flag_disable"        // guarded by runtime flag; mitigate immediately via flag flip
  | "forward_fix_only";           // touches DB migrations, ledger/billing, auth, or irreversible side effects

type RepoGuardState = {
  repoId: string;
  currentMainSha: string;         // latest commit on main branch
  deployedSha: string | null;     // commit currently serving live production (may lag currentMainSha during active rollouts/canaries)
  currentFencingToken: number;    // strictly monotonic; enforced by trusted merge path
  normalMergesPaused: boolean;
  activeRepairLease: { runId: string; fencingToken: number; expiresAtIso: string } | null;
  repoHealth: HealthSignal;       // 1. Repository health for currentMainSha (main CI build, lint, tests, branch invariants)
  deployHealth: HealthSignal;     // 2. Deployment health for deployedSha (Tenant GHA deploy, migrations, canary probe)
  serviceHealth: HealthSignal;    // 3. Customer-facing service health for deployedSha (uptime, Sentry/Better Stack SLOs)
};
```

**Three independent health conditions (green CI ≠ healthy production):**

1. **Repository health (`repoHealth`):** `main` branch CI build, lint, test suites, and repo invariants for `currentMainSha`.
2. **Deployment health (`deployHealth`):** Tenant GitHub Actions deploy pipeline, migration step, and post-deploy health/canary checks for `deployedSha` (a `ship` run only transitions to `completed` once `deployedSha === currentMainSha` and `deployHealth` is healthy).
3. **Customer-facing service health (`serviceHealth`):** Live production uptime, error-rate spikes, and SLO monitors (Better Stack / Sentry) attributed explicitly to `deployedSha` (so when `main` advances ahead of an in-flight or canaried rollout, alerts on the prior production release are never misattributed to the newly merged commit). **When a merged change passes `repoHealth` (CI green) and `deployHealth` yet degrades `serviceHealth`, Main Guard pulls the Andon Cord (`normalMergesPaused = true`) AND triggers the production incident workflow (`soleur:incident` classification/PIR, feature-flag kill or rollback-classified mitigation, business-hours human escalation, and Persistent AI CTO plain-English founder notice).**

**Five mandatory Main Guard mitigations:**

| Failure Mode | Mandatory Mitigation |
|---|---|
| **Stale green-main or misattributed release health** | Bind every `HealthSignal` to `{ revisionSha, observedAtIso, ttlSeconds }`. Normal merge admission MUST verify fresh `repoHealth.revisionSha === currentMainSha` AND fresh healthy `deployHealth`/`serviceHealth` for `deployedSha` (plus `deployedSha === currentMainSha` unless the repo policy explicitly allows pipelined deploys) — stale or mismatched observations fail closed. |
| **Concurrent workers after lease expiry** | Issue a strictly monotonic **`fencingToken`** on every ship or repair lease. Because GitHub's GraphQL `enqueuePullRequest` / merge API does not natively validate Soleur's `fencingToken`, the **trusted merge path** MUST be a **single Soleur-controlled merge service** (exclusively holding the least-privilege GitHub App merge credential — **no agent or sandbox worker ever holds direct GitHub merge credentials**) that atomically verifies `fencingToken === repoGuardState.currentFencingToken` against `RepositoryCoordinator` (`MainGuardDO` / Restate Virtual Object) immediately before invoking GitHub with `expectedHeadOid: headSha`, rejecting any stale/zombie caller. |
| **Repair workflow blocked by its own guard (deadlock)** | Define a **separately authorized `repair_lane`** (`AuthorizationLane = "normal" \| "repair"`). Normal merges block whenever `normalMergesPaused === true`, whereas the single active `main_repair` run holding `activeRepairLease.fencingToken` is exclusively authorized to submit hotfix/revert PRs (`enqueuePullRequest(jump: true)`) without deadlocking behind the normal gate. |
| **Previously approved PR incompatible after repair** | After repair lands a new `currentMainSha`, every affected queued PR MUST be **rebased and revalidated against the new base**. Because rebasing changes `headSha`, Invariant 6 automatically clears `reviewPassedSha` and SHA-bound `implementation`/`deployment` approvals (while preserving unchanged `spec`/`spend_cap` approvals per §1.7), forcing fresh CI + RO Review (and fresh `deployment` approval only if required by `policyVersion`). |
| **Unsafe automatic revert** | Classify every candidate commit's `RollbackClass` before any automated mitigation. Any commit touching **database schema/data migrations, billing/ledger schemas, auth/session boundaries, or irreversible external side effects** MUST be classified `forward_fix_only` (or `feature_flag_disable` where flagged) — **automatic `git revert` is strictly forbidden** unless `rollbackClass === "safe_auto_revert"`. |

### 1.7 Typed Approval & Deployment Authorization Contract (Backed by `ADR-309`)

SHA-pinning alone is necessary but insufficient: approving a feature specification is not equivalent to approving its code diff, production deployment, or a spend-cap increase — and invalidating *every* prior approval on a minor code fix creates approval fatigue that undermines Soleur's value proposition as an autonomous engineering department.

**Explicit relationship to `ADR-309`:** Factory approvals are **backed by `ADR-309`'s durable `approval_request` mechanism** (extending the schema with `approvalType`, `runId`, `headSha`, `policyVersion`, and `artifactDigest`) and **inherit all `ADR-309` security invariants**: keyed action-bound hashing (`HMAC-SHA256`), Owner-only `decide_approval` using `auth.uid()` + `is_workspace_owner` *(note: `ADR-309` authorizes authenticated workspace Owners and does **not** mandate AAL2/MFA; optional AAL2/MFA step-up for high-risk `deployment`/`spend_cap` cards is a future policy hardening option, not an existing `ADR-309` guarantee)*, atomic single-use `consume_approval` with **live Owner & requester principal re-checks inside the same conditional `UPDATE`**, and write-once audit columns.

```ts
type ApprovalType = "spec" | "implementation" | "deployment" | "spend_cap";
type ApprovalStatus = "pending" | "approved" | "consumed" | "rejected" | "expired";

type ApprovalRecord = {
  approvalId: string;
  tenantId: string;               // prevents cross-tenant authorization replay
  projectId: string;              // scopes authorization to one customer product/repo
  runId: string;                  // associates approval with a specific workflow run
  approvalType: ApprovalType;     // maps 1:1 to the 4 founder approval semantics
  status: ApprovalStatus;         // follows ADR-309 constrained transition matrix
  artifactDigest: string;         // keyed HMAC-SHA256 / SHA-256 digest of exact spec, diff summary, release manifest, or cap delta
  headSha: string | null;         // required for code-bound approvals (implementation, deployment); null for spec/spend_cap
  policyVersion: string;          // version of risk/authorization policy active at decision time
  requestedBy: string;            // requesting workspace member ID (re-checked at consume time per ADR-309)
  approvedBy: string | null;      // authenticated workspace Owner user ID (auth.uid() + is_workspace_owner per ADR-309)
  approvedAtIso: string | null;
  consumedAtIso: string | null;   // write-once timestamp set atomically on single-use consume
  expiresAtIso: string;           // prevents stale authorization
  revokedAtIso: string | null;    // supports explicit Owner withdrawal before consume (approved -> rejected)
};
```

**Trusted-layer enforcement, single-use consumption & live principal re-check invariant:** Agents NEVER interpret whether an approval satisfies a gate. Before executing any privileged action (dispatching `implement` on a gated spec, raising a tenant spend cap, merging a protected PR, or dispatching a high-risk Tenant GHA deployment), the **trusted execution layer** (`OrchestratorProvider` gate, trusted merge service, and `BudgetLedger` service) MUST programmatically enforce all of:

1. `record.tenantId === ctx.tenantId && record.projectId === ctx.projectId && record.runId === ctx.runId`
2. `record.approvalType === requiredType`
3. `record.artifactDigest === currentArtifactDigest` (and `record.headSha === currentHeadSha` for code-bound types)
4. `record.policyVersion === activePolicyVersion` (policy tightening fails closed)
5. `record.status === "approved" && record.revokedAtIso === null && now <= record.expiresAtIso`
6. **Live principal re-check (`ADR-309` Invariant 2):** `is_workspace_owner(workspace_id, record.approvedBy)` AND `is_workspace_member(workspace_id, record.requestedBy)` MUST hold at execution time — a demoted Owner or removed/erased member fails closed (`decider_not_owner` / `requester_not_member`).
7. **Atomic single-use consumption for privileged actions (`deployment`, `spend_cap`, `implementation`):** Execute as one atomic conditional `UPDATE ... SET status = 'consumed', consumed_at = now() WHERE status = 'approved' AND ...` (`consume_approval` per `ADR-309`), preventing replay even across concurrent retries. *(For durable phase grant `spec`, the row remains `approved` across minor implementation retries within the same `(runId, planDigest)` per selective invalidation below, while still re-verifying checks 1–6 on every stage dispatch.)*

**Selective invalidation rules (preventing unnecessary founder interruptions):**

| `approvalType` | Bound To | Survives Minor Code Fix / Lint / Rebase? | Invalidated When |
|---|---|---|---|
| **`spec`** | `artifactDigest` (spec/plan hash); `headSha: null` | **Yes** — minor implementation fixes, CI retries, and conflict-free rebases do **not** force re-approving the feature spec | `DESIGN_FLAW` replan changes `planDigest`, scope expands, `policyVersion` tightens, expired, or revoked |
| **`spend_cap`** | `artifactDigest` (cap-delta payload); `headSha: null` | **Yes** — survives all code iterations within the approved budget ceiling | Additional budget increase requested beyond approved cap, expired, or revoked |
| **`implementation`** | `headSha` + `artifactDigest` (PR diff/risk digest) | **No** (unless `policyVersion` explicitly allows non-functional lint/format delta with clean RO Review) | Any substantive push or rebase changing `headSha`, expired, or revoked |
| **`deployment`** | `headSha` (PR branch head SHA) + `artifactDigest` (release manifest + migration plan) + `reviewPassedSha === headSha` verified at **merge-queue enqueue time** *(while GitHub `merge_group` CI verifies the synthetic combined queue commit)* | **No** — strictly revision-pinned for high-risk releases (low-risk changes auto-ship behind feature flags without prompting) | Any push or post-repair rebase changing `headSha` or release manifest, `policyVersion` change, expired, or revoked |

### 1.8 Async Compound & Forensics Workflow + Two-Tier Knowledge Promotion

**`Compound` is deliberately decoupled from the synchronous `Review -> Ship` delivery path.** Running `Compound` synchronously before `Ship` creates three defects: (1) committing KB updates onto the feature branch mutates `headSha`, invalidating `reviewPassedSha` and SHA-bound approvals; (2) LLM note-taking latency or rate limits delay or block shipping a CI-green, reviewed fix; and (3) per-PR synchronous compounding is blind to cross-run operational patterns (recurring CI flakes, repeated review findings, hotspot modules, cost-per-task drift).

Instead, Soleur runs **Two-Speed Async `Compound & Forensics`** fed by tenant-scoped **`ArtifactStore`**, while enforcing strict two-tier knowledge separation:

1. **Immediate Stage/Run Evidence Capture (`$0` LLM, end of every stage/run):** The Trusted Execution Boundary routes session traces through the **pre-LLM redaction hop** first, persists **compact structured execution evidence** (plan/diff summary, CI failure classes, RO review findings, touched files, retry/cost telemetry, incident outcomes) into tenant-scoped `ArtifactStore`, and stores redacted full transcripts strictly under a **tenant-scoped TTL** (for escalations, incidents, and forensic drill-down only — enforcing GDPR Art. 5 data minimization and Art. 17 right-to-erasure). Unredacted raw session blobs MUST NEVER be persisted.
2. **Path A — Event-Driven Async `Compound` (`compound_event`, minutes post-ship / post-escalation):** Triggered asynchronously by `run.completed` or `run.terminated` without blocking `Ship`. First runs a **deterministic `$0` novelty gate**: routine low-risk runs with zero CI/review retries and no ADR, schema, or boundary changes skip LLM compounding completely (`$0`). Only when novelty triggers (architectural/schema change, new pattern, `DESIGN_FLAW`, escalation, or production incident) does an async background workflow synthesize learnings on fast/balanced or batch-tier models and propose a quarantined Tier 2 update — closing the freshness gap for back-to-back tasks within minutes.
3. **Path B — Scheduled Batch `Forensics & KB Consolidation` (`forensics_batch`, nightly/weekly):** Offline cross-run analysis across accumulated `ArtifactStore` records using batch/low-priority model pricing to surface recurring CI flakes, repeated review comments, hotspot files, cost-per-task regressions, and KB staleness/deduplication — feeding both Persistent AI CTO memory (via Tier 2 promotion) and internal evaluation suites.

**Two-tier knowledge separation (hardening against KB poisoning):**

| Tier | Destination & Scope | Governance, Privacy & Main Guard |
|---|---|---|
| **1. Execution evidence** (pre-redacted structured stage summaries, CI/review verdicts, failure traces, TTL-bounded forensic transcripts) | Tenant-scoped internal **`ArtifactStore`** (Soleur control plane, encrypted & isolated by `(tenantId, projectId)`) | **Automatically persisted (`$0` LLM)** on every completed, escalated, timed-out, or failed run. Strictly pre-redacted, TTL-bounded, and tenant-deletable (GDPR erasure). Read-only forensic input; never injected directly as authoritative engineering truth. |
| **2. Canonical engineering knowledge** (architecture docs, ADRs, constraints, operational learnings) | Customer Git repository KB (`knowledge-base/`) curated by the **Persistent AI CTO** | **Never auto-merged by a delivery or failed run.** Proposed asynchronously by `compound_event` or `forensics_batch` as a quarantined draft PR / learning proposal that passes pre-LLM redaction, RO Review validation, Persistent AI CTO sign-off, and **Main Guard** before promoting into canonical memory. |

**Economics & base-subscription pricing discipline:**

- **Founder UX:** Async `Compound & Forensics` is **included in the base subscription** (no separate per-note credit charge to the founder — reinforcing the Persistent AI CTO value proposition without nickel-and-diming).
- **Internal COGS guardrail:** Every async compounding and forensics call is metered inside `BudgetLedger` under `cost_category = "platform_compounding"` and included in fully-loaded Segment B COGS (`<40%` target). Margin is protected by (a) the `$0` deterministic novelty gate, (b) structured stage summaries instead of raw 200k-token transcripts, (c) batch/fast model tiering, and (d) an internal per-tenant monthly compounding ceiling that degrades gracefully to weekly batch consolidation rather than silently eroding gross margin or blocking feature delivery.

### 2. Swappable Provider Architecture: Factories, Adapters, Contracts & Migration

A Factory pattern alone does not provide vendor independence — portability requires three distinct mechanisms: **Factory** (provider selection), **Adapter** (normalizing provider APIs), and **Contract + Conformance Tests** (preserving durable execution semantics).

To avoid overloading `OrchestratorFactory` with unrelated concerns, Soleur separates eight **logical interfaces** (implemented as in-process modules in the MVP — **not** eight microservices):

```ts
interface OrchestratorProvider {
  startRun(request: StartRunRequest): Promise<RunHandle>;
  dispatchStage(request: StageDispatchRequest): Promise<StageHandle>;
  signalRun(runId: string, event: RunEvent): Promise<void>;
  cancelRun(runId: string): Promise<void>;
  getRunStatus(runId: string): Promise<RunStatus>;
  getCapabilities(): OrchestratorCapabilities;
}

interface OrchestratorFactory {
  create(config: OrchestratorConfig): OrchestratorProvider;
}
```

| Logical Interface | Cohesive Responsibility | Current / Candidate Implementations |
|---|---|---|
| **`OrchestratorFactory` / `OrchestratorProvider`** | Durable workflow execution, timers & event delivery | Legacy internal crons (`~74` functions): Self-hosted Inngest (`v1.53.0` / SDK `^4.26.0`); **New customer Factory (Strangler target pending 1–2 day spike + DPA gate):** **Cloudflare Workflows + Durable Objects (`jurisdiction: "eu"`) + Cloudflare Queues** *(drop-in fallback: **Restate** 3-node Hetzner EU Raft)* |
| **`RunStateRepository`** | Soleur-owned canonical business-level `RunState` & OCC transitions | Supabase Postgres (1 coarse row per outer stage transition, off hot-path WAL) |
| **`RepositoryCoordinator`** | Main Guard 3-signal health, monotonic fencing tokens, normal vs. `repair_lane` merge authorization | Durable Object (`MainGuardDO`) / Restate Virtual Object / Postgres advisory-fenced lock |
| **`RuntimeFactory` / `RuntimeProvider`** | Isolated compute lifecycle & workspace mount only (declares `RuntimeCapabilities`; policy enforced above — §2.1) | Host `bwrap` / Task VM (`ADR-075`, `ADR-325`); Candidates: Kubernetes, Cloudflare Sandbox, Daytona, E2B |
| **`AgentHarnessFactory` / `AgentHarnessProvider`** | Agent execution & tool interaction (`agent-engine-adapter-factory.ts`) | Claude Code (`claude-code-v1`); Candidates: Codex, Grok Build, Devin, OpenCode |
| **`BudgetLedger`** | Real-time financial authorization (`reserve -> settle -> release`), hard kill switch, and internal `platform_compounding` COGS ceilings | Wave 3 internal credit/cap ledger synced to Stripe |
| **`ArtifactStore`** | Versioned, tenant-scoped, pre-redacted execution evidence, stage manifests & TTL-bounded forensic transcripts (GDPR erasure compliant) feeding async `Compound & Forensics` | Encrypted R2 / object storage scoped by `(tenantId, projectId, runId)` |
| **`TelemetrySink`** | Operational & financial observability (cost per successful task, friction events, WORM audit) | Better Stack / Sentry / off-hot-path WORM sink |

#### 2.2 Provider Migration Strategy (Pin-Route-Drain-Reconcile)

Do **not** attempt transparent live migration of provider-native workflow state in the MVP. When switching `OrchestratorProvider` (e.g., Inngest → Cloudflare Workflows or Restate):

1. **Pin** every active run to its originating `providerId` in `RunState`.
2. **Route** all newly created runs to the replacement `OrchestratorProvider`.
3. **Drain** existing in-flight runs to completion on the originating provider.
4. **Reconcile or explicitly recover** any long-waiting run that cannot drain before cutoff from Soleur-owned `RunStateRepository` at a known outer stage boundary (preserving `projectContextRef`, `approvals`, and `artifactManifest`).

#### 2.3 Substrate Evaluation, Strangler Split & Pre-Partner Spike Gate

Audit of `apps/web-platform/` confirms **105 operational/hardening files** (`apps/web-platform/infra/*inngest*`) already spent keeping the singleton Inngest + LUKS Redis AOF host safe, alongside **87 Inngest function files** split asymmetrically into **~74 internal Soleur crons/oneshots** and only **~5–6 customer-facing event paths**.

To eliminate customer SPOF, Redis/LUKS ops overhead, and SSPL 1.0 exposure from **Partner #1** *without* burning 3–4 weeks on a risky big-bang migration of internal crons, Soleur adopts a **Strangler Split**:

- **Legacy internal crons (`~74` functions) — Do NOT migrate now:** Remain untouched on existing self-hosted Inngest (`v1.53.0` / SDK `^4.26.0`) until naturally retired. Any customer-facing fallback paths still on Inngest while the spike runs retain a **documented, tested `/mnt/data` + Postgres backup/restore/reconciliation runbook** and CLO verification of the **SSPL 1.0 + 3-year Apache-2.0 future license** boundary.
- **New customer-facing Factory Loop, `MainGuardDO`, and Async `Compound & Forensics` — Strangler target (`Cloudflare Workflows + Durable Objects (jurisdiction: "eu") + Cloudflare Queues + R2 (EU)`):** Build new customer-critical Factory orchestration directly on Cloudflare's managed durable stack behind `OrchestratorProvider` **subject to passing a mandatory 1–2 day pre-partner technical & DPA spike**:
  1. **Async Tunnel dispatch (`ADR-331`) & Cloudflare Workflows event contract:** Verify Worker → Hetzner (`bwrap` + `keyward`) dispatch over mTLS/Cloudflare Tunnel releases the HTTP request immediately and suspends via the API-valid shape `step.waitForEvent("wait-stage-completion", { type: "stage-completed", timeout })`, resumed by `instance.sendEvent({ type: "stage-completed", payload })` (`$0` CPU during long coding runs or multi-day founder approvals). Because Cloudflare Workflows enforces `^[a-zA-Z0-9_][a-zA-Z0-9-_]*$` (no dots `.` in event `type`), the Cloudflare `OrchestratorProvider` adapter MUST normalize dotted domain event names (e.g., `approval.spec.approved` -> `approval-spec-approved`). The spike MUST also verify catching `waitForEvent` timeout exceptions cleanly to transition the run to `status: "timed_out"`.
  2. **`MainGuardDO` fencing + `Queues` batching:** Verify 1 EU-pinned Durable Object per `repoId` enforces monotonic fencing tokens on the trusted merge path, and Cloudflare Queues cleanly drives `compound_event` + `forensics_batch` into Cloudflare R2 (EU).
  3. **Metered cost check:** Model total metered cost (Workflows steps + DO requests + Queues ops + R2 storage) under worst-case retry loops against the `<40%` Segment B COGS target.
  4. **CLO / GDPR & DPA gate (`soleur:gdpr-gate`):** Confirm contractual DPA scope covers **Workflows, Durable Objects, Queues, and R2**, record the Article 30 processing activity, and explicitly accept/document Cloudflare's EU-jurisdiction caveat (execution/state pinned to EU; management/settings metadata remains global; Cloudflare Inc remains a US corporate importer under DPF + SCCs).
- **Drop-in EU-sovereign fallback — Restate (`restatedev/restate`, 3-node Hetzner EU Raft):** If Cloudflare fails the 1–2 day technical, cost, or DPA spike gate, drop **Restate** directly into `OrchestratorProvider` with zero workflow redesign (built-in Raft HA in a single Rust binary, Virtual Objects for `MainGuard` + per-run state, full EU hosting on Hetzner, and **BSL 1.1 with an explicit SaaS + GUI/DSL Additional Use Grant**, subject to legal confirmation).
- **Temporal & DBOS:** Deferred based on technical and economic fit (ops overhead / replay-determinism boilerplate for Temporal; dedicated HA Postgres isolation to avoid `Ref #5736` WAL saturation for DBOS), not funding milestones.

#### 2.4 Technology Stack & Managed-Provider Boundaries (Keep vs. Adopt on Cloudflare)

To maximize time-to-market and minimize 4-person ops overhead without introducing a 3rd production language or multi-month platform rewrites ahead of `#13980`, Soleur fixes two explicit stack boundaries:

1. **Two-language production boundary (`TypeScript` + `Go` — no Rust application rewrite):**
   - **Strict TypeScript (`tsc --strict`, Zod, Biome):** Web platform, Persistent AI CTO, `OrchestratorProvider`, `WorkflowDefinition` engine, deterministic CI classifier, `AgentHarnessFactory`, `BudgetLedger`, and async `Compound & Forensics`. Shares exact contract types across UI, approvals, and orchestration with zero cross-language schema drift; orchestrator CPU is `<1%` of COGS while LLM inference (`~75–85%`) dominates spend.
   - **Go (extending existing `apps/keyward`):** Privileged host-side egress/redaction/credential proxy (`ADR-325`, `harden_linux.go`) and sandbox supervisor — already static, memory-safe, zero-`node_modules`, and integrated into CI/CodeQL.
   - **Rust (consume as infrastructure engines, do not author a 3rd app language):** Reap Rust's performance and safety where it matters by *operating* compiled Rust engines (**Firecracker** microVMs, **Restate** if selected) rather than incurring 3-language schema duplication and slower async-Rust AI compile-fix loops.
2. **Managed-provider boundary (Targeted Cloudflare Adoption + Glue; Keep Supabase, Doppler, Sentry & Better Stack):**

| Surface | Decision | Rationale & Guardrail |
|---|---|---|
| **Workflows + Durable Objects (EU) + Queues + R2 (EU)** | **Adopt on Cloudflare** *(Strangler target pending 1–2d spike + DPA gate)* | Eliminates singleton Inngest VM, LUKS Redis AOF ops, and object-storage management for customer runs |
| **Tunnel + Access + Hyperdrive + AI Gateway + OTLP Drains** | **Use as Cloudflare Glue** | Zero-public-IP Hetzner links (`ADR-331`), connection pooling from Workers into Supabase EU Postgres (`Hyperdrive`), multi-LLM fallback/metrics (`AI Gateway` with raw prompt/response body logging **disabled** for ZDR/GDPR), and platform-level Worker log/trace export into Sentry & Better Stack |
| **Supabase (EU Postgres + Auth + RLS)** | **Keep** *(reject Cloudflare D1)* | D1 is SQLite (no Postgres RLS, no built-in Auth/MFA, no `pg_cron`/`pgvector`); preserves 144+ migrations, tenant RLS policies, `ADR-309` Owner-checked RPCs, and GDPR Art. 17 cascade erasure. Use DO SQLite strictly for ephemeral coordination (`MainGuardDO`) |
| **Doppler** | **Keep** *(reject replacing with CF Secrets Store)* | CF Secrets Store only serves Cloudflare Workers/Pages; Doppler remains the single multi-cloud SecretsOps source across Hetzner `cloud-init`, Go `keyward`, GitHub Actions, Terraform, and synced Cloudflare Workers |
| **Sentry + Better Stack** | **Keep** *(reject replacing with CF Observability)* | CF Observability only sees Workers edge telemetry and lacks full-stack source-mapped APM, Hetzner/browser visibility, status pages, and independent external uptime paging (never place sole `serviceHealth` monitoring inside the same cloud being monitored) |

3. **Existing-stack simplification & opportunistic pruning guardrails (for `#13980` Waves 1–3 — no standalone pre-partner rewrite):**
   - **Keep core SaaS backbone untouched:** Next.js 16 + React 19 + Tailwind 4 + Zod, Supabase EU, Stripe, Resend, GitHub App (`@octokit/app`), Doppler, Sentry, Better Stack, Terraform, Eleventy on Cloudflare Pages, and Go `apps/keyward`.
   - **Stop expanding heavy self-hosted / enterprise tooling:** Do **not** add new VM-managed Hetzner services, custom bastion/jump infrastructure, or complex multi-segment Flagsmith setups for Partners 1–5; default all net-new infrastructure to managed Cloudflare primitives + Cloudflare Tunnel (`ADR-331`).
   - **Opportunistic pruning when `#13980` touches those surfaces:**

| Surface in `apps/web-platform` | Direction When Touched | Rationale |
|---|---|---|
| **`@huggingface/transformers` + `onnxruntime-node`** in Next.js server | Move out of the web server (to an embedding API or async worker) when touching `ADR-337` KB search | Removes heavy native ML runtime from the web container (image size, RAM spikes, future serverless/edge portability) |
| **Dual UI frameworks (`@mantine/core` + `tailwindcss` v4)** | Author all new `#13980` UI in **Tailwind only**; delete `@mantine/core` once legacy screens are retired | Eliminates double CSS/component bundle and AI styling drift |
| **Pre-pivot developer-IDE / architect widgets** (`codemirror`, `@uiw/react-codemirror`, `@likec4/diagram`, `c4-render-sandbox`, `react-resizable-panels`, `react-pdf`) | Audit and prune as `#13980` Wave 1 ships the 6-destination non-technical founder UI | Removes unused IDE bundle weight and eliminates unnecessary `c4-render-sandbox` attack surface |
| **Mixed JS tooling (`Node 24` + `Bun` + `tsx` + `esbuild`)** | Keep working as-is; do not introduce additional runtimes | Avoids unproductive tooling churn ahead of Partners 1–5 |

### 2.1 Soleur-Owned Security Policy, Trusted Execution Boundary & Runtime Capability Admission

**Replacing a runtime provider MUST NOT implicitly replace Soleur's security model.** `bwrap` (shared kernel namespace), hardened containers (gVisor/Kata), dedicated Task VMs/microVMs, and managed sandboxes (`Cloudflare Sandbox`, `Daytona`, `E2B`) provide materially different isolation guarantees and **cannot be treated as interchangeable from a security perspective**.

Security enforcement is strictly separated into three layers:

1. **Soleur-Owned Security Policy (immutable across provider swaps):** Owns tenant authorization, credential policy (hop-level egress injection per `ADR-325`, zero customer prod creds inside sandboxes), pre-LLM secret & PII redaction, network egress allowlists, off-hot-path WORM audit logging, and real-time spending limits.
2. **Trusted Execution Boundary (enforces policy independently of both the LLM and the runtime provider):** Sits *outside* every agent session and runtime adapter. Enforces authentication, authorization, redaction, egress proxying, credit-cap checks, and WORM audit capture uniformly regardless of which `RuntimeProvider` executes the workload.
3. **`RuntimeFactory` / `RuntimeProvider` Capability Admission (fail-closed):** Every runtime provider MUST declare a verifiable `RuntimeCapabilities` contract, and Soleur MUST **reject (fail-closed)** any provider that cannot satisfy a project's `ProjectSecurityProfile`:

```ts
type IsolationCapabilities = {
  sharedHostKernel: boolean;            // true for namespace_bwrap; false for gVisor/Kata/microVM
  dedicatedTaskBoundary: boolean;       // single-task isolated environment (no cross-task workspace reuse)
  hypervisorBoundary: boolean;          // hardware/VM hypervisor boundary (microVM / Task VM)
  providerManaged: boolean;             // true for third-party managed sandboxes (CF Sandbox, Daytona, E2B)
};

type ProjectSecurityProfile = {
  allowSharedHostKernel: boolean;       // true only for Partners 1-5 w/ ADR-075 canary; false at >=5 concurrent tenants
  requireDedicatedTaskBoundary: boolean;
  requireHypervisorBoundary: boolean;
  allowProviderManaged: boolean;
  allowedResidencyRegions: Array<"eu" | "us" | "global">;
};

type RuntimeCapabilities = {
  providerId: string;
  isolation: IsolationCapabilities;     // property-based attestation; NEVER compared via string ordering
  egressProxyEnforceable: boolean;      // all outbound traffic forced through Soleur egress/redaction hop
  zeroHostCredentialMount: boolean;     // no host/prod/other-tenant creds mounted in runtime env
  ephemeralPerTask: boolean;            // fresh disposable filesystem destroyed on task exit
  readOnlyMountSupported: boolean;      // OS-level read-only filesystem mount for RO Review harness
  readOnlyCodeRpcEnforced: boolean;     // alternative code-read RPC surface with zero write endpoints
  crossTenantCanaryVerified: boolean;   // verified against ADR-075 cross-tenant read canary
  dataResidencyRegion: "eu" | "us" | "global";
  dpaApprovedSubprocessor: boolean;     // true only when Art. 30 / DPA / ZDR posture is cleared
};

function admitsRuntime(
  caps: RuntimeCapabilities,
  security: ProjectSecurityProfile,
  stage: WorkflowStageSpec,
): boolean {
  // 1. Non-negotiable baseline controls across every runtime provider
  if (
    !caps.egressProxyEnforceable ||
    !caps.zeroHostCredentialMount ||
    !caps.crossTenantCanaryVerified ||
    !caps.dpaApprovedSubprocessor
  ) {
    return false;
  }
  // 2. Property-based isolation checks (managed providers MUST attest underlying isolation)
  if (caps.isolation.sharedHostKernel && !security.allowSharedHostKernel) return false;
  if (security.requireDedicatedTaskBoundary && !caps.isolation.dedicatedTaskBoundary) return false;
  if (security.requireHypervisorBoundary && !caps.isolation.hypervisorBoundary) return false;
  if (caps.isolation.providerManaged && !security.allowProviderManaged) return false;
  // 3. Stage-specific execution guarantees
  if (stage.requiresEphemeralRuntime && !caps.ephemeralPerTask) return false;
  if (stage.mode === "ro" && !caps.readOnlyMountSupported && !caps.readOnlyCodeRpcEnforced) {
    return false;
  }
  // 4. Data residency compliance
  return security.allowedResidencyRegions.includes(caps.dataResidencyRegion);
}
```

**Minimum security contract (all runtime providers):** Admission MUST be evaluated via `admitsRuntime(caps, project.securityProfile, stageSpec)` at dispatch time before a sandbox is leased — **never** via string or enum natural ordering (`>=`), and **never** treating `providerManaged` as an isolation rank. Any failed check fails closed before execution begins.

**Read-Only Review Harness — Enforced Outside the LLM:** The `mode: "ro"` Review harness MUST enforce all five restrictions at the **Trusted Execution Boundary** (OS/RPC/network layer), never relying on prompt compliance:

| Control Plane Surface | Non-LLM Enforcement Requirement |
|---|---|
| **Filesystem access** | Read-only filesystem mount or read-only code-read RPC (write syscalls and file-mutation endpoints absent) |
| **Credentials** | Credential-stripped execution environment (`ADR-339`) — zero Git push tokens, zero deploy/cloud/DB keys |
| **Network access** | Deny-all egress except the trusted code-read endpoint and Soleur's redacted LLM gateway |
| **Tool invocation** | Hard runtime tool allowlist (`Read`, `Grep`, `Diff`, `LoadSkill`, `SubmitFindings` only — shell/exec/write tools unregistered) |
| **Cross-tenant artifact isolation** | Hard scoping to `(tenantId, projectId, runId, headSha)` at the boundary; other tenants' repos, KBs, artifacts, and secrets are structurally unreachable |

### 3. Scope Discipline, Override Triggers, Metrics & Baseline Evaluation

#### 3.1 Clear Scope Split (Strangler Split: New Customer Factory vs. Legacy Internal Crons)

Accept the Factory/Provider architecture principle now **without** performing a big-bang rewrite of the `~74` legacy internal Inngest crons during Epic `#13980`'s soft freeze:

| Scope | Timing | Rationale |
|---|---|---|
| Architecture & provider contracts (`ADR-344`), Wave 3 stage-level cost/retry telemetry, Cloudflare R2 (EU) `ArtifactStore`, **1–2 day pre-partner Cloudflare Workflows + DO (EU) + Queues technical & DPA spike** *(with Restate fallback)*, existing Wave 3 safety/trust gates, **baseline workflow evaluation** | **Now (Wave 1–3 / Pre-Partner)** | Eliminates customer SPOF & Redis/LUKS ops before onboarding partners without touching the 74 legacy internal crons; never blocks closing Partner #1 if they sign before spike completion |
| Thin `OrchestratorProvider` + `MainGuardDO` + Async `Compound & Forensics` on **Cloudflare Workflows + DO (EU) + Queues** *(or Restate if spike fails)* | **Strangler Cutover (First New Customer Factory Flow)** | Avoids building new customer workflows on singleton Inngest only to rewrite them 60–90 days later; legacy internal crons stay untouched on Inngest |
| Full declarative `WorkflowDefinition` YAML expansion, Stage Evals automation, additional `RuntimeProvider`s (Firecracker / K8s / CF Sandbox) | **Triggered Later** (by §3.2 Safety, Reliability, or Economics triggers, or `>=5` concurrent active tenants for kernel isolation) | Built on measured pilot failure & unit-economics data |
| Customizable per-department workflows, community marketplace, & optional `BSL 1.1` / Enterprise VPC self-hosting | **Phase 2+ (`Post-MVP / Later`)** | Unlocks only after `>=10` retained Segment B partners, `>60%` gross margin, and validated 2nd-department pull |

**Explicitly skipped:** Big-bang migration of the `~74` legacy internal Inngest crons ahead of Partner #1, custom `uber/submitqueue`, peak traffic-shaping, Devpod fleets, Emulator Grids, Context Graphs, Mastra, Temporal (until technical/economic workload scale justifies multi-service cluster ops), and building an open-source Warp OFS runtime.

#### 3.2 Three-Tier Implementation Triggers (Safety & Reliability Override Economics)

Commercial thresholds govern optimization, never customer safety. Implementation triggers are prioritized across three tiers:

| Priority Tier | Trigger Conditions | Required Action |
|---|---|---|
| **1. Safety (Override)** | Any unauthorized merge, lost/misapplied approval, cross-tenant exposure, or single high-severity silent regression | **Immediate mitigation** — overrides `#13980` soft freeze and commercial gates |
| **2. Reliability (Override)** | Workflow state loss, duplicate deployment/credit charge, or recurring production-impacting failures; **mandatory reassessment milestone at Partner #6 or 24/7 SLA** (evaluated against measured availability, recovery RTO/RPO, and capacity — not headcount alone) | **Prioritize remediation / substrate spike** |
| **3. Economics (Optimization)** | Fully-loaded active-month COGS `>=40%` after 30 pilot days (including human intervention, compute, inference, retries, and allocated infra); unproductive compaction/retry waste `>=15%` of run spend (distinguished from productive iteration); or unattended task pass rate `<80%` (defined by task complexity class & minimum sample size) | **Prioritize Loop Orchestrator & stage-eval optimization** |

#### 3.3 Primary Efficiency Metric & Two-Layer Baseline Evaluation

- **Primary metric:** `Cost per successful task = Total engineering execution costs / Verified successfully completed tasks`, tracked per task-complexity class across model inference, sandbox compute, CI minutes, failed attempts, human intervention time, and customer approval wait time. *(Standalone "one stage >= 30% of spend" is explicitly NOT a trigger because Implementation naturally dominates expenditure.)*
- **Two-layer evaluation (baseline established BEFORE implementing the new orchestrator):**
  1. **Layer 1 — Non-negotiable deterministic gates (fail any gate = score 0, before any LLM judge):** tenant isolation, authorization & approval validity, budget enforcement, artifact integrity, required CI checks (including GitHub `merge_group` triggers on merge-queue repos), workflow transition correctness, and recovery/idempotency.
  2. **Layer 2 — Engineering outcome evaluation (only Layer-1-passing runs proceed):** functional correctness, maintainability, architecture quality, requirement coverage, security findings, cost per successful task, and human intervention required. LLM-as-a-judge scorers operate strictly in Layer 2 and can NEVER override a failed Layer 1 gate.
  - **Full-environment benchmark pinning:** Reproducible replay suites pin exact Git commit SHAs **plus** dependency lockfiles, runtime container images, `(workflowId, workflowVersion)`, harness configuration, model identifiers, and evaluation rubrics.

#### 3.4 Licensing, Source-Availability & Future Self-Hosting Boundary

Keep the Factory architecture **cleanly pluggable and source-available under Soleur's existing `BSL 1.1` license** — do **not** release the Factory control plane under a permissive OSS license (`MIT` / `Apache-2.0`) and do **not** package, document, or support external self-hosting for non-ICP engineering teams ahead of Segment B PMF:

| Architectural Surface | License Boundary | Now (Partners 1–5 / `#13980`) | Phase 2+ (`>=10` Retained Partners) |
|---|---|---|---|
| **Provider contracts & workflow schemas** (`OrchestratorProvider`, `RuntimeProvider`, `AgentHarnessProvider`, `WorkflowDefinition`) | Internal TypeScript modules in `jikig-ai/soleur` (`BSL 1.1`; pure interface/spec package may optionally be published under `Apache-2.0` later if external community adapters are desired) | Internal swap seams only — zero public SemVer stability promise | Freeze stable v1 contracts only after production battle-testing across paying customers |
| **Factory Control Plane** (Persistent AI CTO memory curation, fenced Main Guard, typed approvals, Trusted Execution Boundary, async `Compound & Forensics`) | **`BSL 1.1` (Source-Available)** — NEVER permissive `MIT`/`Apache-2.0` | Built and operated exclusively for Soleur's hosted Segment B product (`app.soleur.ai`) | Non-ICP teams may self-host for internal non-competing use under `BSL 1.1` or license **Paid Enterprise Self-Hosted / VPC** — hosted competitors remain blocked |
| **Managed Multi-Tenant Hosting, Operations & Support** | Commercial SaaS | **100% of team GTM & support focus** (Segment B founders) | Primary revenue engine; self-hosted `BSL 1.1` adoption serves as a paid Enterprise VPC funnel rather than a free support sink |

**Rationale:** (1) Protects the core reliability/safety moat from immediate hosted-competitor forks; (2) avoids freezing immature public plugin interfaces before Pilots #1–5 validate them in production; (3) prevents a 4-person team from absorbing an uncompensated non-ICP self-hosting support tax (Helm/Docker packaging, third-party adapters, issue triage) during `#13980`; and (4) preserves full optionality for a Phase 2+ Self-Hosted `BSL 1.1` / Enterprise VPC expansion track.

### 4. Architecture Acceptance Checklist (`proposed` -> `accepted` Promotion Gate)

Before promoting `ADR-344` from `proposed` to `accepted` and selecting a production `OrchestratorProvider`, the following **36 scenarios** MUST be specified as executable conformance/failure-injection tests and verified during the provider spike:

- **Durability & Recovery (6):**
  - [ ] Orchestrator crashes after stage dispatch but before acknowledgement (reconcile-before-retry avoids duplicate execution)
  - [ ] Worker crashes after pushing a commit (branch trailer `Soleur-Op-Key` reconciles `headSha` cleanly)
  - [ ] Duplicate completion or webhook event is received (inbox deduplication no-ops idempotently)
  - [ ] Founder approval arrives while the orchestrator is unavailable (durable delivery resumes on recovery)
  - [ ] Workflow resumes cleanly after provider restart
  - [ ] Old and new immutable `(workflowId, workflowVersion)` definitions coexist across concurrent runs
- **State-Machine & Transition Integrity (3):**
  - [ ] Every normative transition-table row serializes to and from concrete `WorkflowTransitionRule` `(stage, status)` edges without losing lifecycle status
  - [ ] Terminal-state closure: no run in `completed`, `escalated`, `cancelled`, `timed_out`, or `failed` can transition back to any active or waiting status
  - [ ] Wrong-status callback rejection: a valid event for the current `stage` received while in the wrong `RunStatus` (e.g. Andon recovery event during `waiting_approval`) is rejected idempotently
- **Security, Isolation Admission & Authorization (14):**
  - [ ] Isolation capability matrix: every `(RuntimeCapabilities, ProjectSecurityProfile)` pair produces an explicit allow/deny outcome with zero string/enum natural ordering
  - [ ] Managed-sandbox attestation: a provider with `providerManaged: true` is rejected unless its underlying `IsolationCapabilities` satisfy the project's `ProjectSecurityProfile`
  - [ ] RO capability admission: `mode: "ro"` stage dispatch fails closed when neither `readOnlyMountSupported` nor `readOnlyCodeRpcEnforced` is true
  - [ ] Ephemeral runtime admission: a provider with `ephemeralPerTask: false` is rejected for any stage with `requiresEphemeralRuntime: true`
  - [ ] Policy-required `implementation` approval suspends in `(review, waiting_approval)` and cannot advance to `ship` without a matching `headSha` + diff/risk `artifactDigest`
  - [ ] New push or rebase after `implementation` approval clears `approvals.implementation` and forces a fresh gate after re-verification when policy still requires it
  - [ ] Single-use approval anti-replay: attempting to reuse an already-`consumed` `deployment`, `spend_cap`, or `implementation` approval fails closed (`ADR-309` atomic consume)
  - [ ] Principal demotion / removal before execution: if the approving Owner is demoted or the requesting member is removed/erased after approval but before consume, the trusted layer rejects execution (`decider_not_owner` / `requester_not_member`) and requires fresh Owner approval
  - [ ] Cross-tenant artifact, KB, or approval access is rejected at the Trusted Execution Boundary
  - [ ] Read-only Review agent attempts a file write, shell exec, or unallowlisted network request (blocked outside LLM)
  - [ ] Founder approval is revoked before deployment (trusted merge/deploy gate fails closed)
  - [ ] Branch commit (`headSha`) changes after approval (SHA-bound `implementation`/`deployment` approvals clear; unchanged `spec`/`spend_cap` approvals survive)
  - [ ] Concurrent tasks attempt to exceed the tenant's hard credit cap (`BudgetLedger` atomic hold blocks overage)
  - [ ] Emergency kill switch terminates or isolates active execution across running sandboxes
- **Async Compounding, Forensics & Privacy (2):**
  - [ ] Async `Compound & Forensics` decoupling: a background compounding timeout, rate limit, or failure cannot delay or block `Ship`, and `Review PASS` `headSha` is never mutated by KB writes prior to merge
  - [ ] Pre-redaction, GDPR erasure & COGS ceiling: secrets/PII are stripped before `ArtifactStore` writes, tenant deletion purges all `ArtifactStore` records, and hitting the internal `platform_compounding` monthly ceiling degrades gracefully to weekly batch mode without blocking feature delivery
- **Concurrency & Production Safety (7):**
  - [ ] Two agents attempt to merge simultaneously (serialized + monotonic `fencingToken` enforced)
  - [ ] `main` becomes red (repo, deploy, or service health) while another PR is queued (normal merges pause via `paused_andon`)
  - [ ] `main` advances while production is still serving prior `deployedSha` (`Main Guard` distinguishes `currentMainSha` from `deployedSha`, attributes `serviceHealth` alerts to `deployedSha`, and does not close `ship` as `completed` until `deployedSha === currentMainSha`)
  - [ ] Repair workflow fails to restore `main` within 1 bounded attempt (escalates P1; normal merges stay paused)
  - [ ] Zombie worker resumes with an expired repository lock (trusted merge path rejects stale `fencingToken`)
  - [ ] GitHub Merge Queue `merge_group` SHA differs from the reviewed PR head SHA (required CI supports `merge_group` and re-verifies queue candidate)
  - [ ] Database migration or irreversible side-effect commit cannot be safely reverted (`RollbackClass = forward_fix_only` blocks auto-revert)
- **Portability & Continuity (4):**
  - [ ] New runs route to a replacement `OrchestratorProvider`
  - [ ] Existing runs drain to completion on their pinned originating provider
  - [ ] Stalled run recovers at a stage boundary from Soleur-owned `RunStateRepository`
  - [ ] Persistent AI CTO retains identity, canonical KB memory, and engineering objectives after a provider or harness swap

## Consequences

### Positive

- **Hypothesized efficiency gains (to be measured against baseline, not assumed):** Moving deterministic coordination out of prose skills is expected to substantially reduce orchestration-policing hook/prose drag (keeping non-negotiable containment hooks like `git-commit-secret-scan.sh`, `guardrails.sh`, `bare-root-cwd-guard.sh`, `cla-signed-author-gate.sh`, and `cron-bash-allowlist-hook.mjs`), and warm inner loops are hypothesized to improve prompt-cache efficiency *(external observation: Uber reported `-50%` per-session cost on the same model — treated as an unvalidated hypothesis for Soleur until measured against our own baseline)*.
- Avoids locking Soleur's customer-critical orchestration into a singleton Redis SPOF or unreviewed SSPL 1.0 server license boundary.
- Protects `#13980`'s soft freeze while prioritizing customer safety and reliability overrides above commercial gates.

### Negative / Risks

- Defining cohesive provider contracts, conformance tests, and two-layer baseline evals adds upfront specification discipline before full implementation.
- Both spike candidates carry real trade-offs: Cloudflare Workflows introduces proprietary managed-platform dependency and US-importer governance boundaries, while self-hosted Restate adds 3-node Raft cluster ops, upgrades, and BSL dependency.

## Alternatives Considered

| Alternative | Why Rejected / Deferred |
|---|---|
| **Build OSS Warp OFS `v0.1` runtime** | Targets 10+ engineer platform teams (opposite ICP), violates `#13980` soft freeze, kingmakes a competitor's `v0.1` MIT spec (no patent grant), and conflicts with Soleur's BSL 1.1 / CLA business & IP strategy. |
| **Scale self-hosted OSS Inngest to HA** | No native OSS cluster consensus (requires external HA Redis Sentinel/Cluster + HA Postgres + LB), zero self-hosted SLA, and SSPL 1.0 (3-year Apache-2.0 future conversion) SaaS boundary risk on current releases. |
| **Adopt Mastra Workflows** | Not installed; duplicates durable orchestration; fast-churn framework lock-in. |
| **Adopt Temporal (Self-Hosted or Cloud)** | Heavy multi-service self-hosted ops footprint for a 4-person team; strict replay-determinism + `Continue-As-New` boilerplate; Temporal Cloud adds a net-new US sub-processor and action-metered cost (revisit only if technical/economic workload scale justifies it). |
| **Adopt DBOS on primary Supabase Postgres** | Directly risks `Ref #5736` Postgres WAL saturation unless isolated onto a separate dedicated HA Postgres instance; weaker virtual-object lock ergonomics than Cloudflare DO / Restate. |
