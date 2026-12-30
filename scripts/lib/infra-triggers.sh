# shellcheck shell=bash
# shellcheck disable=SC2034  # consumed by files that read this one (see CONSUMERS below)
#
# The LOCAL infra-runner trigger set (#14381): the paths that make scripts/test-all.sh run
# apps/web-platform/infra/run-registered-suites.sh when a diff touches them. This is the local
# test-selection set, NOT the production trigger set: no workflow's on.push.paths reads it, and
# its parity row covers shell consumers only (CTO ruling, #14448).
#
# CRITERION (CTO ruling D3, 2026-12-20). A path is a trigger when it is:
#   (a) under apps/web-platform/infra/, OR
#   (b) named by literal path and read, sourced or executed by an infra-runner suite or by a
#       helper such a suite drives (never reached only through a glob), OR
#   (c) this file itself: an edit here changes what the only blocking infra gate selects.
# In practice: an infra suite that starts reading a file outside apps/web-platform/infra/ by
# name must add that file here. The list does NOT meet (b) yet: infra suites already read other
# files by name (scripts/lib/jump-holder.sh, tests/scripts/lib/hcl-effective-text.sh, dozens of
# workflow files) that are not listed, so a diff touching only one of those selects no local infra
# run. The by-name census and a criterion lint that close that gap are #14449.
#
# ENTRY GRAMMAR. An entry ending in `/` is a directory prefix; any other entry is one exact file.
# Every entry matches ^[A-Za-z0-9._/-]+$, so `.` is the only regex metacharacter an entry can
# carry; battery-owed.sh's ERE builder relies on that and escapes `.` alone.
#
# CONSUMERS. Each reads this list and fails toward running the battery when it cannot:
#   scripts/test-all.sh                                       (_infra_trigger_hit; unreadable = select the runner)
#   plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh (infra_state; unreadable = exit 12)
#   plugins/soleur/skills/ship/scripts/battery-owed.sh         (INFRA_RE; unreadable = UNDECIDABLE)
#   scripts/lib/test-affected-paths.sh                        (AFFECTED_INFRA_RUNNER_PATHS, a pinned copy)
#   plugins/soleur/skills/ship/references/battery-refusal-wait.md (names this file, no copy)
#
# ADDING A TRIGGER = this file + AFFECTED_INFRA_RUNNER_PATHS in scripts/lib/test-affected-paths.sh.
# scripts/lib/infra-triggers.test.sh reds on any other disagreement.
#
# DECLARATIONS ONLY: no set -e, no exit, no side effects. test-all.sh sources this file in its own
# process, so a stray `exit` here would end the gate green with nothing run.
SOLEUR_INFRA_TRIGGER_PATHS=(
  "apps/web-platform/infra/"                                 # (a) the runner's glob root
  ".github/workflows/apply-web-platform-infra.yml"           # (b) apex-single-node-replace reads its -target= allow-list (#7640)
  "tests/scripts/lib/apply-refusals.sh"                      # (b) pr-plan-inert-tfvars.test.sh reads it (#13826)
  ".github/actions/infra-credentials/action.yml"             # (b) the flip-read relay suite checks the REAL loader (#12158)
  ".github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh" # (b) web-hosts-generic and three more execute it (D1)
  "scripts/lib/bearer-curl.sh"                               # (b) git-data-wipe.sh sources it; git-data-wipe.test.sh drives it (D3)
  "scripts/pr-stateless-plan.sh"                             # (b) pr-stateless-plan.test.sh runs it (#14331)
  "scripts/lib/pr-stateless-plan.jq"                         # (b) pr-stateless-plan.test.sh runs it (#14331)
  "scripts/lib/infra-triggers.sh"                            # (c) this file
)
