# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2027-01-01-fix-store-save-refused-after-merging-older-branch-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-15060-store-shallow-push-20270101T133534Z

### Errors
- The production count of 4 unresolved deltas was not reproduced (5 or 7 in replays). The gap stays open.
- The repair after a failed helper push and the cap of 100 old tags are not replayed yet; AC9, AC13 and AC19 test them first.
- preflight-discoverability-test.test.ts needs one line for this plan (first build task).

### Decisions
- One helper commit pushed alone with a temporary shallow file, then the pushes of today unchanged, then the helper is deleted.
- Helper lease from the newest listing; one repair per save; a save marked by a shutdown never clears its own marker.
- Store pushes override push.recurseSubmodules, push.followTags and push.gpgSign.
- No file under apps/web-platform/infra changes in this PR.
- Proof from telemetry through a follow-through script; the issue stays open until then.

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan; CTO, CLO and CPO agents; six review agents

## Operator Constraints

- constraint: Every production act needs my typed go naming the exact command, including each dispatch and each merge that starts a production apply or release.
- constraint: Technical forks go to the CTO agent, legal wording to the CLO agent.
- constraint: Run independent slow test suites in parallel, without skipping any.
- constraint: Until the 15060 fix is live, no web-2, git-data or bastion replace, no wiping of workspace volumes or the git-data store, no deleting of kept generations.
- constraint: Until 15072 is done, no cf-lb-overlay mode serve for web-2.
