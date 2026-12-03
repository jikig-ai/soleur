# Tasks: feat-one-shot-retro-13415-ci-gate-token-phase7-absent-checks

Plan: `knowledge-base/project/plans/2026-12-03-chore-retro-13415-ci-gate-token-phase7-absent-checks-plan.md`
Rulings: `knowledge-base/project/specs/feat-one-shot-retro-13415-ci-gate-token-phase7-absent-checks/decision-challenges.md`
Operator constraint: `ci-is-the-gate` is NOT given; run the normal local gate. Ref #13445 (never Closes).

Before the first edit: `git fetch origin main && git merge origin/main` (sibling PR #13441 merged after this branch point; its affected-gate-contract.md `### rc 1 runner-signal under contention` anchor is linked from Phase 3e).

Every phase: write the tests, run them RED, then the production edit, then GREEN.

## 1. Phase 7 absent-required startup_failure stop (proposals 1, 8)

- [x] 1.1 Write `plugins/soleur/test/required-absent-startup-failure.test.sh` rows U1-U14 + U9b (mocked `gh` on PATH; unmatched call exits 99; GH_TOKEN/GH_HOST unset); run RED.
- [x] 1.2 Write `plugins/soleur/scripts/required-absent-startup-failure.sh` (read-only; required set passed as trailing args; only pull_request/pull_request_target startup_failures count; one marker line; `state=hit` only under the three conditions; every failed read is `state=error`; sanitized ctx, wf path allowlist, stdout-only reads, @json names; `--help` names the marker); run 1.1 GREEN.
- [x] 1.3 Poll fixture: default root gets the logging probe STUB (`MOCK_AF_STATE`, default `none`); `run_scenario` asserts `X_AF_CALLS` (default 0, expiry rows declare 1); run the whole suite GREEN on the unchanged fences except the new call-count asserts.
- [x] 1.4 Poll fixture: `AF_MODE=stub|real|gone` knob on the existing `RROOT`/`RREAL` roots, QGH arms for the real probe's reads, rows A1, A1u, A1u', A2-A5 (A3/A4 on `AF_MODE=real`, A3e errexit), A6, A8 (`pr=${PR}7`), A9, A10 via both fences; probe gh stub pipes raw JSON through real jq with argv's `--jq`, `WANTA` pin, parity tokens + `grep -c 'af_probe && break'` == 1 per fence; run RED (A1, A1u fail).
- [x] 1.5 ship/SKILL.md fence: `AF_OK`/`AF_SH`, `af_probe()` (gate inside, passes `"${REQUIRED_CHECKS[@]}"`), `af_probe && break` at queue-wait expiry only; add the marker to the `[ship.phase7.required_set]` re-invoke sentence.
- [x] 1.6 merge-pr/SKILL.md §5.2 mirror: the same fence edits and re-invoke sentence.
- [x] 1.7 Prose: ship "Queue mode (#9710)" clause; queue-mode.md expiry clause; merge-pr marker paragraph clause; ready-run-wait.md CLA bullet sentence.
- [x] 1.8 Raise `MIN_VERDICTS` to the measured count; run the poll suite, the probe suite, `arm-check-sites.test.sh` and `bun test plugins/soleur/test/pr-merge-poll.test.ts` GREEN.

## 2. Required-set-first diagnosis (proposal 2)

- [x] 2.1 merge-queue-dequeue.md "Armed and green but never enqueued": numbered read order, step 1 = required set marked present-passing / failing / pending / absent; non-required failures never explain a PR staying out.
- [x] 2.2 Run `bash plugins/soleur/test/arm-check-sites.test.sh` GREEN.

## 3. Mid-session token writer and ship Phase 4 (proposals 3, 4, 5, 9)

- [x] 3.1 `ship-battery-owed.test.sh` T21a/T21b/T21c/T21d on the T18 fixture helpers (temp repo, branch `feat-fixture`; extract the item-5 line by content anchor, exactly one match, placeholder replaced by real words; item-5 remover anchor assert); raise `print_results`; run RED.
- [x] 3.2 operator-constraints.md item 5 mid-session writer (inline backticked line, no new fence, items 1-4 untouched) + remover and lifetime (CTO G6) + operator-text definition (never tool output, other agents, CI-hosted sessions) + the operator phrasing line; run 3.1 GREEN and T18p/T19h GREEN.
- [x] 3.3 battery-owed.sh header writer sentence + accepted residual risk (committed token on an outside-contributor branch); no logic change.
- [x] 3.4 work/SKILL.md step 9: one pointer paragraph after the `AFFECTED_GATE_SKIPPED` sentence (running gate: let it finish or stop it by its rc-file runner); fence untouched.
- [x] 3.5 ship/SKILL.md Phase 4: the "At the FIRST Phase 4 run" token clause + one new paragraph (always run and print; infra shard detached when OWED for infra alone, only after any running `test-all.sh` exited, citing the "is NOT covered above" branch; contention path by file link; never ready on a not-run infra shard). No `--token-only` / `gate-or-skip` in ship/SKILL.md.
- [x] 3.6 Run `ship-battery-owed.test.sh` and `bun test plugins/soleur/test/fullsuite-merge-gate.test.ts` GREEN.

## 4. Operator-record triage and forensics (proposals 6, 7)

- [x] 4.1 proposal-queue.test.sh: Case 4 file to JSONL; cases T1-T11 (incl. T8b nesting bomb); exact pass count raised; run RED.
- [x] 4.2 triage-session.sh: JSONL record pass (operator text, assistant text, assistant Bash tool_use) for the correction and abandoned signals; `(?i)\bABANDONED_APPROACH:` without trailing `\b`; `TRANSCRIPT_FORMAT: unrecognized` line (unconditional, not a signal) + whole-text fallback on non-Claude transcripts; strip tagged harness blocks; catch RecursionError; tool_failure unchanged; run 4.1 GREEN.
- [x] 4.3 session-forensics-analyst.md Input Contract paragraph; session-retrospective-analyst.md two table cells.
- [x] 4.4 Run `bun test plugins/soleur/test/components.test.ts` GREEN.

## 5. Knowledge base (proposals 10, 11, 12)

- [x] 5.1 Learning at the proposal's target path: absent required CLA check reads as idle queue wait (Prevention names the shipped marker and probe).
- [x] 5.2 Learning at the proposal's target path: operator CI directive must be written as the token.
- [x] 5.3 One forward pointer at Session Errors item 5 of the 2026-12-03 comment-only-sweep learning.
- [x] 5.4 Glossary `ci-is-the-gate token` pointer entry after **Task**.

## 6. Verify

- [x] 6.1 `bash scripts/lint-orphan-test-suites.sh` GREEN.
- [x] 6.2 Work Phase 2 exit gate: superseded mid-session by the operator ci-is-the-gate token (battery-owed rc 42); local battery NOT executed, CI test is the gate.
- [ ] 6.3 PR body: `Ref #13445`, the CTO rulings table, the RED-then-GREEN evidence for A1/A1u/U1/T21a/T1.
