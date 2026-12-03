#!/usr/bin/env bash
# shellcheck disable=SC1090  # SUT path is worktree-relative (non-constant source) by design
# Test for the operator-digest provisioning bootstrap (#5085, plan §AC8).
#
# The script provisions the PRIVATE jikig-ai/operator-digest repo: it reads ANTHROPIC_API_KEY
# from Doppler and sets it as an Actions secret. The load-bearing safety properties are:
#   - the secret value is delivered to `gh secret set` via STDIN, never on argv (argv is visible
#     in `ps`, run logs, and shell history — an argv secret is a leak);
#   - an EMPTY Doppler value fails the run loudly, rather than silently setting an empty secret
#     (which would make every digest run fail the OIDC/synthesis step with a confusing error).
#
# It exercises the script's functions directly (the script guards `main` behind a BASH_SOURCE
# check, so sourcing it is side-effect-free) under mocked `gh` / `doppler` on PATH.
#
# Exit codes: 0 = all pass; 1 = an assertion failed; 2 = script missing.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROVISION="${SCRIPT_DIR}/../skills/operator-digest/scripts/provision-operator-digest-repo.sh"

if [[ ! -r "$PROVISION" ]]; then
  echo "FAIL: provisioning script not found at ${PROVISION}" >&2
  echo "=== operator-digest-provision: 0 passed, 1 failed (script missing) ===" >&2
  exit 2
fi

pass=0
fail=0
ok()   { pass=$((pass+1)); }
bad()  { fail=$((fail+1)); echo "FAIL: $1" >&2; }

tmproot="$(mktemp -d)"
trap 'rm -rf "$tmproot"' EXIT

# --- Structural: the secret reaches gh via stdin (a pipe), never via --body on argv ---
if grep -qE '\|[[:space:]]*gh secret set' "$PROVISION"; then ok; else
  bad "secret must be piped into 'gh secret set' (stdin), found no '| gh secret set'"; fi
if grep -E 'gh secret set' "$PROVISION" | grep -cE >/dev/null -- '--body'; then
  bad "'gh secret set' must NOT use --body (argv secret leak)"; else ok; fi

# --- Behavioral harness: a mock PATH that captures gh argv + stdin ---
make_mockbin() {  # <mockdir> <doppler-output>
  local dir="$1" doppler_out="$2"
  mkdir -p "$dir"
  cat > "$dir/gh" <<EOF
#!/usr/bin/env bash
# Capture argv and (for 'secret set') stdin, so the test can prove no argv leak. The stdin read is the FIRST statement: a stub that
# exits unread makes the producer's printf take SIGPIPE under pipefail (#9217).
case " \$* " in *" secret set "*) [ -t 0 ] || timeout 2 cat > "${dir}/gh.stdin" ;; esac
printf '%s\n' "\$*" >> "${dir}/gh.argv"
exit 0
EOF
  cat > "$dir/doppler" <<EOF
#!/usr/bin/env bash
printf '%s' '${doppler_out}'
exit 0
EOF
  chmod +x "$dir/gh" "$dir/doppler"
}

# --- Behavioral 1: EMPTY Doppler value → fetch_secret fails loud (non-zero) ---
empty_dir="${tmproot}/empty"
make_mockbin "$empty_dir" ""
rc=0
( PATH="${empty_dir}:$PATH"; source "$PROVISION"; fetch_secret ) >/dev/null 2>&1 || rc=$?
if [[ "$rc" -ne 0 ]]; then ok; else bad "fetch_secret must exit non-zero on an EMPTY Doppler value (got rc=$rc)"; fi

# --- Behavioral 2: non-empty Doppler value → fetch_secret succeeds (exit 0) ---
good_dir="${tmproot}/good"
make_mockbin "$good_dir" "sk-ant-FAKEVALUE"
rc=0
( PATH="${good_dir}:$PATH"; source "$PROVISION"; fetch_secret ) >/dev/null 2>&1 || rc=$?
if [[ "$rc" -eq 0 ]]; then ok; else bad "fetch_secret must exit 0 on a non-empty Doppler value (got rc=$rc)"; fi

# --- Behavioral 3: set_secret delivers the value via stdin, NOT argv ---
set_dir="${tmproot}/setsec"
make_mockbin "$set_dir" "irrelevant"
SENTINEL="STDIN-ONLY-SENTINEL-9f3a2b"
( PATH="${set_dir}:$PATH"; source "$PROVISION"; set_secret "$SENTINEL" ) >/dev/null 2>&1 || true
if [[ -f "${set_dir}/gh.stdin" ]] && grep -qF "$SENTINEL" "${set_dir}/gh.stdin"; then ok; else
  bad "set_secret must write the secret to gh's STDIN (sentinel not captured)"; fi
if [[ -f "${set_dir}/gh.argv" ]] && grep -qF "$SENTINEL" "${set_dir}/gh.argv"; then
  bad "secret value leaked onto gh argv (must be stdin-only)"; else ok; fi

# --- #13331: the script writes only with --apply ---------------------------------------------
# Every stub logs its argv to one file. A refusal must leave that file empty: rc 64 alone is not
# the property (a gate that called gh first and exited 64 afterwards would satisfy it).
# Canonical fixture-dir guard (byte-identical to plugins/soleur/test/test-helpers.sh); the relative-path
# ratchet recognises only this executed statement before a write into a fixture root.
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
make_logbin() {  # <dir>
  local dir="$1" t
  assert_fixture_dir "$dir"
  mkdir -p "$dir"
  for t in gh doppler; do
    cat > "$dir/$t" <<EOF
#!/usr/bin/env bash
[ -t 0 ] || timeout 2 cat >/dev/null
printf '%s %s\n' "$t" "\$*" >> "${dir}/calls"
case "\$*" in *"secrets get"*) printf 'sk-ant-FAKEVALUE' ;; esac
exit 0
EOF
    chmod +x "$dir/$t"
  done
}
gate_rows=0
gate() {  # <label> <expected-rc|any> <calls: empty|nonempty> [args...]
  local label="$1" want="$2" calls="$3" d rc=0; shift 3
  gate_rows=$((gate_rows+1))
  d="${tmproot}/gate${gate_rows}"; make_logbin "$d"
  env -u OPERATOR_GH_LOGIN PATH="${d}:$PATH" bash ${XFLAG:-} "$PROVISION" "$@" </dev/null >"${d}/out" 2>"${d}/err" || rc=$?
  if [[ "$want" != any && "$rc" -ne "$want" ]]; then bad "${label}: rc=${rc}, want ${want}"; return; fi
  if [[ "$want" == any ]] && [[ "$rc" -eq 64 || "$rc" -eq 78 ]]; then bad "${label}: refused (rc=${rc})"; return; fi
  if [[ "$calls" == empty && -s "${d}/calls" ]]; then bad "${label}: called $(head -1 "${d}/calls")"; return; fi
  if [[ "$calls" == nonempty && ! -s "${d}/calls" ]]; then bad "${label}: reached no gh/doppler call"; return; fi
  if [[ "$want" == 64 ]] && ! grep -qi usage "${d}/err"; then bad "${label}: no usage on stderr"; return; fi
  if [[ "$want" == 0 && "$calls" == empty ]] && ! grep -qi usage "${d}/out"; then bad "${label}: no usage on stdout"; return; fi
  ok
}
gate "no args refuses" 64 empty
gate "unknown arg refuses" 64 empty --bogus
gate "--apply with an extra arg refuses" 64 empty --apply extra
gate "--help prints usage" 0 empty --help
gate "-h prints usage" 0 empty -h
# rc is not asserted: the stubs cannot satisfy every later step (operator-login resolution);
# the property is that --apply gets past the gate to the first gh/doppler call.
gate "--apply reaches gh/doppler" any nonempty --apply
XFLAG=-x gate "--apply under xtrace refuses with 78" 78 empty --apply
# Floor: a literal bound adjacent to the test and a direct exit, so a neutered bad() cannot
# disarm it (guard-vacuity-floor.test.sh builds a mutant from exactly this block).
PROVISION_GATE_MIN_ROWS=7
if [[ "$gate_rows" -lt "$PROVISION_GATE_MIN_ROWS" ]]; then
  printf 'FAIL anti-vacuity: only %s gate row(s) ran, floor is %s\n' "$gate_rows" "$PROVISION_GATE_MIN_ROWS" >&2
  exit 1
fi

echo "=== operator-digest-provision: ${pass} passed, ${fail} failed ===" >&2
[[ "$fail" == 0 ]]
