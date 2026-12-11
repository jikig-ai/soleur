#!/usr/bin/env bash
# Egress chain measurement (PR-3b2 of #11637; CTO G11; plan Phases 1.5 and 10). Test path only; not a battery suite:
# it needs the pinned injector binary, so it runs in egress-chain-measure.yml and locally on demand.
#
# Phase 1.5 (this file's first rows): the premise probe, premise-probe.mjs, against the REAL pinned binary with a stub
# transform hook. Phase 10 adds the session rows that drive the production hook bundle and egress-chain.ts.
#
# Usage: measure.test.sh [--rows <a,b,...>] [--binary <path>] [--out <results.json>]
#   --binary  the injector binary (default: $IRON_PROXY_BIN, else fetched here with
#             apps/web-platform/infra/fetch-iron-proxy-binary.sh --mode test, which needs crane on PATH)
#   --rows    a subset of premise-probe.mjs's rows (default: all)
#   --out     where to write the JSON results (default: printed)
# The binary must hash to the fetch script's committed constant: the probe measures the bytes the release bakes.
# Needs: node >= 18, git, gh, curl, openssl, bwrap (one row; reported `inconclusive` where user namespaces are off).
# Exit: the probe's (0 every row matches its recorded expectation, 1 a row differs, 2 harness error), 64 usage.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WP="$(cd "$HERE/../../.." && pwd)"
FETCH="$WP/infra/fetch-iron-proxy-binary.sh"

ROWS=""
BINARY="${IRON_PROXY_BIN:-}"
OUT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --rows) ROWS="${2:?--rows needs a value}"; shift 2 ;;
    --binary) BINARY="${2:?--binary needs a value}"; shift 2 ;;
    --out) OUT="${2:?--out needs a value}"; shift 2 ;;
    *) echo "usage: measure.test.sh [--rows <a,b>] [--binary <path>] [--out <results.json>]" >&2; exit 64 ;;
  esac
done

for tool in node git gh curl openssl sha256sum; do
  command -v "$tool" >/dev/null 2>&1 || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup missing tool: $tool" >&2; exit 2; }
done

# shellcheck disable=SC2329  # called from cleanup, which the EXIT trap invokes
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
WORK="$(mktemp -d "${TMPDIR:-/tmp}/egress-chain-measure.XXXXXXXX")"
# shellcheck disable=SC2329  # invoked by the EXIT trap
cleanup() { assert_fixture_dir "$WORK"; rm -rf "$WORK"; }
trap cleanup EXIT

if [[ -z "$BINARY" ]]; then
  bash "$FETCH" --mode test --out "$WORK/bin" >&2
  BINARY="$WORK/bin/iron-proxy"
fi
[[ -f "$BINARY" && -x "$BINARY" ]] || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup not an executable file: $BINARY" >&2; exit 2; }

# The committed constant, read from the fetch script (the one production file that names it besides the Dockerfile).
want="$(sed -n 's/^IRON_PROXY_BINARY_SHA256="\([0-9a-f]\{64\}\)"$/\1/p' "$FETCH")"
[[ "$want" =~ ^[0-9a-f]{64}$ ]] || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup cannot read the binary sha256 constant from the fetch script" >&2; exit 2; }
got="$(sha256sum "$BINARY" | cut -d' ' -f1)"
[[ "$got" == "$want" ]] || { echo "EGRESS_CHAIN_MEASURE_FAIL row=setup the binary hashes to $got, not the committed constant" >&2; exit 2; }
echo "EGRESS_CHAIN_MEASURE row=binary sha256=$got"

mkdir -m 0700 "$WORK/probe"
args=(--binary "$BINARY" --work "$WORK/probe")
[[ -n "$ROWS" ]] && args+=(--rows "$ROWS")
[[ -n "$OUT" ]] && args+=(--out "$OUT")
# A clean environment: no inherited proxy, git-location or credential variable reaches the probe or its children.
rc=0
env -i PATH="$PATH" HOME="$WORK/probe-home" TMPDIR="${TMPDIR:-/tmp}" node "$HERE/premise-probe.mjs" "${args[@]}" || rc=$?
echo "EGRESS_CHAIN_MEASURE row=premise-probe rc=$rc"
exit "$rc"
