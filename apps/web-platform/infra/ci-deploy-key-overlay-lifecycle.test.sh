#!/usr/bin/env bash
set -euo pipefail

# ci-deploy.sh suite: Guard 7 (GitHub App key overlay), the merge, boot launch, control and customer-key rows.
# ci-deploy.test.sh is the index of the family.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Exactly the counted rows the fragments below print; fragment 13 checks it.
CI_DEPLOY_EXPECTED_ROWS=51

trap 'echo "FAIL: the suite ended before fragment 01 installed its EXIT trap"; exit 1' EXIT
source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh"
source "$SCRIPT_DIR/ci-deploy-test-09-key-overlay-setup.sh"
source "$SCRIPT_DIR/ci-deploy-test-17-key-overlay-lifecycle-rows.sh"
source "$SCRIPT_DIR/ci-deploy-test-12-key-overlay-close.sh"
source "$SCRIPT_DIR/ci-deploy-test-13-footer.sh"
