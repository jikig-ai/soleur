# Tasks: FR-S2 codeload classification (#14599)

lane: cross-domain

Plan: `knowledge-base/project/plans/2026-12-23-fix-fr-s2-probe-codeload-token-302-classification-plan.md`. Item numbers below refer to its phases.

## 1. Tests first (plan Phase 1)

- [x] 1.1 Stub: URL from stdin config, `-H` inspection, API 302 for every SHA, `legacy.tar.gz` route with its own override key, exit-18 override (items 1, 2)
- [x] 1.2 `clean` assertions, replacing the stale 302 row (item 3)
- [x] 1.3 Scenarios `follow-bad`, `follow-cut`, `follow-grant`, and the non-gzip override in `ctl-iii` (items 4 to 6)
- [x] 1.4 Unit rows for `fr_s2_follow_url` (item 7)
- [x] 1.5 Pins, counts 8 to 12, `SCEN_FLOOR` 111, `MIN_TESTS` (items 8, 9)
- [x] 1.6 Run the suite (about 280 s), save only the `FAIL:` label lines and the count to `red-run.md` here

## 2. Fix (plan Phase 2 and Design)

- [x] 2.1 `anon_get`, replacing the inline anonymous call
- [x] 2.2 `fr_s2_follow_url`
- [x] 2.3 `http_attempt` hop, old 302 arm deleted, `http_leg` passes the repo and prints `follow=` and `grant=`
- [x] 2.4 Header: the redirect sentence and the T5 note

## 3. Checks (plan Phase 3)

- [x] 3.1 In one tool call, after a load check: the probe suite, shellcheck, `fixture-relative-assert.test.sh`, `grep-q-pipe-guard.test.sh`, the affected gate (the affected gate did not finish: see session-state.md, Verification pass)
- [x] 3.2 Mutation matrix, every row seen RED (at most three suite copies at a time)
- [ ] 3.3 CI's required `test` check on the pushed head

## 4. Ship (plan Phase 4)

- [ ] 4.1 `soleur:ship` with `Ref #14599`, `Ref #13946`, `Ref #11637`, no closing keyword

## 5. After merge and postmerge (plan Phase 5)

- [ ] 5.1 Re-check the three environment secret names
- [ ] 5.2 Dispatch, find the run, arm the Monitor watch (OP-APPROVE-RUN)
- [ ] 5.3 Apply the outcome table
- [ ] 5.4 One #13946 comment
- [ ] 5.5 Close #14599 only under AC10
