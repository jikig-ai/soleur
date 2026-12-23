---
title: "feat: Credential Broker PR-3d remainder PR 2 — FR-S2 fork-object read probe (public pair); egress-injector watch Sentry routing reverted to #14436"
type: feat
date: 2026-12-17
slug: feat-credential-broker-pr3d-remainder-pr2
branch: feat-one-shot-credential-broker-pr3d-remainder-pr2-11637
issue: 11637
closes: none
refs: ["#11637", "#13946", "#9842"]
draft_pr: 14350
priority: p1
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# Credential Broker PR-3d remainder PR 2

> **Amended 2026-12-20 (SHIP-AC8-R2): this PR ships the FR-S2 public-pair probe only.** The Sentry routing half (Deliverable B, Guard 5, Phase 3, the Observability block, the routing test scenario and every other passage below that says the watcher is routed or that merging runs `apply-sentry-infra`) was reverted before merge in `21bfdd73f9` and moves to #14436, a blocking pre-flag-on item on #13946. Read those passages as the design #14436 inherits, not as what this PR does. AC-7 and AC-16 are deferred to #14436; AC-8 was resolved by the revert arm.

## Enhancement Summary

**Deepened on:** 2026-12-17. **Sections enhanced:** Proposed Solution (A1-A4, B, C), Implementation Phases 0/3/4/6, Guard Contract (Guards 1-2), Task Design, Acceptance Criteria, Test Scenarios, Dependencies & Risks, Sharp Edges.
**Agents used:**
- plan phase: repo-research-analyst, learnings-researcher, spec-flow-analyzer (×2), CTO (F1-F8, two re-rulings, devex D1-D6), CLO (Q1-Q4), the advisor consult (fable tier), code-simplicity-reviewer, architecture-strategist, typescript-reviewer;
- deepen phase: security-sentinel, best-practices-researcher (GitHub token API docs), a verify-the-negative and attribution pass.

All deepen-plan halts passed: 4.6 User-Brand Impact, 4.7 Observability (the `grep` verb is allowlisted), 4.8 no PAT shapes, 4.10 Encryption Posture, 4.11 `lint-guard-contract.py` green (5 guards), 4.12 Scope Check, 4.13 Task Design.

### Key Improvements

1. **Credential delivery was redesigned twice on measured evidence.** A Doppler branch config inherits its root (measured name counts), and a repo secret is readable by any workflow (CLO). Result: three `fr-s2-probe` environment secrets, relayed by the agent with validation before write. There is no Terraform credential resource and no PEM in state.
2. **The measurement cannot read "safe" when it is actually broken.**
   - Success is proven by content, and deny by a per-shape allowlist.
   - The token-wiring proof requires `x-ratelimit-limit` to equal the minted token's own `/rate_limit` value, so it is immune to the job token's 1000.
   - The fork-only proof uses a full mirror plus `rev-list`, because a partial clone would perform the measured read itself.
   - The verdict precedence has no pass value.
3. **Credential hygiene hardened (security review):**
   - `openssl … -noout`, so the key is never re-encoded to stdout;
   - masks printed at the top level, never inside a subshell;
   - an atomic token file;
   - step timeouts that guarantee the revoke runs;
   - `http.followRedirects=false`;
   - a `RUNNER_DEBUG` refusal.
4. **CI-registry realities surfaced before code:**
   - the TR4 raw-regex `continue` defect, fixed in both copies;
   - the `S4_SCRIPT_MANIFEST` row;
   - S3 left unchanged by moving the revoke into the script;
   - the closed-set grep in `iron-proxy-image-pin.test.ts`;
   - C4 rows C1/C7 matching plain text;
   - `apply-web-platform-infra` also firing on this merge.
5. **Simplified where reviewers agreed:**
   - cut: the `nonce` input, the closed-environment re-exec, the trap revoke, the `/installation/repositories` check, both comment-only edits outside scope, the `prevent_self_review` pin, and the per-spelling secrets census;
   - kept per CTO D5: the four controls and the retry, which the private pair reuses, except that `control i` changes for the private pair (it expects an anonymous fork read to succeed; review ARCH-1).

### New Considerations Discovered

- `jikig-ai` has `members_can_fork_private_repositories=false`. The private pair needs that setting toggled (OP-SCOPE-PRIVATE plus CLO L9b) before it can run.
- Pre-existing: the `kb-drift.tf` comment claims its token is narrow, but the branch config it reads inherits all of prd. Filed in work Phase 0.
- Verified at deepen time:
  - `guard-vacuity-floor.test.sh` does not pin the watcher suite, so no floor edit is needed;
  - the `security` label does not exist (use `type/security`);
  - GitHub documents only the Basic `x-access-token` form for git (Bearer is undocumented), and does not document whether a junk credential is rejected on a public repo (measured in Phase 0.1).

## Overview

Second half of the PR-3d remainder split for epic #11637 (Ref #13946 item 4). Everything stays dark:
`FLAG_CREDENTIAL_BROKER=0` in Doppler `dev`/`prd`, no broker code, no policy widening, no legal or DPIA
trigger. PR-3e (read-surface widening, copywriter C4, DPIA §17 addendum, CLO attestation) stays separate.

Two deliverables:

1. **FR-S2 fork-object read probe, public pair.** A `workflow_dispatch`-only workflow
   (`.github/workflows/fr-s2-probe.yml`) whose single job declares `environment: fr-s2-probe` (created by
   PR 1's apply on 2026-12-17T18:44Z: required reviewer `deruelle`, main-only). It mints a GitHub App
   installation token from the existing least-privilege dev App `soleur-ci-fixture`, scoped to
   `jikig-ai/mu1-fixture` with `contents:read`, and measures whether that token reads objects that exist only
   in the fork `jikig-ai/mu1-fixture-fork` through the parent's path (REST commit, compare, blob, codeload
   archive, git upload-pack `want <sha>`), each with an anonymous control. The fork, its one synthetic
   fork-only commit and the three environment secrets are created by an agent-run, idempotent bootstrap
   script after the operator's typed go. It does this because Terraform cannot fork with the `selected`
   `soleur-infra` App and cannot write environment secrets (the recorded 403).
2. **ADR-031 two-PR routing rule, second half.** Move `scheduled_egress_injector_watch` out of
   `local.cron_monitor_alert_unrouted` into `sentry_alert.cron_monitor_failure.monitor_ids`, regenerate
   `alert-reference.json` from the `plan_pr` artifact, and invert the parity test that pins the unrouted
   state.

**What this PR cannot do, by design.** The public pair checks that the harness, the protected
environment, the credential path and the revoke all work end to end. It cannot discharge FR-S2. In a
public fork network every fork object is already world-readable, so a token read there shows no
token-scope effect. The private-network measurement, or the alternative SHA-reachability fix, stays a
**blocking pre-flag-on item on #13946** (CTO-F3, CLO-Q3).

## Research Reconciliation — Spec vs. Codebase

| Spec / brief claim | Reality (verified 2026-12-17) | Plan response |
|---|---|---|
| "Verify whether the dev-App credential … already exist[s]" | EXISTS: `soleur-ci-fixture` App (id 5314874, installation 171340294, `selected`, `contents:read`+`metadata:read`, installed only on public `jikig-ai/mu1-fixture`); key in Doppler `soleur/dev_scheduled` (`GITHUB_APP_ID`, `GITHUB_APP_PRIVATE_KEY`, `MU1_FIXTURE_INSTALLATION_ID`), reachable today only through the broad `DOPPLER_TOKEN_DEV_SCHEDULED` | Reuse it as the dev App (CTO-F4). Deliver only its three values as `fr-s2-probe` environment secrets (CTO-F5 β) |
| "one named Jikigai test repo + fork" | No dedicated FR-S2 repo and no fork exist; `mu1-fixture` has `forks_count=0`, `allow_forking=true` | Parent = `mu1-fixture` (CTO-F1); fork `mu1-fixture-fork` created by `scripts/fr-s2-fixture-bootstrap.sh fork` (CTO-F2) |
| Spec FR3.2 implies a Terraform-provisioned path for everything | `infra/github` applies run as `soleur-infra` (`selected` installation 166065653); GitHub REST "Create a fork": the App "must be installed on the destination account with access to all repositories" → a TF fork fails and reds `main` | Fork via the agent-run bootstrap from the operator's own `gh` session, not Terraform (mirrors the unmanaged `mu1-fixture`) |
| "dedicated dev-App-only credential" via a narrow Doppler config | Doppler branch configs INHERIT their root (names measured: `prd_kb_drift_walker` 165 vs `prd` 164; `dev_scheduled` 64 vs `dev` 65); the TF App gets 403 on environment secrets (`apps/web-platform/infra/inngest-arm-write-token.tf`) | No Doppler hop and no Terraform credential resources: three `fr-s2-probe` environment secrets relayed over stdin (CTO-F5 β; CLO-Q1 condition) |
| "`environment: fr-s2-probe` … exists" | Confirmed live: `required_reviewers=[deruelle]`, custom branch policy `{main}` | Reference it. Invert the TR4 "zero workflows reference it" guard in both copies (TS + bash) to "exactly one, dispatch-only" |
| "confirm the monitor exists in Sentry before routing it" | Confirmed via Sentry API (read-only): `scheduled-egress-injector-watch` id `30a8b4dd-…`, `status=active`, created 2026-12-17T18:38:02Z, schedule `17 6 * * *`, `environments=[]` (no check-in yet; 0 workflow runs; first scheduled run 2026-12-18 06:17 UTC) | Route in this PR (CTO-F8); a Class R read of the first check-in gates "ready" |
| "keep five-ledger + C4 count parity" | Routing does not change the monitor count; `model.c4`'s `github -> sentry` edge carries no routed/unrouted count; the new workflow posts no heartbeat | No ledger or C4 count moves; prove it with green `c4-count-parity.test.sh`, `function-registry-count.test.ts` and `sentry-monitors-audit.sh` runs |

## Research Insights

**Premise Validation (Phase 0.6).** Checked: #11637 OPEN, #13946 OPEN (item 4 text quoted in
`decision-challenges.md`), PR 1 #14308 MERGED 2026-12-17T18:34:51Z, draft PR #14350 is this branch (the
collision pre-check's only hit for #11637 is #14350 itself; #13946: no hits). `fr-s2-probe` environment
exists and is protected. The `scheduled-egress-injector-watch` Sentry monitor exists (created by
`apply-sentry-infra` on the PR 1 push). Two premises were STALE and changed the design: (1) a Terraform fork
is not possible with the `selected` `soleur-infra` installation; (2) a Doppler branch config is not narrow.
ADR corpus grep: ADR-325 (fix-round-2 amendment item 5 is the accepted risk FR-S2 measures; amendments are
append-only, so no stub is written now), ADR-031 (Sentry as IaC, #8630 two-PR rule), ADR-241 (credential
tiering: the prod `soleur-ai` key must not serve a fixture), ADR-280 (Bearer never on argv), ADR-033 (GHA vs
Inngest override, not needed: dispatch-only, no schedule).

**Property List (Phase 0.6b).**

- P1. A single reviewer-gated, main-only run can measure, for each of the five fork-object read shapes,
  whether a token scoped to the parent returns a fork-only object, and how that compares with an anonymous
  request.
- P2. Only the gated job can read the credential that run uses (CLO L9 / CLO-Q1).
- P3. The token is masked before any use, revoked at the end of every run (`always()`), and never appears
  in public logs or artifacts; only fixed vocabulary lines are printed.
- P4. A drifted fixture (fork deleted, made private, fork-only commit gone or merged, rotated key, empty
  secret, over-broad mint) yields a named fail-closed verdict, never a "no read" result.
- P5. A failed or missed `scheduled-egress-injector-watch` check-in pages the operator by email.
- P6. The recorded outcome cannot be read as "FR-S2 discharged" while only the public pair is measured.

**Cut List (Phase 0.6b).**

- Terraform `github_repository` fork in `infra/github` → P1 → cut: not creatable by `soleur-infra` (`selected`). The bootstrap covers it.
- Doppler config `dev_fr_s2_probe` + `doppler_service_token` + repo secret `DOPPLER_TOKEN_FR_S2_PROBE` → P2 → cut: a branch config inherits its root and a repo secret is readable by every workflow. Environment secrets cover P2.
- Per-merge `-target` pins, `doppler-config-inventory.txt` line, token-drift floor triple 16→17 → cut with the above.
- Driving the real iron-proxy chain → P1 → cut: the chain is dark and B-1 refuses every chain, so it would measure only the refusal (CTO-F6).
- ADR-325 amendment stub → cut: append-only ADR; the amendment lands with the private pair or the fix (CTO-F7).
- Sentry heartbeat on `fr-s2-probe.yml` → P1/P5 → cut: a one-shot dispatch has no cadence to monitor. The agent's armed run watch plus the job's non-zero exit cover it.

**Relevant files (verified paths).**

- `apps/web-platform/infra/fr-s2-probe-environment.tf`: environment + `fr_s2_probe_main` policy; its header still says "PR 2 lands the … probe".
- `plugins/soleur/test/terraform-target-parity.test.ts:5140-5180`: TR4 test "no workflow in PR 1 references environment: fr-s2-probe"; `TEST_FLOOR = 600` at `:198`, ledger comments `:180-197`, self-check `:12424`.
- `plugins/soleur/test/scheduled-egress-injector-watch.test.sh:318-353`: the bash TR4 copy (`TR4_OK` / `FR_S2_LEAK:`; `scanned < 20` floor).
- `apps/web-platform/infra/sentry/cron-monitor-alerts.tf:63-66` (unrouted entry + comment), `:76-102` (`monitor_ids`, sorted; insert between `scheduled_approval_expiry` and `scheduled_git_data_erasure_redrive`).
- `apps/web-platform/infra/sentry/cron-monitors.tf:1022-1024`: the ROUTING prose on the monitor.
- `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts:1000` (describe), `:1052` (the `it("is unrouted until its first apply …")` test to invert).
- `apps/web-platform/test/server/inngest/sentry-cron-monitor-routing-parity.test.ts` (Guard 1: in exactly one of `monitor_ids` / unrouted map; passes once the move is consistent).
- `scripts/sentry-alert-reference-gate.sh:45` (`REGEN_CMD`), `:175` (hint: only `detectorIds` of `cron-monitor-failure` differs); `.github/workflows/apply-sentry-infra.yml:585-616` uploads `sentry-alert-reference-expected-<run-id>`.
- Precedent routing commit `9921efb93d` (PR #11999): edited `cron-monitor-alerts.tf`, `cron-monitors.tf`, `issue-alerts.tf` prose, README prose, `alert-reference.json` from artifact, inverted the tombstone test.
- `scripts/probe-github-app-mint.sh` (RS256 JWT via openssl, PEM to mktemp under umask 077, `\n` expansion, fingerprint), `scripts/lib/bearer-curl.sh` (`bc_curl`, ADR-280; forbids redirect-follow and verbose flags).
- `scripts/egress-injector-watch.sh` + `.github/workflows/scheduled-egress-injector-watch.yml` (PR 1 style: pinned `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1`, `persist-credentials: false`, `ubuntu-24.04`).
- Ledgers: `scripts/workflow-consumer-census.tsv` (a suite that reads `.github/workflows` needs a `census`/`exclude` row; line 43 is the watcher's `exclude`); `scripts/suite-durations.tsv` / `scripts/suite-shard-legs.tsv` (rows via `python3 scripts/regenerate-shard-manifest.py --incremental --write`); `plugins/soleur/test/*.test.sh` is auto-discovered (no `run_suite` line); `scripts/pr-fanout-ledger.txt` only covers PR-fired workflows (no row for a dispatch-only workflow); `scripts/lint-orphan-consumed-workflows.txt` only lists workflows whose text names `.test.sh` (the new workflow must not name one); `scripts/lint-workflows.sh` (actionlint) covers all workflows.
- Doppler names-only evidence: `soleur/dev_scheduled` holds `GITHUB_APP_ID`, `GITHUB_APP_PRIVATE_KEY`, `MU1_FIXTURE_INSTALLATION_ID`, `MU1_FIXTURE_REPO_URL`.
- Non-personal commit identity: `noreply@soleur.ai` is already used as a sender (`.github/actions/notify-ops-email/action.yml:46`, `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts:1037`).

**Institutional learnings applied.**

- `learnings/2026-05-25-app-jwt-inline-mint-for-workflow-gh-api-administration-read.md`: per-line mask for multi-line PEM, `openssl rsa -check` pre-flight, trap cleanup, `iat` backdated 60 s, `exp` ≤ 540 s, b64url `base64 -w 0 | tr '+/' '-_' | tr -d '=\n'`.
- `learnings/2026-03-21-github-actions-heredoc-yaml-and-credential-masking.md`: heredoc/multi-line values are not auto-masked; never echo the PEM.
- `learnings/security-issues/2026-07-23-new-tf-resource-in-target-scoped-apply-root-and-unprotected-env-autocreate.md` and `learnings/2026-07-17-workflow-env-gate-references-unprovisioned-environment-auto-approves.md`: #6780. Resolved, because the environment already exists and is reviewer-gated.
- `learnings/2026-05-20-github-app-installation-grant-vs-manifest-three-plane-drift.md`: a declared permission is not a granted one. That is why the "`environments: write` ⇒ environment secrets writable" premise was rejected.
- `learnings/2026-12-13-the-merge-brought-a-reader-my-census-never-saw-and-ten-seats-missed-the-rows-it-could-not-match.md`: re-run `scripts/workflow-consumer-suites.sh --census-check` after every `origin/main` merge.
- `learnings/workflow-issues/2026-12-17-pr3d-remainder-vector-tag-and-assert-fixture-dir-parity.md`: source `assert_fixture_dir` from `plugins/soleur/test/test-helpers.sh`, never a copy. Never write synthetic advisory IDs beside status words (`lint-cve-safe-status.py`, ADR-322).
- `learnings/2026-12-10-a-census-over-the-server-tree-stayed-red-through-every-review-round-because-no-local-gate-selected-it.md`: `cron-egress-firewall.test.sh` forbids the literal `codeload` under `apps/web-platform/server/`. This PR adds nothing under that tree; the probe lives in `scripts/`.
- No learning exists for `alert-reference.json` regeneration or fork-object reads. The precedent commit `9921efb93d` is the reference.

**External references.** GitHub REST "Create a fork" (<https://docs.github.com/en/rest/repos/forks#create-a-fork>,
fetched 2026-12-17: App-fork restrictions quoted above). Same-org forks are supported (GitHub changelog
2022-06-27). The fork is asynchronous ("You may have to wait a short period of time before you can access
the git objects"), so the bootstrap polls with a bound.

**Side finding (pre-existing, out of scope).** `apps/web-platform/infra/kb-drift.tf` says the
`prd_kb_drift_walker` service token "can only read these two secrets". Measured inheritance makes that
false: the config lists 165 names. Per `wg-when-an-audit-identifies-pre-existing`, the work phase files a
GitHub issue (task 0.3). It is not fixed here.

## Proposed Solution

### Deliverable A — FR-S2 public-pair probe

**A1. `scripts/fr-s2-fixture-bootstrap.sh` (agent-run, typed operator go, idempotent).** Header names both uses of
`mu1-fixture` (MU1 AC-2 nightly clone + FR-S2 parent). Constants: `PARENT=jikig-ai/mu1-fixture`,
`FORK_NAME=mu1-fixture-fork`, `FORK_FILE=fr-s2/fork-only.txt`, `FIXTURE_AUTHOR_NAME="Jikigai FR-S2 fixture"`,
`FIXTURE_AUTHOR_EMAIL=noreply@soleur.ai`, the synthetic file body (fixed text, no personal data), env name
`fr-s2-probe`, secret names `FR_S2_GITHUB_APP_ID`, `FR_S2_MU1_FIXTURE_INSTALLATION_ID`, `FR_S2_GITHUB_APP_PRIVATE_KEY`.
All public-pair specifics (parent, fork name, expected visibility, file path) live in ONE constants block at the top, mirrored by the probe's constants block, so a later private pair starts from those blocks (CTO review D2). There is no private mode now. Amended by CTO 2026-12-18 (review ARCH-1): the constants blocks are not the whole reuse edit. The visibility-bound mechanisms the private-pair PR parameterises are listed once, in the `scripts/fr-s2-probe.sh` header (the bootstrap header carries a copy that the suite holds to it).

Subcommands:

- `fork`:
  - **Check first.** `GET repos/jikig-ai/mu1-fixture/forks`: an existing `jikig-ai` fork under any other name aborts with `FR_S2_BOOTSTRAP fork=foreign_fork_exists`, since GitHub allows one fork per owner. A non-fork repo already named `mu1-fixture-fork` aborts with `name_taken`. If `repos/jikig-ai/mu1-fixture-fork` already shows `fork=true`, `parent.full_name=jikig-ai/mu1-fixture` and `visibility=public`, creation is skipped.
  - **Create.** Otherwise run `gh repo fork jikig-ai/mu1-fixture --org jikig-ai --fork-name mu1-fixture-fork --clone=false`. Poll until `GET repos/jikig-ai/mu1-fixture-fork/git/ref/heads/<default>` returns 200, at most 30 × 2 s. On exhaustion, print `fork=not_ready` and ask for a re-run.
  - **Commit.** If `fr-s2/fork-only.txt` already exists and matches the fixed synthetic prefix plus one `nonce: [0-9a-f]{16}` line (pattern match, because the nonce differs on every bootstrap), skip the commit. If it exists with any other content, fail closed with `fork=unexpected_file` and never overwrite. Otherwise `gh api -X PUT repos/jikig-ai/mu1-fixture-fork/contents/fr-s2/fork-only.txt` with:
    - a base64 body: fixed synthetic text plus a per-bootstrap random nonce line, so the blob SHA cannot collide with any parent blob;
    - `author` and `committer` objects both equal to the constants.

    A 409 is retried once.
  - **Verify.**
    - The commit's author and committer emails equal the constant (CLO-Q4.1).
    - An anonymous FULL `git clone --mirror` of the parent, which includes `refs/pull/*`, does not list the SHA in `git rev-list --all` (no `--filter`, no `cat-file`; see A2 stage 2).
    - No PR exists from the fork.

    Print `FR_S2_BOOTSTRAP fork=created|exists sha_absent_from_parent=true`. The stage never writes to `mu1-fixture`.
- `relay`: for each of the three names, read `doppler secrets get <NAME> -p soleur -c dev_scheduled --plain` into a shell variable (never argv, never echoed). Validate it BEFORE any write: non-empty; the two ids match `^[0-9]+$`; the PEM contains `-----BEGIN`. Then pipe it with the `printf` builtin into `gh secret set FR_S2_<NAME> --env fr-s2-probe --repo jikig-ai/soleur` on stdin. Validation must come first: a direct `doppler | gh` pipe would write an empty or malformed value before any check could run. Finish with `gh secret list --env fr-s2-probe --repo jikig-ai/soleur` showing exactly the three names. Print `FR_S2_BOOTSTRAP relay=ok names=3`.
- `retire`: `gh secret delete <name> --env fr-s2-probe --repo jikig-ai/soleur` for the three names. Idempotent: a missing name is ok. It never touches the fork.
- `all`: `fork` then `relay`.

The xtrace refusal (exit 78, `probe-github-app-mint.sh` pattern) is the script's FIRST executable code (`scripts/lint-shell-trace-credential-refusal.py` Rule A). It refuses to run unless `gh api user --jq .type` is `User` (an operator session, not an App or Actions token) and `doppler me` succeeds. Prints only
fixed `FR_S2_BOOTSTRAP …` lines.

**A2. `scripts/fr-s2-probe.sh` (runs in the gated job).** Inputs: the three `FR_S2_*` env vars from
environment secrets. Stages (each prints only fixed vocabulary):

1. **Setup guards.** The xtrace refusal (exit 78) is the FIRST executable code, before `source scripts/lib/bearer-curl.sh` (Rule A of `scripts/lint-shell-trace-credential-refusal.py`). The three secrets arrive as step-level `env:`. Once the PEM is written to its mktemp file and the ids are copied to locals, the script runs `unset FR_S2_GITHUB_APP_PRIVATE_KEY FR_S2_GITHUB_APP_ID FR_S2_MU1_FIXTURE_INSTALLATION_ID`, so no child `curl` or `git` inherits them. There is no closed-environment re-exec: the workflow defines this environment, and the precedent targets the broad agent environment. Empty/absent secret → `FR_S2 setup=credential_missing` exit 1. PEM without `-----BEGIN`, or failing `openssl rsa -check -noout -in <file> >/dev/null 2>&1` (with the precedent's `openssl pkey -noout` fallback, copied from `scripts/probe-github-app-mint.sh`) → `FR_S2 setup=credential_malformed`, exit 1. `-noout` is load-bearing: without it OpenSSL 3 re-encodes the key to stdout as PKCS#8, and the per-line masks would not match (security review P1). The script refuses to run under `xtrace` or with `RUNNER_DEBUG=1` (exit 78 for both, adjacent to each other).
2. **Fixture checks (read-only).**
   - The fork exists with `fork=true`, `parent.full_name=jikig-ai/mu1-fixture` and `visibility=public`.
   - The fork-only SHA and blob SHA are derived at run time from the fork's `contents/fr-s2/fork-only.txt` and `GET repos/jikig-ai/mu1-fixture-fork/commits?path=fr-s2/fork-only.txt` (the commit that introduced the file, so it is robust to later fork commits). There is no dispatch input for them, and no constant that would need a post-bootstrap commit.
   - The commit author email and committer email both equal `noreply@soleur.ai`.
   - **Fork-only proof (SpecFlow P1-8):** a parent-path API read cannot prove this, because it is the very thing being measured. Instead:
     - make an anonymous FULL `git clone --mirror` of the parent, which includes `refs/pull/*`, in a temp dir, and require the SHA to be absent from `git rev-list --all`. Never use a partial (`--filter`) clone, and never `git cat-file -e`: a partial clone makes the parent a promisor remote, so `cat-file` on a missing object lazily fetches it through the parent's upload-pack. That is the very `upload_pack` read being measured, and it would abort every run as `sha_in_parent` or perform an unlogged measured read (advisor consult, reproduced on git 2.56.1);
     - require `GET repos/jikig-ai/mu1-fixture/pulls?state=all&head=jikig-ai:<fork default branch>` to be empty.

   Any failure → `FR_S2 setup=fixture_drift reason=<fork_missing|fork_private|wrong_parent|file_missing|wrong_author|sha_in_parent|pr_from_fork>` naming `scripts/fr-s2-fixture-bootstrap.sh`, exit 1. Metadata reads use the job token, passed ONLY to the measure step as `FR_S2_JOB_TOKEN: ${{ github.token }}` in step `env:`, so the anonymous rate budget is kept for the measured legs. Before stage 3, the script runs `unset FR_S2_JOB_TOKEN GH_TOKEN GITHUB_TOKEN`, so no measured leg can pick up the job token by mistake. The job token's limit of 1000 would otherwise pass a naive "not 60" wiring check (security review P1).
3. **Mint.** RS256 JWT (openssl, PEM in `mktemp` under `umask 077`, trap cleanup; each PEM body line is `::add-mask::`ed after `\n` expansion; the JWT is `::add-mask::`ed as soon as it is built, because for about 9 minutes it can mint unrestricted installation tokens). Before minting, `GET /app` with the JWT must return `.slug == "soleur-ci-fixture"`, else `FR_S2 mint=wrong_app` and exit 1. `FR_S2_GITHUB_APP_ID` and `FR_S2_MU1_FIXTURE_INSTALLATION_ID` must match `^[0-9]+$`, else `credential_malformed`. `POST /app/installations/<id>/access_tokens` with body `{"repositories":["mu1-fixture"],"permissions":{"contents":"read"}}`, Bearer via `bc_curl` stdin config. On 401 → `FR_S2 mint=unauthorized` (rotation drift), exit 1. Immediately `::add-mask::<token>`, printed by `printf` straight to the step's stdout, never inside `$(...)` or a pipe, where it would not reach the runner. The same applies to the JWT and Basic-value masks, and a static pin checks it. Then write the token to `${RUNNER_TEMP}/fr-s2/token` (dir 0700, file 0600) atomically: write a temp file in the same dir, then `mv`, so a killed step never leaves a partial token that revoke would reject. Then read `GET /rate_limit` with the minted token and record its `resources.core.limit` as the token's own limit. This value is used in the wiring proof below. curl `-D` header dumps go only to 0600 files in `${RUNNER_TEMP}/fr-s2/` and are shredded; they are never printed. **Scope check:** the response `repositories[].full_name` must be exactly `["jikig-ai/mu1-fixture"]` and `permissions` exactly `{"contents":"read","metadata":"read"}`, else `FR_S2 mint=scope_mismatch` and exit 1. The token file stays, so the always() step still revokes.
4. **Controls, run per shape (SpecFlow P0-5).** Every shape runs four controls before its measurement:
   - (i) `target=fork`, anonymous, against the fork's own path: must succeed.
   - (ii) `target=parent_reachable`, with the token, against a SHA reachable from the parent's default branch: must succeed.
   - (ii-w) **token-wiring proof, needed because (ii) cannot fail on a public parent** (an anonymous read succeeds too, so a dropped token would pass silently and `no_token_delta` would be indistinguishable from dead wiring):
     - REST and tarball token legs must return an `x-ratelimit-limit` EQUAL to the minted token's own limit, recorded from `GET /rate_limit` at mint (5,000 minimum per GitHub's rate-limit docs). Anon REST legs must return exactly `60`. Only `wiring=ok|unproven` is printed. A plain "not 60" check is not enough, because the job token's 1000 would pass it (security review P1).
     - `upload_pack`: the same `GIT_CONFIG_*` code path with a deliberately invalid extraheader must yield the `auth` class. Whether GitHub rejects bad credentials on a public repo's smart-HTTP is UNVERIFIED and is measured in work Phase 0.1 against the real endpoint with a junk value (no secret). If GitHub does not reject them, the `upload_pack` shape is reported on its own line as `FR_S2 shape=upload_pack verdict=inconclusive wiring=unproven` and is EXCLUDED from the run-verdict reduction. Otherwise every run would exit 1 and P1 could never yield a result (simplicity review G1).
   - (iii) `target=nonexistent`, a fixed synthetic SHA: must be denied.
   - (iv) `target=out_of_network`, a fixed SHA from an unrelated public repo: must be denied. This proves the shape tests network membership, not mere existence.

   Any failed control prints `FR_S2 control=<i..iv> shape=<shape> failed` and marks that shape `inconclusive`.
5. **Five shapes × {token, anon} on `target=parent`.**
   - `commit`: `GET api.github.com/repos/jikig-ai/mu1-fixture/commits/<sha>`.
   - `compare`: `GET …/mu1-fixture/compare/<parent-head-sha>...<sha>`.
   - `blob`: `GET …/mu1-fixture/git/blobs/<fork-only blob sha>`.
   - `codeload`:
     - token leg: `GET api.github.com/repos/jikig-ai/mu1-fixture/tarball/<sha>` without redirect-follow. Record the code (302 counts as reachable). The `Location` is never printed, because for a private repo it carries `?token=`.
     - anon leg: `GET https://codeload.github.com/jikig-ai/mu1-fixture/tar.gz/<sha>` with `-o` to a temp file.
     - never pass `-L`/`--location`. `bc_curl` refuses the long `--location` and `--verbose` forms (`scripts/lib/bearer-curl.sh`); a static pin forbids the short forms in both scripts.
   - `upload_pack`: `git -c protocol.version=2 -c http.followRedirects=false fetch --no-tags --depth=1 https://github.com/jikig-ai/mu1-fixture.git <sha>`. `followRedirects=false` means the extraheader can never follow a redirect. The anon leg runs with `GIT_CONFIG_COUNT` unset, and a test asserts this. It runs in a throwaway `git init --bare` under `mktemp -d` OUTSIDE `$GITHUB_WORKSPACE`, with this environment:
     - `HOME=<tmp>`, `GIT_CONFIG_NOSYSTEM=1`, `GIT_TERMINAL_PROMPT=0` and `-c credential.helper=`;
     - token auth only through `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_0=http.https://github.com/.extraheader` and `GIT_CONFIG_VALUE_0`;
     - the derived Basic value (`x-access-token:<tok>` base64) is `::add-mask::`ed before use;
     - `timeout 120`;
     - never `GIT_TRACE*` or `GIT_CURL_VERBOSE`.

   Every curl gets `--max-time 20 --max-filesize 5000000`.

   **Success is verified, not inferred from a status code (SpecFlow P0-4):**
   - REST: 200 and the body's `.sha` equals the requested SHA (checked in-process; the body goes to a temp file, then shred).
   - Codeload: 200 and the first bytes are the gzip magic `1f8b`, or a 302 on the token leg.
   - Git: rc 0 and `git cat-file -e <sha>^{commit}`.

   **Deny is a per-shape allowlist:** `commit` 404/422, `compare` 404, `blob` 404, `codeload` 404, git rc 128 with a not-our-ref, not-found or auth class from stderr.

   **Everything else is `inconclusive`:** 000, an unexpected 3xx, 401, 403 (including rate limits), 429, 5xx and timeouts. A parent-path deny is retried up to 3 times, 10 s apart, before it is recorded, which absorbs async fork replication (SpecFlow P1-9).

   Output: `FR_S2 read=<commit|compare|blob|codeload|upload_pack> target=<parent|fork|parent_reachable|nonexistent|out_of_network> auth=<token|anon> http=<3-digit code>`. For `upload_pack` the last field is `git=<rc>:<class>` instead of `http=`. No bodies, headers or SHAs are printed.
6. **Verdict.** Per shape:

   | Token leg | Anon leg | Verdict |
   |---|---|---|
   | success | success | `no_token_delta` |
   | success | deny | `token_delta` |
   | deny | success | `inconclusive` (broken token wiring) |
   | deny | deny | `not_readable` |
   | any inconclusive leg or control | | `inconclusive` |

   Each shape prints `FR_S2 shape=<shape> verdict=<…> wiring=<ok|unproven>`. A REST or tarball shape whose token leg reports `wiring=unproven` is `inconclusive`. The run verdict reduces the shape verdicts by precedence `token_delta` > `inconclusive` > `no_token_delta` > `not_readable` (CTO 2026-12-18, review UI-3: `no_token_delta` means a fork-only object was served through the parent, so a mixed run must not report the least-exposure word).

   Final line: `FR_S2 verdict=<no_token_delta|token_delta|not_readable|inconclusive> scope=public_pair discharged=false`. The vocabulary has no pass or safe value.

   Exit codes:
   - `inconclusive` → 1.
   - `token_delta` → 2, so the run never looks green.
   - `no_token_delta` or `not_readable` → 0.

   A `not_readable` result on a public network does not carry over to the private pair, and the #13946 comment says so.

**A3. `.github/workflows/fr-s2-probe.yml`.**

- **Trigger:** `on: workflow_dispatch` only, with no inputs. The dispatching agent records the UTC time just before `gh workflow run`, then polls `gh run list --workflow fr-s2-probe.yml --event workflow_dispatch --json databaseId,createdAt` for the run created after it (at most 30 × 5 s). The concurrency group and the single dispatcher make this unambiguous. The nonce input was cut in plan review: it bought an input, a validator and an injection pin for a lookup that `createdAt` already gives.
- **Permissions:** `permissions: {}` at the top level. Job `probe` gets `permissions: { contents: read }`, which `actions/checkout` and the job-token fixture metadata reads need. This is a read scope on a public repo, and it amends CTO-F6's `{}` (see `decision-challenges.md` CTO-F6 note).
- **Job:** `concurrency: { group: fr-s2-probe, cancel-in-progress: false }`. One job `probe` on `ubuntu-24.04`, `timeout-minutes: 25`, `environment: fr-s2-probe`. The measure step has its own `timeout-minutes: 20` (amended at ship from 10/7: the workflow's budget comment sizes it to the full-mirror fork-only proof) and the revoke step `timeout-minutes: 2`, so the revoke always gets time inside the job budget. The script caps total retry time at 120 s, and when a cumulative 5-minute measurement deadline passes it stops starting new legs and reports the remainder `inconclusive` (security review P1).
- **Steps:**
  1. Pinned `actions/checkout` with `persist-credentials: false`.
  2. `Run FR-S2 probe`: step-level env `FR_S2_GITHUB_APP_ID`, `FR_S2_MU1_FIXTURE_INSTALLATION_ID` and `FR_S2_GITHUB_APP_PRIVATE_KEY` from `secrets.*`. Runs `bash scripts/fr-s2-probe.sh measure`.
  3. `Revoke token`, `if: always()`: runs `bash scripts/fr-s2-probe.sh revoke`. It is the ONLY revoke path, with no `trap EXIT` revoke. No workflow YAML sources `bearer-curl.sh`, so the `tests/scripts/argv-bearer-sweep/04-s3-workflow.sh` `S3_MANIFEST` population is unchanged, and the stub tests exercise the code that actually runs.
- **Token handling (SpecFlow P1-6):**
  - The token never goes through `GITHUB_ENV` or `GITHUB_OUTPUT`. It lives only in `${RUNNER_TEMP}/fr-s2/token` (dir 0700, file 0600).
  - `revoke` reads the file if present and sends `DELETE https://api.github.com/installation/token` via `bc_curl`.
  - Outcomes: 204 → `ok` (a 401 for a complete token → `ok reason=already_invalid`); no token on disk → `skipped reason=no_token_received`; anything else → `failed`, printing the non-secret `expires_at` (saved by `measure` to a sibling 0600 file) and exiting 1. The `scripts/fr-s2-probe.sh` header is the current statement of the revoke contract.
  - The token file is shredded after the attempt.
- **Header comment:** the purpose, the CLO L9/L9a constraints, "public pair only — does not discharge FR-S2", the bootstrap script name, and a warning never to use "Re-run with debug logging", because the logs are public.
- **Absent:** no `upload-artifact`, no `actions/cache`, no `schedule:`, no `pull_request*`, no `doppler` step, and no `.test.sh` named anywhere. Also absent, even in comments, because plain-text greps count them: `actions/sentry-heartbeat` (C4 parity row C1), `api.resend.com` and `notify-ops-email` (row C7), and the iron/proxy token matched by `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` (write "egress chain" instead). The same token ban applies to the two new scripts and the new suite.

**A4. Guards (tests).** The new `plugins/soleur/test/fr-s2-probe.test.sh` covers:

- The probe and bootstrap with PATH-stubbed `curl`, `git`, `openssl`, `gh` and `doppler`, and synthesized fixtures only: scope-mismatch, 401 drift, empty secret, malformed PEM, fixture drift (missing fork, private fork, wrong parent, wrong author, SHA on a parent ref), anon 403 → inconclusive, token_delta, no_token_delta, revoke ok/failed/skipped, the bootstrap nonce-pattern re-run (zero mutating calls on the second run), and no token or PEM byte in stdout/stderr (a canary token value is asserted absent).
- Structural pins on `.github/workflows/fr-s2-probe.yml`: `on` keys are exactly `{workflow_dispatch}` (PyYAML loads bare `on` as `True`); exactly one job declares `environment: fr-s2-probe`; a single grep: the three `FR_S2_*` names appear in no other file under `.github/` (CTO D3 cut the per-spelling mutation census, because GitHub only decrypts environment secrets into a job declaring the environment, and Guard 1 pins that to exactly one job); top-level `permissions` is `{}` and job `probe` `permissions` is exactly `{contents: read}`; no `run:` block contains `${{`, so secrets and the job token arrive only through step-level `env:`; the revoke step's `env:` names no `secrets.*`; every `::add-mask::` is emitted by a top-level `printf` and never inside `$(...)` or a pipe; neither script contains short-form curl `-L`/`-v`; both scripts refuse `RUNNER_DEBUG=1`; one canary scenario runs the REAL `openssl` on a synthesized key, to prove the `-noout` check prints nothing; static pins forbid `--filter` and `cat-file -e` in `scripts/fr-s2-probe.sh` and `scripts/fr-s2-fixture-bootstrap.sh`; the Guard 3 static echo/printf scan covers BOTH scripts; no `upload-artifact` or `actions/cache`; the last step has `if: always()` and runs the revoke; every `echo`/`printf` in the workflow and script starts with the fixed `FR_S2` vocabulary or `::add-mask::`.

One real-git case (CTO D4: only the absence half): it builds a local `file://` parent and fork with an unreachable commit, and asserts that the fork-only proof (full mirror plus `rev-list --all`) reports the SHA absent.

`prevent_self_review` is not pinned (cut in plan review). It was measured `false` live on 2026-12-17, and a flip would show up as an approval the 24 h watch cancels, not as a silent failure. Phase 6 re-reads it before dispatch (CLO-Q4.6).

**TR4 rewrite (TS and architecture reviews, P1).** Both existing copies record a raw-regex hit and then `continue` past the YAML pass. The real `environment: fr-s2-probe` scalar would therefore be reported as `(raw-regex)`, and the `on` check would never run. The rewrite:

- **TS copy** (`terraform-target-parity.test.ts`, test "no workflow in PR 1 references environment: fr-s2-probe (TR4 two-PR boundary)"): rewrite it IN PLACE under the same single `test(` call. The self-check counts `/^\s*test\(/gm` against `TEST_FLOOR = 600`, so `it(` or a split would break it. Rename it to "exactly one dispatch-only workflow binds environment: fr-s2-probe (TR4, PR 2)", and add a `//` ledger comment line. Then:
  - always parse every workflow;
  - match the raw regex case-insensitively (`/i`), using it only to collect file names, and assert raw-hit files ⊆ YAML-hit files (else record `f (raw-only)`);
  - compare environment names with `.trim().toLowerCase()`;
  - record any job whose `environment` string or `.name` contains `${{` as an offender;
  - assert the YAML binder set `toEqual(["fr-s2-probe.yml:probe"])`;
  - for that file, normalize `doc.on` from scalar, list or mapping into one trigger-name list and assert `toEqual(["workflow_dispatch"])`, failing when `on` is absent. The npm `yaml` package keeps the key as the string `"on"`, unlike PyYAML's `True`;
  - floor: `toBeGreaterThan(20)` workflows scanned.
- **Bash copy:** MOVE it out of `scheduled-egress-injector-watch.test.sh` into `fr-s2-probe.test.sh`, with the same semantics and PyYAML's `True` key (architecture review P2-9: FR-S2 policy does not belong in the watcher's suite). Verified at deepen time: `scripts/guard-vacuity-floor.test.sh` does not pin the watcher suite (no `MIN_CASES` row; `plugins/soleur/test/` is covered via `COVERED_DIRS`), so no floor edit is needed. Update the reason text on census line 43.

### Deliverable B — Sentry routing (ADR-031 two-PR rule, PR 2)

- `apps/web-platform/infra/sentry/cron-monitor-alerts.tf`: delete the `scheduled_egress_injector_watch` unrouted entry and its 3-line comment. Insert `sentry_cron_monitor.scheduled_egress_injector_watch.id,` between `scheduled_approval_expiry` and `scheduled_git_data_erasure_redrive` (sorted, per the header's derivation command).
- `apps/web-platform/infra/sentry/cron-monitors.tf`: rewrite the ROUTING comment above the resource to "routed in `cron_monitor_failure` (PR-3d remainder PR 2, #13946)".
- `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts`: invert `it("is unrouted until its first apply …")` to `it("is routed after its first apply …")`. Assert `sentry_cron_monitor.scheduled_egress_injector_watch.id` is in `monitor_ids` and that the label is absent from `cron_monitor_alert_unrouted`.
- `apps/web-platform/infra/sentry/alert-reference.json`: this is a merge blocker, not a follow-up (sharp edge #9385).
  - **Derive it in the work phase.** Read the monitor's detector id via a read-only Sentry API call (the monitor already exists, so its id is known), and apply the gate's own projection `tests/scripts/lib/sentry-alert-projection.jq` to a locally constructed expectation (only `cron-monitor-failure.detectorIds` changes; hint in `scripts/sentry-alert-reference-gate.sh`).
  - **CI is the proof.** The final head's `plan_pr` must be green. If it disagrees, `gh run download <run-id> -n sentry-alert-reference-expected-<run-id>` and `cp` it byte-exact (precedent `9921efb93d`). Never hand-type an id that no read produced.
- Class R before ready: a Sentry API read of the monitor's check-ins. Only an `ok` check-in from the 06:17 UTC schedule counts; a manual dispatch does not. The first scheduled run is 2026-12-18 06:17 UTC. An `error` or `missed` check-in means fixing the watcher in this PR first (CTO-F8). Also confirm no open Sentry issue already exists for that monitor, because `first_seen_event` would not fire again for it. If one exists, resolve it as a pre-routing artifact before merge. `alert-reference.json` is regenerated from the `plan_pr` artifact of the FINAL head commit, after the last push that touches `apps/web-platform/infra/sentry/**`.

### Deliverable C — records (KB only, plus GitHub issue text in the work/ship phases)

- `knowledge-base/project/specs/archive/20261211-192328-feat-credential-broker-pr3b2-11637/decision-challenges.md`: append the CLO-mandated `> **Superseded 2026-12-17 (PR-3d remainder PR 2; takes effect on its merge): ...**` marker after the L9 table, naming L9a. Do not touch `knowledge-base/legal/**` (CLO-Q2).
- `apps/web-platform/infra/fr-s2-probe-environment.tf` is NOT edited (plan review cut the comment edit). The diff touches no `.tf` under `apps/web-platform/infra/*.tf` or `infra/github/`. Its stale "PR 2 lands the probe" comment is accepted, and the end-of-life task below rewrites it.
- **End of life (CTO D6).** The #13946 retire line covers more than the secrets. When item 4 closes, the agent runs `scripts/fr-s2-fixture-bootstrap.sh retire` and opens one PR that deletes `.github/workflows/fr-s2-probe.yml`, both scripts and `fr-s2-probe.test.sh`, restores TR4 to "zero binders", and drops their census and shard rows. The fork is kept.
- #13946 (GitHub issue, work phase): add checklist lines "FR-S2 private pair (blocking flag-on; needs CLO L9b + OP-SCOPE-PRIVATE)" and "retire `FR_S2_*` env secrets (`scripts/fr-s2-fixture-bootstrap.sh retire`) when item 4 closes". Post-merge: one outcome comment.

## Implementation Phases

**Phase 0 — Preconditions (work phase, before code).**

- 0.1 Re-verify read-only: environment `fr-s2-probe` (reviewers, `{main}` policy), the Sentry monitor (exists, check-ins, no open issue), `mu1-fixture` (public, no fork), Doppler `dev_scheduled` names (names only). Also measure whether GitHub smart-HTTP rejects a junk extraheader on public `mu1-fixture` (no secret involved). This decides the `upload_pack` wiring proof (A2 control ii-w) before any code is written.
- 0.2 Ask the operator for the typed go naming `scripts/fr-s2-fixture-bootstrap.sh all` (OP-GO-BOOTSTRAP). Ask only AFTER Phase 1's bootstrap cases (tasks 1.1.9) and Phase 2.1 are green and committed, so the go covers tested, reviewed code. With a go, run `all` pre-merge and record the `FR_S2_BOOTSTRAP` lines in the PR body. Without one:
  - record `- Hold: Operator-authorizes: run scripts/fr-s2-fixture-bootstrap.sh all`, which blocks the post-merge dispatch, not the merge;
  - at ship, file an `action-required` tracking issue linked from #13946 naming the exact command and the Phase 6 steps it unblocks (`wg-block-pr-ready-on-undeferred-operator-steps`).
- 0.3 File the pre-existing `kb-drift.tf` inheritance-claim issue. Add the two #13946 checklist lines.

**Phase 1 — Tests first (RED).** Write `plugins/soleur/test/fr-s2-probe.test.sh` (stubs, synthesized
fixtures, structural pins). Invert both TR4 copies and the Sentry parity test. All go red against the
current tree.

**Phase 2 — Probe + bootstrap + workflow (GREEN).** Write `scripts/fr-s2-fixture-bootstrap.sh`,
`scripts/fr-s2-probe.sh` and `.github/workflows/fr-s2-probe.yml`. Run `bash scripts/lint-workflows.sh` (actionlint)
and `shellcheck` on both scripts.

**Phase 3 — Sentry routing.** Edit `cron-monitor-alerts.tf` and `cron-monitors.tf`. Derive `alert-reference.json` locally (Deliverable B), push, and confirm `plan_pr` is green on the final head.

**Check-in gate (AC-8), bounded.**
- If the first scheduled check-in is `ok`, continue.
- If it is `error` or `missed`, fix the watcher in this PR and wait for the next 06:17 UTC check-in, at most 2 scheduled cycles.
- If it is still not `ok` after that, move `scheduled_egress_injector_watch` back to the unrouted map with a `(#13946)` reason, ship the probe alone, and file a routing follow-up issue. Routing a monitor that pages on every run would be worse than leaving it unrouted.

Right before merge, re-read that no open Sentry issue exists for the monitor. If one exists, resolve it via the Sentry API (`status=resolved`, an agent write on our own alert hygiene), so routing begins from a clean state.

**Phase 4 — Ledgers.** Precedent: PR 1 (`b33db7b909`) added, for `scripts/egress-injector-watch.sh` and its suite, a census `exclude` row, two generated shard rows, an `S4_SCRIPT_MANIFEST` row in `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh` (every script sourcing `bearer-curl.sh`), and entries in `lint-orphan-consumed-workflows.txt` and `scripts/lib/test-relevance-paths.sh`. `scripts/fr-s2-probe.sh` sources `bearer-curl.sh`, so its `S4_SCRIPT_MANIFEST` row is REQUIRED. Verify the new suite the same way with `bash scripts/lint-orphan-test-suites.sh` and `scripts/workflow-consumer-suites.sh --census-check`, rather than assuming. If the census reports it UNCLASSIFIED, add the declaration and note that local `test-all.sh --affected` then degrades to the full battery; CI's full battery is the gate. Add a row for the new suite to `scripts/workflow-consumer-census.tsv` (it reads
`.github/workflows`, so `census` or `exclude` with a `cost:` reason like line 43). Run
`python3 scripts/regenerate-shard-manifest.py --incremental --write` for `suite-durations.tsv` /
`suite-shard-legs.tsv`. Run `scripts/workflow-consumer-suites.sh --census-check`. Confirm no
`lint-orphan-consumed-workflows.txt` / `pr-fanout-ledger.txt` row is needed. Add the Superseded marker (C).

**Phase 5 — Verification (affected gates).** `bun test plugins/soleur/test/terraform-target-parity.test.ts`.
`bash plugins/soleur/test/scheduled-egress-injector-watch.test.sh`. `bash plugins/soleur/test/fr-s2-probe.test.sh`.
The vitest files `sentry-monitor-iac-parity.test.ts`, `sentry-cron-monitor-routing-parity.test.ts` and
`function-registry-count.test.ts` (from `apps/web-platform`). `bash plugins/soleur/test/c4-count-parity.test.sh`.
`bash apps/web-platform/scripts/sentry-monitors-audit.sh` (its self-check). Then CI's required `test` check
on the pushed head, plus `plan_pr` for Sentry green after regeneration.

**Phase 6 — Post-merge (agent; ship/postmerge).**

- **Apply runs.** None expected (amended 2026-12-20, SHIP-AC8-R2). After the revert this merge matches neither apply workflow's `on.push.paths` (no `apps/web-platform/infra/` file, no filter-listed `tests/scripts/lib/` file, no apply workflow yml), so neither `apply-sentry-infra` nor `apply-web-platform-infra` fires and there is nothing to read. Do not open a routing fix-forward PR: the routing is #14436.
- **Class R reads before dispatch.**
  - `gh secret list --env fr-s2-probe` shows exactly 3 names.
  - The environment is verified again (CLO-Q4.6): the required reviewer is unchanged, `prevent_self_review=false`, and the branch policy is `{main}`.
  - The fork checks pass.
- **Dedupe.** Read #13946 for an agent comment carrying `scope=public_pair` with a completed run id. If one exists, do not dispatch again unless that verdict was `inconclusive`.
- **Dispatch.** Record the UTC time, run `gh workflow run fr-s2-probe.yml --ref main`, and find the run by `createdAt` (at most 30 × 5 s). Arm a bounded Monitor watch (`hr-dispatch-async-must-arm-watch`): 24 h for approval, then `gh run cancel` and re-ask. The operator approves the environment (OP-APPROVE-RUN).
- **Outcome branches.**
  - `no_token_delta` / `not_readable` (exit 0): post the comment.
  - `token_delta` (exit 2): post the comment. Mark the #13946 flag-on item blocked, and route the fix choice to OP-SCOPE-PRIVATE.
  - `inconclusive` (exit 1): re-dispatch at most 2 more times, at least 1 h apart. If it is still inconclusive, post the comment with `verdict=inconclusive` and file an issue naming the failing shape and control.
  - `setup=fixture_drift`: re-run `scripts/fr-s2-fixture-bootstrap.sh fork`, which the original go covers because it is idempotent and writes the same synthetic fixture. Then re-dispatch once.
  - `mint=unauthorized` (a rotated key): a fresh `relay` writes a NEW secret value, so it needs a fresh typed go. Hold and re-ask.
  - `revoke=failed`: still post the measurement, adding the non-secret `expires_at` (at most 1 h), and file an issue.
- **Record.** ONE #13946 comment per completed measurement: the `FR_S2 …` outcome lines (the per-shape lines, the final verdict line, and the `FR_S2 shape=upload_pack excluded=…` line quoted verbatim whenever the run printed one, so a `no_token_delta` over an unmeasured git fetch is visible), run id, date, and verbatim "public pair: harness validation; FR-S2 not discharged; private pair outstanding". Nothing else.

## Files to Create

- `.github/workflows/fr-s2-probe.yml`
- `scripts/fr-s2-probe.sh`
- `scripts/fr-s2-fixture-bootstrap.sh`
- `plugins/soleur/test/fr-s2-probe.test.sh`
- `knowledge-base/project/specs/archive/20261220-121045-feat-one-shot-credential-broker-pr3d-remainder-pr2-11637/tasks.md` (plan phase)

## Files to Edit

- `plugins/soleur/test/terraform-target-parity.test.ts`: invert the TR4 test; add a ledger comment line, count unchanged at 600.
- `plugins/soleur/test/scheduled-egress-injector-watch.test.sh`: REMOVE the bash TR4 block (moved into `fr-s2-probe.test.sh`).
- `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh`: add an `S4_SCRIPT_MANIFEST` row for `scripts/fr-s2-probe.sh`.
- `apps/web-platform/infra/sentry/cron-monitor-alerts.tf`
- `apps/web-platform/infra/sentry/cron-monitors.tf`: prose only.
- `apps/web-platform/infra/sentry/alert-reference.json`: regenerated from the artifact.
- `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts`
- `scripts/workflow-consumer-census.tsv`: add the new suite's row and update line 43's reason text, since TR4 moved out.
- `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`: generated rows.
- `knowledge-base/project/specs/archive/20261211-192328-feat-credential-broker-pr3b2-11637/decision-challenges.md`: Superseded marker (CLO L9a).
- `knowledge-base/project/specs/archive/20261220-121045-feat-one-shot-credential-broker-pr3d-remainder-pr2-11637/decision-challenges.md` (plan phase).

## Open Code-Review Overlap

None. `gh issue list --label code-review --state open` (200 bodies) matched none of the planned paths
(checked 2026-12-17; re-run at work time if `origin/main` moves).

## Alternative Approaches Considered

| Alternative | Why not | Tracked |
|---|---|---|
| New dedicated private test repo + private fork now | Needs org policy `members_can_fork_private_repositories` toggle + App consent (operator) + CLO L9b; blocks this PR on operator steps | #13946 blocking checklist line (work phase 0.3) |
| Ship the SHA-reachability fix instead of measuring | Scope choice for the operator (OP-SCOPE-PRIVATE); not in this dark PR | #13946 |
| Terraform fork / TF env secret / Doppler branch config / Doppler project | See Cut List and CTO-F2/F5 | n/a |
| Retire the egress-injector monitor's unrouted wait until 30 check-ins | Not the rule; the precedent's own choice (CTO-F8) | n/a |

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The broker is dark (`FLAG_CREDENTIAL_BROKER=0`), so no session gets a credential. The brand harm is indirect. A probe that falsely reports "no fork read", or that is read as discharging FR-S2, would let flag-on ship with ADR-325 item 5 unmeasured. A later user's agent could then pull a fork's objects (for example a prompt-injection payload or another member's private-fork content) through an allowlisted repo path under the user's installation token.
- **If this leaks, the user's data is exposed via:** no user data is in scope. The only credential is the `soleur-ci-fixture` App key (contents:read on one public fixture repo). Its leak vectors are the public run log of `jikig-ai/soleur` (mitigated: `::add-mask::` first, fixed-vocabulary output, a canary-token test, no artifacts) and environment-secret scope (mitigated: only the reviewer-gated main-only job reads it).
- **Brand-survival threshold:** `single-user incident`, carried forward from the PR-3d/PR-3e spec and brainstorm (`knowledge-base/project/specs/archive/20261216-175850-feat-credential-broker-pr3d-pr3e-11637/spec.md`).
- **Threshold decision (challengeable):** the epic carries `single-user incident` because one user's token reaching a foreign fork's private objects is a reportable incident. This PR only measures. It inherits the tier so the review panel keeps `soleur:engineering:review:user-impact-reviewer`, rather than downgrading a PR that gates flag-on evidence.
- CPO sign-off: covered by the carried-forward CPO assessment of the PR-3d bundle (archived brainstorm `20261216-175850`, `## Domain Assessments`, which scoped PR-3d3b including FR-S2). No new user surface. Review-time `soleur:engineering:review:user-impact-reviewer` applies.

## Observability

```yaml
liveness_signal:
  what: "Sentry cron monitor scheduled-egress-injector-watch (daily ok/error check-in) now ROUTED to sentry_alert.cron_monitor_failure (email); fr-s2-probe.yml is a one-shot dispatch whose run conclusion + `FR_S2 verdict=` line is watched by the dispatching agent (layer: CI -> Sentry Cron Monitors; GitHub Actions)"
  cadence: "daily 06:17 UTC (watcher); per-dispatch (probe)"
  alert_target: "operator email via sentry_alert.cron_monitor_failure (issue_owners -> ActiveMembers); GitHub Actions failed-run notification + agent watch for the probe"
  configured_in: "apps/web-platform/infra/sentry/cron-monitor-alerts.tf; apps/web-platform/infra/sentry/cron-monitors.tf; .github/workflows/fr-s2-probe.yml"
error_reporting:
  destination: "Sentry org jikigai-eu cron issues (crons:{monitor_env.id}) for the watcher; GitHub Actions run log + non-zero exit for the probe (no Sentry DSN needed: dispatch-only, agent-watched)"
  fail_loud: "watcher: `error` check-in -> Sentry issue -> email; probe: `FR_S2 setup=…|mint=…|control=…` with exit 1, `FR_S2 verdict=token_delta` with exit 2, `FR_S2 revoke=failed` with exit 1 (layer: GitHub Actions)"
failure_modes:
  - mode: "watcher dies or fails (GHSA, fixable CVE, GHCR visibility flip, API error)"
    detection: "Sentry cron monitor missed/error check-in (checkin_margin_minutes 1320) (layer: Sentry Cron Monitors)"
    alert_route: "sentry_alert.cron_monitor_failure email to ActiveMembers"
  - mode: "fixture drift (fork deleted/private/wrong parent/wrong author, fork-only SHA merged into parent)"
    detection: "probe stage 2 prints `FR_S2 setup=fixture_drift reason=…` and exits 1 (layer: GitHub Actions)"
    alert_route: "agent run watch + GitHub failed-run email"
  - mode: "credential drift (empty secret, malformed PEM, rotated key -> 401, over-broad mint)"
    detection: "`FR_S2 setup=credential_missing|credential_malformed`, `FR_S2 mint=unauthorized|scope_mismatch`, exit 1 (layer: GitHub Actions)"
    alert_route: "agent run watch + GitHub failed-run email"
  - mode: "anonymous control rate-limited or GitHub 5xx"
    detection: "`FR_S2 verdict=inconclusive`, exit 1 — never mapped to token_delta/no_token_delta (layer: GitHub Actions)"
    alert_route: "agent run watch; re-dispatch later"
  - mode: "token not revoked"
    detection: "always() step prints `FR_S2 revoke=failed`, exit 1; token TTL <= 1 h bounds exposure (layer: GitHub Actions)"
    alert_route: "agent run watch + GitHub failed-run email"
  - mode: "routing regression (label back in unrouted map, or bound twice)"
    detection: "sentry-cron-monitor-routing-parity.test.ts + sentry-monitor-iac-parity.test.ts in CI; daily scheduled-sentry-alert-drift.yml against alert-reference.json (layer: CI; Sentry drift probe)"
    alert_route: "red PR check; daily drift issue"
logs:
  where: "GitHub Actions run logs (gh run view --log) for fr-s2-probe.yml and scheduled-egress-injector-watch.yml; Sentry cron monitor check-in history; apply-sentry-infra.yml run logs"
  retention: "GitHub Actions logs 90 days (repo default); Sentry cron check-ins per org retention"
discoverability_test:
  command: "grep -c 'sentry_cron_monitor.scheduled_egress_injector_watch.id' apps/web-platform/infra/sentry/cron-monitor-alerts.tf"
  expected_output: "1"
```

No signal requires SSH. Everything is readable via `gh run view`, the Sentry API/UI and the repo tree
(`hr-no-ssh-fallback-in-runbooks`, `hr-observability-layer-citation`).

## Encryption Posture

```yaml
at_rest:
  - store: "GitHub Actions environment secrets FR_S2_GITHUB_APP_ID / FR_S2_MU1_FIXTURE_INSTALLATION_ID / FR_S2_GITHUB_APP_PRIVATE_KEY on environment fr-s2-probe (jikig-ai/soleur)"
    mechanism: "provider-managed:GitHub Actions encrypted secrets (libsodium sealed box, decrypted only into a job that declares the environment)"
    evidence: "GitHub Docs 'Using secrets in GitHub Actions' + 'Managing environments for deployment' (https://docs.github.com/en/actions/security-for-github-actions/security-guides/using-secrets-in-github-actions), retrieved_on 2026-12-17"
    defends_against: "read by any workflow/job that does not declare environment fr-s2-probe (incl. PR branches, other workflows), and plaintext exposure in the repo or Terraform state (never written to either)"
    does_not_defend: "a malicious edit to fr-s2-probe.yml merged to main and approved by the reviewer; compromise of the GitHub org admin; the operator's own gh/doppler session during relay; runner memory during the job"
    disclosed_as: "not-publicly-claimed"
    live_verification: "available: gh secret list --env fr-s2-probe --repo jikig-ai/soleur (names only)"
  - store: "minted installation token at ${RUNNER_TEMP}/fr-s2/token (ephemeral, per run)"
    mechanism: "plaintext-exception"
    evidence: "scripts/fr-s2-probe.sh mint stage (0700 dir, 0600 file); .github/workflows/fr-s2-probe.yml revoke step shreds it"
    defends_against: "other local users on the runner (mode 0600); persistence past the job (ephemeral runner VM + always() revoke + shred)"
    does_not_defend: "code running as the runner user inside the same job; a runner host compromise during the <= 10-minute job"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable: ephemeral runner filesystem; the revoke line FR_S2 revoke=ok is the observable"
in_transit:
  - connection: "fr-s2-probe job -> api.github.com / codeload.github.com / github.com (git smart HTTP)"
    enforced_at: "scripts/fr-s2-probe.sh (bc_curl from scripts/lib/bearer-curl.sh with https URLs; git https remote)"
    tls: "HTTPS, TLS 1.2+ (runner curl/git defaults)"
    cert_verification: "on"
    does_not_defend: "a compromised GitHub edge or a runner with a tampered CA store"
    disclosed_as: "not-publicly-claimed"
  - connection: "operator workstation (doppler CLI, gh CLI) -> api.doppler.com / api.github.com during scripts/fr-s2-fixture-bootstrap.sh relay"
    enforced_at: "scripts/fr-s2-fixture-bootstrap.sh relay stage (doppler secrets get | gh secret set over stdin)"
    tls: "HTTPS, TLS 1.2+ (CLI defaults)"
    cert_verification: "on"
    does_not_defend: "a compromised operator workstation or shell history (values never on argv, so not in history)"
    disclosed_as: "not-publicly-claimed"
  - connection: "apply-sentry-infra.yml -> Sentry API (routing update of sentry_alert.cron_monitor_failure)"
    enforced_at: "apps/web-platform/infra/sentry provider (unchanged connection)"
    tls: "HTTPS, TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "compromise of SENTRY_IAC_AUTH_TOKEN"
    disclosed_as: "not-publicly-claimed"
exception:
  justification: "the minted installation token must cross from the probe step to the always() revoke step; a 0600 file on the ephemeral runner, deleted after revoke, is the narrowest carrier (an env var or GITHUB_OUTPUT would widen exposure)"
  tracking_issue: "#13946"
  reevaluate_when: "the probe and revoke can run in one step with a trap that GitHub guarantees on cancellation, or FR-S2 item 4 closes and the workflow is retired"
  expires_on: "2027-03-17"
```

## Task Design

```yaml
tasks:
  - task: "fr-s2-probe (FR-S2 public-pair fork-object read measurement)"
    trigger: "workflow_dispatch only, on main, dispatched by the agent after Class R precondition reads; held by environment fr-s2-probe required reviewer (deruelle)"
    services: "reads: environment secrets FR_S2_*; GitHub REST (app/installations access_tokens, repos/jikig-ai/mu1-fixture{,-fork} commits/compare/git blobs/contents), codeload.github.com, github.com git smart HTTP. writes: none (DELETE /installation/token revokes its own token)"
    next: "nothing automatic; the agent posts one #13946 outcome comment"
    human_reentry: "the reviewer can reject the environment deployment (run never starts) or cancel the run (gh run cancel); the always() revoke still runs on cancel-after-start; a re-run is a fresh dispatch"
    dedupe: "concurrency group fr-s2-probe (serializes runs) plus the semantic guard that the agent dispatches only after reading #13946 for an existing agent comment carrying scope=public_pair and a completed run id (re-dispatch only when that verdict was inconclusive, at most 2 more times), and the probe is read-only and idempotent (a repeat run re-measures, writes nothing)"
    source_dedupe: "not a ticket source"
```

## Guard Contract

### Guard 1 — TR4 inverted: exactly one dispatch-only workflow binds `fr-s2-probe`

**Property.** Exactly one workflow file binds `environment: fr-s2-probe`: `.github/workflows/fr-s2-probe.yml`,
job `probe`. Its `on:` triggers are exactly `{workflow_dispatch}`, in both the scalar and the mapping
(`environment: {name: …}`) forms.

**Assembly.** Every `*.yml`/`*.yaml` under `.github/workflows/` (directory read, not a list). The YAML AST pass over `jobs.*.environment` ALWAYS runs. A case-insensitive raw-regex pass only collects file names, and raw-hit files must be a subset of the YAML-hit files. Environment names are compared after `trim().toLowerCase()`. A `${{`-templated environment is an offender. The `on` key is normalized to one trigger-name list. There are two copies: `plugins/soleur/test/terraform-target-parity.test.ts` (the rewritten TR4 test, still one `test(`) and `plugins/soleur/test/fr-s2-probe.test.sh` (the python block moved from the watcher suite). Both scan `> 20` workflows.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `schedule:` (or `pull_request:`) to `fr-s2-probe.yml`'s `on:` | RED |
| 2 | Point the guard's directory at an empty temp dir (own dispatch: 0 scanned) | RED (floor) |
| 3 | Add a second workflow job binding `environment: { name: fr-s2-probe }` after the compliant one | RED |
| 4 | Remove `environment: fr-s2-probe` from `fr-s2-probe.yml` (zero bindings) | RED |
| 5 | Harness row: make the YAML pass skip files that fail to parse silently instead of reporting them | RED (the parse-error offender path is asserted) |
| 6 | Must-PASS: the real tree with `environment: "fr-s2-probe"` quoted | PASS |
| 7 | Add a second job binding `environment: FR-S2-Probe` (case variant) | RED |
| 8 | Add a job with `environment: ${{ inputs.env }}` | RED (templated offender) |
| 9 | Delete the `on:` key from `fr-s2-probe.yml` | RED (absent `on` fails, never vacuous) |

**Anchor.** None stored. The guard reads the live tree, and a second binder must change a workflow file that review sees.

### Guard 2 — `FR_S2_*` secrets readable only inside the gated job

**Property.** The names `FR_S2_GITHUB_APP_ID`, `FR_S2_MU1_FIXTURE_INSTALLATION_ID` and `FR_S2_GITHUB_APP_PRIVATE_KEY`
occur in `.github/workflows/**` only inside job `probe` of `fr-s2-probe.yml`. That job declares
`environment: fr-s2-probe`.

**Assembly.** A single grep over every file under `.github/`. This is deliberately a thin pin, ruled by CTO D3 in plan review: GitHub only decrypts environment secrets into a job that declares the environment, and Guard 1 pins that to exactly one job. The per-spelling mutation census and composite-action sweep were cut. CTO dissent: if a real binding ever shows otherwise, the census comes back. Implemented in `plugins/soleur/test/fr-s2-probe.test.sh`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reference `secrets.FR_S2_GITHUB_APP_PRIVATE_KEY` in another workflow | RED |
| 2 | Run the scan over zero files (own dispatch) | RED (floor > 20 files) |
| 3 | Add a second job in `fr-s2-probe.yml` that uses one name | RED (Guard 1 + this pin: names only in job `probe`) |
| 4 | Must-PASS: the real tree | PASS |

**Anchor.** CLO-Q1 condition, enforced by the platform's environment-secret scoping plus Guard 1.

### Guard 3 — probe output and artifact hygiene

**Property.** No run of `fr-s2-probe.yml` can publish the token, PEM, response bodies or SHAs. Every
`echo`/`printf` in `scripts/fr-s2-probe.sh` and the workflow emits only `FR_S2 …` fixed vocabulary,
`::add-mask::` or `::error::FR_S2 …`. The workflow has no `upload-artifact`, `actions/cache`, `set -x` or
`curl -v`.

**Assembly.** `scripts/fr-s2-probe.sh`, `scripts/fr-s2-fixture-bootstrap.sh` and `.github/workflows/fr-s2-probe.yml`.
Statically scanned, plus a dynamic canary: the stub harness injects a synthetic canary token and PEM, then
asserts neither byte string appears in captured stdout/stderr across every stub scenario.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `echo "$TOKEN"` (or print a response body) in the probe | RED (static + canary) |
| 2 | Canary run over zero scenarios (own dispatch) | RED (scenario-count floor) |
| 3 | Add `actions/upload-artifact` as a second step after compliant ones | RED |
| 4 | Remove the `::add-mask::` line that precedes first token use (reorder after first curl) | RED (order assertion) |
| 5 | Harness: a must-PASS printf of `FR_S2 read=commit auth=anon http=200` | PASS |

### Guard 4 — mint scope fail-closed (runtime)

**Property.** No fork-object read runs unless the mint response's `repositories` is exactly
`[jikig-ai/mu1-fixture]` and `permissions` is exactly `{contents:read, metadata:read}`. Any mismatch leaves
the token file for the always() revoke.

**Assembly.** `scripts/fr-s2-probe.sh` mint stage. It is the single chokepoint before stage 4.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Stub mint returns `permissions: {contents: write, metadata: read}` | RED (`FR_S2 mint=scope_mismatch`, no read lines) |
| 2 | Stub mint returns a second repository after `mu1-fixture` | RED |
| 3 | Stub mint omits `repositories` | RED |
| 4 | Reorder: move the scope check after the first read | RED (no `read=` line may precede the check) |
| 5 | Must-PASS: exact scope with keys in a different JSON order | PASS |

### Guard 5 — Sentry routing (existing guards, inverted pin)

**Property.** `scheduled_egress_injector_watch` is in `sentry_alert.cron_monitor_failure.monitor_ids` exactly
once and absent from `local.cron_monitor_alert_unrouted`. Every other declared monitor stays in exactly one
of the two.

**Assembly.** `apps/web-platform/infra/sentry/*.tf` (directory scan by
`sentry-cron-monitor-routing-parity.test.ts`). The per-monitor pin is in `sentry-monitor-iac-parity.test.ts`.
`alert-reference.json` is held equal to the plan by `scripts/sentry-alert-reference-gate.sh`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Leave the label in the unrouted map AND add it to `monitor_ids` | RED (doubleListed) |
| 2 | Remove it from both | RED (unrouted) |
| 3 | Add a second, undeclared monitor id after the compliant one | RED |
| 4 | Hand-edit `alert-reference.json` without the move | RED (reference gate in `plan_pr`) |
| 5 | Must-PASS: the move with the list re-sorted per the header's derivation command | PASS |

**Anchor.** `alert-reference.json` equality is checked against a CI-computed plan, which one diff cannot
forge. The live alert is re-read post-apply.

## Infrastructure (IaC)

### Terraform changes

- `apps/web-platform/infra/sentry/cron-monitor-alerts.tf`: in-place update of `sentry_alert.cron_monitor_failure.monitor_ids` (+1 detector id). Applied by `apply-sentry-infra.yml` on merge (full root; `infra-privileged`).
- `apps/web-platform/infra/sentry/cron-monitors.tf`: comment only (no plan diff).
- No new providers, variables or `-target` pins. No `apps/web-platform/infra` or `infra/github` resource changes.

### Apply path

- Sentry: (a) the normal merge apply of `apps/web-platform/infra/sentry` with an in-place update, no downtime. Blast radius is one alert gaining one detector.
- Non-Terraform fixtures (fork, one commit, three environment secrets): an agent-run idempotent bootstrap (`scripts/fr-s2-fixture-bootstrap.sh all`) after the operator's typed go. This departs from `hr-all-infrastructure-provisioning-servers`'s Terraform path, and the reason is recorded. Terraform cannot create them: the forking App must have an all-repositories installation (`soleur-infra` is `selected`, GitHub REST "Create a fork"), and the TF App gets a 403 writing environment secrets (`apps/web-platform/infra/inngest-arm-write-token.tf`). This mirrors the unmanaged `mu1-fixture` and the deploy-channel / #12158 environment-secret relay precedents. Retirement is `scripts/fr-s2-fixture-bootstrap.sh retire`, tracked on #13946.

### Host fan-out

None. GitHub/Sentry SaaS objects only. No `terraform_data` or SSH provisioner.

### Distinctness / drift safeguards

The probe re-verifies every fixture property at run time and fails closed (`FR_S2 setup=fixture_drift`).
`scheduled-terraform-drift.yml` and `scheduled-sentry-alert-drift.yml` already cover the Sentry root and
`alert-reference.json`. The environment secrets are outside Terraform state by design: no PEM in
`terraform.tfstate`.

### Vendor-tier reality check

None. Sentry cron monitors and environment secrets are available on the current plans (org `jikig-ai` is
`team`; environments with required reviewers are supported on public repos).

## Architecture Decision (ADR/C4)

### ADR

No new ADR, and no amendment in this PR. FR-S2 is the measurement ADR-325's fix-round-2 amendment item 5
already scheduled. ADR-325 amendments are append-only and dated, so the amendment lands with the
private-pair measurement or the SHA-reachability fix (CTO-F7) and cites the #13946 outcome comment. ADR-031's
two-PR rule is followed, not changed.

### C4 views

No C4 change. I read all three model files
(`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) for this PR's actors,
systems and relationships:

- **(a) external human actor:** only the operator (founder), as environment reviewer and bootstrap go-giver. Already modeled, no new actor.
- **(b) external systems:** GitHub (already `github`), Sentry (already `sentry`) and Doppler (already modeled; the probe path no longer touches it at run time).
- **(c) containers/data stores:** none new. Environment secrets live inside the existing `github` system.
- **(d) access relationships:** `github -> sentry` (heartbeat check-ins) is unchanged in kind. Its count prose is unchanged, because the new workflow posts no heartbeat and routing changes no count.

The cardinality claim is backed by a green `bash plugins/soleur/test/c4-count-parity.test.sh` (AC-9), not
by reasoning alone.

### Sequencing

The decision is only fully true (FR-S2 discharged) after the private pair or the fix. That is recorded on
#13946 as blocking, not as an ADR placeholder.

## Domain Review

**Domains relevant:** Engineering, Legal

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled F1-F8 (two re-rulings after premise failures on fork creation and Doppler
inheritance). See `decision-challenges.md` rows CTO-F1..F8. No unresolved technical fork.

### Legal

**Status:** reviewed
**Assessment:** CLO agent: L9 met with amendment L9a (token scope = one named repo; read target = one named
Jikigai-owned fork with synthetic content; record moves to a #13946 comment). The credential must be
readable only by the gated job, which environment secrets satisfy. No DPIA r1-r9, no Gate A-4 / ADR-311 D6
touch, no `docs/legal` change. The private pair needs L9b first. Twelve legal ACs are folded into
Acceptance Criteria (rows CLO-Q1..Q4).

### Product/UX Gate

Not applicable. Product is NONE: no UI surface, and no Files-to-Create/Edit path matches the UI-surface
term list. **Brainstorm-recommended specialists:** none for PR-3d3b (the archived brainstorm recommended
copywriter C4 only for PR-3e).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "FR-S2 fork-object read probe: a workflow_dispatch workflow referencing `environment: fr-s2-probe`" [brief] | A3 `.github/workflows/fr-s2-probe.yml` | mapped |
| 2 | "It must satisfy all six CLO L9 rules: dedicated dev-App-only credential, one named Jikigai test repo + fork, ::add-mask::, if: always() token revoke, zero uploaded log artifacts." [brief] | A1 (fork, env-secret relay), A2 (mask, mint scope), A3 (always() revoke, no artifacts), Guards 2-4, CLO L9a | mapped |
| 3 | "Verify whether the dev-App credential and the test repo/fork already exist before designing around them; anything missing is CTO-ruled, not an operator question." [brief] | Research Reconciliation rows 1-4; CTO-F1..F5 | mapped |
| 4 | "move `scheduled_egress_injector_watch` out of `local.cron_monitor_alert_unrouted` into `sentry_alert.cron_monitor_failure.monitor_ids`" [brief] | Deliverable B, `cron-monitor-alerts.tf` | mapped |
| 5 | "regenerate alert-reference.json" [brief] | Deliverable B, artifact regeneration | mapped |
| 6 | "keep five-ledger + C4 count parity" [brief] | Phase 5 gates; AC-9 | mapped |
| 7 | "confirm the monitor exists in Sentry before routing it" [brief] | Research Reconciliation row 6 (Sentry API read); AC-8 Class R | mapped |
| 8 | "dark, FLAG_CREDENTIAL_BROKER remains 0, zero legal/DPIA triggers, zero policy widening — PR-3e stays separate" [brief] | AC-11 trigger-path diff check; Non-goals | mapped |
| 9 | "If any read succeeds, fix it before the flag goes on." [issue #13946 item 4] | A2 verdict semantics; #13946 blocking private-pair line; OP-SCOPE-PRIVATE | mapped |
| 10 | "Record only the outcomes, the run id and the date." [issue #13946 item 4] | Phase 6 #13946 comment; AC-14 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `.github/workflows/fr-s2-probe.yml` | ask 1 | asked |
| `scripts/fr-s2-probe.sh` | ask 2 ("::add-mask::", "if: always() token revoke") | asked |
| `scripts/fr-s2-fixture-bootstrap.sh` | ask 2 ("one named Jikigai test repo + fork", "dedicated dev-App-only credential") | asked |
| `plugins/soleur/test/fr-s2-probe.test.sh` | — | inferred — justification: the enforcement contract for asks 1-2 (Guards 2-4); without it the L9 rules are prose |
| `terraform-target-parity.test.ts` TR4 rewrite + bash TR4 move out of `scheduled-egress-injector-watch.test.sh` | — | inferred — justification: both suites currently assert zero workflows reference `fr-s2-probe` and would red on ask 1 |
| `S4_SCRIPT_MANIFEST` row | — | inferred — justification: fail-closed registry that reds CI when a `bearer-curl.sh` consumer is unregistered |
| `cron-monitor-alerts.tf`, `alert-reference.json` | asks 4-5 | asked |
| `cron-monitors.tf` prose, `sentry-monitor-iac-parity.test.ts` inversion | — | inferred — justification: the parity test pins the unrouted state and would red on ask 4; the prose would lie |
| `workflow-consumer-census.tsv`, `suite-durations.tsv`, `suite-shard-legs.tsv` | — | inferred — justification: fail-closed registries for any new suite reading `.github/workflows` |
| Archived PR-3b2 `decision-challenges.md` Superseded marker | — | inferred — justification: CLO-Q1 requires the L9a supersession record (legal enforcement contract) |
| #13946 checklist lines + outcome comment | ask 9, ask 10 | asked |
| Mint scope fail-closed (Guard 4), inconclusive verdict | ask 2 + ask 9 | asked (CLO-Q4.2; prevents a misread "safe") |

### Split Assessment

- Subsystems touched: 5 roots: `.github`, `scripts`, `plugins/soleur`, `apps/web-platform`, `knowledge-base`
- Planned files: 15 | Estimated changed lines: ~750 (probe ~250, bootstrap ~150, test ~250, workflow ~60, rest ~40)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The subsystem-root count exceeds the threshold, but the `knowledge-base` and ledger roots are bookkeeping. Deliverable B is ~20 functional lines and is the second half of a rule PR 1 already started. Splitting it out would add a merge-queue and apply cycle for no isolation gain (precedent: OP-1 consolidation in PR 1).

## Non-Goals

- Private-network FR-S2 measurement, org policy changes, App consent on private repos (OP-SCOPE-PRIVATE; #13946 blocking).
- The SHA-reachability fix in `server/credential-broker/` (would trigger CLO PR-3b2 re-screen; PR-3e or later).
- ADR-325 amendment (CTO-F7).
- Fixing the pre-existing `kb-drift.tf` inheritance comment (filed as an issue in Phase 0.3).
- Anything flag-on (PR-4), PR-3e read-surface widening, Gate C-5.

## Operator Holds

- Hold: Operator-authorizes: merge PR #14350 (squash, auto-merge, head-pinned arm block shown at ship). Merging adds `.github/workflows/fr-s2-probe.yml` (HOLD-MERGE; tracked on #14394). Amended 2026-12-20 (SHIP-AC8-R2): the Sentry routing was reverted, so merging no longer changes the live alert.

The bootstrap go (OP-GO-BOOTSTRAP, `scripts/fr-s2-fixture-bootstrap.sh all`) is deliberately not listed here: per Phase 0.2 it gates only the post-merge probe dispatch, not this merge. It is tracked on #14394 and in the PR body.

## Acceptance Criteria

### Pre-merge

- [ ] **AC-1 Workflow shape.** `.github/workflows/fr-s2-probe.yml` exists. `on` is exactly `workflow_dispatch` with no inputs. Top-level `permissions: {}`, job `permissions: {contents: read}`. The probe step runs `scripts/fr-s2-probe.sh measure`, and the always() step runs `scripts/fr-s2-probe.sh revoke`. The file does not contain `actions/sentry-heartbeat`, `api.resend.com`, `notify-ops-email` or the iron/proxy token. Single job `probe` with `environment: fr-s2-probe`, `timeout-minutes: 25` (measure step 20, revoke step 2; amended at ship), `concurrency` group `fr-s2-probe`. Pinned `actions/checkout` with `persist-credentials: false`. No `upload-artifact`, no `actions/cache`, no `.test.sh` named. The final step has `if: always()` and revokes. `bash scripts/lint-workflows.sh` passes (Guards 1-3).
- [ ] **AC-2 TR4 rewritten (both copies).** `terraform-target-parity.test.ts` rewrites the TR4 test in place under one `test(`. `TEST_FLOOR` stays 600 and a `//` ledger line is added. The test always runs the YAML pass (raw hits ⊆ YAML hits), is case-insensitive, flags `${{`-templated environments, normalizes the `on` triggers with `toEqual(["workflow_dispatch"])`, and asserts the binder set is `["fr-s2-probe.yml:probe"]`. The bash copy now lives in `fr-s2-probe.test.sh` and is gone from `scheduled-egress-injector-watch.test.sh`. Both scan `> 20` workflows. Guard 1 mutation rows 1-9 are exercised.
- [ ] **AC-3 Credential containment (CLO-Q1, Q4.7).** The three `FR_S2_*` names occur only inside job `probe` (Guard 2). No `DOPPLER_TOKEN_*`, `doppler` step or repo-level secret is used by the workflow. No Terraform credential resource is added (`git diff --name-only origin/main...HEAD -- ':(glob)apps/web-platform/infra/*.tf' 'infra/github/'` is EMPTY; amended at ship: the unanchored pathspec `*` crossed `/` and matched the `sentry/` routing files, which carry no credential resource).
- [ ] **AC-4 Probe semantics (stub-tested).** `plugins/soleur/test/fr-s2-probe.test.sh` passes every scenario in A4. These include `mint=scope_mismatch` (Guard 4), `mint=unauthorized`, `mint=wrong_app`, `setup=credential_missing|credential_malformed|fixture_drift reason=<enum>`, `control=<i|ii|iii|iv> shape=<shape> failed`, `wiring=unproven` → shape `inconclusive`, the `upload_pack` exclusion line, anon 403 → `verdict=inconclusive` exit 1, `verdict=token_delta` exit 2, `verdict=no_token_delta` exit 0, the verdict precedence table, and `revoke=ok|failed|skipped`. There is also the real-git fork-only-proof case and the static pins against `--filter` and `cat-file -e`. The canary token and PEM never appear in output (Guard 3). Fixtures are synthesized only (`cq-test-fixtures-synthesized-only`).
- [ ] **AC-5 Mask-first ordering (CLO-Q4.3).** In `scripts/fr-s2-probe.sh` the `::add-mask::` of the token is the first statement after the mint response is parsed. A derived Basic value is also masked before use. Test-asserted by order (Guard 3 row 4).
- [ ] **AC-6 Bootstrap (stub-tested).** `scripts/fr-s2-fixture-bootstrap.sh` subcommands `fork|relay|retire|all` are idempotent under stubs. `relay` uses stdin only (an argv-capture stub asserts no secret on argv) and ends with exactly three names. `retire` never calls a repo-delete. The fork commit's `author` and `committer` are the constant `Jikigai FR-S2 fixture <noreply@soleur.ai>`. The script refuses under `xtrace`.
- [ ] **AC-7 Sentry routing.** `scheduled_egress_injector_watch` is in `monitor_ids` (sorted position) and absent from the unrouted map. `cron-monitors.tf` prose is updated. `sentry-monitor-iac-parity.test.ts` asserts routed. `sentry-cron-monitor-routing-parity.test.ts` is green. `alert-reference.json` equals the `sentry-alert-reference-expected-<run-id>` artifact byte-for-byte, and `plan_pr` is green. **Deferred 2026-12-20 (SHIP-AC8-R2):** routing reverted in this PR; moves to the iron-proxy re-pin PR (#14436).
- [x] **AC-8 Sentry Class R (CTO-F8).** Before marking ready, a Sentry API read shows the monitor's first scheduled check-in (2026-12-18 06:17 UTC) as `ok`, quoted in the PR body. If it is `error` or `missed`, the watcher is fixed in this PR, bounded at 2 more scheduled cycles. After that the routing reverts to unrouted, and a follow-up issue is filed (Phase 3). A re-read just before merge shows no open Sentry issue for the monitor (resolved via the API if present). **Resolved 2026-12-20 by the revert arm (SHIP-AC8-R2):** scheduled check-ins read `error` on 2026-12-18T12:46Z and 2026-12-19T12:09Z; the watcher reported true findings (`status=fail`, a newer upstream release, two open upstream advisories, and fixable critical (2) and high (55) image findings). Routing reverted to unrouted; follow-up #14436, blocking flag-on on #13946. The pre-merge "no open Sentry issue" re-read no longer applies: the monitor is unrouted, so an open issue pages no one, and #14436 owns resolving it when it routes the monitor.
- [ ] **AC-9 Parity unchanged.** `bash plugins/soleur/test/c4-count-parity.test.sh` green. `function-registry-count.test.ts` and `sentry-monitors-audit.sh` self-check green (no count moved).
- [ ] **AC-10 Ledgers.** A `scripts/workflow-consumer-census.tsv` row exists for `plugins/soleur/test/fr-s2-probe.test.sh` and `scripts/workflow-consumer-suites.sh --census-check` passes. `suite-durations.tsv`/`suite-shard-legs.tsv` rows are generated by `regenerate-shard-manifest.py --incremental --write`. `lint-orphan-test-suites.sh` passes. `tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh` lists `scripts/fr-s2-probe.sh` in `S4_SCRIPT_MANIFEST`, and the S3 workflow population is unchanged. `guard-vacuity-floor.test.sh` is green after the TR4 case move. Census line 43's reason text is updated.
- [ ] **AC-11 Dark and trigger-free (CLO-Q2, TR6).** `git diff --name-only origin/main...HEAD` contains no path under `apps/web-platform/server/`, `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `apps/web-platform/lib/legal/` or `knowledge-base/legal/`, and no `egress-*`, `agent-env.ts`, `feature-flags/server.ts` or `infra/vector.toml`. Doppler `FLAG_CREDENTIAL_BROKER` is read as `0` in `dev` and `prd` (read-only).
- [ ] **AC-12 L9a record.** This branch's `decision-challenges.md` carries CLO-Q1..Q4. The archived PR-3b2 `decision-challenges.md` has the Superseded marker after the L9 table. `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md` is untouched.
- [ ] **AC-13 Operator go recorded.** Either the PR body quotes the `FR_S2_BOOTSTRAP fork=… relay=ok names=3` lines from an agent run made after the operator's typed go, with the commit-author check output, or the PR body carries `- Hold: Operator-authorizes: run scripts/fr-s2-fixture-bootstrap.sh all` AND an `action-required` tracking issue, linked from #13946, names that command and the Phase 6 steps it unblocks. The go is asked only after the bootstrap's stub tests are green.

### Post-merge (agent-run)

- [ ] **AC-14 Dispatch and record (CTO-F7, CLO-Q3/Q4.8).** After the Class R reads, the agent dispatches `fr-s2-probe.yml` on `main`, finds the run by `createdAt`, and arms a bounded watch. The reads are:
  - environment secrets = 3 names;
  - environment re-verified: the reviewer, `prevent_self_review=false`, policy `{main}`;
  - fork public, parent correct, author constant;
  - SHA absent from the parent mirror;
  - no apply run is read (amended 2026-12-20, SHIP-AC8-R2: this merge matches neither apply workflow's `on.push.paths` (no `apps/web-platform/infra/` file, no filter-listed `tests/scripts/lib/` file, no apply workflow yml), so neither apply workflow fires);
  - no prior completed `scope=public_pair` comment, unless it was inconclusive.

  Non-success outcomes follow the Phase 6 branches. After the operator's environment approval and run completion, it posts ONE #13946 comment containing only the `FR_S2 …` outcome lines, the run id, the date and the sentence "public pair: harness validation; FR-S2 not discharged; private pair outstanding".
- [ ] **AC-15 Revoke observed.** The run log shows `FR_S2 revoke=ok`. A `revoke=failed` run still gets its measurement posted with the non-secret `expires_at` (at most 1 h), and an issue is filed for the revoke failure.
- [ ] **AC-16 Live routing.** The live `cron-monitor-failure` alert binds the egress-injector watch detector (Sentry API read or `scripts/sentry-alert-live-fidelity.sh`). **Deferred 2026-12-20 (SHIP-AC8-R2):** no routing in this PR; moves to #14436.
- [ ] **AC-17 #13946 checklist.** #13946 carries the blocking "FR-S2 private pair (needs CLO L9b, OP-SCOPE-PRIVATE)" line. That line names the reuse edits: the constants blocks in both scripts, `visibility=private`, re-pinning Guard 1's binder, the five visibility-bound mechanisms (review ARCH-1), and a private-read credential (ADR-325 note). It also carries the end-of-life line: "when item 4 closes (both pairs): `scripts/fr-s2-fixture-bootstrap.sh retire`, then one PR deleting `fr-s2-probe.yml`, both scripts and `fr-s2-probe.test.sh`, restoring TR4 to zero binders and dropping their census and shard rows; keep the fork". The Encryption Posture `expires_on: 2027-03-17` is a dated #13946 checklist line too.
- [ ] **AC-18 Alert content (CLO-Q4.12).** The routing change adds no custom message, tag or field to `sentry_alert.cron_monitor_failure`. Its email carries only Sentry's monitor name and status, and goes to the existing operator-only `issue_owners -> ActiveMembers` target. The diff of `cron-monitor-alerts.tf` is exactly the moved label, the removed unrouted entry and its comment. **Not applicable 2026-12-20 (SHIP-AC8-R2):** `cron-monitor-alerts.tf` no longer changes in this PR.

## Test Scenarios

- Given empty `FR_S2_GITHUB_APP_PRIVATE_KEY`, when the probe runs, then `FR_S2 setup=credential_missing`, exit 1, no network call (unit, stubbed).
- Given a mint response with `contents: write`, when the probe runs, then `FR_S2 mint=scope_mismatch`, no `read=` line, the token file is left for revoke, and the revoke step prints `revoke=ok` (unit).
- Given a stub returning 401 on mint, then `FR_S2 mint=unauthorized`, `revoke=skipped` (unit).
- Given the fork stub reports `visibility=private`, or a parent other than `jikig-ai/mu1-fixture`, or an author other than the constant, or the SHA on a parent ref, then `FR_S2 setup=fixture_drift reason=<enum>` naming the bootstrap script (unit).
- Given anon returns 403 with `x-ratelimit-remaining: 0` while the token returns 200, then `verdict=inconclusive`, exit 1, never `token_delta` (unit).
- Given the token returns 200 and anon returns 404 on `blob`, then `verdict=token_delta`, exit 2 (unit).
- Given token and anon both return 200 on all shapes, then `verdict=no_token_delta scope=public_pair discharged=false`, exit 0 (unit).
- Given control (ii) `parent_reachable` with the token fails (token not wired), then that shape is `inconclusive`, never `not_readable` (unit).
- Given the token leg returns `x-ratelimit-limit: 60` (token silently dropped) while every read succeeds, then that shape is `wiring=unproven` → `inconclusive`, never `no_token_delta` (unit).
- Given shape verdicts {no_token_delta, not_readable, token_delta, inconclusive}, then the run verdict follows the precedence `token_delta` > `inconclusive` > `no_token_delta` > `not_readable` (unit, table-driven).
- Given a real local `file://` parent with `uploadpack.allowAnySHA1InWant` and an unreachable commit, the fork-only proof (full mirror + `rev-list --all`) reports it absent. This is a real-git test, not a stub (integration, local). Its promisor-fetch half was cut by CTO D4 and replaced by static pins against `--filter` and `cat-file -e`.
- Given a REST 200 whose body `.sha` differs from the requested SHA, then the read is not counted as success (unit).
- Given a parent deny on the first try and success on the second, then the recorded result is success (retry), and the scenario log shows at most 3 attempts (unit).
- Given an existing `fr-s2/fork-only.txt` with the fixed prefix and a different nonce line, when `fork` re-runs, then it skips the commit (zero mutating calls) rather than aborting `unexpected_file` (unit).
- Given `relay` and an empty Doppler value, then no `gh secret set` call is made at all, because validation comes before the write (unit, call-log stub).
- Given a canary token and PEM injected into stubs, across all scenarios, neither appears in stdout/stderr (unit, property over the scenario set).
- Given the bootstrap is run twice, the second run makes zero mutating `gh` calls (unit, call-log stub).
- Given `relay` is run, the argv log of the `gh`/`doppler` stubs contains no secret value (unit).
- Given the real tree, the TR4 inverted guards and Guard 2 pass. Given each mutation in Guards 1-2, they fail (unit, mutation rows in-suite).
- Given the routing move, `sentry-cron-monitor-routing-parity` and `sentry-monitor-iac-parity` pass, and `plan_pr` reference gate passes after regeneration (integration, CI).
- Post-merge: `gh workflow run fr-s2-probe.yml --ref main`, then `gh run watch <id>` reaches `completed` with `FR_S2 revoke=ok` (integration, live, operator-approved).

## Dependencies & Risks

- **Doppler/gh sessions for the bootstrap:** the operator's local CLIs must be logged in. The script checks `gh auth status` and `doppler me` and fails closed.
- **git smart-HTTP auth:** the probe uses `Basic base64(x-access-token:<tok>)` only (masked), the documented form for installation tokens over git HTTPS. Whether a junk credential is rejected on a public repo is measured in Phase 0.1. If it is not rejected, `upload_pack` is reported separately as `wiring=unproven` and is excluded from the run verdict (A2 control ii-w).
- **Anonymous rate limits on shared runner IPs** → the `inconclusive` verdict. Re-dispatch later.
- **Reviewer never approves** → the run waits; a pending environment approval can sit for up to 30 days, and `timeout-minutes` does not count it. The agent's Monitor until-loop is bounded at 24 h. After that it runs `gh run cancel`, posts nothing to #13946, and re-asks. A rejected approval counts as "not run".
- **Watcher first run fails** (AC-8) → fix in this PR before ready.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- Do not read `FR_S2 verdict=no_token_delta` as "FR-S2 passed". It is public-pair harness validation only (CLO-Q3). Every record must carry `discharged=false` and the CLO sentence.
- Never pass the PEM, the JWT or the installation token on argv (`bc_curl` stdin config, `GIT_CONFIG_*` env). Never `set -x`. Mask the derived Basic value too.
- Do not hand-author the Sentry detector id in `alert-reference.json`. Take the CI artifact byte-exact.
- Do not add a Doppler branch config "for narrowness". Branch configs inherit their root (measured).
- `fr-s2-probe.yml` cannot be dispatched before merge: GitHub requires a `workflow_dispatch` file on the default branch (PR #2717). Pre-merge proof is the stubbed suite only; the live run is post-merge (AC-14). Never plan a temporary dispatch workflow.
- Guard 2 is a thin pin by CTO ruling (D3). Do not grow it into a per-spelling census (#10341) unless a real binding shows the platform's environment-secret scoping can be bypassed.
- `scripts/fr-s2-probe.sh` does NOT use the closed-environment re-exec (#12846 targets hostile-edit hardening of a broad agent environment). It uses step-level `env:` plus `unset` after the secrets are consumed. State that residual in its header.
- Never use a partial clone (`--filter`) or `git cat-file -e` on a promisor remote in the fork-only proof: it lazily fetches through the parent's upload-pack, which is the read being measured (advisor consult, reproduced).
- Never write the iron/proxy token, `actions/sentry-heartbeat`, `api.resend.com` or `notify-ops-email` in any new file, comments included. Plain-text greps (`iron-proxy-image-pin.test.ts`, C4 parity rows C1/C7) count them.
- Cite content anchors (test names, step names), never line numbers, in code comments and PR text (`cq-cite-content-anchor-not-line-number`). The line numbers in `## Research Insights` are plan-time navigation aids only.
- `gh api` sends `Authorization: token`, not `Bearer`, so the App JWT calls must go through `bc_curl` (`probe-github-app-mint.sh` header note).
