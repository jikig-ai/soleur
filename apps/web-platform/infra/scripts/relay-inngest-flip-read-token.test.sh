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
# doppler `run` stub injects TF_LOG and TF_CLI_ARGS_output into its child exactly as a Doppler
# config could, and the terraform stub refuses `output` while either is set, so the SUT's
# `env -u` after `doppler run` is exercised on every output read.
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

# Instrument self-test (ADR-193)
_p=$PASS; _f=$FAIL; ok "instrument probe" >/dev/null; no "instrument probe" >/dev/null
if [[ "$PASS" -ne $((_p + 1)) || "$FAIL" -ne $((_f + 1)) ]]; then
  printf '[FATAL] instrument self-test failed\n' >&2
  exit 2
fi
PASS=$_p; FAIL=$_f

# Synthesized token-shaped values (never real; built at run time so no literal token sits in git).
rand_hex() { od -An -N24 -tx1 /dev/urandom | tr -d ' \n'; }
S_V1="dp.st.prd.SYNTHa$(rand_hex)"
S_V2="dp.st.prd.SYNTHb$(rand_hex)"
S_OTHER="dp.st.prd.SYNTHc$(rand_hex)"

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
printf 'dp %s\n' "$*" >> "$D/argv.log"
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
    soleur/prd_terraform)
      [[ ! -f "$D/tiera-deny" ]] || exit 1
      printf '{"AWS_ACCESS_KEY_ID":{}}\n'; exit 0 ;;
    soleur-infra-privileged/prd)
      [[ ! -f "$D/nolist" ]] || exit 1
      if [[ -f "$D/nolist-after-set" && -s "$D/writes.log" ]]; then exit 1; fi
      ( shopt -s nullglob; for f in "$D/store/"*; do printf '%s\n' "${f##*/}"; done ) | "$JQ" -Rn '[inputs | {(.): {}}] | add // {}'
      exit 0 ;;
  esac
  no "$@"
fi
if [[ "$*" == "secrets download --no-file --format json -p soleur-infra-privileged -c prd" ]]; then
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
  [[ "$*" == "run --no-fallback -p soleur -c prd_terraform -- env -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH -u TF_CLI_ARGS -u TF_CLI_ARGS_output terraform output -no-color -raw inngest_flip_read_token" ]] || no "$@"
  [[ ! -f "$D/run-deny" ]] || exit 1
  shift 7
  # A Doppler config can carry these; doppler run would inject them into the child.
  export TF_LOG=TRACE TF_CLI_ARGS_output=-json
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
  printf 'Terraform v%s\non linux_amd64\n' "$(cat "$D/tf-version" 2>/dev/null || printf '1.10.5')"
  exit 0
fi
if [[ "$*" == "output -no-color -raw inngest_flip_read_token" ]]; then
  for e in TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_LOG_PATH TF_CLI_ARGS TF_CLI_ARGS_output; do
    [[ -z "$(printenv "$e")" ]] || no "output with $e set"
  done
  [[ -f "$D/tf-output" ]] || exit 1
  cat "$D/tf-output"
  exit 0
fi
no "$@"
STUB

assert_fixture_dir "$SBX"
cat > "$SBX/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}"
no() { printf 'gh-refused %s\n' "$*" >> "$D/refused.log"; exit 64; }
printf 'gh %s\n' "$*" >> "$D/argv.log"
if [[ $# -eq 12 && "$1 $2 $3 $4 $5 $6 $7 $9 ${10} ${11}" == "run list --repo jikig-ai/soleur --branch main --status -L 100 --json" ]]; then
  case "$8/${12}" in
    queued/headSha,databaseId,workflowName|in_progress/headSha,databaseId,workflowName|pending/headSha,databaseId,workflowName|waiting/headSha,databaseId,workflowName|requested/headSha,databaseId,workflowName|completed/databaseId,headSha,startedAt,attempt,workflowName)
      [[ ! -f "$D/gh-fail-$8" ]] || exit 1
      if [[ -f "$D/runs-$8.json" ]]; then cat "$D/runs-$8.json"; else printf '[]\n'; fi
      exit 0 ;;
  esac
  no "$@"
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
            keys[] | select(ascii_upcase != \$dtf)" 2>/dev/null | paste -sd, -
        }
        for k in $broad_keys; do
          [[ "${k^^}" == "$DTF_NAME" ]] && continue
        done
        for k in $narrow_keys; do
          [[ "${k^^}" == "$DTF_NAME" ]] && continue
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
        done
        for k in $narrow_keys; do
          [[ "${k^^}" == "$DTF_NAME" ]] && continue
          [[ "${k^^}" == *"$IFR_STEM"* ]] && continue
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
  printf '[{"databaseId":501,"headSha":"%s","startedAt":"2026-01-01T00:00:00Z","attempt":1,"workflowName":"Scheduled Terraform drift"}]\n' "$PR1_SHA" > "$D/runs-completed.json"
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

new_case pf-uninit; make_clone; assert_fixture_dir "$D"
rm -f "$INFRA/.terraform/terraform.tfstate"
run_relay --stage preflight
r=1; refused_read preflight root_uninitialised && has 'terraform init' && ! grep -q '^dp run' "$D/argv.log" && r=0
check "$r" "pf.8 an uninitialised root is a named verdict with the init command, before the output read"

new_case pf-tiera; make_clone; assert_fixture_dir "$D"
: > "$D/tiera-deny"
run_relay --stage preflight
r=1; refused_read preflight prd_terraform_unreadable && ! grep -q '^dp run' "$D/argv.log" && r=0
check "$r" "pf.9 a Doppler identity that cannot read soleur/prd_terraform is a named verdict"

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
  r=1; refused_write d1_pre_pr1_run && names_next && r=0
  check "$r" "g2.5 (row 5) a ${st} run of a second workflow on a pre-PR-1 head: refused"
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
r=1; refused_write d1_unknown_head && r=0
check "$r" "g2.11 a queued run on a commit the clone does not hold is INCONCLUSIVE"

new_case g2-old-loader; make_clone; assert_fixture_dir "$D"
write_log 9001 none
plan_only
r=1; refused_write d1_old_loader && r=0
check "$r" "g2.12 the newest finished Tier-B run logged no inngest_flip_read_token field: refused"

new_case g2-no-finished; make_clone; assert_fixture_dir "$D"
printf '[]\n' > "$D/runs-completed.json"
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
add_post_seed_run() { # <run-id> <head> <attempt> <state|none> [exporting-list]
  assert_fixture_dir "$D"
  "$REAL_JQ" -c --argjson id "$1" --arg h "$2" --argjson a "$3" \
    '[{databaseId: $id, headSha: $h, startedAt: "2099-01-01T00:00:00Z", attempt: $a, workflowName: "Scheduled Terraform drift"}] + .' \
    "$D/runs-completed.json" > "$D/runs.tmp" && mv "$D/runs.tmp" "$D/runs-completed.json"
  printf '{"jobs":[{"databaseId":%s,"steps":[{"name":"Load infra credentials (tiered)"}]}]}\n' "$(( $1 + 9000 ))" > "$D/jobs-$1.json"
  write_log "$(( $1 + 9000 ))" "$4" "${5:-}"
}

seeded_case v-pending; assert_fixture_dir "$D"
run_relay --stage verify
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_RELAY_VERIFY tierb_copy=equal' && has 'SOLEUR_RELAY_VERIFY evidence=pending' && r=0
check "$r" "v.1 seeded, no Tier-B run since: equal and pending"

seeded_case v-confirmed; assert_fixture_dir "$D"
add_post_seed_run 502 "$PR1_SHA" 1 withheld DOPPLER_TOKEN_SYNTH_OTHER
run_relay --stage verify
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_RELAY_VERIFY tierb_copy=equal' && has 'SOLEUR_RELAY_VERIFY evidence=confirmed' && r=0
check "$r" "v.2 (D2) a post-seed run on a PR 1 head logged withheld and an exporting notice without the stem: confirmed"

seeded_case v-unequal; assert_fixture_dir "$D"
printf '%s' "$S_OTHER" > "$D/store/DOPPLER_TOKEN_INNGEST_FLIP_READ"
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY tierb_copy=unequal' && r=0
check "$r" "v.3 a stale Tier-B copy reads unequal and fails"

seeded_case v-rerun-old; assert_fixture_dir "$D"
add_post_seed_run 503 "$PRE_SHA" 2 withheld
run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'SOLEUR_RELAY_VERIFY evidence=key_removal' && has 'doppler secrets delete DOPPLER_TOKEN_INNGEST_FLIP_READ' && r=0
check "$r" "v.4 (D2) a post-seed re-run (attempt 2) on a pre-PR-1 head prints the key-removal sentence"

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

# =============================================================================
printf '\n[no value or digest leaked; no unmodelled call]\n'
# windows <string>: every 12-character window of the string, one per line.
windows() { local s="$1" i; for (( i = 0; i + 12 <= ${#s}; i++ )); do printf '%s\n' "${s:i:12}"; done; }
PAT="$SBX/leak-patterns.txt"
assert_fixture_dir "$PAT"
: > "$PAT"
for v in "$S_V1" "$S_V2" "$S_OTHER"; do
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
scan_hex() { # <base>: dirs whose output has a 12+ hex run outside the library's digest fields
  local base="$1" d out="" stripped
  for d in "$base"/*/; do
    stripped="$(sed -E 's/(approval_digest=|digest=|--plan-digest )[0-9a-f]+//g' "$d"out* 2>/dev/null)" || stripped=""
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
r=1; [[ "$rc" -eq 64 && -n "$(scan_leaks "$SBX/ctl")" && -n "$(scan_hex "$SBX/ctl")" && -n "$(scan_refused "$SBX/ctl")" ]] && r=0
check "$r" "lk.0 positive controls: a planted digest window, a stray hex run and a terraform output -json call are each caught"

leaks="$(scan_leaks "$SBX/runs")"
r=1; [[ -z "$leaks" ]] && r=0
check "$r" "lk.1 no 12-character window of a value or of its sha256/sha1/md5 in any output or argv log${leaks:+ (leaked:$leaks)}"

hexes="$(scan_hex "$SBX/runs")"
r=1; [[ -z "$hexes" ]] && r=0
check "$r" "lk.2 every 12+ hex run in any output sits in a digest=, approval_digest= or --plan-digest field${hexes:+ (stray:$hexes)}"

refused="$(scan_refused "$SBX/runs")"
r=1; [[ -z "$refused" ]] && r=0
check "$r" "lk.3 zero unmodelled stub calls across all runs (no -json, no TF_LOG reaching terraform)${refused:+ (refused:$refused)}"

printf '\nrelay-inngest-flip-read-token: %d passed, %d failed\n' "$PASS" "$FAIL"
MIN_CASES=70
if [[ "$((PASS + FAIL))" -lt "$MIN_CASES" ]]; then
  printf '[VACUITY] only %d cases ran, floor %d\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
