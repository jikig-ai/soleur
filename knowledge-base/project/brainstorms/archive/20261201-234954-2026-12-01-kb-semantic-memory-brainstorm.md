---
date: 2026-12-01
topic: kb-semantic-memory
issue: 12525
related_issues: [4206, 1715, 12533]
lane: cross-domain
brand_survival_threshold: single-user incident
status: decided
---

# Knowledge-Base Semantic Memory Layer (#12525 / #4206)

## What We're Building

A **100% local, zero-egress hybrid semantic retrieval layer** over `knowledge-base/` that bridges vocabulary gaps across sessions and product surfaces while keeping git-tracked Markdown as the sole canonical source of truth. The index is a disposable, untracked local cache (ADR-235) stored per workspace under `.soleur/cache/kb-semantic/`.

The capability consolidates three open threads — `#12525` (semantic memory + cross-run retrieval from the HephaestusNG comparison `#12533`, clean-room re-implementation), `#4206` (canonical Stage 3 ADR-trigger from the `#4119` retrieval ladder), and `#1715` (deferred FTS indexing whose >500-file / >500ms triggers have fired on the 14,650-file / ~840ms `/api/kb/search` baseline) — onto **one shared Node 22 retrieval engine** (`node:sqlite` FTS5 + quantized ≤45 MB SHA256-pinned ONNX embeddings with reciprocal rank fusion) serving:

1. **CLI plugin (`kb-search --semantic` + cross-run phase hooks):** explicit semantic search plus tightly bounded top-K semantic recall auto-injected at `brainstorm`, `plan`, `work`, and `review` phase boundaries.
2. **Hosted Concierge & web-platform (`/api/kb/search`):** invisible backend upgrade behind the existing `SearchOverlay` (zero UI changes or jargon) with baked Docker model weights, strict per-workspace cache isolation, and Flagsmith dark-launch gating.
3. **Brand copy alignment:** atomic qualification of the two live "no embeddings" claims (`brand-guide.md:483` and `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md:72`) alongside customer-facing release.

## Why This Approach

Empirical retrieval benchmarks on Soleur's learnings corpus proved keyword retrieval is structurally bounded at heavy paraphrase (`R@5(heavy, grep) ≈ 0.30`; Stage 1 `kb-search` = `0.2947`; Stage 2 LLM paraphrase pre-pass regressed to `0.2566–0.2709`, `gap_skill_roi = -0.0274`; Graphify eliminated in PR `#7205` because headings/links ignore ~98.5% prose). Meanwhile, the active corpus has grown from 1,163 learnings (2026-05-20) to **3,397 non-archive learnings / 4,684 active `.md` files (14,650 total `.md` files)**, and `/api/kb/search` walks the full tree uncached at ~840ms.

We evaluated three delivery shapes and selected **Approach A (Staged Shared Engine)**:

- **Approach A (Chosen — Staged Shared Engine):** One shared local hybrid engine delivered in 3 gated stages: (1) `#4206` ADR + `learning-retrieval-bench.sh` gate (`R@5(heavy) >= 0.40`, identity/light delta `> -0.02`), (2) CLI `kb-search --semantic` + phase-boundary auto-injection + brand copy updates, (3) hosted Concierge & `/api/kb/search` with baked weights, concurrency-capped lazy embedder, Flagsmith dark-launch, non-blocking canary probe, and 72h OOM soak.
- **Approach B (Rejected — FTS5-First Hosted + Vectors on CLI):** Fixes `/api/kb/search` latency fastest but creates a temporary capability split between CLI (semantic) and hosted (lexical-only) and touches hosted search twice.
- **Approach C (Rejected — Single-Arc Big-Bang):** Maximizes blast radius across plugin skills, bench, `Dockerfile`, `/api/kb/search`, `soleur:gdpr-gate`, and marketing copy in one arc, making recall vs. container-RAM issues hard to isolate.

**Rejected substrate (CTO + CLO unanimous):** Remote cloud embeddings + Supabase `pgvector` (closed draft PR `#4212`) is rejected — OpenAI lacks a DPA in `compliance-posture.md`, outbound embedding calls violate no-egress Concierge sandboxes (ADR-052) and `USER_BRAND_CRITICAL` privacy, and Supabase `kb_files`/`kb_chunks` tables pull in full RLS/DSAR/legal-doc lockstep overhead.

## User-Brand Impact

- **Artifact:** `kb-search --semantic`, pipeline phase-boundary semantic recall hooks (`brainstorm`/`plan`/`work`/`review`), hosted Concierge containers, and `apps/web-platform/app/api/kb/search/route.ts`.
- **Vector:** Cross-tenant index leakage via shared `$HOME` (`#9873/#10455`), silent OOM kills of `web-1` (4 GB cap, ADR-062) during concurrent ONNX loads, unupdated public *"No vector DB, no embeddings"* claims triggering deceptive-advertising / HN credibility damage, or silent retrieval regression dropping critical prior learnings.
- **Threshold:** `single-user incident` (tagged `USER_BRAND_CRITICAL=true` per `#5175`).

### Worst-case incident narrative

A hosted founder types confidential M&A or customer details into `/api/kb/search` or a Concierge session. If the semantic index were stored in `$HOME` (`~/.cache/soleur/`) rather than the masked per-workspace path, a co-hosted workspace could read another tenant's semantic cache (`#9873/#10455`). Alternatively, if concurrent Concierge sessions each instantiate an unconstrained ONNX runtime, off-heap RSS breaches `web-1`'s 4096 MB cgroup limit (ADR-062), OOM-killing live user sessions and Inngest crons. Finally, shipping embeddings publicly while `brand-guide.md` and the flagship blog post still assert *"No embeddings"* invites EU UCPD / HN credibility backlash. Every control in this spec (per-workspace `.soleur/cache/`, zero outbound egress, concurrency-capped lazy embedder, Flagsmith dark-launch, atomic copy qualification) directly closes these vectors.

## Key Decisions

| Decision | Choice | Rationale |
|---|---|---|
| Target surfaces | Both local CLI plugin AND hosted Concierge / web-platform (`/api/kb/search`) | Avoids expanding a CLI-only gap during Phase 4 cloud-first validation while dogfooding on Soleur's 14.6k-file KB. |
| Hosted UX shape | Invisible backend upgrade behind existing `SearchOverlay` (no new UI controls/badges) | Keeps General register jargon-free ("recalls past decisions even in different words") and avoids unnecessary UI surface churn (Phase 3.55 wireframe gate genuinely does not trigger). |
| Retrieval substrate | 100% local in-process hybrid (`node:sqlite` FTS5 + quantized ≤45 MB SHA256-pinned ONNX embeddings, RRF fusion) | Zero outbound egress (compatible with no-egress `bwrap` Concierge per ADR-052, zero new DPA/sub-processor), preserves exact-match identity recall via FTS5 while breaking the 0.30 heavy-paraphrase grep ceiling. |
| Canonical source & cache contract | Markdown remains sole source of truth; derived index is untracked/gitignored under `<workspace>/.soleur/cache/kb-semantic/` (`0700`/`0600`) | Honors ADR-235 (never committed, zero DIRTY PR livelocks), avoids shared-`$HOME` cross-tenant hazard (`#9873/#10455`), excludes cache from `knowledge-base/**` auto-commit (`hr-never-git-add-a-in-user-repo-agents`), and inherits `deleteWorkspace` Art. 17 erasure + 24h orphan reaper. |
| Cross-run agent recall | `kb-search --semantic` + bounded top-K auto-injection at `brainstorm`, `plan`, `work`, `review` boundaries | Matches HephaestusNG cross-run recall value cleanly; bounded top-K cap and fail-open fallback prevent prompt bloat or degraded-index stalls. |
| Corpus scope | All active (non-archive) KB `.md` files respecting ADR-174/ADR-300 exclusions, with `--scope` filtering (`learnings`, `adrs`, `specs`, `all`) | Supports both engineering learnings benchmarks (3,397 files) and hosted founder business KBs (product/marketing/legal/ops, 4,684 active files). |
| Governance & rollout sequencing | Approach A: Stage 1 (`#4206` ADR + bench gate) → Stage 2 (CLI + phase hooks + brand copy) → Stage 3 (hosted Dockerfile weights + Flagsmith dark-launch + 72h OOM soak) | Honors `#4119` FR7+TR6 / `#4206` ADR-before-code hard gate and `wg-dark-launch-deploy-gates`. |
| Brand messaging | Update `brand-guide.md:483` and `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md:72` atomically with ship | Resolves CMO + CLO deceptive-claim risk: *"No hosted vector DB — markdown stays canonical, disposable local index"* (Technical register); outcome-only in General register. |
| AGPL-3.0 & license boundary | Strict clean-room re-implementation from HephaestusNG; permissive-only deps & weights (MIT/Apache-2.0/BSD, SHA256-pinned + `NOTICE`) | Soleur (`BSL 1.1 → Apache-2.0`) is AGPL-3.0-incompatible (CLO). |
| Skill description budget | Keep `kb-search`'s 22-word `description:` unchanged; do not add a new skill | Cumulative budget is `2,469 / 2,490` words (1 word net headroom after `compound-promote`'s 20-word dry-render reserve). |
| Support persona | Remains lexical-only (no Bash, per `kb-search-support-path.test.sh`) | Preserves zero-escalation support sandbox invariant. |

## Open Questions

- **Exact quantized ONNX model & chunking parameters (CTO-owned in Stage 1 ADR `#4206`):** Selection among permissive ≤45 MB 384-dim models (e.g., `bge-small-en-v1.5` int8 vs `all-MiniLM-L6-v2` int8 vs `nomic-embed` quantized), chunk window/overlap, and RRF `k` constant — to be benchmarked empirically on `scripts/learning-retrieval-bench.sh` against the 3,397-learning corpus.
- **Embedder process-sharing topology on `web-1` (CTO/COO-owned in Stage 1 ADR / Stage 3 plan):** Whether hosted Concierge bwrap children query a shared local socket/singleton embedder or run concurrency-capped lazy loads to stay safely inside ADR-062's 4096 MB prod / 1536 MB canary cgroup cap.
- **Stage 2 paraphrase pre-pass disposition (Stage 1 ADR `#4206`):** Per `#4206` AC, explicitly decide in the ADR whether Stage 2's inline paraphrase pre-pass (`stage-2-paraphrase-union-v1`) remains as a lexical fallback when `--semantic` is unavailable or is retired with falsification data preserved.
- **Retrieval bench cost-ceiling recalibration:** `scripts/learning-retrieval-bench.sh` currently caps `COST_CEILING_USD=5.00`, which trips on a cold 3,397-learning paraphrase run (~$9.34 conservative estimate); Stage 1 plan must decide whether to run against a stratified sample, reuse a cached paraphrase corpus, or operator-ack a raised ceiling.
- **`/mnt/data/workspaces` disk monitoring (`apps/web-platform/infra/disk-monitor.sh`) (out of scope for Stage 1–2; Stage 3 companion or follow-up):** `disk-monitor.sh` currently checks `/` only (`apps/web-platform/infra/disk-monitor.sh:67`), not the 20 GB `workspaces-luks` volume where per-workspace `.soleur/cache/kb-semantic/` will reside.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering (CTO)

**Summary:** Rejects cloud embeddings + Supabase `pgvector` (egress, DPA, offline Concierge break) and pure-vector search (identity regression). Recommends Node 22 `node:sqlite` FTS5 + quantized local ONNX embeddings (RRF fusion), strictly gated on `#4206`'s ADR + `learning-retrieval-bench.sh` (`R@5(heavy) >= 0.40`, identity/light delta `> -0.02`), content-hash freshness (never mtime), visible fallback warnings on corrupt/missing index, and staged hosted rollout.

### Product (CPO)

**Summary:** Flags that solo-founder beta KBs (<200 files) do not yet show retrieval pain compared to Soleur's 14.6k-file internal KB, and warns against widening CLI-vs-cloud divergence during Phase 4. Consolidating `#12525` + `#4206` onto both CLI and hosted `/api/kb/search` (invisible backend upgrade) with CMO-coordinated brand alignment resolves the cloud-parity and brand-trust concerns.

### Legal (CLO)

**Summary:** Conditional go for 100% local in-process scope subject to: (1) AGPL-3.0 clean-room record from HephaestusNG + permissive-only dep/model-weight license audit with SHA256 pin & `NOTICE`; (2) zero outbound runtime API egress (keeps local CLI confidentiality-not-GDPR framing; avoids OpenAI DPA blocker); (3) per-workspace cache strictly outside `$HOME` (`#9873/#10455` cross-tenant hazard) with Art. 17 erasure inheritance; (4) atomic qualification of the two *"no embeddings"* public claims (EU UCPD / *Code de la consommation* L121-2); and (5) mandatory `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit for any `.sql` file or `apps/web-platform/app/api/` edit.

### Marketing (CMO)

**Summary:** Core brand wedge is git-owned, human-editable, non-black-box memory — not ideological rejection of local indexes. Two surfaces (`brand-guide.md:483` and `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md:72`) literally say "no embeddings" and must be updated atomically with ship to *"No hosted vector DB — markdown stays canonical, disposable local index."* Confine "embeddings/local index" to Technical register; keep General register outcome-only ("recalls past decisions even in different words").

### Operations (COO)

**Summary:** Zero marginal opex ($0/mo, no new vendor), but flags three hard hosted constraints: (1) bake ≤45 MB SHA256-pinned weights above `ENV BUILD_VERSION`/`BUILD_SHA` in `apps/web-platform/Dockerfile` to preserve build cache and the 60 GB zot budget; (2) protect ADR-062's 4096 MB prod / 1536 MB canary cgroup cap from off-heap ONNX/WASM RSS multiplication via lazy loading, weight-free canary boot, concurrency caps, and 72h OOM watch; (3) bound per-workspace `.soleur/cache/kb-semantic/` size on the 20 GB `workspaces-luks` volume and add `/mnt/data/workspaces` to `disk-monitor.sh`. Ship behind Flagsmith with FTS5/lexical fallback and a non-blocking canary probe (`wg-dark-launch-deploy-gates`).

## Capability Gaps

| Gap | What's missing | Domain | Why needed |
|---|---|---|---|
| Local ONNX / vector runtime dependency | Zero ML/embedding/ONNX dependencies exist in root or web-platform `package.json`, and `plugins/soleur/package.json` does not exist (evidence: Repo Research inspection of `package.json` and `apps/web-platform/package.json`, `git ls-tree origin/main plugins/soleur/package.json` empty). | Engineering | Required to execute local quantized embeddings in Node 22 without Python or outbound API calls. |
| Workspace LUKS volume disk monitoring | `apps/web-platform/infra/disk-monitor.sh` monitors `/` only (`grep -n 'df ' apps/web-platform/infra/disk-monitor.sh` → lines 67 & 71 check `/` only; zero references to `/mnt/data/workspaces`). | Operations | Per-workspace `.soleur/cache/kb-semantic/` indexes will consume space on the 20 GB `workspaces-luks` volume; Stage 3 rollout needs visibility before saturation. |
| Skill description word-budget headroom | Cumulative model-visible skill descriptions sit at `2,469 / 2,490` words (`plugins/soleur/test/components.test.ts:22`), with 20 words reserved by `compound-promote` dry-render test → **1 word net headroom**. | Engineering | Prevents growing `kb-search`'s 22-word `description:` or adding a new skill without sibling trims; constrains design to extending `kb-search` flags in body prose only. |

## Productize Candidates

None. Extending `kb-search`, pipeline phase hooks, and `/api/kb/search` with local hybrid semantic retrieval is a one-time architectural capability, not a recurring manual workflow.

## Related

- Primary issue: `#12525` (`feat(engineering): semantic memory layer over knowledge-base — embeddings + cross-run retrieval`)
- Parent epic: `#12533` (`epic: agent-runtime gaps surfaced by the HephaestusNG comparison`)
- Consolidated ADR-trigger issue: `#4206` (`feat(kb-search): Stage 3 — embeddings/RAG retrieval (ADR-trigger)`)
- Consolidated latency/FTS issue: `#1715` (`feat: KB search indexing for large knowledge bases`)
- Prior retrieval ladder: `#4119` (Stage 1 PR `#4156`), `#4176` (Stage 2 PR `#4183`), closed draft ADR PR `#4212`, Graphify eval PR `#7205`
- Governing ADRs: ADR-052 (container egress), ADR-062 (container RAM cap), ADR-075 (tenant isolation), ADR-174 & ADR-300 (KB index exclusions), ADR-235 (untracked generated caches)
- Spec: `knowledge-base/project/specs/feat-12525-kb-semantic-memory/spec.md`
- Branch: `feat-12525-kb-semantic-memory`
- Draft PR: `#13281`
