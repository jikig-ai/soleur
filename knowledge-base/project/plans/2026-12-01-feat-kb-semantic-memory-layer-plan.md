---
title: "feat(engineering): semantic memory layer over knowledge-base — Stage 1 ADR, shared local hybrid engine, and retrieval bench gate"
type: feat
date: 2026-12-01
slug: feat-kb-semantic-memory-layer
branch: feat-12525-kb-semantic-memory
issue: 12525
closes: [4206]
refs: [12525, 1715, 12533]
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# feat(engineering): Knowledge-Base Semantic Memory Layer — Stage 1 ADR, Shared Local Hybrid Engine & Bench Gate

## Enhancement Summary

**Deepened on:** 2026-12-01
**Sections enhanced:** Overview, Research Reconciliation, Proposed Solution, Technical Approach (Modules + Phases 1–4), Files to Edit, User-Brand Impact, Guard Contract (Guards 1–4), Scope Check, Acceptance Criteria, Test Scenarios, Risk Analysis & Mitigation (Precedent-Diff Gate §4.4), Future Considerations, and paired `tasks.md`
**Research & review agents used:** 5 parallel deepen-plan passes (Isolated Package & CI Researcher, Bench Integration & SQLite Researcher, Round-1 Implementation-Realism & Citation Auditor, Precedent-Diff & Security/Data-Integrity/Observability Reviewer, Performance/Retrieval/Test-Design Reviewer) + live `gh` issue/advisory/npm verification + `probe-verb-gate.sh` + `lint-guard-contract.py`

### Key Improvements

1. **Prevented 4 P0 CI failures before implementation:** Wired `plugins/soleur/lib/kb-semantic/package-lock.json` into `.github/workflows/ci.yml` `test-bun` (`npm ci --ignore-scripts` + cache path), `guards-ruleset` `lockfile-sync` (including `aggregate` `member lockfile-sync` for `lint-umbrella-aggregate.sh`), pinned exact `npm@11.21.1`, added the 4 missed lockfile census files (`assert-dependabot-drain.test.sh`, `lint-dual-lockfile.sh`, `lint-dual-lockfile.test.sh`, `adhoc-npm-install-pin-table.test.ts`), and bumped `sharp` to `>= 0.35.5`.
2. **Prevented live-corpus OOM/cap breach & recall regressions:** Live measurement of Soleur's 3,398 learnings (~20.1 MiB) and 4,649 active `--scope all` files (~42.0 MiB) proved `64 MiB` `maxBytes` would trip `E_INDEX_SIZE_CAP` during Phase 2; upgraded to `1,800/200` chunking with Chunk 0 frontmatter capture, 4-column standalone `chunks_fts(title, tags, headings, body)` (`porter unicode61`, weighted `bm25`, `OR`-joined capped top-32 informative tokens), `maxBytes = 256 MiB`, per-model `pooling: "cls"` (`bge-small-en-v1.5`) vs `"mean"` (`all-MiniLM-L6-v2`), length-sorted `batchSize = 16` document embedding, and bounded-LRU flat `Float32Array` matrix caching invalidated on `(PRAGMA data_version, localWriteCounter, scope, modelId)`.
3. **Closed security, SQLite, Check-10 bwrap & bench traps:** Applied repo atomic-write/TOCTOU precedents (`O_RDONLY | O_NOFOLLOW | O_NONBLOCK` + `fstatSync`, `O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW` + `fdatasyncSync`), `redirect: "manual"` + streaming byte-cap for `ensureModelWeights()`, `PRAGMA busy_timeout` ordering + `BEGIN IMMEDIATE` + `if (db.isTransaction) ROLLBACK` (`SQLITE_FULL` auto-rollback trap) + `Uint8Array` 4-byte alignment, `/usr/bin/python3` inside `scripts/probe-kb-semantic-stage1.sh` (bwrap `--tmpfs /home` safe), and fixed `learning-retrieval-bench.sh`'s `CACHE_COVERAGE` `null`/empty-corpus bugs while honoring all immutable cross-repo pins.

### New Considerations Discovered

- `onnxruntime-node@1.30.0` bundles all CPU native binaries inside its npm tarball (`postinstall` only fetches optional CUDA EP), and `sharp@0.35.x` has no `postinstall` (`optionalDependencies` only), confirming `npm ci --ignore-scripts` works cleanly with zero `postinstall`.
- `scripts/guard-vacuity-floor.test.sh` auto-enrolls `kb-semantic-guards.test.sh` (requiring strict ADR-193 call-site `CASES_RUN` + `passes + fails == CASES_RUN` + adjacent `MIN_CASES`), and `scripts/lint-trap-tempfile-ownership.py` enforces pre-helper `EXIT` trap registration and bans literal `/tmp`/`/var/tmp` `mktemp` base args.
- Live `gh` audit corrected 4 misattributed issue citations (`#7332`, `#12526`, `#12821`, `#9873`) and workflow site counts (`26` in `.github/workflows/`, `29` across all `*.yml`/`*.yaml`), and confirmed `nfr-register.md` requires updating `## Summary` totals (`48 → 49`) alongside adding `NFR-048`.

## Overview

Design and deliver **Stage 1** of Soleur's 100% local, zero-egress hybrid semantic retrieval layer over `knowledge-base/` using Node 22 `node:sqlite` FTS5 and quantized INT8 local ONNX embeddings (`<=45 MiB`, permissive license, SHA256-pinned) fused with Reciprocal Rank Fusion (RRF).

Per the approved brainstorm (`knowledge-base/project/brainstorms/2026-12-01-kb-semantic-memory-brainstorm.md`, **Approach A — Staged Shared Engine**) and `#4206`'s mandatory ADR-and-bench-before-runtime gate, this feature consolidates `#4206` (Stage 3 ADR-trigger), `#12525` (semantic memory + cross-run retrieval, clean-room re-implementation from HephaestusNG `#12533`), and `#1715` (KB search indexing) across three strictly gated PRs:

- **PR 1 (this PR `#13281`, Stage 1 — target of `#4206`):** Build the adapter-decoupled, pure-Node-22 local hybrid retrieval engine in **4 offline-core modules** (`plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs` with its own isolated `package.json`, `package-lock.json`, ADR-191 `.npmrc`, and `NOTICE` — never bloating root `package.json`) plus **1 separate CLI/downloader entrypoint** (`plugins/soleur/lib/kb-semantic-cli.mjs`), fix and wire `scripts/learning-retrieval-bench.sh` (`--hybrid` with `--strict-semantic`), empirically prove the Stage 3 retrieval gate (`R@5(heavy) >= 0.40`, `R@5(identity)` & `R@5(light)` delta `> -0.02`, `gap_hybrid_vs_grep > 0`, `degraded_count == 0`) over the full 3,398-file active learnings corpus (using warm cache or deterministic `--sample 1500` `< $5.00`), and then lock accepted `ADR-337` (provisional ordinal; verified free across all `refs/remotes/origin/*` on 2026-12-01 and re-verified before merge), C4 diagrams (`model.c4`, `views.c4`, `model.likec4.json`), and `nfr-register.md` (`NFR-048`) with the empirically verified model and parameters before any user-facing runtime surface changes.
- **PR 2 (Stage 2 — tracked follow-up issue in `Post-MVP / Later`, blocked by `#4206`):** Wire `kb-search --semantic`, bounded cross-run phase-boundary auto-injection (`brainstorm`/`plan`/`work`/`review` via `references/` extraction leaving `>=50 B` headroom in `skill-body-budget.json` and without emitting developer-register warnings to hosted Concierge users, plus `learnings-researcher`), standalone plugin dependency hydration (keyed on lockfile SHA256 like `copy_adapter.sh`), and register-strict atomic brand copy updates (`brand-guide.md:483` and `recruitment-messaging-templates.md:78` in Technical register; `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md:72` in plain General register).
- **PR 3 (Stage 3 — tracked follow-up issue in `Post-MVP / Later`, blocked by Stage 2; target of `#12525` and `#1715`):** Invisibly upgrade hosted Concierge and `/api/kb/search` (`apps/web-platform/Dockerfile` baked weights under `/usr/local/share/soleur/models/` above `BUILD_VERSION`, byte-identical parity-tested mirror of the **4 offline-core files only** — never `kb-semantic-cli.mjs` — under `apps/web-platform/lib/kb-semantic/`, `engines.node >= 22.13`, `sharp` dedupe verification against `assert-dependabot-drain.py`, Flagsmith dark-launch + `flip.sh` lockstep, debounced Sentry `reportSilentFallback`, non-blocking canary probe, `/mnt/data/workspaces` + `/var/lib/soleur/worktrees` coverage in `disk-monitor.sh`, Art. 30 / `docs/legal/` alignment with `#8624` LUKS wording, and 72h `class=OOM` soak follow-through enrollment).

## Research Reconciliation — Spec vs. Codebase

| Spec Claim (`spec.md`) | Codebase Reality (Verified in Worktree) | Plan Response |
|---|---|---|
| Active corpus is 14,650 total / 4,684 active / 3,397 active learnings | Actual worktree counts: **14,654** total `.md`, **4,688** active non-archive `.md`, **3,398** active learnings (`find knowledge-base -name '*.md'`). | Use live dynamic corpus counts in bench & ADR; never hardcode file counts. |
| "One shared Node 22 retrieval engine" + npm deps | Root `package.json` holds only 5 docs/lint devDeps (no `.npmrc`) and runs on 26 `.github/workflows/` `npm ci --ignore-scripts` sites (29 across all `*.yml`/`*.yaml`); `.claude-plugin/marketplace.json` distributes `./plugins/soleur` alone; `@huggingface/transformers@4.3.2` already exact-pins `onnxruntime-node@1.30.0` (301 MB unpacked, bundles CPU binaries so `postinstall` is CUDA-only) + `sharp@^0.35.4` (`GHSA-wq5f-xc86-pv6w` HIGH affects `<0.35.5`, no `postinstall`) + `onnxruntime-web`; adding `onnxruntime-node@^1.31.1` would double-install ~602 MB. Precedents: `plugins/soleur/skills/pencil-setup/scripts/{package.json,package-lock.json,.npmrc}`, commit `48a0c09199` (5th lockfile), and `plugins/soleur/lib/c4-canonical.mjs` + `c4-canonical-cli.mjs`. | Isolate `@huggingface/transformers` (no duplicate `onnxruntime-node`; ensure `sharp >= 0.35.5` for `dependency-review`) inside `plugins/soleur/lib/kb-semantic/{package.json,package-lock.json,.npmrc}` (ADR-191 `min-release-age=3`, generated with exact `npm@11.21.1` matching `ci.yml:980`, wired into `ci.yml` `guards-ruleset` `lockfile-sync` + `member lockfile-sync` at `:1130`, `test-bun` install/cache, `assert-dependabot-drain.py` + `.test.sh`, `lint-dual-lockfile.sh` + `.test.sh`, `adhoc-npm-install-pin-table.test.ts`, and `close-superseded-dependabot-prs.sh`), collapse offline core to 4 files (`paths`, `store`, `embedder`, `search`), place CLI + weight downloader separately in `plugins/soleur/lib/kb-semantic-cli.mjs`, and classify `ERR_MODULE_NOT_FOUND` cleanly. |
| Stage 1 plugs retriever into `scripts/learning-retrieval-bench.sh` Phase 3 | `phase0_cost_gate` (`:1561`) and `WILL_NEED_API_KEY` (`:1579`) run before `PARAPHRASE_CACHE_HIT` (`:1638`), rejecting `N=3398` (`$9.34 > $5.00`) even on warm cache; `:1641` `select(.light != "" and .heavy != "")` passes `null` and empty corpus yields vacuous `0`; Phase 3 (`:1693`) runs `O(N²)` `jq` slurp (argv `--argjson` hits `#6736` `MAX_ARG_STRLEN`); `kbsearch_rank` (`:652`) fires Stage 2 Haiku calls if `ANTHROPIC_API_KEY` is set; Phase 5 ignores `OUTPUT_DIR` (`:83`) and writes a hardcoded `#4043` learning file; `:1829` expects the 7 `FIXTURE_SEEDS` in `$RANKS_NDJSON`; `:88,122,1555` already provides `--corpus-count-override <N>`. | Compute sorted corpus + single-pass `python3`/`node` deterministic `sha256(seed+"\n"+path)` `--sample 1500` (`~$4.13 < $5.00`, unioning present `FIXTURE_SEEDS` up to exact `min(K, N)`, subsetting ONLY evaluated queries against the FULL 3,398-file indexed corpus) + non-vacuous type-checked cache coverage BEFORE `phase0_cost_gate` (preserving `refuse_malformed_api_key` before Phase 1); filter Phase 3 to selected queries; force `NO_PARAPHRASE=1` under `--hybrid` in main driver (after `self_test`); spool `synced_to` map via `--slurpfile` (`\| add // {}`); reuse `--corpus-count-override`; apply `rank_paths_min_rank` to `batch-bench --strict-semantic` output; wire `OUTPUT_DIR` + `--metrics-only` + `schema: 3` (all 19 `schema: 2` keys intact) + Wilson 95% CI. |
| `scripts/test-all.sh` registration & CI shard environment | `scripts/test-all.sh` auto-discovers `plugins/soleur/test/*.test.sh` (`:97, :7718`) into `test-scripts` (NO `npm ci` and NO `actions/setup-node` — pinned by `scripts-shard-totality-mutations.sh:717-726`; stock `ubuntu-24.04` Node is `>=22.22.3`) and `plugins/soleur/test/*.test.ts` via `bun test` (`:7567`) into `test-bun` (HAS Node 22 + root `npm ci`, **NOT** `plugins/soleur/lib/kb-semantic/node_modules`). Adding a `.test.sh` requires regenerating BOTH `scripts/suite-shard-legs.tsv` AND `scripts/suite-durations.tsv`. | Do NOT add duplicate `run_suite` lines in `scripts/test-all.sh` and do NOT add `setup-node` to `test-scripts`; add cached `npm ci --ignore-scripts` (`working-directory: plugins/soleur/lib/kb-semantic`) to `test-bun` in `.github/workflows/ci.yml`; regenerate `scripts/suite-shard-legs.tsv` + `scripts/suite-durations.tsv`; keep `embedder.mjs` `@huggingface/transformers` import strictly lazy (`await import`); keep `kb-semantic-guards.test.sh` zero-`node_modules` (`node:sqlite` + pure `.mjs` guards, ADR-193 vacuity-floor compliant) while running live `@huggingface/transformers` embedder/egress-spy tests in `kb-semantic.test.ts` (under `test-bun`). |
| Copy `ensure-kb-index.sh` bare-root skip & ADR-174 exclusions | `ensure-kb-index.sh:134` skips ANY non-git directory (`is-inside-work-tree != true`), breaking plain temp fixtures; `generate-kb-index.sh:105` also excludes basename `INDEX.md`; `learning-retrieval-bench.sh:390` expects workspace-root-relative POSIX paths (`knowledge-base/...`); external customer repos do not have `.soleur/` in root `.gitignore`. | Skip ONLY bare/non-worktree git repos (`is-bare-repository == true` or inside `.git`, stripping `GIT_DIR`/`GIT_WORK_TREE`); exclude `INDEX.md` alongside `archive/` and flat `specs/<feat>/*`; return workspace-root-relative POSIX paths; fail closed if `workspaceRoot` path segments include `knowledge-base`; self-write `.soleur/.gitignore` (`*\n`, `O_CREAT \| O_EXCL \| O_NOFOLLOW` `0o600` + `fdatasyncSync`). |
| C4 validation & `nfr-register.md` structure | `apps/web-platform/test/c4-code-syntax.test.ts` and `c4-render.test.ts` test CodeMirror/mocked render, not `.c4` files — the real gate is `plugins/soleur/test/c4-model-freshness.test.sh` + `c4-count-parity.test.sh`. `nfr-register.md` highest ordinal is `NFR-047` (`:577`), followed by `## Data Quality` (`:588-624`) and a `## Summary` rollup table (`:627-640`, Total `48`). | Verify C4 via `plugins/soleur/test/c4-model-freshness.test.sh` + `c4-count-parity.test.sh`; add `### NFR-048: Local Semantic Retrieval & Index Integrity` under `## Data Quality` matching the exact table schema, AND update `## Summary` totals (`48 → 49`) + `**Last updated:** 2026-12-01`. |
| `kb-search` + phase hooks (FR4) & hosted `.dockerignore` | `skill-body-budget.json` leaves **11 B** (`plan`), **10 B** (`review`), **36 B** (`work`), **261 B** (`brainstorm`), while merge-queue requires `>=50 B` spare, and `references/*.md` must avoid loader-token links (`apps/web-platform/test/plugin-root-anchoring.test.ts` W4a/W4b). `apps/web-platform/.dockerignore:247-260` strips `*.mjs` from `_plugin-vendored/` (so hosted Concierge would hit `ENOENT` in Stage 2 until allowlisted). | Recorded in Stage 2/3 blueprints: `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` (no loader-token links), `>=50 B` spare per lifecycle `SKILL.md`, `kb-search` `description:` unchanged (22 words against `2,469/2,490`), and explicit Stage 2→3 hosted Concierge `.dockerignore`/`ENOENT` handling. |
| Provisional ADR ordinal | `origin/main` ends at `ADR-332`, and scanning ALL `refs/remotes/origin/*` shows `ADR-333`, `ADR-334`, `ADR-335`, and `ADR-336` are ALREADY claimed on pushed branches. | Claim **`ADR-337`** provisionally and re-verify across all `refs/remotes/origin/*` before creating the file and before merge; health probe globs `ADR-*-adopt-local-hybrid-kb-semantic-retrieval.md` rather than hardcoding an ordinal. |

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs (verified live via `gh`):** `#12525` (OPEN, 0 closing PRs), `#4206` (OPEN, 0 closing PRs — ADR-trigger requiring `/soleur:architecture create 'Adopt embeddings-based KB retrieval'` + bench gate before implementation ships), `#1715` (OPEN, 0 closing PRs — >500-file / >500ms triggers exceeded), parent epic `#12533` (OPEN). Draft PR `#13281` is OPEN on this branch (`feat-12525-kb-semantic-memory`).
- **Collision pre-check (`collision-precheck.sh`):** Open PR `#13281` matched `#12525` (our own draft PR). Foreign process `test-all.sh` (PIDs `1199210, 1199212, 1771709`) running in unrelated worktree `.worktrees/feat-one-shot-inngest-cli-pin-bump-v1-53-0` — zero file overlap.
- **Cited files on `origin/main`:** All 15 cited files confirmed present (`scripts/learning-retrieval-bench.sh`, `plugins/soleur/skills/kb-search/SKILL.md`, `apps/web-platform/app/api/kb/search/route.ts`, `apps/web-platform/server/kb-reader.ts`, `apps/web-platform/Dockerfile`, `apps/web-platform/infra/disk-monitor.sh`, `knowledge-base/marketing/brand-guide.md:483`, `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md:72`, `knowledge-base/marketing/recruitment-messaging-templates.md:78`, `plugins/soleur/test/{kb-caches-untracked,kb-search-lockstep,kb-search-support-path}.test.sh`, `plugins/soleur/test/components.test.ts`, `apps/web-platform/server/{session-sync,account-delete}.ts`).
- **ADR corpus & ordinals:** Latest ADR on `origin/main` is `ADR-332-cross-harness-agent-liveness.md`; full `refs/remotes/origin/*` scan confirmed `ADR-333`..`ADR-336` are claimed on pushed branches (`feat-12528-*`, `fix2-closing-summary-*`, `fix2-ship-local-merge-*`, `fix2-formatter-linter-*`), so provisional next ordinal is **`ADR-337`** (re-verified before creation & merge). No existing ADR rejects local SQLite FTS5 + quantized ONNX embeddings. Governing ADRs confirmed: `ADR-052`, `ADR-062`, `ADR-075`, `ADR-140`, `ADR-174`, `ADR-191`, `ADR-235`, `ADR-254`, `ADR-300`.
- **Runtime & corpus baseline (Phase 0.6c):** `.nvmrc` = `22`, `apps/web-platform/Dockerfile` = `node:22-slim` (22.23.4, unflagged `node:sqlite` >=22.13), local `node` confirms `node:sqlite` (`DatabaseSync`) with `FTS5` virtual tables works cleanly; Bun 1.4.x also supports `node:sqlite` + FTS5. Live worktree counts: **14,654** total `.md`, **4,688** active non-archive `.md`, **3,398** active learnings.
- **Functional overlap & stack checks (Phase 1.5 / 1.5b):** No uncovered external language stacks. Community registry search surfaced one unverified item (`ruflo-rag-memory`, `hasVerifiedOwner: false`, requires `ruflo-core` + AgentDB) and zero Anthropic-official local KB-memory skills — no community overlap adopted.

### Property List & Cut List (Phase 0.6b — Mechanism Minimality Gate)

#### Property List

- **P1 (ADR + Empirical Bench Gate, `#4206`):** An accepted ADR evaluates embedding provider, storage substrate, refresh cadence, bench gate, migration path, and Stage 2 paraphrase disposition, and `scripts/learning-retrieval-bench.sh` proves `R@5(heavy) >= 0.40`, `R@5(identity)` & `R@5(light)` delta `> -0.02` vs Stage 1 baseline, and `gap_hybrid_vs_grep > 0` before semantic retrieval ships to users.
- **P2 (Local Hybrid Semantic Recall, `#12525`):** Queries phrased in different vocabulary retrieve relevant active non-archive KB Markdown files with zero outbound runtime network egress, keeping Markdown canonical and derived indexes untracked/disposable per workspace (ADR-235).
- **P3 (CLI Semantic Interface, `#12525`):** Users/agents can invoke `kb-search --semantic` with scope filtering while keeping `kb-search`'s 22-word `description:`, Bash-free Support persona, never-log-raw-query guard, and visible fallback notice.
- **P4 (Cross-Run Phase-Boundary Recall, `#12525`):** `brainstorm`, `plan`, `work`, `review`, and `learnings-researcher` receive bounded top-K semantic recall at phase entry without blocking on missing/corrupt indexes or violating `skill-body-budget.json`.
- **P5 (Fast Invisible Hosted Search, `#1715` + `#12525`):** Hosted `/api/kb/search` and Concierge run offline hybrid retrieval behind Flagsmith dark-launch with zero `SearchOverlay` UI changes, per-workspace cache isolation outside `$HOME`, Art. 17 erasure inheritance, and ADR-062 RAM safety.
- **P6 (Truthful Brand Claims, CMO/CLO):** Public "no embeddings" claims (`brand-guide.md:483`, `2026-05-12-company-as-a-service-platform.md:72`) are qualified atomically with user-facing release.

#### Cut List

- **Remote cloud embeddings + Supabase `pgvector` (closed draft PR `#4212`)** → P2/P5 → **CUT**: violates zero-egress Concierge (ADR-052), lacks OpenAI DPA, pulls in RLS/DSAR lockstep; covered cleanly by local ONNX + `node:sqlite`.
- **Adding `@huggingface/transformers` + duplicate `onnxruntime-node@^1.31.1` to root `package.json`** → P1/P2 deps → **CUT (Plan Review P0)**: would force ~602–760 MB of native/WASM deps onto 26 `.github/workflows/` root `npm ci --ignore-scripts` CI/docs sites and break standalone plugin installs; isolated inside `plugins/soleur/lib/kb-semantic/{package.json,package-lock.json,.npmrc}` declaring ONLY `@huggingface/transformers`.
- **Separate `manifest.mjs`, `chunker.mjs`, and `model-loader.mjs` files** → P1/P2 modularity → **CUT (Plan Review Taste — Approved)**: inlined into `embedder.mjs`, `store.mjs`, and `kb-semantic-cli.mjs` respectively, yielding **4 offline-core files** (`paths.mjs`, `store.mjs`, `embedder.mjs`, `search.mjs`) + **1 CLI file** (`kb-semantic-cli.mjs`), minimizing the Stage 3 byte-identical mirror surface and keeping the downloader strictly outside the offline core directory.
- **Unused `search.mjs › isSensitiveQuery()` + 3rd regex copy in Stage 1** → P3 → **CUT (Plan Review mechanical)**: zero Stage 1 callers because `never-log-raw-query` + zero runtime egress + derived-only SQLite schema unconditionally protect 100% of queries.
- **Redundant `BENCH_ALLOW_SMALL_CORPUS=1` env var** → Guard 4/AT5 → **CUT (Plan Review mechanical)**: `scripts/learning-retrieval-bench.sh:88,122,1555` already ships `--corpus-count-override <N>`.
- **New standalone `kb-semantic-search` skill** → P3 → **CUT**: `SKILL_DESCRIPTION_WORD_BUDGET` sits at `2,469 / 2,490` (1 net word after `compound-promote`'s 20-word reserve); extending `kb-search/SKILL.md` body prose covers P3 at 0 description words.
- **Native `better-sqlite3` / `sqlite-vec` C++ SQLite extension** → P2 → **CUT**: Node 22 built-in `node:sqlite` (`DatabaseSync`) provides FTS5 natively, and exact Float32 cosine scan over ~5k–15k 384-dim vectors (projecting only `(id, embedding)`) takes <5 ms with zero native SQLite ABI build fragility.
- **Custom int8 *output* embedding quantization** → P2 storage → **CUT**: Model weights stay INT8-quantized ONNX (`<=45 MiB`), while stored 384-dim L2-normalized vectors in SQLite use native `Float32Array` (1,536 B/chunk ≈ 21 MB for ~14.2k learning chunks / ~44 MB for ~29.8k `--scope all` chunks at `1,800/200` chunking, comfortably under the `256 MiB` index cap).
- **SQLite WAL mode (`journal_mode = WAL`) in Stage 1** → P2 durability → **CUT**: `PRAGMA journal_mode = DELETE` + `PRAGMA secure_delete = ON` + `PRAGMA busy_timeout = 5000` eliminates lingering `-wal`/`-shm` sidecars while remaining safe for future concurrent readers/writers.
- **Background file-watcher daemon / `npm prepare` embedding** → P2 freshness → **CUT**: lazy content-hash incremental refresh on read gives deterministic freshness with zero idle RAM on `web-1` and zero `npm prepare` latency.
- **Custom `deleteSemanticCache()` hook in `account-delete.ts`** → P5 whole-workspace erasure → **CUT**: `apps/web-platform/server/account-delete.ts:264` -> `server/workspace.ts:344-471` runs `rm -rf -- <workspacePath>` and `orphan-reaper.sh` reaps `*.orphaned-*` (while single-file deletion/archival is handled by `store.mjs` `PRAGMA secure_delete = ON` + `syncCorpus()` deletion pruning).
- **Root npm `"workspaces"` migration** → P2/P5 sharing → **CUT**: repo uses the byte-identical parity-tested mirror pattern (`plugins/soleur/lib/c4-canonical.mjs` -> `apps/web-platform/lib/c4-canonical.mjs`); separating `kb-semantic-cli.mjs` from the 4-file offline core lets Stage 3 mirror ONLY the 4 core files into `apps/web-platform/lib/kb-semantic/`.

### Local Codebase & Conventions Findings

- **Isolated plugin package precedent (`plugins/soleur/skills/pencil-setup/scripts/`):** Uses dedicated `package.json`, `package-lock.json`, `.npmrc` (`min-release-age=3` per ADR-191), wired into `.github/workflows/ci.yml` (`lockfile-sync`), `scripts/assert-dependabot-drain.py`, and `scripts/close-superseded-dependabot-prs.sh`.
- **Bench (`scripts/learning-retrieval-bench.sh`):** `COST_CEILING_USD=5.00` (`:70-103`), `--corpus-count-override` (`:88,122,1555`), `ST_MIN_ASSERTIONS=178` (`:1534`), `FIXTURE_SEEDS` (`:1829`), test suite registered in `scripts/test-all.sh:7266`, `learning-retrieval-bench.test.sh:97` tests under `WEIRD_TMP` with `env -i`.
- **KB caches & lockstep:** `.gitignore:77` ignores `.soleur/`; `emit-decision.sh:116` self-writes `.soleur/.gitignore` (`*\n`) for external customer repos. `generate-kb-index.sh:102-109` implements ADR-174 exclusions (including `-not -name 'INDEX.md'`). `kb-search-lockstep.test.sh:6-29` pins `stage-2-paraphrase-union-v1` and `SENSITIVE_QUERY_REGEX`. `kb-caches-untracked.test.sh:47-55` pins `EXPECTED_N=5`.
- **C4 model (`knowledge-base/engineering/architecture/diagrams/{spec,model,views}.c4`):** Read all three files in full; `plugins/soleur/test/c4-count-parity.test.sh` passes (`13/13`); freshness verified by `plugins/soleur/test/c4-model-freshness.test.sh`.

### Applicable Institutional Learnings & Open Patterns

- `knowledge-base/project/learnings/2026-05-19-retrieval-diagnostic-findings.md` & `2026-05-20-retrieval-diagnostic-findings.md`: Stage 1 `R@5(heavy)=0.2947`, Stage 2 regressed to `0.2709` (`gap_skill_roi=-0.0258`); never drop null ranks (`--argjson rank null`); directory-prefix pathspec; exclude bench diagnostic outputs.
- `knowledge-base/project/learnings/2026-05-19-cache-llm-outputs-flag-for-rerunnable-benches.md`: Use `--cache-paraphrases` for `$0` reruns.
- `knowledge-base/project/learnings/2026-08-03-tool-doc-support-is-a-claim-about-its-extractor.md`: Learnings corpus is ~92% prose with generic headings (`## Problem` ×1,868, `## Solution` ×1,644).
- `knowledge-base/project/learnings/workflow-patterns/2026-12-01-brainstorm-hosted-pivot-coo-reassessment-ram-and-luks-gaps.md`: ADR-062 RAM caps (`4096m`/`1536m`), Dockerfile `CACHE-ORDERING INVARIANT`, `/mnt/data/workspaces` `disk-monitor.sh` gap.
- Open patterns in `knowledge-base/project/patterns/` (all 7 `required_reading: false`; 4 directly apply): `guard-pins-artifact-not-wiring.md`, `instrument-answers-instead-of-failing.md`, `fixture-cannot-distinguish-the-cases-it-claims.md`, `failure-signal-never-reaches-a-human.md`.

### External Research Findings (Phase 1.6b)

- **NPM runtime packages (verified live via `npm view`):** `@huggingface/transformers@4.3.2` (**Apache-2.0**, pins exact `onnxruntime-node@1.30.0` MIT [301 MB unpacked, declares `postinstall`], `onnxruntime-web`, `sharp@^0.35.4`). Must verify execution after `npm ci --ignore-scripts` and `dependency-review` license/CVE pass in Phase 1.
- **Offline enforcement in Transformers.js v4:** Set `process.env.HF_HUB_DISABLE_TELEMETRY = "1"`, `env.allowRemoteModels = false`, `env.allowLocalModels = true`, `env.useFSCache = false`, `env.useBrowserCache = false`, `env.localModelPath = modelDir`, `env.cacheDir = modelDir`, and pass `{ dtype: "q8", local_files_only: true }` with directory layout `<modelDir>/<modelId>/...` (verifying live in Phase 1 that `onnx/model_quantized.onnx` + tokenizer/config JSONs satisfy offline load completely).
- **Candidate quantized INT8 384-dim models (`<=45 MiB`, permissive):**
  - `Xenova/bge-small-en-v1.5` (INT8 ONNX `onnx/model_quantized.onnx`): **~32–34 MB**, 33.4M params, 384-dim, **MIT** license (asymmetric query prefix `"Represent this sentence for searching relevant passages: "`).
  - `Xenova/all-MiniLM-L6-v2` (INT8 ONNX `onnx/model_quantized.onnx`): **~22–23 MB**, 22.7M params, 384-dim, **Apache-2.0** license (fallback candidate if empirical bench prefers it).

## Problem Statement

Soleur's knowledge base has grown to **14,654 Markdown files** (**4,688 active non-archive files**, including **3,398 active learnings**), yet every retrieval surface remains lexical-only:

1. **Structural heavy-paraphrase ceiling (`#4206`):** Stage 1 `kb-search` achieved `R@5(heavy) = 0.2947` (bare grep parity) and Stage 2 LLM paraphrase pre-pass regressed to `0.2709` (`gap_skill_roi = -0.0258`, `learning-retrieval-metrics-2026-05-20.json`). Graphify heading/link extraction was falsified in PR `#7205` because ~92% of the corpus is prose under generic headings.
2. **No cross-run semantic recall (`#12525`):** Agents starting `brainstorm`, `plan`, `work`, or `review` miss prior learnings and ADRs phrased in different vocabulary.
3. **Uncached hosted search latency (`#1715`):** `/api/kb/search` walks the full KB tree uncached (~840 ms on Soleur's corpus), exceeding `#1715`'s 500-file / 500 ms triggers.
4. **Hard governance gate (`#4206` + Brainstorm Approach A):** Before exposing embeddings to CLI users, hosted founders, or public marketing copy, we must empirically prove heavy-paraphrase lift (`R@5(heavy) >= 0.40`) without regressing identity/light recall (`> -0.02`) on `scripts/learning-retrieval-bench.sh` and record the resulting decision in an accepted ADR.

## Proposed Solution

Deliver **Stage 1** in PR `#13281` (resolving `#4206` and laying the empirically validated, adapter-decoupled engine for Stage 2 and Stage 3), ordered **build → measure → lock ADR/C4** so empirical bench results inform `ADR-337` before it is finalized:

1. **Build the adapter-decoupled pure-Node-22 hybrid retrieval engine in 4 offline-core modules (`plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs`) + 1 separate CLI/downloader (`plugins/soleur/lib/kb-semantic-cli.mjs`):**
   - Isolated dependency manifest at `plugins/soleur/lib/kb-semantic/{package.json,package-lock.json,.npmrc,NOTICE}` declaring ONLY `@huggingface/transformers` (`^4.3.2`, Apache-2.0; ADR-191 `min-release-age=3`), leaving root `package.json` untouched; `embedder.mjs` lazy-imports `@huggingface/transformers` (`await import(...)`) so pure-Node/FTS5/guard paths run with zero `node_modules`.
   - The 4 offline-core modules take explicit injected `{ workspaceRoot, modelDir, onWarning }` boundaries and NEVER write to `process.stdout`, read `$HOME`, or make outbound HTTP requests. The CLI & explicit downloader live separately in `plugins/soleur/lib/kb-semantic-cli.mjs` (outside the Stage 3 mirror allowlist).
   - `node:sqlite` (`DatabaseSync`, Node `>=22.13`) with `PRAGMA journal_mode = DELETE`, `PRAGMA secure_delete = ON`, `PRAGMA busy_timeout = 5000`, and parameterized queries (`AP-020`): FTS5 BM25 lexical index + normalized `Float32Array` 384-dim embeddings in SQLite BLOBs, exact JS dot-product cosine scan projecting only `(id, embedding)` before fetching winning chunk text, and RRF (`k = 60`, tuned in Phase 2) with doc-level max-chunk aggregation.
   - Strict containment & privacy: `<workspace>/.soleur/cache/kb-semantic/index.sqlite` (`0700` dir / `0600` file) with self-written `.soleur/.gitignore` (`*\n`, refusing symlinks, matching `emit-decision.sh:116`), fail-closed refusal if `workspaceRoot` is `knowledge-base/` (`E_INVALID_WORKSPACE_ROOT`), symlink refusal across all ancestor dirs + DB/sidecars + scanned `.md` files + `modelDir`, bare-git-repo skip (while permitting plain non-git fixture dirs), derived-only schema (zero queries/`user_id`/history in SQLite), and **never-log-raw-query** invariant across all warnings and thrown errors.
   - Strict `modelDir` resolution & error-policy split:
     - `modelDir` resolution order (zero `$HOME`): `--model-dir` → `SOLEUR_KB_SEMANTIC_MODEL_DIR` → `/usr/local/share/soleur/models` (if present) → `E_OFFLINE_MODEL_MISSING`.
     - `E_OFFLINE_MODEL_MISSING` and `ERR_MODULE_NOT_FOUND` (unbootstrapped workstation) → `search.mjs` degrades to FTS5 lexical fallback with structured `{ degraded: true, reason, warnings }` (human `kb-semantic-cli.mjs query` prints `kb-semantic: WARN ...` to stdout, exit 0; `--json`/`batch-bench` return strict JSON with `degraded: true`), EXCEPT under `--strict-semantic` (used by `batch-bench` and `verify-weights`) where missing weights or missing runtime deps ALWAYS exit non-zero.
     - `E_WEIGHT_SHA256_MISMATCH`, `E_SYMLINK_REFUSED`, `E_OUTSIDE_WORKSPACE`, `E_INVALID_WORKSPACE_ROOT` → ALWAYS fail loud (non-zero exit) across ALL entrypoints.
2. **Fix & extend `scripts/learning-retrieval-bench.sh` and empirically prove the Stage 3 gate:**
   - Compute sorted corpus + deterministic `sha256(seed + rel_path)` `--sample 1500` query subset (`~$4.13 < $5.00` ceiling, always unioning the 7 `FIXTURE_SEEDS`, subsetting ONLY evaluated queries against the **FULL** 3,398-file indexed corpus; `$0.00` if a warm full-coverage `--cache-paraphrases` file is supplied) and verify `CACHE_COVERAGE == 0` BEFORE `phase0_cost_gate` and `WILL_NEED_API_KEY`; filter Phase 3 to the selected query set (blocking superset cache bleed).
   - Replace `O(N²)` `synced_to` `jq` slurp with a temp-file `--slurpfile` map (`#6736`); reuse existing `--corpus-count-override`; wire `OUTPUT_DIR` + `--metrics-only` in Phase 5; force `NO_PARAPHRASE=1` for `kbsearch` under `--hybrid`; invoke `node --no-warnings=ExperimentalWarning plugins/soleur/lib/kb-semantic-cli.mjs batch-bench --strict-semantic` once via stdout-only capture and score top-20 paths through `rank_paths_min_rank`.
   - Prove `R@5(heavy, hybrid) >= 0.40`, `R@5(identity)` & `R@5(light)` deltas `> -0.02` vs same-run Stage 1 `kbsearch` baseline, `gap_hybrid_vs_grep > 0`, and `degraded_count == 0`, recording `sampled_query_count`, `sample_seed`, and 95% confidence bound in `knowledge-base/project/learning-retrieval-metrics-2026-12-01.json`.
3. **Lock `ADR-337` (provisional), C4 views, `NOTICE`, and `NFR-048`** with the empirically proven model, chunk/RRF parameters, bench numbers, clean-room provenance, Chapter V Hugging Face / mirror disclosure, Art. 6/17/30 boundary, `#8624` LUKS + `GIT_DATA_STORE_ENABLED` worktree qualification, and Stage 2/3 roadmap.
4. **File gated Stage 2 & Stage 3 follow-up issues** in `Post-MVP / Later` (`blocked-by #4206`), keeping `#12525` and `#1715` open.

## Technical Approach

### Architecture

```mermaid
flowchart LR
  KB["knowledge-base/*.md\n(canonical git-tracked)"] --> Scanner["paths.mjs\n(ADR-174/300 + INDEX.md filter +\nsymlink/realpath/kbRoot guard)"]
  Scanner --> Store["store.mjs\n(CRLF-safe chunker + SHA256 diff,\nsecure_delete=ON, journal=DELETE,\nbusy_timeout=5000, FTS5 + Float32 BLOB)"]
  Store --> Embedder["embedder.mjs\n(pinned SHA256 manifest + lazy ONNX q8 <=45 MiB,\nallowRemoteModels=false, useFSCache=false, threads<=2)"]
  Store --> RRF["search.mjs\n(sanitized FTS5 + (id,embedding) cosine scan,\nRRF k=60, never-log-raw-query)"]
  Embedder --> RRF
  RRF --> Bench["Stage 1: kb-semantic-cli.mjs\n(batch-bench --strict-semantic +\nexplicit HTTPS weight downloader)"]
  RRF -.-> CLI["Stage 2 (PR 2): kb-search --semantic\n+ phase hooks"]
  RRF -.-> Hosted["Stage 3 (PR 3): /api/kb/search\n(4-file offline-core mirror + Flagsmith + Sentry)"]
```

### Key Module Layout (4 Offline-Core Modules + 1 CLI/Downloader + Isolated Manifest)

- **Isolated package manifest (`plugins/soleur/lib/kb-semantic/`):** `package.json` (`"name": "kb-semantic"`, `"private": true`, `"type": "module"`, declaring ONLY `"@huggingface/transformers": "^4.3.2"` plus `"overrides": { "sharp": "^0.35.5" }` if needed to clear HIGH advisory `GHSA-wq5f-xc86-pv6w`), `package-lock.json` (generated with exact `npx --yes npm@11.21.1 install --package-lock-only` matching `ci.yml:980` under `.npmrc`), `.npmrc` (`min-release-age=3`, copied verbatim from `plugins/soleur/skills/pencil-setup/scripts/.npmrc`), and `NOTICE` (permissive license attribution for Apache-2.0/MIT runtime & model weights, deliberately outside `plugins/soleur/skills/*/NOTICE`). Wired into `.github/workflows/ci.yml` (`guards-ruleset` `lockfile-sync` + `:1009` + `:1130` `member lockfile-sync`, AND `test-bun` `cache-dependency-path` + `npm ci --ignore-scripts`), `scripts/assert-dependabot-drain.py` (`MIN_LOCKS = 6`) + `scripts/assert-dependabot-drain.test.sh`, `scripts/lint-dual-lockfile.sh` (`MIN_PACKAGE_LOCK_DIRS=6`) + `scripts/lint-dual-lockfile.test.sh`, `apps/web-platform/test/adhoc-npm-install-pin-table.test.ts`, and `scripts/close-superseded-dependabot-prs.sh`.
- **Offline core (`plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs` — Stage 3 mirror allowlist, ZERO CLI/HTTP code):**
  1. **`paths.mjs`**: Security & scope boundary:
     - `resolveCachePaths(workspaceRoot)`: resolves `realpathSync(workspaceRoot)`, fails closed with `E_INVALID_WORKSPACE_ROOT` if any path segment of `realRoot` equals `"knowledge-base"` (`realRoot.split(path.sep).includes("knowledge-base")`, not substring match); detects bare/non-worktree git repos (`isBareGitRepo(workspaceRoot)` stripping `GIT_DIR`/`GIT_WORK_TREE` and catching `ENOENT` if `git` is absent, returning `{ skipped: true, reason: "bare_repo" }` while permitting plain non-git directories); checks containment via `realTarget === realRoot || realTarget.startsWith(realRoot + path.sep)` (`apps/web-platform/server/sandbox.ts:160-163`), checks `lstatSync` on every ancestor inside `workspaceRoot` (`.soleur`, `.soleur/.gitignore`, `.soleur/cache`, `.soleur/cache/kb-semantic`) and `index.sqlite` / `-wal` / `-shm` / `-journal` throwing `E_SYMLINK_REFUSED` or `E_OUTSIDE_WORKSPACE`; self-writes `.soleur/.gitignore` (`*\n`) via `openSync(O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)` + `fdatasyncSync` (handling `EEXIST` by asserting non-symlink regular file); enforces `0700` dir and pre-creates non-existent `index.sqlite` via `O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW` (`0o600`) before `DatabaseSync`.
     - `resolveModelDir(explicitDir)`: deterministic non-`$HOME` resolution (`explicitDir` → `process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR` → `/usr/local/share/soleur/models` if existing non-symlink dir → `null` yielding `E_OFFLINE_MODEL_MISSING`).
     - `SCOPE_PREFIXES`: locked map `learnings -> "knowledge-base/project/learnings/"`, `adrs -> "knowledge-base/engineering/architecture/decisions/"`, `specs -> "knowledge-base/project/specs/"`, `all -> "knowledge-base/"` (unknown scope fails closed).
     - `isIndexableKbRelativePath(relPath, scope)`, `collectIndexableMarkdownFiles(workspaceRoot, scope)`, & `readFileNoFollow(absPath)`: enforces scope prefix, `.md`, excludes `**/archive/**`, basename `INDEX.md` (`generate-kb-index.sh:105`), and flat `project/specs/<feature>/*` scratch files while retaining `spec.md`, `tasks.md`, and nested subdirs; reads files via `openSync(p, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)` + `fstatSync(fd)` (`isFile()`) + fd-read (`ELOOP`/`EMLINK` → `E_SYMLINK_REFUSED`, matching `apps/web-platform/server/kb-reader.ts:293-322`); returns sorted workspace-root-relative POSIX paths (`knowledge-base/...`).
  2. **`store.mjs`** *(includes exported pure `chunkMarkdown()` & bounded vector cache)*:
     - `chunkMarkdown(content)`: normalizes `\r\n` → `\n`; parses YAML frontmatter strictly from line 1 `---` to first closing `---` (ignoring mid-body `---` rules and tagged ```` ```yaml ```` fences without eval); extracts `title`, `tags`, `category`/`module`, and `description`/`symptoms`/`root_cause` into Chunk 0 (preventing `identity` query misses when bench queries come from frontmatter `description:`); splits Markdown prose into deterministic **~1,800-char chunks with 200-char overlap** (~450 tokens, safely inside BGE's 512-token window), prepending title + active heading breadcrumb.
     - `openStore()` / `syncCorpus()`: `node:sqlite` (`DatabaseSync`, Node `>=22.13`) setting **`PRAGMA busy_timeout = 5000;` FIRST** (before any write-lock PRAGMA), then `PRAGMA auto_vacuum = INCREMENTAL;` (before first `CREATE TABLE`), `PRAGMA journal_mode = DELETE;`, `PRAGMA secure_delete = ON;`, and `PRAGMA max_page_count = Math.floor(maxBytes / pageSize);` (`default maxBytes = 256 * 1024 * 1024` — ~2× headroom over Soleur's ~128 MiB `--scope all` index, overrideable for `EC5`). Strictly parameterized SQL (`AP-020`). Derived-only schema (`meta`, `documents`, `chunks`, and standalone 4-column `chunks_fts(title, tags, headings, body)` using `tokenize='porter unicode61 remove_diacritics 2'` synchronized explicitly inside the same `BEGIN IMMEDIATE` transaction as `chunks` to prevent external-content FTS5 ghost-hit / `SQLITE_CORRUPT_VTAB` hazards) — zero query strings, `user_id`, or behavioral history stored. Wraps `new DatabaseSync(dbPath)` + initial PRAGMAs + `PRAGMA integrity_check` + version/model check in one `try/catch` (max-1 corrupt-DB rebuild: verifies non-symlink before unlinking `index.sqlite` + stale `-wal`/`-shm`/`-journal`, recreates `0600`, returns structured `warnings[]`). Computes ONNX embeddings **outside** SQLite transactions via `embedDocuments()`, commits `syncCorpus()` in batches of ~64–100 files inside **`BEGIN IMMEDIATE`** (checking `(PRAGMA page_count) * (PRAGMA page_size) > maxBytes` pre-commit; guarding `catch` with **`if (db.isTransaction) db.exec("ROLLBACK")`** because `SQLITE_FULL` `errcode: 13` auto-rolls back!), prunes deletions strictly within `scope` (`c.path >= prefix AND c.path < prefix.slice(0, -1) + '0'`), runs `PRAGMA incremental_vacuum` after deletions, and maintains `localWriteCounter` + bounded-LRU flat contiguous `Float32Array` matrix cache (`maxCachedWorkspaces = 2` / `maxVectorCacheBytes = 64 MiB`, invalidated on `(PRAGMA data_version, localWriteCounter, scope, modelId)`, checking `u8.byteOffset % 4 === 0` before `Float32Array` view creation and never calling `row.hasOwnProperty` on null-prototype SQLite rows).
  3. **`embedder.mjs`** *(includes exported `MODEL_MANIFEST` & `verifyModelDirIntegrity()`)*:
     - `MODEL_MANIFEST`: pinned model catalog (`Xenova/bge-small-en-v1.5` INT8 primary with **`pooling: "cls"`**, `normalize: true`, `queryPrefix: "Represent this sentence for searching relevant passages: "`; `Xenova/all-MiniLM-L6-v2` INT8 fallback with **`pooling: "mean"`**, `normalize: true`, `queryPrefix: ""`), exact file list (`onnx/model_quantized.onnx`, `tokenizer.json`, `tokenizer_config.json`, `config.json`, plus any auxiliary JSONs verified live in Phase 1), pinned upstream revision commit SHA, exact SHA256 digest & byte size per file, permissive license metadata (`MIT` / `Apache-2.0`), and total byte-size cap assertion (`<= 47_185_920` bytes / 45 MiB).
     - `verifyModelDirIntegrity(modelDir, modelId)`: reads every manifest file via `openSync(p, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)` + `fstatSync(fd)` (`isFile()`), rejecting symlinks (`E_SYMLINK_REFUSED`), missing files (`E_OFFLINE_MODEL_MISSING`), or SHA256/byte mismatches (`E_WEIGHT_SHA256_MISMATCH`).
     - Lazy non-poisoning singleton ONNX embedder (clears cached init promise on rejection) via **lazy `await import("@huggingface/transformers")`** (classifying `ERR_MODULE_NOT_FOUND` cleanly). Before loading: sets `process.env.HF_HUB_DISABLE_TELEMETRY = "1"`, `env.allowRemoteModels = false`, `env.allowLocalModels = true`, `env.useFSCache = false`, `env.useBrowserCache = false`, `env.localModelPath = modelDir`, `env.cacheDir = modelDir`; calls `verifyModelDirIntegrity()` BEFORE `pipeline("feature-extraction", modelId, { dtype: "q8", local_files_only: true, session_options: { intraOpNumThreads } })` with `intraOpNumThreads = Math.min(2, os.cpus().length)` and serialized `maxConcurrent = 1` queue whose tail uses `.catch(() => {})` (`workspace-permission-lock.ts:64-86`). Exposes `embedQuery(text)` (batch 1 + `queryPrefix`), `embedDocuments(texts, { batchSize = 16 })` (length-sorted mini-batches of 16, no query prefix — 3–4× CPU speedup with bounded activation RAM), and `dispose()` (drains in-flight queue before release).
  4. **`search.mjs`**: Adapter-decoupled hybrid query engine — **never-log-raw-query** invariant across all warnings, `onWarning`, and thrown errors (closed static error codes only); deterministic FTS5 query sanitizer (strip `\0`, extract `/[\p{L}\p{N}_]+/gu`, deduplicate, cap to top 32 most informative tokens preferring digits/underscores/length `>= 5`, double-quote `"tok"`, join with **`OR`** — skipping FTS5 `MATCH` when empty); scope filter via index-backed `c.path >= prefix AND c.path < prefix.slice(0, -1) + '0'` (NOT `LIKE`); unaliased `ORDER BY bm25(chunks_fts, 4.0, 2.5, 2.0, 1.0) ASC LIMIT 100` (negative BM25 → `ASC` = best) + zero-allocation flat `Float32Array` dot-product scan returning top-100 chunks; doc-level deduplication by best chunk rank per arm → weighted RRF (`k = 60`, starting symmetric `w_lex = 1.0, w_vec = 1.0`, tuned in Phase 2); returns `{ results, degraded, reason, warnings }` (degrades to FTS5 only on `E_OFFLINE_MODEL_MISSING`/`ERR_MODULE_NOT_FOUND` when `strictSemantic: false`; ALWAYS throws fail-closed on `E_WEIGHT_SHA256_MISMATCH`/`E_SYMLINK_REFUSED`/`E_OUTSIDE_WORKSPACE`/`E_INVALID_WORKSPACE_ROOT` or `strictSemantic: true`).
- **Separate CLI & explicit weight downloader (`plugins/soleur/lib/kb-semantic-cli.mjs` — OUTSIDE Stage 3 mirror allowlist):**
  5. Thin CLI adapter (`index`, `query`, `batch-bench`, `verify-weights`, `download-weights`), matching `plugins/soleur/lib/c4-canonical-cli.mjs`, with exported `ensureModelWeights({ modelDir, modelId, allowDownload, fetchImpl })` (default `allowDownload: false`, never called implicitly by query paths; test-only `fetchImpl` JS injection, zero env-var bypass). Enforces `redirect: "manual"` with max 5 hops (`E_TOO_MANY_REDIRECTS`), validates EVERY URL hop (`protocol === "https:"`, empty `username`/`password`, `port === "" || port === "443"`, lowercased `hostname === "huggingface.co" || hostname.endsWith(".huggingface.co") || hostname.endsWith(".hf.co")`), sets `credentials: "omit"`, explicit `{ "User-Agent": "soleur-kb-semantic/1" }`, never reads `HF_TOKEN`/`HUGGING_FACE_HUB_TOKEN`, applies `AbortSignal.timeout(60_000)`, streams `res.body` with hard in-flight byte-cap (`<= entry.bytes` / `47_185_920`) into `openSync(tmpPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)`, verifies SHA256 + exact byte length → `fdatasyncSync(fd)` → `closeSync(fd)` → asserts non-symlink target → `renameSync(tmpPath, destPath)` (unlinking temp on any mismatch/error). Human `query` prints `warnings[]` to stdout before results; `--json` and `batch-bench` emit strict JSON/NDJSON only on stdout.
- **Observability discoverability probe (`scripts/probe-kb-semantic-stage1.sh`):**
  6. Fast (<1s, read-only, no-SSH, allowlisted `bash`, `set -uo pipefail`) probe matching `scripts/probe-*.sh` peers and Check 10's bubblewrap sandbox (`--tmpfs /home`, `PATH=/usr/local/bin:/usr/bin:/bin`, read-only repo): runs all static/JSON checks via `/usr/bin/python3` (`MODEL_MANIFEST` SHA256 pins + `<= 47_185_920` cap in `embedder.mjs`, committed `ADR-*-adopt-local-hybrid-kb-semantic-retrieval.md` glob, committed `knowledge-base/project/learning-retrieval-metrics-2026-12-01.json` `stage3_gate.passed == true`) so nvm/mise `$HOME`-installed `node` never breaks Check 10; runs an `:memory:` `node:sqlite` FTS5 check when `command -v node` resolves `node >= 22.13`; prints one stdout line `kb_semantic_stage1=ok sqlite_checked=yes|skipped_old_node|skipped_no_node` on pass and exits non-zero with **zero stdout** (diagnostics to stderr) on any failure.

### Implementation Phases (Build → Measure → Lock ADR/C4)

#### Phase 1: Isolated Package, 4+1 Shared Engine & Offline Tests (TDD RED→GREEN→REFACTOR)

- Create `plugins/soleur/lib/kb-semantic/{package.json,.npmrc,NOTICE}` (`"name": "kb-semantic"`, `"private": true`, `"type": "module"`, `"@huggingface/transformers": "^4.3.2"` only + `"overrides": { "sharp": "^0.35.5" }` if needed to clear HIGH advisory `GHSA-wq5f-xc86-pv6w`; `.npmrc` copied verbatim from `pencil-setup/scripts/.npmrc`; root `package.json` untouched).
- Generate `plugins/soleur/lib/kb-semantic/package-lock.json` via **`npx --yes npm@11.21.1 install --package-lock-only`** (exact pin matching `ci.yml:980`), verify `npm audit --omit=dev` clean and `npm ci --ignore-scripts` runs ONNX CPU inference cleanly (`onnxruntime-node@1.30.0` bundles CPU binaries; `sharp@0.35.x` has no `postinstall`).
- Wire `plugins/soleur/lib/kb-semantic/package-lock.json` across the full lockfile census (mirroring commit `48a0c09199`):
  - `.github/workflows/ci.yml`: (a) `guards-ruleset` — add step `- id: lockfile-sync-regen-kb-semantic` (`if: ${{ !cancelled() }}`), append path to `git diff --exit-code` (`:1009`), and wire `lockfile-sync-regen-kb-semantic` into `aggregate`'s `member lockfile-sync` 3rd/4th/5th args (`:1130`) so `scripts/lint-umbrella-aggregate.sh` stays green; (b) `test-bun` — add `plugins/soleur/lib/kb-semantic/package-lock.json` to `setup-node` `cache-dependency-path` (`:1797`) and add `Install kb-semantic dependencies` (`working-directory: plugins/soleur/lib/kb-semantic`, `run: npm ci --ignore-scripts`). Do NOT add `setup-node` to `test-scripts` (`scripts-shard-totality-mutations.sh:717-726`).
  - `scripts/assert-dependabot-drain.py` (`LOCKS` + `MIN_LOCKS = 6`) AND `scripts/assert-dependabot-drain.test.sh` (`build_fixture()` + `MIN_LOCKS:6` + floor message).
  - `scripts/lint-dual-lockfile.sh` (`MIN_PACKAGE_LOCK_DIRS=6`) AND `scripts/lint-dual-lockfile.test.sh` (fixture count `5→6`, row7/row7b, row9 `kb-semantic`, `MIN_ASSERTIONS` `24→25`).
  - `apps/web-platform/test/adhoc-npm-install-pin-table.test.ts` (`LOCKFILES` array `:541-547`) and `scripts/close-superseded-dependabot-prs.sh` (`*kb-semantic*`).
- Write failing tests FIRST (`cq-write-failing-tests-before`):
  - `plugins/soleur/test/kb-semantic.test.ts` (runs in `test-bun` with Node 22 + cached `kb-semantic/node_modules`): `chunkMarkdown()` CRLF + mid-body `---` + tagged fence + Chunk 0 frontmatter capture (`title`/`tags`/`description`), FTS5 Unicode `OR` sanitizer + empty-after-sanitize skip + weighted `bm25`, scope-prefix `>=`/`<` isolation & standalone `chunks_fts` deletion pruning (`secure_delete=ON`), `maxBytes` (`SQLITE_FULL` auto-rollback guard + `E_INDEX_SIZE_CAP`), `PRAGMA data_version` + `localWriteCounter` vector-cache invalidation + `Uint8Array` unaligned buffer safety, `maxConcurrent === 1` + non-poisoning singleton + `intraOpNumThreads <= 2` + `embedDocuments` length-sorted batching, `MODEL_MANIFEST` `pooling: "cls"|"mean"` + size `<= 45 MiB` + license allowlist, never-log-raw-query, `ensureModelWeights()` injected `fetchImpl` tests (HTTP downgrade, off-allowlist redirect, `MAX_REDIRECTS`, `HF_TOKEN`/cookie strip, streaming byte cap, temp unlink on SHA256 mismatch), live `@huggingface/transformers` lazy-import + `NODE_OPTIONS=--import=<egress-spy.mjs>` zero-egress + sentinel-`$HOME` zero-touch test, `ERR_MODULE_NOT_FOUND` degradation vs `--strict-semantic` fail-loud (tested in an isolated temp copy / injected importer seam since `node_modules` IS present in `test-bun`), and RRF ranking with deterministic mock embedder.
  - `plugins/soleur/test/kb-semantic-guards.test.sh` (zero-`node_modules`, runs in `test-scripts` under real `node`, strict ADR-193 shape for `scripts/guard-vacuity-floor.test.sh`: call-site `CASES_RUN`, `passes + fails == CASES_RUN` conservation check, `MIN_CASES` immediately above check, `printf >&2; exit 1`; strict `lint-trap-tempfile-ownership.py` compliance: `EXIT` trap registered before `source test-helpers.sh`, never literal `/tmp` or `/var/tmp` to `mktemp`): Guards 1–3 pure-`.mjs` mutation matrices (including sibling-prefix `E_OUTSIDE_WORKSPACE`, `$HOME` `useFSCache`, `>45 MiB`/license, and `chunks_fts` delete-sync), real `node:sqlite` (`busy_timeout` + `auto_vacuum` + `secure_delete` + `integrity_check` + stale `-wal` cleanup) + `ExperimentalWarning` stdout JSON cleanliness, bare-repo skip vs plain non-git dir, fresh `git init` customer-repo `.soleur/.gitignore` self-guard `git check-ignore`, ADR-174 + `INDEX.md` parity cross-check against `scripts/generate-kb-index.sh`, and `E_WEIGHT_SHA256_MISMATCH` / `E_SYMLINK_REFUSED` fail-loud tests.
- Implement `plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs`, `plugins/soleur/lib/kb-semantic-cli.mjs`, and `scripts/probe-kb-semantic-stage1.sh`.
- Regenerate BOTH `scripts/suite-shard-legs.tsv` AND `scripts/suite-durations.tsv` via `python3 scripts/regenerate-shard-manifest.py --incremental --write` (do NOT edit `scripts/test-all.sh`), check `scripts/lib/test-affected-paths.sh` if `kb-semantic-guards.test.sh` reads `generate-kb-index.sh` / `knowledge-base/`, and verify `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/lint-umbrella-aggregate.sh`, `bash scripts/lint-dual-lockfile.sh`, `bash scripts/lint-dual-lockfile.test.sh`, `bash scripts/lint-workflow-install-sites.sh`, `python3 scripts/assert-dependabot-drain.py`, `bash scripts/assert-dependabot-drain.test.sh`, `bash scripts/guard-vacuity-floor.test.sh`, and Node 22 + bash 5.2 parity.
- **Success criteria:** `bun test plugins/soleur/test/kb-semantic.test.ts`, `bash plugins/soleur/test/kb-semantic-guards.test.sh`, and all lockfile/orphan/vacuity/umbrella ratchets pass 100% offline.

#### Phase 2: Retrieval Bench Fixes & Empirical Stage 3 Gate (`scripts/learning-retrieval-bench.sh`)

- Respect all immutable cross-repo pins in `scripts/learning-retrieval-bench.sh`: **never insert anything above `:36`** (`lint-shell-trace-credential-refusal.py` Rule A), preserve `assert_fixture_dir()` (`:46-55`), `MODEL_ID="claude-haiku-5-5"` (`:91`), `:455` `jq`, `stage-2-paraphrase-union-v1` (`:413,:649`), `SENSITIVE_QUERY_REGEX` (`:611`), and keep `ST_MIN_ASSERTIONS=<N>` on the line IMMEDIATELY above `if (( SELF_TEST_TOTAL < ST_MIN_ASSERTIONS ))` (`guard-vacuity-floor.test.sh`). Call `assert_fixture_dir` on every new temp fixture dir write (`fixture-relative-assert.baseline.txt`).
- Update `scripts/learning-retrieval-bench.sh` (and `scripts/learning-retrieval-bench.test.sh` RED→GREEN):
  - Add `--hybrid`, `--sample <K>`, `--sample-seed <seed>`, `--metrics-only` (with missing-value guards under `set -u`), script-relative default `HYBRID_CLI`, and `NODE_BIN` `node:sqlite` + FTS5 probe in `require_deps` when `--hybrid` is set.
  - Compute sorted corpus paths + single-pass `python3`/`node` deterministic `sha256(seed + "\n" + rel_path)` `--sample 1500` query subset (`~$4.13 < $5.00`, unioning `present_seeds = FIXTURE_SEEDS ∩ corpus_paths` plus top `max(0, K - |present_seeds|)` for exact `sampled_query_count == min(K, corpus_count)`, subsetting ONLY evaluated queries while indexing & searching the **FULL** 3,398-file active learnings corpus) and verify non-vacuous type-checked `CACHE_COVERAGE == 0` (`select((.light | type == "string" and length > 0) and (.heavy | type == "string" and length > 0))` AND `($corpus_paths | length) > 0`) BEFORE `phase0_cost_gate` and `WILL_NEED_API_KEY` (preserving `refuse_malformed_api_key` BEFORE Phase 1 so `:1095` & `:1137` self-tests stay green); filter Phase 3 loop to the selected query set.
  - Reset `HYBRID`, `SAMPLE_SIZE`, `METRICS_ONLY`, `HYBRID_CLI`, `NODE_BIN`, `OUTPUT_DIR`, `LEARNINGS_ROOT`, `INDEX_PATH` inside `self_test()`; force `NO_PARAPHRASE=1` for `kbsearch` under `--hybrid` in the main driver AFTER `self_test`.
  - Reuse existing `--corpus-count-override <N>` for `<100`-file synthetic fixtures; replace Phase 3's `O(N²)` `jq` `synced_to` slurp (`:1693`) with a precomputed temp-file lookup (`| add // {}`) read via `jq --slurpfile` (`#6736`); avoid `| head` SIGPIPE in new code.
  - Wire `--hybrid`: invoke `node --no-warnings=ExperimentalWarning "$HYBRID_CLI" batch-bench --strict-semantic` once over NDJSON stdin/stdout (stdout-only capture, explicit rc check, `WEIRD_TMP` `%q`-safe quoting), assert `output_rows == 3 * sampled_query_count` + `degraded_count == 0`, score returned top-20 `paths` through `rank_paths_min_rank` (matching `synced_to` semantics), guard `[[ "$rk" =~ ^[0-9]+$ ]]` before `--argjson rank "${rk:-null}"`, and wire `OUTPUT_DIR` + `--metrics-only` in Phase 5.
  - Bump to **`schema: 3`** (preserving ALL 19 `schema: 2` keys intact, matching `#4176`'s `1 → 2` precedent) and compute `stage3_gate` in ONE `jq` pass (including Wilson 95% score lower bound `r5_heavy_ci95_low` with `z = 1.959963984540054` and exact sign conventions: `delta_identity = r5_identity_hybrid - r5_identity`, `delta_light = r5_light_hybrid - r5_light`, `gap_hybrid_vs_grep = r5_heavy_hybrid - r5_heavy_grep`): emit `sampled_query_count`, `sample_seed`, `gap_hybrid_vs_grep`, and `stage3_gate: { passed, r5_heavy_hybrid, r5_heavy_ci95_low, r5_identity_hybrid, r5_light_hybrid, delta_identity, delta_light, gap_hybrid_vs_grep, degraded_count }`; exit non-zero iff `.stage3_gate.passed != true` (`r5_heavy_hybrid < 0.40`, `delta_identity <= -0.02`, `delta_light <= -0.02`, `gap_hybrid_vs_grep <= 0`, or `degraded_count > 0`).
  - Add Guard 4 self-test cases (including the precondition-holds-property-fails non-regression row) and bump `ST_MIN_ASSERTIONS` + `learning-retrieval-bench.test.sh` `MIN_CASES`.
- Bootstrap pinned quantized weights locally via `node plugins/soleur/lib/kb-semantic-cli.mjs download-weights`, verify SHA256 (`verify-weights`), and run `scripts/learning-retrieval-bench.sh --confirm --hybrid --sample 1500 --metrics-only` (or warm `--cache-paraphrases`) over the full 3,398-file active learnings corpus (if primary `bge-small-en-v1.5` misses `0.40` or regresses `identity` by `>= 0.02`, tune RRF weights `w_vec`/`k` or test `all-MiniLM-L6-v2` here BEFORE locking `ADR-337`).
- Commit the passing sanitized metrics artifact `knowledge-base/project/learning-retrieval-metrics-2026-12-01.json`.
- **Success criteria:** `scripts/learning-retrieval-bench.sh --self-test` and `bash scripts/learning-retrieval-bench.test.sh` pass; empirical `stage3_gate.passed === true`.

#### Phase 3: Lock `ADR-337`, C4 Diagrams & `NFR-048` (Empirically Grounded)

- Re-verify next free ADR ordinal across ALL `refs/remotes/origin/*` (provisional `ADR-337`; sweep plan/tasks/ACs if shifted) and author `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` (`status: active`) recording:
  1. All 5 `#4206` axes backed by Phase 2's measured numbers: winning quantized INT8 model + pooling mode + exact commit SHA + SHA256 manifest + MIT/Apache-2.0 license audit (`NOTICE`); `node:sqlite` 4-column FTS5 + Float32 BLOB + JS RRF substrate; lazy SHA256 content-hash refresh cadence; Stage 3 bench gate thresholds + Phase 2 measured results (`sampled_query_count`, `sample_seed`, Wilson 95% CI); 3-stage Approach A migration path & Stage 2 `stage-2-paraphrase-union-v1` disposition.
  2. Governance, compliance & public-repo clarity clauses: HephaestusNG AGPL-3.0 clean-room provenance; zero runtime egress + `HF_HUB_DISABLE_TELEMETRY=1`; `web-1` ADR-062 lazy concurrency-1 singleton + bounded-LRU vector cache topology; derived-only SQLite schema invariant (no queries/`user_id`/history -> Art. 15/20 DSAR exclusion); Art. 6(1)(b) / Art. 30 PA-2 mapping for Stage 3; Art. 17 single-file (`secure_delete=ON`) + whole-workspace erasure; Chapter V Hugging Face endpoint disclosure (or first-party/GHCR mirror option for Stage 2/3); `#8624` LUKS qualification & `GIT_DATA_STORE_ENABLED` worktree (`/var/lib/soleur/worktrees/<id>`) caveat; note that public copy updates ship atomically with user-facing Stage 2.
- Update `knowledge-base/engineering/architecture/diagrams/model.c4` and `views.c4`:
  - Update `platform.plugin` container description (`model.c4:224`) to record `.soleur/cache/kb-semantic/` in its user-machine write-surface inventory (leaving `agents = container` and all `c4-count-parity` `C1`..`C9` prose untouched).
  - Add `platform.plugin.kbSemantic` component explicitly labeled *"Stage 1 bench-gated engine; not yet wired into CLI `kb-search` or hosted `/api/kb/search` (Stage 2/3)"* with a **read-only** edge `kbSemantic -> kb "Reads active non-archive Markdown (ADR-174/300 + INDEX.md exclusions)" { technology "File I/O" }`.
  - Include `platform.plugin.kbSemantic` in `view components of platform.plugin` (`views.c4`).
  - Regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh` and verify `bash plugins/soleur/test/c4-model-freshness.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh`.
- Add `### NFR-048: Local Semantic Retrieval & Index Integrity` table to `knowledge-base/engineering/architecture/nfr-register.md` under `## Data Quality` (matching `Container/Link | Status | Enforced By | Evidence` schema using existing Container Classification names `Knowledge Base`, `Agent Runtime`, `API Routes` [Adopting / Stage 3]), AND update `## Summary` totals (`48 → 49`) + `**Last updated:** 2026-12-01`.
- **Success criteria:** `ADR-337` passes `adr-ordinals`; `c4-model-freshness.test.sh` and `c4-count-parity.test.sh` pass.

#### Phase 4: Follow-Up Tracking Issues & Final Verification

- File two linked GitHub tracking issues (`milestone: "Post-MVP / Later"` per CPO sign-off & `knowledge-base/product/roadmap.md`, using verified labels `type/feature`, `domain/engineering`, `priority/p2-medium`, linked via `gh issue edit <N> --add-blocked-by`):
  1. **Stage 2 (`blocked-by #4206`):** `feat(kb-search): Stage 2 — CLI kb-search --semantic, phase-boundary recall hooks, and register-strict brand copy qualification (Ref #12525)` — embedding CPO conditions (Technical register for `brand-guide.md:483` & `recruitment-messaging-templates.md:78`; plain General register with zero infra/LUKS jargon for `2026-05-12-company-as-a-service-platform.md:72`; suppressing developer-register `kb-semantic: WARN` on passive phase hooks inside hosted Concierge until Stage 3 bakes weights + handling `.dockerignore` `*.mjs` `ENOENT`), standalone plugin dependency hydration, `>=50 B` spare in `skill-body-budget.json`, and no loader-token links inside `references/`.
  2. **Stage 3 (`blocked-by <Stage 2 issue>`):** `feat(web-platform): Stage 3 — hosted Concierge & /api/kb/search hybrid semantic upgrade, Dockerfile weights, Flagsmith dark launch, and LUKS disk monitor (Ref #12525, Ref #1715)` — embedding 4-file offline-core-only mirror parity test (excluding `kb-semantic-cli.mjs`), `engines.node >= 22.13`, `sharp >= 0.35.5` dedupe check (`GHSA-wq5f-xc86-pv6w`), `/usr/local/share/soleur/models/` Dockerfile placement above `BUILD_VERSION`, `flip.sh` lockstep, debounced Sentry `reportSilentFallback`, `disk-monitor.sh` `/mnt/data/workspaces` + `GIT_DATA_STORE_ENABLED` `/var/lib/soleur/worktrees` qualification, Art. 30 / `docs/legal/` alignment with `#8624` wording, and 72h `class=OOM` soak follow-through.
- Run touched shards + repo-global ratchets: `bun test plugins/soleur/test/kb-semantic.test.ts`, `bash plugins/soleur/test/kb-semantic-guards.test.sh`, `bash scripts/learning-retrieval-bench.test.sh`, `plugins/soleur/test/{kb-caches-untracked,kb-search-lockstep,kb-search-support-path,c4-model-freshness,c4-count-parity}.test.sh`, `bun test plugins/soleur/test/components.test.ts`, `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/lint-umbrella-aggregate.sh`, `bash scripts/lint-dual-lockfile.sh`, `bash scripts/lint-dual-lockfile.test.sh`, `bash scripts/lint-workflow-install-sites.sh`, `python3 scripts/assert-dependabot-drain.py`, `bash scripts/assert-dependabot-drain.test.sh`, `bash scripts/guard-vacuity-floor.test.sh`, `bash scripts/probe-kb-semantic-stage1.sh`, and `python3 scripts/lint-guard-contract.py`.

## Files to Create

- `plugins/soleur/lib/kb-semantic/package.json`
- `plugins/soleur/lib/kb-semantic/package-lock.json`
- `plugins/soleur/lib/kb-semantic/.npmrc`
- `plugins/soleur/lib/kb-semantic/NOTICE`
- `plugins/soleur/lib/kb-semantic/paths.mjs`
- `plugins/soleur/lib/kb-semantic/store.mjs`
- `plugins/soleur/lib/kb-semantic/embedder.mjs`
- `plugins/soleur/lib/kb-semantic/search.mjs`
- `plugins/soleur/lib/kb-semantic-cli.mjs`
- `scripts/probe-kb-semantic-stage1.sh`
- `plugins/soleur/test/kb-semantic.test.ts`
- `plugins/soleur/test/kb-semantic-guards.test.sh`
- `knowledge-base/project/learning-retrieval-metrics-2026-12-01.json`
- `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` (provisional ordinal; re-verified before merge)

## Files to Edit

- `.github/workflows/ci.yml` (`guards-ruleset`: add `lockfile-sync-regen-kb-semantic`, append lockfile to `:1009`, wire into `aggregate` `member lockfile-sync` at `:1130`; `test-bun`: add lockfile to `cache-dependency-path` at `:1797` + `npm ci --ignore-scripts` in `plugins/soleur/lib/kb-semantic`)
- `scripts/assert-dependabot-drain.py` (register `"kb-semantic"` in `LOCKS`, ratchet `MIN_LOCKS = 5 → 6`)
- `scripts/assert-dependabot-drain.test.sh` (add `kb-semantic` to `build_fixture()`, update `MIN_LOCKS:5→6` and floor message)
- `scripts/lint-dual-lockfile.sh` (ratchet `MIN_PACKAGE_LOCK_DIRS=5 → 6`)
- `scripts/lint-dual-lockfile.test.sh` (fixture count `5→6`, row7/row7b, row9 `kb-semantic`, `MIN_ASSERTIONS` `24→25`)
- `apps/web-platform/test/adhoc-npm-install-pin-table.test.ts` (append `plugins/soleur/lib/kb-semantic/package-lock.json` to `LOCKFILES`)
- `scripts/close-superseded-dependabot-prs.sh` (register `*kb-semantic*` lockfile mapping)
- `scripts/suite-shard-legs.tsv` (regenerated via `python3 scripts/regenerate-shard-manifest.py --incremental --write`)
- `scripts/suite-durations.tsv` (regenerated via `python3 scripts/regenerate-shard-manifest.py --incremental --write`)
- `scripts/learning-retrieval-bench.sh` (pre-gate type-checked non-vacuous cache coverage + single-pass deterministic `--sample 1500` unioning `FIXTURE_SEEDS`, `--slurpfile` `synced_to`, `--hybrid` `--strict-semantic` batch arm + `rank_paths_min_rank`, `OUTPUT_DIR`/`--metrics-only`, `schema: 3` + Wilson 95% CI `stage3_gate`, `ST_MIN_ASSERTIONS`)
- `scripts/learning-retrieval-bench.test.sh` (test coverage for hybrid batch arm, partial vs full cache cost gate, `--sample` full-corpus invariant, `FIXTURE_SEEDS`, non-regression gate failure, and null-rank preservation)
- `knowledge-base/engineering/architecture/diagrams/model.c4` (add `platform.plugin.kbSemantic` component + read-only `kb` edge + update `platform.plugin` write-surface description)
- `knowledge-base/engineering/architecture/diagrams/views.c4` (include `platform.plugin.kbSemantic` in `components` view)
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (regenerated via `scripts/regenerate-c4-model.sh`)
- `knowledge-base/engineering/architecture/nfr-register.md` (add `### NFR-048: Local Semantic Retrieval & Index Integrity` under `## Data Quality` + update `## Summary` totals `48 → 49` and `Last updated`)

## Open Code-Review Overlap

- `#4133` (*follow-through(#4116): Schema parity test for `## Observability` block*) touches `plugins/soleur/skills/plan/SKILL.md`.
  - **Disposition: Acknowledge.** Stage 1 (PR `#13281`) does not modify `plugins/soleur/skills/plan/SKILL.md`; Stage 2's phase-boundary hook will revisit `#4133` when touching lifecycle skills. No other open `code-review` issue touches any file in `## Files to Create` or `## Files to Edit`.

## Alternative Approaches Considered

| Approach | Summary | Disposition & Rationale |
|---|---|---|
| **Approach A (Chosen — Staged Shared Engine)** | 3 gated PRs: Stage 1 (`#4206` isolated 4+1 engine + bench gate + ADR/C4) → Stage 2 (CLI + phase hooks + brand copy) → Stage 3 (hosted Concierge + `/api/kb/search` + dark launch + 72h soak). | **Selected.** Honors `#4206`'s hard ADR+bench gate before runtime rollout, keeps blast radius per PR bounded, and isolates retrieval recall tuning from hosted ADR-062 RAM/Docker verification. |
| **Approach B (FTS5-First Hosted + Vectors on CLI)** | Ship lexical FTS5 on hosted first and vectors only on CLI. | **Rejected.** Splits CLI vs hosted retrieval semantics and forces two hosted `/api/kb/search` rewrites. |
| **Approach C (Single-Arc Big-Bang)** | Deliver ADR, engine, bench, CLI, phase hooks, brand copy, Dockerfile, Flagsmith, and `/api/kb/search` in one PR. | **Rejected.** Violates `#4206`'s ADR-before-implementation gate, exceeds all 3 Scope Check split thresholds (5 subsystems, >30 files, >1,500 lines), and conflates recall failures with container RAM/deploy risks. |
| **Remote Cloud Embeddings + Supabase `pgvector` (PR `#4212`)** | Call OpenAI `text-embedding-3-small` and store vectors in Supabase `kb_chunks`. | **Rejected (CTO + CLO unanimous).** Violates zero-egress Concierge (ADR-052), lacks OpenAI DPA in `compliance-posture.md`, and adds RLS/DSAR/legal-doc lockstep overhead. |
| **Native `better-sqlite3` + `sqlite-vec`** | Use native SQLite bindings + C vector extension. | **Rejected (Minimalism Ladder).** Node 22 built-in `node:sqlite` already ships FTS5, and exact JS Float32 cosine scan over ~5k–15k 384-dim vectors completes in <5 ms without native SQLite ABI risk. |

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - `plugins/soleur/lib/kb-semantic/` + `scripts/learning-retrieval-bench.sh`: false-positive bench pass (e.g., silent FTS5 fallback during bench, bypassed `stage3_gate` exit code when `--metrics-only` is omitted, or dropped null ranks) approving a model that regresses exact-match identity/light recall when Stage 2/3 consume the engine.
  - `search.mjs` + `kb-semantic-cli.mjs` degradation & arg safety: silent lexical-only fallback (`degraded: false`, zero warnings) on unbootstrapped workstations where `resolveModelDir()` returns `null`, or malformed CLI flags / NDJSON lines returning empty results or echoing raw `--` query tokens (mitigated: `hybridSearch` emits `E_OFFLINE_MODEL_MISSING` degraded warning when `modelDir === null`, CLI supports `--` and static error codes, and `resolveModelDir` refuses symlinked system dirs).
  - `store.mjs` cache coherency, rebuild safety & memory bounds: stale module-level `vectorMatrixLru` across `openStore()` reopens or Art. 17 file deletions (mitigated: persisted `meta.write_gen` + inode validation + `clearVectorCache()`), destructive unlink of live `index.sqlite` on transient `SQLITE_BUSY`/`ENOSPC`/`EACCES` (mitigated: rebuild restricted to explicit corruption/mismatch codes only), OOM on whole-corpus `rawBytes` buffering or oversized `.md` files (mitigated: per-batch re-read + `DEFAULT_MAX_FILE_BYTES` cap + slim `chunks` schema without duplicated text), and semantic truncation past leading chunks (mitigated by CTO binding ruling raising `maxEmbeddedChunksPerDoc` to `6`, covering ~9,800 chars / 83.4% of chunks while staying inside `64 MiB` LRU).
  - `kb-semantic-cli.mjs` `ensureModelWeights`: non-root `EACCES` on root-baked Docker `/usr/local/share/soleur/models`, macOS `/tmp` parent-symlink rejection, or non-idempotent re-downloads (mitigated: `0o755`/`0o644` public weight permissions via `fchmodSync`, nearest-parent `realpathSync` with strict target/child symlink refusal, and SHA256-verified skip).
  - `paths.mjs` cache placement: writing into shared `$HOME` (`~/.cache/soleur/` or library `$HOME/.cache/huggingface/`) re-introduces hosted-sandbox cross-tenant leakage (`#10455` / ADR-075); writing inside `knowledge-base/` would trigger `session-sync.ts` auto-commit of derived SQLite binaries into customer repos; omitting `.soleur/.gitignore` coverage would leave derived SQLite files untracked/committable in customer repos.
  - `embedder.mjs` offline guard: an unguarded `@huggingface/transformers` pipeline dialing Hugging Face at query time violates ADR-052 zero-egress sandboxes and leaks confidential KB query metadata off-host (mitigated: `HF_HUB_DISABLE_TELEMETRY="1"` set before `import()`, offline `env` pins, `local_files_only: true`, and unexpected sibling-file refusal).
- **If this leaks, the user's [data / workflow / money] is exposed via:**
  - Cross-tenant workspace cache read via shared `$HOME` (`#10455` / ADR-075), stale RAM vector matrices after Art. 17 erasure, or symlink escape outside `<workspace>` if Stage 1's path containment guard or `env.useFSCache = false` is bypassed.
  - Customer PII/secret leakage via stdout warnings, error messages, CLI argv/NDJSON parse errors, or Stage 3 Sentry payloads if raw query text were logged.
  - Premature public claim mismatch (EU UCPD / HN credibility damage) if Stage 2 ships embeddings without atomic register-strict brand updates (prevented in Stage 1 because zero user-facing surfaces expose embeddings yet, and PR `#13281`/`ADR-337`/`model.c4` explicitly state Stage 1 is bench-gated with clean-room provenance and zero runtime egress).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Rated `single-user incident` (carried forward from brainstorm `USER_BRAND_CRITICAL=true` and confirmed by CPO plan-time sign-off) rather than `aggregate pattern` because Stage 1 builds the shared trust boundary (`paths.mjs`, `store.mjs`, `embedder.mjs`, `search.mjs`) inherited by Stage 2 and Stage 3, where a single tenant's confidential KB text leaking via shared `$HOME` or unguarded outbound egress is an irreversible trust breach.

### Binding Technical Rulings (Review Phase)

- **CI workflow domain surface (`.github/workflows/ci.yml`):** Ruled by CTO agent, 2026-12-01: Approve `.github/workflows/ci.yml` edits as-written — lockfile-sync regen under pinned `npm@11.21.1`, 6-lockfile census lockstep, 12-member aggregate parity, full-SHA pinned actions, and `test-bun` `npm ci --ignore-scripts` satisfy every supply-chain invariant.
- **Chunk embedding cap (`maxEmbeddedChunksPerDoc`):** Ruled by CTO agent, 2026-12-01: Raise `maxEmbeddedChunksPerDoc` in `store.mjs` from `2` to `6` (~9,800 chars, 83.4% of chunks), drop unused `chunks.{title,tags,headings,body}` columns + `diskMap` `rawBytes` buffering, and re-verify `--metrics-only` Stage 1 bench — closes the mid/tail-document recall blind spot while preserving `64 MiB` LRU and `256 MiB` DB caps.

*Plan-time CPO sign-off completed (`requires_cpo_signoff: true`, verdict: **Approved with conditions**, recorded in `## Domain Review`); review-time `soleur:engineering:review:user-impact-reviewer` will be invoked automatically at PR review (`plugins/soleur/skills/review/SKILL.md`).*

*Sharp Edges note:* A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. This section is populated and carried forward verbatim from the decided brainstorm.

## Observability

```yaml
liveness_signal:
  what: "Stage 1 offline engine + guard self-check (`kb-semantic.test.ts`, `kb-semantic-guards.test.sh`, `learning-retrieval-bench.test.sh`, and `scripts/probe-kb-semantic-stage1.sh` verifying `MODEL_MANIFEST` pins, committed ADR, passing bench metrics JSON, and `node:sqlite` FTS5 when `node >= 22.13`)"
  cadence: "per-PR CI run (scripts/test-all.sh) and on-demand local preflight Check 10"
  alert_target: "PR required CI status check (GitHub Actions) and stdout `kb-semantic: WARN` operator-protection signal on human CLI fallback"
  configured_in: "scripts/suite-shard-legs.tsv (kb-semantic-guards + learning-retrieval-bench) and scripts/probe-kb-semantic-stage1.sh"

error_reporting:
  destination: "Adapter-decoupled `{ degraded, reason, warnings }` return shape; human `kb-semantic-cli.mjs query` emits `kb-semantic: WARN — semantic index unavailable (<reason>) — falling back to lexical search` to stdout (constitution stdout-visibility rule), `--json` and `batch-bench` emit strict JSON/NDJSON only (never raw text lines), and Stage 3 routes `onWarning`/degraded events into debounced Sentry `reportSilentFallback` (`apps/web-platform/server/observability.ts`)"
  fail_loud: "Symlink escape (`E_SYMLINK_REFUSED`), path escape (`E_OUTSIDE_WORKSPACE`), `knowledge-base/` root (`E_INVALID_WORKSPACE_ROOT`), SHA256 mismatch (`E_WEIGHT_SHA256_MISMATCH`), or `--strict-semantic` missing weights/deps (`E_OFFLINE_MODEL_MISSING` / `ERR_MODULE_NOT_FOUND`) ALWAYS fail loud with non-zero exit; raw query text is NEVER included in any warning or thrown error message"

failure_modes:
  - mode: "Model weights or runtime dep missing on unbootstrapped workstation vs tampered/corrupted weights (`E_WEIGHT_SHA256_MISMATCH`)"
    detection: "Layer: `embedder.mjs › verifyModelDirIntegrity()` + lazy-import classifier + `kb-semantic-cli.mjs` stdout warning / JSON `degraded: true` (missing weights/deps in non-strict mode) or hard non-zero exit (tampered weights / `--strict-semantic`) + `kb-semantic.test.ts` egress-spy + `kb-semantic-guards.test.sh` Guard 2 (Stage 3 adds Sentry `reportSilentFallback` layer)"
    alert_route: "CI failure on guard/bench suite; visible stdout warning on human CLI missing-weight fallback; immediate non-zero abort on tamper or `--strict-semantic`"
  - mode: "SQLite semantic cache corruption, schema/model version mismatch, `SQLITE_BUSY`, or `maxBytes` cap breach"
    detection: "Layer: `store.mjs` `PRAGMA integrity_check` + `meta` version/model check + `PRAGMA busy_timeout = 5000` + `maxBytes` guard returning structured `warnings[]` / `E_INDEX_SIZE_CAP` (tested in `kb-semantic.test.ts` and real-Node `kb-semantic-guards.test.sh`)"
    alert_route: "Structured rebuild warning before atomic unlink+recreate (`0600`); hard failure if rebuild fails twice"
  - mode: "Cache path escape outside `<workspace>/.soleur/cache/kb-semantic/`, `knowledge-base/` root misuse, missing `.soleur/.gitignore`, `$HOME` library write, or symlink traversal"
    detection: "Layer: `paths.mjs` fail-closed realpath + ancestor `lstat` + `knowledge-base/` root guard + `.soleur/.gitignore` self-guard + `embedder.mjs` `useFSCache=false` + `kb-semantic-guards.test.sh` Guard 1 + `kb-semantic.test.ts` `$HOME` zero-touch runtime test"
    alert_route: "Hard process failure (`E_SYMLINK_REFUSED`/`E_OUTSIDE_WORKSPACE`/`E_INVALID_WORKSPACE_ROOT`) + CI gate block"
  - mode: "Bench recall regression (`R@5(heavy) < 0.40`, identity/light delta `<= -0.02`, `gap_hybrid_vs_grep <= 0`, `degraded_count > 0`, or dropped null ranks)"
    detection: "Layer: `scripts/learning-retrieval-bench.sh` Phase 5 `stage3_gate` check + `ST_MIN_ASSERTIONS` self-test floor + `scripts/learning-retrieval-bench.test.sh` (Guard 4)"
    alert_route: "Non-zero bench exit + CI failure blocking Stage 2 promotion"

logs:
  where: "Human CLI stdout warnings (`kb-semantic: WARN ...`), strict JSON/NDJSON on `--json`/`batch-bench`, and committed bench metrics JSON (`knowledge-base/project/learning-retrieval-metrics-2026-12-01.json`); zero raw query text ever logged (never-log-raw-query invariant)"
  retention: "Bench metrics JSON retained in git history; CLI output is session-scoped (zero external log shipping in Stage 1)"

discoverability_test:
  command: "bash scripts/probe-kb-semantic-stage1.sh"
  expected_output: "kb_semantic_stage1=ok"
```

## Encryption Posture

```yaml
at_rest:
  - store: "local_workspace_kb_semantic_cache (<workspace>/.soleur/cache/kb-semantic/index.sqlite)"
    mechanism: "plaintext-exception"
    evidence: "plugins/soleur/lib/kb-semantic/paths.mjs › resolveCachePaths() enforces mode 0700 dir / 0600 SQLite file strictly inside <workspace>/.soleur/cache/kb-semantic/ (refusing knowledge-base/ roots and symlinks, self-writing .soleur/.gitignore, gitignored at .gitignore:77), and store.mjs sets PRAGMA journal_mode = DELETE and PRAGMA secure_delete = ON with derived-only schema (zero queries/user_id). On hosted Stage 3: /mnt/data/workspaces resides on hcloud_volume.workspaces_luks (web-1) / hcloud_volume.workspaces (web-2, both mechanism: luks in scripts/encryption-posture-ledger.json; host-held passphrase qualification per #8624); NOTE that GIT_DATA_STORE_ENABLED=true worktrees live at /var/lib/soleur/worktrees/<id> on the container writable root layer (not workspaces_luks) and will be audited/ledgered in Stage 3."
    defends_against: "Other local OS users reading the cache file (POSIX 0700/0600); git tracking/accidental push of derived embeddings (ADR-235 + .soleur/.gitignore + knowledge-base/ root refusal + session-sync.ts allowlist); SQLite deleted-page text recovery (PRAGMA secure_delete = ON); cross-tenant sibling reads in hosted bwrap sandboxes (ADR-075 workspace containment)."
    does_not_defend: "A same-UID local process, physical theft of an unencrypted developer laptop disk, container root-layer inspection for GIT_DATA_STORE_ENABLED worktrees, or a compromised host kernel/root user on an unlocked LUKS volume (#8624)."
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:local-workstation-cache-not-a-terraform-volume (hosted Stage 3 inherits hcloud_volume.workspaces_luks live_verification: available on /mnt/data/workspaces)"
in_transit:
  - connection: "CLI explicit first-run model download -> Hugging Face Hub (https://huggingface.co + verified HF CDN hosts)"
    enforced_at: "plugins/soleur/lib/kb-semantic-cli.mjs › ensureModelWeights()"
    tls: "HTTPS TLS 1.2+ (Node built-in fetch/undici default TLS; HTTP downgrade and non-allowlisted cross-host redirects refused)"
    cert_verification: "on"
    does_not_defend: "Caller IP / TLS SNI / artifact-revision request telemetry observed by the non-EEA model host (Hugging Face Inc., US — tracked for Chapter V disclosure or first-party GHCR mirror in ADR-337 before Stage 2), or a compromised upstream host (mitigated independently by mandatory SHA256 digest verification against MODEL_MANIFEST in embedder.mjs before atomic rename and load; runtime query paths make zero outbound connections via env.allowRemoteModels=false and HF_HUB_DISABLE_TELEMETRY=1)."
    disclosed_as: "not-publicly-claimed"
exception:
  justification: "Stage 1 local CLI/bench cache is a disposable derived index (derived-only schema, secure_delete=ON, mode 0700/0600, .soleur/.gitignore) of plaintext git-tracked Markdown files already resident in the developer's local workspace; hosted Stage 3 workspaces inherit guest LUKS encryption on /mnt/data/workspaces and explicitly audit GIT_DATA_STORE_ENABLED worktrees."
  tracking_issue: "#12525"
  reevaluate_when: "Stage 3 deploys hosted semantic caches or if local CLI workspaces ever store non-Markdown encrypted secrets inside knowledge-base/."
  expires_on: "2027-02-28"
```

## Architecture Decision (ADR/C4)

### ADR

- **Create** `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` in Phase 3 (provisional ordinal — verified free across all `refs/remotes/origin/*` on 2026-12-01 after confirming `ADR-333`..`ADR-336` are claimed on pushed branches; re-verified before file creation and before merge per `soleur:ship` ADR-Ordinal Collision Gate).
- **One-line decision:** Adopt a 100% local, zero-egress Node 22 hybrid retrieval engine (`node:sqlite` FTS5 + quantized `<=45 MiB` SHA256-pinned ONNX embeddings + Float32 BLOB exact cosine scan + RRF fusion, isolated in `plugins/soleur/lib/kb-semantic/package.json`) stored per workspace under untracked `.soleur/cache/kb-semantic/` (`PRAGMA secure_delete = ON`, `journal_mode = DELETE`, `busy_timeout = 5000`, `.soleur/.gitignore` self-guard, derived-only schema), gated on `scripts/learning-retrieval-bench.sh` (`R@5(heavy) >= 0.40`, identity/light delta `> -0.02`, `gap_hybrid_vs_grep > 0`), rolled out in three stages (Approach A), and clean-room re-implemented without AGPL-3.0 code or remote embedding APIs.

### C4 views

- **Full-model read & enumeration (C4 completeness mandate):** Read all three C4 files in full (`knowledge-base/engineering/architecture/diagrams/spec.c4`, `model.c4`, `views.c4`) and verified `plugins/soleur/test/c4-count-parity.test.sh` passes (`13/13`).
  - **(a) External human actors checked:** `founder` (workspace Owner — already modeled), `supportUser` (remains strictly lexical/Bash-free per ADR-113 — already modeled, unchanged), `contributor`, `emailSender`, `betaContact`, `publicReader` (unaffected).
  - **(b) External systems checked:** No new runtime vendor or sub-processor. CLI explicit one-time weight download fetches a public SHA256-pinned artifact from Hugging Face Hub over anonymous HTTPS (same pattern as `lint-ratchet.py`'s SHA256-pinned PyPI wheel in `model.c4:224`, documented on the component description and in `ADR-337` Chapter V disclosure / first-party mirror evaluation; Stage 3 hosted containers make zero runtime Hugging Face calls because weights are baked during CI Docker build).
  - **(c) Containers/data-stores checked:** `platform.plugin` (adds `.soleur/cache/kb-semantic/` derived cache write surface to its container write-surface inventory), `platform.plugin.kb` (read-only canonical Markdown source), `platform.infra.workspacesVolume` (Stage 3 hosted storage home on `/mnt/data/workspaces`, with `GIT_DATA_STORE_ENABLED` worktree caveat noted in `ADR-337`).
  - **(d) Actor↔surface access relationships checked:** No new tenant access boundary in Stage 1; `supportUser` stays isolated from Bash/semantic runtime.
- **Concrete `.c4` edits in this PR (in-scope Phase 3 deliverable):**
  1. In `knowledge-base/engineering/architecture/diagrams/model.c4`: update `platform.plugin`'s container description (`:224`) to include `.soleur/cache/kb-semantic/` in its user-machine write-surface inventory; add `kbSemantic = component "kb-semantic engine"` inside `platform.plugin` explicitly labeled *"Stage 1 bench-gated engine; not yet wired into CLI `kb-search` or hosted `/api/kb/search` (Stage 2/3)"* describing the local Node 22 `node:sqlite` FTS5 + SHA256-pinned quantized ONNX RRF engine, per-workspace `.soleur/cache/kb-semantic/` (`0700`/`0600`, `secure_delete=ON`, `.soleur/.gitignore`, ADR-235 untracked), zero runtime egress (`allowRemoteModels=false`), and explicit CLI one-time SHA256-pinned weight download; add a strictly **read-only** edge `kbSemantic -> kb "Reads active non-archive Markdown (ADR-174/300 + INDEX.md exclusions)" { technology "File I/O" }`.
  2. In `knowledge-base/engineering/architecture/diagrams/views.c4`: add `platform.plugin.kbSemantic` to `view components of platform.plugin` (`platform.plugin.kb` is already included at `:134`, so the `kbSemantic -> kb` edge renders with zero disconnected boxes).
  3. Regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh` and pass `bash plugins/soleur/test/c4-model-freshness.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

- `ADR-337` is written in Phase 3 **after** Phase 2's empirical bench clears the Stage 3 gate, landing with `status: active` in PR `#13281` for the Stage 1 substrate, measured bench gate, cache/isolation contract, and clean-room decision, while marking Stage 2 (CLI/phase hooks/brand copy) and Stage 3 (hosted Concierge + `/api/kb/search` dark launch) surfaces as `adopting` until PR 2 and PR 3 merge.

## Guard Contract

### Guard 1 — Workspace Containment, `knowledge-base/` Root Refusal, `.soleur/.gitignore` & Symlink Refusal

**Property.** No semantic cache read, write, or corpus scan may resolve outside the declared `<workspaceRoot>`, land inside `knowledge-base/`, remain git-trackable in an external customer repo, touch `$HOME`, or traverse any symbolic link (including ancestor directories and SQLite sidecars).

**Assembly.** Every cache path and corpus file read flows through two chokepoints in `plugins/soleur/lib/kb-semantic/paths.mjs`: `resolveCachePaths(workspaceRoot)` (checking segment-level `knowledge-base` root refusal, `realTarget === realRoot || realTarget.startsWith(realRoot + path.sep)` containment, ancestor `lstatSync` on `.soleur` / `.soleur/.gitignore` / `.soleur/cache` / `.soleur/cache/kb-semantic`, file `lstatSync` on `index.sqlite` / `-wal` / `-shm` / `-journal`, self-writing `.soleur/.gitignore` via `O_CREAT | O_EXCL | O_NOFOLLOW` + `fdatasyncSync`, and pre-creating `index.sqlite` `0600`) and `collectIndexableMarkdownFiles(workspaceRoot, scope)` + `readFileNoFollow()` (`openSync(O_RDONLY | O_NOFOLLOW | O_NONBLOCK)` + `fstatSync(fd)` + `realpathSync` prefix check). Library `$HOME` isolation flows through `plugins/soleur/lib/kb-semantic/embedder.mjs` (`useFSCache = false`, `cacheDir = modelDir`) and `paths.mjs › resolveModelDir()`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `O_NOFOLLOW` / `isSymbolicLink()` check in `paths.mjs › collectIndexableMarkdownFiles()` / `readFileNoFollow()` while a fixture contains a symlinked `.md` pointing to `/etc/hostname` | RED |
| 2 | Remove the `knowledge-base/` segment root check in `paths.mjs › resolveCachePaths()` while a fixture passes `<ws>/knowledge-base` as `workspaceRoot` (simulating `session-sync.ts` auto-commit hazard) | RED |
| 3 | Remove the trailing `path.sep` on `realpath` containment in `paths.mjs` while a sibling-prefix path `<ws>-evil/secret.md` is targeted | RED |
| 4 | Remove the ancestor/sidecar `lstatSync` check in `paths.mjs › resolveCachePaths()` while a fixture plants a symlink at `.soleur/cache` or `index.sqlite-wal` | RED |
| 5 | Remove the `.soleur/.gitignore` self-write in `paths.mjs › resolveCachePaths()` while a fixture runs `git check-ignore` in a fresh `git init` repo with no root `.gitignore` | RED |
| 6 | Flip `env.useFSCache = false` to `true` in `embedder.mjs` (or read `process.env.HOME` in `resolveModelDir()`) while `$HOME` points to a non-writable sentinel dir | RED |
| 7 | Add a SECOND symlinked `.md` file AFTER a valid first `.md` file in `knowledge-base/project/learnings/` (proving every member is inspected) | RED |
| 8 | Short-circuit Guard-1 dispatch in `kb-semantic-guards.test.sh` so 0 cases execute (`CASES_RUN < MIN_CASES` ADR-193 anti-vacuity floor) | RED |
| 9 | Harness mutation: invert the expected exit code in `kb-semantic-guards.test.sh` for the symlink-escape case without touching `paths.mjs` | RED |
| 10 | Must-PASS non-canonical input: nested `knowledge-base/project/specs/feat-demo/sub/notes.md` inside a plain non-git workspace whose path contains spaces | PASS |

**Anchor.** `kb-semantic-guards.test.sh` (zero-`node_modules`, ADR-193 `guard-vacuity-floor.test.sh`-enrolled) combines syntax-anchored static checks (zero `homedir()` / `process.env.HOME` in `plugins/soleur/lib/kb-semantic/*.mjs` and `kb-semantic-cli.mjs`) with live runtime filesystem tests (temp workspaces + fresh `git init` customer-repo `git check-ignore`), while `kb-semantic.test.ts` (under `test-bun`) asserts zero `$HOME` access during live `@huggingface/transformers` loading.

### Guard 2 — Zero-Egress Runtime, SHA256 Weight Pinning & Downloader Hygiene

**Property.** Runtime model loading and semantic querying must perform zero outbound network dials (`env.allowRemoteModels = false`, `HF_HUB_DISABLE_TELEMETRY=1`), must fail loud on any symlinked, oversized (`>45 MiB`), non-permissive-license, or SHA256-mismatched model/tokenizer file, and explicit CLI weight download must refuse HTTP downgrade, non-allowlisted redirects, credential forwarding, or unverified rename.

**Assembly.** Every ONNX model load flows through one chokepoint: `plugins/soleur/lib/kb-semantic/embedder.mjs › loadVerifiedPipeline(modelDir, modelId)` calling `embedder.mjs › verifyModelDirIntegrity(modelDir, modelId)` (`O_RDONLY | O_NOFOLLOW | O_NONBLOCK` + `fstatSync`). Every explicit CLI bootstrap download flows through `plugins/soleur/lib/kb-semantic-cli.mjs › ensureModelWeights()`, which uses `redirect: "manual"` (`MAX_REDIRECTS = 5`), validates every hop's HTTPS/port-443/no-creds/dot-anchored host allowlist, strips `HF_TOKEN`/cookies, enforces streaming byte caps, and verifies SHA256 + `fdatasyncSync` before atomic `renameSync`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Flip `env.allowRemoteModels = false` to `true` (or delete the assignment) in `embedder.mjs` while running under `NODE_OPTIONS=--import=<egress-spy.mjs>` in `kb-semantic.test.ts` | RED |
| 2 | Flip one byte in a SECOND manifest file (`tokenizer.json`) after `onnx/model_quantized.onnx` passes SHA256 verification (proving every manifest file is verified AND fails loud with `E_WEIGHT_SHA256_MISMATCH` rather than degrading to FTS5) | RED |
| 3 | Replace a manifest file in `modelDir` with a symlink to a valid file outside `modelDir` (proving `verifyModelDirIntegrity` rejects symlinks via `O_NOFOLLOW`) | RED |
| 4 | Mutate `MODEL_MANIFEST` declared total size to `> 47_185_920` bytes (or swap a model license to `AGPL-3.0`) without changing runtime files | RED |
| 5 | Remove the `redirect: "manual"` off-allowlist check, HTTP-downgrade refusal, `HF_TOKEN` strip, streaming byte cap, or temp-file unlink-on-mismatch in `kb-semantic-cli.mjs › ensureModelWeights()` against injected `fetchImpl` in `kb-semantic.test.ts` | RED |
| 6 | Short-circuit Guard-2 test dispatch so 0 assertions execute (anti-vacuity floor check) | RED |
| 7 | Harness mutation: stub `verifyModelDirIntegrity` to always return `ok: true` in the test harness without changing `embedder.mjs` | RED |
| 8 | Must-PASS non-canonical input: valid SHA256-verified synthetic weight bundle stored in a custom `SOLEUR_KB_SEMANTIC_MODEL_DIR` outside the repo root | PASS |

**Anchor.** Pinned SHA256 digests, per-file byte sizes, and permissive licenses live in committed `MODEL_MANIFEST` inside `plugins/soleur/lib/kb-semantic/embedder.mjs` (reviewed against upstream Hugging Face commit SHAs in `ADR-337`); live egress interception (`NODE_OPTIONS=--import=<egress-spy.mjs>`) and injected `fetchImpl` tests assert the network invariants directly.

### Guard 3 — ADR-174 / ADR-300 / `INDEX.md` Exclusion, Scope Isolation & Content-Hash Freshness

**Property.** The indexer must exclude all `**/archive/**`, `INDEX.md`, and flat `knowledge-base/project/specs/<feature>/*` scratch files (retaining `spec.md`, `tasks.md`, and nested subdirs), isolate incremental deletion pruning per `--scope` (removing deleted rows from both `chunks` and `chunks_fts` under `PRAGMA secure_delete = ON`), and re-index any file whose bytes change even when mtime is preserved.

**Assembly.** Corpus filtering flows solely through `plugins/soleur/lib/kb-semantic/paths.mjs › isIndexableKbRelativePath(relPath, scope)` + `SCOPE_PREFIXES`, and incremental staleness/deletion flows solely through `plugins/soleur/lib/kb-semantic/store.mjs › syncCorpus()` comparing `sha256(fileBytes)` against `documents.content_sha256` and synchronizing `chunks` + standalone `chunks_fts` inside `BEGIN IMMEDIATE` with `PRAGMA secure_delete = ON` + `PRAGMA incremental_vacuum`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `archive/` or `INDEX.md` exclusion clause in `paths.mjs › isIndexableKbRelativePath()` on a fixture containing active learnings, `archive/old.md`, and `INDEX.md` | RED |
| 2 | Allow flat `knowledge-base/project/specs/feat-x/session-state.md` after a valid `spec.md` in the same feature dir (second-member check) | RED |
| 3 | Replace `content_sha256` comparison in `store.mjs › syncCorpus()` with `mtimeMs` comparison while a test edits file bytes and restores mtime via `utimesSync` | RED |
| 4 | Remove scope-prefix filtering (`>=`/`<`) on deletion pruning in `store.mjs › syncCorpus()` so indexing `--scope adrs` wipes previously indexed `--scope learnings` rows | RED |
| 5 | Drop the `DELETE FROM chunks_fts` sync statement inside `store.mjs › syncCorpus()` so a deleted file still returns a ghost hit from `chunks_fts` | RED |
| 6 | Short-circuit Guard-3 test dispatch so 0 cases run (`CASES_RUN < MIN_CASES`) | RED |
| 7 | Harness mutation: invert the `generate-kb-index.sh` parity diff check in `kb-semantic-guards.test.sh` without changing `paths.mjs` | RED |
| 8 | Must-PASS non-canonical input: nested `knowledge-base/project/specs/feat-x/diagrams/flow.md` alongside `spec.md` and `tasks.md` under `--scope all` | PASS |

**Anchor.** Exclusion parity is cross-checked in `kb-semantic-guards.test.sh` against the live output of `scripts/generate-kb-index.sh` on a shared synthetic fixture tree (independent oracle, not a self-copy).

### Guard 4 — Bench Gate Anti-Vacuity, Strict-Semantic Enforcement & Non-Regression Floor

**Property.** `scripts/learning-retrieval-bench.sh` must never silently drop null ranks, must reject partial/null/empty-corpus paraphrase caches that would bypass `COST_CEILING_USD`, must fail loud if hybrid retrieval degrades (`--strict-semantic` / `degraded_count > 0` / row count mismatch), and must exit non-zero if `R@5(heavy, hybrid) < 0.40`, `delta_identity <= -0.02`, `delta_light <= -0.02`, or `gap_hybrid_vs_grep <= 0`.

**Assembly.** Bench gating and ranking flow through `scripts/learning-retrieval-bench.sh` Phase 0 (non-vacuous type-checked pre-gate cache coverage + `phase0_cost_gate`), Phase 3 (`run_hybrid_batch_ranks` invoking `kb-semantic-cli.mjs batch-bench --strict-semantic` + row-conservation check + `rank_paths_min_rank` + `--slurpfile` `synced_to`), and Phase 5 (`phase5_emit_metrics` + single-`jq` `stage3_gate`), verified by `scripts/learning-retrieval-bench.sh --self-test` (`ST_MIN_ASSERTIONS`) and `scripts/learning-retrieval-bench.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop null ranks (`select(.rank != null)`) in `phase5_emit_metrics` on a fixture containing missed queries (inflating `R@5`) | RED |
| 2 | Allow a partial `--cache-paraphrases` file (missing 1 of N selected paths, or containing `null` `.light`/`.heavy`, or empty corpus) to zero out `phase0_cost_gate`, or fail to filter superset cache entries in Phase 3 | RED |
| 3 | Bypass `stage3_gate` when `r5_heavy_hybrid = 0.35` (below `0.40`) on a synthetic second-item miss after a first-item hit, OR when `degraded_count = 1` | RED |
| 4 | Precondition-holds-property-fails: satisfy `r5_heavy_hybrid = 0.50 >= 0.40`, `gap_hybrid_vs_grep > 0`, and `degraded_count = 0`, BUT set `delta_identity = -0.03` (`<= -0.02`, regressing exact-match recall) | RED |
| 5 | Harness mutation: lower `ST_MIN_ASSERTIONS` below the executed assertion count or silence a failing gate assertion in `learning-retrieval-bench.test.sh` | RED |
| 6 | Must-PASS non-canonical input: warm full-coverage `--cache-paraphrases` fixture with `N > 2000` simulated paths where API cost is `$0.00` (proving `phase0_cost_gate` allows zero-API-cost cached runs without lowering the cold-run `$5.00` ceiling) | PASS |

**Anchor.** `scripts/learning-retrieval-bench.test.sh` runs under `scripts/test-all.sh` (`scripts/learning-retrieval-bench` shard) with `WEIRD_TMP` + `env -i` over synthetic corpora whose exact expected `R@5` ratios are mathematically derived independently of the bench script.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #4206] ADR drafted via `/soleur:architecture create 'Adopt embeddings-based KB retrieval'` covering the 5 scope items above." | FR1 / Phase 3 / `ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` + C4 updates | mapped |
| 2 | "[issue #4206] Bench gate defined and recorded in ADR before implementation begins." | FR1 / Phase 2 & Phase 3 / `scripts/learning-retrieval-bench.sh` + `ADR-337` | mapped |
| 3 | "[issue #4206] If ADR approves: separate implementation issue filed (this issue closes when ADR is decided, not when embeddings ship)." | Phase 4 / Stage 2 & Stage 3 follow-up issues (`blocked-by #4206`) | mapped |
| 4 | "[issue #12525] Local embeddings over `knowledge-base/` shards (learnings, ADRs, specs) with a `kb-search --semantic` path; keep the markdown corpus as source of truth — the index is derived, not canonical." | Core local hybrid engine (`plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs` supporting `--scope learnings\|adrs\|specs\|all`, Markdown canonical, `.soleur/cache/kb-semantic/` derived) mapped in Phase 1; `kb-search --semantic` skill wiring sequenced to Stage 2 PR 2 | mapped (engine) / descoped (CLI skill wiring) — justification: Brainstorm Approach A & `#4206` mandate empirical bench gate (`R@5(heavy) >= 0.40`) and accepted ADR before exposing `--semantic` to CLI users; tracked in Stage 2 follow-up issue blocked by `#4206`. |
| 5 | "[spec FR4] Automatically run a tightly bounded semantic recall lookup (hard top-K cap, e.g. top 3–5 ranked paths + concise frontmatter descriptions/snippets, scoped to active learnings/ADRs/specs) at the entry of `brainstorm`, `plan`, `work`, and `review` phases." | — | descoped — justification: Sequenced into Stage 2 (PR 2) per Brainstorm Approach A (Approach C big-bang rejected), CPO sign-off (hosted Concierge UX isolation + `Post-MVP / Later` discipline), and `skill-body-budget.json` (10–36 B headroom on `plan`/`work`/`review`); tracked in Stage 2 follow-up issue blocked by `#4206`. |
| 6 | "[spec FR5] Update `knowledge-base/marketing/brand-guide.md:483` and `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md:72` in the same release arc that exposes semantic retrieval to users" | — | descoped — justification: Must ship atomically with Stage 2 (when semantic retrieval becomes user-facing), not in Stage 1 where no user-facing surface exposes embeddings yet; tracked in Stage 2 follow-up issue with CPO register-strict copy condition. |
| 7 | "[issue #1715 + spec FR6] Full-text search indexing (sqlite FTS or in-memory index) for knowledge-base content search... Upgrade `apps/web-platform/app/api/kb/search/route.ts` / `server/kb-reader.ts` to use the shared hybrid engine behind a Flagsmith runtime flag" | Shared `node:sqlite` FTS5 + ONNX engine built in Phase 1 (`plugins/soleur/lib/kb-semantic/`); hosted `/api/kb/search`, Dockerfile weights, Flagsmith dark launch, `disk-monitor.sh`, and 72h OOM soak sequenced to Stage 3 PR 3 | mapped (shared FTS5+ONNX engine) / descoped (hosted integration) — justification: Brainstorm Approach A sequences hosted rollout to Stage 3 (PR 3) after Stage 1 bench pass and Stage 2 CLI dogfooding, isolating `Dockerfile`, `agent-outer-wrap.ts`, and `web-1` ADR-062 RAM caps; `#1715` and `#12525` remain open and tracked in Stage 3 follow-up issue. |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Shared Node 22 4+1 engine + isolated package manifest (`plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs`, `kb-semantic-cli.mjs`, `package.json`, `package-lock.json`, `.npmrc`, `NOTICE`) (Phase 1) | asks 4, 7 (`#12525`: "Local embeddings over `knowledge-base/` shards (learnings, ADRs, specs)... keep the markdown corpus as source of truth — the index is derived, not canonical"; `#1715`: "Full-text search indexing (sqlite FTS or in-memory index)") | asked |
| Lockfile-sync & Dependabot/dual-lockfile census wiring (`.github/workflows/ci.yml`, `assert-dependabot-drain.py` + `.test.sh`, `lint-dual-lockfile.sh` + `.test.sh`, `adhoc-npm-install-pin-table.test.ts`, `close-superseded-dependabot-prs.sh`) (Phase 1) | — | inferred — justification: Required by ADR-191 / commit `48a0c09199` isolated-package parity contract so the 6th `package-lock.json` is CI-checked in `guards-ruleset` (`lockfile-sync` + `aggregate` `:1130`), installed in `test-bun`, and tracked in all lockfile-floor tests without bloating root `package.json`. |
| `scripts/probe-kb-semantic-stage1.sh` (Phase 1) | — | inferred — justification: Required by `hr-observability-as-plan-quality-gate` (plan Phase 2.9 / preflight Check 10) for a fast (<15s), no-SSH, allowlisted-verb `discoverability_test.command` returning a literal stdout string. |
| `plugins/soleur/test/kb-semantic.test.ts`, `kb-semantic-guards.test.sh`, `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv` (Phase 1) | — | inferred — justification: Required by `cq-write-failing-tests-before`, plan Phase 2.12 Guard Contract, and `scripts-shard-totality.test.sh` to enforce containment, zero-egress, SHA256 pinning, and ADR-174 parity in CI. |
| `scripts/learning-retrieval-bench.sh`, `learning-retrieval-bench.test.sh`, `learning-retrieval-metrics-2026-12-01.json` (Phase 2) | ask 2 (`spec.md` FR1: "Plug a synchronous ranked-path retriever function for the local hybrid engine into `scripts/learning-retrieval-bench.sh` ... Re-baseline the bench on the current learnings corpus and verify ALL gate criteria pass before Stage 2 ships") | asked |
| `ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` (Phase 3) | asks 1–2 (`#4206`: "ADR drafted via `/soleur:architecture create 'Adopt embeddings-based KB retrieval'` covering the 5 scope items above" + "Bench gate defined and recorded in ADR before implementation begins") | asked |
| C4 updates (`model.c4`, `views.c4`, `model.likec4.json`) + `nfr-register.md` (`NFR-048`) (Phase 3) | — | inferred — justification: Mandatory deliverable per `wg-architecture-decision-is-a-plan-deliverable` (plan Phase 2.10) whenever a plan introduces a new architectural substrate/write surface so recorded C4 + NFR register do not lag the ADR. |
| Stage 2 & Stage 3 follow-up GitHub issues (Phase 4) | ask 3 (`#4206`: "If ADR approves: separate implementation issue filed") + `plan/SKILL.md` §6 Deferral tracking check | asked |

### Split Assessment

- Subsystems touched (Stage 1 PR `#13281`): **3** — `knowledge-base`, `plugins/soleur`, `scripts` (plus mechanical lockfile-sync/test-bun wiring in `.github/workflows/ci.yml` and 1-line lockfile inventory entry in `apps/web-platform/test/adhoc-npm-install-pin-table.test.ts`)
- Planned files (Stage 1 PR `#13281`): **29** (14 created incl. isolated package manifest/lockfile/NOTICE, 15 edited incl. 4 mechanical lockfile-census parity files mirroring commit `48a0c09199`) | Estimated changed lines: **~1,250** (engine + offline tests + bench updates + ADR + auto-generated `model.likec4.json` + lockfile)
- Thresholds: `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines
- Recommendation: **split — already split along Brainstorm Approach A's 3-PR seam**: PR 1 (`#13281`, Stage 1: isolated 4+1 engine + bench gate + empirically backed ADR/C4, resolving `#4206`) → PR 2 (Stage 2: CLI `kb-search --semantic` + phase hooks + brand copy) → PR 3 (Stage 3: hosted Concierge + `/api/kb/search` + Dockerfile + Flagsmith + LUKS disk monitor + 72h OOM soak, resolving `#12525` & `#1715`). Within Stage 1, the engine and bench gate are indivisible because Phase 2 proves the model/RRF parameters that Phase 3 records in `ADR-337`; planned files and estimated lines exceed thresholds primarily due to the 4 mandatory lockfile-census parity files, generated `model.likec4.json`, offline tests, lockfile, and ADR prose.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

### Functional Requirements

- [ ] **AC1 (Isolated package & 4+1 adapter-decoupled hybrid engine):** `plugins/soleur/lib/kb-semantic/` carries an isolated `package.json` (`"name": "kb-semantic"`, `"private": true`, `"type": "module"`, `@huggingface/transformers` only + `sharp >= 0.35.5` clearing `GHSA-wq5f-xc86-pv6w`, no duplicate `onnxruntime-node`), `package-lock.json` (generated with exact `npm@11.21.1`), `.npmrc` (`min-release-age=3`), and `NOTICE` (leaving root `package.json` unchanged, wired into `.github/workflows/ci.yml` `guards-ruleset` `lockfile-sync` + `member lockfile-sync` at `:1130` and `test-bun` install/cache, `assert-dependabot-drain.py` + `.test.sh`, `lint-dual-lockfile.sh` + `.test.sh`, `adhoc-npm-install-pin-table.test.ts`, and `close-superseded-dependabot-prs.sh`); `npm ci --ignore-scripts` inside `plugins/soleur/lib/kb-semantic/` installs and runs ONNX CPU inference cleanly; the 4 offline-core modules (`paths.mjs`, `store.mjs`, `embedder.mjs`, `search.mjs`) build and query a `node:sqlite` (`busy_timeout = 5000` first, `auto_vacuum = INCREMENTAL`, `journal_mode = DELETE`, `secure_delete = ON`, `BEGIN IMMEDIATE`, `maxBytes = 256 MiB`, parameterized queries, derived-only schema) 4-column standalone `chunks_fts` + Float32 ONNX RRF hybrid index (`1,800/200` chunks with Chunk 0 frontmatter capture, per-model `pooling: "cls"|"mean"`, length-sorted `batchSize = 16` document embedding, bounded-LRU `Float32Array` matrix cache invalidated on `(PRAGMA data_version, localWriteCounter)`, `--scope learnings|adrs|specs|all`), returning workspace-root-relative POSIX paths, refreshing incrementally via SHA256 content hash, pruning deleted files per scope (`>=`/`<`), sanitizing FTS5 queries (`OR`-joined capped top-32 Unicode tokens), rebuilding corrupt DBs atomically (max 1 retry), and returning structured `{ degraded, reason, warnings }` without writing raw text to stdout inside library modules; CLI + explicit downloader sit separately at `plugins/soleur/lib/kb-semantic-cli.mjs`.
- [ ] **AC2 (Containment, privacy & zero-egress guards):** `plugins/soleur/test/kb-semantic-guards.test.sh` (zero-`node_modules`, real `node`, ADR-193 `guard-vacuity-floor.test.sh` & `lint-trap-tempfile-ownership.py` compliant) and `plugins/soleur/test/kb-semantic.test.ts` pass all Guard 1–3 mutation rows: `<workspace>/.soleur/cache/kb-semantic/` (`0700`/`0600` pre-created), self-written `.soleur/.gitignore` (`*\n`, `O_CREAT | O_EXCL | O_NOFOLLOW` + `fdatasyncSync`) verified in a fresh `git init` repo with no root `.gitignore`, fail-closed refusal of `knowledge-base/` segment roots (`E_INVALID_WORKSPACE_ROOT`), sibling-prefix paths (`E_OUTSIDE_WORKSPACE`), and symlinks (`O_RDONLY | O_NOFOLLOW | O_NONBLOCK`, `E_SYMLINK_REFUSED`), bare-repo skip (while permitting plain non-git dirs), ADR-174 + `INDEX.md` parity against `scripts/generate-kb-index.sh`, `env.allowRemoteModels = false` + `useFSCache = false` + `HF_HUB_DISABLE_TELEMETRY=1`, live egress-spy proving zero outbound dials, zero `$HOME` access, `ensureModelWeights()` `redirect: "manual"` + streaming byte-cap + `fdatasyncSync` security rows, `ERR_MODULE_NOT_FOUND` graceful non-strict fallback vs `--strict-semantic` fail-loud (tested in isolated temp copy / injected importer seam), fail-loud `E_WEIGHT_SHA256_MISMATCH`, and never-log-raw-query invariant across warnings and errors.
- [ ] **AC3 (Bench integration & Stage 3 empirical proof):** `scripts/learning-retrieval-bench.sh` honors all immutable cross-repo pins, verifies non-vacuous type-checked `--cache-paraphrases` coverage BEFORE `phase0_cost_gate` (preserving `refuse_malformed_api_key` before Phase 1), supports single-pass deterministic `sha256(seed+"\n"+path)` `--sample 1500` query subsetting (unioning present `FIXTURE_SEEDS` up to exact `min(K, N)`, `< $5.00`) over the FULL 3,398-file indexed corpus, filters Phase 3 to selected queries, reuses `--corpus-count-override`, uses `--slurpfile` temp-file `synced_to` lookup (`| add // {}`), forces `NO_PARAPHRASE=1` for `kbsearch` under `--hybrid` in main driver, runs `kb-semantic-cli.mjs batch-bench --strict-semantic` once via stdout-only capture (asserting `output_rows == 3 * sampled_query_count` and `degraded_count == 0`) scored through `rank_paths_min_rank`, preserves null ranks via `--argjson rank null`, wires `OUTPUT_DIR` / `--metrics-only`, emits `schema: 3` (all 19 `schema: 2` keys intact), and commits `knowledge-base/project/learning-retrieval-metrics-2026-12-01.json` with `stage3_gate.passed === true` (`R@5(heavy, hybrid) >= 0.40`, `delta_identity > -0.02`, `delta_light > -0.02`, `gap_hybrid_vs_grep > 0`, `degraded_count == 0`, recording `sampled_query_count`, `sample_seed`, and Wilson 95% CI lower bound `r5_heavy_ci95_low`).
- [ ] **AC4 (`ADR-337` locked with measured data):** `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` (ordinal re-verified free across all `refs/remotes/origin/*` before creation and merge) exists with `status: active`, covering all 5 `#4206` axes with Phase 2's measured results, Stage 2 paraphrase disposition, `web-1` ADR-062 RAM concurrency + bounded-LRU cache topology, HephaestusNG AGPL-3.0 clean-room provenance, zero runtime egress + `NOTICE` attribution, Chapter V Hugging Face / mirror disclosure, Art. 6/17/30 boundary, derived-only schema invariant, `#8624` LUKS + `GIT_DATA_STORE_ENABLED` worktree qualification, and Stage 2 atomic brand-copy timing.
- [ ] **AC5 (C4 & NFR parity):** `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, and regenerated `model.likec4.json` model `platform.plugin.kbSemantic` (labeled Stage 1 bench-gated) with its read-only `kb` edge and updated `platform.plugin` write-surface description; `nfr-register.md` carries `### NFR-048: Local Semantic Retrieval & Index Integrity` under `## Data Quality` with `## Summary` updated (`48 → 49`) and `Last updated: 2026-12-01`; `bash plugins/soleur/test/c4-model-freshness.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh` pass.
- [ ] **AC6 (Follow-up tracking & non-closure):** Stage 2 and Stage 3 follow-up GitHub issues are created in milestone `Post-MVP / Later` with verified labels (`type/feature`, `domain/engineering`, `priority/p2-medium`), `--add-blocked-by` links, and CPO/CMO/GDPR/Architecture conditions embedded; PR `#13281` body uses `Closes #4206` and `Ref #12525`, `Ref #1715` (keeping `#12525` and `#1715` open) and states clean-room provenance + zero runtime egress upfront.

### Non-Functional Requirements

- [ ] **NFR1 (Supply-chain & license integrity):** Added npm package (`@huggingface/transformers` Apache-2.0, `sharp >= 0.35.5` clearing `GHSA-wq5f-xc86-pv6w`, 0 `WATCHED_PACKAGES` hits) and pinned ONNX bundle (`<= 45 MiB`, MIT/Apache-2.0) carry permissive licenses only and pass `dependency-review` + `npm audit --omit=dev`; isolated `plugins/soleur/lib/kb-semantic/package-lock.json` is generated with `npm@11.21.1` under `.npmrc` (`min-release-age=3`); unit test asserts `MODEL_MANIFEST` total bytes `<= 47_185_920` and license allowlist.
- [ ] **NFR2 (Zero runtime egress & bounded concurrency):** Runtime query/index paths make zero outbound network calls (verified by egress-spy) and enforce `intraOpNumThreads <= 2`, `maxConcurrent === 1`, and bounded-LRU vector cache (`maxCachedWorkspaces = 2` / `64 MiB`) (verified by unit tests in `kb-semantic.test.ts`).
- [ ] **NFR3 (Deterministic offline test suite):** `kb-semantic.test.ts`, `kb-semantic-guards.test.sh`, and `learning-retrieval-bench.test.sh` run 100% offline with synthesized fixtures and zero dependency on live external APIs or concurrent worktree state (`cq-ac-must-not-depend-on-concurrent-sessions`).
- [ ] **NFR4 (NFR register assessment):** `knowledge-base/engineering/architecture/nfr-register.md` carries `### NFR-048: Local Semantic Retrieval & Index Integrity` with updated `## Summary` totals (`48 → 49`).

### Quality Gates

- [ ] `bun test plugins/soleur/test/kb-semantic.test.ts`, `bash plugins/soleur/test/kb-semantic-guards.test.sh`, `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/guard-vacuity-floor.test.sh`, and `scripts/suite-shard-legs.tsv` + `scripts/suite-durations.tsv` shard totality checks all pass.
- [ ] Lockfile & CI umbrella ratchets pass: `bash scripts/lint-umbrella-aggregate.sh`, `bash scripts/lint-dual-lockfile.sh`, `bash scripts/lint-dual-lockfile.test.sh`, `bash scripts/lint-workflow-install-sites.sh`, `python3 scripts/assert-dependabot-drain.py`, `bash scripts/assert-dependabot-drain.test.sh`.
- [ ] `scripts/learning-retrieval-bench.sh --self-test` and `bash scripts/learning-retrieval-bench.test.sh` pass with bumped `ST_MIN_ASSERTIONS` and `MIN_CASES`.
- [ ] Existing parity/lockstep tests remain green: `plugins/soleur/test/kb-caches-untracked.test.sh`, `plugins/soleur/test/kb-search-lockstep.test.sh`, `plugins/soleur/test/kb-search-support-path.test.sh`, `bun test plugins/soleur/test/components.test.ts`, and `bash scripts/probe-kb-semantic-stage1.sh` outputs `kb_semantic_stage1=ok` (verified under Node 22 + bash 5.2 as well as local toolchain).
- [ ] `soleur:review` (including `soleur:engineering:review:user-impact-reviewer`) and `soleur:gdpr-gate` work-exit pass complete with zero unresolved Critical findings.

## Domain Review

**Domains relevant:** Engineering, Product, Legal, Marketing, Operations (carried forward from brainstorm `2026-12-01-kb-semantic-memory-brainstorm.md` `## Domain Assessments`, plus fresh plan-time CPO sign-off, Phase 2.7 `soleur:gdpr-gate`, and Plan Review named CTO + CMO seats).

**Brainstorm-recommended specialists:** `soleur:gdpr-gate` (recommended by CLO for plan Phase 2.7 and work Phase 2 exit — executed in Phase 2.7: **0 Critical (`GDPR-Art-9`) findings**, 6 `Important` findings folded inline into `paths.mjs`, `store.mjs`, `embedder.mjs`, `search.mjs`, `kb-semantic-cli.mjs`, `ADR-337`, and Stage 2/3 tracking issues). No other specialists were named in brainstorm domain assessments.

### Engineering (CTO)

**Status:** reviewed (brainstorm carry-forward + Plan Review devex/eng-strategy seat)
**Assessment:** Rejects cloud embeddings + Supabase `pgvector` and pure-vector search. Recommends Node 22 `node:sqlite` FTS5 + quantized local ONNX embeddings (RRF fusion), isolated in `plugins/soleur/lib/kb-semantic/package.json` (never bloating root `package.json` across 26 `.github/workflows/` `npm ci --ignore-scripts` sites or duplicating `onnxruntime-node`), gated on `#4206` ADR + `learning-retrieval-bench.sh` (`R@5(heavy) >= 0.40`, identity/light delta `> -0.02`), content-hash freshness, and staged rollout (Approach A).

### Product (CPO)

**Status:** reviewed — **Plan-Time CPO Sign-Off: Approved with conditions** (`requires_cpo_signoff: true`)
**Assessment:** Confirmed Stage 1 (`PR #13281`) is strategically sound, tightly scoped to `#4206`'s empirical ADR+bench gate, exposes zero unverified user surfaces, and satisfies the `single-user incident` trust boundary. Non-blocking conditions folded into Stage 2/3 follow-up issues: (1) register-strict Stage 2 copy (`brand-guide.md:483` & `recruitment-messaging-templates.md:78` Technical register; `2026-05-12-company-as-a-service-platform.md:72` plain General register); (2) suppress developer-register `kb-semantic: WARN` on passive phase hooks inside hosted Concierge between Stage 2 and Stage 3 until weights are baked; (3) keep Stage 2 & Stage 3 in milestone `Post-MVP / Later` so Phase 4 founder recruitment (`#1439`) remains unblocked.

### Legal (CLO)

**Status:** reviewed (brainstorm carry-forward + Phase 2.7 `soleur:gdpr-gate` pass: 0 Critical, 6 Important folded inline)
**Assessment:** Conditional go for 100% local in-process scope subject to: (1) AGPL-3.0 clean-room record from HephaestusNG + permissive-only dep/weight license audit with SHA256 pins + `NOTICE`; (2) zero outbound runtime API egress + `HF_HUB_DISABLE_TELEMETRY=1` + Chapter V Hugging Face / first-party mirror disclosure; (3) per-workspace cache strictly outside `$HOME` and outside `knowledge-base/` (`0700`/`0600`, `.soleur/.gitignore`, `PRAGMA secure_delete = ON`, derived-only schema) with Art. 17 erasure; (4) never-log-raw-query invariant; (5) atomic register-strict brand copy qualification in Stage 2; (6) `soleur:gdpr-gate` work Phase 2 exit + `soleur:legal:clo` review before Stage 2/3 release.

### Marketing (CMO)

**Status:** reviewed (brainstorm carry-forward + Plan Review messaging-risk seat)
**Assessment:** Core brand wedge is git-owned, human-editable Markdown memory. Stage 1 exposes zero user-facing semantic surfaces, so public claims remain truthful during PR `#13281`; `model.c4` explicitly labels `kbSemantic` as Stage 1 bench-gated, PR `#13281`/`ADR-337` lead with empirical falsification + clean-room provenance + zero runtime egress, and Stage 2 atomically updates the 3 live claims per register split (keeping `#8624` LUKS wording strictly out of the General-register blog post).

### Operations (COO)

**Status:** reviewed (carried forward from brainstorm)
**Assessment:** Zero marginal opex (`$0/mo`, no new vendor). Stage 1 enforces the `<=45 MiB` weight cap, lazy loading, `intraOpNumThreads <= 2`, and `maxConcurrent = 1` inside the shared engine so Stage 3 can safely bake weights under `/usr/local/share/soleur/models/` above `BUILD_VERSION`, keep canary boot weight-free under `1536m`, protect `4096m` prod cap (ADR-062), add `/mnt/data/workspaces` to `disk-monitor.sh`, and run a 72h `class=OOM` soak.

### Product/UX Gate

**Tier:** none (verified mechanically against `plugins/soleur/skills/brainstorm/references/ui-surface-terms.md`: zero files in `## Files to Create` or `## Files to Edit` match UI globs or touch user-facing pages/components; Stage 3 hosted search is also an invisible backend upgrade behind existing `SearchOverlay`).

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **AT1 (`unit`):** Given a synthetic workspace with 10 active KB Markdown files across `learnings/`, `adrs/`, and `specs/` and a deterministic mock embedder, when `syncCorpus()` indexes and `hybridSearch()` queries with paraphrased terms not present lexically, then the semantically matching document ranks in top-3 via RRF while exact-keyword queries rank the exact-match document `#1`, returning workspace-root-relative POSIX paths (`knowledge-base/...`).
- **AT2 (`unit`):** Given an indexed workspace, when one file's bytes change with `mtime` restored via `utimesSync` AND a second file is deleted, then `syncCorpus()` re-indexes only the modified file, deletes the removed file from `documents`, `chunks`, and `chunks_fts` under `PRAGMA secure_delete = ON`, and preserves rows belonging to other scopes.
- **AT3 (`integration`):** Given a workspace containing `knowledge-base/INDEX.md`, `knowledge-base/project/learnings/archive/old.md`, `knowledge-base/project/specs/feat-a/session-state.md`, `knowledge-base/project/specs/feat-a/spec.md`, and `knowledge-base/project/specs/feat-a/nested/design.md`, when `collectIndexableMarkdownFiles(ws, "all")` runs under real `node`, then its file set matches `scripts/generate-kb-index.sh`'s ADR-174 set exactly (`INDEX.md`, `archive/old.md`, and flat `session-state.md` excluded; `spec.md` and `nested/design.md` included).
- **AT4 (`integration`):** Given an empty `SOLEUR_KB_SEMANTIC_MODEL_DIR` and `NODE_OPTIONS=--import=<egress-spy.mjs>` plus `$HOME` set to a non-writable sentinel dir, when `kb-semantic-cli.mjs query` runs in human mode vs `--json` vs `--strict-semantic`, then zero outbound network calls and zero `$HOME` touches occur; human mode prints `kb-semantic: WARN` on stdout + FTS5 results (exit 0); `--json` emits strictly valid JSON on stdout with `degraded: true` (even under bare `node` emitting `ExperimentalWarning` on stderr); `--strict-semantic` exits non-zero with `E_OFFLINE_MODEL_MISSING` (or `ERR_MODULE_NOT_FOUND` when deps absent).
- **AT5 (`integration`):** Given an isolated `git init` temp repo (`assert_fixture_dir` guarded) with 20 synthetic learnings (`--corpus-count-override 200`), warm full-coverage `--cache-paraphrases` file, and a stubbed `batch-bench` CLI, when running `(cd "$FIXTURE_REPO" && bash "$SCRIPT" --confirm --hybrid --cache-paraphrases <file> --metrics-only)` under `WEIRD_TMP` + `env -i`, then Phase 0 cost gate allows `$0.00` execution (while a partial cache missing 1 path or containing `null` fields is rejected), Phase 3 invokes `batch-bench` once over NDJSON filtered to selected queries (verifying `output_rows == 3 * sampled_query_count`), Phase 5 preserves null ranks via `--argjson rank null`, writes only under `OUTPUT_DIR`, emits `schema: 3` with all 19 `schema: 2` keys intact, and exits 0 when `stage3_gate.passed === true` and exits 1 when `R@5(heavy, hybrid) < 0.40`, `delta_identity <= -0.02`, or `degraded_count > 0`.

### Regression & Property Tests

- **RT1 (`unit` — property-based):** For arbitrary generated relative paths containing `..`, null bytes, symlinks, or `knowledge-base/` roots, `resolveCachePaths()` and `collectIndexableMarkdownFiles()` never resolve outside `realpathSync(workspaceRoot)` or inside `knowledge-base/` (throwing `E_SYMLINK_REFUSED`, `E_OUTSIDE_WORKSPACE`, or `E_INVALID_WORKSPACE_ROOT`).
- **RT2 (`integration` — real `node`):** Given a corrupted `index.sqlite` alongside a planted stale `index.sqlite-wal` file, when `openStore()` opens it under real `node`, then `PRAGMA integrity_check` detects corruption, unlinks `index.sqlite` and stale sidecars, recreates a clean `0600` database inside `0700` dir, and returns a structured rebuild warning (without writing raw text to stdout).
- **RT3 (`unit`):** Given queries containing synthetic secret tokens, email addresses, and person names, neither `search.mjs` warnings, thrown errors, nor `kb-semantic-cli.mjs` degraded output ever echo any raw query substring.
- **RT4 (`integration` — real `node`):** Given a bare git repository (`git init --bare`) vs a plain non-git temp directory vs a fresh `git init` customer repo with no root `.gitignore`, `kb-semantic-cli.mjs index --json` returns `{ skipped: true, reason: "bare_repo" }` (exit 0, zero `.soleur/` created) on the bare repo, indexes normally on the plain non-git dir, and writes `.soleur/.gitignore` (`git check-ignore` passes) on the fresh customer repo.
- **RT5 (`integration` — real `node`):** Given `kb-semantic-guards.test.sh` mutation battery (Guards 1–3 pure-`.mjs` rows) + `kb-semantic.test.ts` (Guard 2 live `@huggingface/transformers` + `ensureModelWeights()` mock server rows), every RED mutation drives its guard non-zero and every non-canonical PASS fixture exits 0.
- **RT6 (`unit`):** Given 3 concurrent `embed()` calls against a delayed mock, peak in-flight concurrency is `=== 1` and forwarded `intraOpNumThreads <= 2`; `MODEL_MANIFEST` total declared weight size is `<= 47_185_920` and all licenses are in `{"MIT", "Apache-2.0"}`.

### Edge Cases

- **EC1 (`unit`):** Empty `knowledge-base/` (0 `.md` files) and empty/whitespace query `""` return `{ results: [], degraded: false, warnings: [] }` without invoking FTS5 or throwing.
- **EC2 (`unit`):** Markdown file with CRLF line endings, mid-body `---` horizontal rules, tagged ```` ```yaml ```` fences, or malformed frontmatter indexes cleanly without throwing.
- **EC3 (`integration` — real `node`):** FTS5 operator-heavy queries (`node-sqlite`, `ADR-174:`, `"Postgres"`, `(API_ERROR)`, `NOT OR AND`) sanitize cleanly under real `node:sqlite` and never throw `ERR_SQLITE_ERROR: fts5: syntax error`.
- **EC4 (`integration`):** Weight directory with valid `onnx/model_quantized.onnx` but 1-byte-corrupted `tokenizer.json` or symlinked manifest file fails loud (`E_WEIGHT_SHA256_MISMATCH` / `E_SYMLINK_REFUSED`, non-zero exit) across ALL CLI modes (never silent lexical fallback).
- **EC5 (`unit`):** Exceeding a tiny test `maxBytes` cap aborts the write transaction with `E_INDEX_SIZE_CAP` while preserving the prior valid SQLite index.

## Success Metrics

- **Heavy-paraphrase recall (`#4206` primary gate):** `R@5(heavy, hybrid) >= 0.40` (vs `0.2947` Stage 1 / `0.2709` Stage 2 baseline).
- **Identity & light non-regression:** `R@5(identity)` delta `> -0.02` and `R@5(light)` delta `> -0.02` vs same-run Stage 1 `kbsearch` (`--no-paraphrase`) baseline.
- **Hybrid ROI:** `gap_hybrid_vs_grep (heavy hybrid - heavy grep) > 0` with `degraded_count == 0`.
- **Artifact constraints:** Pinned INT8 model bundle `<= 45 MiB`, zero outbound runtime network dials, zero `$HOME` reads/writes, zero regressions across existing KB, shard-totality, and C4 test suites. *(Informational local-bench observation recorded in `ADR-337`, not an ambient CI assertion: warm query latency target `< 50 ms` on 3,398 learnings.)*

## Dependencies & Prerequisites

- Node 22.13+ with unflagged `node:sqlite` (`DatabaseSync` + FTS5) — verified available locally (`node v26.14.0`) and in `apps/web-platform/Dockerfile` (`node:22-slim` 22.23.4).
- Isolated permissive npm package in `plugins/soleur/lib/kb-semantic/package.json`: `@huggingface/transformers` (`^4.3.2`, Apache-2.0; owns its exact `onnxruntime-node@1.30.0` MIT transitive).
- For Phase 2 empirical bench run: either an existing cached paraphrase NDJSON or one-time deterministic `--sample 1500` Haiku paraphrase generation (`~$4.13 < $5.00`, `ANTHROPIC_API_KEY` from environment).

## Risk Analysis & Mitigation

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Primary INT8 model (`bge-small-en-v1.5`) misses `R@5(heavy) >= 0.40` or drops `identity` by `>= 0.02` | Medium | High | Phase 2 benchmarks empirically BEFORE Phase 3 locks `ADR-337`; tune RRF lexical/vector weights, exact-title boost, or swap to `all-MiniLM-L6-v2` INT8 (`Apache-2.0`) during Phase 2 before finalizing the ADR. |
| `onnxruntime-node@1.30.0` `postinstall` skipped under `npm ci --ignore-scripts` | Medium | High | Phase 1 explicitly verifies `npm ci --ignore-scripts` inside `plugins/soleur/lib/kb-semantic/` installs prebuilt binaries and executes live ONNX inference cleanly before proceeding to Phase 2. |
| `onnxruntime-node` off-heap RSS spikes under concurrent hosted workloads (Stage 3, ADR-062) | Medium | High | Bake lazy-singleton load, `intraOpNumThreads <= 2`, `maxConcurrent = 1`, `(id, embedding)` scan projection, and explicit `dispose()` into `embedder.mjs`/`search.mjs` from Phase 1; Stage 3 adds weight-free canary boot + 72h `class=OOM` soak follow-through. |
| ADR ordinal `ADR-337` claimed by a sibling PR before merge | Medium | Low | Re-verify across all `refs/remotes/origin/*` immediately before Phase 3 file creation and again at `soleur:ship` ADR-Ordinal Collision Gate; `probe-kb-semantic-stage1.sh` globs `ADR-*-adopt-local-hybrid-kb-semantic-retrieval.md` so renumbering never breaks the probe. |
| `@huggingface/transformers` v4 defaults (`dtype: fp32`, `useFSCache: true`) dial network or touch `$HOME` | High | High | Explicitly pin `{ dtype: "q8", local_files_only: true }`, `HF_HUB_DISABLE_TELEMETRY=1`, `env.allowRemoteModels = false`, `env.useFSCache = false`, `env.cacheDir = modelDir`, and enforce with live egress-spy + sentinel-`$HOME` guard tests in `kb-semantic.test.ts`. |
| `node:sqlite` `ExperimentalWarning` on stderr corrupts JSON pipes | Medium | Medium | Library modules never write stdout; `kb-semantic-cli.mjs` emits strict JSON/NDJSON on stdout only; bench invokes `node --no-warnings=ExperimentalWarning` and captures stdout only (tested under bare `node` too). |

### Precedent-Diff Matrix (Deepen-Plan §4.4)

| Pattern-Bound Behavior | Repo Precedent (`file:line`) | Plan Alignment / Delta Applied |
|---|---|---|
| Atomic file write (`ensureModelWeights`, `.soleur/.gitignore`) | `apps/web-platform/server/workspace-permission-lock.ts:101-136` (`openSync` → `writeSync` → `fdatasyncSync` → `closeSync` → `renameSync` + `catch` unlink); `plugins/soleur/scripts/run-health-emit.sh:317-330` (`O_WRONLY \| O_CREAT \| O_EXCL \| O_NOFOLLOW`, `0o600`) | **Aligned:** upgraded both `ensureModelWeights()` and `.soleur/.gitignore` from plain temp-write to `O_WRONLY \| O_CREAT \| O_EXCL \| O_NOFOLLOW` (`0o600`) + `fdatasyncSync(fd)` + `closeSync` + `renameSync` (checking target non-symlink first); pre-create `index.sqlite` `0600` before `DatabaseSync`. |
| Symlink/FIFO-safe reads & workspace containment | `apps/web-platform/server/kb-reader.ts:293-322` (`openSync(O_RDONLY \| O_NOFOLLOW \| O_NONBLOCK)` + `fstatSync`); `apps/web-platform/server/sandbox.ts:160-163` (`real === root \|\| real.startsWith(root + "/")`) | **Aligned:** replaced `lstatSync + readFileSync` in `paths.mjs`/`store.mjs`/`embedder.mjs` with `openSync(O_RDONLY \| O_NOFOLLOW \| O_NONBLOCK)` + `fstatSync(fd)` (`isFile()`), and required trailing `path.sep` on `realpath` containment. |
| Serialized async queue (`maxConcurrent = 1`) | `apps/web-platform/server/workspace-permission-lock.ts:64-86` (`.catch(() => {})` on queue tail so one rejected call never poisons subsequent callers) | **Aligned:** applied non-poisoning promise-tail + singleton init reset on rejection + in-flight drain in `embedder.mjs › dispose()`. |
| Isolated plugin `package-lock.json` census | Commit `48a0c09199` (`plugins/soleur/skills/pencil-setup/scripts/pen-cli/package-lock.json`), `.github/workflows/ci.yml:980,1004-1009,1130`, `scripts/assert-dependabot-drain.py:25-46` + `.test.sh`, `scripts/lint-dual-lockfile.sh:33` + `.test.sh`, `apps/web-platform/test/adhoc-npm-install-pin-table.test.ts:541-547` | **Aligned:** pinned exact `npm@11.21.1`, wired all 3 `guards-ruleset` edits + `test-bun` cached install, and added all 4 previously missed lockfile-census files to `## Files to Edit`. |
| Check 10 bwrap discoverability probe (`scripts/probe-*.sh`) | `scripts/probe-legal-corpus-truth.sh:9-28`, `scripts/probe-inngest-524-count.sh:27-68` (`set -uo pipefail`, `/usr/bin/python3`, zero stdout on failure, diagnostics on stderr) | **Aligned:** `scripts/probe-kb-semantic-stage1.sh` runs static/JSON checks via `/usr/bin/python3` (immune to bwrap `--tmpfs /home` hiding nvm/mise `node`) with optional `node >= 22.13` `:memory:` SQLite check. |
| `node:sqlite` (`DatabaseSync`) | *No existing repo precedent (`git grep "node:sqlite"` = 0); pattern is novel.* | **Explicitly scrutinized & live-verified:** set `PRAGMA busy_timeout = 5000` FIRST, `auto_vacuum = INCREMENTAL`, `journal_mode = DELETE`, `secure_delete = ON`, `BEGIN IMMEDIATE`, `if (db.isTransaction) ROLLBACK` (`SQLITE_FULL` auto-rollback trap), `Uint8Array` 4-byte alignment check, and null-prototype row safety. |

## Resource Requirements

- **Marginal recurring cost:** `$0/mo` (100% local, zero external API or vector DB vendor).
- **One-time Phase 2 bench cost:** `$0.00` with full-coverage cached paraphrases, or `~$4.13` (`< $5.00` `COST_CEILING_USD`) under approved deterministic `--sample 1500` over the full 3,398-file indexed corpus.

## Future Considerations (Stage 2 & Stage 3 Blueprints — Tracked Separately)

### Stage 2 (PR 2 — Milestone `Post-MVP / Later`, Blocked by `#4206`)

- Extend `plugins/soleur/skills/kb-search/SKILL.md` with `--semantic` and `--scope <learnings|adrs|specs|all>` (keeping its 22-word `description:` unchanged and Support-persona Bash-free path green), plus standalone plugin dependency hydration keyed on `plugins/soleur/lib/kb-semantic/package-lock.json` SHA256 (matching `pencil-setup/scripts/copy_adapter.sh`).
- Create `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` (with zero loader-token links inside `references/` to avoid W4a/W4b in `apps/web-platform/test/plugin-root-anchoring.test.ts`), wire pointer edits into `brainstorm`, `plan`, `work`, `review` leaving `>= 50 B` spare under `skill-body-budget.json`, and wire `learnings-researcher.md`.
- **CPO Stage 2→3 hosted UX isolation & `.dockerignore` condition:** Passive phase-boundary auto-injection must handle both `E_OFFLINE_MODEL_MISSING` and `ENOENT` (since `apps/web-platform/.dockerignore:247-260` strips `*.mjs` from `_plugin-vendored/` until Stage 3) without emitting developer-register `kb-semantic: WARN` banners to hosted Concierge users (while explicit `kb-search --semantic` keeps loud stdout warnings).
- **CPO/CMO register-strict atomic brand copy condition:** Update `knowledge-base/marketing/brand-guide.md:483` and `knowledge-base/marketing/recruitment-messaging-templates.md:78` in Technical register (*"No hosted vector DB — markdown stays canonical, disposable local index"*), and update `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md:72` strictly in plain General register (outcome-only, zero vector/index/LUKS jargon).
- Execute `ADR-337`'s Stage 2 paraphrase disposition (updating `kb-search-lockstep.test.sh` in lockstep if retired) and finalize Hugging Face Chapter V disclosure vs first-party GHCR weight mirror with `soleur:legal:clo`.

### Stage 3 (PR 3 — Milestone `Post-MVP / Later`, Blocked by Stage 2; Target of `#12525` & `#1715`)

- Mirror ONLY the 4 offline-core files of `plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs` (NEVER `kb-semantic-cli.mjs`) byte-identically into `apps/web-platform/lib/kb-semantic/` with `apps/web-platform/test/kb-semantic-mirror.test.ts` (matching `c4-canonical-mirror.test.ts`).
- Add `@huggingface/transformers` to `apps/web-platform/package.json` (`engines.node >= 22.13`, `serverExternalPackages` in `next.config.ts`, `--external:` in `build:server`, `require.resolve` check in `Dockerfile`, verifying `sharp@^0.35.4` dedupes cleanly to `^0.35.5` so `GHSA-wq5f-xc86-pv6w` and `assert-dependabot-drain.py:273` `next/node_modules/sharp` stay green).
- Bake SHA256-verified INT8 weights (`<=45 MiB`) into `apps/web-platform/Dockerfile` under `/usr/local/share/soleur/models/` (inside `agent-outer-wrap.ts`'s existing `/usr` ro-bind) placed **above** `ARG BUILD_VERSION`/`BUILD_SHA` (`CACHE-ORDERING INVARIANT`).
- Wire Flagsmith runtime flag (`soleur:flag-create` -> `apps/web-platform/lib/feature-flags/server.ts` + `plugins/soleur/skills/flag-set-role/scripts/flip.sh` `FLAG_ENV_VARS` parity) into `apps/web-platform/app/api/kb/search/route.ts` (passing `access.workspacePath`) and `server/kb-reader.ts` (preserving `.txt`/`.csv`, binary filenames, and `SearchOverlay`'s `{ line, text, highlight: [start, end] }` contract), routing `onWarning`/degraded states into debounced Sentry `reportSilentFallback` (`feature: "kb-semantic-search"`), and spot-checking non-engineering founder business KBs.
- Trigger incremental `syncCorpus()` cleanup on KB deletion / `session-sync.ts` sync for Art. 17 single-file erasure in shared workspaces; update `article-30-register.md` (PA-2) and `docs/legal/` with `#8624`-qualified LUKS wording and audit `GIT_DATA_STORE_ENABLED` worktrees (`/var/lib/soleur/worktrees/<id>`).
- Add `/mnt/data/workspaces` threshold monitoring to `apps/web-platform/infra/disk-monitor.sh`, ship a non-blocking canary probe (`wg-dark-launch-deploy-gates`), and enroll a 72h `class=OOM` soak follow-through script under `scripts/followthroughs/`.

## Documentation Plan

- `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md`
- `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,model.likec4.json}`
- `knowledge-base/engineering/architecture/nfr-register.md` (`NFR-048`)
- `knowledge-base/project/learning-retrieval-metrics-2026-12-01.json`
- `plugins/soleur/lib/kb-semantic/NOTICE`
- (Deferred atomically to Stage 2 PR 2: `brand-guide.md`, `2026-05-12-company-as-a-service-platform.md`, `recruitment-messaging-templates.md`, `kb-search/SKILL.md`.)

## References & Research

### Internal References

- Brainstorm: `knowledge-base/project/brainstorms/2026-12-01-kb-semantic-memory-brainstorm.md`
- Spec: `knowledge-base/project/specs/feat-12525-kb-semantic-memory/spec.md`
- Bench harness: `scripts/learning-retrieval-bench.sh` & `scripts/learning-retrieval-bench.test.sh`
- Prior metrics: `knowledge-base/project/learning-retrieval-metrics-2026-05-19.json`, `knowledge-base/project/learning-retrieval-metrics-2026-05-20.json`
- Precedents: `scripts/ensure-kb-index.sh`, `scripts/generate-kb-index.sh`, `plugins/soleur/scripts/emit-decision.sh`, `plugins/soleur/lib/c4-canonical.mjs`, `plugins/soleur/lib/c4-canonical-cli.mjs`, `apps/web-platform/test/c4-canonical-mirror.test.ts`, `plugins/soleur/skills/pencil-setup/scripts/.npmrc`
- Governing ADRs: `ADR-052`, `ADR-062`, `ADR-075`, `ADR-140`, `ADR-174`, `ADR-191`, `ADR-235`, `ADR-254`, `ADR-300`

### External References

- Hugging Face Transformers.js (`@huggingface/transformers@4.3.2`, Apache-2.0): local-only execution (`env.allowRemoteModels = false`, `env.useFSCache = false`, `dtype: "q8"`)
- ONNX Runtime Node (`onnxruntime-node@1.30.0`, MIT transitive): `intraOpNumThreads` & off-heap RSS bounds in slim Docker containers
- Candidate quantized INT8 384-dim models: `Xenova/bge-small-en-v1.5` (~33 MB, MIT) and `Xenova/all-MiniLM-L6-v2` (~23 MB, Apache-2.0)

### Related Work

- Issues: `#4206` (Stage 1 ADR-trigger), `#12525` (semantic memory layer), `#1715` (KB search indexing), `#12533` (HephaestusNG audit epic)
- Draft PR: `#13281`
- Prior ladder PRs: `#4156` (Stage 1), `#4183` (Stage 2), `#4212` (closed draft pgvector ADR), `#7205` (Graphify evaluation)
