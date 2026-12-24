---
lane: cross-domain
issue: 13946
plan: knowledge-base/project/plans/2026-12-24-feat-fork-network-admission-scoped-mint-plan.md
---

# Tasks: fork-network admission check at the broker token mint

The plan holds the detail. Section names in parentheses refer to it.

## 1. Failing tests

- [ ] 1.1 `github-app-scoped-mint.test.ts`: add compliant fork fields to `good()`, but not to the outside-allowlist override rows. (Guard Contract)
- [ ] 1.2 Same file: one row per Guard Contract mutation 1 to 8, the must-pass rows and the wrong-type rows.
- [ ] 1.3 `egress-chain.test.ts`: both stage mappings, with the Sentry event for the new stage, and the new stage in the fingerprint list.
- [ ] 1.4 `egress-chain-notice-hook.test.ts`: cause row, deck label, platform-tools key.
- [ ] 1.5 `cc-dispatcher-real-factory.test.ts`: the new stage on a private repository (text once, after the public-only sentence, no generic body), and `mint-failed` with the generic body.
- [ ] 1.6 `sentry-egress-chain-refused-alert-op-contract.test.ts`: name the new stage as not alerted.
- [ ] 1.7 Run the five files and confirm that the new rows fail.

## 2. Code

- [ ] 2.1 `github-app.ts`: two union members, four schema fields, the check last in the chain, the doc comment.
- [ ] 2.2 `egress-chain.ts`: the new stage, the mapping in the mint catch, the three comments that list stages.
- [ ] 2.3 `egress-chain-notice-hook.ts` and the copy-deck row: the CPO's text, byte for byte.
- [ ] 2.4 `cc-dispatcher.ts`: keep the refused stage, choose the prompt body and its place, correct the two comments.
- [ ] 2.5 `credential-broker/b1-seam.ts`: header comment only.
- [ ] 2.6 Run `./node_modules/.bin/tsc --noEmit`, then the test files in AC2.
- [ ] 2.7 Apply mutations 1, 3 (each field), 4, 6 and 10 one at a time. Confirm that each turns its row red, and restore the code.

## 3. Records

- [ ] 3.1 ADR-325: append the dated amendment. (Phase 3; Architecture Decision)
- [ ] 3.2 `credential-broker-alerts.md`: the new entry, the `mint-failed` additions and the flag-off warning.
- [ ] 3.3 Run `bash plugins/soleur/test/c4-count-parity.test.sh`.

## 4. Before the PR is marked ready

- [ ] 4.1 Run the affected test gate, and see CI's required `test` check pass on the pushed head.
- [ ] 4.2 Review, including `soleur:engineering:review:user-impact-reviewer`.
- [ ] 4.3 Get the CLO's diff-level confirmation and record it in `decision-challenges.md` and the PR body.

## 5. At ship and after merge

- [ ] 5.1 Apply `issue-13946-update.md` to #13946 and #14393.
- [ ] 5.2 Confirm that `FLAG_CREDENTIAL_BROKER` reads 0 in dev and prd.
