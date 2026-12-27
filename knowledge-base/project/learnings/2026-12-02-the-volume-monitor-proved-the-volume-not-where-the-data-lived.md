---
title: The volume monitor proved the volume, not where the data lived
date: 2026-12-02
category: compliance
module: legal-records
tags: [art-30, art-32, luks, git-data, classification, review]
issue: 13173
pr: 13348
---

# Learning: the volume monitor proved the volume, not where the data lived

## Problem

PR #13348 corrected the Article 30 register and the compliance posture for web-2's November 2026 serving. It also recorded the CLO agent's re-evaluation of the 2026-07 counsel-review triggers. Two of the PR's own rulings were wrong, and the review panel found both:

1. **Art. 32 scope.**
   - The records said "LUKS held on every day of both serve windows", citing luks-monitor's daily OK on `/mnt/data`.
   - Since the git-data store flip (2026-11-05), the working copies live at `WORKTREE_ROOT`, which defaults to `/var/lib/soleur/worktrees` (`WORKTREE_ROOT_DEFAULT` in `apps/web-platform/server/workspace-resolver.ts`); no repo gate checks that production does not override it. That path is in the container's writable layer on the unencrypted root disk. Nothing mounts it: the `docker run` blocks in `ci-deploy.sh` bind only `/mnt/data/*` and egress-tokens.
   - The same false sentence was public, in the Privacy Policy §5.7/§11, the GDPR Policy and the Data Protection Disclosure 4.2/6.4.
2. **Classification.**
   - Ruling D17 classed account 511fee92 as "external" because its email domain differed from the owner's.
   - The owner's own read, relayed by a peer session through the #12983 re-ruling, showed it is an owner alias. The other "external" accounts were team members.

## Solution

- **CLO ruling D27:** rescope every LUKS claim to volume 107059048, and qualify all five public sentences in this PR (canonical and mirror, SHAs re-pinned, Last Updated framed as a correction under D34).
  - The engineering fix is #13365.
  - The per-host deletion gap is #13364, which blocks #12986.
  - The data-export gap is #13366.
- **Classification edits:** held until the owner's classification arrived (#12983 comments 7342716040 and 7342893641), then applied in one pass (D36).
- **Breach register:** now indexes the audit as a determination row instead of a waiver (D30).

## Key Insight

- An encryption claim is about where data is written, not about which volume is encrypted. To check one, read the path resolver and the bind mounts. A monitor for the volume proves only the volume.
- An account's class is a fact only the owner can supply. An email-domain test is a proxy, and the fail-closed reading it produces ("external") is still a factual claim that ends up in a public-facing record.

## Session Errors

1. **Plan-write guard blocked a quoted anchor.** Recovery: quoted only the anchor tails. **Prevention:** quote short tails when the anchor spans emphasis or backticks.
2. **A bounded `grep -E` over 46k-character lines ran past 120 s.** Recovery: `grep -F -n | cut`. **Prevention:** use fixed-string grep on register files; their table rows are tens of kilobytes.
3. **The evidence agent first claimed only the owner's data reached web-2.** Recovery: the M6 census found 511fee92, and the #12983 re-ruling classed it as an owner alias. **Prevention:** census by every logged user field before writing a population claim. Not codified yet: the CLO Sharp Edge covers classification, not the census.
4. **The first draft named one of the two waiver copies that lint check (d) compares.** Recovery: deepen fixed it. **Prevention:** grep the lint for every array that holds the waiver before editing one.
5. **`$CLAUDE_PLUGIN_ROOT` is unset in Bash, so `changed-paths.sh` exited with rc 127.** Recovery: absolute plugin path. **Prevention:** already in skill prose; use the absolute path the skill renders.
6. **The review scan gate got its paths on stdin and returned `skip files=0`.** Recovery: passed paths as arguments. **Prevention:** the gate reads argv only; a `skip` is never SAST-clean.
7. **The LUKS claim was checked against the volume monitor, not the write path.** Recovery: D27 and #13365. **Prevention:** CLO Sharp Edge "trace where the data is WRITTEN" (this PR).
8. **D17 classed an account from an email-domain proxy.** Recovery: the owner's classification and D36. **Prevention:** the same CLO Sharp Edge; hold classification edits until the owner's read arrives.
9. **Literal-string sweeps for present-tense claims missed about 30 paraphrased twins.** Recovery: the pattern and review seats found them, and batch 1 marked them. **Prevention:** already in the work skill ("PARAPHRASE is the mode with no coverage"); sweep the claim's subject (web-2, store, PA-36) and read every hit.
10. **A cross-session send to the socket address timed out.** Recovery: sent by session name. **Prevention:** address peers by the name ListAgents prints.
11. **Issue filing was refused 4 times** (no milestone; the body file was written in the same blocked call; `Fix-Size` not in "N lines / M files" form; then `Mandated-By`). Recovery: wrote the body with Write, added a milestone, used `Mandated-By: wg-when-deferring-a-capability-create-a`. **Prevention:** write the body file in its own step, and give a measured Fix-Size or a Mandated-By line.
12. **The first CLO consult returned before the re-ruling message reached it.** Recovery: the agent was resumed and returned reconciled rulings. **Prevention:** when a ruling is pending from a peer, wait for it before spawning the consult, or put it in the brief.

## Tags
category: compliance
module: legal-records
