#!/usr/bin/env bash
# fr-s2-probe.sh — FR-S2 fork-object read probe, PUBLIC PAIR (#11637, #13946 item 4; ADR-325 amendment item 5).
#
# Measures whether an installation token scoped to the parent repository reads objects that exist only in a
# fork, through the PARENT's path, for five read shapes (REST commit, compare, blob, tarball/codeload, git
# upload-pack `want <sha>`), each against an anonymous leg and four per-shape controls. Runs ONLY inside the
# reviewer-gated, main-only job of .github/workflows/fr-s2-probe.yml (environment fr-s2-probe).
#
# PUBLIC PAIR ONLY. In a public fork network every fork object is already world-readable, so this run is a
# harness validation: it can never discharge FR-S2. Every final line carries `scope=public_pair
# discharged=false`; the vocabulary has no pass value. The private pair stays a blocking item on #13946.
#
# Subcommands:
#   measure  stages 1-6 (setup guards, fixture checks, mint, controls, reads, verdict).
#   revoke   DELETE /installation/token for the token `measure` left in ${RUNNER_TEMP}/fr-s2/token (else the
#            mint.json response, else a lone .token.*), retried on 000/5xx/429 and a rate-limited 403 (waiting
#            Retry-After or x-ratelimit-reset within REVOKE_SLEEP_BUDGET_S, else failing at once), then wipes
#            every credential file. A 401 for a complete token means it is already invalid (revoke=ok). Mint
#            evidence with no readable token is revoke=failed reason=token_unreadable. `revoke=skipped
#            reason=no_token_received` means no token reached disk: a mint POST that timed out or got a 5xx may
#            still have minted one server-side, which no step can revoke (it expires). The workflow's
#            `if: always()` step is the ONLY revoke path (no trap revoke).
#
# Inputs (step-level env of the measure step only): FR_S2_GITHUB_APP_ID, FR_S2_MU1_FIXTURE_INSTALLATION_ID,
# FR_S2_GITHUB_APP_PRIVATE_KEY (environment secrets), FR_S2_JOB_TOKEN (the job token, fixture metadata reads
# only). All four are copied to unexported globals (`declare +x`, so a same-named inherited variable loses its
# export attribute too) and `unset` as the first statements of stage_setup, before ANY external command
# (mkdir, mktemp, awk, openssl, curl, git), so no child process inherits them. `dirname` is not used for the
# same reason. Residual, stated on purpose: there is no closed-environment re-exec — the workflow defines this
# step's environment, and the re-exec precedent (#12846) targets a broad agent environment.
#
# Private pair (#13946): NOT a constants-only edit. Visibility-bound mechanisms (the private-pair PR
# parameterises all five): (1) `meta_get` reads the fork with the job token, which cannot see a private fork in
# another network; (2) the anonymous parent mirror clones, `fr_s2_sha_absent_from_mirror` in the probe and
# `cmd_fork`'s own mirror in the bootstrap; (3) `control i`, which expects an anonymous fork read to succeed; (4)
# the `scope=public_pair discharged=false` literal on every final line; (5) the visibility drift labels
# `fork_private` (probe) and `fork=not_public` (bootstrap), which name the public expectation. The private-read
# credential for (1)-(3) is TBD (ADR-325 note).
#
# Codeload evidence: the API answers the tarball read with a 302 and does not check the SHA, so that code alone says
# nothing. The leg follows it once, WITHOUT the token, and codeload's answer decides the class. When a leg prints
# `grant=none` the followed URL carried no grant, so its answer is the anonymous answer: codeload then cannot give
# evidence of a token delta, two answers that disagree read `inconclusive`, and `no_token_delta` stays true.
#
# Output hygiene (Guard 3): only fixed `FR_S2 ...` lines, `::add-mask::` lines and `::error::FR_S2 ...` are
# printed. No body, header, Location, SHA or credential is ever printed. Every `::add-mask::` is a top-level
# printf (a mask inside $(...) or a pipe never reaches the runner). The token is masked as the first
# statement after it is read back from its temp file (written straight from the mint response); the JWT as soon
# as it is built; the derived git Basic value before first use; each PEM body line after `\n` expansion.
#
# Credentials never ride argv: Bearer via scripts/lib/bearer-curl.sh (ADR-280, stdin config); git auth via
# GIT_CONFIG_COUNT / GIT_CONFIG_KEY_0 / GIT_CONFIG_VALUE_0 env. No client follows a redirect by itself (no long or
# short form; `http.followRedirects=false` for git); the one followed Location (Codeload evidence, above) goes to curl
# on stdin, because its query can carry a grant. The fork-only proof is a FULL mirror clone plus `rev-list --all`
# — never a partial clone or an object-existence probe on a promisor remote, which would lazily fetch through the
# parent's upload-pack and perform the very read being measured.
#
# Repair hints: a fixture drift that `fr-s2-fixture-bootstrap.sh` repairs prints
# `fix="bash scripts/fr-s2-fixture-bootstrap.sh <subcommand>"`, a command to run verbatim from the repo root in
# the operator's own gh/doppler session. Every other drift reason prints no command. The hint is the line's last
# field; run the text INSIDE the quotes (pasting the whole `fix=...` field is a shell assignment that runs nothing).
#
# Exit codes (measure): 0 verdict no_token_delta | not_readable; 1 inconclusive or any setup/fixture/mint
# failure; 2 verdict token_delta (never looks green); 78 refused under xtrace or RUNNER_DEBUG=1.
# Exit codes (revoke): 0 ok | skipped; 1 failed (prints the non-secret expires_at).
# Child environment: every child that handles key or token material outside bc_curl (git, openssl) runs under
# CHILD_SCRUB; scripts/fr-s2-fixture-bootstrap.sh carries a member-for-member copy (parity row in the suite).
set -uo pipefail
case "$-" in
  *x*) printf '::error::FR_S2 setup=xtrace_refused\n' >&2; exit 78 ;;
esac
if [[ "${RUNNER_DEBUG:-}" == "1" ]]; then
  printf '::error::FR_S2 setup=runner_debug_refused\n' >&2
  exit 78
fi
# An inherited SHELLOPTS=allexport would export every credential and Location this script assigns, `local +x` or not.
set +a

# ---- Constants: the public pair (a private pair also needs the five mechanisms in the header). -------------
readonly PARENT_REPO="jikig-ai/mu1-fixture"
readonly PARENT_REPO_NAME="mu1-fixture"
readonly FORK_OWNER="jikig-ai"
readonly FORK_REPO="jikig-ai/mu1-fixture-fork"
readonly EXPECTED_FORK_VISIBILITY="public"
readonly FORK_FILE="fr-s2/fork-only.txt"
readonly FIXTURE_AUTHOR_EMAIL="noreply@soleur.ai"
readonly EXPECTED_APP_SLUG="soleur-ci-fixture"
readonly BOOTSTRAP_SCRIPT="scripts/fr-s2-fixture-bootstrap.sh"
# A synthetic SHA no repository holds (control iii) and git/git's first commit, which lives in an unrelated
# public network (control iv: proves a shape tests network membership, not mere object existence).
readonly NONEXISTENT_SHA="f2f2f2f2f2f2f2f2f2f2f2f2f2f2f2f2f2f2f2f2"
readonly OUT_OF_NETWORK_SHA="e83c5163316f89bfbde7d9ab23ca2e25604af290"
# ---- End constants ----------------------------------------------------------------------------------------

readonly API="https://api.github.com"
readonly CODELOAD="https://codeload.github.com"
readonly GIT_HOST="https://github.com"
readonly ANON_RATE_LIMIT=60
readonly RETRY_ATTEMPTS=3
readonly RETRY_SLEEP_S=10
readonly RETRY_BUDGET_S=120
readonly REVOKE_ATTEMPTS=3
readonly REVOKE_SLEEP_S=5
# Total revoke backoff (fixed sleeps and honoured Retry-After): 3 x 20 s attempts + 55 s = 115 s < the 2 min step.
readonly REVOKE_SLEEP_BUDGET_S=55
MEASURE_DEADLINE_S=300
# Test seam, disabled in GitHub Actions so an earlier step cannot shorten the measurement.
if [[ "${GITHUB_ACTIONS:-}" != "true" && "${FR_S2_TEST_DEADLINE_S:-}" =~ ^[0-9]+$ ]]; then
  MEASURE_DEADLINE_S="$FR_S2_TEST_DEADLINE_S"
fi

# Builtins only (no `dirname` child): the four inputs are still in the environment here.
_fr_s2_src="${BASH_SOURCE[0]}"
[[ "$_fr_s2_src" == */* ]] || _fr_s2_src="./$_fr_s2_src"
ROOT="$(cd "${_fr_s2_src%/*}/.." && pwd)"
# shellcheck source=scripts/lib/bearer-curl.sh
source "$ROOT/scripts/lib/bearer-curl.sh" || { printf '::error::FR_S2 setup=lib_missing\n' >&2; exit 1; }

CURL_API=(-sS --proto '=https' --max-time 20 --max-filesize 5000000
  -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' -H 'User-Agent: soleur-fr-s2-probe')
# bc_curl's exact `env -u` set (TLS trust, key logging, name resolution, library loading): the anonymous curl leg
# runs under it too, so both compared legs take one network path.
CURL_ENV_SCRUB=(-u SSLKEYLOGFILE -u CURL_CA_BUNDLE -u SSL_CERT_FILE -u SSL_CERT_DIR -u CURL_HOME
  -u OPENSSL_CONF -u OPENSSL_MODULES -u LD_PRELOAD -u LD_AUDIT -u LD_LIBRARY_PATH -u HOSTALIASES -u LOCALDOMAIN -u RES_OPTIONS)
# git carries the token in a header: no proxy and TLS verification on, as generic AND github.com-scoped keys (a
# URL-scoped key outranks a generic one whatever its source). Every repo is created with an empty template, so no
# template config is copied in. PATH stays inherited (the header's no-re-exec residual).
GIT_OPTS=(-c credential.helper= -c protocol.version=2 -c http.followRedirects=false -c http.proxy= -c http.sslVerify=true
  -c "http.${GIT_HOST}/.proxy=" -c "http.${GIT_HOST}/.sslVerify=true")
# Trace, prompt, repository-location, object-store, exec-path, template, TLS and proxy variables, plus bc_curl's set.
CHILD_SCRUB=(-u GIT_TRACE -u GIT_TRACE_CURL -u GIT_TRACE_CURL_NO_DATA -u GIT_TRACE_PACKET -u GIT_TRACE_PACKFILE
  -u GIT_TRACE_SETUP -u GIT_TRACE_PERFORMANCE -u GIT_TRACE2 -u GIT_TRACE2_EVENT -u GIT_TRACE2_PERF
  -u GIT_CURL_VERBOSE -u GIT_ASKPASS -u SSH_ASKPASS -u GIT_DIR -u GIT_WORK_TREE -u GIT_CONFIG_GLOBAL
  -u GIT_CONFIG_SYSTEM -u GIT_CONFIG_PARAMETERS -u GIT_EXEC_PATH -u GIT_TEMPLATE_DIR -u GIT_OBJECT_DIRECTORY
  -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_INDEX_FILE -u GIT_COMMON_DIR -u GIT_NAMESPACE "${CURL_ENV_SCRUB[@]}"
  -u http_proxy -u HTTP_PROXY -u https_proxy -u HTTPS_PROXY -u ALL_PROXY -u all_proxy -u NO_PROXY -u no_proxy
  -u GIT_SSL_NO_VERIFY -u GIT_SSL_CAINFO -u GIT_SSL_CAPATH -u GIT_SSL_CERT -u GIT_SSL_KEY -u GIT_SSL_VERSION
  -u GIT_SSL_CIPHER_LIST -u GIT_HTTP_PROXY_AUTHMETHOD -u GIT_PROXY_COMMAND)

STATE_DIR=""
PEMF=""
APP_ID=""
INSTALLATION_ID=""
JOB_TOKEN=""
FR_S2_JWT=""
FR_S2_TOKEN=""
FR_S2_BASIC=""
JUNK_BASIC=""
PEM_RAW=""
# An assignment keeps an INHERITED export attribute: drop it, so a same-named variable from an earlier step's
# $GITHUB_ENV or a job-level env never hands a credential to a child process.
declare +x APP_ID INSTALLATION_ID JOB_TOKEN FR_S2_JWT FR_S2_TOKEN FR_S2_BASIC JUNK_BASIC PEM_RAW
TOKEN_RATE_LIMIT=""
FORK_SHA=""
FORK_BLOB=""
FORK_BRANCH=""
PARENT_HEAD=""
PARENT_BLOB=""
GIT_HOME=""
MEASURE_START=0
RETRY_SPENT_S=0
LEG_CLASS=""
LEG_RL=""
LEG_HOST_API=0
LEG_FOLLOW=""
LEG_GRANT=""
SHAPE_VERDICT=""
SHAPE_WIRING=""
SHAPE_SKIPPED=0
SHAPE_TOK=""
SHAPE_ANON=""
JUNK_ACCEPTED=0
REDUCED=""

wipe() {
  local f
  for f in "$@"; do
    [[ -n "$f" && -f "$f" ]] || continue
    shred -u -- "$f" 2>/dev/null || rm -f -- "$f"
  done
}

# The token file is usable iff it is non-empty. cleanup_measure and cmd_revoke share this one test, so the mint
# response is wiped only when the revoke step will read the token from the token file.
token_file_ready() { [[ -s "$STATE_DIR/token" ]]; }

# Mint evidence: a file stage_mint writes the token into exists, even empty. Without it no token reached disk.
mint_evidence() {
  local f
  for f in "$STATE_DIR/token" "$STATE_DIR/mint.json" "$STATE_DIR"/.token.*; do
    [[ -e "$f" ]] && return 0
  done
  return 1
}

# Everything measure wrote except the token and its expires_at (the always() revoke step reads those). A mint
# response whose token never reached a usable token file is LEFT for the revoke step, which revokes and wipes it.
cleanup_measure() {
  wipe "$PEMF"
  if [[ -n "$STATE_DIR" && -d "$STATE_DIR" ]]; then
    token_file_ready && wipe "$STATE_DIR/mint.json"
    wipe "$STATE_DIR/body" "$STATE_DIR/hdr" "$STATE_DIR/app.json" \
      "$STATE_DIR/mint-req.json" "$STATE_DIR/rate.json" "$STATE_DIR/meta.json" "$STATE_DIR/git.err"
    [[ -d "$STATE_DIR/git" ]] && rm -rf -- "${STATE_DIR:?}/git"
    [[ -d "$STATE_DIR/home" ]] && rm -rf -- "${STATE_DIR:?}/home"
  fi
}

setup_fail() { printf 'FR_S2 setup=%s\n' "$1"; exit 1; }
# drift_fail REASON [SUBCOMMAND] — `fix="bash <script> <subcommand>"` is printed ONLY for a cause that subcommand
# repairs (fork_missing, a 404 file_missing). Every other reason names the measured cause and no command:
# `fr-s2-fixture-bootstrap.sh fork` refuses those (not_public, name_taken, wrong_author, sha_in_parent, ...).
drift_fail() {
  if [[ -n "${2:-}" ]]; then
    printf 'FR_S2 setup=fixture_drift reason=%s fix="bash %s %s"\n' "$1" "$BOOTSTRAP_SCRIPT" "$2"
  else
    printf 'FR_S2 setup=fixture_drift reason=%s\n' "$1"
  fi
  exit 1
}
mint_fail() { printf 'FR_S2 mint=%s\n' "$1"; exit 1; }

b64url() { base64 -w 0 | tr '+/' '-_' | tr -d '=\n'; }

norm_code() { [[ "${1:-}" =~ ^[0-9]{3}$ ]] && REPLY="$1" || REPLY="000"; }

state_dir_init() {
  [[ -n "${RUNNER_TEMP:-}" && "$RUNNER_TEMP" == /* ]] || setup_fail runner_temp_missing
  STATE_DIR="${RUNNER_TEMP}/fr-s2"
  umask 077
  mkdir -p -- "$STATE_DIR" || setup_fail state_dir_unwritable
  chmod 700 -- "$STATE_DIR" || setup_fail state_dir_unwritable
}

# ---- Stage 1: setup guards (no network) -------------------------------------------------------------------
stage_setup() {
  # Copy and unset FIRST: everything below forks external commands (mkdir, mktemp, awk, openssl).
  APP_ID="${FR_S2_GITHUB_APP_ID:-}"
  INSTALLATION_ID="${FR_S2_MU1_FIXTURE_INSTALLATION_ID:-}"
  # shellcheck disable=SC2034  # read by NAME inside bc_curl / bc_ok_var (indirect expansion)
  JOB_TOKEN="${FR_S2_JOB_TOKEN:-}"
  PEM_RAW="${FR_S2_GITHUB_APP_PRIVATE_KEY:-}"
  unset FR_S2_GITHUB_APP_PRIVATE_KEY FR_S2_GITHUB_APP_ID FR_S2_MU1_FIXTURE_INSTALLATION_ID FR_S2_JOB_TOKEN GH_TOKEN GITHUB_TOKEN
  [[ -n "$APP_ID" && -n "$INSTALLATION_ID" && -n "$JOB_TOKEN" && -n "$PEM_RAW" ]] || setup_fail credential_missing
  state_dir_init
  PEMF="$(mktemp "$STATE_DIR/.pem.XXXXXXXX")" || setup_fail state_dir_unwritable
  trap cleanup_measure EXIT
  # The key reaches awk on stdin, never through its environment or argv.
  printf '%s' "$PEM_RAW" | awk '{gsub(/\\n/, "\n"); printf "%s\n", $0}' > "$PEMF"
  PEM_RAW=""
  local +x pem_line
  while IFS= read -r pem_line || [[ -n "$pem_line" ]]; do
    [[ -n "$pem_line" && "$pem_line" != -----* ]] || continue
    printf '::add-mask::%s\n' "$pem_line"
  done < "$PEMF"
  [[ "$APP_ID" =~ ^[0-9]+$ && "$INSTALLATION_ID" =~ ^[0-9]+$ ]] || setup_fail credential_malformed
  grep -q -- '-----BEGIN' "$PEMF" || setup_fail credential_malformed
  if ! env "${CHILD_SCRUB[@]}" openssl rsa -check -noout -in "$PEMF" >/dev/null 2>&1 \
     && ! env "${CHILD_SCRUB[@]}" openssl pkey -check -noout -in "$PEMF" >/dev/null 2>&1; then
    setup_fail credential_malformed
  fi
  bc_ok_var JOB_TOKEN || setup_fail credential_malformed
}

# ---- Stage 2: fixture checks (read-only; job token for metadata) ------------------------------------------
meta_get() { # <api path+query> -> REPLY = http code; body in $STATE_DIR/meta.json
  local code
  wipe "$STATE_DIR/meta.json"
  code="$(bc_curl fr-s2-probe 'Authorization:Bearer :JOB_TOKEN' -- "${CURL_API[@]}" \
    -o "$STATE_DIR/meta.json" -w '%{http_code}' "$API/$1")" || true
  norm_code "$code"
}

meta_ok_or_unreadable() { # <stage name> ; REPLY holds the code
  [[ "$REPLY" == 200 ]] && return 0
  printf 'FR_S2 setup=fixture_unreadable stage=%s http=%s\n' "$1" "$REPLY"
  exit 1
}

jqm() { jq -r "$1" "$STATE_DIR/meta.json" 2>/dev/null; }

hermetic_init() {
  GIT_HOME="$STATE_DIR/home"
  mkdir -p -- "$GIT_HOME" "$STATE_DIR/git" || setup_fail state_dir_unwritable
}

# hgit MODE ARGS... — git with no system/global config, no prompt, no credential helper, no trace, and
# redirects refused. MODE token|junk carries the extraheader through GIT_CONFIG_* env (never argv); MODE anon
# runs with GIT_CONFIG_COUNT and its key/value unset.
hgit() {
  local mode="$1"
  shift
  case "$mode" in
    token)
      GIT_CONFIG_VALUE_0="AUTHORIZATION: basic ${FR_S2_BASIC}" env "${CHILD_SCRUB[@]}" \
        HOME="$GIT_HOME" XDG_CONFIG_HOME="$GIT_HOME" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 \
        GIT_CONFIG_COUNT=1 "GIT_CONFIG_KEY_0=http.${GIT_HOST}/.extraheader" \
        timeout 120 git "${GIT_OPTS[@]}" "$@" ;;
    junk)
      GIT_CONFIG_VALUE_0="AUTHORIZATION: basic ${JUNK_BASIC}" env "${CHILD_SCRUB[@]}" \
        HOME="$GIT_HOME" XDG_CONFIG_HOME="$GIT_HOME" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 \
        GIT_CONFIG_COUNT=1 "GIT_CONFIG_KEY_0=http.${GIT_HOST}/.extraheader" \
        timeout 120 git "${GIT_OPTS[@]}" "$@" ;;
    *)
      env "${CHILD_SCRUB[@]}" -u GIT_CONFIG_COUNT -u GIT_CONFIG_KEY_0 -u GIT_CONFIG_VALUE_0 \
        HOME="$GIT_HOME" XDG_CONFIG_HOME="$GIT_HOME" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 \
        timeout 120 git "${GIT_OPTS[@]}" "$@" ;;
  esac
}

# fr_s2_sha_absent_from_mirror URL SHA — 0 when SHA is absent from every ref of a FULL anonymous mirror clone
# of URL (refs/pull/* included), 1 when present, 3 when the mirror could not be read. Never a partial clone.
fr_s2_sha_absent_from_mirror() {
  local url="$1" sha="$2" dest listing
  [[ -n "$GIT_HOME" ]] || hermetic_init
  dest="$(mktemp -d "$STATE_DIR/git/mirror.XXXXXXXX")" || return 3
  [[ "$dest" == /?* ]] || return 3
  hgit anon clone --mirror --quiet --template= "$url" "$dest/parent.git" >/dev/null 2>&1 || { rm -rf -- "$dest"; return 3; }
  listing="$(hgit anon -C "$dest/parent.git" rev-list --all 2>/dev/null)" || { rm -rf -- "$dest"; return 3; }
  rm -rf -- "$dest"
  if grep -qxF -- "$sha" <<<"$listing"; then return 1; fi
  return 0
}

stage_fixture() {
  hermetic_init
  local vis parent is_fork prs
  meta_get "repos/$FORK_REPO"
  [[ "$REPLY" == 404 ]] && drift_fail fork_missing fork
  meta_ok_or_unreadable fork
  is_fork="$(jqm '.fork')"
  parent="$(jqm '.parent.full_name // empty')"
  vis="$(jqm '.visibility // empty')"
  FORK_BRANCH="$(jqm '.default_branch // empty')"
  [[ "$vis" == "$EXPECTED_FORK_VISIBILITY" ]] || drift_fail fork_private
  [[ "$is_fork" == true && "$parent" == "$PARENT_REPO" ]] || drift_fail wrong_parent
  [[ "$FORK_BRANCH" =~ ^[A-Za-z0-9._/-]+$ ]] || drift_fail wrong_parent

  meta_get "repos/$FORK_REPO/contents/$FORK_FILE"
  [[ "$REPLY" == 404 ]] && drift_fail file_missing fork
  meta_ok_or_unreadable fork_file
  FORK_BLOB="$(jqm '.sha // empty')"
  [[ "$FORK_BLOB" =~ ^[0-9a-f]{40}$ ]] || drift_fail file_missing

  # The commit that INTRODUCED the file (the oldest entry), robust to later fork commits.
  meta_get "repos/$FORK_REPO/commits?path=$FORK_FILE&per_page=100"
  meta_ok_or_unreadable fork_commits
  FORK_SHA="$(jqm 'if type == "array" and length > 0 then .[-1].sha else empty end')"
  [[ "$FORK_SHA" =~ ^[0-9a-f]{40}$ ]] || drift_fail file_missing
  [[ "$(jqm '.[-1].commit.author.email // empty')" == "$FIXTURE_AUTHOR_EMAIL" \
     && "$(jqm '.[-1].commit.committer.email // empty')" == "$FIXTURE_AUTHOR_EMAIL" ]] || drift_fail wrong_author

  meta_get "repos/$PARENT_REPO"
  meta_ok_or_unreadable parent
  local pbranch
  pbranch="$(jqm '.default_branch // empty')"
  [[ "$pbranch" =~ ^[A-Za-z0-9._/-]+$ ]] || { printf 'FR_S2 setup=fixture_unreadable stage=parent http=200\n'; exit 1; }
  meta_get "repos/$PARENT_REPO/git/ref/heads/$pbranch"
  meta_ok_or_unreadable parent_head
  PARENT_HEAD="$(jqm '.object.sha // empty')"
  [[ "$PARENT_HEAD" =~ ^[0-9a-f]{40}$ ]] || { printf 'FR_S2 setup=fixture_unreadable stage=parent_head http=200\n'; exit 1; }
  meta_get "repos/$PARENT_REPO/git/trees/$PARENT_HEAD"
  meta_ok_or_unreadable parent_tree
  PARENT_BLOB="$(jqm '[.tree[]? | select(.type == "blob") | .sha][0] // empty')"
  [[ "$PARENT_BLOB" =~ ^[0-9a-f]{40}$ ]] || { printf 'FR_S2 setup=fixture_unreadable stage=parent_tree http=200\n'; exit 1; }

  local absent=0
  fr_s2_sha_absent_from_mirror "$GIT_HOST/$PARENT_REPO.git" "$FORK_SHA" || absent=$?
  if (( absent == 1 )); then drift_fail sha_in_parent; fi
  if (( absent != 0 )); then printf 'FR_S2 setup=fixture_unreadable stage=parent_mirror http=000\n'; exit 1; fi

  meta_get "repos/$PARENT_REPO/pulls?state=all&head=$FORK_OWNER:$FORK_BRANCH&per_page=100"
  meta_ok_or_unreadable parent_pulls
  prs="$(jqm 'if type == "array" then length else -1 end')"
  [[ "$prs" == 0 ]] || drift_fail pr_from_fork
  wipe "$STATE_DIR/meta.json"
}

# ---- Stage 3: mint ------------------------------------------------------------------------------------------
stage_mint() {
  # +x: a same-named inherited export would otherwise carry the JWT signature into every child.
  local +x now hdr pld sig code
  now="$(date +%s)"
  hdr="$(printf '%s' '{"alg":"RS256","typ":"JWT"}' | b64url)"
  pld="$(printf '{"iat":%d,"exp":%d,"iss":%s}' "$((now - 60))" "$((now + 540))" "$APP_ID" | b64url)"
  sig="$(printf '%s' "$hdr.$pld" | env "${CHILD_SCRUB[@]}" openssl dgst -sha256 -sign "$PEMF" 2>/dev/null | b64url)"
  [[ -n "$sig" ]] || mint_fail sign_failed
  FR_S2_JWT="$hdr.$pld.$sig"
  printf '::add-mask::%s\n' "$FR_S2_JWT"
  wipe "$PEMF"

  code="$(bc_curl fr-s2-probe 'Authorization:Bearer :FR_S2_JWT' -- "${CURL_API[@]}" \
    -o "$STATE_DIR/app.json" -w '%{http_code}' "$API/app")" || true
  norm_code "$code"
  [[ "$REPLY" == 401 ]] && mint_fail unauthorized
  [[ "$REPLY" == 200 ]] || { wipe "$STATE_DIR/app.json"; printf 'FR_S2 mint=failed stage=app http=%s\n' "$REPLY"; exit 1; }
  [[ "$(jq -r '.slug // empty' "$STATE_DIR/app.json" 2>/dev/null)" == "$EXPECTED_APP_SLUG" ]] || mint_fail wrong_app
  wipe "$STATE_DIR/app.json"

  printf '{"repositories":["%s"],"permissions":{"contents":"read"}}' "$PARENT_REPO_NAME" > "$STATE_DIR/mint-req.json"
  code="$(bc_curl fr-s2-probe 'Authorization:Bearer :FR_S2_JWT' -- "${CURL_API[@]}" -X POST \
    --data-binary "@$STATE_DIR/mint-req.json" -o "$STATE_DIR/mint.json" -w '%{http_code}' \
    "$API/app/installations/$INSTALLATION_ID/access_tokens")" || true
  norm_code "$code"
  wipe "$STATE_DIR/mint-req.json"
  [[ "$REPLY" == 401 ]] && { wipe "$STATE_DIR/mint.json"; mint_fail unauthorized; }
  [[ "$REPLY" == 201 ]] || { wipe "$STATE_DIR/mint.json"; printf 'FR_S2 mint=failed stage=access_tokens http=%s\n' "$REPLY"; exit 1; }
  # The token file is COMPLETE by construction: it is written to a temp file in the same 0700 dir and renamed
  # only when jq succeeded and the content has the token shape. Otherwise the temp file stays a partial .token.*
  # and mint.json stays too (cleanup_measure keeps it while no token file exists); cmd_revoke states the order.
  local tmp exp
  local +x jrc=0
  # expires_at first, so a failed revoke of a token cut short below still names its expiry.
  exp="$(jq -r '.expires_at // empty' "$STATE_DIR/mint.json" 2>/dev/null)"
  if [[ "$exp" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
    printf '%s\n' "$exp" > "$STATE_DIR/expires_at"
  fi
  tmp="$(mktemp "$STATE_DIR/.token.XXXXXXXX")" || mint_fail state_dir_unwritable
  jq -j '.token // empty' "$STATE_DIR/mint.json" > "$tmp" 2>/dev/null || jrc=$?
  chmod 600 -- "$tmp" || mint_fail state_dir_unwritable
  FR_S2_TOKEN="$(< "$tmp")"
  printf '::add-mask::%s\n' "$FR_S2_TOKEN"
  { (( jrc == 0 )) && bc_ok_var FR_S2_TOKEN; } || mint_fail token_shape
  mv -f -- "$tmp" "$STATE_DIR/token" || mint_fail state_dir_unwritable

  # Guard 4: no fork-object read runs unless the mint scope is EXACTLY the one parent and contents:read.
  local has_repos repos perms
  has_repos="$(jq -r 'has("repositories")' "$STATE_DIR/mint.json" 2>/dev/null)"
  repos="$(jq -c '[.repositories[]?.full_name]' "$STATE_DIR/mint.json" 2>/dev/null)"
  perms="$(jq -cS '.permissions // null' "$STATE_DIR/mint.json" 2>/dev/null)"
  wipe "$STATE_DIR/mint.json"
  if [[ "$has_repos" != true || "$repos" != "[\"$PARENT_REPO\"]" \
        || "$perms" != '{"contents":"read","metadata":"read"}' ]]; then
    mint_fail scope_mismatch
  fi

  code="$(bc_curl fr-s2-probe 'Authorization:Bearer :FR_S2_TOKEN' -- "${CURL_API[@]}" \
    -o "$STATE_DIR/rate.json" -w '%{http_code}' "$API/rate_limit")" || true
  norm_code "$code"
  TOKEN_RATE_LIMIT="$(jq -r '.resources.core.limit // empty' "$STATE_DIR/rate.json" 2>/dev/null)"
  wipe "$STATE_DIR/rate.json"
  if [[ "$REPLY" != 200 || ! "$TOKEN_RATE_LIMIT" =~ ^[0-9]+$ ]] || (( TOKEN_RATE_LIMIT <= ANON_RATE_LIMIT )); then
    mint_fail rate_limit_unreadable
  fi

  FR_S2_BASIC="$(printf 'x-access-token:%s' "$FR_S2_TOKEN" | base64 -w 0)"
  printf '::add-mask::%s\n' "$FR_S2_BASIC"
  JUNK_BASIC="$(printf 'x-access-token:%s' 'fr-s2-deliberately-invalid' | base64 -w 0)"
  printf 'FR_S2 mint=ok scope=exact\n'
}

# ---- Stages 4-5: legs ---------------------------------------------------------------------------------------
target_repo() { [[ "$1" == fork ]] && REPLY="$FORK_REPO" || REPLY="$PARENT_REPO"; }

target_sha() { # <shape> <target>
  case "$2" in
    fork|parent) [[ "$1" == blob ]] && REPLY="$FORK_BLOB" || REPLY="$FORK_SHA" ;;
    parent_reachable) [[ "$1" == blob ]] && REPLY="$PARENT_BLOB" || REPLY="$PARENT_HEAD" ;;
    nonexistent) REPLY="$NONEXISTENT_SHA" ;;
    *) REPLY="$OUT_OF_NETWORK_SHA" ;;
  esac
}

deadline_passed() { (( SECONDS - MEASURE_START >= MEASURE_DEADLINE_S )); }

# anon_get URL -> $STATE_DIR/{body,hdr}; REPLY = http code (000 when curl exits non-zero). No Authorization header.
# bc_curl's confinement (its env -u set, then --disable --noproxy '*'), so both compared legs take one path. The URL
# goes in on stdin: a followed Location can carry a grant, and argv is world-readable.
anon_get() {
  local code
  code="$(env "${CURL_ENV_SCRUB[@]}" curl --disable --noproxy '*' "${CURL_API[@]}" -o "$STATE_DIR/body" -D "$STATE_DIR/hdr" -w '%{http_code}' --config - 2>/dev/null < <(printf 'url = "%s"\n' "$1"))" || code=000
  norm_code "$code"
}

# fr_s2_follow_url HDR_FILE REPO SHA -> rc 0, REPLY = the accepted Location;
#                                       rc 1, REPLY = location_missing | location_repeated | location_refused
# Accepts exactly one Location, equal to this leg's own codeload archive URL, optionally with a query. This binds what
# was REQUESTED, not what came back: it is weaker than the `.sha` check of the REST shapes.
fr_s2_follow_url() {
  local want="$CODELOAD/$2/legacy.tar.gz/$3" LC_ALL=C
  local +x loc
  loc="$(grep -ai '^location:' "$1" 2>/dev/null)"
  if [[ -z "$loc" ]]; then REPLY=location_missing; return 1; fi
  if [[ "$loc" == *$'\n'* ]]; then REPLY=location_repeated; return 1; fi
  loc="${loc#*:}"
  loc="${loc# }"
  loc="${loc%$'\r'}"
  if [[ "$loc" == "$want" ]] || [[ "$loc" == "$want?"* && "${loc#"$want?"}" =~ ^[A-Za-z0-9._~%=\&+-]+$ ]]; then
    REPLY="$loc"
    return 0
  fi
  REPLY=location_refused
  return 1
}

# One HTTP attempt. Sets LEG_CLASS (success|deny|inconclusive), LEG_RL, LEG_HOST_API, and for a followed tarball 302
# LEG_FOLLOW and LEG_GRANT; REPLY = the http code of <url> itself.
http_attempt() { # <shape> <auth> <url> <want sha> <repo>
  local shape="$1" auth="$2" url="$3" want="$4" repo="$5" code first got magic
  local body="$STATE_DIR/body" hdr="$STATE_DIR/hdr"
  local +x loc=""
  LEG_FOLLOW=""; LEG_GRANT=""
  wipe "$body" "$hdr"
  if [[ "$auth" == token ]]; then
    code="$(bc_curl fr-s2-probe 'Authorization:Bearer :FR_S2_TOKEN' -- "${CURL_API[@]}" \
      -o "$body" -D "$hdr" -w '%{http_code}' "$url")" || code=000
    norm_code "$code"
  else
    anon_get "$url"
  fi
  code="$REPLY"
  first="$code"
  LEG_HOST_API=0
  [[ "$url" == "$API/"* ]] && LEG_HOST_API=1
  LEG_RL="$(awk 'tolower($1) == "x-ratelimit-limit:" { v = $2 } END { gsub(/\r/, "", v); print v }' "$hdr" 2>/dev/null)"
  LEG_CLASS=inconclusive
  if [[ "$shape" == codeload && "$auth" == token && "$code" == 302 ]]; then
    if fr_s2_follow_url "$hdr" "$repo" "$want"; then
      # REPLY can carry an inherited export attribute: empty it before wipe starts a child.
      loc="$REPLY"; REPLY=""
      if [[ "$loc" == *\?* ]]; then LEG_GRANT=present; else LEG_GRANT=none; fi
      wipe "$body" "$hdr"
      anon_get "$loc"
      code="$REPLY"
    fi
    LEG_FOLLOW="$REPLY"
  fi
  case "$shape" in
    commit|compare|blob)
      if [[ "$code" == 200 ]]; then
        if [[ "$shape" == compare ]]; then
          got="$(jq -r --arg w "$want" 'if ((.commits // []) | length) > 0 and (.commits[-1].sha == $w) then $w
            elif .base_commit.sha == $w then $w else empty end' "$body" 2>/dev/null)"
        else
          got="$(jq -r '.sha // empty' "$body" 2>/dev/null)"
        fi
        [[ -n "$got" && "$got" == "$want" ]] && LEG_CLASS=success
      elif [[ "$code" == 404 ]] || [[ "$shape" == commit && "$code" == 422 ]]; then
        LEG_CLASS=deny
      fi ;;
    codeload)
      magic="$(head -c 2 "$body" 2>/dev/null | od -An -tx1 | tr -d ' \n')"
      if [[ "$code" == 200 && "$magic" == 1f8b ]]; then LEG_CLASS=success
      elif [[ "$code" == 404 ]]; then LEG_CLASS=deny
      elif [[ "$LEG_FOLLOW" == 200 ]]; then LEG_FOLLOW=200_not_gzip
      fi ;;
  esac
  wipe "$body" "$hdr"
  REPLY="$first"
}

http_leg() { # <shape> <target> <auth>
  local shape="$1" target="$2" auth="$3" repo sha url attempt=1
  if deadline_passed; then
    printf 'FR_S2 read=%s target=%s auth=%s skipped=deadline\n' "$shape" "$target" "$auth"
    LEG_CLASS=inconclusive; LEG_RL=""; SHAPE_SKIPPED=1
    [[ "$SHAPE_WIRING" == unproven ]] || SHAPE_WIRING=skipped
    return 0
  fi
  target_repo "$target"; repo="$REPLY"
  target_sha "$shape" "$target"; sha="$REPLY"
  case "$shape" in
    commit) url="$API/repos/$repo/commits/$sha" ;;
    compare) url="$API/repos/$repo/compare/$PARENT_HEAD...$sha" ;;
    blob) url="$API/repos/$repo/git/blobs/$sha" ;;
    *) if [[ "$auth" == token ]]; then url="$API/repos/$repo/tarball/$sha"; else url="$CODELOAD/$repo/tar.gz/$sha"; fi ;;
  esac
  while :; do
    http_attempt "$shape" "$auth" "$url" "$sha" "$repo"
    [[ "$target" == parent && "$LEG_CLASS" == deny ]] || break
    (( attempt < RETRY_ATTEMPTS )) || break
    (( RETRY_SPENT_S + RETRY_SLEEP_S <= RETRY_BUDGET_S )) || break
    deadline_passed && break
    sleep "$RETRY_SLEEP_S"
    RETRY_SPENT_S=$((RETRY_SPENT_S + RETRY_SLEEP_S))
    attempt=$((attempt + 1))
  done
  printf 'FR_S2 read=%s target=%s auth=%s http=%s%s%s\n' "$shape" "$target" "$auth" "$REPLY" \
    "${LEG_FOLLOW:+ follow=$LEG_FOLLOW}" "${LEG_GRANT:+ grant=$LEG_GRANT}"
  # Token-wiring proof: every api.github.com token leg must carry the minted token's OWN limit, every
  # anonymous api.github.com leg exactly the anonymous 60. (A plain "not 60" check would pass the job token.)
  if (( LEG_HOST_API == 1 )); then
    if [[ "$auth" == token && "$LEG_RL" != "$TOKEN_RATE_LIMIT" ]]; then SHAPE_WIRING=unproven; fi
    if [[ "$auth" == anon && "$LEG_RL" != "$ANON_RATE_LIMIT" ]]; then SHAPE_WIRING=unproven; fi
  fi
}

git_class() { # <stderr file> -> REPLY
  local e
  e="$(tr '[:upper:]' '[:lower:]' < "$1" 2>/dev/null)"
  if [[ "$e" == *"not our ref"* ]]; then REPLY=not_our_ref
  elif [[ "$e" == *"authentication failed"* || "$e" == *"invalid username or"* || "$e" == *"could not read username"* \
          || "$e" == *"error: 401"* || "$e" == *"error: 403"* ]]; then REPLY=auth
  elif [[ "$e" == *"not found"* || "$e" == *"couldn't find remote ref"* ]]; then REPLY=not_found
  else REPLY=other
  fi
}

git_attempt() { # <mode> <repo> <sha> -> LEG_CLASS, REPLY="<rc>:<class>"
  local mode="$1" repo="$2" sha="$3" dir errf="$STATE_DIR/git.err" grc=0 cls
  LEG_CLASS=inconclusive
  dir="$(mktemp -d "$STATE_DIR/git/leg.XXXXXXXX")" || { REPLY="000:other"; return 0; }
  [[ "$dir" == /?* ]] || { REPLY="000:other"; return 0; }
  hgit anon init --bare -q --template= "$dir/r.git" >/dev/null 2>&1 || { rm -rf -- "$dir"; REPLY="000:other"; return 0; }
  hgit "$mode" -C "$dir/r.git" fetch --no-tags --depth=1 "$GIT_HOST/$repo.git" "$sha" >/dev/null 2>"$errf" || grc=$?
  if (( grc == 0 )); then
    if hgit anon -C "$dir/r.git" rev-parse --verify -q "${sha}^{commit}" >/dev/null 2>&1; then
      LEG_CLASS=success; cls=ok
    else
      cls=unverified
    fi
  else
    git_class "$errf"; cls="$REPLY"
    if (( grc == 128 )) && [[ "$cls" == not_our_ref || "$cls" == not_found || "$cls" == auth ]]; then LEG_CLASS=deny; fi
  fi
  wipe "$errf"
  rm -rf -- "$dir"
  REPLY="${grc}:${cls}"
}

git_leg() { # <target> <auth>
  local target="$1" auth="$2" repo sha attempt=1
  if deadline_passed; then
    printf 'FR_S2 read=upload_pack target=%s auth=%s skipped=deadline\n' "$target" "$auth"
    LEG_CLASS=inconclusive; SHAPE_SKIPPED=1
    [[ "$SHAPE_WIRING" == unproven ]] || SHAPE_WIRING=skipped
    return 0
  fi
  target_repo "$target"; repo="$REPLY"
  target_sha upload_pack "$target"; sha="$REPLY"
  while :; do
    git_attempt "$auth" "$repo" "$sha"
    [[ "$target" == parent && "$LEG_CLASS" == deny ]] || break
    (( attempt < RETRY_ATTEMPTS )) || break
    (( RETRY_SPENT_S + RETRY_SLEEP_S <= RETRY_BUDGET_S )) || break
    deadline_passed && break
    sleep "$RETRY_SLEEP_S"
    RETRY_SPENT_S=$((RETRY_SPENT_S + RETRY_SLEEP_S))
    attempt=$((attempt + 1))
  done
  printf 'FR_S2 read=upload_pack target=%s auth=%s git=%s\n' "$target" "$auth" "$REPLY"
}

leg() { # <shape> <target> <auth>
  if [[ "$1" == upload_pack ]]; then git_leg "$2" "$3"; else http_leg "$1" "$2" "$3"; fi
}

control() { # <id> <shape> <target> <auth> <want class>
  leg "$2" "$3" "$4"
  if [[ "$LEG_CLASS" != "$5" ]]; then
    printf 'FR_S2 control=%s shape=%s failed\n' "$1" "$2"
    CONTROL_FAILED=1
  fi
}

# fr_s2_shape_verdict CONTROL_FAILED WIRING TOKEN_CLASS ANON_CLASS -> REPLY
# The unsafe direction wins: token success + anonymous deny IS the token_delta signature, and the asymmetry
# itself shows the token was carried, so an unproven (or deadline-skipped) wiring never downgrades it. (Except codeload
# with `grant=none`, where both answers are anonymous: measure_shape downgrades that one.) A failed control still does:
# then the shape cannot tell a fork-object read from any read.
fr_s2_shape_verdict() {
  if [[ "$1" == 0 && "$3:$4" == success:deny ]]; then REPLY=token_delta; return 0; fi
  if [[ "$1" != 0 || "$2" != ok || "$3" == inconclusive || "$4" == inconclusive ]]; then REPLY=inconclusive; return 0; fi
  case "$3:$4" in
    success:success) REPLY=no_token_delta ;;
    deny:deny) REPLY=not_readable ;;
    *) REPLY=inconclusive ;;
  esac
}

# fr_s2_reduce VERDICT... -> REDUCED, by precedence token_delta > inconclusive > no_token_delta > not_readable
# (exposure-pessimistic: a shape whose token read the fork object outranks one that read nothing, so a mixed run
# never reports the least-exposure word). An empty list is inconclusive: no measurement is never a result.
fr_s2_reduce() {
  local v has_td=0 has_inc=0 has_nr=0 has_ntd=0
  for v in "$@"; do
    case "$v" in
      token_delta) has_td=1 ;;
      not_readable) has_nr=1 ;;
      no_token_delta) has_ntd=1 ;;
      *) has_inc=1 ;;
    esac
  done
  if (( has_td )); then REDUCED=token_delta
  elif (( has_inc )); then REDUCED=inconclusive
  elif (( has_ntd )); then REDUCED=no_token_delta
  elif (( has_nr )); then REDUCED=not_readable
  else REDUCED=inconclusive
  fi
}

# fr_s2_exclude_upload_pack JUNK_ACCEPTED CONTROL_FAILED SHAPE_SKIPPED TOKEN_CLASS ANON_CLASS -> 0 = exclude
# The accepted junk credential must be the SOLE reason the shape is inconclusive: every control passed, no leg
# was deadline-skipped, and the two parent-path legs alone (wiring taken as ok) read no_token_delta or
# not_readable. A failed control, a skipped or inconclusive leg, or the success:deny signature keeps it in.
fr_s2_exclude_upload_pack() {
  [[ "$1" == 1 && "$2" == 0 && "$3" == 0 ]] || return 1
  fr_s2_shape_verdict 0 ok "$4" "$5"
  [[ "$REPLY" == no_token_delta || "$REPLY" == not_readable ]]
}

CONTROL_FAILED=0
measure_shape() { # <shape>
  local shape="$1" tok anon grant
  CONTROL_FAILED=0
  SHAPE_WIRING=ok
  SHAPE_SKIPPED=0
  JUNK_ACCEPTED=0
  control i "$shape" fork anon success
  control ii "$shape" parent_reachable token success
  if [[ "$shape" == upload_pack ]]; then
    # (ii-w) for git: the same GIT_CONFIG_* path with a deliberately invalid extraheader must be refused.
    # Only GitHub ACCEPTING it (git rc 0) records JUNK_ACCEPTED; a refusal of any other class, or a deadline
    # skip, is an unproven measurement that stays in the run verdict.
    if deadline_passed; then
      printf 'FR_S2 read=upload_pack target=parent_reachable auth=junk skipped=deadline\n'
      SHAPE_SKIPPED=1
      [[ "$SHAPE_WIRING" == unproven ]] || SHAPE_WIRING=skipped
    else
      git_attempt junk "$PARENT_REPO" "$PARENT_HEAD"
      printf 'FR_S2 read=upload_pack target=parent_reachable auth=junk git=%s\n' "$REPLY"
      [[ "$REPLY" == 0:* ]] && JUNK_ACCEPTED=1
      [[ "$REPLY" == *:auth ]] || SHAPE_WIRING=unproven
    fi
  fi
  control iii "$shape" nonexistent token deny
  control iv "$shape" out_of_network token deny
  leg "$shape" parent token; tok="$LEG_CLASS"; grant="$LEG_GRANT"
  leg "$shape" parent anon; anon="$LEG_CLASS"
  SHAPE_TOK="$tok"; SHAPE_ANON="$anon"
  fr_s2_shape_verdict "$CONTROL_FAILED" "$SHAPE_WIRING" "$tok" "$anon"
  if [[ "$shape" == codeload && "$grant" == none && "$REPLY" == token_delta ]]; then REPLY=inconclusive; fi
  SHAPE_VERDICT="$REPLY"
  printf 'FR_S2 shape=%s verdict=%s wiring=%s\n' "$shape" "$SHAPE_VERDICT" "$SHAPE_WIRING"
}

cmd_measure() {
  stage_setup
  stage_fixture
  # The job token served the fixture metadata reads only; no measured leg may pick it up.
  unset JOB_TOKEN FR_S2_JOB_TOKEN GH_TOKEN GITHUB_TOKEN
  stage_mint
  MEASURE_START=$SECONDS
  local shape verdicts=()
  for shape in commit compare blob codeload; do
    measure_shape "$shape"
    verdicts+=("$SHAPE_VERDICT")
  done
  measure_shape upload_pack
  # upload_pack is EXCLUDED from the run verdict on exactly one cause: GitHub accepted the junk credential (the
  # shape cannot prove the token was carried on a public repo) and nothing else made it inconclusive (see
  # fr_s2_exclude_upload_pack). Any other cause is included, so an unmeasured git path is inconclusive, never green.
  if fr_s2_exclude_upload_pack "$JUNK_ACCEPTED" "$CONTROL_FAILED" "$SHAPE_SKIPPED" "$SHAPE_TOK" "$SHAPE_ANON"; then
    printf 'FR_S2 shape=upload_pack excluded=junk_credential_accepted\n'
  else
    verdicts+=("$SHAPE_VERDICT")
  fi
  fr_s2_reduce "${verdicts[@]}"
  printf 'FR_S2 verdict=%s scope=public_pair discharged=false\n' "$REDUCED"
  case "$REDUCED" in
    token_delta) exit 2 ;;
    inconclusive) exit 1 ;;
    *) exit 0 ;;
  esac
}

# Every credential-bearing file measure can leave behind, including after a SIGKILL mid-write: the token copies,
# the PEM, and the leg scratch (a codeload 302 Location in hdr, a body, git stderr and the git dirs).
revoke_wipe_all() {
  wipe "$STATE_DIR/token" "$STATE_DIR/mint.json" "$STATE_DIR"/.token.* "$STATE_DIR"/.pem.* \
    "$STATE_DIR/hdr" "$STATE_DIR/body" "$STATE_DIR/git.err"
  [[ -d "$STATE_DIR/git" ]] && rm -rf -- "${STATE_DIR:?}/git"
  [[ -d "$STATE_DIR/home" ]] && rm -rf -- "${STATE_DIR:?}/home"
  return 0
}

# revoke_retryable CODE HDR_FILE — a transport failure, a 5xx, a 429, or a 403 carrying a rate-limit signal.
revoke_retryable() {
  case "$1" in
    000|5??|429) return 0 ;;
    403) grep -qiE '^(retry-after:|x-ratelimit-remaining:[[:space:]]*0[[:space:]]*$)' "$2" 2>/dev/null ;;
    *) return 1 ;;
  esac
}

# revoke_wait CODE HDR_FILE -> REPLY = seconds before the next attempt: Retry-After (delta seconds); else, for a
# 403/429, the x-ratelimit-reset epoch minus now; else the fixed REVOKE_SLEEP_S.
revoke_wait() {
  local ra reset now
  ra="$(awk 'tolower($1) == "retry-after:" { v = $2 } END { gsub(/\r/, "", v); print v }' "$2" 2>/dev/null)"
  if [[ "$ra" =~ ^[0-9]{1,6}$ ]]; then REPLY=$((10#$ra)); return 0; fi
  if [[ "$1" == 403 || "$1" == 429 ]]; then
    reset="$(awk 'tolower($1) == "x-ratelimit-reset:" { v = $2 } END { gsub(/\r/, "", v); print v }' "$2" 2>/dev/null)"
    if [[ "$reset" =~ ^[0-9]{1,12}$ ]]; then
      now="$(date +%s)"
      REPLY=$(( 10#$reset > now ? 10#$reset - now : 0 ))
      return 0
    fi
  fi
  REPLY="$REVOKE_SLEEP_S"
}

revoke_expires() {
  local e=""
  [[ -f "$STATE_DIR/expires_at" ]] && e="$(head -n 1 "$STATE_DIR/expires_at")"
  [[ "$e" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || e=unknown
  REPLY="$e"
}

cmd_revoke() {
  state_dir_init
  local f code attempt=1 src="" slept=0
  local +x cand=""
  # Source order: the token file (renamed only once its content validated, so complete); then mint.json (parsed
  # JSON, and kept by stage_mint until the token file exists); then a lone .token.*, which may be cut short.
  if token_file_ready; then
    cand="$(< "$STATE_DIR/token")"; src=complete
  fi
  if [[ -z "$cand" && -s "$STATE_DIR/mint.json" ]]; then
    cand="$(jq -j '.token // empty' "$STATE_DIR/mint.json" 2>/dev/null)"; src=complete
  fi
  if [[ -z "$cand" ]]; then
    for f in "$STATE_DIR"/.token.*; do [[ -s "$f" ]] && { cand="$(< "$f")"; src=partial; }; done
  fi
  if [[ -n "$cand" ]]; then
    FR_S2_TOKEN="$cand"
    printf '::add-mask::%s\n' "$FR_S2_TOKEN"
  fi
  cand=""
  if [[ -z "$FR_S2_TOKEN" ]]; then
    if mint_evidence; then
      revoke_expires
      revoke_wipe_all
      printf 'FR_S2 revoke=failed reason=token_unreadable expires_at=%s\n' "$REPLY"
      exit 1
    fi
    revoke_wipe_all
    printf 'FR_S2 revoke=skipped reason=no_token_received\n'
    exit 0
  fi
  # Bounded retry on a transient outcome only (revoke_retryable). The waits (revoke_wait) share one budget, so the
  # worst case is 3 x 20 s + REVOKE_SLEEP_BUDGET_S, inside the step's 2 min. A wait longer than the budget left
  # cannot clear inside this step: the revoke fails at once, loudly, and never overruns.
  while :; do
    code="$(bc_curl fr-s2-probe 'Authorization:Bearer :FR_S2_TOKEN' -- "${CURL_API[@]}" -X DELETE \
      -o /dev/null -D "$STATE_DIR/hdr" -w '%{http_code}' "$API/installation/token")" || true
    norm_code "$code"
    code="$REPLY"
    revoke_retryable "$code" "$STATE_DIR/hdr" || break
    (( attempt < REVOKE_ATTEMPTS )) || break
    revoke_wait "$code" "$STATE_DIR/hdr"
    (( slept + REPLY <= REVOKE_SLEEP_BUDGET_S )) || break
    sleep "$REPLY"
    slept=$((slept + REPLY))
    attempt=$((attempt + 1))
  done
  # Wiped only now, once the outcome is known: no later step can revoke it, and the runner is discarded.
  revoke_wipe_all
  # A 401 for a complete token: GitHub no longer accepts it, so there is nothing left to revoke. A 401 for a
  # possibly truncated .token.* proves nothing about the minted token.
  if [[ "$code" == 204 || ( "$code" == 401 && "$src" == complete ) ]]; then
    wipe "$STATE_DIR/expires_at"
    if [[ "$code" == 204 ]]; then printf 'FR_S2 revoke=ok\n'; else printf 'FR_S2 revoke=ok reason=already_invalid\n'; fi
    exit 0
  fi
  revoke_expires
  printf 'FR_S2 revoke=failed http=%s expires_at=%s\n' "$code" "$REPLY"
  exit 1
}

main() {
  case "${1:-}" in
    measure) cmd_measure ;;
    revoke) cmd_revoke ;;
    *) printf 'FR_S2 setup=usage\n'; exit 64 ;;
  esac
}

# Sourced by plugins/soleur/test/fr-s2-probe.test.sh for its unit rows (verdict table, real-git mirror proof).
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
