#!/usr/bin/env bash
# buildkit-cache-ab.sh — BuildKit cache A/B for the web-platform `cli-tools` stage, run by an
# operator before rotating the BuildKit pin.
#
# Builds HEAD's `--target cli-tools` twice, each time on a fresh docker-container builder
# running its own BuildKit image, with --cache-from the GHCR `:latest` image (resolved ONCE to a
# digest), and compares which steps came from cache and which layers came out:
#
#   --buildkit-control <img> --buildkit-treatment <img>
#                                      the current pin and the candidate pin. Each must be
#                                      moby/buildkit (registry-less, docker.io/ or
#                                      mirror.gcr.io/), digest-pinned.
#   --scratch <parent>                 PARENT directory for the run's scratch dir
#                                      (default $HOME/.cache). The script creates one
#                                      buildkit-cache-ab.XXXXXX dir there and deletes only it.
#
# Exit codes: 0 PASS · 1 FAIL · 2 INCONCLUSIVE · 3 preflight / environment / error.
#   PASS          identical CACHED step sets (every `RUN npm install -g` step of cli-tools
#                 among them) and identical layer digests.
#   INCONCLUSIVE  the control arm imported the cache cleanly and still missed it, or a
#                 build timed out.
#   3             includes a cache-import auth/fetch error, a log with no
#                 "importing cache manifest from" line (a broken --cache-from is an ERROR,
#                 never an INCONCLUSIVE), an xtrace run, and ANY unexpected command failure
#                 (the ERR trap maps it to 3, so it can never read as FAIL or INCONCLUSIVE).
#
# Credentials: the script NEVER runs `docker login` (an empty DOCKER_CONFIG lets docker pick
# the OS keyring as its default store, which would overwrite an existing ghcr.io credential
# and outlive the scratch dir). It points DOCKER_CONFIG at a throwaway config whose only entry
# is a ghcr.io-only credential helper; the helper asks `gh` for the token on every request and
# writes nothing. The buildkitd in each arm can ask that helper for the token, so only
# moby/buildkit images are accepted. Never --push, never --cache-to. Operator-run only: it
# refuses CI.
#
# Plan: knowledge-base/project/plans/archive/20261217-092748-2026-12-16-ci-eliminate-unauthenticated-docker-hub-pulls-plan.md
# (Phase 4b). Tests: apps/web-platform/scripts/buildkit-cache-ab.test.sh.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script hands a live GitHub token to docker and -x would print it (see #7797)\n' >&2; exit 3 ;;
esac
set -Eeuo pipefail

readonly CACHE_REPO="ghcr.io/jikig-ai/soleur-web-platform"
readonly IMPORT_MARK="importing cache manifest from $CACHE_REPO"
readonly HELPER_NAME="soleurab"
readonly BUILD_TIMEOUT="45m"
readonly IMG_RE='^((docker\.io|mirror\.gcr\.io)/)?moby/buildkit(:[A-Za-z0-9._-]+)?@sha256:[0-9a-f]{64}$'
readonly DIGEST_RE='^sha256:[0-9a-f]{64}$'
readonly NEXT_STEP="re-run; if it persists, keep the current pin and investigate the cache import"
readonly INCONCLUSIVE_MSG="VERDICT: INCONCLUSIVE: the control arm imported ghcr :latest and still missed it; next: $NEXT_STEP"

log() { printf 'buildkit-cache-ab: %s\n' "$*" >&2; }
die() { printf 'buildkit-cache-ab: ERROR: %s\n' "$*" >&2; exit 3; }
# Under set -e a failing command would exit with ITS OWN code (tar's 2 would read as
# INCONCLUSIVE, a 1 as FAIL). set -E + this trap turn every unexpected failure into exit 3;
# commands tested by if / || / && never reach it.
# shellcheck disable=SC2329  # invoked by the ERR trap below
on_err() { die "unexpected failure (rc $1) at line $2: $3"; }
trap 'on_err "$?" "$LINENO" "$BASH_COMMAND"' ERR
usage() {
  cat <<'USAGE'
usage: buildkit-cache-ab.sh --buildkit-control <img@sha256:...> --buildkit-treatment <img@sha256:...> [--scratch <parent>]
  Both images: moby/buildkit, registry-less, docker.io/ or mirror.gcr.io/, digest-pinned.
exit codes: 0 PASS · 1 FAIL · 2 INCONCLUSIVE (re-run) · 3 preflight / environment / unexpected error
USAGE
}
usage_err() { printf 'buildkit-cache-ab: ERROR: %s\n' "$1" >&2; usage >&2; exit 3; }

# --- Refuse CI before anything else: the suite runs in CI legs and must never reach a real
# docker or gh through this script.
if [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
  die "refusing to run in CI (CI or GITHUB_ACTIONS is set): this A/B is operator-run only"
fi

# --- Arguments --------------------------------------------------------------------------------
BK_CONTROL=""
BK_TREATMENT=""
SCRATCH_PARENT="${HOME:-}/.cache"
while (($#)); do
  case "$1" in
    --buildkit-control|--buildkit-treatment|--scratch)
      if (($# < 2)) || [[ -z "$2" || "$2" == --* ]]; then usage_err "$1 needs a value"; fi
      case "$1" in
        --buildkit-control) BK_CONTROL="$2" ;;
        --buildkit-treatment) BK_TREATMENT="$2" ;;
        --scratch) SCRATCH_PARENT="$2" ;;
      esac
      shift 2
      ;;
    -h|--help) usage; exit 0 ;;
    *) usage_err "unknown argument: $1" ;;
  esac
done

if [[ -z "$BK_CONTROL" && -z "$BK_TREATMENT" ]]; then
  usage_err "name both images: --buildkit-control and --buildkit-treatment"
elif [[ -z "$BK_TREATMENT" ]]; then
  usage_err "--buildkit-control needs --buildkit-treatment"
elif [[ -z "$BK_CONTROL" ]]; then
  usage_err "--buildkit-treatment needs --buildkit-control"
fi
# Refuse here, with exit 3, every parent assert_fixture_dir would refuse later (with its exit 2).
case "$SCRATCH_PARENT" in
  /|//|/.|*/../*|*/..|/proc/*|/sys/*|/dev/*) usage_err "--scratch parent $SCRATCH_PARENT is not usable (root, '..', or a synthetic / RAM filesystem)" ;;
  /*) : ;;
  *) usage_err "--scratch parent must be an absolute path (got: $SCRATCH_PARENT)" ;;
esac
[[ -d "$SCRATCH_PARENT" ]] || usage_err "--scratch parent must be an existing directory (got: $SCRATCH_PARENT)"

for tool in docker gh git jq tar df awk sort cmp; do
  command -v "$tool" >/dev/null 2>&1 || die "missing tool: $tool"
done
# GNU timeout: Homebrew coreutils installs it as gtimeout unless gnubin is on PATH.
if command -v timeout >/dev/null 2>&1; then
  TIMEOUT_BIN="timeout"
elif command -v gtimeout >/dev/null 2>&1; then
  TIMEOUT_BIN="gtimeout"
else
  die "missing tool: timeout (GNU coreutils; on macOS 'brew install coreutils' provides it as gtimeout)"
fi

# --- Images and HEAD (read-only; nothing created yet) ------------------------------------------
[[ "$BK_CONTROL" != "$BK_TREATMENT" ]] || die "--buildkit-control and --buildkit-treatment are the same image"
for img in "$BK_CONTROL" "$BK_TREATMENT"; do
  [[ "$img" =~ $IMG_RE ]] \
    || die "BuildKit image must be moby/buildkit (registry-less, docker.io/ or mirror.gcr.io/) and digest-pinned (<name>[:tag]@sha256:<64 hex>): $img"
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rc=0
REPO_ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)" || rc=$?
if ((rc != 0)) || [[ "$REPO_ROOT" != /* ]]; then die "cannot locate the repository root from $SCRIPT_DIR"; fi
rc=0
HEAD_COMMIT="$(git -C "$REPO_ROOT" rev-parse --verify --quiet 'HEAD^{commit}')" || rc=$?
((rc == 0)) || die "HEAD does not resolve to a commit"

# Every write under $SCRATCH is guarded by the repo's canonical absolute-path assertion (the
# fixture-relative-assert scanner recognises only this helper). The --scratch checks above make
# its exit 2 unreachable. The body below is the CANONICAL copy, asserted byte-for-byte against
# every other copy by plugins/soleur/test/fixture-dir-operand-assert.test.sh. Do not reword it in one file only. #7652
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

# --- Cleanup, installed before anything is created --------------------------------------------
SCRATCH=""
BUILD_PID=""
BUILDERS=()
CLEANED=0
# shellcheck disable=SC2329  # invoked by the EXIT trap below
cleanup() {
  local rc=$? b
  trap '' INT TERM HUP
  trap - ERR   # best-effort from here: a failed kill / rm must not re-enter die
  if ((CLEANED)); then return "$rc"; fi
  CLEANED=1
  set +e
  log "cleanup"
  if [[ -n "$BUILD_PID" ]]; then
    kill -TERM "$BUILD_PID" 2>/dev/null
    wait "$BUILD_PID" 2>/dev/null
    BUILD_PID=""
  fi
  # Builders FIRST: buildx keeps their metadata under $DOCKER_CONFIG/buildx, inside $SCRATCH.
  # ${arr[@]+...}: an empty array under set -u is an unbound-variable error on bash < 4.4.
  for b in ${BUILDERS[@]+"${BUILDERS[@]}"}; do
    if [[ -n "$b" ]]; then
      if ! docker buildx rm -f "$b" >/dev/null 2>&1; then log "WARN: could not remove builder $b"; fi
    fi
  done
  if [[ -n "${SCRATCH:-}" && "$SCRATCH" == */buildkit-cache-ab.* ]]; then rm -rf -- "$SCRATCH"; fi
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

umask 077
rc=0
SCRATCH="$(mktemp -d "$SCRATCH_PARENT/buildkit-cache-ab.XXXXXX")" || rc=$?
((rc == 0)) && [[ -d "$SCRATCH" ]] || die "cannot create a scratch dir under $SCRATCH_PARENT"
assert_fixture_dir "$SCRATCH"
printf 'scratch: %s\n' "$SCRATCH"

# --- Isolation: capture the daemon endpoint, then switch to a throwaway DOCKER_CONFIG ----------
ORIG_DOCKER_CONFIG="${DOCKER_CONFIG:-${HOME:-}/.docker}"
rc=0
host="$(docker context inspect --format '{{.Endpoints.docker.Host}}')" || rc=$?
if ((rc != 0)) || [[ -z "$host" ]]; then die "cannot read the current docker context's endpoint"; fi
export DOCKER_HOST="$host"
rc=0
BX_VERSION="$(docker buildx version 2>&1)" || rc=$?
if ((rc != 0)) || [[ -z "$BX_VERSION" ]]; then die "docker buildx version failed"; fi

mkdir "$SCRATCH/docker-config" "$SCRATCH/bin"
printf '{"credHelpers":{"ghcr.io":"%s"}}\n' "$HELPER_NAME" >"$SCRATCH/docker-config/config.json"
# buildx may live in the user plugin dir, which DOCKER_CONFIG relocates; link it, never copy.
if [[ -d "$ORIG_DOCKER_CONFIG/cli-plugins" ]]; then
  ln -s "$ORIG_DOCKER_CONFIG/cli-plugins" "$SCRATCH/docker-config/cli-plugins"
fi
cat >"$SCRATCH/bin/docker-credential-$HELPER_NAME" <<'HELPER'
#!/usr/bin/env bash
# ghcr.io-only docker credential helper written by buildkit-cache-ab.sh. Stores nothing.
case "$-" in
  *x*) exit 1 ;;
esac
set -euo pipefail
case "${1:-}" in
  get)
    server=""
    IFS= read -r server || [[ -n "$server" ]] || exit 1
    case "$server" in
      ghcr.io|https://ghcr.io|https://ghcr.io/) ;;
      *) printf 'credentials not found in native keychain\n'; exit 1 ;;
    esac
    tok="$(gh auth token)" || exit 1
    [[ "$tok" =~ ^[A-Za-z0-9_]+$ ]] || exit 1
    printf '{"ServerURL":"ghcr.io","Username":"x","Secret":"%s"}\n' "$tok"
    ;;
  store|erase) cat >/dev/null; exit 0 ;;
  list) printf '{}\n' ;;
  *) exit 1 ;;
esac
HELPER
chmod 700 "$SCRATCH/bin/docker-credential-$HELPER_NAME"
export DOCKER_CONFIG="$SCRATCH/docker-config"
export PATH="$SCRATCH/bin:$PATH"

assert_isolated_config() {
  jq -e '(.credsStore // "") == "" and (.auths // {}) == {}' "$DOCKER_CONFIG/config.json" >/dev/null \
    || die "the isolated DOCKER_CONFIG gained a credsStore or auths entry"
}
assert_isolated_config
rc=0
bx_after="$(docker buildx version 2>&1)" || rc=$?
if ((rc != 0)) || [[ "$bx_after" != "$BX_VERSION" ]]; then
  die "docker buildx version changed under the isolated DOCKER_CONFIG (before: $BX_VERSION; after: ${bx_after:-<failed>})"
fi

# --- gh token scope (the scopes are printed, the token never) ---------------------------------
rc=0
gh_head="$(gh api -i /user)" || rc=$?
((rc == 0)) || die "gh api -i /user failed: is gh logged in?"
scopes="$(printf '%s\n' "$gh_head" \
  | awk 'tolower($0) ~ /^x-oauth-scopes:/ { sub(/^[^:]*:[ \t]*/, ""); sub(/\r$/, ""); print; exit }')"
printf 'gh token scopes: %s\n' "${scopes:-<none>}"
if [[ ",${scopes// /}," != *,read:packages,* ]]; then
  die "the gh token lacks read:packages (run: gh auth refresh -h github.com -s read:packages)"
fi

# --- Preflight: resolve :latest ONCE, size it, check free space --------------------------------
rc=0
latest_json="$(docker buildx imagetools inspect --format '{{json .Manifest}}' "$CACHE_REPO:latest" 2>"$SCRATCH/imagetools.err")" || rc=$?
if ((rc != 0)); then
  cat "$SCRATCH/imagetools.err" >&2
  die "cannot resolve $CACHE_REPO:latest (registry auth or fetch error)"
fi
rc=0
LATEST_DIGEST="$(jq -er '.digest' <<<"$latest_json")" || rc=$?
if ((rc != 0)) || [[ ! "$LATEST_DIGEST" =~ $DIGEST_RE ]]; then die "no digest in the $CACHE_REPO:latest descriptor"; fi
rc=0
plat_digest="$(jq -er 'if .manifests then ([.manifests[] | select(.platform.os == "linux" and .platform.architecture == "amd64")][0].digest) else .digest end' <<<"$latest_json")" || rc=$?
if ((rc != 0)) || [[ ! "$plat_digest" =~ $DIGEST_RE ]]; then die "no linux/amd64 manifest under $CACHE_REPO:latest"; fi
rc=0
plat_raw="$(docker buildx imagetools inspect --raw "$CACHE_REPO@$plat_digest")" || rc=$?
((rc == 0)) || die "cannot fetch the $CACHE_REPO@$plat_digest manifest"
rc=0
layer_bytes="$(jq -er '[.layers[].size] | add' <<<"$plat_raw")" || rc=$?
if ((rc != 0)) || [[ ! "$layer_bytes" =~ ^[0-9]+$ ]] || ((layer_bytes == 0)); then
  die "cannot sum the layer sizes of $CACHE_REPO@$plat_digest"
fi
CACHE_REF="$CACHE_REPO@$LATEST_DIGEST"
printf 'cache-from: %s (:latest resolved once)\n' "$CACHE_REF"

rc=0
docker_root="$(docker info --format '{{.DockerRootDir}}')" || rc=$?
if ((rc != 0)) || [[ "$docker_root" != /* || ! -d "$docker_root" ]]; then
  die "docker root dir '${docker_root:-}' is not a local directory; cannot check its free space"
fi
avail_kib() { df -Pk -- "$1" | awk 'NR == 2 { print $4 }'; }
need_kib=$(( (3 * layer_bytes + 1023) / 1024 ))
rc=0
scratch_kib="$(avail_kib "$SCRATCH")" || rc=$?
((rc == 0)) && [[ "$scratch_kib" =~ ^[0-9]+$ ]] || die "cannot read free space on $SCRATCH"
rc=0
root_kib="$(avail_kib "$docker_root")" || rc=$?
((rc == 0)) && [[ "$root_kib" =~ ^[0-9]+$ ]] || die "cannot read free space on $docker_root"
printf 'free space: scratch=%s KiB, docker root=%s KiB, needed=%s KiB (3x the %s-byte :latest layers)\n' \
  "$scratch_kib" "$root_kib" "$need_kib" "$layer_bytes"
if ((scratch_kib < need_kib || root_kib < need_kib)); then die "not enough free space for the A/B"; fi

# --- Contexts: committed trees only, via git archive -------------------------------------------
dirty="$(git -C "$REPO_ROOT" status --porcelain -- apps/web-platform)"
if [[ -n "$dirty" ]]; then log "WARN: uncommitted changes under apps/web-platform are NOT in the treatment context (HEAD)"; fi
# Both arms build the same HEAD tree; any failure here reaches the ERR trap (exit 3).
CTX="$SCRATCH/ctx"
mkdir "$CTX"
git -C "$REPO_ROOT" archive "$HEAD_COMMIT" apps/web-platform | tar -x -C "$CTX"
[[ -f "$CTX/apps/web-platform/Dockerfile" ]] || die "no apps/web-platform/Dockerfile at HEAD"
NPM_G_EXPECTED="$(awk 'toupper($1) == "FROM" { in_stage = (tolower($NF) == "cli-tools"); next }
  in_stage && /^RUN npm install -g / { n++ } END { print n + 0 }' "$CTX/apps/web-platform/Dockerfile")"
((NPM_G_EXPECTED > 0)) || die "the HEAD Dockerfile has no 'RUN npm install -g' step in stage cli-tools: the A/B would measure nothing"

# --- Per-arm build -----------------------------------------------------------------------------
new_builder() { # <arm> <buildkit image>; sets CUR_BUILDER
  local name="buildkit-cache-ab-$1-$$-$RANDOM"
  BUILDERS+=("$name")
  docker buildx create --name "$name" --driver docker-container --driver-opt "image=$2" >/dev/null \
    || die "docker buildx create failed for the $1 arm"
  CUR_BUILDER="$name"
}
drop_builders() {
  local b
  for b in ${BUILDERS[@]+"${BUILDERS[@]}"}; do
    docker buildx rm -f "$b" >/dev/null || die "docker buildx rm failed for $b"
  done
  BUILDERS=()
}
run_build() { # <arm> <builder>; sets BUILD_RC. Backgrounded + wait, so a signal reaches the trap now.
  local log_file="$SCRATCH/$1.log"
  assert_fixture_dir "$log_file"
  printf 'building the %s arm (log: %s)\n' "$1" "$log_file"
  "$TIMEOUT_BIN" --foreground --kill-after=30s "$BUILD_TIMEOUT" docker buildx build --builder "$2" \
    --progress plain --target cli-tools --cache-from "type=registry,ref=$CACHE_REF" \
    --output "type=oci,dest=$SCRATCH/$1,tar=false" "$CTX/apps/web-platform" \
    >"$log_file" 2>&1 &
  BUILD_PID=$!
  BUILD_RC=0
  wait "$BUILD_PID" || BUILD_RC=$?
  BUILD_PID=""
}
import_status() { # <log> -> ok | missing | error
  # 401/403 only as a standalone HTTP status token: a digest or byte count that merely
  # contains the digits (sha256:...0401..., 1401kB) is not an auth error.
  awk -v mark="$IMPORT_MARK" -v repo="$CACHE_REPO" '
    function http_denied(s) { return s ~ /(^|[^0-9A-Za-z])40[13]([^0-9A-Za-z]|$)/ }
    /^#[0-9]+ / && substr($0, length($1) + 2, length(mark)) == mark { ids[$1] = 1; seen = 1; next }
    ($1 in ids) && (http_denied($0) || /[Ff]ailed to|ERROR|[Ff]orbidden/) { bad = 1 }
    index($0, repo) && (http_denied($0) || /[Uu]nauthorized|[Ff]orbidden|denied/) { bad = 1 }
    END { print (bad ? "error" : (seen ? "ok" : "missing")) }' "$1"
}
cached_set() { # <log> -> sorted CACHED step descriptions, FROM / [internal] excluded
  awk '/^#[0-9]+ \[/ { d[$1] = $0 } /^#[0-9]+ CACHED/ { if ($1 in d) print d[$1] }' "$1" \
    | { grep -vE '\] FROM |\[internal\]' || true; } | sed -E 's/^#[0-9]+ //' | sort -u
}
npm_g_cached() { # <cached-set file> -> count of cli-tools npm install -g steps
  awk '/^\[cli-tools [0-9]+\/[0-9]+\] RUN npm install -g / { n++ } END { print n + 0 }' "$1"
}
oci_layers() { # <oci layout dir> -> layer digests of the image manifest (attestations skipped)
  local d blob
  d="$(jq -er '.manifests[0].digest' "$1/index.json")" || return 1
  [[ "$d" =~ $DIGEST_RE ]] || return 1
  blob="$1/blobs/sha256/${d#sha256:}"
  if jq -e '.manifests != null' "$blob" >/dev/null; then
    d="$(jq -er '[.manifests[] | select((.annotations["vnd.docker.reference.type"] // "") != "attestation-manifest")][0].digest' "$blob")" || return 1
    [[ "$d" =~ $DIGEST_RE ]] || return 1
    blob="$1/blobs/sha256/${d#sha256:}"
  fi
  # -r, not -er: an empty .layers prints nothing and exits 0, so check_arm's "has no layers"
  # refusal (not this parse error) names it; a missing .layers still fails here.
  jq -r '.layers[].digest' "$blob"
}
check_arm() { # <arm>: timeout -> 2, build error / broken cache import -> 3
  local st
  assert_fixture_dir "$SCRATCH"
  if ((BUILD_RC == 124 || BUILD_RC == 137)); then
    printf 'VERDICT: INCONCLUSIVE: the %s arm timed out after %s; next: re-run; if it persists, keep the current pin and investigate the build\n' \
      "$1" "$BUILD_TIMEOUT"
    exit 2
  fi
  if ((BUILD_RC != 0)); then
    tail -n 20 "$SCRATCH/$1.log" >&2
    die "the $1 build failed (rc=$BUILD_RC)"
  fi
  st="$(import_status "$SCRATCH/$1.log")"
  case "$st" in
    ok) : ;;
    missing) die "the $1 log has no '$IMPORT_MARK' line: --cache-from never ran" ;;
    *) die "the $1 arm's cache import from $CACHE_REPO failed (auth or fetch error)" ;;
  esac
  cached_set "$SCRATCH/$1.log" >"$SCRATCH/$1.cached"
  oci_layers "$SCRATCH/$1" >"$SCRATCH/$1.layers" || die "cannot read the $1 arm's OCI layout"
  [[ -s "$SCRATCH/$1.layers" ]] || die "the $1 arm's image has no layers: the A/B would measure nothing"
}

new_builder control "$BK_CONTROL"
run_build control "$CUR_BUILDER"
check_arm control
# Each count is computed in its OWN statement, never inside an if / (( )) condition: a failing
# command substitution in a condition skips the ERR trap and reads as false. Here it exits 3.
n_npm_control="$(npm_g_cached "$SCRATCH/control.cached")"
[[ "$n_npm_control" =~ ^[0-9]+$ ]] || die "the control arm's npm -g CACHED count is not an integer: '$n_npm_control'"
if ((n_npm_control != NPM_G_EXPECTED)); then
  printf '%s\n' "$INCONCLUSIVE_MSG"
  exit 2
fi
drop_builders

new_builder treatment "$BK_TREATMENT"
run_build treatment "$CUR_BUILDER"
check_arm treatment
assert_isolated_config

# --- Verdict -----------------------------------------------------------------------------------
reasons=()
if ! cmp -s "$SCRATCH/control.cached" "$SCRATCH/treatment.cached"; then reasons+=("CACHED sets differ"); fi
n_npm_treatment="$(npm_g_cached "$SCRATCH/treatment.cached")"
[[ "$n_npm_treatment" =~ ^[0-9]+$ ]] || die "the treatment arm's npm -g CACHED count is not an integer: '$n_npm_treatment'"
if ((n_npm_treatment != NPM_G_EXPECTED)); then
  reasons+=("treatment did not take every cli-tools 'RUN npm install -g' step ($NPM_G_EXPECTED) from cache")
fi
if ! cmp -s "$SCRATCH/control.layers" "$SCRATCH/treatment.layers"; then reasons+=("layer digests differ"); fi

print_list() { # <title> <file>
  local n # own statement: a failed substitution in printf's argv would print an empty count, not exit 3
  n="$(awk 'END { print NR }' "$2")"
  printf -- '-- %s (%s) --\n' "$1" "$n"
  cat "$2"
}
printf '```text\n'
printf 'buildkit-cache-ab: BuildKit A/B of HEAD %s, cache-from %s\n' "$HEAD_COMMIT" "$CACHE_REF"
printf 'control:   buildkit %s\n' "$BK_CONTROL"
printf 'treatment: buildkit %s\n' "$BK_TREATMENT"
printf 'buildx: %s\n' "$BX_VERSION"
print_list "control CACHED" "$SCRATCH/control.cached"
print_list "treatment CACHED" "$SCRATCH/treatment.cached"
print_list "control layers" "$SCRATCH/control.layers"
print_list "treatment layers" "$SCRATCH/treatment.layers"
if ((${#reasons[@]} == 0)); then
  printf 'VERDICT: PASS\n```\n'
  exit 0
fi
printf 'VERDICT: FAIL: %s\n' "${reasons[0]}"
for r in "${reasons[@]:1}"; do printf '  also: %s\n' "$r"; done
printf 'next: keep the current BuildKit pin; do not rotate to the treatment image until the lists above match\n'
printf '```\n'
exit 1
