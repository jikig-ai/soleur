---
title: "My correction notes gave the day I worked, not the day the change reached main, and a setting is not a running state"
date: 2026-12-31
category: workflow-issues
module: knowledge-base/engineering/architecture/decisions, apps/web-platform/test/helpers/expected-sandbox-deny.ts, plugins/soleur/skills/postmerge
issue: 12668
pr: 15051
tags: [adr, dates, review, deny-list, postmerge, agents, rate-limit]
---

# Learning: correcting old texts needs the same evidence as new claims (`#12668`, `#15051`)

## Problem

After `#14988` merged, a small pull request corrected old sentences and replaced six hand-written lists of hidden variable names in the
tests with one. The correcting sentences were wrong three times, twice in the first version and once in the fix for it:

- Notes in ADR-272 said "2026-12-30", the day of the work. The change reached `main` on 2026-12-31. The OpenAI key named in the same note had
  been hidden since 2026-12-15, by another pull request (`#14165`, for issue `#14177`).
- One note said that the other service tokens "stay readable". They are hidden while a session's Agent web access is running.
- The fix for that said "with Agent web access **on**". The setting can be on while the gateway failed to start, and then the
  tokens are readable. The Article 30 register had corrected exactly this claim in November (`#12197`).

## Solution

- Take each date from the commit on `main` (`git log -1 --format=%cI <sha>`), one date per name, not one date for the note.
- Name the state that the code reads (`allowWebEgress: args.webEgress !== undefined`), not the setting that asks for it.
- Shorten instead of adding: the last version states two facts and links ADR-278 for the rest. Every detail that was cut had caused a finding.
- One helper, `expectedBaselineDeny()`, holds the expected list. `GITHUB_TOKEN` is written there as a literal, so that removing it from the product
  turns all six suites red. Two of them had to be proven outside the review agent's restricted shell: one skips itself without the
  real sandbox, the other could not run there at all.

## Key Insight

**A correction reads as settled, so nobody checks it again.** Before you correct a claim, search the other records for the same claim: another
one may have corrected it already, with better words.

## Session Errors

1. **Wrong dates and a wrong pull request in the notes.** — Recovery: dates from the commits. — **Prevention:** the first solution bullet above.
2. **"On" written for "running".** — Recovery: three places reworded. — **Prevention:** search the register and the ADRs for the setting's name
   before you write about it.
3. **A review agent hung for 12 minutes after its shell command had ended.** — Recovery: stopped it and sent it a message; it went on with its context and
   finished in two minutes. — **Prevention:** when one agent is much slower than the others, compare the time of its last transcript line with
   the process list.
4. **An empty Sentry answer looked like "never happened".** The events existed; a search by message found them. — Recovery: a control query. —
   **Prevention:** run a query that must return rows before you read an empty one as an answer.
5. **A 502 on a production page looked like a regression.** It was the test account: its repository is a placeholder without a GitHub installation, and the board
   answers 502 for that on purpose. — Recovery: compared the code before and after, and read the seed script. — **Prevention:** a row in
   `postmerge/references/graceful-degradation.md`.
6. **Ten test files failed at a load of 95.** A full test run and a type check ran together. — Recovery: the same files passed with
   `--maxWorkers=3`. — **Prevention:** run the affected files with few workers while other sessions work.
7. **The hourly REST limit of GitHub ran out while polling.** All sessions share it. — Recovery: one small GraphQL query every two minutes. —
   **Prevention:** poll the merge queue with GraphQL.

## Related

- [2026-12-30-a-read-only-token-could-still-open-an-issue.md](2026-12-30-a-read-only-token-could-still-open-an-issue.md)
- [2026-12-28-every-corrected-limit-sentence-was-untrue-again-until-it-stopped-counting.md](2026-12-28-every-corrected-limit-sentence-was-untrue-again-until-it-stopped-counting.md)
