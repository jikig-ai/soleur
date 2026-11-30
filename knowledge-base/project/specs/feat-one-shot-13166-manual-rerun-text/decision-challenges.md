# Decision record: #13166

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| 1 Skip token in the squash body | technical | Ruled by CTO agent, 2026-11-30: yes, `[skip-web-platform-apply]` alone on its own line in a branch commit body (vehicle=this), merged with no other push-path PR queued or armed - the diff delivers nothing to hosts, an unskipped merge runs the unguarded SSH stage beside the app release, and the 19:37Z drift plan pins nothing until the merge. Dissent: no token, because an infra merge applies in the normal post-freeze state; rejected, run 46495755226 exercised the stage today. |
| 2 Reviewed route replacing manual-rerun and Re-run failed jobs | technical | Ruled by CTO agent, 2026-11-30: read the failed step, read a fresh drift plan, the owner reviews the list, then one reviewed fix PR or a dispatch on the owner's typed go naming the exact command - the command is spelled only in the red-run runbook behind `Operator-authorizes:`, never in emails, run logs or issue bodies. |
| 3 Exact replacement text | technical | Ruled by CTO agent, 2026-11-30: the emails forbid the buttons and hand off to the runbook; text as in plan Phases 2 to 4, workflow net byte change at or below 0 - the detail lives in one place. Mechanical adjustments after review (no change of decision): 42 bytes trimmed, route widened to SSH-skipped and evicted runs, drift issue named #10835, S1:live check kept because the runbook fence still prints that option. |
| 4 Scope beyond the two named texts | technical | Ruled by CTO agent, 2026-11-30: the sync step `::error::` line is in; the `#4195` and ci-ssh comments and every other runbook are out; cloudflare-account-migration.md untouched; one P3 follow-up issue - the new email sends the reader to that error line, the rest is overridden centrally by the runbook. |
| 5 Merge safety and order | technical | Ruled by CTO agent, 2026-11-30: safe to merge first and alone, before #13154 and #13169 - every risk is an ordering one; the plan-sharp-edges bullet stays although it starts a release and a docs publish. |
