# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-03-chore-apply-retro-proposals-budget-fit-infra-receipt-pipe-hint-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-retro-proposals-13353-20261203T081947Z

### Errors

- Collision pre-check flagged this branch's own draft PR #13441 (not a collision). Host busy with a sibling worktree's test-all.sh; run suites one at a time.
- Planning scaled down for a 3-file prose+test change (no research fan-out, no Step 4.5 consult, deepen-plan with one targeted reviewer).

### Decisions

- Compound: full approved text in new compound/references/route-budget-fit.md; step 3 gets a condensed pointer (56944/57000 bytes).
- Tests: new compound/test/route-budget-fit.test.sh (registered); contract pins F4n1/F4n2 in affected-tests.test.sh; battery-owed.sh untouched.
- Contract: rc 1 cell links a new "rc 1 runner-signal under contention" subsection; CI receipt is per-suite, skipped suites stay owed.
- Ruling gate: approved FAIL text verbatim; fixed-string assertion plus a source check.

### Components Invoked

- soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto (rulings F1-F6), test-design-reviewer

## Operator Constraints

- constraint: Do NOT run inngest-host-replace, and do NOT run any op-resume, without the operators explicit go. The inngest host replace belongs to another session.

run_health_dir: .soleur/runs/feat-one-shot-retro-proposals-13353-20261203T081947Z

## Work / Review (2026-12-03)

- Affected gate: local run was full mode (`fallback=runner-changed`, the diff edits `scripts/lib/test-affected-paths.sh`) and was stopped mid-run at the operator's direction ("rely on CI as this machine is contended"). Local gate NOT completed; the PR's CI run on the head SHA is the test receipt.
- Review scan gate: `refuse engine=shellcheck files=5 scanned=4 unscannable=1`. The unscannable file is `plugins/soleur/scripts/affected-tests.test.sh`, whose origin/main copy also times out (pre-existing; recorded on #13222). The PR's 24 added lines, scanned alone, are shellcheck-clean. NOT a SAST-clean claim.
- secret-guards rename-guard: the learning had been committed under specs/ and then `git mv`'d into the allowlisted learnings/ path. History was rewritten so the file is a plain add; the tree is byte-identical (001fa12b0e -> 6f69df71d0). Gitleaks with no allowlist on the file: no leaks.

## Ship (2026-12-03)

- Compound: two learnings (one with a superseding addendum), routes into test-design-reviewer.md and plan-sharp-edges.md; rule-budget linter OK (B_ALWAYS WARN 44479, pre-existing).
- Preflight: Check 4 PASS, Check 9 PASS, Check 13 NO-BLOCK, all others SKIP on paths.
- Phase 5.5: CMO disposition skip (internal hardening; the text-pin theme already has a slot in #12640); net-issue-flow overridden for mandated decision-challenge filing #13454; ruling gate PASS; merge-base lints OK.
- Advisor consult: one fix applied (learning pointer on the routed plan-sharp-edges bullet); the rest advisory (battery-owed.sh untouched per F3 ruling; lint covers every budgeted skill).
