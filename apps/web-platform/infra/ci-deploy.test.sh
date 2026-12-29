#!/usr/bin/env bash
set -euo pipefail

# ci-deploy.sh suite: core deploy and canary, and the index of the ci-deploy test family (#13062).
# A comment elsewhere that names ci-deploy.test.sh means the family, not only this file.
#
# Eight suites share the fragments ci-deploy-test-NN-*.sh beside this file. Every suite sources 01 (bootstrap and mocks)
# first and 13 (the footer: orphan check, sleep cap, exact row count) last. Between them:
#   ci-deploy.test.sh                        02          core deploy and canary
#   ci-deploy-sdk-smoke.test.sh              03          the deploy-time SDK Bash smoke, user namespaces and env-file cleanup
#   ci-deploy-state-file.test.sh             08          the deploy state file
#   ci-deploy-replica-restart.test.sh        04          single-replica restart, quiesce and pull policy
#   ci-deploy-login-hygiene.test.sh          05          pull retry, registry login and credential hygiene
#   ci-deploy-key-overlay-decision.test.sh   09, 10, 12  Guard 7 (GitHub App key overlay), the rows that decide who gets the key
#   ci-deploy-key-overlay-refusal.test.sh    09, 11, 12  Guard 7 (GitHub App key overlay), the refusal, control and customer-key rows
#   ci-deploy-relay-hostkey.test.sh          06, 07      GHCR read retirement, image freshness, peer fan-out, relay, host key and KB probe
#
# The fragments were cut to keep each file inside the 30 s shellcheck budget (ADR-324), and the suites to keep each one far
# from its time bound. A fragment name does not match *.test.sh, so no glob runs one alone. Add a row to a fragment and
# raise CI_DEPLOY_EXPECTED_ROWS in each suite that sources it. A new fragment needs a suite: the footer rejects an orphan.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Exactly the counted rows the fragments below print; fragment 13 checks it.
CI_DEPLOY_EXPECTED_ROWS=140

source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh"
source "$SCRIPT_DIR/ci-deploy-test-02-core-deploy-canary.sh"
source "$SCRIPT_DIR/ci-deploy-test-13-footer.sh"
