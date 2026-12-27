# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261227-122824-2026-12-27-fix-jump-flip-preflight-web2-replace-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14586-preflight-web2-replace-20261227T081829Z
- cto_spawns=1

### Errors

- No confirmed green baseline of scripts/jump-flip-preflight.test.sh (stopped by a time limit just before its verdict, every line until then passed).
- The final filters were tested apart, not as one piece. Rows G (set-up case) and H have not run in the suite.
- deepen-plan ran with three reviewers instead of every agent.

### Decisions

- Every web_host_replace or web_host_create apply after the arm run counts as web-2's.
- _live_load reads every attempt and says bad for a completed bastion replace that may have applied without a boot verdict.
- Accepted limit: an unfinished bastion replace run is not seen by dr2 or --record-arm. staleness_tuple and f7_no_inflight stop the act.
- _jobs and the function names stay, for the merge with #14706.

### Components Invoked

- soleur:plan, soleur:plan-review, soleur:deepen-plan
- soleur:engineering:cto and three review agents


## Operator Constraints

- constraint: read-only script change plus tests, no production act, no workflow dispatch, no host replace
- constraint: Every production act needs my typed go naming the exact command
- constraint: First check what my parallel agy session has done. Do not repeat its work
- constraint: hold 14414 until the epic is done

## Review Phase

- Panel at 7b0f7a1754: 9 of 9 seats returned (class code, tier none from the plan, design-risk no), plus one coverage consult. cto_spawns=2 (the run's maximum).
- Structural-cause roll-up: findings 1, 2 and 3 are one gap, the guard reads a list of named jobs while the property is "no host changed"; the structural seat listed it. Findings 4 and 5 are one gap, an answer that is short or malformed was read as "nothing happened".
- Coverage consult: two leads, both dropped after a check. The replace and birth workflows refuse any attempt after the first and share one concurrency group, and the second lead needs a cancel in the seconds between two reads of one preflight.

| # | Severity | Seats | Origin | Finding | Disposition |
|---|---|---|---|---|---|
| 1 | P1 | structural | pre-existing | a bastion birth run is not read | fixed inline |
| 2 | P1 | structural | pre-existing | web-2's data disk can grow in a push apply, unseen | named in the header |
| 3 | P2 | structural, semgrep, quality, test-design | this PR | the workflow pins miss command forms, a new bastion job, git-data's volume and key, a second apply step | fixed inline (tests) |
| 4 | P2 | security, structural | pre-existing | run lists are not compared with `total_count`, a run without an id is skipped | fixed inline |
| 5 | P2 | security, pattern | this PR | a malformed bastion job list reads as "no replace" | fixed inline |
| 6 | P2 | security, quality, pattern, architecture | this PR | "no boot verdict, replace the bastion" is untrue for an unread or empty log and skips runbook steps | fixed inline |
| 7 | P2 | architecture | this PR | after a web-2 replace a new arm run fails until the new key pin is merged | fixed inline |
| 8 | P2 | test-design | this PR | edits that stay green: first page only, cancelled with a runner and no steps, cancelled with READY in the log, order of attempts, one web job missing | fixed inline (rows) |
| 9 | P3 | pattern, quality, history | this PR | ADR-289, a runbook row and three comments are stale, no census row | fixed inline |
| 10 | P3 | security | pre-existing | a zero end time counts as before the arm | fixed inline |
| 11 | P3 | pattern | this PR | `GD_Q` calls a never-started job unreadable, no reason given | reason added |
| 12 | P3 | simplicity, quality | this PR | `BR_Q` clauses, helper arguments, a dead log fixture, a redundant pin field | fixed inline |
| 13 | P3 | quality | this PR | `GD_Q` and `_gd_apply_since` are git-data names | no rename (ruled) |
| 14 | P3 | structural | this PR | a second host-changing step under another name inside a pinned job is not seen | closed: no such step exists, and the pin's comment names what it does not read |

### Fix round 1 (over 7b0f7a1754..a8d77a7930)

9 of 9 seats returned: 1 P1, 2 P2, the rest P3. No seat found an input that the fix turned from `bad` or `unverified` into `ok`. The P1 and both P2 are one gap: `BR_Q` got a check of the whole answer in the first fix and its two neighbours did not. The class fix is one shared check, `JOBS_WHOLE`, for both job reads, and id and date checks inside `RUNS_ALL_Q`.

| # | Severity | Seats | Origin | Finding | Disposition |
|---|---|---|---|---|---|
| 15 | P1 | structural, security (P2) | pre-existing | `GD_Q` counts job rows, so a job listed twice hides a missing one | fixed inline, `JOBS_WHOLE` |
| 16 | P2 | structural, and as P3 security, simplicity, semgrep, pattern, architecture, test-design | pre-existing | a newest run without a date sorts last, so an older READY run is read | fixed inline, `RUNS_ALL_Q` |
| 17 | P3 | security | pre-existing | a bastion job without a step list or conclusion reads as "never ran" | fixed inline, `JOBS_WHOLE` |
| 18 | P3 | quality, pattern | pre-existing | a `success` whose only step is a cancelled set-up reads as "never ran" | fixed inline |
| 19 | P3 | quality, history, pattern, architecture | this PR | a failed birth is sent to the replace section, and nothing says only a newer READY run clears it | fixed inline (texts, runbook row) |
| 20 | P3 | test-design, simplicity, semgrep | this PR | list edits that stay green, `fx_jq` hides a failed jq, a label counts five forms for four | fixed inline (rows) |
| 21 | P3 | structural | this PR | a job that replaces only the bastion's host key is not seen by the pin | fixed inline (pin) |
| 22 | P3 | semgrep, test-design | this PR | `gd_pin` misses a bare web target followed by a variable or a comment | closed: no workflow has one, and the pin's comment names the limit |
| 23 | P3 | quality | this PR | a zero step end is reported as "applied after the arm run began" | closed: it is `bad` on purpose, an apply that ran with an unreadable end |
| 24 | P3 | quality, simplicity | mixed | header wording, the rename comment, an unreachable line | fixed inline |
| 25 | P3 | pattern | this PR | the plan quotes the first version of `BR_Q` | note added in the plan |
| 26 | P3 | structural | pre-existing | a direct call to the Hetzner API is not seen | closed: named in the header |

### Verification pass (one seat, cedb72db27)

0 P1, 0 P2, 4 P3: every fix closes its finding and no input became `ok` without good reason. The four are wording only and stay as they are, because a code edit after this pass costs a full class panel (`fix-round-cap: escalate escalations=0 cap=2 source=tally shas= post_cap=0`). They go to the comment on #14586:

- V1: the `BR_Q` comment "A success always counts" leaves out the skipped apply step (a `plan_only` birth), which the sentence after it names.
- V2: `connector_census` still names only "Recovering a failed replace" after a failed birth; the runbook row it leads to names both.
- V3: a test comment says each short run list reads `ok` without the check; 4 of the 12 rows read `unverified` with another text.
- V4: row 17 above credits `JOBS_WHOLE` for a missing step list; `.steps[]` in `BR_Q` is what refuses it.
