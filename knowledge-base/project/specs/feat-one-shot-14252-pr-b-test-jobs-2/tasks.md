# Tasks — #14252 PR-B

Plan: `knowledge-base/project/plans/2026-12-23-ci-flip-test-jobs-2-after-ab-plan.md`. Rulings: `decision-challenges.md`.

## 1. Probe, tests first

- [x] 1.1 Write `scripts/followthroughs/w2-rollout-drift-14252.test.sh`, one named case per Guard Contract row plus H1 to H3. See it fail.
- [x] 1.2 Write `scripts/followthroughs/w2-rollout-drift-14252.sh`: verdict mode and `--measure`. Both files mode 100755.

## 2. Registration and retirement (before the smoke)

- [x] 2.1 Delete `serial-source-ready-14252.sh`, its test, `run_suite` line, affected-paths array and census row.
- [x] 2.2 Register the new suite and its affected-paths array. Add a census row (`exclude`, `named-file:`) only if the check asks.
- [x] 2.3 Run `python3 scripts/regenerate-shard-manifest.py --incremental --write`. Keep one row out and one in per TSV.
- [ ] 2.4 Run the kb-consumers, fixture-relative-assert and census checks.
- [x] 2.5 Reword the three "precondition probe" comments.

## 3. Flip and evaluator

- [x] 3.1 Add `SOLEUR_TEST_JOBS: "2"` to ci.yml's `test-scripts` runner step `env:`, and correct that job's packing comment in the same commit.
- [x] 3.2 Write `ab_gates.py` and check its ratio on the December artifacts before 2026-12-29.
- [x] 3.3 Create `ab-measurements.md` with the rules, the flake table and an empty ledger.
- [x] 3.4 Fill the flake table: check #13380 and #13508, search or file issues for `scripts/test-all-killed-classification` and `plugins/soleur/skills/mastra/test/privacy-check.test.sh`.
- [ ] 3.5 Run the affected gate, the secret scan, then push. Wait for the pull_request run to finish.

## 4. Series

- [x] 4.1 W=2 smoke until 12 legs are green. Record the frozen SHA.
- [x] 4.2 Create `ab-14252-w1` (frozen SHA minus the flip line), secret scan, push.
- [ ] 4.3 Run 5 pairs, W1 then W2, one run at a time. Ledger row at dispatch, completed at the end.
- [ ] 4.4 If Gate 1 is inconclusive, run exactly 3 more pairs, once.

## 5. Verdict

- [x] 5.1 Run `ab_gates.py`, write the gate table, delete the W=1 branch and worktree.
- [x] 5.2 FAIL, or NO VERDICT with no restart left: post the table on #14252, close #14581, ship the probe deletion separately, stop. Done 2026-12-24: reliability gate failed, #14581 closed unmerged, deletion shipped in #14615. The PASS path (5.3 to 6.3) does not apply. A new attempt needs #13330 fixed first.
- [ ] 5.3 PASS: compute the serial baseline, write it into the probe and `ab-measurements.md`.
- [ ] 5.4 Amend ADR-238. Correct ADR-240, ADR-242 and the two runbooks.
- [ ] 5.5 Enroll #14252 (label, directive with `secrets=GH_TOKEN`, `earliest` 7 days ahead), read it back, run the probe once (expect exit 2).
- [ ] 5.6 Mark the PR ready. Body: `Ref #14252`, `Ref #11556`.

## 6. After the merge

- [ ] 6.1 Set `earliest` to the PR's `merged_at`.
- [ ] 6.2 Comment on #14252, #14478 and #14543.
- [ ] 6.3 Still unmerged on day 6: move `earliest`, or remove the directive and label.

## 7. Attempt 2 (PR #14663, series 3)

Sections 4.3 to 6.3 above are superseded by this list.

- [x] 7.1 Merge main, fix #13380 (PR #14664, same commit here), refresh the flake table, point the probe at #14663.
- [x] 7.2 Secret scan, push. The D10 fix is reviewed before the freeze (P15); the rest of the branch after a PASS, because probe and document edits void nothing (R4).
- [x] 7.3 W=2 smoke until 12 legs are green. Record the frozen SHA, build `ab-14252-w1`, secret scan, push it.
- [x] 7.3a Series 3 ended as NO VERDICT at its first W=1 run. Record it, and report it on #14252.
- [x] 7.3b Series 4 preparation (P23): T4g fix reviewed (#14670), red-leg sweep triaged, main merged, T4g commit here, old W=1 branch deleted, secret scan, push.
- [x] 7.3c Series 4 W=2 smoke until 12 legs are green, not before 00:05 UTC. Record the frozen SHA, build `ab-14252-w1`, secret scan, push it.
- [x] 7.4 Stopped in pair 3: NO VERDICT (untabled W=1 red, `tests/scripts/tmp-purge`). Was: run 5 pairs, W1 then W2, one run at a time. If Gate 1 is inconclusive, exactly 3 more pairs, once.
- [x] 7.5 Run `ab_gates.py`, write the gate table, delete the W=1 branch and worktree.
- [ ] 7.5b With the verdict docs: in the #13380 learning, "Only a test that reads combined output strictly does" becomes "Of the existing tests, only those that read combined output strictly do" (review of #14664, optional).
- [ ] 7.5c With the verdict docs, once #14671 is on main: in the #14391 learning, "The stub world … now has a `git`" becomes "`operator-agent-runnable` now adds its own `git` to that world"; `pipefail` reports 141 only "when the program exits 0"; and the counts of what each review round added go. In `work-test-harness-sharp-edges.md` the bullet about unread pipes moves out of the policy-hook list to a heading of its own.
- [x] 7.6 FAIL, or a second NO VERDICT (this is the case; the doc PR is from branch `fix-14252-tmp-purge-flake-and-verdict-docs`): post every series on #14252, close #14663, correct ADR-238 and the two runbooks in a small PR, stop.
- [ ] 7.7 (does not apply) PASS: compute the baseline, write it into the probe, amend ADR-238, ADR-240, ADR-242 and the runbooks, enroll #14252, run the probe once (expect exit 2), mark ready.
- [ ] 7.8 (does not apply) After the merge: 6.1 to 6.3 above.
