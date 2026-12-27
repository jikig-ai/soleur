# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-27-fix-jump-flip-preflight-web2-replace-plan.md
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
