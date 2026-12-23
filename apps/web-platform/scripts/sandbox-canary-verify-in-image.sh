#!/usr/bin/env bash
# In-image `--verify` for the faithful sandbox canary (#5913 / ADR-079 deferral B).
#
# The capture-env==replay-env==deploy-image invariant (ADR-079 amendment): the
# SDK's bwrap SETUP argv is a pure function of (SDK version, sandbox config, HOST
# FILESYSTEM). Host-conditional tokens (e.g. `--tmpfs /etc/ssh/ssh_config.d`, only
# emitted when the host has /etc/ssh) mean a capture/verify on the `ubuntu-latest`
# runner (which HAS /etc/ssh) would byte-diff-FAIL against the committed
# `node:24-trixie-slim` fixture — or worse, self-consistently pass a fixture that is
# wrong for the prod `node:24-trixie-slim` deploy replay. So `--verify` MUST run inside
# the deploy base image. This delegates to a `node:24-trixie-slim` container (the deploy
# Dockerfile's `FROM`), installs the SDK via `npm ci` (pinned), and re-captures +
# byte-diffs the committed fixture there. Emits the verify verdict JSON on stdout
# (the SDK-bump gate reads its last line).
#
# /build is a FILTERED copy of /src, produced by scripts/lib/in-image-copy-src.sh
# (node_modules and .terraform excluded — the next command, `npm ci`, rebuilds the
# former and nothing here reads the latter; #7007). $APP_DIR must therefore carry
# that file: the /src contract is "a directory carrying its own copy tool at
# scripts/lib/in-image-copy-src.sh", not "any directory".
#
# Auth: the capture drives two real (paid) Haiku turns, one without web access and one with;
# ANTHROPIC_API_KEY must be exported (the gate only reaches here when creds are present). Beside that
# key no command can run: scripts/lib/in-image-bwrap-recorder.sh removes the real bwrap and puts two
# recorders in its place, sandbox-canary.mjs checks that before a turn and refuses any other command. permissionMode is
# "default" (NOT bypassPermissions, which claude.exe refuses under the container's
# root) — see sandbox-canary.mjs.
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

APP_DIR="${SANDBOX_CANARY_APP_DIR:-apps/web-platform}"
# Pin to the same base as apps/web-platform/Dockerfile (keep in sync on a base bump).
IMG="${SANDBOX_CANARY_BASE_IMAGE:-mirror.gcr.io/library/node:24-trixie-slim@sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143}"

if [[ -z "${ANTHROPIC_API_KEY:-}" ]]; then
  printf '{"verdict":"canary_infra_error","reason":"creds_absent"}\n'
  exit 0
fi

# Run the whole verify inside the base image. `--verify` re-captures and byte-diffs
# the two committed fixtures the branch carries (infra/sandbox-canary-argv.json, which the
# deploy replays, and test/fixtures/sandbox-captured-calls.json, which only tests read).
# stdout carries the verdict.
# The in-image bun is the CI-pinned one (.bun-version, consumed by setup-bun in
# ci.yml): bun.sh/install takes a `bun-v<version>` argument, so the canary runs on
# the same runtime as every other bun surface instead of whatever bun.sh serves.
# Read host-side: /src is apps/web-platform, and the pin lives at the repo root.
BUN_VERSION="$(tr -d '[:space:]' < .bun-version)"
export BUN_VERSION # `docker run -e NAME` reads the client ENVIRONMENT, not shell variables

# SANDBOX_CANARY_MODE=capture (#8623; ADR-079 amendment) re-captures the
# committed fixtures INSIDE the same image instead of verifying them, and copies them
# out through writable mounts. Default stays `verify` (the CI gate).
MODE="${SANDBOX_CANARY_MODE:-verify}"
case "$MODE" in
  verify) OUT_MOUNT=() ;;
  capture) OUT_MOUNT=(-v "$PWD/$APP_DIR/infra:/out" -v "$PWD/$APP_DIR/test/fixtures:/out-calls") ;;
  *) printf 'sandbox-canary-verify-in-image: unknown SANDBOX_CANARY_MODE %s\n' "$MODE" >&2; exit 2 ;;
esac
export SANDBOX_CANARY_MODE="$MODE"

docker run --rm \
  -e ANTHROPIC_API_KEY \
  -e BUN_VERSION \
  -e SANDBOX_CANARY_MODE \
  -e SANDBOX_CANARY_CAPTURE=1 \
  -e SOLEUR_CAPTURE_CONTAINER=1 \
  -v "$PWD/$APP_DIR:/src:ro" \
  "${OUT_MOUNT[@]}" \
  "$IMG" bash -c '
    set -e
    apt-get update -qq >/dev/null
    # openssh-client mirrors the runner stage of the deploy Dockerfile (#5914): it creates
    # /etc/ssh/ssh_config.d, which makes the SDK emit `--tmpfs /etc/ssh/ssh_config.d`.
    # bubblewrap is for the #5863 outer-wrap smoke below; jq parses its verdict.
    apt-get install -y -qq --no-install-recommends socat curl unzip ca-certificates openssh-client bubblewrap jq >/dev/null
    bash /src/scripts/lib/in-image-copy-src.sh /src /build
    cd /build
    npm ci --no-audit --no-fund >/dev/null
    curl -fsSL https://bun.sh/install 2>/dev/null | bash -s "bun-v${BUN_VERSION}" >/dev/null
    export PATH="/root/.bun/bin:$PATH"
    # #5863 T3.6 dep-bump smoke: exec the vendored CLI inside the REAL
    # buildOuterWrapArgv mount table — every SDK bump can add a path the
    # derived table misses. Runs BEFORE --verify so its verdict is the last
    # stdout line when it blocks (the gate reads tail -1). smoke_fail
    # short-circuits (no point re-verifying the inner arm when the CLI
    # cannot launch inside the wrap); canary_infra_error continues —
    # infra is non-signal here, same as in runReplay.
    # bun stderr flows to this script stderr → the CI job log (a crash
    # surfaces there; the verdict channel stays JSON-only on stdout). A bun
    # crash under `set -e` must NOT leave the gate reading the prior line —
    # every exit path ends with a JSON verdict.
    if ! SMOKE_OUT="$(bun scripts/sandbox-canary.mjs --smoke-outer /build | tail -1)"; then
      SMOKE_OUT="{\"verdict\":\"canary_infra_error\",\"reason\":\"smoke_spawn_failed\",\"arm\":\"outer-wrap\"}"
    fi
    if ! printf '%s' "$SMOKE_OUT" | jq -e '.verdict' >/dev/null 2>&1; then
      SMOKE_OUT="{\"verdict\":\"canary_infra_error\",\"reason\":\"smoke_no_verdict\",\"arm\":\"outer-wrap\"}"
    fi
    SMOKE_V="$(printf '%s' "$SMOKE_OUT" | jq -r '.verdict')"
    if [ "$SMOKE_V" = "smoke_fail" ]; then
      printf '%s\n' "$SMOKE_OUT"
      exit 0
    fi
    # The smoke above needed the real bwrap; from here on none may exist.
    if ! bash scripts/lib/in-image-bwrap-recorder.sh /build; then
      printf "{\"verdict\":\"canary_infra_error\",\"reason\":\"recorder_install_failed\"}\n"
      exit 0
    fi
    if [ "$SANDBOX_CANARY_MODE" = capture ]; then
      if ! bun scripts/sandbox-canary.mjs --capture infra/sandbox-canary-argv.json; then
        printf "{\"verdict\":\"canary_infra_error\",\"reason\":\"capture_exit_nonzero\"}\n"
        exit 0
      fi
      cp infra/sandbox-canary-argv.json /out/sandbox-canary-argv.json
      cp test/fixtures/sandbox-captured-calls.json /out-calls/sandbox-captured-calls.json
    else
      # The gate reads tail -1 only. Capture stdout so a crash cannot leave the
      # gate parsing an apt/npm progress line — but NEVER mask a verdict the
      # command printed before exiting nonzero (argv_drift IS rc-nonzero).
      VERIFY_OUT="$(bun scripts/sandbox-canary.mjs --verify infra/sandbox-canary-argv.json || true)"
      printf '%s\n' "$VERIFY_OUT"
      if ! printf '%s' "$VERIFY_OUT" | tail -1 | jq -e '.verdict' >/dev/null 2>&1; then
        printf "{\"verdict\":\"canary_infra_error\",\"reason\":\"verify_exit_nonzero\"}\n"
      fi
    fi
  '
