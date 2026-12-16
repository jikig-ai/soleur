#!/usr/bin/env bash
#
# Tests for seat-guard-preflight.sh, the lead-side check that the session's loaded plugin root
# registers the ADR-339 review-seat guard (ja-lc-02, CTO rulings T1/D2/D5). Guard 2 of
# knowledge-base/project/plans/archive/20261210-191120-2026-12-10-chore-ja-retro-proposals-bundle-plan.md.
#
# Every row builds its OWN fixtures under one mktemp root: a git repo laid out as
# <repo>/plugins/soleur/hooks/hooks.json whose refs/remotes/origin/main names a reference commit,
# and a separate loaded root <loaded>/hooks/hooks.json (+ hooks/review-seat-guard.sh). The suite
# never reads the live plugin root except in the one smoke row that says so.
#
# HARNESS. Every row runs under git_fixture_env (every GIT_* variable swept, a discovery ceiling at
# the fixture root's parent), so `git show origin/main:…` can only read the fixture repo, never the
# developer's checkout; the reference rows would otherwise pass vacuously against the real tree.
# Every output line must carry loaded=<the fixture path this row passed>, so a row tests the
# fixture it built.
#
# Mutation matrix (Guard 2) -> red row:
#   check only that the guard script exists, not its registration        P2
#   accept the first PreToolUse entry only                               P3, P3b
#   exit 0 on a jq parse failure                                         P4
#   compare against the worktree file instead of origin/main             P5
#   compare full command strings instead of basenames                    P6
#   skip the comparison                                                  P7, P7b
#   short-circuit before any check (always ACTIVE)                       P1
#   treat a failed `git show` as a stale root                            P8, P13, P13b, P16
#   accept an empty --loaded-root                                        P9, P9b
#   replace admits_bash's regex branch with `true`                       P11c, P11d
#   count the first .sh word instead of the executed word                P19.1-P19.3
#   check the guard script with -f instead of -s                         P20
#   document the bare `git show origin/main:… | bash -s` pipe            D1 (D1-control shows why)
#   drop the `git cat-file -e` branch so an empty copy reads ABSENT      D3
#
# Assertions are single-quoted `eval` bodies, expanded at assert time on purpose.
# shellcheck disable=SC2016
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$DIR" in
  /?*) : ;;
  *) printf '[FATAL] suite dir is not absolute: %s\n' "$DIR" >&2; exit 2 ;;
esac
SUT="$(cd "${DIR}/../scripts" && pwd)/seat-guard-preflight.sh"
REPO_ROOT="$(cd "${DIR}/../../../../.." && pwd)"
case "$REPO_ROOT" in
  /?*) : ;;
  *) printf '[FATAL] repo root is not absolute: %s\n' "$REPO_ROOT" >&2; exit 2 ;;
esac

passes=0
fails=0
# INDEPENDENT case counter (ADR-193): moves in assert(), never in the verdict helpers.
CASES=0

pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() {
  fails=$((fails + 1))
  printf '  FAIL %s\n' "$1"
  [[ -n "${2:-}" ]] && printf '       %s\n' "$2"
  return 0
}
assert() {
  CASES=$((CASES + 1))
  if eval "$2"; then
    pass "$1"
  else
    fail "$1" "${3:-$2}"
  fi
}

printf '\n=== seat-guard-preflight ===\n\n'

command -v jq >/dev/null 2>&1 || { printf '[FATAL] jq is required by this suite\n' >&2; exit 2; }
command -v git >/dev/null 2>&1 || { printf '[FATAL] git is required by this suite\n' >&2; exit 2; }
[[ -f "$SUT" ]] || {
  printf '\n[FATAL] SUT missing at %s, nothing to test.\n' "$SUT" >&2
  exit 1
}

# Trap installed before the fixture-env library is sourced (it installs none, but the ordering
# rule holds for every sourced helper).
T="$(mktemp -d -t seatguard-pf.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 2; }
case "$T" in
  /?*/?*) : ;;
  *) printf '[FATAL] fixture root not absolute or too shallow: %s\n' "$T" >&2; exit 2 ;;
esac
trap 'rm -rf "$T"' EXIT

# Arms the #7833 tripwire and provides git_fixture_env.
# shellcheck source=/dev/null
source "${DIR}/../../../test/lib/git-fixture-env.sh"
git_fixture_env "$T" || { printf '[FATAL] git_fixture_env refused %s\n' "$T" >&2; exit 2; }

# ── fixture builders ────────────────────────────────────────────────────────────────────────────
# hooks_json "<Event>|<matcher>|<command>" ... -> one hooks.json document on stdout, one entry per
# argument, in argument order. A matcher of "-" omits the key.
hooks_json() {
  local spec ev m cmd acc='{}'
  for spec in "$@"; do
    ev="${spec%%|*}"; spec="${spec#*|}"
    m="${spec%%|*}"; cmd="${spec#*|}"
    acc="$(jq -c --arg ev "$ev" --arg m "$m" --arg c "$cmd" '
      .hooks[$ev] += [ (if $m == "-" then {} else {matcher: $m} end)
                       + {hooks: [{type: "command", command: $c}]} ]' <<<"$acc")"
  done
  jq --arg d "Soleur plugin hooks" '{description: $d} + .' <<<"$acc"
}

cmd_of() { printf 'bash "${CLAUDE_PLUGIN_ROOT}/hooks/%s"' "$1"; }

# The registration set shared by the reference and a healthy loaded root.
BASE=(
  "PreToolUse|^Bash\$|$(cmd_of destructive-command-guard.sh)"
  "PreToolUse|^Bash\$|$(cmd_of review-seat-guard.sh)"
  "SessionStart|startup|$(cmd_of welcome-hook.sh)"
)

# make_loaded <name> <hooks.json body or @NONE> [script: yes|no] -> prints the loaded-root path
make_loaded() {
  local d="$T/$1"
  mkdir -p "$d/hooks"
  if [[ "$2" != "@NONE" ]]; then printf '%s\n' "$2" > "$d/hooks/hooks.json"; fi
  if [[ "${3:-yes}" == "yes" ]]; then printf '#!/usr/bin/env bash\nexit 0\n' > "$d/hooks/review-seat-guard.sh"; fi
  printf '%s' "$d"
}

# make_repo <name> <origin/main hooks.json body | @ABSENT | @NOREF> [worktree hooks.json body]
#   @ABSENT: origin/main exists but holds no plugins/soleur/hooks/hooks.json
#   @NOREF:  no refs/remotes/origin/main at all
make_repo() {
  local d="$T/$1" ref="$2" wt="${3:-}"
  mkdir -p "$d"
  git -C "$d" init -q -b main >/dev/null 2>&1 || git -C "$d" init -q "$d" >/dev/null
  if [[ "$ref" == "@ABSENT" || "$ref" == "@NOREF" ]]; then
    printf 'readme\n' > "$d/README.md"
  else
    mkdir -p "$d/plugins/soleur/hooks"
    printf '%s\n' "$ref" > "$d/plugins/soleur/hooks/hooks.json"
  fi
  git -C "$d" add -A >/dev/null
  git -C "$d" commit -q -m reference >/dev/null
  if [[ "$ref" != "@NOREF" ]]; then
    git -C "$d" update-ref refs/remotes/origin/main HEAD
  fi
  if [[ -n "$wt" ]]; then
    mkdir -p "$d/plugins/soleur/hooks"
    printf '%s\n' "$wt" > "$d/plugins/soleur/hooks/hooks.json"
    git -C "$d" add -A >/dev/null
    git -C "$d" commit -q -m branch >/dev/null
  fi
  printf '%s' "$d"
}

ERRF="$T/stderr.txt"
# run <cwd> <args...> -> OUT, ERR, RC (stdout/stderr/rc of the preflight, cwd fixed per row)
run() {
  local cwd="$1"; shift
  OUT="$(cd "$cwd" && bash "$SUT" "$@" 2>"$ERRF")"; RC=$?
  ERR="$(cat "$ERRF")"
}

# every_line_has_loaded <path>: every stdout line carries loaded=<path>, and there is >=1 line.
every_line_has_loaded() {
  local p="$1" line n=0
  while IFS= read -r line; do
    n=$((n + 1))
    [[ "$line" == *"loaded=$p"* ]] || return 1
  done <<<"$OUT"
  [[ -n "$OUT" && "$n" -ge 1 ]]
}

# ── harness rows ────────────────────────────────────────────────────────────────────────────────
assert "H1 GIT_DIR and GIT_WORK_TREE are unset for every row" \
  '[[ -z "${GIT_DIR+x}" && -z "${GIT_WORK_TREE+x}" && -z "${GIT_INDEX_FILE+x}" ]]'
assert "H2 the discovery ceiling sits above the fixture root" \
  '[[ "${GIT_CEILING_DIRECTORIES:-}" == "$(dirname "$(cd -P "$T" && pwd -P)")" ]]' \
  "ceiling=${GIT_CEILING_DIRECTORIES:-<unset>}"

REF_BASE="$(hooks_json "${BASE[@]}")"
NOREPO="$T/norepo"; mkdir -p "$NOREPO"

# ── P1: loaded root has no hooks.json ────────────────────────────────────────────────────────────
R="$(make_repo p1 "$REF_BASE")"
L="$(make_loaded p1-loaded @NONE)"
run "$R" --loaded-root "$L"
assert "P1 missing hooks.json -> INACTIVE reason=unreadable-hooks-json" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=unreadable-hooks-json loaded=$L" ]]' "out=$OUT err=$ERR"
assert "P1 exits 1" '[[ "$RC" -eq 1 ]]' "rc=$RC"
assert "P1 loaded= on every line" 'every_line_has_loaded "$L"' "out=$OUT"

# ── P2: guard script present, not registered ─────────────────────────────────────────────────────
R="$(make_repo p2 "$REF_BASE")"
L="$(make_loaded p2-loaded "$(hooks_json "${BASE[0]}" "${BASE[2]}")" yes)"
run "$R" --loaded-root "$L"
assert "P2 script present but unregistered -> INACTIVE reason=unregistered" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=unregistered loaded=$L" ]]' "out=$OUT err=$ERR"
assert "P2 exits 1" '[[ "$RC" -eq 1 ]]' "rc=$RC"

# ── P3: guard registered as the SECOND PreToolUse entry ──────────────────────────────────────────
R="$(make_repo p3 "$REF_BASE")"
L="$(make_loaded p3-loaded "$REF_BASE")"
run "$R" --loaded-root "$L"
assert "P3 guard as second PreToolUse entry -> ACTIVE reference=origin-main" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=origin-main" ]]' "out=$OUT err=$ERR"
assert "P3 exits 0" '[[ "$RC" -eq 0 ]]' "rc=$RC"
assert "P3 loaded= on every line" 'every_line_has_loaded "$L"' "out=$OUT"

# P3b: the guard is the second command inside ONE entry's hooks[] array.
P3B_JSON="$(jq '.hooks.PreToolUse = [{matcher: "^Bash$", hooks: [
    {type: "command", command: .hooks.PreToolUse[0].hooks[0].command},
    {type: "command", command: .hooks.PreToolUse[1].hooks[0].command}]}]' <<<"$REF_BASE")"
L="$(make_loaded p3b-loaded "$P3B_JSON")"
run "$R" --loaded-root "$L"
assert "P3b guard as second hooks[] command of one entry -> ACTIVE" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=origin-main" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# ── P4: hooks.json is not valid JSON ─────────────────────────────────────────────────────────────
L="$(make_loaded p4-loaded '{"hooks": {"PreToolUse": [ broken')"
run "$R" --loaded-root "$L"
assert "P4 unparseable hooks.json -> INACTIVE reason=unreadable-hooks-json" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=unreadable-hooks-json loaded=$L" ]]' "out=$OUT err=$ERR"
assert "P4 exits 1" '[[ "$RC" -eq 1 ]]' "rc=$RC"

# ── P5: a hook added only on the branch (worktree/HEAD), not on origin/main ──────────────────────
R="$(make_repo p5 "$REF_BASE" "$(hooks_json "${BASE[@]}" "PreToolUse|^Bash\$|$(cmd_of branch-only-new-hook.sh)")")"
L="$(make_loaded p5-loaded "$REF_BASE")"
run "$R" --loaded-root "$L"
assert "P5 branch-only new hook -> stays ACTIVE reference=origin-main" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=origin-main" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# ── P6: loaded root spells the command differently (${SOLEUR_PLUGIN_ROOT}, no `bash`) ───────────
R="$(make_repo p6 "$REF_BASE")"
P6_JSON="$(hooks_json \
  'PreToolUse|^Bash$|${SOLEUR_PLUGIN_ROOT}/hooks/destructive-command-guard.sh' \
  'PreToolUse|^Bash$|"${SOLEUR_PLUGIN_ROOT}/hooks/review-seat-guard.sh"' \
  'SessionStart|startup|bash ${SOLEUR_PLUGIN_ROOT}/hooks/welcome-hook.sh --quiet')"
L="$(make_loaded p6-loaded "$P6_JSON")"
run "$R" --loaded-root "$L"
assert "P6 other root-variable spelling compares equal by basename -> ACTIVE" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=origin-main" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# ── P7: loaded root lacks a hook origin/main registers ───────────────────────────────────────────
R="$(make_repo p7 "$(hooks_json "${BASE[@]}" "Stop|-|$(cmd_of stop-hook.sh)")")"
L="$(make_loaded p7-loaded "$REF_BASE")"
run "$R" --loaded-root "$L"
assert "P7 missing reference hook -> INACTIVE reason=stale-root missing=stop-hook.sh" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=stale-root missing=stop-hook.sh loaded=$L" ]]' "out=$OUT err=$ERR"
assert "P7 exits 1" '[[ "$RC" -eq 1 ]]' "rc=$RC"
assert "P7 loaded= on every line" 'every_line_has_loaded "$L"' "out=$OUT"

# P7b: seven missing registrations -> exactly the first five basenames, comma-joined.
R="$(make_repo p7b "$(hooks_json "${BASE[@]}" \
  "Stop|-|$(cmd_of m1.sh)" "Stop|-|$(cmd_of m2.sh)" "Stop|-|$(cmd_of m3.sh)" "Stop|-|$(cmd_of m4.sh)" \
  "Stop|-|$(cmd_of m5.sh)" "Stop|-|$(cmd_of m6.sh)" "Stop|-|$(cmd_of m7.sh)")")"
run "$R" --loaded-root "$L"
MISSING="$(sed -nE 's/.* missing=([^ ]*) .*/\1/p' <<<"$OUT")"
assert "P7b seven missing -> five names listed" \
  '[[ "$(tr , "\n" <<<"$MISSING" | grep -c .)" -eq 5 && "$RC" -eq 1 ]]' "rc=$RC missing=$MISSING out=$OUT"

# P7c: same basename under a DIFFERENT event is still missing (the pair is (event, basename)).
R="$(make_repo p7c "$(hooks_json "${BASE[@]}" "PreCompact|manual|$(cmd_of welcome-hook.sh)")")"
run "$R" --loaded-root "$L"
assert "P7c (event, basename) pair: same script under another event is missing" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=stale-root missing=welcome-hook.sh loaded=$L" ]]' "out=$OUT err=$ERR"

# ── P8: origin/main exists without plugins/soleur/hooks/hooks.json (a customer repo) ─────────────
R="$(make_repo p8 @ABSENT)"
L="$(make_loaded p8-loaded "$REF_BASE")"
run "$R" --loaded-root "$L"
assert "P8 reference path absent on origin/main -> ACTIVE reference=none" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=none" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# ── P9: empty or absent --loaded-root (substitution did not happen) ──────────────────────────────
run "$R" --loaded-root ""
assert "P9 empty --loaded-root -> INACTIVE reason=no-loaded-root" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=no-loaded-root loaded=" && "$RC" -eq 1 ]]' "rc=$RC out=$OUT err=$ERR"
run "$R"
assert "P9b absent --loaded-root -> INACTIVE reason=no-loaded-root" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=no-loaded-root loaded=" && "$RC" -eq 1 ]]' "rc=$RC out=$OUT err=$ERR"

# ── P10/P11: registered, but not as a Bash PreToolUse hook ───────────────────────────────────────
R="$(make_repo p10 "$REF_BASE")"
L="$(make_loaded p10-loaded "$(hooks_json "${BASE[0]}" "${BASE[2]}" "PostToolUse|^Bash\$|$(cmd_of review-seat-guard.sh)")")"
run "$R" --loaded-root "$L"
assert "P10 guard registered only under PostToolUse -> INACTIVE reason=unregistered" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=unregistered loaded=$L" && "$RC" -eq 1 ]]' "rc=$RC out=$OUT err=$ERR"
# with_matcher <matcher> -> BASE[0] + BASE[2] + the guard under that PreToolUse matcher. Built with
# jq because hooks_json splits its spec on "|", which a matcher like Write|Edit contains.
with_matcher() {
  jq --arg m "$1" --arg c "$(cmd_of review-seat-guard.sh)" \
    '.hooks.PreToolUse += [{matcher: $m, hooks: [{type: "command", command: $c}]}]' \
    <<<"$(hooks_json "${BASE[0]}" "${BASE[2]}")"
}
L="$(make_loaded p11-loaded "$(with_matcher 'Write|Edit')")"
run "$R" --loaded-root "$L"
assert "P11 guard under PreToolUse with a Write|Edit matcher -> INACTIVE reason=unregistered" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=unregistered loaded=$L" && "$RC" -eq 1 ]]' "rc=$RC out=$OUT err=$ERR"
L="$(make_loaded p11b-loaded "$(hooks_json "${BASE[0]}" "${BASE[2]}" "PreToolUse|-|$(cmd_of review-seat-guard.sh)")")"
run "$R" --loaded-root "$L"
assert "P11b guard under PreToolUse with no matcher (all tools) -> ACTIVE" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=origin-main" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# P11c-e: the REGEX branch of admits_bash (TD-2). A matcher with anchors or parens is a regex.
L="$(make_loaded p11c-loaded "$(with_matcher '^(Write|Edit)$')")"
run "$R" --loaded-root "$L"
assert "P11c guard under a regex matcher that excludes Bash -> INACTIVE reason=unregistered" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=unregistered loaded=$L" && "$RC" -eq 1 ]]' "rc=$RC out=$OUT err=$ERR"
L="$(make_loaded p11d-loaded "$(with_matcher '(Bash')")"
run "$R" --loaded-root "$L"
assert "P11d guard under an invalid regex matcher -> INACTIVE reason=unregistered" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=unregistered loaded=$L" && "$RC" -eq 1 ]]' "rc=$RC out=$OUT err=$ERR"
L="$(make_loaded p11e-loaded "$(with_matcher '^(Bash|exec)$')")"
run "$R" --loaded-root "$L"
assert "P11e guard under a regex alternation that admits Bash -> ACTIVE" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=origin-main" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# ── P19: the guard named only as text in the command, never executed (SS-03) ────────────────────
P19_I=0
for p19_cmd in 'true # ${CLAUDE_PLUGIN_ROOT}/hooks/review-seat-guard.sh' \
               'echo review-seat-guard.sh' \
               'bash -c "exit 0" ${CLAUDE_PLUGIN_ROOT}/hooks/review-seat-guard.sh'; do
  P19_I=$((P19_I + 1))
  L="$(make_loaded "p19-$P19_I-loaded" "$(hooks_json "${BASE[0]}" "${BASE[2]}" "PreToolUse|^Bash\$|$p19_cmd")")"
  run "$R" --loaded-root "$L"
  assert "P19.$P19_I command that only names the guard ($p19_cmd) -> INACTIVE reason=unregistered" \
    '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=unregistered loaded=$L" && "$RC" -eq 1 ]]' "rc=$RC out=$OUT err=$ERR"
done

# ── P20: registered, but the guard script is zero bytes (runs and allows everything) ─────────────
L="$(make_loaded p20-loaded "$REF_BASE")"
: > "$L/hooks/review-seat-guard.sh"
run "$R" --loaded-root "$L"
assert "P20 zero-byte guard script -> INACTIVE reason=missing-script" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=missing-script loaded=$L" && "$RC" -eq 1 ]]' "rc=$RC out=$OUT err=$ERR"

# ── P12: kill switch ─────────────────────────────────────────────────────────────────────────────
L="$(make_loaded p12-loaded @NONE)"
OUT="$(cd "$R" && SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1 bash "$SUT" --loaded-root "$L" 2>"$ERRF")"; RC=$?
assert "P12 kill switch =1 -> SEAT_GUARD_DISABLED reason=kill-switch, exit 0" \
  '[[ "$OUT" == "SEAT_GUARD_DISABLED reason=kill-switch loaded=$L" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT"
L="$(make_loaded p12b-loaded "$REF_BASE")"
OUT="$(cd "$R" && SOLEUR_DISABLE_REVIEW_SEAT_GUARD=0 bash "$SUT" --loaded-root "$L" 2>"$ERRF")"; RC=$?
assert "P12b kill switch =0 is not the switch -> ACTIVE" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=origin-main" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT"

# ── P13: no origin/main ref, or not a git repo -> reference=none, never INACTIVE ─────────────────
R="$(make_repo p13 @NOREF)"
L="$(make_loaded p13-loaded "$REF_BASE")"
run "$R" --loaded-root "$L"
assert "P13 no origin/main ref -> ACTIVE reference=none" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=none" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"
run "$NOREPO" --loaded-root "$L"
assert "P13b not a git repository -> ACTIVE reference=none" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=none" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# ── P14: no jq on PATH ───────────────────────────────────────────────────────────────────────────
NOJQ_BIN="$T/nojq-bin"; mkdir -p "$NOJQ_BIN"
ln -s "$(command -v git)" "$NOJQ_BIN/git"
OUT="$(cd "$R" && PATH="$NOJQ_BIN" "$BASH" "$SUT" --loaded-root "$L" 2>"$ERRF")"; RC=$?
ERR="$(cat "$ERRF")"
assert "P14 no jq -> INACTIVE reason=no-jq, exit 1" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=no-jq loaded=$L" && "$RC" -eq 1 ]]' "rc=$RC out=$OUT err=$ERR"
assert "P14 the no-jq message names installing jq" '[[ "$ERR" == *"install jq"* ]]' "err=$ERR"

# ── P15: registered, but the guard script is missing from the loaded root ────────────────────────
R="$(make_repo p15 "$REF_BASE")"
L="$(make_loaded p15-loaded "$REF_BASE" no)"
run "$R" --loaded-root "$L"
assert "P15 registered but script missing -> INACTIVE reason=missing-script" \
  '[[ "$OUT" == "SEAT_GUARD_INACTIVE reason=missing-script loaded=$L" && "$RC" -eq 1 ]]' "rc=$RC out=$OUT err=$ERR"

# ── P16: the reference blob on origin/main is not valid JSON -> reference=none ───────────────────
R="$(make_repo p16 '{ not json')"
L="$(make_loaded p16-loaded "$REF_BASE")"
run "$R" --loaded-root "$L"
assert "P16 unparseable reference -> ACTIVE reference=none (never INACTIVE)" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=none" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# ── P17: an unknown argument is an internal/usage error (exit 2), not a verdict line ─────────────
run "$R" --loaded-root "$L" --bogus
assert "P17 unknown argument -> exit 2 and no verdict line" \
  '[[ "$RC" -eq 2 && "$OUT" != SEAT_GUARD_ACTIVE* ]]' "rc=$RC out=$OUT"

# ── P18: exactly one stdout line on every verdict ────────────────────────────────────────────────
R="$(make_repo p18 "$(hooks_json "${BASE[@]}" "Stop|-|$(cmd_of stop-hook.sh)")")"
L="$(make_loaded p18-loaded "$REF_BASE")"
run "$R" --loaded-root "$L"
assert "P18 a verdict is exactly one stdout line" '[[ "$(grep -c . <<<"$OUT")" -eq 1 ]]' "out=$OUT"

# ── D: the EXACT step-(1) command risk-tier-and-fix-rounds.md documents (UI-01/AS-01/CQA-4) ──────
# Extracted by content (the one code span carrying both `git cat-file -e` and the
# SEAT_GUARD_PREFLIGHT_ABSENT marker), never by line number, and run with bash -c in a fixture repo
# whose origin/main lacks, holds, or holds an empty copy of the preflight.
DOC="$(cd "${DIR}/../references" && pwd)/risk-tier-and-fix-rounds.md"
DOC_SPANS="$(grep -oE '`[^`]*git cat-file -e[^`]*SEAT_GUARD_PREFLIGHT_ABSENT[^`]*`' "$DOC")"
assert "D0 the doc carries exactly one step-(1) command span" \
  '[[ -n "$DOC_SPANS" && "$(grep -c . <<<"$DOC_SPANS")" -eq 1 ]]' "spans=$DOC_SPANS"
DOC_CMD="${DOC_SPANS#\`}"; DOC_CMD="${DOC_CMD%\`}"
PF_REL="plugins/soleur/skills/review/scripts/seat-guard-preflight.sh"
# put_on_main <repo> <src file>: commit <src> as $PF_REL and point origin/main at that commit.
put_on_main() {
  : "${1:?put_on_main: empty repo dir, see #7652}"
  mkdir -p "$1/$(dirname "$PF_REL")"
  cp "$2" "$1/$PF_REL"
  git -C "$1" add -A >/dev/null
  git -C "$1" commit -q -m preflight >/dev/null
  git -C "$1" update-ref refs/remotes/origin/main HEAD
}
run_doc() { # <cwd> <loaded root> <command>
  OUT="$(cd "$1" && CLAUDE_PLUGIN_ROOT="$2" bash -c "$3" 2>"$ERRF")"; RC=$?
  ERR="$(cat "$ERRF")"
}
L="$(make_loaded d-loaded "$REF_BASE")"
R="$(make_repo d-absent "$REF_BASE")"
run_doc "$R" "$L" "$DOC_CMD"
assert "D1 preflight absent on origin/main -> SEAT_GUARD_PREFLIGHT_ABSENT reference=none, rc 0" \
  '[[ "$OUT" == "SEAT_GUARD_PREFLIGHT_ABSENT reference=none" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"
run_doc "$R" "$L" 'git show origin/main:'"$PF_REL"' | bash -s -- --loaded-root "${CLAUDE_PLUGIN_ROOT}"'
assert "D1-control the old bare pipe prints nothing there (what D1 guards against)" \
  '[[ -z "$OUT" ]]' "rc=$RC out=$OUT"
R="$(make_repo d-present "$REF_BASE")"
put_on_main "$R" "$SUT"
run_doc "$R" "$L" "$DOC_CMD"
assert "D2 preflight present on origin/main -> its verdict line (ACTIVE reference=origin-main)" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$L reference=origin-main" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"
R="$(make_repo d-empty "$REF_BASE")"
: > "$T/empty-preflight.sh"
put_on_main "$R" "$T/empty-preflight.sh"
run_doc "$R" "$L" "$DOC_CMD"
assert "D3 an EMPTY copy on origin/main prints nothing (INACTIVE per the doc), never the ABSENT line" \
  '[[ -z "$OUT" ]]' "rc=$RC out=$OUT"

# ── S1 (smoke, reads the tracked tree): this checkout's plugins/soleur registers the guard ───────
run "$NOREPO" --loaded-root "$REPO_ROOT/plugins/soleur"
assert "S1 the tracked plugins/soleur/hooks/hooks.json reads ACTIVE" \
  '[[ "$OUT" == "SEAT_GUARD_ACTIVE loaded=$REPO_ROOT/plugins/soleur reference=none" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# ── Accounting conservation (ADR-193 #3) — reported directly, never via verdict helpers ──────────
if [[ $((passes + fails)) -ne "$CASES" ]]; then
  printf '\n[FATAL] accounting: passes+fails (%d) != CASES (%d).\n' "$((passes + fails))" "$CASES" >&2
  exit 1
fi

# ── Anti-vacuity floor (ADR-193 #1) — reads the INDEPENDENT counter ──────────────────────────────
PREFLIGHT_MIN_ASSERTIONS=49
if (( CASES < PREFLIGHT_MIN_ASSERTIONS )); then
  printf '\n[FATAL] anti-vacuity floor: only %d assertion(s) ran, expected >= %d.\n' \
    "$CASES" "$PREFLIGHT_MIN_ASSERTIONS" >&2
  exit 1
fi

printf '\n=== seat-guard-preflight: %d passed, %d failed (%d assertions) ===\n\n' "$passes" "$fails" "$CASES"
[[ "$fails" -eq 0 ]]
