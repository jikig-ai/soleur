#!/usr/bin/env bash
# Bounded retry around `terraform init` (Ref #12742). Terraform 1.10.5 makes one attempt per provider
# download and has no knob. ANY non-zero exit is retried: the error text is wrapped and coloured, so a
# download failure cannot be told apart reliably, and init here writes no state, takes no lock and
# (readonly) writes no lockfile. Nothing is masked: terraform's output is streamed untouched and the
# LAST attempt's exit code is the step's exit code.
#
# Call it from the repository root. It enters INFRA_DIR itself: a relative climb out of INFRA_DIR in
# the caller reds row G2b of tests/scripts/test-infra-privileged-tier-census.sh.
# Worst case: 4 x (90 + 10) + 70 = 470 s.
set -uo pipefail
cd "${INFRA_DIR:?}" || exit 1
trap 'exit 130' INT   # a cancelled job stops here instead of starting the next attempt
backoff=(10 20 40)
attempts=$(( ${#backoff[@]} + 1 ))
for (( n = 1; ; n++ )); do
  rc=0
  timeout -k 10 90 terraform init -input=false -lockfile=readonly || rc=$?
  (( rc == 0 )) && exit 0
  (( n == attempts )) && break
  echo "::warning::terraform init attempt ${n}/${attempts} exited ${rc}; retrying in ${backoff[n-1]}s"
  sleep "${backoff[n-1]}"
done
echo "::error::terraform init failed on all ${attempts} attempts; last exit ${rc}"
exit "$rc"
