---
title: "KB Semantic Stage 1: Isolated Plugin Packages, Cross-Connection SQLite Cache Coherency, and Async Readline Buffering"
date: 2026-12-01
category: engineering
tags: [kb-semantic, sqlite, onnx, opencode-adapter, readline, retrieval-bench, review-fix-round]
problem_type: architecture_and_reliability
issue: 4206
refs: [12525, 1715, 13310, 13311]
pr: 13281
description: Lessons from delivering Stage 1 local hybrid semantic retrieval (Node 22 node:sqlite FTS5 + quantized ONNX RRF): skipping node_modules in adapter walkers, persistent meta.write_gen + read-transaction snapshots for module-global SQLite caches, creating readline after async setup, and slimming FTS5-duplicated chunk tables.
---

# Learning: KB Semantic Stage 1 — Isolated Plugin Packages, SQLite Cache Coherency, and Async Readline Buffering

## Problem

Delivering Stage 1 of Soleur's local hybrid semantic retrieval engine (`plugins/soleur/lib/kb-semantic/`) under PR `#13281` surfaced four subtle engineering traps across packaging, SQLite caching, Node stream lifecycles, and empirical bench verification:

1. **Isolated plugin `node_modules` broke `@soleur/opencode` packaging (`test-bun` CI):** Installing `@huggingface/transformers` inside `plugins/soleur/lib/kb-semantic/node_modules/` introduced `.bin/semver` symlinks under `plugins/soleur/lib/`. `plugins/soleur/scripts/install-opencode-adapter.ts › walkPayloadFiles()` walked every directory under `plugins/soleur/` and refused symlinks, breaking `opencode-npm-package.test.ts`.
2. **Module-global `Float32Array` vector cache vs. SQLite `PRAGMA data_version` & non-transactional reads:** `PRAGMA data_version` in SQLite is connection-local and resets to `1` on every fresh `DatabaseSync` handle, so reopening a store or deleting rows via Art. 17 erasure could serve stale module-LRU vectors. Later, replacing `.all()` with `SELECT COUNT(*)` + `stmt.iterate()` without a surrounding read transaction opened a snapshot TOCTOU where a concurrent commit could yield more rows than `COUNT(*)`, throwing `RangeError: offset is out of bounds`.
3. **Duplicating chunk text across `chunks` and standalone `chunks_fts` bloated the DB (`107 MiB` at `cap = 2`):** Storing `title`, `tags`, `headings`, and `body` in both `chunks` and `chunks_fts` wasted ~40+ MiB, which blocked raising `maxEmbeddedChunksPerDoc` from `2` to `6`.
4. **Creating `readline.createInterface({ input })` before an `await` drops buffered stdin lines:** In `kb-semantic-cli.mjs › batch-bench`, calling `readline.createInterface({ input })` *before* `await syncCorpus(...)` let pre-buffered stdin streams emit lines and EOF while `syncCorpus` awaited, causing `for await (const line of rl)` to hang or miss requests.

## Solution

1. **Skip `node_modules` directories after symlink check in `install-opencode-adapter.ts`:** Added `if (entry.name === "node_modules") continue;` inside `if (entry.isDirectory())` (strictly *after* `entry.isSymbolicLink()` so symlinked `node_modules` remain refused).
2. **Durable cross-connection cache coherency + snapshot read transactions in `store.mjs`:**
   - Persisted a monotonic `meta.write_gen` (`<uuid>:<seq>`) updated inside every `BEGIN IMMEDIATE...COMMIT` mutation transaction; keyed vector-matrix LRU validation on `(dbInode, meta.write_gen, PRAGMA data_version)`.
   - Wrapped `getVectorMatrix()`'s cache-miss metadata + `COUNT(*)` + `stmt.iterate()` read in a single SQLite `BEGIN ... COMMIT` read transaction (guarded by `didBegin = !store.db.isTransaction`) plus a defensive `if (validCount >= rawCount) break;`.
   - Narrowed `openStore()`'s corrupt-DB rebuild to a closed allowlist (`classifyRebuildReason`: `SQLITE_CORRUPT`/`SQLITE_NOTADB`/schema/model/integrity, masking `err.errcode & 0xff` for extended codes like `SQLITE_CORRUPT_VTAB`), never unlinking a healthy DB on transient `SQLITE_BUSY`/`ENOSPC`/`EACCES`, and verified `EEXIST` on rebuild via `O_RDONLY | O_NOFOLLOW | O_NONBLOCK` + `fstatSync().isFile()` + `fchmodSync(0o600)` + `assertContained`.
3. **Slim `SCHEMA_VERSION = 2` + `maxEmbeddedChunksPerDoc = 6` (CTO ruling Option C):** Dropped duplicate text columns from `chunks` (text lives once in `chunks_fts`), streamed `rawBytes` strictly per 64-file batch (`O(batchSize)` RAM), and raised `maxEmbeddedChunksPerDoc` to `6` (`15,270 / 18,301` chunks = `83.4%` embedded). Result: DB shrank from `107 MiB` -> **`87 MiB`** despite `2.29×` more vectors, warm RSS stayed **`211 MiB`**, warm latency hit **`33.1 ms` p50 / `53.4 ms` p95**, and Stage 1 bench passed (`R@5(heavy) = 0.8667`, Wilson 95% CI low `0.8485`, 7/7 `fixture_seeds` at rank `#1`).
4. **Defer `readline.createInterface` until immediately before `for await`:** Moved `rl = readline.createInterface({ input: inputStream, crlfDelay: Infinity })` to right after `await syncCorpus(...)` with `rl?.close()` in `finally`, verified end-to-end with `Readable.from(...)` in `kb-semantic.test.ts`.

## Key Insight

- **In-process caches over SQLite cannot rely on `PRAGMA data_version` alone** because `data_version` resets per connection; pair it with a persisted monotonic `write_gen` inside the DB and wrap multi-statement cache-miss loads (`COUNT(*)` + `stmt.iterate()`) in one `BEGIN..COMMIT` read transaction.
- **Never instantiate `readline.createInterface({ input })` across an `await` boundary before `for await (const line of rl)`** — instantiate it immediately before iterating so piped/buffered stdin never drains before listeners attach.
- **Eliminating redundant column copies in FTS5-backed schemas** buys both smaller disk footprint and >2× higher dense-vector coverage at lower RSS.

## Session Errors

1. **`guards-ruleset` CI failed on `lint-cve-safe-status.py` (`plan.md:25-29: pair-weak`)** — Cited a `sharp` advisory identifier alongside a prohibited safe-status word in the same blank-line-free block. **Recovery:** Replaced wording with `"bumped sharp to >= 0.35.5"` (ADR-322) and re-verified `lint-cve-safe-status: OK` after staging. **Prevention:** Run `python3 -I scripts/lint-cve-safe-status.py` **after `git add`** (it scans git-tracked paths) whenever adding/editing a doc that references any advisory identifier.
2. **`test-bun` CI failed on `@soleur/opencode npm package` (`install-opencode-adapter.ts:141`)** — Adding an isolated package with `node_modules/` under `plugins/soleur/lib/` caused `walkPayloadFiles()` to fail on `.bin/semver` symlinks. **Recovery:** Skipped real `node_modules` directories inside `walkPayloadFiles()` (after the symlink check) and verified `opencode-npm-package.test.ts` 2/2 PASS. **Prevention:** Whenever adding a new isolated package under `plugins/soleur/`, run `bun test plugins/soleur/test/opencode-npm-package.test.ts` locally before pushing.
3. **`kb-semantic.test.ts` assertion failed after `sanitizeFts5Query` reduced `maxTokens` from `32` to `16`** — **Recovery:** Updated test expectation to `16` and added stopword-stripping assertions. **Prevention:** Re-run the owning unit test file immediately after tightening sanitizer limits.
4. **`lint-shell-capture-exit.py --baseline` exited 2 (`expected one argument`)** — Passed `--baseline` flag without a value. **Recovery:** Invoked `python3 scripts/lint-shell-capture-exit.py` directly (`2032 script(s) scanned, 0 new findings`). **Prevention:** Check CLI usage before passing optional flags to repo linters.
5. **Python `re.subn(..., block, src)` unescaped `\n` inside `assert_fixture_dir()` in `kb-semantic-guards.test.sh` (`fixture-dir-operand-assert.test.sh` 70/71)** — String replacement in `re.subn` interprets backslash escapes like `\n`. **Recovery:** Replaced with `lambda _: block` for a byte-exact copy from `test-helpers.sh` (71/71 PASS). **Prevention:** Always pass `lambda _: replacement` to Python `re.sub`/`re.subn` when inserting arbitrary shell/code blocks containing escape sequences.
6. **Fix-Round 1 `scripts/learning-retrieval-bench.test.sh` used undefined `$FAKE_CURL` in `AT5-no-paraphrase` and wrong error literal `stage3_gate FAILED` in `AT5-fullmode-gate`** — **Recovery:** Replaced with `CURL_BIN="$REC"`, `ANTHROPIC_API_KEY="$SYNTH_KEY"`, isolated `$FIXTURE_REPO` copy, and exact `Stage 3 retrieval gate FAILED` match (21/21 PASS). **Prevention:** Run the full owning test script after every test edit and verify positive/negative discriminators explicitly.
7. **`kb-semantic-cli.mjs › batch-bench` created `readline.createInterface` before `await syncCorpus(...)`, hanging buffered-stdin tests** — **Recovery:** Moved `readline.createInterface` to immediately after `await syncCorpus(...)` with `rl?.close()` in `finally`. **Prevention:** Always create `readline.createInterface` immediately before `for await` with zero intervening `await` calls, and exercise CLI stream commands with `Readable.from(...)` in unit tests.
8. **Fix-Round 2 `kb-semantic.test.ts` surrogate-pair boundary test missed slice offsets by 8 UTF-16 code units (`"Heading\n"` prefix) and checked `chunks[0]` (frontmatter) instead of `chunks[1]`/`chunks[2]`** — **Recovery:** Adjusted pad to `"a".repeat(1691)` (`1691 + 8 = 1699`) and explicitly asserted `chunks[1].body.length === 1799` and `chunks[2].body.startsWith("a".repeat(98) + "🚀")`. **Prevention:** When testing boundary-clamping helpers, assert the exact clamped output length/prefix rather than only an invariant that also holds when the helper never ran.

## Tags

category: engineering
module: kb-semantic
