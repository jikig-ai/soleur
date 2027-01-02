#!/usr/bin/env bash
# fix-round-cap.sh [--cap N] — the escalation cap of ADR-267 (addendum 2026-12-10,
# #13922). Decides whether a post-verification fix round takes ONE verification seat
# over the fix diff or another full class panel. Read-only: the plain call is also the
# display (ship's render, the discoverability probe).
#
# Prints exactly one line:
#   fix-round-cap: capped escalations=<n> cap=<c> source=<argv|tally|default> shas=<short,...> post_cap=<m>                    rc 0
#   fix-round-cap: escalate escalations=<n> cap=<c> source=<...> shas=<short,...> post_cap=<m>                                 rc 1
#   fix-round-cap: unknown <reason>                                                                                            rc 2
#   fix-round-cap: targeted-p2 escalations=<n> cap=<c> source=<...> shas=<short,...> post_cap=<m> p1_sha=<short>               rc 3
# Only `capped` with rc 0 allows the single seat; `targeted-p2` with rc 3 allows the single-use
# P2-cleanup round (reporting seats union path-mapped seats union 1 verifier) when 1 <= n < cap
# and the newest valid empty non-merge `review-fix-round:` attestation is a full seated escalation
# (`ran == expected >= 1`, never degraded) carrying exactly one `Reviewed-Fix-P1: 0` trailer;
# `unknown` (and any missing, duplicate, non-zero, degraded, or superseded state) routes to the full panel.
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
# ran >= 1, the bound item 4's post-cap halt reads. A seated value needs ran <= expected
# and nothing after `agents` but the emitter's `(missing: ...)`; merge commits never count.
# Commit ids come only from `git rev-list`, never from parsed log text.
# Residual: the check matches an attestation's SHAPE, so a committer who can push an
# empty `review-fix-round:` commit can mint a count; the cap bounds an honest pipeline,
# not a hostile committer (ADR-267 addendum, residuals).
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

# Commit ids come from git, never from parsed text: a subject may hold the bytes a
# record splitter cuts on (0x1E, tab), so a parsed "sha" is attacker-chosen (#13935
# fix round 1, P1 — it forged counts and reached `git diff-tree` as an option).
REVS="$(git rev-list --first-parent "${MB}..HEAD" 2>/dev/null)" || unknown git-error
HEX_ID='^([0-9a-f]{40}|[0-9a-f]{64})$'   # SHA-1 or SHA-256 object ids
N=0 M=0 SHAS="" FIRST_ATT=0 TARGETED_P2_SHA=""
while read -r sha; do
  [[ -n "$sha" ]] || continue   # an empty range lists nothing
  [[ "$sha" =~ $HEX_ID ]] || unknown git-error
  # A merge is never an attestation (`merge -s ours` changes no file against ^1).
  git rev-parse --verify --quiet "${sha}^2" >/dev/null && continue
  subj="$(git log -1 --format=%s "$sha" -- 2>/dev/null)" || unknown git-error
  [[ "$subj" == "review-fix-round: "* ]] || continue
  # An attestation changes no file; a commit that does is not one, whatever it says.
  git diff-tree --quiet -r "${sha}^1" "$sha" -- >/dev/null 2>&1 || continue
  tr="$(git log -1 --format='%(trailers:key=Reviewed-Fix-Panel,key=Reviewed-Fix-Round,unfold)' "$sha" -- 2>/dev/null)" \
    || unknown git-error
  # e = escalation, p = post-cap. A seated value is `<ran>/<expected> agents`, ran >= 1
  # and ran <= expected, with only the emitter's `(missing: ...)` suffix after it.
  cls="$(printf '%s\n' "$tr" | awk '
    /^Reviewed-Fix-Panel: escalated$/ { e = 1 }
    /^Reviewed-Fix-Round: (escalated|capped) [1-9][0-9]*\/[1-9][0-9]* agents( \(missing: [^)]*\))?$/ {
      split($3, c, "/")
      if (c[1] + 0 <= c[2] + 0) { if ($2 == "escalated") e = 1; else p = 1 } }
    END { if (e) print "e"; else if (p) print "p" }')" || unknown git-error
  # Single-use targeted-p2 check (ADR-267 addendum 2027-01-02): ONLY the newest valid
  # empty non-merge `review-fix-round: ` attestation in MB..HEAD is inspected. It unlocks
  # `targeted-p2` iff it is a FULL seated escalation (`ran == expected >= 1`, never degraded)
  # carrying exactly one `Reviewed-Fix-P1:` trailer line matching `^Reviewed-Fix-P1: 0$`.
  if (( FIRST_ATT == 0 )); then
    FIRST_ATT=1
    is_full_esc="$(printf '%s\n' "$tr" | awk '
      /^Reviewed-Fix-Round: escalated [1-9][0-9]*\/[1-9][0-9]* agents( \(missing: [^)]*\))?$/ {
        split($3, c, "/")
        if (c[1] + 0 == c[2] + 0 && c[1] + 0 >= 1) ok = 1 }
      END { if (ok) print "1" }')" || unknown git-error
    if [[ "$is_full_esc" == "1" ]]; then
      p1_tr="$(git log -1 --format='%(trailers:key=Reviewed-Fix-P1,unfold)' "$sha" -- 2>/dev/null)" || unknown git-error
      p1_zero="$(printf '%s\n' "$p1_tr" | awk '
        NF > 0 { n++; if ($0 == "Reviewed-Fix-P1: 0") z++ }
        END { if (n == 1 && z == 1) print "1" }')" || unknown git-error
      if [[ "$p1_zero" == "1" ]]; then
        TARGETED_P2_SHA="$(git rev-parse --short --verify --end-of-options "$sha")" || unknown git-error
      fi
    fi
  fi
  case "$cls" in
    e) N=$((N + 1)); SHAS="${SHAS:+$SHAS,}$(git rev-parse --short --verify --end-of-options "$sha")" ;;
    p) M=$((M + 1)) ;;
  esac
done <<<"$REVS"

if (( N >= CAP )); then
  printf 'fix-round-cap: capped escalations=%s cap=%s source=%s shas=%s post_cap=%s\n' "$N" "$CAP" "$SOURCE" "$SHAS" "$M"
  exit 0
fi
if (( N >= 1 )) && [[ -n "$TARGETED_P2_SHA" ]]; then
  printf 'fix-round-cap: targeted-p2 escalations=%s cap=%s source=%s shas=%s post_cap=%s p1_sha=%s\n' "$N" "$CAP" "$SOURCE" "$SHAS" "$M" "$TARGETED_P2_SHA"
  exit 3
fi
printf 'fix-round-cap: escalate escalations=%s cap=%s source=%s shas=%s post_cap=%s\n' "$N" "$CAP" "$SOURCE" "$SHAS" "$M"
exit 1
