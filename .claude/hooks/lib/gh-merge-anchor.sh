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
#   _MERGE_RE        the whole anchor above, with no terminator (#13387 R6-7).
#   _MERGE_END       THE terminator (#13387 R7-8, R8-3): `merge` then a space, `;`, `&`, `|`,
#                    `)`, a redirection (`<`, `>`) or the line end, so `gh pr merge; echo ok`,
#                    `gh pr merge&&git pull`, `(gh pr merge)` and `gh pr merge>log` are merges and
#                    `gh pr merge-x` / `gh pr merges` are not. The archive gate's census readers
#                    append an argument tail to _MERGE_RE instead.
#
# gh_merge_has <text>: exit 0 when <text> holds a command-position merge (`_MERGE_RE` then
# _MERGE_END). gh_merge_count <text>: how many it holds, one per grep -o match. Both hooks' gates
# and counts use these two, so the terminator is spelled once.
#
# gh_merge_subst_copy (stdin -> stdout, #13387 R5-2): the command with each `$(...)` and `$((...))`
# whose body holds no parenthesis (nor a merge, below) replaced by ONE placeholder word,
# $SOLEUR_SUBST, repeated until none is left (so a nest of them collapses from the inside). An
# unquoted substitution is one word to bash but several to the anchor, so
# `GH_TOKEN=$(gh auth token) gh pr merge 5`, `env GH_TOKEN=$(...) gh pr merge 5` and
# `timeout $((60)) gh pr merge 5` matched no copy. The placeholder starts with `$`, so a consumer
# that reads `$` as "unexpanded" reads it the same way.
# A substitution, `$(...)` or `$((...))`, whose body holds a `gh … pr merge` in command position
# (_MERGE_RE then _MERGE_END, read inside the body) is LEFT AS IS: the copy then keeps every merge
# the plain copy has (`out=$(gh pr merge 5)`, and `echo $((gh pr merge 1))`, which bash runs as no
# merge but the plain copy counts, so it cannot cancel a hidden merge in the count, #13387 R7-6),
# and only ever adds ones. A body that merely names `merge` (`$(git merge-base HEAD main)`,
# `$(<~/.merge_token)`) hides no merge and is collapsed like any other (#13387 R6-3). The copy is
# ADDITIVE in both consumers: it can add a deny, never clear one (see each hook's call site).
#
# gh_merge_join <text> [<replacement>] (#13387 R8-2): <text> with each line continuation replaced
# (deleted by default), as bash deletes one before it splits words. A backslash-newline is a
# continuation only when that backslash is not itself escaped (`a\\<NL>` is a literal backslash
# then a separator) and does not sit in a `#` comment (a comment ends at its newline, backslash or
# not). Quotes are not tracked: a backslash-newline inside a quoted span is replaced too, and a
# ` #` inside one reads as a comment to the line end; both only change text a quote-blanked copy
# blanks, or keep a line break. Both hooks call it, so the join is spelled once: the scan hook on
# its quote-blanked text, the archive gate on its raw command (and, with two spaces as the
# replacement, for its byte-offset invocation reader). Text holding no backslash-newline is
# printed unchanged and runs no perl. On perl failure the input is printed unchanged.
#
# gh_merge_anchor_ready <rtk-atom>: exit 0 when the fragments, _MERGE_RE, _MERGE_END, gh_merge_has,
# gh_merge_count, gh_merge_subst_copy and gh_merge_join are defined and _MERGE_PREFIX carries <rtk-atom>, the
# SOLEUR_RTK_RE the CALLER's lib/incidents.sh provisioned (the caller passes it, so a lib sourced
# before incidents.sh, whose prefix baked in the default, fails the check). A hook calls it after
# sourcing this lib (a missing lib leaves it undefined, so the call site tests that first) and, on
# failure and only for a command that names `merge`, stands down through lib/incidents.sh's
# hook_stand_down (an incident row and a `systemMessage` naming the remedy; stderr alone is
# discarded on exit 0), or, when that lib is out of date and lacks it, a fixed printf
# `systemMessage` saying so.
#
# Source AFTER lib/incidents.sh: _MERGE_PREFIX reads SOLEUR_RTK_RE, which incidents.sh loads
# (#10248). Its `:-RTK_UNPROVISIONED_10248` default never matches, because the atom position
# cannot take an empty expansion (it would match the empty string at every word boundary).
#
# Not seen by either hook (bash runs each as a merge): a command word that is quoted, escaped
# or path-qualified (`"gh"`, `\gh`, `/usr/bin/gh`), `command -p` / `time -p`, a launcher not in
# the list, a merge inside a quoted `bash -c` or quoted payload of the eval prefix word, and a
# substitution whose body holds a parenthesis or a backtick (it stays several words), and a
# parameter expansion whose pattern holds a space (`GH_TOKEN=${X// /} gh pr merge 5`: one word to
# bash, several to the anchor, and no substitution for the copy to collapse).
_MERGE_BOUNDARY='(^|&&|\|\||\||;|\(|`|\{|&|[[:space:]]--[[:space:]])'
# shellcheck disable=SC2016  # \$SOLEUR_SUBST is the literal placeholder word, not an expansion
_MERGE_PREFIX='(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]&#|;()]*|if|while|until|then|do|elif|else|!|time|command|builtin|eval|exec|nohup|\$SOLEUR_SUBST|'"${SOLEUR_RTK_RE:-RTK_UNPROVISIONED_10248}"')[[:space:]]+)*((sudo|env|timeout|nice|stdbuf|ionice|setsid|xargs|watch|flock|doas|pkexec)([[:space:]]+[^[:space:];&|()]+)*[[:space:]]+)?'
_GH_GFLAGS='([[:space:]]+--?[A-Za-z0-9-]+(=[^[:space:]]+)?([[:space:]]+[^-[:space:]][^[:space:]]*)?)*'
_MERGE_AT="${_MERGE_BOUNDARY}[[:space:]]*${_MERGE_PREFIX}"
_MERGE_RE="${_MERGE_AT}gh${_GH_GFLAGS}[[:space:]]+pr[[:space:]]+merge"
_MERGE_END='([[:space:];&|)<>]|$)'

gh_merge_has() { grep -qE "${_MERGE_RE}${_MERGE_END}" <<<"$1"; }
gh_merge_count() { { grep -oE "${_MERGE_RE}${_MERGE_END}" <<<"$1" || true; } | wc -l | tr -d '[:space:]'; }

# The body may hold quoted spans (a raw command) or hex tokens (the scan hook's quote-token copy),
# but no parenthesis or backtick. A `$(...)` or `$((...))` body is kept when _MERGE_RE then
# _MERGE_END (passed in the environment; `^` and `$` per line, as grep reads them) matches inside
# it. Bounded at 16 passes; on perl failure the input is printed unchanged.
# shellcheck disable=SC2016  # perl code, not shell expansion
_GH_SUBST_PL='
  my $q = qr{"(?:[^"\\]|\\.)*"|\x27[^\x27]*\x27};
  my $m = qr{(?m:$ENV{_GH_SUBST_MERGE_RE})};
  for my $pass (1 .. 16) {
    my $prev = $_;
    s{\$\(\(((?:[^()"\x27`]|$q)*)\)\)|\$\(((?:[^()"\x27`]|$q)*)\)}{
      my ($all, $body) = ($&, $1 // $2);
      $body =~ $m ? $all : "\$SOLEUR_SUBST" }ge;
    last if $_ eq $prev;
  }'
gh_merge_subst_copy() {
  local _in
  _in=$(cat; printf x) || return 0
  _in="${_in%x}"
  printf '%s' "$_in" | _GH_SUBST_MERGE_RE="${_MERGE_RE}${_MERGE_END}" perl -0777 -pe "$_GH_SUBST_PL" 2>/dev/null \
    || printf '%s' "$_in"
}

# A comment starts at a `#` that begins a word (line start, or after a blank or an operator
# character); it is kept as it is, up to its newline.
# shellcheck disable=SC2016  # perl code, not shell expansion
_GH_JOIN_PL='s{(\\\n)|(\\.)|((?:^|(?<=[\s;&|()<>]))\#[^\n]*)}{defined($1) ? $ENV{_GH_JOIN_REPL} : $&}gme'
gh_merge_join() {
  if [[ "$1" != *$'\\\n'* ]]; then printf '%s' "$1"; return 0; fi
  printf '%s' "$1" | _GH_JOIN_REPL="${2-}" perl -0777 -pe "$_GH_JOIN_PL" 2>/dev/null || printf '%s' "$1"
}

gh_merge_anchor_ready() {
  local atom="${1:-${SOLEUR_RTK_RE:-RTK_UNPROVISIONED_10248}}"
  [[ -n "${_MERGE_BOUNDARY:-}" && -n "${_MERGE_PREFIX:-}" && -n "${_GH_GFLAGS:-}" && -n "${_MERGE_RE:-}" \
     && -n "${_MERGE_END:-}" ]] || return 1
  [[ "$_MERGE_PREFIX" == *"$atom"* ]] || return 1
  declare -F gh_merge_subst_copy >/dev/null 2>&1 && declare -F gh_merge_count >/dev/null 2>&1 \
    && declare -F gh_merge_has >/dev/null 2>&1 && declare -F gh_merge_join >/dev/null 2>&1
}
