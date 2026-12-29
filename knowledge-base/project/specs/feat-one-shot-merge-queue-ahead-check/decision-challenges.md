# Decision challenges: feat-one-shot-merge-queue-ahead-check

Plan: `knowledge-base/project/plans/2026-12-29-feat-merge-queue-ahead-check-plan.md`

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| R1. A script or inline prose for the queue-ahead check | technical | Ruled by CTO agent, 2026-12-29: one read-only script plus a sibling test - the double meaning of merge-tree exit code 1, the loop and the three-way answer are testable behaviour. Dissent: a clean result for a stacked PR is `unknown reason=stacked`; "ahead" means all entries when the PR is not queued, lower positions when it is. |
| R2. Output contract | technical | Ruled by CTO agent, 2026-12-29: one line per conflicting or unknown entry, nothing for a clean pair, and one closing summary line that is the authority; exit 0, 1 or 2 - a silent run looks the same as a script that never ran, and a crash can also exit 1. Dissent: the estimate is only the time until the conflict lands; the reported delay adds a CI run and a new queue wait. |
| R3. Wait or leave when a queued PR has a hit | technical | Ruled by CTO agent, 2026-12-29: leave only with a commit on this PR alone that is clean against both the entry's head and origin/main, otherwise wait; no minute threshold - CI must run again either way. Dissent: the commit must not merge or cherry-pick the other branch; say "not re-queued in the two measured cases"; a foreseen removal uses the one allowed re-enqueue. |
| R4. A hit before arming | technical | Ruled by CTO agent, 2026-12-29: push such a commit first, otherwise arm and report the delay; unknown never blocks arming - an armed PR can still merge without a session if the entry ahead drops out. Dissent: after a push, review, this check and the arm check run again; a standing operator hold still blocks. |
| R5. Where the rules on unattended waits live | technical | Ruled by CTO agent, 2026-12-29: a new small reference `unattended-waits.md` - the dequeue reference is read only after a dequeue or conflict, too late for these rules. Dissent: point to it before arming or disarming, before promising a watch and after a restart. |
| R6. Room in ship/SKILL.md | technical | Ruled by CTO agent, 2026-12-29: move the explanatory paragraph on the pre-merge hook to queue-mode.md - moving keeps its conditions, compressing risks losing them. Dissent: at most 591 bytes for the pointers; fix the relative link and the words "this loop". |
| R7. How an operator-set merge order is recorded | technical | Ruled by CTO agent, 2026-12-29: the existing operator hold with `Gate: pr-merged <N>` in the plan of the second PR, auto-merge off until it is true even when N is queued - N can drop out and the second PR would then go first. Dissent: without a session nothing moves this PR, so the status message is mandatory. |
