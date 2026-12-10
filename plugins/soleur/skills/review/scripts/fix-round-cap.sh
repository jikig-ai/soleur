#!/usr/bin/env bash
# fix-round-cap.sh [--cap N] — the escalation cap of ADR-267 (addendum 2026-12-10,
# #13922). Decides whether a post-verification fix round takes ONE verification seat
# over the fix diff or another full class panel. Read-only: the plain call is also the
# display (ship's render, the discoverability probe).
#
# Prints exactly one line:
#   fix-round-cap: capped escalations=<n> cap=<c> source=<argv|tally|default> shas=<short,...>   rc 0
#   fix-round-cap: escalate escalations=<n> cap=<c> source=<...> shas=<short,...>                 rc 1
#   fix-round-cap: unknown <reason>                                                               rc 2
# Only `capped` with rc 0 allows the single seat; `unknown` routes to the full panel.
#
# THE CAP. Precedence: `--cap N` (operator argv) > `cap:escalations=N` from
# `pipeline-tally.sh show` > the built-in default 2. `--cap` must match
# ^[1-9][0-9]{0,9}$ (as the tally's own flags), so `--cap 0` is rejected. An
# unreadable or absent tally falls back to the default (`source=default`) even when the
# operator had raised the cap on the ledger — the residual recorded in the ADR addendum.
# This script NEVER reads decision-challenges.md, plans, or `Ruled by` lines: a domain
# ruling cannot move the cap; only operator argv or the operator's tally init can.
#
# THE COUNT. Distinct first-parent commits in merge-base(refs/remotes/origin/main,
# HEAD)..HEAD whose trailer block carries `Reviewed-Fix-Panel: escalated` or a
# `Reviewed-Fix-Round:` value starting `escalated` — read through
# %(trailers:key=...), one count per commit (never trailer lines, never body text).
# `reduced` and `capped` rounds are not escalations.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
DEFAULT_CAP=2
CAP_RE='^[1-9][0-9]{0,9}$'
ESCALATED_RE='^escalated( |$)'
REASONS='bad-flag not-a-repo no-origin-main no-merge-base git-error'

unknown() {
  case " $REASONS " in
    *" $1 "*) ;;
    *) printf 'fix-round-cap: internal: unknown reason %s\n' "$1" >&2; set -- git-error ;;
  esac
  printf 'fix-round-cap: unknown %s\n' "$1"
  exit 2
}

CAP="" SOURCE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --cap)
      [[ $# -ge 2 && "$2" =~ $CAP_RE ]] || { echo "fix-round-cap: --cap needs a positive integer (^[1-9][0-9]{0,9}\$)" >&2; unknown bad-flag; }
      CAP="$((10#$2))"; SOURCE=argv; shift 2 ;;
    -h|--help)
      sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "fix-round-cap: unknown argument '$1'" >&2; unknown bad-flag ;;
  esac
done

git rev-parse --git-dir >/dev/null 2>&1 || unknown not-a-repo
git rev-parse --verify --quiet refs/remotes/origin/main >/dev/null || unknown no-origin-main
MB="$(git merge-base refs/remotes/origin/main HEAD 2>/dev/null)" || unknown no-merge-base
[[ -n "$MB" ]] || unknown no-merge-base

if [[ -z "$CAP" ]]; then
  _show="$(bash "$ROOT/scripts/pipeline-tally.sh" show 2>/dev/null || true)"
  _tok="$(printf '%s\n' "$_show" | grep -o 'cap:escalations=[0-9]*' | head -1 | cut -d= -f2 || true)"
  if [[ "$_tok" =~ $CAP_RE ]]; then
    CAP="$((10#$_tok))"; SOURCE=tally
  else
    CAP="$DEFAULT_CAP"; SOURCE=default
  fi
fi

LOG="$(git log --first-parent --format='%x1e%h%n%(trailers:key=Reviewed-Fix-Panel,valueonly)%n%(trailers:key=Reviewed-Fix-Round,valueonly)' "${MB}..HEAD" 2>/dev/null)" \
  || unknown git-error
SCAN="$(printf '%s' "$LOG" | awk -v re="$ESCALATED_RE" 'BEGIN { RS = "\036"; n = 0; s = "" }
  NF { k = split($0, l, "\n"); hit = 0
       for (i = 2; i <= k; i++) if (l[i] ~ re) hit = 1
       if (hit) { n++; s = (s == "" ? l[1] : s "," l[1]) } }
  END { print n " " s }')" || unknown git-error
read -r N SHAS <<<"$SCAN"
[[ "${N:-x}" =~ ^[0-9]+$ ]] || unknown git-error

if (( N >= CAP )); then
  printf 'fix-round-cap: capped escalations=%s cap=%s source=%s shas=%s\n' "$N" "$CAP" "$SOURCE" "${SHAS:-}"
  exit 0
fi
printf 'fix-round-cap: escalate escalations=%s cap=%s source=%s shas=%s\n' "$N" "$CAP" "$SOURCE" "${SHAS:-}"
exit 1
