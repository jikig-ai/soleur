# Decision challenges: feat-one-shot-14503-a1-access-stage

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 the test baseline ends the implicit CI check of the committed stage and enabled pair | technical | Ruled by CTO agent, 2026-12-31: accept, pin both values in the acceptance criteria, file no follow-up - `runner_guard` refuses a wrong pair on every plan, so it costs one more PR and never a bad apply. Dissent: a static row would catch it before the merge; one wrong pair reaching main flips this |
| T2 which acts are holds of this PR | technical | Ruled by CTO agent, 2026-12-31: record only Apply 0, removed after its result file ends `exit=0`; name the A1 apply and `create-betterstack-source.sh` as carried forward on #14503 - a hold on an act that can only run after the merge blocks that merge. Dissent: this departs from the #14503 comment of 2026-12-21, so post a correction there |
| T3 when a `steady` apply must come before A1 | technical | Ruled by CTO agent, 2026-12-31: trigger on a diff of `worker/dist`, `infra/*.tf` and the lock file between the Apply 0 app tree and origin/main, with the `steady` plan as proof; the window closes when the A1 apply ends `exit=0` - this needs no credential and also covers binding and provider changes. Dissent: only a plan sees live drift, so run `steady` anyway if Apply 0 and the merge are in different sessions |
| O1 run Apply 0, or show the record that it ran | operator (production-mutating) | Pending: the owner has been asked; no record was found |
| O2 merge this PR after Apply 0 is verified | operator (production-mutating) | Held until the plan's four merge conditions are true |
| P1 keep the baseline in `runner-render.tftest.hcl`, where both runs already set all four values, so it changes no result (simplicity seat) | taste | Kept: the brief names this file, and the three files stay uniform |
