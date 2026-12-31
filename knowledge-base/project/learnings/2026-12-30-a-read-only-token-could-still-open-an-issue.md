---
title: "A token with only read permissions could still open an issue, and a remedy named one failed condition out of two"
date: 2026-12-30
category: security-issues
module: apps/web-platform/server/cc-github-push.ts, apps/web-platform/server/github-app.ts, scripts/test-affected-kb-consumers.test.sh
issue: 12668
pr: 14988
tags: [github-app, installation-token, least-privilege, probe, agent-text, remedies, ratchet, review]
---

# Learning: what "read-only" did and did not take away (`#12668`)

## Problem

The shell of a web conversation held a write-scoped GitHub installation token. A member's agent could push, merge or start a
workflow with it and pass the Owner-only approval. The decision was to give the shell a read-only token and to keep every write
in the server's own tools.

## Solution

- The shell's token is minted with six permissions, all at `read`, for the connected repository only. The server reads the granted
  scope back from GitHub's reply. If the reply grants more than read access or names another repository, nobody gets that token,
  the server asks GitHub to revoke it, and the session starts without one.
- A probe with the production App measured the token before any code was written
  (`apps/web-platform/scripts/spike/probe-readonly-installation-token.ts`). Every write that was tried on a private repository
  was refused.
- The agent's texts say which writes are refused, why, and which tool does the work instead.

## Key Insight

**A permission map says what you asked for. It does not say what the credential can do.** On a public repository GitHub
accepted a new issue from the read-only token, and also from a token that held `metadata` only. Leaving `issues` out did not change
it. No reading of the permission list shows this. The probe has to try each write that must fail, on a public and on a private
repository, with a wider token as the control where that is safe. The gap is `#15000`.

**When two conditions fail, a remedy for the first one can send the user in a loop.** The push tool needs several conditions. The first version
stopped at the first failed check and named its remedy. An Owner could then switch on Agent web access, which widens the
workspace's boundary, and still have no push, because GitHub had also refused the repository. Rule used now: read all the
conditions that can be read, and name a remedy that costs the user something only when nothing known argues against it.
Settings and the agent must take that answer from one function, or they contradict each other.

## Session Errors

1. **A new baseline row was missing and CI had not shown it yet.** `scripts/lint-legal-registers.sh` got a line that names the new
   counsel-review file. `test-affected-kb-consumers` charges that path to every suite that names the script. — Recovery: one row in
   `scripts/test-affected-kb-consumers.baseline.txt`. — **Prevention:** `ready-run-wait.md` already asks for this suite when "a
   script one names" changes; it now gives this script as the example. Run it at the commit that adds the path, not at ready.
2. **`--write-baseline` was cut off at 580 s on a loaded host.** The file was unchanged. — Recovery: the row was added in sort order and the suite run
   detached. — **Prevention:** start that suite detached from the start; it needs more than the 600 s Bash limit when the load is above 20.
3. **An optional wording fix after the verification pass.** It was one log string, but it would have started a full review
   round and a new legal read. — Recovery: reverted; the finding stays recorded as not fixed. — **Prevention:** the fix-round cap
   script says "escalate" before the edit; ask it first.
4. **A mutant survived once.** "A 401 sends the Owner to GitHub" stayed green. — Recovery: an assertion was added, then the mutant
   went red. — **Prevention:** one negative assertion for each wrong remedy, not only a check of the right one.
5. **The mutation battery and one browser test failed under load** (load average 20 to 68). — Recovery: the browser test passed three times out of three alone; the battery is
   left to CI. — **Prevention:** compare the failed layer with the diff before changing a test (`qa/SKILL.md`, `#5009`).
6. **The push helper gave up after 60 s.** — Recovery: secret scan, then a plain push with a longer limit. — **Prevention:**
   none new; the helper prints the commands.
7. **Hooks refused commands several times** (secret scan of a command that could not be parsed, an issue body without its required lines). — Recovery:
   short commands with literal paths. — **Prevention:** already hook-enforced.
8. **One export census went red after a helper was exported.** — Recovery: the new name was added to the expected list. —
   **Prevention:** already covered by the census test.

## Related

- [2026-12-30-i-removed-a-check-because-its-value-had-one-sender.md](2026-12-30-i-removed-a-check-because-its-value-had-one-sender.md)
- [2026-12-28-every-corrected-limit-sentence-was-untrue-again-until-it-stopped-counting.md](2026-12-28-every-corrected-limit-sentence-was-untrue-again-until-it-stopped-counting.md)
- ADR-309, amendment of 2026-12-30
