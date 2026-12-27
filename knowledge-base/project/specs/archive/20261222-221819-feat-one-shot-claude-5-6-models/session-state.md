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

## Review Phase (PR 1a)

- Panel at 67ab77b0e3: 16 of 16 seats, 0 P1 / 22 P2 / 57 P3 raw. dedup: 79 raw → 40 unique.
- structural-cause roll-up: a new verdict reason was added, but not every place that explains reasons was updated (runbook, synthetic, deploy row, follow-through). Fixed together in a49b6610c7. The observability seat should have listed them all.
- cto_spawns=2 (used).
- Seat prefixes: AN agent-native-reviewer, A architecture-strategist, CQ code-quality-analyst, CS code-simplicity-reviewer, DI data-integrity-guardian, GH git-history-analyzer, OC observability-coverage-reviewer, PR pattern-recognition-specialist, PO performance-oracle, SS security-sentinel, SE structural-enumeration, TD test-design-reviewer, TS typescript-reviewer, UI user-impact-reviewer.

| findings | defect | fix |
|---|---|---|
| PR-2 CS-4 / CS-5 / AN-3 / PO-1 / UI-1 / UI-4 A5 / SS-4 SE-9 TS-1 / TD-1 / DI-1 TD-2 TD-3 PR-5 SS-5 | session gate: grouping, throttle, order, sync outcome, copy, shim binary, untested paths | 61edf806bc |
| CQ-1 SS-2 / CS-3 TD-5 SE-8 GH-2 / CQ-3 SS-3 SE-1 / CS-1 TD-6 / CS-2 / CS-6 / CS-7 / CQ-5 PR-6 | probe verdict order and evidence, build-check red rows, unwired block, wording | 32113c57f6 |
| AN-1 OC-1 PR-1 / A1 AN-2 DI-3 UI-2 / AN-4 / AN-5 A4 OC-4 PR-3 GH-1 / OC-2 OC-6 PR-4 PR-7 / OC-5 / A6 / A7 CQ-4 DI-2 OC-3 / SS-6 SE-7 / PO-2 / TD-7 PR-8 / A2 / A3 UI-3 / UI-5 | everything that explains or consumes a verdict; rollback; plan text | a49b6610c7 |
| SS-1 SE-2 | settings source above the admin file | G3: blocking task 1b.1 of PR 1b |
| A8 | canary that refuses every session is still promoted | advice for PR 1b's deploy gate |
| SE-3 / SE-4 | call-site census, OpenCode without bwrap | pre-existing: residual recorded in the test; #9773 |
| CS-8 CQ-2 TD-8 / PO-3 / SE-5 / SE-6 / TD-4 / UI-6 / UI-7 | two-call rows stay in the docker suite; one log row per refusal, like its siblings; by design; the rest is polish | accepted, not fixed |

- Cron allowlist hook: unaffected by the settings file (ADR-075 addendum).
- Settings-source precedence is still unmeasured: the measuring agent was stopped by the model provider's safeguards. Task 1b.1 stays blocking for PR 1b.

### Fix round 1 (range 67ab77b0e3..67f84c0668)

- 13 of 13 seats, 0 P1. The lasting causes: the runbook told responders to act on the latest event or on the settings file, neither of which separates the cases; and a new client code was sent in the same release that taught the client to accept it.
- All findings are fixed in the round-1 commit except the rows below. Corrections to the table above: DI-2/A7 were only partly fixed there (the soak kept old passes); the new ledger stamp `sdk-bash-smoke-shim` restarts it. PO-2 lacked the synthetic half; added.

| finding | outcome |
|---|---|
| R1-UI-1 R1-TS-2 | client accepts `agent_sessions_paused` now; sending it is task 1b.10 (#14551) |
| R1-UI-3 R1-UI-4 | accepted for PR 1a: a skipped first analysis is not rerun, and a bypass pause shows the maintenance text. Both are named in the plan and runbook |
| R1-PR-8 | `plugins/soleur/lib/heartbeat-manifest.ts` still says one Bash call: a comment only, left out so this PR does not release the plugin |
| R1-PR-5 | dated ADR records keep their wording; the 2026-12-22 addenda supersede them |

- Found by the pre-push lane, not by a seat: three unguarded fixture writes in `sandbox-masked-proc-docker.test.sh` (`fixture-relative-assert`); guarded.

### Fix round 2 (range 67f84c0668..be582a5915)

- 12 of 12 seats, 0 P1. The lasting cause: the runbook told a wrong image from a changed container by signals its rows do not carry (seven seats). Fixed at the source: the synthetic's row now has `container=`, and both runbook sections decide by a case table over that field and the `CRON_DRAIN: waited` swap row.
- "Save the logs before a redeploy" is removed: Better Stack keeps those rows for 90 days, and the command saved nothing the redeploy destroys (R2-CS-5, R2-SS-4, R2-AN-7, R2-OC-4).
- All findings are fixed in the round-2 commit except:

| finding | outcome |
|---|---|
| R2-DI-1 R2-CQ-2 | comment corrected; a bare `ok` from an older image can still add to the count. The follow-through asks for the evidence on the latest pass, and 1b.9 on the record |
| R2-CS-6 | kept, now with a test: the catch guards the clone status, although the gate throws nothing else today |
| R2-UI-2 | named in the plan: a pause by flag logs its skipped analyses below the shipped level |
| R2-CQ-4 | the two script comments keep one cause as the example; the runbook row has both |

- cto_spawns=2 (used). No finding contradicts a ruling.

### Verification pass (head 9d176fdff6)

- One seat: 0 P1, 2 P2, 5 P3, all in the runbook text, no defect in code or tests. Every round-2 finding is closed or accepted with a true reason, except one phrase (V-7).
- V-1 to V-7 are fixed in the commit after it. The separate "flag was changed" case is gone (V-1, V-2, V-6): a filter that fails is in the image, so the container is always replaced. Step 4 asks for a new `container=` instead of the drain row (V-4), the window is 14 days (V-5), and a revert of PR #14533 also needs a passing faithful canary (V-3).
- A fix after the verification pass goes to an escalated class panel: `fix-round-cap: escalate escalations=0 cap=2`.
- Pre-push ratchet lane at 9d176fdff6: PASS, 18 members.

### Escalated panel (head 35d81c43a3)

- 16 of 16 seats returned: 0 P1, 0 P2, 17 P3 (9 distinct). V-1 to V-7 are closed. No dissent from F1 to G8.
- Two seats (structural-enumeration, nextjs-react) stopped at the canary because the lead briefed them `guard-scope: yes`; general-purpose seats are `guard-scope: no`. Both were corrected and resumed. Their `npx` runs probably contacted the npm registry, and a few of their first read-only commands ran without the credential prefix.
- The 9 P3 moved to task 1b.11 (list in the #14551 comment): a fix here needs another full panel. The step 2 item blocks turning on `agent-sandbox-unix-deny` (#10548).

## Addendum: 2026-12-23 (#14551)

- The PR 2 comparison spend is no longer pending. The owner approved at most about $15.30 on 2026-12-22 (#14563).
