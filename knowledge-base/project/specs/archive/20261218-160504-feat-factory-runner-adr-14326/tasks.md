# Tasks: factory runner ADR (#14326, design-only)

Plan: `knowledge-base/project/plans/2026-12-18-docs-factory-runner-adr-execution-engine-plan.md`. Only `knowledge-base/**` changes. No code, Terraform, Doppler write, or apply.

## Phase 1: ADR-352

- [x] 1.1 Create `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md`, with frontmatter `status: proposed` and the `##` order from plan Phase 1.
- [x] 1.2 Context, with the "On `main` today:" anchor list. Verify each anchor with `git grep` on `origin/main`.
- [x] 1.3 Decision: `### D1` … `### D16` plus `### Volume lifecycle`, including the wire-contract tables (error body key `code`) and the plan-review additions.
- [x] 1.4 Obligation matrix: Worker rows D4, D5, D6, D7, D10, D11, plus the dispatch mapping, `dispatchMode`, and the infra rows.
- [x] 1.5 PLANNED, not built (production gates only); Credential inventory and first-revoke order; Legal posture; Alternatives Considered; Consequences; References.

## Phase 2: Cross-references

- [x] 2.1 ADR-344: add the `related_adrs` slug, put same-line `(ADR-352)` on every "runner ADR" line, add the status line, table rows, open items, replay and tombstone pointers, and the obligation-matrix pointer line.
- [x] 2.2 Runbook: repoint to ADR-352, add the precondition (vii) Logs pointer, and keep acceptance in precondition 1.
- [x] 2.3 `model.c4`: correct the `factoryRunner -> github` and `factoryRunner -> doppler` edge text only, then run `bash scripts/regenerate-c4-model.sh`.
- [x] 2.4 Counsel brief: add the EC-4 item 3 runner limb. Leave `status` unchanged.
- [x] 2.5 spec.md: correct the TR4 index and C4 clauses, and add the one-line FR5 pointer.
- [x] 2.6 After searching for an existing issue, file the `deferred-scope-out` issue about the "isolated" Doppler wording in `apps/factory-orchestrator/infra/{access,outputs,variables}.tf`. Searched: none open. Co-sign DISSENT, so recorded as the ADR-352 Obligation matrix row "D2 Worker Doppler wording" (build PR owns it) instead of an issue.

## Phase 3: Verification

- [x] 3.1 Run the commands for AC1–AC11 from the plan, with `F`, `A` and `R` set.
- [x] 3.2 C4 suites: `c4-model-freshness.test.sh`, `c4-canonical.test.ts`, the vitest `c4-canonical-mirror.test.ts`, and `c4-count-parity.test.sh`.
- [x] 3.3 `bash scripts/check-adr-ordinals.sh`, `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`, and `bash scripts/markdown-lint.sh` on the changed `.md` files.
