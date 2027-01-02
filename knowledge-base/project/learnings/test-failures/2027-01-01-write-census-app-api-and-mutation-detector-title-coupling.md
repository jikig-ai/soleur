---
title: Write-census app/api classification, mutation-detector title coupling, and linear-time token scanning
date: 2027-01-01
category: test-failures
module: apps/web-platform/test/helpers/github-write-scan.ts
issue: 14893
pr: 15127
tags: [write-census, mutation-testing, codeql, redos, nextjs-app-api, review-fix-round]
---

# Learning: Write-census `app/api` classification, mutation-detector title coupling, and linear-time token scanning

## Problem

During Fix Rounds 1–2 on PR #15127 (Phase 3 merge tool and merge card behind `merge-tool`), four subtle defects surfaced inside review-fix commits themselves:

1. **Server route handlers classified as browser code (`FQ-1` / `SE-F1`)**: `github-write-scan.ts` exempted leading-`/` `method` writes when `browser = !/(^|\/)server\//.test(file)`. In Next.js App Router, `app/api/**/route.ts` runs on the server and already holds live GitHub writes (`PERSON`/`CLIENT` census tables), so planting `ghFetch("/repos/a/b/pulls/1/merge", { method: "PUT" })` under `app/api/` returned `[]` and passed the census green.
2. **Header contract vs AST implementation drift (`SE-F1`)**: The scanner header claimed `` `a["b"]` reads like `a.b` `` while rule 2 only checked `ts.isIdentifier(n)` (skipping `ElementAccessExpression` for `api["githubApiPost"]`), and rule 7 only matched bare `"gh"` in `arguments[0]`.
3. **Renaming a test title broke a mutation-battery detector (`TD-12`)**: Tightening the two-ruleset bypass test in `github-merge-state.test.ts` renamed `it("the App may skip the second of two rulesets (an organisation's): refused", ...)` to `"the App may skip either of two rulesets..."`, breaking the substring detector for `G3-12b-only-the-first-ruleset-is-asked` in `approval-guard1-mutation.test.sh` (0 matches -> control failure on all 3 CI mutation shards).
4. **Backtracking regex flagged by CodeQL (`js/polynomial-redos`)**: Widening `GH_COMMAND` with `(?:-\S+(?:\s+\S+)?\s+)*` introduced exponential backtracking on repeated `-!` tokens because `\S+` matched both flags and flag values.

## Solution

- Excluded `app/api/` alongside `server/` in `github-write-scan.ts` (`!/(^|\/)(server|app\/api)\//.test(...)`), added `ElementAccessExpression` handling for `WRITERS` via `recordWriter`, added `BindingElement` + `ImportSpecifier` handling in `identifiersIn`, pinned `enableAutoMergeSquash` in `WRAPPERS`, and added planted tests for every new spelling including `app/api/x/route.ts`.
- Restored the exact `G3-12b` test title in `github-merge-state.test.ts` while retaining both forward and reversed ruleset bypass assertions, and proved `G3-12b-only-the-first-ruleset-is-asked` kills with 696/696 control checks green.
- Replaced `GH_COMMAND` with a linear-time token splitter `isGhToken` (`s.split(/[\s;&|(]+/)`) that handles bare `gh`, full paths (`/(^|\/)gh$/`), boolean and value flags before subcommands, and `argv` arrays with zero nested regex quantifiers.

## Key Insight

- **In Next.js App Router, server-only guards must include `app/api/` alongside `server/`** — negating `/server\//` misclassifies Route Handlers as browser code.
- **Any test file referenced by a mutation battery (`approval-guard1-mutation.test.sh`) has title-coupled detectors** — grep the battery before renaming any `it(...)` description, and run `--only <row>` when touching a detector test.
- **Prefer simple token loops over nested-quantifier regexes** when scanning command strings; CodeQL catches polynomial/exponential backtracking immediately, and token loops are both clearer and strictly linear.

## Session Errors

| # | Error | Recurring? | Disposition |
|---|---|---|---|
| 1 | `logNotOffered` in `server/approval/ops.ts` logged raw `userId`, failing `quality-advisory` (`userid-bypass-lint`) | recurring (covered by CI `userid-bypass-lint`) | fixed inline in `fe958ad25a` |
| 2 | `github-write-scan.ts` treated `app/api/**` as browser code and missed `api["githubApiPost"]` / `gh` path & flag forms | recurring (covered by planted tests in `census-github-writes.test.ts`) | fixed inline in `ce0fc2f40b` |
| 3 | Renaming the two-ruleset test title in `github-merge-state.test.ts` broke `G3-12b` detector substring in `approval-guard1-mutation.test.sh` | recurring (covered by `approval-guard1-mutation.test.sh` control check) | fixed inline in `02bf05a1d7` |
| 4 | `GH_COMMAND` nested quantifier regex triggered CodeQL high-severity ReDoS alert | recurring (covered by CodeQL) | fixed inline via linear-time `isGhToken` |
| 5 | Untracked stray diff file `24` (656 KB) left in worktree root during review | one-off | removed; `git status` verified clean |
| 6 | Plugin `review-scan-gate.sh` hit transient semgrep `rc=2` on `02bf05a1d7` | one-off | recovered via `ulimit -S -s unlimited` retry (`ok findings=0`) |
| 7 | Local Playwright `nav-states` hit `EADDRINUSE :::54399` from sibling host session | one-off (host port contention) | CI containerized `e2e` job verified green |

- **Raw `userId` in `logNotOffered`** — Recovery: dropped raw `userId` so `logNotOffered` matches `logApprovalMarker` (non-PII ids only) and updated `gate-flow.test.ts`. **Prevention:** `quality-advisory` (`userid-bypass-lint`) already gates every PR; mirror `logApprovalMarker` fields when adding warn-level approval logs.
- **`app/api/**` classified as browser code and bracket/flag misses in `github-write-scan.ts`** — Recovery: updated `browser` check to exclude `app/api/`, handled `ElementAccessExpression` for `WRITERS`, added `isGhToken`, and added planted tests for every spelling. **Prevention:** whenever writing a browser-vs-server path predicate in `apps/web-platform/`, always pair `server/` with `app/api/` and plant a route-handler fixture.
- **Test title rename broke `G3-12b` mutation detector** — Recovery: restored the exact `it(...)` title while keeping the reversed-order assertion, and verified `--only G3-12b-only-the-first-ruleset-is-asked` (696/696 control checks green). **Prevention:** before editing a test title in a mutation-guarded file, grep `test/*mutation*.test.sh` for the title substring.
- **CodeQL ReDoS on `GH_COMMAND` nested quantifier** — Recovery: replaced regex with linear-time `isGhToken` token scan. **Prevention:** avoid nested repetition quantifiers (`(?:...(?:\s+\S+)?\s+)*`) in scanner regexes; use `.split()` + Set lookup.
- **Stray untracked file `24` in worktree root** — Recovery: deleted before commit. **Prevention:** check `git status --short` before every commit and token sweep.
- **Transient semgrep `rc=2` on plugin `review-scan-gate.sh`** — Recovery: re-ran with `ulimit -S -s unlimited` (`SOLEUR_REVIEW_SCAN_GATE ok files=3 rules=225 findings=0`). **Prevention:** already documented in `review-scan-gate.sh` `next:` hint (#10082).
- **Local Playwright `EADDRINUSE :::54399`** — Recovery: relied on containerized CI `e2e` job per `qa/SKILL.md` #5009 discriminator. **Prevention:** none needed; CI `e2e` runs in an isolated container.

## Tags

category: test-failures
module: apps/web-platform/test/helpers/github-write-scan.ts
