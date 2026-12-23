# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261223-150712-2026-12-22-fix-factory-runner-guards-apply-wrapper-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14501-runner-guards-apply-wrapper-20261222T210818Z

### Errors

None unresolved. Main moved during planning (8d75a1bc50 changed scripts/lib/test-affected-paths.sh, also edited by VF-3). show/output/apply with only the AWS state keys is untested against the real s3 backend; Apply 0 is the first real use.

### Decisions

- CTO rulings D1 to D5 are in decision-challenges.md (static window via main.test.sh --guard-only once per run, tree check including ignored files, per-stage plan credentials, revert-worker set).
- One PR kept despite the split threshold, because the #14500 ruling fixed its contents.

### Components Invoked

soleur:plan, soleur:deepen-plan, soleur:engineering:cto (twice), learnings-researcher, spec-flow-analyzer, code-simplicity-reviewer, architecture-strategist, security-sentinel, test-design-reviewer

run_health_dir: .soleur/runs/feat-one-shot-14501-runner-guards-apply-wrapper-20261222T210818Z

## Operator Constraints

- constraint: Never run terraform apply, never plan against real state, never create Hetzner resources, never read Doppler secrets, unless I give an explicit per-command go inside step 2.
- constraint: A Doppler probe uses an invalid token (dp.st.invalid) against a non-existent name, never an empty token.
- constraint: Review seats make no live credentialed probes and run no gh, doppler or ssh.
- constraint: Merge holds: use Ref #N for #14504 until its last part merges.

## CTO Spawns

cto_spawns=2

## Review ledger (panel on 40dc65a8fc, 11 seats, 0 P1)

Reports: `.soleur/runs/feat-one-shot-14501-runner-guards-apply-wrapper-20261222T210818Z/seats/`.

| Raw finding | Defect key | Seats | Planned |
|---|---|---|---|
| CQ-1, AS-6b | a stopped host is not named after a failure | code-quality, architecture | wrapper |
| CQ-2, CQ-4, PR-2, CQ-5, CQ-6, PR-3 | a failure's cause is discarded | code-quality, pattern | wrapper |
| CQ-3, CQ-9 | preflight reads an error or `false` as another answer | code-quality | wrapper |
| SEC-1, SEC-4, PR-6, CQ-12, AS-6a | the token revoke races or follows a server create | security, pattern, code-quality, architecture | wrapper, CTO ruling |
| SEC-2 | non-Terraform children inherit every credential | security | wrapper |
| SEC-3 | saved plans outlive a refused run | security | wrapper |
| SE-3, SE-4 | Terraform inputs outside the tree check | structural | wrapper |
| AS-4 | rotation sets admitted at `host` | architecture | wrapper |
| CQ-8, PR-5, AS-7, CS-3, CS-4 | header or comment does not match the code | code-quality, pattern, architecture, simplicity | wrapper |
| SE-1, SE-2 | static-window rules miss `dynamic "rule"` and the template | structural | static window |
| T1 to T10, CS-1, AS-2 | the suite accepts a broken wrapper | test-design, simplicity, architecture | suite |
| AS-1, AS-5, CQ-7, AS-3, PR-1, PR-4, SEC-5, CQ-11, AS-8, CQ-10 | runbook, ADR or README gap | architecture, pattern, security, code-quality | records |
| AS-9 | null DNS token unproven | architecture | measured by the lead: plan rc 0 on Terraform 1.10.5, provider 5.30.0; comment corrected |
| F-01 | `plan.` prefix check dropped | git-history | refuted: the next line requires `plan.<tree id>.XXXXXX` |
| F-02 | a `docs` commit carries test rows | git-history | none: the PR is squashed, the body lists them |
| F-03 | PR body section list | git-history | PR body |
| CS-2 | the re-plan sentinel check is redundant | simplicity | kept: its message names the cause |

### Fix round 1 (range `40dc65a8fc..b556b1d96e`, 7 of 7 seats, P1/P2/P3 0/4/15)

First-panel findings: all closed, except SEC-4 and CQ-2 (partly, closed by this round's fixes) and F-03 (a PR-body edit).

- SEC-F1, CQF-1, AS-11, PR-11: a signal during the apply hid its result. INT and TERM are recorded until the result is known. class=lost result round=1 class-fix=landed run-time-binding=n/a
- SEC-F2: the end of a log could print the tunnel secret as a resource id. Ids are withheld from every printed log line. class=log output round=1 class-fix=landed run-time-binding=n/a
- AS-10: runbook 7.2 step 2 named a set that Guard 1 refuses after step 1. The note states the constraints; #14327 rewrites 7.2. class=later-PR prose round=1 class-fix=landed run-time-binding=n/a
- P3, all fixed: SEC-F3 and CQF-2 (second signal), SEC-F4 (plan used by a killed run), CQF-3, AS-12 and PR-9 (server already off), PR-7, PR-8, PR-10, N1 to N4 (missing rows).
- One-time mutants for these fixes: 9 run, all red.

### Fix round 2 (range `b556b1d96e..c80349aa64`, 6 of 6 seats, P1/P2/P3 0/4/18)

Round-1 findings: all closed, except PR-8 and PR-10 (partly, closed by this round's fixes).

- CQG-1, AS-15: the script named the wrong token to keep when a ruling completes a failed apply. It names the run that created the server now in the state. class=remedy text round=2 class-fix=landed run-time-binding=n/a
- CQG-2, SEC-G1, AS-13, AS-14, SEC-G4: the killed-run refusal covers a run that is still active, comes before the "re-plan" text, and gives the count command. class=remedy text round=2 class-fix=landed run-time-binding=n/a
- Test F1: the INT rows failed when the suite started with SIGINT ignored. The wrapper runs with default signals in the suite. class=test environment round=2 class-fix=landed run-time-binding=n/a
- Shellcheck seat P2 and SEC-G3: other id formats at the end of a log. Without an error, only lines that hold no value are printed. class=log output round=2 class-fix=landed run-time-binding=n/a
- P3, all fixed: PR-12 to PR-14, AS-16, CQG-3 to CQG-6, SEC-G2, F2, F3. The SC2086 rows are deliberate splits that predate the range.
- One-time mutants for these fixes: 7 run, all red.

### Verification pass and escalation (2026-12-23)

- Verification pass on `e574b4373f`: 1 seat, 0/0/1 (V-1, the condition in the used-plan refusal). All round-2 findings closed.
- The lead's own acceptance check then found a regression that no seat saw: the new killed-run row in `runner-scripts.test.sh` moved and removed a path through unguarded variables, so `fixture-relative-assert.test.sh` was red (61/2). The round-2 fix commit had not re-run that ratchet. class=test fixture path round=3 class-fix=landed run-time-binding=n/a
- `fix-round-cap: escalate escalations=0 cap=2 source=tally shas= post_cap=0`: the fix for both goes to an escalated class panel over `40dc65a8fc..HEAD`.
- `scripts/test-affected-kb-consumers.test.sh` timed out once at 570 s with no output (machine load about 40); re-run with a longer limit.

### Escalated round 1 (range `40dc65a8fc..3135a90316`, 11 of 11 seats, P1/P2/P3 0/1/5)

- SE-1, SEC-H1 (P2, two seats): the time from which a heartbeat counts was taken before the mint and the shutdown, so a heartbeat of the replaced host could count as the new host's and release `--revoke-others` (AP-027). It is now taken right before the apply, and the re-arm texts count from the moment they are printed. The early stamp is older than this PR. class=stale time anchor round=4 class-fix=landed run-time-binding=n/a
- CQE-1: a signal during the heartbeat pause hid that the heartbeat may be paused. The flag is set before the call. class=lost result round=4 class-fix=landed run-time-binding=n/a
- TDE-1: no row covered the stderr redirect in `cleanup`. AS-17 and AS-18: the runbook names the directory of the second `apply.log` and the run time of an `--apply`. PR-15: PR body. All fixed.
- Correction to the round-1 ledger above (git-history L1): signal recording, the killed-run refusal and the already-off check landed in `c80349aa64`, not in `b556b1d96e`. The "9 mutants" line covers only what `b556b1d96e` held.
- Mutants for these fixes: one copy with all five edits reverted; each of the five new rows is red on it.
- `scripts/test-affected-kb-consumers.test.sh` re-run: 32 passed, 0 failed.
- `fix-round-cap: escalate escalations=1 cap=2 source=tally shas=750e45dfba post_cap=0`

### Escalated round 2 (range `40dc65a8fc..8d59332e8e`, 11 of 11 seats, P1/P2/P3 0/0/3)

- All findings of escalated round 1 closed. PR-16 (PR body numbers) fixed in the PR body.
- Carried on #14501, not fixed here (P3 after the escalation cap): AS-19 (two "pending revoke" texts print no start time) and TDE-2 (the host-replace row does not notice an empty start time; the script then fails safe).

## Ship Phase

- Preflight 2026-12-23: no FAIL. Check 4 skipped because the operator forbids Doppler reads. The plan's probe command was rewritten without shell operators; its output is unchanged.
- Advisor consult: complete, no P1. Two P2 and one P3 are carried to the next PR that edits `runner-apply.sh` (the review cap is reached and none loses data): the mint re-plan does not compare `--dispatch-mode` with the reviewed plan; the result of an apply whose terminal closed is not kept on disk; `apply` has no `-lock-timeout`.
- CMO disposition: skip.
