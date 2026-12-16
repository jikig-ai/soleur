#!/usr/bin/env bash
# completion-floor.test.sh — basic contract tests
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERIFIER="${SCRIPT_DIR}/completion-floor.sh"

pass=0; fail=0; total=0
run() { "$@"; }
assert_exit() {
  local expected="$1"; shift
  total=$((total+1))
  "$@" >/dev/null 2>&1
  local rc=$?
  if [[ "$rc" -eq "$expected" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: expected exit $expected got $rc for: $*"; fi
}

# unknown phase -> exit 2
assert_exit 2 "$VERIFIER" --phase bogus

# missing --phase -> exit 2
assert_exit 2 "$VERIFIER"

# --- review: no-open-code-review-issues is scoped to THIS PR ---------------
# A stub gh on PATH: `pr view` prints FLOOR_PR (or fails when unset), with
# gh 2.106's hint on stderr; `issue list` applies the --jq filter to a fixed
# issue set, so the real jq expression the verifier builds is what runs.
# The shared builder (plugins/soleur/AGENTS.md): sourcing arms the git-location
# tripwire, and git_fixture_env sweeps GIT_*, sets a ceiling and pins identity.
# shellcheck source=../test/lib/git-fixture-env.sh
source "${SCRIPT_DIR}/../test/lib/git-fixture-env.sh" || { echo "FATAL: could not source git-fixture-env.sh" >&2; exit 2; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/repo"
cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf 'hint: use `gh event listen` instead of polling\n' >&2
case "$1 $2" in
  "pr view") [[ -n "${FLOOR_PR:-}" ]] || exit 1; printf '%s\n' "$FLOOR_PR" ;;
  "issue list")
    [[ -n "${FLOOR_LIST_FAIL:-}" ]] && exit 1
    # Answer only the call shape the verifier must make: open, code-review,
    # labels read, and a limit of at least 1000 (gh's default 30 truncates).
    a=" $* "; [[ "$a" == *" --label code-review "* && "$a" == *" --state open "* \
      && "$a" =~ \ -L\ ([0-9]+)\  && "${BASH_REMATCH[1]}" -ge 1000 && "$a" == *",labels"* ]] || exit 3
    jq_expr=""; while [[ $# -gt 0 ]]; do [[ "$1" == "--jq" ]] && jq_expr="$2"; shift; done
    # No --jq: one line per issue, as gh's table output prints them.
    printf '%s' "${FLOOR_ISSUES:-[]}" | jq -r "${jq_expr:-.[] | .number}" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$T/bin/gh"
( git_fixture_env "$T/repo" && git -C "$T/repo" init -q -b main \
  && git -C "$T/repo" commit -q --allow-empty -m "chore: base" \
  && git -C "$T/repo" update-ref refs/remotes/origin/main HEAD \
  && git -C "$T/repo" remote add origin "https://example.invalid/org/repo.git" \
  && git -C "$T/repo" checkout -q -b feat-review \
  && git -C "$T/repo" commit -q --allow-empty -m "x" -m "Reviewed-Coverage: full" ) >/dev/null 2>&1 \
  || { echo "FATAL: fixture repo setup failed" >&2; exit 2; }
floor_review() { ( git_fixture_env "$T/repo" >/dev/null 2>&1 && PATH="$T/bin:$PATH" "$VERIFIER" --phase review --root "$T/repo" 2>/dev/null ); }
assert_review() { # <label> <want: pass|missing> ; env carries the case
  total=$((total+1))
  local out; out="$(floor_review)"
  local got=pass; [[ "$out" == *"no-open-code-review-issues"* ]] && got=missing
  if [[ "$got" == "$2" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: want $2, got: $out"; fi
}
# Helper self-test: drive each verdict helper once to a known pass and once to
# a known fail (floor_review stubbed, so this does not depend on the SUT), then
# unwind. A helper that can no longer conclude either way is a FATAL by
# printf + exit, never through the helpers under test.
_st_p=$pass; _st_f=$fail; _st_t=$total
# assert_exit is probed above and below its expectation (0 vs 1, 2 vs 0), so
# a weakened comparison (-le, -ge) cannot pass the self-test.
assert_exit 0 true >/dev/null; assert_exit 0 false >/dev/null; assert_exit 2 true >/dev/null
_st_real="$(declare -f floor_review)"
floor_review() { printf 'SOLEUR_FLOOR_GATE phase=review status=fail missing=no-open-code-review-issues\n'; }
assert_review "self-test hit" missing >/dev/null; assert_review "self-test miss" pass >/dev/null
eval "$_st_real"
if [[ "$pass" -ne $((_st_p + 2)) || "$fail" -ne $((_st_f + 3)) ]]; then
  printf '[FATAL] helper self-test: verdict helpers cannot conclude (pass +%d, fail +%d; want +2/+3)\n' "$((pass - _st_p))" "$((fail - _st_f))" >&2
  exit 1
fi
pass=$_st_p; fail=$_st_f; total=$_st_t
UNREL='[{"number":1,"body":"Ref #131120"},{"number":2,"body":"PR #999"},{"number":3,"body":null}]'
FLOOR_PR=13112 FLOOR_ISSUES="$UNREL" assert_review "unrelated open code-review issues do not block" pass
FLOOR_PR=13112 FLOOR_ISSUES='[{"number":4,"body":"Ref #13112"}]' assert_review "an issue citing this PR blocks" missing
FLOOR_PR=13112 FLOOR_ISSUES='[{"number":5,"body":"from PR #13112."}]' assert_review "a cite followed by punctuation blocks" missing
FLOOR_PR=13112 FLOOR_ISSUES='[{"number":9,"body":"See https://github.com/o/r/pull/13112 review"}]' assert_review "a /pull/N URL cite blocks" missing
FLOOR_PR=13112 FLOOR_ISSUES='[{"number":10,"body":"https://github.com/o/r/pull/131120"}]' assert_review "a longer /pull/ number does not block" pass
FLOOR_PR=13112 FLOOR_ISSUES='[{"number":11,"body":"Ref #113112 and https://github.com/o/r/pull/113112"}]' assert_review "a number ending in the PR number does not block" pass
FLOOR_PR=13112 FLOOR_ISSUES='[{"number":12,"body":"PR #999 bumps build 13112; see https://example.com/v/13112"}]' assert_review "a bare PR number not after # or /pull/ does not block" pass
FLOOR_PR='' FLOOR_ISSUES='[]' assert_review "an unresolvable PR fails closed" missing
FLOOR_PR=13112 FLOOR_LIST_FAIL=1 assert_review "a failed issue read fails closed" missing
FLOOR_PR=13112 FLOOR_ISSUES='[{"number":6,"body":"**Source:** PR #13112 review","labels":[{"name":"code-review"},{"name":"deferred-scope-out"}]},{"number":7,"body":"Ref #13112","labels":[{"name":"synthetic-test"}]}]' \
  assert_review "scope-out and synthetic-test issues citing this PR do not block" pass
FLOOR_PR=13112 FLOOR_ISSUES='[{"number":8,"body":"Ref #13112","labels":[{"name":"code-review"},{"name":"type/security"}]}]' \
  assert_review "a labelled (non-scope-out) issue citing this PR blocks" missing
FLOOR_PR=13112 FLOOR_ISSUES="$(jq -cn '[range(1000) | {number: ., body: "x"}]')" \
  assert_review "a full 1000-issue page fails closed" missing
# --- ship: pr-merged resolves the right PR from a DETACHED checkout (#13384) ---
# Ship's close-out runs from a detached origin/main worktree, where
# `git branch --show-current` prints nothing and `gh pr list --head ""` matches
# no PR. Precedence: --pr > EXTRA_PR > gh pr list --head <--branch | branch>.
# Detached with none of them is a named failure, never an empty --head query.
mkdir -p "$T/sbin" "$T/srepo"
cat >"$T/sbin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FLOOR_GH_LOG:?}"
case "$1 $2" in
  "pr list")
    # Answer only the exact call shape: --head <non-empty> --state all.
    a=" $* "; [[ "$a" =~ \ --head\ ([^ ]+)\  && "$a" == *" --state all "* ]] || exit 3
    [[ "${BASH_REMATCH[1]}" == "${FLOOR_HEAD_BRANCH:-}" ]] && printf '%s\n' "${FLOOR_HEAD_PR:-}" || printf 'null\n' ;;
  "pr view")
    [[ "$4" == "--json" && "$5" == "state" ]] || exit 3
    [[ "$3" == "${FLOOR_MERGED_PR:-}" ]] && printf 'MERGED\n' || printf 'OPEN\n' ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$T/sbin/gh"
# The fixture names a remote (never contacted: the gh stub answers) so the
# verifier takes the PR path; a zero-remote repo is ship's local-merge path.
( git_fixture_env "$T/srepo" && git -C "$T/srepo" init -q -b feat-x \
  && git -C "$T/srepo" commit -q --allow-empty -m "x" \
  && git -C "$T/srepo" remote add origin "$T/no-such-remote.git" ) >/dev/null 2>&1 \
  || { echo "FATAL: ship fixture repo setup failed" >&2; exit 2; }
floor_ship() { # <detached: 0|1> [verifier args...] ; prints "<rc>|<stdout>|<stderr>"
  local det="$1"; shift
  ( git_fixture_env "$T/srepo" >/dev/null 2>&1 || exit 2
    if [[ "$det" == 1 ]]; then git -C "$T/srepo" checkout -q --detach 2>/dev/null; else git -C "$T/srepo" checkout -q feat-x 2>/dev/null; fi
    out="$(PATH="$T/sbin:$PATH" FLOOR_GH_LOG="$T/gh.log" "$VERIFIER" --phase ship --root "$T/srepo" "$@" 2>"$T/err")"; rc=$?
    printf '%s|%s|%s' "$rc" "$out" "$(cat "$T/err")" )
}
assert_ship() { # <label> <want-rc> <want-substring-in-stdout+stderr> <detached> [args...]
  local label="$1" want_rc="$2" want="$3"; shift 3
  total=$((total+1))
  : > "$T/gh.log"
  local got; got="$(floor_ship "$@")"
  if [[ "${got%%|*}" == "$want_rc" && "$got" == *"$want"* ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $label: want rc=$want_rc and '$want', got: $got"; fi
}
FLOOR_MERGED_PR=777 assert_ship "detached + --pr <merged> passes" 0 "status=pass" 1 --pr 777
FLOOR_MERGED_PR=777 EXTRA_PR=777 assert_ship "detached + EXTRA_PR fallback still passes" 0 "status=pass" 1
FLOOR_MERGED_PR=777 EXTRA_PR=888 assert_ship "--pr takes precedence over EXTRA_PR" 0 "status=pass" 1 --pr 777
FLOOR_MERGED_PR=777 assert_ship "--pr <not merged> fails pr-merged" 1 "missing=pr-merged" 1 --pr 888
FLOOR_MERGED_PR=777 FLOOR_HEAD_BRANCH=feat-x FLOOR_HEAD_PR=777 \
  assert_ship "detached + --branch resolves the PR by head" 0 "status=pass" 1 --branch feat-x
FLOOR_MERGED_PR=777 FLOOR_HEAD_BRANCH=feat-x FLOOR_HEAD_PR=777 \
  assert_ship "attached checkout still resolves by its own branch" 0 "status=pass" 0
FLOOR_MERGED_PR=777 FLOOR_HEAD_BRANCH=feat-x FLOOR_HEAD_PR=777 \
  assert_ship "detached with neither --pr nor --branch names the reason" 1 "reason=detached-head-no-pr-or-branch" 1
# ...and never queries gh with an empty --head (the #13384 symptom).
total=$((total+1))
if grep -qE -- '--head( |$)( |$)|--head $' "$T/gh.log" 2>/dev/null || grep -q 'pr list' "$T/gh.log" 2>/dev/null; then
  fail=$((fail+1)); echo "FAIL: detached-without-flags queried gh pr list: $(cat "$T/gh.log")"
else pass=$((pass+1)); fi
assert_ship "a non-numeric --pr is a usage error" 2 "missing=usage" 1 --pr abc
assert_ship "a --branch that looks like a flag (-x) is a usage error" 2 "missing=usage" 0 --branch -x
# An attached checkout with a DIFFERENT --branch: the flag names the run, not the checked-out branch.
FLOOR_MERGED_PR=777 FLOOR_HEAD_BRANCH=feat-y FLOOR_HEAD_PR=777 \
  assert_ship "attached checkout + a different --branch resolves by --branch" 0 "status=pass" 0 --branch feat-y
FLOOR_MERGED_PR=777 FLOOR_HEAD_BRANCH=feat-x FLOOR_HEAD_PR=777 \
  assert_ship "attached checkout + a different --branch never falls back to the checked-out branch" 1 "missing=pr-merged" 0 --branch feat-y

# --- ship close-out: the branch resolution block refuses a detached HEAD it cannot name ---
# The block is extracted from the render spec and RUN (AC-5), so a doc edit that weakens it
# reds here. On a detached HEAD `git rev-parse --abbrev-ref HEAD` prints `HEAD`, not "".
RENDER_MD="${SCRIPT_DIR}/../skills/ship/references/pipeline-tally-render.md"
SHIP_MD="${SCRIPT_DIR}/../skills/ship/SKILL.md"
BRANCH_BLOCK="$(awk '/^# resolve-ship-branch \(#13384\)/{f=1} f{print} f&&/exit 2; }$/{exit}' "$RENDER_MD" 2>/dev/null)"
mkdir -p "$T/hbin"
cat >"$T/hbin/gh" <<'STUB'
#!/usr/bin/env bash
# `gh pr view <N> --json headRefName --jq .headRefName` only; anything else fails.
[[ "$1 $2" == "pr view" && "$4 $5" == "--json headRefName" ]] || exit 3
[[ -n "${HEAD_REF:-}" && "$3" == "${HEAD_PR:-}" ]] || { echo "no pull requests found" >&2; exit 1; }
printf '%s\n' "$HEAD_REF"
STUB
chmod +x "$T/hbin/gh"
run_branch_block() { # <detached 0|1> -> "<rc>|<output>"
  ( git_fixture_env "$T/srepo" >/dev/null 2>&1 || exit 2
    if [[ "$1" == 1 ]]; then git -C "$T/srepo" checkout -q --detach 2>/dev/null; else git -C "$T/srepo" checkout -q feat-x 2>/dev/null; fi
    cd "$T/srepo" || exit 2
    out="$(PATH="$T/hbin:$PATH" PR=777 bash -c "$BRANCH_BLOCK"$'\nprintf "BRANCH=%s\\n" "$BRANCH"' 2>&1)"; rc=$?
    printf '%s|%s' "$rc" "$out" )
}
assert_block() { # <label> <want-rc> <want-substring> <detached>
  total=$((total+1))
  local got; got="$(run_branch_block "$4")"
  if [[ -n "$BRANCH_BLOCK" && "${got%%|*}" == "$2" && "$got" == *"$3"* ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: want rc=$2 and '$3', got: $got"; fi
}
assert_block "close-out block: detached HEAD, no headRefName -> named refusal" 2 "SOLEUR_SHIP_BRANCH_UNRESOLVED reason=detached-head-no-headRefName" 1
HEAD_PR=777 HEAD_REF=feat-x assert_block "close-out block: detached HEAD resolves the PR's headRefName" 0 "BRANCH=feat-x" 1
assert_block "close-out block: an attached checkout keeps its own branch (no gh needed)" 0 "BRANCH=feat-x" 0
# Both SKILL.md BRANCH sites are the canonical block, byte for byte (B-5: a `-n` test alone fails
# open, since `--abbrev-ref` prints HEAD). Every `BRANCH=$(git rev-parse --abbrev-ref HEAD)` line in
# SKILL.md must open such a block: a third, hand-rolled site reds here too.
total=$((total+1))
sites="$(grep -c '^BRANCH=$(git rev-parse --abbrev-ref HEAD)$' "$SHIP_MD" 2>/dev/null)"
same=0
while IFS= read -r -d '' blk; do
  [[ -n "$BRANCH_BLOCK" && "$blk" == "$BRANCH_BLOCK" ]] && same=$((same+1))
done < <(awk '/^# resolve-ship-branch \(#13384\)/{f=1} f{b=b $0 "\n"} f&&/exit 2; }$/{printf "%s%c", substr(b, 1, length(b)-1), 0; b=""; f=0}' "$SHIP_MD" 2>/dev/null)
if [[ "$sites" == 2 && "$same" == 2 ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: ship SKILL.md BRANCH sites: sites=$sites canonical-blocks=$same (want 2/2)"; fi

# Both close-out call sites name the run: `completion-floor.sh --phase ship --pr "$PR" --branch "$BRANCH"`.
# Read from the call's region with HTML comments stripped (a commented-out call does not count),
# exactly once per region, and the region holds no other completion-floor call.
floor_calls() { # <file> <region-start ERE> <region-end ERE> -> "<canonical>/<all calls>"
  local reg
  reg="$(perl -0pe 's/<!--.*?-->//gs' "$1" 2>/dev/null | A="$2" Z="$3" awk '$0 ~ ENVIRON["A"] {f=1; print; next} f && $0 ~ ENVIRON["Z"] {exit} f')"
  printf '%s/%s' \
    "$(grep -oF 'bash "${CLAUDE_PLUGIN_ROOT}/scripts/completion-floor.sh" --phase ship --pr "$PR" --branch "$BRANCH"`' <<<"$reg" | grep -c .)" \
    "$(grep -o 'completion-floor\.sh' <<<"$reg" | grep -c .)"
}
total=$((total+1))
got="$(floor_calls "$SHIP_MD" '^\*\*Completion floor gate \(12527\):\*\*' '^$')"
if [[ "$got" == 1/1 ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: ship SKILL.md completion-floor gate passes --pr/--branch once (canonical/all=$got, want 1/1)"; fi
total=$((total+1))
got="$(floor_calls "$RENDER_MD" '^## Detached close-out \(#13384\)' '^## ')"
if [[ "$got" == 1/1 ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: pipeline-tally-render.md close-out passes --pr/--branch once (canonical/all=$got, want 1/1)"; fi

# --- review: attestation-trailers reads parsed Reviewed-Coverage over BASE_REF..HEAD (#13202) ---
# Under ADR-267, a full-panel review commit carries `Reviewed-Coverage:` and a later
# `--fix-round` commit carries `Reviewed-Fix-Round:` (intentionally omitting
# `Reviewed-Coverage:`). check_review must scan first-parent commits in BASE_REF..HEAD
# using git's trailer parser, not `git log -1 --format='%B'` + `grep -qi`.
VERIFIER_UNDER_TEST="$VERIFIER"
ATT_ERR="$T/att.err"
floor_attestation() { # <repo_dir> -> "<rc>|<stdout>" (stderr captured in $ATT_ERR)
  local r="$1" out rc
  : > "$ATT_ERR"
  out="$( git_fixture_env "$r" >/dev/null 2>&1 \
    && PATH="$T/bin:$PATH" FLOOR_PR=13202 FLOOR_ISSUES='[]' \
       "$VERIFIER_UNDER_TEST" --phase review --root "$r" 2>"$ATT_ERR" )"
  rc=$?
  printf '%s|%s' "$rc" "$out"
}
assert_attestation() { # <label> <repo_dir> <want: pass|missing> [want-stderr-substring]
  local label="$1" r="$2" want="$3" want_err="${4:-}" got rc out err_ok=1
  total=$((total+1))
  got="$(floor_attestation "$r")"
  rc="${got%%|*}"
  out="${got#*|}"
  if [[ -n "$want_err" ]] && ! grep -qF -- "$want_err" "$ATT_ERR" 2>/dev/null; then
    err_ok=0
  fi
  if [[ "$want" == pass ]]; then
    if [[ "$rc" -eq 0 && "$out" == "SOLEUR_FLOOR_GATE phase=review status=pass missing=" && "$err_ok" -eq 1 ]]; then
      pass=$((pass+1))
    else
      fail=$((fail+1)); echo "FAIL: $label: want rc=0 pass, got rc=$rc out='$out' err='$(cat "$ATT_ERR" 2>/dev/null)'"
    fi
  else
    if [[ "$rc" -eq 1 && "$out" == "SOLEUR_FLOOR_GATE phase=review status=fail missing=attestation-trailers" && "$err_ok" -eq 1 ]]; then
      pass=$((pass+1))
    else
      fail=$((fail+1)); echo "FAIL: $label: want rc=1 missing=attestation-trailers${want_err:+ err='$want_err'}, got rc=$rc out='$out' err='$(cat "$ATT_ERR" 2>/dev/null)'"
    fi
  fi
}

# Helper self-test for assert_attestation (stubbed, independent of SUT):
# drives BOTH pass and missing branches to PASS and FAIL, plus a wrong-reason failure.
_st_p=$pass; _st_f=$fail; _st_t=$total
_st_att_real="$(declare -f floor_attestation)"
floor_attestation() { printf '0|SOLEUR_FLOOR_GATE phase=review status=pass missing='; }
assert_attestation "self-test att pass-hit" "$T/repo" pass >/dev/null
assert_attestation "self-test att missing-miss" "$T/repo" missing >/dev/null
floor_attestation() { printf '1|SOLEUR_FLOOR_GATE phase=review status=fail missing=attestation-trailers'; }
assert_attestation "self-test att missing-hit" "$T/repo" missing >/dev/null
assert_attestation "self-test att pass-miss" "$T/repo" pass >/dev/null
floor_attestation() { printf '1|SOLEUR_FLOOR_GATE phase=review status=fail missing=no-open-code-review-issues'; }
assert_attestation "self-test att wrong-reason" "$T/repo" missing >/dev/null
eval "$_st_att_real"
if [[ "$pass" -ne $((_st_p + 2)) || "$fail" -ne $((_st_f + 3)) ]]; then
  printf '[FATAL] helper self-test: assert_attestation cannot conclude both branches (pass +%d, fail +%d; want +2/+3)\n' "$((pass - _st_p))" "$((fail - _st_f))" >&2
  exit 1
fi
pass=$_st_p; fail=$_st_f; total=$_st_t

mk_att_repo() { # <dir> [with_origin: 1|0] [base_trailer: 0|1]
  local d="$1" with_origin="${2:-1}" base_trailer="${3:-0}"
  [[ -n "$d" && "$d" == /* ]] || { echo "FATAL: invalid fixture dir '$d'" >&2; exit 2; }
  mkdir -p "$d"
  ( git_fixture_env "$d" && git -C "$d" init -q -b main \
    && if [[ "$base_trailer" == 1 ]]; then
         git -C "$d" commit -q --allow-empty -m "chore: base" -m "Reviewed-Coverage: full 10/10 agents"
       else
         git -C "$d" commit -q --allow-empty -m "chore: base"
       fi \
    && if [[ "$with_origin" == 1 ]]; then
         git -C "$d" update-ref refs/remotes/origin/main HEAD \
         && git -C "$d" remote add origin "https://example.invalid/org/repo.git"
       fi \
    && git -C "$d" checkout -q -b feat-test ) >/dev/null 2>&1 \
    || { echo "FATAL: attestation fixture $d setup failed" >&2; exit 2; }
}

# 1. Reviewed-Coverage at HEAD~2 followed by fix commit + review-fix-round commit (the #13202 case)
ATT_FIXROUND="$T/att-fixround"
mk_att_repo "$ATT_FIXROUND" 1 0
( git_fixture_env "$ATT_FIXROUND" \
  && git -C "$ATT_FIXROUND" commit -q --allow-empty -m "feat: implement feature" \
  && git -C "$ATT_FIXROUND" commit -q --allow-empty -m "review: 2 finding(s) triaged" -m "Reviewed-By-Soleur: 1.0" -m "Reviewed-Coverage: full 10/10 agents" \
  && git -C "$ATT_FIXROUND" commit -q --allow-empty -m "review: fix edge case (P2)" \
  && git -C "$ATT_FIXROUND" commit -q --allow-empty -m "review-fix-round: targeted fix-commit round" -m "Reviewed-Fix-Round: full 4/4 agents" ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_FIXROUND setup failed" >&2; exit 2; }
assert_attestation "fix-round commit after Reviewed-Coverage passes" "$ATT_FIXROUND" pass

# 2. Post-review commit (compound / KB archive) after Reviewed-Coverage
ATT_ARCHIVE="$T/att-archive"
mk_att_repo "$ATT_ARCHIVE" 1 0
( git_fixture_env "$ATT_ARCHIVE" \
  && git -C "$ATT_ARCHIVE" commit -q --allow-empty -m "review: no findings" -m "Reviewed-Coverage: full 8/8 agents" \
  && git -C "$ATT_ARCHIVE" commit -q --allow-empty -m "chore(kb): archive plan and spec" ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_ARCHIVE setup failed" >&2; exit 2; }
assert_attestation "post-review archive commit after Reviewed-Coverage passes" "$ATT_ARCHIVE" pass

# 3. Detached HEAD at fix-round commit with Reviewed-Coverage in origin/main..HEAD
ATT_DETACHED="$T/att-detached"
mk_att_repo "$ATT_DETACHED" 1 0
( git_fixture_env "$ATT_DETACHED" \
  && git -C "$ATT_DETACHED" commit -q --allow-empty -m "review: review complete" -m "Reviewed-Coverage: full 9/9 agents" \
  && git -C "$ATT_DETACHED" commit -q --allow-empty -m "review-fix-round: targeted fix-commit round" -m "Reviewed-Fix-Round: full 2/2 agents" \
  && git -C "$ATT_DETACHED" checkout -q --detach HEAD ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_DETACHED setup failed" >&2; exit 2; }
assert_attestation "detached HEAD on attested branch after fix-round passes" "$ATT_DETACHED" pass

# 4. Zero-remote repo with resolved local main + Reviewed-Coverage + fix-round (and base-only negative control)
ATT_NOREMOTE="$T/att-noremote"
mk_att_repo "$ATT_NOREMOTE" 0 0
( git_fixture_env "$ATT_NOREMOTE" \
  && git -C "$ATT_NOREMOTE" commit -q --allow-empty -m "review: review complete" -m "Reviewed-Coverage: full 8/8 agents" \
  && git -C "$ATT_NOREMOTE" commit -q --allow-empty -m "review-fix-round: targeted fix-commit round" -m "Reviewed-Fix-Round: full 2/2 agents" ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_NOREMOTE setup failed" >&2; exit 2; }
assert_attestation "zero-remote repo with Reviewed-Coverage + fix-round passes" "$ATT_NOREMOTE" pass

ATT_NOREMOTE_BASEONLY="$T/att-noremote-baseonly"
mk_att_repo "$ATT_NOREMOTE_BASEONLY" 0 1
( git_fixture_env "$ATT_NOREMOTE_BASEONLY" \
  && git -C "$ATT_NOREMOTE_BASEONLY" commit -q --allow-empty -m "feat: unreviewed zero-remote change" ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_NOREMOTE_BASEONLY setup failed" >&2; exit 2; }
assert_attestation "zero-remote repo with Reviewed-Coverage only on main fails" "$ATT_NOREMOTE_BASEONLY" missing "reason=no-parsed-reviewed-coverage"

# 5. Negative control: fix-round commit ONLY (no Reviewed-Coverage in range)
ATT_FIXONLY="$T/att-fixonly"
mk_att_repo "$ATT_FIXONLY" 1 0
( git_fixture_env "$ATT_FIXONLY" \
  && git -C "$ATT_FIXONLY" commit -q --allow-empty -m "review-fix-round: targeted fix-commit round" -m "Reviewed-Fix-Round: full 4/4 agents" ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_FIXONLY setup failed" >&2; exit 2; }
assert_attestation "fix-round commit without branch Reviewed-Coverage fails" "$ATT_FIXONLY" missing "reason=no-parsed-reviewed-coverage"

# 6. Negative control: Reviewed-Coverage in body prose (followed by non-trailer paragraph)
ATT_PROSE="$T/att-prose"
mk_att_repo "$ATT_PROSE" 1 0
( git_fixture_env "$ATT_PROSE" \
  && git -C "$ATT_PROSE" commit -q --allow-empty -m "docs: mention trailer" -m "Reviewed-Coverage: full 10/10 agents" -m "Trailing prose paragraph prevents trailer parsing." ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_PROSE setup failed" >&2; exit 2; }
assert_attestation "Reviewed-Coverage in body prose fails" "$ATT_PROSE" missing

# 7. Negative control: broken final trailer paragraph (non-trailer line after key)
ATT_BROKEN="$T/att-broken"
mk_att_repo "$ATT_BROKEN" 1 0
( git_fixture_env "$ATT_BROKEN" \
  && git -C "$ATT_BROKEN" commit -q --allow-empty -m $'chore: broken trailer\n\nReviewed-Coverage: full 10/10 agents\nRefs #13202.' ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_BROKEN setup failed" >&2; exit 2; }
assert_attestation "broken final trailer paragraph fails" "$ATT_BROKEN" missing

# 8. Negative control: empty/whitespace Reviewed-Coverage value
ATT_EMPTYVAL="$T/att-emptyval"
mk_att_repo "$ATT_EMPTYVAL" 1 0
( git_fixture_env "$ATT_EMPTYVAL" \
  && git -C "$ATT_EMPTYVAL" commit -q --allow-empty -m "chore: empty trailer" -m "Reviewed-Coverage:   " ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_EMPTYVAL setup failed" >&2; exit 2; }
assert_attestation "empty Reviewed-Coverage trailer value fails" "$ATT_EMPTYVAL" missing

# 9. Negative control: Provenance / Attestation trailers without Reviewed-Coverage (CTO T1)
ATT_PROV="$T/att-prov"
mk_att_repo "$ATT_PROV" 1 0
( git_fixture_env "$ATT_PROV" \
  && git -C "$ATT_PROV" commit -q --allow-empty -m "docs: provenance note" -m $'Provenance: clean-room\nAttestation: self' ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_PROV setup failed" >&2; exit 2; }
assert_attestation "Provenance and Attestation trailers without Reviewed-Coverage fail" "$ATT_PROV" missing

# 10. Negative control: Reviewed-Coverage ONLY on origin/main, absent on feature branch
ATT_BASEONLY="$T/att-baseonly"
mk_att_repo "$ATT_BASEONLY" 1 1
( git_fixture_env "$ATT_BASEONLY" \
  && git -C "$ATT_BASEONLY" commit -q --allow-empty -m "feat: unreviewed change" ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_BASEONLY setup failed" >&2; exit 2; }
assert_attestation "Reviewed-Coverage only on origin/main never satisfies feature branch" "$ATT_BASEONLY" missing

# 11. Negative control: empty range (HEAD == origin/main)
ATT_EMPTYRANGE="$T/att-emptyrange"
mk_att_repo "$ATT_EMPTYRANGE" 1 1
assert_attestation "empty range HEAD == origin/main fails" "$ATT_EMPTYRANGE" missing

# 12. Negative control: remote repo missing origin/main ref (fail-closed, never falls back to HEAD)
ATT_NOBASE="$T/att-nobase"
mk_att_repo "$ATT_NOBASE" 1 0
( git_fixture_env "$ATT_NOBASE" \
  && git -C "$ATT_NOBASE" commit -q --allow-empty -m "review: complete" -m "Reviewed-Coverage: full 10/10 agents" \
  && git -C "$ATT_NOBASE" update-ref -d refs/remotes/origin/main ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_NOBASE setup failed" >&2; exit 2; }
assert_attestation "missing origin/main in remote repo fails closed" "$ATT_NOBASE" missing "reason=base-ref-missing"

# 13. --first-parent discipline (CTO T2): side-branch merge cannot smuggle trailer, while merging origin/main into reviewed branch still passes
ATT_SIDEBRANCH="$T/att-sidebranch"
mk_att_repo "$ATT_SIDEBRANCH" 1 0
( git_fixture_env "$ATT_SIDEBRANCH" \
  && git -C "$ATT_SIDEBRANCH" commit -q --allow-empty -m "feat: unreviewed branch commit" \
  && git -C "$ATT_SIDEBRANCH" checkout -q -b foreign-side main \
  && git -C "$ATT_SIDEBRANCH" commit -q --allow-empty -m "review: foreign" -m "Reviewed-Coverage: full 10/10 agents" \
  && git -C "$ATT_SIDEBRANCH" checkout -q feat-test \
  && git -C "$ATT_SIDEBRANCH" merge -q --no-ff -m "merge foreign side branch" foreign-side ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_SIDEBRANCH setup failed" >&2; exit 2; }
assert_attestation "merged side-branch trailer on parent 2 does not satisfy unreviewed branch" "$ATT_SIDEBRANCH" missing

ATT_SYNCMAIN="$T/att-syncmain"
mk_att_repo "$ATT_SYNCMAIN" 1 0
( git_fixture_env "$ATT_SYNCMAIN" \
  && git -C "$ATT_SYNCMAIN" commit -q --allow-empty -m "review: complete" -m "Reviewed-Coverage: full 10/10 agents" \
  && git -C "$ATT_SYNCMAIN" checkout -q main \
  && git -C "$ATT_SYNCMAIN" commit -q --allow-empty -m "chore: advance main" \
  && git -C "$ATT_SYNCMAIN" update-ref refs/remotes/origin/main HEAD \
  && git -C "$ATT_SYNCMAIN" checkout -q feat-test \
  && git -C "$ATT_SYNCMAIN" merge -q --no-ff -m "merge origin/main" origin/main ) >/dev/null 2>&1 \
  || { echo "FATAL: ATT_SYNCMAIN setup failed" >&2; exit 2; }
assert_attestation "reviewed branch that merges updated origin/main still passes" "$ATT_SYNCMAIN" pass

# 14. Mutation checks on copied SUT (remote fixtures have NO_REMOTE=0 so NO_REMOTE_SH is never invoked)
mkdir -p "$T/mut"
# Mutant A: revert range scan to git log -1 -> ATT_FIXROUND must fail
# shellcheck disable=SC2016
sed 's|--first-parent --format='\''%(trailers:key=Reviewed-Coverage,valueonly)'\'' "${base_sha}\.\.HEAD" --|-1 --format='\''%(trailers:key=Reviewed-Coverage,valueonly)'\''|' "$VERIFIER" > "$T/mut/m-last1.sh"
! cmp -s "$VERIFIER" "$T/mut/m-last1.sh" || { echo "FATAL: Mutant A sed did not land" >&2; exit 2; }
chmod +x "$T/mut/m-last1.sh"
VERIFIER_UNDER_TEST="$T/mut/m-last1.sh"
assert_attestation "mutant A (revert range to -1) turns fix-round row red" "$ATT_FIXROUND" missing
# Mutant B: revert native trailer parser to legacy %B + grep -qi 'Reviewed-Coverage:' -> ATT_PROSE falsely passes while ATT_PROV still fails
sed -e "s#%(trailers:key=Reviewed-Coverage,valueonly)#%B#" \
    -e "s#grep -q '\[\^\[:space:\]\]'#grep -qi 'Reviewed-Coverage:'#" "$VERIFIER" > "$T/mut/m-body.sh"
! cmp -s "$VERIFIER" "$T/mut/m-body.sh" || { echo "FATAL: Mutant B sed did not land" >&2; exit 2; }
chmod +x "$T/mut/m-body.sh"
VERIFIER_UNDER_TEST="$T/mut/m-body.sh"
assert_attestation "mutant B (legacy %B + grep -qi) turns body-prose row falsely green" "$ATT_PROSE" pass
assert_attestation "mutant B (legacy %B + grep -qi) still rejects Provenance-only commit" "$ATT_PROV" missing
# Mutant C: drop --first-parent -> ATT_SIDEBRANCH falsely passes (proving --first-parent kills side-branch smuggling)
sed 's|git log --first-parent |git log |' "$VERIFIER" > "$T/mut/m-nofp.sh"
! cmp -s "$VERIFIER" "$T/mut/m-nofp.sh" || { echo "FATAL: Mutant C sed did not land" >&2; exit 2; }
chmod +x "$T/mut/m-nofp.sh"
VERIFIER_UNDER_TEST="$T/mut/m-nofp.sh"
assert_attestation "mutant C (drop --first-parent) turns side-branch smuggling row falsely green" "$ATT_SIDEBRANCH" pass
VERIFIER_UNDER_TEST="$VERIFIER"

# Anti-vacuity: the exact measured total, counted on entry to each assertion
# helper (not by pass/fail) and reported by printf, never through the helpers
# it backstops — a dropped row is a FATAL.
MIN_ASSERTIONS=51
if [[ "$total" -lt "$MIN_ASSERTIONS" ]]; then
  printf '[FATAL] vacuity floor: only %d of %d assertions ran — rows were dropped or the suite stopped early\n' "$total" "$MIN_ASSERTIONS" >&2
  exit 1
fi

echo "PASS=$pass FAIL=$fail"
[[ "$fail" -eq 0 ]]
