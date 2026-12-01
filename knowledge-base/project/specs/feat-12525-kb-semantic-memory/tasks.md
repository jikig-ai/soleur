# Tasks: Knowledge-Base Semantic Memory Layer — Stage 1 (#4206, Ref #12525, Ref #1715)

Plan: `knowledge-base/project/plans/2026-12-01-feat-kb-semantic-memory-layer-plan.md`

## Phase 1: Isolated Package, 4+1 Shared Engine & Offline Tests

- [ ] 1.1 Create isolated package manifest and lockfile under `plugins/soleur/lib/kb-semantic/` (leaving root `package.json` untouched)
  - [ ] 1.1.1 Create `plugins/soleur/lib/kb-semantic/package.json` (`"@huggingface/transformers": "^4.3.2"` only — no duplicate `onnxruntime-node`), `.npmrc` (`min-release-age=3` per ADR-191), and `NOTICE` (Apache-2.0 / MIT attribution)
  - [ ] 1.1.2 Generate `plugins/soleur/lib/kb-semantic/package-lock.json` via `npx --yes npm@11 install --package-lock-only` and verify `npm ci --ignore-scripts` installs prebuilt bindings and runs ONNX inference cleanly
  - [ ] 1.1.3 Wire `plugins/soleur/lib/kb-semantic/package-lock.json` into `.github/workflows/ci.yml` (`lockfile-sync`), `scripts/assert-dependabot-drain.py`, and `scripts/close-superseded-dependabot-prs.sh`
- [ ] 1.2 Write failing offline unit & guard tests FIRST (TDD RED phase)
  - [ ] 1.2.1 Create `plugins/soleur/test/kb-semantic.test.ts` (runs in `test-bun`: `chunkMarkdown` CRLF/mid-body `---`/tagged fence, FTS5 sanitizer, scope isolation & deletion pruning with `secure_delete=ON`, `maxBytes` cap, `maxConcurrent===1` & `intraOpNumThreads<=2`, `MODEL_MANIFEST` size `<=45 MiB` & license allowlist, never-log-raw-query, `ensureModelWeights()` mock-server HTTP-downgrade/redirect/`HF_TOKEN`/SHA256 tests, live `@huggingface/transformers` egress-spy & sentinel-`$HOME` zero-touch, `ERR_MODULE_NOT_FOUND` degradation vs `--strict-semantic`, RRF ranking)
  - [ ] 1.2.2 Create `plugins/soleur/test/kb-semantic-guards.test.sh` (zero-`node_modules`, real `node`, `AP-023` `CASES_RUN >= MIN_CASES`: Guards 1–3 pure-`.mjs` mutation matrices, real `node:sqlite` FTS5 + `PRAGMA secure_delete`/`busy_timeout`/`integrity_check` + stale `-wal` cleanup, `ExperimentalWarning` stdout JSON cleanliness, bare-repo skip vs plain non-git dir, fresh `git init` `.soleur/.gitignore` `git check-ignore`, ADR-174 + `INDEX.md` parity vs `scripts/generate-kb-index.sh`, fail-loud `E_WEIGHT_SHA256_MISMATCH`/`E_SYMLINK_REFUSED`)
- [ ] 1.3 Implement the 4 offline-core modules + 1 CLI/downloader + discoverability probe (TDD GREEN/REFACTOR)
  - [ ] 1.3.1 Implement `plugins/soleur/lib/kb-semantic/paths.mjs` (`resolveCachePaths` with `knowledge-base/` root refusal + ancestor/sidecar `lstatSync` + `.soleur/.gitignore` self-guard + `0700`/`0600`, `isBareGitRepo`, `resolveModelDir`, `SCOPE_PREFIXES`, `isIndexableKbRelativePath`, `collectIndexableMarkdownFiles`)
  - [ ] 1.3.2 Implement `plugins/soleur/lib/kb-semantic/store.mjs` (`chunkMarkdown`, `openStore` with `journal_mode=DELETE` + `secure_delete=ON` + `busy_timeout=5000` + `integrity_check` rebuild + derived-only schema + parameterized SQL, `syncCorpus` with SHA256 diff, scope-filtered deletion pruning, `maxBytes` cap)
  - [ ] 1.3.3 Implement `plugins/soleur/lib/kb-semantic/embedder.mjs` (`MODEL_MANIFEST` pinned SHA256s + `<=45 MiB` + MIT/Apache-2.0, `verifyModelDirIntegrity` with symlink refusal, lazy `await import("@huggingface/transformers")`, `HF_HUB_DISABLE_TELEMETRY=1`, `allowRemoteModels=false`, `useFSCache=false`, `dtype:"q8"`, `intraOpNumThreads<=2`, `maxConcurrent=1`, `dispose()`)
  - [ ] 1.3.4 Implement `plugins/soleur/lib/kb-semantic/search.mjs` (never-log-raw-query, FTS5 query sanitizer, `(id, embedding)` Float32 cosine projection, RRF `k=60`, strict vs graceful error split, structured `{ results, degraded, reason, warnings }`)
  - [ ] 1.3.5 Implement `plugins/soleur/lib/kb-semantic-cli.mjs` (`index`, `query`, `batch-bench`, `verify-weights`, `download-weights` with `ensureModelWeights()` HTTPS/allowlist/header-strip/temp-SHA256-rename)
  - [ ] 1.3.6 Implement `scripts/probe-kb-semantic-stage1.sh` (verifies `MODEL_MANIFEST` pins, `ADR-*-adopt-local-hybrid-kb-semantic-retrieval.md` glob, passing metrics JSON, and `:memory:` `node:sqlite` FTS5 when `node >= 22.13`, printing `kb_semantic_stage1=ok`)
- [ ] 1.4 Regenerate shard manifests and verify Phase 1 offline tests
  - [ ] 1.4.1 Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (updates `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`)
  - [ ] 1.4.2 Verify `bun test plugins/soleur/test/kb-semantic.test.ts`, `bash plugins/soleur/test/kb-semantic-guards.test.sh`, and `bash scripts/lint-orphan-test-suites.sh` pass offline

## Phase 2: Retrieval Bench Fixes & Empirical Stage 3 Gate

- [ ] 2.1 Update `scripts/learning-retrieval-bench.test.sh` (RED) and `scripts/learning-retrieval-bench.sh` (GREEN)
  - [ ] 2.1.1 Compute sorted corpus paths, deterministic `sha256(seed + rel_path)` `--sample 1500` query subset (unioning `FIXTURE_SEEDS`, searching FULL corpus), and full `CACHE_COVERAGE == 0` check BEFORE `phase0_cost_gate` and `WILL_NEED_API_KEY`; filter Phase 3 to selected queries
  - [ ] 2.1.2 Replace `O(N²)` `jq` `synced_to` slurp with `--slurpfile` temp-file lookup; wire `OUTPUT_DIR` and `--metrics-only` in Phase 5; reuse `--corpus-count-override`
  - [ ] 2.1.3 Wire `--hybrid` arm: force `NO_PARAPHRASE=1` for `kbsearch`, invoke `node --no-warnings=ExperimentalWarning plugins/soleur/lib/kb-semantic-cli.mjs batch-bench --strict-semantic` once via stdout-only capture, score through `rank_paths_min_rank`, preserve null ranks via `--argjson rank null`, emit `sampled_query_count`/`sample_seed`/`gap_hybrid_vs_grep`/`stage3_gate` (with 95% CI), and bump `ST_MIN_ASSERTIONS`
  - [ ] 2.1.4 Verify `bash scripts/learning-retrieval-bench.sh --self-test` and `bash scripts/learning-retrieval-bench.test.sh` pass
- [ ] 2.2 Run empirical Stage 3 retrieval bench gate
  - [ ] 2.2.1 Bootstrap pinned weights locally via `node plugins/soleur/lib/kb-semantic-cli.mjs download-weights` and verify with `verify-weights`
  - [ ] 2.2.2 Run `scripts/learning-retrieval-bench.sh --hybrid --sample 1500` (or warm `--cache-paraphrases`) over the full 3,398-file learnings corpus; tune RRF weights / fallback model if needed until `R@5(heavy, hybrid) >= 0.40`, `delta_identity > -0.02`, `delta_light > -0.02`, `gap_hybrid_vs_grep > 0`, and `degraded_count == 0`
  - [ ] 2.2.3 Commit sanitized metrics artifact `knowledge-base/project/learning-retrieval-metrics-2026-12-01.json`

## Phase 3: Lock ADR-337, C4 Diagrams & NFR-048

- [ ] 3.1 Re-verify next free ADR ordinal across all `refs/remotes/origin/*` (provisional `ADR-337`; sweep plan/tasks/ACs if shifted) and author `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` (`status: active`) covering all 5 `#4206` axes with Phase 2 numbers, clean-room provenance, zero runtime egress, `NOTICE`, Chapter V Hugging Face / mirror disclosure, Art. 6/17/30 boundary, derived-only schema, `#8624` LUKS + `GIT_DATA_STORE_ENABLED` worktree qualification, and Stage 2/3 roadmap
- [ ] 3.2 Update C4 diagrams and NFR register
  - [ ] 3.2.1 Edit `knowledge-base/engineering/architecture/diagrams/model.c4` (add `.soleur/cache/kb-semantic/` to `platform.plugin` write-surface description; add Stage-1 bench-gated `platform.plugin.kbSemantic` component + read-only `kbSemantic -> kb` edge) and `views.c4` (include `platform.plugin.kbSemantic` in `components` view)
  - [ ] 3.2.2 Regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh` and verify `bash plugins/soleur/test/c4-model-freshness.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh` pass
  - [ ] 3.2.3 Add `### NFR-048: Local Semantic Retrieval & Index Integrity` table to `knowledge-base/engineering/architecture/nfr-register.md`

## Phase 4: Follow-Up Tracking Issues & Final Verification

- [ ] 4.1 Verify GitHub labels via `gh label list` and file linked Stage 2 (`blocked-by #4206`) and Stage 3 (`blocked-by <Stage 2>`) issues in milestone `Post-MVP / Later` embedding all CPO, CMO, GDPR, and Architecture conditions
- [ ] 4.2 Run full Stage 1 verification suite (`kb-semantic.test.ts`, `kb-semantic-guards.test.sh`, `learning-retrieval-bench.test.sh`, `kb-caches-untracked.test.sh`, `kb-search-lockstep.test.sh`, `kb-search-support-path.test.sh`, `components.test.ts`, `c4-model-freshness.test.sh`, `c4-count-parity.test.sh`, `scripts/probe-kb-semantic-stage1.sh`, `lint-guard-contract.py`)
- [ ] 4.3 Run `soleur:gdpr-gate` work-exit pass and prepare PR `#13281` body (`Closes #4206`, `Ref #12525`, `Ref #1715`, clean-room & zero-egress summary)
