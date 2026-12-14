#!/usr/bin/env bash
# D2 live chain probe (T9), the one body both chain-probe jobs run (keyward-host.yml and
# scheduled-keyward-host-watch.yml): go mod verify, then the liveprobe-tagged TestLiveChain
# against the real ORIGIN. Exits non-zero unless go test prints the exact top-level
# `--- PASS: TestLiveChain` line: a renamed or filtered-out test runs nothing and exits 0.
# Pinned by plugins/soleur/test/scheduled-keyward-host-watch.test.sh (L rows).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
log=$(mktemp)
trap 'rm -f "$log"' EXIT
go mod verify
rc=0
go test -count=1 -tags liveprobe -run '^TestLiveChain$' -v ./internal/wire 2>&1 | tee "$log" || rc=$?
((rc == 0)) || { echo "live-probe: go test exited $rc" >&2; exit "$rc"; }
grep -qxF -- "--- PASS: TestLiveChain" <(sed -E 's/ \([0-9.]+s\)$//' "$log") \
  || { echo "live-probe: TestLiveChain did not report --- PASS" >&2; exit 1; }
