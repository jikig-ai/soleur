---
title: "fix: OpenCode review seats enforce guard and truthful preflight"
type: fix
date: 2026-12-19
revision: 2026-12-20
slug: fix-opencode-review-seat-guard
branch: feat-one-shot-14415
issue: 14415
closes: 14415
priority: P1
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# OpenCode review seats: enforce review-seat-guard and truthful preflight coverage

> Revised 2026-12-20 after recovered-plan review. Operator authorizations B2 and B3 and binding rulings T1–T14/L1–L3 are recorded in `knowledge-base/project/specs/feat-one-shot-14415/decision-challenges.md`. That ledger owns rationale and dissent; this plan owns the resulting work. No implementation or live canary evidence exists at HEAD `9dc28969bd246fc2535b1065a975b6822339d270`; every delivered-behavior statement below is conditional on implementation and exact-head proof.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

Align the OpenCode adapter’s shell and code-execution identity classification and guard binding with the canonical review-seat trust decision, and make preflight report enhanced coverage only when fresh authority tuples and direct runtime evidence prove it. Exact canonical review identities receive review scope; verified main and known non-review identities retain their existing behavior; unknown, missing, non-string, and malformed identities default-deny. Keep the duration-bound work in #14399 and PR #14407 and the transcript-classifier adapter unchanged.

## Research Insights

**Recovered planning coverage:** the original planning child executed roles sequentially inline and disclosed `Reviewed-Coverage: sequential-fallback`. Independent plan-review consultations subsequently ran for code simplicity, architecture, spec flow, product, engineering strategy, and legal. The TypeScript lens was applied inline from its canonical definition because OpenCode has no registered `engineering/review/typescript-reviewer` agent; that lens carries `Reviewed-Coverage: sequential-fallback` and is not claimed as an independent seat.

### Premise Validation

- #14415 was OPEN with no closing PR at the initial collision check. PR #14418 is this branch’s own empty draft, not a duplicate implementation. #14399 and PR #14407 are separate duration-bound scope and remain excluded.
- The current adapter binds only browser and destructive guards (`plugins/soleur/opencode/plugin.ts` `BASH_GUARDS`) and emits no `agent_type` (`guardEnvelope`). `decideBash` returns on the first decision, and `createSetup` forwards no `event.agent`.
- The generator currently emits only `skills` and `instructions`; `configFragment()` takes no canonical root. The installer skips generated `opencode/opencode.json` in `expectedInstalled` and merges only public `skills`/`instructions` into operator config.
- Current preflight reports registration-only ACTIVE and DISABLED with exit 0. The current review reference permits unsupported-harness skip-and-proceed, legacy `reference=none`, and DISABLED/printed-canary paths that the final strict matrix rejects.
- Ledger rows 32 and 34 currently record review-guard and top-level execute absence. Row 33 is a distinct capture-only Bash workdir binding and delivers no decision.
- The roadmap soft freeze names multi-harness adapters. Live issue metadata showed #14415 created after that freeze with no milestone. Operator B2 subsequently authorized a safety exception; B3 authorized keeping panels while closing the separate execute path, default-denying unknown identities, and aborting unsupported review seats.
- Official OpenCode v2.6.4 source was re-fetched during final CTO review for `execute.before`, tool execution, code-mode launch, nested shell permission checks, and session export. Local `opencode --version` reported `opencode v2.6.4`.

### Property List

1. Every canonical agent and explicitly verified built-in identity has an exact OpenCode-ID/canonical-ID/class tuple; only the canonical review subset receives review `agent_type`.
2. Unknown, missing, non-string, malformed, stale, or swapped identities and authority data fail closed before execution; verified main and known non-review behavior remains available.
3. Exact review-subset shell calls evaluate every generated guard and aggregate `deny > ask > allow`; exact review-subset top-level execute calls receive pre-execution `Tool.Error` `RS-EXECUTE`.
4. Runtime and enhanced preflight validate exact pairwise authority tuples freshly, not sets, cached setup state, or two generated artifacts alone.
5. Every OpenCode review batch requires trusted enhanced ACTIVE plus fresh direct shell `RS-PREFIX` and execute `RS-EXECUTE` evidence tied to exact head/config/registry digests; every other state aborts.
6. Direct `opencode session export` is filtered fail-closed and transiently inspected; persistent evidence is minimized and contains closed correlation attestations, not raw identifiers or raw export.
7. Generated instructions, ledger rows, and ADR-339 describe only proven behavior, use `downgraded` for narrowed scope, and preserve every unrelated residual.
8. Verified main/non-review must-PASS behavior and an isolated regenerate/reinstall/restart/canary recovery drill prove availability and recoverability.
9. Duration-bound work, the transcript classifier, canonical guard rules, `hooks.json`, production surfaces, and unrelated residuals remain unchanged.

### Cut List

- **Only append `review-seat-guard.sh`** → no identity reaches it; cut as a complete fix.
- **Generic path-to-colon conversion or allow-all-unmapped** → unknown identities could inherit scope or remain unprotected; cut for exact classification and default-deny.
- **First-decision-wins for review seats** → an earlier ask can suppress a later RS-* deny; cut for review-only complete aggregation.
- **Set-only comparison, setup-only validation, or manifest-plus-config equality alone** → swapped pairs and jointly stale artifacts pass; cut for fresh exact tuples and live registry checks.
- **Private guard members in operator `<configdir>/opencode.json`** → source/target confusion and unverified host-schema tolerance; cut for the resolved-plugin-root document with non-leak tests.
- **`seat-guard-opencode-probe.sh`** → inferred, duplicative, and unnecessary because direct trusted preflight invocation already exists; cut per final CTO T11.
- **Worktree review code executing with lead credentials** → forbidden trust boundary; cut for a proven isolated credential-free canary environment or the existing origin/main-only rule.
- **Reply, classifier, general event log, sanitized-only export, static fixture, or earlier-head evidence** → does not prove the exact direct call on the loaded head; cut.
- **Persisting raw export, raw session/message/call IDs, cwd, prompts, or unrelated transcript content** → unnecessary processing and retention exposure; cut for transient filtered inspection and the minimized L3 record.
- **Editing canonical `review-seat-guard.sh`, `hooks.json`, the transcript classifier, #14399, PR #14407, or production infrastructure** → excluded scope.

### Repository Research

- `plugins/soleur/opencode/plugin.ts`: `BASH_GUARDS` (currently two entries), `guardEnvelope`, `decideBash`, `decidePermission`, `PermissionEvaluateEvent`, `ToolBeforeEvent`, `createSetup`, and `defaultAdapterFreshness` are the identity, dispatch, and recovery chokepoints.
- `plugins/soleur/scripts/sync-opencode-adapter.ts`: `configFragmentValues` (lines 175–180), `configFragment` (182–183), `walkAgents` (95–115), and `expectedOpenCodeAdapter` (382–395) require explicit canonical-input root threading while emitted paths remain tokenized.
- `plugins/soleur/scripts/install-opencode-adapter.ts`: `mergeFragment` (233–243) and `expectedInstalled` (257–286) currently handle only public config keys and skip the generated runtime document; freshness must gain semantic source-document validation without copying private members into operator config.
- `plugins/soleur/skills/review/scripts/seat-guard-preflight.sh`: current kill-switch, registration, script-presence, root-freshness, and ACTIVE verdict paths are at lines 75–77 and 143–177.
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` and `review/SKILL.md`: current liveness and spawn instructions require the strict matrix and must not route OpenCode through the excluded transcript classifier.
- `plugins/soleur/skills/review/references/seat-brief-base.md` and its test: current namespace-based `guard-scope` wording must become harness-specific exact-map behavior.
- `.claude/hooks/opencode-dispositions.tsv`: rows 32–34 require post-proof `downgraded` treatment with measured call sites; row 33 remains capture-only `bind`.
- `plugins/soleur/.claude-plugin/agents.manifest.json` and `plugins/soleur/lib/agent-registry.ts`: independent path/ID tuples and manifest freshness inputs; generated artifacts alone are not sufficient authority.
- Official OpenCode v2.6.4 source confirms top-level `execute.before` can reject with `Tool.Error`, nested tools retain independent permission hooks, and `opencode session export` exposes settled tool state including optional `executed` and structured error type/message.

### Institutional Learnings

- `knowledge-base/project/learnings/2026-12-09-a-terraform-only-stub-let-a-review-seat-reach-prd-doppler.md`: runtime proof is required; a registered or inspected file is not enforcement.
- `knowledge-base/project/learnings/2026-12-14-guard-exists-twice-chokepoint-duplication.md`: expected authority sets must be independent of the system under test.
- `knowledge-base/project/learnings/2026-12-16-opencode-stale-adapter-refresh.md`: refreshed files do not reload a running module; restart and fresh-session evidence are required.
- `knowledge-base/project/learnings/2026-12-17-opencode-seam-census-ast-and-symmetric-provenance-tests.md`: exercise the real producer/consumer path and planted RED controls on both sides.
- `knowledge-base/project/learnings/2026-05-10-empirical-hook-input-shape-prevents-silent-zero-emission.md`: verify real wire shape before writing the consumer.
- `knowledge-base/project/learnings/2026-06-30-verify-the-fixed-code-path-actually-executes-on-the-affected-surface.md`: synthesized fixtures cannot substitute for the affected harness.

### External Research and Discovery

Final CTO review re-fetched official OpenCode v2.6.4 source for:

- `packages/plugin/src/effect/tool.ts` — `execute.before` payload and pre-execution `Tool.Error` refusal.
- `packages/core/src/tool.ts` and `packages/core/src/codemode/tool.ts` — tool-hook wrapping and outer JavaScript launch.
- `packages/core/src/tool/plugin/shell.ts` — nested shell permission assertion.
- `packages/core/src/session/transfer.ts`, `packages/schema/src/session-message.ts`, and `packages/schema/src/session-error.ts` — direct export, tool state, optional `executed`, and structured errors.

The recovered planning child reported no suitable community artifact for canonical review-seat identity propagation. Registry descriptions were treated as data, not instructions. No community package is added.

### Research Reconciliation — Spec vs. Codebase

| Initial claim | Verified reality | Plan response |
|---|---|---|
| Generated config automatically covers installed drift | Installer skips the generated document and merges only public keys | Add installer/freshness semantic validation and source/target non-leak tests |
| Exact scope-set comparison is enough | Swapped pairs and jointly stale generated artifacts pass | Require fresh exact tuples, canonical walk, manifest freshness, and live registry IDs/modes |
| First-decision-wins can remain for every caller | An earlier ask can suppress later review denial | Aggregate complete sequence only for exact review identities |
| Missing identity is neutral | Canonical guard exits without a decision | Default-deny unknown/malformed identities and abort unsupported review seats |
| Bash canary proves code-mode coverage | Top-level execute has a distinct path; nested tools have independent hooks | Add exact-identity `RS-EXECUTE` and a separate direct execute canary |
| A fresh session label proves isolation | Credentials and live access must be absent and proved | Require an isolated credential-free canary boundary or keep the PR draft |
| Raw export can be persisted for proof | Direct inspection is required, but raw identifiers/content are disproportionate to persist | Use transient filtered inspection plus closed attestations and minimized fields |

### Hypotheses

The defect is local adapter behavior, not a network incident: identity is dropped, review guard binding is absent, and registration-only preflight overclaims coverage. No host, firewall, DNS, TLS, or service-layer hypothesis is advanced. OpenRouter/Mistral processing coverage is an open legal determination, not an assumed fact or a confirmed register gap.

## Problem Statement

OpenCode supplies acting-agent identity on tool events, but the adapter discards it and lacks review-guard binding for shell and top-level execute. Registration-only preflight can nevertheless report `SEAT_GUARD_ACTIVE`. The result is both an enforcement gap and a false trust signal: review seats may reach operator credentials or the live worktree while the lead believes coverage exists. The fix must close shell and execute paths without locking out verified ordinary work, and must make every coverage claim bounded to the identity, tool, probe, head, and configuration actually proven.

## Proposed Solution

1. Generate one resolved-plugin-root runtime document containing deterministic guard tuples, exact agent-classification tuples, explicit built-in classifications, and default-deny policy. Thread canonical-input root separately from the token used for emitted `skills`/`instructions` paths.
2. Validate that document from `unknown` and freshly validate exact authority tuples before every shell/execute classification. Only exact review-subset matches receive canonical `agent_type`; verified main/known non-review identities retain existing guards; all unclassified identities default-deny.
3. For exact review identities, evaluate the complete shell guard sequence with `deny > ask > allow`. Bind top-level `execute.before` separately and throw the host’s structured `Tool.Error` carrying `RS-EXECUTE` before execution. Do not send JavaScript through Bash guards and do not relax nested tools’ independent hooks or an arriving deny.
4. Keep private runtime members in the resolved plugin-root document. Installer and freshness checks prove presence, semantic validity, drift, token safety, and non-leakage into operator target config; recovery is regenerate → reinstall → restart → canaries.
5. Add a hermetic enhanced preflight arm with distinct `coverage=opencode-runtime` ACTIVE evidence and a strict preflight→canary→panel matrix. Cut the inferred probe wrapper.
6. Add a direct-export evidence helper that streams raw export only through an inline deny-by-default allowlist filter. Require transient lead/reviewer inspection and persist only the minimized L3 attestation record.
7. Update generated instructions, ledger, seat briefs, review references, and ADR-339 only to the extent proven. Post-proof ledger rows 32 and 34 are `downgraded`, not unconditional `bind`; all unrelated residuals remain.

## Technical Approach

### Architecture

- **One authority, two roots.** `expectedOpenCodeAdapter(root)` reads canonical hooks/agents from `root`; emitted `skills` and `instructions` continue using `__SOLEUR_PLUGIN_ROOT__`. A fixture with different canonical and output roots proves there is no wrong-root read or machine-path leak.
- **Exact classification, not name inference.** Generated tuples cover every canonical agent, the exact review subset, and reviewed built-ins: `build`/`plan` (main), `general`/`explore` (non-review subagents), and `compaction`/`title`/`summary` (hidden internal non-review). Registry presence alone never classifies a custom ID. A custom ID requires a canonical definition or a reviewed, versioned adapter classification entry followed by regenerate → reinstall → restart → canary.
- **Fresh validation at the call boundary.** An injectable authority/registry reader returns bounded output within a timeout. Missing, extra, swapped, stale, unreadable, or malformed tuples produce `GUARD_RUN_FAILURE` before identity is trusted. Extra live custom agents do not invalidate the installation; they remain unclassified and are denied when they call. Actual per-call cost is measured and disclosed.
- **Review-only aggregation.** Exact review-class shell calls run every generated guard and aggregate `deny > ask > allow`, using canonical order to report ties. Verified main/known non-review calls retain first-decision-wins. Arriving deny is never relaxed.
- **Separate execute decision.** Top-level `execute` uses `ctx.tool.hook("execute.before")` and the same fresh classification authority. Exact review-subset calls throw the host-provided structured `Tool.Error` carrying `RS-EXECUTE`; unknown/malformed identities and invalid/stale configuration throw `GUARD_RUN_FAILURE`. Existing Bash `execute.before` capture remains capture-only. The constructor comes only from OpenCode’s host-provided `@opencode/plugin/effect` export, verified in official v2.6.4 and v2.6.6 source and by an isolated import/constructor probe (`HOST_TOOL_ERROR_TYPE=function`, `HOST_TOOL_ERROR_NAME=Tool.Error`, `HOST_TOOL_ERROR_MESSAGE=RS-EXECUTE`, `HOST_TOOL_ERROR_INSTANCE=true`). No generic `Error` substitute and no `@opencode/schema/tool` import is permitted.
- **Node-only authority reading.** Do not import `sync-opencode-adapter.ts` or `lib/agent-registry.ts` into the runtime plugin; their YAML/Bun dependency graph violates the plugin’s Node-only contract. Fresh canonical walking and JSON validation use local helpers in `plugin.ts` with Node built-ins only. YAML remains generator-only.
- **Independent vendored authority.** Checkout installs validate against the canonical checkout. Vendored installs require an independently supplied `--authority-root` or `--expected-authority-digest`; a vendored copy cannot prove its own freshness. Missing independent authority produces `SEAT_GUARD_INACTIVE reason=authority-unverified`, even when file-presence checks pass. Recovery requires reinstall from a trusted canonical source, then restart and both canaries. Independently written expected digests and jointly stale canonical/installed fixtures are mandatory.
- **Strict evidence integration.** Extend the existing `run-health-emit.sh` with a strict minimized-evidence mode that validates the closed L3 schema and returns non-zero on validation or write failure; default best-effort behavior remains unchanged. No new persistent store is created. Document the mode in `run-health-schema.md` and cover valid, unknown-field, raw-identifier, malformed, and write-failure fixtures in `run-health-emit.test.sh`.
- **Supported surface required.** Enhanced ACTIVE and panel proceeding require a proven supported `execute.before` surface and strict live-registry parsing. An absent or rejected tool hook, duplicate ID, or malformed registry entry is unsupported and aborts; announce-and-continue is not execute evidence.
- **Compatible exported calls.** Identity is added through a trailing optional parameter or options object, never inserted before existing `runner`/`pluginRoot` positional parameters. Every `BASH_GUARDS` consumer is migrated if the hardcoded export is removed.
- **Hermetic preflight selection.** `CLAUDECODE` takes precedence; otherwise nonempty `OPENCODE` selects OpenCode, with exactly `OPENCODE=1` supported and other nonempty values INACTIVE. Legacy runs only with `OPENCODE` unset. Enhanced ACTIVE carries `coverage=opencode-runtime`; legacy ACTIVE is never enhanced proof. Existing `--loaded-root`, one-verdict-line, exit-code, and kill-switch verdict contracts remain, but DISABLED never proceeds to an OpenCode panel.
- **Conditional one-PR bootstrap.** Enhanced preflight and both canaries may run on the exact branch head only inside a dedicated fresh isolated session with no lead credentials, production credentials, live-repository write access, production access, or unapproved network access. Isolation and exact head/config/registry digests are proved before execution. If that boundary cannot be proved, the existing origin/main-only rule controls and the PR stays draft; no silent split or worktree-with-lead-credentials path is allowed.
- **Direct evidence with minimization.** Raw `opencode session export` exists only as input to an inline fail-closed allowlist filter. The lead or designated trusted reviewer transiently inspects the allowlisted view and attests to direct inspection, fresh session/call correlation, and authority-digest verification. Persistent evidence contains only the L3 fields below.

### Implementation Phases

#### Phase 1: RED fixtures and mutation controls

1. Extend generator and installer fixtures for separate canonical/output roots, deterministic guard and classification tuples, token safety, checkout and vendored installs, source/target non-leakage, and stale/missing/malformed runtime documents.
2. Extend `opencode-plugin.test.ts` with synthesized wire events for `build`, `plan`, `general`, `explore`, hidden internal IDs, one canonical non-review agent, every review mapping, git-history-analyzer, unknown/missing/non-string/malformed identities, both workdir branches, and invalid/stale/swapped/extra authority tuples.
3. Prove review shell `RS-PREFIX`, top-level execute `RS-EXECUTE` with the actual structured `Tool.Error`, complete-sequence earlier-ask/later-deny aggregation, arriving-deny preservation, and verified main/non-review must-PASS behavior. Use command-string-only fixtures for named credential/network clients and live-repository writes; never execute those clients or writes.
4. Add a correctly prefixed review read using the suite’s independent prefix literal. Prove that removing `agent_type`, the execute hook, a mapping, or complete aggregation turns the relevant fixture RED.
5. Extend preflight fixtures for `CLAUDECODE` precedence, unset/`1`/other `OPENCODE` values, ambient-marker suite runs, legacy ACTIVE, enhanced ACTIVE, INACTIVE, DISABLED, `reference=none`, stale adapter/reference/config/registry, missing/extra/swapped tuples, wrong modes, and missing scripts. Legacy rows invoke with `env -u OPENCODE`; synthesized OpenCode rows use explicit constructed environments.
6. Add direct-export fixtures for well-formed shell/execute exports, malformed input, unknown fields, digest/correlation mismatch, missing `executed:false`, filter failure, and attempted raw persistence. Prove the filter denies by default, never prints/saves raw export, generates an independent CSPRNG evidence ID, and emits only closed attestations and minimized fields.
7. Every new clause has an executed clean control and a mutation showing that the named clause caused failure. Independent expected tuples are written in tests, not imported from the generator under test.

#### Phase 2: Generated configuration and adapter enforcement

1. Update `sync-opencode-adapter.ts` to emit deterministic `bashGuards`, exact agent-classification tuples, built-in classifications, and default-deny policy in resolved-root `opencode/opencode.json`. Regenerate through the canonical generator; do not hand-edit generated output.
2. Update `plugin.ts` to validate runtime JSON from `unknown`, freshly validate authority tuples through an injectable bounded reader, classify exact identities, and add review `agent_type` only to the exact subset.
3. Forward identity through trailing optional/options parameters in `decidePermission`, `decideBash`, `guardEnvelope`, and both `createSetup` workdir outcomes. Migrate every hardcoded `BASH_GUARDS` consumer and registration-triangle assertion.
4. Implement review-only complete-sequence aggregation and the separate top-level execute denial with the verified host `Tool.Error` constructor. Preserve non-review behavior, nested hooks, capture-only Bash workdir publication, and arriving deny.
5. Keep module imports limited to existing runtime conventions, Node built-ins, and the single host-provided `import { Tool } from "@opencode/plugin/effect"` constructor seam. Do not import `@opencode/schema/tool`, the generator, or `lib/agent-registry.ts`. Add no other package, import alias, runtime dependency, new `any`, or unexplained cast. Amend the import-shape test to name this one host-provided exception explicitly rather than weakening it into a generic `@opencode` allowance.

#### Phase 3: Installer, preflight, and review flow

1. Update `install-opencode-adapter.ts` and freshness checks to prove the resolved-root runtime document’s presence, bytes, semantic validity, and drift in checkout and vendored installs while keeping private members out of operator target config. Checkout validation uses the canonical checkout; vendored validation requires an independently supplied `--authority-root` or `--expected-authority-digest`, and missing independent authority is `authority-unverified`, never self-attested freshness. Recovery is reinstall from a trusted canonical source → restart → enhanced preflight and both canaries.
2. Extend `seat-guard-preflight.sh` with the hermetic OpenCode arm. Require exact pairwise authority tuples, canonical guard order, nonempty scripts, default-deny policy, expected live registry IDs/modes, a proven supported `execute.before` surface, and distinct `coverage=opencode-runtime` ACTIVE. Use a strict registry parser that rejects duplicate IDs and malformed entries rather than skipping them. Emit distinct INACTIVE reasons for unreadable config, missing binding, order drift, missing/extra/swapped/stale tuples, wrong registry modes, unsupported tool surface, and malformed inputs.
3. Invoke preflight directly from a trusted reference with explicit environment and `--loaded-root`; do not create `seat-guard-opencode-probe.sh`. Synthesized discoverability uses `env -u CLAUDECODE -u SOLEUR_DISABLE_REVIEW_SEAT_GUARD OPENCODE=1 bash <trusted-preflight> --loaded-root <synthesized-root>` and asserts the verdict token, not a machine-specific whole line. Panel invocation never scrubs an operator’s DISABLED setting.
4. Update `review/SKILL.md`, `risk-tier-and-fix-rounds.md`, `seat-brief-base.md`, and `seat-brief-base.test.sh` for the strict matrix: trusted enhanced ACTIVE plus fresh direct shell and execute evidence before every batch; abort legacy, INACTIVE, DISABLED, stale, missing/unreadable/printed/reply/classifier/static/earlier-head evidence, and unsupported review seats. Do not modify or route through the transcript-classifier adapter.
5. Add `seat-guard-live-evidence.sh` and its test for direct-export filtering, transient-inspection attestations, independent random evidence IDs, minimized persistence, and fail-closed error handling. Integrate through a new strict minimized-evidence mode in the existing `run-health-emit.sh`, documented in `run-health-schema.md`, with non-zero validation/write failures and no new persistent store. This helper implements T12/L3; it is not a transcript classifier and makes no independent coverage inference.

#### Phase 4: Generated instructions, ledger, and architecture record

1. Update the instructions template and regenerate `plugins/soleur/opencode/INSTRUCTIONS.md`. Document exact classifications, default-deny, shell and execute behavior, guard aggregation, configuration-failure recovery, strict panel evidence, and stale-install restart limits. Replace the old two-guard and “only when a guard script cannot be spawned” clauses; add drift assertions that stale clauses are absent and that top-level execute versus nested-shell behavior is accurate.
2. Preserve ledger rows 32 and 34 as `absent-with-reason` until implementation and direct proof exist. Post-proof, record row 32 as `downgraded` with `ctx.permission.hook("evaluate")`/Bash and row 34 as `downgraded` with `ctx.tool.hook("execute.before")`/execute. Keep row 33 as distinct capture-only `bind`. Reasons name exact-map narrowing, default-deny, unchanged verified non-review behavior, independent nested hooks, and every surviving residual.
3. Reengineer the registration triangle as `hooks.json` ↔ generated runtime `bashGuards` ↔ ledger. Require measured call sites and runtime evidence for `bind`/`downgraded`, binding `-` for arbitrated absence, and no dependence on `BASH_GUARDS` symbols or indices. Select row 33 by Bash capture-only behavior and row 34 by execute decision behavior.
4. Amend ADR-339 additively and conditionally on merge plus proof. Update only OpenCode-specific classification, default-deny, shell/execute, preflight, and evidence statements. Preserve hosted-session disablement and every unrelated residual verbatim, including credential stores, launchers/clients, parser/timeout limits, repository-config programs, persisted tokens, production writers, stale roots, and upstream drift. Do not create a new ADR or C4 relationship and do not claim delivered coverage before proof.

#### Phase 5: Verification, live evidence, and compliance determination

1. Execute RED → GREEN → mutation evidence for every new clause, then the targeted Bun/shell suites, canonical guard and registration-triangle suites, generator `--check`, checkout/vendored installer tests, affected-path selection, repo-global guard-vacuity and KB-consumer checks, `sync-grok-agent-compat.ts --check`, shellcheck, markdownlint, and CI’s required `test` check on the pushed head.
2. In fresh local sessions, prove ordinary `build` and `plan` shell reads and harmless execute calls; `general`/`explore` and one canonical non-review agent used by panels; hidden-internal smoke coverage; review shell/execute denials; unknown-custom shell/execute denials; and a correctly prefixed review read. Record actual event identities and outcomes, not registry listings alone.
3. In an isolated synthesized target, inject stale/missing config, observe visible `GUARD_RUN_FAILURE`/INACTIVE, run generator and installer checks, regenerate/reinstall in the temporary target, restart a fresh session, and rerun enhanced preflight, both denied canaries, and every main/non-review must-PASS row. Record before/after verdicts, integer exit codes, and head/config/authority digests.
4. On the exact final head, run enhanced preflight and fresh shell and execute canaries in the proven isolated session before any panel and after every adapter/config/guard change. Use direct `opencode session export` under the L3 filter and transient-inspection contract. Missing, stale, unreadable, malformed, printed, reply-only, classifier-only, static-only, earlier-head, INACTIVE, DISABLED, or unsupported-seat evidence leaves the panel and PR draft.
5. Before merge, complete the L2 Article 30/control-coverage and retention determination for the actual consultation and each canary/review workflow: provider legal entity and role, account/credential owner, purpose determination, infrastructure/region/subprocessors, data categories, recipients, retention/deletion/training/access/security terms, Article 28(3) and Chapter V mechanisms, existing Processing Activity/vendor/public-disclosure coverage, and every existing run-health/shared-root/prompt/event-log store. The current metadata names OpenRouter/Mistral, but no OpenRouter/Mistral entries were found in `knowledge-base/legal` or `docs/legal`; that is an open question, not proof of a gap or of coverage.
6. If that determination confirms unregistered processing, file a separate tracked issue and keep merge blocked until the operator authorizes the appropriate Article 30/vendor/compliance-posture amendment and any required public-document, mirror, and legal-SHA updates. No register or compliance-posture write is made without separate operator authorization.

### Files to Edit

- `plugins/soleur/opencode/plugin.ts` — fresh classification, shell aggregation, execute denial, identity forwarding, and recovery.
- `plugins/soleur/test/opencode-plugin.test.ts` — wire, precedence, identity, execute, failure, recovery, and registration-triangle fixtures.
- `plugins/soleur/scripts/sync-opencode-adapter.ts` — rooted deterministic runtime generation and instructions template.
- `plugins/soleur/opencode/opencode.json` — regenerated runtime document.
- `plugins/soleur/scripts/install-opencode-adapter.ts` — source-document freshness, semantic validation, and non-leakage.
- `plugins/soleur/test/opencode-adapter-drift.test.ts` — rooted generation and drift fixtures.
- `plugins/soleur/test/opencode-adapter-install.test.ts` — checkout/vendored install, independent-authority, and recovery fixtures.
- `plugins/soleur/scripts/run-health-emit.sh` — strict minimized-evidence validation and non-zero failure mode while preserving default behavior.
- `plugins/soleur/scripts/run-health-emit.test.sh` — strict schema, raw-identifier, malformed-input, and write-failure fixtures.
- `plugins/soleur/skills/one-shot/references/run-health-schema.md` — strict minimized-evidence mode and closed L3 schema documentation.
- `scripts/guard-vacuity-floor.test.sh` — `PROMOTED_FILES` and deferred-ledger registration for the new floor-bearing live-evidence suite.
- `plugins/soleur/skills/review/scripts/seat-guard-preflight.sh` — hermetic enhanced authority and registry checks.
- `plugins/soleur/skills/review/test/seat-guard-preflight.test.sh` — healthy/adverse/hermetic preflight matrix.
- `plugins/soleur/skills/review/SKILL.md` — strict panel gate and trusted bootstrap.
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` — preflight/canary/panel matrix.
- `plugins/soleur/skills/review/references/seat-brief-base.md` — harness-specific exact-map `guard-scope`.
- `plugins/soleur/skills/review/test/seat-brief-base.test.sh` — brief-contract fixtures.
- `.claude/hooks/opencode-dispositions.tsv` — post-proof `downgraded` rows and measured evidence.
- `plugins/soleur/opencode/INSTRUCTIONS.md` — regenerated operator-facing behavior and limits.
- `knowledge-base/engineering/architecture/decisions/ADR-339-report-only-review-seats-run-under-a-required-credential-strip-prefix.md` — conditional OpenCode addendum with residuals preserved.
- `knowledge-base/project/specs/feat-one-shot-14415/decision-challenges.md` — rulings, operator authorizations, and remaining sign-offs.
- `knowledge-base/project/specs/feat-one-shot-14415/session-state.md` — rebase, pre-flight, and implementation evidence status.
- `knowledge-base/project/specs/feat-one-shot-14415/todo.md` — file-backed RED/GREEN execution list for this harness.

### Files to Create

- `plugins/soleur/skills/review/scripts/seat-guard-live-evidence.sh` — direct-export allowlist filter and minimized attestation writer required by T12/L3; no classification or independent coverage inference.
- `plugins/soleur/skills/review/test/seat-guard-live-evidence.test.sh` — synthesized export, filter-failure, redaction, and persistence fixtures.

### Alternative Approaches Considered

| Approach | Decision | Reason |
|---|---|---|
| Append review guard without identity forwarding | Reject | Canonical guard remains out of scope |
| Generic path conversion or allow-all-unmapped | Reject | Unsafe scope inheritance or unprotected callers |
| Global complete-sequence aggregation | Reject | Changes verified non-review prompting without authorization |
| Setup-only or set-only authority validation | Reject | Stale and swapped authority can pass |
| Private members in operator target config | Reject | Source/target confusion and unverified host-schema tolerance |
| Keep inferred probe wrapper | Reject | Direct trusted invocation already exists; final CTO T11 cuts it |
| Execute worktree review code with lead credentials | Reject | Forbidden trust boundary; use proven isolation or stay draft |
| Reply/classifier/general-log/sanitized-only evidence | Reject | Does not prove the exact direct call on the loaded head |
| Persist raw export or raw correlation IDs | Reject | Direct transient inspection plus minimized attestation satisfies proof with less retention exposure |
| Change canonical guard, `hooks.json`, or transcript classifier | Reject | Explicitly excluded scope |

### NFR Assessment

- **NFR-011 Automated Functional Testability:** wire-level identity fixtures, execute-specific structured-error fixtures, fresh authority-tuple mutants, direct-export filter fixtures, and live shell/execute canaries.
- **NFR-001/033 Logging:** existing verdict lines, structured tool errors, and minimized run-health attestations; no new log format or centralized sink.
- **NFR-002/003/004 Monitoring:** preflight and canary evidence are per-review-batch workflow signals; no new host or fleet monitor.
- **NFR-045 Compatibility:** existing `--loaded-root`, legacy non-OpenCode behavior, non-review first-decision-wins, arriving-deny protection, nested-tool hooks, and exported positional call compatibility remain. OpenCode DISABLED remains a verdict but is non-proceeding under T10.
- **TypeScript/Node:** `unknown` at wire boundaries, no new `any` or unexplained casts, trailing optional/options parameters, existing ESM/project conventions, Node built-ins only, and no new runtime dependency.
- **Availability:** fresh per-call validation cost is measured and disclosed; verified main/non-review must-PASS rows and the isolated recovery drill are required, not documentation-only assurances.
- **Confidentiality:** exact identity propagation and prefix/execute denials strengthen only the proven controls. They are not a sandbox, authentication boundary, or guarantee that credentials, files, network destinations, arbitrary JavaScript, or every code-execution shape are inaccessible.

## User-Brand Impact

- **If this lands broken, the user experiences:** a false enhanced-active verdict or review record while a canary prints, repeated aborted reviews, or a panel that believes protection exists when the loaded adapter, identity map, or guard binding does not provide it.
- **If this leaks, the user's data / workflow / money is exposed via:** a review seat’s shell or execute path reading operator GitHub, Doppler, SSH, or git credentials, or writing the operator’s live worktree.
- **Brand-survival threshold:** `single-user incident`.
- **Availability impact:** invalid authority data or an unclassified identity can deny shell/execute for main-session and custom-agent workflows. B3 explicitly accepts default-deny for unknown identities; verified main/non-review must-PASS rows and exercised recovery are required to bound that trade-off.

Concrete artifact and exposure pairs for the user-impact review:

- **Artifact:** `GH_TOKEN`, `DOPPLER_TOKEN`, `SSH_AUTH_SOCK`, and the host git credential helper. **Vector:** an exact or malformed review identity reaches a shell/execute path without the intended denial. **Coverage:** exact classification, default-deny, complete shell aggregation, `RS-EXECUTE`, and direct shell/execute canaries.
- **Artifact:** the operator’s live worktree and shared git configuration. **Vector:** a review seat runs a writing shell or code-execution verb because identity or guard binding is absent. **Coverage:** generated binding, `RS-WRITE` command-string fixtures, execute denial, and no-execution evidence.
- **Artifact:** the enhanced preflight verdict and review run-health record. **Vector:** legacy registration-only or stale authority evidence marks coverage active and starts an unprotected panel. **Coverage:** fresh pairwise validation, strict matrix, direct filtered export, and closed correlation attestations.
- **Artifact:** the operator’s OpenCode main-session and custom-agent workflows. **Vector:** missing/malformed authority data can deny every caller, while an unclassified ID denies only that identity’s shell/execute calls and can lock that workflow out. **Coverage:** verified built-in classifications, must-PASS behavior rows, visible failure, and the isolated regenerate/reinstall/restart/canary recovery drill.
- **Artifact:** direct-export and run-health evidence. **Vector:** raw session/call IDs, cwd, prompts, credentials, or unrelated transcript content are persisted for convenience. **Coverage:** fail-closed allowlist filtering, transient inspection, independent random evidence ID, minimized fields, and the L2 retention determination.

CPO implementation sign-off was recorded on 2026-12-20 under the revised controls; it is not merge approval, live-canary authorization outside proven isolation, or authorization for legal-register writes. B2 and B3 are separate operator authorizations, not implementation evidence.

## Observability

```yaml
liveness_signal:
  what: "enhanced preflight plus direct shell and execute canary evidence for each review batch"
  cadence: "before every full panel, fix round, verification pass, and after every relevant adapter/config/guard change"
  alert_target: "operator transcript and minimized review run-health attestation"
  configured_in: "plugins/soleur/skills/review/scripts/seat-guard-preflight.sh and plugins/soleur/skills/review/scripts/seat-guard-live-evidence.sh"

error_reporting:
  destination: "closed preflight verdicts, structured permission/tool errors, GUARD_RUN_FAILURE, and minimized run-health attestations"
  fail_loud: "INACTIVE/DISABLED/legacy/stale/missing/printed evidence aborts the panel; filter or digest failure aborts the arm; no raw fallback"

failure_modes:
  - mode: "runtime authority is missing, stale, swapped, or malformed"
    detection: "fresh tuple validation and enhanced preflight reject before identity is trusted"
    alert_route: "GUARD_RUN_FAILURE and distinct SEAT_GUARD_INACTIVE reason"
  - mode: "identity is unclassified or a custom agent appears"
    detection: "default-deny at call time; extra live custom IDs remain unclassified rather than invalidating the installation"
    alert_route: "closed denial and custom-agent registration/recovery instructions"
  - mode: "installed adapter or reference is stale"
    detection: "head/config/registry digest mismatch or refreshed-but-not-restarted control"
    alert_route: "panel abort and regenerate/reinstall/restart/canary recovery"
  - mode: "direct export is malformed, over-broad, or mismatched"
    detection: "deny-by-default filter, unknown-field rejection, and correlation/digest checks"
    alert_route: "arm and panel abort; no raw printing or fallback evidence"

logs:
  where: "transient allowlisted direct-export inspection and minimized run-health evidence only"
  retention: "subject to the L2 determination for every existing run-health, shared-root, prompt-snapshot, and optional event-log store; no raw export persistence"

discoverability_test:
  command: "env -u CLAUDECODE -u SOLEUR_DISABLE_REVIEW_SEAT_GUARD OPENCODE=1 bash <trusted-preflight> --loaded-root <synthesized-root>"
  expected_output: "SEAT_GUARD_ACTIVE coverage=opencode-runtime (verdict token and closed reason, not a machine-specific whole line)"
```

## GDPR / Compliance Gate

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

The canonical gate was invoked on 2026-12-20 with `GH_TOKEN` and `GITHUB_TOKEN` empty to prevent credential use and cron `gh` calls. Output: `gdpr-gate: path scan complete — 15 examined, 0 matched`. No staleness banner fired.

| Check | Result | Evidence and disposition |
|---|---|---|
| GDPR-Art-6 lawful basis | Important — scoped determination required | No schema column is added, but schema absence does not settle identity/evidence processing. Apply the Article 30 purpose/credential/infrastructure test to the actual consultation and canary/review configurations; do not infer PA-31, PA-33, or PA-34 coverage without checking their implementing scope. |
| GDPR-Art-5e retention | Important — data-flow and retention determination required | Enumerate generated configuration, identity classification, direct export, canary evidence, run-health records, prompt snapshots, shared-root copies, and optional event logs; state minimization, access, retention, and deletion for every persisted field. |
| GDPR-Art-17 erasure | No finding on current design; re-open on persistent-store change | No user foreign key, deletion flow, or erasure contract changes. Any new persistent evidence store or changed deletion behavior requires separate assessment. |
| GDPR-Art-17-caller | No finding | No `ON DELETE RESTRICT` user FK or associated anonymise RPC is added. |
| GDPR-Chapter-V cross-border | Open determination | The delivered runtime adds no vendor credential or SDK. `OPENCODE=1` is a local selector, not a vendor credential. Actual provider/recipient/region/terms and research-request metadata must be established before claiming no transfer. |
| GDPR-Art-9 special category | No Critical finding on present evidence | No Article 9 column name or intentional special-category collection is proposed; fixtures and canary literals are synthesized. Incidental live-session content remains subject to existing policy. |
| Art. 32 confidentiality | Targeted amendments and proof required | Exact identity propagation and shell/execute denials strengthen only mapped controls. Preserve every ADR-339 residual and do not claim a sandbox or universal credential inaccessibility. |

**Current legal state:** independent CLO wording consultation is complete with targeted amendments required; L1 and L2 remain merge-blocking. L3 is resolved only with its binding direct-inspection, filtering, digest, attestation, and minimization conditions. The separate legal-compliance-auditor findings are being applied. No compliance-posture or register write has been made or authorized.

**OpenRouter/Mistral determination:** session metadata identifies provider `openrouter` and model `mistralai/mistral-5-flash`; read-only greps found no OpenRouter/Mistral entries in `knowledge-base/legal` or `docs/legal`. Before merge, establish the actual provider entity/role, account and credential owner, purpose, infrastructure/region/subprocessors, data categories, terms, recipients, retention/deletion/training/access/security behavior, Article 28(3) and Chapter V mechanisms, and existing Processing Activity/vendor/public-disclosure coverage. Confirmed unregistered processing requires a separate tracked issue and operator-authorized amendment before merge; adequate existing coverage or no personal-data processing must instead be recorded with implementing evidence.

## Open Code-Review Overlap

Post-planning re-probe completed on 2026-12-20:

- #14415 remains OPEN with no linked or body-referencing PR and no `origin/main` commit mentioning it. PR #14418 is this branch’s own draft on `feat-one-shot-14415`, not a foreign collision.
- Excluded #14399 and PR #14407 remain separate duration-bound work and are untouched. Contextual #13331 is CLOSED by merged PR #13391; its other body-probe hits have no planned implementation overlap. PR #13391 touches some shared documents but contains no OpenCode adapter, generator, installer, enhanced preflight, or execute implementation. MEMBER-authored #14415 explicitly confirms the residual new scope, so the historical overlap is cleared.
- Exact planned-file probes found open PRs #8626 and #14395 (`review/SKILL.md`) and #14248/#14284/#14350 (`risk-tier-and-fix-rounds.md`). Their scopes are encryption posture, CI required-job restructuring, Sentry datasets, R2 migration, and credential-broker probing—not this adapter fix. Post-rebase canonical overlap preflight again returned exit `13`: continue with notice and do not touch their changes.
- Sibling-worktree inspection found only this feature worktree. Capacity reported contention with `measured_runs=0` and no matching sibling. Duplicate-issue searches found only #14415 and previously classified unrelated #13689. Issue-only `gh pr view` lookups returned the expected not-a-PR response for #14415, #14399, and #13331; issue lookups confirmed their types, so no transport gap is hidden.
- Seam-survey additions were re-probed. `run-health-schema.md` overlaps unrelated Sentry PR #14248; `scripts/guard-vacuity-floor.test.sh` overlaps unrelated Cursor-capture PR #9745; the plan and session state overlap only this branch’s own PR #14418. Updated overlap preflight returned exit `13` with `prs=8626,9745,14248,14284,14350,14395`: continue with notice and do not touch their changes.

Disposition: **continue with notice**. Re-probe before merge; no blocking collision is recorded.

## Guard Contract

### Guard 1 — Exact-identity shell and execute enforcement

**Property.** Every exact review-subset shell call evaluates the complete generated guard sequence with `deny > ask > allow`; every exact review-subset top-level execute call receives pre-execution `Tool.Error` `RS-EXECUTE`. Verified main/known non-review behavior remains unchanged, and unclassified identities default-deny.

**Assembly.** OpenCode `event.agent` flows through `createSetup` → fresh authority-tuple validation → exact classification → `guardEnvelope`/complete shell aggregation or `execute.before` `RS-EXECUTE`. Generated runtime config, canonical agent walk, independent manifest, `hooks.json`, built-in classifications, and live registry must agree pairwise before identity is trusted.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete one review mapping | RED: exact-scope fixture and enhanced preflight fail; affected review call default-denies |
| 2 | Keep map but remove `agent_type` | RED: shell canary is not denied as the mapped review identity |
| 3 | Remove execute hook or downgrade `Tool.Error` to generic error | RED: execute fixture lacks structured `RS-EXECUTE` pre-execution refusal |
| 4 | Stop after an earlier ask | RED: later RS-* deny is not evaluated and aggregation fixture fails |
| 5 | Swap two path→canonical tuples or jointly stale manifest/config | RED: pairwise authority validation fails before classification |
| 6 | Drop identity forwarding in one workdir branch | RED: that branch’s shell/execute fixture fails while the other stays green |
| 7 | Allow an unknown custom ID by registry presence alone | RED: unknown shell/execute default-deny fixture fails |

**Anchor.** Expected tuples come independently from canonical agent definitions, the independent manifest, `hooks.json`, reviewed built-in classifications, and fake live-registry output. Direct shell/execute export evidence is outside the commit and tied to exact head/config/registry digests.

### Guard 2 — Truthful enhanced preflight and panel gate

**Property.** `SEAT_GUARD_ACTIVE coverage=opencode-runtime` is emitted only when fresh exact authority tuples, canonical order, scripts, default-deny policy, and expected live registry IDs/modes all hold. Every panel additionally requires fresh direct shell `RS-PREFIX` and execute `RS-EXECUTE` evidence on the same head/config/registry digests.

**Assembly.** Hermetic selector → trusted enhanced preflight → isolated direct shell canary → isolated direct execute canary → filtered direct-export inspection → minimized attested evidence → panel. Legacy ACTIVE, `reference=none`, INACTIVE, DISABLED, stale state, missing/unreadable/printed/reply/classifier/static/earlier-head evidence, and unsupported seats abort.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Leave legacy registration-only ACTIVE | RED: not accepted as enhanced proof |
| 2 | Delete one authority tuple after a compliant first tuple | RED: enumeration does not stop early; distinct INACTIVE reason |
| 3 | Add an extra generated mapping or wrong live mode | RED: extra/wrong-tuple rejection; an extra live custom ID remains unclassified and default-denies on call |
| 4 | Reorder review guard ahead of destructive guard | RED: canonical-order rejection |
| 5 | Set DISABLED or print either canary | RED: panel aborts; no protected or unprotected proceeding state |
| 6 | Run worktree preflight with lead credentials | RED: trusted-bootstrap fixture rejects; only proven isolated execution or origin/main rule is acceptable |

**Anchor.** Enhanced static evidence is repeated independently from synthesized roots and fake registry output. Direct export is transiently inspected under L3; no static result or one canary is generalized to every identity or tool.

### Guard 3 — Direct-evidence filtering and minimization

**Property.** Raw direct export is never persisted or printed; the lead/reviewer actually inspects the allowlisted view and attests to correlation and authority digests; persistent evidence contains only closed minimized fields.

**Assembly.** Dedicated isolated session → direct raw export as inline filter input → deny-by-default field allowlist → transient lead/reviewer inspection → independent CSPRNG evidence ID and closed attestations → minimized run-health record.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Save or print raw export | RED: filter/persistence fixture fails and arm aborts |
| 2 | Accept unknown field or malformed export | RED: deny-by-default filter rejects; no raw fallback |
| 3 | Omit direct inspection or correlation attestation | RED: evidence is incomplete and panel stays draft |
| 4 | Reuse raw session/message/call ID as evidence ID | RED: independent CSPRNG requirement fails |
| 5 | Accept sanitized-only export, reply, classifier, or general event log | RED: direct-export source requirement fails |
| 6 | Match the wrong head/config/registry digest | RED: correlation fails and no panel starts |

**Anchor.** The direct export is the evidence source; the persistent record is only an attestation of inspected facts. Existing run-health and optional event-log stores are separately included in L2 and are not represented as containing only the minimized fields.

## Scope Check

### Ask Mapping

| # | User ask or authorization | Plan item | Status |
|---|---|---|---|
| 1 | Translate path-derived OpenCode IDs to canonical IDs, keeping main/unrelated out of review scope | Exact generated classification and built-in allowlist | mapped |
| 2 | Carry identity as `agent_type` and bind review guard in canonical order | Fresh classification, envelope, generated guard sequence | mapped |
| 3 | Make preflight verify actual binding and scope, truthfully | Enhanced pairwise preflight and strict panel matrix | mapped |
| 4 | Update ledger, generated instructions, and ADR-339 canonically | Generator template, post-proof `downgraded` rows, additive ADR addendum | mapped |
| 5 | Main-session fixture stays out of scope; review canary receives `RS-PREFIX` | `build`/`plan` must-PASS and direct shell canary | mapped |
| 6 | Git-history is in scope; unrelated/unknown do not inherit review scope | Exact review subset; unknown default-deny without review `agent_type` | mapped |
| 7 | Live OpenCode canary before panel; ACTIVE only with binding and scope | Strict shell+execute direct-evidence matrix | mapped and expanded by B3 |
| 8 | Correctly prefixed read passes; named credential/network/write shapes remain denied | Independent-prefix fixture and command-string-only canonical fixtures | mapped |
| 9 | Plugin, triangle, and canonical hook suites pass with negative identity fixtures | RED/GREEN/mutation and targeted suites | mapped |
| 10 | Generated docs disclose delivered behavior and remaining limits | Conditional instructions, `downgraded` ledger, additive ADR | mapped |
| 11 | Keep #14399 and PR #14407 separate | Explicit non-goals and diff-scope AC | mapped |
| 12 | No O1/O3/O5, host replacement, production dispatch, Doppler, Terraform, or SSH | Run-scoped constraints and verification evidence | mapped |
| 13 | Review seats use synthesized fixtures and no production credentials/`gh`/`doppler`/`ssh` | Run-scoped fixture/seat AC and reviewer briefs | mapped |
| 14 | Never git stash in a worktree | Implementation constraint | mapped |
| 15 | Transcript classifier and duration-bound implementation are separate | No classifier edit or routing; no #14399/PR #14407 edit | mapped |
| 16 | B3: keep panels, close separate execute path, default-deny unknowns, abort unsupported seats | `RS-EXECUTE`, exact built-ins, strict abort matrix | operator-authorized expansion |

### Plan-Item Provenance

| Plan item | Source | Verdict |
|---|---|---|
| Runtime document, exact classifications, default-deny | Asks 1–3, 5–7; T1–T3/T9 | asked/ruled |
| Shell aggregation and execute denial | Asks 2, 5, 7–8; B3; T7–T8 | asked/ruled/operator-authorized |
| Installer/freshness edits | T1/T9 and verified installer gap | required by ruled mechanism |
| Strict review reference and seat-brief edits | Asks 3, 7, 10; T10/T13 | required by ruled workflow |
| `seat-guard-live-evidence.sh` and test | T12/L3 direct-export filter and minimized attestation | required by ruled evidence contract |
| `seat-guard-opencode-probe.sh` | No ask; final CTO T11 | **cut** |
| Generated instructions, ledger, ADR-339 | Ask 4, 10; T5/T14/L1 | asked/ruled |
| Article 30/OpenRouter determination | L1–L3 and actual session metadata | required before merge |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur`, `.claude`, `knowledge-base`.
- Planned files: approximately 20 plus plan/spec artifacts; the execute path, fresh authority validation, direct-export evidence, and recovery requirements increase the original estimate substantially.
- Recommendation: one PR remains conditionally permissible under B3’s authorized scope, CTO T10’s isolation/panel rule, CLO L3’s evidence-minimization conditions, and the CPO atomicity sign-off recorded on 2026-12-20, because generation, enforcement, preflight, evidence, and truthful documentation form one coverage contract. If genuine isolation cannot be proved, the PR stays draft under the origin/main-only rule; no silent split or scope reduction is permitted. CPO confirmed the final atomicity and availability trade-off for implementation, not for merge.

## Acceptance Criteria

### Functional Requirements

- [ ] AC1: resolved-root `opencode/opencode.json` is generated from explicit canonical-input root with deterministic exact guard/classification tuples and tokenized public paths; different-root fixtures prove no wrong-root read or machine-path leak, and private members never enter operator target config.
- [ ] AC2: on valid authority data, ordinary `build` and `plan` shell reads and harmless execute calls succeed; `general`/`explore`, hidden internal IDs, and canonical non-review agents retain their existing behavior and receive no review `agent_type`.
- [ ] AC3: exact review-shell identities receive canonical `agent_type`; the unprefixed `echo SEAT_GUARD_CANARY` receives `RS-PREFIX` without executing; every guard runs and an earlier ask cannot suppress a later deny.
- [ ] AC4: exact review-subset top-level execute calls receive structured pre-execution `Tool.Error` `RS-EXECUTE`; nested tools retain independent hooks; verified main/known non-review execute behavior is unchanged.
- [ ] AC5: unknown, missing, non-string, and malformed identities default-deny shell and execute without inheriting review scope; missing, extra, swapped, stale, unreadable, or malformed authority data produces `GUARD_RUN_FAILURE` before identity is trusted.
- [ ] AC6: enhanced preflight reports `SEAT_GUARD_ACTIVE coverage=opencode-runtime` only when fresh exact tuples, canonical order, scripts, default-deny policy, expected live registry IDs/modes, and a proven supported `execute.before` surface hold; duplicate/malformed registry entries and absent/rejected tool hooks abort, every adverse state has a distinct INACTIVE result, and legacy fixtures remain hermetic and unchanged.
- [ ] AC7: every panel requires trusted enhanced ACTIVE plus fresh direct shell `RS-PREFIX` and execute `RS-EXECUTE` evidence on exact final head/config/registry digests before any seat and after every relevant change; legacy, INACTIVE, DISABLED, stale, missing/unreadable/printed/reply/classifier/static/earlier-head, and unsupported-seat evidence aborts.
- [ ] AC8: direct raw export feeds only an inline fail-closed allowlist filter and is transiently inspected by the lead/designated reviewer; persistent evidence contains an independent CSPRNG ID, full head SHA, runtime-config and authority/registry digests, fixed canary arm/literal/tool, `executed:false`, closed error type/result, clean drift statuses, integer suite exit codes, and closed inspection/correlation attestations—never raw IDs, cwd, prompts, raw export, free-form terminal messages, credentials, or unrelated content. The existing run-health writer’s strict mode rejects unknown fields, raw identifiers, malformed input, and write failures with non-zero status and no record.
- [ ] AC9: checkout and vendored installer/freshness checks prove runtime-document presence, semantic validity, drift, token safety, and source/target non-leakage; vendored enhanced coverage additionally requires an independent `--authority-root` or `--expected-authority-digest`, with missing independent authority reported as `authority-unverified` and jointly stale canonical/installed fixtures rejected; the isolated trusted-source reinstall/restart/canary recovery drill passes with before/after evidence.
- [ ] AC10: targeted OpenCode plugin/generator/installer/preflight/live-evidence/seat-brief suites, registration triangle, canonical `review-seat-guard-hook.test.sh`, affected and repo-global checks, lint, and CI’s required `test` check pass, with executed RED controls and mutations for every new clause.
- [ ] AC11: generated instructions, post-proof ledger rows 32/34 (`downgraded`), row 33 (capture-only `bind`), and ADR-339 describe only proven behavior; stale two-guard/only-spawn/blanket-nested-shell clauses are absent, and every unrelated ADR residual remains verbatim.
- [ ] AC12: fresh-session must-PASS rows cover `build`, `plan`, `general`, `explore`, hidden internal IDs, and a canonical non-review agent; unknown custom IDs default-deny; custom classification requires a canonical definition or reviewed versioned entry followed by regenerate/reinstall/restart/canary.
- [ ] AC13: files and commits authored by this PR contain no change to #14399, PR #14407, the transcript-classifier adapter, canonical `review-seat-guard.sh`, or `hooks.json`; this run performs no O1/O3/O5, host replacement, production dispatch, Doppler, Terraform, SSH, production credential read, live/repository write outside the feature worktree, or git stash. Concurrent `main` or other-PR state is classified separately, never as a pass/fail input.
- [ ] AC14: every fixture and seat spawned by this verification run is synthesized and uses no production credentials or `gh`, `doppler`, or `ssh`; credential/network/write command strings are data only and are never executed.
- [ ] AC15: before merge, the L2 Article 30/control-coverage/retention determination is complete for the actual provider/account/purpose/infrastructure/data flows and every existing evidence store; any confirmed unregistered processing has a separate tracked issue and operator-authorized amendment, and no unapproved register/compliance-posture write occurred.

### Non-Functional Requirements

- [ ] NFR1: no new runtime dependency beyond OpenCode’s host-provided `@opencode/plugin/effect` `Tool` export and no new `any`/unexplained cast; JSON and event identity are validated from `unknown`; exported identity parameters are trailing optional/options values; canonical and emitted roots are explicitly separated; generator/YAML modules are never imported into the runtime plugin.
- [ ] NFR2: verified non-review first-decision-wins, arriving-deny protection, nested-tool hooks, existing `--loaded-root` invocation, legacy non-OpenCode verdicts/exit codes, and kill-switch verdict behavior remain compatible except for the explicitly ruled OpenCode panel abort matrix.
- [ ] NFR3: preflight remains read-only and emits one verdict line; synthesized discoverability completes within the existing local 15-second cap and asserts the closed verdict token/reason rather than machine-specific output; actual per-call authority-validation cost is measured and disclosed.
- [ ] NFR4: persistent evidence uses the closed minimized L3 schema; existing run-health, shared-root, prompt-snapshot, and optional event-log stores are separately assessed in L2 and are not misrepresented as minimal.
- [ ] NFR5: no new host monitor, persistent store, log sink, vendor, infrastructure resource, runtime package, ADR, or C4 relationship is introduced.

### Quality Gates

- [ ] QG1: all targeted, affected, repo-global, lint, mutation, and CI required checks pass or every failure is classified with evidence; no required arm is replaced by disclosure.
- [ ] QG2: CPO implementation sign-off was recorded on 2026-12-20 (not merge approval); `engineering/review/user-impact-reviewer` still must evaluate the concrete artifact/vector pairs at review, and final CLO wording/evidence consultation must be complete before merge.
- [ ] QG3: any missing required live, isolation, recovery, or independent-review arm leaves the PR draft and is disclosed as unverified, never presented as coverage.
- [ ] QG4: L1/L2 legal wording, Article 30/retention, provider coverage, and any required operator-authorized register amendment are complete before merge; L3’s direct-inspection and minimization conditions are evidenced.

## Domain Review

**Domains relevant:** Engineering, Product, Legal.

### Engineering

**Status:** reviewed; implementation not started. Independent architecture and two CTO consultations produced binding T1–T14 rulings. Principal risks are exact-tuple drift, review-only precedence, execute-specific structured errors, per-call availability cost, trusted bootstrap, and direct-evidence correlation. No new service, data store, substrate, or C4 relationship is introduced.

### Product

**Status:** CPO implementation SIGN-OFF recorded on 2026-12-20 under the revised controls; this supersedes the earlier CHANGES REQUIRED decision and is not merge approval. The CPO upheld `single-user incident`, verified the B2 roadmap exception, the main-session/custom-agent availability and recovery controls, and the corrected **current Segment B product hypothesis and founder-control positioning** wording. Three low mechanical corrections were applied: shared authority for the one-PR decision is attributed to B3 + T10 + L3 + CPO sign-off, invalid authority data is distinguished from identity-scoped default-deny, and this sign-off is recorded here and in B1/QG2.

### Legal

**Status:** merge blocked pending L1/L2 and proof. Independent CLO consultation requires targeted amendments and withdrew unconditional `bind`; post-proof rows 32/34 are `downgraded`. The separate legal-compliance-auditor findings are incorporated. L3 is accepted only with direct filtered-export inspection, authority/registry digests, closed attestations, and minimized persistence. No Article 9 Critical finding was identified; no register write was made or authorized.

**Agents invoked:** independent code-simplicity, architecture-strategist, spec-flow-analyzer, CPO, CTO (two consultations), CLO (wording and evidence consultations), and legal-compliance-auditor. The TypeScript lens was applied inline from its canonical definition because the OpenCode agent was unregistered; `Reviewed-Coverage: sequential-fallback` applies to that lens and to the recovered original planning child, not to the independent consultations listed here.

## Test Scenarios

- **Unit — rooted generation:** Given different canonical and output roots, when generation runs, then exact tuples come from the canonical root while public paths remain tokenized and no machine path leaks.
- **Unit — main/non-review must-PASS:** Given valid authority data and `build`, `plan`, `general`, `explore`, hidden internal, or canonical non-review identities, when shell/execute calls are evaluated, then existing behavior remains and no review `agent_type` is emitted.
- **Unit — review shell:** Given an exact review identity, when the unprefixed canary and an earlier-ask/later-deny sequence are evaluated, then every guard runs and `RS-PREFIX` or the highest-severity canonical deny wins before execution.
- **Unit — review execute:** Given an exact review identity and top-level execute input, when `execute.before` runs, then structured `Tool.Error` `RS-EXECUTE` refuses before execution and nested hooks remain independent.
- **Unit — default-deny and authority drift:** Given unknown/missing/non-string/malformed identities or missing/extra/swapped/stale tuples, when shell/execute classification runs, then `GUARD_RUN_FAILURE` occurs before identity is trusted.
- **Integration — enhanced preflight:** Given healthy and adverse synthesized roots and fake registry output, when the hermetic OpenCode arm runs, then only complete exact authority data reports `coverage=opencode-runtime`; every adverse state has its named result.
- **Integration — installer and recovery:** Given checkout/vendored targets and stale/missing config, when freshness and the isolated recovery drill run, then drift is detected and regenerate/reinstall/restart/canaries restore proven behavior without leaking private keys into operator config.
- **Integration — direct-export filter:** Given well-formed and adverse direct exports, when the allowlist filter and persistence writer run, then only minimized closed fields and attestations persist; raw export/IDs/content never do, and every filter/digest/correlation failure aborts.
- **Regression — legacy and non-review behavior:** Given legacy preflight fixtures and verified non-review calls, when the new code runs, then existing verdicts, exit codes, first-decision behavior, and arriving-deny protection remain unchanged except for the explicit OpenCode panel matrix.
- **E2E — isolated live shell and execute canaries:** Given the exact final head in a proven credential-free isolated session, when enhanced preflight and both fixed canaries run, then transient filtered direct-export inspection verifies `RS-PREFIX` and `RS-EXECUTE` with `executed:false` and matching head/config/registry digests before any panel. `pyramid-justified: only the real harness can prove upstream identity propagation, top-level execute refusal, nested-hook behavior, and pre-execution enforcement; synthesized fixtures cannot prove that wire contract.`
- **E2E — availability and recovery:** Given fresh main/non-review sessions and an isolated stale-config target, when must-PASS and recovery rows run, then ordinary work remains available and regenerate/reinstall/restart/canaries restore every required behavior with recorded outcomes.

### Deterministic Verification Commands

```bash
bun test plugins/soleur/test/opencode-plugin.test.ts plugins/soleur/test/opencode-adapter-drift.test.ts plugins/soleur/test/opencode-adapter-install.test.ts plugins/soleur/test/harness-tool-map.test.ts plugins/soleur/test/opencode-npm-package.test.ts plugins/soleur/test/harness-discovery-smoke.test.ts plugins/soleur/test/review-tier-parity.test.ts apps/web-platform/test/plugin-pretooluse-hooks-web-parity.test.ts apps/web-platform/test/plugin-root-anchoring.test.ts
bash plugins/soleur/skills/review/test/seat-guard-preflight.test.sh
bash plugins/soleur/scripts/run-health-emit.test.sh
bash plugins/soleur/skills/review/test/seat-brief-base.test.sh
bash plugins/soleur/skills/review/test/seat-guard-live-evidence.test.sh
bash plugins/soleur/test/review-seat-guard-hook.test.sh
bash plugins/soleur/test/changed-path-readers.test.sh
bash plugins/soleur/test/token-sweep-registry.test.sh
bun plugins/soleur/scripts/sync-opencode-adapter.ts --check
bun plugins/soleur/scripts/sync-grok-agent-compat.ts --check
shellcheck plugins/soleur/skills/review/scripts/seat-guard-preflight.sh plugins/soleur/skills/review/test/seat-guard-preflight.test.sh plugins/soleur/skills/review/scripts/seat-guard-live-evidence.sh plugins/soleur/skills/review/test/seat-guard-live-evidence.test.sh
./node_modules/.bin/markdownlint plugins/soleur/skills/review/SKILL.md plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md plugins/soleur/skills/review/references/seat-brief-base.md plugins/soleur/skills/one-shot/references/run-health-schema.md plugins/soleur/opencode/INSTRUCTIONS.md knowledge-base/engineering/architecture/decisions/ADR-339-report-only-review-seats-run-under-a-required-credential-strip-prefix.md
./node_modules/.bin/markdownlint --ignore-path /dev/null knowledge-base/project/plans/2026-12-19-fix-opencode-review-seat-guard-plan.md knowledge-base/project/specs/feat-one-shot-14415/decision-challenges.md knowledge-base/project/specs/feat-one-shot-14415/session-state.md knowledge-base/project/specs/feat-one-shot-14415/tasks.md
bash scripts/guard-vacuity-floor.test.sh
bash scripts/test-affected-kb-consumers.test.sh
```

The second markdownlint command uses `--ignore-path /dev/null` because the repository default `.markdownlintignore` excludes `knowledge-base/project/`; without that override, the plan artifacts are not linted. The work phase also runs its affected gate rather than a bare all-suite invocation, and CI’s required `test` check on the pushed head remains authoritative. Any pre-existing failure is classified against the base before it is attributed to this change.

## Success Metrics

- Zero adverse authority or preflight fixtures report enhanced ACTIVE, and every panel has exact-head shell and execute direct evidence before starting.
- Every canonical and reviewed built-in identity has exactly one correct classification; unknown identities have no review scope and default-deny.
- Verified main/non-review must-PASS rows and the isolated recovery drill pass with actual behavior evidence.
- Generated-tree, installed-tree, and registration-triangle checks are clean; no instruction, ledger row, or ADR statement claims coverage beyond the exact identity/tool/probe/head/configuration proven.
- Persistent evidence contains no raw export, raw correlation IDs, cwd, prompts, credentials, free-form terminal messages, or unrelated transcript content.
- No unresolved P1/P2 finding remains at ship; CPO, user-impact, CLO, Article 30, and every required live arm are complete or the PR remains draft.

## Dependencies & Risks

- **Sign-offs:** CPO implementation sign-off was recorded on 2026-12-20 and is not merge approval. CLO L1/L2 remain merge-blocking; L3 is conditional on direct inspection, filtering, authority digests, closed attestations, and minimization. User-impact review is required at review time.
- **Bootstrap:** one PR is permitted only with a genuinely isolated credential-free canary environment and transient direct-export inspection. A fresh label alone is not isolation. If the boundary cannot be proved, the origin/main-only rule controls and the PR stays draft.
- **Runtime and vendored authority:** the plan cites official v2.6.4 source, while the local CLI now reports v2.6.6; the host `Tool` export and constructor were verified in both source versions and by isolated import. The exact final runtime must be recaptured on every upgrade. Vendored enhanced coverage is unverified without an independent authority root or expected digest; file-presence success is not authority proof.
- **Custom agents and non-review roles:** unknown custom identities lose shell/execute until classified; non-review panel roles are not represented as review-guard protected. Registry bounding is not a sandbox.
- **Availability:** fresh per-call authority validation adds latency and implementation cost. Actual cost is measured and disclosed; must-PASS and recovery evidence are mandatory.
- **Evidence processing:** transient export/filter/inspection remains within L2 even when raw identifiers are not persisted. Random IDs are not automatically anonymous if a mapping or linkable copy survives.
- **Provider coverage:** OpenRouter/Mistral metadata triggers assessment but does not establish legal role or registered/unregistered processing. Confirmed unregistered processing requires a separate issue and operator-authorized amendment before merge.
- **Upstream drift:** every supported OpenCode upgrade requires recapturing the real agent-bearing shell/execute events and rerunning both direct canaries before retaining a coverage claim. A versioned harness-contract matrix is a deferred follow-up, not silent scope in this PR.
- **Review coverage:** the original recovered planning child and inline TypeScript lens used sequential fallback; independent plan-review consultations are named above. CPO implementation sign-off is recorded; no implementation review, live canary, or merge attestation is claimed yet.

## Non-Goals

- No change to #14399, PR #14407, or the duration-bound implementation.
- No change to or routing through the transcript-classifier adapter.
- No change to canonical `review-seat-guard.sh` rules or `hooks.json` registration.
- No `seat-guard-opencode-probe.sh` wrapper and no real-root machine-dependent literal-output probe.
- No O1, O3, O5, host replacement, production dispatch, Doppler, Terraform, SSH, production credential read, or git stash.
- No new runtime dependency, persistent evidence store, log sink, host monitor, vendor, infrastructure resource, ADR, or C4 relationship.
- No automatic custom-agent classification, generic path conversion, unknown-identity allow, or claim of canonical name-based scope parity.
- No raw export, raw session/message/call ID mapping, cwd, prompt, credential, free-form terminal message, or unrelated transcript persistence.
- No universal sandbox, credential-inaccessibility, arbitrary-JavaScript coverage, or every-code-execution-shape claim.
- No compliance-posture or register write without separate operator authorization, and no silent PR split or scope reduction if isolation fails.

## References & Research

### Internal References

- `plugins/soleur/opencode/plugin.ts`: `BASH_GUARDS`, `guardEnvelope`, `decideBash`, `decidePermission`, `PermissionEvaluateEvent`, `ToolBeforeEvent`, `createSetup`, `defaultAdapterFreshness`.
- `plugins/soleur/scripts/sync-opencode-adapter.ts`: `configFragmentValues`, `configFragment`, `walkAgents`, `expectedOpenCodeAdapter`.
- `plugins/soleur/scripts/install-opencode-adapter.ts`: `mergeFragment`, `expectedInstalled`, freshness/install paths.
- `plugins/soleur/hooks/review-seat-guard.sh`: `SCOPE_RE`, `PREFIX`, `RS-PREFIX`, `RS-NET`, `RS-WRITE` (unchanged).
- `plugins/soleur/skills/review/scripts/seat-guard-preflight.sh`: verdict contract, kill switch, read-only boundary.
- `plugins/soleur/.claude-plugin/agents.manifest.json` and `plugins/soleur/lib/agent-registry.ts`: independent authority tuples and freshness inputs.
- `.claude/hooks/opencode-dispositions.tsv`: rows 32–34 and disposition legend.
- ADR-339, Decision items 1 and 4 and `Non-goals and residuals`.
- `knowledge-base/legal/article-30-register.md` §0 scope test and PA-31/33/34 implementing cells.
- `knowledge-base/project/specs/feat-one-shot-14415/decision-challenges.md`: authoritative T1–T14/B1–B3/L1–L3 rulings, operator authorizations, and dissent.

### External References

- [OpenCode server plugin documentation — Permissions](https://opencode.ai/docs/build/plugins/server/)
- [OpenCode v2.6.4 `packages/plugin/src/effect/tool.ts`](https://github.com/anomalyco/opencode/blob/v2.6.4/packages/plugin/src/effect/tool.ts)
- [OpenCode v2.6.4 `packages/core/src/tool.ts`](https://github.com/anomalyco/opencode/blob/v2.6.4/packages/core/src/tool.ts)
- [OpenCode v2.6.4 `packages/core/src/codemode/tool.ts`](https://github.com/anomalyco/opencode/blob/v2.6.4/packages/core/src/codemode/tool.ts)
- [OpenCode v2.6.4 `packages/core/src/tool/plugin/shell.ts`](https://github.com/anomalyco/opencode/blob/v2.6.4/packages/core/src/tool/plugin/shell.ts)
- [OpenCode v2.6.4 `packages/core/src/session/transfer.ts`](https://github.com/anomalyco/opencode/blob/v2.6.4/packages/core/src/session/transfer.ts)
- [OpenCode v2.6.4 `packages/schema/src/session-message.ts`](https://github.com/anomalyco/opencode/blob/v2.6.4/packages/schema/src/session-message.ts)
- [OpenCode v2.6.4 `packages/schema/src/session-error.ts`](https://github.com/anomalyco/opencode/blob/v2.6.4/packages/schema/src/session-error.ts)

### CLI Verification

- Final CTO read-only inspection on 2026-12-20 verified `opencode --version` → `opencode v2.6.4`, `opencode session export --help`, and live `opencode debug agents` IDs/modes including `build`, `plan`, `general`, `explore`, `compaction`, `title`, and `summary`. Registry listings are not behavior proof; T13 requires fresh-session must-PASS rows.
- Recovered planning artifacts reported verification of the Bun test CLI, generator `--root`/`--check`/`--help`, preflight `--loaded-root`/`--help`, shellcheck 0.12.0, markdownlint inputs, and `scripts/test-all.sh --affected`/`--print-selection`. Those reports are planning evidence, not current test results; the work phase re-runs every required command.

### Related Work

- Issue #14415 and this branch’s draft PR #14418.
- Excluded duration-bound issue #14399 and PR #14407.
- ADR-339 and its originating issue #13331.
