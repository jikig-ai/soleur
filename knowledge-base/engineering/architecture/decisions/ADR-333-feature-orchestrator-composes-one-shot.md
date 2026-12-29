# ADR-333: Feature Orchestrator Composes One-Shot as an Internal Control Plane

## Status

Accepted

## Context

Issue #12528 asks for design-level feature decomposition without creating a replacement pipeline or a server-side orchestration service. The existing `soleur:one-shot` pipeline already owns plan → work → review → ship for one unit of work. The missing capability is deterministic decomposition of an approved design into independently dispatchable features, exact operator approval of what will be published, dependency-aware scheduling, and evidence-based reconciliation.

A naive fan-out would multiply API spend, create overlapping branches, confuse issue closure with verified completion, and make crash recovery depend on memory. It would also blur Soleur's clean-room provenance boundary if implementation details were copied from upstream inspiration.

## Decision

Implement `feature-orchestrator` as a plugin-local, internal, unrouted composition layer:

1. A pure graph module validates schema version 1, safe node ids, dependency DAG shape, closed controlled-resource keys, deterministic canonical bytes, overlap policy, scheduling, evidence classification, and scope containment.
2. A controller CLI exposes the operator verbs `preview`, `approve`, `run`, `status`, and `stop-scheduling`. It owns deterministic state transitions, a journal, idempotency keys, a fail-closed parent reservation ledger, and a cross-process lock.
3. Approval binds SHA-256 of canonical graph bytes and exact public-write bytes. Mutation requires fresh validation, preview, hash, and approval.
4. Child implementation remains `soleur:one-shot`. The controller emits explicit dispatch envelopes but does not invoke the skill; the active harness supervisor executes envelopes and reconciles results.
5. Prerequisite completion requires child PR merge, passing machine-readable postmerge verification, and an exactly correlated terminal receipt. Issue closure alone is informational.
6. v1 uses fixtures and mocks. No live fan-out, `/go` routing, workflow-fidelity pipeline registration, or server-side service is added.

## Alternatives considered

- **A new replacement pipeline:** rejected because it would duplicate `one-shot`'s planning, implementation, review, ship, and budget machinery.
- **Server-side orchestration:** rejected for v1 because local plugin state is sufficient and avoids adding production infrastructure before dogfood evidence exists.
- **Silent serialization of overlapping children:** rejected because hidden dependencies make the approved graph inaccurate; overlap requires an explicit operator-approved edge.
- **Issue closure as completion:** rejected because closure is a social signal and cannot prove merge, deployment verification, or receipt correlation.

## Consequences

The parent can schedule at most the approved concurrency and must fail closed on malformed or missing evidence. Operators can stop new scheduling without being misled that active children were cancelled. Resume is deterministic because graph hash, feature id, issue, branch, worktree, PR, merge SHA, and receipt keys are journaled before dispatch.

The first implementation is deliberately conservative: sequential harness execution remains acceptable until a harness-specific controlled prototype proves two independent, noninteractive, resumable children.

## Clean-room provenance

Provenance: independent clean-room design and implementation of design-level feature decomposition, graph validation, harness-mediated dispatch envelopes, and evidence-based reconciliation for this repository. No upstream source code, prompts, schemas, tests, or expressive material were retrieved, inspected, copied, or paraphrased.
