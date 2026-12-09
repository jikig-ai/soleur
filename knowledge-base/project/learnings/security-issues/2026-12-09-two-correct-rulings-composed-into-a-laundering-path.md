---
title: Two correct rulings composed into a laundering path, and a log-line verdict nobody measured
date: 2026-12-09
category: security-issues
module: keyward
tags: [keyward, review, fix-round, state-guard, observability, test-design]
issues: [13799, 13822]
pr: 13809
---

# Learning: two correct rulings composed into a laundering path

## Problem

PR #13809 moved keyward to its dedicated Cloudflare account. Two review fix rounds closed every
round-1 finding, and the round-2 panel still found five P2s. Every one was the round's own defect
class, reintroduced by the code that fixed it:

1. **Composition of two rulings.** E1 said that after a failed re-pin the operator recovers by
   comparing the live ETag "with the off-machine record (re-pin ETag or preflight output)". E2 said
   that preflight's state step always runs and reports the live ETag. Each ruling was right on its
   own. Together they let a preflight whose state check REFUSED publish the foreign ETag as `etag`.
   The recovery text then named that line as a trusted record, so Guard 6 could be bypassed through
   its own recovery instructions. That is the same laundering that D1 had closed.
2. **A read path was judged by a mechanism nobody measured.** The watcher's `keyward_watch_verdict`
   line, which the plan's Step 5 reads from Better Stack, went through the Inngest ctx logger at
   INFO. Review said it would never arrive: the logger is muted on replay, and Vector ships pino only
   at level ≥ 40. Both halves were wrong, and a later fix-round seat refuted them from the code. The
   ProxyLogger mutes only during memoization, so each line prints once per run.
   `app_container_warn_filter` applies the level cut only to lines that parse as JSON and keeps the
   ctx logger's console text; `apps/web-platform/server/inngest/client.ts` passes no `logger:` for
   exactly that reason. The drop class is real for JSON pino below level 40, which is what the three
   earlier occurrences were. The move to a module pino logger at WARN stays, because a test can pin
   one structured row at level 40.
3. **The unit was pinned and the wiring was not.** The errored.tfstate recovery hint was tested only
   where the test passed `infra` itself. Because `infra` defaulted to null, deleting it at the
   deploy call site stayed green.
4. **The test could not tell the bug from the fix.** A whole-listing deadline test whose first page
   never answered gave the same result under a per-page deadline.
5. **The extractor could be satisfied by a comment.** The LEGACY parity extractor read the whole
   line, including a trailing `//` comment.

## Solution

- An off-machine record is ONLY the ETag the machine printed at re-pin, or a preflight line with
  `state.status=pass` AND `state.pinned=true` taken before the change. Preflight now reports a
  refused state's ETag as `liveEtag` and leaves `etag` null, so a refused line cannot pass as a
  record. The `is not the pending ETag` refusal now carries the recovery hint.
- The verdict goes through a module-level `pino({base:{component:"keyward"}}).warn(...)`. A carrier
  test asserts the line arrives at level 40 and that the ctx logger never carries it.
- `applyWithRepin(infra)` takes `infra` as a required parameter. A deployCore-level test makes apply
  write `errored.tfstate` and asserts the recovery text.
- In the deadline test, pages answer at 30 ms under a 50 ms per-request limit with an 80 ms total.
  It asserts fewer than 10 requests and a bound (`<= 80`), not a pinned value.
- `legacy_pairs` strips comments and anchors the whole array literal.

## Key Insight

When a fix round applies two rulings, review their COMPOSITION, not each one alone: ask
"what does output A of ruling 2 become when ruling 1's text names it as an input?" A recovery path
is a guard bypass whose authorization is prose. Every value it tells the operator to trust must
come from a verdict that passed, and the field that carries a refused value must be named
differently (`liveEtag`, not `etag`).

## Session Errors

1. **A hook blocked two plan edits, an Operator Holds rewrite deleted Test Scenarios, and three
   decision rows lacked the ruling prefix** (forwarded from the plan phase). Recovery: reworded,
   restored, prefixed. **Prevention:** after any large plan rewrite, diff the `## ` heading list
   against the previous version before committing.
2. **The local web-platform `tsc` crashed out of memory (exit 134) twice.** Recovery: CI is the gate
   for types, per the user's decision. **Prevention:** on a contended host, scope `tsc` to the
   touched files, or defer to CI at plan time.
3. **`gh issue create` was refused by a hook** (it needs a milestone, a `Mandated-By:` line and a
   literal body-file path). Recovery: added all three, which filed #13822. **Prevention:** the
   hook's refusal names all three, so read the whole message before retrying.
4. **guard-vacuity-floor failed:** a literal heredoc marker in main.test.sh row 79 hid the floor.
   Recovery: built the marker by string concatenation. **Prevention:** in a scanned test file, build
   fixture text that looks like a delimiter from parts.
5. **The SHA substitution in the round-2 brief went wrong.** Recovery: a second `sed` with the
   verified SHAs. **Prevention:** write SHAs into a brief with `git rev-parse` at write time, never
   with a later substitution.
6. **One review seat ended without a report or its WROTE file.** Recovery: resumed it with
   SendMessage. **Prevention:** the lead checks for the WROTE line on every completion, as it did
   here.
7. **The fix rounds reintroduced their own classes (the five P2s above).** Recovery: fix round 3
   plus a 2-seat verification, both clean. **Prevention:** a JSON pino read path below level 40 is now a
   P1 check in `observability-coverage-reviewer.md`; its first wording also flagged ctx-logger lines,
   and the next fix round corrected it after measuring the filter. For ruling composition, the fix-round brief asks
   seats to check every value a recovery message tells the operator to trust against the verdict
   that produced it.

## Tags

category: security-issues
module: keyward
