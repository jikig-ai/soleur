# TDD Execution List — OpenCode review-seat guard

Execution tier: **Tier C (sequential)**. Tier 0 is ineligible because acceptance fixtures require current producer/consumer source rather than a contract-only test stream. Fewer than three independent tasks exist because the units share files and RED→GREEN dependencies.

Status rule: `[x]` means the named command or inspection ran and its evidence is recorded. Never bulk-toggle checkboxes.

Foreground clause (verbatim): **Fix agents obey the same rule as seats: finish in the foreground.** Brief a fix agent to run its suites with `timeout` in the foreground and to report only after it has the exit code; one that ended a turn "waiting on its own monitor" left unfinished work and a stale exact floor (`EXPECTED_PASSES` 96, real 131) and sat idle about 45 minutes until the lead resumed it with `SendMessage`. Check the exact-floor constant against a green run before committing a fix batch.

## Phase 0: Setup

- [x] 0.1 Complete context and pre-flight: cleanup removed zero worktrees; branch is clean; no stash exists; plan is readable; rebase completed and pushed at `58cb1382f4`; initial format check passed; no design artifacts or baselined-file drawdown; post-rebase overlap preflight returned exit `13` including unrelated PR #14395.
- [x] 0.2 Enumerate current producer/consumer paths and fixture patterns, including every `BASH_GUARDS`, `decideBash`, `decidePermission`, `guardEnvelope`, `configFragment`, and installer consumer. Construct synthesized fixtures and constructed git environments. Keep fresh authority helpers Node-only inside `plugin.ts` (no generator or `lib/agent-registry.ts` import), use only the host-provided `@opencode/plugin/effect` `Tool` constructor, require independent `--authority-root` or `--expected-authority-digest` for vendored enhanced coverage, integrate strict minimized evidence through `run-health-emit.sh`, and register the new floor-bearing suite in `scripts/guard-vacuity-floor.test.sh`. Evidence: `consumer-inventory.md`.

## Phase 1: Generator and installer TDD unit

- [x] 1.1 **RED(unit):** Write rooted generation fixtures for separate canonical/output roots, deterministic exact tuples, token safety, source/target non-leakage, and stale/missing/malformed runtime documents. Correct the existing no-machine-path assertion to compare against the temporary fixture root rather than the real `pluginRoot`. Run them and record the expected failure. Evidence: `.soleur/runs/feat-one-shot-14415-20261219T204322Z/red-generator.log` recorded 19 pass / 2 expected fail across 21 tests. `blockedBy: 0.2`
- [x] 1.2 **GREEN:** Update `sync-opencode-adapter.ts` to thread canonical-input root separately from emitted token roots and generate deterministic guard/classification tuples plus default-deny policy. Regenerate `opencode/opencode.json`. Evidence: `.soleur/runs/feat-one-shot-14415-20261219T204322Z/green-generator-test-1.log` recorded 21 pass / 0 fail (159 assertions); generator `--check` printed `opencode-adapter ok` with exit 0; `git diff --check` exited 0. `blockedBy: 1.1`
- [ ] 1.3 **RED(integration):** Write installer/freshness fixtures for checkout and vendored installs, semantic validity, drift, token safety, source/target non-leakage, independent `--authority-root`/`--expected-authority-digest`, missing-authority `authority-unverified`, and jointly stale canonical/installed copies. Run them and record the expected failure. `blockedBy: 1.2`
- [ ] 1.4 **GREEN:** Update installer and freshness checks to prove resolved-root runtime-document presence, semantic validity, drift, token safety, and non-leakage. Require independent authority for vendored enhanced coverage and implement trusted-source reinstall → restart → canary recovery. `blockedBy: 1.3`

## Phase 2: Adapter TDD unit

- [ ] 2.1 **RED(unit):** Write identity and shell fixtures for verified main/non-review must-PASS behavior, every review mapping, git-history-analyzer, unknown/missing/non-string/malformed identities, both workdir branches, review-only aggregation, and arriving-deny preservation. Run them and record the expected failure. `blockedBy: 0.2`
- [ ] 2.2 **GREEN:** Update `plugin.ts` to validate runtime JSON from `unknown`, freshly validate exact authority tuples through an injectable bounded reader, classify exact identities, and forward identity through trailing optional/options parameters. Migrate every hardcoded `BASH_GUARDS` consumer. `blockedBy: 2.1`
- [ ] 2.3 **RED(unit):** Write top-level execute fixtures for structured `Tool.Error` `RS-EXECUTE`, nested-hook independence, unknown-identity default-deny, and verified main/non-review execute behavior. Use only `import { Tool } from "@opencode/plugin/effect"` and amend the import-shape test to name that single host-provided exception; no `@opencode/schema/tool` or generator import. Run them and record the expected failure. `blockedBy: 2.2`
- [ ] 2.4 **GREEN:** Implement review-only complete-sequence `deny > ask > allow` aggregation and separate top-level `execute.before` `Tool.Error` `RS-EXECUTE` using the verified host-provided `@opencode/plugin/effect` constructor (official v2.6.4/v2.6.6 source and isolated constructor probe). Preserve nested hooks, capture-only Bash workdir publication, and arriving deny. `blockedBy: 2.3`

## Phase 3: Preflight and review-flow TDD unit

- [ ] 3.1 **RED(integration):** Write hermetic preflight and fake-registry fixtures for `CLAUDECODE` precedence, unset/`1`/other `OPENCODE` values, legacy/enhanced/DISABLED states, `reference=none`, stale adapter/reference/config/registry, missing/extra/swapped tuples, wrong modes, missing scripts, duplicate/malformed registry entries, and absent/rejected `execute.before` surfaces. Run them and record the expected failure. `blockedBy: 1.4, 2.4`
- [ ] 3.2 **GREEN:** Implement the hermetic enhanced preflight arm with exact pairwise authority checks, expected live registry IDs/modes, canonical guard order, nonempty scripts, default-deny policy, strict duplicate/malformed registry rejection, proven supported `execute.before` surface, and distinct `coverage=opencode-runtime` verdicts. Do not create `seat-guard-opencode-probe.sh`. `blockedBy: 3.1`
- [ ] 3.3 **GREEN:** Update `review/SKILL.md`, `risk-tier-and-fix-rounds.md`, `seat-brief-base.md`, and `seat-brief-base.test.sh` for the strict preflight → shell canary → execute canary → panel matrix and unsupported-seat abort. Leave the transcript-classifier adapter unchanged and unused on this path. `blockedBy: 3.2`

## Phase 4: Direct-evidence TDD unit

- [ ] 4.1 **RED(unit):** Write direct-export fixtures for well-formed shell/execute exports, malformed input, unknown fields, digest/correlation mismatch, missing `executed:false`, filter failure, and attempted raw persistence. Run them and record the expected failure. `blockedBy: 0.2`
- [ ] 4.2 **GREEN:** Add `seat-guard-live-evidence.sh` and its tests for direct `opencode session export` allowlist filtering, transient-inspection attestations, independent CSPRNG evidence IDs, minimized persistence, and fail-closed error handling. Integrate through a strict minimized-evidence mode in `run-health-emit.sh` with non-zero validation/write failures, document it in `run-health-schema.md`, and cover it in `run-health-emit.test.sh`; create no new persistent store. `blockedBy: 4.1`

## Phase 5: Generated-document TDD unit

- [ ] 5.1 **RED(integration):** Write generated-instructions, ledger, registration-triangle, ADR-339, and strict run-health drift fixtures, including stale-clause absence, residual-preservation assertions, unknown fields, raw identifiers, malformed input, and write failures. Add the new floor-bearing live-evidence suite to `scripts/guard-vacuity-floor.test.sh` `PROMOTED_FILES` and its deferred ledger. Run them and record the expected failure. `blockedBy: 3.3, 4.2`
- [ ] 5.2 **GREEN:** Update the generated instructions template, post-proof ledger rows 32/34 as `downgraded`, row 33 as capture-only `bind`, the registration triangle, ADR-339’s conditional OpenCode addendum, `run-health-emit.sh` strict mode, `run-health-schema.md`, and `scripts/guard-vacuity-floor.test.sh` registration. Remove stale clauses and preserve every unrelated residual verbatim. `blockedBy: 5.1`
- [ ] 5.3 **GREEN:** Append implementation evidence and any new decision to `decision-challenges.md` and `session-state.md`. If a new technical fork exceeds the exhausted CTO spawn cap, leave the PR draft and file the required engineering issue rather than guessing or asking the operator a technical question. `blockedBy: 5.2`

## Phase 6: Verification and handoff

- [ ] 6.1 Execute GREEN and mutation controls, then the targeted Bun/shell suites, canonical guard and registration-triangle suites, and direct-export filter tests. Classify any pre-existing failure against the base before attributing it to this change. `blockedBy: 5.3`
- [ ] 6.2 Run generator and installer drift checks, `sync-grok-agent-compat.ts --check`, `run-health-emit.test.sh`, the work phase’s affected gate, repo-global guard-vacuity and KB-consumer checks, shellcheck, and markdownlint. Use `--ignore-path /dev/null` for `knowledge-base/project/` artifacts so they are actually linted. `blockedBy: 6.1`
- [ ] 6.3 In fresh local sessions, prove `build` and `plan` shell reads and harmless execute calls; `general`/`explore`, hidden internal IDs, and a canonical non-review agent; review shell/execute denials; unknown-custom denials; and a correctly prefixed review read. Record actual identities and outcomes, not registry listings alone. `blockedBy: 6.2`
- [ ] 6.4 In an isolated synthesized target, inject stale/missing config, observe visible failure, regenerate/reinstall, restart a fresh session, and rerun enhanced preflight, both denied canaries, and all main/non-review must-PASS rows. Record before/after verdicts, integer exit codes, and head/config/authority digests. `blockedBy: 6.3`
- [ ] 6.5 On the exact final head, run enhanced preflight and fresh shell and execute canaries in the proven credential-free isolated session before any panel and after every relevant change. Use direct export under L3: transient filtered inspection, exact head/config/registry correlation, closed attestations, and only minimized persistent fields. `blockedBy: 6.4`
- [ ] 6.6 Complete the read-only L2 Article 30/control-coverage/retention determination for the actual provider/account/purpose/infrastructure/data flows and every existing evidence store, including OpenRouter/Mistral coverage. If unregistered processing is confirmed, file a separate tracked issue and keep merge blocked pending operator-authorized amendment; make no unapproved register write. `blockedBy: 6.5`
- [ ] 6.7 Record suite exit codes, head/config/authority digests, direct-inspection attestations, and every unverified arm in run-health and `session-state.md`. Hand off to the one-shot review → QA → compound → ship lifecycle; do not mark ready, merge, or emit `<promise>DONE</promise>` from `work`. `blockedBy: 6.1, 6.2, 6.3, 6.4, 6.5, 6.6`

## Post-creation validation

Every non-exempt implementation task (1.2, 1.4, 2.2, 2.4, 3.2, 3.3, 4.2, 5.2, 5.3) has a corresponding RED task in its `blockedBy` list. Verification tasks 6.1–6.7 are test/evidence tasks, not implementation tasks. The final handoff task is blocked by every verification task.
