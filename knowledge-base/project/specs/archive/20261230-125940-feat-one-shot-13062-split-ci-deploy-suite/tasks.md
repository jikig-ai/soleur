---
lane: cross-domain
plan: knowledge-base/project/plans/archive/20261230-125940-2026-12-29-fix-split-ci-deploy-test-suite-plan.md
issue: 13062
---

# Tasks: split the ci-deploy test suite

Heavy suites run in CI only. Never raise a bound. The plan holds the anchors, the commands and the reasons.

Sections 1 and 2 were ticked for the eight-suite and twelve-suite cuts; where a number there differs, section 3 and the plan's
update notes are the current state (sixteen suites, fragments 01 to 22, fifteen new entrypoints).

## 1. Move the bytes

- [x] 1.1 Save the seven old fragments and the driver from `origin/main` in a scratch directory; note that commit.
- [x] 1.2 Write down the expected hunks (plan Phase 1, step 4).
- [x] 1.3 Cut fragments 08 to 12 at the anchors with a script; move the three helpers, `GCFG_AUTH_CANARY` and
      `CI_DEPLOY_ROOT_SKIPS=0` into 01.
- [x] 1.4 Add `assert_fixture_dir "$GAK_FIX"` at the top of 11 and 12; correct the skip message in 05.
- [x] 1.5 Write footer 13, the seven new entrypoints and the family index header (entrypoints 100755, fragments 100644).
- [x] 1.6 Extend the EXIT trap in 01 (one line) and reset `CI_DEPLOY_FOOTER_TOTAL` there.
- [x] 1.7 Rebuild each old fragment from its pieces and run the ordered diff, `bash -n`, and ShellCheck per fragment.
- [x] 1.8 Run both mutation matrices on stand-in fragments and keep the output for the PR body.

## 2. Update every reader

- [x] 2.1 Remove the 900 s entry from `_SUITE_BOUNDS` and `suite-bounds-baseline.tsv`, and the row in
      `scripts/suite-weight-exemptions.tsv`.
- [x] 2.2 `sandbox-canary-soak.test.sh`: exclude 08 in place of 03, and correct the comment.
- [x] 2.3 Comments: `lint-trap-tempfile-ownership.py`, `restart-inngest-server.yml` (two), `infra-validation.yml`,
      the `jq` table in `run-registered-suites.sh`; three pointers in the `canary-probe-set.md` runbook.
- [x] 2.4 `grep-q-pipe-guard.test.sh`: fragment alias in `pj_sourced`, two probe rows, pins unchanged. Start from main's
      version once PR 14866 has merged.
- [x] 2.5 Two comments that name `CI_DEPLOY_ASSERT_FLOOR`. Leave the pinned comment in `scripts/cutover-inngest.sh`.
- [x] 2.6 Regenerate `fixture-relative-assert.baseline.txt`; family total 34 or lower; add the dated note.
- [x] 2.7 Commit, then check that `--enumerate` lists the sixteen family suites.
- [x] 2.8 Run the generator command; both infra tables must have the sixteen family rows. Commit.
- [x] 2.9 Classify every remaining `ci-deploy.test.sh` hit.

## 3. Prove it in CI

The first run (52629698212, eight suites) put four parts over 180 s. Each was cut once more on 2026-12-30: twelve suites.
Run 52643955207, on slower runners, put state-file (221 s) and key-overlay-refusal (181 s) over 180 s, with relay-hostkey at 166 s.
All three were cut again the same day: sixteen suites, 895 rows. 3.1, 3.2 and 3.4 are repeated for that cut.

- [x] 3.1 Push with `exit 1` as the footer's last line. Wait for the leg 2 log artifact.
- [x] 3.2 Check sixteen result lines, sum 895, 0 failed; the name diff is three added lines, all row 7.13; the four 7.13 rows sum to 43.
- [x] 3.3 Any part over 180 s: cut again at the named heading and repeat 3.1.
- [x] 3.4 Remove the `exit 1` line (a one-line commit).
- [x] 3.5 At least three Infra Validation runs of the final split; every uploaded family time at or under 180 s, no rc 124.
- [x] 3.6 One monitor dry run on the branch with every part inside 360 s.

## 4. Prices, order, merge

- [x] 4.1 Re-seed the sixteen rows with the CI medians through the generator.
- [x] 4.2 List the open and queued PRs that edit the tables again; apply the order rule with PR 14866.
- [ ] 4.3 After every merge of main and just before arming: `git diff` of the old fragments since the "before" commit is
      empty, or the change is ported and 1.7, 3.1 and 3.2 are repeated.
- [x] 4.4 PR body: `Closes #13062`, `Ref #11556`, `Ref #14345`, `Ref #14354`, the evidence, and that this PR alone does not reach 300 s.

## 5. After the merge

- [ ] 5.1 Before and after numbers on #11556.
- [ ] 5.2 Note on #11679 about the next full infra regen.
