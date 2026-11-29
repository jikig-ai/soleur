# Decision challenges: feat-one-shot-13127-bastion-alert-target

Plan: `knowledge-base/project/plans/2026-11-29-chore-bastion-not-ready-alert-target-plan.md`

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| R1. Standing issue or label-routed alert? | technical | Ruled by CTO agent, 2026-11-29: one `gh issue create` per not-ready run, labels action-required, domain/engineering and priority/p2-medium; no dedupe, no list, no new label, no standing issue - A reopened old issue would be escalated to p0 by the action-required SLA cron, which ages from created_at. A new issue has a true clock and cannot hit a closed target. This replaces the same agent's first ruling (standing issue plus reopen). A burst of real duplicates would justify adding dedupe. |
| R2. Where does the one constant live, and how do the summaries read it? | technical | Ruled by CTO agent, 2026-11-29: `BASTION_ALERT_TITLE` in scripts/lib/bastion-boot-verify.sh, no environment override; `_bbv_record_comment` writes `comment_target` first and then `comment_result` as two printf lines; the summaries read `steps.verify.outputs.comment_target` - It works with an empty workspace, a non-empty result implies a target, and the harness reads one key per output line. |
| R3. Do the suites derive or pin the value, and which mutations are required? | technical | Ruled by CTO agent, 2026-11-29: derive it from the library by one anchored line, and require the mutation rows in the plan; keep only the 9421 raw-byte absence guard over both YAMLs, and move the comment_target row to test-bastion-boot-verify.sh - Pinning would create a second constant; the summary rows already compare every arm with a synthetic target, and the workflow harness cannot mutate the library. |
| R4. Closing keyword, ADR and runbook | technical | Ruled by CTO agent, 2026-11-29: `Closes #13127`; one dated parenthetical on the ADR-327 line; three runbook lines fixed; an agent ticks the 9421 checklist line after merge - The done-when is met at merge and 9421 is still open. |
| R5. The #9421 text in scripts/lib/test-affected-paths.sh | technical | Ruled by CTO agent, 2026-11-29: leave it unedited and say so in the PR body - It is a provenance citation, not an alert target. |
| R6. Milestone on the filed issue (constitution: scripts that create issues must include one) | technical | Ruled by CTO agent, 2026-11-29: a second best-effort `gh issue edit` sets the milestone Post-MVP / Later; a failed edit prints a warning and comment_result stays posted - A renamed or closed milestone must not lose the alert. |
| R7. By-hand wording when nothing was filed | technical | Ruled by CTO agent, 2026-11-29: the failed and no_token messages (summaries, annotations and step-summary lines) say to file by hand with the run URL and label action-required; the runbook says to file one if none was filed - Without the label nobody reads it. |
