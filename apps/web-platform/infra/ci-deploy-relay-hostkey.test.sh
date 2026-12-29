#!/usr/bin/env bash
set -euo pipefail

# ci-deploy.sh suite: the session relay, the host key and the KB probe.
# ci-deploy.test.sh is the index of the family.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Exactly the counted rows the fragments below print; fragment 13 checks it.
CI_DEPLOY_EXPECTED_ROWS=103

source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh"
source "$SCRIPT_DIR/ci-deploy-test-07-relay-hostkey-footer.sh"
source "$SCRIPT_DIR/ci-deploy-test-13-footer.sh"
