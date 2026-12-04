---
title: "fix: replace the admin-scoped Actions event policy probe with a CLA run-outcome check"
type: fix
date: 2026-12-04
slug: fix-cla-startup-failure-drift-check
branch: feat-one-shot-13520-cla-startup-failure-check
issue: 13457
closes: 13457
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: aggregate pattern
draft_pr: 13526
---

# fix: replace the admin-scoped Actions event policy probe with a CLA run-outcome check

## Overview

The infra/github leg of the twice-daily drift workflow runs a live probe of the repository
Actions event policies. The probe's GET needs a GitHub App token with Administration write,
so with the read-only grant it was given it returns 403 and reports `unverifiable` on every
run. The CTO ruling on #13520 removes that probe and replaces it with an outcome check: read
recent `pull_request_target` runs of the two CLA workflows with the job's own `GITHUB_TOKEN`
(`actions: read`) and treat any `startup_failure` as drift. This plan carries that ruling
through the workflow, its tests, the local policy script's text and the docs.

PR body rules: the body says `Closes #13457` and never names #13520. After merge, #13520 is
closed by a comment (its auto-close step is one of the steps this PR deletes, so nothing
else will ever close it).

`lane: cross-domain` is the default: no `spec.md` exists for this branch (one-shot entry).

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality on this branch | Plan response |
|---|---|---|
| "Fix the header and remedy text [of `scripts/apply-actions-event-policy.sh`] that claims administration:read is enough" | The script header (L1-53) names no permission at all. It says `--check` is "The only mode automation runs" and that "the drift workflow writes [the token file] under umask 077" — both become false. The `administration:read` claims live in `infra/github/README.md` L271 and L349, the drift issue's Next Steps (workflow L1774, deleted with the step), `model.c4` L778 and L873, and the G7f census comment (L2251-2253). | Phase 4 rewrites the script header's two stale sentences and adds the Administration-write requirement there; Phase 5 fixes every other site. |
| "the C4 model if it names the probe" | It does: two edge descriptions in `model.c4` (L778, L873), mirrored in the generated `model.likec4.json` (L2295, L2849). `views.c4` and `spec.c4` do not. | Edit both edges, then regenerate the JSON with `bash scripts/regenerate-c4-model.sh` (the freshness test byte-diffs it). |
| Step 2: "Set census G7f ... back to 4" | `g7f_n != 5` at L2354, message at L2355, history comment L2247-2253. `CHECK_GIT` (L197) is true in a worktree too (`.git` is a file there and still exists), so a local run enforces G7f. | Change both literals, append a dated `5 -> 4` history line, rewrite the "exactly five callers" sentence. |
| Step 3: "drop the probe pins and pin the new step" | T4 (37 rows + 2 controls) and T5 (9 rows) pin the probe; the reporter-position loop names `Create or update Actions event policy issue`; floors are `t4_rows >= 37` and total `>= 56`. | Replace T4/T5 with T4'/T5' for the new step, filer and close arm; re-derive both floors from the new row count. |
| Ruling: "Add a CLA run-outcome step" (one step) | The CTO's follow-up rulings add a dedicated filer, a close-on-recovery arm and a script with its own test. | Recorded below as `Ruled by CTO agent, 2026-12-04` rows; they refine the step, they do not re-litigate it. |
| (not in the brief) | `.github/workflows/ci.yml` L941-943 says "The live side is the twice-daily `--check` on the infra/github leg". | Added to Files to Edit (a stale claim the sweep must reach). |

## Research Insights

**Premise validation (Phase 0.6).** #13457 is OPEN (`priority/p3-low`, `type/feature`,
`deferred-scope-out`) and is the issue this PR closes. #13520 is OPEN; it is the drift
workflow's own auto-filed issue (`infra: Actions event policy check unavailable
(jikig-ai/soleur)`, verdict `unverifiable`, `http=403`, run 47282951228), and its CTO comment
is the ruling this plan implements. #13480 is OPEN (CLA migration off `pull_request_target`,
out of scope). #13446 merged 2026-12-03 (commit `132fcbd601`). Collision pre-check: #13520 is
named only by this branch's own draft PR #13526 (expected); #13457 by nothing. Draft PR
#13416 touches `tests/scripts/test-infra-privileged-tier-census.sh` for an unrelated row (a
rebase conflict is possible; its rows are not touched here). Every cited path exists on this
branch. No ADR rejected an outcome-based check (grep of `decisions/` for `startup_failure`
returns only unrelated ADR-031/ADR-270 lines).

**Live API measurements (2026-12-04, `gh api`, read-only):**

- `GET repos/jikig-ai/soleur/actions/workflows/cla.yml/runs?event=pull_request_target` runs at
  about 8 runs/hour per workflow; cla-evidence is similar.
- At 08:36Z the 8 newest cla.yml `pull_request_target` runs were all `status: queued`,
  `conclusion: null`. With `-f status=completed -F per_page=5` the read returned completed
  runs (newest 08:09:50Z, `total_count` 2500). So an unfiltered "latest" read routinely sees
  only in-flight runs.
- The server-side `status=startup_failure` filter works on the per-workflow endpoint
  (`total_count` 87 each). By day: 33 on 2026-11-09, 3 on 2026-11-16, 51 on 2026-12-03 (last
  2026-12-03T10:00:17Z). Three separate incidents in a month; the 11-16 one was 3 runs.
- `created=>=<ISO>` combines with both filters (`...&created=>=2026-12-03T12:00:00Z` → 0).
- A `startup_failure` run is `status: completed` at creation, `event: pull_request_target`, with
  the base-branch workflow path and `0s` duration.
- A read of a non-existent workflow file is HTTP 404 and `gh api` exits 1; `gh` prints the
  status on stderr as `(HTTP nnn)`.
- `gh run list -R jikig-ai/soleur -w cla.yml -e pull_request_target -s startup_failure -L 3`
  (run 2026-12-04T08:43Z) printed `completed startup_failure CLA Assistant ...
  pull_request_target 47081670491 0s 2026-12-03T10:00:17Z` as its first line — the exact
  command the issue remedy text uses works.

**Prior art on main:**

- `.github/workflows/merge-queue-stall-check.yml` `fetch_runs()` / `has_mg_history()` (around
  L295-350): `gh api -X GET ... -f event=... -f created=">=${since}" -F per_page=100
  </dev/null`, `rc=0; out=$(...) || rc=$?`, numeric check on `total_count`, read failure kept
  distinct from "no runs".
- `plugins/soleur/scripts/required-absent-startup-failure.sh`: per-PR startup_failure reader;
  rc-checks every read and never parses partial stdout. Its "a newer run supersedes" logic is
  right for a per-PR "stop now?" question and deliberately not carried over (ruling B).
- `.github/workflows/apply-web-platform-infra.yml` L1467-1472: job-level `permissions:` that
  restates `contents: read` beside `actions: read`, with the "a job-level block REPLACES the
  workflow-level one" comment.
- The deleted probe itself (workflow L1490-1837): verdict-split filer with fail-closed dedupe
  (`# dedupe: fail-closed` comment shape, L832/L1090), fail-open close arm, `always() &&`
  reporters. The new filer and close arm reuse that skeleton with one title.
- `scripts/apply-actions-event-policy.sh` L56-58: the #7797 xtrace refusal every
  credential-handling script needs (`lint-shell-trace-credential-refusal.py` enforces it);
  L141 `http_class()` parses gh's `(HTTP nnn)` stderr line into `http=<code>`.

**Institutional learnings applied:**

- `knowledge-base/project/learnings/integration-issues/2026-12-03-github-pull-request-target-default-block-is-lifted-repo-wide-by-any-policy.md` — any one policy lifts the default block repo-wide, so the policy GET says little; the run outcome is the real signal. L44-46 still claims the twice-daily `--check`; this PR corrects it.
- `knowledge-base/project/learnings/2026-12-03-absent-required-cla-check-reads-as-idle-queue-wait.md` — absence of a signal must never read as clean (drives the `no-evidence` verdict).
- `knowledge-base/project/learnings/workflow-patterns/2026-11-17-merge-queue-ate-byte-headroom-and-cla-startup-failure-needs-reopen.md` — filter the run list by event; a `startup_failure` PR needs a reopen to recover.
- `knowledge-base/project/learnings/2026-07-27-the-safety-rationale-i-wrote-was-false-and-the-gate-it-justified-failed-open-three-ways.md` and `2026-09-20-i-verified-by-reading-and-the-gate-that-mattered-failed-open.md` — a jq error in a negative search must map to unverifiable; drive every arm; `rc=$?` after a pipe reads the last stage.
- `knowledge-base/project/learnings/2026-09-09-a-uniform-verdict-across-implausible-inputs-is-the-instrument-not-the-data.md` and `2026-10-23-timeout-record-satisfies-verdicts-in-both-directions.md` — fixtures need a must-be-unverifiable control; an empty response must not satisfy the clean arm.
- `knowledge-base/project/learnings/2026-05-18-vendor-cron-heartbeat-silent-fail-pattern.md` — every reporter carries `always() &&`.
- `knowledge-base/project/learnings/2026-06-12-detector-cron-must-route-its-own-self-failure-ops-and-register-new-sentry-alert-in-apply-target.md` — the detector's own failure (unverifiable) routes to the same issue/email/Sentry as its finding.
- `knowledge-base/project/learnings/integration-issues/2026-05-04-claude-code-action-app-token-lacks-actions-write.md` and `2026-03-16-github-actions-workflow-dispatch-permissions.md` — a declared `permissions:` block makes every unlisted scope `none`.
- `knowledge-base/project/learnings/best-practices/2026-07-04-bash-yaml-drift-guard-must-mutation-test-fail-open-and-allow-trailing-comments.md` — mutation-test the fail-open shapes, not only deletion.

**Other gates found by research (not in the brief):**

- `plugins/soleur/test/terraform-drift-sentry-leg.test.sh` L95-112 extracts and runs the
  `Prepare email content` body (only `MATRIX_DIR` is asserted from its env). It must stay
  green after the env swap.
- `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts` L452-482 and
  L541-561 pin the drift-check `Sentry check-in (final)` count and that the enforce step stays
  last. It is a vitest file (`apps/web-platform/bunfig.toml` blocks bun discovery). The new
  steps go before the email/Sentry steps, so the enforce step stays last.
- `.claude/hooks/grep-q-pipe-guard.test.sh` pins `PJ_TRIPLES=432` (producer→stub triples). The
  new suite stubs `gh` (and `jq` for the jq-failure row), so the count can move regardless of
  the step body. Recompute with the command documented at that file's L2031 and update the pin
  (or add the documented exempt row) in the same PR.
- New `scripts/*.test.sh` suites need: a `scripts/suite-durations.tsv` row (first), then
  `python3 scripts/regenerate-shard-manifest.py --incremental --write` for
  `scripts/suite-shard-legs.tsv`, an explicit `run_suite` line in `scripts/test-all.sh` (L5903
  shows the sibling), and an `AFFECTED_SCRIPTS_CLA_STARTUP_FAILURE_CHECK_PATHS` entry in
  `scripts/lib/test-affected-paths.sh` that lists `scripts/actions-event-policy-canonical.json`
  (the canonical pin must re-run when only the canonical changes, e.g. #13480).
  `scripts/lint-orphan-test-suites.sh` must stay green.
- `python3 scripts/lint-trap-tempfile-ownership.py` (rule c, added lines) applies to both new
  `.sh` files: each `mktemp` needs an owning EXIT trap, and the test's trap is registered before
  `source test-helpers.sh`.
- `scripts/lint-gh-dedupe-shape.py` ratchets `gh issue list` captures; the new filer keeps the
  `# dedupe: fail-closed` comment.
- Merging mutates nothing in production: `apply-github-infra.yml` fires only on
  `infra/github/*.tf`, `infra/github/.terraform.lock.hcl`, the marketplace manifest JSON and the
  destroy-guard filter; the README edit matches none of them.
- Functional-overlap check: no community skill/agent covers this (two weak `github` hits,
  skipped).

**CLAUDE.md conventions applied:** no new `AGENTS.md` rule; `hr-github-app-auth-not-pat`
(the check uses `GITHUB_TOKEN`; the local `--check` uses a short-lived user token, not a
stored PAT); `cq-silent-fallback-must-mirror-to-sentry` (every non-clean verdict reaches
Sentry `error`); `hr-observability-layer-citation`; `cq-assert-anchor-not-bare-token` (absence
pins anchor on exact ids).

**Property List (Phase 0.6b):**

- P1. A `pull_request_target` CLA run that ends `startup_failure` reaches the operator through
  the infra-drift issue, the ops email and the Sentry heartbeat within one drift cadence.
- P2. A check that could not read the evidence never reports clean.
- P3. The drift job holds no admin-scoped credential for this purpose.
- P4. Every repo surface that describes the live Actions-policy check describes what runs.
- P5. A maintainer can still compare live policies with the canonical locally.

**Cut List (Phase 0.6b and plan review):**

- App-token mint for the drift leg → P3 → cut; `GITHUB_TOKEN` with `actions: read` covers the
  read (the runs endpoint is the Actions API).
- Live `--check` in automation → no property after the ruling (the policies are not the
  boundary; the required lint is) → cut; P5 is kept by the script staying for local use.
- Generic `infra: drift detected in github` issue as the channel → P1 → not reused; its
  remedy says `terraform apply` and it never auto-closes (F5).
- Token file + `env -i` hand-off → no property (the threat model was the deleted admin token;
  the workflow already hands `github.token` to 15 steps via `env:`) → cut (C1).
- Runtime `retired` verdict + runtime canonical read → the "degrade honestly" ask is met by the
  always-on CI pin plus `no-evidence`/`unverifiable` → cut (C2).
- Verdict-split titles + retitle branch → the body carries the verdict → cut to one title (C4).
- `--paginate` + `jq -s` window read → the question is "does one exist" → `per_page=1` +
  `total_count` (mechanical).
- Marker/exit-code agreement check → the exit code is the single machine channel; the
  `verdict=` line is for people (mechanical, CTO rider b).
- Copied gh-env hardening and path sanitizer → printed paths come from the `WATCHED` constant
  → cut; `GH_HOST=github.com` and the xtrace refusal stay.
- CODEOWNERS rows → `* @deruelle` (`.github/CODEOWNERS:11`) covers the new files and that
  block is routing text only → cut.

## Decisions (CTO rulings, 2026-12-04)

The core design is the #13520 ruling and is not re-opened. Full rows, including superseded
ones, are in
`knowledge-base/project/specs/feat-one-shot-13520-cla-startup-failure-check/decision-challenges.md`
(`technical-ruling-gate.sh --branch` passes on it). The effective design:

| # | Fork | Effective ruling |
|---|---|---|
| F1 / C5 | Look-back shape | Drift if a `startup_failure` exists in the 26h window (server-side `event`+`status`+`created` filters) OR the newest COMPLETED `pull_request_target` run concluded `startup_failure`. The second arm costs no extra read (the run is fetched for staleness) and covers a persistent failure followed by >26h with no new PRs. |
| F2 / C5 | Constants | `WINDOW_HOURS=26` (two 12h cadences + 2h), `STALE_DAYS=7`; `LATEST_N` retired (latest read is `per_page=1`). Constants pinned by test. |
| F3 / A / C3 | Zero/stale evidence | Verdict `no-evidence` (exit 3) when a watched workflow has zero completed `pull_request_target` runs or its newest completed one is older than 7 days. Same issue/email/Sentry route as `unverifiable`, but its own verdict: the issue body's first line reads `CLA checks may not be running: no completed pull_request_target run for <path> since <ts>`. |
| F4 / C2 | Trigger migration | No runtime canonical read. The test pins `WATCHED ⊆ canonical includes` (shape-checked first); the suite is always-on, so #13480 cannot merge without editing this check. The pin's failure message carries the removal checklist. |
| F5 / C4 | Issue channel | Dedicated filer, one title `infra: CLA pull_request_target startup_failure check (jikig-ai/soleur)`, verdict on the body's first line and in each comment, fail-closed dedupe on that exact title, continue-on-error; a clean-only close-on-recovery arm. Not folded into the generic terraform issue; does not match #13520's old title. |
| F6 | `actions: read` placement | Job-level `permissions:` on `drift-check` = exactly `{contents: read, issues: write, actions: read}`; workflow level unchanged; exact map pinned by test. |
| F7 / C1 | Logic location + token | `scripts/cla-startup-failure-check.sh` + its own fake-`gh` test; the workflow step is a thin rc→verdict wrapper. Step `env: GH_TOKEN: ${{ github.token }}`, invoked as `GH_REPO="$GITHUB_REPOSITORY" bash ...`; empty `GH_TOKEN` → `unverifiable` before any `gh` call; xtrace refusal kept. |
| F8 | Sentry mapping | `drift`, `no-evidence`, `unverifiable` → `error` (step fails); `clean` → `ok`, via `(matrix.directory != 'infra/github' \|\| steps.cla_startup_failure.outcome == 'success')`. |
| A | Latest read filter | `status=completed` on the latest read; every returned run must be `completed` (else `unverifiable`); zero completed → `no-evidence`, never clean. |
| B | "Newer success supersedes" | Rejected: it would have hidden the 2026-11-16 incident; the window exists to catch short incidents; a close up to 26h after a fix is accepted. |
| riders | Mechanical | Window `total_count`/`workflow_runs` disagreement → `unverifiable`; exit code is the only machine channel; absence pin anchors on the four step ids and four `POLICY_*` names; `head_sha` must match `^[0-9a-f]{40}$` else `<invalid>`. |

Deferred (CTO, "not covered here"): `dev-ledger-reconcile.yml` is the other
`pull_request_target` workflow and is not watched. Tracked as #13528 (milestone Post-MVP /
Later) with a revisit trigger. Not filed: a backlog of `queued` CLA runs that never start is
a different failure, seen here only through the 7-day `no-evidence` path; the CTO left a
follow-up to judgement, and the measured queue (11 minutes at 08:36Z) is normal runner lag,
so no issue is filed.

## Proposed Solution

### The script: `scripts/cla-startup-failure-check.sh`

Read-only. One job: decide one verdict for the CLA pair from four GitHub reads.

- **Header and safety.** `set -uo pipefail`; the #7797 xtrace refusal (`exit 78`) copied from
  `scripts/apply-actions-event-policy.sh` L56-58; `export GH_HOST=github.com`. `GH_TOKEN` read
  from the environment; empty or unset → `unverifiable` before any `gh` call. `GH_REPO`
  required and non-empty, else `unverifiable`. The token is never printed.
- **Constants (top of file, pinned by test):** `WINDOW_HOURS=26`, `STALE_DAYS=7`,
  `WATCHED=(.github/workflows/cla.yml .github/workflows/cla-evidence.yml)`.
- **Inputs:** `GH_TOKEN`, `GH_REPO`, `NOW` (epoch seconds, default `date -u +%s`; test seam).
- **Scratch and exit.** One `mktemp -d` scratch dir; ONE EXIT trap `on_exit` that removes it
  and, when the `FINISHED` flag set by `finish()` is unset, prints `verdict=unverifiable` and
  exits 2 (keyed on the flag, never on `$?`).
- **Per watched workflow `p`** (basename `b`):
  1. Window read: `gh api -X GET "repos/$GH_REPO/actions/workflows/$b/runs" -f
     event=pull_request_target -f status=startup_failure -f "created=>=$SINCE" -F per_page=1
     </dev/null` → stdout file, stderr file; rc-checked. `SINCE` = `NOW - WINDOW_HOURS*3600`
     as `%Y-%m-%dT%H:%M:%SZ` (`date -u -d @...`).
  2. Latest read: same endpoint, `-f event=pull_request_target -f status=completed -F
     per_page=1`.
  3. Shape checks per read (any failure → that read failed): `.total_count` is a number,
     `.workflow_runs` is an array; `total_count > 0` with an empty array, or `0` with a
     non-empty array → failed. Window item must have `conclusion == "startup_failure"` and
     `event == "pull_request_target"`; latest item must have `status == "completed"` and
     `event == "pull_request_target"` (otherwise the server ignored a filter). Every `jq` call
     is rc-checked; a jq error is a failed read, never "zero".
  4. Per-workflow verdict ladder: `drift` if any successful read shows a `startup_failure`
     (window `total_count > 0`, or latest item `conclusion == "startup_failure"`); else
     `unverifiable` if any read failed; else `no-evidence` if the latest read returned zero
     runs or its `created_at` is older than `NOW - STALE_DAYS*86400`; else `clean`.
- **Combine:** highest of `drift > unverifiable > no-evidence > clean` over all watched
  workflows.
- **Output (stdout).** Zero or more finding lines, then exactly one last line `verdict=<v>`
  (for people; the exit code is the machine channel). Finding lines:
  - drift: `cla-startup-failure: drift <path> <ongoing|past>: <n> startup_failure in 26h; newest run <id> at <created_at> head_sha <sha>; ages out at <created_at+26h>` — `ongoing` when the newest completed run itself is `startup_failure`, `past` when only the window hit.
  - no-evidence: `CLA checks may not be running: no completed pull_request_target run for <path> since <ts>` (`<ts>` = the newest completed `created_at`, or `never`).
  - unverifiable: `cla-startup-failure: unverifiable <path>: <window|latest> read failed http=<code>|shape` (`http=` parsed from gh's `(HTTP nnn)` stderr line the way `http_class()` does; never response bytes).
  - Every response-derived field is validated before printing: run id `^[0-9]+$`, `created_at`
    `^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$`, `head_sha` `^[0-9a-f]{40}$`,
    HTTP code `^[0-9]{3}$`; a mismatch prints `<invalid>`. Paths come from `WATCHED` only.
- **Exit codes:** `0` clean, `1` drift, `3` no-evidence, `2` unverifiable (and any unplanned
  exit via the trap).

### The workflow: `.github/workflows/scheduled-terraform-drift.yml`

1. `drift-check` gains a job-level block (comment: a job-level block replaces the workflow
   block, so `contents` and `issues` are restated):
   ```yaml
   permissions:
     contents: read
     issues: write
     actions: read   # scripts/cla-startup-failure-check.sh reads cla/cla-evidence run lists (#13457)
   ```
2. Delete the header comment L1490-1510 and the steps `actions_event_policy_token`,
   `actions_event_policy`, `actions_event_policy_issue`, `actions_event_policy_close`.
3. Add, directly before `Ensure infra-drift label exists` (the contract; wording of comments
   may differ):
   ```yaml
   - name: CLA pull_request_target startup_failure check
     id: cla_startup_failure
     if: always() && matrix.directory == 'infra/github'
     timeout-minutes: 3
     env:
       GH_TOKEN: ${{ github.token }}
     run: |
       report="${RUNNER_TEMP}/cla-startup-failure.txt"
       rc=0
       GH_REPO="$GITHUB_REPOSITORY" bash "${GITHUB_WORKSPACE}/scripts/cla-startup-failure-check.sh" > "$report" || rc=$?
       cat "$report" || true
       case "$rc" in
         0) verdict=clean ;;
         1) verdict=drift ;;
         3) verdict=no-evidence ;;
         *) verdict=unverifiable ;;
       esac
       printf 'verdict=%s\n' "$verdict" >> "$GITHUB_OUTPUT"
       step_rc=0
       if [[ "$verdict" != clean ]]; then
         printf '::error::cla-startup-failure-%s: see this step log and the infra-drift issue\n' "$verdict"
         step_rc=1
       fi
       exit "$step_rc"
   ```
   The body runs as `bash -e {0}` (no pipefail) and contains no pipe. No `continue-on-error`.
   `exit "$step_rc"` is the single exit line (the T5' exit-0 mutant targets it).
4. Reporters: in the label step, `Prepare email content` and `Email notification
   (drift/error)` `if:`s, replace `steps.actions_event_policy.outcome == 'failure'` with
   `steps.cla_startup_failure.outcome == 'failure'` as a whole top-level disjunct. The generic
   `Create or update drift issue` step is unchanged (it is keyed on the plan exit code / DNS
   equality, L1580, so a CLA failure does not also file a `terraform apply` issue).
5. New filer `Create or update CLA startup_failure issue` (`id: cla_startup_failure_issue`):
   `if: always() && steps.cla_startup_failure.outcome == 'failure'`, `continue-on-error: true`,
   `timeout-minutes: 2`, `set -o pipefail`, `TITLE="infra: CLA pull_request_target
   startup_failure check (jikig-ai/soleur)"`, `VERDICT` from the step output (empty →
   `unverifiable`). Dedupe on that exact title with `# dedupe: fail-closed` (an unreadable list
   declines to create, slug `::error::cla-startup-failure: dedupe query failed`). Body (and each
   comment on an existing issue):
   - line 1 by verdict: drift → `CLA pull_request_target runs were refused at startup
     (verdict drift, <ongoing|past>).`; no-evidence → the report's `CLA checks may not be
     running: ...` line; unverifiable → `The CLA startup_failure check could not read the run
     history (verdict unverifiable). This never means clean.`
   - then the report (`head -c 20000`) and a link to the run;
   - Next Steps (quoted heredoc, never `terraform apply`):
     1. Read the runs: `gh run list -w cla.yml -e pull_request_target -s startup_failure -L 10`
        (and `-w cla-evidence.yml`).
     2. Find the blocked PRs: for each `head_sha` in the report, `gh pr list --search <sha>
        --state open`. A `startup_failure` creates no check run, so each such PR needs the
        recovery in `plugins/soleur/skills/ship/references/ready-run-wait.md` (startup_failure
        bullet) even after the failures stop.
     3. To compare the live Actions event policies with the canonical, run locally with a repo
        admin's own token: `GH_TOKEN=$(gh auth token) bash scripts/apply-actions-event-policy.sh
        --check` (a GitHub App token needs Administration: write for this GET).
     4. `no-evidence` means no CLA run finished in 7 days: contributor PRs may be getting no
        CLA check. `unverifiable` means the read failed (see `http=`). Neither means clean.
     5. See `infra/github/README.md#actions-event-policies`. This issue closes on the next run
        whose verdict is `clean`; `clean` means no new refused starts in 26h, not that no PR
        is still blocked (step 2).
6. New close arm `Close CLA startup_failure issue on recovery` (`id:
   cla_startup_failure_close`): `if: always() && matrix.directory == 'infra/github' &&
   steps.cla_startup_failure.outputs.verdict == 'clean'`, `continue-on-error: true`,
   `timeout-minutes: 2`, fail-open (`::warning::`, never non-zero), closes open `infra-drift`
   issues with the exact title, commenting a link to the run.
7. `Prepare email content`: env `CLA_FAILED`, `CLA_VERDICT`, `CLA_ISSUE_OUTCOME` replace the
   four `POLICY_*`. Subject part: drift → `CLA pull_request_target startup_failure
   (<ongoing|past>) on jikig-ai/soleur` (the word read from the report file with `grep -q`,
   prefix stays `DRIFT` unless another cause sets `ERROR`); no-evidence → `CLA checks may not be
   running (no completed run in 7 days)` with prefix `ERROR`; unverifiable → `CLA
   startup_failure check unavailable` with prefix `ERROR`. Body section `<h3>CLA
   pull_request_target runs (#13457)</h3>` with verdict, issue-step outcome, and the escaped
   report (`head -c 4000`).
8. `Sentry check-in (final)` status: the term becomes `(matrix.directory != 'infra/github' ||
   steps.cla_startup_failure.outcome == 'success')`; rewrite the comment block L1957-1967
   (`actions_event_policy probe` → the CLA run-outcome check).

## Implementation Phases

### Phase 1 — Tests first (RED)

1. Write `scripts/cla-startup-failure-check.test.sh` against Guard 1's mutation matrix. Its
   EXIT cleanup trap is registered before `source test-helpers.sh`. A fake `gh` on `PATH`
   records argv (NUL-separated) and serves fixture JSON keyed by (workflow basename, `status=`
   value); a fake-`jq`-absent row covers jq failure. `NOW` is injected. Fixtures are
   synthesized (`cq-test-fixtures-synthesized-only`). The live canonical pin (WATCHED ⊆ real
   canonical includes, shape-checked first) prints the removal checklist on failure: delete the
   check step, filer and close arm, the three reporter disjuncts and the Sentry term, the
   `actions: read` key (and T4''s exact-map pin), and close any open issue with the CLA title.
2. Rewrite `plugins/soleur/test/terraform-drift-step-order.test.sh` T4/T5 for the new steps
   (T4'/T5', Guard 2) and confirm both suites fail against the current tree.

### Phase 2 — Script and workflow (GREEN)

1. Create `scripts/cla-startup-failure-check.sh` (executable bit) per Proposed Solution.
2. Edit `.github/workflows/scheduled-terraform-drift.yml` per Proposed Solution items 1-8.
3. Register the suite, in this order: add the `scripts/suite-durations.tsv` row (shaped like
   the sibling's); `python3 scripts/regenerate-shard-manifest.py --incremental --write`; add
   `run_suite "scripts/cla-startup-failure-check" bash scripts/cla-startup-failure-check.test.sh`
   next to L5903 of `scripts/test-all.sh`; add
   `AFFECTED_SCRIPTS_CLA_STARTUP_FAILURE_CHECK_PATHS` (script, its test, the canonical JSON) to
   `scripts/lib/test-affected-paths.sh`; recompute `PJ_TRIPLES` with the L2031 command and
   update `.claude/hooks/grep-q-pipe-guard.test.sh` if it moved.

### Phase 3 — Census and test floors

1. `tests/scripts/test-infra-privileged-tier-census.sh`: `g7f_n != 5` → `!= 4` and the
   message; history line `# 5 -> 4 (2026-12-04, #13457 / #13520): scheduled-terraform-drift.yml::drift-check
   no longer mints (its admin-scoped Actions event policy probe was removed; the CLA outcome
   check uses GITHUB_TOKEN with actions: read).`; rewrite the "exactly five callers" sentence
   and drop the drift-job narrow-shape clause from the comment. Touch no other row (#13416).
2. Step-order suite floors re-derived from the measured row count of the new T4'/T5'.

### Phase 4 — Local policy script text

`scripts/apply-actions-event-policy.sh` header: replace "The only mode automation runs" with
"For local use only: no workflow runs this script since #13457 (the drift leg checks CLA
run outcomes instead)"; replace "(the drift workflow writes it under umask 077)" with "(a
caller-created mode-0600 file)"; add an AUTH paragraph containing the exact phrase
`Administration: write even for --check`: "A GitHub App installation token needs repository
Administration: write even for --check (GET /repos/{owner}/{repo}/actions/policies and
.../{policy_id}); with a read grant the GET is HTTP 403 (`unverifiable http=403`, run
47282951228). A repo admin's own token (`gh auth token`) works for --check." Behaviour, exit
codes and the canonical JSON are unchanged; `scripts/actions-event-policy.test.sh` stays green
(it asserts the `http=403` class at L771-772, not the header).

### Phase 5 — Docs and architecture

1. `infra/github/README.md#actions-event-policies`: L271 → "Writes and reads both need
   repository Administration: write for a GitHub App token; a repo admin's user token works
   for a local `--check`."; L281-290 bullet rewritten: the infra/github leg no longer runs
   `--check`; it runs `scripts/cla-startup-failure-check.sh` with `GITHUB_TOKEN`
   (`actions: read`), the title, verdicts (`clean`/`drift`/`no-evidence`/`unverifiable`),
   routing and close-on-recovery; L326-344 residual paths: replace "The gap between probes"
   and "GitHub changing policy semantics" with what the outcome check does and does not see
   (it sees refused CLA starts within 26h and a stopped CLA pair within 7 days; it does not
   compare policy configuration, so a narrowed `dev-ledger-reconcile` policy is unseen,
   #13528), and the "(follow-up: see PR #13446 body)" pointer becomes #13457; L349 comment →
   "Needs a token that can read the policies: a repo admin's `gh auth token`, or an App token
   with Administration: write."; the rollback paragraph's pointer to "the drift issue body"
   (L380-384) is checked and corrected.
2. ADR-032 (`knowledge-base/engineering/architecture/decisions/ADR-032-github-branch-protection-as-iac.md`):
   in the 2026-12-03 addendum, mark the "a twice-daily read-only `--check` ..." clause as
   superseded and append `## Addendum 2026-12-04 (#13457, #13520): the live policy probe is
   replaced by a CLA run-outcome check` — what changed, why (403; Administration write would
   be a standing admin-write mint for a read with no security impact; the policies are not
   the boundary, the required lint is), the outcome check (GITHUB_TOKEN `actions: read`,
   26h window OR newest completed run, `no-evidence` at 7 days), the rejected alternative
   "widen the mint to Administration write", and the revisit trigger with its checklist
   (#13480 migration: remove the check, filer, close arm, disjuncts, Sentry term and
   `actions: read`, close any open CLA issue; GitHub scoping the block per policy would bring
   the configuration comparison back).
3. AP-029 row in `knowledge-base/engineering/architecture/principles-register.md`: replace
   "with a twice-daily read-only `--check` on the `infra/github` leg ..." with "`--check` run
   locally by a maintainer; the `infra/github` drift leg watches the CLA `pull_request_target`
   run outcomes instead (`scripts/cla-startup-failure-check.sh`, #13457)"; Enforcement column:
   "advisory (the drift leg reports CLA `startup_failure`; which workflows may use
   `pull_request_target` is CI-required via `scripts/lint-actions-event-policy.py`)".
4. Learning `knowledge-base/project/learnings/integration-issues/2026-12-03-github-pull-request-target-default-block-is-lifted-repo-wide-by-any-policy.md`:
   correct L44-46 and add a dated section "2026-12-04: the policy GET needs Administration
   write" (the 403 on run 47282951228, the GitHub "Permissions required for GitHub Apps"
   listing, the ruling, the replacement check, and the prevention: verify an endpoint's App
   permission against that page before choosing a mint shape).
5. `knowledge-base/engineering/architecture/diagrams/model.c4` L778 and L873: remove the
   drift-check job from the composite's caller list ("a fourth narrow-source consumer ...",
   "Unlike the three above"), and state on the edge that carries the drift job that the CLA
   outcome check reads run lists with `GITHUB_TOKEN` (`actions: read`) — no new element, no
   new relationship. Then `bash scripts/regenerate-c4-model.sh` and commit
   `model.likec4.json`.
6. `.github/workflows/ci.yml` L941-943 comment: "The live side is the twice-daily `--check`
   ..." → "No automation reads the live policies (#13457); the drift leg watches CLA run
   outcomes, and `--check` is a local maintainer tool."

## Files to Edit

- `.github/workflows/scheduled-terraform-drift.yml` — remove probe (4 steps + header comment + POLICY_* env + 3 `if:` terms + Sentry term + comment L1957-1967); add job-level permissions, the check step, filer, close arm, email arm.
- `plugins/soleur/test/terraform-drift-step-order.test.sh` — drop T4/T5 probe pins and the reporter-loop entry; add T4'/T5'; new floors; header comment.
- `tests/scripts/test-infra-privileged-tier-census.sh` — G7f `5` → `4` (L2354-2355) and comment L2247-2253.
- `scripts/apply-actions-event-policy.sh` — header text only (Phase 4).
- `infra/github/README.md` — Actions event policies section (Phase 5.1).
- `knowledge-base/engineering/architecture/decisions/ADR-032-github-branch-protection-as-iac.md` — addendum (Phase 5.2).
- `knowledge-base/engineering/architecture/principles-register.md` — AP-029 row.
- `knowledge-base/project/learnings/integration-issues/2026-12-03-github-pull-request-target-default-block-is-lifted-repo-wide-by-any-policy.md` — correction + 403 section.
- `knowledge-base/engineering/architecture/diagrams/model.c4` — two edge descriptions.
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — regenerated, never hand-edited.
- `.github/workflows/ci.yml` — comment L941-943 only.
- `scripts/test-all.sh` — one `run_suite` line.
- `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` — one row each (generator for the shard file).
- `scripts/lib/test-affected-paths.sh` — one `AFFECTED_SCRIPTS_..._PATHS` entry.
- `.claude/hooks/grep-q-pipe-guard.test.sh` — `PJ_TRIPLES` pin, only if the recompute moves it.

## Files to Create

- `scripts/cla-startup-failure-check.sh`
- `scripts/cla-startup-failure-check.test.sh`

## Open Code-Review Overlap

Matched (body names a planned file): #8881 and #2965 (`ci.yml`), #7942 (`test-all.sh`).
Disposition: **Acknowledge** all three — this PR edits one comment in `ci.yml` and adds one
`run_suite` line; none of the three concerns (shard rebalance, critical-CSS extractor,
`*.mutation.sh` batteries) is touched or worsened. No other open `code-review` issue names a
planned file.

## Technical Considerations

- **Permissions trap.** A job-level block that omitted `issues: write` would break the filer
  and close arm, and `scripts/lint-workflow-issue-write-scope.py` would not notice (it greps the
  whole file). T4' pins the exact three-key map.
- **`-X GET` is load-bearing.** `gh api ... -f k=v` without `-X GET` sends a POST.
- **Run volume.** 4 API calls per run on `GITHUB_TOKEN` (1000 req/h/repo budget), no
  pagination.
- **`bash -e` without pipefail.** A `run:` with no `shell:` is `bash -e {0}`; T5' executes the
  body the same way, and the body has no pipe, so harness and runner agree.
- **Org migration.** `GH_REPO` comes from `GITHUB_REPOSITORY`, so the read follows a repo
  rename/transfer; the issue title keeps the literal `jikig-ai/soleur` as a dedupe key.
- **Shared Sentry slug** (known limit, unchanged): three legs share `scheduled-terraform-drift`,
  so a sibling leg's `ok` can clear this leg's `error`; the issue and email are durable.
- **Alert duration.** One incident stays `drift` (`past`) for up to 26h after its last refused
  start, so 2-3 consecutive runs comment on the issue; the finding line's `ages out at` and
  `ongoing|past` tell a live incident from one ageing out.

## User-Brand Impact

- **If this lands broken, the user experiences:** an outside contributor's PR sits with
  `cla-check` / `cla-evidence` absent (a `startup_failure` creates no check run), so it can
  never merge, and nothing tells the operator; or the drift leg pages twice a day on a check
  that cannot pass.
- **If this leaks, the user's workflow is exposed via:** the issue body (public) and the ops
  email; the step writes only validated run ids, timestamps, commit SHAs and constant workflow
  paths, never response bytes or the token. The token is the job's own `GITHUB_TOKEN` with
  `contents: read, issues: write, actions: read`, passed through step `env:` as the same
  workflow already does for 15 other steps.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** the failure mode is a monitoring blind spot over a
  population of contributor PRs (the pre-#13446 state), not one user's data or money, so it is
  not a single-user incident; it is above `none` because silent CLA outages stop every
  external merge.

## Observability

```yaml
liveness_signal:
  what: Sentry cron monitor scheduled-terraform-drift (end-of-job check-in; the infra/github leg folds in steps.cla_startup_failure.outcome)
  cadence: twice daily (06:00 and 18:00 UTC, Inngest-dispatched workflow_dispatch)
  alert_target: operator email via the cron_monitor_failure Sentry alert, plus the notify-ops-email Resend email from the job
  configured_in: apps/web-platform/infra/sentry/cron-monitors.tf (monitor scheduled-terraform-drift) and .github/workflows/scheduled-terraform-drift.yml (Sentry check-in (final))

error_reporting:
  destination: Sentry cron check-in status=error on slug scheduled-terraform-drift; GitHub issue under label infra-drift; ops email
  fail_loud: "::error::cla-startup-failure-<verdict>" annotation and a red infra/github drift leg; issue title "infra: CLA pull_request_target startup_failure check (jikig-ai/soleur)"

failure_modes:
  - mode: a cla.yml or cla-evidence.yml pull_request_target run ends startup_failure within 26h, or the newest completed run is a startup_failure
    detection: scripts/cla-startup-failure-check.sh exit 1, verdict drift (ongoing or past)
    alert_route: CLA issue + ops email + Sentry error
  - mode: GitHub API unreachable, 403/404, malformed, inconsistent or filter-ignoring response, or empty token
    detection: exit 2, verdict unverifiable with http=<code> or shape (never clean)
    alert_route: CLA issue (unverifiable first line) + ops email (ERROR prefix) + Sentry error
  - mode: a watched CLA workflow has no completed pull_request_target run, or none in 7 days
    detection: exit 3, verdict no-evidence
    alert_route: CLA issue ("CLA checks may not be running" first line) + ops email (ERROR prefix) + Sentry error
  - mode: the CLA workflows leave pull_request_target (#13480) without this check being updated
    detection: the always-on canonical pin in scripts/cla-startup-failure-check.test.sh fails the migrating PR; if bypassed, no-evidence after 7 days or unverifiable on a 404
    alert_route: required CI check on the PR; then the routes above
  - mode: the issue channel fails (dedupe query, API 5xx, milestone renamed)
    detection: cla_startup_failure_issue outcome failure, printed in the email body
    alert_route: ops email

logs:
  where: GitHub Actions run log of scheduled-terraform-drift.yml (infra/github leg), step "CLA pull_request_target startup_failure check"; the report is also copied into the issue and email
  retention: GitHub Actions log retention for the repo (90 days default); issues are permanent

discoverability_test:
  command: grep -c -x -e '        id: cla_startup_failure' .github/workflows/scheduled-terraform-drift.yml
  expected_output: "1"
```

## Architecture Decision (ADR/C4)

### ADR

Amend **ADR-032** (its 2026-12-03 addendum is the decision being changed): new dated
addendum "2026-12-04 (#13457, #13520): the live Actions event policy probe is replaced by a
CLA run-outcome check", with the rejected alternative "widen the drift mint to
Administration: write" in its alternatives table. AP-029's row is updated in the same PR. No
new ADR ordinal.

### C4 views

All three model files were read for this decision. Actors/systems/relationships checked:
GitHub (the `github` system, which hosts both the drift workflow and the CLA workflows),
Doppler (`github -> doppler` edge L873, which lists the App-token composite's callers), the
`github -> soleurMarketplace` edge (L778, same caller list), Sentry and Resend (existing drift
alert edges, unchanged), the founder/operator actor (unchanged). Changes: the two edge
descriptions that name the drift job as an App-token caller lose that clause; the drift job's
read of CLA run lists is GitHub-internal (`GITHUB_TOKEN`, same system), so no element,
relationship or `views.c4` include changes. `spec.c4` has no matching kind. After the edit:
`bash scripts/regenerate-c4-model.sh`, then `plugins/soleur/test/c4-model-freshness.test.sh`,
`plugins/soleur/test/c4-count-parity.test.sh` and the vitest `apps/web-platform/test/c4-code-syntax.test.ts`
and `c4-render.test.ts` green.

### Sequencing

None: the decision is true at merge (the next twice-daily run uses the new check). Merging
mutates nothing in production (see Research Insights, other gates).

## Guard Contract

### Guard 1 — CLA startup_failure verdict (`scripts/cla-startup-failure-check.sh`)

**Property.** The script exits 0 (`clean`) only when, for every watched CLA workflow, all
reads succeeded with well-formed, consistent, filter-respecting responses, no
`pull_request_target` run in the last 26h ended `startup_failure`, the newest completed
`pull_request_target` run did not, and that newest completed run is at most 7 days old.

**Assembly.** One chokepoint per workflow: the `WATCHED` array drives the loop; each member
flows through `read_window()` → `read_latest()` → `verdict_for()`; the per-member verdicts
flow through one `combine()` and one `finish()` (the only writer of `verdict=` and the
planned exit code; the EXIT trap covers every other exit). The test asserts the loop ran once
per `WATCHED` member (fake-`gh` call count = 2 × `${#WATCHED[@]}`) so a loop that stops at
the first member is visible.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `verdict_for` ignores the window read | RED (fixture: window `total_count` 1, newest completed `success`) |
| 2 | `verdict_for` ignores the latest read's drift arm | RED (fixture: window empty, newest completed run `startup_failure` 3 days ago) |
| 3 | loop `break`s after the first member (second drifts, first clean) | RED |
| 4 | a failed `gh` read (rc 1) treated as zero runs | RED (want unverifiable, exit 2, finding `http=403`) |
| 5 | `-X GET` dropped from either read | RED (argv record lacks `-X GET`) |
| 6 | `WINDOW_HOURS=24` | RED (argv `created=>=` value ≠ NOW−26h; constant pin) |
| 7 | window `total_count: 1` with empty `workflow_runs` accepted | RED (want unverifiable) |
| 8 | window item `conclusion: success` accepted (server ignored the filter) | RED (want unverifiable) |
| 9 | `status=completed` dropped from the latest read | RED (argv pin) |
| 10 | latest item `status: queued` accepted | RED (want unverifiable) |
| 11 | zero completed runs read as clean | RED (want no-evidence, exit 3, `CLA checks may not be running` line) |
| 12 | newest completed run 8 days old read as clean (stale check off by unit) | RED (want no-evidence) |
| 13 | precedence: unverifiable outranks drift (one member drift + one 404) | RED (want drift) |
| 14 | per-workflow: window shows drift but the latest read fails → unverifiable | RED (want drift) |
| 15 | empty `GH_TOKEN` proceeds to `gh` | RED (want unverifiable, zero fake-`gh` calls) |
| 16 | xtrace refusal removed | RED (`bash -x` run must exit 78 and no token on stderr) |
| 17 | `created_at` containing `\n::notice::x` printed raw | RED (want `<invalid>`) |
| 18 | `head_sha` not 40-hex printed raw | RED (want `<invalid>`) |
| 19 | `jq` missing/failing read as zero | RED (want unverifiable, exit 2) |
| H1 (harness) | fake `gh` serves the same fixture regardless of `status=` | RED — the stub self-check asserts window and latest reads received different fixtures |
| H2 (harness) | suite's assertion helper counts only PASS; delete all cases | RED — `PASS+FAIL` floor exits non-zero |
| P1 (must-PASS) | newest completed run `cancelled`, window empty, 1 day old | PASS (clean) |
| P2 (must-PASS) | live pin: `WATCHED` ⊆ the real canonical includes (canonical shape-checked first) | PASS |
| P3 (must-FAIL control) | pin run against a synthesized canonical with `.policies` renamed | FAIL with the removal checklist message, never a vacuous pass |

**Anchor.** The constants and the test that pins them live in the same diff, so one PR
could weaken both. Outside-the-commit anchor: the CTO rulings recorded in
`decision-challenges.md` and the #13457/#13520 issue comments; the test pins `WATCHED` ⊆ the
canonical includes, and the canonical is itself pinned to the real triggers by the required
`actions-event-policy` lint.

### Guard 2 — drift workflow wiring (`plugins/soleur/test/terraform-drift-step-order.test.sh` T4'/T5')

**Property.** On the infra/github leg, every non-success outcome of the CLA check reaches the
label step, its own issue filer, the email pair and the Sentry `error` branch; clean closes
the issue; and nothing in the drift job mints an App token or reads the Actions policies.

**Assembly.** The `drift-check` job's `steps` list (PyYAML) and its job-level `permissions`
map; steps are found by `id`/`name` with exactly-one matching; `if:` expressions are split on
top-level `&&`/`||` (`split_top`); the step's `run:` is extracted and executed under
`bash --noprofile --norc -e` (no pipefail, as on the runner) against a fake
`scripts/cla-startup-failure-check.sh`, with `GITHUB_REPOSITORY`, `GITHUB_OUTPUT`,
`RUNNER_TEMP` and `GITHUB_WORKSPACE` set. Absence pins scan the comment-stripped workflow for
the four exact step ids `actions_event_policy_token`, `actions_event_policy`,
`actions_event_policy_issue`, `actions_event_policy_close`, the four names
`POLICY_(FAILED|VERDICT|MINT_OUTCOME|ISSUE_OUTCOME)`, `apply-actions-event-policy.sh`, and any
`mint-infra-app-token` use inside `drift-check`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | check step `if:` gains `&& false` | RED (conjunct-count pin; in-suite control m1) |
| 2 | check step gets `continue-on-error: true` | RED |
| 3 | `\|\| steps.cla_startup_failure.outcome == 'failure'` → `&& ...` in the email `if:` | RED (whole-disjunct pin) |
| 4 | Sentry term removed from the ok branch | RED |
| 5 | job-level `permissions` drops `issues: write` (or adds `administration`) | RED (exact map) |
| 6 | `exit "$step_rc"` → `exit 0` (sed must match that line exactly once) | RED (fake rc 1 must yield step rc ≠ 0) |
| 7 | step `env:` loses `GH_TOKEN` or the invocation loses `GH_REPO="$GITHUB_REPOSITORY"` | RED (env-map pin; fake script asserts both non-empty) |
| 8 | the `::error::cla-startup-failure-<verdict>` line removed | RED (T5' asserts it for drift, no-evidence, unverifiable) |
| 9 | the old `actions_event_policy_token` mint step re-added | RED (absence pin) |
| 10 | close arm's `if:` loses the `verdict == 'clean'` conjunct | RED |
| 11 | filer title changed / dedupe `# dedupe: fail-closed` comment removed | RED (exact-title pin, comment-stripped) |
| H1 (harness) | delete every T4' row | RED (row floor) |
| P1 (must-PASS) | fake script exits 0 | PASS: step rc 0, `verdict=clean`, no `::error::` |

T5' rows: fake rc 0/1/3/2/127 → `verdict=` clean/drift/no-evidence/unverifiable/unverifiable
and step rc 0/1/1/1/1; `RUNNER_TEMP` pointing at a non-writable dir → `verdict=unverifiable`
and step rc 1.

**Anchor.** The census G7f count (`!= 4`) is an independent second witness that no fifth
mint caller reappears in this job.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "remove the admin-scoped Actions-policy probe: delete the actions_event_policy_token, actions_event_policy, actions_event_policy_issue and actions_event_policy_close steps, and the POLICY_* and outcome terms in the issue, email and Sentry conditions" [brief] | Proposed Solution workflow items 2, 4, 7, 8; Phase 2.2 | mapped |
| 2 | "Add a CLA run-outcome step that uses GITHUB_TOKEN with `actions: read` and no App token. It reads recent cla.yml and cla-evidence.yml runs with event=pull_request_target." [brief] | workflow items 1, 3; `scripts/cla-startup-failure-check.sh` | mapped |
| 3 | "Any startup_failure counts as drift and goes through the existing issue, email and Sentry route." [brief] | workflow items 4-8 (F5, F8) | mapped |
| 4 | "An unreachable API reports unverifiable, never clean." [brief] | script verdict ladder; Guard 1 rows 4, 7, 8, 10, 19 | mapped |
| 5 | "Set census G7f in tests/scripts/test-infra-privileged-tier-census.sh back to 4." [brief] | Phase 3.1 | mapped |
| 6 | "In terraform-drift-step-order.test.sh, drop the probe pins and pin the new step." [brief] | Phase 1.2, Guard 2 | mapped |
| 7 | "Keep scripts/apply-actions-event-policy.sh and the canonical JSON for local operator use only. Fix the header and remedy text that claims administration:read is enough." [brief] | Phase 4; Phase 5.1 (README remedy lines) | mapped |
| 8 | "Correct the docs: the infra/github README section on Actions event policies, the ADR-032 addendum, AP-029, the 2026-12-03 learning (the 403 and the write requirement), and the C4 model if it names the probe." [brief] | Phase 5.1-5.5 | mapped |
| 9 | "The PR body must say "Closes #13457". Do not put #13520 in the PR body. After the merge, close #13520 by comment." [brief] | Overview PR-body rules; Acceptance Criteria (post-merge) | mapped |
| 10 | "the new check must not break when those workflows later change their trigger (degrade honestly)" [brief] | F4/C2 always-on canonical pin + `no-evidence`/`unverifiable` fallback | mapped |
| 11 | "do not touch its rows" (#13416 census rows) [brief] | Phase 3.1 (G7f only) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `.github/workflows/scheduled-terraform-drift.yml` | asks 1-4 | asked |
| `scripts/cla-startup-failure-check.sh` | ask 2 ("reads recent cla.yml and cla-evidence.yml runs") | inferred — justification: CTO F7 ruling; the window/staleness logic needs unit tests an inline body cannot get |
| `scripts/cla-startup-failure-check.test.sh` | — | inferred — justification: enforcement contract for Guard 1 (`cq-write-failing-tests-before`) and the ask-10 canonical pin |
| dedicated filer + close arm | ask 3 ("goes through the existing issue ... route") | inferred — justification: CTO F5/C4; the generic issue's remedy is `terraform apply` and it never auto-closes |
| job-level `permissions` | ask 2 ("GITHUB_TOKEN with `actions: read`") | asked |
| `no-evidence` verdict | ask 4, ask 10 | asked |
| `plugins/soleur/test/terraform-drift-step-order.test.sh` | ask 6 | asked |
| `tests/scripts/test-infra-privileged-tier-census.sh` | ask 5 | asked |
| `scripts/apply-actions-event-policy.sh` | ask 7 | asked |
| `infra/github/README.md`, ADR-032, `principles-register.md`, learning, `model.c4` | ask 8 | asked |
| `model.likec4.json` | ask 8 ("the C4 model") | inferred — justification: generated artifact byte-diffed by `c4-model-freshness.test.sh`; the `.c4` edit is red without it |
| `.github/workflows/ci.yml` comment | ask 8 (correct the docs) | inferred — justification: the comment states the removed live `--check`; leaving it is the stale-claim class this PR fixes |
| `scripts/test-all.sh`, shard/duration TSVs, `test-affected-paths.sh`, `PJ_TRIPLES` | — | inferred — justification: registration contract for the new suite (`lint-orphan-test-suites.sh`, shard totality, affected-path selection of the canonical pin, the pipe-guard count) |
| follow-up #13528 | — | inferred — justification: `wg-when-deferring-a-capability-create-a` for the CTO's "not covered here" item |

### Split Assessment

- Subsystems touched: 6 — `.github`, `scripts`, `plugins/soleur`, `tests`, `infra`, `knowledge-base` (plus one `.claude/hooks` count pin)
- Planned files: 19 | Estimated changed lines: ~600 (workflow −350/+200, new script ~110, new test ~250, step-order test −300/+230, docs ~120)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the subsystem count trips the threshold, but every root carries one coupled half of one change: the workflow, its two test suites, the census count and the docs describing them must land together or a required check goes red (G7f counts callers; the step-order suite pins the steps; the C4 freshness test pins the JSON). A split would merge a red intermediate.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

Pre-merge:

- [ ] `git grep -n -E 'actions_event_policy(_token|_issue|_close)?\b|POLICY_(FAILED|VERDICT|MINT_OUTCOME|ISSUE_OUTCOME)' -- .github/` returns nothing.
- [ ] In `.github/workflows/scheduled-terraform-drift.yml`, `drift-check` contains no `mint-infra-app-token` step and no `apply-actions-event-policy.sh` call; its job-level `permissions` map is exactly `{contents: read, issues: write, actions: read}` (T4' row).
- [ ] `bash scripts/cla-startup-failure-check.test.sh` passes; its H1/H2 harness rows and the P3 must-FAIL control fail when their assertion is inverted.
- [ ] `bash plugins/soleur/test/terraform-drift-step-order.test.sh` passes with its new floors; its in-suite control m1 yields ≥ 1 FAIL row.
- [ ] `bash tests/scripts/test-infra-privileged-tier-census.sh` from the worktree root passes and its G7f line reports 4 callers.
- [ ] `bash scripts/actions-event-policy.test.sh`, `python3 -I scripts/lint-actions-event-policy.py`, `bash plugins/soleur/test/terraform-drift-sentry-leg.test.sh`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `bash scripts/lint-orphan-test-suites.sh`, `python3 scripts/lint-trap-tempfile-ownership.py`, `python3 scripts/lint-gh-dedupe-shape.py` and `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` pass.
- [ ] `cd apps/web-platform && ./node_modules/.bin/vitest run test/server/inngest/sentry-monitor-iac-parity.test.ts test/c4-code-syntax.test.ts test/c4-render.test.ts` passes.
- [ ] `bash plugins/soleur/test/c4-model-freshness.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh` pass after `bash scripts/regenerate-c4-model.sh`.
- [ ] Positive doc checks: `grep -c 'Administration: write even for --check' scripts/apply-actions-event-policy.sh` ≥ 1; `grep -c 'Administration: write' infra/github/README.md` ≥ 2 (L271, L349 replacements); `grep -c 'cla-startup-failure-check' infra/github/README.md knowledge-base/engineering/architecture/principles-register.md` each ≥ 1; `git grep -n 'administration:read' -- infra/github/README.md knowledge-base/engineering/architecture/diagrams/model.c4` returns nothing.
- [ ] `timeout 120 actionlint -shellcheck= .github/workflows/scheduled-terraform-drift.yml` exits 0, and `shellcheck -s bash` on the extracted `cla_startup_failure` run body is clean (a full actionlint with shellcheck over this file did not finish in 120s locally on 2026-12-04; CI's hang guard only requires termination).
- [ ] PR body contains `Closes #13457` and no `#13520`.
- [ ] Read-only live smoke: `GH_TOKEN=$(gh auth token) GH_REPO=jikig-ai/soleur bash scripts/cla-startup-failure-check.sh` exits 0 or 1 with last line `verdict=clean` or `verdict=drift` matching its exit code (with a valid token, `unverifiable` or `no-evidence` fails this AC), and the verdict agrees with `gh run list -w cla.yml -e pull_request_target -s startup_failure -L 5` (and `-w cla-evidence.yml`) read at the same moment: `drift` iff a `startup_failure` was created in the previous 26h or is the newest completed run (the last one known at planning time is 2026-12-03T10:00:17Z, so a smoke before 2026-12-04T12:00:17Z is expected to say `drift past`). The PR body records the output and the UTC time.

Post-merge (run by the pipeline, no operator step):

- [ ] Dispatch `gh workflow run scheduled-terraform-drift.yml --ref main` and watch it. On the infra/github leg the `CLA pull_request_target startup_failure check` step ran, wrote no 403, and its `verdict` equals what an independent same-moment `gh run list ... -s startup_failure` read predicts; the Sentry status term and the CLA issue/close steps match that verdict (clean → close arm ran, no new CLA issue; drift → issue exists under the new title).
- [ ] Close #13520 with a comment linking that run and this PR (its auto-close step was removed).

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling change (a CI drift check, its
tests and the engineering docs that describe it). The engineering decisions are covered by
the CTO rulings recorded above.

## Test Scenarios

Unit (`scripts/cla-startup-failure-check.test.sh`, fake `gh`):

- Given both workflows have an empty window and a newest completed `success` run 1h old, when
  the script runs, then `verdict=clean`, exit 0, exactly 4 `gh` calls, each with `-X GET`, and
  the latest reads carry `status=completed` and `per_page=1`.
- Given cla-evidence has window `total_count` 2 (newest 10h ago) and a newest completed
  `success`, then `verdict=drift`, exit 1, a finding line `drift .github/workflows/cla-evidence.yml past`
  with the run id, `created_at`, `head_sha` and `ages out at`.
- Given the window is empty and cla.yml's newest completed run is `startup_failure` 3 days
  ago, then `drift ... ongoing`.
- Given cla.yml is clean and cla-evidence's window read exits 1 with `(HTTP 403)` on stderr,
  then `unverifiable`, exit 2, finding `http=403`, and the partial stdout is not parsed.
- Given a window response with `total_count: 1` and an empty array, or an item with
  `conclusion: success`, then `unverifiable`.
- Given `workflow_runs` is an object or `total_count` is a string, then `unverifiable`.
- Given a latest item with `status: queued`, then `unverifiable`.
- Given zero completed runs for cla.yml, or a newest completed run 8 days before `NOW`, then
  `no-evidence`, exit 3, and the line `CLA checks may not be running: no completed
  pull_request_target run for .github/workflows/cla.yml since <ts|never>`.
- Given one member drift and the other unverifiable, then `drift`; given one member's window
  shows drift while its latest read fails, then `drift`.
- Given an empty `GH_TOKEN`, then `unverifiable` before any `gh` call.
- Given `bash -x`, then exit 78 and no token on stderr.
- Given a `created_at` or `head_sha` that fails its regex, then `<invalid>` in its place.
- Given `jq` fails, then `unverifiable`, exit 2.
- Live pin: every `WATCHED` path is in the real `scripts/actions-event-policy-canonical.json`
  includes (fails the #13480 migration PR until it updates this check, with the removal
  checklist).

Integration (`terraform-drift-step-order.test.sh` T5', executes the real `run:` body under
`bash -e`):

- Given the fake script exits 0/1/3/2/127, then `verdict=` is clean/drift/no-evidence/unverifiable/unverifiable,
  the step rc is 0/1/1/1/1, and each non-clean case prints `::error::cla-startup-failure-<verdict>`.
- Given the fake script, then it saw non-empty `GH_TOKEN` and `GH_REPO` equal to
  `GITHUB_REPOSITORY`, and the report landed in `RUNNER_TEMP/cla-startup-failure.txt`.
- Given an unwritable `RUNNER_TEMP`, then `verdict=unverifiable` and step rc 1.

## Dependencies & Risks

- **Rebase with #13416** on the census file: different row; resolve by keeping both.
- **#13480** later edits the canonical: the live pin in the new test fails that PR until it
  updates or removes the check — intended (F4/C2).
- **A real `startup_failure` within 26h of merge** makes the first run red: correct
  behaviour, not a regression.
- **`no-evidence` false positive in a holiday lull** (CTO dissent on the 7-day bound): evidence
  that would justify a longer bound is a run history with >7-day gaps while PRs were open;
  re-rule if seen.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or
  omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting
  deepen-plan or `soleur:work`.
- `gh api -f` without `-X GET` is a POST. Both reads must pass `-X GET`.
- Never `| jq` from a `gh` call in the script or the step: the pipe hides the producer's rc
  and moves `.claude/hooks/grep-q-pipe-guard.test.sh`'s `PJ_TRIPLES`. Write to a temp file,
  check rc, then `jq ... <file`.
- The step body runs under `bash -e` without pipefail; do not add a pipe to it, and keep the
  T5' harness on `bash -e` so the two agree.
- Add the `suite-durations.tsv` row before running `regenerate-shard-manifest.py`.
- Do not close #13520 from the PR body or a commit message; it is closed by comment after the
  post-merge run.
- Do not hand-edit `model.likec4.json`.
