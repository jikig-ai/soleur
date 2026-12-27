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

On bash 3.2.57 (container): derive suite 216 passed and 3 skipped (one needs bash 5.2, two need a locale the image lacks), derive-cache
suite 42 of 42, selection-cache suite 27 of 28. Before this change 14 of that suite's rows could not start the runner there. The one that
still fails is row 16 (a stalled run and its grandchildren are killed): the image has no `ps` that can list a process tree.

Two faults of the tests themselves came up there. The mini repository declared no `TEST_RELEVANCE_PREFIXES`, which bash before 4.4
calls an unbound variable. And one older row replaced a line with `${text/pattern/}`, which did not finish within ten minutes on 3.2.

## Commit 2: rows first

In `scripts/test-affected-derive.test.sh`, B19 (now asks for `-a`), N1 to N5 (one file with a NUL byte per feed) and U1, U2 (an unquoted
`cd` target, plain and with `2>/dev/null`) failed before the code and pass after it: 228 of 228. U3 and U4 passed before and still do.
