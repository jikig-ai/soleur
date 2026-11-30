# Decision record — #12942 re-scope

All rows ruled by `soleur:engineering:cto` on 2026-11-30, spawned by the planning phase with the evidence. No technical
question went to the operator.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| A. How the rehearsed SHA travels | technical | Ruled by CTO agent, 2026-11-30: reuse `confirm`. `plan_only=true` takes the bare token; a real run needs `<TOKEN>@<github.sha>`, mandatory, strict equality. No caller edit - `confirm` is forwarded unparsed, a new input costs caller bytes on a frozen path, and a forgotten `plan_only` is refused. SHA equality is enough: the real run re-runs plan, gates and rehearsal. Dissent: HEAD can be typed without a rehearsal; a busy main can force a second one. |
| B. Job graph and disclosure | technical | Ruled by CTO agent, 2026-11-30: one `bastion-boot-rehearsal` job per callee after the apply job, `needs:` with no `if:`, SHA check in the existing validate step, no disclosure job (the `plan_only` summary is the disclosure), rehearsal also on `plan_only`. Amends Q26 item 2: plain `needs:`, no separate error-line job. Dissent: credentials load before the SHA refusal; a rehearsal timeout shows only GitHub's annotation. |
| C. Posture arm | technical | Ruled by CTO agent, 2026-11-30: closed list of two callees, comment-stripped byte identity with the canonical job minus `needs`/`if`, env allowlist plus INFRA_DIR; the apply job's `needs`/keys/job list are pinned in `test-bastion-host-replace-workflow.sh` on parsed YAML. Dissent: a canonical edit becomes a three-file edit (intended). |
| D1. Birth gate accepts an attachment no-op | technical | Ruled by CTO agent, 2026-11-30: separate PR after 12931 step 6 (#13196) - unreachable while `bastion.tf` has no `ignore_changes` on the attachment; the gate file is on the step 6 list. |
| D2. `-refresh=false` and live firewall re-read on the birth | technical | Ruled by CTO agent, 2026-11-30: pin the create plan line (one row, one mutation); drop the re-read - no server exists on a birth and the refreshed plan grades the firewall. |
| D3. umask, plan mask, plan delete on the birth | technical | Ruled by CTO agent, 2026-11-30: drop - ephemeral hosted runner, no upload step, step list pinned. Dissent: the routes stay asymmetric. |
| D4. `STOCK_PREFLIGHT_EU_LOCATIONS` guard | technical | Ruled by CTO agent, 2026-11-30: drop - advisory text only, never the verdict. |
| D5. `AWS_*` fallback reads print doppler stderr | technical | Ruled by CTO agent, 2026-11-30: separate issue for the class (28 of 72 reads have no stderr redirect; #13197). Dissent: the repo is public, so it should not sit long. |
| E. Merge timing | technical | Ruled by CTO agent, 2026-11-30: one PR that touches no step 6 path and no apply push path: no HOLD, no skip token. `actionlint` on both callees before the enqueue; one line on #12931; `plugins/soleur/**` untouched. |
| F. Re-run of a real run | technical | Ruled by CTO agent, 2026-11-30: refuse a real run unless `github.run_attempt` is 1; `plan_only` re-runs stay allowed - a destroy-first route must not apply on old evidence. Dissent: a flaky real run costs a fresh dispatch and go. |
| G. SHA shape check before the comparison | technical | Ruled by CTO agent, 2026-11-30: cut; keep a must-PASS `TOKEN@<sha>` row and a must-refuse `TOKEN@` row. Dissent: no runtime guard if a later edit breaks both binding and row. |
| H. Where the callee env, key and parsed-identity checks live | technical | Ruled by CTO agent, 2026-11-30: in the workflow suite (amends C); the registration gate keeps slice identity, `if:`/`needs:` absence, missing job and stem counts. Dissent: that suite is path-selected, so slice identity must stay; the path goes to #13196. |
| I. Stale recovery text on frozen paths | technical | Ruled by CTO agent, 2026-11-30: one follow-up issue (#13196) with D1, both texts, the caller description and H's path; the runbook states the `@sha` form now. Dissent: the hint is read during recovery. |
| J. No bypass on the recovery arm (review dissent) | technical | Ruled by CTO agent, 2026-11-30: uphold no-bypass on every arm; docs-only disclosure (ADR-327 and runbook bullets), no code exemption for `expected_bastion_server_id=none` - it would need a job-level `if:` overriding `needs:`, keyed on a typed input. Condition on #12867: measure the rehearsal's false-red rate and re-rule the recovery arm before its first dialer merges. |
| K. Orphan-suite registration and merge timing (amends E) | technical | Ruled by CTO agent, 2026-11-30: add both callees to `scripts/lint-orphan-consumed-workflows.txt` and `LINT_ORPHAN_BATTERY_PATHS` here, and HOLD: not marked ready, not armed, not enqueued until step 6 is recorded green on #12931. Nothing else on a listed path; no skip token. |
