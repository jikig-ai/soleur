---
module: Development Workflow
date: 2026-11-28
problem_type: workflow_issue
component: development_workflow
symptoms:
  - "review found that a time-window comment scan could correlate the wrong machinery-drain outcome"
  - "a PASS path could be reached without positive evidence that the actor gate executed"
  - "malformed JSON fixtures made the wrong-author oracle pass for the wrong reason"
root_cause: logic_error
resolution_type: workflow_improvement
severity: high
tags: [followthrough, verification, causal-correlation, mutation-testing, machinery-drain]
---

# Indirect evidence made a follow-through probe non-binding

## Problem

The first implementation of the machinery-drain actor-gate verification probe for #13122 was structurally capable of reporting a confident verdict from evidence that did not establish the causal chain it existed to verify. Review caught three independent holes before merge: indirect time-window correlation of the outcome comment, missing positive proof that the actor gate had been reached, and fixture rows that could pass for reasons other than the assertion they claimed to test.

## Environment

- Module: Development Workflow / follow-through verification probes
- Affected component: `scripts/followthroughs/machinery-drain-actor-gate-13122.sh` and its fixture suite
- Branch: `feat-one-shot-13122-machinery-drain-verification`
- Date: 2026-11-28

## Symptoms

- The probe originally correlated `#9508` outcome comments by a time window, so a retried or stale comment could satisfy the wrong measurement.
- A pre-gate failure such as an OIDC error could avoid the actor refusal and still resemble success unless the probe required positive post-gate evidence.
- The success-line spelling was initially inferred from the failure message rather than the pinned producer source; the producer emits the raw `soleur-ai[bot]` login.
- Fixture JSON containing raw literal newlines was invalid, so the wrong-author row exited at the generic shape gate before reaching the author conjunct it was meant to bind.

## What Didn't Work

**Attempted Solution 1:** Correlate the outcome comment by author and a time window near the run.

- **Why it failed:** Time proximity is not causation. A retry, duplicate update, or stale comment inside the window can satisfy the scan while belonging to a different measurement attempt. Pagination bounds reduce cost but do not remove the ambiguity.

**Attempted Solution 2:** Treat absence of the actor refusal plus a parseable outcome comment as PASS.

- **Why it failed:** Absence of one failure is not proof the gate executed. A failure before the actor check, such as OIDC acquisition, also produces no actor-refusal line. PASS required ordered positive evidence that the bot identity was admitted after the gate.

**Attempted Solution 3:** Add a wrong-author fixture row as a conjunct test.

- **Why it failed:** The row's JSON object was malformed because the body contained literal unescaped newlines. `jq` rejected the object at the generic response-shape gate, so the row passed for the wrong reason and could not detect a mutant that removed the author check.

## Session Errors

1. **Initial comment correlation used a time window rather than the exact emitted outcome comment.**
   - **Recovery:** Parse the emitted `#issuecomment-<id>` URL from the Update step log and fetch that exact comment.
   - **Prevention:** When a producer emits a durable artifact identifier, correlate verification evidence by that identifier rather than by time proximity.

2. **Initial PASS path did not prove the actor gate was reached; a pre-gate OIDC failure could false-pass.**
   - **Recovery:** Require exact job/step evidence, fixed input controls, start/end markers, and ordered post-gate admission lines before PASS.
   - **Prevention:** A verifier must establish the causal path to the gate it tests; absence of the target failure is never enough.

3. **The producer success-line spelling was initially inferred incorrectly.**
   - **Recovery:** Read the pinned action source and fixture the exact emitted `Actor soleur-ai[bot] is in allowed_bots list...` line; mutation M7 pins it.
   - **Prevention:** Copy producer strings from the pinned implementation or a real log, never by analogy with a differently formatted failure message.

4. **Fixture oracle gaps included a permissive `gh` stub, incomplete jobs evidence, BOM/CRLF handling, exact waiver tokens, and post-gate ordering.**
   - **Recovery:** Hardened the strict stub and added direct positive/negative rows for each control.
   - **Prevention:** For every conjunct in a verifier, add a fixture that fails when only that conjunct is removed or reversed.

5. **Plan/tasks prose drifted from the redesigned exact-ID implementation.**
   - **Recovery:** Committed the documentation-only correction in `63b6943d87`.
   - **Prevention:** After a redesign, grep the plan and tasks for the retired mechanism before requesting final review.

6. **Exact-comment JSON fixtures contained raw literal newlines, making the wrong-author oracle non-binding.**
   - **Recovery:** JSON-encoded the newlines and added mutation M8, which removes only the author conjunct and is detected by the fixture.
   - **Prevention:** Generate or parse-check inline JSON fixtures, and prove binding with a mutation targeted at the asserted conjunct.

7. **The first sweeper dry run skipped because its scratch `earliest` was accidentally future.**
   - **Recovery:** Corrected the scratch enrollment and used run `46169848662` as evidence; scratch issue #13129 was closed.
   - **Prevention:** After dispatching a dry run, inspect the log for the probe execution and `exit=` line rather than treating workflow success as probe execution.

8. **A combined stage-and-commit path hit the gitleaks simulated-index timeout.**
   - **Recovery:** Staged in one command and committed in a separate command.
   - **Prevention:** When a pre-commit hook mutates or scans the index heavily, separate staging from committing so hook state is fresh.

9. **Earlier CI evidence was read while the PR was still draft and incomplete.**
   - **Recovery:** Treated draft-light and pending legs as non-evidence; final merge requires the full non-draft battery.
   - **Prevention:** Record CI state with the PR draft/ready state and never merge evidence from skipped or pending legs.

10. **The planning subagent's commit was blocked despite being on the correct branch.**
    - **Recovery:** The parent verified the branch and committed using explicit worktree context.
    - **Prevention:** Verify `git branch --show-current` and use explicit worktree-local commit context when a subagent harness blocks a valid commit.

11. **The first tracker-enrollment design would have placed the verification tracker in the machinery-drain population it measures.**
    - **Recovery:** Require the `keep-open` label while the tracker is open.
    - **Prevention:** Before enrolling a follow-through tracker, compare its labels with the target automation's selection criteria and explicitly exclude self-referential verification issues.

## Solution

The shipped probe now establishes causality in both directions:

1. It selects the first qualifying completed post-cutoff `workflow_dispatch` run on `main` by `soleur-ai[bot]`, skipping cancelled or skipped rows as non-measurements and failing closed on incomplete workflow-run pagination.
2. It reads the exact `measure-and-drain` job with `filter=latest`, requires the exact `Drain the machinery ledger` and `Update the standing measurement issue` steps, and downloads exact per-step logs.
3. Before PASS, it requires positive execution controls: pinned action launch evidence, fixed `allowed_bots: soleur-ai[bot]` input, drain start/end markers, and ordered post-gate admission evidence (`Actor type: Bot` followed by the exact allowed-bots admission line).
4. It detects the actor refusal only as a timestamped emitted `##[error]` runtime line, never echoed source.
5. It parses the exact emitted `#issuecomment-<id>` URL from the Update step log, fetches `repos/jikig-ai/soleur/issues/comments/<id>`, and validates author, causal timestamp, and outcome body before parsing `closed=N`.
6. The tracker enrollment metadata includes `keep-open` while the tracker is open, so the verification issue does not enter the machinery-drain population it exists to measure.
7. The fixture suite is mutation-bound. In particular, M8 removes only the outcome-comment author conjunct and is detected by the wrong-author fixture.

Final local evidence before compound: fixture suite `49/0`; live current-state probe exit `2` / NOT YET; temporary pre-fix control exit `1` against real run `45143702615`; branch sweeper dry run `46169848662` executed the probe and logged `exit=2` with verdict `NOT YET`.

## Why This Works

Exact artifact correlation removes the ambiguity inherent in time-window matching. The Update step's emitted comment URL is produced by the same measurement attempt whose outcome the probe needs to classify, so fetching that comment binds the verdict to the causal artifact rather than to whatever happens to be nearby in time.

Positive execution controls close the complementary hole. The probe can no longer infer success merely because the actor refusal is absent: it must see that the intended job and steps ran, the pinned action received the expected input, execution started and ended, and the bot was admitted after the actor check. Pre-gate failures therefore fail closed instead of resembling success.

The mutation rows are the binding proof for the fixtures. A row is evidence only when removing the specific implementation conjunct changes the verdict; otherwise the row may be passing because an earlier generic validation rejected the input.

## Prevention

- Correlate verifier evidence by emitted artifact identifiers whenever the producer emits one; use time windows only as sanity bounds, never as identity.
- Require positive proof that the mechanism under test was reached before accepting absence of its failure mode as PASS.
- Treat every conjunct in a verification predicate as a mutation target: remove or reverse exactly that conjunct and prove a fixture changes verdict.
- Parse-check machine-generated fixture formats such as JSON; a fixture that fails at a generic shape gate does not test the later conjunct named in its row label.
- Before enrolling a follow-through tracker, check whether its labels place it inside the automation population being verified; if so, exclude it while open (for machinery-drain, `keep-open`).
- Treat sweeper workflow success as dispatch evidence only. Inspect the log for the exact probe execution line, exit code, and dry-run verdict.

## Related Issues

- Related drain instrumentation history: [the drain was born broken — and three instruments each told a partial truth](../2026-10-05-the-drain-was-born-broken-and-the-waiver-hid-it.md)
- Related mutation-oracle warning: [my mutation battery was green and it only measured the mutations I thought of](../2026-07-19-my-mutation-battery-was-green-and-it-only-measured-the-mutations-i-thought-of.md)
- Related fixture-shape warning: [one malformed accept-row reason drops every exemption](../test-failures/2026-11-03-one-malformed-accept-row-reason-drops-every-exemption.md)
- Related emitted-vs-echoed log lesson: [a log-scraping probe matched the script it echoed](../2026-10-10-a-log-scraping-probe-matched-the-script-it-echoed-and-the-inline-copies-dropped-the-trim-the-library-had.md)
