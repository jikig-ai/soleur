# Tasks: Claude Opus 5.6 and Sonnet 5.6

lane: cross-domain
Plan: `knowledge-base/project/plans/archive/20261222-221819-2026-12-22-feat-claude-opus-5-6-sonnet-5-6-models-plan.md` (details, acceptance criteria and guard matrices are there)

## Phase 1a: this branch

- [x] 1a.1 Gather shim evidence inside two sandboxed calls, with no shim on `PATH`; add reason `shim_bypassed` under `sdk_bash_smoke_failed`
- [x] 1a.2 Add the admin settings file, `.dockerignore` re-include, `COPY` and build-time assertion
- [x] 1a.3 Pure file check; refuse production sessions in `buildAgentQueryOptions`; cache only a pass; report with a literal `null`
- [x] 1a.4 Typed error in both `cc-dispatcher.ts` ladders, `agent-runner.ts` and the sanitizer; keep `session_id`
- [x] 1a.5 Bind `/etc/claude-code` in the outer wrap and refresh its fixture
- [x] 1a.6 Docker suite: evidence, control, second-call and descriptor arms; Dockerfile assertion green and red; contract script
- [x] 1a.7 Sentry alert with contract and real-logger tests, Better Stack text and runbook, ADR-075 and ADR-079, tracking issues for PR 1b, PR 2 and F10
- [ ] 1a.8 Build the runner image once before merge; check the production smoke after deploy

## Phase 1b: next branch, not before 2026-12-24 18:19 UTC

- [ ] 1b.1 Settings precedence measurement (blocking)
- [ ] 1b.2 Changelog read with a measured result per hit
- [ ] 1b.3 Identify the invocation without the selector variable
- [ ] 1b.4 Approval-card count and auto-compact cost
- [ ] 1b.5 Rewrite Guards 4 to 6 on the stub; `[2b]` says "not measured here"
- [ ] 1b.6 Argv capture and dispatcher for the `PATH`-shim harnesses
- [ ] 1b.7 Move the pins and lockfiles together with the new-pin assertions
- [ ] 1b.8 Re-measure the suites and probes; write the trailer
- [ ] 1b.9 Let `shim_bypassed` block the canary
- [ ] 1b.10 Send `errorCode: "agent_sessions_paused"` on the two refusal frames
- [ ] 1b.11 Fix the nine minor review notes from PR #14533 (list in the #14551 comment); the runbook step 2 item blocks the unix-deny flag (#10548)

## Phase 2: model swap

- [ ] 2.1 `AUTOFIX_PAIRS` and its test
- [ ] 2.2 `HELD` list for #12589
- [ ] 2.3 Run `--fix`; update coupled tests
- [ ] 2.4 Explicit effort on direct callers
- [ ] 2.5 `schema_enforcement_failed` and refusal categories
- [ ] 2.6 Pin the leader prompt, tools and first message
- [ ] 2.7 Comparisons (the owner approved about $15.30 at most on 2026-12-22, #14563); hold those surfaces if they fail
- [ ] 2.8 ADR-053, ADR-042, docs, expense note, close #9250
- [ ] 2.9 Route the 2026-12-22 learning (`the-runbook-case-that-needed-no-deploy`) to the review skill (not in PR 1a, which does not release the plugin):
  - `seat-brief-base.md`: `guard-scope: no` covers every general-purpose seat (`structural-enumeration`, `nextjs-react`), and the brief tells seats to turn off the npm update check (it has no test command today)
  - `risk-tier-and-fix-rounds.md`: when one runbook section draws findings in two rounds, list its cases by remedy and try to delete one before adding a condition
