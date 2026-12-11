#!/usr/bin/env bash
# fix-round-cap.sh [--cap N] — the escalation cap of ADR-267 (addendum 2026-12-10,
# #13922). Decides whether a post-verification fix round takes ONE verification seat
# over the fix diff or another full class panel. Read-only: the plain call is also the
# display (ship's render, the discoverability probe).
#
# Prints exactly one line:
#   fix-round-cap: capped escalations=<n> cap=<c> source=<argv|tally|default> shas=<short,...> post_cap=<m>   rc 0
#   fix-round-cap: escalate escalations=<n> cap=<c> source=<...> shas=<short,...> post_cap=<m>                 rc 1
#   fix-round-cap: unknown <reason>                                                                            rc 2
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
# THE COUNT. Only attestation commits count: first-parent commits in
# merge-base(refs/remotes/origin/main, HEAD)..HEAD whose subject starts
# `review-fix-round: ` and that change no file (emit-review-trailer.sh's shape), so
# an ordinary commit describing these keys never counts. Of those, one count per
# commit carrying `Reviewed-Fix-Panel: escalated` or a `Reviewed-Fix-Round:` value
# `escalated <ran>/<expected> agents` with ran >= 1 — read through
# %(trailers:key=...), exact key case (never body text). A bare `escalated` value is
# what a round with unknown or zero seats writes, so it never counts. `reduced` and
# `capped` rounds are not escalations; `post_cap=<m>` counts the `capped` rounds with
# ran >= 1, the bound item 4's post-cap halt reads.
# Residual: the range is based on origin/main, so a branch stacked on an unmerged
# branch also counts the parent's escalations (ADR-267 addendum, residuals).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
DEFAULT_CAP=2
CAP_RE='^[1-9][0-9]{0,9}$'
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
      awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "${BASH_SOURCE[0]}"; exit 0 ;;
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

LOG="$(git log --first-parent --format='%x1e%h%x09%s%n%(trailers:key=Reviewed-Fix-Panel,key=Reviewed-Fix-Round,unfold)' "${MB}..HEAD" 2>/dev/null)" \
  || unknown git-error
# One "<class> <sha>" line per attestation-shaped commit: e = escalation, p = post-cap.
CAND="$(printf '%s' "$LOG" | awk 'BEGIN { RS = "\036" }
  NF { k = split($0, l, "\n"); split(l[1], h, "\t")
       if (h[2] !~ /^review-fix-round: /) next
       e = 0; p = 0
       for (i = 2; i <= k; i++) {
         if (l[i] ~ /^Reviewed-Fix-Panel: escalated$/) e = 1
         if (l[i] ~ /^Reviewed-Fix-Round: escalated [1-9][0-9]*\/[0-9]+ agents/) e = 1
         if (l[i] ~ /^Reviewed-Fix-Round: capped [1-9][0-9]*\/[0-9]+ agents/) p = 1 }
       if (e) print "e " h[1]; else if (p) print "p " h[1] }')" || unknown git-error
N=0 M=0 SHAS=""
while read -r cls sha; do
  [[ -n "${sha:-}" ]] || continue
  # An attestation changes no file; a commit that does is not one, whatever it says.
  git diff-tree --quiet -r "${sha}^1" "$sha" >/dev/null 2>&1 || continue
  if [[ "$cls" == e ]]; then N=$((N + 1)); SHAS="${SHAS:+$SHAS,}$sha"; else M=$((M + 1)); fi
done <<<"$CAND"

if (( N >= CAP )); then
  printf 'fix-round-cap: capped escalations=%s cap=%s source=%s shas=%s post_cap=%s\n' "$N" "$CAP" "$SOURCE" "$SHAS" "$M"
  exit 0
fi
printf 'fix-round-cap: escalate escalations=%s cap=%s source=%s shas=%s post_cap=%s\n' "$N" "$CAP" "$SOURCE" "$SHAS" "$M"
exit 1
