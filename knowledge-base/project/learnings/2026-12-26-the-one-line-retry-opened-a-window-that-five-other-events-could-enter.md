---
title: "A one-line retry opens a waiting window, and five other events can happen inside it"
date: 2026-12-26
category: integration-issues
module: git-data-replication
tags: [supabase-auth, otp-expired, retry, shutdown, erasure, esbuild, review-guards]
related_issues: [14696, 14711, 14712, 14713, 14714, 14715]
related_prs: [14705]
---

# Learning: A one-line retry opens a waiting window, and five other events can happen inside it

## Problem

Two of four short app sessions on 2026-12-25 ended without saving to the shared git-data store. `mintFounderJwt` calls
`generateLink` and then `verifyOtp`. Supabase Auth keeps one sign-in token per user, so a second `generateLink` for the same user
voids the first token and its `verifyOtp` answers `otp_expired`. The session-end save gave up on that first error.

## Solution

- `lib/supabase/tenant.ts`: one shared mint per user and process, one retry with a new link on `otp_expired` after 250 to 750 ms,
  a 20 s deadline for the whole mint, and a check that the token's `sub` is the user it was asked for.
- `server/git-data-replication.ts`: a failed mint is checked again after about 1 s and 4 s before the save fails.
- `test/helpers/fake-gotrue-one-token.ts`: a fake that keeps one live token per user, so the overlap is reproduced without a network.

## Key Insight

The retry was a few lines. Most of the review rounds were about what can happen **while the save waits**. Some of it could
already happen during a save; the wait made it more likely and forced an answer:

1. The process gets SIGTERM or crashes: the save must be marked and paged before it is lost.
2. The workspace is erased or the member removed: a late write puts back what the erasure deleted.
3. A sibling session releases a lease that the waiting save still uses.
4. The deadline passes: an abandoned attempt must not send another link that voids a newer token.
5. The other bundle has its own copy of the module state (the server bundle and `.next/server` load the module twice in one process),
   so a cache or a pending set in a module variable covers only part of the saves. Anchor it on `globalThis` under `Symbol.for`.

Before adding a wait in front of a write, list these five and write one test for each.

## Session Errors

1. **A planning measurement hit Supabase's per-IP verify limit and measured nothing** (forwarded) — Recovery: re-run after a wait.
   **Prevention:** one-off; a probe that gets a 429 is no result.
2. **Three CTO rulings were replaced after reviewers found new code evidence** (forwarded) — Recovery: amended rows in
   `decision-challenges.md`. **Prevention:** give the ruling agent the call sites that run during the window, not only the changed
   function.
3. **CI's `lint-bot-statuses` went red on a spec sentence that read as a human-run infra step** — Recovery: reworded.
   **Prevention:** run `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` before each push. Existing
   enforcement: unwired. The lint is in `lefthook.yml`, but a machine whose `core.hooksPath` points elsewhere never runs lefthook, and
   the pre-push ratchet lane does not include it. Proposal, not applied: add it to `scripts/pre-push-ratchet-lane.sh`.
4. **The first fix-round attestation recorded `unknown` coverage** — Recovery: redone with `--agents-ran` and `--agents-expected`.
   **Prevention:** covered; the script's usage text says both are needed.
5. **The issue-filing hook refused two follow-up issues after they were written** — Recovery: fixed inline. **Prevention:** a fix of at
   most 100 lines and 4 files goes in the PR; measure it before writing the issue.
6. **Five affected-gate runs were stopped because a later commit changed the tree they read** — Recovery: one run on the final tree.
   **Prevention:** start the gate after the last commit of the last round. Bullet added to the review reference.
7. **Stopped gate runs left stray files (`scripts/.h1probe.*.sh`, `AGENTS.test-*.md`) in the tree** — Recovery: deleted by exact name.
   **Prevention:** read `git status --porcelain` after stopping a run and before the next commit.
8. **A review seat's proposed sentence was committed without checking it against the code, and four seats then found it false** —
   Recovery: corrected twice. **Prevention:** check a proposed sentence clause by clause, including the state that existed before the
   event.
9. **Hooks blocked command text that only mentioned a forbidden command** (this file's first draft included) — Recovery: the Write tool,
   `lib/proc.sh list_runs`, and separate calls. **Prevention:** covered; the deny text names the replacement.
