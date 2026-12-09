#!/usr/bin/env bash
set -euo pipefail

# Executable entrypoint for the ci-deploy test suite.
# ADR-324 scan-gate split: the historical single-file suite exceeded the 30 s
# bounded-shellcheck budget, so contiguous top-level regions live in the
# ci-deploy-test-NN-*.sh fragments beside this file. They are sourced in exact
# original order, preserving shell state, functions, traps, and test flow.
# The fragment names intentionally do not match *.test.sh, so test globs do not
# execute them as standalone suites.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh"
source "$SCRIPT_DIR/ci-deploy-test-02-core-deploy-canary.sh"
source "$SCRIPT_DIR/ci-deploy-test-03-sdk-bash-smoke-state.sh"
source "$SCRIPT_DIR/ci-deploy-test-04-replica-restart-pull-policy.sh"
source "$SCRIPT_DIR/ci-deploy-test-05-retry-login-credential-hygiene.sh"
source "$SCRIPT_DIR/ci-deploy-test-06-ghcr-retirement-key-overlay.sh"
source "$SCRIPT_DIR/ci-deploy-test-07-relay-hostkey-footer.sh"
