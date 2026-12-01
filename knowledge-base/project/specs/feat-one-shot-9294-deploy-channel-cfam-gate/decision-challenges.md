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
