#!/usr/bin/env bash
# iron-proxy-image-mirror.sh — publish our own iron-proxy image to our registries and prove it landed
# (gate A-5 of the 2026-11-18 DPIA re-screen, PR-2 of #11637, ADR-325; our own build since #14436).
#
# Usage: iron-proxy-image-mirror.sh --mode <check-candidate|publish-ghcr|sign-ghcr|mirror-zot|verify|
#                                           verify-candidate|rehearse|print-pin|print-candidate|print-rehearsal>
#
# Two images: the PIN (rows digest and mirror_tag of the pin file) is what releases use; the CANDIDATE (row
# candidate, a recipe under apps/web-platform/infra/iron-proxy-build/) is what a publishing run writes. One
# block below selects between them. Publishing never touches the pin.
#
#   print-pin        print the parsed pin file (no network). Used by the guard test.
#   print-candidate  print the candidate's tag; fails when there is none.
#   print-rehearsal  print the tag a rehearsal builds: the candidate, else the pin when it has a recipe, else
#                    an empty line and a note.
#   check-candidate  before publishing: APPROVED_INDEX_DIGEST (the digest the owner read) equals the recipe's,
#                    and main, read again now, still names this candidate with a byte-identical recipe. A re-run
#                    of a failed job does not ask for the owner's click again, so publish-ghcr (before the build
#                    and again before the push) and sign-ghcr run this. mirror-zot does not: it copies an image
#                    that is already signed.
#   rehearse         push the built layout to a throwaway registry inside the runner, copy it once more, check
#                    both copies as production is checked, and require the real cosign to REFUSE each unsigned
#                    copy (no OIDC here, so nothing signs). Needs no token. With no candidate it rehearses the
#                    pin's recipe and takes the expected digest from the built layout, because a newer BuildKit
#                    writes other index bytes; the build script alone compares those with the recipe.
#   publish-ghcr     push the built layout to ghcr.io/<mirror_repo>:<tag>, unless that tag already holds other
#                    bytes. The job that runs it built the layout and has no id-token. PRODUCTION WRITE:
#                    operator go-ahead only.
#   sign-ghcr        keyless-sign that image with the mirror workflow's own identity (only if no signature
#                    already verifies), verify it, and confirm the signature tag is present. Runs in the
#                    workflow's only job with id-token: write, which builds nothing. PRODUCTION WRITE.
#   mirror-zot       re-checks the GHCR copy and its signature, refuses when the tag at zot already holds other
#                    bytes, then copies the signature tag and THEN the image to 127.0.0.1:5000/<mirror_repo> (zot through the cf-tunnel bridge) and verifies
#                    both. Runs after sign-ghcr, in a job with no id-token. PRODUCTION WRITE.
#   verify           read-only re-check of both production copies of the PIN and both signatures. Both copies are
#                    read even when the package is not private or the first copy fails, so one run says which
#                    registry is affected.
#   verify-candidate the same for the candidate (run >= 3 h after publishing, so zot retention has had its
#                    chance to prune).
#
# Signing (obligation 8 of the dependency review; PR-3a0 of #11637, CTO F22 and F36-F50, recorded in
# knowledge-base/project/specs/archive/20261206-184125-feat-credential-broker-pr3a0-11637/decision-challenges.md): the index is
# signed ONCE, at GHCR. cosign v3.1.1 writes the bundle as an OCI referrer (its child carries `subject`)
# and, because GHCR has no referrers API, also at the fallback tag sha256-<hex> (measured on GHCR
# 2026-12-06). That tag is copied to zot like any other tag, where zot indexes the child as a referrer.
# Every verification is offline against the trusted root ci-deploy.sh uses, with EXACTLY one of the two
# identity pairs below (the mirror workflow on main, under either org during the ADR-340 transfer).
# cosign signs only in sign() and verifies only in cosign_verify(); the guard test pins both bodies.
#
# The only argument is --mode. The image, digest and tag come from the pin file and the recipe; any other
# argument is refused. The built layout is always $RUNNER_TEMP/iron-proxy/layout. Every copy is digest-preserving (crane copies the index bytes unchanged), and every
# target is checked: digest equals the pin, each platform child passes `crane validate --remote`,
# each attestation child's blobs are present and hash to their digests, and (outside rehearse) the
# index carries a signature that verifies with the pinned identity. A whole-index `crane validate`
# is NOT used: it gunzips the in-toto attestation layers and fails on intact bytes (#7378, recorded in
# scripts/registry-restore-from-ghcr.sh).
#
# Exit codes: 0 every target verified; 1 a copy or a check failed (with one
# `::error::IRON_PROXY_MIRROR_FAIL stage=<stage> ...` line on stderr; the verify modes print one per
# bad copy, and one more when the package is not private.
# Signature failures carry a `reason=` token: unsigned, identity_mismatch, not_verified, timeout, infra, accepted,
# unexpected_answer, sig_tag_absent; a tag that could not be read carries reason=absent or reason=infra,
# and a part of the image that could not be read or checked carries reason=incomplete. Each
# failure names the remedy for its reason); 64 usage;
# 78 refused to run under xtrace (#7797).
# Output contract: one `IRON_PROXY_MIRROR target=<ref> digest=<D> children=ok ...` line per verified
# target, one `IRON_PROXY_MIRROR_SIGNED target=<repo>@<D> pair=<org/repo>` per verified signature or
# one `IRON_PROXY_MIRROR_UNSIGNED_REFUSED target=<repo>@<D>` per refused unsigned copy (rehearse), then
# `IRON_PROXY_MIRROR_DONE mode=<mode> targets=<n> signed=<n> unsigned_refused=<n>`. The workflow
# requires that last line and the count and targets of its mode's marker.
set -euo pipefail
# Never trace (#7797): this script handles a live credential, and a refusal conditional on the
# environment would open whenever the credential is acquired after this line.
case "$-" in
  *x*) printf '::error::[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797). Re-run without -x; if the caller did not pass -x, xtrace is inherited (unset SHELLOPTS or set +x in the caller)\n' >&2; exit 78 ;;
esac

MODES="check-candidate|publish-ghcr|sign-ghcr|mirror-zot|verify|verify-candidate|rehearse|print-pin|print-candidate|print-rehearsal"
usage() { echo "usage: iron-proxy-image-mirror.sh --mode <${MODES}>" >&2; exit 64; }
[[ $# -eq 2 && "$1" == "--mode" ]] || usage
MODE="$2"
case "$MODE" in *"|"* | "") usage ;; esac
case "|${MODES}|" in *"|${MODE}|"*) ;; *) usage ;; esac

# One line, annotated for the Actions log; CR/LF in a message cannot forge a second line.
fail() { local msg="${2//[$'\r\n']/ }"; echo "::error::IRON_PROXY_MIRROR_FAIL stage=$1 ${msg}" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
# The GitHub token is sent only through the repo's bearer library (ADR-280, inline-wrapper clause:
# this script knows $ROOT, so the library is the form). A missing library is a hard failure.
# shellcheck source=scripts/lib/bearer-curl.sh
source "$ROOT/scripts/lib/bearer-curl.sh" || fail setup "could not load scripts/lib/bearer-curl.sh"
SIDECAR="$ROOT/apps/web-platform/infra/iron-proxy-image.provenance.md"
ZOT="127.0.0.1:5000"
BUILD_SCRIPT="$ROOT/scripts/iron-proxy-build.sh"
RECIPE_PATH="apps/web-platform/infra/iron-proxy-build"
SIDECAR_PATH="apps/web-platform/infra/iron-proxy-image.provenance.md"
OWN_TAG_RE='^v[0-9]+\.[0-9]+\.[0-9]+-soleur\.[1-9][0-9]*$'
# The signing identity, pinned as two exact (identity, repository) pairs in the order ci-deploy.sh's
# COSIGN_WORKFLOW_REPOSITORIES uses: the mirror workflow on main under the current org and under the
# org ADR-340 transfers it to (CTO F43). A signature verifies when EITHER pair matches all four exact
# flags; no regexp. A signature from any other workflow (for example the app image's release
# workflow, which ci-deploy.sh's COSIGN_IDENTITY_REGEXP admits) does not verify here (measured
# 2026-12-06). Offline, as ci-deploy.sh verifies on the host. The identities are also the pins PR-3b's
# build-time verify must use (CTO F49).
COSIGN_IDENTITIES=("https://github.com/jikig-ai/soleur/.github/workflows/iron-proxy-image-mirror.yml@refs/heads/main" "https://github.com/soleur-ai/soleur/.github/workflows/iron-proxy-image-mirror.yml@refs/heads/main")
COSIGN_WF_REPOS=("jikig-ai/soleur" "soleur-ai/soleur")
COSIGN_ISSUER="https://token.actions.githubusercontent.com"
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
PIN_DIGEST="$(pin_field digest)"
MIRROR_REPO="$(pin_field mirror_repo)"
PIN_TAG="$(pin_field mirror_tag)"
CANDIDATE="$(pin_field candidate)"
[[ "$PIN_DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || fail pin "digest has the wrong shape"
[[ "$MIRROR_REPO" =~ ^jikig-ai/[a-z0-9._-]+$ ]] || fail pin "mirror_repo has the wrong shape"
[[ "$PIN_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-soleur\.[1-9][0-9]*)?$ ]] || fail pin "mirror_tag has the wrong shape"
[[ "$CANDIDATE" == "none" || "$CANDIDATE" =~ $OWN_TAG_RE ]] || fail pin "candidate must be one vX.Y.Z-soleur.N tag or none"

# The digest a recipe expects, read by the one recipe parser.
recipe_digest() {
  local lines
  lines="$(bash "$BUILD_SCRIPT" --print-recipe "$1")" || fail recipe "the recipe of ${1} is missing or refused (the line above says why)"
  lines="${lines##*INDEX_DIGEST=}"
  [[ "$lines" =~ ^sha256:[0-9a-f]{64}$ ]] || fail recipe "the recipe of ${1} gave no index digest"
  printf '%s' "$lines"
}

LAYOUT="${RUNNER_TEMP:-/nonexistent}/iron-proxy/layout"
# The digest of the built layout: index.json is what the registry will serve under it.
layout_digest() {
  local got
  [[ -f "$LAYOUT/index.json" ]] || fail layout "no built layout at ${LAYOUT}"
  got="$(sha256sum "$LAYOUT/index.json")" || fail layout "could not hash the layout's index"
  printf 'sha256:%s' "${got%% *}"
}

case "$MODE" in
  print-pin)
    printf 'digest=%s\nmirror_repo=%s\nmirror_tag=%s\ncandidate=%s\n' "$PIN_DIGEST" "$MIRROR_REPO" "$PIN_TAG" "$CANDIDATE"
    exit 0
    ;;
  print-rehearsal)
    if [[ "$CANDIDATE" != "none" ]]; then
      printf '%s\n' "$CANDIDATE"
    elif [[ "$PIN_TAG" =~ $OWN_TAG_RE ]]; then
      printf '%s\n' "$PIN_TAG"
    else
      echo "IRON_PROXY_MIRROR_NOTE nothing to rehearse: there is no candidate, and the pin ${PIN_TAG} is not our own build" >&2
      printf '\n'
    fi
    exit 0
    ;;
esac

# --- selection: the only writer of DIGEST and MIRROR_TAG. `verify` always means the pin, because the release
# failure message sends people to it after a possible tamper. Nothing else falls back to the pin, except a
# rehearsal with no candidate: it uses the pin's tag and the digest that was built.
case "${MODE}:${CANDIDATE}" in
  verify:*) DIGEST="$PIN_DIGEST" MIRROR_TAG="$PIN_TAG" ;;
  rehearse:none) DIGEST="$(layout_digest)" MIRROR_TAG="$PIN_TAG" || exit 1 ;;
  *:none) fail candidate "the pin file names no candidate (candidate = none), so there is nothing to publish or to check. To publish, set the row to a recipe's tag in a pull request" ;;
  *) DIGEST="$(recipe_digest "$CANDIDATE")" MIRROR_TAG="$CANDIDATE" || exit 1 ;;
esac
# --- end of selection

if [[ "$MODE" == "print-candidate" ]]; then
  printf '%s\n' "$MIRROR_TAG"
  exit 0
fi

# The candidate this run was started for may have been withdrawn or corrected while it waited.
if [[ "$MODE" == "check-candidate" ]]; then
  [[ "${APPROVED_INDEX_DIGEST:-}" == "$DIGEST" ]] \
    || fail candidate "the run's index_digest is not the digest in the recipe of ${MIRROR_TAG}: read the recipe on main and dispatch again with its INDEX_DIGEST"
  recipe="${RECIPE_PATH}/${MIRROR_TAG}.env"
  scratch="$(mktemp -d)" || fail setup "could not create a scratch directory"
  trap 'rm -rf "$scratch"' EXIT
  for try in 1 2 3; do
    GIT_TERMINAL_PROMPT=0 timeout -k 5 60 git -C "$ROOT" fetch -q --depth=1 origin refs/heads/main && break
    [[ "$try" -lt 3 ]] || fail candidate "could not read main again; re-run the failed job"
    sleep $((try * 5))
  done
  main="$(git -C "$ROOT" rev-parse --verify FETCH_HEAD)" || fail candidate "could not read main's commit"
  git -C "$ROOT" show "${main}:${SIDECAR_PATH}" >"$scratch/pin.md" || fail candidate "could not read the pin file on main"
  now="$(SIDECAR="$scratch/pin.md" && pin_field candidate)" || exit 1
  [[ "$now" == "$MIRROR_TAG" ]] || fail candidate "main now names candidate '${now}', this run was started for ${MIRROR_TAG}: it was withdrawn or replaced. Do not re-run; dispatch a new run for the new candidate"
  git -C "$ROOT" show "${main}:${recipe}" >"$scratch/recipe.env" || fail candidate "main has no recipe for ${MIRROR_TAG}"
  cmp -s "$scratch/recipe.env" "$ROOT/$recipe" || fail candidate "the recipe of ${MIRROR_TAG} on main differs from this run's. Do not re-run; dispatch a new run"
  echo "IRON_PROXY_MIRROR_CANDIDATE tag=${MIRROR_TAG} digest=${DIGEST} main=${main} still=yes"
  exit 0
fi

command -v crane >/dev/null || fail setup "crane is not installed"
command -v jq >/dev/null || fail setup "jq is not installed"
# publish-ghcr neither signs nor checks a signature, so its job does not install cosign.
if [[ "$MODE" != "publish-ghcr" ]]; then
  command -v cosign >/dev/null || fail setup "cosign is not installed"
  [[ -r "$TRUSTED_ROOT" ]] || fail setup "the cosign trusted root is not readable: ${TRUSTED_ROOT}"
fi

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
# deleting the package and a CLO ruling (L6 (b)) before anything is written to GHCR again, never by flipping it back. The deletion also
# removes the pin's copy, so the runbook has steps before and after it. Any other value is no proof of a public package.
REMEDY="follow \"The GHCR package reads public\" in knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md: read zot first, then the owner decides on deleting the package, and a CLO ruling under L6 (b) comes before anything is written to GHCR again (ruling R-L8)"

refuse_visibility() {
  local package="$1" vis="$2"
  [[ "$vis" != "public" ]] || fail visibility "GHCR package ${MIRROR_REPO%%/*}/${package} visibility is 'public', not private: ${REMEDY}"
  fail visibility "GHCR package ${MIRROR_REPO%%/*}/${package} visibility reads '${vis}' (no verdict; treat as not private). Delete nothing: re-run the job once, and if it repeats ask the CTO agent"
}

assert_ghcr_private() {
  local package="$1" vis n=0
  vis="$(ghcr_visibility "$package")" || exit 1
  # The packages API can lag a first push, so in publish-ghcr mode (the only mode that pushes to GHCR) a 404 is
  # re-read a few times. It still fails if it persists, but with no delete remedy: nothing public
  # was read. Elsewhere nothing was pushed, so the first 404 is already the verdict.
  while [[ "$MODE" == "publish-ghcr" && "$vis" == "HTTP404" && $n -lt 3 ]]; do
    n=$((n + 1))
    echo "IRON_PROXY_VISIBILITY_RETRY attempt=${n} package=${MIRROR_REPO%%/*}/${package} visibility=absent" >&2
    sleep $((n * 5))
    vis="$(ghcr_visibility "$package")" || exit 1
  done
  if [[ "$vis" == "HTTP404" ]]; then
    # Only publish-ghcr mode pushes to GHCR. Elsewhere a 404 means the package is gone or this token cannot see
    # it, so re-running the same mode can never pass.
    case "$MODE" in
      publish-ghcr) fail visibility "GHCR package ${MIRROR_REPO%%/*}/${package} still reads absent (HTTP 404) after the push; no visibility verdict, so nothing is signed and zot is not reached. Nothing public was read: re-run the failed job" ;;
      *) fail visibility "GHCR package ${MIRROR_REPO%%/*}/${package} reads absent (HTTP 404) to this token; this mode pushed nothing to GHCR, so the package was deleted or is not linked to this repository. Confirm the package exists, then follow \"Lost copy or tamper?\" in knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md" ;;
    esac
  fi
  [[ "$vis" == "private" ]] || refuse_visibility "$package" "$vis"
  echo "IRON_PROXY_VISIBILITY package=${MIRROR_REPO%%/*}/${package} visibility=private"
}

# Before the first GHCR push: no package yet, or a private one. An existing public package fails
# before anything is written.
assert_ghcr_absent_or_private() {
  local package="$1" vis
  vis="$(ghcr_visibility "$package")" || exit 1
  [[ "$vis" == "HTTP404" || "$vis" == "private" ]] || refuse_visibility "$package" "$vis"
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
# A dropped connection and a damaged copy answer alike here.
INCOMPLETE="Re-run the failed job once. If it repeats, treat it as a possible tamper and follow knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md"
# verify_target <ref with tag>
verify_target() {
  local ref="$1" repo got rc=0 manifest media_type rows total child child_type ref_type arch plat=0 att=0 child_manifest blobs blob
  repo="${ref%:*}"
  got="$(retry timeout -k 5 60 crane digest "$ref" 2>&1 </dev/null)" || rc=$?
  [[ "$got" == *$'\n'* ]] && printf '%s\n' "${got%$'\n'*}" >&2
  # The last attempt only, as in assert_sig_tag_at_ghcr: absent and unreadable have different remedies.
  got="${got##*$'\n'}"
  if [[ "$rc" -ne 0 ]]; then
    case "$got" in
      *MANIFEST_UNKNOWN* | *NAME_UNKNOWN* | *"404 Not Found"*) fail verify "reason=absent the registry has no image at ${ref}. Right after a push or a copy, re-run the failed job once. Otherwise follow \"Lost copy or tamper?\" in knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md" ;;
      *) fail verify "reason=infra ${ref} could not be read (rc=${rc}): ${got}. Re-run the failed job" ;;
    esac
  fi
  [[ "$got" =~ ^sha256:[0-9a-f]{64}$ ]] || fail verify "crane digest returned an unexpected shape for ${ref}"
  [[ "$got" == "$DIGEST" ]] || fail verify "digest at ${ref} is ${got}, expected ${DIGEST}"
  manifest="$(retry timeout -k 5 60 crane manifest "${repo}@${DIGEST}")" || fail verify "reason=infra could not read the index at ${repo}@${DIGEST}. Re-run the failed job"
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
        || fail verify "reason=incomplete could not read attestation manifest ${child} at ${repo}. ${INCOMPLETE}"
      blobs="$(jq -re "$ATTESTATION_BLOBS_JQ" <<<"$child_manifest")" \
        || fail verify "attestation manifest ${child} at ${repo} has no config or no layers"
      while IFS= read -r blob; do
        [[ "$blob" =~ ^sha256:[0-9a-f]{64}$ ]] || fail verify "attestation ${child} lists a blob with an unexpected shape"
        # crane checks the streamed bytes against the digest and exits non-zero on a mismatch
        # (the verify_blobs_of precedent in scripts/registry-restore-from-ghcr.sh).
        retry timeout -k 5 120 crane blob "${repo}@${blob}" </dev/null >/dev/null \
          || fail verify "reason=incomplete attestation blob ${blob} at ${repo} could not be read, is missing or does not match its digest. ${INCOMPLETE}"
      done <<<"$blobs"
      att=$((att + 1))
    else
      [[ "$arch" != "-" && "$arch" != "unknown" ]] || fail verify "child ${child} at ${ref} is neither an attestation nor a platform image"
      retry timeout -k 5 300 crane validate --remote "${repo}@${child}" </dev/null >/dev/null \
        || fail verify "reason=incomplete platform child ${child} failed crane validate at ${repo}. ${INCOMPLETE}"
      plat=$((plat + 1))
    fi
  done <<<"$rows"
  [[ "$plat" -ge 1 ]] || fail verify "${ref} has no platform child"
  # Proves the loop saw every child (a command reading the loop's stdin would cut it short).
  [[ $((plat + att)) -eq "$total" ]] || fail verify "${ref}: checked $((plat + att)) of ${total} children"
  echo "IRON_PROXY_MIRROR target=${ref} digest=${DIGEST} children=ok platforms=${plat} attestations=${att}"
  VERIFIED=$((VERIFIED + 1))
}

# One predicate for the measured unsigned answer (cosign v3.1.1, 2026-12-06): exit 10 and exactly this
# stderr line. A repository that does not exist answers the same (measured), and a signature tag whose
# image is absent VERIFIES (exit 0, measured on zot v2.1.22, 2026-12-06): a verified signature never proves
# the image is there, so every probe runs only after verify_target has read the same repository.
is_unsigned_answer() { [[ "$1" -eq 10 ]] && grep -qxF 'Error: no signatures found' <<<"$2"; }

# The one cosign read: verify <ref> offline with identity pair <index>. Its only caller is
# probe_signature, which passes the digest form, never a tag.
# SOLEUR-DEBT(#6005): --offline is deprecated and removed in cosign v4; it is inert under the pinned
# v3.1.1. Upgrade trigger: the next cosign-release bump here or COSIGN_IMAGE bump in ci-deploy.sh.
cosign_verify() {
  timeout -k 5 120 cosign verify --offline --trusted-root="$TRUSTED_ROOT" --certificate-identity "${COSIGN_IDENTITIES[$2]:?}" \
    --certificate-oidc-issuer "$COSIGN_ISSUER" --certificate-github-workflow-repository "${COSIGN_WF_REPOS[$2]:?}" \
    --certificate-github-workflow-ref "$COSIGN_WF_REF" "${1:?}" </dev/null
}

# probe_signature <repo>: prints exactly one verdict line for <repo>@DIGEST and never exits, so it is
# safe inside $(...). `signed pair=<org/repo>` when any identity pair verifies; `unsigned` when every
# pair gives the measured unsigned answer; otherwise `refused reason=<reason> pair=<org/repo> rc=<n>
# <last stderr line>` for the pair whose answer ranks highest: timeout, then infra, then not_verified,
# then identity_mismatch. A transient answer outranks a mismatch, because after the ADR-340 transfer one
# pair always answers identity_mismatch and must not hide the other pair's timeout.
probe_signature() {
  local ref="${1:?}@${DIGEST}" i rc err last other="" rank=0 r unsigned=0 reason
  for i in "${!COSIGN_IDENTITIES[@]}"; do
    rc=0
    err="$(cosign_verify "$ref" "$i" 2>&1 >/dev/null)" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
      printf 'signed pair=%s\n' "${COSIGN_WF_REPOS[$i]}"
      return 0
    fi
    if is_unsigned_answer "$rc" "$err"; then
      unsigned=$((unsigned + 1))
      continue
    fi
    # An if-chain, not a `case` on the exit code: the bearer-library sweep refuses any rc-keyed case
    # (bc_curl's rc 2 is ambiguous there), and this classification never needs one.
    reason=infra r=3
    if [[ "$rc" -eq 124 || "$rc" -eq 137 ]]; then
      reason=timeout r=4
    # A certificate from another workflow identity (measured 2026-12-06 on a real keyless signature).
    elif [[ "$err" == *"failed to verify certificate identity"* || "$err" == *"none of the expected identities matched"* ]]; then
      reason=identity_mismatch r=1
    # A signature that does not verify for another cause: no matching log entry (measured on a
    # key-signed copy) or, by inference and not yet measured, a trusted root gone stale after a
    # Sigstore key rotation.
    elif [[ "$err" == *"no matching attestations"* || "$err" == *"no matching signatures"* ]]; then
      reason=not_verified r=2
    fi
    if [[ "$r" -gt "$rank" ]]; then
      rank="$r"
      last="${err##*$'\n'}"
      other="reason=${reason} pair=${COSIGN_WF_REPOS[$i]} rc=${rc} ${last//[$'\r\n']/ }"
    fi
  done
  if [[ -z "$other" && "$unsigned" -eq "${#COSIGN_IDENTITIES[@]}" ]]; then
    printf 'unsigned\n'
  else
    printf 'refused %s\n' "${other:-reason=infra pair=- rc=- no identity pair answered}"
  fi
}

# Refuses on every verdict but `signed`, with the remedy for that reason and, for unsigned, that mode and
# target. A "re-run" is `gh run rerun <run-id> --failed`; sign-ghcr signs only while nothing verifies.
assert_signed() {
  local repo="$1" verdict
  verdict="$(probe_signature "$repo")"
  case "$verdict" in
    "signed pair="*)
      echo "IRON_PROXY_MIRROR_SIGNED target=${repo}@${DIGEST} ${verdict#signed }"
      SIGNED=$((SIGNED + 1))
      return 0
      ;;
  esac
  case "${verdict}:${MODE}:${repo}" in
    "unsigned:sign-ghcr:${GHCR_REPO}") fail signature "reason=unsigned ${repo}@${DIGEST} reads unsigned right after it was signed: GHCR read-after-write lag. Re-run the failed job; it signs again only if the signature is still absent" ;;
    "unsigned:mirror-zot:${GHCR_REPO}") fail signature "reason=unsigned ${repo}@${DIGEST} lost the signature sign-ghcr verified: treat it as a possible tamper and follow knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md. A re-run of mirror-zot cannot sign" ;;
    "unsigned:verify:${ZOT_REPO}" | "unsigned:verify-candidate:${ZOT_REPO}") fail signature "reason=unsigned ${repo}@${DIGEST} carries no signature. When this same run found the GHCR copy right and signed, zot lost the signature tag: follow the lost-copy steps. Otherwise treat it as a possible tamper. Both are in knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md" ;;
    "unsigned:verify-candidate:"*) fail signature "reason=unsigned ${repo}@${DIGEST} carries no signature. When the mode=mirror run of this candidate has not finished, let it finish first. When it was green, treat this as a possible tamper and follow knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md" ;;
    "unsigned:verify:"*) fail signature "reason=unsigned ${repo}@${DIGEST} carries no signature from the pinned identity pairs: treat it as a possible tamper and follow knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md" ;;
    unsigned:*) fail signature "reason=unsigned ${repo}@${DIGEST} carries no signature although its signature tag was just written there. Escalate to the CTO agent with this line: a re-run does not sign at zot" ;;
    "refused reason=identity_mismatch "*) fail signature "${verdict#refused } at ${repo}@${DIGEST}. A signature from another workflow identity: do not re-run; compare the pinned identity pairs with the repository and org names" ;;
    "refused reason=not_verified "*) fail signature "${verdict#refused } at ${repo}@${DIGEST}. A signature exists but does not verify: the shared trusted root (apps/web-platform/infra/cosign-trusted-root.json, also read by ci-deploy.sh) may be stale after a Sigstore key rotation, or a foreign signature sits at the sha256-<hex> tag. Do not re-run; refresh the root or inspect the tag (CTO F48)" ;;
    "refused "*) fail signature "${verdict#refused } at ${repo}@${DIGEST}. Transient: re-run the failed job" ;;
    *) fail signature "reason=infra the signature probe gave no verdict for ${repo}@${DIGEST}; re-run the failed job" ;;
  esac
}

# Rehearse has no OIDC token, so nothing signs; the real cosign must REFUSE the unsigned copy, and only
# the measured unsigned answer from every identity pair counts. Any other answer (a flag typo, an
# unreadable trusted root, an unreachable registry, a signature by anyone) fails the run.
assert_unsigned_refused() {
  local repo="$1" verdict
  verdict="$(probe_signature "$repo")"
  case "$verdict" in
    unsigned)
      echo "IRON_PROXY_MIRROR_UNSIGNED_REFUSED target=${repo}@${DIGEST}"
      REFUSED=$((REFUSED + 1))
      ;;
    "signed pair="*) fail signature "reason=accepted cosign verify ACCEPTED the unsigned rehearsal copy ${repo}@${DIGEST} (${verdict}): the pinned identity check cannot refuse" ;;
    *) fail signature "reason=unexpected_answer ${repo}@${DIGEST} answered '${verdict}': only the measured unsigned answer (exit 10, Error: no signatures found) from every identity pair counts as a refusal" ;;
  esac
}

# The one cosign write: keyless-sign the GHCR index by digest with the sign-ghcr job's OIDC token, and
# only when no identity pair verifies yet (CTO F45), so a re-run after a successful sign adds no
# transparency-log entry. A sign whose log entry was written but whose registry push failed is signed
# again by the re-run (one more entry). cosign's own output is kept in the log, but it does not name the
# log entry: measured on mirror run 47706845678 (cosign v3.1.1), sign printed only "Generating ephemeral
# keys...", "Signing artifact..." and "Pushing signature to: <repo>". The entry is found from the
# signature bundle at the registry, not from this log.
sign() {
  local verdict rc=0 err last
  verdict="$(probe_signature "$GHCR_REPO")"
  case "$verdict" in
    "signed pair="*)
      echo "IRON_PROXY_MIRROR_SIGN target=${GHCR_REPO}@${DIGEST} skipped=already-signed ${verdict#signed }"
      return 0
      ;;
    unsigned) ;;
    "refused reason=identity_mismatch "* | "refused reason=not_verified "*) fail sign "before signing, ${GHCR_REPO}@${DIGEST} already carries a signature that does not verify as ours (${verdict#refused }); not signing. Do not re-run: treat it as a possible tamper and follow knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md" ;;
    *) fail sign "before signing, ${GHCR_REPO}@${DIGEST} answered neither signed nor unsigned (${verdict#refused }); not signing. Re-run the failed job" ;;
  esac
  echo "IRON_PROXY_MIRROR_SIGN target=${GHCR_REPO}@${DIGEST}"
  err="$(timeout -k 5 180 cosign sign --yes "${GHCR_REPO}@${DIGEST}" 2>&1 </dev/null)" || rc=$?
  printf '%s\n' "$err" >&2
  last="${err##*$'\n'}"
  [[ "$rc" -eq 0 ]] || fail sign "cosign sign failed for ${GHCR_REPO}@${DIGEST} (rc=${rc}): ${last}. Nothing reached zot; re-run the failed job (it signs only while no signature verifies)"
}

# The signature tag must exist at GHCR before zot receives anything (CTO F42). cosign writes it because
# GHCR has no referrers API; if GHCR gains one, cosign stops writing the tag, and this refuses with that
# cause before zot receives anything. Sets SIG_DIGEST, the digest mirror-zot copies, and logs it.
assert_sig_tag_at_ghcr() {
  local out rc=0
  out="$(retry timeout -k 5 60 crane digest "$GHCR_SIG" 2>&1 </dev/null)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    # Classify the last attempt only: an earlier 404 followed by 5xx answers is a transient failure.
    case "${out##*$'\n'}" in
      *MANIFEST_UNKNOWN* | *NAME_UNKNOWN* | *"404 Not Found"*) fail signature "reason=sig_tag_absent ${GHCR_SIG} does not exist at GHCR although the signature verified there. GHCR may now serve the OCI referrers API, so cosign wrote no fallback tag; a re-run cannot fix this, the engine needs a code change" ;;
      *) fail signature "reason=infra ${GHCR_SIG} could not be read (rc=${rc}): ${out##*$'\n'}. Re-run the failed job" ;;
    esac
  fi
  [[ "$out" == *$'\n'* ]] && printf '%s\n' "${out%$'\n'*}" >&2
  SIG_DIGEST="${out##*$'\n'}"
  [[ "$SIG_DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || fail signature "reason=infra reading ${GHCR_SIG} returned an unexpected digest shape. Re-run the failed job"
  echo "IRON_PROXY_MIRROR_SIG tag=${GHCR_SIG} digest=${SIG_DIGEST}"
}

# One production copy, both checks, for the read-only modes. A subshell, so a bad copy does not stop the read of the
# other one; its counts must be exactly one image and one signature before they are added here.
# shellcheck disable=SC2030,SC2031 # the subshell's counts are meant to stay in it
check_copy() {
  ( VERIFIED=0 SIGNED=0; verify_target "$1"; assert_signed "$2"; [[ "${VERIFIED} ${SIGNED}" == "1 1" ]] ) || return 1
  VERIFIED=$((VERIFIED + 1)) SIGNED=$((SIGNED + 1))
}

copy() {
  local src="$1" dst="$2"
  echo "IRON_PROXY_MIRROR_COPY src=${src} dst=${dst}"
  retry timeout -k 5 180 crane copy "$src" "$dst" </dev/null || fail copy "crane copy ${src} -> ${dst} failed after 3 attempts"
}

# The built layout, hashed again right before its bytes leave: index.json is what the registry will serve
# under the digest, and every blob file must hash to its own name.
assert_layout() {
  local got blob n=0
  got="$(layout_digest)" || exit 1
  [[ "$got" == "$DIGEST" ]] || fail layout "the built index hashes to ${got}, the recipe says ${DIGEST}"
  while IFS= read -r blob; do
    got="$(sha256sum "$blob")" || fail layout "could not hash a blob of the layout"
    [[ "${got%% *}" == "${blob##*/}" ]] || fail layout "blob ${blob##*/} does not hash to its name"
    n=$((n + 1))
  done < <(find "$LAYOUT/blobs" -type f)
  [[ "$n" -ge 1 ]] || fail layout "the layout holds no blob"
  echo "IRON_PROXY_MIRROR_LAYOUT digest=${DIGEST} blobs=${n}"
}

# A published tag never changes its bytes, at GHCR or at zot. Reads the tag before the write: absent or the same digest goes on,
# another digest refuses, and an answer that is neither is a failure, never "absent".
assert_tag_free() {
  local ref="$1" out rc=0 last
  out="$(retry timeout -k 5 60 crane digest "$ref" 2>&1 </dev/null)" || rc=$?
  last="${out##*$'\n'}"
  if [[ "$rc" -ne 0 ]]; then
    case "$last" in
      *MANIFEST_UNKNOWN* | *NAME_UNKNOWN* | *"404 Not Found"*)
        echo "IRON_PROXY_MIRROR_TAG target=${ref} state=absent"
        return 0
        ;;
    esac
    fail tag "could not read ${ref} before the write (rc=${rc}): ${last}. Nothing was written; re-run the failed job"
  fi
  [[ "$last" == "$DIGEST" ]] || fail tag "${ref} already holds ${last}, not ${DIGEST}. A published tag never changes. Nothing was written. Treat it as a possible tamper and follow knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md; new bytes of ours get the next -soleur.N recipe"
  echo "IRON_PROXY_MIRROR_TAG target=${ref} state=same"
}

# The one registry write of locally built bytes.
push() {
  local dst="$1"
  echo "IRON_PROXY_MIRROR_PUSH src=layout dst=${dst}"
  retry timeout -k 5 300 crane push --index "$LAYOUT" "$dst" </dev/null >/dev/null || fail push "crane push to ${dst} failed after 3 attempts"
}

# What the release-time fetch (apps/web-platform/infra/fetch-iron-proxy-binary.sh) asks of an index: an OCI
# index with exactly one linux/amd64 child and no variant.
assert_release_index() {
  local repo="$1" manifest
  manifest="$(retry timeout -k 5 60 crane manifest "${repo}@${DIGEST}" </dev/null)" || fail verify "could not read the index at ${repo}@${DIGEST}"
  jq -e '.mediaType == "application/vnd.oci.image.index.v1+json" and ([.manifests[] | select(.platform.os == "linux" and .platform.architecture == "amd64" and ((.platform.variant // "") == ""))] | length == 1)' <<<"$manifest" >/dev/null \
    || fail verify "the release-time fetch would refuse the index at ${repo}@${DIGEST}: it needs an OCI index with exactly one linux/amd64 child"
}

ghcr_login() {
  [[ -n "${GITHUB_TOKEN:-}" && -n "${GITHUB_ACTOR:-}" ]] || fail setup "GITHUB_TOKEN and GITHUB_ACTOR are required"
  printf '%s' "$GITHUB_TOKEN" | crane auth login ghcr.io -u "$GITHUB_ACTOR" --password-stdin >/dev/null \
    || fail setup "crane could not log in to ghcr.io"
}

GHCR_REPO="ghcr.io/${MIRROR_REPO}"
ZOT_REPO="${ZOT}/${MIRROR_REPO}"
GHCR_REF="${GHCR_REPO}:${MIRROR_TAG}"
ZOT_REF="${ZOT_REPO}:${MIRROR_TAG}"
# The signature's fallback tag, keyed on the signed digest. cosign writes it at GHCR because GHCR has no
# referrers API; the bundle child it points to also carries `subject`, which is how zot serves it.
GHCR_SIG="${GHCR_REPO}:sha256-${DIGEST#sha256:}"
ZOT_SIG="${ZOT_REPO}:sha256-${DIGEST#sha256:}"
PACKAGE="${MIRROR_REPO#*/}"

# Tool integrity (CTO F47), checked after every function is defined: a COSIGN_*, SIGSTORE_* or TUF_*
# variable redirects where cosign signs, verifies or fetches its trust, and a function or alias named like
# a tool would replace the binary the pinned lines run.
cosign_env="$(compgen -e | grep -E '^(COSIGN|SIGSTORE|TUF)_' || true)"
[[ -z "$cosign_env" ]] || fail setup "a COSIGN_*, SIGSTORE_* or TUF_* environment variable is set (${cosign_env//$'\n'/ }); cosign reads it to change where it signs, verifies or fetches its trust. Unset it in the calling step"
for tool in cosign crane timeout; do
  [[ "${MODE}:${tool}" != "publish-ghcr:cosign" ]] || continue
  [[ "$(type -t "$tool")" == "file" ]] || fail setup "${tool} must resolve to a binary on PATH, not a function, alias or builtin"
done

case "$MODE" in
  rehearse)
    A_REPO="${ZOT}/rehearse/a"
    B_REPO="${ZOT}/rehearse/b"
    A="${A_REPO}:${MIRROR_TAG}"
    B="${B_REPO}:${MIRROR_TAG}"
    assert_layout
    push "$A"
    verify_target "$A"
    assert_release_index "$A_REPO"
    assert_unsigned_refused "$A_REPO"
    copy "$A" "$B"
    verify_target "$B"
    assert_release_index "$B_REPO"
    assert_unsigned_refused "$B_REPO"
    ;;
  publish-ghcr)
    assert_layout
    ghcr_login
    # A public GHCR package is redistribution (CLO ruling L3): refuse an existing public package
    # before the push, and read the package's visibility right after it, before any check
    # that could fail first.
    assert_ghcr_absent_or_private "$PACKAGE"
    assert_tag_free "$GHCR_REF"
    push "$GHCR_REF"
    assert_ghcr_private "$PACKAGE"
    verify_target "$GHCR_REF"
    ;;
  sign-ghcr)
    ghcr_login
    assert_ghcr_private "$PACKAGE"
    verify_target "$GHCR_REF"
    sign
    assert_signed "$GHCR_REPO"
    assert_sig_tag_at_ghcr
    ;;
  mirror-zot)
    ghcr_login
    # A dead bridge fails here, before anything is written to zot.
    assert_zot_reachable
    assert_ghcr_private "$PACKAGE"
    verify_target "$GHCR_REF"
    assert_signed "$GHCR_REPO"
    assert_sig_tag_at_ghcr
    assert_tag_free "$ZOT_REF"
    # This run writes the signature tag before the image tag, so it never leaves the image tag at zot
    # without its signature tag (copies made before signing landed stay unsigned until the first
    # mirror-zot run). zot accepts a referrer before its subject (measured 2026-12-06); if the image copy
    # then fails, a signature with no image stays behind, which is harmless and a re-run completes it.
    # Both copies read GHCR by the digests just checked, so a tag moved since the checks reaches nothing.
    copy "${GHCR_REPO}@${SIG_DIGEST}" "$ZOT_SIG"
    copy "${GHCR_REPO}@${DIGEST}" "$ZOT_REF"
    verify_target "$ZOT_REF"
    assert_signed "$ZOT_REPO"
    ;;
  verify | verify-candidate)
    ghcr_login
    [[ -n "${ZOT_PULL_USER:-}" && -n "${ZOT_PULL_TOKEN:-}" ]] || fail setup "ZOT_PULL_USER and ZOT_PULL_TOKEN are required"
    printf '%s' "$ZOT_PULL_TOKEN" | crane auth login "$ZOT" -u "$ZOT_PULL_USER" --password-stdin >/dev/null \
      || fail setup "crane could not log in to zot through the bridge"
    assert_zot_reachable
    # In a subshell, so that a public or deleted package does not hide the state of the zot copy, which is then the only one.
    bad=0
    ( assert_ghcr_private "$PACKAGE" ) || bad=1
    check_copy "$GHCR_REF" "$GHCR_REPO" || bad=1
    check_copy "$ZOT_REF" "$ZOT_REPO" || bad=1
    [[ "$bad" -eq 0 ]] || exit 1
    ;;
esac

# Each mode's exact counts (targets signed unsigned_refused): a mode that skipped a check cannot print
# its completion line.
case "$MODE" in
  rehearse) want="2 0 2" ;;
  publish-ghcr) want="1 0 0" ;;
  sign-ghcr) want="1 1 0" ;;
  *) want="2 2 0" ;;
esac
[[ "${VERIFIED} ${SIGNED} ${REFUSED}" == "$want" ]] || fail count "${MODE} saw targets=${VERIFIED} signed=${SIGNED} unsigned_refused=${REFUSED}, expected (targets signed unsigned_refused) ${want}"
echo "IRON_PROXY_MIRROR_DONE mode=${MODE} targets=${VERIFIED} signed=${SIGNED} unsigned_refused=${REFUSED}"
