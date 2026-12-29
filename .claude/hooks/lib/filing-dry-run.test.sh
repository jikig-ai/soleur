#!/usr/bin/env bash
# Tests for .claude/hooks/lib/filing-dry-run.sh (ja-nc-03, Guard 6 of the J-a
# retro bundle plan). The dry-run pipes a synthesized PreToolUse(Bash) envelope
# for `gh issue create <argv>` to the filing hooks and folds their decisions,
# worst wins. These rows pin: the verdict per hook (D-milestone, D-body,
# D-noexit, D-follow), the valid exit shapes (allow), parity with piping the
# same envelope to each hook directly, the one-statement and scope refusals,
# the worst-wins fold over allow/ask (D-ask, via --hooks-dir stubs), the stub
# PATH (D-net), a crashing hook as error not allow (D-crash), the U+2028/U+2029
# strip (D-sep), the temp incidents ledger (D-ledger), printf %q quoting
# (D-space), and a drift test on the three-name hook list.
#
# Every row runs with a `gh` stub FIRST on PATH that writes a sentinel; the
# sentinel must be absent after every row (the dry-run never runs gh).
# Synthesized fixtures only (cq-test-fixtures-synthesized-only).

set -uo pipefail

# Sandbox incident telemetry before any row runs (hook rows emit incidents).
. "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/test-incident-sandbox.sh"

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOKS_DIR="$(cd "$LIB_DIR/.." && pwd)"
REPO_ROOT="$(cd "$HOOKS_DIR/../.." && pwd)"
DRY="$LIB_DIR/filing-dry-run.sh"

PASS=0
FAIL=0
TOTAL=0

command -v jq >/dev/null 2>&1 || { echo "UNRESOLVED: jq missing — this suite asserted nothing; install jq"; exit 3; }

SB="$(mktemp -d)"
trap 'rm -rf "$SB"; _soleur_inc_sb_cleanup' EXIT

# --- the gh / curl / doppler / ssh sentinel stubs (first on PATH for every row) -
# All four of the dry-run's own stubs are mirrored here, so dropping any one of
# them from the dry-run lets a D-net hook reach this sentinel (TD-3).
SENT="$SB/sentinel"
mkdir -p "$SB/bin"
for b in gh curl doppler ssh; do
  cat > "$SB/bin/$b" <<STUB
#!/usr/bin/env bash
printf '%s %s\n' "$b" "\$*" >> "$SENT"
exit 0
STUB
  chmod +x "$SB/bin/$b"
done
TPATH="$SB/bin:$PATH"

ok() { # LABEL RC
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == 0 ]]; then
    echo "PASS: $1"; PASS=$((PASS + 1))
  else
    echo "FAIL: $1"; echo "  rc=$DR_RC out=${DR_OUT:0:300}"; FAIL=$((FAIL + 1))
  fi
}

# dr [env...] -- ARGV... — runs the dry-run from the repo root with the
# sentinel PATH; sets DR_OUT and DR_RC; asserts the sentinel stayed unwritten.
dr() {
  local -a envs=()
  while [[ $# -gt 0 && "$1" != -- ]]; do envs+=("$1"); shift; done
  shift
  rm -f "$SENT"
  DR_RC=0
  # envs go BEFORE the PATH assignment: env reads options (-u) only ahead of the
  # first NAME=VALUE.
  DR_OUT="$(cd "$REPO_ROOT" && env -u CLAUDE_PROJECT_DIR "${envs[@]+"${envs[@]}"}" PATH="$TPATH" bash "$DRY" "$@" 2>/dev/null)" || DR_RC=$?
  TOTAL=$((TOTAL + 1))
  if [[ ! -e "$SENT" ]]; then
    PASS=$((PASS + 1))
  else
    echo "FAIL: network sentinel written by: $* -> $(head -c 200 "$SENT")"; FAIL=$((FAIL + 1))
  fi
}

# decision_direct HOOK COMMAND — pipe the envelope straight to one hook (the
# parity witness, never through the dry-run's builder).
decision_direct() {
  local hook="$1" cmd="$2" inc out d
  inc="$(mktemp -d "$SB/inc.XXXXXX")"
  out="$(jq -nc --arg c "$cmd" --arg d "$REPO_ROOT" '{tool_name:"Bash", tool_input:{command:$c}, cwd:$d, hook_event_name:"PreToolUse", session_id:"TEST-FIXTURE-NOT-REAL"}' \
    | (cd "$REPO_ROOT" && env -u CLAUDE_PROJECT_DIR PATH="$TPATH" INCIDENTS_REPO_ROOT="$inc" "$HOOKS_DIR/$hook" 2>/dev/null))"
  if [[ -z "${out//[[:space:]]/}" || "$out" == "{}" ]]; then echo allow; return; fi
  d="$(jq -r '.hookSpecificOutput.permissionDecision // "allow"' <<<"$out" 2>/dev/null)"
  echo "${d:-ERR}"
}
rank() { case "$1" in deny) echo 3 ;; ask) echo 2 ;; defer) echo 1 ;; allow) echo 0 ;; *) echo 9 ;; esac; }
worst_direct() { # COMMAND -> worst decision over the three real hooks
  local w=allow h d
  for h in guardrails.sh follow-through-directive-gate.sh background-poll-prefer-monitor.sh; do
    d="$(decision_direct "$h" "$1")"
    (( $(rank "$d") > $(rank "$w") )) && w="$d"
  done
  echo "$w"
}

# --- synthesized body files ---------------------------------------------------
BODY_OK="$SB/body-ok.md"
printf 'User-Impact: the /dashboard route 500s for org owners\nFix-Size: 240 lines / 9 files\nTEST-FIXTURE-NOT-REAL\n' > "$BODY_OK"
mkdir -p "$SB/with space"
BODY_SPACE="$SB/with space/body.md"
cp "$BODY_OK" "$BODY_SPACE"
BODY_MAND="$SB/body-mand.md"
printf 'Mandated-By: wg-block-pr-ready-on-undeferred-operator-steps\nTEST-FIXTURE-NOT-REAL\n' > "$BODY_MAND"
BODY_NODIR="$SB/body-nodirective.md"
printf 'A follow-through issue with no directive. TEST-FIXTURE-NOT-REAL\n' > "$BODY_NODIR"
BODY_FT="$SB/body-ft.md"
printf '<!-- soleur:followthrough script=scripts/followthroughs/TEST-FIXTURE-NOT-REAL.sh earliest=2026-12-31 -->\nMandated-By: wg-block-pr-ready-on-undeferred-operator-steps\n' > "$BODY_FT"
BODY_THIN="$SB/body-thin.md"
printf 'Something is off. TEST-FIXTURE-NOT-REAL\n' > "$BODY_THIN"
MS=(--milestone "Post-MVP / Later")

# =============================================================================
# Deny rows (one per hook / per exit) and the exit-code contract
# =============================================================================
echo "--- deny rows ---"
dr -- issue create --title t --body-file "$BODY_OK"
if [[ "$DR_RC" == 1 && "$DR_OUT" == "FILING_DRYRUN verdict=deny hook=guardrails.sh rule=guardrails-require-milestone reason="* ]]; then r=0; else r=1; fi
ok "D-milestone: missing --milestone -> rc 1, verdict=deny hook=guardrails.sh rule=guardrails-require-milestone" "$r"

dr -- issue create --title t --body-file "$SB/no-such-body.md" "${MS[@]}"
if [[ "$DR_RC" == 1 && "$DR_OUT" == *"verdict=deny hook=guardrails.sh"* && "$DR_OUT" == *"which this gate cannot read"* ]]; then r=0; else r=1; fi
ok "D-body: an unreadable --body-file -> deny, the body-file reason" "$r"

dr -- issue create --title t --body-file "$BODY_THIN" "${MS[@]}"
if [[ "$DR_RC" == 1 && "$DR_OUT" == *"verdict=deny hook=guardrails.sh rule=wg-defer-only-after-inline-triage"* ]]; then r=0; else r=1; fi
ok "D-noexit: no filing exit -> deny (wg-defer-only-after-inline-triage)" "$r"

dr -- issue create --title t --label follow-through --label meta/machinery --body-file "$BODY_NODIR" "${MS[@]}"
if [[ "$DR_RC" == 1 && "$DR_OUT" == *"verdict=deny hook=follow-through-directive-gate.sh rule=wg-pm-class-followthrough-for-operator-dogfood"* ]]; then r=0; else r=1; fi
ok "D-follow: guardrails allows, the follow-through gate denies -> the deny surfaces (worst wins)" "$r"

# =============================================================================
# Allow rows (each valid exit shape)
# =============================================================================
echo "--- allow rows ---"
dr -- issue create --title t --label meta/machinery --body "x" "${MS[@]}"
if [[ "$DR_RC" == 0 && "$DR_OUT" == "FILING_DRYRUN verdict=allow" ]]; then r=0; else r=1; fi; ok "exit 1: --label meta/machinery -> allow" "$r"
dr -- issue create --title t --label meta/machinery,type/bug --body "x" "${MS[@]}"
if [[ "$DR_RC" == 0 && "$DR_OUT" == "FILING_DRYRUN verdict=allow" ]]; then r=0; else r=1; fi; ok "exit 1 comma form: --label meta/machinery,type/bug -> allow" "$r"
dr -- issue create --title t --body-file "$BODY_OK" "${MS[@]}"
if [[ "$DR_RC" == 0 && "$DR_OUT" == "FILING_DRYRUN verdict=allow" ]]; then r=0; else r=1; fi; ok "exit 2: User-Impact + Fix-Size body file -> allow" "$r"
dr -- issue create --title t --body-file "$BODY_MAND" "${MS[@]}"
if [[ "$DR_RC" == 0 && "$DR_OUT" == "FILING_DRYRUN verdict=allow" ]]; then r=0; else r=1; fi; ok "exit 3: Mandated-By body file -> allow" "$r"

# D-space: a body-file path with a space must survive the argv join (printf %q).
dr -- issue create --title t --body-file "$BODY_SPACE" "${MS[@]}"
D_SPACE_DIRECT="$(worst_direct "gh issue create --title t --body-file '$BODY_SPACE' --milestone 'Post-MVP / Later'")"
if [[ "$DR_RC" == 0 && "$DR_OUT" == "FILING_DRYRUN verdict=allow" && "$D_SPACE_DIRECT" == allow ]]; then r=0; else r=1; fi
ok "D-space: body-file path with a space -> allow, equal to the hand-quoted command piped directly ($D_SPACE_DIRECT)" "$r"

# =============================================================================
# Parity: the same filings piped to each hook directly give the same worst decision
# =============================================================================
echo "--- parity ---"
par() { # EXPECTED-DECISION HAND-WRITTEN-COMMAND -- ARGV...
  local want="$1" hand="$2" got_dr got_direct; shift 3
  dr -- "$@"
  got_dr="$(sed -E 's/^FILING_DRYRUN verdict=([a-z]+).*/\1/' <<<"$DR_OUT")"
  got_direct="$(worst_direct "$hand")"
  if [[ "$got_dr" == "$want" && "$got_direct" == "$want" ]]; then r=0; else r=1; fi
  ok "parity [$want]: dry-run=$got_dr direct=$got_direct :: $hand" "$r"
}
par deny  "gh issue create --title t --body-file $BODY_OK" -- issue create --title t --body-file "$BODY_OK"
par allow "gh issue create --title t --body-file $BODY_OK --milestone 'Post-MVP / Later'" -- issue create --title t --body-file "$BODY_OK" "${MS[@]}"
par deny  "gh issue create --title t --label follow-through --label meta/machinery --body-file $BODY_NODIR --milestone 'Post-MVP / Later'" -- issue create --title t --label follow-through --label meta/machinery --body-file "$BODY_NODIR" "${MS[@]}"
par deny  "gh issue create --title t --body-file $BODY_THIN --milestone 'Post-MVP / Later'" -- issue create --title t --body-file "$BODY_THIN" "${MS[@]}"

# The dry-run's own invocation text passes the same hooks (it is not a filing).
SELF="bash .claude/hooks/lib/filing-dry-run.sh issue create --title t --label meta/machinery --body-file $BODY_THIN --milestone 'Post-MVP / Later'"
SELF_W="$(worst_direct "$SELF")"
TOTAL=$((TOTAL + 1))
if [[ "$SELF_W" == allow ]]; then echo "PASS: the dry-run's own invocation text passes the filing hooks"; PASS=$((PASS + 1))
else echo "FAIL: the dry-run's own invocation text is gated ($SELF_W)"; FAIL=$((FAIL + 1)); fi

# =============================================================================
# Refusals of its own (rc 2)
# =============================================================================
echo "--- own refusals ---"
dr -- issue create --title t '&&' echo x "${MS[@]}"
if [[ "$DR_RC" == 2 && "$DR_OUT" == "FILING_DRYRUN verdict=error reason=not-one-statement"* ]]; then r=0; else r=1; fi; ok "D-onestmt: an '&&' argv word -> rc 2" "$r"
dr -- issue create --title t ';' "${MS[@]}"
if [[ "$DR_RC" == 2 ]]; then r=0; else r=1; fi; ok "D-onestmt: a ';' argv word -> rc 2" "$r"
dr -- pr create --title t
if [[ "$DR_RC" == 2 && "$DR_OUT" == "FILING_DRYRUN verdict=error reason=not-issue-create"* ]]; then r=0; else r=1; fi; ok "D-scope: argv not starting 'issue create' -> rc 2" "$r"
dr -- gh issue create --title t
if [[ "$DR_RC" == 2 ]]; then r=0; else r=1; fi; ok "D-scope: a leading 'gh' is refused (the script prepends it) -> rc 2" "$r"
dr --
if [[ "$DR_RC" == 2 ]]; then r=0; else r=1; fi; ok "D-scope: no argv -> rc 2" "$r"

# =============================================================================
# Worst-wins fold and verdict parser over --hooks-dir fixtures (D-ask, D-net, D-ledger)
# =============================================================================
echo "--- fold, containment and ledger (--hooks-dir fixtures) ---"
# assert_fixture_dir: the byte-identical copy every fixture suite carries (fixture-scan.py P1b).
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}
mkfix() { # DIR NAME DECISION [extra shell lines] — a stub hook printing DECISION
  local dir="$1" name="$2" dec="$3" extra="${4:-}"
  assert_fixture_dir "$dir"
  mkdir -p "$dir"
  {
    printf '#!/usr/bin/env bash\ncat >/dev/null\n%s\n' "$extra"
    if [[ "$dec" == allow ]]; then printf 'exit 0\n'
    else printf 'printf %%s\\\\n %q\n' "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"$dec\",\"permissionDecisionReason\":\"TEST-FIXTURE-NOT-REAL $dec\"}}"; fi
  } > "$dir/$name"
  chmod +x "$dir/$name"
}
FX_ASK="$SB/fx-ask/.claude/hooks"
mkfix "$FX_ASK" guardrails.sh allow
mkfix "$FX_ASK" follow-through-directive-gate.sh ask
mkfix "$FX_ASK" background-poll-prefer-monitor.sh allow
dr -- --hooks-dir "$FX_ASK" issue create --title t
if [[ "$DR_RC" == 3 && "$DR_OUT" == "FILING_DRYRUN verdict=ask hook=follow-through-directive-gate.sh rule=unknown reason=TEST-FIXTURE-NOT-REAL ask" ]]; then r=0; else r=1; fi
ok "D-ask: allow then ask -> rc 3, verdict=ask" "$r"

FX_DEFER="$SB/fx-defer/.claude/hooks"
mkfix "$FX_DEFER" guardrails.sh defer
mkfix "$FX_DEFER" follow-through-directive-gate.sh allow
mkfix "$FX_DEFER" background-poll-prefer-monitor.sh ask
dr -- --hooks-dir "$FX_DEFER" issue create --title t
if [[ "$DR_RC" == 3 && "$DR_OUT" == "FILING_DRYRUN verdict=ask hook=background-poll-prefer-monitor.sh"* ]]; then r=0; else r=1; fi
ok "worst wins: defer then ask -> ask (from the later hook)" "$r"

FX_DENY="$SB/fx-deny/.claude/hooks"
mkfix "$FX_DENY" guardrails.sh ask
mkfix "$FX_DENY" follow-through-directive-gate.sh deny
mkfix "$FX_DENY" background-poll-prefer-monitor.sh ask
dr -- --hooks-dir "$FX_DENY" issue create --title t
if [[ "$DR_RC" == 1 && "$DR_OUT" == "FILING_DRYRUN verdict=deny hook=follow-through-directive-gate.sh"* ]]; then r=0; else r=1; fi
ok "worst wins: ask, deny, ask -> deny" "$r"

# D-net: a hook that reaches for gh, curl, doppler and ssh must hit the dry-run's
# stubs (exit 97), never the sentinel stubs this suite puts first on PATH (dr()
# asserts the sentinel). Each of the four is asserted by name: a dropped stub
# gives deny reason=stub-missing:<name> (TD-3).
FX_NET="$SB/fx-net/.claude/hooks"
mkfix "$FX_NET" guardrails.sh allow 'dn() { printf "%s\n" "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"$1\"}}"; exit 0; }
for b in gh curl doppler ssh; do "$b" TEST-FIXTURE-NOT-REAL >/dev/null 2>&1; brc=$?; [[ "$brc" == 97 ]] || dn "stub-missing:$b:rc=$brc"; done
[[ -z "${GH_TOKEN-x}${GITHUB_TOKEN-x}" ]] || dn token-visible'
mkfix "$FX_NET" follow-through-directive-gate.sh allow
mkfix "$FX_NET" background-poll-prefer-monitor.sh allow
dr GH_TOKEN=TEST-FIXTURE-NOT-REAL-token GITHUB_TOKEN=TEST-FIXTURE-NOT-REAL-token -- --hooks-dir "$FX_NET" issue create --title t
if [[ "$DR_RC" == 0 && "$DR_OUT" == "FILING_DRYRUN verdict=allow" ]]; then r=0; else r=1; fi
ok "D-net: a hook calling gh/curl/doppler/ssh reaches only the dry-run's four stubs, and sees empty tokens" "$r"

# D-crash: a hook that exits non-zero (not 2) with no decision is the dry-run's
# own error, never a silent allow (TD-1).
FX_CRASH="$SB/fx-crash/.claude/hooks"
mkfix "$FX_CRASH" guardrails.sh allow
mkfix "$FX_CRASH" follow-through-directive-gate.sh allow 'exit 1'
mkfix "$FX_CRASH" background-poll-prefer-monitor.sh allow
dr -- --hooks-dir "$FX_CRASH" issue create --title t
if [[ "$DR_RC" == 2 && "$DR_OUT" == "FILING_DRYRUN verdict=error reason=hook-crashed:follow-through-directive-gate.sh:rc=1" ]]; then r=0; else r=1; fi
ok "D-crash: a hook exiting 1 with no decision -> rc 2 verdict=error, not allow" "$r"

# D-sep: the reason line strips U+2028/U+2029 and NEL U+0085 too (SS-06,
# SS-E6). The fixture's JSON carries them as \u escapes
# (cq-regex-unicode-separators-escape-only).
FX_SEP="$SB/fx-sep/.claude/hooks"
mkfix "$FX_SEP" guardrails.sh allow 'printf "%s\n" "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"TEST-FIXTURE-NOT-REAL a\\u2028b\\u2029c\\u0085d\"}}"; exit 0'
mkfix "$FX_SEP" follow-through-directive-gate.sh allow
mkfix "$FX_SEP" background-poll-prefer-monitor.sh allow
dr -- --hooks-dir "$FX_SEP" issue create --title t
if [[ "$DR_RC" == 1 && "$DR_OUT" == "FILING_DRYRUN verdict=deny hook=guardrails.sh rule=unknown reason=TEST-FIXTURE-NOT-REAL a b c d" ]]; then r=0; else r=1; fi
ok "D-sep: U+2028/U+2029/U+0085 in a reason become spaces" "$r"

# D-ledger: a hook that writes an incident row. The dry-run must point
# INCIDENTS_REPO_ROOT at its own temp dir: the fixture root's ledger stays absent,
# and rule= is read from the temp ledger.
FX_LED_ROOT="$SB/fx-ledger"
FX_LED="$FX_LED_ROOT/.claude/hooks"
assert_fixture_dir "$FX_LED"
assert_fixture_dir "$HOOKS_DIR"
mkdir -p "$FX_LED/lib"
cp "$HOOKS_DIR/lib/incidents.sh" "$HOOKS_DIR/lib/log-rotation.sh" "$FX_LED/lib/"
mkfix "$FX_LED" guardrails.sh deny '. "$(dirname "$0")/lib/incidents.sh" 2>/dev/null; emit_incident TEST-FIXTURE-NOT-REAL-rule deny "fixture" "gh issue create"'
mkfix "$FX_LED" follow-through-directive-gate.sh allow
mkfix "$FX_LED" background-poll-prefer-monitor.sh allow
dr -u INCIDENTS_REPO_ROOT -- --hooks-dir "$FX_LED" issue create --title t
if [[ "$DR_RC" == 1 && "$DR_OUT" == "FILING_DRYRUN verdict=deny hook=guardrails.sh rule=TEST-FIXTURE-NOT-REAL-rule "* && ! -e "$FX_LED_ROOT/.claude/.rule-incidents.jsonl" ]]; then r=0; else r=1; fi
ok "D-ledger: rule= read from the temp ledger; the fixture root's ledger stays absent" "$r"

FX_MISS="$SB/fx-miss/.claude/hooks"
mkfix "$FX_MISS" guardrails.sh allow
dr -- --hooks-dir "$FX_MISS" issue create --title t
if [[ "$DR_RC" == 2 && "$DR_OUT" == "FILING_DRYRUN verdict=error reason=hook-missing"* ]]; then r=0; else r=1; fi; ok "a listed hook missing from --hooks-dir -> rc 2" "$r"

# Default hooks dir: $CLAUDE_PROJECT_DIR/.claude/hooks when set.
dr CLAUDE_PROJECT_DIR="$SB/fx-deny" -- issue create --title t
if [[ "$DR_RC" == 1 && "$DR_OUT" == *"hook=follow-through-directive-gate.sh"* ]]; then r=0; else r=1; fi; ok "default hooks dir follows CLAUDE_PROJECT_DIR" "$r"

# =============================================================================
# Drift: the fixed three-name list == the Bash-registered filing hooks
# =============================================================================
# A hook GATES filings when its code (comment lines dropped) holds a regex for
# `issue create` (`issue\s+create` / `issue[[:space:]]+create`); prose and
# remediation text naming the command (ship-operator-step-gate.sh) do not count.
# background-poll-prefer-monitor.sh is the one named extra (CTO ruling D8): it
# decides on any backgrounded Bash call, a filing included, without naming it.
echo "--- drift ---"
DRIFT_EXTRA="background-poll-prefer-monitor.sh"
LISTED="$(bash "$DRY" --list-hooks | sort)"
# registered_bash_hooks SETTINGS — hook basenames under every PreToolUse entry
# whose matcher ADMITS Bash, not only `"Bash"` (TD-4). Matcher semantics copied
# from plugins/soleur/skills/review/scripts/seat-guard-preflight.sh (not sourced):
# empty or "*" matches every tool; only word characters and "|" is an exact-name
# list; anything else is a regex; an invalid regex admits nothing.
# shellcheck disable=SC2016  # jq program, not shell
registered_bash_hooks() {
  jq -r '
    def admits_bash:
      (.matcher // "") as $m
      | if ($m | type) != "string" then false
        elif $m == "" or $m == "*" then true
        elif ($m | test("^[A-Za-z0-9_|]+$")) then ($m | split("|") | index("Bash")) != null
        else (try ("Bash" | test($m)) catch false)
        end;
    (.hooks.PreToolUse // [])[]? | select(type == "object" and admits_bash) | (.hooks // [])[]? | .command // empty' "$1" \
    | sed -nE 's#^"\$CLAUDE_PROJECT_DIR"/\.claude/hooks/([^/"]+\.sh)$#\1#p' | sort -u
}
REGISTERED="$(registered_bash_hooks "$REPO_ROOT/.claude/settings.json")"
# Self-test on a synthesized settings file: `Bash|Edit`, `*`, empty and a regex
# admitting Bash count; `Edit`, `Write|Edit` and a non-matching regex do not.
FX_SET="$SB/fx-settings.json"
jq -n '{hooks:{PreToolUse:[
  {matcher:"Bash|Edit", hooks:[{type:"command", command:"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/fx-pipe.sh"}]},
  {matcher:"*",         hooks:[{type:"command", command:"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/fx-star.sh"}]},
  {matcher:"",          hooks:[{type:"command", command:"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/fx-empty.sh"}]},
  {matcher:"^Ba.h$",    hooks:[{type:"command", command:"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/fx-regex.sh"}]},
  {matcher:"Bash",      hooks:[{type:"command", command:"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/fx-exact.sh"}]},
  {matcher:"Edit",      hooks:[{type:"command", command:"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/fx-edit.sh"}]},
  {matcher:"Write|Edit", hooks:[{type:"command", command:"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/fx-write.sh"}]},
  {matcher:"^write$",   hooks:[{type:"command", command:"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/fx-noregex.sh"}]}
]}}' > "$FX_SET"
FX_REG="$(registered_bash_hooks "$FX_SET" | tr '\n' ' ')"
TOTAL=$((TOTAL + 1))
if [[ "$FX_REG" == "fx-empty.sh fx-exact.sh fx-pipe.sh fx-regex.sh fx-star.sh " ]]; then
  echo "PASS: drift self-test: a Bash|Edit, *, empty or regex matcher counts as Bash-registered"; PASS=$((PASS + 1))
else
  echo "FAIL: drift self-test: matcher derivation gave [$FX_REG]"; FAIL=$((FAIL + 1))
fi
GATING="$(while IFS= read -r h; do
    [[ "$h" == *.test.sh || ! -f "$HOOKS_DIR/$h" ]] && continue
    # A count, never `grep -q`: under pipefail an early -q exit SIGPIPEs the
    # first grep on a large file and the pipeline reads as "no match".
    n="$(grep -vE '^[[:space:]]*#' "$HOOKS_DIR/$h" | grep -cE 'issue(\\s|\[\[:space:\]\])[+*]create')" || true
    [[ "${n:-0}" -gt 0 ]] && echo "$h"
  done <<<"$REGISTERED" | sort)"
EXPECTED="$(printf '%s\n%s\n' "$GATING" "$DRIFT_EXTRA" | grep -v '^$' | sort -u)"
TOTAL=$((TOTAL + 1))
if [[ -n "$GATING" && "$LISTED" == "$EXPECTED" ]]; then
  echo "PASS: drift: the hook list equals the Bash-registered filing hooks + $DRIFT_EXTRA ($(tr '\n' ' ' <<<"$LISTED"))"; PASS=$((PASS + 1))
else
  echo "FAIL: drift: listed [$(tr '\n' ' ' <<<"$LISTED")] expected [$(tr '\n' ' ' <<<"$EXPECTED")]"; FAIL=$((FAIL + 1))
fi
TOTAL=$((TOTAL + 1))
if [[ -z "$LISTED" || -n "$(comm -23 <(printf '%s\n' "$LISTED") <(printf '%s\n' "$REGISTERED"))" ]]; then
  echo "FAIL: drift: a listed hook is not registered for Bash"; FAIL=$((FAIL + 1))
else
  echo "PASS: drift: every listed hook is registered for Bash in .claude/settings.json"; PASS=$((PASS + 1))
fi
# Drift self-test: the GATING derivation must see both real filing gates.
TOTAL=$((TOTAL + 1))
if grep -qx guardrails.sh <<<"$GATING" && grep -qx follow-through-directive-gate.sh <<<"$GATING" \
   && ! grep -qx ship-operator-step-gate.sh <<<"$GATING" && ! grep -qx pre-merge-rebase.sh <<<"$GATING"; then
  echo "PASS: drift self-test: derivation finds guardrails + follow-through, not the remediation-text / pushing hooks"; PASS=$((PASS + 1))
else
  echo "FAIL: drift self-test: derivation gave [$(tr '\n' ' ' <<<"$GATING")]"; FAIL=$((FAIL + 1))
fi

# Anti-vacuity floor: reports directly (printf + exit), never through the
# counters it backstops.
MIN_ASSERTIONS=59
if [[ "$TOTAL" -lt "$MIN_ASSERTIONS" ]]; then
  printf 'FAIL: anti-vacuity floor: only %s assertions ran, floor is %s\n' "$TOTAL" "$MIN_ASSERTIONS"
  exit 1
fi

echo ""
echo "PASS=$PASS FAIL=$FAIL TOTAL=$TOTAL"
[[ "$FAIL" -eq 0 ]]
