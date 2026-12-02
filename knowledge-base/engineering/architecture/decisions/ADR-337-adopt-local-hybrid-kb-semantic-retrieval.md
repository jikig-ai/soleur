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

Active — Stage 1 substrate, empirical bench gate, isolation/privacy contract, and clean-room decision are **active** in PR `#13281` (closing `#4206`). Stage 2 user-facing CLI `kb-search --semantic`, standalone `--deps-dir` hydration, bounded phase-boundary recall hooks, Stage 2 paraphrase retirement, CLO Chapter V lockstep legal notices, and atomic register-strict brand/blog copy are **active** in PR `#13344` (closing `#13310`). Hosted Concierge / `/api/kb/search` dark launch (Stage 3, `#13311`) remains **adopting**.

## Context

Soleur's knowledge base has grown to **14,654 Markdown files** (**4,688 active non-archive files**, including **3,398 active learnings**). Prior retrieval evaluations exposed a structural lexical ceiling:

1. **Heavy-paraphrase recall ceiling (`#4206`):** Stage 1 two-tier lexical `kb-search` scored `R@5(heavy) = 0.2947` on 1,117 learnings (and degraded further to `0.2040` at 3,398 learnings in the 2026-12-01 bench). Stage 2 LLM query-paraphrase union (`stage-2-paraphrase-union-v1`, `#4176`) regressed to `0.2709` (`gap_skill_roi = -0.0258`). Structural heading/wikilink extraction (`Graphify`, PR `#7205`) was falsified because ~92% of learnings are prose under generic headings (`## Problem`, `## Solution`).
2. **Hosted search latency (`#1715`):** `/api/kb/search` walks the full Markdown tree uncached (~840 ms on Soleur's corpus), exceeding `#1715`'s 500-file and 500 ms triggers.
3. **Cross-run recall (`#12525`):** Agents entering `brainstorm`, `plan`, `work`, and `review` miss prior learnings and ADRs phrased in different vocabulary.
4. **Governance & compliance constraints:** `#4206` requires an accepted ADR and passing empirical bench gate (`R@5(heavy) >= 0.40`, `R@5(identity)` & `R@5(light)` delta `> -0.02`, `gap_hybrid_vs_grep > 0`, `degraded_count == 0`) before semantic retrieval ships to users. Remote cloud embedding APIs + Supabase `pgvector` (closed draft PR `#4212`) were rejected unanimously by CTO and CLO because they violate ADR-052 zero-egress Concierge sandboxes, lack an OpenAI DPA in `compliance-posture.md`, and introduce unnecessary RLS/DSAR lockstep.

## Decision

Adopt a **100% local, zero-runtime-egress Node 22 hybrid retrieval engine** combining `node:sqlite` FTS5 BM25 with quantized INT8 local ONNX embeddings fused via Reciprocal Rank Fusion (RRF), built in four offline-core modules (`plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs`) plus one separate CLI/downloader (`plugins/soleur/lib/kb-semantic-cli.mjs`) and an isolated npm dependency manifest (`plugins/soleur/lib/kb-semantic/{package.json,package-lock.json,.npmrc,NOTICE}`), rolled out across three strictly gated stages (Approach A).

### 1. Embedding Provider & Pinned Model Selection (`#4206` Axis 1)

- **Runtime:** `@huggingface/transformers@^4.3.2` (Apache-2.0; transitive `onnxruntime-node@1.30.0` MIT with CPU binaries bundled in-tarball so `npm ci --ignore-scripts` runs inference cleanly without `postinstall`; `sharp@^0.35.5` override clearing `GHSA-wq5f-xc86-pv6w`; optional transitive `@img/sharp-libvips-*` is `LGPL-3.0-or-later`, unused by text embeddings, documented in `NOTICE` and gated for Stage 3 `#13311` exclusion/CLO sign-off). Isolated in `plugins/soleur/lib/kb-semantic/package.json` with ADR-191 `.npmrc` (`min-release-age=3`, `ignore-scripts=true`) and exact `npm@11.21.1` lockfile so root `package.json` across 26 `.github/workflows/` install sites stays untouched.
- **Selected default model:** **`Xenova/all-MiniLM-L6-v2`** (INT8 quantized ONNX, 384-dim, **`pooling: "mean"`**, `normalize: true`, `queryPrefix: ""`, **Apache-2.0**, upstream revision `751bff37182d3f1213fa05d7196b954e230abad9`, total bundle size **`23,685,172` bytes / `22.59 MiB`**, well under the `45 MiB` / `47,185,920 B` hard cap).
  - *Pinned manifest SHA256s (`embedder.mjs › MODEL_MANIFEST`):*
    - `onnx/model_quantized.onnx` (`22,972,370 B`): `afdb6f1a0e45b715d0bb9b11772f032c399babd23bfc31fed1c170afc848bdb1`
    - `config.json` (`650 B`): `7135149f7cffa1a573466c6e4d8423ed73b62fd2332c575bf738a0d033f70df7`
    - `tokenizer.json` (`711,661 B`): `da0e79933b9ed51798a3ae27893d3c5fa4a201126cef75586296df9b4d2c62a0`
    - `tokenizer_config.json` (`366 B`): `9261e7d79b44c8195c1cada2b453e55b00aeb81e907a6664974b4d7776172ab3`
    - `special_tokens_map.json` (`125 B`): `b6d346be366a7d1d48332dbc9fdf3bf8960b5d879522b7799ddba59e76237ee3`
  - *Empirical rationale over `Xenova/bge-small-en-v1.5` (33.12 MiB, MIT, `pooling: "cls"`, retained in `MODEL_MANIFEST` as a pinned secondary option):* `all-MiniLM-L6-v2` runs **~2.9× faster** on CPU (16.74 vs 5.79 chunks/sec at `intraOpNumThreads=2`), is **31.8% smaller** (`22.59 MiB` vs `33.12 MiB`), has zero query-prefix asymmetry, carries Apache-2.0 licensing, and achieved **`R@5(heavy) = 0.8667`** (`R@5(identity) = 0.9507`, `R@5(light) = 0.8853`, 7/7 `fixture_seeds` at rank `#1`) on the full 3,398-file corpus at `maxEmbeddedChunksPerDoc = 6`.
- **Zero runtime egress:** `embedder.mjs` sets `HF_HUB_DISABLE_TELEMETRY=1` before lazy `import()`, `env.allowRemoteModels = false`, `env.allowLocalModels = true`, `env.useFSCache = false`, `env.useBrowserCache = false`, `env.localModelPath = modelDir`, `env.cacheDir = modelDir`, and `{ dtype: "q8", local_files_only: true }`. Every file in `MODEL_MANIFEST` is opened via `O_RDONLY | O_NOFOLLOW | O_NONBLOCK`, stream-hashed in 64 KiB chunks, and checked against unmanifested sibling files (`E_UNEXPECTED_MODEL_FILE`) before ONNX loads.
- **Bounded CPU & RAM topology (ADR-062):** Lazy non-poisoning singleton embedder, `intraOpNumThreads <= 2`, `interOpNumThreads: 1`, `executionMode: "sequential"`, serialized `maxConcurrent = 1` queue with `.catch(() => {})` tail, per-batch 64-file `rawBytes` read + embedding + commit (`O(batchSize)` RAM), and bounded-LRU flat `Float32Array` matrix cache (`maxCachedMatrices = 8` / `64 MiB`, validated by `(dbInode, meta.write_gen, PRAGMA data_version)`). Measured warm query-serving RSS on 3,398 learnings (`cap = 6`, 15,270 vectors): **`211 MiB`** (vs `4096m` prod / `1536m` canary caps); warm query latency (20 queries): `min = 19.8 ms`, `p50 = 33.1 ms`, `p95 = 53.4 ms`.

### 2. Storage Substrate & Derived-Only Privacy Contract (`#4206` Axis 2)

- **Canonical source of truth:** Git-tracked Markdown under `knowledge-base/` remains the sole canonical store. The SQLite file is strictly derived, untracked, and disposable (ADR-235).
- **Substrate:** Node 22 built-in `node:sqlite` (`DatabaseSync`, unflagged `>= 22.13`) — zero native SQLite C++ extensions (`better-sqlite3` / `sqlite-vec` rejected).
- **Path & containment:** `<workspaceRoot>/.soleur/cache/kb-semantic/index.sqlite` (`0700` dir / `0600` pre-created file). `paths.mjs` refuses `workspaceRoot` segments containing `knowledge-base` (`E_INVALID_WORKSPACE_ROOT`), enforces `realpath` containment (`E_OUTSIDE_WORKSPACE`), refuses symlinks across all ancestors, sidecars, scanned `.md` files, and `modelDir` (`E_SYMLINK_REFUSED`), skips bare git repos cleanly (failing closed to an on-disk heuristic if `git` is absent) while allowing plain non-git directories, never reads `$HOME`, and atomically self-writes `.soleur/.gitignore` (`*\n`, `O_CREAT | O_EXCL | O_NOFOLLOW`, `fchmodSync 0o600` + `fdatasyncSync`, verifying coverage on `EEXIST` with `E_GITIGNORE_UNCOVERED`).
- **SQLite hardening & slim schema (`SCHEMA_VERSION = 2`):** `PRAGMA busy_timeout = 5000` (first), `PRAGMA auto_vacuum = INCREMENTAL`, `PRAGMA journal_mode = DELETE`, `PRAGMA synchronous = NORMAL`, `PRAGMA secure_delete = ON`, `PRAGMA max_page_count` enforcing `maxBytes = 256 MiB` (actual measured 3,398-learning slim DB size with `cap = 6` / 15,270 vectors: **`87 MiB`**, down from `107 MiB` at `SCHEMA_VERSION = 1` / `cap = 2` after dropping duplicate text columns from `chunks` so text lives once in `chunks_fts`), partial index `idx_chunks_embedded`, persistent `meta.write_gen` monotonic counter for cross-connection vector-cache invalidation, parameterized SQL only (`AP-020`), max-1 atomic corrupt-DB rebuild narrowed strictly to `SQLITE_CORRUPT`/`SQLITE_NOTADB`/schema/model/integrity faults (never unlinking a healthy DB on transient `SQLITE_BUSY`/`ENOSPC`/`EACCES`), standalone 4-column `chunks_fts(title, tags, headings, body)` (`porter unicode61 remove_diacritics 2`, weighted `bm25(chunks_fts, 4.0, 2.5, 2.0, 1.0)`, English stopword stripping + top-16 token cap), and exact JS `Float64`-accumulated cosine scan (`topK = 200`) fused via RRF (`k = 60`, `w_lex = 1.0`, `w_vec = 1.0`).
- **Derived-only invariant & never-log-raw-query:** Tables (`meta`, `documents`, `chunks`, `chunks_fts`) store only derived KB text, SHA256 hashes, and vectors — **zero query strings, `user_id`, or behavioral history**. Warnings and thrown errors use closed static error codes and never interpolate raw query text.

### 3. Refresh Cadence & Exclusion Parity (`#4206` Axis 3)

- **Lazy incremental SHA256 refresh:** `store.mjs › syncCorpus()` computes `sha256(fileBytes)` via `O_RDONLY | O_NOFOLLOW | O_NONBLOCK` (with `DEFAULT_MAX_FILE_BYTES = 2 MiB` cap), re-indexing only new/modified files (even when `mtime` is preserved) in 64-file batches outside SQLite transactions (`1,800/200`-char UTF-16-surrogate-safe BOM-stripped chunks with Chunk 0 frontmatter capture; all chunks indexed in `chunks_fts`, leading **`maxEmbeddedChunksPerDoc = 6`** chunks — ~9,800 chars per doc, per binding CTO ruling — embedded as 384-dim Float32 vectors -> `18,301` FTS5 chunks and **`15,270` dense vectors (`83.4%`)** across 3,398 learnings), pruning deleted files strictly per `--scope` (`>=`/`<` index range) from `documents`, `chunks`, and `chunks_fts` under `PRAGMA secure_delete = ON` + `PRAGMA incremental_vacuum`.
- **ADR-174 / ADR-300 / `INDEX.md` parity:** Excludes `**/archive/**`, basename `INDEX.md`, and flat `knowledge-base/project/specs/<feat>/*` scratch files (retaining `spec.md`, `tasks.md`, and nested subdirectories), verified by automated diff against live `scripts/generate-kb-index.sh`.

### 4. Empirical Stage 3 Bench Gate Results (`#4206` Axis 4)

Measured on **2026-12-01** via `scripts/learning-retrieval-bench.sh --confirm --hybrid --sample 1500 --sample-seed stage1-2026-12-01 --model Xenova/all-MiniLM-L6-v2 --model-dir /var/tmp/soleur-kb-semantic-models --cache-paraphrases /var/tmp/kb-semantic-paraphrases-1500.ndjson --metrics-only` (1,500 deterministically sampled queries including all 7 `FIXTURE_SEEDS` × 3 intensities = **4,500 queries** using the warm 1,500-entry Haiku paraphrase cache generated against this corpus at `$0.00` rerun cost, searching the **full 3,398-file active learnings corpus**, artifact `knowledge-base/project/learning-retrieval-metrics-2026-12-01.json`, `schema: 3`, `max_embedded_chunks_per_doc: 6`):

| Metric | Stage 1 `kbsearch` (`--no-paraphrase`) | Bare `grep` | **Local Hybrid (`all-MiniLM-L6-v2` + FTS5 RRF, `cap = 6`)** | Gate Criterion | Result |
|---|---:|---:|---:|---|---|
| **R@5 (identity)** | `0.6747` | `0.9480` | **`0.9507`** | `delta_identity > -0.02` | **PASS** (`+0.2760`) |
| **R@5 (light)** | `0.4780` | `0.7560` | **`0.8853`** | `delta_light > -0.02` | **PASS** (`+0.4073`) |
| **R@5 (heavy)** | `0.2040` | `0.3347` | **`0.8667`** *(Wilson 95% CI low `0.8485`)* | `>= 0.40` | **PASS** (`+0.4667` over gate) |
| **R@10 (heavy)** | `0.3440` | `0.3907` | **`0.9040`** | — | +0.5133 vs grep |
| **MRR (heavy)** | `0.1415` | `0.2590` | **`0.8015`** | — | +0.5425 vs grep |
| **`gap_hybrid_vs_grep`** | — | — | **`+0.5320`** | `> 0` | **PASS** |
| **`degraded_count`** | — | — | **`0`** | `== 0` | **PASS** |
| **`stage3_gate.passed`** | — | — | **`true`** | `true` | **PASS** |

*Note on `gap_skill_roi` & `cap = 2` vs `cap = 6`:* On the current 3,398-file corpus, lexical Stage 1 `kbsearch` (`0.2040`) trails bare `grep` (`0.3347`) by `gap_skill_roi = -0.1307` (compared to historical `-0.0258` on 1,117 learnings in 2026-05-20). Raising `maxEmbeddedChunksPerDoc` from `2` to `6` trades a minor top-chunk focus shift (`0.9020` → `0.8667` on frontmatter/problem-derived bench queries, still `+0.4667` above the `0.40` gate with 7/7 `fixture_seeds` at rank `#1`) for deep-body recall coverage across `83.4%` of corpus chunks (`~9,800` chars/doc) while shrinking the DB to `87 MiB`.

### 5. CTO & CLO Binding Rulings (2026-12-01 & 2026-12-02)

1. **`.github/workflows/ci.yml` domain surface (2026-12-01):** Approved Option A as-written (`guards-ruleset` `lockfile-sync-regen-kb-semantic` + `member lockfile-sync`, `test-bun` cached `npm ci --ignore-scripts` in `plugins/soleur/lib/kb-semantic/`).
2. **Per-document embedding cap (`maxEmbeddedChunksPerDoc`, 2026-12-01):** Approved Option C — raise default cap from `2` to `6` (~9,800 chars, covering `83.4%` of active learning chunks), drop duplicate `chunks.{title,tags,headings,body}` columns (`SCHEMA_VERSION = 2`) and upfront `diskMap` `rawBytes` buffering (`O(batchSize)` RAM), and lock refreshed `--metrics-only` bench measurements in `ADR-337`.
3. **Stage 2 CTO Rulings T1–T6 (2026-12-02, `#13310`):**
   - **T5 (superseding T1):** Hydrate ONLY `node_modules` + `$INSTALL_DIR/.soleur-package-lock.sha256` into `${SOLEUR_KB_SEMANTIC_INSTALL_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/soleur-kb-semantic}` (zero `.mjs` copying; 4 offline-core modules 100% untouched), wired via `--deps-dir` on `kb-semantic-cli.mjs` using `embedder.mjs`'s `importTransformers` injection.
   - **T2 & T6:** Ship `kb-semantic-recall.sh` (`!_plugin-vendored/**/*.sh`) with 0-fork passive short-circuiting (`exit 0`, empty stdout/stderr, zero `.soleur/` created on hosted `ENOENT`, missing/`< 22.13` `node`, or missing weights; fail-loud `verify-weights` on tamper/symlinks), unconditional passive `--no-embed-sync` (hitting `idx_chunks_embedded`), fork-and-kill Perl watchdog (`rc=124`), and closed passive degradable allowlist (`E_SQLITE_BUSY`/`E_READONLY_WORKSPACE`, excluding `SQLITE_CORRUPT`), while `--explicit` preserves visible stdout `WARN` + remediation.
   - **T3 & T4:** Delete `kb-search-cache.sh`, retire Phase 2.5/`stage-2-paraphrase-union-v1` from `kb-search/SKILL.md` in lockstep with `kb-search-lockstep.test.sh` (keeping historical bench code in `learning-retrieval-bench.sh`), author `phase-boundary-recall.md` with `<plugin-root>` (W4a/W4b clean), and trim unpinned `**Why:**` prose in `plan`/`work`/`review` for `>= 50 B` spare under `skill-body-budget.json`.
4. **Stage 2 CLO Rulings L1–L4 (2026-12-02, `#13310`):**
   - **L1:** Approve direct opt-in CLI `download-weights` against Hugging Face Hub (`huggingface.co` / `*.hf.co`) with stderr pre-download notice AND mandatory lockstep updates to `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, their 3 Eleventy mirrors, and `apps/web-platform/lib/legal/legal-doc-shas.ts` (covering both `download-weights` and `hydrate-kb-semantic-deps.sh`; no `TC_VERSION` bump, no first-party/GHCR mirror, no Art. 30 PA or DPA row).
   - **L2–L4:** Approve local CLI `npm ci --ignore-scripts` with shipped `NOTICE` (keeping Stage 3 `#13311` LGPL container gate binding); mandate atomic brand/blog copy qualification; require `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit + `ship` Phase 5.5 CLO-Attestation Gate.

### 6. Three-Stage Migration Path & Stage 2 Paraphrase Disposition (`#4206` Axis 5)

- **Stage 1 (PR `#13281`, active — closed `#4206`):** Isolated package + 4+1 engine + offline guards + empirical bench proof + `ADR-337` + C4 + `NFR-048`. Zero user-facing runtime changes; public marketing copy remained intact until Stage 2.
- **Stage 2 (PR `#13344`, active — closes `#13310`):** Wired `kb-search --semantic` (`--scope learnings|adrs|specs|all`, `--limit 1..50`, keeping 22-word `description:` and Bash-free Support persona intact), shipped `hydrate-kb-semantic-deps.sh` + `--deps-dir` and `kb-semantic-recall.sh` (`--no-embed-sync` passive silent degradation on hosted `ENOENT` / unconfigured workstations, fail-loud on integrity/security faults), wired bounded phase-boundary recall via `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` across `brainstorm`/`plan`/`work`/`review`/`learnings-researcher` (`>= 50 B` spare in `skill-body-budget.json`), retired Stage 2 LLM query paraphrase (`stage-2-paraphrase-union-v1` + `kb-search-cache.sh`) in lockstep with `kb-search-lockstep.test.sh`, updated all 6 lockstep legal notices + `legal-doc-shas.ts` per CLO L1, and atomically qualified all 5 register-strict brand/blog/vision files (`brand-guide.md`, `recruitment-messaging-templates.md`, `2026-05-12-company-as-a-service-platform.md`, `content-strategy.md`, `vision.md`).
- **Stage 3 (`#13311`, `Post-MVP / Later`, `blocked-by #13310`; target of `#12525` & `#1715`):** Byte-identical parity-tested mirror of ONLY the 4 offline-core files (`paths`, `store`, `embedder`, `search`) into `apps/web-platform/lib/kb-semantic/` (never `kb-semantic-cli.mjs`), `apps/web-platform/Dockerfile` baked SHA256-verified weights under `/usr/local/share/soleur/models/` above `BUILD_VERSION`, Flagsmith dark-launch + `flip.sh` lockstep, debounced Sentry `reportSilentFallback`, `/mnt/data/workspaces` + `GIT_DATA_STORE_ENABLED` worktree (`/var/lib/soleur/worktrees/<id>`) coverage in `disk-monitor.sh`, Art. 30 / `docs/legal/` update with `#8624` LUKS wording, `@img/sharp-libvips-*` (`LGPL-3.0-or-later`) Docker exclusion/CLO review, and 72h `class=OOM` soak follow-through.

## Compliance, Privacy & Legal Boundary (GDPR / CLO)

- **Derived-only schema (Art. 15 / Art. 20):** The SQLite cache holds zero query text, `user_id`, or behavioral history, so it is excluded from DSAR export scope (canonical data remains the user's git-tracked Markdown).
- **Lawful basis & Art. 30 (Stage 3):** Local CLI Stage 1/2 processes data purely on the user's own machine. Hosted Stage 3 processing falls under Art. 6(1)(b) (contract performance) and updates Art. 30 PA-2 before launch.
- **Art. 17 erasure:** Single-file deletion/archival is purged on next `syncCorpus()` from `documents`, `chunks`, and `chunks_fts` with `PRAGMA secure_delete = ON` + `PRAGMA incremental_vacuum`; whole-workspace deletion inherits `account-delete.ts` -> `rm -rf -- <workspacePath>` + `orphan-reaper.sh`.
- **Chapter V disclosure (CLI weight download & standalone hydration):** Explicit CLI `download-weights` contacts `https://huggingface.co` / `*.hf.co` (Hugging Face Inc., US) with `redirect: "manual"`, zero `HF_TOKEN`/cookies, stderr pre-download notice, and mandatory SHA256 verification; explicit `hydrate-kb-semantic-deps.sh` scrubs user npm configuration and credentials and runs `npm ci --ignore-scripts` against the public npm registry (`registry.npmjs.org`). Runtime query paths make zero outbound connections (`allowRemoteModels = false`), and hosted Stage 3 containers bake weights at CI Docker build time (zero runtime HF contact). Finalized by `soleur:legal:clo` (L1, 2026-12-02): direct opt-in CLI download approved (first-party/GHCR mirror rejected) with lockstep amendments in `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, their Eleventy mirrors, and `apps/web-platform/lib/legal/legal-doc-shas.ts`.
- **Encryption posture (`#8624` qualification):** Local workstation caches are mode `0700`/`0600` plaintext-exception derived caches of local Markdown. Hosted Stage 3 workspaces under `/mnt/data/workspaces` reside on guest-side LUKS2 volumes (`workspaces_luks` on `web-1` / `workspaces` on `web-2`, subject to `#8624` host-held passphrase qualification). **Caveat:** `GIT_DATA_STORE_ENABLED=true` worktrees live at `/var/lib/soleur/worktrees/<id>` on the container writable root layer (outside `workspaces_luks`) and will be explicitly audited and ledgered before Stage 3 GA. *(Updated 2026-12-02 (#13173): that determination is now made, as CLO ruling D27 in `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`. The working copies sit on each web host's unencrypted root disk; the engineering fix is #13365.)*
- **Third-party notices:** Permissive license attributions (`@huggingface/transformers` Apache-2.0, `@huggingface/tokenizers` Apache-2.0, `onnxruntime-node`/`onnxruntime-web` MIT, `protobufjs` BSD-3-Clause, `sharp` Apache-2.0, `Xenova/all-MiniLM-L6-v2` Apache-2.0, `Xenova/bge-small-en-v1.5` MIT) and optional `@img/sharp-libvips-*` (`LGPL-3.0-or-later`, unused by text embeddings; Stage 3 `#13311` exclusion/CLO review) are committed in `plugins/soleur/lib/kb-semantic/NOTICE`.

## Alternatives Considered

- **Remote cloud embeddings + Supabase `pgvector` (closed draft PR `#4212`):** Rejected unanimously (CTO + CLO). Violates ADR-052 zero-egress sandboxes, lacks OpenAI DPA, adds recurring vendor cost and RLS/DSAR surface.
- **Native `better-sqlite3` + `sqlite-vec`:** Rejected. Node 22 built-in `node:sqlite` provides FTS5 natively, and JS Float32 dot-product scan over 15,270 384-dim vectors completes in milliseconds (`p50 = 33.1 ms` end-to-end including ONNX query embedding) with zero native SQLite ABI build fragility.
- **Pure lexical FTS5 or Stage 2 LLM query paraphrase alone:** Rejected. Stage 2 paraphrase regressed heavy-paraphrase recall (`0.2709`); FTS5 alone misses vocabulary-divergent paraphrases.
- **Installing `@huggingface/transformers` in root `package.json`:** Rejected. Would pull ~300 MB into 26 `.github/workflows/` root `npm ci` sites and break standalone plugin installs.

## Consequences

- Heavy-paraphrase recall on Soleur's 3,398-file learnings corpus rises from `0.2040` (`kbsearch`) / `0.3347` (`grep`) to **`0.8667`** (`+0.5320` over grep; Wilson 95% lower bound `0.8485`, 7/7 `fixture_seeds` at rank `#1`), while exact-match identity recall improves from `0.6747` to **`0.9507`** at `$0/mo` marginal cost (`87 MiB` slim DB, `211 MiB` warm RSS, `33.1 ms` p50 warm latency).
- Stage 2 and Stage 3 now have an empirically validated, isolated, zero-egress 4-file offline-core engine ready to consume behind feature gates.

## Clean-Room Provenance

Provenance: Independent clean-room design and implementation of local hybrid FTS5 + quantized ONNX RRF retrieval over `knowledge-base/`.
Zero source code, schemas, prompts, or tests read, inspected, or copied from hmuhlestein/HephaestusNG (AGPL-3.0, `#12533`).
No AGPL notice applies.
