# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-06-fix-guard-deadline-bound-retryable-deny-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- run_health_dir: .soleur/runs/feat-one-shot-guard-deadline-bound-retryable-deny-20261206T092243Z
- cto_spawns=2 (13 planner-made rows; 3 work-time rows)

### Errors
- Worktree rebased onto origin/main before planning; first push used --force-with-lease.
- markdown-lint.sh excludes knowledge-base/project/; markdownlint-cli2 run directly.
- First Scope Check reformatted to the three required tables (deepen-plan gate 4.12).
- Failing-first list corrected after probing the current hook.
- First planning attempt stopped on an API account error before writing anything; re-run succeeded.

### Decisions
- New rule id bound-deadline: clock-only trip with no match is denied (lexer deadline and 2 s parser limit); size caps, real matches and no-jq/no-perl scans keep current answers.
- Test-only seams SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S ([0-5], lower-only) and SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD ([1-9]); case-validated, stripped by test runner.
- Helpers clock_tripped / record_trip / cap_bound; fixed allowlist of reviewed clock/limit lines.
- Deny JSON written without jq with run-time validity check falling back to jq; ADR-277 addendum amending D3/D6 with CPO sign-off.
- Unattended-deny issue stays open; settings-file route to test vars out of scope (kill switch already reachable).

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan; CTO, CPO; dhh, kieran, simplicity, architecture, spec-flow, test-design, security-sentinel, user-impact reviewers

run_health_dir: .soleur/runs/feat-one-shot-guard-deadline-bound-retryable-deny-20261206T092243Z

## Operator Constraints

- constraint: the main checkout is behind origin/main and carries an uncommitted .mcp.json edit that belongs to the operator, never touch, restore, stash or commit that file.
- constraint: Work only in a fresh worktree based on origin/main.
- constraint: Operator holds, each needs the operator's per-command go-ahead, none is in scope for this PR and none may be executed, the web-2 serve and AC13, the cf-lb-overlay.yml serve, and the WORKSPACE TREE ORPHAN SWEEP REAP true flip.
- decision (operator, 2026-12-06): CI is the test gate for this PR. The full suite, mutation suite and `shell-argv-parity` run in CI when the PR is marked ready; they are not re-run locally on the contended host.
- ci-is-the-gate: operator said rely on CI instead if possible, the host is contended

## Review Phase (PANEL_SHA 30d51b511b)

### Dedup ledger: batch 1 (simplicity, architecture, security, test-design, structural, user-impact)
| Id | Sev | Seats | Finding | Disposition |
|---|---|---|---|---|
| L1 | P3 | arch, structural, test-design | The census does not close `BOUND_WHY=`, the CLK/CAP flag assignments, the `deny_deadline`/`ask_bound` call sites, or the `EPOCHSECONDS`/`EPOCHREALTIME`/`date +%s`/`printf %()T` clock spellings and `BOUND_SOFT+=`/`printf -v` | DISSENT vs "Deepen: census form": goes to the CTO |
| L2 | P3 | simplicity F1 | The `DL_PRE` clamp is seam-only code; split the :616 OR | DISSENT vs "extension clamp"/Fork 5: goes to the CTO |
| L3 | P3 | simplicity F2 | `BOUND_CAP` duplicates `CAP_WHY` | fix inline, or CTO if it touches a ruling |
| L4 | P3 | simplicity F3 | `SEAM_DL < DEADLINE_S` is always true | optional |
| L5 | P3 | arch | The ADR says "the four git push loops"; :973 is the git options loop | fix inline (doc) |
| L6 | P2 | user-impact | The resend instruction plus the 10 s harness kill can implicitly allow the unread tail | DISSENT vs "Plan review: ADR framing": goes to the CTO |
| L7 | P2 | user-impact | `/loop` or a scheduled re-run after "report blocked" repeats side effects | plan bullet + tail wording: goes to the CTO |
| L8 | P3 | user-impact | Split advice loses `&&` stop-on-failure | fix inline (tail + R1-text) |
| L9 | P3 | user-impact | The kill switch is the person's main route; not in the plan | plan bullet / CTO |
| L10 | P2 | test-design | No row for a clock trip in a degraded scan (jq/perl missing) | fix inline (2 rows) |
| L11 | P3 | test-design | The lexer-alarm row does not anchor the rule id | fix inline |
| L12 | P3 | test-design | R6 covers only `"`, not `\` or a control character | fix inline |
| L13 | P3 | test-design | SEAM_NOTE is asserted only on the deny path | fix inline (R3, R2A) |
| L14 | P3 | test-design | `_st_drive` counts a missing stub as rejected | fix inline |
| L15 | P3 | test-design | `jqchk` reads stale output in narrowed matrix runs | matrix note |
| L16 | P3 | structural | B5 clock-then-cap asks: no row; the :1421 comment covers only cap-first | fix inline |
| L17 | P3 | structural | B4: on the same frame the :600 clock beats the :614 caps | document or reorder |
| L18 | P3 | structural | The perl alarm is outside the census | fix inline (constants check) |
| L19 | P3 | structural | `emit_fallback` says "Do not retry" for a bound-deadline deny (dormant) | fix inline |
| L20 | P3 pre-existing | structural | Blocking waits with no clock read can reach the harness kill | pre-existing: tracked in #13233 |
| — | — | security | no findings | — |

### Dedup ledger: batch 2 (git-history, performance, pattern, code-quality)
| Id | Sev | Seats | Finding | Disposition |
|---|---|---|---|---|
| L21 | P2 | git-history | The ADR addendum cites a CPO sign-off that covered the plan, not the amended D3/D6 text | fix inline: name the artifact; CTO/CPO note |
| L22 | P3 | git-history | Stray line `ci-is-the-gate: shall we rely on CI instead` in session-state | fix inline |
| L23 | P3 | git-history | The R5-strip FAST placeholder (`GOT=ask`) has no comment | fix inline |
| L24 | P3 | perf | The stub self-test sits outside the `_st_rowsel` guard, so it runs on every mutant | fix inline |
| L25 | P3 | perf | `record_trip` runs per record in production (≤10 ms) | optional |
| L26 | P3 pre-existing | perf | `ask_bound` forks jq near 9 s; use `checked_emit` | fix inline (cheap) |
| L27 | P3 | pattern, code-quality F4 | The rank-1 `BOUND_NOTE` uses `BOUND_WHY` where the rank-0 ask uses `${CAP_WHY:-$BOUND_WHY}` | possible DISSENT vs Fork 7: CTO |
| L28 | P3 | pattern | The lexer-empty site (:712) decides on `LE_CLOCK` and ignores `BOUND_CAP` | fix inline (guard) |
| L29 | P3 | pattern | The record seam's text claims "time limit reached" (test-only) | SEAM_NOTE covers it; note |
| L30 | P3 | pattern | The alarm reason hard-codes "2 s" vs `$ALARM_S` | merge with L18 (constants check) |
| L31 | P3 | pattern | `checked_emit` naming vs `emit_*` | won't fix (rename churn) / CTO |
| L32 | P3 | pattern | The deny prefix is hand-written at 6 rows; use `_BD_LEAD_RX` | fix inline |
| L33 | P3 | pattern | `_CEN_SOFT[3]` and `_DL_READ` hold the same literal | fix inline |
| L34 | P3 | pattern | The plan's code block and matrix wording have drifted from the ADR and hook | fix inline (plan) |
| L35 | P3 | pattern, code-quality F3 | The README seam rows, `SEAM_FIX` text and slice1 comment overstate what a seam does | fix inline |
| L36 | P3 | code-quality F1 | Comments at :1419 and :257 are stale | fix inline |
| L37 | P3 | code-quality F2 | The README roster row describes "idle machine / recurring" text the hook never prints | fix inline |
| L38 | P3 | code-quality F5 | The slice1 suite does not pin the new seam unset | fix inline |
| L39 | P3 | code-quality F6 | `&& deny_deadline` then a bare `ask_bound` relies on exit; `record_trip` naming | fix inline (if/else); rename optional |

### Dedup ledger: batch 3 (semgrep, agent-native, data-integrity)
| Id | Sev | Seats | Finding | Disposition |
|---|---|---|---|---|
| L40 | — | semgrep | Receipt covers 3/3 shell files; 3 pre-existing intentional shellcheck findings; 0 introduced | claim "0 introduced", not "SAST-clean" |
| L41 | P3 | agent-native F1 | review-seat-guard.sh has a parallel 6 s deadline with a conflicting "split" instruction | CTO D7 |
| L42 | P3 | agent-native F2 | The deny does not say how far the guard got (N of M) | CTO D4d |
| L43 | P3 | agent-native F3 | With a seam set, the tail says resend while SEAM_NOTE says all are refused | CTO D4e |
| L44 | P3 | agent-native F4 | Plugin README does not list the new deny (DISSENT Fork 8) | CTO D6 |
| L45 | P3 | agent-native F5 | The rank-1 note calls a clock trip "too large" | merged into L27 (CTO D5) |
| L46 | P2 | data-integrity | Splitting loses a governing `cd` and leaves multi-step state half-done | CTO D4c |
| L47 | P3 | data-integrity | mutation-matrix.md has three inconsistent failure counts for the first green run | fix inline |

### Structural-cause roll-up
- **S1, census membership is by spelling, not by role** (L1, L18, L30, structural A4). The seat that should enumerate it is structural-enumeration, and it did. → CTO D1.
- **S2, DEADLINE_TAIL was written for an ask a person answers, and is now read by an unattended agent** (L6, L7, L8, L9, L42, L43, L46). Should have been enumerated by user-impact at plan time. → CTO D3 and D4.
- **S3, the cause is named differently in the rank-0 and rank-1 bound text** (L27, L45). → CTO D5.
- **S4, prose has drifted from the code** (L5, L21, L34, L35, L36, L37, L44, L47). Fix as one doc sweep.

### Coverage consult (session model): leads, each checked against the code before acting
- C1 verified: the new deny emits no telemetry (stderr only at :537/:648); pre-existing class → CTO D11.
- C2 refuted as a defect: OpenCode times out at 12 s and fails CLOSED (deny); Antigravity uses the same 10 s as hooks.json → context added to CTO D3.
- C3 dropped: a resend that is wasted on input-caused slowness is limited to one retry by the tail; it is a latency cost only.
- C4 verified (P3, pr-introduced): the lexer-alarm deny says "the part it read", but no record was read → CTO D13 / D4.
- C5 verified (P3, pr-introduced): the standing mutation suite has no bound-deadline mutants → CTO D12.

### Fix round 1 (30d51b511b..0233fabcce)
- 15 seats resolved by fix-round-seats.sh plus security-sentinel (the diff adds deny-shaped lines).
- Operator direction (2026-12-07): "rely on CI instead if possible". The local scan gate was NOT run for the fix diff. CI runs no shellcheck on hook scripts (ci.yml uses shellcheck only through actionlint, on workflows), so the fix diff's shell changes have no SAST receipt. The semgrep-sast and shellcheck seats were recorded as skipped. The review evidence must not claim SAST-clean for the fix diff.
- CI on 0233fabcce: the only failure is the expected "draft: full battery owed at ready".
- Fix-round 1 result: 14 seats, no P1. The deciding items F1-F8 (cto-fr1-batch.md) went to the CTO.
- Mechanical P3s to fix inline after the ruling:
  - Census: widen the flag regex to `(...)[[:space:]]*\+?=([^=]|$)` plus unset/read/`(( ++ ))`/`${X:=}`; key the deny census on `bound-deadline` lines; `date +"%s"`; the alarm `$ALARM_S` arm line; `_CEN_FLAG[2]` duplicate literal.
  - emit_fallback: add SEAM_NOTE, and a test row through the `$JS` jq -nc shim.
  - R6-control: also check raw bytes.
  - `_st_drive`: remove the redundant existence lines.
  - ADR: fix the :283 garble; soften "bounds" (:277, test :1270); narrow the census sentence (:649); clarify the sign-off scope (:111, :670).
  - Test comments that still say "10 s" (:833, :2238, :2303).
  - SEAM_FIX "that point".
  - slice1 comment: ls probe.
  - plugin.ts:120 comment: browser guard has no timeout; 12 s rationale.
  - Pin the README/ADR/plan copies of the tail, or replace the copies with a pointer.
  - plan:235 R1-text row.
  - M-a "stays green" records, in 4 places.
  - README: kill-switch adjacency to the new sentence.
