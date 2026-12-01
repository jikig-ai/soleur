#!/usr/bin/env bash
# Bounded retry around `terraform init` (Ref #12742). Terraform 1.10.5 makes one attempt per provider
# ZIP and has no knob for it (TF_REGISTRY_DISCOVERY_RETRY covers only registry metadata and the
# SHA256SUMS files). The hashes committed in .terraform.lock.hcl are the supply-chain check;
# `-lockfile=readonly` adds that init refuses a provider the file does not list. ANY non-zero exit is retried: the error text is
# wrapped and coloured, so a download failure cannot be told apart reliably, and init here writes no
# state, takes no lock and (readonly) writes no lockfile. Nothing is masked: terraform's output is
# streamed untouched and the LAST attempt's exit code is the step's exit code.
#
# Call it from the repository root. It enters INFRA_DIR itself: a relative climb out of INFRA_DIR in
# the caller reds row G2b of tests/scripts/test-infra-privileged-tier-census.sh.
# Worst case: 4 x (90 + 10) + 70 = 470 s (a green init measured 8 to 15 s).
set -uo pipefail
cd "${INFRA_DIR:?}" || exit 1
# Cancel: the runner signals only the step's own process, so the step must `exec` this script. INT acts
# when the current attempt or wait ends; otherwise the runner's TERM ends the script 7.5 s later. Either
# way no further attempt starts.
trap 'exit 130' INT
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
