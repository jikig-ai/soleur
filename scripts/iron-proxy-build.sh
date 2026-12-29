#!/usr/bin/env bash
# iron-proxy-build.sh: build our own iron-proxy image from a reviewed recipe and prove the bytes
# (#14436, ADR-325). It publishes nothing and needs no credential.
#
# Usage:
#   iron-proxy-build.sh --recipe <tag> --out <new dir> [--rehearse]
#   iron-proxy-build.sh --scan <tag> --out <dir from the build>
#   iron-proxy-build.sh --check-upstream <tag>   the source commit is on upstream's main and after the tag
#   iron-proxy-build.sh --print-recipe <tag>     print the checked KEY=value lines; no network, no build
#
# <tag> is vX.Y.Z-soleur.N and names apps/web-platform/infra/iron-proxy-build/<tag>.env. <new dir> must
# not exist; on success it holds `layout/` (the OCI layout, whose index.json bytes hash to the recipe's
# INDEX_DIGEST), `iron-proxy` (the binary taken out of that layout) and `built` (the tag and index digest).
#
# --rehearse checks out the source with umask 077 and old file times, so a digest that depends on either
# fails, and runs the binary's --version in a container with no network, no mounts, no capabilities and a
# non-root user. The publishing job must not pass it: there the binary is never executed. Equal bytes should have
# run in the pull request's rehearsal; nothing here checks that.
#
# The caller provides the buildx builder (docker/setup-buildx-action in CI). The binary sha256 is always
# checked. The index digest is checked only when the running BuildKit is the recipe's, because another
# BuildKit may write other metadata around the same files; otherwise both values are printed and the last line
# says digest=not_checked. A builder whose BuildKit image cannot be read is refused.
#
# --scan reads the layout that a finished build of the same recipe left in <dir>, with Grype (the daily watcher's
# version, its settings and canary in scripts/lib/injector-scan/, and its classifier
# scripts/lib/injector-image-cve.jq). It fails on any fixable critical, high or unknown-severity finding,
# on a scanner that cannot find the canary, and on an image whose packages it could not list. This
# repository is public: only counts and fixed status words are printed. To see which advisory refused a
# recipe, build and scan it locally and read <dir>/scan/report.json.
#
# --check-upstream uses a clone of its own: GitHub can serve a commit that exists only in a fork through the
# parent's address, and the build's clone must not get more refs, because they change the version stamp.
#
# Exit codes: 0 with one `IRON_PROXY_BUILD_DONE ...`, `IRON_PROXY_SCAN_DONE ...` or `IRON_PROXY_UPSTREAM_OK ...` line; 1 with one
# `::error::IRON_PROXY_BUILD_FAIL stage=<stage> ...` line (setup, recipe, upstream, source, build, layout, sha256,
# digest, version, scan); 2 with one `FATAL: ...` line when --out is an unsafe path, before anything is written; 64 usage.
set -euo pipefail

usage() { echo "usage: iron-proxy-build.sh --recipe <tag> --out <new dir> [--rehearse] | --scan <tag> --out <dir> | --check-upstream <tag> | --print-recipe <tag>" >&2; exit 64; }
fail() { local msg="${2//[$'\r\n']/ }"; echo "::error::IRON_PROXY_BUILD_FAIL stage=$1 ${msg}" >&2; exit 1; }

# Refuses an empty, relative or system path before anything is written or removed under it (the repo's shared guard).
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

TAG="" OUT="" MODE="" REHEARSE=0
case "${1:-}" in
  --print-recipe) [[ $# -eq 2 ]] || usage; MODE=print TAG="$2" ;;
  --check-upstream) [[ $# -eq 2 ]] || usage; MODE=upstream TAG="$2" ;;
  --scan) [[ $# -eq 4 && "$3" == "--out" ]] || usage; MODE=scan TAG="$2" OUT="$4" ;;
  --recipe)
    [[ $# -eq 4 || $# -eq 5 ]] && [[ "$3" == "--out" ]] || usage
    MODE=build TAG="$2" OUT="$4"
    if [[ $# -eq 5 ]]; then [[ "$5" == "--rehearse" ]] || usage; REHEARSE=1; fi
    ;;
  *) usage ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RECIPE_DIR="$ROOT/apps/web-platform/infra/iron-proxy-build"
SCAN_LIB="$ROOT/scripts/lib/injector-scan"
KEYS=(SOURCE_REPO SOURCE_COMMIT SOURCE_EPOCH BASE_TAG BASE_TAG_COMMIT GO_IMAGE BASE_IMAGE BUILDKIT_IMAGE BINARY_SHA256 INDEX_DIGEST)
IMAGE_RE='^[a-z0-9.-]+(/[a-z0-9._-]+)+:[A-Za-z0-9._-]+@sha256:[0-9a-f]{64}$'
declare -A R=()

# The one recipe parser. A recipe is data: it is read line by line and never sourced.
read_recipe() {
  local file line key val re
  [[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-soleur\.[1-9][0-9]*$ ]] || fail recipe "the tag must look like vX.Y.Z-soleur.N"
  file="$RECIPE_DIR/$TAG.env"
  [[ -f "$file" && ! -L "$file" && -r "$file" ]] || fail recipe "no recipe file for ${TAG}"
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" || "$line" == "#"* ]] && continue
    [[ "$line" =~ ^([A-Z][A-Z0-9_]*)=([^[:space:]]+)$ ]] || fail recipe "${TAG}: a line is not KEY=value"
    key="${BASH_REMATCH[1]}" val="${BASH_REMATCH[2]}"
    [[ " ${KEYS[*]} " == *" ${key} "* ]] || fail recipe "${TAG}: unknown key ${key}"
    [[ -z "${R[$key]+set}" ]] || fail recipe "${TAG}: ${key} is set twice"
    R[$key]="$val"
  done <"$file"
  for key in "${KEYS[@]}"; do
    [[ -n "${R[$key]:-}" ]] || fail recipe "${TAG}: ${key} is missing"
    case "$key" in
      SOURCE_REPO) re='^https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' ;;
      SOURCE_COMMIT | BASE_TAG_COMMIT) re='^[0-9a-f]{40}$' ;;
      SOURCE_EPOCH) re='^[1-9][0-9]{9}$' ;;
      BASE_TAG) re='^v[0-9]+\.[0-9]+\.[0-9]+$' ;;
      *_IMAGE) re="$IMAGE_RE" ;;
      BINARY_SHA256) re='^[0-9a-f]{64}$' ;;
      INDEX_DIGEST) re='^sha256:[0-9a-f]{64}$' ;;
    esac
    [[ "${R[$key]}" =~ $re ]] || fail recipe "${TAG}: ${key} has the wrong shape"
  done
  [[ "${R[BASE_TAG]}" == "${TAG%-soleur.*}" ]] || fail recipe "${TAG}: BASE_TAG is ${R[BASE_TAG]}, but the file name says ${TAG%-soleur.*}"
}

read_recipe
if [[ "$MODE" == "print" ]]; then
  for key in "${KEYS[@]}"; do printf '%s=%s\n' "$key" "${R[$key]}"; done
  exit 0
fi

# Upstream code is compiled below, so no credential may be within reach. Names only: a value is never read
# into a message.
creds="$(compgen -e | grep -E '(TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|API_KEY|PRIVATE_KEY)' || true)"
[[ -z "$creds" ]] || fail setup "a credential-named variable is set (${creds//$'\n'/ }); run the build without it"
for tool in docker git jq realpath tar sha256sum timeout; do command -v "$tool" >/dev/null || fail setup "${tool} is not installed"; done

if [[ "$MODE" == "scan" ]]; then
  command -v grype >/dev/null || fail setup "grype is not installed"
  # GRYPE_* variables override the settings file, so one could hide findings.
  stray="$(compgen -e | grep -E '^GRYPE_' | grep -vxE 'GRYPE_(VERSION|SHA256|DB_CACHE_DIR)' || true)"
  [[ -z "$stray" ]] || fail setup "a variable that changes the scanner is set (${stray//$'\n'/ }); run the scan without it"
  [[ -f "$OUT/layout/index.json" ]] || fail setup "--out holds no built layout"
  OUT="$(cd "$OUT" && pwd)" || fail setup "--out is not readable"
  assert_fixture_dir "$OUT"
  got="$(sha256sum "$OUT/layout/index.json")" || fail setup "could not hash the layout's index"
  index="sha256:${got%% *}"
  [[ "$(cat "$OUT/built" 2>/dev/null)" == "${TAG} ${index}" ]] || fail setup "--out holds no finished build of ${TAG}"
  mkdir -p "$OUT/scan" || fail setup "could not create the scan directory"
  report="$OUT/scan/report.json" listing="$OUT/scan/listing.json" canary="$OUT/scan/canary.json"
  rm -f "$report" "$listing" "$canary"
  rc=0
  timeout -k 5 300 grype "purl:$SCAN_LIB/canary.purl" --config "$SCAN_LIB/grype.yaml" -o json --file "$canary" >"$OUT/scan/canary.log" 2>&1 || rc=$?
  [[ "$rc" -eq 0 ]] || fail scan "status=canary_error rc=${rc}"
  jq -es -f "$SCAN_LIB/canary.jq" "$canary" >/dev/null 2>&1 \
    || fail scan "status=canary_silent: the scanner did not find every known-vulnerable package, so a clean result proves nothing"
  timeout -k 5 300 grype "oci-dir:$OUT/layout" --config "$SCAN_LIB/grype.yaml" -o "json=$report" -o "cyclonedx-json=$listing" >"$OUT/scan/scan.log" 2>&1 || rc=$?
  [[ "$rc" -eq 0 ]] || fail scan "status=scan_error rc=${rc}"
  go="${R[GO_IMAGE]%@*}"
  line="$(jq -rn --slurpfile report "$report" --slurpfile listing "$listing" --arg binary /usr/local/bin/iron-proxy --arg go "${go##*:}" \
    -f "$ROOT/scripts/lib/injector-image-cve.jq" 2>/dev/null)" || fail scan "status=jq_error"
  [[ "$line" =~ ^read\ ([a-z_,]+|-)((\ [0-9]+){15})$ ]] || fail scan "status=${line:0:60}"
  problems="${BASH_REMATCH[1]}"
  read -r total critical high medium low negligible unknown fix_critical fix_high fix_unknown unclassified gate_binary gate_userland modules system <<<"${BASH_REMATCH[2]}"
  # As in the watcher: with a row in no known place, how the findings split between binary and userland is not known.
  [[ ",${problems}," != *,unclassified_rows,* ]] || gate_binary=error gate_userland=error
  counts="total=${total} critical=${critical} high=${high} medium=${medium} low=${low} negligible=${negligible} unknown=${unknown} fixable_critical=${fix_critical} fixable_high=${fix_high} fixable_unknown=${fix_unknown} unclassified=${unclassified} gating_binary=${gate_binary} gating_userland=${gate_userland}"
  # As in the watcher: next to a problem that makes the scan untrusted, a 0 proves nothing and reads error.
  rest="${problems//gating/}"
  [[ "${rest//unclassified_rows/}" =~ ^[,-]*$ ]] || counts="${counts//=0/=error}"
  counts="${counts} go_modules=${modules} system_packages=${system}"
  [[ "$problems" == "-" ]] || fail scan "status=${problems} ${counts}"
  digest=not_checked
  [[ "$index" != "${R[INDEX_DIGEST]}" ]] || digest=checked
  echo "IRON_PROXY_SCAN_DONE tag=${TAG} index=${index} digest=${digest} ${counts}"
  exit 0
fi

# The caller's git settings change nothing below. A preset GIT_DIR would: it beats `git -C`, so the build's fetch would write
# upstream's tag into the caller's repository.
while IFS= read -r name; do unset "$name"; done < <(compgen -e | grep '^GIT_' || true)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_TERMINAL_PROMPT=0

if [[ "$MODE" == "upstream" ]]; then
  scratch="$(mktemp -d)" || fail setup "could not create a scratch directory"
  assert_fixture_dir "$scratch"
  trap 'rm -rf "$scratch"' EXIT
  for try in 1 2 3; do
    timeout -k 5 300 git clone -q --bare --filter=tree:0 --no-tags --single-branch --branch main "${R[SOURCE_REPO]}" "$scratch/up.git" && break
    [[ "$try" -lt 3 ]] || fail upstream "could not read upstream's main in 3 tries: run it again"
    rm -rf "$scratch/up.git"
    sleep $((try * 5))
  done
  # Without this a missing commit would be fetched on demand, from a fork too.
  export GIT_NO_LAZY_FETCH=1
  git -C "$scratch/up.git" merge-base --is-ancestor "${R[SOURCE_COMMIT]}" refs/heads/main 2>/dev/null \
    || fail upstream "SOURCE_COMMIT ${R[SOURCE_COMMIT]} is not on upstream's main: it may exist only in a fork. Do not build it"
  git -C "$scratch/up.git" merge-base --is-ancestor "${R[BASE_TAG_COMMIT]}" "${R[SOURCE_COMMIT]}" 2>/dev/null \
    || fail upstream "SOURCE_COMMIT does not come after ${R[BASE_TAG]}, so the version would be wrong"
  echo "IRON_PROXY_UPSTREAM_OK tag=${TAG} commit=${R[SOURCE_COMMIT]} repo=${R[SOURCE_REPO]} on=main after=${R[BASE_TAG]}"
  exit 0
fi

builder="$(docker buildx inspect 2>/dev/null || true)"
buildkit="$(sed -nE 's/^Driver Options:.*image="?([^" ]+)"?.*$/\1/p' <<<"$builder" | head -n 1)"
[[ -n "$buildkit" ]] || fail setup "the builder's BuildKit image could not be read: create it with --driver docker-container --driver-opt image=<the recipe's BUILDKIT_IMAGE>"
[[ -n "$OUT" && ! -e "$OUT" ]] || fail setup "--out must name a directory that does not exist yet"
OUT="$(realpath -m -- "$OUT")" || fail setup "--out is not a usable path"
assert_fixture_dir "$OUT"
mkdir -p "$OUT" || fail setup "could not create the --out directory"
SRC="$OUT/src" LAYOUT="$OUT/layout"

# --- source: exactly the pinned commit and the one tag. Go stamps the module version from the tags it can
# see, so an extra tag or a missing one changes the binary.
[[ "$REHEARSE" -eq 0 ]] || old_umask="$(umask)"
[[ "$REHEARSE" -eq 0 ]] || umask 077
git init -q "$SRC" || fail source "git init failed"
for try in 1 2 3; do
  # repo-boundary-tag-exempt: writes upstream's release tag into the new repository this script made under --out, never the caller's; re-review trigger: void if $SRC stops being that new repository or the GIT_* unset above goes
  timeout -k 5 180 git -C "$SRC" fetch -q --no-tags "${R[SOURCE_REPO]}" "${R[SOURCE_COMMIT]}" "refs/tags/${R[BASE_TAG]}:refs/tags/${R[BASE_TAG]}" && break
  [[ "$try" -lt 3 ]] || fail source "could not fetch ${R[SOURCE_COMMIT]} and ${R[BASE_TAG]} from ${R[SOURCE_REPO]} in 3 tries"
  sleep $((try * 5))
done
git -C "$SRC" checkout -q --detach "${R[SOURCE_COMMIT]}" || fail source "could not check out ${R[SOURCE_COMMIT]}"
[[ "$REHEARSE" -eq 0 ]] || umask "$old_umask"
got="$(git -C "$SRC" rev-parse "refs/tags/${R[BASE_TAG]}^{commit}")" || fail source "${R[BASE_TAG]} is not readable"
[[ "$got" == "${R[BASE_TAG_COMMIT]}" ]] || fail source "upstream's ${R[BASE_TAG]} now names ${got}, the recipe says ${R[BASE_TAG_COMMIT]}: a moved tag. Do not build; read the upstream history first"
got="$(git -C "$SRC" log -1 --format=%ct "${R[SOURCE_COMMIT]}")" || fail source "the commit time is not readable"
[[ "$got" == "${R[SOURCE_EPOCH]}" ]] || fail source "SOURCE_EPOCH is ${R[SOURCE_EPOCH]}, the commit's time is ${got}"
[[ "$REHEARSE" -eq 0 ]] || find "$SRC" -path "$SRC/.git" -prune -o -exec touch -h -d '2001-02-03T04:05:06Z' {} + || fail source "could not set the old file times"

# --- build
echo "IRON_PROXY_BUILD_START tag=${TAG} commit=${R[SOURCE_COMMIT]} buildkit=${buildkit}"
rc=0
SOURCE_DATE_EPOCH="${R[SOURCE_EPOCH]}" timeout -k 10 1200 docker buildx build --no-cache --progress=plain \
  --platform linux/amd64 --provenance=false --sbom=false \
  --build-context "src=$SRC" \
  --build-arg "GO_IMAGE=${R[GO_IMAGE]}" --build-arg "BASE_IMAGE=${R[BASE_IMAGE]}" \
  --build-arg "VERSION=${TAG#v}" --build-arg "SOURCE_DATE_EPOCH=${R[SOURCE_EPOCH]}" \
  --output "type=oci,tar=false,dest=$LAYOUT,rewrite-timestamp=true" \
  "$RECIPE_DIR" >"$OUT/build.log" 2>&1 || rc=$?
if [[ "$rc" -ne 0 ]]; then
  tail -n 40 "$OUT/build.log" >&2
  [[ "$rc" -ne 124 && "$rc" -ne 137 ]] || fail build "the build was stopped after 20 minutes (rc=${rc}): run it again"
  fail build "docker buildx build failed (rc=${rc}); the lines above say why. After a network or registry error, run it again. Only when an image no longer exists at its registry is the next -soleur.N recipe needed"
fi

# --- layout: every blob hashes to its name, and exactly one layer of the one platform child has the binary
[[ -f "$LAYOUT/index.json" ]] || fail layout "the build wrote no index.json"
while IFS= read -r blob; do
  got="$(sha256sum "$blob")" || fail layout "could not hash a blob"
  [[ "${got%% *}" == "${blob##*/}" ]] || fail layout "a blob does not hash to its name"
done < <(find "$LAYOUT/blobs/sha256" -type f)
child="$(jq -re 'select(.manifests | length == 1) | .manifests[0] | select(.platform.os == "linux" and .platform.architecture == "amd64") | .digest' "$LAYOUT/index.json")" \
  || fail layout "the index does not list exactly one linux/amd64 child"
layers="$(jq -re '.layers[].digest' "$LAYOUT/blobs/sha256/${child#sha256:}")" || fail layout "the child manifest lists no layers"
hits=0
while IFS= read -r layer; do
  names="$(tar -tzf "$LAYOUT/blobs/sha256/${layer#sha256:}")" || fail layout "a layer is not a readable gzip tar"
  if grep -qxF 'usr/local/bin/iron-proxy' <<<"$names"; then
    hits=$((hits + 1))
    tar -xzOf "$LAYOUT/blobs/sha256/${layer#sha256:}" usr/local/bin/iron-proxy >"$OUT/iron-proxy" || fail layout "could not take the binary out of its layer"
  fi
done <<<"$layers"
[[ "$hits" -eq 1 ]] || fail layout "expected the binary in exactly 1 layer, found it in ${hits}"
rm -rf "$SRC" || fail layout "could not remove the source checkout"

got="$(sha256sum "$OUT/iron-proxy")" || fail sha256 "could not hash the binary"
binary="${got%% *}"
[[ "$binary" == "${R[BINARY_SHA256]}" ]] || fail sha256 "the binary hashes to ${binary}, the recipe says ${R[BINARY_SHA256]}"
got="$(sha256sum "$LAYOUT/index.json")" || fail digest "could not hash the index"
index="sha256:${got%% *}"
digest=checked
if [[ "$buildkit" == "${R[BUILDKIT_IMAGE]}" ]]; then
  [[ "$index" == "${R[INDEX_DIGEST]}" ]] || fail digest "the index hashes to ${index}, the recipe says ${R[INDEX_DIGEST]}"
else
  digest=not_checked
  echo "IRON_PROXY_BUILD_NOTE the running BuildKit is ${buildkit}, not the recipe's; index built=${index} recipe=${R[INDEX_DIGEST]}"
fi

version=not_run
if [[ "$REHEARSE" -eq 1 ]]; then
  for try in 1 2 3; do
    timeout -k 5 120 docker pull -q "${R[BASE_IMAGE]}" >/dev/null && break
    [[ "$try" -lt 3 ]] || fail version "could not pull the base image in 3 tries: run it again"
    sleep $((try * 5))
  done
  chmod 0755 "$OUT/iron-proxy" || fail version "could not make the binary executable"
  cid="$(docker create --network none --cap-drop ALL --security-opt no-new-privileges --user 65532:65532 --entrypoint /iron-proxy "${R[BASE_IMAGE]}" --version)" \
    || fail version "could not create the version container"
  # shellcheck disable=SC2064 # expand the id now
  trap "docker rm -f '$cid' >/dev/null 2>&1 || true" EXIT
  docker cp -q "$OUT/iron-proxy" "$cid:/iron-proxy" || fail version "could not copy the binary into the version container"
  said="$(timeout -k 5 60 docker start -a "$cid" 2>&1)" || fail version "the binary did not run --version"
  [[ "${said##* }" == "${TAG#v}" ]] || fail version "the binary says '${said:0:80}', expected ${TAG#v}"
  version=ok
fi
printf '%s %s\n' "$TAG" "$index" >"$OUT/built" || fail layout "could not record the finished build"
echo "IRON_PROXY_BUILD_DONE tag=${TAG} index=${index} digest=${digest} binary_sha256=${binary} version=${version}"
