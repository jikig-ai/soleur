#!/usr/bin/env bash
set -euo pipefail

# ci-deploy.sh suite: GHCR read retirement, image freshness and peer fan-out.
# ci-deploy.test.sh is the index of the family.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Exactly the counted rows the fragments below print; fragment 13 checks it.
CI_DEPLOY_EXPECTED_ROWS=59

trap 'echo "FAIL: the suite ended before fragment 01 installed its EXIT trap"; exit 1' EXIT
source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh"
source "$SCRIPT_DIR/ci-deploy-test-06-ghcr-retirement-key-overlay.sh"
source "$SCRIPT_DIR/ci-deploy-test-13-footer.sh"
