# Tasks — Credential Broker PR-3d remainder PR 2 (FR-S2 public-pair probe + egress-injector watch routing)

Plan: `knowledge-base/project/plans/2026-12-17-feat-credential-broker-pr3d-remainder-pr2-plan.md`
Decisions: `knowledge-base/project/specs/feat-one-shot-credential-broker-pr3d-remainder-pr2-11637/decision-challenges.md`
Ref #11637, Ref #13946 (item 4). Dark: `FLAG_CREDENTIAL_BROKER` stays 0.

## Phase 0 — Preconditions

- [ ] 0.1 Re-run the read-only checks:
  - [ ] the `fr-s2-probe` environment: reviewers, the `{main}` policy, `prevent_self_review=false`;
  - [ ] the Sentry monitor `scheduled-egress-injector-watch`: exists, check-ins, no open issue;
  - [ ] `mu1-fixture`: public, no fork;
  - [ ] the Doppler `dev_scheduled` names (names only);
  - [ ] whether GitHub smart-HTTP rejects a junk extraheader on public `mu1-fixture` (no secret involved). This decides the `upload_pack` wiring proof.
- [ ] 0.2 File the pre-existing issue: the `kb-drift.tf` comment claims a narrow token, but the branch config inherits all of prd.
- [ ] 0.3 Add #13946 checklist lines (AC-17):
  - [ ] the blocking private pair (CLO L9b, OP-SCOPE-PRIVATE), with its reuse edits;
  - [ ] end of life: retire the secrets, delete the workflow, scripts and suite, restore TR4, keep the fork;
  - [ ] `expires_on: 2027-03-17`.

## Phase 1 — Tests first (RED)

- [ ] 1.1 `plugins/soleur/test/fr-s2-probe.test.sh`. Stub `curl`, `git`, `openssl`, `gh` and `doppler` on PATH. Fixtures are synthesized only, and `assert_fixture_dir` is sourced from `test-helpers.sh`.
  - [ ] 1.1.1 Setup guards: credential_missing, credential_malformed, wrong_app, the xtrace refusal as the first code, and the secrets `unset` after use.
  - [ ] 1.1.2 Fixture drift: each reason enum, with the SHA taken from `commits?path=`.
  - [ ] 1.1.3 Mint: unauthorized, and scope_mismatch (Guard 4 rows 1-5).
  - [ ] 1.1.4 Controls (i)-(iv) plus the (ii-w) wiring proof:
    - [ ] `x-ratelimit-limit` ≠ 60;
    - [ ] the `upload_pack` junk-extraheader auth class;
    - [ ] `wiring=unproven` makes a REST shape inconclusive;
    - [ ] `upload_pack` is reported separately and excluded from the run verdict.
  - [ ] 1.1.5 Success verification and deny handling:
    - [ ] `.sha` mismatch, gzip magic and the git `rev-list`/fetch rc;
    - [ ] the deny allowlist;
    - [ ] anon 403 → inconclusive, and deny→success → inconclusive;
    - [ ] the 3x retry bound.
  - [ ] 1.1.6 Verdict precedence table and exit codes: no_token_delta 0, not_readable 0, token_delta 2, inconclusive 1.
  - [ ] 1.1.7 Real-git fork-only proof: full mirror plus `rev-list --all` against a local `file://` parent. Static pins forbid `--filter` and `cat-file -e` in both scripts.
  - [ ] 1.1.8 Revoke via `scripts/fr-s2-probe.sh revoke`: ok, skipped, and failed with `expires_at`.
  - [ ] 1.1.9 Guard 3:
    - [ ] the canary token and PEM are absent from all output, with a scenario-count floor;
    - [ ] the static echo/printf vocabulary scan covers BOTH scripts and the workflow;
    - [ ] the mask-first order assertion (AC-5).
  - [ ] 1.1.10 Bootstrap:
    - [ ] a re-run matched by prefix plus nonce pattern makes zero mutating calls;
    - [ ] relay validates before writing, with no `gh secret set` on an empty value;
    - [ ] relay passes no secret on argv and lists exactly 3 names;
    - [ ] retire never deletes a repo;
    - [ ] foreign_fork_exists, name_taken and unexpected_file;
    - [ ] the commit author and committer are the constant;
    - [ ] it refuses under xtrace (first code) and on a non-User `gh` session.
  - [ ] 1.1.11 Structural pins on `fr-s2-probe.yml`:
    - [ ] `on` = `{workflow_dispatch}` with no inputs;
    - [ ] top-level `permissions: {}`, job `{contents: read}`;
    - [ ] no artifact or cache steps;
    - [ ] the last step is the always() `revoke`;
    - [ ] the banned tokens are absent (iron/proxy, `actions/sentry-heartbeat`, `api.resend.com`, `notify-ops-email`).
  - [ ] 1.1.12 Guard 2 thin pin: the `FR_S2_*` names appear in no other file under `.github/`.
  - [ ] 1.1.13 The bash TR4 block moved here from `scheduled-egress-injector-watch.test.sh`: always-YAML, case-insensitive, templated-env offender, PyYAML `True` key, `> 20` floor, and Guard 1 mutation rows 1-9.
- [ ] 1.2 Rewrite TR4 in `plugins/soleur/test/terraform-target-parity.test.ts` in place under one `test(`:
  - [ ] the YAML pass always runs, with raw hits ⊆ YAML hits;
  - [ ] matching is case-insensitive;
  - [ ] a `${{`-templated environment is an offender;
  - [ ] the `on` list is normalized and checked with `toEqual(["workflow_dispatch"])`;
  - [ ] the binder set is `["fr-s2-probe.yml:probe"]`;
  - [ ] `> 20` workflows are scanned;
  - [ ] `TEST_FLOOR` stays 600, and a `//` ledger line is added.
- [ ] 1.3 Remove the bash TR4 block from `plugins/soleur/test/scheduled-egress-injector-watch.test.sh`. Deepen verified that `guard-vacuity-floor.test.sh` does not pin this suite, so no floor edit is needed.
- [ ] 1.5 Security pins (deepen) in `fr-s2-probe.test.sh`:
  - [ ] `openssl rsa -check -noout`, with a real-`openssl` canary on a synthesized key;
  - [ ] every `::add-mask::` comes from a top-level `printf`, never inside `$(...)` or a pipe;
  - [ ] no `${{` inside any `run:`;
  - [ ] the revoke step's `env:` names no `secrets.*`;
  - [ ] no short `-L`/`-v` flags;
  - [ ] `RUNNER_DEBUG=1` → exit 78;
  - [ ] `FR_S2_JOB_TOKEN`, `GH_TOKEN` and `GITHUB_TOKEN` are unset before mint;
  - [ ] the token leg's `x-ratelimit-limit` equals the minted token's `/rate_limit` value, and the anon leg's is exactly 60;
  - [ ] the anon git leg has `GIT_CONFIG_COUNT` unset;
  - [ ] `http.followRedirects=false`;
  - [ ] the token file is written atomically;
  - [ ] the measurement deadline stops new legs and reports them inconclusive.
- [ ] 1.4 Invert `it("is unrouted until its first apply …")` in `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts` to routed:
  - [ ] extract the `monitor_ids` and unrouted-map blocks, and assert both are non-empty;
  - [ ] assert exactly one `sentry_cron_monitor.scheduled_egress_injector_watch.id,` line;
  - [ ] assert no unrouted entry;
  - [ ] update the describe header.

## Phase 2 — Implementation (GREEN)

- [ ] 2.1 `scripts/fr-s2-fixture-bootstrap.sh`:
  - [ ] subcommands fork, relay, retire and all;
  - [ ] one constants block, including `Jikigai FR-S2 fixture <noreply@soleur.ai>`;
  - [ ] the header names both uses of `mu1-fixture`.
- [ ] 2.2 `scripts/fr-s2-probe.sh`:
  - [ ] subcommands `measure` and `revoke`;
  - [ ] one constants block;
  - [ ] the xtrace refusal first, then `source scripts/lib/bearer-curl.sh`;
  - [ ] step env plus `unset`;
  - [ ] hermetic git;
  - [ ] the token in a 0600 `RUNNER_TEMP` file;
  - [ ] no iron/proxy token.
- [ ] 2.3 `.github/workflows/fr-s2-probe.yml` (plan A3):
  - [ ] pinned checkout with `persist-credentials: false`;
  - [ ] an always() step running `scripts/fr-s2-probe.sh revoke`;
  - [ ] a header with the debug-rerun warning;
  - [ ] measure step `timeout-minutes: 7` with `FR_S2_JOB_TOKEN: ${{ github.token }}` in step `env:`; revoke step `timeout-minutes: 2`.
- [ ] 2.4 Run `bash scripts/lint-workflows.sh`, `shellcheck` on both scripts, and `python3 scripts/lint-shell-trace-credential-refusal.py`.
- [ ] 2.5 After 1.1.10 and 2.1 are green and committed, ask for the operator's typed go naming `scripts/fr-s2-fixture-bootstrap.sh all` (OP-GO-BOOTSTRAP).
  - [ ] With a go: run it and record the `FR_S2_BOOTSTRAP` lines in the PR body.
  - [ ] Without one: add the `- Hold:` line, and at ship file an `action-required` tracking issue linked from #13946.

## Phase 3 — Sentry routing

- [ ] 3.1 `cron-monitor-alerts.tf`:
  - [ ] remove the unrouted entry and its comment;
  - [ ] insert `sentry_cron_monitor.scheduled_egress_injector_watch.id` in sorted position;
  - [ ] add nothing else (AC-18).
- [ ] 3.2 `cron-monitors.tf`: update the ROUTING comment.
- [ ] 3.3 Derive `alert-reference.json` locally (projection jq plus the detector id from a read-only Sentry API call). Confirm `plan_pr` is green on the FINAL head; fall back to the artifact byte-exact.
- [ ] 3.4 Before marking ready, read via the Sentry API that the first scheduled check-in (2026-12-18 06:17 UTC) is `ok`.
  - [ ] If it is not, fix the watcher, waiting at most 2 more cycles.
  - [ ] If it is still not ok, revert the routing to unrouted and file a follow-up issue.
- [ ] 3.5 Just before merge: re-read for an open Sentry issue on the monitor, and resolve it via the API if present.

## Phase 4 — Ledgers and records

- [ ] 4.1 `scripts/workflow-consumer-census.tsv`: add the new suite's row and update line 43's reason text. Run `scripts/workflow-consumer-suites.sh --census-check`.
- [ ] 4.2 Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (`suite-durations.tsv`, `suite-shard-legs.tsv`).
- [ ] 4.3 Add an `S4_SCRIPT_MANIFEST` row for `scripts/fr-s2-probe.sh` in `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh`. Confirm the S3 workflow population is unchanged.
- [ ] 4.4 Run `bash scripts/lint-orphan-test-suites.sh`. If the census reports UNCLASSIFIED, add the `AFFECTED_*_PATHS` declaration.
- [ ] 4.5 Add the Superseded marker (CLO L9a) after the L9 table in the archived PR-3b2 `decision-challenges.md`. Do not touch `knowledge-base/legal/**`.

## Phase 5 — Verification

- [ ] 5.1 `bun test plugins/soleur/test/terraform-target-parity.test.ts`
- [ ] 5.2 `bash plugins/soleur/test/scheduled-egress-injector-watch.test.sh`; `bash plugins/soleur/test/fr-s2-probe.test.sh`; the argv-bearer-sweep suite (`tests/scripts/argv-bearer-sweep/`).
- [ ] 5.3 Run vitest in `apps/web-platform` on:
  - [ ] `sentry-monitor-iac-parity.test.ts`
  - [ ] `sentry-cron-monitor-routing-parity.test.ts`
  - [ ] `function-registry-count.test.ts`
  - [ ] `test/infra/iron-proxy-image-pin.test.ts`
- [ ] 5.4 `bash plugins/soleur/test/c4-count-parity.test.sh`; the `sentry-monitors-audit.sh` self-check.
- [ ] 5.5 AC-11 trigger-path diff check, and an empty `.tf` diff outside `infra/sentry/` (AC-3). Read Doppler `FLAG_CREDENTIAL_BROKER=0` (dev, prd).
- [ ] 5.6 CI on the pushed head: the required `test` check, and `plan_pr` green.
- [ ] 5.7 HOLD-MERGE: get the operator's go for the merge (it fires `apply-sentry-infra` and `apply-web-platform-infra`, and edits `.github/workflows/**`).

## Phase 6 — Post-merge (agent)

- [ ] 6.1 Read that the `apply-sentry-infra` push run succeeded and the live `cron-monitor-failure` binds the detector (AC-16). Read that the `apply-web-platform-infra` push run is green with no changes. If either failed, open a fix-forward PR.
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
