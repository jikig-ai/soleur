---
title: The fix for a narrow guard shipped a narrow guard, and the docs commit froze a count the code commit moved
date: 2026-12-17
category: workflow-issues
module: factory-orchestrator worker / soleur:review fix rounds
tags: [review, fix-round, guard-window, telemetry, workflows, step-do, measurement, adr-344]
issue: 14038
pr: 14323
---

# Learning: the fix for a narrow guard shipped a narrow guard

## Problem

PR #14323 (ADR-344 Gate 3 qualification report + Hetzner runner cutover plan + offline Worker hardening)
went through a 13-seat review, a fix commit, and a 12-seat targeted fix round. The fix round found no
P1, but three of its P2 findings were defects **introduced by the fix commit itself**, each in the
class that commit set out to close:

1. **Source-scan chokepoint narrower than its name.** The fix added a comment-stripped source
   assertion "FACTORY_RUNNER_* is read only in runner-tunnel-bridge.ts". Its regex matched only
   `.X` / `["X"]` property access, so destructuring, `Reflect.get`, a const key, a prefix scan, and
   `env[RUNNER_CREDENTIAL_BINDINGS[i]]` all stayed green. The last form was newly possible **because the
   same fix exported `RUNNER_CREDENTIAL_BINDINGS`**. Three seats (security, typescript, test-design)
   found three instances of one gap; the structural-enumeration seat produced the full map.
2. **Telemetry inside `step.do` before the commit.** The DI-1 erasure helper emitted its event inside
   the commit step before `commitTerminalOutcome`, so a retried attempt (OCC conflict, missing row)
   double-emitted, while the runbook asserted "one event for that run".
3. **A frozen measurement.** The docs commit (07dfd43) wrote "worker suite 278 pass / 0 fail" into the
   qualification report; the code commit that followed added 17 tests. The number was true of no tree.

## Solution

- Replaced the property-access scan with a **bare-token scan**: every `\bFACTORY_RUNNER` token outside
  the bridge file is an offender, except lines matching the anchored `readonly FACTORY_RUNNER_X?: string;`
  declaration shape in `cf-runtime.ts`, plus a **totality** assertion that those declarations are exactly
  the five runner bindings, plus a ban on any non-bridge use of the exported binding lists. The comment
  states the residual honestly: a name assembled at runtime from fragments is out of reach of any
  source scan.
- CTO ruling F1: emit only **after** the commit returns, conditioned on the returned status, so an
  attempt that throws emits none of the runner-erasure events the branch itself emits. Residual:
  `commitTerminalOutcome` still emits its own `workflow_tenant_erased_cancelled` before
  `transitionRun` on the F2 re-check path, so an OCC-conflict retry there can repeat that one event
  (stated in the comment above `if (tombstone === "erased")` in `workflow.ts`). CTO ruling F2: `skipTombstoneRecheck: tombstone !== "not_erased"`,
  so an erasure landing between the step read and the commit cancels instead of failing.
- Re-measured the suite at the final head (317 pass) and wrote that number last.
- Every new test was proven non-vacuous by a mutation that turned it red (5 mutations, all caught).

## Key Insight

A fix commit is a new change with its own window, and the defect it most likely carries is the one it
was written to remove: the author's attention is on the instance, not on the property. Before
committing a guard fix, name the property in one sentence and enumerate the spellings that reach it
(here: every way JS can read an env key), then ask what the fix itself newly makes possible (exporting
the list). And any measured number written into a doc belongs to the **last** commit of the round,
never to a docs commit that precedes a code commit.

For Cloudflare Workflows: inside a `step.do` callback, side effects that must happen once (telemetry,
notifications) go **after** the operation whose failure triggers the retry, never before it.

## Session Errors

1. **Technical-ruling gate failed on operator rows (forwarded).** Recovery: rows rewritten, CTO rulings recorded. **Prevention:** route technical forks to the CTO agent before writing a ruling row (hr-technical-fork-is-not-an-operator-question).
2. **lint-infra-no-human-steps flagged a runbook line (forwarded).** Recovery: rephrased. **Prevention:** run the lint on runbook drafts before the first commit.
3. **`gh issue create` hook block (forwarded).** Recovery: body files plus Mandated-By trailer. **Prevention:** always use `--body-file` with the trailer for mandated filings.
4. **Plan-review P1 in F4a/F10b: code outside `step.do` re-runs on resume (forwarded).** Recovery: CTO deferred both to #14327. **Prevention:** in Workflows plans, mark every side effect with the step that owns it.
5. **Guard Contract lint found 0 matrix rows (forwarded).** Recovery: added the "Mutation matrix" label. **Prevention:** start from the Guard Contract template, not from prose.
6. **Context7 monthly quota hit (forwarded).** Recovery: checked the claim against the Cloudflare Rules of Workflows page. **Prevention:** none needed (external quota); cite the primary doc page.
7. **A ruling row was written before the CTO ruled (forwarded).** Recovery: the CTO confirmed it as written. **Prevention:** write a ruling row only from the ruling agent's returned text.
8. **Seat-guard preflight INACTIVE without `--loaded-root`.** Recovery: ran origin/main's copy with `--loaded-root`. **Prevention:** the fix-round recipe passes `--loaded-root` explicitly.
9. **Combined `git add` + `git commit` was hook-blocked.** Recovery: separate calls. **Prevention:** stage and commit in separate Bash calls.
10. **cwd lost after `cd`.** Recovery: absolute paths. **Prevention:** use absolute paths in every Bash call.
11. **GH-01 false positive.** Recovery: verified and dismissed. **Prevention:** none (one-off).
12. **Affected gate red on host load (load 72 on 16 cores, 14 sibling suites):** scratch-residue rc=124 and two `decide-boundary` source-walk tests over 16 s. Recovery: isolated re-runs showed timeout-only failures in suites the diff does not touch; CI on the pushed head is the authority. **Prevention:** already covered by the SIBLING_SUITE_DETECTED banner and the three-way confirmation it prescribes.
13. **Liveness sweep reported all 12 completed fix-round seats as `crash`.** Report-only seats never heartbeat, so a sweep cannot tell "returned" from "died". Recovery: judged by each seat's returned reply and `WROTE` line. **Prevention:** file-tracked as #14342 (review machinery): record completion when the seat's notification arrives, or have the brief require a closing heartbeat.
14. **Tally and prepush scan in one command blocked by the unpushed-commit hook.** Recovery: ran the scan alone. **Prevention:** run the prepush secret scan as its own Bash call.
15. **The round-1 fix commit introduced three instances of the class it fixed** (this learning's subject). Recovery: fix round 2 with mutation proof. **Prevention:** before committing a guard fix, enumerate the property's spellings and what the fix newly exports; write measured counts last.
16. **Merge conflict with main in `views.c4` / `model.likec4.json` (gcrMirror vs factoryRunner).** Recovery: union in `views.c4`, regenerated the JSON with `scripts/regenerate-c4-model.sh`; freshness and parity suites green. **Prevention:** none (one-off); regenerate the JSON rather than hand-merging it.
17. **The semgrep seat refused the shared brief's findings-file item (its contract forbids writing files).** Recovery: accepted its reply as the deliverable. **Prevention:** file-tracked with item 13 in #14342: the shared seat brief should exempt receipt-only seats from the findings-file item.
18. **I drafted a runbook sentence citing a nonexistent "stale-run path".** Recovery: grepped src before committing, found no sweep, rewrote the sentence to name #14327. **Prevention:** for each causal claim a diff's prose adds, run the falsifying grep before the commit (already in review §0).

## Tags
category: workflow-issues
module: factory-orchestrator, soleur:review
