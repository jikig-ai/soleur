#!/usr/bin/env bash
# relay-inngest-flip-read-token.test.sh: behaviour suite for relay-inngest-flip-read-token.sh
# (#12158, #9927 step D2-3 PR 1; plan Guard 2 "Relay seed-order precondition", AC5).
#
# FIXTURES. Every case builds a REAL git world: a bare `origin.git`, a working `seed` repo that
# pushes to it, and a `clone` (the owner's checkout) with the SUT and its library copied in at
# their repository paths, so the SUT resolves the library from ITS repository root and measures
# `origin/main` of ITS clone. No environment variable redirects the repository. The clone's
# WORKTREE loader always carries both skips; only the fixture origin's `main` varies per row.
# Run head SHAs are real commits of the fixture repository.
#
# STUBS (strict, the g1b-ssh-trio-bootstrap.test.sh shape). `gh`, `doppler` and `terraform` are
# PATH stubs that answer only the exact argv the SUT is meant to send and log everything else to
# refused.log with exit 64; the suite ends with a "zero unmodelled stub calls" row. PATH is a
# symlink farm of named system tools, so a real doppler, gh or terraform can never run. The
# doppler `run` stub compares the state read's argv element by element, injects the two TF_STATE_AWS_*
# names plus TF_LOG, TF_CLI_ARGS_output and TF_CLI_ARGS_init into its child as a Doppler config could.
# The terraform stub refuses `output` and `init` unless it holds the Tier-B pair under the AWS_* names and none of the steering
# variables, so the SUT's clean shell after `doppler run` is exercised on every output read.
#
# SECRETS. Token-shaped values are synthesized at run time (cq-test-fixtures-synthesized-only).
# The leak rows assert that no 12-character window of a value, or of its sha256, sha1 or md5,
# reaches any output or argv log, and that every 12+ hex run in the output sits in one of the
# library's digest=, approval_digest= or --plan-digest fields.
# shellcheck disable=SC2016 # jq programs and fixture shell source are single-quoted on purpose
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
export LC_ALL=C

# Canonical copy of assert_fixture_dir from plugins/soleur/test/test-helpers.sh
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

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../../.." && pwd)"
SUT_REL="apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh"
LIB_REL="plugins/soleur/scripts/lib/operator-script.sh"
SUT_SRC="${REPO}/${SUT_REL}"
LIB_SRC="${REPO}/${LIB_REL}"
[[ -r "$LIB_SRC" ]] || { printf '[FATAL] missing %s\n' "$LIB_SRC" >&2; exit 2; }
REAL_JQ="$(command -v jq)" || { printf '[FATAL] jq is required\n' >&2; exit 2; }

# shellcheck source=/dev/null
source "${REPO}/plugins/soleur/test/lib/git-fixture-env.sh"

SBX="$(mktemp -d -t relay-ifr-test.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 2; }
assert_fixture_dir "$SBX"
trap 'chmod -R u+rwx "$SBX" 2>/dev/null || true; rm -rf -- "$SBX"' EXIT
SBX="$(cd "$SBX" && pwd -P)"
assert_fixture_dir "$SBX"   # re-checked: an empty $(cd ...) would root every fixture path at /
git_fixture_env "$SBX" || { printf '[FATAL] git_fixture_env refused %s\n' "$SBX" >&2; exit 2; }
mkdir -p "$SBX/bin" "$SBX/sys" "$SBX/runs" "$SBX/ctl" "$SBX/tpl" || exit 2

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; if [[ -n "${D:-}" && -f "$D/out" ]]; then sed 's/^/    /' "$D/out" | tail -n 12; fi; }
check() { if [[ "$1" -eq 0 ]]; then ok "$2"; else no "$2"; fi; }

# Instrument self-test (ADR-193). check() decides almost every verdict below, so it is driven too:
# rc 0 must move PASS only, rc 1 must move FAIL only. An always-pass check() stops the suite here
# (TD-1). The refusal is printf >&2 + exit 1, never through ok()/no().
_p=$PASS; _f=$FAIL
ok "instrument probe" >/dev/null; no "instrument probe" >/dev/null
if [[ "$PASS" -ne $((_p + 1)) || "$FAIL" -ne $((_f + 1)) ]]; then
  printf '[FATAL] instrument self-test failed: ok()/no() did not move PASS and FAIL by one each\n' >&2
  exit 1
fi
check 0 "instrument probe" >/dev/null
if [[ "$PASS" -ne $((_p + 2)) || "$FAIL" -ne $((_f + 1)) ]]; then
  printf '[FATAL] instrument self-test failed: check 0 did not move PASS (and only PASS) by one\n' >&2
  exit 1
fi
check 1 "instrument probe" >/dev/null
if [[ "$PASS" -ne $((_p + 2)) || "$FAIL" -ne $((_f + 2)) ]]; then
  printf '[FATAL] instrument self-test failed: check 1 did not move FAIL (and only FAIL) by one\n' >&2
  exit 1
fi
PASS=$_p; FAIL=$_f

# Synthesized token-shaped values (never real; built at run time so no literal token sits in git).
rand_hex() { od -An -N24 -tx1 /dev/urandom | tr -d ' \n'; }
S_V1="dp.st.prd.SYNTHa$(rand_hex)"
S_V2="dp.st.prd.SYNTHb$(rand_hex)"
S_OTHER="dp.st.prd.SYNTHc$(rand_hex)"
# Run times relative to the real clock: the relay lists finished runs over `--created >= max(bound,
# now - 31d) - 31d`, and the gh stub honours that filter on each fixture's createdAt (TD-F3). The
# template world's PR 1 commit is made at "now", so every time below predates PR 1.
ago() { "$REAL_JQ" -rn --argjson d "$1" '(now - ($d * 86400)) | strftime("%Y-%m-%dT%H:%M:%SZ")'; }
T_PRE="$(ago 2)" T_OLD="$(ago 20)" T_IN29="$(ago 29)" T_OUT40="$(ago 40)"
for t in "$T_PRE" "$T_OLD" "$T_IN29" "$T_OUT40"; do
  [[ "$t" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || { printf '[FATAL] run-time anchor %s\n' "$t" >&2; exit 2; }
done

# --- PATH: a farm of named system tools (no doppler, gh or terraform can leak in) ----------
for t in bash sh env git jq sed awk gawk mawk grep cut tr date od id stat mktemp printenv find \
  sha256sum shasum sha1sum md5sum sort uniq head tail cat rm mkdir chmod readlink realpath dirname \
  basename wc paste base64 ln cp mv tee sleep timeout touch ls expr seq diff cmp uname rmdir xargs \
  tac comm true false hostname whoami perl; do
  p="$(command -v "$t" 2>/dev/null)" || continue
  [[ "$p" == /* ]] || continue
  ln -sf "$p" "$SBX/sys/$t"
done

# --- strict stubs ---------------------------------------------------------------------------
assert_fixture_dir "$SBX"
cat > "$SBX/bin/doppler" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}" JQ="${STUB_JQ:?}" v=""
if [[ " $* " == *" secrets set "* ]]; then v="$(cat; printf x)"; v="${v%x}"; fi
no() { printf 'dp-refused %s\n' "$*" >> "$D/refused.log"; exit 64; }
line="$*"; printf 'dp %s\n' "${line//$'\n'/ }" >> "$D/argv.log"
if [[ $# -eq 6 && "$1 $2 $4 $5" == "configure get --plain --scope" ]]; then
  [[ "$6" == "${STUB_INFRA:?}" ]] || no "$@"
  case "$3" in
    api-host) if [[ -f "$D/api-host" ]]; then cat "$D/api-host"; else printf 'https://api.doppler.com\n'; fi ;;
    verify-tls) if [[ -f "$D/verify-tls" ]]; then cat "$D/verify-tls"; else printf '\n'; fi ;;
    *) no "$@" ;;
  esac
  exit 0
fi
if [[ $# -eq 7 && "$1 $2 $3 $4 $6" == "secrets --only-names --json -p -c" ]]; then
  case "$5/$7" in
    soleur-infra-privileged/prd)
      [[ ! -f "$D/nolist" && ! -f "$D/tiera-only" ]] || exit 1
      if [[ -f "$D/nolist-after-set" && -s "$D/writes.log" ]]; then exit 1; fi
      ( shopt -s nullglob; for f in "$D/store/"*; do printf '%s\n' "${f##*/}"; done ) | "$JQ" -Rn '[inputs | {(.): {}}] | add // {}'
      exit 0 ;;
  esac
  no "$@"
fi
if [[ "$*" == "secrets download --no-file --no-fallback --format json -p soleur-infra-privileged -c prd" ]]; then
  [[ ! -f "$D/nodownload" ]] || exit 1
  {
    printf '{"DOPPLER_CONFIG":"prd","DOPPLER_ENVIRONMENT":"prd","DOPPLER_PROJECT":"soleur-infra-privileged"}\n'
    ( shopt -s nullglob; for f in "$D/store/"*; do "$JQ" -n --arg k "${f##*/}" --rawfile v "$f" '{($k): $v}'; done )
  } | "$JQ" -cs 'add'
  exit 0
fi
if [[ "$*" == "secrets set DOPPLER_TOKEN_INNGEST_FLIP_READ -p soleur-infra-privileged -c prd --silent" ]]; then
  if [[ -f "$D/setfail" ]]; then printf 'SET-STDERR-CANARY the API refused this write\n' >&2; exit 1; fi
  mkdir -p "$D/store"
  printf '%s' "$v" > "$D/store/$3"
  printf 'set %s\n' "$3" >> "$D/writes.log"
  exit 0
fi
if [[ "${1:-}" == "run" ]]; then
  # A world whose login reads Tier A only: soleur/prd_terraform answers (any child), Tier B does not.
  if [[ -f "$D/tiera-only" && " $* " == *" -p soleur -c prd_terraform "* ]]; then
    while [[ "$1" != "--" ]]; do shift; done; shift
    export AWS_ACCESS_KEY_ID=synth-tiera-state-id AWS_SECRET_ACCESS_KEY=synth-tiera-state-key
    exec "$@"
  fi
  # The state read, pinned element by element (the -c body with newlines read as `;`): the
  # Tier-B pair only, no fallback file, and a clean shell before Terraform starts.
  want=(run --no-fallback -p soleur-infra-privileged -c prd
    --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY --
    /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4
    -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH -u TF_CLI_ARGS -u TF_CLI_ARGS_output -u TF_CLI_ARGS_init
    -u TF_DATA_DIR -u TF_WORKSPACE -u AWS_SESSION_TOKEN -u AWS_PROFILE -u AWS_DEFAULT_PROFILE
    /usr/bin/bash --noprofile --norc -p -c)
  body='export AWS_ACCESS_KEY_ID="${TF_STATE_AWS_ACCESS_KEY_ID:?}" AWS_SECRET_ACCESS_KEY="${TF_STATE_AWS_SECRET_ACCESS_KEY:?}"; unset TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY; exec terraform'
  n=${#want[@]} i=0
  for (( i = 0; i < n; i++ )); do [[ "${@:i+1:1}" == "${want[i]}" ]] || no "$@"; done
  got="${@:n+1:1}"; got="${got//$'\n'/; }"; while [[ "$got" == *"  "* ]]; do got="${got//  / }"; done; got="${got#; }"
  if [[ "$got" == "$body output -no-color -raw \"\$1\"" ]]; then
    [[ $# -eq $((n + 3)) && "${@:n+2:1}" == "_" && "${@:n+3:1}" == "inngest_flip_read_token" ]] || no "$@"
  else
    [[ "$got" == "$body init -input=false -lockfile=readonly -reconfigure" && $# -eq $((n + 1)) ]] || no "$@"
  fi
  [[ ! -f "$D/run-deny" && ! -f "$D/tiera-only" ]] || exit 1
  shift 9
  # A Doppler config can carry these; doppler run would inject them into the child.
  export TF_LOG=TRACE TF_CLI_ARGS_output=-json TF_CLI_ARGS_init=-upgrade
  export TF_STATE_AWS_ACCESS_KEY_ID=synth-tierb-state-id TF_STATE_AWS_SECRET_ACCESS_KEY=synth-tierb-state-key
  exec "$@"
fi
no "$@"
STUB

assert_fixture_dir "$SBX"
cat > "$SBX/bin/terraform" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}"
no() { printf 'tf-refused %s\n' "$*" >> "$D/refused.log"; exit 64; }
printf 'tf %s\n' "$*" >> "$D/argv.log"
if [[ $# -eq 1 && "$1" == "version" ]]; then
  [[ -z "${TF_CLI_ARGS:-}${TF_CLI_ARGS_version:-}" ]] || no "version with TF_CLI_ARGS set"
  printf 'Terraform v%s\non linux_amd64\n' "$(cat "$D/tf-version" 2>/dev/null || printf '1.10.5')"
  exit 0
fi
# clean_state_env <what>: Terraform holds the state pair under the AWS_* names and nothing else that
# steers it. In the Tier-A-only world the Tier-A pair is served too, so a relay that fell back to it
# would read the output and turn its row red.
clean_state_env() {
  local e
  for e in BASH_ENV ENV PS4 TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_LOG_PATH TF_CLI_ARGS TF_CLI_ARGS_output TF_CLI_ARGS_init TF_DATA_DIR TF_WORKSPACE \
    AWS_SESSION_TOKEN AWS_PROFILE AWS_DEFAULT_PROFILE TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY; do
    [[ -z "$(printenv "$e")" ]] || no "$1 with $e set"
  done
  case "$(printenv AWS_ACCESS_KEY_ID)/$(printenv AWS_SECRET_ACCESS_KEY)" in
    synth-tierb-state-id/synth-tierb-state-key) : ;;
    *) no "$1 without the Tier-B state pair" ;;
  esac
}
if [[ "$*" == "init -input=false -lockfile=readonly -reconfigure" ]]; then clean_state_env init; printf 'init\n' >> "$D/tf-init.log"; exit 0; fi
if [[ "$*" == "output -no-color -raw inngest_flip_read_token" ]]; then
  [[ -f "$D/tiera-only" ]] || clean_state_env output
  # tf-fail.<n> fails the n-th output read of the run.
  printf 'read\n' >> "$D/tf-reads"
  [[ ! -f "$D/tf-fail.$(grep -c . "$D/tf-reads")" && -f "$D/tf-output" ]] || exit 1
  cat "$D/tf-output"
  exit 0
fi
no "$@"
STUB

assert_fixture_dir "$SBX"
cat > "$SBX/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}" JQ="${STUB_JQ:?}"
no() { printf 'gh-refused %s\n' "$*" >> "$D/refused.log"; exit 64; }
printf 'gh %s\n' "$*" >> "$D/argv.log"
# A gh that drains its stdin (a pager probe, a prompt): it swallows the rest of a caller's `while
# read` list unless the caller hands it /dev/null.
[[ ! -f "$D/gh-eats-stdin" ]] || cat >/dev/null
if [[ $# -eq 12 && "$1 $2 $3 $4 $5 $6 $7 $9 ${10} ${11}" == "run list --repo jikig-ai/soleur --branch main --status -L 100 --json" ]]; then
  case "$8/${12}" in
    queued/headSha,databaseId,workflowName|in_progress/headSha,databaseId,workflowName|pending/headSha,databaseId,workflowName|waiting/headSha,databaseId,workflowName|requested/headSha,databaseId,workflowName)
      [[ ! -f "$D/gh-fail-$8" ]] || exit 1
      if [[ -f "$D/runs-$8.json" ]]; then cat "$D/runs-$8.json"; else printf '[]\n'; fi
      exit 0 ;;
  esac
  no "$@"
fi
# Finished runs: one list PER Tier-B workflow file, over a created-since window.
re_wf='^[a-z0-9-]+\.yml$'; re_created='^>=[0-9]{4}-[0-9]{2}-[0-9]{2}$'
if [[ $# -eq 16 && "$1 $2 $3 $4 $5 $7 $8 $9 ${10} ${11} ${13} ${14} ${15} ${16}" == "run list --repo jikig-ai/soleur --workflow --branch main --status completed --created -L 1000 --json databaseId,headSha,startedAt,updatedAt,attempt,workflowName" ]]; then
  [[ "$6" =~ $re_wf && "${12}" =~ $re_created ]] || no "$@"
  [[ ! -f "$D/gh-fail-completed" ]] || exit 1
  [[ -f "$D/runs-completed-$6.json" ]] || { printf '[]\n'; exit 0; }
  # gh filters on the run's ORIGINAL created_at (a re-run keeps it): drop runs created before the
  # date, then print only the requested fields. A fixture run without createdAt is a harness bug.
  "$JQ" -e 'type == "array" and all(.[]; (.createdAt // "") | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T"))' "$D/runs-completed-$6.json" >/dev/null 2>&1 \
    || { "$JQ" -e 'type == "array"' "$D/runs-completed-$6.json" >/dev/null 2>&1 && no "fixture run without createdAt in $6"; cat "$D/runs-completed-$6.json"; exit 0; }
  "$JQ" -cS --arg d "${12#>=}" '[.[] | select(.createdAt[0:10] >= $d) | del(.createdAt)]' "$D/runs-completed-$6.json"
  exit 0
fi
if [[ $# -eq 7 && "$1 $2 $4 $5 $6 $7" == "run view --repo jikig-ai/soleur --json jobs" && "$3" =~ ^[0-9]+$ ]]; then
  if [[ -f "$D/jobs-$3.json" ]]; then cat "$D/jobs-$3.json"; else printf '{"jobs":[]}\n'; fi
  exit 0
fi
if [[ $# -eq 7 && "$1 $2 $3 $4 $5 $7" == "run view --repo jikig-ai/soleur --job --log" && "$6" =~ ^[0-9]+$ ]]; then
  [[ -f "$D/log-$6.txt" ]] || exit 1
  cat "$D/log-$6.txt"
  exit 0
fi
no "$@"
STUB
chmod +x "$SBX/bin/"*

# --- the fixture loader texts ---------------------------------------------------------------
LOADER_OLD='name: infra-credentials
runs:
  using: composite
  steps:
    - shell: bash
      run: |
        readonly DTF_NAME="DOPPLER_TOKEN_TF"
        unknown_doppler_keys() { # <payload>
          printf '"'"'%s'"'"' "$1" | jq -r --arg dtf "$DTF_NAME" "
            keys[] | select(startswith(\"DOPPLER_\"))
                   | select(ascii_upcase != \$dtf)" 2>/dev/null | paste -sd, -
        }
        unknown="$(unknown_doppler_keys "$payload")"
        if [[ -n "$unknown" ]]; then
          echo "::notice title=infra-privileged::exporting DOPPLER_-prefixed keys as SECRETS (not CLI config): ${unknown}. If Doppler has added a new CLI configuration variable, add it to META_FILTER."
        fi
        for k in $broad_keys; do
          [[ "${k^^}" == "$DTF_NAME" ]] && continue
          printf '"'"'%s\n'"'"' "$k" >> "$GITHUB_ENV"
        done
        for k in $narrow_keys; do
          [[ "${k^^}" == "$DTF_NAME" ]] && continue
          printf '"'"'%s\n'"'"' "$k" >> "$GITHUB_ENV"
        done
'
LOADER_GOOD='name: infra-credentials
runs:
  using: composite
  steps:
    - shell: bash
      run: |
        readonly DTF_NAME="DOPPLER_TOKEN_TF"
        readonly IFR_NAME="DOPPLER_TOKEN_INNGEST_FLIP_READ"
        readonly IFR_STEM="INNGEST_FLIP_READ"
        unknown_doppler_keys() { # <payload>
          printf '"'"'%s'"'"' "$1" | jq -r --arg dtf "$DTF_NAME" --arg ifr "$IFR_STEM" "
            keys[] | select(ascii_upcase != \$dtf)
                   | select(ascii_upcase | contains(\$ifr) | not)" 2>/dev/null | paste -sd, -
        }
        for k in $broad_keys; do
          [[ "${k^^}" == "$DTF_NAME" ]] && continue
          # D9: [[ "${k^^}" == *"$IFR_STEM"* ]] && continue is the stem skip below
          [[ "${k^^}" == *"$IFR_STEM"* ]] && continue
          printf '"'"'%s\n'"'"' "$k" >> "$GITHUB_ENV"
        done
        for k in $narrow_keys; do
          [[ "${k^^}" == "$DTF_NAME" ]] && continue
          [[ "${k^^}" == *"$IFR_STEM"* ]] && continue
          printf '"'"'%s\n'"'"' "$k" >> "$GITHUB_ENV"
        done
'
SKIP_LINE='[[ "${k^^}" == *"$IFR_STEM"* ]] && continue'
# loader_variant <kind> -> the GOOD loader with one defect (or a must-pass reshaping).
loader_variant() {
  case "$1" in
    no-broad)  printf '%s' "$LOADER_GOOD" | awk -v s="$SKIP_LINE" '{ t = $0; sub(/^[ \t]+/, "", t) } t == s && !done { done = 1; next } { print }' ;;
    no-narrow) printf '%s' "$LOADER_GOOD" | awk -v s="$SKIP_LINE" '{ t = $0; sub(/^[ \t]+/, "", t) } t == s { n++; if (n == 2) next } { print }' ;;
    comment-broad) printf '%s' "$LOADER_GOOD" | awk -v s="$SKIP_LINE" '{ t = $0; sub(/^[ \t]+/, "", t) } t == s && !done { done = 1; sub(/\[\[/, "# [["); print; next } { print }' ;;
    no-ifr-name) printf '%s' "$LOADER_GOOD" | grep -v 'readonly IFR_NAME=' ;;
    no-unknown-exclusion) printf '%s' "$LOADER_GOOD" | sed -e 's/ --arg ifr "\$IFR_STEM"//' -e '/contains(\\\$ifr)/d' ;;
    reshaped) printf '%s' "$LOADER_GOOD" | awk -v s="$SKIP_LINE" '{ t = $0; sub(/^[ \t]+/, "", t) } t == s { printf "\t\t  %s   \n", s; next } /readonly IFR_NAME=/ { held = $0; next } /readonly IFR_STEM=/ { print; print "      " held "  "; next } { print }' ;;
    *) printf 'bad variant %s\n' "$1" >&2; return 1 ;;
  esac
}

WF_DRIFT='name: Scheduled Terraform drift
on:
  schedule:
    - cron: "0 6,18 * * *"
jobs:
  drift:
    runs-on: ubuntu-latest
    environment: infra-privileged
    steps:
      - uses: actions/checkout@v4
      - name: Load infra credentials (tiered)
        uses: ./.github/actions/infra-credentials
        with:
          doppler-token-tf: true
'
WF_CI='name: CI
on: [push]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: bash scripts/test-all.sh
'
# The narrow deploy-channel arm (scheduled-inngest-health.yml's shape): it calls the loader but
# never reads Tier B and logs `source=tier_b_deploy_channel`, so it is not Tier-B evidence.
WF_NARROW='name: Scheduled inngest health
on:
  schedule:
    - cron: "*/15 * * * *"
jobs:
  probe:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Load deploy-channel credentials
        uses: ./.github/actions/infra-credentials
        with:
          doppler-project: soleur-deploy-channel
          doppler-token-deploy-channel: ${{ secrets.DOPPLER_TOKEN_DEPLOY_CHANNEL }}
'

# --- the REAL loader and mutants of a copy of it (TD-4, PAT-1/2/3, TD-2, TD-3, A3) ----------
# D1's loader check runs against .github/actions/infra-credentials/action.yml of THIS worktree, so
# a loader edit that breaks the relay's reading of it turns this suite red in the same PR.
REAL_LOADER="${REPO}/.github/actions/infra-credentials/action.yml"
[[ -r "$REAL_LOADER" ]] || { printf '[FATAL] missing %s\n' "$REAL_LOADER" >&2; exit 2; }
RL="$SBX/real-loader"
mkdir -p "$RL" || exit 2
assert_fixture_dir "$RL"
cp "$REAL_LOADER" "$RL/real.yml" || exit 2
export RL_SKIP='[[ "${k^^}" == *"$IFR_STEM"* ]] && continue'
export RL_SEL='select(ascii_upcase | contains(\$ifr) | not)'
# real_mutant <name> <awk program>: a copy of the real loader through <awk program>; FATAL when
# the edit changed nothing (a no-op mutant would turn a must-refuse row into a test of nothing).
real_mutant() {
  assert_fixture_dir "$RL"
  awk "$2" "$RL/real.yml" > "$RL/$1.yml" || exit 2
  cmp -s "$RL/real.yml" "$RL/$1.yml" && { printf '[FATAL] real-loader mutant %s changed nothing\n' "$1" >&2; exit 2; }
  return 0
}
real_mutant no-narrow-skip 'index($0, ENVIRON["RL_SKIP"]) && !d { d = 1; next } { print }'
real_mutant no-select 'index($0, ENVIRON["RL_SEL"]) { next } { print }'
real_mutant stem-value '{ sub(/readonly IFR_STEM="INNGEST_FLIP_READ"/, "readonly IFR_STEM=\"INNGEST_FLIPREAD\"") } { print }'
real_mutant both-in-broad 'index($0, ENVIRON["RL_SKIP"]) { n++; if (n == 1) next; print; print; next } { print }'
real_mutant heredoc-skip 'index($0, ENVIRON["RL_SKIP"]) && !d { d = 1; match($0, /^ */); p = substr($0, 1, RLENGTH); print p "cat <<'"'"'EOF'"'"'"; print; print p "EOF"; next } { print }'
real_mutant reformatted 'index($0, ENVIRON["RL_SKIP"]) { match($0, /^ */); printf "%s[[  \"${k^^}\"  ==  *\"${IFR_STEM}\"*  ]]   &&  continue   # D9 (reformatted)\n", substr($0, 1, RLENGTH); next } { print }'
[[ "$(grep -c 'D9 (reformatted)$' "$RL/reformatted.yml")" -eq 2 ]] || { printf '[FATAL] the reformatted mutant did not rewrite both skips\n' >&2; exit 2; }
[[ "$(grep -cF -- "$RL_SKIP" "$RL/both-in-broad.yml")" -eq 2 ]] || { printf '[FATAL] the both-in-broad mutant does not hold two skips\n' >&2; exit 2; }

# --- the template world (built once, copied per case) ---------------------------------------
TPL="$SBX/tpl"
(
  set -e
  cd "$TPL"
  git init -q --bare -b main origin.git
  git init -q -b main seed
  cd seed
  mkdir -p .github/actions/infra-credentials .github/workflows apps/web-platform/infra/scripts
  printf '.env\n.env.tmp.*\nbootstrap-runs.jsonl\n.terraform/\n' > .gitignore
  printf '%s' "$LOADER_OLD" > .github/actions/infra-credentials/action.yml
  printf '%s' "$WF_DRIFT" > .github/workflows/scheduled-terraform-drift.yml
  printf '%s' "$WF_CI" > .github/workflows/ci.yml
  printf '%s' "$WF_NARROW" > .github/workflows/scheduled-inngest-health.yml
  printf 'fixture root\n' > apps/web-platform/infra/README.md
  git add -A && git commit -q -m "pre-PR1 loader"
  printf '%s' "$LOADER_GOOD" > .github/actions/infra-credentials/action.yml
  git add -A && git commit -q -m "PR 1: withhold the INNGEST_FLIP_READ stem"
  git remote add origin "$TPL/origin.git"
  git push -q origin main
) || { printf '[FATAL] template world failed\n' >&2; exit 2; }
PRE_SHA="$(git -C "$TPL/seed" rev-parse HEAD~1)" || exit 2
PR1_SHA="$(git -C "$TPL/seed" rev-parse HEAD)" || exit 2

CASE_N=0
new_case() {
  CASE_N=$((CASE_N + 1))
  D="$SBX/runs/${CASE_N}-${1//[^A-Za-z0-9_-]/_}"
  assert_fixture_dir "$D"
  mkdir -p "$D/store" "$D/xdg" "$D/home" "$D/tmp" || exit 2
  : > "$D/argv.log"; : > "$D/refused.log"; : > "$D/writes.log"; : > "$D/out"
  cp -a "$TPL/origin.git" "$D/origin.git" && cp -a "$TPL/seed" "$D/seed" || exit 2
  git -C "$D/seed" remote set-url origin "$D/origin.git" || exit 2
  printf '%s' "$S_V1" > "$D/tf-output"
  # Default evidence: one finished pre-seed Tier-B run on main, on the PR 1 head, whose loader
  # logged the PR 1 state field. The echoed step source sits in the log as GitHub prints it.
  # The `gh run list --json` shape: only the requested fields, keys sorted as gh prints them.
  printf '[{"attempt":1,"createdAt":"%s","databaseId":501,"headSha":"%s","startedAt":"%s","updatedAt":"%s","workflowName":"Scheduled Terraform drift"}]\n' "$T_PRE" "$PR1_SHA" "$T_PRE" "$T_PRE" > "$D/runs-completed-scheduled-terraform-drift.yml.json"
  printf '{"jobs":[{"databaseId":9001,"steps":[{"name":"Set up job"},{"name":"Load infra credentials (tiered)"}]}]}\n' > "$D/jobs-501.json"
  write_log 9001 absent
  BIN="$SBX/bin"
  EXTRA_ENV=()
}

# write_log <job-id> <state|none> [exporting-list]: a rendered loader job log.
write_log() {
  assert_fixture_dir "$D"
  local st="$2" field=""
  [[ "$st" == "none" ]] || field=" inngest_flip_read_token=${st}"
  {
    printf 'drift\tLoad infra credentials (tiered)\t2026-01-01T00:00:01.0000000Z ##[group]Run ./.github/actions/infra-credentials\n'
    printf 'drift\tLoad infra credentials (tiered)\t2026-01-01T00:00:01.1000000Z   echo "::notice title=infra-privileged::source=tier_b exported=${n} doppler_token_tf=${dtf_state} inngest_flip_read_token=withheld"\n'
    if [[ -n "${3:-}" ]]; then
      printf 'drift\tLoad infra credentials (tiered)\t2026-01-01T00:00:04.0000000Z ##[notice]exporting DOPPLER_-prefixed keys as SECRETS (not CLI config): %s. If Doppler has added a new CLI configuration variable, add it to META_FILTER.\n' "$3"
    fi
    printf 'drift\tLoad infra credentials (tiered)\t2026-01-01T00:00:05.0000000Z ##[notice]source=tier_b exported=12 git_data_root_state=privileged github_app_runtime_token=withheld r2_account_tokens=withheld doppler_token_tf=withheld%s\n' "$field"
  } > "$D/log-$1.txt"
}

# push_variant <kind>: commit a loader variant on the seed repo and push it to origin's main.
push_variant() {
  assert_fixture_dir "$D/seed"
  loader_variant "$1" > "$D/seed/.github/actions/infra-credentials/action.yml" || exit 2
  git -C "$D/seed" commit -q -am "loader variant $1" && git -C "$D/seed" push -q origin main || exit 2
}

# make_clone: the owner's checkout. Its WORKTREE loader always carries both skips.
make_clone() {
  assert_fixture_dir "$D/clone"
  git clone -q "$D/origin.git" "$D/clone" || exit 2
  printf '%s' "$LOADER_GOOD" > "$D/clone/.github/actions/infra-credentials/action.yml"
  mkdir -p "$D/clone/apps/web-platform/infra/scripts" "$D/clone/plugins/soleur/scripts/lib" "$D/clone/apps/web-platform/infra/.terraform"
  cp "$SUT_SRC" "$D/clone/$SUT_REL" 2>/dev/null && chmod 0755 "$D/clone/$SUT_REL"
  cp "$LIB_SRC" "$D/clone/$LIB_REL"
  printf '{"version":3,"backend":{"type":"s3","config":{}}}\n' > "$D/clone/apps/web-platform/infra/.terraform/terraform.tfstate"
  INFRA="$(cd "$D/clone/apps/web-platform/infra" && pwd -P)"
  SUT="$D/clone/$SUT_REL"
  LEDGER="$D/clone/apps/web-platform/infra/scripts/bootstrap-runs.jsonl"
}

run_relay() {
  assert_fixture_dir "$D"
  local rc=0 nonce="${RELAY_NONCE:-}"
  : > "$D/tf-reads"
  env -i HOME="$D/home" PATH="${BIN}:$SBX/sys" TMPDIR="$D/tmp" LC_ALL=C \
    STUB_DIR="$D" STUB_JQ="$REAL_JQ" STUB_INFRA="$INFRA" XDG_STATE_HOME="$D/xdg" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 \
    GIT_CEILING_DIRECTORIES="$SBX" \
    ${nonce:+SOLEUR_APPROVAL_NONCE="$nonce"} \
    ${EXTRA_ENV[@]+"${EXTRA_ENV[@]}"} \
    bash "$SUT" "$@" > "$D/out" 2>&1 || rc=$?
  RC="$rc"
}

mint_receipt() { # <stage> <argv...> -> prints a nonce bound to the clone's SUT
  (
    set -euo pipefail
    export XDG_STATE_HOME="$D/xdg"
    local stage="$1"; shift
    # shellcheck source=/dev/null
    source "$LIB_SRC"
    local real digest
    real="$(soleur_approval_realpath "$SUT")"
    digest="$(soleur_approval_binding_digest "$real" "$stage" "$@")"
    soleur_approval_mint "$digest" "test-session"
  )
}

plan_digest_from_out() {
  sed -n 's/^SOLEUR_BOOTSTRAP_PLAN stage=[^ ]* operations=[0-9]* digest=\([0-9a-f]*\)$/\1/p' "$D/out"
}

# plan_then_apply: run the write plan, then the approved apply. PLAN_OUT keeps the plan output.
plan_only() {
  assert_fixture_dir "$D"
  RELAY_NONCE="" run_relay --stage relay-tierb-secret
  PLAN_RC="$RC"; DIG="$(plan_digest_from_out)"
  cp "$D/out" "$D/out.plan"
}
apply_now() {
  local nonce
  [[ -n "$DIG" ]] || { RC=99; return 1; }
  nonce="$(mint_receipt relay-tierb-secret --stage relay-tierb-secret --apply --plan-digest "$DIG")" || { RC=98; return 1; }
  RELAY_NONCE="$nonce" run_relay --stage relay-tierb-secret --apply --plan-digest "$DIG"
}

has() { grep -qF -- "$1" "$D/out"; }
verdict() { grep -qxF -- "SOLEUR_RELAY_VERDICT stage=$1 verdict=$2" "$D/out"; }
no_writes() { [[ ! -s "$D/writes.log" ]] && ! grep -q '^dp secrets set' "$D/argv.log"; }
# dp_calls -> every Doppler call of the case in order, one word each. A call of any other shape prints whole.
dp_calls() { sed -nE 's/^dp configure get ([a-z-]+) --plain --scope .*/\1/;t p;s/^dp run --no-fallback -p soleur-infra-privileged -c prd --only-secrets .*/state/;t p;s/^dp secrets --only-names .*/names/;t p;s/^dp secrets download .*/download/;t p;s/^(dp .*)/\1/;t p;b;:p;p' "$D/argv.log" | paste -sd, -; }
# names_next: the refusal sentence names the next action.
names_next() { grep -qE 'then (re-run preflight|run the stage again)' "$D/out"; }
refused_write() { # <verdict>
  [[ "$RC" -ne 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_PRECONDITION_FAILED stage=relay-tierb-secret' "$D/out" && verdict relay-tierb-secret "$1" && no_writes
}
refused_read() { # <stage> <verdict>
  [[ "$RC" -eq 1 ]] && grep -qF "SOLEUR_BOOTSTRAP_STAGE_FAILED stage=$1" "$D/out" && verdict "$1" "$2"
}

# =============================================================================
printf '\n[static]\n'
new_case static; assert_fixture_dir "$D"
r=1
[[ -f "$SUT_SRC" && -x "$SUT_SRC" && "$(stat -c %a "$SUT_SRC" 2>/dev/null)" == "755" ]] \
  && [[ "$(sed -n 2p "$SUT_SRC")" == "# SOLEUR-GENERATED-OPERATOR-SCRIPT v2" ]] && r=0
check "$r" "st.1 the relay exists, is mode 0755 and carries the v2 header on line 2"

make_clone
rc=0; env -i PATH="${BIN}:$SBX/sys" STUB_DIR="$D" STUB_JQ="$REAL_JQ" bash "$SUT" --list > "$D/out" 2>&1 || rc=$?
r=1
if [[ "$rc" -eq 0 && "$(grep -c '^SOLEUR_BOOTSTRAP_STAGE_DECL ' "$D/out")" -eq 3 ]] \
   && [[ "$(sed -n 's/^SOLEUR_BOOTSTRAP_STAGE_DECL stage=\([^ ]*\) class=\([^ ]*\)$/\1:\2/p' "$D/out" | paste -sd, -)" == "preflight:read,relay-tierb-secret:write,verify:read" ]] \
   && [[ ! -s "$D/argv.log" ]]; then r=0; fi
check "$r" "st.2 (Guard 2 row 8) --list under env -i declares preflight,relay-tierb-secret,verify in order with zero tool calls"

rc=0; env -i PATH="${BIN}:$SBX/sys" STUB_DIR="$D" STUB_JQ="$REAL_JQ" bash -x "$SUT" --list > "$D/out" 2>&1 || rc=$?
r=1; [[ "$rc" -eq 78 && ! -s "$D/argv.log" ]] && r=0
check "$r" "st.3 xtrace refuses with exit 78 before any call"

run_relay --help
r=1; [[ "$RC" -eq 0 ]] && has 'relay-inngest-flip-read-token.sh --stage <name> --apply --plan-digest <digest>' && r=0
check "$r" "st.4a the library resolves from the clone's repository root (no SOLEUR_OP_LIB, no CLAUDE_PLUGIN_ROOT)"
mv "$D/clone/$LIB_REL" "$D/lib.moved"
run_relay --help
r=1; [[ "$RC" -eq 64 ]] && has "SOLEUR_BOOTSTRAP_LIB_MISSING path=$D/clone/$LIB_REL" && r=0
check "$r" "st.4b with the repo-root library gone it exits 64 naming <repo-root>/$LIB_REL (never a spec-relative path)"
mv "$D/lib.moved" "$D/clone/$LIB_REL"

run_relay --stage all
r=1; [[ "$RC" -eq 64 ]] && has 'SOLEUR_BOOTSTRAP_UNKNOWN_STAGE stage=all' && [[ ! -s "$D/argv.log" ]] && r=0
check "$r" "st.5 an undeclared stage exits 64 with zero tool calls"

printf '.env\n.terraform/\n' > "$D/clone/.gitignore"
run_relay --stage preflight
r=1; [[ "$RC" -eq 64 ]] && has 'SOLEUR_BOOTSTRAP_ENV_NOT_IGNORED' && [[ ! -s "$D/argv.log" ]] && r=0
check "$r" "st.6 a ledger that git would commit is refused before any call"

# =============================================================================
printf '\n[preflight]\n'
new_case pf-ok; make_clone; assert_fixture_dir "$D"
run_relay --stage preflight
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_BOOTSTRAP_STAGE_OK stage=preflight changed=0' && has 'SOLEUR_RELAY_PREFLIGHT tierb_key=absent' && no_writes && r=0
check "$r" "pf.1 preflight passes on a seed-ready world and reports the Tier-B key absent"

new_case pf-present; make_clone; assert_fixture_dir "$D"
printf '%s' "$S_V1" > "$D/store/DOPPLER_TOKEN_INNGEST_FLIP_READ"
run_relay --stage preflight
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_RELAY_PREFLIGHT tierb_key=present' && r=0
check "$r" "pf.2 preflight reports the Tier-B key present from a names-only read"

# (TDR2-3) Every state the PR 1 loader can log is proof that the PR 1 loader ran, `delivered` included: after #12158
# PR 2 the newest finished Tier-B run may be the opted-in host replace itself.
for st in withheld withheld_copy delivered; do  # pf.1 covers absent, the default world
  new_case "pf-state-$st"; make_clone; assert_fixture_dir "$D"
  write_log 9001 "$st"
  run_relay --stage preflight
  r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_BOOTSTRAP_STAGE_OK stage=preflight changed=0' && no_writes && r=0
  check "$r" "pf.13 (TDR2-3) the newest finished Tier-B run reported ${st}: the seed order holds and preflight passes"
done

new_case pf-state-unknown; make_clone; assert_fixture_dir "$D"
write_log 9001 zz-unknown
run_relay --stage preflight
r=1; [[ "$RC" -ne 0 ]] && ! has 'SOLEUR_BOOTSTRAP_STAGE_OK' && no_writes && r=0
check "$r" "pf.14 (TDR-4) a state word the PR 1 loader never logs is no proof that it ran: preflight refuses"

for var in DOPPLER_TOKEN DOPPLER_API_HOST DOPPLER_VERIFY_TLS; do
  new_case "pf-env-$var"; make_clone; assert_fixture_dir "$D"
  EXTRA_ENV=("$var=synth-steering-value")
  run_relay --stage preflight
  r=1; refused_read preflight doppler_env && has "$var" && ! grep -q '^dp ' "$D/argv.log" && names_next && r=0
  check "$r" "pf.3 ${var} in the environment is refused before any Doppler call, naming the variable"
done

new_case pf-api-host; make_clone; assert_fixture_dir "$D"
printf 'https://api.doppler.example.invalid\n' > "$D/api-host"
run_relay --stage preflight
r=1; refused_read preflight doppler_api_host && ! grep -qE '^dp (run|secrets)' "$D/argv.log" && r=0
check "$r" "pf.4 a non-default Doppler api-host is refused before any secret-bearing call"

new_case pf-verify-tls; make_clone; assert_fixture_dir "$D"
printf 'false\n' > "$D/verify-tls"
run_relay --stage preflight
r=1; refused_read preflight doppler_verify_tls && ! grep -qE '^dp (run|secrets)' "$D/argv.log" && r=0
check "$r" "pf.5 verify-tls=false is refused before any secret-bearing call"

new_case pf-tf-missing; make_clone; assert_fixture_dir "$D"
assert_fixture_dir "$SBX"
mkdir -p "$D/bin"; cp "$SBX/bin/doppler" "$SBX/bin/gh" "$D/bin/"; BIN="$D/bin"
run_relay --stage preflight
r=1; refused_read preflight tool_missing && has 'terraform' && r=0
check "$r" "pf.6 terraform missing from PATH is a named verdict"

new_case pf-tf-old; make_clone; assert_fixture_dir "$D"
printf '1.5.7' > "$D/tf-version"
run_relay --stage preflight
r=1; refused_read preflight terraform_version && r=0
check "$r" "pf.7 a terraform older than the root's required_version is a named verdict"

new_case pf-tf-args; make_clone; assert_fixture_dir "$D"
EXTRA_ENV=(TF_CLI_ARGS=-json TF_CLI_ARGS_version=-json)
run_relay --stage preflight
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_BOOTSTRAP_STAGE_OK stage=preflight changed=0' && r=0
check "$r" "pf.7b TF_CLI_ARGS in the caller's shell does not reach the version check"

new_case pf-uninit; make_clone; assert_fixture_dir "$D"
rm -f "$INFRA/.terraform/terraform.tfstate"
run_relay --stage preflight
r=1; refused_read preflight root_uninitialised && has 'terraform init' && ! grep -q '^dp run' "$D/argv.log" && r=0
check "$r" "pf.8 an uninitialised root is a named verdict with the init command, before the output read"

# The root_uninitialised remedy is a command an agent copies: run the printed text itself, from the
# clone's root, under a hostile environment. The stubs pin its argv and what reaches Terraform.
fix="$(sed -n 's/^.*Fix, from the repository root: \((cd .*)\), then run the stage again\..*$/\1/p' "$D/out")"
[[ -n "$fix" ]] || printf 'no printed init remedy\n' >> "$D/out"
rc=0; ( cd "$D/clone" && env -i PATH="${BIN}:$SBX/sys" STUB_DIR="$D" STUB_JQ="$REAL_JQ" STUB_INFRA="$INFRA" \
  TF_DATA_DIR=/nonexistent TF_WORKSPACE=other AWS_PROFILE=other bash -c "${fix:-exit 9}" ) >> "$D/out" 2>&1 || rc=$?
r=1; [[ "$rc" -eq 0 && "$(cat "$D/tf-init.log" 2>/dev/null)" == "init" ]] && r=0
check "$r" "pf.8b (#14331) the printed terraform init remedy runs as printed, with the Tier-B pair, the same unset list and the same clean shell"

# (#14331) A login that reads soleur/prd_terraform but not soleur-infra-privileged/prd. The stubs WOULD
# serve the output through Tier A, so a relay that still read it that way passes and reds the row.
tiera_only() { assert_fixture_dir "$D"; : > "$D/tiera-only"; }
# The state read fails, and so does the names-only read: the login or the network, never the output. Tier A was never asked.
login_refusal() {
  has INCONCLUSIVE && has 'this Doppler login cannot read soleur-infra-privileged/prd' && has 'run doppler login with the owner identity' && has 'a network fault' && ! has output_unreadable \
    && [[ "$(grep -c '^dp secrets --only-names' "$D/argv.log")" -eq 1 ]] && ! grep -qE '^dp .*-p soleur ' "$D/argv.log"
}
# The state read fails although the login works: every other cause is named, with the init that repairs a stale checkout.
output_refusal() {
  has 'the output is not recorded yet' && has 'latest push run of apply-web-platform-infra.yml' && has 'state key pair was refused' && has 'initialised before the state bucket moved' \
    && has 'network fault' && has 'First run this init' && has 'If the init succeeds and this verdict comes back' && has 'terraform init -input=false -lockfile=readonly -reconfigure' && ! has tierb_unreadable && ! has 'doppler login' \
    && [[ "$(grep -c '^dp secrets --only-names' "$D/argv.log")" -eq 1 ]]
}
new_case pf-tiera; make_clone; assert_fixture_dir "$D"; tiera_only
run_relay --stage preflight
r=1; refused_read preflight tierb_unreadable && login_refusal && no_writes && r=0
check "$r" "pf.9 (#14331) only the Tier-A read works: preflight refuses tierb_unreadable, names the login and the network, and never asks Tier A"

new_case w-tiera; make_clone; assert_fixture_dir "$D"; tiera_only
plan_only
r=1; refused_write tierb_unreadable && login_refusal && [[ -z "$DIG" ]] && r=0
check "$r" "pf.9b (#14331) only the Tier-A read works: the write plan refuses tierb_unreadable, prints no digest and writes nothing"

# hostile_env: the caller's shell and Terraform steering. The BASH_ENV file records, each time any
# bash sources it, whether a state key is in that shell's environment.
hostile_env() {
  assert_fixture_dir "$D"
  printf 'if [[ -n "${TF_STATE_AWS_SECRET_ACCESS_KEY:-}${AWS_SECRET_ACCESS_KEY:-}" ]]; then printf "with-key\\n"; else printf "no-key\\n"; fi >> %q\n' "$D/bashenv.log" > "$D/bashenv.sh"
  EXTRA_ENV=("BASH_ENV=$D/bashenv.sh" "TF_DATA_DIR=$D/other-data" "TF_WORKSPACE=other" "AWS_PROFILE=other")
}
new_case pf-hostile; make_clone; assert_fixture_dir "$D"; hostile_env
run_relay --stage preflight
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_BOOTSTRAP_STAGE_OK stage=preflight changed=0' && [[ ! -s "$D/refused.log" ]] \
  && grep -qxF 'tf output -no-color -raw inngest_flip_read_token' "$D/argv.log" && grep -qxF no-key "$D/bashenv.log" && ! grep -qxF with-key "$D/bashenv.log" && r=0
check "$r" "pf.15 (#14331) BASH_ENV, TF_DATA_DIR, TF_WORKSPACE and AWS_PROFILE set by the caller: none reaches Terraform, and BASH_ENV never runs while a state key is in the environment"

new_case pf-static-tiera; assert_fixture_dir "$D"
r=1; ! grep -nE 'prd_terraform|TIERA_|tiera_read_check|-p soleur( |$)' "$SUT_SRC" > "$D/out" \
  && [[ "$(grep -vE '^[[:space:]]*#' "$SUT_SRC" | grep -c 'terraform output')" -eq 1 ]] && r=0
check "$r" "pf.16 (#14331) the relay names no Tier-A state source, and terraform output runs at exactly one place"

new_case pf-empty; make_clone; assert_fixture_dir "$D"
: > "$D/tf-output"
run_relay --stage preflight
r=1; refused_read preflight output_empty && has 'apply-web-platform-infra.yml' && r=0
check "$r" "pf.10 (scenario 9) an empty Terraform output names the push-apply check"

new_case pf-shape; make_clone; assert_fixture_dir "$D"
printf 'not-a-service-token-synth' > "$D/tf-output"
run_relay --stage preflight
r=1; refused_read preflight output_shape && ! has 'not-a-service-token-synth' && r=0
check "$r" "pf.11 an output that is not dp.st.-shaped is refused without echoing it"

new_case pf-unreadable; make_clone; assert_fixture_dir "$D"
rm -f "$D/tf-output"
run_relay --stage preflight
r=1; refused_read preflight output_unreadable && has 'exited 1' && ! has 'read back empty' && output_refusal && r=0
check "$r" "pf.10b (CQ-2) the login works and the output read fails: output_unreadable with its exit status and the other causes, never 'not recorded' as fact"

new_case w-unreadable; make_clone; assert_fixture_dir "$D"
rm -f "$D/tf-output"
plan_only
r=1; refused_write output_unreadable && output_refusal && [[ -z "$DIG" ]] && r=0
check "$r" "pf.10c the login works and the output read fails: the write plan refuses output_unreadable and prints no digest"

# The success path makes exactly these Doppler calls: a names read appears only where the stage itself lists names (preflight's end).
new_case pf-calls; make_clone; assert_fixture_dir "$D"
run_relay --stage preflight; got="$(dp_calls)"
r=1; [[ "$RC" -eq 0 && "$got" == "api-host,verify-tls,state,names" ]] && r=0
check "$r" "pf.17 a state read that works adds no Doppler call to preflight (got ${got})"
new_case w-calls; make_clone; assert_fixture_dir "$D"
plan_only; got="$(dp_calls)"
r=1; [[ "$PLAN_RC" -eq 0 && "$got" == "api-host,verify-tls,state,download" ]] && r=0
check "$r" "pf.17b nor to the write plan (got ${got})"

new_case pf-names-unreadable; make_clone; assert_fixture_dir "$D"
: > "$D/nolist"
run_relay --stage preflight
r=1; refused_read preflight tierb_unreadable && has 'name list could not be read' && names_next && r=0
check "$r" "pf.12 (CQ-1) an unreadable Tier-B name list at the end of preflight prints its verdict and fix (no bare why under errexit)"

# =============================================================================
printf '\n[Guard 2: the seed-order check]\n'
new_case g2-3-broad; push_variant no-broad; make_clone; assert_fixture_dir "$D"
plan_only
r=1; refused_write d1_skip_count && names_next && r=0
check "$r" "g2.3 (row 3) origin main with the broad skip deleted and the narrow kept: the write plan refuses, zero writes"
run_relay --stage preflight
r=1; refused_read preflight d1_skip_count && r=0
check "$r" "g2.3b the same world: preflight refuses too"

new_case g2-3-narrow; push_variant no-narrow; make_clone; assert_fixture_dir "$D"
plan_only
r=1; refused_write d1_skip_count && r=0
check "$r" "g2.3c origin main with the narrow skip deleted and the broad kept: refused"

new_case g2-4-comment; push_variant comment-broad; make_clone; assert_fixture_dir "$D"
plan_only
r=1; refused_write d1_skip_count && r=0
check "$r" "g2.4 (row 4) the broad skip commented out on origin main (a comment still quotes it): refused"

for st in queued in_progress pending waiting requested; do
  new_case "g2-5-$st"; make_clone; assert_fixture_dir "$D"
  printf '[{"headSha":"%s","databaseId":7001,"workflowName":"CI"}]\n' "$PRE_SHA" > "$D/runs-$st.json"
  plan_only
  r=1; refused_write d1_pre_pr1_run && names_next && has 'run=7001 workflow="CI" head='"${PRE_SHA:0:10}" && has 'gh run cancel 7001' && r=0
  check "$r" "g2.5 (row 5, AN-2) a ${st} run of a second workflow on a pre-PR-1 head: refused, naming run, workflow and head"
done

new_case g2-6-stale; make_clone; assert_fixture_dir "$D"
push_variant no-broad
r=1; [[ "$(git -C "$D/clone" rev-parse origin/main)" == "$PR1_SHA" ]] && r=0
check "$r" "g2.6 harness: the clone's stale origin/main still carries both skips"
plan_only
r=1; refused_write d1_skip_count && r=0
check "$r" "g2.6 (row 6) the remote's main lost the broad skip after the clone fetched: the stage fetches and refuses"

new_case g2-7-fetch; make_clone; assert_fixture_dir "$D"
git -C "$D/clone" remote set-url origin "$D/no-such-origin.git"
plan_only
r=1; refused_write d1_fetch_failed && names_next && r=0
check "$r" "g2.7a (row 7) a failed fetch is INCONCLUSIVE and refuses (the stale ref would have passed)"

new_case g2-7-gh; make_clone; assert_fixture_dir "$D"
: > "$D/gh-fail-queued"
plan_only
r=1; refused_write d1_gh_failed && r=0
check "$r" "g2.7b (row 7) a gh run list failure is INCONCLUSIVE and refuses"

new_case g2-7-limit; make_clone; assert_fixture_dir "$D"
"$REAL_JQ" -cn --arg s "$PR1_SHA" '[range(100) | {headSha: $s, databaseId: (8000 + .), workflowName: "Scheduled Terraform drift"}]' > "$D/runs-in_progress.json"
plan_only
r=1; refused_write d1_list_at_limit && r=0
check "$r" "g2.7c (row 7) a run list at its -L limit is INCONCLUSIVE and refuses"

new_case g2-no-pr1; make_clone; assert_fixture_dir "$D"
git -C "$D/seed" push -q -f origin "${PRE_SHA}:main" || exit 2
plan_only
r=1; refused_write d1_no_pr1 && has 'PR 1 is not on main yet' && r=0
check "$r" "g2.10 origin main without PR 1: refused with 'merge it, wait for the next Tier-B run'"

new_case g2-unknown-head; make_clone; assert_fixture_dir "$D"
printf '[{"headSha":"%s","databaseId":7002,"workflowName":"CI"}]\n' "$(printf 'f%.0s' $(seq 40))" > "$D/runs-queued.json"
plan_only
r=1; refused_write d1_unknown_head && has 'run=7002 workflow="CI" head=ffffffffff' && r=0
check "$r" "g2.11 (AN-2) a queued run on a commit the clone does not hold is INCONCLUSIVE, naming the run"

new_case g2-old-loader; make_clone; assert_fixture_dir "$D"
write_log 9001 none
plan_only
r=1; refused_write d1_old_loader && r=0
check "$r" "g2.12 the newest finished Tier-B run logged no inngest_flip_read_token field: refused"

new_case g2-no-finished; make_clone; assert_fixture_dir "$D"
printf '[]\n' > "$D/runs-completed-scheduled-terraform-drift.yml.json"
plan_only
r=1; refused_write d1_no_finished_run && r=0
check "$r" "g2.13 no finished Tier-B run on main: INCONCLUSIVE"

new_case g2-ifr-name; push_variant no-ifr-name; make_clone; assert_fixture_dir "$D"
plan_only
r=1; refused_write d1_ifr_name && r=0
check "$r" "g2.14 main's loader without the IFR_NAME literal: refused"

new_case g2-unknown-excl; push_variant no-unknown-exclusion; make_clone; assert_fixture_dir "$D"
plan_only
r=1; refused_write d1_unknown_exclusion && r=0
check "$r" "g2.15 main's loader without the unknown_doppler_keys stem exclusion: refused"

# --- D1 against the REAL loader (TD-4, PAT-1) and mutants of a copy of it ----------------------
# push_loader_file <file> <message>: commit a loader file on the seed repo and push it to origin's main.
push_loader_file() {
  assert_fixture_dir "$D/seed"
  cp "$1" "$D/seed/.github/actions/infra-credentials/action.yml" || exit 2
  git -C "$D/seed" commit -q -am "$2" && git -C "$D/seed" push -q origin main || exit 2
}
new_case g2-real; push_loader_file "$RL/real.yml" "the real loader"; make_clone; assert_fixture_dir "$D"
run_relay --stage preflight
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_BOOTSTRAP_STAGE_OK stage=preflight changed=0' && has 'PASS: main carries the withhold' && r=0
check "$r" "g2.16 (positive control) the REAL .github/actions/infra-credentials/action.yml on origin main passes the D1 loader check"

for mv in no-narrow-skip:d1_skip_count both-in-broad:d1_skip_count heredoc-skip:d1_skip_count no-select:d1_unknown_exclusion stem-value:d1_ifr_stem; do
  new_case "g2-real-${mv%%:*}"; push_loader_file "$RL/${mv%%:*}.yml" "real loader mutant ${mv%%:*}"; make_clone; assert_fixture_dir "$D"
  run_relay --stage preflight
  r=1; refused_read preflight "${mv#*:}" && no_writes && r=0
  check "$r" "g2.17 the REAL loader with mutant ${mv%%:*} on origin main: preflight refuses with ${mv#*:}"
done

new_case g2-real-reformatted; push_loader_file "$RL/reformatted.yml" "real loader, skips reformatted"; make_clone; assert_fixture_dir "$D"
run_relay --stage preflight
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_BOOTSTRAP_STAGE_OK stage=preflight changed=0' && r=0
check "$r" "g2.18 (must-PASS) the REAL loader with both skips re-spaced, \${IFR_STEM} and a trailing comment still passes"

new_case g2-rerun; make_clone; assert_fixture_dir "$D"
"$REAL_JQ" -cS --arg h "$PRE_SHA" --arg c "$T_PRE" '. + [{attempt: 2, createdAt: $c, databaseId: 480, headSha: $h, startedAt: "2099-01-01T00:00:00Z", updatedAt: "2099-01-01T00:09:00Z", workflowName: "Scheduled Terraform drift"}]' "$D/runs-completed-scheduled-terraform-drift.yml.json" > "$D/runs.tmp" && mv "$D/runs.tmp" "$D/runs-completed-scheduled-terraform-drift.yml.json"
plan_only
r=1; refused_write d1_pre_pr1_rerun && has "run=480 workflow=scheduled-terraform-drift.yml attempt=2 head=${PRE_SHA:0:10}" && has 'gh run delete 480' && r=0
check "$r" "g2.19 (SEC-1) a finished pre-PR-1 Tier-B run re-run after PR 1 landed: the write plan refuses naming it"

new_case g2-crowded; make_clone; assert_fixture_dir "$D"
# Main's real mix: a pre-PR-1 run that finished long before PR 1 (attempt 1), one Tier-B drift run,
# and twenty newer narrow-arm runs whose logs carry only source=tier_b_deploy_channel.
"$REAL_JQ" -cS --arg h "$PRE_SHA" --arg c "$T_OLD" '. + [{attempt: 1, createdAt: $c, databaseId: 470, headSha: $h, startedAt: $c, updatedAt: $c, workflowName: "Scheduled Terraform drift"}]' "$D/runs-completed-scheduled-terraform-drift.yml.json" > "$D/runs.tmp" && mv "$D/runs.tmp" "$D/runs-completed-scheduled-terraform-drift.yml.json"
"$REAL_JQ" -cnS --arg h "$PR1_SHA" --arg c "$T_PRE" '[range(20) | {attempt: 1, createdAt: $c, databaseId: (600 + .), headSha: $h, startedAt: "2026-01-02T00:00:00Z", updatedAt: "2026-01-02T00:01:00Z", workflowName: "Scheduled inngest health"}]' > "$D/runs-completed-scheduled-inngest-health.yml.json"
for i in $(seq 600 619); do
  printf '{"jobs":[{"databaseId":%s,"steps":[{"name":"Load deploy-channel credentials"}]}]}\n' "$(( i + 9000 ))" > "$D/jobs-$i.json"
  printf 'probe\tLoad deploy-channel credentials\t2026-01-02T00:00:05.0000000Z ##[notice]source=tier_b_deploy_channel exported=3 r2_account_tokens=withheld doppler_token_tf=withheld inngest_flip_read_token=withheld\n' > "$D/log-$(( i + 9000 )).txt"
done
run_relay --stage preflight
r=1; [[ "$RC" -eq 0 ]] && grep -qF -- '--workflow scheduled-terraform-drift.yml ' "$D/argv.log" && ! grep -qF -- '--workflow scheduled-inngest-health.yml' "$D/argv.log" \
  && ! grep -qE '^gh run view 6[01][0-9] ' "$D/argv.log" && r=0
check "$r" "g2.20 (PERF-1) twenty newer narrow-arm runs never crowd the evidence: only Tier-B workflows are listed, and an old attempt-1 pre-PR-1 run refuses nothing"

new_case g2-1-apply; make_clone; assert_fixture_dir "$D"
plan_only
r=1; [[ "$PLAN_RC" -eq 0 && -n "$DIG" ]] && r=0
check "$r" "g2.1 harness: the plan run passes and prints a digest"
push_variant no-broad
apply_now
r=1; refused_write d1_skip_count && r=0
check "$r" "g2.1 (row 1) main lost the broad skip between plan and --apply: the approved apply refuses, zero writes"

new_case g2-9-must-pass; push_variant reshaped; make_clone; assert_fixture_dir "$D"
for st in queued in_progress pending waiting requested; do
  printf '[{"headSha":"%s","databaseId":7100,"workflowName":"Scheduled Terraform drift"}]\n' "$PR1_SHA" > "$D/runs-$st.json"
done
plan_only
r=1; [[ "$PLAN_RC" -eq 0 && -n "$DIG" ]] && grep -qF 'SOLEUR_BOOTSTRAP_PLAN stage=relay-tierb-secret operations=1' "$D/out" && r=0
check "$r" "g2.9 (row 9, must-PASS) both skips with reordered whitespace and only post-PR-1 runs: a plan is printed"
apply_now
r=1; [[ "$RC" -eq 0 && "$(grep -c . "$D/writes.log")" -eq 1 ]] && [[ "$(cat "$D/store/DOPPLER_TOKEN_INNGEST_FLIP_READ")" == "$S_V1" ]] && r=0
check "$r" "g2.9b the approved apply writes exactly once and the Tier-B copy equals the output"

# =============================================================================
printf '\n[write stage]\n'
new_case w-happy; make_clone; assert_fixture_dir "$D"
plan_only
r=1; [[ "$PLAN_RC" -eq 0 ]] && has 'SOLEUR_BOOTSTRAP_PLAN_OP stage=relay-tierb-secret op=seed-tierb-key target=DOPPLER_TOKEN_INNGEST_FLIP_READ@soleur-infra-privileged/prd' \
  && has 'SOLEUR_BOOTSTRAP_IMPACT stage=relay-tierb-secret text=' && has 'SOLEUR_BOOTSTRAP_ROLLBACK stage=relay-tierb-secret text=' && no_writes && r=0
check "$r" "w.1 the plan names the seed op, impact and rollback, and writes nothing"
r=1; grep -qE "^  bash '?${SUT}'? --stage relay-tierb-secret --apply --plan-digest ${DIG}\$" "$D/out" && [[ "$DIG" =~ ^[0-9a-f]{64}$ ]] && r=0
check "$r" "w.2 the printed apply command is the post-merge runbook shape (bash <relay> --stage relay-tierb-secret --apply --plan-digest <digest>)"
r=1; grep -qF "\"event\":\"plan_value_hash\",\"plan_digest\":\"${DIG}\"," "$LEDGER" && r=0
check "$r" "w.3 the plan run recorded its value digest in the ledger, keyed by its plan digest"
RELAY_NONCE="" run_relay --stage relay-tierb-secret --apply --plan-digest "$DIG"
r=1; [[ "$RC" -eq 75 ]] && has 'SOLEUR_BOOTSTRAP_APPROVAL_REQUIRED stage=relay-tierb-secret' && no_writes && r=0
check "$r" "w.4 --apply without a receipt exits 75 with zero writes"
apply_now
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_BOOTSTRAP_STAGE_OK stage=relay-tierb-secret changed=1' && [[ "$(grep -c . "$D/writes.log")" -eq 1 ]] \
  && [[ "$(cat "$D/store/DOPPLER_TOKEN_INNGEST_FLIP_READ")" == "$S_V1" ]] && grep -qF '"event":"tierb_seeded"' "$LEDGER" && r=0
check "$r" "w.5 the approved apply seeds the key over stdin and records the done-marker after the listing shows it"
assert_fixture_dir "$SBX"
cp -a "$D" "$SBX/seeded-world"

new_case w-equal; make_clone; assert_fixture_dir "$D"
printf '%s' "$S_V1" > "$D/store/DOPPLER_TOKEN_INNGEST_FLIP_READ"
plan_only
r=1; [[ "$PLAN_RC" -eq 0 ]] && has 'operations=0' && has 'SOLEUR_BOOTSTRAP_STAGE_OK stage=relay-tierb-secret changed=0' && no_writes && r=0
check "$r" "w.6 (D12) present and equal: no operation, no approval, zero writes"

new_case w-unequal; make_clone; assert_fixture_dir "$D"
printf '%s' "$S_OTHER" > "$D/store/DOPPLER_TOKEN_INNGEST_FLIP_READ"
plan_only
r=1; has 'op=overwrite-tierb-key' && r=0
check "$r" "w.7 (D12) present and unequal: the plan names an overwrite"
apply_now
r=1; [[ "$RC" -eq 0 && "$(cat "$D/store/DOPPLER_TOKEN_INNGEST_FLIP_READ")" == "$S_V1" ]] && r=0
check "$r" "w.8 the approved overwrite leaves the Tier-B copy equal to the output"

new_case w-alias; make_clone; assert_fixture_dir "$D"
printf '%s' "$S_V1" > "$D/store/INNGEST_FLIPREAD_COPY"
plan_only
r=1; refused_write alias && has 'INNGEST_FLIPREAD_COPY' && r=0
check "$r" "w.9 (scenario 8, D11) a differently named key holding the value: refused naming it, zero writes"

new_case w-alias-nl; make_clone; assert_fixture_dir "$D"
printf '%s\n\n' "$S_V1" > "$D/store/SOME_OTHER_HOLDER"
plan_only
r=1; refused_write alias && has 'SOME_OTHER_HOLDER' && r=0
check "$r" "w.10 the value plus trailing newlines under another name is still an alias"

new_case w-alias-next; make_clone; assert_fixture_dir "$D"
printf '%s' "$S_V1" > "$D/store/DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT"
plan_only
r=1; refused_write alias && has 'DOPPLER_TOKEN_INNGEST_FLIP_READ_NEXT' && r=0
check "$r" "w.11 a _NEXT copy of the value is an alias (only the exact target key is excluded)"

new_case w-alias-at-apply; make_clone; assert_fixture_dir "$D"
plan_only
printf '%s' "$S_V1" > "$D/store/LATE_ALIAS"
apply_now
r=1; refused_write alias && has 'LATE_ALIAS' && r=0
check "$r" "w.12 an alias that appears between plan and apply is caught immediately before the set"

new_case w-value-changed; make_clone; assert_fixture_dir "$D"
plan_only
printf '%s' "$S_V2" > "$D/tf-output"
apply_now
r=1; refused_write value_changed && r=0
check "$r" "w.13 (D12/E2) the output changed between plan and apply: refused, zero writes"

# Inside the approved apply, read 1 is the plan's and read 2 is the value to write.
for want in output_unreadable tierb_unreadable; do
  new_case "w-late-$want"; make_clone; assert_fixture_dir "$D"
  plan_only
  : > "$D/tf-fail.2"; [[ "$want" == "output_unreadable" ]] || : > "$D/nolist"
  apply_now
  r=1; refused_write "$want" && has 'Nothing was written' && [[ "$(grep -c . "$D/tf-reads")" -eq 2 && "$(grep -c '^dp secrets --only-names' "$D/argv.log")" -eq 1 ]] && r=0
  check "$r" "w.20 the read of the value to write fails inside the approved apply: refused with ${want}, zero writes"
done

new_case w-record-missing; make_clone; assert_fixture_dir "$D"
plan_only
assert_fixture_dir "$LEDGER"
grep -v '"event":"plan_value_hash"' "$LEDGER" > "$D/ledger.tmp"; cp "$D/ledger.tmp" "$LEDGER"
apply_now
r=1; refused_write plan_record_missing && r=0
check "$r" "w.14 (E2) the plan's value record is missing: refused, zero writes"

new_case w-set-fail; make_clone; assert_fixture_dir "$D"
plan_only
: > "$D/setfail"
apply_now
r=1; [[ "$RC" -ne 0 ]] && verdict relay-tierb-secret set_failed && ! has 'SET-STDERR-CANARY' && ! grep -qF '"event":"tierb_seeded"' "$LEDGER" && r=0
check "$r" "w.15 (D3) a failed set maps to a named refusal and its stderr is never echoed"

new_case w-listing; make_clone; assert_fixture_dir "$D"
plan_only
: > "$D/nolist-after-set"
apply_now
r=1; [[ "$RC" -ne 0 ]] && verdict relay-tierb-secret listing_inconclusive && has "Re-run exactly: bash ${SUT} --stage relay-tierb-secret" && ! grep -qF '"event":"tierb_seeded"' "$LEDGER" && r=0
check "$r" "w.16 (D12) an INCONCLUSIVE listing after the write prints the exact re-run command and records no done-marker"

new_case w-nonconforming; make_clone; assert_fixture_dir "$D"
printf 'unrelated' > "$D/store/BAD-NAME.x"
plan_only
r=1; [[ "$PLAN_RC" -eq 0 ]] && has 'SOLEUR_RELAY_NOTICE nonconforming_key_names=BAD?NAME?x' && [[ -n "$DIG" ]] && r=0
check "$r" "w.17 (E1) a key name outside [A-Za-z0-9_] is printed sanitized as a notice and refuses nothing"

new_case w-empty; make_clone; assert_fixture_dir "$D"
: > "$D/tf-output"
plan_only
r=1; refused_write output_empty && r=0
check "$r" "w.18 (scenario 9) the write plan refuses an empty output"

# #14383: a relative invocation from the repo root. main() cd's into the infra root before
# dispatch_stage, so every stage-table read there must use the absolute $SCRIPT_REAL. The write-stage
# plan (no --apply, stubs only) reaches the class lookup and the impact/rollback reads. A read that
# fails aborts the plan (PLAN_RC, STAGE_FAILED); a read that returns other text is caught only by
# the ledger line, because the library re-reads the IMPACT/ROLLBACK lines it prints from the
# absolute path. Only the SUT path is relative: $D/out, $LEDGER and $INFRA are absolute.
new_case w-relative; make_clone; assert_fixture_dir "$D"
_cwd="$PWD"
cd "$D/clone" || exit 2
SUT="$SUT_REL" plan_only
cd "$_cwd" || exit 2
r=1
[[ "$PLAN_RC" -eq 0 ]] \
  && ! has 'SOLEUR_BOOTSTRAP_UNKNOWN_STAGE' && ! has 'SOLEUR_BOOTSTRAP_STAGE_FAILED' \
  && has 'SOLEUR_BOOTSTRAP_IMPACT stage=relay-tierb-secret text=Copies the inngest-ci-flip-read' \
  && has "SOLEUR_BOOTSTRAP_ROLLBACK stage=relay-tierb-secret text=Revert the pull request that opted inngest_host_replace in (#12158 PR 2), restore the secret's -target line in the same revert (Revert rule in infra-credential-tiers-8209.md)," \
  && [[ "$DIG" =~ ^[0-9a-f]{64}$ ]] \
  && [[ "$(grep -cF "\"event\":\"plan_value_hash\",\"plan_digest\":\"${DIG}\"," "$LEDGER")" -eq 1 ]] \
  && no_writes && r=0
check "$r" "w.19 (#14383) the write plan run by a relative path from the repo root dispatches, records the digest it prints, and writes nothing"

# #14383 (review TD-1): the unknown-stage branch's list read, by a relative path. st.5 never checks
# the list and runs by the absolute $SUT (where a BASH_SOURCE read still resolves after the cd), so
# only this row pins it.
new_case st-relative-unknown; make_clone; assert_fixture_dir "$D"
_cwd="$PWD"
cd "$D/clone" || exit 2
SUT="$SUT_REL" run_relay --stage all
cd "$_cwd" || exit 2
r=1
[[ "$RC" -eq 64 ]] && has 'SOLEUR_BOOTSTRAP_UNKNOWN_STAGE stage=all' \
  && [[ "$(sed -n 's/^SOLEUR_BOOTSTRAP_STAGE_DECL stage=\([^ ]*\) class=\([^ ]*\)$/\1:\2/p' "$D/out" | paste -sd, -)" == "preflight:read,relay-tierb-secret:write,verify:read" ]] \
  && [[ ! -s "$D/argv.log" ]] && r=0
check "$r" "st.5r (#14383) an undeclared stage run by a relative path exits 64 and lists all three stages"

# awk_failing_on <needle>: this case's PATH puts an awk first that drains its stdin and exits 2 when
# its program holds <needle>, and execs the real awk otherwise (a parser failure at one named call
# site; CQF-3).
REAL_AWK="$(command -v awk)" || { printf '[FATAL] awk is required\n' >&2; exit 2; }
awk_failing_on() {
  assert_fixture_dir "$D"; assert_fixture_dir "$SBX"
  mkdir -p "$D/bin" && cp "$SBX/bin/doppler" "$SBX/bin/gh" "$SBX/bin/terraform" "$D/bin/" || exit 2
  printf '#!/usr/bin/env bash\nfor a in "$@"; do case "$a" in *%q*) cat >/dev/null; exit 2 ;; esac; done\nexec %q "$@"\n' "$1" "$REAL_AWK" > "$D/bin/awk" || exit 2
  chmod +x "$D/bin/awk"; BIN="$D/bin"
}

# =============================================================================
printf '\n[verify]\n'
seeded_case() { # <name>: a world in which the approved apply already seeded the key
  CASE_N=$((CASE_N + 1))
  D="$SBX/runs/${CASE_N}-$1"
  assert_fixture_dir "$D"
  cp -a "$SBX/seeded-world" "$D" || exit 2
  # cp -a keeps absolute paths of the source world in git remotes; re-point them.
  git -C "$D/seed" remote set-url origin "$D/origin.git"
  git -C "$D/clone" remote set-url origin "$D/origin.git"
  : > "$D/argv.log"; : > "$D/refused.log"; : > "$D/writes.log"; : > "$D/out"
  INFRA="$(cd "$D/clone/apps/web-platform/infra" && pwd -P)"
  SUT="$D/clone/$SUT_REL"
  LEDGER="$D/clone/apps/web-platform/infra/scripts/bootstrap-runs.jsonl"
  BIN="$SBX/bin"; EXTRA_ENV=()
}
# add_post_seed_run <run-id> <head> <attempt> <state|none> [exporting-list] [startedAt] [updatedAt] [createdAt]
add_post_seed_run() {
  assert_fixture_dir "$D"
  local s="${6:-2099-01-01T00:00:00Z}"
  "$REAL_JQ" -cS --argjson id "$1" --arg h "$2" --argjson a "$3" --arg s "$s" --arg u "${7:-2099-01-01T00:09:00Z}" --arg c "${8:-$s}" \
    '[{attempt: $a, createdAt: $c, databaseId: $id, headSha: $h, startedAt: $s, updatedAt: $u, workflowName: "Scheduled Terraform drift"}] + .' \
    "$D/runs-completed-scheduled-terraform-drift.yml.json" > "$D/runs.tmp" && mv "$D/runs.tmp" "$D/runs-completed-scheduled-terraform-drift.yml.json"
  printf '{"jobs":[{"databaseId":%s,"steps":[{"name":"Load infra credentials (tiered)"}]}]}\n' "$(( $1 + 9000 ))" > "$D/jobs-$1.json"
  write_log "$(( $1 + 9000 ))" "$4" "${5:-}"
}

seeded_case v-pending; assert_fixture_dir "$D"
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY tierb_copy=equal' && has 'SOLEUR_RELAY_VERIFY evidence=pending' && verdict verify evidence_pending \
  && has 'gh workflow run scheduled-terraform-drift.yml --repo jikig-ai/soleur --ref main' && r=0
check "$r" "v.1 (AN-1, AN-3) seeded, no Tier-B run since: equal and pending, which exits non-zero with its own verdict and names the dispatch command"

seeded_case v-confirmed; assert_fixture_dir "$D"
add_post_seed_run 502 "$PR1_SHA" 1 withheld DOPPLER_TOKEN_SYNTH_OTHER
run_relay --stage verify
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_RELAY_VERIFY tierb_copy=equal' && has 'SOLEUR_RELAY_VERIFY evidence=confirmed' && ! has 'SOLEUR_RELAY_VERDICT' \
  && ! grep -qF -- '--workflow scheduled-inngest-health.yml' "$D/argv.log" && r=0
check "$r" "v.2 (D2) a post-seed run on a PR 1 head logged withheld and an exporting notice without the stem: confirmed (rc 0, no verdict line, narrow arm not listed)"

# relay_remedy: the output says what is broken now (the host replace) and the exact command that repairs it.
relay_remedy() { has 'host replace is blocked' && has "bash ${SUT} --stage relay-tierb-secret"; }

seeded_case v-delivered-newest; assert_fixture_dir "$D"
add_post_seed_run 521 "$PR1_SHA" 1 withheld "" "2099-01-01T00:00:00Z" "2099-01-01T00:09:00Z"
add_post_seed_run 522 "$PR1_SHA" 1 delivered "" "2099-01-02T00:00:00Z" "2099-01-02T00:09:00Z"
run_relay --stage verify
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_RELAY_VERIFY evidence=confirmed' && has 'SOLEUR_RELAY_VERIFY run=521 ' && r=0
check "$r" "v.2b (PERF-3) the newest run delivered the key to the opted-in job, an older one withheld it: confirmed from the older run"

# `delivered` alone is not proof that the other jobs withhold the key: it must never read as confirmed.
seeded_case v-delivered-only; assert_fixture_dir "$D"
add_post_seed_run 523 "$PR1_SHA" 1 delivered "" "2099-01-02T00:00:00Z" "2099-01-02T00:09:00Z"
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY tierb_copy=equal' && ! has 'evidence=confirmed' && r=0
check "$r" "v.2c (TDR-2) the only post-seed run delivered the key: not confirmed, rc 1"

seeded_case v-unequal; assert_fixture_dir "$D"
printf '%s' "$S_OTHER" > "$D/store/DOPPLER_TOKEN_INNGEST_FLIP_READ"
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY tierb_copy=unequal' && relay_remedy && r=0
check "$r" "v.3 (AN-3, AN-4) a stale Tier-B copy reads unequal and fails, says the host replace is blocked and names the exact relay command"

# No row covered an absent copy after the seed (deleted by hand, or the wrong config read).
seeded_case v-copy-absent; assert_fixture_dir "$D"
rm -f "$D/store/DOPPLER_TOKEN_INNGEST_FLIP_READ"
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY tierb_copy=absent' && relay_remedy && r=0
check "$r" "v.3b (AN-3, AN-4) the key gone after the seed: tierb_copy=absent fails, says the host replace is blocked and names the exact relay command"

seeded_case v-rerun-old; assert_fixture_dir "$D"
add_post_seed_run 503 "$PRE_SHA" 2 withheld
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY evidence=key_removal' && has 'doppler secrets delete DOPPLER_TOKEN_INNGEST_FLIP_READ' \
  && has "SOLEUR_RELAY_VERIFY run=503 workflow=scheduled-terraform-drift.yml attempt=2 head=${PRE_SHA:0:10} head_predates_pr1=yes" && relay_remedy && r=0
check "$r" "v.4 (D2, AN-4) a post-seed re-run (attempt 2) on a pre-PR-1 head prints the key-removal sentence, and that the host replace is blocked until the named relay command seeds again"

seeded_case v-exported; assert_fixture_dir "$D"
add_post_seed_run 504 "$PR1_SHA" 1 withheld "DOPPLER_TOKEN_SYNTH_OTHER,DOPPLER_TOKEN_INNGEST_FLIP_READ"
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY evidence=key_removal' && r=0
check "$r" "v.5 (D2) a post-seed exporting notice naming the stem is a confirmed negative: key-removal"

seeded_case v-old-loader; assert_fixture_dir "$D"
add_post_seed_run 505 "$PR1_SHA" 1 none
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY evidence=key_removal' && r=0
check "$r" "v.6 (D2) a post-seed tier_b notice without the state field (an old loader ran): key-removal"

seeded_case v-inconclusive; assert_fixture_dir "$D"
add_post_seed_run 506 "$PR1_SHA" 1 withheld
printf 'drift\tLoad infra credentials (tiered)\t2099-01-01T00:00:05.0000000Z nothing rendered\n' > "$D/log-9506.txt"
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY evidence=inconclusive' && ! has 'evidence=confirmed' && r=0
check "$r" "v.7 (D2) a post-seed log without the rendered tier_b line is INCONCLUSIVE, never confirmed"

seeded_case v-no-hex; assert_fixture_dir "$D"
add_post_seed_run 507 "$PR1_SHA" 1 withheld
run_relay --stage verify
r=1; [[ "$RC" -eq 0 ]] && ! grep -qE '[0-9a-f]{12}' "$D/out" && r=0
check "$r" "v.8 (R8) verify prints no digest at all (no 12+ hex run)"

seeded_case v-loader-absent; assert_fixture_dir "$D"
add_post_seed_run 508 "$PR1_SHA" 1 absent
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY tierb_copy=equal' && has 'SOLEUR_RELAY_VERIFY evidence=loader_absent' && verdict verify evidence_loader_absent \
  && relay_remedy && ! has 'PR 2' && has 'DOPPLER_TOKEN_INFRA_PRIVILEGED reads another config' && r=0
check "$r" "v.9 (OBS-1) a post-seed run reporting absent is loader_absent: Tier B does not hold the key where the loader reads, named with its causes"

# drop_seed_record: verify from a checkout whose ledger holds no tierb_seeded line (DI-1).
drop_seed_record() {
  assert_fixture_dir "$D"; assert_fixture_dir "$LEDGER"
  grep -v '"event":"tierb_seeded"' "$LEDGER" > "$D/ledger.tmp"; cp "$D/ledger.tmp" "$LEDGER"
  grep -qF '"event":"tierb_seeded"' "$LEDGER" && { printf '[FATAL] the seed record survived\n' >&2; exit 2; }
  return 0
}
seeded_case v-undated-confirmed; assert_fixture_dir "$D"; drop_seed_record
add_post_seed_run 509 "$PR1_SHA" 1 withheld
run_relay --stage verify
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_RELAY_VERIFY evidence=confirmed' && has 'counts as post-seed' && r=0
check "$r" "v.10 (DI-1) no seed record in this checkout: a run since PR 1 that reported withheld still confirms (never a permanent inconclusive)"

seeded_case v-undated-exposure; assert_fixture_dir "$D"; drop_seed_record
add_post_seed_run 510 "$PRE_SHA" 2 none "DOPPLER_TOKEN_SYNTH_OTHER,DOPPLER_TOKEN_INNGEST_FLIP_READ"
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY evidence=key_removal' && verdict verify evidence_key_removal && has 'run=510' && has 'head_predates_pr1=yes' && r=0
check "$r" "v.11 (DI-1, DI-8) no seed record: the exposure scan still runs over every run since PR 1 and names a pre-PR-1 re-run whose own probe notice names the key"

seeded_case v-undated-absent; assert_fixture_dir "$D"; drop_seed_record
add_post_seed_run 511 "$PR1_SHA" 1 absent
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY evidence=absent_undated' && verdict verify evidence_absent_undated && has 'gh workflow run scheduled-terraform-drift.yml' && has 'host replace is blocked' && r=0
check "$r" "v.12 no seed record and the newest run reported absent: absent_undated, naming the fresh-run step"

seeded_case v-rerun-updated; assert_fixture_dir "$D"
add_post_seed_run 512 "$PRE_SHA" 2 withheld "" "$T_PRE" "2099-01-01T00:09:00Z"
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY evidence=key_removal' && has 'run=512' && r=0
check "$r" "v.13 (SEC-1) a re-run whose original start predates the seed but whose attempt 2 updated after it: key_removal"

seeded_case v-gh-fail; assert_fixture_dir "$D"
: > "$D/gh-fail-completed"
run_relay --stage verify
r=1; refused_read verify d1_gh_failed && has 'gh auth status' && ! grep -q '^dp ' "$D/argv.log" && r=0
check "$r" "v.14 (CQ-1) a gh failure listing the finished runs prints its verdict and fix, before any Doppler call"

seeded_case v-copy-only; assert_fixture_dir "$D"
add_post_seed_run 513 "$PR1_SHA" 1 withheld_copy DOPPLER_TOKEN_SYNTH_OTHER
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY evidence=copy_only' && verdict verify evidence_copy_only \
  && has 'Tier B holds only a non-canonical copy' && relay_remedy && ! has 'PR 2' && ! has 'evidence=confirmed' && r=0
check "$r" "v.15 (OBS-5, DI-7, SEC-8) a post-seed run reporting withheld_copy (only a non-canonical stem copy holds a value): copy_only, rc 1, never confirmed"

seeded_case v-in-flight; assert_fixture_dir "$D"
add_post_seed_run 514 "$PR1_SHA" 1 withheld
printf '[{"headSha":"%s","databaseId":7300,"workflowName":"Scheduled Terraform drift"}]\n' "$PRE_SHA" > "$D/runs-in_progress.json"
run_relay --stage verify
r=1; refused_read verify d1_pre_pr1_run && has 'run=7300 workflow="Scheduled Terraform drift"' && has 'gh run cancel 7300' && has 'reports key_removal' \
  && ! has 'evidence=confirmed' && ! grep -q '^dp ' "$D/argv.log" && r=0
check "$r" "v.16 (SEC-7) a pre-PR-1 run (or re-run) still in progress, with a newer withheld run finished: verify refuses naming it, never confirmed, before any Doppler call"

seeded_case v-undated-late-start; assert_fixture_dir "$D"; drop_seed_record
add_post_seed_run 515 "$PRE_SHA" 1 none DOPPLER_TOKEN_SYNTH_OTHER "2099-01-01T00:00:00Z" "2099-01-01T00:09:00Z"
add_post_seed_run 516 "$PR1_SHA" 1 withheld "" "2099-01-02T00:00:00Z" "2099-01-02T00:09:00Z"
run_relay --stage verify
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_RELAY_VERIFY evidence=confirmed' && ! has 'key_removal' && grep -qE '^gh run view 515 ' "$D/argv.log" && r=0
check "$r" "v.17 (DI-8, CQF-1) no seed record: an attempt-1 pre-PR-1 late start whose own probe notice does not name the key exported nothing, so a newer withheld run confirms"

seeded_case v-undated-undecidable; assert_fixture_dir "$D"; drop_seed_record
add_post_seed_run 517 "$PRE_SHA" 1 none "" "2099-01-01T00:00:00Z" "2099-01-01T00:09:00Z"
printf 'drift\tLoad infra credentials (tiered)\t2099-01-01T00:00:05.0000000Z nothing rendered\n' > "$D/log-9517.txt"
add_post_seed_run 518 "$PR1_SHA" 1 withheld "" "2099-01-02T00:00:00Z" "2099-01-02T00:09:00Z"
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY evidence=possible_exposure_undated' && verdict verify evidence_possible_exposure_undated \
  && has 'run=517' && has 'tierb_seeded line' && has 'If it finished before the seed, nothing was exposed' && ! has 'evidence=confirmed' && r=0
check "$r" "v.18 (DI-8) no seed record and a pre-PR-1 run whose log shows no tier_b notice: possible_exposure_undated naming how to decide, never confirmed"

seeded_case v-dated-late-start; assert_fixture_dir "$D"
add_post_seed_run 519 "$PRE_SHA" 1 none DOPPLER_TOKEN_SYNTH_OTHER
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY evidence=key_removal' && has 'run=519' && has 'head_predates_pr1=yes' && r=0
check "$r" "v.19 (DI-8, must-stay-closed) with a seed record, a post-seed run on a pre-PR-1 head is key_removal whatever its log says"

# verify's own state read: the same checks and the same two verdicts as the other stages.
seeded_case v-uninit; assert_fixture_dir "$D"
rm -f "$INFRA/.terraform/terraform.tfstate"
run_relay --stage verify
r=1; refused_read verify root_uninitialised && has 'terraform init -input=false -lockfile=readonly -reconfigure' && ! grep -qE '^dp (run|secrets)' "$D/argv.log" && r=0
check "$r" "v.20 verify on an uninitialised root refuses root_uninitialised before the state read, and the printed init holds -reconfigure"

seeded_case v-tiera; assert_fixture_dir "$D"; tiera_only
run_relay --stage verify
r=1; refused_read verify tierb_unreadable && login_refusal && ! has 'tierb_copy=' && no_writes && r=0
check "$r" "v.21 only the Tier-A read works: verify refuses tierb_unreadable, names the login and the network, and never asks Tier A"

seeded_case v-unreadable; assert_fixture_dir "$D"
rm -f "$D/tf-output"
run_relay --stage verify
r=1; refused_read verify output_unreadable && output_refusal && ! has 'tierb_copy=' && r=0
check "$r" "v.22 the login works and the output read fails: verify refuses output_unreadable"

seeded_case v-calls; assert_fixture_dir "$D"
run_relay --stage verify; got="$(dp_calls)"
r=1; has 'SOLEUR_RELAY_VERIFY tierb_copy=equal' && [[ "$got" == "api-host,verify-tls,state,download" ]] && r=0
check "$r" "v.23 a state read that works adds no Doppler call to verify (got ${got})"

seeded_case v-parse-post; assert_fixture_dir "$D"
add_post_seed_run 520 "$PR1_SHA" 1 withheld
awk_failing_on '$3 > b || ('
run_relay --stage verify
r=1; refused_read verify d1_parse_failed && ! has 'evidence=' && ! grep -q '^dp ' "$D/argv.log" && r=0
check "$r" "c.5 (CQF-3) verify's post-seed filter failing (awk) is a named refusal, never pending, before any Doppler call"

printf '\n[the re-run window, stdin and parser failures]\n'
new_case g2-window-in; make_clone; assert_fixture_dir "$D"
"$REAL_JQ" -cS --arg h "$PRE_SHA" --arg c "$T_IN29" '. + [{attempt: 2, createdAt: $c, databaseId: 481, headSha: $h, startedAt: "2099-01-01T00:00:00Z", updatedAt: "2099-01-01T00:09:00Z", workflowName: "Scheduled Terraform drift"}]' "$D/runs-completed-scheduled-terraform-drift.yml.json" > "$D/runs.tmp" && mv "$D/runs.tmp" "$D/runs-completed-scheduled-terraform-drift.yml.json"
run_relay --stage preflight
r=1; refused_read preflight d1_pre_pr1_rerun && has 'run=481 ' && r=0
check "$r" "g2.21 (TD-F3) a pre-PR-1 run created 29 days ago and re-run after PR 1 lies inside the --created window: found and refused"

new_case g2-window-out; make_clone; assert_fixture_dir "$D"
"$REAL_JQ" -cS --arg h "$PRE_SHA" --arg c "$T_OUT40" '. + [{attempt: 2, createdAt: $c, databaseId: 482, headSha: $h, startedAt: "2099-01-01T00:00:00Z", updatedAt: "2099-01-01T00:09:00Z", workflowName: "Scheduled Terraform drift"}]' "$D/runs-completed-scheduled-terraform-drift.yml.json" > "$D/runs.tmp" && mv "$D/runs.tmp" "$D/runs-completed-scheduled-terraform-drift.yml.json"
s1="$(ago 31 | cut -c1-10)"
run_relay --stage preflight
s2="$(ago 31 | cut -c1-10)"
r=1; [[ "$RC" -eq 0 ]] && ! has 'run=482' && grep -qE -- "--created >=(${s1}|${s2}) " "$D/argv.log" && r=0
check "$r" "g2.22 (TD-F3) a run created 40 days ago lies outside the window (GitHub cannot re-run it): not listed, and the window starts about 31 days back"

new_case g2-stdin; assert_fixture_dir "$D"
printf '%s' "${WF_DRIFT/Scheduled Terraform drift/Apply infra}" > "$D/seed/.github/workflows/apply-infra.yml"
git -C "$D/seed" add -A && git -C "$D/seed" commit -q -m "a second Tier-B workflow" && git -C "$D/seed" push -q origin main || exit 2
make_clone
"$REAL_JQ" -cS --arg h "$PRE_SHA" --arg c "$T_PRE" '. + [{attempt: 2, createdAt: $c, databaseId: 484, headSha: $h, startedAt: "2099-01-01T00:00:00Z", updatedAt: "2099-01-01T00:09:00Z", workflowName: "Scheduled Terraform drift"}]' "$D/runs-completed-scheduled-terraform-drift.yml.json" > "$D/runs.tmp" && mv "$D/runs.tmp" "$D/runs-completed-scheduled-terraform-drift.yml.json"
: > "$D/gh-eats-stdin"
run_relay --stage preflight </dev/null
r=1; refused_read preflight d1_pre_pr1_rerun && has 'run=484 ' && grep -qF -- '--workflow apply-infra.yml ' "$D/argv.log" && grep -qF -- '--workflow scheduled-terraform-drift.yml ' "$D/argv.log" && r=0
check "$r" "g2.23 (stdin) a gh that drains stdin inside the per-workflow loop still lets the second workflow be listed: its pre-PR-1 re-run is refused"

new_case c-in-flight-shape; make_clone; assert_fixture_dir "$D"
printf '[{"headSha":{"x":1},"databaseId":7400,"workflowName":"CI"},{"headSha":"%s","databaseId":7401,"workflowName":"CI"}]\n' "$PRE_SHA" > "$D/runs-queued.json"
run_relay --stage preflight
r=1; refused_read preflight d1_parse_failed && has 'd1_in_flight could not parse the queued run list' && r=0
check "$r" "c.1 (CQF-3) an in-flight list whose rows jq cannot format (a pre-PR-1 run behind it) is a named refusal, never 'nothing in flight'"

new_case c-completed-shape; make_clone; assert_fixture_dir "$D"
"$REAL_JQ" -cS --arg c "$T_PRE" '. + [{attempt: 2, createdAt: $c, databaseId: 485, headSha: {x: 1}, startedAt: "2099-01-01T00:00:00Z", updatedAt: "2099-01-01T00:09:00Z", workflowName: "Scheduled Terraform drift"}]' "$D/runs-completed-scheduled-terraform-drift.yml.json" > "$D/runs.tmp" && mv "$D/runs.tmp" "$D/runs-completed-scheduled-terraform-drift.yml.json"
run_relay --stage preflight
r=1; refused_read preflight d1_parse_failed && has 'tierb_completed_runs could not parse' && r=0
check "$r" "c.2 (CQF-3) a finished-run list whose last row jq cannot format is a named refusal, never the partial list"

new_case c-reruns-awk; make_clone; assert_fixture_dir "$D"
awk_failing_on '$4 > 1 && ('
run_relay --stage preflight
r=1; refused_read preflight d1_parse_failed && has 'd1_reruns could not parse' && r=0
check "$r" "c.3 (CQF-3) the re-run filter failing (awk) is a named refusal, never 'no re-runs'"

new_case c-population-awk; make_clone; assert_fixture_dir "$D"
awk_failing_on 'function flush()'
run_relay --stage preflight
r=1; refused_read preflight d1_parse_failed && has 'loader_population could not parse' && r=0
check "$r" "c.4 (CQF-3) the loader-step parser failing (awk) is a named refusal, not a dropped workflow"

# =============================================================================
printf '\n[no value or digest leaked; no unmodelled call]\n'
# windows <string>: every 12-character window of the string, one per line.
windows() { local s="$1" i; for (( i = 0; i + 12 <= ${#s}; i++ )); do printf '%s\n' "${s:i:12}"; done; }
PAT="$SBX/leak-patterns.txt"
assert_fixture_dir "$PAT"
: > "$PAT"
for v in "$S_V1" "$S_V2" "$S_OTHER" synth-tierb-state-key synth-tiera-state-key; do
  {
    windows "$v"
    windows "$(printf '%s' "$v" | sha256sum | cut -d' ' -f1)"
    windows "$(printf '%s' "$v" | sha1sum | cut -d' ' -f1)"
    windows "$(printf '%s' "$v" | md5sum | cut -d' ' -f1)"
  } >> "$PAT"
done
scan_leaks() { # <base>: dirs whose out*/argv.log holds a window
  local base="$1" d out=""
  for d in "$base"/*/; do
    if grep -qF -f "$PAT" "$d"out* "$d/argv.log" 2>/dev/null; then out+=" ${d%/}"; fi
  done
  printf '%s' "$out"
}
# scan_hex <base> <sandbox path>: dirs whose output has a 12+ hex run outside the library's digest
# fields. The sandbox path is removed too, as a literal: TMPDIR can hold a long hex run of its own.
scan_hex() {
  local base="$1" sandbox="$2" d out="" stripped
  for d in "$base"/*/; do
    stripped="$(sed -E 's/(approval_digest=|digest=|--plan-digest )[0-9a-f]+//g' "$d"out* 2>/dev/null)" || stripped=""
    stripped="${stripped//"$sandbox"/}"
    if grep -qE '[0-9a-f]{12}' <<<"$stripped"; then out+=" ${d%/}"; fi
  done
  printf '%s' "$out"
}
scan_refused() {
  local base="$1" d out=""
  for d in "$base"/*/; do [[ -s "$d/refused.log" ]] && out+=" ${d%/}"; done
  printf '%s' "$out"
}

assert_fixture_dir "$SBX"
mkdir -p "$SBX/ctl/leak" "$SBX/ctl/hex" "$SBX/ctl/refused"
printf 'leaked %s\n' "$(printf '%s' "$S_V1" | sha256sum | cut -c5-20)" > "$SBX/ctl/leak/out"; : > "$SBX/ctl/leak/argv.log"
printf 'stray 0123456789abcdef0123\n' > "$SBX/ctl/hex/out"
rc=0; env STUB_DIR="$SBX/ctl/refused" "$SBX/bin/terraform" output -json >/dev/null 2>&1 || rc=$?
D=""
r=1; [[ "$rc" -eq 64 && -n "$(scan_leaks "$SBX/ctl")" && -n "$(scan_hex "$SBX/ctl" "$SBX")" && -n "$(scan_refused "$SBX/ctl")" ]] && r=0
check "$r" "lk.0 positive controls: a planted digest window, a stray hex run and a terraform output -json call are each caught"

# The path has a `*`, so a scan that removed it as a pattern would also remove the hex run between two copies.
hexpath='/synth*/0123456789abcdef/relay'
assert_fixture_dir "$SBX"
mkdir -p "$SBX/ctl-path/only" "$SBX/ctl-path/stray"
printf 'cd %s/clone\n' "$hexpath" > "$SBX/ctl-path/only/out"
printf 'cd %s/clone fedcba9876543210 %s/clone\n' "$hexpath" "$hexpath" > "$SBX/ctl-path/stray/out"
got="$(scan_hex "$SBX/ctl-path" "$hexpath")"
r=1; [[ "$got" == " $SBX/ctl-path/stray" ]] && r=0
check "$r" "lk.0b control: a sandbox path with 16 hex characters is not flagged, and a stray hex run beside the same path is (flagged:${got})"

# Each scan below passes when it finds nothing, so first: every case left a folder, its three files can be read, and outputs
# and argument logs hold text.
n=0 outs=0 argvs=0 unread=""
for d in "$SBX"/runs/*/; do
  n=$((n + 1))
  [[ -r "${d}out" && -r "${d}argv.log" && -r "${d}refused.log" ]] || unread+=" ${d%/}"
  [[ ! -s "${d}out" ]] || outs=$((outs + 1))
  [[ ! -s "${d}argv.log" ]] || argvs=$((argvs + 1))
done
r=1; [[ "$n" -eq "$CASE_N" && "$outs" -gt 0 && "$argvs" -gt 0 && -z "$unread" ]] && r=0
check "$r" "lk.0c the scans have something to read: ${n} folders for ${CASE_N} cases, ${outs} outputs and ${argvs} argument logs with text${unread:+ (unreadable:$unread)}"

leaks="$(scan_leaks "$SBX/runs")"
r=1; [[ -z "$leaks" ]] && r=0
check "$r" "lk.1 no 12-character window of a value or of its sha256/sha1/md5 in any output or argv log${leaks:+ (leaked:$leaks)}"

hexes="$(scan_hex "$SBX/runs" "$SBX")"
r=1; [[ -z "$hexes" ]] && r=0
check "$r" "lk.2 every 12+ hex run in any output sits in a digest=, approval_digest= or --plan-digest field${hexes:+ (stray:$hexes)}"

refused="$(scan_refused "$SBX/runs")"
r=1; [[ -z "$refused" ]] && r=0
check "$r" "lk.3 zero unmodelled stub calls across all runs (no -json, no TF_LOG reaching terraform)${refused:+ (refused:$refused)}"

printf '\nrelay-inngest-flip-read-token: %d passed, %d failed\n' "$PASS" "$FAIL"
# Measured: 129 cases (#14331 PR B added pf.7b, lk.0b and lk.0c; before it, #14331 added pf.8b, pf.9b, pf.10c, pf.15, pf.16, pf.17, pf.17b, w.20 twice and v.20 to v.23
# to the 113 of #12158 PR 2). Exact, no slack: a vanished row reds the floor. Raise it in the same edit that adds a row.
MIN_CASES=129
if [[ "$((PASS + FAIL))" -lt "$MIN_CASES" ]]; then
  printf '[VACUITY] only %d cases ran, floor %d\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
