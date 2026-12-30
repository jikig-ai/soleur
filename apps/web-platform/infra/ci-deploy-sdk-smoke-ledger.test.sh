#!/usr/bin/env bash
set -euo pipefail

# ci-deploy.sh suite: the SDK Bash smoke's ledger and deploy gate, user namespaces and env-file cleanup.
# ci-deploy.test.sh is the index of the family.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Exactly the counted rows the fragments below print; fragment 13 checks it.
CI_DEPLOY_EXPECTED_ROWS=44

trap 'echo "FAIL: the suite ended before fragment 01 installed its EXIT trap"; exit 1' EXIT
source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh"
source "$SCRIPT_DIR/ci-deploy-test-14-sdk-bash-smoke-setup.sh"
source "$SCRIPT_DIR/ci-deploy-test-15-sdk-bash-smoke-ledger-and-gate.sh"
source "$SCRIPT_DIR/ci-deploy-test-13-footer.sh"
