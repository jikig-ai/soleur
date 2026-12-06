#!/usr/bin/env bash
# iron-proxy-image-mirror.sh — copy the pinned iron-proxy image index into our registries and
# prove it landed (gate A-5 of the 2026-11-18 DPIA re-screen, PR-2 of #11637, ADR-325).
#
# Usage: iron-proxy-image-mirror.sh --mode <mirror|verify|rehearse|print-pin>
#
#   print-pin  print the parsed pin (no network). Used by the guard test.
#   rehearse   docker.io@D -> 127.0.0.1:5000/rehearse/a -> 127.0.0.1:5000/rehearse/b on a throwaway
#              registry inside the runner; also proves GITHUB_TOKEN can read GHCR package visibility,
#              and that the real cosign verify REFUSES each unsigned copy (no OIDC here, so nothing signs).
#   mirror     docker.io@D -> ghcr.io/<mirror_repo>:<tag>, signed there (keyless cosign, the mirror
#              workflow's own identity) and verified, then the image and its signature tag ->
#              127.0.0.1:5000/<mirror_repo> (zot through the cf-tunnel bridge), verified again.
#              PRODUCTION WRITE: run only on the operator's go-ahead.
#   verify     read-only re-check of both production copies and both signatures (run >= 3 h after
#              mirror, so zot retention has had its chance to prune).
#
# Signing (obligation 8 of the dependency review; PR-3a0 of #11637, CTO F22 and F36-F41): the index is
# signed ONCE, at GHCR, and the signature tag sha256-<hex> is copied to zot like any other tag (the
# shape scripts/registry-restore-from-ghcr.sh already restores). Every verification is offline against
# the trusted root ci-deploy.sh uses, with EXACTLY the identity below: the mirror workflow on main.
# cosign signs only in sign() and verifies only in cosign_verify(); the guard test pins both bodies.
#
# The only input is --mode. The image, digest and tag come from the pin file; any other argument is
# refused. Every copy is digest-preserving (crane copies the index bytes unchanged), and every
# target is checked: digest equals the pin, each platform child passes `crane validate --remote`,
# and each attestation child's blobs are present and hash to their digests. A whole-index
# `crane validate` is NOT used: it gunzips the in-toto attestation layers and fails on intact
# bytes (#7378, recorded in scripts/registry-restore-from-ghcr.sh).
#
# Exit codes: 0 every target verified; 1 a copy or a check failed (with one
# `::error::IRON_PROXY_MIRROR_FAIL stage=<stage> ...` line on stderr); 64 usage; 78 refused to run under xtrace (#7797).
# Output contract: one `IRON_PROXY_MIRROR target=<ref> digest=<D> children=ok ...` line per verified
# target, one `IRON_PROXY_MIRROR_SIGNED target=<repo>@<D>` per verified signature (mirror, verify) or
# one `IRON_PROXY_MIRROR_UNSIGNED_REFUSED target=<repo>@<D>` per refused unsigned copy (rehearse), then
# `IRON_PROXY_MIRROR_DONE mode=<mode> targets=<n> signed=<n> unsigned_refused=<n>`. The workflow
# requires that last line and the count of its mode's marker.
set -euo pipefail
# Never trace (#7797): this script handles a live credential, and a refusal conditional on the
# environment would open whenever the credential is acquired after this line.
case "$-" in
  *x*) printf '::error::[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797). Re-run without -x; if the caller did not pass -x, xtrace is inherited (unset SHELLOPTS or set +x in the caller)\n' >&2; exit 78 ;;
esac

usage() { echo "usage: iron-proxy-image-mirror.sh --mode <mirror|verify|rehearse|print-pin>" >&2; exit 64; }
[[ $# -eq 2 && "$1" == "--mode" ]] || usage
MODE="$2"
case "$MODE" in mirror|verify|rehearse|print-pin) ;; *) usage ;; esac

# One line, annotated for the Actions log; CR/LF in a message cannot forge a second line.
fail() { local msg="${2//[$'\r\n']/ }"; echo "::error::IRON_PROXY_MIRROR_FAIL stage=$1 ${msg}" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The GitHub token is sent only through the repo's bearer library (ADR-280, inline-wrapper clause:
# this script knows $ROOT, so the library is the form). A missing library is a hard failure.
# shellcheck source=scripts/lib/bearer-curl.sh
source "$ROOT/scripts/lib/bearer-curl.sh" || fail setup "could not load scripts/lib/bearer-curl.sh"
SIDECAR="$ROOT/apps/web-platform/infra/iron-proxy-image.provenance.md"
ZOT="127.0.0.1:5000"
# Existing private package pushed by this repository's own workflow; the rehearsal reads its
# visibility to prove the GHCR API path works with GITHUB_TOKEN before the first real mirror.
VISIBILITY_SELFTEST_PACKAGE="soleur-inngest-bootstrap"
# The signing identity, pinned. Only the mirror job of this workflow, on main, can produce a signature
# that verifies; the app image's COSIGN_IDENTITY_REGEXP (reusable-release.yml) does not. Offline, as
# ci-deploy.sh verifies on the host, so a stale trusted root fails here rather than there.
COSIGN_IDENTITY="https://github.com/jikig-ai/soleur/.github/workflows/iron-proxy-image-mirror.yml@refs/heads/main"
COSIGN_ISSUER="https://token.actions.githubusercontent.com"
COSIGN_WF_REPO="jikig-ai/soleur"
COSIGN_WF_REF="refs/heads/main"
TRUSTED_ROOT="$ROOT/apps/web-platform/infra/cosign-trusted-root.json"

# One row per field in the sidecar's Pin table: `| <field> | `<value>` |`. Zero or two rows refuse.
# The value is one backticked (or bare) cell, the same strict shape the guard test parses.
pin_field() {
  local field="$1" n val
  n="$(grep -cE "^\|[[:space:]]*${field}[[:space:]]*\|" "$SIDECAR" || true)"
  [[ "$n" == "1" ]] || fail pin "field ${field}: expected exactly 1 row, found ${n:-0}"
  val="$(sed -nE "s/^\|[[:space:]]*${field}[[:space:]]*\|[[:space:]]*\`?([^\`|]*)\`?[[:space:]]*\|.*$/\1/p" "$SIDECAR")" \
    || fail pin "field ${field}: could not read its row"
  val="${val%"${val##*[![:space:]]}"}"
  [[ -n "$val" ]] || fail pin "field ${field}: its row is not a single value cell"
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
command -v cosign >/dev/null || fail setup "cosign is not installed"
[[ -r "$TRUSTED_ROOT" ]] || fail setup "the cosign trusted root is not readable: ${TRUSTED_ROOT}"

# Bounded retry around registry restarts and tunnel resets; keeps the last exit status. Never use
# it inside a pipe. A $(...) capture keeps every attempt's output, so a partial failed try is
# concatenated with the next one: every capture below is shape-checked, which fails closed.
retry() {
  local n=0 rc=0
  until "$@"; do
    rc=$?; n=$((n + 1))
    [[ $n -ge 3 ]] && return "$rc"
    # Every call is `retry timeout -k 5 <secs> crane <sub> <ref>`: $5 $6 name the registry call.
    echo "IRON_PROXY_MIRROR_RETRY attempt=${n} rc=${rc} cmd=${5:-$1}:${6:-}" >&2
    sleep $((n * 5))
  done
}

# Prints the GHCR package's visibility, or `HTTP404` when the API answers 404 (a token no
# visibility value can take, so a body reading `absent` cannot pass for a missing package). Any other answer is
# a failure, never "private". The GitHub token rides the bearer library's stdin config, never argv.
ghcr_visibility() {
  local package="$1" org="${MIRROR_REPO%%/*}" out code body vis
  [[ -n "${GITHUB_TOKEN:-}" ]] || fail visibility "GITHUB_TOKEN is not set"
  # Shape first, so a refusal names the remedy instead of reaching bc_curl, whose own refusal (rc 2)
  # cannot be told from curl's exit 2 (ADR-280 decision 3). bc_ok trims trailing whitespace before
  # judging and sending; ghcr_login pipes the token to crane untrimmed (the Actions token has none).
  bc_ok_var GITHUB_TOKEN || {
    bc_refuse iron-proxy-image-mirror GITHUB_TOKEN || true
    fail visibility "GITHUB_TOKEN has an unexpected shape; not sent. Read the SOLEUR_CREDENTIAL_REFUSED line above. reason=control_char: the value carries a stray control byte (a paste or file artifact); re-export it. reason=token_shape, locally: export the output of gh auth token (after gh auth refresh -s read:packages). reason=token_shape on the workflow's own secrets.GITHUB_TOKEN: GitHub changed its token alphabet; widen bc_ok in scripts/lib/bearer-curl.sh, which every bearer-curl caller shares, and keep it within the RFC 6750 b64token alphabet (ADR-280)"
  }
  # rc is reported, never branched on: 64 = a refused argument, 78 = xtrace, 2 = a refusal (its
  # marker is above) or curl's own exit 2, anything else is curl's transport exit code.
  out="$(bc_curl iron-proxy-image-mirror 'Authorization:Bearer :GITHUB_TOKEN' -- \
    --proto '=https' -m 30 -sS -w '\n%{http_code}' -H 'Accept: application/vnd.github+json' \
    "https://api.github.com/orgs/${org}/packages/container/${package}")" \
    || fail visibility "could not reach the GitHub packages API for ${org}/${package} (rc=$?; no verdict; treat as not private): re-run the job; if it repeats, check githubstatus.com and the runner's network"
  code="${out##*$'\n'}"
  body="${out%$'\n'*}"
  case "$code" in
    404) printf 'HTTP404'; return 0 ;;
    200) ;;
    401|403) fail visibility "GitHub packages API answered HTTP ${code} for ${org}/${package}: this job's GITHUB_TOKEN cannot read the package; check the job's packages permission and the package's repository access; for a local run, gh auth refresh -s read:packages and re-export gh auth token (no verdict; treat as not private)" ;;
    5[0-9][0-9]) fail visibility "GitHub packages API answered HTTP ${code} for ${org}/${package}: a GitHub-side error; re-run the job (no verdict; treat as not private)" ;;
    *) fail visibility "GitHub packages API answered HTTP ${code} for ${org}/${package} (no verdict; treat as not private): re-run the job; if the same code repeats, look it up for this endpoint in GitHub's REST docs and check this job's packages permission" ;;
  esac
  vis="$(jq -r '.visibility // "unknown"' <<<"$body")" || fail visibility "unreadable packages API answer for ${org}/${package}"
  printf '%s' "$vis"
}

# A public package cannot be made private again (GitHub), so a public reading is answered by
# deleting the package and a CLO ruling (L6 (b)) before any re-run, never by flipping it back.
REMEDY="delete the package (a public package cannot be made private again; an operator action), record the window from push to deletion, and get a CLO ruling under L6 (b) before any re-run (ruling R-L8, knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md)"

assert_ghcr_private() {
  local package="$1" vis n=0
  vis="$(ghcr_visibility "$package")" || exit 1
  # The packages API can lag a first push, so in mirror mode (the only mode that pushes) a 404 is
  # re-read a few times. It still fails if it persists, but with no delete remedy: nothing public
  # was read. Elsewhere nothing was pushed, so the first 404 is already the verdict.
  while [[ "$MODE" == "mirror" && "$vis" == "HTTP404" && $n -lt 3 ]]; do
    n=$((n + 1))
    echo "IRON_PROXY_VISIBILITY_RETRY attempt=${n} package=${MIRROR_REPO%%/*}/${package} visibility=absent" >&2
    sleep $((n * 5))
    vis="$(ghcr_visibility "$package")" || exit 1
  done
  if [[ "$vis" == "HTTP404" ]]; then
    # Only mirror mode pushes. Elsewhere a 404 means the package is gone or this token cannot see
    # it, so re-running the same mode can never pass.
    case "$MODE" in
      mirror) fail visibility "GHCR package ${MIRROR_REPO%%/*}/${package} still reads absent (HTTP 404) after the push; no visibility verdict, so zot is not reached. Nothing public was read: re-run the workflow" ;;
      verify) fail visibility "GHCR package ${MIRROR_REPO%%/*}/${package} reads absent (HTTP 404) to this token; verify pushed nothing, so the package was deleted or is not linked to this repository. Confirm a green mirror run exists and re-run mirror mode, not verify" ;;
      *) fail visibility "GHCR self-test package ${MIRROR_REPO%%/*}/${package} reads absent (HTTP 404) to this token; nothing was pushed to it. It is missing, or this run's token cannot see it. rehearse is advisory: on a fork PR, whose token cannot see it, this is expected" ;;
    esac
  fi
  if [[ "$vis" != "private" ]]; then
    # The self-test package is not the mirror and this run pushed nothing to it: the delete remedy
    # would destroy an unrelated production package.
    [[ "$MODE" == "rehearse" ]] \
      && fail visibility "GHCR self-test package ${MIRROR_REPO%%/*}/${package} visibility is '${vis}', not private. It is not the mirror package and this run pushed nothing to it: do not delete it; find out who changed its visibility"
    fail visibility "GHCR package ${MIRROR_REPO%%/*}/${package} visibility is '${vis}', not private: ${REMEDY}"
  fi
  echo "IRON_PROXY_VISIBILITY package=${MIRROR_REPO%%/*}/${package} visibility=private"
}

# Before the first GHCR push: no package yet, or a private one. An existing public package fails
# before anything is written.
assert_ghcr_absent_or_private() {
  local package="$1" vis
  vis="$(ghcr_visibility "$package")" || exit 1
  [[ "$vis" == "HTTP404" || "$vis" == "private" ]] \
    || fail visibility "GHCR package ${MIRROR_REPO%%/*}/${package} already exists with visibility '${vis}': ${REMEDY}"
  [[ "$vis" == "HTTP404" ]] && vis="absent"
  echo "IRON_PROXY_VISIBILITY package=${MIRROR_REPO%%/*}/${package} visibility=${vis} phase=before-push"
}

# The cf-tunnel bridge can report success with no origin behind it (skip-docker-login callers get
# no origin proof), so prove zot answers before any registry verdict is read. 401 is an answer.
assert_zot_reachable() {
  local code
  code="$(curl --disable --noproxy '*' -m 15 -s -o /dev/null -w '%{http_code}' "http://${ZOT}/v2/")" || code="000"
  [[ "$code" == "200" || "$code" == "401" ]] || fail bridge "zot did not answer /v2/ through the bridge (HTTP ${code}); no registry verdict was read"
}

VERIFIED=0
SIGNED=0
REFUSED=0
INDEX_TYPES=" application/vnd.oci.image.index.v1+json application/vnd.docker.distribution.manifest.list.v2+json "
# The blobs an attestation manifest names: its config and every layer, one per line. A missing or
# null digest anywhere refuses (jq -e sees no output); none is skipped. The guard test runs this
# exact string on fixtures.
# shellcheck disable=SC2016 # jq variables, not shell expansions
ATTESTATION_BLOBS_JQ='[.config.digest] as $c | [.layers[]?.digest] as $l | select(($l | length) >= 1 and all(($c + $l)[]; type == "string")) | ($c + $l)[]'
# verify_target <ref with tag>
verify_target() {
  local ref="$1" repo got manifest media_type rows total child child_type ref_type arch plat=0 att=0 child_manifest blobs blob
  repo="${ref%:*}"
  got="$(retry timeout -k 5 60 crane digest "$ref")" || fail verify "crane digest failed for ${ref}"
  [[ "$got" =~ ^sha256:[0-9a-f]{64}$ ]] || fail verify "crane digest returned an unexpected shape for ${ref}"
  [[ "$got" == "$DIGEST" ]] || fail verify "digest at ${ref} is ${got}, pin is ${DIGEST}"
  manifest="$(retry timeout -k 5 60 crane manifest "${repo}@${DIGEST}")" || fail verify "could not read the index at ${repo}@${DIGEST}"
  media_type="$(jq -r '.mediaType // "-"' <<<"$manifest")" || fail verify "the index at ${ref} is not JSON"
  [[ "$INDEX_TYPES" == *" ${media_type} "* ]] || fail verify "${ref} is not an image index (mediaType ${media_type})"
  total="$(jq -e '.manifests | length' <<<"$manifest")" || fail verify "the index at ${ref} has no manifests list"
  [[ "$total" -ge 1 ]] || fail verify "the index at ${ref} lists no children"
  # Every optional field is sentinelled so no @tsv field is empty (an empty tab-separated field
  # shifts the rest left under `read`).
  rows="$(jq -r '.manifests[] | [.digest // "-", .mediaType // "-", (.annotations["vnd.docker.reference.type"] // "-"), (.platform.architecture // "-")] | @tsv' <<<"$manifest")" \
    || fail verify "could not list the children of ${ref}"
  while IFS=$'\t' read -r child child_type ref_type arch; do
    [[ "$child" =~ ^sha256:[0-9a-f]{64}$ ]] || fail verify "index child has an unexpected digest shape at ${ref}"
    [[ "$INDEX_TYPES" != *" ${child_type} "* ]] || fail verify "child ${child} at ${ref} is itself an index (nested index refused)"
    if [[ "$ref_type" == "attestation-manifest" ]]; then
      child_manifest="$(retry timeout -k 5 60 crane manifest "${repo}@${child}" </dev/null)" \
        || fail verify "could not read attestation manifest ${child} at ${repo}"
      blobs="$(jq -re "$ATTESTATION_BLOBS_JQ" <<<"$child_manifest")" \
        || fail verify "attestation manifest ${child} at ${repo} has no config or no layers"
      while IFS= read -r blob; do
        [[ "$blob" =~ ^sha256:[0-9a-f]{64}$ ]] || fail verify "attestation ${child} lists a blob with an unexpected shape"
        # crane checks the streamed bytes against the digest and exits non-zero on a mismatch
        # (the verify_blobs_of precedent in scripts/registry-restore-from-ghcr.sh).
        retry timeout -k 5 120 crane blob "${repo}@${blob}" </dev/null >/dev/null \
          || fail verify "attestation blob ${blob} at ${repo} is missing or does not match its digest"
      done <<<"$blobs"
      att=$((att + 1))
    else
      [[ "$arch" != "-" && "$arch" != "unknown" ]] || fail verify "child ${child} at ${ref} is neither an attestation nor a platform image"
      retry timeout -k 5 300 crane validate --remote "${repo}@${child}" </dev/null >/dev/null \
        || fail verify "platform child ${child} failed crane validate at ${repo}"
      plat=$((plat + 1))
    fi
  done <<<"$rows"
  [[ "$plat" -ge 1 ]] || fail verify "${ref} has no platform child"
  # Proves the loop saw every child (a command reading the loop's stdin would cut it short).
  [[ $((plat + att)) -eq "$total" ]] || fail verify "${ref}: checked $((plat + att)) of ${total} children"
  echo "IRON_PROXY_MIRROR target=${ref} digest=${DIGEST} children=ok platforms=${plat} attestations=${att}"
  VERIFIED=$((VERIFIED + 1))
}

# The one cosign read: verify <repo>@<digest> offline with the pinned identity. Its only callers are
# assert_signed and assert_unsigned_refused, and both pass the digest form, never a tag.
cosign_verify() {
  timeout -k 5 120 cosign verify --offline --trusted-root="$TRUSTED_ROOT" --certificate-identity "$COSIGN_IDENTITY" \
    --certificate-oidc-issuer "$COSIGN_ISSUER" --certificate-github-workflow-repository "$COSIGN_WF_REPO" \
    --certificate-github-workflow-ref "$COSIGN_WF_REF" "${1:?}" </dev/null
}

# Every non-zero answer refuses: no signature, a signature by any other identity, an unreadable trusted
# root, a registry fault. None of them is retried: a re-run of the mode is the retry.
assert_signed() {
  local repo="$1" rc=0 err last
  err="$(cosign_verify "${repo}@${DIGEST}" 2>&1 >/dev/null)" || rc=$?
  last="${err##*$'\n'}"
  [[ "$rc" -eq 0 ]] || fail signature "cosign verify refused ${repo}@${DIGEST} with the pinned identity (rc=${rc}): ${last}. Nothing downstream of this check ran"
  echo "IRON_PROXY_MIRROR_SIGNED target=${repo}@${DIGEST} identity=pinned"
  SIGNED=$((SIGNED + 1))
}

# Rehearse has no OIDC token, so nothing signs; the real cosign must REFUSE the unsigned copy, and only
# the measured unsigned answer counts (cosign v3.1.1: exit 10 and this exact stderr line). A flag typo,
# an unreadable trusted root or an unreachable registry exits 1 with other text and fails the run, so a
# broken call cannot pass as a refusal.
assert_unsigned_refused() {
  local repo="$1" rc=0 err last
  err="$(cosign_verify "${repo}@${DIGEST}" 2>&1 >/dev/null)" || rc=$?
  last="${err##*$'\n'}"
  [[ "$rc" -ne 0 ]] || fail rehearse-signature "cosign verify ACCEPTED the unsigned rehearsal copy ${repo}@${DIGEST}: the pinned identity check cannot refuse"
  if [[ "$rc" -ne 10 ]] || ! grep -qxF 'Error: no signatures found' <<<"$err"; then
    fail rehearse-signature "cosign verify failed on ${repo}@${DIGEST} for a reason other than a missing signature (rc=${rc}): ${last}. A broken call is not a refusal"
  fi
  echo "IRON_PROXY_MIRROR_UNSIGNED_REFUSED target=${repo}@${DIGEST}"
  REFUSED=$((REFUSED + 1))
}

# The one cosign write: keyless-sign the GHCR index by digest (the mirror job's OIDC token). Mirror mode
# only, after the GHCR copy is checked and before anything reaches zot.
sign() {
  echo "IRON_PROXY_MIRROR_SIGN ref=${GHCR_REPO}@${DIGEST}"
  timeout -k 5 180 cosign sign --yes "${GHCR_REPO}@${DIGEST}" </dev/null || fail sign "cosign sign failed for ${GHCR_REPO}@${DIGEST}; nothing reached zot. Re-run mirror mode (the GHCR copy is digest-identical, so a re-run re-signs it)"
}

copy() {
  local src="$1" dst="$2"
  echo "IRON_PROXY_MIRROR_COPY src=${src} dst=${dst}"
  retry timeout -k 5 180 crane copy "$src" "$dst" </dev/null || fail copy "crane copy ${src} -> ${dst} failed after 3 attempts"
}

ghcr_login() {
  [[ -n "${GITHUB_TOKEN:-}" && -n "${GITHUB_ACTOR:-}" ]] || fail setup "GITHUB_TOKEN and GITHUB_ACTOR are required"
  printf '%s' "$GITHUB_TOKEN" | crane auth login ghcr.io -u "$GITHUB_ACTOR" --password-stdin >/dev/null \
    || fail setup "crane could not log in to ghcr.io"
}

SRC="${UPSTREAM_REPO}@${DIGEST}"
GHCR_REPO="ghcr.io/${MIRROR_REPO}"
ZOT_REPO="${ZOT}/${MIRROR_REPO}"
GHCR_REF="${GHCR_REPO}:${MIRROR_TAG}"
ZOT_REF="${ZOT_REPO}:${MIRROR_TAG}"
# The signature's tag: cosign keys it on the signed digest (the referrers tag scheme GHCR serves).
GHCR_SIG="${GHCR_REPO}:sha256-${DIGEST#sha256:}"
ZOT_SIG="${ZOT_REPO}:sha256-${DIGEST#sha256:}"
PACKAGE="${MIRROR_REPO#*/}"

case "$MODE" in
  rehearse)
    A_REPO="${ZOT}/rehearse/a"
    B_REPO="${ZOT}/rehearse/b"
    A="${A_REPO}:${MIRROR_TAG}"
    B="${B_REPO}:${MIRROR_TAG}"
    copy "$SRC" "$A"
    verify_target "$A"
    assert_unsigned_refused "$A_REPO"
    assert_ghcr_private "$VISIBILITY_SELFTEST_PACKAGE"
    copy "$A" "$B"
    verify_target "$B"
    assert_unsigned_refused "$B_REPO"
    ;;
  mirror)
    ghcr_login
    # A dead bridge fails here, before anything is written.
    assert_zot_reachable
    # A public GHCR package is redistribution (CLO ruling L3): refuse an existing public package
    # before the push, and read the new package's visibility right after it, before any check
    # that could fail first and before the copy reaches zot.
    assert_ghcr_absent_or_private "$PACKAGE"
    copy "$SRC" "$GHCR_REF"
    assert_ghcr_private "$PACKAGE"
    verify_target "$GHCR_REF"
    # Signed and verified at GHCR before anything reaches zot, so zot never holds an unsigned copy
    # this run produced.
    sign
    assert_signed "$GHCR_REPO"
    copy "$GHCR_REF" "$ZOT_REF"
    copy "$GHCR_SIG" "$ZOT_SIG"
    verify_target "$ZOT_REF"
    assert_signed "$ZOT_REPO"
    ;;
  verify)
    ghcr_login
    [[ -n "${ZOT_PULL_USER:-}" && -n "${ZOT_PULL_TOKEN:-}" ]] || fail setup "ZOT_PULL_USER and ZOT_PULL_TOKEN are required"
    printf '%s' "$ZOT_PULL_TOKEN" | crane auth login "$ZOT" -u "$ZOT_PULL_USER" --password-stdin >/dev/null \
      || fail setup "crane could not log in to zot through the bridge"
    assert_zot_reachable
    assert_ghcr_private "$PACKAGE"
    verify_target "$GHCR_REF"
    assert_signed "$GHCR_REPO"
    verify_target "$ZOT_REF"
    assert_signed "$ZOT_REPO"
    ;;
esac

[[ "$VERIFIED" -eq 2 ]] || fail count "verified ${VERIFIED} targets, expected 2"
if [[ "$MODE" == "rehearse" ]]; then
  [[ "$REFUSED" -eq 2 && "$SIGNED" -eq 0 ]] || fail count "rehearse saw ${REFUSED} unsigned refusals and ${SIGNED} signatures, expected 2 and 0"
else
  [[ "$SIGNED" -eq 2 && "$REFUSED" -eq 0 ]] || fail count "${MODE} verified ${SIGNED} signatures, expected 2"
fi
echo "IRON_PROXY_MIRROR_DONE mode=${MODE} targets=${VERIFIED} signed=${SIGNED} unsigned_refused=${REFUSED}"
