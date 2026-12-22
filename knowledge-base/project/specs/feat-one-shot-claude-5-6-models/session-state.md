# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-22-feat-claude-opus-5-6-sonnet-5-6-models-plan.md
- Status: complete

run_health_dir: .soleur/runs/feat-one-shot-claude-5-6-models-20261222T102531Z

### Errors
- No step failed. Measurements were offline (mock API, dummy key) in a network-less sandbox on the workstation.
- Settings-source precedence is unmeasured; task 1b.1 blocks PR 1b on it.
- CPO sign-off on PR 1a and 1b was conditional; the conditions are in the plan. PR 2 needs its own sign-off.

### Decisions
- Three PRs (F1, G6): 1a sandbox enforcement on current pins (this branch), 1b pin bump, 2 id swap (closes #9250).
- Operator items pending: PR 2 comparison spend (at most about $15.30); release-age floor for PR 1b (no waiver assumed).

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:model-launch-review, claude-api, CTO, CPO and five review agents

## Work Phase (PR 1a)
- Status: code complete at b02d2d8f2f; only the post-deploy half of 1a.8 is open.
- Local image build found a real defect: `COPY --chmod=0444` made `/etc/claude-code` unreadable to uid 1001. Fixed, and guarded in the docker suite and the contract script.
- The deploy smoke in the built image: `pass` with `evidence=in_sandbox`, also with the shim off `PATH`; `shim_bypassed` with the settings file removed.
- Affected gate: NOT run. It queued behind other sessions for its whole budget (`AFFECTED_GATE_BUDGET_DEFERRED`, rc 6), so CI is the authoritative gate.
- Issues: #14551 (pins, then the id swap), #14552 (resumed sessions and stale context).
