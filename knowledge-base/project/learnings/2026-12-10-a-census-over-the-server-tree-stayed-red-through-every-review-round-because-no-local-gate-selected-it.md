---
title: A census over the server tree stayed red through every review round because no local gate selected it
date: 2026-12-10
category: test-failures
module: credential-broker
tags: [review, fix-round, ci, affected-tests, census, refuse-only, cache]
issues: [11637, 13848, 13887, 13898]
---

# Learning: a census over the server tree stayed red through every review round because no local gate selected it

## Problem

PR #13848 (credential broker PR-3b1) went through a 14-seat panel, a 13-seat fix round and a verification
seat. Every local suite those rounds ran was green. CI's `deploy-script-tests (2/4)` was red the whole time:
`apps/web-platform/infra/cron-egress-firewall.test.sh` has a server census (#13170) that forbids
`codeload` anywhere under `apps/web-platform/server/` except the one permitted literal in
`server/credential-broker/inject-hosts.ts`, and the core named a route `codeload-read`, a constant
`CODELOAD_HOST` and wrote "codeload" in three comments. The check was red at the panel SHA (e3e5bfe31),
at e3521bb373 and at 0dcfd324d7, and surfaced only when the CI watch after the verification pass read it.

Three more defects of the same family, "a fix round introduces a defect that its own gates cannot see",
landed in the same session:

1. A fix (`decodePercent` keeping a decoded U+FEFF) narrowed a refusal: `_meth%EF%BB%BFod=DELETE` stopped
   being refused as a method override. Only the CLO's re-screen of the fix diff against "a change may only
   refuse more" caught it. The first remedy (strip invisible characters, then test) would have narrowed a
   different spelling (`%E2%80%8Bmethod=PUT`); the fix that holds reads BOTH the raw and the stripped name.
2. Moving `diskReader` into a shared module moved its CodeQL `js/file-system-race` alert with it, and a new
   `?? [, a, ""]` tripped `no-sparse-arrays`; eslint is not installed in the worktree, so lint-webplat was
   first run by CI.
3. A per-entry cache bounded at 4,096 entries, with one walk budget shared by every update of a push, cached
   entry by entry until full. A push crossing the bound was partly cached, so a retry walked its misses with
   more budget and could compute a different `fast_forward`, miss its own approval hash. The CTO ruling that
   rejected eviction for exactly this reason (T5) had missed that the fill itself was partial.

## Solution

- Renamed the identifiers (`ARCHIVE_HOST`, `archive-read`) and comments; the census guard is unchanged
  (430/430). Filed #13898: `test-all --affected` selects the infra runner only for diffs under
  `apps/web-platform/infra/` or the apply workflow, never for a `server/`-only diff, although a registered
  infra suite reads `server/`.
- `isMethodOverrideQuery` checks the raw and the invisible-stripped name, so the change can only refuse more;
  a mutation row proves the strip-only variant reds.
- `diskReader` reads once in a try (ENOENT/EISDIR/ENOTDIR as no file); `byRowId` without sparse arrays.
- `cacheWholePush(cache, entries, max)`: a push's values are cached all together or not at all.

## Key Insight

A local gate set chosen by file paths quantifies over the suites that live near the change, while the
property at risk belongs to the suites that READ the changed tree. Before spawning any review or fix-round
seat, read every red check at the head being reviewed (`gh pr checks <PR>`), not only mergeability; a red
check that predates the round is the round's first finding, and a seat cannot report what no command it
runs selects. For fix diffs on a refuse-only surface, re-screen the FIX diff (not the PR) against "refuses
at least everything it refused before", with the old and new decoder run side by side on the spellings the
change touches.

## Session Errors

1. **`gh issue create` refused three times by the filing hook** (pre-compaction: body file written in the same command; body without `User-Impact:`/`Mandated-By:`; this segment: no `--milestone`, then a heredoc body in the same blocked command so the file never existed). Recovery: write the body with the Write tool in its own step, then file with `--milestone "Post-MVP / Later"`. **Prevention:** write the body file first as its own tool call, and always pass `--milestone` plus a `User-Impact:` or `Mandated-By:` line; a blocked command runs none of its parts, including the heredoc.
2. **The cron-egress-firewall server census was red from the panel SHA through three rounds.** Recovery: renamed the identifiers in 5c0238a8e1. **Prevention:** read `gh pr checks` reds at the reviewed head before spawning seats (routed to the review fix-round reference); #13898 makes `--affected` select infra suites that read `server/`.
3. **A fix narrowed a refusal (`decodePercent` U+FEFF) and its first remedy would have narrowed another spelling.** Recovery: read both raw and stripped forms. **Prevention:** on a refuse-only surface, run the old and new predicate side by side over the touched spellings before committing a fix; CLO re-screens fix diffs (C2).
4. **lint-webplat and CodeQL went red on fix-round code that no local gate checked** (eslint absent in the worktree; a moved helper carries its alert). Recovery: fixed in 9b56a10f8a. **Prevention:** when eslint is not installed locally, treat lint-webplat as unmeasured and read it in CI before the verification seat signs off; when moving a helper, grep open code-scanning alerts on its old location.
5. **A cache bounded per entry was filled per entry under a per-push shared budget** (partial fill). Recovery: `cacheWholePush`. **Prevention:** when a cached value depends on a budget shared across a group, bound and fill the cache per group.
6. **F1 left three red rows after the first fix pass** (pre-compaction: census flagged long prompt literals; reason census lacked `body-shape`). Recovery: skip strings over `MAX_HOST_CHARS`; `CORE_ONLY` list pinned by a direct row. **Prevention:** run the repo-wide guard files after any census change, not only the unit file under edit.
7. **G1-K9 mutation anchor went stale after the zero-key change; A-5 flagged two test files** (pre-compaction). Recovery: refreshed the anchor, added G1-K10; admitted both files by name (CLO L1). **Prevention:** run `approval-guard1-mutation.test.sh --check-anchors` after every edit to `server/approval/` (seconds, no test run).
8. **`approval-guard1-mutation.test.sh --only` voided twice** (temp dir vanished; a 16 s vitest timeout at load 29 in an unchanged file). Recovery: left to the CI battery, disclosed. **Prevention:** one-off under host load; `--check-anchors` is the local signal.
9. **A generated tsconfig was malformed by shell quoting** (`include` built with sed over quoted paths). Recovery: built it with `json.dump`. **Prevention:** generate JSON with a JSON library, never by string interpolation.
10. **`test-all --affected` was cut off by my own 50-minute `timeout`, and an unrelated leaf (`scratch-residue` / ship-unpushed) timed out under load.** Recovery: disclosed in the trailer; CI's battery runs at ready. **Prevention:** run `--affected` in the background without an outer timeout shorter than the runner's own budget.
11. **Tool-usage friction** (pre-compaction): cwd resets after a scratchpad `cd`; `run-health-emit.sh` needs `--run-dir --phase --status`; `completion-floor.sh` takes phase names. **Prevention:** absolute paths only; one-off.
12. **Disjoint-file split blocked one fix item** (the header normalizer needed a re-export in the other agent's file). Recovery: the agent shipped a checked patch; the orchestrator applied it after both finished. **Prevention:** when splitting fix agents by file, list cross-file items to the orchestrator up front.

## Tags
category: test-failures
module: credential-broker
