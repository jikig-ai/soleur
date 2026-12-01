---
name: feature-orchestrator
description: "This skill should be used when decomposing a design into dependency-aware features and fanning them out through one-shot."
---

<!-- grok-harness-invoke:start -->
**Grok Build (`plugins/soleur/lib/harness.ts` `invokeSkill()`):** Read this SKILL.md in this process and run it to completion. A one-segment `soleur:<name>` in this document names a SKILL — on Grok Build, Read `plugins/soleur/skills/<name>/SKILL.md` in this process; it is not a nested tool_use. A multi-segment id such as `soleur:<domain>:<name>` names an AGENT: spawn it, never Read it, and on Grok Build spawn_subagent takes the id with its colons replaced by hyphens (`agentIdToGrokSubagentType`). **Claude Code:** Skill tool for a skill (`soleur:<name>`), Task tool with `subagent_type` for an agent. Forbidden is executing a subset, not the Read.
<!-- grok-harness-invoke:end -->

# Feature Orchestrator

`feature-orchestrator` is an internal, unrouted composition layer. It decomposes one already-approved design into a small dependency-aware feature graph, obtains exact-byte operator approval, emits dispatch envelopes for `soleur:one-shot`, and reconciles machine-verifiable child completion. It is not routed from `soleur:go`, is not registered as a workflow-fidelity pipeline stage, and does not replace `soleur:one-shot`.

## Clean-room provenance boundary

This skill implements only the design approved for this repository. Do not retrieve, inspect, copy, paraphrase, or re-derive upstream inspiration, source code, prompts, schemas, tests, or expressive material. If provenance is requested, cite ADR-333 and state that the implementation is independent clean-room work.

## Cost and tally

<decision_gate>
**API budget.** Each dispatched child is a full `soleur:one-shot` pipeline run. A five-feature graph can therefore multiply the normal 30–90 minute plan → work → review → ship cost by five, before parent reconciliation and retries. Soleur does not bill or proxy these calls — Anthropic does, against the key in your session. The Soleur LICENSE (BSL 1.1) disclaims warranty for runtime cost; you operate this loop against your own budget. `stop-scheduling` prevents new dispatch but does not cancel active children or their residual spend.
</decision_gate>

Before the first dispatch envelope is executed, run:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/pipeline-tally.sh" init
bash "${CLAUDE_PLUGIN_ROOT}/scripts/pipeline-tally.sh" gate agent_rounds
```

Before every child dispatch, run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/pipeline-tally.sh" gate agent_rounds`; after each child invocation is accepted by the harness, run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/pipeline-tally.sh" incr agent_rounds`. Child pipelines own their own counters; read them with `pipeline-tally.sh show --branch <child-branch>` as telemetry and never add them into the parent ledger.

## Operating contract

1. **Intake.** Start from an approved design, plan, or spec already present in the repository. Run the controller's `intake --design <file>` surface to bind the design bytes and optional parent issue, copy its emitted `origin` object verbatim into the candidate graph top level, then read the design and relevant repository context yourself and produce a candidate graph JSON document conforming to [references/graph-schema.md](references/graph-schema.md). The deterministic controller validates/canonicalizes; it does not invent feature boundaries. Run `canonicalize --graph <candidate> --out <graph.json>` so approval signs canonical bytes. The graph is machine input, not prose: every feature needs a safe lowercase id, scope, exclusions, dependency ids, file hints, acceptance criteria, and controlled-resource declarations.
2. **Validate before side effects.** Run:

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/skills/feature-orchestrator/scripts/feature-orchestrator.mjs" preview \
     --graph <graph.json> --run <run-id>
   ```

   Exit 2 is schema validation; exit 3 is policy validation. Either outcome is terminal before GitHub issues, branches, worktrees, or child pipelines are created. Overlapping file hints or shared controlled resources must be resolved by an explicit dependency edge; never silently serialize overlapping children.
3. **Preview exactly what will be published.** Show the operator the preview's graph hash, public-write hash, child issue titles/bodies, sibling set, concurrency, caps, and cost disclosure. The controlled parallel-dispatch prototype is [scripts/mock-harness-prototype.mjs](scripts/mock-harness-prototype.mjs) driven by the two-node noninteractive fixture covered by `plugins/soleur/test/feature-orchestrator-graph.test.sh`; it uses the controller's explicit `--offline-mock` mode, spawns only trivial mock child processes, and never performs a live fan-out. Until a harness-specific live prototype has proven two independent resumable children, execute envelopes sequentially even when the graph permits concurrency. Say `parallelism: degraded-sequential` rather than claiming parallel execution.
4. **Approve exact bytes.** After explicit operator approval, run:

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/skills/feature-orchestrator/scripts/feature-orchestrator.mjs" approve \
     --graph <graph.json> --run <run-id> --yes
   ```

   Approval binds the SHA-256 of canonical graph bytes, the exact public-write bytes, child caps, and the deterministic dispatch-envelope transformation, and stores the approved canonical graph plus the approved concurrency/feature envelope in the run state so later status/receipt reconciliation cannot be rewritten by editing the source graph file or passing a wider runtime cap. Any mutation invalidates approval. Dispatch refuses `approval-hash-mismatch`; do not patch the journal or reuse the old hash. Run ids are single-use: a second approval with the same run id is refused rather than overwriting durable orchestration state.
5. **Create immutable child issues and emit envelopes.** Run:

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/skills/feature-orchestrator/scripts/feature-orchestrator.mjs" run \
     --graph <graph.json> --run <run-id> --write-issues
   ```

   The controller creates at most one child issue per approved feature when `--write-issues` is present, journals the idempotency key before dispatch state is exposed, and emits explicit dispatch envelopes. Production `run` reconciles live issue/PR/branch/worktree state before every scheduling decision; reconciliation transport failure emits no envelopes. Child issues carry the approved graph hash, parent design path/hash, parent issue link, scope, exclusions, acceptance evidence, and blocked/holding state. The controller does not invoke a child skill. Each envelope is journaled in `offered` state before harness acceptance. You, the harness supervisor, must not reinterpret the envelope as prose. Live dispatch currently has exactly one executable adapter contract: `node "${CLAUDE_PLUGIN_ROOT}/skills/feature-orchestrator/scripts/dispatch-envelope-adapter.mjs" --envelope <path> --expected-sha256 <sha> --controller "${CLAUDE_PLUGIN_ROOT}/skills/feature-orchestrator/scripts/feature-orchestrator.mjs" --harness claude-code`. The adapter verifies the exact journaled bytes, copies them byte-for-byte to a whitespace-safe control file, preflights the controller before spawn, starts Claude Code with an adapter-generated UUID session in stream-json mode and `soleur:one-shot` plus `--orchestrator-envelope-file <control-file>`, waits for exact stream-json session initialization plus positive one-shot ingestion proof carrying the exact run/node/dispatch/envelope hash/session, and only then records `record-dispatch-ack`. Ingestion proof is an agent-native contract: the adapter can require and verify it, but cannot turn model noncompliance into a deterministic CLI error; the default wait is two minutes and failure is non-ingestion, not success. If startup evidence or ack fails, it terminates and verifies the whole child process group, emits a machine-readable failure payload, and records compare-and-set lease failure without overwriting an accepted dispatch. Ambiguous ack transport is re-queried before failure classification. The session value proves adapter-observed Claude session initialization, not completion or a harness-internal resumable transcript. Grok/in-process invocation has no independent acceptance boundary in v1, so live Grok fan-out is unsupported rather than improvised; use fixture validation only until a harness-specific adapter exists. If the harness never accepted the envelope, reconcile and use operator-gated `reset-dispatch --yes`; never force a duplicate dispatch. Production permits only one active run per repository and canonical design hash: a second run id for the same design is rejected as `active-design-run-collision`, so resume the original run id. Do not widen the brief, add unrelated work, or invoke a different pipeline. Never pass `--offline-mock` in production: that mode is only for fixture validation and permits synthetic `dry-run:` issue identifiers.
6. **Supervise.** Repeat this loop: reconcile child state → reserve capacity → emit or execute the next envelope → wait/wake → record the result. Noninteractive supervision uses `status --json` as the machine contract: each node carries `next_action_kind` (`dispatch`, `operator-hold`, `wait`, `probe`, `reconcile`, `resume-child`, `operator-resume`, or `none`), and the supervisor polls or wakes on child adapter/session completion rather than prompting. `wait` and `operator-hold` are passive kinds; each node also carries `next_action_spec`, a closed machine object (`run-controller` with exact argv, `wait`, `none`, or `operator-hold` with artifact/session correlation). Active children are independent `one-shot` runs; do not edit their branches from the parent. The parent ledger is authoritative only for active slots, approved dispatch count, and retry count. Adapter supervision layers run/node/dispatch-correlated journal liveness on the ADR-332 `seat-liveness.sh` primitive: the seat is metadata-only, side-effecting, and writable; stream-json byte progress, not mere process nonexit, drives heartbeats; child exit is journaled with exit code/signal; and supervision stops at the accepted node deadline rather than manufacturing heartbeats indefinitely.
7. **Merge gate.** A prerequisite is complete only when all three are true: the controller independently verifies through GitHub that the child PR is merged from the approved child branch into the repository default branch with the expected merge commit, final changed paths, and the live required-check set present and green on that exact merge commit using paginated check-run evidence, its machine-readable postmerge verification artifact exists and reports consistent passing fields, and a terminal receipt correlates exactly by run id, node id, branch, and PR. Child issue closure is informational and is never sufficient evidence. Missing or malformed evidence is fail-closed, not success.
8. **Record completion.** After a child terminates, run `record-receipt` with the receipt path, PR number, and postmerge artifact path; merge state is independently verified through GitHub and caller-supplied merge claims are rejected. The controller also snapshots `pipeline-tally.sh show --branch <child-branch>` as child telemetry without adding those units into the parent ledger. Transport failure, missing evidence, timeout, or correlation mismatch produces `unaccounted`; a correlated negative terminal receipt produces its negative state. Terminal states are immutable/idempotent: a contradictory later receipt is refused rather than reversing completion or failure. Never auto-retry a side-effecting child. A terminal failure recursively marks still-pending descendants `skipped-blocked`; an already-offered/active descendant is never silently rewritten, and that impossible mixed state fails closed for explicit reconciliation/reset. `unaccounted` blocks descendants pending reconciliation. Use `record-heartbeat` only with the exact accepted dispatch id, adapter session, and a monotonic stream offset when the harness observes fresh child progress. Heartbeats stale for 30 minutes mark the child `stalled`; no terminal evidence by the six-hour deadline marks it `unaccounted` with timeout evidence. `final-report` writes a partial report rather than claiming success when any node remains incomplete or unaccounted. When terminal states are known, `cleanup-issues` comments, transitions `orchestrator-terminal`/`orchestrator-blocked`, closes terminal child issues, and leaves unaccounted issues open and visibly blocked.
9. **Status.** Use `status --run <run-id>` for the operator-facing tree and `status --run <run-id> --json` for machine consumers. The JSON shape is versioned by `schema_version: 1`.
10. **Stop scheduling.** `stop-scheduling --run <run-id>` only prevents new envelopes and emits one versioned JSON document. Report its `active_children` and residual-spend disclosure verbatim. Never claim cancellation, branch cleanup, or spend cessation for active children.
11. **Resume.** Resume by rerun of `run` with the same run id and unchanged graph; after `stop-scheduling`, the exact resume command includes `--resume`, the explicit operator-intent latch that clears the stop flag. Production resume reconciles live state before scheduling because live reconciliation is the default; do not add `--offline-mock`. Matching keys are run id, graph hash, feature id, child issue, branch, worktree, PR, merge SHA, and receipt. A modified graph hash refuses resume. Exact-key orchestrated artifacts may be adopted; foreign collisions stop the node as `unaccounted` until reconciled; after ownership triage, explicit `quarantine-node --yes` gives a persistent collision the terminal `skipped-blocked` outcome and releases its slot. For tests and controlled recovery, `--reconcile-fixture <file>` supplies schema-validated immutable issue/PR/worktree observations only with explicit `--offline-mock` or an isolated `FEATURE_ORCHESTRATOR_STATE_ROOT`; production harness reconciliation must use read-only GitHub/worktree observations and must never create a replacement artifact before adoption/foreign-collision classification.

## Trust and containment boundary

The v1 controller hardens control-plane state against malformed evidence, prompt-injection-shaped text, stale snapshots, duplicate dispatch, and accidental operator/harness mistakes. It is **not** an operating-system security sandbox: parent and child execute as the same local user, so a fully malicious child with arbitrary local code execution can read or alter any user-writable state. Do not represent local journal integrity as protection against that attacker. The meaningful v1 boundary is fail-closed validation plus independent GitHub evidence before success; a child cannot make a false success complete merely by writing prose or a receipt because merge state, branch, head correlation, closing linkage, file list cardinality, and changed paths are re-queried. Fixture overrides such as `FEATURE_ORCHESTRATOR_GH_BIN` are accepted only with an isolated `FEATURE_ORCHESTRATOR_STATE_ROOT` and are test seams, never production evidence policy. OS-level sandboxing or a server-side control plane remains future work.

## Scope containment

Before merge, compare the child PR's changed paths with the child node's `file_hints` and `exclusions` using `verifyScopeContainment` from `lib/feature-graph.mjs`. Out-of-scope paths block merge. Missing coverage of an acceptance-critical declared path is a completion-insufficiency signal, not automatic success. Testimony does not substitute for the merged diff plus machine-readable evidence.

## Failure handling

The small v1 graph cap is a deliberate correctness/performance tradeoff: live reconciliation and bounded public-write recovery execute inside the run-critical section so a crash cannot leave two contenders believing they own the same write. Branch probes are batched; issue/PR probes remain bounded by the approved feature cap. Do not weaken atomic reconciliation merely to hide that cost.


- Schema or policy failure: stop before external writes.
- Secret-scan failure: no approval artifact and no public write.
- Approval/hash mismatch: refuse dispatch; require fresh validation, preview, hash, and approval.
- Lock busy: one controller instance owns the run through a no-delete `flock` primitive; do not force-remove or replace the lock file.
- Transport failure or crash after issue creation: reconcile from immutable issue, branch, PR, receipt, and journal keys; mark `unaccounted` rather than guessing.
- Budget cap: record a correlated child receipt as `paused-budget-capped`, preserve the journal plus `budget_resume` artifact, and do not emit further envelopes on a plain `run`. The capped child resumes through its own session artifact; only explicit `--resume` lets independent parent scheduling continue, and the parent never silently redispatches the capped child.

## v1 boundaries

- No live fan-out is executed by the implementation PR. Validation uses mocks and fixtures only.
- No `soleur:go` routing, workflow-fidelity pipeline registration, server-side service, server-side merge enforcement, or replacement pipeline. The merge hook is a local pre-merge control only; it can be bypassed by disabling hooks or merging outside the controlled client, so v1 must not claim required-check enforcement.
- No silent dependency synthesis, retry of side-effecting children, direct child-skill invocation by the controller, success claim from issue closure alone, or claim of OS-level adversarial containment.
