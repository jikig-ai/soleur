# Tasks: OpenCode review-seat guard and truthful preflight

- Branch: `feat-one-shot-14415`
- Issue: #14415
- Plan: `knowledge-base/project/plans/2026-12-19-fix-opencode-review-seat-guard-plan.md`
- CPO implementation sign-off: 2026-12-20 (not merge approval)

## Phase 1: Setup and RED controls

- [x] 1.1 Verify the feature worktree, branch, HEAD, CPO B1 sign-off, decision ledger T1–T14/B1–B3/L1–L3, and the continue-with-notice collision disposition. Re-probe any changed target or planned file before editing.
- [x] 1.2 Read the current producer/consumer paths and base-branch conventions. Enumerate every `BASH_GUARDS`, `decideBash`, `decidePermission`, `guardEnvelope`, `configFragment`, and installer consumer; construct synthesized fixtures and constructed git environments.
- [x] 1.3 Write failing generator and installer fixtures for separate canonical/output roots, deterministic exact tuples, token safety, checkout/vendored drift, source/target non-leakage, and stale/missing/malformed runtime documents.
- [x] 1.4 Write failing adapter fixtures for verified main/non-review must-PASS behavior, every review mapping, git-history-analyzer, unknown/missing/non-string/malformed identities, both workdir branches, review-only guard aggregation, top-level execute `RS-EXECUTE`, and arriving-deny preservation.
- [x] 1.5 Write failing hermetic preflight, live-registry, authority-tuple, and direct-export filter fixtures. Include ambient `OPENCODE` values, `CLAUDECODE` precedence, legacy/enhanced/DISABLED states, swapped/extra/stale tuples, malformed export, unknown fields, digest mismatch, and attempted raw persistence.
- [x] 1.6 Execute every new RED control and record its integer exit code and the clause it proves. Do not start implementation until each required control fails for the stated reason.

## Phase 2: Core implementation

- [x] 2.1 Update `sync-opencode-adapter.ts` to thread canonical-input root separately from emitted token roots and generate deterministic guard/classification tuples plus default-deny policy. Regenerate `opencode/opencode.json` through the canonical generator.
- [x] 2.2 Update `plugin.ts` to validate runtime JSON from `unknown` and freshly validate exact authority tuples through an injectable, bounded, timeout-limited registry reader before every shell/execute classification.
- [x] 2.3 Add exact canonical and reviewed built-in classifications with trailing optional/options identity parameters. Emit review `agent_type` only for the exact review subset, default-deny unclassified identities, and migrate every hardcoded `BASH_GUARDS` consumer.
- [x] 2.4 Implement review-only complete-sequence `deny > ask > allow` aggregation and separate top-level `execute.before` `Tool.Error` `RS-EXECUTE` using the verified OpenCode v2.6.4 host constructor. Preserve verified non-review behavior, nested hooks, capture-only Bash workdir publication, and arriving deny.
- [x] 2.5 Update installer and freshness checks to prove resolved-root runtime-document presence, semantic validity, drift, token safety, and source/target non-leakage in checkout and vendored installs. Implement regenerate → reinstall → restart → canary recovery.
- [x] 2.6 Implement the hermetic enhanced preflight arm with exact pairwise authority checks, expected live registry IDs/modes, canonical guard order, nonempty scripts, default-deny policy, and distinct `coverage=opencode-runtime` verdicts. Do not create `seat-guard-opencode-probe.sh`.
- [x] 2.7 Update `review/SKILL.md`, `risk-tier-and-fix-rounds.md`, `seat-brief-base.md`, and `seat-brief-base.test.sh` for the strict preflight → shell canary → execute canary → panel matrix and unsupported-seat abort. Leave the transcript-classifier adapter unchanged and unused on this path.
- [x] 2.8 Add `seat-guard-live-evidence.sh` and its tests for direct `opencode session export` allowlist filtering, transient-inspection attestations, independent CSPRNG evidence IDs, minimized persistence, and fail-closed error handling.
- [x] 2.9 Update the generated instructions template, post-proof ledger rows 32/34 as `downgraded`, row 33 as capture-only `bind`, the registration triangle, and ADR-339’s conditional OpenCode addendum. Remove stale clauses and preserve every unrelated residual verbatim.
- [x] 2.10 Append implementation evidence and any new decision to `decision-challenges.md` and `session-state.md`. If a new technical fork exceeds the exhausted CTO spawn cap, leave the PR draft and file the required engineering issue rather than guessing or asking the operator a technical question.

## Phase 3: Testing and evidence

- [x] 3.1 Execute GREEN and mutation controls, then the targeted Bun/shell suites, canonical guard and registration-triangle suites, and direct-export filter tests. Classify any pre-existing failure against the base before attributing it to this change.
- [x] 3.2 Run generator and installer drift checks, `sync-grok-agent-compat.ts --check`, the work phase’s affected gate, repo-global guard-vacuity and KB-consumer checks, shellcheck, and markdownlint. Use `--ignore-path /dev/null` for `knowledge-base/project/` artifacts so they are actually linted.
- [x] 3.3 In fresh local sessions, prove `build` and `plan` shell reads and harmless execute calls; `general`/`explore`, hidden internal IDs, and a canonical non-review agent; review shell/execute denials; unknown-custom denials; and a correctly prefixed review read. Record actual identities and outcomes, not registry listings alone.
- [x] 3.4 In an isolated synthesized target, inject stale/missing config, observe visible failure, regenerate/reinstall, restart a fresh session, and rerun enhanced preflight, both denied canaries, and all main/non-review must-PASS rows. Record before/after verdicts, integer exit codes, and head/config/authority digests.
- [x] 3.5 On the exact final head, run enhanced preflight and fresh shell and execute canaries in the proven credential-free isolated session before any panel and after every relevant change. Use direct export under L3: transient filtered inspection, exact head/config/registry correlation, closed attestations, and only minimized persistent fields.
- [x] 3.6 Complete the read-only L2 Article 30/control-coverage/retention determination for the actual provider/account/purpose/infrastructure/data flows and every existing evidence store, including OpenRouter/Mistral coverage. If unregistered processing is confirmed, file a separate tracked issue and keep merge blocked pending operator-authorized amendment; make no unapproved register write.
- [x] 3.7 Record suite exit codes, head/config/authority digests, direct-inspection attestations, and every unverified arm in run-health and `session-state.md`. Hand off to the one-shot review → QA → compound → ship lifecycle; do not mark ready, merge, or emit `<promise>DONE</promise>` from `work`.
