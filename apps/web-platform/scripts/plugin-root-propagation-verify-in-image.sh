#!/usr/bin/env bash
# In-image runner for the CLAUDE_PLUGIN_ROOT sandbox-propagation probe
# (Slice B / AC7a, #6121). See plugin-root-sandbox-propagation-probe.mjs.
#
# WHY in-image (NOT the runner): the property under test — does the value
# `buildAgentEnv` injects reach the bwrap-SANDBOXED Bash — is a function of the
# SDK's claude-CLI → bwrap env projection, which the SDK exercises only when the
# sandbox actually ENGAGES. The SDK's sandbox availability check requires BOTH
# bubblewrap AND socat; the deploy base image (node:24-trixie-slim) ships NEITHER by
# default, so the probe must run in that base image with socat installed to be
# faithful (same capture-env==replay-env==deploy-image invariant as ADR-079's
# sandbox-canary-verify-in-image.sh). bwrap itself is replaced by the recorders of
# scripts/lib/in-image-bwrap-recorder.sh (no real bubblewrap is installed), but socat
# must be a real binary for the availability check to pass.
#
# /build is a FILTERED copy of /src, produced by scripts/lib/in-image-copy-src.sh
# (node_modules and .terraform excluded — the next command, `npm ci`, rebuilds the
# former and nothing here reads the latter; #7007). $APP_DIR must therefore carry
# that file: the /src contract is "a directory carrying its own copy tool at
# scripts/lib/in-image-copy-src.sh", not "any directory".
#
# Emits the probe verdict JSON on stdout (last line). Exit non-zero on
# `does_not_propagate` and on `harness_error` (a recorder is missing, or the model
# asked for Bash and no sandbox call was recorded), so the CI gate reddens on both.
# `infra_error` (no creds / the model never asked for Bash) is for the caller to
# classify (mirrors the canary's ack-fallback posture).
set -euo pipefail

# An xtrace of this script would print the credential bound below into whatever
# captures stderr (see #7797). Refuse rather than trace.
case "$-" in
  *x*)
    if [ -n "${ANTHROPIC_API_KEY:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

APP_DIR="${PLUGIN_ROOT_PROBE_APP_DIR:-apps/web-platform}"
# Pin to the same base as apps/web-platform/Dockerfile (keep in sync on a base bump).
IMG="${PLUGIN_ROOT_PROBE_BASE_IMAGE:-mirror.gcr.io/library/node:24-trixie-slim@sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143}"

if [[ -z "${ANTHROPIC_API_KEY:-}" ]]; then
  printf '{"verdict":"infra_error","reason":"creds_absent"}\n'
  exit 0
fi

# The in-image bun is the CI-pinned one (.bun-version, consumed by setup-bun in
# ci.yml), so the probe runs on the same runtime as every other bun surface.
# Read host-side: /src is apps/web-platform, and the pin lives at the repo root.
BUN_VERSION="$(tr -d '[:space:]' < .bun-version)"
export BUN_VERSION # `docker run -e NAME` reads the client ENVIRONMENT, not shell variables

docker run --rm \
  -e ANTHROPIC_API_KEY \
  -e BUN_VERSION \
  -e SOLEUR_CAPTURE_CONTAINER=1 \
  -v "$PWD/$APP_DIR:/src:ro" \
  "$IMG" bash -c '
    set -e
    apt-get update -qq >/dev/null
    # socat is required by the SDK sandbox availability check (bwrap is a recorder).
    apt-get install -y -qq --no-install-recommends socat ca-certificates >/dev/null
    bash /src/scripts/lib/in-image-copy-src.sh /src /build
    cd /build
    npm ci --no-audit --no-fund >/dev/null
    npm i -g "bun@${BUN_VERSION}" >/dev/null
    bash scripts/lib/in-image-bwrap-recorder.sh /build --record-env CLAUDE_PLUGIN_ROOT
    bun scripts/plugin-root-sandbox-propagation-probe.mjs
  '
