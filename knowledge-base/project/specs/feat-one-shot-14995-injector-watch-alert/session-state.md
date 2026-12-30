# Session State

run_health_dir: .soleur/runs/feat-one-shot-14995-injector-watch-alert-20261230T184000Z
cto_spawns=2

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-30-chore-route-injector-watch-alert-plan.md
- Status: complete (planning agent; two reviewers; research inline because the machine is loaded)

## Operator Constraints

- constraint: Do not merge, do not arm auto-merge, do not start any apply. FLAG_CREDENTIAL_BROKER stays off everywhere; change no flag, Flagsmith or Doppler value.
- constraint: Use Ref, never Closes, for 11637, 13946 and 14436. 14995 may be closed only when its own Done when holds.
- constraint: This repository is public. For findings still open in the pin write counts only, never advisory ids or module names.
- constraint: Do not touch feat-one-shot-broker-host-prep-11637, feat-merge-only-approval, feat-one-shot-12668-cc-sandbox-read-only-token, feat-14436-iron-proxy-repin. Keep edits in sentry/README.md and alert-reference.json small and name the overlap with PR 14988.
- constraint: Do not edit iron-proxy-image.provenance.md, fetch-iron-proxy-binary.sh or the egress-chain test files. Post nothing upstream.
- constraint: Technical forks go to the CTO agent, legal ones to the CLO agent. Do not ask the user.
- ci-is-the-gate: run only the tests for the files you change, one suite at a time, and leave full suites to CI
