#!/usr/bin/env bash
# Tests for buildkit-cache-ab.sh — the pre-merge BuildKit cache A/B (#14288, plan Phase 4b).
#
# Run via:  bash apps/web-platform/scripts/buildkit-cache-ab.test.sh
# Runs in the CI `test-scripts` shard via the apps/web-platform/scripts/*.test.sh glob in
# scripts/test-all.sh. It NEVER reaches a real docker or gh: both are strict-argv stubs on PATH.
# Any argv a stub does not model exits 64 and lands in a refusal log the suite asserts empty, so
# an unexpected call (a `docker login`, a `--push`, a dropped selector) turns the suite RED.
#
# The script under test is COPIED into a synthesized git fixture (cq-test-fixtures-synthesized-only):
# it locates the repository from its own path, and the fixture carries a two-commit
# apps/web-platform tree (control = refs/remotes/origin/main, treatment = HEAD) plus the one
# workflow line the script reads its BuildKit pin from. The token the gh stub hands out is the
# sentinel below; the suite asserts it never appears in stdout, stderr, an arm log or the scratch
# dir (the docker stub scans the scratch dir before every `buildx rm`, i.e. before deletion).
#
# Cases (plan minimum set): 1 PASS (dockerfile and buildkit axes) · 2 FAIL x2 · 3 INCONCLUSIVE
# (control miss, stub rc 124) · 4 exit 3 (no read:packages, low disk, buildx version failing or
# drifting, CI / GITHUB_ACTIONS, cache-import 401 in preflight and in the build log, no import line)
# · 5 isolation (after every case) · 6 INT and TERM on a FIFO-synchronised long build · 7 argument
# validation · 8 selector mutants refused by the stubs.

set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT_SRC="$SCRIPT_DIR/buildkit-cache-ab.sh"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
[[ -f "$SUT_SRC" ]] || { echo "ERROR: $SUT_SRC not found" >&2; exit 1; }
# shellcheck source=/dev/null
source "$REPO_ROOT/plugins/soleur/test/lib/git-fixture-env.sh"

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

T="$(mktemp -d -t bkcacheab.XXXXXXXX)" || { echo "harness: mktemp -d failed" >&2; exit 2; }
assert_fixture_dir "$T"
trap 'rm -rf -- "$T"' EXIT
git_fixture_env "$T" || { echo "harness: git_fixture_env refused $T" >&2; exit 2; }

unset GH_TOKEN GITHUB_TOKEN CI GITHUB_ACTIONS DOCKER_CONFIG DOCKER_HOST

PASS=0
FAIL=0
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
pass() { echo "  pass: $1"; PASS=$((PASS + 1)); }
check() { # <description> <command...>
  local d="$1"; shift
  if "$@"; then pass "$d"; else fail "$d"; fi
}

SENTINEL="ghs_SENTINEL_ab_14288"
hex() { printf '%064x' "$1"; }
LATEST="sha256:$(hex 4096)"
PLAT="sha256:$(hex 4097)"
BK_PIN="mirror.gcr.io/moby/buildkit:v0.0.0-fixture@sha256:$(hex 77)"
BK_ALT="mirror.gcr.io/moby/buildkit:v0.0.1-fixture@sha256:$(hex 78)"
FIXTURE_HOST="unix:///fixture/docker.sock"

# --- Fixture repository ------------------------------------------------------------------------
FIX="$T/repo"
mkdir -p "$FIX/apps/web-platform/scripts" "$FIX/.github/workflows"
assert_fixture_dir "$FIX"
write_dockerfile() { # <base image prefix>
  cat >"$FIX/apps/web-platform/Dockerfile" <<DOCKERFILE
# synthesized fixture
FROM ${1}fixture/base:1@sha256:$(hex 1) AS deps
RUN npm ci
FROM ${1}fixture/base:1@sha256:$(hex 1) AS cli-tools
RUN npm install -g fixture-cli-a@1.0.0
RUN npm install -g fixture-cli-b@2.0.0 --ignore-scripts
RUN npm install -g fixture-cli-c@3.0.0 --ignore-scripts
RUN apt-get update
FROM cli-tools AS runner
RUN npm install -g not-in-cli-tools@9.9.9
DOCKERFILE
}
write_dockerfile ""
printf 'jobs:\n  b:\n    steps:\n      - with:\n          driver-opts: image=%s\n' "$BK_PIN" \
  >"$FIX/.github/workflows/reusable-release.yml"
cp "$SUT_SRC" "$FIX/apps/web-platform/scripts/buildkit-cache-ab.sh"
git -C "$FIX" init -q -b main || { echo "harness: git init failed" >&2; exit 2; }
if ! { git -C "$FIX" add -A && git -C "$FIX" commit -q -m control; }; then echo "harness: control commit failed" >&2; exit 2; fi
git -C "$FIX" update-ref refs/remotes/origin/main HEAD || { echo "harness: update-ref failed" >&2; exit 2; }
write_dockerfile "mirror.gcr.io/"
if ! { git -C "$FIX" add -A && git -C "$FIX" commit -q -m treatment; }; then echo "harness: treatment commit failed" >&2; exit 2; fi
SUT="$FIX/apps/web-platform/scripts/buildkit-cache-ab.sh"

# --- Stubs -------------------------------------------------------------------------------------
mkdir -p "$T/bin"
cat >"$T/bin/gh" <<'GHSTUB'
#!/usr/bin/env bash
set -uo pipefail
printf 'gh %s\n' "$*" >>"$AB_OBS"
refuse() { printf 'gh %s (%s)\n' "$*" "$REASON" >>"$AB_REFUSALS"; exit 64; }
REASON="unmodeled argv"
if [[ -n "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]]; then REASON="GH_TOKEN/GITHUB_TOKEN set"; refuse "$@"; fi
if [[ $# -eq 3 && "$1" == api && "$2" == -i && "$3" == /user ]]; then
  printf 'HTTP/2.0 200 OK\r\nX-Oauth-Scopes: %s\r\nContent-Type: application/json\r\n\r\n{"login":"fixture"}\n' "$AB_SCOPES"
  exit 0
fi
if [[ $# -eq 2 && "$1" == auth && "$2" == token ]]; then
  printf '%s\n' ghs_SENTINEL_ab_14288
  exit 0
fi
refuse "$@"
GHSTUB

cat >"$T/bin/docker" <<'DOCKERSTUB'
#!/usr/bin/env bash
set -uo pipefail
SENT=ghs_SENTINEL_ab_14288
REPO=ghcr.io/jikig-ai/soleur-web-platform
printf 'docker %s\n' "$*" >>"$AB_OBS"
REASON="unmodeled argv"
refuse() { printf 'docker %s (%s)\n' "$*" "$REASON" >>"$AB_REFUSALS"; exit 64; }
obs() { printf '  > %s\n' "$*" >>"$AB_OBS"; }
hex() { printf '%064x' "$1"; }
ARGV=("$@")
scratch=""
isolated() { # the post-switch environment: scratch DOCKER_CONFIG holding ONLY the helper entry
  [[ "${DOCKER_HOST:-}" == "$AB_DOCKER_HOST" ]] || { REASON="DOCKER_HOST not exported"; return 1; }
  [[ "${DOCKER_CONFIG:-}" == "$AB_SCRATCH_PARENT"/buildkit-cache-ab.*/docker-config ]] \
    || { REASON="DOCKER_CONFIG not isolated"; return 1; }
  [[ "$(cat "$DOCKER_CONFIG/config.json")" == '{"credHelpers":{"ghcr.io":"soleurab"}}' ]] \
    || { REASON="isolated config.json changed"; return 1; }
  scratch="${DOCKER_CONFIG%/docker-config}"
}
cred_check() { # exercise the helper the way docker does; never record the secret
  local name out
  name="$(jq -r '.credHelpers["ghcr.io"]' "$DOCKER_CONFIG/config.json")"
  out="$(printf 'ghcr.io' | "docker-credential-$name" get)" || { obs "helper-get=BAD rc"; return 0; }
  if jq -e --arg s "$SENT" '.ServerURL == "ghcr.io" and .Username == "x" and .Secret == $s' <<<"$out" >/dev/null; then
    obs "helper-get=ok"
  else
    obs "helper-get=BAD shape"
  fi
  if printf 'index.docker.io' | "docker-credential-$name" get >/dev/null 2>&1; then
    obs "helper-refuse-other=BAD"
  else
    obs "helper-refuse-other=ok"
  fi
  if printf '{"ServerURL":"ghcr.io","Username":"x","Secret":"y"}' | "docker-credential-$name" store; then
    obs "helper-store=ok"
  fi
}
line() { printf '#%s %s\n' "$1" "$2"; }
emit_log() { # <arm> <builder>; scenario-shaped plain progress
  local arm="$1" o=0 base="docker.io/library/fixture/base:1" miss="" import=1 err401=""
  if [[ "$arm" == treatment ]]; then o=20; base="mirror.gcr.io/fixture/base:1"; fi
  case "$AB_SCENARIO/$arm" in
    control_miss/control) miss=all ;;
    fail_npm/treatment) miss=b ;;
    no_import/control) import=0; miss=all ;;
    import_401/control) err401=1; miss=all ;;
  esac
  printf '#0 building with "%s" instance using docker-container driver\n' "$2"
  line $((o + 1)) "[internal] load build definition from Dockerfile"
  line $((o + 1)) "DONE 0.0s"
  line $((o + 2)) "[internal] load metadata for $base@sha256:$(hex 1)"
  line $((o + 2)) "DONE 0.4s"
  line $((o + 3)) "[internal] load .dockerignore"
  line $((o + 3)) "CACHED"
  if [[ "$arm" == treatment ]]; then line $((o + 4)) "[internal] load build context"; line $((o + 4)) "CACHED"; fi
  if ((import)); then
    line $((o + 5)) "importing cache manifest from $REPO@$AB_LATEST"
    if [[ -n "$err401" ]]; then
      line $((o + 5)) "ERROR: failed to authorize: failed to fetch oauth token: unexpected status: 401 Unauthorized"
    else
      line $((o + 5)) "inferred cache manifest type: application/vnd.docker.distribution.manifest.v2+json done"
      line $((o + 5)) "DONE 0.3s"
    fi
  fi
  line $((o + 6)) "[cli-tools 1/5] FROM $base@sha256:$(hex 1)"
  line $((o + 6)) "CACHED"
  local i=7 step
  for step in "a@1.0.0" "b@2.0.0 --ignore-scripts" "c@3.0.0 --ignore-scripts"; do
    line $((o + i)) "[cli-tools $((i - 5))/5] RUN npm install -g fixture-cli-$step"
    if [[ "$miss" == all || "$miss" == "${step:0:1}" ]]; then line $((o + i)) "DONE 41.0s"; else line $((o + i)) "CACHED"; fi
    i=$((i + 1))
  done
  line $((o + 10)) "[cli-tools 5/5] RUN apt-get update"
  line $((o + 10)) "CACHED"
  line $((o + 11)) "exporting to oci image format"
  line $((o + 11)) "DONE 1.2s"
}
emit_oci() { # <dest> <arm>: index.json -> image index -> {image manifest, attestation}
  local dest="$1" l3=3 att=900
  [[ "$AB_SCENARIO" == fail_layer && "$2" == treatment ]] && l3=999
  [[ "$2" == treatment ]] && att=901
  mkdir -p "$dest/blobs/sha256"
  printf '{"schemaVersion":2,"manifests":[{"mediaType":"application/vnd.oci.image.index.v1+json","digest":"sha256:%s"}]}\n' \
    "$(hex 500)" >"$dest/index.json"
  printf '{"manifests":[{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"sha256:%s","platform":{"os":"linux","architecture":"amd64"}},{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"sha256:%s","annotations":{"vnd.docker.reference.type":"attestation-manifest"}}]}\n' \
    "$(hex 501)" "$(hex 502)" >"$dest/blobs/sha256/$(hex 500)"
  printf '{"layers":[{"digest":"sha256:%s"},{"digest":"sha256:%s"},{"digest":"sha256:%s"}]}\n' \
    "$(hex 1)" "$(hex 2)" "$(hex "$l3")" >"$dest/blobs/sha256/$(hex 501)"
  printf '{"layers":[{"digest":"sha256:%s"}]}\n' "$(hex "$att")" >"$dest/blobs/sha256/$(hex 502)"
}

# context inspect — BEFORE the switch: DOCKER_CONFIG must still be the caller's.
if [[ $# -eq 4 && "$1 $2 $3" == "context inspect --format" && "$4" == '{{.Endpoints.docker.Host}}' ]]; then
  [[ -z "${DOCKER_CONFIG:-}" ]] || { REASON="context read after the switch"; refuse "$@"; }
  printf '%s\n' "$AB_DOCKER_HOST"; exit 0
fi
if [[ $# -eq 2 && "$1 $2" == "buildx version" ]]; then
  [[ "$AB_SCENARIO" == bx_fail ]] && { echo "docker: 'buildx' is not a docker command." >&2; exit 1; }
  if [[ "$AB_SCENARIO" == bx_drift && -n "${DOCKER_CONFIG:-}" ]]; then echo "github.com/docker/buildx v0.1.0 other"; exit 0; fi
  echo "github.com/docker/buildx v0.99.0-fixture abcdef0"; exit 0
fi
if [[ $# -eq 6 && "$1 $2 $3 $4" == "buildx imagetools inspect --format" && "$5" == '{{json .Manifest}}' && "$6" == "$REPO:latest" ]]; then
  isolated || refuse "$@"
  cred_check
  if [[ "$AB_SCENARIO" == preflight_401 ]]; then
    echo "ERROR: failed to authorize: failed to fetch oauth token: unexpected status: 401 Unauthorized" >&2; exit 1
  fi
  printf '{"schemaVersion":2,"mediaType":"application/vnd.oci.image.index.v1+json","digest":"%s","size":900,"manifests":[{"digest":"sha256:%s","platform":{"os":"linux","architecture":"arm64"}},{"digest":"%s","platform":{"os":"linux","architecture":"amd64"}}]}\n' \
    "$AB_LATEST" "$(hex 4098)" "$AB_PLAT"
  exit 0
fi
if [[ $# -eq 5 && "$1 $2 $3 $4" == "buildx imagetools inspect --raw" && "$5" == "$REPO@$AB_PLAT" ]]; then
  isolated || refuse "$@"
  size=1048576
  [[ "$AB_SCENARIO" == low_disk ]] && size=1125899906842624
  printf '{"schemaVersion":2,"layers":[{"size":%s},{"size":%s}]}\n' "$size" "$size"
  exit 0
fi
if [[ $# -eq 3 && "$1 $2" == "info --format" && "$3" == '{{.DockerRootDir}}' ]]; then
  isolated || refuse "$@"
  printf '%s\n' "$AB_DOCKER_ROOT"; exit 0
fi
if [[ $# -eq 8 && "$1 $2 $3" == "buildx create --name" && "$5 $6 $7" == "--driver docker-container --driver-opt" ]]; then
  isolated || refuse "$@"
  name="$4"
  case "$name" in
    buildkit-cache-ab-control-*) want="image=$AB_BK_CONTROL" ;;
    buildkit-cache-ab-treatment-*) want="image=$AB_BK_TREATMENT" ;;
    *) REASON="builder name"; refuse "$@" ;;
  esac
  [[ "$8" == "$want" ]] || { REASON="wrong BuildKit image for $name"; refuse "$@"; }
  printf '%s\n' "$name" >>"$AB_STATE"
  obs "create $name ${8#image=}"
  echo "$name"; exit 0
fi
if [[ $# -eq 4 && "$1 $2 $3" == "buildx rm -f" ]]; then
  isolated || refuse "$@"
  hits="$(grep -rlF "$SENT" "$scratch" | wc -l)"
  obs "rm $4 scratch_exists=$([[ -d "$scratch" ]] && echo yes || echo no) sentinel_hits=$hits"
  exit 0
fi
if [[ $# -eq 13 && "$1 $2 $3" == "buildx build --builder" \
      && "${ARGV[*]:4:7}" == "--progress plain --target cli-tools --cache-from type=registry,ref=$REPO@$AB_LATEST --output" ]]; then
  isolated || refuse "$@"
  name="$4"
  grep -qxF "$name" "$AB_STATE" || { REASON="builder never created"; refuse "$@"; }
  case "$name" in
    buildkit-cache-ab-control-*) arm=control ;;
    *) arm=treatment ;;
  esac
  [[ "${12}" == "type=oci,dest=$scratch/$arm,tar=false" ]] || { REASON="output"; refuse "$@"; }
  [[ "${13}" == "$scratch/$arm-ctx/apps/web-platform" && -f "${13}/Dockerfile" ]] || { REASON="context"; refuse "$@"; }
  cred_check
  obs "build $arm"
  if [[ "$AB_SCENARIO" == long && "$arm" == control ]]; then
    printf 'started %s\n' "$$" >"$AB_FIFO"
    exec 8<"$AB_BLOCK"   # nobody ever writes: blocks until the script's cleanup kills it
    exit 99
  fi
  if [[ "$AB_SCENARIO" == timeout && "$arm" == control ]]; then echo "#1 [internal] load build definition"; exit 124; fi
  emit_log "$arm" "$name"
  emit_oci "$scratch/$arm" "$arm"
  exit 0
fi
refuse "$@"
DOCKERSTUB
chmod +x "$T/bin/docker" "$T/bin/gh"

BASE_PATH="$PATH"
STUB_PATH="$T/bin:$BASE_PATH"

# --- Per-case harness --------------------------------------------------------------------------
N=0
C=""
new_case() { # <title>
  N=$((N + 1))
  C="$T/case$N"
  mkdir -p "$C/home/.docker" "$C/scratchp" "$C/dockerroot"
  printf '{"auths":{"ghcr.io":{"auth":"SENTINEL_HOME_CONFIG"}},"credsStore":"desktop"}\n' >"$C/home/.docker/config.json"
  cp "$C/home/.docker/config.json" "$C/home-config.orig"
  : >"$C/obs.log"; : >"$C/refusals.log"; : >"$C/state"
  echo "case $N: $1"
  # The stubs, not a real binary, must answer every call this case makes.
  [[ "$(PATH="$STUB_PATH" command -v docker)" == "$T/bin/docker" && "$(PATH="$STUB_PATH" command -v gh)" == "$T/bin/gh" ]] \
    || { echo "harness: docker/gh do not resolve to the stubs" >&2; exit 2; }
}
case_env() { # sets CASE_ENV: the `env` argv for this case (a function is never backgrounded:
  # `fn &` forks a subshell, so $! would be the subshell and a signal would miss the script)
  CASE_ENV=(-u CI -u GITHUB_ACTIONS -u GH_TOKEN -u GITHUB_TOKEN -u DOCKER_CONFIG -u DOCKER_HOST
    HOME="$C/home" PATH="$STUB_PATH"
    AB_OBS="$C/obs.log" AB_REFUSALS="$C/refusals.log" AB_STATE="$C/state"
    AB_SCENARIO="${SCEN:-pass}" AB_SCOPES="${SCOPES:-gist, read:org, read:packages, repo}"
    AB_LATEST="$LATEST" AB_PLAT="$PLAT" AB_DOCKER_HOST="$FIXTURE_HOST" AB_DOCKER_ROOT="$C/dockerroot"
    AB_SCRATCH_PARENT="$C/scratchp" AB_BK_CONTROL="${BKC:-$BK_PIN}" AB_BK_TREATMENT="${BKT:-$BK_PIN}"
    AB_FIFO="$C/started" AB_BLOCK="$C/block" "${EXTRA_ENV[@]}")
}
EXTRA_ENV=()
run_sut() { # <sut args...>; sets RC
  RC=0
  case_env
  env "${CASE_ENV[@]}" timeout -k 5 60 bash "${SUT_OVERRIDE:-$SUT}" "$@" >"$C/out" 2>"$C/err" || RC=$?
}
obs_count() { local n; n="$(grep -c -- "$1" "$C/obs.log")" || true; printf '%s' "${n:-0}"; }

# The isolation battery (plan case 5), after EVERY case.
assert_isolation() { # [allow-refusals]
  if [[ "${1:-}" != allow-refusals ]]; then
    check "refusal log empty (no unmodeled docker/gh argv)" test ! -s "$C/refusals.log"
  fi
  check "caller's \$HOME/.docker/config.json byte-identical" cmp -s "$C/home/.docker/config.json" "$C/home-config.orig"
  check "no login/logout/--push/--cache-to in the argv log" \
    bash -c '! grep -qE "^docker (login|logout)|--push|--cache-to" "$1"' _ "$C/obs.log"
  check "token sentinel absent from stdout and stderr" \
    bash -c '! grep -qF "$1" "$2" "$3"' _ "$SENTINEL" "$C/out" "$C/err"
  check "token sentinel absent from the scratch dir at every buildx rm" \
    bash -c '! grep -E "^  > rm " "$1" | grep -qv "sentinel_hits=0$"' _ "$C/obs.log"
  check "no buildkit-cache-ab.* scratch dir left behind" \
    bash -c '[[ -z "$(find "$1" -mindepth 1 -maxdepth 1 -print -quit)" ]]' _ "$C/scratchp"
}
assert_no_create() {
  check "zero buildx create calls" test "$(obs_count '^docker buildx create')" -eq 0
}

DF_ARGS=(--dockerfile-control origin/main --scratch "PLACEHOLDER")
df_args() { DF_ARGS=(--dockerfile-control origin/main --scratch "$C/scratchp"); }

# --- 1. PASS -----------------------------------------------------------------------------------
new_case "PASS (dockerfile axis): differing step ids, FROM and [internal] lines"
SCEN=pass; df_args; run_sut "${DF_ARGS[@]}"
check "exit 0 (got $RC)" test "$RC" -eq 0
check "VERDICT: PASS printed inside a fenced block" \
  bash -c 'grep -qx "VERDICT: PASS" "$1" && grep -qx "\`\`\`text" "$1"' _ "$C/out"
check "control CACHED list holds the 3 npm -g steps + apt step (4 lines)" grep -qx -- "-- control CACHED (4) --" "$C/out"
check "treatment CACHED list matches (4 lines)" grep -qx -- "-- treatment CACHED (4) --" "$C/out"
check "FROM and [internal] steps excluded from the CACHED lists" \
  bash -c '! sed -n "/^-- control CACHED/,/^-- control layers/p" "$1" | grep -qE "\] FROM |\[internal\]"' _ "$C/out"
check "layer lists printed (3 layers each, attestation skipped)" \
  bash -c 'grep -qx -- "-- control layers (3) --" "$1" && grep -qx -- "-- treatment layers (3) --" "$1"' _ "$C/out"
check "scratch path printed at start" grep -q "^scratch: $C/scratchp/buildkit-cache-ab\." "$C/out"
check "cache-from is the digest :latest resolved to" grep -qF "cache-from: ghcr.io/jikig-ai/soleur-web-platform@$LATEST" "$C/out"
check "two builders, each on the HEAD workflow's BuildKit pin" \
  test "$(grep -cE "^  > create buildkit-cache-ab-(control|treatment)-[0-9]+-[0-9]+ ${BK_PIN//./\\.}$" "$C/obs.log")" -eq 2
check "control builder removed before the treatment builder is created" \
  bash -c 'grep -E "^  > (create|rm) " "$1" | sed -E "s/ (buildkit-cache-ab-[a-z]+)-.*/ \1/" | tr "\n" " " | grep -qx "  > create buildkit-cache-ab-control   > rm buildkit-cache-ab-control   > create buildkit-cache-ab-treatment   > rm buildkit-cache-ab-treatment "' _ "$C/obs.log"
check "every buildx rm ran while the scratch dir (DOCKER_CONFIG) still existed" \
  bash -c '[[ "$(grep -c "^  > rm .*scratch_exists=yes" "$1")" -eq 2 ]]' _ "$C/obs.log"
check "credential helper served ghcr.io to every registry call" \
  bash -c '[[ "$(grep -c "^  > helper-get=ok$" "$1")" -eq 3 ]] && ! grep -q "helper-get=BAD" "$1"' _ "$C/obs.log"
check "credential helper refused a non-ghcr.io server" \
  bash -c '! grep -q "helper-refuse-other=BAD" "$1" && grep -q "helper-refuse-other=ok" "$1"' _ "$C/obs.log"
check "gh scopes printed, token never" grep -q "^gh token scopes: gist, read:org, read:packages, repo$" "$C/out"
check "cleanup ran exactly once" test "$(grep -c '^buildkit-cache-ab: cleanup$' "$C/err")" -eq 1
assert_isolation

new_case "PASS (buildkit axis): each arm on its own BuildKit image, HEAD context"
SCEN=pass BKC="$BK_PIN" BKT="$BK_ALT"
run_sut --buildkit-control "$BK_PIN" --buildkit-treatment "$BK_ALT" --scratch "$C/scratchp"
check "exit 0 (got $RC)" test "$RC" -eq 0
check "control builder on the control image" grep -qE "^  > create buildkit-cache-ab-control-[0-9]+-[0-9]+ ${BK_PIN//./\\.}$" "$C/obs.log"
check "treatment builder on the treatment image" grep -qE "^  > create buildkit-cache-ab-treatment-[0-9]+-[0-9]+ ${BK_ALT//./\\.}$" "$C/obs.log"
assert_isolation
unset BKC BKT

# --- 2. FAIL -----------------------------------------------------------------------------------
new_case "FAIL: an npm install -g step not CACHED in the treatment"
SCEN=fail_npm; df_args; run_sut "${DF_ARGS[@]}"
check "exit 1 (got $RC)" test "$RC" -eq 1
check "verdict names the CACHED difference" grep -q "^VERDICT: FAIL: CACHED sets differ" "$C/out"
check "the npm -g reason is listed" grep -qF "treatment did not take every cli-tools 'RUN npm install -g' step (3) from cache" "$C/out"
assert_isolation

new_case "FAIL: equal CACHED sets, one layer digest differs"
SCEN=fail_layer; df_args; run_sut "${DF_ARGS[@]}"
check "exit 1 (got $RC)" test "$RC" -eq 1
check "verdict is the layer difference only" \
  bash -c 'grep -qx "VERDICT: FAIL: layer digests differ" "$1" && ! grep -q "^  also:" "$1"' _ "$C/out"
assert_isolation

# --- 3. INCONCLUSIVE ---------------------------------------------------------------------------
new_case "INCONCLUSIVE: the control arm imported the cache and still missed it"
SCEN=control_miss; df_args; run_sut "${DF_ARGS[@]}"
check "exit 2 (got $RC)" test "$RC" -eq 2
check "exact INCONCLUSIVE message is the last stdout line" \
  bash -c '[[ "$(tail -n 1 "$1")" == "INCONCLUSIVE: control arm missed ghcr :latest; the next release is cold regardless of this change; AC12 decides" ]]' _ "$C/out"
check "no verdict block, no seeded-registry fallback" bash -c '! grep -qE "VERDICT|seed" "$1"' _ "$C/out"
check "the treatment arm never ran" test "$(obs_count '^docker buildx create')" -eq 1
assert_isolation

new_case "INCONCLUSIVE: the control build timed out (stub rc 124)"
SCEN="timeout"; df_args; run_sut "${DF_ARGS[@]}"
check "exit 2 (got $RC)" test "$RC" -eq 2
check "timeout named" grep -q "^INCONCLUSIVE: control arm timed out after 45m; AC12 decides$" "$C/out"
assert_isolation

# --- 4. exit 3 ---------------------------------------------------------------------------------
new_case "exit 3: the gh token lacks read:packages"
SCEN=pass SCOPES="gist, read:org, repo"; df_args; run_sut "${DF_ARGS[@]}"
check "exit 3 (got $RC)" test "$RC" -eq 3
check "scopes printed with the refresh hint" \
  bash -c 'grep -q "^gh token scopes: gist, read:org, repo$" "$1" && grep -q "gh auth refresh -h github.com -s read:packages" "$2"' _ "$C/out" "$C/err"
assert_no_create; assert_isolation
unset SCOPES

new_case "exit 3: not enough free disk for 3x the :latest layers"
SCEN=low_disk; df_args; run_sut "${DF_ARGS[@]}"
check "exit 3 (got $RC)" test "$RC" -eq 3
check "both free-space numbers printed" grep -qE "^free space: scratch=[0-9]+ KiB, docker root=[0-9]+ KiB, needed=[0-9]+ KiB" "$C/out"
assert_no_create; assert_isolation

new_case "exit 3: docker buildx version fails"
SCEN=bx_fail; df_args; run_sut "${DF_ARGS[@]}"
check "exit 3 (got $RC)" test "$RC" -eq 3
assert_no_create; assert_isolation

new_case "exit 3: docker buildx version changes under the isolated DOCKER_CONFIG"
SCEN=bx_drift; df_args; run_sut "${DF_ARGS[@]}"
check "exit 3 (got $RC)" test "$RC" -eq 3
check "drift named" grep -q "buildx version changed under the isolated DOCKER_CONFIG" "$C/err"
assert_no_create; assert_isolation

for ci_var in CI GITHUB_ACTIONS; do
  new_case "exit 3: $ci_var=true refuses before touching docker, gh or the disk"
  SCEN=pass; EXTRA_ENV=("$ci_var=true"); df_args; run_sut "${DF_ARGS[@]}"
  EXTRA_ENV=()
  check "exit 3 (got $RC)" test "$RC" -eq 3
  check "zero docker/gh calls" test ! -s "$C/obs.log"
  check "refusal names CI" grep -q "refusing to run in CI" "$C/err"
  assert_no_create; assert_isolation
done

new_case "exit 3: cache-import 401 when resolving :latest (preflight)"
SCEN=preflight_401; df_args; run_sut "${DF_ARGS[@]}"
check "exit 3 (got $RC)" test "$RC" -eq 3
check "401 surfaced" grep -q "401 Unauthorized" "$C/err"
assert_no_create; assert_isolation

new_case "exit 3: cache-import 401 in the control build log (not INCONCLUSIVE)"
SCEN=import_401; df_args; run_sut "${DF_ARGS[@]}"
check "exit 3 (got $RC)" test "$RC" -eq 3
check "import failure named" grep -q "cache import from ghcr.io/jikig-ai/soleur-web-platform failed" "$C/err"
check "no INCONCLUSIVE line" bash -c '! grep -q INCONCLUSIVE "$1"' _ "$C/out"
check "the treatment arm never ran" test "$(obs_count '^docker buildx create')" -eq 1
assert_isolation

new_case "exit 3: the control log has no 'importing cache manifest from' line"
SCEN=no_import; df_args; run_sut "${DF_ARGS[@]}"
check "exit 3 (got $RC)" test "$RC" -eq 3
check "missing import named" grep -q "has no 'importing cache manifest from" "$C/err"
check "no INCONCLUSIVE line" bash -c '! grep -q INCONCLUSIVE "$1"' _ "$C/out"
assert_isolation

# --- 6. INT and TERM on a long build, synchronised on a FIFO ----------------------------------
for sig in INT TERM; do
  new_case "SIG$sig during a long build: cleanup once, buildx rm before rm -rf, within 5 s"
  want_rc=130; [[ "$sig" == TERM ]] && want_rc=143
  mkfifo "$C/started" "$C/block"
  exec 7<>"$C/started"          # read-write open never blocks; the stub's write lands here
  SCEN=long; df_args; case_env
  set -m                        # own process group, SIGINT not ignored in the background job
  env "${CASE_ENV[@]}" bash "$SUT" "${DF_ARGS[@]}" >"$C/out" 2>"$C/err" &
  spid=$!
  set +m
  started=""
  if read -r -t 30 started <&7; then :; fi
  exec 7<&-
  stub_pid="${started#started }"
  if [[ "$started" != "started "* ]]; then
    fail "stub never reached the long build"
    kill -KILL -- "-$spid" 2>/dev/null
    wait "$spid" 2>/dev/null
    continue
  fi
  t0="$(date +%s%N)"
  kill -"$sig" "$spid"
  timeout 10 tail --pid="$spid" -f /dev/null
  t1="$(date +%s%N)"
  if kill -0 "$spid" 2>/dev/null; then
    fail "script still alive 10 s after SIG$sig"
    kill -KILL -- "-$spid" 2>/dev/null
  fi
  rc=0; wait "$spid" || rc=$?
  check "exit $want_rc (got $rc)" test "$rc" -eq "$want_rc"
  check "finished within 5 s of SIG$sig ($(( (t1 - t0) / 1000000 )) ms)" test $(( (t1 - t0) / 1000000 )) -lt 5000
  check "cleanup ran exactly once" test "$(grep -c '^buildkit-cache-ab: cleanup$' "$C/err")" -eq 1
  check "exactly one buildx rm, of the control builder, while the scratch dir existed" \
    bash -c '[[ "$(grep -c "^  > rm " "$1")" -eq 1 ]] && grep -qE "^  > rm buildkit-cache-ab-control-[0-9]+-[0-9]+ scratch_exists=yes " "$1"' _ "$C/obs.log"
  check "the stubbed build was killed" bash -c '! kill -0 "$1" 2>/dev/null' _ "$stub_pid"
  assert_isolation
done

# --- 7. Argument validation --------------------------------------------------------------------
arg_case() { # <title> <args...>: exit 3, zero docker/gh calls
  local title="$1"; shift
  new_case "args: $title"
  SCEN=pass; run_sut "$@"
  check "exit 3 (got $RC)" test "$RC" -eq 3
  check "zero docker/gh calls" test ! -s "$C/obs.log"
  check "usage printed" grep -q "^usage: buildkit-cache-ab.sh" "$C/err"
  assert_isolation
}
arg_case "both axes" --dockerfile-control origin/main --buildkit-control "$BK_PIN" --buildkit-treatment "$BK_ALT"
arg_case "neither axis"
arg_case "a BuildKit control without a treatment" --buildkit-control "$BK_PIN"
arg_case "a BuildKit treatment without a control" --buildkit-treatment "$BK_ALT"
arg_case "an unknown flag" --dockerfile-control origin/main --push
arg_case "a flag without its value" --dockerfile-control
arg_case "a relative --scratch parent" --dockerfile-control origin/main --scratch relative/dir
arg_case "a RAM / synthetic-fs --scratch parent" --dockerfile-control origin/main --scratch /dev/shm
arg_case "a --scratch parent with .." --dockerfile-control origin/main --scratch /var/../tmp

ref_case() { # <title> <expected stderr fragment> <args...>: exit 3, zero docker/gh calls
  local title="$1" frag="$2"; shift 2
  new_case "args: $title"
  SCEN=pass; run_sut "$@" --scratch "$C/scratchp"
  check "exit 3 (got $RC)" test "$RC" -eq 3
  check "zero docker/gh calls" test ! -s "$C/obs.log"
  check "reason named" grep -qF -- "$frag" "$C/err"
  assert_isolation
}
ref_case "a ref that names no commit" "does not resolve to a commit" --dockerfile-control no-such-ref
ref_case "a control equal to HEAD" "is HEAD itself" --dockerfile-control HEAD
ref_case "a BuildKit image without a digest" "must be digest-pinned" \
  --buildkit-control "moby/buildkit:v0.35.2" --buildkit-treatment "$BK_ALT"
ref_case "identical BuildKit images" "are the same image" --buildkit-control "$BK_PIN" --buildkit-treatment "$BK_PIN"

# --- 8. Selector mutants: the stubs refuse them and the suite goes RED --------------------------
mutant_case() { # <title> <sed expression>
  # Inside the fixture: the script finds its repository from its own path.
  local title="$1" expr="$2" mut="$FIX/apps/web-platform/scripts/buildkit-cache-ab-mutant.sh"
  new_case "mutant: $title"
  sed -E "$expr" "$SUT" >"$mut"
  check "mutant differs from the script (mutation applied)" bash -c '! cmp -s "$1" "$2"' _ "$SUT" "$mut"
  SCEN=pass; df_args; SUT_OVERRIDE="$mut" run_sut "${DF_ARGS[@]}"
  check "mutant does not PASS (got $RC)" test "$RC" -ne 0
  check "the stub refused the mutant's argv" test -s "$C/refusals.log"
  assert_isolation allow-refusals
}
# shellcheck disable=SC2016  # the sed expressions match the literal $2 / $CACHE_REF in the script
mutant_case "drop --driver-opt image=" 's/ --driver-opt "image=\$2"//'
# shellcheck disable=SC2016
mutant_case "drop --cache-from" 's/ --cache-from "type=registry,ref=\$CACHE_REF"//'

echo ""
echo "=== Results: $PASS/$((PASS + FAIL)) passed, $FAIL failed ==="
[[ "$FAIL" -eq 0 ]]
