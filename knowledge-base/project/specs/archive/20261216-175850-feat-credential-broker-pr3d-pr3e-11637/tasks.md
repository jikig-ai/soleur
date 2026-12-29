# Tasks: Credential Broker PR-3d1 (Wave 1 — Runtime, Alert, P6-a/P6-d & flip.sh)

Plan: `knowledge-base/project/plans/2026-12-16-feat-credential-broker-pr3d1-runtime-alert-cap-skill-plan.md`
Spec: `knowledge-base/project/specs/feat-credential-broker-pr3d-pr3e-11637/spec.md`
Rulings: `knowledge-base/project/specs/feat-credential-broker-pr3d-pr3e-11637/decision-challenges.md`

## Phase 1: Host-Wide Concurrent Chain Cap & P6-d Recovery (TDD)

- [x] 1.1 Write failing unit tests in `apps/web-platform/test/egress-chain.test.ts` for `MAX_CONCURRENT_EGRESS_CHAINS = 4` (5th chain refused `spawn-failed` / `step: "chain-cap"` before `makeChainDir`/`mint`, zero extra telemetry keys, tombstones ignored, same-conversation supersede at cap, `Promise.all` burst of 6, cold-dispatch recovery after disposal)
- [x] 1.2 Write failing `CPO P6-d` cold-dispatch recovery tests in `apps/web-platform/test/credential-broker/b1-seam.test.ts` (`flag-unreadable` refusal followed by fresh `off` and `admitted` posture once Flagsmith answers)
- [x] 1.3 Implement `MAX_CONCURRENT_EGRESS_CHAINS = 4`, `"chain-cap"` in `SpawnStep`, `maxConcurrentChains` on `EgressChainIo`, and synchronous active-chain count enforcement in `apps/web-platform/server/egress-chain.ts`
- [x] 1.4 Run targeted vitest suites (`egress-chain.test.ts`, `b1-seam.test.ts`) and verify GREEN

## Phase 2: CPO P6-a Boot-Time Mirror Self-Check (TDD)

- [x] 2.1 Write failing unit tests for `verifyBrokerMirrorBootPosture()` in `apps/web-platform/test/credential-broker/b1-seam.test.ts` (all 4 `(mirror, configured)` combinations + throwing `flagsmithClientConfigured`)
- [x] 2.2 Implement `verifyBrokerMirrorBootPosture()` in `apps/web-platform/server/credential-broker/b1-seam.ts`
- [x] 2.3 Wire `verifyBrokerMirrorBootPosture()` non-blockingly inside `server.listen` in `apps/web-platform/server/index.ts` and sanction `"server/index.ts": "./credential-broker/b1-seam"` in `apps/web-platform/test/credential-broker/dark-boundary.test.ts`
- [x] 2.4 Run `b1-seam.test.ts`, `dark-boundary.test.ts`, and `health-keyword-monitor-contract.test.ts` and verify GREEN

## Phase 3: Sentry `egress-chain-flag-unreadable` Alert & P6-c Runbook Sync (TDD)

- [x] 3.1 Verify `frequency_minutes = 55` is still unused across `apps/web-platform/infra/sentry/*.tf` against `origin/main`
- [x] 3.2 Write failing op-contract test `apps/web-platform/test/sentry-egress-chain-flag-unreadable-alert-op-contract.test.ts` (emitter, empty trigger group, `mirror eq 1` filter, root-wide unique `55`, `alert-reference.json` parity, negative-control mutations)
- [x] 3.3 Add `resource "sentry_alert" "egress_chain_flag_unreadable"` to `apps/web-platform/infra/sentry/issue-alerts.tf` (update header counts `68 -> 69` / `69 -> 70`), add entry to `apps/web-platform/infra/sentry/alert-reference.json`, and update counts in `apps/web-platform/infra/sentry/README.md` (`70` / `68` / `67`)
- [x] 3.4 Update `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md` (5-alert summary + table row for `egress-chain-flag-unreadable` at frequency `55` + `P6-c` copy fix removing `"pull request"`)
- [x] 3.5 Run `sentry-egress-chain-flag-unreadable-alert-op-contract.test.ts`, `sentry-egress-chain-refused-alert-op-contract.test.ts`, and Sentry TF validation / Guard 5 checks

## Phase 4: `flip.sh --org` Doppler Mirror & Read-Back (`D1(i)` + `P6-a` Limb 3, TDD)

- [x] 4.1 Write failing function-extracted shell test suite `plugins/soleur/test/flip-credential-broker-org-mirror.test.sh` (opted-in vs non-opted-in isolation, `FLAGSMITH_ENVIRONMENT_KEY` presence check, pre-PUT mirror ordering on `on`, post-write read-back exit 4 on mismatch, `off` with remaining orgs / `role-prd=true` / unreadable `role-prd` / clean clear to `0`, CLI `--dry-run`)
- [x] 4.2 Implement `ORG_MIRROR_FLAGS`, `is_org_mirror_flag`, `verify_prd_flagsmith_key_present`, post-write read-back in `doppler_mirror`, `compute_org_mirror_value`, and `apply_org_doppler_mirror` in `plugins/soleur/skills/flag-set-role/scripts/flip.sh`
- [x] 4.3 Sync `plugins/soleur/skills/flag-set-role/SKILL.md` with the `ORG_MIRROR_FLAGS` (`credential-broker`) and read-back contract
- [x] 4.4 Run `plugins/soleur/test/flip-credential-broker-org-mirror.test.sh` and `plugins/soleur/test/flip-update-existing-override.test.sh` and verify GREEN

## Phase 5: Verification, Review & Ship

- [x] 5.1 Run `tsc --noEmit`, targeted vitest & shell suites, `c4-count-parity.test.sh`, `lint-guard-contract.py`, `lint-infra-no-human-steps.py`, and `markdownlint-cli2`
- [x] 5.2 Confirm dark posture (`FLAG_CREDENTIAL_BROKER=0`, zero overrides, zero seed rows) and zero Gate A-4 legal edits
- [x] 5.3 Run `soleur:review` (including `user-impact-reviewer` per `requires_cpo_signoff: true`), fix findings inline, run `soleur:compound`, and hand off to `soleur:ship` (standing hold: `Operator-authorizes: merging PR-3d1`)
