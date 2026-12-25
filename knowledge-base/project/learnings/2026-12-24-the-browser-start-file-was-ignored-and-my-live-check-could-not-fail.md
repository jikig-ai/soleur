---
title: The browser start file was ignored without a word, and my live check for it could not fail
date: 2026-12-24
category: integration-issues
tags: [sentry, turbopack, nextjs, observability, hydration, post-merge-check, scrubbing, fix-regression]
module: apps/web-platform
problem_type: integration_issue
severity: high
synced_to: [plan, postmerge]
---

# Learning: The browser start file was ignored without a word, and my live check for it could not fail

PR #14646 for issue #14616.

## Problem

Production sent no browser errors, probably since the move to Next 16. The Sentry start sat in `sentry.client.config.ts`.
Only Sentry's webpack plugin reads that file, and Next 16 builds with Turbopack, which ignores it without a warning. The
file existed, its unit tests passed, and the DSN was set.

## Solution

- The start moved to `instrumentation-client.ts`, which Next itself loads on every page.
- The image build looks for this build's DSN, version and SHA in the scripts that every page loads
  (`scripts/assert-browser-sentry-start.sh`). It was red before the move and green after it.
- Two test files read whole outgoing envelopes from the real browser SDK, so a change in what leaves the browser fails a
  test.
- One local production build, opened in headless Chromium, showed the result before the merge: the page hydrates, a visitor
  sends nothing, a planted error sends one cleaned event, a probe sends one transaction.

## Key Insight

**A config file proves nothing about the program that is supposed to read it.** Check the output (the built scripts, the
envelope on the wire), not the source.

**A live check has to be able to fail.** The plan's step after the deploy said: "typing into the email field works, which
shows that it hydrated". The form comes from the server as HTML, so typing works on a page whose scripts never ran. The
sentence passed the plan review, the deepening pass and several review rounds. One seat of the last panel ran it with the script
removed, and the check still passed. What does differ: after typing, `getAttribute("value")` of a controlled input equals the text only
when React runs.

**The rows of a clean-up test share a shape that you do not see.** `dropElements` had four rows, and all four put a word
before the element. The real SDK writes an element as the whole value of a field. The next fix passed all four
and let a label through as soon as the text started with the element. Seven of eleven seats found it by trying the match
at the start, at the end, alone and cut off. Those four positions belong in the first version of such a table.

## How to repeat the local browser check

`next build` and `next start` with `NEXT_DIST_DIR=.next/smoke` and `env -i`, so that no real value is present. The app
refuses placeholder hosts in production, so the Supabase address needs 20 characters before `.supabase.co`, and the
anon key needs a made-up JWT whose `ref` is the same 20 characters. Answer or stop every `https://` request in the browser
context. `next build` with its own `distDir` adds two lines to `tsconfig.json`: restore the file afterwards.

## Session Errors

1. **The fix for a review finding let a label through that the old code had removed.** Recovery: everything after the start
   of an element with a quote is dropped. Prevention: a clean-up table has rows with the match at the start, at the end,
   alone and cut off.
2. **A step after the deploy that could not fail.** Recovery: it reads the attribute that only React writes. Prevention:
   the bullet on live checks in `plan-sharp-edges.md`.
3. **A review seat ran `rm -rf /var/tmp/none`, a path it had written by mistake, without looking whether it existed
   before.** Recovery: none possible, recorded in `session-state.md`. Prevention: seats remove only the path that
   `soleur-sandbox.sh` printed, as their brief says.
4. **Issue filings were refused several times** because the impact line named no page or document, or the body file was
   not complete yet. Recovery: corrected bodies. Prevention: covered by the filing hook, whose message names the fix.
5. **`gate-or-skip.sh --token-only` and `seat-guard-preflight.sh` without `--loaded-root`** were called with wrong
   arguments. Recovery: read the usage text. Prevention: one-off; both scripts fail loudly.
6. **One push of a documentation commit went out without the scan script before it.** Recovery: the commit hook had
   scanned the commit, and the script runs over the whole branch before the next push. Prevention: one-off; run `prepush-secret-scan.sh` in the
   same call as every push.
7. **The first local browser check failed**, because the app refuses placeholder addresses in production. Recovery: values
   of the right shape. Prevention: the recipe above.
8. **The first live checks after the deploy ran before the second web server was confirmed on the new build.** The start
   check printed `missing`, and a visitor page was dead: two script files answered 404. `DEPLOY=success` from
   `deploy-arm.sh` covers the first server only. Recovery: both checks passed when run again after `verify-peer-deploy`.
   Prevention: the wait for the second server in `postmerge` Phase 3. The gap itself is #14674.
9. **The first draft of the recovery section said that Sentry had accepted a report.** The probe had sent a page-load
   trace, and no error was sent. Recovery: the section names the trace and says what is not yet shown live. Prevention:
   read the item type in the recorded request before writing what was proved.
10. **The new wait was first written into `postmerge` Phase 5, but the check that had failed runs in Phase 3.** Recovery:
    the review found it and the wait moved. Prevention: put a new wait before the first step that needs it, not beside
    the step where the failure was noticed.
11. **A commit that made `postmerge` too long was pushed**, because the size check ran in the same call as the commit and
    its failure stopped nothing. Recovery: a shorter text. Prevention: join the size check and the commit with `&&`.
12. **Filing the follow-up issue was refused twice**: the body file did not exist yet, and then the size line held a
    guess. Recovery: the body was written first, and the guess was replaced by the rule that asks for the filing.
    Prevention: give a size only when it was measured.
