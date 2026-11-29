# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-11-29-fix-tunnel-origin-console-reads-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13149-tunnel-origin-console-reads-20261129T092118Z

run_health_dir: .soleur/runs/feat-one-shot-13149-tunnel-origin-console-reads-20261129T092118Z

### Errors

None (plan-review panel, functional-discovery and repo-research agents skipped, sized to the change).

### Decisions

- One tuple expression decoded with jq fromjson; guards are `|| VAR=""` on the decodes and `|| CONSOLE_RC=$?` on the read; both regexes unchanged (CTO ruling).
- Both doubles print only the last result; real-binary rows added (CTO ruling).
- Sweep found no other piped multi-expression reader.

### Components Invoked

soleur:plan, soleur:deepen-plan, soleur:engineering:cto, learnings-researcher, test-design-reviewer, code-simplicity-reviewer

## Merge hold (2026-11-29)

- The #12931 merge freeze (cloudflare-account-migration.md, CTO D5): do NOT mark ready, arm auto-merge or queue PR #13155 until the freeze no longer covers it, or the owner's written acceptance is on #12931. Re-read #12931 before any merge step. Ruling recorded 2026-11-29 (comment 7254443759): may merge if the final diff triggers no apply; re-check all four conditions on the final diff, then tell soleur-5b when merged.

## Review hold (2026-11-29)

- Phase: review, held before any seat. Remaining: land #13101 in its own session, then rebase, scan, review panel, QA, compound, ship.
- review-scan-gate.sh: two full-list runs SIGKILL (137), no receipt; one run under a 500 s timeout of mine, `refuse`. Consistent with #13098. Ruling D4 in decision-challenges.md. #13121 is merged. (Superseded below: #13101 has merged.)
- 2026-11-29 #13101 merged 16:51:39Z as c30d64e345; rebased by 17:28Z, stub hunk ported to argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh (driver unchanged, EXPECTED_TESTS 833); hold spent, pending an ok receipt on this head.
- Until a full-list `ok` receipt: draft only, no seats, no review trailer, no ready, no merge. Void if the owner types a go naming the exemption, or #13101 closes or changes its semantics.
- The trio census reds on expiring tier-a rows from 2026-12-01 (#13102); a miss needs a ruled `Re-date:` first.
- Affected gate: no verdict on either run (first: 148 suites unaccounted, kills; second: stopped by me at 20 min, superseded by the rebase). Owed on the rebased head.
- CI on 5a5b8241a5 at last read: red only on leg 3/4 (#12787) and `test` (draft: full battery owed at ready), 2 pending.
- Infra comment 7255353832: this fix must merge before the #12931 reopen, with the skip-apply token.

## Merge checks (CTO ruling D7, 2026-11-29)

Before arming, on the final head:

- No `D5-REOPEN-REVIEW` comment on #12931 and no `manual-rerun` started, else stop and tell soleur-5b. A drift run created before the merge-triggered runs finish is disqualified for step 6.
- The skip token is alone on a line of a commit message in the PR (the queue squashes commit messages, so a PR-body line does nothing).
- No `.tf` file, no `apply-deploy-pipeline-fix.yml` path, no migration.
- No release or host-group run in flight; `/health` `build_sha` equals the last released SHA and its `verify-peer-deploy` succeeded; `apply-deploy-pipeline-fix` still green.
- The PR body says the merge can cut a release and deploy.

After merge: `apply-web-platform-infra` runs `preflight` only; no `apply-deploy-pipeline-fix` run; release, `deploy`, `live-verify`, `verify-peer-deploy` and `release-outcome` green and `/health` `200` at the merge SHA if `deploy` ran; no Sentry `host_identity source=key-absent`; post SHA and times on #12931; message soleur-5b and ask it to check that every queued infra PR carries the skip token, since this merge removes the accidental block on the SSH stage. Any red or any apply: stop, post, CTO ruling. Never `manual-rerun`.

## Operator Constraints

- constraint: never SSH
- constraint: never read a live secret
- constraint: Ref, never Closes, for 12008 and 9421
- constraint: no production dispatch without the owner's typed go naming the exact command
- constraint: one PR and one session each; end with Needs-you and a resume prompt
