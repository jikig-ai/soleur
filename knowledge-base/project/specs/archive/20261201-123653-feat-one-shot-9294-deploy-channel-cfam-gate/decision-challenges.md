# Decision record — deploy-channel loads and the account-migration gate (Ref #9294)

All technical rows ruled by `soleur:engineering:cto`, spawned by the planning phase with the evidence. No technical
question went to the operator.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| 1. Gate mechanism and condition set | technical | Ruled by CTO agent, 2026-12-01: load-level skip, evaluated last in `cfam_scope`, with all three conditions (source exactly `tier_b_deploy_channel`; legacy token empty and the broad-token flag literally `false`; `TF_STATE_AWS_*`, `AWS_*`, `DOPPLER_TOKEN`, `DOPPLER_TOKEN_TF` empty) - it keys on the arm that ran, so a later broad load inherits nothing. Workflow list, job list, step `if:` and load-step decision rejected. |
| 2. Static checks | technical | Ruled by CTO agent, 2026-12-01: tighten A2 to broad loads and add a minimal A9 with a closed secret list - A2 sees only inline Terraform, so A9 replaces the protection the skip removes. Dissent: A9 adds code to an incident fix; trim its mutation rows before the check. |
| 3. Test location | technical | Ruled by CTO agent, 2026-12-01: inside the scope suite, with condition rows in the predicate's own suite - both are registered, so no conflict with PR #13169's registration edits. |
| 4. ADR and C4 | technical | Ruled by CTO agent, 2026-12-01: amend ADR-329 item 3 in one or two sentences; no new ADR, no ADR-241 change, no C4 impact - the decision stands and its scope is clarified. |
| 5. Migrate job's in-flight check still counts narrow callers as gated | technical | Ruled by CTO agent, 2026-12-01: leave as is - refusing to migrate while a deploy runs is the safe direction. |
| 6. The merge starts a routine infra apply (the script's path) | technical | Ruled by CTO agent, 2026-12-01: put `[skip-web-platform-apply]` alone on its own line in the squash body - no Terraform input changes, and a routine apply could carry unrelated drift and take the shared apply slot mid-recovery; the release still runs. Dissent: live proof of the broad path waits for the next infra push. |

Review findings on `446aa38c8c` that touch a ruling, or that a seat left open. No ruling above is withdrawn; R9 withdraws R4's follow-up issue.

| Item | Class | Ruling |
|---|---|---|
| R1. Run-time name list | technical | Ruled by CTO agent, 2026-12-01: keep the seven names, correct the wording, record the Doppler payload channel as an accepted residual - a shape sweep would decide a production deploy from an environment nobody can enumerate. Dissent: the strictest reading adds a few literals; a live listing that shows a state-capable key in the narrow project would flip it, by removing the key. |
| R2. A loader call the analyzer cannot see | technical | Ruled by CTO agent, 2026-12-01: pin the token's location (it may appear only as a narrow load's input) instead of walking every path - without the token there is no narrow load. Implemented under its own id, A12-token, so the classifier rows stay discriminating. |
| R3. `}}` inside a string literal | technical | Ruled by CTO agent, 2026-12-01: quote-aware pattern plus RED when openings and matches differ. `'[^']*'` is used (a doubled quote is two adjacent literals), which accepts the same strings without ambiguity. |
| R4. Permission, runner, container, checkout and trigger pins | technical | Ruled by CTO agent, 2026-12-01: named as residuals in the check (12) header and tracked in one follow-up issue (withdrawn, see R9) - no live path today, and they weaken broad loads equally. |
| R5. Refusal diagnostics | technical | Ruled by CTO agent, 2026-12-01: print the refusing name (never a value) on the gated line and in the error, narrow loads only; correct the loader notice. |
| R6. Simplifications | technical | Ruled by CTO agent, 2026-12-01: drop the one redundant classifier condition, pair rows, delete A12-narrow-floor, slack on A11-other-calls; keep A12-total and the driver's literal 11; analyzer speedups refused here. |
| R7. Step envelope of a narrow load | technical | Ruled by CTO agent, 2026-12-01: closed key set, with rows for `continue-on-error`, `env` and `if`. |
| R8. Shape of the action's own steps | technical | Ruled by CTO agent, 2026-12-01: the caller drive is FATAL unless the action is the reviewed install, load, gate shape. |
| R9. A workflow that does not parse is scanned as raw text (found in the second round) | technical | Ruled by CTO agent, 2026-12-01: P3, merge the reviewed head of #13239 and fix forward the same day in #13274 (an unparseable workflow is RED, a date scalar is accepted) - a workflow that never calls the loader gets the same capability with every check green, which is a recorded residual. The follow-up issue named in R4 is withdrawn: those pins stay RESIDUAL in the check's header. Dissent: the security and test-design seats rate it P2; simplicity, code-quality and agent-native rate it P3. Completed in #13274 (strict loader, stray workflow names). |
| R10. Further spellings that check (12) misreads (from the panel on #13274) | technical | Ruled by CTO agent, 2026-12-01: after #13274, a further spelling that makes check (12)'s walk read something other than what GitHub reads is RESIDUAL under R9. It gets no finding, issue, row or review round, whatever its novelty. Reopen only when one of these is shown: (i) a workflow on main, or in an open PR written without intent to evade, is misread with the checks green; (ii) the spelling gives a capability that a workflow which never calls the loader does not have; (iii) a change to this check, its loader or the PyYAML version turns one of its mutation rows green or its real-tree rows red. Reason: the check guards honest drift and review legibility. Check (12) must not be cited as a control against a hostile workflow author. Dissent: fourth round on a P3; overridden, it is test code only and this row ends the rounds. |

Check (12)'s contract after the fix round on `f7ba47a712` (the round found sibling spellings of one shape, a load hidden from a
text scan): every workflow is parsed, a file that does not parse or is not kept whole is RED (#13274), a value the walk cannot read is RED, and what is left open is the RESIDUAL list in the
check's header. A later shape inside that list is "covered by R2", "covered by R4" or "covered by R10".
