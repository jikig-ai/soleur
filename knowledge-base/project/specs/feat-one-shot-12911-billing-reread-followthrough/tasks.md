---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-01-chore-sentry-billing-reread-followthrough-12911-plan.md
issue: 12911
---

# Tasks: Sentry billing re-read follow-through on #12911

Derived from the plan after plan review. The PR references #12911 with `Ref`, never a closing
keyword.

## 1. Setup

- 1.1 Re-read the verdict table, the exit-5 messages and Test Scenarios in the plan.
- 1.2 Confirm `plugins/soleur/test/lib/git-fixture-env.sh` and the curl shim pattern in
  `scripts/followthroughs/anthropic-admin-key-6297.test.sh`.

## 2. Failing suite first

- 2.1 Write `scripts/followthroughs/sentry-uptime-billing-12911.test.sh`: curl PATH shim recording
  argv and stdin, fixture repo under `git_fixture_env` with the probe copied in and
  `refs/remotes/origin/main` via `git update-ref`, direct exec under `env -i`, cases T1-T22, T24,
  T27, T28, canary check on every case, anti-vacuity floor.
- 2.2 Run it with no probe present and confirm it fails.

## 3. Probe

- 3.1 Create `scripts/followthroughs/sentry-uptime-billing-12911.sh` from
  `plugins/soleur/skills/ship/references/followthrough-stub-template.sh`: header (exit contract,
  credential posture, local-run recipe, closed-set note, `RETIREMENT:` line), narrowed xtrace hatch,
  `_bearer_ok`.
- 3.2 API read: pinned URL, curl on stdin config, size and time caps, body under `mktemp -d` with an
  EXIT trap; jq validation emitting `floor | tostring`; bash `^[0-9]+$` re-check.
- 3.3 Ledger read: `git rev-parse --verify -q origin/main`, `git show origin/main:knowledge-base/operations/expenses.md`,
  anchored row regex, exactly-one-match rule.
- 3.4 Verdict chain V1-V9 with `rc=3` initialised and a final `else`; messages A and B; summary line
  printed last; output under 3,500 bytes.
- 3.5 `chmod 755` both files; `git add --chmod=+x`.

## 4. Registration and gates

- 4.1 Add the `run_suite "scripts/sentry-uptime-billing-12911"` line to `scripts/test-all.sh`.
- 4.2 Run `python3 scripts/regenerate-shard-manifest.py --incremental --write`.
- 4.3 Bump `BASELINE_DECLARED_PROBES` in `plugins/soleur/test/preflight-discoverability-test.test.ts`
  to the measured `Received` value, with the PLACEMENT / TRUTH / NO SUBSTITUTE comment.
- 4.4 Run the suite, `scripts/lint-followthrough-varq-ban.sh`,
  `scripts/lint-shell-trace-credential-refusal.py`, `scripts/followthrough-exec-bit.test.sh`,
  `plugins/soleur/test/scripts-shard-totality.test.sh`, the bun ratchet test, and `shellcheck`.
- 4.5 Live read-only run with the local-run recipe; expect exit 2, `uptime_usage=5`,
  `ledger_amount=54.06`, `derived_amount=54.06`; paste the output into the PR body.

## 5. After merge (agent-run)

- 5.1 Confirm the probe is on `origin/main` and #12911 carries no directive yet.
- 5.2 Append the final directive (`earliest=2026-12-17T00:00:00Z`, `secrets=SENTRY_ACTIONS_RO_TOKEN`)
  and add the `follow-through` label in one `gh issue edit`.
- 5.3 Re-run `parse_directive` from `scripts/sweep-followthroughs.sh` against the live body; expect
  exactly the three lines and no `__sweeper_meta__` line; confirm the label.
- 5.4 Comment the parser output on #12911 and leave it open.
