# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14189-opencode-adapter-review-agents/knowledge-base/project/plans/2026-12-16-fix-opencode-adapter-review-agents-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14189-opencode-adapter-review-agents-20261216T103006Z

### Errors
None (research and plan-review fan-outs executed sequentially inline due to nesting depth 1; Reviewed-Coverage: sequential-fallback).

### Decisions
- Root cause is a stale installed OpenCode adapter under ~/.config/opencode (67 vs 70 stubs), while the committed generated tree already carries both agent stubs and sync --check is clean; fix the stale-install class.
- Add /go bootstrap freshness gate in canonical commands/go.md plus steady-state setup freshness collaborator in opencode/plugin.ts; auto-run the idempotent installer and stop routing with a restart instruction on refresh.
- Extend harness-discovery-smoke OpenCode arm to verify GET /api/agent registration of every canonical agent at mode subagent; add real-tree drift assertion and install regression tests.
- CTO ruled all five decision rows on 2026-12-16 (cto_spawns=1).

### Components Invoked
- plan, deepen-plan (inline sequential fallback)
- Scripts: sync-opencode-adapter.ts --check, install-opencode-adapter.ts --check, opencode debug agents, lint-guard-contract.py
- Agents: engineering/cto (main context batched ruling spawn; planning subagent spawned none at depth 1)

## Operator Constraints

- constraint: one per one-shot run, fresh worktrees
- constraint: blocked gauntlet/proxy/enablement stay gated on #9773 Stage 1
- cto_spawns=1

## Review Findings — Dedup Ledger

dedup: 35 raw → 18 unique

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| AN-1, AS-2, PR-1, AN-3, F3, CQA-4, AN-4 | refresh guidance says check-only --check / inconsistent restart wording / OpenCode command naming / unavailable conflation | agent-native-reviewer, architecture-strategist, pattern-recognition-specialist, git-history-analyzer, code-quality-analyst | inline: align guidance, split unavailable reasons, fail-closed root marker |
| AN-2 | freshness outcome not surfaced to agent context | agent-native-reviewer | inline: one-shot session:context notice |
| AS-1, SE-2, PR-2 | config dir target diverges between gate/installer/plugin | architecture-strategist, structural-enumeration, pattern-recognition-specialist | inline: XDG-aware installer default, default-dir doc note, plugin import.meta.dir |
| AS-3, PR-4 | AI_AGENT=opencode predicate contradicts harness detection | architecture-strategist, pattern-recognition-specialist | inline: OPENCODE-only predicate |
| CQA-1, TS1 | POST /api/session result ignored and pre-session gating | code-quality-analyst, typescript-reviewer | inline: check result, bounded retries, fail UNRESOLVED on repeated failure |
| TS2, PR-3 | stale JSDoc says POST /api/session not part of recipe | typescript-reviewer, pattern-recognition-specialist | inline: docblock corrected |
| CQA-2, PR-5, SE-8, F1 | defaultAdapterFreshness untested / blocking timeouts / null status | code-quality-analyst, pattern-recognition-specialist, structural-enumeration, test-design-reviewer | inline: override seam, 15s timeout, null-status failure, real test |
| CQA-3 | drift real-tree test asserted generated map not committed files | code-quality-analyst | inline: read committed stub files on disk |
| F1(history), F2(history) | CONTRIBUTING CI claim and plan sentence stale/false | git-history-analyzer | inline: CONTRIBUTING and plan corrected |
| SIM-1, SIM-2, SIM-3 | duplicate stripControl, duplicate failure announce, duplicate parse/poll | code-simplicity-reviewer | inline: shared helpers (parseOpenCodeData, controlFree, announceRefreshFailed) |
| F2, F3(test-design) | two-missing fixture and unparseable/session branch tests | test-design-reviewer | inline: install/harness/go-gate tests added |
| SE-1 | non-go entries bypass bootstrap on pre-fix installed plugin | structural-enumeration | inline: Guard Contract P1 narrowed to assembly and residual stated (pre-fix installed plugin cannot be intercepted) |
| SE-3 | gate skipped on VERIFIED!=true | structural-enumeration | inline: fail-closed root-unverified marker with STOP |
| SE-4 | defaultAdapterFreshness layout heuristic | structural-enumeration | inline: basename or sibling opencode.json detection |
| SE-5 | stale Soleur config entries preserved | structural-enumeration | inline: prune stale Soleur skills/instructions paths in installer |
| SE-6 | old-root generated stubs escape EXTRA sweep | structural-enumeration | inline: signature-based generated-stub detection |
| SE-7 | Guard 2 canonical→registry one-directional | structural-enumeration | wontfix: canonical→registry is the guard property; unrelated extra agents/built-ins are not a loss |
| F1(test-design) | go.md fence had no executable test | test-design-reviewer | inline: extracted-gate test in opencode-adapter-install.test.ts |

Other seats (security-sentinel, semgrep-sast): 0 findings.
Guard: `unsupported-harness` (OpenCode); canary skipped per ADR-339; error row recorded.

## Review Summary
- Findings: 35 total — 3 P1 / 11 P2 / 21 P3 (18 unique after dedup)
- Fixed inline: all except SE-7 (wontfix: canonical→registry is the guard property; unrelated extra agents/built-ins are not a loss)
- Filed as scope-out: 0
- Agents run: git-history-analyzer, pattern-recognition-specialist, architecture-strategist, security-sentinel, code-quality-analyst, agent-native-reviewer, typescript-reviewer, test-design-reviewer, semgrep-sast, structural-enumeration, code-simplicity-reviewer
- Risk tier: none (plan); class: code; design-risk: no; guard: unsupported-harness
