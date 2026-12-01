---
title: "ADR-337: Adopt Local Hybrid Knowledge-Base Semantic Retrieval (Node 22 SQLite FTS5 + Quantized ONNX RRF)"
status: active
date: 2026-12-01
deciders: [CTO, CPO, CLO, CMO, COO]
issue: 4206
refs: [12525, 1715, 12533]
---

# ADR-337: Adopt Local Hybrid Knowledge-Base Semantic Retrieval (Node 22 SQLite FTS5 + Quantized ONNX RRF)

## Status

Active — Stage 1 substrate, empirical bench gate, isolation/privacy contract, and clean-room decision are **active** in PR `#13281` (closing `#4206`). User-facing CLI `kb-search --semantic` + phase-boundary hooks + atomic brand-copy updates (Stage 2) and hosted Concierge / `/api/kb/search` dark launch (Stage 3) are **adopting** in tracked `Post-MVP / Later` follow-up PRs.

## Context

Soleur's knowledge base has grown to **14,654 Markdown files** (**4,688 active non-archive files**, including **3,398 active learnings**). Prior retrieval evaluations exposed a structural lexical ceiling:

1. **Heavy-paraphrase recall ceiling (`#4206`):** Stage 1 two-tier lexical `kb-search` scored `R@5(heavy) = 0.2947` on 1,117 learnings (and degraded further to `0.2040` at 3,398 learnings in the 2026-12-01 bench). Stage 2 LLM query-paraphrase union (`stage-2-paraphrase-union-v1`, `#4176`) regressed to `0.2709` (`gap_skill_roi = -0.0258`). Structural heading/wikilink extraction (`Graphify`, PR `#7205`) was falsified because ~92% of learnings are prose under generic headings (`## Problem`, `## Solution`).
2. **Hosted search latency (`#1715`):** `/api/kb/search` walks the full Markdown tree uncached (~840 ms on Soleur's corpus), exceeding `#1715`'s 500-file and 500 ms triggers.
3. **Cross-run recall (`#12525`):** Agents entering `brainstorm`, `plan`, `work`, and `review` miss prior learnings and ADRs phrased in different vocabulary.
4. **Governance & compliance constraints:** `#4206` requires an accepted ADR and passing empirical bench gate (`R@5(heavy) >= 0.40`, `R@5(identity)` & `R@5(light)` delta `> -0.02`, `gap_hybrid_vs_grep > 0`, `degraded_count == 0`) before semantic retrieval ships to users. Remote cloud embedding APIs + Supabase `pgvector` (closed draft PR `#4212`) were rejected unanimously by CTO and CLO because they violate ADR-052 zero-egress Concierge sandboxes, lack an OpenAI DPA in `compliance-posture.md`, and introduce unnecessary RLS/DSAR lockstep.

## Decision

Adopt a **100% local, zero-runtime-egress Node 22 hybrid retrieval engine** combining `node:sqlite` FTS5 BM25 with quantized INT8 local ONNX embeddings fused via Reciprocal Rank Fusion (RRF), built in four offline-core modules (`plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs`) plus one separate CLI/downloader (`plugins/soleur/lib/kb-semantic-cli.mjs`) and an isolated npm dependency manifest (`plugins/soleur/lib/kb-semantic/{package.json,package-lock.json,.npmrc,NOTICE}`), rolled out across three strictly gated stages (Approach A).

### 1. Embedding Provider & Pinned Model Selection (`#4206` Axis 1)

- **Runtime:** `@huggingface/transformers@^4.3.2` (Apache-2.0; transitive `onnxruntime-node@1.30.0` MIT with CPU binaries bundled in-tarball so `npm ci --ignore-scripts` runs inference cleanly without `postinstall`; `sharp@^0.35.5` override clearing `GHSA-wq5f-xc86-pv6w`). Isolated in `plugins/soleur/lib/kb-semantic/package.json` with ADR-191 `.npmrc` (`min-release-age=3`) and exact `npm@11.21.1` lockfile so root `package.json` across 26 `.github/workflows/` install sites stays untouched.
- **Selected default model:** **`Xenova/all-MiniLM-L6-v2`** (INT8 quantized ONNX, 384-dim, **`pooling: "mean"`**, `normalize: true`, `queryPrefix: ""`, **Apache-2.0**, upstream revision `751bff37182d3f1213fa05d7196b954e230abad9`, total bundle size **`23,685,172` bytes / `22.59 MiB`**, well under the `45 MiB` / `47,185,920 B` hard cap).
  - *Pinned manifest SHA256s (`embedder.mjs › MODEL_MANIFEST`):*
    - `onnx/model_quantized.onnx` (`22,972,370 B`): `afdb6f1a0e45b715d0bb9b11772f032c399babd23bfc31fed1c170afc848bdb1`
    - `config.json` (`650 B`): `7135149f7cffa1a573466c6e4d8423ed73b62fd2332c575bf738a0d033f70df7`
    - `tokenizer.json` (`711,661 B`): `da0e79933b9ed51798a3ae27893d3c5fa4a201126cef75586296df9b4d2c62a0`
    - `tokenizer_config.json` (`366 B`): `9261e7d79b44c8195c1cada2b453e55b00aeb81e907a6664974b4d7776172ab3`
    - `special_tokens_map.json` (`125 B`): `b6d346be366a7d1d48332dbc9fdf3bf8960b5d879522b7799ddba59e76237ee3`
  - *Empirical rationale over `Xenova/bge-small-en-v1.5` (33.12 MiB, MIT, `pooling: "cls"`, retained in `MODEL_MANIFEST` as a pinned secondary option):* `all-MiniLM-L6-v2` runs **~2.9× faster** on CPU (16.74 vs 5.79 chunks/sec at `intraOpNumThreads=2`), is **31.8% smaller** (`22.59 MiB` vs `33.12 MiB`), has zero query-prefix asymmetry, carries Apache-2.0 licensing, and achieved **`R@5(heavy) = 0.9020`** (`R@5(identity) = 0.9540`, `R@5(light) = 0.8967`) on the full 3,398-file corpus.
- **Zero runtime egress:** `embedder.mjs` sets `HF_HUB_DISABLE_TELEMETRY=1`, `env.allowRemoteModels = false`, `env.allowLocalModels = true`, `env.useFSCache = false`, `env.useBrowserCache = false`, `env.localModelPath = modelDir`, `env.cacheDir = modelDir`, and `{ dtype: "q8", local_files_only: true }`. Every file in `MODEL_MANIFEST` is opened via `O_RDONLY | O_NOFOLLOW | O_NONBLOCK` and SHA256-verified before ONNX loads.
- **Bounded CPU & RAM topology (ADR-062):** Lazy non-poisoning singleton embedder, `intraOpNumThreads <= 2`, serialized `maxConcurrent = 1` queue with `.catch(() => {})` tail, per-batch 64-file embedding + commit, and bounded-LRU flat `Float32Array` matrix cache (`maxCachedWorkspaces = 2` / `64 MiB`). Measured warm query-serving RSS on 3,398 learnings: **`189 MB`** (vs `4096m` prod / `1536m` canary caps); warm query latency under shared host load (~30 load avg): `min = 50.6 ms`, `p50 = 98.5 ms`, `p95 = 181.9 ms`.

### 2. Storage Substrate & Derived-Only Privacy Contract (`#4206` Axis 2)

- **Canonical source of truth:** Git-tracked Markdown under `knowledge-base/` remains the sole canonical store. The SQLite file is strictly derived, untracked, and disposable (ADR-235).
- **Substrate:** Node 22 built-in `node:sqlite` (`DatabaseSync`, unflagged `>= 22.13`) — zero native SQLite C++ extensions (`better-sqlite3` / `sqlite-vec` rejected).
- **Path & containment:** `<workspaceRoot>/.soleur/cache/kb-semantic/index.sqlite` (`0700` dir / `0600` pre-created file). `paths.mjs` refuses `workspaceRoot` segments containing `knowledge-base` (`E_INVALID_WORKSPACE_ROOT`), enforces `realpath` containment (`E_OUTSIDE_WORKSPACE`), refuses symlinks across all ancestors, sidecars, scanned `.md` files, and `modelDir` (`E_SYMLINK_REFUSED`), skips bare git repos cleanly while allowing plain non-git directories, never reads `$HOME`, and atomically self-writes `.soleur/.gitignore` (`*\n`, `O_CREAT | O_EXCL | O_NOFOLLOW`, `0o600` + `fdatasyncSync`).
- **SQLite hardening & schema:** `PRAGMA busy_timeout = 5000` (first), `PRAGMA auto_vacuum = INCREMENTAL`, `PRAGMA journal_mode = DELETE`, `PRAGMA secure_delete = ON`, `PRAGMA max_page_count` enforcing `maxBytes = 256 MiB` (actual measured 3,398-learning DB size: **`107 MiB`**), parameterized SQL only (`AP-020`), max-1 atomic corrupt-DB rebuild, standalone 4-column `chunks_fts(title, tags, headings, body)` (`porter unicode61 remove_diacritics 2`, weighted `bm25(chunks_fts, 4.0, 2.5, 2.0, 1.0)`), and exact JS `Float32Array` dot-product cosine scan fused via RRF (`k = 60`, `w_lex = 1.0`, `w_vec = 1.0`).
- **Derived-only invariant & never-log-raw-query:** Tables (`meta`, `documents`, `chunks`, `chunks_fts`) store only derived KB text, SHA256 hashes, and vectors — **zero query strings, `user_id`, or behavioral history**. Warnings and thrown errors use closed static error codes and never interpolate raw query text.

### 3. Refresh Cadence & Exclusion Parity (`#4206` Axis 3)

- **Lazy incremental SHA256 refresh:** `store.mjs › syncCorpus()` computes `sha256(fileBytes)` on read via `O_RDONLY | O_NOFOLLOW | O_NONBLOCK`, re-indexing only new/modified files (even when `mtime` is preserved) in 64-file batches outside SQLite transactions (`1,800/200`-char chunks with Chunk 0 frontmatter capture; all chunks indexed in `chunks_fts`, leading `maxEmbeddedChunksPerDoc = 2` chunks embedded as 384-dim Float32 vectors -> `18,301` FTS5 chunks and `6,671` dense vectors across 3,398 learnings), pruning deleted files strictly per `--scope` (`>=`/`<` index range) from `documents`, `chunks`, and `chunks_fts` under `PRAGMA secure_delete = ON` + `PRAGMA incremental_vacuum`.
- **ADR-174 / ADR-300 / `INDEX.md` parity:** Excludes `**/archive/**`, basename `INDEX.md`, and flat `knowledge-base/project/specs/<feat>/*` scratch files (retaining `spec.md`, `tasks.md`, and nested subdirectories), verified by automated diff against live `scripts/generate-kb-index.sh`.

### 4. Empirical Stage 3 Bench Gate Results (`#4206` Axis 4)

Measured on **2026-12-01** via `scripts/learning-retrieval-bench.sh --confirm --hybrid --sample 1500 --sample-seed stage1-2026-12-01 --model Xenova/all-MiniLM-L6-v2 --metrics-only` (1,500 deterministically sampled queries including all 7 `FIXTURE_SEEDS` × 3 intensities = **4,500 queries**, searching the **full 3,398-file active learnings corpus**, artifact `knowledge-base/project/learning-retrieval-metrics-2026-12-01.json`, `schema: 3`):

| Metric | Stage 1 `kbsearch` (`--no-paraphrase`) | Bare `grep` | **Local Hybrid (`all-MiniLM-L6-v2` + FTS5 RRF)** | Gate Criterion | Result |
|---|---:|---:|---:|---|---|
| **R@5 (identity)** | `0.6747` | `0.9480` | **`0.9540`** | `delta_identity > -0.02` | **PASS** (`+0.2793`) |
| **R@5 (light)** | `0.4780` | `0.7560` | **`0.8967`** | `delta_light > -0.02` | **PASS** (`+0.4187`) |
| **R@5 (heavy)** | `0.2040` | `0.3347` | **`0.9020`** *(Wilson 95% CI low `0.8859`)* | `>= 0.40` | **PASS** (`+0.5020` over gate) |
| **R@10 (heavy)** | `0.3440` | `0.3907` | **`0.9267`** | — | +0.5360 vs grep |
| **MRR (heavy)** | `0.1415` | `0.2590` | **`0.8377`** | — | +0.5787 vs grep |
| **`gap_hybrid_vs_grep`** | — | — | **`+0.5673`** | `> 0` | **PASS** |
| **`degraded_count`** | — | — | **`0`** | `== 0` | **PASS** |
| **`stage3_gate.passed`** | — | — | **`true`** | `true` | **PASS** |

### 5. Three-Stage Migration Path & Stage 2 Paraphrase Disposition (`#4206` Axis 5)

- **Stage 1 (PR `#13281`, this PR — closes `#4206`):** Isolated package + 4+1 engine + offline guards + empirical bench proof + `ADR-337` + C4 + `NFR-048`. Zero user-facing runtime changes; public marketing copy remains truthful.
- **Stage 2 (`#13310`, `Post-MVP / Later`, `blocked-by #4206`):** Wire `kb-search --semantic` (keeping 22-word `description:` and Bash-free Support persona intact), add bounded phase-boundary recall via `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` (`>=50 B` spare in `skill-body-budget.json`, suppressing developer-register `kb-semantic: WARN` on passive hooks inside hosted Concierge until Stage 3 bakes weights), retire Stage 2 LLM query paraphrase (`stage-2-paraphrase-union-v1`, updating `kb-search-lockstep.test.sh` in lockstep since local hybrid beats it by >3× at `$0`), and atomically update public brand claims with CPO register split (`brand-guide.md:483` & `recruitment-messaging-templates.md:78` Technical register; `2026-05-12-company-as-a-service-platform.md:72` plain General register with zero LUKS/vector jargon).
- **Stage 3 (`#13311`, `Post-MVP / Later`, `blocked-by #13310`; target of `#12525` & `#1715`):** Byte-identical parity-tested mirror of ONLY the 4 offline-core files (`paths`, `store`, `embedder`, `search`) into `apps/web-platform/lib/kb-semantic/` (never `kb-semantic-cli.mjs`), `apps/web-platform/Dockerfile` baked SHA256-verified weights under `/usr/local/share/soleur/models/` above `BUILD_VERSION`, Flagsmith dark-launch + `flip.sh` lockstep, debounced Sentry `reportSilentFallback`, `/mnt/data/workspaces` + `GIT_DATA_STORE_ENABLED` worktree (`/var/lib/soleur/worktrees/<id>`) coverage in `disk-monitor.sh`, Art. 30 / `docs/legal/` update with `#8624` LUKS wording, and 72h `class=OOM` soak follow-through.

## Compliance, Privacy & Legal Boundary (GDPR / CLO)

- **Derived-only schema (Art. 15 / Art. 20):** The SQLite cache holds zero query text, `user_id`, or behavioral history, so it is excluded from DSAR export scope (canonical data remains the user's git-tracked Markdown).
- **Lawful basis & Art. 30 (Stage 3):** Local CLI Stage 1/2 processes data purely on the user's own machine. Hosted Stage 3 processing falls under Art. 6(1)(b) (contract performance) and updates Art. 30 PA-2 before launch.
- **Art. 17 erasure:** Single-file deletion/archival is purged on next `syncCorpus()` from `documents`, `chunks`, and `chunks_fts` with `PRAGMA secure_delete = ON` + `PRAGMA incremental_vacuum`; whole-workspace deletion inherits `account-delete.ts` -> `rm -rf -- <workspacePath>` + `orphan-reaper.sh`.
- **Chapter V disclosure (CLI weight download):** Explicit CLI `download-weights` contacts `https://huggingface.co` / `*.hf.co` (Hugging Face Inc., US) with `redirect: "manual"`, zero `HF_TOKEN`/cookies, and mandatory SHA256 verification. Runtime query paths make zero outbound connections (`allowRemoteModels = false`), and hosted Stage 3 containers bake weights at CI Docker build time (zero runtime HF contact). Before Stage 2 ships to end users, `soleur:legal:clo` reviews Chapter V disclosure wording vs hosting a first-party/GHCR mirror.
- **Encryption posture (`#8624` qualification):** Local workstation caches are mode `0700`/`0600` plaintext-exception derived caches of local Markdown. Hosted Stage 3 workspaces under `/mnt/data/workspaces` reside on guest-side LUKS2 volumes (`workspaces_luks` on `web-1` / `workspaces` on `web-2`, subject to `#8624` host-held passphrase qualification). **Caveat:** `GIT_DATA_STORE_ENABLED=true` worktrees live at `/var/lib/soleur/worktrees/<id>` on the container writable root layer (outside `workspaces_luks`) and will be explicitly audited and ledgered before Stage 3 GA.
- **Third-party notices:** Permissive license attributions (`@huggingface/transformers` Apache-2.0, `onnxruntime-node` MIT, `Xenova/all-MiniLM-L6-v2` Apache-2.0, `Xenova/bge-small-en-v1.5` MIT) are committed in `plugins/soleur/lib/kb-semantic/NOTICE`.

## Alternatives Considered

- **Remote cloud embeddings + Supabase `pgvector` (closed draft PR `#4212`):** Rejected unanimously (CTO + CLO). Violates ADR-052 zero-egress sandboxes, lacks OpenAI DPA, adds recurring vendor cost and RLS/DSAR surface.
- **Native `better-sqlite3` + `sqlite-vec`:** Rejected. Node 22 built-in `node:sqlite` provides FTS5 natively, and JS Float32 dot-product scan over 6,671 384-dim vectors completes in milliseconds with zero native SQLite ABI build fragility.
- **Pure lexical FTS5 or Stage 2 LLM query paraphrase alone:** Rejected. Stage 2 paraphrase regressed heavy-paraphrase recall (`0.2709`); FTS5 alone misses vocabulary-divergent paraphrases.
- **Installing `@huggingface/transformers` in root `package.json`:** Rejected. Would pull ~300 MB into 26 `.github/workflows/` root `npm ci` sites and break standalone plugin installs.

## Consequences

- Heavy-paraphrase recall on Soleur's 3,398-file learnings corpus rises from `0.2040` (`kbsearch`) / `0.3347` (`grep`) to **`0.9020`** (`+0.5673` over grep; Wilson 95% lower bound `0.8859`), while exact-match identity recall improves from `0.6747` to **`0.9540`** at `$0/mo` marginal cost.
- Stage 2 and Stage 3 now have an empirically validated, isolated, zero-egress 4-file offline-core engine ready to consume behind feature gates.

## Clean-Room Provenance

Provenance: Independent clean-room design and implementation of local hybrid FTS5 + quantized ONNX RRF retrieval over `knowledge-base/`.
Zero source code, schemas, prompts, or tests read, inspected, or copied from hmuhlestein/HephaestusNG (AGPL-3.0, `#12533`).
No AGPL notice applies.
