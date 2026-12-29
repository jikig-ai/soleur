# Tasks: the affected pre-pass and NUL bytes or killed tools (#14651)

Plan: `knowledge-base/project/plans/2026-12-27-fix-affected-prepass-nul-and-killed-stage-plan.md`
Rulings: `decision-challenges.md` in this directory
Lane: cross-domain (no spec.md on this branch, fail-closed default)

Local runs: `systemd-run --user --scope -q -p CPUQuota=200% -p MemoryMax=4G`, one or two at a time. CI's required `test` check is the full battery. Nothing under `apps/web-platform/infra/`, no shard duration table and no `scripts/lib/test-affected-paths.sh` is edited.

## Phase 1: declared differences first

- [x] 1.1 Create `measurements.md` in this directory
- [x] 1.2 Write `declared-differences.tsv`: one edge gained, the exact probe lines gained by four files, two rows with a changed order
- [x] 1.3 Write `check-declared.sh` and try it on the five made-up inputs; only the first passes
- [x] 1.4 Commit 1.1 to 1.3 before any comparison runs

## Phase 2: commit 1, nothing changes on a healthy run

- [x] 2.1 Failing rows: killed `grep`, `sed`, `sort` on the real runner (stand-in aimed at a feed, with a log), `grep` that exits 2, `sed` that exits 1 in front of a busy `grep`, killed feed 2, feed 3, path `sed`, label `tr`, replayed broken file, receipt mode, receipt mode without the helper, `foo-edge` first in the stream, staged line, exit 4 with a subagent and with a sibling
- [x] 2.2 Failing rows: `_diff_edge_hit` with no temp space (both `glob:` forms), lib without the split helper (both checks), dead last `awk` on a selection-cache hit
- [x] 2.3 Failing rows: `BASHPID` unset, bash older than 4.2, table of reasons and classes, the runner's own log through the refusal classifier, name check with a stand-in, census of the span
- [x] 2.4 `_affected_split` in `scripts/lib/affected-glob.sh`; name in the runner's `unset -f` line and `_AFF_LIB_OK` test
- [x] 2.5 `_AFF_FEED_BROKEN`, `_affected_feed_broken`, `_affected_feed_rc` (last bad stage) inside the derive span; cleaned name
- [x] 2.6 Four feeds, memo replay and word split on the new shape; `tr` and `sed` sites; name check
- [x] 2.7 Selection walk: `extraction-failed`, one shared skip for the zero-selected and registration checks, `status=` and `at=` on stdout, stderr text by status class (one more line under staged scope)
- [x] 2.8 Receipt mode: helper test first; `ERROR:` with file, status and action on stdout, exit 2
- [x] 2.9 Runner-in-the-diff string tests, and the three tests that read that text
- [x] 2.10 `_diff_edge_hit`: split helper in both loops, fail-wide test for both functions
- [x] 2.11 `_sc_lookup`: capture, check, print
- [x] 2.12 `battery-refusal-wait.sh` arm and header; ADR-196 line; `work/SKILL.md` paragraph at least 37 bytes shorter; failure text of rows `q4` and `d` in `scripts/test-all-affected.test.sh`
- [x] 2.13 `soleur_scratch_session_begin`: version check first, then `${BASHPID:-}`
- [x] 2.14 Raise the case floors with the rows; run the changed suites locally; run the two derive suites and the new selection-cache rows on bash 3.2.57
- [x] 2.15 Commit 1

## Phase 3: commit 2, the declared change

- [x] 3.1 Failing rows: NUL file per feed; unquoted `cd` target, plain and with `2>/dev/null`
- [x] 3.2 `-a` on the four feed `grep` calls; census row now requires it
- [x] 3.3 Trim the `cd` target and strip the redirect
- [x] 3.4 Remove the `grep -a` stand-in from P1 and P2; correct the comment above P2
- [x] 3.5 Commit 2

## Phase 4: records and wording

- [x] 4.1 ADR-242 amendment and `amended_by` entry; one sentence in ADR-250
- [x] 4.2 Comment at row T23
- [x] 4.3 The five text corrections (six files)
- [x] 4.4 Follow-up issue: five unread git statuses (E8) and `audit-suite-reads.sh` (F3); search for an existing one first

## Phase 5: proof, after the last code change

- [x] 5.1 Commit 1 against the merge-base: per file and whole stream, caches off, tree commit written down, no difference
- [x] 5.2 Commit 2 against commit 1: exactly the declared list
- [x] 5.3 Reach of the NUL files over all registrations
- [x] 5.4 Real tree, stand-in `grep` on feed 1
- [x] 5.4a Review fixes, class 1 (`1c2e6b2a62`): record sum from memory, mark read in the store, both key `awk` calls and the `cat`, infra list as a string test, advice texts, wider B19
- [x] 5.4b Review fix, class 2 (`ecc955c814`): `LC_ALL=C sed` in feed 1; nothing added to `declared-differences.tsv`, decided before the comparison ran
- [x] 5.4c Contract, skill, ADR and plan texts follow the rulings of 2026-12-28
- [x] 5.4d Comparison repeated on `ecc955c814`: class 1 and class 2 fixes change nothing, `main` against the final code shows exactly the 58 declared entries
- [x] 5.4e Fix round 1: 9 of 9 seats, one P2 in the texts; `f94bcd9962` (class 1) and `d713210535` (class 2, declared effect none), rows T29c, T30, NB3 new and N13 changed
- [x] 5.4f Comparison repeated on `d713210535`: both fix commits change nothing, `main` against the final code shows exactly the 58 declared entries
- [x] 5.4g Verification pass (P3 4), 12-seat round (P3 9), one reviewer for the last commit; comparison repeated on `50f51ade88` and `d28ac12e86` against `main` at `9db08b09f9`: the 58 declared entries
- [ ] 5.5 Any later edit to the runner or its libs, or a merge of `main` that touches them: compare the final head with the merge-base again
- [ ] 5.6 Re-read #14826, #14800 and #14790 at each merge of `main`
- [ ] 5.7 Pull request: `Closes #14651` only, Review-Evidence in the machine format, CI's `test` check green
