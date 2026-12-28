# Measurements: feat-one-shot-14651-affected-prepass-nul-and-killed-stage

Host: bash 5.3.20 and, in a container, bash 3.2.57. Local runs are capped at 2 cores and 4 GB.

## The declared list (tasks 1.2 to 1.4)

`declared-differences.tsv` was written from a prototype of the ruled design and committed before any comparison ran: 58 entries,
of which 1 gained edge, 55 gained probe lines in four files, and 2 rows with a changed edge order. Nothing is declared for commit 1.

`check-declared.sh self-test` accepts the first of its five made-up inputs (equal to the list) and refuses the other four: one extra
difference, one missing difference, a lost edge, a lost probe. A sixth check shows that writing the loss into the list does not help.

## How the records are made

`dump-files.sh <side> <file list>` runs from the root of the tree under test. `<side>` is a directory outside that tree that holds one
side's `scripts/test-all.sh` and `scripts/lib`.

```bash
#!/usr/bin/env bash
# dump-files.sh <side dir holding scripts/test-all.sh and scripts/lib> <file list>: one record per line, run from the tree under test
set -uo pipefail
side="$1"; list="$2"; _PRINT_AFFECTED=0; _wt_missing_die() { exit 9; }
source "$side/scripts/lib/affected-glob.sh"
source "$side/scripts/lib/test-affected-paths.sh"
eval "$(awk '/^_AC_CLASS=""$/ && !s {s=1} s {print} s && /^_affected_derive\(\) \{/ {d=1} d && /^\}$/ {exit}' "$side/scripts/test-all.sh")"
declare -F _affected_file_edges >/dev/null || exit 8
_ADC_REC=1
while IFS= read -r f; do
  _ADC_REC_PROBES=(); _ADC_REC_READS=(); _ADC_REC_RSET=$'\n'; _affected_reset_edges
  _affected_file_edges "$f"
  printf '%s\tseen\t-\n' "$f"
  for e in ${_AC_EDGES[@]+"${_AC_EDGES[@]}"}; do printf '%s\tedge\t%s\n' "$f" "$e"; done
  for r in ${_ADC_REC_READS[@]+"${_ADC_REC_READS[@]}"}; do printf '%s\tread\t%s\n' "$f" "$r"; done
  (( ${#_ADC_REC_PROBES[@]} == 0 )) || printf '%s\n' "${_ADC_REC_PROBES[@]}" | LC_ALL=C sort -u | tr '\t' ' ' | sed "s|^|$f	probe	|"
done < "$list"
```

## Commit 1: rows first

Seen failing before the code, passing after it, on bash 5.3.20:

| Suite | Failing before | After |
|---|---|---|
| `scripts/test-affected-derive.test.sh` | B1 to B14, B16 to B19, B21 to B24, B27 | 219 of 219 |
| `scripts/test-affected-derive-cache.test.sh` | T26, T27 | 42 of 42 |
| `scripts/lib/test-selection-cache.test.sh` | 21 to 28 | 28 of 28 |
| `tests/scripts/test-scratch-session.sh` | the five new rows | 83 of 83 |
| `plugins/soleur/test/fanout-suite-scope.test.sh` | 11h, 11i | 56 of 56 |

On bash 3.2.57 (container): derive suite 216 passed and 3 skipped (one needs bash 5.2, two need a locale the image lacks), and 225 with the
same 3 skipped after commit 2; derive-cache suite 42 of 42; selection-cache suite 28 of 28. Before this change 14 rows of that last suite
could not start the runner there. The image's `ps` has no `lstart` column, so a stand-in answers that one question and passes the rest on.

Two faults of the tests themselves came up there. The mini repository declared no `TEST_RELEVANCE_PREFIXES`, which bash before 4.4
calls an unbound variable. And one older row replaced a line with `${text/pattern/}`, which did not finish within ten minutes on 3.2.

## Commit 2: rows first

In `scripts/test-affected-derive.test.sh`, B19 (now asks for `-a`), N1 to N5 (one file with a NUL byte per feed) and U1, U2 (an unquoted
`cd` target, plain and with `2>/dev/null`) failed before the code and pass after it: 228 of 228. U3 and U4 passed before and still do.

## Mutations

Each edit was made alone in a clone, then the suite named by the plan ran. 49 edits: 48 turned their suite red, 1 is equivalent. Guard 1 (rows 13 to
15 excepted) and guards 3 and 4 ran on commit 1, guard 2 (the `-a` flags and the `cd` target) on commit 2, rows 13 to 15 of guard 1 on `c5f17afa7d`.

| Guard | Edits | Red row |
|---|---|---|
| 1, rows 1 to 3 | the arm of feeds 1 to 4, of the path `sed` and of the label `tr`, once dropped and once replaced by a silent true (12) | 21, 22, 24 (feed 1), B2, B3, 23 and 27 (feed 4), B10, B11, B12 |
| 1, rows 4 and 5 | only the last status read; status 2 taken as "no match" | 21 and 24; B7 |
| 1, row 6 | no check after the classify call | 21, 22, 23 |
| 1, row 7 (as it was in commit 1; the review replaced the element, see "Review fixes") | no `unrecordable` mark | T27 |
| 1, row 8 | the reason renamed in the runner | reason table of the refusal-wait suite |
| 1, row 9 | a fifth feed; a here-string put back | B19 |
| 1, row 10 | status of the last `awk` not read | 28 |
| 1, rows 11 and 12 | no check, or no helper test, in receipt mode | B16, B17; B18 |
| 1, row 13 | the split helper left out of the `unset -f` line, or of the lib test | T26 |
| 1, row 14 | the zero-selected check not skipped after a stopped walk | 21 to 24 |
| 1, row 15 | the first bad status returned | B9 |
| 1, rows 16 and 17 | staged line always, or never; the marker word in the stderr line | 21, 26; 21, 22 |
| 2, rows 1 to 4 | no `-a` on one feed | B19 and N1 with N2, N3, N4, N5 |
| 2, rows 5 and 6 | no name check; a leading digit accepted | B21 |
| 2, row 7 | only blanks stripped; only the redirect stripped | U2; U1 and U2 |
| 3 | here-string back in either arm; one runner path only; `set -f` left on, or always switched off; globbing on; one function asked for | B23, B24, A5, B22, B27 |
| 4 | bare `$BASHPID`; order of the two checks; major number only; `$$` as the default | the matching `begin` rows |

The equivalent one: without `_ADC_REC_BAD=1` in `_affected_feed_broken` nothing changes, because the `unrecordable` element alone makes
the store refuse the record. The older site that marks a bad operand sets the same pair, so it stays.

## Identity comparison (tasks 5.1 to 5.4)

Tree read by every side: `c5f17afa7d`, in two clones. Sides: `base` is the merge-base `384a1ef1ca`, `h1` is commit 1 (`3691317ac1`), `h2` is
commit 2 (`74a85f0151`; its runner and libs are the ones in `c5f17afa7d`). Each side's runner and libs were copied outside the clones, with
`SOLEUR_AFFECTED_DERIVE_CACHE=0`. The path list declines none of the 924 registrations and names neither runner file. (A first list did:
both sides then selected everything, and the comparison showed nothing. The run now stops unless both summaries say `fallback=none`.)

| Comparison | Whole stream, 924 rows | Per file, 2,577 files |
|---|---|---|
| `base` against `h1` | byte-identical | byte-identical, 83,873 records |
| `h1` against `h1`, run again | byte-identical | not repeated |
| `h1` against `h2` | equal to the declared list | equal to the declared list, 83,929 records |

`check-declared: EQUAL subjects=3502 declared=58 found=58 refused=0 undeclared=0 absent=0`. The files are every path that is an edge of any
suite on any side, plus every tracked file with a NUL byte that is no image, font or archive.

**Reach of the files with a NUL byte.** The one text file that suites reach, `apps/web-platform/test/infra/vector-pii-scrub.test.sh`, is
reached by the four suites the plan names: `scripts/ci-kb-archive-gate`, `scripts/ci-parked-hold`,
`scripts/lint-orphan-test-suites-mutations-a` and `-b`. Four more suites reach a file that really is binary, and gain nothing from it:
`scripts/jobs1-stopgap-7432` and `scripts/test-all-killed-classification` (`bwrap-userns-clone3-deny.bpf`), and
`plugins/soleur/test/r2-cla-evidence-move.test.sh` and `apps/cla-evidence/scripts/timestamp.test.sh` (`response.tsr`).

**Real tree with a killed tool.** A stand-in `grep` killed itself once in feed 1, `--print-selection --paths=README.md`:

- first run: `AFFECTED_FALLBACK reason=extraction-failed status=137 at=tests/hooks/test_incidents.sh`, `selected=all`, no stored selection, no
  stored derive record;
- next run, same clone: `selected=126 of=904 fallback=none`, one stored selection, 902 derive records.

## Review fixes (class 1 `1c2e6b2a62`, class 2 `ecc955c814`)

Seen failing before the code, passing after it, on bash 5.3.20:

| Suite | Failing before | After | bash 3.2.57 (container) |
|---|---|---|---|
| `scripts/test-affected-derive.test.sh` | B17, B28 (new texts), 15 spellings of B20, NB2 | 232 of 232 | 228 of 228, 4 skipped |
| `scripts/test-affected-derive-cache.test.sh` | T28 (two rows), T29a, T29b | 46 of 46 | 46 of 46 |
| `scripts/lib/test-selection-cache.test.sh` | 24, 26 | 30 of 30 | 30 of 30 |
| `scripts/lib/infra-triggers.test.sh` | the long-list row, TA1 | 80, 0 failed | cannot start there (`mapfile`), the same at `main` |
| `plugins/soleur/test/fanout-suite-scope.test.sh` | 11e, 11h | 56 of 56 | the rows that need a sibling run fail; at `main` they fail there too |

`_infra_trigger_hit` alone was run on 3.2.57 with a list of 5,000 paths and a file size limit of 0: "hit", as it must be. The four skipped rows need bash
5.2 or a locale the image lacks. The record bytes of the old and the new `_adc_store` are identical (two records compared).

Rows that passed before their change and are controls: A37 of the refusal-wait suite (`status=2` stays waitable), row 30 of the selection-cache
suite (an `awk` that ends with 0 and prints nothing is a miss), NB1, K19.

**Mutations.** Each alone in a clone whose unchanged suite was green:

| Edit | Red row |
|---|---|
| the mark not read in `_adc_store` | T27 |
| sum taken from the file again | T28 |
| either key `awk` not checked (2), either `cat` not checked (2) | T29a, T29b |
| `-a` dropped from the feed of the NUL row | NB1 |
| "goes on" sentence printed in print mode, or under staged scope, or never (3) | 21 to 24; 29; the sibling row of the fan-out suite |
| only the first dot of a python module name replaced; the text of the mark | K19, B28 |
| no `break` after a broken read, so the message comes more than once; an empty body served as a hit | 25; 30 |
| the "do this first" line always, or never (2) | 11e; 11h |

`LC_ALL=C` on the `sed` of feed 1: NB2 was red without it.

**Declared list.** Nothing was added to `declared-differences.tsv` for the class 2 fix. That was decided on 2026-12-28 before the comparison ran, because
no tracked file has such a line.

**Identity comparison, repeated on the final runner code.** Tree read by every side: `ecc955c814` (with `main` at `19a5a7861e` merged), two clones, both
caches off, the same path list as above. Sides: `base` is the merge-base `19a5a7861e`; `old` is the reviewed code after that merge (`669d7ba4c3`); `n1` is
`1c2e6b2a62`; `n2` is `ecc955c814`. All four summaries say `selected=638 of=924 fallback=none`.

| Comparison | Whole stream, 924 rows | Per file, 2,578 files |
|---|---|---|
| `old` against `n1` (class 1) | byte-identical | byte-identical, 84,364 records |
| `n1` against `n2` (class 2) | byte-identical | byte-identical, 84,364 records |
| `base` against `n2` (the whole change) | equal to the declared list | equal to the declared list |

`check-declared: EQUAL subjects=3503 declared=58 found=58 refused=0 undeclared=0 absent=0`. The files with a NUL byte are reached by the same eight suites as before.

## Fix round 1 (class 1 `f94bcd9962`, class 2 `d713210535`)

On 2026-12-28 the operator asked to rely on CI for whole suites while the machine is busy. So only the changed rows ran here, cut out of their suites
with the setup they need, against three trees: the code before the round (`4e9d751d81`), class 1 alone, and both. The whole suites have not run on this
code yet; CI runs them.

| Row | Before | Class 1 | Both | bash 3.2.57 (container), both |
|---|---|---|---|---|
| T29c (options in the key), T30 (lost probe list) | red | green | green | green |
| N13 (invalid byte in front of a `..`) | red | red | green | green |
| NB3 (invalid byte behind the invocation word) | red | red | green | skipped, no such locale |
| T28 (two), T29a, T29b, N14, B19, B20, NB1 | green | green | green | green |
| NB2 | green | green | green | skipped, no such locale |

B20 has 26 spellings now. By their floors the derive suite has 233 cases and the derive-cache suite 48.

**Declared list.** Nothing was added to `declared-differences.tsv`. The class 2 commit message says so ("Declared effect: none"), and it was committed
before the comparison ran.

**Identity comparison.** Tree read by every side: `d713210535`, two clones, both caches off, the same path list. Sides: `base` is the merge-base
`19a5a7861e`; `old` is the code of `ecc955c814`, which the round reviewed; `n1` is `f94bcd9962`; `n2` is `d713210535`. All four summaries say
`selected=638 of=924 fallback=none`. The commits after `d713210535` change texts only.

| Comparison | Whole stream, 924 rows | Per file, 2,578 files |
|---|---|---|
| `old` against `n1` (class 1) | byte-identical | byte-identical, 84,376 records |
| `n1` against `n2` (class 2) | byte-identical | byte-identical, 84,376 records |
| `base` against `n2` (the whole change) | equal to the declared list | equal to the declared list |

`check-declared: EQUAL subjects=3503 declared=58 found=58 refused=0 undeclared=0 absent=0`. The files with a NUL byte are reached by the same eight suites as before.

## After the merge of main, and after the last runner edit

`main` at `9db08b09f9` added one line to `scripts/lib/test-affected-paths.sh`, a lib of the runner, so the comparison ran again, twice. Same method and
path list. `base` is `main` at `9db08b09f9`; the other side is the branch. Both sides of both runs say `selected=638 of=924 fallback=none`.

| Branch side, and the tree that both sides read | Result against `base` |
|---|---|
| `50f51ade88` (the merge) | `check-declared: EQUAL subjects=3504 declared=58 found=58 refused=0 undeclared=0 absent=0` |
| `d28ac12e86` (one runner comment changed) | the same line |

2,579 files; 84,365 records for `base` and 84,421 for the branch, in both runs. Between the two runs the whole streams are byte-identical on both sides. The
per-file records differ in one row on each side: a probe that quotes the changed comment of `scripts/test-all.sh`, which is part of the tree that is read.
The files with a NUL byte are reached by the same eight suites as before.

`d28b8b248e` changes texts, one comment in `battery-refusal-wait.sh` and three suites, and neither the runner nor its libs. Its rows ran cut out of their
suites: row 26, T30 and 20 derive rows are green. Row 26 is red when the words it holds are removed from the runner, and T30 is red 3 of 3 with its check
removed.
