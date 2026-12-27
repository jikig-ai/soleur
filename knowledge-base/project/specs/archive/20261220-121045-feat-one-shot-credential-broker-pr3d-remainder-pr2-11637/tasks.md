# Tasks — Credential Broker PR-3d remainder PR 2 (FR-S2 public-pair probe; watch routing reverted to #14436)

Plan: `knowledge-base/project/plans/archive/20261220-121045-2026-12-17-feat-credential-broker-pr3d-remainder-pr2-plan.md`
Decisions: `knowledge-base/project/specs/archive/20261220-121045-feat-one-shot-credential-broker-pr3d-remainder-pr2-11637/decision-challenges.md`
Ref #11637, Ref #13946 (item 4). Dark: `FLAG_CREDENTIAL_BROKER` stays 0.

> **Amended 2026-12-20 (SHIP-AC8-R2):** the Sentry routing tasks (1.4, 3.1 to 3.3) were done and then reverted in `21bfdd73f9`; the routing moves to #14436. The branch leaves the four `apps/web-platform` Sentry files identical to main.

## Phase 0 — Preconditions

- [ ] 0.1 Re-run the read-only checks:
  - [x] the `fr-s2-probe` environment: reviewers, the `{main}` policy, `prevent_self_review=false`;
  - [ ] the Sentry monitor `scheduled-egress-injector-watch`: exists, check-ins, no open issue;
  - [x] `mu1-fixture`: public, no fork;
  - [ ] the Doppler `dev_scheduled` names (names only);
  - [ ] whether GitHub smart-HTTP rejects a junk extraheader on public `mu1-fixture` (no secret involved). This decides the `upload_pack` wiring proof.
- [x] 0.2 File the pre-existing issue: the `kb-drift.tf` comment claims a narrow token, but the branch config inherits all of prd. (Done: evidence added to existing audit #6167, which already tracks prd_kb_drift_walker inheritance; no duplicate filed.)
- [x] 0.3 Add #13946 checklist lines (AC-17):
  - [x] the blocking private pair (CLO L9b, OP-SCOPE-PRIVATE), with its reuse edits;
  - [x] end of life: retire the secrets, delete the workflow, scripts and suite, restore TR4, keep the fork;
  - [x] `expires_on: 2027-03-17`.

## Phase 1 — Tests first (RED)

- [x] 1.1 `plugins/soleur/test/fr-s2-probe.test.sh`. Stub `curl`, `git`, `openssl`, `gh` and `doppler` on PATH. Fixtures are synthesized only, and `assert_fixture_dir` is sourced from `test-helpers.sh`.
  - [x] 1.1.1 Setup guards: credential_missing, credential_malformed, wrong_app, the xtrace refusal as the first code, and the secrets `unset` after use.
  - [x] 1.1.2 Fixture drift: each reason enum, with the SHA taken from `commits?path=`.
  - [x] 1.1.3 Mint: unauthorized, and scope_mismatch (Guard 4 rows 1-5).
  - [x] 1.1.4 Controls (i)-(iv) plus the (ii-w) wiring proof:
    - [x] `x-ratelimit-limit` ≠ 60;
    - [x] the `upload_pack` junk-extraheader auth class;
    - [x] `wiring=unproven` makes a REST shape inconclusive;
    - [x] `upload_pack` is reported separately and excluded from the run verdict.
  - [x] 1.1.5 Success verification and deny handling:
    - [x] `.sha` mismatch, gzip magic and the git `rev-list`/fetch rc;
    - [x] the deny allowlist;
    - [x] anon 403 → inconclusive, and deny→success → inconclusive;
    - [x] the 3x retry bound.
  - [x] 1.1.6 Verdict precedence table and exit codes: no_token_delta 0, not_readable 0, token_delta 2, inconclusive 1.
  - [x] 1.1.7 Real-git fork-only proof: full mirror plus `rev-list --all` against a local `file://` parent. Static pins forbid `--filter` and `cat-file -e` in both scripts.
  - [x] 1.1.8 Revoke via `scripts/fr-s2-probe.sh revoke`: ok, skipped, and failed with `expires_at`.
  - [x] 1.1.9 Guard 3:
    - [x] the canary token and PEM are absent from all output, with a scenario-count floor;
    - [x] the static echo/printf vocabulary scan covers BOTH scripts and the workflow;
    - [x] the mask-first order assertion (AC-5).
  - [x] 1.1.10 Bootstrap:
    - [x] a re-run matched by prefix plus nonce pattern makes zero mutating calls;
    - [x] relay validates before writing, with no `gh secret set` on an empty value;
    - [x] relay passes no secret on argv and lists exactly 3 names;
    - [x] retire never deletes a repo;
    - [x] foreign_fork_exists, name_taken and unexpected_file;
    - [x] the commit author and committer are the constant;
    - [x] it refuses under xtrace (first code) and on a non-User `gh` session.
  - [x] 1.1.11 Structural pins on `fr-s2-probe.yml`:
    - [x] `on` = `{workflow_dispatch}` with no inputs;
    - [x] top-level `permissions: {}`, job `{contents: read}`;
    - [x] no artifact or cache steps;
    - [x] the last step is the always() `revoke`;
    - [x] the banned tokens are absent (iron/proxy, `actions/sentry-heartbeat`, `api.resend.com`, `notify-ops-email`).
  - [x] 1.1.12 Guard 2 thin pin: the `FR_S2_*` names appear in no other file under `.github/`.
  - [x] 1.1.13 The bash TR4 block moved here from `scheduled-egress-injector-watch.test.sh`: always-YAML, case-insensitive, templated-env offender, PyYAML `True` key, `> 20` floor, and Guard 1 mutation rows 1-9.
- [x] 1.2 Rewrite TR4 in `plugins/soleur/test/terraform-target-parity.test.ts` in place under one `test(`:
  - [x] the YAML pass always runs, with raw hits ⊆ YAML hits;
  - [x] matching is case-insensitive;
  - [x] a `${{`-templated environment is an offender;
  - [x] the `on` list is normalized and checked with `toEqual(["workflow_dispatch"])`;
  - [x] the binder set is `["fr-s2-probe.yml:probe"]`;
  - [x] `> 20` workflows are scanned;
  - [x] `TEST_FLOOR` stays 600, and a `//` ledger line is added.
- [x] 1.3 Remove the bash TR4 block from `plugins/soleur/test/scheduled-egress-injector-watch.test.sh`. Deepen verified that `guard-vacuity-floor.test.sh` does not pin this suite, so no floor edit is needed.
- [x] 1.5 Security pins (deepen) in `fr-s2-probe.test.sh`:
  - [x] `openssl rsa -check -noout`, with a real-`openssl` canary on a synthesized key;
  - [x] every `::add-mask::` comes from a top-level `printf`, never inside `$(...)` or a pipe;
  - [x] no `${{` inside any `run:`;
  - [x] the revoke step's `env:` names no `secrets.*`;
  - [x] no short `-L`/`-v` flags;
  - [x] `RUNNER_DEBUG=1` → exit 78;
  - [x] `FR_S2_JOB_TOKEN`, `GH_TOKEN` and `GITHUB_TOKEN` are unset before mint;
  - [x] the token leg's `x-ratelimit-limit` equals the minted token's `/rate_limit` value, and the anon leg's is exactly 60;
  - [x] the anon git leg has `GIT_CONFIG_COUNT` unset;
  - [x] `http.followRedirects=false`;
  - [x] the token file is written atomically;
  - [x] the measurement deadline stops new legs and reports them inconclusive.
- [x] 1.4 (reverted in `21bfdd73f9`, SHIP-AC8-R2; moves to #14436) Invert `it("is unrouted until its first apply …")` in `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts` to routed:
  - [x] extract the `monitor_ids` and unrouted-map blocks, and assert both are non-empty;
  - [x] assert exactly one `sentry_cron_monitor.scheduled_egress_injector_watch.id,` line;
  - [x] assert no unrouted entry;
  - [x] update the describe header.

## Phase 2 — Implementation (GREEN)

- [x] 2.1 `scripts/fr-s2-fixture-bootstrap.sh`:
  - [x] subcommands fork, relay, retire and all;
  - [x] one constants block, including `Jikigai FR-S2 fixture <noreply@soleur.ai>`;
  - [x] the header names both uses of `mu1-fixture`.
- [x] 2.2 `scripts/fr-s2-probe.sh`:
  - [x] subcommands `measure` and `revoke`;
  - [x] one constants block;
  - [x] the xtrace refusal first, then `source scripts/lib/bearer-curl.sh`;
  - [x] step env plus `unset`;
  - [x] hermetic git;
  - [x] the token in a 0600 `RUNNER_TEMP` file;
  - [x] no iron/proxy token.
- [x] 2.3 `.github/workflows/fr-s2-probe.yml` (plan A3):
  - [x] pinned checkout with `persist-credentials: false`;
  - [x] an always() step running `scripts/fr-s2-probe.sh revoke`;
  - [x] a header with the debug-rerun warning;
  - [x] measure step `timeout-minutes: 7` with `FR_S2_JOB_TOKEN: ${{ github.token }}` in step `env:`; revoke step `timeout-minutes: 2`.
- [x] 2.4 Run `bash scripts/lint-workflows.sh`, `shellcheck` on both scripts, and `python3 scripts/lint-shell-trace-credential-refusal.py`.
- [ ] 2.5 After 1.1.10 and 2.1 are green and committed, ask for the operator's typed go naming `scripts/fr-s2-fixture-bootstrap.sh all` (OP-GO-BOOTSTRAP).
  - [ ] With a go: run it and record the `FR_S2_BOOTSTRAP` lines in the PR body.
  - [ ] Without one: add the `- Hold:` line, and at ship file an `action-required` tracking issue linked from #13946.

## Phase 3 — Sentry routing

- [x] 3.1 (reverted in `21bfdd73f9`, SHIP-AC8-R2; moves to #14436) `cron-monitor-alerts.tf`:
  - [x] remove the unrouted entry and its comment;
  - [x] insert `sentry_cron_monitor.scheduled_egress_injector_watch.id` in sorted position;
  - [x] add nothing else (AC-18).
- [x] 3.2 (reverted in `21bfdd73f9`) `cron-monitors.tf`: update the ROUTING comment.
- [x] 3.3 (reverted in `21bfdd73f9`) Derive `alert-reference.json` locally (projection jq plus the detector id from a read-only Sentry API call). Confirm `plan_pr` is green on the FINAL head; fall back to the artifact byte-exact.
- [x] 3.4 Before marking ready, read via the Sentry API that the first scheduled check-in (2026-12-18 06:17 UTC) is `ok`. Read: both allowed cycles were `error` on true findings (2026-12-18T12:46Z, 2026-12-19T12:09Z).
  - [x] If it is not, fix the watcher, waiting at most 2 more cycles. Not needed: the watcher is correct (SHIP-AC8-R2).
  - [x] If it is still not ok, revert the routing to unrouted and file a follow-up issue. Done: `21bfdd73f9`, follow-up #14436.
- [x] 3.5 Just before merge: re-read for an open Sentry issue on the monitor, and resolve it via the API if present. N/A after the revert: the monitor is unrouted, so an open issue pages no one; #14436 owns it.

## Phase 4 — Ledgers and records

- [x] 4.1 `scripts/workflow-consumer-census.tsv`: add the new suite's row and update line 43's reason text. Run `scripts/workflow-consumer-suites.sh --census-check`.
- [x] 4.2 Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (`suite-durations.tsv`, `suite-shard-legs.tsv`).
- [x] 4.3 Add an `S4_SCRIPT_MANIFEST` row for `scripts/fr-s2-probe.sh` in `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh`. Confirm the S3 workflow population is unchanged.
- [x] 4.4 Run `bash scripts/lint-orphan-test-suites.sh`. If the census reports UNCLASSIFIED, add the `AFFECTED_*_PATHS` declaration.
- [x] 4.5 Add the Superseded marker (CLO L9a) after the L9 table in the archived PR-3b2 `decision-challenges.md`. Do not touch `knowledge-base/legal/**`.

## Phase 5 — Verification

- [x] 5.1 `bun test plugins/soleur/test/terraform-target-parity.test.ts`
- [x] 5.2 `bash plugins/soleur/test/scheduled-egress-injector-watch.test.sh`; `bash plugins/soleur/test/fr-s2-probe.test.sh`; the argv-bearer-sweep suite (`tests/scripts/argv-bearer-sweep/`).
- [x] 5.3 Run vitest in `apps/web-platform` on:
  - [x] `sentry-monitor-iac-parity.test.ts`
  - [x] `sentry-cron-monitor-routing-parity.test.ts`
  - [x] `function-registry-count.test.ts`
  - [x] `test/infra/iron-proxy-image-pin.test.ts`
- [x] 5.4 `bash plugins/soleur/test/c4-count-parity.test.sh`; the `sentry-monitors-audit.sh` self-check.
- [x] 5.5 AC-11 trigger-path diff check, and an empty `.tf` diff outside `infra/sentry/` (AC-3). Read Doppler `FLAG_CREDENTIAL_BROKER=0` (dev, prd).
- [ ] 5.6 CI on the pushed head: the required `test` check, and `plan_pr` green.
- [ ] 5.7 HOLD-MERGE: get the operator's go for the merge (it edits `.github/workflows/**`). Amended 2026-12-20 (SHIP-AC8-R2): after the revert the merge matches neither apply workflow's `on.push.paths` (no `apps/web-platform/infra/` file, no filter-listed `tests/scripts/lib/` file, no apply workflow yml), so it fires neither `apply-sentry-infra` nor `apply-web-platform-infra`.

## Phase 6 — Post-merge (agent)

- [x] 6.1 N/A (amended 2026-12-20, SHIP-AC8-R2): this merge matches neither apply workflow's `on.push.paths` (no `apps/web-platform/infra/` file, no filter-listed `tests/scripts/lib/` file, no apply workflow yml), so no apply run fires and AC-16 is deferred to #14436. Do not open a routing fix-forward PR.
- [ ] 6.2 Class R reads:
  - [ ] the env secrets are exactly the 3 names;
  - [ ] the environment is re-verified: reviewer, `prevent_self_review=false`, `{main}`;
  - [ ] the fork is public, its parent is correct and its author is the constant;
  - [ ] the SHA is absent from the parent mirror;
  - [ ] dedupe: no completed `scope=public_pair` comment, unless it was inconclusive.
- [ ] 6.3 Record the UTC time and run `gh workflow run fr-s2-probe.yml --ref main`. Find the run by `createdAt` (at most 30 × 5 s). Arm a bounded Monitor watch: 24 h, then cancel and re-ask. The operator approves the environment (OP-APPROVE-RUN).
- [ ] 6.4 Apply the outcome branches from plan Phase 6:
  - [ ] inconclusive: re-dispatch at most 2 more times, at least 1 h apart;
  - [ ] fixture_drift: re-run `fork`;
  - [ ] mint=unauthorized: ask for a fresh go before `relay`;
  - [ ] token_delta: block the flag-on item;
  - [ ] revoke=failed: include `expires_at` in the comment and file an issue.
- [ ] 6.5 Post ONE #13946 comment: the outcome lines, run id, date, and "public pair: harness validation; FR-S2 not discharged; private pair outstanding".
