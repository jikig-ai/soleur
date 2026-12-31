# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-30-security-pr-readable-state-bucket-and-pr-b-list-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: .soleur/runs/feat-one-shot-14331-pr-b-pr-readable-bucket-20261230T093509Z
- cto_spawns=2 (F1 to F8 during planning, F9 to F14 during the review)

run_health_dir: .soleur/runs/feat-one-shot-14331-pr-b-pr-readable-bucket-20261230T093509Z

### Errors

- Row lk.2 of the flip-read suite fails under a hex TMPDIR on the unchanged tree. This is PAT-12, which the plan fixes.
- A pre-command hook twice read plan text in a heredoc as a merge command. The text was written with the Write tool instead.
- collision-precheck.sh exited 10: the hits were PR 14986 itself and test runs of another worktree.

### Decisions

- F1: the ship bullet goes into ship/references/unattended-waits.md, because ship/SKILL.md has 118 bytes left.
- F2, F3, F4, F7: the comparison script uses a closed list per file, and one helper names the file and a way out.
- F5: variables.tf stays unedited, because a change starts the registry host-replace workflow.
- F8: the drift condition is read right before enqueueing and held until the merge.

### Components Invoked

- soleur:plan, soleur:deepen-plan, and the agents listed in the plan's Enhancement Summary

## Review Phase

- Panel: 14 seats on `c9d5aa455e`, all returned. No P1. Tier `single-user incident`, class code, no design risk. Both scan gates `ok`.
- Differences from the plan, found while building: `state-after-no-newline` stands in a module, because the import strip already ends top-level files with a newline; and
  `G2.14-code-unlisted` needed a new expected list.

### Findings and what became of them

| Finding (seats) | Level | Result |
|---|---|---|
| Seven mutants run, never graded (test design, simplicity) | P2 | fixed: seven `red` rows, and a row that names any ungraded mutant |
| Y6 hold missing from the section every replace route reads (user impact, agent-native, pattern) | P2 | fixed, F13; hold issue #15009 opened |
| "No secret may enter it" is not the rule (architecture) | P2 | fixed, F12 |
| Destroy-marker bullet forbids what two checks demand (agent-native, architecture) | P2 | fixed, F13 |
| Drift bullet names one stack's issue (agent-native) | P2 | fixed, F13 |
| "False on main tests the wrong thing" is untrue for a change (agent-native, simplicity) | P2 | fixed in the skill text and in the learning |
| Links, late override file, `*/` in an import block (security, structure, code quality) | P3 | fixed, F9 and F10 |
| Census spellings, escaped JSON key, other data sources, modules outside `modules/` (security, structure) | P3 | accepted, F9; listed for PR C |
| Refusals without file, root or full way out; write error blamed on the author (code quality, agent-native) | P3 | fixed |
| Version check keeps `TF_CLI_ARGS` (structure) | P3 | fixed, F11 |
| `lk.2` passes when its scan does not run; bucket count written twice (test design) | P3 | fixed |
| Rollback text, bucket without state, AC 12 evidence, comparison miss (data integrity, user impact) | P3 | fixed in the bucket file and the plan, F14 |
| Redundant case and file, repeated texts, dates (simplicity, history) | P3 | fixed |
| Two `find` walks into one (simplicity) | P3 | not done: the paths would become glob patterns of a directory name that the caller gives |
| Nested `sentry` root would be refused for a description string (code quality) | P3 | note for #14331; not in the matrix |
| `inngest-key-rotate.sh` and `doppler-read.sh tfapply` keep `TF_CLI_ARGS*`; stale claims in `infra-privileged-environment.tf` and ADR-241 (pattern) | P3 | outside this PR; listed on #14331 (AC 14) |
| Relays inherit `TF_CLI_CONFIG_FILE` and similar names (security) | P3 | accepted in the plan (Guard 4) |
| Old weights in `suite-durations.tsv` (performance) | P3 | older than this PR; no change |

### Fix round 1 (range `c9d5aa455e..53e0a0a61c`, head `6eafff36ca`)

13 of 13 seats returned: no P1; 15 findings at P2, which are the 8 lines of this class ledger after merging duplicates; the rest P3:

- FX-1, SF1-2, SE-1 (strip): `class=hand-written lexer round=2 class-fix=landed run-time-binding=yes`. Property: the strip takes away import blocks and nothing else. Way chosen: a narrower
  accepted grammar for the lines of a block, not a longer list of spellings. Accepted: a whole block that is text in a heredoc or a comment.
- T1 (link victim): `class=stand-in reader round=1 class-fix=landed run-time-binding=yes`: `red` reads the mutant and the shipped script with one reader and wants a difference.
- AS-F1-1, SF1-1 (DSN): `class=gate text round=2 class-fix=landed run-time-binding=n/a`: the clearance is withdrawn; see "Open" in `decision-challenges.md`.
- AS-F1-2, UIF-1, AF1-6, PAT-F1-3 (hold stops rehearsals and outage repairs): `class=sibling shapes round=2 class-fix=landed run-time-binding=n/a`: the reason and the exceptions stand in one section of `inngest-server.md`. Three other runbooks still had the old rule; see round 2.
- AF1-1 (marker covers more than deletes): `class=widens or narrows round=2 class-fix=landed run-time-binding=n/a`.
- AF1-2 (no way to finish a pending change): `class=gate text round=1 class-fix=landed run-time-binding=n/a`.
- AF1-3, PAT-F1-1 (CLI bump route without the hold): `class=sibling shapes round=2 class-fix=landed in the runbook run-time-binding=n/a`: `inngest-cli.provenance.md` may not change here; listed on #14331.
- HIST-1 (Y6 cited for more than it says): `class=gate text round=1 class-fix=landed run-time-binding=n/a`.

P3: all fixed, except HIST-2 (two pushed commit messages leave out a small part) and SE-5's rule, which PR C builds (its words are corrected).

### Fix round 2 (range `6eafff36ca..a1b79b7163`, head `0769672549`)

12 of 12 seats returned. One P1 (performance: under `mawk` a cut write of the strip is not reported) was lowered to P2, because CI was green on that head. It is fixed with the rest. Class ledger, one line per P2 class:

- PERF-F2-2, structural F2-3, and at P3 SF2-1, CQ2-1, F2-5, F2-SIM-1 (strip: a pattern that never ends on a long key under `mawk`; a name outside ASCII hides the end of a block): `class=hand-written lexer round=3 class-fix=landed run-time-binding=yes`. The two lists of refused lines are gone. One list of accepted lines replaces them, so an unknown line is refused.
- PERF-F2-1 (`fflush` without a file gives no status under `mawk`): `class=stand-in reader round=1 class-fix=landed run-time-binding=yes`: run under `gawk` and `mawk`; a row covers the caller too.
- Structural F2-1, F2-2, F2-4, and at P3 SF2-2, F2-8 (link above the root, submodule, `export-ignore`, reserved file name): `class=several readers round=2 class-fix=landed run-time-binding=yes`. Links are read from the commit and not from the extracted files; the files come from an index and not from `git archive`.
- Structural F2-5 (inert values switch a resource off on both sides): `class=several readers round=1 class-fix=landed run-time-binding=yes`: a change of the file is always listed, and the footer names the limit.
- PAT-F2-1, and at P3 AS-F2-1, AF2-4, UIF2-1 (three runbooks with the old hold rule): `class=sibling shapes round=3 class-fix=landed run-time-binding=n/a`.
- AF2-1, AF2-2 (marker and volume unlock; drift state unknown): `class=widens or narrows round=3 class-fix=landed run-time-binding=n/a`.
- CIT-1 (wrong pointer): `class=gate text round=2 class-fix=landed run-time-binding=n/a`.
- CIT-2 (exceptions that F9 does not have): `class=gate text round=2 class-fix=landed run-time-binding=n/a`: F9's words are back, the exceptions are an open note for PR C.
- CIT-3 (the way out of `backend_not_local` is said to have no effect): not a defect. A backend with a path in a file that is no override passes, because the override replaces the whole block; the row `backend-path` shows it. The text now says why the refusal happens.

P3: fixed, except CIT-5, MSG-1 and HIST-2 (pushed commit messages), CIT-6 (the ledger names the issue and not the PR on purpose) and PAT-F2-2 (the comment is in a file that this PR may not change; listed on #14331).

### Verification pass (range `0769672549..9a6b9ea3c4`)

One fresh seat, 1 of 1 returned: 0 P1, 0 P2, 3 P3, all text only. They are left for the next PR that edits these files and are listed on #14331: V-1 (the stop in the two-step unprotect route of `inngest-luks-cutover-6894.md` does not name the owner's go; the "landed" of UIF2-1 above holds for the other places), V-2 (the way out of `import_not_stripped` could say "put a longer value on one line"), V-3 (the way out of `backend_not_local` could name the JSON override names).

The fifth commit of the round (`9a6b9ea3c4`) fixes a defect of the round itself: the footer named the inert values file by its path, which row 6a of `pr-plan-inert-tfvars.test.sh` refuses.

Checks of the lead: 23 suites that read an edited file are green on this content. The local `--affected` gate was NOT run: it selects 486 suites, among them `r2-p4-fence`, `r2-state-move` and `fixture-relative-assert`, which a privacy hook of this machine refuses by name (wrong for the third one, see the correction in the Ship Phase). The full battery in CI decides. `scripts/pre-push-ratchet-lane.sh` was started once and cut off by its time limit; it runs `fixture-relative-assert` as a fixed member, so its result is not used.

## Review Phase Complete

## Ship Phase

- **Late red found before ready.** `plugins/soleur/test/fixture-relative-assert.test.sh` is red on this branch (61 passed, 2 failed) and green on main: four writes below `$WORK` in `scripts/pr-stateless-plan.sh` had no `assert_fixture_dir` in their own function. Fixed with the assert in `extract_side`, `refuse_links` and `prepare_side`; the baseline is unchanged.
- **Correction of the note above on refused suites.** The privacy hook refused commands that listed several suites, `fixture-relative-assert` among them. Started alone, this suite is not refused, and it reads no address. Only `r2-p4-fence` and `r2-state-move` stay excluded from local runs; CI decides those two. The ratchet lane selects neither.
- **Second late red.** `apps/web-platform/test/plugin-root-anchoring.test.ts` (row R2) refused the bullet that `4cb3bdd152` added to `risk-tier-and-fix-rounds.md`: it quoted a command with a path that depends on the current directory. The same bullet repeated the wrong note on refused suites. The bullet and the learning are corrected. Both reds are fixes after the verification pass, so an escalated class panel reads them.
- **First drift window lost.** Run 52808184969 (2026-12-30, 18:00 to 18:11 UTC, head `5d392dd76b`): `Plan: 12 to add, 0 to change, 10 to destroy` in `web-platform`. Five of the nine known addresses are still pending, four `bastion` and load balancer addresses are gone, and seven are new: the replacements of `deploy_pipeline_fix_web2`, `disk_monitor_install_web2`, `egress_gateway_web2`, `nonlocal_bind_sysctl_web2`, `webhook_tls_ca_web2`, `webhook_tls_install_web2` and `webhook_tls_verify_web2_from_web1`. All seven are targets of a push apply (six in `apply-web-platform-infra.yml`, `deploy_pipeline_fix_web2` in `apply-deploy-pipeline-fix.yml`), so AC 9 is not met, and both workflows must be green before the next reading. The last push apply before it (52801442751) also failed. The next reading is the scheduled run after a green push apply.
- **Escalated class panel over `c9d5aa455e..eefff43fb3`.** 13 of 13 seats, 0 P1, 1 P2, small P3s. The P2 (six seats): a clarification in AC 9, added in `3f937afc33`, let a shorter drift list pass, against F8 and without a decision. It is taken out, and the question is row F15. The P3s on wording are corrected in the same commit. The P3s on test rows and on refusal texts go to the follow-up list on #14331.
- **Where the four missing drift addresses went.** Dispatched runs applied them on 2026-12-30, after the morning reading: `cf-lb-overlay.yml` 52777567321 set the weight of web-2 to 0 in `cloudflare_load_balancer_pool.web_1[0]`, and the bastion host replace in 52758581395 applied the three `bastion` addresses.
- **Ratchet lane on `eefff43fb3`: no verdict.** Both runs ended at their time budget on an overloaded host. `test-affected-kb-consumers` was red in the second run because its listing step met its own time limit; alone, on the same head, it passes 32 of 32. The final head needs its own lane run.

## Operator Constraints

- constraint: Do NOT run cleanup-merged across other sessions worktrees.
- constraint: Technical questions go to the CTO agent, not to the operator.
- constraint: PR B needs its own fresh drift reading. Check the scheduled runs, about 06.00 and 18.00 UTC, before asking for a dispatch.
- constraint: No relay stage, host replace, op resume, op rollback or workflow dispatch without a typed go naming the exact command.
- constraint: No inngest-host-replace before section 4 of the design ruling is done.
- constraint: No 14331 merge that moves, rotates or destroys a credential or state without a typed go.
- constraint: Export PU_TIERB 0 for local tests.
- constraint: PRs use Ref, never Closes, for 14331, 12158, 9927 and 10390.
