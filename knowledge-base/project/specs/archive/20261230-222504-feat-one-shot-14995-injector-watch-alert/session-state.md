# Session State

run_health_dir: .soleur/runs/feat-one-shot-14995-injector-watch-alert-20261230T184000Z
cto_spawns=2 (planning and plan forks); the review's dissent batch was one more consult of the same agent

## Plan Phase

- Plan file: knowledge-base/project/plans/archive/20261230-222504-2026-12-30-chore-route-injector-watch-alert-plan.md
- Status: complete (planning agent; two reviewers; research inline because the machine is loaded)

## Operator Constraints

- constraint: Do not merge, do not arm auto-merge, do not start any apply. FLAG_CREDENTIAL_BROKER stays off everywhere; change no flag, Flagsmith or Doppler value.
- constraint: Use Ref, never Closes, for 11637, 13946 and 14436. 14995 may be closed only when its own Done when holds.
- constraint: This repository is public. For findings still open in the pin write counts only, never advisory ids or module names.
- constraint: Do not touch feat-one-shot-broker-host-prep-11637, feat-merge-only-approval, feat-one-shot-12668-cc-sandbox-read-only-token, feat-14436-iron-proxy-repin. Keep edits in sentry/README.md and alert-reference.json small and name the overlap with PR 14988.
- constraint: Do not edit iron-proxy-image.provenance.md, fetch-iron-proxy-binary.sh or the egress-chain test files. Post nothing upstream.
- constraint: Technical forks go to the CTO agent, legal ones to the CLO agent. Do not ask the user.
- ci-is-the-gate: run only the tests for the files you change, one suite at a time, and leave full suites to CI

## Review Phase

- Panel at 6d17687edf: 11 seats. Fix round 1 at 002d4ee7c3: 5 seats. Second fixes at a9be15d154, read by one verification seat.
- QA: no browser scenarios. A run of the watcher started by hand on the branch (52838832728, commit 002d4ee7c3) was green, wrote
  `findings=clear`, and skipped both check-in jobs. The other scenarios are rows of the watch and probe suites.
- Compound: one learning, one line in the plan skill's sharp edges. Archival waits for ship.
- Third fixes at a714316977 (after the verification seat, one P2 in the runbook) went to a panel of 10 seats: 0 P1, 0 P2, 9 P3.
- Full CI at a6f4d5922a: `test-scripts (12/12)` red. The probe was missing in the sweep over credentialed curl calls, which a privacy plugin
  refuses to run locally. Fixed together with the P3s that need no new ruling, then read by a second panel.
- Second panel at 8ecb62c134: 10 seats, 0 P1, 0 P2, 5 distinct P3, listed in decision-challenges.md. The round cap is reached.
