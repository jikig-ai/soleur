#!/usr/bin/env bash
# Fixture tests for pre-merge-auto-close-scan.sh. Each test builds a tmp git repo
# (with an origin/main ref + feature commits), composes a PreToolUse(Bash) input,
# pipes it to the hook, and asserts the permissionDecision — and, for the
# degraded arms, the number of stderr notices.
#
# Isolation pattern mirrors follow-through-directive-gate.test.sh.
#
# THE `gh` STUB DISPATCHES ON "$@". That is load-bearing, not stylistic. The
# previous stub printed the PR body for ANY argv, so the hook's malformed
# `--repo` slug (it kept the trailing `.git` on SSH remotes) still read as
# success here while failing against real gh. The PR-body arm was dead for 17
# days at 8/8 green — the fixture seam sat ABOVE the code under test (#6775 D3).
# `stub-argv-fidelity.test.sh` now enforces argv dispatch for every hook stub.
set -euo pipefail

# Redirect incident telemetry into a per-suite sandbox BEFORE any case runs.
# Inline per-call `INCIDENTS_REPO_ROOT=… bash "$HOOK"` is what leaked here:
# it was set on some invocations and missed on others, which greps identically
# to full isolation. See the helper header.
. "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib/test-incident-sandbox.sh"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$SCRIPT_DIR/pre-merge-auto-close-scan.sh"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SCANNER="$REPO_ROOT/plugins/soleur/skills/ship/scripts/auto-close-scan.sh"

PASS=0; FAIL=0; TOTAL=0

# Owning cleanup trap (ADR-129). Every case allocates a tmp work dir and a tmp
# stderr file; run_case removes them inline on the happy path, but this file runs
# under `set -e`, so any unexpected failure would otherwise leak both. Register
# the paths here rather than relying solely on the inline removal.
_TMP_ARTIFACTS=()
_cleanup_tmp() {
  local p
  for p in ${_TMP_ARTIFACTS+"${_TMP_ARTIFACTS[@]}"}; do
    [[ -n "$p" ]] && rm -rf "$p"
  done
}
trap _cleanup_tmp EXIT

command -v jq >/dev/null 2>&1 || { echo "UNRESOLVED: jq missing — this suite asserted nothing; install jq"; exit 3; }
command -v git >/dev/null 2>&1 || { echo "UNRESOLVED: git missing — this suite asserted nothing; install git"; exit 3; }
[[ -f "$SCANNER" ]] || { echo "FAIL: $SCANNER not found — the scanner under test is repo-owned, so its absence is a defect"; exit 1; }

# Per-case options. Set immediately before a run_case call; run_case clears them
# afterwards so they never leak into the next case.
OPT_ACK=""        # non-empty -> SOLEUR_ACK_AUTOCLOSE=1 (broad hatch)
OPT_FTACK=""      # non-empty -> SOLEUR_ACK_FOLLOWTHROUGH_CLOSE=1 (scoped hatch)
OPT_MODE="ok"     # ok | ghfail (auth/network) | nopr (no PR for branch)
OPT_FT=""         # space separated issue numbers carrying `follow-through`
OPT_TITLE=""      # PR title served by the stub (GitHub closes on this too)
OPT_CLOSED=""     # space separated issue numbers whose state is CLOSED
OPT_SUBDIR=""     # non-empty -> run the hook with cwd set to a subdirectory
OPT_NOSCANNER=""  # non-empty -> do not install the scanner in the tmp repo
OPT_SYSMSG=""     # substring the allow-path systemMessage must contain
OPT_ERRMSG=""     # substring a stderr notice line must contain (notices reach stderr on both
                  # paths; the systemMessage is the allow path only)
OPT_EXPECT_REF="" # the PR ref (number/branch) the hook must ask gh about
OPT_NOTICES=""    # expected count of stderr notice lines ("" = do not assert)
OPT_REASON_ABSENT="" # newline-separated substrings the deny reason must NOT contain
OPT_LOCAL_BODY="" # non-empty -> the LOCAL feature commit carries THIS message instead of
                  # the commit body; the PR's commits (served by the stub) keep the commit
                  # body. Pins that the hook reads the PR being merged, never local HEAD.
OPT_PR_COMMITS=() # non-empty -> the PR's commit list served by the stub (one element per
                  # commit message); default is the single commit-body argument.
OPT_STUB_BLANK="" # non-empty -> replace the gh stub with one that exits 0 and prints nothing
                  # for every argv (the harness self-check: a success-for-everything stub
                  # must not satisfy a dirty-branch attribution row).
OPT_WD_FILE=""    # non-empty -> write OPT_WD_FILE_BODY to <work dir>/<OPT_WD_FILE> (a
OPT_WD_FILE_BODY="" # relative --body-file path resolves against the PAYLOAD cwd, not the hook's)
OPT_WD_FILE2=""   # a second payload-cwd file (same shape), for rows that need two files of
OPT_WD_FILE2_BODY="" # the same relative name (an in-command `cd` before the merge)
OPT_REASON=""     # newline-separated substrings the deny reason must ALL contain
                  # ("" = do not assert). This is the discriminator for WHICH
                  # arm denied — the prose arm and the label gate both emit
                  # `deny`, so a decision-only assertion cannot tell them apart —
                  # and for WHICH body the operator has to scrub, which is the
                  # entire lesson of #6775 (the keyword lived in two places).

# Build a tmp WORK_DIR: a git repo on a feature branch with an origin/main ref,
# the scanner copied in, and an argv-dispatching gh stub on PATH.
#   $1 = commit body (last feature commit), $2 = PR body (served by the stub)
make_work_dir() {
  local body="$1" pr_body="$2" tmp
  tmp="$(mktemp -d)"
  : "${tmp:?fixture dir is empty; git -C <empty> would retarget this write}"
  git -C "$tmp" init -q -b feat-x
  git -C "$tmp" config user.email t@t; git -C "$tmp" config user.name t
  git -C "$tmp" commit -q --allow-empty -m "base"
  git -C "$tmp" update-ref refs/remotes/origin/main HEAD            # origin/main = base
  git -C "$tmp" remote add origin "git@github.com:acme/repo.git"
  git -C "$tmp" commit -q --allow-empty -m "${OPT_LOCAL_BODY:-$body}"  # feature commit
  if [[ -z "$OPT_NOSCANNER" ]]; then
    mkdir -p "$tmp/plugins/soleur/skills/ship/scripts"
    cp "$SCANNER" "$tmp/plugins/soleur/skills/ship/scripts/auto-close-scan.sh"
  fi
  mkdir -p "$tmp/.binstub" "$tmp/sub/deeper"
  [[ -n "$OPT_WD_FILE" ]] && printf '%s' "$OPT_WD_FILE_BODY" > "$tmp/$OPT_WD_FILE"
  [[ -n "$OPT_WD_FILE2" ]] && printf '%s' "$OPT_WD_FILE2_BODY" > "$tmp/$OPT_WD_FILE2"

  # Fixture payloads live in files, not interpolated into the stub source, so a
  # quote or `$` in a fixture cannot corrupt the stub.
  printf '%s\n' "$pr_body"   > "$tmp/.binstub/pr-body.txt"
  printf '%s\n' "$OPT_TITLE" > "$tmp/.binstub/pr-title.txt"
  printf '%s'   "$OPT_MODE"  > "$tmp/.binstub/gh-mode"
  # The PR's commit list, shaped as gh serves it: messageHeadline is the first line,
  # messageBody the remainder with its leading blank line(s) removed.
  local -a _commits=("$body")
  (( ${#OPT_PR_COMMITS[@]} > 0 )) && _commits=("${OPT_PR_COMMITS[@]}")
  jq -n '[$ARGS.positional[] | split("\n") as $l
          | {messageHeadline: $l[0], messageBody: ($l[1:] | join("\n") | sub("^\n+"; ""))}]' \
    --args "${_commits[@]}" > "$tmp/.binstub/pr-commits.json"
  : > "$tmp/.binstub/follow-through.txt"
  : > "$tmp/.binstub/closed.txt"
  local n
  for n in $OPT_FT; do printf '%s\n' "$n" >> "$tmp/.binstub/follow-through.txt"; done
  for n in $OPT_CLOSED; do printf '%s\n' "$n" >> "$tmp/.binstub/closed.txt"; done

  cat > "$tmp/.binstub/gh" <<'STUB'
#!/usr/bin/env bash
# Hook-test `gh` stub — MUST inspect "$@".
#
# A stub that ignores argv cannot see HOW the hook invokes gh, so a malformed
# --repo, a wrong issue number, or a wrong subcommand all read as success. That
# is the blind spot that kept the PR-body arm of this hook dead while its test
# reported green (#6775 D3). Copy this dispatch shape into any new hook stub;
# stub-argv-fidelity.test.sh fails the build if a gh stub drops it.
set -uo pipefail
STUB_DIR="$(cd "$(dirname "$0")" && pwd)"
MODE="$(cat "$STUB_DIR/gh-mode" 2>/dev/null || echo ok)"

# Reject a malformed repo identity exactly as real gh does — whether it arrives
# via --repo OR the GH_REPO env var. The original #6775 slug kept the trailing
# ".git" on SSH remotes; validating BOTH channels means any slug-construction
# method that reintroduces it fails here, not just the flag form (a GH_REPO
# reintroduction would otherwise walk past a --repo-only check).
_repo="${GH_REPO:-}"; _prev=""
for _a in "$@"; do
  [[ "$_prev" == "--repo" ]] && _repo="$_a"
  _prev="$_a"
done
if [[ -n "$_repo" && "$_repo" != "acme/repo" ]]; then
  echo "GraphQL: Could not resolve to a Repository with the name '$_repo'." >&2
  exit 1
fi

case "${1:-}:${2:-}" in
  pr:view)
    # Record which ref the hook resolved ($3), so a test can assert the hook
    # scans the PR named in the command rather than always the current branch.
    printf '%s' "${3:-}" > "$STUB_DIR/pr-view-ref.txt" 2>/dev/null || true
    if [[ "$MODE" == "ghfail" ]]; then
      echo "error connecting to api.github.com" >&2; exit 1
    fi
    if [[ "$MODE" == "nopr" ]]; then
      echo 'no pull requests found for branch "feat-x"' >&2; exit 1
    fi
    # Honor the requested --json fields: the object carries ONLY the keys the
    # hook asked for, so a hook that stops asking for `title` (or `commits`)
    # genuinely loses that surface — the stub MUST reproduce that, or dropping a
    # surface is invisible to the suite (the #6775 class). A `--jq` expression is
    # applied with real jq, exactly as gh applies it.
    _fields=""; _jqx=""; _prev=""
    for _a in "$@"; do
      [[ "$_prev" == "--json" ]] && _fields="$_a"
      [[ "$_prev" == "--jq" ]] && _jqx="$_a"
      _prev="$_a"
    done
    _commits_file="$STUB_DIR/pr-commits.json"
    # nocommits: the PR reports an empty list. commitsmissing: the key is absent
    # even when asked for (a truncated/partial response).
    [[ "$MODE" == "nocommits" ]] && { echo '[]' > "$STUB_DIR/empty-commits.json"; _commits_file="$STUB_DIR/empty-commits.json"; }
    _json=$(jq -n --rawfile t "$STUB_DIR/pr-title.txt" --rawfile b "$STUB_DIR/pr-body.txt" \
              --slurpfile c "$_commits_file" --arg f "$_fields" --arg mode "$MODE" '
      {title: ($t | sub("\n$"; "")), body: ($b | sub("\n$"; "")), commits: $c[0]}
      | if $mode == "commitsmissing" then del(.commits) else . end
      | with_entries(select(.key as $k | ($f | split(",") | index($k)) != null))')
    if [[ -n "$_jqx" ]]; then jq -r "$_jqx" <<<"$_json"; else printf '%s\n' "$_json"; fi
    ;;
  issue:view)
    if [[ "$MODE" == "ghfail" ]]; then
      echo "error connecting to api.github.com" >&2; exit 1
    fi
    # $3 is the issue number the hook resolved. Emitting metadata for the WRONG
    # number is how an extraction bug would surface here. Shape mirrors the
    # hook's `--jq '.state + "|" + ([.labels[].name]|join(","))'`.
    _num="${3:-}"
    _state=OPEN
    grep -qxF "$_num" "$STUB_DIR/closed.txt" 2>/dev/null && _state=CLOSED
    if [[ -n "$_num" ]] && grep -qxF "$_num" "$STUB_DIR/follow-through.txt" 2>/dev/null; then
      printf '%s|follow-through,observability\n' "$_state"
    else
      printf '%s|type/bug,priority/p2-medium\n' "$_state"
    fi
    ;;
  *) : ;;
esac
exit 0
STUB
  if [[ -n "$OPT_STUB_BLANK" ]]; then
    # Self-check stub: success with no output for every argv. "$@" is named so the
    # argv-fidelity lint sees a dispatching stub; it deliberately answers nothing.
    printf '#!/usr/bin/env bash\n: "$@"\nexit 0\n' > "$tmp/.binstub/gh"
  fi
  chmod +x "$tmp/.binstub/gh"
  echo "$tmp"
}

make_input() { jq -n --arg cmd "$1" --arg cwd "$2" \
  '{tool_name:"Bash", tool_input:{command:$cmd}, cwd:$cwd}'; }

# run_case <name> <expect: deny|allow> <cmd> <commit-body> <pr-body>
run_case() {
  local name="$1" expect="$2" cmd="$3" body="$4" pr="$5"
  TOTAL=$((TOTAL+1))
  local wd cwd out decision reason errf notices errnotes ok=1 detail=""
  wd="$(make_work_dir "$body" "$pr")"
  cwd="$wd"; [[ -n "$OPT_SUBDIR" ]] && cwd="$wd/sub/deeper"
  errf="$(mktemp)"
  _TMP_ARTIFACTS+=("$wd" "$errf")
  # `env` is required, NOT an assignment prefix. Bash recognises assignment
  # prefixes at PARSE time, so `${OPT_ACK:+FOO=1} bash …` makes the expanded
  # `FOO=1` the COMMAND NAME ("command not found") and the hook never runs —
  # which silently defaults the decision to `allow`. main's ack case was green
  # for exactly that reason: it asserted `allow` against a hook that never
  # executed. Same family as the argv-blind stub this file exists to fix.
  out="$(make_input "$cmd" "$cwd" | PATH="$wd/.binstub:$PATH" env \
    ${OPT_ACK:+SOLEUR_ACK_AUTOCLOSE=1} \
    ${OPT_FTACK:+SOLEUR_ACK_FOLLOWTHROUGH_CLOSE=1} \
    bash "$HOOK" 2>"$errf" || true)"
  decision="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // "allow"' 2>/dev/null)"
  [[ -n "$decision" ]] || decision="allow"   # empty hook output = allow
  reason="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null || true)"
  # On the allow path the operator-visible notice rides in the top-level
  # systemMessage (stderr is discarded by the harness on exit 0).
  sysmsg="$(printf '%s' "$out" | jq -r '.systemMessage // ""' 2>/dev/null || true)"
  notices="$(grep -c '^pre-merge-auto-close-scan: ' "$errf" || true)"
  errnotes="$(grep '^pre-merge-auto-close-scan: ' "$errf" || true)"
  # The ref the hook actually asked gh about (the stub records $3 of `pr view`).
  seen_ref="$(cat "$wd/.binstub/pr-view-ref.txt" 2>/dev/null || true)"
  rm -rf "$wd" "$errf"

  [[ "$decision" == "$expect" ]] || { ok=0; detail="expected $expect, got $decision"; }
  if [[ -n "$OPT_NOTICES" && "$notices" != "$OPT_NOTICES" ]]; then
    ok=0; detail="${detail:+$detail; }expected $OPT_NOTICES notice(s), got $notices"
  fi
  if [[ -n "$OPT_SYSMSG" ]] && ! grep -qF -- "$OPT_SYSMSG" <<<"$sysmsg"; then
    ok=0; detail="${detail:+$detail; }systemMessage lacks '$OPT_SYSMSG'"
  fi
  if [[ -n "$OPT_ERRMSG" ]] && ! grep -qF -- "$OPT_ERRMSG" <<<"$errnotes"; then
    ok=0; detail="${detail:+$detail; }no stderr notice contains '$OPT_ERRMSG'"
  fi
  if [[ -n "$OPT_EXPECT_REF" && "$seen_ref" != "$OPT_EXPECT_REF" ]]; then
    ok=0; detail="${detail:+$detail; }hook asked gh about '$seen_ref', expected '$OPT_EXPECT_REF'"
  fi
  if [[ -n "$OPT_REASON" ]]; then
    local want
    while IFS= read -r want; do
      [[ -n "$want" ]] || continue
      # grep a FILE-free herestring, never `printf | grep -q`: under pipefail an
      # early match makes grep close the pipe, the producer takes SIGPIPE (141),
      # and the pipeline reports failure even though the pattern matched.
      grep -qF -- "$want" <<<"$reason" || {
        ok=0; detail="${detail:+$detail; }deny reason lacks '$want'"
      }
    done <<< "$OPT_REASON"
  fi
  if [[ -n "$OPT_REASON_ABSENT" ]]; then
    local banned
    while IFS= read -r banned; do
      [[ -n "$banned" ]] || continue
      if grep -qF -- "$banned" <<<"$reason"; then
        ok=0; detail="${detail:+$detail; }deny reason still contains '$banned'"
      fi
    done <<< "$OPT_REASON_ABSENT"
  fi

  OPT_ACK=""; OPT_FTACK=""; OPT_MODE="ok"; OPT_FT=""; OPT_TITLE=""; OPT_CLOSED=""
  OPT_SUBDIR=""; OPT_NOSCANNER=""; OPT_NOTICES=""; OPT_REASON=""
  OPT_SYSMSG=""; OPT_ERRMSG=""; OPT_EXPECT_REF=""; OPT_REASON_ABSENT=""; OPT_LOCAL_BODY=""
  OPT_PR_COMMITS=(); OPT_STUB_BLANK=""; OPT_WD_FILE=""; OPT_WD_FILE_BODY=""
  OPT_WD_FILE2=""; OPT_WD_FILE2_BODY=""

  if [[ "$ok" == 1 ]]; then
    PASS=$((PASS+1)); echo "PASS: $name ($decision)"
  else
    FAIL=$((FAIL+1)); echo "FAIL: $name — $detail"
  fi
}

# ---------------------------------------------------------------------------
# Prose arm — the original #5887/#5955 vectors. Preserved for all issues,
# labelled or not (plan 3.7).
# ---------------------------------------------------------------------------

# T2 — prose-embedded close in the COMMIT body → DENY (the #5887 vector). The
# reason must name the surface via the ATTRIBUTION line (`a commit message: …`),
# not the bare phrase — the deny template's boilerplate mentions every surface,
# so a bare `a commit message` check would pass even if attribution were dropped.
OPT_REASON=$'prose-embedded\na commit message: the follow-through sweeper closes' \
run_case "T2 commit prose-embedded closes → deny" deny \
  "gh pr merge 1 --squash --auto" $'fix: thing\n\nthe follow-through sweeper closes #5887 post-merge.' ""

# T2b — the same deny under the rtk-prefixed spelling (#10248): the boundary
# anchor gains the shared wrapper-prefix atom, so `rtk gh pr merge` must reach
# the auto-close scan identically.
OPT_REASON=$'prose-embedded\na commit message: the follow-through sweeper closes' \
run_case "T2b rtk-prefixed merge + commit prose-embedded closes → deny (#10248)" deny \
  "rtk gh pr merge 1 --squash --auto" $'fix: thing\n\nthe follow-through sweeper closes #5887 post-merge.' ""

# T1 — prose-embedded close in the PR BODY → DENY (the #5955 vector).
# RED before the D1 repair: the stub rejects the malformed --repo, so the body
# never reaches the corpus. The T2 case above must stay green in the same run —
# a body-only failure is also what a broken stub produces.
OPT_REASON=$'prose-embedded\nthe PR body: I\'ll close #5955' \
run_case "T1 PR-body prose-embedded close → deny" deny \
  "gh pr merge 1 --squash" "fix: thing" "I'll close #5955 after the pipeline confirms green."

# Standalone directives on an UNLABELLED issue stay allowed — this is the form
# every ordinary fix-PR uses, including this one.
run_case "standalone Closes line → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses #5887' ""

run_case "bullet Fixes line → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\n- Fixes #5887' ""

run_case "Ref only → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nRef #5887, #5877' ""

# T7 — non-merge command → ALLOW (early exit).
run_case "T7 non-merge command → allow" allow \
  "git status --short" $'fix: thing\n\nsweeper closes #5887' ""

# T9 — broad hatch disarms the prose arm, AND announces that it did so (an
# unannounced disarm is how a guard goes dark from an inherited env var).
OPT_ACK=1 OPT_SYSMSG="BOTH checks disarmed by SOLEUR_ACK_AUTOCLOSE=1" \
run_case "T9 broad ack env overrides → allow, announced" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nsweeper closes #5887' ""

# T8 — `gh pr merge` documented inside a commit -m string is NOT a merge. The
# quoted body carries a command SEPARATOR (`;`) before `gh pr merge`, so if
# strip_command_bodies were a no-op the merge-detect anchor `(…|;|…)gh pr merge`
# WOULD fire, scan the commit body, find `sweeper closes #5887`, and DENY. Real
# stripping blanks the quoted body first → not detected → allow. Without the
# separator the anchor never matches regardless, so the test could not tell
# working stripping from broken stripping (it would allow either way).
run_case "T8 gh pr merge in quoted string → allow" allow \
  "git commit -m 'do not; gh pr merge here'" $'base\n\nsweeper closes #5887' ""

# ---------------------------------------------------------------------------
# follow-through label gate (D2). A standalone `Closes #N` is allowed BY DESIGN
# for ordinary issues; when #N is a follow-through tracker, closing it makes the
# daily sweeper skip it and the soak never runs.
# ---------------------------------------------------------------------------

# T3 — REACHABILITY (AC2). A standalone close produces an EMPTY prose-arm
# result, so a gate appended after the `[[ -n "$EMBEDDED" ]] || exit 0` early
# exit can never fire on it. This case is what proves the gate is reachable.
# The reason must also name the SURFACE. #6775's whole story is that the keyword
# had to be scrubbed in two places; a deny that does not say which body it found
# the close in sends the operator hunting.
OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from the PR body' \
run_case "T3 PR-body standalone Closes on follow-through → deny" deny \
  "gh pr merge 1 --squash" "fix: thing" $'Summary.\n\nCloses #6617'

# T4 — same, carried by the COMMIT message. Same fixture, different surface:
# together these two pin the attribution in BOTH directions, so an
# implementation that hardcodes either label fails one of them.
OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from a commit message' \
run_case "T4 commit standalone Closes on follow-through → deny" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses #6617' ""

# T5 — `Ref #N` alone is not a close, even for a follow-through tracker.
OPT_FT="6617" \
run_case "T5 Ref alone on follow-through → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nRef #6617' ""

# T6 — standalone close on an issue WITHOUT the label still merges. The gate
# must not widen denial beyond follow-through trackers.
OPT_FT="6617" \
run_case "T6 standalone Closes on non-follow-through → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses #6295' ""

# GH-N is the other reference form the canonical scanner recognises.
OPT_FT="6617" OPT_REASON="follow-through" \
run_case "GH-N form on follow-through → deny" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses GH-6617' ""

# GH-N allow-twin: a non-follow-through GH-N standalone close still merges, so
# the GH- extraction branch is asserted in BOTH directions, not just deny.
run_case "GH-N form on non-follow-through → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses GH-6295' ""

# Split matches reach the hook through the scanner's joined record. X1 is the
# #8514 commit body verbatim in shape; X2/X3 are CRLF bodies (what the GitHub web
# editor stores). Before the scanner stripped CRs, X2's record was
# `Closes\r #6617`: DIRECTIVE's [[:space:]]+ took it as a standalone close while
# the label arm's [ \t]+ extracted no number, so BOTH arms passed it.
OPT_REASON=$'prose-embedded\na commit message' \
run_case "X1 commit prose close split across lines → deny" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nA probe that can exit 0 would auto-close\n#8285, so it is notify-only.' ""
OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from the PR body' \
run_case "X2 CRLF body, standalone Closes split across lines, follow-through → deny" deny \
  "gh pr merge 1 --squash" "fix: thing" $'Summary.\r\n\r\nCloses\r\n#6617\r\n'
OPT_REASON=$'prose-embedded\nthe PR body' \
run_case "X3 CRLF body, prose close split across lines → deny" deny \
  "gh pr merge 1 --squash" "fix: thing" $'This would close\r\n#5955 early.\r\n'

# Keyword-branch coverage. The close vocabulary is a 9-member set spanning three
# alternation branches (close[sd]?, fix(es|ed)?, resolve[sd]?). Exercising only
# `Closes` leaves the fix/resolve branches — and `closed`/`fixed`/`resolved` —
# behaviorally untested, so a mutation that drops one branch from the label-arm
# extraction flips a real tracker close from deny to allow with every shipped
# test still green. One deny (follow-through) + one allow (standalone
# non-follow-through) per remaining branch. GH's parser is case-insensitive, so
# the scanner and the hook both lowercase; mixed case here also guards that.
OPT_FT="6617" OPT_REASON="follow-through" \
run_case "K1 Fixed #N on follow-through → deny" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nFixed #6617' ""
OPT_FT="6617" OPT_REASON="follow-through" \
run_case "K2 Resolves #N on follow-through → deny" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nResolves #6617' ""
OPT_FT="6617" OPT_REASON="follow-through" \
run_case "K3 closed #N on follow-through → deny" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nthis closed #6617 already, closing' ""
run_case "K4 Resolved #N standalone non-follow-through → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nResolved #6295' ""
OPT_FT="6617" OPT_REASON="prose-embedded" \
run_case "K5 prose-embedded resolves on follow-through → deny (prose arm)" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nthe sweeper resolves #6617 on merge' ""

# T10 — the SCOPED hatch must NOT disarm the prose arm. (The broad hatch sits
# above corpus construction; the scoped one is checked at the gate.)
OPT_FTACK=1 \
run_case "T10 scoped hatch does not disarm prose arm → deny" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nsweeper closes #5887' ""

# T13 — a PR that LEGITIMATELY resolves a follow-through tracker can merge.
# With 44 open trackers this is the deny operators will actually hit.
OPT_FT="6617" OPT_FTACK=1 \
run_case "T13 legitimate follow-through close + scoped hatch → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses #6617' ""

# ---------------------------------------------------------------------------
# Extraction contract (AC9). The scanner emits `<line-number>:<matched-text>`
# and its DIRECTIVE filter is line-granular, so a naive `grep -oE '#[0-9]+'`
# over a matched line denies over issues the PR explicitly declined to close.
# ---------------------------------------------------------------------------

# T11a — the label gate must pair each number with ITS OWN keyword. Here the
# line-leading directive closes #6295 (so the PROSE arm allows, as it does for
# every line-leading close), and #6617 is merely referenced. A naive
# `grep -oE '#[0-9]+'` over the matched line would scrape #6617 and deny over a
# tracker this PR explicitly declined to close.
OPT_FT="6617" \
run_case "T11a keyword-paired extraction ignores a bare ref → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses #6295 (refs #6617)' ""

# T11b — the same two references with the close NOT line-leading. This is a
# genuine prose-embedded close, so the PROSE arm denies (AC5) — and the reason
# must show it was the prose arm, not the label gate mistaking #6617 for a
# closing reference.
OPT_FT="6617" OPT_REASON="prose-embedded" \
run_case "T11b Refs #A, closes #B on one line → deny via prose arm" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nRefs #6617, closes #6295' ""

# T12 — exact-token comparison: #661 is a PREFIX of the follow-through 6617.
OPT_FT="6617" \
run_case "T12 issue number prefixing a follow-through number → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses #661' ""

# T17 — word boundary. The line is a LINE-LEADING `Closes #99` (so the canonical
# scanner admits it AND the prose arm correctly ignores it — a standalone close),
# followed by the substring `fixes #4242` hiding inside `prefixes`. #4242 is the
# follow-through tracker; #99 is not. WITH the boundary the label arm extracts
# only #99 → allow. WITHOUT it, `fixes #4242` matches inside the word → the
# tracker is implicated → deny. Two things make this non-vacuous: the real close
# is what gets the line past the scanner (an unpaired line is rejected upstream),
# and it is line-leading so the deny under mutation comes from the label arm
# being fooled, not from the prose arm firing on the #99.
OPT_FT="4242" \
run_case "T17 keyword inside a longer word is not a close → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses #99 after reworking the prefixes #4242 path' ""

# ---------------------------------------------------------------------------
# Surfaces. GitHub pre-fills the squash commit SUBJECT from the PR title, so the
# title is a third closing surface — and #6775's whole lesson is that the deny
# has to say WHICH text to scrub.
# ---------------------------------------------------------------------------

# T18 — a close carried only by the PR TITLE. Assert the ATTRIBUTION line, not
# the bare "the PR title" phrase (which the deny boilerplate always contains).
OPT_FT="6617" OPT_TITLE="fix(x): rework the thing (Closes #6617)" \
OPT_REASON=$'follow-through\n#6617 — referenced from the PR title' \
run_case "T18 PR-title close on follow-through → deny naming the title" deny \
  "gh pr merge 1 --squash" "fix: thing" "Summary with no refs."

# T19 — the SAME tracker closed from two surfaces at once. This is the exact
# shape #6775 was filed about (the keyword had to be scrubbed in two places), so
# the deny must name BOTH attribution lines; naming one sends the operator to
# scrub half of it, re-merge, and destroy the tracker anyway. Both are full
# `#N — referenced from <surface>` lines, so a sort-collapse that keeps one
# surface fails this — a bare-phrase check would pass on the boilerplate.
OPT_FT="6617" \
OPT_REASON="#6617 — referenced from a commit message, the PR body" \
run_case "T19 dual-surface close → deny naming both surfaces" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses #6617' $'Summary.\n\nCloses #6617'

# T23 — the hook must scan the PR named in the command, not always the current
# branch: `gh pr merge 4321` from feat-x would otherwise scan feat-x's body and
# apply that verdict to #4321.
OPT_EXPECT_REF="4321" \
run_case "T23 explicit PR number is the ref gh is asked about → allow" allow \
  "gh pr merge 4321 --squash" "fix: thing" "clean body"

# ---------------------------------------------------------------------------
# T24-T30 — the --body-file override is scanned IN ADDITION to the branch
# commit bodies, never instead of them (#13373, CTO Q7).
#
# Before #13373 a readable --body-file REPLACED the commit bodies as the
# scanned surface, on the theory that a squash body never carries them. On
# this repo it does: `main` merges through a merge queue whose squash body is
# COMMIT_MESSAGES (the concatenated branch commit list), so a per-PR
# --body-file may never reach main and the commit bodies land verbatim. PR
# #13348 carried one stale close keyword in a commit body; the override path
# would have passed it and auto-closed a P1.
#
# The fixtures below paste contaminated strings freely: file contents are
# safe (GitHub parses commit messages and PR bodies, not diffs).
# ---------------------------------------------------------------------------
OVR_DIR="$(mktemp -d)"; _TMP_ARTIFACTS+=("$OVR_DIR")
printf 'fix: thing\n\nRef #6617 — stays open.\n' > "$OVR_DIR/clean.txt"
printf 'fix: thing\n\nCloses #6617\n' > "$OVR_DIR/dirty.txt"

OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from a commit message' \
run_case "T24 clean --body-file does NOT excuse a contaminated commit body → deny" deny \
  "gh pr merge 1 --squash --body-file $OVR_DIR/clean.txt" \
  $'fix: thing\n\nIt does not close #6617' ""

OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from the --body-file message' \
run_case "T25 squash + CONTAMINATED --body-file → deny (override is scanned, not trusted)" deny \
  "gh pr merge 1 --squash --body-file $OVR_DIR/dirty.txt" \
  $'fix: thing\n\nclean commit body' ""

OPT_FT="6617" \
run_case "T26 --body-file WITHOUT --squash does not excuse the commit bodies → deny" deny \
  "gh pr merge 1 --merge --body-file $OVR_DIR/clean.txt" \
  $'fix: thing\n\nIt does not close #6617' ""

# An override this hook cannot READ is announced; the commit bodies are scanned regardless.
OPT_FT="6617" \
run_case "T27 unreadable --body-file path: commit bodies still scanned → deny" deny \
  "gh pr merge 1 --squash --body-file $OVR_DIR/does-not-exist.txt" \
  $'fix: thing\n\nIt does not close #6617' ""

OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from a commit message' \
run_case "T28 short flags -s -F: clean file does not excuse a dirty commit → deny" deny \
  "gh pr merge 1 -s -F $OVR_DIR/clean.txt" \
  $'fix: thing\n\nIt does not close #6617' ""

OPT_FT="6617" \
run_case "T29 short flags do not weaken the scan: contaminated -F → deny" deny \
  "gh pr merge 1 -s -F $OVR_DIR/dirty.txt" \
  $'fix: thing\n\nclean commit body' ""

# `-F -` reads the body from stdin, which this hook has already consumed.
OPT_FT="6617" \
run_case "T30 --body-file - (stdin) is unreadable; commit bodies still scanned → deny" deny \
  "gh pr merge 1 --squash --body-file -" \
  $'fix: thing\n\nIt does not close #6617' ""

# ---------------------------------------------------------------------------
# T31 — every --body-file spelling reaches the same scan set {file, commits}
# (Guard 2). One row per spelling x {no --match-head-commit, with it} x {PR
# number before the flag, after it} x {clean file + dirty commit → deny,
# dirty file + clean commit → deny, both clean → allow}. The dirty-commit
# rows assert the commit-surface ATTRIBUTION, so a gh stub that answers
# success-with-nothing (no commits) cannot satisfy them (T35 below).
# ---------------------------------------------------------------------------
BF_ROWS=0
for _form in "--body-file $OVR_DIR/F" "--body-file=$OVR_DIR/F" "-F $OVR_DIR/F" "-F$OVR_DIR/F"; do
  for _mhc in "" " --match-head-commit 0123456789abcdef0123456789abcdef01234567"; do
    for _pos in before after; do
      _mk() { # <file> -> the command for this spelling/position
        local f="${_form//\/F/\/$1}"
        if [[ "$_pos" == before ]]; then printf 'gh pr merge 1 --squash %s --auto%s' "$f" "$_mhc"
        else printf 'gh pr merge --squash %s 1 --auto%s' "$f" "$_mhc"; fi
      }
      _label="'${_form//$OVR_DIR\//}'${_mhc:+ +mhc} PR-$_pos"
      OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from a commit message' \
      run_case "T31 $_label: clean file + dirty commit → deny" deny \
        "$(_mk clean.txt)" $'fix: thing\n\nIt does not close #6617' ""
      OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from the --body-file message' \
      run_case "T31 $_label: dirty file + clean commit → deny" deny \
        "$(_mk dirty.txt)" $'fix: thing\n\nRef #6617' ""
      OPT_FT="6617" \
      run_case "T31 $_label: clean file + clean commit (Ref #N) → allow" allow \
        "$(_mk clean.txt)" $'fix: thing\n\nRef #6617' ""
      BF_ROWS=$((BF_ROWS + 3))
    done
  done
done
unset -f _mk

# Guard 2 row 3: the keyword sits in the SECOND of three PR commits; a scan
# of the body file plus the first commit only would pass it.
OPT_FT="6617" OPT_PR_COMMITS=($'feat: one\n\nclean' $'fix: two\n\nthe sweeper closes #5887 later' $'chore: three')
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887'
run_case "T32 keyword in the 2nd of 3 PR commits, clean --body-file → deny" deny \
  "gh pr merge 1 --squash --body-file $OVR_DIR/clean.txt" $'feat: one\n\nclean' ""

# Guard 2 row 6: the commit bodies come from the PR being merged, never from
# the local HEAD (the cwd may hold another branch or a rewritten history).
OPT_LOCAL_BODY=$'fix: thing\n\nclean local message' OPT_REASON=$'a commit message: the sweeper closes #5887'
run_case "T33 local HEAD clean, the PR's commit dirty → deny" deny \
  "gh pr merge 1 --squash --body-file $OVR_DIR/clean.txt" $'fix: thing\n\nthe sweeper closes #5887 later' ""

# A commit with an EMPTY body (headline only) is normal and does not deny.
OPT_PR_COMMITS=($'feat: one' $'fix: two\n\nRef #5887')
run_case "T34 a headline-only commit is normal → allow" allow \
  "gh pr merge 1 --squash" $'feat: one' ""

# Harness self-check (Guard 2): a gh that reports success with no output for
# every argv must NOT satisfy the dirty-branch attribution rows above — it
# yields the unreadable-commits deny instead, whose text lacks the attribution.
OPT_STUB_BLANK=1 OPT_REASON="reason=commit_bodies_unreadable" \
OPT_REASON_ABSENT=$'a commit message: It does not close #6617'
run_case "T35 self-check: success-for-everything gh stub cannot pass a dirty-branch row" deny \
  "gh pr merge 1 --squash --body-file $OVR_DIR/clean.txt" $'fix: thing\n\nIt does not close #6617' ""

# AC-2 / Guard 2 row 4: the Fix paragraph no longer prescribes --body-file as
# a sufficient remedy; it names a message-only history rewrite.
OPT_FT="6617" OPT_REASON=$'Fix: change the closing keyword\nmessage-only history rewrite (tree unchanged)\nforce-push' \
OPT_REASON_ABSENT=$'this hook scans that file INSTEAD of the branch commit bodies\noverrides the squash message without rewriting history'
run_case "T36 follow-through deny: Fix names a message-only rewrite, not --body-file" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses #6617' ""
OPT_REASON=$'Fix: reword the sentence\na --body-file does not remove it\nmessage-only history rewrite (tree unchanged' \
OPT_REASON_ABSENT=$'this hook scans that file INSTEAD of the branch commit bodies'
run_case "T37 prose deny: Fix names a message-only rewrite for a commit message" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nthe sweeper closes #5887 later' ""

# The deny names BOTH scanned surfaces (COMMIT_SURFACE / SCAN_SURFACES).
OPT_REASON=$'Scanned surfaces: the --body-file message\nthe branch commit bodies of the PR (1 commit)'
run_case "T38 deny names both scanned surfaces" deny \
  "gh pr merge 1 --squash -F$OVR_DIR/clean.txt" $'fix: thing\n\nthe sweeper closes #5887 later' ""

# ---------------------------------------------------------------------------
# T39-T46 — override values the blanked $SCAN cannot carry (#13387 review, H1).
# $SCAN blanks every quoted span, so a quoted --body-file path read from it is
# empty (or the NEXT token), and the override went unscanned. The value is now
# read from the quote-token copy of the merge segment in which each quoted span
# is one token that decodes back to its text.
# ---------------------------------------------------------------------------
mkdir -p "$OVR_DIR/sp ace"
printf 'fix: thing\n\nCloses #6617\n' > "$OVR_DIR/sp ace/dirty.md"
_BF_ATTR=$'follow-through\n#6617 — referenced from the --body-file message'

OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T39a double-quoted --body-file path with a space → scanned, deny" deny \
  "gh pr merge 1 --squash --body-file \"$OVR_DIR/sp ace/dirty.md\" --auto" $'fix: thing\n\nRef #6617' ""
OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T39b single-quoted -F absolute path → scanned, deny" deny \
  "gh pr merge 1 --squash -F '$OVR_DIR/dirty.txt' --auto" $'fix: thing\n\nRef #6617' ""
OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T39c --body-file=\"<path with space>\" → scanned, deny" deny \
  "gh pr merge 1 --squash --body-file=\"$OVR_DIR/sp ace/dirty.md\"" $'fix: thing\n\nRef #6617' ""
OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T39d -F\"<path with space>\" (attached, quoted) → scanned, deny" deny \
  "gh pr merge 1 --squash -F\"$OVR_DIR/sp ace/dirty.md\"" $'fix: thing\n\nRef #6617' ""
OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T39e backslash-escaped space in an unquoted path → scanned, deny" deny \
  "gh pr merge 1 --squash -F ${OVR_DIR}/sp\\ ace/dirty.md" $'fix: thing\n\nRef #6617' ""

# A relative path names a file relative to the PAYLOAD cwd (where gh runs),
# never the hook's own cwd.
OPT_FT="6617" OPT_REASON="$_BF_ATTR" OPT_WD_FILE="rel-dirty.md" OPT_WD_FILE_BODY=$'fix: thing\n\nCloses #6617\n' \
run_case "T40a relative -F path resolves against the payload cwd → deny" deny \
  "gh pr merge 1 --squash -F rel-dirty.md" $'fix: thing\n\nRef #6617' ""
OPT_FT="6617" OPT_REASON="$_BF_ATTR" OPT_WD_FILE="rel dirty.md" OPT_WD_FILE_BODY=$'fix: thing\n\nCloses #6617\n' \
run_case "T40b relative quoted --body-file path resolves against the payload cwd → deny" deny \
  "gh pr merge 1 --squash --body-file 'rel dirty.md'" $'fix: thing\n\nRef #6617' ""

# A backslash-newline between a value flag and its value is a line continuation:
# bash deletes `\<NL>` before word splitting, so gh reads the NEXT word as the
# value. The hook must read it too, never the continuation itself (#13387 review).
OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T47a --body-file \\<NL> <p> (line continuation) → scanned, deny" deny \
  "gh pr merge 1 --squash --body-file \\"$'\n'" $OVR_DIR/dirty.txt" $'fix: thing\n\nRef #6617' ""
OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T47b -F\\<NL><p> (continuation joins the attached value) → scanned, deny" deny \
  "gh pr merge 1 --squash -F\\"$'\n'"$OVR_DIR/dirty.txt" $'fix: thing\n\nRef #6617' ""
OPT_FT="6617" OPT_REASON="$_BF_ATTR" OPT_WD_FILE="rel-dirty.md" OPT_WD_FILE_BODY=$'fix: thing\n\nCloses #6617\n' \
run_case "T47c relative --body-file after a continuation resolves against the payload cwd → deny" deny \
  "gh pr merge 1 --squash \\"$'\n'"  --body-file \\"$'\n'"  rel-dirty.md" $'fix: thing\n\nRef #6617' ""
# Inside single quotes `\<NL>` is literal text, so a quoted subject keeps it.
OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from the --subject value' \
run_case "T47d continuation in a single-quoted --subject stays text → deny naming the subject" deny \
  "gh pr merge 1 --squash -t 'x \\"$'\n'"Closes #6617'" $'fix: thing\n\nclean' ""

# A relative body file is always scanned at <payload cwd>/<path> when it exists; the hook does not
# parse the shell for a directory change (#13387 R4-8 removed that parser). When any command text
# precedes the merge's `gh`, gh may run in another directory, so the hook ALSO announces that and
# asks for an absolute path. Scanning an extra file can only add blocks, never clear one.
_PRE_MSG="gh may run in another directory"
# The payload cwd's body.md is clean; the file gh actually sends after the cd (sub/body.md) is
# dirty. That one is not read (the stated residual): the merge is allowed, and announced.
OPT_FT="6617" OPT_NOTICES=1 OPT_SYSMSG="$_PRE_MSG" \
  OPT_WD_FILE="body.md" OPT_WD_FILE_BODY=$'fix: thing\n\nRef #6617\n' \
  OPT_WD_FILE2="sub/body.md" OPT_WD_FILE2_BODY=$'fix: thing\n\nCloses #6617\n' \
run_case "T48a cd sub && gh pr merge -F body.md → payload-cwd body.md scanned (clean), announced" allow \
  "cd sub && gh pr merge 1 --squash -F body.md" $'fix: thing\n\nRef #6617' ""
# An absolute path is unaffected by any directory change: scanned, and no notice.
OPT_FT="6617" OPT_NOTICES=0 OPT_REASON="$_BF_ATTR" \
run_case "T48c cd sub && gh pr merge -F <absolute dirty> → scanned, deny, no notice" deny \
  "cd sub && gh pr merge 1 --squash -F $OVR_DIR/dirty.txt" $'fix: thing\n\nRef #6617' ""
# A relative path with nothing before the merge's gh: scanned at the payload cwd, no notice.
OPT_FT="6617" OPT_NOTICES=0 OPT_REASON="$_BF_ATTR" OPT_WD_FILE="rel-dirty.md" OPT_WD_FILE_BODY=$'fix: thing\n\nCloses #6617\n' \
run_case "T48d gh pr merge -F rel-dirty.md alone → scanned, deny, no notice" deny \
  "gh pr merge 1 --squash -F rel-dirty.md" $'fix: thing\n\nRef #6617' ""
OPT_FT="6617" OPT_NOTICES=0 OPT_REASON="$_BF_ATTR" OPT_WD_FILE="rel-dirty.md" OPT_WD_FILE_BODY=$'fix: thing\n\nCloses #6617\n' \
run_case "T48e leading blanks before gh are not command text → scanned, deny, no notice" deny \
  "   gh pr merge 1 --squash -F rel-dirty.md" $'fix: thing\n\nRef #6617' ""

# Every row below puts command text before the merge's gh and a DIRTY rel-dirty.md in the payload
# cwd. Whether or not that text moves the directory, the payload-cwd file is scanned (deny) and the
# notice names the doubt. The old parser's cases (quoted/escaped cd, command/builtin/eval cd,
# env -C, a cd behind a launcher, a subshell cd that does NOT move gh) all take this one path.
_pre_row() { # <label> <cmd>
  OPT_FT="6617" OPT_NOTICES=1 OPT_ERRMSG="$_PRE_MSG" OPT_REASON="$_BF_ATTR" \
    OPT_WD_FILE="rel-dirty.md" OPT_WD_FILE_BODY=$'fix: thing\n\nCloses #6617\n' \
  run_case "$1" deny "$2" $'fix: thing\n\nRef #6617' ""
}
_pre_row "T48b pushd sub; gh pr merge --body-file rel-dirty.md → payload-cwd file scanned, deny, announced" \
  "pushd sub >/dev/null; gh pr merge 1 --squash --body-file rel-dirty.md"
_pre_row "T48f \"cd\" sub && gh pr merge -F rel-dirty.md → scanned, deny, announced" \
  "\"cd\" sub && gh pr merge 1 --squash -F rel-dirty.md"
_pre_row "T48g \\cd sub && gh pr merge -F rel-dirty.md → scanned, deny, announced" \
  "\\cd sub && gh pr merge 1 --squash -F rel-dirty.md"
_pre_row "T48h eval \"cd sub\"; gh pr merge -F rel-dirty.md → scanned, deny, announced" \
  "eval \"cd sub\"; gh pr merge 1 --squash -F rel-dirty.md"
_pre_row "T48i env -C sub gh pr merge -F rel-dirty.md → scanned, deny, announced" \
  "env -C sub gh pr merge 1 --squash -F rel-dirty.md"
_pre_row "T48j env --chdir=sub gh pr merge -F rel-dirty.md → scanned, deny, announced" \
  "env --chdir=sub gh pr merge 1 --squash -F rel-dirty.md"
_pre_row "T48k timeout 60 env -C sub gh pr merge 5 -F rel-dirty.md (env behind a launcher) → scanned, deny, announced" \
  "timeout 60 env -C sub gh pr merge 5 -F rel-dirty.md"
_pre_row "T48l (cd sub && make) && gh pr merge -F rel-dirty.md (a subshell cd) → scanned, deny, announced" \
  "(cd sub && make) && gh pr merge 1 --squash -F rel-dirty.md"
_pre_row "T48m x=\$(cd sub && pwd); gh pr merge -F rel-dirty.md (a substitution cd) → scanned, deny, announced" \
  "x=\$(cd sub && pwd); gh pr merge 1 --squash -F rel-dirty.md"
_pre_row "T48n env FOO=1 gh pr merge -F rel-dirty.md → scanned, deny, announced" \
  "env FOO=1 gh pr merge 1 --squash -F rel-dirty.md"
_pre_row "T48o echo cd sub && gh pr merge -F rel-dirty.md → scanned, deny, announced" \
  "echo cd sub && gh pr merge 1 --squash -F rel-dirty.md"
_pre_row "T48p git commit -m \"x; cd y\" && gh pr merge -F rel-dirty.md → scanned, deny, announced" \
  "git commit -m \"x; cd y\" && gh pr merge 1 --squash -F rel-dirty.md"
_pre_row "T48q echo gh pr merge done; cd sub && gh pr merge -F rel-dirty.md → the real segment's -F, deny, announced" \
  "echo gh pr merge done; cd sub && gh pr merge 1 --squash -F rel-dirty.md"
# A relative path that names no file in the payload cwd: unreadable AND after command text.
OPT_FT="6617" OPT_NOTICES=2 OPT_ERRMSG="$_PRE_MSG" \
run_case "T48r cd sub && gh pr merge -F missing.md, dirty commit → deny, both notices" deny \
  "cd sub && gh pr merge 1 --squash -F missing.md" $'fix: thing\n\nIt does not close #6617' ""

# One continuation-joined copy of the command feeds the entry gate, the merge segment and the PR ref.
OPT_EXPECT_REF="4321" \
run_case "T47e gh pr merge \\<NL> 4321 → the ref gh is asked about is 4321, not the branch" allow \
  "gh pr merge \\"$'\n'" 4321 --squash" "fix: thing" "clean body"
OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T47f gh pr \\<NL> merge … --body-file <dirty> → the entry gate sees the merge, deny" deny \
  "gh pr \\"$'\n'" merge 1 --squash --body-file $OVR_DIR/dirty.txt" $'fix: thing\n\nRef #6617' ""

# The merge segment is the first `gh pr merge` in COMMAND position, never the first text match
# (the anchor ship-kb-archive-gate.sh's _merge_args uses).
OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T49b echo gh pr merge done; gh pr merge -F <dirty> → the real segment's -F is read, deny" deny \
  "echo gh pr merge done; gh pr merge 1 --squash -F $OVR_DIR/dirty.txt" $'fix: thing\n\nRef #6617' ""
OPT_EXPECT_REF="4321" \
run_case "T49c echo gh pr merge 99; gh pr merge 4321 → the ref is 4321" allow \
  "echo gh pr merge 99; gh pr merge 4321 --squash" "fix: thing" "clean body"

# The entry gate is the shared anchor (lib/gh-merge-anchor.sh, #13387 R4-8). An assignment
# prefix may have an EMPTY value: strip_command_bodies blanks a quoted value, and `FOO=` is valid
# shell. The gate also opens on the quote-token copy. Each row's commit carries a prose close,
# so a hook that never opened would allow.
_PROSE_COMMIT=$'fix: thing\n\nthe sweeper closes #5887 later'
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' \
run_case "T50a GH_REPO=\"x\" gh pr merge 1 (quoted assignment value) → the gate opens, deny" deny \
  "GH_REPO=\"x\" gh pr merge 1 --squash" "$_PROSE_COMMIT" ""
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' \
run_case "T50b FOO= gh pr merge 1 (empty assignment value) → the gate opens, deny" deny \
  "FOO= gh pr merge 1 --squash" "$_PROSE_COMMIT" ""
# A partly quoted value blanks to `GH_REPO= /r` on $SCAN_J, which no anchor reads as one word; only
# the quote-token copy keeps it one word, so this row pins the either-copy gate.
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' \
run_case "T50m GH_REPO=\"o\"/r gh pr merge 1 (only the quote-token copy matches) → the gate opens, deny" deny \
  "GH_REPO=\"o\"/r gh pr merge 1 --squash" "$_PROSE_COMMIT" ""
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' OPT_EXPECT_REF="5" \
run_case "T50c gh -R o/r pr merge 5 (gh global flags) → the gate opens, ref 5, deny" deny \
  "gh -R o/r pr merge 5 --squash" "$_PROSE_COMMIT" ""
# An UNQUOTED substitution in an assignment value or a launcher argument is one word to bash and
# several to the anchor, so no plain copy matched these (#13387 R5-2). The lib's substitution copy
# (gh_merge_subst_copy) reads each as one placeholder word; either copy opens the gate.
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' OPT_EXPECT_REF="5" \
run_case "T50n GH_TOKEN=\$(gh auth token) gh pr merge 5 → the gate opens, ref 5, deny" deny \
  "GH_TOKEN=\$(gh auth token) gh pr merge 5 --squash" "$_PROSE_COMMIT" ""
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' OPT_EXPECT_REF="5" \
run_case "T50o env GH_TOKEN=\$(gh auth token) gh pr merge 5 → the gate opens, ref 5, deny" deny \
  "env GH_TOKEN=\$(gh auth token) gh pr merge 5" "$_PROSE_COMMIT" ""
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' OPT_EXPECT_REF="5" \
run_case "T50p timeout \$((60)) gh pr merge 5 → the gate opens, ref 5, deny" deny \
  "timeout \$((60)) gh pr merge 5" "$_PROSE_COMMIT" ""
# The substitution copy cannot hide a merge the plain copy sees: a body holding `merge` is kept.
OPT_EXPECT_REF="5" OPT_NOTICES=0 \
run_case "T50q out=\$(gh pr merge 5) && x=\$(date) → still ref 5, no notice" allow \
  "out=\$(gh pr merge 5 --squash) && x=\$(date)" "fix: thing" "clean body"
# Only the FIRST merge of a command is scanned; a command holding more says so (R5-3).
OPT_EXPECT_REF="5" OPT_NOTICES=1 OPT_SYSMSG="holds 2 gh pr merge invocations" \
run_case "T50r gh pr merge 5 && gh pr merge 6 → PR 5 scanned, multi-merge notice" allow \
  "gh pr merge 5 --squash && gh pr merge 6 --squash" "fix: thing" "clean body"
OPT_EXPECT_REF="5" OPT_NOTICES=1 OPT_SYSMSG="holds 2 gh pr merge invocations" \
run_case "T50s GH_TOKEN=\$(…) gh pr merge 5 && GH_TOKEN=\$(…) gh pr merge 6 → only the copies see either, notice" allow \
  "GH_TOKEN=\$(gh auth token) gh pr merge 5 --squash && GH_TOKEN=\$(gh auth token) gh pr merge 6" "fix: thing" "clean body"
# The substitution copy keeps a `$(...)` body only when it holds a `gh … pr merge` in command
# position (#13387 R6-3), not when it holds the substring `merge`: these bodies name `merge` and
# hide nothing, so the copy collapses them and the merge after them is seen.
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' OPT_EXPECT_REF="5" \
run_case "T52a BASE=\$(git merge-base HEAD origin/main) gh pr merge 5 → the gate opens, ref 5, deny" deny \
  "BASE=\$(git merge-base HEAD origin/main) gh pr merge 5 --squash" "$_PROSE_COMMIT" ""
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' OPT_EXPECT_REF="5" \
run_case "T52b GH_TOKEN=\$(<~/.merge_token) gh pr merge 5 → the gate opens, ref 5, deny" deny \
  "GH_TOKEN=\$(<~/.merge_token) gh pr merge 5" "$_PROSE_COMMIT" ""
# A merge the plain copies see is never replaced by one only the substitution copies see
# (#13387 R6-4): when the copies hold MORE merges than the plain copies and the plain copies hold
# one, the hidden merge cannot be scanned, so the command is denied. The body holding the merge
# is kept (R6-3), so `x=$(gh pr merge 5)` still counts. Both orders; the dirty -F is on PR 1.
_HIDDEN_WHY="merge one PR per command"
OPT_REASON="$_HIDDEN_WHY" \
run_case "T52c x=\$(gh pr merge 5) && GH_TOKEN=\$(gh auth token) gh pr merge 6 → hidden merge, deny" deny \
  "x=\$(gh pr merge 5 --squash) && GH_TOKEN=\$(gh auth token) gh pr merge 6" "fix: thing" "clean body"
OPT_FT="6617" OPT_REASON="$_HIDDEN_WHY" \
run_case "T53a gh pr merge 1 -F <dirty> && GH_TOKEN=\$(t) gh pr merge 2 → hidden second merge, deny" deny \
  "gh pr merge 1 --squash -F $OVR_DIR/dirty.txt && GH_TOKEN=\$(gh auth token) gh pr merge 2" "fix: thing" "clean body"
OPT_FT="6617" OPT_REASON="$_HIDDEN_WHY" \
run_case "T53b GH_TOKEN=\$(t) gh pr merge 1 -F <dirty> && gh pr merge 2 → hidden first merge, deny" deny \
  "GH_TOKEN=\$(gh auth token) gh pr merge 1 --squash -F $OVR_DIR/dirty.txt && gh pr merge 2" "fix: thing" "clean body"
OPT_FT="6617" OPT_REASON="$_HIDDEN_WHY" \
run_case "T53c \"\$W\" gh pr merge 1 -F <dirty> && GH_TOKEN=\$(t) gh pr merge 2 → hidden second merge, deny" deny \
  "\"\$W\" gh pr merge 1 --squash -F $OVR_DIR/dirty.txt && GH_TOKEN=\$(gh auth token) gh pr merge 2" "fix: thing" "clean body"
# Each substitution copy is compared with its own plain copy: here $SCAN_J sees PRs 1 and 3 (its
# copy adds nothing: `GH_REPO="o"/r` blanks to two words), and only the quote-token copy's
# substitution copy sees PR 2, so a max-against-max comparison (2 vs 2) would miss it.
OPT_REASON="$_HIDDEN_WHY" \
run_case "T53e \"\$W\" merge 1 && \"\$W\" merge 3 && GH_REPO=\"o\"/r GH_TOKEN=\$(t) merge 2 → hidden merge, deny" deny \
  "\"\$W\" gh pr merge 1 && \"\$W\" gh pr merge 3 && GH_REPO=\"o\"/r GH_TOKEN=\$(gh auth token) gh pr merge 2" "fix: thing" "clean body"
# The plain segment stands when the plain copies hold the only merge: the quote-token copy has no
# merge here (`"$W"` is one token), and its substitution copy has none either, so the -F is read
# from $SCAN_J's segment — never from a substitution copy.
OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T53d \"\$W\" gh pr merge 1 -F <dirty> && x=\$(date) → plain segment read, deny" deny \
  "\"\$W\" gh pr merge 1 --squash -F $OVR_DIR/dirty.txt && x=\$(date)" $'fix: thing\n\nRef #6617' ""
# T53f mirrors T53e (#13387 R7-10): the plain merges come first and only the QUOTE-TOKEN copy sees
# them (`GH_REPO="o"/r` blanks to two words on $SCAN_J), and only $SCAN_J's substitution copy sees
# PR 2 (`"$W"` is one token on the quote-token copy). So only the `_N_N > _N_J` half denies it.
OPT_REASON="reason=hidden_merge" \
run_case "T53f GH_REPO=\"o\"/r merge 1 && GH_REPO=\"o\"/r merge 3 && \"\$W\" GH_TOKEN=\$(t) merge 2 → hidden merge, deny" deny \
  "GH_REPO=\"o\"/r gh pr merge 1 && GH_REPO=\"o\"/r gh pr merge 3 && \"\$W\" GH_TOKEN=\$(gh auth token) gh pr merge 2" "fix: thing" "clean body"
# A `$((...))` whose body holds a merge in command position is kept like a `$(...)` one (#13387
# R7-6), so a fake arithmetic merge cannot cancel a real hidden one in the count.
OPT_REASON="reason=hidden_merge" \
run_case "T53g echo \$((gh pr merge 1)); GH_TOKEN=\$(t) gh pr merge 2 → the arithmetic body is kept, hidden merge, deny" deny \
  "echo \$((gh pr merge 1)); GH_TOKEN=\$(gh auth token) gh pr merge 2" "fix: thing" "clean body"
# The copies are built when the CONTINUATION-JOINED text holds `$(` (#13387 R7-7): bash deletes
# `\<newline>` before it reads `$(`, so `$\<NL>(` is a substitution.
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' OPT_EXPECT_REF="5" \
run_case "T50t GH_TOKEN=\$\\<NL>(gh auth token) gh pr merge 5 → the joined text builds the copy, deny" deny \
  $'GH_TOKEN=$\\\n(gh auth token) gh pr merge 5 --squash' "$_PROSE_COMMIT" ""
# The lib's one continuation join (#13387 R8-2, gh_merge_join): a backslash-newline is a
# continuation only when the backslash is itself unescaped and outside a comment. `echo \<NL>gh pr
# merge 1` is `echo gh pr merge 1`, so PR 2 is the one merge; `a\\<NL>` is a literal backslash then
# a separator, so PR 5 merges beside the hidden PR 6; a comment ending in a backslash ends at its
# newline, so the merge on the next line is a merge.
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' OPT_EXPECT_REF="2" \
run_case "T50x echo \\<NL>gh pr merge 1; GH_TOKEN=\$(t) gh pr merge 2 → the joined echo merges nothing, ref 2, deny" deny \
  $'echo \\\ngh pr merge 1; GH_TOKEN=$(gh auth token) gh pr merge 2' "$_PROSE_COMMIT" ""
OPT_REASON="reason=hidden_merge" \
run_case "T50y echo a\\\\<NL>gh pr merge 5; GH_TOKEN=\$(t) gh pr merge 6 → an escaped backslash is no continuation, hidden merge, deny" deny \
  $'echo a\\\\\ngh pr merge 5; GH_TOKEN=$(gh auth token) gh pr merge 6' "$_PROSE_COMMIT" ""
OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' OPT_EXPECT_REF="5" \
run_case "T50z echo x # c\\<NL>gh pr merge 5 → a comment's backslash is no continuation, ref 5, deny" deny \
  $'echo x # c\\\ngh pr merge 5' "$_PROSE_COMMIT" ""
# Argument parsing beside the one terminator (#13387 R7-8): a space follows `merge` in each, so
# these pin the PR read from the argument residue, not the terminator (T50v below does that).
for _t8 in 'gh pr merge 5; echo ok' 'gh pr merge 5&&git pull' '(gh pr merge 5)'; do
  OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' OPT_EXPECT_REF="5" \
  run_case "T50u '$_t8' → argument parsing reads ref 5, deny" deny "$_t8" "$_PROSE_COMMIT" ""
done
# One terminator (#13387 R7-8, R8-3, lib gh_merge_has): `merge` then a space, `;`, `&`, `|`, `)`,
# a redirection (`<`, `>`) or the end. A bare merge followed straight by one opens the gate;
# `merge-x` does not.
for _t8 in 'gh pr merge; echo ok' 'gh pr merge&&git pull' '(gh pr merge)' 'x=$(gh pr merge)' 'gh pr merge>log'; do
  OPT_REASON=$'prose-embedded\na commit message: the sweeper closes #5887' \
  run_case "T50v '$_t8' (bare merge, separator next) → the gate opens, deny" deny "$_t8" "$_PROSE_COMMIT" ""
done
for _t8 in 'gh pr merge-x 5' 'gh pr merge-x; echo ok' 'gh pr merges 5'; do
  OPT_NOTICES=0 \
  run_case "T50w '$_t8' (not a merge) → the gate stays closed, allow" allow "$_t8" "$_PROSE_COMMIT" ""
done

# PR_REF is the first positional argument of the flag walk, wherever it sits: a number after
# flags, after a value-taking flag's value, or quoted. From another branch (feat-x) the old
# right-after-`merge` read fell back to the branch and scanned the wrong PR.
OPT_EXPECT_REF="5" \
run_case "T50d gh pr merge --squash --auto 5 → the ref is 5, not the branch" allow \
  "gh pr merge --squash --auto 5" "fix: thing" "clean body"
OPT_EXPECT_REF="5" \
run_case "T50e gh pr merge -t 'subj' --match-head-commit abc 5 → value-taking flags skipped, ref 5" allow \
  "gh pr merge --squash -t 'fix: subj' --match-head-commit 0123456789abcdef0123456789abcdef01234567 5" "fix: thing" "clean body"
OPT_EXPECT_REF="5" \
run_case "T50f gh pr merge --squash \"5\" (quoted) → the ref is 5" allow \
  "gh pr merge --squash \"5\"" "fix: thing" "clean body"
OPT_EXPECT_REF="https://github.com/acme/repo/pull/5" \
run_case "T50g gh pr merge --squash <url> → the ref is the url" allow \
  "gh pr merge --squash https://github.com/acme/repo/pull/5" "fix: thing" "clean body"
OPT_EXPECT_REF="feat-y" \
run_case "T50h gh pr merge -s feat-y (a branch name) → the ref is feat-y" allow \
  "gh pr merge -s feat-y" "fix: thing" "clean body"
# The segment ends at a substitution close: `5)` is not the PR argument.
OPT_EXPECT_REF="5" \
run_case "T50j out=\$(gh pr merge 5 --squash) → the ref is 5" allow \
  "out=\$(gh pr merge 5 --squash)" "fix: thing" "clean body"
# An unexpanded variable names no PR here: the current branch's PR is scanned, and announced.
OPT_EXPECT_REF="feat-x" OPT_NOTICES=1 OPT_SYSMSG="shell expansion" \
run_case "T50i gh pr merge \"\$PR\" --squash → branch PR scanned, announced" allow \
  "gh pr merge \"\$PR\" --squash" "fix: thing" "clean body"

# Bundled short flags: pflag reads `-sF p` as -s plus -F p, and `-dsFp` as
# -d -s -F p.
OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T41a bundled -sF <p> → scanned, deny" deny \
  "gh pr merge 1 -sF $OVR_DIR/dirty.txt --auto" $'fix: thing\n\nRef #6617' ""
OPT_FT="6617" OPT_REASON="$_BF_ATTR" \
run_case "T41b bundled -dsF<p> (attached) → scanned, deny" deny \
  "gh pr merge 1 -dsF$OVR_DIR/dirty.txt" $'fix: thing\n\nRef #6617' ""
OPT_FT="6617" \
run_case "T41c bundled -sF <clean p> + clean commit → allow" allow \
  "gh pr merge 1 -sF $OVR_DIR/clean.txt" $'fix: thing\n\nRef #6617' ""

# --subject / -t sets the squash commit subject: a third override surface.
OPT_REASON=$'prose-embedded\nthe --subject value: fix: the sweeper closes #5887 later' \
run_case "T42a --subject \"<prose close>\" → deny naming the subject" deny \
  "gh pr merge 1 --squash --subject \"fix: the sweeper closes #5887 later\"" $'fix: thing\n\nclean' ""
OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from the --subject value' \
run_case "T42b -t 'Closes #6617' on follow-through → deny naming the subject" deny \
  "gh pr merge 1 --squash -t 'Closes #6617'" $'fix: thing\n\nclean' ""
OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from the --subject value' \
run_case "T42c bundled -st\"Closes #6617\" → deny naming the subject" deny \
  "gh pr merge 1 -st\"Closes #6617\"" $'fix: thing\n\nclean' ""
OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from the --subject value' \
run_case "T42d --subject=\"Closes #6617\" → deny naming the subject" deny \
  "gh pr merge 1 --squash --subject=\"Closes #6617\"" $'fix: thing\n\nclean' ""
OPT_FT="6617" \
run_case "T42e clean --subject + clean commit → allow" allow \
  "gh pr merge 1 --squash --subject \"fix: thing (Ref #6617)\"" $'fix: thing\n\nRef #6617' ""

# A close keyword in a commit SUBJECT (gh's messageHeadline) is scanned too.
OPT_REASON=$'prose-embedded\na commit message: fix: the sweeper closes #5887 later' \
run_case "T43a prose close in a commit subject (messageHeadline) → deny" deny \
  "gh pr merge 1 --squash" 'fix: the sweeper closes #5887 later' ""
OPT_FT="6617" OPT_REASON=$'follow-through\n#6617 — referenced from a commit message' \
run_case "T43b standalone close as a commit subject on follow-through → deny" deny \
  "gh pr merge 1 --squash" 'Closes #6617' ""

# Only the `gh pr merge` segment carries an override. A chained
# `git commit -F <p>` is a commit message file, and a quoted merge mention
# inside a commit message is text.
OPT_FT="6617" \
run_case "T44a git commit -F <dirty> && gh pr merge: the commit's -F is not an override → allow" allow \
  "git commit -F $OVR_DIR/dirty.txt && gh pr merge 1 --squash" $'fix: thing\n\nRef #6617' ""
OPT_FT="6617" \
run_case "T44b quoted 'gh pr merge -F <dirty>' inside a commit message cannot forge an override → allow" allow \
  "git commit -m \"gh pr merge 1 -F $OVR_DIR/dirty.txt\" && gh pr merge 1 --squash" $'fix: thing\n\nRef #6617' ""

# gh pr view --json commits returns at most 100 commits. A full page is
# indistinguishable from a truncated one, so the hook cannot vouch for it.
mapfile -t _C100 < <(for i in $(seq 1 100); do printf 'chore: step %s\n' "$i"; done)
OPT_PR_COMMITS=("${_C100[@]}") OPT_REASON=$'reason=commit_list_truncated\n100 commits'
run_case "T45a 100 PR commits (gh's cap) → deny commit_list_truncated" deny \
  "gh pr merge 1 --squash" "chore: step 1" ""
OPT_PR_COMMITS=("${_C100[@]:0:99}")
run_case "T45b 99 PR commits → allow" allow \
  "gh pr merge 1 --squash" "chore: step 1" ""

# GitHub's parser is negation-blind (#7516): a commit line pairing a negated
# close-keyword with #N still closes #N. The deny says what clearing it costs.
OPT_FT="6617" OPT_REASON=$'negation-blind\nmessage rewrite\ngit push --force-with-lease' \
run_case "T46a negated close in a commit body, follow-through → deny names the rewrite cost" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nIt does not close #6617' ""
OPT_REASON=$'negation-blind\nmessage rewrite\ngit push --force-with-lease' \
run_case "T46b negated prose close in a commit body → deny names the rewrite cost" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nthe sweeper does not close #5887 yet' ""

# Row-count pin: dropping a spelling row from the T31 matrix turns this red.
TOTAL=$((TOTAL+1))
if [[ "$BF_ROWS" -eq 48 ]]; then
  PASS=$((PASS+1)); echo "PASS: T31 --body-file family row count pinned ($BF_ROWS)"
else
  FAIL=$((FAIL+1)); echo "FAIL: T31 --body-file family row count pinned (got $BF_ROWS, want 48)"
fi

# ---------------------------------------------------------------------------
# Gate scoping.
# ---------------------------------------------------------------------------

# T20 — a CLOSED tracker cannot be closed again by this merge, and the harm the
# gate prevents is already realised. Denying there is a pure false positive that
# wedges a legitimate merge behind the hatch.
OPT_FT="6617" OPT_CLOSED="6617" \
run_case "T20 already-CLOSED follow-through tracker → allow" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nCloses #6617' ""

# T21 — bulk-close PR. An all-or-nothing cap fails open on exactly the shape the
# drain skills produce, which are the PRs most likely to sweep up a tracker.
# Note the lookup iterates LEXICALLY sorted issue numbers (`sort -u` on text),
# not document order — so where the tracker sits in the PR is not what decides
# whether it is reached, and a low cap checks an arbitrary subset.
OPT_FT="6617" \
run_case "T21 bulk close, tracker inside the fan-out bound → deny" deny \
  "gh pr merge 1 --squash" $'drain\n\nCloses #6617\nCloses #1\nCloses #2\nCloses #3' ""

# T22 — past the bound the gate genuinely cannot vouch for the remainder. That
# is a fail-open, so it must SAY so rather than allowing in silence. 21 refs, of
# which 6617 sorts 18th lexically (1,10,11,…,19,2,20,3,4,5,6,6617,…), putting it
# outside the cap of 10.
OPT_FT="6617" OPT_NOTICES=1 \
run_case "T22 tracker beyond the fan-out bound → allow, but announced" allow \
  "gh pr merge 1 --squash" "$(printf 'drain\n\n'; for i in $(seq 1 20); do printf 'Closes #%s\n' "$i"; done; printf 'Closes #6617\n')" ""

# ---------------------------------------------------------------------------
# Degraded arms (AC11). Fail-open for the merge DECISION, loud for DIAGNOSIS —
# except the PR commit-list read (#13373), which fails CLOSED: those commit
# bodies are what the merge queue lands on main.
# ---------------------------------------------------------------------------

# T14 — gh unreachable (auth expired / offline / GitHub 5xx). The PR's commit
# list is the surface the merge queue lands on main; a merge whose commit
# bodies this hook cannot read is one it cannot clear (#13373: fail-closed).
OPT_MODE="ghfail" OPT_REASON="reason=commit_bodies_unreadable" \
run_case "T14 gh failure → deny (commit bodies unreadable)" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nnothing to see' ""

# Guard 2 row 5: an empty or missing `commits` array denies.
OPT_MODE="nocommits" OPT_REASON="reason=commit_bodies_unreadable" \
run_case "T14b PR reports zero commits → deny" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nnothing to see' ""
OPT_MODE="commitsmissing" OPT_REASON="reason=commit_bodies_unreadable" \
run_case "T14c PR response lacks the commits key → deny" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nnothing to see' ""

# T15a — merge issued from a SUBDIRECTORY. The scanner must still resolve (via
# the repo toplevel, not the payload cwd), so the deny still fires.
OPT_SUBDIR=1 \
run_case "T15a merge from subdirectory still finds scanner → deny" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nsweeper closes #5887' ""

# T15b — scanner genuinely absent.
OPT_NOSCANNER=1 OPT_NOTICES=1 \
run_case "T15b scanner unresolvable → allow + one notice" allow \
  "gh pr merge 1 --squash" $'fix: thing\n\nsweeper closes #5887' ""

# T16 — no PR exists for the ref. gh pr merge would fail on it anyway; the
# hook cannot read the commit list, so it denies rather than guess.
OPT_MODE="nopr" OPT_REASON="reason=commit_bodies_unreadable" \
run_case "T16 no PR for the ref → deny (commit bodies unreadable)" deny \
  "gh pr merge 1 --squash" $'fix: thing\n\nnothing to see' ""

# T51 (#13387 R5-3, R6-7): the anchor lib missing. A copy of the hook runs from a work tree (git repo
# on a feature branch, argv-dispatching gh stub on PATH) whose lib/ lacks gh-merge-anchor.sh: it
# must exit 0 without a verdict, AND say so where someone looks — a `systemMessage` on stdout
# (stderr is discarded on exit 0) naming the remedy, and a `degraded` incident row that carries no
# command text. The control is the same tree WITH the lib: the commit carries a prose close, so a
# working hook DENIES there (a control that only checks for "no notice" passes on a dead hook).
_lh_run() { # <tree> <command> -> rc, systemMessage, decision, degraded rule_ids, degraded command_snippets (\037-separated)
  local t="$1" rc=0 out
  [[ "$t" == /* && -d "$t" ]] || return 1   # never rm -rf "/inc" from an empty tree argument
  rm -rf "$t/inc"; mkdir -p "$t/inc"
  out=$(make_input "$2" "$t" \
    | PATH="$t/.binstub:$PATH" INCIDENTS_REPO_ROOT="$t/inc" bash "$t/.claude/hooks/pre-merge-auto-close-scan.sh" 2>/dev/null) || rc=$?
  printf '%s\037%s\037%s\037%s\037%s\n' "$rc" \
    "$(jq -r '.systemMessage // ""' <<<"$out" 2>/dev/null || true)" \
    "$(jq -r '.hookSpecificOutput.permissionDecision // ""' <<<"$out" 2>/dev/null || true)" \
    "$(jq -r 'select(.event_type == "degraded") | .rule_id' "$t/inc/.claude/.rule-incidents.jsonl" 2>/dev/null | paste -sd, - || true)" \
    "$(jq -r 'select(.event_type == "degraded") | .command_snippet' "$t/inc/.claude/.rule-incidents.jsonl" 2>/dev/null | paste -sd, - || true)"
}
_lh=$(make_work_dir $'fix: thing\n\nthe sweeper closes #5887 later' ""); _TMP_ARTIFACTS+=("$_lh")
mkdir -p "$_lh/.claude/hooks/lib"
cp "$HOOK" "$_lh/.claude/hooks/"
cp "$SCRIPT_DIR"/lib/*.sh "$_lh/.claude/hooks/lib/"
_LH_MSG="gh-merge-anchor lib missing or sourced before lib/incidents.sh"
TOTAL=$((TOTAL+1))
IFS=$'\037' read -r _rc _msg _dec _inc _snip < <(_lh_run "$_lh" "gh pr merge 5 --squash")
if [[ "$_rc" == 0 && "$_dec" == deny && "$_msg" != *"$_LH_MSG"* ]]; then
  PASS=$((PASS+1)); echo "PASS: T51a control — the copied tree WITH the lib scans (deny), no anchor notice"
else
  FAIL=$((FAIL+1)); echo "FAIL: T51a control — rc=$_rc decision='$_dec' msg='$_msg'"
fi
rm -f "$_lh/.claude/hooks/lib/gh-merge-anchor.sh"
TOTAL=$((TOTAL+1))
IFS=$'\037' read -r _rc _msg _dec _inc _snip < <(_lh_run "$_lh" "gh pr merge 5 --squash")
if [[ "$_rc" == 0 && "$_msg" == "[pre-merge-auto-close-scan] $_LH_MSG"* && "$_msg" == *"guards did NOT run"* \
      && "$_msg" == *"restore"*"from main"* && "$_msg" == *"do not merge until the hook runs"* && -z "$_dec" \
      && "$_inc" == "pre-merge-auto-close-scan" && -z "$_snip" ]]; then
  PASS=$((PASS+1)); echo "PASS: T51b lib hidden → exit 0, bracketed systemMessage with the remedy + degraded row (no command), no verdict"
else
  FAIL=$((FAIL+1)); echo "FAIL: T51b lib hidden — rc=$_rc msg='$_msg' decision='$_dec' degraded='$_inc' snippet='$_snip'"
fi
# A command that names no merge is not this hook's business: no stand-down notice, no row.
TOTAL=$((TOTAL+1))
IFS=$'\037' read -r _rc _msg _dec _inc _snip < <(_lh_run "$_lh" "git status --short")
if [[ "$_rc" == 0 && -z "$_msg" && -z "$_dec" && -z "$_inc" ]]; then
  PASS=$((PASS+1)); echo "PASS: T51c lib hidden, non-merge command → silent exit 0"
else
  FAIL=$((FAIL+1)); echo "FAIL: T51c lib hidden, non-merge command — rc=$_rc msg='$_msg' decision='$_dec' degraded='$_inc'"
fi
# Source order wrong: the anchor lib sourced BEFORE lib/incidents.sh bakes the unprovisioned rtk
# default into _MERGE_PREFIX, so gh_merge_anchor_ready <the provisioned atom> exits 1. The right
# order is the control (exit 0).
TOTAL=$((TOTAL+1))
_so_bad=0; _so_good=0
( unset SOLEUR_RTK_RE; source "$SCRIPT_DIR/lib/gh-merge-anchor.sh"; source "$SCRIPT_DIR/lib/incidents.sh" 2>/dev/null
  gh_merge_anchor_ready "$SOLEUR_RTK_RE" ) || _so_bad=$?
( source "$SCRIPT_DIR/lib/incidents.sh" 2>/dev/null; source "$SCRIPT_DIR/lib/gh-merge-anchor.sh"
  gh_merge_anchor_ready "$SOLEUR_RTK_RE" ) || _so_good=$?
if [[ "$_so_bad" == 1 && "$_so_good" == 0 ]]; then
  PASS=$((PASS+1)); echo "PASS: T51d anchor lib sourced before incidents.sh → gh_merge_anchor_ready exits 1 (right order: 0)"
else
  FAIL=$((FAIL+1)); echo "FAIL: T51d source order — wrong order rc=$_so_bad (want 1), right order rc=$_so_good (want 0)"
fi
# hook_stand_down (lib/incidents.sh) when jq cannot run (no PATH at all once the lib is loaded):
# the printf fallback still prints a parseable systemMessage with the bracketed prefix, so the
# stand-down is never silent.
TOTAL=$((TOTAL+1))
_sd_out=$( source "$SCRIPT_DIR/lib/incidents.sh" 2>/dev/null
  PATH="/nonexistent-c6"
  INCIDENTS_REPO_ROOT="$_lh/inc" hook_stand_down pre-merge-auto-close-scan pre-merge-auto-close-scan "x lib missing" "restore it from main" 2>/dev/null ) || true
_sd_msg=$(jq -r '.systemMessage // ""' <<<"$_sd_out" 2>/dev/null || true)
if [[ "$_sd_msg" == "[pre-merge-auto-close-scan] "*"guards did NOT run"* ]]; then
  PASS=$((PASS+1)); echo "PASS: T51e hook_stand_down with no jq → printf fallback systemMessage"
else
  FAIL=$((FAIL+1)); echo "FAIL: T51e hook_stand_down jq fallback — out='$_sd_out'"
fi
# gh_merge_anchor_ready also requires each of the lib's functions and its terminator (#13387 R7-10,
# R8-4): with the fragments in place and the right source order (T51d's control), removing any one
# fails the check. A missing gh_merge_subst_copy would leave the substitution copies empty, so the
# hidden-merge deny would go dark with no stand-down.
for _rdy in "unset -f gh_merge_count" "unset -f gh_merge_has" "unset -f gh_merge_subst_copy" \
            "unset -f gh_merge_join" "unset _MERGE_END"; do
  TOTAL=$((TOTAL+1))
  _rdy_rc=0
  ( source "$SCRIPT_DIR/lib/incidents.sh" 2>/dev/null; source "$SCRIPT_DIR/lib/gh-merge-anchor.sh"
    $_rdy; gh_merge_anchor_ready "$SOLEUR_RTK_RE" ) || _rdy_rc=$?
  if [[ "$_rdy_rc" == 1 && "$_so_good" == 0 ]]; then
    PASS=$((PASS+1)); echo "PASS: T51f gh_merge_anchor_ready exits 1 after $_rdy"
  else
    FAIL=$((FAIL+1)); echo "FAIL: T51f ready check after $_rdy — rc=$_rdy_rc (want 1; control $_so_good)"
  fi
done
# The anchor lib missing AND lib/incidents.sh out of date (no hook_stand_down): the hook still
# prints a systemMessage, naming the lib (#13387 R7-9, R8-4: missing or out of date, it cannot tell).
perl -0pi -e 's/^hook_stand_down\(\)/hook_stand_down_gone()/m' "$_lh/.claude/hooks/lib/incidents.sh"
TOTAL=$((TOTAL+1))
IFS=$'\037' read -r _rc _msg _dec _inc _snip < <(_lh_run "$_lh" "gh pr merge 5 --squash")
if [[ "$_rc" == 0 && "$_msg" == "[pre-merge-auto-close-scan] "*"lib/incidents.sh missing or lacks hook_stand_down"* \
      && "$_msg" == *"guards did NOT run"* && -z "$_dec" ]]; then
  PASS=$((PASS+1)); echo "PASS: T51g lib hidden + incidents.sh lacks hook_stand_down → printf systemMessage names it"
else
  FAIL=$((FAIL+1)); echo "FAIL: T51g out-of-date incidents.sh — rc=$_rc msg='$_msg' decision='$_dec'"
fi

# The early stand-downs (#13387 R7-9, R8-4): lib/hook-input.sh absent, and no jq on PATH. Each
# merge gets a `[pre-merge-auto-close-scan]` systemMessage naming the problem and no verdict; a
# command that names no merge stays silent; and so does a payload whose CWD names `merge` while
# its command does not, because the `merge` test reads only the command (jq where it runs, the
# `"command":"…"` field otherwise), never cwd or the transcript path.
_sd_run() { # <tree> <command> <cwd> <PATH> -> rc, systemMessage, decision, degraded rule_ids (\037-separated)
  local t="$1" rc=0 out
  [[ "$t" == /* && -d "$t" ]] || return 1   # never rm -rf "/inc" from an empty tree argument
  rm -rf "$t/inc"; mkdir -p "$t/inc"
  out=$(make_input "$2" "$3" \
    | PATH="$4" INCIDENTS_REPO_ROOT="$t/inc" "$_BASH" "$t/.claude/hooks/pre-merge-auto-close-scan.sh" 2>/dev/null) || rc=$?
  printf '%s\037%s\037%s\037%s\n' "$rc" \
    "$(jq -r '.systemMessage // ""' <<<"$out" 2>/dev/null || true)" \
    "$(jq -r '.hookSpecificOutput.permissionDecision // ""' <<<"$out" 2>/dev/null || true)" \
    "$(jq -r 'select(.event_type == "degraded") | .rule_id' "$t/inc/.claude/.rule-incidents.jsonl" 2>/dev/null | paste -sd, - || true)"
}
_BASH=$(command -v bash)
_sd=$(make_work_dir $'fix: thing\n\nthe sweeper closes #5887 later' ""); _TMP_ARTIFACTS+=("$_sd")
mkdir -p "$_sd/.claude/hooks/lib" "$_sd/merge-wt"
cp "$HOOK" "$_sd/.claude/hooks/"
cp "$SCRIPT_DIR"/lib/*.sh "$_sd/.claude/hooks/lib/"
rm -f "$_sd/.claude/hooks/lib/hook-input.sh"
# No jq: a PATH of links to the tools the stand-down path uses, jq left out.
_nojq="$_sd/nojq-bin"; mkdir -p "$_nojq"
for _tool in bash cat dirname basename perl grep sed tr date mkdir mktemp rm wc head tail cut paste awk flock env git sort; do
  _tp=$(command -v "$_tool" 2>/dev/null) && ln -sf "$_tp" "$_nojq/$_tool"
done
for _row in "hook-input|lib/hook-input.sh helper missing|$_sd/.binstub:$PATH" \
            "no-jq|jq unavailable, merge NOT scanned|$_nojq"; do
  IFS='|' read -r _what _want _path <<<"$_row"
  TOTAL=$((TOTAL+1))
  IFS=$'\037' read -r _rc _msg _dec _inc < <(_sd_run "$_sd" "gh pr merge 5 --squash" "$_sd" "$_path")
  if [[ "$_rc" == 0 && "$_msg" == "[pre-merge-auto-close-scan] $_want"* && "$_msg" == *"guards did NOT run"* && -z "$_dec" ]]; then
    PASS=$((PASS+1)); echo "PASS: T51h $_what: a merge → systemMessage names '$_want', no verdict"
  else
    FAIL=$((FAIL+1)); echo "FAIL: T51h $_what: a merge — rc=$_rc msg='$_msg' decision='$_dec'"
  fi
  TOTAL=$((TOTAL+1))
  IFS=$'\037' read -r _rc _msg _dec _inc < <(_sd_run "$_sd" "git status --short" "$_sd" "$_path")
  if [[ "$_rc" == 0 && -z "$_msg" && -z "$_dec" && -z "$_inc" ]]; then
    PASS=$((PASS+1)); echo "PASS: T51i $_what: a non-merge command → silent exit 0"
  else
    FAIL=$((FAIL+1)); echo "FAIL: T51i $_what: a non-merge command — rc=$_rc msg='$_msg' decision='$_dec' degraded='$_inc'"
  fi
  TOTAL=$((TOTAL+1))
  IFS=$'\037' read -r _rc _msg _dec _inc < <(_sd_run "$_sd" "git status --short" "$_sd/merge-wt" "$_path")
  if [[ "$_rc" == 0 && -z "$_msg" && -z "$_dec" && -z "$_inc" ]]; then
    PASS=$((PASS+1)); echo "PASS: T51j $_what: cwd names merge, the command does not → silent exit 0"
  else
    FAIL=$((FAIL+1)); echo "FAIL: T51j $_what: cwd names merge — rc=$_rc msg='$_msg' decision='$_dec' degraded='$_inc'"
  fi
done
# The hook-input path has jq, so its stand-down also writes the `degraded` row.
TOTAL=$((TOTAL+1))
IFS=$'\037' read -r _rc _msg _dec _inc < <(_sd_run "$_sd" "gh pr merge 5 --squash" "$_sd" "$_sd/.binstub:$PATH")
if [[ "$_inc" == "pre-merge-auto-close-scan" ]]; then
  PASS=$((PASS+1)); echo "PASS: T51k hook-input missing: a merge writes the degraded row"
else
  FAIL=$((FAIL+1)); echo "FAIL: T51k hook-input missing: degraded='$_inc'"
fi

# The substitution copies are built only when the continuation-joined text holds `$(` (#13387
# R6-8, R7-7): a perl shim on PATH logs each run that carries _GH_SUBST_MERGE_RE (only
# gh_merge_subst_copy sets it). A plain merge builds no copy; the `$(` and `$\<NL>(` controls do.
_ps=$(make_work_dir "fix: thing" "clean body"); _TMP_ARTIFACTS+=("$_ps")
printf '#!/bin/sh\n[ -n "${_GH_SUBST_MERGE_RE+x}" ] && echo subst >> "%s/perl.log"\n[ -n "${_GH_JOIN_REPL+x}" ] && echo join >> "%s/perl.log"\nexec "%s" "$@"\n' \
  "$_ps" "$_ps" "$(command -v perl)" > "$_ps/.binstub/perl"
chmod +x "$_ps/.binstub/perl"
_ps_run() { # <command> [<logged word>] -> built | none
  rm -f "$_ps/perl.log"
  make_input "$1" "$_ps" | PATH="$_ps/.binstub:$PATH" bash "$HOOK" >/dev/null 2>&1 || true
  if grep -qx "${2:-subst}" "$_ps/perl.log" 2>/dev/null; then echo built; else echo none; fi
}
for _row in "none|gh pr merge 5 --squash" "none|gh pr merge 5 --squash && echo \"\$(date)\"" \
            "built|GH_TOKEN=\$(gh auth token) gh pr merge 5" $'built|GH_TOKEN=$\\\n(gh auth token) gh pr merge 5'; do
  TOTAL=$((TOTAL+1))
  _got=$(_ps_run "${_row#*|}")
  if [[ "$_got" == "${_row%%|*}" ]]; then
    PASS=$((PASS+1)); echo "PASS: T54 '${_row#*|}' → substitution copy ${_got}"
  else
    FAIL=$((FAIL+1)); echo "FAIL: T54 '${_row#*|}' → substitution copy ${_got}, want ${_row%%|*}"
  fi
done
# The lib's continuation join (#13387 R8-2) runs its perl only for a command holding a
# backslash-newline: the shim logs each run carrying _GH_JOIN_REPL (only gh_merge_join sets it).
for _row in "none|gh pr merge 5 --squash" $'built|gh pr merge 5 \\\n  --squash'; do
  TOTAL=$((TOTAL+1))
  _got=$(_ps_run "${_row#*|}" join)
  if [[ "$_got" == "${_row%%|*}" ]]; then
    PASS=$((PASS+1)); echo "PASS: T54j '${_row#*|}' → continuation join ${_got}"
  else
    FAIL=$((FAIL+1)); echo "FAIL: T54j '${_row#*|}' → continuation join ${_got}, want ${_row%%|*}"
  fi
done

# ---------------------------------------------------------------------------
# Static assertions on the hook SOURCE.
#
# Comment lines are stripped first. A raw grep over the whole file matches the
# hook's own explanatory comments — which name both forbidden constructs
# precisely BECAUSE the code must not use them — so an unstripped assertion
# false-FAILs on a correct file and would be "fixed" by deleting the
# documentation. Anchor on code, never on prose (`cq-assert-anchor-not-bare-token`).
# ---------------------------------------------------------------------------

HOOK_CODE="$(grep -vE '^[[:space:]]*#' "$HOOK")" || true

# Keyword-set parity. The hook DELEGATES matching to the canonical scanner
# (RAW = scanner output), but its DIRECTIVE filter and its label-arm extraction
# each re-spell the close-keyword alternation. If the scanner's keyword set is
# ever widened (GitHub adds a keyword) and these copies are not, the two arms
# fail in OPPOSITE directions — the prose arm denies legitimate merges (loud),
# and the label arm silently stops protecting trackers for the new keyword.
#
# EXTRACT the alternation from all three sites and assert STRING EQUALITY — a
# count of a fixed closer misses a keyword inserted MID-alternation
# (`close[sd]?|complete[sd]?|fix…`), which is real drift the count cannot see.
# The alternation is `(close[sd]?…resolve[sd]?)` closed by a space class: the
# scanner and DIRECTIVE close with `)[[:space:]]`, the awk extraction with
# `)[ \t]`. Each of those closers occurs exactly once per line, so a greedy
# `(close[sd]?.*)<closer>` capture stops at the group closer (the `)` inside
# `fix(es|ed)?` is followed by `?`, never a space class). `|| true` on every
# grep: a no-match must yield "" and a clean FAIL, never abort the suite — a
# bare `x=$(grep …)` that fails aborts under `set -e`.
extract_between() {   # <file> <closer-ere> -> alternation text, or ""
  grep -oE "\(close\[sd\]\?.*\)$2" "$1" 2>/dev/null | head -1 \
    | sed -E "s/^\(//; s/\)${2}.*$//" || true
}
TOTAL=$((TOTAL+1))
hook_tmp=$(mktemp); printf '%s\n' "$HOOK_CODE" > "$hook_tmp"
# The scanner states its keyword set once, as the single-quoted `KW='…'` literal.
canon_kw=$(sed -n "s/^KW='\(.*\)'\$/\1/p" "$SCANNER" | head -1)
hook_kw1=$(extract_between "$hook_tmp" '\[\[:space:\]\]')   # DIRECTIVE copy
hook_kw2=$(extract_between "$hook_tmp" '\[ \\t\]')          # awk extraction copy
rm -f "$hook_tmp"
if [[ -n "$canon_kw" && -n "$hook_kw1" && -n "$hook_kw2" \
      && "$canon_kw" == "$hook_kw1" && "$canon_kw" == "$hook_kw2" ]]; then
  PASS=$((PASS+1)); echo "PASS: keyword-set parity (scanner == DIRECTIVE == extraction: '$canon_kw')"
else
  FAIL=$((FAIL+1))
  echo "FAIL: keyword-set parity — the close-keyword alternation drifted across the three copies:"
  echo "      scanner:    '$canon_kw'"
  echo "      DIRECTIVE:  '$hook_kw1'"
  echo "      extraction: '$hook_kw2'"
  echo "      Keep all three byte-identical; if GitHub added a keyword, update all three together."
fi

static_case() {   # <name> <expected-count> <extended-regex>
  local name="$1" expect="$2" pattern="$3" n
  TOTAL=$((TOTAL+1))
  n="$(printf '%s\n' "$HOOK_CODE" | grep -cE "$pattern" || true)"
  if [[ "$n" == "$expect" ]]; then
    PASS=$((PASS+1)); echo "PASS: $name ($n)"
  else
    FAIL=$((FAIL+1)); echo "FAIL: $name — expected $expect match(es), got $n"
  fi
}

# AC10 — gh must resolve the repo from the working directory. Hand-building the
# slug (by any means: --repo, GH_REPO, or parsing remote.origin.url) is what made
# the PR-body arm dead code. Genuine before/after discriminator: `--repo` returns
# 1 against main. The GH_REPO / remote.origin.url alternatives are guarded here
# statically AND behaviorally — the gh stub validates GH_REPO too, so a slug
# reintroduced via that channel also fails T1/T18 (body/title not fetched).
static_case "AC10 no --repo or hand-built slug in hook code" 0 'remote get-url origin|remote\.origin\.url|--repo|GH_REPO='

# AC8 — label lookup must stay per-issue. `gh issue list` paginates at 30 by
# default and a full page is indistinguishable from a truncated one, which would
# silently exempt the oldest trackers.
#
# NOTE: this returns 0 against main too, so it is a guard against INTRODUCING
# the truncating call, not evidence the label gate works. AC2/AC3 (T3/T4) carry
# that. Stated explicitly because an assertion that passes before and after
# reads as state-change proof and is not — the exact vacuity class this suite
# exists to eliminate.
static_case "AC8 no paginated gh issue list in hook code" 0 'gh issue list'

echo ""
echo "=== $PASS/$TOTAL passed, $FAIL failed ==="
[[ "$FAIL" -eq 0 ]]
