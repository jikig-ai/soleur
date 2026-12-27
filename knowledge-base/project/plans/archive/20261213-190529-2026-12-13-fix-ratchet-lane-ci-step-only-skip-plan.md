---
title: "fix(ratchet-lane): SKIP reason=ci-step-only for branch-touched suites that only a workflow step runs"
date: 2026-12-13
slug: fix-ratchet-lane-ci-step-only-skip
branch: feat-one-shot-14096-ratchet-lane-ci-step-only
issue: 14096
closes: 14096
type: fix
lane: cross-domain
brand_survival_threshold: none
---

# fix(ratchet-lane): SKIP reason=ci-step-only for branch-touched suites that only a workflow step runs

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-13
**Sections enhanced:** 4 (Scope Check, Guard Contract, Test Scenarios, Research Insights / Relevant files)
**Agents used:** `soleur:engineering:review:test-design-reviewer` (simulated M1-M14 against the fixtures) and a verify-the-negative sweep (standard tier, ADR-053) over five negative claims. Plan-review seats run before deepen: `soleur:engineering:review:code-simplicity-reviewer` and `soleur:engineering:review:architecture-strategist`. CTO rulings are in decision-challenges.md.

### Key Improvements
1. Seven new mutation rows (M15-M21) with test rows T2b and T9b plus T13-T16. They cover the #13857 `run: |` block-body shape, the occurrence loop, the left boundary, the direct-child narrowing, `needs-deps` precedence, the non-regular-entry pre-check, and first-hit `workflow=` attribution. Each was a mutant the earlier matrix let survive.
2. The new rows live in separate fixtures (a13l, a13m), so no row can fail because the 12-suite branch cap truncated the list. Every run asserts `! has 'branch-tier truncated'`.
3. `## Scope Check` was rewritten to the Phase 2.4 schema (Ask Mapping, Plan-Item Provenance, Split Assessment), with each inferred item justified by its CTO ruling.

### New Considerations Discovered
- Verified: no consumer parses per-member `reason=` tokens. The ship ready flow's `ready-run-wait.md` reads member lines only for `verdict=(RED|TIMEOUT)`, so it is unaffected by both a SKIP and the extra `workflow=` field.
- Verified: the lane's only awk call is the stdin dedup, so the T9 PATH shadow is safe.
- `test-affected-paths.sh` needs no edit, because the suite reads only synthesized fixture workflows (see Relevant files).

## Overview

`scripts/pre-push-ratchet-lane.sh` runs every branch-touched suite in its "Branch-touched suite tier"
unless the runner's `test-all.sh --enumerate-commands` places it in a deps group or marks it rows-split.
A suite that **no test-all group registers**, and that CI runs only from a dedicated workflow step
(with `sudo`, or with arguments after a fetch step), therefore runs bare in the lane and false-REDs. Ship's
ready gate (`ci-head-verdict.sh ready-count <PR> --lane`) then refuses `gh pr ready` on a PR whose CI is
green for those suites. This blocks PR #13857 today (`sandbox-masked-proc-docker.test` and `measure.test`
RED in the lane, green in Infra Validation run 49114895353 and Egress chain measure run 49114895585).

The fix adds one SKIP reason, `ci-step-only`, to the branch-touched tier only, with the three-condition
predicate from the CTO ruling in #14096, plus the edge-case rulings recorded below. A failed workflow scan
runs the suite. Every SKIP prints its receipt line. No host-capability skip list.

PR body must carry `Closes #14096`. The follow-on (resume #13857 after this merges) is out of scope.

## Research Reconciliation — Issue vs. Codebase

| Issue claim | Reality (origin/main, 2026-12-13) | Plan response |
|---|---|---|
| `measure.test.sh` is run only by `.github/workflows/egress-chain-measure.yml` | Neither file exists on main. Both live on PR #13857's branch `feat-credential-broker-pr3b2-11637` (workflow line 295: `bash apps/web-platform/test/infra/egress-chain/measure.test.sh --binary ...`, a non-comment line, whole-token path). | Tests use synthesized fixtures (`cq-test-fixtures-synthesized-only`), not these files. The predicate covers line 295 once #13857 rebases on this fix. |
| `sandbox-masked-proc-docker.test.sh` is run only from `infra-validation.yml` with `sudo` | Confirmed: `.github/workflows/infra-validation.yml:1283` `run: sudo bash apps/web-platform/infra/sandbox-masked-proc-docker.test.sh`; not in any group's `SUITE_COMMAND` tokens. | Covered by the predicate; this is the canonical shape of the test fixture. |
| "in no test-all group" is read from the enumerate tokens | 20 direct children `.github/scripts/test/test-*.sh` carry no token, yet `.github/scripts/test/run-all.sh` runs them (its `for t in "$DIR"/test-*.sh` loop), and run-all.sh is registered in **scripts-heavy** (verified in `--enumerate-commands scripts-heavy`; `scripts` has no row for it). Its basename never matches the lane's token filter. | CTO amendment: set `RUNALL_REGISTERED=1` from any group's record naming run-all.sh; its direct children are exempt from ci-step-only and dispatch as today. |
| "appears on a non-comment line" | 2 suites (`test-check-inngest-bootstrap-build.sh`, `test-rls-fuzz-ghcr-resilience.sh`) appear only in an `on.*.paths:` list item, which runs nothing. Shell comments inside `run:` blocks and trailing `# ...` comments also occur. | CTO ruling: exclude bare YAML list-item lines and strip whitespace-preceded trailing comments, in addition to whole-line comments. Each narrowing errs toward running. |

## Research Insights

### Premise Validation

- #14096: OPEN, title matches. Not resolved by any merged PR. The CTO ruling of 2026-12-13 is in the issue body.
- Collision pre-check (`collision-precheck.sh 14096`): open PRs naming it are #14098 (this draft) and #13857 (the blocked consumer, which references it). No duplicate fix in flight. Foreign `test-all.sh` processes belong to unrelated worktrees.
- Cited code: `scripts/pre-push-ratchet-lane.sh` branch tier (`# --- Branch-touched suite tier` block; `MEMBERSHIP_OK=1`; the `reason=rows-split` skip) exists on origin/main as described.
- Mechanism vs ADR corpus: ADR-242 describes the lane ("a capped branch-touched suite tier run in the deps-free, disk-backed-TMPDIR scratch") but lists no skip reasons and rejects nothing about workflow-based skips. The prior skip addition (`rows-split`, archived plan `20261210-201707-...-fix-ratchet-lane-skip-rows-split-and-timeout-kill.md`) shipped without an ADR amendment. No conflict.
- Sibling: open draft PR #13966 (`feat-one-shot-retro-13762-guards-from-worktree`) edits both files (hunks at lane lines ~43-139, 400, 591-614, 707-779, 936-950, plus `MIN_ASSERTED`). See Risks.

### Property List

1. P1: A branch-touched suite that is in no test-all group and that a workflow step names does not RED the lane on hosts that cannot run it; it gets a `SKIP reason=ci-step-only` receipt naming the workflow.
2. P2: A suite that is registered in a test-all group, or that no workflow names, keeps today's behavior (dispatch or its existing SKIP reason).
3. P3: When membership cannot be read (`MEMBERSHIP_OK=0`) or the workflow scan fails, the suite runs (fail toward coverage), and the scan failure leaves a receipt.
4. P4: The lane's other tiers, members, verdict math and exit codes are unchanged.

### Cut List

- Host-capability skip list (AppArmor/docker/crane probes) → would serve P1 → rejected by CTO ruling: hides real suites on capable hosts and does not fix `measure.test.sh`.
- Recursing into every nested runner to compute group membership → would serve P2 → cut by CTO: not minimal; only run-all.sh is known. Dissent recorded: a future nested runner needs the same exemption.
- A new dedicated census suite / workflow inventory TSV → no property needs it; the scan reads `$SCRATCH/.github/workflows/*.yml` directly. (Sibling #13966 adds `scripts/workflow-consumer-census.tsv` for a different purpose; not reused, to avoid coupling to an unmerged PR.)
- `.yaml` extension → the ruling names `*.yml`; `ls .github/workflows` shows 117 `.yml`, 0 `.yaml`. Not added.

### Census (measured, not asserted)

Measured on this worktree, 2026-12-13: ran `SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh --enumerate-commands <g>` for the five groups, took the suite-shaped tokens of the `SUITE_COMMAND` rows, and compared them against `git ls-files` suite-shaped paths. Then applied the final predicate in a scratch python script: whole-token match, comment and trailing-comment stripping, paths-list exclusion, run-all child exemption.

- 1101 tracked suite-shaped files; 808 registered tokens; 293 unregistered.
- (Pre-amendment figure; re-measured after the exec-shape and trigger rulings — see the PR body.) **39** unregistered suites would SKIP `ci-step-only` when branch-touched: 26 via `infra-validation.yml`, 5 via `rule-audit.yml`, 4 via `validate-vector-config.yml`, and 1 each via `pr-quality-guards.yml`, `egress-injector-spike.yml`, `ci.yml` and `bastion-host-create.yml`. Examples: `apps/web-platform/infra/sandbox-masked-proc-docker.test.sh`, `scripts/markdown-lint.test.sh`, `scripts/vector-egress-rollup.test.sh`.
- **Post-amendment re-measure (2026-12-13, origin/main 69b2a43395, the shipped `ci_step_workflow` run over its workflows; registrations from the branch-base `test-all.sh`): 32** unregistered suites SKIP `ci-step-only` (263 candidates after the run-all exemption): 26 via `infra-validation.yml`, 4 via `validate-vector-config.yml`, 1 via `ci.yml` (`service-role-allowlist-gate.test.sh`) and 1 via `pr-quality-guards.yml` (`markdown-lint.test.sh`). The 7 dropped from 39 were mentions or non-PR triggers (`rule-audit.yml`, `bastion-host-create.yml`, `egress-injector-spike.yml`). On the #13857 branch, `apps/web-platform/test/infra/egress-chain/measure.test.sh` resolves to `egress-chain-measure.yml` (rc 0), so it SKIPs.
- **Post-review re-measure (2026-12-13, same tree 69b2a43395, after the review rulings Q1/Q3/Q5): 33.** The 32 above plus `apps/web-platform/test/infra/egress-injector-spike/injector-spike-docker.test.sh` via `egress-injector-spike.yml` (`run: exec bash ...`, on `pull_request`). Correction to the bullet above: that suite was dropped because the exec-shape list omitted `exec bash`, not because its line was a mention or its trigger was non-PR; the other 6 dropped suites (`rule-audit.yml`, `bastion-host-create.yml`) were mentions or non-PR triggers. Dropping `push` from the trigger set and scoping matches to `run:` values removed no member.
- 20 `.github/scripts/test/test-*.sh` children are exempt under `RUNALL_REGISTERED` and keep dispatching.
- Before this change, those suites (39 pre-amendment, 33 shipped) dispatch bare when touched. Some pass locally (e.g. `markdown-lint.test.sh`), so the lane loses local coverage on them. That loss is accepted by the ruling: the named workflow step still runs them at PR time. For 31 of the 33 that workflow check is not a required one (the `test` context never runs a group-less suite), so a red there does not block merge today; #14107 tracks making ship block on it.

### Relevant files

- `scripts/pre-push-ratchet-lane.sh`: the enumerate parse loop (`for _grp in scripts bun webplat infra scripts-heavy`) and the branch-tier `while IFS= read -r bf` loop. Skips go through `member_line "$bname" "branch" SKIP 0 "reason=..."`, and degraded notes go through `say`. `san` sanitizes branch-controlled bytes.
- `scripts/pre-push-ratchet-lane.test.sh`: arm 13 (branch tier). The (iv) needs-deps, (vii) rows-split and (viii) degraded patterns, the `run_lane` / `has` / `new_fixture` / `stub` helpers, the arm 26 L28 `a26_shadow` PATH-shadow-by-file-operand pattern with twin runs, and the `MIN_ASSERTED=190` floor with its recount comment.
- `scripts/lib/test-affected-paths.sh` `AFFECTED_SCRIPTS_PRE_PUSH_RATCHET_LANE_PATHS`: no edit. The lane now reads `$SCRATCH/.github/workflows/*.yml` at **runtime**, but the **suite** builds only synthesized fixture workflows and never reads the repo's real ones. Editing a real workflow therefore cannot change the suite's verdict, and the array declares suite inputs. (The deepen pass found it already lists `.github/workflows/ci.yml`, a member-table registration source, which is unrelated.)
- Receipt consumers (`plugins/soleur/scripts/ci-head-verdict.sh`, `plugins/soleur/skills/ship/scripts/battery-owed.sh`) read only the terminal lane verdict, not per-member `reason=` tokens. An extra `workflow=` field is additive.

### Institutional learnings applied

- `2026-12-02-every-fix-round-fixed-the-instance-until-the-real-engine-became-the-judge.md`, `2026-10-11-a-pin-that-reports-through-the-gate-it-pins-...`: a SKIP means "not judged", so the reason must be distinct (`ci-step-only`) and the predicate must not over-skip.
- `2026-12-10-ratchet-lane-pr-gated-enumerate-and-sharded-live-parity.md`: membership depends on the scoped `SOLEUR_TEST_FORCE_ALL=1` enumerate probe. Do not touch it.
- `2026-10-01-a-grep-q-in-a-pipefail-chain-made-the-trigger-miss-its-own-bug-class.md`: no `producer | grep -q`. The scan reads file operands and returns a captured rc.
- `2026-05-16-sha-pin-prefix-match-false-positive-in-plan-verification.md`: whole-token boundaries, not a bare substring.
- `2026-08-10-a-guard-that-cannot-be-driven-red-is-vacuous-...`, `2026-10-10-a-negative-row-passed-for-the-wrong-reason-...`: every negative row uses input that would SKIP if its narrowing were removed. Every SKIP row's leaf exits 1 with a `SHOULD-NOT-DISPATCH` marker.
- `2026-12-08-my-guards-checked-their-own-fixtures-not-the-workflow-they-stand-for.md`: the fixture must commit the workflow, because the scan reads the merged scratch. A harness row pins this.

### CLAUDE.md / AGENTS.md conventions

`cq-write-failing-tests-before` (tests first). `hr-never-run-commands-with-unbounded-output`. `cq-test-fixtures-synthesized-only`. `cq-assert-anchor-not-bare-token`: assert the full receipt string, not `member=X` alone. `cq-cite-content-anchor-not-line-number`. Fixture writes go through `assert_fixture_dir` (the fixture-dir-operand / fixture-relative-assert scanners read this suite).

## Scope Check

Brief source: issue #14096 body (CTO ruling) and the one-shot operator ARGUMENTS/SCOPE NOTE.

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "print SKIP reason=ci-step-only for a suite file that is in no test-all group AND whose repo path appears on a non-comment line of a .github/workflows/*.yml, only when MEMBERSHIP_OK=1" | Implementation §2-§3 | mapped |
| 2 | "If the workflow scan fails, run the suite (fail toward coverage)." | Implementation §2 (rc 2), §3 `*)` arm; T9 | mapped |
| 3 | "The SKIP prints its receipt line." | Implementation §3 `member_line ... reason=ci-step-only`; T1 | mapped |
| 4 | "Tests: a registered suite, a workflow-only suite (SKIP), and a suite that is neither (still runs bare)." | Test Scenarios T3, T1/T2, T4 | mapped |
| 5 | "No host-capability skip list." | Cut List | mapped |
| 6 | "keep this change minimal and localized to the branch-touched tier to minimise merge conflict; note the overlap in the plan's risks" | Files to Edit; Implementation (branch-tier section only); Risks (#13966) | mapped |
| 7 | "The PR body must say `Closes #14096`." | AC8 | mapped |
| 8 | "this PR is ONLY the #14096 lane fix" (resume #13857 is not planned) | Overview (out of scope) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| ci-step-only SKIP arm in branch tier | "in scripts/pre-push-ratchet-lane.sh's branch-touched suite tier, print SKIP reason=ci-step-only" | asked |
| `ci_step_workflow` scan with rc 2 → run | "If the workflow scan fails, run the suite (fail toward coverage)" | asked |
| `workflow=<basename>` receipt field | "The SKIP prints its receipt line." | inferred — justification: names which workflow covers the skipped suite so an over-broad skip is visible to the operator (Observability failure mode 3); additive key, no consumer parses it (decision-challenges.md) |
| run-all.sh child exemption (`RUNALL_REGISTERED`) | "in no test-all group" | inferred — justification: CTO ruling 2026-12-13: run-all.sh (registered in scripts-heavy) runs its 20 direct children, so they ARE in a group; without it 4 deps-free suites would be falsely skipped |
| paths-list exclusion, trailing-comment strip, whole-token boundary | "appears on a non-comment line" | inferred — justification: CTO ruling 2026-12-13 on the meaning of "appears"/"non-comment"; each narrowing errs toward running (safety) |
| Arm 13 test rows T1-T12 + `MIN_ASSERTED` recount | "Tests: a registered suite, a workflow-only suite (SKIP), and a suite that is neither" | asked (T1-T4); T5-T12 inferred — justification: one row per ruled narrowing so each is mutation-detectable (Guard Contract), and the suite's anti-vacuity floor must move with them |

### Split Assessment

- Subsystems touched: 1 — `scripts/` (pre-push ratchet lane)
- Planned files: 2 | Estimated changed lines: ~250 (≈40 lane script, ≈210 test)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Amendment — post-consult CTO rulings (2026-12-13, supersede the matching parts below)

The Step 4.5 advisor consult ran (CTO overruled its skip). Its findings went to the CTO; rows "Advisor A-D" in decision-challenges.md. Where this section and §2 / Test Scenarios disagree, this section wins.

1. **Exec-shape match replaces "appears on a non-comment line" (A).** After comment stripping, a whole path token qualifies only in command position: preceded by a command anchor — line start (optional `- `, optional `run:` with `|`/`>` block indicators excluded, whitespace), or `&&`, `||`, `;`, `|` — followed only by the closed prefix `(sudo[[:space:]]+)?(bash|sh)[[:space:]]+` (optionally then `./`), or directly by the anchor when written as `./<path>` (a bare `<path>` with no prefix and no `./` does not qualify). Any other shape (assignment `X=<path>`, `echo "... <path>"`, flags between `bash` and the path, a quoted path, `timeout N bash <path>`) does not qualify → the suite runs. The paths-list exclusion arm is subsumed and dropped; its fixture (T7b) stays as must-run. The trailing args after the path are unconstrained (`--binary "$X"` is fine).
2. **Trigger gate (B).** A workflow file qualifies only if its top-level `on:` (`on:`, `"on":`, `'on':`; scalar, flow list `[...]`, or block until the next column-0 key) contains the word `pull_request`, `push` or `merge_group` as a key/word; `pull_request_target` does not count. Unparseable/absent `on:` → not qualifying. Computed per file in the same awk pass (reset at `FNR==1`; the file's hits are only reported once its trigger is known — collect the first exec hit per file and decide at file end / `ENDFILE`-free: buffer per file and decide when FNR resets and in `END`). `on.*.paths` filter coverage is an accepted gap.
3. **No real-workflow pin test (C).** Instead re-measure the post-change ci-step-only set against origin/main's real workflows once and record count + member list in the PR body and in the Census line below (replacing "39").
4. **Per-suite scan kept (D).**

Test-row consequences:
- T2 workflow line becomes `run: bash ./tests/scripts/test-wfonly2.sh --binary "$X"` (a quoted path no longer qualifies). Add **T2q**: `run: bash "tests/scripts/test-quoted.sh"` → dispatches.
- T6 (trailing comment) stays must-run; T7b (paths-list) stays must-run.
- New **T17** `UB_FILE=tests/scripts/test-ubfile.sh` and **T18** `echo "pin tests/scripts/test-echo.sh"`, both inside a `run: |` block → dispatch.
- New **T19** (fixture with `on: { schedule: ..., workflow_dispatch: }` naming `tests/scripts/test-schedonly.sh` via `run: bash <path>`) → dispatches; **T20** `on: pull_request_target` workflow naming `tests/scripts/test-prt.sh` → dispatches.
- Every SKIP fixture workflow carries an `on:` with `pull_request` or `push` (more.yml, main-only.yml, a13k ci-step.yml, a13b, a13m included).

## Amendment — post-review CTO rulings (2026-12-13, supersede the matching parts of the amendment above and of §2)

The 7-seat review panel (PR #14098) found no live false SKIP on the real tree, and six dissents went to the CTO (rows "Review Q1-Q6" in decision-challenges.md). Where this section and §2 or the amendment above disagree, this section wins.

1. **Triggers (Q1).** Only `pull_request` and `merge_group` qualify; `push` does not (`on: push: branches: [main]` runs after merge). Flow forms `{...}` / `[...]` count top-level keys only (nested groups are blanked first), so an input named `pull_request` does not qualify.
2. **Run scope and quotes (Q3).** A path qualifies only inside a `run:` value: an inline `run: <cmd>`, or a line of a `run: |` block that is more indented than its `run:` key. Any other key (`name:`, `with: path: |`, `script: |`), a `run:` line that is not at its step key column (one inside an action input or a `script: |` block), a folded `run: >` block, and a line after one ending in `\` do not qualify. Single- and double-quoted spans become a placeholder word before matching, so `echo "x && bash <path>"`, `bash "<path>"` and `'echo' bash <path>` dispatch; a line with an escaped quote, and every line of a string left open across lines, does not qualify. Escalated round (after the verification seat showed the open-quote state could desync three ways and an inline value could fold onto a `|| true` line): the scan is confined to the subset it reads exactly. A hit inside a `run: |` block counts only when that whole block ends with no escaped or unclosed quote on any line; an inline hit counts only when the next line is not more indented (a folded continuation); a file holding an open multi-line YAML quoted scalar never hits; any other key's block scalar is skipped whole; and `||` is no longer a command-position anchor (`true || bash <path>` never runs the suite). Heredoc bodies and other shell control flow inside a `run:` block remain gaps. Escalated round 2 (the full panel showed the confinement still read a region it skipped, such as a quoted key, a tagged or anchored block, a folded or off-column `run:` block, an inline `run: "` string or a `- run:` item outside `steps:`, as workflow structure): the contract now quantifies over a YAML subset. Every non-blank line outside a block scalar must be a plain-key or `- ` item line whose value is empty, a block-scalar header, or a scalar closed on that line; a quoted key, an anchor, alias or tag, an open quote or flow, a plain value holding `: `, a tab indent, or a more-indented continuation of a scalar refuses the whole file. A `run:` key counts only on an item of a job's `steps:` list at its key column. A run value holding any quote, backslash or backtick is refused (within a `run: |` block, the whole block), replacing the placeholder and escaped-quote logic (the simplicity seat's rule; census unchanged at 33), and a block line after one ending in `&&` or `|` is never a command start.
3. **Swallowed failures (Q2, widened in the fix round).** A hit qualifies only when the text after the path is plain arguments: any `|`, `&`, `;`, `<`, `>`, backslash or backtick after it (so `|| true`, `2>&1 || true`, `| tee`, `|| echo`, a trailing `&`) runs the suite. The ruling named three exact tails; five fix-round seats showed a redirect or pipe before `||` evaded that, so the class rule replaces it (every real hit ends at the path or plain arguments, census unchanged). Job/step `if:`, `continue-on-error`, `working-directory` and `on.pull_request` `paths`/`types`/`branches` filters are accepted gaps, written in the lane header and ADR-242, tracked in #14107.
4. **Exec prefix (Q5).** The closed prefix becomes `(exec[ \t]+)?(sudo[ \t]+)?(bash|sh)[ \t]+` (the script's spelling). Census: 33, re-measured after the fix round.
5. **Required-check prose (Q4).** The suite is judged by its workflow's PR check, not by `test`. For 31 of the 33 that check is not required; `service-role-allowlist-gate.test.sh` (ci.yml) and `markdown-lint.test.sh` (pr-quality-guards.yml) run under required checks.
6. **ADR-242 (Q6).** A dated addendum records the narrowing.

Test rows added: fixture a13n (exec, `cd . &&`, `./` SKIP; quoted `&& bash`, `with: path: |`, `with: script: |`, folded, backslash continuation, `|| true`, `<path>-old` dispatch) and fixture a13o (merge_group, block sequence, flow map with top-level `pull_request` SKIP; push-to-main, a job or input named `pull_request`, flow `pull_request_target`, commented trigger word, nested flow input dispatch). Fixtures `more.yml` and `main-only.yml` now use `pull_request`. Fix round: fixture a13p (pipe, `&`, `;`, `>`, trailing backslash, single-quoted echo, open multi-line string, escaped quote, `run:` inside a `script: |` block, a sibling key ending a `run: |` block, `nice`, `<path>_x`/`/y`/`z` dispatch; `run: |-` and a quoted first word before `&&` SKIP), `on: push` scalar in a13o, the a13n `|| true` row now reads `2>&1 || true`, and a13n gains a quoted first word and a `- bash <path>` line inside a run block (both dispatch). Escalated round: fixture a13q (an inline hit folded onto `|| true`, a string that closes and reopens, an escaped quote inside an open string, a string opened after a backslash, an unclosed quote after the hit, `true || bash <path>`, `- run:` inside a `script: |` block, and a file with an open multi-line quoted scalar dispatch; an inline hit followed by a sibling key SKIPs). Escalated round 2: fixture a13q now holds one refusal per `run: |` block (double quote, unclosed quote after the hit, single quote, escaped quote, backslash, backtick, a line after `||`, `true || bash <path>`, `- run:` in a `script: |` block); new fixture a13r puts each subset refusal in its own workflow (a continuation line, a plain value holding `: `, a quoted first word followed by text, an open with: scalar, an inline `run: "` string, a quoted key, a folded run block, an off-column run block, a keyless `- |` step, a `- run:` item in an action input list, one under `strategy.matrix.include`) beside a plain control that still SKIPs; `qand` (a quote in the value) now dispatches. `MIN_ASSERTED` 268.

## Amendment — escalated-round-2 CTO rulings (2026-12-13, supersede the matching parts above)

1. **Invalid workflows (Q7).** The skip assumes a workflow GitHub accepts; the scan does not check well-formedness (duplicate keys, indentation, block-header indicators). A workflow GitHub rejects fails visibly on the PR, so that class is an accepted gap tracked in #14107. Every "reads exactly" / "refuses everything else" sentence is withdrawn.
2. **Grammar narrowing (Q8).** Ruled adopt (command start only at value or block-line start, no `./`, no scalar/flow `on:`, single-level flow), together with the valid-YAML wrong SKIPs SEC-14 (a quoted `}` in a flow `on:`), ST-9 (`true || x | bash <p>`) and `cd d && bash <p>`. The PR reached the ADR-267 escalation cap (`fix-round-cap: capped escalations=2 cap=2`), and P2/P3 findings after the cap are filed, so these moved to #14112 and are named as accepted gaps here until it lands.
3. **Round after the cap (Q9).** The two escalated panels are recorded as attestation commits (47ff11fd46, d683c555f5); this prose-only fix gets one capped verification seat.

## Implementation

All edits are in `scripts/pre-push-ratchet-lane.sh`, inside the `# --- Branch-touched suite tier` section (from its header comment to the `while` loop). Nothing outside that section changes.

### 1. Membership: note run-all.sh registration

Next to `MEMBERSHIP_OK=1`, declare `RUNALL_REGISTERED=0`. In the enumerate parse loop's existing `case "$tok" in` over the argv tokens (any group), add one arm placed before the suite-shaped arm:

```bash
.github/scripts/test/run-all.sh) RUNALL_REGISTERED=1 ;;
```

This satisfies CTO amendment 1, which is that the flag must be set before the suite-shape filter discards the token. run-all.sh's argv (`bash .github/scripts/test/run-all.sh`) carries the path as a token. (Applied from plan review: simpler than matching `_erest`.)

### 2. The workflow scan: `ci_step_workflow <repo-path>`

> Superseded in part: the qualifying-line, match and implementation bullets below are the pre-ruling design. The shipped scan follows the two amendments above (exec position, trigger buffering, run scope, quote blanking). In particular arm (c) is gone and `${{ github.workspace }}/path` does not match.

A function defined in the branch-tier section, before the loop. Contract:

- **Population:** `"$SCRATCH"/.github/workflows/*.yml`, the merged tree, the same snapshot the membership probe reads (CTO item 3).
- **rc 0**: prints the path of the first workflow that names `<repo-path>` on a qualifying line.
- **rc 1**: no workflow names it. This includes no workflows dir and no `.yml` files. Collect the files into an array with `compgen -G` (or a saved and restored `nullglob`), and `return 1` when the array is empty. Without that guard, the unmatched glob reaches awk as literal text, and awk returns 2 on it, so "no workflows" would read as a scan failure.
- **rc 2**: the scan failed. A bash pre-loop runs `[[ -f "$w" && -r "$w" ]] || return 2` over the array. It is required because gawk only warns, skips and exits 0 or 1 (never ≥ 2) on a directory named `x.yml` (CTO re-measure, gawk 5.4.1: exit 0). An awk exit ≥ 2 also returns 2, with awk stderr sent to `2>/dev/null`. The caller runs the suite.
- **Qualifying line:** (a) a line whose first non-blank char is `#` is skipped (`/^[ \t]*#/ { next }`). (b) Everything from the first whitespace-preceded `#` to end of line is removed (`sub(/[ \t]#.*$/, "", line)`). (c) A bare YAML list item holding only the path, i.e. a `paths:` filter entry, is skipped. Detect it without a regex built from the path: if the line matches `/^[ \t]*-[ \t]/`, strip `^[ \t]*-[ \t]*`, then trailing `[ \t]*`, then one optional `"` or `'` at each end, and compare the result to the path with `==`. Use only POSIX classes: no `\s`, which mawk and BSD awk lack.
- **Match:** a whole path token. The char before the occurrence is start-of-line or not in `[A-Za-z0-9_.-]`, so `./path` and `${{ github.workspace }}/path` match. The char after is end-of-line or not in `[A-Za-z0-9_./-]`. Every occurrence on the line is tried. Pinned loop shape: `off=0; s=line; while ((i=index(s,p))>0) { pos=off+i; pre=(pos>1)?substr(line,pos-1,1):""; post=substr(line,pos+length(p),1); if (pre !~ /[A-Za-z0-9_.-]/ && post !~ /[A-Za-z0-9_.\/-]/) { print FILENAME; found=1; exit } s=substr(s,i+1); off=pos }`. It advances one char at a time, so overlapping occurrences are not skipped.
- **Implementation shape:** one `P="$1" LC_ALL=C awk '...'` pass over the array. The path arrives via `ENVIRON["P"]`, never `-v`, which processes backslash escapes in branch-controlled bytes. The scan uses `index()` and `substr()`, never a regex built from the path. `exit` on the first hit, and `END { exit found ? 0 : 1 }`. The caller captures rc as `_wrc=0; _wfhit="$(ci_step_workflow "$bf")" || _wrc=$?`. No pipe into `grep -q`.

### 3. The branch-tier SKIP arm

Insert immediately after the `reason=rows-split` block, before the cap/budget checks, so a SKIP never counts against `BRANCH_TIER_CAP`. The existing `in-member-table` → `needs-deps` → `rows-split` precedence is kept ahead of it:

```bash
# NONSCRIPTS_FILES / ROWS_SPLIT_FILES members already `continue`d above (needs-deps / rows-split).
if [[ "$MEMBERSHIP_OK" == 1 && -z "${SCRIPTS_FILES[$bf]:-}" ]] \
   && ! [[ "$RUNALL_REGISTERED" == 1 && "$bf" == .github/scripts/test/test-*.sh \
           && "${bf#.github/scripts/test/}" != */* ]]; then
  _wrc=0; _wfhit="$(ci_step_workflow "$bf")" || _wrc=$?
  case "$_wrc" in
    0) member_line "$bname" "branch" SKIP 0 "reason=ci-step-only workflow=${_wfhit##*/}"; continue ;;
    1) : ;;   # no workflow names it — dispatch bare, as today
    *) say "ci-step-scan=degraded member=$(san "$bname") reason=scan-failed" ;;
  esac
fi
```

The lib arm needs no change. An unregistered `*/lib/*` suite already `continue`s with `lib-not-registered`, and a registered one is in `SCRIPTS_FILES` or `ROWS_SPLIT_FILES`, so it never reaches this arm.

### 4. Comment block

Add one bullet of at most 4 lines to the tier's header comment ("Three gates" becomes "Four gates"). It names the ci-step-only predicate, says scan failure or degraded membership runs the suite, notes the run-all child exemption, and cites #14096. The full rationale stays in this plan and in decision-challenges.md.

## Files to Edit

- `scripts/pre-push-ratchet-lane.sh`: §1-§4 above, confined to the branch-tier section.
- `scripts/pre-push-ratchet-lane.test.sh`: new arm 13 rows (Test Scenarios). Raise `MIN_ASSERTED` by exactly the number of new `ASSERTED` increments, and extend the floor comment's arithmetic.

## Files to Create

None.

## Open Code-Review Overlap

1 open scope-out touches these files: #14072 (workflow-consumer selector and lane ready flow, P3 residuals from the PR #13966 review). **Acknowledge.** It tracks #13966's conditional-member and ready-flow residuals, a different tier and concern. This plan neither fixes nor worsens them.

## Guard Contract

### Guard 1 — branch-tier ci-step-only SKIP

**Property.** A branch-touched suite gets `SKIP reason=ci-step-only` if and only if all of these hold: `MEMBERSHIP_OK=1`; the suite is in no test-all group (not in `SCRIPTS_FILES`, `NONSCRIPTS_FILES` or `ROWS_SPLIT_FILES`, and not a direct run-all.sh child while `RUNALL_REGISTERED=1`); and a workflow scan that succeeded found its path as a whole token on a qualifying line of `$SCRATCH/.github/workflows/*.yml`. Every other branch-touched suite dispatches, or takes its pre-existing SKIP reason.

**Assembly.** There is one chokepoint: the branch-tier `while IFS= read -r bf` loop in `scripts/pre-push-ratchet-lane.sh`. Every branch-touched path flows through it from `$BRANCH_ALL`, after the argv-bearer-sweep fragment rewrite and `awk '!seen[$0]++'` dedup. The membership sets come from one producer, the `for _grp in scripts bun webplat infra scripts-heavy` enumerate loop, and so does `RUNALL_REGISTERED`. The workflow population is the scan's glob, `$SCRATCH/.github/workflows/*.yml`, and nothing else. No other tier emits `ci-step-only`.

**Mutation matrix.**

| # | Mutation (design-derived) | Row that must go RED |
|---|---|---|
| M1 | Drop the `MEMBERSHIP_OK == 1` conjunct | T8: degraded membership (arm 13 (ii), no runner) + workflow-named suite must dispatch (RED leaf) |
| M2 | Drop the "in no group" conjuncts | T3: a registered suite that a workflow also names must PASS (dispatched) |
| M3 | Scan always returns 0 (hit) | T4: the "neither" suite must PASS (dispatched) |
| M4 | Scan failure arm falls into the SKIP (e.g. `\|\| true`, or `*)` merged with `0)`) | T9: shadowed scan → suite dispatches + `ci-step-scan=degraded`; twin unshadowed run SKIPs |
| M5 | Remove the whole-line comment filter | T5: suite named only on a `# ...` line must dispatch |
| M6 | Remove the trailing-comment strip | T6: suite named only after a whitespace-preceded `#` must dispatch |
| M7 | Bare substring match (no boundaries) | T7: workflow names only `tests/scripts/test-prefix.sh.bak` → `test-prefix.sh` must dispatch |
| M8 | Remove the paths-list exclusion | T7b: suite named only as `- "path"` list item must dispatch |
| M9 | Exempt run-all children unconditionally / never | T10 (flag set → child dispatches) and T10b (flag unset → child SKIPs) |
| M10 | Second member: `break` after first SKIP, or a sticky skip flag | T2 (second workflow-only suite also SKIPs) and T4 ("neither" sorted after a SKIPped suite still dispatches) |
| M11 | Own dispatch: `continue` without `member_line` | T1 asserts the full receipt `member=wfonly.test tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=ci-step.yml` |
| M12 | Reorder: ci-step-only arm before `in-member-table` | T11: member-table suite that is unregistered and workflow-named keeps `reason=in-member-table` |
| M13 | Scan reads the operator checkout instead of `$SCRATCH` | T12: workflow committed on main after feat-x forked (absent from the checkout, present only in the merged scratch) still SKIPs the branch-touched suite |
| M14 | Empty glob handed to awk as a literal (no `compgen`/`nullglob` guard) | arm 13 (iv) `! has 'ci-step-scan=degraded'` with no workflows dir |
| M15 | Scan only `run:`-bearing lines (misses a path inside a `run: \|` block body, the #13857 `measure.test.sh` shape) | T2b: block-body path must SKIP |
| M16 | Check only the first `index()` hit (no occurrence loop) | T13: `test-multi.sh.bak; bash tests/scripts/test-multi.sh` must SKIP |
| M17 | Drop the left (`pre`) boundary | T14: `mytests/scripts/test-preb.sh` named → `tests/scripts/test-preb.sh` must dispatch |
| M18 | Drop the direct-child (`!= */*`) narrowing of the run-all exemption | T15: `.github/scripts/test/sub/test-nested.sh` (flag set) must SKIP |
| M19 | ci-step-only arm moved before `needs-deps` | T16: infra-registered, workflow-named suite keeps `reason=needs-deps` |
| M20 | Drop the bash `-f`/`-r` pre-loop (gawk skips a directory named `*.yml` and exits 1) | T9b: `.github/workflows/d.yml/` directory → `ci-step-scan=degraded` + RED dispatch (scanner-agnostic) |
| M21 | Print FILENAME in END instead of at the first hit (wrong `workflow=` on multi-file trees) | T9 twin asserts `workflow=ci-step.yml` for `test-wfscan` where `main-only.yml` sorts last |

**Harness rows.**

- H1 (suite edit that must go RED): drop the fixture's `g "$F" add .github/workflows/ci-step.yml`, so the workflow exists only untracked. T1 must fail, because the scratch never sees an uncommitted file. This proves T1 reads the merged tree, not the fixture's working dir.
- H2 (suite edit that must go RED): put T5's `#` back under indentation (`      # - run: ...`). The trailing-comment strip then removes the line too, so under mutation M5 T5 stays green. The column-0 `#` is what lets T5 discriminate M5 from M6, and this row pins that requirement (plan review).
- H3 (must-PASS non-canonical input): T2's workflow line `run: bash "./tests/scripts/test-wfonly2.sh" --binary "$X"` differs from T1's canonical `run: sudo bash <path>` in quoting, the `./` prefix and trailing args. The contract permits all three, so it must SKIP. Every SKIP leaf exits 1 with a `SHOULD-NOT-DISPATCH-*` marker, so removing the skip reds the row even under a weakened `has`.

**Anchor.** Not applicable. The guard compares no stored value (hash, count or manifest) against what it protects. Membership and workflows are both read live from the merged scratch on every run.

## Test Scenarios

Each test must fail before §1-§3 land (`cq-write-failing-tests-before`). New rows go in arm 13 after the existing rows-split and live-parity rows, labelled `(ix)`-`(xi)`, each with `ASSERTED=$((ASSERTED + 1))`. Fixture names `a13j`/`a13k` avoid the existing `arm 13i` label (plan review).

**Fixture a13j (one lane run, MEMBERSHIP_OK=1).** The stub `scripts/test-all.sh` has `scripts` enumerate `tests/scripts/test-registered.sh` only, and `scripts-heavy` enumerate `SUITE_COMMAND\t.github/scripts/test/run-all.sh\tbash\t.github/scripts/test/run-all.sh`. `test-memb.sh` is deliberately **not** enumerated: it must be a ci-step-only candidate so that T11 can catch the M12 reorder. Committed `.github/workflows/ci-step.yml`. The `#` on the commented line is in **column 0**, so only the whole-line filter (not the trailing strip) can drop it, and T5 then catches M5:

```yaml
name: ci-step
on:
  pull_request:
    paths:
      - "tests/scripts/test-pathsonly.sh"
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: sudo bash apps/x/infra/wfonly.test.sh
      - run: bash "./tests/scripts/test-wfonly2.sh" --binary "$X"
      - run: bash tests/scripts/test-registered.sh
#      - run: bash tests/scripts/test-commented.sh
      - run: echo hi  # tests/scripts/test-trailing.sh
      - run: bash tests/scripts/test-prefix.sh.bak
      - run: bash .github/scripts/test/test-child.sh
      - run: bash tests/scripts/test-memb.sh
```

Leaves `wfonly.test.sh` and `test-wfonly2.sh` print `SHOULD-NOT-DISPATCH-*` and exit 1. Every other leaf exits 0. Members: `stub-pass` plus `memb-member|fast|bash tests/scripts/test-memb.sh`.

- **T1** (workflow-only, SKIP; canonical `sudo bash <path>` shape): `has 'member=wfonly.test tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=ci-step.yml'`, no `SHOULD-NOT-DISPATCH-WFONLY`, `LANE_RC=0`, terminal `verdict=PASS`, and `! has 'ci-step-scan=degraded'`.
- **T2** (second workflow-only, SKIP; also the must-PASS non-canonical input, since quoting, the `./` prefix and trailing args differ from T1). It is also the row that catches a `_wrc` not being reset per iteration, because `test-wfonly2` sorts after suites whose scans return 1. Keep that ordering, and say so in a test comment: `member=test-wfonly2 tier=branch verdict=SKIP seconds=0 reason=ci-step-only`.
- **T3** (registered suite that a workflow also names; still runs): `member=test-registered tier=branch verdict=PASS`.
- **T4** (neither: no group, no workflow; runs bare): an extra `tests/scripts/test-neither.sh` gives `member=test-neither tier=branch verdict=PASS`. It sorts after `apps/x/...`, which is SKIPped, so it catches a sticky-skip mutant.
- **T5** column-0 comment only → `member=test-commented tier=branch verdict=PASS`.
- **T6** trailing comment → `member=test-trailing tier=branch verdict=PASS`.
- **T7** prefix collision → `member=test-prefix tier=branch verdict=PASS`. **T7b** paths-list only → `member=test-pathsonly tier=branch verdict=PASS`.
- **T10** run-all child, flag set → `member=test-child tier=branch verdict=PASS`.
- **T11** member-table precedence over a ci-step-only candidate → `member=test-memb tier=branch verdict=SKIP seconds=0 reason=in-member-table`.
- Every a13j/a13l run also asserts `! has 'branch-tier truncated'`. a13j dispatches 7 suites, and a skip-removed mutant dispatches 9, both under `BRANCH_TIER_CAP=12`. A row must fail because of its mutation, never because the list was truncated.

**Fixture a13l (deepen-plan additions; a separate lane run so a13j stays under the cap).** The stub's `scripts-heavy` enumerates the run-all row (flag set), and `infra` enumerates `tests/scripts/test-infrareg.sh`. Committed `.github/workflows/more.yml`:

```yaml
jobs:
  b:
    runs-on: ubuntu-latest
    steps:
      - name: block body (the #13857 measure.test.sh shape)
        run: |
          set -e
          bash apps/y/test/infra/blockonly.test.sh --binary "$B"
      - run: bash tests/scripts/test-multi.sh.bak; bash tests/scripts/test-multi.sh
      - run: bash mytests/scripts/test-preb.sh
      - run: bash .github/scripts/test/sub/test-nested.sh
      - run: bash tests/scripts/test-infrareg.sh
```

Leaves `blockonly.test.sh`, `test-multi.sh`, `test-nested.sh` and `test-infrareg.sh` print `SHOULD-NOT-DISPATCH-*` and exit 1. `test-preb.sh` exits 0.

- **T2b** → `member=blockonly.test tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=more.yml`.
- **T13** → `member=test-multi tier=branch verdict=SKIP seconds=0 reason=ci-step-only`.
- **T14** → `member=test-preb tier=branch verdict=PASS`.
- **T15** → `member=test-nested tier=branch verdict=SKIP seconds=0 reason=ci-step-only`.
- **T16** → `member=test-infrareg tier=branch verdict=SKIP seconds=0 reason=needs-deps`.
- All five also assert no `SHOULD-NOT-DISPATCH` and `! has 'branch-tier truncated'`.

**Fixture a13m (non-regular workflow entry).** A runner is present (MEMBERSHIP_OK=1). Commit `.github/workflows/d.yml/keep`, a directory named `d.yml`, and a `.github/workflows/ci-step.yml` naming `tests/scripts/test-wfdir.sh` (leaf exits 1).
- **T9b** → `LANE_RC=1`, `ci-step-scan=degraded member=test-wfdir reason=scan-failed`, and `member=test-wfdir tier=branch verdict=RED`. This works whatever language the scan is written in.

**T8 (degraded membership), folded into existing arm 13 (ii), fixture a13b.** That fixture has no runner, so `MEMBERSHIP_OK=0`. Additionally commit `.github/workflows/ci-step.yml` with `- run: bash tests/scripts/test-redleaf.sh`. The existing assertion (`LANE_RC=1`, `member=test-redleaf`, `verdict=RED`) becomes the M1 row with no new lane run (plan review). Tighten its anchor to `member=test-redleaf tier=branch verdict=RED`.

**Empty-workflows guard (M7 of plan review).** Add `! has 'ci-step-scan=degraded'` to the existing arm 13 (iv) run (a13d: runner present, no `.github/workflows`, `test-declined` dispatches). This proves an empty glob is rc 1, not a scan failure.

**Fixture a13k (scan failure + flag unset + merged-in workflow).** The stub enumerates only `scripts` (no run-all row) and registers nothing the rows use. Exact setup order, so the main-only workflow is **absent from the feat-x checkout**:
1. `new_fixture a13k`, which leaves feat-x checked out one commit ahead.
2. `g "$F" checkout -q main`; write and commit `.github/workflows/main-only.yml` naming `tests/scripts/test-wfmain.sh`; `g "$F" push -q origin main`; `g "$F" fetch -q origin`; `g "$F" checkout -q feat-x`. **No rebase or merge** of feat-x.
3. On feat-x, commit the stub runner, `.github/workflows/ci-step.yml` naming `tests/scripts/test-wfscan.sh` and `.github/scripts/test/test-child2.sh`, and the three leaves (each exits 1).

- **T9** (scan failure → run): a PATH shadow for `awk` exits 2 when any operand matches `*/.github/workflows/*.yml` and otherwise `exec`s the real awk. Resolve the real awk with `command -v awk` before prepending the shadow dir; the shape is the same as `a26_shadow`. The lane's only other awk call (the `!seen` dedup) has no file operand and passes through. Expect `LANE_RC=1`, `ci-step-scan=degraded member=test-wfscan reason=scan-failed`, and `member=test-wfscan tier=branch verdict=RED`. The **twin** unshadowed run shows `member=test-wfscan tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=ci-step.yml` and `! has 'ci-step-scan=degraded'`.
- **T10b** (flag unset → the child is not exempt): in the twin run, `member=test-child2 tier=branch verdict=SKIP seconds=0 reason=ci-step-only`.
- **T12** (scan reads the merged scratch): in the twin run, `member=test-wfmain tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=main-only.yml`.

**Existing rows that must stay green unchanged:** arm 13 (i) (no runner → degraded → run). (iv) `test-declined` (unregistered, no workflows → PASS). The rows-split rows (13g/13h). Arm 23 (its `ci.yml` names no suite). The full suite: `bash scripts/pre-push-ratchet-lane.test.sh` reports `0 failed` and `ASSERTED >= MIN_ASSERTED`.

## User-Brand Impact

**If this lands broken, the user experiences:** the operator's `git push` or `gh pr ready` is blocked by a false RED that remains (a skip that fails to fire), or a branch-touched suite is silently not judged locally (a skip that fires too broadly). That suite is still judged by its workflow step and by the required `test` context.
**If this leaks, the user's workflow is exposed via:** no data path. The lane reads only the merged tree's workflow YAML and the runner's enumerate output, and writes receipts to the operator's terminal.
**Brand-survival threshold:** none

- threshold: none, reason: developer-local pre-push tooling under `scripts/`; no `SENSITIVE_PATH_RE` path is touched, and the required `test` CI context remains the merge gate for every suite it runs (ADR-183); a ci-step-only suite is judged by its non-required workflow check instead (#14107).

## Acceptance Criteria

- [x] AC1: On a fixture where a branch-touched suite is in no group and is named on a non-comment workflow line with `MEMBERSHIP_OK=1`, the lane prints `RATCHET_LANE member=<name> tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=<file>.yml` and does not dispatch it (T1, T2).
- [x] AC2: A registered suite and a "neither" suite still dispatch (T3, T4). A degraded enumerate dispatches the workflow-only suite (T8).
- [x] AC3: A failed scan dispatches the suite and prints `RATCHET_LANE ci-step-scan=degraded member=<name> reason=scan-failed skip=disabled` (T9, with the unshadowed twin SKIPping). A missing workflows dir is rc 1: no degraded receipt (arm 13 (iv)).
- [x] AC4: Column-0 comment, trailing-comment, prefix-collision, left-boundary and paths-list-only references do not SKIP (T5, T6, T7, T14, T7b). A `run: |` block-body path and a second occurrence on a line do SKIP (T2b, T13). A nested `.github/scripts/test/sub/` suite is not exempt (T15). `needs-deps` precedence is kept (T16). A non-regular `*.yml` entry is a scan failure (T9b). A run-all child dispatches only while run-all.sh is registered (T10, T10b). Member-table precedence is kept (T11). The scan reads `$SCRATCH` (T12).
- [x] AC5: `bash scripts/pre-push-ratchet-lane.test.sh` ends `=== Results: N passed, 0 failed ===`, and `MIN_ASSERTED` equals the recounted exact `ASSERTED` total, with the floor comment's arithmetic extended.
- [x] AC6: `git diff origin/main --stat` lists only `scripts/pre-push-ratchet-lane.sh`, `scripts/pre-push-ratchet-lane.test.sh`, the ADR-242 addendum (added by review ruling Q6), this plan file, and the pipeline-written files under `knowledge-base/project/specs/feat-one-shot-14096-ratchet-lane-ci-step-only/` (`tasks.md`, `decision-challenges.md`, `session-state.md`), plus any learning file `soleur:compound` writes and a regenerated `knowledge-base/INDEX.md` if the pipeline commits one. In the lane script, the non-comment changes sit inside the branch-tier section: the enumerate parse loop line, the function, and the SKIP arm. (Amended by review ruling Q6: ADR-242 gains a dated addendum, so `knowledge-base/engineering/architecture/decisions/ADR-242-*.md` is also allowed.)
- [x] AC7: `shellcheck scripts/pre-push-ratchet-lane.sh` shows no new findings relative to origin/main.
- [ ] AC8: The PR body contains `Closes #14096` and links the CTO ruling rows in `decision-challenges.md`.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected. This is an infrastructure/tooling change to a developer-local pre-push hook, with no UI surface, no user data, and no spend or legal effect.

## Observability

```yaml
liveness_signal:
  what: "the per-member receipt line 'RATCHET_LANE member=<suite> tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=<file>.yml'"
  cadence: "every pre-push lane run that touches a qualifying suite"
  alert_target: "operator terminal (lefthook ratchet-lane / scripts/hooks/pre-push stage 1 output); ship's ready gate reads the terminal verdict"
  configured_in: "scripts/pre-push-ratchet-lane.sh branch-touched suite tier"
error_reporting:
  destination: "stdout receipt 'RATCHET_LANE ci-step-scan=degraded member=<suite> reason=scan-failed skip=disabled'"
  fail_loud: "yes: a scan failure dispatches the suite (fail toward coverage), so a real defect still reds the lane and retains its log under .git/ratchet-lane/"
failure_modes:
  - mode: "workflow scan errors (unreadable .yml, awk rc outside 0/1)"
    detection: "ci-step-scan=degraded receipt line + the suite's own dispatched verdict line"
    alert_route: "operator terminal at push time"
  - mode: "membership probe degraded (MEMBERSHIP_OK=0)"
    detection: "existing 'membership-probe=degraded reason=enumerate-failed skips=disabled' receipt; no ci-step-only SKIP can fire"
    alert_route: "operator terminal at push time"
  - mode: "over-broad skip (suite skipped that no workflow step runs)"
    detection: "the receipt names the workflow file, so the operator can open it; CI's required test context still runs any test-all-registered suite"
    alert_route: "operator terminal; PR CI checks"
logs:
  where: "operator terminal receipt; non-PASS member logs retained under .git/ratchet-lane/ (existing retain_log)"
  retention: "existing lane retention (unchanged)"
discoverability_test:
  command: "grep -o reason=ci-step-only scripts/pre-push-ratchet-lane.sh"
  expected_output: "reason=ci-step-only"
```

Observability layer: this is a local CLI hook, so the operator terminal receipt is the only layer. It never runs on a server, so Sentry and Better Stack do not apply. No SSH is involved.

## Architecture Decision (ADR/C4)

Superseded by review ruling Q6: a dated addendum is appended to ADR-242 in this PR. Original text: Skipped (gate 2.10 not triggered). The change adds a skip reason inside an existing lane tier. It moves no ownership, trust or substrate boundary and reverses no ADR. ADR-242 describes the tier at a level this change does not falsify, and the precedent rows-split skip shipped without an amendment. No C4 element (actor, system, container or relationship) is touched.

## Risks

- **Sibling PR #13966 merge conflict.** It edits both files: lane hunks near the header (~43-139), 400, the conditional functions (591-614), the member loop (707-779) and the branch loop's tail (936-950), plus `MIN_ASSERTED` and its recount comment. This plan's edits sit in the branch-tier section between the membership probe and the dispatch (the enumerate parse body, and the gap after the `rows-split` block), which does not overlap those hunks. The `MIN_ASSERTED` line and its comment **will** conflict textually. Whoever merges second recounts and sums both increments. #13966 also adds a `workflow-consumers` conditional member and an `UNMEASURED` verdict, which do not interact with `ci-step-only`. A suite SKIPped here is not dispatched by the branch tier, and #13966's conditional member runs from the member table.
- **Accepted local-coverage loss.** 33 suites (census above) stop running locally when touched. Ruled acceptable: the workflow step runs them at PR time. For 31 of them that check is not required, so ship blocking on its red is tracked in #14107.
- **Hardcoded run-all exemption** (CTO dissent). A future nested runner that globs its children will look "in no group". The comment block names this. A future instance should generalize the exemption, not add a second literal.
- **awk portability.** The lane already depends on awk. The scan uses only POSIX `index`, `substr`, `sub` and `ENVIRON`.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, holds only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. This plan fills it with `none` plus a reason.
- The scan must read `$SCRATCH`, not the cwd checkout. Fixtures must **commit** their workflow files (H1, T12).
- The run-all flag is an arm of the token `case` itself. A check placed after the suite-shape arms filter the token can never fire (CTO amendment 1).
- Pass the path through `ENVIRON`, never `awk -v`, because branch file names are branch-controlled bytes and `-v` processes escapes.
- Recount `MIN_ASSERTED` as the exact dynamic count and extend the comment arithmetic. A bare bump breaks the floor's contract.

## Decisions

Recorded in `knowledge-base/project/specs/feat-one-shot-14096-ratchet-lane-ci-step-only/decision-challenges.md`.
