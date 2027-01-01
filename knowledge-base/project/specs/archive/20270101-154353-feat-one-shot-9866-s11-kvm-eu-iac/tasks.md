# Tasks — `feat-one-shot-9866-s11-kvm-eu-iac`

Plan: [2026-12-31-chore-s11-kvm-eu-node-iac-spike-plan.md](../../../plans/2026-12-31-chore-s11-kvm-eu-node-iac-spike-plan.md)
Issue: `#9866` (`Closes #9866` only; keep `#9842`, `#9854`, `#9773`, `#14404`, `#9853` OPEN and `ADR-355` at `status: proposed`)
Spend Cap: `$0.00` incremental spend (zero paid bare-metal orders, zero live cloud mutations)

## Phase 1: Lock Pre-Run S11 Criteria in `ADR-355`

- [x] **1.1** Append the exact 7-gate `#### Spike S11 (#9866) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-31, Items T1–T4)` table (`S11-1..S11-7`, verbatim from the deepened plan) to `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` preserving `status: proposed` and all existing S0–S10 rows verbatim (observe Landmine 5 in the plan so `lint-infra-no-human-steps.py` passes cleanly).
- [x] **1.2** Verify `python3 scripts/lint-infra-no-human-steps.py knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` passes and commit the pre-run lock cleanly before implementing S11 harness code.

## Phase 2: Quarantined Offline IaC Conformance Harness, Evaluator, & Guards

- [x] **2.1** Create `apps/web-platform/test/s11-kvm-eu-iac-spike/candidate-matrix.ts` encoding Zod-validated primary-source specs, IaC rule outcomes, live verified EUR/USD pricing (`expenses.md` `$414.59/mo` Fixed COGS + CTS at `N=1`/`N=3`/`N=10`), and CLO `L1`–`L6` Art. 28/DPA/AVV posture for all 4 compute options (`hetzner-robot-ax42`, `scaleway-em-b220e-nvme`, `hetzner-cloud-cpx32`, `hyperscaler-nested-virt`).
- [x] **2.2** Create `apps/web-platform/test/s11-kvm-eu-iac-spike/kvm-substrate-probe.ts` implementing a read-only local `/dev/kvm` (`stat.isCharacterDevice()` + `accessSync(..., R_OK | W_OK)`) and `/proc/cpuinfo` (`^flags\s*:` `/\b(vmx|svm)\b/`) probe with an injectable read-only `fsDeps` seam so unit tests cover all 4 host states (accessible KVM, `EACCES`, non-char-device spoof, KVM-less `ENOENT` CI runner) with `liveBaremetalBootVerified: false`.
- [x] **2.3** Create `apps/web-platform/test/s11-kvm-eu-iac-spike/iac-prototype.ts` synthesizing the canonically formatted Scaleway `EM-B220E-NVMe` HCL/`cloud-init`/`tftest` blueprint (`subscription_period = "hourly"` on `data.scaleway_baremetal_offer`, `cloud_init.length <= 127_998`, `replace_triggered_by = [terraform_data.cloud_init_hash]`, all 3 `blkid` arms) and a compact (~40–60 LOC) Hetzner Robot diagnostic comparison in `os.tmpdir()` (zero tracked `*.tf`/`.pr-plan-skip`; zero literal `r2.cloudflarestorage.com` or legacy 32-hex ID anywhere in `.ts` code/comments; `-backend=false` on every `terraform init` line), plus comment-stripped balanced-brace `validateBaremetalIacBlueprint(files, checks = IAC_RULE_CHECKS)` (`MIN_IAC_RULES_FLOOR = 12`, per-resource iteration) and fail-closed `runTerraformFmtCheck` (skipping ONLY on `ENOENT` with sanitized env).
- [x] **2.4** Create `apps/web-platform/test/s11-kvm-eu-iac-spike/stock-preflight.ts` implementing the fail-closed 4-class (`stock | config | unreachable | malformed`) Scaleway bare-metal offer stock-preflight evaluator with strict `new URL()` `origin === "https://api.scaleway.com"` pinning, `/^[A-Za-z0-9-]+$/` offer regex + EU zone validation before URL build, exact offer-name matching (`0` -> `config`, `> 1` -> `malformed`), required `action: "create" | "replace"`, and sanitized `/^[a-z_]{1,64}$/` error codes.
- [x] **2.5** Create `apps/web-platform/test/s11-kvm-eu-iac-spike/s11-evaluator.ts` implementing locked `S11-1..S11-7` gate evaluation, recursive `redactS11Payload` scrubbing + fail-closed `assertNoPiiOrSecretsRecursive` (`charCodeAt` control-char loop, `WeakSet` cycle guard, ISO-8601 & 64-hex SHA-256 preservation, Scaleway key patterns), mandatory `disclosed_as: "not-publicly-claimed"`, fail-closed `S11-7` input validation (rejecting `liveBaremetalBootVerified: true` at `$0.00` or `armCUnparkBlocked: false` while `!liveBaremetalBootVerified`), and canonical sorted-key SHA-256 hashing computed strictly over the redacted deterministic conformance payload (with `environmentReceipt` separated outside the hash).
- [x] **2.6** Create thin (~40–50 LOC) `apps/web-platform/test/s11-kvm-eu-iac-spike/run-s11-offline.ts` CLI driver executing the offline verification flow in `os.tmpdir()` with `try/finally` cleanup (`0` scratch leftovers) at `$0.00` spend.
- [x] **2.7** Create Guard 1 (`apps/web-platform/test/s11-kvm-eu-iac-spike/boundary-guard.test.ts` — memoized `source-scan.ts`, Scan 1 + Scan 2, chained `<= 2` `..` parent-hop check, spawn-callee-anchored `FORBIDDEN_PRIVILEGED_OP_RE`, anti-vacuity floors, 5-row mutation matrix with ALL forbidden needles dynamically assembled at runtime to satisfy `repo-wide-containment.test.ts`, `r2-p4-fence.test.sh` CZ, `bwrap-test-wrapper.test.ts`, and `r2-legacy-endpoint-shrink.test.ts`).
- [x] **2.8** Create Guard 2 (`apps/web-platform/test/s11-kvm-eu-iac-spike/iac-conformance.test.ts` — Scaleway PASS, Hetzner Robot NO-GO, >= 10 RED mutation rows incl. injectable truncated checks floor + non-canonical `nl-ams-1` PASS + stock-preflight matrix + 4-state `/dev/kvm` DI tests) and `apps/web-platform/test/s11-kvm-eu-iac-spike/s11-evaluator.test.ts` (all 7 gates + CLO C2 redaction positive/negative controls + fail-closed `S11-7` input checks + cross-host SHA-256 stability).
- [x] **2.9** Run targeted offline tests and affected repo-wide gates:
  - `cd apps/web-platform && ./node_modules/.bin/eslint test/s11-kvm-eu-iac-spike/ --max-warnings 0`
  - `cd apps/web-platform && npm run test:ci -- test/s11-kvm-eu-iac-spike/ test/repo-wide-containment.test.ts test/bwrap-test-wrapper.test.ts test/eslint-config.test.ts`
  - `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`
  - `bash plugins/soleur/test/r2-state-move.test.sh` (affected R2 Guard 3 check)
  - `bash plugins/soleur/test/r2-p4-fence.test.sh` (affected `terraform init` CZ check)
  - `bash plugins/soleur/test/infra-validation-detect.test.sh`
  - `cd apps/web-platform && NODE_OPTIONS="--max-old-space-size=4096" ./node_modules/.bin/tsc --noEmit --incremental false`
  - Confirm CI's required `test` check on the pushed head covers the full repo suite.

## Phase 3: Offline Run, Provisioning Design Note, & Append-Only `ADR-355` Verdict

- [x] **3.1** Run `run-s11-offline.ts` at `$0.00` spend and capture the verbatim `S11_VERDICT=NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A`, SHA-256 digest, local `/dev/kvm` probe output, and `terraform fmt -check` receipt.
- [x] **3.2** Write `knowledge-base/project/s11-kvm-eu-iac-results.md` containing the machine-verifiable verdict header, 4-option matrix, IaC hard-rule conformance table, Scaleway canonical blueprint & Robot diagnostic analysis, LUKS2/Doppler/networking/ready-time budget contract, verbatim vetted CLO `L1`–`L6` legal posture section (anchor-only citations), and COO/CFO unit-economics & `P1`–`P4` unpark gates.
- [x] **3.3** Append S11 post-run addendum, CLO Legal Governance Addendum (`L1`–`L6`), `Stage-0 Spike Status Summary` row, and `Consequences`/`Cost Impacts`/`NFR Impacts` S11 citations to `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed` preserved).
- [x] **3.4** Run final verification checks:
  - `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - `bash scripts/pqc-public-claim-guard.test.sh`
  - `grep -o 'S11_VERDICT=NO_GO_ROBOT_PARKED_SCALEWAY_STAY_ARM_A' knowledge-base/project/s11-kvm-eu-iac-results.md`
  - Verify `git diff --name-only origin/main...HEAD` has zero edits to `apps/web-platform/{server,lib,app,infra}/`, `infra/`, `.github/workflows/`, `docs/legal/**`, `knowledge-base/legal/**`, `knowledge-base/operations/expenses.md`, `test/helpers/real-sdk-files.ts`, or `test/repo-wide-suites.ts`.
