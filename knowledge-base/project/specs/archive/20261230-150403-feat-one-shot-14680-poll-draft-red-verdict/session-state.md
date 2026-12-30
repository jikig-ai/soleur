# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-30-fix-merge-poll-draft-red-verdict-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14680-poll-draft-red-verdict-20261230T094250Z

### Errors

None. Caveats: the final fence version was not traced, the resolver change was reviewed on paper only, and three agents ran instead of the full fan-out.

### Decisions

- The poll calls `ci-head-verdict.sh verdict <pr> --ready-run`; a finished ready run whose newest own `test` row is red outranks a green manual run.
- Five failed verdict reads in a row are tolerated; the sixth takes the red row at face value.
- The queue wait asks the resolver itself once per tick.
- The same gap in the required-set read stays out of this PR; a follow-up issue is owed at ship time.

### Components Invoked

soleur:plan, soleur:deepen-plan, soleur:engineering:cto

## Operator Constraints

- constraint: The machine is contended, load 25 to 60 on 16 cores. CI is the gate for the full battery only, the pre-ready checks, the ratchet lane and its workflow suites still run locally, systemd-run, 2 cores, 4 GB.
- constraint: Start the lane only when the load is below 16. Never drop a test to save time. CI pins Terraform 1.10.5.
- constraint: Review-Evidence in the machine format, review seats run no gh, doppler or ssh. Technical forks go to soleur engineering cto.
- constraint: If a PR leaves the merge queue, check whether it merged or failed before reporting progress.
- ci-is-the-gate: CI is the gate for the full battery only

## Technical rulings

- cto_spawns=1 (2026-12-30: which own `test` row counts; accepted gap: attempt 1 red, attempt 2 cancelled and a manual run green keeps the green)
- cto_spawns=2 (2026-12-30: seven review findings in one batch, see decision-challenges.md; the cap of two is reached)

## Review: accepted without a change

- ARCHF-1: with no queue rule, a tick whose `gh pr checks` read fails has no red row to hold, so it syncs as before (the scan is fail-open by design).
- ARCHF-2: a red `test` that is not a required check also holds the sync for at most five failed verdict reads (row V23 pins the bound).
- FR-4 / AN-4: a held tick prints no extra line. The hold is at most five ticks, the heartbeat goes on, and `ready-run-wait.md` describes it; the ship fence has no bytes for one.
- S1 to S3 (simplicity): one temp file and row V18 stay (the acceptance criteria name V18); `tp` is gone.
- SE-4: with a valid plugin root but no readable resolver, the wait does not ask and expires as before. No row pins it.
- VF-1 to VF-3 (verification seat, text only, no behaviour): two sentences in `ready-run-wait.md` and one each in `queue-mode.md` and ADR-270 were corrected with the M40 fix below (VF-1, VF-2). The plan's row table is as planned, not as built: V26 has four rows, V20 runs five errors, `no-run`, five errors, `pending-full`, one error, and V7b and V13c were added in review.

## Review Phase

- full panel 11/11 on db63407a02; fix round 1 6/6 on fb803d92cb; verification seat 1/1 on a4ef291ad3; 0 P1 throughout, no open P2.
- Whole resolver run after the verification seat: one failure, M40. Its anchor matched twice because `ready_run_overrules` repeats
  `if length == 0 then "none"`. Test-only fix (longer anchor); M40 is red on row V26 again and all mutants land. The fix came after
  the verification pass, so it goes to an escalated class panel. VF-1 and VF-2 are corrected in the same commit.
- Follow-up for the required-set read (`rs_vo=`): #15012.
- Scoped advisor consult before ship: complete; its three open questions (run id initialised, verdict reset per tick, steps 3 to 5
  read only the run) were checked in the code and hold.
- Escalated panel 11/11 on 41eac4b355: 0 P1, 0 open P2, 11 P3 (9 text, 2 missing rows), carried to #15012. One seat graded the arming sentence
  in `ready-run-wait.md` P2; regraded P3 because a green `test` is always a full result (resolver header, step 2), so arming on `green-test` is
  safe, and the security seat found that the sentence does not loosen arming. Its second finding (no readability check) is refuted: `VERDICT_OK`.
- Incident scan before ready: it matched two unrelated lines of the plan, a quoted manual sentence and "live" about a test run. There was no
  incident: both events of the issue are early stops of a developer tool, without any effect on a service or a user. The quote is now a paraphrase.
- Pre-ready guards on fd99795dcc: the token sweep and the vitest pair were red on one row, W4b of `plugin-root-anchoring.test.ts`: `ship/SKILL.md`
  linked `ready-run-wait.md` with a relative path. The fix comes after the escalated panel, so it owes a second one (`fix-round-cap: escalate
  escalations=1 cap=2 source=tally shas=23b73b21a8 post_cap=0`). As that panel runs anyway, the 11 P3 points carried to #15012 are fixed in the same
  commit; only the `rs_vo=` read stays there. New rows V20c and V32: green on both fences, red on the broken fence that each one is for.
- On 5544c68da0: poll suite whole 4089 pass, 0 fail; every repo guard green (token sweep, repo scan, grep-q, vitest pair, trio census, tag authorship,
  skill budget, kb consumers).
- Second escalated panel 11/11 on 5544c68da0: 0 P1, 0 open P2, 11 P3, all text. `fix-round-cap: capped escalations=2 cap=2 source=tally
  shas=9f03954840,23b73b21a8 post_cap=0`, so they are filed in #15012 and not fixed here. The history seat graded one P2 (`queue-mode.md`: "a tick whose verdict could not
  be read neither counts nor resets" beside "a failed read is an idle tick"); regraded P3, because the first clause is about the scan's verdict and
  the second about the wait's own ask, which is what the fence does; the seat names P3 for that reading. One P3 is a step back made by 5544c68da0:
  the strict-question rule in `queue-mode.md` now asks for the verdict, but the expiry pushes in the same tick, so the verdict describes the new head.
