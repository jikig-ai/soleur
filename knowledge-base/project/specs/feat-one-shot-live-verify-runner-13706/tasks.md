# Tasks: fix live-verify runner (ubuntu-26.04 Playwright) + #10082 stack limit

Plan: `knowledge-base/project/plans/2026-12-08-fix-live-verify-runner-ubuntu-2604-playwright-plan.md`
Rulings: `knowledge-base/project/specs/feat-one-shot-live-verify-runner-13706/decision-challenges.md` (Q1-Q11)
PR: #13738 (draft). Body: `Ref #13706`, `Ref #10082`, `Ref #11637` only.

## Phase 0 — Ratchet first

- [ ] 0.1 Bump `BASELINE_DECLARED_PROBES` in `plugins/soleur/test/preflight-discoverability-test.test.ts` to the count the G1 test receives at the current merge base (112 at `f3d4cb71ee`), with the PLACEMENT/TRUTH/NO SUBSTITUTE comment.

## Phase 1 — Guards first (RED)

- [ ] 1.1 Write `plugins/soleur/test/playwright-host-runner-pin.test.sh` (Guard 1: ROOT argument, `git archive` fixtures, allowlist `{ubuntu-22.04, ubuntu-24.04}`, lockfile 1.58.2 tripwire, `e2e` container tag lockstep, package.json and composite-action census, run-text and census comment filters; rows M1-M6, M8-M15, H1-H6). `git add` it, then confirm RED on the current tree.
- [ ] 1.2 Write `scripts/followthroughs/live-verify-runner-pin-13706.test.sh` (Guard 2: strict-argv `gh` stub with a refusal log asserted empty, rows G1-G14, H7-H9). RED.
- [ ] 1.3 Add arms T7, T8, T8b, T10, T11 to `plugins/soleur/skills/review/test/review-scan-gate.test.sh` (host-limit preamble with counted SKIP; the stub records the limit after its `--version` exit; exact line counts; T10 in `short` mode with a python3 wrapper). T7, T8, T8b, T11 RED; T10 is a regression guard, green before and after.

## Phase 2 — Pin and prose (Guard 1 GREEN)

- [ ] 2.1 `.github/workflows/web-platform-release.yml`: `live-verify` `runs-on: ubuntu-24.04` plus an undo-trigger comment; refresh the two `ubuntu-latest` comments. Nothing else changes.
- [ ] 2.2 File the Playwright-bump tracking issue (with the bump-touchpoint checklist) and put its number in the pin comment and the ADR amendment.
- [ ] 2.3 File one cleanup issue to delete `scripts/watch-live-verify-pass.sh` and `.github/workflows/live-verify-pass-watch.yml`, citing the echoed-source defect. Do not delete them in this PR.
- [ ] 2.4 Edit the comments in `run.ts` and `cookie-injection.test.ts`; add the ADR-064 amendment and the clause fix.
- [ ] 2.5 Guard 1 GREEN.

## Phase 3 — Follow-through probe (Guard 2 GREEN)

- [ ] 3.1 Write `scripts/followthroughs/live-verify-runner-pin-13706.sh`: exits 0 or 2 only, walks up to 100 completed `workflow_run` runs newest first, selects by label `["ubuntu-24.04"]`, reads the harness-step log with a timestamp-anchored `RESULT: PASS`, prints `NO-PASS:`/`TRANSIENT:`.
- [ ] 3.2 Add a `run_suite` line to `scripts/test-all.sh`. Guard 2 GREEN; `lint-followthrough-varq-ban.sh` and `lint-orphan-test-suites.sh` clean. Handle the affected-tests UNCLASSIFIED case if it is reported.
- [ ] 3.3 Run the probe locally once: expect `NO-PASS: pinned=0`, exit 2.

## Phase 4 — #10082 (separate commit)

- [ ] 4.1 `review-scan-gate.sh`: wrap both attempts in one subshell (`ulimit -S -s unlimited` with a fallback to the hard limit, redirects on the `exec`), print the diagnostic conditionally, set `sem_rc=$?`. T7, T8, T8b, T10 and T11 GREEN, and the whole suite GREEN.
- [ ] 4.2 AC-9 run: `( ulimit -S -s 16384; bash plugins/soleur/skills/review/scripts/review-scan-gate.sh apps/web-platform/scripts/live-verify/run.ts plugins/soleur/skills/review/scripts/review-scan-gate.sh )` gives `ok`, `rules=` > 0, and empty stderr. The `.ts` file is deliberate: it is the #10082 symptom.
- [ ] 4.3 Add a dated correction to `knowledge-base/project/learnings/2026-12-08-three-of-pr3a-ship-blockers-already-had-answers-on-file.md`.

## Phase 5 — Ship

- [ ] 5.1 Copy the probe to the main checkout (untracked). Add the column-0 directive to #13706 with `earliest=` at least 72h out (after the merge) and `secrets=GH_TOKEN`, and add the `follow-through` label. Confirm with `DRY_RUN=1 bash scripts/sweep-followthroughs.sh` that the sweeper finds the directive and skips until `earliest`.
- [ ] 5.2 PR body: Ref-only lines, a `## Changelog` section, `semver:patch`, and the AC-9 receipt line. No `docs/legal/**` changes, and the proxy image's product name is never spelled.

## Post-merge

- [ ] 6.1 The release for the merge SHA runs `live-verify` on an `ubuntu-24.04` image, the install step succeeds, and a `RESULT:` line is present (AC-14).
- [ ] 6.2 #13706 closes through the sweeper once a pinned PASS is recorded (AC-15).
