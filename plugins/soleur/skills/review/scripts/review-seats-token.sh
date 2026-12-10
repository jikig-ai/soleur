#!/usr/bin/env bash
# review-seats-token.sh — derive and validate the `seats=` value of the Review-Evidence comment.
#
# `seats=` was the one field of the comment that no command printed, so it was typed from
# memory and, on #11413, had to be superseded: it named two seats that never ran
# (performance-oracle, observability-coverage-reviewer) and omitted two that did. This script
# prints the value from the seat list and, optionally, the review artifact directory, and
# validates a posted value. It claims well-formedness and count, not that a seat truly ran.
#
# Usage:
#   review-seats-token.sh [--seats <csv>] [--artifact-dir <dir>] [--fix-round-seats <csv>]
#                         [--agents-ran <n>]
#   review-seats-token.sh --check '<value>' [--expect-count <n>]
#
# GENERATE (stdout, one line, exit 0):
#   seats=a, b, c                          the main panel seats that returned
#   seats=a, b, c + fix rounds (x, y)      plus the fix-round-only seats
#   seats=none                             no seat returned (--agents-ran 0)
# Every name goes through `fix-round-seats.sh --resolve-seat` (a `soleur:...:leaf` id, a
# workflow dimension key, an artifact file stem, or a leaf), so the registry is read from its
# one owner and never copied here. Output is in registry order, deduped. Exit 2, with nothing on
# stdout, when: a name is not a registry leaf; a seat is in both lists; --seats and
# --artifact-dir name different sets; --agents-ran differs from the main-list count (0 means
# `none`); the csv or flags are malformed; or the composed value fails its own --check.
# --artifact-dir: one seat per regular file, the seat is the file name up to its first dot.
#
# CHECK (the post-time validator; stdout, one line):
#   ok count=<k>            exit 0
#   bad: <reason>           exit 1, reason one of
#     malformed             empty, a control character, a `,` without its space, an empty
#                           element, or anything but the pinned grammar below
#     unknown-seat:<tok>    a token (main list OR clause) that is not a registry leaf; <tok> is
#                           sanitized to [A-Za-z0-9._-] and cut at 40 characters, never raw
#     duplicate-seat        the same leaf twice in one list
#     seat-in-both          a leaf in the main list and in the fix-rounds clause
#     count=<k> expected=<n>  only with --expect-count: the main list is not n seats long
# Value grammar (strict): seats separated by exactly `, `; the only other forms are `none` and
# a single ` + fix rounds (<list>)` suffix. The check does not alias-normalize and does not
# require registry order (a hand-ordered list of real seats is well-formed).
#
# Exit 2 on a usage error in either mode. No pipe feeds git or gh anywhere in this file.
set -euo pipefail
export LC_ALL=C

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MAP="$SELF_DIR/fix-round-seats.sh"
SEP=' + fix rounds ('

die() { printf 'review-seats-token: %s\n' "$*" >&2; exit 2; }

# Never echo a model-emitted token raw: keep a conservative alphabet, cap the length.
san() {
  local v="${1//[^A-Za-z0-9._-]/}"
  [[ -n "$v" ]] || v='?'
  printf '%s' "${v:0:40}"
}

[[ -r "$MAP" ]] || die "registry owner not readable: fix-round-seats.sh"
REG="$(bash "$MAP" --print-registry)" || die "could not read the seat registry"
[[ -n "$REG" ]] || die "the seat registry is empty"
REG=$'\n'"$REG"$'\n'

in_reg() { case "$REG" in *$'\n'"$1"$'\n'*) return 0 ;; *) return 1 ;; esac; }

# split_list <string>: split on exactly ", " into LIST; return 1 on an empty element or a bare comma.
LIST=()
split_list() {
  LIST=()
  local rest="$1" tok more
  while :; do
    if [[ "$rest" == *', '* ]]; then tok="${rest%%, *}"; rest="${rest#*, }"; more=1; else tok="$rest"; more=0; fi
    [[ -n "$tok" && "$tok" != *,* ]] || return 1
    LIST+=("$tok")
    (( more )) || break
  done
  return 0
}

# check_value <value> [expect]: sets CHK to the verdict line; returns 0 on ok, 1 on bad.
CHK=""
check_value() {
  local v="$1" expect="${2-}" main clause="" has_clause=0 tok seen k
  local -a main_l=() clause_l=()
  case "$v" in
    ''|*[[:cntrl:]]*) CHK='bad: malformed'; return 1 ;;
  esac
  main="$v"
  case "$v" in
    *"$SEP"*)
      has_clause=1
      main="${v%%"$SEP"*}"
      clause="${v#*"$SEP"}"
      [[ "$clause" == *')' ]] || { CHK='bad: malformed'; return 1; }
      clause="${clause%)}"
      case "$clause" in *'('*|*')'*) CHK='bad: malformed'; return 1 ;; esac
      ;;
  esac
  if [[ "$main" != none ]]; then
    split_list "$main" || { CHK='bad: malformed'; return 1; }
    main_l=("${LIST[@]}")
  fi
  if (( has_clause )); then
    split_list "$clause" || { CHK='bad: malformed'; return 1; }
    clause_l=("${LIST[@]}")
  fi
  # Every token of BOTH lists, not the first and not the main list alone.
  if (( ${#main_l[@]} )); then
    for tok in "${main_l[@]}"; do
      in_reg "$tok" || { CHK="bad: unknown-seat:$(san "$tok")"; return 1; }
    done
  fi
  if (( ${#clause_l[@]} )); then
    for tok in "${clause_l[@]}"; do
      in_reg "$tok" || { CHK="bad: unknown-seat:$(san "$tok")"; return 1; }
    done
  fi
  seen=$'\n'
  if (( ${#main_l[@]} )); then
    for tok in "${main_l[@]}"; do
      case "$seen" in *$'\n'"$tok"$'\n'*) CHK='bad: duplicate-seat'; return 1 ;; esac
      seen="$seen$tok"$'\n'
    done
  fi
  local main_seen="$seen"
  seen=$'\n'
  if (( ${#clause_l[@]} )); then
    for tok in "${clause_l[@]}"; do
      case "$seen" in *$'\n'"$tok"$'\n'*) CHK='bad: duplicate-seat'; return 1 ;; esac
      seen="$seen$tok"$'\n'
      case "$main_seen" in *$'\n'"$tok"$'\n'*) CHK='bad: seat-in-both'; return 1 ;; esac
    done
  fi
  k=${#main_l[@]}
  if [[ -n "$expect" && "$k" -ne "$expect" ]]; then CHK="bad: count=$k expected=$expect"; return 1; fi
  CHK="ok count=$k"
  return 0
}

is_count() { [[ "$1" =~ ^[0-9]+$ ]]; }

MODE=generate
CHECK_VALUE=""
EXPECT=""
SEATS_CSV=""; HAVE_SEATS=0
ART_DIR=""; HAVE_ART=0
FIX_CSV=""
RAN=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check)            [[ $# -ge 2 ]] || die "--check needs a value"; MODE=check; CHECK_VALUE="$2"; shift 2 ;;
    --expect-count)     [[ $# -ge 2 ]] || die "--expect-count needs a value"; EXPECT="$2"; shift 2 ;;
    --seats)            [[ $# -ge 2 ]] || die "--seats needs a value"; SEATS_CSV="$2"; HAVE_SEATS=1; shift 2 ;;
    --artifact-dir)     [[ $# -ge 2 ]] || die "--artifact-dir needs a value"; ART_DIR="$2"; HAVE_ART=1; shift 2 ;;
    --fix-round-seats)  [[ $# -ge 2 ]] || die "--fix-round-seats needs a value"; FIX_CSV="$2"; shift 2 ;;
    --agents-ran)       [[ $# -ge 2 ]] || die "--agents-ran needs a value"; RAN="$2"; shift 2 ;;
    -h|--help)          sed -n '2,40p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *)                  die "unknown argument" ;;
  esac
done
if [[ -n "$EXPECT" ]]; then is_count "$EXPECT" || die "--expect-count must be a non-negative integer"; fi
if [[ -n "$RAN" ]]; then is_count "$RAN" || die "--agents-ran must be a non-negative integer"; fi

if [[ "$MODE" == check ]]; then
  [[ "$HAVE_SEATS" -eq 0 && "$HAVE_ART" -eq 0 && -z "$FIX_CSV" && -z "$RAN" ]] || die "--check takes only --expect-count"
  if check_value "$CHECK_VALUE" "$EXPECT"; then printf '%s\n' "$CHK"; exit 0; fi
  printf '%s\n' "$CHK"
  exit 1
fi

[[ -z "$EXPECT" ]] || die "--expect-count belongs to --check"
(( HAVE_SEATS || HAVE_ART )) || die "give --seats and/or --artifact-dir"

# csv_to_list <csv>: LIST of trimmed non-empty names; an empty csv is zero names, an empty element is an error.
csv_to_list() {
  LIST=()
  local rest="$1" tok more
  rest="${rest#"${rest%%[![:space:]]*}"}"; rest="${rest%"${rest##*[![:space:]]}"}"
  [[ -n "$rest" ]] || return 0
  while :; do
    if [[ "$rest" == *,* ]]; then tok="${rest%%,*}"; rest="${rest#*,}"; more=1; else tok="$rest"; more=0; fi
    tok="${tok#"${tok%%[![:space:]]*}"}"; tok="${tok%"${tok##*[![:space:]]}"}"
    [[ -n "$tok" ]] || die "empty element in a seat list"
    LIST+=("$tok")
    (( more )) || break
  done
}

# resolve_names: resolve every name in LIST through the registry owner; RESOLVED is a newline-delimited set.
RESOLVED=""
resolve_names() {
  local tok leaf
  RESOLVED=$'\n'
  (( ${#LIST[@]} )) || return 0
  for tok in "${LIST[@]}"; do
    if leaf="$(bash "$MAP" --resolve-seat "$tok" 2>/dev/null)"; then
      case "$RESOLVED" in *$'\n'"$leaf"$'\n'*) ;; *) RESOLVED="$RESOLVED$leaf"$'\n' ;; esac
    else
      die "unknown seat $(san "$tok")"
    fi
  done
}

# ordered <set>: the set's leaves in registry order, joined with ", " (empty set prints nothing).
ordered() {
  local set="$1" out="" line
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    case "$set" in *$'\n'"$line"$'\n'*) out="${out:+$out, }$line" ;; esac
  done <<<"$REG"
  printf '%s' "$out"
}

SEATS_SET=$'\n'
if (( HAVE_SEATS )); then
  csv_to_list "$SEATS_CSV"; resolve_names; SEATS_SET="$RESOLVED"
fi
if (( HAVE_ART )); then
  [[ -d "$ART_DIR" ]] || die "artifact dir not found"
  ART_STEMS=()
  for f in "$ART_DIR"/*; do
    [[ -f "$f" ]] || continue
    b="${f##*/}"
    ART_STEMS+=("${b%%.*}")
  done
  LIST=()
  (( ${#ART_STEMS[@]} )) && LIST=("${ART_STEMS[@]}")
  resolve_names
  if (( HAVE_SEATS )) && [[ "$RESOLVED" != "$SEATS_SET" ]]; then
    # Same sets in any order are equal; compare registry-ordered renderings.
    [[ "$(ordered "$RESOLVED")" == "$(ordered "$SEATS_SET")" ]] || die "--seats and --artifact-dir name different seats"
  fi
  SEATS_SET="$RESOLVED"
fi
FIX_SET=$'\n'
if [[ -n "$FIX_CSV" ]]; then
  csv_to_list "$FIX_CSV"; resolve_names; FIX_SET="$RESOLVED"
fi

MAIN_TXT="$(ordered "$SEATS_SET")"
FIX_TXT="$(ordered "$FIX_SET")"
MAIN_N=0
if [[ -n "$MAIN_TXT" ]]; then
  tmp="${MAIN_TXT//, /,}"
  rest="$tmp"; MAIN_N=1
  while [[ "$rest" == *,* ]]; do rest="${rest#*,}"; MAIN_N=$((MAIN_N + 1)); done
fi
if [[ -n "$RAN" && "$RAN" -ne "$MAIN_N" ]]; then
  die "--agents-ran $RAN does not match the $MAIN_N seats named"
fi
# A seat in both lists: refuse, naming registry leaves only.
while IFS= read -r line; do
  [[ -n "$line" ]] || continue
  case "$FIX_SET" in *$'\n'"$line"$'\n'*) die "seat in both the main list and the fix-rounds clause: $line" ;; esac
done <<<"$SEATS_SET"

VALUE="${MAIN_TXT:-none}"
[[ -z "$FIX_TXT" ]] || VALUE="$VALUE$SEP$FIX_TXT)"
# The generator's own output goes through the same check the post-time fence runs.
check_value "$VALUE" "$RAN" || die "composed value failed its own check: $CHK"
printf 'seats=%s\n' "$VALUE"
