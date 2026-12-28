---
title: "The reviewer's fix named a script that does something else, and plan text reached a shell"
date: 2026-12-26
category: workflow-patterns
module: review
tags: [review, fix-round, rollback, terraform, dns, plan-commands, shell-safety]
related_issues: [12158, 12229, 10390, 14331, 14393, 14737]
related_prs: [14722]
---

# Learning: the reviewer's fix named a script that does something else, and plan text reached a shell

## Problem

PR #14722 removes the unused Inngest arm token from config; until its merge apply has logged 2 destroyed, the token is live. The Terraform change was right from the first commit. What took four review
rounds was the text around it, mainly one rollback row in the plan: what to do if the apply also deletes something else.

1. The first version said "revert the PR that removed the block, DNS first". `dns.tf` forbids a revert of the Pages cutover, and the
   apply refuses to create servers and tunnels.
2. The second version took a reviewer's suggested sentence word for word: for the website record, use `generate-apex-rollback-pr.sh`. That
   script moves the whole site back to GitHub Pages. It does not restore a deleted record.
3. The third version was right about what to do. One seat then reported it as a P2 and asked for version two back. The source settled it.

Separately, a regex one-liner that was meant to extract one test command from the plan captured about 136 lines of markdown and passed them to
`bash -c`. That text names a merge command and two credential deletions. Read-only checks showed that nothing had changed.

## Solution

- The row now separates the cases: the block is still in config (a new apply creates the record again), or the block is gone (a PR that only
  puts it back). The two wrong tools are named as wrong.
- The disputed finding went back to its seat with the file and line numbers and an explicit "uphold it if the evidence supports you". The
  seat lowered it to a wording P3.
- After the shell slip: read back the PR state, the head, the repo secret and the Doppler token, then tell the operator.

## Key Insight

- **A suggested fix is a claim, like the finding it comes with.** The finding was checked against the source; the fix was not. Before a remedy names
  a script or a command, open that script and read what it leaves behind. "Rollback" in a file name says which change it undoes, not that
  it repairs your failure.
- **A rollback row needs the failure state first.** "Record deleted, block still in config" and "record deleted, block gone" have different
  answers. The wrong versions came from one sentence for both.
- **Plan text is prose until someone has read it.** A plan for a destructive change holds the destructive commands in its own text. Never pass
  an extracted piece of it to a shell. Read the command, then type it.

## Session Errors

1. **Plan markdown was passed to `bash -c` by an extraction one-liner.** Recovery: read-only checks of the PR, the secret and both Doppler tokens; all
   unchanged; reported to the operator. **Prevention:** read the command in the plan and type it literally; never pipe or substitute extracted plan
   text into a shell. Preflight Check 10 has the one hardened extractor.
2. **A reviewer's suggested sentence was committed without opening the script it named.** Recovery: two seats caught it in the check of the fix; one more
   commit and a full panel. **Prevention:** open every script, command or section that a suggested fix names, before the fix commit.
3. **The parity test file was over semgrep's 1,000,000-byte limit, and the scan gate refused.** Recovery: two comments shortened (999,412 bytes).
   **Prevention:** already a rule in `risk-tier-and-fix-rounds.md` (second hit, first in #14350); the split of the file is on #14393.
4. **The scan of one large suite timed out under host load.** Recovery: scanned alone, passed. **Prevention:** run the scan gate when no other suite runs.
5. **A loop that waited for the load to drop ended about 21 minutes after its deadline.** It had a 420 s deadline and ended by itself after 1668 s
   (both figures are from the session handoff; no file here records them).
   The likely cause, not proven, is that the host was suspended: its journal shows two suspends that day (11:12 to
   12:10 and 12:34 to 13:00, local time). Recovery: none needed. **Prevention:** a
   loop checks its deadline only while it runs. After a wait, compare the elapsed time with the deadline; if it is far over, read every value again
   before using it.
6. **The formatter gate hit a 250 s foreground timeout.** Recovery: rerun in the background, passed. **Prevention:** start it in the background.
7. **A row in `decision-challenges.md` failed the ruling gate (`bad-ruling-shape`).** Recovery: row removed; it was not a ruling. **Prevention:** the gate
   catches it; only rulings go in that table.
8. **`gh issue create` was refused without the `meta/machinery` label.** Recovery: label added (#14737). **Prevention:** the hook catches it and names the label.
9. **Bastion step G was written down with the year 2025.** Recovery: noted; the right date is 2026-12-25. **Prevention:** copy dates from the source comment.
10. **Two suites gave false results in a scratch clone** (a 300 s timeout; two failures that also occur without the change; forwarded from planning).
    Recovery: both pass in the worktree. **Prevention:** compare with an unmodified control in the same clone, as was done.
11. **The scan output of the last head was not saved, so a seat could not confirm the receipt.** Recovery: scan rerun and saved. **Prevention:** redirect the scan
    gate to a file and name that file in the seat brief.

## Proposed rule changes (pending the owner, not applied)

- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`, under "Briefing fix agents and seats": "A seat's suggested fix is a claim: before the fix
  commit, open every script, command or section it names and check what it leaves behind. **Why:** #14722."
- `plugins/soleur/skills/plan/references/plan-sharp-edges.md`, beside "Run every literal command the plan itself prescribes": "Read the command and type it; never pass
  text extracted from a plan to a shell. **Why:** #14722: about 136 lines of plan text reached `bash -c`."

## Related

- `knowledge-base/project/learnings/2026-12-18-a-test-file-at-the-scanner-cap-and-an-exclusion-that-ignored-its-cause.md`
- `knowledge-base/project/learnings/2026-12-09-the-review-fix-commits-reintroduced-the-defects-they-were-fixing.md`

## Tags

category: workflow-patterns
module: review
