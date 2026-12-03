# shellcheck shell=bash
# shellcheck disable=SC2034  # the _MERGE_* / _GH_GFLAGS fragments are read by the sourcing hook
# gh-merge-anchor.sh — where a `gh pr merge` sits in COMMAND position (#13387 R4-8).
#
# Consumers: pre-merge-auto-close-scan.sh and ship-kb-archive-gate.sh, the two hooks that gate a
# merge on its command text. Each built the same anchor by hand and the copies drifted: the scan
# hook dropped the gh global flags, so `gh -R o/r pr merge 5` passed it while the archive gate
# parsed it. ship-unpushed-commits-gate.sh, pre-merge-rebase.sh and guardrails.sh still keep their
# own anchor, without the gh global flags or the substitution copy below; moving them onto this
# lib is #13456 (#13387 R5-3). A merge is
#   ${_MERGE_BOUNDARY}[[:space:]]*${_MERGE_PREFIX}gh${_GH_GFLAGS}[[:space:]]+pr[[:space:]]+merge
#
#   _MERGE_BOUNDARY  line start or a command separator: && || | ; ( ` { & and the
#                    ` -- ` of the `with_lock merge-main 600 -- gh pr merge` arming form.
#   _MERGE_PREFIX    any run of assignment, keyword and prefix words, then at most one
#                    argument-taking launcher with its arguments (`timeout 60`, `env -C sub`,
#                    `sudo -u root`). An assignment VALUE may be empty: strip_command_bodies
#                    blanks a quoted value, so `GH_REPO="o/r" gh pr merge` reads as
#                    `GH_REPO=    gh pr merge`, and `FOO= gh pr merge` is valid shell. The
#                    placeholder word of gh_merge_subst_copy is a prefix word too: an unquoted
#                    substitution in command position (`$(x) gh pr merge`) may expand to nothing.
#   _GH_GFLAGS       Cobra global flags between `gh` and `pr` (`gh -R o/r pr merge`,
#                    `gh --repo=o/r pr merge`).
#
# gh_merge_subst_copy (stdin -> stdout, #13387 R5-2): the command with each `$(...)` and `$((...))`
# whose body holds no parenthesis replaced by ONE placeholder word, $SOLEUR_SUBST, repeated until
# none is left (so a nest of them collapses from the inside). An unquoted substitution is one word
# to bash but several to the anchor, so `GH_TOKEN=$(gh auth token) gh pr merge 5`,
# `env GH_TOKEN=$(...) gh pr merge 5` and `timeout $((60)) gh pr merge 5` matched no copy. The
# placeholder starts with `$`, so a consumer that reads `$` as "unexpanded" reads it the same way.
# A substitution whose body holds the word `merge` is LEFT AS IS: the copy then keeps every merge
# the plain copy has (`out=$(gh pr merge 5)`), and only ever adds ones. The copy is ADDITIVE in both
# consumers — either copy opens the gate, and neither hook lets the copy clear what the plain copy
# would block (see each hook's call site).
#
# gh_merge_anchor_ready <rtk-atom>: exit 0 when the fragments and gh_merge_subst_copy are defined
# and _MERGE_PREFIX carries <rtk-atom>, the SOLEUR_RTK_RE the CALLER's lib/incidents.sh provisioned
# (the caller passes it, so a lib sourced before incidents.sh, whose prefix baked in the default,
# fails the check). A hook calls it right after
# sourcing this lib (a missing lib leaves it undefined, so the call site tests that first) and, on
# failure, reports through emit_incident and a `systemMessage` before it exits 0 — stderr alone
# is discarded on exit 0.
#
# Source AFTER lib/incidents.sh: _MERGE_PREFIX reads SOLEUR_RTK_RE, which incidents.sh loads
# (#10248). Its `:-RTK_UNPROVISIONED_10248` default never matches, because the atom position
# cannot take an empty expansion (it would match the empty string at every word boundary).
#
# Not seen by either hook (bash runs each as a merge): a command word that is quoted, escaped
# or path-qualified (`"gh"`, `\gh`, `/usr/bin/gh`), `command -p` / `time -p`, a launcher not in
# the list, a merge inside a quoted `bash -c` or quoted payload of the eval prefix word, and a
# substitution whose body holds a parenthesis or a backtick (it stays several words).
_MERGE_BOUNDARY='(^|&&|\|\||\||;|\(|`|\{|&|[[:space:]]--[[:space:]])'
# shellcheck disable=SC2016  # \$SOLEUR_SUBST is the literal placeholder word, not an expansion
_MERGE_PREFIX='(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]&#|;()]*|if|while|until|then|do|elif|else|!|time|command|builtin|eval|exec|nohup|\$SOLEUR_SUBST|'"${SOLEUR_RTK_RE:-RTK_UNPROVISIONED_10248}"')[[:space:]]+)*((sudo|env|timeout|nice|stdbuf|ionice|setsid|xargs|watch|flock|doas|pkexec)([[:space:]]+[^[:space:];&|()]+)*[[:space:]]+)?'
_GH_GFLAGS='([[:space:]]+--?[A-Za-z0-9-]+(=[^[:space:]]+)?([[:space:]]+[^-[:space:]][^[:space:]]*)?)*'

# The body may hold quoted spans (a raw command) or hex tokens (the scan hook's encoded copy), but
# no parenthesis or backtick. Bounded at 16 passes; on perl failure the input is printed unchanged.
# shellcheck disable=SC2016  # perl code, not shell expansion
_GH_SUBST_PL='
  my $q = qr{"(?:[^"\\]|\\.)*"|\x27[^\x27]*\x27};
  for my $pass (1 .. 16) {
    my $prev = $_;
    s{\$\(\((?:[^()"\x27`]|$q)*\)\)|\$\((?:[^()"\x27`]|$q)*\)}{ index($&, "merge") >= 0 ? $& : "\$SOLEUR_SUBST" }ge;
    last if $_ eq $prev;
  }'
gh_merge_subst_copy() {
  local _in
  _in=$(cat; printf x) || return 0
  _in="${_in%x}"
  printf '%s' "$_in" | perl -0777 -pe "$_GH_SUBST_PL" 2>/dev/null || printf '%s' "$_in"
}

gh_merge_anchor_ready() {
  local atom="${1:-${SOLEUR_RTK_RE:-RTK_UNPROVISIONED_10248}}"
  [[ -n "${_MERGE_BOUNDARY:-}" && -n "${_MERGE_PREFIX:-}" && -n "${_GH_GFLAGS:-}" ]] || return 1
  [[ "$_MERGE_PREFIX" == *"$atom"* ]] || return 1
  declare -F gh_merge_subst_copy >/dev/null 2>&1
}
