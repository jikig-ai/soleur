#!/usr/bin/env bash
#
# Pre-destroy interlocks of the Inngest host dispatch paths: tests/scripts/lib/inngest-replace-preflight.sh
# (plan: knowledge-base/project/plans/archive/20261209-001122-2026-12-08-fix-inngest-host-dispatch-pre-destroy-interlocks-plan.md, Guards 1-3,
# Deepen-Pass Corrections D1-D5, D7, D9, D10, D12-D14).
#
# Guard 1 - `scope`: pinned version + arch must equal ledger row 6's single `verified for Inngest vX.Y.Z linux <arch> only`
#   sentence; the row is selected by label prefix, exactly one hit, exactly one sentence; `--plan` re-derives the arch
#   from the plan and a missing/null/unknown server_type is an instrument-fault, never a fallback.
# Guard 2 - `names`: the CHKEOF heredoc body of cloud-init-inngest.yml is EXTRACTED and EXECUTED (shape-pinned, `env -i`,
#   stub doppler), so the six-name floor and the admitted set are the file's own, not a copy.
# Guard 3 - `image`: `crane config` Env must carry exactly one INNGEST_CLI_VERSION= and INNGEST_CLI_SHA256= (exact names)
#   equal to inngest.tf; one reader serves the IREF pin and `scope --image-tag`.
#
# Every external executable is a stub that accepts exactly its modelled argv and exits 64 otherwise, appending to a
# refusal log; the suite asserts the control log EMPTY and gives each selector mutant (-c dev, -p dropped, crane manifest,
# a wrong download URL, a token left in crane's environment) its own log, which must be NON-empty.
#
# Harness conventions: code-edit rows run as MUTANTS of a COPY of the script (sed, the edit must LAND on the expected
# diff-line count, and the named scenario must stop behaving as the real script does); the unmutated control runs first
# and must be clean; floors are reported with printf + exit, never through pass()/fail().
#
# Run: bash apps/web-platform/infra/inngest-replace-preflight.test.sh
# Presence under apps/web-platform/infra/ IS registration - derived and run by run-registered-suites.sh (#8736).

# The sed mutation expressions are deliberately single-quoted literals.
# shellcheck disable=SC2016
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../../.." && pwd)"
SCRIPT="$ROOT/tests/scripts/lib/inngest-replace-preflight.sh"
REAL_TF="$DIR/inngest.tf"
REAL_VARS="$DIR/variables.tf"
REAL_CI="$DIR/cloud-init-inngest.yml"
REAL_LEDGER="$ROOT/scripts/encryption-posture-ledger.json"
PREFIX='dedicated inngest host -> web-platform app sdk_url poll'
FLIP_TOKEN='dp.st.synthetic-flip-read-token'
GH_FAKE='ghp_SYNTHETICSYNTHETICSYNTHETIC0123456789'
ACTOR='synthetic-actor'
VALUE_SENTINEL='VALUE-SENTINEL-9f3a'

passes=0; fails=0; MUTANTS_RUN=0
FAILURES=()
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAILURES+=("$1"); fails=$((fails + 1)); printf '  FAIL %s\n       %s\n' "$1" "${2:-}"; }

# Instrument self-test (ADR-193): drive both helpers once in a subshell; both counters must move.
_st="$( (pass x >/dev/null; fail y >/dev/null; printf '%s %s %s' "$passes" "$fails" "${#FAILURES[@]}") )"
if [ "$_st" != "1 1 1" ]; then
  printf 'FAIL INSTRUMENT: pass()/fail() self-test read "%s", expected "1 1 1"\n' "$_st" >&2; exit 1
fi

# Canonical copy of plugins/soleur/test/test-helpers.sh's guard (fixture-dir-operand-assert pins every
# tracked copy byte-identical), executed as a statement before writes under a caller-supplied root.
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

for f in "$SCRIPT" "$REAL_TF" "$REAL_VARS" "$REAL_CI" "$REAL_LEDGER"; do
  [ -f "$f" ] || { printf 'FAIL SETUP: %s not found\n' "$f" >&2; exit 1; }
done
command -v jq >/dev/null 2>&1 || { printf 'FAIL SETUP: jq not found\n' >&2; exit 1; }
REAL_BASH="$(command -v bash)" || { printf 'FAIL SETUP: bash not found\n' >&2; exit 1; }

SANDBOX="$(mktemp -d)"; assert_fixture_dir "$SANDBOX"
trap 'rm -rf "$SANDBOX"' EXIT
BIN="$SANDBOX/bin"; mkdir -p "$BIN" "$SANDBOX/home" "$SANDBOX/tmp" "$SANDBOX/rt" "$SANDBOX/fx" "$SANDBOX/mut"
REFLOG="$SANDBOX/refusals.log"; CALLLOG="$SANDBOX/calls.log"; : > "$REFLOG"; : > "$CALLLOG"

# ---------------------------------------------------------------- the stubs: exact modelled argv, else exit 64 + log
{ printf '#!%s\n' "$REAL_BASH"; cat <<'STUB'
refuse() { printf 'REFUSED doppler %s\n' "$1" >> "${STUB_REFUSE_LOG:?}"; exit 64; }
printf 'doppler %s\n' "$*" >> "${STUB_CALL_LOG:?}"
[ "$*" = "secrets --only-names --json -p soleur-inngest -c prd" ] || refuse "argv $*"
[ "${DOPPLER_TOKEN-}" = "${STUB_DOP_TOKEN:?}" ] || refuse "token not scoped to the command"
for v in DOPPLER_TOKEN_INNGEST_FLIP_READ GH_TOKEN; do [ -z "${!v-}" ] || refuse "$v leaked into doppler's environment"; done
case "${STUB_DOP_MODE:-ok}" in
  ok)      cat "${STUB_NAMES_FILE:?}" ;;
  empty)   : ;;
  invalid) printf 'this is not json\n' ;;
  array)   printf '["INNGEST_CUTOVER_FLIP"]\n' ;;
  rc1)     exit 1 ;;
  rc124)   exit 124 ;;
  noise)   printf 'ghp_LEAKEDSTDERRTOKEN token=abc123 \n' >&2; exit 1 ;;
  *)       exit 64 ;;
esac
STUB
} > "$BIN/doppler"

{ printf '#!%s\n' "$REAL_BASH"; cat <<'STUB'
refuse() { printf 'REFUSED crane %s\n' "$1" >> "${STUB_REFUSE_LOG:?}"; exit 64; }
printf 'crane %s\n' "$*" >> "${STUB_CALL_LOG:?}"
printf 'path %s\n' "$0" >> "${STUB_CALL_LOG:?}"
for v in GH_TOKEN DOPPLER_TOKEN DOPPLER_TOKEN_INNGEST_FLIP_READ HCLOUD_TOKEN TF_VAR_tierb_sentinel; do [ -z "${!v-}" ] || refuse "$v leaked into crane's environment"; done
[ -n "${DOCKER_CONFIG-}" ] && [ "$DOCKER_CONFIG" != "${HOME-}/.docker" ] || refuse "DOCKER_CONFIG is not private"
printf 'dockerconfig %s\n' "$DOCKER_CONFIG" >> "${STUB_CALL_LOG:?}"
[ "${STUB_NOISE-}" != 1 ] || printf 'ghp_LEAKEDSTDERRTOKEN token=abc123\n' >&2
repo="ghcr.io/jikig-ai/soleur-inngest-bootstrap"
case "$*" in
  "auth login ghcr.io -u ${STUB_ACTOR:?} --password-stdin")
    read -r tok || true
    [ "$tok" = "${STUB_GH_TOKEN:?}" ] || refuse "login stdin is not the GH token"
    [ "${STUB_LOGIN_RC:-0}" = 0 ] || exit "$STUB_LOGIN_RC"
    : > "$DOCKER_CONFIG/config.json" ;;
  "config $repo@${STUB_DIGEST:?}")
    [ "${STUB_CONFIG_RC:-0}" = 0 ] || exit "$STUB_CONFIG_RC"
    case "${STUB_CONFIG_MODE:-ok}" in
      ok) cat "${STUB_CONFIG_FILE:?}" ;;
      nonjson) printf 'not json at all\n' ;;
      *) exit 64 ;;
    esac ;;
  "digest $repo:${STUB_TAG:-none}")
    [ "${STUB_DIGEST_RC:-0}" = 0 ] || exit "$STUB_DIGEST_RC"
    printf '%s\n' "$STUB_DIGEST" ;;
  *) refuse "argv $*" ;;
esac
STUB
} > "$BIN/crane"

{ printf '#!%s\n' "$REAL_BASH"; cat <<'STUB'
refuse() { printf 'REFUSED curl %s\n' "$1" >> "${STUB_REFUSE_LOG:?}"; exit 64; }
printf 'curl %s\n' "$*" >> "${STUB_CALL_LOG:?}"
for v in GH_TOKEN DOPPLER_TOKEN_INNGEST_FLIP_READ HCLOUD_TOKEN TF_VAR_tierb_sentinel; do [ -z "${!v-}" ] || refuse "$v leaked into curl's environment"; done
[ "$#" -eq 7 ] && [ "$1 $2 $3 $4 $5" = "--fail --proto =https -sSL -o" ] || refuse "argv $*"
[ "$7" = "https://github.com/google/go-containerregistry/releases/download/v0.20.2/go-containerregistry_Linux_x86_64.tar.gz" ] || refuse "url $8"
cp "${STUB_CURL_PAYLOAD:?}" "$6"
STUB
} > "$BIN/curl"
chmod +x "$BIN/doppler" "$BIN/crane" "$BIN/curl"
CRANE_STUB="$BIN/crane"

# ---------------------------------------------------------------- derived expectations (D13: never hardcoded)
REAL_V="$(sed -n 's/^[[:space:]]*inngest_cli_version[[:space:]]*=[[:space:]]*"\(v[0-9.]*\)".*$/\1/p' "$REAL_TF")"
REAL_SHA="$(sed -n 's/^[[:space:]]*inngest_cli_sha256[[:space:]]*=[[:space:]]*"\([0-9a-f]*\)".*$/\1/p' "$REAL_TF")"
REAL_STYPE="$(awk '/variable "inngest_server_type"/{f=1} f&&/^[[:space:]]*default[[:space:]]*=/{gsub(/.*= *"|".*/,"");print;exit}' "$REAL_VARS")"
case "$REAL_STYPE" in cax*) REAL_ARCH=arm64 ;; *) REAL_ARCH=amd64 ;; esac
REAL_DIG="$(sed -n 's/^[[:space:]]*IREF=ghcr\.io\/jikig-ai\/soleur-inngest-bootstrap:v[0-9.]*@\(sha256:[0-9a-f]\{64\}\)$/\1/p' "$REAL_CI")"
REAL_TAG="$(sed -n 's/^[[:space:]]*IREF=ghcr\.io\/jikig-ai\/soleur-inngest-bootstrap:\(v[0-9.]*\)@sha256:[0-9a-f]\{64\}$/\1/p' "$REAL_CI")"
LEDGER_SENT="$(jq -r --arg p "$PREFIX" '.connections[] | select(.connection | startswith($p)) | .in_transit.does_not_defend' "$REAL_LEDGER" | grep -oE 'verified for Inngest v[0-9]+\.[0-9]+\.[0-9]+ linux (amd64|arm64) only' || true)"
for pair in "version:$REAL_V" "sha:$REAL_SHA" "server type:$REAL_STYPE" "IREF digest:$REAL_DIG" "IREF tag:$REAL_TAG" "ledger sentence:$LEDGER_SENT"; do
  [ -n "${pair#*:}" ] || { printf 'FAIL SETUP: could not derive the %s from the real tree\n' "${pair%%:*}" >&2; exit 1; }
done

# ---------------------------------------------------------------- fixture helpers
# mutate <src> <dst> <expected landed diff lines> <sed args...> : copy, sed, and require the edit LANDED.
mutate() {
  local src="$1" dst="$2" want="$3" n
  shift 3
  assert_fixture_dir "$(dirname "$dst")"
  sed "$@" "$src" > "$dst"
  n="$(diff "$src" "$dst" | awk '/^>/{b++} /^</{a++} END{print (a > b ? a : b) + 0}')"
  if [ "$n" != "$want" ]; then fail "fixture $(basename "$dst"): the edit landed on $n lines, expected $want" "sed $*"; return 1; fi
  return 0
}
# ledger_mut <dst> <jq filter> : jq edit of the real ledger; the file must differ from the real one.
ledger_mut() {
  local dst="$1"
  assert_fixture_dir "$(dirname "$dst")"
  jq --arg p "$PREFIX" "$2" "$REAL_LEDGER" > "$dst" || { fail "ledger fixture $(basename "$dst"): jq failed" "$2"; return 1; }
  cmp -s "$REAL_LEDGER" "$dst" && { fail "ledger fixture $(basename "$dst"): the edit changed nothing" "$2"; return 1; }
  return 0
}
mknames() { # <dst> <names...> -> {"NAME": "VALUE-SENTINEL", ...}; values must never reach an output
  local dst="$1"; shift
  jq -nc --arg v "$VALUE_SENTINEL" '[$ARGS.positional[] | {(.): $v}] | add // {}' --args "$@" > "$dst"
}
mkcfg() { # <dst> <env entries...>
  local dst="$1"; shift
  jq -nc '{config: {Env: $ARGS.positional}}' --args "$@" > "$dst"
}
mkplan() { # <dst> <jq object for the hcloud_server.inngest change>
  jq -nc --argjson c "$2" '{resource_changes: [{address: "hcloud_server.inngest", type: "hcloud_server", name: "inngest", change: $c}]}' > "$1"
}
MPATH=""
mkmut() { # <name> <expected landed lines> <sed args...> -> sets MPATH; the copy lives at a repo-shaped path (ROOT comes from BASH_SOURCE)
  local name="$1" want="$2" d n
  shift 2
  d="$SANDBOX/mut/$name/tests/scripts/lib"; assert_fixture_dir "$d"; mkdir -p "$d"
  ln -s "$ROOT/apps" "$SANDBOX/mut/$name/apps"; ln -s "$ROOT/scripts" "$SANDBOX/mut/$name/scripts"
  sed "$@" "$SCRIPT" > "$d/s.sh"
  n="$(diff "$SCRIPT" "$d/s.sh" | awk '/^>/{b++} /^</{a++} END{print (a > b ? a : b) + 0}')"
  if [ "$n" != "$want" ]; then fail "mutant $name: the edit landed on $n lines, expected $want" "sed $*"; return 1; fi
  MUTANTS_RUN=$((MUTANTS_RUN + 1))
  MPATH="$d/s.sh"
}

D7="$SANDBOX/fx/names7.json"; D6="$SANDBOX/fx/names6.json"; D5="$SANDBOX/fx/names5.json"
SEVEN=(INNGEST_SIGNING_KEY INNGEST_EVENT_KEY INNGEST_REDIS_PASSWORD INNGEST_POSTGRES_URI INNGEST_CUTOVER_FLIP INNGEST_REDIS_LUKS_KEY BETTERSTACK_LOGS_TOKEN)
mknames "$D7" "${SEVEN[@]}"; mknames "$D6" "${SEVEN[@]:0:6}"; mknames "$D5" "${SEVEN[@]:0:5}"
CFG_OK="$SANDBOX/fx/config-ok.json"
mkcfg "$CFG_OK" "PATH=/usr/local/bin:/usr/bin" "INNGEST_CLI_SHA256=$REAL_SHA" "VECTOR_CLI_VERSION=v9.9.9" "INNGEST_CLI_VERSION=$REAL_V" "VECTOR_CLI_SHA256=00"

BASE_ENV=(
  "PATH=$BIN:/usr/bin:/bin" "HOME=$SANDBOX/home" "TMPDIR=$SANDBOX/tmp"
  "INNGEST_PF_TF=$REAL_TF" "INNGEST_PF_VARS=$REAL_VARS" "INNGEST_PF_LEDGER=$REAL_LEDGER" "INNGEST_PF_CLOUDINIT=$REAL_CI"
  "CRANE_BIN=$CRANE_STUB" "STUB_REFUSE_LOG=$REFLOG" "STUB_CALL_LOG=$CALLLOG" "STUB_ACTOR=$ACTOR" "STUB_GH_TOKEN=$GH_FAKE"
  "GH_TOKEN=$GH_FAKE" "GITHUB_ACTOR=$ACTOR" "DOPPLER_TOKEN_INNGEST_FLIP_READ=$FLIP_TOKEN" "STUB_DOP_TOKEN=$FLIP_TOKEN"
  "STUB_NAMES_FILE=$D7" "STUB_CONFIG_FILE=$CFG_OK" "STUB_DIGEST=$REAL_DIG" "STUB_TAG=$REAL_TAG"
  # Tier-B sentinels: the job's loader exports every privileged key (#8209); no crane/curl child may inherit one.
  "HCLOUD_TOKEN=tierb-sentinel-hcloud" "TF_VAR_tierb_sentinel=tierb-sentinel-tfvar"
)
OUT=""; RC=0
# runpf <script> [VAR=val ...] -- <args> : always `env -i`, base env first so a later assignment wins.
runpf() {
  local script="$1"; shift
  local -a extra=()
  while [ "${1-}" != "--" ]; do extra+=("$1"); shift; done
  shift
  RC=0
  OUT="$(env -i "${BASE_ENV[@]}" "${extra[@]}" bash "$script" "$@" 2>&1)" || RC=$?
}
errlines() { printf '%s\n' "$OUT" | awk '/^::error::/{c++} END{print c+0}'; }

a_rc() { if [ "$RC" = "$2" ]; then pass "$1"; else fail "$1" "rc=$RC, expected $2; out: $(printf '%s' "$OUT" | head -c 400)"; fi; }
a_has() { if grep -qF -- "$2" <<<"$OUT"; then pass "$1"; else fail "$1" "missing [$2]; out: $(printf '%s' "$OUT" | head -c 400)"; fi; }
a_lacks() { if grep -qF -- "$2" <<<"$OUT"; then fail "$1" "unexpected [$2]; out: $(printf '%s' "$OUT" | head -c 400)"; else pass "$1"; fi; }
a_nerr() { local n; n="$(errlines)"; if [ "$n" = "$2" ]; then pass "$1"; else fail "$1" "$n ::error:: lines, expected $2; out: $(printf '%s' "$OUT" | head -c 400)"; fi; }
a_empty() { if [ ! -s "$2" ]; then pass "$1"; else fail "$1" "log not empty: $(head -c 300 "$2")"; fi; }
a_nonempty() { if [ -s "$2" ]; then pass "$1"; else fail "$1" "log is empty"; fi; }
# is_refused <tag> : rc 1 and exactly that tag annotated as an error
is_refused() { [ "$RC" = 1 ] && grep -qF -- "::error::[$1]" <<<"$OUT"; }
is_fault() { [ "$RC" = 1 ] && grep -qF -- "::error::[instrument-fault] stage=$1" <<<"$OUT"; }
row_refused() { if is_refused "$2"; then pass "$1"; else fail "$1" "expected a [$2] refusal; rc=$RC out: $(printf '%s' "$OUT" | head -c 400)"; fi; }
row_fault() { if is_fault "$2"; then pass "$1"; else fail "$1" "expected instrument-fault stage=$2; rc=$RC out: $(printf '%s' "$OUT" | head -c 400)"; fi; }
# a mutant is KILLED when its scenario no longer behaves as the real script does
killed() { if "$2" "$3"; then fail "$1" "the mutant still behaves as the real script (survived)"; else pass "$1"; fi; }

# ================================================================ instrument self-test of the stubs
: > "$SANDBOX/self.log"
for argv in "secrets --only-names --json -c dev" "secrets --only-names --json -p soleur-inngest" "secrets get X"; do
  read -ra av <<<"$argv"
  rc=0; env -i PATH=/usr/bin:/bin STUB_REFUSE_LOG="$SANDBOX/self.log" STUB_CALL_LOG="$SANDBOX/self.calls" STUB_DOP_TOKEN=x "$BIN/doppler" "${av[@]}" >/dev/null 2>&1 || rc=$?
  if [ "$rc" = 64 ]; then pass "stub self-test: doppler $argv exits 64"; else fail "stub self-test: doppler $argv" "rc=$rc"; fi
done
rc=0; env -i PATH=/usr/bin:/bin HOME="$SANDBOX/home" DOCKER_CONFIG="$SANDBOX/dc" STUB_REFUSE_LOG="$SANDBOX/self.log" STUB_CALL_LOG="$SANDBOX/self.calls" STUB_ACTOR=a STUB_DIGEST=sha256:x "$BIN/crane" manifest x >/dev/null 2>&1 || rc=$?
if [ "$rc" = 64 ]; then pass "stub self-test: crane manifest exits 64"; else fail "stub self-test: crane manifest" "rc=$rc"; fi
rc=0; env -i PATH=/usr/bin:/bin STUB_REFUSE_LOG="$SANDBOX/self.log" STUB_CALL_LOG="$SANDBOX/self.calls" "$BIN/curl" -sSL https://example.invalid >/dev/null 2>&1 || rc=$?
if [ "$rc" = 64 ]; then pass "stub self-test: curl with an unmodelled argv exits 64"; else fail "stub self-test: curl" "rc=$rc"; fi
if [ "$(wc -l < "$SANDBOX/self.log" | tr -d ' ')" = 5 ]; then pass "stub self-test: each refusal was logged"; else fail "stub self-test: refusal log" "$(cat "$SANDBOX/self.log")"; fi

# ================================================================ Guard 1: scope
printf '\n== Guard 1: scope\n'
# Real-tree control: expected values come from the files and the ledger sentence's own capture (D13), under a bare env (D9).
RC=0; OUT="$(env -i PATH=/usr/bin:/bin bash "$SCRIPT" scope 2>&1)" || RC=$?
a_rc "scope on the real tree under env -i exits 0" 0
a_has "scope on the real tree prints scope=ok version=<tf> arch=<variables>" "scope=ok version=$REAL_V arch=$REAL_ARCH"
if [ "$LEDGER_SENT" = "verified for Inngest $REAL_V linux $REAL_ARCH only" ]; then pass "the ledger sentence's own capture equals the derived version and arch"; else fail "ledger sentence vs tree" "$LEDGER_SENT vs $REAL_V $REAL_ARCH"; fi
RC=0; OUT="$(cd / && env -i PATH=/usr/bin:/bin bash "$SCRIPT" scope 2>&1)" || RC=$?
a_has "scope derives the repo root from BASH_SOURCE, not the cwd (run from /)" "scope=ok"
RC=0; OUT="$(cd / && env -i PATH=/usr/bin:/bin GITHUB_WORKSPACE=/nonexistent bash "$SCRIPT" scope 2>&1)" || RC=$?
a_has "scope ignores GITHUB_WORKSPACE (D9)" "scope=ok"

# row 1: version moved to one not in the row
mutate "$REAL_TF" "$SANDBOX/fx/tf-bump.tf" 1 "s/^\\( *inngest_cli_version *= *\"\\)$REAL_V\"/\\1v9.99.0\"/" && {
  runpf "$SCRIPT" "INNGEST_PF_TF=$SANDBOX/fx/tf-bump.tf" -- scope
  row_refused "G1 m1: inngest_cli_version moved off the ledger sentence -> [scope-out-of-ledger]" scope-out-of-ledger
  a_has "G1 m1: the refusal names the pin and the ledger version" "Inngest v9.99.0 linux $REAL_ARCH, but the ledger row names $REAL_V linux $REAL_ARCH only"
  a_has "G1 m1: the refusal names the hop-1 re-take and the evidence, not a sentence edit" "hop-1 re-take"
  a_has "G1 m1: the refusal says no destroy has happened" "No destroy has happened"
}
# row 5: arch flipped (variables default cax11 while the row says amd64)
mutate "$REAL_VARS" "$SANDBOX/fx/vars-cax.tf" 1 '/variable "inngest_server_type"/,/^}/ s/^\( *default *= *"\)cpx22"/\1cax11"/' && {
  runpf "$SCRIPT" "INNGEST_PF_VARS=$SANDBOX/fx/vars-cax.tf" -- scope
  row_refused "G1 m5: server type cax11 while the row says amd64 -> [scope-out-of-ledger]" scope-out-of-ledger
  a_has "G1 m5: names arm64 against the ledger arch" "linux arm64, but the ledger row names $REAL_V linux amd64 only"
}
# row 3: a SECOND row whose label starts with the prefix. The copy carries no sentence, so only the exactly-one-hit rule can refuse it.
ledger_mut "$SANDBOX/fx/l-dup.json" '.connections |= . + [ (.[] | select(.connection | startswith($p)) | .in_transit.does_not_defend = "no scope sentence here") ]' && {
  runpf "$SCRIPT" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-dup.json" -- scope
  row_refused "G1 m3: a second row with the prefix -> [scope-ledger-unreadable]" scope-ledger-unreadable
  a_has "G1 m3: the refusal says exactly one row" "exactly one row labelled"
}
# row 4: the sentence deleted, or two present
ledger_mut "$SANDBOX/fx/l-nosent.json" '.connections |= map(if (.connection | startswith($p)) then .in_transit.does_not_defend |= gsub("verified for Inngest v[0-9.]+ linux (amd64|arm64) only"; "") else . end)' && {
  runpf "$SCRIPT" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-nosent.json" -- scope
  row_refused "G1 m4a: the verified sentence deleted -> [scope-ledger-unreadable]" scope-ledger-unreadable
}
ledger_mut "$SANDBOX/fx/l-twosent.json" '.connections |= map(if (.connection | startswith($p)) then .in_transit.does_not_defend += " Also verified for Inngest v1.99.0 linux amd64 only." else . end)' && {
  runpf "$SCRIPT" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-twosent.json" -- scope
  row_refused "G1 m4b: two sentences -> [scope-ledger-unreadable]" scope-ledger-unreadable
}
# A negated sentence verifies nothing (the substring match alone would read "NOT verified for ..." as scope=ok).
for neg in "NOT " "never " "un" "hasn't been " "yet to be " "not-"; do
  ledger_mut "$SANDBOX/fx/l-neg.json" ".connections |= map(if (.connection | startswith(\$p)) then .in_transit.does_not_defend |= sub(\"verified for Inngest\"; \"${neg}verified for Inngest\") else . end)" && {
    runpf "$SCRIPT" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-neg.json" -- scope
    row_refused "G1 negated: '${neg}verified for Inngest ...' -> [scope-ledger-unreadable]" scope-ledger-unreadable
    a_has "G1 negated ('${neg}'): the refusal names the required stem" "a negated or hedged form verifies nothing"
  }
done
ledger_mut "$SANDBOX/fx/l-zero.json" '.connections |= map(if (.connection | startswith($p)) then .connection = ("x " + .connection) else . end)' && {
  runpf "$SCRIPT" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-zero.json" -- scope
  row_refused "G1: zero rows with the prefix -> [scope-ledger-unreadable]" scope-ledger-unreadable
}
printf '{ not json' > "$SANDBOX/fx/l-bad.json"
runpf "$SCRIPT" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-bad.json" -- scope
row_refused "G1: a ledger that is not JSON -> [scope-ledger-unreadable]" scope-ledger-unreadable
runpf "$SCRIPT" "INNGEST_PF_LEDGER=$SANDBOX/fx/does-not-exist.json" -- scope
row_refused "G1: a missing ledger file -> [scope-ledger-unreadable]" scope-ledger-unreadable
ledger_mut "$SANDBOX/fx/l-arm.json" '.connections |= map(if (.connection | startswith($p)) then .in_transit.does_not_defend |= sub("(?<v>verified for Inngest v[0-9.]+) linux (amd64|arm64) only"; "\(.v) linux arm64 only") else . end)' && {
  runpf "$SCRIPT" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-arm.json" -- scope
  if [ "$REAL_ARCH" = amd64 ]; then row_refused "G1: ledger sentence flipped to arm64 against an amd64 derivation -> [scope-out-of-ledger]" scope-out-of-ledger; else pass "G1: ledger arch flip row skipped (derivation is already arm64)"; fi
}
# the anchor limit, stated in the plan: a pin bump with a matching sentence edit passes (the evidence is review's, not the script's)
mutate "$REAL_TF" "$SANDBOX/fx/tf-b.tf" 1 "s/^\\( *inngest_cli_version *= *\"\\)$REAL_V\"/\\1v9.99.0\"/" \
  && ledger_mut "$SANDBOX/fx/l-b.json" '.connections |= map(if (.connection | startswith($p)) then .in_transit.does_not_defend |= sub("verified for Inngest v[0-9.]+ linux"; "verified for Inngest v9.99.0 linux") else . end)' && {
  runpf "$SCRIPT" "INNGEST_PF_TF=$SANDBOX/fx/tf-b.tf" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-b.json" -- scope
  a_has "G1 anchor: a pin bump with a matching sentence edit passes (stated anchor limit)" "scope=ok version=v9.99.0"
}
# harness (b): must-PASS non-canonical input: prose around the sentence, CRLF everywhere, a comment quoting another version
ledger_mut "$SANDBOX/fx/l-crlf.json" '.connections |= map(if (.connection | startswith($p)) then .in_transit.does_not_defend |= ("Prose before. " + (sub("(?<s>verified for Inngest v[0-9.]+ linux (amd64|arm64) only)"; "\(.s)\r\n")) + " Prose after.") else . end)' \
  && sed 's/$/\r/' "$SANDBOX/fx/l-crlf.json" > "$SANDBOX/fx/l-crlf2.json" \
  && mutate "$REAL_TF" "$SANDBOX/fx/tf-c.tf" 1 '/^ *inngest_cli_version *=/i\  # old pin: inngest_cli_version = "v1.0.0"' \
  && sed 's/$/\r/' "$SANDBOX/fx/tf-c.tf" > "$SANDBOX/fx/tf-c2.tf" && {
  runpf "$SCRIPT" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-crlf2.json" "INNGEST_PF_TF=$SANDBOX/fx/tf-c2.tf" -- scope
  a_has "G1 harness (b): extra prose + CRLF ledger + CRLF tf with a comment quoting another version -> scope=ok" "scope=ok version=$REAL_V"
  a_rc "G1 harness (b): exits 0" 0
}
mutate "$REAL_TF" "$SANDBOX/fx/tf-d.tf" 1 "s/^\\( *inngest_cli_version *= *\"$REAL_V\"\\)\$/\\1 # trailing note/" && {
  runpf "$SCRIPT" "INNGEST_PF_TF=$SANDBOX/fx/tf-d.tf" -- scope
  a_has "G1 harness (b): a trailing comment on the assignment line still reads" "scope=ok version=$REAL_V"
}
# the tf itself: two assignments, none, malformed shape
{ cat "$REAL_TF"; printf 'locals {\n  inngest_cli_version = "%s"\n}\n' "$REAL_V"; } > "$SANDBOX/fx/tf-two.tf"
runpf "$SCRIPT" "INNGEST_PF_TF=$SANDBOX/fx/tf-two.tf" -- scope
row_fault "G1: two inngest_cli_version assignments -> instrument-fault" scope-read
mutate "$REAL_TF" "$SANDBOX/fx/tf-shape.tf" 1 "s/\"$REAL_V\"/\"1.53.0\"/" && {
  runpf "$SCRIPT" "INNGEST_PF_TF=$SANDBOX/fx/tf-shape.tf" -- scope
  row_fault "G1: a version without the v -> instrument-fault" scope-read
}
runpf "$SCRIPT" "INNGEST_PF_TF=$SANDBOX/fx/nope.tf" -- scope
row_fault "G1: an unreadable inngest.tf -> instrument-fault, never a pass" scope-read
mutate "$REAL_VARS" "$SANDBOX/fx/vars-unk.tf" 1 '/variable "inngest_server_type"/,/^}/ s/^\( *default *= *"\)cpx22"/\1zz99"/' && {
  runpf "$SCRIPT" "INNGEST_PF_VARS=$SANDBOX/fx/vars-unk.tf" -- scope
  row_fault "G1: an unrecognised variables.tf type prefix -> instrument-fault" scope-read
}
# --plan (D10): the plan's after.server_type is authoritative; missing / null / unknown / absent resource is a fault
mkplan "$SANDBOX/fx/p-cpx.json" '{"actions":["delete","create"],"before":{"id":"1"},"after":{"server_type":"cpx22"},"after_unknown":{}}'
mkplan "$SANDBOX/fx/p-cax.json" '{"actions":["delete","create"],"before":{"id":"1"},"after":{"server_type":"cax11"},"after_unknown":{}}'
mkplan "$SANDBOX/fx/p-miss.json" '{"actions":["delete","create"],"before":{"id":"1"},"after":{},"after_unknown":{}}'
mkplan "$SANDBOX/fx/p-null.json" '{"actions":["delete","create"],"before":{"id":"1"},"after":{"server_type":null},"after_unknown":{}}'
mkplan "$SANDBOX/fx/p-unk.json" '{"actions":["delete","create"],"before":{"id":"1"},"after":{},"after_unknown":{"server_type":true}}'
mkplan "$SANDBOX/fx/p-zz.json" '{"actions":["create"],"before":null,"after":{"server_type":"zz99"},"after_unknown":{}}'
# The real replace plan carries three entries (server, network, attachment); only the server's is read.
jq -c '.resource_changes = [{address: "hcloud_server_network.inngest", change: {actions: ["delete","create"], after: {server_type: "cax11"}}}] + .resource_changes + [{address: "hcloud_volume_attachment.inngest_redis_luks", change: {actions: ["delete","create"], after: {}}}]' "$SANDBOX/fx/p-cpx.json" > "$SANDBOX/fx/p-three.json"
runpf "$SCRIPT" -- scope --plan "$SANDBOX/fx/p-three.json"
a_has "G1 plan: a real-shaped three-entry plan reads only hcloud_server.inngest" "scope=ok version=$REAL_V arch=amd64"
runpf "$SCRIPT" -- scope --plan "$SANDBOX/fx/p-cpx.json"
a_has "G1 plan: after.server_type cpx22 -> scope=ok" "scope=ok version=$REAL_V arch=amd64"
runpf "$SCRIPT" -- scope --plan "$SANDBOX/fx/p-cax.json"
row_refused "G1 plan: after.server_type cax11 (a Doppler override) -> [scope-out-of-ledger]" scope-out-of-ledger
runpf "$SCRIPT" "INNGEST_PF_VARS=$SANDBOX/fx/vars-cax.tf" -- scope --plan "$SANDBOX/fx/p-cpx.json"
a_has "G1 plan: the plan wins over a variables.tf default that would refuse" "scope=ok"
runpf "$SCRIPT" -- scope --plan "$SANDBOX/fx/p-miss.json"
row_fault "G1 plan D10: a plan without after.server_type -> instrument-fault, no variables.tf fallback" scope-plan
runpf "$SCRIPT" -- scope --plan "$SANDBOX/fx/p-null.json"
row_fault "G1 plan D10: a null server_type -> instrument-fault" scope-plan
runpf "$SCRIPT" -- scope --plan "$SANDBOX/fx/p-unk.json"
row_fault "G1 plan D10: an after_unknown server_type -> instrument-fault" scope-plan
runpf "$SCRIPT" -- scope --plan "$SANDBOX/fx/p-zz.json"
row_fault "G1 plan D10: an unrecognised server_type -> instrument-fault" scope-plan
printf '{"resource_changes":[]}' > "$SANDBOX/fx/p-none.json"
runpf "$SCRIPT" -- scope --plan "$SANDBOX/fx/p-none.json"
row_fault "G1 plan: no hcloud_server.inngest change -> instrument-fault" scope-plan
jq -c '.resource_changes += .resource_changes' "$SANDBOX/fx/p-cpx.json" > "$SANDBOX/fx/p-two.json"
runpf "$SCRIPT" -- scope --plan "$SANDBOX/fx/p-two.json"
row_fault "G1 plan: two hcloud_server.inngest changes -> instrument-fault" scope-plan
printf 'not json' > "$SANDBOX/fx/p-bad.json"
runpf "$SCRIPT" -- scope --plan "$SANDBOX/fx/p-bad.json"
row_fault "G1 plan: a plan that is not JSON -> instrument-fault" scope-plan
runpf "$SCRIPT" -- scope --plan "$SANDBOX/fx/p-absent.json"
row_fault "G1 plan: an absent plan file -> instrument-fault" scope-plan

# usage, xtrace and seam gating
RC=0; OUT="$(env -i PATH=/usr/bin:/bin bash "$SCRIPT" 2>&1)" || RC=$?; a_rc "no subcommand exits 64" 64
RC=0; OUT="$(env -i PATH=/usr/bin:/bin bash "$SCRIPT" frobnicate 2>&1)" || RC=$?; a_rc "an unknown subcommand exits 64" 64
a_has "a usage refusal is an annotation" "::error::[usage]"
RC=0; OUT="$(env -i PATH=/usr/bin:/bin bash "$SCRIPT" scope --bogus 2>&1)" || RC=$?; a_rc "an unknown scope option exits 64" 64
RC=0; OUT="$(env -i PATH=/usr/bin:/bin bash "$SCRIPT" scope --image-tag 1.2.3 2>&1)" || RC=$?; a_rc "a tag without the v exits 64" 64
RC=0; OUT="$(env -i PATH=/usr/bin:/bin bash "$SCRIPT" all extra 2>&1)" || RC=$?; a_rc "all with an argument exits 64" 64
RC=0; OUT="$(env -i PATH=/usr/bin:/bin bash -x "$SCRIPT" scope 2>&1)" || RC=$?; a_rc "bash -x refuses (exit 78)" 78
RC=0; OUT="$(env -i PATH=/usr/bin:/bin SHELLOPTS=xtrace bash "$SCRIPT" scope 2>&1)" || RC=$?; a_rc "SHELLOPTS=xtrace refuses (exit 78)" 78
a_has "the xtrace refusal is an annotation (the runbook grep finds it)" "::error::[xtrace]"
a_lacks "the xtrace refusal runs before any token could be traced (no scope line)" "scope="
mutate "$REAL_TF" "$SANDBOX/fx/tf-seam.tf" 1 "s/\"$REAL_V\"/\"v9.99.0\"/" && {
  runpf "$SCRIPT" "GITHUB_ACTIONS=true" "INNGEST_PF_TF=$SANDBOX/fx/tf-seam.tf" -- scope
  a_has "file seams are ignored under GITHUB_ACTIONS (the real tf is read)" "scope=ok version=$REAL_V"
}

# D5: the downgrade lives in `all` only
mkdir -p "$SANDBOX/rt"
RC=0; OUT="$(env -i "${BASE_ENV[@]}" INNGEST_PF_TF="$SANDBOX/fx/tf-bump.tf" PLAN_ONLY=true INNGEST_PREFLIGHT_REHEARSAL=true GITHUB_EVENT_NAME=workflow_dispatch bash "$SCRIPT" scope 2>&1)" || RC=$?
row_refused "D5: PLAN_ONLY=true scope (even with the rehearsal env) still refuses" scope-out-of-ledger
a_lacks "D5: a single-subcommand scope never prints would-refuse" "would refuse"

# ================================================================ Guard 3: image
printf '\n== Guard 3: image\n'
: > "$CALLLOG"
runpf "$SCRIPT" "RUNNER_TEMP=$SANDBOX/rt" -- image
a_rc "image control exits 0" 0
a_has "image control: baked version equals inngest.tf" "image=ok baked=$REAL_V image=$REAL_TAG"
a_has "image prints the mirror_only backfill command (zot half interim)" "gh workflow run build-inngest-bootstrap-image.yml -f ref=vinngest-$REAL_TAG -f mirror_only=true"
if grep -q "^crane auth login ghcr.io -u $ACTOR --password-stdin\$" "$CALLLOG" && grep -q "^crane config ghcr.io/jikig-ai/soleur-inngest-bootstrap@$REAL_DIG\$" "$CALLLOG"; then pass "image control: crane logged in, then read the config by digest"; else fail "image control: crane calls" "$(cat "$CALLLOG")"; fi
dc="$(awk '/^dockerconfig /{print $2; exit}' "$CALLLOG")"
if [ -n "$dc" ] && [ ! -e "$dc" ] && [ ! -e "$SANDBOX/home/.docker" ]; then pass "D2: the private DOCKER_CONFIG is removed on exit and ~/.docker was never written"; else fail "D2: DOCKER_CONFIG" "dc=$dc home=$(ls -a "$SANDBOX/home")"; fi
a_empty "stub refusal log is empty after the image control (no token in crane's env, exact argv)" "$REFLOG"

# row 1 older / NEWER branches
mkcfg "$SANDBOX/fx/c-old.json" "INNGEST_CLI_VERSION=v1.45.1" "INNGEST_CLI_SHA256=$REAL_SHA"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-old.json" -- image
row_refused "G3 m1: an older baked version -> [image-version-mismatch]" image-version-mismatch
a_has "G3 m1: the refusal names both versions" "bakes INNGEST_CLI_VERSION=v1.45.1, OLDER than inngest_cli_version=$REAL_V"
a_has "G3 OLDER branch: wait for the auto-authored pin PR" "auto-authored pin PR (inngest-cli.provenance.md step 7)"
a_lacks "G3 OLDER branch: never the NEWER message" "reverted ahead"
mkcfg "$SANDBOX/fx/c-new.json" "INNGEST_CLI_VERSION=v9.9.9" "INNGEST_CLI_SHA256=$REAL_SHA"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-new.json" -- image
row_refused "G3: a NEWER baked version -> [image-version-mismatch]" image-version-mismatch
a_has "G3 NEWER branch: the pin was reverted ahead of the image" "NEWER than inngest_cli_version=$REAL_V"
a_has "G3 NEWER branch: names the previous-known-good pin section" "Previous known-good pin"
a_lacks "G3 NEWER branch: never the OLDER wait-for-pin-PR message" "Wait for the auto-authored"
mkcfg "$SANDBOX/fx/c-sha.json" "INNGEST_CLI_VERSION=$REAL_V" "INNGEST_CLI_SHA256=$(printf '%064d' 7)"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-sha.json" -- image
row_refused "G3 m4: version matches, sha differs -> [image-version-mismatch]" image-version-mismatch
mkcfg "$SANDBOX/fx/c-two.json" "INNGEST_CLI_VERSION=v1.45.1" "INNGEST_CLI_VERSION=$REAL_V" "INNGEST_CLI_SHA256=$REAL_SHA"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-two.json" -- image
row_fault "G3 m3: two INNGEST_CLI_VERSION= entries, the second matching -> instrument-fault" image-config
mkcfg "$SANDBOX/fx/c-substr.json" "X_INNGEST_CLI_VERSION=$REAL_V" "INNGEST_CLI_SHA256=$REAL_SHA"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-substr.json" -- image
row_fault "D14: a substring Env name (X_INNGEST_CLI_VERSION=) is not the entry -> instrument-fault" image-config
mkcfg "$SANDBOX/fx/c-substr-ok.json" "X_INNGEST_CLI_VERSION=v0.0.1" "INNGEST_CLI_VERSION=$REAL_V" "Y_INNGEST_CLI_SHA256=00" "INNGEST_CLI_SHA256=$REAL_SHA"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-substr-ok.json" -- image
a_has "D14: substring look-alikes beside the real entries are ignored (must pass)" "image=ok"
mkcfg "$SANDBOX/fx/c-none.json" "PATH=/usr/bin"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-none.json" -- image
row_fault "G3: an Env without the entries -> instrument-fault" image-config
printf '{"config":{}}' > "$SANDBOX/fx/c-noenv.json"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-noenv.json" -- image
row_fault "G3: a config without Env -> instrument-fault" image-config
mkcfg "$SANDBOX/fx/c-nov.json" "INNGEST_CLI_VERSION=${REAL_V#v}" "INNGEST_CLI_SHA256=$REAL_SHA"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-nov.json" -- image
row_refused "D14: a baked version without the v is non-conforming -> mismatch" image-version-mismatch
a_has "D4: the non-conforming baked value is printed as a placeholder" "<non-conforming>"
runpf "$SCRIPT" "STUB_CONFIG_RC=1" "STUB_NOISE=1" -- image
row_fault "G3 m5: crane exits non-zero -> instrument-fault" image-config
a_has "D4: the fault carries the stderr byte length" "stderr_bytes="
a_lacks "D4: crane's stderr bytes (a token-shaped string) never reach the log" "ghp_"
a_lacks "D4: nor a token= string" "token=abc123"
runpf "$SCRIPT" "STUB_CONFIG_MODE=nonjson" -- image
row_fault "G3 m5: crane prints non-JSON -> instrument-fault" image-config
printf '[1,2]' > "$SANDBOX/fx/c-arr.json"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-arr.json" -- image
row_fault "G3: a config that is a JSON array -> instrument-fault" image-config
runpf "$SCRIPT" "STUB_LOGIN_RC=1" -- image
row_fault "G3: a failed GHCR login -> instrument-fault" crane-login
runpf "$SCRIPT" "GH_TOKEN=" -- image
row_fault "G3: an empty GH_TOKEN -> instrument-fault" crane-login
runpf "$SCRIPT" "GITHUB_ACTOR=" -- image
row_fault "G3: an empty GITHUB_ACTOR -> instrument-fault" crane-login
# hostile Env (D4)
mkcfg "$SANDBOX/fx/c-host.json" "INNGEST_CLI_VERSION=$REAL_V"$'\n::error::pwned-by-env' "INNGEST_CLI_SHA256=$REAL_SHA"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-host.json" -- image
row_refused "D4: a hostile Env entry with an embedded annotation -> refused" image-version-mismatch
a_nerr "D4: exactly one ::error:: line for the hostile entry" 1
a_lacks "D4: the injected text never prints" "pwned"
# Env with extra variables in a different order is the control (CFG_OK); IREF contract rows
mutate "$REAL_CI" "$SANDBOX/fx/ci-2iref.yml" 1 '/^      IREF=ghcr/p' && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-2iref.yml" -- image
  row_fault "D14: two IREF lines -> instrument-fault" image-read
}
mutate "$REAL_CI" "$SANDBOX/fx/ci-nov.yml" 1 '/^      IREF=ghcr/ s#bootstrap:v#bootstrap:#' && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-nov.yml" -- image
  row_fault "D14: an IREF tag without the v -> instrument-fault" image-read
}
mutate "$REAL_CI" "$SANDBOX/fx/ci-512.yml" 1 '/^      IREF=ghcr/ s#@sha256:#@sha512:#' && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-512.yml" -- image
  row_fault "D14: a non-sha256 digest shape -> instrument-fault" image-read
}
mutate "$REAL_CI" "$SANDBOX/fx/ci-short.yml" 1 '/^      IREF=ghcr/ s#@sha256:[0-9a-f]*#@sha256:abc#' && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-short.yml" -- image
  row_fault "D14: a short sha256 digest -> instrument-fault" image-read
}
mutate "$REAL_CI" "$SANDBOX/fx/ci-noiref.yml" 1 '/^      IREF=ghcr/ s#IREF=#NOIREF=#' && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-noiref.yml" -- image
  row_fault "G3: no IREF line -> instrument-fault" image-read
}
runpf "$SCRIPT" "INNGEST_PF_TF=$SANDBOX/fx/tf-two.tf" -- image
row_fault "G3: an inngest.tf the reader cannot pin -> instrument-fault" image-read

# crane install (D7): CRANE_BIN ignored under GITHUB_ACTIONS; the pinned archive is sha-verified; private dir removed
printf 'not a tarball\n' > "$SANDBOX/fx/payload-bad.tgz"
: > "$CALLLOG"
runpf "$SCRIPT" "GITHUB_ACTIONS=true" "STUB_CURL_PAYLOAD=$SANDBOX/fx/payload-bad.tgz" -- image
row_fault "D7: under GITHUB_ACTIONS the CRANE_BIN seam is ignored and a bad archive fails its sha256 -> instrument-fault" crane-install
if grep -q '^curl --fail --proto =https -sSL -o ' "$CALLLOG" && ! grep -q '^crane ' "$CALLLOG"; then pass "D7: the pinned download was attempted and the CRANE_BIN stub never ran"; else fail "D7: seam gating" "$(cat "$CALLLOG")"; fi
mkdir -p "$SANDBOX/fx/tgz"
cp "$CRANE_STUB" "$SANDBOX/fx/tgz/crane"; chmod +x "$SANDBOX/fx/tgz/crane"
tar -czf "$SANDBOX/fx/payload-ok.tgz" -C "$SANDBOX/fx/tgz" crane
PAYLOAD_SHA="$(sha256sum "$SANDBOX/fx/payload-ok.tgz" | awk '{print $1}')"
mkmut inst 1 "s/^\\( *CRANE_SHA256=\"\\)[0-9a-f]*\"/\\1$PAYLOAD_SHA\"/" && { INST="$MPATH"
  : > "$CALLLOG"
  runpf "$INST" "CRANE_BIN=" "STUB_CURL_PAYLOAD=$SANDBOX/fx/payload-ok.tgz" -- image
  a_has "D7: the pinned archive, once its sha matches, installs and runs (full install path)" "image=ok"
  cp="$(awk '/^path /{print $2; exit}' "$CALLLOG")"
  case "$cp" in "$SANDBOX/tmp/"*"/crane/crane") pass "D7: crane ran by absolute path from a private mktemp dir" ;; *) fail "D7: crane path" "$cp" ;; esac
  if [ -n "$cp" ] && [ ! -e "$cp" ]; then pass "D7: the private crane dir is removed on exit"; else fail "D7: crane dir lingers" "$cp"; fi
}
a_empty "stub refusal log is still empty after the install rows" "$REFLOG"

# --image-tag (deploy-inngest-image): crane digest once, then config by digest; scope AND image judged
: > "$CALLLOG"
runpf "$SCRIPT" "RUNNER_TEMP=$SANDBOX/rt" -- scope --image-tag "$REAL_TAG"
a_rc "scope --image-tag exits 0 on a matching image" 0
a_has "scope --image-tag judges scope" "scope=ok version=$REAL_V arch=$REAL_ARCH"
a_has "scope --image-tag judges the image" "image=ok baked=$REAL_V image=$REAL_TAG"
if [ "$(grep -c '^crane digest ' "$CALLLOG")" = 1 ] && grep -q "^crane config ghcr.io/jikig-ai/soleur-inngest-bootstrap@$REAL_DIG\$" "$CALLLOG"; then pass "D7: crane digest ran once, then the config was read by digest"; else fail "D7 digest-once" "$(cat "$CALLLOG")"; fi
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-old.json" -- scope --image-tag "$REAL_TAG"
row_refused "scope --image-tag: an older baked image refuses" image-version-mismatch
a_has "scope --image-tag OLDER: the message is about a deploy, not a destroy" "Nothing was deployed"
a_has "scope --image-tag OLDER: names the rollback order (revert inngest.tf on main first)" "revert of the inngest.tf bump"
a_lacks "scope --image-tag OLDER: never the replace-path wait-for-pin-PR message" "Wait for the auto-authored"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-new.json" -- scope --image-tag "$REAL_TAG"
row_refused "scope --image-tag: a newer baked image refuses" image-version-mismatch
a_has "scope --image-tag NEWER: says inngest.tf on this ref does not yet carry it" "Merge the inngest.tf bump"
a_lacks "scope --image-tag NEWER: never the replace-path reverted-pin message" "reverted ahead"
a_has "scope --image-tag: scope itself still reads ok in the same run" "scope=ok"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-sha.json" -- scope --image-tag "$REAL_TAG"
row_refused "scope --image-tag: a same-version, different-sha image refuses" image-version-mismatch
a_has "scope --image-tag SHA: the message is about a deploy" "Nothing was deployed"
a_lacks "scope --image-tag SHA: never the replace-path wait-for-pin-PR message" "Wait for the auto-authored"
mkcfg "$SANDBOX/fx/c-badshape.json" "INNGEST_CLI_VERSION=latest" "INNGEST_CLI_SHA256=nothex"
runpf "$SCRIPT" "STUB_CONFIG_FILE=$SANDBOX/fx/c-badshape.json" -- scope --image-tag "$REAL_TAG"
row_refused "scope --image-tag SHAPE: non-conforming pins refuse" image-version-mismatch
a_has "scope --image-tag SHAPE: the message says nothing was deployed" "Nothing was deployed"
runpf "$SCRIPT" "STUB_DIGEST_RC=1" -- scope --image-tag "$REAL_TAG"
row_fault "scope --image-tag: crane digest failing -> instrument-fault" image-digest
runpf "$SCRIPT" "STUB_DIGEST=sha256:short" -- scope --image-tag "$REAL_TAG"
row_fault "scope --image-tag: a non-sha256 digest -> instrument-fault" image-digest

# ================================================================ Guard 2: names
printf '\n== Guard 2: names\n'
: > "$CALLLOG"
runpf "$SCRIPT" -- names
a_rc "names control (seven live-shaped names) exits 0" 0
a_has "names control: ok with counts" "names=ok n_total=7 n_inngest=7"
a_lacks "names: no secret value (the names read is reduced at once, D3)" "$VALUE_SENTINEL"
if [ "$(grep -c '^doppler ' "$CALLLOG")" = 1 ]; then pass "names: exactly one outer doppler call (the inner check ran against its own stub)"; else fail "names calls" "$(cat "$CALLLOG")"; fi
a_empty "stub refusal log is empty after the names control (token scoped to the command)" "$REFLOG"
mknames "$SANDBOX/fx/n-dop.json" "${SEVEN[@]}" DOPPLER_PROJECT DOPPLER_CONFIG DOPPLER_ENVIRONMENT
runpf "$SCRIPT" "STUB_NAMES_FILE=$SANDBOX/fx/n-dop.json" -- names
a_has "G2 harness (b): DOPPLER_* extras are filtered by the body's grep -v (must pass)" "names=ok n_total=7 n_inngest=7"
runpf "$SCRIPT" "STUB_NAMES_FILE=$D6" -- names
a_has "D13: exactly six admitted names passes (i<6, not i<=6)" "names=ok n_total=6 n_inngest=6"
runpf "$SCRIPT" "STUB_NAMES_FILE=$D5" -- names
row_refused "G2 m4 / D13: five admitted names -> [names-floor]" names-floor
a_has "G2 m4: the floor refusal carries the counts" "n_inngest=5 of n_total=5 admitted"
# Six admitted names without the Redis disk key pass the boot check's count, and the new host would still be FATAL.
mknames "$SANDBOX/fx/n-noluks.json" "${SEVEN[@]:0:5}" BETTERSTACK_LOGS_TOKEN
runpf "$SCRIPT" "STUB_NAMES_FILE=$SANDBOX/fx/n-noluks.json" -- names
row_refused "DIG-1: six admitted names without INNGEST_REDIS_LUKS_KEY -> [names-luks-key]" names-luks-key
mknames "$SANDBOX/fx/n-x.json" "${SEVEN[@]}" INNGEST_TRACE_RETENTION_MAX_BATCHES_X
runpf "$SCRIPT" "STUB_NAMES_FILE=$SANDBOX/fx/n-x.json" -- names
row_refused "G2 m1: one extra name -> [foreign-secret-name]" foreign-secret-name
a_has "G2 m1: the refusal names exactly that name" "INNGEST_TRACE_RETENTION_MAX_BATCHES_X"
# Two foreign names, the second (in key order) one a different offender: both are named, not only the first.
mknames "$SANDBOX/fx/n-xx.json" "${SEVEN[@]}" AAA_FOREIGN_FIRST ZZZ_FOREIGN_SECOND
runpf "$SCRIPT" "STUB_NAMES_FILE=$SANDBOX/fx/n-xx.json" -- names
row_refused "G2: two extra names -> [foreign-secret-name]" foreign-secret-name
a_has "G2: the first foreign name is named" "AAA_FOREIGN_FIRST"
a_has "G2: the second foreign name is named too" "ZZZ_FOREIGN_SECOND"
a_lacks "G2 m1: and prints no value" "$VALUE_SENTINEL"
mknames "$SANDBOX/fx/n-lc.json" "${SEVEN[@]}" lower-case.name
runpf "$SCRIPT" "STUB_NAMES_FILE=$SANDBOX/fx/n-lc.json" -- names
row_refused "G2: a non-conforming foreign name -> [foreign-secret-name]" foreign-secret-name
a_has "G2: printed as a placeholder" "<non-conforming>"
mknames "$SANDBOX/fx/n-nl.json" "${SEVEN[@]}" $'INNGEST_X\n::notice::PASS'
runpf "$SCRIPT" "STUB_NAMES_FILE=$SANDBOX/fx/n-nl.json" -- names
a_rc "G2 m6: a foreign name carrying a newline and an annotation -> exit 1" 1
a_nerr "G2 m6: exactly one ::error:: line" 1
a_lacks "G2 m6: the injected annotation never prints" "::notice::"
a_lacks "G2 m6: nor its payload" "PASS"
printf '{}' > "$SANDBOX/fx/n-emptyobj.json"
runpf "$SCRIPT" "STUB_NAMES_FILE=$SANDBOX/fx/n-emptyobj.json" -- names
row_refused "G2: an empty names object -> [names-floor]" names-floor
for mode in empty invalid array rc1 rc124 noise; do
  runpf "$SCRIPT" "STUB_DOP_MODE=$mode" -- names
  row_fault "G2 m5: the doppler stub returns $mode -> instrument-fault, never a pass" names-read
done
a_lacks "D4: a doppler stderr token-shape never reaches the log" "ghp_"
runpf "$SCRIPT" "DOPPLER_TOKEN_INNGEST_FLIP_READ=" -- names
row_fault "G2: an empty DOPPLER_TOKEN_INNGEST_FLIP_READ -> instrument-fault" names-token
RC=0; OUT="$(env -i "${BASE_ENV[@]}" PATH=/usr/bin:/bin bash "$SCRIPT" names 2>&1)" || RC=$?
row_fault "G2: no doppler on PATH -> instrument-fault" names-read
# heredoc-pair contract (D13)
# The opener is assembled so guard-vacuity-floor's heredoc scanner does not read a sed argument as an unclosed heredoc.
CHK_OPEN="$(printf '%s' '<' '<' "'CHKEOF'")"
mutate "$REAL_CI" "$SANDBOX/fx/ci-0pair.yml" 1 "s/${CHK_OPEN}//" && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-0pair.yml" -- names
  row_fault "G2 m2 / D13: zero heredoc pairs -> instrument-fault, never a pass" names-extract
}
{ cat "$REAL_CI"; printf "      cat %s\n      echo x\n      CHKEOF\n" "$CHK_OPEN"; } > "$SANDBOX/fx/ci-2pair.yml"
runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-2pair.yml" -- names
row_fault "G2 m3 / D13: two heredoc pairs -> instrument-fault" names-extract
mutate "$REAL_CI" "$SANDBOX/fx/ci-dedent.yml" 1 "/${CHK_OPEN}/,/^      CHKEOF\$/ s/^      set -euo pipefail\$/    set -euo pipefail/" && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-dedent.yml" -- names
  row_fault "D13: a body line indented less than the closer (wrong dedent) -> instrument-fault" names-extract
}
mutate "$REAL_CI" "$SANDBOX/fx/ci-ge.yml" 1 "/${CHK_OPEN}/,/^      CHKEOF\$/ s/exit(NR!=i||i<6)/exit(NR!=i||i<=6)/" && {
  runpf "$SCRIPT" "STUB_NAMES_FILE=$D6" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-ge.yml" -- names
  row_refused "D13: with i<=6 in the file, six names refuse (the body is the file's own, executed)" names-floor
}
# shape pin (D1)
mutate "$REAL_CI" "$SANDBOX/fx/ci-extra.yml" 1 '/^      doppler secrets --only-names --json | jq/a\      echo hi' && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-extra.yml" -- names
  row_fault "D1: an extra command line in the body -> instrument-fault" names-shape
}
mutate "$REAL_CI" "$SANDBOX/fx/ci-sys.yml" 1 "/${CHK_OPEN}/,/^      CHKEOF\$/ s/exit(NR!=i||i<6)/system(\"id\");exit(NR!=i||i<6)/" && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-sys.yml" -- names
  row_fault "D1: system( in the awk program -> instrument-fault" names-shape
}
mutate "$REAL_CI" "$SANDBOX/fx/ci-getline.yml" 1 "/${CHK_OPEN}/,/^      CHKEOF\$/ s/exit(NR!=i||i<6)/\"id\" | getline x;exit(NR!=i||i<6)/" && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-getline.yml" -- names
  row_fault "D1: getline in the awk program -> instrument-fault" names-shape
}
mutate "$REAL_CI" "$SANDBOX/fx/ci-redir.yml" 1 "/${CHK_OPEN}/,/^      CHKEOF\$/ s/}'\$/}' > o.txt/" && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-redir.yml" -- names
  row_fault "D1: a redirect after the pipeline -> instrument-fault" names-shape
}
mutate "$REAL_CI" "$SANDBOX/fx/ci-subst.yml" 1 "/${CHK_OPEN}/,/^      CHKEOF\$/ s/| grep -v /| \$(echo cat) | grep -v /" && {
  runpf "$SCRIPT" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-subst.yml" -- names
  row_fault "D1: a command substitution in the pipeline -> instrument-fault" names-shape
}
# D12: one mutation row per selector of the outer doppler stub, each with its own refusal log
sel=0
for pair in "dev:s/-p soleur-inngest -c prd/-p soleur-inngest -c dev/" "nop:s/ -p soleur-inngest -c prd/ -c prd/"; do
  sel=$((sel + 1))
  mkmut "sel$sel" 1 "${pair#*:}" && {
    runpf "$MPATH" "STUB_REFUSE_LOG=$SANDBOX/ref.sel$sel" -- names
    row_fault "D12: selector mutant ${pair%%:*} (doppler argv) -> the stub exits 64, a fault" names-read
    a_nonempty "D12: selector mutant ${pair%%:*} is logged as a refusal" "$SANDBOX/ref.sel$sel"
  }
done
mkmut selcrane 1 's/run_crane config "\$ref"/run_crane manifest "$ref"/' && {
  runpf "$MPATH" "STUB_REFUSE_LOG=$SANDBOX/ref.crane" -- image
  row_fault "D12: selector mutant crane manifest -> the stub exits 64, a fault" image-config
  a_nonempty "D12: crane manifest is logged as a refusal" "$SANDBOX/ref.crane"
}
mkmut selurl2 1 's/^CRANE_VERSION="v0.20.2"/CRANE_VERSION="v0.20.1"/' && {
  runpf "$MPATH" "GITHUB_ACTIONS=true" "STUB_REFUSE_LOG=$SANDBOX/ref.url" "STUB_CURL_PAYLOAD=$SANDBOX/fx/payload-bad.tgz" -- image
  row_fault "D12: selector mutant (curl download URL) -> the stub exits 64, a fault" crane-install
  a_nonempty "D12: the wrong URL is logged as a refusal" "$SANDBOX/ref.url"
}
mkmut leakgh 1 's/^  child_env DOCKER_CONFIG="\$DCFG" timeout 60/  env DOCKER_CONFIG="$DCFG" timeout 60/' && {
  runpf "$MPATH" "STUB_REFUSE_LOG=$SANDBOX/ref.leak" -- image
  a_nonempty "D2: run_crane inheriting the job environment is caught (a token in crane's environment is logged)" "$SANDBOX/ref.leak"
}
mkmut leakenv 1 's/^  env -i PATH="\$PATH" HOME=/  env PATH="$PATH" HOME=/' && {
  runpf "$MPATH" "GITHUB_ACTIONS=true" "STUB_REFUSE_LOG=$SANDBOX/ref.leakenv" "STUB_CURL_PAYLOAD=$SANDBOX/fx/payload-bad.tgz" -- image
  a_nonempty "S2/A3: child_env no longer starting from an empty environment is caught (a Tier-B key in curl's environment is logged)" "$SANDBOX/ref.leakenv"
}
mkmut leakdop 1 's/raw="$(child_env DOPPLER_TOKEN=/raw="$(env DOPPLER_TOKEN=/' && {
  runpf "$MPATH" "STUB_REFUSE_LOG=$SANDBOX/ref.leakdop" -- names
  a_nonempty "D2: running the doppler read outside the empty environment is caught" "$SANDBOX/ref.leakdop"
}

# Every file seam is ignored under GITHUB_ACTIONS, not only INNGEST_PF_TF: each fixture below would refuse or fault.
runpf "$SCRIPT" "GITHUB_ACTIONS=true" "INNGEST_PF_VARS=$SANDBOX/fx/vars-cax.tf" -- scope
a_has "D7: INNGEST_PF_VARS is ignored under GITHUB_ACTIONS (the real variables.tf is read)" "scope=ok version=$REAL_V arch=$REAL_ARCH"
runpf "$SCRIPT" "GITHUB_ACTIONS=true" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-twosent.json" -- scope
a_has "D7: INNGEST_PF_LEDGER is ignored under GITHUB_ACTIONS (the real ledger is read)" "scope=ok version=$REAL_V"
runpf "$SCRIPT" "GITHUB_ACTIONS=true" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-2pair.yml" -- names
a_has "D7: INNGEST_PF_CLOUDINIT is ignored under GITHUB_ACTIONS (the real cloud-init is executed)" "names=ok"

# ================================================================ the all subcommand, verdict file, rehearsal (D5)
printf '\n== all / verdict file / rehearsal\n'
rm -f "$SANDBOX/rt/inngest-preflight-verdicts.txt"
runpf "$SCRIPT" "RUNNER_TEMP=$SANDBOX/rt" -- all
a_rc "all on the real tree against stubs exits 0" 0
a_has "G1 m2: all prints scope=ok image=ok names=ok" "scope=ok image=ok names=ok"
if [ "$(cat "$SANDBOX/rt/inngest-preflight-verdicts.txt")" = "$(printf 'scope=ok\nimage=ok\nnames=ok')" ]; then pass "verdict file: one line per check run, in order"; else fail "verdict file (ok)" "$(cat "$SANDBOX/rt/inngest-preflight-verdicts.txt")"; fi
runpf "$SCRIPT" "RUNNER_TEMP=$SANDBOX/rt" "INNGEST_PF_TF=$SANDBOX/fx/tf-bump.tf" "STUB_NAMES_FILE=$SANDBOX/fx/n-x.json" "STUB_CONFIG_FILE=$SANDBOX/fx/c-old.json" -- all
a_rc "all collects every refusal and exits 1" 1
a_has "all prints the scope refusal" "::error::[scope-out-of-ledger]"
a_has "all still runs image after a scope refusal" "::error::[image-version-mismatch]"
a_has "all still runs names after a scope refusal" "::error::[foreign-secret-name]"
if [ "$(cat "$SANDBOX/rt/inngest-preflight-verdicts.txt")" = "$(printf 'scope=refused:scope-out-of-ledger\nimage=refused:image-version-mismatch\nnames=refused:foreign-secret-name')" ]; then pass "verdict file: refusals carry their tag"; else fail "verdict file (refused)" "$(cat "$SANDBOX/rt/inngest-preflight-verdicts.txt")"; fi
# Worst wins: a later `scope --plan` ok never erases an earlier would-refuse in the same job's verdict file.
printf 'scope=would-refuse:scope-out-of-ledger\nimage=ok\nnames=ok\n' > "$SANDBOX/rt/inngest-preflight-verdicts.txt"
runpf "$SCRIPT" "RUNNER_TEMP=$SANDBOX/rt" -- scope --plan "$SANDBOX/fx/p-cpx.json"
if grep -qx 'scope=would-refuse:scope-out-of-ledger' "$SANDBOX/rt/inngest-preflight-verdicts.txt"; then pass "verdict file: a later ok never erases an earlier would-refuse"; else fail "verdict file (worst wins)" "$(cat "$SANDBOX/rt/inngest-preflight-verdicts.txt")"; fi
REH=(INNGEST_PREFLIGHT_REHEARSAL=true GITHUB_EVENT_NAME=workflow_dispatch "RUNNER_TEMP=$SANDBOX/rt" "INNGEST_PF_TF=$SANDBOX/fx/tf-bump.tf" "STUB_NAMES_FILE=$SANDBOX/fx/n-x.json" "STUB_CONFIG_FILE=$SANDBOX/fx/c-old.json")
runpf "$SCRIPT" "${REH[@]}" -- all
a_rc "D5: rehearsal on a workflow_dispatch downgrades every refusal and exits 0" 0
a_has "D5: each refusal prints as a would-refuse warning" "::warning::would refuse: [scope-out-of-ledger]"
a_has "D5: image too" "::warning::would refuse: [image-version-mismatch]"
a_has "D5: names too" "::warning::would refuse: [foreign-secret-name]"
a_nerr "D5: no ::error:: line under the rehearsal" 0
if [ "$(cat "$SANDBOX/rt/inngest-preflight-verdicts.txt")" = "$(printf 'scope=would-refuse:scope-out-of-ledger\nimage=would-refuse:image-version-mismatch\nnames=would-refuse:foreign-secret-name')" ]; then pass "verdict file: downgraded refusals read would-refuse:<tag>"; else fail "verdict file (rehearsal)" "$(cat "$SANDBOX/rt/inngest-preflight-verdicts.txt")"; fi
for v in True "true " 1 yes TRUE; do
  runpf "$SCRIPT" "${REH[@]}" "INNGEST_PREFLIGHT_REHEARSAL=$v" -- all
  a_rc "D5: INNGEST_PREFLIGHT_REHEARSAL='$v' still refuses (exit 1)" 1
done
runpf "$SCRIPT" "${REH[@]}" "GITHUB_EVENT_NAME=push" -- all
a_rc "D5: the rehearsal env on a push event still refuses" 1
a_has "D5: and prints errors" "::error::[scope-out-of-ledger]"
runpf "$SCRIPT" "${REH[@]}" "GITHUB_EVENT_NAME=" -- all
a_rc "D5: the rehearsal env with no event name still refuses" 1
runpf "$SCRIPT" "${REH[@]}" "STUB_DOP_MODE=rc1" -- all
a_rc "D5: an instrument-fault is never downgraded (exit 1)" 1
a_has "D5: the fault stays an error" "::error::[instrument-fault] stage=names-read"
a_has "D5: while the refusals beside it still downgrade" "::warning::would refuse: [scope-out-of-ledger]"
runpf "$SCRIPT" "RUNNER_TEMP=$SANDBOX/rt" "STUB_DOP_MODE=rc1" -- names
if [ "$(grep -c '^names=' "$SANDBOX/rt/inngest-preflight-verdicts.txt")" = 1 ] && grep -q '^names=instrument-fault$' "$SANDBOX/rt/inngest-preflight-verdicts.txt"; then pass "verdict file: a re-run replaces its line, a fault reads instrument-fault"; else fail "verdict file (fault)" "$(cat "$SANDBOX/rt/inngest-preflight-verdicts.txt")"; fi
runpf "$SCRIPT" "RUNNER_TEMP=$SANDBOX/rt" "INNGEST_PF_TF=$SANDBOX/fx/tf-bump.tf" -- scope
runpf "$SCRIPT" "RUNNER_TEMP=$SANDBOX/rt" -- scope
if [ "$(grep -c '^scope=' "$SANDBOX/rt/inngest-preflight-verdicts.txt")" = 1 ] && grep -q '^scope=refused:scope-out-of-ledger$' "$SANDBOX/rt/inngest-preflight-verdicts.txt"; then pass "verdict file: scope run twice (the plan-step re-run) leaves one line, and the worse verdict stands"; else fail "verdict file (rerun)" "$(cat "$SANDBOX/rt/inngest-preflight-verdicts.txt")"; fi

# ================================================================ harness: mutants of the script copy
printf '\n== mutants of the script (each scenario must stop behaving as the real script does)\n'
sc_dup() { runpf "$1" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-dup.json" -- scope; is_refused scope-ledger-unreadable; }
sc_neg() { runpf "$1" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-neg.json" -- scope; is_refused scope-ledger-unreadable; }
sc_nosent() { runpf "$1" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-nosent.json" -- scope; is_refused scope-ledger-unreadable; }
sc_twosent() { runpf "$1" "INNGEST_PF_LEDGER=$SANDBOX/fx/l-twosent.json" -- scope; is_refused scope-ledger-unreadable; }
sc_arch() { runpf "$1" "INNGEST_PF_VARS=$SANDBOX/fx/vars-cax.tf" -- scope; is_refused scope-out-of-ledger; }
sc_version() { runpf "$1" "INNGEST_PF_TF=$SANDBOX/fx/tf-bump.tf" -- scope; is_refused scope-out-of-ledger; }
sc_all() { runpf "$1" -- all; [ "$RC" = 0 ] && grep -qF 'scope=ok image=ok names=ok' <<<"$OUT"; }
sc_shape() { runpf "$1" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-extra.yml" -- names; is_fault names-shape; }
sc_pairs() { runpf "$1" "INNGEST_PF_CLOUDINIT=$SANDBOX/fx/ci-2pair.yml" -- names; is_fault names-extract; }
sc_twoenv() { runpf "$1" "STUB_CONFIG_FILE=$SANDBOX/fx/c-two.json" -- image; is_fault image-config; }
sc_substr() { runpf "$1" "STUB_CONFIG_FILE=$SANDBOX/fx/c-substr.json" -- image; is_fault image-config; }
sc_sha() { runpf "$1" "STUB_CONFIG_FILE=$SANDBOX/fx/c-sha.json" -- image; is_refused image-version-mismatch; }
sc_hostile() { runpf "$1" "STUB_CONFIG_FILE=$SANDBOX/fx/c-host.json" -- image; [ "$(errlines)" = 1 ] && ! grep -qF pwned <<<"$OUT"; }
# one annotation line, nothing spilled onto a second line: every output line is the error, the backfill note or the verdict
sc_hostile_one() { runpf "$1" "STUB_CONFIG_FILE=$SANDBOX/fx/c-host.json" -- image; [ "$(errlines)" = 1 ] && [ "$(awk '!/^::error::\[|^mirror_only backfill|^image=/{c++} END{print c+0}' <<<"$OUT")" = 0 ]; }
sc_xtrace() { RC=0; OUT="$(env -i PATH=/usr/bin:/bin SHELLOPTS=xtrace bash "$1" scope 2>&1)" || RC=$?; [ "$RC" = 78 ]; }
sc_seam() { runpf "$1" "GITHUB_ACTIONS=true" "STUB_CURL_PAYLOAD=$SANDBOX/fx/payload-bad.tgz" -- image; is_fault crane-install; }
sc_older() { runpf "$1" "STUB_CONFIG_FILE=$SANDBOX/fx/c-old.json" -- image; is_refused image-version-mismatch && grep -qF 'OLDER than' <<<"$OUT"; }
sc_planmiss() { runpf "$1" -- scope --plan "$SANDBOX/fx/p-miss.json"; is_fault scope-plan; }
sc_downgrade_scope() { RC=0; OUT="$(env -i "${BASE_ENV[@]}" INNGEST_PF_TF="$SANDBOX/fx/tf-bump.tf" INNGEST_PREFLIGHT_REHEARSAL=true GITHUB_EVENT_NAME=workflow_dispatch bash "$1" scope 2>&1)" || RC=$?; is_refused scope-out-of-ledger; }
sc_downgrade_fault() { runpf "$1" "${REH[@]}" "STUB_DOP_MODE=rc1" -- all; [ "$RC" = 1 ]; }
sc_foreign() { runpf "$1" "STUB_NAMES_FILE=$SANDBOX/fx/n-x.json" -- names; is_refused foreign-secret-name; }
sc_luks() { runpf "$1" "STUB_NAMES_FILE=$SANDBOX/fx/n-noluks.json" -- names; is_refused names-luks-key; }

# the real script satisfies every scenario (so a "killed" below is the mutant's doing, not a broken scenario)
for sc in sc_dup sc_neg sc_nosent sc_twosent sc_arch sc_version sc_shape sc_pairs sc_twoenv sc_substr sc_sha sc_hostile sc_hostile_one sc_seam sc_older sc_planmiss sc_downgrade_scope sc_downgrade_fault sc_foreign sc_luks; do
  if "$sc" "$SCRIPT"; then pass "mutant control: the real script satisfies $sc"; else fail "mutant control: $sc" "rc=$RC out: $(printf '%s' "$OUT" | head -c 300)"; fi
done
if sc_all "$SCRIPT"; then pass "mutant control: the real script satisfies sc_all"; else fail "mutant control: sc_all" "$(printf '%s' "$OUT" | head -c 300)"; fi
if sc_xtrace "$SCRIPT"; then pass "mutant control: the real script satisfies sc_xtrace"; else fail "mutant control: sc_xtrace" "$RC"; fi

mkmut g1a 1 's/if \[ "\$ledger_hits" != 1 \]; then/if false; then/' && killed "G1 harness (a): dropping the exactly-one-row check is caught by the duplicate-row fixture" sc_dup "$MPATH"
mkmut g1neg 1 's/if \[\[ "\$row" != \*"\${SCOPE_STEM}\${sentences}"\* \]\]; then/if false; then/' && killed "G1: dropping the positive Hop-1 stem anchor is caught" sc_neg "$MPATH"
mkmut g1b 1 's/if \[ "\$n_sent" != 1 \]; then/if [ "$n_sent" -gt 1 ]; then/' && killed "G1: dropping the zero-sentence arm of the exactly-one check is caught" sc_nosent "$MPATH"
mkmut g1c 1 's/ || \[ "\$larch" != "\$arch" \]//' && killed "G1 m5: comparing the version only (not the arch) is caught" sc_arch "$MPATH"
mkmut g1d 1 's/\[ "\$lver" != "\$tfver" \] || //' && killed "G1 m1: comparing the arch only (not the version) is caught" sc_version "$MPATH"
mkmut g1e 1 '/^    run_check scope ""$/d' && killed "G1 m2: scope removed from all is caught" sc_all "$MPATH"
mkmut g3e 1 '/^    run_check image$/d' && killed "G3 m2: image removed from all is caught" sc_all "$MPATH"
mkmut g2e 1 '/^    run_check names$/d' && killed "G2: names removed from all is caught" sc_all "$MPATH"
mkmut g1f 1 's/ || { fault scope-plan "the plan.s hcloud_server\.inngest has no recognisable[^}]*}/ || arch=amd64/' && killed "G1 D10: falling back to a default arch for a missing plan server_type is caught" sc_planmiss "$MPATH"
mkmut g2a 1 's/chk_shape_ok "\$body" ||/true ||/' && killed "G2 harness (a): dropping the shape pin is caught" sc_shape "$MPATH"
mkmut g2b 1 's/\[ "\$opens" -eq 1 \] \&\& \[ "\$closes" -eq 1 \]/[ "$opens" -ge 1 ] \&\& [ "$closes" -ge 1 ]/' && killed "G2 m3: dropping the exactly-one-pair rule is caught" sc_pairs "$MPATH"
mkmut g3a 1 's/if \[ "\$nv" != 1 \] || \[ "\$ns" != 1 \]; then/if false; then/' && killed "G3 harness (a): comparing only the first Env entry is caught" sc_twoenv "$MPATH"
mkmut g3b 2 's/startswith("INNGEST_CLI_VERSION=")/contains("INNGEST_CLI_VERSION=")/g' && killed "D14: matching the Env name as a substring is caught" sc_substr "$MPATH"
mkmut g3c 1 's/ \&\& \[ "\$bsha" = "\$tfsha" \]//' && killed "G3 m4: dropping the sha comparison is caught" sc_sha "$MPATH"
mkmut g3d 1 's/if \[ "\$lo" = "\$bver" \]; then/if false; then/' && killed "D14: the OLDER branch removed is caught" sc_older "$MPATH"
mkmut d4a 1 's/^RE_VER=.*/RE_VER=./' && killed "D4: a permissive baked-version shape check (the hostile value reaching the log) is caught" sc_hostile "$MPATH"
mkmut d4b 2 -e 's/^RE_VER=.*/RE_VER=./' -e '/m="\${m\/\/\$.\\n.\/}"/d' && killed "D4: emit() no longer stripping LF (behind a permissive shape check) is caught by the hostile Env row" sc_hostile_one "$MPATH"
mkmut d5a 1 's/^DOWNGRADE=0$/DOWNGRADE=1/' && killed "D5: a downgrade honoured outside all (single scope) is caught" sc_downgrade_scope "$MPATH"
mkmut d5b 1 's/^    \*) line="\$name=instrument-fault"; ANY_FAIL=1 ;;$/    *) line="$name=instrument-fault" ;;/' && killed "D5: an instrument-fault that no longer fails the run is caught" sc_downgrade_fault "$MPATH"
mkmut x78 1 's/^  \*x\*) printf/  *zzzz*) printf/' && killed "xtrace: dropping the refusal is caught" sc_xtrace "$MPATH"
mkmut seam 1 's/if \[ -z "\${GITHUB_ACTIONS-}" \] \&\& \[ -n "\${CRANE_BIN-}" \]; then/if [ -n "${CRANE_BIN-}" ]; then/' && killed "D7: honouring CRANE_BIN under GITHUB_ACTIONS is caught" sc_seam "$MPATH"
mkmut g2f 1 's/^    refuse foreign-secret-name /    true foreign-secret-name /' && killed "G2: dropping the foreign-name refusal is caught" sc_foreign "$MPATH"
mkmut g2g 1 's/^      jq -e .has("INNGEST_REDIS_LUKS_KEY")./      true/' && killed "DIG-1: dropping the disk-key requirement is caught" sc_luks "$MPATH"

# ================================================================ final accounting
a_empty "the control stub refusal log stayed empty for the whole run (every stub saw only its modelled argv)" "$REFLOG"

TOTAL=$((passes + fails))
printf '\n== %d passed, %d failed (%d assertions, %d mutants)\n' "$passes" "$fails" "$TOTAL" "$MUTANTS_RUN"
# Anti-vacuity floors, reported with printf + exit so a neutered pass()/fail() cannot hide them.
MIN_ASSERTIONS=264
if [ "$passes" -lt "$MIN_ASSERTIONS" ]; then
  printf 'FAIL: assertion floor: only %d assertions passed, floor %d\n' "$passes" "$MIN_ASSERTIONS" >&2
  exit 1
fi
MIN_MUTANTS=31
if [ "$fails" -eq 0 ] && [ "$MUTANTS_RUN" -lt "$MIN_MUTANTS" ]; then
  printf 'FAIL: assertion floor: only %d mutants ran, floor %d\n' "$MUTANTS_RUN" "$MIN_MUTANTS" >&2
  exit 1
fi
if [ "${#FAILURES[@]}" -ne "$fails" ]; then printf 'FAIL INSTRUMENT: fail() ledger (%d) disagrees with the counter (%d)\n' "${#FAILURES[@]}" "$fails" >&2; exit 1; fi
[ "$fails" -eq 0 ]
