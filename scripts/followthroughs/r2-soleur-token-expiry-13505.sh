#!/usr/bin/env bash
# Follow-through probe: expiry of the Soleur-account R2 token (tracker #13505, Ref #13199).
#
# NOTIFY-ONLY. CF_API_TOKEN_R2_SOLEUR was minted in the #13199 P2 work with a recorded expiry of
# 2027-03-02, and nothing else watches that date. Its authoritative copy is Doppler
# soleur-r2-account-tokens/prd, the isolated project the infra jobs read (#13623-B); until R2-O4 (#13623)
# deletes it, a broad copy also sits in soleur-infra-privileged/prd. From the directive's
# earliest= (2027-02-01, about a month before the expiry) the sweeper runs this daily and posts the
# warning until a person acts.
#
# Exit semantics (enforced by scripts/sweep-followthroughs.sh):
#   5 = ACTION REQUIRED, unconditionally. 78 under xtrace (the refusal below).
#   Never 0 or 1: it must not close #13505 (its drift-coverage criteria are still open) and must not
#   reopen it once closed (CTO ruling, 2026-12-05).
#
# Credential posture: none. No arguments, files, environment reads, external command or network; no secrets= clause.
# It prints the variable NAME and a date, never a value. There is no date guard here: earliest= in the
# directive gates the open and the closed sweep. Since this never exits 0, an edited earliest= cannot
# close #13505; it only moves when the warning starts (a later date delays or silences it).
#
# RE-MINT: the mint and the Doppler write are owner actions (read the SCOPE LEDGER above
# variable "cf_api_token_r2_soleur" in apps/web-platform/infra/variables.tf first). The new value goes to
# soleur-r2-account-tokens/prd; until R2-O4, the broad copy in soleur-infra-privileged/prd is set to the same
# value or deleted (a differing broad copy draws the loader's r2_broad_copy_differs warning). Afterwards:
#   1. One PR updates every recorded copy of the date (`git grep 2027-03-02 -- scripts apps`): the
#      message below, its .test.sh (pinned text and the expiry mutant), and the infra copies. Editing
#      apps/web-platform/infra/*.tf triggers a production apply. Knowledge-base hits are archival.
#   2. Edit the directive in the body of #13505 so earliest= is about a month before the new expiry.
#      The daily comments stop after step 2, not after the PR.
#
# ONE DIRECTIVE: the sweeper honours only the first directive on an issue. A later probe for #13505's own
# criteria must first move this directive (and the label) to a dedicated tracker, and the same move needs
# a PR that changes "#13505" in the message, its .test.sh pin and this header to the new tracker.
#
# RETIREMENT: only once something else warns at least 30 days before this token expires (the drift
# check's expires_on window, #13505 criterion 2 / #13086, seen warning on this token) or the token is
# revoked (none is planned: #13199 P3 only withholds it from jobs by default). If #13505 closes before
# then, move the directive and the label to a dedicated tracker as above; do not delete.
# To retire: remove the `follow-through` label first (and `needs-attention` if present), then every other
# site together: this file, its .test.sh, the run_suite line and its comment in scripts/test-all.sh, the
# rows in scripts/suite-shard-legs.tsv and scripts/suite-durations.tsv, and the directive in the body of
# #13505. Then re-run `git grep r2-soleur-token-expiry` (knowledge-base plan and spec hits are archival).
#
# Convention: knowledge-base/engineering/operations/runbooks/followthrough-convention.md

set -uo pipefail

case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace (see #7797)\n' >&2; exit 78 ;;
esac

# soleur:followthrough-stub v1

printf '%s\n' \
  'ACTION REQUIRED: the R2 token CF_API_TOKEN_R2_SOLEUR (Doppler soleur-r2-account-tokens/prd) expires on 2027-03-02.' \
  '' \
  'From that date every default push-apply plan of the web-platform infra root, its manual rerun and the' \
  'scheduled drift plan fail until a new token is in place.' \
  '' \
  '- Re-mint the token before 2027-03-02. The mint and the Doppler write are owner actions, each with its' \
  '  own typed go naming the exact command.' \
  '- Write the new value to soleur-r2-account-tokens/prd: that copy is the authoritative one, and the infra' \
  '  jobs read it. Until R2-O4 (#13623) deletes the broad copy, also set CF_API_TOKEN_R2_SOLEUR in' \
  '  soleur-infra-privileged/prd to the same value, or delete it there.' \
  '- Then open one PR that records the new expiry date everywhere `git grep 2027-03-02 -- scripts apps`' \
  '  finds it, including scripts/followthroughs/r2-soleur-token-expiry-13505.sh and its .test.sh.' \
  '- Then edit the directive in the body of #13505 so its earliest= is about a month before the new expiry.' \
  '  This comment repeats after every daily sweep until that date is in the future.' \
  '- Do not remove the `follow-through` label before the re-mint: it is the only reminder of this expiry.' \
  '  If #13505 is closed, move the directive and the label to a new tracker instead.'
exit 5
