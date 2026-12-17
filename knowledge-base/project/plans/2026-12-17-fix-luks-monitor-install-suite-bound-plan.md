---
title: "fix(ci): pin a 720s per-suite bound for luks-monitor-install.test.sh"
type: fix
date: 2026-12-17
slug: fix-luks-monitor-install-suite-bound
branch: feat-one-shot-13796-luks-monitor-suite-bound
issue: 13796
closes: [13349, 13796]
priority: p3-low
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix(ci): pin a 720s per-suite bound for luks-monitor-install.test.sh

## Enhancement Summary

**Deepened on:** 2026-12-17
**Sections enhanced:** 7 (Research Insights / CI measurement, Research Reconciliation, Proposed Solution comment, Phase 2 checks, User-Brand Impact, Observability, Acceptance Criteria)
**Agents used (plan + plan-review + deepen):**
- `soleur:engineering:cto` (×2: the A-vs-B ruling, and a devex plan review)
- `soleur:engineering:research:repo-research-analyst`
- `soleur:engineering:research:learnings-researcher`
- `soleur:engineering:discovery:functional-discovery`
- `soleur:engineering:review:architecture-strategist`
- `soleur:engineering:review:code-simplicity-reviewer`
- a full read of the `plan-sharp-edges.md` catalogue, done by a subagent
- one `standard`-tier verify-the-negative and attribution pass (deepen §4.45)

**Proportionality note:** deepen-plan §5 asks for every review agent in parallel. This diff is one array element plus a comment in a CI runner, and the plan has already been through 8 independent seats. So the fan-out was scaled to the §4.45 realism passes plus all the mechanical gates (§4.5–§4.13). The `rails`/`typescript`/UI/security seats have no surface to review here.

### Key Improvements

1. **Phase 2 checks now fail when the property is false.** Check 1 is an exact-element grep that prints `0` before the edit. The draft's `--list` check passed on the unedited tree, and its `source` probe could never fail. Three redundant checks and the local suite runs were removed.
2. **The production claim is corrected.** The merge fires `web-platform-release.yml` and `apply-web-platform-infra.yml`, so the draft's "no production path touched" was false. AC7 now discloses both on the PR body's first line. AC8 checks that the apply plans `No changes` and that the release succeeds. Deepen confirmed the image bytes are unchanged, because `.dockerignore` excludes `infra/`.
3. **The code comment stops a repeat raise.** It ends with "If this suite is bound-killed at 720, do NOT raise it again" and points to #14339. Leg facts that will go stale (leg number, the critical-path suite) are written as dated history, and the ceiling is referenced by name.
4. **AC5 no longer depends on other legs.** It checks only this suite's own row on its own leg (`cq-ac-must-not-depend-on-concurrent-sessions`). It also says plainly that one PASS cannot prove the fix for a flake that hit about 1 run in 10.

### New Considerations Discovered

- The p90 (357 s) is a censored lower bound: the 4 killed rows enter at 360 s. One "success" run (50019911044) went green only after a rerun of the failed leg, so the flake also costs reruns.
- Nothing alerts on suite growth. The first automatic signal is a RED at 720 s, so #14339's first trigger is now that RED, and the issue records the exact re-measure commands.
- `workspaces-boot-unlock.test.sh=1200` equals the 20-minute leg ceiling. A hang there would cancel leg 4 anonymously instead of failing that suite by name. Filed as the lead item of #14340.
- Attribution fixed: the 20-minute raise was PR #12139, which closes issue #12091. The S4 retirement was commit `b258336eb5`, under issue #9729.
- **Coordinator evidence (re-ruled):** on 2026-12-17, 5 attempt-1 leg 2/4 kills of this suite (PRs #14289, #14307, #14308, #14293 and one more) were hidden from the artifact sample, because `gh run download -n` returns the re-run's same-named artifact. Comparing attempt 1 with its re-run (same SHA, same co-tenants) shows the leg stretching about 1.35-1.45x on a slow runner. ci-deploy also went RED at 900 s once. The CTO's second ruling kept Option A (720), rejected the split and the rebalance with this evidence, and sent ci-deploy to #13062.
- §4.55 (downtime) does not fire: the merge-triggered redeploy is the routine release path for an identical image, not a change this plan makes to how serving is done.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

The infra guard suite for the web-1 LUKS monitor installer,
`apps/web-platform/infra/luks-monitor-install.test.sh`, passes but runs slowly. Each of its 76 mutation
rows re-runs the whole suite, one after another. On the Infra Validation `deploy-script-tests` leg
(always leg 2/4), its run time sits right around the runner's default per-suite limit of 360 s. When it
goes over, `run-registered-suites.sh` kills it (rc=124) and the leg goes red even though no assertion
failed. Issues #13349 and #13796 both track this one flaky failure. This plan closes both in one PR.

**Fix (ruled by CTO agent, 2026-12-17, Option A).** Add one entry,
`"apps/web-platform/infra/luks-monitor-install.test.sh=720"`, to the `_SUITE_BOUNDS` map in
`apps/web-platform/infra/run-registered-suites.sh`. Its comment records the CI measurement behind the
number. The suite is not split, and its weight row is unchanged. The speed-up work moves to #14339.

**Re-ruled by CTO agent, 2026-12-17 (second ruling, on the coordinator's new evidence): Option A stands.** The coordinator argued for a split plus a leg 2/4 rebalance. The new evidence shows the kills follow **slow runners**, not leg 2's composition (see Research Insights §Attempt-1 kills). A base/mutation split would move about 231 s into a sibling that hits the same 360 s coin-flip. The reason comment is rewritten around the slow-runner mechanism. ci-deploy's matching near-bound evidence goes to #13062, not into this PR.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / brief) | Reality | Plan response |
|---|---|---|
| "Re-measure on CI (`regenerate-shard-manifest.py --runs 5`)" (#13796) | Ran in dry-run mode (`--group infra --runs 5`, no `--write`). It took the median of the 5 most recent green main runs and put this suite at about 230 s, so the committed weight of `234000 measured` is correct. The regen only reads **green** runs, so it cannot see the slow tail. I measured the tail directly from the `suite-timings-infra-*` artifacts of the 40 most recent success or failure runs (see Research Insights). | The re-measure is recorded here. **Do not** `--write`: a full pass would move 17 unrelated suites between legs. ADR-235 and ADR-240 want small diffs, and every sibling PR would hit merge conflicts. |
| "…or split the G1–G4 mutation matrix into a sibling `-mutation` suite, as the other infra suites with mutation rows already are" (#13796) | Other `-mutation` siblings do exist. But the three heavy ones (`infra-config-repush-mutation`, `cloud-init-inngest-zot-pull-mutation`, `web-host-provisioner-parity-mutation`) **each still carry a 720 s `_SUITE_BOUNDS` pin**. Splitting does not shorten mutation rows. In this suite the non-mutation part takes about 3 s on CI, so a sibling would take nearly all of the 230-360 s. | Rejected by the CTO ruling (B and C; see Alternative Approaches). |
| "move it to the critical-path front of its leg" (#13349) | It already starts at `start_offset=+0s` (#13796 log tail: `rc=124 elapsed=360s start_offset=+0s`). | Nothing to change. |
| "Infra Validation is not a required check (#6480)" (#13796) | Correct. The red shows only as the infra tree's signal. | The fix still matters: a red that comes up about 1 run in 10 for no reason teaches people to ignore that signal. |
| Runner header: "Default 360s is ~1.75x the heaviest measured suite (205 s…)" | Wrong. `suite-durations.tsv` has heavier measured suites. The workflow's "nine override entries" is also wrong (the real count is 20 before this change). | Out of scope here. Filed as #14340. |

## Research Insights

### Premise Validation (Phase 0.6)

- #13349 and #13796 are both **OPEN**, and no merged PR closes either one.
- Collision precheck: the only open PR naming #13796 is **#14338**, which is this branch's own draft PR. The foreign processes it flagged are generic `test-all.sh` runs in unrelated worktrees (`feat-one-shot-14038-…`, `feat-14330-…`). No PR touches `luks-monitor-install.test.sh`.
- Cited paths exist on this branch, which is cut from main `e1e717fad2`: the suite (1354 lines), `run-registered-suites.sh` (`_SUITE_BOUNDS` at `SOLEUR_SUITE_TIMEOUT_DEFAULT="${SOLEUR_SUITE_TIMEOUT_DEFAULT:-360}"`), `suite-durations.tsv` (`luks-monitor-install.test.sh	234000	measured`), and `suite-shard-legs.tsv` (leg `2`).
- ADR corpus check for the proposed mechanism (raise the bound): ADR-133 says "Contention-slowdown stays owned by `_SUITE_BOUNDS` (rc=124 renders as a named RED)", so the mechanism is endorsed. ADR-188 rejected raising a bound for a different suite because "the leg has a 15-minute `timeout-minutes` shared across suites". That premise is out of date: PR #12139 (closes issue #12091, merged 2026-11-05, `8bef448d69`) raised `deploy-script-tests` to `timeout-minutes: 20` (1200 s).

### Property List (Phase 0.6b)

1. **P1:** A green run of `luks-monitor-install.test.sh` on a loaded CI leg is never killed by the per-suite bound.
2. **P2:** A real hang of the suite still turns red under **this suite's name** (rc=124 → `RED <path>`). It must not show up as an anonymous cancellation of the leg at its time limit.
3. **P3:** Every one of the 187 assertions still runs (111 inner and 76 mutation rows). Guard coverage is unchanged.
4. **P4:** Leg balance (which leg each suite runs on, by weight) is unchanged for every other suite.

### Cut List (Phase 0.6b)

- `regenerate-shard-manifest.py --runs 5 --write` adds risk to P4 and gains nothing: the weight is already correct, and a write would move 17 suites. **Cut.** The dry run serves as the re-measure.
- Splitting into a `-mutation` sibling serves P1 only by also pinning the sibling at 720 s, which the bound entry already does on its own. It changes nothing for P2 or P3. **Cut** (CTO ruling).
- Speeding up each inner run (CSafeLoader, de-duplicating `strip()`) partly serves P1, but changes a guard that passed security review. **Deferred to #14339.**

### Value-Proposition Measurement (Phase 0.6c)

The justification is reliability, not a saving. The failure rate is measured, but as a **lower bound**. **4 of 40 runs (10%)** were killed according to the suite-timings artifacts, using the command below. That sample cannot see attempt-1 kills on re-run runs (see §Attempt-1 kills): on 2026-12-17 alone, 5 attempt-1 legs were killed on this suite, each costing one leg re-run.

### CI measurement — the evidence behind 720 s

I downloaded `suite-timings-infra-*` artifacts for the 40 most recent Infra Validation runs that concluded `success` or `failure` (2026-12-16 to 2026-12-17). Command shape: `gh run list -R jikig-ai/soleur --workflow infra-validation.yml -L 100 --json databaseId,conclusion`, then `gh run download <id> -p 'suite-timings-infra-*'`, then grep the suite row. Every row came from `suite-timings-infra-1`, which is leg 2/4.

| Stat | Value |
|---|---|
| n | 40 |
| min | 201 s |
| p50 | 231 s |
| p75 | 301 s |
| p90 | 357 s |
| worst PASS | 357 s (0.99 of the 360 s bound) |
| killed at 360 s (verdict FAIL) | 4 of 40: runs 50099447170 (main push), 50041808254, 50019911044, 49973100820. 50019911044 now reads `success` because attempt 1's leg 2/4 failed on the kill and a rerun passed (`gh api …/runs/50019911044/attempts/1/jobs`). The flake therefore also costs leg reruns, which this fix removes. |

The percentiles cover all 40 rows. The 4 killed rows are entered at their kill time (360 s), which is a lower bound. That makes p90 a lower bound too: it sits exactly at the censoring edge. #14339 records the exact download, grep and percentile commands, and its p90 trigger counts killed rows the same way.

Run times fall into two clusters, around 225 s and around 300 s. The slow cluster depends on which neighbours share the leg and how fast the runner VM is. The 4 killed runs were stopped at the bound, so their true run times are unknown and the real worst case is at least 360 s. The rule is ≥1.5x the worst observed, so the minimum is 540 s. 720 s is 2x the censored worst and matches the existing contention pins (`cron-egress-nftables`, `git-data-wipe-assert`, `web-host-provisioner-parity-mutation`). Per learning `2026-10-18-a-bound-sized-from-one-contended-sample-was-1-12x-not-1-35x.md`, the comment must call this **a judgement over a named sample, not a measured ceiling**.

### Attempt-1 kills and the slow-runner mechanism (deepen pass, coordinator evidence, 2026-12-17)

**The 40-row sample above undercounts kills (survivorship bias).** When a failed leg is re-run, both attempts upload an artifact with the same name: run 50063050478 holds two `suite-timings-infra-1` artifacts, created 13:41:49Z for attempt 1 and 14:04:22Z for attempt 2 (`gh api repos/jikig-ai/soleur/actions/runs/50063050478/artifacts`). `gh run download -n suite-timings-infra-1` returned only the re-run's copy, so a re-run run contributed its *passing* row. The authoritative source is the attempt-1 job log: `gh api repos/jikig-ai/soleur/actions/runs/<id>/attempts/1/jobs`, then `gh api --allow-escape-sequences repos/jikig-ai/soleur/actions/jobs/<job-id>/logs | grep 'suite exceeded its'`.

On 2026-12-17 alone, the attempt-1 `deploy-script-tests (2/4)` log reads `suite exceeded its 360s bound` / `rc=124 elapsed=360s start_offset=+0s` for this suite on runs 50063050478 (PR #14289), 50081621602 (PR #14307), 50101270541 (PR #14308), 50108381650 (PR #14293) and 50019911044. Each cost one leg re-run. Every kill was on leg 2/4, because this suite is only ever assigned there.

**Leg 2/4 is not overloaded by weight.** Summing `suite-durations.tsv` weights over `suite-shard-legs.tsv`: leg 1 has n=67 suites and 1969 s; leg 2 n=48, 2227 s; leg 3 n=65, 2261 s; leg 4 n=46, 2302 s. All legs run `-P 4`. Leg 2 does carry the two heaviest suites that start at +0 s, ci-deploy (878 s weight) and this suite (234 s).

**The kills follow the runner, not the leg's composition.** Attempt 1 and its re-run used the same SHA, the same manifest and the same co-tenants. Leg 2 wall time on the failed attempt-1 vs the re-run (job `completed_at - started_at`):

| Run | attempt 1 leg 2 | re-run leg 2 | ci-deploy finished (attempt 1) | ci-deploy on re-run (artifact) |
|---|---|---|---|---|
| 50063050478 | 922 s | 718 s | +861 s | 659 s |
| 50081621602 | 969 s | 676 s | **RED, rc=124 at its 900 s bound** | 625 s |
| 50101270541 | 929 s | 642 s | +866 s | — |
| 50108381650 | 913 s | (re-run in progress) | +855 s | — |
| 50019911044 | 771 s | 558 s | +696 s | — |

A slow runner stretches the whole leg about 1.35-1.45x. This suite goes over 360 s once its normal ~230 s stretches past about 1.56x. A suite made of 77 serial bash+python re-runs, which is spawn-heavy, plausibly stretches more than CPU-bound work. One passing re-run (50063050478 attempt 2) still took 336 s, 24 s under the bound. **So rebalancing does not address the cause:** it moves the suite to a different slow runner. A base/mutation split moves about 231 s, nearly all of the cost, into a sibling that faces the same 360 s coin-flip (the base part is about 3 s). 720 s is about 3x the normal run, so it absorbs a 3x runner stretch.

**ci-deploy is the next coin-flip on the same slow runners**, and this PR does not fix it. Raising ci-deploy's bound toward 1000-1200 s collides with the 1200 s job ceiling: SIGKILL plus setup would run past it, which is the anonymous-cancel class of #14340. Its fix is the split already tracked in **#13062** ("ci-deploy.test.sh runs at 1.02x of its 900 s CI bound; split it"). This evidence is posted there. Until #13062 lands, leg 2 can still need an occasional re-run for ci-deploy alone. This PR removes the luks-only re-runs, which were 4 of today's 5.

**Leg headroom.** Leg 2/4 wall clock in sampled runs: 615-940 s (job durations from `gh api …/actions/runs/<id>/jobs`). `deploy-script-tests` has `timeout-minutes: 20` (1200 s). A hung run of this suite gets SIGTERM at 720 s and SIGKILL by 750 s (the runner calls `timeout -k 30 "$bound"`). Leg setup takes about 60-120 s, so in the worst case the leg ends near 870-900 s, well inside 1200 s. A hang still fails by name (P2). On days when the leg's other suites finish early (leg wall as low as 615 s), a hang *can* make the leg longer, but still not past its limit. At plan time the leg also carried `ci-deploy.test.sh` (weight 878 s, bound 900), which usually sets its critical path. That is a property of the current shard assignment, so the code comment does not depend on it. P2 also assumes the suite starts early in its leg (today `start_offset=+0s`). If it started after about +420 s, a hang could reach the leg ceiling. That risk is low at a 234 s weight.

**Not sampled:** the main-health-monitor `test-infra` step runs the runner once, unsharded, in a single pool. That is a different contention pattern, and it uploads no suite-timings, so this suite's run time there is unmeasured. Its 60-minute step limit means 720 s cannot hurt it there. A hang there uses up to 750 s of that budget and still shows as this suite's own RED. **Local width caveat:** the local inner-run figure (6.4-9.0 s at load average 41) × 77 comes to about 490-690 s. A heavily loaded *local* nested battery at `min(nproc,6)` could still bound-kill this suite while it is green. This does not affect CI, and it is noted in #14339.

**Locally:** about 100 s for the full suite on a quiet host (#13796). One inner run (`LMI_MUTANT=1`) measured 6.4-9.0 s under load average 41 on 16 cores.

### Why the suite is slow (profile of one inner run, `python3 -m cProfile`)

This is the extracted checker heredoc, which the instrument is not allowed to touch. The time goes to: `strip()` at about 27.8k calls, `local_lists()`, the pure-Python `yaml.safe_load` of the 6447-line `apply-web-platform-infra.yml`, `balanced()`, and about 14 behavioural subprocess runs. All of it repeats 77 times. libyaml is available (`yaml.__with_libyaml__ == True`). This is the material for #14339.

### Repo-research findings

- No test or lint parses the contents of `_SUITE_BOUNDS`. No test pins the entry count, requires a comment per entry, or checks that a key is registered. An entry needs to be a quoted `"<repo-relative path>=<integer seconds>"` element with no whitespace. A duplicate key silently takes the last value, and a key that matches no suite has no effect. **So the work phase must verify the key matches the registered label byte for byte** (Phase 2 check below).
- `SOLEUR_SUITE_TIMEOUTS` is read only by the runner's xargs worker loop. `scripts/test-all.sh` and the main-health-monitor inherit it indirectly by calling the runner.
- `scripts/followthroughs/jobs1-stopgap-7432.sh` mentions `_SUITE_BOUNDS` only in prose.
- Minimal precedent: `5eee924229` (#11676, `cron-egress-nftables.test.sh=720`). That diff was the runner (+4 lines) plus an accept-file row for an audit stage that has since been retired (S4, retired by commit `b258336eb5` under issue #9729, which deleted `scripts/ci-pr-affected-audit.accept.tsv`). There is no accept file to edit today.

### Applicable learnings

- `knowledge-base/project/learnings/2026-10-18-a-bound-sized-from-one-contended-sample-was-1-12x-not-1-35x.md`: use about 1.5x the worst observed, name the sample, call the number a judgement, and check the enclosing `timeout-minutes`.
- `knowledge-base/project/learnings/workflow-issues/2026-12-09-a-runner-edit-makes-the-local-battery-a-four-hour-gate-and-the-new-file-ratchets-fire-only-in-ci.md`: this is where #13796 was filed. It also notes that **editing the runner switches on the nested infra battery in a local `test-all.sh`**, which can turn a local run into a multi-hour gate. The work phase relies on CI, not a local full battery.
- `knowledge-base/project/learnings/2026-10-29-decompose-ci-leg-wallclock-from-suite-timings-before-attributing-overhead.md`: read the run's own `suite-timings-*` artifacts, which this plan did.
- `knowledge-base/project/learnings/2026-11-15-byte-identical-row-is-not-a-clean-hunk-and-push-runs-carry-no-timings.md`: say "the TSVs are unchanged". Leaving them alone avoids the conflict class that learning describes.
- Floor learnings (`2026-10-31-a-guard-floor-constant-is-two-write-sites-not-one.md`, `2026-12-02-an-elif-floor-is-not-a-constructible-vacuity-mutant.md`) apply only to a split. They are **not** relevant to the chosen option, which leaves the suite file byte-identical.

### Stack skills (Phase 1.5)

The repo has `tsconfig.json`, so the `soleur:typescript-node` row matches on the repo signature. This change touches no TypeScript: one bash array element and its comment. The skill is noted and not loaded. Functional-overlap check (`soleur:engineering:discovery:functional-discovery`): 3/3 registries queried, no overlap, nothing installed.

### Network-outage gate (Phase 1.4)

Not triggered. The feature description has none of the trigger tokens. The rc=124 here is the runner's own `timeout` wrapper (the H4 contention class), not a network timeout.

## Proposed Solution

One edit to `apps/web-platform/infra/run-registered-suites.sh`. Append to the `_SUITE_BOUNDS` array, after the last entry (`cf-access-deploy-token-rotate.test.sh=600`), so the comment-then-entry layout stays the same:

```bash
  # #13349 / #13796: the LUKS monitor installer guard suite re-runs itself once per mutation row (76 rows), ~77 serial
  # inner runs; a normal runner takes ~230 s (p50 231 s over 40 Infra Validation runs, 2026-12-16..17, then on leg 2/4).
  # Some hosted runners are slow: on 2026-12-17 the failed attempt of the leg ran ~1.35-1.45x longer than its re-run on
  # the same SHA and the same co-tenants, and this suite was bound-killed at the 360 s default while green (rc=124;
  # attempt-1 runs 50063050478, 50081621602, 50101270541, 50108381650, 50019911044; also 50099447170). It dies once a
  # runner stretches it past ~1.56x, and those kills are censored at 360, so no ceiling was measured. Pin at 720 (~3x
  # the normal ~230 s), a judgement over that sample, not a measured ceiling. A hang at 720 s still ends inside
  # deploy-script-tests' timeout-minutes, so it is this suite's own RED. If this suite is bound-killed at 720,
  # do NOT raise it again: split its G1+G2 / G3+G4 rows into sibling suites and make the inner run cheaper (#14339).
  "apps/web-platform/infra/luks-monitor-install.test.sh=720"
```

The exact wording may be tightened at work time. It must keep: the issue refs, the dated sample (n, date range, leg as history rather than present fact), the normal ~230 s figure, the slow-runner mechanism (~1.35-1.45x leg stretch, dies past ~1.56x), the attempt-1 kill run IDs, the "judgement, not a measured ceiling" phrase, the hang-ends-inside-the-ceiling reasoning (cite `timeout-minutes` by name, not by value), and the do-not-raise-again pointer to #14339. **Do not** state the leg's critical path (ci-deploy) in the comment. It holds only while both suites share a leg, and a regen invalidates it silently (the drift class #14340 is cleaning up).

## Implementation Phases

### Phase 1 — Edit (one file)

1. Add the comment block and entry above to `_SUITE_BOUNDS` in `apps/web-platform/infra/run-registered-suites.sh`.

### Phase 2 — Verify locally (three greps and one diff; no suite runs, no full battery)

Revised after plan review (2026-12-17). Earlier drafts had six checks: check 1 passed on the unedited tree, and check 2's `; true` made it unable to fail. Checks 2, 4 and 5 were redundant with check 1 and with CI. Each command below fails if its property is false.

1. **Exact element present, value 720:** `grep -Fc '"apps/web-platform/infra/luks-monitor-install.test.sh=720"' apps/web-platform/infra/run-registered-suites.sh` prints `1`. This prints `0` on the unedited tree.
2. **No duplicate key** (a duplicate silently takes the last value): `grep -c 'luks-monitor-install.test.sh=' apps/web-platform/infra/run-registered-suites.sh` prints `1`.
3. **Key equals a live registered label.** Use the same literal as check 1, so matches in both mean key and label are byte-identical: `bash apps/web-platform/infra/run-registered-suites.sh --list | grep -Fxc '  apps/web-platform/infra/luks-monitor-install.test.sh'` prints `1`. `--list` (`--list) LIST_ONLY=1 ;;`) executes the file through the `_SUITE_BOUNDS` assignment and exits before running any suite, so it also proves the runner still parses.
4. **Nothing else under `apps/` changed** (P3, P4). Run after committing; compare against the merge-base, not the moving tip of main: `git diff --name-only "$(git merge-base origin/main HEAD)" HEAD -- apps/` prints exactly `apps/web-platform/infra/run-registered-suites.sh`.

Do **not** run `scripts/test-all.sh`, a full `run-registered-suites.sh`, or `run-registered-suites.test.sh` (worst 281 s) locally. No local suite asserts on the map's contents. A runner edit switches on the nested infra battery, which takes hours on a local host (learning 2026-12-09). CI's Infra Validation on the pushed head is the authoritative run.

### Phase 3 — CI

1. Push. Infra Validation's `deploy-script-tests` legs run on the PR head. The leg carrying this suite must report it PASS (AC5); its row is in that leg's `suite-timings-infra-<job-index>` artifact. Leg 2/4 is job-index 1. Quoting the seconds in the PR body is optional, since one sample proves nothing about a roughly 10% flake.

## Files to Edit

- `apps/web-platform/infra/run-registered-suites.sh`: one `_SUITE_BOUNDS` entry plus its reason comment.

## Files to Create

- None. Planning artifacts only: this plan, `knowledge-base/project/specs/feat-one-shot-13796-luks-monitor-suite-bound/tasks.md`, and `decision-challenges.md`.

## Open Code-Review Overlap

One open code-review issue names `apps/web-platform/infra/run-registered-suites.sh`:

- #8890 (review record for #8763, the K=4 matrix restructure). Its findings were "fixed inline". The item it mentions next to this change, "serial-calibrated `_SUITE_BOUNDS` under `-P4` contention", is the class this plan applies (H4: a CI-measured contended bound). **Acknowledge:** this PR does not close #8890. #8890 is a multi-finding review ledger, not a scope-out for this entry.

## Alternative Approaches Considered

| Option | Verdict | Why |
|---|---|---|
| **A. `_SUITE_BOUNDS` entry at 720 s** | **Chosen** (CTO, 2026-12-17) | This is the runner's own H4 rule ("tune per-suite at ≥1.5x worst observed"), and about 14 precedents follow it. One line. A hang still ends inside the leg's `timeout-minutes`, so it fails by name. (It *can* lengthen the leg on days when the leg's other suites finish early.) |
| B. Move the 76 rows into `luks-monitor-install-mutation.test.sh` | Rejected (re-affirmed by the CTO's second ruling, 2026-12-17) | The work moves instead of shrinking: the sibling would weigh about 231 s and face the same slow-runner coin-flip at 360 s. The base part takes about 3 s, so the sibling would still need the same 720 pin, as every heavy `-mutation` sibling already does. It would also add a new promoted floor in the `scripts/guard-vacuity-floor.test.sh` ledger (shrink-only, so this file and the new one would both need grounds), split the floor arithmetic, and need a new edge in `scripts/lib/test-affected-paths.sh`, new rows in both TSVs, and parity-table pin moves. |
| C. Two siblings (G1+G2 = 32 rows, G3+G4 = 44 rows) | Rejected for now | This is the only option that makes each suite shorter, but it costs about twice what B costs, and today nothing needs it: ci-deploy sets the leg's critical path. It is the planned next step if a re-evaluation trigger in #14339 fires. |
| D. Cheaper inner run (CSafeLoader, de-duplicating `strip()`) | Deferred, **#14339** | It changes the checker of a guard that passed security review (G4 sha256 change-detector pin nearby). The 20-40% gain is unmeasured. Even at that gain, p90 would be about 215-285 s against 360, which still falls short of the 1.5x rule, so A would still be needed. |
| E. Run mutation rows in parallel inside the suite | Not pursued | On a 4-vCPU leg already running 4 suites in parallel (`-P 4`), parallelism inside the suite takes CPU from the suites beside it. Precedent: `workspaces-luks-provision.test.sh` ran 6 rows in parallel and was still bound-killed at 360. |
| G. Rebalance leg 2/4 (coordinator proposal) | Rejected (CTO, second ruling, 2026-12-17) | Failed and passing attempts had identical leg composition, so composition is not the variable. Leg weights are already close (1969-2302 s). On another leg the suite lands on another slow runner. |
| F. `regenerate-shard-manifest.py --group infra --runs 5 --write` | Not pursued | The median weight is already correct (about 230 s vs 234 s committed). A write moves 17 unrelated suites. |

**CTO dissent (recorded):** raising the bound hides growth. Triggers to revisit, recorded in #14339: any rc=124 at 720, a CI p90 above about 480 s (2/3 of 720) counted from attempt-1 logs and not only from artifacts, or a new guard group adding 20 or more mutation rows. Any one of them means C+D, not another raise. Second dissent: ci-deploy goes RED on the same slow runners, so 720 cannot remove every leg-2 re-run until #13062 is split.

## Non-Goals

- Any edit to `luks-monitor-install.test.sh` itself (floor, rows, checker).
- Any change to suite-durations / suite-shard-legs rows, or a leg rebalance (CTO second ruling: composition is not the variable).
- Any change to `ci-deploy.test.sh` or its 900 s bound. The slow-runner evidence for it is posted on **#13062**, and its split is tracked there.
- Fixing the stale prose in the runner header and infra-validation.yml, and the 1200 s boot-unlock bound now equal to the 20-minute leg ceiling. Tracked in **#14340**.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing user-facing. The worst case is that a typo'd key makes the entry ineffective, and Infra Validation leg 2/4 keeps reddening about 1 run in 10 on this suite. That delays operator attribution on infra PRs. The runner itself runs only in CI and on operator workstations, but merging it is **not production-inert**. The diff is under `apps/web-platform/infra/`, so the merge fires two push-triggered workflows. `web-platform-release.yml` (`paths: apps/web-platform/**`; its `check_changed` pathspec `apps/web-platform/` also matches) cuts a release and redeploys the web-platform image. `apply-web-platform-infra.yml` (`paths: apps/web-platform/infra/**`) runs its push-triggered targeted apply against prd state. No `.tf` file and no runtime code changes, so the expected outcome is a redeploy with identical runtime behaviour and a Terraform plan of `No changes`. Deepen-pass check: `apps/web-platform/Dockerfile` does `COPY . .`, but `apps/web-platform/.dockerignore` excludes `infra/` and re-includes only named host-side files. `run-registered-suites.sh` is not among them, so the image *bytes* do not change; the release cuts a new version tag of an identical image. This is the same trigger path as every runner-only precedent, for example #11676. Clicking merge still authorizes both runs, so the PR body's first line says so (AC7), and the post-merge ACs verify both.
- **If this leaks, the user's data / workflow / money is exposed via:** no exposure vector. The diff is a timeout integer and a comment in a test runner. No secret, credential, or host configuration changes.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the change only alters how long a CI test may run before being killed, so even a total failure produces a red CI check and nothing else.
- `threshold: none, reason: the touched path apps/web-platform/infra/run-registered-suites.sh is a CI/local test runner that never executes on a production host or handles user data; the edit changes one per-suite timeout value.`

## Observability

```yaml
liveness_signal:
  what: Infra Validation deploy-script-tests leg 2/4 renders this suite as PASS or `RED <path>` (rc=124 on a bound kill) and uploads its duration in the suite-timings-infra-1 artifact
  cadence: every Infra Validation PR run touching the infra tree. On main pushes it runs only when the run is not a proven duplicate of the merged PR's green run (deploy-script-tests is gated on detect-changes pr_duplicate != 'true', #8919)
  alert_target: the PR's Infra Validation check status, and main-health-monitor for main
  configured_in: .github/workflows/infra-validation.yml (deploy-script-tests job, Upload suite timings step) and apps/web-platform/infra/run-registered-suites.sh (_SUITE_BOUNDS)

error_reporting:
  destination: GitHub Actions check run on the PR or main commit (Infra Validation)
  fail_loud: the leg log line `RED  apps/web-platform/infra/luks-monitor-install.test.sh` with rc=124 and elapsed seconds, plus the uploaded infra-suite-logs-N artifact

failure_modes:
  - mode: suite still exceeds 720 s (runner degradation or suite growth)
    detection: rc=124 RED for this suite on the leg, plus its row in suite-timings-infra-1 at 720000 with verdict FAIL
    alert_route: Infra Validation check red on the PR, and main-health-monitor on main
  - mode: entry key typo, so the bound silently falls back to 360
    detection: the Phase 2 key-is-live check at work time, and on CI a renewed rc=124 at elapsed=360s for this suite
    alert_route: Infra Validation check red on the PR
  - mode: suite time creeping toward the bound (growth hidden by the raise)
    detection: no automated detection. The first automatic signal is an rc=124 RED for this suite at 720 s on an Infra Validation leg. The p90 > 480 s trigger is a manual re-measure; the commands are recorded in #14339, and artifacts are kept 14 days.
    alert_route: Infra Validation check red (the 720 s RED), which routes to #14339's split-plus-speedup path, not another raise

logs:
  where: GitHub Actions run logs, the infra-suite-logs-N artifact (on failure), and the suite-timings-infra-N artifact (always)
  retention: 14 days (artifact retention-days in infra-validation.yml), and Actions log retention for run logs

discoverability_test:
  command: grep -c "luks-monitor-install.test.sh=720" apps/web-platform/infra/run-registered-suites.sh
  expected_output: "1"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Re-measure the suite on CI with `regenerate-shard-manifest.py --runs 5`." [issue #13796] | Research Insights §CI measurement, plus the dry-run regen recorded in Research Reconciliation | mapped |
| 2 | "Then either raise its per-suite bound with a recorded reason, or split its mutation matrix (G1–G4) into a sibling `-mutation` suite" [issue #13796] | Files to Edit: `run-registered-suites.sh` `_SUITE_BOUNDS` entry (raise, CTO-ruled) | mapped |
| 3 | "measure the suite's wall time on the CI leg and either raise its declared bound with the measurement cited, or move it to the critical-path front of its leg." [issue #13349] | Files to Edit entry (measurement cited in the comment). Critical-path front is already true (`start_offset=+0s`). | mapped |
| 4 | "One PR closing both issues." [brief] | Frontmatter `closes: [13349, 13796]`. The PR body uses `Closes #13349` and `Closes #13796`. | mapped |
| 5 | "Put this in the plan's evidence and hand it to the CTO ruling." [coordinator, 2026-12-17] | Research Insights §Attempt-1 kills; CTO second ruling (Overview, decision-challenges.md) | mapped |
| 6 | "splitting G1–G4 into a sibling -mutation suite and rebalancing leg 2/4" [coordinator, 2026-12-17] | Alternatives B and G | descoped — justification: the CTO's second ruling, 2026-12-17. Failed and passing attempts had the same leg composition, so rebalancing does not change the variable (runner speed), and a base/mutation sibling keeps about 231 s at the same 360 s coin-flip. The half-split stays the escalation in #14339. |
| 7 | "check whether leg 2/4 is overloaded in suite-shard-legs.tsv" [coordinator, 2026-12-17] | Research Insights §Attempt-1 kills (per-leg weight sums 1969/2227/2261/2302 s) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `apps/web-platform/infra/run-registered-suites.sh` `_SUITE_BOUNDS` entry | asks 2–3 | asked |
| Phase 2 key-is-live and duplicate-key checks | — | inferred — justification: the map has no lint, so a typo'd key has no effect without any signal (repo-research finding); without the check the fix can be a no-op that still passes CI |
| Follow-up #14339 (perf) | — | inferred — justification: CTO ruling deferred Option D, and the plan skill's deferral-tracking check requires an issue |
| Evidence comment on #13062 (ci-deploy near-bound on the same slow runners) | — | inferred — justification: the CTO's second ruling. The ci-deploy RED at 900 s on run 50081621602 is a pre-existing defect already tracked by #13062; adding the data there avoids a duplicate issue (`wg-when-an-audit-identifies-pre-existing`). |
| Follow-up #14340 (stale prose) | — | inferred — justification: `wg-when-an-audit-identifies-pre-existing`; found while verifying the bound's leg-ceiling reasoning |

### Split Assessment

- Subsystems touched: 1 — `apps/web-platform`
- Planned files: 1 | Estimated changed lines: about 9
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [ ] AC1: The exact element `"apps/web-platform/infra/luks-monitor-install.test.sh=720"` occurs once in `apps/web-platform/infra/run-registered-suites.sh`, and the key prefix `luks-monitor-install.test.sh=` occurs exactly once (Phase 2 checks 1–2 print `1` and `1`; check 1 prints `0` before the edit).
- [ ] AC2: The key is byte-identical to a live registered label, and the runner still parses (Phase 2 check 3 prints `1`).
- [ ] AC3: Anchor check: `for a in '#13349' '#13796' '#14339' 'not a measured ceiling' '50099447170' 'do NOT raise it again'; do grep -cF -- "$a" apps/web-platform/infra/run-registered-suites.sh; done` prints a non-zero count for every anchor. The entry's comment cites #13349 and #13796. It gives the dated n=40 sample, with its leg and artifact stated as history; p90 / worst PASS; the kill evidence; the phrase "judgement … not a measured ceiling"; and the hang-ends-inside-`timeout-minutes` reasoning. It ends with the do-not-raise-again pointer to #14339. It does **not** name the leg's critical-path suite.
- [ ] AC4: On the committed branch, `git diff --name-only "$(git merge-base origin/main HEAD)" HEAD -- apps/` prints exactly `apps/web-platform/infra/run-registered-suites.sh` (Phase 2 check 4). The suite file and both TSVs are untouched.
- [ ] AC5: Infra Validation on the PR head: the leg carrying this suite (2/4 at plan time, artifact `suite-timings-infra-1`) has an `apps/web-platform/infra/luks-monitor-install.test.sh<TAB><ms><TAB>PASS` row. This AC deliberately does NOT require every leg to be green. An unrelated suite's red on another leg is not a property of this diff (`cq-ac-must-not-depend-on-concurrent-sessions`); triage those reds on their own terms. A single PASS does not prove P1, because about 90% of runs passed before the fix. It shows only that the entry did not break the leg. P1's real evidence is the absence of a 360 s kill over subsequent runs, and the #14339 triggers watch for a regression.
- [ ] AC6: The PR body contains `Closes #13349` and `Closes #13796` on their own lines (not in the title). It records both CTO ruling lines (the first ruling and the second ruling on the coordinator's slow-runner evidence), links #13062, and states that leg 2/4 can still need an occasional re-run for ci-deploy alone until #13062 is split.

- [ ] AC7: The PR body's first line states that merging fires `web-platform-release.yml` (a redeploy with no runtime change) and `apply-web-platform-infra.yml` (a targeted apply, expected `No changes`).

### Post-merge

Both issues close on merge. There is no soak criterion, so no follow-through enrollment is needed (Phase 2.9.1).

- [ ] AC8: Get the merge commit with `SHA=$(gh pr view 14338 --json mergeCommit --jq .mergeCommit.oid)`. The `apply-web-platform-infra.yml` push run for `$SHA` must conclude `success`, and its plan log must read `No changes` for the web-platform root. Find it with `gh run list -R jikig-ai/soleur --workflow apply-web-platform-infra.yml --branch main --event push -L 10 --json databaseId,headSha,conclusion`. No `.tf` reads or hashes the runner (deepen-pass grep: no `run-registered` in any `*.tf` or `*.tmpl`; the only `filesha256` sites hash host scripts). So any planned change is drift unrelated to this diff, or a sibling merge's change. Stop, attribute it, and do not re-apply on this PR's behalf. The `web-platform-release.yml` push run for `$SHA` must conclude `success`, or a documented clean skip.
- [ ] AC9: Find the Infra Validation push run for `$SHA` with `gh run list -R jikig-ai/soleur --workflow infra-validation.yml --branch main --event push -L 10 --json databaseId,headSha`. Then run `gh run view <id> -R jikig-ai/soleur --json jobs --jq '.jobs[]|select(.name|startswith("deploy-script-tests ("))|{name,conclusion}'`. If those jobs were skipped as `pr_duplicate`, AC5 is the evidence. Otherwise run `gh run download <id> -R jikig-ai/soleur -n suite-timings-infra-1 -D <tmp>`, then `grep -F 'luks-monitor-install.test.sh' <tmp>/suite-timings.tsv`. The output must show `PASS`, unless the suite has moved legs, in which case use that leg's artifact. If the suite is ever bound-killed after this change, the leg annotation must read `suite exceeded its 720s bound`, not `360s`. That annotation is the direct proof that the entry is live.

## Test Scenarios

- Given the edited runner, when `--list` derives the suite set, then `apps/web-platform/infra/luks-monitor-install.test.sh` is listed exactly once, and the same literal is the `_SUITE_BOUNDS` key (Phase 2 checks 1 and 3).
- Given the unedited runner, Phase 2 check 1 prints `0`. This is the check's own RED, so it cannot pass without the edit.
- A real hang ending as `RED apps/web-platform/infra/luks-monitor-install.test.sh` (rc=124) inside the leg ceiling (P2) is not exercised by a test in this PR. It rests on the runner's existing bound mechanism, which `run-registered-suites.test.sh` T11f already covers with a fixture.

## Domain Review

**Domains relevant:** none

No cross-domain implications: this changes one per-suite timeout in the CI test runner. Product/UX gate not triggered (no UI-surface file in the Files lists).

## Dependencies & Risks

- **Risk: a raised bound hides growth.** This is the CTO's dissent. It is mitigated by the re-evaluation triggers in #14339 and by the per-run suite-timings duration feed.
- **Risk: a typo'd key with no effect.** Mitigated by the Phase 2 key-is-live check (AC2).
- **Risk: a concurrent sibling PR also appends to `_SUITE_BOUNDS`.** Appending at the end of an array can produce a textual conflict, but the conflict is trivial to resolve: keep both entries.
- No `.tf` change (the merge-triggered apply is expected to plan `No changes`; see User-Brand Impact), no host change, no secrets, no new autonomous task, no persistent store, no guard added. The IaC, GDPR, Encryption Posture, Task Design, Guard Contract, and ADR/C4 gates all skip. The ADR/C4 gate skips because the change applies the existing H4 rule (ADR-133) and makes no new architectural decision.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. This one is filled in.
- Do **not** run `regenerate-shard-manifest.py … --write` in this PR. The dry run already confirmed the weight.
- Do **not** run `scripts/test-all.sh` or a full local `run-registered-suites.sh` to "verify". A runner edit switches on the nested battery. Use the targeted Phase 2 checks and CI.
- If CI on the PR head shows this suite still over 720 s, stop and re-raise to the CTO with the new number. Do not bump again on your own; the dissent says C+D comes next.

## References

- Issues: #13349, #13796. Follow-ups #14339 (perf) and #14340 (stale prose and boot-unlock ceiling). Draft PR #14338.
- Runner: `apps/web-platform/infra/run-registered-suites.sh` (ATTRIBUTION block "H4 CPU/disk contention → … owned by _SUITE_BOUNDS; tune per-suite at ≥1.5x worst observed", and the `_SUITE_BOUNDS=(` array).
- Workflow: `.github/workflows/infra-validation.yml` (`deploy-script-tests`, `timeout-minutes: 20`, `Upload suite timings`).
- ADR-133 (contention owned by `_SUITE_BOUNDS`), ADR-188 (its rejection of raising a bound depended on a 15-min leg ceiling, now 20), ADR-240 (sharding).
- Precedent commit `5eee924229` (#11676).
