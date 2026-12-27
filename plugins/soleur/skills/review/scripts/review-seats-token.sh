#!/usr/bin/env bash
# review-seats-token.sh — derive and validate the `seats=` value of the Review-Evidence comment.
#
# `seats=` was the one field of the comment that no command printed, so it was typed from
# memory and, per proposal 13751-04, had to be superseded: it named two seats that were not
# main-panel seats (performance-oracle, observability-coverage-reviewer) and omitted two that
# ran. This script prints the value from the seat list and validates a posted value. It claims
# well-formedness and count, not that a seat truly ran.
#
# Usage:
#   review-seats-token.sh --seats <csv> [--fix-round-seats <csv>] --agents-ran <n>
#   review-seats-token.sh --check '<value>' [--expect-count <n>] [--missing '<names or none>']
#
# GENERATE (stdout, one line, exit 0):
#   seats=a, b, c                          the main panel seats that returned
#   seats=a, b, c + fix rounds (x, y)      plus the fix-round-only seats
#   seats=none                             no seat returned (--agents-ran 0)
# Every name goes through `fix-round-seats.sh --resolve-seat` (a `soleur:...:leaf` id, a
# workflow dimension key, or a leaf), so the registry is read from its one owner and never
# copied here. Output is in registry order, deduped. Exit 2, with nothing on stdout, when: a
# name is not a registry leaf; a seat is in both lists; --agents-ran is absent or differs from
# the main-list count (0 means `none`); the csv or flags are malformed; or the composed value
# fails --check. A count is `0` or 1 to 6 digits with no leading zero (`08` is refused, never
# read as octal). The extra names accepted are the closed lens-only set LENS in this file
# (nextjs-react, observability-coverage-reviewer, legal-compliance-auditor): each counts
# toward --agents-ran and prints after the registry leaves, in that fixed order. Only
# nextjs-react is a seat of review.workflow.js (lens-only); the other two are conditional
# agents named in review/SKILL.md and spawned outside the workflow. The real skill id
# `soleur:nextjs-react` is accepted as nextjs-react; any other prefix is refused.
#
# CHECK (the post-time validator; stdout, one line):
#   ok count=<k>            exit 0
#   bad: <reason>           exit 1, reason one of
#     malformed             empty, a control character, a `,` without its space, an empty
#                           element, or anything but the pinned grammar below
#     unknown-seat:<tok>    a token (main list OR clause) that is not a registry leaf or a LENS
#                           name; <tok> keeps [A-Za-z0-9._:-] (a `soleur:..:leaf` id stays
#                           recognisable), is cut to 40 characters with its tail kept, never raw
#     duplicate-seat        the same leaf twice in one list
#     seat-in-both          a leaf in the main list and in the fix-rounds clause
#     seat-in-missing:<seat>  only with --missing: <seat> of either list is also named missing
#                           (stderr: a seat that returned belongs in seats= only: drop it from missing=;
#                           a seat that did not return belongs in missing= only: drop it from seats=;
#                           expected= is HEAD's Reviewed-Coverage N; a smaller count after the move then
#                           differs from it: see the second-pass sentence in review-evidence-comment.md)
#     count=<k> expected=<n>  only with --expect-count: the main list is not n seats long
# Value grammar (strict): seats separated by exactly `, `; the only other forms are `none` and
# a single ` + fix rounds (<list>)` suffix. The check does not alias-normalize registry seats
# (a dimension key is unknown) and does not require registry order (a hand-ordered list of real
# seats is well-formed). It proves vocabulary and count, not which seats returned. A lens seat
# may be given by its agent id (`soleur:...:<lens>`, last segment a LENS name) and counts as that
# lens; registry leaves given as ids go through `--resolve-seat` in generate mode only.
# --missing takes the comment's `missing=` field, free text: `none` (any case) is empty; otherwise
# a seat counts as named when it appears as a whole word anywhere in the field, case-insensitively
# (`security-sentinel (timed out)`, `a performance-oracle`, `performance-oracle: timed out`); a
# word is split on every `:` and EVERY segment is compared (`security-sentinel:timeout`,
# `soleur:..:leaf`), each segment first trimmed of leading/trailing `.`, `-`, `(`, `)`, `,` (so
# `security-sentinel.` and `security-sentinel-` name the seat); an empty segment never matches and
# `security-sentinel-extra` is a different word. Prose that merely mentions a listed seat
# over-fires: accepted (fail closed).
#
# Exit 2 on a usage error in either mode. No pipe feeds git or gh anywhere in this file.
set -euo pipefail
export LC_ALL=C

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MAP="$SELF_DIR/fix-round-seats.sh"
SEP=' + fix rounds ('

die() { printf 'review-seats-token: %s\n' "$*" >&2; exit 2; }

# Never echo a model-emitted token raw: keep a conservative alphabet (a `:` stays so that a
# `soleur:..:leaf` id is recognisable) and cap the length at 40, keeping the tail visible.
san() {
  local v="${1//[^A-Za-z0-9._:-]/}"
  [[ -n "$v" ]] || v='?'
  if (( ${#v} > 40 )); then v="${v:0:14}...${v: -23}"; fi
  printf '%s' "$v"
}
[[ -r "$MAP" ]] || die "registry owner not readable: fix-round-seats.sh"
REG="$(bash "$MAP" --print-registry)" || die "could not read the seat registry"
[[ -n "$REG" ]] || die "the seat registry is empty"
REG=$'\n'"$REG"$'\n'
# Seats of review.workflow.js that are not SEAT_REGISTRY leaves (closed list, fixed print
# order): accepted here, never added to the registry; #13919 registers them as leaves.
LENS=(nextjs-react observability-coverage-reviewer legal-compliance-auditor)
# The hint names the lens seats from LENS (never retyped) and the sibling script by its plugin-root path.
_lens_txt=""; for _l in "${LENS[@]}"; do _lens_txt="${_lens_txt:+$_lens_txt, }$_l"; done
# shellcheck disable=SC2016  # ${CLAUDE_PLUGIN_ROOT} is printed literally for the agent to run
FIXHINT='run bash "${CLAUDE_PLUGIN_ROOT}"/skills/review/scripts/fix-round-seats.sh --print-registry for valid names, plus the lens seats '"$_lens_txt"' (registry agent ids resolve via --resolve-seat; lens seats by agent id or bare name)'
is_lens() { local l; for l in "${LENS[@]}"; do [[ "$1" == "$l" ]] && return 0; done; return 1; }

# norm_lens <tok>: sets NORM to the lens name when <tok> is a `soleur:...:<lens>` agent id, else to <tok>.
NORM=""
norm_lens() {
  NORM="$1"
  if [[ "$1" == soleur:*:* ]] && is_lens "${1##*:}"; then NORM="${1##*:}"; fi
  if [[ "$1" == soleur:nextjs-react ]]; then NORM=nextjs-react; fi
}

in_reg() { is_lens "$1" && return 0; case "$REG" in *$'\n'"$1"$'\n'*) return 0 ;; *) return 1 ;; esac; }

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

# check_value <value> [expect] [missing]: sets CHK to the verdict line; returns 0 on ok, 1 on bad.
CHK=""
check_value() {
  local v="$1" expect="${2-}" missing="${3-}" main clause="" has_clause=0 tok seen k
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
    for tok in "${LIST[@]}"; do norm_lens "$tok"; main_l+=("$NORM"); done
  fi
  if (( has_clause )); then
    split_list "$clause" || { CHK='bad: malformed'; return 1; }
    for tok in "${LIST[@]}"; do norm_lens "$tok"; clause_l+=("$NORM"); done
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
  # A seat that returned is not missing: a seat of either list that `missing=` also names, as a whole
  # word anywhere in the field, is a contradiction. The field is free text (`x (timed out)`, `x: why`),
  # so it is cut into words over [A-Za-z0-9._:-] (no glob character survives the cut), each word is
  # split on every `:`, each segment is trimmed of leading/trailing `.-(),` and compared, and an empty
  # segment never matches.
  # (bash-3.2-safe: lowercase through tr, never `${var,,}`.)
  local mlow
  mlow=$(printf '%s' "$missing" | tr '[:upper:]' '[:lower:]')
  if [[ -n "$missing" && "$mlow" != none ]]; then
    local w s
    local -a segs
    for w in ${mlow//[^A-Za-z0-9._:-]/ }; do
      IFS=: read -ra segs <<<"$w" || true
      for s in "${segs[@]}"; do
        while [[ "$s" == [.\(\),-]* ]]; do s="${s#?}"; done
        while [[ "$s" == *[.\(\),-] ]]; do s="${s%?}"; done
        [[ -n "$s" ]] || continue
        case "$main_seen$seen" in *$'\n'"$s"$'\n'*) CHK="bad: seat-in-missing:$(san "$s")"; return 1 ;; esac
      done
    done
  fi
  k=${#main_l[@]}
  # `expect` passed is_count (0 or 1-6 digits, no leading zero); 10# keeps it decimal regardless.
  if [[ -n "$expect" ]] && (( k != 10#$expect )); then CHK="bad: count=$k expected=$expect"; return 1; fi
  CHK="ok count=$k"
  return 0
}

# A count is 0 or 1 to 6 digits with no leading zero: `08` is not octal and a long value cannot overflow.
is_count() { [[ "$1" =~ ^(0|[1-9][0-9]{0,5})$ ]]; }

MODE=generate
CHECK_VALUE=""
EXPECT=""
MISSING=""; HAVE_MISSING=0
SEATS_CSV=""; HAVE_SEATS=0
FIX_CSV=""
RAN=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check)            [[ $# -ge 2 ]] || die "--check needs a value"; MODE=check; CHECK_VALUE="$2"; shift 2 ;;
    --expect-count)     [[ $# -ge 2 ]] || die "--expect-count needs a value"; EXPECT="$2"; shift 2 ;;
    --missing)          [[ $# -ge 2 ]] || die "--missing needs a value"; MISSING="$2"; HAVE_MISSING=1; shift 2 ;;
    --seats)            [[ $# -ge 2 ]] || die "--seats needs a value"; SEATS_CSV="$2"; HAVE_SEATS=1; shift 2 ;;
    --fix-round-seats)  [[ $# -ge 2 ]] || die "--fix-round-seats needs a value"; FIX_CSV="$2"; shift 2 ;;
    --agents-ran)       [[ $# -ge 2 ]] || die "--agents-ran needs a value"; RAN="$2"; shift 2 ;;
    -h|--help)          sed -n '2,/^set -euo/{/^set -euo/!p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *)                  die "unknown argument: $(san "$1")" ;;
  esac
done
if [[ -n "$EXPECT" ]]; then is_count "$EXPECT" || die "--expect-count must be 0 or 1 to 6 digits with no leading zero"; fi
if [[ -n "$RAN" ]]; then is_count "$RAN" || die "--agents-ran must be 0 or 1 to 6 digits with no leading zero"; fi

if [[ "$MODE" == check ]]; then
  [[ "$HAVE_SEATS" -eq 0 && -z "$FIX_CSV" && -z "$RAN" ]] || die "--check takes only --expect-count and --missing"
  if check_value "$CHECK_VALUE" "$EXPECT" "$MISSING"; then printf '%s\n' "$CHK"; exit 0; fi
  printf '%s\n' "$CHK"
  [[ "$CHK" != "bad: unknown-seat:"* ]] || printf 'review-seats-token: %s\n' "$FIXHINT" >&2
  [[ "$CHK" != "bad: seat-in-missing:"* ]] || printf 'review-seats-token: %s is in seats= and in missing=: a seat that returned belongs in seats= only: drop it from missing=; a seat that did not return belongs in missing= only: drop it from seats=. expected= is HEAD'"'"'s Reviewed-Coverage N; a smaller count after the move then differs from it (see the second-pass sentence in review-evidence-comment.md)\n' "${CHK#bad: seat-in-missing:}" >&2
  exit 1
fi

[[ -z "$EXPECT" && "$HAVE_MISSING" -eq 0 ]] || die "--expect-count and --missing belong to --check"
(( HAVE_SEATS )) || die "give --seats"
[[ -n "$RAN" ]] || die "--agents-ran is required in generate mode"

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
    norm_lens "$tok"
    if is_lens "$NORM"; then leaf="$NORM"
    elif ! leaf="$(bash "$MAP" --resolve-seat "$tok" 2>/dev/null)"; then die "unknown seat $(san "$tok"): $FIXHINT"
    fi
    case "$RESOLVED" in *$'\n'"$leaf"$'\n'*) ;; *) RESOLVED="$RESOLVED$leaf"$'\n' ;; esac
  done
}

# ordered <set>: the set's leaves in registry order, then its lens-only seats, joined with ", ".
ordered() {
  local set="$1" out="" line
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    case "$set" in *$'\n'"$line"$'\n'*) out="${out:+$out, }$line" ;; esac
  done <<<"$REG"$'\n'"$(printf '%s\n' "${LENS[@]}")"
  printf '%s' "$out"
}

csv_to_list "$SEATS_CSV"; resolve_names; SEATS_SET="$RESOLVED"
FIX_SET=$'\n'
if [[ -n "$FIX_CSV" ]]; then
  csv_to_list "$FIX_CSV"; resolve_names; FIX_SET="$RESOLVED"
fi

MAIN_TXT="$(ordered "$SEATS_SET")"
FIX_TXT="$(ordered "$FIX_SET")"
VALUE="${MAIN_TXT:-none}"
[[ -z "$FIX_TXT" ]] || VALUE="$VALUE$SEP$FIX_TXT)"
# The count and both-lists refusals are --check's own (bad: count=..., seat-in-both).
if ! check_value "$VALUE" "$RAN"; then
  if [[ "$CHK" == "bad: count="* ]]; then k="${CHK#bad: count=}"; die "--seats names ${k%% *}, --agents-ran says $RAN: pass the seats that returned"; fi
  die "composed value refused: ${CHK#bad: }"
fi
printf 'seats=%s\n' "$VALUE"
