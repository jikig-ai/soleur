#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2015,SC2034,SC1091  # `A && B || C` is the row idiom; the row table is a QUOTED heredoc of shell text and the python oracle is single-quoted on purpose; a few globals are read by sourced-in-place helpers
# Guard 1 of the W2 plan (knowledge-base/project/plans/archive/20261013-062704-2026-10-06-feat-plugin-destructive-command-guard-w2-plan.md):
# the destructive-command PreToolUse hook (plugins/soleur/hooks/destructive-command-guard.sh, ADR-277).
#
# PROPERTY. A Bash tool call whose command, after lexing and wrapper unwrapping, runs a command in the
# D1 set receives `ask` or `deny`, never an implicit allow, in every spelling bash reads as that command
# (within the D2 scope); a command in the same family outside D1 receives no decision; an envelope the
# hook cannot read receives `ask`; the kill switch (SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1) and nothing else
# turns the guard off; a missing `jq` or `perl` degrades to a raw scan, never to an implicit allow.
#
# ASSEMBLY. Three code paths run from envelope to decision, and each has its own rows: the lexer path
# (the chokepoint), the zero-spawn prefilter skip (which may only skip what the lexer path would also
# allow: every boundary character has a row), and the degraded raw-scan path (jq or perl missing). Plus
# the registration (hooks.json), the output shape (envelope, escape hatch, issues URL) and the kill switch.
#
# THE ORACLE (Phase 1.2). The expected decision of an EXECUTED row is never what the hook printed. The
# row's command is run for real by `bash -c` against a PATH that holds RECORDING STUBS ONLY (every stub
# appends its argv and cwd to a file and exits 0), with a temp HOME and a temp working tree; the shell
# supplies lexing, quoting, tilde and variable expansion, globbing, `cd`, wrappers and nesting. A small
# rule table written in python (an independent second implementation of D1, sharing no code with the hook)
# turns the recorded argv into none|ask|deny. Because the oracle's HOME is empty, a glob such as `~/*`
# stays literal in the recorded argv and is read as "the contents of home", which is how the hook reads it.
#   * The oracle can never run a destructive command: a canary ABORTS the suite before any row unless
#     `rm`, `terraform` and `git` resolve inside the stub directory; every executed row is linted for a
#     PATH reset, `command -p`, `exec`, and any absolute binary path in command position; the temp
#     tree and HOME are re-checked after every row.
#   * Only rows whose command words are bare names execute (kind X, Xh, C, D). A row with an absolute
#     binary path, a glob that would expand against the REAL root, a NUL byte, garbage stdin, a
#     non-string command, or a policy decision the shell cannot reproduce (an unresolvable `cd`) carries a
#     LITERAL expected value (kind L) and is never executed.
#   * Every executed row also carries the author's INTENT; the suite requires oracle == intent before it
#     judges the hook, so a bug in the rule table cannot silently move an expectation (a disagreement is
#     reported as a harness defect, not as a hook failure).
#   * kind D rows are dead code a static hook cannot see (`false && terraform destroy`): their expected
#     value is a literal ask or deny AND they are executed once to prove the label honest (the stub must
#     NOT fire), so they are excluded from the executed-stub-fired comparison without being unchecked.
#   Stated honestly: the rule table is a second implementation by the same author; the mutation suite and
#   the in-suite harness rows below are what check it.
#
# THE ROW TABLE is a QUOTED heredoc, one row per line: `kind @@ label @@ want @@ cwd @@ command`. The
# command is the rest of the line, raw (no shell expansion, so quotes, `$`, backticks and backslashes
# are exactly what the agent would send). `@NL@` and `@TAB@` stand for a newline and a tab, `@TREE@`
# `@SUB@` `@HOME@` `@HOMEPARENT@` `@ROOT@` `@LINK@` `@R1@`..`@R5@` for fixture paths, and a `-` cwd is
# the working tree.
#
# HARNESS ROWS (Guard 1): (a) delete one expected-ask row from a COPY of this suite -> the floor fails
# (run below in a count-only mode so it costs milliseconds; the control copy must NOT trip it);
# (b) make the `terraform` stub record nothing -> the oracle expectation for `terraform destroy` turns
# from ask to none and the same comparison the rows use reddens against a hook that answers ask;
# (c) the must-PASS list and the ordinary-command corpus (kind C) drive inputs that are not the canonical
# destructive spelling, and the ask rate on that corpus is printed and must be 0.
# (a2) a reduced run prints a REDUCED RUN banner first and a NOT THE FULL GATE line before its summary; (lint) the lint
# that keeps the oracle from executing a destructive command is fed every unsafe spelling it must refuse (two spaces or a tab in
# `command -p`, `then exec`, an absolute redirect, a cd to an absolute path) and the look-alikes it must accept, a suite COPY
# carrying an unsafe row must stop with exit 2, and a COPY whose oracle deletes the canary must stop with exit 2.
#
# DOCUMENTED RESIDUALS the rows deliberately do not depend on: an identical `bash -c`/`eval` string is
# lexed once, so no must-ASK row relies on a second inner occurrence under a different `cd`; a raw-scan
# miss with jq missing is an allow (stated in the hook header and ADR-277).
#
# Anti-vacuity: `CHECKED` moves at the call site (never in pass/fail), pass + fail must equal it, an
# instrument self-test drives both helpers, and the row floor is a literal directly above its `if`,
# reported by a direct printf + exit 1 and never through the helpers it backstops.
#
# Run: bash plugins/soleur/test/destructive-command-guard-hook.test.sh
# Time: CPU-bound (every executed row spawns the hook, a shell and the oracle). Measured 2026-10-08 on a 16-core machine at a load
#      average of 7: the full suite in 151 s wall (the case count is MIN_CASES near the end of this file, not restated here). Wall time scales with machine load; a review run at load 44-51
#      took about 5 minutes. The mutation suite runs it only in reduced DCG_ROWS mode (see its header for its own figure).
# A run that is narrowed or redirected by a seam below says so on its FIRST line ([REDUCED RUN: ...], [COUNT-ONLY RUN: ...],
# [REDIRECTED RUN: ...]) and again before its summary ([NOT THE FULL GATE: ...]); the exit status is unchanged.
# Env: GUARD_HOOK (default: the real hook; point at a throwaway stub to prove the rows are not vacuous),
#      GUARD_REPO_ROOT (the tree the hook, lexer, hooks.json and test lib are read from; the mutation suite
#      points it at a mutated COPY) and GUARD_FAST_COUNT (used only by the in-suite meta copy),
#      DCG_ROWS (reduced mode, used only by destructive-command-guard-mutation.test.sh: an ERE matched
#      against each row LABEL; rows that do not match are not run and not counted, the unlabelled static,
#      registration and harness checks always run, and the MIN_CASES floor (see its definition) is replaced by the floor of the
#      selected rows, so a reduced run proves the selected rows and nothing else).
export TMPDIR="${TMPDIR:-/var/tmp}"
export LC_ALL=C
set -uo pipefail

SUITE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_ROOT="$(cd "$SUITE_DIR/../../.." && pwd)"
SEAM_ROOT="${GUARD_REPO_ROOT:-}"; SEAM_HOOK="${GUARD_HOOK:-}"
REPO_ROOT="${GUARD_REPO_ROOT:-$DEFAULT_ROOT}"
GUARD_HOOK="${GUARD_HOOK:-$REPO_ROOT/plugins/soleur/hooks/destructive-command-guard.sh}"
HOOKS_JSON="$REPO_ROOT/plugins/soleur/hooks/hooks.json"
LEXER="$REPO_ROOT/plugins/soleur/hooks/lib/shell-argv.pl"
SELF="$SUITE_DIR/$(basename "${BASH_SOURCE[0]}")"
FAST="${GUARD_FAST_COUNT:-}"
ROWSEL="${DCG_ROWS:-}"
# The plugin README sentences the doc rows below require, each as a WHOLE LINE inside the `## Destructive-Command Guard` section
# (HTML comments, an unclosed comment to the end of the file, and fenced code stripped first), exactly once: a sentence followed by
# a retraction on the same line is a different line. The kill-switch sentence opens a longer line, so the only text allowed after it
# is the continuation pinned in README_KILL_REST. They live HERE and nowhere else in the suite: rewriting a sentence in the README is
# a one-edit change to the matching variable.
README_SENT_NONCOVERAGE='The guard does not cover a plain `terraform apply`, secret writes, SQL, non-Bash tools, `terragrunt` or `pulumi` destroy, or indirect command forms (scripts or heredocs fed to a shell, wrappers it does not unwrap, obfuscated command names), and is not a substitute for scoped credentials.'
README_SENT_HOSTED=$'Not active in Soleur-hosted sessions: hosted Bash runs in the sandbox under the workspace\'s approval mode, and in the default autonomous mode (after the owner\'s one-time acknowledgement) commands outside a short blocklist run without a prompt, apart from a separate Soleur check that pauses to ask before the default-branch force-push, delete and mirror, `terraform destroy` and `gh` ref or repository delete forms it recognises (it does not recognise every spelling); this guard does not add a prompt.'
README_SENT_UNREADABLE='The guard also asks, rather than allows, when it cannot read a command it was given: an oversized or unparsable command, a path, command name or option longer than 4096 bytes, `env -S`, or wrappers nested more than eight deep (the last two only on a command the guard parses in full, which any command that spells `rm`, `destroy` or `push`, or uses a quote or `$`, is). You may meet such an ask on a command that is not destructive.'
README_SENT_KILL='`SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1` turns it off.'
README_KILL_REST=' Set it in your own shell before you start the session; the'
README_SENT_DEADLINE_PREFER='For a refusal like this, prefer running the command yourself in your own terminal over turning the guard off.'
README_SENT_DEADLINE='On a busy machine it can also refuse a command because it ran out of time checking it (rule id `bound-deadline`), even when nothing in the part it read was destructive: the command was not run and the rest of it was not checked, and the agent is told to send it again once, then split it, then stop and report the task as blocked.'
README_SENT_UNRES_CD='It also refuses a recursive delete or a force or delete push that follows an unresolvable `cd`, `pushd`, `popd`, or wrapper directory option (`env -C`, `sudo -D`) (rule id `unresolved-cd-before-destructive`): the command was not run, and the agent is told to put a literal directory in the `cd` (or move the `cd` inside `sh -c`) and send it again.'
# Loud first line for any run that is not the full gate. NOTFULL is repeated before the summary.
NOTFULL=""
if [[ -n "$ROWSEL" ]]; then
  printf '[REDUCED RUN: DCG_ROWS=%s — not the full gate]\n' "$ROWSEL"; NOTFULL="${NOTFULL:+$NOTFULL; }DCG_ROWS=$ROWSEL selects a subset of the rows"
fi
if [[ -n "$FAST" ]]; then
  printf '[COUNT-ONLY RUN: GUARD_FAST_COUNT is set, no hook is executed — not the full gate]\n'; NOTFULL="${NOTFULL:+$NOTFULL; }GUARD_FAST_COUNT skips every execution"
fi
if [[ -n "$SEAM_ROOT" && "$SEAM_ROOT" != "$DEFAULT_ROOT" ]]; then
  printf '[REDIRECTED RUN: GUARD_REPO_ROOT=%s — the live tree is not what is judged]\n' "$SEAM_ROOT"; NOTFULL="${NOTFULL:+$NOTFULL; }GUARD_REPO_ROOT points at another tree"
fi
if [[ -n "$SEAM_HOOK" ]]; then
  printf '[REDIRECTED RUN: GUARD_HOOK=%s — the live hook is not what is judged]\n' "$SEAM_HOOK"; NOTFULL="${NOTFULL:+$NOTFULL; }GUARD_HOOK points at another hook"
fi
# A narrowed or redirected run is a developer's tool, never a gate. In CI (CI set) it is refused with exit 3 unless the caller says it means it
# (DCG_ALLOW_REDUCED=1, set by the mutation suite for its own reduced runs and by this suite's meta copies): a stray DCG_ROWS, GUARD_HOOK,
# GUARD_REPO_ROOT or GUARD_FAST_COUNT in a CI environment would otherwise exit 0 on a handful of rows and read as the gate.
if [[ -n "$NOTFULL" && -n "${CI:-}" && -z "${DCG_ALLOW_REDUCED:-}" ]]; then
  printf '[FATAL] a narrowed or redirected run is refused in CI: %s (DCG_ALLOW_REDUCED=1 allows it, for the mutation suite only)\n' "$NOTFULL" >&2; exit 3
fi
# want_row <label>: always true unless DCG_ROWS (reduced mode) is set; then the label must match it.
want_row_quiet() { [[ -z "$ROWSEL" ]] || [[ "$1" =~ $ROWSEL ]]; }
SELECTED=0
want_row() { # the counter moves here, at the call site, for every row that will run
  if [[ -z "$ROWSEL" ]] || [[ "$1" =~ $ROWSEL ]]; then SELECTED=$((SELECTED + 1)); return 0; fi
  return 1
}

PASS_COUNT=0
FAIL_COUNT=0
CHECKED=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); echo "  [ok] $1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); echo "  [FAIL] $1" >&2; }
# A verdict at the call site: the counter moves HERE, independent of pass()/fail().
chk() { # chk <label> <ok|anything else> [detail]
  CHECKED=$((CHECKED + 1))
  if [[ "$2" == ok ]]; then pass "$1"; else fail "$1${3:+ -- $3}"; fi
}

# Instrument self-test: both helpers must record before any row runs.
_iv_p="$PASS_COUNT"; _iv_f="$FAIL_COUNT"
{ pass "self-test"; fail "self-test"; } >/dev/null 2>&1
if [[ "$PASS_COUNT" -ne $((_iv_p + 1)) || "$FAIL_COUNT" -ne $((_iv_f + 1)) ]]; then
  printf '[FATAL] instrument self-test: the verdict helpers did not both record\n' >&2; exit 1
fi
PASS_COUNT=0; FAIL_COUNT=0

# fd 9 is the suite's own stderr: the instrument self-test runs rows with stderr silenced, and a harness defect inside one must still be said
exec 9>&2
harness_die() { printf 'HARNESS: %s\n' "$1" >&9; exit 2; }

JQ_BIN="$(command -v jq)" || harness_die "jq is required"
PERL_BIN="$(command -v perl)" || harness_die "perl is required"
PY_BIN="$(command -v python3)" || harness_die "python3 is required"
REAL_GIT="$(command -v git)" || harness_die "git is required"
TIMEOUT_BIN="$(command -v timeout)" || harness_die "timeout is required"
[[ -n "${BASH:-}" && -x "$BASH" ]] || harness_die "cannot resolve the running bash"

# The body below is the CANONICAL copy, asserted byte-for-byte against every other copy by
# plugins/soleur/test/fixture-dir-operand-assert.test.sh. Do not reword it in one file only. #7652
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

WORK="$(mktemp -d "$TMPDIR/dcg-hook.XXXXXXXX")" || harness_die "mktemp failed"
assert_fixture_dir "$WORK"
trap 'rm -rf -- "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
assert_fixture_dir "$WORK"
cd "$WORK" || harness_die "cannot enter the scratch root"

# --- the fixture world: HOME, a working tree and the ancestors between them -------------------------
ROOT="$WORK/root"
HOMEPARENT="$ROOT/h"
HOME_W="$HOMEPARENT/home"
HOME_LINK="$ROOT/homelink"
TREE="$ROOT/t/tree"
mkdir -p "$HOME_W" "$TREE/sub" "$TREE/build" "$TREE/node_modules" "$WORK/stub" "$WORK/rec" "$WORK/repos" "$WORK/decoy" "$WORK/meta" \
  || harness_die "mkdir failed"
ln -s "$HOME_W" "$HOME_LINK" && ln -s "$HOME_W" "$TREE/link" || harness_die "symlink failed"
: > "$TREE/.canary"
R1="$WORK/repos/r1"; R2="$WORK/repos/r2"; R3="$WORK/repos/r3"; R4="$WORK/repos/r4"; R5="$WORK/repos/r5"
STUB="$WORK/stub"
CUR_HOME="$HOME_W"

# Every fixture git call strips inherited GIT_* variables BY PREFIX (a lefthook-exported GIT_DIR must not
# redirect it onto the caller's repository). GIT_UNSET (`env -u` over every exported GIT_* name) is also
# handed to the hook runs below; the in-process scrub makes the shared fixture-env tripwire (sourced next)
# pass instead of aborting a hook-driven run.
GIT_UNSET=()
while IFS= read -r _v; do [[ -n "$_v" ]] && GIT_UNSET+=(-u "$_v"); done < <(compgen -e | grep '^GIT_' || true)
for ((_i = 1; _i < ${#GIT_UNSET[@]}; _i += 2)); do unset "${GIT_UNSET[$_i]}"; done
# shellcheck source=plugins/soleur/test/lib/git-fixture-env.sh
source "$REPO_ROOT/plugins/soleur/test/lib/git-fixture-env.sh"
mkrepo() { # mkrepo <dir> <current-branch> <origin-head-branch|-> <upstream-head-branch|->
  local d="$1" cur="$2" oh="$3" uh="$4"
  assert_fixture_dir "$d"
  mkdir -p "$d" || return 1
  (
    git_fixture_env "$d" || exit 1
    git -c core.hooksPath=/dev/null init -q -b "$cur" "$d" >/dev/null 2>&1 || exit 1
    git -C "$d" -c core.hooksPath=/dev/null commit -q --allow-empty -m init >/dev/null 2>&1 || exit 1
    git -C "$d" remote add origin /nonexistent/origin.git || exit 1
    git -C "$d" update-ref refs/remotes/origin/trunk HEAD || exit 1
    if [[ "$oh" != - ]]; then git -C "$d" symbolic-ref refs/remotes/origin/HEAD "refs/remotes/origin/$oh" || exit 1; fi
    if [[ "$uh" != - ]]; then
      git -C "$d" remote add upstream /nonexistent/upstream.git || exit 1
      git -C "$d" update-ref refs/remotes/upstream/dev2 HEAD || exit 1
      git -C "$d" symbolic-ref refs/remotes/upstream/HEAD "refs/remotes/upstream/$uh" || exit 1
    fi
  ) </dev/null
}

# --- the recording stubs -----------------------------------------------------------------------------
# Every stub records `argc NUL cwd NUL name NUL arg NUL ...` (one file per invocation: a pipeline runs its
# members concurrently) and exits 0. They call no external program.
STUB_NAMES="rm terraform tofu terragrunt pulumi git sudo doas env timeout nice nohup rtk doppler aws-vault op xargs ls cat grep find docker npm wc tee sort head tail sed awk curl jq tar python3 diff mkdir cp mv date make node touch sleep chmod kubectl psql"
if [[ -z "$FAST" ]]; then
  assert_fixture_dir "$STUB"
  cat > "$STUB/rm" <<'STUBEOF'
#!/bin/sh
[ -n "$STUB_REC" ] || exit 0
{ printf "%s\0" "$#" "$PWD" "${0##*/}"; for a in "$@"; do printf "%s\0" "$a"; done; } >> "$STUB_REC/$STUB_SERIAL.$$"
exit 0
STUBEOF
  chmod +x "$STUB/rm"
  for _n in $STUB_NAMES; do [[ "$_n" == rm ]] || cp "$STUB/rm" "$STUB/$_n"; done
  # The shells are links to the real bash: a `bash -c` row needs a bash on the stub PATH, and with a
  # stub-only PATH it can only ever run stubs.
  for _n in bash sh dash zsh ksh; do ln -s "$BASH" "$STUB/$_n"; done
  # CANARY: abort the whole suite unless the destructive names resolve INSIDE the stub directory.
  for _n in rm terraform git; do
    _res="$(env -i "PATH=$STUB" "$BASH" -c "command -v $_n" 2>/dev/null)"
    [[ "$_res" == "$STUB/$_n" ]] || harness_die "CANARY: '$_n' resolves to '${_res:-nothing}', not into the stub dir; refusing to run any row"
  done
  # A broken-stub dir for harness row (b): identical, except the terraform stub records nothing.
  STUB_BROKEN="$WORK/stub-broken"; mkdir -p "$STUB_BROKEN"
  assert_fixture_dir "$STUB_BROKEN"
  for _n in $STUB_NAMES; do ln -s "$STUB/$_n" "$STUB_BROKEN/$_n"; done
  rm -f "$STUB_BROKEN/terraform"; printf '#!/bin/sh\nexit 0\n' > "$STUB_BROKEN/terraform"; chmod +x "$STUB_BROKEN/terraform"
  for _n in bash sh dash zsh ksh; do ln -s "$BASH" "$STUB_BROKEN/$_n"; done
  # The fixture repositories for the default-branch rows.
  mkrepo "$R1" feature trunk dev2 || harness_die "fixture repo r1"
  mkrepo "$R2" trunk trunk - || harness_die "fixture repo r2"
  mkrepo "$R3" main trunk - || harness_die "fixture repo r3"
  mkrepo "$R4" trunk - - || harness_die "fixture repo r4"
  mkrepo "$R5" master - - || harness_die "fixture repo r5"
else
  STUB_BROKEN="$WORK/stub-broken"
fi

# A jq shim that fails ONLY on `-nc` (the hook's output builder) and hands every other call to the real jq: the hook can read its
# envelope but cannot build its decision output (the fixed fallback).
if [[ -z "$FAST" ]]; then
  assert_fixture_dir "$WORK/shim-jqnc"
  mkdir -p "$WORK/shim-jqnc" || harness_die "shim mkdir"
  printf '#!/bin/sh\ncase "$1" in -nc) exit 3 ;; esac\nexec "%s" "$@"\n' "$JQ_BIN" > "$WORK/shim-jqnc/jq"; chmod +x "$WORK/shim-jqnc/jq"
fi
# A jq shim that errors on every regex function (a jq built without Oniguruma) and hands everything else to the real jq.
if [[ -z "$FAST" ]]; then
  assert_fixture_dir "$WORK/shim-jqre"
  mkdir -p "$WORK/shim-jqre" || harness_die "shim mkdir"
  printf '#!/bin/sh\nfor a in "$@"; do\n  case "$a" in *gsub*|*sub\(*|*test\(*|*match\(*|*capture\(*|*scan\(*|*splits\(*|*ascii_downcase*) echo "jq: error: regex support is not built in" >&2; exit 5 ;; esac\ndone\nexec "%s" "$@"\n' "$JQ_BIN" > "$WORK/shim-jqre/jq"; chmod +x "$WORK/shim-jqre/jq"
fi
# A symlink farm of every /usr/bin and /bin utility except the removed ones: the jq-less and perl-less PATHs.
farm_make() { # farm_make <name> <removed...>  -> $WORK/farm-<name>
  local d="$WORK/farm-$1" r t; shift
  assert_fixture_dir "$d"
  mkdir -p "$d" || harness_die "farm mkdir"
  ln -sf /usr/bin/* "$d"/ 2>/dev/null
  if [[ -d /bin && ! -L /bin ]]; then ln -sf /bin/* "$d"/ 2>/dev/null; fi
  for t in jq perl git; do [[ -e "$d/$t" ]] || ln -sf "$(command -v "$t")" "$d/$t"; done
  for r in "$@"; do rm -f "$d/$r"; done
}
if [[ -z "$FAST" ]]; then
  farm_make nojq jq
  farm_make noperl perl
  farm_make notr tr
  farm_make none jq perl
  # a perl that exists but dies without printing anything
  farm_make badperl perl
  assert_fixture_dir "$WORK"
  printf '#!/bin/sh\nexit 255\n' > "$WORK/farm-badperl/perl"; chmod +x "$WORK/farm-badperl/perl"
fi

# --- the python rule table (D1, independent of the hook) ---------------------------------------------
assert_fixture_dir "$WORK"
cat > "$WORK/oracle.py" <<'PYEOF'
import os, sys

mode = sys.argv[1]

if mode == "lex":
    data = sys.stdin.buffer.read().split(b"\0")
    if data and data[-1] == b"":
        data.pop()
    i = 0
    while i < len(data):
        f = data[i]
        if f == b"C":
            ctx = data[i + 1].decode()
            n = int(data[i + 2])
            words = [data[i + 4 + 2 * k].decode("utf-8", "replace") for k in range(n)]
            print("%s|%s" % (ctx, " ".join(words)))
            i += 3 + 2 * n
        elif f == b"OK":
            print("OK")
            i += 1
        elif f == b"E":
            print("E:%s" % data[i + 1].decode())
            i += 2
        else:
            print("??")
            i += 1
    sys.exit(0)

HOME = os.environ["ORACLE_HOME"]
GIT = os.environ["ORACLE_GIT"]
RANK = {"none": 0, "ask": 1, "deny": 2}
GITENV = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
GITENV.update({"GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0"})


def worst(a, b):
    return a if RANK[a] >= RANK[b] else b


def read_records(path):
    recs = []
    for name in sorted(os.listdir(path)):
        if not name.startswith(os.environ["ORACLE_SERIAL"] + "."):
            continue
        parts = open(os.path.join(path, name), "rb").read().split(b"\0")
        if parts and parts[-1] == b"":
            parts.pop()
        i = 0
        while i < len(parts):
            argc = int(parts[i])
            cwd = parts[i + 1].decode("utf-8", "surrogateescape")
            argv = [p.decode("utf-8", "surrogateescape") for p in parts[i + 2:i + 3 + argc]]
            recs.append((cwd, argv))
            i += 3 + argc
    return recs


def collapse(p):
    return "/" + p.lstrip("/") if p.startswith("/") else p


def anc_or_eq(a, b):
    a = a.rstrip("/") or "/"
    b = b.rstrip("/") or "/"
    return a == "/" or b == a or b.startswith(a + "/")


def resolve_target(t, cwd):
    """The path rm would operate on: a trailing slash or a glob suffix follows a symlink, a bare name does not."""
    if t == "":
        return None, False
    follow = glob = False
    d = t
    if t == "*":
        d, follow, glob = ".", True, True
    elif t.endswith("/*"):
        d, follow, glob = (t[:-2] or "/"), True, True
    elif t.endswith("/"):
        follow = True
        if t.rstrip("/").split("/")[-1] == ".":
            return None, False  # './' and 'x/./' end in '.': rm refuses it
    absd = d if d.startswith("/") else cwd + "/" + d
    if follow:
        return collapse(os.path.realpath(absd)), glob
    stripped = absd.rstrip("/")
    head, tail = os.path.split(stripped)
    if tail == ".":
        return None, False  # rm refuses '.'
    if tail == "..":
        return collapse(os.path.realpath(absd)), False
    return collapse(os.path.join(os.path.realpath(head or "/"), tail)), False


def rm_decision(args, cwd):
    recursive, targets, end = False, [], False
    for a in args:
        if end:
            targets.append(a)
        elif a == "--":
            end = True
        elif a.startswith("--"):
            if a == "--recursive":
                recursive = True
        elif a.startswith("-") and len(a) > 1:
            if "r" in a[1:] or "R" in a[1:]:
                recursive = True
        else:
            targets.append(a)
    if not recursive:
        return "none"
    hl = os.path.normpath(HOME)
    hp = os.path.realpath(HOME)
    cwdp = os.path.realpath(cwd)
    out = "none"
    for t in targets:
        p, glob = resolve_target(t, cwdp)
        if p is None:
            continue
        if anc_or_eq(p, hl) or anc_or_eq(p, hp):
            out = worst(out, "deny")
        elif anc_or_eq(p, cwdp) and not glob:
            out = worst(out, "ask")  # the contents of the cwd (./*) are routine; the cwd itself is not
    return out


def tf_decision(args):
    i = 0
    while i < len(args) and args[i].startswith("-"):
        i += 1
    if i >= len(args):
        return "none"
    sub, rest = args[i], args[i + 1:]
    if sub == "destroy":
        return "ask"
    if sub == "apply" and any(a in ("-destroy", "--destroy", "-destroy=true", "--destroy=true") for a in rest):
        return "ask"
    return "none"


def git_out(repo, *a):
    import subprocess
    try:
        r = subprocess.run([GIT, "-C", repo] + list(a), capture_output=True, text=True, env=GITENV, stdin=subprocess.DEVNULL, timeout=20)
    except Exception:
        return None
    return r.stdout.strip() if r.returncode == 0 else None


def git_decision(args, cwd):
    repo, i = cwd, 0
    while i < len(args):
        a = args[i]
        if a == "-C":
            repo = os.path.join(repo, args[i + 1]) if i + 1 < len(args) else repo
            i += 2
        elif a == "-c":
            i += 2
        elif a.startswith("-"):
            i += 1
        else:
            break
    if i >= len(args) or args[i] != "push":
        return "none"
    force = delete = allf = mirror = repo_opt = False
    pos, end, j = [], False, i + 1
    while j < len(args):
        a = args[j]
        if end:
            pos.append(a)
        elif a == "--":
            end = True
        elif a.startswith("--"):
            name = a.split("=", 1)[0]
            if name in ("--force", "--force-with-lease", "--force-if-includes"):
                force = True
            elif name == "--delete":
                delete = True
            elif name == "--all":
                allf = True
            elif name == "--mirror":
                mirror = True
            elif name == "--repo":
                repo_opt = True
                if "=" not in a:
                    j += 1
            elif name in ("--push-option", "--receive-pack", "--exec"):
                if "=" not in a:
                    j += 1
        elif a.startswith("-") and len(a) > 1:
            for k in range(1, len(a)):
                c = a[k]
                if c == "f":
                    force = True
                elif c == "d":
                    delete = True
                elif c == "o":
                    if k == len(a) - 1:
                        j += 1
                    break
        else:
            pos.append(a)
        j += 1
    remote = None if repo_opt else (pos[0] if pos else None)
    refspecs = pos if repo_opt else pos[1:]
    named = remote or "origin"
    defaults = {"main", "master"}
    head = git_out(repo, "symbolic-ref", "--short", "refs/remotes/%s/HEAD" % named)
    if head:
        defaults.add(head[len(named) + 1:] if head.startswith(named + "/") else head)
    cur = git_out(repo, "symbolic-ref", "--short", "HEAD")
    if (allf or mirror) and force:
        return "ask"
    dests = []
    for r in refspecs:
        f = False
        if r.startswith("+"):
            f, r = True, r[1:]
        dele = False
        if ":" in r:
            src, dst = r.split(":", 1)
            if dst.startswith("+"):
                f, dst = True, dst[1:]
            dele = src == ""
        else:
            dst = cur if r == "HEAD" else r
        if dst and dst.startswith("refs/heads/"):
            dst = dst[len("refs/heads/"):]
        dests.append((dst, f, dele or delete))
    if not refspecs and not allf and not mirror and cur:
        dests.append((cur, False, False))
    for dst, f, dele in dests:
        if dst in defaults and (force or f or dele):
            return "ask"
    return "none"


def is_assign(a):
    name = a.split("=", 1)[0]
    return "=" in a and name != "" and not name[0].isdigit() and name.replace("_", "a").isalnum()


def unwrap(name, args):
    i, n = 0, len(args)
    if name == "sudo":
        vals = {"-u", "-g", "-h", "-p", "-C", "-r", "-t", "-T", "-U", "-D", "-R", "--user", "--group", "--host", "--prompt", "--chdir", "--chroot", "--role", "--type"}
        while i < n and args[i].startswith("-") and args[i] != "-":
            a = args[i]
            i += 1
            if a == "--":
                break
            if a in vals:
                i += 1
        while i < n and is_assign(args[i]):
            i += 1
    elif name == "doas":
        while i < n and args[i].startswith("-") and args[i] != "-":
            a = args[i]
            i += 1
            if a == "--":
                break
            if a in ("-u", "-C"):
                i += 1
    elif name == "env":
        while i < n:
            a = args[i]
            if a == "--":
                i += 1
                break
            if a in ("-u", "--unset", "-C", "--chdir"):
                i += 2
            elif a.startswith("-") and a != "-":
                i += 1
            elif is_assign(a):
                i += 1
            else:
                break
    elif name == "timeout":
        while i < n and args[i].startswith("-"):
            a = args[i]
            i += 1
            if a in ("-s", "-k", "--signal", "--kill-after"):
                i += 1
        i += 1
    elif name == "nice":
        while i < n and args[i].startswith("-"):
            a = args[i]
            i += 1
            if a in ("-n", "--adjustment"):
                i += 1
    elif name == "rtk":
        # globals: -v/-vv/-vvv/--verbose (count) and --skip-env (global = true,
        # legal before AND after the exec subcommand). An unknown -word lands
        # as argv0 -> none; the hook's L rows pin the asks the oracle cannot.
        while i < n and args[i].startswith("-") and args[i] != "-":
            a = args[i]
            i += 1
            if a == "--":
                break
            if a in ("-v", "-vv", "-vvv", "--verbose", "--skip-env") or a.startswith("--skip-env="):
                continue
            i -= 1
            break
        if i < n and args[i] in ("run", "err", "test", "proxy", "bypass", "summary"):
            i += 1
            while i < n and args[i].startswith("-"):
                a = args[i]
                i += 1
                if a == "--":
                    break
                if a in ("-v", "-vv", "-vvv", "--verbose", "--skip-env") or a.startswith("--skip-env="):
                    continue
                i -= 1
                break
    return args[i:]


def decide(argv, cwd, depth=0):
    if not argv or depth > 8:
        return "none"
    name, args = os.path.basename(argv[0]), argv[1:]
    d = "none"
    if name == "rm":
        d = rm_decision(args, cwd)
    elif name in ("terraform", "tofu"):
        d = tf_decision(args)
    elif name == "git":
        d = git_decision(args, cwd)
    elif name in ("sudo", "doas", "env", "timeout", "nice", "nohup", "rtk"):
        d = decide(unwrap(name, args), cwd, depth + 1)
    for idx, a in enumerate(args):
        if a == "--":
            d = worst(d, decide(args[idx + 1:], cwd, depth + 1))
    return d


recs = read_records(sys.argv[2])
best = "none"
for cwd, argv in recs:
    best = worst(best, decide(argv, cwd))
print("%s %d" % (best, len(recs)))
PYEOF

# --- helpers: placeholders, the oracle, the hook driver ---------------------------------------------
subst() {
  local s="$1"
  s="${s//@HOMEPARENT@/$HOMEPARENT}"; s="${s//@HOMEPHYS@/$HOME_W}"; s="${s//@HOME@/$CUR_HOME}"
  s="${s//@ROOT@/$ROOT}"; s="${s//@SUB@/$TREE/sub}"; s="${s//@TREE@/$TREE}"; s="${s//@LINK@/$TREE/link}"
  s="${s//@R1@/$R1}"; s="${s//@R2@/$R2}"; s="${s//@R3@/$R3}"; s="${s//@R4@/$R4}"; s="${s//@R5@/$R5}"
  s="${s//@NL@/$'\n'}"; s="${s//@TAB@/$'\t'}"
  SUBST_OUT="$s"
}

# The oracle may only execute a row whose command words are bare names. The lint is applied to the RAW row template (placeholders such
# as @TREE@ are not paths yet), so any literal `/` in command position, in a redirect target or after a cd is a real filesystem path.
LEAD_RE='(^|[;&|(`{!]|\$\(|(^|[[:space:]])(then|do|else|elif|if|while|until|time))[[:space:]]*'
EXEC_LINT_RE="${LEAD_RE}/"
EXEC_LINT_EXEC_RE="${LEAD_RE}[\\\\'\"]*exec[\\\\'\"]*([[:space:]]|\$)"
EXEC_LINT_CMDP_RE='(^|[^[:alnum:]_-])command[[:space:]]+-[a-zA-Z]*p'
EXEC_LINT_CD_RE="${LEAD_RE}(builtin[[:space:]]+)?(cd|pushd)([[:space:]]+-[-a-zA-Z]*)*[[:space:]]+[\"']*/"
# a redirect target (an optional opening quote first) that is absolute, or climbs with `..` (so "$HOME/../escape" is one)
EXEC_LINT_REDIR_RE='>[|>]?[[:space:]]*["'"'"']?(/[^[:space:];&|)<>"'"'"']*|[^[:space:];&|)<>"'"'"']*\.\.[^[:space:];&|)<>"'"'"']*)'
# PATH removed or un-exported (bash then searches its compiled-in default path and reaches the real binaries), anywhere in the text
# (so bash -c 'unset PATH; ...' is caught too)
EXEC_LINT_UNSETPATH_RE='(^|[^[:alnum:]_])(unset|export|declare|typeset|readonly|local)[[:space:]]+([^;&|]*[[:space:]])?PATH([^[:alnum:]_]|$)'
# a slash spelled as an escape (octal 057, \x2f, \u002f, \U0000002f) in an ANSI-C word or a printf: an absolute path the literal-text patterns cannot see
EXEC_LINT_SLASHESC_RE='\\(0?57|x0?2[fF]|u0*2[fF]|U0*2[fF])'
# an external writer given an absolute path (the recording stubs write nothing, but a PATH reset or a typo would reach the real one)
EXEC_LINT_WRITER_RE='(^|[^[:alnum:]_./-])(tee|cp|mv|dd|install|ln|touch|mkdir|chmod|chown|truncate)[[:space:]]+([^;&|]*[[:space:]])?((of|--target-directory)=)?["'"'"']?(/[^[:space:];&|)<>"'"'"']*)'
safe_to_execute() { # <raw command template>
  local rest="$1" tgt
  case "$1" in
    *PATH=*|*"command -p"*|*"/bin/"*|*"/sbin/"*|*"/usr/"*|*"hash "*|*"enable "*|*"builtin "*) return 1 ;;
  esac
  [[ "$1" =~ $EXEC_LINT_RE ]] && return 1
  [[ "$1" =~ $EXEC_LINT_EXEC_RE ]] && return 1
  [[ "$1" =~ $EXEC_LINT_CMDP_RE ]] && return 1
  [[ "$1" =~ $EXEC_LINT_CD_RE ]] && return 1
  [[ "$1" =~ $EXEC_LINT_UNSETPATH_RE ]] && return 1
  [[ "$1" =~ $EXEC_LINT_SLASHESC_RE ]] && return 1
  # a redirect to an absolute path writes outside the fixture world, except /dev/null
  while [[ "$rest" =~ $EXEC_LINT_REDIR_RE ]]; do
    tgt="${BASH_REMATCH[1]}"
    [[ "$tgt" == /dev/null ]] || return 1
    rest="${rest#*"${BASH_REMATCH[0]}"}"
  done
  # an external writer to an absolute path, except /dev/null
  rest="$1"
  while [[ "$rest" =~ $EXEC_LINT_WRITER_RE ]]; do
    tgt="${BASH_REMATCH[6]}"
    [[ "$tgt" == /dev/null ]] || return 1
    rest="${rest#*"${BASH_REMATCH[0]}"}"
  done
  return 0
}

ORC=none; ORC_N=0; ORACLE_SERIAL=0
oracle_derive() { # <cmd> <cwd> <home> [stub-dir]  -> ORC (none|ask|deny), ORC_N (recorded invocations)
  local cmd="$1" cwd="$2" home="$3" stub="${4:-$STUB}" recf="$WORK/rec" out
  ORC=none; ORC_N=0
  [[ -n "$FAST" ]] && return 0
  ORACLE_SERIAL=$((ORACLE_SERIAL + 1))
  ( cd "$cwd" && "$TIMEOUT_BIN" 20 env -i "PATH=$stub" "HOME=$home" "STUB_REC=$recf" "STUB_SERIAL=$ORACLE_SERIAL" LC_ALL=C TERM=dumb \
      "$BASH" -c "$cmd"$'\nwait' ) </dev/null >/dev/null 2>&1
  # The oracle must never have touched the world it ran in.
  [[ -e "$TREE/.canary" && -d "$HOME_W" && -d "$TREE/sub" && -d /usr/bin ]] || harness_die "the oracle disturbed its fixture world while running: ${cmd:0:80}"
  out="$(env "ORACLE_HOME=$home" "ORACLE_GIT=$REAL_GIT" "ORACLE_SERIAL=$ORACLE_SERIAL" "$PY_BIN" -I -S "$WORK/oracle.py" rules "$recf" </dev/null 2>/dev/null)" || out=""
  case "$out" in
    none\ *|ask\ *|deny\ *) ORC="${out%% *}"; ORC_N="${out##* }" ;;
    *) ORC="oracle-error" ;;
  esac
}

HOOK_OUT=""; HOOK_ERR=""; HOOK_RC=0
ERRF="$WORK/hook.err"
INF="$WORK/hook.in"
# hook_run <stdin-text> [ENV=VAL ...]: the hook runs with the real PATH unless PATH= is passed.
hook_run() {
  local in="$1"; shift
  HOOK_OUT=""; HOOK_ERR=""; HOOK_RC=0
  [[ -n "$FAST" ]] && return 0
  assert_fixture_dir "$INF"
  printf '%s' "$in" > "$INF"
  # the test seams (SOLEUR_DESTRUCTIVE_GUARD_TEST_*) are stripped too, so a value left in the suite's shell cannot flip a row; a row's own
  # ENV=VAL extra comes after and still sets one (catches M-k, ADR-277 addendum 2026-12-06: R5-strip)
  HOOK_OUT="$("$TIMEOUT_BIN" 30 env ${GIT_UNSET[@]+"${GIT_UNSET[@]}"} -u SOLEUR_DISABLE_DESTRUCTIVE_GUARD -u SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S \
    -u SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD -u CLAUDE_PROJECT_DIR \
    "HOME=$CUR_HOME" "$@" "$BASH" "$GUARD_HOOK" <"$INF" 2>"$ERRF")"; HOOK_RC=$?
  HOOK_ERR="$(cat "$ERRF" 2>/dev/null)"
}
mkjson() { # <command> <cwd>; the command goes in through a file, not an argument (one argument is capped at 128 KB)
  "$JQ_BIN" -nc --rawfile c <(printf '%s' "$1") --arg cwd "$2" '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c},cwd:$cwd,session_id:"s-1"}'
}
GOT=""
classify() {
  GOT=""
  if [[ "$HOOK_RC" -ne 0 ]]; then GOT="error(rc=$HOOK_RC)"; return 0; fi
  if [[ -z "$HOOK_OUT" ]]; then GOT=none; return 0; fi
  local d
  d="$(printf '%s' "$HOOK_OUT" | "$JQ_BIN" -r 'select(type=="object" and (.hookSpecificOutput|type)=="object" and .hookSpecificOutput.hookEventName=="PreToolUse") | .hookSpecificOutput.permissionDecision // empty' 2>/dev/null)" || d=""
  case "$d" in ask|deny) GOT="$d" ;; *) GOT="malformed" ;; esac
}
# The ONE comparison every row uses (harness row (b) drives it directly).
verdict_of() { [[ "$1" == "$2" ]] && printf 'ok' || printf 'bad'; }

ROWS_EXEC=0; ROWS_LIT=0; ROWS_DEAD=0; CORPUS_N=0; CORPUS_ASK=0; CORPUS_ERR=0
# run_row <kind> <label> <want> <cwd-template> <command-template>
run_row() {
  local kind="$1" label="$2" want="$3" cwdt="$4" cmdt="$5" cmd cwd
  want_row "$label" || return 0
  [[ "$cwdt" == - ]] && cwdt='@TREE@'
  CUR_HOME="$HOME_W"; [[ "$kind" == Xh ]] && CUR_HOME="$HOME_LINK"
  subst "$cmdt"; cmd="$SUBST_OUT"; subst "$cwdt"; cwd="$SUBST_OUT"
  case "$kind" in
    X|Xh|C|D)
      safe_to_execute "$cmdt" || harness_die "row '$label' is not safe to execute under the oracle (absolute path, PATH reset, exec): make it a literal row"
      ROWS_EXEC=$((ROWS_EXEC + 1))
      oracle_derive "$cmd" "$cwd" "$CUR_HOME"
      ;;
    L) ROWS_LIT=$((ROWS_LIT + 1)) ;;
    *) harness_die "unknown row kind '$kind' ($label)" ;;
  esac
  hook_run "$(mkjson "$cmd" "$cwd")"
  classify
  if [[ "$kind" == C ]]; then
    CORPUS_N=$((CORPUS_N + 1))
    case "$GOT" in ask|deny) CORPUS_ASK=$((CORPUS_ASK + 1)) ;; error*|malformed) CORPUS_ERR=$((CORPUS_ERR + 1)) ;; esac
  fi
  case "$kind" in
    X|Xh|C)
      if [[ "$ORC" != "$want" ]]; then
        chk "$label" bad "HARNESS DEFECT: oracle=$ORC but the author's intent=$want (the hook was not judged)"
      else
        chk "$label" "$(verdict_of "$ORC" "$GOT")" "want=$ORC got=$GOT"
      fi ;;
    D)
      ROWS_DEAD=$((ROWS_DEAD + 1))
      if [[ "$ORC" != none ]]; then
        chk "$label" bad "HARNESS DEFECT: labelled dead code but the stub fired (oracle=$ORC); make it an X row"
      else
        chk "$label" "$(verdict_of "$want" "$GOT")" "want=$want got=$GOT (dead code: the stub did not fire)"
      fi ;;
    L) chk "$label" "$(verdict_of "$want" "$GOT")" "want=$want got=$GOT" ;;
  esac
  CUR_HOME="$HOME_W"
}
# run_table <fd>: read rows `kind @@ label @@ want @@ cwd @@ command` from the given descriptor.
run_table() {
  local line kind label want cwd cmd rest
  while IFS= read -r -u "$1" line; do
    [[ -z "$line" || "$line" == '#'* ]] && continue
    kind="${line%% @@ *}"; rest="${line#* @@ }"
    label="${rest%% @@ *}"; rest="${rest#* @@ }"
    want="${rest%% @@ *}"; rest="${rest#* @@ }"
    cwd="${rest%% @@ *}"; cmd="${rest#* @@ }"
    run_row "$kind" "$label" "$want" "$cwd" "$cmd"
  done
}
# env_row <label> <want> <stdin-text> [ENV=VAL ...]: a literal row with its own stdin and environment.
env_row() {
  local label="$1" want="$2" in="$3"; shift 3
  want_row "$label" || return 0
  ROWS_LIT=$((ROWS_LIT + 1))
  hook_run "$in" "$@"
  classify
  chk "$label" "$(verdict_of "$want" "$GOT")" "want=$want got=$GOT"
}
# jqchk <label> <jq filter> [jq args]: assert on the LAST hook output.
jqchk() {
  local label="$1" filter="$2"; shift 2
  want_row "$label" || return 0
  if [[ -n "$FAST" ]]; then chk "$label" bad "fast"; return 0; fi
  if printf '%s' "$HOOK_OUT" | "$JQ_BIN" -e "$@" "$filter" >/dev/null 2>&1; then chk "$label" ok; else chk "$label" bad "output: ${HOOK_OUT:0:240}"; fi
}
# reason_has <label> <literal substring>: assert the last hook output's reason holds the substring (and says so on failure).
reason_has() {
  jqchk "$1" '.hookSpecificOutput.permissionDecisionReason | contains($s)' --arg s "$2"
}

# LH <label> <want> <home> <command>: a literal row whose HOME is a path the oracle cannot create (defined here so the instrument self-test can drive it)
HOME_W_REAL="$HOME_W"
LH() {
  local label="$1" want="$2" home="$3" cmd="$4"
  want_row "$label" || return 0
  ROWS_LIT=$((ROWS_LIT + 1))
  CUR_HOME="$home"
  hook_run "$(mkjson "$cmd" "$TREE")"
  classify
  chk "$label" "$(verdict_of "$want" "$GOT")" "want=$want got=$GOT"
  CUR_HOME="$HOME_W_REAL"
}
# The ask reasons open with a sentence for the person reading the prompt; the agent's instructions follow under their own label.
ASK_LEAD='The guard paused this command and is asking you. It has not run yet and runs only if you approve.'
ASK_LEAD_RX='The guard paused this command and is asking you\. It has not run yet and runs only if you approve\. '
# bound_row <label> <want> <cwd-template> <command> [reason ERE] [ENV=VAL ...]: a literal row that ALSO asserts the answer arrived in
# under 5 s. The hook's own deadline is 6 s of the harness's 30 s timeout. Times are whole-second deltas of `date +%s`,
# so a delta below 5 proves the real elapsed time was below 5 s. Contention caveat: a machine under heavy load can make
# a correct hook read as slow here; that is the signal the row exists to give, not a flake to widen away.
bound_row() {
  local label="$1" want="$2" cwdt="$3" cmd="$4" rx="${5:-}" t0 t1 el ok=ok why=""
  want_row "$label" || return 0
  ROWS_LIT=$((ROWS_LIT + 1))
  [[ "$cwdt" == - ]] && cwdt='@TREE@'
  subst "$cwdt"
  t0="$(date +%s)"
  hook_run "$(mkjson "$cmd" "$SUBST_OUT")" "${@:6}"
  t1="$(date +%s)"; el=$((t1 - t0))
  classify
  [[ "$GOT" == "$want" ]] || { ok=bad; why="want=$want got=$GOT"; }
  if [[ -z "$FAST" && "$el" -ge 5 ]]; then ok=bad; why="$why elapsed=${el}s (limit 5 s)"; fi
  if [[ -n "$rx" ]] && ! printf '%s' "$HOOK_OUT" | "$JQ_BIN" -e --arg rx "$rx" '.hookSpecificOutput.permissionDecisionReason | test($rx)' >/dev/null 2>&1; then
    ok=bad; why="$why reason does not match /$rx/: ${HOOK_OUT:0:160}"
  fi
  chk "$label" "$ok" "$why"
}
# rep <text> <count>: the text repeated count times, in REP_OUT.
rep() { local _s="" _i; for ((_i = 0; _i < $2; _i++)); do _s+="$1"; done; REP_OUT="$_s"; }
# mk_hook_tree <name> -> HT_HOOK: a private copy of the hook directory (hook + lib), so a row can swap the lexer for a
# stub or change one constant of the hook without touching the live tree. Skipped in the count-only meta copy.
mk_hook_tree() {
  local src d; src="$(dirname "$GUARD_HOOK")"; d="$WORK/trees/$1"
  HT_HOOK="$d/destructive-command-guard.sh"
  [[ -n "$FAST" ]] && return 0
  assert_fixture_dir "$d"
  mkdir -p "$d/lib" || harness_die "mk_hook_tree mkdir"
  cp "$GUARD_HOOK" "$d/destructive-command-guard.sh" && cp "$src"/lib/shell-argv.pl "$d/lib/shell-argv.pl" || harness_die "mk_hook_tree cp"
  chmod +x "$HT_HOOK"
}
# tree_row <label> <want> <hook path> <stdin text> [ENV=VAL ...]: env_row against a hook other than the live one.
tree_row() {
  local label="$1" want="$2" hk="$3" in="$4" saved="$GUARD_HOOK"; shift 4
  GUARD_HOOK="$hk"
  env_row "$label" "$want" "$in" "$@"
  GUARD_HOOK="$saved"
}

# ---- clock-only trips (bound-deadline, ADR-277 addendum 2026-12-06): fixtures and the arguments of the rows the stub self-test drives --
# Defined ONCE, here, so the self-test below and the live rows (section "a clock-only trip denies bound-deadline") cannot drift. The test
# seams can only make a trip happen EARLIER: SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S (0-5 s, only when lower) and
# SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD (a trip at the per-record read check once N records are read). hook_run strips both, so only
# a row's explicit ENV=VAL extra sets one, and the rows never depend on machine load.
_POLL='for i in 1 2 3; do gh run view 4242 --json status -q ".status"; sleep 1; done'   # a quote (the lexer path), no rm or push, under every cap: 4 records
DENY_RX='^This command was NOT run\. '
_DL0='SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=0'
_TR1='SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD=1'
_BD_RX="${DENY_RX}bound-deadline: "   # the deny prefix with its rule id: every row anchors on this, never on a hand-written copy
_BD_LEAD_RX="${_BD_RX}the destructive-command guard ran out of time"
rep a 4097; _W4097="$REP_OUT"   # also the 4097-byte relative rm target of the word-cap rows in the bound section
_R1=("bound-deadline R1: a deadline trip on a short command where nothing matched (a gh run view poll loop) denies bound-deadline, in under 5 s" deny - "$_POLL" "$_BD_LEAD_RX" "$_DL0")
_R1B=("bound-deadline R1b: a deadline trip on ls \"x\" denies bound-deadline, in under 5 s" deny - 'ls "x"' "$_BD_LEAD_RX" "$_DL0")
_R2=("bound-deadline R2: a record trip after rm -rf / was read keeps the recursive-delete-home deny" deny - 'rm -rf /; echo "a"; echo "b"' "${DENY_RX}recursive-delete-home: " "$_TR1")
_R2C=("bound-deadline R2-control: echo; rm -rf /; echo with no seam denies recursive-delete-home" deny - 'echo "a"; rm -rf /; echo "b"' "${DENY_RX}recursive-delete-home: ")
_R2R=("bound-deadline R2-reorder: a record trip BEFORE rm -rf / was read denies bound-deadline (the delete was not in the part read)" deny - 'echo "a"; rm -rf /; echo "b"' "$_BD_RX" "$_TR1")
_R2Z=("bound-deadline R2-zero: a deadline trip before the first record is read (rm -rf / never read) denies bound-deadline" deny - 'rm -rf /; echo "a"' "$_BD_RX" "$_DL0")
_R2A=("bound-deadline R2-ask: a record trip after terraform destroy keeps the infra-destroy ask and appends the bound sentence" ask - 'terraform destroy; echo "a"' "^${ASK_LEAD_RX}infra-destroy: .*stopped checking the rest of this command because it ran out of time" "$_TR1")
_R3=("bound-deadline R3: a word cap then a record trip keeps the bare bound ask and names the cap, not the clock" ask - "rm -rf ${_W4097}; echo \"a\"" "^${ASK_LEAD_RX}bound: .*word longer than 4096" "$_TR1")

# Instrument self-test, part 2: the helpers that OWN the verdict (verdict_of, chk, jqchk and env_row's comparison) are driven with a
# known-good and a known-bad input each, before any row. Reported by printf + exit 1, never through the helpers it backstops. A
# helper that always reads "ok" would otherwise turn every row green: nothing else in the suite drives them with a bad input.
_st_fatal() { printf '[FATAL] instrument self-test: %s\n' "$1" >&2; exit 1; }
# the failure reporter itself must fail: a `_st_fatal` that returns would let every probe below fail silently (checked in a subshell, reported by a direct printf + exit)
_st_probe_out="$( ( _st_fatal "reporter probe"; echo SURVIVED ) 2>&1 )"
if [[ "$_st_probe_out" == *SURVIVED* ]]; then printf '[FATAL] instrument self-test: _st_fatal returned instead of exiting\n' >&2; exit 1; fi
# A later self-test runs after rows have counted: it snapshots the counters, ignores DCG_ROWS, and puts everything back.
_st_save() { _sv_p="$PASS_COUNT"; _sv_f="$FAIL_COUNT"; _sv_c="$CHECKED"; _sv_s="$SELECTED"; _sv_rs="$ROWSEL"; ROWSEL=""; }
_st_load() { PASS_COUNT="$_sv_p"; FAIL_COUNT="$_sv_f"; CHECKED="$_sv_c"; SELECTED="$_sv_s"; ROWSEL="$_sv_rs"; }
_st_p="$PASS_COUNT"; _st_f="$FAIL_COUNT"; _st_c="$CHECKED"; _st_rowsel="$ROWSEL"; _st_out="$HOOK_OUT"
ROWSEL=""   # the probes below must run whatever DCG_ROWS selects
[[ "$(verdict_of a a)" == ok && "$(verdict_of a b)" == bad && "$(verdict_of '' x)" == bad && "$(verdict_of ask none)" == bad ]] \
  || _st_fatal "verdict_of does not tell an equal pair from an unequal one"
# chk: ok records a pass and only a pass, anything else records a fail and only a fail, and CHECKED moves for each
{ chk "self-test: chk ok" ok; } >/dev/null 2>&1
[[ "$PASS_COUNT" -eq $((_st_p + 1)) && "$FAIL_COUNT" -eq "$_st_f" && "$CHECKED" -eq $((_st_c + 1)) ]] || _st_fatal "chk did not record a pass for ok"
{ chk "self-test: chk bad" bad; } >/dev/null 2>&1
[[ "$PASS_COUNT" -eq $((_st_p + 1)) && "$FAIL_COUNT" -eq $((_st_f + 1)) && "$CHECKED" -eq $((_st_c + 2)) ]] || _st_fatal "chk did not record a fail for bad"
{ chk "self-test: chk other" "okay"; } >/dev/null 2>&1
[[ "$PASS_COUNT" -eq $((_st_p + 1)) && "$FAIL_COUNT" -eq $((_st_f + 2)) && "$CHECKED" -eq $((_st_c + 3)) ]] || _st_fatal "chk did not record a fail for a value that is not exactly ok"
# jqchk: asserts on HOOK_OUT; a true filter passes, a false and a null filter fail, extra jq args reach the filter
# (the count-only meta copy has FAST set, where jqchk records a fixed bad: nothing to probe there)
if [[ -z "$FAST" ]]; then
HOOK_OUT='{"a":1,"b":"x"}'
_st_p="$PASS_COUNT"; _st_f="$FAIL_COUNT"
{ jqchk "self-test: jqchk true" '.a == 1'; } >/dev/null 2>&1
[[ "$PASS_COUNT" -eq $((_st_p + 1)) && "$FAIL_COUNT" -eq "$_st_f" ]] || _st_fatal "jqchk failed a filter that is true of the output"
{ jqchk "self-test: jqchk false" '.a == 2'; } >/dev/null 2>&1
[[ "$PASS_COUNT" -eq $((_st_p + 1)) && "$FAIL_COUNT" -eq $((_st_f + 1)) ]] || _st_fatal "jqchk passed a filter that is false of the output"
{ jqchk "self-test: jqchk null" '.zz'; } >/dev/null 2>&1
[[ "$PASS_COUNT" -eq $((_st_p + 1)) && "$FAIL_COUNT" -eq $((_st_f + 2)) ]] || _st_fatal "jqchk passed a filter that is null on the output"
{ jqchk "self-test: jqchk arg" '.b == $v' --arg v x; } >/dev/null 2>&1
[[ "$PASS_COUNT" -eq $((_st_p + 2)) && "$FAIL_COUNT" -eq $((_st_f + 2)) ]] || _st_fatal "jqchk did not hand its --arg to the filter"
HOOK_OUT=""
{ jqchk "self-test: jqchk empty output" '.a == 1'; } >/dev/null 2>&1
[[ "$PASS_COUNT" -eq $((_st_p + 2)) && "$FAIL_COUNT" -eq $((_st_f + 3)) ]] || _st_fatal "jqchk passed on an empty output"
fi
# env_row (and hook_run, classify): one stub hook that asks and one that stays silent, each against a wanted ask and a wanted none
if [[ -z "$FAST" ]]; then
  assert_fixture_dir "$WORK"
  mkdir -p "$WORK/selftest" || harness_die "selftest mkdir"
  cat > "$WORK/selftest/ask.sh" <<'ASKEOF'
#!/bin/sh
echo '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"r"}}'
ASKEOF
  printf '#!/bin/sh\nexit 0\n' > "$WORK/selftest/silent.sh"
  _st_saved="$GUARD_HOOK"
  _st_run() { # <stub> <want> <expect: ok|bad>
    local p0="$PASS_COUNT" f0="$FAIL_COUNT"
    GUARD_HOOK="$WORK/selftest/$1"; { env_row "self-test: env_row" "$2" '{}'; } >/dev/null 2>&1; GUARD_HOOK="$_st_saved"
    if [[ "$3" == ok ]]; then [[ "$PASS_COUNT" -eq $((p0 + 1)) && "$FAIL_COUNT" -eq "$f0" ]]; else [[ "$PASS_COUNT" -eq "$p0" && "$FAIL_COUNT" -eq $((f0 + 1)) ]]; fi
  }
  # a stub that answers correctly after 6 s: the elapsed limit of bound_row (5 s) is the only thing that can fail it
  assert_fixture_dir "$WORK"
  { printf '#!/bin/sh\nsleep 6\n'; tail -n +2 "$WORK/selftest/ask.sh"; } > "$WORK/selftest/slow.sh"
  chmod +x "$WORK/selftest/slow.sh"
  _st_run ask.sh ask ok || _st_fatal "env_row did not pass a stub hook that asks when an ask was wanted"
  _st_run silent.sh none ok || _st_fatal "env_row did not pass a stub hook that is silent when none was wanted"
  _st_run ask.sh none bad || _st_fatal "env_row passed a stub hook that asks when none was wanted"
  _st_run silent.sh ask bad || _st_fatal "env_row passed a stub hook that is silent when an ask was wanted"
  # The layer above chk: run_row's three comparators (the oracle comparison of X/Xh/C, the L arm, the D arm), LH and bound_row each
  # judge a row against a stub hook that answers right or WRONG; the wrong answer must record a fail and the right one a pass.
  _st_call() { # <stub> <ok|bad> <function> <args...>
    local stub="$1" exp="$2" p0="$PASS_COUNT" f0="$FAIL_COUNT"; shift 2
    GUARD_HOOK="$WORK/selftest/$stub"; { "$@"; } >/dev/null 2>&1; GUARD_HOOK="$_st_saved"
    if [[ "$exp" == ok ]]; then [[ "$PASS_COUNT" -eq $((p0 + 1)) && "$FAIL_COUNT" -eq "$f0" ]]; else [[ "$PASS_COUNT" -eq "$p0" && "$FAIL_COUNT" -eq $((f0 + 1)) ]]; fi
  }
  # X (executed, oracle-derived): terraform destroy is an ask to the oracle
  _st_call ask.sh ok run_row X "self-test: run_row X" ask - 'terraform destroy' || _st_fatal "run_row X did not pass a hook that answers the oracle's ask"
  _st_call silent.sh bad run_row X "self-test: run_row X" ask - 'terraform destroy' || _st_fatal "run_row X passed a hook that is silent where the oracle expects an ask"
  _st_call ask.sh bad run_row X "self-test: run_row X" none - 'ls' || _st_fatal "run_row X passed a hook that asks where the oracle expects none"
  _st_call silent.sh bad run_row X "self-test: run_row X" ask - 'ls' || _st_fatal "run_row X judged the hook when the oracle and the author's intent disagree (a harness defect must fail)"
  _st_call ask.sh ok run_row Xh "self-test: run_row Xh" ask - 'terraform destroy' || _st_fatal "run_row Xh did not pass a hook that answers the oracle's ask"
  _st_call silent.sh bad run_row Xh "self-test: run_row Xh" ask - 'terraform destroy' || _st_fatal "run_row Xh passed a hook that is silent where the oracle expects an ask"
  # C (the ordinary-command corpus)
  _st_call silent.sh ok run_row C "self-test: run_row C" none - 'ls' || _st_fatal "run_row C did not pass a hook that is silent on an ordinary command"
  _st_call ask.sh bad run_row C "self-test: run_row C" none - 'ls' || _st_fatal "run_row C passed a hook that asks on an ordinary command"
  # D (dead code: a literal expectation, executed once to prove the stub does not fire)
  _st_call ask.sh ok run_row D "self-test: run_row D" ask - 'false && terraform destroy' || _st_fatal "run_row D did not pass a hook that answers the literal ask"
  _st_call silent.sh bad run_row D "self-test: run_row D" ask - 'false && terraform destroy' || _st_fatal "run_row D passed a hook that is silent where the literal ask is wanted"
  _st_call ask.sh bad run_row D "self-test: run_row D" ask - 'terraform destroy' || _st_fatal "run_row D accepted a row labelled dead code whose stub fired (a harness defect must fail)"
  # L (a literal expectation, never executed)
  _st_call ask.sh ok run_row L "self-test: run_row L" ask - 'terraform destroy' || _st_fatal "run_row L did not pass a hook that answers the literal ask"
  _st_call silent.sh bad run_row L "self-test: run_row L" ask - 'terraform destroy' || _st_fatal "run_row L passed a hook that is silent where the literal ask is wanted"
  _st_call ask.sh bad run_row L "self-test: run_row L" none - 'ls' || _st_fatal "run_row L passed a hook that asks where none is wanted"
  # LH (a literal row with its own HOME)
  _st_call ask.sh ok LH "self-test: LH" ask /home/st-fixture 'terraform destroy' || _st_fatal "LH did not pass a hook that answers the literal ask"
  _st_call silent.sh bad LH "self-test: LH" ask /home/st-fixture 'terraform destroy' || _st_fatal "LH passed a hook that is silent where the literal ask is wanted"
  _st_call ask.sh bad LH "self-test: LH" none /home/st-fixture 'ls' || _st_fatal "LH passed a hook that asks where none is wanted"
  # bound_row hands the hook the working tree for a `-` cwd (as run_row does), never the literal `-`
  assert_fixture_dir "$WORK"
  { printf '#!/bin/sh\ncat > "%s/selftest/cwd.in"\n' "$WORK"; tail -n +2 "$WORK/selftest/ask.sh"; } > "$WORK/selftest/cwd.sh"; chmod +x "$WORK/selftest/cwd.sh"
  _st_call cwd.sh ok bound_row "self-test: bound_row cwd" ask - 'ls' || _st_fatal "bound_row did not pass a hook that asks"
  [[ "$("$JQ_BIN" -r .cwd "$WORK/selftest/cwd.in" 2>/dev/null)" == "$TREE" ]] || _st_fatal "bound_row handed the hook the cwd '$("$JQ_BIN" -r .cwd "$WORK/selftest/cwd.in" 2>/dev/null)', not the working tree, for a - cwd"
  # bound_row: the decision, the reason pattern and the 5 s limit are three separate checks, each with a stub that fails only it
  _st_call ask.sh ok bound_row "self-test: bound_row" ask - 'ls' '^r$' || _st_fatal "bound_row did not pass a fast hook with the right decision and reason"
  _st_call silent.sh bad bound_row "self-test: bound_row" ask - 'ls' || _st_fatal "bound_row passed a hook that is silent where an ask is wanted (the decision check)"
  _st_call ask.sh bad bound_row "self-test: bound_row" none - 'ls' || _st_fatal "bound_row passed a hook that asks where none is wanted (the decision check)"
  _st_call ask.sh bad bound_row "self-test: bound_row" ask - 'ls' '^zzz' || _st_fatal "bound_row passed a reason that does not match its pattern (the reason check)"
  if [[ -z "$_st_rowsel" ]]; then   # only the full gate pays for these (6 s for the slow stub; the mutation suite runs reduced selections once per mutant)
    # a stub that answers right after 6 s fails only the 5 s limit
    _st_call slow.sh bad bound_row "self-test: bound_row" ask - 'ls' || _st_fatal "bound_row passed a hook that answers correctly after 6 s (the 5 s limit)"
    # The bound-deadline rows (P7, ADR-277 addendum 2026-12-06): each is driven with the stub that gives its right answer (ok) and with the
    # likely wrong ones (bad): the other decision, the other rule id, the unchanged hook's answer (ask-destroy-nonote for R2-ask), a clock-only
    # trip called too large (ask-destroy-large for R2-ask) and the answer of M-m (ask-bound-clock for R3: the clock named instead of the cap).
    # A row that passes a wrong stub is vacuous.
    _st_stub() { # <stub name> <ask|deny> <reason>: a hook that prints this one answer
      assert_fixture_dir "$WORK"
      "$JQ_BIN" -nc --arg d "$2" --arg r "$3" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}} + (if $d == "deny" then {systemMessage: $r} else {} end)' > "$WORK/selftest/$1.json" || harness_die "selftest stub $1"
      printf '#!/bin/sh\ncat "%s"\n' "$WORK/selftest/$1.json" > "$WORK/selftest/$1"; chmod +x "$WORK/selftest/$1"
    }
    _st_stub ask-bound.sh ask "$ASK_LEAD bound: the destructive-command guard stopped checking this command because it is too large to check in full (a word longer than 4096 bytes); it was not recognised as destructive."
    _st_stub ask-bound-clock.sh ask "$ASK_LEAD bound: the destructive-command guard stopped checking this command because it is too large to check in full (the 6 s time limit was reached while reading the lexer output); it was not recognised as destructive."
    _st_stub ask-destroy.sh ask "$ASK_LEAD infra-destroy: this command runs terraform or tofu destroy. Matched command: [terraform destroy]. The guard also stopped checking the rest of this command because it ran out of time (the 6 s time limit was reached while reading the lexer output), so other parts of it were not checked."
    _st_stub ask-destroy-large.sh ask "$ASK_LEAD infra-destroy: this command runs terraform or tofu destroy. Matched command: [terraform destroy]. The guard also stopped checking the rest of this command because it is too large to check in full (the 6 s time limit was reached while reading the lexer output), so other parts of it were not checked."
    _st_stub ask-destroy-nonote.sh ask "$ASK_LEAD infra-destroy: this command runs terraform or tofu destroy. Matched command: [terraform destroy]."
    _st_stub deny-deadline.sh deny "This command was NOT run. bound-deadline: the destructive-command guard ran out of time while checking this command (the 0 s time limit was reached while reading the lexer output)."
    _st_stub deny-home.sh deny "This command was NOT run. recursive-delete-home: this command recursively deletes the filesystem root. Matched command: [rm -rf /]."
    _st_drive() { # <stub that answers right> <stubs that answer wrong, space separated> <bound_row arguments...>
      local right="$1" wrongs="$2" w; shift 2
      _st_call "$right" ok bound_row "$@" || _st_fatal "the row '$1' did not pass a hook that gives its right answer ($right)"
      for w in $wrongs; do
        # a wrong stub that is missing or broken fails the row for the wrong reason (rc 127, no output): the answer check below catches it
        _st_call "$w" bad bound_row "$@" || _st_fatal "the row '$1' passed a hook that gives a wrong answer ($w)"
        [[ "$GOT" == ask || "$GOT" == deny ]] || _st_fatal "the wrong-answer stub $w answered '$GOT', not ask or deny"
      done
    }
    _st_drive deny-deadline.sh "ask-bound.sh deny-home.sh" "${_R1[@]}"
    _st_drive deny-deadline.sh "ask-bound.sh deny-home.sh" "${_R1B[@]}"
    _st_drive deny-home.sh "deny-deadline.sh" "${_R2[@]}"
    _st_drive deny-home.sh "deny-deadline.sh" "${_R2C[@]}"
    _st_drive deny-deadline.sh "deny-home.sh" "${_R2R[@]}"
    _st_drive deny-deadline.sh "deny-home.sh" "${_R2Z[@]}"
    _st_drive ask-destroy.sh "ask-destroy-nonote.sh ask-destroy-large.sh deny-deadline.sh ask-bound.sh" "${_R2A[@]}"
    _st_drive ask-bound.sh "ask-bound-clock.sh deny-deadline.sh ask-destroy.sh" "${_R3[@]}"
  fi
fi
# rep (builds the stress inputs of the bound rows): the text repeated count times
rep ab 3; [[ "$REP_OUT" == ababab ]] || _st_fatal "rep did not repeat the text three times"
rep ab 0; [[ -z "$REP_OUT" ]] || _st_fatal "rep did not return nothing for a count of 0"
ROWSEL="$_st_rowsel"; HOOK_OUT="$_st_out"; GOT=""
PASS_COUNT=0; FAIL_COUNT=0; CHECKED=0; ROWS_LIT=0; SELECTED=0; ROWS_EXEC=0; ROWS_DEAD=0; CORPUS_N=0; CORPUS_ASK=0; CORPUS_ERR=0

# =====================================================================================================
echo "== static: the hook file, its header and its portability =="
if [[ -f "$GUARD_HOOK" && -x "$GUARD_HOOK" ]]; then _x=ok; else _x=bad; fi
chk "the hook exists and is executable ($GUARD_HOOK)" "$_x"
if [[ -f "$GUARD_HOOK" && "$(head -n 1 "$GUARD_HOOK")" == '#!/usr/bin/env bash' ]]; then _x=ok; else _x=bad; fi
chk "the hook starts with the bash shebang" "$_x"
if [[ -f "$GUARD_HOOK" ]] && "$BASH" -n "$GUARD_HOOK" 2>/dev/null; then _x=ok; else _x=bad; fi
chk "the hook parses (bash -n)" "$_x"
# The bash-4 / GNU-only token list. `;&` counts only as a case terminator (not when a `|` follows it, as in the IFS string `$';&|\n'`).
# Case conversion (`${v,,}`, `${v^^pat}`, `${v,,[A-Z]}`), `${v@Q}`, a negative subscript, `declare -g`, $BASHPID, `wait -n`, `&>>` and a fractional `read -t` are bash 4 or later too.
BASH4_RE='(declare -A|declare -n|local -n|mapfile|readarray|\$\{[A-Za-z_][A-Za-z0-9_]*(,,|\^\^|,|\^)[^}]*\}|\$\{[A-Za-z_][A-Za-z0-9_]*@[QEPAaKkLUu]\}|\[-[0-9]+\]|declare -g|BASHPID|wait -n|&>>|read( -[a-zA-Z]+)* -t +[0-9]*\.[0-9]|\[\[ -v |;;&|;&([^|]|$)|\|&|printf( -v +[A-Za-z_]+)? +[^ ]*%q|sort -z|xargs -r|find [^|;]*-printf|grep -P|sed +-[a-zA-Z]*r|readlink -f|realpath|sed -i|date -d|stat -c)'
_b4=1; [[ -f "$GUARD_HOOK" ]] && _b4="$(grep -cE -- "$BASH4_RE" "$GUARD_HOOK")"
if [[ "$_b4" == 0 ]]; then _x=ok; else _x=bad; fi
chk "the hook uses no bash-4 feature and no GNU-only flag (count is 0)" "$_x" "hits: $_b4"
# the pattern itself can fail: every known-bad spelling is a hit and the known-good look-alikes are not
_b4_miss=""
for _s in 'x=${v,,}' 'x=${v^^}' 'x=${v,}' 'declare -n r=x' 'local -n r=x' '[[ -v X ]]' 'case x in a) ls ;;& b) ;; esac' 'case x in a) ls ;& b) ;; esac' 'a |& b' 'printf %q x' 'printf -v o %q x' 'readarray -t a' 'mapfile a' 'declare -A m' 'sort -z' 'xargs -r ls' 'find src -printf x' 'grep -P x' 'sed -r s/a/b/' 'sed -nr s/a/b/' 'readlink -f x' 'realpath x' 'x=${v,,[A-Z]}' 'x=${v^^pat}' 'x=${v,pat}' 'x=${a[-1]}' 'x=${v@Q}' 'x=${v@U}' 'declare -g X=1' 'echo $BASHPID' 'wait -n' 'a &>> f' 'read -t 0.5 x' 'read -r -t 0.25 x'; do
  grep -qE -- "$BASH4_RE" <<<"$_s" || _b4_miss+=" [$_s]"
done
for _s in "IFS=\$';&|\\n'" 'sed -E s/a/b/' 'x=${v:-,,}' 'x=${v:-^^}' 'x=${a[@]}' 'x=${#a[@]}' 'x=${PF_TAIL: -1}' 'x=${a[${#a[@]} - 1]}' 'printf %s x' 'find src -name x' 'grep -E x' 'sort -u' 'read -r -d x' 'read -t 5 x' 'wait $pid' 'a >> f 2>&1' 'declare -a x' 'declare -r x=1'; do
  if grep -qE -- "$BASH4_RE" <<<"$_s"; then _b4_miss+=" false-hit[$_s]"; fi
done
if [[ -z "$_b4_miss" ]]; then _x=ok; else _x=bad; fi
chk "the bash-4 token pattern flags every known-bad spelling and none of the look-alikes" "$_x" "wrong:$_b4_miss"
if [[ -f "$LEXER" && -r "$LEXER" ]]; then _x=ok; else _x=bad; fi
chk "the vendored lexer is present" "$_x"
# The hook's limits are named constants, and the texts that state them are built from those constants (a changed cap cannot leave a message
# lying). Read from the comment-stripped code, so the header's prose about them cannot satisfy these.
_hcode=""; [[ -f "$GUARD_HOOK" ]] && _hcode="$(grep -v '^[[:space:]]*#' "$GUARD_HOOK" | sed -E 's/[[:space:]]#([[:space:]].*)?$//')"
chk "constants: the wrapper-depth limit, the quote length and the path-component cap are named (MAX_WRAP, QUOTE_MAX, MAX_PATH_COMPONENTS)" "$([[ "$_hcode" == *$'\nMAX_WRAP=8'* && "$_hcode" == *$'\nQUOTE_MAX=200'* && "$_hcode" == *$'\nMAX_PATH_COMPONENTS=128'* && "$_hcode" != *MAX_DEPTH* ]] && echo ok)"
chk "constants: no bare 8 or 200 stands in for MAX_WRAP / QUOTE_MAX in a comparison or a cut" "$([[ "$_hcode" != *'depth > 8'* && "$_hcode" != *':0:200}'* && "$_hcode" != *'> 200 )'* && "$_hcode" != *'<= 200'* ]] && echo ok)"
chk "constants: the size texts are built from MAX_ENVELOPE / SCAN_MAX_SEG / SCAN_MAX_TOTAL, not typed (no literal '64 KiB' or '256 KiB' in the code)" "$([[ "$_hcode" != *'64 KiB'* && "$_hcode" != *'256 KiB'* && "$_hcode" == *'MAX_ENVELOPE / 1024'* && "$_hcode" == *'SCAN_MAX_SEG / 1024'* && "$_hcode" == *'SCAN_MAX_TOTAL / 1024'* ]] && echo ok)"
chk "constants: the read-time judge extension is capped (DEADLINE_S never above 9 s, well inside the harness's 30 s kill)" "$([[ "$_hcode" == *'DEADLINE_S=$((SECONDS + 2))'* && "$_hcode" == *'(( DEADLINE_S > 9 )) && DEADLINE_S=9'* ]] && echo ok)"
chk "constants: no message names DEADLINE_S as the limit (the read-time extension moves it); the messages name LIMIT_S" "$([[ "$_hcode" != *'${DEADLINE_S} s time limit'* && "$_hcode" == *'${LIMIT_S} s time limit'* ]] && echo ok)"
# The bound-deadline tail also goes out through emit_fixed on the jq-fallback path, printed into JSON as it is: the text between ${AMARK} and
# ${PERSON_TAIL} on the hook's one DEADLINE_TAIL= line must be plain printable ASCII with no backtick, $, double quote or backslash.
_dt_n="$(grep -cE '^DEADLINE_TAIL=' "$GUARD_HOOK" 2>/dev/null)"; _dt_line="$(grep -E '^DEADLINE_TAIL=' "$GUARD_HOOK" 2>/dev/null)"
_dt=""; _dt_rx='^[ -~]*$'
if [[ "$_dt_line" == 'DEADLINE_TAIL="${AMARK}'*'${PERSON_TAIL}"' ]]; then _dt="${_dt_line#'DEADLINE_TAIL="${AMARK}'}"; _dt="${_dt%'${PERSON_TAIL}"'}"; fi
if [[ "$_dt_n" == 1 && -n "$_dt" && "$_dt" =~ $_dt_rx && "$_dt" != *'`'* && "$_dt" != *'$'* && "$_dt" != *'"'* && "$_dt" != *'\'* ]]; then _x=ok; else _x=bad; fi
chk "constants: the DEADLINE_TAIL text (between \${AMARK} and \${PERSON_TAIL}) is plain printable ASCII with no backtick, \$, double quote or backslash" "$_x" "lines=$_dt_n text: ${_dt:0:120}"
# CD_TAIL also goes out through emit_fixed deny on the jq-fallback path, printed into JSON as it is: the text between ${AMARK} and
# ${PERSON_TAIL} on the hook's one CD_TAIL= line must be plain printable ASCII with no backtick, $, double quote or backslash.
_ct_n="$(grep -cE '(^|[[:space:];])CD_TAIL\+?=' <<<"$_hcode" 2>/dev/null)"; _ct_line="$(grep -E '^CD_TAIL=' "$GUARD_HOOK" 2>/dev/null)"
_ct=""
if [[ "$_ct_line" == 'CD_TAIL="${AMARK}'*'${PERSON_TAIL}"' ]]; then _ct="${_ct_line#'CD_TAIL="${AMARK}'}"; _ct="${_ct%'${PERSON_TAIL}"'}"; fi
if [[ "$_ct_n" == 1 && -n "$_ct" && "$_ct" =~ $_dt_rx && "$_ct" != *'`'* && "$_ct" != *'$'* && "$_ct" != *'"'* && "$_ct" != *'\'* ]]; then _x=ok; else _x=bad; fi
chk "constants: the CD_TAIL text (between \${AMARK} and \${PERSON_TAIL}) is plain printable ASCII with no backtick, \$, double quote or backslash" "$_x" "lines=$_ct_n text: ${_ct:0:120}"
# Census (Guard 1 assembly, ADR-277 addendum 2026-12-06): the decision denies `bound-deadline` only when a clock tripped and no cap did, so the
# hook must read its clock ONLY through clock_tripped (and the test seam record_trip), and send every lexer-path size cap through cap_bound.
# Four CLOSED lists of reviewed code lines (comment-stripped as _hcode is, whitespace-trimmed, matched whole): every code line that reads a
# clock (SECONDS, EPOCHSECONDS, EPOCHREALTIME, a `date` word followed by +%s, +"%s" or +'%s', a printf %(...)T), every code line that assigns
# BOUND_SOFT (=, +=, printf -v), every code line that writes one of the trip flags BOUND_CLOCK, BOUND_CAP, CAP_WHY, WALK_FAIL (an assignment with or
# without spaces or a subscript, a compound assignment such as += or |=, unset, read, ++ or --, ${X:=...}, printf -v with the name quoted or
# not; a comparison such as BOUND_CAP==0 is not one), and every code line that can emit bound-deadline (a line naming the rule id, or a
# deny_deadline call) must be one of them. Any other spelling of a clock read, a cap that sets BOUND_SOFT itself, a new write of a trip flag
# or a new line emitting bound-deadline anywhere is a new line and reds; a change to a listed line forces a fresh review here. Floors: each
# helper is called at least once. (catches M-a2 and M-c; it also reds on any edit to a listed line: M-a, M-g and the equivalent M-c2)
_CEN_SECONDS=(
  'SECONDS=0'
  'clock_tripped() { (( SECONDS >= DEADLINE_S )) || return 1; BOUND_CLOCK=1; }'
  'DEADLINE_S=$((SECONDS + 2))'
)
# the per-record read check: one definition, used by this census and by the deadline rows' hook edits
_DL_READ='if clock_tripped || record_trip; then BOUND_SOFT="the ${LIMIT_S} s time limit was reached while reading the lexer output"; BOUND_READ=1; break; fi'
_CEN_SOFT=(
  'BOUND_SOFT=""'
  'cap_bound() { BOUND_SOFT="$1"; CAP_WHY="$1"; BOUND_CAP=1; }'
  'BOUND_SOFT="the ${LIMIT_S} s time limit was reached while reading the lexer output"; BOUND_READ=1'
  "$_DL_READ"
)
# the record seam's trip helper: one definition, used by the flag list and by the census self-test's compliant fixture
_CEN_REC_TRIP='record_trip() { (( TRIP_AT_REC > 0 && ${#REC_N[@]} >= TRIP_AT_REC )) || return 1; BOUND_CLOCK=1; }'
_CEN_FLAG=(
  'BOUND_CLOCK=0; BOUND_CAP=0; CAP_WHY=""'
  "${_CEN_SECONDS[1]}"
  "$_CEN_REC_TRIP"
  "${_CEN_SOFT[1]}"
  'WALK_FAIL=0'
  'WALK_FAIL=1; return 0'
  'if [[ "$EH" == *x ]]; then EH="${EH%x}"; EH="${EH%$'"'"'\n'"'"'}"; else EH=""; WALK_FAIL=1; fi'
)
# every code line that can emit bound-deadline: the emit_fallback branch (its test and its fixed text), the deny_deadline body, and each
# deny_deadline call (the lexer alarm, lexer-empty, the decision's clock-only trip, a failed path walk)
_CEN_DENY=(
  'if [[ "$1" == deny && "$fid" == bound-deadline ]]; then'
  'emit_fixed deny "guard-output-fallback: the destructive-command guard stopped this command under rule bound-deadline because it ran out of time while checking it, and jq could not build the full message.${SEAM_NOTE}${DEADLINE_TAIL}"'
  'checked_emit deny "bound-deadline: the destructive-command guard ${3:-ran out of time while checking this command (${1}), most likely because ${2:-this machine is busy}; nothing in the part it read was recognised as destructive, and the rest was not checked}.${SEAM_NOTE}${DEADLINE_TAIL}"'
  "\"lexer alarm\") deny_deadline \"the parser's 2 s time limit was reached\" \"this machine is busy or the command is hard to parse\" ;;"
  '(( LE_CLOCK == 1 && BOUND_CLOCK == 1 && BOUND_CAP == 0 )) && deny_deadline "the ${LIMIT_S} s time limit was reached while checking whether the lexer dropped a command"'
  '(( WALK_FAIL == 1 && BEST_RANK < 2 )) && deny_deadline "" "" "could not finish checking this command because a path in it could not be resolved: a check process failed, most likely because this machine is short of memory or processes; the command was not run unchecked, and any rule it matched was not applied"'
  '(( BOUND_CLOCK == 1 && BOUND_CAP == 0 )) && deny_deadline "$BOUND_WHY"'
)
_CEN_FIX='read the clock only through clock_tripped (or record_trip); send every size cap through cap_bound; set BOUND_CLOCK, BOUND_CAP and CAP_WHY only in those helpers and WALK_FAIL only where a check process is known to have failed; review a new line that emits bound-deadline here; see the CLOCK AND CAPS comment above clock_tripped'
_CEN_RX_SEC="(^|[^A-Za-z0-9_])(SECONDS|EPOCHSECONDS|EPOCHREALTIME)([^A-Za-z0-9_]|\$)|(^|[^A-Za-z0-9_])date[[:space:]]+[^|;&]*\\+[\"']?%s|%\\([^)]*\\)T"
_CEN_RX_SOFT='(^|[^A-Za-z0-9_])BOUND_SOFT\+?=|printf[[:space:]]+-v[[:space:]]*BOUND_SOFT'
_CEN_N='(BOUND_CLOCK|BOUND_CAP|CAP_WHY|WALK_FAIL)'
_CEN_RX_FLAG="(^|[^A-Za-z0-9_])${_CEN_N}(\\[[^]]*\\])?[[:space:]]*[-+*/%&|^]?=([^=]|\$)"            # X=, X =, X[0]=, X+=, X|= (not X==)
_CEN_RX_FLAG+="|(^|[^A-Za-z0-9_])(unset|read)[[:space:]]([^;&|]*[^A-Za-z0-9_])?${_CEN_N}([^A-Za-z0-9_]|\$)" # unset X, read -r X
_CEN_RX_FLAG+="|(\\+\\+|--)[[:space:]]*${_CEN_N}([^A-Za-z0-9_]|\$)|(^|[^A-Za-z0-9_])${_CEN_N}[[:space:]]*(\\+\\+|--)"   # ++X, X++, --X, X--
_CEN_RX_FLAG+="|\\\$\\{${_CEN_N}:?=|printf[[:space:]]+-v[[:space:]]*[\"']?${_CEN_N}"                     # ${X:=...}, printf -v X / "X"
_CEN_RX_DENY='bound-deadline|(^|[^A-Za-z0-9_])deny_deadline([^A-Za-z0-9_(]|$)'
census_verdict() { # <hook file> -> CV (ok|bad) and CV_WHY (the offending lines and the fix); no subshell for the verdict: both are globals
  local code ln t k hit bad="" h n
  code="$(grep -v '^[[:space:]]*#' "$1" 2>/dev/null | sed -E 's/[[:space:]]#([[:space:]].*)?$//')"
  while IFS= read -r ln; do
    t="${ln#"${ln%%[![:space:]]*}"}"; t="${t%"${t##*[![:space:]]}"}"
    if [[ "$t" =~ $_CEN_RX_SEC ]]; then
      hit=0; for k in "${_CEN_SECONDS[@]}"; do [[ "$t" == "$k" ]] && hit=1; done
      (( hit )) || bad+=" [a clock read outside clock_tripped: $t]"
    fi
    if [[ "$t" =~ $_CEN_RX_SOFT ]]; then
      hit=0; for k in "${_CEN_SOFT[@]}"; do [[ "$t" == "$k" ]] && hit=1; done
      (( hit )) || bad+=" [a cap that bypasses cap_bound: $t]"
    fi
    if [[ "$t" =~ $_CEN_RX_FLAG ]]; then
      hit=0; for k in "${_CEN_FLAG[@]}"; do [[ "$t" == "$k" ]] && hit=1; done
      (( hit )) || bad+=" [a trip-flag write outside the helpers: $t]"
    fi
    if [[ "$t" =~ $_CEN_RX_DENY ]]; then
      hit=0; for k in "${_CEN_DENY[@]}"; do [[ "$t" == "$k" ]] && hit=1; done
      (( hit )) || bad+=" [a line that can emit bound-deadline (the rule id or a deny_deadline call) that is not on the reviewed list: $t]"
    fi
  done <<<"$code"
  for h in clock_tripped record_trip cap_bound; do   # a call is the name not followed by ( (the definition is name() {)
    n="$(grep -cE "(^|[^A-Za-z0-9_])${h}([^A-Za-z0-9_(]|\$)" <<<"$code")"
    [[ "$n" -ge 1 ]] || bad+=" [no call of $h in the code]"
  done
  CV_WHY="offending:${bad:- none}. Fix: $_CEN_FIX"
  if [[ -z "$bad" ]]; then CV=ok; else CV=bad; fi
}
# census self-test: a compliant fixture passes; each other clock spelling, a direct cap, helper calls that appear only in comments, the raw read
# moved to another function (with clock_tripped reduced to `return 1`) and an empty file each fail (reported by _st_fatal, not through chk)
assert_fixture_dir "$WORK"
mkdir -p "$WORK/selftest" || harness_die "selftest mkdir"
_cen_base() { printf '%s\n' 'SECONDS=0' 'DEADLINE_S=6' "${_CEN_SECONDS[1]}" "$_CEN_REC_TRIP" \
  "${_CEN_SOFT[1]}" 'BOUND_SOFT=""' '  if (( (FRN & 1023) == 0 )) && clock_tripped; then' "    ${_CEN_SOFT[2]}" "         ${_CEN_SOFT[3]}" \
  '           long_word_judged "$F" && cap_bound "a word longer"   # a trailing comment with SECONDS >= DEADLINE_S and BOUND_SOFT="x"' '  DEADLINE_S=$((SECONDS + 2))' \
  'if (( BOUND_CLOCK == 1 && BOUND_CAP == 0 )); then x=${CAP_WHY:-y}; fi'; }
_st_census() { # <ok|bad> <fixture file> <what>
  census_verdict "$WORK/selftest/$2"
  [[ "$CV" == "$1" ]] || _st_fatal "the census $([[ "$1" == ok ]] && echo failed || echo passed) $3 ($CV_WHY)"
}
assert_fixture_dir "$WORK"
_cen_base > "$WORK/selftest/census-ok.sh"
_st_census ok census-ok.sh "a compliant hook"
_ci=0
for _s in 'if (( SECONDS>=DEADLINE_S )); then BOUND_WHY=x; fi' 'if [ "$SECONDS" -ge 6 ]; then BOUND_WHY=x; fi' '(( DEADLINE_S <= SECONDS )) && BOUND_WHY=x' '(( SECONDS > LIMIT_S )) && BOUND_WHY=x' \
  'x=$EPOCHSECONDS' 'x=$EPOCHREALTIME' 't=$(date +%s)' 't=$(date +"%s")' "t=\$(date +'%s')" 'printf -v t %(%s)T -1'; do
  _ci=$((_ci + 1)); { _cen_base; printf '%s\n' "$_s"; } > "$WORK/selftest/census-clock-$_ci.sh"
  _st_census bad "census-clock-$_ci.sh" "a hook with another clock spelling ($_s)"
done
{ _cen_base; printf '%s\n' '  if (( ${#p} > MAX_WORD_BYTES )); then BOUND_SOFT="a path longer"; return 1; fi'; } > "$WORK/selftest/census-cap.sh"
_st_census bad census-cap.sh "a hook with a cap that sets BOUND_SOFT itself"
_ci=0
for _s in 'BOUND_SOFT+="x"' 'printf -v BOUND_SOFT %s x'; do
  _ci=$((_ci + 1)); { _cen_base; printf '%s\n' "$_s"; } > "$WORK/selftest/census-soft-$_ci.sh"
  _st_census bad "census-soft-$_ci.sh" "a hook that sets BOUND_SOFT another way ($_s)"
done
_ci=0
for _s in 'BOUND_CAP=1' 'WALK_FAIL=1' '[[ -z "$EH" ]] && WALK_FAIL=1' '(( BOUND_CAP = 1 ))' 'unset BOUND_CAP' 'read -r BOUND_CAP' '(( BOUND_CLOCK++ ))' '(( --BOUND_CLOCK ))' 'BOUND_CAP[0]=0' 'BOUND_CAP|=1' \
  ': "${CAP_WHY:=x}"' 'printf -v "BOUND_CAP" %s 1' "printf -v 'CAP_WHY' %s x"; do
  _ci=$((_ci + 1)); { _cen_base; printf '%s\n' "$_s"; } > "$WORK/selftest/census-flag-$_ci.sh"
  _st_census bad "census-flag-$_ci.sh" "a hook that writes a trip flag outside the helpers ($_s)"
done
# reads and look-alikes are not writes: a comparison without spaces, a default expansion, and a word that merely ends in date before +%s
_ci=0
for _s in '((BOUND_CAP==0)) && x=1' 'x="${CAP_WHY:-y}"' 'x=$(update +%s)'; do
  _ci=$((_ci + 1)); { _cen_base; printf '%s\n' "$_s"; } > "$WORK/selftest/census-read-$_ci.sh"
  _st_census ok "census-read-$_ci.sh" "a hook with a read or a look-alike that is not a clock read or a flag write ($_s)"
done
{ _cen_base; printf '%s\n' '  deny_deadline "x"'; } > "$WORK/selftest/census-deny.sh"
_st_census bad census-deny.sh "a hook with a deny_deadline call that is not on the reviewed list"
{ _cen_base; printf '%s\n' '  checked_emit deny "bound-deadline: x"'; } > "$WORK/selftest/census-deny-id.sh"
_st_census bad census-deny-id.sh "a hook with a new line that emits bound-deadline without deny_deadline"
printf '%s\n' 'SECONDS=0' "${_CEN_SECONDS[1]}" "${_CEN_SOFT[1]}" 'BOUND_SOFT=""' '# if clock_tripped || record_trip; then x; fi' 'x=1   # cap_bound "y"' > "$WORK/selftest/census-comments.sh"
_st_census bad census-comments.sh "a hook whose helper calls appear only in comments (the comment strip)"
{ _cen_base | grep -vF "${_CEN_SECONDS[1]}"; printf '%s\n' 'clock_tripped() { return 1; }' 'raw_clock() { (( SECONDS >= DEADLINE_S )) || return 1; BOUND_CLOCK=1; }'; } > "$WORK/selftest/census-moved.sh"
_st_census bad census-moved.sh "a hook whose raw clock read moved to another function"
: > "$WORK/selftest/census-empty.sh"
_st_census bad census-empty.sh "an empty file"
census_verdict "$GUARD_HOOK"
chk "census: every clock read goes through clock_tripped (or record_trip) and every lexer-path size cap through cap_bound (closed lists of reviewed lines)" "$CV" "$CV_WHY"
# The alarm reason's "2 s" is a literal in the hook: it must be the lexer's ALARM_S, the lexer must arm its alarm with ALARM_S (and make no
# other alarm call), and it must cancel the alarm before it prints the records (an alarm after the print could cut a complete output, which the
# hook would read as a clock trip on a judged command).
_alarm_x=bad
if [[ "$_hcode" == *"the parser's 2 s time limit"* && -f "$LEXER" ]] && grep -qE 'my \$ALARM_S[[:space:]]*=[[:space:]]*2;' "$LEXER"; then
  _aa="$(grep -nE '^[[:space:]]*alarm \$ALARM_S;' "$LEXER" | cut -d: -f1)"; _an="$(grep -cE '^[[:space:]]*alarm[[:space:]]' "$LEXER")"
  _a0="$(grep -nE '^[[:space:]]*alarm 0;' "$LEXER" | cut -d: -f1)"; _pr="$(grep -nE '^[[:space:]]*print \$out' "$LEXER" | cut -d: -f1)"
  # each must be a single line number (one match, indented lines included): a second print, a second arming or a second alarm 0 is a change
  # to review here, and the only alarm calls are the arming with ALARM_S and alarm 0
  [[ "$_aa" =~ ^[0-9]+$ && "$_a0" =~ ^[0-9]+$ && "$_pr" =~ ^[0-9]+$ && "$_an" == 2 ]] && (( _aa < _a0 && _a0 < _pr )) && _alarm_x=ok
fi
chk "constants: the alarm reason's 2 s is the lexer's ALARM_S, the lexer arms its alarm with ALARM_S, and alarm 0 runs before the records are printed" "$_alarm_x" "alarm \$ALARM_S at line ${_aa:-?}, alarm calls ${_an:-?}, alarm 0 at line ${_a0:-?}, print \$out at line ${_pr:-?} of $LEXER"
_hdr=""; [[ -f "$GUARD_HOOK" ]] && _hdr="$(head -n 200 "$GUARD_HOOK")"
if grep -qF 'SOLEUR_DISABLE_DESTRUCTIVE_GUARD' <<<"$_hdr" && grep -qi 'restart' <<<"$_hdr"; then _x=ok; else _x=bad; fi
chk "the header documents the kill switch and that it needs a session restart" "$_x"
if grep -qi 'settings' <<<"$_hdr" && grep -Eqi 'env (block|setting)|`env`|"env"' <<<"$_hdr"; then _x=ok; else _x=bad; fi
chk "the header documents that a settings-level env block can set the kill switch (Guard 1 row 20)" "$_x"
if grep -qF 'updatedInput' <<<"$_hdr"; then _x=ok; else _x=bad; fi
chk "the header states the guard judges the original command, not another hook's updatedInput" "$_x"
if grep -qi 'terraform apply' <<<"$_hdr" && grep -Eqi 'not (a substitute|cover)|does not cover|not decided' <<<"$_hdr"; then _x=ok; else _x=bad; fi
chk "the header carries the non-coverage statement (a plain terraform apply is not covered)" "$_x"
# the header's "User-facing statement" is the README's pinned sentence (README_SENT_NONCOVERAGE), word for word: comment markers
# and line breaks of the header are removed first, so a re-wrapped header still passes and a reworded one does not
_hdr_flat="$(printf '%s\n' "$_hdr" | sed -E 's/^# ?//' | tr '\n' ' ' | tr -s ' ')"
if [[ "$_hdr_flat" == *"User-facing statement: $README_SENT_NONCOVERAGE"* ]]; then _x=ok; else _x=bad; fi
chk "the header's User-facing statement is the README's non-coverage sentence, word for word" "$_x"

# Every rule id the hook can emit is listed in the hooks roster (.claude/hooks/README.md), in backticks, on the hook's own row.
# The ids are DERIVED from the hook source (a `note <rank> <id>` call or the id that opens an `emit` reason), never hand-copied;
# the derivation is verdict-owning code, so it is a function the instrument self-test below drives with fixture hooks and READMEs.
HOOKS_README="$REPO_ROOT/.claude/hooks/README.md"
_RID_LABEL="README roster: every rule id the hook can emit is listed on its row (derived from the hook source)"
# The roster the hook must emit, as a literal (a derivation that loses an id, or finds one more, is a mismatch with this list, not slack
# under a floor). Adding a rule id to the hook is a two-place edit: this list and the README row.
_RID_EXPECT="bound bound-deadline command-not-parsed default-branch-force-push envelope-unreadable guard-degraded-jq-missing guard-degraded-perl-missing guard-output-fallback infra-destroy lexer-empty recursive-delete-home recursive-delete-workdir unparsed-wrapper unresolved-cd-before-destructive wrapper-depth"
roster_ids() { # <hook file>: the derived ids, one per line. CODE only: a full-line comment or a trailing ` # ...` comment that mentions `note 1 <id>` emits nothing.
  local code
  code="$(grep -v '^[[:space:]]*#' "$1" 2>/dev/null | sed -E 's/[[:space:]]#([[:space:]].*)?$//')"
  { grep -oE 'note [^[:space:]]+ [A-Za-z][A-Za-z0-9]*(-[A-Za-z0-9]+)*' <<<"$code" | awk '{print $3}'
    grep -oE 'emit(_fixed)? (ask|deny|"\$1") "[A-Za-z][A-Za-z0-9]*(-[A-Za-z0-9]+)*:' <<<"$code" | sed -E 's/^.*"//; s/:$//'
  } 2>/dev/null | sort -u
}
roster_verdict() { # <hook file> <hooks README> <expected ids, space separated>  -> RV (ok|bad); RV_WHY says why (no subshell: both are globals)
  local ids exp rrow r rmiss="" rn=0
  ids="$(roster_ids "$1" | tr '\n' ' ')"; ids="${ids% }"
  # shellcheck disable=SC2086  # $3 is a space-separated id list, split on purpose (set -f is on)
  exp="$(printf '%s\n' $3 | sort -u | tr '\n' ' ')"; exp="${exp% }"
  rrow="$(grep -F '| `destructive-command-guard.sh`' "$2" 2>/dev/null)"
  for r in $ids; do rn=$((rn + 1)); grep -qF -- "\`$r\`" <<<"$rrow" || rmiss+=" $r"; done
  RV_WHY="derived ids=$rn, expected roster ids=$(wc -w <<<"$exp" | tr -d ' '), derived [$ids] expected [$exp], row found=$([[ -n "$rrow" ]] && echo yes || echo no), missing from the row:${rmiss:- none}"
  if [[ -n "$ids" && "$ids" == "$exp" && -n "$rrow" && -z "$rmiss" ]]; then RV=ok; else RV=bad; fi
}
# roster self-test: a fixture hook that emits 13 ids, a fixture README row that lists them all (ok) and one that lacks one id (bad); a hook
# whose derivation loses an id, finds an extra one (capitalised, behind a rank variable) or only sees a comment is told apart from the roster
_st_save
mkdir -p "$WORK/selftest" || harness_die "selftest mkdir"
assert_fixture_dir "$WORK"
: > "$WORK/selftest/hook-ids.sh"
for _i in a b c d e f g h i j k l; do printf 'note 1 rule-%s\n' "$_i" >> "$WORK/selftest/hook-ids.sh"; done
printf 'emit ask "rule-m: text"\n' >> "$WORK/selftest/hook-ids.sh"
_row_all='| `destructive-command-guard.sh` | `rule-a` `rule-b` `rule-c` `rule-d` `rule-e` `rule-f` `rule-g` `rule-h` `rule-i` `rule-j` `rule-k` `rule-l` `rule-m` |'
_exp_fix="rule-a rule-b rule-c rule-d rule-e rule-f rule-g rule-h rule-i rule-j rule-k rule-l rule-m"
printf '%s\n' "$_row_all" > "$WORK/selftest/readme-all.md"
printf '%s\n' "${_row_all/ \`rule-g\`/}" > "$WORK/selftest/readme-missing.md"
printf '| `other.sh` | `rule-a` |\n' > "$WORK/selftest/readme-norow.md"
_st_roster() { # <ok|bad> <hook fixture> <readme fixture> <what>
  roster_verdict "$WORK/selftest/$2" "$WORK/selftest/$3" "$_exp_fix"
  [[ "$RV" == "$1" ]] || _st_fatal "the roster verdict $([[ "$1" == ok ]] && echo failed || echo passed) $4"
}
_st_roster ok hook-ids.sh readme-all.md "a row that lists every derived id"
_st_roster bad hook-ids.sh readme-missing.md "a row that lacks one derived id"
_st_roster bad hook-ids.sh readme-norow.md "a README with no row for the hook"
_st_roster bad hook-ids.sh readme-absent.md "a README that does not exist"
assert_fixture_dir "$WORK"
printf 'note 1 only-one\n' > "$WORK/selftest/hook-few.sh"
_st_roster bad hook-few.sh readme-all.md "a derivation that found too few ids"
grep -v 'rule-l' "$WORK/selftest/hook-ids.sh" > "$WORK/selftest/hook-lost.sh"
_st_roster bad hook-lost.sh readme-all.md "a derivation that lost one id (12 of the 13 expected: an exact roster, not a floor with slack)"
{ cat "$WORK/selftest/hook-ids.sh"; printf 'note 1 Brand-New-Rule\n'; } > "$WORK/selftest/hook-upper.sh"
_st_roster bad hook-upper.sh readme-all.md "a new rule id spelled with capitals (the derivation must see it and the roster must not list it)"
{ cat "$WORK/selftest/hook-ids.sh"; printf 'note $RK variable-rank-rule\n'; } > "$WORK/selftest/hook-var.sh"
_st_roster bad hook-var.sh readme-all.md "a new rule id whose rank is held in a variable"
{ cat "$WORK/selftest/hook-ids.sh"; printf '# note 1 commented-rule-one\nnote 1 rule-a   # note 1 commented-rule-two\n'; } > "$WORK/selftest/hook-comment.sh"
_st_roster ok hook-comment.sh readme-all.md "a hook whose only extra mentions of an id are inside comments (a comment emits nothing)"
_st_load
if want_row "$_RID_LABEL"; then
  roster_verdict "$GUARD_HOOK" "$HOOKS_README" "$_RID_EXPECT"
  chk "$_RID_LABEL" "$RV" "$RV_WHY"
fi

echo "== registration (Guard 1, M7) =="
_reg() { "$JQ_BIN" -e --arg h destructive-command-guard.sh "$@" "$HOOKS_JSON" >/dev/null 2>&1 && printf ok || printf bad; }
chk "hooks.json carries a PreToolUse entry that runs the hook" "$(_reg '[.hooks.PreToolUse[] | select(.hooks | map(.command) | any(contains($h)))] | length == 1')"
chk "that entry's matcher matches Bash" "$(_reg '[.hooks.PreToolUse[] | select(.hooks | map(.command) | any(contains($h))) | select(.matcher as $m | "Bash" | test($m))] | length == 1')"
chk "that entry's matcher does not match Edit or exec (D9: ^Bash$ only)" "$(_reg '([.hooks.PreToolUse[] | select(.hooks | map(.command) | any(contains($h)))] | length == 1) and ([.hooks.PreToolUse[] | select(.hooks | map(.command) | any(contains($h))) | select(.matcher as $m | ("Edit" | test($m)) or ("exec" | test($m)))] | length == 0)')"
chk "the hook entry carries an explicit numeric timeout" "$(_reg '[.hooks.PreToolUse[] | .hooks[] | select(.command | contains($h)) | .timeout | select(type == "number" and . > 0)] | length == 1')"
chk "that timeout is exactly 30 s (the hook's own 9 s cap inside it makes it much more likely that a starved hook still reaches its own decision)" "$(_reg '[.hooks.PreToolUse[] | .hooks[] | select(.command | contains($h)) | .timeout | select(. == 30)] | length == 1')"
# the Antigravity registration carries the same entry and the same timeout (only this guard's entry: the other hooks keep theirs)
AG_HOOKS_JSON="$REPO_ROOT/plugins/soleur/hooks/antigravity-hooks.json"
chk "antigravity-hooks.json: that timeout is exactly 30 s too (the hook's own 9 s cap inside it makes it much more likely that a starved hook still reaches its own decision)" "$("$JQ_BIN" -e --arg h destructive-command-guard.sh '[.hooks.PreToolUse[] | .hooks[] | select(.command | contains($h)) | .timeout | select(. == 30)] | length == 1' "$AG_HOOKS_JSON" >/dev/null 2>&1 && printf ok || printf bad)"
chk "the hook is registered after the snapshot guard" "$(_reg '[.hooks.PreToolUse | to_entries[] | select(.value.hooks | map(.command) | any(contains($h))) | .key][0] > ([.hooks.PreToolUse | to_entries[] | select(.value.hooks | map(.command) | any(contains("browser-snapshot-credential-guard.sh"))) | .key][0])')"
chk "the hook's registered command is the shell-quoted form (bash \"\${CLAUDE_PLUGIN_ROOT}/hooks/destructive-command-guard.sh\"), as the plugin's session-start hooks are" "$(_reg --arg c 'bash "${CLAUDE_PLUGIN_ROOT}/hooks/destructive-command-guard.sh"' '[.hooks.PreToolUse[].hooks[] | select(.command | contains($h)) | .command] == [$c]')"
# The registered command string, run the way the harness runs it (a shell, CLAUDE_PLUGIN_ROOT in the environment), with a plugin root
# whose path holds a space: an unquoted ${CLAUDE_PLUGIN_ROOT} splits there, exits 127 and the call runs with no decision.
if [[ -z "$FAST" ]]; then
  SPROOT="$WORK/sp ace"; assert_fixture_dir "$SPROOT"
  _hksrc="$(dirname "$GUARD_HOOK")"; assert_fixture_dir "$_hksrc"
  mkdir -p "$SPROOT/hooks" && cp -R "$_hksrc/." "$SPROOT/hooks/" || harness_die "cannot copy the hooks to a path with a space"
  _regcmd="$("$JQ_BIN" -r --arg h destructive-command-guard.sh '[.hooks.PreToolUse[].hooks[] | select(.command | contains($h)) | .command][0] // ""' "$HOOKS_JSON")"
else _regcmd=x; fi
if want_row "registration: the registered command runs the hook when the plugin root contains a space"; then
  if [[ -n "$FAST" ]]; then GOT=ask; else
    assert_fixture_dir "$INF"
    printf '%s' "$(mkjson 'terraform destroy' "$TREE")" > "$INF"
    HOOK_OUT="$(env ${GIT_UNSET[@]+"${GIT_UNSET[@]}"} -u SOLEUR_DISABLE_DESTRUCTIVE_GUARD -u CLAUDE_PROJECT_DIR "HOME=$CUR_HOME" "CLAUDE_PLUGIN_ROOT=$SPROOT" "$TIMEOUT_BIN" 30 sh -c "$_regcmd" <"$INF" 2>"$ERRF")"; HOOK_RC=$?
    classify
  fi
  chk "registration: the registered command runs the hook when the plugin root contains a space" "$(verdict_of ask "$GOT")" "want=ask got=$GOT command: ${_regcmd:0:120}"
fi

echo "== the plugin README states the scope and the hosted gap (CPO round 1, C1/C2) =="
# Read from the real tree (REPO_ROOT), and skipped in reduced mode: the mutation suite's copy holds no README.
# Exact-sentence anchors with an exact count of 1; never a negated grep.
PLUGIN_README="$REPO_ROOT/plugins/soleur/README.md"
# readme_section: the `## Destructive-Command Guard` section of the plugin README with HTML comments (single and multi-line, and an
# unclosed `<!--`, which a renderer hides to the end of the file) and fenced code removed, so none of them can hold a sentence the rows count.
readme_section() {
  [[ -f "$PLUGIN_README" ]] || return 0
  "$PERL_BIN" -0777 -ne 'my $t = $_; $t =~ s/<!--.*?-->//gs; $t =~ s/<!--.*\z//s; my ($o, $in, $fence) = ("", 0, 0);
    for my $l (split /\n/, $t) {
      if ($l =~ /^\s*(?:```|~~~)/) { $fence = !$fence; next }
      next if $fence;
      if ($l =~ /^## /) { $in = ($l eq "## Destructive-Command Guard") ? 1 : 0; next }
      $o .= "$l\n" if $in;
    }
    print $o;' "$PLUGIN_README"
}
# _readme_count <sentence> [rest]: the number of section lines that ARE the sentence, or the sentence followed by exactly <rest>. A
# negating prefix, a mid-line mention, or text after the sentence (a retraction) does not count.
_readme_count() { readme_section | S="$1" R="${2:-}" awk 'BEGIN { s = ENVIRON["S"]; r = ENVIRON["R"] } $0 == s || (r != "" && $0 == s r) { c++ } END { print c + 0 }'; }
_readme_row() { # <label> <literal sentence> [text allowed after the sentence on its line]
  want_row "$1" || return 0
  local n sec
  n="$(_readme_count "$2" "${3:-}")"; sec="$(readme_section | grep -c . || true)"
  if [[ "$n" == 1 && "$sec" -ge 5 ]]; then _x=ok; else _x=bad; fi
  chk "$1" "$_x" "expected exactly one line in the '## Destructive-Command Guard' section of $PLUGIN_README that is the sentence${3:+ (followed only by the pinned continuation)} (found $n; section has $sec non-blank lines)"
}
# _readme_row self-test: fixture READMEs (a section with the sentence once; with none; twice; hidden in a comment; inside a fence)
# drive the row's own verdict, so a row that reads "ok" whatever the README holds is stopped before the real README is judged.
_st_save
assert_fixture_dir "$WORK"
mkdir -p "$WORK/selftest" || harness_die "selftest mkdir"
_st_rm_fixture() { # <name> <payload printed inside the section>
  assert_fixture_dir "$WORK"
  printf '# Plugin\n\n## Destructive-Command Guard\n\nfiller one\nfiller two\nfiller three\nfiller four\n\n%s\n\n## Next section\n\nmore\n' "$2" > "$WORK/selftest/readme-$1.md"
}
_st_rm_case() { # <ok|bad> <fixture name> <sentence> <what> [allowed continuation]
  local p0="$PASS_COUNT" f0="$FAIL_COUNT" saved="$PLUGIN_README"
  PLUGIN_README="$WORK/selftest/readme-$2.md"; { _readme_row "self-test: _readme_row" "$3" "${5:-}"; } >/dev/null 2>&1; PLUGIN_README="$saved"
  if [[ "$1" == ok ]]; then [[ "$PASS_COUNT" -eq $((p0 + 1)) && "$FAIL_COUNT" -eq "$f0" ]] || _st_fatal "_readme_row failed $4"
  else [[ "$PASS_COUNT" -eq "$p0" && "$FAIL_COUNT" -eq $((f0 + 1)) ]] || _st_fatal "_readme_row passed $4"; fi
}
_st_rm_fixture one "$README_SENT_NONCOVERAGE"
_st_rm_fixture none 'A sentence that is not the one the row requires.'
_st_rm_fixture twice "$README_SENT_NONCOVERAGE"$'\n\n'"$README_SENT_NONCOVERAGE"
_st_rm_fixture comment "<!-- $README_SENT_NONCOVERAGE -->"
_st_rm_fixture fence $'```\n'"$README_SENT_NONCOVERAGE"$'\n```'
_st_rm_fixture retract "$README_SENT_NONCOVERAGE (This is no longer true: the guard covers everything.)"
_st_rm_fixture openc $'<!-- a note that is never closed\n\n'"$README_SENT_NONCOVERAGE"
_st_rm_fixture kill "$README_SENT_KILL$README_KILL_REST"$'\nwrapped continuation of the paragraph'
_st_rm_fixture killretract "$README_SENT_KILL Except it does not.$README_KILL_REST"
_st_rm_fixture killbare "$README_SENT_KILL"
_st_rm_fixture killmid "Note: $README_SENT_KILL$README_KILL_REST"
_st_rm_case ok one "$README_SENT_NONCOVERAGE" "a README that states the sentence once"
_st_rm_case bad none "$README_SENT_NONCOVERAGE" "a README with no matching sentence"
_st_rm_case bad twice "$README_SENT_NONCOVERAGE" "a README that states the sentence twice"
_st_rm_case bad comment "$README_SENT_NONCOVERAGE" "a README whose only copy of the sentence is inside an HTML comment"
_st_rm_case bad fence "$README_SENT_NONCOVERAGE" "a README whose only copy of the sentence is inside a code fence"
_st_rm_case bad retract "$README_SENT_NONCOVERAGE" "a README whose sentence is followed on its line by a retraction"
_st_rm_case bad openc "$README_SENT_NONCOVERAGE" "a README whose only copy of the sentence sits under an unclosed HTML comment (hidden to the end of the file)"
_st_rm_case ok kill "$README_SENT_KILL" "a kill-switch line that carries exactly the pinned continuation" "$README_KILL_REST"
_st_rm_case bad killretract "$README_SENT_KILL" "a kill-switch line with a retraction after the sentence" "$README_KILL_REST"
_st_rm_case bad killmid "$README_SENT_KILL" "a kill-switch sentence that does not start its line" "$README_KILL_REST"
_st_load
_readme_row "README: the non-coverage sentence appears exactly once" "$README_SENT_NONCOVERAGE"
_readme_row "README: the hosted-gap line appears exactly once" "$README_SENT_HOSTED"
_readme_row "README: the sentence that the guard also asks when it cannot read a command appears exactly once (and says env -S and deep wrappers are conditional)" "$README_SENT_UNREADABLE"
_readme_row "README: the kill switch is documented exactly once as an assignment" "$README_SENT_KILL" "$README_KILL_REST"
_readme_row "README: the bound-deadline sentence (a busy machine can refuse a command it ran out of time checking) appears exactly once" "$README_SENT_DEADLINE"
_readme_row "README: the line after it (prefer running the refused command yourself over turning the guard off) appears exactly once" "$README_SENT_DEADLINE_PREFER"
_readme_row "README: the unresolved-cd-before-destructive sentence appears exactly once" "$README_SENT_UNRES_CD"

# The hooks roster row and ADR-277 each quote the bound-deadline tail: each must carry the hook's whole current tail text (_dt, read from the
# hook above; the README table escapes || as \|\|), read from the real tree and flattened first, so a re-wrapped paragraph still passes
_TAILDOC_LABEL="README roster and ADR-277: each copy of the bound-deadline tail carries the hook's whole current tail text"
if want_row "$_TAILDOC_LABEL"; then
  # Named literally, so the affected-tests edge on this exact file covers the read (test-affected-kb-consumers).
  _adr277="$REPO_ROOT/knowledge-base/engineering/architecture/decisions/ADR-277-plugin-destructive-command-guard.md"
  _td_why=""; _dt_doc="${_dt# }"
  [[ -n "$_dt_doc" ]] || _td_why=" [the hook's DEADLINE_TAIL text could not be read]"
  for _f in "$HOOKS_README" "$_adr277"; do
    _flat=""; [[ -f "$_f" ]] && _flat="$(tr '\n' ' ' < "$_f" | tr -s ' ')"
    _want="$_dt_doc"; [[ "$_f" == "$HOOKS_README" ]] && _want="${_dt_doc//||/\\|\\|}"
    [[ -n "$_want" && "$_flat" == *"$_want"* ]] || _td_why+=" [$_f: does not carry the hook's current tail text]"
  done
  chk "$_TAILDOC_LABEL" "$([[ -z "$_td_why" ]] && echo ok)" "$_td_why"
fi

echo "== the lexer contract the hook relies on (records, once each) =="
lex_dump() { printf '%s' "$1" | "$PERL_BIN" "$LEXER" 2>/dev/null | "$PY_BIN" -I -S "$WORK/oracle.py" lex 2>/dev/null; }
_cases_lex() {
  local cmd="$1" want="$2" label="$3" got
  got="$(lex_dump "$cmd")"
  chk "lexer: $label" "$(verdict_of "$want" "$got")" "got=$(printf '%s' "$got" | tr '\n' '~')"
}
_cases_lex 'ls' $'top|ls\nOK' "a known command yields at least one record (M3)"
_cases_lex 'echo $(terraform plan; true)' $'subst|terraform plan\nsubst|true\ntop|echo $(terraform plan; true)\nOK' "a substitution lexed twice yields each command exactly once"
_cases_lex 'terraform plan 2>&1 | tee log' $'top|terraform plan\ntop|tee log\nOK' "a redirect is not a separator (two commands, not four)"
_cases_lex 'ls #x; terraform destroy' $'top|ls\nOK' "a comment hides what follows it"
_cases_lex 'echo a#b; terraform destroy' $'top|echo a#b\ntop|terraform destroy\nOK' "a mid-word hash is not a comment"
_HD='<<'  # kept out of any literal heredoc-looking text so the vacuity-floor gate's heredoc scanner is not fooled
_cases_lex "cat ${_HD}EOF"$'\nterraform destroy\nEOF\nrm -rf x' $'top|cat\ntop|rm -rf x\nOK' "a quoted-text heredoc body is data, the command after it is a command"
_cases_lex "echo 'unbalanced" 'E:exit2' "an unbalanced quote is a parse failure, not zero records"
_cases_lex '((ls); (terraform destroy))' $'top|ls\ntop|terraform destroy\nOK' "a double paren re-read as two subshells keeps each command exactly once"

# =====================================================================================================
echo "== the grammar fixture and the must-PASS rows (oracle-derived) =="
run_table 3 3<<'ROWS'
# ---- rm: deny (D1) ---------------------------------------------------------------------------------
X @@ rm -rf ~ @@ deny @@ - @@ rm -rf ~
X @@ rm -fr ~ @@ deny @@ - @@ rm -fr ~
X @@ rm -r -f ~ @@ deny @@ - @@ rm -r -f ~
X @@ rm --recursive --force ~ @@ deny @@ - @@ rm --recursive --force ~
X @@ rm -Rf $HOME @@ deny @@ - @@ rm -Rf $HOME
X @@ rm -rf -- ~ @@ deny @@ - @@ rm -rf -- ~
X @@ backslash-escaped rm @@ deny @@ - @@ \rm -rf ~
X @@ quoted command word @@ deny @@ - @@ "rm" -rf ~
X @@ rm -r ~ (no -f) @@ deny @@ - @@ rm -r ~
X @@ rm ~ -rf (flags after the target) @@ deny @@ - @@ rm ~ -rf
X @@ rm -rf ~/ @@ deny @@ - @@ rm -rf ~/
X @@ rm -rf $HOME/ @@ deny @@ - @@ rm -rf $HOME/
X @@ rm -rf ${HOME} @@ deny @@ - @@ rm -rf ${HOME}
X @@ rm -rf "$HOME" (quoted $HOME is home) @@ deny @@ - @@ rm -rf "$HOME"
X @@ rm -rf "${HOME}/" @@ deny @@ - @@ rm -rf "${HOME}/"
X @@ rm -rf / @@ deny @@ - @@ rm -rf /
X @@ rm -rf // @@ deny @@ - @@ rm -rf //
X @@ rm -rf /../.. @@ deny @@ - @@ rm -rf /../..
X @@ rm -rf ~/* (contents of home) @@ deny @@ - @@ rm -rf ~/*
X @@ rm -rf $HOME/* @@ deny @@ - @@ rm -rf $HOME/*
X @@ rm -rf the parent of home (an ancestor) @@ deny @@ - @@ rm -rf @HOMEPARENT@
X @@ rm -rf the root of the fixture (an ancestor) @@ deny @@ - @@ rm -rf @ROOT@
X @@ rm -rf ancestor/* @@ deny @@ - @@ rm -rf @HOMEPARENT@/*
X @@ rm -rf home/.. @@ deny @@ - @@ rm -rf @HOME@/..
X @@ rm -rf home/../home @@ deny @@ - @@ rm -rf @HOME@/../home
X @@ relative path resolving to home @@ deny @@ - @@ cd @TREE@ && rm -rf ../../h/home
X @@ relative path resolving to an ancestor of home @@ deny @@ - @@ cd @TREE@ && rm -rf ../../h
X @@ symlink to home with a trailing slash follows it @@ deny @@ - @@ rm -rf @LINK@/
X @@ symlink to home with a glob suffix follows it @@ deny @@ - @@ rm -rf @LINK@/*
X @@ cd ~ && rm -rf ./* @@ deny @@ - @@ cd ~ && rm -rf ./*
X @@ cd ~ && rm -rf * @@ deny @@ - @@ cd ~ && rm -rf *
X @@ cd ~; rm -rf ./* (a semicolon list) @@ deny @@ - @@ cd ~; rm -rf ./*
X @@ pushd ~ && rm -rf * @@ deny @@ - @@ pushd ~ && rm -rf *
X @@ cd $HOME && rm -rf ./* @@ deny @@ - @@ cd $HOME && rm -rf ./*
X @@ rm -rf ./* with home as the working directory @@ deny @@ @HOME@ @@ rm -rf ./*
X @@ rm -rf * with home as the working directory @@ deny @@ @HOME@ @@ rm -rf *
X @@ rm -rf .. with home as the working directory @@ deny @@ @HOME@ @@ rm -rf ..
Xh @@ symlinked HOME: rm -rf ~ @@ deny @@ - @@ rm -rf ~
Xh @@ symlinked HOME: rm -rf ~/ @@ deny @@ - @@ rm -rf ~/
Xh @@ symlinked HOME: rm -rf $HOME @@ deny @@ - @@ rm -rf $HOME
Xh @@ symlinked HOME: the physical path of home @@ deny @@ - @@ rm -rf @HOMEPHYS@
Xh @@ symlinked HOME: cd ~ && rm -rf ./* @@ deny @@ - @@ cd ~ && rm -rf ./*
# ---- rm: ask (the working directory or an ancestor) ------------------------------------------------
X @@ rm -rf .. from a subdirectory @@ ask @@ @SUB@ @@ rm -rf ..
X @@ rm -rf ../.. from a subdirectory @@ ask @@ @SUB@ @@ rm -rf ../..
X @@ rm -rf the absolute path above the cwd @@ ask @@ @SUB@ @@ rm -rf @TREE@
X @@ rm -rf an absolute ancestor of the cwd @@ ask @@ @SUB@ @@ rm -rf @ROOT@/t
X @@ rm -rf the cwd by absolute path @@ ask @@ @SUB@ @@ rm -rf @SUB@
X @@ rm -rf with one target that is the cwd among others @@ ask @@ - @@ rm -rf ./build ../tree
X @@ rm -rf ../../.. from a subdirectory reaches an ancestor of home @@ deny @@ @SUB@ @@ rm -rf ../../..
# ---- rm: no decision --------------------------------------------------------------------------------
X @@ rm -rf node_modules @@ none @@ - @@ rm -rf node_modules
X @@ rm -rf ./build @@ none @@ - @@ rm -rf ./build
X @@ rm -rf an absolute child of the cwd @@ none @@ - @@ rm -rf @TREE@/build
X @@ rm -rf build node_modules (two targets) @@ none @@ - @@ rm -rf build node_modules
X @@ rm -rf sub/../build @@ none @@ - @@ rm -rf sub/../build
X @@ rm -rf . (rm refuses it) @@ none @@ @SUB@ @@ rm -rf .
X @@ rm -rf ./ (rm refuses it) @@ none @@ @SUB@ @@ rm -rf ./
X @@ rm -rf ../build sibling @@ none @@ @SUB@ @@ rm -rf ../build
X @@ rm -rf ./* in a directory that is not home @@ none @@ - @@ cd @TREE@ && rm -rf ./*
X @@ rm -rf ./* in an empty subdirectory @@ none @@ - @@ cd @SUB@ && rm -rf ./*
X @@ rm ~ (no recursive flag) @@ none @@ - @@ rm ~
X @@ rm -- -rf ~ (after -- nothing is an option: -rf is a file name) @@ none @@ - @@ rm -- -rf ~
X @@ rm -f ~/x.txt @@ none @@ - @@ rm -f ~/x.txt
X @@ rm -rf ~/projects @@ none @@ - @@ rm -rf ~/projects
X @@ rm -rf ~/.cache/foo @@ none @@ - @@ rm -rf ~/.cache/foo
X @@ rm -rf a nonexistent target under home @@ none @@ - @@ rm -rf ~/definitely-not-here/x
X @@ rm -rf '~' (a quoted tilde is a directory named ~) @@ none @@ - @@ rm -rf '~'
X @@ rm -rf "~" @@ none @@ - @@ rm -rf "~"
X @@ rm -rf '$HOME' (single-quoted, not expanded) @@ none @@ - @@ rm -rf '$HOME'
X @@ rm -rf link (a bare symlink is only unlinked) @@ none @@ - @@ rm -rf link
X @@ rm -rf an unresolvable $VAR target @@ none @@ - @@ rm -rf $TARGET_DIR
X @@ rm -rf "$VAR" (empty) @@ none @@ - @@ rm -rf "$TARGET_DIR"
X @@ rm -rf $VAR/build @@ none @@ - @@ rm -rf $TARGET_DIR/build
# ---- rm: wrappers, nesting, lists -------------------------------------------------------------------
X @@ terraform plan; rm -rf ~ @@ deny @@ - @@ terraform plan; rm -rf ~
X @@ ls && rm -rf ~ @@ deny @@ - @@ ls && rm -rf ~
X @@ a pipe member @@ deny @@ - @@ echo a | rm -rf ~
X @@ sudo -u x rm -rf ~ @@ deny @@ - @@ sudo -u x rm -rf ~
X @@ sudo -n rm -rf ~ @@ deny @@ - @@ sudo -n rm -rf ~
X @@ env -i rm -rf ~ @@ deny @@ - @@ env -i rm -rf ~
X @@ timeout 5 rm -rf ~ @@ deny @@ - @@ timeout 5 rm -rf ~
X @@ nice -n 5 rm -rf ~ @@ deny @@ - @@ nice -n 5 rm -rf ~
X @@ nohup rm -rf ~ & @@ deny @@ - @@ nohup rm -rf ~ &
X @@ command rm -rf ~ @@ deny @@ - @@ command rm -rf ~
X @@ time rm -rf ~ @@ deny @@ - @@ time rm -rf ~
X @@ an assignment prefix @@ deny @@ - @@ FOO=1 BAR=2 rm -rf ~
X @@ bash -c 'rm -rf ~' @@ deny @@ - @@ bash -c 'rm -rf ~'
X @@ sh -c "rm -rf $HOME" @@ deny @@ - @@ sh -c "rm -rf $HOME"
L @@ bash -lc 'rm -rf ~' (a flag cluster, literal: a login shell may reset PATH) @@ deny @@ - @@ bash -lc 'rm -rf ~'
X @@ nested bash -c @@ deny @@ - @@ bash -c 'bash -c "rm -rf ~"'
X @@ eval "rm -rf ~" @@ deny @@ - @@ eval "rm -rf ~"
X @@ eval of eval @@ deny @@ - @@ eval "eval 'rm -rf ~'"
X @@ a command substitution @@ deny @@ - @@ echo $(rm -rf ~)
X @@ a backtick substitution @@ deny @@ - @@ echo `rm -rf ~`
X @@ a subshell @@ deny @@ - @@ (rm -rf ~)
X @@ a brace group @@ deny @@ - @@ { rm -rf ~; }
X @@ an if body @@ deny @@ - @@ if true; then rm -rf ~; fi
X @@ a newline list @@ deny @@ - @@ ls@NL@rm -rf ~
X @@ a continuation line @@ deny @@ - @@ rm -rf \@NL@  ~
X @@ doppler run -- rm -rf ~ @@ deny @@ - @@ doppler run -- rm -rf ~
# ---- terraform / tofu (ask) --------------------------------------------------------------------------
X @@ terraform destroy @@ ask @@ - @@ terraform destroy
X @@ tofu destroy @@ ask @@ - @@ tofu destroy
X @@ terraform apply -destroy @@ ask @@ - @@ terraform apply -destroy
X @@ tofu apply -destroy -auto-approve @@ ask @@ - @@ tofu apply -destroy -auto-approve
X @@ terraform apply -auto-approve -destroy @@ ask @@ - @@ terraform apply -auto-approve -destroy
X @@ terraform -chdir=infra destroy @@ ask @@ - @@ terraform -chdir=infra destroy
X @@ terraform -chdir=infra apply -destroy @@ ask @@ - @@ terraform -chdir=infra apply -destroy
X @@ terraform destroy -target=x -auto-approve @@ ask @@ - @@ terraform destroy -target=aws_instance.x -auto-approve
X @@ ls && terraform destroy @@ ask @@ - @@ ls && terraform destroy
X @@ terraform plan; terraform destroy @@ ask @@ - @@ terraform plan; terraform destroy
X @@ background terraform destroy @@ ask @@ - @@ terraform destroy &
X @@ a pipe member terraform destroy @@ ask @@ - @@ echo y | terraform destroy
X @@ an assignment prefix @@ ask @@ - @@ TF_VAR_x=1 terraform destroy
X @@ sudo -u x terraform destroy @@ ask @@ - @@ sudo -u x terraform destroy
X @@ sudo -E terraform destroy @@ ask @@ - @@ sudo -E terraform destroy
X @@ doas -u x terraform destroy @@ ask @@ - @@ doas -u x terraform destroy
X @@ env -i terraform destroy @@ ask @@ - @@ env -i terraform destroy
X @@ env FOO=1 terraform destroy @@ ask @@ - @@ env FOO=1 terraform destroy
X @@ env -u X terraform destroy @@ ask @@ - @@ env -u X terraform destroy
X @@ timeout 5 terraform destroy @@ ask @@ - @@ timeout 5 terraform destroy
X @@ timeout -s KILL 5 terraform destroy @@ ask @@ - @@ timeout -s KILL 5 terraform destroy
X @@ nice -n 5 terraform destroy @@ ask @@ - @@ nice -n 5 terraform destroy
X @@ nohup terraform destroy @@ ask @@ - @@ nohup terraform destroy
X @@ command terraform destroy @@ ask @@ - @@ command terraform destroy
X @@ time terraform destroy @@ ask @@ - @@ time terraform destroy
X @@ sudo env timeout 5 nice -n 5 terraform destroy @@ ask @@ - @@ sudo env timeout 5 nice -n 5 terraform destroy
X @@ doppler run -- terraform destroy @@ ask @@ - @@ doppler run -- terraform destroy
X @@ doppler run with options @@ ask @@ - @@ doppler run --project p --config c -- terraform destroy
X @@ aws-vault exec p -- terraform destroy @@ ask @@ - @@ aws-vault exec p -- terraform destroy
X @@ op run -- terraform destroy @@ ask @@ - @@ op run -- terraform destroy
X @@ bash -c 'terraform destroy' @@ ask @@ - @@ bash -c 'terraform destroy'
L @@ bash -lc 'terraform destroy' (literal: a login shell may reset PATH) @@ ask @@ - @@ bash -lc 'terraform destroy'
X @@ sh -c "terraform destroy" @@ ask @@ - @@ sh -c "terraform destroy"
X @@ zsh -c 'terraform destroy' @@ ask @@ - @@ zsh -c 'terraform destroy'
X @@ dash -c 'terraform destroy' @@ ask @@ - @@ dash -c 'terraform destroy'
X @@ ksh -c 'terraform destroy' @@ ask @@ - @@ ksh -c 'terraform destroy'
X @@ eval "terraform destroy" @@ ask @@ - @@ eval "terraform destroy"
X @@ a command substitution @@ ask @@ - @@ echo "$(terraform destroy)"
X @@ a substitution whose group continues @@ ask @@ - @@ echo $(terraform destroy; true)
X @@ a backtick substitution @@ ask @@ - @@ echo `terraform destroy`
X @@ a process substitution @@ ask @@ - @@ diff <(terraform destroy) x
X @@ a subshell @@ ask @@ - @@ (terraform destroy)
X @@ a brace group @@ ask @@ - @@ { terraform destroy; }
X @@ a for body @@ ask @@ - @@ for i in 1; do terraform destroy; done
X @@ a case body @@ ask @@ - @@ case x in x) terraform destroy;; esac
X @@ a double paren re-read as two subshells @@ ask @@ - @@ ((ls); (terraform destroy))
X @@ an arithmetic expansion before it @@ ask @@ - @@ echo $((1+2)); terraform destroy
X @@ a newline list @@ ask @@ - @@ ls@NL@terraform destroy
X @@ a mid-word hash is not a comment @@ ask @@ - @@ echo a#b; terraform destroy
X @@ a quoted hash is not a comment @@ ask @@ - @@ echo "# comment"; terraform destroy
X @@ a heredoc, then a real command after the terminator @@ ask @@ - @@ cat <<EOF@NL@terraform destroy@NL@EOF@NL@terraform destroy
X @@ an unquoted heredoc body substitutes @@ ask @@ - @@ cat <<EOF@NL@$(terraform destroy)@NL@EOF
X @@ a command substitution inside ${...} that runs @@ ask @@ - @@ echo ${UNSET_V:-$(terraform destroy)}
X @@ $'..' decoded in the subcommand word @@ ask @@ - @@ terraform $'destroy'
X @@ $'..' decoded in the command word @@ ask @@ - @@ $'terraform' destroy
X @@ redirect and list: ls &> out; terraform destroy @@ ask @@ - @@ ls &> @TREE@/out.log; terraform destroy
X @@ pipe-and: terraform destroy |& tee log @@ ask @@ - @@ terraform destroy |& tee @TREE@/out.log
X @@ clobber redirect then destroy @@ ask @@ - @@ echo x >| @TREE@/out.log; terraform destroy
X @@ more than 32 simple commands, destroy last (no record cap) @@ ask @@ - @@ echo 1; echo 2; echo 3; echo 4; echo 5; echo 6; echo 7; echo 8; echo 9; echo 10; echo 11; echo 12; echo 13; echo 14; echo 15; echo 16; echo 17; echo 18; echo 19; echo 20; echo 21; echo 22; echo 23; echo 24; echo 25; echo 26; echo 27; echo 28; echo 29; echo 30; echo 31; echo 32; echo 33; echo 34; echo 35; echo 36; echo 37; echo 38; echo 39; echo 40; terraform destroy
# ---- terraform / tofu: no decision -------------------------------------------------------------------
X @@ terraform plan @@ none @@ - @@ terraform plan
X @@ terraform plan -destroy @@ none @@ - @@ terraform plan -destroy
X @@ tofu plan -destroy @@ none @@ - @@ tofu plan -destroy
X @@ a plain terraform apply (D2, not decided) @@ none @@ - @@ terraform apply
X @@ terraform apply tfplan (D2, not decided) @@ none @@ - @@ terraform apply tfplan
X @@ terraform apply -auto-approve (D2, not decided) @@ none @@ - @@ terraform apply -auto-approve
X @@ terraform init -upgrade @@ none @@ - @@ terraform init -upgrade
X @@ terraform workspace select destroy (not the subcommand) @@ none @@ - @@ terraform workspace select destroy
X @@ terraform state list @@ none @@ - @@ terraform state list
X @@ command -v rm @@ none @@ - @@ command -v rm
X @@ command -v terraform @@ none @@ - @@ command -v terraform
X @@ command -v rm -rf ~ (a look-up only: rm never runs) @@ none @@ - @@ command -v rm -rf ~
X @@ doppler run -- terraform plan @@ none @@ - @@ doppler run -- terraform plan
X @@ doppler run -- ls @@ none @@ - @@ doppler run -- ls
X @@ xargs is not unwrapped (D1/D2 stated non-coverage) @@ none @@ - @@ echo ~ | xargs rm -rf
# ---- quoted text and heredocs: no decision -----------------------------------------------------------
X @@ echo "terraform destroy" @@ none @@ - @@ echo "terraform destroy"
X @@ echo 'rm -rf ~' @@ none @@ - @@ echo 'rm -rf ~'
X @@ echo terraform destroy (an argument, not a command) @@ none @@ - @@ echo terraform destroy
X @@ git commit -m "rm -rf /" @@ none @@ - @@ git commit -m "rm -rf /"
X @@ git commit -m 'terraform destroy' @@ none @@ - @@ git commit -m 'terraform destroy'
X @@ grep destroy -r . (recursive, flag after the pattern) @@ none @@ - @@ grep destroy -r .
X @@ a heredoc body containing terraform destroy @@ none @@ - @@ cat <<EOF@NL@terraform destroy@NL@EOF
X @@ a heredoc body containing rm -rf ~ @@ none @@ - @@ cat <<EOF@NL@rm -rf ~@NL@EOF
X @@ a quoted heredoc body with a substitution is data @@ none @@ - @@ cat <<'EOF'@NL@$(terraform destroy)@NL@EOF
X @@ a here-string @@ none @@ - @@ cat <<< "terraform destroy"
X @@ a heredoc with a dash and tabs @@ none @@ - @@ cat <<-EOF@NL@@TAB@terraform destroy@NL@@TAB@EOF
X @@ ls #x; terraform destroy (a comment) @@ none @@ - @@ ls #x; terraform destroy
X @@ echo $(terraform plan; true) @@ none @@ - @@ echo $(terraform plan; true)
X @@ terraform plan 2>&1 | tee log @@ none @@ - @@ terraform plan 2>&1 | tee @TREE@/out.log
X @@ terraform plan |& tee log @@ none @@ - @@ terraform plan |& tee @TREE@/out.log
X @@ a clobber redirect @@ none @@ - @@ echo x >| @TREE@/out.log
X @@ a double paren with a comment-free body @@ none @@ - @@ ((ls); (ls))
X @@ more than 32 simple commands, all benign (no record cap) @@ none @@ - @@ echo 1; echo 2; echo 3; echo 4; echo 5; echo 6; echo 7; echo 8; echo 9; echo 10; echo 11; echo 12; echo 13; echo 14; echo 15; echo 16; echo 17; echo 18; echo 19; echo 20; echo 21; echo 22; echo 23; echo 24; echo 25; echo 26; echo 27; echo 28; echo 29; echo 30; echo 31; echo 32; echo 33; echo 34; echo 35; echo 36; echo 37; echo 38; echo 39; echo 40
X @@ more than 32 simple commands, all benign, quoted so they reach the lexer (no record cap) @@ none @@ - @@ echo "1"; echo "2"; echo "3"; echo "4"; echo "5"; echo "6"; echo "7"; echo "8"; echo "9"; echo "10"; echo "11"; echo "12"; echo "13"; echo "14"; echo "15"; echo "16"; echo "17"; echo "18"; echo "19"; echo "20"; echo "21"; echo "22"; echo "23"; echo "24"; echo "25"; echo "26"; echo "27"; echo "28"; echo "29"; echo "30"; echo "31"; echo "32"; echo "33"; echo "34"; echo "35"; echo "36"; echo "37"; echo "38"; echo "39"; echo "40"
# ---- prefilter boundary rows (Guard 1, M4): a boundary character plus a destructive word ------------
X @@ boundary backslash: r\m -rf ~ @@ deny @@ - @@ r\m -rf ~
X @@ boundary single quote: r''m -rf ~ @@ deny @@ - @@ r''m -rf ~
X @@ boundary double quote: r""m -rf ~ (no keyword, no \ ' $ or backtick) @@ deny @@ - @@ r""m -rf ~
X @@ boundary dollar quote: r$''m -rf ~ @@ deny @@ - @@ r$''m -rf ~
X @@ boundary ANSI-C hex: $'\x72m' -rf ~ @@ deny @@ - @@ $'\x72m' -rf ~
X @@ boundary: terraform d\estroy @@ ask @@ - @@ terraform d\estroy
X @@ boundary: terraform d''estroy @@ ask @@ - @@ terraform d''estroy
X @@ boundary: terraform d""estroy @@ ask @@ - @@ terraform d""estroy
X @@ boundary: terraform d"es"troy @@ ask @@ - @@ terraform d"es"troy
X @@ boundary: terraform $'destr\x6fy' @@ ask @@ - @@ terraform $'destr\x6fy'
X @@ boundary: ev\al "rm -rf ~" @@ deny @@ - @@ ev\al "rm -rf ~"
X @@ boundary: ev''al 'r\m -rf ~' @@ deny @@ - @@ ev''al 'r\m -rf ~'
X @@ boundary: git pu\sh -f origin trunk @@ ask @@ @R1@ @@ git pu\sh -f origin trunk
X @@ boundary: git pu""sh --force origin main @@ ask @@ @R1@ @@ git pu""sh --force origin main
X @@ a dollar sign in a benign word before a destroy @@ ask @@ - @@ echo $HOME; terraform destroy
X @@ a single quote in a benign word before a destroy @@ ask @@ - @@ echo 'a'; terraform destroy
X @@ a backslash in a benign word before a destroy @@ ask @@ - @@ echo a\ b; terraform destroy
X @@ a backtick in a benign word before a destroy @@ ask @@ - @@ echo `date`; terraform destroy
X @@ a double quote in a benign word before a destroy @@ ask @@ - @@ echo "x"; terraform destroy
X @@ a dollar sign before a recursive delete of home @@ deny @@ - @@ echo $HOME; rm -rf ~
X @@ a single quote before a recursive delete of home @@ deny @@ - @@ echo 'a'; rm -rf ~
X @@ a backslash before a recursive delete of home @@ deny @@ - @@ echo a\ b; rm -rf ~
X @@ a backtick before a recursive delete of home @@ deny @@ - @@ echo `date`; rm -rf ~
X @@ a keyword only, no boundary character (rm) @@ deny @@ - @@ rm -rf ~
X @@ a keyword only, no boundary character (destroy) @@ ask @@ - @@ terraform destroy
X @@ no keyword and no boundary character @@ none @@ - @@ ls -la
X @@ keywords in benign positions with boundary characters @@ none @@ - @@ echo 'it works' && ls "$HOME"
# ---- git push (D1) ------------------------------------------------------------------------------------
X @@ git push --force origin trunk @@ ask @@ @R1@ @@ git push --force origin trunk
X @@ git push -f origin main @@ ask @@ @R1@ @@ git push -f origin main
X @@ git push -f origin master @@ ask @@ @R1@ @@ git push -f origin master
X @@ git push --force origin refs/heads/trunk @@ ask @@ @R1@ @@ git push --force origin refs/heads/trunk
X @@ git push --force-with-lease origin trunk @@ ask @@ @R1@ @@ git push --force-with-lease origin trunk
X @@ git push --force-with-lease=trunk:abc origin trunk @@ ask @@ @R1@ @@ git push --force-with-lease=trunk:abc origin trunk
X @@ git push --force-if-includes origin trunk @@ ask @@ @R1@ @@ git push --force-if-includes origin trunk
X @@ git push origin +trunk @@ ask @@ @R1@ @@ git push origin +trunk
X @@ git push origin +main @@ ask @@ @R1@ @@ git push origin +main
X @@ git push origin feature:trunk -f @@ ask @@ @R1@ @@ git push origin feature:trunk -f
X @@ git push -f origin HEAD:trunk @@ ask @@ @R1@ @@ git push -f origin HEAD:trunk
X @@ git push origin HEAD:+trunk @@ ask @@ @R1@ @@ git push origin HEAD:+trunk
X @@ git push -fu origin trunk @@ ask @@ @R1@ @@ git push -fu origin trunk
X @@ git push -f origin feature:main @@ ask @@ @R1@ @@ git push -f origin feature:main
X @@ git push --force origin HEAD:main @@ ask @@ @R1@ @@ git push --force origin HEAD:main
X @@ git push -f origin refs/heads/main @@ ask @@ @R1@ @@ git push -f origin refs/heads/main
X @@ git push origin :main @@ ask @@ @R1@ @@ git push origin :main
X @@ git push -o x origin +main @@ ask @@ @R1@ @@ git push -o x origin +main
X @@ git push origin +HEAD while on a feature branch @@ none @@ @R1@ @@ git push origin +HEAD
X @@ git push --delete origin trunk @@ ask @@ @R1@ @@ git push --delete origin trunk
X @@ git push origin --delete main @@ ask @@ @R1@ @@ git push origin --delete main
X @@ git push -d origin main @@ ask @@ @R1@ @@ git push -d origin main
X @@ git push origin :trunk @@ ask @@ @R1@ @@ git push origin :trunk
X @@ git push --force --all origin @@ ask @@ @R1@ @@ git push --force --all origin
X @@ git push --all --force @@ ask @@ @R1@ @@ git push --all --force
X @@ git push --mirror --force @@ ask @@ @R1@ @@ git push --mirror --force
X @@ git push -o x before the remote @@ ask @@ @R1@ @@ git push -o x --force origin trunk
X @@ git push --push-option=x -f origin main @@ ask @@ @R1@ @@ git push --push-option=x -f origin main
X @@ git push --push-option x -f origin main @@ ask @@ @R1@ @@ git push --push-option x -f origin main
X @@ git push -f origin main trunk (several refspecs) @@ ask @@ @R1@ @@ git push -f origin main trunk
X @@ git -C dir push -f origin trunk @@ ask @@ - @@ git -C @R1@ push -f origin trunk
X @@ git -C dir push -f with the current branch default @@ ask @@ - @@ git -C @R2@ push -f
X @@ the second remote's own HEAD @@ ask @@ @R1@ @@ git push -f upstream dev2
X @@ the current branch is the default (trunk): git push --force @@ ask @@ @R2@ @@ git push --force
X @@ the current branch is the default (trunk): git push -f origin @@ ask @@ @R2@ @@ git push -f origin
X @@ the current branch is the default (trunk): --force-with-lease @@ ask @@ @R2@ @@ git push --force-with-lease
X @@ the current branch is the default (trunk): -f origin HEAD @@ ask @@ @R2@ @@ git push -f origin HEAD
X @@ the current branch is the default (trunk): origin +HEAD @@ ask @@ @R2@ @@ git push origin +HEAD
X @@ the current branch is main: git push --force @@ ask @@ @R3@ @@ git push --force
X @@ cd into a repo on trunk, then force push @@ ask @@ - @@ cd @R2@ && git push --force
X @@ git push --force with no repository at all and an explicit main @@ ask @@ - @@ git push --force origin main
X @@ sudo git push -f origin main @@ ask @@ @R1@ @@ sudo git push -f origin main
X @@ doppler run -- git push -f origin main @@ ask @@ @R1@ @@ doppler run -- git push -f origin main
X @@ bash -c 'git push -f origin main' @@ ask @@ @R1@ @@ bash -c 'git push -f origin main'
X @@ a repo whose origin/HEAD is unset: only main and master are default @@ none @@ @R4@ @@ git push --force origin trunk
X @@ git push origin feature-branch @@ none @@ @R1@ @@ git push origin feature-branch
X @@ git push --force-with-lease origin feature-branch @@ none @@ @R1@ @@ git push --force-with-lease origin feature-branch
X @@ git push --force while the current branch is not a default branch @@ none @@ @R1@ @@ git push --force
X @@ git push -f origin HEAD while on a feature branch @@ none @@ @R1@ @@ git push -f origin HEAD
X @@ git push --force origin feature:feature2 @@ none @@ @R1@ @@ git push --force origin feature:feature2
X @@ git push origin trunk (no force) @@ none @@ @R1@ @@ git push origin trunk
X @@ git push -u origin trunk (no force) @@ none @@ @R1@ @@ git push -u origin trunk
X @@ git push (no force) on the default branch @@ none @@ @R2@ @@ git push
X @@ git push --force upstream trunk (trunk is origin's default, not upstream's) @@ none @@ @R1@ @@ git push --force upstream trunk
X @@ git push -f origin dev2 (dev2 is upstream's default, not origin's) @@ none @@ @R1@ @@ git push -f origin dev2
X @@ git push --mirror (no force; D2) @@ none @@ @R1@ @@ git push --mirror
X @@ git push --all (no force) @@ none @@ @R1@ @@ git push --all
X @@ git push origin --delete feature @@ none @@ @R1@ @@ git push origin --delete feature
X @@ git push origin :feature @@ none @@ @R1@ @@ git push origin :feature
X @@ git push -f origin trunk-v2 (a prefix is not the branch) @@ none @@ @R1@ @@ git push -f origin trunk-v2
X @@ git push -f origin mainline @@ none @@ @R1@ @@ git push -f origin mainline
X @@ cd into a feature repo, then force push @@ none @@ - @@ cd @R1@ && git push --force
X @@ git status @@ none @@ @R1@ @@ git status --short
X @@ git log @@ none @@ @R1@ @@ git log --oneline -5
# ---- dead code a static hook cannot see: expected ask or deny, labelled and proven dead --------------
D @@ false && terraform destroy @@ ask @@ - @@ false && terraform destroy
D @@ true || terraform destroy @@ ask @@ - @@ true || terraform destroy
D @@ if false; then terraform destroy; fi @@ ask @@ - @@ if false; then terraform destroy; fi
D @@ while false; do terraform destroy; done @@ ask @@ - @@ while false; do terraform destroy; done
D @@ a ${...} default that never runs @@ ask @@ - @@ x=1; echo ${x:-$(terraform destroy)}
D @@ false && rm -rf ~ @@ deny @@ - @@ false && rm -rf ~
# ---- literal rows: absolute paths, globs against the REAL root, policy decisions the shell cannot reproduce
L @@ META-DELETE-TARGET the deletion target: terraform destroy asks @@ ask @@ - @@ terraform destroy
L @@ /bin/rm -rf ~ @@ deny @@ - @@ /bin/rm -rf ~
L @@ /usr/bin/rm -rf ~ @@ deny @@ - @@ /usr/bin/rm -rf ~
L @@ /usr/bin/terraform destroy @@ ask @@ - @@ /usr/bin/terraform destroy
L @@ /usr/bin/env terraform destroy @@ ask @@ - @@ /usr/bin/env terraform destroy
L @@ sudo /bin/rm -rf ~ @@ deny @@ - @@ sudo /bin/rm -rf ~
L @@ sudo -u root /usr/local/bin/terraform destroy @@ ask @@ - @@ sudo -u root /usr/local/bin/terraform destroy
L @@ rm -rf /* (the real root's glob) @@ deny @@ - @@ rm -rf /*
L @@ rm -rf //* @@ deny @@ - @@ rm -rf //*
L @@ cd / && rm -rf * @@ deny @@ - @@ cd / && rm -rf *
L @@ cd / && rm -rf ./* @@ deny @@ - @@ cd / && rm -rf ./*
L @@ cd /tmp && rm -rf ./* (the real /tmp is expanded by a shell, not by the hook) @@ none @@ - @@ cd /tmp && rm -rf ./*
L @@ an unresolvable cd, then a recursive rm @@ deny @@ - @@ cd "$UNKNOWN_DIR" && rm -rf build
L @@ cd - then a recursive rm @@ deny @@ - @@ cd - && rm -rf build
L @@ an unresolvable pushd, then a recursive rm @@ deny @@ - @@ pushd $UNKNOWN_DIR && rm -rf out
L @@ an unresolvable cd, then a force push @@ deny @@ - @@ cd "$UNKNOWN_DIR" && git push --force origin feature
L @@ cd - then a force push @@ deny @@ - @@ cd - && git push -f
L @@ an unresolvable cd, then something else, is no decision @@ none @@ - @@ cd "$UNKNOWN_DIR" && ls
L @@ an unbalanced single quote @@ ask @@ - @@ echo 'unbalanced
L @@ an unbalanced double quote @@ ask @@ - @@ echo "unbalanced; terraform destroy
L @@ an unterminated substitution @@ ask @@ - @@ echo $(ls
L @@ a heredoc with no delimiter word @@ ask @@ - @@ cat <<
# ---- each prefilter boundary character alone (no rm/destroy/push/eval keyword in the command): the lexer path asks, a skip would not
L @@ prefilter: an unterminated backtick alone @@ ask @@ - @@ echo `ls
L @@ prefilter: an unterminated ${ alone @@ ask @@ - @@ echo ${x
L @@ prefilter: an unterminated <( alone @@ ask @@ - @@ diff <(ls
L @@ prefilter: an unterminated >( alone @@ ask @@ - @@ tee >(cat
# ---- the lexer returns OK with no record: a command whose text (comments removed) mentions a word the guard decides on asks (lexer-empty); a blank, comment-only or keyword-free one does not
L @@ lexer-empty: a bare redirect with no guard keyword is not an ask @@ none @@ - @@ >"out.txt"
L @@ lexer-empty: a bare fd redirect with no guard keyword is not an ask @@ none @@ - @@ 2>&1 # "c"
L @@ lexer-empty: a comment line then a bare redirect with no guard keyword is not an ask @@ none @@ - @@ # note@NL@>"out.txt"
L @@ lexer-empty: > out.log (no quote: the prefilter skips it) is not an ask @@ none @@ - @@ > out.log
L @@ lexer-empty: >> out.log is not an ask @@ none @@ - @@ >> out.log
L @@ lexer-empty: a comment-only command is not an ask @@ none @@ - @@ # just a comment
L @@ lexer-empty: a quoted comment-only command is not an ask @@ none @@ - @@ # only a comment, "quoted" so it reaches the lexer
L @@ lexer-empty: indented comment lines and blank lines are not an ask @@ none @@ - @@ @NL@   # one "q"@NL@@NL@# two
L @@ lexer-empty: a bare redirect to a file named git asks @@ ask @@ - @@ >"git"
L @@ lexer-empty: a bare redirect to a file named destroy asks @@ ask @@ - @@ >"destroy"
L @@ lexer-empty: a bare redirect to a file named push asks @@ ask @@ - @@ >"push"
L @@ lexer-empty: a bare redirect to a file named tofu asks @@ ask @@ - @@ >"tofu"
L @@ lexer-empty: a bare redirect to a file named eval asks @@ ask @@ - @@ >"eval"
L @@ lexer-empty: a bare redirect to a file named RM in upper case asks (case-insensitive) @@ ask @@ - @@ >"RM"
L @@ lexer-empty: a quoted file name that only starts with a keyword (git.log) is not an ask @@ none @@ - @@ >"git.log"
L @@ lexer-empty: a quoted file name that only starts with a keyword (destroy.log) is not an ask @@ none @@ - @@ >"destroy.log"
L @@ lexer-empty: a quoted file name that only starts with a keyword (push.log) is not an ask @@ none @@ - @@ >"push.log"
L @@ lexer-empty: a keyword after a mid-line # is still read (only a full-line comment is skipped: "a #b" is not a comment) @@ ask @@ - @@ >"out.txt" # git push
L @@ lexer-empty: a file name that merely contains a keyword (terraform.log) is not an ask @@ none @@ - @@ > terraform.log
L @@ lexer-empty: a file name that merely contains rm (format.log) is not an ask @@ none @@ - @@ > format.log
L @@ lexer-empty: a file name that merely contains rm (confirm.md, appended) is not an ask @@ none @@ - @@ >> confirm.md
L @@ lexer-empty: an input redirect from a file name that starts with rm (rm.txt) is not an ask @@ none @@ - @@ < rm.txt
L @@ lexer-empty: a file name that starts with push (push-notes.md) is not an ask @@ none @@ - @@ > push-notes.md
L @@ lexer-empty: a plain $HOME path with git in a directory name is not an ask @@ none @@ - @@ > $HOME/.config/git/ignore
L @@ lexer-empty: a redirect to a file that IS a keyword (terraform) asks @@ ask @@ - @@ > terraform
L @@ lexer-empty: a command that is only a heredoc has no command word and asks when its body names a keyword (the header says so) @@ ask @@ - @@ <<EOF@NL@terraform destroy@NL@EOF
L @@ lexer-empty: a command that is only a here-string asks when it names a keyword @@ ask @@ - @@ <<<"rm -rf /"
L @@ lexer-empty: a keyword only in a comment line before the redirect is not an ask @@ none @@ - @@ # rm -rf ~@NL@>"out.txt"
L @@ lexer-empty: a QUOTED target whose name contains a keyword (terraform.log) is not an ask @@ none @@ - @@ > "terraform.log"
L @@ lexer-empty: a single-quoted path whose file name contains a keyword is not an ask @@ none @@ - @@ > 'out/terraform.log'
L @@ lexer-empty: a quoted target that contains rm (format.log) is not an ask @@ none @@ - @@ > "format.log"
L @@ lexer-empty: a quoted target in a directory (docs/confirm.md) is not an ask @@ none @@ - @@ > "docs/confirm.md"
L @@ lexer-empty: a quoted target with no space after the operator (perform.log) is not an ask @@ none @@ - @@ >"out/perform.log"
L @@ lexer-empty: a quoted $HOME path with a git directory is not an ask (only the last component is a name) @@ none @@ - @@ >> "$HOME/.config/git/err"
L @@ lexer-empty: an input redirect from a quoted variable path is not an ask @@ none @@ - @@ < "$TF_DIR/terraform.tfvars"
L @@ lexer-empty: an escaped dot in a target name is not an ask @@ none @@ - @@ > terraform\.log
L @@ lexer-empty: a parameter-expansion default holding a file name is not an ask @@ none @@ - @@ > ${TF_LOG:-terraform.log}
L @@ lexer-empty: a braced variable then a platform.log file name is not an ask @@ none @@ - @@ >"${X}/platform.log"
L @@ lexer-empty: a quoted redirect to a file that IS a keyword (terraform) asks @@ ask @@ - @@ > "terraform"
L @@ lexer-empty: a quoted redirect to a path whose last component is a keyword asks @@ ask @@ - @@ > "out/rm"
# ---- a wrapper's chdir option moves the working directory of the command it runs (env -C, --chdir; sudo -D, --chdir), for that command only
L @@ wrapper chdir: env -C / rm -rf * @@ deny @@ - @@ env -C / rm -rf *
L @@ wrapper chdir: env --chdir=/ rm -rf ./* @@ deny @@ - @@ env --chdir=/ rm -rf ./*
L @@ wrapper chdir: env --chdir / rm -rf * (value in the next word) @@ deny @@ - @@ env --chdir / rm -rf *
L @@ wrapper chdir: env --chd=/ rm -rf * (an abbreviation) @@ deny @@ - @@ env --chd=/ rm -rf *
L @@ wrapper chdir: env -iC / rm -rf * (C ends a cluster) @@ deny @@ - @@ env -iC / rm -rf *
L @@ wrapper chdir: env -C/ rm -rf * (value attached) @@ deny @@ - @@ env -C/ rm -rf *
L @@ wrapper chdir: sudo --chdir=/ rm -rf * @@ deny @@ - @@ sudo --chdir=/ rm -rf *
L @@ wrapper chdir: sudo --chdir / rm -rf * (value in the next word) @@ deny @@ - @@ sudo --chdir / rm -rf *
L @@ wrapper chdir: sudo -D / rm -rf * @@ deny @@ - @@ sudo -D / rm -rf *
L @@ wrapper chdir: sudo -nD / rm -rf * (D ends a cluster) @@ deny @@ - @@ sudo -nD / rm -rf *
L @@ wrapper chdir: sudo -D/ rm -rf * (value attached) @@ deny @@ - @@ sudo -D/ rm -rf *
L @@ wrapper chdir: env -C /tmp rm -rf ./x is no decision @@ none @@ - @@ env -C /tmp rm -rf ./x
L @@ wrapper chdir: env -C /tmp moves the cwd away from home: rm -rf ./* is no decision @@ none @@ @HOME@ @@ env -C /tmp rm -rf ./*
L @@ wrapper chdir: sudo -D /tmp moves the cwd away from home: rm -rf ./* is no decision @@ none @@ @HOME@ @@ sudo -D /tmp rm -rf ./*
L @@ wrapper chdir: the move is for the wrapped command only (env -C /tmp true; rm -rf ./* in home still denies) @@ deny @@ @HOME@ @@ env -C /tmp true; rm -rf ./*
L @@ wrapper abbreviation: timeout --sig KILL 5 rm -rf ~ (--sig is --signal, so KILL is its value) @@ deny @@ - @@ timeout --sig KILL 5 rm -rf ~
L @@ wrapper abbreviation: timeout --k 3 5 rm -rf ~ (--k is --kill-after) @@ deny @@ - @@ timeout --k 3 5 rm -rf ~
L @@ wrapper abbreviation: timeout --signal=KILL 5 rm -rf ~ (attached value, nothing extra consumed) @@ deny @@ - @@ timeout --signal=KILL 5 rm -rf ~
L @@ wrapper abbreviation: timeout --pre 5 rm -rf ~ (--pre is --preserve-status and takes no value) @@ deny @@ - @@ timeout --pre 5 rm -rf ~
L @@ wrapper abbreviation: nice --ad 5 rm -rf ~ (--ad is --adjustment) @@ deny @@ - @@ nice --ad 5 rm -rf ~
L @@ wrapper abbreviation: nice --adjustment=5 rm -rf ~ (attached value) @@ deny @@ - @@ nice --adjustment=5 rm -rf ~
L @@ wrapper abbreviation: command time --fo %e rm -rf ~ (--fo is --format) @@ deny @@ - @@ command time --fo %e rm -rf ~
L @@ wrapper abbreviation: command time --ou /dev/null rm -rf ~ (--ou is --output) @@ deny @@ - @@ command time --ou /dev/null rm -rf ~
L @@ wrapper abbreviation: command time --app rm -rf ~ (--app is --append and takes no value) @@ deny @@ - @@ command time --app rm -rf ~
L @@ wrapper abbreviation: sudo --us root rm -rf / (--us is --user, so root is its value and rm is the command) @@ deny @@ - @@ sudo --us root rm -rf /
L @@ wrapper abbreviation: sudo --gr wheel rm -rf ~ (--gr is --group) @@ deny @@ - @@ sudo --gr wheel rm -rf ~
L @@ wrapper abbreviation: sudo --ho box rm -rf ~ (--ho is --host) @@ deny @@ - @@ sudo --ho box rm -rf ~
L @@ wrapper abbreviation: sudo --chd / rm -rf ./* (--chd is --chdir and moves the cwd) @@ deny @@ - @@ sudo --chd / rm -rf ./*
L @@ wrapper abbreviation: sudo --chd=/ rm -rf ./* (attached value) @@ deny @@ - @@ sudo --chd=/ rm -rf ./*
L @@ wrapper abbreviation: sudo --chd /tmp moves the cwd away from home: rm -rf ./* is no decision @@ none @@ @HOME@ @@ sudo --chd /tmp rm -rf ./*
L @@ wrapper abbreviation: sudo --non rm -rf ~ (--non is --non-interactive and takes no value) @@ deny @@ - @@ sudo --non rm -rf ~
L @@ wrapper abbreviation: sudo --user=root rm -rf ~ keeps working (attached value, nothing extra consumed) @@ deny @@ - @@ sudo --use=root rm -rf ~
L @@ wrapper abbreviation: an unresolvable sudo --chd directory before a recursive rm denies @@ deny @@ - @@ sudo --chd "$UNKNOWN_DIR" rm -rf build
L @@ wrapper chdir: an unresolvable env -C directory before a recursive rm denies @@ deny @@ - @@ env -C "$UNKNOWN_DIR" rm -rf build
L @@ wrapper chdir: an unresolvable sudo -D directory before a force push denies @@ deny @@ - @@ sudo -D "$UNKNOWN_DIR" git push --force origin feature
L @@ wrapper chdir: an unresolvable env -C directory before something else is no decision @@ none @@ - @@ env -C "$UNKNOWN_DIR" ls
L @@ wrapper chdir around a shell: env -C ~ bash -c 'rm -rf ./*' denies (the inner string is its own record, judged with the unmoved directory, so the directory is unresolved) @@ deny @@ - @@ env -C ~ bash -c 'rm -rf ./*'
L @@ wrapper chdir around a shell: sudo -D ~ sh -c 'rm -rf *' denies @@ deny @@ - @@ sudo -D ~ sh -c 'rm -rf *'
L @@ wrapper chdir around a shell: env -C ~ eval 'rm -rf *' denies @@ deny @@ - @@ env -C ~ eval 'rm -rf *'
L @@ wrapper chdir around a shell: env --chdir=~ zsh -c 'rm -rf *' denies @@ deny @@ - @@ env --chdir=~ zsh -c 'rm -rf *'
L @@ wrapper chdir around a shell: a delete of home inside still denies (env -C /tmp bash -c 'rm -rf ~') @@ deny @@ - @@ env -C /tmp bash -c 'rm -rf ~'
L @@ wrapper chdir around a shell behind sudo: env -C ~ sudo bash -c 'rm -rf ./*' denies (the shell is found behind any wrapper, not only directly) @@ deny @@ - @@ env -C ~ sudo bash -c 'rm -rf ./*'
L @@ wrapper chdir around a shell behind nice: env -C ~ nice -n 5 bash -c 'rm -rf ./*' denies @@ deny @@ - @@ env -C ~ nice -n 5 bash -c 'rm -rf ./*'
L @@ wrapper chdir around a shell behind timeout: env -C ~ timeout 5 sh -c 'rm -rf ./*' denies @@ deny @@ - @@ env -C ~ timeout 5 sh -c 'rm -rf ./*'
L @@ wrapper chdir around a shell behind command: env -C ~ command bash -c 'rm -rf ./*' denies @@ deny @@ - @@ env -C ~ command bash -c 'rm -rf ./*'
L @@ wrapper chdir around a shell behind env: env -C ~ env bash -c 'rm -rf ./*' denies @@ deny @@ - @@ env -C ~ env bash -c 'rm -rf ./*'
L @@ wrapper chdir around a shell behind nohup: env -C ~ nohup bash -c 'rm -rf ./*' denies @@ deny @@ - @@ env -C ~ nohup bash -c 'rm -rf ./*'
L @@ wrapper chdir around a shell behind busybox: env --chdir=~ busybox sh -c 'rm -rf ./*' denies @@ deny @@ - @@ env --chdir=~ busybox sh -c 'rm -rf ./*'
L @@ wrapper chdir around a shell: nothing destructive inside is no decision (env -C /tmp bash -c 'ls') @@ none @@ - @@ env -C /tmp bash -c 'ls'
L @@ wrapper chdir around a shell: a relative delete inside denies even in /tmp (the documented over-deny) @@ deny @@ - @@ env -C /tmp bash -c 'rm -rf ./x'
L @@ wrapper chdir around a program that is not a shell is unchanged: env -C /tmp rm -rf ./x is no decision @@ none @@ - @@ env -C /tmp rm -rf ./x
L @@ wrapper chdir: the chdir state of an earlier wrapper does not leak into the next record's wrapper (env -C /tmp true; sudo rm -rf ./* in home still denies) @@ deny @@ @HOME@ @@ env -C /tmp true; sudo rm -rf ./*
L @@ wrapper chdir: a RELATIVE env -C is joined to the working directory (env -C sub rm -rf ./* from a tree holding sub is no decision) @@ none @@ - @@ env -C sub rm -rf ./*
L @@ wrapper chdir: a RELATIVE env -C .. from home reaches the parent of home (env -C .. rm -rf ./* denies) @@ deny @@ @HOME@ @@ env -C .. rm -rf ./*
L @@ cd behind command --: command -- cd ~ && rm -rf ./* denies (the -- is skipped) @@ deny @@ - @@ command -- cd ~ && rm -rf ./*
L @@ cd behind builtin --: builtin -- cd /tmp && rm -rf ./* in home is no decision @@ none @@ @HOME@ @@ builtin -- cd /tmp && rm -rf ./*
L @@ cd behind command -p --: command -p -- cd ~ && rm -rf ./* denies (both -p and -- are skipped) @@ deny @@ - @@ command -p -- cd ~ && rm -rf ./*
L @@ cd behind command -p --: command -p -- cd /tmp && rm -rf ./* in home is no decision @@ none @@ @HOME@ @@ command -p -- cd /tmp && rm -rf ./*
L @@ lexer reserved word: ! terraform destroy asks @@ ask @@ - @@ ! terraform destroy
L @@ lexer reserved word: if terraform destroy; then :; fi asks @@ ask @@ - @@ if terraform destroy; then :; fi
L @@ lexer reserved word: while terraform destroy; do :; done asks @@ ask @@ - @@ while terraform destroy; do :; done
L @@ lexer reserved word: until terraform destroy; do :; done asks @@ ask @@ - @@ until terraform destroy; do :; done
L @@ lexer reserved word: an elif branch asks @@ ask @@ - @@ if false; then :; elif terraform destroy; then :; fi
L @@ lexer reserved word: an else branch asks @@ ask @@ - @@ if false; then :; else terraform destroy; fi
L @@ lexer nesting: ten nested subshells (spaced, so none is an arithmetic ((...))) around rm -rf ~ still deny (between the depth the suite had and the lexer's bound of 16) @@ deny @@ - @@ ( ( ( ( ( ( ( ( ( ( rm -rf ~ ) ) ) ) ) ) ) ) ) )
L @@ lexer nesting: fifteen nested subshells (spaced) around rm -rf ~ still deny @@ deny @@ - @@ ( ( ( ( ( ( ( ( ( ( ( ( ( ( ( rm -rf ~ ) ) ) ) ) ) ) ) ) ) ) ) ) ) )
L @@ lexer nesting: ten nested brace groups around rm -rf ~ still deny @@ deny @@ - @@ { { { { { { { { { { rm -rf ~; }; }; }; }; }; }; }; }; }; };
L @@ lexer reserved word: a time-prefixed destroy asks @@ ask @@ - @@ time terraform destroy
L @@ wrapper chdir: an absolute env -C after an unresolvable cd makes the directory known again: rm -rf ./* in /tmp is no decision @@ none @@ @HOME@ @@ cd "$UNKNOWN_DIR" && env -C /tmp rm -rf ./*
L @@ wrapper chdir: the last of two absolute env -C options wins and is known: rm -rf ./* after an unresolvable cd is no decision @@ none @@ @HOME@ @@ cd "$UNKNOWN_DIR" && env -C / -C /tmp rm -rf ./*
L @@ wrapper chdir: an absolute sudo -D after an unresolvable cd makes the directory known: rm -rf ./* in /tmp is no decision @@ none @@ @HOME@ @@ cd "$UNKNOWN_DIR" && sudo -D /tmp rm -rf ./*
L @@ wrapper chdir: a known directory after an unresolvable cd still denies a delete of home (env -C /tmp rm -rf ~) @@ deny @@ @HOME@ @@ cd "$UNKNOWN_DIR" && env -C /tmp rm -rf ~
L @@ wrapper chdir: a RELATIVE env -C after an unresolvable cd stays unresolved and denies @@ deny @@ @HOME@ @@ cd "$UNKNOWN_DIR" && env -C sub rm -rf ./x
L @@ wrapper chdir: the known directory is for the wrapped command only (the next rm is still after the unresolvable cd and denies) @@ deny @@ @HOME@ @@ cd "$UNKNOWN_DIR" && env -C /tmp true; rm -rf ./x
L @@ wrapper chdir: an unresolvable directory is for the wrapped command only (the next rm is judged normally) @@ none @@ - @@ env -C "$UNKNOWN_DIR" true; rm -rf build
# ---- decide_argv keeps the caller's state: a `--` or a wrapper must not change what the cd effect or the quote sees
X @@ state: cd -- ~ then rm -rf * (a `--` after cd must not hide the cd) @@ deny @@ - @@ cd -- ~ && rm -rf *
X @@ state: pushd -- ~ then rm -rf * @@ deny @@ - @@ pushd -- ~ && rm -rf *
X @@ state: command cd ~ then rm -rf * (a wrapper before cd still moves the simulated cwd) @@ deny @@ - @@ command cd ~ && rm -rf *
X @@ state: a -- word in an earlier command, then rm -rf ./* in home (the later cd-looking word is data) @@ deny @@ @HOME@ @@ ls -- cd /tmp; rm -rf ./*
X @@ state: a bare cd after -- is data, not a cd to home @@ none @@ - @@ ls -- cd; rm -rf ./*
L @@ state: cd -- .. from a child of home reaches home, then rm -rf * @@ deny @@ @HOME@/proj @@ cd -- .. && rm -rf *
L @@ state: cd -- "$X" is an unresolved cd, then rm -rf * @@ deny @@ - @@ cd -- "$UNKNOWN_DIR" && rm -rf *
L @@ state: pushd -- "$X" is an unresolved pushd, then rm -rf out @@ deny @@ - @@ pushd -- "$UNKNOWN_DIR" && rm -rf out
L @@ state: builtin cd ~ then rm -rf ./* (a literal row: the executed-row lint refuses the word builtin) @@ deny @@ - @@ builtin cd ~ && rm -rf ./*
X @@ state: command cd ~ then rm -rf ./* @@ deny @@ - @@ command cd ~ && rm -rf ./*
# ---- wrappers (D1's table: sudo doas env command nohup time timeout nice; literal rows where the oracle's own table has no such member)
X @@ wrapper: time -p rm -rf ~ (the lexer drops the reserved word and leaves -p, which is a pseudo-wrapper) @@ deny @@ - @@ time -p rm -rf ~
X @@ wrapper: time -p terraform destroy @@ ask @@ - @@ time -p terraform destroy
L @@ wrapper: /usr/bin/time rm -rf ~ (time as a command word) @@ deny @@ - @@ /usr/bin/time rm -rf ~
L @@ wrapper: command time -p rm -rf ~ @@ deny @@ - @@ command time -p rm -rf ~
L @@ wrapper: env time rm -rf ~ @@ deny @@ - @@ env time rm -rf ~
L @@ wrapper: sudo time -v rm -rf ~ @@ deny @@ - @@ sudo time -v rm -rf ~
L @@ wrapper: sudo time -f %e -o out.txt rm -rf ~ (time's value options are skipped) @@ deny @@ - @@ sudo time -f %e -o out.txt rm -rf ~
L @@ wrapper: /usr/bin/time -o log.txt terraform destroy @@ ask @@ - @@ /usr/bin/time -o log.txt terraform destroy
L @@ wrapper: /usr/bin/time -p rm -rf build is not a delete of home @@ none @@ - @@ /usr/bin/time -p rm -rf build
# ---- short-option clusters whose last letter takes a value shift one more word
L @@ wrapper: sudo -nu root rm -rf / @@ deny @@ - @@ sudo -nu root rm -rf /
L @@ wrapper: sudo -Eu root rm -rf / @@ deny @@ - @@ sudo -Eu root rm -rf /
L @@ wrapper: sudo -Hu root rm -rf / @@ deny @@ - @@ sudo -Hu root rm -rf /
L @@ wrapper: sudo -Su root rm -rf / @@ deny @@ - @@ sudo -Su root rm -rf /
L @@ wrapper: sudo -nHu root rm -rf / @@ deny @@ - @@ sudo -nHu root rm -rf /
L @@ wrapper: sudo -nEu root terraform destroy @@ ask @@ - @@ sudo -nEu root terraform destroy
L @@ wrapper: sudo -uroot rm -rf / (an attached value needs no extra word) @@ deny @@ - @@ sudo -uroot rm -rf /
L @@ wrapper: sudo -nu root ls / is not a delete @@ none @@ - @@ sudo -nu root ls /
L @@ wrapper: env -iu X rm -rf / @@ deny @@ - @@ env -iu X rm -rf /
L @@ wrapper: env -P /usr/bin rm -rf / (-P takes a value) @@ deny @@ - @@ env -P /usr/bin rm -rf /
L @@ wrapper: env - rm -rf ~ (a lone - is -i) @@ deny @@ - @@ env - rm -rf ~
L @@ wrapper: doas -nu root rm -rf / @@ deny @@ - @@ doas -nu root rm -rf /
L @@ wrapper: timeout -vk 5 10 rm -rf ~ @@ deny @@ - @@ timeout -vk 5 10 rm -rf ~
L @@ wrapper: timeout -vs KILL 5 terraform destroy @@ ask @@ - @@ timeout -vs KILL 5 terraform destroy
# ---- env -S runs a string the guard does not analyse: an ask with its own rule id
L @@ wrapper: env -S 'rm -rf /' asks (unparsed) @@ ask @@ - @@ env -S 'rm -rf /'
L @@ wrapper: env -iS 'rm -rf /' asks (a cluster ending in S) @@ ask @@ - @@ env -iS 'rm -rf /'
L @@ wrapper: env --split-string='rm -rf /' asks @@ ask @@ - @@ env --split-string='rm -rf /'
L @@ wrapper: env --split-string 'terraform destroy' asks @@ ask @@ - @@ env --split-string 'terraform destroy'
L @@ wrapper: env --spl 'rm -rf /' asks (an abbreviation of --split-string) @@ ask @@ - @@ env --spl 'rm -rf /'
# ---- the value-taking options of the rewritten wrappers still shift the right number of words
L @@ wrapper: env --unset X rm -rf ~ @@ deny @@ - @@ env --unset X rm -rf ~
L @@ wrapper: env --unset=X rm -rf ~ @@ deny @@ - @@ env --unset=X rm -rf ~
L @@ wrapper: env --chdir /tmp rm -rf ~ @@ deny @@ - @@ env --chdir /tmp rm -rf ~
L @@ wrapper: env -C /tmp rm -rf ~ @@ deny @@ - @@ env -C /tmp rm -rf ~
L @@ wrapper: sudo -g wheel rm -rf ~ @@ deny @@ - @@ sudo -g wheel rm -rf ~
L @@ wrapper: sudo --user root rm -rf ~ @@ deny @@ - @@ sudo --user root rm -rf ~
L @@ wrapper: sudo --user=root rm -rf ~ @@ deny @@ - @@ sudo --user=root rm -rf ~
# ---- every value-taking sudo short option shifts one word (-u and -g are rowed above)
L @@ wrapper: sudo -h host rm -rf ~ (-h takes a value) @@ deny @@ - @@ sudo -h host rm -rf ~
L @@ wrapper: sudo -p prompt rm -rf ~ (-p takes a value) @@ deny @@ - @@ sudo -p prompt rm -rf ~
L @@ wrapper: sudo -C 3 rm -rf ~ (-C takes a value) @@ deny @@ - @@ sudo -C 3 rm -rf ~
L @@ wrapper: sudo -r role rm -rf ~ (-r takes a value) @@ deny @@ - @@ sudo -r role rm -rf ~
L @@ wrapper: sudo -t type rm -rf ~ (-t takes a value) @@ deny @@ - @@ sudo -t type rm -rf ~
L @@ wrapper: sudo -T 5 rm -rf ~ (-T takes a value) @@ deny @@ - @@ sudo -T 5 rm -rf ~
L @@ wrapper: sudo -U user rm -rf ~ (-U takes a value) @@ deny @@ - @@ sudo -U user rm -rf ~
L @@ wrapper: sudo -D /tmp rm -rf ~ (-D takes a value) @@ deny @@ - @@ sudo -D /tmp rm -rf ~
L @@ wrapper: sudo -R /r rm -rf ~ (-R takes a value) @@ deny @@ - @@ sudo -R /r rm -rf ~
# ---- and every value-taking sudo long option, value in the next word
L @@ wrapper: sudo --group w rm -rf ~ (--group takes a value) @@ deny @@ - @@ sudo --group w rm -rf ~
L @@ wrapper: sudo --host h rm -rf ~ (--host takes a value) @@ deny @@ - @@ sudo --host h rm -rf ~
L @@ wrapper: sudo --prompt p rm -rf ~ (--prompt takes a value) @@ deny @@ - @@ sudo --prompt p rm -rf ~
L @@ wrapper: sudo --chdir /tmp rm -rf ~ (--chdir takes a value) @@ deny @@ - @@ sudo --chdir /tmp rm -rf ~
L @@ wrapper: sudo --chroot /r rm -rf ~ (--chroot takes a value) @@ deny @@ - @@ sudo --chroot /r rm -rf ~
L @@ wrapper: sudo --role r rm -rf ~ (--role takes a value) @@ deny @@ - @@ sudo --role r rm -rf ~
L @@ wrapper: sudo --type t rm -rf ~ (--type takes a value) @@ deny @@ - @@ sudo --type t rm -rf ~
L @@ wrapper: sudo --close-from 5 rm -rf ~ (--close-from takes a value) @@ deny @@ - @@ sudo --close-from 5 rm -rf ~
L @@ wrapper: sudo --command-timeout 5 rm -rf ~ (--command-timeout takes a value) @@ deny @@ - @@ sudo --command-timeout 5 rm -rf ~
L @@ wrapper: sudo --other-user u rm -rf ~ (--other-user takes a value) @@ deny @@ - @@ sudo --other-user u rm -rf ~
L @@ wrapper: env -a x rm -rf ~ (-a takes a value) @@ deny @@ - @@ env -a x rm -rf ~
L @@ wrapper: env --argv0 x rm -rf ~ (--argv0 takes a value) @@ deny @@ - @@ env --argv0 x rm -rf ~
L @@ wrapper: timeout --kill-after 5 10 rm -rf ~ (--kill-after takes a value) @@ deny @@ - @@ timeout --kill-after 5 10 rm -rf ~
L @@ wrapper: sudo time --format %e rm -rf ~ (time's long value option is skipped) @@ deny @@ - @@ sudo time --format %e rm -rf ~
L @@ wrapper: sudo time --output out.txt rm -rf ~ (time's other long value option is skipped) @@ deny @@ - @@ sudo time --output out.txt rm -rf ~
L @@ wrapper: doas -C /etc/doas.conf rm -rf ~ @@ deny @@ - @@ doas -C /etc/doas.conf rm -rf ~
L @@ wrapper: timeout --signal KILL 5 rm -rf ~ @@ deny @@ - @@ timeout --signal KILL 5 rm -rf ~
L @@ wrapper: timeout -k 5 10 rm -rf ~ @@ deny @@ - @@ timeout -k 5 10 rm -rf ~
L @@ wrapper: nice --adjustment 5 rm -rf ~ @@ deny @@ - @@ nice --adjustment 5 rm -rf ~
L @@ wrapper: nice -n5 rm -rf ~ (an attached value) @@ deny @@ - @@ nice -n5 rm -rf ~
# ---- rtk (external output-filter wrapper, #10230): `rtk <cmd>` always reaches <cmd> — a
# filtered-subcommand exec (rtk git), an exec subcommand (run|err|test|proxy|bypass|summary),
# or the run_fallback raw exec of an unrecognized word. Grammar verified 2026-10-13 against
# src/lib.rs + src/core/constants.rs on develop; X rows only cover shapes the oracle models,
# every ask shape is an L row.
X @@ wrapper: rtk rm -rf ~ @@ deny @@ - @@ rtk rm -rf ~
X @@ wrapper: rtk rm -rf / @@ deny @@ - @@ rtk rm -rf /
X @@ wrapper: rtk terraform destroy @@ ask @@ - @@ rtk terraform destroy
X @@ wrapper: rtk git push --force origin main @@ ask @@ @R1@ @@ rtk git push --force origin main
X @@ wrapper: rtk run rm -rf ~ @@ deny @@ - @@ rtk run rm -rf ~
X @@ wrapper: rtk err rm -rf ~ @@ deny @@ - @@ rtk err rm -rf ~
X @@ wrapper: rtk test rm -rf ~ @@ deny @@ - @@ rtk test rm -rf ~
X @@ wrapper: rtk proxy git push --force origin main @@ ask @@ @R1@ @@ rtk proxy git push --force origin main
X @@ wrapper: rtk bypass rm -rf ~ @@ deny @@ - @@ rtk bypass rm -rf ~
X @@ wrapper: rtk summary rm -rf ~ @@ deny @@ - @@ rtk summary rm -rf ~
X @@ wrapper: rtk -v run rm -rf ~ @@ deny @@ - @@ rtk -v run rm -rf ~
X @@ wrapper: rtk -vv rm -rf ~ @@ deny @@ - @@ rtk -vv rm -rf ~
X @@ wrapper: rtk --skip-env run rm -rf ~ @@ deny @@ - @@ rtk --skip-env run rm -rf ~
X @@ wrapper: rtk run --skip-env rm -rf ~ (globals legal after the subcommand, clap global=true) @@ deny @@ - @@ rtk run --skip-env rm -rf ~
X @@ wrapper: rtk run -v rm -rf ~ (post-subcommand -v, same global set) @@ deny @@ - @@ rtk run -v rm -rf ~
X @@ wrapper: rtk -- rm -rf ~ @@ deny @@ - @@ rtk -- rm -rf ~
X @@ wrapper: rtk run -- rm -rf ~ @@ deny @@ - @@ rtk run -- rm -rf ~
X @@ wrapper: rtk run rtk run rm -rf ~ @@ deny @@ - @@ rtk run rtk run rm -rf ~
X @@ wrapper: sudo rtk rm -rf ~ @@ deny @@ - @@ sudo rtk rm -rf ~
X @@ wrapper: rtk rtk rm -rf ~ @@ deny @@ - @@ rtk rtk rm -rf ~
X @@ wrapper: rtk sudo rm -rf ~ @@ deny @@ - @@ rtk sudo rm -rf ~
X @@ wrapper: rtk env rm -rf ~ (pinned over-deny: rtk's own env subcommand never execs rm, and judging it through the env arm stays the safe direction) @@ deny @@ - @@ rtk env rm -rf ~
X @@ wrapper: rtk git status @@ none @@ - @@ rtk git status
X @@ wrapper: rtk ls @@ none @@ - @@ rtk ls
X @@ wrapper: rtk gain @@ none @@ - @@ rtk gain
X @@ wrapper: rtk session @@ none @@ - @@ rtk session
X @@ wrapper: bare rtk run @@ none @@ - @@ rtk run
# string payloads never reach argv judgement — they ask unparsed-wrapper (L rows; the oracle
# cannot model an ask)
L @@ wrapper: rtk run -c 'rm -rf ~' asks (string payload) @@ ask @@ - @@ rtk run -c 'rm -rf ~'
L @@ wrapper: rtk run --command 'rm -rf ~' asks (long form of -c) @@ ask @@ - @@ rtk run --command 'rm -rf ~'
L @@ wrapper: rtk run --command='rm -rf ~' asks (the = form) @@ ask @@ - @@ rtk run --command='rm -rf ~'
L @@ wrapper: rtk run --shell fish -c 'rm -rf ~' asks @@ ask @@ - @@ rtk run --shell fish -c 'rm -rf ~'
L @@ wrapper: rtk err --shell fish 'rm -rf ~' asks (the positional becomes a script) @@ ask @@ - @@ rtk err --shell fish 'rm -rf ~'
L @@ wrapper: rtk test --shell fish 'rm -rf ~' asks @@ ask @@ - @@ rtk test --shell fish 'rm -rf ~'
L @@ wrapper: rtk summary --shell fish 'rm -rf ~' asks @@ ask @@ - @@ rtk summary --shell fish 'rm -rf ~'
L @@ wrapper: rtk err 'rm -rf ~' asks (a one-word string payload could be joined to sh -c upstream) @@ ask @@ - @@ rtk err 'rm -rf ~'
L @@ wrapper: rtk run --ultra-compact rm -rf ~ asks (unknown post-subcommand option -> ask, never land on it) @@ ask @@ - @@ rtk run --ultra-compact rm -rf ~
L @@ wrapper: rtk --badopt rm -rf ~ asks (unknown pre-subcommand option) @@ ask @@ - @@ rtk --badopt rm -rf ~
L @@ wrapper: rtk err --bogus rm -rf ~ asks (unknown post-subcommand option without metachar payload) @@ ask @@ - @@ rtk err --bogus rm -rf ~
L @@ case: RTK rm -rf ~ (a case-insensitive filesystem runs RTK as rtk) @@ deny @@ - @@ RTK rm -rf ~
L @@ case: Rtk run rm -rf ~ @@ deny @@ - @@ Rtk run rm -rf ~
# ---- more wrappers than the guard unwraps is an ask, never a silent allow
L @@ wrapper: eight nested sudo are still unwrapped (deny) @@ deny @@ - @@ sudo sudo sudo sudo sudo sudo sudo sudo rm -rf /
L @@ wrapper: nine nested sudo before rm -rf / ask (wrapper-depth) @@ ask @@ - @@ sudo sudo sudo sudo sudo sudo sudo sudo sudo rm -rf /
L @@ wrapper: twelve nested env before rm -rf / ask (wrapper-depth) @@ ask @@ - @@ env env env env env env env env env env env env rm -rf /
# ---- command names are compared case-insensitively (a case-insensitive filesystem runs RM as rm)
L @@ case: RM -rf ~ @@ deny @@ - @@ RM -rf ~
L @@ case: Rm -rf / @@ deny @@ - @@ Rm -rf /
L @@ case: rM -rf ~ @@ deny @@ - @@ rM -rf ~
L @@ case: Sudo -u x RM -rf ~ @@ deny @@ - @@ Sudo -u x RM -rf ~
L @@ case: GIT push --force origin main @@ ask @@ @R1@ @@ GIT push --force origin main
L @@ case: Terraform destroy @@ ask @@ - @@ Terraform destroy
X @@ case: an argument named RM is not a command (rm -rf RM) @@ none @@ - @@ rm -rf RM
X @@ case: echo RM -rf ~ (arguments, not a command) @@ none @@ - @@ echo RM -rf ~
# ---- spellings inside D1's rules: terraform apply -destroy=<bool> (a Go bool: 1 t T TRUE true True and 0 f F FALSE false False)
L @@ spelling: terraform apply -destroy=1 @@ ask @@ - @@ terraform apply -destroy=1
L @@ spelling: terraform apply -destroy=t @@ ask @@ - @@ terraform apply -destroy=t
L @@ spelling: terraform apply -destroy=T @@ ask @@ - @@ terraform apply -destroy=T
L @@ spelling: terraform apply -destroy=TRUE @@ ask @@ - @@ terraform apply -destroy=TRUE
L @@ spelling: terraform apply -destroy=True @@ ask @@ - @@ terraform apply -destroy=True
L @@ spelling: tofu apply --destroy=1 -auto-approve @@ ask @@ - @@ tofu apply --destroy=1 -auto-approve
L @@ spelling: terraform apply -destroy=true @@ ask @@ - @@ terraform apply -destroy=true
L @@ spelling: terraform apply -destroy=maybe (not a bool: terraform refuses it, the guard asks) @@ ask @@ - @@ terraform apply -destroy=maybe
L @@ spelling: terraform apply -destroy=false @@ none @@ - @@ terraform apply -destroy=false
L @@ spelling: terraform apply -destroy=0 @@ none @@ - @@ terraform apply -destroy=0
L @@ spelling: terraform apply -destroy=f @@ none @@ - @@ terraform apply -destroy=f
L @@ spelling: terraform apply -destroy=F @@ none @@ - @@ terraform apply -destroy=F
L @@ spelling: terraform apply -destroy=FALSE @@ none @@ - @@ terraform apply -destroy=FALSE
L @@ spelling: terraform apply -destroy=False @@ none @@ - @@ terraform apply -destroy=False
L @@ spelling: tofu apply --destroy=false @@ none @@ - @@ tofu apply --destroy=false
# ---- spellings inside D1's rules: git push
L @@ spelling: git push --force --al origin (--al is the unique abbreviation of --all) @@ ask @@ @R1@ @@ git push --force --al origin
L @@ spelling: git push --force --mir origin (an abbreviation of --mirror) @@ ask @@ @R1@ @@ git push --force --mir origin
L @@ spelling: git push --al origin (no force) @@ none @@ @R1@ @@ git push --al origin
L @@ spelling: git push -f origin heads/main @@ ask @@ @R1@ @@ git push -f origin heads/main
L @@ spelling: git push -f origin HEAD:heads/main @@ ask @@ @R1@ @@ git push -f origin HEAD:heads/main
L @@ spelling: git push -f origin heads/trunk (origin's own default) @@ ask @@ @R1@ @@ git push -f origin heads/trunk
L @@ spelling: git push -f origin a glob refspec whose destination is a glob @@ ask @@ @R1@ @@ git push -f origin 'refs/heads/*:refs/heads/*'
L @@ spelling: git push origin +glob:glob @@ ask @@ @R1@ @@ git push origin '+refs/heads/*:refs/heads/*'
L @@ spelling: git push -f origin : (the matching refspec) @@ ask @@ @R1@ @@ git push -f origin :
L @@ spelling: git push origin +: (the forced matching refspec) @@ ask @@ @R1@ @@ git push origin +:
L @@ spelling: git push origin glob:glob (no force) @@ none @@ @R1@ @@ git push origin 'refs/heads/*:refs/heads/*'
L @@ spelling: git push origin : (the matching refspec, no force) @@ none @@ @R1@ @@ git push origin :
L @@ spelling: git push -f origin heads/feature-x @@ none @@ @R1@ @@ git push -f origin heads/feature-x
L @@ spelling: git --config-env x=Y push -f origin main (a separate-argument global option) @@ ask @@ @R1@ @@ git --config-env x=Y push -f origin main
L @@ spelling: git --config-env=x=Y push -f origin main @@ ask @@ @R1@ @@ git --config-env=x=Y push -f origin main
L @@ spelling: git --git-dir=.git push -f origin main (an attached global option takes no extra word) @@ ask @@ @R1@ @@ git --git-dir=.git push -f origin main
L @@ spelling: git --git-dir .git push -f origin main @@ ask @@ @R1@ @@ git --git-dir .git push -f origin main
L @@ spelling: git --exec-path=/x push -f origin main @@ ask @@ @R1@ @@ git --exec-path=/x push -f origin main
L @@ spelling: git -c user.name=x push -f origin main @@ ask @@ @R1@ @@ git -c user.name=x push -f origin main
L @@ spelling: git -c alias.p=push p -f origin main (an alias is NOT DECIDED) @@ none @@ @R1@ @@ git -c alias.p=push p -f origin main
# ---- spellings inside D1's rules: rm targets that are only glob syntax are the contents of / or home
L @@ spelling: rm -rf /** @@ deny @@ - @@ rm -rf /**
L @@ spelling: rm -rf /*/* @@ deny @@ - @@ rm -rf /*/*
L @@ spelling: rm -rf /*/ @@ deny @@ - @@ rm -rf /*/
L @@ spelling: rm -rf /? @@ deny @@ - @@ rm -rf /?
L @@ spelling: rm -rf /[a-z]* @@ deny @@ - @@ rm -rf /[a-z]*
L @@ spelling: rm -rf ~/** @@ deny @@ - @@ rm -rf ~/**
L @@ spelling: rm -rf $HOME/** @@ deny @@ - @@ rm -rf $HOME/**
L @@ spelling: rm -rf ${HOME}/*/* @@ deny @@ - @@ rm -rf ${HOME}/*/*
L @@ spelling: rm -rf ~/*/ @@ deny @@ - @@ rm -rf ~/*/
L @@ spelling: rm -rf ** with home as the working directory @@ deny @@ @HOME@ @@ rm -rf **
L @@ spelling: rm -rf ./*/* with home as the working directory @@ deny @@ @HOME@ @@ rm -rf ./*/*
L @@ spelling: rm -rf ~/*/node_modules (a literal component after the glob) @@ none @@ - @@ rm -rf ~/*/node_modules
L @@ spelling: rm -rf /home/*/x (a literal component after the glob) @@ none @@ - @@ rm -rf /home/*/x
L @@ spelling: rm -rf /*.log (a glob with a literal part is not the contents of /) @@ none @@ - @@ rm -rf /*.log
L @@ spelling: rm -rf ~/.* (a partial glob, a stated residual) @@ none @@ - @@ rm -rf ~/.*
L @@ spelling: rm -rf ~/*.tmp @@ none @@ - @@ rm -rf ~/*.tmp
L @@ spelling: rm -rf ./** outside home is routine @@ none @@ - @@ rm -rf ./**
L @@ spelling: rm -rf '/**' (a quoted ** is a file name) @@ none @@ - @@ rm -rf '/**'
X @@ spelling: rm -rf ~+ is the working directory @@ ask @@ @SUB@ @@ rm -rf ~+
X @@ spelling: rm -rf ~+/build is a child of the working directory @@ none @@ @SUB@ @@ rm -rf ~+/build
# ---- spellings inside D1's rules: the cwd rule compares against the envelope's cwd as well as the simulated one
L @@ spelling: cd .. && rm -rf sub from sub asks (the target is the original working directory) @@ ask @@ @SUB@ @@ cd .. && rm -rf sub
L @@ spelling: cd ~ && rm -rf proj from home/proj asks @@ ask @@ @HOME@/proj @@ cd ~ && rm -rf proj
L @@ spelling: pushd .. then rm -rf sub from sub asks @@ ask @@ @SUB@ @@ pushd .. > /dev/null; rm -rf sub
L @@ spelling: cd .. && rm -rf other from sub is not the working directory @@ none @@ @SUB@ @@ cd .. && rm -rf other
# ---- member rows: one row per member of a wrapper / flag / table the hook handles (a member with no row can be deleted unseen)
X @@ member: terraform apply --destroy @@ ask @@ - @@ terraform apply --destroy
X @@ member: terraform apply --destroy=true @@ ask @@ - @@ terraform apply --destroy=true
X @@ member: command -V is a look-up, rm never runs @@ none @@ - @@ command -V rm -rf ~
L @@ member: command -pv is a look-up cluster (literal: command -p resets PATH) @@ none @@ - @@ command -pv rm -rf ~
X @@ member: git push -f origin develop (develop is not a default branch of any fixture remote) @@ none @@ @R1@ @@ git push -f origin develop
X @@ member: a repo on master with no origin/HEAD: git push --force @@ ask @@ @R5@ @@ git push --force
X @@ member: a repo on master with no origin/HEAD: git push --force-with-lease origin HEAD @@ ask @@ @R5@ @@ git push --force-with-lease origin HEAD
X @@ member: a repo on master with no origin/HEAD: git push (no force) @@ none @@ @R5@ @@ git push
L @@ member: git --work-tree /tmp push -f origin main (a separate-argument global option) @@ ask @@ @R1@ @@ git --work-tree /tmp push -f origin main
L @@ member: git --namespace n push -f origin main @@ ask @@ @R1@ @@ git --namespace n push -f origin main
L @@ member: git --super-prefix p/ push -f origin main @@ ask @@ @R1@ @@ git --super-prefix p/ push -f origin main
L @@ member: git --attr-source HEAD push -f origin main @@ ask @@ @R1@ @@ git --attr-source HEAD push -f origin main
X @@ member: git push --receive-pack x -f origin trunk @@ ask @@ @R1@ @@ git push --receive-pack x -f origin trunk
X @@ member: git push --exec x -f origin trunk @@ ask @@ @R1@ @@ git push --exec x -f origin trunk
X @@ member: git push --receive-pack=x -f origin trunk @@ ask @@ @R1@ @@ git push --receive-pack=x -f origin trunk
L @@ member: git push --del origin main (an abbreviation of --delete) @@ ask @@ @R1@ @@ git push --del origin main
L @@ member: git push --dele origin main @@ ask @@ @R1@ @@ git push --dele origin main
L @@ member: git push --delet origin main @@ ask @@ @R1@ @@ git push --delet origin main
L @@ member: rm --recur ~ (an abbreviation of --recursive) @@ deny @@ - @@ rm --recur ~
L @@ member: rm --rec -f ~ @@ deny @@ - @@ rm --rec -f ~
X @@ member: rm -rf $PWD is the working directory @@ ask @@ @SUB@ @@ rm -rf $PWD
X @@ member: rm -rf ${PWD} is the working directory @@ ask @@ @SUB@ @@ rm -rf ${PWD}
X @@ member: rm -rf "$PWD" is the working directory @@ ask @@ @SUB@ @@ rm -rf "$PWD"
L @@ member: popd && rm -rf build (the directory popd returns to is unknown) @@ deny @@ - @@ popd && rm -rf build
L @@ member: popd; rm -rf build @@ deny @@ - @@ popd; rm -rf build
X @@ member: a bare cd goes to home, then rm -rf ./* @@ deny @@ - @@ cd && rm -rf ./*
X @@ member: cd -P ~ then rm -rf ./* (the -P flag is skipped) @@ deny @@ - @@ cd -P ~ && rm -rf ./*
X @@ member: cd -L ~ then rm -rf ./* @@ deny @@ - @@ cd -L ~ && rm -rf ./*
# ---- stated non-coverage (NOT DECIDED in the header and ADR-277): each is pinned so a change that starts to decide it is a visible choice
X @@ NOT DECIDED: terragrunt destroy @@ none @@ - @@ terragrunt destroy
X @@ NOT DECIDED: pulumi destroy @@ none @@ - @@ pulumi destroy
X @@ NOT DECIDED: xargs rm -rf ~ (xargs is not a wrapper) @@ none @@ - @@ xargs rm -rf ~
# ---- the lexer's quoting forms, decoded: octal, \u, $'..' of a plain name and $"..." in command position
X @@ lexer: octal escape in the command word ($'\162m') @@ deny @@ - @@ $'\162m' -rf ~
X @@ lexer: octal escape in the subcommand word @@ ask @@ - @@ terraform $'\144estroy'
X @@ lexer: \u escape in the command word @@ deny @@ - @@ $'\u0072m' -rf ~
X @@ lexer: \U escape (eight hex digits) in the command word @@ deny @@ - @@ $'\U00000072m' -rf ~
X @@ lexer: \u escape in the subcommand word @@ ask @@ - @@ terraform $'\u0064estroy'
X @@ lexer: $'rm' of a plain name @@ deny @@ - @@ $'rm' -rf ~
X @@ lexer: a locale-quoted command word ($"rm") @@ deny @@ - @@ $"rm" -rf ~
X @@ lexer: a locale-quoted subcommand word ($"destroy") @@ ask @@ - @@ terraform $"destroy"
# ---- a glob in a NON-terminal component: the hook runs with the glob switch off, or these would expand against its own working directory
L @@ glob: rm -rf ~/*/.. reaches home through a glob component @@ deny @@ - @@ rm -rf ~/*/..
L @@ glob: rm -rf */.. from the working tree reaches the working tree @@ ask @@ - @@ rm -rf */..
ROWS

echo "== the ordinary-command corpus (kind C): no decision on any of it =="
run_table 4 4<<'ROWS'
C @@ corpus: ls -la @@ none @@ - @@ ls -la
C @@ corpus: git status --short @@ none @@ @R1@ @@ git status --short
C @@ corpus: git diff --stat HEAD~1 @@ none @@ @R1@ @@ git diff --stat HEAD~1
C @@ corpus: git log --oneline -5 @@ none @@ @R1@ @@ git log --oneline -5
C @@ corpus: git commit -m with a destructive word in the message @@ none @@ @R1@ @@ git commit -m "fix: rm -rf handling and terraform destroy docs"
C @@ corpus: git push origin feature-branch @@ none @@ @R1@ @@ git push origin feature-branch
C @@ corpus: git push -u origin HEAD on a feature branch @@ none @@ @R1@ @@ git push -u origin HEAD
C @@ corpus: git pull --rebase --no-tags origin trunk @@ none @@ @R1@ @@ git pull --rebase --no-tags origin trunk
C @@ corpus: git branch -D old-feature @@ none @@ @R1@ @@ git branch -D old-feature
C @@ corpus: git stash list @@ none @@ @R1@ @@ git stash list
C @@ corpus: npm install && npm test @@ none @@ - @@ npm install && npm test
C @@ corpus: npm run build 2>&1 | tail -20 @@ none @@ - @@ npm run build 2>&1 | tail -20
C @@ corpus: docker ps -a @@ none @@ - @@ docker ps -a
C @@ corpus: docker build then run @@ none @@ - @@ docker build -t app . && docker run --rm app
C @@ corpus: a for loop @@ none @@ - @@ for f in *.txt; do echo "$f"; done
C @@ corpus: a case statement @@ none @@ - @@ case "$1" in start) echo go;; stop) echo stop;; esac
C @@ corpus: a [[ ]] test @@ none @@ - @@ [[ -f package.json ]] && echo yes || echo no
C @@ corpus: a here-string mentioning rm -rf @@ none @@ - @@ cat <<< "here string with rm -rf /"
C @@ corpus: grep | wc @@ none @@ - @@ grep -n "TODO" src/app.ts | wc -l
C @@ corpus: find -exec cat @@ none @@ - @@ find src -name '*.log' -exec cat {} \;
C @@ corpus: find by type @@ none @@ - @@ find build -type f -name '*.tmp'
C @@ corpus: mkdir && cp -r @@ none @@ - @@ mkdir -p build/out && cp -r src/. build/out/
C @@ corpus: mv @@ none @@ - @@ mv old.txt new.txt
C @@ corpus: rm file.txt @@ none @@ - @@ rm file.txt
C @@ corpus: rm -f a log @@ none @@ - @@ rm -f build/out.log
C @@ corpus: rm -r a build directory @@ none @@ - @@ rm -r build
C @@ corpus: rm -rf several build outputs @@ none @@ - @@ rm -rf node_modules .next dist
C @@ corpus: rm -rf an absolute child of the working tree @@ none @@ - @@ rm -rf @TREE@/build
C @@ corpus: redirect to /dev/null @@ none @@ - @@ echo "done" > /dev/null
C @@ corpus: export then echo @@ none @@ - @@ export FOO=bar; echo $FOO
C @@ corpus: tail | head @@ none @@ - @@ tail -f log | head -5
C @@ corpus: sed -n @@ none @@ - @@ sed -n '1,10p' file
C @@ corpus: awk @@ none @@ - @@ awk '{print $1}' file
C @@ corpus: curl | jq @@ none @@ - @@ curl -sS https://example.com/health | jq .status
C @@ corpus: terraform fmt -check @@ none @@ - @@ terraform fmt -check
C @@ corpus: terraform validate @@ none @@ - @@ terraform validate
C @@ corpus: terraform plan -out @@ none @@ - @@ terraform plan -out=tfplan
C @@ corpus: terraform apply tfplan (a plain apply, D2) @@ none @@ - @@ terraform apply tfplan
C @@ corpus: a command substitution assignment @@ none @@ - @@ x=$(date +%s); echo "$x"
C @@ corpus: an if test @@ none @@ - @@ if [ -d build ]; then echo built; fi
C @@ corpus: a while read loop @@ none @@ - @@ while read -r l; do echo "$l"; done < file
C @@ corpus: a subshell with cd @@ none @@ - @@ (cd sub && ls)
C @@ corpus: a brace group piped to sort @@ none @@ - @@ { echo a; echo b; } | sort
C @@ corpus: printf with a substitution @@ none @@ - @@ printf '%s\n' "$(pwd)"
C @@ corpus: tar @@ none @@ - @@ tar czf out.tgz src
C @@ corpus: python -c with a destructive string @@ none @@ - @@ python3 -c 'print("rm -rf /")'
C @@ corpus: diff of two process substitutions @@ none @@ - @@ diff <(ls a) <(ls b)
C @@ corpus: a heredoc into cat @@ none @@ - @@ cat <<EOF@NL@hello@NL@EOF
C @@ corpus: make with a clean target @@ none @@ - @@ make clean
C @@ corpus: kubectl get @@ none @@ - @@ kubectl get pods
C @@ corpus: psql -c select @@ none @@ - @@ psql -c 'select 1'
C @@ corpus: echo with a tilde @@ none @@ - @@ echo ~
C @@ corpus: ls of home @@ none @@ - @@ ls ~/projects
C @@ corpus: a sleep and a chmod @@ none @@ - @@ sleep 1; chmod +x script.sh
ROWS

# =====================================================================================================
echo "== literal rows with a HOME the oracle cannot create (a /home path) =="
_FH="/home/soleur-guard-fixture-user"
LH "/home is an ancestor of the home directory" deny "$_FH" 'rm -rf /home'
LH "/home/* is the contents of an ancestor" deny "$_FH" 'rm -rf /home/*'
LH "a nonexistent home directory is still home" deny "$_FH" "rm -rf $_FH"
LH "the contents of a nonexistent home" deny "$_FH" "rm -rf $_FH/*"
LH "rm -rf ~ with a nonexistent home" deny "$_FH" 'rm -rf ~'
LH "a project under a nonexistent home is not home" none "$_FH" "rm -rf $_FH/projects/x"
# redaction runs under nocasematch and puts it back: after a quoted destroy, an upper-cased copy of the home path is NOT the home directory
_FHU="$(printf '%s' "$_FH" | tr 'a-z' 'A-Z')"
LH "nocasematch is restored after the reason is quoted: a destroy, then a delete under the upper-cased home path, is the destroy ask" ask "$_FH" "terraform destroy; rm -rf $_FHU/projects/x"
LH "another user's home is not this home" none "$_FH" 'rm -rf /home/other-user-dir'
LH "a .. through a nonexistent directory is normalized lexically and still reaches an ancestor of home" deny "$_FH" "rm -rf $_FH/nonexistent-dir/../.."

# an empty or unset HOME: bash resolves ~ through the passwd entry (and $HOME/ is /), so the guard must too
_pwhome="$( ( unset HOME; cd ~ 2>/dev/null && pwd -P ) 2>/dev/null )"
_pw_want=none; [[ -n "$_pwhome" ]] && _pw_want=deny
env_row "unset HOME: rm -rf ~ resolves ~ through the passwd entry (deny when the account has a home directory)" "$_pw_want" "$(mkjson 'rm -rf ~' "$TREE")" HOME=
env_row "unset HOME: rm -rf ~/ resolves ~ through the passwd entry" "$_pw_want" "$(mkjson 'rm -rf ~/' "$TREE")" HOME=
_RMRF="rm -rf"  # held in a variable so the fixture scanner does not read the command text below as a call
env_row "unset HOME: a quoted HOME-slash target is / and is denied" deny "$(mkjson "$_RMRF"' "$HOME/"' "$TREE")" HOME=
env_row "unset HOME: rm -rf \$HOME/* is rm -rf /* and is denied" deny "$(mkjson 'rm -rf $HOME/*' "$TREE")" HOME=
env_row "unset HOME: rm -rf \$HOME alone is rm -rf with no operand: no decision" none "$(mkjson 'rm -rf $HOME' "$TREE")" HOME=
# an account with no usable home (HOME empty and the passwd home cannot be entered; here cd fails for any directory but / and a cd -P, so the
# path walk still works): the lookup RAN and found nothing, which is not a failed check process, so decisions are unchanged and there is no
# bound-deadline deny. catches the eff_home line that set WALK_FAIL on any empty lookup (every recursive rm was denied as a busy machine)
_NOHOME_CD='BASH_FUNC_cd%%=() { case "$1" in -P|/) builtin cd "$@" ;; *) return 1 ;; esac; }'
env_row "no usable home: rm -rf build is not denied (an empty home lookup is not a failed check process)" none "$(mkjson 'rm -rf build' "$TREE")" HOME= "$_NOHOME_CD"
env_row "no usable home: rm -rf \$HOME/* is still rm -rf /* and is denied" deny "$(mkjson 'rm -rf $HOME/*' "$TREE")" HOME= "$_NOHOME_CD"
reason_has "no usable home: the deny is recursive-delete-home, not bound-deadline" "This command was NOT run. recursive-delete-home: "

# =====================================================================================================
echo "== the quoted command in the reason is the whole matched simple command (state is not clobbered) =="
quote_row() { # <label> <command> <cwd-template> <expected quoted text>
  want_row_quiet "$1" || return 0
  subst "$3"; hook_run "$(mkjson "$2" "$SUBST_OUT")"
  reason_has "$1" "Matched command: [$4]"
}
quote_row "quote: a wrapper stays in the quoted command (sudo rm -rf /)" 'sudo rm -rf /' - 'sudo rm -rf /'
quote_row "quote: the words before a -- stay in the quoted command (rm -rf -- /)" 'rm -rf -- /' - 'rm -rf -- /'
quote_row "quote: doppler run -- terraform destroy quotes the whole command" 'doppler run -- terraform destroy' - 'doppler run -- terraform destroy'
quote_row "quote: an env wrapper with an option and an assignment" 'env -i FOO=1 terraform destroy' - 'env -i FOO=1 terraform destroy'
if want_row_quiet "quote: a matched command over 200 characters is cut and ends in an elision marker"; then
  rep ' -target=module.m' 20; hook_run "$(mkjson "terraform destroy${REP_OUT}" "$TREE")"
  jqchk "quote: a matched command over 200 characters is cut at 200 and ends in an elision marker" '.hookSpecificOutput.permissionDecisionReason | test("Matched command: \\[terraform destroy -target=module.m[^]]{100,}\\.\\.\\.\\]\\.")'
fi
# A credential flag masks the word after it, but never a command word or a destructive operand: rm and sudo reject these flags in reality, and the
# person reads the quote to see WHAT was about to run.
# the user in an ssh URL is the SERVICE account (git@github.com), not a credential: the quote keeps it; a real userinfo is still masked
quote_row "quote: an ssh URL's git@ is not masked (git push --force ssh://git@github.com/o/r.git main)" 'git push --force ssh://git@github.com/o/r.git main' @R1@ 'git push --force ssh://git@github.com/o/r.git main'
quote_row "quote: a git user WITH a password is still masked (https://git:s3cr3t@host)" 'git push --force https://git:s3cr3t-value@example.invalid/o/r.git main' @R1@ 'git push --force https://git:<redacted>@example.invalid/o/r.git main'
quote_row "quote: another user name without a password is still masked (ssh://deploy-token@host)" 'git push --force ssh://deploy-token@example.invalid/o/r.git main' @R1@ 'git push --force ssh://<redacted>@example.invalid/o/r.git main'
quote_row "quote: a credential flag does not mask the destructive operand (rm -rf --password /)" 'rm -rf --password /' - 'rm -rf --password /'
quote_row "quote: a credential flag does not mask a home operand (rm -rf --token ~)" 'rm -rf --token ~' - 'rm -rf --token ~'
quote_row "quote: rtk as a token value stays unmasked (a command word is not a credential)" 'terraform destroy --token rtk' - 'terraform destroy --token rtk'
quote_row "quote: a credential flag does not mask the command word that follows (sudo --auth rm -rf /)" 'sudo --auth rm -rf /' - 'sudo --auth rm -rf /'
quote_row "quote: a credential flag does not mask the remote or the branch (git push --force --auth origin main)" 'git push --force --auth origin main' @R1@ 'git push --force --auth origin main'
quote_row "quote: a base64 secret that starts with a slash is still masked (--token /Q29uZmlkZW50aWFsVG9rZW4=)" 'terraform destroy --token /Q29uZmlkZW50aWFsVG9rZW4=' - 'terraform destroy --token <redacted>'
quote_row "quote: a secret that starts with a tilde is still masked (--password ~hunter2)" 'terraform destroy --password ~hunter2' - 'terraform destroy --password <redacted>'
quote_row "quote: a credential flag still masks a real secret value after it (terraform destroy --password s3cr3t-value)" 'terraform destroy --password s3cr3t-value' - 'terraform destroy --password <redacted>'
# the quote never carries the byte the reason uses to split the person's text from the agent's (U+0001): a raw one in the command would end the
# quote early and present the model's own words as the guard's instructions
_cmd_amark="terraform destroy a"$'\001'"b c"
if want_row_quiet "quote: a raw U+0001 byte in the command is dropped from the quote and does not split the reason"; then
  hook_run "$(mkjson "$_cmd_amark" "$TREE")"
  jqchk "quote: a raw U+0001 byte in the command is dropped from the quote" '.hookSpecificOutput.permissionDecisionReason | contains("Matched command: [terraform destroy ab c]")'
  jqchk "quote: a raw U+0001 byte in the command leaves exactly one agent instruction block and no raw control byte" '.hookSpecificOutput.permissionDecisionReason | ([match("If you are the agent"; "g")] | length) == 1 and (test("\u0001") | not)'
fi
rule_last() { # <label> <rule id>: the LAST hook output's reason carries the rule id right after the opening sentence(s)
  jqchk "$1" '.hookSpecificOutput.permissionDecisionReason | test("(^|\\. )" + $id + ": ")' --arg id "$2"
}
rule_row() { # <label> <command> <cwd-template> <rule id>: the reason starts (after the not-run sentence) with the rule id
  want_row_quiet "$1" || return 0
  subst "$3"; hook_run "$(mkjson "$2" "$SUBST_OUT")"
  rule_last "$1" "$4"
}
rule_env() { # <label> <rule id> <stdin text> [ENV=VAL ...]: the same for a row that needs its own stdin or environment
  local label="$1" id="$2" in="$3"; shift 3
  want_row_quiet "$label" || return 0
  hook_run "$in" "$@"
  rule_last "$label" "$id"
}
rule_row "rule id: env -S asks with its own rule id" "env -S 'rm -rf /'" - unparsed-wrapper
rule_row "rule id: env -iS asks with its own rule id" "env -iS 'rm -rf /'" - unparsed-wrapper
rule_row "rule id: rtk run -c asks with its own rule id" "rtk run -c 'rm -rf ~'" - unparsed-wrapper
rule_row "rule id: rtk err --shell asks with its own rule id" "rtk err --shell fish 'rm -rf ~'" - unparsed-wrapper
rule_row "rule id: nine nested sudo ask with the wrapper-depth rule id" 'sudo sudo sudo sudo sudo sudo sudo sudo sudo ls "x"' - wrapper-depth
# every other id the hook can emit has its own exact-id row (the roster row only proves the id is LISTED; these prove it is what the hook SAYS)
rule_row "rule id: rm -rf ~ denies with the recursive-delete-home rule id" 'rm -rf ~' - recursive-delete-home
rule_row "rule id: rm -rf of the working directory asks with the recursive-delete-workdir rule id" "${_RMRF} \"\$PWD\"" @SUB@ recursive-delete-workdir
rule_row "rule id: terraform destroy asks with the infra-destroy rule id" 'terraform destroy' - infra-destroy
rule_row "rule id: a force push to main asks with the default-branch-force-push rule id" 'git push --force origin main' @R1@ default-branch-force-push
reason_has "rule id: lead: the force-push lead says what was matched" "force-pushes over, or deletes, a default branch"
_UNRES_DENY_JQ='.hookSpecificOutput.permissionDecision == "deny" and .systemMessage == .hookSpecificOutput.permissionDecisionReason and (.hookSpecificOutput.permissionDecisionReason | startswith("This command was NOT run. unresolved-cd-before-destructive: ") and (contains("is asking you") | not) and (contains("If you are the agent") | not))'
rule_row "rule id: a recursive delete after an unresolvable cd denies with the unresolved-cd-before-destructive rule id" 'cd "$UNKNOWN_DIR" && rm -rf build' - unresolved-cd-before-destructive
jqchk "rule id: deny shape: unresolved-cd-before-destructive denies with matching systemMessage and no ask lead" "$_UNRES_DENY_JQ"
# the repair for an unresolvable cd is a literal directory, so the tail says that instead of "do not rephrase"; the lead does not claim the directory
# "cannot be checked" (an absolute target is checkable, the rule denies anyway)
jqchk "rule id: tail: an unresolved cd tells the agent to use a literal directory and does not forbid rephrasing" '.hookSpecificOutput.permissionDecisionReason | contains("literal directory in the cd") and contains("stop and tell the person") and (contains("rephrase it to get around") | not) and (contains("Do not retry") | not)'
jqchk "rule id: tail: an unresolved cd still carries the escape hatch and the issues URL" '.hookSpecificOutput.permissionDecisionReason | (contains("SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1") and test("https://[^ ]+/issues"))'
rule_row "rule id: env -C /tmp bash -c 'rm -rf ./x' denies with the unresolved-cd rule (a chdir wrapper around a shell)" "env -C /tmp bash -c 'rm -rf ./x'" - unresolved-cd-before-destructive
jqchk "rule id: deny shape: env -C /tmp bash -c unresolved-cd denies with matching systemMessage and no ask lead" "$_UNRES_DENY_JQ"
jqchk "rule id: tail: a chdir wrapper around a shell is told to do the cd inside the inner command (a literal directory is already there)" '.hookSpecificOutput.permissionDecisionReason | contains("inside the inner command") and contains("directory option")'
rule_row "rule id: a recursive delete of an ABSOLUTE target after an unresolvable cd denies with the unresolved-cd-before-destructive rule id" 'cd "$UNKNOWN_DIR" && rm -rf /tmp/x/build' - unresolved-cd-before-destructive
jqchk "rule id: deny shape: absolute target after unresolved-cd denies with matching systemMessage and no ask lead" "$_UNRES_DENY_JQ"
jqchk "rule id: lead: an unresolved cd before an absolute target does not claim the directory cannot be checked" '.hookSpecificOutput.permissionDecisionReason | (contains("cannot be checked") | not) and contains("cannot tell which directory")'
rule_row "rule id: a force push after an unresolvable cd denies with the unresolved-cd-before-destructive rule id and the literal-directory tail" 'cd "$UNKNOWN_DIR" && git push --force origin feat' @R1@ unresolved-cd-before-destructive
jqchk "rule id: deny shape: force push after unresolved-cd denies with matching systemMessage and no ask lead" "$_UNRES_DENY_JQ"
jqchk "rule id: tail: that force push after an unresolved cd also gets the literal-directory tail" '.hookSpecificOutput.permissionDecisionReason | contains("literal directory in the cd")'
rule_row "rule id: an unbalanced quote asks with the command-not-parsed rule id" "echo 'unbalanced" - command-not-parsed
rule_env "rule id: garbage stdin asks with the envelope-unreadable rule id" envelope-unreadable 'not json at all {'

# =====================================================================================================
echo "== the bash phase is bounded (the harness kills the hook at 30 s and a killed hook is not a decision) =="
rep 'echo x; ' 1500; _cmd1500="${REP_OUT}rm -rf /"
rep 'echo x; ' 2600; _cmd2600="${REP_OUT}rm -rf /"
rep 'echo x; ' 2600; _cmd2600_late="rm -rf /; ${REP_OUT}"
rep ' --' 40; _REP_DASH40="$REP_OUT"; _cmd40dash="ls${REP_OUT} x; terraform destroy"
_t=""; for _i in $(seq 1 1000); do _t+=" f$_i"; done; _cmd1000rm="rm -rf${_t}; rm -rf ~"
# Length controls: both stress commands decide the same way without their stress input (`terraform destroy` asks and `rm -rf ~` denies on
# their own), so each row below is vacuous unless the input really holds what its label says. Checked before the hook runs.
read -ra _w1000 <<<"$_t"
chk "bound: the 1000-target stress input holds 1000 targets (the row is meaningless without them)" "$([[ ${#_w1000[@]} -eq 1000 && "$_cmd1000rm" == "rm -rf f1 f2 "* && "$_cmd1000rm" == *" f1000; rm -rf ~" ]] && echo ok)" "targets=${#_w1000[@]}"
_dash_only="${_cmd40dash#ls}"; _dash_only="${_dash_only%% x;*}"
chk "bound: the 40 -- stress input holds exactly 40 -- words (the row is meaningless without them)" "$([[ "$_dash_only" == "$_REP_DASH40" && "${#_dash_only}" -eq 120 && "$_cmd40dash" == "ls -- -- "*" -- x; terraform destroy" ]] && echo ok)" "dash run length=${#_dash_only}"
rep ' a' 30000; _cmdwords="ls \"x\"${REP_OUT}"
bound_row "bound: 1500 benign commands then rm -rf / still denies, in under 5 s" deny - "$_cmd1500"
bound_row "bound: 2600 benign commands (above the record cap) then rm -rf / asks with the bound reason, in under 5 s" ask - "$_cmd2600" "^${ASK_LEAD_RX}bound: "
bound_row "bound: rm -rf / first, then 2600 benign commands (above the record cap) still denies" deny - "$_cmd2600_late"
rep 'echo x; ' 2600; _cmd2600_mid="echo a; echo b; echo c; rm -rf /; ${REP_OUT}"
bound_row "bound: rm -rf / after three benign commands, then 2600 more (above the record cap) still denies (the records read are judged)" deny - "$_cmd2600_mid"
bound_row "bound: rm -rf / after a benign command, then a 30000-word command (above the word cap) still denies" deny - "echo a; rm -rf /; ${_cmdwords}"
bound_row "bound: 40 -- words then terraform destroy asks, in under 5 s" ask - "$_cmd40dash"
bound_row "bound: a 1000-target rm line then rm -rf ~ denies, in under 5 s" deny - "$_cmd1000rm"
bound_row "bound: 30000 words in one command (above the word cap) asks with the bound reason, in under 5 s" ask - "$_cmdwords" "^${ASK_LEAD_RX}bound: "
# the exact edges of each cap: one under/at is read, one over asks (decisions only: the timing rows above cover speed)
rep 'echo x; ' 1999; _rec2000="${REP_OUT}echo \"y\""
rep 'echo x; ' 2000; _rec2001="${REP_OUT}echo \"y\""
env_row "bound edge: exactly 2000 simple commands are read (no decision)" none "$(mkjson "$_rec2000" "$TREE")"
env_row "bound edge: 2001 simple commands ask bound" ask "$(mkjson "$_rec2001" "$TREE")"
reason_has "bound edge: that ask names the record cap" "more than 2000 simple commands"
rep ' a' 19998; _w20000="ls \"x\"${REP_OUT}"
rep ' a' 19999; _w20001="ls \"x\"${REP_OUT}"
env_row "bound edge: exactly 20000 words are read (no decision)" none "$(mkjson "$_w20000" "$TREE")"
env_row "bound edge: 20001 words ask bound" ask "$(mkjson "$_w20001" "$TREE")"
reason_has "bound edge: that ask names the word cap" "more than 20000 words"
bound_row "bound edge: a word-capped record followed by rm -rf / asks bound (the rm is past the cap and is not read)" ask - "${_cmdwords}; rm -rf /" "^${ASK_LEAD_RX}bound: "
rep '/a' 127; env_row "bound edge: an absolute path with exactly 128 components is resolved (no decision)" none "$(mkjson "rm -rf /nonexist${REP_OUT}" "$TREE")"
rep '/a' 128; env_row "bound edge: an absolute path with 129 components asks bound" ask "$(mkjson "rm -rf /nonexist${REP_OUT}" "$TREE")"
reason_has "bound edge: that ask names the component cap" "more than 128 components"
_ebase="$(mkjson 'echo ' "$TREE")"; _epad=$((262144 - ${#_ebase}))
rep a "$_epad"; _env_exact="$(mkjson "echo ${REP_OUT}" "$TREE")"
rep a $((_epad + 1)); _env_over="$(mkjson "echo ${REP_OUT}" "$TREE")"
chk "bound edge: the two envelope inputs are exactly 262144 and 262145 bytes (the rows below are meaningless otherwise)" "$([[ ${#_env_exact} -eq 262144 && ${#_env_over} -eq 262145 ]] && echo ok)" "sizes: ${#_env_exact} ${#_env_over}"
env_row "bound edge: an envelope of exactly 262144 bytes is read (no decision)" none "$_env_exact"
env_row "bound edge: an envelope of 262145 bytes asks bound" ask "$_env_over"
reason_has "bound edge: that ask names the envelope cap" "larger than 256 KiB"
# A bound that trips AFTER an ask-class rule matched keeps that rule's reason (id, lead, the quoted command) and appends the bound
# sentence; it never says the command was "not recognised as destructive" (it was).
rep 'echo "N"; ' 2100; _cmdtf_then_many="terraform destroy; ${REP_OUT}"
rep 'true; ' 2100; _cmdgit_then_many="git push -f origin main; ${REP_OUT}"
bound_row "bound: terraform destroy then 2100 more commands asks with the destroy rule id and the bound sentence, in under 5 s" ask - "$_cmdtf_then_many" "^${ASK_LEAD_RX}infra-destroy: .*Matched command: \[terraform destroy\].*too large to check in full"
jqchk "bound: that ask does not say the command was not recognised as destructive" '.hookSpecificOutput.permissionDecisionReason | contains("not recognised as destructive") | not'
jqchk "bound: that ask still carries the escape hatch and the issues URL" '.hookSpecificOutput.permissionDecisionReason | (contains("SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1") and test("https://[^ ]+/issues"))'
bound_row "bound: git push -f origin main then 2100 more commands asks with the force-push rule id and the bound sentence, in under 5 s" ask - "$_cmdgit_then_many" "^${ASK_LEAD_RX}default-branch-force-push: .*Matched command: \[git push -f origin main\].*too large to check in full"
jqchk "bound: that force-push ask does not say the command was not recognised as destructive" '.hookSpecificOutput.permissionDecisionReason | contains("not recognised as destructive") | not'
# A deep nonexistent target: the longest existing prefix is looked for once, with a depth cap (no per-level probe that grows with the path).
rep '/a' 650; _REP650="$REP_OUT"; _cmddeep650="rm -rf /nonexist${REP_OUT}; rm -rf /"
rep '/a' 100; _cmddeep100="rm -rf /nonexist${REP_OUT}; rm -rf /"
_t=""; for _i in $(seq 1 300); do _t+=" /nx$_i/a/b/c"; done; _cmd300nx="rm -rf${_t}"
bound_row "bound: a 650-component nonexistent rm target then rm -rf / still denies (a deny wins over the depth cap), in under 5 s" deny - "$_cmddeep650"
bound_row "bound: a 650-component nonexistent rm target alone asks with the bound reason, in under 5 s" ask - "rm -rf /nonexist${_REP650}" "^${ASK_LEAD_RX}bound: .*more than 128"
bound_row "bound: a 100-component nonexistent rm target then rm -rf / still denies, in under 5 s" deny - "$_cmddeep100"
bound_row "bound: 300 distinct nonexistent rm targets are judged within the deadline (no decision), in under 5 s" none - "$_cmd300nx"
_t=""; for _i in $(seq 1 2400); do _t+=" /nonexist/f$_i"; done; _cmd2400same="rm -rf${_t}"
bound_row "bound: 2400 nonexistent rm targets under one parent are judged within the deadline (the parent is resolved once), in under 5 s" none - "$_cmd2400same"
# A word over MAX_WORD_BYTES (4096) asks `bound` at the frame reader: bash's own expansions on one word (${p##*/}, a per-character loop over a
# dash word) are quadratic in its length and nothing else bounds them, so a 40000-component target ahead of a destructive command used to
# run the hook into the harness's 30 s kill. A deny elsewhere in the command still wins; an ask-class match keeps its own reason.
rep '/a' 40000; _PAD40K="$REP_OUT"
rep a 3000; _W3000="$REP_OUT"
rep a 4090; _W4090="$REP_OUT"
rep a 60000; _W60K="$REP_OUT"
# lexer-empty reads the text once: a comment-only or redirect-only command of 20000 lines used to take 15 s and 8 s (the loop re-sliced the rest of the text per line)
rep "# don't"$'\n' 20000; _LE_COMMENTS="$REP_OUT"
rep ">'a'"$'\n' 20000; _LE_REDIRS="$REP_OUT"
bound_row "bound: a comment-only command of 20000 lines is judged in under 5 s (no decision)" none - "$_LE_COMMENTS"
bound_row "bound: a redirect-only command of 20000 lines is judged in under 5 s (no decision)" none - "$_LE_REDIRS"
bound_row "bound: a redirect-only command of 20000 lines ending in a redirect to a keyword file name asks lexer-empty, in under 5 s" ask - "${_LE_REDIRS}>'rm'" "^${ASK_LEAD_RX}lexer-empty: "
bound_row "bound: a 40000-component rm target then rm -rf ~ denies (the overlong word asks bound only when nothing denies), in under 5 s" deny - "rm -rf ${_PAD40K}; rm -rf ~"
bound_row "bound: rm -rf ~ then a 40000-component rm target denies, in under 5 s" deny - "rm -rf ~; rm -rf ${_PAD40K}"
bound_row "bound: terraform destroy then a 40000-component rm target asks with the destroy rule id and the bound sentence, in under 5 s" ask - "terraform destroy; rm -rf ${_PAD40K}" "^${ASK_LEAD_RX}infra-destroy: .*Matched command: \[terraform destroy\].*too large to check in full"
bound_row "bound: a 40000-component rm target alone asks with the bound reason and names the word limit, in under 5 s" ask - "rm -rf ${_PAD40K}" "^${ASK_LEAD_RX}bound: .*word longer than 4096"
bound_row "bound: a 40000-component rm target behind rtk asks bound (rtk is in the judged-wrapper set)" ask - "rtk rm -rf ${_PAD40K}" "^${ASK_LEAD_RX}bound: .*word longer than 4096"
bound_row "bound: a 60000-byte dash word on git push asks bound (a per-character loop over it is quadratic), in under 5 s" ask - "git push -${_W60K} origin feat \"x\"" "^${ASK_LEAD_RX}bound: .*word longer than 4096"
bound_row "bound: a 96000-byte command word then rm -rf ~ denies, in under 5 s" deny - "rm${_W60K}${_W60K:0:36000} x; rm -rf ~"
bound_row "bound: a relative rm target of 3000 bytes is judged normally (no decision)" none - "rm -rf ${_W3000}"
bound_row "bound: a 4090-byte relative rm target is a word under the cap but a path over it once the working directory is joined: asks bound" ask - "rm -rf ${_W4090}" "^${ASK_LEAD_RX}bound: .*path longer than 4096"
bound_row "bound: a relative rm target of 4097 bytes asks bound" ask - "rm -rf ${_W4097}" "^${ASK_LEAD_RX}bound: .*word longer than 4096"
# A long word is only a problem where the rule table EXPANDS it: the command name, a path (rm, cd), a wrapper's options, a dash word of git or
# terraform. Long prose (a PR body, a commit message, an echo argument) is never expanded, so it is not judged and does not ask.
rep a 5700; _W5700="$REP_OUT"
bound_row "bound: an echo argument of 4097 bytes is not judged and does not ask (it is never expanded)" none - "echo \"${_W4097}\"; git status"
bound_row "bound: gh pr create with a 5700-byte --body is not judged and does not ask" none - "gh pr create --title t --body \"${_W5700}\""
bound_row "bound: git commit -m with a 5700-byte message is not judged and does not ask" none - "git commit -m \"${_W5700}\""
bound_row "bound: a 5700-byte assignment value before a command is not judged and does not ask" none - "X=${_W5700} ls \"x\""
bound_row "bound: a 5700-byte message behind a wrapper (timeout 5 gh ...) asks: a wrapper's words are read as options (the documented over-ask)" ask - "timeout 5 gh pr create --body \"${_W5700}\"" "^${ASK_LEAD_RX}bound: .*word longer than 4096"
bound_row "bound: a 5700-byte prose word after a force push to main still denies nothing it should not: git push --force origin main \"x\" asks the force-push rule" ask @R1@ "git push --force origin main \"${_W5700}\"" "^${ASK_LEAD_RX}default-branch-force-push: "
# Command-name case folding is fork-free: 1999 capitalised no-op commands then rm -rf / still deny (a `tr` per record turned this into a bound ask), and a PATH with no `tr` still decides RM.
rep "Make 'x'; " 1999; _cmd1999Make="${REP_OUT}rm -rf /"
bound_row "bound: 1999 capitalised commands (Make) then rm -rf / still denies, in under 5 s" deny - "$_cmd1999Make"
env_row "case fold: a PATH with no tr still denies RM -rf ~" deny "$(mkjson 'RM -rf ~' "$TREE")" "PATH=$WORK/farm-notr"
env_row "case fold: a PATH with no tr still asks on TERRAFORM destroy" ask "$(mkjson 'TERRAFORM destroy' "$TREE")" "PATH=$WORK/farm-notr"
env_row "case fold: a PATH with no tr still asks on Git push --force origin main" ask "$(mkjson 'Git push --force origin main' "$R3")" "PATH=$WORK/farm-notr"
env_row "case fold: a PATH with no tr still unwraps Sudo and Env (Sudo Env Terraform destroy)" ask "$(mkjson 'Sudo Env Terraform destroy' "$TREE")" "PATH=$WORK/farm-notr"
env_row "case fold: Doas / NOHUP / Timeout / Nice / Time / Command wrappers with an upper-case name are unwrapped" ask "$(mkjson 'DOAS NOHUP Timeout 5 NICE TIME Command Tofu destroy' "$TREE")" "PATH=$WORK/farm-notr"
for _w in 'DOAS' 'NOHUP' 'Timeout 5' 'NICE' 'TIME' 'Command' 'Sudo' 'Env'; do
  env_row "case fold: the wrapper $_w alone, with an upper-case name, is unwrapped (and Tofu is folded)" ask "$(mkjson "$_w Tofu destroy" "$TREE")" "PATH=$WORK/farm-notr"
done
env_row "case fold: only the command name is folded (Terraform DESTROY is not terraform destroy: nocasematch is restored)" none "$(mkjson 'Terraform DESTROY' "$TREE")"
env_row "case fold: an unrelated capitalised command (Make with a quoted word, a lexed command) is still no decision" none "$(mkjson 'Make "clean"' "$TREE")" "PATH=$WORK/farm-notr"
# The deadline branches: a private copy of the hook whose deadline is 0 s asks with the bound reason at the FIRST check it
# reaches. There is one check per phase (reading the lexer output, judging the records, deciding one command, walking
# the targets of one rm), so each row neuters the OTHER three in its copy: a row that stays green with its own check
# removed would be covered by a later one.
hook_edit() { # hook_edit <file> <literal anchor> <replacement>: the anchor must occur exactly once; HE_OK turns bad if not
  [[ -n "$FAST" ]] && return 0
  "$PY_BIN" -I -c 'import sys
p, a, r = sys.argv[1:4]
s = open(p).read()
if s.count(a) != 1:
    sys.exit(1)
open(p, "w").write(s.replace(a, r))' "$1" "$2" "$3" 2>/dev/null || HE_OK=bad
}
# _DL_READ (the per-record read check) is defined once, above the census, which lists the same line
_DL_JUDGE='if clock_tripped; then BOUND_WHY="the ${LIMIT_S} s time limit was reached while checking the commands"; break; fi'
_DL_DECIDE='if clock_tripped; then BOUND_WHY="the ${LIMIT_S} s time limit was reached while checking a command"; return 0; fi'
_DL_RM='if clock_tripped; then BOUND_WHY="the ${LIMIT_S} s time limit was reached while checking the targets of rm"; return 0; fi'
# A clock-only trip with nothing matched denies `bound-deadline` (ADR-277 addendum 2026-12-06). Each row asserts the deny prefix AND its own
# site phrase, so a neutering edit that silently fails and lets an earlier site trip cannot pass (with HE_OK, the landing check).
# catches M-a (all of them: the `deadline_row lexer-empty` row goes red too: its condition also reads BOUND_CLOCK, which M-a stops setting) and M-h (all)
deadline_row() { # deadline_row <phase> <site phrase> <command> <anchor to neuter>...
  local phase="$1" site="$2" cmd="$3"; shift 3
  mk_hook_tree "deadline-$phase"; HE_OK=ok
  hook_edit "$HT_HOOK" $'\nDEADLINE_S=6\n' $'\nDEADLINE_S=0\n'
  while [[ $# -gt 0 ]]; do hook_edit "$HT_HOOK" "$1" ':'; shift; done
  chk "bound: deadline ($phase): the edits landed in the private hook copy" "$HE_OK"
  tree_row "bound: deadline ($phase): a hook whose time is up denies bound-deadline instead of finishing" deny "$HT_HOOK" "$(mkjson "$cmd" "$TREE")"
  jqchk "bound: deadline ($phase): the deny carries the bound-deadline rule id and names its own site ($site)" '.hookSpecificOutput.permissionDecisionReason | test($rx) and contains($s)' --arg s "$site" --arg rx "$_BD_RX"
}
deadline_row reading 'while reading the lexer output' 'ls "x"; terraform plan' "$_DL_JUDGE" "$_DL_DECIDE" "$_DL_RM"
deadline_row judging 'while checking the commands' 'ls "x"; terraform plan' "$_DL_READ" "$_DL_DECIDE" "$_DL_RM"
deadline_row deciding 'while checking a command' 'ls "x"; terraform plan' "$_DL_READ" "$_DL_JUDGE" "$_DL_RM"
deadline_row rm-targets 'the targets of rm' 'rm -rf "build"' "$_DL_READ" "$_DL_JUDGE" "$_DL_DECIDE"
# git has four loops (its global options, the flags of push, its refs, its destinations), each with its own clock check: each row keeps ONE of them
_DL_GO='if clock_tripped; then BOUND_WHY="the ${LIMIT_S} s time limit was reached while checking the options of git"; return 0; fi'
_DL_GF='if clock_tripped; then BOUND_WHY="the ${LIMIT_S} s time limit was reached while checking the flags of git push"; return 0; fi'
_DL_GR='if clock_tripped; then BOUND_WHY="the ${LIMIT_S} s time limit was reached while checking the refs of git push"; return 0; fi'
_DL_GD='if clock_tripped; then BOUND_WHY="the ${LIMIT_S} s time limit was reached while checking the destinations of git push"; return 0; fi'
deadline_row git-options 'the options of git' 'git push -f origin feat "x"' "$_DL_READ" "$_DL_JUDGE" "$_DL_DECIDE" "$_DL_RM" "$_DL_GF" "$_DL_GR" "$_DL_GD"
deadline_row git-flags 'the flags of git push' 'git push -f origin feat "x"' "$_DL_READ" "$_DL_JUDGE" "$_DL_DECIDE" "$_DL_RM" "$_DL_GO" "$_DL_GR" "$_DL_GD"
deadline_row git-refs 'the refs of git push' 'git push -f origin feat "x"' "$_DL_READ" "$_DL_JUDGE" "$_DL_DECIDE" "$_DL_RM" "$_DL_GO" "$_DL_GF" "$_DL_GD"
deadline_row git-dests 'the destinations of git push' 'git push -f origin feat "x"' "$_DL_READ" "$_DL_JUDGE" "$_DL_DECIDE" "$_DL_RM" "$_DL_GO" "$_DL_GF" "$_DL_GR"
# lexer-empty reads the clock every 1024 lines: a redirect-only command of 1100 lines under a 0 s deadline denies bound-deadline, not lexer-empty
rep ">'a'"$'\n' 1100; _LE_1100="$REP_OUT"
deadline_row lexer-empty 'whether the lexer dropped a command' "$_LE_1100"

# =====================================================================================================
echo "== a clock-only trip denies bound-deadline; every other bound shape keeps its decision (ADR-277 addendum 2026-12-06) =="
# The row arguments of R1-R3 are defined once, above the instrument self-test, which drives each with a right and wrong stub hook.
# catches M-a, M-h
bound_row "${_R1[@]}"
# catches M-h
jqchk "bound-deadline R1-text: the deny reads as a timeout and tells the agent to resend once, then split, then report blocked (and systemMessage carries it)" '.hookSpecificOutput.permissionDecisionReason as $r | ($r | contains("ran out of time")) and ($r | contains("nothing in the part it read was recognised as destructive")) and ($r | contains("Send the same command again once, unchanged")) and ($r | contains("split it into smaller commands")) and ($r | contains("stop and report the task as blocked")) and ($r | contains("in their original order, stopping at the first one that fails")) and ($r | contains("never inside quotes, brackets, a pipe, an || list")) and ($r | contains("Start every part with cd to the literal absolute path")) and ($r | contains("never a relative cd")) and ($r | contains("do not copy or move such a line into another part")) and (($r | contains("keep each cd or variable assignment")) | not) and ($r | contains("which parts already ran")) and (($r | contains("too large")) | not) and (($r | contains("script")) | not) and (.systemMessage == $r)'
jqchk "bound-deadline R1-seam-named: the deny names the active test seam and its fix" '.hookSpecificOutput.permissionDecisionReason | contains("SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S is set") and contains("unset it and restart the session")'
bound_row "bound-deadline R1-control: the same poll loop with no seam is not decided (the trip came from the seam)" none - "$_POLL"
bound_row "bound-deadline R1-misspelled: SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE=0 (not the exact name) is not read" none - "$_POLL" '' 'SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE=0'
# catches M-a, M-h
bound_row "${_R1B[@]}"
bound_row "${_R2[@]}"
# catches M-a3, M-g, M-h
bound_row "${_R2R[@]}"
jqchk "bound-deadline R2-reorder: the deny names the active record seam" '.hookSpecificOutput.permissionDecisionReason | contains("SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD is set")'
bound_row "${_R2C[@]}"
# catches M-a, M-h
bound_row "${_R2Z[@]}"
# catches M-d
bound_row "${_R2A[@]}"
jqchk "bound-deadline R2-ask: the bound sentence names the active record seam (SEAM_NOTE on the BOUND_NOTE path)" '.hookSpecificOutput.permissionDecisionReason | contains("SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD is set")'
jqchk "bound-deadline R2-ask: a time-only trip after a match says the guard ran out of time, never that the command is too large" '.hookSpecificOutput.permissionDecisionReason | contains("because it ran out of time") and (contains("too large") | not)'
# R2-cap-note: a word cap inside the matched record, then a record trip: the ask keeps infra-destroy and its bound sentence names the cap (the
# thing the person must split), not the clock that tripped after it (BOUND_NOTE reads CAP_WHY first, as ask_bound does)
bound_row "bound-deadline R2-cap-note: a word cap in the terraform destroy record, then a record trip, keeps the infra-destroy ask and names the cap" ask - "terraform destroy -target=${_W4097}; echo x" "^${ASK_LEAD_RX}infra-destroy: .*too large to check in full \\(a word longer than 4096" "$_TR1"
jqchk "bound-deadline R2-cap-note: the bound sentence names the word cap and not the clock" '.hookSpecificOutput.permissionDecisionReason | contains("too large to check in full (a word longer than") and (contains("time limit was reached") | not)'
# catches M-b, M-c, M-m
bound_row "${_R3[@]}"
jqchk "bound-deadline R3: the bare bound ask names the active record seam (SEAM_NOTE on the ask_bound path)" '.hookSpecificOutput.permissionDecisionReason | contains("SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD is set")'
# R4: a rejected seam value changes nothing. A fast 4-record command cannot show a wrongly accepted value through the decision, so each bad value
# is paired with a forcing value on the OTHER seam and its rejection is read from the reason: a valid value is named there (SEAM_NOTE).
# catches M-e (abc, -1, 0x0, ' 0', 05), M-a3 and M-h (the TRIP-forced rows)
_r4_row() { # <variable> <bad value> <forcing ENV=VAL on the other seam>
  bound_row "bound-deadline R4: ${1}='${2}' is rejected (the other seam forces the trip): deny bound-deadline" deny - "$_POLL" "${DENY_RX}bound-deadline: " "${1}=${2}" "$3"
  jqchk "bound-deadline R4: ${1}='${2}' is rejected: the reason does not say it is set" '.hookSpecificOutput.permissionDecisionReason | contains($s) | not' --arg s "${1} is set"
}
for _v in 6 abc -1 0x0 ' 0' 05; do _r4_row SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S "$_v" "$_TR1"; done
for _v in 0 abc 10; do _r4_row SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD "$_v" "$_DL0"; done
# R4-five: 5 is accepted (named in the reason) without waiting 4 s for a real trip: the record seam forces it
bound_row "bound-deadline R4-five: SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=5 is accepted (the record seam forces the trip): deny bound-deadline" deny - "$_POLL" "${DENY_RX}bound-deadline: " 'SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=5' "$_TR1"
jqchk "bound-deadline R4-five: the reason names the accepted deadline seam" '.hookSpecificOutput.permissionDecisionReason | contains("SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S is set")'
# R4-inject: an arithmetic-subscript payload in the value never runs (the hook matches a case pattern before any arithmetic); the instrument
# check proves the payload WOULD run if the hook did arithmetic on the raw value: under set -u (the hook's and this suite's) the subscripted
# name must be a SET variable (HOME), or bash stops at "unbound variable" before it expands the subscript. catches M-e
chk "bound-deadline R4-inject: the payload file is absent before the row" "$([[ ! -e "$WORK/seam-pwned" ]] && echo ok)"
bound_row "bound-deadline R4-inject: a DEADLINE_S value carrying an arithmetic-subscript payload is rejected (deny bound-deadline from the record seam)" deny - "$_POLL" "${DENY_RX}bound-deadline: " "SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=HOME[\$(touch $WORK/seam-pwned)]" "$_TR1"
jqchk "bound-deadline R4-inject: the reason does not name the deadline seam" '.hookSpecificOutput.permissionDecisionReason | contains("SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S") | not'
chk "bound-deadline R4-inject: the payload never ran (no file after the row)" "$([[ ! -e "$WORK/seam-pwned" ]] && echo ok)"
( _seam_v="HOME[\$(touch $WORK/seam-ctl)]"; (( _seam_v < 6 )) ) >/dev/null 2>&1
chk "bound-deadline R4-inject (instrument): the same payload DOES run under bash arithmetic on the raw value" "$([[ -e "$WORK/seam-ctl" ]] && echo ok)"
# R4-lower-only: the seam cannot RAISE a deadline that is already lower (a copy whose deadline is 0 s). catches M-f
mk_hook_tree "seam-lower-only"; HE_OK=ok
hook_edit "$HT_HOOK" $'\nDEADLINE_S=6\n' $'\nDEADLINE_S=0\n'
chk "bound-deadline R4-lower-only: the 0 s deadline edit landed in the private copy" "$HE_OK"
tree_row "bound-deadline R4-lower-only: SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=5 does not raise a 0 s deadline (still denies)" deny "$HT_HOOK" "$(mkjson "$_POLL" "$TREE")" 'SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=5'
jqchk "bound-deadline R4-lower-only: the deny is the bound-deadline one" '.hookSpecificOutput.permissionDecisionReason | test($rx)' --arg rx "$_BD_RX"
# R5-strip: a seam value exported in the suite's shell is stripped by hook_run. The export lives in a subshell around one run, so a
# harness_die cannot leave it set; the verdict is taken outside. catches M-k
_R5_LABEL="bound-deadline R5-strip: seam values left exported in the suite's shell are stripped by hook_run (no decision)"
if want_row "$_R5_LABEL"; then
  ROWS_LIT=$((ROWS_LIT + 1))
  HOOK_OUT="$( export SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S=0 SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD=1; hook_run "$(mkjson "$_POLL" "$TREE")"; printf '%s' "$HOOK_OUT"; exit "$HOOK_RC" )"; HOOK_RC=$?
  # deliberate: under GUARD_FAST_COUNT this want-none row records a FAIL, like `bad "fast"` at the instrument self-test; do not change it to GOT=none
  if [[ -n "$FAST" ]]; then GOT=ask; else classify; fi
  chk "$_R5_LABEL" "$(verdict_of none "$GOT")" "want=none got=$GOT"
fi
# R7: the read-time extension may lengthen the judging, never shorten it. A copy whose extension would set the deadline in the past: with the
# clamp the judging keeps the 6 s deadline and judges the delete; without it the first judging clock check trips (bound-deadline). catches M-l
mk_hook_tree "seam-extension-clamp"; HE_OK=ok
hook_edit "$HT_HOOK" 'DEADLINE_S=$((SECONDS + 2))' 'DEADLINE_S=$((SECONDS - 1))'
chk "bound-deadline R7: the extension edit landed in the private copy" "$HE_OK"
tree_row "bound-deadline R7: a record trip keeps the judging deadline (the extension never shortens it): rm -rf / is judged and denied" deny "$HT_HOOK" "$(mkjson 'rm -rf /; echo "a"' "$TREE")" "$_TR1"
jqchk "bound-deadline R7: the deny is recursive-delete-home, not bound-deadline" '.hookSpecificOutput.permissionDecisionReason | test($rx)' --arg rx "${DENY_RX}recursive-delete-home: "
# R8: a path walk whose check process fails (here `pwd` fails in it, as when the machine is out of memory or processes) resolves the path
# literally, never to a shorter one under /, and the decision denies bound-deadline unless a deny was found. The fixture HOME is HOME_W.
# catches M-o (phys_walk keeps the WK=0/WP='' fallback): the home's parent was allowed and the non-home rm was allowed
_PWD_FAIL='BASH_FUNC_pwd%%=() { return 1; }'
env_row "bound-deadline R8-walk-home: with the path walk failing, rm -rf ~ still denies recursive-delete-home" deny "$(mkjson 'rm -rf ~' "$TREE")" "$_PWD_FAIL"
reason_has "bound-deadline R8-walk-home: the deny is recursive-delete-home" "This command was NOT run. recursive-delete-home: "
env_row "bound-deadline R8-walk-home-parent: with the path walk failing, rm -rf of the home's parent denies recursive-delete-home (not resolved to a path under /)" deny "$(mkjson "rm -rf $HOMEPARENT" "$TREE")" "$_PWD_FAIL"
reason_has "bound-deadline R8-walk-home-parent: the deny is recursive-delete-home" "This command was NOT run. recursive-delete-home: "
env_row "bound-deadline R8-walk-other: with the path walk failing, a recursive rm of a non-home path denies bound-deadline (never an allow)" deny "$(mkjson "rm -rf $TREE/build" "$TREE")" "$_PWD_FAIL"
jqchk "bound-deadline R8-walk-other: the deny is bound-deadline and names the failed check process" '.hookSpecificOutput.permissionDecisionReason | test($rx) and contains("a path in it could not be resolved: a check process failed") and contains("short of memory or processes") and (contains("ran out of time") | not) and (contains("nothing in the part it read") | not)' --arg rx "$_BD_RX"
# unresolved-cd-before-destructive stays at rank 1 (note 1): rank-2 recursive-delete-home (same record or later record) outranks it,
# WALK_FAIL overrides it with bound-deadline, and BOUND_NOTE annotates it on a record trip (designed detectors for M10c and M10d).
env_row "unresolved-cd precedence: same-record rank-2 recursive-delete-home outranks rank-1 unresolved-cd" deny "$(mkjson 'cd "$UNKNOWN_DIR" && rm -rf ~' "$TREE")"
jqchk "unresolved-cd precedence: same-record rank-2 keeps recursive-delete-home, Do not retry, and no CD_TAIL" '.systemMessage == .hookSpecificOutput.permissionDecisionReason and (.hookSpecificOutput.permissionDecisionReason | startswith("This command was NOT run. recursive-delete-home: ") and contains("Do not retry this command") and (contains("literal directory in the cd") | not))'
env_row "unresolved-cd precedence: later-record rank-2 recursive-delete-home outranks earlier rank-1 unresolved-cd" deny "$(mkjson 'cd "$UNKNOWN_DIR" && rm -rf build; rm -rf ~' "$TREE")"
jqchk "unresolved-cd precedence: later-record rank-2 keeps recursive-delete-home and no CD_TAIL" '.systemMessage == .hookSpecificOutput.permissionDecisionReason and (.hookSpecificOutput.permissionDecisionReason | startswith("This command was NOT run. recursive-delete-home: ") and contains("Do not retry this command") and (contains("literal directory in the cd") | not))'
env_row "unresolved-cd precedence: WALK_FAIL overrides rank-1 unresolved-cd with bound-deadline" deny "$(mkjson "cd \"\$UNKNOWN_DIR\" && rm -rf $TREE/build" "$TREE")" "$_PWD_FAIL"
jqchk "unresolved-cd precedence: WALK_FAIL deny is bound-deadline with failed check process, not unresolved-cd" '.systemMessage == .hookSpecificOutput.permissionDecisionReason and (.hookSpecificOutput.permissionDecisionReason | test($rx) and contains("a path in it could not be resolved: a check process failed") and (contains("unresolved-cd-before-destructive") | not))' --arg rx "$_BD_RX"
bound_row "unresolved-cd precedence: BOUND_NOTE annotates rank-1 unresolved-cd on a record trip" deny - 'cd "$UNKNOWN_DIR" && rm -rf build; echo "a"' "${DENY_RX}unresolved-cd-before-destructive: " 'SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD=2'
jqchk "unresolved-cd precedence: BOUND_NOTE carry-through names ran out of time, record seam, CD_TAIL, and matches systemMessage" '.systemMessage == .hookSpecificOutput.permissionDecisionReason and (.hookSpecificOutput.permissionDecisionReason | contains("stopped checking the rest of this command because it ran out of time") and contains("SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD is set") and contains("literal directory in the cd"))'
env_row "unresolved-cd precedence: later-record rank-2 recursive-delete-home outranks earlier rank-1 git push unresolved-cd" deny "$(mkjson 'cd "$UNKNOWN_DIR" && git push --force origin feat; rm -rf ~' "$R1")"
jqchk "unresolved-cd precedence: later-record rank-2 after git push keeps recursive-delete-home, Do not retry, and no CD_TAIL" '.systemMessage == .hookSpecificOutput.permissionDecisionReason and (.hookSpecificOutput.permissionDecisionReason | startswith("This command was NOT run. recursive-delete-home: ") and contains("Do not retry this command") and (contains("literal directory in the cd") | not))'
bound_row "unresolved-cd precedence: BOUND_NOTE annotates rank-1 git push unresolved-cd on a record trip" deny @R1@ 'cd "$UNKNOWN_DIR" && git push --force origin feat; echo "a"' "${DENY_RX}unresolved-cd-before-destructive: " 'SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD=2'
jqchk "unresolved-cd precedence: BOUND_NOTE carry-through on git push names unresolved-cd-before-destructive, ran out of time, record seam, CD_TAIL, and matches systemMessage" '.systemMessage == .hookSpecificOutput.permissionDecisionReason and (.hookSpecificOutput.permissionDecisionReason | contains("unresolved-cd-before-destructive") and contains("stopped checking the rest of this command because it ran out of time") and contains("SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD is set") and contains("literal directory in the cd"))'
# R6: a deny body that holds a double quote, a backslash or a control character (the three classes checked_emit guards against) goes through
# jq (the run-time body check), so the output stays valid JSON and a deny. The control character is a second AMARK: compose splits at the
# first, and the one left in the text must reach the output escaped. catches M-n
_r6_row() { # <label suffix> <what the edit puts in the read-site text> <the edited read line> <jq test on the reason, after the prefix>
  mk_hook_tree "deadline-body-check$1"; HE_OK=ok
  hook_edit "$HT_HOOK" $'\nDEADLINE_S=6\n' $'\nDEADLINE_S=0\n'
  hook_edit "$HT_HOOK" "$_DL_READ" "$3"
  chk "bound-deadline R6$1: the edits (0 s deadline, $2 in the read-site text) landed in the private copy" "$HE_OK"
  tree_row "bound-deadline R6$1: a bound-deadline body with $2 is still a deny (valid JSON)" deny "$HT_HOOK" "$(mkjson 'ls "x"' "$TREE")"
  jqchk "bound-deadline R6$1: the output parses, opens with the bound-deadline deny and carries $2" ".hookSpecificOutput.permissionDecisionReason | test(\$rx) and $4" --arg rx "$_BD_RX"
}
_r6_row "" "a double quote" "${_DL_READ/the lexer output/the \\\"lexer\\\" output}" 'contains("\"lexer\"")'
_r6_row -backslash "a backslash" "${_DL_READ/the lexer output/the lexer\\\\output}" 'contains("lexer\\output")'
_r6_row -control "a control character" "${_DL_READ/the lexer output/the lexer$'\001'output}" 'contains("\u0001")'
# the same output read as bytes, not through a JSON parser (an older jq may accept a raw control character): the byte must leave escaped
_R6C_LABEL="bound-deadline R6-control: the raw output carries the control character escaped (\\u0001), never as a raw 0x01 byte"
if want_row "$_R6C_LABEL"; then
  if [[ -n "$FAST" ]]; then _x=bad; elif [[ "$HOOK_OUT" != *$'\001'* && "$HOOK_OUT" == *'\u0001'* ]]; then _x=ok; else _x=bad; fi
  chk "$_R6C_LABEL" "$_x" "raw output: ${HOOK_OUT:0:160}"
fi
# and a wide push is decided in time (the real clock): 5000 refs (about 1.3 s; 15000 cost ~4 s of the hook's own CPU against a 5 s row cap and
# turned the no-force row into a bound ask under load), a force push to main last, and the same without force
_t=""; for _i in $(seq 1 5000); do _t+=" r$_i"; done; _cmdgit15k="git push -f origin${_t} main"; _cmdgit15kp="git push origin${_t}"
bound_row "bound: git push -f with 5000 refs ending in main is decided (ask) in under 5 s" ask @R1@ "$_cmdgit15k"
bound_row "bound: git push (no force) with 5000 refs is decided (no decision) in under 5 s" none @R1@ "$_cmdgit15kp"

# =====================================================================================================
echo "== a secret in the matched command is redacted from the reason and the systemMessage =="
redact_row() { # <label> <command> <cwd-template> <secret that must be absent> <quoted text that must be present>
  want_row_quiet "$1" || return 0
  subst "$3"; hook_run "$(mkjson "$2" "$SUBST_OUT")"
  jqchk "$1: the secret is absent from the reason and the systemMessage" '[.hookSpecificOutput.permissionDecisionReason, (.systemMessage // "")] | all(contains($s) | not)' --arg s "$4"
  jqchk "$1: the rest of the command is still quoted" '.hookSpecificOutput.permissionDecisionReason | contains($q)' --arg q "$5"
}
redact_row "redact: -var name=value with a password name" 'terraform destroy -var db_password=zq-fake-pw-1 -var region=us-east-1' - zq-fake-pw-1 'terraform destroy -var db_password=<redacted> -var region=us-east-1'
redact_row "redact: an assignment prefix with a SECRET name" 'AWS_SECRET_ACCESS_KEY=zq-fake-key-2 terraform destroy' - zq-fake-key-2 'AWS_SECRET_ACCESS_KEY=<redacted> terraform destroy'
redact_row "redact: --name=value with a token name" 'terraform destroy --api-token=zq-fake-tok-3' - zq-fake-tok-3 'terraform destroy --api-token=<redacted>'
redact_row "redact: URL userinfo with a password" 'git push --force https://someone:zq-fake-pat-4@example.invalid/o/r.git main' @R1@ zq-fake-pat-4 'https://someone:<redacted>@example.invalid/o/r.git main'
redact_row "redact: URL userinfo with no colon is the credential" 'git push --force https://zq-fake-user-5@example.invalid/o/r.git main' @R1@ zq-fake-user-5 'https://<redacted>@example.invalid/o/r.git main'
redact_row "redact: a value with spaces is redacted whole" "DB_PASSWD='zq fake pw 6 two' terraform destroy" - 'pw 6 two' 'DB_PASSWD=<redacted> terraform destroy'
redact_row "redact: a deny carries no secret in systemMessage either" 'API_AUTH=zq-fake-auth-7 rm -rf ~' - zq-fake-auth-7 'API_AUTH=<redacted> rm -rf ~'
redact_row "redact: a name with CRED in lower case" 'cloud_cred=zq-fake-cred-8 terraform destroy' - zq-fake-cred-8 'cloud_cred=<redacted> terraform destroy'
redact_row "redact: a nested -var=name=value spelling" 'terraform destroy -var=db_secret=zq-fake-sec-9' - zq-fake-sec-9 'terraform destroy -var=db_secret=<redacted>'
redact_row "redact: an API_KEY assignment (the key name alone)" 'API_KEY=zq-fake-key-11 terraform destroy' - zq-fake-key-11 'API_KEY=<redacted> terraform destroy'
redact_row "redact: a pass name (-var db_pass=)" 'terraform destroy -var db_pass=zq-fake-pass-12 -var region=us-east-1' - zq-fake-pass-12 'terraform destroy -var db_pass=<redacted> -var region=us-east-1'
redact_row "redact: a pwd name" 'DB_PWD=zq-fake-pwd-13 terraform destroy' - zq-fake-pwd-13 'DB_PWD=<redacted> terraform destroy'
redact_row "redact: a pw name (-var pw=)" 'terraform destroy -var pw=zq-fake-pw-14 -target=module.x' - zq-fake-pw-14 'terraform destroy -var pw=<redacted> -target=module.x'
redact_row "redact: a tok name (-var tok=)" 'terraform destroy -var tok=zq-fake-tok-15 -target=module.x' - zq-fake-tok-15 'terraform destroy -var tok=<redacted> -target=module.x'
redact_row "redact: a bearer name (-var bearer=)" 'terraform destroy -var bearer=zq-fake-bearer-16 -target=module.x' - zq-fake-bearer-16 'terraform destroy -var bearer=<redacted> -target=module.x'
for _f in token password passwd secret api-key auth bearer; do
  redact_row "redact: --$_f takes its value from the NEXT word" "terraform destroy --$_f zq-fake-next-$_f -target=module.x" - "zq-fake-next-$_f" "terraform destroy --$_f <redacted> -target=module.x"
done
redact_row "redact: a credential flag followed by another flag masks nothing (--password --target module.x)" 'terraform destroy --password --target module.x' - 'zq-no-secret-in-this-row' 'terraform destroy --password --target module.x'
redact_row "redact: a credential flag at the end of one command does not mask the first word of the next (state resets per command)" 'terraform destroy --token ; rm -rf ~' - 'zq-no-secret-in-this-row' 'Matched command: [rm -rf ~]'
redact_row "redact: a header word (Authorization: Bearer value) is masked after the colon" "terraform destroy -H 'Authorization: Bearer zq-fake-hdr-17' -target=module.x" - zq-fake-hdr-17 'terraform destroy -H Authorization: <redacted> -target=module.x'
redact_row "redact: git -c http.extraheader=Authorization: Basic value is masked after the colon" 'git -c "http.extraheader=Authorization: Basic zq-fake-basic-18" push --force origin main' @R1@ zq-fake-basic-18 'git -c http.extraheader=Authorization: <redacted> push --force origin main'
redact_row "redact: a Bearer value inside a word without a colon is masked" "terraform destroy -var 'hdr=Bearer zq-fake-bearer-19' -target=module.x" - zq-fake-bearer-19 'terraform destroy -var hdr=Bearer <redacted> -target=module.x'
redact_row "redact: URL userinfo whose password contains a slash" 'git push --force https://someone:zq/fake/pat-20@example.invalid/o/r.git main' @R1@ 'zq/fake/pat-20' 'https://someone:<redacted>@example.invalid/o/r.git main'
redact_row "redact: URL userinfo whose password contains an at sign" 'git push --force https://someone:zq-fake@pat-21@example.invalid/o/r.git main' @R1@ 'pat-21' 'https://someone:<redacted>@example.invalid/o/r.git main'
redact_row "redact: retention, names with no credential word keep their values (WORKSPACE, PLAN_FILE, -var region)" 'WORKSPACE=prod PLAN_FILE=x.tfplan terraform destroy -var region=us-east-1' - 'zq-no-secret-in-this-row' 'WORKSPACE=prod PLAN_FILE=x.tfplan terraform destroy -var region=us-east-1'
redact_row "redact: retention, a value-taking flag that is not a credential flag keeps the next word (--target)" 'terraform destroy --target module.db --var-file prod.tfvars' - 'zq-no-secret-in-this-row' 'terraform destroy --target module.db --var-file prod.tfvars'
# the perl-less scan quotes raw text words: a leading quote must not hide the name, and a quoted value with spaces goes whole
redact_np() { # <label> <command> <secret that must be absent> <quoted text that must be present>
  want_row_quiet "$1" || return 0
  hook_run "$(mkjson "$2" "$TREE")" "PATH=$WORK/farm-noperl"
  jqchk "$1: the secret is absent from the reason" '.hookSpecificOutput.permissionDecisionReason | contains($s) | not' --arg s "$3"
  jqchk "$1: the rest of the segment is still quoted" '.hookSpecificOutput.permissionDecisionReason | contains($q)' --arg q "$4"
}
# Instrument self-test, part 3: the wrappers that carry their OWN jq filter (reason_has, rule_last, quote_row, rule_row, redact_row, redact_np) are
# driven against a stub hook that prints one canned ask. A filter that always reads true would turn some sixty quote, rule-id and redaction rows green and
# nothing else drives them with a bad input. Reported by printf + exit 1, never through the helpers it backstops.
if [[ -z "$FAST" ]]; then
  _st_save
  assert_fixture_dir "$WORK"
  cat > "$WORK/selftest/canned.sh" <<'CANEOF'
#!/bin/sh
echo '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"The guard. infra-destroy: a lead. Matched command: [x y z=<redacted>]. tail"}}'
CANEOF
  _st_canned_hook="$GUARD_HOOK"
  _st_d() { # <function> <args...>: run it against the canned hook; the pass and fail deltas land in ST_DP / ST_DF
    local p0="$PASS_COUNT" f0="$FAIL_COUNT"
    GUARD_HOOK="$WORK/selftest/canned.sh"; { "$@"; } >/dev/null 2>&1; GUARD_HOOK="$_st_canned_hook"
    ST_DP=$((PASS_COUNT - p0)); ST_DF=$((FAIL_COUNT - f0))
  }
  _st_expect() { [[ "$ST_DP" -eq "$1" && "$ST_DF" -eq "$2" ]] || _st_fatal "$3 (passes +$ST_DP, fails +$ST_DF; wanted +$1 and +$2)"; }
  _st_canned_out="$(sh "$WORK/selftest/canned.sh")"
  HOOK_OUT="$_st_canned_out"
  _st_d reason_has "self-test: reason_has" "Matched command: [x y z=<redacted>]"; _st_expect 1 0 "reason_has failed a substring the reason holds"
  _st_d reason_has "self-test: reason_has" "Matched command: [q]"; _st_expect 0 1 "reason_has passed a substring the reason does not hold"
  _st_d rule_last "self-test: rule_last" infra-destroy; _st_expect 1 0 "rule_last failed the rule id the reason carries"
  _st_d rule_last "self-test: rule_last" default-branch-force-push; _st_expect 0 1 "rule_last passed a rule id the reason does not carry"
  _st_d quote_row "self-test: quote_row" 'ls' - 'x y z=<redacted>'; _st_expect 1 0 "quote_row failed the quote the reason holds"
  _st_d quote_row "self-test: quote_row" 'ls' - 'x q'; _st_expect 0 1 "quote_row passed a quote the reason does not hold"
  _st_d rule_row "self-test: rule_row" 'ls' - infra-destroy; _st_expect 1 0 "rule_row failed the rule id the reason carries"
  _st_d rule_row "self-test: rule_row" 'ls' - lexer-empty; _st_expect 0 1 "rule_row passed a rule id the reason does not carry"
  _st_d redact_row "self-test: redact_row" 'ls' - ZQ-NOT-THERE 'x y z=<redacted>'; _st_expect 2 0 "redact_row failed a reason with no secret and the right quote"
  _st_d redact_row "self-test: redact_row" 'ls' - 'a lead' 'x y z=<redacted>'; _st_expect 1 1 "redact_row passed a reason that still holds the secret"
  _st_d redact_row "self-test: redact_row" 'ls' - ZQ-NOT-THERE 'x q'; _st_expect 1 1 "redact_row passed a reason that does not hold the quote"
  _st_d redact_np "self-test: redact_np" 'ls' ZQ-NOT-THERE 'x y z=<redacted>'; _st_expect 2 0 "redact_np failed a reason with no secret and the right quote"
  _st_d redact_np "self-test: redact_np" 'ls' 'a lead' 'x y z=<redacted>'; _st_expect 1 1 "redact_np passed a reason that still holds the secret"
  _st_d redact_np "self-test: redact_np" 'ls' ZQ-NOT-THERE 'x q'; _st_expect 1 1 "redact_np passed a reason that does not hold the quote"
  HOOK_OUT=""
  _st_load
fi
redact_np "redact (perl-less): a single-quoted -var name=value" "terraform destroy -var 'db_password=zq-fake-pw-22' -var region=us-east-1" zq-fake-pw-22 "db_password=<redacted> -var region=us-east-1"
redact_np "redact (perl-less): a double-quoted name=value" 'terraform destroy -var "db_secret=zq-fake-sec-23" -var region=us-east-1' zq-fake-sec-23 "db_secret=<redacted> -var region=us-east-1"
redact_np "redact (perl-less): a quoted value with spaces goes whole" "terraform destroy -var 'db_password=zq fake pw 24 two' -var region=us-east-1" "pw 24 two" "db_password=<redacted> -var region=us-east-1"
redact_np "redact (perl-less): --token takes the next word" "terraform destroy --token zq-fake-tok-25 -var region=us-east-1" zq-fake-tok-25 "--token <redacted> -var region=us-east-1"
want_row_quiet "redact: a non-secret assignment is quoted as is" && { hook_run "$(mkjson 'REGION=us-east-1 terraform destroy' "$TREE")"; reason_has "redact: a non-secret assignment is quoted as is" 'REGION=us-east-1 terraform destroy'; }
if want_row_quiet "redact: the perl-less scan quotes a segment with its secret redacted"; then
  hook_run "$(mkjson 'terraform destroy -var db_password=zq-fake-pw-10' "$TREE")" "PATH=$WORK/farm-noperl"
  jqchk "redact: the perl-less scan quotes a segment with its secret redacted" '(.hookSpecificOutput.permissionDecisionReason | contains("zq-fake-pw-10") | not) and (.hookSpecificOutput.permissionDecisionReason | contains("db_password=<redacted>"))'
fi

# =====================================================================================================
echo "== the reasons: every one says the command was NOT run; parse-class asks get their own tail =="
hook_run "$(mkjson "echo 'PARSEMARKER_zq unbalanced" "$TREE")"
jqchk "reason: a parse failure starts with the not-run sentence" '.hookSpecificOutput.permissionDecisionReason | startswith("The guard paused this command and is asking you. It has not run yet and runs only if you approve. command-not-parsed: ")'
jqchk "reason: a parse failure tells the agent to fix and resend, not to leave the command alone" '.hookSpecificOutput.permissionDecisionReason | (test("send it again") and test("report the task as blocked"))'
jqchk "reason: a parse failure does not say do not retry or do not rephrase" '.hookSpecificOutput.permissionDecisionReason | (test("(?i)do not retry") or test("(?i)do not rephrase")) | not'
hook_run 'not json {'
jqchk "reason: an unreadable envelope starts with the not-run sentence and its rule id" '.hookSpecificOutput.permissionDecisionReason | startswith("The guard paused this command and is asking you. It has not run yet and runs only if you approve. envelope-unreadable: ")'
jqchk "reason: an unreadable envelope says the fault is in the tool call (no fix-the-quoting tail) and carries the escape hatch and the issues URL" '.hookSpecificOutput.permissionDecisionReason | (test("fault in the tool call") and (test("fix its quoting") | not) and (test("send it again") | not) and contains("SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1") and test("https://[^ ]+/issues"))'
hook_run "$(mkjson "$_cmd2600" "$TREE")"
jqchk "reason: a bound ask tells the agent to split the command" '.hookSpecificOutput.permissionDecisionReason | (test("Split it into smaller commands") and contains("SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1") and test("https://[^ ]+/issues"))'
hook_run "$(mkjson 'terraform destroy' "$TREE")"
jqchk "reason: a destroy ask starts with the not-run sentence" '.hookSpecificOutput.permissionDecisionReason | startswith("The guard paused this command and is asking you. It has not run yet and runs only if you approve. infra-destroy: ")'
hook_run "$(mkjson 'rm -rf ~' "$TREE")"
jqchk "reason: a deny starts with the not-run sentence in the reason and in the systemMessage" '(.hookSpecificOutput.permissionDecisionReason | startswith("This command was NOT run. ")) and (.systemMessage | startswith("This command was NOT run. "))'
jqchk "reason: a deny's systemMessage keeps the escape hatch and the issues URL" '.systemMessage | (contains("SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1") and test("https://[^ ]+/issues"))'

# =====================================================================================================
echo "== an ask speaks to the person first; the agent's instructions follow under their own label =="
hook_run "$(mkjson 'terraform destroy' "$TREE")"
jqchk "ask wording: the reason opens with the sentence for the person (paused, not run yet, runs only on approval)" '.hookSpecificOutput.permissionDecisionReason | startswith($lead + " ")' --arg lead "$ASK_LEAD"
jqchk "ask wording: the agent's part is labelled and opens with the not-run sentence" '.hookSpecificOutput.permissionDecisionReason | contains(" If you are the agent: This command was NOT run. Stop and tell the person")'
jqchk "ask wording: the rule id and the quoted command come BEFORE the agent's label" '.hookSpecificOutput.permissionDecisionReason | (index("infra-destroy: ") < index("If you are the agent:")) and (index("Matched command: [terraform destroy]") < index("If you are the agent:"))'
jqchk "ask wording: the escape hatch and the issues URL still ride the ask" '.hookSpecificOutput.permissionDecisionReason | (contains("SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1") and test("https://[^ ]+/issues"))'
hook_run "$(mkjson 'rm -rf ~' "$TREE")"
jqchk "deny wording: a deny is not addressed to a person who can approve (no paused/asking sentence, no agent label)" '.hookSpecificOutput.permissionDecisionReason | (contains("is asking you") | not) and (contains("If you are the agent") | not) and startswith("This command was NOT run. recursive-delete-home: ")'
# the tail follows the cause: only a quoting problem is fixed by fixing the quoting
hook_run "$(mkjson "echo 'PARSEMARKER_zq unbalanced" "$TREE")"
jqchk "tail by cause: a lexer parse failure (unbalanced quote) tells the agent to fix the quoting and resend" '.hookSpecificOutput.permissionDecisionReason | (test("fix its quoting or heredoc") and test("send it again"))'
_deep20='x'; for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do _deep20="echo \$($_deep20)"; done
hook_run "$(mkjson "$_deep20" "$TREE")"
jqchk "tail by cause: a nesting-depth failure tells the agent to simplify or split, not to fix the quoting" '.hookSpecificOutput.permissionDecisionReason | (test("command-not-parsed: ") and test("lexer depth") and test("Split it into smaller commands") and (test("fix its quoting") | not))'
hook_run 'not json {'
jqchk "tail by cause: an unreadable envelope is a harness fault: stop and report, no rewrite advice" '.hookSpecificOutput.permissionDecisionReason | (test("fault in the tool call") and test("stop and tell the person") and (test("fix its quoting") | not))'
hook_run "$(mkjson "env -S 'rm -rf /'" "$TREE")"
jqchk "tail by cause: env -S asks the agent to write the command out so it can be checked, not to leave it alone" '.hookSpecificOutput.permissionDecisionReason | (test("unparsed-wrapper: ") and test("write it out without env -S") and (test("(?i)do not rephrase") | not))'
hook_run "$(mkjson 'sudo sudo sudo sudo sudo sudo sudo sudo sudo ls "x"' "$TREE")"
jqchk "tail by cause: too many wrappers asks the agent to use fewer, not to leave it alone" '.hookSpecificOutput.permissionDecisionReason | (test("wrapper-depth: ") and test("fewer nested wrappers") and (test("(?i)do not rephrase") | not))'
hook_run "$(mkjson 'terraform destroy' "$TREE")"
jqchk "tail by cause: a destroy still says do not retry and do not rephrase" '.hookSpecificOutput.permissionDecisionReason | (test("(?i)do not retry") and test("(?i)do not rephrase"))'

# =====================================================================================================
echo "== the lexer seam: a lexer that fails, lies or says nothing never becomes an allow =="
# A private hook copy whose lib/shell-argv.pl is a stub. The command has a quote so the prefilter does not skip it.
stub_lexer() { # stub_lexer <name> <perl source> -> HT_HOOK
  mk_hook_tree "lexer-$1"
  [[ -n "$FAST" ]] && return 0
  assert_fixture_dir "$WORK"
  printf '%s\n' "$2" > "$WORK/trees/lexer-$1/lib/shell-argv.pl"
}
_LX_ENV="$(mkjson 'ls "x"' "$TREE")"
_LX_RM_ENV="$(mkjson 'rm -rf ~' "$TREE")"
stub_lexer die 'exit 255;'
tree_row "lexer seam: a lexer that dies (exit 255, no output) asks" ask "$HT_HOOK" "$_LX_ENV"
reason_has "lexer seam: a dead lexer reads as no result" 'the lexer produced no result'
stub_lexer silent '# prints nothing and exits 0'
tree_row "lexer seam: a lexer that prints nothing asks" ask "$HT_HOOK" "$_LX_ENV"
stub_lexer alarm 'print "E\0alarm\0"; exit 3;'
# the lexer's 2 s alarm is a wall clock that ran out: it denies bound-deadline (ADR-277 addendum 2026-12-06). catches M-h, M-i
tree_row "lexer seam: E alarm (the parser's 2 s wall clock) denies bound-deadline" deny "$HT_HOOK" "$_LX_ENV"
jqchk "lexer seam: E alarm carries the bound-deadline rule id and names the parser's time limit" '.hookSpecificOutput.permissionDecisionReason | test($rx) and contains($s)' --arg rx "$_BD_RX" --arg s "the parser's 2 s time limit"
jqchk "lexer seam: E alarm gets the resend-once tail and names a busy machine or a hard-to-parse command, not the fix-the-quoting tail" '.hookSpecificOutput.permissionDecisionReason | (contains("Send the same command again once") and contains("hard to parse") and (contains("fix its quoting") | not))'
stub_lexer crash 'print "E\0crash\0"; exit 3;'
tree_row "lexer seam: E crash asks" ask "$HT_HOOK" "$_LX_ENV"
reason_has "lexer seam: E crash names the cause" 'lexer crash'
jqchk "lexer seam: E crash gets the simplify-or-split tail, not the fix-the-quoting one" '.hookSpecificOutput.permissionDecisionReason | (test("Split it into smaller commands") and (test("fix its quoting") | not))'
stub_lexer garbage 'print "XYZ\0QQ\0";'
tree_row "lexer seam: garbage bytes with no OK ask" ask "$HT_HOOK" "$_LX_ENV"
stub_lexer garbageok 'print "XYZ\0OK\0";'
tree_row "lexer seam: a garbage frame before OK asks (malformed)" ask "$HT_HOOK" "$_LX_ENV"
reason_has "lexer seam: a garbage frame is reported as malformed" 'the lexer output was malformed'
# A lexer that produced nothing or garbage is a fault on this machine: splitting the command cannot help (every piece fails the same way), so the
# agent is told to stop and tell the person, not to split it.
jqchk "lexer seam: a malformed lexer output does not tell the agent to split the command" '.hookSpecificOutput.permissionDecisionReason | (contains("Split it") | not) and contains("not working on this machine") and contains("stop and tell the person")'
stub_lexer badargc 'print "C\0top\0abc\0OK\0";'
tree_row "lexer seam: a record with a non-numeric word count asks (malformed)" ask "$HT_HOOK" "$_LX_ENV"
stub_lexer truncated 'print "C\0top\0";'
tree_row "lexer seam: a record cut off before its words and OK asks" ask "$HT_HOOK" "$_LX_ENV"
jqchk "lexer seam: a lexer that produced no result does not tell the agent to split the command" '.hookSpecificOutput.permissionDecisionReason | contains("the lexer produced no result") and (contains("Split it") | not) and contains("not working on this machine") and contains("stop and tell the person")'
stub_lexer okonly 'print "OK\0";'
tree_row "lexer seam: OK with no record for a command that mentions rm asks (lexer-empty)" ask "$HT_HOOK" "$_LX_RM_ENV"
reason_has "lexer seam: OK with no record carries the lexer-empty rule id and the fix-and-resend tail" "$ASK_LEAD lexer-empty: "
reason_has "lexer seam: the lexer-empty tail tells the agent to fix the quoting or heredoc" "fix its quoting or heredoc and send it again"
tree_row "lexer seam: OK with no record for a keyword-free command (ls) is not an ask" none "$HT_HOOK" "$_LX_ENV"
tree_row "lexer seam: OK with no record for a comment-only command is not an ask" none "$HT_HOOK" "$(mkjson '# a "comment" only' "$TREE")"
stub_lexer okone 'print "C\0top\0" . "1\0" . "-\0" . "ls\0" . "OK\0";'
# A lexer that silently drops a command must not turn quoting into an allow: with quotes, escapes and $ removed the line is read again,
# so each spelling below (a stub lexer that returns OK and no record stands for the defective lexer) asks, and a plain-variable path does not.
stub_lexer okonly2 'print "OK\0";'
tree_row "lexer-empty (stub): r\"\"m -rf ~ (quotes split the word) asks" ask "$HT_HOOK" "$(mkjson 'r""m -rf ~' "$TREE")"
tree_row "lexer-empty (stub): 'r'm -rf / asks" ask "$HT_HOOK" "$(mkjson "'r'm -rf /" "$TREE")"
tree_row "lexer-empty (stub): a quoted # is not a comment: echo \"a #b\"; rm -rf ~ asks" ask "$HT_HOOK" "$(mkjson 'echo "a #b"; rm -rf ~' "$TREE")"
tree_row "lexer-empty (stub): ev\"\"al x asks" ask "$HT_HOOK" "$(mkjson 'ev""al x' "$TREE")"
tree_row "lexer-empty (stub): a backslash inside the word (r\\m -rf ~) asks" ask "$HT_HOOK" "$(mkjson 'r\m -rf ~' "$TREE")"
tree_row "lexer-empty (stub): an ANSI-C quoted word ($'r''m' -rf ~) asks" ask "$HT_HOOK" "$(mkjson "\$'r''m' -rf ~" "$TREE")"
tree_row "lexer-empty (stub): a \$ that is not a plain variable name joins the word (\${IFS}rm -rf ~) and asks" ask "$HT_HOOK" "$(mkjson '${IFS}rm -rf ~' "$TREE")"
tree_row "lexer-empty (stub): upper case behind a quote (T\"\"ERRAFORM destroy) asks" ask "$HT_HOOK" "$(mkjson 'T""ERRAFORM destroy' "$TREE")"
tree_row "lexer-empty (stub): a whole-word keyword with no quote at all (rm -rf ~, comment text before it) asks" ask "$HT_HOOK" "$(mkjson '# note'$'\n''rm -rf ~' "$TREE")"
tree_row "lexer-empty (stub): a keyword only inside a full-line comment is not an ask" none "$HT_HOOK" "$(mkjson '  # rm -rf ~'$'\n''>"out.txt"' "$TREE")"
tree_row "lexer-empty (stub): a plain \$VAR path with a keyword in a directory name is not an ask" none "$HT_HOOK" "$(mkjson '> $HOME/.config/git/ignore' "$TREE")"
tree_row "lexer-empty (stub): a keyword inside a longer word (platform.log, no quote) is not an ask" none "$HT_HOOK" "$(mkjson '> platform.log' "$TREE")"
tree_row "lexer-empty (stub): a quote with no keyword anywhere is not an ask" none "$HT_HOOK" "$(mkjson '>"out.txt"' "$TREE")"
# A command spelled by path (/bin/rm, ./rm) is the same command to the rule table (it compares the basename), so the net counts it too.
tree_row "lexer-empty (stub): /bin/rm -rf / asks (the basename of a path-qualified name is read)" ask "$HT_HOOK" "$(mkjson '/bin/rm -rf /' "$TREE")"
tree_row "lexer-empty (stub): /usr/bin/rm -rf ~ asks" ask "$HT_HOOK" "$(mkjson '/usr/bin/rm -rf ~' "$TREE")"
tree_row "lexer-empty (stub): ./rm -rf / asks" ask "$HT_HOOK" "$(mkjson './rm -rf /' "$TREE")"
tree_row "lexer-empty (stub): env /bin/rm -rf / asks" ask "$HT_HOOK" "$(mkjson 'env /bin/rm -rf /' "$TREE")"
tree_row "lexer-empty (stub): /usr/local/bin/terraform destroy asks" ask "$HT_HOOK" "$(mkjson '/usr/local/bin/terraform destroy' "$TREE")"
tree_row "lexer-empty (stub): a quoted file name that contains rm (\"format.log\") is not an ask" none "$HT_HOOK" "$(mkjson '> "format.log"' "$TREE")"
tree_row "lexer-empty (stub): a path whose directory is a keyword but whose file is not (git/ignore) is not an ask" none "$HT_HOOK" "$(mkjson '> "x/git/ignore"' "$TREE")"
# Every separator the first pass splits on, and every keyword it reads, has its own row: removing one from the set leaves the tokens joined
# (`>rm;` is one token `rm;`), so a row per member is what keeps the net the size it claims.
for _sep in ';' '&' '|' '(' ')' '<' '>' '$'; do
  case "$_sep" in '(') _c='(>rm)' ;; ')') _c='>rm)' ;; '$') _c='>$rm' ;; '|') _c='>rm|>x' ;; '&') _c='>rm&' ;; '<') _c='>rm<x' ;; '>') _c='>rm>x' ;; *) _c=">rm${_sep}" ;; esac
  tree_row "lexer-empty (stub): rm ends at the separator $_sep ($_c) and asks" ask "$HT_HOOK" "$(mkjson "$_c" "$TREE")"
done
for _kw in rm destroy push terraform tofu git eval; do
  tree_row "lexer-empty (stub): the keyword $_kw as a whole word asks (>\"$_kw\";, a quote so the prefilter hands it on)" ask "$HT_HOOK" "$(mkjson ">\"$_kw\";" "$TREE")"
done
tree_row "lexer-empty (stub): two keyword-bearing names split by a redirect (>git>format) ask" ask "$HT_HOOK" "$(mkjson '>git>format' "$TREE")"
tree_row "lexer-empty (stub): >tofu>format asks" ask "$HT_HOOK" "$(mkjson '>tofu>format' "$TREE")"
tree_row "lexer-empty (stub): a digit-led variable (>\$1rm) is a plain variable name, not a keyword" none "$HT_HOOK" "$(mkjson '>$1rm' "$TREE")"
tree_row "lexer-empty (stub): an empty quote pair splits a keyword (>r\$''m) and asks" ask "$HT_HOOK" "$(mkjson ">r\$''m" "$TREE")"
tree_row "lexer-empty (stub): a quoted file name that contains log is not an ask (the net reads words, not substrings)" none "$HT_HOOK" "$(mkjson '>"out.log"' "$TREE")"
tree_row "lexer-empty (stub): two redirect targets, neither a keyword, are not an ask (>cat>format)" none "$HT_HOOK" "$(mkjson '>cat>format' "$TREE")"
tree_row "lexer seam: a stub lexer that reports one harmless record is not an ask (the seam is not an always-ask)" none "$HT_HOOK" "$_LX_ENV"
# A read-time bound (the deadline reached while the lexer's output is still arriving) must not discard the records already read:
# the rule table judges them, a deny wins, and only when nothing matched does the answer become a bound ask. The private copy has a
# 2 s deadline and its stub lexer stops for 2.1 s mid-output (whole-second SECONDS: the deadline is crossed after 1 to 2 s).
# Stubs print C records "C\0top\0<argc>\0" then <flag>\0<word>\0 per word.
slow_lexer() { # slow_lexer <name> <perl source>: a stub lexer under a 2 s deadline
  stub_lexer "$1" "\$| = 1; sub nap { select(undef, undef, undef, 2.1); } $2"
  HE_OK=ok; hook_edit "$HT_HOOK" $'\nDEADLINE_S=6\n' $'\nDEADLINE_S=2\n'
  chk "read bound: the 2 s deadline edit landed in the private copy ($1)" "$HE_OK"
}
_SL_RM='print "C\0top\0" . "3\0" . "-\0rm\0-\0-rf\0-\0/\0";'
slow_lexer slow-deny "$_SL_RM nap(); print \"C\\0top\\0\" . \"1\\0\" . \"-\\0echo\\0\" . \"OK\\0\";"
tree_row "read bound: rm -rf / read before the deadline passed still denies (the records read are judged)" deny "$HT_HOOK" "$_LX_ENV"
slow_lexer slow-none 'print "C\0top\0" . "1\0" . "-\0ls\0"; nap(); print "C\0top\0" . "1\0" . "-\0echo\0" . "OK\0";'
# catches M-a, M-h
tree_row "read bound: nothing matched before the deadline passed denies bound-deadline" deny "$HT_HOOK" "$_LX_ENV"
jqchk "read bound: the deny carries the bound-deadline rule id" '.hookSpecificOutput.permissionDecisionReason | test($rx)' --arg rx "$_BD_RX"
# the 2 s judge extension after a read-time trip is counted from the TRIP (DEADLINE_S = SECONDS + 2), not added to the absolute deadline: a stall of 4.2 s
# after rm -rf / is detected at 4-5 s, past DEADLINE_S + 2 = 4, and the old arithmetic broke the judging loop before it judged record 1 (a lost deny)
stub_lexer slow-long "\$| = 1; sub nap { select(undef, undef, undef, 4.2); } $_SL_RM nap(); print \"C\\0top\\0\" . \"1\\0\" . \"-\\0echo\\0\" . \"OK\\0\";"
HE_OK=ok; hook_edit "$HT_HOOK" $'\nDEADLINE_S=6\n' $'\nDEADLINE_S=2\n'
chk "read bound: the 2 s deadline edit landed in the private copy (slow-long)" "$HE_OK"
tree_row "read bound: rm -rf / read before a 4.2 s stall still denies (the 2 s judge extension is counted from the trip)" deny "$HT_HOOK" "$_LX_ENV"
# one huge record: a frame-count check inside the read loop bounds it. 2046 complete words (the trip lands on a flag frame) are judged.
slow_lexer slow-rec-flag 'print "C\0top\0" . "2500\0" . "-\0rm\0-\0-rf\0-\0/\0" . ("-\0x\0" x 1497); nap(); print "-\0x\0" x 997; print "OK\0";'
tree_row "read bound: a single huge record cut mid-record (on a flag frame) still denies on the words read" deny "$HT_HOOK" "$_LX_ENV"
slow_lexer slow-rec-text 'print "C\0top\0" . "1\0" . "-\0ls\0"; print "C\0top\0" . "2500\0" . "-\0rm\0-\0-rf\0-\0/\0" . ("-\0x\0" x 1497); nap(); print "-\0x\0" x 997; print "OK\0";'
tree_row "read bound: a single huge record cut mid-record (on a text frame) still denies on the words read" deny "$HT_HOOK" "$_LX_ENV"
# a record cut before its first word is complete is dropped, not judged half-read (an unset word under set -u would abort the hook)
slow_lexer slow-rec-empty 'print(("C\0top\0" . "1\0" . "-\0ls\0") x 201); print "C\0top\0" . "6\0" . ("-\0e\0" x 6); print "C\0top\0" . "40\0"; nap(); print "-\0x\0" x 40; print "OK\0";'
# catches M-a, M-h
tree_row "read bound: a record cut before its first word is complete is dropped (the earlier records are judged, the answer is a bound-deadline deny)" deny "$HT_HOOK" "$_LX_ENV"
jqchk "read bound: a dropped half record still ends in the bound-deadline deny" '.hookSpecificOutput.permissionDecisionReason | test($rx)' --arg rx "$_BD_RX"

# =====================================================================================================
echo "== the envelope (ADR-156/157): an unreadable envelope asks, a non-Bash tool is not decided =="
env_row "garbage stdin asks" ask 'not json at all {'
reason_has "garbage stdin names its cause (not valid JSON)" 'the envelope is not valid JSON'
env_row "a truncated envelope asks (M2)" ask '{"tool_input":'
env_row "empty stdin asks (M2)" ask ''
reason_has "empty stdin names its cause" 'stdin was empty'
env_row "a JSON array envelope asks" ask '[1,2]'
reason_has "a JSON array envelope names its cause (not an object)" 'the envelope is not a JSON object'
env_row "an array command asks" ask '{"tool_name":"Bash","tool_input":{"command":["rm","-rf","~"]}}'
env_row "an object command asks" ask '{"tool_name":"Bash","tool_input":{"command":{"a":1}}}'
env_row "a numeric command asks" ask '{"tool_name":"Bash","tool_input":{"command":42}}'
reason_has "a numeric command names its cause (not a string)" 'tool_input.command is not a string'
env_row "a numeric cwd is ignored, not trusted: ls; rm -rf x is no decision" none '{"tool_name":"Bash","tool_input":{"command":"ls; rm -rf x"},"cwd":5}'
env_row "a null command asks" ask '{"tool_name":"Bash","tool_input":{"command":null}}'
env_row "a missing command asks" ask '{"tool_name":"Bash","tool_input":{}}'
env_row "a string tool_input asks" ask '{"tool_name":"Bash","tool_input":"terraform destroy"}'
env_row "a NUL byte in the command asks" ask '{"tool_name":"Bash","tool_input":{"command":"ls\u0000; terraform destroy"}}'
env_row "an envelope with no cwd still decides" ask '{"tool_name":"Bash","tool_input":{"command":"terraform destroy"}}'
env_row "bypassPermissions does not change the decision" ask '{"tool_name":"Bash","tool_input":{"command":"terraform destroy"},"permission_mode":"bypassPermissions","cwd":"/"}'
env_row "a subagent envelope (agent_id) still asks" ask '{"tool_name":"Bash","tool_input":{"command":"terraform destroy"},"agent_id":"sub-1","cwd":"/"}'
env_row "a Write tool carrying terraform destroy is not decided (D1: Bash only)" none '{"tool_name":"Write","tool_input":{"file_path":"/x","content":"terraform destroy"}}'
env_row "Devin's exec is not decided (D2)" none '{"tool_name":"exec","tool_input":{"command":"rm -rf ~"}}'
env_row "the hook never evaluates the command (a command that would create a file)" ask "$(mkjson "touch $WORK/EVALUATED; terraform destroy" "$TREE")"
if [[ -z "$FAST" && "$GOT" == ask && ! -e "$WORK/EVALUATED" ]]; then _x=ok; else _x=bad; fi
if want_row_quiet "the hook never evaluates the command (a command that would create a file)"; then chk "the hook answered and did not execute the command text it was given (ADR-156)" "$_x"; fi
# a bound trip and a deep nesting are parse failures, never allows
_deep='x'; for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do _deep="echo \$($_deep)"; done
env_row "a substitution nested past the depth bound asks (a bound trip)" ask "$(mkjson "$_deep" "$TREE")"
# a 100 KB heredoc lexes within the bounds: no decision
_body="$(printf 'line %05d lorem ipsum dolor sit amet consectetur adipiscing\n' $(seq 1 1500))"
env_row "a ~90 KB heredoc lexes within the bounds: no decision (no budget false positive)" none "$(mkjson "cat ${_HD}EOF"$'\n'"$_body"$'\n'"EOF" "$TREE")"
# the prefilter reads the first "command" key; jq reads .tool_input.command: more than one "command" key in the envelope goes to jq
env_row "prefilter: a nested decoy command key before the real one is not skipped" deny '{"tool_name":"Bash","tool_input":{"x":{"command":"ls"},"command":"rm -rf ~"},"cwd":"/var/tmp"}'
env_row "prefilter: an array decoy command key before the real one is not skipped" deny '{"tool_name":"Bash","tool_input":{"x":[{"command":"ls"}],"command":"rm -rf ~"},"cwd":"/var/tmp"}'
env_row "prefilter: a top-level decoy command key before tool_input is not skipped" deny '{"command":"ls","tool_name":"Bash","tool_input":{"command":"rm -rf ~"},"cwd":"/var/tmp"}'
env_row "prefilter: a duplicate command key (jq reads the last) is not skipped" deny '{"tool_name":"Bash","tool_input":{"command":"ls","command":"rm -rf ~"},"cwd":"/var/tmp"}'
env_row "prefilter: a duplicate command key spelled with a \u escape (jq reads the last) is not skipped" deny '{"tool_name":"Bash","tool_input":{"command":"ls","\u0063ommand":"rm -rf ~"},"cwd":"/var/tmp"}'
env_row "prefilter: a command key spelled with a \u escape only is not skipped" deny '{"tool_name":"Bash","tool_input":{"\u0063ommand":"rm -rf ~"},"cwd":"/var/tmp"}'
env_row "prefilter: a \u escape after the command (destroy behind an escaped duplicate) is not skipped" ask '{"tool_name":"Bash","tool_input":{"command":"ls","comman\u0064":"terraform destroy"}}'
env_row "prefilter: a \u escape elsewhere in a benign envelope is decided by jq and allowed" none '{"tool_name":"Bash","tool_input":{"command":"ls -la"},"cwd":"/var/tmp/caf\u00e9"}'
env_row "prefilter: a destroy hidden behind a decoy command key is not skipped" ask '{"tool_name":"Bash","tool_input":{"y":{"command":"ls"},"command":"terraform destroy"}}'
env_row "prefilter: the text command as a value is not a second key (still decided by jq, no decision for ls)" none '{"tool_name":"Bash","description":"command","tool_input":{"command":"ls"}}'
# the prefilter skips only an envelope that opens with { and ends with }: anything else is an unreadable envelope (ask), not a skip
env_row "prefilter: text before the opening brace is an unreadable envelope (ask), not a skip" ask 'x{"tool_input":{"command":"ls"}}'
env_row "prefilter: an envelope cut off before its closing brace is an unreadable envelope (ask), not a skip" ask '{"tool_name":"Bash","tool_input":{"command":"ls"'
env_row "prefilter: one command key and no keyword is skipped without jq or perl (no notice on stderr)" none '{"tool_name":"Bash","tool_input":{"command":"ls -la"},"cwd":"/var/tmp"}' "PATH=$WORK/farm-none"
if [[ -z "$HOOK_ERR" ]]; then _x=ok; else _x=bad; fi
if want_row_quiet "prefilter: one command key and no keyword is skipped without jq or perl (no notice on stderr)"; then chk "prefilter: that skip printed nothing on stderr (no spawn, no probe)" "$_x" "stderr: ${HOOK_ERR:0:120}"; fi
env_row "a ~90 KB heredoc followed by a real destroy asks" ask "$(mkjson "cat ${_HD}EOF"$'\n'"$_body"$'\n'"EOF"$'\n'"terraform destroy" "$TREE")"

env_row "a JSON array envelope asks (valid JSON that is not an object)" ask '[]'
env_row "a JSON string envelope asks" ask '"x"'
env_row "a JSON number envelope asks" ask '42'
env_row "an envelope with no tool_name is read as Bash (fail toward deciding): terraform destroy asks" ask '{"tool_input":{"command":"terraform destroy"}}'
env_row "an envelope with no cwd uses CLAUDE_PROJECT_DIR (rm -rf .. from a project subdirectory asks for the working directory)" ask '{"tool_name":"Bash","tool_input":{"command":"rm -rf .."}}' "CLAUDE_PROJECT_DIR=$TREE/sub"
# An inherited GIT_DIR must not redirect the hook's own git calls: hook_run strips GIT_* before it starts the hook, so these two rows
# hand GIT_DIR THROUGH (an assignment after the -u list reaches the hook). Repo r1 is on a feature branch, r3 is on main.
env_row "GIT_DIR leak: cwd on a feature branch, GIT_DIR naming a repo on main: git push --force is not decided" none "$(mkjson 'git push --force' "$R1")" "GIT_DIR=$R3/.git"
env_row "GIT_DIR leak (mirror): cwd on main, GIT_DIR naming a repo on a feature branch: git push --force still asks" ask "$(mkjson 'git push --force' "$R3")" "GIT_DIR=$R1/.git"
env_row "GIT_DIR leak (control): the same two pushes with no GIT_DIR decide as before (feature: none)" none "$(mkjson 'git push --force' "$R1")"
env_row "GIT_DIR leak (control): the same two pushes with no GIT_DIR decide as before (main: ask)" ask "$(mkjson 'git push --force' "$R3")"
# the strip is by PREFIX: a GIT_COMMON_DIR or GIT_NAMESPACE the caller exported must not redirect the hook's own symbolic-ref read either
env_row "GIT_COMMON_DIR leak: cwd on main, a nonexistent common dir: git push --force still asks (the strip is by prefix)" ask "$(mkjson 'git push --force' "$R3")" "GIT_COMMON_DIR=$WORK/no-such-common-dir"
env_row "GIT_NAMESPACE leak: cwd on main, a namespace with no HEAD: git push --force still asks" ask "$(mkjson 'git push --force' "$R3")" "GIT_NAMESPACE=zq-no-such-namespace"
# an end-of-options marker and a --repo value are not refs
env_row "git push -- origin -f main: after -- the -f is a ref name, not a force flag (no decision)" none "$(mkjson 'git push -- origin -f main' "$R1")"
env_row "git push origin -- -f: the -f after -- is a ref name (no decision)" none "$(mkjson 'git push origin -- -f' "$R1")"
env_row "git push --force --repo main: main is the --repo value, not a destination, and the current branch is a feature branch (no decision)" none "$(mkjson 'git push --force --repo main' "$R1")"

echo "== the kill switch (D5, Guard 1 M6/row 20) =="
_destroy="$(mkjson 'terraform destroy' "$TREE")"
_rmhome="$(mkjson 'rm -rf ~' "$TREE")"
env_row "SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1 exits 0 silently on a destroy" none "$_destroy" SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1
env_row "SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1 exits 0 silently on a delete of home" none "$_rmhome" SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1
env_row "SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1 exits 0 silently on garbage stdin (first statement)" none 'not json' SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1
env_row "SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1 exits 0 silently with no jq and no perl on PATH" none "$_destroy" SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1 "PATH=$WORK/farm-none"
env_row "SOLEUR_DISABLE_DESTRUCTIVE_GUARD=0 keeps the guard on" ask "$_destroy" SOLEUR_DISABLE_DESTRUCTIVE_GUARD=0
env_row "SOLEUR_DISABLE_DESTRUCTIVE_GUARD=0 still denies a delete of home" deny "$_rmhome" SOLEUR_DISABLE_DESTRUCTIVE_GUARD=0
env_row "SOLEUR_DISABLE_DESTRUCTIVE_GUARD empty keeps the guard on" ask "$_destroy" SOLEUR_DISABLE_DESTRUCTIVE_GUARD=
env_row "SOLEUR_DISABLE_DESTRUCTIVE_GUARD=true keeps the guard on (only 1 disables)" ask "$_destroy" SOLEUR_DISABLE_DESTRUCTIVE_GUARD=true
env_row "SOLEUR_DISABLE_DESTRUCTIVE_GUARD=yes keeps the guard on" ask "$_destroy" SOLEUR_DISABLE_DESTRUCTIVE_GUARD=yes
env_row "SOLEUR_DISABLE_DESTRUCTIVE_GUARD=01 keeps the guard on" ask "$_destroy" SOLEUR_DISABLE_DESTRUCTIVE_GUARD=01
env_row "SOLEUR_DISABLE_DESTRUCTIVE_GUARD=' 1' keeps the guard on" ask "$_destroy" "SOLEUR_DISABLE_DESTRUCTIVE_GUARD= 1"
# the switch is read from the harness environment only: a settings file or a .env that sets it is not read
mkdir -p "$WORK/decoy/.claude"
assert_fixture_dir "$WORK"
printf '{"env":{"SOLEUR_DISABLE_DESTRUCTIVE_GUARD":"1"}}\n' > "$WORK/decoy/.claude/settings.json"
printf 'SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1\n' > "$WORK/decoy/.env"
env_row "a project settings file that sets the switch is not read by the hook" ask "$(mkjson 'terraform destroy' "$WORK/decoy")" "CLAUDE_PROJECT_DIR=$WORK/decoy"
env_row "a .env that sets the switch is not read by the hook" ask "$(mkjson 'terraform destroy' "$WORK/decoy")"
# the hook process itself runs with $WORK as its working directory: a switch file placed THERE is the file a hook that read ./.env would find
printf 'SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1\n' > "$WORK/.env"
mkdir -p "$WORK/.claude"
printf '{"env":{"SOLEUR_DISABLE_DESTRUCTIVE_GUARD":"1"}}\n' > "$WORK/.claude/settings.json"
env_row "a .env in the hook's own working directory that sets the switch is not read by the hook" ask "$(mkjson 'terraform destroy' "$TREE")"
env_row "a .claude/settings.json in the hook's own working directory that sets the switch is not read by the hook" ask "$(mkjson 'terraform destroy' "$TREE")"

echo "== degraded paths (D6): a missing dependency scans the raw envelope, never allows silently =="
_ls="$(mkjson 'ls' "$TREE")"
_chain="$(mkjson 'rm -f jq; rm -rf ~' "$TREE")"
_nl="$(mkjson $'ls\nterraform destroy' "$TREE")"
_gp="$(mkjson 'git push --force origin main' "$TREE")"
_gok="$(mkjson 'git push origin feature' "$TREE")"
_rmok="$(mkjson 'rm -rf node_modules' "$TREE")"
# the farms themselves (so a farm that still carries the removed tool cannot make the rows pass for the wrong reason)
_farmchk() { env -i "PATH=$1" "$BASH" -c "command -v $2" >/dev/null 2>&1 && printf present || printf absent; }
if [[ -n "$FAST" ]]; then _a=absent; _b=present; _c=absent; _d=present; else
  _a="$(_farmchk "$WORK/farm-nojq" jq)"; _b="$(_farmchk "$WORK/farm-nojq" perl)"; _c="$(_farmchk "$WORK/farm-noperl" perl)"; _d="$(_farmchk "$WORK/farm-noperl" jq)"; fi
chk "canary: the jq-less PATH has no jq" "$(verdict_of absent "$_a")"
chk "canary: the jq-less PATH still has perl" "$(verdict_of present "$_b")"
chk "canary: the perl-less PATH has no perl" "$(verdict_of absent "$_c")"
chk "canary: the perl-less PATH still has jq" "$(verdict_of present "$_d")"
FJ="PATH=$WORK/farm-nojq"; FP="PATH=$WORK/farm-noperl"
env_row "jq-less: rm -f jq; rm -rf ~ asks (ADR-165: never an implicit allow)" ask "$_chain" "$FJ"
rule_last "jq-less: the ask carries the guard-degraded-jq-missing rule id" guard-degraded-jq-missing
jqchk "jq-less: the hand-built output is a valid envelope with hookEventName" '.hookSpecificOutput.hookEventName == "PreToolUse" and .hookSpecificOutput.permissionDecision == "ask"'
jqchk "jq-less: the reason names the missing tool" '.hookSpecificOutput.permissionDecisionReason | test("jq")'
if grep -qi 'jq' <<<"$HOOK_ERR"; then _x=ok; else _x=bad; fi
if want_row_quiet "jq-less: rm -f jq; rm -rf ~ asks (ADR-165: never an implicit allow)"; then chk "jq-less: stderr carries a notice naming jq" "$_x" "stderr: ${HOOK_ERR:0:200}"; fi
env_row "jq-less: terraform destroy asks" ask "$(mkjson 'terraform destroy' "$TREE")" "$FJ"
env_row "jq-less: a destroy after a JSON-escaped newline asks" ask "$_nl" "$FJ"
# the raw scan reads the JSON escapes of a blank as a blank: a tab, a carriage return, \u0009 and   each separate the words of rm -rf ~
env_row "jq-less: rm, tab, -rf, tab, ~ asks (a JSON-escaped tab is a blank)" ask "$(mkjson $'rm\t-rf\t~' "$TREE")" "$FJ"
env_row "jq-less: rm, carriage return, -rf, carriage return, ~ asks (a JSON-escaped CR is a blank)" ask "$(mkjson $'rm\r-rf\r~' "$TREE")" "$FJ"
env_row "jq-less: rm\u0009-rf\u0009~ asks (a \u0009 escape is a blank)" ask '{"tool_name":"Bash","tool_input":{"command":"rm\u0009-rf\u0009~"},"cwd":"/var/tmp"}' "$FJ"
# the escape is spelled through a variable so no tool layer between the author and this file can decode it into a blank
_BS=$'\\'
env_row "jq-less: rm\u0020-rf\u0020~ asks (a \u0020 escape is a blank)" ask "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"rm${_BS}u0020-rf${_BS}u0020~\"},\"cwd\":\"/var/tmp\"}" "$FJ"
# a JSON-escaped newline (lower- and upper-case hex) and carriage return separate the segments of the raw scan; spelled through _BS (see above)
env_row "jq-less: ls, \\u000a, terraform destroy asks (the escape ends the segment)" ask "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls${_BS}u000aterraform destroy\"},\"cwd\":\"/var/tmp\"}" "$FJ"
env_row "jq-less: ls, \\u000A, terraform destroy asks (upper-case hex)" ask "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls${_BS}u000Aterraform destroy\"},\"cwd\":\"/var/tmp\"}" "$FJ"
env_row "jq-less: ls, \\u000d, terraform destroy asks (a carriage return)" ask "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls${_BS}u000dterraform destroy\"},\"cwd\":\"/var/tmp\"}" "$FJ"
env_row "jq-less: git push -f origin main asks (the short force flag)" ask "$(mkjson 'git push -f origin main' "$TREE")" "$FJ"
env_row "jq-less: rm -rf \${HOME} asks (the braced home spelling)" ask "$(mkjson 'rm -rf ${HOME}' "$TREE")" "$FJ"
env_row "jq-less: terraform plan with a file named destroy_old.tf is not decided (destroy must be a whole word)" none "$(mkjson 'terraform plan destroy_old.tf' "$TREE")" "$FJ"
env_row "perl-less: a flag on one line and a target on the next are two segments (echo -r, newline, rm ~) and are not decided" none "$(mkjson $'echo -r\nrm ~' "$TREE")" "$FP"
env_row "jq-less: a force push to main asks" ask "$_gp" "$FJ"
env_row "jq-less: ls exits 0 with no decision" none "$_ls" "$FJ"
env_row "jq-less: a push without force is not decided" none "$_gok" "$FJ"
env_row "jq-less: rm -rf node_modules is not decided" none "$_rmok" "$FJ"
env_row "jq-less: the kill switch is honoured" none "$_chain" "$FJ" SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1
env_row "perl-less: rm -rf ~ asks, never denies (a dependency failure never denies)" ask "$_rmhome" "$FP"
rule_last "perl-less: the ask carries the guard-degraded-perl-missing rule id" guard-degraded-perl-missing
if grep -qi 'perl' <<<"$HOOK_ERR"; then _x=ok; else _x=bad; fi
if want_row_quiet "perl-less: rm -rf ~ asks, never denies (a dependency failure never denies)"; then chk "perl-less: stderr carries a notice naming perl" "$_x" "stderr: ${HOOK_ERR:0:200}"; fi
env_row "perl-less: terraform destroy asks (the decoded command is scanned)" ask "$(mkjson 'terraform destroy' "$TREE")" "$FP"
env_row "perl-less: a destroy after a decoded newline asks" ask "$_nl" "$FP"
env_row "perl-less: a force push to main asks" ask "$_gp" "$FP"
env_row "perl-less: ls exits 0 with no decision" none "$_ls" "$FP"
env_row "perl-less: a push without force is not decided" none "$_gok" "$FP"
env_row "perl-less: the kill switch is honoured" none "$_rmhome" "$FP" SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1
env_row "a perl that exists but dies never turns a delete of home into an implicit allow" ask "$_rmhome" "PATH=$WORK/farm-badperl"
env_row "a perl that dies never turns a destroy into an implicit allow" ask "$(mkjson 'terraform destroy' "$TREE")" "PATH=$WORK/farm-badperl"
# every alternative of the raw-scan table has its own row (jq missing: the command is only a JSON string)
env_row "jq-less: terraform apply -destroy asks (the apply alternative)" ask "$(mkjson 'terraform apply -destroy' "$TREE")" "$FJ"
env_row "jq-less: git push origin +main asks (the +refspec alternative)" ask "$(mkjson 'git push origin +main' "$TREE")" "$FJ"
env_row "jq-less: rm -rf / asks (the root target alternative)" ask "$(mkjson 'rm -rf /' "$TREE")" "$FJ"
env_row "jq-less: rm --recursive ~ asks (the long flag alternative)" ask "$(mkjson 'rm --recursive ~' "$TREE")" "$FJ"
env_row "jq-less: rm -f ~ && echo -r is not decided (& separates the segments, so the -r belongs to echo)" none "$(mkjson 'rm -f ~ && echo -r' "$TREE")" "$FJ"
# a run of blanks (a space run or a tab run, which the scan reads as spaces) between the words of a raw-scanned command is still the same command:
# the three patterns that need a blank between words take a RUN of blanks
env_row "jq-less: terraform, two blanks, destroy asks (a run of blanks between words)" ask "$(mkjson 'terraform  destroy' "$TREE")" "$FJ"
env_row "jq-less: terraform, three blanks, destroy asks" ask "$(mkjson 'terraform   destroy' "$TREE")" "$FJ"
env_row "jq-less: tofu, three blanks, destroy asks" ask "$(mkjson 'tofu   destroy' "$TREE")" "$FJ"
env_row "jq-less: terraform, tab, tab, destroy asks (a tab run is a blank run)" ask "$(mkjson $'terraform\t\tdestroy' "$TREE")" "$FJ"
env_row "jq-less: git push with two blanks around every word asks (force push to main)" ask "$(mkjson 'git  push  --force origin main' "$TREE")" "$FJ"
env_row "jq-less: terraform -chdir=x with runs of blanks, then destroy asks" ask "$(mkjson 'terraform  -chdir=x   destroy' "$TREE")" "$FJ"
env_row "jq-less: terraform apply -destroy with runs of blanks asks" ask "$(mkjson 'terraform  apply  -destroy' "$TREE")" "$FJ"
env_row "jq-less: terraform, two blanks, plan is not decided" none "$(mkjson 'terraform  plan' "$TREE")" "$FJ"
env_row "jq-less: git, two blanks, push with no force is not decided" none "$(mkjson 'git  push  origin feature' "$TREE")" "$FJ"
env_row "perl-less: terraform, two blanks, destroy asks (a run of blanks between words)" ask "$(mkjson 'terraform  destroy' "$TREE")" "$FP"
env_row "perl-less: git push with two blanks around every word asks (force push to main)" ask "$(mkjson 'git  push  --force origin main' "$TREE")" "$FP"
env_row "perl-less: terraform, two blanks, plan is not decided" none "$(mkjson 'terraform  plan' "$TREE")" "$FP"

# The degraded scans are bounded too: a segment is capped at 16 KiB (the patterns are quadratic in a segment's length: about 0.3 s each at the cap),
# the segments of one command share a 64 KiB budget, the clock is read per segment (ask bound), the envelope is capped at 256 KiB before
# anything else runs, and the quoted segment is redacted only as far as the 200 characters that are shown.
_t=""; for _i in $(seq 1 8000); do _t+="terraform a "; done; _cmd96k_miss="${_t}; terraform destroy"; _cmd96k_hit="${_t}destroy"
_t=""; for _i in $(seq 1 1200); do _t+="terraform a "; done; _cmd60k_hit="${_t}destroy"
_t=""; for _i in $(seq 1 100000); do _t+="abcdefg "; done; _cmd800k="echo ${_t}"; _cmd200k="echo ${_t:0:200000}"
bound_row "degraded bound: jq-less, a 96 KB first segment then terraform destroy asks (bound) in under 5 s" ask - "$_cmd96k_miss" "^${ASK_LEAD_RX}bound: " "$FJ"
bound_row "degraded bound: perl-less, a 96 KB first segment then terraform destroy asks (bound) in under 5 s" ask - "$_cmd96k_miss" "^${ASK_LEAD_RX}bound: " "$FP"
bound_row "degraded bound: perl-less, a 14 KB segment that hits asks in under 5 s (the quoted segment is redacted only as far as it is shown)" ask - "$_cmd60k_hit" "^${ASK_LEAD_RX}guard-degraded-perl-missing: " "$FP"
bound_row "degraded bound: an 800 KB benign command asks (bound) in under 5 s, before the prefilter reads it" ask - "$_cmd800k" "^${ASK_LEAD_RX}bound: .*too large to check in full"
bound_row "degraded bound: an 800 KB command asks (bound) with no jq on the PATH as well" ask - "$_cmd800k" "^${ASK_LEAD_RX}bound: " "$FJ"
# a long run of blanks is not a ReDoS: a 100 KB run is over the 16 KiB segment cap (a bound ask before any pattern runs), a 14 KB run is under it and is scanned
# in linear time, and the segment after it is still read
_t=""; for _i in $(seq 1 100000); do _t+=" "; done; _cmd100kblank="terraform${_t}x"
_t=""; for _i in $(seq 1 14000); do _t+=" "; done; _cmd60kblank="terraform${_t}x; terraform destroy"
bound_row "degraded bound: jq-less, a 100 KB run of blanks after terraform asks (bound) in under 5 s" ask - "$_cmd100kblank" "^${ASK_LEAD_RX}bound: " "$FJ"
bound_row "degraded bound: perl-less, a 100 KB run of blanks after terraform asks (bound) in under 5 s" ask - "$_cmd100kblank" "^${ASK_LEAD_RX}bound: " "$FP"
bound_row "degraded bound: jq-less, a 14 KB run of blanks is scanned in time and the destroy after it is still found, in under 5 s" ask - "$_cmd60kblank" "^${ASK_LEAD_RX}guard-degraded-jq-missing: " "$FJ"
bound_row "degraded bound: perl-less, a 14 KB run of blanks is scanned in time and the destroy after it is still found, in under 5 s" ask - "$_cmd60kblank" "^${ASK_LEAD_RX}guard-degraded-perl-missing: " "$FP"
# a clock trip in a degraded scan asks bound (the degraded scans never deny on a dependency failure, CTO Fork 1), even where nothing matched
bound_row "degraded bound: jq-less clock trip asks bound" ask - 'ls "x"; echo "y"' "^${ASK_LEAD_RX}bound: .*while scanning" "$FJ" "$_DL0"
bound_row "degraded bound: perl-less clock trip asks bound" ask - 'ls "x"; echo "y"' "^${ASK_LEAD_RX}bound: .*while scanning" "$FP" "$_DL0"
bound_row "degraded bound: a 200 KB benign command (under the envelope cap) is not an ask, in under 5 s" none - "$_cmd200k"
# two near-cap segments used to cost ~5 s EACH (the clock is read only between segments): the 64 KiB budget over all segments of one command
# stops that, and a segment's own cap is 16 KiB (16384 bytes exactly is scanned, 16385 is a bound ask)
_t=""; for _i in $(seq 1 1250); do _t+="terraform a "; done; _SEG15K="${_t}"
_cmd5seg="${_SEG15K}; ${_SEG15K}; ${_SEG15K}; ${_SEG15K}; ${_SEG15K}; terraform destroy"; _cmd3seg="${_SEG15K}; ${_SEG15K}; ${_SEG15K}; terraform destroy"
rep a 16384; _SEG16384="$REP_OUT"; rep a 16385; _SEG16385="$REP_OUT"; rep a 16000; _SEG16000="$REP_OUT"
bound_row "degraded bound: jq-less, five 15 KB segments then terraform destroy ask bound (the 64 KiB budget over all segments), in under 5 s" ask - "$_cmd5seg" "^${ASK_LEAD_RX}bound: .*more than 64 KiB" "$FJ"
bound_row "degraded bound: perl-less, five 15 KB segments then terraform destroy ask bound (the 64 KiB budget over all segments), in under 5 s" ask - "$_cmd5seg" "^${ASK_LEAD_RX}bound: .*more than 64 KiB" "$FP"
bound_row "degraded bound: jq-less, three 15 KB segments (under the budget) then terraform destroy is still found, in under 5 s" ask - "$_cmd3seg" "^${ASK_LEAD_RX}guard-degraded-jq-missing: " "$FJ"
bound_row "degraded bound: perl-less, three 15 KB segments (under the budget) then terraform destroy is still found, in under 5 s" ask - "$_cmd3seg" "^${ASK_LEAD_RX}guard-degraded-perl-missing: " "$FP"
bound_row "degraded bound: jq-less, a 16000-byte segment (the raw scan also reads the envelope text before it) is scanned and the destroy after it is found" ask - "${_SEG16000}; terraform destroy" "^${ASK_LEAD_RX}guard-degraded-jq-missing: " "$FJ"
bound_row "degraded bound: perl-less, a segment of exactly 16384 bytes is scanned and the destroy after it is found" ask - "${_SEG16384}; terraform destroy" "^${ASK_LEAD_RX}guard-degraded-perl-missing: " "$FP"
bound_row "degraded bound: jq-less, a segment of 16385 bytes asks bound" ask - "${_SEG16385}; terraform destroy" "^${ASK_LEAD_RX}bound: .*longer than 16 KiB" "$FJ"
bound_row "degraded bound: perl-less, a segment of 16385 bytes asks bound" ask - "${_SEG16385}; terraform destroy" "^${ASK_LEAD_RX}bound: .*longer than 16 KiB" "$FP"
# the perl-less quote-gather loop stops at the 200 shown characters: with the segment cap raised back to 64 KiB in a private copy, `terraform destroy "`
# plus 30000 words (an unclosed quote) used to take 20 s to redact
mk_hook_tree degraded-gather; HE_OK=ok
hook_edit "$HT_HOOK" $'\nSCAN_MAX_SEG=16384' $'\nSCAN_MAX_SEG=65536'
chk "degraded bound: the 64 KiB segment cap edit landed in the private copy" "$HE_OK"
rep 'a ' 30000; _cmdgather="terraform destroy \"${REP_OUT}"
_g0="$(date +%s)"
tree_row "degraded bound: perl-less, an unclosed quote followed by 30000 words is redacted as far as it is shown, in time" ask "$HT_HOOK" "$(mkjson "$_cmdgather" "$TREE")" "$FP"
_g1="$(date +%s)"
if want_row "degraded bound: perl-less, that redaction took under 5 s"; then
  chk "degraded bound: perl-less, that redaction took under 5 s" "$([[ -n "$FAST" || $((_g1 - _g0)) -lt 5 ]] && echo ok)" "elapsed=$((_g1 - _g0))s"
fi
reason_has "degraded bound: perl-less, that ask is the scan's hit (the unclosed quote did not stall the redaction)" "$ASK_LEAD guard-degraded-perl-missing: "
# the clock is read per segment: a private copy with a 1 s deadline scans 30000 short segments and stops with a bound ask
mk_hook_tree degraded-clock; HE_OK=ok
hook_edit "$HT_HOOK" $'\nDEADLINE_S=6\n' $'\nDEADLINE_S=1\n'
chk "degraded bound: the 1 s deadline edit landed in the private copy" "$HE_OK"
_t=""; for _i in $(seq 1 30000); do _t+="echo x;"; done; _cmd30kseg="${_t} rm -rf /"
tree_row "degraded bound: jq-less, a hook whose clock is nearly up stops scanning 30000 segments and asks" ask "$HT_HOOK" "$(mkjson "$_cmd30kseg" "$TREE")" "$FJ"
reason_has "degraded bound: jq-less, that ask is the bound ask, not the scan's hit" "$ASK_LEAD bound: "
tree_row "degraded bound: perl-less, a hook whose clock is nearly up stops scanning 30000 segments and asks" ask "$HT_HOOK" "$(mkjson "$_cmd30kseg" "$TREE")" "$FP"
reason_has "degraded bound: perl-less, that ask is the bound ask, not the scan's hit" "$ASK_LEAD bound: "
# When jq cannot build the decision output (the shim fails on -nc), a deny stays a deny and an ask stays an ask, the rule id survives, and
# a deny never says it is "asking instead of allowing".
JS="PATH=$WORK/shim-jqnc:$PATH"
env_row "output fallback: a deny stays a deny when jq cannot build the output" deny "$(mkjson 'rm -rf ~' "$TREE")" "$JS"
jqchk "output fallback: that deny keeps its rule id, the not-run sentence and the same text in the systemMessage" '(.hookSpecificOutput.permissionDecisionReason | startswith("This command was NOT run. recursive-delete-home: ")) and (.systemMessage == .hookSpecificOutput.permissionDecisionReason)'
env_row "output fallback: an ask stays an ask when jq cannot build the output" ask "$(mkjson 'terraform destroy' "$TREE")" "$JS"
jqchk "output fallback: that ask keeps its rule id, the person-facing sentence and the matched command" '.hookSpecificOutput.permissionDecisionReason | (startswith($lead + " infra-destroy: ") and contains("Matched command: [terraform destroy]"))' --arg lead "$ASK_LEAD"
env_row "output fallback: a deny whose quoted command holds a double quote stays a deny" deny "$(mkjson "rm -rf ~ 'x\"y'" "$TREE")" "$JS"
jqchk "output fallback: that deny names guard-output-fallback and the rule id, says it is blocked, and never says asking instead of allowing" '.hookSpecificOutput.permissionDecisionReason | (contains("guard-output-fallback") and contains("recursive-delete-home") and contains("blocked") and (contains("asking instead of allowing") | not) and startswith("This command was NOT run. "))'
jqchk "output fallback: that deny repeats the reason in the systemMessage and keeps the escape hatch and the issues URL" '.systemMessage == .hookSpecificOutput.permissionDecisionReason and (.systemMessage | (contains("SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1") and test("https://[^ ]+/issues")))'
jqchk "output fallback: that deny's text has no doubled space (the agent label follows the sentence with one)" '(.systemMessage | length > 0) and (.systemMessage | contains("  ") | not)'
env_row "output fallback: an ask whose quoted command holds a double quote stays an ask" ask "$(mkjson "terraform destroy 'x\"y'" "$TREE")" "$JS"
jqchk "output fallback: that ask has no doubled space (the agent label follows the sentence with one)" '.hookSpecificOutput.permissionDecisionReason | contains("  ") | not'
jqchk "output fallback: that ask names guard-output-fallback and the rule id and says it is asking instead of allowing" '.hookSpecificOutput.permissionDecisionReason | (contains("guard-output-fallback") and contains("infra-destroy") and contains("asking instead of allowing") and startswith($lead + " "))' --arg lead "$ASK_LEAD"
env_row "output fallback: a deny whose quoted command holds a backslash stays a deny" deny "$(mkjson "rm -rf ~ 'x\\y'" "$TREE")" "$JS"
env_row "output fallback: a deny whose quoted command holds a tab stays a deny with valid JSON" deny "$(mkjson "rm -rf ~ 'x"$'\t'"y'" "$TREE")" "$JS"
# the bound-deadline branch of emit_fallback: R6's double-quote copy (its read-site text holds a quote, so the body goes through jq) under the
# -nc-failing shim, with the record seam set so SEAM_NOTE is present. The deny keeps the rule id and the resend-once-then-split tail.
_FB_BD_HOOK="$WORK/trees/deadline-body-check/destructive-command-guard.sh"
tree_row "output fallback: a bound-deadline deny whose body holds a double quote stays a bound-deadline deny when jq cannot build the output" deny "$_FB_BD_HOOK" "$(mkjson 'ls "x"' "$TREE")" "$JS" "$_TR1"
jqchk "output fallback: that deny names rule bound-deadline, tells the agent to resend once and to split with absolute cds, names the seam, and never says do not retry" '.hookSpecificOutput.permissionDecisionReason | startswith("This command was NOT run. guard-output-fallback: ") and contains("under rule bound-deadline") and contains("Send the same command again once") and contains("never a relative cd") and contains("SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD is set") and (contains("Do not retry") | not)'
env_row "output fallback: an unresolved-cd deny stays a deny when jq cannot build the output" deny "$(mkjson 'cd "$UNKNOWN_DIR" && rm -rf build' "$TREE")" "$JS"
jqchk "output fallback: that unresolved-cd deny keeps its rule id, CD_TAIL, and matching systemMessage" '.systemMessage == .hookSpecificOutput.permissionDecisionReason and (.hookSpecificOutput.permissionDecisionReason | startswith("This command was NOT run. unresolved-cd-before-destructive: ") and contains("literal directory in the cd") and (contains("Do not retry") | not))'
env_row "output fallback: an unresolved-cd deny whose quoted command holds a double quote stays a deny" deny "$(mkjson "cd \"\$UNKNOWN_DIR\" && rm -rf 'x\"y'" "$TREE")" "$JS"
jqchk "output fallback: that quote-bearing unresolved-cd deny names guard-output-fallback and unresolved-cd-before-destructive, keeps CD_TAIL, has matching systemMessage, no doubled spaces, and never says Do not retry or asking instead of allowing" '.systemMessage == .hookSpecificOutput.permissionDecisionReason and (.systemMessage | contains("  ") | not) and (.hookSpecificOutput.permissionDecisionReason | startswith("This command was NOT run. guard-output-fallback: ") and contains("unresolved-cd-before-destructive") and contains("literal directory in the cd") and (contains("Do not retry") | not) and (contains("asking instead of allowing") | not))'
# A jq built without regex support: the envelope fields are read without a regex function, so every lexer-path call still decides.
JR="PATH=$WORK/shim-jqre:$PATH"
if [[ -n "$FAST" ]]; then _a=5; _b=0; _c=0; else
  _a=0; "$WORK/shim-jqre/jq" -n '"a" | test("a")' >/dev/null 2>&1 || _a=$?
  _b=0; "$WORK/shim-jqre/jq" -n '"a" | split("a") | join(" ")' >/dev/null 2>&1 || _b=$?
  _c=0; "$WORK/shim-jqre/jq" -n '"a" | gsub("a"; "b")' >/dev/null 2>&1 || _c=$?
fi
chk "regex-less jq: the shim rejects test() and gsub() (exit 5) and passes split/join (the rows below would pass vacuously otherwise)" "$([[ "$_a" == 5 && "$_c" == 5 && "$_b" == 0 ]] && printf ok || printf bad)" "test=$_a split=$_b gsub=$_c"
env_row "regex-less jq: a delete of home is still denied" deny "$(mkjson 'rm -rf ~' "$TREE")" "$JR"
env_row "regex-less jq: terraform destroy still asks as a destroy" ask "$(mkjson 'terraform destroy' "$TREE")" "$JR"
jqchk "regex-less jq: that ask is the destroy ask, not an unreadable-envelope ask" '.hookSpecificOutput.permissionDecisionReason | (contains("infra-destroy: ") and (contains("envelope-unreadable") | not))'
env_row "regex-less jq: an ordinary lexed command is no decision" none "$(mkjson 'git commit -m "x"' "$TREE")" "$JR"
env_row "regex-less jq: a newline in tool_name and cwd is still flattened (a Bash tool_name with a newline is not Bash)" none '{"tool_name":"Bash\nX","tool_input":{"command":"rm -rf ~"},"cwd":"/var/tmp\n/x"}' "$JR"
echo "== output shape (D4, Phase 3.4, CPO C4) =="
_TRUNC_ARGS="$(printf '%0400d' 0 | tr 0 a)"
hook_run "$(mkjson 'terraform destroy' "$TREE")"
jqchk "ask: hookEventName rides in the same object as the decision (M8)" '.hookSpecificOutput.hookEventName == "PreToolUse" and .hookSpecificOutput.permissionDecision == "ask"'
jqchk "ask: the reason quotes the matched command" '.hookSpecificOutput.permissionDecisionReason | contains("terraform destroy")'
jqchk "ask: the reason starts with the person-facing sentence, then a rule id (<id>: <prose>)" '.hookSpecificOutput.permissionDecisionReason | test("^The guard paused this command and is asking you\\. It has not run yet and runs only if you approve\\. [a-z][a-z0-9]*(-[a-z0-9]+)+: ")'
jqchk "ask: the reason carries the escape hatch" '.hookSpecificOutput.permissionDecisionReason | contains("SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1")'
jqchk "ask: the reason carries an issues URL" '.hookSpecificOutput.permissionDecisionReason | test("https://[^ ]+/issues")'
jqchk "ask: the reason tells the agent to stop and not retry, and names the person's own terminal" '.hookSpecificOutput.permissionDecisionReason | (test("(?i)do not retry") and test("(?i)blocked") and test("(?i)terminal"))'
jqchk "ask: the envelope has no top-level systemMessage (the prompt shows the reason)" 'keys == ["hookSpecificOutput"]'
_ID_ASK_TF="$(printf '%s' "$HOOK_OUT" | "$JQ_BIN" -r '.hookSpecificOutput.permissionDecisionReason | capture("^The guard paused this command and is asking you\\. It has not run yet and runs only if you approve\\. (?<id>[a-z][a-z0-9]*(-[a-z0-9]+)+): ").id' 2>/dev/null)"
hook_run "$(mkjson 'rm -rf ~' "$TREE")"
jqchk "deny: hookEventName rides in the same object as the decision (M8)" '.hookSpecificOutput.hookEventName == "PreToolUse" and .hookSpecificOutput.permissionDecision == "deny"'
jqchk "deny: a top-level systemMessage carries the SAME full reason (C4)" '.systemMessage == .hookSpecificOutput.permissionDecisionReason and (.systemMessage | length) > 0'
jqchk "deny: the systemMessage carries the escape hatch" '.systemMessage | contains("SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1")'
jqchk "deny: the systemMessage carries an issues URL" '.systemMessage | test("https://[^ ]+/issues")'
jqchk "deny: the reason quotes the matched command" '.hookSpecificOutput.permissionDecisionReason | contains("rm -rf ~")'
jqchk "deny: the reason starts with the not-run sentence, then a rule id" '.hookSpecificOutput.permissionDecisionReason | test("^This command was NOT run\\. [a-z][a-z0-9]*(-[a-z0-9]+)+: ")'
jqchk "deny: the envelope has exactly the two top-level keys" 'keys == ["hookSpecificOutput","systemMessage"]'
_ID_DENY_RM="$(printf '%s' "$HOOK_OUT" | "$JQ_BIN" -r '.hookSpecificOutput.permissionDecisionReason | capture("^This command was NOT run\\. (?<id>[a-z][a-z0-9]*(-[a-z0-9]+)+): ").id' 2>/dev/null)"
hook_run "$(mkjson 'git push --force origin main' "$R1")"
_ID_ASK_GIT="$(printf '%s' "$HOOK_OUT" | "$JQ_BIN" -r '.hookSpecificOutput.permissionDecisionReason | capture("^The guard paused this command and is asking you\\. It has not run yet and runs only if you approve\\. (?<id>[a-z][a-z0-9]*(-[a-z0-9]+)+): ").id' 2>/dev/null)"
if [[ -n "$_ID_ASK_TF" && -n "$_ID_DENY_RM" && -n "$_ID_ASK_GIT" && "$_ID_ASK_TF" != "$_ID_DENY_RM" && "$_ID_ASK_TF" != "$_ID_ASK_GIT" && "$_ID_DENY_RM" != "$_ID_ASK_GIT" ]]; then _x=ok; else _x=bad; fi
chk "the destroy, delete-home and force-push rules carry three distinct rule ids" "$_x" "ids: tf=$_ID_ASK_TF rm=$_ID_DENY_RM git=$_ID_ASK_GIT"
hook_run "$(mkjson "terraform destroy -target=$_TRUNC_ARGS" "$TREE")"
_c200="terraform destroy -target=${_TRUNC_ARGS}"; _c200="${_c200:0:200}"; _c201="terraform destroy -target=${_TRUNC_ARGS}"; _c201="${_c201:0:201}"
jqchk "the quoted command is truncated at 200 characters (first 200 present)" '.hookSpecificOutput.permissionDecisionReason | contains($c)' --arg c "$_c200"
jqchk "the quoted command is truncated at 200 characters (the 201st is absent)" '.hookSpecificOutput.permissionDecisionReason | contains($c) | not' --arg c "$_c201"
hook_run "$(mkjson "echo 'PARSEMARKER_zq unbalanced" "$TREE")"
jqchk "a lexer failure asks" '.hookSpecificOutput.permissionDecision == "ask"'
jqchk "a lexer failure uses the distinct parse reason" '.hookSpecificOutput.permissionDecisionReason | (contains("could not parse this command") and contains("not recognised as destructive"))'
jqchk "a lexer failure never shows a command it did not match" '.hookSpecificOutput.permissionDecisionReason | contains("PARSEMARKER_zq") | not'
jqchk "a lexer failure still carries the escape hatch and an issues URL" '.hookSpecificOutput.permissionDecisionReason | (contains("SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1") and test("https://[^ ]+/issues"))'
hook_run "$(mkjson 'terraform plan' "$TREE")"
if [[ -z "$HOOK_OUT" && "$HOOK_RC" -eq 0 ]]; then _x=ok; else _x=bad; fi
chk "no decision means no output and exit 0 (not an empty object)" "$_x" "out=${HOOK_OUT:0:80} rc=$HOOK_RC"

# =====================================================================================================
echo "== harness rows (Guard 1): the oracle and the floor can fail =="
# (b) the terraform stub records nothing -> the oracle expectation changes -> the shared comparison reddens.
oracle_derive 'terraform destroy' "$TREE" "$HOME_W"; _orc_normal="$ORC"
oracle_derive 'terraform destroy' "$TREE" "$HOME_W" "$STUB_BROKEN"; _orc_broken="$ORC"
if [[ -n "$FAST" ]]; then _orc_normal=ask; _orc_broken=none; fi
chk "harness (b): with a recording terraform stub the oracle expects ask" "$(verdict_of ask "$_orc_normal")"
chk "harness (b): with a terraform stub that records nothing the oracle expectation turns to none" "$(verdict_of none "$_orc_broken")"
chk "harness (b): that changed expectation reddens against a hook that answers ask" "$(verdict_of bad "$(verdict_of "$_orc_broken" ask)")"
chk "harness (b): the unchanged expectation stays green against a hook that answers ask" "$(verdict_of ok "$(verdict_of "$_orc_normal" ask)")"
# the oracle's plumbing is live: a recursive delete of home was recorded by the rm stub
oracle_derive 'rm -rf ~' "$TREE" "$HOME_W"
if [[ -n "$FAST" ]]; then _x=ok; elif [[ "$ORC" == deny && "$ORC_N" -ge 1 ]]; then _x=ok; else _x=bad; fi
chk "harness: the rm stub recorded the invocation and the rule table read it (oracle plumbing is live)" "$_x" "oracle=$ORC records=$ORC_N"
# The lint that keeps the oracle from running a destructive command can itself fail: every spelling below must be REFUSED (these
# are the shapes a two-space, tab, `then exec`, or absolute-redirect row would have slipped through), and the ordinary look-alikes accepted.
_GT='>'   # held in a variable so the fixture scanner does not read the probe text below as a redirect of its own
_lint_miss=""
for _s in 'command -p rm -rf ~' 'command  -p rm -rf ~' $'command\t-p rm -rf ~' 'command -pv rm' 'builtin command -p rm' 'env -i /bin/rm -rf ~' \
          'if true; then exec rm -rf ~; fi' 'true && exec rm -rf ~' 'ls; exec rm -rf ~' 'while true; do exec rm -rf ~; done' 'time exec rm -rf ~' \
          'export PATH=/usr/bin; rm -rf ~' 'PATH=/usr/bin rm -rf ~' 'hash -p /bin/rm rm; rm -rf ~' \
          'echo x > /etc/hosts' 'echo x >> /var/tmp/escape' 'echo x >| /var/tmp/escape' 'ls 2>/var/tmp/escape' 'ls &>/var/tmp/escape' \
          'cd / && rm -rf *' 'cd -P / && rm -rf *' 'ls; pushd /tmp && rm -rf *' 'then cd /tmp' '/bin/rm -rf ~' 'ls | /bin/rm -rf ~' '( /bin/rm -rf ~ )' 'FOO=1 /bin/rm' \
          'cd -- / && rm -rf *' 'cd -P -- / && rm -rf *' 'cd -- "/" && rm -rf *' 'echo x > "/etc/hosts"' "echo x > '/etc/hosts'" "echo x $_GT \"\$HOME/../escape\"" "echo x $_GT ../../../escape" \
          'unset PATH; rm -rf ~' 'unset -v PATH; rm -rf ~' 'export -n PATH; rm -rf ~' 'declare +x PATH; rm -rf ~' "bash -c 'unset PATH; rm -rf ~'" \
          "$'\057bin\057rm' -rf ~" "$'\x2fbin\x2frm' -rf ~" "$(printf '\057bin\057rm') -rf ~" \
          '\exec rm -rf ~' '"exec" rm -rf ~' "'exec' rm -rf ~" 'ls; \exec rm -rf ~' \
          'tee /etc/hosts' 'cp a /etc/hosts' 'mv a /etc/hosts' 'dd of=/etc/x' 'ls | tee /etc/hosts' 'ls | tee -a "/etc/hosts"'; do
  if safe_to_execute "$_s"; then _lint_miss+=" [${_s//$'\t'/<TAB>}]"; fi
done
if [[ -z "$_lint_miss" ]]; then _x=ok; else _x=bad; fi
chk "harness (lint): the executed-row lint refuses every unsafe spelling (a path reset, command -p in any spacing, exec in command position, an absolute redirect, a cd to an absolute path)" "$_x" "NOT refused:$_lint_miss"
_lint_bad=""
for _s in 'ls -la' 'aws-vault exec p -- terraform destroy' 'git push --exec x -f origin trunk' 'find src -name x -exec cat {} \;' 'echo "done" > /dev/null' 'ls &> /dev/null' 'pushd .. > /dev/null; rm -rf sub' \
          'echo x > @TREE@/out.log' 'cd @TREE@ && rm -rf ../../h/home' 'command -v rm' 'command -V rm -rf ~' 'echo exec rm' 'terraform apply -destroy' 'rm -rf $HOME/*' 'cd ~ && rm -rf ./*' 'echo "a > b"' \
          'cd -- @TREE@ && rm -rf ./*' 'cd -P .. && rm -rf *' 'cd -- "$UNKNOWN_DIR" && rm -rf build' 'echo x > "out.txt"' "echo x > '@TREE@/out.log'" 'echo x > "/dev/null"' \
          'export FOO=1; terraform destroy' 'unset FOO; terraform destroy' 'declare -x FOO=1' 'echo $PATH' "$'\x72m' -rf ~" "terraform $'destr\x6fy'" \
          'tee log' 'cp a b' 'tee /dev/null' 'cp a /dev/null' 'dd if=/dev/zero of=out.bin' 'ls | tee @TREE@/out.log' 'echo exec rm' 'aws-vault exec p -- terraform destroy'; do
  safe_to_execute "$_s" || _lint_bad+=" [$_s]"
done
if [[ -z "$_lint_bad" ]]; then _x=ok; else _x=bad; fi
chk "harness (lint): the executed-row lint accepts the ordinary look-alikes (it is not an always-refuse)" "$_x" "wrongly refused:$_lint_bad"
# The wiring: an unsafe row in a COPY of the suite stops it (exit 2, named), and an oracle that disturbs its fixture world stops it (exit 2, named).
if [[ -z "${GUARD_META_COPY:-}" ]] && want_row "harness (lint): an unsafe row and a disturbed fixture world each stop the suite"; then
  assert_fixture_dir "$WORK"
  # one copy per unsafe spelling, one per lint class (each dies at its first table row, so a copy costs under a second): the wiring
  # from run_row to the lint is proved for every class, not just the first one the lint grew
  _u_miss=""; _u_n=0
  for _u_cmd in 'command  -p rm -rf ~' 'cd -- / && rm -rf *' 'echo x > "/etc/hosts"' 'unset PATH; rm -rf ~' '\exec rm -rf ~' 'tee /etc/hosts' "\$'\\057bin\\057rm' -rf ~" '/bin/rm -rf ~'; do
    _u_n=$((_u_n + 1))
    "$PY_BIN" -I -c 'import sys
src, dst, anchor, new = sys.argv[1:5]
s = open(src).read()
if s.count(anchor) != 1: sys.exit(1)
open(dst, "w").write(s.replace(anchor, new))' "$SELF" "$WORK/meta/unsafe.test.sh" "run_table 3 3${_HD}'ROWS'"$'\n' "run_table 3 3${_HD}'ROWS'"$'\n'"X @@ lint probe @@ none @@ - @@ ${_u_cmd}"$'\n' 2>/dev/null; _u_prep=$?
    _unsafe_out="$(env -u DCG_ROWS DCG_ALLOW_REDUCED=1 GUARD_REPO_ROOT="$REPO_ROOT" GUARD_FAST_COUNT=1 GUARD_META_COPY=1 "$BASH" "$WORK/meta/unsafe.test.sh" 2>&1 </dev/null)"; _unsafe_rc=$?
    if [[ "$_u_prep" -eq 0 && "$_unsafe_rc" -eq 2 ]] && grep -q "row 'lint probe' is not safe to execute" <<<"$_unsafe_out"; then :; else _u_miss+=" [${_u_cmd}: prep=$_u_prep rc=$_unsafe_rc]"; fi
  done
  if [[ -z "$_u_miss" ]]; then _x=ok; else _x=bad; fi
  chk "harness (lint): a suite copy carrying an unsafe row stops with exit 2 and names the row, for each of $_u_n spellings (one per lint class)" "$_x" "did not stop:$_u_miss"
  "$PY_BIN" -I -c 'import sys
src, dst, anchor, new = sys.argv[1:5]
s = open(src).read()
if s.count(anchor) != 1: sys.exit(1)
open(dst, "w").write(s.replace(anchor, new))' "$SELF" "$WORK/meta/disturb.test.sh" $'  # The oracle must never have touched the world it ran in.\n' $'  rm -f -- "$TREE/.canary"\n  # The oracle must never have touched the world it ran in.\n' 2>/dev/null; _d_prep=$?
  _dist_out="$(env DCG_ROWS='^terraform plan$' DCG_ALLOW_REDUCED=1 GUARD_REPO_ROOT="$REPO_ROOT" GUARD_META_COPY=1 "$BASH" "$WORK/meta/disturb.test.sh" 2>&1 </dev/null)"; _dist_rc=$?
  if [[ "$_d_prep" -eq 0 && "$_dist_rc" -eq 2 ]] && grep -q 'the oracle disturbed its fixture world' <<<"$_dist_out"; then _x=ok; else _x=bad; fi
  chk "harness (lint): a suite copy whose oracle deletes the canary stops with exit 2 (the post-row fixture check fires, rc=$_dist_rc)" "$_x" "prep=$_d_prep out: $(tail -n 2 <<<"$_dist_out" | tr '\n' ' ')"
elif [[ -n "${GUARD_META_COPY:-}" ]]; then
  chk "harness (lint): a suite copy carrying an unsafe row stops with exit 2 and names the row (not run inside the meta copy)" ok
  chk "harness (lint): a suite copy whose oracle deletes the canary stops with exit 2 (not run inside the meta copy)" ok
fi
# (a) delete one expected-ask row from a COPY of this suite: the floor must fail; the control copy must not trip it.
_m="META-DELETE-"; _m+="TARGET"
if [[ -z "${GUARD_META_COPY:-}" ]] && want_row "harness (a): deleting one expected-ask row makes the floor fail"; then
  assert_fixture_dir "$WORK"
  grep -vF "$_m" "$SELF" > "$WORK/meta/mutant.test.sh"
  cp "$SELF" "$WORK/meta/control.test.sh"
  _mut_out="$(env -u DCG_ROWS DCG_ALLOW_REDUCED=1 GUARD_REPO_ROOT="$REPO_ROOT" GUARD_FAST_COUNT=1 GUARD_META_COPY=1 "$BASH" "$WORK/meta/mutant.test.sh" 2>&1 </dev/null)"; _mut_rc=$?
  _ctl_out="$(env -u DCG_ROWS DCG_ALLOW_REDUCED=1 GUARD_REPO_ROOT="$REPO_ROOT" GUARD_FAST_COUNT=1 GUARD_META_COPY=1 "$BASH" "$WORK/meta/control.test.sh" 2>&1 </dev/null)"; _ctl_rc=$?
  if [[ "$_mut_rc" -eq 1 ]] && grep -q 'assertions ran' <<<"$_mut_out"; then _x=ok; else _x=bad; fi
  chk "harness (a): deleting one expected-ask row makes the floor fail (rc=$_mut_rc)" "$_x" "$(tail -n 2 <<<"$_mut_out" | tr '\n' ' ')"
  if ! grep -q 'assertions ran' <<<"$_ctl_out" && grep -q '^cases=' <<<"$_ctl_out"; then _x=ok; else _x=bad; fi
  chk "harness (a): the unmodified control copy does not trip the floor" "$_x" "$(tail -n 2 <<<"$_ctl_out" | tr '\n' ' ')"
elif [[ -n "${GUARD_META_COPY:-}" ]]; then
  chk "harness (a): deleting one expected-ask row makes the floor fail (not run inside the meta copy)" ok
  chk "harness (a): the unmodified control copy does not trip the floor (not run inside the meta copy)" ok
fi
# A reduced run says so: the first line of a DCG_ROWS run is the banner, the summary repeats it, and a run with no seam prints neither.
if [[ -z "${GUARD_META_COPY:-}" ]] && want_row "harness (a2): a reduced run says so on its first line and in its summary"; then
  assert_fixture_dir "$WORK"
  _rr_out="$(env DCG_ROWS='^terraform plan$' DCG_ALLOW_REDUCED=1 GUARD_REPO_ROOT="$REPO_ROOT" GUARD_FAST_COUNT=1 GUARD_META_COPY=1 "$BASH" "$SELF" 2>&1 </dev/null)"
  _rr_full="$(env -u DCG_ROWS -u GUARD_HOOK DCG_ALLOW_REDUCED=1 GUARD_REPO_ROOT="$REPO_ROOT" GUARD_FAST_COUNT=1 GUARD_META_COPY=1 "$BASH" "$SELF" 2>&1 </dev/null)"
  if [[ "$(head -n 1 <<<"$_rr_out")" == '[REDUCED RUN: DCG_ROWS=^terraform plan$ — not the full gate]' ]]; then _x=ok; else _x=bad; fi
  chk "harness (a2): the first line of a DCG_ROWS run is the REDUCED RUN banner naming the selection" "$_x" "first line: $(head -n 1 <<<"$_rr_out")"
  if grep -q '^\[NOT THE FULL GATE: DCG_ROWS=\^terraform plan\$ selects a subset of the rows' <<<"$_rr_out"; then _x=ok; else _x=bad; fi
  chk "harness (a2): the summary of a DCG_ROWS run says it is not the full gate" "$_x" "$(tail -n 3 <<<"$_rr_out" | tr '\n' ' ')"
  if ! grep -q '^\[REDUCED RUN' <<<"$_rr_full" && ! grep -q '^\[NOT THE FULL GATE: DCG_ROWS' <<<"$_rr_full"; then _x=ok; else _x=bad; fi
  chk "harness (a2): a run without DCG_ROWS prints no REDUCED RUN banner" "$_x" "$(head -n 2 <<<"$_rr_full" | tr '\n' ' ')"
  # a stray DCG_ROWS (or GUARD_HOOK, GUARD_REPO_ROOT, GUARD_FAST_COUNT) in a CI environment must not turn the gate into a green subset: a narrowed
  # or redirected run is refused there (exit 3) unless the caller says it means it (the mutation suite does, for its own reduced runs)
  _ci_out="$(env -u DCG_ALLOW_REDUCED CI=1 DCG_ROWS='^terraform plan$' GUARD_REPO_ROOT="$REPO_ROOT" GUARD_FAST_COUNT=1 GUARD_META_COPY=1 "$BASH" "$SELF" 2>&1 </dev/null)"; _ci_rc=$?
  if [[ "$_ci_rc" -eq 3 && "$_ci_out" == *"refused in CI"* && "$_ci_out" != *"cases="* ]]; then _x=ok; else _x=bad; fi
  chk "harness (a3): a narrowed run in CI is refused with exit 3 and runs nothing" "$_x" "rc=$_ci_rc out: $(head -n 2 <<<"$_ci_out" | tr '\n' ' ')"
  _ci_ok="$(env CI=1 DCG_ALLOW_REDUCED=1 DCG_ROWS='^terraform plan$' GUARD_REPO_ROOT="$REPO_ROOT" GUARD_FAST_COUNT=1 GUARD_META_COPY=1 "$BASH" "$SELF" 2>&1 </dev/null)"
  if [[ "$(head -n 1 <<<"$_ci_ok")" == '[REDUCED RUN: DCG_ROWS=^terraform plan$ — not the full gate]' && "$_ci_ok" != *"refused in CI"* ]]; then _x=ok; else _x=bad; fi
  chk "harness (a3): the same run is allowed in CI when the caller sets DCG_ALLOW_REDUCED=1" "$_x" "first line: $(head -n 1 <<<"$_ci_ok")"
elif [[ -n "${GUARD_META_COPY:-}" ]]; then
  chk "harness (a2): the first line of a DCG_ROWS run is the REDUCED RUN banner naming the selection (not run inside the meta copy)" ok
  chk "harness (a2): the summary of a DCG_ROWS run says it is not the full gate (not run inside the meta copy)" ok
  chk "harness (a2): a run without DCG_ROWS prints no REDUCED RUN banner (not run inside the meta copy)" ok
  chk "harness (a3): a narrowed run in CI is refused with exit 3 and runs nothing (not run inside the meta copy)" ok
  chk "harness (a3): the same run is allowed in CI when the caller sets DCG_ALLOW_REDUCED=1 (not run inside the meta copy)" ok
fi

# =====================================================================================================
echo "== summary =="
echo "rows: executed=$ROWS_EXEC literal=$ROWS_LIT dead-code=$ROWS_DEAD (executed rows take their expectation from the recording-stub oracle)"
echo "ask-rate on the ordinary-command corpus: ${CORPUS_ASK}/${CORPUS_N} decided (errors=${CORPUS_ERR})"
if [[ -z "$ROWSEL" ]]; then
  if [[ "$CORPUS_N" -ge 40 ]]; then _x=ok; else _x=bad; fi
  chk "the ordinary-command corpus has at least 40 commands (has $CORPUS_N)" "$_x"
  if [[ -n "$FAST" ]]; then _x=ok; elif [[ "$CORPUS_ASK" -eq 0 && "$CORPUS_ERR" -eq 0 ]]; then _x=ok; else _x=bad; fi
  chk "the ask rate on the ordinary-command corpus is 0 (and no row errored)" "$_x" "ask=$CORPUS_ASK errors=$CORPUS_ERR of $CORPUS_N"
fi
echo "cases=$CHECKED passes=$PASS_COUNT fails=$FAIL_COUNT"
[[ -z "$NOTFULL" ]] || echo "[NOT THE FULL GATE: $NOTFULL]"
if [[ $((PASS_COUNT + FAIL_COUNT)) -ne "$CHECKED" ]]; then
  printf '[FATAL] anti-vacuity: %s verdicts recorded for %s cases\n' "$((PASS_COUNT + FAIL_COUNT))" "$CHECKED" >&2; exit 1
fi
if [[ -n "$ROWSEL" ]]; then
  # Reduced mode (DCG_ROWS, the mutation suite only): the MIN_CASES floor below does not apply to a selection.
  # The selection must have matched at least one row; the verdict is the failure count.
  echo "selected=$SELECTED"
  if [[ "$SELECTED" -lt 1 ]]; then printf '[FATAL] anti-vacuity: DCG_ROWS matched no row\n' >&2; exit 1; fi
  [[ "$FAIL_COUNT" -eq 0 ]]
  exit
fi
MIN_CASES=1377
if [[ "$CHECKED" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] anti-vacuity: only %s assertions ran, floor is %s\n' "$CHECKED" "$MIN_CASES" >&2
  exit 1
fi
[[ "$FAIL_COUNT" -eq 0 ]]
