# Measurements: feat-one-shot-13221-faster-suite-selection

Merge base of the branch at the time of writing: `a88c5da681d2ca6a5de550eb28f9d2ba546e8eeb`. All local runs are capped at one core and 1.5 GB.

## Failing tests before the change (tasks 1.2 to 1.5)

Run on the unchanged runner and cache lib.

| Suite | Rows that fail | Result |
|---|---|---|
| `scripts/test-affected-derive-cache.test.sh` | T13b, T13c, T13d-2, T13d-3, T13d-5, T13d-6, T13d-7 | 23 of 30 pass |
| `scripts/test-affected-derive.test.sh` | W1 to W6, N14 | 157 of 164 pass |

Trace lines at N and 2N: variables 8,717 and 26,957 (3.1x), memo 22,298 and 76,988 (3.5x), store 638 and 1,238 (1.9x).

W1 to W3 later gained a minimum growth, so a 2N fixture that is really N fails too.

## Measuring on this host

The CPU has two core types (0 to 7 fast, 8 to 15 slow). An unpinned run moves between them: the same code
varied by up to 2x in CPU time, and a hardware counter opened the generic way counts only the fast ones (3.68G, then 1.55G for one version). Every comparison below is pinned to cores 0 to 7 and uses user-mode
instruction counts, which repeat to three digits.

## Cost after each commit (instructions, recording on, no store)

| Version | Two small registrations | `scripts/pre-push-ratchet-lane.test.sh` (250 files) |
|---|---|---|
| Before | 7.99G | not finished in 90 s |
| Append-only recording | 6.83G | 139.69G |
| Indexes | 5.73G | 89.98G |
| Normaliser, prefilters, one probe | 5.17G | 72.43G |

Edge lists are identical in every cell that finished.

## Guard Contract mutations

Each was applied once to a scratch copy after the unmutated suites passed. The row in the third column went RED. An `h` id is a harness row.

| Id | Edit | Row | Message (start) |
|---|---|---|---|
| 1.1 | variable lookup always scans | W1 | 8,289 and 26,089 trace lines |
| 1.2 | memo lookup always scans | W2 | 23,198 and 78,788 |
| 1.3 | dedupe string back in the probe function, new name | W4 | 2 entries (want 3) |
| 1.4 | dedupe string in the memo replay | W5 | 4 elements (want 2) |
| 1.5 | per-probe loop in the store | W3 | 246 and 446 |
| 1.6 | extraction anchor matches nothing | floor | extraction produced nothing |
| 1.h | 2N fixture shrunk to N, three rows | W1, W2, W3 | equal counts, or 100 probes where 200 are expected |
| 2.1 | slice keeps only probes not seen earlier | T13b | stale hit after the file is created |
| 2.2 | no poison marker | T13c | records 0,1,2 |
| 2.3 | later files marked poisoned too | T13c | records 0,0,0 |
| 2.4 | no three-field check | T13d-3 | stored |
| 2.5 | awk status ignored | T13d-6 | stored |
| 2.6 | first of two results kept | T13d-5 | stored |
| 2.7 | shape check on an empty list | T13e | no record |
| 2.8 | slice start taken after the extraction | T13b | stale hit (T13 and T13c as well) |
| 2.h | missing file never created | T13b | no re-derive |
| 3.1 | empty segment not handled | N2 | `x` for `//../x` |
| 3.2 | `..` segment kept | N1 | `../../x` unchanged |
| 3.3 | no trailing `/..` step | N4 | `a/b/..` unchanged |
| 3.4 | segment unquoted | N8 | `a/*b` |
| 3.5 | every level collapsed | N6 | `x` for `a/b/x` |
| 3.6 | non-ASCII through bash | N13 | invalid byte removed |
| 3.7 | `sed` for ASCII | N14 | one `sed` call |
| 3.h | oracle calls the function under test, with 3.1 | N2 | the literal value catches it |
| 4.1 | one family not cleared at load, each in turn | I1 | the snippet aborts |
| 4.2 | fill first to last | I2 | second value wins |
| 4.3 | no path check | I3 | both files get one file's edges |
| 4.4 | flag ignored | R3e | also R2, R3c, R3d |
| 4.5 | non-ASCII names not skipped | I4 | not a valid identifier |
| 4.6 | empty slot treated as a mismatch | W2 | 12,698 and 36,188 |
| 4.h | slot exported after the load | I1 | NOSLOT |
| 5.1 | quoted value cut at the first closing quote | P1 | `A=x` |
| 5.2 | empty unquoted value kept | P1 | extra `C=;D=;` |
| 5.3 | non-ASCII line on the fast path | P2 | `Q=` appears |
| 5.4 | fast path switched off | P3 | 3 and 2 regex matches |

Mutation 5.3 passed at first: GNU grep drops a line with an invalid byte in a UTF-8 locale, so the row never reached the check. The
row now reads with `grep -a`.

### Added after the review (rulings D22 to D30)

The first list came from the Guard Contract, which has no row for the prefilters. These were applied the same way: 24 of 24 RED, and the
cache group (2.1 to 2.h) was repeated: 9 of 9.

| Id | Edit | Row |
|---|---|---|
| 6.1, 6.2 | `dirname` prefilter asks for the braced form only, or for `$0` only | K1, K2 |
| 6.3 | fallback-residue prefilter asks for one more character | K3 |
| 6.4, 6.5 | either `$(cd` prefilter asks for more than `$(cd` | K4, K7 |
| 6.6, 6.7 | `$` prefilter asks for `${`, or for `$` and a letter | K9, K10 |
| 6.8 | dotted-name prefilter asks for `.py` | K16 |
| 6.9, 6.10 | no `./` strip per pass; no empty-segment test in the last step | N15, N16 |
| 6.11 | unquoted value cut at a space only | P4 |
| 6.12 | `break` instead of `continue` at a non-ASCII name | I6 |
| 6.13, 6.14 | bench leaves the derive cache on, or tests the condition the wrong way round | R7w |
| 7.1, 7.2 | glob classifier not in the key | T20, T10b |
| 7.3 | the span calls a function from another sourced lib | T10b |
| 7.4, 7.5 | caller's `_PATHS` lists kept; every `AFFECTED_` name removed | T21 |
| 7.6 | caller's `ALWAYS_ON_SUITES` kept | T22 |
| 7.7 | caller's recording flag kept | T22 |
| 7.8, 7.9, 7.10 | no check of the bad mark; no hash count check; four fields accepted | T13d-8, T13d-9, T13d-10 |

### Added after the first fix round (rulings D31 to D34)

10 of 10 RED: nine on bash 5, and 8.10 in the bash 3.2.57 container, the only version where it can fail. The bench and cache groups
(6.13, 6.14, 7.1 to 7.10) were repeated: 12 of 12.

| Id | Edit | Row |
|---|---|---|
| 8.1 | second `$(cd` prefilter asks for `$(cd "` | K17 |
| 8.2 | a memo entry made without recording no longer marks the record | P5 |
| 8.3 | memo key replaces only `-`, `.` and `/` | I7 |
| 8.4, 8.5 | bench looks at the head side only, or needs both sides | R7x |
| 8.6, 8.7 | exported function kept for the glob lib, or for the cache lib | T24 |
| 8.8, 8.9 | `BASH_COMPAT` not in the derive key, or not in the selection key | T25, row 20 of the selection-cache suite |
| 8.10 | no skip of exported names that are no identifiers | T23 |

Not seen by any row: a scan inside one string match (one trace line at any size), and growth in the number of different edges of one file.

After these fixes: every span function (`declare -f`, 17 of them) and the span's 13 top-level lines equal `bc476ab290`, and the 472 arrays the libs
declare are the same before and after in a clean environment. So the identity evidence above still holds. Suites: bash 5, 192 and 40 rows; bash
3.2.57, 189 rows with 3 skipped, and 40. The selection-cache suite passes 20 of 20 on bash 5. On 3.2.57 the 14 rows that start the runner
cannot: `scripts/lib/scratch-root.sh` reads `BASHPID`, which that version lacks. That is older than this change (#8738) and noted in #14651.

## First cost gate, at `6822176f05`

| Reading | Before | After | Ratio | Target |
|---|---|---|---|---|
| CI, run 51554898998, `select+enum` over tail | 7.21 (281.3 s / 39.0 s, run 51379084922) | 1.92 (94.8 s / 49.5 s) | - | 2.2 or less: under it, provisional |
| Local, one cold pass per side, alternating minutes, one core | 796.4 CPU-s, 91 MB peak | 306.4 CPU-s, 61 MB peak | 2.60 | 3.0 or more: missed |

The local streams were byte-identical over all 891 rows, both sides with `hits=0`. A warm pass on the new side costs 44.5 CPU-s. Both sides pay that part.

So the levers held in reserve were added in the ruled order. Instructions over every tenth file the walk reaches (203 files):

| Version | Instructions |
|---|---|
| At the first gate | 47.39G |
| Two more prefilters | 46.59G |
| Assignment fast path | 39.51G |

The fast path was compared with the two regexes over 6,024 files and 126,345 assignments, 452 of them non-ASCII, in a UTF-8 and in the C
locale: no difference.

## Second cost gate, at `2f7b951567` (synced with main)

| Reading | Before | After | Ratio | Target |
|---|---|---|---|---|
| CI, run 51582778060 | 7.21 (run 51379084922) | 1.97 (109.7 s / 55.7 s) | - | 2.2 or less: under it, provisional |
| Local CPU, one cold pass per side | 652.0 CPU-s | 209.5 CPU-s | 3.11 | 3.0 or more: met |
| Local user-mode instructions, same passes | 3,172G | 528G | 6.0 | none set |

The CI rows are single readings, so they are provisional: the gate is the median of three on the final head (ruling D20), and those are
quoted in the pull request. One reading is worth little here. The code got 17% cheaper in instructions between the two gates, yet the ratio
went from 1.92 to 1.97, so one reading cannot separate a change of that size from the runner's own noise. The CI figure before the change is one run too; on
`main` the ratio ranged from 5.5 to 7.3.

The local figure is one walk per side in alternating slices, 3.7% above its target, with no repeat to give a spread. CPU time fell less than
instructions did. The counter covers user mode only, so time in the kernel is in the first figure and not in the second.

Peak memory of that pass: 115 MB before, 122 MB after. Across the three walks it read 91, 66 and 115 MB before, and 61, 34 and 122 MB after. The
figure includes file cache, so it moves with the host and shows no difference between the sides.

A first walk at this commit read 1,090.5 / 326.6 = 3.34. It is not used: the new side ended early, so the old side ran its last part
unpaired and beside the bash 3.2 containers. The walk above uses 60 s slices for the old side and 18 s for the new one, so both ended in the
same minute, and nothing else of this work ran beside it.

## Identity

| Check | Compared | Differences |
|---|---|---|
| Per file, bash 5, UTF-8 | 2,053 files, 3,070 edges, 63,392 probes | 0 |
| Per file, bash 5, `LC_ALL=C`, every eighth file | 256 files, 316 edges, 7,999 probes | 0 |
| Per file, bash 3.2.57 (musl, `C.UTF-8`), files with a `/..` path, a non-ASCII assignment or over 100 assignments | 1,145 files, 2,656 edges, 55,293 probes | 0 |
| Whole stream, cold, both sides `hits=0`, two walks | 894 rows | 0 (`--compare-only` exits 0) |
| Whole stream, warm new side | 894 rows, `derived=0`, 2 misses | 0 |
| Stored records | 892 stored by both sides, one more by the old side only | see below |

Records, all explained:

- The new side stores no record for `.claude/hooks/pre-closing-technical-fork-gate.test.sh`; the old side does. This is the cache bug on a real
  suite. `.claude/hooks/devin-dispositions.tsv` yields a path with a tab, which a record cannot hold. The first suite that reads the file
  refuses to store, on both sides. The second took its probes from the memo, where the old code kept no sign of the refusal, and stored an
  incomplete record. The refusal costs one more derive on a warm pass.
- 1,349 probes are on the new side only. Each one is in the per-file probe set of a file that record reads. They are the probes the old dedupe
  left out.
- Two records read `.git`, the pointer file that names its own worktree.

Both derive suites pass under bash 3.2.57 on the new code: 30 of 30, and 165 with two rows skipped for a missing host feature. The merge base
passes there as well: 20 of 20, and 138 with one row skipped.
