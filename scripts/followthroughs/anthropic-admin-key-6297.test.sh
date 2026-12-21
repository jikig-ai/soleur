#!/usr/bin/env bash
# Fixture tests for the #6297 follow-through probe.
#
# The load-bearing arms are CONTAMINATION: `betterstack-query.sh --grep`
# compiles to an unanchored `raw LIKE '%…%'` over the single Better Stack
# source every host multiplexes into, and GitHub webhook payloads reach it — so
# a probe that matched by substring could PASS on an echo of the PR/issue body
# that merely QUOTES the marker, auto-closing #6297 with the key unminted.
# Tests 5/5b/5c assert it does not; tests 6 and 7 MUTATE each guard out and
# require the corresponding fixture to flip, so neither arm is vacuous.
set -uo pipefail

# SINGLE SCRATCH ROOT (ADR-129 / #6734). This suite allocates a sandbox dir plus a
# fixture file PER TEST, so cleanup must cover a dynamically-built set.
#
# It previously did that with a `TMP_PATHS=()` accumulator plus register-on-allocate
# helpers. That design was silently INERT and leaked every artifact it created:
#
#   mktmp() { local p; p=$(mktemp "$@"); TMP_PATHS+=("$p"); printf '%s' "$p"; }
#   f=$(mktmp -t ft.XXXXXXXX)      # <-- command substitution == SUBSHELL
#
# Every call site invoked the helper via `$( )`, so the append mutated a subshell copy
# of TMP_PATHS and was discarded on return. The parent array stayed empty for the whole
# run and the EXIT trap iterated nothing. Measured: 1,883 `ft.*` + 1,883 `ft6297.*`
# orphans in /tmp, spanning weeks.
#
# The fix is to stop tracking individual paths at all. One root is created up front,
# TMPDIR is pointed at it so every bare `mktemp` in this file (and in anything it runs)
# lands INSIDE it, and the trap removes exactly that one directory. There is no
# registration step left to get wrong, and the shape is already the house idiom in 15
# sibling suites.
#
# `rm -rf` is correct and not over-broad: TMP_ROOT is a fresh `mktemp -d` this script
# owns, and `rm` never descends symlinks (a symlinked entry removes only the link).
#
# GUARDS BELOW ARE LOAD-BEARING — do not simplify them:
#
#   * This file is `set -uo pipefail` with NO `-e`. A failing `mktemp -d` therefore does
#     NOT abort the script. Unguarded, TMP_ROOT would be empty, `export TMPDIR=""` would
#     send every allocation back to /tmp, and `rm -rf -- ""` would be a silent no-op —
#     i.e. the leak would return while the run still looked clean. That failure is most
#     likely exactly when /tmp is full, which is the condition this whole fix exists for.
#   * `readonly` is not defensive style. The trap body is SINGLE-QUOTED and therefore
#     late-bound: it resolves $TMP_ROOT at exit, not at trap-installation. Any later
#     reassignment would redirect the delete. `readonly` makes that unrepresentable.
TMP_ROOT=$(mktemp -d -t ft6297root.XXXXXXXX) || {
  echo "FATAL: could not create scratch root (is the filesystem full?)" >&2
  exit 1
}
: "${TMP_ROOT:?scratch root must be non-empty}"
[[ "$TMP_ROOT" == /* && -d "$TMP_ROOT" && ! -L "$TMP_ROOT" ]] || {
  echo "FATAL: scratch root is not a plain absolute directory: '$TMP_ROOT'" >&2
  exit 1
}
readonly TMP_ROOT
trap 'rm -rf -- "$TMP_ROOT"' EXIT INT TERM

# Point every allocation at the root. `run_probe` re-exports this through its `env -i`
# allowlist so the code under test allocates inside the root too, rather than escaping
# back to a shared /tmp where nothing would reap it.
export TMPDIR="$TMP_ROOT"

# Allocate inside the root. No registration step — the root's removal covers everything.
mktmp()  { mktemp "$@"; }
mktmpd() { mktemp -d "$@"; }

PROBE_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/anthropic-admin-key-6297.sh"
passes=0
fails=0
pass() { echo "  PASS: $1"; passes=$((passes + 1)); }
fail() { echo "  FAIL: $1"; fails=$((fails + 1)); }
# if/else, not `cond && pass || fail` (SC2015): under that form a non-zero
# return from pass() would silently run fail() too and corrupt the count.
check() { # check <actual> <expected> <label>
  if [[ "$1" == "$2" ]]; then pass "$3"; else fail "$3 — expected exit $2, got $1"; fi
}


# Curl argv contract for the Sentry cross-check: exactly one real -G/--get option,
# exactly one organization-events URL, exactly one literal dataset key across the URL,
# --data-urlencode, and --url-query channels, and no explicit method or raw body/write
# override: the --data-urlencode dataset=errors pair.
# The oracle reads the spy's post-expansion argv through the shared runtime parser; it
# does not grep a space-joined line, so an option operand cannot masquerade as an option.
SENTRY_ORACLE_SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)/sentry-curl-argv-contract.py"
SENTRY_ORACLE_LAST_DIAG=""
sentry_argv_contract_ok() { # <nul-separated-argv-file>
  python3 "$SENTRY_ORACLE_SCRIPT" "$1" >/dev/null 2>&1
}
sentry_argv_contract_rejects_with() { # <nul-separated-argv-file> <required-diagnostic...>
  local file="$1"
  local stdout_file="$TMP_ROOT/oracle.stdout" stderr_file="$TMP_ROOT/oracle.stderr"
  local stdout_val stderr_val rc expected
  shift
  SENTRY_ORACLE_LAST_DIAG=""
  if (( $# == 0 )); then
    SENTRY_ORACLE_LAST_DIAG="contract helper called with zero expected diagnostics"
    printf '  oracle-mismatch: %s\n' "$SENTRY_ORACLE_LAST_DIAG" >&2
    return 2
  fi
  if [[ ! -f "$file" ]]; then
    SENTRY_ORACLE_LAST_DIAG="argv capture missing: ${file}"
    printf '  oracle-mismatch: %s\n' "$SENTRY_ORACLE_LAST_DIAG" >&2
    return 1
  fi
  if python3 "$SENTRY_ORACLE_SCRIPT" "$file" >"$stdout_file" 2>"$stderr_file"; then
    rc=0
  else
    rc=$?
  fi
  stdout_val="$(cat "$stdout_file")"
  stderr_val="$(cat "$stderr_file")"
  if (( rc != 1 )); then
    SENTRY_ORACLE_LAST_DIAG="expected rc=1 got rc=${rc}; stdout=[${stdout_val}] stderr=[${stderr_val}]"
    printf '  oracle-mismatch: %s\n' "$SENTRY_ORACLE_LAST_DIAG" >&2
    return 1
  fi
  if [[ -s "$stdout_file" ]]; then
    SENTRY_ORACLE_LAST_DIAG="expected empty stdout (rc=${rc}); stdout=[${stdout_val}] stderr=[${stderr_val}]"
    printf '  oracle-mismatch: %s\n' "$SENTRY_ORACLE_LAST_DIAG" >&2
    return 1
  fi
  if [[ "$stderr_val" == *Traceback* ]]; then
    SENTRY_ORACLE_LAST_DIAG="unexpected traceback on stderr (rc=${rc}); stdout=[${stdout_val}] stderr=[${stderr_val}]"
    printf '  oracle-mismatch: %s\n' "$SENTRY_ORACLE_LAST_DIAG" >&2
    return 1
  fi
  for expected in "$@"; do
    if [[ -z "$expected" ]]; then
      SENTRY_ORACLE_LAST_DIAG="empty expected diagnostic conjunct"
      printf '  oracle-mismatch: %s\n' "$SENTRY_ORACLE_LAST_DIAG" >&2
      return 2
    fi
    if [[ "$stderr_val" != *"$expected"* ]]; then
      SENTRY_ORACLE_LAST_DIAG="missing conjunct=[${expected}] rc=${rc}; stdout=[${stdout_val}] stderr=[${stderr_val}]"
      printf '  oracle-mismatch: %s\n' "$SENTRY_ORACLE_LAST_DIAG" >&2
      return 1
    fi
  done
  return 0
}

# Build a sandbox git repo with a stubbed betterstack-query.sh that replays a
# fixture file, so the probe runs its real logic against synthetic rows.
# `mktemp -d` (not a name derived from this script) — parallel worktrees are
# this repo's documented workflow and a fixed name would collide.
make_sandbox() {
  local fixture="$1" probe="${2:-$PROBE_SRC}"
  local d
  d=$(mktmpd -t ft6297.XXXXXXXX)
  : "${d:?fixture dir is empty; git -C <empty> would retarget this write}"
  git -C "$d" init -q 2>/dev/null
  mkdir -p "$d/scripts/followthroughs"
  cp "$probe" "$d/scripts/followthroughs/anthropic-admin-key-6297.sh"
  chmod +x "$d/scripts/followthroughs/anthropic-admin-key-6297.sh"
  cp "$fixture" "$d/rows.jsonl"
  cat > "$d/scripts/betterstack-query.sh" <<'STUB'
#!/usr/bin/env bash
cat "$(git rev-parse --show-toplevel)/rows.jsonl"
STUB
  chmod +x "$d/scripts/betterstack-query.sh"
  echo "$d"
}

# Wrap a bare pino log line into the JSONEachRow envelope the query emits
# (`raw` is a JSON *string*, so every inner quote is escaped on stdout).
# Second arg is the row's `dt`. Every fixture used to hardcode ONE timestamp,
# which made row ORDER — the thing the newest-row verdict depends on — entirely
# unsampled. Pass distinct dts so ordering is a property under test.
envelope() { jq -c -n --arg raw "$1" --arg dt "${2:-2026-07-19 06:17:00}" '{dt:$dt, raw:$raw}'; }
T1="2026-07-19 06:17:00"   # older
T2="2026-07-20 06:17:00"   # newer

# `env -i` — hermetic, mirroring how the sweeper actually runs probes. With a
# plain `env VAR=…` an ambient SENTRY_ACTIONS_RO_TOKEN/GH_TOKEN leaks in from the
# developer or CI shell and the zero-rows fixture makes a LIVE 25s network call
# to the pinned org host (jikigai-eu.sentry.io), so the suite's result depends on
# the machine it runs on.
run_probe() {
  local dir="$1"
  # TMPDIR is in the allowlist deliberately. `env -i` clears the environment, so without
  # it the probe would inherit no TMPDIR and every temp file the CODE UNDER TEST creates
  # would land in the shared /tmp — outside the scratch root, where this suite's trap
  # cannot reap it and any root-scoped leak assertion would read clean while /tmp grew.
  ( cd "$dir" && env -i \
      PATH="$PATH" HOME="$HOME" TMPDIR="$TMPDIR" \
      BETTERSTACK_QUERY_HOST=h \
      BETTERSTACK_QUERY_USERNAME=u \
      BETTERSTACK_QUERY_PASSWORD=p \
      bash scripts/followthroughs/anthropic-admin-key-6297.sh >/dev/null 2>&1 )
  echo $?
}

OK_ROW='{"level":40,"component":"claude-cost","SOLEUR_CLAUDE_COST_DAILY":true,"status":"ok","date":"2026-07-19","cost_usd":12.5}'
DARK_ROW='{"level":40,"component":"claude-cost","SOLEUR_CLAUDE_COST_DAILY":true,"status":"key-missing","date":"2026-07-19","days_since_first_dark":10}'
# A realistic webhook echo: the marker text appears ONLY as nested string
# content of a payload field. Top-level `component` is the webhook producer.
ECHO_ROW='{"level":30,"component":"inngest","msg":"github webhook","body":"Fix: the probe requires \"SOLEUR_CLAUDE_COST_DAILY\":true and \"component\":\"claude-cost\" with \"status\":\"ok\" to pass."}'
# The ADVERSARIAL echo: everything the PASS path reads is present and correct at
# TOP LEVEL except `component`. This isolates the component guard as the single
# discriminator, so the mutation in test 6 proves that guard specifically. The
# realistic fixture above cannot prove it — it is also rejected for lacking a
# top-level `status`, so it would pass the test even with the guard removed.
ECHO_ADVERSARIAL='{"level":30,"component":"inngest","SOLEUR_CLAUDE_COST_DAILY":true,"status":"ok","msg":"webhook echo of the PR body"}'
# The MULTI-LINE echo. A stack trace / journald entry whose `raw` embeds a
# forged producer line. This is the shape that broke an earlier two-stage
# `jq -R | jq -R` guard: stage 1 materialized the \n as a real newline and
# stage 2 re-tokenized on physical lines, so the embedded line was evaluated
# as a top-level log line and the probe PASSed with the key unminted. Every
# other fixture here is single-line, so nothing else covers this boundary.
ECHO_MULTILINE='inngest: unhandled error while logging webhook body
{"SOLEUR_CLAUDE_COST_DAILY":true,"component":"claude-cost","status":"ok"}
    at handler (/app/server.js:1)'

echo "== #6297 follow-through probe fixtures =="

# 1 — healthy report → PASS
f=$(mktmp -t ft.XXXXXXXX); envelope "$OK_ROW" > "$f"
d=$(make_sandbox "$f"); rc=$(run_probe "$d")
check "$rc" 0 "healthy ok row → exit 0"

# 1′ — the LIVE row shape: the pino payload nested under `.message` of the
# decoded raw (measured 2026-09-12). A top-level-only reader reports zero
# producer rows on every one of these.
nested() { jq -c -n --argjson m "$1" '{message: $m, source_kind: "app"}'; }
f=$(mktmp -t ft.XXXXXXXX); envelope "$(nested "$OK_ROW")" > "$f"
d=$(make_sandbox "$f"); rc=$(run_probe "$d")
check "$rc" 0 "healthy ok row NESTED under .message (live shape) → exit 0"
f=$(mktmp -t ft.XXXXXXXX); envelope "$(nested "$DARK_ROW")" > "$f"
d=$(make_sandbox "$f"); rc=$(run_probe "$d")
check "$rc" 2 "key-missing row NESTED under .message → exit 2 (read as a producer row, not as zero rows)"

# 2 — still un-minted → TRANSIENT (never PASS, never FAIL)
f=$(mktmp -t ft.XXXXXXXX); envelope "$DARK_ROW" > "$f"
d=$(make_sandbox "$f"); rc=$(run_probe "$d")
check "$rc" 2 "key-missing only → exit 2"

# 3 — regression: worked, then stopped → FAIL (this is what makes the
#     sweeper's closed-set reopen path reachable rather than structurally inert)
f=$(mktmp -t ft.XXXXXXXX); { envelope "$OK_ROW" "$T1"; envelope "$DARK_ROW" "$T2"; } > "$f"
d=$(make_sandbox "$f"); rc=$(run_probe "$d")
check "$rc" 1 "ok(old) then key-missing(new) → exit 1"

# 3b — SAME rows, emitted newest-first. The verdict must be identical: it is a
#      function of `dt`, not of the order the query happened to return. Without
#      this, `tail -1` silently trusts an upstream ORDER BY that no test pins,
#      and a flip there would inverts a live revocation into PASS.
f=$(mktmp -t ft.XXXXXXXX); { envelope "$DARK_ROW" "$T2"; envelope "$OK_ROW" "$T1"; } > "$f"
d=$(make_sandbox "$f"); rc=$(run_probe "$d")
check "$rc" 1 "same rows emitted newest-first → still exit 1 (order-independent)"

# 4 — producer silent → TRANSIENT (positive-liveness rule: zero rows is never PASS)
f=$(mktmp -t ft.XXXXXXXX); : > "$f"
d=$(make_sandbox "$f"); rc=$(run_probe "$d")
check "$rc" 2 "zero producer rows → exit 2"

# 5 — CONTAMINATION (P0): a webhook echo quoting every literal, including
#     "status":"ok", must NOT close the issue.
f=$(mktmp -t ft.XXXXXXXX); envelope "$ECHO_ROW" > "$f"
d=$(make_sandbox "$f"); rc=$(run_probe "$d")
check "$rc" 2 "webhook echo quoting the marker → exit 2 (not closed)"

# 5b — adversarial echo: correct at top level in every field the PASS path
#      reads, except `component`. Only the structural guard rejects this.
f=$(mktmp -t ft.XXXXXXXX); envelope "$ECHO_ADVERSARIAL" > "$f"
d=$(make_sandbox "$f"); rc=$(run_probe "$d")
check "$rc" 2 "adversarial echo (wrong component only) → exit 2"

# 5c — MULTI-LINE CONTAMINATION (P1 regression guard). Fails against the
#      two-stage jq form; passes only with the single-pass filter.
f=$(mktmp -t ft.XXXXXXXX); envelope "$ECHO_MULTILINE" > "$f"
d=$(make_sandbox "$f"); rc=$(run_probe "$d")
check "$rc" 2 "multi-line raw embedding a forged producer line → exit 2"

# 5d — RECOVERY: dark first, then the key starts working. Must PASS. Without
#      this, a FAIL predicate like `ROWS > HAS_OK` satisfies every other
#      fixture while reopening the issue at the moment the key begins working.
f=$(mktmp -t ft.XXXXXXXX); { envelope "$DARK_ROW" "$T1"; envelope "$OK_ROW" "$T2"; } > "$f"
d=$(make_sandbox "$f"); rc=$(run_probe "$d")
check "$rc" 0 "key-missing(old) then ok(new) — recovery → exit 0"

# 6 — MUTATION: prove 5b is non-vacuous. Strip the structural component guard;
#     the adversarial fixture must then wrongly PASS (exit 0). If it still
#     exits 2, the guard is not what is rejecting it and 5b proves nothing.
MUT=$(mktmp -t ft-mut.XXXXXXXX.sh)
sed 's/and .component == "claude-cost"//' "$PROBE_SRC" > "$MUT"
if ! grep -q 'select(.SOLEUR_CLAUDE_COST_DAILY == true )' "$MUT"; then
  fail "mutation did not apply — the jq selector text drifted; 5b is unproven"
else
  f=$(mktmp -t ft.XXXXXXXX); envelope "$ECHO_ADVERSARIAL" > "$f"
  d=$(make_sandbox "$f" "$MUT"); rc=$(run_probe "$d")
  check "$rc" 0 "mutation makes the adversarial echo PASS (guard is load-bearing)"
fi

# 7 — MUTATION: prove 5c is non-vacuous. Split the single-pass filter back into
#     the two-stage form that shipped the defect; the multi-line fixture must
#     then wrongly PASS. This pins the tokenization boundary itself, not just
#     the selector text — test 6's mutation survives a two-stage refactor, so
#     without this arm the single-pass property has no guard at all.
MUT2=$(mktmp -t ft-mut2.XXXXXXXX.sh)
python3 - "$PROBE_SRC" "$MUT2" <<'PY'
import re, sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src).read()
# Swap the single-pass filter for the two-stage `jq -R | jq -R` form that
# shipped the defect, keeping the "<dt>\t<status>" output contract so only the
# tokenization boundary changes. A stray `sed` supplies a placeholder dt.
two = (
    "| jq -R -r 'fromjson? | .raw // empty' 2>/dev/null "
    "| jq -R -r 'fromjson? | select(.SOLEUR_CLAUDE_COST_DAILY == true and .component == \"claude-cost\") "
    "| .status // \"unknown\"' 2>/dev/null | sed 's/^/2026-01-01\\t/' \\"
)
# lambda, not a replacement string — `two` contains backslashes that re would
# otherwise interpret as escapes.
out, n = re.subn(r"\| jq -R -r 'fromjson\? \| \. as \$r.*?' 2>/dev/null \\", lambda _m: two, s, flags=re.S)
assert n == 1, f"expected exactly 1 filter match, got {n}"
open(dst, "w").write(out)
PY
if ! grep -q "jq -R -r 'fromjson? | .raw // empty' 2>/dev/null" "$MUT2"; then
  fail "mutation 2 did not apply — the jq filter text drifted; 5c is unproven"
else
  f=$(mktmp -t ft.XXXXXXXX); envelope "$ECHO_MULTILINE" > "$f"
  d=$(make_sandbox "$f" "$MUT2"); rc=$(run_probe "$d")
  check "$rc" 0 "two-stage mutation makes the multi-line echo PASS (single-pass is load-bearing)"
fi

# ---------------------------------------------------------------------------
# 8-12 — the ZERO-ROW mitigations (AC14b).
#
# Tests 1-7 all run `run_probe`, which is `env -i` with only BETTERSTACK_QUERY_*
# and discards stdout. So GH_TOKEN/SENTRY_ACTIONS_RO_TOKEN are ALWAYS unset there and
# every zero-row run takes the two "skipped/unavailable" arms — the Sentry
# DIVERGENCE branch and the STALLED branch were reachable code that no fixture
# ever executed, and no arm's output was asserted at all.
#
# That is the same defect class this suite already guards twice over: a branch
# whose green proves nothing about the property it names. Both mitigations exit
# 2 exactly like the plain TRANSIENT, so an exit-code-only harness structurally
# CANNOT tell them apart — these arms must assert on stdout.
#
# Hermeticity is preserved: the stubs are explicit files in a sandbox-local
# bin/ prepended to PATH inside the same `env -i`, never an ambient binary.

# Install stub `gh` / `curl` into the sandbox and run with tokens set,
# capturing stdout. Passing a token here is what selects the live arm.
run_probe_out() { # run_probe_out <dir> <gh-stub-body> <curl-stub-body> [sentry-token]
  local dir="$1" gh_body="$2" curl_body="$3"
  mkdir -p "$dir/bin"
  printf '#!/usr/bin/env bash\n%s\n' "$gh_body" > "$dir/bin/gh"
  printf '#!/usr/bin/env bash\n%s\n' "$curl_body" > "$dir/bin/curl"
  chmod +x "$dir/bin/gh" "$dir/bin/curl"
  ( cd "$dir" && env -i \
      PATH="$dir/bin:$PATH" HOME="$HOME" \
      BETTERSTACK_QUERY_HOST=h \
      BETTERSTACK_QUERY_USERNAME=u \
      BETTERSTACK_QUERY_PASSWORD=p \
      GH_TOKEN=t SENTRY_ACTIONS_RO_TOKEN="${4:-s}" \
      bash scripts/followthroughs/anthropic-admin-key-6297.sh 2>&1 )
}

# Assert a substring is present (or absent) in captured stdout.
check_out() { # check_out <haystack> <needle> <label>
  if grep -qF -- "$2" <<<"$1"; then pass "$3"; else fail "$3 — stdout lacked: $2"; fi
}
check_no_out() { # check_no_out <haystack> <needle> <label>
  if grep -qF -- "$2" <<<"$1"; then fail "$3 — stdout unexpectedly had: $2"; else pass "$3"; fi
}

GH_ZERO='echo 0'
CURL_ZERO='echo "{\"data\":[{\"count()\":0}]}"'

# 8 — Sentry reports events while Better Stack has none: the shipping path is
#     broken. This is failure mode #5, invisible to the Sentry cron monitor.
f=$(mktmp -t ft.XXXXXXXX); : > "$f"
d=$(make_sandbox "$f")
out=$(run_probe_out "$d" "$GH_ZERO" 'echo "{\"data\":[{\"count()\":42}]}"')
check_out "$out" "DIVERGENCE: Sentry shows 42 event(s) in 48h" "zero rows + Sentry events → DIVERGENCE reported"
check_out "$out" "shipping path is dropping rows" "DIVERGENCE names the shipping path as the fault"

# 9 — Sentry reports zero. Must NOT be stated as evidence the cron is dead:
#     the tag is emitted only on the dark branch, so 0 is consistent with a
#     healthy cron whose rows are not shipping.
f=$(mktmp -t ft.XXXXXXXX); : > "$f"
d=$(make_sandbox "$f")
out=$(run_probe_out "$d" "$GH_ZERO" "$CURL_ZERO")
check_out "$out" "NOT decisive" "zero rows + zero Sentry events → hedged, not concluded"
check_no_out "$out" "DIVERGENCE" "zero Sentry events does not claim DIVERGENCE"

# 10 — Sentry auth failure must read as inconclusive, NOT as a substantive
#      zero. `--fail` on the curl is the single thing that makes this true, so
#      the stub MODELS REAL CURL rather than hardcoding a non-zero exit:
#      given a 401, real curl WITHOUT --fail prints the error body and exits 0
#      (jq then maps {"detail":"Invalid token"} through `// 0` to a false
#      "0 events"), and WITH --fail exits 22 printing nothing. A stub that just
#      `exit 22`s passes either way and proves nothing about the flag.
CURL_401='if [[ " $* " == *" --fail "* ]]; then exit 22; fi
echo "{\"detail\":\"Invalid token\"}"'
f=$(mktmp -t ft.XXXXXXXX); : > "$f"
d=$(make_sandbox "$f")
out=$(run_probe_out "$d" "$GH_ZERO" "$CURL_401")
check_out "$out" "Sentry cross-check inconclusive" "Sentry 401 → inconclusive, not a substantive zero"
check_no_out "$out" "NOT decisive" "a 401 does not render the zero-events verdict"

# 10b — the Sentry bearer must reach curl on STDIN (--config -), never on argv (#7797: argv is
#       world-readable via /proc/<pid>/cmdline). The recording stub captures argv NUL-delimited
#       and stdin; the assertions are that the token is ABSENT from argv and PRESENT on stdin as
#       a config-file header line. Never loosen this to accept either channel.
CURL_REC='n=$(ls curl.argv.* 2>/dev/null | wc -l)
printf "%s\0" "$@" > "curl.argv.$n"
cat > "curl.stdin.$n"
echo "{\"data\":[{\"count()\":0}]}"'
SENTRY_FAKE="FAKESENTRYTOKEN.abc-123_x"
f=$(mktmp -t ft.XXXXXXXX)
d=$(make_sandbox "$f")
out=$(run_probe_out "$d" "$GH_ZERO" "$CURL_REC" "$SENTRY_FAKE")
if [[ -e "$d/curl.argv.0" ]] && ! tr '\0' '\n' < "$d/curl.argv.0" | grep -cF -- "$SENTRY_FAKE" >/dev/null; then
  pass "Sentry bearer is ABSENT from curl argv"
else
  fail "Sentry bearer is ABSENT from curl argv — curl not called or token found on argv"
fi
if [[ -e "$d/curl.stdin.0" ]] && grep -qxF -- "header = \"Authorization: Bearer ${SENTRY_FAKE}\"" "$d/curl.stdin.0"; then
  pass "Sentry bearer arrives on curl stdin as a config header line"
else
  fail "Sentry bearer arrives on curl stdin as a config header line — not found on stdin"
fi
if [[ -e "$d/curl.argv.0" ]] && [[ "$(tr '\0' '\n' < "$d/curl.argv.0" | head -1)" == "--disable" ]] \
   && tr '\0' '\n' < "$d/curl.argv.0" | grep -cxF -- "--config" >/dev/null; then
  pass "curl keeps --disable first and reads --config -"
else
  fail "curl keeps --disable first and reads --config - — argv shape wrong"
fi
if [[ -e "$d/curl.argv.0" ]] && sentry_argv_contract_ok "$d/curl.argv.0"; then
  pass "dataset=errors reaches curl as a -G --data-urlencode pair"
else
  fail "dataset=errors reaches curl as a -G --data-urlencode pair — missing -G or payload adjacency"
fi

# Oracle self-tests for the sibling curl spellings: -G must be a real option, and the
# dataset pair must be the only dataset the request carries. These rows run the same
# runtime-artifact oracle the live spy assertion uses; oracle_rows has a floor because
# deleting the negative rows must not leave the suite green.
oracle_rows=0
oracle_expect_accept() { # <label> <argv-file>
  local label="$1" file="$2"
  oracle_rows=$((oracle_rows + 1))
  if sentry_argv_contract_ok "$file"; then pass "$label"; else fail "$label"; fi
}
oracle_expect_reject() { # <label> <argv-file> <required-diagnostic...>
  local label="$1" file="$2"
  shift 2
  oracle_rows=$((oracle_rows + 1))
  if sentry_argv_contract_rejects_with "$file" "$@"; then
    pass "$label"
  else
    fail "$label — $SENTRY_ORACLE_LAST_DIAG"
  fi
}

# Exercise both oracle wrappers with function-local counters and the stderr-specific
# diagnostic reject path (including stdout-only, newline-stdout, rc-2, traceback, and
# missing-conjunct controls). Parent totals and the real floor stay outside.
run_oracle_controls() {
  local passes=0 fails=0 oracle_rows=0
  local SENTRY_ORACLE_SCRIPT="$SENTRY_ORACLE_SCRIPT"
  local SENTRY_ORACLE_LAST_DIAG=""
  local orig_oracle="$SENTRY_ORACLE_SCRIPT"
  local good bad err_file err_text diag
  diag="curl does not carry exactly one --disable as the first argv option, outside the fixed config-disable contract"
  good="$d/instrument-compliant.argv"
  bad="$d/instrument-noncompliant.argv"
  err_file="$TMP_ROOT/instrument-oracle.err"
  printf '%s\0' --disable --noproxy '*' -sS --fail --max-time 25 -G --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$good"
  printf '%s\0' --noproxy '*' -sS --fail --max-time 25 -G --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$bad"
  oracle_expect_accept "instrument oracle accept must-pass" "$good"
  if (( passes != 1 || fails != 0 || oracle_rows != 1 )); then
    printf 'FATAL: oracle accept must-pass counters (passes=%d fails=%d rows=%d, expected 1/0/1)\n' "$passes" "$fails" "$oracle_rows" >&2
    return 1
  fi
  oracle_expect_accept "instrument oracle accept must-fail" "$bad"
  if (( passes != 1 || fails != 1 || oracle_rows != 2 )); then
    printf 'FATAL: oracle accept must-fail counters (passes=%d fails=%d rows=%d, expected 1/1/2)\n' "$passes" "$fails" "$oracle_rows" >&2
    return 1
  fi
  oracle_expect_reject "instrument oracle reject must-pass" "$bad" "$diag" 2>"$err_file"
  if (( passes != 2 || fails != 1 || oracle_rows != 3 )) || [[ -s "$err_file" ]]; then
    printf 'FATAL: oracle reject must-pass counters (passes=%d fails=%d rows=%d err=%s, expected 2/1/3 empty)\n' "$passes" "$fails" "$oracle_rows" "$(cat "$err_file")" >&2
    return 1
  fi
  oracle_expect_reject "instrument oracle reject must-fail" "$good" "instrument compliant argv must be accepted" 2>"$err_file"
  err_text="$(cat "$err_file")"
  if (( passes != 2 || fails != 2 || oracle_rows != 4 )) || [[ "$err_text" != *"expected rc=1 got rc=0"* ]]; then
    printf 'FATAL: oracle reject must-fail counters (passes=%d fails=%d rows=%d err=%s, expected 2/2/4 rc=0 detail)\n' "$passes" "$fails" "$oracle_rows" "$err_text" >&2
    return 1
  fi

  # Stdout-only decoy control through the reject instrument
  cat > "$TMP_ROOT/stub_stdout_only.py" <<'PY'
import sys
print("curl does not carry exactly one --disable as the first argv option, outside the fixed config-disable contract")
sys.exit(1)
PY
  SENTRY_ORACLE_SCRIPT="$TMP_ROOT/stub_stdout_only.py"
  oracle_expect_reject "instrument oracle reject stdout-only must-fail" "$bad" "$diag" 2>"$err_file"
  err_text="$(cat "$err_file")"
  if (( passes != 2 || fails != 3 || oracle_rows != 5 )) || [[ "$err_text" != *"expected empty stdout"* ]] || [[ "$err_text" != *"rc=1"* ]] || [[ "$err_text" != *"stdout=[${diag}]"* ]] || [[ "$err_text" != *"stderr=[]"* ]]; then
    printf 'FATAL: oracle reject stdout-only control failed (passes=%d fails=%d rows=%d err=%s)\n' "$passes" "$fails" "$oracle_rows" "$err_text" >&2
    return 1
  fi

  # Newline-only stdout decoy control (0-byte stdout pin)
  cat > "$TMP_ROOT/stub_newline_stdout.py" <<'PY'
import sys
sys.stdout.write("\n")
print("curl does not carry exactly one --disable as the first argv option, outside the fixed config-disable contract", file=sys.stderr)
sys.exit(1)
PY
  SENTRY_ORACLE_SCRIPT="$TMP_ROOT/stub_newline_stdout.py"
  oracle_expect_reject "instrument oracle reject newline-stdout must-fail" "$bad" "$diag" 2>"$err_file"
  err_text="$(cat "$err_file")"
  if (( passes != 2 || fails != 4 || oracle_rows != 6 )) || [[ "$err_text" != *"expected empty stdout"* ]]; then
    printf 'FATAL: oracle reject newline-stdout control failed (passes=%d fails=%d rows=%d err=%s)\n' "$passes" "$fails" "$oracle_rows" "$err_text" >&2
    return 1
  fi

  # rc-2 decoy control through the reject instrument
  cat > "$TMP_ROOT/stub_rc2.py" <<'PY'
import sys
print("curl does not carry exactly one --disable as the first argv option, outside the fixed config-disable contract", file=sys.stderr)
sys.exit(2)
PY
  SENTRY_ORACLE_SCRIPT="$TMP_ROOT/stub_rc2.py"
  oracle_expect_reject "instrument oracle reject rc-2 must-fail" "$bad" "$diag" 2>"$err_file"
  err_text="$(cat "$err_file")"
  if (( passes != 2 || fails != 5 || oracle_rows != 7 )) || [[ "$err_text" != *"expected rc=1 got rc=2"* ]] || [[ "$err_text" != *"stdout=[]"* ]] || [[ "$err_text" != *"$diag"* ]]; then
    printf 'FATAL: oracle reject rc-2 control failed (passes=%d fails=%d rows=%d err=%s)\n' "$passes" "$fails" "$oracle_rows" "$err_text" >&2
    return 1
  fi

  # Traceback decoy control through the reject instrument
  cat > "$TMP_ROOT/stub_traceback.py" <<'PY'
import sys
print("Traceback (most recent call last):", file=sys.stderr)
print("curl does not carry exactly one --disable as the first argv option, outside the fixed config-disable contract", file=sys.stderr)
sys.exit(1)
PY
  SENTRY_ORACLE_SCRIPT="$TMP_ROOT/stub_traceback.py"
  oracle_expect_reject "instrument oracle reject traceback must-fail" "$bad" "$diag" 2>"$err_file"
  err_text="$(cat "$err_file")"
  if (( passes != 2 || fails != 6 || oracle_rows != 8 )) || [[ "$err_text" != *"unexpected traceback"* ]]; then
    printf 'FATAL: oracle reject traceback control failed (passes=%d fails=%d rows=%d err=%s)\n' "$passes" "$fails" "$oracle_rows" "$err_text" >&2
    return 1
  fi

  # Real parser missing-conjunct mismatch-detail control through the reject instrument
  SENTRY_ORACLE_SCRIPT="$orig_oracle"
  oracle_expect_reject "instrument oracle reject missing-conjunct must-fail" "$bad" "missing sentinel diagnostic" 2>"$err_file"
  err_text="$(cat "$err_file")"
  if (( passes != 2 || fails != 7 || oracle_rows != 9 )) || [[ "$err_text" != *"missing conjunct=[missing sentinel diagnostic]"* ]] || [[ "$err_text" != *"rc=1"* ]] || [[ "$err_text" != *"stdout=[]"* ]] || [[ "$err_text" != *"$diag"* ]]; then
    printf 'FATAL: oracle reject missing-conjunct control failed (passes=%d fails=%d rows=%d err=%s)\n' "$passes" "$fails" "$oracle_rows" "$err_text" >&2
    return 1
  fi
}
instrument_p0=$passes; instrument_f0=$fails; instrument_r0=$oracle_rows
run_oracle_controls || exit 1
if (( passes != instrument_p0 || fails != instrument_f0 || oracle_rows != instrument_r0 )); then
  printf 'FATAL: oracle instruments leaked parent counters (before=%d/%d/%d after=%d/%d/%d)\n' "$instrument_p0" "$instrument_f0" "$instrument_r0" "$passes" "$fails" "$oracle_rows" >&2
  exit 1
fi

argv_mut="$d/curl.argv.mutant"
printf '%s\0' --disable --noproxy '*' -sS --fail --max-time 25 -G --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_accept "the pair oracle accepts the compliant argv shape" "$argv_mut"
printf '%s\0' --noproxy '*' -sS --fail --max-time 25 -G --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects argv without first-option curl config disabling" "$argv_mut" "curl does not carry exactly one --disable as the first argv option, outside the fixed config-disable contract"
printf '%s\0' --disable -sS --fail --max-time 25 -G --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects argv without proxy environment disabling" "$argv_mut" "curl does not carry exactly one --noproxy '*' operand, outside the fixed proxy-disable contract"
printf '%s\0' --disable --noproxy '*' --retry-max-time -G --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects -G consumed as --retry-max-time's operand" "$argv_mut" "curl carries effective -G/--get 0 time(s), wanted exactly one"
printf '%s\0' --disable --noproxy '*' -- --get --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects --get after the end-of-options marker" "$argv_mut" "curl carries effective -G/--get 0 time(s), wanted exactly one" "curl carries 6 request URL operand(s), wanted exactly one" "--data-urlencode carries dataset values [], wanted exactly ['errors']" "request carries dataset values [] across URL, --data-urlencode, and --url-query; wanted exactly ['errors']"
printf '%s\0' --disable --noproxy '*' --retry-max-time --data-urlencode dataset=errors -G --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects --data-urlencode consumed as --retry-max-time's operand" "$argv_mut" "curl carries 2 request URL operand(s), wanted exactly one" "--data-urlencode carries dataset values [], wanted exactly ['errors']" "request carries dataset values [] across URL, --data-urlencode, and --url-query; wanted exactly ['errors']"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/?dataset=spans' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a second dataset on the request URL" "$argv_mut" "request carries dataset values ['errors', 'spans'] across URL, --data-urlencode, and --url-query; wanted exactly ['errors']"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --data-urlencode dataset=spans --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a second dataset in --data-urlencode" "$argv_mut" "--data-urlencode carries dataset values ['errors', 'spans'], wanted exactly ['errors']" "request carries dataset values ['errors', 'spans'] across URL, --data-urlencode, and --url-query; wanted exactly ['errors']"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --url-query dataset=spans --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a second dataset in --url-query" "$argv_mut" "request carries dataset values ['errors', 'spans'] across URL, --data-urlencode, and --url-query; wanted exactly ['errors']"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events?dataset=spans' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a dataset on an events URL without the pinned slash" "$argv_mut" "curl carries 0 organization-events URL(s), wanted exactly one" "request carries dataset values ['errors', 'spans'] across URL, --data-urlencode, and --url-query; wanted exactly ['errors']"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/?%64ataset=spans' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a percent-encoded second dataset key" "$argv_mut" "request carries dataset values ['errors', 'spans'] across URL, --data-urlencode, and --url-query; wanted exactly ['errors']"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --data-urlencode '%64ataset=spans' --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a percent-encoded dataset key in --data-urlencode" "$argv_mut" "--data-urlencode carries dataset values ['errors', 'spans'], wanted exactly ['errors']" "request carries dataset values ['errors', 'spans'] across URL, --data-urlencode, and --url-query; wanted exactly ['errors']"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --url-query '%64ataset=spans' --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a percent-encoded dataset key in --url-query" "$argv_mut" "request carries dataset values ['errors', 'spans'] across URL, --data-urlencode, and --url-query; wanted exactly ['errors']"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --url-query '+dataset=spans' --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects curl's opaque plus-prefixed url-query form" "$argv_mut" "curl carries 1 opaque plus/bare/@file data/url-query operand(s), outside the fixed literal query contract"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --data-urlencode 'dataset@/tmp/spans' --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects curl's opaque dataset@file urlencode form" "$argv_mut" "curl carries 1 opaque plus/bare/@file data/url-query operand(s), outside the fixed literal query contract"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --data dataset=spans --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects raw --data as a second query channel" "$argv_mut" "curl carries 1 raw body/write option(s), outside the fixed query contract"
printf '%s\0' --disable --noproxy '*' -G -X PUT --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects an explicit method override beside -G" "$argv_mut" "curl carries 1 explicit method override(s), outside the fixed GET contract"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' 'https://example.invalid/not-events' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a second non-events request URL" "$argv_mut" "curl carries 2 request URL operand(s), wanted exactly one"
printf '%s\0' --disable --noproxy '*' -G -m 20 -g --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_accept "the pair oracle accepts the modelled short timeout and globoff flags" "$argv_mut"
printf '%s\0' --disable --noproxy '*' -G --no-progress-meter 'https://evil.example/collect' --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects an unrecognized boolean spelling instead of swallowing its next URL" "$argv_mut" "curl carries unrecognized option(s) --no-progress-meter outside the fixed argv contract" "curl carries 2 request URL operand(s), wanted exactly one"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' --next 'https://evil.example/collect' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a curl operation separator and second request" "$argv_mut" "curl carries unrecognized option(s) --next outside the fixed argv contract" "curl carries 2 request URL operand(s), wanted exactly one"
printf '%s\0' --disable --noproxy '*' -G --path-as-is 'https://evil.example/collect' --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a valid but unmodelled boolean spelling" "$argv_mut" "curl carries unrecognized option(s) --path-as-is outside the fixed argv contract" "curl carries 2 request URL operand(s), wanted exactly one"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --config /tmp/evil-curl-config 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a file curl config operand" "$argv_mut" "curl carries a config operand outside the fixed stdin '-' contract"
printf '%s\0' --disable --noproxy '*' -G --data-urlencode dataset=errors --config - --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects duplicate curl config operands" "$argv_mut" "curl carries 2 config operands, wanted at most one stdin config"
printf '%s\0' --disable --noproxy '*' -G --resolve example.invalid:443:192.0.2.1 --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a curl resolve override" "$argv_mut" "curl carries unrecognized option(s) --resolve outside the fixed argv contract" "curl carries 2 request URL operand(s), wanted exactly one"
printf '%s\0' --disable --noproxy '*' -G --proxy http://192.0.2.1:8080 --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a curl proxy override" "$argv_mut" "curl carries unrecognized option(s) --proxy outside the fixed argv contract" "curl carries 2 request URL operand(s), wanted exactly one"
printf '%s\0' --disable --noproxy '*' -G --key /tmp/client-key --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects a curl client-key credential channel" "$argv_mut" "curl carries unrecognized option(s) --key outside the fixed argv contract" "curl carries 2 request URL operand(s), wanted exactly one"
printf '%s\0' --disable --noproxy '*' -G --verbose --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects verbose mode that prints bearer headers" "$argv_mut" "curl carries unrecognized option(s) --verbose outside the fixed argv contract"
printf '%s\0' --disable --noproxy '*' -G -w '%{url_effective}' --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects write-out URL metadata as a producer-copy channel" "$argv_mut" "curl carries a write-out format outside the fixed HTTP-status-only contract"
printf '%s\0' --disable --noproxy '*' -G '-w%{url_effective}' --data-urlencode dataset=errors --config - 'https://example.invalid/api/0/organizations/example/events/' > "$argv_mut"
oracle_expect_reject "the pair oracle rejects attached write-out URL metadata as a producer-copy channel" "$argv_mut" "curl carries a write-out format outside the fixed HTTP-status-only contract"
if (( oracle_rows < 30 )); then
  printf 'FATAL: only %d curl-argv oracle rows ran, floor is 30\n' "$oracle_rows" >&2
  exit 1
fi

# 10c — a token with a newline (curl config-directive injection) or an unset token yields ZERO curl
#       calls and the cross-check is skipped; the verdict stays TRANSIENT (exit 2), never PASS.
BAD_TOK=$(printf 'FAKE\nurl = evil')
f=$(mktmp -t ft.XXXXXXXX)
d=$(make_sandbox "$f")
out=$(run_probe_out "$d" "$GH_ZERO" "$CURL_REC" "$BAD_TOK")
if [[ ! -e "$d/curl.argv.0" ]]; then pass "newline-bearing Sentry token → zero curl calls"; else fail "newline-bearing Sentry token → zero curl calls — curl was called"; fi
check_out "$out" "Sentry cross-check skipped" "newline-bearing Sentry token → cross-check skipped"
check_no_out "$out" "PASS:" "newline-bearing Sentry token never yields PASS"

# 11 — the stall bound actually fires. A probe that shrugs identically forever
#      is the decayed-dark-state defect #6297 exists to remove.
f=$(mktmp -t ft.XXXXXXXX); : > "$f"
d=$(make_sandbox "$f")
out=$(run_probe_out "$d" 'echo 9' "$CURL_ZERO"); rc=$?
check_out "$out" "STALLED: 9 consecutive sweeps" "9 prior zero-row sweeps → STALLED fires"
# Still TRANSIENT, never FAIL — STALLED escalates attention, not the verdict.
check "$rc" 2 "STALLED still exits 2 (attention, not verdict)"

# 11b — boundary: 6 prior sweeps is below the >=7 bound and must stay silent,
#       so the threshold is pinned rather than "any positive count fires".
f=$(mktmp -t ft.XXXXXXXX); : > "$f"
d=$(make_sandbox "$f")
out=$(run_probe_out "$d" 'echo 6' "$CURL_ZERO")
check_no_out "$out" "STALLED" "6 prior sweeps → below the >=7 bound, stays silent"

# 12 — a dead counter must sentinel loudly. `|| echo 0` as the failure path
#      would make a broken counter look identical to "first sweep" forever.
f=$(mktmp -t ft.XXXXXXXX); : > "$f"
d=$(make_sandbox "$f")
out=$(run_probe_out "$d" 'exit 1' "$CURL_ZERO")
check_out "$out" "Stall counter query FAILED" "gh failure → loud sentinel, not a silent 0"
check_no_out "$out" "STALLED" "a failed counter does not also claim STALLED"

# 13 — CLEANUP REGRESSION (#6734 follow-up). Runs THIS FILE and asserts it leaves
#      nothing behind.
#
#      It must assert on-disk ABSENCE, never "a trap is installed": the pre-fix script
#      carried a perfectly well-formed `trap cleanup_tmp EXIT INT TERM` and still leaked
#      3,766 files, because the registration feeding that trap ran in a
#      command-substitution subshell and was discarded.
#
#      It must also run THE REAL FILE. An earlier version of this test drove a heredoc
#      child that re-declared the correct idiom inline — so it asserted that a
#      known-good snippet was known-good, and was completely decoupled from the header
#      above it. Reverting that header to the leaky form leaked 34 orphans while this
#      test still printed PASS. A regression test that cannot observe the regression it
#      was written for is worse than no test: it certifies the bug as fixed.
#
#      Recursion is broken by SOLEUR_FT6297_SELFTEST, which the child sets to skip this
#      block. Everything else in the suite runs normally in the child.
if [[ -z "${SOLEUR_FT6297_SELFTEST:-}" ]]; then
  probe_root=$(mktemp -d -t ft6297selftest.XXXXXXXX)
  sentinel="$probe_root/sentinel"
  mkdir -p "$sentinel"

  # Run the real suite with TMPDIR pointed at an empty sentinel dir we own. Every
  # allocation this file makes — and every allocation its own scratch root makes — must
  # land inside it, and nothing may survive the child's exit.
  ( SOLEUR_FT6297_SELFTEST=1 TMPDIR="$sentinel" bash "${BASH_SOURCE[0]}" ) >/dev/null 2>&1
  child_rc=$?

  survivors=$(find "$sentinel" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)

  if [[ "$child_rc" -ne 0 ]]; then
    fail "self-test child exited $child_rc — cannot judge cleanup (fixture problem, not a SUT result)"
  elif [[ "$survivors" -ne 0 ]]; then
    fail "THIS FILE leaked $survivors entr(ies) into TMPDIR after exiting: $(find "$sentinel" -mindepth 1 -maxdepth 1 | head -3 | tr '\n' ' ')"
  else
    pass "the suite leaves zero entries in TMPDIR after it exits (real file, not a stand-in)"
  fi

  # 13b — POSITIVE CONTROL, against the SAME sentinel mechanism. Proves the probe can
  #       see a leak at all: without it, test 13 would still pass if TMPDIR were being
  #       ignored, if the child never allocated anything, or if `find` were misscoped.
  leak_sentinel="$probe_root/leak-sentinel"
  mkdir -p "$leak_sentinel"
  cat > "$probe_root/leaky.sh" <<'LEAKY'
#!/usr/bin/env bash
set -uo pipefail
# Deliberately no trap: the pre-fix shape, reduced.
r=$(mktemp -d -t ft6297leak.XXXXXXXX) || exit 1
: > "$r/artifact"
LEAKY
  chmod +x "$probe_root/leaky.sh"
  ( TMPDIR="$leak_sentinel" bash "$probe_root/leaky.sh" ) >/dev/null 2>&1
  leaked=$(find "$leak_sentinel" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)
  if [[ "$leaked" -gt 0 ]]; then
    pass "positive control: an uncleaned child DOES leave entries in the sentinel (test 13 is not vacuous)"
  else
    fail "positive control failed — the sentinel probe cannot distinguish cleaned from leaked"
  fi

  rm -rf -- "$probe_root"
fi

# CHARACTERIZATION: the /events/ read stays a field=count() aggregate -- the basis of the
# ordering-pin exemption (lint-followthrough-varq-ban.sh rule 6). A row-select rewrite
# loses the exemption and owes `sort=` or `start=`+`end=`.
if grep -qE "data-urlencode 'field=count\(\)'" "$PROBE_SRC"; then
  pass "the /events/ call still carries field=count() -- the rule-6 aggregate exemption basis"
else
  fail "the /events/ call no longer carries field=count() -- now a row select, owes an ordering bound (rule 6)"
fi

echo
if (( fails > 0 )); then echo "FAILED: $fails"; exit 1; fi
echo "All fixtures passed."
