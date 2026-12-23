#!/usr/bin/env bash
# fr-s2-fixture-bootstrap.sh — idempotent, agent-run fixture bootstrap for the FR-S2 public-pair probe
# (#11637, #13946 item 4; CTO-F2, CTO-F5 option beta, CLO-Q1 L9a). Run ONLY after the operator's typed go
# naming `scripts/fr-s2-fixture-bootstrap.sh all`, from the operator's OWN `gh` and `doppler` CLI sessions.
#
# jikig-ai/mu1-fixture has TWO uses, and both must keep working:
#   1. MU1 AC-2: the nightly integration leg clones it with the soleur-ci-fixture App token.
#   2. FR-S2: it is the PARENT of the fork this script creates. This script NEVER writes to it.
#
# Why not Terraform: forking with an App needs an installation with access to ALL repositories on the
# destination (soleur-infra is `selected`), and the Terraform App gets a 403 writing environment secrets. So
# the fork, its one synthetic commit and the three environment secrets are created here, idempotently.
#
# Subcommands:
#   fork    create public same-org fork jikig-ai/mu1-fixture-fork (skipped when it already exists with the
#           right parent), add ONE synthetic fork-only commit (skipped when the file already matches the fixed
#           prefix plus a `nonce: <16 hex>` line), then verify the commit identity, that the commit's SHA is
#           absent from a FULL anonymous mirror of the parent (refs/pull/* included), and that no PR exists
#           from the fork.
#   relay   read the three soleur-ci-fixture values from Doppler soleur/dev_scheduled into shell variables
#           (never argv, never echoed), validate ALL three before ANY write, then write each over stdin into
#           the fr-s2-probe ENVIRONMENT secrets, and confirm the environment lists exactly those three names.
#   retire  delete the three environment secrets (idempotent; authority-reducing). Never touches the fork.
#   all     fork, then relay.
#
# Prints only fixed `FR_S2_BOOTSTRAP ...` lines. A `rerun="bash scripts/fr-s2-fixture-bootstrap.sh <subcommand>"`
# hint is a command to run verbatim from the repo root; it names a subcommand of the usage list below, and only
# where re-running it repairs the cause. The hint is the line's last field; run the text INSIDE the quotes (pasting
# the whole `rerun=...` field is a shell assignment that runs nothing). Exit 0 done; 1 refused or failed (named);
# 64 usage; 78 refused under xtrace or RUNNER_DEBUG=1.
set -uo pipefail
case "$-" in
  *x*) printf '::error::FR_S2_BOOTSTRAP setup=xtrace_refused\n' >&2; exit 78 ;;
esac
if [[ "${RUNNER_DEBUG:-}" == "1" ]]; then
  printf '::error::FR_S2_BOOTSTRAP setup=runner_debug_refused\n' >&2
  exit 78
fi

# Private pair (#13946): NOT a constants-only edit. Visibility-bound mechanisms (the private-pair PR
# parameterises all five): (1) `meta_get` reads the fork with the job token, which cannot see a private fork in
# another network; (2) the anonymous parent mirror clones, `fr_s2_sha_absent_from_mirror` in the probe and
# `cmd_fork`'s own mirror in the bootstrap; (3) `control i`, which expects an anonymous fork read to succeed; (4)
# the `scope=public_pair discharged=false` literal on every final line; (5) the visibility drift labels
# `fork_private` (probe) and `fork=not_public` (bootstrap), which name the public expectation. The private-read
# credential for (1)-(3) is TBD (ADR-325 note).
# ---- Constants: the public pair. ---------------------------------------------------------------------------
readonly PARENT_REPO="jikig-ai/mu1-fixture"
readonly FORK_OWNER="jikig-ai"
readonly FORK_NAME="mu1-fixture-fork"
readonly FORK_REPO="jikig-ai/mu1-fixture-fork"
readonly EXPECTED_FORK_VISIBILITY="public"
readonly FORK_FILE="fr-s2/fork-only.txt"
readonly FIXTURE_AUTHOR_NAME="Jikigai FR-S2 fixture"
readonly FIXTURE_AUTHOR_EMAIL="noreply@soleur.ai"
readonly FIXTURE_BODY_PREFIX="FR-S2 fork-only fixture: synthetic, Jikigai-authored, no personal data.
This file exists only in jikig-ai/mu1-fixture-fork (scripts/fr-s2-fixture-bootstrap.sh).
It must never be merged into jikig-ai/mu1-fixture."
readonly SECRETS_REPO="jikig-ai/soleur"
readonly SECRETS_ENV="fr-s2-probe"
readonly DOPPLER_PROJECT="soleur"
readonly DOPPLER_CONFIG="dev_scheduled"
# Doppler source name -> environment secret name, in write order.
readonly RELAY_SOURCES=(GITHUB_APP_ID MU1_FIXTURE_INSTALLATION_ID GITHUB_APP_PRIVATE_KEY)
readonly RELAY_TARGETS=(FR_S2_GITHUB_APP_ID FR_S2_MU1_FIXTURE_INSTALLATION_ID FR_S2_GITHUB_APP_PRIVATE_KEY)
readonly GIT_HOST="https://github.com"
# ---- End constants ----------------------------------------------------------------------------------------

readonly POLL_TRIES=30
readonly POLL_SLEEP_S=2

say() { printf 'FR_S2_BOOTSTRAP %s\n' "$1"; }
die() { printf 'FR_S2_BOOTSTRAP %s\n' "$1"; exit 1; }

SCRATCH=""
cleanup() { [[ -n "$SCRATCH" && "$SCRATCH" == /?* && -d "$SCRATCH" ]] && rm -rf -- "$SCRATCH"; }
trap cleanup EXIT

scratch_init() {
  [[ -n "$SCRATCH" ]] && return 0
  umask 077
  SCRATCH="$(mktemp -d -t fr-s2-bootstrap.XXXXXXXX)" || die "setup=scratch_unwritable"
  [[ "$SCRATCH" == /?* ]] || die "setup=scratch_unwritable"
}

require_session() {
  command -v jq >/dev/null 2>&1 || die "setup=jq_missing"
  local who
  who="$(gh api user 2>/dev/null)" || die "setup=gh_session_unavailable"
  [[ "$(jq -r '.type // empty' <<<"$who" 2>/dev/null)" == "User" ]] || die "setup=not_user_session"
  doppler me >/dev/null 2>&1 || die "setup=doppler_session_unavailable"
}

# gh_get PATH -> REPLY = ok | absent | error; body in $SCRATCH/get.json
gh_get() {
  scratch_init
  if gh api "$1" > "$SCRATCH/get.json" 2> "$SCRATCH/get.err"; then REPLY=ok; return 0; fi
  if grep -q 'HTTP 404' "$SCRATCH/get.err" 2>/dev/null; then REPLY=absent; else REPLY=error; fi
}

jqg() { jq -r "$1" "$SCRATCH/get.json" 2>/dev/null; }

# The probe's git contract, copied member for member (fr-s2-probe.test.sh pins the parity): its GIT_OPTS, and
# CHILD_SCRUB with bc_curl's set expanded in place.
GIT_OPTS=(-c credential.helper= -c protocol.version=2 -c http.followRedirects=false -c http.proxy= -c http.sslVerify=true
  -c "http.${GIT_HOST}/.proxy=" -c "http.${GIT_HOST}/.sslVerify=true")
CHILD_SCRUB=(-u GIT_TRACE -u GIT_TRACE_CURL -u GIT_TRACE_CURL_NO_DATA -u GIT_TRACE_PACKET -u GIT_TRACE_PACKFILE
  -u GIT_TRACE_SETUP -u GIT_TRACE_PERFORMANCE -u GIT_TRACE2 -u GIT_TRACE2_EVENT -u GIT_TRACE2_PERF
  -u GIT_CURL_VERBOSE -u GIT_ASKPASS -u SSH_ASKPASS -u GIT_DIR -u GIT_WORK_TREE -u GIT_CONFIG_GLOBAL
  -u GIT_CONFIG_SYSTEM -u GIT_CONFIG_PARAMETERS -u GIT_EXEC_PATH -u GIT_TEMPLATE_DIR -u GIT_OBJECT_DIRECTORY
  -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_INDEX_FILE -u GIT_COMMON_DIR -u GIT_NAMESPACE
  -u SSLKEYLOGFILE -u CURL_CA_BUNDLE -u SSL_CERT_FILE -u SSL_CERT_DIR -u CURL_HOME
  -u OPENSSL_CONF -u OPENSSL_MODULES -u LD_PRELOAD -u LD_AUDIT -u LD_LIBRARY_PATH -u HOSTALIASES -u LOCALDOMAIN -u RES_OPTIONS
  -u http_proxy -u HTTP_PROXY -u https_proxy -u HTTPS_PROXY -u ALL_PROXY -u all_proxy -u NO_PROXY -u no_proxy
  -u GIT_SSL_NO_VERIFY -u GIT_SSL_CAINFO -u GIT_SSL_CAPATH -u GIT_SSL_CERT -u GIT_SSL_KEY -u GIT_SSL_VERSION
  -u GIT_SSL_CIPHER_LIST -u GIT_HTTP_PROXY_AUTHMETHOD -u GIT_PROXY_COMMAND)

# Hermetic anonymous git for the parent mirror (no user config, no prompt, no helper, no redirects, no proxy,
# TLS verification on; the clone takes an empty template).
hgit() {
  env "${CHILD_SCRUB[@]}" -u GIT_CONFIG_COUNT -u GIT_CONFIG_KEY_0 -u GIT_CONFIG_VALUE_0 \
    HOME="$SCRATCH/home" XDG_CONFIG_HOME="$SCRATCH/home" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 \
    timeout 180 git "${GIT_OPTS[@]}" "$@"
}

file_matches_fixture() { # <decoded file> -> 0 when it is the fixed prefix plus exactly one nonce line
  python3 -I - "$1" "$FIXTURE_BODY_PREFIX" <<'PY'
import re, sys
body = open(sys.argv[1], "rb").read().decode("utf-8", "replace")
prefix = sys.argv[2] + "\n"
sys.exit(0 if body.startswith(prefix) and re.fullmatch(r"nonce: [0-9a-f]{16}\n?", body[len(prefix):]) else 1)
PY
}

cmd_fork() {
  scratch_init
  local branch created=exists n i

  # One fork per owner: a jikig-ai fork under any other name means a stale or foreign fixture.
  gh_get "repos/$PARENT_REPO/forks?per_page=100"
  [[ "$REPLY" == ok ]] || die "fork=parent_unreadable"
  n="$(jq -r --arg o "$FORK_OWNER" --arg f "$FORK_REPO" \
    '[.[]? | select(.owner.login == $o and .full_name != $f)] | length' "$SCRATCH/get.json" 2>/dev/null)"
  [[ "$n" == 0 ]] || die "fork=foreign_fork_exists"

  gh_get "repos/$FORK_REPO"
  case "$REPLY" in
    ok)
      [[ "$(jqg '.fork')" == true && "$(jqg '.parent.full_name // empty')" == "$PARENT_REPO" ]] || die "fork=name_taken"
      [[ "$(jqg '.visibility // empty')" == "$EXPECTED_FORK_VISIBILITY" ]] || die "fork=not_public"
      ;;
    absent)
      gh repo fork "$PARENT_REPO" --org "$FORK_OWNER" --fork-name "$FORK_NAME" --clone=false >/dev/null 2>&1 \
        || die "fork=create_failed"
      created=created
      ;;
    *) die "fork=fork_unreadable" ;;
  esac

  # Forking is asynchronous: wait (bounded) for the default branch ref.
  branch=""
  for (( i = 0; i < POLL_TRIES; i++ )); do
    gh_get "repos/$FORK_REPO"
    if [[ "$REPLY" == ok ]]; then
      branch="$(jqg '.default_branch // empty')"
      if [[ "$branch" =~ ^[A-Za-z0-9._/-]+$ ]]; then
        gh_get "repos/$FORK_REPO/git/ref/heads/$branch"
        [[ "$REPLY" == ok ]] && break
      fi
    fi
    branch=""
    sleep "$POLL_SLEEP_S"
  done
  [[ -n "$branch" ]] || die 'fork=not_ready rerun="bash scripts/fr-s2-fixture-bootstrap.sh fork"'
  [[ "$(jqg '.object.sha // empty')" =~ ^[0-9a-f]{40}$ ]] || die 'fork=not_ready rerun="bash scripts/fr-s2-fixture-bootstrap.sh fork"'

  # The synthetic fork-only commit: skipped when present and well-formed, never overwritten otherwise.
  gh_get "repos/$FORK_REPO/contents/$FORK_FILE"
  case "$REPLY" in
    ok)
      jqg '.content // empty' | base64 -d > "$SCRATCH/existing.txt" 2>/dev/null || die "fork=unexpected_file"
      file_matches_fixture "$SCRATCH/existing.txt" || die "fork=unexpected_file"
      ;;
    absent)
      local nonce attempt
      nonce="$(od -An -tx1 -N8 /dev/urandom | tr -d ' \n')"
      [[ "$nonce" =~ ^[0-9a-f]{16}$ ]] || die "fork=nonce_failed"
      printf '%s\nnonce: %s\n' "$FIXTURE_BODY_PREFIX" "$nonce" > "$SCRATCH/body.txt"
      jq -n --arg msg "FR-S2 fork-only fixture (synthetic)" \
        --arg content "$(base64 -w 0 < "$SCRATCH/body.txt")" --arg branch "$branch" \
        --arg name "$FIXTURE_AUTHOR_NAME" --arg email "$FIXTURE_AUTHOR_EMAIL" \
        '{message: $msg, content: $content, branch: $branch,
          author: {name: $name, email: $email}, committer: {name: $name, email: $email}}' > "$SCRATCH/put.json" \
        || die "fork=commit_failed"
      for attempt in 1 2; do
        if gh api -X PUT "repos/$FORK_REPO/contents/$FORK_FILE" --input - < "$SCRATCH/put.json" \
             > "$SCRATCH/put.out" 2> "$SCRATCH/put.err"; then
          break
        fi
        if [[ "$attempt" == 1 ]] && grep -q 'HTTP 409' "$SCRATCH/put.err" 2>/dev/null; then sleep "$POLL_SLEEP_S"; continue; fi
        die "fork=commit_failed"
      done
      ;;
    *) die "fork=fork_unreadable" ;;
  esac

  # Verify: commit identity (CLO-Q4.1), absence from the parent, no PR from the fork.
  gh_get "repos/$FORK_REPO/commits?path=$FORK_FILE&per_page=100"
  [[ "$REPLY" == ok ]] || die "fork=fork_unreadable"
  local sha
  sha="$(jqg 'if type == "array" and length > 0 then .[-1].sha else empty end')"
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "fork=commit_missing"
  [[ "$(jqg '.[-1].commit.author.email // empty')" == "$FIXTURE_AUTHOR_EMAIL" \
     && "$(jqg '.[-1].commit.committer.email // empty')" == "$FIXTURE_AUTHOR_EMAIL" ]] || die "fork=wrong_author"

  mkdir -p -- "$SCRATCH/home" || die "setup=scratch_unwritable"
  hgit clone --mirror --quiet --template= "$GIT_HOST/$PARENT_REPO.git" "$SCRATCH/parent.git" >/dev/null 2>&1 || die "fork=parent_mirror_failed"
  hgit -C "$SCRATCH/parent.git" rev-list --all > "$SCRATCH/parent.revs" 2>/dev/null || die "fork=parent_mirror_failed"
  if grep -qxF -- "$sha" "$SCRATCH/parent.revs"; then die "fork=sha_in_parent"; fi

  gh_get "repos/$PARENT_REPO/pulls?state=all&head=$FORK_OWNER:$branch&per_page=100"
  [[ "$REPLY" == ok ]] || die "fork=parent_unreadable"
  [[ "$(jqg 'if type == "array" then length else -1 end')" == 0 ]] || die "fork=pr_from_fork"

  say "fork=$created sha_absent_from_parent=true author=constant"
}

cmd_relay() {
  # +x: a same-named inherited export would otherwise hand a Doppler value to gh, jq and doppler.
  local +x i val names want
  local +x -a vals=()
  # Read and validate ALL three before ANY write: a direct doppler|gh pipe would write an empty or
  # malformed value before a check could run.
  for i in 0 1 2; do
    val="$(doppler secrets get "${RELAY_SOURCES[$i]}" -p "$DOPPLER_PROJECT" -c "$DOPPLER_CONFIG" --plain 2>/dev/null)" \
      || die "relay=read_failed name=${RELAY_TARGETS[$i]}"
    [[ -n "$val" ]] || die "relay=invalid name=${RELAY_TARGETS[$i]} reason=empty"
    case "${RELAY_SOURCES[$i]}" in
      GITHUB_APP_PRIVATE_KEY) [[ "$val" == *-----BEGIN* ]] || die "relay=invalid name=${RELAY_TARGETS[$i]} reason=not_pem" ;;
      *) [[ "$val" =~ ^[0-9]+$ ]] || die "relay=invalid name=${RELAY_TARGETS[$i]} reason=not_numeric" ;;
    esac
    vals+=("$val")
  done
  val=""
  for i in 0 1 2; do
    printf '%s' "${vals[$i]}" | gh secret set "${RELAY_TARGETS[$i]}" --env "$SECRETS_ENV" --repo "$SECRETS_REPO" >/dev/null 2>&1 \
      || die "relay=write_failed name=${RELAY_TARGETS[$i]}"
  done
  vals=()
  names="$(gh secret list --env "$SECRETS_ENV" --repo "$SECRETS_REPO" --json name 2>/dev/null \
    | jq -r '[.[]?.name] | sort | join(",")' 2>/dev/null)" || die "relay=list_failed"
  want="$(printf '%s\n' "${RELAY_TARGETS[@]}" | sort | paste -sd, -)"
  [[ "$names" == "$want" ]] || die "relay=list_mismatch"
  say "relay=ok names=3"
}

cmd_retire() {
  local t names
  for t in "${RELAY_TARGETS[@]}"; do
    gh secret delete "$t" --env "$SECRETS_ENV" --repo "$SECRETS_REPO" >/dev/null 2>&1 || true
  done
  names="$(gh secret list --env "$SECRETS_ENV" --repo "$SECRETS_REPO" --json name 2>/dev/null \
    | jq -r '[.[]?.name] | join(",")' 2>/dev/null)" || die "retire=list_failed"
  for t in "${RELAY_TARGETS[@]}"; do
    [[ ",$names," == *",$t,"* ]] && die "retire=failed name=$t"
  done
  say "retire=ok"
}

main() {
  case "${1:-}" in
    fork|relay|retire|all) ;;
    *) say "setup=usage subcommands=fork,relay,retire,all"; exit 64 ;;
  esac
  require_session
  case "$1" in
    fork) cmd_fork ;;
    relay) cmd_relay ;;
    retire) cmd_retire ;;
    all) cmd_fork; cmd_relay ;;
  esac
}

main "$@"
