# Tasks: native Cloudflare /rotate mode for the deploy Access service token

Plan: `knowledge-base/project/plans/2026-12-08-feat-cf-access-deploy-token-native-rotate-plan.md`
Ref #9294 (do not close). Draft PR #13756. Merge order: PR-0, then #13751, then this PR, by 2026-12-12.

## Phase 0: PR-0 (sibling branch, baseline/ADR-only, merges first)

- 0.1 Create a worktree off `origin/main` for the re-date PR (touch ONLY `tests/scripts/trio-baseline.tsv` and ADR-241)
- 0.2 Change the four `cf-access-deploy-token-mint` tier-a expiries from `2026-12-15` to `2027-01-31`
- 0.3 Add the ADR-241 Amendment-log bullet, a short dated entry, and exactly one `Re-date: 2027-01-31 ... Ruled by CTO agent, 2026-12-08.` line
- 0.4 Run `bash tests/scripts/test-trio-baseline-census.sh` green; confirm the diff is exactly those two files; open the PR; merge before 2026-12-15

## Phase 1: Tests first (this PR)

- 1.1 Create `apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh` from the WIP's intent (PATH stubs, synthetic credentials, refused-log asserted empty, `MIN_CASES` floor outside the helpers, instrument self-test)
- 1.2 Rename the two doppler stub-log literals to `printf 'dp %s\n'` and keep the doppler argv assertions
- 1.3 Add the single Guard 1 parity row (membership via `deploy_policy_committed_ids`; zero parsed fails) and its two design rows plus the harness rows
- 1.4 Add rows: rotate reader refuses when both `CF_API_TOKEN_ACCESS_ROTATE` and `_NEXT` exist; the hazard banner prints in dry run and apply; `--rotate-secret` without `--expires-at` exits 2; fix the mislabelled "--expires-after" row text
- 1.4b Add boundary rows (+30 min, +31 d, exact +1 h / +30 d), name-mismatch rows (GET and rotate response), per-case recovery-text rows, round-trip date row, exact `names=CF_ACCESS_CLIENT_SECRET` assertion; set `MIN_CASES` to the exact case count; relabel `badexp` as a repeated-flag row
- 1.4c Guard 1 has six mutation rows (digit change, decoy comment in the script, no constant in the script, two declaration lines, wrong-first-then-near-miss, zero ids parsed)
- 1.4d Deepen-plan suite design: pinned `date` wrapper and boundary rows at 3599/3600/2592000/2592001 s; exact two-holder stub allowlist and `writes.log` assertions; recording `jq` shim; signal rows (INT/TERM/HUP, negative control, trap-deletion mutant); per-row Guard 1 messages and landing proofs; instrument controls; runbook-recipe extraction row; first-mint delta rows; run under the CI bash, `env -i` and SIGPIPE-ignored
- 1.5 Run the suite RED against the unmodified script and record the evidence for the PR body

## Phase 2: Script

- 2.1 Hand-apply the rotate hunks to `apps/web-platform/infra/scripts/cf-access-deploy-token-mint.sh` (header, constants, `parse_args`, `validate_expiry`, `read_rotate_token`, `read_pair`, `read_current_pair`, `check_rotate_target`, `rotate_service_token`, `write_all`, `main`)
- 2.2 Reword the expiry comment (1h to 30d is script policy mirroring the dashboard, not a Cloudflare API limit)
- 2.2b Hardening: `trap '' INT TERM HUP` after a successful POST; post-POST refusals say a rotation may have occurred; per-case recovery text in `write_all`; round-trip expiry check and `missing-gnu-date` refusal; client id reaches jq via `$ENV`
- 2.2c Deepen-plan hardening: arm `trap '' INT TERM HUP QUIT` BEFORE the POST; `timeout -s KILL 60` on Doppler calls; apply-mode write probe on both holders before the POST (writes 2 to 4); cause-keyed recovery text; post-POST secret validated only as non-empty single-line; here-strings to `printf | jq`
- 2.3 Add the one-line one-previous-secret hazard banner (dry run and apply)
- 2.4 Keep first-mint behaviour unchanged except the `token-exists` message; run the existing mint suite (35 rows) and the new suite green; shellcheck shows no new finding beyond the two SC2100 that pre-exist

## Phase 3: tunnel.tf comment

- 3.1 Hand-apply the comment-only hunk; leave the `deploy_service_token_ids = [...]` line (tunnel.tf:195) untouched; no new comment line starts with that token
- 3.2 Run `terraform fmt -check` and `bash tests/scripts/test-deploy-access-token-forget.sh`

## Phase 4: Runbook

- 4.1 Hand-apply the three runbook hunks onto main's version (keep the `#names-only-absence-check-13587` and `#leak-response-follow-through-exit-5` anchors)
- 4.2 Add the one-previous-secret hazard, both partial-write recoveries, the leaked-token fallback (link to the id-swap section, written once), the expiry-policy wording, and "merging does not rotate"
- 4.2b Add the safe-staging paragraph for `CF_API_TOKEN_ACCESS_ROTATE` (2 h expiry, IP restriction, no-argv staging, verifiable revoke) and the pinned no-print copy recipe (`pipefail`, empty guard, discarded setter output, digest compare)
- 4.3 Run markdownlint on the runbook

## Phase 5: Registrations

- 5.1 `.claude/hooks/grep-q-pipe-guard.test.sh`: add the `cf-access-deploy-token-rotate.test.sh | doppler | drains | 1 | secrets set` row; bump `PJ_TRIPLES` 436 to 437; verify on a COMMITTED tree
- 5.2 `apps/web-platform/infra/suite-durations.tsv` and `suite-shard-legs.tsv`: one row each (floor 4000; leg from the `regenerate-shard-manifest.py --group infra --incremental` dry run); keep main's `# generated-at=` header
- 5.3 Do not edit `tests/scripts/trio-baseline.tsv` or ADR-241 in this PR

## Phase 6: Verification on a committed tree

- 6.1 Census, pipe-guard, `fixture-relative-assert`, `test-affected-kb-consumers`, the S4 argv-bearer sweep, `guard-vacuity-floor`, `test-all-weight-drift`
- 6.2 Execute the revert recipe once in a scratch detached worktree (Rollback section) and record the result
- 6.2b Deterministic no-op proof before merge: `deploy_policy_committed_ids` output identical for branch and main `tunnel.tf`; non-comment diff empty
- 6.2c File the tracking issue for the 2027-01-31 expiry exit (milestoned) before PR-0 merges
- 6.3 Run the plan's literal probe command once and confirm it prints `action=rotate-secret`
- 6.4 PR body: first line "Does merging THIS alone mutate production? No: a no-op apply", `Ref #9294`, the Operator Hold, the PR-0 link

## Post-merge

- 7.1 Read the merge-triggered `apply-web-platform-infra.yml` plan step: deploy-policy counters 0, no `[ack-deploy-policy]`
- 7.2 Hold: Operator-authorizes: run the rotation (out of scope, separate operator go)
