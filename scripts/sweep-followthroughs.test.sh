#!/usr/bin/env bash
# Tests for scripts/sweep-followthroughs.sh hardening (issue #4193).
#
# Covers the three gaps surfaced by multi-agent review of PR #4191:
#   T1 (Gap 1, HIGH):   realpath canonicalization rejects `..` traversal that
#                       a bare case-glob prefix-match would accept.
#   T2 (Gap 2, MEDIUM): multi-directive bodies honor the FIRST directive only
#                       and emit the warning the line-35 comment promises.
#   T3 (Gap 3, LOW):    awk start-range is anchored to column 1, so a directive
#                       embedded mid-prose does not parse.
#   T4 (regression):    canonical single-directive body at column 1 still
#                       parses and runs to completion (DRY_RUN=1).
#
# Each test runs in its own tmpdir with a stubbed `gh` on PATH, so no real
# GitHub API call is ever attempted.
#
# Run: bash scripts/sweep-followthroughs.test.sh

set -euo pipefail

# Portability: T1's realpath canonicalization assertion requires the
# `--relative-to` flag (uutils 0.8.0 / GNU coreutils ≥8.23). A missing tool is
# UNRESOLVED (exit 3), never a green SKIP — the suite asserted nothing (#8773).
command -v realpath >/dev/null 2>&1 || { echo "UNRESOLVED: realpath missing — this suite asserted nothing; install realpath"; exit 3; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/sweep-followthroughs.sh"

PASS=0
# One owning trap for every tempfile/tempdir this suite allocates (ADR-129,
# lint-trap-tempfile-ownership rule (c)). setup_tmpdir roots and per-row fixtures all live
# under it, so a suite that dies mid-row leaks nothing.
SUITE_TMP=$(mktemp -d)
trap 'rm -rf "$SUITE_TMP"' EXIT
declare -a FAILURES=()   # append-only ledger the verdict reads; see the instrument self-test
FAIL=0
TOTAL=0

# ADR-193 shape: pass()/fail() are the TERMINAL verdict helpers and move ONLY the verdict
# counters; the assert_* wrappers move TOTAL (the case counter) at the call site. Stubbing
# a verdict helper therefore drops the verdict WITHOUT dropping its count, and the
# conservation identity at the bottom catches it.
pass() { PASS=$((PASS + 1)); echo "PASS: $1"; }
# TOTAL is deliberately NOT incremented here. A case counter moved inside a verdict helper
# makes the conservation identity a tautology, and `scripts/guard-vacuity-floor.test.sh`
# rejects exactly that shape -- measured: it caught this file the moment the increment moved
# in. The six DIRECT `fail "...mutation did not land..."` call sites therefore carry their own
# `TOTAL=$((TOTAL + 1));` prefix, at the CALL SITE, the same discipline the assert helpers use.
# Before that, a fired landing check skewed the identity by +1 and the run died with
# `accounting: PASS+FAIL (179) != TOTAL (178)` -- handing the operator "a verdict was dropped"
# instead of the author`s carefully worded "mutation did not land" diagnosis.
fail() { FAIL=$((FAIL + 1)); FAILURES+=("$1"); echo "FAIL: $1"; }

assert_eq() {
  local name="$1" expected="$2" actual="$3"
  TOTAL=$((TOTAL + 1))
  if [[ "$expected" == "$actual" ]]; then
    pass "$name"
  else
    fail "$name"
    echo "  expected: $expected"
    echo "  actual:   $actual"
  fi
}

assert_contains() {
  local name="$1" needle="$2" haystack="$3"
  TOTAL=$((TOTAL + 1))
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name"
    echo "  needle:   $needle"
    echo "  haystack: ${haystack:0:600}"
  fi
}

assert_not_contains() {
  local name="$1" needle="$2" haystack="$3"
  TOTAL=$((TOTAL + 1))
  if [[ "$haystack" != *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name"
    echo "  forbidden needle: $needle"
    echo "  haystack: ${haystack:0:600}"
  fi
}

# Make a tmpdir with a stubbed `gh` that fails loudly if invoked. The sweeper
# only reaches `gh issue close` / `gh issue comment` when run_one chooses to
# act on a real issue; DRY_RUN=1 short-circuits before that, so the stub
# exists only as a safety net.
setup_tmpdir() {
  local root
  root=$(mktemp -d -p "$SUITE_TMP")
  mkdir -p "$root/scripts/followthroughs" "$root/bin"
  cat > "$root/bin/gh" <<'EOF'
#!/usr/bin/env bash
case " $* " in *" --body-file - "*) [ -t 0 ] || timeout 2 cat >/dev/null ;; esac
echo "TEST BUG: real gh invoked with: $*" >&2
exit 99
EOF
  chmod +x "$root/bin/gh"
  echo "$root"
}

# Invoke run_one from within $tmpdir with the given body. Splits stdout
# and stderr to per-stream sidecar files so T1 can assert "escape message
# went to stderr" (where humans grep) rather than just "appears somewhere
# in combined output." Returns combined + __RC__= packed string for
# tests that only care about the combined view.
#
# GH_REPO=test/test is load-bearing: the sweeper's top-level (line 23)
# runs `gh repo view --json nameWithOwner` IF GH_REPO is unset. Setting
# it short-circuits the subshell at source time, so the gh-stub on PATH
# (which exits 99 on any real invocation) is only the safety net.
invoke_run_one() {
  local tmpdir="$1" body="$2" issue_num="${3:-9999}"
  local rc_file="$tmpdir/run-one-rc"
  local stdout_file="$tmpdir/run-one-stdout"
  local stderr_file="$tmpdir/run-one-stderr"
  # Subshell so the sourced sweeper's top-level side effects (set -euo
  # pipefail, REPO=, now_epoch=) do not leak back into the test harness.
  (
    cd "$tmpdir"
    export PATH="$tmpdir/bin:$PATH"
    export GH_REPO="test/test"
    export DRY_RUN=1
    # shellcheck disable=SC1090
    source "$SUT"
    set +e
    run_one "$issue_num" "$body" > "$stdout_file" 2> "$stderr_file"
    echo "$?" > "$rc_file"
  )
  local rc
  rc=$(cat "$rc_file")
  local combined
  combined=$(cat "$stdout_file" "$stderr_file")
  printf '%s\n__RC__=%s\n' "$combined" "$rc"
}

# --- T1 (Gap 1): realpath rejects path traversal --------------------------
t1_realpath_rejects_traversal() {
  local root; root=$(setup_tmpdir)
  # Create a real `bin/sh` so any pre-fix sweeper that bypassed realpath
  # would proceed past the `-f`/`-x` checks. Without realpath, the case-glob
  # `scripts/followthroughs/*` matches the traversal path and execution falls
  # through to the existence check; with realpath, the canonical form
  # (`bin/sh`) is rejected BEFORE any disk check.
  echo '#!/usr/bin/env bash' > "$root/bin/sh"
  chmod +x "$root/bin/sh"
  local body
  body=$(cat <<'EOF'
Body text.

<!-- soleur:followthrough script=scripts/followthroughs/../../bin/sh earliest=2020-01-01T00:00:00Z -->
EOF
)
  local combined
  combined=$(invoke_run_one "$root" "$body")
  local rc="${combined##*__RC__=}"
  assert_eq        "T1 run_one returns 2 (path escape)" "2" "$rc"
  # The error message MUST land on stderr — humans grep stderr for failures
  # and the GHA workflow run summary surfaces stderr separately. A regression
  # that prints to stdout still satisfies a combined-stream assert but loses
  # the operator-facing failure signal.
  local stderr_only
  stderr_only=$(cat "$root/run-one-stderr")
  assert_contains  "T1 escape message lands on stderr (not stdout)" \
                   "escapes scripts/followthroughs/" "$stderr_only"
  rm -rf "$root"
}

# --- T2 (Gap 2): first directive wins, multi-directive warning emitted ----
t2_first_directive_wins() {
  local root; root=$(setup_tmpdir)
  # Two real, executable scripts. Pre-fix awk emits BOTH directives' fields;
  # the bash read loop's last-wins assignment would pick second.sh.
  cat > "$root/scripts/followthroughs/first-test.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  cat > "$root/scripts/followthroughs/second-test.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/first-test.sh" \
           "$root/scripts/followthroughs/second-test.sh"
  local body
  body=$(cat <<'EOF'
<!-- soleur:followthrough script=scripts/followthroughs/first-test.sh earliest=2020-01-01T00:00:00Z -->

Some prose between directives.

<!-- soleur:followthrough script=scripts/followthroughs/second-test.sh earliest=2020-01-01T00:00:00Z -->
EOF
)
  local combined
  combined=$(invoke_run_one "$root" "$body")
  local rc="${combined##*__RC__=}"
  assert_eq        "T2 run_one returns 0 (DRY_RUN happy path)" "0" "$rc"
  assert_contains  "T2 multi-directive warning logged" \
                   "multi-directive body: 2 directives" "$combined"
  assert_contains  "T2 first script is executed" \
                   "running scripts/followthroughs/first-test.sh" "$combined"
  assert_not_contains "T2 second script is NOT executed" \
                   "running scripts/followthroughs/second-test.sh" "$combined"
  rm -rf "$root"
}

# --- T3 (Gap 3): mid-prose directive does not parse -----------------------
t3_anchored_awk_skips_mid_prose() {
  local root; root=$(setup_tmpdir)
  cat > "$root/scripts/followthroughs/embedded.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/embedded.sh"
  local body
  body=$(cat <<'EOF'
This is prose. See the example: <!-- soleur:followthrough script=scripts/followthroughs/embedded.sh earliest=2020-01-01T00:00:00Z --> embedded mid-line.
EOF
)
  local combined
  combined=$(invoke_run_one "$root" "$body")
  local rc="${combined##*__RC__=}"
  assert_eq        "T3 run_one returns 0 (no directive)" "0" "$rc"
  assert_contains  "T3 reports no-directive skip" \
                   "no directive" "$combined"
  assert_not_contains "T3 embedded script is NOT executed" \
                   "running scripts/followthroughs/embedded.sh" "$combined"
  rm -rf "$root"
}

# --- T4 (regression): canonical body parses and runs ----------------------
t4_canonical_body_happy_path() {
  local root; root=$(setup_tmpdir)
  cat > "$root/scripts/followthroughs/ok-test.sh" <<'EOF'
#!/usr/bin/env bash
echo "ok-test ran"
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/ok-test.sh"
  local body
  body=$(cat <<'EOF'
<!-- soleur:followthrough script=scripts/followthroughs/ok-test.sh earliest=2020-01-01T00:00:00Z -->
EOF
)
  local combined
  combined=$(invoke_run_one "$root" "$body")
  local rc="${combined##*__RC__=}"
  assert_eq        "T4 run_one returns 0 (PASS verdict)" "0" "$rc"
  assert_contains  "T4 script is executed" \
                   "running scripts/followthroughs/ok-test.sh" "$combined"
  # Match the full DRY_RUN log line — substring `DRY_RUN` alone would pass
  # on an incidental mention elsewhere (e.g., a stub printing the env).
  assert_contains  "T4 DRY_RUN short-circuit names the close action with PASS verdict" \
                   "DRY_RUN — would close with verdict=PASS" "$combined"
  rm -rf "$root"
}

# --- T5 (Gap 2 extension): multiple script= tokens in ONE directive ------
# The bash read loop's `[[ -z "$script" ]]` first-wins guard MUST hold even
# when a single directive line contains multiple `script=` tokens. Without
# the guard, the awk for-loop emits one `script ...` line per matching
# token and the bash loop's plain `script="$val"` assignment is last-wins,
# bypassing the Gap-2 first-directive-wins intent within a single directive.
t5_multi_script_token_first_wins() {
  local root; root=$(setup_tmpdir)
  cat > "$root/scripts/followthroughs/first-tok.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  cat > "$root/scripts/followthroughs/second-tok.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/first-tok.sh" \
           "$root/scripts/followthroughs/second-tok.sh"
  local body
  body=$(cat <<'EOF'
<!-- soleur:followthrough script=scripts/followthroughs/first-tok.sh script=scripts/followthroughs/second-tok.sh earliest=2020-01-01T00:00:00Z -->
EOF
)
  local combined
  combined=$(invoke_run_one "$root" "$body")
  local rc="${combined##*__RC__=}"
  assert_eq        "T5 run_one returns 0 (DRY_RUN happy path)" "0" "$rc"
  assert_contains  "T5 first script token is executed" \
                   "running scripts/followthroughs/first-tok.sh" "$combined"
  assert_not_contains "T5 second script token is NOT executed" \
                   "running scripts/followthroughs/second-tok.sh" "$combined"
  rm -rf "$root"
}

# --- T6 (Gap 3 extension): directive inside a fenced markdown block ------
# The anchored start-range regex `/^<!-- *soleur:followthrough/` still
# matches a directive at column 1 inside a ```html``` fenced code block.
# The awk fence-flag closes this residual — a directive inside any code
# fence (three-backtick start, regardless of language tag) is skipped
# wholesale.
t6_fenced_block_directive_is_skipped() {
  local root; root=$(setup_tmpdir)
  cat > "$root/scripts/followthroughs/fenced.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/fenced.sh"
  local body
  body=$(cat <<'EOF'
Example directive shape (for reference, not for the sweeper to honor):

```html
<!-- soleur:followthrough script=scripts/followthroughs/fenced.sh earliest=2020-01-01T00:00:00Z -->
```

End of example.
EOF
)
  local combined
  combined=$(invoke_run_one "$root" "$body")
  local rc="${combined##*__RC__=}"
  assert_eq        "T6 run_one returns 0 (the fenced directive is not honored)" "0" "$rc"
  # RE-PINNED (#7490). The fence skip is unchanged -- the script still must not run -- but the
  # SILENCE is gone: `no directive` was indistinguishable from a tracker nobody ever wrote a
  # directive for, which is how six trackers stayed dead for months. The verdict now names the
  # cause. Asserting the OLD string here would pin the very silence this change removes.
  assert_contains  "T6 reports the fenced cause, not a bare no-directive skip" \
                   "directive found INSIDE A CODE FENCE" "$combined"
  assert_not_contains "T6 does NOT report a bare no-directive skip (that is a different fix)" \
                   "no directive — skipping" "$combined"
  assert_not_contains "T6 fenced script is NOT executed" \
                   "running scripts/followthroughs/fenced.sh" "$combined"
  rm -rf "$root"
}

# --- T7 (Gap 1 extension): symlinks under the allowlist are rejected -----
# `realpath -m` follows symlinks, so an attacker-committed symlink under
# scripts/followthroughs/ pointing at a privileged script elsewhere in the
# repo (terraform-apply wrapper, admin-ip refresh, etc.) would have its
# existence/executability checks pass while the sweeper's mental model
# scopes "is this safe to run from the sweeper" to the allowlist root.
# The pre-realpath symlink check refuses every symlink under the root.
t7_symlink_under_allowlist_rejected() {
  local root; root=$(setup_tmpdir)
  cat > "$root/scripts/followthroughs/real-target.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/real-target.sh"
  ln -s real-target.sh "$root/scripts/followthroughs/symlink.sh"
  local body
  body=$(cat <<'EOF'
<!-- soleur:followthrough script=scripts/followthroughs/symlink.sh earliest=2020-01-01T00:00:00Z -->
EOF
)
  local combined
  combined=$(invoke_run_one "$root" "$body")
  local rc="${combined##*__RC__=}"
  assert_eq        "T7 run_one returns 2 (symlink reject)" "2" "$rc"
  local stderr_only
  stderr_only=$(cat "$root/run-one-stderr")
  assert_contains  "T7 stderr names the symlink rejection" \
                   "is a symlink" "$stderr_only"
  assert_not_contains "T7 real-target is NOT executed" \
                   "running scripts/followthroughs/real-target.sh" "$combined"
  rm -rf "$root"
}

# --- T8: secrets=GH_TOKEN forwarding through the env -i sandbox ------------
# Regression guard for the silent-never-close P1 (gh-using follow-through
# probes): the sweeper runs verification scripts under `env -i` (PATH + HOME +
# directive-declared secrets= ONLY). A gh-probe that omits `secrets=GH_TOKEN`
# loses the token in CI and returns transient forever. Proves both directions:
# (a) without secrets= the token is STRIPPED; (b) with secrets=GH_TOKEN it is
# FORWARDED. The probe writes the value it sees to a CWD-relative sidecar
# (CWD = the issue tmpdir, preserved across env -i).
t8_secrets_gh_token_forwarded() {
  local root; root=$(setup_tmpdir)
  cat > "$root/scripts/followthroughs/token-probe.sh" <<'EOF'
#!/usr/bin/env bash
echo "${GH_TOKEN:-ABSENT}" > token-probe.out
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/token-probe.sh"
  export GH_TOKEN="ghs_t8_sentinel_value"

  # (a) NO secrets= → env -i strips GH_TOKEN → probe sees ABSENT.
  rm -f "$root/token-probe.out"
  local body_nosecret
  body_nosecret=$(cat <<'EOF'
<!-- soleur:followthrough script=scripts/followthroughs/token-probe.sh earliest=2020-01-01T00:00:00Z -->
EOF
)
  invoke_run_one "$root" "$body_nosecret" >/dev/null
  assert_eq        "T8a no secrets= → GH_TOKEN stripped by env -i" \
                   "ABSENT" "$(cat "$root/token-probe.out" 2>/dev/null)"

  # (b) secrets=GH_TOKEN → forwarded → probe sees the sentinel value.
  rm -f "$root/token-probe.out"
  local body_secret
  body_secret=$(cat <<'EOF'
<!-- soleur:followthrough script=scripts/followthroughs/token-probe.sh earliest=2020-01-01T00:00:00Z secrets=GH_TOKEN -->
EOF
)
  invoke_run_one "$root" "$body_secret" >/dev/null
  assert_eq        "T8b secrets=GH_TOKEN → forwarded into env -i sandbox" \
                   "ghs_t8_sentinel_value" "$(cat "$root/token-probe.out" 2>/dev/null)"

  unset GH_TOKEN
  rm -rf "$root"
}

# =============================================================================
# T9-T13 (#6698): the CLOSED-set reopen path.
#
# A follow-through can be closed while its condition is still unrecovered — by
# the operator, an agent session, or a `Closes #N` that GitHub's keyword parser
# matched in descriptive PR prose. The sweeper previously listed `--state open`
# only, so such a close was permanently invisible.
# =============================================================================

# A gh stub that serves the queries the closed path makes. Records every
# invocation so tests can assert what was NOT called (no-comment cases).
# The JSON responses live in FILES the stub cats (a case may rewrite $root/open.json after the
# stub exists), and every `issue comment N` body is captured to $root/comment-N so per-tracker
# assertions are real. One stub for every case, including the Guard 3 rows below.
make_gh_stub() {
  local root="$1" open_json="$2" closed_json="$3" comments_json="$4"
  printf '%s' "$open_json"     > "$root/open.json"
  printf '%s' "$closed_json"   > "$root/closed.json"
  printf '%s' "$comments_json" > "$root/comments.json"
  cat > "$root/bin/gh" <<EOF
#!/usr/bin/env bash
case " \$* " in *" --body-file - "*) [ -t 0 ] || timeout 2 cat > "$root/comment-\$3" ;; esac
printf '%s\n' "gh \$*" >> "$root/gh-calls.log"
case "\$*" in
  *"--state closed"*)        cat "$root/closed.json" ;;
  *"issue list"*)            cat "$root/open.json" ;;
  *"--json comments"*)       cat "$root/comments.json" ;;
  *"issue comment"*)         : ;;
  *"issue reopen"*)          : ;;
  *"issue close"*)           : ;;
  *) printf 'UNSTUBBED gh: %s\n' "\$*" >&2; exit 99 ;;
esac
EOF
  chmod +x "$root/bin/gh"
}

# Run run_one in CLOSED mode (the 3rd arg), for real (DRY_RUN=0) so the
# comment/reopen calls actually reach the stub and become assertable.
invoke_closed() {
  local tmpdir="$1" body="$2" issue_num="${3:-6657}"
  local out_file="$tmpdir/closed-out"
  (
    cd "$tmpdir"
    export PATH="$tmpdir/bin:$PATH"
    export GH_REPO="test/test"
    export DRY_RUN=0
    # The directive declares `secrets=GH_TOKEN`, and the sweeper refuses to run
    # a script whose declared secret is absent. Exported HERE rather than in
    # setup_closed_root: that helper's output is captured via `$(...)`, so its
    # exports die with the command-substitution subshell.
    export GH_TOKEN="stub"
    # shellcheck disable=SC1090
    source "$SUT"
    set +e
    run_one "$issue_num" "$body" closed > "$out_file" 2>&1
    echo "$?" > "$tmpdir/closed-rc"
  )
  cat "$out_file"
}

# The #6657 shape once its soak HAS elapsed: closed COMPLETED, `earliest` in the
# past, probe still exits 1 → the closure was premature and must be reopened.
# #6657 was closed 2026-07-18 with earliest=2026-07-25 and CLOSED_LOOKBACK_DAYS
# is 14, so it stays a candidate until 08-01 and is evaluated from 07-25 with
# the earliest gate intact — the gate never had to be bypassed for this case.
closed_body_6657() {
  cat <<'EOF'
[cert-poll] GitHub Pages cert requires attention

<!-- soleur:followthrough script=scripts/followthroughs/cert-probe.sh earliest=2020-01-01T00:00:00Z secrets=GH_TOKEN -->
EOF
}

# The same issue BEFORE its soak elapses. Probes use exit 1 for "still soaking"
# (see workspaces-luks-soak-6604.sh: `1 = FAIL (still soaking, ...)`), so an
# earliest-bypassing sweeper would read every legitimately-closed-but-soaking
# issue as prematurely closed and reopen it, overriding the operator.
closed_body_still_soaking() {
  cat <<'EOF'
[soak] verification still running

<!-- soleur:followthrough script=scripts/followthroughs/cert-probe.sh earliest=2099-01-01T00:00:00Z secrets=GH_TOKEN -->
EOF
}

setup_closed_root() {
  local exit_code="$1" comments_json="$2"
  local root; root=$(setup_tmpdir)
  cat > "$root/scripts/followthroughs/cert-probe.sh" <<EOF
#!/usr/bin/env bash
exit $exit_code
EOF
  chmod +x "$root/scripts/followthroughs/cert-probe.sh"
  make_gh_stub "$root" '[]' '[]' "$comments_json"
  printf '%s' "$root"
}

# --- T9 (AC14b): #6657's exact shape → reopened despite a future `earliest` --
t9_closed_fail_reopens_bypassing_earliest() {
  local root; root=$(setup_closed_root 1 '{"comments":[]}')
  local out; out=$(invoke_closed "$root" "$(closed_body_6657)")
  local calls; calls=$(cat "$root/gh-calls.log" 2>/dev/null || echo "")
  assert_not_contains "T9 does not skip once earliest has elapsed" \
                      "not yet reached" "$out"
  assert_contains     "T9 reopens the prematurely-closed issue (exit 1)" \
                      "issue reopen 6657" "$calls"
  assert_contains     "T9 comments with the reopen block" \
                      "issue comment 6657" "$calls"
  unset GH_TOKEN; rm -rf "$root"
}

# --- T9b: a still-soaking closed issue must NOT be reopened -------------------
t9b_still_soaking_closure_is_not_reopened() {
  # THE REGRESSION THIS GUARDS: an earlier draft bypassed the earliest gate for
  # the closed set. Because soak probes exit 1 for "still soaking", that would
  # have reopened every legitimately-closed issue whose soak had not elapsed.
  # Measured 2026-07-19: #6604 (earliest=07-25), #6416 (07-22) and #6462 (07-29)
  # were all closed COMPLETED with a future earliest and would have been
  # reopened that night, overriding the operator.
  local root; root=$(setup_closed_root 1 '{"comments":[]}')
  local out; out=$(invoke_closed "$root" "$(closed_body_still_soaking)")
  local calls; calls=$(cat "$root/gh-calls.log" 2>/dev/null || echo "")
  assert_contains     "T9b honors the earliest gate on the closed set" \
                      "not yet reached" "$out"
  assert_not_contains "T9b does NOT reopen a still-soaking closure" \
                      "issue reopen" "$calls"
  assert_not_contains "T9b does not even run the probe before earliest" \
                      "issue comment" "$calls"
  unset GH_TOKEN; rm -rf "$root"
}

# --- T10 (AC14): exit 0 on a closed issue → FULL no-op, comment included -----
t10_closed_pass_is_full_noop() {
  local root; root=$(setup_closed_root 0 '{"comments":[]}')
  local out; out=$(invoke_closed "$root" "$(closed_body_6657)")
  local calls; calls=$(cat "$root/gh-calls.log" 2>/dev/null || echo "")
  assert_contains     "T10 logs the no-action decision" \
                      "no action, no comment" "$out"
  # run_one's OPEN path comments unconditionally before deciding to close;
  # reusing it here would post a fresh comment on every correctly-closed issue
  # every day, forever. The reopen cap bounds reopens, not comments.
  assert_not_contains "T10 posts NO comment on a passing closed issue" \
                      "issue comment" "$calls"
  assert_not_contains "T10 does not reopen a passing closed issue" \
                      "issue reopen" "$calls"
  unset GH_TOKEN; rm -rf "$root"
}

# --- T11 (AC14): TRANSIENT on a closed issue → no action AND no comment -----
t11_closed_transient_is_silent() {
  local root; root=$(setup_closed_root 3 '{"comments":[]}')
  local out; out=$(invoke_closed "$root" "$(closed_body_6657)")
  local calls; calls=$(cat "$root/gh-calls.log" 2>/dev/null || echo "")
  assert_contains     "T11 treats a non-0/1 exit as transient" \
                      "TRANSIENT (exit 3)" "$out"
  assert_not_contains "T11 posts NO comment on a transient closed issue" \
                      "issue comment" "$calls"
  assert_not_contains "T11 does not reopen on a transient exit" \
                      "issue reopen" "$calls"
  unset GH_TOKEN; rm -rf "$root"
}

# --- T11b (AC14): ACTION REQUIRED (exit 5) on a closed issue → comment, NEVER reopen ---
# The `5)` arm used to set only the action: the shared tail then expanded an unset body_msg and ran
# `gh issue reopen` for every action, so a notify-only probe on a hand-closed tracker that still
# carried the label reopened it every sweep. The source asserts in T19c could not see that.
t11b_closed_action_required_comments_without_reopening() {
  local root; root=$(setup_closed_root 5 '{"comments":[]}')
  local out; out=$(invoke_closed "$root" "$(closed_body_6657)")
  local calls; calls=$(cat "$root/gh-calls.log" 2>/dev/null || echo "")
  assert_contains     "T11b names the verdict and the comment action" \
                      "verdict=ACTION REQUIRED action=comment" "$out"
  assert_contains     "T11b comments on the closed issue" \
                      "issue comment 6657" "$calls"
  assert_not_contains "T11b does NOT reopen on exit 5" \
                      "issue reopen" "$calls"
  # The comment BODY is the other half of the fix: the unfixed arm posted an empty one (the stub's
  # recorded body is the file the printf pipeline wrote).
  assert_contains     "T11b the comment body carries the verdict heading" \
                      "### Sweeper run: ACTION REQUIRED (exit 5" "$(cat "$root/comment-6657" 2>/dev/null)"
  assert_contains     "T11b the comment body tells the operator how to stop it" \
                      "Remove the \`follow-through\` label" "$(cat "$root/comment-6657" 2>/dev/null)"
  # $root lives under SUITE_TMP, which the suite removes at exit; no per-test rm -rf (a destructive
  # write the fixture-relative ratchet prices, #7708).
  unset GH_TOKEN
}

# --- T12 (AC14): does not re-litigate the sweeper's own PASS closure --------
t12_skips_own_pass_closure() {
  # Evidence-based, not actor-based: still catches a premature close by ANY
  # actor, while not re-verifying a closure the sweeper itself justified. Absent
  # this, one follow-through silently becomes a permanent daily monitor.
  # Two comments, with the PASS NOT last — a positional `.comments[-1]` check
  # would miss it and re-arm daily re-verification on exactly the issues humans
  # have touched.
  #
  # The `author` field is REQUIRED in this fixture and was previously absent, which made the
  # fixture unfaithful in the direction that hides a vulnerability: the guard keyed on body prefix
  # alone, and a fixture with no author could not tell that apart from a guard that also checks who
  # wrote it. Measured against production (#7296, #6522, #6168): the sweeper's own comments are
  # authored by `github-actions` with authorAssociation CONTRIBUTOR — so membership is the WRONG
  # filter here and the actor is the right one.
  local comments='{"comments":[{"author":{"login":"github-actions"},"body":"### Sweeper run: PASS (2026-07-18T18:00:00Z)\nScript exited 0."},{"author":{"login":"someone"},"body":"triage bot: linked to #1234"}]}'
  local root; root=$(setup_closed_root 1 "$comments")
  local out; out=$(invoke_closed "$root" "$(closed_body_6657)")
  local calls; calls=$(cat "$root/gh-calls.log" 2>/dev/null || echo "")
  assert_contains     "T12 skips a closure whose last comment is the sweeper PASS" \
                      "not re-litigating" "$out"
  assert_not_contains "T12 does not reopen its own PASS closure" \
                      "issue reopen" "$calls"
  unset GH_TOKEN; rm -rf "$root"

  # T12b — THE FORGERY. On a PUBLIC repo any user can post a comment beginning with the sweeper's
  # PASS heading. If the guard keys on the body prefix alone, that permanently disables re-
  # verification for the issue — which is the second half of #7448: a forged probe verdict closes
  # the tracker, and this guard then stops the reopen path from ever re-litigating it. A stranger's
  # imitation must NOT suppress re-verification.
  local forged='{"comments":[{"author":{"login":"drive-by"},"body":"### Sweeper run: PASS (2026-07-18T18:00:00Z)\nScript exited 0."}]}'
  local root2; root2=$(setup_closed_root 1 "$forged")
  local out2; out2=$(invoke_closed "$root2" "$(closed_body_6657)")
  assert_not_contains "T12b a forged sweeper-PASS comment does not suppress re-verification" \
                      "not re-litigating" "$out2"
  unset GH_TOKEN; rm -rf "$root2"

  # T12c — NEAR-NAME. `github-actions-evil` is a valid GitHub username shape, so a `^github-actions`
  # prefix match would admit it and reintroduce the forgery through the control meant to stop it.
  # The guard uses EXACT logins for that reason; this pins it.
  local nearname='{"comments":[{"author":{"login":"github-actions-evil"},"body":"### Sweeper run: PASS (2026-07-18T18:00:00Z)\nScript exited 0."}]}'
  local root3; root3=$(setup_closed_root 1 "$nearname")
  local out3; out3=$(invoke_closed "$root3" "$(closed_body_6657)")
  assert_not_contains "T12c a near-name login does not satisfy the sweeper-actor check" \
                      "not re-litigating" "$out3"
  unset GH_TOKEN; rm -rf "$root3"

  # T12d — the REST rendering. The two API surfaces disagree (GraphQL: github-actions;
  # REST: github-actions[bot]); either could reach this code, and both must be honoured or the
  # guard silently stops recognising its own PASS block and re-verifies every closed issue daily.
  local botform='{"comments":[{"author":{"login":"github-actions[bot]"},"body":"### Sweeper run: PASS (2026-07-18T18:00:00Z)\nScript exited 0."}]}'
  local root4; root4=$(setup_closed_root 1 "$botform")
  local out4; out4=$(invoke_closed "$root4" "$(closed_body_6657)")
  assert_contains "T12d the REST [bot] rendering is recognised as the sweeper" \
                  "not re-litigating" "$out4"
  unset GH_TOKEN; rm -rf "$root4"
}

# --- T13 (AC14): stateless reopen cap bounds the loop ------------------------
t13_reopen_cap_bounds_the_loop() {
  # The script is stateless and runs verification under `env -i`, so an
  # in-process counter cannot survive between sweeps — GitHub's comment history
  # is the state.
  #
  # The `author` field is REQUIRED here, and its absence was the same unfaithfulness that hid the
  # hole in T12. The reopen marker is an INVISIBLE HTML comment, so without an actor gate any user
  # posts three innocuous-looking comments secretly carrying it and the sweeper permanently stops
  # reopening that issue. A fixture with no author cannot tell a marker-only cap apart from one
  # that also checks who wrote it. Real reopen comments come from the workflow (see T12).
  local m='<!-- soleur:sweeper-reopen -->'
  local ga='{"login":"github-actions"}'
  local comments="{\"comments\":[{\"author\":$ga,\"body\":\"r1 $m\"},{\"author\":$ga,\"body\":\"r2 $m\"},{\"author\":$ga,\"body\":\"r3 $m\"}]}"
  local root; root=$(setup_closed_root 1 "$comments")
  local out; out=$(invoke_closed "$root" "$(closed_body_6657)")
  local calls; calls=$(cat "$root/gh-calls.log" 2>/dev/null || echo "")
  assert_contains     "T13 gives up after the reopen cap" \
                      "cap=3" "$out"
  assert_not_contains "T13 does not reopen past the cap" \
                      "issue reopen" "$calls"

  # Non-vacuity: one fewer prior reopen and it DOES act, so the cap is what
  # stopped it rather than some unrelated skip.
  local root2; root2=$(setup_closed_root 1 "{\"comments\":[{\"author\":$ga,\"body\":\"r1 $m\"}]}")
  invoke_closed "$root2" "$(closed_body_6657)" >/dev/null
  local calls2; calls2=$(cat "$root2/gh-calls.log" 2>/dev/null || echo "")
  assert_contains     "T13 still reopens below the cap (non-vacuity)" \
                      "issue reopen" "$calls2"

  # T13b — FORGED CAP. Three marker-carrying comments from a NON-sweeper author must not consume
  # the reopen budget. Otherwise any GitHub user silently disables reopening for any of the ~50
  # open follow-through issues — the same end as a forged verdict, by a quieter route.
  local rando='{"login":"drive-by"}'
  local root3; root3=$(setup_closed_root 1 "{\"comments\":[{\"author\":$rando,\"body\":\"r1 $m\"},{\"author\":$rando,\"body\":\"r2 $m\"},{\"author\":$rando,\"body\":\"r3 $m\"}]}")
  local out3; out3=$(invoke_closed "$root3" "$(closed_body_6657)")
  assert_not_contains "T13b a forged reopen marker does not consume the reopen cap" \
                      "cap=3" "$out3"
  unset GH_TOKEN; rm -rf "$root" "$root2" "$root3"
}

# --- T14 (AC14): a failed reopen emits ::error:: ----------------------------
t14_failed_reopen_emits_error_annotation() {
  local root; root=$(setup_closed_root 1 '{"comments":[]}')
  # Re-stub gh so `issue reopen` fails — the only failure surface for this path.
  cat > "$root/bin/gh" <<EOF
#!/usr/bin/env bash
case " \$* " in *" --body-file - "*) [ -t 0 ] || timeout 2 cat >/dev/null ;; esac
case "\$*" in
  *"--json comments"*) printf '%s' '{"comments":[]}' ;;
  *"issue comment"*)   : ;;
  *"issue reopen"*)    exit 1 ;;
  *) exit 0 ;;
esac
EOF
  chmod +x "$root/bin/gh"
  local out; out=$(invoke_closed "$root" "$(closed_body_6657)")
  assert_contains     "T14 failed reopen emits a ::error:: annotation" \
                      "::error::sweeper failed to reopen issue #6657" "$out"
  unset GH_TOKEN; rm -rf "$root"
}

# --- T15 (AC14): the OPEN path is unchanged ---------------------------------
t15_open_path_still_honors_earliest() {
  # The closed set must not have widened the open query or relaxed its gate.
  local root; root=$(setup_closed_root 1 '{"comments":[]}')
  local body; body=$(closed_body_still_soaking)
  local combined; combined=$(invoke_run_one "$root" "$body" 6657)
  assert_contains     "T15 open path still skips on a future earliest" \
                      "not yet reached" "$combined"
  assert_contains     "T15 open issue query keeps its own --state open limit" \
                      '--state open --limit "$OPEN_LIMIT"' "$(cat "$SUT")"
  # The VALUE moved from 50 to 200 because 50 was below the live open set (51
  # measured 2026-09-07) and `gh issue list` returns newest-first, so the oldest
  # tracker was silently never swept -- an absence of comments, which reads
  # exactly like a healthy quiet probe.
  assert_contains     "T15 the open limit is bound to a named constant, not a bare literal" \
                      "OPEN_LIMIT=200" "$(cat "$SUT")"
  # Raising the number without a detector just moves the silent failure, so the
  # detector is pinned too: a full page must say so out loud.
  assert_contains     "T15 a full page of open trackers is reported, not silently truncated" \
                      'count" -ge "$OPEN_LIMIT' "$(cat "$SUT")"
  unset GH_TOKEN; rm -rf "$root"
}

# --- T16: main()'s closed-set loop (V1 — was entirely untested) -------------
# The whole reopen feature lives in main(): the search string, the COMPLETED
# filter, the lookback, CLOSED_LIMIT, and the per-issue dispatch. Every prior
# test drove run_one directly, so main() could have been pointed at a
# nonexistent label, had its wontfix filter deleted, or run a zero-day lookback
# with a fully green suite.
t16_main_closed_set_dispatch() {
  local root; root=$(setup_tmpdir)
  cat > "$root/scripts/followthroughs/cert-probe.sh" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$root/scripts/followthroughs/cert-probe.sh"

  # Three closed issues: COMPLETED (candidate), NOT_PLANNED (wontfix), and a
  # null reason (unknown provenance). Only the first may be evaluated.
  local body='[cert] x\n\n<!-- soleur:followthrough script=scripts/followthroughs/cert-probe.sh earliest=2020-01-01T00:00:00Z secrets=GH_TOKEN -->'
  local closed_json
  closed_json=$(printf '[{"number":6657,"body":"%s","stateReason":"COMPLETED"},{"number":7001,"body":"%s","stateReason":"NOT_PLANNED"},{"number":7002,"body":"%s","stateReason":null}]' "$body" "$body" "$body")
  make_gh_stub "$root" '[]' "$closed_json" '{"comments":[]}'

  local out
  out=$(
    cd "$root"
    export PATH="$root/bin:$PATH" GH_REPO="test/test" DRY_RUN=0 GH_TOKEN="stub"
    # shellcheck disable=SC1090
    source "$SUT"
    main 2>&1
  )
  local calls; calls=$(cat "$root/gh-calls.log" 2>/dev/null || echo "")

  assert_contains     "T16 queries the closed set by label+state+recency" \
                      "--state closed --search label:follow-through closed:>=" "$calls"
  assert_contains     "T16 honors CLOSED_LIMIT on the closed query" \
                      "--limit 30" "$calls"
  assert_contains     "T16 reopens the COMPLETED candidate" \
                      "issue reopen 6657" "$calls"
  assert_not_contains "T16 leaves the NOT_PLANNED wontfix closed" \
                      "issue reopen 7001" "$calls"
  assert_not_contains "T16 leaves a null-stateReason closure alone" \
                      "issue reopen 7002" "$calls"
  assert_contains     "T16 says why it skipped the wontfix" \
                      "not COMPLETED" "$out"
  unset GH_TOKEN; rm -rf "$root"
}

# --- T17 (#7797): shell-trace lines must never reach a public issue comment ---
# The probe's combined output is posted verbatim into a GitHub issue comment,
# and issue-comment bodies do NOT pass through the Actions runner's secret
# masker -- that masking covers job LOG output and only for `secrets.*` values,
# The probe secrets DO come from `secrets.*`; masking is applied to the log
# stream, not to an API payload, so a registered value still lands unmasked in a
# comment. So a traced probe
# would publish its own credential.
#
# RUNS WITH DRY_RUN=0 AND A CAPTURING STUB, DELIBERATELY. The first draft of
# this case asserted on run_one's stdout under DRY_RUN, where `body_msg` is
# never emitted -- so it passed with the scrub fully DISABLED. That is the
# vacuity this whole PR is about, reproduced inside its own test. The body is
# only observable where it is actually sent, so the stub captures stdin.
t17_trace_lines_are_scrubbed_before_comment() {
  local root; root=$(setup_tmpdir)
  cat > "$root/scripts/followthroughs/traced-test.sh" <<'EOF'
#!/usr/bin/env bash
printf '+ TOK=NOTAREALTOKEN_T17\n'
printf '++ printf %%s NOTAREALTOKEN_T17\n'
printf '+++ curl -H Bearer NOTAREALTOKEN_T17\n'
printf 'genuine probe output line\n'
exit 1
EOF
  chmod +x "$root/scripts/followthroughs/traced-test.sh"

  # Capture the comment body instead of discarding it.
  cat > "$root/bin/gh" <<EOF
#!/usr/bin/env bash
case " \$* " in *" --body-file - "*) [ -t 0 ] || timeout 2 cat > "$root/comment-body" ;; esac
case "\$*" in
  *"issue comment"*) : ;;
  *) : ;;
esac
EOF
  chmod +x "$root/bin/gh"

  local body
  body=$(cat <<'EOF'
<!-- soleur:followthrough script=scripts/followthroughs/traced-test.sh earliest=2020-01-01T00:00:00Z -->
EOF
)
  (
    cd "$root"
    export PATH="$root/bin:$PATH" GH_REPO="test/test" DRY_RUN=0
    # shellcheck disable=SC1090
    source "$SUT"
    set +e
    run_one 9999 "$body" >/dev/null 2>&1
  )

  local posted=""
  [[ -f "$root/comment-body" ]] && posted=$(cat "$root/comment-body")

  # Precondition: if nothing was captured, every assertion below is vacuous.
  assert_eq "T17 captured a comment body (precondition -- without it the rows below are vacuous)" \
            "captured" "$([[ -n "$posted" ]] && echo captured || echo empty)"
  if [[ -n "$posted" ]]; then
    assert_not_contains "T17 traced probe output is scrubbed before it reaches a public comment" \
                        "NOTAREALTOKEN_T17" "$posted"
    assert_contains     "T17 genuine (non-trace) probe output survives the scrub" \
                        "genuine probe output line" "$posted"
  fi
  rm -rf "$root"
}


# --- Guard 2 (#9294 PR-B, D-1): the FT_ARM deploy-channel partition ----------
# Assembly under test: the FT_ARM parse, the TRIO_SET membership decision in
# run_one, both partition-skip directions, the homeless construction, the
# load_trio_set fail-closed probes, and the two run-level coverage verdicts
# (homeless red; declared-but-unserved red). The runtime set is seeded
# directly per the SUT's own sourcing contract; the e2e rows execute the
# script so the FT_ARM validation and load_trio_set run for real.

# Partition-aware variant of invoke_run_one: seeds TRIO_SET with the real trio
# family and exports FT_ARM before sourcing. $4 = arm (default sweep).
invoke_run_one_arm() {
  local tmpdir="$1" body="$2" issue_num="${3:-9999}" arm="${4:-sweep}"
  local rc_file="$tmpdir/run-one-rc-$arm"
  local stdout_file="$tmpdir/run-one-stdout-$arm"
  local stderr_file="$tmpdir/run-one-stderr-$arm"
  (
    cd "$tmpdir"
    export PATH="$tmpdir/bin:$PATH"
    export GH_REPO="test/test"
    export DRY_RUN=1
    export FT_ARM="$arm"
    # shellcheck disable=SC1090
    source "$SUT"
    TRIO_SET[WEBHOOK_DEPLOY_SECRET]=1
    TRIO_SET[CF_ACCESS_CLIENT_ID]=1
    TRIO_SET[CF_ACCESS_CLIENT_SECRET]=1
    PARTITION_SKIPPED=0; PARTITION_HOMELESS=0; TRIO_DECLARED=0; TRIO_RAN=0
    set +e
    run_one "$issue_num" "$body" > "$stdout_file" 2> "$stderr_file"
    echo "$?" > "$rc_file"
    printf 'SKIPPED=%s HOMELESS=%s DECLARED=%s RAN=%s\n' \
      "$PARTITION_SKIPPED" "$PARTITION_HOMELESS" "$TRIO_DECLARED" "$TRIO_RAN" > "$tmpdir/counters-$arm"
  )
  local combined
  combined=$(cat "$stdout_file" "$stderr_file" "$tmpdir/counters-$arm")
  printf '%s\n__RC__=%s\n' "$combined" "$(cat "$rc_file")"
}

g2_probe_fixture() {
  # A passing probe at the canonical path, echoing a marker line so "the
  # probe ran" is distinguishable from any skip.
  local root="$1"
  cat > "$root/scripts/followthroughs/g2-probe.sh" <<'EOF'
#!/usr/bin/env bash
echo "G2-PROBE-RAN"
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/g2-probe.sh"
}

g2_trio_body() { cat <<'EOF'
Body text.

<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets=WEBHOOK_DEPLOY_SECRET -->
EOF
}

t18_sweep_arm_partition_skips_trio_tracker() {
  local root; root=$(setup_tmpdir)
  g2_probe_fixture "$root"
  local combined; combined=$(invoke_run_one_arm "$root" "$(g2_trio_body)" 9999 sweep)
  assert_contains "G2-T18 sweep arm partition-skips a trio tracker" \
                  "partition-skip — secrets= names a deploy-channel credential" "$combined"
  assert_not_contains "G2-T18 the probe never runs on the sweep arm" \
                      "G2-PROBE-RAN" "$combined"
  assert_contains "G2-T18 the skip is counted" "SKIPPED=1" "$combined"
  rm -rf "$root"
}

t19_sweep_arm_serves_non_trio_tracker() {
  local root; root=$(setup_tmpdir)
  g2_probe_fixture "$root"
  export G2_OTHER_SECRET=irrelevant
  local body; body=$(cat <<'EOF'
Body text.

<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets=G2_OTHER_SECRET -->
EOF
)
  local combined; combined=$(invoke_run_one_arm "$root" "$body" 9999 sweep)
  assert_not_contains "G2-T19 sweep arm does not partition-skip a non-trio tracker" \
                      "partition-skip" "$combined"
  assert_contains "G2-T19 the probe runs on the sweep arm" "G2-PROBE-RAN" "$combined"
  unset G2_OTHER_SECRET
  rm -rf "$root"
}

t20_dc_arm_serves_pure_trio_tracker() {
  local root; root=$(setup_tmpdir)
  g2_probe_fixture "$root"
  export WEBHOOK_DEPLOY_SECRET="g2-fixture-secret"
  local combined; combined=$(invoke_run_one_arm "$root" "$(g2_trio_body)" 9999 deploy-channel)
  assert_not_contains "G2-T20 deploy-channel arm does not skip a pure trio tracker" \
                      "partition-skip" "$combined"
  assert_contains "G2-T20 the probe runs on the deploy-channel arm" "G2-PROBE-RAN" "$combined"
  assert_contains "G2-T20 the serve is counted" "RAN=1" "$combined"
  unset WEBHOOK_DEPLOY_SECRET
  rm -rf "$root"
}

t21_dc_arm_skips_non_trio_tracker() {
  local root; root=$(setup_tmpdir)
  g2_probe_fixture "$root"
  export G2_OTHER_SECRET=irrelevant
  local body; body=$(cat <<'EOF'
Body text.

<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets=G2_OTHER_SECRET -->
EOF
)
  local combined; combined=$(invoke_run_one_arm "$root" "$body" 9999 deploy-channel)
  assert_contains "G2-T21 deploy-channel arm partition-skips a non-trio tracker" \
                  "partition-skip — secrets= names no deploy-channel credential" "$combined"
  assert_not_contains "G2-T21 the probe never runs" "G2-PROBE-RAN" "$combined"
  unset G2_OTHER_SECRET
  rm -rf "$root"
}

t22_mixed_clause_is_homeless_on_dc_arm() {
  local root; root=$(setup_tmpdir)
  g2_probe_fixture "$root"
  local body; body=$(cat <<'EOF'
Body text.

<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets=WEBHOOK_DEPLOY_SECRET,G2_OTHER_SECRET -->
EOF
)
  local combined; combined=$(invoke_run_one_arm "$root" "$body" 9999 deploy-channel)
  assert_contains "G2-T22 a mixed secrets= clause is homeless on the deploy-channel arm" \
                  "mixes deploy-channel and other names: HOMELESS" "$combined"
  assert_contains "G2-T22 the operator-facing error names the issue" \
                  "no arm can serve a mixed clause; split the directive" "$combined"
  assert_not_contains "G2-T22 the probe never runs" "G2-PROBE-RAN" "$combined"
  assert_contains "G2-T22 the homeless counter moves" "HOMELESS=1" "$combined"
  rm -rf "$root"
}

t23_mixed_clause_skipped_on_sweep_arm_too() {
  local root; root=$(setup_tmpdir)
  g2_probe_fixture "$root"
  local body; body=$(cat <<'EOF'
Body text.

<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets=WEBHOOK_DEPLOY_SECRET,G2_OTHER_SECRET -->
EOF
)
  local combined; combined=$(invoke_run_one_arm "$root" "$body" 9999 sweep)
  assert_contains "G2-T23 the sweep arm also skips a mixed clause (homeless by construction)" \
                  "partition-skip" "$combined"
  assert_not_contains "G2-T23 the probe never runs on the sweep arm either" "G2-PROBE-RAN" "$combined"
  rm -rf "$root"
}

t24_no_secrets_tracker_is_non_trio_on_dc_arm() {
  local root; root=$(setup_tmpdir)
  g2_probe_fixture "$root"
  local body; body=$(cat <<'EOF'
Body text.

<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z -->
EOF
)
  local combined; combined=$(invoke_run_one_arm "$root" "$body" 9999 deploy-channel)
  assert_contains "G2-T24 a secrets=-less tracker is skipped on the deploy-channel arm" \
                  "partition-skip" "$combined"
  rm -rf "$root"
}

t25_whitespace_only_secret_token_is_non_trio() {
  local root; root=$(setup_tmpdir)
  g2_probe_fixture "$root"
  local body; body=$(cat <<'EOF'
Body text.

<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets= , -->
EOF
)
  local combined; combined=$(invoke_run_one_arm "$root" "$body" 9999 deploy-channel)
  assert_contains "G2-T25 whitespace-only secrets= tokens never hit the trio set" \
                  "partition-skip" "$combined"
  assert_not_contains "G2-T25 no homeless miscount from empty tokens" "HOMELESS=1" "$combined"
  rm -rf "$root"
}

t26_lowercase_trio_name_is_not_a_member_fails_closed() {
  # The runtime set is exact-case. A tracker naming `webhook_deploy_secret`
  # lowercase is NOT a trio tracker: the sweep arm attempts it and Guard 3
  # reds the run because the env cannot carry the lowercase name — rotation
  # variants fail LOUD, never silently unserved (user-impact review, #9294).
  local root; root=$(setup_tmpdir)
  g2_probe_fixture "$root"
  export WEBHOOK_DEPLOY_SECRET="g2-fixture-secret"
  local body; body=$(cat <<'EOF'
Body text.

<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets=webhook_deploy_secret -->
EOF
)
  local combined; combined=$(invoke_run_one_arm "$root" "$body" 9999 sweep)
  assert_not_contains "G2-T26 a lowercase trio name is not partition-skipped as trio" \
                      "partition-skip — secrets= names a deploy-channel credential" "$combined"
  assert_contains "G2-T26 Guard 3 reds the missing lowercase secret instead" \
                  "required secret missing" "$combined"
  unset WEBHOOK_DEPLOY_SECRET
  rm -rf "$root"
}

t27_invalid_ft_arm_refuses_to_open() {
  local root; root=$(setup_tmpdir)
  local out rc
  out=$(cd "$root" && GH_REPO=test/test FT_ARM=bogus bash "$SUT" 2>&1) && rc=0 || rc=$?
  assert_eq "G2-T27 an unrecognized FT_ARM exits 2" "2" "$rc"
  assert_contains "G2-T27 the refusal names the fault" \
                  'FT_ARM must be "sweep" or "deploy-channel"' "$out"
  rm -rf "$root"
}

t28_load_trio_set_fail_closed_probes() {
  local root; root=$(setup_tmpdir)
  # Exactly-one-record / well-formed-names / no-duplicates contract, each
  # probed through the executed path with a fixture TSV (load_trio_set runs
  # before main, so a refusal exits before any gh call).
  local probe_out rc
  printf 'path\tkey\tclass\texpiry\n' > "$root/no-stems.tsv"
  probe_out=$(cd "$root" && GH_REPO=test/test TRIO_BASELINE_TSV=no-stems.tsv bash "$SUT" 2>&1) && rc=0 || rc=$?
  assert_eq "G2-T28a a TSV with no @stems record exits 2" "2" "$rc"
  assert_contains "G2-T28a the refusal says exactly-one" "exactly one @stems record" "$probe_out"
  printf '@stems\tWEBHOOK_DEPLOY_SECRET,CF_ACCESS_CLIENT_ID,WEBHOOK_DEPLOY_SECRET\n' > "$root/dup.tsv"
  probe_out=$(cd "$root" && GH_REPO=test/test TRIO_BASELINE_TSV=dup.tsv bash "$SUT" 2>&1) && rc=0 || rc=$?
  assert_eq "G2-T28b a duplicated @stems name exits 2" "2" "$rc"
  assert_contains "G2-T28b the refusal says duplicated" "is duplicated" "$probe_out"
  printf '@stems\twebhook_deploy_secret\n' > "$root/bad.tsv"
  probe_out=$(cd "$root" && GH_REPO=test/test TRIO_BASELINE_TSV=bad.tsv bash "$SUT" 2>&1) && rc=0 || rc=$?
  assert_eq "G2-T28c a malformed @stems name exits 2" "2" "$rc"
  assert_contains "G2-T28c the refusal says malformed" "is malformed" "$probe_out"
  printf '@stems\tWEBHOOK_DEPLOY_SECRET\n@stems\tCF_ACCESS_CLIENT_ID\n' > "$root/two.tsv"
  probe_out=$(cd "$root" && GH_REPO=test/test TRIO_BASELINE_TSV=two.tsv bash "$SUT" 2>&1) && rc=0 || rc=$?
  assert_eq "G2-T28d two @stems records exit 2" "2" "$rc"
  rm -rf "$root"
}

# --- E2E rows: the run-level coverage verdicts (plan Guard-2 mutation matrix).
# gh fixture: `issue list` returns the fixture page; every other read returns
# an empty payload so the closed sweep is a no-op; DRY_RUN suppresses writes.
setup_e2e_tmpdir() {
  local root; root=$(setup_tmpdir)
  mkdir -p "$root/scripts/followthroughs"
  cat > "$root/scripts/followthroughs/g2-probe.sh" <<'EOF'
#!/usr/bin/env bash
echo "G2-PROBE-RAN"
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/g2-probe.sh"
  printf '@stems\tWEBHOOK_DEPLOY_SECRET,CF_ACCESS_CLIENT_ID,CF_ACCESS_CLIENT_SECRET\n' > "$root/trio.tsv"
  echo "$root"
}

install_e2e_gh() {
  # $1 = root, $2 = the JSON page `gh issue list` returns.
  local root="$1" page="$2"
  cat > "$root/bin/gh" <<EOF
#!/usr/bin/env bash
case " \$* " in *" --body-file - "*) [ -t 0 ] || timeout 2 cat >/dev/null ;; esac
for a in "\$@"; do
  case "\$a" in
    list)
cat <<'PAGE'
$page
PAGE
      exit 0 ;;
  esac
done
printf '[]\n'
exit 0
EOF
  chmod +x "$root/bin/gh"
}

t29_declared_but_unserved_trio_tracker_reds_the_run() {
  # Plan matrix row 1: an open tracker declaring a trio secret while the job
  # env cannot serve it (the secret is NOT exported — the loader binding is
  # absent). Guard 3 refuses the forward, the probe never runs, and the
  # coverage verdict reds the run — the run-level proof that a mis-bound
  # deploy-channel arm cannot go green over silent credential rot.
  local root; root=$(setup_e2e_tmpdir)
  local page
  page=$(python3 -c 'import json; body="Body.\n\n<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets=WEBHOOK_DEPLOY_SECRET -->"; print(json.dumps([{"number": 42, "body": body}]))')
  install_e2e_gh "$root" "$page"
  # WEBHOOK_DEPLOY_SECRET deliberately NOT exported — the unserved binding.
  local out rc
  out=$(cd "$root" && PATH="$root/bin:$PATH" GH_REPO=test/test DRY_RUN=1 FT_ARM=deploy-channel TRIO_BASELINE_TSV=trio.tsv bash "$SUT" 2>&1) && rc=0 || rc=$?
  assert_eq "G2-T29 the run reds when a declared trio tracker goes unserved" "1" "$rc"
  assert_contains "G2-T29 the verdict names silent credential rot" \
                  "ran zero of them — a declared-but-unserved trio tracker is silent credential rot" "$out"
  assert_contains "G2-T29 the partition summary prints" "partition summary (arm=deploy-channel)" "$out"
  rm -rf "$root"
}

t30_mixed_clause_reds_the_run_at_run_level() {
  # Plan matrix row 3: a tracker whose secrets= mixes trio and non-trio names
  # is skipped by both arms; the run-level homeless verdict reds the run.
  local root; root=$(setup_e2e_tmpdir)
  local page
  page=$(python3 -c 'import json; body="Body.\n\n<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets=WEBHOOK_DEPLOY_SECRET,G2_OTHER -->"; print(json.dumps([{"number": 43, "body": body}]))')
  install_e2e_gh "$root" "$page"
  local out rc
  out=$(cd "$root" && PATH="$root/bin:$PATH" GH_REPO=test/test DRY_RUN=1 FT_ARM=deploy-channel TRIO_BASELINE_TSV=trio.tsv WEBHOOK_DEPLOY_SECRET=x bash "$SUT" 2>&1) && rc=0 || rc=$?
  assert_eq "G2-T30 the run reds on a homeless mixed clause" "1" "$rc"
  assert_contains "G2-T30 the verdict names the homeless construction" \
                  "no arm can serve (mixed clauses are homeless by construction)" "$out"
  rm -rf "$root"
}

t31_served_trio_tracker_greens_the_run() {
  # Positive control for T29/T30: the same tracker shape served (secret
  # exported, probe passes) exits green. Without this row T29 cannot
  # distinguish "the coverage verdict fired" from "the e2e harness is broken".
  local root; root=$(setup_e2e_tmpdir)
  local page
  page=$(python3 -c 'import json; body="Body.\n\n<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets=WEBHOOK_DEPLOY_SECRET -->"; print(json.dumps([{"number": 44, "body": body}]))')
  install_e2e_gh "$root" "$page"
  local out rc
  out=$(cd "$root" && PATH="$root/bin:$PATH" GH_REPO=test/test DRY_RUN=1 FT_ARM=deploy-channel TRIO_BASELINE_TSV=trio.tsv WEBHOOK_DEPLOY_SECRET=x bash "$SUT" 2>&1) && rc=0 || rc=$?
  assert_eq "G2-T31 a served trio tracker leaves the run green" "0" "$rc"
  assert_contains "G2-T31 the probe actually ran" "G2-PROBE-RAN" "$out"
  assert_contains "G2-T31 the run summary counts the serve" "served=1" "$out"
  rm -rf "$root"
}

t32_sweep_arm_e2e_skips_trio_tracker_green() {
  # Plan matrix row 2 (positive half): on the sweep arm the same open trio
  # tracker is partition-skipped — never served, never red. The run stays
  # green because the deploy-channel arm owns the tracker.
  local root; root=$(setup_e2e_tmpdir)
  local page
  page=$(python3 -c 'import json; body="Body.\n\n<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets=WEBHOOK_DEPLOY_SECRET -->"; print(json.dumps([{"number": 45, "body": body}]))')
  install_e2e_gh "$root" "$page"
  local out rc
  out=$(cd "$root" && PATH="$root/bin:$PATH" GH_REPO=test/test DRY_RUN=1 FT_ARM=sweep TRIO_BASELINE_TSV=trio.tsv bash "$SUT" 2>&1) && rc=0 || rc=$?
  assert_eq "G2-T32 the sweep arm stays green over a partition-skipped trio tracker" "0" "$rc"
  assert_contains "G2-T32 the skip decision is visible in the log" \
                  "partition-skip — secrets= names a deploy-channel credential" "$out"
  assert_not_contains "G2-T32 the probe never runs on the sweep arm" "G2-PROBE-RAN" "$out"
  rm -rf "$root"
}

t33_overlap_mutation_cannot_go_silent() {
  # Plan matrix row 2 (mutation half): with the sweep arm's exclusion deleted
  # (the partition-skip `return 0` neutralized in a COPY of the SUT), the same
  # open trio tracker is attempted on an arm whose env carries no trio secret,
  # and Guard 3 plus the missing-secret run verdict red the run. Overlap is
  # loud by construction — there is no silent double-serve path.
  local root; root=$(setup_e2e_tmpdir)
  local mutant="$root/sweep-mutant.sh"
  python3 - "$SUT" "$mutant" <<'MUTEOF'
import sys
src = open(sys.argv[1]).read()
needle = '      log "issue #$issue_num: partition-skip '
needle += chr(8212) + ' secrets= names a deploy-channel credential; the sweep-deploy-channel arm serves it"\n'
needle += '      PARTITION_SKIPPED=$((PARTITION_SKIPPED + 1))\n      ' + "".join(map(chr, [114, 101, 116, 117, 114, 110, 32, 48]))  # chr-composed: hook-suite-dep-unresolved's static sweep must not read this mutation needle as a live skip-exits-0 shape
assert needle in src, "mutation target not found — the skip shape drifted"
repl = '      log "issue #$issue_num: MUTANT exclusion deleted"'
open(sys.argv[2], "w").write(src.replace(needle, repl, 1))
MUTEOF
  local page
  page=$(python3 -c 'import json; body="Body.\n\n<!-- soleur:followthrough script=scripts/followthroughs/g2-probe.sh earliest=2020-01-01T00:00:00Z secrets=WEBHOOK_DEPLOY_SECRET -->"; print(json.dumps([{"number": 46, "body": body}]))')
  install_e2e_gh "$root" "$page"
  # The mutant runs on the sweep arm WITHOUT the secret exported — the overlap.
  local out rc
  out=$(cd "$root" && PATH="$root/bin:$PATH" GH_REPO=test/test DRY_RUN=1 FT_ARM=sweep TRIO_BASELINE_TSV=trio.tsv bash "$mutant" 2>&1) && rc=0 || rc=$?
  assert_eq "G2-T33 deleting the sweep exclusion cannot produce a silent green overlap" "1" "$rc"
  assert_contains "G2-T33 the run reds through the missing-secret verdict" \
                  "names a secret the workflow env does not carry" "$out"
  rm -rf "$root"
}

t34_missing_trio_script_reds_even_when_another_probe_runs() {
  # Review fix-round regression: one valid trio tracker runs (TRIO_RAN > 0) while a
  # second declared trio tracker points at a missing script. The coverage red that
  # fires only at zero probes must not hide the unrunnable tracker.
  local root; root=$(setup_e2e_tmpdir)
  local page
  page=$(python3 - <<'PYEOF'
import json
rows=[]
for n, script in ((47, "scripts/followthroughs/g2-probe.sh"), (48, "scripts/followthroughs/missing-probe.sh")):
    body=f"Body.\n\n<!-- soleur:followthrough script={script} earliest=2020-01-01T00:00:00Z secrets=WEBHOOK_DEPLOY_SECRET -->"
    rows.append({"number": n, "body": body})
print(json.dumps(rows))
PYEOF
)
  install_e2e_gh "$root" "$page"
  local out rc
  out=$(cd "$root" && PATH="$root/bin:$PATH" GH_REPO=test/test DRY_RUN=1 FT_ARM=deploy-channel TRIO_BASELINE_TSV=trio.tsv WEBHOOK_DEPLOY_SECRET=x bash "$SUT" 2>&1) && rc=0 || rc=$?
  assert_eq "G2-T34 a missing trio script reds even when another probe runs" "1" "$rc"
  assert_contains "G2-T34 the valid probe did run" "G2-PROBE-RAN" "$out"
  assert_contains "G2-T34 the missing script is named" "missing-probe.sh' missing in repo HEAD" "$out"
  assert_contains "G2-T34 the run verdict names unrunnable tracker rot" "an unrunnable tracker is silent follow-through rot" "$out"
  assert_contains "G2-T34 the partition accounting proves this was not the zero-ran arm" "served=1 declared=2" "$out"
  rm -rf "$root"
}

t18_sweep_arm_partition_skips_trio_tracker
t19_sweep_arm_serves_non_trio_tracker
t20_dc_arm_serves_pure_trio_tracker
t21_dc_arm_skips_non_trio_tracker
t22_mixed_clause_is_homeless_on_dc_arm
t23_mixed_clause_skipped_on_sweep_arm_too
t24_no_secrets_tracker_is_non_trio_on_dc_arm
t25_whitespace_only_secret_token_is_non_trio
t26_lowercase_trio_name_is_not_a_member_fails_closed
t27_invalid_ft_arm_refuses_to_open
t28_load_trio_set_fail_closed_probes
t29_declared_but_unserved_trio_tracker_reds_the_run
t30_mixed_clause_reds_the_run_at_run_level
t31_served_trio_tracker_greens_the_run
t32_sweep_arm_e2e_skips_trio_tracker_green
t33_overlap_mutation_cannot_go_silent
t34_missing_trio_script_reds_even_when_another_probe_runs
t1_realpath_rejects_traversal
t2_first_directive_wins
t3_anchored_awk_skips_mid_prose
t4_canonical_body_happy_path
t5_multi_script_token_first_wins
t6_fenced_block_directive_is_skipped
t7_symlink_under_allowlist_rejected
t8_secrets_gh_token_forwarded
t9_closed_fail_reopens_bypassing_earliest
t9b_still_soaking_closure_is_not_reopened
t10_closed_pass_is_full_noop
t11_closed_transient_is_silent
t11b_closed_action_required_comments_without_reopening
t12_skips_own_pass_closure
t13_reopen_cap_bounds_the_loop
t14_failed_reopen_emits_error_annotation
t15_open_path_still_honors_earliest
t16_main_closed_set_dispatch
t17_trace_lines_are_scrubbed_before_comment

# =============================================================================
# Guard 3 (#7946): a directive naming a secret the env does not carry -- absent, SET BUT
# EMPTY (what `${{ secrets.X }}` resolves to when the repo secret is gone), or not a valid
# identifier -- is reported ON THE TRACKER and reds the run; no name is ever expanded before
# it is validated. Before this guard the branch was `fail … ; return 0`: stderr only, green.
#
# EVERY CASE RUNS `bash "$SUT"` END TO END -- never `source "$SUT"; main` -- because the
# red-run verdict (MISSING_SECRET beside TRUNCATED_SWEEP) is raised in the
# `BASH_SOURCE == $0` block AFTER main returns, which a sourced main can never observe.
# =============================================================================

# g3_root <open_json> [closed_json] -> root with the p.sh probe and the shared gh stub.
g3_root() {
  local open_json="$1" closed_json="${2:-[]}" root; root=$(setup_tmpdir)
  cat > "$root/scripts/followthroughs/p.sh" <<'EOF'
#!/usr/bin/env bash
printf 'FOO_TOKEN=%s\n' "${FOO_TOKEN:-<unset>}"
# `-` not `:-`, so SET-BUT-EMPTY and UNSET are distinguishable from the outside. They are
# different states for the clock channel: empty means "the directive carries no earliest=",
# unset means "the sweeper never forwarded one at all", and a probe must be able to tell them
# apart to say which fix the operator owes (#8386).
printf 'SOLEUR_FT_EARLIEST=[%s]\n' "${SOLEUR_FT_EARLIEST-<unset>}"
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/p.sh"
  make_gh_stub "$root" "$open_json" "$closed_json" '{"comments":[]}'
  printf '%s' "$root"
}

# g3_run <root> <sut> [NAME=value ...] -> writes $root/{out,err,rc}. `env -i` so no ambient
# credential can satisfy a directive by accident; only the names given here exist.
g3_run() {
  local root="$1" sut="$2"; shift 2
  # `|| rc=$?` because the suite runs under `set -e` and the SUT's expected NON-ZERO exit is
  # the very thing under test -- a bare `bash "$sut"; echo $?` would abort the subshell
  # before the rc file is written, and every row after it would silently never run.
  (
    cd "$root" || exit 97
    local rc=0
    # TRIO_BASELINE_TSV points at the real committed baseline: since the #9294 partition the
    # executed path derives the trio set before main, and an unpointed tmpdir lookup exits 2
    # before any sweeping — the regression that left this suite red when the partition landed.
    env -i PATH="$root/bin:$PATH" HOME="$HOME" GH_REPO="test/test" DRY_RUN="${G3_DRY_RUN:-0}" \
      TRIO_BASELINE_TSV="${G3_TRIO_TSV:-$SCRIPT_DIR/../tests/scripts/trio-baseline.tsv}" "$@" \
      bash "$sut" > "$root/out" 2> "$root/err" || rc=$?
    echo "$rc" > "$root/rc"
  )
}

g3_body() { # g3_body <secrets-clause-or-empty> -> a one-issue open list JSON
  local clause="$1"
  local directive="<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z"
  [[ -n "$clause" ]] && directive="$directive secrets=$clause"
  directive="$directive -->"
  printf '[{"number":9001,"body":"%s"}]' "$directive"
}

# --- G3-M1: the directive names SENTRY_AUTH_TOKEN; the env carries only SENTRY_ACTIONS_RO_TOKEN ---
t_g3_m1_missing_secret_is_loud() {
  local root; root=$(g3_root "$(g3_body SENTRY_AUTH_TOKEN)")
  g3_run "$root" "$SUT" SENTRY_ACTIONS_RO_TOKEN=x
  local rc; rc=$(cat "$root/rc"); local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "G3-M1 a missing secret reds the run (rc != 0)" "1" "$([[ "$rc" != "0" ]] && echo 1 || echo 0)"
  assert_contains "G3-M1 a comment is posted ON THE TRACKER naming the secret" "SENTRY_AUTH_TOKEN" "$posted"
  assert_contains "G3-M1 the comment names the fix" "Fix: add the name to the" "$posted"
  assert_contains "G3-M1 the comment carries the run heading" "### Sweeper run: REQUIRED SECRET MISSING" "$posted"
  assert_contains "G3-M1 the per-tracker ::error:: annotation is emitted" "::error::sweep-followthroughs: issue #9001: required secret" "$(cat "$root/err")"
  assert_contains "G3-M1 the run-level ::error:: names the cause" "FAILING THE RUN because at least one tracker" "$(cat "$root/err")"
  assert_not_contains "G3-M1 the probe was NOT run with the secret missing" "running scripts/followthroughs/p.sh" "$(cat "$root/out")"
  rm -rf "$root"
}

# --- G3-M2: a SECOND tracker with a missing secret after a compliant first -> both commented ---
t_g3_m2_second_tracker_after_compliant() {
  local open_json
  open_json='[{"number":9000,"body":"<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z secrets=FOO_TOKEN -->"},{"number":9001,"body":"<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z secrets=SENTRY_AUTH_TOKEN -->"},{"number":9002,"body":"<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z secrets=OTHER_TOKEN -->"}]'
  local root; root=$(g3_root "$open_json")
  g3_run "$root" "$SUT" FOO_TOKEN=forwarded
  local rc; rc=$(cat "$root/rc")
  assert_eq       "G3-M2 two missing secrets -> one non-zero exit" "1" "$([[ "$rc" != "0" ]] && echo 1 || echo 0)"
  assert_contains "G3-M2 tracker 9001 commented" "SENTRY_AUTH_TOKEN" "$(cat "$root/comment-9001" 2>/dev/null)"
  assert_contains "G3-M2 tracker 9002 commented (the walk does not stop at the first)" "OTHER_TOKEN" "$(cat "$root/comment-9002" 2>/dev/null)"
  assert_not_contains "G3-M2 the compliant tracker's verdict comment is not a missing-secret comment" "required secret" "$(cat "$root/comment-9000" 2>/dev/null)"
  assert_contains "G3-M2 the compliant tracker still got its verdict" "### Sweeper run: PASS" "$(cat "$root/comment-9000" 2>/dev/null)"
  rm -rf "$root"
}

# --- G3-M3: DISPATCH row. A sed copy of the SUT with the `MISSING_SECRET=1` assignment deleted
# lets M1 through (rc 0); the diff proves the mutation landed. The FLAG is the mechanism. ---
t_g3_m3_flag_is_the_mechanism() {
  local root; root=$(g3_root "$(g3_body SENTRY_AUTH_TOKEN)")
  local mut="$root/sut-no-flag.sh"
  sed '/^[[:space:]]*MISSING_SECRET=1[[:space:]]*$/d' "$SUT" > "$mut"
  assert_eq "G3-M3 the mutation landed (a MISSING_SECRET=1 line existed to delete)" \
            "landed" "$(diff -q "$SUT" "$mut" >/dev/null 2>&1 && echo not-landed || echo landed)"
  if ! diff -q "$SUT" "$mut" >/dev/null 2>&1; then
    g3_run "$root" "$mut" SENTRY_ACTIONS_RO_TOKEN=x
    assert_eq "G3-M3 with the flag assignment deleted, the M1 input exits 0 (flag is the mechanism)" "0" "$(cat "$root/rc")"
  fi
  rm -rf "$root"
}

# --- G3-M4: DRY_RUN=1 -> no comment posted, the would-comment and the ::error:: both logged, still rc != 0 ---
t_g3_m4_dry_run_is_still_red() {
  local root; root=$(g3_root "$(g3_body SENTRY_AUTH_TOKEN)")
  G3_DRY_RUN=1 g3_run "$root" "$SUT" SENTRY_ACTIONS_RO_TOKEN=x
  local rc; rc=$(cat "$root/rc")
  assert_eq       "G3-M4 DRY_RUN=1 still reds the run" "1" "$([[ "$rc" != "0" ]] && echo 1 || echo 0)"
  assert_eq       "G3-M4 DRY_RUN=1 posts NO comment" "absent" "$([[ -f "$root/comment-9001" ]] && echo present || echo absent)"
  assert_contains "G3-M4 DRY_RUN=1 logs the would-comment" "DRY_RUN" "$(cat "$root/out")"
  assert_contains "G3-M4 DRY_RUN=1 still emits the per-tracker ::error::" "::error::sweep-followthroughs: issue #9001: required secret" "$(cat "$root/err")"
  rm -rf "$root"
}

# --- G3-M5: a malformed name is refused BEFORE any expansion. `${!name+x}` on
# `a[$(cmd)]` evaluates the subscript, running cmd inside the sweeper job with every forwarded
# secret in its env. The sentinel must stay absent; the comment quotes the token. ---
t_g3_m5_malformed_name_never_expands() {
  local root; root=$(g3_root '[]')
  # ${IFS} stands in for the space the awk field split would otherwise eat.
  local payload="a[\$(touch\${IFS}$root/pwned)]"
  printf '[{"number":9001,"body":"<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z secrets=%s -->"}]' "$payload" > "$root/open.json"
  g3_run "$root" "$SUT" SENTRY_ACTIONS_RO_TOKEN=x
  local rc; rc=$(cat "$root/rc"); local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "G3-M5 the malformed name's payload did NOT execute (sentinel absent)" "absent" "$([[ -e "$root/pwned" ]] && echo present || echo absent)"
  assert_eq       "G3-M5 a malformed name reds the run" "1" "$([[ "$rc" != "0" ]] && echo 1 || echo 0)"
  # The token is author-controlled bytes: it reaches the comment SANITIZED (every byte outside
  # [A-Za-z0-9_.-] becomes `?`), never verbatim -- verbatim would let a crafted token close the
  # backtick span or open a `<!-- soleur:followthrough` directive inside the sweeper's own comment.
  assert_contains     "G3-M5 the comment quotes the token in sanitized form" "a???touch??IFS?" "$posted"
  assert_not_contains "G3-M5 the comment never carries the raw \$( from the token" "\$(" "$posted"
  assert_contains "G3-M5 the comment says it is malformed" "malformed" "$posted"
  rm -rf "$root"
}

# --- G3-M6: the name is present in the env but EMPTY -> reported as bound but empty ---
t_g3_m6_bound_but_empty() {
  local root; root=$(g3_root "$(g3_body SENTRY_AUTH_TOKEN)")
  g3_run "$root" "$SUT" SENTRY_AUTH_TOKEN=
  local rc; rc=$(cat "$root/rc"); local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "G3-M6 a set-but-empty secret reds the run" "1" "$([[ "$rc" != "0" ]] && echo 1 || echo 0)"
  assert_contains "G3-M6 the comment says bound but empty" "bound but empty" "$posted"
  assert_not_contains "G3-M6 the probe was NOT run with an empty secret" "running scripts/followthroughs/p.sh" "$(cat "$root/out")"
  rm -rf "$root"
}

# --- G3-M7: a RESERVED name is refused even though it is set and non-empty. `PATH` is bound in
# every environment, so without the denylist `secrets=PATH` would forward the runner's PATH into
# the env -i sandbox and defeat the pin. ---
t_g3_m7_reserved_name_refused() {
  local root; root=$(g3_root "$(g3_body PATH)")
  g3_run "$root" "$SUT" SENTRY_ACTIONS_RO_TOKEN=x
  local rc; rc=$(cat "$root/rc"); local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "G3-M7 a reserved name reds the run" "1" "$([[ "$rc" != "0" ]] && echo 1 || echo 0)"
  assert_contains "G3-M7 the comment says the name is reserved" "reserved name" "$posted"
  assert_not_contains "G3-M7 the probe was NOT run" "running scripts/followthroughs/p.sh" "$(cat "$root/out")"
  rm -rf "$root"
}

# --- G3-M8: BOTH names in one clause missing -> one comment listing both; the count in the
# annotation is 2 (the walk over the clause does not stop at the first miss) ---
t_g3_m8_both_names_missing_listed() {
  local root; root=$(g3_root "$(g3_body SENTRY_AUTH_TOKEN,OTHER_TOKEN)")
  g3_run "$root" "$SUT" SENTRY_ACTIONS_RO_TOKEN=x
  local rc; rc=$(cat "$root/rc"); local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "G3-M8 two missing names in one clause red the run" "1" "$([[ "$rc" != "0" ]] && echo 1 || echo 0)"
  assert_contains "G3-M8 the comment lists the first name" "\`SENTRY_AUTH_TOKEN\` — not set" "$posted"
  assert_contains "G3-M8 the comment lists the second name" "\`OTHER_TOKEN\` — not set" "$posted"
  assert_contains "G3-M8 the annotation counts both" "(2 name(s); see the comment on the tracker)" "$(cat "$root/err")"
  assert_eq       "G3-M8 exactly one comment on the tracker" "1" "$(grep -c 'issue comment 9001' "$root/gh-calls.log")"
  rm -rf "$root"
}

# --- G3-M9: the CLOSED path. A tracker closed within the lookback whose directive names a
# retired credential is commented on (the guard sits before the verdict split), and is NOT
# reopened -- a missing binding is not evidence the closure was premature. ---
t_g3_m9_closed_tracker_commented_not_reopened() {
  local closed_json
  closed_json='[{"number":9002,"body":"<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z secrets=SENTRY_AUTH_TOKEN -->","stateReason":"COMPLETED"}]'
  local root; root=$(g3_root '[]' "$closed_json")
  g3_run "$root" "$SUT" SENTRY_ACTIONS_RO_TOKEN=x
  local rc; rc=$(cat "$root/rc"); local posted=""; [[ -f "$root/comment-9002" ]] && posted=$(cat "$root/comment-9002")
  assert_eq       "G3-M9 a closed tracker naming a missing secret reds the run" "1" "$([[ "$rc" != "0" ]] && echo 1 || echo 0)"
  assert_contains "G3-M9 the closed tracker is commented on" "### Sweeper run: REQUIRED SECRET MISSING" "$posted"
  assert_not_contains "G3-M9 the closed tracker is NOT reopened" "issue reopen 9002" "$(cat "$root/gh-calls.log")"
  rm -rf "$root"
}

# --- G3-H4: must-PASS: a CRLF body (web-editor paste) with the secrets clause ending a line.
# Without the `\r` strip in parse_directive every line-final token keeps its CR: measured on a
# strip-less copy, `script=…/p.sh\r` fails the on-disk check and the tracker is skipped under a
# GREEN run with no comment -- so the discriminating assertion is the forwarded-secret line in
# the posted comment, not the exit code. ---
t_g3_h4_crlf_body_tolerated() {
  local root; root=$(g3_root '[]')
  # `\\r\\n` (doubled) so printf emits the JSON escape and jq decodes it to a real CR LF in the body.
  printf '[{"number":9001,"body":"<!-- soleur:followthrough script=scripts/followthroughs/p.sh\\r\\nearliest=2020-01-01T00:00:00Z secrets=FOO_TOKEN\\r\\n-->\\r\\n"}]' > "$root/open.json"
  g3_run "$root" "$SUT" FOO_TOKEN=crlf-7946
  local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "G3-H4 a CRLF directive with a correct clause -> exit 0" "0" "$(cat "$root/rc")"
  assert_contains "G3-H4 the secret was forwarded" "FOO_TOKEN=crlf-7946" "$posted"
  assert_not_contains "G3-H4 no missing-secret comment" "REQUIRED SECRET MISSING" "$posted"
  rm -rf "$root"
}

# --- G3-H2: must-PASS, not the canonical: two names both set AND non-empty, one not GH_TOKEN ---
t_g3_h2_two_names_forwarded() {
  local root; root=$(g3_root "$(g3_body GH_TOKEN,FOO_TOKEN)")
  g3_run "$root" "$SUT" GH_TOKEN=stub FOO_TOKEN=forwarded-7946
  local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "G3-H2 both names present and non-empty -> exit 0" "0" "$(cat "$root/rc")"
  assert_contains "G3-H2 the second name was forwarded into the env -i sandbox" "FOO_TOKEN=forwarded-7946" "$posted"
  assert_not_contains "G3-H2 no missing-secret comment on this path" "required secret" "$posted"
  assert_not_contains "G3-H2 no ::error:: on this path" "::error::" "$(cat "$root/err")"
  rm -rf "$root"
}

# =============================================================================
# THE CLOCK CHANNEL (#8386) -- the sweeper forwards the `earliest` IT GATED ON.
#
# A probe that measures how long it has been parked needs the horizon this sweep actually
# applied. Before this, probes re-derived it from a copy in their own file header -- a second
# copy of an issue-body value. The two drift the moment a body directive is re-baselined, or a
# SECOND tracker enrols the same script with its own `earliest=`; the probe then escalates (or
# declines to) on a horizon nobody set. These rows pin the producer half of that seam. The
# consumer half is pinned in scripts/followthroughs/registry-luks-live-8386.test.sh
# (the WHOSE CLOCK block).
# =============================================================================

# --- CLK-1: the value the probe receives IS the directive's, byte for byte ---
t_clk1_earliest_forwarded() {
  local root; root=$(g3_root "$(g3_body "")")
  g3_run "$root" "$SUT"
  local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "CLK-1 forwarding the clock does not change the verdict" "0" "$(cat "$root/rc")"
  # By VALUE, not presence: a forward that hardcoded a constant, or passed the wrong variable,
  # satisfies every presence-only assertion. g3_body's directive says earliest=2020-01-01.
  assert_contains "CLK-1 the probe receives the directive's own earliest" \
                  "SOLEUR_FT_EARLIEST=[2020-01-01T00:00:00Z]" "$posted"
  rm -rf "$root"
}

# --- CLK-2: a directive with NO `earliest=` forwards SET-BUT-EMPTY, never unset ---
# The sweeper gates on `${earliest:-}` -> iso_to_epoch "" -> 0, i.e. it runs. The probe must be
# able to see that it ran with no horizon: unset would be indistinguishable from a standalone
# run, which is exactly the case where falling back to a file-header copy is correct.
t_clk2_absent_earliest_is_empty_not_unset() {
  local root; root=$(g3_root \
    '[{"number":9001,"body":"<!-- soleur:followthrough script=scripts/followthroughs/p.sh -->"}]')
  g3_run "$root" "$SUT"
  local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "CLK-2 a directive with no earliest= still runs" "0" "$(cat "$root/rc")"
  assert_contains "CLK-2 the probe sees SET-BUT-EMPTY, not <unset>" \
                  "SOLEUR_FT_EARLIEST=[]" "$posted"
  rm -rf "$root"
}

# --- CLK-3: a directive cannot name the channel in `secrets=` ---
# Forwarding is last-assignment-wins, so a directive-supplied SOLEUR_FT_EARLIEST placed after
# the sweeper's own would hand the probe a horizon this sweep did not gate on -- the whole
# defect the channel closes, re-opened from the issue body. Reserved, and refused loudly.
t_clk3_channel_name_is_reserved() {
  local root; root=$(g3_root "$(g3_body SOLEUR_FT_EARLIEST)")
  g3_run "$root" "$SUT" SOLEUR_FT_EARLIEST=2099-01-01T00:00:00Z
  local rc; rc=$(cat "$root/rc"); local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "CLK-3 naming the clock channel reds the run" "1" "$([[ "$rc" != "0" ]] && echo 1 || echo 0)"
  assert_contains "CLK-3 the comment says the name is reserved" "reserved name" "$posted"
  assert_not_contains "CLK-3 the probe was NOT run" "running scripts/followthroughs/p.sh" "$(cat "$root/out")"
  rm -rf "$root"
}

# --- G3-H3: must-PASS: a directive with no `secrets=` clause at all -> path not entered ---
t_g3_h3_no_secrets_clause() {
  local root; root=$(g3_root "$(g3_body "")")
  g3_run "$root" "$SUT"
  local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "G3-H3 no secrets= clause -> exit 0" "0" "$(cat "$root/rc")"
  assert_contains "G3-H3 the probe ran (FOO_TOKEN unset inside the sandbox)" "FOO_TOKEN=<unset>" "$posted"
  assert_not_contains "G3-H3 no missing-secret comment" "required secret" "$posted"
  rm -rf "$root"
}

# =============================================================================
# THE ENV HOP (S2 of the argv-bearer sweep, D6): a forwarded secret must reach the probe WITHOUT its
# value ever being an argument of any process. The old form was `env -i PATH=... NAME=<value> "$script"`,
# i.e. every forwarded secret sat in `env`'s /proc/<pid>/cmdline until `env` called exec. The new form is
# a `python3 -I` launcher that takes the NAMES on argv, reads each value from its own environment and
# `os.execve`s the probe with the exact `env -i` environment.
#
# Every row runs the real sweeper end to end under `g3_run` with two RECORDING shims in front of PATH:
# `env` (a hop that still goes through it is the defect) and `python3` (which records its argv and then
# execs the REAL interpreter, so the launcher is exercised, not faked). Secrets are synthetic canaries and
# are only ever compared, never printed: the verdict helper below returns found|absent.
# =============================================================================

S2D_REAL_PY=$(command -v python3 || true)
S2D_REAL_ENV=$(command -v env || true)
if [[ -z "$S2D_REAL_PY" || -z "$S2D_REAL_ENV" ]]; then
  # The sweeper's env hop needs python3 (the ubuntu-24.04 runner has it); a suite that cannot run
  # the hop must not report green.
  printf '[FATAL] python3 and env are prerequisites of the env-hop rows (python3=%s env=%s)\n' \
    "${S2D_REAL_PY:-missing}" "${S2D_REAL_ENV:-missing}" >&2
  exit 1
fi
S2D_PINNED_PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
# Cleanup: every root and scratch dir below lives under $SUITE_TMP (setup_tmpdir / mktemp -p), which the
# suite's one EXIT trap removes -- rows carry NO inline `rm -rf`, so an abort mid-row leaks nothing.

# s2d_has <haystack> <needle> -> found|absent. Value-free on purpose: neither argument is echoed.
s2d_has() { if [[ "$1" == *"$2"* ]]; then echo found; else echo absent; fi; }

# s2d_root <secrets-clause> -> a g3 root whose tracker names scripts/followthroughs/q.sh, plus the shims.
s2d_root() {
  local clause="$1" root
  root=$(g3_root "$(printf '[{"number":9001,"body":"<!-- soleur:followthrough script=scripts/followthroughs/q.sh earliest=2020-01-01T00:00:00Z secrets=%s -->"}]' "$clause")")
  cat > "$root/scripts/followthroughs/q.sh" <<'EOF'
#!/usr/bin/env bash
# Writes what it received to CWD-relative sidecars (CWD = the g3 root, preserved across the hop).
printf '%s' "${FOO_TOKEN-<unset>}" > val.foo
printf '%s' "${OTHER_TOKEN-<unset>}" > val.other
printf '%s' "$PATH" > val.path
printf '%s' "${HOME-<unset>}" > val.home
compgen -e | sort > val.names
awk '/^SigIgn/{print $2}' "/proc/$$/status" > val.sigign 2>/dev/null || :
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/q.sh"
  cat > "$root/bin/env" <<EOF
#!/usr/bin/env bash
printf 'ENV-EXEC %s\n' "\$#" >> "$root/env.log"
exec "$S2D_REAL_ENV" "\$@"
EOF
  cat > "$root/bin/python3" <<EOF
#!/usr/bin/env bash
printf 'ARGV-BEGIN\n' >> "$root/py.log"
printf 'ARG<%s>\n' "\$@" >> "$root/py.log"
exec "$S2D_REAL_PY" "\$@"
EOF
  chmod +x "$root/bin/env" "$root/bin/python3"
  : > "$root/env.log"
  : > "$root/py.log"
  printf '%s' "$root"
}

# s2d_count <file> <literal-line> -> number of exact-line matches (grep -c rc 1 on zero is normal).
s2d_count() { local n; n=$(grep -cxF -- "$2" "$1" || true); echo "${n:-0}"; }

# --- S2D-1: `env` is never exec'd, the launcher is, and no value is in its argv -----------------
t_s2d_1_no_env_hop_and_no_value_on_argv() {
  local root; root=$(s2d_root FOO_TOKEN)
  local canary="CANARY-s2d1-$$-$RANDOM"
  # Control: the env shim records an exec when one happens, so a count of 0 below is not a broken shim.
  (PATH="$root/bin:$PATH" env true)
  assert_eq "S2D-1 control: the recording env shim records an env exec" "1" "$(s2d_count "$root/env.log" 'ENV-EXEC 1')"
  : > "$root/env.log"
  g3_run "$root" "$SUT" FOO_TOKEN="$canary"
  local pylog; pylog=$(cat "$root/py.log")
  assert_eq       "S2D-1 the hop completes (rc 0)" "0" "$(cat "$root/rc")"
  assert_eq       "S2D-1 env is never exec'd by the sweeper" "0" "$(wc -l < "$root/env.log" | tr -d ' ')"
  assert_eq       "S2D-1 precondition: the python3 launcher was invoked exactly once" "1" "$(s2d_count "$root/py.log" 'ARGV-BEGIN')"
  assert_contains "S2D-1 the forwarded NAME travels on the launcher's argv" "ARG<FOO_TOKEN>" "$pylog"
  # The interpreter flags, pinned as the RECORDED launcher argv (S2D-7 drives the extracted launcher with
  # its own -I, so it cannot see the SUT dropping it): without -I an ambient PYTHONPATH / user site can
  # substitute `os` or `signal`, which then run holding every forwarded secret.
  assert_eq       "S2D-1 the launcher is started as python3 -I -c (isolated mode: PYTHON* and the user site are ignored)" \
                  "ARGV-BEGIN:ARG<-I>:ARG<-c>" "$(sed -n 1p "$root/py.log"):$(sed -n 2p "$root/py.log"):$(sed -n 3p "$root/py.log")"
  assert_eq       "S2D-1 the secret VALUE is in no python3 argument" "absent" "$(s2d_has "$pylog" "$canary")"
  assert_eq       "S2D-1 the probe still receives the value" "found" "$([[ "$(cat "$root/val.foo")" == "$canary" ]] && echo found || echo absent)"
}

# --- S2D-2: values that an argv-shaped hop would mangle survive byte for byte -------------------
t_s2d_2_hostile_values_round_trip() {
  local -a shapes=(eq nl big)
  local shape v root got n_ran=0
  for shape in "${shapes[@]}"; do
    case "$shape" in
      eq)  v='a=b==c=' ;;
      nl)  v=$'first line\nsecond=line\n\nthird\n' ;;
      big) v=$(head -c 102400 /dev/zero | tr '\0' 'k') ;;
    esac
    root=$(s2d_root FOO_TOKEN)
    g3_run "$root" "$SUT" FOO_TOKEN="$v"
    # printf x sentinel: $(...) would strip a trailing newline and hide a lost one.
    got=$(cat "$root/val.foo"; printf x)
    assert_eq "S2D-2 [$shape] the sweep completes (rc 0)" "0" "$(cat "$root/rc")"
    assert_eq "S2D-2 [$shape] the probe receives the value byte for byte" "found" "$([[ "$got" == "${v}x" ]] && echo found || echo absent)"
    assert_eq "S2D-2 [$shape] the value is in no python3 argument" "absent" "$(s2d_has "$(cat "$root/py.log")" "$v")"
    n_ran=$((n_ran + 1))
  done
  # A row floor cannot see a loop that runs zero times; this counter can.
  assert_eq "S2D-2 inner counter: every value shape ran" "${#shapes[@]}" "$n_ran"
}

# --- S2D-3: a forwarded secret reaches the probe, an unforwarded one does not, and nothing else does ---
t_s2d_3_forwarded_and_unforwarded() {
  local root; root=$(s2d_root FOO_TOKEN)
  local c1="CANARY-s2d3a-$$-$RANDOM" c2="CANARY-s2d3b-$$-$RANDOM"
  g3_run "$root" "$SUT" FOO_TOKEN="$c1" OTHER_TOKEN="$c2"
  local names; names=$'\n'"$(cat "$root/val.names")"$'\n'
  assert_eq "S2D-3 the forwarded secret reaches the probe" "found" "$([[ "$(cat "$root/val.foo")" == "$c1" ]] && echo found || echo absent)"
  assert_eq "S2D-3 an unforwarded secret does NOT reach the probe" "<unset>" "$(cat "$root/val.other")"
  assert_eq "S2D-3 the unforwarded secret's name is not in the probe's environment" "absent" "$(s2d_has "$names" $'\nOTHER_TOKEN\n')"
  assert_eq "S2D-3 the sweeper's own GH_REPO is not leaked into the probe" "absent" "$(s2d_has "$names" $'\nGH_REPO\n')"
  assert_eq "S2D-3 the sweeper's own DRY_RUN is not leaked into the probe" "absent" "$(s2d_has "$names" $'\nDRY_RUN\n')"
  assert_eq "S2D-3 PATH is pinned to the FHS default, not forwarded" "$S2D_PINNED_PATH" "$(cat "$root/val.path")"
  assert_eq "S2D-3 HOME is present" "found" "$(s2d_has "$names" $'\nHOME\n')"
  assert_eq "S2D-3 HOME carries the sweeper's own value (a launcher that sets another HOME is a different sandbox)" \
            "found" "$([[ "$(cat "$root/val.home")" == "$HOME" ]] && echo found || echo absent)"
  assert_eq "S2D-3 the clock channel is present" "found" "$(s2d_has "$names" $'\nSOLEUR_FT_EARLIEST\n')"
  # The EXACT exported-name set: the same probe run under the real `env -i` the launcher replaced
  # (PATH, HOME, the forwarded name and the clock channel) is the oracle, so bash's own exports
  # (PWD, SHLVL, _) cancel out and ANY extra variable the launcher forwards turns this red.
  local ctl="$root/ctl"; mkdir -p "$ctl"
  (cd "$ctl" && env -i PATH="$S2D_PINNED_PATH" HOME="$HOME" FOO_TOKEN="$c1" SOLEUR_FT_EARLIEST=2020-01-01T00:00:00Z \
      "$root/scripts/followthroughs/q.sh")
  assert_eq "S2D-3 control: the env -i oracle exports the forwarded name (else the set row below is vacuous)" \
            "found" "$(s2d_has $'\n'"$(cat "$ctl/val.names")"$'\n' $'\nFOO_TOKEN\n')"
  assert_eq "S2D-3 the probe's exported-name set is exactly what env -i would have built" \
            "$(cat "$ctl/val.names")" "$(cat "$root/val.names")"
  # Two names in one clause: both forwarded, still nothing else.
  root=$(s2d_root FOO_TOKEN,OTHER_TOKEN)
  g3_run "$root" "$SUT" FOO_TOKEN="$c1" OTHER_TOKEN="$c2"
  assert_eq "S2D-3 two-name clause: first reaches the probe" "found" "$([[ "$(cat "$root/val.foo")" == "$c1" ]] && echo found || echo absent)"
  assert_eq "S2D-3 two-name clause: second reaches the probe" "found" "$([[ "$(cat "$root/val.other")" == "$c2" ]] && echo found || echo absent)"
  assert_eq "S2D-3 two-name clause: the first value is in no python3 argument" "absent" "$(s2d_has "$(cat "$root/py.log")" "$c1")"
  assert_eq "S2D-3 two-name clause: the second value is in no python3 argument" "absent" "$(s2d_has "$(cat "$root/py.log")" "$c2")"
}

# --- S2D-4: a reserved name is refused BEFORE any value is read (and the reorder mutant is caught) ---
t_s2d_4_reserved_refused_before_any_read() {
  local -a reserved=(PATH BASH_ENV SOLEUR_FT_EARLIEST)
  local name root posted n_ran=0
  local -a extra
  for name in "${reserved[@]}"; do
    root=$(s2d_root "$name")
    extra=()
    # PATH is already set by g3_run; re-passing it would replace the sweeper's own search path.
    [[ "$name" != "PATH" ]] && extra=("$name=/dev/null")
    g3_run "$root" "$SUT" ${extra[@]+"${extra[@]}"}
    posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
    assert_contains "S2D-4 [$name] the comment says the name is reserved" "reserved name" "$posted"
    assert_eq       "S2D-4 [$name] the launcher was never invoked (no value was read)" "0" "$(s2d_count "$root/py.log" 'ARGV-BEGIN')"
    assert_eq       "S2D-4 [$name] the probe did not run" "absent" "$([[ -e "$root/val.foo" ]] && echo present || echo absent)"
    n_ran=$((n_ran + 1))
  done
  assert_eq "S2D-4 inner counter: every reserved name ran" "${#reserved[@]}" "$n_ran"

  # Reorder mutation (Guard 2 #8): move the validation call to AFTER the append. The reserved name now
  # reaches the launcher, so the same input must turn the "never invoked" row red.
  root=$(s2d_root PATH)
  local mut="$root/sut-reordered.sh"
  awk '
    /^[[:space:]]*valid_secret_name "\$name" \|\| vrc=\$\?[[:space:]]*$/ && !moved { held = $0; moved = 1; next }
    { print }
    /fwd_names\+=\("\$name"\)/ && held != "" { print held; held = "" }
  ' "$SUT" > "$mut"
  local l_valid l_append
  l_valid=$(awk '/^[[:space:]]*valid_secret_name "\$name" \|\| vrc=\$\?[[:space:]]*$/{print NR; exit}' "$mut")
  l_append=$(awk '/fwd_names\+=\("\$name"\)/{print NR; exit}' "$mut")
  if [[ -z "$l_valid" || -z "$l_append" ]] || (( l_valid <= l_append )); then
    TOTAL=$((TOTAL + 1)); fail "S2D-4 reorder mutation did not land (validation is not after the append: valid=${l_valid:-none} append=${l_append:-none}) -- the row would be vacuous"
  else
    g3_run "$root" "$mut"
    assert_eq "S2D-4 reorder mutant: the reserved name reaches the launcher (the refusal-first order is the mechanism)" "1" "$(s2d_count "$root/py.log" 'ARGV-BEGIN')"
  fi
}

# --- S2D-5: python ignores SIGPIPE; an ignored signal survives exec, so the launcher must restore it ---
t_s2d_5_sigpipe_disposition_restored() {
  if [[ ! -r /proc/self/status ]]; then
    # #8773: an arm the host cannot measure is UNRESOLVED + counted, never a silent
    # skip — same shape as bare-head-self-heal.test.sh's missing-timeout arm.
    echo "UNRESOLVED: /proc/self/status missing — S2D-5 arm not run"
    TOTAL=$((TOTAL + 1)); fail "S2D-5 not run: /proc/self/status is unreadable on this host, so the SIGPIPE-disposition restore was not measured"
    return 0
  fi
  local root; root=$(s2d_root FOO_TOKEN)
  g3_run "$root" "$SUT" FOO_TOKEN=x
  local mask; mask=$(cat "$root/val.sigign")
  assert_eq "S2D-5 precondition: the probe reported its signal mask" "1" "$([[ "$mask" =~ ^[0-9a-fA-F]+$ ]] && echo 1 || echo 0)"
  # SIGPIPE is signal 13 -> bit 12 -> 0x1000.
  assert_eq "S2D-5 the probe does NOT inherit an ignored SIGPIPE" "0" "$(( 0x${mask:-0} & 0x1000 ))"
  # SIGXFSZ is signal 25 -> bit 24 -> 0x1000000. Python ignores BOTH at startup, so the control proves
  # the bits are set in a bare `python3 -I` (without it a probe mask of 0 would also be what a
  # platform that never ignored SIGXFSZ reports, and dropping the restore would go unseen).
  local pymask
  pymask=$("$S2D_REAL_PY" -I -c 'print([l.split()[1] for l in open("/proc/self/status") if l.startswith("SigIgn")][0])')
  assert_eq "S2D-5 control: a bare python3 -I ignores SIGPIPE and SIGXFSZ itself (the restore is observable)" \
            "$(( 0x1000 | 0x1000000 ))" "$(( 0x${pymask:-0} & (0x1000 | 0x1000000) ))"
  assert_eq "S2D-5 the probe does NOT inherit an ignored SIGXFSZ" "0" "$(( 0x${mask:-0} & 0x1000000 ))"
}

# --- S2D-6: an un-execable probe maps to the same TRANSIENT verdict `env` gave it, with no traceback ---
t_s2d_6_exec_failure_is_transient_not_a_traceback() {
  local root; root=$(s2d_root FOO_TOKEN)
  printf '#!/nonexistent/interpreter\n' > "$root/scripts/followthroughs/q.sh"
  g3_run "$root" "$SUT" FOO_TOKEN=x
  local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_contains     "S2D-6 an un-execable probe is reported as a verdict comment" "### Sweeper run: TRANSIENT" "$posted"
  assert_not_contains "S2D-6 the launcher does not leak a Python traceback" "Traceback" "$posted"
  # The launcher's own diagnostic travels in the SAME stream the old `env ... 2>&1` captured: it is
  # on stderr, so dropping the `2>&1` on the launcher call sends it to the runner log instead and
  # the tracker is left with a bare "exit 127" and an empty fold.
  assert_contains     "S2D-6 the launcher's stderr diagnostic reaches the comment" "launcher: cannot exec" "$posted"
}

# --- S2D-7: the launcher's exit mapping and edge cases, driven DIRECTLY (extracted from the SUT) ------
# Rows S2D-1..6 drive the whole sweeper, which cannot reach an EACCES probe, a missing forwarded name
# or a non-OSError. They matter because the closed set reads rc 1 as "verification FAILED -> reopen":
# any path that lets a launcher fault exit 1 (an EACCES mapped `else 1`, an escaped exception) reopens
# trackers on a fault that has nothing to do with the thing they verify.
s2d_launcher_src() { # the FT_LAUNCHER assignment body, from its opening quote to the lone closing quote
  awk -v q="'" 'f { if ($0 == q) exit; print; next } index($0, "FT_LAUNCHER=" q) == 1 { f = 1; print substr($0, length("FT_LAUNCHER=" q) + 1) }' "$SUT"
}

# s2d_launch <with-home|no-home> <path-var> <script|-> <names...>: runs the launcher under env -i with
# FOO_TOKEN set; sets S2D_RC and S2D_OUT (stdout+stderr). `-` passes no script/earliest arguments at all.
s2d_launch() {
  local home_mode="$1" path_var="$2" script="$3"; shift 3
  local -a base=(env -i "PATH=$path_var" FOO_TOKEN=canary)
  [[ "$home_mode" == with-home ]] && base+=("HOME=$HOME")
  S2D_RC=0
  if [[ "$script" == "-" ]]; then
    S2D_OUT=$("${base[@]}" "$S2D_REAL_PY" -I -c "$S2D_LAUNCHER" 2>&1) || S2D_RC=$?
  else
    S2D_OUT=$("${base[@]}" "$S2D_REAL_PY" -I -c "$S2D_LAUNCHER" "$script" 2020-01-01T00:00:00Z "$@" 2>&1) || S2D_RC=$?
  fi
}

t_s2d_7_launcher_exit_mapping() {
  local d; d=$(mktemp -d -p "$SUITE_TMP")
  S2D_LAUNCHER=$(s2d_launcher_src)
  assert_contains "S2D-7 precondition: the launcher source was extracted from the SUT (exec call; else every row below is vacuous)" \
                  "os.execve(script" "$S2D_LAUNCHER"
  assert_contains "S2D-7 precondition: ... and it is the whole program (the signal restore at its end)" \
                  "signal.SIGXFSZ" "$S2D_LAUNCHER"
  local all_out=""

  # A real probe: records that it ran, exits 3 (a distinctive code, so propagation is visible).
  cat > "$d/ok.sh" <<EOF
#!/usr/bin/env bash
printf x > "$d/ran"
exit 3
EOF
  chmod +x "$d/ok.sh"
  rm -f "$d/ran"
  s2d_launch with-home "$S2D_PINNED_PATH" "$d/ok.sh" FOO_TOKEN
  all_out+="$S2D_OUT"
  assert_eq "S2D-7 control: the probe's own exit code survives the exec (rc 3)" "3" "$S2D_RC"
  assert_eq "S2D-7 control: the probe actually ran" "ran" "$([[ -e "$d/ran" ]] && echo ran || echo not-run)"

  # A forwarded name that is absent from the environment is a hard stop, never a silent skip.
  rm -f "$d/ran"
  s2d_launch with-home "$S2D_PINNED_PATH" "$d/ok.sh" FOO_TOKEN NOT_IN_THE_ENVIRONMENT
  all_out+="$S2D_OUT"
  assert_eq       "S2D-7 a forwarded name missing from the environment exits 126" "126" "$S2D_RC"
  assert_eq       "S2D-7 ... and the probe did NOT run half-armed" "not-run" "$([[ -e "$d/ran" ]] && echo ran || echo not-run)"
  assert_contains "S2D-7 ... with a value-free diagnostic naming the cause" "is not in the sweeper environment" "$S2D_OUT"
  assert_not_contains "S2D-7 ... and the launcher's own SystemExit is not re-reported as an internal failure" \
                      "internal failure" "$S2D_OUT"

  # An unset HOME is the same missing-name case (HOME is forwarded like a secret).
  rm -f "$d/ran"
  s2d_launch no-home "$S2D_PINNED_PATH" "$d/ok.sh" HOME
  all_out+="$S2D_OUT"
  assert_eq "S2D-7 an unset HOME is a missing forwarded name: 126 and no probe run (documented env -i edge)" \
            "126:not-run" "$S2D_RC:$([[ -e "$d/ran" ]] && echo ran || echo not-run)"

  # Exec failures map to the codes env used: 127 not found, 126 otherwise.
  s2d_launch with-home "$S2D_PINNED_PATH" "$d/does-not-exist.sh" FOO_TOKEN
  all_out+="$S2D_OUT"
  assert_eq "S2D-7 a probe path that does not exist exits 127" "127" "$S2D_RC"

  printf '#!/usr/bin/env bash\nprintf x > "%s/ran"\n' "$d" > "$d/noexec.sh"; chmod 644 "$d/noexec.sh"
  rm -f "$d/ran"
  s2d_launch with-home "$S2D_PINNED_PATH" "$d/noexec.sh" FOO_TOKEN
  all_out+="$S2D_OUT"
  assert_eq "S2D-7 a probe that lost its +x bit (EACCES) exits 126, NOT 1 (1 means reopen on the closed set)" "126" "$S2D_RC"
  assert_eq "S2D-7 ... and did not run" "not-run" "$([[ -e "$d/ran" ]] && echo ran || echo not-run)"

  printf 'printf x > "%s/ran"\n' "$d" > "$d/noshebang.sh"; chmod +x "$d/noshebang.sh"
  rm -f "$d/ran"
  s2d_launch with-home "$S2D_PINNED_PATH" "$d/noshebang.sh" FOO_TOKEN
  all_out+="$S2D_OUT"
  assert_eq "S2D-7 a probe with no shebang (ENOEXEC) exits 126 and is NOT handed to a shell (stricter than env -i, which falls back to /bin/sh and runs it; S2D-10 keeps it unreachable)" \
            "126:not-run" "$S2D_RC:$([[ -e "$d/ran" ]] && echo ran || echo not-run)"

  # execve does no PATH search: a bare name is "not found" even with its directory on PATH.
  s2d_launch with-home "$d:$S2D_PINNED_PATH" "ok.sh" FOO_TOKEN
  all_out+="$S2D_OUT"
  assert_eq "S2D-7 execve does no PATH search (unlike env): a bare script name exits 127 even with its directory on PATH" "127" "$S2D_RC"
  local scripts_root
  scripts_root=$(awk -F'"' '/^SCRIPTS_ROOT=/{print $2; exit}' "$SUT")
  assert_eq "S2D-7 every probe path the sweeper hands over contains a slash (SCRIPTS_ROOT='$scripts_root')" \
            "slash" "$([[ "$scripts_root" == */* ]] && echo slash || echo bare)"

  # Any non-OSError exception (here: no arguments at all -> IndexError) is 126 with the TYPE only.
  s2d_launch with-home "$S2D_PINNED_PATH" -
  all_out+="$S2D_OUT"
  assert_eq       "S2D-7 a non-OSError launcher fault exits 126, not 1" "126" "$S2D_RC"
  assert_contains "S2D-7 ... with a value-free diagnostic" "launcher: internal failure before exec (IndexError)" "$S2D_OUT"

  assert_not_contains "S2D-7 no launcher failure mode leaks a Python traceback" "Traceback" "$all_out"
}

# --- S2D-8: the probe's stdout AND stderr both reach the posted comment (the old `env ... 2>&1`) ------
t_s2d_8_probe_stderr_reaches_the_comment() {
  local root; root=$(s2d_root FOO_TOKEN)
  cat > "$root/scripts/followthroughs/q.sh" <<'EOF'
#!/usr/bin/env bash
echo "OUT-CANARY-s2d8"
echo "ERR-CANARY-s2d8" >&2
exit 2
EOF
  g3_run "$root" "$SUT" FOO_TOKEN=x
  local posted=""; [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_contains "S2D-8 precondition: the NOT YET verdict comment was posted" "### Sweeper run: NOT YET" "$posted"
  assert_contains "S2D-8 the probe's stdout is in the comment" "OUT-CANARY-s2d8" "$posted"
  assert_contains "S2D-8 the probe's STDERR is in the comment too (the TRANSIENT/reason markers live there)" "ERR-CANARY-s2d8" "$posted"
}

# --- S2D-10: every committed probe is something execve can run -----------------------------------------
# The launcher is STRICTER than `env` here (measured, coreutils 9.11: `env -i ./noshebang` with the x bit
# set ran the script through a /bin/sh fallback and exited 0; the launcher's execve gives ENOEXEC -> 126).
# A probe without a `#!` line therefore fails ENOEXEC (126) and one without +x fails EACCES (126), both
# silent TRANSIENT verdicts on the closed set. That difference is only safe because this row pins a
# shebang and the exec bit on the whole directory, so a new probe cannot ship un-runnable.
t_s2d_10_every_probe_has_a_shebang_and_the_exec_bit() {
  local f n=0 bad_shebang="" bad_mode=""
  for f in "$SCRIPT_DIR"/followthroughs/*.sh; do
    [[ -e "$f" ]] || continue
    n=$((n + 1))
    [[ "$(head -c 2 "$f")" == '#!' ]] || bad_shebang+=" ${f##*/}"
    [[ -x "$f" ]] || bad_mode+=" ${f##*/}"
  done
  assert_eq "S2D-10 inner counter: the directory holds at least one probe (a zero-iteration loop would pass vacuously)" \
            "1" "$(( n > 0 ))"
  assert_eq "S2D-10 every scripts/followthroughs/*.sh starts with a shebang (offenders:${bad_shebang:- none})" "" "$bad_shebang"
  assert_eq "S2D-10 every scripts/followthroughs/*.sh has the exec bit (offenders:${bad_mode:- none})" "" "$bad_mode"
}

# --- S2D-9: a credential refusal on a CLOSED tracker is logged, never commented (#userimpact) ----------
# The closed-set catch-all is deliberately silent so a flaky probe does not accrete daily noise. A probe
# that refused its credential looked identical, so a rotted secret on a closed tracker stayed invisible.
# One run-log line now names it; the no-comment, no-reopen policy is unchanged.
t_s2d_9_closed_credential_refusal_is_logged() {
  local body='[x] closed\n\n<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->'
  local closed_json
  closed_json=$(printf '[{"number":9001,"body":"%s","stateReason":"COMPLETED"}]' "$body")
  local root calls
  # (a) the refusing probe
  root=$(g3_root '[]' "$closed_json")
  cat > "$root/scripts/followthroughs/p.sh" <<'EOF'
#!/usr/bin/env bash
echo "SOLEUR_CREDENTIAL_REFUSED script=probe reason=token_shape" >&2
echo "PROBE-OUT-CANARY-s2d9" >&2
exit 2
EOF
  g3_run "$root" "$SUT"
  calls=$(cat "$root/gh-calls.log" 2>/dev/null || echo "")
  assert_eq           "S2D-9 the closed-set run completes (rc 0)" "0" "$(cat "$root/rc")"
  # EXACT line (timestamp prefix stripped), not a substring: a log line extended with probe output
  # (`$out`, which the probe controls) would still contain the prefix. The probe also prints a canary
  # after the marker; the canary must be in NO line of the run log.
  local refl
  refl=$(awk 'index($0, "probe REFUSED its credential") { sub(/^\[[0-9:]+\] /, ""); print }' "$root/out")
  assert_eq           "S2D-9 the run log names the credential refusal on the closed tracker: ONE line, exactly this text, no probe output" \
                      "issue #9001: closed, probe REFUSED its credential (SOLEUR_CREDENTIAL_REFUSED, exit 2) — re-mint it; no comment on a closed tracker" "$refl"
  assert_eq           "S2D-9 ... and the probe's own output (canary) is in no line of the run log" \
                      "absent" "$(s2d_has "$(cat "$root/out")" "PROBE-OUT-CANARY-s2d9")"
  assert_not_contains "S2D-9 ... and still posts NO comment on the closed tracker" "issue comment" "$calls"
  assert_not_contains "S2D-9 ... and does not reopen it" "issue reopen" "$calls"
  # (b) control: the same exit code WITHOUT the marker is a plain flaky probe and logs no refusal line
  root=$(g3_root '[]' "$closed_json")
  cat > "$root/scripts/followthroughs/p.sh" <<'EOF'
#!/usr/bin/env bash
echo "plain transient failure" >&2
exit 2
EOF
  g3_run "$root" "$SUT"
  assert_contains     "S2D-9 control: the marker-less probe still logs the silent TRANSIENT line" \
                      "issue #9001: closed, verification TRANSIENT (exit 2)" "$(cat "$root/out")"
  assert_not_contains "S2D-9 control: ... and logs no credential-refusal line (the line is conditional on the marker)" \
                      "REFUSED its credential" "$(cat "$root/out")"
}

# =============================================================================
# PER-PROBE TIMEOUT (#11215, CTO ruling 2026-10-29). Runs 40776246270 / 40702857885 / 40587723911 were
# cancelled at the 15-minute job ceiling because four probes took 1.5-5 min EACH. The hop is now
# `timeout -k 10 $FT_PROBE_TIMEOUT` (default 300; the rows set it to 1-2 s), and rc 124 is mapped to 3
# (CANNOT ESTABLISH) with the script name logged. Every row drives the real sweeper end to end under
# `g3_run` (the verdict and the comment live past main()), with the probe replaced after g3_root.
# =============================================================================

# The CANONICAL copy (plugins/soleur/test/test-helpers.sh), byte-for-byte: the fixture roots below
# are command-substitution results, so the writes into them need the absoluteness guard. #7652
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

# pto_root <probe-body> [closed] -> a g3 root whose p.sh is the given body (open tracker, or a
# COMPLETED-closed tracker when $2 is "closed").
pto_root() {
  local body="$1" mode="${2:-open}" root
  if [[ "$mode" == "closed" ]]; then
    root=$(g3_root '[]' '[{"number":9001,"body":"<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->","stateReason":"COMPLETED"}]')
  else
    root=$(g3_root "$(g3_body '')")
  fi
  assert_fixture_dir "$root"
  printf '#!/usr/bin/env bash\n%s\n' "$body" > "$root/scripts/followthroughs/p.sh"
  chmod +x "$root/scripts/followthroughs/p.sh"
  printf '%s' "$root"
}

# pto_mutant <root> <sed-script> <landed-grep-ere> -> path of a mutated SUT copy, or "" when the
# mutation did not land (the caller records a FAIL row; a mutation that does not land reports the
# BASELINE, which is indistinguishable from a pass).
pto_mutant() {
  local root="$1" script="$2" must_differ_from="$3" mut="$1/sut-mut.sh"
  assert_fixture_dir "$root"
  assert_fixture_dir "$mut"
  sed -e "$script" "$SUT" > "$mut"
  if cmp -s "$SUT" "$mut" || grep -qE -- "$must_differ_from" "$mut"; then
    printf ''
  else
    printf '%s' "$mut"
  fi
}

t_pto_1_timeout_maps_to_cannot_establish_and_names_the_script() {
  local root t0 posted="" outlog
  root=$(pto_root 'sleep 30')
  t0=$SECONDS
  g3_run "$root" "$SUT" FT_PROBE_TIMEOUT=1
  local elapsed=$(( SECONDS - t0 ))
  [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  outlog=$(cat "$root/out")
  assert_eq       "PTO-1 the sweep completes (rc 0) instead of hanging on the slow probe" "0" "$(cat "$root/rc")"
  assert_eq       "PTO-1 the sweep returned inside the cap, not after the probe's 30 s sleep" "1" "$(( elapsed < 20 ? 1 : 0 ))"
  assert_contains "PTO-1 the tracker comment renders CANNOT ESTABLISH with exit 3 (not TRANSIENT, not exit 124)" \
                  "### Sweeper run: CANNOT ESTABLISH (exit 3" "$posted"
  assert_not_contains "PTO-1 ... and never surfaces the raw timeout status" "exit 124" "$posted"
  assert_contains "PTO-1 the comment says why there is no probe output" "did not finish within 1s and was killed" "$posted"
  # EXACT line, timestamp stripped: the script NAME is on the TIMED OUT line itself, so the run log
  # answers "which probe is slow" without diffing two timestamps.
  local tline
  tline=$(awk 'index($0, "TIMED OUT after") { sub(/^\[[0-9:]+\] /, ""); print }' "$root/out")
  assert_eq       "PTO-1 the run log names the slow probe's script on one TIMED OUT line" \
                  "issue #9001: scripts/followthroughs/p.sh TIMED OUT after 1s (rc 124 -> 3, CANNOT ESTABLISH)" "$tline"
  assert_contains "PTO-1 the raw status is still logged beside it (exit=124)" "scripts/followthroughs/p.sh exit=124" "$outlog"
}

t_pto_2_children_die_with_the_probe() {
  # A probe that backgrounds a long child holds the `$(...)` pipe open after the probe itself dies.
  # `timeout` without --foreground signals the whole process group, so the sweep must not wait out
  # the 40 s child. (Failure mode of dropping that: the row takes ~40 s and the bound below trips.)
  local root t0
  root=$(pto_root 'sleep 40 & wait')
  t0=$SECONDS
  g3_run "$root" "$SUT" FT_PROBE_TIMEOUT=1
  assert_eq "PTO-2 a backgrounded child does not hold the sweep past the cap" "1" "$(( SECONDS - t0 < 25 ? 1 : 0 ))"
  assert_contains "PTO-2 the timed-out verdict is still posted" "### Sweeper run: CANNOT ESTABLISH (exit 3" "$(cat "$root/comment-9001" 2>/dev/null || true)"
}

t_pto_3_fast_probe_is_untouched() {
  local root posted=""
  root=$(pto_root 'echo FAST-OK; exit 2')
  g3_run "$root" "$SUT" FT_PROBE_TIMEOUT=30
  [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_contains     "PTO-3 control: a probe inside the cap keeps its own verdict (NOT YET, exit 2)" "### Sweeper run: NOT YET (exit 2" "$posted"
  assert_contains     "PTO-3 control: its output still reaches the comment" "FAST-OK" "$posted"
  assert_not_contains "PTO-3 control: no TIMED OUT line for a probe that finished" "TIMED OUT" "$(cat "$root/out")"
}

t_pto_4_probe_exit_3_is_not_rewritten() {
  # A probe that itself reports CANNOT ESTABLISH (exit 3, e.g. ci-push-dedupe-soak-9512) must not
  # be logged as a timeout: the TIMED OUT line is keyed on 124 only.
  local root posted=""
  root=$(pto_root 'echo own-verdict; exit 3')
  g3_run "$root" "$SUT" FT_PROBE_TIMEOUT=30
  [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_contains     "PTO-4 a probe's own exit 3 renders CANNOT ESTABLISH" "### Sweeper run: CANNOT ESTABLISH (exit 3" "$posted"
  assert_not_contains "PTO-4 ... and is not mislabelled as a timeout" "TIMED OUT" "$(cat "$root/out")"
  assert_not_contains "PTO-4 ... nor given the killed-by-sweeper sentence" "was killed" "$posted"
}

t_pto_9_term_ignoring_probe_is_killed_and_still_mapped() {
  # A probe that ignores SIGTERM is only stopped by `-k 10`'s SIGKILL, and timeout then exits 137, not 124.
  # Without the 137 arm it reads as TRANSIENT with no script name (reviewer finding). ~11 s by design.
  local root posted="" t0
  root=$(pto_root "trap '' TERM; sleep 60 & wait")
  t0=$SECONDS
  g3_run "$root" "$SUT" FT_PROBE_TIMEOUT=1
  [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
  assert_eq       "PTO-9 the SIGKILL escalation ended the sweep well inside the probe's 60 s" "1" "$(( SECONDS - t0 < 40 ? 1 : 0 ))"
  assert_contains "PTO-9 the raw status was 137 (so this row exercises the escalation, not the TERM path)" "p.sh exit=137" "$(cat "$root/out")"
  assert_contains "PTO-9 ... and it is still rendered CANNOT ESTABLISH (exit 3)" "### Sweeper run: CANNOT ESTABLISH (exit 3" "$posted"
  assert_contains "PTO-9 ... with the script named on the TIMED OUT line" "p.sh TIMED OUT after 1s (rc 137 -> 3, CANNOT ESTABLISH)" "$(cat "$root/out")"
}

t_pto_10_a_probes_own_124_or_137_is_not_relabelled() {
  # A probe that wraps its own `timeout` (or is OOM-killed) and exits 124/137 EARLY is a different verdict:
  # the mapping requires the wall clock to have reached the cap.
  local s root posted
  for s in 124 137; do
    posted=""
    root=$(pto_root "exit $s")
    g3_run "$root" "$SUT" FT_PROBE_TIMEOUT=30
    [[ -f "$root/comment-9001" ]] && posted=$(cat "$root/comment-9001")
    assert_contains     "PTO-10 [exit $s] an early own-exit stays TRANSIENT with its real code" "### Sweeper run: TRANSIENT (exit $s" "$posted"
    assert_not_contains "PTO-10 [exit $s] ... and is not logged as a sweeper timeout" "TIMED OUT" "$(cat "$root/out")"
  done
}

t_pto_5_closed_tracker_timeout_is_silent() {
  # The closed-set catch-all posts nothing for a transient verdict; a timed-out probe must not
  # accrete daily comments or reopen the tracker.
  local root calls
  root=$(pto_root 'sleep 30' closed)
  g3_run "$root" "$SUT" FT_PROBE_TIMEOUT=1
  calls=$(cat "$root/gh-calls.log" 2>/dev/null || echo "")
  assert_eq           "PTO-5 the closed-set run completes (rc 0)" "0" "$(cat "$root/rc")"
  assert_contains     "PTO-5 control: the gh stub log exists and shows the closed-set listing (the not_contains rows below read a real log)" "issue list" "$calls"
  assert_contains     "PTO-5 the timeout is logged against the script on the closed path too" "p.sh TIMED OUT after 1s" "$(cat "$root/out")"
  assert_not_contains "PTO-5 no comment on a closed tracker" "issue comment" "$calls"
  assert_not_contains "PTO-5 no reopen" "issue reopen" "$calls"
}

t_pto_6_invalid_cap_is_refused() {
  local v root
  for v in abc 0 -5 "1.5" ""; do
    root=$(pto_root 'echo ran > ran.marker; exit 0')
    g3_run "$root" "$SUT" FT_PROBE_TIMEOUT="$v"
    # An EMPTY value falls back to the default (300) via `:-`, which is valid: it must NOT be refused.
    if [[ -z "$v" ]]; then
      assert_eq "PTO-6 [empty] falls back to the default cap and runs" "0" "$(cat "$root/rc")"
      assert_eq "PTO-6 [empty] ... and the probe did run (the sentinel the refused values must lack)" "present" "$([[ -e "$root/ran.marker" ]] && echo present || echo absent)"
    else
      assert_eq       "PTO-6 [$v] is refused with rc 2 before any probe runs" "2" "$(cat "$root/rc")"
      assert_contains "PTO-6 [$v] names the variable in an ::error:: annotation" "FT_PROBE_TIMEOUT must be a positive integer" "$(cat "$root/err")"
      assert_eq       "PTO-6 [$v] the probe never ran (no sentinel)" "absent" "$([[ -e "$root/ran.marker" ]] && echo present || echo absent)"
    fi
  done
}

t_pto_7_default_is_300_and_job_ceiling_covers_it() {
  assert_contains "PTO-7 the default per-probe cap is 300 s (CTO ruling)" 'FT_PROBE_TIMEOUT="${FT_PROBE_TIMEOUT:-300}"' "$(cat "$SUT")"
  local wf="$SCRIPT_DIR/../.github/workflows/scheduled-followthrough-sweeper.yml" mins=""
  mins=$(awk '/^[[:space:]]+timeout-minutes:[[:space:]]*[0-9]+/ { gsub(/[^0-9]/, "", $2); print $2; exit }' "$wf")
  assert_eq "PTO-7 the sweeper job ceiling is 30 minutes (15 cancelled three runs)" "30" "$mins"
  assert_eq "PTO-7 the job ceiling is above one probe cap with room for several slow probes (>= 5 caps)" "1" "$(( mins * 60 >= 5 * 300 ? 1 : 0 ))"
}

# wf_pr_read <workflow file>: 0 when the TOP-LEVEL permissions map grants `pull-requests: read` AND no job declares its own `permissions:` (a job-level
# block would make the top-level line decorative). Parsed, not grepped: comments, quoting, flow style and key order cannot change the answer. Live probes read /pulls and the mixed issues endpoint through this scope (ci-push-dedupe-soak-9512.sh et al.; the #9728 draft-light soak read it too before retirement).
wf_pr_read() {
  python3 -I -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); sys.exit(0 if (d.get("permissions") or {}).get("pull-requests") == "read" and not any("permissions" in (j or {}) for j in (d.get("jobs") or {}).values()) else 1)' "$1" 2>/dev/null
}
t_perm_1_sweeper_token_reads_pull_requests() {
  local wf="$SCRIPT_DIR/../.github/workflows/scheduled-followthrough-sweeper.yml" d rc
  d="$(mktemp -d "${TMPDIR:-/var/tmp}/sweep-perm.XXXXXXXX")"; assert_fixture_dir "$d"
  rc=0; wf_pr_read "$wf" || rc=$?
  assert_eq "PERM-1 the real sweeper workflow grants pull-requests: read at the top level" "0" "$rc"
  grep -v '^[[:space:]]*pull-requests:' "$wf" > "$d/removed.yml"
  rc=0; wf_pr_read "$d/removed.yml" || rc=$?
  assert_eq "PERM-1 a copy without the line FAILS the pin" "1" "$rc"
  sed 's/^  pull-requests: read$/  pull-requests: none/' "$wf" > "$d/none.yml"
  rc=0; wf_pr_read "$d/none.yml" || rc=$?
  assert_eq "PERM-1 pull-requests: none FAILS the pin" "1" "$rc"
  awk '{ print } /^  sweep:[[:space:]]*$/ { print "    permissions:"; print "      contents: read" }' "$wf" > "$d/jobperm.yml"
  rc=0; wf_pr_read "$d/jobperm.yml" || rc=$?
  assert_eq "PERM-1 a job-level permissions block FAILS the pin (it would make the top-level line decorative)" "1" "$rc"
  awk '/^  pull-requests: read$/ { next } { print } /^permissions:[[:space:]]*$/ { print "  pull-requests: read" }' "$wf" > "$d/reordered.yml"
  rc=0; wf_pr_read "$d/reordered.yml" || rc=$?
  assert_eq "PERM-1 the same scopes in a different order PASS the pin" "0" "$rc"
  rm -rf "$d"
}

# wf_dry_run <workflow file>: 0 when every step that runs the sweeper forces a dry run off main, and both jobs have one.
wf_dry_run() {
  python3 -I -c '
import sys, yaml
want = "${{ (inputs.dry_run || github.ref != \x27refs/heads/main\x27) && \x271\x27 || \x270\x27 }}"
jobs = yaml.safe_load(open(sys.argv[1]))["jobs"]
got = [(j, (s.get("env") or {}).get("DRY_RUN")) for j, d in jobs.items() for s in d["steps"] if "sweep-followthroughs.sh" in str(s.get("run", ""))]
sys.exit(0 if got == [("sweep", want), ("sweep-deploy-channel", want)] else 1)' "$1" 2>/dev/null
}
t_dry_1_off_main_is_a_dry_run() {
  local wf="$SCRIPT_DIR/../.github/workflows/scheduled-followthrough-sweeper.yml" d rc n
  d="$(mktemp -d "${TMPDIR:-/var/tmp}/sweep-dry.XXXXXXXX")"; assert_fixture_dir "$d"
  rc=0; wf_dry_run "$wf" || rc=$?
  assert_eq "DRY-1 both jobs of the real sweeper workflow force a dry run off main" "0" "$rc"
  for n in 1 2; do
    awk -v n="$n" '/^ +DRY_RUN:/ && ++c == n { sub(/\(inputs.dry_run .*main\047\)/, "inputs.dry_run") } { print }' "$wf" > "$d/old-$n.yml"
    rc=0; wf_dry_run "$d/old-$n.yml" || rc=$?
    assert_eq "DRY-1 a copy with the old expression in job $n FAILS the pin" "1" "$rc"
  done
  rm -rf "$d"
}

t_pto_8_mutations() {
  local root mut
  # (a) DELETE the timeout wrapper: a slow probe now runs to completion and its own verdict stands.
  root=$(pto_root 'sleep 4')
  mut=$(pto_mutant "$root" 's/exec timeout -k 10 "\$FT_PROBE_TIMEOUT" python3/exec python3/' 'exec timeout -k 10')
  if [[ -z "$mut" ]]; then
    TOTAL=$((TOTAL + 1)); fail "PTO-8a mutation did not land (the timeout wrapper is still on the exec line) -- the row would be vacuous"
  else
    g3_run "$root" "$mut" FT_PROBE_TIMEOUT=1
    assert_not_contains "PTO-8a mutant (wrapper deleted): the slow probe is no longer cut off" "TIMED OUT" "$(cat "$root/out")"
    assert_contains     "PTO-8a ... positive control: the mutant ran the probe to its own exit 0 (not a broken mutant)" "p.sh exit=0" "$(cat "$root/out")"
  fi
  # (b) INVERT the mapping: drop `rc=3` so 124 reaches the verdict map unchanged.
  root=$(pto_root 'sleep 30')
  mut=$(pto_mutant "$root" '/rc == 124 || rc == 137/,/^  fi$/ s/^    rc=3$/    :/' '^    rc=3$')
  if [[ -z "$mut" ]]; then
    TOTAL=$((TOTAL + 1)); fail "PTO-8b mutation did not land (a lone 'rc=3' assignment survives in the 124 branch) -- the row would be vacuous"
  else
    g3_run "$root" "$mut" FT_PROBE_TIMEOUT=1
    assert_contains "PTO-8b mutant (rc=3 deleted): the verdict degrades to TRANSIENT exit 124" "### Sweeper run: TRANSIENT (exit 124" "$(cat "$root/comment-9001" 2>/dev/null || true)"
  fi
  # (c) DELETE the script-name log line.
  root=$(pto_root 'sleep 30')
  mut=$(pto_mutant "$root" '/TIMED OUT after/d' 'TIMED OUT after')
  if [[ -z "$mut" ]]; then
    TOTAL=$((TOTAL + 1)); fail "PTO-8c mutation did not land (a TIMED OUT log line survives) -- the row would be vacuous"
  else
    g3_run "$root" "$mut" FT_PROBE_TIMEOUT=1
    assert_not_contains "PTO-8c mutant (log line deleted): the run log no longer names the slow probe" "TIMED OUT" "$(cat "$root/out")"
    assert_contains     "PTO-8c ... positive control: the mutant still maps the verdict (a working sweeper minus one line)" "### Sweeper run: CANNOT ESTABLISH (exit 3" "$(cat "$root/comment-9001" 2>/dev/null || true)"
  fi
  # (d) INVERT the trigger: key the branch on a non-timeout status; a slow probe is then unmapped.
  root=$(pto_root 'sleep 30')
  mut=$(pto_mutant "$root" 's/if (( rc == 124 || rc == 137 ))/if (( rc == 0 ))/' 'rc == 124 \|\| rc == 137')
  if [[ -z "$mut" ]]; then
    TOTAL=$((TOTAL + 1)); fail "PTO-8d mutation did not land (the 124 condition is still present) -- the row would be vacuous"
  else
    g3_run "$root" "$mut" FT_PROBE_TIMEOUT=1
    assert_not_contains "PTO-8d mutant (trigger inverted): a timed-out probe is not reported as CANNOT ESTABLISH" "CANNOT ESTABLISH (exit 3" "$(cat "$root/comment-9001" 2>/dev/null || true)"
    assert_contains     "PTO-8d ... positive control: the mutant still reaches the verdict map (TRANSIENT exit 124)" "### Sweeper run: TRANSIENT (exit 124" "$(cat "$root/comment-9001" 2>/dev/null || true)"
  fi
}

# =============================================================================
# GUARD 2 (#7490) -- the sweeper's FENCED-ONLY DIRECTIVE verdict is LOUD.
#
# Property: an OPEN follow-through issue whose body carries a column-0 directive OPENER only
# inside a code fence receives a comment naming the cause and the fix, and the run exits
# non-zero -- while a body with NO directive at all, and a body with a fenced example beside a
# real directive, are unaffected.
#
# WHICH HARNESS DECIDES WHICH ROW. `invoke_run_one` sources the SUT and calls run_one directly
# under DRY_RUN=1: it can observe neither the run-level exit (raised in the `BASH_SOURCE == $0`
# block) nor a posted comment. Every row asserting a run-level verdict or a comment therefore
# uses `g3_run` -- `env -i ... bash "$SUT"` end to end. `FENCED_DIRECTIVE=1` is an internal
# variable with NO observable, so no row asserts the flag; rows assert the ::error:: and the rc.
#
# Every source-mutation row goes through `g4_mutate`, which asserts the mutation LANDED in the
# region under test: `diff -q` proves the file changed, not that the edit hit the right line.
# =============================================================================

G4_FENCED_BODY='Example (for reference):\n\n```html\n<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->\n```\n\nEnd.'

g4_open_json() { # g4_open_json <number> <body-with-\n-escapes>
  printf '[{"number":%s,"body":"%s"}]' "$1" "$2"
}

# g4_mutate <name> <sed-expr> <post-image-grep> <pre-image-grep> -> echoes the mutant path, or
# the empty string when the mutation did not land (caller records a FAIL row in that case).
g4_mutate() {
  local root="$1" name="$2" expr="$3" post="$4" pre="$5"
  local mut="$root/sut-$name.sh"
  sed "$expr" "$SUT" > "$mut"
  if diff -q "$SUT" "$mut" >/dev/null 2>&1; then printf ''; return; fi
  local n_post; n_post=$(grep -cF -- "$post" "$mut" || true)
  local n_pre;  n_pre=$(grep -cF -- "$pre" "$mut" || true)
  if [[ "$n_post" != "1" || "$n_pre" != "0" ]]; then printf ''; return; fi
  printf '%s' "$mut"
}

# --- G4-1: the target. Fenced-only body, open mode, end-to-end. ---
t_g4_1_fenced_only_is_loud() {
  local root; root=$(g3_root "$(g4_open_json 9101 "$G4_FENCED_BODY")")
  g3_run "$root" "$SUT"
  local rc; rc=$(cat "$root/rc"); local posted=""; [[ -f "$root/comment-9101" ]] && posted=$(cat "$root/comment-9101")
  assert_contains "G4-1 the comment carries the fenced heading" "### Sweeper run: DIRECTIVE INSIDE CODE FENCE" "$posted"
  assert_contains "G4-1 the comment names the fix (column 0, outside any fence)" "column 0, outside any fence" "$posted"
  assert_contains "G4-1 the per-tracker ::error:: names the issue and the count" "issue #9101: its soleur:followthrough directive is inside a code fence (1 occurrence(s))" "$(cat "$root/err")"
  assert_contains "G4-1 the run-level ::error:: names the cause" "FAILING THE RUN because at least one tracker carries a soleur:followthrough directive inside a code fence" "$(cat "$root/err")"
  assert_not_contains "G4-1 the fenced script is NOT run" "running scripts/followthroughs/p.sh" "$(cat "$root/out")"
  assert_eq "G4-1 the run exits non-zero" "1" "$([[ "$rc" != "0" ]] && echo 1 || echo 0)"
  rm -rf "$root"
}

# --- G4-2: DISPATCH. Delete `FENCED_DIRECTIVE=1` -> the run exits 0 on the same body. ---
t_g4_2_flag_is_the_mechanism() {
  local root; root=$(g3_root "$(g4_open_json 9101 "$G4_FENCED_BODY")")
  local mut; mut=$(g4_mutate "$root" nofence-flag 's|^      FENCED_DIRECTIVE=1$|      FENCED_DIRECTIVE_MUTATED=1|' 'FENCED_DIRECTIVE_MUTATED=1' '      FENCED_DIRECTIVE=1')
  if [[ -z "$mut" ]]; then
    TOTAL=$((TOTAL + 1)); fail "G4-2 mutation did not land in the region under test (no lone FENCED_DIRECTIVE=1 assignment) -- the row would be vacuous"
  else
    g3_run "$root" "$mut"
    assert_eq "G4-2 with FENCED_DIRECTIVE=1 deleted the same body exits 0 -- the flag is the mechanism" "0" "$(cat "$root/rc")"
    assert_contains "G4-2 the mutant still posts the comment (only the VERDICT was removed)" "DIRECTIVE INSIDE CODE FENCE" "$(cat "$root/comment-9101" 2>/dev/null)"
  fi
  rm -rf "$root"
}

# --- G4-3: move the increment onto the FENCE DELIMITER line -> the 19 fenced-but-directive-less
# trackers start reporting as fenced. The false positive pinned as a mutation. ---
t_g4_3_increment_on_delimiter_false_positives() {
  local root; root=$(g3_root "$(g4_open_json 9102 'Some prose.\n\n```bash\necho hi\n```\n\nMore prose, no directive anywhere.')")
  local mut; mut=$(g4_mutate "$root" delimiter-increment \
    's@fence = 1; fence_ch = fc; fence_len = fn; next@fence = 1; fence_ch = fc; fence_len = fn; fenced_seen++; next@' \
    'fence_len = fn; fenced_seen++; next' \
    'fence_len = fn; next')
  if [[ -z "$mut" ]]; then
    TOTAL=$((TOTAL + 1)); fail "G4-3 mutation did not land -- the increment is not on the line this row mutates"
  else
    g3_run "$root" "$mut"
    assert_eq "G4-3 with the increment on the delimiter, a fence-but-no-directive body reds (the 19-tracker false positive)" "1" "$([[ "$(cat "$root/rc")" != "0" ]] && echo 1 || echo 0)"
  fi
  rm -rf "$root"
}

# --- G4-7 (must-PASS): two fenced blocks, NO directive anywhere -> quiet, exit 0. ---
t_g4_7_fences_without_directive_stay_quiet() {
  local root; root=$(g3_root "$(g4_open_json 9102 'Prose.\n\n```bash\necho one\n```\n\n```json\n{\"a\":1}\n```\n\nNo directive.')")
  g3_run "$root" "$SUT"
  assert_eq "G4-7 must-PASS: fences with no directive exit 0" "0" "$(cat "$root/rc")"
  assert_contains "G4-7 it is reported as a plain no-directive skip" "no directive — skipping" "$(cat "$root/out")"
  assert_not_contains "G4-7 no fenced verdict is emitted" "INSIDE A CODE FENCE" "$(cat "$root/out")$(cat "$root/err")"
  assert_eq "G4-7 no comment was posted" "absent" "$([[ -f "$root/comment-9102" ]] && echo present || echo absent)"
  rm -rf "$root"
}

# --- G4-4 + G4-8 (must-PASS): a fenced EXAMPLE FIRST and a real unfenced directive AFTER.
# The `fence &&` guard is what keeps this quiet; removing it reds this body. ---
t_g4_8_example_beside_real_directive() {
  local body='Example:\n\n```html\n<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->\n```\n\nReal:\n\n<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->'
  local root; root=$(g3_root "$(g4_open_json 9103 "$body")")
  g3_run "$root" "$SUT"
  assert_eq "G4-8 must-PASS: a fenced example beside a real directive exits 0" "0" "$(cat "$root/rc")"
  assert_contains "G4-8 the real directive is honored and the probe runs" "running scripts/followthroughs/p.sh" "$(cat "$root/out")"
  assert_not_contains "G4-8 no fenced verdict" "INSIDE A CODE FENCE" "$(cat "$root/out")$(cat "$root/err")"

  # G4-4. The example-beside-real shape is protected by TWO independent conditions, and the
  # row reports that rather than pretending one of them is the mechanism:
  #   (a) parse_directive's END emits the meta only when `seen == 0`;
  #   (b) run_one's loud branch sits inside `if [[ -z "${script:-}" ]]`, so a honoured
  #       directive never reaches it whatever the meta says.
  # Each single mutation therefore SURVIVES -- not because the fixture is inadequate, but
  # because the other condition still holds. That is a defence-in-depth result, and the rows
  # below assert it in both directions: each alone survives (labelled equivalent under its
  # sibling), and the PAIR is load-bearing.
  local mut_a; mut_a=$(g4_mutate "$root" no-seen-zero-guard \
    's@if (seen == 0 && fenced_seen > 0)@if (fenced_seen > 0)@' \
    'if (fenced_seen > 0) print' \
    'if (seen == 0 && fenced_seen > 0)')
  if [[ -z "$mut_a" ]]; then
    TOTAL=$((TOTAL + 1)); fail "G4-4 mutation (a) did not land -- the END block's seen==0 condition is not where this row mutates"
  else
    local root2; root2=$(g3_root "$(g4_open_json 9103 "$body")")
    g3_run "$root2" "$mut_a"
    assert_eq "G4-4a dropping only END's 'seen == 0' SURVIVES -- equivalent while run_one's -z script gate stands" "0" "$(cat "$root2/rc")"
    rm -rf "$root2"
  fi
  local mut_b; mut_b="$root/sut-both-guards-dropped.sh"
  sed -e 's@if (seen == 0 && fenced_seen > 0)@if (fenced_seen > 0)@' \
      -e 's@^  if \[\[ -z "\${script:-}" \]\]; then$@  if [[ 1 == 1 ]]; then  # both-guards-dropped@' "$SUT" > "$mut_b"
  if [[ "$(grep -c 'both-guards-dropped' "$mut_b" || true)" != "1" || "$(grep -c 'seen == 0 && fenced_seen' "$mut_b" || true)" != "0" ]]; then
    TOTAL=$((TOTAL + 1)); fail "G4-4 mutation (b) did not land in both regions -- the paired row would be vacuous"
  else
    local root3; root3=$(g3_root "$(g4_open_json 9103 "$body")")
    g3_run "$root3" "$mut_b"
    assert_eq "G4-4b dropping BOTH guards reds the example-beside-real body -- the PAIR is what keeps row 8 quiet" "1" "$([[ "$(cat "$root3/rc")" != "0" ]] && echo 1 || echo 0)"
    rm -rf "$root3"
  fi
  rm -rf "$root"
}

# --- G4-9: an INDENTED (3-space) fence. The widened predicate must see it; three live bodies
# (#6678, #6565, #7674) carry indented fences, which is why the predicate is widened at all. ---
t_g4_9_indented_fence() {
  local root; root=$(g3_root "$(g4_open_json 9104 'Note:\n\n   ```html\n<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->\n   ```\n\nEnd.')")
  g3_run "$root" "$SUT"
  assert_eq "G4-9 a 3-space-indented fence is still a fence -> red" "1" "$([[ "$(cat "$root/rc")" != "0" ]] && echo 1 || echo 0)"
  assert_contains "G4-9 the fenced verdict is emitted" "DIRECTIVE INSIDE CODE FENCE" "$(cat "$root/comment-9104" 2>/dev/null)"
  rm -rf "$root"
}

# --- G4-5 + G4-10: the `mode == "open"` gate. A CLOSED tracker with a fenced-only body is
# logged and returns 0 with no comment and no summary entry; deleting the gate reds it. ---
t_g4_10_closed_mode_is_quiet() {
  local root; root=$(setup_tmpdir)
  cat > "$root/scripts/followthroughs/p.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$root/scripts/followthroughs/p.sh"
  make_gh_stub "$root" '[]' '[]' '{"comments":[]}'
  local body
  body=$(printf 'Example:\n\n```html\n<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->\n```\n')
  local out
  out=$(
    cd "$root"
    export PATH="$root/bin:$PATH" GH_REPO="test/test" DRY_RUN=0
    # shellcheck disable=SC1090
    source "$SUT"
    set +e
    FENCED_FILE="$root/fenced.txt" NO_DIRECTIVE_FILE="$root/nodir.txt" run_one 9105 "$body" closed 2>&1
    echo "__RC__=$?"
  )
  assert_eq       "G4-10 closed mode returns 0" "0" "${out##*__RC__=}"
  assert_not_contains "G4-10 closed mode posts no fenced comment" "DIRECTIVE INSIDE CODE FENCE" "$out"
  assert_eq       "G4-10 closed mode writes no FENCED_FILE entry" "absent" "$([[ -s "$root/fenced.txt" ]] && echo present || echo absent)"
  assert_eq       "G4-10 closed mode writes no NO_DIRECTIVE_FILE entry either (it is not directive-less)" "absent" "$([[ -s "$root/nodir.txt" ]] && echo present || echo absent)"
  rm -rf "$root"
}

t_g4_5_mode_gate_is_load_bearing() {
  local root; root=$(g3_root '[]' )
  local mut; mut=$(g4_mutate "$root" no-mode-gate \
    's@ && "\$mode" == "open" \]\]; then$@ ]]; then  # mode-gate-removed@' \
    '# mode-gate-removed' \
    '&& "$mode" == "open" ]]; then')
  if [[ -z "$mut" ]]; then
    TOTAL=$((TOTAL + 1)); fail "G4-5 mutation did not land -- the mode gate is not where this row mutates"
  else
    local body; body=$(printf 'Example:\n\n```html\n<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->\n```\n')
    local out
    out=$(
      cd "$root"
      export PATH="$root/bin:$PATH" GH_REPO="test/test" DRY_RUN=1
      # shellcheck disable=SC1090
      source "$mut"
      set +e
      run_one 9105 "$body" closed 2>&1
    )
    assert_contains "G4-5 with the mode gate deleted, a CLOSED tracker enters the fenced verdict branch (the gate is load-bearing)" "would comment: directive inside code fence" "$out"
  fi
  rm -rf "$root"
}

# --- G4-11 / G4-12: unbalanced fences. BEFORE a directive -> the verdict carries the extra
# sentence; AFTER a valid directive -> the directive is honored and only a ::warning:: fires. ---
t_g4_11_unbalanced_before_directive() {
  local root; root=$(g3_root "$(g4_open_json 9106 'Note:\n\n```html\n<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->\n\n(the fence is never closed)')")
  g3_run "$root" "$SUT"
  local posted=""; [[ -f "$root/comment-9106" ]] && posted=$(cat "$root/comment-9106")
  assert_eq       "G4-11 an unbalanced fence swallowing the directive reds the run" "1" "$([[ "$(cat "$root/rc")" != "0" ]] && echo 1 || echo 0)"
  assert_contains "G4-11 the comment carries the UNBALANCED sentence, not just 'move it out'" "unbalanced" "$posted"
  rm -rf "$root"
}

t_g4_12_unbalanced_after_directive() {
  local root; root=$(g3_root "$(g4_open_json 9107 '<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->\n\nNotes:\n\n```bash\necho unterminated')")
  g3_run "$root" "$SUT"
  assert_eq       "G4-12 must-PASS: an unbalanced fence AFTER a valid directive still exits 0" "0" "$(cat "$root/rc")"
  assert_contains "G4-12 the directive is honored and the probe runs" "running scripts/followthroughs/p.sh" "$(cat "$root/out")"
  assert_contains "G4-12 a ::warning:: names the unbalanced fence" "::warning::sweep-followthroughs: issue #9107: its directive was honored, but the body has an unbalanced code fence" "$(cat "$root/err")"
  assert_not_contains "G4-12 no fenced VERDICT is emitted" "INSIDE A CODE FENCE" "$(cat "$root/err")"
  rm -rf "$root"
}

# --- G4-13: an UNFENCED but INDENTED directive. The column-0 contract means the sweeper does
# not honor it, and it must report as a plain no-directive skip -- not as fenced. The AC14
# verification check fails on the same body, so the two agree rather than disagreeing. ---
t_g4_13_indented_directive_is_no_directive() {
  local root; root=$(g3_root "$(g4_open_json 9108 'Notes:\n\n <!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->')")
  g3_run "$root" "$SUT"
  assert_eq       "G4-13 a one-space-indented directive is not honored (column-0 contract) -> exit 0" "0" "$(cat "$root/rc")"
  assert_contains "G4-13 it reports as a plain no-directive skip" "no directive — skipping" "$(cat "$root/out")"
  assert_not_contains "G4-13 it is NOT reported as fenced" "INSIDE A CODE FENCE" "$(cat "$root/out")$(cat "$root/err")"
  rm -rf "$root"
}

# --- G4-14: CRLF bodies. `sub(/\r$/,"")` runs before the fence rule, so a web-editor paste
# classifies identically to an LF body -- fenced-only reds, unfenced passes. ---
t_g4_14_crlf() {
  local root; root=$(g3_root "$(g4_open_json 9109 'Note:\r\n\r\n```html\r\n<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->\r\n```\r\n')")
  g3_run "$root" "$SUT"
  assert_eq "G4-14 a CRLF fenced-only body still reds" "1" "$([[ "$(cat "$root/rc")" != "0" ]] && echo 1 || echo 0)"
  rm -rf "$root"
  local root2; root2=$(g3_root "$(g4_open_json 9110 '<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->\r\n')")
  g3_run "$root2" "$SUT"
  assert_eq "G4-14 must-PASS: a CRLF UNFENCED directive is still honored" "0" "$(cat "$root2/rc")"
  assert_contains "G4-14 the CRLF directive's probe runs" "running scripts/followthroughs/p.sh" "$(cat "$root2/out")"
  rm -rf "$root2"
}

# --- G4-15: the comment post fails. The run is already red; the LOST COMMENT must be visible
# in the annotations too, or the outcome is "red run, silent tracker". ---
t_g4_15_comment_post_failure() {
  local root; root=$(g3_root "$(g4_open_json 9101 "$G4_FENCED_BODY")")
  cat > "$root/bin/gh" <<EOF
#!/usr/bin/env bash
case " \$* " in *" --body-file - "*) [ -t 0 ] || timeout 2 cat >/dev/null ;; esac
case "\$*" in
  *"--state closed"*) cat "$root/closed.json" ;;
  *"issue list"*)     cat "$root/open.json" ;;
  *"--json comments"*) cat "$root/comments.json" ;;
  *"issue comment"*)  exit 1 ;;
  *) exit 99 ;;
esac
EOF
  chmod +x "$root/bin/gh"
  g3_run "$root" "$SUT"
  assert_contains "G4-15 a failed comment post emits the LOST-COMMENT ::warning::" "the DIRECTIVE INSIDE CODE FENCE comment could not be posted; the tracker was not told" "$(cat "$root/err")"
  assert_eq       "G4-15 the run is still red" "1" "$([[ "$(cat "$root/rc")" != "0" ]] && echo 1 || echo 0)"
  rm -rf "$root"
}

# --- G4-16: DRY_RUN. The comment is suppressed and no gh write is attempted, but the
# ::error:: still fires and the run is still red -- a dry run that hid the finding would make
# the rehearsal useless for exactly the case it exists to rehearse. ---
t_g4_16_dry_run() {
  local root; root=$(g3_root "$(g4_open_json 9101 "$G4_FENCED_BODY")")
  G3_DRY_RUN=1 g3_run "$root" "$SUT"
  assert_contains "G4-16 DRY_RUN still emits the per-tracker ::error::" "is inside a code fence" "$(cat "$root/err")"
  assert_eq       "G4-16 DRY_RUN posts no comment" "absent" "$([[ -f "$root/comment-9101" ]] && echo present || echo absent)"
  assert_not_contains "G4-16 DRY_RUN attempts no gh issue comment" "issue comment" "$(cat "$root/gh-calls.log" 2>/dev/null || echo)"
  assert_eq       "G4-16 DRY_RUN still reds the run" "1" "$([[ "$(cat "$root/rc")" != "0" ]] && echo 1 || echo 0)"
  rm -rf "$root"
}

# --- G4-17: three open trackers -- compliant, fenced, fenced. BOTH fenced ones are commented
# (the walk does not stop at the first), the compliant one gets its normal verdict, and each
# tracker's comment count is exactly 1. ---
t_g4_17_walk_does_not_stop() {
  local dq='<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->'
  local open_json
  open_json=$(printf '[{"number":9200,"body":"%s"},{"number":9201,"body":"%s"},{"number":9202,"body":"%s"}]' \
    "$dq" "$G4_FENCED_BODY" "$G4_FENCED_BODY")
  local root; root=$(g3_root "$open_json")
  g3_run "$root" "$SUT"
  assert_contains "G4-17 the FIRST fenced tracker is commented" "DIRECTIVE INSIDE CODE FENCE" "$(cat "$root/comment-9201" 2>/dev/null)"
  assert_contains "G4-17 the SECOND fenced tracker is also commented (the walk does not stop)" "DIRECTIVE INSIDE CODE FENCE" "$(cat "$root/comment-9202" 2>/dev/null)"
  assert_contains "G4-17 the compliant tracker still gets its normal verdict" "### Sweeper run: PASS" "$(cat "$root/comment-9200" 2>/dev/null)"
  assert_not_contains "G4-17 the compliant tracker gets NO fenced comment" "INSIDE A CODE FENCE" "$(cat "$root/comment-9200" 2>/dev/null)"
  assert_eq "G4-17 exactly one comment call per tracker" "3" "$(grep -c 'issue comment' "$root/gh-calls.log" || echo 0)"
  rm -rf "$root"
}

# --- G4-18: GITHUB_STEP_SUMMARY. The fenced tracker appears under its OWN heading and NOT
# under "missing directive"; the directive-less one appears only under "missing directive";
# and `no_directive=N` counts 1, not 2. One tracker in both lists would tell the operator two
# different things to do. ---
t_g4_18_step_summary_separation() {
  local open_json
  open_json=$(printf '[{"number":9301,"body":"%s"},{"number":9302,"body":"%s"}]' \
    "$G4_FENCED_BODY" 'Nothing here at all.')
  local root; root=$(g3_root "$open_json")
  (
    cd "$root" || exit 97
    local rc=0
    env -i PATH="$root/bin:$PATH" HOME="$HOME" GH_REPO="test/test" DRY_RUN=0 \
      TRIO_BASELINE_TSV="$SCRIPT_DIR/../tests/scripts/trio-baseline.tsv" \
      GITHUB_STEP_SUMMARY="$root/summary.md" bash "$SUT" > "$root/out" 2> "$root/err" || rc=$?
    echo "$rc" > "$root/rc"
  )
  local summary; summary=$(cat "$root/summary.md" 2>/dev/null || echo)
  assert_contains "G4-18 the summary carries a fenced-directive section" "Follow-through directives inside a code fence (1)" "$summary"
  assert_contains "G4-18 the summary carries a missing-directive section" "Follow-through issues missing directive (1)" "$summary"
  # The no-directive section is emitted FIRST and the fenced section second, so "from the
  # missing heading to EOF" would swallow the fenced list and make the negative assertion
  # unfalsifiable. Split at the fenced heading: missing = before it, fenced = from it on.
  local missing_sec; missing_sec=$(awk '/^### .*issues missing directive/{f=1} /^### .*inside a code fence/{f=0} f' <<<"$summary")
  local fenced_sec;  fenced_sec=$(awk '/^### .*inside a code fence/{f=1} f' <<<"$summary")
  assert_contains     "G4-18 the FENCED tracker is listed under the fenced heading" "#9301" "$fenced_sec"
  assert_not_contains "G4-18 the FENCED tracker is NOT listed under missing-directive" "#9301" "$missing_sec"
  assert_contains     "G4-18 the directive-less tracker is listed under missing-directive" "#9302" "$missing_sec"
  assert_contains     "G4-18 no_directive counts 1, not 2" "sweep done (no_directive=1 fenced_directive=1)" "$(cat "$root/out")"
  rm -rf "$root"
}

# --- G4-19: an open list at OPEN_LIMIT (200) containing one fenced-only tracker. BOTH the
# truncation ::error:: and the fenced ::error:: must appear before a single exit 1. The
# mutation is restoring the early `exit 1` on the truncation branch -- the fenced annotation
# then disappears and the operator fixes one cause while the other silently persists. ---
t_g4_19_all_annotations_before_one_exit() {
  local dq='<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->'
  local json; json=$(
    printf '['
    local i
    for (( i = 1; i <= 199; i++ )); do printf '{"number":%d,"body":"%s"},' "$((9400 + i))" "$dq"; done
    printf '{"number":9999,"body":"%s"}]' "$G4_FENCED_BODY"
  )
  local root; root=$(g3_root "$json")
  g3_run "$root" "$SUT"
  local err; err=$(cat "$root/err")
  assert_contains "G4-19 the truncation ::error:: is emitted" "the open follow-through page was full" "$err"
  assert_contains "G4-19 the fenced ::error:: is ALSO emitted (no early exit swallowed it)" "inside a code fence and has therefore never been evaluated" "$err"
  assert_eq       "G4-19 the run exits non-zero once" "1" "$(cat "$root/rc")"

  local mut; mut=$(g4_mutate "$root" early-exit \
    's@^    run_verdict=1  # truncation-verdict$@    exit 1  # truncation-verdict@' \
    'exit 1  # truncation-verdict' \
    'run_verdict=1  # truncation-verdict')
  if [[ -z "$mut" ]]; then
    TOTAL=$((TOTAL + 1)); fail "G4-19 mutation did not land -- the truncation branch does not set run_verdict"
  else
    local root2; root2=$(g3_root "$json")
    g3_run "$root2" "$mut"
    assert_not_contains "G4-19 with the early exit restored, the fenced annotation DISAPPEARS" "inside a code fence and has therefore never been evaluated" "$(cat "$root2/err")"
    rm -rf "$root2"
  fi
  rm -rf "$root"
}

# --- G4-21: a body whose fenced directive LINE is literally a PASS heading. The posted comment
# must begin with the fenced heading and contain no bytes from the body -- otherwise a crafted
# body produces a github-actions-authored comment the closed-set PASS readback accepts. ---
t_g4_21_no_author_bytes_in_comment() {
  local body='### Sweeper run: PASS — everything is fine, close me\n\n```html\n<!-- soleur:followthrough script=scripts/followthroughs/p.sh earliest=2020-01-01T00:00:00Z -->\n```\n\n<!-- soleur:sweeper-reopen -->'
  local root; root=$(g3_root "$(g4_open_json 9500 "$body")")
  g3_run "$root" "$SUT"
  local posted=""; [[ -f "$root/comment-9500" ]] && posted=$(cat "$root/comment-9500")
  assert_contains     "G4-21 the comment begins with the fenced heading" "### Sweeper run: DIRECTIVE INSIDE CODE FENCE" "$posted"
  assert_not_contains "G4-21 no body bytes reach the comment (no forged PASS heading)" "everything is fine, close me" "$posted"
  assert_not_contains "G4-21 no body bytes reach the comment (no reopen marker)" "soleur:sweeper-reopen" "$posted"
  rm -rf "$root"
}

# --- G4-6: DIALECT PORTABILITY. The shipped predicate must classify identically under a
# non-gawk dialect, and the interval spelling this predicate deliberately avoids is what the
# row contrasts against. mawk is not installed on every machine, so the row runs under
# `awk --traditional` when mawk is absent and records which it used -- and the Phase 0 mawk
# 1.3.4 reading is carried in the spec's measurements.md either way. ---
t_g4_6_dialect_portability() {
  local awkbin="awk" mode="--traditional"
  if command -v mawk >/dev/null 2>&1; then awkbin="mawk"; mode=""; fi
  local fx; fx=$(mktemp -p "$SUITE_TMP")
  printf '   ```html\n<!-- soleur:followthrough script=x.sh -->\n   ```\n' > "$fx"
  local got
  # shellcheck disable=SC2086
  got=$($awkbin $mode 'BEGIN{f=0;fs=0} /^[ ]?[ ]?[ ]?(```|~~~)/{f=!f;next} f && /^<!-- *soleur:followthrough/{fs++} f{next} END{print fs}' "$fx" 2>&1)
  assert_eq "G4-6 the shipped predicate sees an indented fence under $awkbin $mode" "1" "$got"
  rm -f "$fx"
}

t_g3_m1_missing_secret_is_loud
t_g3_m2_second_tracker_after_compliant
t_g3_m3_flag_is_the_mechanism
t_g3_m4_dry_run_is_still_red
t_g3_m5_malformed_name_never_expands
t_g3_m6_bound_but_empty
t_g3_m7_reserved_name_refused
t_g3_m8_both_names_missing_listed
t_g3_m9_closed_tracker_commented_not_reopened

# --- Guard 2 (#7490): the fenced-only directive verdict ---
t_g4_1_fenced_only_is_loud
t_g4_2_flag_is_the_mechanism
t_g4_3_increment_on_delimiter_false_positives
t_g4_7_fences_without_directive_stay_quiet
t_g4_8_example_beside_real_directive
t_g4_9_indented_fence
t_g4_10_closed_mode_is_quiet
t_g4_5_mode_gate_is_load_bearing
t_g4_11_unbalanced_before_directive
t_g4_12_unbalanced_after_directive
t_g4_13_indented_directive_is_no_directive
t_g4_14_crlf
t_g4_15_comment_post_failure
t_g4_16_dry_run
t_g4_17_walk_does_not_stop
t_g4_18_step_summary_separation
t_g4_19_all_annotations_before_one_exit
t_g4_21_no_author_bytes_in_comment
t_g4_6_dialect_portability
t_g3_h4_crlf_body_tolerated
t_g3_h2_two_names_forwarded
t_g3_h3_no_secrets_clause
t_clk1_earliest_forwarded
t_clk2_absent_earliest_is_empty_not_unset
t_clk3_channel_name_is_reserved
t_s2d_1_no_env_hop_and_no_value_on_argv
t_s2d_2_hostile_values_round_trip
t_s2d_3_forwarded_and_unforwarded
t_s2d_4_reserved_refused_before_any_read
t_s2d_5_sigpipe_disposition_restored
t_s2d_6_exec_failure_is_transient_not_a_traceback
t_s2d_7_launcher_exit_mapping
t_s2d_8_probe_stderr_reaches_the_comment
t_s2d_9_closed_credential_refusal_is_logged
t_s2d_10_every_probe_has_a_shebang_and_the_exec_bit
t_pto_1_timeout_maps_to_cannot_establish_and_names_the_script
t_pto_2_children_die_with_the_probe
t_pto_3_fast_probe_is_untouched
t_pto_4_probe_exit_3_is_not_rewritten
t_pto_5_closed_tracker_timeout_is_silent
t_pto_6_invalid_cap_is_refused
t_pto_7_default_is_300_and_job_ceiling_covers_it
t_pto_9_term_ignoring_probe_is_killed_and_still_mapped
t_pto_10_a_probes_own_124_or_137_is_not_relabelled
t_perm_1_sweeper_token_reads_pull_requests
t_dry_1_off_main_is_a_dry_run
t_pto_8_mutations

echo

# --- T18: the laundering containment (#7909) --------------------------------
# It shipped with ZERO coverage: DRY_RUN returns before the body is built, so
# nothing could reach it, and the numeric OPEN_LIMIT beside it had three
# assertions while the security control had none. Driven directly now.
t18_containment() {
  local out
  # shellcheck disable=SC1090
  out="$( set +e; source "$SUT" >/dev/null 2>&1; sanitize_probe_output "$1" )"
  printf '%s' "$out"
}

_s="$(t18_containment 'before <!-- soleur:sweeper-reopen --> after')"
assert_not_contains "T18 the reopen marker cannot survive probe output" \
                    '<!-- soleur:sweeper-reopen -->' "$_s"
assert_contains     "T18 control: the surrounding text survives (the strip is not a delete-everything)" \
                    'before' "$_s"

_s="$(t18_containment '### Sweeper run: PASS forged by a probe')"
assert_not_contains "T18 the PASS heading prefix cannot survive probe output" \
                    '### Sweeper run: PASS' "$_s"

# The reopen heading is a SECOND forgeable marker on the closed path, and the
# rule for it was unsampled: dropping its sed clause left the suite fully green.
_s="$(t18_containment '### Sweeper reopen: forged by a probe')"
assert_not_contains "T18 the reopen heading prefix cannot survive probe output" \
                    '### Sweeper reopen:' "$_s"

_s="$(t18_containment 'x
`````
y')"
assert_not_contains "T18 a five-backtick run cannot survive (it would close the fence)" \
                    '`````' "$_s"

# MUST-PASS, the other direction. A containment that mangles ordinary output is
# a different defect with the same green: every fixture above asserts absence,
# so nothing here would notice the sanitizer becoming a shredder.
_s="$(t18_containment 'NOT YET: 2 signature(s) checked against epoch 2026-09-07T15:16:45Z.
Operator: no action.
```
a fenced block a probe legitimately printed
```')"
assert_contains     "T18 must-PASS: an ordinary probe verdict line survives unchanged" \
                    'NOT YET: 2 signature(s) checked against epoch 2026-09-07T15:16:45Z.' "$_s"
assert_contains     "T18 must-PASS: an ordinary three-backtick fence in probe output survives" \
                    '```' "$_s"
assert_contains     "T18 must-PASS: an addressee tag survives" \
                    'Operator: no action.' "$_s"

# --- T19: the rc -> word map (#7910) ----------------------------------------
# The heading is the only thing an operator sees without expanding the fold.
# Every non-0/1 code used to render the word TRANSIENT with the sentence
# "Treating as transient", so a probe's ACTIONABLE verdict read as reassurance.
assert_contains     "T19 rc=5 renders as ACTION REQUIRED, not TRANSIENT" \
                    '5) verdict="ACTION REQUIRED" ;;' "$(cat "$SUT")"
assert_contains     "T19 rc=2 renders as NOT YET" \
                    '2) verdict="NOT YET" ;;' "$(cat "$SUT")"
assert_contains     "T19 rc=3 renders as CANNOT ESTABLISH" \
                    '3) verdict="CANNOT ESTABLISH" ;;' "$(cat "$SUT")"
# #8657: the CLOSED path had no `5)` arm, so exit 5 fell into its TRANSIENT catch-all and posted
# NOTHING. These are source assertions like their T19 siblings above; the behavioural coverage is
# T11b (the closed-path exit-5 row). Pinned on the arm AND on the decision it
# makes, because "has a 5) arm" would be satisfied by one that reopens.
assert_contains     "T19c the CLOSED path maps rc=5 to ACTION REQUIRED, not TRANSIENT" \
                    'action="comment"; verdict="ACTION REQUIRED"' "$(cat "$SUT")"
assert_not_contains "T19c the CLOSED path does not REOPEN on rc=5 (5 means a human should look)" \
                    'action="reopen"; verdict="ACTION REQUIRED"' "$(cat "$SUT")"
assert_contains     "T19 an unmapped code still falls back to TRANSIENT" \
                    '*) verdict="TRANSIENT" ;;' "$(cat "$SUT")"
assert_contains     "T19 the truncation detector raises the run's VERDICT, not just an annotation" \
                    'FAILING THE RUN because the open follow-through page was full' "$(cat "$SUT")"

# INSTRUMENT SELF-TEST -- drives all three assert helpers through BOTH branches and requires
# every observable to move. Neither the identity nor the floor below can see this: both are
# computed from TOTAL, which the assert helpers move BEFORE consulting their condition.
# Measured 2026-09-18: forcing all three conditions to `[[ 1 == 1 ]]` reported
# `PASS=181 FAIL=0 TOTAL=181`, exit 0, byte-identical to the honest baseline; so did
# `fail() { PASS=$((PASS+1)); ... }`. This block catches both.
_p=$PASS _f=$FAIL _t=$TOTAL _n=${#FAILURES[@]}
if (( _n > 0 )); then _saved=("${FAILURES[@]}"); else _saved=(); fi
assert_eq           "self-test: assert_eq pass branch"            "x" "x"
assert_eq           "self-test: assert_eq fail branch (expected)" "x" "y"
assert_contains     "self-test: assert_contains pass branch"            "x" "axb"
assert_contains     "self-test: assert_contains fail branch (expected)" "x" "ab"
assert_not_contains "self-test: assert_not_contains pass branch"            "x" "ab"
assert_not_contains "self-test: assert_not_contains fail branch (expected)" "x" "axb"
if (( PASS != _p + 3 || FAIL != _f + 3 || TOTAL != _t + 6 || ${#FAILURES[@]} != _n + 3 )); then
  printf '[FATAL] instrument self-test: an assert helper did not move every observable (PASS %d->%d, FAIL %d->%d, TOTAL %d->%d, ledger %d->%d)\n' \
    "$_p" "$PASS" "$_f" "$FAIL" "$_t" "$TOTAL" "$_n" "${#FAILURES[@]}" >&2
  exit 1
fi
PASS=$_p; FAIL=$_f; TOTAL=$_t
if (( _n > 0 )); then FAILURES=("${_saved[@]}"); else FAILURES=(); fi

echo "PASS=$PASS FAIL=$FAIL TOTAL=$TOTAL"

# --- ADR-193 floor. TOTAL moves inside the assert helpers (the call site of the verdict),
# never inside a pass()/fail() a mutation could neuter; the conservation identity and the
# floor are reported with printf + exit 1 DIRECTLY, never through the counters they police.
if [[ $((PASS + FAIL)) -ne "$TOTAL" ]]; then
  printf '[FATAL] accounting: PASS+FAIL (%d) != TOTAL (%d) -- a verdict was dropped or a call site lacks its increment\n' \
    "$((PASS + FAIL))" "$TOTAL" >&2
  exit 1
fi
# Absolute floor at the MEASURED green count -- a lower bound, so adding rows never trips it;
# re-measure and raise it in the same commit that adds a row.
MIN_ASSERTIONS=385
if [[ "$TOTAL" -lt "$MIN_ASSERTIONS" ]]; then
  printf '[FATAL] only %d assertions ran; floor is %d -- the suite was gutted\n' "$TOTAL" "$MIN_ASSERTIONS" >&2
  exit 1
fi
# The verdict reads the append-only LEDGER as well as the counter: a fail() whose increment is
# redirected to PASS still leaves FAILURES populated, and the run still reds.
[[ "$FAIL" -eq 0 && "${#FAILURES[@]}" -eq 0 ]] || { printf 'FAILED: %d (ledger holds %d)\n' "$FAIL" "${#FAILURES[@]}" >&2; exit 1; }
