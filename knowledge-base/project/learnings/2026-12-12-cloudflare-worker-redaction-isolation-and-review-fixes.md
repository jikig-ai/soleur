---
title: "Cloudflare Worker Zero-Dep Spike: Linear-Time Redaction, Isolate State, and Test Typechecking"
date: 2026-12-12
category: engineering
tags: [cloudflare-workers, redaction, security, performance, typescript, adr-344, gate-1]
issue: 14038
---

# Learning: Cloudflare Worker Zero-Dep Spike — Linear-Time Redaction, Isolate State, and Test Typechecking

## Problem

During the ADR-344 Gate 1 Cloudflare Strangler feasibility spike (`apps/factory-orchestrator/worker/`, PR `#14050`, `Ref #14038`), an 8-seat independent review panel plus 4-seat fix-round verification uncovered four subtle defect classes common to zero-dependency Cloudflare Worker modules:

1. **Hidden `O(N^2)` in "linear" string scanners:** Replacing a backtracking PEM regex (`[\s\S]{0,8192}?`) with `indexOf("-----END ", headerEnd)` and `indexOf("PRIVATE KEY-----", labelStart)` still scanned to end-of-string on every unmatched `"-----BEGIN "` prefix (`717 ms` on a 250 KB payload).
2. **Per-request state reset on `export default.fetch`:** Calling `createWorkerFetchHandler(env).fetch(request)` inside `export default.fetch` silently created a brand-new `BoundedNonceStore` and callback dedup inbox on every request, nullifying replay protection and deduplication on the real Worker entrypoint while unit tests calling `createWorkerFetchHandler(env)` directly passed.
3. **Detector/redactor drift and multi-token headers:** Sentence-final emails (`"Contact founder@example.com."`) and RFC 7616 `Authorization: Digest username="...", nonce="...", response="..."` slipped past `\S+` or untrimmed trailing-punctuation email scans, while `new RegExp(p.source, ...)` tripped Semgrep `detect-non-literal-regexp`.
4. **Test-file `tsc` blind spot:** `worker/tsconfig.json` sets `"include": ["src"]` to keep the zero-dep `workerd` typecheck clean of `bun:test` types, which masked `TS2305` and closure-narrowing `TS2339` compile errors inside `test/helpers.ts` when run only under Bun's type-erasing test runner.

## Solution

1. **Strict `O(1)` header match + monotonic two-pointer scan:** Bound `matchPemHeader()` to inspect at most 32 label characters (`for (let i = labelStart; i <= Math.min(input.length, labelStart + 32); i++)`), advance a single monotonic `nextEnd` pointer for `-----END ` markers, and enforce a regression test asserting `< 50 ms` on 250 KB of unmatched `"-----BEGIN PRIVATE "` banners.
2. **Hoist isolate-scoped state for `export default`:** Keep `createWorkerFetchHandler(env)` isolated for tests, bind `export default` to a module-scoped `DEFAULT_ISOLATE_STATE`, add a synchronous `inFlightCallbacks` `Set<string>` guard before `await deliverEvent(...)` to close concurrent duplicate-callback TOCTOU races, and test `worker.fetch` sequentially across calls.
3. **Static regex literals in a single-source registry:** Store static `detectRe` (non-global) and `replaceRe` (`/g`) regex literals directly in `SECRET_PATTERNS` (`src/contracts.ts`) — zero `new RegExp(...)` calls, `0` Semgrep findings — share `findNextEmailRange()` (trimming trailing `.`/`-`) between detection and redaction, and match `Authorization: Digest [^\r\n]+` full-line.
4. **Typecheck `test/helpers.ts` explicitly:** Run `tsc --noEmit` on `test/helpers.ts` alongside `tsconfig.json` during verification, and return `Promise<TxOutcome<T>>` directly from promise chains instead of mutating closure-captured `let` variables.

## Key Insight

Linear-time guarantees in security redactors require checking **unmatched** adversarial inputs (not just matched ones), and Worker entrypoints (`export default.fetch`) must always be tested across sequential calls rather than only through test factory helpers.

## Session Errors

1. **Bare repo detached HEAD missing `ADR-344`:** Initial read against bare root `/data/git-repositories/jikig-ai/soleur` missed `ADR-344`. Recovery: read from `origin/main` and work exclusively inside `.worktrees/feat-one-shot-14038-gate1-cf-strangler-spike`.
   **Prevention:** Always create/enter the feature worktree first before reading any repo files (`hr-when-in-a-worktree-never-read-from-bare`).
2. **`FakeR2Bucket.list()` offset cursor skipped items deleted mid-pagination:** Array-index offset shifted after deleting page 1 during Art. 17 purge tests. Recovery: switched to R2-faithful key-based cursor (`key > cursor`).
   **Prevention:** Model paginated storage fakes with lexicographic key cursors rather than numeric offsets whenever callers delete during iteration.
3. **`gitleaks` pre-commit rejected synthetic high-entropy test key (`TEST_DO_SECRET`):** Recovery: replaced with low-entropy clearly synthetic test strings (`"test-hmac-key-01"`).
   **Prevention:** Keep synthetic test secrets obviously low-entropy and dynamically construct realistic secret prefixes via `synthSecret()` (`cq-test-fixtures-synthesized-only`).
4. **`review-scan-gate.sh` failed Semgrep rule-ID parsing when invoked via `~/.gemini/...` path:** Double-dot from `.gemini` broke Semgrep's path-derived rule IDs. Recovery: ran the checked-out repo copy `plugins/soleur/skills/review/scripts/review-scan-gate.sh`.
   **Prevention:** Run the repo-local `plugins/soleur/skills/review/scripts/review-scan-gate.sh` when `CLAUDE_PLUGIN_ROOT` contains a dot-directory segment.
5. **`pipeline-tally.sh` invoked with `bump` instead of `incr`:** Recovery: re-ran with `incr` per script usage output.
   **Prevention:** Use `pipeline-tally.sh incr <dim> [n]` (check `--help` when unsure).
6. **Quadratic `indexOf` in `redactPemBlocksLinear()` / `matchPemHeader()`:** Unbounded `indexOf` on unmatched `-----BEGIN PRIVATE ` markers caused 717 ms CPU spike at 250 KB. Recovery: bounded 32-char `matchPemHeader()` + monotonic `nextEnd` pointer (`5 ms` measured).
   **Prevention:** Add adversarial unmatched-prefix benchmark tests (`250 KB`, `< 50 ms`) alongside matched-prefix tests for every custom linear scanner.
7. **Per-request nonce/dedup store reset in `export default.fetch`:** `export default.fetch` called `createWorkerFetchHandler(env)` per request, resetting replay protection. Recovery: hoisted `DEFAULT_ISOLATE_STATE` and added sequential `worker.fetch` replay tests.
   **Prevention:** Always write a sequential replay/dedup test against `export default.fetch` in addition to unit handler helpers.
8. **`test/helpers.ts` type errors masked by `tsconfig.json` `include: ["src"]`:** `FetcherPort` typo and closure-narrowing `TxOutcome<T>` failed strict `tsc` while passing Bun's type erasure. Recovery: imported `TunnelFetcher`, returned `Promise<TxOutcome<T>>` from `.then()`, and verified `tsc --noEmit` on `test/helpers.ts`.
   **Prevention:** Include a direct `tsc --noEmit` verification check on shared non-`bun:test` helper modules like `test/helpers.ts`.

## Tags

category: engineering
module: apps/factory-orchestrator/worker
