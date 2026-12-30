#!/usr/bin/env bash
set -euo pipefail

# ci-deploy.sh suite: the kernel denial row of the diagnosis bundle of a failed sandbox probe.
# ci-deploy.test.sh is the index of the family.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Exactly the counted rows the fragments below print; fragment 13 checks it.
CI_DEPLOY_EXPECTED_ROWS=48

trap 'echo "FAIL: the suite ended before fragment 01 installed its EXIT trap"; exit 1' EXIT
source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh"
source "$SCRIPT_DIR/ci-deploy-test-18-sandbox-diag-setup.sh"
source "$SCRIPT_DIR/ci-deploy-test-20-kernel-denial-rows.sh"
source "$SCRIPT_DIR/ci-deploy-test-13-footer.sh"
