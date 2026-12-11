#!/usr/bin/env bash
# keyward-host suite (scripts/test-all.sh, bun shard): go vet, go mod verify and
# go test. Fails closed under CI when go or bun is missing (bun runs the
# crypto.js and policy.js cross-checks). build.test.sh is its own registration
# (apps/keyward/host/build.test.sh, same shard), which also pins these refusals.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
if ! command -v go >/dev/null 2>&1; then
  if [[ -n "${CI:-}" ]]; then echo "keyward-host: go is required under CI (actions/setup-go in the test-bun job)" >&2; exit 1; fi
  echo "keyward-host: SKIP (go not installed; CI runs this suite)"
  exit 0
fi
if [[ -n "${CI:-}" ]] && ! command -v bun >/dev/null 2>&1; then
  echo "keyward-host: bun is required under CI for the crypto.js/policy.js cross-checks" >&2
  exit 1
fi
# The toolchain is the one go.mod pins: an older preinstalled Go fails loudly
# instead of downloading another.
export GOTOOLCHAIN=local GOFLAGS=-mod=readonly
go vet ./...
go mod verify
go test -count=1 ./...
