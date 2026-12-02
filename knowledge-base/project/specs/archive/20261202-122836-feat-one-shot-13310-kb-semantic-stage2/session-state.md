# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13310-kb-semantic-stage2/knowledge-base/project/plans/2026-12-02-feat-kb-semantic-stage2-cli-and-recall-hooks-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13310-kb-semantic-stage2-20261202T081936Z

### Errors
None

### Decisions
- Standalone hydration via `--deps-dir` (CTO T5 superseding T1): hydrate ONLY `node_modules` + `$INSTALL_DIR/.soleur-package-lock.sha256` with zero `.mjs` copying.
- Passive phase-boundary recall isolation & `--no-embed-sync` (CTO T2 & T6): `kb-semantic-recall.sh` with 0-fork passive short-circuit, fork-and-kill Perl watchdog (`rc=124`), closed degradable allowlist (`E_SQLITE_BUSY`/`E_READONLY_WORKSPACE`, excluding `SQLITE_CORRUPT`).
- Hugging Face Hub Chapter V disclosure & lockstep legal notices (CLO L1–L4): opt-in CLI `download-weights` with stderr notice + lockstep updates to 6 legal files + `LEGAL_DOC_SHAS` (zero `TC_VERSION` bump).
- Stage 2 paraphrase retirement & budget/W4a/W4b headroom (CTO T3 & T4): delete `kb-search-cache.sh`, remove Phase 2.5/`stage-2-paraphrase-union-v1`, author `phase-boundary-recall.md` with `<plugin-root>`, keep all 4 lifecycle skills >= 50 B under ceiling.
- Atomic register-strict brand/blog copy (CPO + CMO + CLO L3): update all 5 files (`brand-guide.md`, `recruitment-messaging-templates.md`, `2026-05-12-company-as-a-service-platform.md`, `content-strategy.md`, `vision.md`) plus `ADR-337`, `NFR-048`, and C4 diagrams.

### Components Invoked
- Skills: `soleur:plan`, `soleur:gdpr-gate`, `soleur:plan-review`, `soleur:deepen-plan`
- Agents: `repo-research-analyst`, `learnings-researcher`, `functional-discovery`, `cto` (T1–T6), `clo` (L1–L4), `cpo`, `cmo`, `spec-flow-analyzer`, `plan-review` panel, `deepen-plan` auditors

## Operator Constraints

- constraint: Target is GitHub issue #13310 (Stage 2 KB semantic integration, ADR-337, Ref #12525).

## Review Dedup-Before-Fixing Ledger (PANEL_SHA `d0ba273dfe`)

- `dedup: 39 raw -> 21 unique` (all 21 fixed inline; `Filed as scope-out: 0`)
- `structural-cause roll-up:` (1) `kb-semantic-recall.sh` symlink/env validation asymmetry vs `hydrate-kb-semantic-deps.sh`/`kb-semantic-cli.mjs` (converged across 7 seats); (2) Stage 2 test assertion vacuity & helper-only blind spots across `kb-semantic.test.ts`, `kb-semantic-stage2.test.sh`, and `kb-search-lockstep.test.sh` (caught by `test-design-reviewer`/`structural-enumeration`).

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| `--explicit` ENOENT/Node<22.13 empty results + ENOENT leak | `explicit-fallback-empty-results-and-enoent-ux` | `user-impact-reviewer`, `agent-native-reviewer` | fix-batch-2 |
| `--no-embed-sync` RRF/no-batch-embed vacuous assertions | `test-vacuity-no-embed-sync-rrf-and-batch-embed` | `test-design-reviewer` | fix-batch-3 |
| Case 12 watchdog hang vacuity | `test-vacuity-watchdog-hang-no-marker` | `test-design-reviewer` | fix-batch-3 |
| Missing hydrated `--deps-dir` & `--download-weights`/`--index` integration tests | `test-coverage-missing-hydrated-deps-dir-and-download-index-modes` | `test-design-reviewer` | fix-batch-3 |
| Case 7 `SCOPE_PREFIXES` substring vacuity + Case 6 `\s` regex | `test-vacuity-scope-prefixes-substring-and-case6-regex` | `test-design-reviewer`, `structural-enumeration` | fix-batch-3 |
| Nested deps symlinks & `--index` model symlink fail to fail loud | `recall-symlink-gating-gap-nested-deps-and-index-model-dir` | `code-simplicity-reviewer`, `architecture-strategist`, `user-impact-reviewer`, `structural-enumeration`, `pattern-recognition-specialist`, `code-quality-analyst`, `security-sentinel` | fix-batch-2 |
| `--explicit` bypasses `SOLEUR_KB_SEMANTIC_INSTALL_DIR` when missing | `explicit-mode-bypasses-explicit-install-dir-override` | `architecture-strategist`, `pattern-recognition-specialist` | fix-batch-2 |
| Overbroad `wrapStoreAsync` + unanchored passive `grep` | `passive-allowlist-unanchored-grep-and-overbroad-wrapStoreAsync` | `structural-enumeration`, `security-sentinel` | fix-batch-1, fix-batch-2 |
| Leading-zero octal arithmetic in `--limit` & `WATCHDOG_SECS` | `recall-octal-arithmetic-limit-and-watchdog-secs` | `structural-enumeration`, `code-quality-analyst` | fix-batch-2 |
| Subshell forks on passive 0-fork path + debug `elapsed_ms` | `recall-passive-0-fork-subshell-regression-and-debug-ms` | `code-simplicity-reviewer`, `performance-oracle` | fix-batch-2 |
| `timeout` missing `-k 2`; Perl watchdog signal orphan & `EINTR` | `recall-watchdog-timeout-kill-after-and-perl-signal-orphan` | `performance-oracle` | fix-batch-2 |
| Cold-build notice suppressed when 0-vector `index.sqlite` exists | `cold-build-warmup-notice-suppressed-on-0-vector-sqlite` | `user-impact-reviewer` | fix-batch-1, fix-batch-2 |
| Hydrate `STAMP_OLD`/`NM_OLD` deletion order & unrecovered half-state | `hydrate-crash-consistency-stamp-old-order-and-half-state` | `data-integrity-guardian`, `structural-enumeration` | fix-batch-2 |
| Hydrate stale-lock ABA TOCTOU & `file_mtime_epoch` `0` fallback | `hydrate-stale-lock-eviction-aba-toctou-and-mtime-fallback` | `data-integrity-guardian`, `security-sentinel` | fix-batch-2 |
| Hydrate relative `--plugin-root`, dead `case`, npm/node env hardening | `hydrate-relative-plugin-root-and-npm-env-hardening` | `structural-enumeration`, `code-quality-analyst`, `security-sentinel`, `code-simplicity-reviewer` | fix-batch-2 |
| CLI download `fd` unpin, unlink on tamper, Semgrep `:604`, dead lines, `mkdirSync` race | `cli-download-stage-fd-unpin-unlink-on-tamper-and-semgrep-backedge` | `security-sentinel`, `semgrep-sast`, `code-simplicity-reviewer`, `data-integrity-guardian` | fix-batch-1 |
| CLI `openStore()` before `initOptionalEmbedder()` mutates `.soleur/` on tamper | `cli-openStore-before-initOptionalEmbedder-creates-soleur-on-tamper` | `data-integrity-guardian` | fix-batch-1 |
| `kb-semantic.test.ts` helper-only blind spots & stale Stage 1 tmp assertions | `test-helper-only-blindspots-and-stale-stage1-tmp-check` | `test-design-reviewer` | fix-batch-3 |
| `kb-semantic-stage2.test.sh` Case 8 host isolation & argv-blind stubs | `test-case8-state-isolation-and-argv-blind-stubs` | `test-design-reviewer` | fix-batch-3 |
| Probe env leak, unexecuted in CI, default `1539 floor` weight, unused `re` | `probe-env-isolation-unexercised-in-ci-and-suite-duration-floor` | `structural-enumeration`, `test-design-reviewer`, `code-quality-analyst`, `code-simplicity-reviewer` | fix-batch-3 |
| Docs/ergonomics polish (`learnings-researcher` 127, `nfr-register`, empty `XDG_MODELS`, single-pass `awk`) | `minor-docs-cleanup-learnings-researcher-127-nfr048-recall-simplification` | `agent-native-reviewer`, `architecture-strategist`, `code-simplicity-reviewer`, `pattern-recognition-specialist`, `legal-compliance-auditor` | fix-batch-2 |
