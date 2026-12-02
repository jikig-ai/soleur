---
title: "Stage 2 KB Semantic Integration — CLI kb-search --semantic, Phase-Boundary Recall Hooks, and Atomic Brand Copy"
branch: feat-one-shot-13310-kb-semantic-stage2
issue: 13310
related_issues: [12525, 4206, 13311]
adr: ADR-337
lane: cross-domain
brand_survival_threshold: single-user incident
date: 2026-12-02
---

# Feature: Stage 2 KB Semantic Integration (`#13310`, `ADR-337`)

## Problem Statement

Stage 1 (`PR #13281`, closing `#4206`) built and empirically proved Soleur's local zero-runtime-egress hybrid retrieval engine (`plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs` + `kb-semantic-cli.mjs`) with `Xenova/all-MiniLM-L6-v2` (22.59 MiB, Apache-2.0): `R@5(heavy) = 0.8667` (Wilson 95% CI low `0.8485`, `gap_hybrid_vs_grep = +0.5320`, `degraded_count = 0`, `33.1 ms` p50 warm latency, `87 MiB` slim SQLite DB across 3,398 active learnings). However, the engine is not yet wired into user-facing `soleur:kb-search` or lifecycle phase boundaries (`brainstorm`, `plan`, `work`, `review`, `learnings-researcher`), `kb-search` still carries the empirically falsified Stage 2 LLM query-paraphrase pre-pass (`stage-2-paraphrase-union-v1`, `R@5(heavy) = 0.2709`), standalone plugin installs have no lockfile-hashed dependency hydration path, and public brand/blog copy plus published legal notices still reflect the pre-Stage-2 state.

## Goals

- Expose `soleur:kb-search --semantic [--scope learnings|adrs|specs|all] [--limit N] <query>` backed by the Stage 1 hybrid engine while preserving `kb-search`'s 22-word `description:` and Bash-free Support-persona path.
- Ship standalone plugin dependency hydration (`hydrate-kb-semantic-deps.sh`) keyed on `plugins/soleur/lib/kb-semantic/package-lock.json` SHA256 using `npm ci --ignore-scripts` and ADR-191 `.npmrc` into a user-writable directory (`node_modules` + `.soleur-package-lock.sha256` only, zero `.mjs` copying) wired via `--deps-dir` on `kb-semantic-cli.mjs` (CTO T5, superseding T1).
- Wire bounded cross-run phase-boundary recall (`phase-boundary-recall.md` with zero `${CLAUDE_PLUGIN_ROOT}/` occurrences + `kb-semantic-recall.sh` wrapper) into `brainstorm`, `plan`, `work`, `review` (`>= 50 B` spare under `skill-body-budget.json`) and `learnings-researcher`, with silent hosted Concierge degradation, unconditional passive `--no-embed-sync`, and clean unconfigured-workstation short-circuit with zero `.soleur/` creation while failing loud on integrity faults (CTO T2, T4, T6).
- Retire `stage-2-paraphrase-union-v1` and `kb-search-cache.sh` from `kb-search/SKILL.md` in lockstep with `plugins/soleur/test/kb-search-lockstep.test.sh` while retaining historical bench reproducibility in `scripts/learning-retrieval-bench.sh` (CTO T3).
- Qualify public/internal brand and blog copy atomically in strict Technical vs. General register (`brand-guide.md`, `recruitment-messaging-templates.md`, `2026-05-12-company-as-a-service-platform.md`, `content-strategy.md`, `vision.md`) and fulfill CLO L1–L4 Chapter V disclosure obligations (`download-weights` pre-download notice + lockstep updates to `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` + Eleventy mirrors + `LEGAL_DOC_SHAS`, no `TC_VERSION` bump).

## Non-Goals

- Hosted Concierge / web-platform `/api/kb/search` semantic wiring, `apps/web-platform/Dockerfile` weight baking, Flagsmith dark-launch, `/mnt/data/workspaces` disk monitoring, or `@img/sharp-libvips-*` container exclusion (all tracked in Stage 3 `#13311`).
- First-party / GHCR / R2 weight mirroring (rejected by CLO L1).
- Raising ceilings in `plugins/soleur/test/skill-body-budget.json` or `SKILL_DESCRIPTION_WORD_BUDGET`.
- Modifying `docs/legal/terms-and-conditions.md`, bumping `TC_VERSION`, adding a Hugging Face DPA row to `compliance-posture.md`, or adding a new `article-30-register.md` PA.
- Publishing Beat 1 external social/HN announcements inside this PR (scheduled via CMO Beat 1 upon Stage 2 ship; Blog/LinkedIn/general X held until Stage 3 `#13311`).

## Functional Requirements

### FR1: CLI `kb-search --semantic` & Flag Contract

- Extend `plugins/soleur/skills/kb-search/SKILL.md` with `--semantic`, `--scope <learnings|adrs|specs|all>` (default `all`), and `--limit <1..50>` (default `10`).
- Reject incompatible flag combinations in Phase 0 with explicit usage errors: `--semantic` with `--tag`/`--category`; `--scope`/`--limit` without `--semantic`; duplicate flags; empty/whitespace `--semantic` query; invalid scope or out-of-range limit.
- Preserve `kb-search`'s 22-word `description:` byte-identically and keep the Bash-free `**Support-persona path (no Bash)**` section (zero fenced blocks; delete retired `| 2.5 paraphrase |` and `| --clear-cache |` rows; add `--semantic`/`--scope`/`--limit` lexical fallback row with zero Bash invocations and no `phase-boundary-recall.md` read).
- Explicit CLI mode (`kb-semantic-recall.sh --explicit`) NEVER short-circuits: checks `CLI_PATH` (`ENOENT` emits clean `WARN` with zero unrunnable local setup commands) and Node `>= 22.13` before invoking `node`, runs `kb-semantic-cli.mjs query` (without `--no-embed-sync`), prints a 1-line stderr notice on cold workspace builds, keeps ONE deduped visible stdout `kb-semantic: WARN` banner + ONE ordered copy-pasteable remediation list (`hydrate-kb-semantic-deps.sh`, `kb-semantic-recall.sh --download-weights`, `kb-semantic-recall.sh --index`), and fails loud on integrity/security errors. Thin explicit pass-through modes `--download-weights` and `--index` on `kb-semantic-recall.sh` reuse CLI + `--deps-dir` + `--model-dir` resolution.

### FR2: Standalone Plugin Dependency Hydration (`hydrate-kb-semantic-deps.sh`) & `--deps-dir` (CTO T5)

- Hydrate ONLY `node_modules` + `$INSTALL_DIR/.soleur-package-lock.sha256` (zero `.mjs` source copying) into `${SOLEUR_KB_SEMANTIC_INSTALL_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/soleur-kb-semantic}` (validate `XDG_DATA_HOME`/`HOME` start with `/` when override is unset, strip all trailing slashes, refuse relative paths, `/`, `..`, or symlink `$INSTALL_DIR`/children with exit `2`; do not trip on OS parent symlinks such as macOS `/var -> /private/var`).
- Hash `package-lock.json` via portable `sha256sum` -> `shasum -a 256` fallback (`copy_adapter.sh:72`); acquire hardened `mkdir -m 0700` `$INSTALL_DIR/.hydrate.lock.d` lockdir (atomic `pid.$$` -> `pid`, `LOCK_OWNED=1`, `ESRCH`-only / age-gated atomic stale eviction); recover both interrupted-swap half-states (`(! -e $NM && -d $NM_OLD)` and `(-d $NM && -d $NM_OLD)`) and sweep `.stage.*` orphans under lock; stage `package.json`, `package-lock.json`, and `.npmrc` inside EXIT-trapped `0700` `$INSTALL_DIR/.stage.XXXXXXXX` (`.npmrc` stays in `$STAGE/` only); scrub all case-insensitive `npm_config_*`/`npm_token`/`node_auth_token`/`node_options`/`npm_lifecycle_*` via `compgen -e`, export `NPM_CONFIG_USERCONFIG=/dev/null`, `NPM_CONFIG_GLOBALCONFIG=/dev/null`, `NPM_CONFIG_IGNORE_SCRIPTS=true`, `NPM_CONFIG_AUDIT=false`, `NPM_CONFIG_FUND=false`, `NPM_CONFIG_UPDATE_NOTIFIER=false`, and `NPM_CONFIG_CACHE="$STAGE/.npm-cache"` when `$HOME` is unset/unwritable; run `umask 022` + `npm ci --ignore-scripts --no-audit --no-fund --silent`; verify `@huggingface/transformers/package.json` before mutating V1; move prior stamp to `.soleur-package-lock.sha256.old`, atomically swap `node_modules` via `.node_modules.old` (restoring both `$NM_OLD` and `.sha256.old` on failure, exit `3`), remove `.node_modules.old` + `.sha256.old`, and atomically write `$INSTALL_DIR/.soleur-package-lock.sha256` **last** via temp+rename; support read-only `--check` (all segments `! -L`, lockfile SHA256 match, Node `>= 22.13`).
- Wire `--deps-dir <dir>` into `plugins/soleur/lib/kb-semantic-cli.mjs` (`index`, `query`, `batch-bench`, `HELP_TEXT`, leaving all 4 offline-core modules in `plugins/soleur/lib/kb-semantic/` untouched): eagerly validate non-symlink + containment (`E_SYMLINK_REFUSED`, `ENOENT` -> `ERR_MODULE_NOT_FOUND`), resolve `@huggingface/transformers` v4 conditional `exports["."]` (`maxDepth = 8`, `Object.keys` insertion order matching `Set(["node", "import", "default"])`, no fallback to `main`/`module` when `exports` exists, missing target = fail-loud `E_INVALID_DEPS_MANIFEST`), walk every entry segment non-symlink + `assertContained`, and return a **lazy** `importTransformers` thunk re-checking `lstatSync` before `import(pathToFileURL(realEntry).href)`.

### FR3: Bounded Cross-Run Phase-Boundary Recall & Hosted UX Isolation (CTO T2, T4, T6)

- Add `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` using `<plugin-root>` placeholder (zero `${CLAUDE_PLUGIN_ROOT}/` occurrences -> W4a/W4b clean), partitioning phase scopes (`brainstorm`/`plan`: `adrs` + `specs`; `learnings-researcher`: `learnings`; `work`/`review`: `learnings` + `adrs`) with default `--limit 5` (`ADR-337` `R@5` evaluation), forbidding `--scope all` and per-file loops, enforcing silent-on-empty / no-LLM-narration, and noting that passive recall queries existing embeddings (explicit `--index` or `--semantic` warms per-worktree dense vectors).
- Add `plugins/soleur/skills/kb-search/scripts/kb-semantic-recall.sh` (shipped in `_plugin-vendored/` via `!_plugin-vendored/**/*.sh`, bash 3.2-compatible):
  - 2-check CLI resolution (always `${PLUGIN_ROOT}/lib/kb-semantic-cli.mjs`; pass `--deps-dir "$INSTALL_DIR"` when explicitly overridden or when in-repo `node_modules/@huggingface/transformers/package.json` is absent and `$INSTALL_DIR/.soleur-package-lock.sha256` matches lockfile SHA256; immediately fail loud on symlinked `$INSTALL_DIR` / `node_modules` / stamp).
  - Non-shadowing `--model-dir` precedence: explicit `--model-dir` -> `SOLEUR_KB_SEMANTIC_MODEL_DIR` -> `${XDG_DATA_HOME:-$HOME/.local/share}/soleur-kb-semantic/models` (when `XDG_DATA_HOME` or `HOME` is non-empty AND `-L` or `-d`) -> `SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR` test seam -> omit `--model-dir` so `paths.mjs:resolveModelDir()` reaches `/usr/local/share/soleur/models`.
  - 0-fork passive short-circuit order (empty query -> missing CLI `ENOENT` -> symlink fail-loud on `knowledge-base`/`.soleur` -> absent `knowledge-base/` or unwritable workspace -> pure-bash `EFF_MODEL_DIR` check checking `-L` before `-e`/`-d` -> `node >= 22.13` check + `--no-warnings=ExperimentalWarning`); when weights/symlinks exist without hydrated deps, invokes `verify-weights` under the 15s watchdog first (zero `.soleur/` created) so tampered weights/symlinks fail loud before returning empty `exit 0`; when both weights and deps exist, runs `query --no-embed-sync` under portable 15s watchdog (`timeout` -> `gtimeout` -> fork-and-kill `/usr/bin/perl` emitting uniform `rc=124` with zero `Alarm clock` stderr -> bare fallback; bounded `SOLEUR_KB_SEMANTIC_TIMEOUT_SECS` test seam `1..120`), emits compact sanitized `<path>\t<title>` rows via single-quoted `awk` (`NF >= 3 && $2` numeric, suppressing `WARN`/`skipped`), uses closed-allowlist silent degrade (`ENOENT`, `E_NODE_UNSUPPORTED`, `rc=124|142`, `E_OFFLINE_MODEL_MISSING`, `ERR_MODULE_NOT_FOUND`, `bare_repo`, `E_SQLITE_BUSY`, `E_READONLY_WORKSPACE`), and propagates non-zero exit + stderr on all security/integrity/`SQLITE_CORRUPT`/unknown faults.
  - Opt-in exact `SOLEUR_KB_SEMANTIC_DEBUG=1` emits one structured closed-enum stderr line (omitting query/stderr/env/paths); unset by default.
- Wire exact 170–174 B `${CLAUDE_PLUGIN_ROOT}` recall pointers into `brainstorm`, `plan`, `work` (inside `If knowledge-base/ exists:`), and `review` (after `</task_list>`) (`>= 50 B` spare each under `skill-body-budget.json`) and update `learnings-researcher.md` (using `"${CLAUDE_PLUGIN_ROOT}/..."` per Guard 6 `W6`, explicit non-Bash fallback, preserving Step 0 `spec.md`/`tasks.md` for `generate-kb-index.test.sh` TS9).

### FR4: Stage 2 Paraphrase Retirement (`ADR-337` Axis 5)

- Remove `stage-2-paraphrase-union-v1`, Phase 2.5, `--no-paraphrase`, and `--clear-cache` from `plugins/soleur/skills/kb-search/SKILL.md` (preserving all 3 `bash scripts/ensure-kb-index.sh` sites pinned by `plugin-root-skills-ratchet.tsv:43`).
- Delete `plugins/soleur/skills/kb-search/scripts/kb-search-cache.sh` and remove its row from `plugins/soleur/test/fixture-relative-assert.baseline.txt`.
- Update `plugins/soleur/test/kb-search-lockstep.test.sh` in lockstep (with `AP-023` `CASES_RUN`/`MIN_CASES` conservation check) to verify Stage 2 paraphrase retirement + Stage 2 CLI/scope/script parity + 22-word description cap; retain historical bench code in `scripts/learning-retrieval-bench.sh` (updating only its stale lockstep comments).

### FR5: Pre-Download Disclosure, `SIGKILL`-Safe Temp Staging, Error Classification, & Lockstep Legal Notices (CLO L1–L4)

- In `plugins/soleur/lib/kb-semantic-cli.mjs`:
  - Extend `runCli()` DI options with `fetchImpl = globalThis.fetch`, `stdout = process.stdout`, and `stderr = process.stderr`, forwarding `{ manifest, fetchImpl, onBeforeFirstFetch }` into `ensureModelWeights()`, `{ manifest }` across all 5 subcommands, and `{ systemDir: process.env.SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR || undefined }` into `resolveModelDir()`.
  - Emit CLO L1 pre-download disclosure notice on `stderr` at most once via `onBeforeFirstFetch` (after validating `--model-dir`/`--model`/symlinks/`existing.isFile()` and immediately before the first HTTPS fetch).
  - Stage downloads to a flat temp file `<absModelDir>/.tmp-download-${process.pid}-${hex}` (outside `<absModelDir>/<modelId>`, same filesystem for atomic `renameSync`) with `createdTmp` ownership flag, `fstatSync` dev/ino + pre-rename `assertDirNotSymlinkOrCreate` re-check, `ESRCH`-only (never `EPERM`) / mtime-age (`> max(2 * timeoutMs, 300_000)` ms) gated stale cleanup, and `!existing.isFile()` checks before fetch and before `renameSync`.
  - Export `classifyStoreError(err)` and wrap ONLY `openStore()`/`syncCorpus()`/`hybridSearch()` inside `runCli()` (`primary = err.errcode & 0xff`; exclude `11`/`26` `SQLITE_CORRUPT`/`SQLITE_NOTADB` first; map `5|6` -> `E_SQLITE_BUSY`, `8` & `EROFS`/`EACCES`/`EPERM` -> `E_READONLY_WORKSPACE`).
  - Support `--no-embed-sync` on `query` (reject on non-`query` with `E_USAGE`, hitting `store.mjs:417` `idx_chunks_embedded`, CTO T6a).
- Update `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` AND their Eleventy mirrors under `plugins/soleur/docs/pages/legal/` (widening the PR `#10064` single-exception clauses across all 3 docs to cover BOTH explicit user-started `download-weights` -> `huggingface.co`/`*.hf.co` AND explicit `hydrate-kb-semantic-deps.sh` -> npm registry, adding Hugging Face Hub row to DPD §4.3, leaving `**Last Updated:**`, Eleventy hero headers, and `gdpr-policy.md` §6's pre-drifting Anthropic bullet untouched, appending identical `**Amended:**` entries, using anchorless mirror links or plain prose) and re-pin `apps/web-platform/lib/legal/legal-doc-shas.ts`.

### FR6: Atomic Register-Strict Brand & Blog Copy Qualification (CPO / CMO / CLO L3)

- Update `knowledge-base/marketing/brand-guide.md` (`### Hacker News`), `knowledge-base/marketing/recruitment-messaging-templates.md` (`## Channel: GitHub`), `plugins/soleur/docs/blog/2026-05-12-company-as-a-service-platform.md` (`**The knowledge base**`, General register with zero vector/embeddings/index/SQLite/ONNX/LUKS jargon), `knowledge-base/marketing/content-strategy.md` (`### Gap 17`), and `knowledge-base/overview/vision.md` (`### 1. Compounding Knowledge Base`).

### FR7: Architecture Record & C4 Synchronization

- Amend `ADR-337` (mark Stage 2 active; record CTO T1–T6 & CLO L1–L4 rulings), update `NFR-048` (`knowledge-base/engineering/architecture/nfr-register.md`), update `knowledge-base/engineering/architecture/diagrams/model.c4` (`platform.plugin` and `platform.plugin.kbSemantic` descriptions, 4 L3 edges `{brainstorm,plan,work,review} -> kbSemantic`, updated Stage 2 comments) & `views.c4` Stage 2 comment, and regenerate `model.likec4.json`.

## Technical Requirements

### TR1: Zero `$HOME` in Offline-Core & CLI `.mjs` (Guard 1 Preservation)

- `plugins/soleur/lib/kb-semantic/*.mjs` (left 100% untouched) and `plugins/soleur/lib/kb-semantic-cli.mjs` MUST continue to contain zero `os.homedir` / `process.env.HOME` / `XDG_CACHE_HOME` reads (`kb-semantic-guards.test.sh` G1-static & G2-static green). All `$HOME`/`XDG_DATA_HOME` handling lives exclusively in bash scripts (`hydrate-kb-semantic-deps.sh`, `kb-semantic-recall.sh`).

### TR2: Plugin-Root Anchoring, Fixture-Relative Ratchet, & Bash 3.2 Portability

- `plugins/soleur/skills/kb-search/references/phase-boundary-recall.md` MUST contain zero `${CLAUDE_PLUGIN_ROOT}/` strings, zero `CLAUDE_PLUGIN_ROOT=` assignments, and zero CWD-relative `plugins/soleur/...` runners.
- `plugins/soleur/agents/engineering/research/learnings-researcher.md` MUST invoke `kb-semantic-recall.sh` via `"${CLAUDE_PLUGIN_ROOT}/skills/kb-search/scripts/kb-semantic-recall.sh"` (`W6`).
- `apps/web-platform/test/plugin-root-anchoring.test.ts` (all 32 W0–W6 + 8 R0–R6 assertions) MUST pass with zero new ratchet rows.
- `hydrate-kb-semantic-deps.sh`, `kb-semantic-recall.sh`, and `kb-semantic-stage2.test.sh` MUST register **0** hits under `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative` and `--rule operand` (using byte-exact `assert_fixture_dir` from `plugins/soleur/test/test-helpers.sh` inside every function scope performing `rm -rf`/`mv`/`cp`/`>`), and stay bash 3.2-compatible (`${arr[@]+"${arr[@]}"}` under `set -u`, zero `declare -A`/`mapfile`/`${var,,}`).

### TR3: Skill Byte-Budget & Description-Budget Preservation

- `brainstorm/SKILL.md`, `plan/SKILL.md`, `work/SKILL.md`, and `review/SKILL.md` MUST each remain `<= ceiling - 50` against `plugins/soleur/test/skill-body-budget.json` at PR verification time (verified by `python3 scripts/lint-skill-body-budget.py --base origin/main` + `wc -c`), with zero edits to `skill-body-budget.json` and zero permanent `ceiling - 50` shadow ceiling in `kb-semantic-stage2.test.sh`.
- `kb-search/SKILL.md` frontmatter `description:` MUST stay byte-identical (22 words; `components.test.ts` and `cursor-name-map.test.ts` green) and zero backticked `` `references/...` `` or `` `scripts/...` `` paths may appear.

### TR4: Legal Gate Parity

- `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`, `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`, `bash apps/web-platform/scripts/check-tc-document-sha.sh`, and `apps/web-platform/test/legal-doc-consistency.test.ts` MUST all pass.

### TR5: Packaging, Test-Suite Discovery, Hermeticity, & Observability Probe

- `bun test plugins/soleur/test/opencode-npm-package.test.ts` MUST pass (zero symlinks or `node_modules` committed under `plugins/soleur/`).
- New test suite `plugins/soleur/test/kb-semantic-stage2.test.sh` MUST isolate `HOME`, `XDG_DATA_HOME`, `SOLEUR_KB_SEMANTIC_MODEL_DIR`, `SOLEUR_KB_SEMANTIC_INSTALL_DIR`, and `SOLEUR_KB_SEMANTIC_SYSTEM_MODEL_DIR`, include `AP-023` instrument self-test + conservation + multi-line column-0 `fi` `CASES_RUN >= MIN_CASES` (`scripts/guard-vacuity-floor.test.sh` green), root fixture KB paths under `$FIXTURE_WS/knowledge-base/...` (`scripts/test-affected-kb-consumers.test.sh` green), and be registered (with `"${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"`, `"plugins/soleur/test/test-helpers.sh"`, `"scripts/lib/test-affected-paths.sh"`, plus updated `kb-search-lockstep.test.sh` triggers on `paths.mjs` and `kb-search/`) in `scripts/lib/test-affected-paths.sh`, with `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` regenerated via `python3 scripts/regenerate-shard-manifest.py --incremental --write` (passing `lint-orphan-test-suites.sh`).
- New minimal (`< 50` lines) Check-10 bwrap-safe probe `scripts/probe-kb-semantic-stage2.sh` MUST run read-only static/JSON checks plus pre-`node` passive `ENOENT` verification with zero network I/O, zero `npm ci`, zero corpus indexing, zero ONNX load, and zero `$HOME`-installed `node` requirement (`/usr/bin/python3` + bash), printing literal `kb_semantic_stage2=ok`.
