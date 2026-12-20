---
title: A degraded identity read must not read as "no identity"
date: 2026-12-17
category: security-issues
module: apps/web-platform (repo connect, GitHub login resolution)
tags: [silent-fallback, supabase, gotrue, error-return-vs-throw, nullish-coalescing, review-panel, public-repo-hygiene]
pr: 14329
---

# Learning: a degraded identity read must not read as "no identity"

## Problem

`POST /api/repo/install` was changed to require a verified GitHub login before it registers an installation. A caller with no login now gets 403 `github_identity_required`, and the connect-repo page sends them through GitHub sign-in.

The review panel found that three different degraded reads all produced that same "no login" result:

1. A failed `users.github_username` read. The `{ data }` destructure dropped `error`, so a database fault became `github_username: undefined`.
2. A failed GoTrue `auth.admin.getUserById`. The shared `resolveGithubLogin` logs the failure and returns null, so an outage for a GitHub-linked user (with no stored fallback) read as "never linked".
3. A missing `users` row, which `handle_new_user` (mig 112) makes impossible for a real user. It is a broken invariant, not an unlinked user.

In each case the route still failed closed (no write). But it told a linked user to connect GitHub again, sent nothing to Sentry, and the client cleared a pending "Start Fresh" create as part of the identity-refusal branch.

## Solution

`resolveGithubLoginForUser(service, userId, feature)` in `server/github-login.ts` returns a union:

- `{ ok: false }`: the `users` read errored (including PGRST116), or GoTrue failed with no stored login to fall back on. Each case goes to `reportSilentFallback` and the route answers 500 with no `code`.
- `{ ok: true, login: null }`: the user verifiably has no GitHub login. The route answers 403 with the identity code.
- `{ ok: true, login }`: the provider identity first, then the stored login.

The shared `resolveGithubLogin` keeps its behavior for its other four callers. Consolidating them is tracked in #14333.

## Key insights

- **Fixture the production shape of a failure, not the convenient one.** supabase-js returns `{ error }` and does not throw. The first test drove only `getUserById` *throwing*, so the error-*return* path (the one production hits) went untested until a fix-round mutation seat showed `failed: false` survived.
- **`??` is not a drop-in for `if (!x)`.** A refactor turned `if (!githubLogin) githubLogin = stored` into `provider.login ?? stored`. That silently stopped falling back on `""`, and it did so for every caller of a shared helper. Parse at the boundary (`typeof raw === "string" && raw ? raw : undefined`) and keep `||` where the old code meant "falsy".
- **The bucket an error lands in decides the copy the user sees.** "Fail closed" is necessary but not sufficient. A refusal that names the wrong cause (identity vs outage) sends the user into a loop, and on the client it can also clear state that belongs to a different recovery path.

## Session Errors

1. **The first panel was spawned at 8 seats with 5 lenses folded into them, where the class and tier called for 13 seats.** Recovery: spawned the 5 missing seats against the fix head. The pattern-recognition seat found the GoTrue P2 that no folded lens had raised. **Prevention:** review/SKILL.md already says to decide the agent set once and spawn it complete. Folding lenses is not one of the sanctioned substitutions (structural-enumeration seat, shellcheck seat).
2. **The affected-test gate hit its 2400 s budget at load ~23:** one suite was KILLED, seven were UNACCOUNTED, and the verdict was `failed-before-budget`. Recovery: ran `vitest related` on the changed sources (150 files, 2070+ tests green) and did not count the gate as a pass. **Prevention:** treat `AFFECTED_GATE_BUDGET_EXPIRED` as no evidence, and run the stack's own related-test selector for the changed files.
3. **The issue-filing hook refused three times:** no `--milestone` or filing exit; then a `$VAR` in `--body-file`; then a `User-Impact:` value with no taxonomy word ("routes" is plural; the taxonomy matches `route`). Recovery: literal absolute path, `Post-MVP / Later`, and "page"/"route" in the impact line. **Prevention:** read `.claude/hooks/lib/user-surface-taxonomy.txt` before writing `User-Impact:`.
4. **The unpushed-commit gate refused a `gh api -X PATCH`** (an advisory edit, not a merge) while local commits were unpushed. Recovery: secret scan, push, retry. **Prevention:** push review-fix commits before any mutating `gh` call.
5. **A Python splice cut an old test at the first inner `});`** (`"  });\n"` also matches the end of `"    });\n"`), which left a fragment and broke the vitest transform. Recovery: removed the fragment. **Prevention:** anchor splice ends on a unique sentinel such as the next `test(` line, never on a closing-brace substring.
6. **The `??` fallback drift** described above (caught by the fix-round performance, TypeScript and data-integrity seats). **Prevention:** the typescript-node review checklist bullet added by this learning.
7. **Only the GoTrue throw path was tested, not the error-return path** (caught by the fix-round test-design seat). **Prevention:** see the key insights above.
8. **A review-trailer `--summary` carried non-public security detail** in a commit message on a public repo. It was caught before push, the two unpushed trailer commits were soft-reset, and the trailers were re-emitted with neutral wording. **Prevention:** the review/SKILL.md trailer-step bullet added by this learning.
9. **`.maybeSingle()` was chosen for the `users` read on an unverified assumption** that a missing row is a normal "no login" state. The data-integrity seat cited mig 112, and it was reverted to `.single()` with a 500. **Prevention:** check the row-creation invariant (trigger or migration) before deciding whether "row missing" is a state or a fault.
10. Forwarded from earlier in the session (before compaction):
    - The technical-ruling gate failed on non-normalized rows; fixed by normalizing them and adding a C3c CTO ruling.
    - Hotfix test mocks were outdated (10 failures, then 1).
    - `tsc` ran out of memory without `NODE_OPTIONS=--max-old-space-size=8192`.
    - The GitHub App private key lives in Doppler `soleur-github-app/prd`, not `soleur/prd`.
    - `pipeline-tally.sh show` returned `missing-file` until `init` was run.

    **Prevention:** each was resolved in place. The tsc heap flag and the Doppler config split are recurring and are already captured in existing learnings and runbooks.

## Tags

category: security-issues
module: apps/web-platform/server/github-login.ts
