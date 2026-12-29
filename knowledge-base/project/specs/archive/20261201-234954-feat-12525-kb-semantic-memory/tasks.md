# Tasks: Knowledge-Base Semantic Memory Layer — Stage 1 (#4206, Ref #12525, Ref #1715)

Plan: `knowledge-base/project/plans/2026-12-01-feat-kb-semantic-memory-layer-plan.md`

## Phase 1: Isolated Package, 4+1 Shared Engine & Offline Tests

- [x] 1.1 Create isolated package manifest, lockfile, and full lockfile-census wiring under `plugins/soleur/lib/kb-semantic/` (leaving root `package.json` untouched)
  - [x] 1.1.1 Create `plugins/soleur/lib/kb-semantic/package.json` (`"name": "kb-semantic"`, `"private": true`, `"type": "module"`, `"@huggingface/transformers": "^4.3.2"` only + `"overrides": { "sharp": "^0.35.5" }` clearing `GHSA-wq5f-xc86-pv6w`, no duplicate `onnxruntime-node`), `.npmrc` (copied verbatim from `plugins/soleur/skills/pencil-setup/scripts/.npmrc`, `min-release-age=3` per ADR-191), and `NOTICE` (Apache-2.0 / MIT attribution)
  - [x] 1.1.2 Generate `plugins/soleur/lib/kb-semantic/package-lock.json` via exact `npx --yes npm@11.21.1 install --package-lock-only` (matching `ci.yml:980`), verify `npm audit --omit=dev` clean (`sharp@0.35.5`), and verify `npm ci --ignore-scripts` runs ONNX CPU inference cleanly
  - [x] 1.1.3 Wire `plugins/soleur/lib/kb-semantic/package-lock.json` across the full lockfile census: `.github/workflows/ci.yml` (`guards-ruleset`: `lockfile-sync-regen-kb-semantic`, `git diff --exit-code`, `aggregate` `member lockfile-sync`; `test-bun`: `cache-dependency-path` + `npm ci --ignore-scripts` in `plugins/soleur/lib/kb-semantic`), `scripts/assert-dependabot-drain.py` (`MIN_LOCKS = 6`) + `scripts/assert-dependabot-drain.test.sh`, `scripts/lint-dual-lockfile.sh` (`MIN_PACKAGE_LOCK_DIRS=6`) + `scripts/lint-dual-lockfile.test.sh`, `apps/web-platform/test/adhoc-npm-install-pin-table.test.ts`, and `scripts/close-superseded-dependabot-prs.sh`
- [x] 1.2 Write failing offline unit & guard tests FIRST (TDD RED phase)
  - [x] 1.2.1 Create `plugins/soleur/test/kb-semantic.test.ts` (20 tests, 138 assertions)
  - [x] 1.2.2 Create `plugins/soleur/test/kb-semantic-guards.test.sh` (zero-`node_modules`, real `node`, strict ADR-193 `guard-vacuity-floor.test.sh` shape + `lint-trap-tempfile-ownership.py` compliance, 16/16 pass)
- [x] 1.3 Implement the 4 offline-core modules + 1 CLI/downloader + discoverability probe (TDD GREEN/REFACTOR)
  - [x] 1.3.1 Implement `plugins/soleur/lib/kb-semantic/paths.mjs`
  - [x] 1.3.2 Implement `plugins/soleur/lib/kb-semantic/store.mjs` (`SCHEMA_VERSION = 2` slim `chunks` table + `meta.write_gen` cache coherency + bounded 64-file per-batch `rawBytes` read/embedding/commit with `maxEmbeddedChunksPerDoc = 6` per binding CTO ruling)
  - [x] 1.3.3 Implement `plugins/soleur/lib/kb-semantic/embedder.mjs` (`DEFAULT_MODEL_ID = "Xenova/all-MiniLM-L6-v2"` 22.59 MiB Apache-2.0, `Xenova/bge-small-en-v1.5` 33.12 MiB MIT also pinned)
  - [x] 1.3.4 Implement `plugins/soleur/lib/kb-semantic/search.mjs`
  - [x] 1.3.5 Implement `plugins/soleur/lib/kb-semantic-cli.mjs`
  - [x] 1.3.6 Implement `scripts/probe-kb-semantic-stage1.sh` (`kb_semantic_stage1=ok sqlite_checked=yes`)
- [x] 1.4 Regenerate shard manifests and verify Phase 1 offline tests & ratchets
  - [x] 1.4.1 Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (updates `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`)
  - [x] 1.4.2 Verify `kb-semantic.test.ts`, `kb-semantic-guards.test.sh`, `lint-orphan-test-suites.sh`, `guard-vacuity-floor.test.sh`, `lint-umbrella-aggregate.sh`, `lint-dual-lockfile.sh`, `lint-dual-lockfile.test.sh`, `lint-workflow-install-sites.sh`, `assert-dependabot-drain.py`, `assert-dependabot-drain.test.sh`, `fixture-relative-assert.test.sh`, and `fixture-dir-operand-assert.test.sh` pass offline

## Phase 2: Retrieval Bench Fixes & Empirical Stage 3 Gate

- [x] 2.1 Update `scripts/learning-retrieval-bench.test.sh` (RED) and `scripts/learning-retrieval-bench.sh` (GREEN) while preserving all immutable cross-repo pins
  - [x] 2.1.1 Compute sorted corpus paths, deterministic `sha256(seed + "\n" + rel_path)` `--sample 1500` query subset unioning `FIXTURE_SEEDS`, and non-vacuous type-checked `CACHE_COVERAGE == 0` check BEFORE `phase0_cost_gate` and `WILL_NEED_API_KEY`; fix pre-existing `| head` SIGPIPE traps under `set -o pipefail`
  - [x] 2.1.2 Replace `O(N²)` `jq` `synced_to` slurp with `--slurpfile` temp-file lookup; wire `OUTPUT_DIR` and `--metrics-only` in Phase 5; reuse `--corpus-count-override`; add `HYBRID_CLI` and `NODE_BIN` `node:sqlite` probe
  - [x] 2.1.3 Wire `--hybrid` arm, `NO_PARAPHRASE=1` under `--hybrid`, `batch-bench --strict-semantic` with row-count + `degraded_count == 0` checks, `schema: 3` + single-`jq` `stage3_gate` with Wilson 95% CI, Guard 4 + AT5 tests, bump `ST_MIN_ASSERTIONS=192` and `MIN_CASES=21`
  - [x] 2.1.4 Verify `bash scripts/learning-retrieval-bench.sh --self-test` (192/192) and `bash scripts/learning-retrieval-bench.test.sh` (21/21) pass
- [x] 2.2 Run empirical Stage 3 retrieval bench gate
  - [x] 2.2.1 Bootstrap pinned weights locally via `node plugins/soleur/lib/kb-semantic-cli.mjs download-weights` and verify with `verify-weights`
  - [x] 2.2.2 Run `scripts/learning-retrieval-bench.sh --confirm --hybrid --sample 1500 --sample-seed stage1-2026-12-01 --model Xenova/all-MiniLM-L6-v2 --model-dir /var/tmp/soleur-kb-semantic-models --cache-paraphrases /var/tmp/kb-semantic-paraphrases-1500.ndjson --metrics-only` over the full 3,398-file learnings corpus (`SCHEMA_VERSION = 2`, `cap = 6`, 87 MiB DB, 211 MiB warm RSS, 33.1 ms p50): `Xenova/all-MiniLM-L6-v2` passed all gates (`R@5(heavy) = 0.8667`, Wilson 95% CI low `0.8485`, `delta_identity = +0.2760`, `delta_light = +0.4073`, `gap_hybrid_vs_grep = +0.5320`, `degraded_count = 0`, 7/7 `fixture_seeds` at rank `#1`)
  - [x] 2.2.3 Commit sanitized metrics artifact `knowledge-base/project/learning-retrieval-metrics-2026-12-01.json`

## Phase 3: Lock ADR-337, C4 Diagrams & NFR-048

- [x] 3.1 Re-verify next free ADR ordinal across all `refs/remotes/origin/*` (`ADR-337` free) and author `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` (`status: active`)
- [x] 3.2 Update C4 diagrams and NFR register
  - [x] 3.2.1 Edit `knowledge-base/engineering/architecture/diagrams/model.c4` and `views.c4`
  - [x] 3.2.2 Regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh` and verify `c4-model-freshness.test.sh` (4/4) and `c4-count-parity.test.sh` (13/13) pass
  - [x] 3.2.3 Add `### NFR-048: Local Semantic Retrieval & Index Integrity` under `## Data Quality` in `knowledge-base/engineering/architecture/nfr-register.md` and update `## Summary` totals (`48 -> 49`) + `**Last updated:** 2026-12-01`

## Phase 4: Follow-Up Tracking Issues & Final Verification

- [x] 4.1 File linked Stage 2 (`#13310`, `blocked-by #4206`) and Stage 3 (`#13311`, `blocked-by #13310`) issues in milestone `Post-MVP / Later` with verified labels (`type/feature`, `domain/engineering`, `priority/p2-medium`)
- [x] 4.2 Run full Stage 1 verification suite (`ALL_STAGE1_VERIFICATION_GREEN=true`)
- [x] 4.3 Run `soleur:gdpr-gate` work-exit pass (0 Critical, 0 unresolved Important) and prepare PR `#13281` body (`Closes #4206`, `Ref #12525`, `Ref #1715`)
