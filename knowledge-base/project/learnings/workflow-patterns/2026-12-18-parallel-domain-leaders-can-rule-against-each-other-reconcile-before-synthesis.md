---
title: Parallel domain leaders can rule against each other; reconcile before synthesis
date: 2026-12-18
category: workflow-patterns
module: brainstorm
tags: [brainstorm, domain-leaders, cto, clo, cpo, reconciliation]
issue: 14326
---

# Learning: parallel domain leaders can rule against each other

## Problem

The #14326 runner brainstorm spawned the CTO, CLO and CPO in parallel. Each one returned a confident, internally consistent ruling, and on four points the CTO and CLO disagreed:

| Point | CTO (first ruling) | CLO |
|---|---|---|
| Workspace storage | LUKS deferred, "synthetic data plaintext until then" | tmpfs or LUKS; unlinking on an unencrypted root disk does not overwrite (#13173) |
| Erased-tenant record | `erased_tenants.tenant_id` (raw) | unsalted SHA-256 `tenantIdHash` only, never the raw ID |
| Lifetime cap | 25 h (24 h stage timeout + 1 h) | at most 24 h |
| Purge 200 | signed (R3) | unsigned → the cascade must not record "verified" |

The CPO also contradicted the CTO's R7 on sequencing: the CTO put the full build in the first PR, while the CPO said to write the ADR now and renew the synthetic-only sink exception.

The brainstorm skill covers leader-vs-research conflicts ("Reconciling fast-returning leader recommendations with later-arriving research findings"). It does not cover leader-vs-leader conflicts. The default synthesis would have taken the CTO's technical shape and attached the CLO's rulings as notes, so the conflict would have surfaced only at review or gdpr-gate.

## Solution

Before writing the brainstorm doc, re-prompt the deciding leader (the CTO for technical shape) with the other leaders' rulings quoted, and ask for a reconciled ruling on exactly the conflicting points. Three of the CTO's rulings changed: tmpfs workspace plus a LUKS volume for SQLite, hashed IDs throughout, and a 23 h cap. One was confirmed: the purge 200 is signed, so "runner-acknowledged" is recorded, never "verified". The CTO also ruled ADR-first technically sound, which reduced the sequencing question to the one operator-class choice (money and schedule). That was asked once.

## Key Insight

Parallel leaders do not see each other's output. A legal or product constraint that changes a technical choice reaches the CTO only if the orchestrator carries it back. Reconcile before the doc exists, not after: a doc written from conflicting rulings anchors on whichever leader the author read first.

## Session Errors

1. **Session-start merged-worktree cleanup exceeded the 120 s tool timeout** (222 worktrees). Recovery: it completed in the background and its output was read on notification. **Prevention:** none needed for this PR. It is host load, and the gate ran.
2. **The retro triage found no run-health ledger.** The ledger had moved to `<git-common-dir>/soleur-session-state/runs/`. Recovery: the forensics analyst located it. **Prevention:** the approved retro proposal `retro-ledger-lookup-misses-shared-root` adds a shared-root lookup tier.
3. **The redaction gate rejected two queued proposals on format.** A learning needs YAML frontmatter; a glossary entry needs a `**Term**:` line. Recovery: added both and re-enqueued. **Prevention:** document the per-category body format in session-retrospective-compound Phase 3, in the same hardening PR as item 2.
4. **`retrospective-redact.sh` was called on stdin.** It accepts only `--input <file>`. Recovery: re-ran with `--input --mode --check-only`. **Prevention:** one-off; the usage line states it.
5. **A `gh issue edit --remove-label/--add-label` call failed with a GitHub 500** after the body edit had landed. Recovery: swapped the label through `gh api` on the labels endpoint. **Prevention:** one-off transient. After a partial failure, re-read the state rather than re-running the whole command.
6. **The CTO and CLO rulings conflicted on four points** (see the table above). Recovery: the CTO was re-prompted with the CLO rulings and reconciled them. **Prevention:** a brainstorm skill bullet: reconcile leader-vs-leader conflicts by re-prompting the deciding leader before Phase 3.5.

## Tags

category: workflow-patterns
module: brainstorm
