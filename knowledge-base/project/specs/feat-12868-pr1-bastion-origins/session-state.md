# Session state — #12868 step 4 PR 1

## Where it stands (2026-12-29)

- PR #14943, draft, branch `feat-12868-pr1-bastion-origins`. The build is complete (`tasks.md` sections 1 to 4).
- Next: the review, then compound and ship up to a ready PR.
- #14925 was an open draft, not on `main`. If it is still not there when this PR is ready, this PR and its replace go first and
  #14925 waits until after that replace. If it lands first, merge `origin/main` here and re-base the assertion floors in
  `bastion.test.sh`, `bastion-connector.test.sh` and `bastion-runcmd-rehearsal.test.sh`.

## Holds

- Every merge, dispatch and production act needs the owner's typed go naming the exact one-line command.
- V-4 to V-7 (#13918) are in this PR and must be on `main` before any bastion replace.
- Just before the real replace: no release or redeploy running, and merge none until the census reads two connectors again.
- No `mode=serve` dispatch before PR 3 merges.
- #14408 and #14414 stay on hold. The branches of #14706 and #14925 are not to be touched.

## Not proven before the replace

- The live cloudflared `tunnel run` under the new egress rows, and web-2's `:9443` dialled from the bastion. The replace run's
  connector check reads both from the new host's own events.
- The Sentry rule has never fired: its contract test compares names only.
- The runbook's V-7 check ran against stubs, not against live Sentry.
