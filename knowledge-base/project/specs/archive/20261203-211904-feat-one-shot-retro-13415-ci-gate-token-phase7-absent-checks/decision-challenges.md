# Decision challenges: feat-one-shot-retro-13415-ci-gate-token-phase7-absent-checks

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| F1: where the Phase 7 absent-required startup_failure probe lives (new read-only script vs inline lines in both fences) | technical | Ruled by CTO agent, 2026-12-03: new read-only script `plugins/soleur/scripts/required-absent-startup-failure.sh <PR>` that prints one marker line; ship's fence and merge-pr's mirror only dispatch on it - matches the "parsing lives in the script, the fence only dispatches" rule of `required-set-report.sh`, gets its own unit suite and keeps the mirror-parity token list short. |
| F2: how an absent required context is tied to "its" startup_failure run | technical | Ruled by CTO agent, 2026-12-03: generic. Hit only when (a) a context in the base branch's required set has no check run and no commit status on the head, (b) at least one workflow run at `head_sha` (any event) ended `startup_failure`, and (c) no run at that head is still queued, requested, waiting, pending or in progress. The marker names the absent contexts and the failed workflow paths and never pairs them - a startup_failure run creates no check runs, so a pairing cannot be proven; a CLA-only map misses an absent `test` from a `ci.yml` startup failure. |
| F3: what the poll does on a hit | technical | Ruled by CTO agent, 2026-12-03: print `[ship.phase7.required_absent_startup_failure]` and exit the poll, like `[ship.phase7.required_set] state=absent`. The harness texts already end the wait on "any poll exit", and every re-fire step in ready-run-wait.md needs an action the poll does not take. |
| F4: triage-session.sh transcript format | technical | Ruled by CTO agent, 2026-12-03: JSONL only for the correction and abandoned-approach signals; rewrite proposal-queue Case 4 (and therefore stop-hook Cases 20 and 21, which reuse its file) as JSONL. Lines that do not parse (the tail read cuts the first line) are skipped. `OPERATOR_CORRECTION:` and `"user_correction"` move to operator-authored records, `ABANDONED_APPROACH:` to assistant text blocks, the reset pattern to assistant Bash `tool_use` commands. The tool_failure signal is unchanged. Known gap: a Codex-format transcript yields no correction signal. |
| F5: ship Phase 4 wording against open sibling PR #13441 | technical | Ruled by CTO agent, 2026-12-03: always run battery-owed.sh and print its verdict; a CI directive reaches Phase 4 only as the token, and the token does not waive the infra surface; OWED for the infra surface alone means run `bash apps/web-platform/infra/run-registered-suites.sh` detached; if that run is signal-killed under contention follow the contention receipt path in affected-gate-contract.md (link the file, no anchor, because #13441 is unmerged); never mark the PR ready on an infra shard that was not run. The proposal's "or state in the PR body that it was not run" alternative is dropped because it contradicts #13441. |
| F6: how operator-constraints.md shows the mid-session token line | technical | Ruled by CTO agent, 2026-12-03: no second fenced block (T18p's `parity_rc` concatenates every fence). Put the line inline in item 5's prose, in backticks, and add a battery-owed test row that extracts it by a unique content anchor and asserts 42 on a docs-only diff and OWED with the infra reason under `apps/web-platform/infra/`. The operator stays the only author of the words; the agent only transcribes them. |
| F7: session-retrospective-analyst.md signal table after F4 | technical | Ruled by CTO agent, 2026-12-03: update both cells (`operator_correction`, `abandoned_approach`) to say which records each pattern is matched in, in this PR; left alone the table describes matching the script no longer does. |
| Split into four PRs (Phase 7 probe / token writer / triage + forensics / KB entries) | operator (scope) | Not split. The brief tells this run to implement all twelve approved proposals in one pipeline; the Phase 2.4 split threshold (4 subsystem roots) is met, so the boundary is recorded in the plan's Scope Check for the operator. |
| G1: keep the every-5th-tick BLOCKED probe site (plan review: DHH, simplicity, Kieran, CTO devex) | technical | Ruled by CTO agent, 2026-12-03: cut; probe only at queue-wait expiry. A1u moves to expiry with the verdict stubbed `error` and the required set `untrusted-ci`, so M4 can red; A6/A7/M3 dropped. Dissent: #13415 edited a workflow, so untrusted-ci is real; a measured silent BLOCKED-armed stall from a startup_failure would reopen this. |
| G2: F5's detached infra run vs ship Phase 4's "Do NOT unconditionally run run-registered-suites.sh" (Kieran, CTO devex) | technical | Ruled by CTO agent, 2026-12-03: keep F5, amended - the infra runner runs only after any `test-all.sh` already running in the worktree has exited, never alongside one, cited as the existing "is NOT covered above - then, and only then, run it explicitly" branch; not a third route. |
| G3: triage on non-Claude transcripts (second caller: session-retrospective-compound step 2) | technical | Ruled by CTO agent, 2026-12-03: when no line parses as a Claude record (non-empty transcript), emit `transcript_format=unrecognized` and fall back to today's whole-text match. Amends F4. |
| G4: probe re-reads the ruleset vs takes REQUIRED_CHECKS from the fence (DHH) | technical | Ruled by CTO agent, 2026-12-03: pass `"${REQUIRED_CHECKS[@]}"` as trailing args; no args -> `state=error reason=no-required-set`. |
| G5: which events count toward the startup_failure condition (DHH) | technical | Ruled by CTO agent, 2026-12-03: only `pull_request` / `pull_request_target` runs (amends F2's "any event"); condition (c) still counts every run. A required context posted by a `workflow_run` or unfiltered `push` at a PR head would reopen this. |
| G6: token remover on a reverse directive (CTO devex) | technical | Ruled by CTO agent, 2026-12-03: add it - on "run the tests locally again" the agent deletes the line and prints that it did; the printed writer line states the lifetime (this branch, until removed). Plus T21d. |
| Split the PR into Phase 1 vs Phases 2-5 (DHH P2) | operator (scope) | Not split; same basis as the row above (the brief asks one pipeline for all twelve proposals). Surfaced for the operator in the plan's Split Assessment. |

## Notes

- 2026-12-03, on F5: the premise "#13441 is unmerged" is stale. #13441 merged as 9c4d5188f6 (2026-12-03T14:36:41Z) and is in this branch via merge 0829274761. The F5 ruling is unchanged.

## Review round 1 (2026-12-03)

Soft dissents not adopted:

- D7: a BLOCKED-armed stall with the required set `untrusted-ci` stays uncovered by the probe (G1 cut the every-5th-tick site). Deferred to #13493, with the DIRTY-to-BEHIND path, the failed armed read, ticks after expiry and the `wf=` path hardening.
- A harness wait-text clause for the new marker (the non-Claude arms' next bullet says to sync a BEHIND PR): deferred to #13493; F3 holds for this PR.
- Simplicity trims not taken: the redundant fixture rows A2, A3, A3e, A4, A6, A1u2 and T21d are kept as harmless; the `pr=${PR}` binding in the probe line is kept because the security seat relies on it.

## Fix round 1, re-run seats (2026-12-03)

The performance and test-design seats, stopped by the usage limit in fix round 1, were re-run on `e896aef7e2..1d96d13ea1`.

- Fixed: the `tool_failure` pattern `PreToolUse[^\n]*deny` was quadratic (a 2 MiB line timed out at 60 s); its gap is now `{0,512}` (T19g).
- Fixed: `isSidechain` now also excludes queued_command attachments and enqueues (T19e/f).
- Fixed: the `run_probe` self-test now proves the call-count assertion live (a wrong count must fail exactly once).
- Not adopted: the probe's latest-run-per-path loop is O(paths x runs). It runs once per queue-wait expiry; a real head reads under 50 ms, and the adversarial worst case (about 1000 PR-added workflow files) is about 10 s, once, with no hang. Rewriting it with associative arrays would also change the `wf=` order the fences print.

Fix round 2 (one seat on `1d96d13ea1..926eceddac`): no P1/P2. T19g raised to 60k words (the 28k margin over the old pattern was ~1.7x); T19h pins the deny arm positively. The deny arm matching only hook source and prose, never a real denial, is pre-existing and folded into #13494.
