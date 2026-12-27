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
