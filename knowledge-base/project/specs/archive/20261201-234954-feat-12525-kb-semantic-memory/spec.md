---
issue: 12525
related_issues: [4206, 1715, 12533]
lane: cross-domain
brand_survival_threshold: single-user incident
status: draft
brainstorm: knowledge-base/project/brainstorms/2026-12-01-kb-semantic-memory-brainstorm.md
---

# Feature: Knowledge-Base Semantic Memory Layer (#12525 / #4206)

## Problem Statement

Soleur's knowledge base has grown to **14,650 Markdown files** (**4,684 active non-archive files**, including **3,397 active learnings**), yet retrieval across both the CLI plugin (`soleur:kb-search`) and hosted web-platform (`/api/kb/search`) remains purely lexical:

- Benchmarked heavy-paraphrase recall on `knowledge-base/project/learnings/` hits grep's structural ceiling (`R@5(heavy, grep) ≈ 0.30`; Stage 1 `kb-search` = `0.2947`; Stage 2 LLM paraphrase pre-pass regressed to `0.2566–0.2709`). Agents routinely miss relevant prior learnings, ADRs, and specs that used different vocabulary.
- Pipeline phases (`brainstorm`, `plan`, `work`, `review`) do not automatically inject semantically related prior learnings/decisions across runs.
- Hosted `/api/kb/search` runs an uncached full-tree regex walk (~840ms server-side on Soleur's KB), exceeding `#1715`'s 500ms / 500-file re-evaluation threshold.

## Goals

- Close `#4206`'s mandatory Stage 3 ADR gate (`/soleur:architecture create 'Adopt embeddings-based KB retrieval'`) and prove heavy-paraphrase retrieval lift (`R@5(heavy) >= 0.40`, identity/light delta `> -0.02`) on `scripts/learning-retrieval-bench.sh` against the current 3,397-learning corpus before shipping runtime code.
- Deliver one shared **100% local, zero-egress** Node 22 hybrid retrieval engine (`node:sqlite` FTS5 + quantized ≤45 MB SHA256-pinned ONNX embeddings, RRF fusion) over active non-archive KB Markdown files, keeping Markdown as the sole canonical source of truth and the derived index gitignored/untracked (ADR-235).
- Expose `kb-search --semantic` (with scope filters) on CLI and Concierge, plus tightly bounded top-K semantic recall auto-injected at `brainstorm`, `plan`, `work`, and `review` phase boundaries.
- Invisibly upgrade hosted `/api/kb/search` (`apps/web-platform/app/api/kb/search/route.ts`) to hybrid lexical+semantic search with zero UI changes, strict per-workspace cache isolation, ADR-062 RAM protection, and Flagsmith dark-launch gating.
- Atomically qualify the two public "no embeddings" claims (`knowledge-base/marketing/brand-guide.md` Technical-register comparison table and `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md` architecture overview) alongside customer-facing release.

## Non-Goals

- **Remote/cloud embedding APIs or Supabase `pgvector` tables** (e.g., OpenAI `text-embedding-3-small`, `kb_files`/`kb_chunks`): rejected by CTO + CLO due to outbound egress, missing OpenAI DPA, offline Concierge incompatibility, and RLS/legal-doc lockstep cost.
- **Committed or shared-`$HOME` vector indexes:** index artifacts are never committed to git (ADR-235) and never written to `~/.cache/soleur/` (`#9873/#10455` cross-tenant hazard).
- **Web-platform `SearchOverlay` UI changes:** no new buttons, toggles, or "semantic match" badges in `apps/web-platform/components/kb/search-overlay.tsx` (keeps General register jargon-free).
- **Support-persona Bash execution:** Support persona (`kb-search/SKILL.md` Support-persona path) remains strictly lexical and Bash-free (`kb-search-support-path.test.sh`).
- **Copying code, schemas, or prompts from `hmuhlestein/HephaestusNG`:** AGPL-3.0-incompatible; clean-room methodology re-implementation only.
- **Expanding `kb-search`'s 22-word `description:` or adding a new skill:** cumulative skill description headroom is 1 net word (`2,469 / 2,490` with 20-word `compound-promote` reserve).

## Functional Requirements

### FR1: Stage 1 — Mandatory ADR and Retrieval Bench Gate (Closes #4206)

- Author an accepted ADR via `soleur:architecture` (`Adopt embeddings-based KB retrieval`) locking the local hybrid substrate, quantized model ID + SHA256 pin + license audit, chunking/RRF design, cache/erasure contract, `web-1` RAM concurrency topology, and disposition of Stage 2's paraphrase pre-pass (`stage-2-paraphrase-union-v1`).
- Plug a synchronous ranked-path retriever function for the local hybrid engine into `scripts/learning-retrieval-bench.sh` (Phase 3 dispatch loop + Phase 5 JSON metrics).
- Re-baseline the bench on the current learnings corpus and verify **ALL** gate criteria pass before Stage 2 ships: `R@5(heavy) >= 0.40`, `R@5(identity)` delta `> -0.02`, `R@5(light)` delta `> -0.02`, and positive `gap_skill_roi` vs bare grep.

### FR2: Shared Local Hybrid Indexer & Query Engine

- Index active (non-archive) `.md` files under `knowledge-base/`, strictly honoring ADR-174/ADR-300 exclusions (exclude `**/archive/` and flat `knowledge-base/project/specs/<feature>/*` scratch files while keeping `spec.md`, `tasks.md`, and nested subdirs).
- Support scope filtering (`--scope learnings|adrs|specs|all`, default matching caller context: learnings-first for `kb-search` parity, all active domains for hosted `/api/kb/search`).
- Refresh incrementally via content hash (git blob SHA / file content hash, never mtime) on read; cold build and incremental update must be atomic (temp file + rename or SQLite transaction + integrity check) with automatic rebuild on corruption.
- Keep `compound` and all writers Markdown-only — never embed during `npm prepare` or SessionStart.

### FR3: CLI `kb-search --semantic` Interface (Stage 2)

- Add `--semantic` (and optional `--scope <domain>`) to `plugins/soleur/skills/kb-search/SKILL.md` without modifying its 22-word frontmatter `description:` and while preserving `kb-search-lockstep.test.sh` and `kb-search-support-path.test.sh`.
- Carry forward Stage 2's sensitive-query guard (`SENSITIVE_QUERY_REGEX`) and cache confidentiality rules: never log plaintext sensitive queries; store derived cache only under `<workspace>/.soleur/cache/kb-semantic/` (`0700` dir, `0600` file).
- Fail visibly, never silently: if local model weights are missing/offline or index build fails, emit an explicit `kb-semantic: WARN — semantic index unavailable (<reason>) — falling back to lexical search` notice to stdout in human mode (strict JSON `.warnings[]` under `--json`, aligned with the constitution stdout-visibility rule; Stage 2 `kb-search` wrapper preserves this contract) and return lexical results.

### FR4: Cross-Run Pipeline Phase-Boundary Auto-Injection (Stage 2)

- Automatically run a tightly bounded semantic recall lookup (hard top-K cap, e.g. top 3–5 ranked paths + concise frontmatter descriptions/snippets, scoped to active learnings/ADRs/specs) at the entry of `brainstorm`, `plan`, `work`, and `review` phases.
- Auto-injection MUST be fail-open (missing weights/corrupt cache emits a single concise warning and never blocks the pipeline) and respect sensitive-query redaction.
- Wire `learnings-researcher` to consult the semantic retriever alongside `INDEX.md`/grep when lexical hits are sparse.

### FR5: Atomic Brand & Documentation Qualification (Stage 2)

- Update `knowledge-base/marketing/brand-guide.md` (Technical-register comparison table) and `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md` (architecture overview) in the same release arc that exposes semantic retrieval to users: replace literal *"no embeddings"* claims with *"No hosted vector DB — markdown stays canonical, disposable local index"* (Technical register) and outcome-only phrasing in General register.
- Update `knowledge-base/marketing/recruitment-messaging-templates.md` (engineering outreach template) if needed to clarify *"no external vector DB"*.

### FR6: Hosted Concierge & Invisible `/api/kb/search` Upgrade (Stage 3)

- Bake the SHA256-pinned quantized ONNX model weights (≤45 MB) into `apps/web-platform/Dockerfile` so no-egress `bwrap` Concierge containers and the web server execute semantic retrieval 100% offline.
- Upgrade `apps/web-platform/app/api/kb/search/route.ts` / `server/kb-reader.ts` to use the shared hybrid engine behind a Flagsmith runtime flag (`soleur:flag-create` workflow), returning the existing `SearchResult[]` JSON contract with automatic fallback to current lexical scan when the flag is off or the index is unavailable.
- Enforce per-workspace cache bounds inside each masked workspace's `.soleur/cache/kb-semantic/` directory.

## Technical Requirements

### TR1: Zero-Egress & Supply-Chain Integrity

- Runtime semantic indexing and querying MUST perform **zero outbound network requests** (verified under deny-all egress per ADR-052).
- On CLI, first-run model weight download MUST verify a pinned SHA256 digest and disclose the download source cleanly; in Docker (`apps/web-platform/Dockerfile`), weights are baked at build time from an immutable SHA256-verified revision (or GHCR/OCI mirror) placed **above** `ENV BUILD_VERSION`/`BUILD_SHA` to preserve the `CACHE-ORDERING INVARIANT`.
- Model weights MUST stay ≤45 MB to protect GHCR→zot push time and the 60 GB `zot` volume.

### TR2: Multi-Tenant Isolation, Security & Erasure (CLO / `USER_BRAND_CRITICAL`)

- Derived indexes MUST reside exclusively inside `<workspace>/.soleur/cache/kb-semantic/` (`chmod 700` dir, `chmod 600` file), NEVER in `$HOME` / `~/.cache/soleur/` (`#9873/#10455` cross-tenant read hazard).
- `.soleur/` MUST remain gitignored and excluded from `apps/web-platform/server/session-sync.ts`'s `knowledge-base/**` allowlist (`hr-never-git-add-a-in-user-repo-agents`) so derived binaries never push to `git-data`.
- Per-workspace placement MUST automatically inherit `deleteWorkspace` Art. 17 erasure (`apps/web-platform/server/account-delete.ts`) and 24h `orphan-reaper.sh` cleanup, with a hard per-workspace cache size cap on the 20 GB `workspaces-luks` volume.
- Copy `ensure-kb-index.sh`'s symlink-refusal and bare-root-skip guards.
- Invoke `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit for any stage touching `.sql` files or `apps/web-platform/app/api/` (`hr-gdpr-gate-on-regulated-data-surfaces`).

### TR3: Container RAM Budget & Concurrency (ADR-062)

- Respect `web-1`'s hard cgroup ceiling (**4096 MB prod / 1536 MB canary**, no swap, −256 MB tmpfs). Because ONNX/WASM allocates off-heap outside V8's 3072 MB cap:
  - Lazy-load model weights on demand (never at container startup — canary boot stays weight-free inside `1536m`).
  - Cap concurrent ONNX inference/index-build executions (or share a single in-process/socket embedder) so concurrent Concierge runs + `/api/kb/search` requests cannot multiply RSS into a cgroup OOM.
  - Monitor `container-restart-monitor` (`class=OOM`) for 72 hours after Flagsmith enablement.

### TR4: AGPL-3.0 Clean-Room & Permissive Licensing

- Zero code, prompts, or schema copied from `hmuhlestein/HephaestusNG` (AGPL-3.0); record clean-room provenance in the Stage 1 ADR and PR descriptions.
- Every direct npm dependency and model weight MUST carry a permissive license (MIT / Apache-2.0 / BSD; no AGPL/GPL/NC clauses), documented in the ADR and `NOTICE`; any transitive optional native image binaries (`@img/sharp-libvips-*`, `LGPL-3.0-or-later`, unused by text-only embeddings) MUST be disclosed in `NOTICE` and excluded or CLO-approved before Stage 3 container distribution (`#13311`).

### TR5: Dark Launch, Observability & Failure Handling

- Ship Stage 3 behind a Flagsmith flag with automatic lexical fallback; any canary probe validating model load MUST ship **non-blocking** first across ≥1 real deploy (`wg-dark-launch-deploy-gates`).
- Mirror any degraded/fallback conditions on `apps/web-platform/app/api/kb/search` via `reportSilentFallback(err, { feature: "kb-semantic-search", op })` (`cq-silent-fallback-must-mirror-to-sentry`).
- Stage 3 plan MUST declare a `## Observability` block with no-SSH `discoverability_test.command` and layer citations (`hr-observability-as-plan-quality-gate`, `hr-observability-layer-citation`), plus track adding `/mnt/data/workspaces` to `apps/web-platform/infra/disk-monitor.sh`.

### TR6: Test & Parity Invariants

- Maintain `plugins/soleur/test/kb-caches-untracked.test.sh` (untracked + gitignored assertions), `plugins/soleur/test/kb-search-lockstep.test.sh`, `plugins/soleur/test/kb-search-support-path.test.sh`, and `plugins/soleur/test/components.test.ts` (`SKILL_DESCRIPTION_WORD_BUDGET`).
- Follow `cq-before-pushing-package-json-changes` (`npx --yes npm@11 install --package-lock-only`) whenever dependencies are added to `package.json` or `apps/web-platform/package.json`.
