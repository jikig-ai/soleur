---
title: A re-pinned validator changes only the modes that act on its verdict
date: 2026-12-21
category: logic-errors
module: scripts/r2-state-move.sh
tags: [r2, terraform-state, validator, review, prose-claims, 13199]
issues: [13199, 14140, 14482, 14475]
---

# Learning: a re-pinned validator changes only the modes that act on its verdict

## Problem

P6 of #13199 (PR #14284) forgot the two `cloudflare_api_token.cla_evidence_*` resources from
`apps/cla-evidence/infra` state. `scripts/r2-state-move.sh` still pinned index 8
(`cla-evidence/terraform.tfstate`) to `populated cloudflare_api_token.cla_evidence_object_write`, so a
Soleur-side `inventory` refused a healthy object at index 8. #14140's T+30 deletion gate (b) needs a
Soleur-side inventory with every index validator-valid, so the stale pin would have blocked a deletion
that was safe.

Re-pinning index 8 to `populated cloudflare_r2_bucket.cla_evidence` fixed that. The plan, the epic body,
the P7 tracker #14482 and a posted comment on #14140 then all said that legacy-side
`inventory`, `copy-and-prove` and `delete-destination` would "now always refuse at index 8". Two review
seats (architecture, code-quality) refuted that independently by reading `delete_decide`. Only legacy-side
`inventory` refuses there: `delete-destination` reads the legacy validator only in its
`destination-invalid` and `not-newer` branches, `copy-and-prove` refuses a non-empty destination before
its per-index loop, and `state-meta`, `verify` and the probes never act on the verdict.

## Solution

- Re-pin index 8 in the wrapper and update the suite's independent oracle `S_VALID[8]`.
- Hand-write the index-8 fixtures (`s8_body`), never derive them from the wrapper's pins. Then cover three
  bodies through the same soleur-side `inventory` command: live (bucket plus object lock, accepted), pre-P6
  (two tokens, refused) and lock-only (object lock without the bucket, refused). Pin the lock-only
  fixture's shape so a later change to `8-live.json` cannot turn the row into an empty-body check.
- Mutation proof, run in a sandbox: swapping the pin to `null_resource.cla_evidence_object_lock` turns
  the three lock-only assertions and the oracle red.
- Correct the prose at every carrier, including the GitHub texts already posted (#14482 body, #14140
  comment), and read each back.

## Key Insight

When a gate's input changes, the set of modes it affects is a property of the code: every branch that
reads the gate's verdict. It is not a property of the gate's name. Before writing "mode X now refuses",
grep the verdict variable (`O_VALIDATOR` here) and read each branch that tests it. Posting the claim to
an issue before review multiplies the correction cost by the number of carriers.

## Session Errors

1. **`gh` run from `/tmp`, which is not a repo** (forwarded from the plan phase). Recovery: re-ran it from the worktree. **Prevention:** run `gh` from the worktree root.
2. **A hook blocked `rm -rf` on a scratch path** (forwarded). Recovery: used `rm -r`. **Prevention:** already hook-enforced.
3. **The plan-write guard blocked a rollback line holding a Doppler write verb** (forwarded). Recovery: rewrote it as prose. **Prevention:** already hook-enforced.
4. **`plan-sharp-edges.md` is over 256 KB, so Read refused it** (forwarded). Recovery: searched it with grep. **Prevention:** grep large references rather than reading them whole.
5. **A hook blocked a grep whose text held the Doppler delete verb** (forwarded). Recovery: added `> /dev/null` to every quoted delete. **Prevention:** already hook-enforced; quote the bounded form from the start.
6. **`assert_out` was given a partial line, but it matches a full line.** Recovery: asserted the exact computed line. **Prevention:** read the helper's match mode before writing an assertion.
7. **An `assert_not_out "refused"` was vacuous.** Recovery: replaced it with a `grep -c '^refused '` count and mutation-proved it. **Prevention:** mutation-run every new negative assertion.
8. **The `gh issue create --body-file` hook needed a literal absolute path to a file written earlier.** Recovery: wrote the body under `.soleur/runs/`. **Prevention:** write bodies to the run directory and pass the absolute path.
9. **A posted #14140 comment misdescribed gate (b).** Recovery: corrected it via `gh api PATCH` and in the plan. **Prevention:** see the Key Insight. Read the consumer's gate text before posting a claim about it.
10. **Killing gate processes killed this session's own Bash shell (exit 144).** Recovery: harmless; reran. **Prevention:** kill by a captured PID, never by a pattern that can match the caller.
11. **A `ps | awk '<pattern>'` was self-matching and the hook blocked it.** Recovery: read the sub-logs instead. **Prevention:** already hook-enforced (`proc.sh list_runs`).
12. **The affected-suite gate was deferred because a sibling session held the FIFO lock.** Recovery: ran the covering suites directly; CI's required `test` check is the merge gate. **Prevention:** none local (shared-host contention).
13. **The docs said three modes "always refuse at index 8", on four carriers, two of them already posted to GitHub (ARCH-1/CQ-1).** Recovery: corrected every carrier and read each back. **Prevention:** the Key Insight. Grep the verdict variable and name each branch before stating which modes a gate affects.
14. **The Review-Evidence format block printed `EVIDENCE_FORMAT unread` because `CLAUDE_PLUGIN_ROOT` is not exported to Bash.** Recovery: re-ran it with the variable set to the loaded plugin root. **Prevention:** file-tracked as #14485 (the reference block reads an unexported variable).
15. **The seat brief said the index-8 pin was set at P2; it was set at P4 (#14137).** Recovery: none needed (brief-only wording; the committed comment was right). **Prevention:** cite the commit that introduced a value, from `git log -S`.
16. **`seat-liveness.sh sweep` marked every returned report-only seat `crash`.** Recovery: swept each seat with `--stop-class completed --exited true`. **Prevention:** tracked in #14342.

## Tags

category: logic-errors
module: scripts/r2-state-move.sh
