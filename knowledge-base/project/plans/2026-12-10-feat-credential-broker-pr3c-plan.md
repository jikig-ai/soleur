---
title: "feat(credential-broker): PR-3c - the B-1 and B-11 stores"
date: 2026-12-10
slug: feat-credential-broker-pr3c
branch: feat-credential-broker-pr3c-11637
issue: 11637
closes: none
status: draft
priority: P1
domain: engineering
lane: cross-domain
source: "Moved from the PR-3b2 chain plan (knowledge-base/project/plans/2026-12-09-feat-credential-broker-pr3b2-chain-plan.md, section 'PR-3c - B-1 and B-11 stores') in PR-3b2 Phase 0 (task 0.1), so the PR-3c text is not archived when PR-3b2 ships (CTO F93 precedent)."
requires_cpo_signoff: true
brand_survival_threshold: single-user incident
---

# Credential broker PR-3c - the B-1 and B-11 stores

This plan holds the PR-3c section of the PR-3b2 chain plan, moved here unchanged on its own branch during PR-3b2's
Phase 0. `soleur:archive-kb` archives every plan a branch adds or modifies, so the PR-3c text must not live only on the
PR-3b2 branch. It is not built yet: PR-3c starts after PR-3b2 merges and before PR-4 starts B-2. Deepen and review this
plan before work starts.

References:

- PR-3b2 plan: `knowledge-base/project/plans/2026-12-10-feat-credential-broker-pr3b2-iron-proxy-carrier-plan.md`
  (on branch `feat-credential-broker-pr3b2-11637`, PR #13857).
- PR-3b2 rulings: `knowledge-base/project/specs/feat-credential-broker-pr3b2-11637/decision-challenges.md`.
- PR-3b1 plan and rulings (merged, #13848): `knowledge-base/project/plans/archive/20261210-132822-2026-12-05-feat-credential-broker-pr3b-topology-plan.md`
  and `knowledge-base/project/specs/archive/20261210-132822-feat-credential-broker-pr3b-11637/decision-challenges.md`.

## What PR-3b2 leaves for PR-3c

These points come from the PR-3b2 plan and rulings. They are context, not new scope:

- PR-3b2's B-1 seam refuses every session until PR-3c lands the stores (CTO R14: no stub that production can reach; the
  measure harness calls spawn directly). With the flag on and no chain, a session gets the mint-failed posture and the
  F1 `refused` notice (CTO F2, CLO L12).
- `chain-refused` (`feature: egress-chain`, tag `stage` in {b1-refused, scope-empty, mint-failed, spawn-failed}) goes to
  Sentry in PR-3b2 with no alert rule. The mint-failed and spawn-failed rule lands with PR-3c, tracked in #13946.
- Merging PR-3c needs its own operator hold: `Operator-authorizes: merging PR-3c` (new personal-data stores reach prd).
- Memo section 15 item 6 (CLO L3): the store activity of AC-L10 is written in PR-3c. The rest of B-8 stays after B-2.

## PR-3c - B-1 and B-11 stores (after PR-3b2, before PR-4; CTO F30)

A separate PR merged before PR-4 starts B-2. It lands the stores the PR-3b seam checks:

1. **B-1 lists:** the per-org list and the server-side Jikigai personnel list the session-start check reads; with them present the seam passes for listed sessions and still refuses when a list is absent or unreadable (P14).
2. **B-11 notice record store.**
3. **Data decisions for both** (P15): a `-- LAWFUL_BASIS:` annotation, retention metadata, an Art. 17 path (cascade or anonymise, wired to a caller in the same PR) and a DSAR allowlist decision for each; the CLO names them in the B-8 register amendment (memo s7 B-8).

## Acceptance Criteria

### PR-3c - Functional

- AC-C1 The B-1 lists and the B-11 record store each carry a `-- LAWFUL_BASIS:` annotation, retention metadata, an Art. 17 path wired to a caller and a DSAR allowlist decision; the B-1 seam passes for a listed session and refuses when a store is absent or unreadable (P14, P15).

### PR-3c - Legal conditions

- AC-L10 Both stores: B-1 personnel list (Art. 6(1)(f), keep an internal-test feature to Jikigai personnel; entry deleted at offboarding; cascades on account deletion; exported in DSAR) and B-11 notice records (Art. 6(1)(f), evidence of Art. 13 notice and prior information under Code du travail L.1222-4; kept while the person is a member of a flag-on workspace plus 2 years (L.1471-1), then deleted; cascades on account deletion; exported in DSAR). A new register PA (next free number), conditioned in-cell on the first row written, describes the stores only. The B-11 notice is versioned, CLO-reviewed text under `knowledge-base/legal/` that also gives Art. 13 information for both stores, and the store keeps only the version. The CI pass-stub of the B-1 seam cannot be reached from production (test).
