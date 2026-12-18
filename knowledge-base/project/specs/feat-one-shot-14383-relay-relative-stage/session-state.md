# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-18-fix-relay-relative-path-stage-dispatch-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14383-relay-relative-stage-20261218T130537Z

### Errors
- A hook refused one planning Bash heredoc naming the relay script and stage words; rewritten via the Write tool, nothing ran.
- Sharp-edges catalogue searched rather than read whole (MINIMAL plan).
- No spec.md; lane fell back to cross-domain.
- deepen-plan ran scratch-copy mutation runs instead of the full agent fan-out.

### Decisions
- Fix all four post-cd BASH_SOURCE[0] reads in dispatch_stage -> "$SCRIPT_PATH"; tierb_state (sibling PR #14358) untouched.
- Test row w.19: relay-tierb-secret plan (no --apply) by relative path, stubs only; MIN_CASES 104 -> 105.
- Test-first: add row, confirm red on unfixed script, then fix.
- operator-bootstrap/template.sh: out of scope, tracking issue before merge.
- Post-merge: comment on #12158 that the seed plan digest must be regenerated.

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto, learnings-researcher

cto_spawns=2
run_health_dir: .soleur/runs/feat-one-shot-14383-relay-relative-stage-20261218T130537Z

## Operator Constraints

- constraint: Do NOT run any stage that writes to production, no apply or seed into soleur-infra-privileged prd, test rows only.
- constraint: The Tier-B seed write into soleur-infra-privileged prd is a production write that only runs on the owners explicit go.

## Work Phase

- Status: complete (commit 681eac0b88)
- RED: relay suite 104 passed, 1 failed (w.19 UNKNOWN_STAGE) on the unfixed script; GREEN: 105 passed, 0 failed.
- guard-vacuity-floor 32/0; shellcheck adds no new finding on either file.
- Affected gate (gate-or-skip): rc 1, budget expired at 2400 s under sibling contention. 3804 ok rows; FAILs only in apps/web-platform vitest (unit, repo-wide, component), which this diff cannot reach (no TypeScript changed). Isolated re-run: 8 of 10 files pass; git-auth (host-git stat-error on this host) and decide-boundary (16 s timeout under load) still fail, env-only. CI's required test check is the merge gate.

## Review Phase

- status: complete (PR #14396). Tier `none` (plan scope-out with reason). Class `code`, 8 seats (pattern, architecture, security, code-quality, performance, test-design, simplicity, git-history), seat guard active (canary denied each batch).
- Full panel at bb339eb: 0 P1, 1 P2 (TD-1: the unknown-stage list read was unpinned), 22 P3.
- Fix round 1 (bac7716): reads moved to `$SCRIPT_REAL` (A1/SP-1), row st.5r plus `MIN_CASES=106` (TD-1), comments. Measured 106/0; each of the 4 reads reverted alone fails one row.
- Fix round 2 (3e655f0): plan `discoverability_test` corrected (AS-F1, P2) and plan prose; comment precision. Re-review: 0 P1, 0 P2.
- Accepted P3 residuals (wording only; a third round would escalate to the full panel):
  - The plan's Guard 1 Assembly line still says no row covers the list read (AS-R1/CSR4-1).
  - The AC2 "four changed lines" line and Step 1's "bump to 105" are left as history (AS-R2/CSR4-3).
  - The addendum repeats the amended ACs (CSR4-2).
  - SP-2's "tracked separately" names no issue (SS-3; it is #14402).
  - The w.19 comment's "(PLAN_RC, STAGE_FAILED)" omits that a failed class read prints UNKNOWN_STAGE (CQA-9).
- Filed: #14402 covers the template.sh and g1b stage-table reads, `SCRIPT_DIR` CDPATH, and the `soleur_approval_realpath` fallback.
- Tally: seats=23, fix_rounds=2, ci_cycles=2.
