# Tasks — feat-one-shot-14038-gate2-cf-factory-infra

- [ ] Author `apps/factory-orchestrator/worker/src/cf-entrypoint.ts` + deterministic `scripts/build-worker.ts` + `dist/index.js`
- [ ] Author `apps/factory-orchestrator/infra/` Terraform v5 root (`main.tf`, `variables.tf`, `storage.tf`, `worker.tf`, `access.tf`, `outputs.tf`, `.gitignore`, `.pr-plan-skip`, `.terraform.lock.hcl`, `main.test.sh`)
- [ ] Update `scripts/encryption-posture-ledger.json` and `plugins/soleur/test/infra-validation-detect.test.sh` (TS13b)
- [ ] Implement Gate 2 hardening: durable cross-isolate inbox/nonce store, external `reconcile-by-opKey` probe, GitHub App HTTP `GitHubMergeQueuePort` client, empirical G4 run-profile telemetry calibration
- [ ] Implement machine-readable reference workflow validator (`src/workflow-validator.ts`)
- [ ] Implement conformance domain engine (`src/conformance-engine.ts`), 51-scenario ADR-344 §4 suite (`test/adr-344-conformance.test.ts`), and §2.3 DR verification (`test/dr-verification.test.ts`)
- [ ] Update `apps/factory-orchestrator/README.md`
- [ ] Verify all tests, strict `workerd` `tsc --noEmit`, `terraform fmt/validate`, `main.test.sh`, `lint-encryption-posture.py`, `r2-legacy-endpoint-shrink.test.ts`, `infra-validation-detect.test.sh`, `grok-pre-push-gate.sh`
- [ ] Run code review + resolve findings + archive KB plan/specs + ship PR
- [ ] Stop before live `terraform apply` and present exact per-command go-ahead request
