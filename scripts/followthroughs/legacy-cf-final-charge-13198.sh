#!/usr/bin/env bash
# Follow-through probe: legacy Cloudflare account, final charge (tracker #13198, epic #13201).
#
# NOTIFY-ONLY. Basic Load Balancing on the legacy account was cancelled on 2026-11-30 and runs to
# 2026-12-21. From the directive's earliest= (2026-12-22) the sweeper runs this daily and posts the owed
# read until a person ends it.
#
# Exit semantics (enforced by scripts/sweep-followthroughs.sh):
#   5 = ACTION REQUIRED, unconditionally. 78 under xtrace (the refusal below).
#   Never 0 or 1: it must not close #13198 and must not reopen it. A ledger row already set to
#   `retired` does not soften it, because the row says nothing about whether the invoices were read
#   (CTO ruling, 2026-11-30).
#
# Credential posture: none. No arguments, files, environment reads, external command or network; no secrets= clause.
# There is no date guard here: earliest= in the directive gates the open and the closed sweep.
#
# #13198 has to stay open until the read: the sweeper looks at a closed issue for 14 days only, and only
# when it was closed as completed.
#
# RETIREMENT: once the read is recorded, remove the `follow-through` label first (and `needs-attention` if
# present), then every other site together: this file, its .test.sh, the run_suite line and its comment in
# scripts/test-all.sh, the rows in scripts/suite-shard-legs.tsv and scripts/suite-durations.tsv, and the
# directive, the Verification block and the stays-open line in the body of #13198. Then re-run
# `git grep legacy-cf-final-charge-13198`.
#
# Convention: knowledge-base/engineering/operations/runbooks/followthrough-convention.md

set -uo pipefail

case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace (see #7797)\n' >&2; exit 78 ;;
esac

# soleur:followthrough-stub v1

printf '%s\n' \
  'ACTION REQUIRED: read whether the legacy Cloudflare account (4d5ba6f0) was charged again.' \
  '' \
  'Basic Load Balancing there was cancelled on 2026-11-30 and runs to 2026-12-21.' \
  '' \
  '- In the signed-in Cloudflare dashboard session of the owner, read the invoices and subscriptions' \
  '  of that account. Only a read made on or after 2026-12-21 counts.' \
  '- Until that read, the "Cloudflare Load Balancing (legacy account)" row of the expense ledger' \
  '  (operations/expenses.md in the knowledge base) stays `active`.' \
  '- No charge above $0.00 dated after 2026-11-21 (the last charges on record):' \
  '  set that row to `retired` and record the read on #13198.' \
  '- Any charge above $0.00 dated after 2026-11-21:' \
  '  leave the row as it is and report the charge on #13198.' \
  '- This comment repeats after every daily sweep. After the read, remove the `follow-through` label' \
  '  to stop it; close this issue by hand only if its other items are done.'
exit 5
