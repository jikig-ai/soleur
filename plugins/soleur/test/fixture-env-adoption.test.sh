#!/usr/bin/env bash
# Guard 5 — fixture-env adoption (static).
#
# PROPERTY. Every test file that spawns `git` with a MUTATING invocation, in the roots Phase 2
# (#7849) covered, obtains its environment from the shared fixture-env helper — and every shell call
# of that helper checks its return.
#
# WHY THIS FILE EXISTS. Review found Phase 2 otherwise unverified: the mutation battery
# (git-fixture-env.mutation.sh) and `tsc` both stay GREEN if the conversions are simply skipped.
# They assert that the HELPER is correct, never that anything CALLS it. This guard is the only thing
# in the repository that reddens when someone reverts a conversion.
#
# ── ASSEMBLY: TWO INDEPENDENT DERIVATIONS, DIFFERENCED ────────────────────────────────────────────
#
#   A = git-spawn sites, derived from INVOCATION SHAPE (never from a name mention).
#   B = fixture-env helper CALL sites, derived from call syntax.
#   DIFFERENCE = A \ B, PRINTED IN FULL, and every member must be accounted for by one of the two
#   declared lists below.
#
# Differenced, not counted. Equal cardinality does not imply the same set: convert one suite while
# a second regresses and a count comparison reads green over both. (Harness row H1 mutates this
# check into a count comparison and requires RED.)
#
# Each derivation carries its OWN non-empty floor. A derivation that returns empty makes every
# set-equality assertion pass for the wrong reason — the failure mode a guard like this dies of.
#
# ── ANCHOR ON SYNTAX, NEVER ON A BARE TOKEN ───────────────────────────────────────────────────────
#
# A body-grep sees comments, prose and test DATA. This repo has shipped guards that matched their
# own explanatory paragraph and stayed green under the exact mutation they existed to catch; on this
# branch an assertion reading `"gitCleanEnv" not in source` matched the comment naming the old
# helper. So:
#   * comment lines are dropped before matching (`//`, `*`, `#` at line start);
#   * for shell, quoted spans are stripped BEFORE the command-position match, because
#     `detect_bypass "cd /tmp && git commit --no-verify"` (tests/hooks/test_incidents.sh:169) and
#     `echo "... (git fetch --unshallow) ..."` (infra-config-apply.test.sh:1487) are test DATA, not
#     spawns, and both matched a naive command-position regex;
#   * for code, a single-quoted or backtick span CONTAINING a double quote is code-as-data and is
#     stripped, because `classify('const child = spawn("git", ["status"]);')`
#     (cron-containment-classify.test.ts:408) is a classifier's INPUT, not a spawn. Plain
#     `spawnSync('git', ['init'])` is untouched by that rule — it has no embedded double quote.
#
# ── READ vs MUTATE, FAIL-CLOSED ───────────────────────────────────────────────────────────────────
#
# The property is about fixtures that WRITE. A suite running `git rev-parse --show-toplevel` against
# the real checkout to find the repo root needs no fixture environment and requiring one would be
# noise. So a spawn is classified by its subcommand token, with the READ set as an explicit
# ALLOWLIST: an unknown or absent verb classifies as MUTATING. That direction is deliberate — an
# omission in a write list is fail-OPEN (a new mutating verb reads green), an omission in the read
# list is fail-CLOSED and merely asks an author for a helper they may not have needed.
#
# ── SCOPE ─────────────────────────────────────────────────────────────────────────────────────────
#
# The plan's stated roots are `apps/web-platform/test/**`, `tests/**` and `.github/scripts/test/**`.
# MEASUREMENT CONTRADICTED THAT and the scope below is the corrected one: three of Phase 2's own
# conversions live outside those roots (`test/pre-merge-rebase.test.ts`,
# `plugins/soleur/test/welcome-hook.test.ts`, `apps/web-platform/infra/workspaces-luks-loopback.test.sh`)
# and BOTH #7889 deferrals live under `plugins/soleur/test/`. A guard scoped to the literal three
# would have been blind to over a third of the work it exists to verify. The scope is therefore
# "the plan's declared roots, plus every root in which Phase 2 landed a conversion", stated per
# language because the code and shell conversions landed in different roots.
#
# One root is DELIBERATELY OUTSIDE the shell scope and is NOT hidden: `plugins/soleur/test/*.sh`
# holds 20+ suites that `git init` a fixture and never call the builder. Phase 2 did not cover them.
# They are counted, printed and ratcheted at the bottom of this file rather than absorbed silently —
# the same treatment Guard 3 gives its unchokepointed set.
#
# ── DISPOSITION OF THE TWO #7889 DEFERRALS ────────────────────────────────────────────────────────
#
# `gdpr-gate-repo-scan.test.ts` and `web-platform-runtime-plugin-trigger.test.ts` are still on the
# weaker `gitCleanEnv()`. They belong in the DIFFERENCE SET, not in the waiver list, and they are
# listed under DEFERRED below. The reasoning: the waiver list records suites that are CORRECT as
# they stand and will never be converted; the difference set records suites that are NOT correct and
# whose entry must be deleted when they are fixed. These two are the second kind — `gitCleanEnv()`
# gives the prefix sweep but none of the three things a fixture that WRITES needs (an identity, a
# discovery ceiling, config hermeticity), so `git init` under it still walks up into an enclosing
# repository. Filing them as waivers would assert they are fine, which is false, and would make the
# guard permanently silent about them. As DEFERRED entries the guard prints them on every run, and
# the stale-entry assertion below FORCES the entry to be removed the moment either is converted.
#
# ── SELF-DISCIPLINE ───────────────────────────────────────────────────────────────────────────────
#
# `set -uo pipefail` (never `-e`: this guard accumulates and reports, it does not stop at the first
# finding). Never `grep -q` on a pipe — under `pipefail` an early match closes the pipe, the
# producer takes SIGPIPE and the pipeline exits non-zero EVEN THOUGH GREP MATCHED. `grep -c` and
# herestrings only. The assertion-count floor is reported with `printf` + `exit 1` and never through
# `fail()`, because it backstops `fail()` (ADR-193).
#
# This suite does NOT source test-helpers.sh: that file arms the git tripwire, and this guard must
# stay runnable while diagnosing a hostile environment.
#
# Auto-registered by the `plugins/soleur/test/*.test.sh` glob in scripts/test-all.sh — no
# `run_suite` line, which would double-run it.
#
# Refs #7849.

export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$SCRIPT_DIR" in
  ""|/|//|/.) printf 'FATAL: SCRIPT_DIR degenerate (%s); refusing\n' "$SCRIPT_DIR" >&2; exit 2 ;;
  /*) : ;;
  *) printf 'FATAL: SCRIPT_DIR is relative; refusing\n' >&2; exit 2 ;;
esac
readonly SCRIPT_DIR
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)" || exit 2
readonly REPO_ROOT
cd "$REPO_ROOT" || { printf 'FATAL: cannot cd to REPO_ROOT %s\n' "$REPO_ROOT" >&2; exit 2; }

# `comm` compares in the collation `sort` produced. Under a UTF-8 locale glibc ignores punctuation
# at the primary level, so `a-b/c.ts` and `a/b-c.ts` order differently than byte order and `comm`
# emits an undefined diff over input it considers unsorted. Pinned, and pinned again per call.
export LC_ALL=C

PASS=0
FAIL=0
ASSERTIONS=0

pass() { printf '  [ok]   %s\n' "$1"; PASS=$((PASS+1)); ASSERTIONS=$((ASSERTIONS+1)); }
fail() { printf '  [FAIL] %s\n' "$1"; FAIL=$((FAIL+1)); ASSERTIONS=$((ASSERTIONS+1)); }

# --- instrument self-test ------------------------------------------------------------------------
# Drive both counters once and refuse to continue unless both moved. A guard whose reporting helper
# has been neutered reports "0 failed" over a broken tree, which is indistinguishable from a pass.
_p0=$PASS; _f0=$FAIL; _a0=$ASSERTIONS
pass "instrument self-test: pass() increments"
fail "instrument self-test: fail() increments (expected; subtracted below)"
if (( PASS != _p0 + 1 || FAIL != _f0 + 1 || ASSERTIONS != _a0 + 2 )); then
  printf 'FATAL: instrument self-test did not move both counters (pass %d->%d, fail %d->%d)\n' \
    "$_p0" "$PASS" "$_f0" "$FAIL" >&2
  exit 2
fi
PASS=$((PASS-1)); FAIL=$((FAIL-1)); ASSERTIONS=$((ASSERTIONS-2))
printf '  (instrument verified; counters reset)\n\n'
unset _p0 _f0 _a0

# --- scope ----------------------------------------------------------------------------------------
# Overridable so the mutation harness can point the derivations at a scratch tree without editing
# this file. Defaults are the measured Phase 2 population; see the SCOPE section of the header.
CODE_ROOTS=(${SOLEUR_G5_CODE_ROOTS:-'apps/web-platform/test/*' 'plugins/soleur/test/*' 'test/*' 'tests/*'})
SHELL_ROOTS=(${SOLEUR_G5_SHELL_ROOTS:-'tests/*' '.github/scripts/test/*' 'apps/web-platform/infra/*'})
# The out-of-scope shell root, printed and ratcheted rather than absorbed.
OUT_OF_SCOPE_SHELL_ROOTS=('plugins/soleur/test/*')

# --- the READ allowlist ---------------------------------------------------------------------------
# Subcommands that cannot mutate a repository. Everything else — including an absent or unknown verb
# — classifies as MUTATING. See the READ vs MUTATE section of the header for why this direction.
READ_VERBS='rev-parse|ls-files|ls-remote|ls-tree|log|show|status|diff|cat-file|rev-list|describe|blame|grep|for-each-ref|check-ignore|check-attr|var|count-objects|verify-pack|shortlog|name-rev|show-ref|diff-tree|diff-index|merge-base|version|--version|help|show-branch|whatchanged|cherry|check-ref-format'

# SCOPE LIMIT, stated because it is invisible from the output: both derivations enumerate through
# `git ls-files`, so an UNTRACKED file is not in the population. Measured — a new in-scope suite
# spawning bare git passes this guard until it is staged, and reds the moment it is (`git add -N` is
# enough). That is the right boundary for a repo guard, but it means this cannot be the only thing
# standing between a new suite and the operator's state; the runtime tripwire and the chokepoint
# redirect are what cover an unstaged file.
#
# --- derivation A: git-spawn sites, by invocation shape --------------------------------------------
#
# Three shapes for code, covering `execFileSync`, `execFile`, `execFileAsync`, `spawnSync`, `spawn`,
# any promisified wrapper of them (the shape is the ARGUMENT list, not the callee name — which is
# why `execFileP("git", [...])` in cron-safe-commit.test.ts is seen), `execSync`, `Bun.spawn`,
# `Bun.spawnSync` and python's `subprocess.run` / `check_output` / `Popen`:
#
#   ARGV  `(… "git" , [ …`   execFileSync("git", ["init"]) / execFileP("git", args)
#   ARR   `(… [ "git" , …`   Bun.spawnSync(["git","init"]) / subprocess.run(["git","-C",d,"add"])
#   STR   `execSync("git …`  a whole command line as one string; anchored on the exec-family callee
#                            NAME, because `redactCommandForDisplay(\`git clone https://…\`)` is
#                            also "a call whose first argument is a string starting `git `" and is
#                            not a spawn (apps/web-platform/test/lib/redact-command-for-display.test.ts:32).
_Q="[\"'\`]"
CODE_ARGV="\([[:space:]]*${_Q}git${_Q}[[:space:]]*,[[:space:]]*\["
CODE_ARR="\([[:space:]]*\[[[:space:]]*${_Q}git${_Q}[[:space:]]*,"
CODE_STR="(execSync|exec|execAsync|execFileSync|execFile|spawnSync|spawn)[[:space:]]*\([[:space:]]*${_Q}git[[:space:]]"
readonly CODE_SPAWN_RE="${CODE_ARGV}|${CODE_ARR}|${CODE_STR}"

# Command position for shell: line start, or after `;`, `&&`, `||`, `|`, backtick, `$(`. A bare `(`
# is deliberately NOT a command-position anchor here — quoted spans are stripped first, so the only
# thing a bare `(` still admits is prose inside an unbalanced quote.
readonly SHELL_SPAWN_RE='(^|[;&|`]|\$\()[[:space:]]*(command[[:space:]]+)?git[[:space:]]+[^[:space:]]'

# Strip code-as-data spans: a single-quoted or backtick span containing a DOUBLE quote is a source
# fragment passed as an argument, not a call. Plain `spawnSync('git', ['init'])` carries no embedded
# double quote and survives untouched.
_strip_code_data() { sed -E "s/'[^']*\"[^']*'//g; s/\`[^\`]*\"[^\`]*\`//g" "$1"; }
# Strip every quoted span for shell. `git -C "$dir" init` becomes `git -C  init` — the verb, which
# is all the classifier reads, survives; a whole `"… git commit …"` argument does not.
_strip_shell_data() { sed -E 's/"[^"]*"//g; s/'"'"'[^'"'"']*'"'"'//g' "$1"; }

# The return-check (assertion 4) needs to find CALLS, and `_strip_shell_data` is the wrong tool for
# that: deleting EVERY double-quoted span deletes the call itself in the two commonest checked
# forms. Measured against the sed above:
#     eval "$(git_fixture_env "$d")"            ->  eval $d
#     out="$(git_fixture_env "$d")" || exit 1   ->  out=$d || exit 1
# Both lose the call name entirely, so an unchecked call in either form was invisible to the very
# assertion that exists to find it -- a false NEGATIVE, the direction that matters. And comments
# were not stripped at all, so a commented-out call counted as a live call site and was reported
# unchecked, inflating the floor that certifies the check is non-vacuous.
#
# A command substitution inside double quotes is CODE, not data, so double-quoted spans are NOT
# stripped here at all. Two reasons. First, sed cannot pair quotes: a rule that removes spans
# "containing no $" matched the ` || setup_die ` BETWEEN two quoted arguments and spliced a real,
# properly-checked call into an unrecognisable one -- measured on
# test-infra-suite-registration-mutations.sh:89, reported as unchecked when its own line ends in
# `|| setup_die`. Second, stripping them is unnecessary: SHELL_HELPER_CALL_RE anchors the call to a
# statement boundary (^, ;, &, |, backtick, $(), and prose inside a string is preceded by a quote,
# which is not one. So: drop single-quoted literals (no expansion is possible inside them) and drop
# comment lines.
_strip_shell_calls() {
  # Comment lines are BLANKED, not deleted: the failure message reports file:line, and dropping
  # lines here would renumber every call site below the first comment.
  sed -E "s/'[^']*'//g; s/^[[:space:]]*#.*\$//" "$1"
}

# A LINE is mutating iff none of its own tokens is in the READ allowlist. Classified PER LINE and
# the file admitted if ANY line is mutating — never pooled per file. Pooling was the first
# implementation and it was wrong in the fail-OPEN direction: `test/pre-merge-rebase.test.ts` spawns
# `["git","init","--bare"]` AND `["git","rev-parse"]`, and one pooled `rev-parse` classified the
# whole file read-only, silently dropping a converted suite out of the derivation that is supposed
# to notice when it regresses.
_line_is_mutating() { # stdin: one line's candidate tokens
  awk -v r="^(${READ_VERBS})$" '$0 ~ r { seen=1 } END { exit(seen ? 1 : 0) }'
}

# Code: the tokens of a spawn line are its quoted string literals.
_code_line_tokens() { grep -oE "${_Q}[^\"'\`]*${_Q}" <<<"$1" | tr -d "\"'\`"; }
# Shell: the whitespace-separated words of the command starting at `git`, up to the next separator.
# Emits ONE RECORD PER COMMAND, because a line may hold several. Classifying a whole line at once
# is the same fail-OPEN the file-level note above describes, one level down: `git status && git
# commit -m x` pools `status` with `commit`, the read verb wins the whole line, and the commit
# becomes invisible to the derivation that exists to notice it. grep -oE already yields one match
# per command; the previous form flattened them into a single token stream.
_shell_line_commands() { grep -oE "$SHELL_SPAWN_RE[^;&|\`)]*" <<<"$1"; }
_shell_cmd_tokens() { tr ' \t' '\n\n' <<<"$1"; }
# A LINE is mutating iff ANY ONE of its commands is.
_shell_line_is_mutating() {
  local _c
  while IFS= read -r _c; do
    [[ -z "$_c" ]] && continue
    if _line_is_mutating <<<"$(_shell_cmd_tokens "$_c")"; then return 0; fi
  done < <(_shell_line_commands "$1")
  return 1
}

derive_A() {
  local f line
  for f in $(git ls-files "${CODE_ROOTS[@]}" 2>/dev/null | grep -E '\.(ts|tsx|js|mjs|py)$'); do
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      if _line_is_mutating <<<"$(_code_line_tokens "$line")"; then printf '%s\n' "$f"; break; fi
    done < <(_strip_code_data "$f" | grep -E "$CODE_SPAWN_RE" 2>/dev/null \
             | grep -vE '^[[:space:]]*(//|\*|#)')
  done
  for f in $(git ls-files "${SHELL_ROOTS[@]}" 2>/dev/null \
             | grep -E '/(([^/]*\.test\.sh)|(test[-_][^/]*\.sh))$|^tests/scripts/argv-bearer-sweep/[^/]*\.sh$'); do
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      if _shell_line_is_mutating "$line"; then printf '%s\n' "$f"; break; fi
    done < <(_strip_shell_data "$f" | grep -E "$SHELL_SPAWN_RE" 2>/dev/null \
             | grep -vE '^[[:space:]]*#')
  done
}

# --- derivation C: PARTIAL conversion within an adopted file --------------------------------------
#
# A and B are both FILE-granular: each emits a filename once and stops looking. That is correct for
# "was this suite converted at all", and structurally blind to "was it converted EVERYWHERE".
# Measured on this branch: removing ONE of the five `env: gitFixtureEnv(dir)` bindings in
# worktree-config-seed.test.ts left both derivations unchanged and the guard green, while a spawn in
# that file ran with a fully inherited environment.
#
# That is not a cosmetic gap. It is the exact shape of #7853 one level over: partial isolation greps
# identically to full isolation, so a static check for the helper's NAME reports clean on a file
# that leaks. Two prior per-call-site sweeps in this repo passed their own review for the same
# reason.
#
# So: for every CODE file that has adopted the helper at all, every mutating git-spawn line must
# carry an `env` binding. A spawn with no env argument whatsoever is unambiguously unprotected,
# which makes this precise rather than heuristic — it does not require guessing whether some
# in-scope identifier was bound from the helper, only that the caller passed SOMETHING.
#
# CODE only, deliberately. `git_fixture_env` exports into the calling shell rather than being passed
# per-invocation, so a shell spawn correctly carries no per-line env and this check would be
# nonsense there. The shell side is covered instead by the return-check assertion below.
# Matches BOTH `env: value` and the ES6 shorthand `{ cwd, env, encoding }`. Requiring the colon
# reported two shorthand call sites in git-fixture-env.test.ts as unprotected -- a false positive in
# the direction that matters, since it would have trained the next reader to dismiss this assertion.
readonly CODE_ENV_BINDING_RE='\benv([[:space:]]*[:,}]|[[:space:]]*$)'
# DIRECT spawn primitives only. Derivation A deliberately matches any callee taking a git argv,
# because a wrapper is still a spawn site for the purpose of "was this file converted". C asks a
# narrower question -- does THIS call pass an env -- and only a primitive takes an `env` option at
# all. Measured: including wrappers reported test/pre-merge-rebase.test.ts as partially converted
# because its own `spawnChecked(["git", ...], { cwd })` helper carries no env at the CALL site; the
# env is bound once inside the wrapper, which C then checks on the wrapper's own definition line.
readonly CODE_DIRECT_SPAWN_RE='\b(execFileSync|execSync|spawnSync|execFile|spawn|Bun\.spawn|Bun\.spawnSync)[[:space:]]*\('

# Counters go to a FILE, not shell variables. `derive_C` is consumed as `$(derive_C | sort -u)`,
# and command substitution runs it in a SUBSHELL: a variable incremented there is discarded, so the
# floor below would read 0 on every run and fire on a healthy tree. Measured -- it did exactly that.
_C_COUNTS="$(mktemp "$TMPDIR/g5-c-counts.XXXXXXXX")" || {
  printf '[FATAL] mktemp failed for derivation C counters\n' >&2; exit 2; }
# ADR-129: the allocation needs an OWNING trap, not just the `rm -f` further down. Between this
# line and that one the script can die -- a floor can `exit 1`, an assertion helper can abort --
# and the counters file then survives in $TMPDIR. This file installs no other EXIT trap, so a
# plain one is correct here rather than a composed one.
trap 'rm -f "$_C_COUNTS"' EXIT
printf '0 0\n' > "$_C_COUNTS"
_c_bump() { # $1=files delta  $2=spawns delta
  local f sp; read -r f sp < "$_C_COUNTS"
  printf '%d %d\n' "$((f + $1))" "$((sp + $2))" > "$_C_COUNTS"
}
derive_C() { # files in B that still contain an env-less mutating spawn
  # Scans a WINDOW, not a line. A spawn call is routinely written across several lines with the
  # `env:` binding on its own — checking only the line bearing the callee reports every multi-line
  # call as unprotected, which measured as 4 false positives out of 4 hits on the first cut.
  # The window ends at the call's closing `});`/`})` or after CALL_WINDOW lines, whichever is first.
  local f n line window
  local -r CALL_WINDOW=12
  # Reuse the ALREADY-COMPUTED B_SET rather than re-running derive_B. derive_B is a pure function of
  # the tracked tree and cannot change mid-run; recomputing it here measured 4.85 s of this suite's
  # 20.66 s (23%), for nothing.
  for f in $(printf '%s\n' "$B_SET" | grep -E '\.(ts|tsx|js|mjs)$'); do
    _c_bump 1 0
    # The helper's own implementation is not a consumer of itself.
    [[ "$f" == plugins/soleur/test/lib/git-fixture-env.ts ]] && continue
    while IFS=: read -r n line; do
      [[ -z "${n:-}" ]] && continue
      case "$line" in *//*|*'*'*) ;; esac
      _c_bump 0 1
      _line_is_mutating <<<"$(_code_line_tokens "$line")" || continue
      # Read forward from the callee line to the end of the CALL EXPRESSION, by paren depth.
      #
      # The obvious spelling -- `sed -n "$n,$endp" | sed -n '1,/})/p'` -- is WRONG, and wrong in the
      # silent direction. In a sed range the end-address is only searched from the line AFTER the
      # start, so a call that opens and closes on its own line does not terminate the window: it
      # runs on and picks up the NEXT call's `env:`. Measured on this branch -- reverting one of the
      # five bindings in worktree-config-seed.test.ts left a bare `execFileSync("git", ["init"...])`
      # that this check reported as protected, borrowing the `env:` of the `cfg()` call ten lines
      # below it. The whole point of derivation C is that exact mutation, so the guard was passing
      # over the only thing it was added to catch.
      #
      # Counting parens terminates on the real end of the expression in both shapes. Depth is only
      # counted from the callee line onward, and `awk` exits at depth 0 so a stray `)` later in the
      # file cannot extend the window.
      window="$(_strip_code_data "$f" | awk -v start="$n" -v maxlines="$CALL_WINDOW" '
        NR < start { next }
        { line = $0; print line
          n_open = gsub(/\(/, "(", line); n_close = gsub(/\)/, ")", line)
          depth += n_open - n_close
          if (NR > start && NR - start >= maxlines) exit
          if (depth <= 0) exit }')"
      if ! grep -qE "$CODE_ENV_BINDING_RE" <<<"$window"; then
        printf '%s\n' "$f"; break
      fi
    done < <(_strip_code_data "$f" | grep -nE "$CODE_DIRECT_SPAWN_RE" 2>/dev/null \
             | grep -vE ':[[:space:]]*(//|\*|#)')
  done
}

# --- derivation B: fixture-env helper CALL sites ---------------------------------------------------
#
# Independent of A: it reads CALL SYNTAX for the three siblings of the helper
# (plugins/soleur/test/lib/git-fixture-env.{ts,sh} and tests/scripts/_git_fixture_env.py), never a
# spawn shape and never an import line. An import is not adoption — a file can import the helper and
# still hand a bare `process.env` to the spawn, which is precisely the regression this guard exists
# to catch.
readonly CODE_HELPER_CALL_RE='\b(gitFixtureEnv|gitFixture|git_fixture_env)[[:space:]]*\('
readonly SHELL_HELPER_CALL_RE='(^|[;&|`]|\$\()[[:space:]]*git_fixture_env[[:space:]]+[^[:space:]]'

derive_B() {
  local f
  for f in $(git ls-files "${CODE_ROOTS[@]}" 2>/dev/null | grep -E '\.(ts|tsx|js|mjs|py)$'); do
    if [[ "$(_strip_code_data "$f" | grep -cE "$CODE_HELPER_CALL_RE")" != 0 ]]; then
      printf '%s\n' "$f"
    fi
  done
  for f in $(git ls-files "${SHELL_ROOTS[@]}" 2>/dev/null \
             | grep -E '/(([^/]*\.test\.sh)|(test[-_][^/]*\.sh))$|^tests/scripts/argv-bearer-sweep/[^/]*\.sh$'); do
    if [[ "$(_strip_shell_data "$f" | grep -cE "$SHELL_HELPER_CALL_RE")" != 0 ]]; then
      printf '%s\n' "$f"
    fi
  done
}

# --- the declared lists ----------------------------------------------------------------------------
#
# WAIVED — correct for their runtime, permanently. vitest runs on Node, where a deletion from
# `process.env` propagates to every child spawned afterwards, so a suite that scrubs the
# git-location family at module scope has already given every later spawn a clean environment.
# `agent-ready-git-worktree.test.ts` additionally sets GIT_DIR deliberately: the inherited
# git-location environment IS its subject, and handing it a fixture env would delete the test.
# Printed on every run, and each entry is checked for the `process.env` shape below so the waiver
# cannot rot into a blanket exemption.
readonly WAIVED=(
  apps/web-platform/test/workspace.test.ts
  apps/web-platform/test/workspace-auth-preflight.test.ts
  apps/web-platform/test/workspace-cleanup.test.ts
  apps/web-platform/test/workspace-error-handling.test.ts
  apps/web-platform/test/workspace-symlink-hardening.test.ts
  apps/web-platform/test/mu1.integration.test.ts
  apps/web-platform/test/server/agent-ready-git-worktree.test.ts
)

# DEFERRED — NOT correct; tracked, printed on every run, and ratcheted. Each entry must still be in
# the difference set, so converting one FORCES its line here to be deleted (a stale entry fails).
readonly DEFERRED=(
  # #7889 — still on `gitCleanEnv()`, which gives the prefix sweep and none of the identity,
  # ceiling or config hermeticity a fixture that WRITES needs. See the header for why these are
  # difference-set members and not waivers.
  plugins/soleur/test/gdpr-gate-repo-scan.test.ts
  plugins/soleur/test/web-platform-runtime-plugin-trigger.test.ts
  # Classifier boundary, not a real adoption gap: `git -C "$SCRIPT_DIR" tag --list 'vinngest-v*'`
  # is a READ through a verb that is mutating in every other mode. The classifier reads the verb
  # and is deliberately fail-closed, so this lands here rather than widening the read allowlist
  # into `tag`, which would exempt `git tag -a` everywhere.
  apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh
  # Classifier boundary, the other direction: `spawnSimple("git", ["definitely-not-a-git-subcommand"])`
  # is a deliberately UNCLASSIFIABLE verb — the suite's subject is git's own error path — and the
  # read allowlist structurally cannot exempt it. The neighbouring `["--version"]` spawn IS
  # classified read. Neither touches a fixture. Kept as a listed entry rather than special-cased,
  # because the honest statement is "the classifier is fail-closed and this is what that costs".
  apps/web-platform/test/server/inngest/cron-claude-eval-substrate.test.ts
  # Classifier boundary, #8101: the `git config --system` lines run only inside the runtime arm's
  # disposable docker container, as root, against that container's /etc/gitconfig. There is no
  # repository fixture, and the system config IS the subject: the fence probe must see a direct
  # value, an [include] redirect and an unset. `git_fixture_env` sets GIT_CONFIG_NOSYSTEM, which
  # would delete those rows. Listed rather than special-cased, like the entries above.
  apps/web-platform/infra/git-data-cutover-access.test.sh
  # Classifier boundary, #12517: the egress-injector spike's stub GitHub serves git smart HTTP by
  # spawning `git http-backend` (a CGI process, an unclassified verb, so fail-closed MUTATING) with an
  # env built from scratch: PATH, GIT_PROJECT_ROOT, GIT_HTTP_EXPORT_ALL=1, GIT_CONFIG_GLOBAL=/dev/null,
  # GIT_CONFIG_NOSYSTEM=1, REMOTE_USER=stub-user, and the CGI request variables and GIT_PROTOCOL taken
  # from the request. Nothing is inherited from the stub's env but PATH. http-backend resolves its
  # bare fixture repo from GIT_PROJECT_ROOT + PATH_INFO, never by discovery, inside the spike's
  # container. The helper is a .ts module the container cannot import. Listed rather than
  # special-cased, like the entries above.
  apps/web-platform/test/infra/egress-injector-spike/stub-github/server.mjs
)

# --- report ----------------------------------------------------------------------------------------
printf '=== Guard 5 — fixture-env adoption ===\n\n'

A_SET="$(derive_A | LC_ALL=C sort -u)"
B_SET="$(derive_B | LC_ALL=C sort -u)"
A_N=$(printf '%s' "$A_SET" | grep -c . || true)
B_N=$(printf '%s' "$B_SET" | grep -c . || true)

printf -- '--- derivation A: mutating git-spawn sites (%d) ---\n' "$A_N"
printf '%s\n' "$A_SET" | sed 's/^/    /'
printf -- '\n--- derivation B: fixture-env helper call sites (%d) ---\n' "$B_N"
printf '%s\n' "$B_SET" | sed 's/^/    /'
printf '\n'

# --- floors: one per derivation --------------------------------------------------------------------
# A derivation that matches nothing satisfies every set relation below for the wrong reason. These
# floors are what row M5 (make the git-spawn derivation match nothing) and row M6 of Guard 3's
# family fire against. The numbers are BELOW the measured population deliberately: they are a
# liveness floor, not a census, and a census would fail on every unrelated file addition.
readonly A_FLOOR=12
readonly B_FLOOR=10
if (( A_N >= A_FLOOR )); then
  pass "derivation A floor: $A_N mutating git-spawn sites (>= $A_FLOOR)"
else
  printf '[FLOOR] %s\n' "derivation A floor: only $A_N mutating git-spawn sites (< $A_FLOOR) — the spawn-shape extractor matched (almost) nothing; every set assertion below is vacuous" >&2; exit 1
fi
if (( B_N >= B_FLOOR )); then
  pass "derivation B floor: $B_N helper call sites (>= $B_FLOOR)"
else
  printf '[FLOOR] %s\n' "derivation B floor: only $B_N helper call sites (< $B_FLOOR) — the helper-call extractor matched (almost) nothing; every set assertion below is vacuous" >&2; exit 1
fi

# The two derivations must not be the same query wearing two hats. Equal SETS are the
# signature of an accidentally-shared extractor, and it is also what makes a count comparison
# (harness row H1) read green over a swapped member. Equal CARDINALITY alone is not that
# signature: a file that legitimately joins both sets (a mutating git caller that adopts the
# helper — the #9956 tier-census adoption) makes the counts coincide while the sets still
# differ, so compare membership, not magnitude.
if [[ "$A_SET" != "$B_SET" ]]; then
  pass "the two derivations are independent: A and B differ as sets (|A|=$A_N, |B|=$B_N), so a count comparison could not stand in for the difference below"
else
  fail "the two derivations return the same set — check the two extractors have not collapsed into one query"
fi

# --- the difference, printed -----------------------------------------------------------------------
DIFF_SET="$(LC_ALL=C comm -23 <(printf '%s\n' "$A_SET" | LC_ALL=C sort -u) \
                              <(printf '%s\n' "$B_SET" | LC_ALL=C sort -u))"
DIFF_N=$(printf '%s' "$DIFF_SET" | grep -c . || true)

printf -- '\n--- DIFFERENCE A \\ B: spawns git, does not call the helper (%d) ---\n' "$DIFF_N"
if (( DIFF_N == 0 )); then
  printf '    (empty)\n'
else
  while IFS= read -r m; do
    [[ -z "$m" ]] && continue
    tag="UNACCOUNTED"
    for w in "${WAIVED[@]}";   do [[ "$w" == "$m" ]] && tag="waived"   && break; done
    [[ "$tag" == UNACCOUNTED ]] && for d in "${DEFERRED[@]}"; do [[ "$d" == "$m" ]] && tag="deferred" && break; done
    printf '    %-12s %s\n' "[$tag]" "$m"
  done <<<"$DIFF_SET"
fi

printf -- '\n--- declared waiver list (%d) — must PASS ---\n' "${#WAIVED[@]}"
printf '    %s\n' "${WAIVED[@]}"
printf -- '\n--- declared deferred list (%d) — tracked, must stay in the difference ---\n' "${#DEFERRED[@]}"
printf '    %s\n' "${DEFERRED[@]}"
printf '\n'

# --- assertion 1: nothing unaccounted in the difference --------------------------------------------
unaccounted=""
while IFS= read -r m; do
  [[ -z "$m" ]] && continue
  known=0
  for w in "${WAIVED[@]}";   do [[ "$w" == "$m" ]] && known=1 && break; done
  (( known )) || for d in "${DEFERRED[@]}"; do [[ "$d" == "$m" ]] && known=1 && break; done
  (( known )) || unaccounted+="$m"$'\n'
done <<<"$DIFF_SET"
if [[ -z "$unaccounted" ]]; then
  pass "every difference-set member is accounted for by the waiver or deferred list"
else
  fail "difference-set members accounted for by NEITHER list:"$'\n'"$(printf '%s' "$unaccounted" | sed 's/^/           /')"
fi

# --- assertion 2: the waiver is non-vacuous and has not rotted --------------------------------------
# Two independent ways a waiver list goes bad: it names a file that no longer exists (dead entry),
# or it names a file that never had the property the waiver claims (blanket exemption). Both checked.
#
# THE SECOND CHECK USED TO BE SATISFIED BY ANY ONE PATTERN, so a file scrubbing GIT_DIR alone
# cleared a waiver whose justification is stated as the git-location family -- NINE names. Measured
# when that was noticed: six of the seven waivers scrub 3 of 9 (GIT_DIR, GIT_WORK_TREE,
# GIT_INDEX_FILE) and agent-ready-git-worktree scrubs 1 of 9. None scrubs the family. That is the
# identical hand-listed-subset defect this PR exists to end, and it is the one
# hook-git-env-coverage.test.sh's own header records as recurring -- so a rot-check that cannot
# distinguish a 3-name scrub from a 9-name one is the exact rot it claims to prevent.
#
# Now MEASURED per name against GIT_LOCATION_VARS, printed, and ratcheted on the total. The floor
# is the measured present-day total, not the aspirational 63: this assertion's job is to stop the
# number falling silently, and raising these seven files to the full family is a conversion, not a
# guard change (they are vitest suites, so vitest.config.ts's globalSetup tripwire is their real
# containment -- a stronger guarantee than the partial self-scrub the waiver text leans on).
# DERIVED from the TS source of truth, never a seventh inline copy -- six copies of this list
# already exist and the parity suite exists because they drift. If the extraction ever yields
# nothing, the floor below cannot be met and the assertion fails loudly rather than passing on an
# empty family.
mapfile -t GIT_LOCATION_VARS_EXPECTED < <(
  sed -n '/^export const GIT_LOCATION_VARS = \[/,/^\] as const;/p' \
      "$SCRIPT_DIR/lib/git-fixture-env.ts" | grep -oE '"GIT_[A-Z_]+"' | tr -d '"' | sort
)
if (( ${#GIT_LOCATION_VARS_EXPECTED[@]} < 9 )); then
  printf '[FLOOR] %s\n' "GIT_LOCATION_VARS derivation yielded only ${#GIT_LOCATION_VARS_EXPECTED[@]} names (expected >= 9) — the waiver coverage measurement below would be meaningless" >&2; exit 1
fi

_waiver_scrub_count() { # <file> -> how many GIT_LOCATION_VARS it scrubs
  local f="$1" v n=0
  for v in "${GIT_LOCATION_VARS_EXPECTED[@]}"; do
    grep -qE "delete[[:space:]]+process\.env\.$v\b|process\.env\.$v[[:space:]]*=" "$f" 2>/dev/null \
      && n=$((n+1))
  done
  printf '%d' "$n"
}
waiver_scrub_total=0
for w in "${WAIVED[@]}"; do
  if [[ ! -f "$w" ]]; then
    fail "waived file does not exist: $w — delete the entry or fix the path"
    continue
  fi
  _n="$(_waiver_scrub_count "$w")"
  waiver_scrub_total=$((waiver_scrub_total + _n))
  if (( _n == 0 )); then
    fail "waived file carries no process.env git-scrub: $w — the waiver's stated justification is false for it"
  else
    pass "waiver justified by a real process.env git-scrub: $w ($_n/${#GIT_LOCATION_VARS_EXPECTED[@]} git-location names)"
  fi
done
readonly WAIVER_SCRUB_FLOOR=19
if (( waiver_scrub_total >= WAIVER_SCRUB_FLOOR )); then
  pass "waiver scrub coverage $waiver_scrub_total name-scrubs across ${#WAIVED[@]} files (floor $WAIVER_SCRUB_FLOOR; raise it when a waiver widens)"
else
  printf '[FLOOR] %s\n' "waiver scrub coverage FELL to $waiver_scrub_total (floor $WAIVER_SCRUB_FLOOR) — a waived file narrowed its scrub, which is how a partial exemption becomes a blanket one" >&2; exit 1
fi
# The waiver must be load-bearing: at least some of it must actually be suppressing a difference-set
# member. A waiver list that suppresses nothing is decoration, and decoration is what a reviewer
# reads as coverage. (Harness row H2 asserts these PASS; this asserts they are being exercised.)
waived_in_diff=0
for w in "${WAIVED[@]}"; do
  [[ "$(printf '%s\n' "$DIFF_SET" | grep -cxF "$w")" != 0 ]] && waived_in_diff=$((waived_in_diff+1))
done
if (( waived_in_diff >= 2 )); then
  pass "waiver list is load-bearing: $waived_in_diff of ${#WAIVED[@]} entries are suppressing a live difference-set member"
else
  printf '[FLOOR] %s\n' "waiver list suppresses only $waived_in_diff member(s) — it has stopped doing work; re-derive it or delete it" >&2; exit 1
fi

# --- assertion 3: no stale deferred entry (the ratchet) ---------------------------------------------
for d in "${DEFERRED[@]}"; do
  if [[ ! -f "$d" ]]; then
    fail "deferred file does not exist: $d — delete the entry"
  elif [[ "$(printf '%s\n' "$DIFF_SET" | grep -cxF "$d")" == 0 ]]; then
    fail "deferred entry is STALE: $d is no longer in the difference set — it has been converted; delete its line (ratchet)"
  else
    pass "deferred entry still live: $d"
  fi
done

# --- assertion 4: every shell helper call checks its return ------------------------------------------
# `git_fixture_env` returns non-zero WITHOUT EXPORTING ANYTHING when the ceiling would be
# unenforceable. An unchecked call therefore proceeds with the caller's own hostile environment while
# reading exactly like protection — the silent degradation the helper was written to prevent. The
# check is on the SAME LINE as the call: `||` or `&&`, or an `if`/`while` head.
call_sites=0
unchecked=""
for f in $(git ls-files "${SHELL_ROOTS[@]}" 2>/dev/null \
           | grep -E '/(([^/]*\.test\.sh)|(test[-_][^/]*\.sh))$|^tests/scripts/argv-bearer-sweep/[^/]*\.sh$'); do
  while IFS= read -r ln; do
    [[ -z "$ln" ]] && continue
    call_sites=$((call_sites+1))
    body="${ln#*:}"
    if [[ "$body" != *"||"* && "$body" != *"&&"* && ! "$body" =~ ^[[:space:]]*(if|while|until)[[:space:]] ]]; then
      unchecked+="$f:$ln"$'\n'
    fi
  done < <(_strip_shell_calls "$f" | grep -nE "$SHELL_HELPER_CALL_RE" 2>/dev/null)
done
# Plain assignment, NOT `readonly`: guard-vacuity-floor's build_mutant widens backward over
# contiguous SIMPLE assignments to carry a floor's threshold into the mutant, and
# `readonly X=N` does not match that shape — the mutant then dies unbound and scores
# CONSTRUCTION rather than FIRES, which is an untested floor wearing a passing colour.
CALL_SITE_FLOOR=10
if (( call_sites >= CALL_SITE_FLOOR )); then
  pass "return-check derivation floor: $call_sites shell git_fixture_env call sites (>= $CALL_SITE_FLOOR)"
else
  printf '[FLOOR] %s\n' "return-check derivation floor: only $call_sites shell call sites (< $CALL_SITE_FLOOR) — the call-site extractor matched (almost) nothing, so the check below is vacuous" >&2; exit 1
fi
if [[ -z "$unchecked" ]]; then
  pass "all $call_sites shell git_fixture_env call sites check the return value"
else
  fail "shell git_fixture_env call sites with NO return check (a refusal exports nothing and is silently ignored):"$'\n'"$(printf '%s' "$unchecked" | sed 's/^/           /')"
fi

# --- the out-of-scope shell root: counted, printed, ratcheted ----------------------------------------
# NOT part of the difference set above, and NOT hidden. Phase 2 did not cover plugins/soleur/test's
# shell suites; ~20 of them `git init` a fixture and never call the builder. The builder's ceiling,
# identity and config hermeticity are absent for all of them.
#
# THE ARMING CLAIM IS DERIVED, NOT ASSERTED. This block used to state flatly that they "source
# test-helpers.sh, so the #7833 tripwire IS armed for them". That was FALSE for SEVEN of the twenty,
# which is the population the sentence existed to reassure the reader about -- including
# fixture-cd-containment, whose mutating spawn is a cwd-relative `git commit` with no `-C`, the
# exact shape an inherited GIT_DIR overrides. So the guard printed a mitigation for the members
# that did not have it.
#
# Anchored on an EXECUTABLE source line, never a mention: fixture-dir-operand-assert.test.sh names
# test-helpers.sh twice in prose and sources it zero times, so `grep -c test-helpers.sh` calls it
# armed (cq-assert-anchor-not-bare-token, and the error this comment is the fix for).
# Recorded as a ceiling on the count, so the number can only go down. A count ceiling is swap-blind
# by construction; that is a stated limitation, not an oversight — closing it means bringing this
# root into scope, which is a conversion PR, not a guard change.
OUT_SET=""
for f in $(git ls-files "${OUT_OF_SCOPE_SHELL_ROOTS[@]}" 2>/dev/null \
           | grep -E '/(([^/]*\.test\.sh)|(test[-_][^/]*\.sh))$|^tests/scripts/argv-bearer-sweep/[^/]*\.sh$'); do
  [[ "$(_strip_shell_data "$f" | grep -cE "$SHELL_HELPER_CALL_RE")" != 0 ]] && continue
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    if _shell_line_is_mutating "$line"; then OUT_SET+="$f"$'\n'; break; fi
  done < <(_strip_shell_data "$f" | grep -E "$SHELL_SPAWN_RE" 2>/dev/null | grep -vE '^[[:space:]]*#')
done
OUT_N=$(printf '%s' "$OUT_SET" | grep -c . || true)
# An EXECUTABLE source statement, not a mention anywhere in the file.
_sources_test_helpers() {
  grep -qE '^[[:space:]]*(source|\.)[[:space:]]+[^#]*test-helpers\.sh' "$1"
}
OUT_UNARMED=""
while IFS= read -r _f; do
  [[ -z "$_f" ]] && continue
  _sources_test_helpers "$_f" || OUT_UNARMED+="$_f"$'\n'
done <<< "$OUT_SET"
OUT_UNARMED_N=$(printf '%s' "$OUT_UNARMED" | grep -c . || true)
printf -- '\n--- OUT OF SCOPE, counted and ratcheted: plugins/soleur/test shell suites that\n'
printf -- '    mutate git without the builder (%d; %d of them ALSO lack the #7833 tripwire) ---\n' \
  "$OUT_N" "$OUT_UNARMED_N"
while IFS= read -r _f; do
  [[ -z "$_f" ]] && continue
  if _sources_test_helpers "$_f"; then printf '    %s\n' "$_f"
  else printf '    %s   [NO tripwire: does not source test-helpers.sh]\n' "$_f"; fi
done <<< "$OUT_SET"
printf '\n'
readonly OUT_UNARMED_CEILING=7
if (( OUT_UNARMED_N <= OUT_UNARMED_CEILING )); then
  pass "out-of-scope suites with NO tripwire: $OUT_UNARMED_N <= ceiling $OUT_UNARMED_CEILING (ratchet)"
else
  fail "out-of-scope suites with NO tripwire: $OUT_UNARMED_N EXCEEDS ceiling $OUT_UNARMED_CEILING — a new plugins/soleur/test shell suite mutates git with neither the builder NOR test-helpers.sh, so an inherited GIT_DIR retargets it at every layer"
fi
# 20 -> 22 on 2026-09-07. Both additions arrived from main while this branch was open and neither
# is in this PR's diff: plugins/soleur/test/gdpr-gate-glob-liveness.test.sh and
# plugins/soleur/test/vendor-pin-integrity.test.sh. Raised rather than converted because this root
# is out of scope by construction (see the header) -- converting it is the conversion PR this
# ceiling exists to force, not a drive-by on someone else's new suite. Both source test-helpers.sh,
# so the tripwire IS armed for them and the separate no-tripwire ceiling below stays at 7.
# 22 -> 24 on 2026-09-09. Both additions arrived from main while this branch was open and neither
# is in this PR's diff: plugins/soleur/test/kb-index-merge-driver.test.sh and
# kb-index-merge-driver-registration.test.sh (the INDEX.md merge driver). Raised rather than
# converted for the same reason as the 20 -> 22 bump: this root is out of scope by construction
# (see the header), and converting it is the conversion PR this ceiling exists to force, not a
# drive-by on someone else's new suite. Both source test-helpers.sh, so the tripwire IS armed for
# them and the separate no-tripwire ceiling stays at 7.
# 24 -> 25 on 2026-09-09 for plugins/soleur/test/git-fixture-containment.test.sh, which arrived
# from main with #7987 (the parallel fixture-containment work) and is not in this PR's diff. Same
# treatment as the 20 -> 22 and 22 -> 24 bumps: this root is out of scope by construction, so the
# ceiling moves with the reason recorded rather than converting someone else's new suite mid-flight.
# 25 -> 23 on 2026-09-20 (#8377). The 22 -> 24 bump above was taken FOR
# kb-index-merge-driver.test.sh and kb-index-merge-driver-registration.test.sh; ADR-235 retires
# the merge driver those two covered and both suites are deleted in this PR, so the ceiling
# gives back exactly what they took. This is the ratchet's own instruction ("lower the ceiling
# when you convert one") applied to a DELETION rather than a conversion — the effect on the gate
# is the same, and a ceiling left at 25 would silently admit two future unconverted suites.
# Measured after the deletion: OUT_N == 23. The separate no-tripwire ceiling is NOT touched:
# both deleted suites sourced test-helpers.sh, so they were never in that set, and its headroom
# (4 <= 7) predates this change and is not ours to absorb.
readonly OUT_CEILING=23
if (( OUT_N <= OUT_CEILING )); then
  pass "out-of-scope unconverted count $OUT_N <= ceiling $OUT_CEILING (ratchet: lower the ceiling when you convert one)"
else
  fail "out-of-scope unconverted count $OUT_N EXCEEDS ceiling $OUT_CEILING — a new plugins/soleur/test shell suite mutates git with no fixture env; convert it or raise the ceiling with a reason"
fi

# --- verdict -----------------------------------------------------------------------------------------
# --- partial-conversion check (derivation C) ------------------------------------------------------
PARTIAL="$(derive_C | sort -u)"
PARTIAL_N=$(printf '%s' "$PARTIAL" | grep -c . || true)
# Derivation C's OWN non-vacuity floor (A, B and the return-check each carry one; C did not).
# Without it, two independent one-line edits flip a genuinely RED tree green with the assertion count
# unchanged, so MIN_ASSERTIONS never notices: narrowing CODE_DIRECT_SPAWN_RE to match nothing, or
# widening CODE_ENV_BINDING_RE to match everything. Both were measured surviving.
#
# Floors the WORK DONE, not the findings: a clean run and a run that scanned nothing are otherwise
# byte-identical. Derived from the current tree (14 code files in B, 40+ direct spawn sites) with
# headroom for ordinary shrinkage, and it is a floor rather than an equality so converting a suite
# does not red it.
# NON-VACUITY CONTROL for derivation C's predicate pair.
#
# The scan floors below prove C LOOKED at something; they cannot prove it can still DISCRIMINATE.
# Measured: widening CODE_ENV_BINDING_RE to match everything leaves both floors satisfied (the scan
# happened, it just concluded wrongly) and flips a genuinely partial tree green. A floor counts work
# done; only a known-unprotected input proves the predicate still says NO.
#
# Two synthetic lines, run through the SAME two regexes the real derivation uses -- not a
# reimplementation, or this would drift from what it certifies.
_c_control() {
  local unprotected='  execFileSync("git", ["init", dir], { cwd: dir });'
  local protected='  execFileSync("git", ["init", dir], { cwd: dir, env: gitFixtureEnv(dir) });'
  local must_flag=0 must_pass=0
  grep -qE "$CODE_DIRECT_SPAWN_RE" <<<"$unprotected" \
    && ! grep -qE "$CODE_ENV_BINDING_RE" <<<"$unprotected" && must_flag=1
  grep -qE "$CODE_DIRECT_SPAWN_RE" <<<"$protected" \
    && grep -qE "$CODE_ENV_BINDING_RE" <<<"$protected" && must_pass=1
  if (( must_flag == 1 && must_pass == 1 )); then
    pass "derivation C control: an env-less spawn is flagged AND an env-bound spawn is not"
  else
    printf '[FLOOR] %s\n' "derivation C control FAILED (flags-unprotected=$must_flag accepts-protected=$must_pass) -- the predicate pair no longer discriminates, so the partial-conversion assertion is vacuous whatever it reports" >&2; exit 1
  fi
}
_a_control() {
  # Drives the per-COMMAND classifier over the three shapes that separate it from the per-LINE one
  # it replaced. The middle case is the whole point: under per-line pooling the read verb `status`
  # suppressed the `commit` beside it, so a mutating line classified read-only -- the same fail-OPEN
  # recorded above for per-FILE pooling, one level down. Both directions are driven, because a
  # classifier that answers "mutating" to everything satisfies the first two arms alone.
  local read_only='  git -C "$d" status --short'
  local mixed='  git -C "$d" status --short && git -C "$d" commit -m x'
  local mutating='  git -C "$d" init -q'
  local a=0 b=0 c=0
  _shell_line_is_mutating "$read_only" || a=1      # must NOT be mutating
  _shell_line_is_mutating "$mixed"     && b=1      # MUST be mutating (the regression case)
  _shell_line_is_mutating "$mutating"  && c=1      # must be mutating
  if (( a == 1 && b == 1 && c == 1 )); then
    pass "derivation A control: a read+mutate line is mutating, and a read-only line still is not"
  else
    printf '[FLOOR] %s\n' "derivation A control FAILED (read-only-quiet=$a mixed-flagged=$b mutating-flagged=$c) -- the line classifier no longer discriminates, so derivation A is vacuous whatever it reports" >&2; exit 1
  fi
}
_a_control

_c_control

read -r _C_FILES_SCANNED _C_SPAWNS_SCANNED < "$_C_COUNTS"
rm -f "$_C_COUNTS"
readonly C_FILE_FLOOR=8
readonly C_SPAWN_FLOOR=20
if (( _C_FILES_SCANNED < C_FILE_FLOOR )); then
  printf '[FLOOR] %s\n' "derivation C scanned only $_C_FILES_SCANNED code files (floor $C_FILE_FLOOR) -- its population collapsed, so the partial-conversion assertion below is vacuous" >&2; exit 1
elif (( _C_SPAWNS_SCANNED < C_SPAWN_FLOOR )); then
  printf '[FLOOR] %s\n' "derivation C examined only $_C_SPAWNS_SCANNED direct spawn sites (floor $C_SPAWN_FLOOR) -- CODE_DIRECT_SPAWN_RE matches (almost) nothing, so a partial conversion cannot be seen" >&2; exit 1
else
  pass "derivation C scanned $_C_FILES_SCANNED files / $_C_SPAWNS_SCANNED spawn sites (floors $C_FILE_FLOOR / $C_SPAWN_FLOOR)"
fi

if [[ "$PARTIAL_N" -eq 0 ]]; then
  pass "no adopted CODE file still spawns git with no env binding (partial conversion)"
else
  fail "PARTIALLY converted — these adopted files still spawn git with no env binding:"
  printf '%s\n' "$PARTIAL" | sed 's/^/        /'
fi

printf '\n=== %d passed, %d failed, %d assertions ===\n' "$PASS" "$FAIL" "$ASSERTIONS"

# Assertion-count floor. Reported with printf and exit, NEVER through fail() — this backstops fail()
# and the counters it maintains (ADR-193). Deleting the body of any loop above leaves the counters
# untouched and this guard would otherwise read "0 failed" over a tree it never examined.
# Plain assignment, NOT `readonly`: guard-vacuity-floor's build_mutant widens backward over
# contiguous SIMPLE assignments to carry a floor's threshold into the mutant, and
# `readonly X=N` does not match that shape — the mutant then dies unbound and scores
# CONSTRUCTION rather than FIRES, which is an untested floor wearing a passing colour.
MIN_ASSERTIONS=22
if (( ASSERTIONS < MIN_ASSERTIONS )); then
  printf '\nFATAL: only %d assertions ran (expected >= %d).\n' "$ASSERTIONS" "$MIN_ASSERTIONS" >&2
  printf 'A guard that reports "0 failed" after running almost nothing is worse than no guard.\n' >&2
  exit 1
fi

(( FAIL == 0 )) || exit 1
exit 0
