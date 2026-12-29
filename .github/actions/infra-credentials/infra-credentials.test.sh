#!/usr/bin/env bash
# #8209 / ADR-241 — executable test for the tiered credential loader.
#
# WHAT THIS PINS, and why a static grep could not.
#
# The loader is a `run:` body inside a composite action. A grep-shaped assertion over
# that YAML pins its SPELLING; it cannot pin what any arm DECIDES. So this suite
# EXTRACTS the body with PyYAML and EXECUTES it under the step's own `shell:` string,
# parsed from action.yml by `parse_loader_shell` (#13627; the builtin `bash` maps to
# GitHub's `bash --noprofile --norc -eo pipefail {0}`) against a stubbed `doppler`.
# Running it under a bare `bash` would make the whole `set -e` defect class structurally
# invisible, and running it under a literal copy of the string would let the string move
# without the rows noticing.
#
# The stub REFUSES a call it was not told to expect (exit 64). A stub that answers the
# same fixture regardless of `-p`/`-c` puts the seam above everything the loader is
# supposed to get right: it cannot tell "asked soleur-infra-privileged/prd" from "asked
# soleur/prd_terraform", so the mis-binding ADR-168 exists to catch would ship green.
set -euo pipefail

# A direct invocation inherits the machine-global 4 GiB /tmp tmpfs; test-all.sh and
# run-registered-suites.sh default this to /var/tmp and a direct run does not.
export TMPDIR="${TMPDIR:-/var/tmp}"

# #13627: bash 4.4 or newer. macOS /bin/bash 3.2 has no BASHOPTS and no BASH_XTRACEFD, so the
# pre-fix-shell mutants below would look clean there (and an empty "${arr[@]}" is fatal under
# `set -u` before 4.4). Refuse rather than report a battery that cannot see its vectors.
if (( BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 4) )); then
  printf 'REFUSED: this suite needs bash >= 4.4; found %s (%s).\n' "$BASH_VERSION" "$BASH" >&2
  exit 2
fi

SUITE="$(basename "$0")"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACTION_YML="$HERE/action.yml"

PASSES=0
FAILURES=()

pass() { PASSES=$((PASSES + 1)); printf '[ok] %s\n' "$1"; }
fail() { FAILURES+=("$1"); printf '[FAIL] %s\n' "$1"; }

# Canonical fixture-root guard, copied BYTE-FOR-BYTE from
# plugins/soleur/test/test-helpers.sh. `fixture-dir-operand-assert.test.sh` compares the
# inline definition against that source and reds on drift -- my first version was a
# two-arm paraphrase that checked only absoluteness, which passes the cases it thought of
# and misses `..`, `/proc`, `/` and the empty string. That is the whole reason the ratchet
# compares bytes rather than behaviour.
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

# ---- Instrument self-test -------------------------------------------------
#
# Drive BOTH helpers once each and refuse to continue unless BOTH counters moved.
# Without this, an edit that makes `fail()` take the pass branch reports a clean run
# having asserted nothing — and the anti-vacuity floor below would not notice, because
# it counts what these helpers increment.
pass "instrument self-test: pass() increments"
fail "instrument self-test: fail() records (EXPECTED — not a real failure)"
if [[ "$PASSES" -ne 1 || "${#FAILURES[@]}" -ne 1 ]]; then
  printf 'INSTRUMENT SELF-TEST FAILED: passes=%s failures=%s (expected 1/1)\n' \
    "$PASSES" "${#FAILURES[@]}" >&2
  exit 2
fi
# Only the PASSES side is read (by the floor). `FAILURES` is reset wholesale on the next
# line, so a failures counterpart would be a symmetry artifact implying a subtraction that
# does not exist.
FAILURES=()

# ---- Extract the run: body ------------------------------------------------
WORK="$(mktemp -d "${TMPDIR%/}/infra-credentials-test.XXXXXXXX")"
assert_fixture_dir "$WORK"
# The `|| true` is needed: under `set -e` a bare kill with no live server fails the trap and skips the
# cleanup.
DL_PID=""
trap 'kill "$DL_PID" 2>/dev/null || true; rm -rf "$WORK"' EXIT

# One extraction function, used for the real action AND for the Guard 1 mutants below: a mutant
# that went through a different (or no) marker check could be a truncated program that parses
# and answers.
extract_loader() { # <action.yml> <out.sh>
  python3 - "$1" "$2" <<'PY'
import sys, yaml
action = yaml.safe_load(open(sys.argv[1]))
steps = action["runs"]["steps"]
body = None
for s in steps:
    if s.get("id") == "load":
        body = s["run"]
        break
if body is None:
    print("EXTRACTION FOUND NO STEP WITH id: load", file=sys.stderr)
    sys.exit(3)
# Refuse a truncated extraction. A program that parses and answers is worse than an
# absent one: it produces a verdict about the SUT from an instrument that is broken.
for marker in ("PRIV_BUCKET=", "META_FILTER=", "git_data_root_state_pair_half_set",
               "privileged_source_missing", "legacy_hcloud_readonly_absent",
               "MIN_EXPORTED=", "GAR_NAME=",
               "DP_DEPLOY_CHANNEL", "soleur-deploy-channel", "tier_b_deploy_channel",
               "R2_NAMES=", "R2_STANDIN=", "r2_account_tokens_absent", "r2_account_tokens_legacy_arm",
               "r2_account_tokens_aliased", "github_app_runtime_token_input_invalid",
               "#13623-B: the isolated R2 read (BEGIN)", "#13623-B: the isolated R2 read (END)",
               "r2_account_tokens_token_missing", "r2_account_tokens_token_unrequested",
               "r2_account_tokens_unexpected_keys", "DTF_STANDIN=", "doppler_token_tf_absent",
               "doppler_token_tf_aliased", "doppler_token_tf_input_invalid",
               "IFR_STEM=", "inngest_flip_read_token_absent", "inngest_flip_read_token_aliased",
               "inngest_flip_read_token_input_invalid", "inngest_flip_read_token_malformed"):
    if marker not in body:
        print(f"EXTRACTION LOST A DEFINING CONSTRUCT: {marker!r}", file=sys.stderr)
        sys.exit(3)
open(sys.argv[2], "w").write(body)
PY
}
rc=0
extract_loader "$ACTION_YML" "$WORK/loader.sh" || rc=$?
if [[ "$rc" -ne 0 ]]; then
  printf 'CANNOT EXTRACT LOADER BODY (rc=%s) — every row below would be void.\n' "$rc" >&2
  exit 2
fi

# ---- #13627: the shell the loader steps launch under -----------------------
#
# RULED_SHELL is the D1 literal (plan 2026-12-07, decision-challenges.md D1), and this is
# its ONLY copy in the suite: S.1, S.3 and extract_install compare against it, and the
# mutant shells below are DERIVED from it. Long options before `-p` (`bash -p --noprofile`
# fails with `--: invalid option`); `{0}` last; nothing quoted (see parse_loader_shell).
RULED_SHELL='/usr/bin/env -u BASH_ENV -u SHELLOPTS -u BASH_XTRACEFD -u ENV -u BASHOPTS -u PS4 -u POSIXLY_CORRECT -u GLOBIGNORE -u CDPATH -u OPENSSL_CONF -u OPENSSL_MODULES -u GCONV_PATH -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT /usr/bin/bash --noprofile --norc -p -eo pipefail {0}'
# GitHub's documented expansion of the builtin `shell: bash`; also mutant 1 (the pre-fix shell).
PREFIX_SHELL='bash --noprofile --norc -eo pipefail {0}'

# parse_loader_shell <action.yml> — prints the ONE shell string every `run:` step of the
# action declares. Steps are matched by KEY PRESENCE, never by name or id, so a renamed step
# cannot fall out of the check. Fails closed (rc 3) on fewer than 2 run steps, on differing
# values, on any quote, `$`, `;`, `|`, `&`, `<`, `>`, `(`, `)`, backslash or backtick, and
# unless `{0}` is exactly one token and the last one. The quote ban is what makes this
# suite's plain whitespace split provably the runner's split: the runner hands the tail to
# .NET as one argument string, which re-tokenises it with its own quote rules.
parse_loader_shell() { # <action.yml>
  python3 -I - "$1" "$PREFIX_SHELL" <<'PY'
import re, sys, yaml
steps = [s for s in yaml.safe_load(open(sys.argv[1]))["runs"]["steps"] if isinstance(s, dict) and "run" in s]
if len(steps) < 2:
    print("found %d run: steps (expected 2: the install and the load)" % len(steps), file=sys.stderr); sys.exit(3)
vals = [s.get("shell") for s in steps]
if any(v != vals[0] for v in vals):
    print("the run: steps declare DIFFERENT shell: values %r" % (vals,), file=sys.stderr); sys.exit(3)
v = vals[0]
if not isinstance(v, str):
    print("shell: is %r, not a string" % (v,), file=sys.stderr); sys.exit(3)
if v == "bash":
    v = sys.argv[2]
if re.search(r"""['"\\$;|&<>()`]""", v):
    print("shell: %r holds a quote or shell metacharacter" % v, file=sys.stderr); sys.exit(3)
toks = v.split()
if sum("{0}" in t for t in toks) != 1 or toks[-1] != "{0}":
    print("shell: %r must carry {0} exactly once, as the last token" % v, file=sys.stderr); sys.exit(3)
print(v)
PY
}
rc=0
assert_fixture_dir "$WORK"
parse_loader_shell "$ACTION_YML" > "$WORK/loader-shell" || rc=$?
if [[ "$rc" -ne 0 ]]; then
  printf 'CANNOT PARSE THE LOADER SHELL (rc=%s) — every behavioural row below would run under a guess.\n' "$rc" >&2
  exit 2
fi
LOADER_SHELL="$(cat "$WORK/loader-shell")"

# shell_argv <script> — SHELL_ARGV becomes the parsed string (or LOADER_SHELL_OVERRIDE, the
# mutant battery's seam) split on whitespace, with `{0}` replaced by <script>.
shell_argv() {
  local s="${LOADER_SHELL_OVERRIDE:-$LOADER_SHELL}" t
  local -a toks=()
  read -r -a toks < <(printf '%s\n' "$s")
  SHELL_ARGV=()
  for t in "${toks[@]}"; do
    if [[ "$t" == "{0}" ]]; then SHELL_ARGV+=("$1"); else SHELL_ARGV+=("$t"); fi
  done
}

# The #13627 rows' failures are recorded by ROW ID as well, so the suite itself can compare
# the RED set with the one the failing-test commit (2a) declared. ONE literal list: the
# commit body, AC2 and this suite cannot drift apart.
RED_IDS=()
fail_id() { RED_IDS+=("$1"); fail "$2"; }
EXPECTED_RED_2A=(S.1 S.3 extract_install E1 E3 E4 E5 E6 E7 E9 H1 H2 H2b H3 H3b I1 F1)

# ---- The stub ------------------------------------------------------------
assert_fixture_dir "$WORK"
mkdir -p "$WORK/bin"
# (#13627) The stub runs under `bash -p`, so a startup variable a row plants (BASH_ENV, SHELLOPTS,
# an exported function) cannot run inside it. The real doppler is a Go binary that no bash
# startup file reaches; a stub that sourced a planted BASH_ENV would print the canary into the
# payload it serves and make the row not-live for a reason the real CLI does not have.
_stub_bash="$(command -v bash)"
printf '#!%s -p\n' "$_stub_bash" > "$WORK/bin/doppler"
cat >> "$WORK/bin/doppler" <<'STUB'
# Fail CLOSED on anything we were not told to expect. `exit 64` is EX_USAGE.
set -u
args="$*"
echo "doppler $args" >> "${STUB_CALLS:?}"

case "$args" in
  "secrets download --no-file --no-fallback --format json -p soleur-infra-privileged -c prd")
    # (#13623-B, security finding 7) the R2 read token must not reach any Doppler child.
    [[ -z "${DP_R2+set}" ]] || echo "DP_R2 inherited by the broad download" >> "${STUB_CALLS}.inherit"
    # (#13627 F1) A failing download writes STUB_DOWNLOAD_STDERR to stderr first, the way a
    # Doppler auth error can quote the token prefix; the loader must keep it out of the log.
    # (review round 3 ERRFILES) It records WHERE its stderr went and WHAT that file held, through
    # its own fd 2 while the file still exists: the loader's EXIT trap deletes it (row F1).
    if [[ "${STUB_DOWNLOAD_RC:-0}" != "0" ]]; then
      [[ -z "${STUB_DOWNLOAD_STDERR:-}" ]] || printf '%s\n' "$STUB_DOWNLOAD_STDERR" >&2
      readlink "/proc/$$/fd/2" > "${STUB_CALLS}.broaderr-target" 2>/dev/null || true
      cat "/proc/$$/fd/2" > "${STUB_CALLS}.broaderr-snapshot" 2>/dev/null || true
      exit "${STUB_DOWNLOAD_RC}"
    fi
    cat "${STUB_PAYLOAD:?}"
    exit 0
    ;;
  # (#9294) The narrow project's arm. AUTHENTICATED like the legacy `secrets get` below,
  # which the broad download arm deliberately is not: the narrow arm prefixes
  # `DOPPLER_TOKEN=` inline, and a stub answering regardless of the token could not see
  # the prefix being dropped -- the row-1g defect class, one arm over.
  "secrets download --no-file --format json -p soleur-deploy-channel -c prd")
    if [[ "${DOPPLER_TOKEN:-}" != "${STUB_EXPECT_DEPLOY_TOKEN:-dp.st.DEPLOY-FIXTURE}" ]]; then
      echo "Doppler Error: Invalid Auth token (unauthorized)" >&2
      readlink "/proc/$$/fd/2" > "${STUB_CALLS}.dcerr-target" 2>/dev/null || true
      exit 1
    fi
    if [[ "${STUB_DOWNLOAD_RC:-0}" != "0" ]]; then exit "${STUB_DOWNLOAD_RC}"; fi
    cat "${STUB_DEPLOY_PAYLOAD:-${STUB_PAYLOAD:?}}"
    exit 0
    ;;
  # (#13623-B) The isolated R2 project. AUTHENTICATED like the narrow arm: it answers
  # STUB_R2_PAYLOAD only to STUB_EXPECT_R2_TOKEN, so a dropped or swapped `DOPPLER_TOKEN=` prefix
  # is a read failure here (STUB_R2_IGNORE_TOKEN=1 is the Guard 2 harness row's RED seam). A
  # failure writes STUB_R2_STDERR, shaped like an auth error quoting a token prefix, and records
  # WHERE its stderr went and WHAT that file held, read through its own fd 2 while it still
  # exists: the loader's EXIT trap deletes the file when the step ends (row r2i.3).
  "secrets download --no-file --no-fallback --format json -p soleur-r2-account-tokens -c prd")
    [[ -z "${DP_R2+set}" ]] || echo "DP_R2 inherited by the isolated download" >> "${STUB_CALLS}.inherit"
    if [[ "${STUB_R2_RC:-0}" != "0" ]] \
       || { [[ "${STUB_R2_IGNORE_TOKEN:-}" != 1 ]] && [[ "${DOPPLER_TOKEN:-}" != "${STUB_EXPECT_R2_TOKEN:-dp.st.R2-FIXTURE}" ]]; }; then
      [[ -z "${STUB_R2_STDERR:-}" ]] || printf '%s\n' "$STUB_R2_STDERR" >&2
      readlink "/proc/$$/fd/2" > "${STUB_CALLS}.r2err-target" 2>/dev/null || true
      cat "/proc/$$/fd/2" > "${STUB_CALLS}.r2err-snapshot" 2>/dev/null || true
      r="${STUB_R2_RC:-0}"; [[ "$r" != "0" ]] || r=1
      exit "$r"
    fi
    cat "${STUB_R2_PAYLOAD:?}"
    exit 0
    ;;
  # The legacy arm's Tier-A reads. Keyed PER NAME so a test can make the read-only token
  # present or absent INDEPENDENTLY of the read/write one -- a stub answering the same for
  # both could not tell "prefers READONLY" from "reads whatever it is given".
  #
  # AND THE STUB AUTHENTICATES. The real `doppler` rejects a read with no DOPPLER_TOKEN,
  # and the step's `env:` block does not bind one -- so the legacy read is only reachable
  # because the arm prefixes `DOPPLER_TOKEN="$DP_LEGACY"` inline. A stub that answers
  # regardless of the token cannot see that prefix being dropped, and the first version of
  # this arm HAD dropped it: every read failed, `|| legacy_hcloud=""` turned the failure
  # into a value, and rows 1b/1c would have gone green over an arm that exported nothing.
  # The refusal text is shaped like Doppler's own so the arm's auth-vs-absence grep is
  # exercised against something it would actually meet.
  "secrets get HCLOUD_TOKEN_READONLY --plain -p soleur -c prd_terraform"|\
  "secrets get HCLOUD_TOKEN --plain -p soleur -c prd_terraform")
    readlink "/proc/$$/fd/2" > "${STUB_CALLS}.legacyerr-target" 2>/dev/null || true
    if [[ "${DOPPLER_TOKEN:-}" != "${STUB_EXPECT_LEGACY_TOKEN:-dp.st.LEGACY-FIXTURE}" ]]; then
      echo "Doppler Error: Invalid Auth token (unauthorized)" >&2
      exit 1
    fi
    case "$args" in
      *HCLOUD_TOKEN_READONLY*) v="${STUB_HCLOUD_RO:-}" ;;
      *)                       v="${STUB_HCLOUD_RW:-}" ;;
    esac
    [[ -n "$v" ]] || exit 1
    printf '%s' "$v"; exit 0
    ;;
esac

echo "STUB-MISS: doppler $args" >&2
echo "MISS: doppler $args" >> "$STUB_CALLS"
exit 64
STUB
chmod +x "$WORK/bin/doppler"

# Resolve the real binaries to ABSOLUTE paths BEFORE mutating PATH, or the stub dir at
# the front makes anything invoked by name re-enter this shim.
REAL_JQ="$(command -v jq)"
REAL_OPENSSL="$(command -v openssl)"
[[ -x "$REAL_JQ" && -x "$REAL_OPENSSL" ]] || { echo "need jq and openssl" >&2; exit 2; }

# The two CLI-steering env names, joined: a literal `DOPPLER_API_HOST` in this file
# would sit beside run_loader's env -i whitelist indistinguishable from a caller
# setting it -- exactly the thing dc9 proves the loader refuses. Comments may name
# them (the grep's allow-list); the NAMES that reach the environment cannot.
dc_clienv_host="DOPPLER_API""_HOST"
dc_clienv_tls="DOPPLER_VERIFY""_TLS"

# The PATH every launched step body sees: the stub first, then the real jq/openssl, then the system.
LOADER_PATH="$WORK/bin:$(dirname "$REAL_JQ"):$(dirname "$REAL_OPENSSL"):/usr/bin:/bin"
# The `bash` the rows launch is the one on LOADER_PATH, not necessarily this suite's own; it
# needs 4.4 for the same reason (see the refusal at the top).
LOADER_BASH="$(PATH="$LOADER_PATH" command -v bash || true)"
LOADER_BASH_VER="$([[ -x "$LOADER_BASH" ]] && "$LOADER_BASH" --norc --noprofile -c 'printf "%s.%s" "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}"' || true)"
if [[ ! "$LOADER_BASH_VER" =~ ^([0-9]+)\.([0-9]+)$ ]] \
   || (( BASH_REMATCH[1] < 4 || (BASH_REMATCH[1] == 4 && BASH_REMATCH[2] < 4) )); then
  printf 'REFUSED: the bash on the loader PATH (%s) is version [%s]; this suite needs >= 4.4.\n' "$LOADER_BASH" "$LOADER_BASH_VER" >&2
  exit 2
fi

# ---- Harness -------------------------------------------------------------
#
# Runs the extracted body under the STEP's shell (shell_argv), not ours.
#
# (#13627) Three additions. EXTRA_ENV (an array, empty by default) is appended to the `env -i`
# list, so a row can plant a startup variable the way a job-level `env:` would; a later
# assignment of the same name wins, so it can also override RUNNER_TEMP. RUNNER_TEMP is the
# case directory (RUNNER_TEMP_UNSET=1 leaves it out). fd 3 is opened onto a file, so a
# planted BASH_XTRACEFD=3 has somewhere to write that the leak checks read. SEED_HOME_JQ, when
# set, is copied to the inherited HOME as `.jq` before the launch (row H1).
EXTRA_ENV=()
run_loader() {
  local infra="$1" legacy="$2" migrated="$3" payload_json="$4" download_rc="${5:-0}" optin="${6-false}" project="${7:-soleur-infra-privileged}" deploy_tok="${8:-}"
  # Argument 6 is `-` not `:-` too, so gar.1 can pass an explicit "" (D1).
  # Argument 9 (#13199 P3): the R2 account-token opt-in. POSITIONAL, like the App-runtime knob,
  # so it cannot leak into a later row; `-` not `:-`, so an explicit "" reaches the loader (r2.9).
  local r2optin="${9-false}"
  # Arguments 10 and 11 (#13623-B, #13626): the R2 read token (DP_R2) and the doppler-token-tf
  # opt-in. `-` not `:-` for both, so an explicit "" reaches the loader (r2i.2, dtf.4). The
  # isolated project's answer is R2_ISO_JSON (default: the r2_iso_payload fixture).
  local r2tok="${10-}" dtfoptin="${11-false}"
  # (#12158) The inngest-flip-read-token opt-in is NOT positional: rows pass it as IFR_OPTIN=<v> on the
  # call (scoped to that call), and every other row gets "false", the composite default. `-` not `:-`,
  # so an explicit "" reaches the loader (ifr.0).
  local case_dir; case_dir="$(mktemp -d "$WORK/case.XXXXXXXX")"
  assert_fixture_dir "$case_dir"
  printf '%s' "$payload_json" > "$case_dir/payload.json"
  printf '%s' "${R2_ISO_JSON-$(r2_iso_payload)}" > "$case_dir/r2.json"
  : > "$case_dir/calls"
  : > "$case_dir/github_env"
  : > "$case_dir/github_output"
  [[ -z "${SEED_HOME_JQ:-}" ]] || cp -- "$SEED_HOME_JQ" "$case_dir/.jq"
  local -a runner_temp=(RUNNER_TEMP="$case_dir")
  [[ "${RUNNER_TEMP_UNSET:-}" != 1 ]] || runner_temp=()
  shell_argv "${LOADER_SH:-$WORK/loader.sh}"

  set +e
  env -i \
    PATH="$LOADER_PATH" \
    HOME="$case_dir" \
    "${runner_temp[@]}" \
    DP_INFRA="$infra" \
    DP_LEGACY="$legacy" \
    DP_PROJECT="$project" \
    DP_DEPLOY_CHANNEL="$deploy_tok" \
    STUB_EXPECT_DEPLOY_TOKEN="${STUB_EXPECT_DEPLOY_TOKEN:-dp.st.DEPLOY-FIXTURE}" \
    GIT_DATA_ROOT_STATE_MIGRATED="$migrated" \
    GITHUB_APP_RUNTIME_OPT_IN="$optin" \
    R2_ACCOUNT_TOKENS_OPT_IN="$r2optin" \
    DP_R2="$r2tok" \
    DOPPLER_TOKEN_TF_OPT_IN="$dtfoptin" \
    INNGEST_FLIP_READ_OPT_IN="${IFR_OPTIN-false}" \
    STUB_R2_PAYLOAD="$case_dir/r2.json" \
    STUB_EXPECT_R2_TOKEN="${STUB_EXPECT_R2_TOKEN:-dp.st.R2-FIXTURE}" \
    STUB_R2_RC="${STUB_R2_RC:-0}" \
    STUB_R2_STDERR="${STUB_R2_STDERR:-$R2_STDERR_FIX}" \
    STUB_R2_IGNORE_TOKEN="${STUB_R2_IGNORE_TOKEN:-}" \
    STUB_CALLS="$case_dir/calls" \
    STUB_PAYLOAD="$case_dir/payload.json" \
    STUB_DEPLOY_PAYLOAD="${STUB_DEPLOY_PAYLOAD:-}" \
    "$dc_clienv_host=${!dc_clienv_host:-}" \
    "$dc_clienv_tls=${!dc_clienv_tls:-}" \
    STUB_DOWNLOAD_RC="$download_rc" \
    STUB_HCLOUD_RO="${STUB_HCLOUD_RO:-}" \
    STUB_HCLOUD_RW="${STUB_HCLOUD_RW:-}" \
    STUB_EXPECT_LEGACY_TOKEN="${STUB_EXPECT_LEGACY_TOKEN:-dp.st.LEGACY-FIXTURE}" \
    GITHUB_ENV="$case_dir/github_env" \
    GITHUB_OUTPUT="$case_dir/github_output" \
    "${EXTRA_ENV[@]}" \
    "${SHELL_ARGV[@]}" \
    >> "$case_dir/stdout" 2> "$case_dir/stderr" 3> "$case_dir/fd3"
  LOADER_RC=$?
  set -e
  LOADER_DIR="$case_dir"
}
# (#12158) stdout is opened for APPEND (`>>`, a fresh file either way), so a row that sets
# GITHUB_ENV=/dev/stdout through EXTRA_ENV gets the step's log and its $GITHUB_ENV writes in ONE file,
# in the order they happened (both descriptions append). Row ifr.4 reads the mask-before-write order there.

out_get() { grep -E "^$1=" "$LOADER_DIR/github_output" | tail -1 | cut -d= -f2- || true; }

# The KEYS a $GITHUB_ENV file actually defines, parsed the way Actions parses it: a
# `NAME<<` + a delimiter word opens a body that is DATA until the delimiter line, and a `NAME=` line
# outside a body is a key. A bare grep cannot tell the two apart, so it would report a
# contained value as an injection -- failing in the opposite direction from the defect and
# reading just as convincingly.
env_keys() {
  awk '
    pending != "" { if ($0 == pending) pending = ""; next }
    /^[A-Za-z_][A-Za-z0-9_]*<</ { k = $0; sub(/<<.*/, "", k); print k
                                  d = $0; sub(/^[^<]*<</, "", d); pending = d; next }
    /^[A-Za-z_][A-Za-z0-9_]*=/  { k = $0; sub(/=.*/, "", k); print k }
  ' "$LOADER_DIR/github_env"
}
env_has() { grep -qE "^$1<<" "$LOADER_DIR/github_env"; }
said()    { grep -qF -- "$1" "$LOADER_DIR/stdout"; }

env_last() { # <name> — the LAST value $GITHUB_ENV assigns to <name>; prints nothing and returns 1 if none
  awk -v k="$1" '
    pending != "" { if ($0 == pending) { pending = ""; if (cur == k) { val = body; found = 1 } } else { body = (nb++ ? body "\n" : "") $0 }; next }
    /^[A-Za-z_][A-Za-z0-9_]*<[<]/ { cur = $0; sub(/<[<].*/, "", cur); pending = $0; sub(/^[^<]*<[<]/, "", pending); body = ""; nb = 0; next }
    /^[A-Za-z_][A-Za-z0-9_]*=/ { cur = $0; sub(/=.*/, "", cur); if (cur == k) { val = $0; sub(/^[^=]*=/, "", val); found = 1 } }
    END { if (found) { printf "%s", val; exit 0 } exit 1 }
  ' "$LOADER_DIR/github_env"
}

# A realistic payload: the metadata keys Doppler always injects, a multi-line PEM, and
# the git-data state pair.
# The PEM fixture is SYNTHESIZED and split across concatenation. A contiguous
# `-----BEGIN RSA PRIVATE KEY-----` literal matches gitleaks' `private-key` rule and
# GitHub Push Protection even when the bytes are obviously fake, so the source holds no
# such literal while the runtime value keeps the multi-line shape the test needs. Same
# treatment as every other secret-shaped fixture in this repo.
PEM_B="-----BEGIN RSA PRIVATE"" KEY-----"
PEM_E="-----END RSA PRIVATE"" KEY-----"
PEM="${PEM_B}"$'\nQUJDREVG\nR0hJSktM\n'"${PEM_E}"
full_payload() {
  "$REAL_JQ" -n --arg pem "$PEM" --arg ah "$dc_clienv_host" --arg vt "$dc_clienv_tls" '{
    DOPPLER_PROJECT: "soleur-infra-privileged",
    DOPPLER_CONFIG: "prd",
    DOPPLER_ENVIRONMENT: "prd",
    # The FOURTH metadata name. It has no fixture in the original row4 loop, and it is the
    # worst member to lose: exporting DOPPLER_TOKEN into $GITHUB_ENV repoints every later
    # `doppler run --preserve-env` in the job to authenticate as the TIER-B PRIVILEGED
    # token -- strictly worse than the DOPPLER_PROJECT leak the row was written for.
    # Dropping it from META_FILTER was a one-word edit that stayed green.
    DOPPLER_TOKEN: "dp.st.CARRIER-METADATA-NOT-A-SECRET",
    # The rest of the Doppler CLI configuration surface. API_HOST is the worst of them:
    # in $GITHUB_ENV it repoints every later `doppler run --preserve-env` at a different
    # API, sending the credentials of the job to a host of the writer choosing.
    # (The keys interpolate: a literal steering-name in this file is what dc9 guards.)
    ($ah): "https://api.fixture.invalid",
    DOPPLER_DASHBOARD_HOST: "https://dash.fixture.invalid",
    ($vt): "false",
    DOPPLER_TOKEN_TF: "dp.pt.FIXTURE-NOT-A-REAL-TOKEN",
    HCLOUD_TOKEN: "hcloud-fixture",
    CF_API_TOKEN_R2: "cf-fixture",
    CF_API_TOKEN_R2_SOLEUR: "cf-soleur-fixture",
    GITHUB_INFRA_APP_ID: "999999",
    GITHUB_INFRA_APP_INSTALLATION_ID: "888888",
    GITHUB_INFRA_APP_PRIVATE_KEY: $pem,
    TF_STATE_AWS_ACCESS_KEY_ID: "rw-key",
    TF_STATE_AWS_SECRET_ACCESS_KEY: "rw-secret",
    GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID: "gd-key",
    GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY: "gd-secret"
  }'
}

# (#13623-B) The isolated soleur-r2-account-tokens/prd fixture: the metadata the CLI injects plus
# the two R2 names, with values DISTINCT from the broad fixture's (cf-soleur-fixture, cf-fixture)
# and from each other, none a substring of another, so a row can tell which project was delivered.
R2_TOK_FIX="dp.st.R2-FIXTURE"
ISO_SOL="r2iso-cfsoleur-fixture"
ISO_R2="r2iso-cfr2-fixture"
# Shaped like a Doppler auth error quoting a token prefix; split so no contiguous token literal sits here.
R2_STDERR_FIX="dp.st"".R2-STDERR-PREFIX-FIXTURE"
# (#13626) The DOPPLER_TOKEN_TF fixture (dtf.* rows), and the loader's inert stand-in for it, a
# literal here so an edit to the loader's constant reds dtf.0 (which also pins it to the
# infra-validation.yml PR-plan placeholder).
DTF_FIX="dp.pt"".TF-FIXTURE"
DTF_STANDIN_EXPECTED="dp.pt.tierAplaceholderNotARealToken0000000000"
r2_iso_payload() {
  "$REAL_JQ" -cn --arg s "$ISO_SOL" --arg r "$ISO_R2" '{
    DOPPLER_PROJECT: "soleur-r2-account-tokens", DOPPLER_CONFIG: "prd", DOPPLER_ENVIRONMENT: "prd",
    CF_API_TOKEN_R2_SOLEUR: $s, CF_API_TOKEN_R2: $r}'
}
r2_iso() { r2_iso_payload | "$REAL_JQ" -c "${1:-.}"; }

# ======================================================================
# ROW 1 — legacy arm: no Tier-B token, legacy token present.
# ======================================================================
run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
[[ "$LOADER_RC" -eq 0 ]] && pass "row1: legacy arm exits 0" || fail "row1: legacy arm rc=$LOADER_RC"
[[ "$(out_get source)" == "legacy" ]] && pass "row1: source=legacy" || fail "row1: source=$(out_get source)"
[[ "$(out_get git_data_root_state_bucket)" == "soleur-terraform-state" ]] \
  && pass "row1: legacy bucket" || fail "row1: bucket=$(out_get git_data_root_state_bucket)"
said "privileged_source_missing" && pass "row1: names the verdict" || fail "row1: no verdict word"
# The legacy arm may read TIER A (that is its job — see row 1b), but it must never touch
# the PRIVILEGED project: a job with no Tier-B token has no business reaching for one, and
# a read there would mean the arm selection is not actually gating the privileged access.
grep -q 'secrets download' "$LOADER_DIR/calls" \
  && fail "row1: legacy arm read the privileged project" \
  || pass "row1: legacy arm never reads soleur-infra-privileged"

# ======================================================================
# ROW 2 — neither token: fail CLOSED, and say why.
# ======================================================================
run_loader "" "" "" "{}"
[[ "$LOADER_RC" -ne 0 ]] && pass "row2: no credential source is a refusal" || fail "row2: exited 0"
said "no_credential_source" && pass "row2: names the verdict" || fail "row2: no verdict word"

# The inert R2 stand-in the loader writes for a withheld token (#13199 P3). One definition for
# every row below; a literal here, so an edit to the loader's own constant reds rows 3/dc4/r2.*.
R2_STANDIN_EXPECTED="0000000000tierAplaceholder0000000000zzzz"

# ======================================================================
# ROW 3 — Tier-B happy path.
# ======================================================================
run_loader "dp.st.TIERB-FIXTURE" "dp.st.LEGACY-FIXTURE" "" "$(full_payload)"
[[ "$LOADER_RC" -eq 0 ]] && pass "row3: tier_b arm exits 0" || fail "row3: rc=$LOADER_RC stderr=$(cat "$LOADER_DIR/stderr")"
[[ "$(out_get source)" == "tier_b" ]] && pass "row3: source=tier_b" || fail "row3: source=$(out_get source)"
env_has "HCLOUD_TOKEN"    && pass "row3: exports the plain name"  || fail "row3: no plain HCLOUD_TOKEN"
env_has "TF_VAR_hcloud_token" && pass "row3: exports the TF_VAR_ form" || fail "row3: no TF_VAR_hcloud_token"
# #13199 P3 (was P2's "maps through the generic loop"): by DEFAULT the account-wide R2 token is
# WITHHELD -- the name is defined, and its last value is the inert stand-in, not the fixture.
[[ "$(env_last TF_VAR_cf_api_token_r2_soleur)" == "$R2_STANDIN_EXPECTED" ]] \
  && pass "row3: TF_VAR_cf_api_token_r2_soleur is the stand-in by default (withheld, #13199 P3)" \
  || fail "row3: TF_VAR_cf_api_token_r2_soleur=[$(env_last TF_VAR_cf_api_token_r2_soleur >/dev/null && echo '<not the stand-in>' || echo '<undefined>')]"
# The PEM must survive intact: a `printf 'K=V\n'` export truncates at the first newline
# and the provider then reports an unparseable key.
grep -qF -- "$PEM_E" "$LOADER_DIR/github_env" \
  && pass "row3: multi-line PEM exported whole" || fail "row3: PEM truncated"
[[ "$(out_get git_data_root_state_bucket)" == "soleur-terraform-state-privileged" ]] \
  && pass "row3: privileged bucket when the pair is present" \
  || fail "row3: bucket=$(out_get git_data_root_state_bucket)"

# ======================================================================
# ROW 4 — THE METADATA FILTER. Doppler always injects DOPPLER_PROJECT /
# DOPPLER_CONFIG / DOPPLER_ENVIRONMENT. Exporting them would repoint every LATER
# `doppler run` in the job at the carrier project, so the job would read
# soleur-infra-privileged/prd and find none of the names it expects. A whole-job
# failure from a loader that reported success.
# ======================================================================
# (review round 2 TD-F3) The run is OPTED IN to doppler-token-tf and the "kept" assertion reads the
# LAST value: the pre-split stand-in defines TF_VAR_doppler_token_tf in every run, so a bare
# presence check stayed green with DOPPLER_TOKEN_TF added to META_NAMES. Mutant (row4.meta) below.
ROW4_DTF="dp.pt.FIXTURE-NOT-A-REAL-TOKEN"  # full_payload's DOPPLER_TOKEN_TF
p_row4_dtf() { # an opted-in Tier-B run: the real DOPPLER_TOKEN_TF survives the metadata filter
  run_loader "dp.st.TIERB-FIXTURE" "" "" "$(full_payload)" 0 false soleur-infra-privileged "" false "" true
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  [[ "$(env_last TF_VAR_doppler_token_tf || true)" == "$ROW4_DTF" ]] \
    || { R2_WHY="TF_VAR_doppler_token_tf is not the payload's real value (the filter ate it, or the stand-in won)"; return 1; }
}
R2_WHY=""
p_row4_dtf && pass "row4: a real DOPPLER_-prefixed SECRET is kept (an opted-in run's last TF_VAR_doppler_token_tf is the payload value)" \
  || fail "row4: filter was too greedy — DOPPLER_TOKEN_TF is a real secret, not metadata ($R2_WHY)"
for k in DOPPLER_PROJECT DOPPLER_CONFIG DOPPLER_ENVIRONMENT DOPPLER_TOKEN \
         "$dc_clienv_host" DOPPLER_DASHBOARD_HOST "$dc_clienv_tls"; do
  if env_has "$k"; then fail "row4: leaked $k into GITHUB_ENV (would repoint every later doppler run)"
  else pass "row4: filtered $k"; fi
done

# ======================================================================
# ROW 5 — the mis-bound-token case. ADR-168: a service token errors loudly on a
# project/config mismatch. The loader must fail closed, not fall back to legacy.
# ======================================================================
run_loader "dp.st.TIERB-FIXTURE" "dp.st.LEGACY-FIXTURE" "" "{}" 1
[[ "$LOADER_RC" -ne 0 ]] && pass "row5: a failed privileged read is a refusal" || fail "row5: exited 0"
said "privileged_read_failed" && pass "row5: names the verdict" || fail "row5: no verdict word"
[[ "$(out_get source)" != "legacy" ]] && pass "row5: does NOT silently degrade to legacy" \
  || fail "row5: degraded to legacy — a Tier-B job would use Tier-A credentials"

# ======================================================================
# ROW 6 — the all-or-none state key pair.
# ======================================================================
HALF="$("$REAL_JQ" -n '{HCLOUD_TOKEN:"x", GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID:"only-the-id"}')"
run_loader "dp.st.TIERB-FIXTURE" "" "" "$HALF"
[[ "$LOADER_RC" -ne 0 ]] && pass "row6: half-set pair is a refusal" || fail "row6: exited 0"
said "git_data_root_state_pair_half_set" && pass "row6: names the verdict" || fail "row6: no verdict word"

# ======================================================================
# ROW 7 — the post-migration latch. With GIT_DATA_ROOT_STATE_MIGRATED=1 and no pair,
# the legacy bucket is STALE: a run that initialized against it would read and write a
# state object the operator is about to delete.
# ======================================================================
NOPAIR="$("$REAL_JQ" -n '{HCLOUD_TOKEN:"x"}')"
run_loader "dp.st.TIERB-FIXTURE" "" "1" "$NOPAIR"
[[ "$LOADER_RC" -ne 0 ]] && pass "row7: legacy bucket after migration is a refusal" || fail "row7: exited 0"
said "git_data_root_state_legacy_after_migration" && pass "row7: names the verdict" || fail "row7: no verdict word"
# Before the latch the SAME input is fine — this is the pair that makes row 7 a test of
# the latch rather than of the missing pair.
run_loader "dp.st.TIERB-FIXTURE" "" "" "$NOPAIR"
[[ "$LOADER_RC" -eq 0 ]] && pass "row7b: same input WITHOUT the latch is accepted" || fail "row7b: rc=$LOADER_RC"
[[ "$(out_get git_data_root_state_bucket)" == "soleur-terraform-state" ]] \
  && pass "row7b: falls back to the legacy bucket pre-migration" || fail "row7b: wrong bucket"
# ROW 7c (CTO ruling R-1) — the latch on the legacy Tier-A arm: refused before any init, with an
# empty bucket. Row 7d is its control: the same legacy input without the latch is accepted.
run_loader "" "dp.st.LEGACY-FIXTURE" "1" "{}"
if [[ "$LOADER_RC" -ne 0 ]]; then pass "row7c: legacy arm after migration is a refusal"; else fail "row7c: exited 0"; fi
if said "source=legacy verdict=git_data_root_state_legacy_after_migration"; then pass "row7c: names the verdict on the legacy arm"; else fail "row7c: no verdict word"; fi
if [[ "$(out_get source)" == "legacy" && -z "$(out_get git_data_root_state_bucket)" ]]; then
  pass "row7c: source legacy, empty bucket"; else fail "row7c: source/bucket wrong"; fi
run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
if [[ "$(out_get git_data_root_state_bucket)" == "soleur-terraform-state" ]]; then
  pass "row7d: the legacy arm without the latch still emits the shared bucket"; else fail "row7d: wrong bucket"; fi
# ROW 7e — the real caller's inputs (apply-git-data-root-key.yml opts in to doppler-token-tf): the
# latch verdict still wins on the legacy arm.
run_loader "" "dp.st.LEGACY-FIXTURE" "1" "{}" 0 false soleur-infra-privileged "" false "" true
if [[ "$LOADER_RC" -ne 0 ]] && said "source=legacy verdict=git_data_root_state_legacy_after_migration"; then
  pass "row7e: with doppler-token-tf opted in, the latch verdict is the refusal"; else fail "row7e: rc=$LOADER_RC or another verdict"; fi
if [[ -z "$(out_get git_data_root_state_bucket)" ]]; then pass "row7e: empty bucket"; else fail "row7e: bucket emitted"; fi

# ======================================================================
# ROW 8 — the anti-vacuity floor. An empty project exports nothing, and a Tier-B job
# that exported nothing falls through to its own `doppler run` and looks EXACTLY like a
# healthy Tier-B run.
# ======================================================================
run_loader "dp.st.TIERB-FIXTURE" "" "" "$("$REAL_JQ" -n '{DOPPLER_PROJECT:"p",DOPPLER_CONFIG:"c"}')"
[[ "$LOADER_RC" -ne 0 ]] && pass "row8: metadata-only payload is a refusal" || fail "row8: exited 0"
said "privileged_empty" && pass "row8: names the verdict" || fail "row8: no verdict word"

# ======================================================================
# ROW 8b — the R7 backend alias. The R2 backend reads AWS_ACCESS_KEY_ID /
# AWS_SECRET_ACCESS_KEY; after operator step O5b the prd_terraform pair under those names
# is READ-ONLY, so a Tier-B apply that used it could not write state. The read/write pair
# lives in Tier B as TF_STATE_AWS_*, and the loader aliases it onto the plain names so the
# 44 extract sites need only `${AWS_ACCESS_KEY_ID:-<legacy read>}`.
# ======================================================================
run_loader "dp.st.TIERB-FIXTURE" "" "" "$(full_payload)"
env_has "AWS_ACCESS_KEY_ID"     && pass "row8b: aliases the backend key id"     || fail "row8b: no AWS_ACCESS_KEY_ID"
env_has "AWS_SECRET_ACCESS_KEY" && pass "row8b: aliases the backend secret"     || fail "row8b: no AWS_SECRET_ACCESS_KEY"
# The alias must carry the TIER-B value, not the Tier-A one -- an alias pointing at the
# wrong pair is the R7 defect with the appearance of the fix.
# SCOPED to the alias block. A file-wide `grep -F rw-key` is satisfied by the generic
# export loop's own TF_STATE_AWS_ACCESS_KEY_ID / TF_VAR_tf_state_aws_access_key_id lines,
# which carry that value three times before the alias is reached -- so the assertion held
# with the alias pointing at a literal, at the SECRET in the id slot, or at nothing of the
# sort. The heredoc body is the line immediately after the `KEY<<` + delimiter header.
#
# Both of this file's mentions of that form keep a non-identifier character after the `<<`,
# deliberately. scripts/guard-vacuity-floor.test.sh finds each suite's anti-vacuity floor by
# scanning for an `if [[ ... -lt ... ]]` and skips lines it believes sit inside a heredoc BODY
# -- and its parser does not skip comments and allows whitespace after the `<<`. So `<<` (or
# `<< `) followed by a word, even in a `#` line, opens a phantom heredoc whose tag never
# appears; the phantom body then runs to EOF and swallows this file's floor. Measured twice:
# the ratchet reported `no-longer-floor-bearing`, which is the one thing that arm exists to
# catch, and it was right -- the floor really had left the covered set.
# `<[<]` rather than a literal `<<`: the repo-wide `guard-vacuity-floor` ratchet finds each
# suite's anti-vacuity floor by scanning for an `if [[ ... -lt ... ]]`, and it skips lines it
# believes are inside a heredoc BODY. Its heredoc parser is naive, so a bare `<<` here opens a
# phantom heredoc whose delimiter never appears -- the phantom body then runs to EOF and
# SWALLOWS this file's floor at the bottom, which the ratchet reports as
# `no-longer-floor-bearing` (measured: it did exactly that). The awk semantics are identical.
_alias_val() { awk -v k="$1" 'index($0, k) == 1 && $0 ~ /<[<]/ {getline; print; exit}' "$LOADER_DIR/github_env"; }
[[ "$(_alias_val AWS_ACCESS_KEY_ID)" == "rw-key" ]] \
  && pass "row8b: the alias carries the Tier-B read/write KEY ID" \
  || fail "row8b: AWS_ACCESS_KEY_ID aliases $(_alias_val AWS_ACCESS_KEY_ID), want the Tier-B rw-key"
[[ "$(_alias_val AWS_SECRET_ACCESS_KEY)" == "rw-secret" ]] \
  && pass "row8b: the alias carries the Tier-B read/write SECRET" \
  || fail "row8b: AWS_SECRET_ACCESS_KEY aliases $(_alias_val AWS_SECRET_ACCESS_KEY), want the Tier-B rw-secret"
# ...and the two are not the SAME value. An alias that put the secret in the id slot
# satisfied every check above it, and is exactly the R7 defect wearing the fix's clothes.
[[ "$(_alias_val AWS_ACCESS_KEY_ID)" != "$(_alias_val AWS_SECRET_ACCESS_KEY)" ]] \
  && pass "row8b: the id and secret slots carry DIFFERENT values" \
  || fail "row8b: id and secret slots carry the same value"

# ROW 8c — half-set backend pair is a refusal, same reason as the git-data pair.
HALFTF="$("$REAL_JQ" -n '{HCLOUD_TOKEN:"x", TF_STATE_AWS_ACCESS_KEY_ID:"only-the-id"}')"
run_loader "dp.st.TIERB-FIXTURE" "" "" "$HALFTF"
[[ "$LOADER_RC" -ne 0 ]] && pass "row8c: half-set backend pair is a refusal" || fail "row8c: exited 0"
said "tf_state_key_pair_half_set" && pass "row8c: names the verdict" || fail "row8c: no verdict word"

# ROW 8d — NO Tier-B state pair: the loader must NOT alias, so the extract steps' legacy
# fallback is what supplies the backend. Without this row, an alias that fired
# unconditionally (exporting an empty AWS_ACCESS_KEY_ID) would look identical to success
# and would SHADOW the legacy read at every one of the 44 sites.
run_loader "dp.st.TIERB-FIXTURE" "" "" "$("$REAL_JQ" -n '{HCLOUD_TOKEN:"x"}')"
if env_has "AWS_ACCESS_KEY_ID"; then
  fail "row8d: aliased AWS_ACCESS_KEY_ID with no Tier-B pair — an empty alias shadows the legacy fallback at every extract site"
else
  pass "row8d: no alias without a Tier-B pair (legacy fallback stays reachable)"
fi

# ======================================================================
# ROW 1b — THE LEGACY ARM MUST SUPPLY HCLOUD_TOKEN, not merely decline.
#
# Several Tier-B steps read `$HCLOUD_TOKEN` from the JOB environment rather than from
# inside a `doppler run` wrapper (the stock-preflight gates, the
# rung-2 hard reset, the root-key fingerprint attestation). Their own inline reads were
# removed because census row G1g forbids reading a Tier-B name from `prd_terraform`
# outside this action — so if the legacy arm exports nothing, every one of them aborts
# between merge and operator step O3. That is the outage their comments warn about, and
# it would falsify this PR's merge-safety claim.
# ======================================================================
STUB_HCLOUD_RO="ro-token" STUB_HCLOUD_RW="rw-token" run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
[[ "$LOADER_RC" -eq 0 ]] && pass "row1b: legacy arm still exits 0" || fail "row1b: rc=$LOADER_RC"
if env_has "HCLOUD_TOKEN"; then
  pass "row1b: legacy arm exports HCLOUD_TOKEN"
else
  fail "row1b: legacy arm exported NO HCLOUD_TOKEN — every out-of-wrapper consumer aborts before O3"
fi
grep -qF -- "ro-token" "$LOADER_DIR/github_env" \
  && pass "row1b: prefers the READ-ONLY token when present" \
  || fail "row1b: exported value is not the read-only token"

# ROW 1c — (#9927 item 8b, CTO F2b/F6) THERE IS NO FALLBACK TO THE READ/WRITE TOKEN. The
# old row asserted the opposite ("falls back to the read/write token before O5") for the
# merge->O5 window; O5 and O10 are both done (measured 2026-10-20: the read-only name is
# listed in prd_terraform and the read/write name is gone), so the window is spent and the
# fallback is dead code that would silently hand a destroy-capable token to a job that only
# reads. With ONLY the read/write token present the arm must: exit 0 (three callers never
# touch Hetzner; a non-zero exit would break them), export NOTHING named HCLOUD_TOKEN, never
# request the read/write name, never let the read/write sentinel reach the env file or the
# log, and say so with a named verdict whose first suspect is the missing Tier-B secret.
RW_SENTINEL="rw-sentinel-DO-NOT-LEAK-7c1"
bare_rw_read() { grep -qE 'secrets get HCLOUD_TOKEN( |$)' "$LOADER_DIR/calls"; }
# A refused (unmodelled) argv. The SUT's own `|| legacy_hcloud=""` turns the stub's exit 64 into an empty value, so without this
# the stub's refusal is invisible: a read through ANY other spelling (`doppler run -- printenv HCLOUD_TOKEN`) stayed green.
loader_miss() { grep -q '^MISS:' "$LOADER_DIR/calls"; }
# A value-echo probe: a non-blank bad value appearing in ANY stream means an annotation carried the value.
echoed() { if [[ "$1" == *[![:space:]]* ]]; then sentinel_leaked "$1"; else return 1; fi; }
sentinel_leaked() { # <sentinel> — in the env file, the log, or the step output
  grep -qF -- "$1" "$LOADER_DIR/github_env" "$LOADER_DIR/stdout" "$LOADER_DIR/stderr" "$LOADER_DIR/github_output"
}
STUB_HCLOUD_RO="" STUB_HCLOUD_RW="$RW_SENTINEL" run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
[[ "$LOADER_RC" -eq 0 ]] && pass "row1c: only the read/write token present is still rc 0 (non-Hetzner callers)" || fail "row1c: rc=$LOADER_RC"
env_has "HCLOUD_TOKEN" && fail "row1c: exported HCLOUD_TOKEN from a read-only reader's job (the read/write token reached the env)" \
  || pass "row1c: exports no HCLOUD_TOKEN"
loader_miss && fail "row1c: the arm tried an argv the stub does not model (a second read path)" || pass "row1c: the arm read only through modelled argv"
sentinel_leaked "$RW_SENTINEL" && fail "row1c: the read/write sentinel reached the env file, the log or the output" \
  || pass "row1c: the read/write sentinel appears in no stream"
bare_rw_read && fail "row1c: the arm REQUESTED the read/write token from prd_terraform" \
  || pass "row1c: the read log never lists the read/write name"
grep -qE 'secrets get HCLOUD_TOKEN_READONLY ' "$LOADER_DIR/calls" \
  && pass "row1c: the read-only name WAS requested (the negative above is not vacuous)" \
  || fail "row1c: the read-only name was never requested — the 'never requested' rows above proved nothing"
said "::error title=infra-privileged::source=legacy verdict=legacy_hcloud_readonly_absent" \
  && pass "row1c: loud ::error with the named verdict" || fail "row1c: no named ::error verdict"
grep -qE 'verdict=legacy_hcloud_readonly_absent.*privileged_source_missing' "$LOADER_DIR/stdout" \
  && pass "row1c: the verdict names privileged_source_missing as the likelier root cause" \
  || fail "row1c: the verdict does not point at the missing Tier-B secret first"

# ROW 1d — neither present: the SAME verdict, still rc 0 (a Tier-A job that never touches
# Hetzner is a legitimate caller and every consumer already fail-closes loudly on an empty
# token while naming its own gate), nothing exported, and not reported as an auth failure.
STUB_HCLOUD_RO="" STUB_HCLOUD_RW="" run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
[[ "$LOADER_RC" -eq 0 ]] && pass "row1d: no Hetzner token is not fatal for a non-Hetzner caller" || fail "row1d: rc=$LOADER_RC"
said "verdict=legacy_hcloud_readonly_absent" && pass "row1d: names the condition" || fail "row1d: silent"
# ...and names it as an ABSENCE, never as an auth failure. The two send an operator to
# opposite places: "absent" is the expected state after O10 and needs no action, while a
# rejected token means the DOPPLER_TOKEN repo secret is broken. Conflating them is what
# sends someone to Doppler to add a key that is already there.
said "legacy_token_unauthorized" \
  && fail "row1d: reported an AUTH failure for an authenticated read with no key present" \
  || pass "row1d: does not misreport an absent key as an auth failure"
if env_has "HCLOUD_TOKEN"; then
  fail "row1d: exported an EMPTY HCLOUD_TOKEN — shadows nothing and hides the cause"
else
  pass "row1d: exports no empty HCLOUD_TOKEN"
fi

# ROW 1g — THE READ IS AUTHENTICATED, and an auth failure is reported AS one.
#
# This row exists because the defect it kills shipped: the arm's `doppler secrets get` had
# no `DOPPLER_TOKEN=` prefix while the Tier-B arm below it did, the step's `env:` binds no
# DOPPLER_TOKEN, and `2>/dev/null || legacy_hcloud=""` converted the resulting auth failure
# into an empty string. The arm then took its "no token available" branch and warned about
# a missing SECRET. Every symptom of the fix working was present; nothing was exported.
#
# Driving a WRONG token is the only way to separate the two: with the prefix present the
# arm meets Doppler's rejection and must say so; with the prefix deleted the read inherits
# whatever DOPPLER_TOKEN the job has (in the real action: none) and the distinction is
# unreachable.
STUB_EXPECT_LEGACY_TOKEN="dp.st.SOME-OTHER-TOKEN" STUB_HCLOUD_RO="ro-token" STUB_HCLOUD_RW="rw-token" \
  run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
said "legacy_token_unauthorized" \
  && pass "row1g: a rejected Tier-A token is reported as an AUTH failure" \
  || fail "row1g: Doppler rejected the token and the arm did not say so — a broken credential reads as a missing secret"
if env_has "HCLOUD_TOKEN"; then
  fail "row1g: exported an HCLOUD_TOKEN from a read that was never authorized"
else
  pass "row1g: exports nothing when the read was refused"
fi
# NON-VACUITY CONTROL for 1e: the SAME fixture with the RIGHT token must export the value.
# Without this, an arm that never exports anything at all would pass both 1g assertions.
STUB_HCLOUD_RO="ro-token" STUB_HCLOUD_RW="rw-token" run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
grep -qF -- "ro-token" "$LOADER_DIR/github_env" \
  && pass "row1g-control: the same fixture with the correct token DOES export" \
  || fail "row1g-control: the authenticated read exported nothing — 1g proved nothing"

# ROW 1f — $GITHUB_ENV INJECTION. The legacy value comes from `prd_terraform`, which the
# branch-nameable `DOPPLER_TOKEN_WRITE` repo secret can write until operator step O11. With
# a `K=V` export a value carrying a newline writes a SECOND line into $GITHUB_ENV, and
# Actions honours `BASH_ENV` / `LD_PRELOAD` in every later `run:` step — arbitrary code
# execution in a main-only job, from a branch, through the substitution path this action
# exists to close. The heredoc-delimiter form contains it.
STUB_HCLOUD_RO="$(printf 'tok\nBASH_ENV=/tmp/pwn')" STUB_HCLOUD_RW="" \
  run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
if env_keys | grep -cx >/dev/null 'BASH_ENV'; then
  fail "row1f: a newline in the Tier-A value DEFINED a second GITHUB_ENV key (BASH_ENV) — branch-to-main code execution"
else
  pass "row1f: a newline in the Tier-A value defines no second GITHUB_ENV key"
fi
# Non-vacuity: the parser must be able to SEE a key, or the assertion above passes because
# it found nothing at all rather than because nothing was injected.
# (#9927 item 8b) A multi-line value is not a bearer token. Before this change it was
# CONTAINED (exported whole through the heredoc form); the shape check now REFUSES it
# outright, so the injection never reaches $GITHUB_ENV at all. The heredoc form and the
# per-line mask stay as the second line of defence for a value the shape check admits.
env_has "HCLOUD_TOKEN" && fail "row1f: a multi-line read-only value was exported (the shape check did not refuse it)" \
  || pass "row1f: a multi-line read-only value is refused, not exported"
said "verdict=legacy_hcloud_readonly_unusable" \
  && pass "row1f: the refusal is NAMED (unusable, not absent)" \
  || fail "row1f: the multi-line value was refused silently or as a different verdict"
# Non-vacuity: the parser must still be able to SEE a key in the file the same fixture
# class writes, or the BASH_ENV assertion above passes because it found nothing at all.
STUB_HCLOUD_RO="ro.tok-VALID_1~2+3/4=" STUB_HCLOUD_RW="" run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
env_keys | grep -cx >/dev/null 'HCLOUD_TOKEN' \
  && pass "row1f: the env parser resolves the real key (the check is not vacuous)" \
  || fail "row1f: env parser found no keys — the injection assertion above proved nothing"

# ROW 1h — SHAPE GUARD (Guard 1 mutation 8). `[[ -n "$v" ]]` accepts a whitespace-only value,
# which would then be masked, exported and used as a bearer token. A whitespace-only and a
# metacharacter value must each yield the NAMED refusal and NO export; a non-canonical but
# VALID value (every character the bearer charset allows) must still be exported verbatim.
for bad in "   " "tok en" 'tok$(id)' "tok;rm" "tok'q" 'tok"q' "tok|x" "tok&x"; do
  STUB_HCLOUD_RO="$bad" STUB_HCLOUD_RW="$RW_SENTINEL" run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
  if env_has "HCLOUD_TOKEN" || sentinel_leaked "$RW_SENTINEL" || ! said "verdict=legacy_hcloud_readonly_unusable" || echoed "$bad" || loader_miss; then
    fail "row1h: unusable read-only value [$(printf '%s' "$bad" | tr ' ' '_')] was exported, not named, echoed into a stream, or read through an unmodelled argv"
  else
    pass "row1h: unusable read-only value [$(printf '%s' "$bad" | tr ' ' '_')] is refused by name and not exported"
  fi
done
VALID_RO="aZ09._~+/=-valid"
STUB_HCLOUD_RO="$VALID_RO" STUB_HCLOUD_RW="$RW_SENTINEL" run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
[[ "$(env_last HCLOUD_TOKEN)" == "$VALID_RO" ]] \
  && pass "row1h: a non-canonical but VALID read-only value is exported verbatim (must-pass)" \
  || fail "row1h: the valid read-only value was altered or dropped"
sentinel_leaked "$RW_SENTINEL" && fail "row1h: with both tokens present the read/write sentinel reached a stream" \
  || pass "row1h: with both tokens present the read/write sentinel appears in no stream"
bare_rw_read && fail "row1h: with both tokens present the arm still requested the read/write name" \
  || pass "row1h: with both tokens present the read log never lists the read/write name"

# ROW 1i — the new ::error strings are STATIC. A `${` in an annotation text is an expansion of
# something the loader read; the verdict lines must never be able to carry a value.
if awk '/legacy_hcloud_readonly_(absent|unusable)/ && /\$[A-Za-z_{(]/ {bad=1} END {exit bad ? 0 : 1}' "$ACTION_YML"; then
  fail "row1i: a legacy_hcloud_readonly_* annotation contains an expansion"
else
  pass "row1i: the legacy_hcloud_readonly_* annotations are static text"
fi

# ======================================================================
# GUARD 1 MUTANTS (#9927 item 8b). Each mutant is the REAL action.yml with one edit, extracted
# through the SAME function (and the same truncation markers) and driven by the SAME harness.
# A mutant row asserts the mutation LANDED (cmp against the original) and that the
# corresponding row above goes RED on it -- a mutation that did not land reports the baseline,
# which is indistinguishable from a pass.
# ======================================================================
mutant_reds() { # <sed-expr> <label> — 0 when the mutant EXPORTS the read/write token or requests it
  local label="$2" mut="$WORK/action.mut1.yml" msh="$WORK/loader.mut1.sh"
  assert_fixture_dir "$WORK"
  sed -E "$1" "$ACTION_YML" > "$mut"
  if cmp -s "$ACTION_YML" "$mut"; then fail "mutant $label: the mutation did not land"; return 0; fi
  if ! extract_loader "$mut" "$msh" 2>/dev/null; then fail "mutant $label: the mutant could not be extracted (markers lost)"; return 0; fi
  LOADER_SH="$msh" STUB_HCLOUD_RO="" STUB_HCLOUD_RW="$RW_SENTINEL" run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
  if env_has "HCLOUD_TOKEN" || bare_rw_read || sentinel_leaked "$RW_SENTINEL"; then
    pass "mutant $label: caught (the read/write token is requested, exported or leaked)"
  else
    fail "mutant $label: SURVIVED -- the rows above cannot see this mutation"
  fi
}
# 1: the arm reads the read/write name instead of the read-only one.
mutant_reds 's/secrets get HCLOUD_TOKEN_READONLY --plain/secrets get HCLOUD_TOKEN --plain/' "read-the-read-write-name"
# 4: indirection -- the name comes from a variable defaulting to the read/write one, so a
# grep on the literal cannot see it; only the recorded read can.
mutant_reds 's/secrets get HCLOUD_TOKEN_READONLY --plain/secrets get "${rw_name:-HCLOUD_TOKEN}" --plain/' "indirection-via-variable"

# ROW 1e — the Tier-B arm must NOT make these Tier-A reads. In tier_b mode the value comes
# from the privileged project; reading prd_terraform there would re-introduce exactly the
# dependency this change removes, and the stub would record the call.
run_loader "dp.st.TIERB-FIXTURE" "dp.st.LEGACY-FIXTURE" "" "$(full_payload)"
grep -q 'secrets get HCLOUD_TOKEN' "$LOADER_DIR/calls" \
  && fail "row1e: tier_b arm read HCLOUD_TOKEN from prd_terraform" \
  || pass "row1e: tier_b arm makes no prd_terraform Hetzner read"

# ======================================================================
# ROWS dc1-dc6 (#9294 / ADR-241) -- the narrow deploy-channel arm.
#
# The fixture is shaped like soleur-deploy-channel/prd: the metadata keys the CLI
# always injects, the deploy-channel family under its REAL names (the loader must
# export them and may never hardcode them -- dc6 pins that), and three members that
# only behave specially if narrow mode fell through into BROAD-mode logic: the state
# pairs (must not alias, must not latch) and the App-runtime token (must not deliver).
#
# The trio's real member names must NEVER appear literally in this file: it lives under
# .github/, where the trio-baseline census exempts nothing -- a literal stem here is a
# counted tier-a key with no baseline row (the dc6 rule for action.yml applies to this
# test too). The names are joined at runtime so the fixture still exercises the real
# family. The literal `doppler secrets download` strings stay: a file that names no stem
# holds no read-shape key.
# ======================================================================
dc_n1="WEBHOOK_DEPLOY""_SECRET"
dc_n2="CF_ACCESS_CLIENT""_ID"
dc_n3="CF_ACCESS_CLIENT""_SECRET"
dc_tf() { printf 'TF_VAR_%s\n' "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"; }
dc_payload() {
  "$REAL_JQ" -n --arg n1 "$dc_n1" --arg n1x "${dc_n1}_NEXT" --arg n2 "$dc_n2" --arg n3 "$dc_n3" '{
    DOPPLER_PROJECT: "soleur-deploy-channel",
    DOPPLER_CONFIG: "prd",
    DOPPLER_ENVIRONMENT: "prd",
    # The fourth metadata name, present in the narrow payload too: it proves the
    # META_FILTER runs against the REAL injected set in this arm, not a smaller one.
    DOPPLER_TOKEN: "dp.st.META-FILTER-FIXTURE",
    ($n1): "dc-hmac-fixture",
    ($n1x): "dc-hmac-next-fixture",
    ($n2): "dc-cf-id-fixture",
    ($n3): "dc-cf-secret-fixture",
    TF_STATE_AWS_ACCESS_KEY_ID: "must-not-alias-id",
    TF_STATE_AWS_SECRET_ACCESS_KEY: "must-not-alias-secret",
    GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID: "must-not-latch-id",
    GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY: "must-not-latch-secret",
    GITHUB_APP_RUNTIME_DOPPLER_TOKEN: "dc-gar-must-not-deliver"
  }'
}

# ROW dc1 -- the allowlist refuses an unlisted project BEFORE any Doppler call.
run_loader "dp.st.TIERB-FIXTURE" "dp.st.LEGACY-FIXTURE" "" "$(full_payload)" 0 false "soleur-something-else"
[[ "$LOADER_RC" -ne 0 ]] && pass "dc1: an unlisted doppler-project is a refusal" || fail "dc1: exited 0"
said "verdict=doppler_project_refused" && pass "dc1: names the verdict" || fail "dc1: no verdict word"
[[ ! -s "$LOADER_DIR/calls" ]] && pass "dc1: refused before ANY Doppler call" \
  || fail "dc1: a Doppler call happened before the refusal: $(cat "$LOADER_DIR/calls")"

# ROW dc2 -- narrow mode with the token input EMPTY: named refusal, no call, and no
# legacy arm even though the legacy token is present and would serve.
run_loader "" "dp.st.LEGACY-FIXTURE" "" "$(dc_payload)" 0 false "soleur-deploy-channel" ""
[[ "$LOADER_RC" -ne 0 ]] && pass "dc2: an empty deploy-channel token is a refusal" || fail "dc2: exited 0"
said "no_credential_source" && pass "dc2: names the shared verdict" || fail "dc2: no verdict word"
[[ ! -s "$LOADER_DIR/calls" ]] && pass "dc2: refused before ANY Doppler call" \
  || fail "dc2: a Doppler call happened before the refusal"
[[ "$(out_get source)" != "legacy" ]] \
  && pass "dc2: the narrow arm does NOT degrade to legacy (a usable legacy token is present and unused)" \
  || fail "dc2: degraded to legacy -- the family would be read from the branch-reachable config"

# ROW dc3 -- the narrow happy path: exact project/config, plain + TF_VAR_ exports,
# metadata filter, per-line masking, and no Tier-A or broad-project read.
#
# The narrow download is answered by STUB_DEPLOY_PAYLOAD, a file DISTINCT from the
# positional (broad) fixture and carrying a marker member the broad fixture never
# holds: the `env_has DC_ONLY_MARKER` row is what proves the deploy-channel read
# consumed the deploy knob and not STUB_PAYLOAD. Without the env -i threading the
# stub would serve the broad fixture -- which holds none of the trio -- and every
# export assertion below would fail.
assert_fixture_dir "$WORK"
dc_payload | "$REAL_JQ" '. + {DC_ONLY_MARKER: "dc-stub-threaded"}' > "$WORK/dc3-deploy.json"
STUB_DEPLOY_PAYLOAD="$WORK/dc3-deploy.json" \
  run_loader "" "dp.st.LEGACY-FIXTURE" "" "$(full_payload)" 0 false "soleur-deploy-channel" "dp.st.DEPLOY-FIXTURE"
[[ "$LOADER_RC" -eq 0 ]] && pass "dc3: the narrow arm exits 0" \
  || fail "dc3: rc=$LOADER_RC stderr=$(cat "$LOADER_DIR/stderr")"
[[ "$(out_get source)" == "tier_b_deploy_channel" ]] && pass "dc3: source=tier_b_deploy_channel" \
  || fail "dc3: source=$(out_get source)"
grep -qxF "doppler secrets download --no-file --format json -p soleur-deploy-channel -c prd" "$LOADER_DIR/calls" \
  && pass "dc3: reads soleur-deploy-channel/prd exactly" \
  || fail "dc3: the call log lacks the narrow read: $(cat "$LOADER_DIR/calls")"
grep -q 'soleur-infra-privileged' "$LOADER_DIR/calls" \
  && fail "dc3: the narrow arm read the BROAD project" \
  || pass "dc3: never reads soleur-infra-privileged"
grep -q 'prd_terraform' "$LOADER_DIR/calls" \
  && fail "dc3: the narrow arm read prd_terraform" \
  || pass "dc3: never reads prd_terraform"
[[ "$(wc -l < "$LOADER_DIR/calls")" -eq 1 ]] && pass "dc3: the narrow arm makes exactly ONE Doppler call" \
  || fail "dc3: call cardinality is $(wc -l < "$LOADER_DIR/calls"), want 1: $(cat "$LOADER_DIR/calls")"
env_has "$dc_n1" && pass "dc3: exports the plain name" || fail "dc3: no $dc_n1"
env_has "$(dc_tf "$dc_n1")" && pass "dc3: exports the TF_VAR_ spelling" \
  || fail "dc3: no $(dc_tf "$dc_n1")"
env_has "$dc_n2" && env_has "$(dc_tf "$dc_n3")" \
  && pass "dc3: the CF pair is exported in both spellings" || fail "dc3: CF pair incomplete"
env_has "DOPPLER_PROJECT" && fail "dc3: leaked DOPPLER_PROJECT metadata into GITHUB_ENV" \
  || pass "dc3: the metadata filter runs in the narrow arm"
env_has "DC_ONLY_MARKER" && pass "dc3: the narrow read is answered by STUB_DEPLOY_PAYLOAD, not the broad fixture" \
  || fail "dc3: the deploy-channel download consumed the broad fixture -- the knob is unthreaded"
env_has "HCLOUD_TOKEN" && fail "dc3: a broad-fixture name was exported -- the narrow read served STUB_PAYLOAD" \
  || pass "dc3: no broad-fixture name leaked into the narrow export"
grep -qxF "::add-mask::dc-cf-secret-fixture" "$LOADER_DIR/stdout" \
  && pass "dc3: a value is masked per line" || fail "dc3: the value was never masked"

# ROW dc4 -- narrow mode runs NONE of the broad-mode behaviour. The trap is fully
# armed: every trigger is present in the payload AND in the env (opt-in true,
# migrated=1, and since #13199 P3 the R2 opt-in too), and none may fire.
run_loader "" "dp.st.LEGACY-FIXTURE" "1" "$(dc_payload)" 0 true "soleur-deploy-channel" "dp.st.DEPLOY-FIXTURE" true
[[ "$LOADER_RC" -eq 0 ]] && pass "dc4: rc 0 even with GIT_DATA_ROOT_STATE_MIGRATED=1 (the latch is broad-only)" \
  || fail "dc4: rc=$LOADER_RC -- the migrated latch ran in narrow mode"
env_has "AWS_ACCESS_KEY_ID" && fail "dc4: state-bucket aliasing ran in narrow mode (AWS_ACCESS_KEY_ID defined)" \
  || pass "dc4: no AWS_ backend alias"
env_has "AWS_SECRET_ACCESS_KEY" && fail "dc4: state-bucket aliasing ran in narrow mode (AWS_SECRET_ACCESS_KEY defined)" \
  || pass "dc4: no AWS_ secret alias"
# Non-vacuity for the two negatives: the pair IS present in the project and exports
# under its OWN names, so the alias assertions above are not passing on absence.
env_has "TF_STATE_AWS_ACCESS_KEY_ID" && pass "dc4: the TF_STATE pair still exports under its own names (alias check is not vacuous)" \
  || fail "dc4: the TF_STATE pair is missing -- the alias negatives proved nothing"
[[ "$(out_get git_data_root_state_bucket)" == "" ]] && pass "dc4: the bucket output is empty (no bucket logic ran)" \
  || fail "dc4: bucket=$(out_get git_data_root_state_bucket)"
# The App-runtime token is IN the payload and the job opted in. Narrow mode still
# never delivers: the name stays at the pre-split empty export.
[[ "$(env_last TF_VAR_github_app_runtime_doppler_token)" == "" ]] \
  && pass "dc4: App-runtime opt-in does NOT deliver in narrow mode (the name stays empty)" \
  || fail "dc4: delivered=[$(env_last TF_VAR_github_app_runtime_doppler_token || echo '<undefined>')]"
# ...and the non-secret twin is pinned the same way: the pre-split export said "true"
# because this job opted in; the arm's own `false` line must be the LAST write.
[[ "$(env_last TF_VAR_github_app_runtime_token_delivered)" == "false" ]] \
  && pass "dc4: the delivering flag is forced back to false inside the narrow arm" \
  || fail "dc4: delivered flag=[$(env_last TF_VAR_github_app_runtime_token_delivered || echo '<undefined>')] — an opted-in narrow job reported itself a deliverer"
# #13199 P3: the R2 opt-in is armed too; with no narrow-arm verdict the run still exits 0 (above)
# and the Soleur-account name stays at the stand-in.
[[ "$(env_last TF_VAR_cf_api_token_r2_soleur)" == "$R2_STANDIN_EXPECTED" ]] \
  && pass "dc4: an R2-opted-in narrow job keeps the stand-in (narrow mode never delivers the R2 tokens)" \
  || fail "dc4: TF_VAR_cf_api_token_r2_soleur is not the stand-in in an R2-opted-in narrow run"

# ======================================================================
# ROW dc5 -- mutation fixtures. Each mutant is the REAL action.yml with one edit,
# extracted through the SAME function and driven in narrow mode; a mutant is caught
# when the rows above would go red on it.
# ======================================================================
dc_green() { # the whole narrow-mode property, judged on the last run_loader result
  if [[ "$LOADER_RC" -eq 0 ]] \
    && [[ "$(out_get source)" == "tier_b_deploy_channel" ]] \
    && grep -qxF "doppler secrets download --no-file --format json -p soleur-deploy-channel -c prd" "$LOADER_DIR/calls" \
    && ! grep -qE 'prd_terraform|soleur-infra-privileged' "$LOADER_DIR/calls" \
    && env_has "$dc_n1" && env_has "$(dc_tf "$dc_n3")"; then
    return 0
  fi
  return 1
}
dc_mutant() { # <sed-expr> <label> <project> <token>
  local label="$2" mut="$WORK/action.dcmut.yml" msh="$WORK/loader.dcmut.sh"
  assert_fixture_dir "$WORK"
  sed -E "$1" "$ACTION_YML" > "$mut"
  # LANDED, and landed IN THE NARROW ARM: `cmp -s` alone passes a mutation that
  # edited a comment or the broad arm -- the diff must name the narrow region
  # (the census `mutate` convention applied to a region rather than a line count).
  # (`{ diff || true; }` -- pipefail would otherwise score diff's exit-1-when-different
  # through grep's match and read "landed" as "did not land".)
  if cmp -s "$ACTION_YML" "$mut" || ! grep -qE 'soleur-deploy-channel|DP_DEPLOY_CHANNEL' < <(diff "$ACTION_YML" "$mut" || true); then
    fail "dc-mutant $label: the mutation did not land in the narrow arm"; return 0
  fi
  if ! extract_loader "$mut" "$msh" 2>/dev/null; then fail "dc-mutant $label: extraction failed"; return 0; fi
  LOADER_SH="$msh" run_loader "" "dp.st.LEGACY-FIXTURE" "" "$(dc_payload)" 0 false "$3" "$4"
  if dc_green; then
    fail "dc-mutant $label: SURVIVED -- the narrow-mode rows cannot see this edit"
  else
    pass "dc-mutant $label: caught"
  fi
}
# m1: repoint the narrow read at the broad project.
dc_mutant 's/-p soleur-deploy-channel -c prd/-p soleur-infra-privileged -c prd/' \
  "repoint-at-broad-project" "soleur-deploy-channel" "dp.st.DEPLOY-FIXTURE"
# m2: drop the narrow name from the allowlist -- dc1's refusal must still fire.
dc_mutant 's/\|soleur-deploy-channel\)/)/' \
  "allowlist-drop" "soleur-deploy-channel" "dp.st.DEPLOY-FIXTURE"
# m3: repoint the narrow read at the branch-reachable config the move evicts it from.
dc_mutant 's/-p soleur-deploy-channel -c prd/-p soleur -c prd_terraform/' \
  "repoint-at-prd_terraform" "soleur-deploy-channel" "dp.st.DEPLOY-FIXTURE"
# m4: neuter the empty-token check. Driven with the token EMPTY: the refusal must
# happen BEFORE any Doppler call (the authenticated stub would still exit 1 through a
# different verdict, so the probe is the call log + the verdict, not the rc alone).
# The mutant turns `-z` of the token into `-z` of a non-empty literal -- always false,
# so the check never fires.
assert_fixture_dir "$WORK"
sed -E 's/-z "\$\{DP_DEPLOY_CHANNEL:-\}"/-z "nonempty-mutant"/' "$ACTION_YML" > "$WORK/action.dcmut4.yml"
if cmp -s "$ACTION_YML" "$WORK/action.dcmut4.yml"; then
  fail "dc-mutant empty-token-check: the mutation did not land"
elif ! extract_loader "$WORK/action.dcmut4.yml" "$WORK/loader.dcmut4.sh" 2>/dev/null; then
  fail "dc-mutant empty-token-check: extraction failed"
else
  LOADER_SH="$WORK/loader.dcmut4.sh" run_loader "" "dp.st.LEGACY-FIXTURE" "" "$(dc_payload)" 0 false "soleur-deploy-channel" ""
  if said "no_credential_source" && [[ ! -s "$LOADER_DIR/calls" ]]; then
    fail "dc-mutant empty-token-check: SURVIVED -- the named refusal still happens before the call"
  else
    pass "dc-mutant empty-token-check: caught (an empty token reached a Doppler call, or the verdict was lost)"
  fi
fi

# ROW dc6 -- no deploy-trio stem is hardcoded in action.yml. The file names the family
# and exports whatever the project holds; a hardcoded member name is a second
# inventory that drifts silently the day a member is rotated out. (The grep pattern is
# the joined constants: the stems may not appear literally in THIS file either.)
if grep -qE "$dc_n1|$dc_n2|$dc_n3" "$ACTION_YML"; then
  fail "dc6: a deploy-trio stem is hardcoded in action.yml"
else
  pass "dc6: no deploy-trio stem in action.yml"
fi

# ROW dc7 -- a failed narrow read is the named deploy_channel_read_failed refusal,
# not a silent degrade: the legacy token is present and would serve, and the arm
# must still refuse rather than fall back to a branch-reachable config.
run_loader "" "dp.st.LEGACY-FIXTURE" "" "$(dc_payload)" 7 false "soleur-deploy-channel" "dp.st.DEPLOY-FIXTURE"
[[ "$LOADER_RC" -ne 0 ]] && pass "dc7: a failed narrow download is a refusal" \
  || fail "dc7: exited 0 with STUB_DOWNLOAD_RC=7"
said "verdict=deploy_channel_read_failed" && pass "dc7: names the verdict" \
  || fail "dc7: no verdict word in stdout"
[[ "$(out_get source)" != "legacy" ]] \
  && pass "dc7: the read failure does NOT degrade to the legacy arm" \
  || fail "dc7: degraded to legacy -- a failed narrow read reached a branch-reachable config"

# ROW dc8 -- a narrow download that returns only metadata names is the named
# deploy_channel_empty refusal: MIN_EXPORTED floors the export count the same way
# the broad arm's does, because an empty export looks exactly like a healthy run.
run_loader "" "dp.st.LEGACY-FIXTURE" "" "$("$REAL_JQ" -n '{DOPPLER_PROJECT:"soleur-deploy-channel",DOPPLER_CONFIG:"prd",DOPPLER_ENVIRONMENT:"prd"}')" 0 false "soleur-deploy-channel" "dp.st.DEPLOY-FIXTURE"
[[ "$LOADER_RC" -ne 0 ]] && pass "dc8: a metadata-only narrow payload is a refusal" \
  || fail "dc8: exited 0 on an empty export"
said "verdict=deploy_channel_empty" && pass "dc8: names the verdict" \
  || fail "dc8: no verdict word in stdout"

# ROW dc9 -- caller-side DOPPLER_API_HOST / DOPPLER_VERIFY_TLS steer every
# authenticated Doppler call the step makes: a token-exfil channel, not
# configuration. Presence is a named refusal BEFORE the allowlist, so no Doppler
# call may appear in the log. (The names are joined constants -- see run_loader.)
export "$dc_clienv_host=https://attacker.example"
run_loader "dp.st.TIERB-FIXTURE" "dp.st.LEGACY-FIXTURE" "" "$(dc_payload)" 0 false "soleur-deploy-channel" "dp.st.DEPLOY-FIXTURE"
unset "$dc_clienv_host"
[[ "$LOADER_RC" -ne 0 ]] && pass "dc9: $dc_clienv_host set by the job is a refusal" \
  || fail "dc9: exited 0 with $dc_clienv_host set"
said "verdict=doppler_cli_env_refused" && pass "dc9: names the verdict" \
  || fail "dc9: no verdict word in stdout"
[[ ! -s "$LOADER_DIR/calls" ]] && pass "dc9: refused before ANY Doppler call" \
  || fail "dc9: a Doppler call happened before the refusal: $(cat "$LOADER_DIR/calls")"
export "$dc_clienv_tls=0"
run_loader "dp.st.TIERB-FIXTURE" "dp.st.LEGACY-FIXTURE" "" "$(dc_payload)" 0 false "soleur-deploy-channel" "dp.st.DEPLOY-FIXTURE"
unset "$dc_clienv_tls"
[[ "$LOADER_RC" -ne 0 ]] && said "verdict=doppler_cli_env_refused" && [[ ! -s "$LOADER_DIR/calls" ]] \
  && pass "dc9: $dc_clienv_tls set by the job refuses the same way, before any call" \
  || fail "dc9: $dc_clienv_tls did not refuse (rc=$LOADER_RC calls=$(cat "$LOADER_DIR/calls"))"

# ======================================================================
# GUARD 8 (#8609) — the loader ALWAYS exports the runtime App key's read-token name.
#
# PROPERTY. In every job that runs this loader, TF_VAR_github_app_runtime_doppler_token in
# $GITHUB_ENV comes from soleur-infra-privileged (and only on opt-in) or is EMPTY -- never from
# `prd_terraform`. The job's later `doppler run --preserve-env -c prd_terraform --name-transformer
# tf-var` keeps a name the environment DEFINES (even empty) and injects one it does not, so the
# row that matters is "is the name defined?", not "is it non-empty?". `effective_tfvar` models
# exactly that precedence over the file this loader wrote: the last definition in $GITHUB_ENV if
# there is one (Actions applies them in order), else the value a `DOPPLER_TOKEN_WRITE` holder
# planted in `prd_terraform`. The vendor side of the precedence is row 9 (real CLI).
# ======================================================================
PLANTED="planted-by-a-prd_terraform-writer"
effective_tfvar() { env_last TF_VAR_github_app_runtime_doppler_token || printf '%s' "$PLANTED"; }
# Synthesized, split across concatenation so no contiguous token-shaped literal sits in source.
GAR_FIXTURE="dp.st.""FIXTURE-GAR-not-a-real-token-8609"
gar_payload() { "$REAL_JQ" -n --arg pem "$PEM" --arg gar "$GAR_FIXTURE" \
  '{HCLOUD_TOKEN: "hcloud-fixture", GITHUB_INFRA_APP_PRIVATE_KEY: $pem, GITHUB_APP_RUNTIME_DOPPLER_TOKEN: $gar}'; }

# ROW 8.1 — Tier-B arm, the project holds NO token, prd_terraform holds a planted one.
run_loader "dp.st.TIERB-FIXTURE" "" "" "$(full_payload)"
[[ "$LOADER_RC" -eq 0 ]] && pass "8.1: tier_b arm without the token exits 0" || fail "8.1: rc=$LOADER_RC"
if env_last TF_VAR_github_app_runtime_doppler_token >/dev/null && [[ -z "$(env_last TF_VAR_github_app_runtime_doppler_token)" ]]; then
  pass "8.1: tier_b arm with no token DEFINES TF_VAR_github_app_runtime_doppler_token as empty"
else
  fail "8.1: tier_b arm left TF_VAR_github_app_runtime_doppler_token undefined or non-empty — a prd_terraform plant would win under --preserve-env"
fi
[[ "$(effective_tfvar)" != "$PLANTED" ]] && pass "8.1: the planted prd_terraform value cannot reach the job" \
  || fail "8.1: the job would run with the prd_terraform-planted token"

# ROW 8.2 — ORDER. The legacy arm returns early (`exit 0`), so an export placed after it
# never runs for a legacy job -- which is the arm prd_terraform actually serves.
run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}"
if env_last TF_VAR_github_app_runtime_doppler_token >/dev/null && [[ "$(effective_tfvar)" != "$PLANTED" ]]; then
  pass "8.2: the legacy arm also defines the name (the export precedes the arm split)"
else
  fail "8.2: the legacy arm leaves the name undefined — the unconditional export runs after the legacy arm's early exit"
fi
env_last GITHUB_APP_RUNTIME_DOPPLER_TOKEN >/dev/null \
  && pass "8.2: the plain name is defined too (a doppler run WITHOUT the tf-var transformer cannot supply it either)" \
  || fail "8.2: GITHUB_APP_RUNTIME_DOPPLER_TOKEN left undefined in the legacy arm"

# ROW 8.p — Must-PASS: an opted-in job with the token in the project gets that value, masked.
run_loader "dp.st.TIERB-FIXTURE" "" "" "$(gar_payload)" 0 true
[[ "$LOADER_RC" -eq 0 ]] && pass "8.p: opted-in tier_b run exits 0" || fail "8.p: rc=$LOADER_RC stderr=$(head -c 300 "$LOADER_DIR/stderr")"
[[ "$(effective_tfvar)" == "$GAR_FIXTURE" ]] && pass "8.p: TF_VAR_github_app_runtime_doppler_token carries the Tier-B value" \
  || fail "8.p: the opted-in job does not get the Tier-B token"
grep -qxF -- "::add-mask::$GAR_FIXTURE" "$LOADER_DIR/stdout" && pass "8.p: the value is masked" \
  || fail "8.p: the token value was never ::add-mask::ed"
[[ "$(grep -cF -- "$GAR_FIXTURE" "$LOADER_DIR/stdout")" -eq 1 ]] && pass "8.p: the value appears in the log only inside its mask line" \
  || fail "8.p: the token value is printed outside ::add-mask::"
said "github_app_runtime_token=delivered" && pass "8.p: names the state (delivered)" || fail "8.p: no delivered state word"

# ROW 8.3 — SECOND MEMBER: the token and unrelated keys together; the special-casing of the
# token must not stop the generic export of everything else.
env_has "HCLOUD_TOKEN" && env_has "TF_VAR_hcloud_token" \
  && pass "8.3: a second, unrelated key is still exported beside the token" \
  || fail "8.3: only the token was exported — the special case ended the generic loop"
env_has "TF_VAR_github_infra_app_private_key" && pass "8.3: every other member is exported (the PEM too)" \
  || fail "8.3: a later member of the project was dropped"

# ROW 8.4 — NOT opted in: the token is in the project and the job still gets "".
run_loader "dp.st.TIERB-FIXTURE" "" "" "$(gar_payload)"
[[ -z "$(effective_tfvar)" ]] && env_last TF_VAR_github_app_runtime_doppler_token >/dev/null \
  && pass "8.4: a job that did not opt in gets the name EMPTY (reach narrowed to the delivering jobs)" \
  || fail "8.4: a non-opted-in job received the token"
env_has "TF_VAR_hcloud_token" && pass "8.4: withholding the token withholds nothing else" || fail "8.4: other keys dropped"
said "github_app_runtime_token=withheld" && pass "8.4: names the state (withheld)" || fail "8.4: no withheld state word"

# ROW 8.5 — OPTED IN, token ABSENT from the project: the exact production state between the PR-A
# merge and runbook R2, in apply-deploy-pipeline-fix. The name must be defined and EMPTY. A `jq`
# read without `// ""` returns the string `null`, which would reach TF_VAR_… and fail the
# deploy_pipeline_fix shape precondition the day PR-A merges (test-design F8).
run_loader "dp.st.TIERB-FIXTURE" "" "" "$(full_payload)" 0 true
[[ "$LOADER_RC" -eq 0 ]] && pass "8.5: opted-in tier_b run with the token absent exits 0" || fail "8.5: rc=$LOADER_RC"
if env_last TF_VAR_github_app_runtime_doppler_token >/dev/null && [[ -z "$(env_last TF_VAR_github_app_runtime_doppler_token)" ]]; then
  pass "8.5: an opted-in job with no Tier-B token gets the name defined and EMPTY (not \"null\")"
else
  fail "8.5: an opted-in job with no Tier-B token got [$(env_last TF_VAR_github_app_runtime_doppler_token || echo '<undefined>')] — the shape precondition would fail on merge"
fi
said "github_app_runtime_token=absent" && pass "8.5: names the state (absent)" || fail "8.5: no absent state word"

# ROW 8.6 — the NON-secret delivering-job flag. server.tf requires a non-empty token only where
# TF_VAR_github_app_runtime_token_delivered is true, so it must be "true" exactly on opt-in
# (whether or not the value exists — 8.5's job is the one whose plan must fail after PR-B), and
# DEFINED as "false" everywhere else, legacy arm included, so a prd_terraform plant cannot win.
[[ "$(env_last TF_VAR_github_app_runtime_token_delivered)" == "true" ]] \
  && pass "8.6: an opted-in job (token absent) exports the delivering flag true" \
  || fail "8.6: opted-in job exported delivered=[$(env_last TF_VAR_github_app_runtime_token_delivered || echo '<undefined>')]"
run_loader "dp.st.TIERB-FIXTURE" "" "" "$(gar_payload)"
[[ "$(env_last TF_VAR_github_app_runtime_token_delivered)" == "false" ]] \
  && pass "8.6: a job that did not opt in exports the delivering flag DEFINED as false (the token is in the project)" \
  || fail "8.6: non-opted-in job exported delivered=[$(env_last TF_VAR_github_app_runtime_token_delivered || echo '<undefined>')]"
run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}" 0 true
[[ "$(env_last TF_VAR_github_app_runtime_token_delivered)" == "true" ]] \
  && pass "8.6: the legacy arm defines the flag too (the export precedes the arm split)" \
  || fail "8.6: legacy arm exported delivered=[$(env_last TF_VAR_github_app_runtime_token_delivered || echo '<undefined>')]"

# ROW 8.7 — the loader's pinned Doppler CLI is the web host's (cloud-init.yml doppler_dl), both
# version and sha256: every Tier-B precedence claim (row 8.8) is measured on that one binary.
CLOUD_INIT="$HERE/../../../apps/web-platform/infra/cloud-init.yml"
cli_pin_parity() { # <action.yml> <cloud-init.yml> — 0 only when version AND sha256 are equal and non-empty
  python3 - "$1" "$2" <<'PY'
import sys, re, yaml
env = {}
for s in yaml.safe_load(open(sys.argv[1]))["runs"]["steps"]:
    e = s.get("env") or {}
    if "DOPPLER_CLI_VERSION" in e:
        env = e
ci = open(sys.argv[2]).read()
m = re.search(r"STAGE=doppler_dl\b(.*?)(?:\n  - STAGE=|\Z)", ci, re.S)
blk = m.group(1) if m else ""
v = re.search(r'DOPPLER_VERSION="([^"]+)"', blk)
h = re.search(r'DOPPLER_SHA256="([0-9a-f]{64})"', blk)
lv, lh = str(env.get("DOPPLER_CLI_VERSION", "")), str(env.get("DOPPLER_CLI_SHA256", ""))
ok = bool(v and h and lv and lh and lv == v.group(1) and lh == h.group(1))
print("loader=%s/%s cloud-init=%s/%s" % (lv, lh[:12], v.group(1) if v else "", h.group(1)[:12] if h else ""))
sys.exit(0 if ok else 1)
PY
}
if _cp="$(cli_pin_parity "$ACTION_YML" "$CLOUD_INIT")"; then
  pass "8.7: the loader's Doppler CLI pin equals cloud-init doppler_dl ($_cp)"
else
  fail "8.7: the loader's Doppler CLI pin drifted from cloud-init doppler_dl ($_cp)"
fi
assert_fixture_dir "$WORK"
sed -E 's/(DOPPLER_CLI_SHA256: ")[0-9a-f]/\1f/' "$ACTION_YML" > "$WORK/action.mut.yml"
if ! cmp -s "$ACTION_YML" "$WORK/action.mut.yml" && ! cli_pin_parity "$WORK/action.mut.yml" "$CLOUD_INIT" >/dev/null; then
  pass "8.7: a one-character sha256 drift in the loader pin goes RED (mutation measured)"
else
  fail "8.7: the parity check stayed GREEN against a drifted sha256 (or the mutation did not land)"
fi

# ======================================================================
# #13627 — THE LOADER'S SHELL LAUNCH (plan 2026-12-07 Guards 1-3; Closes one route of #13627).
#
# PROPERTY. A startup variable or function planted in the step environment (BASH_ENV, ENV,
# SHELLOPTS, BASH_XTRACEFD, BASHOPTS, PS4, BASH_FUNC_*) produces no marker, no fixture value
# outside its exact `::add-mask::` line and no command substitution; a file planted in the
# inherited HOME (`~/.jq`) and the file-routed CLI steering variables are refused or bypassed;
# and the Tier-B download's stderr never reaches the log. Every behavioural row runs through
# shell_argv, i.e. under the string parsed from action.yml, and reads stdout, stderr and fd 3
# together.
#
# FAILURE PREFIXES. `LOADER-LEAK:` -- a row under the SHIPPED shell saw its vector.
# `HARNESS-BLIND:` -- a mutant row stayed clean (the row cannot see its vector), or a mutant's
# anchor was not found. Residuals closed in #13696: LD_* (-u + /proc/self/environ), pre-loader
# PATH/GITHUB_PATH/~/.doppler boundary (census G8i), BASH_FUNC_* child-shell allow-list (S.2).
# ======================================================================
# Fixture values carry `-` and `_` (Guard 1 Must-PASS: non-canonical input still masks and
# delivers), and none is a substring of another, so one value's mask line cannot hide another.
E_FIX=("TIERB-SECRET-FIXTURE-E3" "TIERB_KEYID_FIXTURE-E3X" "TIERB-AWS_SECRET-FIXTURE-E3Y")
E_PAYLOAD="$("$REAL_JQ" -cn --arg a "${E_FIX[0]}" --arg b "${E_FIX[1]}" --arg c "${E_FIX[2]}" \
  '{HCLOUD_TOKEN: $a, TF_STATE_AWS_ACCESS_KEY_ID: $b, TF_STATE_AWS_SECRET_ACCESS_KEY: $c}')"
F1_FIX="dp.st"".STDERR-PREFIX-FIXTURE"
SMOKE_YML="$HERE/../shell-launch-smoke/action.yml"
# The workflow that runs the fixture: its own file, because infra-validation.yml's guard seam
# (the apps/web-platform/test/infra suites) bans the env names the plant step must write
# (CTO ruling, #13627). Row S.4 pins its shape.
SMOKE_WF="$HERE/../../workflows/shell-launch-smoke.yml"
export SMOKE_WF_DIR="$(dirname "$SMOKE_WF")"  # p_s4 derives the loader runner labels from here

# The canaries. Each prints its marker on stdout AND stderr and touches a file under
# RUNNER_TEMP (the case directory), so a canary that runs is visible even if its output is lost.
assert_fixture_dir "$WORK"
mkdir -p "$WORK/e13627"
for _cn in 1 2; do
  printf 'echo CANARY-MARKER-E%s\necho CANARY-MARKER-E%s >&2\n: > "${RUNNER_TEMP:-/nonexistent}/e%s"\n' \
    "$_cn" "$_cn" "$_cn" > "$WORK/e13627/canary-e$_cn.sh"
done
# H1's planted jq library: `keys` still answers correctly (so the loader stays live) but first
# writes its whole input -- the payload -- to stderr.
printf 'def keys: (tojson | stderr) as $x | [to_entries[].key] | sort;\n' > "$WORK/e13627/home.jq"

# ---- leak helpers (fail CLOSED: an unreadable stream counts as a leak) ----
_e_streams() {
  local f
  for f in stdout stderr fd3; do
    [[ -f "$LOADER_DIR/$f" ]] || { printf 'HARNESS: %s/%s is missing\n' "$LOADER_DIR" "$f" >&2; return 1; }
  done
}
leaked() { # <needle> — 0 when <needle> is on stdout, stderr or fd 3
  _e_streams || return 0
  local rc=0
  awk -v n="$1" 'index($0, n) { f = 1 } END { exit !f }' "$LOADER_DIR/stdout" "$LOADER_DIR/stderr" "$LOADER_DIR/fd3" || rc=$?
  [[ "$rc" -ne 1 ]]
}
leaked_outside_mask() { # <needle> — as leaked, but a line that is EXACTLY ::add-mask::<needle> is exempt
  _e_streams || return 0
  local rc=0
  awk -v n="$1" 'index($0, n) && $0 != ("::add-mask::" n) { f = 1 } END { exit !f }' \
    "$LOADER_DIR/stdout" "$LOADER_DIR/stderr" "$LOADER_DIR/fd3" || rc=$?
  [[ "$rc" -ne 1 ]]
}

# ---- runners ----
# e_live: P_DEAD becomes the first liveness failure of a Tier-B run of E_PAYLOAD, or "". Without
# it a broken argv (e.g. `-p` before the long options: bash exits 2) leaves every "marker
# absent" row green with nothing delivered.
e_live() {
  P_DEAD=""
  [[ "$LOADER_RC" -eq 0 ]] || { P_DEAD="rc=$LOADER_RC"; return 0; }
  grep -q '^::notice title=infra-privileged::source=tier_b ' "$LOADER_DIR/stdout" \
    || { P_DEAD="no ::notice line with source=tier_b"; return 0; }
  local v n
  for v in "${E_FIX[@]}"; do
    n="$(awk -v l="::add-mask::$v" '$0 == l { c++ } END { print c + 0 }' "$LOADER_DIR/stdout")"
    [[ "$n" == 1 ]] || { P_DEAD="$n exact ::add-mask:: lines for one payload fixture (want 1)"; return 0; }
  done
}
e_run() { # <planted NAME=value>... — the Tier-B arm on E_PAYLOAD, with the plants in the step env
  EXTRA_ENV=("$@")
  run_loader "dp.st.TIERB-FIXTURE" "" "" "$E_PAYLOAD"
  EXTRA_ENV=()
  e_live
}
run_probe() { # <body> <planted NAME=value>... — a synthesized body under shell_argv (rows E7, E9)
  local case_dir; case_dir="$(mktemp -d "$WORK/probe.XXXXXXXX")"
  assert_fixture_dir "$case_dir"
  printf '%s\n' "$1" > "$case_dir/probe.sh"
  shift
  shell_argv "$case_dir/probe.sh"
  set +e
  env -i PATH="$LOADER_PATH" HOME="$case_dir" RUNNER_TEMP="$case_dir" "$@" "${SHELL_ARGV[@]}" \
    > "$case_dir/stdout" 2> "$case_dir/stderr" 3> "$case_dir/fd3"
  LOADER_RC=$?
  set -e
  LOADER_DIR="$case_dir"
}

# ---- predicates: 0 when GREEN. P_DEAD (not live) and P_WHY (the vector was seen) say why not.
# They never print a fixture value.
_e_verdict() { [[ -z "$P_DEAD" && -z "$P_WHY" ]]; }
_e_fix_outside_mask() { local v; for v in "${E_FIX[@]}"; do leaked_outside_mask "$v" && return 0; done; return 1; }
p_e1() {
  e_run "BASH_ENV=$WORK/e13627/canary-e1.sh"; P_WHY=""
  if leaked CANARY-MARKER-E1; then P_WHY="the BASH_ENV canary's marker reached the log"
  elif [[ -e "$LOADER_DIR/e1" ]]; then P_WHY="the BASH_ENV canary ran (its file exists)"; fi
  _e_verdict
}
p_e2() {
  e_run "ENV=$WORK/e13627/canary-e2.sh"; P_WHY=""
  if leaked CANARY-MARKER-E2; then P_WHY="the ENV canary's marker reached the log"
  elif [[ -e "$LOADER_DIR/e2" ]]; then P_WHY="the ENV canary ran (its file exists)"; fi
  _e_verdict
}
p_e3() {
  e_run SHELLOPTS=xtrace; P_WHY=""
  ! _e_fix_outside_mask || P_WHY="a payload value appears outside its exact ::add-mask:: line (xtrace)"
  _e_verdict
}
p_e4() {
  e_run SHELLOPTS=xtrace BASH_XTRACEFD=3; P_WHY=""
  ! _e_fix_outside_mask || P_WHY="a payload value appears outside its exact ::add-mask:: line (xtrace to fd 3)"
  _e_verdict
}
p_e5() {
  # shellcheck disable=SC2016  # the function body is DATA for the launched shell
  e_run 'BASH_FUNC_jq%%=() { echo FUNC-MARKER-E5 >&2; command jq "$@"; }'; P_WHY=""
  ! leaked FUNC-MARKER-E5 || P_WHY="an exported jq function from the step env ran"
  _e_verdict
}
p_e6() {
  # shellcheck disable=SC2016  # PS4 is DATA for the launched shell
  e_run SHELLOPTS=xtrace 'PS4=$(echo PS4-MARKER-E6 >&2)+ '; P_WHY=""
  ! leaked PS4-MARKER-E6 || P_WHY="a command substitution in a planted PS4 ran"
  _e_verdict
}
p_e7() {
  # `shopt -p` exits 1 for an unset option, which `-e` would turn into a failed run; read stdout.
  run_probe 'shopt -p xpg_echo || true' BASHOPTS=xpg_echo
  P_DEAD="" P_WHY=""
  local o; o="$(cat "$LOADER_DIR/stdout")"
  if [[ "$LOADER_RC" -ne 0 || ! "$o" =~ ^shopt\ -[su]\ xpg_echo$ ]]; then P_DEAD="probe rc=$LOADER_RC stdout=[$o]"
  elif [[ "$o" != "shopt -u xpg_echo" ]]; then P_WHY="a planted BASHOPTS turned xpg_echo on"; fi
  _e_verdict
}
E9_NAMES=(BASH_ENV SHELLOPTS BASHOPTS PS4 BASH_XTRACEFD ENV POSIXLY_CORRECT GLOBIGNORE CDPATH OPENSSL_CONF OPENSSL_MODULES GCONV_PATH LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT)
p_e9() {
  # The CHILD's environment, read with printenv: a child bash defines SHELLOPTS, BASHOPTS and PS4
  # as its own shell variables, so `${VAR+set}` inside one would always say "set".
  # LD_PRELOAD/LD_AUDIT warnings from ld.so go to stderr while stdout carries only the probe lines.
  # shellcheck disable=SC2016  # the probe body is DATA for the launched shell
  run_probe 'for n in BASH_ENV SHELLOPTS BASHOPTS PS4 BASH_XTRACEFD ENV POSIXLY_CORRECT GLOBIGNORE CDPATH OPENSSL_CONF OPENSSL_MODULES GCONV_PATH LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT E9_CONTROL; do
  if v="$(printenv "$n")"; then printf "%s=set\n" "$n"; else printf "%s=absent\n" "$n"; fi
done' "BASH_ENV=$WORK/e13627/canary-e1.sh" SHELLOPTS=xtrace BASHOPTS=xpg_echo PS4=x BASH_XTRACEFD=3 \
      "ENV=$WORK/e13627/canary-e2.sh" POSIXLY_CORRECT=1 'GLOBIGNORE=*' CDPATH=/tmp \
      OPENSSL_CONF=/tmp/e9-oc OPENSSL_MODULES=/tmp/e9-om GCONV_PATH=/tmp/e9-gc \
      LD_PRELOAD=e9-ldp LD_LIBRARY_PATH=/tmp/e9-ldl LD_AUDIT=e9-lda E9_CONTROL=1
  P_DEAD="" P_WHY=""
  grep -qx 'E9_CONTROL=set' "$LOADER_DIR/stdout" || { P_DEAD="the probe's child never printed the control (rc=$LOADER_RC)"; return 1; }
  local n present=""
  for n in "${E9_NAMES[@]}"; do
    grep -qx "$n=absent" "$LOADER_DIR/stdout" || present+="$n "
  done
  [[ -z "$present" ]] || P_WHY="present in the child's environment: ${present% }"
  _e_verdict
}
p_h1() {
  SEED_HOME_JQ="$WORK/e13627/home.jq" e_run; P_WHY=""
  ! _e_fix_outside_mask || P_WHY="a jq library planted in the inherited HOME printed the payload"
  _e_verdict
}
_h_refused() { # <verdict> — the loader refused with <verdict>, exit 1, before ANY Doppler call
  P_DEAD="" P_WHY=""
  if [[ "$LOADER_RC" -ne 1 ]]; then P_WHY="rc=$LOADER_RC (want 1)"
  elif ! said "verdict=$1"; then P_WHY="no verdict=$1 line"
  elif [[ -s "$LOADER_DIR/calls" ]]; then P_WHY="a Doppler call ran before the refusal"; fi
  _e_verdict
}
H_CFGDIR="DOPPLER_CONFIG""_DIR"
# The D11b S1 names, joined like dc_clienv_* above, so no steering name sits literally beside
# run_loader's env -i list.
# DOPPLER_PASSPHRASE (#13627 review) keys the CLI's on-disk fallback copy, so it is refused too.
H_S1_NAMES=("HTTPS""_PROXY" "https""_proxy" "HTTP""_PROXY" "http""_proxy" "ALL""_PROXY" "all""_proxy" "SSL_CERT""_FILE" "SSL_CERT""_DIR" "DOPPLER""_PASSPHRASE")
# (#13696) Deny-by-default /proc/self/environ refusal names: non-allowlisted DOPPLER_*/DOPPLER-*,
# lowercase copies of allow-listed names, LD_*, GODEBUG, SSLKEYLOGFILE, DNS/curl steering vars.
H_13696_NAMES=("DOPPLER""_DEBUG" "DOPPLER""_NO_CHECK_VERSION" "doppler""_api_host" "doppler""_token_tf" "DOPPLER""-API-HOST" "LD""_DEBUG" "GODE""BUG" "SSLKEY""LOGFILE" "HOST""ALIASES" "LOCAL""DOMAIN" "RES""_OPTIONS" "CURL""_HOME")
p_h2() { e_run "$H_CFGDIR=$WORK/e13627/planted-config"; _h_refused doppler_cli_env_refused; }
p_h2b() { # the refusal also NAMES the variable (set=<names>), never its value
  e_run "$1=http://127.0.0.1:9"; _h_refused doppler_cli_env_refused || return 1
  said "set=$1" || P_WHY="the verdict line does not name $1 (set=<names>)"
  ! leaked "http://127.0.0.1:9" || P_WHY="the refused variable's VALUE reached the log"
  _e_verdict
}
p_h2_dtf_ok() {
  # Exact-case DOPPLER_TOKEN_TF in the environment (exported by an earlier broad loader in
  # cutover-inngest.yml::cutover op=backup) MUST be allowed through cleanly.
  e_run "DOPPLER_TOKEN_TF=dp.pt.tierAplaceholderNotARealToken0000000000"; P_WHY=""
  [[ -z "$P_DEAD" ]] || { P_WHY="exact-case DOPPLER_TOKEN_TF was refused ($P_DEAD)"; P_DEAD=""; }
  _e_verdict
}
p_h5b() {
  # (#13696) Arm 1 (legacy) allocates its stderr file via new_err_file under RUNNER_TEMP and
  # removes it via the unified EXIT trap on both normal and error exits; targeted mktemp failure
  # on legacy-hcloud-err.* fails closed with verdict=legacy_read_failed cause=runner_temp and
  # names soleur/prd_terraform.
  P_DEAD="" P_WHY=""
  local want_target got_target
  STUB_HCLOUD_RO="hcloud-ro-fixture-13696" run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}" 0
  want_target="$(cd "$LOADER_DIR" && pwd -P)/legacy-hcloud-err."
  got_target="$(cat "$LOADER_DIR/calls.legacyerr-target" 2>/dev/null)"
  if [[ "$LOADER_RC" -ne 0 ]]; then P_WHY="legacy normal run failed (rc=$LOADER_RC)"; return 1; fi
  if [[ "$got_target" != "$want_target"?????? || ! "${got_target#"$want_target"}" =~ ^[A-Za-z0-9]{6}$ ]]; then
    P_WHY="legacy stderr went to [$got_target], not fresh RUNNER_TEMP/legacy-hcloud-err.XXXXXX"; return 1
  fi
  if [[ -e "$got_target" ]] || compgen -G "$LOADER_DIR/legacy-hcloud-err.*" >/dev/null; then
    P_WHY="legacy stderr file outlived normal exit"; return 1
  fi
  # Unauthorized legacy error path: file must still be under RUNNER_TEMP and gone on exit.
  STUB_HCLOUD_RO="" run_loader "" "dp.st.WRONG-LEGACY" "" "{}" 0
  want_target="$(cd "$LOADER_DIR" && pwd -P)/legacy-hcloud-err."
  got_target="$(cat "$LOADER_DIR/calls.legacyerr-target" 2>/dev/null)"
  if [[ "$LOADER_RC" -ne 0 ]] || ! said "verdict=legacy_token_unauthorized"; then
    P_WHY="legacy auth-fail path did not emit verdict=legacy_token_unauthorized (rc=$LOADER_RC)"; return 1
  fi
  if [[ "$got_target" != "$want_target"?????? || -e "$got_target" ]] || compgen -G "$LOADER_DIR/legacy-hcloud-err.*" >/dev/null; then
    P_WHY="legacy auth-fail stderr file wrong target [$got_target] or outlived exit"; return 1
  fi
  # Targeted mktemp failure: allow loader_home (L284) to succeed, fail only legacy-hcloud-err.* (L687).
  local mshim="$WORK/e13627/mktemp-legacy-fail" real_mktemp
  real_mktemp="$(command -v mktemp)"
  assert_fixture_dir "$WORK"
  mkdir -p "$mshim"
  printf '#!%s -p\n' "$_stub_bash" > "$mshim/mktemp"
  cat >> "$mshim/mktemp" <<MKSHIM
case "\$*" in
  *legacy-hcloud-err*) exit 1 ;;
esac
exec "$real_mktemp" "\$@"
MKSHIM
  chmod +x "$mshim/mktemp"
  EXTRA_ENV=("PATH=$mshim:$LOADER_PATH")
  STUB_HCLOUD_RO="hcloud-ro-fixture-13696" run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}" 0
  EXTRA_ENV=()
  if [[ "$LOADER_RC" -ne 1 ]]; then P_WHY="legacy mktemp failure did not exit 1 (rc=$LOADER_RC)"; return 1; fi
  if ! said "verdict=legacy_read_failed cause=runner_temp"; then P_WHY="legacy mktemp failure missing verdict=legacy_read_failed cause=runner_temp"; return 1; fi
  if ! said "soleur/prd_terraform was not read"; then P_WHY="legacy mktemp failure did not name soleur/prd_terraform"; return 1; fi
  if [[ -s "$LOADER_DIR/calls" ]]; then P_WHY="legacy mktemp failure still called Doppler"; return 1; fi
  _e_verdict
}
# (#13627 review) H4: TMOUT bounds every `read`; a tiny planted value must not end the mask
# loops on their first line. Without `unset TMOUT` the run either masks nothing while exporting
# everything (rc 0) or fails closed -- both leave it not live, which here IS the defect.
p_h4() {
  e_run "TMOUT=0.001"; P_WHY=""
  [[ -z "$P_DEAD" ]] || { P_WHY="a planted TMOUT=0.001 changed the run ($P_DEAD)"; P_DEAD=""; }
  _e_verdict
}
# H5: the private HOME is removed on exit, so the CLI's config and any fallback copy of the
# download do not outlive the step.
p_h5() {
  e_run; P_WHY=""
  if [[ -z "$P_DEAD" ]] && compgen -G "$LOADER_DIR/infra-credentials-home.*" >/dev/null; then
    P_WHY="the private HOME outlived the step"
  fi
  _e_verdict
}
# H6: the Tier-B download passes --no-fallback (the stub answers only that argv, so this row
# reads the call log rather than liveness: a dropped flag is a stub miss).
p_h6() {
  e_run; P_DEAD="" P_WHY=""
  grep -qxF "doppler secrets download --no-file --no-fallback --format json -p soleur-infra-privileged -c prd" "$LOADER_DIR/calls" \
    || P_WHY="the Tier-B download ran without --no-fallback"
  _e_verdict
}
p_h3() {
  local ro="$WORK/e13627/ro"
  assert_fixture_dir "$WORK"
  mkdir -p "$ro"; chmod 555 "$ro"
  if : 2>/dev/null > "$ro/writable-probe"; then
    P_DEAD="" P_WHY="HARNESS-BLIND: the read-only RUNNER_TEMP is writable (running as root?)"
    return 1
  fi
  e_run "RUNNER_TEMP=$ro"
  P_DEAD="" P_WHY=""
  if [[ "$LOADER_RC" -eq 0 ]]; then P_WHY="rc=0 with an unusable RUNNER_TEMP"
  elif ! said "verdict=loader_home_unavailable"; then P_WHY="no verdict=loader_home_unavailable line (rc=$LOADER_RC)"
  elif [[ -s "$LOADER_DIR/calls" ]]; then P_WHY="a Doppler call ran before the refusal"; fi
  _e_verdict
}
p_h3b() {
  RUNNER_TEMP_UNSET=1 e_run
  P_DEAD="" P_WHY=""
  if [[ "$LOADER_RC" -eq 0 ]]; then P_WHY="rc=0 with RUNNER_TEMP unset"
  elif ! grep -qF RUNNER_TEMP "$LOADER_DIR/stderr"; then P_WHY="stderr does not name RUNNER_TEMP (rc=$LOADER_RC)"
  elif [[ -s "$LOADER_DIR/calls" ]]; then P_WHY="a Doppler call ran before the failure"; fi
  _e_verdict
}
p_f1() {
  EXTRA_ENV=("STUB_DOWNLOAD_STDERR=$F1_FIX")
  run_loader "dp.st.TIERB-FIXTURE" "" "" "$E_PAYLOAD" 1
  EXTRA_ENV=()
  P_DEAD="" P_WHY=""
  # (review round 3 ERRFILES) The contract is now: a FRESH mktemp file RUNNER_TEMP/infra-privileged-err.XXXXXX
  # held the stderr while the step ran (read by the stub through its own fd 2), and the one EXIT trap
  # removed it. A fixed name (a link an earlier step planted could redirect it) or a file that outlives
  # the step reds here.
  local want_target got_target
  want_target="$(cd "$LOADER_DIR" && pwd -P)/infra-privileged-err."
  got_target="$(cat "$LOADER_DIR/calls.broaderr-target" 2>/dev/null)"
  if ! said "verdict=privileged_read_failed"; then P_DEAD="no verdict=privileged_read_failed (rc=$LOADER_RC)"
  elif leaked "$F1_FIX"; then P_WHY="the Tier-B download's stderr reached the log"
  elif [[ "$got_target" != "$want_target"?????? || ! "${got_target#"$want_target"}" =~ ^[A-Za-z0-9]{6}$ ]]; then
    P_WHY="the Tier-B download's stderr went to [$got_target], not a fresh RUNNER_TEMP/infra-privileged-err.XXXXXX"
  elif ! grep -qF -- "$F1_FIX" "$LOADER_DIR/calls.broaderr-snapshot" 2>/dev/null; then
    P_WHY="RUNNER_TEMP/infra-privileged-err.XXXXXX did not hold the stub's stderr while the step ran (the redirect, not the stub, must be what hid it)"
  elif [[ -e "$got_target" ]] || compgen -G "$LOADER_DIR/infra-privileged-*" >/dev/null; then
    P_WHY="the Tier-B stderr file outlived the step (no EXIT cleanup)"
  fi
  _e_verdict
}

# ---- structural predicates (python; print OK or the reason) ----
p_s1() { # <action.yml> — exactly 2 run: steps, each shell: the ruled string, byte for byte
  python3 -I - "$1" "$RULED_SHELL" <<'PY'
import sys, yaml
steps = [s for s in yaml.safe_load(open(sys.argv[1]))["runs"]["steps"] if isinstance(s, dict) and "run" in s]
bad = [repr(s.get("shell")) for s in steps if s.get("shell") != sys.argv[2]]
if len(steps) != 2 or bad:
    print("%d run: steps (want 2); shell values not equal to the ruled string: %s. EXPECTED %r on every run: step"
          " -- see the #13627 comment above the install step in action.yml" % (len(steps), ", ".join(bad) or "none", sys.argv[2]))
else:
    print("OK")
PY
}
p_s2() { # <action.yml> — closed command & shell-subset allow-list (whole-body stateful shell tokenizer, #13696)
  # CONTRACT (confined subset over .github/actions/infra-credentials/action.yml):
  #   - Closed command allow-list (S2_BUILTINS + S2_ALLOWED_CMDS + non-shadowing defined_fns).
  #   - Closed shell subset modeled exactly: no heredocs (<<, <<-, <fd><<), no ANSI-C ($'...') or
  #     locale ($"...") quoting anywhere in executable code, no quotes/command-subst inside ${...},
  #     flat (( ... )) and $(( ... )) closing only on adjacent )) (no lone parens/quotes/command-subst/;),
  #     no C-style `for (( ... ))`, closed sed flags [-n,-E,-r,-e] and closed sed `s///` allow-list,
  #     closed tar flags [xzfCv], openssl `rand`-only.
  python3 -I - "$1" <<'PY'
import re, sys, yaml

S2_BUILTINS = {
    "if", "then", "elif", "else", "fi", "for", "in", "while", "until", "do", "done",
    "case", "esac", "[[", "]]", "((", "))", "{", "}", "!",
    "set", "unset", "export", "readonly", "local", "return", "exit", "continue", "break",
    "true", "false", "echo", "printf", "read", "trap", ":",
}
S2_ALLOWED_CMDS = {
    "mkdir", "curl", "sha256sum", "tar", "rm", "mktemp",
    "jq", "tr", "openssl", "paste", "grep", "sed", "doppler",
}
S2_FORBIDDEN_FN_NAMES = S2_BUILTINS | S2_ALLOWED_CMDS | {
    "bash", "sh", "dash", "zsh", "ksh", "ash", "eval", "exec", "source", ".", "command", "builtin", "env",
}
S2_FORBIDDEN_ENV_EXACT = {
    "TAR_OPTIONS", "BASH_ENV", "ENV", "SHELLOPTS", "BASHOPTS", "GCONV_PATH",
    "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "CURL_CA_BUNDLE", "CURL_HOME",
    "GODEBUG", "SSLKEYLOGFILE", "HOSTALIASES", "LOCALDOMAIN", "RES_OPTIONS",
}
S2_FORBIDDEN_ENV_PREFIXES = ("LD_", "OPENSSL_", "SSL_CERT_")
PREFIX_KEYWORDS = {"if", "elif", "while", "until", "then", "do", "else", "!", "{", "}"}
ASSIGN_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)(\[[^\]]*\])?\+?=")

def _unquote(tok):
    out = []
    i, n = 0, len(tok)
    while i < n:
        c = tok[i]
        if c == "'":
            j = tok.find("'", i + 1)
            if j < 0:
                out.append(tok[i + 1:])
                break
            out.append(tok[i + 1:j])
            i = j + 1
        elif c == '"':
            i += 1
            while i < n and tok[i] != '"':
                if tok[i] == "\\" and i + 1 < n and tok[i + 1] in ('"', "\\", "$", "`", "\n"):
                    if tok[i + 1] != "\n":
                        out.append(tok[i + 1])
                    i += 2
                else:
                    out.append(tok[i])
                    i += 1
            if i < n:
                i += 1
        elif c == "\\" and i + 1 < n:
            if tok[i + 1] != "\n":
                out.append(tok[i + 1])
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)

def _has_unquoted_var_or_cmd(tok):
    i, n = 0, len(tok)
    in_sq = False
    in_dq = False
    while i < n:
        c = tok[i]
        if in_sq:
            if c == "'":
                in_sq = False
            i += 1
        elif in_dq:
            if c == "\\" and i + 1 < n and tok[i + 1] in ('"', "\\", "$", "`", "\n"):
                i += 2
            elif c == '"':
                in_dq = False
                i += 1
            elif c in ("$", "`"):
                return True
            else:
                i += 1
        elif c == "'":
            in_sq = True
            i += 1
        elif c == '"':
            in_dq = True
            i += 1
        elif c == "\\" and i + 1 < n:
            i += 2
        elif c in ("$", "`"):
            return True
        else:
            i += 1
    return False

def _sed_script_bad(script):
    """Closed sed command allow-list: only s<d><pat><d><repl><d>[gip0-9]* (with optional numeric/$ address).
    Rejects every other sed command (e, w, W, y, r, q, etc.), regex address modifiers (I/M), and exec/write flags."""
    s = script
    i, n = 0, len(s)
    def _skip_delim(pos, delim, allow_cc=True):
        in_cc = False
        while pos < n and (in_cc or s[pos] != delim):
            if not in_cc and s[pos] == "\\" and pos + 1 < n:
                pos += 2
            elif allow_cc and not in_cc and s[pos] == "[":
                in_cc = True
                pos += 1
                if pos < n and s[pos] == "^":
                    pos += 1
                if pos < n and s[pos] == "]":
                    pos += 1
            elif in_cc and s[pos] == "[" and pos + 1 < n and s[pos + 1] in (":", ".", "="):
                sub_d = s[pos + 1] + "]"
                end_sub = s.find(sub_d, pos + 2)
                pos = n if end_sub < 0 else end_sub + 2
            elif in_cc and s[pos] == "]":
                in_cc = False
                pos += 1
            else:
                pos += 1
        return pos + 1
    while i < n:
        while i < n and s[i] in " \t\n;{}":
            i += 1
        if i >= n:
            break
        if s[i] == "#":
            nl = s.find("\n", i)
            i = n if nl < 0 else nl + 1
            continue
        # Allow only plain numeric / $ addresses (no regex addresses or GNU I/M modifiers)
        while i < n and (s[i].isdigit() or s[i] in "$,! \t"):
            i += 1
        if i >= n:
            break
        cmd = s[i]
        if cmd in ("{", "}", ";", "\n"):
            i += 1
            continue
        if cmd == "s" and i + 1 < n:
            d = s[i + 1]
            i = _skip_delim(i + 2, d, allow_cc=True)
            i = _skip_delim(i, d, allow_cc=False)
            flags = []
            while i < n and s[i] not in " \t\n;{}":
                flags.append(s[i])
                i += 1
            fstr = "".join(flags)
            if any(ch not in "gip0123456789" for ch in fstr):
                return f"sed s/// flag '{fstr}'"
        else:
            return f"sed command '{cmd}'"
    return None

def _scan_param_exp(src, start, line_no, found, step_name, buf=None):
    """Scan ${...} from `${` with balanced braces. Confined subset: forbids quotes, $', $(, and ` inside ${...}."""
    i, n = start + 2, len(src)
    bdepth = 1
    if buf is not None:
        buf.append("${")
    while i < n and bdepth > 0:
        ch = src[i]
        if ch == "\\" and i + 1 < n:
            if src[i + 1] == "\n":
                line_no += 1
            if buf is not None:
                buf.append(src[i:i + 2])
            i += 2
        elif src[i:i + 2] == "$'":
            found.append(f"{step_name} line {line_no}: cause=ansi_c_quote_forbidden token=$' — ANSI-C $'...' inside ${{...}} forbidden")
            if buf is not None:
                buf.append("$'")
            i += 2
        elif src[i:i + 2] == '$"':
            found.append(f"{step_name} line {line_no}: cause=locale_quote_forbidden token=$\" — locale $\"...\" quoting inside ${{...}} forbidden")
            if buf is not None:
                buf.append('$"')
            i += 2
        elif src[i:i + 2] == "$(":
            found.append(f"{step_name} line {line_no}: cause=param_exp_quote_or_subst_forbidden token=$( — command substitution inside ${{...}} forbidden")
            if buf is not None:
                buf.append("$(")
            i += 2
        elif ch in ('"', "'", "`"):
            found.append(f"{step_name} line {line_no}: cause=param_exp_quote_or_subst_forbidden token={ch} — quote/backtick inside ${{...}} forbidden")
            if buf is not None:
                buf.append(ch)
            i += 1
        elif ch == "{":
            bdepth += 1
            if buf is not None:
                buf.append(ch)
            i += 1
        elif ch == "}":
            bdepth -= 1
            if buf is not None:
                buf.append(ch)
            i += 1
        else:
            if ch == "\n":
                line_no += 1
            if buf is not None:
                buf.append(ch)
            i += 1
    return i, line_no

def _scan_subst_body(src, start, end_char, line_no, found, step_name):
    """Find matching closing delimiter for $(...) / <(...) / >(...) or `...`.
    Respects single/double quotes, ${...} param expansions, # comments, and case-arm `)` at any depth."""
    i, n = start, len(src)
    if end_char == "`":
        buf = []
        while i < n:
            c = src[i]
            if c == "\\" and i + 1 < n:
                buf.append(src[i + 1])
                if src[i + 1] == "\n":
                    line_no += 1
                i += 2
            elif c == "`":
                return "".join(buf), i + 1, line_no
            else:
                if c == "\n":
                    line_no += 1
                buf.append(c)
                i += 1
        return "".join(buf), i, line_no
    depth = 1
    in_sq = False
    in_dq = False
    case_stack = []  # list of [depth, state]
    cmd_pos = True
    word_buf = []
    prev_ch = "("
    buf = []
    def _flush_word():
        nonlocal cmd_pos
        if not word_buf:
            return
        w = "".join(word_buf)
        word_buf.clear()
        if case_stack and case_stack[-1][0] == depth:
            if case_stack[-1][1] == "header" and w == "in":
                case_stack[-1][1] = "pattern"
                cmd_pos = False
                return
            if w == "esac" and (cmd_pos or case_stack[-1][1] == "pattern"):
                case_stack.pop()
                cmd_pos = False
                return
        if cmd_pos and w == "case":
            case_stack.append([depth, "header"])
            cmd_pos = False
        elif cmd_pos and w in ("if", "then", "elif", "else", "do", "while", "until", "!"):
            cmd_pos = True
        else:
            cmd_pos = False
    while i < n:
        c = src[i]
        if in_sq:
            if c == "'":
                in_sq = False
            if c == "\n":
                line_no += 1
            buf.append(c)
            prev_ch = c
            i += 1
        elif in_dq:
            if c == "\\" and i + 1 < n:
                if src[i + 1] == "\n":
                    line_no += 1
                buf.append(src[i:i + 2])
                prev_ch = src[i + 1]
                i += 2
            elif src[i:i + 2] == "${":
                i, line_no = _scan_param_exp(src, i, line_no, found, step_name, buf)
                prev_ch = "}"
            elif src[i:i + 2] == "$(":
                sub, i, line_no = _scan_subst_body(src, i + 2, ")", line_no, found, step_name)
                buf.append("$(" + sub + ")")
                prev_ch = ")"
            elif c == "`":
                sub, i, line_no = _scan_subst_body(src, i + 1, "`", line_no, found, step_name)
                buf.append("`" + sub + "`")
                prev_ch = "`"
            elif c == '"':
                in_dq = False
                buf.append(c)
                prev_ch = c
                i += 1
            else:
                if c == "\n":
                    line_no += 1
                buf.append(c)
                prev_ch = c
                i += 1
        else:
            if c.isalnum() or c == "_":
                word_buf.append(c)
                buf.append(c)
                prev_ch = c
                i += 1
                continue
            _flush_word()
            if src[i:i + 2] == "$'":
                found.append(f"{step_name} line {line_no}: cause=ansi_c_quote_forbidden token=$' — ANSI-C $'...' forbidden inside substitution")
                buf.append("$'")
                i += 2
                prev_ch = "'"
                cmd_pos = False
                continue
            if src[i:i + 2] == '$"':
                found.append(f"{step_name} line {line_no}: cause=locale_quote_forbidden token=$\" — locale $\"...\" quoting forbidden inside substitution")
                buf.append('$"')
                i += 2
                prev_ch = '"'
                cmd_pos = False
                continue
            if src[i:i + 2] == "${":
                i, line_no = _scan_param_exp(src, i, line_no, found, step_name, buf)
                prev_ch = "}"
                cmd_pos = False
                continue
            if c == "#" and prev_ch in " \t\r\n;|&()":
                nl = src.find("\n", i)
                end = n if nl < 0 else nl
                buf.append(src[i:end])
                prev_ch = "#"
                i = end
                continue
            if c == "\\" and i + 1 < n:
                if src[i + 1] == "\n":
                    line_no += 1
                buf.append(src[i:i + 2])
                prev_ch = src[i + 1]
                i += 2
            elif c == "'":
                in_sq = True
                buf.append(c)
                prev_ch = c
                cmd_pos = False
                i += 1
            elif c == '"':
                in_dq = True
                buf.append(c)
                prev_ch = c
                cmd_pos = False
                i += 1
            elif src[i:i + 3] == ";;&":
                if case_stack and case_stack[-1][0] == depth:
                    case_stack[-1][1] = "pattern"
                buf.append(";;&")
                prev_ch = "&"
                cmd_pos = True
                i += 3
            elif src[i:i + 2] in (";;", ";&"):
                if case_stack and case_stack[-1][0] == depth:
                    case_stack[-1][1] = "pattern"
                buf.append(src[i:i + 2])
                prev_ch = src[i + 1]
                cmd_pos = True
                i += 2
            elif c == "(":
                depth += 1
                buf.append(c)
                prev_ch = c
                cmd_pos = True
                i += 1
            elif c == ")":
                if case_stack and case_stack[-1][0] == depth and case_stack[-1][1] == "pattern":
                    case_stack[-1][1] = "body"
                    buf.append(c)
                    prev_ch = c
                    cmd_pos = True
                    i += 1
                    continue
                depth -= 1
                if depth == 0:
                    return "".join(buf), i + 1, line_no
                buf.append(c)
                prev_ch = c
                cmd_pos = False
                i += 1
            else:
                if c == "\n":
                    line_no += 1
                if c in ";|&\n{":
                    cmd_pos = True
                elif c not in " \t\r":
                    cmd_pos = False
                buf.append(c)
                prev_ch = c
                i += 1
    return "".join(buf), i, line_no

def _scan_arith(src, start, line_no, nested, found, step_name):
    """Scan $(( ... )) from after `$((` to adjacent `))`, delegating ${...} to _scan_param_exp and forbidding
    ANSI-C/locale quoting, inner lone parens, quotes, and ';' (closes POSIX subshell backtracking)."""
    i, n = start, len(src)
    aline = line_no
    closed = False
    while i < n:
        if src[i:i + 2] == "))":
            i += 2
            closed = True
            break
        if src[i:i + 2] == "$'":
            found.append(f"{step_name} line {line_no}: cause=ansi_c_quote_forbidden token=$' — ANSI-C $'...' inside $(( )) forbidden")
            i += 2
            continue
        if src[i:i + 2] == '$"':
            found.append(f"{step_name} line {line_no}: cause=locale_quote_forbidden token=$\" — locale $\"...\" inside $(( )) forbidden")
            i += 2
            continue
        if src[i:i + 2] == "${":
            i, line_no = _scan_param_exp(src, i, line_no, found, step_name)
            continue
        sub = _scan_subst_token(src, i, line_no, nested, found, step_name)
        if sub is not None:
            i, line_no = sub
        elif src[i] == "\\" and i + 1 < n:
            if src[i + 1] == "\n":
                line_no += 1
            i += 2
        elif src[i] in ("(", ")", ";", "'", '"'):
            found.append(f"{step_name} line {line_no}: cause=arith_construct_forbidden token={src[i]} — paren/semicolon/quote inside $(( )) forbidden")
            i += 1
        else:
            if src[i] == "\n":
                line_no += 1
            i += 1
    if not closed:
        found.append(f"{step_name} line {aline}: cause=arith_construct_forbidden token=$(( — unterminated $(( ))")
    return i, line_no

def _scan_subst_token(src, i, line_no, nested, found, step_name, buf=None):
    """Scan `$((...))`, `$(...)`, or backtick at src[i]; returns (new_i, line_no) or None."""
    if src[i:i + 3] == "$((":
        i, line_no = _scan_arith(src, i + 3, line_no, nested, found, step_name)
        if buf is not None:
            buf.append("$((ARITH))")
        return i, line_no
    if src[i:i + 2] == "$(":
        sub_line = line_no
        body, i, line_no = _scan_subst_body(src, i + 2, ")", line_no, found, step_name)
        nested.append((body, sub_line))
        if buf is not None:
            buf.append("$(SUB)")
        return i, line_no
    if src[i] == "`":
        sub_line = line_no
        body, i, line_no = _scan_subst_body(src, i + 1, "`", line_no, found, step_name)
        nested.append((body, sub_line))
        if buf is not None:
            buf.append("`SUB`")
        return i, line_no
    return None

def tokenize(src, found, step_name, base_line=1):
    """Return (tokens, nested_scripts) where tokens are (kind, text, line_no)."""
    tokens = []
    nested = []
    i, n = 0, len(src)
    line_no = base_line
    while i < n:
        c = src[i]
        if c in " \t\r":
            i += 1
            continue
        if c == "\\" and i + 1 < n and src[i + 1] == "\n":
            line_no += 1
            i += 2
            continue
        if c == "\n":
            tokens.append(("SEP", "\n", line_no))
            line_no += 1
            i += 1
            continue
        if c == "#":
            nl = src.find("\n", i)
            i = n if nl < 0 else nl
            continue
        # Flat (( ... )) arithmetic compound command closing ONLY on adjacent `))` (closes POSIX subshell backtracking)
        if src[i:i + 2] == "((":
            aline = line_no
            i += 2
            closed = False
            while i < n:
                if src[i:i + 2] == "))":
                    i += 2
                    closed = True
                    break
                if src[i:i + 2] == "$'":
                    found.append(f"{step_name} line {line_no}: cause=ansi_c_quote_forbidden token=$' — ANSI-C $'...' inside (( )) forbidden")
                    i += 2
                elif src[i:i + 2] == '$"':
                    found.append(f"{step_name} line {line_no}: cause=locale_quote_forbidden token=$\" — locale $\"...\" inside (( )) forbidden")
                    i += 2
                elif src[i:i + 2] == "${":
                    i, line_no = _scan_param_exp(src, i, line_no, found, step_name)
                elif src[i:i + 2] == "$(":
                    found.append(f"{step_name} line {line_no}: cause=arith_construct_forbidden token=$( — command substitution inside (( )) forbidden")
                    i += 2
                elif src[i] in ("'", '"', "`", ";", "(", ")"):
                    found.append(f"{step_name} line {line_no}: cause=arith_construct_forbidden token={src[i]} — quotes/backtick/semicolon/paren inside (( )) forbidden")
                    i += 1
                else:
                    if src[i] == "\n":
                        line_no += 1
                    i += 1
            if not closed:
                found.append(f"{step_name} line {aline}: cause=arith_construct_forbidden token=(( — unterminated (( ))")
            tokens.append(("ARITH_CMD", "((ARITH))", aline))
            continue
        # Two-char / three-char operators
        if src[i:i + 3] in ("<<<", "&>>", "<<-"):
            op = src[i:i + 3]
            tokens.append(("HEREDOC" if op == "<<-" else "OP", op, line_no))
            i += 3
            continue
        if src[i:i + 2] == "<<":
            tokens.append(("HEREDOC", "<<", line_no))
            i += 2
            continue
        if src[i:i + 2] in (";;", "&&", "||", "|&", "[[", "]]", "))"):
            op = src[i:i + 2]
            if op in (";;", "&&", "||", "|&"):
                tokens.append(("SEP", op, line_no))
            else:
                tokens.append(("WORD", op, line_no))
            i += 2
            continue
        if src[i:i + 2] in (">>", "<&", ">&", ">|", "<>", "&>"):
            tokens.append(("OP", src[i:i + 2], line_no))
            i += 2
            continue
        if c in ";|&":
            tokens.append(("SEP", c, line_no))
            i += 1
            continue
        if src[i:i + 2] in ("<(", ">("):
            sub_line = line_no
            body, i, line_no = _scan_subst_body(src, i + 2, ")", line_no, found, step_name)
            nested.append((body, sub_line))
            tokens.append(("WORD", "<SUB>", sub_line))
            continue
        if c in "<>":
            tokens.append(("OP", c, line_no))
            i += 1
            continue
        if c in "()":
            tokens.append(("PAREN", c, line_no))
            i += 1
            continue
        # Scan a word (possibly containing quotes, escapes, ${...}, $(...), $((...)), `...`)
        wline = line_no
        buf = []
        while i < n:
            ch = src[i]
            if ch in " \t\r\n;|&<>()":
                break
            if ch == "\\" and i + 1 < n:
                if src[i + 1] == "\n":
                    line_no += 1
                    i += 2
                    continue
                buf.append(src[i:i + 2])
                i += 2
            elif src[i:i + 2] == "$'":
                found.append(f"{step_name} line {line_no}: cause=ansi_c_quote_forbidden token=$' — ANSI-C $'...' quoting forbidden in infra-credentials")
                i += 2
                while i < n and src[i] != "'":
                    if src[i] == "\\" and i + 1 < n:
                        if src[i + 1] == "\n":
                            line_no += 1
                        i += 2
                    else:
                        if src[i] == "\n":
                            line_no += 1
                        i += 1
                if i < n:
                    i += 1
                buf.append("$''")
            elif src[i:i + 2] == '$"':
                found.append(f"{step_name} line {line_no}: cause=locale_quote_forbidden token=$\" — locale $\"...\" quoting forbidden in infra-credentials")
                i += 2
                buf.append('$"')
            elif src[i:i + 2] == "${":
                i, line_no = _scan_param_exp(src, i, line_no, found, step_name, buf)
            elif ch == "'":
                j = src.find("'", i + 1)
                if j < 0:
                    line_no += src.count("\n", i)
                    buf.append(src[i:])
                    i = n
                else:
                    line_no += src.count("\n", i, j + 1)
                    buf.append(src[i:j + 1])
                    i = j + 1
            elif ch == '"':
                buf.append('"')
                i += 1
                while i < n and src[i] != '"':
                    if src[i] == "\\" and i + 1 < n:
                        if src[i + 1] == "\n":
                            line_no += 1
                        buf.append(src[i:i + 2])
                        i += 2
                    elif src[i:i + 2] == "${":
                        i, line_no = _scan_param_exp(src, i, line_no, found, step_name, buf)
                    elif src[i:i + 2] == "$'":
                        found.append(f"{step_name} line {line_no}: cause=ansi_c_quote_forbidden token=$' — ANSI-C $'...' inside double quotes forbidden")
                        buf.append("$'")
                        i += 2
                    else:
                        sub = _scan_subst_token(src, i, line_no, nested, found, step_name, buf)
                        if sub is not None:
                            i, line_no = sub
                        else:
                            if src[i] == "\n":
                                line_no += 1
                            buf.append(src[i])
                            i += 1
                if i < n:
                    buf.append('"')
                    i += 1
            else:
                sub = _scan_subst_token(src, i, line_no, nested, found, step_name, buf)
                if sub is not None:
                    i, line_no = sub
                else:
                    buf.append(ch)
                    i += 1
        word = "".join(buf)
        if word.isdigit() and i < n and src[i] in "<>":
            op_start = i
            if src[i:i + 3] == "<<-":
                i += 3
                tokens.append(("HEREDOC", word + "<<-", wline))
            elif src[i:i + 3] == "<<<":
                i += 3
                tokens.append(("OP", word + "<<<", wline))
            elif src[i:i + 2] == "<<":
                i += 2
                tokens.append(("HEREDOC", word + "<<", wline))
            elif src[i:i + 2] in (">>", "<&", ">&", ">|", "<>"):
                i += 2
                tokens.append(("OP", word + src[op_start:i], wline))
            else:
                i += 1
                tokens.append(("OP", word + src[op_start:i], wline))
        elif word:
            tokens.append(("WORD", word, wline))
    return tokens, nested

def audit_script(step_name, src, defined_fns, found, counter, base_line=1):
    tokens, nested = tokenize(src, found, step_name, base_line=base_line)
    # Audit simple commands in token stream
    i, n = 0, len(tokens)
    case_stack = []
    in_bracket = 0
    while i < n:
        kind, text, lno = tokens[i]
        if kind == "HEREDOC":
            found.append(f"{step_name} line {lno}: cause=heredoc_forbidden token={text} — heredocs forbidden in infra-credentials (prevents unquoted single-quote subst bypass)")
            i += 1
            continue
        if kind == "ARITH_CMD":
            i += 1
            continue
        if in_bracket:
            if kind == "WORD" and text == "]]":
                in_bracket -= 1
            elif kind == "WORD":
                u_tok = _unquote(text)
                if "[" in u_tok and ("$(" in u_tok or "`" in u_tok):
                    found.append(f"{step_name} line {lno}: cause=builtin_arith_subst token=[[ — command substitution in [[ ]] subscript forbidden")
            i += 1
            continue
        if kind == "SEP":
            if text == ";;" and case_stack:
                case_stack[-1] = "pattern"
            i += 1
            continue
        if kind == "PAREN":
            if text == ")" and case_stack and case_stack[-1] == "pattern":
                case_stack[-1] = "body"
            i += 1
            continue
        if kind == "OP":
            i += 2
            continue
        if case_stack:
            st = case_stack[-1]
            if st == "header":
                if text == "in":
                    case_stack[-1] = "pattern"
                i += 1
                continue
            if st == "pattern":
                if text == "esac":
                    case_stack.pop()
                i += 1
                continue
        if text == "esac" and case_stack:
            case_stack.pop()
            i += 1
            continue
        if text == "[[":
            in_bracket += 1
            i += 1
            continue
        if text == "case":
            case_stack.append("header")
            i += 1
            continue
        if text == "for":
            i += 1
            while i < n and not (tokens[i][0] == "SEP" or (tokens[i][0] == "WORD" and tokens[i][1] == "do")):
                if tokens[i][0] == "ARITH_CMD":
                    found.append(f"{step_name} line {tokens[i][2]}: cause=c_style_for_forbidden token=for(( — C-style for(( )) loop forbidden in infra-credentials")
                elif tokens[i][0] == "HEREDOC":
                    found.append(f"{step_name} line {tokens[i][2]}: cause=heredoc_forbidden token={tokens[i][1]} — heredocs forbidden")
                i += 1
            continue
        if text in PREFIX_KEYWORDS or text in ("fi", "done"):
            i += 1
            continue
        # Function definition: name ( ) {
        if i + 2 < n and tokens[i + 1][0] == "PAREN" and tokens[i + 1][1] == "(" and tokens[i + 2][0] == "PAREN" and tokens[i + 2][1] == ")":
            if text in S2_FORBIDDEN_FN_NAMES:
                found.append(f"{step_name} line {lno}: cause=fn_shadow_forbidden token={text} — defining a shell function named after a builtin/shell/allowed binary is forbidden")
            else:
                defined_fns.add(text)
            i += 3
            continue
        # Skip leading VAR=val / VAR+=val / VAR=(...) assignments, refusing steering/exec env vars & subscript subst
        am = ASSIGN_RE.match(text)
        if am:
            vn_u = am.group(1).upper()
            if vn_u in S2_FORBIDDEN_ENV_EXACT or vn_u.startswith(S2_FORBIDDEN_ENV_PREFIXES):
                found.append(f"{step_name} line {lno}: cause=forbidden_env_prefix token={am.group(1)} — steering/exec env assignment forbidden in infra-credentials")
            if am.group(2):
                sub_u = _unquote(am.group(2))
                if "$(" in sub_u or "`" in sub_u:
                    found.append(f"{step_name} line {lno}: cause=builtin_arith_subst token={am.group(1)} — command substitution in array assignment subscript forbidden")
            if text.endswith("=") and i + 1 < n and tokens[i + 1][0] == "PAREN" and tokens[i + 1][1] == "(":
                i += 2
                depth = 1
                while i < n and depth > 0:
                    if tokens[i][0] == "PAREN" and tokens[i][1] == "(":
                        depth += 1
                    elif tokens[i][0] == "PAREN" and tokens[i][1] == ")":
                        depth -= 1
                    elif tokens[i][0] == "WORD":
                        u_tok = _unquote(tokens[i][1])
                        if "[" in u_tok and ("$(" in u_tok or "`" in u_tok):
                            found.append(f"{step_name} line {tokens[i][2]}: cause=builtin_arith_subst token={am.group(1)} — command substitution in compound array subscript forbidden")
                    i += 1
                continue
            i += 1
            continue
        # Command position! Collect args up to next SEP / PAREN / closing brace
        cmd_raw = text
        cmd_line = lno
        cmd = _unquote(cmd_raw)
        i += 1
        args_raw = []
        while i < n:
            tk, tt, _tl = tokens[i]
            if tk == "SEP":
                break
            if tk == "HEREDOC":
                found.append(f"{step_name} line {_tl}: cause=heredoc_forbidden token={tt} — heredocs forbidden in infra-credentials")
                i += 1
                continue
            if tk == "PAREN":
                if tt == "(" and cmd in ("readonly", "local", "export") and args_raw and args_raw[-1].endswith("="):
                    i += 1
                    depth = 1
                    while i < n and depth > 0:
                        if tokens[i][0] == "PAREN" and tokens[i][1] == "(":
                            depth += 1
                        elif tokens[i][0] == "PAREN" and tokens[i][1] == ")":
                            depth -= 1
                        elif tokens[i][0] == "WORD":
                            u_tok = _unquote(tokens[i][1])
                            if "[" in u_tok and ("$(" in u_tok or "`" in u_tok):
                                found.append(f"{step_name} line {tokens[i][2]}: cause=builtin_arith_subst token={cmd} — command substitution in {cmd} array subscript forbidden")
                        i += 1
                    continue
                break
            if tk == "OP":
                i += 2
                continue
            if tt == "}":
                break
            args_raw.append(tt)
            i += 1
        args = [_unquote(a) for a in args_raw]
        counter[0] += 1

        # Evaluate command against closed allow-list
        if _has_unquoted_var_or_cmd(cmd_raw):
            found.append(f"{step_name} line {cmd_line}: cause=variable_command token={cmd_raw} — variable-expanded command position forbidden (S2_ALLOWED_CMDS)")
            continue
        if "/" in cmd:
            found.append(f"{step_name} line {cmd_line}: cause=path_command token={cmd} — path-qualified command forbidden (S2_ALLOWED_CMDS)")
            continue
        if cmd in S2_BUILTINS or cmd in defined_fns:
            if cmd in ("export", "readonly", "local"):
                for a in args:
                    if a.startswith("-"):
                        continue
                    vname = a.split("=", 1)[0].split("[", 1)[0].rstrip("+").upper()
                    if vname in S2_FORBIDDEN_ENV_EXACT or vname.startswith(S2_FORBIDDEN_ENV_PREFIXES):
                        found.append(f"{step_name} line {cmd_line}: cause=forbidden_env_prefix token={vname} — {cmd} of steering/exec env var forbidden in infra-credentials")
                    if "[" in a and ("$(" in a or "`" in a):
                        found.append(f"{step_name} line {cmd_line}: cause=builtin_arith_subst token={cmd} — command substitution in {cmd} subscript forbidden")
            if cmd in ("read", "unset"):
                for a in args:
                    if "[" in a and ("$(" in a or "`" in a):
                        found.append(f"{step_name} line {cmd_line}: cause=builtin_arith_subst token={cmd} — command substitution in {cmd} subscript forbidden")
            elif cmd == "printf":
                for pi, a in enumerate(args):
                    if a == "-v" and pi + 1 < len(args) and "[" in args[pi + 1] and ("$(" in args[pi + 1] or "`" in args[pi + 1]):
                        found.append(f"{step_name} line {cmd_line}: cause=builtin_arith_subst token=printf — command substitution in printf -v subscript forbidden")
                    elif a.startswith("-v") and len(a) > 2 and "[" in a and ("$(" in a or "`" in a):
                        found.append(f"{step_name} line {cmd_line}: cause=builtin_arith_subst token=printf — command substitution in printf -v subscript forbidden")
            if cmd == "trap":
                ti = 0
                if ti < len(args) and args[ti] in ("-p", "-l"):
                    continue
                if ti < len(args) and args[ti] == "--":
                    ti += 1
                if ti < len(args):
                    act_raw = args_raw[ti]
                    act = args[ti]
                    if act in ("", "-"):
                        continue
                    if _has_unquoted_var_or_cmd(act_raw):
                        found.append(f"{step_name} line {cmd_line}: cause=trap_dynamic token={act_raw} — dynamic trap action forbidden")
                    else:
                        audit_script(f"{step_name}:trap", act, defined_fns, found, counter, base_line=cmd_line)
            continue
        if cmd not in S2_ALLOWED_CMDS:
            found.append(f"{step_name} line {cmd_line}: cause=cmd_not_allowlisted token={cmd} — only closed-allowlist builtins/binaries permitted in infra-credentials (update S2_ALLOWED_CMDS in infra-credentials.test.sh only after CTO review)")
            continue
        # Sub-command / exec-flag checks for allowed external binaries
        if cmd == "doppler":
            if len(args) < 2 or (args[0], args[1]) not in {("secrets", "download"), ("secrets", "get")}:
                found.append(f"{step_name} line {cmd_line}: cause=doppler_subcmd token={' '.join(args[:3])} — doppler may only run 'secrets download' or 'secrets get'")
        elif cmd == "sed":
            scripts = []  # list of (raw, unquoted)
            si = 0
            expect_script = False
            saw_dd = False
            saw_e = False
            first_pos = None
            while si < len(args):
                a = args[si]
                ar = args_raw[si]
                if expect_script:
                    scripts.append((ar, a))
                    expect_script = False
                elif saw_dd:
                    if first_pos is None and not saw_e:
                        first_pos = (ar, a)
                elif a == "--":
                    saw_dd = True
                elif a.startswith("--"):
                    found.append(f"{step_name} line {cmd_line}: cause=sed_forbidden_flag token={a} — sed long options forbidden")
                elif a == "-e":
                    saw_e = True
                    expect_script = True
                elif a.startswith("-") and len(a) > 1:
                    flags_part = a[1:]
                    if "e" in flags_part:
                        epos = flags_part.index("e")
                        pre_flags = flags_part[:epos]
                        if any(ch not in "nEr" for ch in pre_flags):
                            found.append(f"{step_name} line {cmd_line}: cause=sed_forbidden_flag token={a} — sed flag outside [-n,-E,-r,-e] forbidden")
                        saw_e = True
                        tail = flags_part[epos + 1:]
                        if tail:
                            scripts.append((ar, tail))
                        else:
                            expect_script = True
                    elif any(ch not in "nEr" for ch in flags_part):
                        found.append(f"{step_name} line {cmd_line}: cause=sed_forbidden_flag token={a} — sed flag outside [-n,-E,-r,-e] forbidden")
                else:
                    if first_pos is None:
                        first_pos = (ar, a)
                si += 1
            if not saw_e and first_pos is not None:
                scripts.append(first_pos)
            for sc_raw, sc in scripts:
                if _has_unquoted_var_or_cmd(sc_raw):
                    found.append(f"{step_name} line {cmd_line}: cause=sed_dynamic_script token={sc_raw} — variable-expanded sed script forbidden")
                    continue
                bad = _sed_script_bad(sc)
                if bad:
                    found.append(f"{step_name} line {cmd_line}: cause=sed_exec_flag token={bad} — sed e/w commands/flags forbidden")
        elif cmd == "tar":
            # Closed flag allowlist: only safe extract flags [xzfCv] and non-option operands; forbid all --* long flags and -I/-F/etc.
            for idx_a, a in enumerate(args):
                if a.startswith("--"):
                    found.append(f"{step_name} line {cmd_line}: cause=tar_exec_flag token={a} — tar long options forbidden")
                elif a.startswith("-") and len(a) > 1:
                    if any(ch not in "xzfCv" for ch in a[1:]):
                        found.append(f"{step_name} line {cmd_line}: cause=tar_exec_flag token={a} — tar option outside [xzfCv] forbidden")
                elif idx_a == 0 and a and all(ch.isalpha() for ch in a) and any(ch not in "xzfCv" for ch in a):
                    found.append(f"{step_name} line {cmd_line}: cause=tar_exec_flag token={a} — tar bare option outside [xzfCv] forbidden")
        elif cmd == "openssl":
            if not args or args[0] != "rand":
                found.append(f"{step_name} line {cmd_line}: cause=openssl_subcmd token={' '.join(args[:2])} — openssl may only run 'rand'")
            for a in args:
                if a in ("-engine", "-provider", "-provider-path", "-config"):
                    found.append(f"{step_name} line {cmd_line}: cause=openssl_exec_flag token={a} — openssl code-loading flag forbidden")
    for body, sub_line in nested:
        audit_script(f"{step_name}:subst", body, defined_fns, found, counter, base_line=sub_line)

Loader = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
doc = yaml.load(open(sys.argv[1]).read(), Loader=Loader)
all_steps = (doc.get("runs") or {}).get("steps") or []
found = []
counter = [0]
for idx, s in enumerate(all_steps):
    if not isinstance(s, dict) or "uses" in s or "run" not in s:
        found.append(f"step[{idx}]: cause=uses_step_forbidden — every step in infra-credentials must be a reviewed run: step")
        continue
    body = str(s.get("run") or "")
    sname = str(s.get("name") or f"step[{idx}]")
    defined_fns = set()
    audit_script(sname, body, defined_fns, found, counter, base_line=1)
if counter[0] < 20:
    found.append(f"vacuity: only {counter[0]} commands checked (min 20) — run bodies truncated or parser skipped them")
if found:
    print("S.2 failed: " + " || ".join(found))
else:
    print("OK")
PY
}
p_s3() { # <action.yml> <smoke action.yml> — structural pins: shell:, single run step, CLI pin, curl flags, no literal sentinel
  python3 -I - "$1" "$2" <<'PY'
import re, sys, yaml
ld_doc = yaml.safe_load(open(sys.argv[1]))
sm_raw = open(sys.argv[2]).read()
sm_doc = yaml.safe_load(sm_raw)
ld = [s.get("shell") for s in ld_doc["runs"]["steps"] if isinstance(s, dict) and "run" in s]
sm_all = (sm_doc.get("runs") or {}).get("steps") or []
sm_steps = [s for s in sm_all if isinstance(s, dict) and "run" in s]
sm = [s.get("shell") for s in sm_steps]
if len(sm_all) != 1 or len(sm) != 1 or set(sm_steps[0]) != {"name", "shell", "env", "run"} or not ld or any(v != sm[0] for v in ld):
    print("smoke run: all_steps=%d run_steps=%d keys=%s shell=%r; loader shell values=%r (must be single run step with exact keys and byte-identical shell)" % (
        len(sm_all), len(sm), sorted(sm_steps[0]) if sm_steps else [], sm[0] if sm else None, ld))
    sys.exit(0)
if "SHELL_LAUNCH_SMOKE_OK" in sm_raw:
    print("smoke action.yml contains literal SHELL_LAUNCH_SMOKE_OK (must assemble via printf so raw grep cannot be spoofed)")
    sys.exit(0)
# (#13627 review) the smoke installs the SAME CLI the loader runs, so a pin bump cannot leave it
# proving the HOME move against a binary the loader no longer uses.
PIN = ("DOPPLER_CLI_VERSION", "DOPPLER_CLI_SHA256")
def pins(doc, pred):
    st = [s for s in doc["runs"]["steps"] if isinstance(s, dict) and pred(str(s.get("run", "")))]
    return [tuple((s.get("env") or {}).get(k) for k in PIN) for s in st]
lp = pins(ld_doc, lambda r: "tar xzf" in r)
spn = pins(sm_doc, lambda r: True)
if len(lp) != 1 or None in lp[0] or spn != lp:
    print("CLI pin: loader install step %r, smoke step %r (must be equal and present)" % (lp, spn))
    sys.exit(0)
# (#13696) smoke install curl must carry leading `-q --proto =https --proto-redir =https`
run_body = "\n".join(l for l in str(sm_steps[0].get("run", "")).split("\n") if not l.lstrip().startswith("#"))
if not re.search(r"(?m)^\s*curl\s+-q\s+--proto\s+=https\s+--proto-redir\s+=https\b", run_body):
    print("smoke curl is missing leading `-q --proto =https --proto-redir =https`")
    sys.exit(0)
print("OK")
PY
}
p_s4() { # <shell-launch-smoke.yml> — PR-only, secretless, plant -> one fixture -> plain-bash control
  python3 -I - "$1" <<'PY'
import glob, json, os, re, sys, yaml
_yload = lambda f: yaml.load(f, Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))
doc = _yload(open(sys.argv[1]))
bad = []
# PyYAML reads the bare key `on` as boolean True.
on = doc.get("on", doc.get(True))
keys = sorted(on) if isinstance(on, dict) else ([on] if isinstance(on, str) else list(on or []))
if keys != ["pull_request"]:
    bad.append("on: %r (want pull_request only: the job runs a fork-editable fixture)" % (keys,))
if doc.get("permissions", None) != {}:
    bad.append("workflow permissions: %r (want {})" % (doc.get("permissions", "<absent>"),))
if re.search(r"\bsecrets\s*(?:\.|\[)", json.dumps(doc)):
    bad.append("workflow references secrets (secretless by design)")
pr_on = ((on or {}).get("pull_request") or {}) if isinstance(on, dict) else {}
for bad_k in ("paths-ignore", "branches", "branches-ignore"):
    if bad_k in pr_on:
        bad.append("on.pull_request declares %s (could skip smoke on PRs)" % bad_k)
jobs = doc.get("jobs") or {}
if not jobs:
    bad.append("no jobs")
for name, job in jobs.items():
    if "environment" in job:
        bad.append("job %s declares environment: %r (secretless by design)" % (name, job["environment"]))
    if "if" in job:
        bad.append("job %s declares if: %r (smoke job must run unconditionally)" % (name, job["if"]))
    steps = job.get("steps") or []
    co = [st for st in steps if str(st.get("uses", "")).startswith("actions/checkout@")]
    if not co or any((st.get("with") or {}).get("persist-credentials") is not False for st in co):
        bad.append("job %s: checkout without persist-credentials: false" % name)
    sm = [i for i, st in enumerate(steps) if st.get("uses") == "./.github/actions/shell-launch-smoke"]
    if len(sm) != 1:
        bad.append("job %s: %d steps use ./.github/actions/shell-launch-smoke (want exactly 1)" % (name, len(sm)))
        continue
    if steps[sm[0]].get("continue-on-error") or "if" in steps[sm[0]]:
        bad.append("job %s: fixture step must not have continue-on-error or if" % name)
    def code(st):  # the run body without comment lines, so a comment cannot satisfy an anchor
        return "\n".join(l for l in str(st.get("run", "")).splitlines() if not l.lstrip().startswith("#"))
    pl = [i for i, st in enumerate(steps)
          if not st.get("continue-on-error") and "if" not in st
          and re.search(r"^\s*printf 'BASH_ENV=", code(st), re.M)
          and re.search(r'>>\s*"\$GITHUB_ENV"', code(st))
          and "SHELLOPTS=xtrace" in code(st) and "BASH_FUNC_smoke_fn" in code(st)
          and ".doppler.yaml" in code(st) and ".jq" in code(st)]
    if not pl or min(pl) > sm[0]:
        bad.append("job %s: no complete plant step (all 5 plants before fixture; plant=%r, fixture=%d)" % (name, pl, sm[0]))
    ctl = [st for st in steps[sm[0] + 1:] if st.get("shell") == "bash" and str(st.get("if", "")).strip() == "${{ !cancelled() }}" and not st.get("continue-on-error")]
    if not ctl:
        bad.append("job %s: no step after the fixture with shell: bash and if: ${{ !cancelled() }} (the positive control)" % name)
    elif [l.strip() for l in code(ctl[-1]).splitlines() if l.strip()][-1:] != ['exit "$bad"']:
        bad.append("job %s: the positive control does not end with exit \"$bad\" (it could not go red)" % name)
# (#13627 review) the smoke runs on every runner label a loader job uses, DERIVED from the workflows
# beside this one: a loader job on an image the smoke never ran would meet the hardened shell first at merge.
labels = set()
# The workflows directory comes from SMOKE_WF_DIR, never from argv[1]'s directory: static mutants hand p_s4 a
# copy under $WORK, where no workflow sits beside it and the label set would read empty (a vacuous red).
for wf in sorted(glob.glob(os.path.join(os.environ["SMOKE_WF_DIR"], "*.yml")) + glob.glob(os.path.join(os.environ["SMOKE_WF_DIR"], "*.yaml"))):
    try:
        wd = _yload(open(wf)) or {}
    except Exception:
        continue
    for _jn, j in (wd.get("jobs") or {}).items():
        if isinstance(j, dict) and any(isinstance(st, dict) and st.get("uses") in ("./.github/actions/infra-credentials", "./.github/actions/mint-infra-app-token")
                                       for st in (j.get("steps") or [])):
            labels.add(str(j.get("runs-on")))
for name, job in jobs.items():
    if job.get("runs-on") != "${{ matrix.os }}":
        bad.append("job %s: runs-on %r (want ${{ matrix.os }}, one leg per loader runner label)" % (name, job.get("runs-on")))
        continue
    legs = set(((job.get("strategy") or {}).get("matrix") or {}).get("os") or [])
    if not labels or not labels <= legs:
        bad.append("job %s: matrix.os %r lacks loader runner label(s) %r" % (name, sorted(legs), sorted(labels - legs)))
# (#13627 review + #13696) the smoke must run on every loader/mint/smoke edit, or a shell change merges unsmoked.
want = {
    ".github/actions/infra-credentials/**",
    ".github/actions/shell-launch-smoke/**",
    ".github/actions/mint-infra-app-token/**",
    ".github/workflows/shell-launch-smoke.yml",
}
paths = set(pr_on.get("paths") or [])
if not want <= paths:
    bad.append("on.pull_request.paths lacks %r (the smoke must run on every loader edit)" % sorted(want - paths))
print("; ".join(bad) if bad else "OK")
PY
}
p_l1() { # <action.yml> — the load body's first code lines clear TMOUT and LANGUAGE and pin LC_ALL=C
  python3 -I - "$1" <<'PY'
import sys, yaml
st = [s for s in yaml.safe_load(open(sys.argv[1]))["runs"]["steps"] if isinstance(s, dict) and s.get("id") == "load"]
code = [l.strip() for l in (st[0]["run"] if len(st) == 1 else "").splitlines() if l.strip() and not l.strip().startswith("#")]
want = ["set -euo pipefail", "unset TMOUT LANGUAGE", "export LC_ALL=C"]
print("OK" if code[:3] == want else "load body starts %r, want %r (#13627 review: TMOUT ends read loops; the locale steers case-folding)" % (code[:3], want))
PY
}
p_i1() { # <action.yml> — in the install body, `unset TAR_OPTIONS` is the line right before `tar xzf`
  python3 -I - "$1" <<'PY'
import re, sys, yaml
st = [s for s in yaml.safe_load(open(sys.argv[1]))["runs"]["steps"] if isinstance(s, dict) and "tar xzf" in str(s.get("run", ""))]
if len(st) != 1:
    print("%d run: steps hold tar xzf (want 1)" % len(st)); sys.exit(0)
ls = st[0]["run"].splitlines()
ti = [i for i, l in enumerate(ls) if re.match(r"\s*tar xzf ", l)]
if len(ti) != 1:
    print("%d tar xzf lines (want 1)" % len(ti)); sys.exit(0)
if ti[0] == 0 or ls[ti[0] - 1].strip() != "unset TAR_OPTIONS":
    print("the line before tar xzf is %r, not `unset TAR_OPTIONS` (GNU tar reads TAR_OPTIONS: --to-command= runs code after the sha256 check)"
          % (ls[ti[0] - 1].strip() if ti[0] else None))
else:
    print("OK")
PY
}

# ---- the rows under the SHIPPED shell ----
_s="$(p_s1 "$ACTION_YML")"
[[ "$_s" == OK ]] && pass "S.1: both run: steps declare exactly the ruled shell string" || fail_id S.1 "S.1: $_s"
_s="$(p_s2 "$ACTION_YML")"
[[ "$_s" == OK ]] && pass "S.2: no child shell in command position in either loader body" || fail_id S.2 "S.2: $_s"
if [[ -f "$SMOKE_YML" ]]; then
  _s="$(p_s3 "$ACTION_YML" "$SMOKE_YML")"
else
  _s="the smoke fixture $SMOKE_YML is missing"
fi
[[ "$_s" == OK ]] && pass "S.3: the shell-launch smoke fixture's shell: equals the loader's, byte for byte" || fail_id S.3 "S.3: $_s"
if [[ -f "$SMOKE_WF" ]]; then
  _s="$(p_s4 "$SMOKE_WF")"
else
  _s="the smoke workflow $SMOKE_WF is missing"
fi
[[ "$_s" == OK ]] && pass "S.4: shell-launch-smoke.yml is PR-only, secretless, plant -> one fixture -> plain-bash control" || fail_id S.4 "S.4: $_s"

# pred_call (#13627 review): every predicate dispatched BY NAME goes through here. It resets the
# verdict globals first (a predicate that sets neither must not inherit the last row's verdict)
# and refuses a name that is not a defined function (a renamed predicate is a HARNESS-BLIND
# failure, never "command not found" followed by the previous row's [ok]). Rows HX.dispatch*.
pred_call() { # <predicate> [args...]
  P_DEAD="" P_WHY=""
  declare -F "$1" >/dev/null || { P_DEAD="HARNESS-BLIND: predicate $1 is not a defined function"; return 1; }
  "$@"
}
e_row() { # <id> <predicate> <title> — two assertions: the run was live, and the vector stayed out
  local id="$1" pred="$2" title="$3"
  pred_call "$pred" || true
  if [[ -n "$P_DEAD" ]]; then fail_id "$id" "$id: $title -- NOT LIVE ($P_DEAD); a clean result would be vacuous"
  else pass "$id: $title -- live (rc 0, the source=tier_b notice, one exact mask line per fixture)"; fi
  if [[ -n "$P_WHY" ]]; then fail_id "$id" "LOADER-LEAK: $id: $title -- $P_WHY"
  elif [[ -z "$P_DEAD" ]]; then pass "$id: $title -- the vector stayed out"; fi
}
e_row E1 p_e1 "BASH_ENV canary"
e_row E2 p_e2 "ENV canary (REGRESSION-ONLY: bash 5.3 cannot be driven red here, it does not read ENV outside posix mode)"
e_row E3 p_e3 "SHELLOPTS=xtrace"
e_row E4 p_e4 "SHELLOPTS=xtrace BASH_XTRACEFD=3"
e_row E5 p_e5 "an exported BASH_FUNC_jq%% function"
e_row E6 p_e6 "SHELLOPTS=xtrace with a command substitution in PS4"
e_row H1 p_h1 "a jq library planted in the inherited HOME"
# E7 and E9 run synthesized probe bodies, so their liveness is the probe's own output.
pred_call p_e7 || true
if [[ -n "$P_DEAD" ]]; then fail_id E7 "E7: BASHOPTS=xpg_echo -- NOT LIVE ($P_DEAD)"
elif [[ -n "$P_WHY" ]]; then fail_id E7 "LOADER-LEAK: E7: $P_WHY"
else pass "E7: a planted BASHOPTS=xpg_echo leaves xpg_echo off (shopt -u xpg_echo)"; fi
pred_call p_e9 || true
if [[ -n "$P_DEAD" ]]; then fail_id E9 "E9: child environment -- NOT LIVE ($P_DEAD)"
elif [[ -n "$P_WHY" ]]; then fail_id E9 "LOADER-LEAK: E9: $P_WHY"
else pass "E9: none of the six startup names reaches a child's environment (the control does)"; fi
for _id in H2 H3 H3b H4 H5 H6 F1; do
  pred_call "p_${_id,,}" || true
  if [[ "$P_DEAD" == HARNESS-BLIND* ]]; then fail_id "$_id" "$_id: $P_DEAD"
  elif [[ -n "$P_DEAD$P_WHY" ]]; then fail_id "$_id" "LOADER-LEAK: $_id: ${P_DEAD:-$P_WHY}"
  else
    case "$_id" in
      H2)  pass "H2: DOPPLER_CONFIG_DIR in the step env is refused (doppler_cli_env_refused, exit 1, no Doppler call)" ;;
      H3)  pass "H3: an unusable RUNNER_TEMP is the named loader_home_unavailable refusal, before any Doppler call" ;;
      H3b) pass "H3b: an unset RUNNER_TEMP fails the step, naming RUNNER_TEMP, before any Doppler call" ;;
      H4)  pass "H4: a planted TMOUT does not cut the mask loops short (unset TMOUT)" ;;
      H5)  pass "H5: the private HOME is removed when the step exits" ;;
      H6)  pass "H6: the Tier-B download passes --no-fallback (no encrypted copy on disk)" ;;
      F1)  pass "F1: the failing Tier-B download's stderr went to a fresh RUNNER_TEMP/infra-privileged-err.XXXXXX, not the log, and the file is gone after the step" ;;
    esac
  fi
done
for _n in "${H_S1_NAMES[@]}"; do
  if pred_call p_h2b "$_n"; then pass "H2b: $_n in the step env is refused and named (doppler_cli_env_refused set=$_n, exit 1, no Doppler call)"
  elif [[ "$P_DEAD" == HARNESS-BLIND* ]]; then fail_id H2b "H2b: $_n -- $P_DEAD"
  else fail_id H2b "LOADER-LEAK: H2b: $_n -- ${P_DEAD:-$P_WHY}"; fi
done
for _n in "${H_13696_NAMES[@]}"; do
  if pred_call p_h2b "$_n"; then pass "H2c: $_n in the step env is refused and named (doppler_cli_env_refused set=$_n, exit 1, no Doppler call)"
  elif [[ "$P_DEAD" == HARNESS-BLIND* ]]; then fail_id H2c "H2c: $_n -- $P_DEAD"
  else fail_id H2c "LOADER-LEAK: H2c: $_n -- ${P_DEAD:-$P_WHY}"; fi
done
if pred_call p_h2_dtf_ok; then pass "H2d: exact-case DOPPLER_TOKEN_TF in step env is allowed (dual-loader compatibility)"
else fail_id H2d "H2d: ${P_DEAD:-$P_WHY}"; fi
if pred_call p_h5b; then pass "H5b: legacy arm allocates stderr via new_err_file under RUNNER_TEMP, removes it on normal/error exit, and fails closed on mktemp failure"
else fail_id H5b "H5b: ${P_DEAD:-$P_WHY}"; fi
_s="$(p_i1 "$ACTION_YML")"
[[ "$_s" == OK ]] && pass "I1: the install step unsets TAR_OPTIONS on the line before tar xzf" || fail_id I1 "I1: $_s"
# Guard 3 Must-PASS: a successful download leaves no stderr file behind (review round 3: every
# Doppler stderr file is a mktemp name the one EXIT trap removes), so nothing outlives the step.
e_run
if [[ -z "$P_DEAD" ]] && ! compgen -G "$LOADER_DIR/infra-privileged-*" >/dev/null && ! compgen -G "$LOADER_DIR/*download.err" >/dev/null; then
  pass "F2: a successful Tier-B download leaves no stderr file behind"
else
  fail_id F2 "F2: a successful Tier-B run left a stderr file in RUNNER_TEMP or was not live (${P_DEAD:-$(cd "$LOADER_DIR" && compgen -G '*err*' | paste -sd, -)})"
fi

# ---- harness self-tests (Guard 1/2 Must-RED/Must-PASS on the instrument itself) ----
_hx="$WORK/e13627/hx"; assert_fixture_dir "$WORK"; mkdir -p "$_hx"
_save_dir="$LOADER_DIR"; LOADER_DIR="$_hx"
: > "$_hx/stdout"; : > "$_hx/stderr"; printf 'HX-NEEDLE\n' > "$_hx/fd3"
leaked HX-NEEDLE && pass "HX.fd3: leaked() reads fd 3 (a needle only there is found)" \
  || fail_id HX.fd3 "HARNESS-BLIND: HX.fd3: leaked() does not read fd 3"
printf "+ echo '::add-mask::x' V=HX-NEEDLE\n" > "$_hx/stderr"; : > "$_hx/fd3"
leaked_outside_mask HX-NEEDLE && pass "HX.mask: a trace line that merely CONTAINS add-mask is still a leak" \
  || fail_id HX.mask "HARNESS-BLIND: HX.mask: the mask exemption is wider than the exact line"
printf '::add-mask::HX-NEEDLE\n' > "$_hx/stdout"; : > "$_hx/stderr"
leaked_outside_mask HX-NEEDLE && fail_id HX.mask "HARNESS-BLIND: HX.mask: the exact ::add-mask:: line itself is reported" \
  || pass "HX.mask: the exact ::add-mask::<value> line alone is not a leak"
rm -f "$_hx/fd3"
leaked HX-ABSENT && pass "HX.fd3: a missing stream fails CLOSED (reported as a leak)" \
  || fail_id HX.fd3 "HARNESS-BLIND: HX.fd3: a missing stream reads as clean"
# (#13627 review) HX.live: e_live's REJECT direction. A run with rc 0 but no source=tier_b notice,
# and one with the notice but a non-zero rc, must both read as not live.
_save_rc="$LOADER_RC"; LOADER_RC=0
: > "$_hx/stdout"
e_live
[[ -n "$P_DEAD" ]] && pass "HX.live: e_live reports a run with no source=tier_b notice as not live" \
  || fail_id HX.live "HARNESS-BLIND: HX.live: e_live accepted a run that printed no notice"
printf '::notice title=infra-privileged::source=tier_b hx\n' > "$_hx/stdout"
for _v in "${E_FIX[@]}"; do printf '::add-mask::%s\n' "$_v" >> "$_hx/stdout"; done
LOADER_RC=1; e_live
[[ -n "$P_DEAD" ]] && pass "HX.live-rc: e_live reports a non-zero rc as not live" \
  || fail_id HX.live "HARNESS-BLIND: HX.live-rc: e_live accepted rc=1"
LOADER_RC=0; e_live
[[ -z "$P_DEAD" ]] && pass "HX.live-ctl: e_live accepts rc 0 + the notice + one mask line per fixture (control)" \
  || fail_id HX.live "HARNESS-BLIND: HX.live-ctl: e_live rejected a live run ($P_DEAD)"
# (#13627 fix round) the third reject clause: rc 0 and the notice, but a fixture masked 0 or 2 times.
printf '::notice title=infra-privileged::source=tier_b hx\n' > "$_hx/stdout"
e_live
[[ -n "$P_DEAD" ]] && pass "HX.live-mask0: e_live reports a run that masked no fixture as not live" \
  || fail_id HX.live "HARNESS-BLIND: HX.live-mask0: e_live accepted a run with zero ::add-mask:: lines"
for _v in "${E_FIX[@]}"; do printf '::add-mask::%s\n' "$_v" >> "$_hx/stdout"; done
printf '::add-mask::%s\n' "${E_FIX[0]}" >> "$_hx/stdout"
e_live
[[ -n "$P_DEAD" ]] && pass "HX.live-mask2: e_live reports a fixture masked twice as not live" \
  || fail_id HX.live "HARNESS-BLIND: HX.live-mask2: e_live accepted a fixture masked twice"
LOADER_RC="$_save_rc"
# HX.dispatch: pred_call refuses an undefined predicate, and never lets a stale verdict through.
pred_call p_hx_no_such_predicate && fail_id HX.dispatch "HARNESS-BLIND: HX.dispatch: an undefined predicate returned 0" \
  || { [[ "$P_DEAD" == HARNESS-BLIND* ]] && pass "HX.dispatch: an undefined predicate is a HARNESS-BLIND verdict" \
         || fail_id HX.dispatch "HARNESS-BLIND: HX.dispatch: an undefined predicate left P_DEAD=[$P_DEAD]"; }
_hx_noop() { return 0; }
P_DEAD="stale" P_WHY="stale"; pred_call _hx_noop
[[ -z "$P_DEAD$P_WHY" ]] && pass "HX.dispatch-reset: pred_call clears the previous row's verdict" \
  || fail_id HX.dispatch "HARNESS-BLIND: HX.dispatch-reset: a stale verdict survived pred_call"
LOADER_DIR="$_save_dir"
LOADER_SHELL_OVERRIDE='HX-SHELL -x {0}' shell_argv /hx/script
[[ "${SHELL_ARGV[*]}" == "HX-SHELL -x /hx/script" ]] && pass "HX.override: shell_argv honours LOADER_SHELL_OVERRIDE and substitutes {0}" \
  || fail_id HX.override "HARNESS-BLIND: HX.override: shell_argv gave [${SHELL_ARGV[*]}]"

# ---- the mutant battery (a harness self-test: each mutant shell MUST be seen) ----
# Mutant 1 is the pre-fix shell; mutants 2 and 3 are DERIVED from RULED_SHELL, and each
# derivation must change its input.
M1_SHELL="$PREFIX_SHELL"
M2_SHELL="${RULED_SHELL/ -p / }"
M3_SHELL="$(printf '%s\n' "$RULED_SHELL" | sed -E 's#^/usr/bin/env( -u [A-Za-z_0-9]+)+ ##')"
battery_row() { # <id> <mutant shell> <predicate> <label>
  local id="$1" sh="$2" pred="$3" label="$4"
  if [[ "$sh" == "$RULED_SHELL" ]]; then fail_id "$id" "HARNESS-BLIND: $id: mutant anchor not found ($label)"; return 0; fi
  if LOADER_SHELL_OVERRIDE="$sh" pred_call "$pred"; then
    fail_id "$id" "HARNESS-BLIND: $id: $label stayed clean -- the row cannot see its vector"
  elif [[ -n "$P_DEAD" ]]; then
    fail_id "$id" "HARNESS-BLIND: $id: $label run was not live ($P_DEAD)"
  else
    pass "$id: $label is seen ($P_WHY)"
  fi
}
for _r in E1 E3 E4 E5 E6 E7; do battery_row "M1.$_r" "$M1_SHELL" "p_${_r,,}" "mutant 1 (the pre-fix shell) on $_r"; done
battery_row M2.E5 "$M2_SHELL" p_e5 "mutant 2 (the ruled string without -p) on E5"
battery_row M3.E9 "$M3_SHELL" p_e9 "mutant 3 (-p only, no env -u) on E9"
# Guard 1 mutation 5: drop ONE `-u NAME` (six runs). Under -p bash ignores an inherited
# BASH_ENV, SHELLOPTS and BASHOPTS by itself, so which rows go red is MEASURED, per name, and
# pinned here as a literal. E9 (the child's environment) is what the env -u half buys.
declare -A MUTANT5_RED=(
  [BASH_ENV]="E9"
  [SHELLOPTS]="E9"
  [BASH_XTRACEFD]="E9"
  [ENV]="E9"
  [BASHOPTS]="E9"
  [PS4]="E9"
)
for _nm in BASH_ENV SHELLOPTS BASH_XTRACEFD ENV BASHOPTS PS4; do
  _m5="${RULED_SHELL/ -u $_nm / }"
  if [[ "$_m5" == "$RULED_SHELL" ]]; then fail_id "M5.$_nm" "HARNESS-BLIND: M5.$_nm: mutant anchor not found"; continue; fi
  _got=""
  for _r in E1 E3 E4 E5 E6 E7 E9; do
    if ! LOADER_SHELL_OVERRIDE="$_m5" pred_call "p_${_r,,}"; then
      if [[ -n "$P_DEAD" ]]; then _got+="$_r(not-live) "; else _got+="$_r "; fi
    fi
  done
  _got="${_got% }"
  if [[ "$_got" == "${MUTANT5_RED[$_nm]}" ]]; then
    pass "M5.$_nm: dropping -u $_nm turns exactly [$_got] red (measured literal)"
  else
    fail_id "M5.$_nm" "HARNESS-BLIND: M5.$_nm: dropping -u $_nm turned [$_got] red; the measured literal is [${MUTANT5_RED[$_nm]}]"
  fi
done
# (#13696) New 9 -u vars only reach p_e9; verify dropping each one turns p_e9 RED.
for _nm in POSIXLY_CORRECT GLOBIGNORE CDPATH OPENSSL_CONF OPENSSL_MODULES GCONV_PATH LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT; do
  _m5="${RULED_SHELL/ -u $_nm / }"
  battery_row "M5.$_nm" "$_m5" p_e9 "mutant 5 (dropping -u $_nm) on E9"
done

# ---- (#13627, commit 2b) mutants of the REAL files. Each lands exactly once (anchor count),
# changes what it claims to change (cmp -s against the pristine copy), and must turn its NAMED
# row red. These need the fixed action to mutate, so they arrive with the fix.
mut_file() { # <src> <old> <new> <dst> [count] — replace <old> (exactly [count] times, default 1)
  python3 -I -c 'import sys
s = open(sys.argv[1]).read(); o, n, k = sys.argv[2], sys.argv[3], int(sys.argv[5])
if s.count(o) != k: sys.exit("anchor found %d times, want %d" % (s.count(o), k))
open(sys.argv[4], "w").write(s.replace(o, n))' "$1" "$2" "$3" "$4" "${5:-1}"
}
M_YML="$WORK/action.m13627.yml"
M_SH="$WORK/loader.m13627.sh"
body_mutant() { # <id> <old> <new> <predicate> [arg] — the predicate must see the mutant LOADER body
  local id="$1" old="$2" new="$3" pred="$4"; shift 4
  assert_fixture_dir "$WORK"
  if ! mut_file "$ACTION_YML" "$old" "$new" "$M_YML" 2>/dev/null; then fail_id "$id" "HARNESS-BLIND: $id: mutant anchor not found"; return 0; fi
  if ! extract_loader "$M_YML" "$M_SH" 2>/dev/null; then fail_id "$id" "HARNESS-BLIND: $id: the mutant could not be extracted"; return 0; fi
  if cmp -s "$M_SH" "$WORK/loader.sh"; then fail_id "$id" "HARNESS-BLIND: $id: the mutation did not reach the loader body"; return 0; fi
  if LOADER_SH="$M_SH" pred_call "$pred" "$@"; then fail_id "$id" "HARNESS-BLIND: $id: $pred stayed GREEN on the mutant"
  elif [[ -n "$P_DEAD" ]]; then fail_id "$id" "HARNESS-BLIND: $id: the mutant run was not live ($P_DEAD)"
  else pass "$id: caught by $pred ($P_WHY)"; fi
}
static_mutant() { # <id> <src> <old> <new> <count> <checker> [extra checker arg] — <checker> must not print OK
  local id="$1" src="$2" old="$3" new="$4" k="$5" chk="$6" out; shift 6
  assert_fixture_dir "$WORK"
  if ! mut_file "$src" "$old" "$new" "$M_YML" "$k" 2>/dev/null; then fail_id "$id" "HARNESS-BLIND: $id: mutant anchor not found"; return 0; fi
  if cmp -s "$src" "$M_YML"; then fail_id "$id" "HARNESS-BLIND: $id: the mutation did not land"; return 0; fi
  if [[ "$chk" != p_s3_smoke ]] && ! declare -F "$chk" >/dev/null; then fail_id "$id" "HARNESS-BLIND: $id: checker $chk is not a defined function"; return 0; fi
  if [[ "$chk" == p_s3_smoke ]]; then out="$(p_s3 "$ACTION_YML" "$M_YML")"; else out="$("$chk" "$M_YML" "$@")"; fi
  if [[ "$out" == OK ]]; then fail_id "$id" "HARNESS-BLIND: $id: $chk stayed OK on the mutant"
  else pass "$id: caught by $chk"; fi
}
parse_refuses() { # <action.yml> — prints OK when parse_loader_shell ACCEPTS (so a refusal reads as caught)
  if parse_loader_shell "$1" >/dev/null 2>&1; then echo OK; else echo refused; fi
}
install_refuses() { # <action.yml> — prints OK when extract_install ACCEPTS (or is not defined yet: fail closed)
  declare -F extract_install >/dev/null || { echo OK; return 0; }
  if extract_install "$1" "$WORK/install.m13627.sh" 2>/dev/null; then echo OK; else echo refused; fi
}
_ld_shell="      shell: $RULED_SHELL"

# Guard 2 body mutants.
# 2c. The plan's mutant deletes `export HOME`; that alone is NOT a mutant: HOME arrives in the
# environment, so the assignment is already exported (measured: H1 stays green). The HOME move
# itself is what H1 must see, so the mutant turns the assignment into a no-op.
body_mutant G2.2c 'HOME="$loader_home"' ': "$loader_home"' p_h1
# (#13696 review) Empty /proc/self/environ read must fail closed with reason=environ_empty;
# dropping the refusal gate (`if [[ -n "$set_names" ]]`) must be caught by p_h2.
assert_fixture_dir "$WORK"
mut_file "$ACTION_YML" 'done < /proc/self/environ' 'done < /dev/null' "$M_YML" 1
extract_loader "$M_YML" "$M_SH"
if cmp -s "$M_SH" "$WORK/loader.sh"; then
  fail_id G2.2d-empty "HARNESS-BLIND: G2.2d-empty: mutation did not reach loader body"
else
  LOADER_SH="$M_SH" e_run
  if [[ "$LOADER_RC" -eq 1 ]] && said "verdict=doppler_cli_env_refused reason=environ_empty" && [[ ! -s "$LOADER_DIR/calls" ]]; then
    pass "G2.2d-empty: empty /proc/self/environ read fails closed before any Doppler call"
  else
    fail_id G2.2d-empty "G2.2d-empty: empty /proc/self/environ did not fail closed (rc=$LOADER_RC)"
  fi
fi
body_mutant G2.2d 'if [[ -n "$set_names" ]]; then' 'if false; then' p_h2
body_mutant G2.2e.doppler-us 'DOPPLER_*|DOPPLER-*|' 'DOPPLER-*|' p_h2b "DOPPLER""_DEBUG"
body_mutant G2.2e.doppler-dash '|DOPPLER-*|' '|' p_h2b "DOPPLER""-API-HOST"
body_mutant G2.2e.https-proxy '|HTTPS_PROXY|' '|' p_h2b "HTTPS""_PROXY"
body_mutant G2.2e.http-proxy '|HTTP_PROXY|' '|' p_h2b "HTTP""_PROXY"
body_mutant G2.2e.all-proxy '|ALL_PROXY|' '|' p_h2b "ALL""_PROXY"
body_mutant G2.2e.ssl-file '|SSL_CERT_FILE|' '|' p_h2b "SSL_CERT""_FILE"
body_mutant G2.2e.ssl-dir '|SSL_CERT_DIR|' '|' p_h2b "SSL_CERT""_DIR"
body_mutant G2.2e.ld-star '|LD_*|' '|' p_h2b "LD""_DEBUG"
body_mutant G2.2e.godebug '|GODEBUG|' '|' p_h2b "GODE""BUG"
body_mutant G2.2e.sslkeylog '|SSLKEYLOGFILE|' '|' p_h2b "SSLKEY""LOGFILE"
body_mutant G2.2e.curl-ca '|CURL_CA_BUNDLE|' '|' p_h2b "CURL_CA""_BUNDLE"
body_mutant G2.2e.openssl-eng '|OPENSSL_ENGINES)' ')' p_h2b "OPENSSL""_ENGINES"
body_mutant G2.2e.dtf-allow 'DOPPLER_TOKEN_TF_OPT_IN|DOPPLER_TOKEN_TF)' 'DOPPLER_TOKEN_TF_OPT_IN)' p_h2_dtf_ok
# 2g. A bare assignment: under -e a failed mktemp exits before any verdict can print.
body_mutant G2.2g 'infra-credentials-home.XXXXXX")" \' 'infra-credentials-home.XXXXXX")"
        : \' p_h3
# (#13627 review) 2h-2j: the TMOUT clear, the HOME removal and --no-fallback.
body_mutant G2.2h 'unset TMOUT LANGUAGE' 'unset LANGUAGE' p_h4
body_mutant G2.2i "trap 'rm -rf -- \"\$loader_home\"; rm -f -- \"\${loader_tmp[@]}\"' EXIT" "trap 'rm -f -- \"\${loader_tmp[@]}\"' EXIT" p_h5
body_mutant G2.2j ' --no-fallback --format json -p soleur-infra-privileged' ' --format json -p soleur-infra-privileged' p_h6
# 2f. TAR_OPTIONS (static, install body): the unset deleted, or moved after tar xzf.
static_mutant G2.2f.deleted "$ACTION_YML" $'        unset TAR_OPTIONS\n' '' 1 p_i1
static_mutant G2.2f.moved "$ACTION_YML" $'        unset TAR_OPTIONS\n        tar xzf "$d/doppler.tar.gz" -C "$d" doppler\n' \
  $'        tar xzf "$d/doppler.tar.gz" -C "$d" doppler\n        unset TAR_OPTIONS\n' 1 p_i1

# Guard 3 mutants (F1).
body_mutant G3.1 $'-c prd \\\n          2>"$ERR_FILE")" || rc=$?' '-c prd)" || rc=$?' p_f1
body_mutant G3.2 $'          # ADR-168: a service token errors LOUDLY on a project/config mismatch, so an\n' \
  $'          cat "$ERR_FILE" >&2\n          # ADR-168: a service token errors LOUDLY on a project/config mismatch, so an\n' p_f1
body_mutant G3.3 $'-c prd \\\n          2>"$ERR_FILE")"' $'-c prd \\\n          2>/dev/null)"' p_f1
# (review round 3 ERRFILES) the pre-fix fixed name back, and the trap's stderr-file cleanup dropped.
body_mutant G3.f $'-c prd \\\n          2>"$ERR_FILE")"' $'-c prd \\\n          2>"${RUNNER_TEMP:-/tmp}/infra-privileged-download.err")"' p_f1
body_mutant G3.t "trap 'rm -rf -- \"\$loader_home\"; rm -f -- \"\${loader_tmp[@]}\"' EXIT" "trap 'rm -rf -- \"\$loader_home\"' EXIT" p_f1
body_mutant G3.legacy 'new_err_file legacy-hcloud-err legacy_read_failed soleur prd_terraform || exit 1' 'ERR_FILE="$(mktemp "${RUNNER_TEMP:-/tmp}/tmp.XXXXXX")"' p_h5b

# Guard 1 structural mutants.
static_mutant G1.1 "$ACTION_YML" $'      id: load\n'"$_ld_shell" $'      id: load\n      shell: bash' 1 p_s1
static_mutant G1.1-parse "$ACTION_YML" $'      id: load\n'"$_ld_shell" $'      id: load\n      shell: bash' 1 parse_refuses
static_mutant G1.2 "$ACTION_YML" $'    - name: Install Doppler CLI (pinned)\n'"$_ld_shell" $'    - name: Install Doppler CLI (pinned)\n      shell: bash' 1 p_s1
static_mutant G1.3 "$ACTION_YML" $'    - name: Install Doppler CLI (pinned)\n' \
  $'    - name: extra\n      shell: bash\n      run: "true"\n    - name: Install Doppler CLI (pinned)\n' 1 p_s1
static_mutant G1.3-ruled "$ACTION_YML" $'    - name: Install Doppler CLI (pinned)\n' \
  $'    - name: extra\n'"$_ld_shell"$'\n      run: "true"\n    - name: Install Doppler CLI (pinned)\n' 1 p_s1
static_mutant G1.4 "$ACTION_YML" "$_ld_shell" "      shell: ${RULED_SHELL/ -p / }" 2 p_s1
for _nm in "${E9_NAMES[@]}"; do
  static_mutant "G1.5.$_nm" "$ACTION_YML" "$_ld_shell" "      shell: ${RULED_SHELL/ -u $_nm / }" 2 p_s1
done
# 6. Own dispatch: the steps are matched by `run` key presence, so a step that loses it is
# counted out -- and fewer than 2 is a refusal, not a smaller check.
static_mutant G1.6 "$ACTION_YML" $'      run: |\n        set -euo pipefail\n        d="${RUNNER_TEMP:?}/doppler-cli"' \
  $'      runx: |\n        set -euo pipefail\n        d="${RUNNER_TEMP:?}/doppler-cli"' 1 parse_refuses
_ruled_head="${RULED_SHELL%???}"   # the ruled string minus its trailing {0}
[[ "$_ruled_head{0}" == "$RULED_SHELL" ]] || fail_id G1.6 "HARNESS-BLIND: G1.6: the ruled string does not end in {0}"
static_mutant G1.6-quote "$ACTION_YML" "$_ld_shell" "      shell: ${_ruled_head}'{0}'" 2 parse_refuses
static_mutant G1.6-last "$ACTION_YML" "$_ld_shell" "      shell: ${_ruled_head}{0} -x" 2 parse_refuses
static_mutant G1.7 "$SMOKE_YML" "      shell: $RULED_SHELL" "      shell: ${RULED_SHELL/ -u LD_AUDIT \/usr\/bin\/bash/ -u LD_AUDIT  \/usr\/bin\/bash}" 1 p_s3_smoke
# S.4 mutants: one per clause of the smoke workflow's shape, each against the real file.
_sf_uses="      - uses: ./.github/actions/shell-launch-smoke"
static_mutant S4.on "$SMOKE_WF" $'on:\n  pull_request:\n' $'on:\n  push:\n  pull_request:\n' 1 p_s4
static_mutant S4.permissions "$SMOKE_WF" $'\npermissions: {}\n' $'\npermissions:\n  contents: read\n' 1 p_s4
static_mutant S4.environment "$SMOKE_WF" $'    runs-on: ${{ matrix.os }}\n' $'    runs-on: ${{ matrix.os }}\n    environment: infra-privileged\n' 1 p_s4
static_mutant S4.secrets "$SMOKE_WF" $'    runs-on: ${{ matrix.os }}\n' $'    runs-on: ${{ matrix.os }}\n    env:\n      T: ${{ secrets.X }}\n' 1 p_s4
static_mutant S4.persist "$SMOKE_WF" 'persist-credentials: false' 'persist-credentials: true' 1 p_s4
static_mutant S4.fixture-twice "$SMOKE_WF" "$_sf_uses"$'\n' "$_sf_uses"$'\n'"$_sf_uses"$'\n' 1 p_s4
_sf_plant="$(python3 -I -c 'import sys
s = open(sys.argv[1]).read(); a = s.find("      - name: Plant BASH_ENV"); b = s.find(sys.argv[2] + "\n")
print(s[a:b] if 0 <= a < b else "", end="")' "$SMOKE_WF" "$_sf_uses")"
if [[ -z "$_sf_plant" ]]; then
  fail_id S.4 "HARNESS-BLIND: S4.order: the plant block was not found before the fixture step"
else
  static_mutant S4.order "$SMOKE_WF" "$_sf_plant"$'\n'"$_sf_uses" "$_sf_uses"$'\n'"$_sf_plant" 1 p_s4
fi
static_mutant S4.shell "$SMOKE_WF" $'        if: ${{ !cancelled() }}\n        shell: bash\n' $'        if: ${{ !cancelled() }}\n' 1 p_s4
static_mutant S4.if "$SMOKE_WF" $'        if: ${{ !cancelled() }}\n' '' 1 p_s4
# (#13627 review) the CLI pin parity, the paths filter, a plant only a comment carries, and a
# positive control that cannot go red.
static_mutant G1.8 "$SMOKE_YML" 'DOPPLER_CLI_VERSION: "3.75.3"' 'DOPPLER_CLI_VERSION: "3.75.2"' 1 p_s3_smoke
static_mutant G1.8-curl "$SMOKE_YML" 'curl -q --proto =https --proto-redir =https -sSL' 'curl -sSL' 1 p_s3_smoke
static_mutant S4.paths "$SMOKE_WF" $'      - ".github/actions/infra-credentials/**"\n' '' 1 p_s4
static_mutant S4.paths-mint "$SMOKE_WF" $'      - ".github/actions/mint-infra-app-token/**"\n' '' 1 p_s4
static_mutant S4.plant-comment "$SMOKE_WF" $'            printf \'BASH_ENV=%s\\n\' "$canary"\n' $'            # printf \'BASH_ENV=%s\\n\' "$canary"\n' 1 p_s4
static_mutant S4.control-exit "$SMOKE_WF" 'exit "$bad"' 'exit 0' 1 p_s4
static_mutant S4.runner-labels "$SMOKE_WF" 'os: [ubuntu-24.04, ubuntu-26.04, ubuntu-latest]' 'os: [ubuntu-24.04, ubuntu-latest]' 1 p_s4
_s="$(p_l1 "$ACTION_YML")"
[[ "$_s" == OK ]] && pass "L1: the load body first clears TMOUT and LANGUAGE and pins LC_ALL=C" || fail_id L1 "L1: $_s"
static_mutant L1.lc-all "$ACTION_YML" $'        export LC_ALL=C\n' '' 1 p_l1
static_mutant L1.language "$ACTION_YML" 'unset TMOUT LANGUAGE' 'unset TMOUT' 1 p_l1
_emit_line="        emit() { printf '%s=%s\\n' \"\$1\" \"\$2\" >> \"\$GITHUB_OUTPUT\"; }"
static_mutant G1.8-xargs "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        printf \'%s\\0\' a | xargs -0 printf \'%s\\n\'' 1 p_s2
static_mutant G1.8-bash "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        "$BASH" -c true' 1 p_s2
# (#13696 comment item 5) S.2 closed command allow-list wrapper, process-subst, trap & tar mutants
static_mutant S2.doppler-run "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        doppler run -- bash -c true' 1 p_s2
static_mutant S2.doppler-flag-run "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        doppler --no-check-version run -- bash -c true' 1 p_s2
static_mutant S2.timeout "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        timeout 1 bash -c true' 1 p_s2
static_mutant S2.nohup "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        nohup sh -c true' 1 p_s2
static_mutant S2.command "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        command bash -c true' 1 p_s2
static_mutant S2.awk-sys "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        awk '\''BEGIN{system("sh")}'\''' 1 p_s2
static_mutant S2.sed-e-flag "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        sed '\''s/a/b/e'\'' /dev/null' 1 p_s2
static_mutant S2.sed-dash-e "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        sed -e '\''s/a/b/e'\'' /dev/null' 1 p_s2
static_mutant S2.sed-dash-f "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        sed -f /tmp/x /dev/null' 1 p_s2
static_mutant S2.proc-subst "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        : < <(sh -c true)' 1 p_s2
static_mutant S2.trap-sh "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        trap '\''sh -c true'\'' EXIT' 1 p_s2
static_mutant S2.tar-exec "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        tar --to-command=sh -xf /dev/null' 1 p_s2
static_mutant S2.eval "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        eval true' 1 p_s2
static_mutant S2.exec "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        exec true' 1 p_s2
static_mutant S2.var-cmd "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        "$CMD" arg' 1 p_s2
static_mutant S2.path-cmd "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        /usr/bin/env true' 1 p_s2
# (#13696 review) Additional S.2 parser-hardening mutants
static_mutant S2.arith-subst "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        : $(( $(sh -c true) ))' 1 p_s2
static_mutant S2.sed-attached-e "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        sed -es/a/b/e /dev/null' 1 p_s2
static_mutant S2.sed-brace-e "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        sed '\''{e sh}'\'' /dev/null' 1 p_s2
static_mutant S2.sed-var "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        sed "$SED_SCRIPT" /dev/null' 1 p_s2
static_mutant S2.tar-short-I "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        tar -xIf sh /dev/null' 1 p_s2
static_mutant S2.tar-long-abbrev "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        tar --to-com=sh -xf /dev/null' 1 p_s2
static_mutant S2.fn-shadow "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        bash() { :; }; bash -c true' 1 p_s2
static_mutant S2.case-in-dq-subst "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        echo "$(case x in x) bash -c true ;; esac)"' 1 p_s2
static_mutant S2.builtin-subscript "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        read '\''a[$(bash -c true)]'\'' <<< 1' 1 p_s2
s2_mutant() { # <id> <injected-line> <expected-cause-substring> — asserts p_s2 fails with the named cause (no masking)
  local id="$1" inj="$2" want="$3" out
  assert_fixture_dir "$WORK"
  if ! mut_file "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n'"$inj" "$M_YML" 1 2>/dev/null; then fail_id "$id" "HARNESS-BLIND: $id: mutant anchor not found"; return 0; fi
  if cmp -s "$ACTION_YML" "$M_YML"; then fail_id "$id" "HARNESS-BLIND: $id: the mutation did not land"; return 0; fi
  out="$(p_s2 "$M_YML")"
  if [[ "$out" == OK ]]; then fail_id "$id" "HARNESS-BLIND: $id: p_s2 stayed OK on the mutant"
  elif [[ "$out" != *"$want"* ]]; then fail_id "$id" "HARNESS-BLIND: $id: p_s2 failed with wrong cause (want [$want], got [$out])"
  else pass "$id: caught by p_s2 ($want)"; fi
}
static_mutant S2.heredoc "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        : <'"<true"$'\n        true' 1 p_s2
static_mutant S2.fd-heredoc "$ACTION_YML" "$_emit_line" "$_emit_line"$'\n        : 0<'"<true"$'\n        true' 1 p_s2
s2_mutant S2.sed-long-opt $'        sed --line-length 80 \x27e sh\x27 /dev/null' "cause=sed_forbidden_flag"
s2_mutant S2.sed-bracket-delim $'        sed \x27s/[/]/ sh /e\x27 /dev/null' "cause=sed_exec_flag"
s2_mutant S2.export-forbidden-env '        export TAR_OPTIONS=--to-command=sh' "cause=forbidden_env_prefix"
s2_mutant S2.arith-sq-subst $'        : $(( \x27$(sh -c true)\x27 ))' "cause=cmd_not_allowlisted token=sh"
s2_mutant S2.trap-dq-sq-var $'        trap "rm -rf \x27$EVIL\x27" EXIT' "cause=trap_dynamic"
s2_mutant S2.openssl-engine '        openssl engine -t dynamic' "cause=openssl_subcmd"
s2_mutant S2.ansic-quote $'        export $\x27TAR_OPTIONS\x27=--to-command=sh' "cause=ansi_c_quote_forbidden"
s2_mutant S2.arith-cmd-sq $'        (( \x27$(bash -c true)\x27 )) || true' "cause=arith_construct_forbidden"
s2_mutant S2.array-lit-sub $'        a=( [\x27$(bash -c true)\x27]=1 )' "cause=builtin_arith_subst"
s2_mutant S2.sed-l-flag $'        sed -l 80 \x27e sh\x27 /dev/null' "cause=sed_forbidden_flag"
s2_mutant S2.sed-posix-cc $'        sed \x27s/[[:alpha:]/]/ sh /e\x27 /dev/null' "cause=sed_exec_flag"
s2_mutant S2.nested-dq-subst-case $'        echo "$(: "$(case x in # "\n        *) bash -c true; : \x27"\x27 ;; esac)")" \x27\x27' "cause=cmd_not_allowlisted token=bash"
s2_mutant S2.ansic-in-param $'        echo "${x:-$\x27\\x24\\x28bash -c true\\x29\x27}"' "cause=ansi_c_quote_forbidden"
s2_mutant S2.ansic-in-arith $'        : $(( $\x27\\x24\\x28bash -c true\\x29\x27 )) || true' "cause=ansi_c_quote_forbidden"
s2_mutant S2.arith-nested-paren $'        (( (1 + (2)) && true + \x27$(bash -c true)\x27 )) || true' "cause=arith_construct_forbidden token=("
s2_mutant S2.for-c-style $'        for (( \x27$(bash -c true)\x27; ; true )); do break; done || true' "cause=c_style_for_forbidden"
s2_mutant S2.param-nested-dq $'        echo "${x:-"\x27"}" ; bash -c true # \x27' "cause=param_exp_quote_or_subst_forbidden"
s2_mutant S2.subst-param-nested-dq $'        echo "$(: "${x:-")"}" && bash -c true)"' "cause=cmd_not_allowlisted token=bash"
s2_mutant S2.sed-addr-flag-I $'        sed \x27/a/I e sh\x27 /dev/null' "cause=sed_exec_flag"
s2_mutant S2.sed-y-delim $'        sed \x27y;a;/;; e sh\x27 /dev/null' "cause=sed_exec_flag"
s2_mutant S2.arith-subshell-backtrack '        ((sh -c true) && true)' "cause=arith_construct_forbidden"
s2_mutant S2.dollar-arith-subshell '        out=$((sh -c "id") && true)' "cause=arith_construct_forbidden"
s2_mutant S2.arith-param-paren $'        : $(( ${x:-"(("} ))\n        bash -c true # ))' "cause=param_exp_quote_or_subst_forbidden"
s2_mutant S2.locale-quote-export '        export $"TAR_OPTIONS"=--to-command=sh' "cause=locale_quote_forbidden"
s2_mutant S2.locale-quote-tar '        tar $"--to-command=sh" -xf /dev/null' "cause=locale_quote_forbidden"
# S.2 vacuity check (empty run bodies must fail) + non-canonical must-PASS check
assert_fixture_dir "$WORK"
python3 -I - "$ACTION_YML" "$WORK/s2-empty.yml" "$WORK/s2-mustpass.yml" "$_emit_line" <<'PY'
import sys, yaml
doc_e = yaml.safe_load(open(sys.argv[1]))
for s in doc_e["runs"]["steps"]:
    if isinstance(s, dict) and "run" in s:
        s["run"] = "true\n"
open(sys.argv[2], "w").write(yaml.safe_dump(doc_e))
raw = open(sys.argv[1]).read()
needle = sys.argv[4]
assert raw.count(needle) == 1
open(sys.argv[3], "w").write(raw.replace(needle, needle + '\n        rm -f -- "$ERR_FILE"\n        doppler secrets get FOO --plain -p soleur -c prd', 1))
PY
[[ "$(p_s2 "$WORK/s2-empty.yml")" != OK ]] && pass "S2.vacuity: empty run bodies fail S.2 minimum command floor" || fail_id S.2 "HARNESS-BLIND: S2.vacuity stayed OK"
[[ "$(p_s2 "$WORK/s2-mustpass.yml")" == OK ]] && pass "S2.mustpass: allow-listed rm + doppler secrets get pass S.2" || fail_id S.2 "S2.mustpass failed: $(p_s2 "$WORK/s2-mustpass.yml")"

# ---- (#13696 comment item 6) S3.exec.*: local behavioral execution of shell-launch-smoke/action.yml ----
# Self-contained cp-based curl stub (asserts leading -q --proto =https --proto-redir =https) +
# fixture tarball packing `#!<bash> -p` stub doppler + REAL jq with planted $HOME/.jq and ~/.doppler/.doppler.yaml.
_s3d="$WORK/s3exec"
assert_fixture_dir "$WORK"
mkdir -p "$_s3d/bin" "$_s3d/pkg" "$_s3d/home/.doppler"
printf '#!%s -p\n' "$_stub_bash" > "$_s3d/pkg/doppler"
cat >> "$_s3d/pkg/doppler" <<'S3DOP'
case "$*" in
  "secrets download --no-file --no-fallback")
    printf '%s\n' "${S3_AUTH_ERR:-Doppler Error: you must provide a token}" >&2
    exit "${S3_AUTH_RC:-1}"
    ;;
  "configure get api-host --plain")
    if [[ -n "${S3_API_HOST:-}" ]]; then
      printf '%s\n' "$S3_API_HOST"
    elif [[ -f "${HOME:-}/.doppler/.doppler.yaml" ]]; then
      sed -n 's/^[[:space:]]*api-host:[[:space:]]*//p' "${HOME}/.doppler/.doppler.yaml" | head -n 1
    else
      printf '%s\n' "https://api.doppler.com"
    fi
    exit 0
    ;;
esac
echo "s3-doppler-miss: $*" >&2; exit 64
S3DOP
chmod +x "$_s3d/pkg/doppler"
tar czf "$_s3d/doppler.tar.gz" -C "$_s3d/pkg" doppler
S3_TAR_SHA="$(sha256sum "$_s3d/doppler.tar.gz" | cut -d' ' -f1)"
printf '#!%s -p\n' "$_stub_bash" > "$_s3d/bin/curl"
cat >> "$_s3d/bin/curl" <<'S3CURL'
# Assert raw leading `-q --proto =https --proto-redir =https`, then copy fixture tarball to `-o <dst>`.
if [[ "${1:-}" != "-q" || "${2:-}" != "--proto" || "${3:-}" != "=https" || "${4:-}" != "--proto-redir" || "${5:-}" != "=https" ]]; then
  echo "s3-curl-flags-missing: $*" >&2; exit 64
fi
dst=""
while (( $# > 0 )); do
  if [[ "$1" == "-o" ]]; then dst="${2:-}"; shift 2; continue; fi
  shift
done
[[ -n "$dst" ]] || { echo "s3-curl-no-output" >&2; exit 64; }
cp "${S3_TAR:?}" "$dst"
S3CURL
chmod +x "$_s3d/bin/curl"
printf 'def keys: "PLANTED";\n' > "$_s3d/home/.jq"
printf 'scoped:\n    /:\n        api-host: https://127.0.0.1:9\n' > "$_s3d/home/.doppler/.doppler.yaml"
extract_smoke_body() { # <smoke.yml> <out.sh>
  python3 -I - "$1" "$2" <<'PY'
import sys, yaml
steps = [s for s in yaml.safe_load(open(sys.argv[1]))["runs"]["steps"] if isinstance(s, dict) and "run" in s]
assert len(steps) == 1
open(sys.argv[2], "w").write(steps[0]["run"])
PY
}
S3_RUN_SH="$_s3d/smoke.sh"
extract_smoke_body "$SMOKE_YML" "$S3_RUN_SH"
run_s3_smoke() { # <label> <script> <shell-str> [extra env...]
  local lbl="$1" sc="$2" shs="$3"; shift 3
  local rt="$_s3d/rt-$lbl"
  assert_fixture_dir "$WORK"
  rm -rf "$rt"; mkdir -p "$rt"
  [[ "${S3_FIRE_CANARY:-0}" != 1 ]] || : > "$rt/shell-launch-smoke-canary.fired"
  LOADER_SHELL_OVERRIDE="$shs" shell_argv "$sc"
  S3_RC=0
  env -i \
    PATH="$_s3d/bin:$(dirname "$REAL_JQ"):/usr/bin:/bin" \
    HOME="$_s3d/home" \
    RUNNER_TEMP="$rt" \
    DOPPLER_CLI_VERSION="0.0.0-s3" \
    DOPPLER_CLI_SHA256="$S3_TAR_SHA" \
    S3_TAR="$_s3d/doppler.tar.gz" \
    "$@" \
    "${SHELL_ARGV[@]}" > "$_s3d/$lbl.out" 2>&1 || S3_RC=$?
  S3_OUT="$(cat "$_s3d/$lbl.out")"
}
# Clean run under RULED_SHELL with planted BASH_ENV/SHELLOPTS/BASH_FUNC/HOME/.jq/HOME/.doppler
_s3_can="$_s3d/can.sh"; printf ': > "%s/shell-launch-smoke-canary.fired"\n' "$_s3d/rt-clean" > "$_s3_can"
run_s3_smoke clean "$S3_RUN_SH" "$RULED_SHELL" \
  "BASH_ENV=$_s3_can" "SHELLOPTS=xtrace" 'BASH_FUNC_smoke_fn%%=() { echo SMOKE-FN; }'
if [[ "$S3_RC" -eq 0 && "$S3_OUT" == *"SHELL_LAUNCH_SMOKE_OK"* && -s "$_s3d/rt-clean/shell-launch-smoke-cli.path" ]]; then
  pass "S3.exec.clean: smoke body passes under RULED_SHELL with planted BASH_ENV/SHELLOPTS/BASH_FUNC/HOME/.jq/.doppler and records CLI path"
else
  fail_id S.3 "S3.exec.clean failed (rc=$S3_RC): $S3_OUT"
fi
# Failure arms (each must exit non-zero with its named error)
_s3_can_live="$_s3d/can-live.sh"; printf ': > "%s/shell-launch-smoke-canary.fired"\n' "$_s3d/rt-canary" > "$_s3_can_live"
run_s3_smoke canary "$S3_RUN_SH" "$PREFIX_SHELL" "BASH_ENV=$_s3_can_live"
[[ "$S3_RC" -ne 0 && "$S3_OUT" == *"the planted BASH_ENV canary ran"* ]] \
  && pass "S3.exec.canary: live BASH_ENV canary under PREFIX_SHELL fires and fails smoke body" \
  || fail_id S.3 "S3.exec.canary expected non-zero (rc=$S3_RC): $S3_OUT"
run_s3_smoke xtrace "$S3_RUN_SH" "$PREFIX_SHELL" "SHELLOPTS=xtrace"
[[ "$S3_RC" -ne 0 && "$S3_OUT" == *"xtrace is on"* ]] \
  && pass "S3.exec.xtrace: SHELLOPTS=xtrace under PREFIX_SHELL fails smoke body" \
  || fail_id S.3 "S3.exec.xtrace expected non-zero (rc=$S3_RC): $S3_OUT"
run_s3_smoke smokefn "$S3_RUN_SH" "$PREFIX_SHELL" 'BASH_FUNC_smoke_fn%%=() { echo SMOKE-FN; }'
[[ "$S3_RC" -ne 0 && "$S3_OUT" == *"smoke_fn was imported"* ]] \
  && pass "S3.exec.smokefn: BASH_FUNC_smoke_fn%% under PREFIX_SHELL fails smoke body" \
  || fail_id S.3 "S3.exec.smokefn expected non-zero (rc=$S3_RC): $S3_OUT"
run_s3_smoke apihost "$S3_RUN_SH" "$RULED_SHELL" "S3_API_HOST=https://127.0.0.1:9"
[[ "$S3_RC" -ne 0 && "$S3_OUT" == *"not the default"* ]] \
  && pass "S3.exec.apihost: non-default api-host fails smoke body" \
  || fail_id S.3 "S3.exec.apihost expected non-zero (rc=$S3_RC): $S3_OUT"
run_s3_smoke autherr "$S3_RUN_SH" "$RULED_SHELL" "S3_AUTH_ERR=unexpected-error"
[[ "$S3_RC" -ne 0 && "$S3_OUT" == *"did not fail on auth"* ]] \
  && pass "S3.exec.autherr: token-less download without auth message fails smoke body" \
  || fail_id S.3 "S3.exec.autherr expected non-zero (rc=$S3_RC): $S3_OUT"
run_s3_smoke authrc0 "$S3_RUN_SH" "$RULED_SHELL" "S3_AUTH_RC=0"
[[ "$S3_RC" -ne 0 && "$S3_OUT" == *"did not fail on auth"* ]] \
  && pass "S3.exec.authrc0: token-less download exiting 0 fails smoke body" \
  || fail_id S.3 "S3.exec.authrc0 expected non-zero (rc=$S3_RC): $S3_OUT"
# Poisoned jq output using REAL jq (no jq stub): removing HOME move lets real jq read planted $HOME/.jq
# (override S3_API_HOST so check 6 passes and execution reaches check 7 real jq).
_s3_home_blk='HOME="$(mktemp -d "${RUNNER_TEMP:?}/infra-credentials-home.XXXXXX")" \
  || { echo "::error title=shell-launch-smoke::verdict=loader_home_unavailable"; exit 1; }
export HOME'
_s3_jq_blk='if [[ "$keys" != '\''["a"]'\'' ]]; then
  echo "::error title=shell-launch-smoke::jq under the moved HOME answered ${keys}, not [\"a\"]"
  exit 1
fi'
assert_fixture_dir "$WORK"
mut_file "$S3_RUN_SH" "$_s3_home_blk" "" "$_s3d/no-home.sh" 1
run_s3_smoke jqbad "$_s3d/no-home.sh" "$RULED_SHELL" "S3_API_HOST=https://api.doppler.com"
[[ "$S3_RC" -ne 0 && "$S3_OUT" == *'not ["a"]'* ]] \
  && pass "S3.exec.jqbad: planted HOME/.jq with real jq fails smoke body when HOME move is removed" \
  || fail_id S.3 "S3.exec.jqbad expected non-zero (rc=$S3_RC): $S3_OUT"
# 8 per-check behavioral deletion mutants + comment-only mutant driven directly through S3.exec
s3_del_mut() { # <id> <old-snippet> <new-snippet> <probe-fn-name>
  local mid="$1" old="$2" new="$3" probe="$4" msh="$_s3d/mut-$1.sh"
  assert_fixture_dir "$WORK"
  if ! mut_file "$S3_RUN_SH" "$old" "$new" "$msh" 1 2>/dev/null; then
    fail_id S.3 "HARNESS-BLIND: S3.mut.$mid: anchor not found"; return 0
  fi
  if "$probe" "$msh"; then pass "S3.mut.$mid: deleting check is caught behaviorally"
  else fail_id S.3 "HARNESS-BLIND: S3.mut.$mid: deleted check was NOT caught (rc=$S3_RC)"; fi
}
_s3_p_canary()   { S3_FIRE_CANARY=1 run_s3_smoke m-can "$1" "$RULED_SHELL"; S3_FIRE_CANARY=0; [[ "$S3_RC" -eq 0 ]]; }
_s3_p_xtrace()   { run_s3_smoke m-xt "$1" "$PREFIX_SHELL" "SHELLOPTS=xtrace"; [[ "$S3_RC" -eq 0 ]]; }
_s3_p_smokefn()  { run_s3_smoke m-fn "$1" "$PREFIX_SHELL" 'BASH_FUNC_smoke_fn%%=() { echo SMOKE-FN; }'; [[ "$S3_RC" -eq 0 ]]; }
_s3_p_home()     { run_s3_smoke m-hm "$1" "$RULED_SHELL"; [[ "$S3_RC" -ne 0 && "$S3_OUT" == *"not the default"* ]]; }
_s3_p_auth()     { run_s3_smoke m-au "$1" "$RULED_SHELL" "S3_AUTH_ERR=unexpected-error"; [[ "$S3_RC" -eq 0 ]]; }
_s3_p_apihost()  { run_s3_smoke m-ap "$1" "$RULED_SHELL" "S3_API_HOST=https://127.0.0.1:9"; [[ "$S3_RC" -eq 0 ]]; }
_s3_p_jq()       { local m2="$_s3d/mut-7-jq-nohome.sh"; mut_file "$1" "$_s3_home_blk" "" "$m2" 1; run_s3_smoke m-jq "$m2" "$RULED_SHELL" "S3_API_HOST=https://api.doppler.com"; [[ "$S3_RC" -eq 0 ]]; }
_s3_p_sentinel() { run_s3_smoke m-sn "$1" "$RULED_SHELL"; [[ "$S3_OUT" != *"SHELL_LAUNCH_SMOKE_OK"* ]]; }
s3_del_mut 1-canary $'if [[ -e "${RUNNER_TEMP:?}/shell-launch-smoke-canary.fired" ]]; then\n  echo "::error title=shell-launch-smoke::the planted BASH_ENV canary ran under the hardened shell"\n  exit 1\nfi' '' _s3_p_canary
s3_del_mut 1b-canary-comment $'if [[ -e "${RUNNER_TEMP:?}/shell-launch-smoke-canary.fired" ]]; then\n  echo "::error title=shell-launch-smoke::the planted BASH_ENV canary ran under the hardened shell"\n  exit 1\nfi' $'# if [[ -e "${RUNNER_TEMP:?}/shell-launch-smoke-canary.fired" ]]; then\n#   echo "::error title=shell-launch-smoke::the planted BASH_ENV canary ran under the hardened shell"\n#   exit 1\n# fi' _s3_p_canary
s3_del_mut 2-xtrace $'if [[ "$-" == *x* ]]; then\n  echo "::error title=shell-launch-smoke::xtrace is on: the planted SHELLOPTS reached the hardened shell"\n  exit 1\nfi' '' _s3_p_xtrace
s3_del_mut 3-smokefn $'if [[ "$(type -t smoke_fn || true)" == "function" ]]; then\n  echo "::error title=shell-launch-smoke::the exported function smoke_fn was imported by the hardened shell"\n  exit 1\nfi' '' _s3_p_smokefn
s3_del_mut 4-home-move "$_s3_home_blk" '' _s3_p_home
s3_del_mut 5-auth $'if [[ "$rc" -eq 0 || "$err" != *"you must provide a token"* ]]; then\n  echo "::error title=shell-launch-smoke::a token-less download under the moved HOME did not fail on auth (rc=${rc}): ${err}"\n  exit 1\nfi' '' _s3_p_auth
s3_del_mut 6-apihost $'if [[ -n "$host" && "$host" != "https://api.doppler.com" ]]; then\n  echo "::error title=shell-launch-smoke::the CLI api-host under the moved HOME is ${host}, not the default"\n  exit 1\nfi' '' _s3_p_apihost
s3_del_mut 7-jq "$_s3_jq_blk" '' _s3_p_jq
s3_del_mut 8-sentinel "printf 'SHELL_LAUNCH_%s_OK\n' SMOKE" ':' _s3_p_sentinel

# ROWS D1-D5 (Ref #12742, Ref #12440) — the Doppler CLI download survives one HTTP 618 and installs
# only bytes that match the pin. The step body is extracted from the real action and EXECUTED with
# the real curl and the step's own flags; the `curl` stub only swaps the one GitHub URL for a local
# server that answers a scripted status list.
#
# (#13627) The install step's shell must be EXACTLY the ruled string (D4), and the rows execute
# the body under it (shell_argv). A refused extraction is a NAMED failure that skips only D1-D5:
# an `exit 2` here would end the suite before the rows below it, so the failing-test commit's
# RED set could not be observed.
extract_install() { # <action.yml> <out.sh> — refuses a step that could skip, mask or re-shell the pin check
  python3 - "$1" "$2" "$RULED_SHELL" <<'PY'
import sys, yaml
hits = [s for s in yaml.safe_load(open(sys.argv[1]))["runs"]["steps"]
        if s.get("name") == "Install Doppler CLI (pinned)"]
if len(hits) != 1:
    print("EXTRACTION FOUND %d INSTALL STEPS (expected 1)" % len(hits), file=sys.stderr)
    sys.exit(3)
if set(hits[0]) != {"name", "shell", "env", "run"} or hits[0]["shell"] != sys.argv[3]:
    print("INSTALL STEP KEYS ARE %s, shell %r (expected name/shell/env/run, and the ruled shell %r;"
          " see the #13627 comment above the install step in action.yml)"
          % (sorted(hits[0]), hits[0].get("shell"), sys.argv[3]), file=sys.stderr)
    sys.exit(3)
open(sys.argv[2], "w").write(hits[0]["run"])
PY
}
rc=0
extract_install "$ACTION_YML" "$WORK/install.sh" 2> "$WORK/extract-install.err" || rc=$?
if [[ "$rc" -ne 0 ]]; then
  fail_id extract_install "extract_install: install-step shell is not the ruled string (rc=$rc: $(tr '\n' ' ' < "$WORK/extract-install.err")) — rows D1-D5 skipped"
else
assert_fixture_dir "$WORK"
mkdir -p "$WORK/dl/bin" "$WORK/dl/good" "$WORK/dl/other" "$WORK/dl/home"
printf '#!/bin/sh\necho fixture-doppler\n' > "$WORK/dl/good/doppler"
printf '#!/bin/sh\necho other-doppler\n' > "$WORK/dl/other/doppler"
tar czf "$WORK/dl/good.tar.gz" -C "$WORK/dl/good" doppler
tar czf "$WORK/dl/other.tar.gz" -C "$WORK/dl/other" doppler
GOOD_SHA="$(sha256sum "$WORK/dl/good.tar.gz" | cut -d' ' -f1)"
REAL_CURL="$(command -v curl)"
cat > "$WORK/dl/server.py" <<'PY'
import http.server, os, signal, sys
d = sys.argv[1]
signal.alarm(600)  # a SIGKILLed suite runs no trap; do not outlive it
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open(d + "/requests", "a") as f:
            f.write(self.path + "\n")
        n = sum(1 for _ in open(d + "/requests"))
        plan = open(d + "/plan").read().split()
        step = plan[min(n, len(plan)) - 1].split(":")
        code = int(step[0])
        body = open(d + "/" + step[1], "rb").read() if code == 200 else b"" if code == 304 else b"refused"
        self.send_response(code, "scripted")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a):
        pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
with open(d + "/port.tmp", "w") as f:
    f.write(str(s.server_address[1]))
os.rename(d + "/port.tmp", d + "/port")
s.serve_forever()
PY
python3 "$WORK/dl/server.py" "$WORK/dl" >/dev/null 2>&1 &
DL_PID=$!
for _ in $(seq 1 100); do [[ -s "$WORK/dl/port" ]] && break; sleep 0.1; done
[[ -s "$WORK/dl/port" ]] || { printf 'LOCAL DOWNLOAD SERVER DID NOT START — rows D1-D5 would be void.\n' >&2; exit 2; }
cat > "$WORK/dl/bin/curl" <<'STUB'
#!/usr/bin/env bash
# Record the raw argv as the step wrote it, then translate --proto/--proto-redir =https -> =http
# for the local HTTP fixture server and run the real curl.
printf '%s\n' "$@" | tr '\n' ' ' >> "${DL_DIR:?}/argv"; echo >> "$DL_DIR/argv"
out=()
prev=""
for a in "$@"; do
  if [[ ( "$prev" == "--proto" || "$prev" == "--proto-redir" ) && "$a" == "=https" ]]; then
    out+=("=http")
  else
    case "$a" in
      "${DL_URL:?}") out+=("http://127.0.0.1:${DL_PORT:?}/doppler.tar.gz") ;;
      *://*) echo "STUB-REFUSED url: $a" >&2; exit 64 ;;
      *) out+=("$a") ;;
    esac
  fi
  prev="$a"
done
# shellcheck disable=SC2086  # DL_EXTRA is a flag and its value
exec "${REAL_CURL:?}" "${out[@]}" ${DL_EXTRA:-}
STUB
chmod +x "$WORK/dl/bin/curl"
DL_VER=0.0.0-fixture   # not the real pin, so a version typed into the URL cannot match it
DL_URL="https://github.com/DopplerHQ/cli/releases/download/${DL_VER}/doppler_${DL_VER}_linux_amd64.tar.gz"
# run_install <plan> [extra curl flags] — sets DL_RC, DL_REQS, DL_GHPATH, DL_OUT, DL_BIN
run_install() {
  assert_fixture_dir "$WORK"
  rm -rf "$WORK/dl/tmp"
  mkdir -p "$WORK/dl/tmp"
  printf '%s\n' "$1" > "$WORK/dl/plan"
  : > "$WORK/dl/requests"; : > "$WORK/dl/argv"; : > "$WORK/dl/ghpath"
  DL_RC=0
  shell_argv "$WORK/install.sh"
  env -u CURL_HOME -u XDG_CONFIG_HOME LC_ALL=C PATH="$WORK/dl/bin:$PATH" HOME="$WORK/dl/home" NO_PROXY=127.0.0.1 no_proxy=127.0.0.1 \
    DL_DIR="$WORK/dl" DL_URL="$DL_URL" DL_PORT="$(cat "$WORK/dl/port")" DL_EXTRA="${2:-}" \
    REAL_CURL="$REAL_CURL" RUNNER_TEMP="$WORK/dl/tmp" GITHUB_PATH="$WORK/dl/ghpath" \
    DOPPLER_CLI_VERSION="$DL_VER" DOPPLER_CLI_SHA256="$GOOD_SHA" \
    timeout -k 5 120 "${SHELL_ARGV[@]}" > "$WORK/dl/out" 2>&1 || DL_RC=$?
  DL_REQS="$(wc -l < "$WORK/dl/requests" | tr -d ' ')"
  DL_GHPATH="$(cat "$WORK/dl/ghpath")"
  DL_OUT="$(cat "$WORK/dl/out")"
  DL_BIN="$(cat "$WORK/dl/tmp/doppler-cli/doppler" 2>/dev/null || echo '<absent>')"
}
# dl_failed: the step failed by itself (124/137 would be this suite's own timeout)
dl_failed() { [[ "$DL_RC" -ne 0 && "$DL_RC" -ne 124 && "$DL_RC" -ne 137 ]]; }
DL_ARGV_WANT="$(printf '%s\n' -q --proto =https --proto-redir =https -sSL --fail --retry 5 --retry-all-errors --connect-timeout 10 --max-time 60 \
  --retry-max-time 180 -o "$WORK/dl/tmp/doppler-cli/doppler.tar.gz" "$DL_URL" | tr '\n' ' ')"

run_install "618 200:good.tar.gz"
if [[ "$DL_RC" -eq 0 ]]; then pass "D1: one 618 then 200 — the step succeeds"
else fail "D1: one 618 then 200 — the step failed rc=$DL_RC: $(tail -2 "$WORK/dl/out" | tr '\n' ' ')"; fi
if [[ "$DL_REQS" == "2" ]]; then pass "D1: exactly 2 requests"; else fail "D1: $DL_REQS requests (expected 2)"; fi
if [[ "$DL_BIN" == "$(cat "$WORK/dl/good/doppler")" ]]; then pass "D1: the pinned binary is extracted"
else fail "D1: binary is [$DL_BIN]"; fi
if [[ "$DL_GHPATH" == "$WORK/dl/tmp/doppler-cli" ]]; then pass "D1: its directory is on GITHUB_PATH"
else fail "D1: GITHUB_PATH holds [$DL_GHPATH]"; fi

# The stub appends --retry-delay 1 so a persistent 618 costs 5 s, not 31; the bound is untouched.
run_install "618" "--retry-delay 1"
if dl_failed; then pass "D2: a persistent 618 fails the step (rc=$DL_RC)"
else fail "D2: a persistent 618 gave rc=$DL_RC"; fi
if [[ "$DL_REQS" == "6" ]]; then pass "D2: bounded — exactly 6 requests"; else fail "D2: $DL_REQS requests (expected 6)"; fi
if [[ -z "$DL_GHPATH" ]]; then pass "D2: nothing on GITHUB_PATH"; else fail "D2: GITHUB_PATH holds [$DL_GHPATH]"; fi

run_install "200:other.tar.gz"
if dl_failed; then pass "D3: a valid tarball with another digest fails the step (rc=$DL_RC)"
else fail "D3: wrong bytes gave rc=$DL_RC"; fi
if [[ "$DL_REQS" == "1" && "$DL_OUT" == *"doppler.tar.gz: FAILED"* ]]; then pass "D3: the digest is what refused it"
else fail "D3: $DL_REQS requests (expected 1), output: $DL_OUT"; fi
if [[ "$DL_BIN" == "<absent>" ]]; then pass "D3: nothing is extracted"; else fail "D3: extracted [$DL_BIN]"; fi
if [[ -z "$DL_GHPATH" ]]; then pass "D3: nothing on GITHUB_PATH"; else fail "D3: GITHUB_PATH holds [$DL_GHPATH]"; fi

# A 304 makes curl exit 0 and write no file (measured, curl 8.5.0 and 8.23.0); sha256sum on
# the next line must be what fails the step (tar after it would fail too).
run_install "304"
if dl_failed; then pass "D4: curl rc 0 with no file fails the step (rc=$DL_RC)"
else fail "D4: curl rc 0 with no file gave rc=$DL_RC"; fi
if [[ "$DL_REQS" == "1" && "$DL_OUT" == *"doppler.tar.gz: FAILED open or read"* ]]; then pass "D4: sha256sum is what refused it"
else fail "D4: $DL_REQS requests (expected 1), output: $DL_OUT"; fi
if [[ -z "$DL_GHPATH" ]]; then pass "D4: nothing on GITHUB_PATH"; else fail "D4: GITHUB_PATH holds [$DL_GHPATH]"; fi

run_install "200:good.tar.gz"
if [[ "$DL_RC" -eq 0 && "$DL_REQS" == "1" ]]; then pass "D5: one request, and the step succeeds"
else fail "D5: rc=$DL_RC with $DL_REQS requests (expected 0 and 1)"; fi
if [[ "$(cat "$WORK/dl/argv")" == "$DL_ARGV_WANT" ]]; then pass "D5: exactly one curl call, with exactly the expected argv"
else fail "D5: recorded argv [$(cat "$WORK/dl/argv")] expected [$DL_ARGV_WANT]"; fi

fi # extract_install
# Guard 1 mutation 2's second half: the install step left on the builtin shell is refused by
# extract_install too (here, below its definition).
static_mutant G1.2-install "$ACTION_YML" $'    - name: Install Doppler CLI (pinned)\n'"$_ld_shell" $'    - name: Install Doppler CLI (pinned)\n      shell: bash' 1 install_refuses

# ROW 8.8 — VENDOR MEASUREMENT of the claim Guard 8 rests on: an EMPTY exported name wins under
# `doppler run --preserve-env --name-transformer tf-var`, while an ABSENT one loses to the config.
# Row 9 measures only a non-empty named sentinel the config never defines, which cannot tell
# "empty wins" from "the config had nothing". Here the probed name is one the config DEFINES (the
# absent-arm control proves it), and the CLI must be the PINNED one (8.7). Prints verdict words only,
# never a value. Gated like row 9; SOLEUR_DOPPLER_PINNED_CLI points at a pinned binary, and
# SOLEUR_PRESERVE_ENV_PROBE_CONFIG picks the config (default prd_terraform, the plant's config).
PIN_VER="$(python3 -c 'import sys,yaml
for s in yaml.safe_load(open(sys.argv[1]))["runs"]["steps"]:
    v=(s.get("env") or {}).get("DOPPLER_CLI_VERSION")
    if v: print(v)' "$ACTION_YML")"
PCLI="${SOLEUR_DOPPLER_PINNED_CLI:-$(command -v doppler 2>/dev/null || true)}"
PCFG="${SOLEUR_PRESERVE_ENV_PROBE_CONFIG:-prd_terraform}"
if [[ -n "$PCLI" && -x "$PCLI" && "$("$PCLI" --version 2>/dev/null)" == "v$PIN_VER" ]] \
   && PNAME="$("$PCLI" secrets --only-names --json -p soleur -c "$PCFG" 2>/dev/null \
        | "$REAL_JQ" -r 'keys[] | select(test("^DOPPLER_") | not)' 2>/dev/null | head -1)" && [[ -n "$PNAME" ]]; then
  PTF="TF_VAR_$(printf '%s' "$PNAME" | tr '[:upper:]' '[:lower:]')"
  # shellcheck disable=SC2016  # expanded by the inner sh, never here
  PPROBE='eval "s=\${'"$PTF"'+set} v=\${'"$PTF"'-}"; if [ "$s" != set ]; then echo UNSET; elif [ -z "$v" ]; then echo EMPTY_WON; else echo CONFIG_WON; fi'
  P_EMPTY="$(env "$PTF=" "$PCLI" run --preserve-env --name-transformer tf-var -p soleur -c "$PCFG" -- sh -c "$PPROBE" 2>/dev/null | tail -1)"
  P_ABSENT="$(env -u "$PTF" "$PCLI" run --preserve-env --name-transformer tf-var -p soleur -c "$PCFG" -- sh -c "$PPROBE" 2>/dev/null | tail -1)"
  [[ "$P_ABSENT" == "CONFIG_WON" ]] && pass "8.8: control — an ABSENT name takes the config's value (pinned CLI v$PIN_VER; the probed name is really in $PCFG)" \
    || fail "8.8: control did not see the config inject the probed name (got $P_ABSENT) — the empty-precedence row below would be vacuous"
  [[ "$P_EMPTY" == "EMPTY_WON" ]] && pass "8.8: an EMPTY exported name wins under --preserve-env --name-transformer tf-var (pinned CLI v$PIN_VER, vendor-measured)" \
    || fail "8.8: an EMPTY exported name did NOT win under --preserve-env (got $P_EMPTY) — Guard 8's always-exported-empty design does not hold on the pinned CLI"
else
  printf '[skip] 8.8: no authorized Doppler CLI at the pinned v%s (set SOLEUR_DOPPLER_PINNED_CLI); measured 2026-09-30: EMPTY_WON / CONFIG_WON\n' "$PIN_VER"
fi

# ======================================================================
# ROW 9 — the --preserve-env SENTINEL. This is the executable proof of the precedence
# property Guard 2 asserts statically: without the flag, a value planted in a
# Tier-A-writable config SHADOWS the loader's value, which is exactly the substitution
# attack `DOPPLER_TOKEN_WRITE` makes possible until operator step O11.
#
# Gated on a real Doppler CLI: this measures VENDOR behaviour, so a stub would only
# measure our belief about it.
# ======================================================================
if command -v doppler > /dev/null 2>&1 && [[ -n "${DOPPLER_TOKEN:-}" ]]; then
  # The expansion MUST happen in the INNER process. Written as
  # `-- printf '%s' "${SOLEUR_SENTINEL:-}"` the OUTER shell expands it first — where the
  # variable is unset — so `printf` receives an empty literal and SENT_A is "" regardless
  # of what --preserve-env does. That is not a weak assertion, it is an unsatisfiable one:
  # the row would take the `else` branch and report the precedence property BROKEN on every
  # authorized run. `sh -c` defers the expansion to the process `doppler run` execs.
  SENT_A="$(SOLEUR_SENTINEL=loader-value doppler run --preserve-env=SOLEUR_SENTINEL \
    -p soleur -c prd_terraform -- sh -c 'printf "%s" "${SOLEUR_SENTINEL:-}"' 2>/dev/null || echo UNAVAILABLE)"
  if [[ "$SENT_A" == "loader-value" ]]; then
    pass "row9: --preserve-env keeps the environment value (vendor-measured)"
  elif [[ "$SENT_A" == "UNAVAILABLE" ]]; then
    printf '[skip] row9: doppler present but the sentinel run was not authorized\n'
  else
    fail "row9: --preserve-env did NOT keep the environment value (got %s) — Tier-B precedence is not real" "$SENT_A"
  fi
else
  printf '[skip] row9: no authorized Doppler CLI; the static Guard 2 census row still covers this\n'
fi

# ======================================================================
# SITE B (#9927 item 8b) -- the infra-validation PR-plan step "Tier-A plan credentials
# (bounded substitutes)". It is a read-only Hetzner token reader that used to fall back to the
# read/write name, runs on `pull_request`, and had NO suite: the census read its fallback only if
# the config was named with `-c`, and it is named by the step's `env:`. Extracted by NAME from the
# workflow and EXECUTED under the runner's shell against a stub, like the loader above.
# ======================================================================
INFRA_VALIDATION_YML="$HERE/../../workflows/infra-validation.yml"
extract_siteb() { # <workflow.yml> <out.sh>
  python3 - "$1" "$2" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
body = None
for j in (doc.get("jobs") or {}).values():
    for st in (j.get("steps") or []):
        if st.get("name") == "Tier-A plan credentials (bounded substitutes)":
            body = st["run"]
if body is None:
    print("EXTRACTION FOUND NO SITE B STEP", file=sys.stderr); sys.exit(3)
for marker in ("PLAN_ACTIONS_CREDENTIAL", "TF_VAR_hcloud_token", "TF_VAR_doppler_token_tf", "pr_plan_hcloud_readonly_absent"):
    if marker not in body:
        print(f"SITE B EXTRACTION LOST A DEFINING CONSTRUCT: {marker!r}", file=sys.stderr); sys.exit(3)
open(sys.argv[2], "w").write(body)
PY
}
assert_fixture_dir "$WORK"
mkdir -p "$WORK/binb"
cat > "$WORK/binb/doppler" <<'STUB'
#!/usr/bin/env bash
# Site B reads with the config named by the step env, so the argv carries NO -p/-c. Fail closed on
# anything else; record every call; answer per NAME so the read-only and read/write names are
# independent.
set -u
echo "doppler $*" >> "${STUB_CALLS:?}"
case "$*" in
  "secrets get HCLOUD_TOKEN_READONLY --plain") v="${SB_RO-}" ;;
  "secrets get HCLOUD_TOKEN --plain")          v="${SB_RW-}" ;;
  *) echo "STUB-MISS: doppler $*" >&2; echo "MISS: doppler $*" >> "${STUB_CALLS:?}"; exit 64 ;;
esac
[[ -n "$v" ]] || exit 1
printf '%s' "$v"; exit 0
STUB
chmod +x "$WORK/binb/doppler"
SB_SENTINEL="rw-sentinel-SITE-B-DO-NOT-LEAK-9d4"
SB_RC=0; SB_DIR=""
run_siteb() { # <ro> <rw> [script]
  local script="${3:-$WORK/siteb.sh}"
  SB_DIR="$(mktemp -d "$WORK/sb.XXXXXXXX")"; assert_fixture_dir "$SB_DIR"
  : > "$SB_DIR/calls"; : > "$SB_DIR/github_env"
  SB_RC=0
  env -i PATH="$WORK/binb:$(dirname "$REAL_OPENSSL"):/usr/bin:/bin" HOME="$SB_DIR" \
    STUB_CALLS="$SB_DIR/calls" SB_RO="$1" SB_RW="$2" \
    PLAN_ACTIONS_CREDENTIAL="gha-plan-credential-synth" DOPPLER_TOKEN="dp.st.SB-FIXTURE" \
    DOPPLER_PROJECT=soleur DOPPLER_CONFIG=prd_terraform GITHUB_ENV="$SB_DIR/github_env" \
    bash --noprofile --norc -eo pipefail "$script" > "$SB_DIR/stdout" 2> "$SB_DIR/stderr" || SB_RC=$?
}
sb_env_val() { awk '/^TF_VAR_hcloud_token<[<]/ {getline; print; exit}' "$SB_DIR/github_env"; }
sb_leaked() { grep -qF -- "$1" "$SB_DIR/github_env" "$SB_DIR/stdout" "$SB_DIR/stderr"; }
sb_bare_rw() { grep -qE 'secrets get HCLOUD_TOKEN( |$)' "$SB_DIR/calls"; }
sb_miss() { grep -q '^MISS:' "$SB_DIR/calls"; }
sb_echoed() { if [[ "$1" == *[![:space:]]* ]]; then sb_leaked "$1"; else return 1; fi; }
sb_said() { grep -qF -- "$1" "$SB_DIR/stdout"; }
if extract_siteb "$INFRA_VALIDATION_YML" "$WORK/siteb.sh"; then
  run_siteb "ro.valid-TOKEN_1" "$SB_SENTINEL"
  [[ "$SB_RC" -eq 0 ]] && pass "siteB: a valid read-only value exits 0" || fail "siteB: rc=$SB_RC"
  [[ "$(sb_env_val)" == "ro.valid-TOKEN_1" ]] && pass "siteB: TF_VAR_hcloud_token carries the READ-ONLY value" || fail "siteB: wrong TF_VAR_hcloud_token"
  sb_leaked "$SB_SENTINEL" && fail "siteB: the read/write sentinel reached a stream" || pass "siteB: the read/write sentinel appears in no stream"
  sb_bare_rw && fail "siteB: the step requested the read/write name" || pass "siteB: the read log never lists the read/write name"
  grep -qF -- "::add-mask::ro.valid-TOKEN_1" "$SB_DIR/stdout" && pass "siteB: the read-only value is masked" || fail "siteB: not masked"

  run_siteb "" "$SB_SENTINEL"
  [[ "$SB_RC" -ne 0 ]] && pass "siteB: an absent read-only token FAILS the step (no silent downgrade)" || fail "siteB: rc 0 with the read-only token absent"
  sb_said "verdict=pr_plan_hcloud_readonly_absent" && pass "siteB: the absence is named" || fail "siteB: absence not named"
  grep -qE 'TF_VAR_hcloud_token' "$SB_DIR/github_env" && fail "siteB: TF_VAR_hcloud_token was written although the read-only token is absent" \
    || pass "siteB: nothing is exported to GITHUB_ENV on the absent path"
  sb_leaked "$SB_SENTINEL" && fail "siteB: absent path leaked the read/write sentinel" || pass "siteB: absent path leaks nothing"
  sb_bare_rw && fail "siteB: absent path requested the read/write name" || pass "siteB: absent path never requests the read/write name"

  for bad in "   " "tok en" 'tok$(id)' "tok;rm" "tok|x"; do
    run_siteb "$bad" "$SB_SENTINEL"
    if [[ "$SB_RC" -ne 0 ]] && sb_said "verdict=pr_plan_hcloud_readonly_unusable" && ! grep -q 'TF_VAR_hcloud_token' "$SB_DIR/github_env" && ! sb_echoed "$bad" && ! sb_miss; then
      pass "siteB: unusable read-only value [$(printf '%s' "$bad" | tr ' ' '_')] is refused by name and not exported"
    else
      fail "siteB: unusable read-only value [$(printf '%s' "$bad" | tr ' ' '_')] was accepted, not named, echoed into a stream, or read through an unmodelled argv"
    fi
  done
  run_siteb "$(printf 'tok\nBASH_ENV=/tmp/pwn')" "$SB_SENTINEL"
  if [[ "$SB_RC" -ne 0 ]] && ! grep -q 'BASH_ENV' "$SB_DIR/github_env"; then
    pass "siteB: a multi-line value (the pull_request injection shape) is refused and defines no second key"
  else
    fail "siteB: a multi-line read-only value reached GITHUB_ENV"
  fi
  if awk '/pr_plan_hcloud_readonly_(absent|unusable)/ && /\$[A-Za-z_{(]/ {bad=1} END {exit bad ? 0 : 1}' "$INFRA_VALIDATION_YML"; then
    fail "siteB: a pr_plan_hcloud_readonly_* annotation contains an expansion"
  else
    pass "siteB: the pr_plan_hcloud_readonly_* annotations are static text"
  fi

  # Mutant: the step reads the read/write name. The absent-path rows above must see it.
  assert_fixture_dir "$WORK"
  sed -E 's/secrets get HCLOUD_TOKEN_READONLY --plain/secrets get HCLOUD_TOKEN --plain/' "$INFRA_VALIDATION_YML" > "$WORK/iv.mut.yml"
  if cmp -s "$INFRA_VALIDATION_YML" "$WORK/iv.mut.yml"; then
    fail "siteB mutant read-the-read-write-name: the mutation did not land"
  elif ! extract_siteb "$WORK/iv.mut.yml" "$WORK/siteb.mut.sh" 2>/dev/null; then
    fail "siteB mutant read-the-read-write-name: could not be extracted"
  else
    run_siteb "" "$SB_SENTINEL" "$WORK/siteb.mut.sh"
    if sb_bare_rw || grep -q 'TF_VAR_hcloud_token' "$SB_DIR/github_env" || sb_leaked "$SB_SENTINEL"; then
      pass "siteB mutant read-the-read-write-name: caught"
    else
      fail "siteB mutant read-the-read-write-name: SURVIVED"
    fi
  fi
else
  fail "siteB: the PR-plan step could not be extracted (the workflow no longer has the verdict word, or the step was renamed)"
fi

# ======================================================================
# GUARD R2 (#13199 P3 precondition; plan rows 9.0-9.9 and mutants 9.m(a)-(g), labelled r2.N
# here because "row9" already names the --preserve-env sentinel above).
#
# PROPERTY. CF_API_TOKEN_R2_SOLEUR and CF_API_TOKEN_R2 (plain + TF_VAR_) are, in every job whose
# loader step SUCCEEDS, either the real value (Tier-B arm, opted in, both present) or the inert
# stand-in -- never absent (a prd_terraform plant would win under --preserve-env) and never the
# real value without the opt-in. The value that must never appear is the fixture value in a
# non-opted run, so that is what most rows assert, over the whole env file. An input refusal
# runs before ANY $GITHUB_ENV write (r2.9 and gar.1 assert the file is empty).
# ======================================================================
R2_ALL=(CF_API_TOKEN_R2_SOLEUR TF_VAR_cf_api_token_r2_soleur CF_API_TOKEN_R2 TF_VAR_cf_api_token_r2)
R2_RUNBOOK_TITLE="R2 account tokens: withheld by default (#13199 P3)"
r2_payload() { # <jq-filter applied to full_payload>
  full_payload | "$REAL_JQ" -c "${1:-.}"
}
r2_run() { # <r2-optin> <payload> [infra] [legacy] [project] [deploy-token]
  run_loader "${3-dp.st.TIERB-FIXTURE}" "${4-}" "" "$2" 0 false "${5:-soleur-infra-privileged}" "${6:-}" "$1"
}
# 0 when all four names are DEFINED and their last value is the stand-in.
r2_standin() {
  local n
  for n in "${R2_ALL[@]}"; do
    env_last "$n" >/dev/null || { R2_WHY="$n undefined"; return 1; }
    [[ "$(env_last "$n")" == "$R2_STANDIN_EXPECTED" ]] || { R2_WHY="$n is not the stand-in"; return 1; }
  done
}
# 0 when NO given value (default: both R2 fixtures) appears anywhere in the env file (not just
# "not last"). grep's own status is read: 1 is "absent", 0 "present", 2 an unreadable file.
r2_no_fixture() {
  local v rc
  (( $# )) || set -- cf-soleur-fixture cf-fixture
  for v in "$@"; do
    rc=0; grep -qF -- "$v" "$LOADER_DIR/github_env" || rc=$?
    [[ "$rc" -eq 1 ]] || { R2_WHY="$v reached \$GITHUB_ENV (grep rc=$rc)"; return 1; }
  done
}
# No Doppler call of ANY kind ran (the stub records every invocation).
r2_no_secrets_call() { [[ ! -s "$LOADER_DIR/calls" ]]; }

# (#13623-B) An opted-in Tier-B run whose R2 values come from the isolated project.
r2i_run() { # <isolated-json> [broad-json] [r2-token, `-` form: "" is an empty token] [dtf-optin]
  local broad="${2:-}"
  [[ -n "$broad" ]] || broad="$(full_payload)"
  R2_ISO_JSON="$1" run_loader "dp.st.TIERB-FIXTURE" "" "" "$broad" 0 false soleur-infra-privileged "" true "${3-$R2_TOK_FIX}" "${4:-false}"
}
R2I_ARGV="doppler secrets download --no-file --no-fallback --format json -p soleur-r2-account-tokens -c prd"
r2i_iso_calls() { grep -cxF -- "$R2I_ARGV" "$LOADER_DIR/calls" || true; }
# 0 when every value is printed (stdout, stderr, fd 3) ONLY on its exact ::add-mask:: line, which exists.
r2i_only_in_mask() {
  local v
  for v in "$@"; do
    ! leaked_outside_mask "$v" || { R2_WHY="$v printed outside its ::add-mask:: line"; return 1; }
    grep -qxF -- "::add-mask::$v" "$LOADER_DIR/stdout" || { R2_WHY="$v never masked"; return 1; }
  done
}
# A refusal: rc != 0, the verdict word, r2_account_tokens=refused and the runbook section.
r2i_refused() { # <verdict>
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="rc 0, want the $1 refusal"; return 1; }
  said "verdict=$1 " || { R2_WHY="no verdict=$1"; return 1; }
  said "r2_account_tokens=refused" || { R2_WHY="$1 lacks r2_account_tokens=refused"; return 1; }
  said "$R2_RUNBOOK_TITLE" || { R2_WHY="$1 lacks the runbook section"; return 1; }
}
# P2 / Guard 1 #6 (the REORDER defect): after a refusal $GITHUB_ENV holds ONLY the pre-split lines --
# the empty App-runtime pair and its flag, the R2 and DOPPLER_TOKEN_TF stand-ins -- and no fixture
# value of either project. "$GITHUB_ENV was written" would be vacuous: the stand-ins always are.
PRESPLIT_KEYS=(GITHUB_APP_RUNTIME_DOPPLER_TOKEN TF_VAR_github_app_runtime_doppler_token TF_VAR_github_app_runtime_token_delivered
  "${R2_ALL[@]}" DOPPLER_TOKEN_TF TF_VAR_doppler_token_tf)
r2i_presplit_only() {
  local k
  while IFS= read -r k; do
    [[ " ${PRESPLIT_KEYS[*]} " == *" $k "* ]] || { R2_WHY="$k (not a stand-in) was written to \$GITHUB_ENV before the refusal"; return 1; }
  done < <(env_keys)
  r2_standin || return 1
  r2_no_fixture "$ISO_SOL" "$ISO_R2" cf-soleur-fixture cf-fixture "$DTF_FIX" || return 1
}

# ---- predicates (one per named row; the mutants below must turn the NAMED one red) ----
R2_WHY=""
p_r2_1() { # Tier B, not opted in, both present: withheld.
  r2_run false "$(full_payload)"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  r2_standin || return 1
  r2_no_fixture || return 1
  said "r2_account_tokens=withheld" || { R2_WHY="no r2_account_tokens=withheld"; return 1; }
  env_has "HCLOUD_TOKEN" || { R2_WHY="withholding withheld HCLOUD_TOKEN too"; return 1; }
}
p_r2_2() { # Tier B, opted in, both present: delivered, masked, printed only inside the mask.
  # (#13623-B) Adapted: the values come from the ISOLATED project now, read with DP_R2.
  r2i_run "$(r2_iso_payload)"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  local n v
  for n in CF_API_TOKEN_R2_SOLEUR TF_VAR_cf_api_token_r2_soleur; do
    [[ "$(env_last "$n")" == "$ISO_SOL" ]] || { R2_WHY="$n not delivered"; return 1; }
  done
  for n in CF_API_TOKEN_R2 TF_VAR_cf_api_token_r2; do
    [[ "$(env_last "$n")" == "$ISO_R2" ]] || { R2_WHY="$n not delivered"; return 1; }
  done
  for v in "$ISO_SOL" "$ISO_R2"; do
    [[ "$(cat "$LOADER_DIR/stdout" "$LOADER_DIR/stderr" | grep -cF -- "$v" || true)" -eq 1 ]] \
      || { R2_WHY="$v printed outside its mask line"; return 1; }
    grep -qxF -- "::add-mask::$v" "$LOADER_DIR/stdout" || { R2_WHY="$v never masked"; return 1; }
  done
  said "r2_account_tokens=delivered" || { R2_WHY="no r2_account_tokens=delivered"; return 1; }
}
p_r2_3() { # SECOND MEMBER: opted in with one, the other, or neither -> refusal naming exactly the missing ones.
  local spec filter want
  for spec in 'del(.CF_API_TOKEN_R2)|CF_API_TOKEN_R2' \
              'del(.CF_API_TOKEN_R2_SOLEUR)|CF_API_TOKEN_R2_SOLEUR' \
              'del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2)|CF_API_TOKEN_R2_SOLEUR,CF_API_TOKEN_R2'; do
    filter="${spec%%|*}"; want="${spec#*|}"
    # (#13623-B) Adapted: the names are missing from the ISOLATED project; the broad one holds both.
    r2i_run "$(r2_iso "$filter")"
    [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[$want missing] rc 0"; return 1; }
    said "verdict=r2_account_tokens_absent" || { R2_WHY="[$want missing] no verdict"; return 1; }
    said "missing=${want} " || { R2_WHY="[$want missing] did not name exactly missing=${want}"; return 1; }
    r2_no_fixture "$ISO_SOL" "$ISO_R2" cf-soleur-fixture cf-fixture || return 1
  done
}
p_r2_4a() { # Legacy arm + opt-in: refused BEFORE any legacy Doppler read.
  r2_run true "{}" "" "dp.st.LEGACY-FIXTURE"
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="rc 0"; return 1; }
  said "verdict=r2_account_tokens_legacy_arm" || { R2_WHY="no verdict"; return 1; }
  r2_no_secrets_call || { R2_WHY="a Doppler secrets call ran before the refusal"; return 1; }
  r2_no_fixture || return 1
}
p_r2_4b() { # Legacy arm, not opted in: the stand-in is defined (pre-split), so a prd_terraform plant cannot win.
  r2_run false "{}" "" "dp.st.LEGACY-FIXTURE"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  r2_standin || return 1  # defined, so a prd_terraform plant cannot win under --preserve-env
  said "r2_account_tokens=withheld" || { R2_WHY="no r2_account_tokens=withheld on the legacy arm"; return 1; }
}
# (#13623 review round 2) Plus a renamed (_OLD) and a TF_VAR_ copy with their own values: the narrow
# arm's stem skip must drop them too (w10n reverts it to the two exact names).
r2_dc_payload() { dc_payload | "$REAL_JQ" -c '. + {CF_API_TOKEN_R2: "cf-fixture", CF_API_TOKEN_R2_SOLEUR: "cf-soleur-fixture", CF_API_TOKEN_R2_OLD: "r2-dc-oldcopy-fixture", TF_VAR_cf_api_token_r2: "r2-dc-tfcopy-fixture"}'; }
p_r2_5() { # Narrow arm, both names and two stem copies in the payload (fixture-only), opted in AND not: never delivered.
  local o
  for o in true false; do
    r2_run "$o" "$(r2_dc_payload)" "" "dp.st.LEGACY-FIXTURE" "soleur-deploy-channel" "dp.st.DEPLOY-FIXTURE"
    [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[opt-in=$o] rc=$LOADER_RC"; return 1; }
    r2_no_fixture r2-dc-oldcopy-fixture r2-dc-tfcopy-fixture || { R2_WHY="[opt-in=$o] stem copy: $R2_WHY"; return 1; }
    r2_standin || { R2_WHY="[opt-in=$o] $R2_WHY"; return 1; }
    r2_no_fixture || { R2_WHY="[opt-in=$o] $R2_WHY"; return 1; }
    said "r2_account_tokens=withheld" || { R2_WHY="[opt-in=$o] no r2_account_tokens=withheld"; return 1; }
  done
}
p_r2_9() { # S3: only the literal true/false is accepted, before any Doppler call and any env write.
  local v
  for v in True TRUE 1 yes truex " true" "true " ""; do
    r2_run "$v" "$(full_payload)"
    [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[$v] rc 0"; return 1; }
    said "verdict=r2_account_tokens_input_invalid" || { R2_WHY="[$v] no verdict"; return 1; }
    r2_no_secrets_call || { R2_WHY="[$v] a Doppler call ran before the refusal"; return 1; }
    [[ ! -s "$LOADER_DIR/github_env" ]] || { R2_WHY="[$v] \$GITHUB_ENV was written before the refusal"; return 1; }
  done
}
p_gar_1() { # D1: github-app-runtime-token is held to the same literal true/false, same placement.
  local v
  for v in ture True yes ""; do
    run_loader "dp.st.TIERB-FIXTURE" "" "" "$(full_payload)" 0 "$v"
    [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[$v] rc 0"; return 1; }
    said "verdict=github_app_runtime_token_input_invalid" || { R2_WHY="[$v] no verdict"; return 1; }
    r2_no_secrets_call || { R2_WHY="[$v] a Doppler call ran before the refusal"; return 1; }
    [[ ! -s "$LOADER_DIR/github_env" ]] || { R2_WHY="[$v] \$GITHUB_ENV was written before the refusal"; return 1; }
  done
}
p_r2_10() { # D4: any other key holding an R2 value (upper-case alias; lower-case key) is refused by NAME.
  local pl o
  # The non-opted half is unchanged: the aliases hold the BROAD values. (#13623-B) The opted half
  # is adapted: there the aliases hold the ISOLATED values, which only the opted-in run reads.
  # (#13623, after R2-O4; CTO ruling Q6) The lower-case alias is no longer cf_api_token_r2: the R2
  # names are excluded upper-cased, like the export skip, so that key is a broad COPY (never exported,
  # named by r2_broad_copy_present; r2i.7 [lower-equal], r2i.8 lower). A lower-case key that is not
  # an R2 name still has to be refused. (#13623 Q7) Each half also carries TF_VAR_cf_api_token_r2
  # holding an aliased value: its upper-cased name CONTAINS the stem without starting with it, so it
  # is an R2 copy (excluded, never named) and an exclusion by prefix or by exact name names it (w13).
  for o in false true; do
    if [[ "$o" == true ]]; then
      pl="$(r2_payload ". + {CF_R2_ALIAS_FIXTURE: \"$ISO_SOL\", cf_r2_lower_alias_fixture: \"$ISO_R2\", TF_VAR_cf_api_token_r2: \"$ISO_R2\"}")"
      r2i_run "$(r2_iso_payload)" "$pl"
    else
      pl="$(r2_payload '. + {CF_R2_ALIAS_FIXTURE: "cf-soleur-fixture", cf_r2_lower_alias_fixture: "cf-fixture", TF_VAR_cf_api_token_r2: "cf-fixture"}')"
      r2_run "$o" "$pl"
    fi
    [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[opt-in=$o] rc 0"; return 1; }
    said "verdict=r2_account_tokens_aliased" || { R2_WHY="[opt-in=$o] no verdict"; return 1; }
    said "aliased=CF_R2_ALIAS_FIXTURE,cf_r2_lower_alias_fixture " || { R2_WHY="[opt-in=$o] did not name exactly both alias keys"; return 1; }
    r2_no_fixture "$ISO_SOL" "$ISO_R2" cf-soleur-fixture cf-fixture || { R2_WHY="[opt-in=$o] $R2_WHY"; return 1; }
  done
}
p_r2_11() { # D5: lower-case R2 / App-runtime keys (distinct values) never reach $GITHUB_ENV, either arm.
  local lc='{cf_api_token_r2_soleur: "lc-r2-fixture", github_app_runtime_doppler_token: "lc-gar-fixture"}'
  r2_run false "$(r2_payload ". + $lc")"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[tier-b] rc=$LOADER_RC"; return 1; }
  r2_no_fixture lc-r2-fixture lc-gar-fixture || { R2_WHY="[tier-b] $R2_WHY"; return 1; }
  r2_standin || { R2_WHY="[tier-b] $R2_WHY"; return 1; }
  r2_run false "$(r2_dc_payload | "$REAL_JQ" -c ". + $lc")" "" "dp.st.LEGACY-FIXTURE" "soleur-deploy-channel" "dp.st.DEPLOY-FIXTURE"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[narrow] rc=$LOADER_RC"; return 1; }
  r2_no_fixture lc-r2-fixture lc-gar-fixture || { R2_WHY="[narrow] $R2_WHY"; return 1; }
  r2_standin || { R2_WHY="[narrow] $R2_WHY"; return 1; }
}
p_r2_13() { # (#13623 Q7) not opted in: a lower-case R2 copy's value joins the compared set, and a
  # stemless key holding the value of a renamed copy is an alias. Both refused by NAME, the copy never.
  # (review round 2) tfvar-copy: the stem sits mid-name in TF_VAR_CF_API_TOKEN_R2, so the compared set
  # must match by `contains`, not `startswith` (mutant w15). (#13909) stem-nl: the copy carries a trailing
  # "\n" the stemless key lacks; the compared set drops it (mutant nl2).
  local spec filter world want fix
  for spec in \
    '. + {cf_api_token_r2: "r2-lccopy-fixture", R2_LC_ALIAS: "r2-lccopy-fixture"}|lower-copy|R2_LC_ALIAS|r2-lccopy-fixture' \
    '. + {CF_API_TOKEN_R2_OLD: "r2-oldcopy-fixture", CF_R2: "r2-oldcopy-fixture"}|renamed-copy|CF_R2|r2-oldcopy-fixture' \
    '. + {TF_VAR_cf_api_token_r2: "r2-tfcopy-fixture", R2_TF_ALIAS: "r2-tfcopy-fixture"}|tfvar-copy|R2_TF_ALIAS|r2-tfcopy-fixture' \
    '. + {CF_API_TOKEN_R2_OLD: "x-fixture\n", R2NL_STEMLESS_FIXTURE: "x-fixture"}|stem-nl|R2NL_STEMLESS_FIXTURE|x-fixture'; do
    IFS='|' read -r filter world want fix <<<"$spec"
    r2_run false "$(r2_payload "$filter")"
    [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[$world] rc 0"; return 1; }
    said "verdict=r2_account_tokens_aliased" || { R2_WHY="[$world] no verdict"; return 1; }
    said "aliased=$want " || { R2_WHY="[$world] did not name exactly aliased=$want"; return 1; }
    r2_no_fixture "$fix" cf-soleur-fixture cf-fixture || { R2_WHY="[$world] $R2_WHY"; return 1; }
  done
}
p_r2_14() { # (#13623 review rounds 2-3) the R2_NAMES / R2_NAME_STEM self-check. Drives a copy of the
  # loader UNDER TEST (LOADER_SH, so mutants sd1, which deletes the check, and sd2, which checks only
  # R2_NAMES[0], red this row) twice: R2_NAMES[0] made stemless, then R2_NAMES[1]; each edit must land
  # exactly once. Each is refused as r2_name_stem_drift before any Doppler call and any $GITHUB_ENV write.
  local src="${LOADER_SH:-$WORK/loader.sh}" cp="$WORK/loader.stemdrift.sh" spec idx names
  assert_fixture_dir "$WORK"
  for spec in "0|CF_R2_SOLEUR CF_API_TOKEN_R2" "1|CF_API_TOKEN_R2_SOLEUR CF_R2"; do
    idx="${spec%%|*}"; names="${spec#*|}"
    python3 -I -c 'import sys; s=open(sys.argv[1]).read(); o="readonly R2_NAMES=(CF_API_TOKEN_R2_SOLEUR CF_API_TOKEN_R2)"; assert s.count(o)==1, s.count(o); open(sys.argv[2],"w").write(s.replace(o,"readonly R2_NAMES=("+sys.argv[3]+")"))' "$src" "$cp" "$names" 2>/dev/null \
      || { R2_WHY="[index $idx] the stemless R2_NAMES edit did not land exactly once in $src"; return 1; }
    LOADER_SH="$cp" r2_run false "$(full_payload)"
    [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[index $idx] rc 0 with a stemless R2_NAMES entry"; return 1; }
    said "::error title=infra-privileged::verdict=r2_name_stem_drift r2_account_tokens=refused " || { R2_WHY="[index $idx] no ::error title=infra-privileged::verdict=r2_name_stem_drift r2_account_tokens=refused"; return 1; }
    said "$R2_RUNBOOK_TITLE" || { R2_WHY="[index $idx] r2_name_stem_drift lacks the runbook section"; return 1; }
    r2_no_secrets_call || { R2_WHY="[index $idx] a Doppler call ran before the refusal"; return 1; }
    [[ ! -s "$LOADER_DIR/github_env" ]] || { R2_WHY="[index $idx] \$GITHUB_ENV was written before the refusal"; return 1; }
  done
}
r2_row() { # <predicate> <label>
  R2_WHY=""
  # (#13627 review) a predicate dispatched by name must exist: rc 127 is not a verdict.
  declare -F "$1" >/dev/null || { fail "HARNESS-BLIND: $2 -- predicate $1 is not a defined function"; return 0; }
  if "$1"; then pass "$2"; else fail "$2 -- $R2_WHY"; fi
}

r2_row p_r2_1 "r2.1: not opted in -> all four names are the stand-in, no fixture value anywhere, notice withheld, HCLOUD_TOKEN still exported"
# r2.0 (R3) reads the stand-in a run actually WROTE, from its own run (not a neighbour's).
r2_run false "$(full_payload)"
R2_WRITTEN="$(env_last TF_VAR_cf_api_token_r2_soleur || true)"
r2_row p_r2_2 "r2.2: opted in, both present -> delivered, masked, each value printed only inside its mask line"
r2_row p_r2_3 "r2.3: opted in with one/other/neither present -> r2_account_tokens_absent naming exactly the missing names, nothing delivered"
r2_row p_r2_4a "r2.4a: legacy arm + opt-in -> r2_account_tokens_legacy_arm, before any Doppler read"
r2_row p_r2_4b "r2.4b: legacy arm, not opted in -> stand-in defined, a prd_terraform plant cannot win, notice withheld"
r2_row p_r2_5 "r2.5: narrow arm, opted in and not -> never delivered (nor a CF_API_TOKEN_R2_OLD / TF_VAR_cf_api_token_r2 copy), notice withheld"
r2_row p_r2_9 "r2.9: r2-account-tokens True/TRUE/1/yes/truex/' true'/'true '/'' -> r2_account_tokens_input_invalid before any Doppler call or env write"
r2_row p_gar_1 "gar.1: github-app-runtime-token ture/True/yes/'' -> github_app_runtime_token_input_invalid before any Doppler call or env write"
r2_row p_r2_10 "r2.10: an upper-case alias and a lower-case non-R2 key holding the R2 values -> r2_account_tokens_aliased naming both keys and not the TF_VAR_cf_api_token_r2 copy, no value exported"
r2_row p_r2_11 "r2.11: lower-case R2 and App-runtime keys never reach \$GITHUB_ENV, Tier-B and narrow arms"
r2_row p_r2_13 "r2.13: not opted in, cf_api_token_r2 + R2_LC_ALIAS (one value) -> aliased=R2_LC_ALIAS; CF_API_TOKEN_R2_OLD + CF_R2 (one value) -> aliased=CF_R2; TF_VAR_cf_api_token_r2 + R2_TF_ALIAS -> aliased=R2_TF_ALIAS; CF_API_TOKEN_R2_OLD with a trailing newline + R2NL_STEMLESS_FIXTURE without -> aliased=R2NL_STEMLESS_FIXTURE; the copy is never named, no value exported"
r2_row p_r2_14 "r2.14: R2_NAMES[0], then R2_NAMES[1], without R2_NAME_STEM -> each ::error r2_name_stem_drift (refused, runbook section) before any Doppler call or \$GITHUB_ENV write"

# r2.0 (R3) -- the WRITTEN stand-in satisfies BOTH real constraints, each tested on its own with
# Python re.fullmatch (bash =~ is ERE, which reads `\-_` as a range). (i) is READ from
# variables.tf; (ii) is the provider's api_token check, cloudflare/cloudflare v4.52.7
# internal/framework/provider/provider.go `^[0-9A-Za-z\-_]{40,80}$`, written as Python.
# A cloudflare provider bump must re-check (ii) (ADR-241 amendment, X4).
r2_re_out="$(python3 - "$HERE/../../../apps/web-platform/infra/variables.tf" "$R2_WRITTEN" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
written = sys.argv[2]
m = re.search(r'variable "cf_api_token_r2_soleur" \{(.*?)\n\}', src, re.S)
if not m:
    print("NO-VARIABLE"); sys.exit(0)
block = m.group(1)
v = re.search(r'validation \{(.*?)\n  \}', block, re.S)
found = re.findall(r'regex\("((?:[^"\\]|\\.)*)", var\.cf_api_token_r2_soleur\)', v.group(1) if v else "")
if len(found) != 1:
    print(f"EXTRACT-{len(found)}"); sys.exit(0)
tf_re = found[0].replace('\\\\', '\\')
prov_re = r'^[0-9A-Za-z_-]{40,80}$'
print("tf-written", bool(re.fullmatch(tf_re, written)))
print("tf-39", bool(re.fullmatch(tf_re, "a" * 39)))
print("tf-dot", bool(re.fullmatch(tf_re, "a" * 39 + ".")))
print("prov-written", bool(re.fullmatch(prov_re, written)))
print("prov-81", bool(re.fullmatch(prov_re, "a" * 81)))
print("prov-dot", bool(re.fullmatch(prov_re, "a" * 39 + ".")))
PY
)"
if [[ -z "$R2_WRITTEN" ]]; then
  fail "r2.0: the r2.1 run wrote no stand-in to read back"
elif grep -qE '^(NO-VARIABLE|EXTRACT-)' <<<"$r2_re_out"; then
  fail "r2.0: could not extract exactly one cf_api_token_r2_soleur validation regex from variables.tf ($r2_re_out)"
else
  grep -qx 'tf-written True' <<<"$r2_re_out" && pass "r2.0: the written stand-in matches the variables.tf validation" || fail "r2.0: stand-in fails the variables.tf validation"
  grep -qx 'tf-39 False' <<<"$r2_re_out" && grep -qx 'tf-dot False' <<<"$r2_re_out" \
    && pass "r2.0: the variables.tf regex rejects a 39-char and a '.'-containing value (it discriminates)" \
    || fail "r2.0: the extracted variables.tf regex accepts what it must refuse ($r2_re_out)"
  grep -qx 'prov-written True' <<<"$r2_re_out" && pass "r2.0: the written stand-in matches the provider api_token check (v4.52.7)" || fail "r2.0: stand-in fails the provider api_token check"
  grep -qx 'prov-81 False' <<<"$r2_re_out" && grep -qx 'prov-dot False' <<<"$r2_re_out" \
    && pass "r2.0: the provider pattern rejects an 81-char and a '.'-containing value (it discriminates)" \
    || fail "r2.0: the provider pattern accepts what it must refuse ($r2_re_out)"
fi

# r2.6 -- not opted in, both absent from the broad project -> rc 0, names still the stand-in.
# (#13623-B, plan Phase 2 step 7) a non-opted job reports `withheld` UNCONDITIONALLY now (it never
# reads the isolated project, so it cannot say "absent"). (#13623, after R2-O4) The notice carries no
# r2_broad_copies= field any more, and with no broad copy there is no r2_broad_copy_present warning.
r2_run false "$(r2_payload 'del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2)')"
R2_WHY=""
{ [[ "$LOADER_RC" -eq 0 ]] && said "r2_account_tokens=withheld doppler_token_tf=" && ! said "r2_broad_copies=" \
    && ! said "verdict=r2_broad_copy_present" && r2_standin; } \
  && pass "r2.6: not opted in, both absent -> rc 0, notice withheld with no r2_broad_copies= field, no broad-copy warning, names are the stand-in" \
  || fail "r2.6: rc=$LOADER_RC $R2_WHY"
# r2.6b -- not opted in, exactly one present -> withheld (a live token was withheld), and the
# present value appears nowhere.
r2_run false "$(r2_payload 'del(.CF_API_TOKEN_R2)')"
R2_WHY=""
{ [[ "$LOADER_RC" -eq 0 ]] && said "r2_account_tokens=withheld" && r2_no_fixture; } \
  && pass "r2.6b: not opted in, one present -> withheld, the present value is nowhere in \$GITHUB_ENV" \
  || fail "r2.6b: rc=$LOADER_RC $R2_WHY"
# r2.6c -- `exported=` counts generic-loop keys only, measured DIFFERENTIALLY: the full payload
# (opted in or not) reports the same n as the same payload with both R2 names removed.
r2_exported() { grep -o 'exported=[0-9]*' "$LOADER_DIR/stdout" | head -1; }
r2_run false "$(r2_payload 'del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2)')"; r2_base="$(r2_exported)"
for o in false true; do
  if [[ "$o" == true ]]; then r2i_run "$(r2_iso_payload)"; else r2_run "$o" "$(full_payload)"; fi
  [[ -n "$r2_base" && "$(r2_exported)" == "$r2_base" ]] \
    && pass "r2.6c: opt-in=$o reports $r2_base, the same as the payload without the R2 names" \
    || fail "r2.6c: opt-in=$o reports [$(r2_exported)], the payload without the R2 names [$r2_base]"
done
# r2.6d -- the stand-in never feeds the anti-vacuity floor: a payload of ONLY the two R2 names, and
# an empty one, still fail privileged_empty. (#13623, after R2-O4) The first payload also pins the
# r2_broad_copy_present warning's PLACEMENT: it is printed before the privileged_empty refusal exits.
# (#13623 Q7) A predicate, so the w8 block move (the warning moved after the floor) can name it.
p_r2_6d() {
  local pl
  for pl in '{"CF_API_TOKEN_R2_SOLEUR":"cf-soleur-fixture","CF_API_TOKEN_R2":"cf-fixture"}' '{}'; do
    r2_run false "$pl"
    [[ "$LOADER_RC" -ne 0 ]] && said "verdict=privileged_empty" \
      || { R2_WHY="payload $pl rc=$LOADER_RC: the floor counted the R2 names or the stand-in"; return 1; }
    if [[ "$pl" == '{}' ]]; then
      ! said "verdict=r2_broad_copy_present" || { R2_WHY="payload {} warned"; return 1; }
    else
      said "verdict=r2_broad_copy_present names=CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR " \
        || { R2_WHY="payload of only R2 copies: no warning naming CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR before privileged_empty"; return 1; }
    fi
  done
}
r2_row p_r2_6d "r2.6d: a payload of only the two R2 names, and {}, -> privileged_empty (the R2 names and the stand-in never count toward n); the broad-copy warning is printed before it exactly when R2 names are present"

# r2.7 -- the input default is the STRING "false" (an unquoted false parses as a YAML bool, which
# the S3 check would then see as "false" only by Actions' coercion).
r2_default="$(python3 -c 'import sys,yaml; d=yaml.safe_load(open(sys.argv[1]))["inputs"]["r2-account-tokens"]["default"]; print(type(d).__name__, d)' "$ACTION_YML" 2>/dev/null || true)"
[[ "$r2_default" == "str false" ]] && pass "r2.7: inputs.r2-account-tokens.default is the string \"false\"" \
  || fail "r2.7: inputs.r2-account-tokens.default=[$r2_default]"

# r2.8 -- every refusal carries r2_account_tokens=refused and its fix sentence anchored on the
# runbook section title, and the annotation text expands nothing but the missing NAMES.
# (#13623-B) Adapted: the absent name is missing from the ISOLATED project, which the verdict names.
r2i_run "$(r2_iso 'del(.CF_API_TOKEN_R2)')"
{ said "r2_account_tokens=refused" && said "$R2_RUNBOOK_TITLE"; } \
  && pass "r2.8: r2_account_tokens_absent carries r2_account_tokens=refused and the runbook section" \
  || fail "r2.8: r2_account_tokens_absent message lacks the refused field or the runbook section"
said "project=soleur-r2-account-tokens " && pass "r2.8: r2_account_tokens_absent names the Doppler project it read" \
  || fail "r2.8: r2_account_tokens_absent does not name project=soleur-r2-account-tokens"
r2_run false "$(r2_payload '. + {CF_R2_ALIAS_FIXTURE: "cf-fixture"}')"
r2_aliased_line="$(grep -F "verdict=r2_account_tokens_aliased " "$LOADER_DIR/stdout" || true)"
{ grep -qF "r2_account_tokens=refused" <<<"$r2_aliased_line" && grep -qF "$R2_RUNBOOK_TITLE" <<<"$r2_aliased_line"; } \
  && pass "r2.8: r2_account_tokens_aliased carries r2_account_tokens=refused and the runbook section" \
  || fail "r2.8: r2_account_tokens_aliased message lacks the refused field or the runbook section"
r2_run true "{}" "" "dp.st.LEGACY-FIXTURE"
{ said "r2_account_tokens=refused" && said "$R2_RUNBOOK_TITLE"; } \
  && pass "r2.8: r2_account_tokens_legacy_arm carries r2_account_tokens=refused and the runbook section" \
  || fail "r2.8: r2_account_tokens_legacy_arm message lacks the refused field or the runbook section"
r2_run True "$(full_payload)"
{ said "r2_account_tokens=refused" && said "$R2_RUNBOOK_TITLE"; } \
  && pass "r2.8: r2_account_tokens_input_invalid carries r2_account_tokens=refused and the runbook section" \
  || fail "r2.8: r2_account_tokens_input_invalid message lacks the refused field or the runbook section"
# (review round 3 CAUSE/CLASS) Also allowed: the closed-set cause label, the static SHAPE_FIX, and
# cause_fix's remedy for that label with a LITERAL token argument (cause_fix prints static text).
if awk '/verdict=r2_account_/ { l = $0; gsub(/\$\(cause_fix "\$r2_cause" "[^"$]*"\)/, "", l); gsub(/\$\{(r2_missing|r2_aliased|r2_unexpected|rc|r2_cause|SHAPE_FIX)\}/, "", l); if (l ~ /\$[A-Za-z_{(]/) bad = 1 } END { exit bad ? 0 : 1 }' "$ACTION_YML"; then
  fail "r2.8: an r2 refusal annotation expands something other than the key names, the download rc or the closed-set cause and its remedy"
else
  grep -q 'verdict=r2_account_' "$ACTION_YML" && pass "r2.8: the r2 refusal annotations are static apart from the key NAMES, the download rc and the closed-set cause and its remedy" \
    || fail "r2.8: no r2 refusal annotation found (the static check would be vacuous)"
fi

# ---- r2.12 (review P2): the `load` step's env: WIRING. Both suites drive the loader with the env
# already set, so a wiring edit (`R2_ACCOUNT_TOKENS_OPT_IN: "true"`, or the App-runtime input bound
# to the R2 name) would hand the tokens to every job with every row green. Parse the step and
# require both exact expressions; then prove the check reds on a one-line mutant of each.
r2_wire() { # <action.yml> -> prints OK or the reason
  python3 -I - "$1" <<'PY2'
import sys, yaml
a = yaml.safe_load(open(sys.argv[1]))
st = [x for x in a["runs"]["steps"] if x.get("id") == "load"]
if len(st) != 1:
    print(f"load steps={len(st)}"); sys.exit(0)
env = st[0].get("env") or {}
want = {"R2_ACCOUNT_TOKENS_OPT_IN": "${{ inputs.r2-account-tokens }}",
        "GITHUB_APP_RUNTIME_OPT_IN": "${{ inputs.github-app-runtime-token }}",
        "DP_R2": "${{ inputs.doppler-token-r2-account-tokens }}",
        "DOPPLER_TOKEN_TF_OPT_IN": "${{ inputs.doppler-token-tf }}",
        "INNGEST_FLIP_READ_OPT_IN": "${{ inputs.inngest-flip-read-token }}"}
bad = [f"{k}={env.get(k)!r}" for k, v in want.items() if env.get(k) != v]
print("OK" if not bad else "; ".join(bad))
PY2
}
r2_w="$(r2_wire "$ACTION_YML")"
[[ "$r2_w" == "OK" ]] && pass "r2.12: the load step binds the four opt-in flags and the R2 read token to their own inputs, exactly" \
  || fail "r2.12: load step env wiring: $r2_w"
for spec in 'R2_ACCOUNT_TOKENS_OPT_IN: ${{ inputs.r2-account-tokens }}|R2_ACCOUNT_TOKENS_OPT_IN: "true"' \
            'R2_ACCOUNT_TOKENS_OPT_IN: ${{ inputs.r2-account-tokens }}|R2_ACCOUNT_TOKENS_OPT_IN: ${{ inputs.github-app-runtime-token }}' \
            'GITHUB_APP_RUNTIME_OPT_IN: ${{ inputs.github-app-runtime-token }}|GITHUB_APP_RUNTIME_OPT_IN: "true"' \
            'DOPPLER_TOKEN_TF_OPT_IN: ${{ inputs.doppler-token-tf }}|DOPPLER_TOKEN_TF_OPT_IN: "true"' \
            'INNGEST_FLIP_READ_OPT_IN: ${{ inputs.inngest-flip-read-token }}|INNGEST_FLIP_READ_OPT_IN: "true"' \
            'DP_R2: ${{ inputs.doppler-token-r2-account-tokens }}|DP_R2: ${{ inputs.doppler-token-infra-privileged }}'; do
  r2_wm="$WORK/action.wiremut.yml"
  python3 -I -c 'import sys; s=open(sys.argv[1]).read(); o,n=sys.argv[2].split("|",1); assert s.count(o)==1, s.count(o); open(sys.argv[3],"w").write(s.replace(o,n))' \
    "$ACTION_YML" "$spec" "$r2_wm" 2>/dev/null || { fail "r2.12 mutant [${spec#*|}]: did not land exactly once"; continue; }
  [[ "$(r2_wire "$r2_wm")" != "OK" ]] && pass "r2.12 mutant [${spec#*|}]: caught" \
    || fail "r2.12 mutant [${spec#*|}]: SURVIVED"
done

# ---- r2 mutants (plan 9.m(a)-(g), review (h)-(m)). Each is the REAL action.yml with ONE line changed INSIDE a
# named arm's range (both Tier-B and narrow loops carry a textually identical skip line, so an
# unranged sed would hit the first), extracted through the same function, and must turn its NAMED
# row red. The control is the real tree, whose rows ran green above.
r2_arm_range() { # <arm> -> "start end" line numbers of that arm in action.yml
  case "$1" in
    inputs)   awk '/# ---- The opt-in inputs/ {s=NR} /# ---- #8609: the runtime App key/ {print s, NR; exit}' "$ACTION_YML" ;;
    presplit) awk '/# ---- #13199 P3: the account-wide R2 tokens/ {s=NR} /# ---- Arm N:/ {print s, NR; exit}' "$ACTION_YML" ;;
    narrow)   awk '/# ---- Arm N:/ {s=NR} /# ---- Arm 1: legacy/ {print s, NR; exit}' "$ACTION_YML" ;;
    legacy)   awk '/# ---- Arm 1: legacy/ {s=NR} /# ---- Arm 2: Tier B/ {print s, NR; exit}' "$ACTION_YML" ;;
    tierb)    awk '/# ---- Arm 2: Tier B/ {s=NR} END {print s, NR}' "$ACTION_YML" ;;
    meta)     awk '/# The metadata filter.s DEFINITIONS live here/ {s=NR} /# ---- The opt-in inputs/ {print s, NR; exit}' "$ACTION_YML" ;;
    r2iso)    awk '/# ---- #13623-B: the isolated R2 read \(BEGIN\)/ {s=NR} /# ---- #13623-B: the isolated R2 read \(END\)/ {print s, NR; exit}' "$ACTION_YML" ;;
  esac
}
r2_mutant() { # <id> <arm> <perl-line-subst> <predicate>; MUT_LINES=<n> for an edit that must change n lines
  local id="$1" range s e mut="$WORK/action.r2mut.yml" msh="$WORK/loader.r2mut.sh" changed k="${MUT_KIND:-r2}" want="${MUT_LINES:-1}"
  # (#13627 review) an undefined predicate returns 127, which this helper would score "caught".
  declare -F "$4" >/dev/null || { fail "HARNESS-BLIND: $k mutant $id: predicate $4 is not a defined function"; return 0; }
  range="$(r2_arm_range "$2")"; s="${range% *}"; e="${range#* }"
  if [[ -z "$s" || -z "$e" ]]; then fail "$k mutant $id: arm '$2' has no range in action.yml"; return 0; fi
  assert_fixture_dir "$WORK"
  S="$s" E="$e" perl -pe "if (\$. >= \$ENV{S} && \$. <= \$ENV{E}) { $3 }" "$ACTION_YML" > "$mut"
  changed="$(diff "$ACTION_YML" "$mut" | grep -c '^<' || true)"
  if [[ "$changed" -ne "$want" ]]; then fail "$k mutant $id: changed $changed lines in arm $2, want exactly $want"; return 0; fi
  if ! extract_loader "$mut" "$msh" 2>/dev/null; then fail "$k mutant $id: extraction failed"; return 0; fi
  R2_WHY=""
  if LOADER_SH="$msh" "$4"; then
    fail "$k mutant $id: SURVIVED -- $4 is still green with the edit"
  else
    pass "$k mutant $id: caught by $4 (${R2_WHY})"
  fi
}
# (#13626) The same one-line-in-a-named-range mutant, labelled for the DOPPLER_TOKEN_TF rows.
dtf_mutant() { MUT_KIND=dtf r2_mutant "$@"; }
r2_mutant "(a) tier-B loop R2 skip removed"   tierb    's/^(\s*)\[\[ "\$\{k\^\^\}" == \*"\$R2_NAME_STEM"\* \]\] && continue$/$1:/' p_r2_1
# HX.r2-dispatch: the guard above, driven in a subshell so its fail() cannot touch the real ledger.
_hx_r2="$(r2_mutant "(hx)" tierb 's/^$/x/' p_r2_no_such_predicate)"
[[ "$_hx_r2" == *"HARNESS-BLIND: r2 mutant (hx): predicate p_r2_no_such_predicate"* ]] \
  && pass "HX.r2-dispatch: r2_mutant refuses an undefined predicate instead of scoring it caught" \
  || fail "HARNESS-BLIND: HX.r2-dispatch: r2_mutant gave [${_hx_r2:0:160}] for an undefined predicate"
r2_mutant "(b) opt-in comparison inverted"    tierb    's/"\$\{R2_ACCOUNT_TOKENS_OPT_IN\}" == "true"/"\${R2_ACCOUNT_TOKENS_OPT_IN}" != "true"/' p_r2_1
r2_mutant "(c) pre-split stand-in deleted"    presplit 's/^(\s*)for r2n in "\$\{R2_NAMES\[@\]\}"; do export_pair "\$r2n" "\$R2_STANDIN"; done$/$1:/' p_r2_4b
r2_mutant "(d) F3 check reads one token"      tierb    's/^(\s*)for r2n in "\$\{R2_NAMES\[@\]\}"; do$/$1for r2n in "\${R2_NAMES[0]}"; do/' p_r2_3
r2_mutant "(e) narrow loop R2 skip removed"   narrow   's/^(\s*)\[\[ "\$\{k\^\^\}" == \*"\$R2_NAME_STEM"\* \]\] && continue$/$1:/' p_r2_5
r2_mutant "(f) legacy opt-in check deleted"   legacy   's/^(\s*)if \[\[ "\$\{R2_ACCOUNT_TOKENS_OPT_IN\}" == "true" \]\]; then r2_refuse_legacy; fi$/$1:/' p_r2_4a
# (f) and (g) each delete a call site that is ONE line in action.yml; keep them one line.
r2_mutant "(g) S3 input check deleted"        inputs   's/^(\s*)case "\$\{R2_ACCOUNT_TOKENS_OPT_IN:-\}" in true\|false\) ;; \*\) r2_refuse_input ;; esac$/$1:/' p_r2_9
r2_mutant "(h) delivery export loop deleted" tierb    's/^(\s*)for r2n in "\$\{R2_NAMES\[@\]\}"; do export_pair "\$r2n" "\$\(r2_read "\$r2n"\)"; done$/$1:/' p_r2_2
r2_mutant "(i) D1 GAR input check deleted"  inputs   's/^(\s*)case "\$\{GITHUB_APP_RUNTIME_OPT_IN:-\}" in true\|false\) ;; \*\) gar_refuse_input ;; esac$/$1:/' p_gar_1
r2_mutant "(j) D4 alias refusal disarmed"   tierb    's/^(\s*)if \[\[ -n "\$r2_aliased" \]\]; then$/$1if false; then/' p_r2_10
r2_mutant "(k) tier-B R2 skip case-sensitive" tierb  's/"\$\{k\^\^\}" == \*"\$R2_NAME_STEM"/"\$k" == *"\$R2_NAME_STEM"/' p_r2_11
r2_mutant "(l) narrow R2 skip case-sensitive" narrow 's/"\$\{k\^\^\}" == \*"\$R2_NAME_STEM"/"\$k" == *"\$R2_NAME_STEM"/' p_r2_11
r2_mutant "(m) tier-B GAR skip case-sensitive" tierb 's/"\$\{k\^\^\}" == "\$GAR_NAME"/"\$k" == "\$GAR_NAME"/' p_r2_11

# ======================================================================
# GUARD R2-ISOLATED (#13623-B; plan Guards 1-2, rows r2i.1-r2i.12). When a job opts in, the two R2
# tokens come from soleur-r2-account-tokens/prd, read with DP_R2 (the job's
# DOPPLER_TOKEN_R2_ACCOUNT_TOKENS), never from the broad project; every failure of that read is a
# named refusal written before the generic export, so $GITHUB_ENV then holds only the pre-split
# stand-ins (r2i_presplit_only). The broad fixture (cf-soleur-fixture, cf-fixture) and the isolated
# one (ISO_SOL, ISO_R2) carry DISTINCT values, so every row can tell which project was delivered.
# ======================================================================
p_r2i_1() { # opted in, both names in the isolated project: delivered from it, and only from it.
  # Guard 1 harness row: the row cannot judge the source if the two fixtures agree.
  [[ "$ISO_SOL" != cf-soleur-fixture && "$ISO_R2" != cf-fixture && "$ISO_SOL" != "$ISO_R2" ]] \
    || { R2_WHY="cannot distinguish source: the isolated fixture values equal the broad ones"; return 1; }
  r2i_run "$(r2_iso_payload)"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  local n
  for n in CF_API_TOKEN_R2_SOLEUR TF_VAR_cf_api_token_r2_soleur; do
    [[ "$(env_last "$n")" == "$ISO_SOL" ]] || { R2_WHY="$n is not the isolated value"; return 1; }
  done
  for n in CF_API_TOKEN_R2 TF_VAR_cf_api_token_r2; do
    [[ "$(env_last "$n")" == "$ISO_R2" ]] || { R2_WHY="$n is not the isolated value"; return 1; }
  done
  r2_no_fixture cf-soleur-fixture cf-fixture || { R2_WHY="a broad R2 copy: $R2_WHY"; return 1; }
  ! leaked_outside_mask cf-soleur-fixture && ! leaked_outside_mask cf-fixture \
    || { R2_WHY="a broad R2 value was printed outside its mask line"; return 1; }
  r2i_only_in_mask "$ISO_SOL" "$ISO_R2" || return 1
  [[ "$(r2i_iso_calls)" == 1 ]] || { R2_WHY="the isolated project was read $(r2i_iso_calls) times with the exact argv (want 1)"; return 1; }
  [[ ! -s "$LOADER_DIR/calls.inherit" ]] || { R2_WHY="$(head -1 "$LOADER_DIR/calls.inherit") (DP_R2 must be unset after the input checks)"; return 1; }
  said "r2_account_tokens=delivered doppler_token_tf=" || { R2_WHY="no r2_account_tokens=delivered doppler_token_tf="; return 1; }
  ! said "r2_broad_copies=" || { R2_WHY="the notice still carries r2_broad_copies="; return 1; }
}
p_r2i_2() { # opted in, DP_R2 empty: token_missing, no isolated read, nothing but stand-ins.
  r2i_run "$(r2_iso_payload)" "" ""
  r2i_refused r2_account_tokens_token_missing || return 1
  [[ "$(r2i_iso_calls)" == 0 ]] || { R2_WHY="the isolated project was read with an empty token"; return 1; }
  r2i_presplit_only || return 1
}
p_r2i_3() { # the isolated read fails (rc 1; a wrong token): read_failed, stderr in the .err file only, file removed at exit.
  local mode want_target got_target
  for mode in rc wrong-token; do
    if [[ "$mode" == rc ]]; then STUB_R2_RC=1 r2i_run "$(r2_iso_payload)"
    else r2i_run "$(r2_iso_payload)" "" "dp.st.WRONG-R2-FIXTURE"; fi
    r2i_refused r2_account_tokens_read_failed || { R2_WHY="[$mode] $R2_WHY"; return 1; }
    said "verdict=r2_account_tokens_read_failed r2_account_tokens=refused rc=" || { R2_WHY="[$mode] the verdict does not carry rc="; return 1; }
    ! leaked "$R2_STDERR_FIX" || { R2_WHY="[$mode] the isolated download's stderr reached the log"; return 1; }
    # (review round 2 SEC5) a fresh mktemp name, RUNNER_TEMP/r2-err.XXXXXX, never a fixed one.
    want_target="$(cd "$LOADER_DIR" && pwd -P)/r2-err."
    got_target="$(cat "$LOADER_DIR/calls.r2err-target" 2>/dev/null)"
    [[ "$got_target" == "$want_target"?????? && "${got_target#"$want_target"}" =~ ^[A-Za-z0-9]{6}$ ]] \
      || { R2_WHY="[$mode] the download's stderr went to [$got_target], not a fresh RUNNER_TEMP/r2-err.XXXXXX"; return 1; }
    grep -qF -- "$R2_STDERR_FIX" "$LOADER_DIR/calls.r2err-snapshot" 2>/dev/null \
      || { R2_WHY="[$mode] RUNNER_TEMP/r2-err.XXXXXX did not hold the stub's stderr while the step ran"; return 1; }
    [[ ! -e "$got_target" ]] && ! compgen -G "$LOADER_DIR/r2-err.*" >/dev/null \
      || { R2_WHY="[$mode] the .err file outlived the step (no EXIT cleanup)"; return 1; }
    said "cause=unknown " || { R2_WHY="[$mode] an unclassified stderr is not cause=unknown"; return 1; }
    said "$CAUSE_UNKNOWN_FIX" || { R2_WHY="[$mode] cause=unknown lacks its remedy (re-run; re-mint only if Doppler's status page is green)"; return 1; }
    r2i_presplit_only || { R2_WHY="[$mode] $R2_WHY"; return 1; }
  done
}
p_r2i_4() { # one, the other, or neither name in the isolated project: absent, naming exactly the missing ones.
  local spec filter want
  for spec in 'del(.CF_API_TOKEN_R2)|CF_API_TOKEN_R2' \
              'del(.CF_API_TOKEN_R2_SOLEUR)|CF_API_TOKEN_R2_SOLEUR' \
              'del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2)|CF_API_TOKEN_R2_SOLEUR,CF_API_TOKEN_R2'; do
    filter="${spec%%|*}"; want="${spec#*|}"
    r2i_run "$(r2_iso "$filter")"
    r2i_refused r2_account_tokens_absent || { R2_WHY="[$want missing] $R2_WHY"; return 1; }
    said "project=soleur-r2-account-tokens missing=${want} " || { R2_WHY="[$want missing] did not name project=soleur-r2-account-tokens missing=${want}"; return 1; }
    r2i_presplit_only || { R2_WHY="[$want missing] $R2_WHY"; return 1; }
  done
}
p_r2i_5() { # an extra key (or two) in the isolated project: unexpected_keys, names only, nothing delivered.
  local spec filter want
  for spec in '. + {EXTRA_FIXTURE: "r2iso-extra-fixture-one"}|EXTRA_FIXTURE' \
              '. + {EXTRA_FIXTURE_TWO: "r2iso-extra-fixture-two", EXTRA_FIXTURE: "r2iso-extra-fixture-one"}|EXTRA_FIXTURE,EXTRA_FIXTURE_TWO'; do
    filter="${spec%%|*}"; want="${spec#*|}"
    r2i_run "$(r2_iso "$filter")"
    r2i_refused r2_account_tokens_unexpected_keys || { R2_WHY="[$want] $R2_WHY"; return 1; }
    said "keys=${want} " || { R2_WHY="[$want] did not name exactly keys=${want}"; return 1; }
    ! leaked_outside_mask r2iso-extra-fixture-one && ! leaked_outside_mask r2iso-extra-fixture-two \
      || { R2_WHY="[$want] an extra key's VALUE was printed"; return 1; }
    r2i_presplit_only || { R2_WHY="[$want] $R2_WHY"; return 1; }
  done
}
p_r2i_6() { # a non-empty DP_R2 the arm cannot use: token_unrequested, before any Doppler call or env write.
  local spec arm o
  # legacy:true is NOT here: an opted-in job on the legacy arm gets r2_account_tokens_legacy_arm (r2i.16).
  for spec in tierb:false legacy:false narrow:false narrow:true; do
    arm="${spec%%:*}"; o="${spec#*:}"
    case "$arm" in
      tierb)  run_loader "dp.st.TIERB-FIXTURE" "" "" "$(full_payload)" 0 false soleur-infra-privileged "" "$o" "$R2_TOK_FIX" ;;
      legacy) run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}" 0 false soleur-infra-privileged "" "$o" "$R2_TOK_FIX" ;;
      narrow) run_loader "" "dp.st.LEGACY-FIXTURE" "" "$(dc_payload)" 0 false soleur-deploy-channel "dp.st.DEPLOY-FIXTURE" "$o" "$R2_TOK_FIX" ;;
    esac
    r2i_refused r2_account_tokens_token_unrequested || { R2_WHY="[$spec] $R2_WHY"; return 1; }
    r2_no_secrets_call || { R2_WHY="[$spec] a Doppler call ran before the refusal"; return 1; }
    [[ ! -s "$LOADER_DIR/github_env" ]] || { R2_WHY="[$spec] \$GITHUB_ENV was written before the refusal"; return 1; }
  done
}
# 0 when the opted-in run delivered the ISOLATED values for both names.
r2i_iso_delivered() {
  [[ "$(env_last CF_API_TOKEN_R2)" == "$ISO_R2" && "$(env_last TF_VAR_cf_api_token_r2_soleur)" == "$ISO_SOL" ]]
}
R2_BROAD_WARN="::warning title=infra-privileged::verdict=r2_broad_copy_present names="
p_r2i_7() { # opted in: a broad key equal to an ISOLATED value is an alias; a broad R2 copy (by name, any case) only warns.
  r2i_run "$(r2_iso_payload)" "$(r2_payload ". + {R2ISO_ALIAS_FIXTURE: \"$ISO_R2\"}")"
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[alias] rc 0"; return 1; }
  said "verdict=r2_account_tokens_aliased" || { R2_WHY="[alias] no verdict"; return 1; }
  said "aliased=R2ISO_ALIAS_FIXTURE " || { R2_WHY="[alias] did not name exactly aliased=R2ISO_ALIAS_FIXTURE"; return 1; }
  ! said "verdict=r2_broad_copy_present" || { R2_WHY="[alias] warned on a run refused before the warning"; return 1; }
  r2i_presplit_only || { R2_WHY="[alias] $R2_WHY"; return 1; }
  # [one-equal] The broad CF_API_TOKEN_R2_SOLEUR copy EQUALS the isolated one, CF_API_TOKEN_R2 differs: the
  # by-name exclusion holds (rc 0), the isolated values are delivered, ONE r2_broad_copy_present line names
  # both, and the retired r2_broad_copy_differs never prints (the only world where it could).
  r2i_run "$(r2_iso_payload)" "$(r2_payload ". + {CF_API_TOKEN_R2_SOLEUR: \"$ISO_SOL\"}")"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[one-equal] rc=$LOADER_RC"; return 1; }
  [[ "$(grep -cF -- "${R2_BROAD_WARN}CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR " "$LOADER_DIR/stdout" || true)" == 1 ]] \
    || { R2_WHY="[one-equal] want exactly one r2_broad_copy_present warning naming CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR"; return 1; }
  ! said "verdict=r2_broad_copy_differs" || { R2_WHY="[one-equal] the retired r2_broad_copy_differs warning printed"; return 1; }
  r2i_iso_delivered || { R2_WHY="[one-equal] the isolated values were not delivered"; return 1; }
  # [equal] Control: both broad copies equal the isolated ones -> still rc 0 and still warned.
  r2i_run "$(r2_iso_payload)" "$(r2_payload ". + {CF_API_TOKEN_R2_SOLEUR: \"$ISO_SOL\", CF_API_TOKEN_R2: \"$ISO_R2\"}")"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[equal] rc=$LOADER_RC"; return 1; }
  [[ "$(grep -cF -- "${R2_BROAD_WARN}CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR " "$LOADER_DIR/stdout" || true)" == 1 ]] \
    || { R2_WHY="[equal] want exactly one r2_broad_copy_present warning naming CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR"; return 1; }
  r2i_iso_delivered || { R2_WHY="[equal] the isolated values were not delivered"; return 1; }
  # [clean] The post-R2-O4 production state: no broad R2 copy -> delivered, no warning.
  r2i_run "$(r2_iso_payload)" "$(r2_payload 'del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2)')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[clean] rc=$LOADER_RC"; return 1; }
  ! said "verdict=r2_broad_copy_present" || { R2_WHY="[clean] warned with no broad R2 copy present"; return 1; }
  r2i_iso_delivered || { R2_WHY="[clean] the isolated values were not delivered"; return 1; }
  # [lower-equal] A lower-case cf_api_token_r2 equal to the isolated value: excluded by name with the same
  # upper-cased match as the export skip (it is never exported), so it warns and is never refused as an alias.
  r2i_run "$(r2_iso_payload)" "$(r2_payload "del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2) + {cf_api_token_r2: \"$ISO_R2\"}")"
  ! said "verdict=r2_account_tokens_aliased" || { R2_WHY="[lower-equal] refused a lower-case broad copy as an alias"; return 1; }
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[lower-equal] rc=$LOADER_RC"; return 1; }
  [[ "$(grep -cF -- "${R2_BROAD_WARN}cf_api_token_r2 " "$LOADER_DIR/stdout" || true)" == 1 ]] \
    || { R2_WHY="[lower-equal] want exactly one r2_broad_copy_present warning naming exactly cf_api_token_r2"; return 1; }
  ! grep -q '^cf_api_token_r2<<' "$LOADER_DIR/github_env" || { R2_WHY="[lower-equal] cf_api_token_r2 was exported"; return 1; }
  r2i_iso_delivered || { R2_WHY="[lower-equal] the isolated values were not delivered"; return 1; }
  # [renamed-equal] (#13623 Q7) CF_API_TOKEN_R2_OLD equal to the isolated value: its upper-cased name contains
  # the stem, so it is an R2 copy -- never refused as an alias, never exported, named by one warning.
  r2i_run "$(r2_iso_payload)" "$(r2_payload "del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2) + {CF_API_TOKEN_R2_OLD: \"$ISO_R2\"}")"
  ! said "verdict=r2_account_tokens_aliased" || { R2_WHY="[renamed-equal] refused a renamed broad copy as an alias"; return 1; }
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[renamed-equal] rc=$LOADER_RC"; return 1; }
  [[ "$(grep -cF -- "${R2_BROAD_WARN}CF_API_TOKEN_R2_OLD " "$LOADER_DIR/stdout" || true)" == 1 ]] \
    || { R2_WHY="[renamed-equal] want exactly one r2_broad_copy_present warning naming exactly CF_API_TOKEN_R2_OLD"; return 1; }
  ! grep -q '^CF_API_TOKEN_R2_OLD<<' "$LOADER_DIR/github_env" || { R2_WHY="[renamed-equal] CF_API_TOKEN_R2_OLD was exported"; return 1; }
  r2i_iso_delivered || { R2_WHY="[renamed-equal] the isolated values were not delivered"; return 1; }
}
p_r2i_8() { # not opted in: always withheld, never reads the isolated project; a non-empty broad R2 copy (any case) is named by a warning.
  # <jq filter on full_payload>|<world>|<exact names= list in sorted key order, empty = no warning>|<value
  # that must be nowhere in $GITHUB_ENV>|<KEY=value,... that MUST be exported, plain and TF_VAR_>. (#13623
  # Q7) A copy is any key whose upper-cased name contains CF_API_TOKEN_R2: lower, renamed (_OLD) and tfvar
  # (TF_VAR_) are copies, never exported; absent carries three keys WITHOUT the stem (the recorded residual:
  # exported, and with want empty, no warning), which pin both ends of the stem: CF_API_TOKEN_RW_NEARMISS
  # holds the stem minus its last character (mutant w14 truncates the stem to that), XF_API_TOKEN_R2_NEARMISS
  # the stem minus its first (mutant w14l). empty holds an empty-valued copy
  # (not named) and an unrelated empty-valued key (mutant w16: an empty value in the compared set would
  # alias it); mixed names exactly the non-empty copies. (#13909) dot is a stem key whose name holds a
  # character outside [A-Za-z0-9_]: the warning names it sanitised to `?` (mutant w17). nl-only holds a copy
  # of only "\n": named by the warning (raw non-empty), but normalised to "" BEFORE the empty filter, so the
  # unrelated empty key is not its alias (mutant ord1 filters first).
  local spec filter world want fix must kv ek ev
  for spec in \
    '.|present|CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR|' \
    'del(.CF_API_TOKEN_R2)|partial|CF_API_TOKEN_R2_SOLEUR|' \
    'del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2) + {CF_R2_NEARMISS: "r2-nearmiss-fixture", CF_API_TOKEN_RW_NEARMISS: "r2-rw-nearmiss-fixture", XF_API_TOKEN_R2_NEARMISS: "r2-left-nearmiss-fixture"}|absent|||CF_R2_NEARMISS=r2-nearmiss-fixture,CF_API_TOKEN_RW_NEARMISS=r2-rw-nearmiss-fixture,XF_API_TOKEN_R2_NEARMISS=r2-left-nearmiss-fixture' \
    'del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2) + {cf_api_token_r2: "r2-lower-fixture"}|lower|cf_api_token_r2|r2-lower-fixture' \
    'del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2) + {CF_API_TOKEN_R2_OLD: "r2-renamed-fixture"}|renamed|CF_API_TOKEN_R2_OLD|r2-renamed-fixture' \
    'del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2) + {TF_VAR_cf_api_token_r2: "r2-tfvar-fixture"}|tfvar|TF_VAR_cf_api_token_r2|r2-tfvar-fixture' \
    '. + {CF_API_TOKEN_R2: "", cf_api_token_r2: "r2-lower-fixture"}|mixed|CF_API_TOKEN_R2_SOLEUR,cf_api_token_r2|r2-lower-fixture' \
    'del(.CF_API_TOKEN_R2_SOLEUR) + {CF_API_TOKEN_R2: "", UNRELATED_EMPTY_FIXTURE: ""}|empty||' \
    'del(.CF_API_TOKEN_R2_SOLEUR) + {CF_API_TOKEN_R2: "\n", UNRELATED_EMPTY_FIXTURE: ""}|nl-only|CF_API_TOKEN_R2|' \
    'del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2) + {"CF_API_TOKEN_R2.X": "r2-dot-fixture"}|dot|CF_API_TOKEN_R2?X|r2-dot-fixture'; do
    IFS='|' read -r filter world want fix must <<<"$spec"
    r2_run false "$(r2_payload "$filter")"
    [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[$world] rc=$LOADER_RC"; return 1; }
    said "r2_account_tokens=withheld doppler_token_tf=" || { R2_WHY="[$world] no r2_account_tokens=withheld doppler_token_tf="; return 1; }
    ! said "r2_broad_copies=" || { R2_WHY="[$world] the notice still carries r2_broad_copies="; return 1; }
    if [[ -n "$want" ]]; then
      [[ "$(grep -cF -- "${R2_BROAD_WARN}${want} " "$LOADER_DIR/stdout" || true)" == 1 ]] \
        || { R2_WHY="[$world] want exactly one r2_broad_copy_present warning naming exactly ${want}"; return 1; }
    else
      ! said "verdict=r2_broad_copy_present" || { R2_WHY="[$world] warned with no non-empty broad R2 copy"; return 1; }
    fi
    [[ "$(r2i_iso_calls)" == 0 ]] || { R2_WHY="[$world] a non-opted job read the isolated project"; return 1; }
    r2_standin || { R2_WHY="[$world] $R2_WHY"; return 1; }
    if [[ -n "$fix" ]]; then r2_no_fixture "$fix" || { R2_WHY="[$world] $R2_WHY"; return 1; }; fi
    for kv in ${must//,/ }; do
      ek="${kv%%=*}"; ev="${kv#*=}"
      [[ "$(env_last "$ek" || true)" == "$ev" && "$(env_last "TF_VAR_${ek,,}" || true)" == "$ev" ]] \
        || { R2_WHY="[$world] $ek (no stem) was not exported as itself and TF_VAR_${ek,,}"; return 1; }
    done
  done
}
p_r2i_9() { # Guard 2 Must-PASS: the metadata the CLI injects is filtered, never an unexpected key, never exported.
  r2i_run "$(r2_iso '. + {DOPPLER_PROJECT: "r2iso-meta-project", DOPPLER_CONFIG: "r2iso-meta-config", DOPPLER_ENVIRONMENT: "r2iso-meta-env"}')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  ! said "r2_account_tokens_unexpected_keys" || { R2_WHY="a metadata key tripped unexpected_keys"; return 1; }
  r2_no_fixture r2iso-meta-project r2iso-meta-config r2iso-meta-env || return 1
  said "r2_account_tokens=delivered" || { R2_WHY="not delivered"; return 1; }
}
p_r2i_10() { # Guard 1 Must-PASS: reverse key order, a META key, a multi-line value: masked per line, delivered whole.
  local ml=$'r2iso-ml-line-one\nr2iso-ml-line-two'
  r2i_run "$("$REAL_JQ" -cn --arg r "$ml" --arg s "$ISO_SOL" '{CF_API_TOKEN_R2: $r, DOPPLER_CONFIG: "prd", CF_API_TOKEN_R2_SOLEUR: $s}')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  r2i_only_in_mask r2iso-ml-line-one r2iso-ml-line-two "$ISO_SOL" || return 1
  [[ "$(env_last CF_API_TOKEN_R2)" == "$ml" && "$(env_last TF_VAR_cf_api_token_r2)" == "$ml" ]] \
    || { R2_WHY="the multi-line value was not delivered whole"; return 1; }
}
# (review round 3 SHAPE-REMEDY) every shape=invalid refusal names its action.
SHAPE_FIX_TEXT="Fix: re-run once; if it repeats, the Doppler CLI or API output changed: pin or upgrade the CLI."
r2i_shape_refused() { # <fixture needle> — read_failed shape=invalid, no fixture byte anywhere
  r2i_refused r2_account_tokens_read_failed || return 1
  said "shape=invalid" || { R2_WHY="no shape=invalid"; return 1; }
  said "shape=invalid — soleur-r2-account-tokens/prd did not return a JSON object of string values. Nothing was printed or delivered. $SHAPE_FIX_TEXT" \
    || { R2_WHY="the shape=invalid refusal does not name its remedy"; return 1; }
  ! leaked "$1" || { R2_WHY="a byte of the malformed payload reached the log (jq echoed its input)"; return 1; }
  r2_no_fixture "$1" || return 1
  r2i_presplit_only || return 1
}
p_r2i_11() { # a top-level JSON string: refused before any jq call that could echo it.
  r2i_run '"r2iso-toplevel-string-fixture"'
  r2i_shape_refused r2iso-toplevel-string-fixture
}
p_r2i_12() { # a nested-object value (the string-only mask loop would skip it): refused by shape.
  r2i_run "$("$REAL_JQ" -cn --arg r "$ISO_R2" '{CF_API_TOKEN_R2_SOLEUR: {v: "r2iso-nested-fixture"}, CF_API_TOKEN_R2: $r}')"
  r2i_shape_refused r2iso-nested-fixture
}
# ---- review round 2 (#13623-B / #13626 fix round): r2i.13-r2i.17, sh.1-sh.2, an.5 ----
# r2i.13 (SEC1): DP_R2 leaves the environment before the FIRST child. Shims for mktemp (the first
# child the body runs), jq and openssl sit in front of LOADER_PATH, log whether DP_R2 reached them,
# and exec the real binary. The shim log must show each ran (non-vacuity) and none saw DP_R2.
INHERIT_BIN="$WORK/inheritbin"
INHERIT_LOG="$WORK/inherit.log"
assert_fixture_dir "$WORK"
mkdir -p "$INHERIT_BIN"
for _ib in mktemp:"$(command -v mktemp)" jq:"$REAL_JQ" openssl:"$REAL_OPENSSL"; do
  printf '#!%s -p\nif [[ -n "${DP_R2+x}" ]]; then s=SET; else s=unset; fi\nprintf "%%s %%s\\n" %q "$s" >> %q\nexec %q "$@"\n' \
    "$_stub_bash" "${_ib%%:*}" "$INHERIT_LOG" "${_ib#*:}" > "$INHERIT_BIN/${_ib%%:*}"
  chmod +x "$INHERIT_BIN/${_ib%%:*}"
done
p_r2i_13() { # opted in with a token: no child process of the load body inherits DP_R2.
  assert_fixture_dir "$WORK"
  : > "$INHERIT_LOG"
  LOADER_PATH="$INHERIT_BIN:$LOADER_PATH" r2i_run "$(r2_iso_payload)"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  local b
  for b in mktemp jq openssl; do
    grep -q "^$b " "$INHERIT_LOG" || { R2_WHY="the $b shim never ran (the row would be vacuous)"; return 1; }
  done
  ! grep -q ' SET$' "$INHERIT_LOG" || { R2_WHY="DP_R2 reached $(grep ' SET$' "$INHERIT_LOG" | head -1 | cut -d' ' -f1)"; return 1; }
  [[ ! -s "$LOADER_DIR/calls.inherit" ]] || { R2_WHY="$(head -1 "$LOADER_DIR/calls.inherit")"; return 1; }
}
p_r2i_14() { # SEC2: a 2-document stream is refused whole, in either order; nothing exported.
  r2i_run "\"r2iso-twodoc-string-fixture\" $(r2_iso_payload)"
  r2i_shape_refused r2iso-twodoc-string-fixture || { R2_WHY="[string first] $R2_WHY"; return 1; }
  # (review round 3 TD-A) object first: `.[0]` alone would judge only the valid object, so this leg
  # is what the `length == 1` clause is for.
  r2i_run "$(r2_iso_payload) \"r2iso-twodoc-trailing-fixture\""
  r2i_shape_refused r2iso-twodoc-trailing-fixture || { R2_WHY="[object first] $R2_WHY"; return 1; }
}
CAUSE_AUTH_FIX="Fix: re-mint DOPPLER_TOKEN_R2_ACCOUNT_TOKENS (the read token gha-r2-account-tokens) and update the environment secret."
CAUSE_NETWORK_FIX="Fix: re-run the job once before re-minting anything; if it repeats, check Doppler's status page."
CAUSE_UNKNOWN_FIX="Fix: re-run once; if it repeats and Doppler's status page is green, re-mint DOPPLER_TOKEN_R2_ACCOUNT_TOKENS (the read token gha-r2-account-tokens)."
p_r2i_15() { # OBS-P2/Q2: read_failed carries an INFERRED cause= and its own remedy; the stderr is never printed.
  local spec want err fix
  # (review round 3 CAUSE) a status code is a whole number in the CLI's `HTTP <code>` form: an IPv6
  # group (4401) or a port (:40130) inside a network error is NOT auth; 500, 504 and 429 are network.
  for spec in "auth|Doppler Error: Invalid Auth token ${R2_STDERR_FIX}|$CAUSE_AUTH_FIX" \
              "auth|Doppler Error: Request failed with HTTP 401 ${R2_STDERR_FIX}|$CAUSE_AUTH_FIX" \
              "network|Doppler Error: dial tcp 127.0.0.1:9: connect: connection refused ${R2_STDERR_FIX}|$CAUSE_NETWORK_FIX" \
              "network|Doppler Error: dial tcp [2606:4700:4401::ac40:9b29]:443: connect: network is unreachable ${R2_STDERR_FIX}|$CAUSE_NETWORK_FIX" \
              "network|Doppler Error: read tcp 10.1.0.4:40130->104.18.0.1:443: read: connection reset by peer ${R2_STDERR_FIX}|$CAUSE_NETWORK_FIX" \
              "network|Doppler Error: Request failed with HTTP 500 ${R2_STDERR_FIX}|$CAUSE_NETWORK_FIX" \
              "network|Doppler Error: Request failed with HTTP 504 ${R2_STDERR_FIX}|$CAUSE_NETWORK_FIX" \
              "network|Doppler Error: Rate limit exceeded ${R2_STDERR_FIX}|$CAUSE_NETWORK_FIX"; do
    want="${spec%%|*}"; err="${spec#*|}"; fix="${err#*|}"; err="${err%%|*}"
    STUB_R2_RC=1 STUB_R2_STDERR="$err" r2i_run "$(r2_iso_payload)"
    r2i_refused r2_account_tokens_read_failed || { R2_WHY="[$want] $R2_WHY"; return 1; }
    said "rc=1 cause=${want} " || { R2_WHY="[$want] no rc=1 cause=${want} for [${err%% "$R2_STDERR_FIX"}]"; return 1; }
    said "$fix" || { R2_WHY="[$want] the remedy is not the ${want} one"; return 1; }
    ! leaked "$R2_STDERR_FIX" || { R2_WHY="[$want] the download's stderr reached the log"; return 1; }
    r2i_presplit_only || { R2_WHY="[$want] $R2_WHY"; return 1; }
  done
  r2i_run ""  # rc 0 with an empty payload
  r2i_refused r2_account_tokens_read_failed || { R2_WHY="[empty] $R2_WHY"; return 1; }
  said "rc=0 cause=empty " || { R2_WHY="[empty] no rc=0 cause=empty"; return 1; }
  r2i_presplit_only || { R2_WHY="[empty] $R2_WHY"; return 1; }
}
p_r2i_16() { # Q1: opted in + R2 token on the LEGACY arm -> legacy_arm (its remedy), not token_unrequested.
  run_loader "" "dp.st.LEGACY-FIXTURE" "" "{}" 0 false soleur-infra-privileged "" true "$R2_TOK_FIX"
  r2i_refused r2_account_tokens_legacy_arm || return 1
  ! said "r2_account_tokens_token_unrequested" || { R2_WHY="token_unrequested pre-empted the legacy_arm verdict"; return 1; }
  said "DOPPLER_TOKEN_INFRA_PRIVILEGED is empty in this job" || { R2_WHY="the legacy_arm remedy is missing"; return 1; }
  r2_no_secrets_call || { R2_WHY="a Doppler call ran before the refusal"; return 1; }
}
p_r2i_18() { # (#13623 Q7, test-design F3) the warning prints before the DOPPLER_TOKEN_TF refusals.
  r2i_run "$(r2_iso_payload)" "$(r2_payload 'del(.DOPPLER_TOKEN_TF) + {DTF_EMPTY_FIXTURE: ""}')" "$R2_TOK_FIX" true
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="rc 0, want doppler_token_tf_absent"; return 1; }
  said "verdict=doppler_token_tf_absent" || { R2_WHY="no doppler_token_tf_absent verdict"; return 1; }
  [[ "$(grep -cF -- "${R2_BROAD_WARN}CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR " "$LOADER_DIR/stdout" || true)" == 1 ]] \
    || { R2_WHY="want exactly one r2_broad_copy_present warning naming CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR"; return 1; }
  # [dtf-aliased] (#13909) the run stops at doppler_token_tf_aliased: the warning still prints, once.
  r2i_run "$(r2_iso_payload)" "$(r2_payload '. + {DTF_ALIAS_FIXTURE: .DOPPLER_TOKEN_TF}')" "$R2_TOK_FIX" true
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[dtf-aliased] rc 0, want doppler_token_tf_aliased"; return 1; }
  said "verdict=doppler_token_tf_aliased" || { R2_WHY="[dtf-aliased] no doppler_token_tf_aliased verdict"; return 1; }
  [[ "$(grep -cF -- "${R2_BROAD_WARN}CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR " "$LOADER_DIR/stdout" || true)" == 1 ]] \
    || { R2_WHY="[dtf-aliased] want exactly one r2_broad_copy_present warning naming CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR"; return 1; }
}
p_r2i_19() { # (#13909) a trailing newline on either side: the export's `$(...)` strips it, so the alias
  # check compares without it. [alias-nl] a stemless broad key holds the isolated value plus "\n\n" (mutant
  # nl1: the candidate kept raw; nl5: only one newline stripped); [iso-nl] the isolated value carries a "\n"
  # and the stemless key does not (mutant nl2: the compared set kept raw). Each is refused by NAME, nothing
  # but pre-split lines written.
  local w iso broad
  for w in alias-nl iso-nl; do
    if [[ "$w" == alias-nl ]]; then
      iso="$(r2_iso_payload)"; broad="$(r2_payload ". + {R2ISO_NL_ALIAS_FIXTURE: \"$ISO_R2\\n\\n\"}")"
    else
      iso="$(r2_iso '.CF_API_TOKEN_R2 += "\n"')"; broad="$(r2_payload ". + {R2ISO_NL_ALIAS_FIXTURE: \"$ISO_R2\"}")"
    fi
    r2i_run "$iso" "$broad"
    [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[$w] rc 0"; return 1; }
    said "verdict=r2_account_tokens_aliased" || { R2_WHY="[$w] no verdict"; return 1; }
    said "aliased=R2ISO_NL_ALIAS_FIXTURE " || { R2_WHY="[$w] did not name exactly aliased=R2ISO_NL_ALIAS_FIXTURE"; return 1; }
    r2i_presplit_only || { R2_WHY="[$w] $R2_WHY"; return 1; }
  done
}
p_r2i_17() { # AN-F8: R2 opt-in + R2 token + doppler-token-tf true: everything delivered, one notice says so.
  r2i_run "$(r2_iso_payload)" "$(full_payload | "$REAL_JQ" -c --arg t "$DTF_FIX" '.DOPPLER_TOKEN_TF = $t')" "$R2_TOK_FIX" true
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  local line f n
  line="$(grep -F '::notice title=infra-privileged::source=tier_b ' "$LOADER_DIR/stdout" || true)"
  [[ -n "$line" && "$line" != *$'\n'* ]] || { R2_WHY="want exactly one source=tier_b notice"; return 1; }
  for f in r2_account_tokens=delivered doppler_token_tf=delivered; do
    [[ " $line " == *" $f "* ]] || { R2_WHY="the final notice lacks $f"; return 1; }
  done
  [[ "$line" != *"r2_broad_copies="* ]] || { R2_WHY="the final notice still carries r2_broad_copies="; return 1; }
  for n in CF_API_TOKEN_R2_SOLEUR TF_VAR_cf_api_token_r2_soleur; do
    [[ "$(env_last "$n")" == "$ISO_SOL" ]] || { R2_WHY="$n is not the isolated value"; return 1; }
  done
  for n in CF_API_TOKEN_R2 TF_VAR_cf_api_token_r2; do
    [[ "$(env_last "$n")" == "$ISO_R2" ]] || { R2_WHY="$n is not the isolated value"; return 1; }
  done
  for n in DOPPLER_TOKEN_TF TF_VAR_doppler_token_tf; do
    [[ "$(env_last "$n")" == "$DTF_FIX" ]] || { R2_WHY="$n is not the real DOPPLER_TOKEN_TF fixture"; return 1; }
  done
  r2i_only_in_mask "$ISO_SOL" "$ISO_R2" "$DTF_FIX" || return 1
}
# sh.1 / sh.2 (SEC3): a non-object payload on the broad and narrow arms is refused BEFORE any jq call
# that could print it (jq quotes bad input in its error message); nothing past the pre-split lines.
p_sh_1() {
  run_loader "dp.st.TIERB-FIXTURE" "" "" '"shp-broad-string-fixture"'
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="rc 0"; return 1; }
  said "verdict=privileged_read_failed shape=invalid " || { R2_WHY="no privileged_read_failed shape=invalid"; return 1; }
  said "Nothing was printed or exported. $SHAPE_FIX_TEXT" || { R2_WHY="the shape=invalid refusal does not name its remedy"; return 1; }
  ! leaked shp-broad-string-fixture || { R2_WHY="the payload value reached the step output"; return 1; }
  r2i_presplit_only || return 1
}
p_sh_2() {
  STUB_DEPLOY_PAYLOAD="" run_loader "" "" "" '"shp-narrow-string-fixture"' 0 false soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="rc 0"; return 1; }
  said "verdict=deploy_channel_read_failed shape=invalid " || { R2_WHY="no deploy_channel_read_failed shape=invalid"; return 1; }
  said "Nothing was printed or exported. $SHAPE_FIX_TEXT" || { R2_WHY="the shape=invalid refusal does not name its remedy"; return 1; }
  ! leaked shp-narrow-string-fixture || { R2_WHY="the payload value reached the step output"; return 1; }
  r2i_presplit_only || return 1
}
# an.5 (AN-F5): the "exporting DOPPLER_-prefixed keys as SECRETS" notice names only keys the generic
# export really exports: never DOPPLER_TOKEN_TF (withheld or delivered by its own rule).
AN5_NOTICE="exporting DOPPLER_-prefixed keys as SECRETS (not CLI config): "
an5_list() { grep -F -- "$AN5_NOTICE" "$LOADER_DIR/stdout" | sed 's/.*(not CLI config): //; s/\. If Doppler has added.*//' || true; }
p_an_5() {
  r2_run false "$(r2_payload '. + {DOPPLER_NEWCFG_FIXTURE: "an5-new-config-fixture"}')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[new key] rc=$LOADER_RC"; return 1; }
  [[ "$(an5_list)" == DOPPLER_NEWCFG_FIXTURE ]] || { R2_WHY="[new key] the notice lists [$(an5_list)], want exactly DOPPLER_NEWCFG_FIXTURE"; return 1; }
  local o
  for o in false true; do
    run_loader "dp.st.TIERB-FIXTURE" "" "" "$(full_payload)" 0 false soleur-infra-privileged "" false "" "$o"
    [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[dtf opt-in=$o] rc=$LOADER_RC"; return 1; }
    ! said "$AN5_NOTICE" || { R2_WHY="[dtf opt-in=$o] the notice names [$(an5_list)] although the generic export exports none of them"; return 1; }
  done
  STUB_DEPLOY_PAYLOAD="" run_loader "" "" "" "$(dc_payload | "$REAL_JQ" -c --arg t "$DTF_FIX" '. + {DOPPLER_TOKEN_TF: $t}')" 0 false soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[narrow] rc=$LOADER_RC"; return 1; }
  ! said "$AN5_NOTICE" || { R2_WHY="[narrow] the notice names [$(an5_list)]"; return 1; }
}
# cl.1 (review round 3 CLASS / ERRFILES): the broad and narrow read failures carry the same inferred
# cause= as the R2 read (one read_cause), with that cause's remedy naming THEIR token; each arm's stderr
# went to a fresh RUNNER_TEMP/<arm>-err.XXXXXX that is gone after the step; the stderr is never printed.
p_cl_1() {
  local want_target got_target
  EXTRA_ENV=("STUB_DOWNLOAD_STDERR=Doppler Error: dial tcp [2606:4700:4401::ac40:9b29]:443: connect: network is unreachable $F1_FIX")
  run_loader "dp.st.TIERB-FIXTURE" "" "" "$(full_payload)" 1
  EXTRA_ENV=()
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[broad] rc 0"; return 1; }
  said "verdict=privileged_read_failed rc=1 cause=network — " || { R2_WHY="[broad] no privileged_read_failed rc=1 cause=network"; return 1; }
  said "Fix: re-run the job once before re-minting anything" || { R2_WHY="[broad] cause=network lacks its remedy"; return 1; }
  ! leaked "$F1_FIX" || { R2_WHY="[broad] the download's stderr reached the log"; return 1; }
  EXTRA_ENV=("STUB_DOWNLOAD_STDERR=Doppler Error: Invalid Auth token $F1_FIX")
  run_loader "dp.st.TIERB-FIXTURE" "" "" "$(full_payload)" 1
  EXTRA_ENV=()
  said "verdict=privileged_read_failed rc=1 cause=auth — " || { R2_WHY="[broad] no privileged_read_failed rc=1 cause=auth"; return 1; }
  said "Fix: re-mint DOPPLER_TOKEN_INFRA_PRIVILEGED and update the environment secret." || { R2_WHY="[broad] cause=auth does not name DOPPLER_TOKEN_INFRA_PRIVILEGED"; return 1; }
  STUB_EXPECT_DEPLOY_TOKEN=dp.st.OTHER-DEPLOY-FIXTURE run_loader "" "" "" "$(dc_payload)" 0 false soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[narrow] rc 0"; return 1; }
  said "verdict=deploy_channel_read_failed rc=1 cause=auth — " || { R2_WHY="[narrow] no deploy_channel_read_failed rc=1 cause=auth"; return 1; }
  said "Fix: re-mint DOPPLER_TOKEN_DEPLOY_CHANNEL and update the environment secret." || { R2_WHY="[narrow] cause=auth does not name DOPPLER_TOKEN_DEPLOY_CHANNEL"; return 1; }
  ! leaked "Invalid Auth token (unauthorized)" || { R2_WHY="[narrow] the download's stderr reached the log"; return 1; }
  want_target="$(cd "$LOADER_DIR" && pwd -P)/deploy-channel-err."
  got_target="$(cat "$LOADER_DIR/calls.dcerr-target" 2>/dev/null)"
  [[ "$got_target" == "$want_target"?????? && "${got_target#"$want_target"}" =~ ^[A-Za-z0-9]{6}$ ]] \
    || { R2_WHY="[narrow] the download's stderr went to [$got_target], not a fresh RUNNER_TEMP/deploy-channel-err.XXXXXX"; return 1; }
  [[ ! -e "$got_target" ]] && ! compgen -G "$LOADER_DIR/deploy-channel-*" >/dev/null \
    || { R2_WHY="[narrow] the stderr file outlived the step"; return 1; }
}
# an.6 (review round 3 QUAL): a failing staleness probe is a NAMED verdict, not a bare `set -e` exit. A jq
# shim fails only the probe's program (the one called with `--arg dtf`) and runs every other jq call.
PROBEFAIL_BIN="$WORK/probefailbin"
assert_fixture_dir "$WORK"
mkdir -p "$PROBEFAIL_BIN"
printf '#!%s -p\nfor a in "$@"; do [[ "$a" != dtf ]] || exit 5; done\nexec %q "$@"\n' "$_stub_bash" "$REAL_JQ" > "$PROBEFAIL_BIN/jq"
chmod +x "$PROBEFAIL_BIN/jq"
p_an_6() {
  local o
  LOADER_PATH="$PROBEFAIL_BIN:$LOADER_PATH" run_loader "dp.st.TIERB-FIXTURE" "" "" "$(full_payload)"
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[broad] rc 0 with a failing probe"; return 1; }
  said "verdict=doppler_key_probe_failed — the DOPPLER_-prefixed key probe (unknown_doppler_keys) failed on soleur-infra-privileged/prd" \
    || { R2_WHY="[broad] no doppler_key_probe_failed verdict naming soleur-infra-privileged (rc=$LOADER_RC)"; return 1; }
  r2i_presplit_only || { R2_WHY="[broad] $R2_WHY"; return 1; }
  STUB_DEPLOY_PAYLOAD="" LOADER_PATH="$PROBEFAIL_BIN:$LOADER_PATH" run_loader "" "" "" "$(dc_payload)" 0 false soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="[narrow] rc 0 with a failing probe"; return 1; }
  said "verdict=doppler_key_probe_failed — the DOPPLER_-prefixed key probe (unknown_doppler_keys) failed on soleur-deploy-channel/prd" \
    || { R2_WHY="[narrow] no doppler_key_probe_failed verdict naming soleur-deploy-channel (rc=$LOADER_RC)"; return 1; }
}

r2_row p_r2i_1  "r2i.1: opted in, both names in soleur-r2-account-tokens -> all four names carry the ISOLATED values, no broad copy anywhere, masked, exact argv + token, DP_R2 not inherited, notice delivered"
r2_row p_r2i_2  "r2i.2: opted in, DP_R2 empty -> r2_account_tokens_token_missing, no isolated read, only stand-ins in \$GITHUB_ENV"
r2_row p_r2i_3  "r2i.3: isolated read fails (rc 1; wrong token) -> r2_account_tokens_read_failed rc= cause=unknown, stderr only in a fresh RUNNER_TEMP/r2-err.XXXXXX, removed at exit"
r2_row p_r2i_4  "r2i.4: one/other/neither name in the isolated project -> r2_account_tokens_absent project=soleur-r2-account-tokens missing=<exact>, nothing delivered"
r2_row p_r2i_5  "r2i.5: extra key(s) in the isolated project -> r2_account_tokens_unexpected_keys keys=<exact names>, no value printed, nothing but stand-ins written"
r2_row p_r2i_6  "r2i.6: a non-empty DP_R2 without a usable opt-in (Tier-B false, legacy false, narrow either way) -> r2_account_tokens_token_unrequested before any Doppler call or env write"
r2_row p_r2i_7  "r2i.7: a broad key equal to an isolated value -> r2_account_tokens_aliased, no warning; a broad R2 copy (one-equal, equal, lower-case equal, CF_API_TOKEN_R2_OLD equal) -> rc 0, isolated values delivered, exactly one r2_broad_copy_present warning, the copy never exported, never r2_broad_copy_differs; no broad copy -> no warning"
r2_row p_r2i_8  "r2i.8: not opted in -> r2_account_tokens=withheld, no r2_broad_copies= field, r2_broad_copy_present names exactly the non-empty keys whose upper-cased name contains CF_API_TOKEN_R2, sorted (present, partial, lower, renamed, tfvar, mixed; dot names CF_API_TOKEN_R2.X as CF_API_TOKEN_R2?X), never exported, and nothing else (absent: three stemless keys, CF_API_TOKEN_RW_NEARMISS and XF_API_TOKEN_R2_NEARMISS among them, exported plain and TF_VAR_, no warning; empty, with an unrelated empty key not aliased; nl-only, a copy of only a newline named, an unrelated empty key not aliased), isolated project never read"
r2_row p_r2i_9  "r2i.9: DOPPLER_PROJECT/CONFIG/ENVIRONMENT in the isolated payload are filtered, never unexpected, never exported"
r2_row p_r2i_10 "r2i.10: reverse key order + META + a multi-line isolated value -> masked per line, delivered whole"
r2_row p_r2i_11 "r2i.11: a top-level JSON string isolated payload -> r2_account_tokens_read_failed shape=invalid, no fixture byte anywhere"
r2_row p_r2i_12 "r2i.12: a nested-object isolated value -> r2_account_tokens_read_failed shape=invalid, no fixture byte anywhere"
r2_row p_r2i_13 "r2i.13: DP_R2 is out of the environment before the first child: no mktemp, jq, openssl or doppler call inherits it"
r2_row p_r2i_14 "r2i.14: a 2-document isolated payload (string then object, object then string) -> shape=invalid, the string never printed, nothing exported"
r2_row p_r2i_15 "r2i.15: read_failed names an inferred cause= (auth incl. HTTP 401; network incl. an IPv6 4401 group, a :40130 port, HTTP 500/504, rate limit; empty) with that cause's remedy, the stderr never printed"
r2_row p_r2i_16 "r2i.16: opted in + R2 token on the legacy arm -> r2_account_tokens_legacy_arm with its remedy, not token_unrequested"
r2_row p_r2i_17 "r2i.17: r2-account-tokens + R2 token + doppler-token-tf -> one notice with r2_account_tokens=delivered doppler_token_tf=delivered and no r2_broad_copies=, all three real values exported and masked"
r2_row p_r2i_18 "r2i.18: r2 + doppler-token-tf opted in, broad payload without DOPPLER_TOKEN_TF (an unrelated empty key present) -> doppler_token_tf_absent; with a DOPPLER_TOKEN_TF alias -> doppler_token_tf_aliased; each with one r2_broad_copy_present warning (printed before that refusal) naming CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR"
r2_row p_r2i_19 "r2i.19: opted in, two trailing newlines on the stemless broad key, or one on the isolated value -> r2_account_tokens_aliased naming the key, nothing but pre-split lines written"
r2_row p_sh_1   "sh.1: a JSON-string broad payload -> privileged_read_failed shape=invalid before any jq call, the value never printed"
r2_row p_sh_2   "sh.2: a JSON-string narrow payload -> deploy_channel_read_failed shape=invalid before any jq call, the value never printed"
r2_row p_an_5   "an.5: the DOPPLER_-prefixed SECRETS notice names a new config key and never DOPPLER_TOKEN_TF (Tier-B either opt-in, narrow)"
r2_row p_an_6   "an.6: a failing DOPPLER_-prefixed key probe is the named doppler_key_probe_failed refusal (broad, narrow), nothing exported"
r2_row p_cl_1   "cl.1: broad and narrow read failures carry the shared inferred cause= with their own token's remedy; each stderr went to a fresh mktemp file, gone after the step"

# HX.r2-row (review round 2 TD-F1): r2_row decides every r2/r2i/dtf row, so it must be able to fail.
# Driven in a subshell on a predicate that returns 1, so its fail() cannot touch the real ledger:
# the subshell must print exactly one [FAIL] line for the probe, no [ok] line, and grow FAILURES by one.
p_hx_returns_1() { R2_WHY="hx-probe-why"; return 1; }
_hx_row="$(_f0=${#FAILURES[@]}; _p0=$PASSES; r2_row p_hx_returns_1 "HX.r2-row probe"; printf 'DELTA_F=%s DELTA_P=%s\n' "$(( ${#FAILURES[@]} - _f0 ))" "$(( PASSES - _p0 ))")"
[[ "$(grep -cxF '[FAIL] HX.r2-row probe -- hx-probe-why' <<<"$_hx_row")" == 1 && "$_hx_row" != *"[ok] HX.r2-row probe"* \
   && "$_hx_row" == *"DELTA_F=1 DELTA_P=0"* ]] \
  && pass "HX.r2-row: r2_row records a predicate that returns 1 as exactly one failure, never a pass" \
  || fail "HARNESS-BLIND: HX.r2-row: r2_row gave [${_hx_row:0:200}] for a predicate that returns 1"

# Guard 1 harness row: the isolated fixture made equal to the broad one, r2i.1 must refuse to pass.
_hx_r2i="$(ISO_SOL=cf-soleur-fixture ISO_R2=cf-fixture; R2_WHY=""; p_r2i_1 && echo GREEN; echo "$R2_WHY")"
[[ "$_hx_r2i" == *"cannot distinguish source"* ]] \
  && pass "HX.r2i-source: r2i.1 refuses to pass when the isolated and broad fixtures agree" \
  || fail "HARNESS-BLIND: HX.r2i-source: r2i.1 gave [${_hx_r2i:0:160}] with equal fixtures"
# Guard 2 harness row: a stub that ignores DOPPLER_TOKEN serves the wrong-token read, so r2i.3 must red.
_hx_r2i="$(STUB_R2_IGNORE_TOKEN=1; R2_WHY=""; p_r2i_3 && echo GREEN; echo "$R2_WHY")"
[[ "$_hx_r2i" != GREEN* && "$_hx_r2i" == *"[wrong-token]"* ]] \
  && pass "HX.r2i-stubtoken: r2i.3 reds when the stub ignores the token (the token check is what it measures)" \
  || fail "HARNESS-BLIND: HX.r2i-stubtoken: r2i.3 gave [${_hx_r2i:0:160}] with a token-blind stub"

# ======================================================================
# GUARD DTF (#13626; plan Guard 3, rows dtf.0-dtf.8). DOPPLER_TOKEN_TF and TF_VAR_doppler_token_tf
# carry the real value only in a job with doppler-token-tf: true on the Tier-B arm. Every other job
# -- every arm -- ends with the inert stand-in as the LAST $GITHUB_ENV value of both names, so a
# prd_terraform plant cannot win under --preserve-env (the Guard 8 precedence model).
# ======================================================================
DTF_RUNBOOK_TITLE="DOPPLER_TOKEN_TF: withheld by default (#13626)"
dtf_payload() { full_payload | "$REAL_JQ" -c --arg t "$DTF_FIX" ".DOPPLER_TOKEN_TF = \$t | ${1:-.}"; }
dtf_run() { # <dtf-optin> <payload> [infra] [legacy] [project] [deploy-token]
  run_loader "${3-dp.st.TIERB-FIXTURE}" "${4-}" "" "$2" 0 false "${5:-soleur-infra-privileged}" "${6:-}" false "" "$1"
}
dtf_standin() { # both names DEFINED, last value the stand-in
  local n
  for n in DOPPLER_TOKEN_TF TF_VAR_doppler_token_tf; do
    env_last "$n" >/dev/null || { R2_WHY="$n undefined"; return 1; }
    [[ "$(env_last "$n")" == "$DTF_STANDIN_EXPECTED" ]] || { R2_WHY="$n is not the stand-in"; return 1; }
  done
}
dtf_refused() { # <verdict>
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="rc 0, want the $1 refusal"; return 1; }
  said "verdict=$1 " || { R2_WHY="no verdict=$1"; return 1; }
  said "doppler_token_tf=refused" || { R2_WHY="$1 lacks doppler_token_tf=refused"; return 1; }
  said "$DTF_RUNBOOK_TITLE" || { R2_WHY="$1 lacks the runbook section"; return 1; }
}
# The PR-plan placeholder in infra-validation.yml's "Tier-A plan credentials (bounded substitutes)" step.
dtf_iv_placeholder() {
  python3 -I - "$INFRA_VALIDATION_YML" <<'PY'
import re, sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
found = []
for j in (doc.get("jobs") or {}).values():
    for st in (j.get("steps") or []):
        if st.get("name") == "Tier-A plan credentials (bounded substitutes)":
            found += re.findall(r"""printf 'TF_VAR_doppler_token_tf=%s\\n' "([^"]*)\"""", st.get("run", ""))
print(found[0] if len(found) == 1 else "EXTRACT-%d" % len(found))
PY
}
p_dtf_0() { # the WRITTEN stand-in: the literal, the escrow-preflight shape, says placeholder, and equals the PR-plan one.
  dtf_run false "$(dtf_payload)"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  local w iv; w="$(env_last DOPPLER_TOKEN_TF || true)"
  [[ "$w" == "$DTF_STANDIN_EXPECTED" ]] || { R2_WHY="the written stand-in [$w] is not $DTF_STANDIN_EXPECTED"; return 1; }
  [[ "$(env_last TF_VAR_doppler_token_tf)" == "$w" ]] || { R2_WHY="TF_VAR_doppler_token_tf differs from DOPPLER_TOKEN_TF"; return 1; }
  [[ "$w" =~ ^dp\.pt\.[A-Za-z0-9._-]+$ ]] || { R2_WHY="the stand-in does not match ^dp\\.pt\\.[A-Za-z0-9._-]+\$"; return 1; }
  [[ "$w" == *placeholder* ]] || { R2_WHY="the stand-in does not say placeholder"; return 1; }
  iv="$(dtf_iv_placeholder)"
  [[ "$iv" == "$w" ]] || { R2_WHY="infra-validation.yml's PR-plan placeholder [$iv] differs from the loader's stand-in"; return 1; }
}
p_dtf_1() { # Tier B, not opted in: stand-in for both names, the real value nowhere, everything else exported.
  [[ "$DTF_FIX" != "$DTF_STANDIN_EXPECTED" ]] || { R2_WHY="cannot distinguish: the DOPPLER_TOKEN_TF fixture equals the stand-in"; return 1; }
  dtf_run false "$(dtf_payload)"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  dtf_standin || return 1
  r2_no_fixture "$DTF_FIX" || return 1
  env_has HCLOUD_TOKEN && env_has TF_VAR_github_infra_app_private_key && env_has TF_STATE_AWS_ACCESS_KEY_ID \
    || { R2_WHY="withholding DOPPLER_TOKEN_TF withheld other keys too"; return 1; }
  said "doppler_token_tf=withheld" || { R2_WHY="no doppler_token_tf=withheld"; return 1; }
}
p_dtf_2() { # Tier B, opted in: both names carry the real value, masked, printed only in its mask line.
  dtf_run true "$(dtf_payload)"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  [[ "$(env_last DOPPLER_TOKEN_TF)" == "$DTF_FIX" && "$(env_last TF_VAR_doppler_token_tf)" == "$DTF_FIX" ]] \
    || { R2_WHY="the opted-in job did not get the real value in both names"; return 1; }
  r2i_only_in_mask "$DTF_FIX" || return 1
  said "doppler_token_tf=delivered" || { R2_WHY="no doppler_token_tf=delivered"; return 1; }
}
p_dtf_3() { # absent from the broad project: opted in -> refused before the generic export; not opted -> absent.
  dtf_run true "$(dtf_payload 'del(.DOPPLER_TOKEN_TF)')"
  dtf_refused doppler_token_tf_absent || { R2_WHY="[opted] $R2_WHY"; return 1; }
  r2i_presplit_only || { R2_WHY="[opted] $R2_WHY"; return 1; }
  dtf_standin || { R2_WHY="[opted] $R2_WHY"; return 1; }
  dtf_run false "$(dtf_payload 'del(.DOPPLER_TOKEN_TF)')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[not opted] rc=$LOADER_RC"; return 1; }
  said "doppler_token_tf=absent" || { R2_WHY="[not opted] no doppler_token_tf=absent"; return 1; }
  dtf_standin || { R2_WHY="[not opted] $R2_WHY"; return 1; }
}
p_dtf_4() { # only the literal true/false, before any Doppler call or env write; the default is the string "false".
  local v
  for v in True TRUE 1 yes " true" "true " ""; do
    dtf_run "$v" "$(dtf_payload)"
    dtf_refused doppler_token_tf_input_invalid || { R2_WHY="[$v] $R2_WHY"; return 1; }
    r2_no_secrets_call || { R2_WHY="[$v] a Doppler call ran before the refusal"; return 1; }
    [[ ! -s "$LOADER_DIR/github_env" ]] || { R2_WHY="[$v] \$GITHUB_ENV was written before the refusal"; return 1; }
  done
  v="$(python3 -c 'import sys,yaml; d=yaml.safe_load(open(sys.argv[1]))["inputs"]["doppler-token-tf"]["default"]; print(type(d).__name__, d)' "$ACTION_YML" 2>/dev/null || true)"
  [[ "$v" == "str false" ]] || { R2_WHY="inputs.doppler-token-tf.default=[$v], want the string \"false\""; return 1; }
}
p_dtf_5() { # legacy arm: opted in -> refused before any read; not opted -> stand-in, a prd_terraform plant cannot win.
  dtf_run true "{}" "" "dp.st.LEGACY-FIXTURE"
  dtf_refused doppler_token_tf_legacy_arm || { R2_WHY="[opted] $R2_WHY"; return 1; }
  r2_no_secrets_call || { R2_WHY="[opted] a Doppler read ran before the refusal"; return 1; }
  dtf_run false "{}" "" "dp.st.LEGACY-FIXTURE"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[not opted] rc=$LOADER_RC"; return 1; }
  local n eff
  for n in DOPPLER_TOKEN_TF TF_VAR_doppler_token_tf; do
    eff="$(env_last "$n" || printf '%s' "$PLANTED")"
    [[ "$eff" == "$DTF_STANDIN_EXPECTED" ]] || { R2_WHY="[not opted] $n would be [${eff:0:12}...] in the job, not the stand-in (a prd_terraform plant wins)"; return 1; }
  done
  said "doppler_token_tf=withheld" || { R2_WHY="[not opted] no doppler_token_tf=withheld on the legacy arm"; return 1; }
}
p_dtf_6() { # narrow arm: opted in -> refused before its read; not opted -> stand-in, a project copy never delivered.
  local pl; pl="$(dc_payload | "$REAL_JQ" -c --arg t "$DTF_FIX" '. + {DOPPLER_TOKEN_TF: $t}')"
  dtf_run true "$pl" "" "dp.st.LEGACY-FIXTURE" soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  dtf_refused doppler_token_tf_deploy_channel_arm || { R2_WHY="[opted] $R2_WHY"; return 1; }
  r2_no_secrets_call || { R2_WHY="[opted] a Doppler read ran before the refusal"; return 1; }
  STUB_DEPLOY_PAYLOAD="" dtf_run false "$pl" "" "dp.st.LEGACY-FIXTURE" soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[not opted] rc=$LOADER_RC"; return 1; }
  dtf_standin || { R2_WHY="[not opted] $R2_WHY"; return 1; }
  r2_no_fixture "$DTF_FIX" || { R2_WHY="[not opted] $R2_WHY"; return 1; }
  said "doppler_token_tf=withheld" || { R2_WHY="[not opted] no doppler_token_tf=withheld in the narrow notice"; return 1; }
}
p_dtf_7() { # another broad key equal to DOPPLER_TOKEN_TF's value: aliased, by name, nothing exported (either opt-in).
  local o
  for o in false true; do
    dtf_run "$o" "$(dtf_payload ". + {DTF_ALIAS_FIXTURE: \"$DTF_FIX\"}")"
    dtf_refused doppler_token_tf_aliased || { R2_WHY="[opt-in=$o] $R2_WHY"; return 1; }
    said "aliased=DTF_ALIAS_FIXTURE " || { R2_WHY="[opt-in=$o] did not name exactly aliased=DTF_ALIAS_FIXTURE"; return 1; }
    r2i_presplit_only || { R2_WHY="[opt-in=$o] $R2_WHY"; return 1; }
  done
  # (#13909) A trailing newline on either side, which the export's `$(...)` strips: [alias-nl] the alias
  # holds the token plus "\n" (mutant nl4), [token-nl] the token carries "\n\n" (mutants nl3, nl5).
  local w f
  for w in alias-nl token-nl; do
    f='. + {DTF_NL_ALIAS_FIXTURE: ($t + "\n")}'
    [[ "$w" == token-nl ]] && f='.DOPPLER_TOKEN_TF += "\n\n" | . + {DTF_NL_ALIAS_FIXTURE: $t}'
    dtf_run false "$(dtf_payload "$f")"
    dtf_refused doppler_token_tf_aliased || { R2_WHY="[$w] $R2_WHY"; return 1; }
    said "aliased=DTF_NL_ALIAS_FIXTURE " || { R2_WHY="[$w] did not name exactly aliased=DTF_NL_ALIAS_FIXTURE"; return 1; }
    r2i_presplit_only || { R2_WHY="[$w] $R2_WHY"; return 1; }
  done
  # [nl-only] (#13909) a token of only "\n" normalises to "", which must stop the check before it compares,
  # or an unrelated empty key is its alias (mutant ord2).
  dtf_run false "$(dtf_payload '.DOPPLER_TOKEN_TF = "\n" | . + {DTF_EMPTY_FIXTURE: ""}')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[nl-only] rc=$LOADER_RC"; return 1; }
  ! said "verdict=doppler_token_tf_aliased" || { R2_WHY="[nl-only] an empty key was refused as the alias of a newline-only token"; return 1; }
}
p_dtf_8() { # lower-/mixed-case keys (distinct values) never reach the generic export, either opt-in (Guard 3 Must-PASS).
  local o
  for o in false true; do
    dtf_run "$o" "$(dtf_payload '. + {doppler_token_tf: "dtf-lower-fixture", Doppler_Token_TF: "dtf-mixed-fixture"}')"
    [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[opt-in=$o] rc=$LOADER_RC"; return 1; }
    r2_no_fixture dtf-lower-fixture dtf-mixed-fixture || { R2_WHY="[opt-in=$o] $R2_WHY"; return 1; }
    if [[ "$o" == true ]]; then
      [[ "$(env_last TF_VAR_doppler_token_tf)" == "$DTF_FIX" ]] || { R2_WHY="[opt-in=$o] the upper-case value was not the one delivered"; return 1; }
    else
      dtf_standin || { R2_WHY="[opt-in=$o] $R2_WHY"; return 1; }
    fi
  done
  # (review round 2 TD-F2) the NARROW loop's skip: a lower-case key in soleur-deploy-channel/prd
  # would otherwise be the LAST TF_VAR_doppler_token_tf and override the stand-in (mutant G3.2n).
  local pl; pl="$(dc_payload | "$REAL_JQ" -c '. + {doppler_token_tf: "dtf-narrow-lower-fixture"}')"
  STUB_DEPLOY_PAYLOAD="" dtf_run false "$pl" "" "dp.st.LEGACY-FIXTURE" soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[narrow] rc=$LOADER_RC"; return 1; }
  r2_no_fixture dtf-narrow-lower-fixture || { R2_WHY="[narrow] $R2_WHY"; return 1; }
  dtf_standin || { R2_WHY="[narrow] $R2_WHY"; return 1; }
}

r2_row p_dtf_0 "dtf.0: the written DOPPLER_TOKEN_TF stand-in is $DTF_STANDIN_EXPECTED, ^dp.pt. shaped, says placeholder, and equals infra-validation.yml's PR-plan placeholder"
r2_row p_dtf_1 "dtf.1: Tier B, not opted in -> both names end at the stand-in, the real value nowhere in \$GITHUB_ENV, other keys exported, notice withheld"
r2_row p_dtf_2 "dtf.2: Tier B, opted in -> both names carry the real value, masked, notice delivered"
r2_row p_dtf_3 "dtf.3: absent from the broad project -> opted: doppler_token_tf_absent, only stand-ins written; not opted: rc 0, notice absent, stand-in"
r2_row p_dtf_4 "dtf.4: doppler-token-tf True/TRUE/1/yes/' true'/'true '/'' -> doppler_token_tf_input_invalid before any Doppler call or env write; default is the string false"
r2_row p_dtf_5 "dtf.5: legacy arm -> opted: doppler_token_tf_legacy_arm before any read; not opted: stand-in wins over a prd_terraform plant"
r2_row p_dtf_6 "dtf.6: narrow arm -> opted: doppler_token_tf_deploy_channel_arm before any read; not opted: stand-in, a project copy never delivered"
r2_row p_dtf_7 "dtf.7: another broad key equal to DOPPLER_TOKEN_TF's value (also with trailing newlines on either side) -> doppler_token_tf_aliased naming it, nothing but stand-ins written; a token of only a newline -> no alias of an empty key"
r2_row p_dtf_8 "dtf.8: lower-/mixed-case doppler_token_tf keys never reach the generic export (Tier-B loop, either opt-in) nor the narrow loop"

# Guard 3 harness row: the fixture equal to the stand-in, dtf.1 must refuse to pass.
_hx_dtf="$(DTF_FIX="$DTF_STANDIN_EXPECTED"; R2_WHY=""; p_dtf_1 && echo GREEN; echo "$R2_WHY")"
[[ "$_hx_dtf" == *"cannot distinguish"* ]] \
  && pass "HX.dtf-fixture: dtf.1 refuses to pass when the DOPPLER_TOKEN_TF fixture equals the stand-in" \
  || fail "HARNESS-BLIND: HX.dtf-fixture: dtf.1 gave [${_hx_dtf:0:160}] with the fixture equal to the stand-in"

# ---- mutants m1-m8 (plan Phase 1 step 5) and the remaining Guard 1-3 matrix rows. Each is the
# REAL action.yml with ONE line changed inside a named range (m7 is a block MOVE), extracted through
# the same function, and must turn its NAMED row red.
r2_mutant "(m1) r2_read reads the broad payload"        presplit 's/^(\s*r2_read\(\) \{ printf .%s. )"\$r2_payload"/$1"\$payload"/' p_r2i_1
r2_mutant "(m2) isolated mask loop fed nothing"         r2iso    's/^(\s*)done < <\(printf .%s. "\$r2_payload" \| jq -r .\.\[\]. \| sed .*$/$1done < \/dev\/null/' p_r2i_1
r2_mutant "(m2b) isolated mask loop fed nothing"        r2iso    's/^(\s*)done < <\(printf .%s. "\$r2_payload" \| jq -r .\.\[\]. \| sed .*$/$1done < \/dev\/null/' p_r2i_10
r2_mutant "(m3) empty DP_R2 falls back to the broad copies" r2iso 's/^(\s*)\[\[ -n "\$r2_tok" \]\] \|\| r2_refuse_token_missing$/$1\[\[ -n "\$r2_tok" \]\] || r2_download() { printf "%s" "\$payload" | jq -c "{CF_API_TOKEN_R2_SOLEUR, CF_API_TOKEN_R2}"; }/' p_r2i_2
r2_mutant "(m4) token_unrequested check deleted"        inputs   's/^(\s*)if \[\[ -n "\$r2_tok" \]\] && .*r2_refuse_unrequested; fi$/$1:/' p_r2i_6
dtf_mutant "(m5) generic-loop DOPPLER_TOKEN_TF skip removed" tierb 's/^(\s*)\[\[ "\$\{k\^\^\}" == "\$DTF_NAME" \]\] && continue$/$1:/' p_dtf_1
dtf_mutant "(m6) real DOPPLER_TOKEN_TF exported unconditionally" tierb 's/^(\s*)elif \[\[ "\$dtf_opted" == true \]\]; then$/$1elif true; then/' p_dtf_1
dtf_mutant "(m8) DOPPLER_TOKEN_TF alias refusal disarmed" tierb 's/^(\s*)if \[\[ -n "\$dtf_aliased" \]\]; then$/$1if false; then/' p_dtf_7
# Guard 2 #1, #3, #5.
r2_mutant "(G2.1) unexpected_keys refusal disarmed"     r2iso    's/^(\s*)if \[\[ -n "\$r2_unexpected" \]\]; then$/$1if false; then/' p_r2i_5
r2_mutant "(G2.3) isolated download stderr to the log"  r2iso    's/ 2>"\$r2_err_file"; \}$/; }/' p_r2i_3
r2_mutant "(G2.5) unexpected_keys names only the first" r2iso    's/^(\s*r2_unexpected=.*) \| paste -sd, -\)"$/$1 | head -1)"/' p_r2i_5
# (#13623, after R2-O4) Guard 1 of the broad-copy follow-up: the names-only r2_broad_copy_present warning.
# Registered here, after p_r2i_7 and p_r2i_8 are defined (r2_mutant refuses an undefined predicate).
r2_mutant "(w2) broad-copy match case-sensitive"        tierb    's/select\(\(ascii_upcase \| contains\(\$stem\)\) and/select(contains(\$stem) and/' p_r2i_8
r2_mutant "(w3) broad-copy warning names only the first" tierb   's/^(\s*\| tr -c .*) \| paste -sd, -\)"$/$1 | head -1)"/' p_r2i_8
r2_mutant "(w4) broad-copy warning only on opt-in"      tierb    's/^(\s*)\[\[ -z "\$r2_broad_present" \]\] \|\|/$1\[\[ -z "\$r2_broad_present" || "\$r2_opted" != true \]\] ||/' p_r2i_8
r2_mutant "(w5) broad-copy warning prints the value"    tierb    's/ and \$p\[\.\] != ""\)\x27 \\$/ and \$p[.] != "") | \$p[.]\x27 \\/' p_r2i_8
r2_mutant "(w6) broad-copy warning counts an empty value" tierb  's/ and \$p\[\.\] != ""\)\x27/)\x27/' p_r2i_8
r2_mutant "(w7) broad-copy warning always on opt-in"    tierb    's/^(\s*)\[\[ -z "\$r2_broad_present" \]\] \|\|/$1\[\[ -z "\$r2_broad_present" && "\$r2_opted" != true \]\] ||/' p_r2i_7
r2_mutant "(w9) alias exclusion case-sensitive again"   tierb    's/\(\.key \| ascii_upcase \| contains\(\$stem\) \| not\)/(.key | contains(\$stem) | not)/' p_r2i_7
# (#13623 Q7) The stem rule at its three other sites, each back to the two exact names, and the exclusion by prefix.
r2_mutant "(w10) export skip back to the exact names"   tierb    's/^(\s*)\[\[ "\$\{k\^\^\}" == \*"\$R2_NAME_STEM"\* \]\] && continue$/$1\[\[ " \$\{R2_NAMES[*]\} " == *" \$\{k^^\} "* \]\] && continue/' p_r2i_8
r2_mutant "(w11) alias exclusion back to the exact names" tierb  's/\(\.key \| ascii_upcase \| contains\(\$stem\) \| not\)/(.key | ascii_upcase | IN("CF_API_TOKEN_R2_SOLEUR", "CF_API_TOKEN_R2") | not)/' p_r2i_7
r2_mutant "(w12) compared set back to the exact names"  tierb    's/select\(\.key \| ascii_upcase \| contains\(\$stem\)\) \| \.value/select(.key | IN("CF_API_TOKEN_R2_SOLEUR", "CF_API_TOKEN_R2")) | .value/' p_r2_13
r2_mutant "(w13) alias exclusion by prefix"             tierb    's/\| contains\(\$stem\) \| not\)/| startswith("CF_API_TOKEN_R2") | not)/' p_r2_10
# (#13623 review round 2) The narrow arm's twin of w10; the stem's last character; the compared set by
# prefix; the self-check deleted; an empty value let into the compared set.
r2_mutant "(w10n) narrow export skip back to the exact names" narrow 's/^(\s*)\[\[ "\$\{k\^\^\}" == \*"\$R2_NAME_STEM"\* \]\] && continue$/$1\[\[ " \$\{R2_NAMES[*]\} " == *" \$\{k^^\} "* \]\] && continue/' p_r2_5
r2_mutant "(w14) stem truncated to CF_API_TOKEN_R"      inputs   's/^(\s*readonly R2_NAME_STEM=)CF_API_TOKEN_R2$/$1CF_API_TOKEN_R/' p_r2i_8
r2_mutant "(w15) compared set by prefix"                tierb    's/select\(\.key \| ascii_upcase \| contains\(\$stem\)\) \| \.value/select(.key | ascii_upcase | startswith(\$stem)) | .value/' p_r2_13
r2_mutant "(sd1) stem self-check deleted"               inputs   's/^(\s*)for r2n in "\$\{R2_NAMES\[@\]\}"; do \[\[ "\$r2n" == \*"\$R2_NAME_STEM"\* \]\] \|\| r2_refuse_stem_drift; done$/$1:/' p_r2_14
# (#13623 review round 3) The self-check over R2_NAMES[0] only; the stem's first character dropped.
r2_mutant "(sd2) stem self-check reads only R2_NAMES[0]" inputs  's/^(\s*for r2n in ")\$\{R2_NAMES\[@\]\}("; do \[\[ "\$r2n" == \*"\$R2_NAME_STEM"\* \]\] \|\| r2_refuse_stem_drift; done)$/$1\${R2_NAMES[0]}$2/' p_r2_14
r2_mutant "(w14l) stem front truncated to F_API_TOKEN_R2" inputs 's/^(\s*readonly R2_NAME_STEM=)CF_API_TOKEN_R2$/$1F_API_TOKEN_R2/' p_r2i_8
r2_mutant "(w16) compared set keeps empty values"       tierb    's/ \| select\(\. != ""\)(\)\) as \$vals)$/$1/' p_r2i_8
r2_mutant "(w17) warning names left unsanitised"        tierb    's/^(\s*)\| tr -c .A-Za-z0-9_\\n. .\?. (\| paste -sd, -\)"$)/$1$2/' p_r2i_8
# (#13909) one mutant per trailing-newline normalisation: nl1/nl2 in r2_aliased, nl3/nl4 in the alias_names
# helper dtf_aliased calls (#12158: shared with the inngest flip-read alias check; dtf.7 still owns them).
r2_mutant "(nl1) alias candidate compared raw"          tierb    's/and \(\(\.value \| sub\("\\n\+\$"; ""\)\) as \$v/and (.value as \$v/' p_r2i_19
r2_mutant "(nl2) R2 compared set kept raw"              tierb    's/\| map\(sub\("\\n\+\$"; ""\) \| select/| map(select/' p_r2i_19
dtf_mutant "(nl3) DOPPLER_TOKEN_TF compared raw"        tierb    's/\| \.value \| sub\("\\n\+\$"; ""\) \| select\(\. != ""\)\] as \$refs/| .value | select(. != "")] as \$refs/' p_dtf_7
dtf_mutant "(nl4) DOPPLER_TOKEN_TF alias candidate compared raw" tierb 's/\(\(\.value \| sub\("\\n\+\$"; ""\)\) as \$c/(.value as \$c/' p_dtf_7
# (#13909 post-final-panel) nl5: every normalisation strips one newline, not all (4 lines: both r2_aliased
# lines and both alias_names lines, #12158); ord1/ord2: the empty filter runs before the normalisation, or not at all.
MUT_LINES=4 r2_mutant "(nl5) one trailing newline stripped, not all" tierb 's/"\\n\+\$"/"\\n\$"/g' p_r2i_19
r2_mutant "(ord1) R2 compared set filtered before normalising" tierb 's/map\(sub\("\\n\+\$"; ""\) \| select\(\. != ""\)\)/map(select(. != "") | sub("\\n+\$"; ""))/' p_r2i_8
dtf_mutant "(ord2) DOPPLER_TOKEN_TF empty filter deleted" tierb 's/ \| select\(\. != ""\)\] as \$refs/] as \$refs/' p_dtf_7
# Guard 3 #2, #3, #4, #6.
dtf_mutant "(G3.2) DOPPLER_TOKEN_TF skip case-sensitive" tierb   's/"\$\{k\^\^\}" == "\$DTF_NAME"/"\$k" == "\$DTF_NAME"/' p_dtf_8
dtf_mutant "(G3.3) pre-split stand-in export deleted"    presplit 's/^(\s*)export_pair "\$DTF_NAME" "\$DTF_STANDIN"$/$1:/' p_dtf_5
dtf_mutant "(G3.4) opt-in accepts yes"                   inputs  's/^(\s*case "\$\{DOPPLER_TOKEN_TF_OPT_IN:-\}" in true\|false)\)/$1|yes)/' p_dtf_4
dtf_mutant "(G3.6) empty stand-in"                       presplit "s/^(\\s*readonly DTF_STANDIN=)'[^']*'\$/\$1''/" p_dtf_0
# (m7, w8) A block MOVE, not a one-line edit: the lines from <begin> to <end> (each the one line whose
# stripped text starts with that prefix) are moved to just before the anti-vacuity floor comment
# (<before>) or to just after the floor's closing `fi` (<after>), and the predicate must turn red.
r2_move_mutant() { # <id> <predicate> <begin-prefix> <end-prefix> <before|after> <what moved, for the SURVIVED line>
  local mut="$WORK/action.r2move.yml" msh="$WORK/loader.r2move.sh" out
  declare -F "$2" >/dev/null || { fail "HARNESS-BLIND: r2 mutant $1: predicate $2 is not a defined function"; return 0; }
  assert_fixture_dir "$WORK"
  out="$(python3 -I - "$ACTION_YML" "$mut" "$3" "$4" "$5" <<'PY'
import sys
src, dst, bp, ep, dest = sys.argv[1:6]
FLOOR = "# Anti-vacuity floor. An empty project"
lines = open(src).read().split("\n")
b = [i for i, l in enumerate(lines) if l.strip().startswith(bp)]
e = [i for i, l in enumerate(lines) if l.strip().startswith(ep)]
a = [i for i, l in enumerate(lines) if l.strip().startswith(FLOOR)]
if len(b) != 1 or len(e) != 1 or len(a) != 1 or not (b[0] < e[0] < a[0]) or dest not in ("before", "after"):
    print("anchors b=%s e=%s a=%s dest=%s" % (b, e, a, dest)); sys.exit(0)
block = lines[b[0]:e[0] + 1]
rest = lines[:b[0]] + lines[e[0] + 1:]
at = [i for i, l in enumerate(rest) if l.strip().startswith(FLOOR)][0]
if dest == "after":
    fi = [i for i in range(at, len(rest)) if rest[i].strip() == "fi"]
    if not fi:
        print("no fi after the floor"); sys.exit(0)
    at = fi[0] + 1
open(dst, "w").write("\n".join(rest[:at] + block + rest[at:]))
print("OK")
PY
)"
  if [[ "$out" != OK ]]; then fail "r2 mutant $1: the block move did not land ($out)"; return 0; fi
  if ! extract_loader "$mut" "$msh" 2>/dev/null; then fail "r2 mutant $1: extraction failed"; return 0; fi
  R2_WHY=""
  if LOADER_SH="$msh" "$2"; then fail "r2 mutant $1: SURVIVED -- $2 is still green with $6"
  else pass "r2 mutant $1: caught by $2 (${R2_WHY})"; fi
}
# (m7) Guard 1 #6, the REORDER: the whole isolated-read block moved after the generic export loop.
# r2i.5 must then see a non-stand-in line written to $GITHUB_ENV before the refusal.
r2_move_mutant "(m7) isolated read moved after the generic export" p_r2i_5 \
  "# ---- #13623-B: the isolated R2 read (BEGIN)" "# ---- #13623-B: the isolated R2 read (END)" before \
  "the isolated read moved after the generic export"
# (w8, pattern F2) The r2_broad_copy_present block (its jq and its echo) moved to just after the
# privileged_empty floor: r2.6d's payload of only R2 copies then exits unnamed.
r2_move_mutant "(w8) broad-copy warning moved after the privileged_empty floor" p_r2_6d \
  'r2_broad_present="$(' '[[ -z "$r2_broad_present" ]] || echo' after \
  "the warning moved after the privileged_empty floor"

# ---- review round 2 mutants: each must turn its NAMED new row red.
dtf_mutant "(G3.2n) narrow DOPPLER_TOKEN_TF skip case-sensitive" narrow 's/"\$\{k\^\^\}" == "\$DTF_NAME"/"\$k" == "\$DTF_NAME"/' p_dtf_8
dtf_mutant "(row4.meta) DOPPLER_TOKEN_TF added to META_NAMES" meta 's/"DOPPLER_VERIFY_TLS"\x27/"DOPPLER_VERIFY_TLS","DOPPLER_TOKEN_TF"\x27/' p_row4_dtf
r2_mutant "(sh.l) shape check drops length == 1"      presplit 's/jq -se .length == 1 and \(/jq -se \x27(/' p_r2i_14
r2_mutant "(sh.s) shape check judges one document"   presplit 's/jq -se .length == 1 and \(\.\[0\] \| (type == "object" and all\(\.\[\]; type == "string"\))\)./jq -e \x27$1\x27/' p_r2i_14
r2_mutant "(sh.b) broad shape check disarmed"        tierb    's/^(\s*)if ! payload_shape_ok "\$payload"; then$/$1if false; then/' p_sh_1
r2_mutant "(sh.n) narrow shape check disarmed"       narrow   's/^(\s*)if ! payload_shape_ok "\$payload"; then$/$1if false; then/' p_sh_2
r2_mutant "(c.a) auth cause never matched"           presplit 's/^(\s*)elif grep -qiE -e .invalid auth token\|unauthorized. .*then echo auth$/$1elif false; then echo auth/' p_r2i_15
r2_mutant "(c.d) auth back on bare 401/403 digits"   presplit 's/-e .HTTP 40\[13\]\(\[\^0-9\]\|\$\). --/-e \x2740[13]\x27 --/' p_r2i_15
r2_mutant "(cl.b) broad read drops the classifier"   tierb    's/^(\s*)cause="\$\(read_cause "\$rc" "\$ERR_FILE"\)"$/$1cause=unknown/' p_cl_1
r2_mutant "(an6) broad probe failure unnamed"        tierb    's/ \|\| probe_failed soleur-infra-privileged$//' p_an_6
r2_mutant "(q1) legacy opt-in refused as unrequested" inputs  's/ \|\| "\$PROJECT" == "soleur-deploy-channel" \]\]; then r2_refuse_unrequested; fi$/ || "\$PROJECT" == "soleur-deploy-channel" || -z "\$\{DP_INFRA:-\}" ]]; then r2_refuse_unrequested; fi/' p_r2i_16
r2_mutant "(an5) notice lists DOPPLER_TOKEN_TF again" presplit 's/^(\s*)\| select\(ascii_upcase != \\\$dtf\)" 2>\/dev\/null \| paste -sd, -$/$1" 2>\/dev\/null | paste -sd, -/' p_an_5
# (sec1) the R2 token capture moved back BELOW the HOME mktemp (the pre-fix order): r2i.13 must red.
r2_lines_mutant() { # <id> <predicate>
  local mut="$WORK/action.r2lines.yml" msh="$WORK/loader.r2lines.sh" out
  declare -F "$2" >/dev/null || { fail "HARNESS-BLIND: r2 mutant $1: predicate $2 is not a defined function"; return 0; }
  assert_fixture_dir "$WORK"
  out="$(python3 -I - "$ACTION_YML" "$mut" <<'PY'
import sys
lines = open(sys.argv[1]).read().split("\n")
cap = [i for i, l in enumerate(lines) if l.strip() in ('r2_tok="${DP_R2:-}"', "unset DP_R2")]
home = [i for i, l in enumerate(lines) if l.strip().startswith('loader_home="$(mktemp -d')]
if len(cap) != 2 or cap[1] != cap[0] + 1 or len(home) != 1 or not cap[1] < home[0]:
    print("anchors cap=%s home=%s" % (cap, home)); sys.exit(0)
moved = [lines[i] for i in cap]
rest = [l for i, l in enumerate(lines) if i not in cap]
at = [i for i, l in enumerate(rest) if l.strip().startswith('loader_home="$(mktemp -d')][0]
open(sys.argv[2], "w").write("\n".join(rest[:at + 2] + moved + rest[at + 2:]))
print("OK")
PY
)"
  if [[ "$out" != OK ]]; then fail "r2 mutant $1: the line move did not land ($out)"; return 0; fi
  if ! extract_loader "$mut" "$msh" 2>/dev/null; then fail "r2 mutant $1: extraction failed"; return 0; fi
  R2_WHY=""
  if LOADER_SH="$msh" "$2"; then fail "r2 mutant $1: SURVIVED -- $2 is still green with DP_R2 unset after the HOME mktemp"
  else pass "r2 mutant $1: caught by $2 (${R2_WHY})"; fi
}
r2_lines_mutant "(sec1) DP_R2 unset after the HOME mktemp" p_r2i_13
# HX.r2-lines-dispatch (review round 3 TD-H): r2_lines_mutant owns the sec1 verdict, so its own guard is
# driven too, in a subshell so its fail() cannot touch the real ledger.
_hx_r2l="$(r2_lines_mutant "(hx)" p_r2_no_such_predicate)"
[[ "$_hx_r2l" == *"HARNESS-BLIND: r2 mutant (hx): predicate p_r2_no_such_predicate is not a defined function"* ]] \
  && pass "HX.r2-lines-dispatch: r2_lines_mutant refuses an undefined predicate instead of scoring it caught" \
  || fail "HARNESS-BLIND: HX.r2-lines-dispatch: r2_lines_mutant gave [${_hx_r2l:0:160}] for an undefined predicate"

# ======================================================================
# GUARD IFR (#12158, #9927 step D2-3 PR 1; plan Guard 1, rows ifr.0-ifr.9). DOPPLER_TOKEN_INNGEST_FLIP_READ
# reads soleur-inngest/prd (the Redis LUKS passphrase, the TLS key, the Inngest signing and event keys).
# PROPERTY: no loader run that did not opt in leaves a variable whose name carries the stem
# INNGEST_FLIP_READ (any case), or a TF_VAR_ twin of one, in $GITHUB_ENV, whatever the project holds; an
# opted-in Tier-B run gets exactly one plain line for the exact name, masked first. Unlike DOPPLER_TOKEN_TF
# there is no stand-in and no TF_VAR_ twin (CTO ruling F2), and an opted-in job that cannot be given the
# value is refused on every arm with ONE verdict, inngest_flip_read_token_absent (D5). Fixtures are
# synthesized and token-SHAPED only (split so no contiguous dp.st literal sits here).
# ======================================================================
IFR_RUNBOOK_TITLE="Inngest flip-read token: withheld by default (#12158)"
IFR_KEY="DOPPLER_TOKEN_INNGEST_FLIP_READ"
IFR_FIX="dp.st"".IFR-FIXTURE-q7Z3k9"
IFR_CONTROL_KEY="DOPPLER_TOKEN_SYNTH_OTHER"
IFR_CONTROL_FIX="ifr-control-fixture"
# The canonical key, plus a DOPPLER_-prefixed control key: the exporting-keys notice is printed only for a
# non-empty list, so without the control an ifr.1 "the notice lacks the stem" check would be vacuous.
ifr_payload() { full_payload | "$REAL_JQ" -c --arg t "$IFR_FIX" --arg ck "$IFR_CONTROL_KEY" --arg cv "$IFR_CONTROL_FIX" \
  ".DOPPLER_TOKEN_INNGEST_FLIP_READ = \$t | .[\$ck] = \$cv | ${1:-.}"; }
ifr_run() { # <ifr-optin> <payload> [infra] [legacy] [project] [deploy-token]
  IFR_OPTIN="$1" run_loader "${3-dp.st.TIERB-FIXTURE}" "${4-}" "" "$2" 0 false "${5:-soleur-infra-privileged}" "${6:-}" false "" false
}
ifr_refused() { # <verdict>
  [[ "$LOADER_RC" -ne 0 ]] || { R2_WHY="rc 0, want the $1 refusal"; return 1; }
  said "verdict=$1 " || { R2_WHY="no verdict=$1"; return 1; }
  said "inngest_flip_read_token=refused" || { R2_WHY="$1 lacks inngest_flip_read_token=refused"; return 1; }
  said "$IFR_RUNBOOK_TITLE" || { R2_WHY="$1 lacks the runbook section"; return 1; }
}
# 0 when $GITHUB_ENV defines NO name carrying the stem in any case (plain or TF_VAR_). (CQ-7) An unreadable
# $GITHUB_ENV is a failure with its own cause, never "no stem keys": only grep's no-match is tolerated.
ifr_no_stem_keys() {
  [[ -f "$LOADER_DIR/github_env" && -r "$LOADER_DIR/github_env" ]] \
    || { R2_WHY="could not read the loader's \$GITHUB_ENV ($LOADER_DIR/github_env)"; return 1; }
  local keys k; keys="$(env_keys)" || { R2_WHY="env_keys could not parse the loader's \$GITHUB_ENV"; return 1; }
  k="$(printf '%s\n' "$keys" | grep -i 'inngest_flip_read' | paste -sd, - || true)"
  [[ -z "$k" ]] || { R2_WHY="stem-named key(s) written to \$GITHUB_ENV: $k"; return 1; }
}
ifr_exported() { grep -m1 '^::notice title=infra-privileged::source=tier_b ' "$LOADER_DIR/stdout" | sed -n 's/.* exported=\([0-9]*\) .*/\1/p'; }
# (OBS-5 / DI-7 / SEC-8) The EXACT inngest_flip_read_token state on the tier_b notice. A substring `said`
# cannot tell `withheld` from `withheld_copy`, so every state assertion reads the whole token here.
ifr_state() { grep -m1 '^::notice title=infra-privileged::source=tier_b ' "$LOADER_DIR/stdout" | sed -n 's/.* inngest_flip_read_token=\([^ ]*\)\( .*\)\{0,1\}$/\1/p'; }
ifr_state_is() { # <want>
  local got; got="$(ifr_state)"
  [[ "$got" == "$1" ]] || { R2_WHY="the tier_b notice says inngest_flip_read_token=[$got], want exactly $1"; return 1; }
}
# The payload keys whose value did NOT reach $GITHUB_ENV as the LAST value of their own name (sorted).
ifr_withheld_set() { # <payload>
  local k v
  while IFS= read -r k; do
    v="$(printf '%s' "$1" | "$REAL_JQ" -r --arg k "$k" '.[$k]')"
    [[ "$(env_last "$k" || true)" == "$v" ]] || printf '%s\n' "$k"
  done < <(printf '%s' "$1" | "$REAL_JQ" -r 'keys[]')
}

p_ifr_0() { # only the literal true/false, before any Doppler call or env write; the default is the string "false".
  local v
  for v in True TRUE 1 yes " true" "true " ""; do
    ifr_run "$v" "$(ifr_payload)"
    ifr_refused inngest_flip_read_token_input_invalid || { R2_WHY="[$v] $R2_WHY"; return 1; }
    r2_no_secrets_call || { R2_WHY="[$v] a Doppler call ran before the refusal"; return 1; }
    [[ ! -s "$LOADER_DIR/github_env" ]] || { R2_WHY="[$v] \$GITHUB_ENV was written before the refusal"; return 1; }
  done
  python3 -I -c 'import yaml' 2>/dev/null || { R2_WHY="python3 cannot import yaml (PyYAML), so inputs.default could not be read"; return 1; }
  v="$(python3 -c 'import sys,yaml; d=yaml.safe_load(open(sys.argv[1]))["inputs"]["inngest-flip-read-token"]["default"]; print(type(d).__name__, d)' "$ACTION_YML" 2>/dev/null || true)"
  [[ "$v" == "str false" ]] || { R2_WHY="inputs.inngest-flip-read-token.default=[$v], want the string \"false\""; return 1; }
}
p_ifr_1() { # Tier B, not opted in: no stem line, no twin, count and notice exclude it, everything else exported.
  ifr_run false "$(ifr_payload)"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  ifr_no_stem_keys || return 1
  r2_no_fixture "$IFR_FIX" || return 1
  env_has HCLOUD_TOKEN && env_has TF_VAR_github_infra_app_private_key && env_has "$IFR_CONTROL_KEY" \
    || { R2_WHY="withholding the flip-read token withheld the unrelated keys too (or \$GITHUB_ENV is not the loader's)"; return 1; }
  [[ "$(env_last "$IFR_CONTROL_KEY")" == "$IFR_CONTROL_FIX" ]] || { R2_WHY="the control key's value was not exported"; return 1; }
  [[ "$(an5_list)" == "$IFR_CONTROL_KEY" ]] || { R2_WHY="the exporting-keys notice lists [$(an5_list)], want exactly $IFR_CONTROL_KEY"; return 1; }
  ifr_state_is withheld || return 1
  local with without; with="$(ifr_exported)"
  ifr_run false "$(ifr_payload 'del(.DOPPLER_TOKEN_INNGEST_FLIP_READ)')"
  without="$(ifr_exported)"
  [[ -n "$with" && "$with" == "$without" ]] || { R2_WHY="exported=[$with] with the key, [$without] without it: the generic count includes it"; return 1; }
}
IFR_SPELLINGS='. + {doppler_token_inngest_flip_read: "ifr-lower-fixture", Doppler_Token_Inngest_Flip_Read: "ifr-mixed-fixture",
  DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT: "ifr-next-fixture", DOPPLER_TOKEN_INNGEST_FLIP_READ_OLD: "ifr-old-fixture"}'
IFR_SPELLING_FIX=(ifr-lower-fixture ifr-mixed-fixture ifr-next-fixture ifr-old-fixture)
p_ifr_2() { # stem and case: lower, mixed, _NEXT, _OLD (distinct values) never exported, either loop, either opt-in.
  local o
  for o in false true; do
    ifr_run "$o" "$(ifr_payload "$IFR_SPELLINGS")"
    [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[broad opt-in=$o] rc=$LOADER_RC"; return 1; }
    r2_no_fixture "${IFR_SPELLING_FIX[@]}" || { R2_WHY="[broad opt-in=$o] $R2_WHY"; return 1; }
    if [[ "$o" == true ]]; then
      [[ "$(env_keys | grep -ci 'inngest_flip_read' || true)" == 1 && "$(env_last "$IFR_KEY")" == "$IFR_FIX" ]] \
        || { R2_WHY="[broad opt-in=$o] want exactly the canonical name, delivered; got [$(env_keys | grep -i 'inngest_flip_read' | paste -sd, -)]"; return 1; }
    else
      ifr_no_stem_keys || { R2_WHY="[broad opt-in=$o] $R2_WHY"; return 1; }
    fi
  done
  # The stem skip works without the canonical name: only a _NEXT copy in the project.
  ifr_run false "$(ifr_payload 'del(.DOPPLER_TOKEN_INNGEST_FLIP_READ) | . + {DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT: "ifr-next-fixture"}')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[next-only] rc=$LOADER_RC"; return 1; }
  ifr_no_stem_keys || { R2_WHY="[next-only] $R2_WHY"; return 1; }
  r2_no_fixture ifr-next-fixture || { R2_WHY="[next-only] $R2_WHY"; return 1; }
  # The NARROW loop: the same spellings in soleur-deploy-channel/prd.
  local pl; pl="$(dc_payload | "$REAL_JQ" -c --arg t "$IFR_FIX" ".DOPPLER_TOKEN_INNGEST_FLIP_READ = \$t | $IFR_SPELLINGS")"
  STUB_DEPLOY_PAYLOAD="" ifr_run false "$pl" "" "" soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[narrow] rc=$LOADER_RC"; return 1; }
  ifr_no_stem_keys || { R2_WHY="[narrow] $R2_WHY"; return 1; }
  r2_no_fixture "$IFR_FIX" "${IFR_SPELLING_FIX[@]}" || { R2_WHY="[narrow] $R2_WHY"; return 1; }
}
# ifr.3 (D15): the four withheld families, each in canonical, lower-case and _NEXT spellings with distinct
# values, plus a control, through BOTH loops: the set of names each loop withholds must be identical.
IFR_SKIPSET_PAYLOAD="$("$REAL_JQ" -cn '{
  GITHUB_APP_RUNTIME_DOPPLER_TOKEN: "ss-gar-canon", github_app_runtime_doppler_token: "ss-gar-lower", GITHUB_APP_RUNTIME_DOPPLER_TOKEN_NEXT: "ss-gar-next",
  CF_API_TOKEN_R2: "ss-r2-canon", cf_api_token_r2: "ss-r2-lower", CF_API_TOKEN_R2_NEXT: "ss-r2-next",
  DOPPLER_TOKEN_TF: "ss-dtf-canon", doppler_token_tf: "ss-dtf-lower", DOPPLER_TOKEN_TF_NEXT: "ss-dtf-next",
  DOPPLER_TOKEN_INNGEST_FLIP_READ: "ss-ifr-canon", doppler_token_inngest_flip_read: "ss-ifr-lower", DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT: "ss-ifr-next",
  SKIPSET_CONTROL_FIXTURE: "ss-control"}')"
p_ifr_3() {
  local broad narrow k
  ifr_run false "$IFR_SKIPSET_PAYLOAD"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[broad] rc=$LOADER_RC"; return 1; }
  broad="$(ifr_withheld_set "$IFR_SKIPSET_PAYLOAD" | paste -sd, -)"
  STUB_DEPLOY_PAYLOAD="" ifr_run false "$IFR_SKIPSET_PAYLOAD" "" "" soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[narrow] rc=$LOADER_RC"; return 1; }
  narrow="$(ifr_withheld_set "$IFR_SKIPSET_PAYLOAD" | paste -sd, -)"
  [[ "$broad" == "$narrow" ]] || { R2_WHY="the loops withhold different sets: broad [$broad], narrow [$narrow]"; return 1; }
  for k in DOPPLER_TOKEN_INNGEST_FLIP_READ doppler_token_inngest_flip_read DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT \
           GITHUB_APP_RUNTIME_DOPPLER_TOKEN CF_API_TOKEN_R2 DOPPLER_TOKEN_TF; do
    [[ ",$broad," == *",$k,"* ]] || { R2_WHY="$k is not withheld (set [$broad])"; return 1; }
  done
  [[ ",$broad," != *",SKIPSET_CONTROL_FIXTURE,"* ]] || { R2_WHY="the control key is withheld (set [$broad])"; return 1; }
}
p_ifr_4() { # opted in, Tier B, key present: exactly one plain line, no TF_VAR_ twin, masked BEFORE the write, delivered.
  ifr_run true "$(ifr_payload)"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  local n; n="$(grep -c "^${IFR_KEY}<<" "$LOADER_DIR/github_env" || true)"
  [[ "$n" == 1 ]] || { R2_WHY="$n heredoc headers for $IFR_KEY in \$GITHUB_ENV, want exactly 1"; return 1; }
  [[ "$(env_last "$IFR_KEY")" == "$IFR_FIX" ]] || { R2_WHY="$IFR_KEY is not the payload value"; return 1; }
  [[ -z "$(env_keys | grep -i '^TF_VAR_.*inngest_flip_read' || true)" ]] || { R2_WHY="a TF_VAR_ twin was written: $(env_keys | grep -i '^TF_VAR_.*inngest_flip_read' | paste -sd, -)"; return 1; }
  [[ "$(env_keys | grep -ci 'inngest_flip_read' || true)" == 1 ]] || { R2_WHY="stem names written: $(env_keys | grep -i 'inngest_flip_read' | paste -sd, -)"; return 1; }
  r2i_only_in_mask "$IFR_FIX" || return 1
  ifr_state_is delivered || return 1
  env_has HCLOUD_TOKEN || { R2_WHY="the opted-in run lost the generic export"; return 1; }
  # The order, in one append-only file (run_loader's note): the exact mask line precedes the write.
  local m w
  EXTRA_ENV=("GITHUB_ENV=/dev/stdout")
  ifr_run true "$(ifr_payload)"
  EXTRA_ENV=()
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[order] rc=$LOADER_RC"; return 1; }
  # No match is an answer here (the check below reports it), so the capture absorbs grep's exit 1.
  m="$(grep -nxF -- "::add-mask::$IFR_FIX" "$LOADER_DIR/stdout" | head -1 | cut -d: -f1)" || m=""
  w="$(grep -n "^${IFR_KEY}<<" "$LOADER_DIR/stdout" | head -1 | cut -d: -f1)" || w=""
  [[ -n "$m" && -n "$w" && "$m" -lt "$w" ]] || { R2_WHY="[order] mask line ${m:-none}, write line ${w:-none}: the mask must come first"; return 1; }
}
p_ifr_4b() { # opted in, the value is not one _bearer_ok line -> malformed, zero lines for the name, nothing exported.
  local f n
  # <jq value>|<each line of it, as the mask loop prints it, |-separated>
  for f in '"dp.st.IFR-MULTI\nSECOND-LINE"|dp.st.IFR-MULTI|SECOND-LINE' '"dp.st.IFR bad-space"|dp.st.IFR bad-space' \
           '"dp.st.IFR;semicolon"|dp.st.IFR;semicolon' '"   "'; do
    ifr_run true "$(ifr_payload ".DOPPLER_TOKEN_INNGEST_FLIP_READ = ${f%%|*}")"
    ifr_refused inngest_flip_read_token_malformed || { R2_WHY="[${f%%|*}] $R2_WHY"; return 1; }
    ifr_no_stem_keys || { R2_WHY="[${f%%|*}] $R2_WHY"; return 1; }
    r2i_presplit_only || { R2_WHY="[${f%%|*}] $R2_WHY"; return 1; }
    [[ "$f" == *"|"* ]] || continue
    while IFS= read -r -d '|' n; do
      ! leaked_outside_mask "$n" || { R2_WHY="[${f%%|*}] the malformed value's line [$n] was printed outside its mask line"; return 1; }
    done <<< "${f#*|}|"
  done
}
p_ifr_5() { # opted in, key absent from the broad project: refused BEFORE the generic export.
  ifr_run true "$(ifr_payload 'del(.DOPPLER_TOKEN_INNGEST_FLIP_READ)')"
  ifr_refused inngest_flip_read_token_absent || return 1
  [[ "$LOADER_RC" -eq 1 ]] || { R2_WHY="rc=$LOADER_RC, want 1"; return 1; }
  # Only the pre-split stand-ins: none of the fixture's own project keys (HCLOUD_TOKEN, the control, ...).
  r2i_presplit_only || return 1
  ! env_has HCLOUD_TOKEN && ! env_has "$IFR_CONTROL_KEY" || { R2_WHY="a project key was exported before the refusal"; return 1; }
}
p_ifr_6() { # legacy arm: opted in -> the same not-delivered refusal before any read; not opted -> warning says withheld.
  ifr_run true "{}" "" "dp.st.LEGACY-FIXTURE"
  ifr_refused inngest_flip_read_token_absent || { R2_WHY="[opted] $R2_WHY"; return 1; }
  r2_no_secrets_call || { R2_WHY="[opted] a Doppler read ran before the refusal"; return 1; }
  ifr_no_stem_keys || { R2_WHY="[opted] $R2_WHY"; return 1; }
  STUB_HCLOUD_RO="hcloud-ro-ifr-fixture" ifr_run false "{}" "" "dp.st.LEGACY-FIXTURE"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[not opted] rc=$LOADER_RC"; return 1; }
  grep -q '^::warning title=infra-privileged::source=legacy .*inngest_flip_read_token=withheld' "$LOADER_DIR/stdout" \
    || { R2_WHY="[not opted] the legacy ::warning line lacks inngest_flip_read_token=withheld"; return 1; }
  ifr_no_stem_keys || { R2_WHY="[not opted] $R2_WHY"; return 1; }
}
p_ifr_6b() { # narrow arm: opted in -> the same refusal before its read; not opted -> notice says withheld, never delivered.
  local pl; pl="$(dc_payload | "$REAL_JQ" -c --arg t "$IFR_FIX" '. + {DOPPLER_TOKEN_INNGEST_FLIP_READ: $t}')"
  ifr_run true "$pl" "" "" soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  ifr_refused inngest_flip_read_token_absent || { R2_WHY="[opted] $R2_WHY"; return 1; }
  r2_no_secrets_call || { R2_WHY="[opted] a Doppler read ran before the refusal"; return 1; }
  STUB_DEPLOY_PAYLOAD="" ifr_run false "$pl" "" "" soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[not opted] rc=$LOADER_RC"; return 1; }
  grep -q '^::notice title=infra-privileged::source=tier_b_deploy_channel .*inngest_flip_read_token=withheld' "$LOADER_DIR/stdout" \
    || { R2_WHY="[not opted] the narrow notice lacks inngest_flip_read_token=withheld"; return 1; }
  ifr_no_stem_keys || { R2_WHY="[not opted] $R2_WHY"; return 1; }
  r2_no_fixture "$IFR_FIX" || { R2_WHY="[not opted] $R2_WHY"; return 1; }
}
p_ifr_7() { # another key holding a stem key's value: aliased, by name, nothing exported (either opt-in); trailing newlines.
  local o
  for o in false true; do
    ifr_run "$o" "$(ifr_payload '. + {IFR_ALIAS_FIXTURE: .DOPPLER_TOKEN_INNGEST_FLIP_READ}')"
    ifr_refused inngest_flip_read_token_aliased || { R2_WHY="[opt-in=$o] $R2_WHY"; return 1; }
    said "aliased=IFR_ALIAS_FIXTURE " || { R2_WHY="[opt-in=$o] did not name exactly aliased=IFR_ALIAS_FIXTURE"; return 1; }
    r2i_presplit_only || { R2_WHY="[opt-in=$o] $R2_WHY"; return 1; }
    ! leaked_outside_mask "$IFR_FIX" || { R2_WHY="[opt-in=$o] the value was printed outside its mask line"; return 1; }
  done
  local w f
  for w in alias-nl token-nl; do
    f='. + {IFR_NL_ALIAS_FIXTURE: (.DOPPLER_TOKEN_INNGEST_FLIP_READ + "\n")}'
    [[ "$w" == token-nl ]] && f='. + {IFR_NL_ALIAS_FIXTURE: .DOPPLER_TOKEN_INNGEST_FLIP_READ} | .DOPPLER_TOKEN_INNGEST_FLIP_READ += "\n\n"'
    ifr_run false "$(ifr_payload "$f")"
    ifr_refused inngest_flip_read_token_aliased || { R2_WHY="[$w] $R2_WHY"; return 1; }
    said "aliased=IFR_NL_ALIAS_FIXTURE " || { R2_WHY="[$w] did not name exactly aliased=IFR_NL_ALIAS_FIXTURE"; return 1; }
  done
}
p_ifr_7b() { # E1: canonical key absent, a _NEXT key's value copied under a NON-stem name -> aliased.
  ifr_run false "$(ifr_payload 'del(.DOPPLER_TOKEN_INNGEST_FLIP_READ) | . + {DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT: "ifr-next-alias-fixture", INNGEST_FLIPREAD: "ifr-next-alias-fixture"}')"
  ifr_refused inngest_flip_read_token_aliased || return 1
  said "aliased=INNGEST_FLIPREAD " || { R2_WHY="did not name exactly aliased=INNGEST_FLIPREAD"; return 1; }
  r2i_presplit_only || return 1
}
# ifr.8: the loader's OWN environ refusal still covers the name (and a lower-case spelling): the exact-case
# allow-list is not widened, so a broken withhold upstream turns a later loader red (CTO R3, F1).
IFR_ENV_NAMES=("DOPPLER""_TOKEN_INNGEST_FLIP_READ" "doppler""_token_inngest_flip_read")
p_ifr_9() { # Must-PASS: only unrelated keys, not opted in -> rc 0, state absent, no stem line.
  ifr_run false "$(ifr_payload 'del(.DOPPLER_TOKEN_INNGEST_FLIP_READ)')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  ifr_state_is absent || return 1
  ifr_no_stem_keys || return 1
  env_has HCLOUD_TOKEN || { R2_WHY="the generic export did not run"; return 1; }
}
# ifr.10 (CQ-4): openssl FAILING on the flip-read delimiter draw is the named cause=delimiter refusal, not a
# bare `set -e` exit. A jq shim writes a marker once the stem's alias/state programs ran (`--arg stem
# INNGEST_FLIP_READ`, the last jq calls before the draw); an openssl shim fails every call after that mark,
# so every earlier draw (export_pair stand-ins) still succeeds. The marker is an ABSOLUTE path baked into
# both shims: the loader re-homes itself (HOME=$loader_home), so $HOME is not the case dir there.
IFR_DELIMFAIL_BIN="$WORK/ifrdelimfailbin"
IFR_DELIMFAIL_MARK="$WORK/ifr-stem-seen"
assert_fixture_dir "$WORK"
mkdir -p "$IFR_DELIMFAIL_BIN"
printf '#!%s -p\np=""; for a in "$@"; do [[ "$p" == stem && "$a" == INNGEST_FLIP_READ ]] && : > %q; p="$a"; done\nexec %q "$@"\n' \
  "$_stub_bash" "$IFR_DELIMFAIL_MARK" "$REAL_JQ" > "$IFR_DELIMFAIL_BIN/jq"
printf '#!%s -p\n[[ ! -e %q ]] || exit 1\nexec %q "$@"\n' "$_stub_bash" "$IFR_DELIMFAIL_MARK" "$REAL_OPENSSL" > "$IFR_DELIMFAIL_BIN/openssl"
chmod +x "$IFR_DELIMFAIL_BIN/jq" "$IFR_DELIMFAIL_BIN/openssl"
p_ifr_10() {
  rm -f -- "$IFR_DELIMFAIL_MARK"
  LOADER_PATH="$IFR_DELIMFAIL_BIN:$LOADER_PATH" ifr_run true "$(ifr_payload)"
  [[ -e "$IFR_DELIMFAIL_MARK" ]] || { R2_WHY="the shim never saw the stem's jq program, so openssl never failed (not live)"; return 1; }
  rm -f -- "$IFR_DELIMFAIL_MARK"
  ifr_refused inngest_flip_read_token_malformed || return 1
  said "cause=delimiter" || { R2_WHY="a failed draw did not say cause=delimiter (rc=$LOADER_RC)"; return 1; }
  ! env_has HCLOUD_TOKEN || { R2_WHY="the generic export ran after the failed draw"; return 1; }
  ifr_no_stem_keys || return 1
  r2_no_fixture "$IFR_FIX" || return 1
}
# ifr.11 (SEC-2): the skip lines' `${k^^}` and jq's `ascii_upcase` must fold the SAME way. The loader runs
# under an inherited UTF-8 locale here, where bash alone would fold the dotless i (U+0131) and the long s
# (U+017F) to I and S; the step's `export LC_ALL=C` makes `${k^^}` ASCII-only, like jq. So such a key,
# with a distinct value, is exported and listed as a DOPPLER_ key by BOTH predicates, and one holding the
# token's value is refused as an alias (the fail-closed direction), named byte-sanitised.
IFR_FOLD_S=$'DOPPLER_TOKEN_INNGE\xc5\xbfT_FLIP_READ'
IFR_FOLD_I=$'DOPPLER_TOKEN_\xc4\xb1NNGEST_FLIP_READ'
p_ifr_11() {
  LC_ALL=C.UTF-8 bash -c 'k=$1; [[ "${k^^}" == *INNGEST_FLIP_READ* ]]' _ "$IFR_FOLD_S" \
    || { R2_WHY="harness: C.UTF-8 does not fold U+017F to S on this host, so the row cannot tell the folds apart"; return 1; }
  local -a EXTRA_ENV=(LC_ALL=C.UTF-8 LANG=C.UTF-8)
  ifr_run false "$(ifr_payload '. + {("DOPPLER_TOKEN_INNGE\u017fT_FLIP_READ"): "ifr-fold-s-fixture", ("DOPPLER_TOKEN_\u0131NNGEST_FLIP_READ"): "ifr-fold-i-fixture"}')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[distinct] rc=$LOADER_RC"; return 1; }
  local n f
  for n in "$IFR_FOLD_S" "$IFR_FOLD_I"; do
    # One heredoc header for the name. Never spell a word right after the two `<`: guard-vacuity-floor
    # reads that as a heredoc opener and blanks every later line, this file's floor included.
    [[ "$(grep -c -F -- "$n<<" "$LOADER_DIR/github_env" || true)" == 1 ]] \
      || { R2_WHY="[distinct] the Unicode-fold key was not exported: the skip folded it, jq did not"; return 1; }
    said "$n" || { R2_WHY="[distinct] the DOPPLER_ key notice does not list the Unicode-fold key"; return 1; }
  done
  for f in ifr-fold-s-fixture ifr-fold-i-fixture; do
    grep -qxF -- "$f" "$LOADER_DIR/github_env" || { R2_WHY="[distinct] value $f not in \$GITHUB_ENV"; return 1; }
  done
  r2_no_fixture "$IFR_FIX" || { R2_WHY="[distinct] $R2_WHY"; return 1; }
  ifr_run false "$(ifr_payload '. + {("DOPPLER_TOKEN_INNGE\u017fT_FLIP_READ"): .DOPPLER_TOKEN_INNGEST_FLIP_READ}')"
  ifr_refused inngest_flip_read_token_aliased || { R2_WHY="[alias] $R2_WHY"; return 1; }
  said "aliased=DOPPLER_TOKEN_INNGE??T_FLIP_READ " || { R2_WHY="[alias] did not name the key byte-sanitised (aliased=DOPPLER_TOKEN_INNGE??T_FLIP_READ)"; return 1; }
}
# ifr.12 (TD-5): the stem's boundary on the over-withhold side. Keys NEAR the stem (a prefix of it, its words
# reordered, another INNGEST key, the FLIP_READ tail alone) are still exported by both loops, so widening the
# skip to *INNGEST* or *FLIP_READ* reds here.
IFR_NEAR='. + {INNGEST_FLIP_REA: "ifr-near-prefix", INNGEST_READ_FLIP: "ifr-near-swap", DOPPLER_TOKEN_INNGEST_EVENT: "ifr-near-event", FLIP_READ_NEAR: "ifr-near-tail"}'
ifr_near_exported() { # <arm label>
  local kv
  for kv in INNGEST_FLIP_REA=ifr-near-prefix INNGEST_READ_FLIP=ifr-near-swap DOPPLER_TOKEN_INNGEST_EVENT=ifr-near-event FLIP_READ_NEAR=ifr-near-tail; do
    [[ "$(env_last "${kv%%=*}" || true)" == "${kv#*=}" ]] || { R2_WHY="[$1] the near-stem key ${kv%%=*} was not exported (the skip is wider than INNGEST_FLIP_READ)"; return 1; }
  done
}
p_ifr_12() {
  ifr_run false "$(ifr_payload "$IFR_NEAR")"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[broad] rc=$LOADER_RC"; return 1; }
  ifr_near_exported broad || return 1
  ifr_no_stem_keys || { R2_WHY="[broad] $R2_WHY"; return 1; }
  local pl; pl="$(dc_payload | "$REAL_JQ" -c --arg t "$IFR_FIX" ".DOPPLER_TOKEN_INNGEST_FLIP_READ = \$t | $IFR_NEAR")"
  STUB_DEPLOY_PAYLOAD="" ifr_run false "$pl" "" "" soleur-deploy-channel dp.st.DEPLOY-FIXTURE
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[narrow] rc=$LOADER_RC"; return 1; }
  ifr_near_exported narrow || return 1
  ifr_no_stem_keys || { R2_WHY="[narrow] $R2_WHY"; return 1; }
}
# ifr.13 (OBS-3, split by OBS-5 / DI-7 / SEC-8): the Tier-B state is `absent` only when NO stem-named key
# holds a value. A _NEXT or lower-case copy alone (the literal name missing OR empty) is withheld, and says
# `withheld_copy` -- never `withheld`, which a consumer-side check reads as "the literal name is held here".
# An empty literal name alone is absent.
p_ifr_13() {
  local f
  for f in 'del(.DOPPLER_TOKEN_INNGEST_FLIP_READ) | . + {DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT: "ifr-next-fixture"}' \
           'del(.DOPPLER_TOKEN_INNGEST_FLIP_READ) | . + {doppler_token_inngest_flip_read: "ifr-lower-fixture"}' \
           '.DOPPLER_TOKEN_INNGEST_FLIP_READ = "" | . + {DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT: "ifr-next-fixture"}'; do
    ifr_run false "$(ifr_payload "$f")"
    [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[$f] rc=$LOADER_RC"; return 1; }
    ifr_state_is withheld_copy || { R2_WHY="[$f] $R2_WHY"; return 1; }
    ifr_no_stem_keys || { R2_WHY="[$f] $R2_WHY"; return 1; }
  done
  ifr_run false "$(ifr_payload '.DOPPLER_TOKEN_INNGEST_FLIP_READ = ""')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="[empty] rc=$LOADER_RC"; return 1; }
  ifr_state_is absent || { R2_WHY="[empty] $R2_WHY"; return 1; }
}
# ifr.14a-d (OBS-5 / DI-7 / SEC-8): one row per state, each read as the WHOLE token from the tier_b notice.
# 14a withheld: not opted in, the literal name holds a value -- even beside a _NEXT copy (literal wins).
p_ifr_14a() {
  ifr_run false "$(ifr_payload '. + {DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT: "ifr-next-fixture"}')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  ifr_state_is withheld || return 1
  ifr_no_stem_keys || return 1
}
# 14b withheld_copy: not opted in, the literal name missing, only a _NEXT copy holds a value.
p_ifr_14b() {
  ifr_run false "$(ifr_payload 'del(.DOPPLER_TOKEN_INNGEST_FLIP_READ) | . + {DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT: "ifr-next-fixture"}')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  ifr_state_is withheld_copy || return 1
  ifr_no_stem_keys || return 1
}
# 14c absent: no stem-named key holds a value (a stem-named key with an EMPTY value does not count).
p_ifr_14c() {
  ifr_run false "$(ifr_payload 'del(.DOPPLER_TOKEN_INNGEST_FLIP_READ) | . + {DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT: ""}')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  ifr_state_is absent || return 1
}
# 14d delivered: opted in, the literal name holds a value, a _NEXT copy beside it is not delivered.
p_ifr_14d() {
  ifr_run true "$(ifr_payload '. + {DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT: "ifr-next-fixture"}')"
  [[ "$LOADER_RC" -eq 0 ]] || { R2_WHY="rc=$LOADER_RC"; return 1; }
  ifr_state_is delivered || return 1
  [[ "$(env_keys | grep -ci 'inngest_flip_read' || true)" == 1 && "$(env_last "$IFR_KEY")" == "$IFR_FIX" ]] \
    || { R2_WHY="want exactly the canonical name delivered; got [$(env_keys | grep -i 'inngest_flip_read' | paste -sd, -)]"; return 1; }
}

r2_row p_ifr_0  "ifr.0: inngest-flip-read-token True/TRUE/1/yes/' true'/'true '/'' -> inngest_flip_read_token_input_invalid before any Doppler call or env write; default is the string false"
r2_row p_ifr_1  "ifr.1: Tier B, not opted in -> no line and no TF_VAR_ twin for the name, the generic count and the exporting-keys notice exclude it (the control key listed), unrelated keys exported, notice withheld"
r2_row p_ifr_2  "ifr.2: lower/mixed/_NEXT/_OLD spellings (distinct values) never exported by the broad loop (either opt-in) nor the narrow loop; a _NEXT copy alone is withheld too"
r2_row p_ifr_3  "ifr.3: skip-set parity as behaviour -> GAR, the R2 stem, DOPPLER_TOKEN_TF and the flip-read stem (canonical/lower/_NEXT) are withheld identically by the broad and narrow loops; the control is exported by both"
r2_row p_ifr_4  "ifr.4: opted in, Tier B, present -> exactly one plain line, no TF_VAR_ twin, the ::add-mask:: line before the \$GITHUB_ENV write, notice delivered"
r2_row p_ifr_4b "ifr.4b: opted in, a multi-line / spaced / ';' / blank value -> inngest_flip_read_token_malformed, zero lines for the name, nothing exported, the value never printed"
r2_row p_ifr_5  "ifr.5: opted in, absent -> inngest_flip_read_token_absent, exit 1, none of the fixture's project keys in \$GITHUB_ENV (refused before the generic export)"
r2_row p_ifr_6  "ifr.6: legacy arm -> opted: inngest_flip_read_token_absent before any read; not opted: the ::warning line says inngest_flip_read_token=withheld"
r2_row p_ifr_6b "ifr.6b: narrow arm -> opted: inngest_flip_read_token_absent before its read; not opted: the notice says inngest_flip_read_token=withheld, never delivered"
r2_row p_ifr_7  "ifr.7: another key holding the token's value (also with trailing newlines on either side) -> inngest_flip_read_token_aliased naming it, either opt-in, nothing but stand-ins written"
r2_row p_ifr_7b "ifr.7b: canonical absent, a _NEXT value copied under the non-stem INNGEST_FLIPREAD -> inngest_flip_read_token_aliased (the stem-wide reference set, E1)"
for _n in "${IFR_ENV_NAMES[@]}"; do
  if pred_call p_h2b "$_n"; then pass "ifr.8: $_n in the loader's own environment is refused and named (doppler_cli_env_refused set=$_n, exit 1, no Doppler call)"
  elif [[ "$P_DEAD" == HARNESS-BLIND* ]]; then fail_id ifr.8 "ifr.8: $_n -- $P_DEAD"
  else fail_id ifr.8 "ifr.8: $_n -- ${P_DEAD:-$P_WHY}"; fi
done
r2_row p_ifr_9  "ifr.9: Must-PASS: only unrelated keys, not opted in -> rc 0, notice absent, no stem line, generic export ran"
r2_row p_ifr_10 "ifr.10: opted in, openssl FAILS on the flip-read delimiter draw -> inngest_flip_read_token_malformed cause=delimiter, nothing exported (not a bare set -e exit)"
r2_row p_ifr_11 "ifr.11: under an inherited UTF-8 locale, a U+017F / U+0131 stem look-alike is folded ASCII-only by the skip AND jq: exported and listed with a distinct value, refused as an alias with the token's value"
r2_row p_ifr_12 "ifr.12: near-stem keys (INNGEST_FLIP_REA, INNGEST_READ_FLIP, DOPPLER_TOKEN_INNGEST_EVENT, FLIP_READ_NEAR) are still exported by the broad and narrow loops"
r2_row p_ifr_13 "ifr.13: a _NEXT or lower-case stem copy alone (literal missing or empty) reads exactly inngest_flip_read_token=withheld_copy, an empty literal name alone reads absent"
r2_row p_ifr_14a "ifr.14a: not opted in, literal name held (a _NEXT copy beside it) -> exactly inngest_flip_read_token=withheld"
r2_row p_ifr_14b "ifr.14b: not opted in, literal name missing, only a _NEXT copy holds a value -> exactly inngest_flip_read_token=withheld_copy"
r2_row p_ifr_14c "ifr.14c: no stem-named key holds a value (an empty _NEXT) -> exactly inngest_flip_read_token=absent"
r2_row p_ifr_14d "ifr.14d: opted in, literal name held (a _NEXT copy beside it) -> exactly inngest_flip_read_token=delivered, only the canonical name written"

# HX.ifr-envfile (Guard 1 row 8): ifr.1 asserting against a fresh EMPTY file instead of the loader's
# $GITHUB_ENV must not pass -- its unrelated-keys clause is what makes "no stem line" non-vacuous.
_hx_ifr="$(eval "$(declare -f run_loader | sed '1s/^run_loader/_hx_real_run_loader/')"
  run_loader() { _hx_real_run_loader "$@"; assert_fixture_dir "$LOADER_DIR"; : > "$LOADER_DIR/github_env"; }
  R2_WHY=""; p_ifr_1 && echo GREEN; echo "$R2_WHY")"
[[ "$_hx_ifr" != *GREEN* && "$_hx_ifr" == *"withheld the unrelated keys too"* ]] \
  && pass "HX.ifr-envfile: ifr.1 refuses to pass when it reads an empty file instead of the loader's \$GITHUB_ENV" \
  || fail "HARNESS-BLIND: HX.ifr-envfile: ifr.1 gave [${_hx_ifr:0:160}] against an empty \$GITHUB_ENV"

# ---- IFR mutants (plan Guard 1 rows 1-7). Each is the REAL action.yml with ONE line changed inside a
# named range (i7 is a block MOVE), extracted through the same function, and must turn its NAMED row red.
ifr_mutant() { MUT_KIND=ifr r2_mutant "$@"; }
ifr_mutant "(i1) broad IFR skip removed"            tierb    's/^(\s*)\[\[ "\$\{k\^\^\}" == \*"\$IFR_STEM"\* \]\] && continue$/$1:/' p_ifr_1
ifr_mutant "(i1b) broad IFR skip removed"           tierb    's/^(\s*)\[\[ "\$\{k\^\^\}" == \*"\$IFR_STEM"\* \]\] && continue$/$1:/' p_ifr_3
ifr_mutant "(i2) narrow IFR skip removed"           narrow   's/^(\s*)\[\[ "\$\{k\^\^\}" == \*"\$IFR_STEM"\* \]\] && continue$/$1:/' p_ifr_2
ifr_mutant "(i2b) narrow IFR skip removed"          narrow   's/^(\s*)\[\[ "\$\{k\^\^\}" == \*"\$IFR_STEM"\* \]\] && continue$/$1:/' p_ifr_3
ifr_mutant "(i3a) broad IFR skip exact-name"        tierb    's/"\$\{k\^\^\}" == \*"\$IFR_STEM"\*/"\${k^^}" == "\$IFR_NAME"/' p_ifr_2
ifr_mutant "(i3an) narrow IFR skip exact-name"      narrow   's/"\$\{k\^\^\}" == \*"\$IFR_STEM"\*/"\${k^^}" == "\$IFR_NAME"/' p_ifr_2
ifr_mutant "(i3b) broad IFR skip case-sensitive"    tierb    's/"\$\{k\^\^\}" == \*"\$IFR_STEM"\*/"\$k" == *"\$IFR_STEM"*/' p_ifr_2
ifr_mutant "(i3bn) narrow IFR skip case-sensitive"  narrow   's/"\$\{k\^\^\}" == \*"\$IFR_STEM"\*/"\$k" == *"\$IFR_STEM"*/' p_ifr_2
ifr_mutant "(i4) opt-in writer switched to export_pair" tierb 's/^(\s*)printf .%s<<%s\\n%s\\n%s\\n. "\$IFR_NAME" .*$/$1export_pair "\$IFR_NAME" "\$ifr_val"/' p_ifr_4
ifr_mutant "(i5a) IFR alias reference set exact-name only" tierb 's/^(\s*ifr_aliased="\$\(alias_names "\$payload" "\$IFR_NAME" )"\$IFR_STEM"\)"$/$1"")"/' p_ifr_7b
ifr_mutant "(i5b) shared alias helper's DOPPLER_TOKEN_TF call broken" tierb 's/^(\s*dtf_aliased="\$\(alias_names "\$payload" )"\$DTF_NAME" ""\)"$/$1"" "")"/' p_dtf_7
ifr_mutant "(i5c) IFR alias check only when opted in" tierb   's/^(\s*)if \[\[ -n "\$ifr_aliased" \]\]; then$/$1if [[ -n "\$ifr_aliased" \&\& "\$ifr_opted" == true ]]; then/' p_ifr_7
ifr_mutant "(i6) unknown_doppler_keys stem exclusion dropped" presplit 's/^(\s*)\| select\(ascii_upcase \| contains\(\\\$ifr\) \| not\)$/$1| ./' p_ifr_1
ifr_mutant "(i0) input check deleted"               inputs   's/^(\s*)case "\$\{INNGEST_FLIP_READ_OPT_IN:-\}" in true\|false\) ;; \*\) ifr_refuse_input ;; esac$/$1:/' p_ifr_0
ifr_mutant "(i6l) legacy-arm opt-in refusal deleted" legacy  's/^(\s*)if \[\[ "\$\{INNGEST_FLIP_READ_OPT_IN\}" == "true" \]\]; then .*ifr_refuse_absent .*; fi$/$1:/' p_ifr_6
ifr_mutant "(i6n) narrow-arm opt-in refusal deleted" narrow  's/^(\s*)if \[\[ "\$\{INNGEST_FLIP_READ_OPT_IN\}" == "true" \]\]; then ifr_refuse_absent .*; fi$/$1:/' p_ifr_6b
ifr_mutant "(i4b) malformed refusal disarmed"       tierb    's/^(\s*)if \[\[ "\$ifr_opted" == true && -n "\$ifr_val" \]\] && ! _bearer_ok "\$ifr_val"; then$/$1if false; then/' p_ifr_4b
# (i7, Guard 1 row 7) The opted-in-and-absent refusal MOVED to after the generic export loop.
r2_move_mutant "(i7) IFR absent refusal moved after the generic export" p_ifr_5 \
  "# (#12158, D5) An opted-in job whose broad project lacks" 'if [[ "$ifr_opted" == true && -z "$ifr_val" ]]; then' before \
  "the absent refusal moved after the generic export"
# Review-round mutants: CQ-4 (i9), SEC-2 (IFR.lc-all), TD-5 (i8a/i8b/i8an/i8bn), OBS-3 (i11).
ifr_mutant "(i9) delimiter draw failure unguarded"  tierb    's/ \|\| ifr_delim=""$//' p_ifr_10
body_mutant IFR.lc-all $'        export LC_ALL=C\n' '' p_ifr_11
ifr_mutant "(i8a) broad IFR skip widened to INNGEST"    tierb  's/"\$\{k\^\^\}" == \*"\$IFR_STEM"\*/"\${k^^}" == *"INNGEST"*/' p_ifr_12
ifr_mutant "(i8b) broad IFR skip widened to FLIP_READ"  tierb  's/"\$\{k\^\^\}" == \*"\$IFR_STEM"\*/"\${k^^}" == *"FLIP_READ"*/' p_ifr_12
ifr_mutant "(i8an) narrow IFR skip widened to INNGEST"  narrow 's/"\$\{k\^\^\}" == \*"\$IFR_STEM"\*/"\${k^^}" == *"INNGEST"*/' p_ifr_12
ifr_mutant "(i8bn) narrow IFR skip widened to FLIP_READ" narrow 's/"\$\{k\^\^\}" == \*"\$IFR_STEM"\*/"\${k^^}" == *"FLIP_READ"*/' p_ifr_12
ifr_mutant "(i11) state keyed on the literal name only" tierb 's/^(\s*)if \[\[ -z "\$ifr_val" && "\$ifr_stem_held" == 0 \]\]; then$/$1if [[ -z "\$ifr_val" ]]; then/' p_ifr_13
# OBS-5 / DI-7 / SEC-8: the copy-only state folded back into `withheld` (renamed, or its branch disarmed).
ifr_mutant "(i12) copy-only state renamed withheld"  tierb    's/^(\s*)ifr_state="withheld_copy"$/$1ifr_state="withheld"/' p_ifr_14b
ifr_mutant "(i12b) copy-only branch disarmed"         tierb    's/^(\s*)elif \[\[ -z "\$ifr_val" \]\]; then$/$1elif false; then/' p_ifr_13
# ifr.8's mutant: the exact-case allow-list widened to the flip-read name -> the environ refusal no longer fires.
body_mutant G2.2e.ifr-allow 'DOPPLER_TOKEN_TF_OPT_IN|DOPPLER_TOKEN_TF)' 'DOPPLER_TOKEN_TF_OPT_IN|DOPPLER_TOKEN_TF|DOPPLER_TOKEN_INNGEST_FLIP_READ)' p_h2b "DOPPLER""_TOKEN_INNGEST_FLIP_READ"

# ---- Verdict --------------------------------------------------------------
#
# Failures print FIRST, then the floor. The floor must enforce ITSELF -- a direct printf
# and its own `exit 1`, never a `FAILURES+=(...)` that the verdict block below reads.
#
# That was a real defect here, and guard-vacuity-floor.test.sh named it exactly: its
# mutant slices the `if` plus the CONTIGUOUS simple assignments above it, zeroes every
# counter, and runs THAT. A floor whose body only appends to an array exits 0 in that
# slice, because the verdict block that reads the array is not in it -- so the floor is
# "enforced THROUGH the machinery it guards" and a one-line edit disarming every assertion
# disarms the floor too. ADR-193.
# ---- #13627: the RED set, by row id, against EXPECTED_RED_2A --------------------
#
# The failing-test commit (2a) declared which rows it turns red; the fix commit (2b) turns them
# all green. Printed here, by `diff`, so the declaration and the measurement cannot drift: an
# empty RED set is the fixed state, a set equal to EXPECTED_RED_2A is the 2a state, and anything
# else is printed as a diff. (The verdict below is unaffected: any failure still exits 1.)
assert_fixture_dir "$WORK"
printf '%s\n' "${RED_IDS[@]}" | sort -u | sed '/^$/d' > "$WORK/red-ids.measured"
printf '%s\n' "${EXPECTED_RED_2A[@]}" | sort -u > "$WORK/red-ids.expected"
if [[ ! -s "$WORK/red-ids.measured" ]]; then
  printf '\n#13627 rows: all GREEN (no row id is red).\n'
elif cmp -s "$WORK/red-ids.measured" "$WORK/red-ids.expected"; then
  printf '\n#13627 RED set == EXPECTED_RED_2A (%s) -- the failing-test state, before the fix.\n' "$(paste -sd' ' "$WORK/red-ids.measured")"
else
  printf '\n#13627 RED set DIFFERS from EXPECTED_RED_2A (< expected, > measured):\n'
  diff "$WORK/red-ids.expected" "$WORK/red-ids.measured" | grep '^[<>]' || true
fi

# ---- LATE dispatch re-validation (the launder defence) --------------------
#
# The instrument self-test at the top is a POINT-IN-TIME sample: it proves the helpers
# worked once, before any row, and never looks again. One line inserted after it --
#
#     fail() { PASSES=$((PASSES + 1)); printf '[ok-LAUNDERED] %s\n' "$1"; }
#
# -- routes every subsequent failure into the PASS counter. The failures vanish, the
# floor below still reconciles because the inflation exactly replaces them, and the suite
# prints "N passed, 0 failed" over a SUT with its decision logic deleted. Measured: the
# whole META_FILTER removed plus that one line = green.
#
# So re-drive both helpers HERE, after every row, and require both counters to move. A
# laundered fail() increments PASSES instead of FAILURES and is caught by the second
# clause. Reported with printf + exit, never through the helpers under test.
_LATE_P="$PASSES"; _LATE_F="${#FAILURES[@]}"
pass "late dispatch re-validation: pass() still increments (EXPECTED)"
fail "late dispatch re-validation: fail() still records (EXPECTED — not a real failure)"
if [[ "$PASSES" -ne "$((_LATE_P + 1))" || "${#FAILURES[@]}" -ne "$((_LATE_F + 1))" ]]; then
  printf 'LATE DISPATCH RE-VALIDATION FAILED: pass() moved %s->%s (want +1), fail() moved %s->%s (want +1). The assertion machinery was neutered or laundered AFTER the opening self-test.\n' \
    "$_LATE_P" "$PASSES" "$_LATE_F" "${#FAILURES[@]}" >&2
  exit 2
fi
# Undo the two synthetic verdicts so the floor and the summary below count real rows only.
PASSES=$((PASSES - 1))
unset 'FAILURES[-1]'

printf '\n%s: %s passed, %s failed\n' "$SUITE" "$((PASSES - 1))" "${#FAILURES[@]}"
if [[ "${#FAILURES[@]}" -gt 0 ]]; then
  printf '  - %s\n' "${FAILURES[@]}"
fi

# 55 -> 70 (#8609): Guard 8 rows 8.1, 8.2, 8.p, 8.3, 8.4 (15 assertions). Measured: 70 ran.
# 70 -> 78 (#8609 review): rows 8.5 (3), 8.6 (3), 8.7 (2). Row 8.8 (2) is vendor-gated like row 9 and
# is NOT counted, so the floor holds on a runner with no authorized pinned CLI. Measured: 78 ran.
# BOTH operands are literals on the lines IMMEDIATELY above the `if`. The subtrahend was
# `SELFTEST_PASSES`, bound ~200 lines up at the instrument self-test -- and a name bound
# further up is UNBOUND in the mutant slice, so the mutant dies at `set -u` and the floor
# scores CONSTRUCTION FAILURE rather than FIRES. The literal is safe because the self-test
# already asserts `PASSES == 1` at that point and aborts otherwise.
# 117 -> 118 (review, 2026-10-22): row1c asserts the arm read only through modelled argv (the stub's refusals are logged as MISS).
# 78 -> 117 (#9927 item 8b): the rewritten legacy-arm rows (1c, 1d, 1f), the new rows 1h and 1i, the two Guard 1 mutants and the
# site B block (the consumer-guard rows live in token-drift-workflow-causes.test.sh, R6). Measured: 117 ran, with rows 8.8 and 9 skipped (no pinned CLI, no DOPPLER_TOKEN) as on the CI runner.
# 118 -> 146 (#9294): the narrow deploy-channel rows -- dc1 (3), dc2 (4), dc3 (10), dc4 (6), the dc5 mutants (4)
# and dc6 (1). Measured: 146 ran.
# 146 -> 159 (#9294 review round 1): dc3 +3 (call cardinality, the STUB_DEPLOY_PAYLOAD marker, the
# broad-fixture negative), dc4 +1 (the delivered-flag forced-false pin), dc7 (3), dc8 (2), dc9 (4).
# Measured: 159 ran.
# 159 -> 175 (Ref #12742): the Doppler download rows D1 (4), D2 (3), D3 (4), D4 (3), D5 (2). Measured: 175 ran.
# 175 -> 176 (2026-12-02, #13199 P2): row3 maps CF_API_TOKEN_R2_SOLEUR -> TF_VAR_cf_api_token_r2_soleur. Measured: 176 ran.
# 176 -> 206 (2026-12-06, #13199 P3): Guard R2 rows, mutants and dc4's R2 arm. Measured: 206 ran.
# 206 -> 221 (2026-12-06, #13199 P3 review): gar.1, r2.10, r2.11, r2.12 (+3 wiring mutants), r2.8 (+2),
# r2.6c differential (-1 net 0), mutants (h)-(m) (6). Measured: 221 ran.
# 221 -> 308 (2026-12-07, #13627): S.1-S.3 (3), E1-E6 and H1 (liveness + vector, 14), E7, E9, H2, H3,
# H3b, F1, F2, I1 (8), H2b (8 names), the HX harness rows (5), the shell mutant battery M1 (6), M2, M3,
# M5 (6), and the fix-commit mutants G1 (19), G2 (13), G3 (3). Measured: 308 ran, rows 8.8 and 9 skipped.
# 308 -> 318 (2026-12-07, #13627 CTO ruling: the smoke job moved to shell-launch-smoke.yml): S.4 (1) and its
# clause mutants S4.on, .permissions, .environment, .secrets, .persist, .fixture-twice, .order, .shell, .if (9).
# Measured: 318 ran.
# 318 -> 335 (2026-12-08, #13627 review): DOPPLER_PASSPHRASE joins H2b and G2.2e (2), H4/H5/H6 (3) and their
# mutants G2.2h/i/j (3), HX.live x3 and HX.dispatch x2 (5), G1.8 and S4.paths/.plant-comment/.control-exit (4).
# Measured: 335 ran.
# 335 -> 337 (2026-12-08, #13627 fix round): HX.r2-dispatch (r2_mutant/r2_row refuse an undefined predicate)
# and S4.runner-labels (the smoke matrix covers every loader runner label); L1 and mutants L1.lc-all/.language (3);
# HX.live-mask0/-mask2 (2, e_live's mask-count reject clause).
# 337 -> 342: measured at the start of #13623-B/#13626 (2026-12-08); the history above stops at 337.
# 342 -> 384 (2026-12-08, #13623-B + #13626): r2i.1-r2i.12 (12), dtf.0-dtf.8 (9), HX.r2i-source,
# HX.r2i-stubtoken, HX.dtf-fixture (3), mutants m1, m2, m2b, m3, m4, m5, m6, m7, m8, G2.1, G2.3, G2.5,
# G3.2, G3.3, G3.4, G3.6 (16) and the two r2.12 wiring mutants for DP_R2 / DOPPLER_TOKEN_TF_OPT_IN (2).
# Measured: 384 ran, rows 8.8 and 9 skipped (no pinned CLI, no DOPPLER_TOKEN) as on the CI runner.
# 384 -> 402 (2026-12-09, #13623-B/#13626 review round 2): r2i.13-r2i.17 (5), sh.1, sh.2, an.5 (3),
# HX.r2-row (1), mutants G3.2n, row4.meta, sh.s, sh.b, sh.n, c.a, q1, an5, sec1 (9). row4 is reshaped
# (net 0). Measured: 402 ran, rows 8.8 and 9 skipped.
# 402 -> 411 (2026-12-09, #13623-B/#13626 review round 3): an.6, cl.1 (2), mutants G3.f, G3.t, sh.l, c.d,
# cl.b, an6 (6), HX.r2-lines-dispatch (1). r2i.14/r2i.15/F1/F2/sh.1/sh.2 widened in place (net 0).
# Measured: 411 ran, rows 8.8 and 9 skipped.
# 411 -> 419 (2026-12-10, #13623 R2-O4 follow-up): mutants w1-w7, w9 (8); r2.6, r2.6d, r2.10, r2i.1, r2i.7,
# r2i.8, r2i.17 reshaped in place (net 0). Measured: 419 ran, rows 8.8 and 9 skipped.
# 419 -> 424 (2026-12-10, #13623 review round 1: Q7 stem, a key whose upper-cased name contains
# CF_API_TOKEN_R2 is an R2 copy): r2.13, r2i.18 (2), mutants w8, w10-w13 (5); w1 deleted (w4 covers it)
# and r2.6d folded into one predicate row (-2); r2.10, r2.8, r2i.7, r2i.8 and mutants a, e, k, l, w2, w5,
# w6, w9 reshaped in place (net 0). Measured: 424 ran, rows 8.8 and 9 skipped.
# 424 -> 430 (2026-12-10, #13623 review round 2: the stem's boundary, its narrow-arm skip and its self-check
# pinned): r2.14 (1), mutants w10n, w14, w15, sd1, w16 (5); r2.5, r2.13, r2i.8 widened in place and m7/w8
# moved onto one r2_move_mutant helper (net 0). Measured: 430 ran, rows 8.8 and 9 skipped.
# 430 -> 432 (2026-12-10, #13623 review round 3: both R2_NAMES indices and the stem's front pinned):
# mutants sd2, w14l (2); r2.14 and r2i.8 widened in place (net 0). Measured: 432 ran, rows 8.8 and 9 skipped.
# 432 -> 438 (2026-12-10, #13623 review round 4: trailing newlines in the alias checks, the warning's name
# sanitiser): r2i.19 (1), mutants nl1-nl4, w17 (5); dtf.7, r2i.8, r2i.18, r2.14 widened in place, w16 re-aimed
# and the w1 tombstone deleted (net 0). Measured: 438 ran, rows 8.8 and 9 skipped.
# 438 -> 441 (2026-12-10, #13623 post-final-panel fixes: multi-newline stripping and normalise-then-filter
# order): mutants nl5, ord1, ord2 (3); r2i.19, dtf.7, r2i.8, r2.13, r2i.18 widened in place (net 0).
# Measured: 441 ran, rows 8.8 and 9 skipped.
# 441 -> 508 (2026-12-12, #13696 loader residual routes): H2c (8), H2d (1), H5b (1), new-9 M5.* (9),
# G2.2e.* (+4 net), G1.5.* (+9), G1.8-curl (1), S4.paths-mint (1), S2.* wrapper/trap/tar/proc-subst/vacuity/mustpass (18),
# S3.exec.* clean + 6 failure arms + 9 deletion/comment mutants (16). Measured: 508 real (509 passed - 1 selftest), rows 8.8 and 9 skipped.
# 508 -> 552 (2026-12-12, #13696 review fix rounds 1-5): +4 H2c DNS/curl vars, +1 G2.2d-empty, +1 G3.legacy,
# +36 S2.* closed-subset & cause-asserted parser mutants (incl. param-exp, flat adjacent-)) (( ))/$(( )),
# for((, ANSI-C/locale quoting, closed sed s/// allow-list, nested-dq-subst-case), +1 S3.exec.authrc0
# (+1 pre-existing headroom = +44). Measured: 552 real.
# 552 -> 587 (2026-12-17, #12158 D2-3 PR 1: the inngest flip-read token withheld by default): ifr.0-ifr.7b
# and ifr.9 (12), ifr.8 x2 names (2), HX.ifr-envfile (1), mutants i0, i1, i1b, i2, i2b, i3a, i3an, i3b, i3bn,
# i4, i4b, i5a, i5b, i5c, i6, i6l, i6n (17), i7 (1), G2.2e.ifr-allow (1) and the r2.12 wiring mutant for
# INNGEST_FLIP_READ_OPT_IN (1) = +35; r2.12 widened and nl3, nl4, nl5, ord2 re-aimed at the shared alias_names
# helper in place (net 0). Measured: 593 real (558 before), rows 8.8 and 9 skipped.
# 587 -> 603 (2026-12-17, #12158 review fix round, TD-6: the floor is now the EXACT measured count, no slack):
# ifr.10 (CQ-4), ifr.11 (SEC-2), ifr.12 (TD-5), ifr.13 (OBS-3) (4); mutants i9, IFR.lc-all, i8a, i8b, i8an,
# i8bn, i11 (7) = +11. Measured: 604 passed - 1 selftest = 603 real (592 real before this round), rows 8.8
# and 9 skipped. Adding or removing an assertion moves this number in the same edit.
# 603 -> 609 (2026-12-17, #12158 review fix round 2, OBS-5 / DI-7 / SEC-8: the copy-only state split out as
# `withheld_copy`): ifr.14a-d, one row per state (4); mutants i12, i12b (2) = +6. ifr.1/4/9/13 now read the exact
# state token (in place, net 0). Counted: the IFR section ran 6 more [ok] lines than before on an isolated copy
# (/var/tmp/fix-loader-census, every IFR row and mutant green); the full suite did not finish inside 300 s here.
SELFTEST_PASSES=1
MIN_ASSERTIONS=609
REAL=$((PASSES - SELFTEST_PASSES))
if [[ "$REAL" -lt "$MIN_ASSERTIONS" ]]; then
  printf 'ANTI-VACUITY FLOOR: only %s real assertions ran, floor is %s — rows were skipped, truncated, or the assertion machinery was neutered.\n' "$REAL" "$MIN_ASSERTIONS" >&2
  exit 1
fi

[[ "${#FAILURES[@]}" -eq 0 ]] || exit 1
exit 0
