#!/usr/bin/env bash
# Follow-through probe: expiry of the Soleur-account R2 token (tracker #13505, Ref #13199).
#
# NOTIFY-ONLY. CF_API_TOKEN_R2_SOLEUR (Doppler soleur-infra-privileged/prd) was minted in the #13199 P2
# work with a recorded expiry of 2027-03-02, and nothing else watches that date. From the directive's
# earliest= (2027-02-01, 29 days before the expiry) the sweeper runs this daily and posts the warning
# until a person acts.
#
# Exit semantics (enforced by scripts/sweep-followthroughs.sh):
#   5 = ACTION REQUIRED, unconditionally. 78 under xtrace (the refusal below).
#   Never 0 or 1: it must not close #13505 (its drift-coverage criteria are still open) and must not
#   reopen it once closed (CTO ruling, 2026-12-05).
#
# Credential posture: none. No arguments, files, environment reads, external command or network; no secrets= clause.
# It prints the variable NAME and a date, never a value. There is no date guard here: earliest= in the
# directive gates the open and the closed sweep, and since this never exits 0 an edited earliest= can
# only make it warn sooner.
#
# RE-MINT: the mint and the Doppler write are owner actions. Afterwards one PR updates the recorded
# expiry in the message below (and in its .test.sh) and the earliest= of the directive on #13505 to the
# new expiry minus 30 days.
#
# RETIREMENT: when #13505 closes, remove the `follow-through` label first, then every other site
# together: this file, its .test.sh, the run_suite line and its comment in scripts/test-all.sh, the rows
# in scripts/suite-shard-legs.tsv and scripts/suite-durations.tsv, and the directive in the body of
# #13505. Then re-run `git grep r2-soleur-token-expiry-13505`.
#
# Convention: knowledge-base/engineering/operations/runbooks/followthrough-convention.md

set -uo pipefail

case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace (see #7797)\n' >&2; exit 78 ;;
esac

# soleur:followthrough-stub v1

printf '%s\n' \
  'ACTION REQUIRED: the R2 token CF_API_TOKEN_R2_SOLEUR (Doppler soleur-infra-privileged/prd) expires on 2027-03-02.' \
  '' \
  'From that date every default push-apply plan of the web-platform infra root, its manual rerun and the' \
  'scheduled drift plan fail until a new token is in place.' \
  '' \
  '- Re-mint the token before 2027-03-02. The mint and the Doppler write are owner actions, each with its' \
  '  own typed go naming the exact command.' \
  '- Then open one PR that records the new expiry date in scripts/followthroughs/r2-soleur-token-expiry-13505.sh' \
  '  and moves the earliest= of the directive on #13505 to the new expiry minus 30 days.' \
  '- This comment repeats after every daily sweep until then. Removing the `follow-through` label' \
  '  stops it.'
exit 5
