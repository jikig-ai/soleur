#!/usr/bin/env bash
# check-declared.sh: does a pre-pass change differ from its base in exactly the way declared-differences.tsv says? (#14651)
#
#   check-declared.sh compare <base-records> <head-records> <declared-list>   exit 0 only when the two sets are equal
#   check-declared.sh rows <print-selection stream>                           stream -> records on stdout
#   check-declared.sh self-test                                               five made-up inputs, only the first passes
#
# A record is subject<TAB>kind<TAB>value; edges keep their order. Kinds: seen, class, bit, edge, probe, read, summary.
# The list may hold gained edges, probes and reads, order changes and a selected bit going 0 -> 1. A lost edge, probe or
# read, a changed class or summary, a bit going 1 -> 0 and a subject on one side only are refused even when listed.
set -uo pipefail

compare() { python3 -I - "$@" <<'PY'
import sys
LISTABLE = {"+edge", "+probe", "+read", "order", "bit01"}
KINDS = {"seen", "class", "bit", "edge", "probe", "read", "summary"}
def load(path):
    out = {}
    for n, raw in enumerate(open(path, encoding="utf-8", errors="surrogateescape", newline="\n"), 1):
        parts = raw.rstrip("\n").split("\t")
        if len(parts) != 3 or parts[1] not in KINDS:
            sys.exit(f"REFUSED {path}:{n}: not a record: {raw!r:.120}")
        out.setdefault(parts[0], {}).setdefault(parts[1], []).append(parts[2])
    if not out:
        sys.exit(f"REFUSED {path}: no records")
    return out
base, head = load(sys.argv[1]), load(sys.argv[2])
declared = set()
for n, raw in enumerate(open(sys.argv[3], encoding="utf-8", newline="\n"), 1):
    if raw.startswith("#") or raw == "\n":
        continue
    row = tuple(raw.rstrip("\n").split("\t"))
    if len(row) != 3 or row[1] not in LISTABLE or row in declared:
        sys.exit(f"REFUSED {sys.argv[3]}:{n}: not a listable difference (or listed twice): {raw!r:.120}")
    declared.add(row)
refused, found = [], set()
for s in sorted(base.keys() | head.keys()):
    if s not in base or s not in head:
        refused.append(f"{s}: only in {'head' if s in head else 'base'}"); continue
    b, h = base[s], head[s]
    for k in ("class", "summary"):
        if b.get(k) != h.get(k): refused.append(f"{s}: {k} {b.get(k)} -> {h.get(k)}")
    if b.get("bit") != h.get("bit"):
        if (b.get("bit"), h.get("bit")) == (["0"], ["1"]): found.add((s, "bit01", "-"))
        else: refused.append(f"{s}: bit {b.get('bit')} -> {h.get('bit')}")
    for k in ("edge", "probe", "read"):
        bl, hl = b.get(k, []), h.get(k, [])
        for v in sorted(set(bl) - set(hl)): refused.append(f"{s}: lost {k} {v}")
        gained = set(hl) - set(bl)
        found |= {(s, "+" + k, v) for v in gained}
        rest = [v for v in hl if v not in gained]
        if rest != bl and set(bl) <= set(hl):
            if sorted(rest) == sorted(bl): found.add((s, "order", k))
            else: refused.append(f"{s}: {k} repeated a different number of times")
extra, missing = sorted(found - declared), sorted(declared - found)
def show(name, items):
    for x in items[:20]: print(f"{name} {x if isinstance(x, str) else ' | '.join(x)}".encode("utf-8", "backslashreplace").decode())
show("REFUSED", refused); show("UNDECLARED", extra); show("DECLARED BUT ABSENT", missing)
ok = not (refused or extra or missing)
print(f"check-declared: {'EQUAL' if ok else 'DIFFERENT'} subjects={len(base)} declared={len(declared)} found={len(found)} "
      f"refused={len(refused)} undeclared={len(extra)} absent={len(missing)}")
sys.exit(0 if ok else 1)
PY
}

rows() { LC_ALL=C awk -F'\t' '
  $1 == "AFFECTED_SELECTED" {
    if ((s = "label:" $2) in seen) { print "duplicate row " s > "/dev/stderr"; bad = 1; exit 1 }
    seen[s]; n++; print s "\tseen\t-"; print s "\tbit\t" $3; print s "\tclass\t" $4
    m = split($5, e, "|"); for (i = 1; i <= m; i++) print s "\tedge\t" e[i]
    print "stream\tedge\t" $2   # the order of the rows themselves
  }
  /^AFFECTED_SUMMARY / { print "stream\tsummary\t" $0; q = ($0 ~ / fallback=none$/) }
  END { if (bad || !n || !q) exit 1 }' "$1"; }

self_test() {
  local rc bad=0 i want
  d="$(mktemp -d)" || return 2   # not local: the trap runs after this function has returned
  trap 'rm -rf "$d"' EXIT
  base() { printf 'f\tseen\t-\nf\tedge\t^a\nf\tedge\t^b\nf\tprobe\te 0 a\nlabel:x\tbit\t0\nlabel:x\tclass\tedge:derived\n'; }
  base > "$d/base"
  printf 'f\t+edge\t^c\n' > "$d/list"
  { base; printf 'f\tedge\t^c\n'; } > "$d/head1"                                             # 1 equal to the list
  { base; printf 'f\tedge\t^c\nf\tedge\t^d\n'; } > "$d/head2"                                # 2 one extra difference
  base > "$d/head3"                                                                          # 3 one missing difference
  { base; printf 'f\tedge\t^c\n'; } | grep -v '\^b' > "$d/head4"                             # 4 a lost edge
  { base; printf 'f\tedge\t^c\n'; } | grep -v 'e 0 a' > "$d/head5"                           # 5 a lost probe
  for i in 1 2 3 4 5; do
    rc=0; compare "$d/base" "$d/head$i" "$d/list" > "$d/out$i" 2>&1 || rc=$?
    want=1; [[ $i == 1 ]] && want=0
    echo "input $i: rc=$rc want=$want $(tail -1 "$d/out$i")"; [[ $rc == "$want" ]] || bad=1
  done
  printf 'f\t-edge\t^b\n' >> "$d/list"                                                       # a listed loss is not listable
  rc=0; compare "$d/base" "$d/head4" "$d/list" > "$d/out6" 2>&1 || rc=$?
  echo "input 4, loss listed: rc=$rc want=1 $(tail -1 "$d/out6")"; [[ $rc == 1 ]] || bad=1
  return "$bad"
}

case "${1-}" in
  compare) [[ $# == 4 ]] || exit 2; shift; compare "$@" ;;
  rows) [[ $# == 2 ]] || exit 2; rows "$2" ;;
  self-test) self_test ;;
  *) sed -n '2,11p' "$0" >&2; exit 2 ;;
esac
