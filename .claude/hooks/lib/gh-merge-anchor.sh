# shellcheck shell=bash
# shellcheck disable=SC2034  # the _MERGE_* / _GH_GFLAGS fragments are read by the sourcing hook
# gh-merge-anchor.sh — where a `gh pr merge` sits in COMMAND position (#13387 R4-8).
#
# One definition for the two hooks that gate a merge on its command text,
# pre-merge-auto-close-scan.sh and ship-kb-archive-gate.sh. Each built the same anchor by
# hand and the copies drifted: the scan hook dropped the gh global flags, so
# `gh -R o/r pr merge 5` passed it while the archive gate parsed it. A merge is
#   ${_MERGE_BOUNDARY}[[:space:]]*${_MERGE_PREFIX}gh${_GH_GFLAGS}[[:space:]]+pr[[:space:]]+merge
#
#   _MERGE_BOUNDARY  line start or a command separator: && || | ; ( ` { & and the
#                    ` -- ` of the `with_lock merge-main 600 -- gh pr merge` arming form.
#   _MERGE_PREFIX    any run of assignment, keyword and prefix words, then at most one
#                    argument-taking launcher with its arguments (`timeout 60`, `env -C sub`,
#                    `sudo -u root`). An assignment VALUE may be empty: strip_command_bodies
#                    blanks a quoted value, so `GH_REPO="o/r" gh pr merge` reads as
#                    `GH_REPO=    gh pr merge`, and `FOO= gh pr merge` is valid shell.
#   _GH_GFLAGS       Cobra global flags between `gh` and `pr` (`gh -R o/r pr merge`,
#                    `gh --repo=o/r pr merge`).
#
# Source AFTER lib/incidents.sh: _MERGE_PREFIX reads SOLEUR_RTK_RE, which incidents.sh loads
# (#10248). Its `:-RTK_UNPROVISIONED_10248` default never matches, because the atom position
# cannot take an empty expansion (it would match the empty string at every word boundary).
#
# Not seen by either hook (bash runs each as a merge): a command word that is quoted, escaped
# or path-qualified (`"gh"`, `\gh`, `/usr/bin/gh`), `command -p` / `time -p`, a launcher not in
# the list, and a merge inside a quoted `bash -c` or quoted payload of the eval prefix word.
_MERGE_BOUNDARY='(^|&&|\|\||\||;|\(|`|\{|&|[[:space:]]--[[:space:]])'
_MERGE_PREFIX='(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]&#|;()]*|if|while|until|then|do|elif|else|!|time|command|builtin|eval|exec|nohup|'"${SOLEUR_RTK_RE:-RTK_UNPROVISIONED_10248}"')[[:space:]]+)*((sudo|env|timeout|nice|stdbuf|ionice|setsid|xargs|watch|flock|doas|pkexec)([[:space:]]+[^[:space:];&|()]+)*[[:space:]]+)?'
_GH_GFLAGS='([[:space:]]+--?[A-Za-z0-9-]+(=[^[:space:]]+)?([[:space:]]+[^-[:space:]][^[:space:]]*)?)*'
