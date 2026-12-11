---
title: Every fix I made to the alias check was tested against exactly one byte
date: 2026-12-10
category: logic-errors
module: .github/actions/infra-credentials (r2_aliased, dtf_aliased), runbooks/infra-credential-tiers-8209 (R2 alias sweep, verify recipe)
tags: [infra-credentials, alias-check, normalisation, mutation-testing, revoke, append-only, review-cap]
issue: 13623
pr: 13909
---

# Learning: every fix I made to the alias check was tested against exactly one byte

## Problem

PR #13909 removed the R2-O4-window `r2_broad_copies` field and the `r2_broad_copy_differs`
warning, added a names-only `r2_broad_copy_present` warning, and widened the R2 copy rule to
"any key whose ASCII-upper-cased name contains `CF_API_TOKEN_R2`" (CTO ruling Q7). Review ran
five panels, which is the owner's cap for this PR. Three defects kept surfacing, each one a
fix that patched the instance in front of it rather than the class:

1. **The compared value was not the exported value.** The alias checks compared raw JSON
   strings, but the export reads each value with `v="$(… jq -r …)"`, which strips every
   trailing newline. So a stemless key holding `tok\n` was not refused, and was then exported
   byte-equal to `tok`. The same blind spot had existed in `dtf_aliased` since #13626. The
   round-4 fix (`sub("\n+$"; "")` on both sides) was correct, but every new fixture carried
   exactly ONE `"\n"`. Narrowing the regex to `"\n$"` therefore stayed green at all four
   sites. Four of the final panel's eight seats found it independently.
2. **The revoke rule was vacuous when its comparison side could not be read.** Round 4 wrote
   "revoke when the copy is active AND its id differs from every live isolated token's id".
   A Cloudflare ROLL keeps the token id and changes the value. After a roll, the isolated
   value is stale, its verify prints `success=false`, and there is no live id to compare
   with. "Differs from every live id" is then true of the empty set, and the rule revokes the
   only working token. The same round's shape guard also refused the trailing newline that
   the round had just made harmless, so the procedure dead-ended exactly on its own new case.
3. **A dated amendment written by another PR was edited in place.** Fix round 1 inserted a
   parenthetical into #13788's dated 2026-12-08 sentence. Fix round 2 did the same to a #13873
   dated note. Round 3 restored the #13873 note. The #13788 insert survived until the
   escalated panel (panel 4). No fix brief had asked "is every dated sentence from another PR
   byte-identical to `origin/main`?".

## Solution

- **Loader.** Normalise both sides of each alias check exactly the way the export reads
  values (`map(sub("\n+$"; "") | select(. != ""))`, normalising before the empty filter).
  Then pin each property with a fixture that only the correct code satisfies:
  - `"\n\n"` in one world per check (mutant nl5: `\n+$` → `\n$`);
  - a stem key holding only `"\n"` beside an unrelated empty key (mutant ord1: filter, then
    normalise);
  - `DOPPLER_TOKEN_TF: "\n"` beside an empty key (mutant ord2);
  - a not-opted-in stem copy with a trailing newline beside a stemless key without one
    (row r2.13 `stem-nl`).
- **Runbook verify recipe.** Read the value through `$(printf "%s" "$KEY")`, which strips
  trailing newlines as the export does and keeps the value off argv.
- **Revoke rule.** Order the remedy as follows:
  1. Verify both isolated tokens. If either has no `success=true status=active` line with an
     id, STOP: repair the loader's own source first and revoke nothing.
  2. Only then classify the copy:
     - id equal to a live id → delete the key and rotate that token;
     - id differs → confirm it is an R2 token, then revoke;
     - `success=false` on both endpoints → delete the key (or rename it);
     - `no-read` → stop and rerun.
- **Dated text.** Restore #13788's sentence byte-identical and put the gloss in a separate
  `*Dated note, 2026-12-10 (#13909): …*` line. Verify with
  `git show origin/main:<file> | grep -cF '<sentence>'` before and after.

## Key Insight

When a check compares two things, the property is "compared value == delivered value for
every input shape". A fixture at the minimum shape a mutant needs (one `\n`) pins the
mutant, not the property. Choose fixtures that distinguish the quantifier (`\n\n`) and the
order of operations (a value that is empty only after normalising).

A rule of the form "act when X differs from every member of S" must also require S to be
positively measured. When S cannot be read, the rule silently becomes "act unconditionally".

## Session Errors

1. **A follow-up issue filing was refused for a missing `Mandated-By` line** (forwarded from
   plan). Recovery: refiled as #13912. **Prevention:** already hook-enforced; write the
   label/Mandated-By line into the body file before the first `gh issue create`.
2. **#13876 merged during deepen-plan** (forwarded). Recovery: the plan opened with a rebase
   (Phase 0.0). **Prevention:** one-off; re-fetch `origin/main` at work start.
3. **The sharp-edges catalogue was grepped, not read whole** (forwarded). **Prevention:** read
   `plan-sharp-edges.md` in full at plan time; a grep finds only the terms you already
   suspected.
4. **`gh issue create` was refused because `--body-file` did not exist yet.** Recovery: wrote
   the body with the Write tool first. **Prevention:** already hook-enforced; write the body
   file in a separate call.
5. **`gh issue create` was refused for a missing user-impact label.** Recovery: filed #13921
   with `meta/machinery`. **Prevention:** already hook-enforced; pick `meta/machinery` for
   machinery-only follow-ups up front.
6. **The git-history seat's Bash was blocked while the trailer commit was unpushed.**
   Recovery: secret scan, then push 17e63054e0. **Prevention:** push the main trailer
   (after the scan) before spawning seats that run Bash.
7. **Fix round 1 edited #13788's dated amendment in place, and it survived three rounds.**
   Recovery: restored byte-identical in round 4, with a separate dated gloss.
   **Prevention:** every fix brief carries a byte-identity check over every dated sentence
   from another PR in the touched docs. There is no mechanical guard; this is tracked as a
   follow-up.
8. **Fix round 2 inserted `[here = …]` into #13873's dated note.** Recovery: restored in
   round 3. **Prevention:** same as item 7.
9. **The round-4 revoke rule was vacuous when the isolated ids could not be read (final-panel
   P2).** Recovery: ordered remedy that verifies the isolated tokens first.
   **Prevention:** for any "differs from every X" rule, require X to be positively measured
   and say what happens when it is not. Already covered by review's "a fix commit is the
   least-audited surface" rule; documented here.
10. **The round-4 recipe's shape guard refused the trailing newline the same round had
    normalised.** Recovery: read through `$(printf "%s" …)`. **Prevention:** when a round
    changes how one site treats a byte class, grep every other consumer of the same value
    (loader, sweep, recipe) for its own treatment of that class.
11. **The newline fixtures carried one `\n`, so the `+` quantifier was unpinned.** Recovery:
    `\n\n` fixtures and mutant nl5. **Prevention:** for each new regex or normalisation, write
    one fixture the narrowest plausible rewrite would fail.
12. **A compound Bash call mixing `git push` with `gh pr view` was blocked by the pre-push
    hook.** Recovery: ran the push on its own. **Prevention:** one-off; push in its own call.
13. **The post-panel fix dropped `set -o pipefail` from the second recipe line, so that line
    was no longer self-contained.** Recovery: the lead restored it. **Prevention:** each
    copy-paste runbook line must stand alone; read every runbook fence after an agent edits
    it.
14. **Five automatic context compactions in one session.** **Prevention:** split a
    multi-part brief (merge + dispatch + delete + follow-up PR + retro) across sessions at
    phase boundaries.

## Tags

category: logic-errors
module: infra-credentials
