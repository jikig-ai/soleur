# Tasks: Inngest host dispatch pre-destroy interlocks

Plan: `knowledge-base/project/plans/2026-12-08-fix-inngest-host-dispatch-pre-destroy-interlocks-plan.md`

Closes #10544, #13360, #13535, #13663 and #13204 (version half; the zot half is carried by #13758).

## Phase 0 - RED first

The plan's Deepen-Pass Corrections (D1 to D18) override earlier wording; read them before any task below.

- [x] 0.1 Add refusal, must-pass and instrument-fault rows for `image`, `scope`, `names` in `apps/web-platform/infra/inngest-replace-preflight.test.sh` (stubbed `doppler`, `crane`, `curl`); see RED because the script is absent
- [x] 0.2 Add `inngest_replace_identity` rows to `tests/scripts/test-inngest-host-replace-gate.sh` (match, mismatch, no pin, bare-create recovery arm, non-numeric id, two live servers)
- [x] 0.3 Add wiring rows to `plugins/soleur/test/terraform-target-parity.test.ts` (bundle step position, key set, no `if`, env names, permissions; both jobs and `deploy-inngest-image`)
- [x] 0.5 Stubs accept exactly their modelled argv (exit 64 otherwise) and log refusals; add wiring rows for the apply-step `if` removed and the bundle or identity moved after plan or apply (D12, D13)
- [x] 0.4 Add the drift row to `apps/web-platform/test/seo-config-rules.test.ts`

## Phase 1 - pre-destroy bundle

- [x] 1.1 Create `tests/scripts/lib/inngest-replace-preflight.sh` with `scope`, `image`, `names`, `all`; every refusal is `::error::[tag]` before any destroy; CR/LF strip and `[A-Za-z0-9_]` clamp on printed names
- [x] 1.2 `names`: extract the whole `CHKEOF` heredoc body from `cloud-init-inngest.yml` (indentation-tolerant, exactly one pair) and run it against a stub `doppler`
- [x] 1.3 `image`: install crane with the pinned `CRANE_SHA256` literal (guarded by `command -v crane`), read the baked `INNGEST_CLI_VERSION` and compare to `inngest.tf`; print the `mirror_only=true` backfill command for the zot half
- [x] 1.4 `scope --plan tfplan.json`: re-derive the arch from the plan's `after.server_type`; a missing value is `[instrument-fault]` (D10)
- [x] 1.5 Security hardening: `env -i` run of the shape-pinned `CHKEOF` body, per-command token scope, private `DOCKER_CONFIG`, `emit()` helper, downgrade only inside `all` via `INNGEST_PREFLIGHT_REHEARSAL` (D1 to D5, D7)

## Phase 2 - id-pin and rehearsal

- [x] 2.1 Add input `expected_inngest_server_id`; extend `plan_only` and `apply_target` descriptions
- [x] 2.2 Add `inngest_replace_identity` modelled exactly on `bastion_replace_identity` (`^[1-9][0-9]{0,11}$`, `none` only when before is null and live is empty, name plus `labels.role`; D6) and `inngest_replace_rehearsal_report` to `tests/scripts/lib/inngest-host-replace-gate.sh` — deviation: soleur-inngest carries no `role` label, so the check pins the exact name plus `labels.app == "soleur-web-platform"` (inngest-host.tf).
- [x] 2.3 Guard the apply, iid and liveness steps with `if: inputs.plan_only != true`; add `PLAN_ONLY` to the plan step and `Dispatch summary` env
- [x] 2.4 Add `inngest_host_replace` to `PLAN_ONLY_JOBS` in `tests/scripts/test-infra-privileged-tier-census.sh`; edit `inngest-host-replace-preflight.test.sh` for the second flip-read reference

## Phase 3 - shared first-probe gate

- [x] 3.1 Create `tests/scripts/lib/inngest-first-probe-gate.sh <replace|birth>` from the two inline steps (five seams in the plan)
- [x] 3.2 Replace the inline steps in the replace job; add `Post-birth liveness gate` and `timeout-minutes: 40` to `inngest_host`
- [x] 3.3 Re-point `inngest-host-replace-liveness-gate.test.sh` and the B10 rows

## Phase 4 - deploy-inngest-image

- [x] 4.1 Add job `permissions` and the `Scope preflight (#13535)` step before the webhook; pin by a wiring suite

## Phase 5 - disclosure and docs

- [x] 5.1 Amend ledger row 6 in `scripts/encryption-posture-ledger.json`; run `lint-encryption-posture.py`, `web-hosts-generic.test.sh`, `seo-config-rules.test.ts`
- [x] 5.2 Update `inngest-server.md`, `apply-web-platform-infra-job-rationale.md`, ADR-100 addendum
- [x] 5.3 Add the script path to the `CRANE_SHA256` parity loop in `inngest-bootstrap-mirror-only.test.sh`

## Phase 6 - registration and byte budget

- [x] 6.1 `python3 scripts/regenerate-shard-manifest.py --incremental --write` (writes `scripts/suite-shard-legs.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`)
- [x] 6.2 `wc -c` the apply workflow before and after; delta must be at most 0 (ceiling 488,000, counter 485,000)
- [x] 6.3 Run `actionlint`, `shellcheck`, `plugins/soleur/test/c4-count-parity.test.sh`, the tier census; PR body carries the byte delta and no operator checklist
