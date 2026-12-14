# Tasks: CI key custody move, M1 (Ref #12867, Ref #13786)

Plan: `knowledge-base/project/plans/2026-12-13-feat-ci-key-custody-move-plan.md`. Only M1 is built on this branch. Draft PR only.

## 1. Tests first (M1.1)

- [x] 1.1 Write `apps/web-platform/infra/ci-ssh-key-root.test.sh` on the `git-data-root-key.test.sh` skeleton: Guard 1 rows 1–17, Guard 3 fixtures 1–7 plus the three must-PASS plans, harness rows.
- [x] 1.2 Extend `tests/scripts/test-jump-holder-gate.sh`: `KEY_ROOTS`, drift row, declaration row (`.tf` and `.tf.json`), name pin, Guard 2 rows 1–5, `MIN_CASES`.
- [x] 1.3 Run both; record red against the empty tree.

## 2. Root (M1.2)

- [x] 2.1 `main.tf` (partial backend, literal Soleur-account endpoint line, equal to git-data-root-key's, providers), `variables.tf`.
- [x] 2.2 `key.tf` (key, key secret), `access.tf` (project, environment, token with `duration`, own Access policy, token secrets with `.client_id`).
- [x] 2.3 Read the SSH application id with a read-only Cloudflare read; commit it with a UUID precondition.
- [x] 2.4 `.terraform.lock.hcl` via `terraform providers lock` (linux_amd64, parent versions); `validate` on 1.10.5. (The `duration` ForceNew question moved to M3, CTO V3: `providers schema -json` cannot show ForceNew.) (Done by copying the parent lock's exact blocks: `providers lock` resolved the latest versions, not the parent's.)

## 3. Workflow (M1.3)

- [x] 3.1 `.github/workflows/apply-ci-ssh-key-root.yml`: dispatch-only confirm, environment, concurrency, per-step `working-directory`.
- [x] 3.2 Loader, backend-credentials overwrite, `apply-refusals.sh` environment refusal, bucket checks before and after init, explicit `prd_terraform` reads.
- [x] 3.3 Plan, per-element allowlist, gate (separate `source` line), apply with connector guard and bound, publish two lines, shred, ops email.
- [x] 3.4 `actionlint`.

## 4. Registries (M1.4)

- [x] 4.1 `git grep -ln git-data-root-key` sweep as the checklist.
- [x] 4.2 Push-path exclusion, `infra-validation.yml`, orphan list and mirror, census rows (`DTF_OPTIN_EXPECTED`, `G8I_ALLOWED_PRE_RUNS`, G1i-rk analogue, `CENSUS_ROWS`, Python `GUARD4_ROOTS`).
- [x] 4.3 Negated-path pins (two suites), `PROMOTED_FILES`, `PJ_TRIPLES`, parity (`filesSeen`, clean roots), shard and durations rows, CODEOWNERS.

## 5. Docs (M1.5, last)

- [x] 5.1 Shrink test unchanged from main: the root is on the Soleur host, not a member, `CAPS.roots` stays 10 (S1 amended 2026-12-14).
- [x] 5.2 AGENTS rule body (budget measured before and after).
- [x] 5.3 ADR-327 addendum, ADR-320 progress line, C4 edits, runbook lines.

## 6. Verify (M1.6)

- [ ] 6.1 All suites in AC5–AC12; `apply-web-platform-infra.yml` byte size before and after.
- [ ] 6.2 Rebase after #14048 merges (re-add both sides of shared counters); re-run.

## 7. Ship (draft)

- [ ] 7.1 Review (seats get files only), compound, ship to a draft PR with "Ref #12867" and "Ref #13786", the production-change first line, the holds and the Class R Checks. No ready, merge or dispatch without the owner's typed go.
