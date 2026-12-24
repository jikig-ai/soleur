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

## First cost gate, at `6822176f05`

| Reading | Before | After | Ratio | Target |
|---|---|---|---|---|
| CI, run 51554898998, `select+enum` over tail | 7.22 (281.3 s / 39.0 s, run 51379084922) | 1.91 (94.8 s / 49.5 s) | - | 2.2 or less: met |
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
| CI, run 51582778060 | 7.22 | 1.97 (109.7 s / 55.7 s) | - | 2.2 or less: met |
| Local CPU, one cold pass per side | 652.0 CPU-s | 209.5 CPU-s | 3.11 | 3.0 or more: met |
| Local user-mode instructions, same passes | 3,172G | 528G | 6.0 | none set |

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
| Stored records | 892 on both sides | see below |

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
