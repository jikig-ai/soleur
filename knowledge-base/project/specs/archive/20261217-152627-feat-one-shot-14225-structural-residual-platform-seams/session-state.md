# Session State

run_health_dir: .soleur/runs/feat-one-shot-14225-structural-residual-platform-seams-20261217T092957Z

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-17-fix-structural-residual-platform-seams-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14225-structural-residual-platform-seams-20261217T092957Z

### Errors
None. (Collision pre-check flagged PR #14310 — verified as this branch's own pipeline draft PR, not a duplicate.)

### Decisions
- Applied `Reviewed-Coverage: sequential-fallback` throughout; no subagents spawned at depth-1.
- Recorded seven technical rulings as `pending - assumed` rows in `knowledge-base/project/specs/feat-one-shot-14225-structural-residual-platform-seams/decision-challenges.md` for the pipeline leader to route to `engineering/cto` (PATH-12 composition shape vs #14228; PATH-11 resolver provenance; PATH-13 launcher/transport closure; PATH-15/16 adapter-channel enforcement; PATH-17 wrapper provenance derivation; PATH-19 already-closed disposition; export-audit disposition).
- PATH-19 verified already deep-frozen on HEAD by PR #14216 (no duplicate mechanism); PATH-12 composition refusal was deliberately removed by #14228 FIX-2 and is re-closed by moving OpenCode registration into the runtime and refusing `additionalFactories.opencode` in shared composition.
- All hardening is keyed to `OPENCODE_ENGINE_ID`/the `opencode` key so Claude and Codex behavior is unchanged; no enablement or flag changes.
- Plan and tasks committed and pushed in two commits (`bf7d1ba463`, `3a0610320e`); plan passes `scripts/lint-guard-contract.py` with 4 guard entries.

### Components Invoked
- `plan` skill (inline, sequential-fallback)
- `deepen-plan` skill (inline, sequential-fallback)
- `spec-templates` (tasks.md template)
- `typescript-node` / `nextjs-react` stack-skill guidance (inline)
- `gh issue view 14225`, `gh issue view 14228`, `gh pr view 14216`, `gh pr view 14310`, `collision-precheck.sh`, `gh issue list --label code-review`, stack detectors, `lint-guard-contract.py`
- Shell `date`, `git`/`grep`/`rg` verification commands

## Operator Constraints

- constraint: Blocked gauntlet/proxy/enablement stay gated on #9773 Stage 1.

## Technical Rulings

- cto_spawns=1
- technical-ruling-gate --branch: PASS (7 rows examined, 2026-12-17 batched CTO ruling recorded in decision-challenges.md)
- Rulings match the plan's assumed defaults (PATH-12, PATH-11, PATH-13, PATH-15/16, PATH-17, PATH-19, EXPORT-AUDIT); plan `Exported-Seam Audit` updated to record `buildOpencodeSandboxConfig` as the brand mint with the post-enablement cross-tenant residual named.

## Work Phase

- Status: complete (implementation commit a4ed97101c)
- Verification: targeted vitest 14 suites 217/217 passed; additional opencode/agent-engine suites 47/47 passed; `tsc --noEmit` rc=0; guard-contract lint PASS; format-lint gate PASS; `lint-ratchet auto` rc=0.
- Affected gate: ran once, wall-clock budget expired at 2400s (`AFFECTED_GATE_BUDGET_EXPIRED`, runner_rc=124) under 2 sibling test-all runs; log showed unrelated timeout/contention failures (scratch-residue, c4, eslint, broker spike) and opencode-credential-gauntlet full-shard timeout, which passed 14/14 isolated in ~5.3s. CI's required `test` check is the full-battery authority.
- Completion floor: `SOLEUR_FLOOR_GATE phase=work status=pass missing=`.
- No Claude/Codex server modules edited; no enablement/flag changes; blocked gauntlet/proxy/enablement remain gated on #9773 Stage 1.

## Review Dedup Ledger

dedup: 55 raw -> 30 unique

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| TS-1, CQ-2, ARCH-P3-4 | authMode-cast-at-boundary | typescript-reviewer, code-quality-analyst, architecture-strategist | review fix commit: validate authMode in readOpencodePersistedBinding |
| SE-1, ARCH-P3-1 | registry-channel-provenance | structural-enumeration, architecture-strategist | review fix commit: caller census + Guard 3/audit accuracy |
| PR-1, TD-1, GH-14225-01, SE-3 | census-walker-vacuous | pattern-recognition-specialist, test-design-reviewer, git-history-analyzer, structural-enumeration | review fix commit: planted-tree control over shared walker |
| SE-2 | export-list-census-gap | structural-enumeration | review fix commit: dynamic import + export-list regex |
| SE-4, TD-3, CQ-4 | interface-optional-field-bypass | structural-enumeration, test-design-reviewer, code-quality-analyst | review fix commit: TS AST interface members |
| SE-5 | ast-census-app-scope | structural-enumeration | review fix commit: walk app/ too |
| CS-1, CQ-1, PR-3 | wrapper-derivation-duplication | code-simplicity-reviewer, code-quality-analyst, pattern-recognition-specialist | review fix commit: shared buildOpencodeWrapperProvenance |
| TD-2 | wrapper-evidence-identity-untested | test-design-reviewer | review fix commit: helper tests + routine mock arg capture |
| CS-2, PR-6, CQ-8 | runtime-mode-fork-duplication | code-simplicity-reviewer, pattern-recognition-specialist, code-quality-analyst | review fix commit: single isTest/request/transportOptions |
| TS-2, CQ-3 | factory-error-taxonomy | typescript-reviewer, code-quality-analyst | review fix commit: coded opencodeError, check before try |
| ARCH-P2-1 | factory-brand-layering | architecture-strategist | review fix commit: brand moved to dependency-free route-config leaf |
| TS-4 | launcher-cwd-nonnull | typescript-reviewer | review fix commit: makeLauncher closure captures validated cwd |
| TS-3 | node-prefix | typescript-reviewer | review fix commit: node:child_process + import type |
| CQ-5, PR-4 | cwd-error-code | code-quality-analyst, pattern-recognition-specialist | review fix commit: opencode_launcher_cwd_unconfigured |
| CS-8, CQ-10 | testenv-boilerplate | code-simplicity-reviewer, code-quality-analyst | review fix commit: shared test helper |
| TD-3, CQ-9 | source-regex-brittleness | test-design-reviewer, code-quality-analyst | review fix commit: AST/structural + dynamic-import checks |
| PR-2, CQ-6 | dispatch-refusal-duplication | pattern-recognition-specialist, code-quality-analyst | review fix commit: reuse assertReviewedChannelForOpenCode |
| PR-4, CS-7, CQ-7 | testenv-alias | pattern-recognition-specialist, code-simplicity-reviewer, code-quality-analyst | review fix commit: remove forwarding wrapper |
| PR-4 | fortest-options-naming | pattern-recognition-specialist | review fix commit: OpencodeRunTransportForTestOptions |
| ARCH-P3-2, PR-3 | route-identity-duplication | architecture-strategist, pattern-recognition-specialist | review fix commit: matchesOpencodeRouteIdentity |
| DI-1, DI-4 | lifecycle-erase-refusal | data-integrity-guardian | review fix commit: explicit enablement blocker + all lifecycle refusal tests |
| SE-6 | transport-construction-verdict | structural-enumeration | review fix commit: assert verdict at construction |
| SE-7 | composition-key-check | structural-enumeration | review fix commit: Object.keys own-enumerable check |
| GH-14225-02, PR-5 | census-path-suffix-gap | git-history-analyzer, pattern-recognition-specialist | review fix commit: exact relative-path matching |
| GH-14225-03 | runtime-launcher-unbound | git-history-analyzer | review fix commit: derive endpoint from verdict + caller census |
| PERF-1 | census-multi-scan | performance-oracle | review fix commit: single read-cache |
| TS-5 | test-context-as-never | typescript-reviewer | review fix commit: typed EngineRunContext fixture |
| CQ-11 | allowed-hosts-normalization | code-quality-analyst | review fix commit: lowercase deduped hosts |
| CS-3, CS-4, TD-4 | duplicate-census-source-tests | code-simplicity-reviewer, test-design-reviewer | review fix commit: one census/source assertion |
| DI-2, DI-3, ARCH-P3-3, GH-14225-04 | accepted-p3-followup-notes | data-integrity-guardian, architecture-strategist, git-history-analyzer | documented as enablement residuals / helper-covered (P3 non-blocking) |

## Review Findings Dispositions

- P1 fixed inline: TS-1 (authMode boundary validation); SE-1 (registry-channel caller census + Guard 3 accuracy).
- P2 fixed inline: wrapper derivation duplication, factory layering, error taxonomy, census walker control, interface optional-field AST, export-list/app-scope censuses, launcher cwd/TS hygiene, testenv helper, wrapper evidence identity tests, lifecycle erasure residual documented + all lifecycle refusal tests.
- P3 fixed inline: runtime mode-fork dedup, route-identity reuse, dispatch refusal helper reuse, testenv alias removal, cwd error code, node: prefix, allowedHosts normalization, source-regex strengthening, perf single-scan cache, test context fixture, census path honesty.
- P3 accepted residuals documented in plan/PR: DI-2 dataClass synthetic default (enablement blocker: persist explicit dataClass before customer routes); DI-3 eraseOpencodeTenantRoots path containment lacks caller-workspace authorization (enablement hardening); ARCH-P3-3 ForTest evidence helper not wired into wrapper runtime (tests use pure helper/routine mock); GH-14225-04 conversation wrapper runtime derivation covered by shared helper + failing-path test.
- No findings deferred to GitHub issues: all P1/P2 fixed inline; accepted residuals recorded in plan audit/PR.

## Fix Round 1 (panel snapshot f9e72b4b)

- Targeted seats: 12 report-only over fix range f9e72b4b..d49c39ed; 12/12 returned.
- P1 SE-1-R1: closed by expanding registry-channel/direct-adapter/ForTest censuses to all production roots (`server`, `app`, `lib`, `components`, `hooks`, `scripts`, root TS), AST call-site proof for the single `viaReviewedRegistry: true` channel and wrapper callers, and no-re-export check.
- P2 TD-2/SE-4-R1: conversation wrapper provenance now asserted at runtime via mocked `opencode-egress-evidence` lookup + mocked dispatch (exact identity/workflow/evidence), lookup split into `server/opencode-egress-evidence.ts`; interface AST check handles merged declarations/heritage/string-literal member names; workflow literal pinned by runtime test.
- P2 SE-5-R1: direct-adapter AST real-tree scan now covers all six production subdirectories (`server`, `app`, `lib`, `components`, `hooks`, `scripts`); root-level Next.js config TS files remain an accepted P3 residual (FRESH-1) documented in review evidence/plan/PR.
- P3 fixed: authMode validation centralized (`assertOpencodeAuthMode`), type-level contract cycle removed from route-config leaf, plan error-code naming corrected (`engine_selection_required` message + `opencode_adapter_selection_required` code), AST overload/string-key/param-type checks, planted census `.tsx`/`.js` controls, AST internal-dispatch check, shared `opencodeProxyEndpoint` helper, `OpencodeLauncherFactory` alias reuse.
- P3 findings from fix round: code-quality CQ-FIX-1/2 fixed; simplicity CS-F1/2 fixed; pattern FIX1-PR-1/2/3 fixed; test-design TD-5/6 fixed.
- No remaining P1/P2 from fix round. Fresh-eyes verification: 0 P1 / 0 P2 / 1 accepted P3 residual (FRESH-1 direct-adapter census root TS omission).

## Review Attestation

- Main trailer: `Reviewed-By-Soleur: soleur:review`, `Reviewed-Coverage: full 13/13 agents`, `Reviewed-Risk-Tier: none`; fix-round trailer over f9e72b4b..55f82ab (`Reviewed-Fix-Round: full 12/12 agents`).
- Review-Evidence comment updated to final local head after compound learning commit so no non-merge commit sits after the evidence head (arm check).
- typescript-reviewer seat ran via general fallback applying canonical definition (OpenCode loaded registry reported `Unknown agent: engineering/review/typescript-reviewer`); disclosed in evidence/PR.

## QA Phase

- Plan Test Scenarios are integration-level Given/When/Then prose with no `Browser:`, `API verify:`, or `Cleanup:` executable steps; skipped automated browser QA per QA Step 1. Covered by unit suite + verification (tsc, vitest structural suites 211/211, eslint, scan gate, ratchet lane, token sweeps).

## Compound Phase

- Learning: `knowledge-base/project/learnings/2026-12-17-opencode-seam-census-ast-and-symmetric-provenance-tests.md`
- Session error inventory: 8 items (affected-gate budget expiry, stale OpenCode registry fallback, one-arm wrapper fix, root-TS census omission residual, eslint path error, seat-liveness flags, late fix-round trailer, Review-Evidence ordering vs learning commit); all recorded with recovery + prevention.
- Triage: all one-off/context missteps or already-covered (no recurrence vector) except the census-root/paired-wrapper guidance recorded in the learning and covered by existing review Sharp Edges; no fix-now-inline or file-tracked items.
- Rule budget: linter exit 0, `[WARN] B_ALWAYS=44628 >= 44000` (below 46000 ratchet; no edits to AGENTS files). Rule-metrics aggregate ran (untracked cache).
- Constitution promotion: no non-duplicate principle warranted (existing review/test-design guidance covers the vacuous-guard and both-arms classes).
- Route learning to definition: existing `plugins/soleur/skills/review/SKILL.md` Sharp Edges already carry the vacuous placement/behavior, endpoint/wire, and mutation-battery classes; no direct edit warranted (avoids unreviewed plugin-scope change).
- Auto-consolidation/archival: deliberately deferred to `soleur:ship` Phase 6.45 (in-PR `archive-kb.sh`), because ship Phase 6 steps 2.5 and 5 read `decision-challenges.md` / live plan paths; ship Phase 6.45 archives before merge. No plan/spec archival-deferral prohibition conflicts; record so ship runs `archive-kb.sh` and commits the move.
- Token-efficiency report: skipped (small diff).
