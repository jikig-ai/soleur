# Tasks — feat-one-shot-13634-doppler-no-fallback

Plan: `knowledge-base/project/plans/2026-12-17-fix-doppler-no-fallback-host-cloud-init-plan.md` (#13634).
Never edit `cloud-init-registry.yml` or any path in `registry-host-replace-dispatch.yml`'s push paths. Never dispatch a host replace, the rung-2 rehearsal, any keyward command, terraform or doppler against real configs.

## Phase 1 — Setup and baselines

- [x] 1.1 Rebase on `origin/main`; record baselines: `git-data-userdata-budget.sh --min-headroom 512`, `inngest-userdata-budget.sh`, and `plugins/soleur/test/cloud-init-user-data-size.test.ts` on the merge-base (file separately if already red).
- [x] 1.2 Re-run the pin sweep: `git grep -nE 'soleur-inngest --config (prd|\$\{inngest_doppler_config\})' -- '*.test.*'` and `git grep -nF 'doppler run --project soleur --config' -- '*.test.*'`; add any new pin to the edit list.
- [x] 1.3 Confirm #14171's O3 checkbox is still unchecked.

## Phase 2 — Guard first (failing tests before the fix)

- [x] 2.1 Create `apps/web-platform/infra/doppler-no-fallback.test.sh` (copied matcher, ADR-177 §A3): `enumerate_files()` over `git ls-files` with ADMITTED / EXCLUDED extension lists and an unclassified-extension FINDING; `logical_lines()` (drop comments, then join, `$$` un-escape on templatefile inputs only); `doppler_invocations()` (every match, global flags, `run` and `secrets download`, variable spellings fail closed, prefix ends at `--` / `--command` / first non-flag token, `--no-fallback=false` rejected).
- [x] 2.2 Ack table keyed by stable site id + separately checked content anchor + issue number; cardinality + identity pins; STALE-ACK on not-found or now-compliant; FINDING text with both remedies; "how to fix a red" header.
- [x] 2.3 Guard 2: git-data exact bound `{GIT_DATA_LUKS_KEY}` on both calls and the read-set check against `git-data*.tf` `doppler_secret` names (optional set: `BETTERSTACK_LOGS_TOKEN`).
- [x] 2.4 Mutation harness: Guard 1 rows 1-19, H1-H6, Guard 2 rows 1-4; reason-specific `expect_red`; floors (≈half the measured value) on the real-tree scan only, reported directly (not through `fail()`); instrument self-test; `--census` mode.
- [x] 2.5 Confirm the suite is RED on the current tree for the 5 git-data/inngest calls and the inngest redactor.

## Phase 3 — Core implementation

- [x] 3.1 `cloud-init-git-data.yml`: insert `--only-secrets GIT_DATA_LUKS_KEY --no-fallback` after `--config ${doppler_config_name}` on the `<<'LUKSEOF'` call and the `git-data-bootstrap.sh` runcmd call.
- [x] 3.2 `cloud-init-inngest.yml`: `--no-fallback` on the `<<'CHKEOF'` self-check and the config-refresh ExecStart; `--only-secrets INNGEST_REDIS_LUKS_KEY,INNGEST_LUKS_ACTIVE_VOLUME_ID --no-exit-on-missing-only-secrets --no-fallback` on `<<'LUKSEOF'`; `--no-fallback` on the `inngest-redact.sh` `doppler secrets download`.
- [x] 3.3 Update pins: `inngest-redis-luks.test.sh` (T1.16m literal, awk start re-anchored on `-- bash -s <<'LUKSEOF'`, fatal empty-key check presence assertion), `inngest-redis-luks-loopback.test.sh` (awk start), `cloud-init-inngest-provision-unit.test.sh` (`ISO_OPEN` + `rep_line` replacement). Build heredoc needles without a literal `<<'TAG'` opener.
- [x] 3.4 Pointer comment in `doppler-injection-bound.test.sh` decision 3.
- [x] 3.5 `suite-durations.tsv` measured row; regenerate `suite-shard-legs.tsv` with `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`.
- [x] 3.6 `scripts/encryption-posture-ledger.json`: four rows (`does_not_defend` / `evidence` / `reevaluate_when` only; `live_verification` unchanged); inngest row discloses `/etc/default/inngest-luks` (#8620) and the image-staged follow-up.
- [x] 3.7 `knowledge-base/legal/article-30-register.md`: insert the CLO marker verbatim (find by text), `<N>` = this PR.
- [x] 3.8 Conditional `cloud-init-user-data-size.test.ts` rebaseline from the CI failure line only, including the `INNGEST_GZIP_BUDGET` literal pin.

## Phase 4 — Testing

- [x] 4.1 `bash apps/web-platform/infra/doppler-no-fallback.test.sh` green; `--census` prints `findings=0` in < 15 s; ack total pinned to the measured value (≈36 expected; investigate a large deviation).
- [x] 4.2 Budgets: git-data `--min-headroom 512` (≈548 B expected), inngest >= 384 B.
- [x] 4.3 Affected suites (plan AC list), incl. `doppler-injection-bound.test.sh` (26 s recorded / 71 s under load), `scripts/guard-vacuity-floor.test.sh`, `bash scripts/lint-orphan-test-suites.sh`, `python3 scripts/lint-encryption-posture.py`, `web-hosts-generic.test.sh`.
- [x] 4.3b Fake-API probe of the sha256-verified Doppler 3.75.3 binary (CTO 2026-12-18; plan AC): local HTTPS stub, dummy token, scratch config dir; arms run/secrets-download with and without `--no-fallback`, and `--only-secrets` missing-name exit codes with and without `--no-exit-on-missing-only-secrets`. Never contacts Doppler; record results in the PR body or `unverified - other: <reason>`.
- [x] 4.4 Dispatcher-path intersection with the diff is empty; CI's required `test` check on the pushed head.

## Phase 5 — Issues (no production effect)

- [x] 5.1 File follow-up 1 (registry; `Operator-authorizes:`, skip label, hold-in-plan instruction, per-site table, names-only check), follow-up 2 (inngest image-staged + one replace), follow-up 3 (git-data fallback-absent probe, milestoned).
- [x] 5.2 Add the #7775 body checklist item (12 ack keys); post the #14171 sequencing comment.
- [x] 5.3 PR body: merge-triggered workflow table first, `Closes #13634`, follow-ups; re-measure git-data budget on the enqueued head. Measured 2026-12-18 on 505cd4c5aa: stored 32240 B, headroom 528 B (floor 512).
