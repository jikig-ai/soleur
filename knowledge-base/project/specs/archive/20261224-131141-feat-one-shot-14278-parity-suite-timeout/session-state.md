# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/archive/20261224-131141-2026-12-24-fix-provisioner-parity-mutation-suite-bound-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14278-parity-suite-timeout-20261224T091412Z
- cto_spawns=1

### Errors
None blocking. Research, discovery and spec-flow agents were skipped; deepen-plan ran two reviewers plus the CTO.

### Decisions
- CTO ruling: make each row cheaper (a filter line in the guard, one recursive copy in the battery); no split, no parallel rows.
- The 720 s bound, the durations row and Guard 2 stay unchanged; #13055 stays out of scope.
- AC4: 360 s or less on the first completed leg 1/4 run, no reruns for a better number; slower but passing means Ref, not Closes.

### Components Invoked
soleur:plan, soleur:deepen-plan, soleur:engineering:cto, code-simplicity-reviewer, architecture-strategist

## Operator Constraints
- Do not touch the worktrees feat-12867-jump-d-flip or feat-12867-jump-e-drain.
- No .tf edits. The production jump flip (#14397) merges only on the owner's typed go.
run_health_dir: .soleur/runs/feat-one-shot-14278-parity-suite-timeout-20261224T091412Z

## Review Phase
- Panel: 8 of 8 seats returned on f37e886 (tier none, source plan; class code; design-risk no). Seat-guard canary: denied.
- Raw findings: 0 P1, 1 P2, 11 P3. pattern-recognition and security reported none. No finding contradicts a CTO ruling.

### Dedup ledger
| # | Sev | Finding | Reported by | Provenance | Disposition |
|---|-----|---------|-------------|------------|-------------|
| 1 | P2 | `restore()` skips a file missing from the pristine copy (cp -R returns 0) and keeps the previous mutation | structural, architecture | pr-introduced | fixed inline: `restore()` copies the explicit file list, so a missing file is a cp error, FATAL + exit 2 |
| 2 | P3 | An extra file in PRISTINE_REPO is copied into the sandbox; X24's comment did not say to remove it first | git-history, architecture, structural | pr-introduced | fixed inline: only listed files are copied |
| 3 | P3 | No case covers the `${var}` token, so the new filter could lose it unnoticed | test-design | pre-existing, widened by the filter | fixed inline: control-E |
| 4 | P3 | "a large share of the suite's time" overstates it (about 16%) | code-quality | pr-introduced | fixed inline: claim removed |
| 5 | P3 | Both new comments can be shorter | simplicity | pr-introduced | fixed inline |
| 6 | P3 | The FATAL text no longer names the file | git-history | pr-introduced | fixed inline: the FATAL text points to cp's own error, which names every file that failed |
| 7 | P3 | The setup loop's copy into the sandbox is redundant | simplicity | pre-existing (the baseline restore always rewrote it) | wontfix: no measurable gain |
| 8 | P3 | Files a case creates in the sandbox are removed by unchecked `rm -f` | structural | pre-existing, not a regression | wontfix: each is removed before the next case, and a deleting restore would break X19 and the scratch .git |

structural-cause roll-up: rows 1, 2 and 6 are one gap: `restore()` moved from an explicit file list to "whatever PRISTINE_REPO holds". The structural-enumeration seat found all but row 6.

### Fix round 1 (range f37e886..b1aee31, 6 of 6 seats)
0 P1, 0 P2, 13 P3 raw. Security and architecture reported none.
- Adopted: one `cp --parents` over the file list in `restore()` (simplicity). It closes rows 1, 2 and 6 in code and removes the X24 comment, which gave a wrong reason (git-history, code-quality).
- Adopted: control-E comment, ledger rows 1, 2, 6 and 7, shorter plan amendment.
- Wontfix: a red twin for control-E (test-design, optional). It guards against a second writer of vector.toml that does not exist.
- Wontfix: wording of two pushed commit messages (git-history). The squash commit replaces them.

### Verification pass (6c06589, 1 seat)
0 P1, 0 P2, 2 P3, both wording in these records and fixed. Rows 1 to 6 are closed. Battery on the final code: 144 passed, 0 failed.
