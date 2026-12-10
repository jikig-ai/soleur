---
plan: knowledge-base/project/plans/2026-12-10-chore-remove-r2-broad-copy-notice-field-and-warning-plan.md
branch: feat-one-shot-13623-r2-broad-copy-field-removal
issue: 13623
pr: 13909
lane: single-domain
---

# Tasks: retire r2_broad_copies / r2_broad_copy_differs; add r2_broad_copy_present

Hard rules: Ref #13623 (never Closes). Never arm auto-merge. Never print a token value. Every
dispatch, apply, Doppler write, secret write and revoke needs the owner's typed go naming the exact
command. TMPDIR=/var/tmp. CI is the gate on this contended host.

## Phase 0 — Evidence (read-only)

- [ ] 0.0 Rebase on `origin/main` (#13876 merged d912d7651e into ADR-241), using a temporary WIP commit, never `git stash`. Re-read each target file.

- [x] 0.1 (done 2026-12-10 by the parent session: (a) and (b) both posted on #13623, issuecomment-7589411468) Run the names-only (a) check and post its result (`0`, UTC time) on #13623. If a hook refuses the command, ask the owner to run it. Never work around the hook.
- [ ] 0.2 Run `r2_o4_b_check` (plan §Verification (b) checker). Record the output. Do not dispatch.

## Phase 1 — Tests first (RED)

- [ ] 1.1 r2.6: withheld + `doppler_token_tf=` neighbour; `! said "r2_broad_copies="`; no present-warning.
- [ ] 1.2 p_r2i_1: `r2_account_tokens=delivered doppler_token_tf=`; `! said "r2_broad_copies="`.
- [ ] 1.3 p_r2i_7: in `[one-equal]`, pin the full `::warning` line once (`grep -cF` == 1) and assert no `verdict=r2_broad_copy_differs`. `[equal]` is the control. Add a `[clean]` world (broad copies deleted, opted in, no warning) and a `[lower-equal]` world (exit code 0, isolated values delivered, a warning naming `cf_api_token_r2`, no `aliased`).
- [ ] 1.4 p_r2i_8: five worlds (present, partial, absent plus the near-miss key `CF_API_TOKEN_R2_OLD`, lower plus `r2_no_fixture`, empty), with exact `names=` lists and a trailing-space anchor.
- [ ] 1.4c r2.6d: assert the warning is printed before `privileged_empty`.
- [ ] 1.4b Rewrite the comments the change makes false (r2.6 comment, p_r2i_7 header and `# Control` line, p_r2i_8 header).
- [ ] 1.5 p_r2i_17: field loop without `r2_broad_copies`; absence check.
- [ ] 1.6 Rewrite the `r2_row` descriptions for r2i.7, r2i.8 and r2i.17.
- [ ] 1.7 Add mutants w1 to w7 and w9 (plan Phase 2). Register them in the post-r2i block next to `(G2.5)`, not with (a)-(m). Each must change exactly one line; w5 uses the literal `\x27` regex with its trailing-backslash anchor.
- [ ] 1.8 Run the loader suite in the foreground and confirm the new assertions are RED.

## Phase 2 — Loader (GREEN)

- [ ] 2.1 Delete the `r2_differs` block.
- [ ] 2.2 Reword the alias-check comment and remove the trailing "differs ... is a warning" clause. Make the by-name exclusion case-insensitive (`.key | ascii_upcase | IN($names[])`, CTO Q6). `r2_unexpected` stays case-sensitive.
- [ ] 2.3 Delete the `r2_broad` computation and the whole opt-in `if` wrapper of `r2_differs`. Add the `r2_broad_present` warning in the slot of the deleted `r2_differs` block, right after the `r2_aliased` refusal (plan Phase 1.4).
- [ ] 2.4 Drop ` r2_broad_copies=${r2_broad}` from the final notice.
- [ ] 2.5 Raise `MIN_ASSERTIONS` from 411 to the measured value (expected 419). Write the history line after the measured run.
- [ ] 2.6 Run the loader suite in the foreground, with no short timeout: GREEN, and w1 to w7 and w9 caught. Once, by hand: move the warning below `privileged_empty` and check that r2.6d goes RED.

## Phase 3 — Runbook

- [ ] 3.1 Replace the field paragraph with the `r2_broad_copy_present` paragraph, and add a dated removal note.
- [ ] 3.2 In "Refusals, by verdict", replace the `differs` bullet with the present-warning bullet.
- [ ] 3.3 Fix the one-field grep alternation.
- [ ] 3.4 Fix the `delivered` symptom bullet.
- [ ] 3.5 Fix the "pre-merge alias sweep" pointer in the `doppler_token_tf_aliased` bullet.
- [ ] 3.6 Update the rotation-table row for `CF_API_TOKEN_R2`.
- [ ] 3.7 Add a dated update to the #13623 residuals entry (R2-O4 done; see #13790 and #13912).
- [ ] 3.8 Replace the R2-O4 row's step list with a dated Done record. Fill in (b) at 6.2.
- [ ] 3.9 Delete the `r2_premerge_checks` and `r2_o4_precondition` sections, leaving dated notes and the recovery ref.
- [ ] 3.10 Rename the alias sweep. Make it print two lists: `r2-broad-copies:` (tagged `equal` or `differs`) and `r2-aliases:`. Add `--no-fallback` and run it under `python3 -I`. Tell the operator to run it after an `r2_broad_copy_present` warning, and to rotate the token if a copy is tagged `equal`.
- [ ] 3.11 Re-grep the pointers (plan 3.11) and fix every leftover.

## Phase 4 — Other consumers

- [ ] 4.1 Follow-through probe: fix its comments and printed bullet, and the pinned heredoc in `.test.sh`.
- [ ] 4.2 `doppler-read.sh`: fix the `tfapply` comment (comment only).
- [ ] 4.3 ADR-241: add the 2026-12-10 entry and two pointer lines in the 2026-12-08 entry.
- [ ] 4.4 Fix the `model.c4` edge prose, then regenerate `model.likec4.json` with `bash plugins/soleur/scripts/render-c4-model.sh`.
- [ ] 4.5 Confirm `git diff --name-only origin/main...HEAD` lists only the 9 planned files plus the plan and spec paths. Nothing may be under `apps/web-platform/infra/` or `plugins/soleur/`.

## Phase 5 — Gates

- [ ] 5.1 Run the follow-through suite in the foreground.
- [ ] 5.2 Push, and let CI (the affected set) be the gate. Fix any reader suite at its anchor.

## Phase 6 — Pre-merge evidence and merge (owner-gated)

- [x] 6.1 (OBSERVED 2026-12-10: push apply run 48568379728, job 149230167864, success, `r2_account_tokens=delivered r2_broad_copies=absent`) Run `r2_o4_b_check` (it paginates the annotations) until it prints `OBSERVED`. Never dispatch. If two candidate runs show the right fields but `conclusion=failure`, stop and put both run IDs in front of the owner.
- [ ] 6.2 Fill in the R2-O4 Done record, post the (b) evidence on #13623, push, and get CI green.
- [ ] 6.3 Check that `autoMergeRequest` is null. The PR body's first line says "merging this alone does not mutate production", and the body contains `Ref #13623`.
- [ ] 6.4 Mark the PR ready. Ask the owner for a typed go naming `gh pr merge 13909 --squash`. Never use `--auto`.
- [ ] 6.5 After the merge, close #13623 with a comment citing (a), (b) and #13909. Verify the state first.
