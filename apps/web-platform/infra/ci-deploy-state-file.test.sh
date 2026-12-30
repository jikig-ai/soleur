#!/usr/bin/env bash
set -euo pipefail

# ci-deploy.sh suite: the deploy state file and the blocking probe's rollback line.
# ci-deploy.test.sh is the index of the family.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Exactly the counted rows the fragments below print; fragment 13 checks it.
CI_DEPLOY_EXPECTED_ROWS=31

source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh"
source "$SCRIPT_DIR/ci-deploy-test-08-deploy-state.sh"
source "$SCRIPT_DIR/ci-deploy-test-13-footer.sh"
