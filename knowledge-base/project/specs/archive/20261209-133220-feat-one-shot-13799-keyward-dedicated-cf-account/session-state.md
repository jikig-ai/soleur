# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-09-feat-keyward-dedicated-cloudflare-account-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13799-keyward-dedicated-cf-account-20261209T082349Z
- Plan artifact: complete (selector=branch)

### Errors
- A hook blocked two plan edits (reworded). An Operator Holds rewrite deleted Test Scenarios; restored after user-impact review. Three decision rows lacked the ruling prefix; fixed, gate passes with 36 rows. Deepen-plan ran a targeted agent set.

### Decisions
- Signatures: Ed25519 for first deploy; suite name and committed ORIGIN in signed bytes; dated ML-DSA trigger in #13779.
- Tokens: read-only rehearsal only in this PR; deploy token and minter minted per deploy (1-day), revoked after every attempt, captured through the pinned sink.
- State stays on legacy R2 bucket until #13199; deploy refuses state it did not write.
- Account id pinned in code and Terraform; KEYWARD_CF_ACCOUNT_ID Doppler key is a deploy-time tripwire; watcher reads pinned account, no zones check.
- PQ TLS measured pre- and post-apply from the CLI; ledger row is classical-exception (F7's fallback fired: the lint requires min TLS 1.3 for hybrid-mlkem and the edge accepts TLS 1.2); Ref #13762.
- Review (2026-12-09): CTO rulings D1-D8 in decision-challenges.md (state pin semantics and printed ETag, main-account revoke at Step 0.5, six-act typed go, 1-day token cap with unlink, `keyward-admin preflight`, repo trust boundary).

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan, CTO (3 batches), COO, CLO, CPO, terraform-architect, review panel, security-sentinel, user-impact-reviewer.

## Operator Constraints

- constraint: 13670 and 13712 are context only. 13620 gets Ref only.
- constraint: Never read admin-full.key, admin-lock.key or age-identity.txt.
- constraint: No secrets via bang prefix or chat.
- constraint: deploy, window, arm and ack-recovery are typed by the operator.
- ci-is-the-gate: shall we rely on CI later instead given the machine is contended?
