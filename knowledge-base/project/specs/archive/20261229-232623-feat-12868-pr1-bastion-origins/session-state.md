# Session state — #12868 step 4 PR 1

## Where it stands (2026-12-29)

- PR #14943, draft, branch `feat-12868-pr1-bastion-origins`. The build is complete (`tasks.md` sections 1 to 4).
- The full review panel (11 seats, reviewed commit `2e7a73b15a`) has reported. Its two P1s were the Sentry trigger that Sentry
  refuses and the template key list in `terraform-target-parity.test.ts`. The three dissents were ruled by the CTO agent
  (`decision-challenges.md`). Fix round 1 (six seats over `2e7a73b15a..5922bfd1ea`) found no P1; its findings are fixed in
  `5b1746fbf8`. The verification seat on that commit found no P1; its four findings are fixed in the commit after it (ruling 6).
  Escalated panel 1 (11 of 11, over `2e7a73b15a..c0db2d322a`) found no P1. Its main P2: with curl's retry limit a throttled send
  ended rc 0, so a lost id read as sent; the sender now requires HTTP 200. Its findings are fixed in the commit after that
  round's attestation. Escalated panel 2 (11 of 11, up to `a0db3a63ed`) found no P1; its three
  P2s were runbook remedies and are fixed in the commit after its attestation. The cap of 2 panels is reached: that
  commit (`ce92bd9d54`) got one seat, which found no P1. Its P2 and P3s are filed as #14960, as the cap rule requires.
- The live bastion is server `183056769` (replaced 2026-12-26, read from its daily ids on 2026-12-29). Read it again before a dispatch.
- #14925 is on `main` (2026-12-29) and merged into this branch, so this PR builds on top of it. The floors are re-based. The bastion replace
  after this PR is also step 1 of #14932 (cloudflared 2026.12.2).

## Holds

- Every merge, dispatch and production act needs the owner's typed go naming the exact one-line command.
- V-4 to V-7 (#13918) are in this PR and must be on `main` before any bastion replace.
- Just before the real replace: no release or redeploy running, and merge none until the census reads two connectors again.
- No `mode=serve` dispatch before PR 3 merges.
- #14408 and #14414 stay on hold. The branches of #14706 and #14925 are not to be touched.

## Not proven before the replace

- The live cloudflared `tunnel run` under the new egress rows, and web-2's `:9443` dialled from the bastion. The replace run's
  connector check reads both from the new host's own events.
- The Sentry rule has never fired: its contract test compares names and shape only.
- The runbook's V-7 check ran against stubs, not against live Sentry.

## Operator Constraints

- ci-is-the-gate: CI is the gate for the full battery only; the pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run.
