#!/usr/bin/env bash
set -euo pipefail

# ci-deploy.sh suite: core deploy and canary, and the index of the ci-deploy test family (#13062).
# A comment elsewhere that names ci-deploy.test.sh means the family, not only this file.
#
# The suites share the fragments ci-deploy-test-NN-*.sh beside this file. Every suite sources 01 (bootstrap and mocks)
# first and 13 (the footer: structure check, sleep cap, exact row count) last. Between them:
#   ci-deploy.test.sh                            02          core deploy and canary
#   ci-deploy-container-run.test.sh              16          the Inngest link, the docker run arguments and the canary isolation probes
#   ci-deploy-sdk-smoke.test.sh                  14, 03      the deploy-time SDK Bash smoke, verdicts and soak counters
#   ci-deploy-sdk-smoke-ledger.test.sh           14, 15      the SDK Bash smoke's ledger and deploy gate, user namespaces and env-file cleanup
#   ci-deploy-state-file.test.sh                 08          the deploy state file and the blocking probe's rollback line
#   ci-deploy-sandbox-diag.test.sh               18, 19      the diagnosis bundle of a failed sandbox probe
#   ci-deploy-kernel-denial.test.sh              18, 20      the kernel denial row of the diagnosis bundle
#   ci-deploy-replica-restart.test.sh            04          single-replica restart, quiesce and pull policy
#   ci-deploy-login-hygiene.test.sh              05          pull retry, registry login and credential hygiene
#   ci-deploy-key-overlay-decision.test.sh       09, 10, 12  Guard 7 (GitHub App key overlay), the rows that decide who gets the key
#   ci-deploy-key-overlay-refusal.test.sh        09, 11, 12  Guard 7 (GitHub App key overlay), the first runtime-hijack refusal classes
#   ci-deploy-key-overlay-refusal-edges.test.sh  09, 21, 12  Guard 7 (GitHub App key overlay), the other refusal classes, the name forms and the exceptions
#   ci-deploy-key-overlay-lifecycle.test.sh      09, 17, 12  Guard 7 (GitHub App key overlay), the merge, boot launch, control and customer-key rows
#   ci-deploy-ghcr-retirement.test.sh            06          GHCR read retirement, image freshness and peer fan-out
#   ci-deploy-relay-hostkey.test.sh              07          the session relay and the host key
#   ci-deploy-kb-probe.test.sh                   22          the blocking KB semantic canary probe
#
# The fragments were cut to keep each file inside the 30 s shellcheck budget (ADR-324), and the suites to keep each one far
# from its time bound. A fragment name does not match *.test.sh, so no glob runs one alone; run one part with
# `bash apps/web-platform/infra/<suite>.test.sh`. The names of 03, 06 and 07 are older than the split: go by this table.
#
# To add a row, put it in a fragment and raise CI_DEPLOY_EXPECTED_ROWS in each suite that prints it. A new fragment takes the next
# free number, a `source` line in a suite, and its number in that suite's row above. A new suite copies the lines of another one,
# and needs a row above and, after its commit, a row in both shard tables:
# `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write`. Names use lower-case letters, digits and
# hyphens; two spaces separate the columns above. The footer rejects a table that does not match the `source` lines. ci-deploy-flush.test.sh and worktrees-luks-deploy.test.sh borrow the mocks of 01 but are not family.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Exactly the counted rows the fragments below print; fragment 13 checks it.
CI_DEPLOY_EXPECTED_ROWS=83

trap 'echo "FAIL: the suite ended before fragment 01 installed its EXIT trap"; exit 1' EXIT
source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh"
source "$SCRIPT_DIR/ci-deploy-test-02-core-deploy-canary.sh"
source "$SCRIPT_DIR/ci-deploy-test-13-footer.sh"
