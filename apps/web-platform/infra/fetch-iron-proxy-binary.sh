#!/usr/bin/env bash
# fetch-iron-proxy-binary.sh — fetch the pinned egress injector binary (iron-proxy) for the app image's bake
# (PR-3b2 of #11637; CTO R17, R22; CLO L4, L13; ADR-325).
#
# Usage: fetch-iron-proxy-binary.sh --mode <release|test> --out <dir>
#
#   release  the release workflow (reusable-release.yml), before `docker build`, and the AC-R17-preflight job:
#            log in to GHCR with GITHUB_TOKEN, pull the pinned index BY DIGEST from the private GHCR mirror, verify
#            its signature offline with the identities in iron-proxy-cosign.env, extract the linux/amd64 binary
#            and check its sha256 against the constant below. Under the CTO's 2026-12-10 AC-L8 ruling this is also
#            the injector's restore path: it refuses an unsigned or wrongly signed index.
#   test     the measure workflow only (egress-chain-measure.yml): scripts/iron-proxy-build.sh rebuilds the binary
#            from the pin's recipe, with no credential and no read of our registry copies, and the same sha256
#            check follows, so the bytes are identical (#14436). It needs a buildx builder, and it compiles upstream's
#            source, so no credential-named variable may be set. Not production configuration; the release
#            workflow never selects it (asserted by iron-proxy-image-pin.test.ts).
#
# <dir> must not exist or be empty; on success it holds exactly one file, `iron-proxy` (0755), which the caller
# passes to `docker build` as the named build context `egress-injector`. The Dockerfile checks the sha256 again.
#
# Never a tag, never a fallback: any failure exits 1 with one line
#   ::error::SOLEUR_IRON_PROXY_FETCH_FAILED stage=<setup|login|pull|verify|extract|build|sha256> mode=<mode> <detail>
# and, when $GITHUB_OUTPUT is set, `fetch_failed_stage=<stage>` for the release failure email and Slack message.
# A `verify` failure is labelled a possible tamper. Exit codes: 0 fetched and verified; 1 failed; 64 usage;
# 78 refused to run under xtrace (#7797: release mode handles a live token).
# Output contract on success: one line
#   IRON_PROXY_FETCH_OK mode=<mode> source=<repo>@<digest>|recipe:<tag> platform=linux/amd64 sha256=<hex>
set -euo pipefail
case "$-" in
  *x*) printf '::error::[FATAL] refusing to run under xtrace: release mode handles a live token and -x would print it (see #7797). Re-run without -x\n' >&2; exit 78 ;;
esac

usage() { echo "usage: fetch-iron-proxy-binary.sh --mode <release|test> --out <dir>" >&2; exit 64; }
[[ $# -eq 4 && "$1" == "--mode" && "$3" == "--out" && -n "$4" ]] || usage
MODE="$2"
OUT="$4"
case "$MODE" in release|test) ;; *) usage ;; esac

# One annotated line; CR/LF in a message cannot forge a second line.
fail() {
  local stage="$1" msg="${2//[$'\r\n']/ }"
  echo "::error::SOLEUR_IRON_PROXY_FETCH_FAILED stage=${stage} mode=${MODE} ${msg}" >&2
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then printf 'fetch_failed_stage=%s\n' "$stage" >> "$GITHUB_OUTPUT" || true; fi
  exit 1
}

# The pins. The digest equals apps/web-platform/infra/iron-proxy-image.provenance.md's `digest`; the sha256 is the
# linux/amd64 binary at usr/local/bin/iron-proxy inside that index. Both are the values of the recipe named here
# (apps/web-platform/infra/iron-proxy-build/<tag>.env). The Dockerfile's egress-injector-verified stage repeats the sha256.
IRON_PROXY_DIGEST="sha256:1b36447abeabed5496f6e6766024bbfe48b919fb35d129680a6a3e4070f3e00a"
IRON_PROXY_BINARY_SHA256="6c3c20c99702fbcfdecf7972dca7b1ee7e0a1fbb5c647b7ff24a148b16b72dff"
IRON_PROXY_RECIPE="v0.67.0-soleur.1"
IRON_PROXY_GHCR_REPO="ghcr.io/jikig-ai/iron-proxy"
BINARY_MEMBER="usr/local/bin/iron-proxy"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
COSIGN_ENV="$HERE/iron-proxy-cosign.env"

SRC="${IRON_PROXY_GHCR_REPO}@${IRON_PROXY_DIGEST}"

# ── setup ─────────────────────────────────────────────────────────────────────────────────────────────────────
# Tool integrity (as scripts/iron-proxy-image-mirror.sh, CTO F47): a COSIGN_*, SIGSTORE_* or TUF_* variable
# redirects where cosign verifies or fetches its trust, and a function named like a tool replaces the binary.
cosign_env="$(compgen -e | grep -E '^(COSIGN|SIGSTORE|TUF)_' || true)"
[[ -z "$cosign_env" ]] || fail setup "a COSIGN_*, SIGSTORE_* or TUF_* environment variable is set (${cosign_env//$'\n'/ })"
tools=(sha256sum install)
if [[ "$MODE" == "release" ]]; then tools+=(crane jq tar timeout cosign); fi
for tool in "${tools[@]}"; do
  [[ "$(type -t "$tool" || true)" == "file" ]] || fail setup "${tool} must resolve to a binary on PATH"
done
if [[ -e "$OUT" ]]; then
  [[ -d "$OUT" && -z "$(ls -A "$OUT")" ]] || fail setup "--out must not exist or be an empty directory: ${OUT}"
fi

# iron-proxy-cosign.env, parsed strictly and never sourced: known keys, once each, no quoting or expansion.
IDENTITIES=()
ISSUER=""
TRUSTED_ROOT=""
if [[ "$MODE" == "release" ]]; then
  [[ -r "$COSIGN_ENV" ]] || fail setup "the cosign constants file is not readable: ${COSIGN_ENV}"
  seen=" "
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "${line//[[:space:]]/}" || "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" =~ ^(IRON_PROXY_COSIGN_IDENTITIES|IRON_PROXY_COSIGN_ISSUER|IRON_PROXY_TRUSTED_ROOT)=([^[:space:]\"\'\`\$\\]([^\"\'\`\$\\]*[^[:space:]\"\'\`\$\\])?)$ ]] \
      || fail setup "iron-proxy-cosign.env has a line that is not one known KEY=value"
    key="${BASH_REMATCH[1]}"
    val="${BASH_REMATCH[2]}"
    [[ "$seen" != *" ${key} "* ]] || fail setup "iron-proxy-cosign.env names ${key} twice"
    seen+="${key} "
    case "$key" in
      IRON_PROXY_COSIGN_IDENTITIES) read -r -a IDENTITIES <<< "$val" ;;
      IRON_PROXY_COSIGN_ISSUER) ISSUER="$val" ;;
      IRON_PROXY_TRUSTED_ROOT) TRUSTED_ROOT="$ROOT/$val" ;;
    esac
  done < "$COSIGN_ENV"
  (( ${#IDENTITIES[@]} >= 1 )) && [[ -n "$ISSUER" && -n "$TRUSTED_ROOT" ]] \
    || fail setup "iron-proxy-cosign.env must set IRON_PROXY_COSIGN_IDENTITIES, IRON_PROXY_COSIGN_ISSUER and IRON_PROXY_TRUSTED_ROOT"
  [[ "$ISSUER" == "https://token.actions.githubusercontent.com" ]] || fail setup "the cosign issuer is not the GitHub Actions OIDC issuer"
  [[ -r "$TRUSTED_ROOT" ]] || fail setup "the cosign trusted root is not readable: ${TRUSTED_ROOT}"
  # Each identity names its workflow repository and ref; both are passed as exact flags, as the mirror engine does.
  WF_REPOS=()
  for id in "${IDENTITIES[@]}"; do
    [[ "$id" =~ ^https://github\.com/([a-z0-9-]+/[a-z0-9._-]+)/\.github/workflows/iron-proxy-image-mirror\.yml@refs/heads/main$ ]] \
      || fail setup "a cosign identity is not the mirror workflow on refs/heads/main: ${id}"
    WF_REPOS+=("${BASH_REMATCH[1]}")
  done
fi

WORK="$(mktemp -d)" || fail setup "could not create a scratch directory"
trap 'rm -rf "$WORK"' EXIT

# ── the last step of both modes: the sha256, then the one output file ───────────────────────────────────────
finish() {
  local file="$1" source="$2" sum
  sum="$(sha256sum "$file")" || fail sha256 "could not hash the binary"
  sum="${sum%% *}"
  [[ "$sum" == "$IRON_PROXY_BINARY_SHA256" ]] || fail sha256 "the binary's sha256 is ${sum}, not the committed constant"
  mkdir -p "$OUT" || fail setup "could not create --out: ${OUT}"
  install -m 0755 "$file" "$OUT/iron-proxy" || fail setup "could not write the binary to --out: ${OUT}"
  echo "IRON_PROXY_FETCH_OK mode=${MODE} source=${source} platform=linux/amd64 sha256=${sum}"
}

# ── test mode: rebuild the pin's recipe. The build script bounds its own network reads and its build. ───────
if [[ "$MODE" == "test" ]]; then
  bash "$ROOT/scripts/iron-proxy-build.sh" --recipe "$IRON_PROXY_RECIPE" --out "$WORK/build" >&2 \
    || fail build "the recipe ${IRON_PROXY_RECIPE} did not build; the lines above say why"
  finish "$WORK/build/iron-proxy" "recipe:${IRON_PROXY_RECIPE}"
  exit 0
fi

# Everything below is release mode.
# Bounded retry for registry reads (GHCR restarts); keeps the last exit status.
retry() {
  local n=0 rc=0
  until "$@"; do
    rc=$?; n=$((n + 1))
    [[ $n -ge 3 ]] && return "$rc"
    echo "IRON_PROXY_FETCH_RETRY attempt=${n} rc=${rc}" >&2
    sleep $((n * 3))
  done
}

# ── login ────────────────────────────────────────────────────────────────────────────────────────────────────
# The token rides stdin, never argv. crane and cosign read the same Docker config.
[[ -n "${GITHUB_TOKEN:-}" && -n "${GITHUB_ACTOR:-}" ]] || fail login "GITHUB_TOKEN and GITHUB_ACTOR are required in release mode"
printf '%s' "$GITHUB_TOKEN" | timeout -k 5 60 crane auth login ghcr.io -u "$GITHUB_ACTOR" --password-stdin >/dev/null 2>"$WORK/login.err" \
  || fail login "crane could not log in to ghcr.io (check the job's packages: read and the package's Actions access): $(tail -n 1 "$WORK/login.err")"

# ── pull: the index by digest, its bytes hashed here, one linux/amd64 child ─────────────────────────────────
retry timeout -k 5 120 crane manifest "$SRC" > "$WORK/index.json" 2>"$WORK/pull.err" \
  || fail pull "could not read ${SRC}: $(tail -n 1 "$WORK/pull.err")"
got="sha256:$(sha256sum "$WORK/index.json" | cut -d' ' -f1)"
[[ "$got" == "$IRON_PROXY_DIGEST" ]] || fail pull "the index read from ${IRON_PROXY_GHCR_REPO} hashes to ${got}, not the pinned digest"
jq -e '.mediaType == "application/vnd.oci.image.index.v1+json"' "$WORK/index.json" >/dev/null 2>&1 \
  || fail pull "the pinned digest is not an OCI image index"
children="$(jq -r '[.manifests[] | select(.platform.os == "linux" and .platform.architecture == "amd64" and ((.platform.variant // "") == ""))] | map(.digest) | join(" ")' "$WORK/index.json" 2>/dev/null)" \
  || fail pull "could not read the index's platform children"
[[ "$children" =~ ^sha256:[0-9a-f]{64}$ ]] || fail pull "the index does not hold exactly one linux/amd64 child"
CHILD="$children"

# ── verify: offline, exact identity pairs from iron-proxy-cosign.env ────────────────────────────────────────
# A signature verifies when ANY pair verifies. The reason reported is the highest-ranked answer seen: infra (any answer
# not named here, retried), then not_verified (a signature exists but does not verify), then identity_mismatch, then
# unsigned. The answers are the ones scripts/iron-proxy-image-mirror.sh (probe_signature) tells apart.
verified=""
reason=""
for attempt in 1 2 3; do
  reason="unsigned"
  for i in "${!IDENTITIES[@]}"; do
    rc=0
    timeout -k 5 120 cosign verify --offline --trusted-root="$TRUSTED_ROOT" --certificate-identity "${IDENTITIES[$i]}" \
      --certificate-oidc-issuer "$ISSUER" --certificate-github-workflow-repository "${WF_REPOS[$i]}" \
      --certificate-github-workflow-ref refs/heads/main "$SRC" </dev/null >/dev/null 2>"$WORK/verify.err" || rc=$?
    if [[ $rc -eq 0 ]]; then verified="${WF_REPOS[$i]}"; break 2; fi
    if [[ $rc -eq 10 ]] && grep -qx 'Error: no signatures found' "$WORK/verify.err"; then
      :
    elif grep -q 'no matching CertificateIdentity found' "$WORK/verify.err"; then
      [[ "$reason" != "unsigned" ]] || reason="identity_mismatch"
    elif grep -qE 'no matching (attestations|signatures)' "$WORK/verify.err"; then
      [[ "$reason" == "infra" ]] || reason="not_verified"
    else
      reason="infra"
    fi
  done
  [[ "$reason" == "infra" && $attempt -lt 3 ]] || break
  echo "IRON_PROXY_FETCH_RETRY stage=verify attempt=${attempt}" >&2
  sleep $((attempt * 3))
done
[[ -n "$verified" ]] \
  || fail verify "possible tamper: no pinned identity verified the signature of ${SRC} (reason=${reason}); do not re-run until the GHCR copy is re-checked with iron-proxy-image-mirror.yml verify"

# ── extract: the one binary member, a regular file ──────────────────────────────────────────────────────────
retry timeout -k 5 300 crane export "${IRON_PROXY_GHCR_REPO}@${CHILD}" "$WORK/fs.tar" 2>"$WORK/export.err" \
  || fail extract "could not export ${IRON_PROXY_GHCR_REPO}@${CHILD}: $(tail -n 1 "$WORK/export.err")"
mkdir -p "$WORK/fs"
tar -xf "$WORK/fs.tar" -C "$WORK/fs" --no-same-owner --no-same-permissions "$BINARY_MEMBER" 2>"$WORK/tar.err" \
  || fail extract "the image has no ${BINARY_MEMBER}: $(tail -n 1 "$WORK/tar.err")"
[[ -f "$WORK/fs/$BINARY_MEMBER" && ! -L "$WORK/fs/$BINARY_MEMBER" ]] || fail extract "${BINARY_MEMBER} is not a regular file"

finish "$WORK/fs/$BINARY_MEMBER" "$SRC"
