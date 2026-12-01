#!/usr/bin/env bash
# iron-proxy-image-mirror.sh — copy the pinned iron-proxy image index into our registries and
# prove it landed (gate A-5 of the 2026-11-18 DPIA re-screen, PR-2 of #11637, ADR-325).
#
# Usage: iron-proxy-image-mirror.sh --mode <mirror|verify|rehearse|print-pin>
#
#   print-pin  print the parsed pin (no network). Used by the guard test.
#   rehearse   docker.io@D -> 127.0.0.1:5000/rehearse/a -> 127.0.0.1:5000/rehearse/b on a throwaway
#              registry inside the runner; also proves GITHUB_TOKEN can read GHCR package visibility.
#   mirror     docker.io@D -> ghcr.io/<mirror_repo>:<tag> -> 127.0.0.1:5000/<mirror_repo>:<tag> (zot
#              through the cf-tunnel bridge). PRODUCTION WRITE: run only on the operator's go-ahead.
#   verify     read-only re-check of both production copies (run >= 3 h after mirror, so zot
#              retention has had its chance to prune).
#
# The only input is --mode. The image, digest and tag come from the pin file; any other argument is
# refused. Every copy is digest-preserving (crane copies the index bytes unchanged), and every
# target is checked: digest equals the pin, each platform child passes `crane validate --remote`,
# and each attestation child's blobs are present and hash to their digests. A whole-index
# `crane validate` is NOT used: it gunzips the in-toto attestation layers and fails on intact
# bytes (#7378, recorded in scripts/registry-restore-from-ghcr.sh).
#
# Exit codes: 0 every target verified; 1 a copy or a check failed; 64 usage.
# Output contract: one `IRON_PROXY_MIRROR target=<ref> digest=<D> children=ok ...` line per verified
# target, then `IRON_PROXY_MIRROR_DONE mode=<mode> targets=<n>`. The workflow requires that last line.
set -euo pipefail
# Never trace with a live credential in the environment (#7797).
case "$-" in
  *x*)
    if [ -n "${GITHUB_TOKEN:+x}${ZOT_PULL_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

usage() { echo "usage: iron-proxy-image-mirror.sh --mode <mirror|verify|rehearse|print-pin>" >&2; exit 64; }
[[ $# -eq 2 && "$1" == "--mode" ]] || usage
MODE="$2"
case "$MODE" in mirror|verify|rehearse|print-pin) ;; *) usage ;; esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SIDECAR="$ROOT/apps/web-platform/infra/iron-proxy-image.provenance.md"
ZOT="127.0.0.1:5000"
# Existing private package pushed by this repository's own workflow; the rehearsal reads its
# visibility to prove the GHCR API path works with GITHUB_TOKEN before the first real mirror.
VISIBILITY_SELFTEST_PACKAGE="soleur-inngest-bootstrap"

fail() { echo "IRON_PROXY_MIRROR_FAIL stage=$1 $2" >&2; exit 1; }

# One row per field in the sidecar's Pin table: `| <field> | `<value>` |`. Zero or two rows refuse.
pin_field() {
  local field="$1" n val
  n="$(grep -cE "^\|[[:space:]]*${field}[[:space:]]*\|" "$SIDECAR" || true)"
  [[ "$n" == "1" ]] || fail pin "field ${field}: expected exactly 1 row, found ${n:-0}"
  # The count above proved exactly one row, so a no-match here is a failure, not an answer.
  val="$(grep -E "^\|[[:space:]]*${field}[[:space:]]*\|" "$SIDECAR" | awk -F'|' '{print $3}' | tr -d ' `')" \
    || fail pin "field ${field}: could not read its row"
  printf '%s' "$val"
}

[[ -r "$SIDECAR" ]] || fail pin "pin file not readable: $SIDECAR"
DIGEST="$(pin_field digest)"
UPSTREAM_REPO="$(pin_field upstream_repo)"
MIRROR_REPO="$(pin_field mirror_repo)"
MIRROR_TAG="$(pin_field mirror_tag)"
[[ "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || fail pin "digest has the wrong shape"
[[ "$UPSTREAM_REPO" =~ ^docker\.io/[a-z0-9._-]+/[a-z0-9._-]+$ ]] || fail pin "upstream_repo has the wrong shape"
[[ "$MIRROR_REPO" =~ ^jikig-ai/[a-z0-9._-]+$ ]] || fail pin "mirror_repo has the wrong shape"
[[ "$MIRROR_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail pin "mirror_tag has the wrong shape"

if [[ "$MODE" == "print-pin" ]]; then
  printf 'digest=%s\nupstream_repo=%s\nmirror_repo=%s\nmirror_tag=%s\n' "$DIGEST" "$UPSTREAM_REPO" "$MIRROR_REPO" "$MIRROR_TAG"
  exit 0
fi

command -v crane >/dev/null || fail setup "crane is not installed"
command -v jq >/dev/null || fail setup "jq is not installed"

# Bounded retry around registry restarts and tunnel resets; keeps the last exit status.
retry() { local n=0 rc=0; until "$@"; do rc=$?; n=$((n + 1)); [[ $n -ge 3 ]] && return "$rc"; sleep $((n * 5)); done; }

# The GitHub token rides curl's stdin config, never argv. An unreadable visibility is a failure,
# never "private".
assert_ghcr_private() {
  local package="$1" org="${MIRROR_REPO%%/*}" body vis
  [[ -n "${GITHUB_TOKEN:-}" ]] || fail visibility "GITHUB_TOKEN is not set"
  body="$(curl --disable --noproxy '*' --proto '=https' -m 30 -fsS --config - \
    "https://api.github.com/orgs/${org}/packages/container/${package}" \
    < <(printf 'header = "Authorization: Bearer %s"\nheader = "Accept: application/vnd.github+json"\n' "$GITHUB_TOKEN"))" \
    || fail visibility "could not read GHCR package ${org}/${package} (no verdict; treat as not private)"
  vis="$(jq -r '.visibility // "unknown"' <<<"$body")"
  [[ "$vis" == "private" ]] || fail visibility "GHCR package ${org}/${package} visibility is '${vis}', not private"
  echo "IRON_PROXY_VISIBILITY package=${org}/${package} visibility=private"
}

VERIFIED=0
# verify_target <ref with tag>
verify_target() {
  local ref="$1" repo got manifest kind rows child plat=0 att=0 total blobs blob sum
  repo="${ref%:*}"
  got="$(retry timeout 60 crane digest "$ref")" || fail verify "crane digest failed for ${ref}"
  [[ "$got" =~ ^sha256:[0-9a-f]{64}$ ]] || fail verify "crane digest returned an unexpected shape for ${ref}"
  [[ "$got" == "$DIGEST" ]] || fail verify "digest at ${ref} is ${got}, pin is ${DIGEST}"
  manifest="$(retry timeout 60 crane manifest "${repo}@${DIGEST}")" || fail verify "could not read the index at ${repo}@${DIGEST}"
  kind="$(jq -r '.mediaType // "-"' <<<"$manifest")"
  [[ "$kind" == "application/vnd.oci.image.index.v1+json" || "$kind" == "application/vnd.docker.distribution.manifest.list.v2+json" ]] \
    || fail verify "${ref} is not an image index (mediaType ${kind})"
  total="$(jq '.manifests | length' <<<"$manifest")"
  # Every optional field is sentinelled so no @tsv field is empty (an empty tab-separated field
  # shifts the rest left under `read`).
  rows="$(jq -r '.manifests[] | [.digest, (.annotations["vnd.docker.reference.type"] // "-")] | @tsv' <<<"$manifest")"
  while IFS=$'\t' read -r child kind; do
    [[ "$child" =~ ^sha256:[0-9a-f]{64}$ ]] || fail verify "index child has an unexpected digest shape at ${ref}"
    if [[ "$kind" == "attestation-manifest" ]]; then
      blobs="$(retry timeout 60 crane manifest "${repo}@${child}" | jq -r '[.config.digest] + [.layers[].digest] | .[]')" \
        || fail verify "could not read attestation manifest ${child} at ${repo}"
      for blob in $blobs; do
        [[ "$blob" =~ ^sha256:[0-9a-f]{64}$ ]] || fail verify "attestation ${child} lists a blob with an unexpected shape"
        sum="sha256:$(retry timeout 120 crane blob "${repo}@${blob}" | sha256sum | awk '{print $1}')" \
          || fail verify "attestation blob ${blob} missing at ${repo}"
        [[ "$sum" == "$blob" ]] || fail verify "attestation blob ${blob} at ${repo} hashes to ${sum}"
      done
      att=$((att + 1))
    else
      retry timeout 300 crane validate --remote "${repo}@${child}" >/dev/null \
        || fail verify "platform child ${child} failed crane validate at ${repo}"
      plat=$((plat + 1))
    fi
  done <<<"$rows"
  [[ "$plat" -ge 1 ]] || fail verify "${ref} has no platform child"
  [[ $((plat + att)) -eq "$total" ]] || fail verify "${ref}: checked $((plat + att)) of ${total} children"
  echo "IRON_PROXY_MIRROR target=${ref} digest=${DIGEST} children=ok platforms=${plat} attestations=${att}"
  VERIFIED=$((VERIFIED + 1))
}

copy() {
  local src="$1" dst="$2"
  echo "IRON_PROXY_MIRROR_COPY src=${src} dst=${dst}"
  retry timeout 180 crane copy "$src" "$dst" || fail copy "crane copy ${src} -> ${dst} failed after 3 attempts"
}

ghcr_login() {
  [[ -n "${GITHUB_TOKEN:-}" && -n "${GITHUB_ACTOR:-}" ]] || fail setup "GITHUB_TOKEN and GITHUB_ACTOR are required"
  printf '%s' "$GITHUB_TOKEN" | crane auth login ghcr.io -u "$GITHUB_ACTOR" --password-stdin >/dev/null \
    || fail setup "crane could not log in to ghcr.io"
}

SRC="${UPSTREAM_REPO}@${DIGEST}"
GHCR_REF="ghcr.io/${MIRROR_REPO}:${MIRROR_TAG}"
ZOT_REF="${ZOT}/${MIRROR_REPO}:${MIRROR_TAG}"
PACKAGE="${MIRROR_REPO#*/}"

case "$MODE" in
  rehearse)
    A="${ZOT}/rehearse/a:${MIRROR_TAG}"
    B="${ZOT}/rehearse/b:${MIRROR_TAG}"
    copy "$SRC" "$A"
    verify_target "$A"
    assert_ghcr_private "$VISIBILITY_SELFTEST_PACKAGE"
    copy "$A" "$B"
    verify_target "$B"
    ;;
  mirror)
    ghcr_login
    copy "$SRC" "$GHCR_REF"
    verify_target "$GHCR_REF"
    # Before the copy reaches zot: a public GHCR package is redistribution (CLO ruling L3).
    assert_ghcr_private "$PACKAGE"
    copy "$GHCR_REF" "$ZOT_REF"
    verify_target "$ZOT_REF"
    ;;
  verify)
    ghcr_login
    [[ -n "${ZOT_PULL_USER:-}" && -n "${ZOT_PULL_TOKEN:-}" ]] || fail setup "ZOT_PULL_USER and ZOT_PULL_TOKEN are required"
    printf '%s' "$ZOT_PULL_TOKEN" | crane auth login "$ZOT" -u "$ZOT_PULL_USER" --password-stdin >/dev/null \
      || fail setup "crane could not log in to zot through the bridge"
    verify_target "$GHCR_REF"
    assert_ghcr_private "$PACKAGE"
    verify_target "$ZOT_REF"
    ;;
esac

[[ "$VERIFIED" -eq 2 ]] || fail count "verified ${VERIFIED} targets, expected 2"
echo "IRON_PROXY_MIRROR_DONE mode=${MODE} targets=${VERIFIED}"
