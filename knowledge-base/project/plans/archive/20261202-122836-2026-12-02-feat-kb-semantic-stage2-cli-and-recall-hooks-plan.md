---
title: "feat(kb-semantic): Stage 2 — CLI kb-search --semantic, phase-boundary recall hooks, and atomic brand copy"
type: feat
date: 2026-12-02
slug: feat-kb-semantic-stage2-cli-and-recall-hooks
branch: feat-one-shot-13310-kb-semantic-stage2
issue: 13310
closes: 13310
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(kb-semantic): Stage 2 — CLI kb-search --semantic, phase-boundary recall hooks, and atomic brand copy

## Enhancement Summary

**Deepened on:** 2026-12-02
**Sections enhanced:** Proposed Solution, Technical Approach (Skill-Body Budget, Precedent Diffs, Security & Concurrency Invariants), Observability, Encryption Posture, Guard Contract, Acceptance Criteria, Test Scenarios, Integration Verification, Dependencies & Risks
**Agents & audits executed:** `soleur:plan-review` panel (`dhh-rails-reviewer`, `kieran-rails-reviewer`, `code-simplicity-reviewer`, `architecture-strategist`, CTO DevEx, Step 4.5 Advisor), CTO binding follow-ups T5 & T6, `soleur:deepen-plan` Precedent-Diff (§4.4) + Verify-the-Negative & Post-Edit Self-Audit (§4.45), `security-sentinel`, `performance-oracle`, `data-integrity-guardian`, `test-design-reviewer` + `pattern-recognition-specialist`, `agent-native-reviewer` + `user-impact-reviewer`.

### Key Improvements from Deepening

1. **Architecture simplified & drift-proofed (CTO T5 & T6):** Superseded 5-`.mjs` copying with `--deps-dir` hydrating ONLY `node_modules` + `$INSTALL_DIR/.soleur-package-lock.sha256` (zero `.mjs` copying; 4 offline-core modules 100% untouched); adopted unconditional passive `--no-embed-sync` (hitting `store.mjs:417` partial index `idx_chunks_embedded` in `0.006 ms`) + zero-fork passive short-circuit (~3 ms on hosted `ENOENT` and unconfigured workstations, zero `.soleur/` created, fail-loud `verify-weights` on tamper).
2. **Security & concurrency gaps closed (`security-sentinel` + `data-integrity-guardian`):** Unified stamp path at `$INSTALL_DIR/.soleur-package-lock.sha256` with safe rollback (`.sha256.old`) and atomic temp+rename write; added spec-compliant `@huggingface/transformers` v4 conditional-export resolver (`"node"` -> `"import"` -> `"default"`) with eager symlink/containment validation + lazy `import()`; replaced `perl alarm exec` (`rc=142` + bash `Alarm clock` stderr leak) with a fork-and-kill Perl watchdog emitting uniform `rc=124` with zero stderr; added `compgen -e` case-insensitive `npm_config_*`/`NODE_OPTIONS` scrubbing; scoped `wrapStoreError()` strictly to store calls inside `runCli()` with `err.errcode & 0xff` and explicit `SQLITE_CORRUPT` (`11`/`26`) fail-loud exclusion; closed dangling-symlink passive bypasses (`-L` before `-e`/`-d`); added `createdTmp` ownership flag + pre-rename TOCTOU check in `ensureModelWeights()`.
3. **Agent, UX, & Legal/CI precision (`agent-native` + `user-impact` + `test-design`):** Pinned exact 170–174 B `${CLAUDE_PLUGIN_ROOT}` 1-line pointers (`brainstorm` `91 B`, `plan` `233 B`, `work` `278 B`, `review` `386 B` spare); eliminated hosted Concierge LLM narration leaks & `--explicit` hosted `ENOENT` crash; expanded `privacy-policy.md` §4.1 & §10 to cover both `download-weights` and `hydrate-kb-semantic-deps.sh`; fixed `scripts/guard-vacuity-floor.test.sh` path, added `scripts/test-affected-kb-consumers.test.sh`, pinned `python3 scripts/regenerate-shard-manifest.py --incremental --write`, and added `SOLEUR_KB_SEMANTIC_TIMEOUT_SECS` + `SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR` test seams.

## Overview

Stage 2 of `ADR-337` (Ref `#12525`, following Stage 1 `PR #13281`) wires user-facing local hybrid semantic retrieval (`kb-search --semantic` with `--scope learnings|adrs|specs|all`, standalone lockfile-hashed `node_modules` hydration via `--deps-dir`, and bounded cross-run phase-boundary recall across `brainstorm`, `plan`, `work`, `review`, and `learnings-researcher`) onto the isolated Stage 1 engine (`plugins/soleur/lib/kb-semantic/` + `kb-semantic-cli.mjs`), retires the falsified Stage 2 query-paraphrase pre-pass (`stage-2-paraphrase-union-v1`) in lockstep with its guard test, atomically qualifies public and internal brand/blog "no embeddings / no vector DB" claims in their strict Technical vs. General registers, and fulfills the binding CLO Chapter V ruling on explicit CLI `download-weights` disclosure (including lockstep updates to the three published legal notices, their Eleventy mirrors, and `LEGAL_DOC_SHAS`).

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue Claim | Codebase Reality (Verified Live) | Plan Response |
|---|---|---|
| Wire pointers into `brainstorm`, `plan`, `work`, `review` leaving `>= 50 B` spare in `skill-body-budget.json` (`#13310` §2) | Measured live (`wc -c` vs `plugins/soleur/test/skill-body-budget.json`): `brainstorm` has `261 B` spare, `plan` has **`11 B` spare**, `work` has **`36 B` spare**, and `review` has **`2 B` spare** BEFORE edits; `scripts/lint-skill-body-budget.py:207-214` forbids raising ceilings in any PR that touches a `SKILL.md`. | Trim verified unpinned historical `**Why:**` prose in `plan` (`-392 B`), `work` (`-416 B`), and `review` (`-558 B`) alongside exact 170–174 B `${CLAUDE_PLUGIN_ROOT}` recall pointers so every edited lifecycle `SKILL.md` lands at `<= ceiling - 50` at PR QA (`91–386 B` spare) with zero edits to `skill-body-budget.json` and no permanent shadow ceiling in CI (CTO T4 + `plan-review`). |
| CLO Chapter V review on Hugging Face Hub disclosure vs first-party/GHCR mirror (`#13310` §5) | `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` and their Eleventy mirrors currently carry PR `#10064`'s exclusive *"One exception, started by you: a version check"* / *"only requests they should expect to see"* wording. Shipping user-facing `download-weights` without updating them makes live legal pages affirmatively false on merge. | Adopted CLO L1 binding ruling: approve direct Hugging Face Hub opt-in `download-weights` + pre-download notice on stderr + mandatory lockstep updates to all 6 legal files (covering both `download-weights` and `hydrate-kb-semantic-deps.sh`) + `apps/web-platform/lib/legal/legal-doc-shas.ts` (no `TC_VERSION` bump, no first-party mirror, no Art. 30 PA / DPA row). |
| Standalone dep hydration matching `pencil-setup/scripts/copy_adapter.sh` (`#13310` §1) | Installing `node_modules` in-place under `plugins/soleur/lib/kb-semantic/` breaks read-only plugin caches and `install-opencode-adapter.ts:328-334,407-410,436-438`; copying `.mjs` source files would silently break semantic recall on every plugin update. Meanwhile `plugins/soleur/lib/kb-semantic/embedder.mjs:323,363-373` **already accepts `importTransformers`** after setting `HF_HUB_DISABLE_TELEMETRY = "1"`. | Adopted CTO T5 (superseding T1 after `plan-review`): hydrate **ONLY `node_modules` + `$INSTALL_DIR/.soleur-package-lock.sha256`** into `${SOLEUR_KB_SEMANTIC_INSTALL_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/soleur-kb-semantic}` (zero `.mjs` copying), keep all 4 offline-core modules untouched, pass `--deps-dir` to `${PLUGIN_ROOT}/lib/kb-semantic-cli.mjs`, and collapse wrapper CLI resolution to 2 checks. |
| Three brand/blog files carry "no embeddings / no vector DB" claims (`#13310` §4) | Repo-wide grep found two additional active occurrences: `knowledge-base/marketing/content-strategy.md` (`### Gap 17` says copy remains intact until Stage 2) and `knowledge-base/overview/vision.md` (`### 1. Compounding Knowledge Base`: `"No vector database, no black-box embeddings."`). Also `#13310` body quotes superseded `cap = 2` metrics (`0.9020`) rather than canonical `ADR-337` `cap = 6` (`0.8667`). | Update all 5 files atomically (`brand-guide.md`, `recruitment-messaging-templates.md`, `2026-05-12-company-as-a-service-platform.md`, `content-strategy.md`, `vision.md`) per CPO+CMO+CLO L3; pin canonical `ADR-337` (`0.8667`, `33.1 ms` p50, `87 MiB`) everywhere. |
| `kb-semantic-cli.mjs › ensureModelWeights()` writes `.tmp-*` inside `<modelDir>/<modelId>/` | On `SIGKILL` or during an active ~10 s download, `verifyModelDirIntegrity()` (`embedder.mjs:287`) sees the `.tmp-*` dotfile and fails loud with `E_UNEXPECTED_MODEL_FILE`, permanently bricking retries and concurrent passive recall sessions. | Stage each download to a flat temp file outside `<modelDir>/<modelId>` at `<absModelDir>/.tmp-download-${process.pid}-${hex}` (same filesystem for atomic `renameSync`, guarded by `createdTmp` ownership flag + pre-rename TOCTOU re-check) and sweep stale `.tmp-download-*` files only when dead-PID (`ESRCH`, never `EPERM`) or mtime-aged (`> max(2 * timeoutMs, 300_000)` ms). |
| Passive recall on fresh worktrees with weights + unconfigured workstations | On a fresh worktree (`one-shot`), 3,398-doc cold embedding takes ~912 s (exceeding `timeout 15` on every turn, and turn-2 `store.mjs:613-621` `missingEmbedPaths` re-triggers cold embed); on unconfigured workstations, creating `.soleur/cache/kb-semantic/index.sqlite` unasked duplicates `git grep`. | Adopted CTO T6: passive mode passes `--no-embed-sync` unconditionally (fast FTS5 refresh + `0.006 ms` `idx_chunks_embedded` check + O(1) 1-query vector search when scope has vectors, or `lexicalOnly` skip when 0 vectors exist) AND short-circuits (`exit 0`, empty stdout/stderr, zero `.soleur/` created) when `CLI_PATH`, Node `>= 22.13`, weights, or deps are absent (running `verify-weights` first if weights/symlinks exist without deps so tamper fails loud). |
| `kb-search-lockstep.test.sh` & `kb-search-cache.sh` retirement | `kb-search-cache.sh` has 0 callers outside `kb-search/SKILL.md` and 1 baseline row (`fixture-relative-assert.baseline.txt:411`); `scripts/learning-retrieval-bench.test.sh:122-134` pins 192+ self-tests covering historical Stage 2 paraphrase falsification. | Delete `kb-search-cache.sh` + drop baseline row `:411` via `--write-baseline`; retain bench code in `scripts/learning-retrieval-bench.sh` (updating comments only); pivot `kb-search-lockstep.test.sh` to assert Stage 2 paraphrase retirement + Stage 2 CLI/scope/script lockstep + 22-word description cap (CTO T3). |

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs verified live (`gh issue view` / `gh pr view`):** `#13310` is `OPEN` (milestone `Post-MVP / Later`, 1 comment: CMO Beat 1 technical-register distribution schedule); `PR #13281` is `MERGED` (`2026-12-02T05:04:13Z`, closing `#4206`); `#12525` is `OPEN` (umbrella epic for Stage 3 `#13311`).
- **Collision pre-check (`collision-precheck.sh 13310`):** Returned open draft PR `#13344` (`headRefName: feat-one-shot-13310-kb-semantic-stage2`, our own branch WIP PR — not a duplicate) and 3 foreign `test-all.sh` processes owned by unrelated worktree `feat-one-shot-8124-logtail-source-decline`.
- **Stage 1 artifacts verified on `origin/main`:** `plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs`, `kb-semantic-cli.mjs`, `package.json`, `package-lock.json`, `.npmrc`, `NOTICE`, `kb-semantic-guards.test.sh` (19 cases), `kb-semantic.test.ts`, `scripts/probe-kb-semantic-stage1.sh`, `ADR-337`, `NFR-048`, and `knowledge-base/engineering/architecture/diagrams/{model,views,spec}.c4` (`platform.plugin.kbSemantic`).

### Mechanism Minimality Gate — Property List & Cut List (Phase 0.6b + `plan-review` Refinement)

**Property List (discrete observable outcomes required by `#13310`):**

1. A CLI user can run `soleur:kb-search --semantic [--scope learnings|adrs|specs|all] [--limit N] <query>` backed by the Stage 1 hybrid engine, seeing a single deduped visible stdout `kb-semantic: WARN` banner + one ordered remediation list on missing deps/weights (and clean `ENOENT` fallback in hosted Concierge without unrunnable local commands), without growing `kb-search`'s 22-word `description:` or breaking the Bash-free Support-persona path (`kb-search-support-path.test.sh`).
2. A standalone plugin user (including read-only plugin caches and OpenCode installs) can deterministically hydrate `kb-semantic` `node_modules` keyed on `plugins/soleur/lib/kb-semantic/package-lock.json` SHA256 using `npm ci --ignore-scripts` and ADR-191 `.npmrc` via `--deps-dir`, without polluting `plugins/soleur/lib/kb-semantic/`, failing `install-opencode-adapter.ts --check`, or breaking on future `.mjs` plugin updates.
3. `brainstorm`, `plan`, `work`, `review`, and `learnings-researcher` can invoke bounded cross-run phase-boundary semantic recall via `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` (zero `${CLAUDE_PLUGIN_ROOT}/` occurrences -> W4a/W4b clean) while leaving `>= 50 B` spare in `skill-body-budget.json`.
4. Passive phase-boundary recall silently degrades (exit `0`, empty stdout/stderr, zero `.soleur/` created on missing prereqs, zero `kb-semantic: WARN` / `ExperimentalWarning` / LLM narration bleed, unconditional `--no-embed-sync` preventing fresh-worktree cold-index hangs) on `ENOENT` (hosted Concierge `_plugin-vendored/` strips `*.mjs` via `apps/web-platform/.dockerignore:247-260`), missing/`< 22.13` `node`, missing weights/deps, `bare_repo`, `timeout (124/142)`, `E_SQLITE_BUSY`, or `E_READONLY_WORKSPACE`, while still failing loud on integrity/security faults (`E_WEIGHT_SHA256_MISMATCH`, `E_SYMLINK_REFUSED`, `E_UNEXPECTED_MODEL_FILE`, `E_GITIGNORE_UNCOVERED`, `E_OUTSIDE_WORKSPACE`, `E_INVALID_WORKSPACE_ROOT`, `E_INVALID_DEPS_MANIFEST`, `SQLITE_CORRUPT`) and any unknown error.
5. The falsified Stage 2 query-paraphrase pre-pass (`stage-2-paraphrase-union-v1`, Phase 2.5, `kb-search-cache.sh`) is cleanly retired from `kb-search/SKILL.md` in lockstep with `plugins/soleur/test/kb-search-lockstep.test.sh` while preserving historical bench reproducibility in `scripts/learning-retrieval-bench.sh`.
6. Public and internal brand/blog claims (`brand-guide.md`, `recruitment-messaging-templates.md`, `2026-05-12-company-as-a-service-platform.md`, `content-strategy.md`, `vision.md`) are updated atomically in their strict Technical vs. General registers.
7. User-facing CLI `download-weights` complies with CLO's binding Chapter V ruling (stderr pre-download notice + lockstep legal-doc & mirror updates covering both `download-weights` and `hydrate-kb-semantic-deps.sh` + `LEGAL_DOC_SHAS` re-pin, no first-party mirror, no `TC_VERSION` bump).

**Cut List (mechanisms rejected before or during `plan-review`):**

- **First-party / GHCR / R2 weight mirror (Option B)** -> property 7 -> **Cut by CLO L1 ruling**: hosting weights on Jikigai infra converts an anonymous user download into a Jikigai-controlled Art. 30 processing activity; GHCR still contacts US hosts with extra OCI complexity.
- **Copying 5 `.mjs` source files + 5-tier CLI resolver (initial CTO T1)** -> property 2 -> **Cut by CTO T5 ruling (`plan-review` DHH #1)**: `embedder.mjs:323,367` already accepts `importTransformers`; hydrating only `node_modules` via `--deps-dir` eliminates silent `.mjs` drift on plugin upgrades, 5x `cmp -s` forks per recall, and duplicated `.mjs` manifests.
- **`--quiet-degrade` CLI flag inside `kb-semantic-cli.mjs`** -> property 4 -> **Cut by CTO T2 ruling**: `kb-semantic-cli.mjs` is stripped (`ENOENT`) in hosted `_plugin-vendored/`, so a `.mjs` flag cannot run there; `kb-semantic-recall.sh` handles both `ENOENT` and passive silence without weakening `kb-semantic-cli.mjs`'s visible-warning contract.
- **In-place `plugins/soleur/lib/kb-semantic/node_modules` hydration** -> property 2 -> **Cut by CTO T1/T5 ruling**: fails on read-only plugin caches and breaks `install-opencode-adapter.ts:328-334,407-410,436-438`.
- **Raising `skill-body-budget.json` ceilings OR baking permanent `>= 50 B` shadow ceilings into `kb-semantic-stage2.test.sh`** -> property 3 -> **Cut by CTO T4 + `plan-review` (`architecture-strategist`/`dhh`/`code-simplicity`)**: `lint-skill-body-budget.py` forbids raising ceilings, and a permanent `ceiling - 50` test would break unrelated future PRs; verify `>= 50 B` spare at PR QA time only.
- **Custom `E_DOWNLOAD_NETWORK_ERROR` code & nested `.tmp-download-*/` directory** -> property 7 -> **Cut by `plan-review` (`code-simplicity`/`kieran`)**: flat `<absModelDir>/.tmp-download-${process.pid}-${hex}` file is simpler and avoids directory cleanup overhead; existing `E_INTERNAL` already fails loud with exit 1.

### Key Repository & Institutional Learning Findings

- **Stage 1 engine & guards:** `plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs` (left 100% untouched for Stage 3 mirror parity), `plugins/soleur/lib/kb-semantic-cli.mjs`, `plugins/soleur/test/kb-semantic-guards.test.sh` (`MIN_CASES=19`, G1 forbids `$HOME` reads in `.mjs` files AND preserves string literals — never write `os.homedir`/`process.env.HOME`/`XDG_CACHE_HOME` even in `HELP_TEXT`; G2 forbids network/stdout in offline-core modules), `scripts/probe-kb-semantic-stage1.sh`.
- **Hydration & fixture-scan precedent:** `plugins/soleur/skills/pencil-setup/scripts/copy_adapter.sh` has 7 baselined hits in `fixture-relative-assert.baseline.txt:431` (shrink-only baseline). New scripts MUST achieve **0** hits under `fixture-scan.py --rule relative` & `--rule operand` by using byte-exact `assert_fixture_dir` from `plugins/soleur/test/test-helpers.sh:367-376` (column-0 `}`) inside every function scope performing `rm -rf`/`mv`/`cp`/`>` (remembering chain-root rule: guard `var` or `endvar`, not intermediate variables) and following `scripts/lint-trap-tempfile-ownership.py` Rules (c) & (e) (`EXIT` trap in same file, never literal `/tmp` or `/var/tmp` in `mktemp`).
- **W4a/W4b & budget learnings:** `knowledge-base/project/learnings/2026-11-27-extending-read-surface-references-across-lifecycle-skills-hits-w4-and-byte-ceilings.md` (zero `${CLAUDE_PLUGIN_ROOT}/` inside `references/*.md`; use `<plugin-root>` placeholder matching `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md:5`); `2026-11-17-merge-queue-ate-byte-headroom-and-cla-startup-failure-needs-reopen.md` (`>= 50 B` headroom); `2026-09-23-compressing-prose-to-fit-a-byte-ceiling-dropped-the-conditions-that-made-it-correct.md` (trim only historical `**Why:**` narratives, never conditional qualifiers or pinned anchors).
- **Skill description budget baseline (Phase 1.8):** `kb-search/SKILL.md` `description:` is **22 words / 146 chars**; cumulative budget is **2,469 / 2,490** (`SKILL_DESCRIPTION_WORD_BUDGET` in `plugins/soleur/test/components.test.ts:22`). `kb-search` `description:` stays **byte-identical** (zero delta -> Cursor stub `plugins/soleur/cursor/skills/soleur-kb-search/SKILL.md` stays in sync without running `sync-cursor-name-map.ts`).
- **Ratchet, shard-manifest, & KB-consumer gates:** `apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv:43` pins `3` occurrences of `bash scripts/ensure-kb-index.sh` in `kb-search/SKILL.md` (preserve all 3); `plugins/soleur/test/fixture-relative-assert.baseline.txt:411` pins `1` row for `kb-search-cache.sh` (drop via `--write-baseline`); `plugins/soleur/test/generate-kb-index.test.sh:488-505` (TS9) pins `spec.md` and `tasks.md` in `learnings-researcher.md`; `scripts/lib/test-affected-paths.sh` requires `"${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"` + `"plugins/soleur/test/test-helpers.sh"` + `"scripts/lib/test-affected-paths.sh"` + trailing `/` on dirs; `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` MUST be updated via `python3 scripts/regenerate-shard-manifest.py --incremental --write` (never hand-edited); `scripts/test-affected-kb-consumers.test.sh` requires fixture KB strings to be rooted under `$FIXTURE_WS/knowledge-base/...` or preceded by `fixture`/`sandbox`/`tmp` on the same line.
- **Legal gates:** `scripts/lint-legal-scope-block-placement.sh --base origin/main`, `scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`, `apps/web-platform/scripts/check-tc-document-sha.sh` (run from worktree root), `apps/web-platform/test/legal-doc-consistency.test.ts`. Leave `**Last Updated:**` and Eleventy `<p>Effective ... | Last Updated ...</p>` untouched; append identical `**Amended:**` paragraphs; do NOT touch the pre-drifting `- **Anthropic Claude API:**` bullet in `gdpr-policy.md` §6; use anchorless mirror links `(/legal/privacy-policy/)` or plain prose `"Privacy Policy Section 4.1"`; phrase new text as software-behavior statements (avoiding `SCOPE_VERB_RE` + `LOCALITY_CLAIM_RE` collisions).
- **Binding Rulings:** CTO T1–T6 (2026-12-02) and CLO L1–L4 (2026-12-02) persisted in `knowledge-base/project/specs/feat-one-shot-13310-kb-semantic-stage2/decision-challenges.md`.

## Open Code-Review Overlap

Checked open `code-review` issues via `gh issue list --label code-review --state open` + standalone `jq --arg` across all planned files (Phase 1.7.5):

- **`#4133`** (*follow-through(#4116): Schema parity test for `## Observability` block*) touches `plugins/soleur/skills/plan/SKILL.md` -> **Acknowledge**: distinct concern (Observability schema parity test); this plan adds only a 1-line recall pointer in `plan/SKILL.md` §Phase 1 and trims an unrelated historical `**Why:**` block outside §2.9.
- **`#10240`** (*review: campaign calendar refresh on PR 10140*) & **`#3649`** (*marketing: PR-A2 #3603 content brief*) touch `knowledge-base/marketing/content-strategy.md` -> **Acknowledge**: unrelated marketing campaigns; this plan updates only `### Gap 17` Stage 2 status.

## Problem Statement

Stage 1 (`PR #13281`, `ADR-337`) delivered and empirically proved the isolated local hybrid retrieval engine (`R@5(heavy) = 0.8667`, `33.1 ms` p50, `87 MiB` SQLite, `$0/mo`), but left it unwired from every user and agent surface:

1. Users cannot invoke `soleur:kb-search --semantic` or `--scope learnings|adrs|specs|all`, and `kb-search` still executes the empirically regressive Stage 2 LLM query-paraphrase pre-pass (`stage-2-paraphrase-union-v1`, `R@5(heavy) = 0.2709`) alongside `kb-search-cache.sh` (which writes plaintext queries to `.soleur/cache/kb-search/query-paraphrases.ndjson`).
2. Standalone plugin installs (including read-only plugin caches and OpenCode installs) have no lockfile-SHA256-keyed dependency hydration script matching the `copy_adapter.sh` security standard.
3. Lifecycle skills (`brainstorm`, `plan`, `work`, `review`) and `learnings-researcher` still rely purely on keyword grep at phase boundaries and miss vocabulary-divergent prior learnings and ADRs, while hosted Concierge containers strip `*.mjs` (`apps/web-platform/.dockerignore:247-260`) and must never leak developer-register `kb-semantic: WARN` banners to non-technical founders.
4. Shipping local ONNX embeddings and user-facing `download-weights` without atomically updating public brand/blog copy and published `docs/legal/` single-exception clauses would create active misleading-claim and disclosure drift on `main`.

## Proposed Solution

Deliver Stage 2 (`#13310`) as one atomic PR implementing all seven properties above, governed by CTO rulings T1–T6, CLO rulings L1–L4, CPO sign-off, CMO exact copy, SpecFlow edge-case closures, `soleur:gdpr-gate`, `soleur:plan-review`, and `soleur:deepen-plan`:

1. **Hydration & Wrapper Scripts (`plugins/soleur/skills/kb-search/scripts/`, bash 3.2-compatible, `0` hits in `fixture-scan.py`):**
   - `hydrate-kb-semantic-deps.sh [--check] [--plugin-root <dir>]` (CTO T5 + `plan-review` + `deepen-plan`):
     - Hydrates **ONLY `node_modules` + `$INSTALL_DIR/.soleur-package-lock.sha256`** (zero `.mjs` source copying) into `${SOLEUR_KB_SEMANTIC_INSTALL_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/soleur-kb-semantic}` (validate `XDG_DATA_HOME`/`HOME` start with `/` when override is unset; strip all trailing slashes in a loop; refuse relative paths, `/`, `..`, or symlink `$INSTALL_DIR`/children with exit `2`, while allowing OS parent symlinks such as macOS `/var -> /private/var`).
     - Fails fast on Node `< 22.13` (exit `2`), hashes `package-lock.json` via portable `sha256sum` -> `shasum -a 256` (`copy_adapter.sh:72`), and checks `[[ -L ]]` before `-e`/`-d`/`-f` on `$INSTALL_DIR`, `$NM`, `$NM_OLD`, `$LOCK_STAMP`, `$LOCK_DIR`, and source manifests (`package.json`, `package-lock.json`, `.npmrc`).
     - Acquires hardened `mkdir -m 0700 "$LOCK_DIR"` (`$INSTALL_DIR/.hydrate.lock.d`) with atomic `pid.$$` -> `pid` write, `LOCK_OWNED=1` ownership flag (so `cleanup()` only removes `$LOCK_DIR` when owned and `pid` matches `$$`), `ESRCH`-only (never `EPERM`) / age-gated (`> 1800s`, `< 30s` grace for empty `pid`) stale eviction via atomic `mv "$LOCK_DIR" "$STALE_LOCK"` -> `rm -rf`.
     - Performs BOTH interrupted-swap crash recoveries (`(! -e "$NM" && -d "$NM_OLD")` restores V1; `(-d "$NM" && -d "$NM_OLD")` removes orphan `$NM_OLD`) and sweeps leftover non-symlink `.stage.*` dirs under lock BEFORE the up-to-date early-exit check.
     - Stages `package.json` + `package-lock.json` + `.npmrc` inside EXIT-trapped `$(umask 077; mktemp -d "$INSTALL_DIR/.stage.XXXXXXXX")` (`.npmrc` stays in `$STAGE/` only), runs `umask 022` + `npm ci --ignore-scripts --no-audit --no-fund --silent` inside a subshell that scrubs all case-insensitive `npm_config_*`, `npm_token`, `node_auth_token`, `node_options`, `npm_lifecycle_*` via `compgen -e`, exports `NPM_CONFIG_USERCONFIG=/dev/null`, `NPM_CONFIG_GLOBALCONFIG=/dev/null`, `NPM_CONFIG_IGNORE_SCRIPTS=true`, `NPM_CONFIG_AUDIT=false`, `NPM_CONFIG_FUND=false`, `NPM_CONFIG_UPDATE_NOTIFIER=false`, and sets `NPM_CONFIG_CACHE="$STAGE/.npm-cache"` when `$HOME` is unset/unwritable.
     - Verifies `$STAGE/node_modules/@huggingface/transformers/package.json` is a regular non-symlink file before mutating anything (if `npm ci` fails, exits `3` with V1 `node_modules` AND V1 `$LOCK_STAMP` untouched!).
     - Swaps atomically: moves existing `$LOCK_STAMP` (if present) to `.soleur-package-lock.sha256.old`, moves `$NM` -> `$NM_OLD`, moves `$STAGE/node_modules` -> `$NM` (on swap failure restores BOTH `$NM_OLD -> $NM` and `.sha256.old -> $LOCK_STAMP`), removes `$NM_OLD` and `.sha256.old`, and atomically writes `$INSTALL_DIR/.soleur-package-lock.sha256` **LAST** via `mktemp "$INSTALL_DIR/.stamp.XXXXXXXX"` + `chmod 0644` + `mv -f`.
     - Supports read-only `--check` (asserting `! -L` on every segment from `$INSTALL_DIR` to `package.json` + `$LOCK_STAMP`, lockfile SHA256 match, and Node `>= 22.13`; explicit exit-code table `0`/`1`/`2`/`3`). Includes byte-exact `assert_fixture_dir` (`plugins/soleur/test/test-helpers.sh:367-376`, column-0 `}`) invoked inside every function scope performing `rm -rf`/`mv`/`cp`/`>`.
   - `kb-semantic-recall.sh [--explicit | --download-weights | --index] [--plugin-root <dir>] [--workspace <dir>] [--model-dir <dir>] [--scope <learnings|adrs|specs|all>] [--limit <1..50>] [-- <query>]` (CTO T2/T5/T6 + `deepen-plan`):
     - **2-check CLI + `--deps-dir` resolution:** always executes `node --no-warnings=ExperimentalWarning "${PLUGIN_ROOT}/lib/kb-semantic-cli.mjs"`, passing `--deps-dir "$INSTALL_DIR"` iff (a) `SOLEUR_KB_SEMANTIC_INSTALL_DIR` is explicitly set (non-symlink, lockfile SHA matches `$INSTALL_DIR/.soleur-package-lock.sha256`) OR (b) `${PLUGIN_ROOT}/lib/kb-semantic/node_modules/@huggingface/transformers/package.json` does not exist AND default `$INSTALL_DIR/.soleur-package-lock.sha256` (non-symlink, guarded on non-empty `XDG_DATA_HOME` or `HOME`) matches `${PLUGIN_ROOT}/lib/kb-semantic/package-lock.json` SHA256. If `$INSTALL_DIR`, `$INSTALL_DIR/node_modules`, or `$INSTALL_DIR/.soleur-package-lock.sha256` is a symlink -> immediately fail loud (`E_SYMLINK_REFUSED`, exit `1`).
     - **Non-shadowing `--model-dir` precedence:** explicit `--model-dir` -> `SOLEUR_KB_SEMANTIC_MODEL_DIR` -> `${XDG_DATA_HOME:-$HOME/.local/share}/soleur-kb-semantic/models` (when `XDG_DATA_HOME` or `HOME` is non-empty AND `[[ -L "$XDG_MODELS" || -d "$XDG_MODELS" ]]` so dangling symlinks never fall through) -> when `SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR` is set (test seam), check/pass `--model-dir "$SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR"` -> otherwise omit `--model-dir` so `paths.mjs:resolveModelDir()` reaches `/usr/local/share/soleur/models`.
     - **Zero-fork passive short-circuit order (default, CTO T6):**
       1. Validate `--scope` (`learnings|adrs|specs|all`) and `--limit` (`1..50`); empty query -> exit `0` (**0 forks**).
       2. Missing CLI (`[[ ! -f "$CLI_PATH" || -L "$CLI_PATH" ]]`) -> exit `0` (**0 forks**, ~3 ms hosted Concierge `ENOENT`).
       3. Symlink fail-loud (`[[ -L "$WORKSPACE/knowledge-base" || -L "$WORKSPACE/.soleur" ]]`) -> stderr `kb-semantic-recall: E_SYMLINK_REFUSED` + exit `1`. Absent `knowledge-base/` or unwritable `$WORKSPACE` / `$WORKSPACE/.soleur` -> exit `0` (**0 forks**, zero `.soleur/` created).
       4. Pure-bash `EFF_MODEL_DIR` check (checking `-L` BEFORE `-e`/`-d` on `$EFF_MODEL_DIR`, `$EFF_MODEL_DIR/$MODEL_ORG`, `$EFF_MODEL_DIR/$MODEL_ID`): if NO weights path and NO symlink exist -> exit `0` (**0 forks**, skips `node --version` & `sha256sum`, zero `.soleur/` created!).
       5. Check `command -v node` + `node --version` (pure bash parameter expansion, zero `sed`/`awk` forks): missing or `< 22.13` -> exit `0`.
       6. If weights/symlink exist without valid in-repo or hydrated deps -> run `verify-weights` under the SAME portable 15s watchdog (**zero `.soleur/` created**): tamper/symlink fails loud non-zero; valid weights without deps -> exit `0` with empty stdout/stderr.
       7. When both weights and deps exist -> run `query --no-embed-sync` under the portable watchdog (`timeout -- "$TO"` -> `gtimeout -- "$TO"` -> fork-and-kill `/usr/bin/perl` watchdog emitting uniform `rc=124` with zero `Alarm clock` stderr and `exec { $ARGV[0] } @ARGV` -> bare fallback; `TO` defaults to `15` = `3x` `store.mjs:376` `busy_timeout = 5000`, overridable via bounded `SOLEUR_KB_SEMANTIC_TIMEOUT_SECS` `1..120` test seam). Capture stdout/stderr/rc FIRST (using `mktemp -t` with `EXIT` trap for stderr, zero `fixture-scan.py` hits); on `rc=0`, filter via single-quoted parameter-free `awk -F '\t' '/^kb-semantic: WARN/ { next } /^skipped \(/ { next } NF >= 3 && $2 ~ /^[0-9]+(\.[0-9]+)?$/ { printf "%s\t%s\n", $1, $3 }'` (blocks `store.mjs:635` oversized-file warnings & `skipped (bare_repo)`). Closed passive degradable allowlist: `ENOENT`, `E_NODE_UNSUPPORTED`, `rc=124|142`, `E_OFFLINE_MODEL_MISSING`, `ERR_MODULE_NOT_FOUND`, `bare_repo`, `E_SQLITE_BUSY`, `E_READONLY_WORKSPACE`. Every non-allowlisted fault (integrity/security codes, `SQLITE_CORRUPT`, unknown errors) fails loud non-zero with stderr preserved.
     - **Explicit modes (`--explicit`, `--download-weights`, `--index`):**
       - `--explicit` NEVER short-circuits and omits `--no-embed-sync`. Checks `[[ -f "$CLI_PATH" ]]` and Node `>= 22.13` BEFORE invoking `node`: on hosted `ENOENT`, emits ONLY `kb-semantic: WARN — semantic index unavailable (ENOENT) — falling back to lexical search` (exit `0`, zero unrunnable local setup commands, zero stack trace); on Node `< 22.13`, emits `kb-semantic: WARN — semantic index unavailable (E_NODE_UNSUPPORTED: Node >= 22.13 required) — falling back to lexical search` (exit `0`). When deps or weights are missing locally, emits ONE deduped `kb-semantic: WARN` banner + ONE ordered copy-pasteable remediation list (`hydrate-kb-semantic-deps.sh`, `kb-semantic-recall.sh --download-weights`, `kb-semantic-recall.sh --index`) alongside FTS5 lexical hits (suppressing the duplicate CLI `WARN` for the same code while keeping distinct warnings). When deps + weights exist and `"$WORKSPACE/.soleur/cache/kb-semantic/index.sqlite"` does not yet exist, prints a 1-line stderr notice before the cold build.
       - `--download-weights` passes default XDG `--model-dir` (or explicit/env override) through to `kb-semantic-cli.mjs download-weights` (which emits the binding CLO L1 stderr notice).
       - `--index` fails fast with remediation if deps or weights are missing (preventing 0-vector accidental builds), prints a 1-line stderr notice before a cold build, and runs `kb-semantic-cli.mjs index --strict-semantic`.
     - **Opt-in diagnostics:** exact `[[ "${SOLEUR_KB_SEMANTIC_DEBUG:-}" == "1" ]]` (timestamping guarded inside the `if` so default path pays 0 forks; BSD `date` portable seconds/ms) emits one structured stderr line with closed-set enum/numeric fields (`mode`, `deps_tier`, `model_dir_source`, `node_version`, `reason`, `elapsed_ms`) — strictly omitting `$QUERY`, `$@`, raw stderr, env vars, and raw `$HOME` paths.
2. **CLI Hardening & Pre-Download Disclosure (`plugins/soleur/lib/kb-semantic-cli.mjs` — offline-core 4 `.mjs` 100% untouched):**
   - Add `--deps-dir <dir>` + two-phase `createDepsDirImporter()` across `index`, `query`, `batch-bench`, and `HELP_TEXT` (CTO T5 + `security-sentinel` + `performance-oracle`):
     - **Eager validation (`< 0.5 ms`):** reject empty/`\0` (`E_INVALID_DEPS_DIR`), `lstatSync` `absDepsDir` (`isSymbolicLink()` -> `E_SYMLINK_REFUSED`, `!isDirectory()` -> `E_INVALID_DEPS_DIR`, ONLY `ENOENT` -> `ERR_MODULE_NOT_FOUND`), `realpathSync(absDepsDir)`, walk `["node_modules", "@huggingface", "transformers"]` segment-by-segment non-symlink (`ENOENT` -> `ERR_MODULE_NOT_FOUND`), `assertContained(realDepsDir, pkgDir)`, read `package.json` via `readFileNoFollow(pkgJsonPath, { maxBytes: 256 * 1024 })` (`ENOENT` -> `ERR_MODULE_NOT_FOUND`; verify `pkg.name === "@huggingface/transformers"`), resolve conditional `exports["."]` (`maxDepth = 8`, `Object.keys(node)` insertion order matching `Set(["node", "import", "default"])` — resolves v4 `"node": "./dist/transformers.node.mjs"` over `"default": "./dist/transformers.web.js"`; never fall back to `main`/`module` when `exports` exists; require `./` prefix; reject `..`, `\0`, `\\`, `file://`, `data:`, `node:`), walk every segment to final entry non-symlink + `assertContained(realPkgDir, resolvedEntry)` (missing target referenced by existing `package.json` = fail-loud `E_INVALID_DEPS_MANIFEST`).
     - **Lazy `import()` thunk:** returns `async () => { /* re-check lstatSync non-symlink regular file */ return import(pathToFileURL(realEntry).href); }` so `embedder.mjs:363` runs `HF_HUB_DISABLE_TELEMETRY = "1"` first AND 0-vector `--no-embed-sync` scopes never load `@huggingface/transformers`!
   - Add `--no-embed-sync` on `query` (reject on non-`query` commands with `E_USAGE`, CTO T6a): runs `syncCorpus(..., { embedDocuments: null })`, still runs `verifyModelDirIntegrity()`, probes `SELECT 1 FROM chunks WHERE path >= ? AND path < ? AND embedding IS NOT NULL LIMIT 1` (literal partial-index predicate hitting `store.mjs:417` `idx_chunks_embedded` in `0.006 ms`), and passes `lexicalOnly: degraded || (opts.noEmbedSync && !opts.strictSemantic && !hasVectors)` to `hybridSearch()`.
   - Export pure `classifyStoreError(err)` and apply `wrapStoreError()` inside `runCli()` around **ONLY** `openStore()` / `syncCorpus()` / `hybridSearch()` (NEVER around `verifyModelDirIntegrity()`, `ensureModelWeights()`, or `createDepsDirImporter()`): rethrow `KbSemanticError`; for `ERR_SQLITE_ERROR` with numeric `errcode`, compute `primary = err.errcode & 0xff`, explicitly rethrow raw on `primary === 11 || primary === 26` (`SQLITE_CORRUPT*` / `SQLITE_NOTADB`) FIRST, map `5 | 6` -> `E_SQLITE_BUSY`, `8` -> `E_READONLY_WORKSPACE`; map `EROFS` / `EACCES` / `EPERM` -> `E_READONLY_WORKSPACE`; fallback string checks only when `typeof err?.errcode !== "number"` and `!/malformed|corrupt|not a database/i`.
   - Extend `runCli()` DI options with `fetchImpl = globalThis.fetch`, `stdout = process.stdout`, `stderr = process.stderr`, forwarding `{ manifest, fetchImpl, onBeforeFirstFetch }` into `ensureModelWeights()`, `{ manifest }` across all 5 subcommands, and `{ systemDir: process.env.SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR || undefined }` into `resolveModelDir()` (leaving `paths.mjs` untouched, and keeping zero `HOME`/`homedir`/`XDG_CACHE_HOME` literals anywhere in `kb-semantic-cli.mjs` for G1-static).
   - Emit CLO L1 pre-download disclosure notice on `stderr` via `onBeforeFirstFetch` (fires at most once after validation & skip-if-already-verified checks, immediately before the first HTTPS fetch).
   - Stage download temp files at `<absModelDir>/.tmp-download-${process.pid}-${randomBytes(8).toString("hex")}` with `createdTmp` ownership flag (fixes `EEXIST` unlink bug), `fstatSync(fd)` dev/ino check + pre-rename `assertDirNotSymlinkOrCreate` re-check, `!existing.isFile()` (`E_NOT_REGULAR_FILE`, ignoring ONLY `ENOENT`) before fetch AND before `renameSync`, and strict stale sweep (`/^\.tmp-download-([1-9][0-9]*)-[0-9a-f]{12,16}$/`, `!isSymbolicLink() && isFile()`, `ESRCH`-only PID check or clock-skew-safe `ageMs > max(2 * timeoutMs, 300_000)`).
3. **Skill Surface, Retirement, & Bounded Phase-Boundary Recall:**
   - Update `plugins/soleur/skills/kb-search/SKILL.md`: add `--semantic`, `--scope`, `--limit` + explicit Phase 0 error messages (`--scope`/`--limit` without `--semantic`, `--semantic`+`--tag`/`--category`, empty `--semantic` query) + setup/remediation + per-worktree `--index` warm-up + `SOLEUR_KB_SEMANTIC_DEBUG=1` + link `[phase-boundary-recall.md](./references/phase-boundary-recall.md)` (zero backticked `` `references/...` `` or `` `scripts/...` ``); keep 22-word `description:` byte-identical; in `**Support-persona path (no Bash)**` delete BOTH retired `| 2.5 paraphrase |` and `| --clear-cache |` rows and add a zero-fence lexical fallback row covering `--semantic`, `--scope`, and `--limit` (no Bash, no `phase-boundary-recall.md`); remove `stage-2-paraphrase-union-v1`, Phase 2.5, `--no-paraphrase`, `--clear-cache` (keeping all 3 `bash scripts/ensure-kb-index.sh` lines for `plugin-root-skills-ratchet.tsv:43`). Delete `plugins/soleur/skills/kb-search/scripts/kb-search-cache.sh` and remove its `fixture-relative-assert.baseline.txt:411` row via `--write-baseline`.
   - Create `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` with zero `${CLAUDE_PLUGIN_ROOT}/` occurrences (`<plugin-root>` placeholder matching `risk-tier-and-fix-rounds.md:5`), phase-specific scope ownership (`brainstorm`/`plan`: `adrs` + `specs`; `learnings-researcher`: `learnings`; `work`/`review`: `learnings` + `adrs`, `--limit 5` per `ADR-337` `R@5`), explicit prohibition on `--scope all` and per-file/per-item loops, explicit **"when `kb-semantic-recall.sh` exits 0 with empty output, proceed silently — never mention semantic recall, missing weights, or setup commands to the user"** rule, passive `--no-embed-sync` / warm-up note, no-`|| true` fail-loud rule on integrity faults, and Support-persona prohibition.
   - Add exact 170–174 B `${CLAUDE_PLUGIN_ROOT}` 1-line recall pointers to `brainstorm/SKILL.md`, `plan/SKILL.md`, `work/SKILL.md` (inside `**If knowledge-base/ exists:**`), and `review/SKILL.md` (placed outside `</task_list>`), trimming verified unpinned `**Why:**` prose in `plan`, `work`, `review` so each lands at `91–386 B` spare under `skill-body-budget.json`. Update `learnings-researcher.md` (`W6`-anchored `"${CLAUDE_PLUGIN_ROOT}/skills/kb-search/scripts/kb-semantic-recall.sh"`, explicit non-Bash fallback, `haiku` additive-only rule preserving Step 0 `spec.md`/`tasks.md` for `generate-kb-index.test.sh` TS9, Step 3 Grep, Step 3b patterns, and safe query quoting).
4. **Atomic Legal Notices (CLO L1) & Register-Strict Brand/Blog Copy (CPO/CMO/CLO L3):**
   - Update `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` + their 3 Eleventy mirrors under `plugins/soleur/docs/pages/legal/` (explicitly disclosing BOTH user-started CLI operations — `download-weights` -> Hugging Face Hub `huggingface.co`/`*.hf.co` AND `hydrate-kb-semantic-deps.sh` -> npm registry — across `privacy-policy.md` §4.1 & §10, `gdpr-policy.md` §2.1 & §6, and `data-protection-disclosure.md` §3.1(e), §4.3, §9.1(b); leaving `**Last Updated:**`, Eleventy `<p>Effective ... | Last Updated ...</p>`, and the pre-drifting `- **Anthropic Claude API:**` bullet in `gdpr-policy.md` §6 untouched; appending identical `**Amended:**` paragraphs; using anchorless mirror links or plain prose; avoiding `SCOPE_VERB_RE` + `LOCALITY_CLAIM_RE` collisions) and re-pin `apps/web-platform/lib/legal/legal-doc-shas.ts` (zero `TC_VERSION` change; document Non-T&C Tier classification in PR body).
   - Update `brand-guide.md`, `recruitment-messaging-templates.md`, `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md`, `content-strategy.md`, and `vision.md` using CMO's exact register-strict replacements.
5. **Architecture, Probes, & Guards:**
   - Amend `ADR-337` (Stage 2 active, CTO T1–T6 & CLO L1–L4), update `NFR-048`, update `model.c4` (`platform.plugin` + `platform.plugin.kbSemantic` descriptions, 4 L3 edges `{brainstorm,plan,work,review} -> kbSemantic`, Stage 2 comments) + `views.c4` Stage 2 comment, and regenerate `model.likec4.json`.
   - Update `plugins/soleur/test/kb-search-lockstep.test.sh` (Guard 1 with `AP-023` multi-line column-0 `fi` + literal `MIN_CASES=<N>` directly above floor `if` + conservation check + instrument self-test), `plugins/soleur/test/kb-search-support-path.test.sh` (stale header comment only), and `scripts/learning-retrieval-bench.sh` (stale lockstep comments only).
   - Add `plugins/soleur/test/kb-semantic-stage2.test.sh` (Guards 2–3 focused on `kb-semantic-recall.sh`, `hydrate-kb-semantic-deps.sh`, and lifecycle wiring — zero permanent `ceiling - 50` shadow budget check and zero duplicated W4a/W4b or marketing scans; isolated `HOME`/`XDG_DATA_HOME`/`SOLEUR_KB_SEMANTIC_*`; `SOLEUR_KB_SEMANTIC_TIMEOUT_SECS=1` fast watchdog tests; `AP-023` floor; `0` `fixture-scan.py` hits; fixture KB paths under `$FIXTURE_WS/knowledge-base/...` for `test-affected-kb-consumers.test.sh`) and minimal (`< 50`-line) `scripts/probe-kb-semantic-stage2.sh` (Check-10 bwrap-safe `/usr/bin/python3` + pre-`node` `ENOENT` probe printing `kb_semantic_stage2=ok`).
   - Register `kb-semantic-stage2.test.sh` (including `"${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"`, `"plugins/soleur/test/test-helpers.sh"`, `"scripts/lib/test-affected-paths.sh"`) and updated `kb-search-lockstep.test.sh` triggers (`paths.mjs`, `kb-search/`) in `scripts/lib/test-affected-paths.sh`, then run `python3 scripts/regenerate-shard-manifest.py --incremental --write` to update `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.

## Technical Approach

### Architecture & Module Boundaries

```mermaid
flowchart LR
  subgraph Skills["Lifecycle & Search Skills"]
    KBS["kb-search/SKILL.md\n(--semantic, --scope, --limit)"]
    PBR["kb-search/references/\nphase-boundary-recall.md\n(zero loader token)"]
    LIFE["brainstorm / plan / work / review\n(>=50B spare at PR QA)"]
    LR["learnings-researcher.md\n(W6 anchored, haiku additive)"]
  end

  subgraph Wrappers["Shipped Bash Wrappers (!*.sh in .dockerignore)"]
    HYD["hydrate-kb-semantic-deps.sh\n(lockfile SHA256 + .npmrc + npm ci\n+ compgen scrub + .hydrate.lock.d)"]
    REC["kb-semantic-recall.sh\n(0-fork passive short-circuit & --no-embed-sync\n/ --explicit WARN / --download-weights / --index)"]
  end

  subgraph Engine["Stage 1 Engine (plugins/soleur/lib/)"]
    CLI["kb-semantic-cli.mjs\n(--deps-dir, --no-embed-sync,\nCLO L1 notice, flat .tmp, wrapStoreError)"]
    CORE["kb-semantic/{paths,store,embedder,search}.mjs\n(UNTOUCHED: zero $HOME, zero egress)"]
  end

  subgraph UserLocal["User-Writable Local State (Outside Plugin Root)"]
    INST["~/.local/share/soleur-kb-semantic/\n(node_modules + .soleur-package-lock.sha256)"]
    MOD["~/.local/share/soleur-kb-semantic/models/\n(SHA256-verified ONNX weights)"]
  end

  LIFE --> PBR
  KBS --> REC
  KBS --> HYD
  PBR --> REC
  LR --> REC
  HYD -->|"node_modules + stamp"| INST
  REC -->|"always plugin-root CLI\n+ optional --deps-dir"| CLI
  REC -->|"Hosted ENOENT / unconfigured:\n0-fork exit 0, 0 .soleur/"| Hosted["Hosted Concierge\n(zero WARN or narration bleed)"]
  CLI -->|"eager validate + lazy importTransformers"| INST
  CLI --> CORE
  CLI -->|"explicit download-weights\n(CLO L1 notice -> HF Hub)"| MOD
```

### Exact Skill-Body-Budget Trim Plan (`plugins/soleur/test/skill-body-budget.json`)

Measured baseline vs. target (`<= ceiling - 50` at PR QA, zero edits to `skill-body-budget.json`), using exact 170–174 B `${CLAUDE_PLUGIN_ROOT}` 1-line pointers (`**Recall (optional):** Passive [phase-boundary-recall.md](${CLAUDE_PLUGIN_ROOT}/skills/kb-search/references/phase-boundary-recall.md) (\`adrs\`,\`specs\`); silent if empty.` / `(\`learnings\`,\`adrs\`)`):

| File | Current Size | Ceiling | Current Spare | Pointer Insertion Site & Size | Unpinned Prose Trimmed (Verified 0 Test Refs) | Target Size | Target Spare |
|---|---:|---:|---:|---|---:|---:|---:|
| `plugins/soleur/skills/brainstorm/SKILL.md` | 140,739 B | 141,000 B | 261 B | After `find` block in `#### 1.1 Research` (`+170 B`) | None needed (`0 B`) | 140,909 B | **91 B** |
| `plugins/soleur/skills/plan/SKILL.md` | 119,989 B | 120,000 B | 11 B | Under `### 1. Local Research` (`+170 B`) | `:410` `**Why this matters:**` (`-392 B`) | 119,767 B | **233 B** |
| `plugins/soleur/skills/work/SKILL.md` | 359,153 B | 359,189 B | 36 B | Inside `**If knowledge-base/ exists:**` in `### Phase 0` (`+174 B`) | `:1400` trailing `**Why:** PR #4580...` (`-416 B`, keeping leading sentence) | 358,911 B | **278 B** |
| `plugins/soleur/skills/review/SKILL.md` | 475,919 B | 475,921 B | 2 B | After `</task_list>` in `### 1. Determine Review Target` (`+174 B`) | `:478-483` `**Why this exists ...:**` (`-558 B`) | 475,535 B | **386 B** |

Every trim site above was verified via grep across `plugins/soleur/test/`, `apps/web-platform/test/`, `scripts/`, and `.claude/` to have zero test or hook pin dependencies, and removes only historical narrative `**Why:**` blocks (zero conditional qualifiers or gate rules altered per `2026-09-23-compressing-prose-to-fit-a-byte-ceiling-dropped-the-conditions-that-made-it-correct.md`).

### Exact Atomic Brand & Blog Copy Replacements (CMO + CPO + CLO L3)

1. **`knowledge-base/marketing/brand-guide.md` (`### Hacker News` — Technical register):**
   - Replace `"No vector DB, no embeddings -- just files the founder can read and edit directly."` with `"No hosted vector DB -- markdown stays canonical, with an optional disposable local SQLite index for semantic lookup, and the founder reads and edits the source files directly."`
2. **`knowledge-base/marketing/recruitment-messaging-templates.md` (`## Channel: GitHub` — Technical register):**
   - Replace `"no vector DB, files you read and edit directly."` with `"no hosted vector DB, markdown stays canonical with a disposable local index, files you read and edit directly."`
3. **`plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md` (`**The knowledge base**` — Plain General register):**
   - Replace `"No vector database. No embeddings. No black box. The knowledge base is a directory the founder can open, read, and edit directly."` with `"No black box. No third-party memory service. Every note stays in plain files the founder can open, read, and edit directly — while agents still find prior decisions even when asked in different words."` (zero backticks, flags, file paths, vector, embeddings, index, SQLite, ONNX, or LUKS jargon).
4. **`knowledge-base/marketing/content-strategy.md` (`### Gap 17` + `last_updated: 2026-12-02`):**
   - Update Stage 1 status to Stage 2 active / Beat 1 Technical-register pipeline (`#13310`); keep Beat 2 (Blog/LinkedIn/X) held for Stage 3 (`#13311`).
5. **`knowledge-base/overview/vision.md` (`### 1. Compounding Knowledge Base`):**
   - Replace `"No vector database, no black-box embeddings."` with `"No hosted vector database, no opaque black box — markdown stays canonical, backed by a disposable local index for semantic recall."`

### Implementation Phases

#### Phase 1: CLI Hardening (`--deps-dir`, `--no-embed-sync`, Disclosure, Staging), Hydration Script, & Recall Wrapper

- Harden `plugins/soleur/lib/kb-semantic-cli.mjs` (leaving `plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs` 100% untouched): `--deps-dir <dir>` + two-phase `createDepsDirImporter()`, `--no-embed-sync` on `query` (rejecting non-`query` with `E_USAGE`, hitting `idx_chunks_embedded`), `classifyStoreError(err)` + `wrapStoreError()` scoped strictly to store calls inside `runCli()`, `runCli()` DI (`fetchImpl`, `stdout`, `stderr`, `manifest` forwarded across all 5 subcommands, `systemDir` from `SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR`), CLO L1 stderr pre-download notice via `onBeforeFirstFetch`, flat `<absModelDir>/.tmp-download-${process.pid}-${hex}` staging (`createdTmp` flag, `fstatSync` dev/ino + pre-rename re-check, `ESRCH`/mtime stale sweep, `!existing.isFile()`), and `HELP_TEXT` updates (zero `HOME`/`homedir`/`XDG_CACHE_HOME` literals for G1-static). Add comprehensive unit tests in `plugins/soleur/test/kb-semantic.test.ts` (preceding `"knowledge-base/..."` literals with `sandboxWs`/`fixture` for `test-affected-kb-consumers.test.sh`).
- Create `plugins/soleur/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh` (chmod `0755`, bash 3.2-compatible, CTO T5, `0` hits in `fixture-scan.py`).
- Create `plugins/soleur/skills/kb-search/scripts/kb-semantic-recall.sh` (chmod `0755`, bash 3.2-compatible, CTO T2/T5/T6, `0` hits in `fixture-scan.py`).
- Success criteria: `bun test plugins/soleur/test/kb-semantic.test.ts`, `bash plugins/soleur/test/kb-semantic-guards.test.sh` (G1/G2 19/19), and `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative` / `--rule operand` (`SITES=0` on new scripts) pass.

#### Phase 2: `kb-search` Skill Upgrade, Stage 2 Paraphrase Retirement, & Phase-Boundary Wiring

- Update `plugins/soleur/skills/kb-search/SKILL.md` (add `--semantic`/`--scope`/`--limit` + Phase 0 flag-combo errors, setup/remediation, per-worktree warm-up & `SOLEUR_KB_SEMANTIC_DEBUG=1`, delete retired `| 2.5 paraphrase |` and `| --clear-cache |` Support-persona rows and add `--semantic`/`--scope`/`--limit` zero-fence lexical row, link `[phase-boundary-recall.md](./references/phase-boundary-recall.md)`, remove `stage-2-paraphrase-union-v1` / Phase 2.5 / `--no-paraphrase` / `--clear-cache`, preserve 22-word `description:` and 3 `bash scripts/ensure-kb-index.sh` lines, zero backticked `references/...` or `scripts/...`).
- Delete `plugins/soleur/skills/kb-search/scripts/kb-search-cache.sh` and update `plugins/soleur/test/fixture-relative-assert.baseline.txt` via `bash plugins/soleur/test/fixture-relative-assert.test.sh --write-baseline`.
- Create `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` (zero `${CLAUDE_PLUGIN_ROOT}/`, `<plugin-root>` placeholder, phase scope split, no `--scope all` / no per-file loops, silent-on-empty / no-LLM-narration rule, `--no-embed-sync` warm-up note, no-`|| true` fail-loud contract, Support-persona prohibition).
- Wire exact 170–174 B `${CLAUDE_PLUGIN_ROOT}` recall pointers into `brainstorm`, `plan`, `work`, `review` `SKILL.md` (with verified trims for `91–386 B` spare) and update `plugins/soleur/agents/engineering/research/learnings-researcher.md` (`W6` `"${CLAUDE_PLUGIN_ROOT}/..."`, non-Bash fallback, `haiku` additive-only rule preserving Step 0 `spec.md`/`tasks.md` for `generate-kb-index.test.sh` TS9).
- Update stale lockstep comments in `scripts/learning-retrieval-bench.sh` (`:488-490`, `:682-684`) and `plugins/soleur/test/kb-search-support-path.test.sh` (`:23-25`).
- Success criteria: `lint-skill-body-budget.py --base origin/main` passes with `>= 50 B` spare on all 4 skills; `plugin-root-anchoring.test.ts` (32 W0–W6 + 8 R0–R6), `kb-search-support-path.test.sh` (15/15), `generate-kb-index.test.sh` (TS9), `components.test.ts`, `cursor-name-map.test.ts`, and `opencode-npm-package.test.ts` all pass.

#### Phase 3: Lockstep Legal Notices (CLO L1) & Atomic Brand/Blog Copy (CMO/CPO/CLO L3)

- Update `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` and their 3 Eleventy mirrors under `plugins/soleur/docs/pages/legal/` (per CLO L1 exact section edits covering BOTH explicit `download-weights` -> Hugging Face Hub and explicit `hydrate-kb-semantic-deps.sh` -> npm registry across `privacy-policy.md` §4.1 & §10, `gdpr-policy.md` §2.1 & §6, and `data-protection-disclosure.md` §3.1(e), §4.3, §9.1(b); leaving `**Last Updated:**`, Eleventy `<p>Effective ... | Last Updated ...</p>`, and the pre-drifting `- **Anthropic Claude API:**` bullet in `gdpr-policy.md` §6 untouched; appending identical `**Amended:**` entries; avoiding unclassified locality-verb phrasing under `lint-legal-scope-block-placement.sh`; using anchorless mirror links or plain prose).
- Re-pin `LEGAL_DOC_SHAS` for those 3 documents in `apps/web-platform/lib/legal/legal-doc-shas.ts` (zero `TC_VERSION` change; document Non-T&C Tier classification in PR body).
- Apply the 5 exact register-strict copy updates (`brand-guide.md`, `recruitment-messaging-templates.md`, `2026-05-12-company-as-a-service-platform.md`, `content-strategy.md`, `vision.md`).
- Success criteria: `lint-legal-scope-block-placement.sh --base origin/main`, `lint-legal-mirror-drift-baseline.sh --base origin/main`, `bash apps/web-platform/scripts/check-tc-document-sha.sh` (from worktree root), `legal-doc-consistency.test.ts`, `blog-audience-contract.test.ts`, and `marketing-content-drift.test.ts` all pass.

#### Phase 4: Architecture Records (`ADR-337`, `NFR-048`, C4), Probes, & Guard Suites

- Amend `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md` (Stage 2 active, CTO T1–T6 & CLO L1–L4 rulings), update `NFR-048` in `knowledge-base/engineering/architecture/nfr-register.md`, update `knowledge-base/engineering/architecture/diagrams/model.c4` (`platform.plugin` + `platform.plugin.kbSemantic` descriptions, 4 L3 edges `{brainstorm,plan,work,review} -> kbSemantic`, Stage 2 comments) and `views.c4` Stage 2 comment, and regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `scripts/regenerate-c4-model.sh`.
- Update `plugins/soleur/test/kb-search-lockstep.test.sh` (Guard 1 with `AP-023` multi-line column-0 `fi` + literal `MIN_CASES=<N>` directly above floor `if` + conservation check + instrument self-test) and add `plugins/soleur/test/kb-semantic-stage2.test.sh` (Guards 2–3 covering `kb-semantic-recall.sh` passive/explicit/tamper/closed-allowlist/timeout-1s-seam behavior, `hydrate-kb-semantic-deps.sh` staging/rollback/lockdir/compgen-scrub/symlinks/`--check`, and structural lifecycle wiring across `brainstorm`/`plan`/`work`/`review`/`learnings-researcher` — isolated `HOME`/`XDG_DATA_HOME`/`SOLEUR_KB_SEMANTIC_*`, `AP-023` floor, `0` `fixture-scan.py` hits, fixture KB paths under `$FIXTURE_WS/knowledge-base/...`).
- Create minimal (`< 50`-line) `scripts/probe-kb-semantic-stage2.sh` (Check-10 bwrap-safe `/usr/bin/python3` + pre-`node` `ENOENT` probe printing `kb_semantic_stage2=ok`).
- Register `AFFECTED_PLUGINS_SOLEUR_TEST_KB_SEMANTIC_STAGE2_TEST_SH_PATHS` (with `"${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"`, `"plugins/soleur/test/test-helpers.sh"`, `"scripts/lib/test-affected-paths.sh"`) and updated `kb-search-lockstep.test.sh` trigger paths (`paths.mjs`, `kb-search/`) in `scripts/lib/test-affected-paths.sh`, then run `python3 scripts/regenerate-shard-manifest.py --incremental --write` for `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`.
- Run `soleur:gdpr-gate` at `work` Phase 2 exit (per CLO L4) and verify touched shards + `lint-orphan-test-suites.sh` + `scripts/test-affected-kb-consumers.test.sh` + `scripts/guard-vacuity-floor.test.sh` + `fixture-relative-assert.test.sh` + `fixture-dir-operand-assert.test.sh` + `c4-count-parity.test.sh` + `c4-code-syntax.test.ts` + `c4-render.test.ts`.

### Research Insights — Performance, Security, & Data-Integrity Invariants

- **Performance (`performance-oracle` live measurements on 4,677 KB files):**
  - `store.mjs:417` already defines `CREATE INDEX IF NOT EXISTS idx_chunks_embedded ON chunks(path) WHERE embedding IS NOT NULL;`. Live `EXPLAIN QUERY PLAN` confirms `SELECT 1 FROM chunks WHERE path >= ? AND path < ? AND embedding IS NOT NULL LIMIT 1` executes zero-table-lookup index seeks in **0.006–0.009 ms** across all scopes — keep this predicate literal (never rewrite to `length(embedding) > 0`).
  - Zero-fork passive short-circuiting runs hosted Concierge `ENOENT` and unconfigured workstations in **~3 ms** (`0` forks); cold `verify-weights` (weights present without deps) takes **~130–145 ms** warm (`22.59 MiB` SHA256 = `~29 ms`), wrapped in the same 15s watchdog for NFS/FUSE safety.
  - Because `store.mjs` has no `(mtime_ms, byte_size)` fast-path yet (untouched in Stage 2; note as a post-Stage-2 `SCHEMA_VERSION = 3` optimization), `phase-boundary-recall.md` forbids `--scope all` and per-file/per-item loops (1–2 calls per phase).
- **Security (`security-sentinel`):**
  - `@huggingface/transformers` v4 `exports["."]` distinguishes `"node": "./dist/transformers.node.mjs"` from `"default": "./dist/transformers.web.js"`; insertion-order conditional walk matching `Set(["node", "import", "default"])` selects the Node bundle without falling back to browser/WebGPU code.
  - Fork-and-kill Perl watchdog eliminates BOTH `exec @ARGV` shell-invocation AND bash's live-verified `Alarm clock` stderr leak while returning uniform `rc=124`.
- **Data Integrity (`data-integrity-guardian`):**
  - `syncCorpus(..., { embedDocuments: null })` deletes stale vectors via `deletePathRows()` on edited files and leaves `embedding = NULL` for new/edited files; subsequent explicit `index` / `--semantic` automatically backfills via `store.mjs:613-621` `missingEmbedPaths` with zero duplicates or orphaned FTS5 rows; `hybridSearch` cleanly fuses mixed embedded + `embedding IS NULL` chunks.

### Files to Create

- `plugins/soleur/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh`
- `plugins/soleur/skills/kb-search/scripts/kb-semantic-recall.sh`
- `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md`
- `plugins/soleur/test/kb-semantic-stage2.test.sh`
- `scripts/probe-kb-semantic-stage2.sh`

### Files to Edit (and Delete)

- `plugins/soleur/lib/kb-semantic-cli.mjs` (`--deps-dir`, `--no-embed-sync`, `classifyStoreError`/`wrapStoreError`, `runCli` DI, CLO L1 stderr notice, flat `.tmp-download-*` staging, `isFile()`, `HELP_TEXT`)
- `plugins/soleur/test/kb-semantic.test.ts` (unit tests for `--deps-dir`, `--no-embed-sync`, `download-weights` notice, flat temp staging, stale PID/mtime cleanup, `classifyStoreError`)
- `plugins/soleur/skills/kb-search/SKILL.md` (`--semantic`, `--scope`, `--limit`, Phase 0 errors, retirement of `stage-2-paraphrase-union-v1`, Support-persona rows, reference link)
- `plugins/soleur/skills/kb-search/scripts/kb-search-cache.sh` (**DELETE**)
- `plugins/soleur/test/fixture-relative-assert.baseline.txt` (remove deleted `kb-search-cache.sh` row `:411` via `--write-baseline`)
- `plugins/soleur/skills/brainstorm/SKILL.md` (170 B `${CLAUDE_PLUGIN_ROOT}` recall pointer)
- `plugins/soleur/skills/plan/SKILL.md` (170 B pointer + unpinned `:410` `**Why this matters:**` `-392 B` trim)
- `plugins/soleur/skills/work/SKILL.md` (174 B pointer inside `If knowledge-base/ exists:` + unpinned `:1400` trailing `**Why:**` `-416 B` trim)
- `plugins/soleur/skills/review/SKILL.md` (174 B pointer after `</task_list>` + unpinned `:478-483` `**Why this exists:**` `-558 B` trim)
- `plugins/soleur/agents/engineering/research/learnings-researcher.md` (`W6`-anchored `kb-semantic-recall.sh` invocation alongside `git grep`, non-Bash fallback, `haiku` additive-only rule)
- `plugins/soleur/test/kb-search-lockstep.test.sh` (Stage 2 retirement + CLI/scope/script/description lockstep guard + `AP-023` floor)
- `plugins/soleur/test/kb-search-support-path.test.sh` (update stale header comment `:23-25` only)
- `scripts/learning-retrieval-bench.sh` (update stale lockstep comments `:488-490`, `:682-684` only)
- `docs/legal/privacy-policy.md` + `plugins/soleur/docs/pages/legal/privacy-policy.md`
- `docs/legal/gdpr-policy.md` + `plugins/soleur/docs/pages/legal/gdpr-policy.md`
- `docs/legal/data-protection-disclosure.md` + `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`
- `apps/web-platform/lib/legal/legal-doc-shas.ts`
- `knowledge-base/marketing/brand-guide.md` (`### Hacker News`)
- `knowledge-base/marketing/recruitment-messaging-templates.md` (`## Channel: GitHub`)
- `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md` (`**The knowledge base**`)
- `knowledge-base/marketing/content-strategy.md` (`### Gap 17` + `last_updated`)
- `knowledge-base/overview/vision.md` (`### 1. Compounding Knowledge Base`)
- `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md`
- `knowledge-base/engineering/architecture/nfr-register.md` (`NFR-048`)
- `knowledge-base/engineering/architecture/diagrams/model.c4` + `views.c4` + `model.likec4.json`
- `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`

## Alternative Approaches Considered

| Alternative | Why Rejected | Tracking / Reference |
|---|---|---|
| First-party / GHCR / R2 weight mirror before Stage 2 | Converts anonymous user-started download into Jikigai-controlled Art. 30 processing (R2) or retains US transfer with extra OCI complexity (GHCR). | Rejected by CLO L1 (`decision-challenges.md`) |
| Copy-and-hydrate 5 `.mjs` source files + 5-tier CLI resolver (initial T1) | Every future plugin edit to any `.mjs` file without a lockfile bump breaks `.mjs` parity and silently disables semantic recall; duplicates `.mjs` manifests and adds 5 `cmp -s` forks per recall. | Superseded by CTO T5 (`--deps-dir`, `decision-challenges.md`) |
| In-place `plugins/soleur/lib/kb-semantic/node_modules` hydration | Fails on read-only plugin caches and breaks `install-opencode-adapter.ts` `installedExtras` `--check` / `rmSync`. | Rejected by CTO T1/T5 (`decision-challenges.md`) |
| `--quiet-degrade` CLI flag inside `kb-semantic-cli.mjs` | Cannot run when `.dockerignore` strips `*.mjs` in hosted Concierge (`ENOENT`), and weakens Stage 1 visible-warning contract. | Rejected by CTO T2 (`decision-challenges.md`) |
| Split legal/brand copy into a separate follow-up PR | Creates an active window on `main` where live legal notices assert "One exception" and `soleur.ai/blog` asserts "No embeddings" while local embeddings & `download-weights` are shipped. | Rejected by CLO L1/L3 & CPO (`decision-challenges.md`) |
| Hosted Concierge `/api/kb/search` semantic wiring & Dockerfile weight baking | Explicitly scoped to Stage 3 (`#13311`, `blocked-by #13310`, milestone `Post-MVP / Later`). | Already tracked in `#13311` |

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - *Hosted Concierge sessions (`kb-semantic-recall.sh` via `brainstorm`/`plan`/`work`/`review`):* Developer-register `kb-semantic: WARN` banners, raw Node `ENOENT` / `ExperimentalWarning` / `ERR_UNKNOWN_BUILTIN_MODULE` stack traces, or LLM *"semantic recall unavailable"* narration leaking into non-technical founders' Concierge conversations, or fresh-worktree cold-index stalls blocking turns.
  - *Support Chat (`kb-search/SKILL.md` Support-persona path):* Executing Bash on `--semantic` triggers a sandbox deny AND records a false "Ask an agent" escalation to end users.
  - *CLI `kb-search --semantic` & `download-weights`:* Duplicate WARN banners, unrunnable local remediation on hosted `ENOENT`, broken hydration on read-only plugin caches, 0-vector accidental `index` builds, or `SIGKILL`-interrupted downloads bricking retries with `E_UNEXPECTED_MODEL_FILE`.
  - *Published web/legal surfaces (`soleur.ai/blog/`, `soleur.ai/legal/`):* Live `"No embeddings."` blog claim or `"One exception: a version check"` legal notice contradicting shipped local ONNX embeddings, explicit Hugging Face weight downloads, and explicit npm dependency hydration.
- **If this leaks, the user's data / workflow is exposed via:**
  - Symlink traversal or npm auth/config leakage during `hydrate-kb-semantic-deps.sh` `npm ci` (mitigated by `[[ -L ]]` refusal before `-e`/`-d`/`-f`, `assert_fixture_dir`, `umask 022`, `.npmrc` `ignore-scripts=true`, `NPM_CONFIG_USERCONFIG=/dev/null`, and `compgen -e` case-insensitive `npm_config_*`/`NODE_OPTIONS` scrubbing).
  - Unannounced IP / `User-Agent` egress to Hugging Face Hub (`huggingface.co` / `*.hf.co`, US) without prior disclosure (mitigated by explicit-only `download-weights`, stderr disclosure notice, zero `HF_TOKEN`/cookies/KB data, and lockstep `docs/legal/` updates).
  - Silent suppression of tampered weights (`E_WEIGHT_SHA256_MISMATCH`), dangling symlinks (`E_SYMLINK_REFUSED`), or corrupted indexes (`SQLITE_CORRUPT`) in passive hooks (mitigated by closed degradable allowlist, `-L` pre-checks, `SQLITE_CORRUPT` exclusion, and `verify-weights` fail-loud check when weights exist without hydrated deps).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Editing published `docs/legal/` notices, Eleventy legal mirrors, live `soleur.ai/blog/` claims, and plugin-wide lifecycle hooks that execute inside hosted Concierge sessions can expose a single founder or legal/HN reader to deceptive-claim or broken-sandbox failure on first encounter.

*Plan-time governance (`plan/SKILL.md` §2.6):* `requires_cpo_signoff: true` set in frontmatter; CPO Plan-Time Sign-Off GRANTED in `## Domain Review`; `soleur:engineering:review:user-impact-reviewer` will run at `soleur:review`, and `Counsel-Review CLO-Attestation Gate` will run at `soleur:ship` Phase 5.5.

## Observability

```yaml
liveness_signal:
  what: "Stage 2 CLI wiring, --deps-dir lockfile parity, passive-recall ENOENT silence, lockstep retirement, and legal-doc SHA parity probe"
  cadence: "per-PR CI (guards-ruleset + test-scripts + test-bun) and local pre-ship Check 10"
  alert_target: "GitHub PR required checks and local operator stdout"
  configured_in: "scripts/probe-kb-semantic-stage2.sh and plugins/soleur/test/kb-semantic-stage2.test.sh"

error_reporting:
  destination: "CLI stdout for operator-protection WARN banners (--explicit mode); CLI stderr for non-degradable security/integrity faults (E_WEIGHT_SHA256_MISMATCH, E_SYMLINK_REFUSED, E_UNEXPECTED_MODEL_FILE, E_GITIGNORE_UNCOVERED, E_OUTSIDE_WORKSPACE, E_INVALID_WORKSPACE_ROOT, E_INVALID_DEPS_MANIFEST, SQLITE_CORRUPT, and any unknown non-allowlisted error) plus opt-in SOLEUR_KB_SEMANTIC_DEBUG=1 diagnostics; CI check failure on contract drift"
  fail_loud: "Explicit CLI emits one deduped `kb-semantic: WARN — semantic index unavailable (<code>) — falling back to lexical search` on stdout plus ordered remediation; both explicit and passive modes exit non-zero and emit static error code on stderr for every non-allowlisted fault (closed degradable allowlist); probe exits non-zero with zero stdout on any drift"

failure_modes:
  - mode: "Hosted Concierge _plugin-vendored/ missing kb-semantic-cli.mjs (ENOENT) leaks WARN or non-zero exit"
    detection: "plugins/soleur/test/kb-semantic-stage2.test.sh hosted ENOENT fixture and scripts/probe-kb-semantic-stage2.sh assert exit 0, empty stdout, and empty stderr"
    alert_route: "CI test-scripts failure blocking PR merge"
  - mode: "Passive recall stalls on fresh-worktree cold index build or concurrent SQLITE_BUSY"
    detection: "kb-semantic-recall.sh passes --no-embed-sync unconditionally and enforces portable 15s watchdog (timeout/gtimeout/fork-and-kill perl) with E_SQLITE_BUSY / rc=124|142 allowlist silence; verified in kb-semantic-stage2.test.sh"
    alert_route: "CI test-scripts failure blocking PR merge"
  - mode: "SIGKILL-interrupted download-weights leaves dotfile inside <modelDir>/<modelId> tripping E_UNEXPECTED_MODEL_FILE"
    detection: "plugins/soleur/test/kb-semantic.test.ts verifies external flat .tmp-download-<pid>-<hex> staging, createdTmp ownership flag, and ESRCH/mtime-gated stale cleanup"
    alert_route: "CI test-bun failure blocking PR merge"
  - mode: "Lifecycle SKILL.md exceeds skill-body-budget.json or reference file introduces W4a/W4b loader-token drift"
    detection: "scripts/lint-skill-body-budget.py --base origin/main and apps/web-platform/test/plugin-root-anchoring.test.ts"
    alert_route: "CI guards-ruleset and test-web failure blocking PR merge"
  - mode: "Published legal docs drift from Eleventy mirrors or LEGAL_DOC_SHAS"
    detection: "scripts/lint-legal-mirror-drift-baseline.sh, apps/web-platform/scripts/check-tc-document-sha.sh, and legal-doc-consistency.test.ts"
    alert_route: "CI guards-ruleset and test-web failure blocking PR merge"

logs:
  where: "Local terminal stdout/stderr (explicit CLI and opt-in SOLEUR_KB_SEMANTIC_DEBUG=1 closed-enum trace); zero persistent query logs (derived-only SQLite + retired kb-search-cache.sh)"
  retention: "Ephemeral session transcript only; derived SQLite cache at <workspace>/.soleur/cache/kb-semantic/index.sqlite is user-disposable"

discoverability_test:
  command: "bash scripts/probe-kb-semantic-stage2.sh"
  expected_output: "kb_semantic_stage2=ok"
```

## Encryption Posture

```yaml
at_rest:
  - store: "Local workstation derived semantic cache (<workspace>/.soleur/cache/kb-semantic/index.sqlite), user-local hydrated node_modules (${XDG_DATA_HOME:-$HOME/.local/share}/soleur-kb-semantic/), and public SHA256-verified model weights (${XDG_DATA_HOME:-$HOME/.local/share}/soleur-kb-semantic/models/)"
    mechanism: "plaintext-exception"
    evidence: "plugins/soleur/lib/kb-semantic/paths.mjs:resolveCachePaths (0700 dir / 0600 file, .soleur/.gitignore self-guard, PRAGMA secure_delete = ON); plugins/soleur/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh (umask 022, public npm node_modules only); plugins/soleur/lib/kb-semantic-cli.mjs:ensureModelWeights (0644 public Apache-2.0 weights, zero user data)"
    defends_against: "Other unprivileged OS users on shared workstations reading the derived SQLite index; accidental git commit of untracked cache files (ADR-235)"
    does_not_defend: "Physical theft of an unencrypted laptop disk, root/same-UID local malware, or hosted multi-tenant container volumes (hosted LUKS2 posture is audited separately in Stage 3 #13311)"
    disclosed_as: "docs/legal/data-protection-disclosure.md:3.1(a),3.2(a)-(b), docs/legal/privacy-policy.md:4.2, and docs/legal/gdpr-policy.md:7.1-7.2 (local workstation filesystem storage under user control)"
    live_verification: "unavailable:local-workstation-only-cache-no-hosted-store-in-stage-2"

in_transit:
  - connection: "CLI explicit download-weights -> Hugging Face Hub (https://huggingface.co, https://*.hf.co)"
    enforced_at: "plugins/soleur/lib/kb-semantic-cli.mjs:validateDownloadUrl and fetchWithValidatedRedirects (https-only, port 443, redirect: manual, credentials: omit)"
    tls: "HTTPS TLS 1.2+ (Node 22 default undici TLS)"
    cert_verification: "on"
    does_not_defend: "Destination host observing user workstation IP address, static User-Agent soleur-kb-semantic/1, and public model URL, or upstream CDN compromise before SHA256 verification (mitigated post-fetch by mandatory SHA256 + byte-length verification against MODEL_MANIFEST)"
    disclosed_as: "docs/legal/privacy-policy.md:4.1,10 and docs/legal/data-protection-disclosure.md:3.1(e),4.3,9.1(b) and docs/legal/gdpr-policy.md:2.1,6"
  - connection: "CLI explicit hydrate-kb-semantic-deps.sh -> user-configured npm registry (default https://registry.npmjs.org)"
    enforced_at: "plugins/soleur/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh (npm ci --ignore-scripts with plugins/soleur/lib/kb-semantic/.npmrc, NPM_CONFIG_USERCONFIG=/dev/null, compgen -e env scrub, and SHA-512 lockfile integrity)"
    tls: "HTTPS TLS 1.2+ (npm CLI default strict-ssl=true)"
    cert_verification: "on"
    does_not_defend: "Registry operator observing user workstation IP address and package metadata requests, or a user explicitly overriding npm registry config to an insecure mirror"
    disclosed_as: "docs/legal/privacy-policy.md:4.1,10 and docs/legal/data-protection-disclosure.md:3.1(e),4.3,9.1(b) and docs/legal/gdpr-policy.md:2.1,6"

exception:
  justification: "Stage 2 caches exist strictly on the user's own local workstation as 0700/0600 derived indexes of their plaintext local git Markdown files, storing zero queries or user_id; full-disk encryption is user-managed on developer workstations."
  tracking_issue: "#13311"
  reevaluate_when: "Stage 3 introduces hosted server-side workspace caching under /mnt/data/workspaces and /var/lib/soleur/worktrees/<id>"
  expires_on: "2027-02-28"
```

## Architecture Decision (ADR/C4)

### ADR

- **Amend `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md`** in this PR:
  - Flip Stage 2 status from `adopting` to `active` in `## Status` and `### 6. Three-Stage Migration Path` (recording PR `#13344` / closing `#13310`, leaving Stage 3 `#13311` as `adopting`).
  - Record CTO Stage 2 binding rulings T1–T6 (`--deps-dir` node_modules-only hydration superseding T1 copy-and-hydrate, `kb-semantic-recall.sh` passive silent wrapper + unconditional `--no-embed-sync` + unconfigured short-circuit with `verify-weights` fail-loud check, Stage 2 paraphrase retirement + `kb-search-cache.sh` deletion, `<plugin-root>` W4a/W4b + `>= 50 B` budget headroom).
  - Record CLO Stage 2 binding rulings L1–L4 (Option A direct Hugging Face explicit download + pre-download notice + lockstep 6 legal docs + `LEGAL_DOC_SHAS` without `TC_VERSION` bump; Option B mirror rejected; L2 local CLI LGPL-3.0-or-later non-conveyance approval; L3 atomic brand/blog copy updates).
- **Update `NFR-048`** in `knowledge-base/engineering/architecture/nfr-register.md` (Agent Runtime row updated to record Stage 2 CLI `kb-search --semantic`, `--deps-dir` hydration, and phase-boundary recall shipped under `#13310`, with hosted API Routes remaining `Not Implemented` for Stage 3 `#13311`).

### C4 views

All three C4 model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were read in full, and `bash plugins/soleur/test/c4-count-parity.test.sh` ran green (`13/13 PASS`):

- **External human actors checked:** `founder` (modeled — runs CLI `kb-search --semantic`, `hydrate-kb-semantic-deps.sh`, `download-weights`), `supportUser` (modeled — Bash-free lexical Support path unchanged), `emailSender`, `publicReader`, `betaContact`, `contributor` (unaffected).
- **External systems checked:** `npmRegistry` (already modeled in `model.c4` and included in `context` & `containers` views); Hugging Face Hub (explicit opt-in user-local CLI weight download matching `lint-ratchet.py`'s PyPI wheel posture already documented at `model.c4:224` as deliberately not modeled as a platform-operated external element — no Jikigai-side sink or runtime egress).
- **Containers / components checked:** `platform.plugin` (`model.c4:224`), `platform.plugin.kbSemantic` (`model.c4:344-347`), and `{brainstorm, plan, work, review}` (all already included in `views.c4` `components` view with `platform.plugin.kbSemantic -> platform.plugin.kb` at `model.c4:1173`).
- **Required C4 edits (in-scope Phase 4 task):**
  1. Update `platform.plugin` (`model.c4:224`) and `platform.plugin.kbSemantic` (`model.c4:344-347`) descriptions and comments (plus `views.c4` Stage 1 comment) so they accurately state Stage 2 is **wired into CLI `kb-search --semantic`, standalone `--deps-dir` hydration (`hydrate-kb-semantic-deps.sh`), and bounded phase-boundary recall (`kb-semantic-recall.sh`, silent on hosted `ENOENT` until Stage 3)** — removing the now-false *"not yet wired into CLI `kb-search`"* clause.
  2. Add the 4 L3 component edges (`platform.plugin.brainstorm -> platform.plugin.kbSemantic`, `plan -> kbSemantic`, `work -> kbSemantic`, `review -> kbSemantic`) in `model.c4` (all endpoints are already included in `views.c4`).
  3. Regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `scripts/regenerate-c4-model.sh` and verify `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh` all pass.

### Sequencing

- Stage 2 is active upon merge of this PR; Stage 3 (`#13311`, hosted `/api/kb/search`, Dockerfile baked weights, Flagsmith dark-launch, LUKS/worktree disk audit, `@img/sharp-libvips-*` container exclusion) remains `adopting` in `ADR-337`.

## Guard Contract

### Guard 1 — `plugins/soleur/test/kb-search-lockstep.test.sh` (Stage 2 Paraphrase Retirement & CLI/Skill Lockstep)

**Property.** `plugins/soleur/skills/kb-search/SKILL.md` carries zero retired Stage 2 paraphrase artifacts (`stage-2-paraphrase-union-v1`, `kb-search-cache.sh`, `--no-paraphrase`, `--clear-cache`), keeps its 22-word `description:` unchanged, and stays in lockstep with `plugins/soleur/lib/kb-semantic/paths.mjs` (`SCOPE_PREFIXES`) and Stage 2 scripts (`hydrate-kb-semantic-deps.sh`, `kb-semantic-recall.sh`, `phase-boundary-recall.md`).

**Assembly.** Structural chokepoints scanned on every run (wired in `scripts/lib/test-affected-paths.sh` on `paths.mjs` and `kb-search/`): (a) `plugins/soleur/skills/kb-search/SKILL.md` frontmatter and body, (b) `plugins/soleur/lib/kb-semantic/paths.mjs` `SCOPE_PREFIXES` keys extracted dynamically (never a hardcoded list that can drift), (c) filesystem presence check for `kb-search/scripts/{hydrate-kb-semantic-deps.sh,kb-semantic-recall.sh}` + `kb-search/references/phase-boundary-recall.md` and absence check for `kb-search/scripts/kb-search-cache.sh`, and (d) `AP-023` instrument self-test + conservation check (`passes + fails == CASES_RUN`) + literal `MIN_CASES=<N>` immediately above column-0 multi-line floor `if` (`[FATAL]` sentinel, verified by `scripts/guard-vacuity-floor.test.sh`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Re-introduce `<!-- stage-2-paraphrase-union-v1 -->` or `--no-paraphrase` into `kb-search/SKILL.md` (or recreate `kb-search-cache.sh`) | RED |
| 2 | Skip or empty the scope extractor / drop a check so `CASES_RUN < MIN_CASES` (guard own-dispatch vacuity) | RED |
| 3 | Add a second scope key (e.g. `patterns:`) to `SCOPE_PREFIXES` in `paths.mjs` after compliant `learnings`/`adrs`/`specs`/`all` without documenting it in `kb-search/SKILL.md` | RED |
| 4 | Add a 23rd word to `kb-search/SKILL.md` frontmatter `description:` | RED |

### Guard 2 — `plugins/soleur/test/kb-semantic-stage2.test.sh` (Passive Hosted Concierge Silence, Closed Degradable Allowlist, & Integrity Fail-Loud)

**Property.** `kb-semantic-recall.sh` in passive mode exits `0` with empty stdout/stderr and zero `kb-semantic: WARN` (creating zero `.soleur/`) on `ENOENT` (stripped `*.mjs`), missing/`< 22.13` `node`, missing weights, valid weights without hydrated deps, unwritable workspace, and absent `knowledge-base/`, silently degrades on closed-allowlist runtime conditions (`bare_repo`, `timeout (124|142)`, `E_SQLITE_BUSY`, `E_READONLY_WORKSPACE`) with unconditional `--no-embed-sync`, fails non-zero on every non-allowlisted security/integrity or unknown error (`E_WEIGHT_SHA256_MISMATCH`, `E_SYMLINK_REFUSED` including dangling symlinks, `E_UNEXPECTED_MODEL_FILE`, `E_GITIGNORE_UNCOVERED`, `E_OUTSIDE_WORKSPACE`, `E_INVALID_WORKSPACE_ROOT`, `E_INVALID_DEPS_MANIFEST`, `SQLITE_CORRUPT`, `E_UNKNOWN_TEST_FAULT` — including tamper detection via `verify-weights` when deps are absent), and preserves deduped visible stdout `WARN` + ordered remediation in `--explicit` mode (with clean `ENOENT` fallback when CLI is absent).

**Assembly.** Drives the live `plugins/soleur/skills/kb-search/scripts/kb-semantic-recall.sh` entrypoint against isolated `mktemp` fixture plugin roots and workspaces (canonical `assert_fixture_dir`, `trap cleanup EXIT` registered before `test-helpers.sh`, isolated `HOME`/`XDG_DATA_HOME`, unset `SOLEUR_KB_SEMANTIC_MODEL_DIR`/`SOLEUR_KB_SEMANTIC_INSTALL_DIR`, `SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR` seam, `SOLEUR_KB_SEMANTIC_TIMEOUT_SECS=1` fast watchdog seam, fixture KB paths under `$FIXTURE_WS/knowledge-base/...`), exercising both passive and `--explicit` modes, plus `AP-023` instrument self-test + conservation check + literal `MIN_CASES=<N>` immediately above column-0 multi-line floor `if`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `ENOENT` / missing-weights guard or allow `kb-semantic: WARN` or `ExperimentalWarning` through to stdout/stderr in passive mode | RED |
| 2 | Append `|| true` or widen passive silence beyond the closed allowlist so `E_WEIGHT_SHA256_MISMATCH`,`E_SYMLINK_REFUSED` (including dangling symlink), or an unknown error code exits `0` | RED |
| 3 | Neuter a test case / counter so `CASES_RUN < MIN_CASES` (guard own-dispatch vacuity) | RED |
| 4 | Break a second passive condition (e.g., `E_SQLITE_BUSY`, `timeout (124)` / Perl watchdog, or tampered weights with missing deps after compliant `ENOENT`) so it either fails loud on a busy lock or silently exits `0` on tampered weights | RED |

### Guard 3 — `plugins/soleur/test/kb-semantic-stage2.test.sh` (Hydration Atomicity, Symlink Refusal, & Lifecycle Recall Wiring)

**Property.** `hydrate-kb-semantic-deps.sh` hydrates ONLY `node_modules` + `$INSTALL_DIR/.soleur-package-lock.sha256` (zero `.mjs` copying), copies `.npmrc` into `$STAGE/` only, isolates npm config (`NPM_CONFIG_USERCONFIG=/dev/null`, `compgen -e` case-insensitive `npm_config_*`/`NODE_OPTIONS` scrub), acquires hardened `.hydrate.lock.d`, refuses symlink targets (before `-e`/`-d`/`-f`) and invalid paths, rolls back cleanly (`node_modules` + `.sha256.old`) on failed `npm ci` / swap, writes `$INSTALL_DIR/.soleur-package-lock.sha256` atomically last, and verifies lockfile SHA256 + `@huggingface/transformers/package.json` in read-only `--check`; all four lifecycle skills (`brainstorm`, `plan`, `work`, `review`) plus `learnings-researcher.md` carry active recall wiring pointing to `phase-boundary-recall.md` / `kb-semantic-recall.sh`. (Byte ceilings stay solely owned by `lint-skill-body-budget.py` + `skill-body-budget.json`; W4a/W4b stays solely owned by `plugin-root-anchoring.test.ts`; brand/blog copy stays owned by `blog-audience-contract.test.ts` + `marketing-content-drift.test.ts`.)

**Assembly.** Exercises `hydrate-kb-semantic-deps.sh` directly against `mktemp` fixture roots with stubbed `npm` (success, failure rollback preserving prior `node_modules` + stamp, both interrupted `.node_modules.old` recovery states, symlinked target refusal, `.npmrc` + `NPM_CONFIG_USERCONFIG=/dev/null` + scrubbed `NPM_TOKEN`/`NPM_CONFIG_IGNORE_SCRIPTS`/`NODE_OPTIONS` assertions inside stubbed `npm`, live-PID `$$` lockdir rejection + exited-subshell stale-lock reclamation, `--check` read-only drift detection); and scans all 4 lifecycle `SKILL.md` files + `learnings-researcher.md` dynamically for their recall pointers.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Omit `.npmrc` from `$STAGE/` copy or omit `NPM_CONFIG_USERCONFIG=/dev/null` / `compgen -e` scrub in `hydrate-kb-semantic-deps.sh`, or allow a symlinked target | RED |
| 2 | Remove the phase-boundary recall pointer from a second lifecycle skill (`work/SKILL.md` after compliant `brainstorm/SKILL.md`) or from `learnings-researcher.md` | RED |
| 3 | Unlink `$INSTALL_DIR/.soleur-package-lock.sha256` before `npm ci` succeeds or skip rollback on failing `npm ci`/swap so prior `node_modules` or stamp is destroyed | RED |
| 4 | Gut the loop / lower `CASES_RUN` below `MIN_CASES` (guard own-dispatch vacuity) | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | `[issue #13310] "Extend plugins/soleur/skills/kb-search/SKILL.md with --semantic and --scope <learnings\|adrs\|specs\|all>."` | FR1 / Phase 2 / `plugins/soleur/skills/kb-search/SKILL.md` | mapped |
| 2 | `[issue #13310] "Keep kb-search's 22-word description: UNCHANGED (SKILL_DESCRIPTION_WORD_BUDGET headroom) and keep the Bash-free Support-persona path (no Bash) guard (kb-search-support-path.test.sh) green."` | FR1, TR3 / Phase 2 / `kb-search/SKILL.md`, `kb-search-support-path.test.sh` | mapped |
| 3 | `[issue #13310] "Add standalone plugin dependency hydration keyed on plugins/soleur/lib/kb-semantic/package-lock.json SHA256 (matching pencil-setup/scripts/copy_adapter.sh)."` | FR2 / Phase 1 / `plugins/soleur/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh` + `--deps-dir` in `kb-semantic-cli.mjs` | mapped |
| 4 | `[issue #13310] "Create plugins/soleur/skills/kb-search/references/phase-boundary-recall.md with zero loader-token links inside references/ (apps/web-platform/test/plugin-root-anchoring.test.ts W4a/W4b)."` | FR3, TR2 / Phase 2 / `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` | mapped |
| 5 | `[issue #13310] "Wire concise pointer edits into brainstorm, plan, work, review leaving >= 50 B spare under skill-body-budget.json, plus learnings-researcher.md."` | FR3, TR3 / Phase 2 / `skills/{brainstorm,plan,work,review}/SKILL.md`, `agents/engineering/research/learnings-researcher.md` | mapped |
| 6 | `[issue #13310] "Passive phase-boundary auto-injection must gracefully handle both E_OFFLINE_MODEL_MISSING and ENOENT (apps/web-platform/.dockerignore:247-260 strips *.mjs from _plugin-vendored/ until Stage 3) WITHOUT emitting developer-register kb-semantic: WARN banners to hosted Concierge users (explicit CLI kb-search --semantic keeps visible stdout warnings)."` | FR3 / Phase 1 / `plugins/soleur/skills/kb-search/scripts/kb-semantic-recall.sh` + `--no-embed-sync` in `kb-semantic-cli.mjs` | mapped |
| 7 | `[issue #13310] "Retire stage-2-paraphrase-union-v1 in lockstep with plugins/soleur/test/kb-search-lockstep.test.sh once --semantic lands."` | FR4 / Phase 2 & 4 / `kb-search/SKILL.md`, delete `kb-search-cache.sh`, `fixture-relative-assert.baseline.txt`, `kb-search-lockstep.test.sh`, `scripts/learning-retrieval-bench.sh` | mapped |
| 8 | `[issue #13310] "Technical register (knowledge-base/marketing/brand-guide.md:483 & knowledge-base/marketing/recruitment-messaging-templates.md:78): 'No hosted vector DB — markdown stays canonical, disposable local index.'"` | FR6 / Phase 3 / `brand-guide.md`, `recruitment-messaging-templates.md` | mapped |
| 9 | `[issue #13310] "Plain General register (plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md:72): outcome-only phrasing with zero vector/index/LUKS jargon."` | FR6 / Phase 3 / `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md` | mapped |
| 10 | `[issue #13310] "Finalize Hugging Face Hub Chapter V disclosure vs first-party/GHCR weight mirror with soleur:legal:clo before releasing user-facing CLI weight downloads."` | FR5 / Phase 1 & 3 / CLO L1 ruling (`decision-challenges.md`), `kb-semantic-cli.mjs`, `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` + 3 Eleventy mirrors + `legal-doc-shas.ts` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/skills/kb-search/SKILL.md` | asks 1, 2, 7 | asked |
| `plugins/soleur/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh` | ask 3 | asked |
| `plugins/soleur/skills/kb-search/scripts/kb-semantic-recall.sh` | ask 6 | asked |
| `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` | ask 4 | asked |
| `plugins/soleur/skills/{brainstorm,plan,work,review}/SKILL.md` & `learnings-researcher.md` | ask 5 | asked |
| Delete `plugins/soleur/skills/kb-search/scripts/kb-search-cache.sh` & update `fixture-relative-assert.baseline.txt` | ask 7 | asked |
| `plugins/soleur/test/kb-search-lockstep.test.sh` & comment-only updates in `kb-search-support-path.test.sh`, `scripts/learning-retrieval-bench.sh` | asks 2, 7 | asked |
| `brand-guide.md`, `recruitment-messaging-templates.md`, `2026-05-12-company-as-a-service-platform.md` | asks 8, 9 | asked |
| `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` + `plugins/soleur/docs/pages/legal/*` mirrors + `apps/web-platform/lib/legal/legal-doc-shas.ts` | ask 10 | asked (mandatory output of CLO L1 ruling to keep published single-exception clauses accurate on merge) |
| `plugins/soleur/lib/kb-semantic-cli.mjs` + `kb-semantic.test.ts` (`--deps-dir`, `--no-embed-sync`, `classifyStoreError`, CLO L1 stderr notice, flat `.tmp-download-*` staging) | asks 3, 6, 10 | inferred — justification: CTO T5/T6 (`--deps-dir` eliminates `.mjs` drift on upgrades; `--no-embed-sync` eliminates fresh-worktree 15s hang), CLO L1 pre-download notice, SpecFlow #3 `SIGKILL` fix, and `plan-review` closed-allowlist error boundary |
| `knowledge-base/marketing/content-strategy.md` & `knowledge-base/overview/vision.md` | — | inferred — justification: CLO L3 + CPO + CMO + `gdpr-gate` repo-wide sweep found these 2 remaining stale `"no vector DB / no embeddings"` claims; updating atomically eliminates contradicting KB claims |
| `ADR-337`, `nfr-register.md` (`NFR-048`), `model.c4`, `views.c4`, `model.likec4.json` | — | inferred — justification: mandatory Plan Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`); `model.c4:224,346` currently assert *"not yet wired into CLI `kb-search`"* which becomes false on merge |
| `plugins/soleur/test/kb-semantic-stage2.test.sh`, `scripts/probe-kb-semantic-stage2.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` | — | inferred — justification: Plan Phase 2.9 (`hr-observability-as-plan-quality-gate`, which requires a non-suite Check-10 probe) + Phase 2.12 Guard Contract + `lint-orphan-test-suites.sh` registration contract |

### Split Assessment

- Subsystems touched: 5 — `plugins/soleur`, `docs`, `apps/web-platform`, `knowledge-base`, `scripts`
- Planned files: 38 | Estimated changed lines: ~820
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR-A (CLI `kb-search --semantic` + `--deps-dir` hydration + phase-boundary recall + lockstep retirement + probes/guards) vs. PR-B (6 lockstep `docs/legal/` & Eleventy mirrors + `legal-doc-shas.ts` + 5 brand/blog/vision copy updates + ADR/C4) — **DECLINED in favor of one atomic PR** because CLO L1/L3 and CPO explicitly forbid shipping user-facing `download-weights` or local embeddings while live legal notices assert *"One exception: a version check"* and `soleur.ai/blog` asserts *"No embeddings."*

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (`kb-search --semantic` & flag validation):** `plugins/soleur/skills/kb-search/SKILL.md` documents `--semantic`, `--scope <learnings|adrs|specs|all>`, and `--limit <1..50>`, rejects incompatible/duplicate/empty flag forms in Phase 0 with explicit error messages, keeps `description:` byte-identical at 22 words (`plugins/soleur/test/components.test.ts` + `cursor-name-map.test.ts` pass, zero backticked `references/...`/`scripts/...`), and keeps `**Support-persona path (no Bash)**` free of fenced blocks with retired `| 2.5 paraphrase |` and `| --clear-cache |` rows deleted and an explicit lexical fallback row for `--semantic`/`--scope`/`--limit` (`bash plugins/soleur/test/kb-search-support-path.test.sh` passes 15/15).
- [ ] **AC2 (Standalone `--deps-dir` dependency hydration):** `plugins/soleur/skills/kb-search/scripts/hydrate-kb-semantic-deps.sh` hydrates ONLY `node_modules` + `$INSTALL_DIR/.soleur-package-lock.sha256` into `${SOLEUR_KB_SEMANTIC_INSTALL_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/soleur-kb-semantic}` with `.npmrc` staged in `$STAGE/` only, `NPM_CONFIG_USERCONFIG=/dev/null`, `NPM_CONFIG_GLOBALCONFIG=/dev/null`, `compgen -e` case-insensitive `npm_config_*`/`NODE_OPTIONS` scrubbing, `umask 022`, `npm ci --ignore-scripts --no-audit --no-fund --silent`, hardened `0700` `.hydrate.lock.d` lockdir, `.node_modules.old` + `.sha256.old` rollback & both-state crash recovery, atomic `$INSTALL_DIR/.soleur-package-lock.sha256` written last, symlink refusal (before `-e`/`-d`/`-f`, allowing OS parent symlinks), Node `>= 22.13` pre-check, read-only `--check`, and `0` hits in `fixture-scan.py`; `kb-semantic-cli.mjs --deps-dir` resolves `@huggingface/transformers` v4 `"node"` export eagerly with non-symlink + `assertContained` enforcement and lazy `import()` (`kb-semantic.test.ts` & `kb-semantic-stage2.test.sh` green).
- [ ] **AC3 (Bounded cross-run phase-boundary recall & hosted UX isolation):** `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` carries zero `${CLAUDE_PLUGIN_ROOT}/` occurrences (`<plugin-root>` placeholder), defines phase-partitioned recall (`brainstorm`/`plan`: `adrs`+`specs`; `learnings-researcher`: `learnings`; `work`/`review`: `learnings`+`adrs`, `--limit 5`), forbids `--scope all` and per-file loops, and enforces silent-on-empty / no-LLM-narration; `plugins/soleur/skills/kb-search/scripts/kb-semantic-recall.sh` implements 2-check CLI/`--deps-dir` resolution reading `$INSTALL_DIR/.soleur-package-lock.sha256`, non-shadowing `--model-dir` precedence, 0-fork passive short-circuit (exit `0`, empty stdout/stderr, zero `.soleur/` created on `ENOENT`/missing `node`/missing weights/unwritable workspace; `verify-weights` under 15s watchdog when weights exist without deps), unconditional passive `--no-embed-sync`, fork-and-kill Perl watchdog (`rc=124`), closed passive degradable allowlist (`rc=124|142`, `E_SQLITE_BUSY`, `E_READONLY_WORKSPACE`, `bare_repo`), non-zero fail-loud on security/integrity/dangling-symlink/`SQLITE_CORRUPT`/unknown faults, non-short-circuiting `--explicit` mode (clean hosted `ENOENT` & Node `< 22.13` fallback, single deduped `WARN` + ordered remediation, cold-workspace stderr notice), explicit `--download-weights`/`--index` pass-through modes, and opt-in `SOLEUR_KB_SEMANTIC_DEBUG=1` closed-enum trace (`kb-semantic-stage2.test.sh` green).
- [ ] **AC4 (`skill-body-budget.json` `>= 50 B` spare & W4a/W4b / W6):** `brainstorm`, `plan`, `work`, and `review` `SKILL.md` carry exact 170–174 B `${CLAUDE_PLUGIN_ROOT}` recall pointers and each lands at `<= ceiling - 50` against `plugins/soleur/test/skill-body-budget.json` at PR QA time (`91–386 B` spare) without editing `skill-body-budget.json` (`python3 scripts/lint-skill-body-budget.py --base origin/main` green); `learnings-researcher.md` anchors `kb-semantic-recall.sh` via `"${CLAUDE_PLUGIN_ROOT}/..."` with non-Bash fallback and preserves Step 0 `spec.md`/`tasks.md` (`npx vitest run test/plugin-root-anchoring.test.ts` + `generate-kb-index.test.sh` green).
- [ ] **AC5 (Stage 2 paraphrase retirement):** `stage-2-paraphrase-union-v1`, Phase 2.5, `--no-paraphrase`, and `--clear-cache` are removed from `plugins/soleur/skills/kb-search/SKILL.md` (preserving all 3 `bash scripts/ensure-kb-index.sh` ratchet lines); `plugins/soleur/skills/kb-search/scripts/kb-search-cache.sh` is deleted and its row removed from `plugins/soleur/test/fixture-relative-assert.baseline.txt`; `bash plugins/soleur/test/kb-search-lockstep.test.sh` and `bash scripts/learning-retrieval-bench.test.sh` pass.
- [ ] **AC6 (CLO L1 pre-download disclosure, `SIGKILL`-safe flat staging, & lockstep legal notices):** `plugins/soleur/lib/kb-semantic-cli.mjs` emits CLO L1 stderr pre-download notice once via `onBeforeFirstFetch`, stages downloads to flat `<absModelDir>/.tmp-download-${process.pid}-${hex}` files (`createdTmp` flag, `fstatSync` dev/ino + pre-rename re-check, `ESRCH`/mtime stale sweep, `!existing.isFile()`), and scopes `classifyStoreError`/`wrapStoreError` strictly to store calls (`E_SQLITE_BUSY` / `E_READONLY_WORKSPACE`, excluding `SQLITE_CORRUPT`) (`bun test plugins/soleur/test/kb-semantic.test.ts` + `bash plugins/soleur/test/kb-semantic-guards.test.sh` green); all 6 legal files (`docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` + Eleventy mirrors, covering both `download-weights` and `hydrate-kb-semantic-deps.sh`) and `apps/web-platform/lib/legal/legal-doc-shas.ts` are updated in lockstep with zero `TC_VERSION` bump and pass all 4 legal CI gates.
- [ ] **AC7 (Atomic register-strict brand & blog copy):** `brand-guide.md`, `recruitment-messaging-templates.md`, `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md` (`**The knowledge base**`, zero vector/embeddings/index/SQLite/ONNX/LUKS jargon), `content-strategy.md`, and `vision.md` are updated atomically; `blog-audience-contract.test.ts` and `marketing-content-drift.test.ts` pass; repo-wide grep across `knowledge-base/marketing/`, `knowledge-base/overview/`, and `plugins/soleur/docs/` (excluding `archive/`) returns zero unqualified `"no vector DB"` / `"no embeddings"` claims.
- [ ] **AC8 (Architecture & C4 sync):** `ADR-337` (Stage 2 active + CTO T1–T6 & CLO L1–L4), `NFR-048`, `model.c4` (descriptions + 4 L3 edges + comments), `views.c4` comment, and regenerated `model.likec4.json` are committed; `c4-count-parity.test.sh`, `c4-code-syntax.test.ts`, and `c4-render.test.ts` pass.

### Non-Functional Requirements

- [ ] **NFR-1 (Zero `$HOME` in `.mjs` & zero runtime egress):** `plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs` remain untouched; `bash plugins/soleur/test/kb-semantic-guards.test.sh` passes 19/19 (G1-static & G2-static green).
- [ ] **NFR-2 (Packaging & fixture-scan parity):** `bun test plugins/soleur/test/opencode-npm-package.test.ts`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`, and `python3 scripts/lint-trap-tempfile-ownership.py` pass with zero committed `node_modules`/symlinks under `plugins/soleur/` and `0` `fixture-scan.py` hits on new scripts.
- [ ] **NFR-3 (Observability discoverability — deterministic, bwrap-safe):** `bash scripts/probe-kb-semantic-stage2.sh` executes read-only static/JSON checks (`/usr/bin/python3`) plus pre-`node` passive `ENOENT` verification with zero network I/O, zero `npm ci`, zero corpus indexing, zero ONNX load, and zero `$HOME`-installed `node` requirement (bwrap `--tmpfs /home` safe), exiting `0` and printing literal `kb_semantic_stage2=ok`.
- [ ] **NFR-4 (NFR register):** `NFR-048` in `knowledge-base/engineering/architecture/nfr-register.md` updated to reflect Stage 2 Agent Runtime completion.

### Quality Gates

- [ ] All touched test suites & linters green (`kb-semantic.test.ts`, `kb-semantic-guards.test.sh`, `kb-semantic-stage2.test.sh`, `kb-search-lockstep.test.sh`, `kb-search-support-path.test.sh`, `generate-kb-index.test.sh`, `scripts/guard-vacuity-floor.test.sh`, `scripts/test-affected-kb-consumers.test.sh`, `fixture-relative-assert.test.sh`, `fixture-dir-operand-assert.test.sh`, `lint-trap-tempfile-ownership.py`, `lint-skill-body-budget.py --base origin/main`, `plugin-root-anchoring.test.ts`, `components.test.ts`, `cursor-name-map.test.ts`, `opencode-npm-package.test.ts`, `blog-audience-contract.test.ts`, `marketing-content-drift.test.ts`, `lint-legal-scope-block-placement.sh`, `lint-legal-mirror-drift-baseline.sh`, `check-tc-document-sha.sh`, `legal-doc-consistency.test.ts`, `c4-count-parity.test.sh`, `c4-code-syntax.test.ts`, `c4-render.test.ts`, `lint-orphan-test-suites.sh`, `python3 -I scripts/lint-cve-safe-status.py`).
- [ ] `soleur:gdpr-gate` re-run at `soleur:work` Phase 2 exit (CLO L4).
- [ ] `soleur:review` includes `soleur:engineering:review:user-impact-reviewer` (`single-user incident`) and `soleur:ship` Phase 5.5 executes the **Counsel-Review CLO-Attestation Gate** (`soleur:legal:clo` + `soleur:legal:legal-compliance-auditor`, audit persisted under `knowledge-base/legal/audits/`).

## Domain Review

**Domains relevant:** Engineering (CTO), Legal (CLO), Product (CPO), Marketing (CMO)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Issued binding technical rulings T1–T6 (2026-12-02, persisted in `decision-challenges.md`): hydrate ONLY `node_modules` + `$INSTALL_DIR/.soleur-package-lock.sha256` wired via `--deps-dir` on `kb-semantic-cli.mjs` using `embedder.mjs`'s existing `importTransformers` injection, superseding T1 copy-and-hydrate and leaving all 4 offline-core modules untouched (T5); dedicated `kb-semantic-recall.sh` wrapper with no `--quiet-degrade` flag in `.mjs` (T2); unconditional passive `--no-embed-sync` + unconfigured-workstation short-circuit (zero `.soleur/` created, `verify-weights` fail-loud tamper check when weights exist without deps) (T6); delete `kb-search-cache.sh`, retire Phase 2.5 from `kb-search/SKILL.md`, keep historical bench code, pivot `kb-search-lockstep.test.sh` (T3); trim unpinned `**Why:**` prose for `>= 50 B` spare in `skill-body-budget.json` and use `<plugin-root>` in `phase-boundary-recall.md` to stay W4a/W4b clean (T4).

### Legal (CLO)

**Status:** reviewed
**Assessment:** Issued binding legal rulings L1–L4 (2026-12-02, persisted in `decision-challenges.md`): approve Option A direct Hugging Face explicit `download-weights` with stderr pre-download notice AND mandatory lockstep updates to `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, their 3 Eleventy mirrors, and `LEGAL_DOC_SHAS` (rejecting Option B first-party/GHCR mirror; no `TC_VERSION` bump, no Art. 30 PA / DPA row) (L1); approve Stage 2 local CLI `npm ci --ignore-scripts` with shipped `NOTICE` while keeping Stage 3 `#13311` LGPL container gate binding (L2); mandate atomic brand/blog copy updates + `content-strategy.md` (L3); require `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit + `ship` Phase 5.5 CLO-Attestation Gate (L4).

### Marketing (CMO)

**Status:** reviewed
**Assessment:** Delivered exact register-strict replacements for `brand-guide.md`, `recruitment-messaging-templates.md`, `2026-05-12-company-as-a-service-platform.md` (zero vector/embeddings/index/SQLite/ONNX/LUKS jargon), `content-strategy.md`, and `vision.md`. Confirmed Beat 1 Technical-register distribution schedule (`#13310` comment: HN linking `ADR-337`, GitHub release notes, Bluesky, Discord; hold Blog/LinkedIn/general X until Stage 3 `#13311`) and flagged `#13310` body metric drift (`0.9020` `cap=2` vs canonical `ADR-337` `0.8667` `cap=6`).

### Product / UX Gate (CPO)

**Tier:** none (no UI surface — confirmed against `ui-surface-terms.md`; CLI skills, bash scripts, legal markdown, and copy refresh only)
**Decision:** CPO Plan-Time Sign-Off **GRANTED** (`requires_cpo_signoff: true` satisfied on `2026-12-02`)
**Agents invoked:** `soleur:product:cpo`, `soleur:product:spec-flow-analyzer`
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface; confirmed by CPO per `wg-ui-feature-requires-pen-wireframe`)

#### Findings

- **CPO:** Sign-off granted conditional on hosted Concierge silent degradation (`ENOENT`/`E_OFFLINE_MODEL_MISSING`), unchanged 22-word `kb-search` description + Bash-free Support path, `>= 50 B` spare in `skill-body-budget.json`, atomic register-strict copy updates including `vision.md`, and CLO L1 lockstep legal notices.
- **SpecFlow Analyzer:** Surfaced 6 edge-case closures folded into Phase 1–2 contracts (passive watchdog + `SQLITE_BUSY` silence + phase scope split, external temp staging against `SIGKILL` `E_UNEXPECTED_MODEL_FILE`, XDG/env/system `--model-dir` precedence, `.npmrc` + read-only `$HOME` `npm_config_cache` in `$STAGE`, empty-query & missing-KB short-circuit avoiding stray `.soleur/`).
- **GDPR Gate (Phase 2.7):** Executed read-only audit — **0 `Critical`**, 2 `Important` (`GDPR-Chapter-V`/`DT-EU-CB` and `LC-03`) and 4 `Suggestion` findings, all folded into FR2/FR5/FR6/AC2/AC6/AC7.
- **Functional Discovery (Phase 1.5b):** Queried 3/3 registries (HTTP 200) — zero installable Tier 1/2 overlap replacing `#13310`'s internal wiring.
- **Plan-Review & Deepen-Plan Panels:** Resolved all blocking findings — superseded T1 with `--deps-dir` (CTO T5), adopted unconditional passive `--no-embed-sync` + 0-fork unconfigured short-circuit (CTO T6), unified stamp path at `$INSTALL_DIR/.soleur-package-lock.sha256`, added `@huggingface/transformers` v4 `"node"` conditional-export resolver + lazy `import()`, added fork-and-kill Perl watchdog (`rc=124`, zero `Alarm clock` stderr), added `compgen -e` case-insensitive `npm_config_*`/`NODE_OPTIONS` scrubbing, scoped `classifyStoreError`/`wrapStoreError` strictly to store calls with `SQLITE_CORRUPT` exclusion, closed dangling-symlink passive bypasses, added `createdTmp` ownership flag in `ensureModelWeights()`, pinned exact 170–174 B `${CLAUDE_PLUGIN_ROOT}` lifecycle pointers, closed hosted `--explicit` `ENOENT` & LLM narration leaks, expanded `privacy-policy.md` §4.1/§10 to cover both `download-weights` and `hydrate-kb-semantic-deps.sh`, fixed `scripts/guard-vacuity-floor.test.sh` path, added `scripts/test-affected-kb-consumers.test.sh` & `regenerate-shard-manifest.py --incremental --write`, and verified 100% of negative claims & citations live.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **`[unit]` Explicit `--semantic` query & visible `WARN` + ordered remediation:** Given a workspace with `knowledge-base/` and missing deps/weights (isolated `HOME`/`XDG_DATA_HOME`), when `kb-semantic-recall.sh --explicit --scope learnings -- "sqlite cache"` runs, then exit code is `0`, stdout contains ONE deduped `kb-semantic: WARN — semantic index unavailable (E_OFFLINE_MODEL_MISSING)` plus ONE ordered remediation list naming `hydrate-kb-semantic-deps.sh`, `--download-weights`, and `--index`, and lexical FTS5 results are returned; given hosted `ENOENT` (absent `kb-semantic-cli.mjs`), `--explicit` exits `0` with `kb-semantic: WARN — semantic index unavailable (ENOENT)` and ZERO local setup commands.
- **`[unit]` Passive hosted `ENOENT` & unconfigured workstation isolation:** Given a fixture plugin root whose `lib/kb-semantic-cli.mjs` is absent (simulating `apps/web-platform/.dockerignore`), OR a plugin root with `kb-semantic-cli.mjs` present but missing weights / missing `node`, when `kb-semantic-recall.sh --scope adrs -- "local retrieval"` runs without `--explicit`, then exit code is `0`, stdout is empty, stderr is empty, zero `kb-semantic: WARN` appears, and `.soleur/` is NOT created.
- **`[unit]` Passive `--no-embed-sync` & `--deps-dir` hybrid query:** Given hydrated `--deps-dir` (`node_modules` only, including v4 conditional `"node"` vs `"default"` `exports["."]`) + valid weights + pre-indexed vectors, `kb-semantic-cli.mjs query --no-embed-sync --deps-dir ...` refreshes new FTS5 rows without batch doc embedding and returns hybrid RRF results; with 0 vectors in scope, it serves lexical results without invoking the lazy `import()` thunk.
- **`[unit]` Standalone hydration atomicity, config isolation, & `--check`:** Given a stubbed `npm` in PATH and a fixture `SOLEUR_KB_SEMANTIC_INSTALL_DIR`, when `hydrate-kb-semantic-deps.sh` runs, then `$STAGE/` contains `.npmrc` + `package.json` + `package-lock.json`, `NPM_CONFIG_USERCONFIG=/dev/null`, `NPM_CONFIG_GLOBALCONFIG=/dev/null`, `NPM_TOKEN`/`NODE_AUTH_TOKEN`/`NPM_CONFIG_IGNORE_SCRIPTS`/`NODE_OPTIONS` are scrubbed in `npm` env, ONLY `node_modules` + `$INSTALL_DIR/.soleur-package-lock.sha256` (zero `.mjs` files, zero `.npmrc`) exist in `$INSTALL_DIR`, and `hydrate-kb-semantic-deps.sh --check` exits `0` without writing; mutating `package-lock.json` makes `--check` exit `1`.
- **`[unit]` CLO L1 pre-download disclosure & flat temp staging:** Given a mocked `fetchImpl` and captured `stdout`/`stderr` in `kb-semantic.test.ts`, when `runCli(["download-weights", "--model-dir", dir, "--json"], { fetchImpl, stdout, stderr, manifest })` runs, then stderr contains the Hugging Face Hub disclosure notice once before fetch, stdout is valid JSON, and an injected mid-download abort leaves zero files inside `<modelDir>/<modelId>/` so subsequent `verifyModelDirIntegrity` / retry never throws `E_UNEXPECTED_MODEL_FILE`.

### Regression Tests

- **`[unit]` Support-persona Bash-free contract:** Given the updated `kb-search/SKILL.md` with `--semantic` and `--scope` (and retired `| 2.5 paraphrase |` / `| --clear-cache |` rows removed), when `bash plugins/soleur/test/kb-search-support-path.test.sh` runs, then all 15/15 assertions pass and zero fenced blocks sit inside the support section.
- **`[unit]` Stage 2 paraphrase retirement & lockstep:** Given `stage-2-paraphrase-union-v1` retired and `kb-search-cache.sh` deleted, when `bash plugins/soleur/test/kb-search-lockstep.test.sh` runs, then retirement, dynamic `SCOPE_PREFIXES` parity, script existence, `<= 22`-word `description:`, and `AP-023` conservation/floor assertions all pass, while `scripts/learning-retrieval-bench.test.sh` stays green.
- **`[unit]` Skill-body budget, lifecycle wiring, & W4a/W4b anchoring:** Given the 4 lifecycle `SKILL.md` edits, `phase-boundary-recall.md`, and `learnings-researcher.md`, when `python3 scripts/lint-skill-body-budget.py --base origin/main`, `npx vitest run test/plugin-root-anchoring.test.ts`, and `bash plugins/soleur/test/generate-kb-index.test.sh` run, then all 4 skills have `>= 50 B` spare at PR QA and all 32 W0–W6 + 8 R0–R6 + TS9 assertions pass.
- **`[integration]` Legal mirror & SHA parity:** Given the 6 updated legal files and `legal-doc-shas.ts`, when `lint-legal-scope-block-placement.sh --base origin/main`, `lint-legal-mirror-drift-baseline.sh --base origin/main`, `bash apps/web-platform/scripts/check-tc-document-sha.sh`, and `legal-doc-consistency.test.ts` run, then all 4 pass with zero `TC_VERSION` change.

### Edge Cases

- **`[unit]` Integrity & dangling-symlink fail-loud in passive mode (including zero-`node_modules` CI):** Given a tampered weight file (`E_WEIGHT_SHA256_MISMATCH`) with NO hydrated `node_modules`, OR a dangling symlink at `$MODEL_DIR/$MODEL_ID` / `$XDG_MODELS`, OR a symlinked `knowledge-base/` / `--deps-dir`, OR `SQLITE_CORRUPT` (`errcode=11`), OR an unknown error code, when `kb-semantic-recall.sh` runs in passive mode, then exit code is non-zero and stderr surfaces the static error code (never swallowed, and zero `.soleur/` created during `verify-weights`).
- **`[unit]` Closed passive allowlist (`E_SQLITE_BUSY`, `E_READONLY_WORKSPACE`, `timeout` + Perl watchdog):** Given a fixture CLI emitting `E_SQLITE_BUSY` / `E_READONLY_WORKSPACE`, or a hanging stub with `SOLEUR_KB_SEMANTIC_TIMEOUT_SECS=1` under BOTH `timeout` (`rc=124`) AND a PATH without `timeout`/`gtimeout` (fork-and-kill Perl watchdog `rc=124`, zero `Alarm clock` stderr), passive mode exits `0` with empty stdout/stderr.
- **`[unit]` Hydration rollback, lockdir contention/reclamation, & symlink refusal:** Given an existing hydrated `node_modules` + stamp and a failing `npm ci` stub (rc=1), `hydrate-kb-semantic-deps.sh` exits `3` and leaves BOTH prior `node_modules` and prior stamp intact; given pre-populated `.node_modules.old` with no `node_modules`, recovery restores V1 before `npm ci`; given a symlinked `$INSTALL_DIR` or child, it refuses with exit `2`; given a pre-created `.hydrate.lock.d` holding `$$` (live), it fails without clobbering `.node_modules.old`, and given an exited subshell PID, it atomically reclaims the stale lock.
- **`[unit]` Leading-dash query & shell metacharacters:** Given `-- "--ignore-scripts $(id) 'quoted'"`, `kb-semantic-recall.sh` passes `-- "$QUERY"` verbatim without flag misparsing, command execution, or echoing raw query text in error/warning/`SOLEUR_KB_SEMANTIC_DEBUG=1` output.
- **`[unit]` Concurrent download temp-file safety & `EEXIST` non-unlink:** Given a live `process.pid` `.tmp-download-<livePid>-<hex>` file alongside a guaranteed-dead PID (`spawnSync(process.execPath, ["-e", ""]).pid`) file and an `utimesSync`-aged file in `<modelDir>`, `ensureModelWeights()` unlinks ONLY the dead-PID/aged files and preserves the live sibling file; given a directory at a weight destination path, `ensureModelWeights()` throws `E_NOT_REGULAR_FILE` before fetching.

### Integration Verification (for `soleur:qa`)

- `bash scripts/probe-kb-semantic-stage2.sh` -> prints `kb_semantic_stage2=ok` (exit `0`, bwrap `--tmpfs /home` safe, zero network/Node/`$HOME`).
- `bash plugins/soleur/test/kb-semantic-stage2.test.sh` -> all cases pass (`exit 0`).
- `bash plugins/soleur/test/kb-search-lockstep.test.sh && bash plugins/soleur/test/kb-search-support-path.test.sh && bash plugins/soleur/test/kb-semantic-guards.test.sh && bash scripts/guard-vacuity-floor.test.sh && bash scripts/test-affected-kb-consumers.test.sh` -> all pass.
- `bash plugins/soleur/test/fixture-relative-assert.test.sh && bash plugins/soleur/test/fixture-dir-operand-assert.test.sh && python3 scripts/lint-trap-tempfile-ownership.py` -> all pass (`0` hits on new scripts).
- `python3 scripts/lint-skill-body-budget.py --base origin/main` -> `OK` (plus verify `>= 50 B` spare for `brainstorm`, `plan`, `work`, `review`).
- `cd apps/web-platform && npx vitest run test/plugin-root-anchoring.test.ts test/legal-doc-consistency.test.ts test/c4-code-syntax.test.ts test/c4-render.test.ts` -> all pass.
- `bash scripts/lint-legal-scope-block-placement.sh --base origin/main && bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main && bash apps/web-platform/scripts/check-tc-document-sha.sh` -> all pass (run from worktree root).

## Success Metrics

- `kb-search --semantic` retrieves across `learnings`, `adrs`, `specs`, and `all` scopes using the Stage 1 hybrid engine (`R@5(heavy) = 0.8667`, `33.1 ms` p50 warm latency per `ADR-337`).
- Zero hosted Concierge `kb-semantic: WARN`, `ExperimentalWarning`, or LLM narration bleed (`0` bytes stdout/stderr and zero `.soleur/` created on hosted `ENOENT`, missing `node`, and unconfigured workstations).
- `>= 50 B` spare retained on every edited lifecycle `SKILL.md` under `skill-body-budget.json` at PR QA (`91–386 B` target spare), and `0` words added to `SKILL_DESCRIPTION_WORD_BUDGET` (`kb-search` stays at 22 words).
- `0` unqualified `"no vector DB"` / `"no embeddings"` claims remaining across active marketing/blog/vision files and `0` false single-exception legal clauses across `docs/legal/` and Eleventy mirrors.

## Dependencies & Risks

- **Dependency:** Stage 1 (`PR #13281`, merged `2026-12-02`) — already on `origin/main`.
- **Risk 1 — Merge-queue `skill-body-budget.json` drift:** Concurrent PRs touching `brainstorm`/`plan`/`work`/`review` could consume headroom. *Mitigation:* Pinned exact 170–174 B pointers + verified unpinned `**Why:**` trims achieving `91–386 B` spare (well above the `50 B` floor).
- **Risk 2 — Legal mirror drift & scope-block placement linters (`lint-legal-mirror-drift-baseline.sh`, `lint-legal-scope-block-placement.sh`):** Editing Eleventy's `<p>Effective ... | Last Updated ...</p>`, `gdpr-policy.md` §6's pre-drifting `- **Anthropic Claude API:**` bullet, or writing unclassified locality-verb phrasing fails CI immediately. *Mitigation:* Leave `**Last Updated:**` and pre-drifting bullets untouched, append identical `**Amended:**` entries, phrase additions as software-behavior statements, use anchorless mirror links, and run all 4 legal CI gates locally before push.
- **Risk 3 — Cold-index stall on fresh worktrees:** First embedding pass on 3,398 learnings takes ~912 s. *Mitigation:* Passive `kb-semantic-recall.sh` passes `--no-embed-sync` unconditionally (CTO T6a) + portable 15s watchdog (`timeout`/`gtimeout`/fork-and-kill `perl`); explicit remediation instructs a one-time `kb-semantic-recall.sh --index` warm-up per worktree and prints a stderr notice before cold explicit builds.
- **Risk 4 — `fixture-relative-assert.test.sh` shrink-only ratchet:** Copying `copy_adapter.sh`'s unguarded `rm -rf`/`mv`/`cp` idioms verbatim fails CI (7 baselined hits in `copy_adapter.sh`). *Mitigation:* Include byte-exact `assert_fixture_dir` (`test-helpers.sh:367-376`, column-0 `}`) inside every function scope performing `rm -rf`/`mv`/`cp`/`>` and verify `SITES=0` in `fixture-scan.py --rule relative` and `--rule operand`.

### Precedent Diffs (`deepen-plan` §4.4)

| Precedent | Matches | Deliberate Divergences (Justified) |
|---|---|---|
| `plugins/soleur/skills/pencil-setup/scripts/copy_adapter.sh` vs `hydrate-kb-semantic-deps.sh` | Portable `sha256sum`/`shasum -a 256` (`:71-73`), `umask 022` + `npm ci --ignore-scripts --silent` (`:94,102`), `.node_modules.old` swap/rollback (`:83-85,106-119`), exit codes `0`/`1`/`2`/`3` (`:13-15`). | Zero `.mjs` copying via `--deps-dir` (CTO T5); `$INSTALL_DIR/.soleur-package-lock.sha256` written atomically last; EXIT-trapped `$INSTALL_DIR/.stage.XXXXXXXX` + hardened `0700` `.hydrate.lock.d`; `compgen -e` case-insensitive `npm_config_*`/`NODE_OPTIONS` scrub + `NPM_CONFIG_USERCONFIG=/dev/null`; `0` hits in `fixture-scan.py` (vs 7 baselined hits at `fixture-relative-assert.baseline.txt:431`); XDG default + Node `>= 22.13` + `--check`. |
| `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` vs `phase-boundary-recall.md` | Zero `${CLAUDE_PLUGIN_ROOT}/`, `<plugin-root>` absolute-path rule (`:5`), concise parent pointers (`:3`), W4a/W4b clean. | Shared cross-skill reference under `kb-search/references/` linked via `${CLAUDE_PLUGIN_ROOT}` from 4 lifecycle skills, paired with `W6`-anchored `"${CLAUDE_PLUGIN_ROOT}/..."` in `learnings-researcher.md`. |
| PR `#10064` (`c64bdcd292`) vs Stage 2 Legal Amendments | Exact 7-file footprint (`docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` + 3 Eleventy mirrors + `legal-doc-shas.ts`), zero `TC_VERSION` bump, zero T&C / Art. 30 / DPA edits. | Widens single-exception clauses to cover both explicit `download-weights` (Hugging Face Hub) and explicit `hydrate-kb-semantic-deps.sh` (npm registry) + adds Hugging Face Hub row to DPD §4.3; appends identical `**Amended:**` entries without touching `**Last Updated:**` or Eleventy hero headers (drift-ratchet safe). |

## References & Research

- Primary issue: `#13310` (Ref `#12525`, follows Stage 1 `PR #13281` closing `#4206`, precedes Stage 3 `#13311`)
- Governing ADR & NFR: `knowledge-base/engineering/architecture/decisions/ADR-337-adopt-local-hybrid-kb-semantic-retrieval.md`, `knowledge-base/engineering/architecture/nfr-register.md` (`NFR-048`)
- Stage 1 implementation & learnings: `plugins/soleur/lib/kb-semantic/`, `plugins/soleur/lib/kb-semantic-cli.mjs`, `knowledge-base/project/learnings/engineering/2026-12-01-kb-semantic-stage1-isolated-package-sqlite-coherency-and-readline-race.md`
- Hydration & portability precedents: `plugins/soleur/skills/pencil-setup/scripts/copy_adapter.sh`, `.claude/hooks/git-commit-secret-scan.sh:461-469`, `plugins/soleur/test/test-helpers.sh:367-376`
- W4a/W4b & budget precedents: `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md:5`, `apps/web-platform/test/plugin-root-anchoring.test.ts`, `knowledge-base/project/learnings/2026-11-27-extending-read-surface-references-across-lifecycle-skills-hits-w4-and-byte-ceilings.md`
- Legal disclosure precedent: PR `#10064` (`docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` + Eleventy mirrors + `apps/web-platform/lib/legal/legal-doc-shas.ts`)
- Binding rulings record: `knowledge-base/project/specs/feat-one-shot-13310-kb-semantic-stage2/decision-challenges.md`
