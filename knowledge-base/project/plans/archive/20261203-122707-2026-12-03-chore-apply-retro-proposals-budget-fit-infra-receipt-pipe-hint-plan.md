---
title: "chore: apply three approved retrospective proposals (compound budget-fit, killed-runner infra receipt, ruling-gate pipe hint) plus one learning"
date: 2026-12-03
slug: chore-apply-retro-proposals-budget-fit-infra-receipt-pipe-hint
branch: feat-one-shot-retro-proposals-13353
issue: 13353
closes: none
type: chore
priority: p3
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

## Overview

This PR applies three operator-approved session-retrospective proposals and captures one learning. Each proposal changes one skill surface and adds one content-anchored pin:

1. **compound-route-budget-fit.** Compound's route step must leave the routed file passing the body-budget lint, and must fit the bullet when it writes it, not later at ship.
2. **infra-shard-killed-ci-fallback.** In the affected-gate exit contract, a runner the host kills under contention, with no red printed, gets a defined receipt path through CI. The operator's amendment applies: CI counts as a receipt only for suites it actually ran.
3. **ruling-gate-pipe-escape-hint.** The technical-ruling gate's arity FAIL text stops steering a pipe inside a command or regex toward a `\|` escape.
4. **Learning.** `2026-12-03-the-edits-i-made-to-pass-the-lints-changed-what-the-text-said.md` is added, byte-identical to the redaction-checked source.

Detail level is MORE. The change is prose plus pins across three skill surfaces, two test suites, one new suite and one new reference file.

Proposal sources are records `compound-route-budget-fit`, `infra-shard-killed-ci-fallback` and `ruling-gate-pipe-escape-hint`. Read them with `bash plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh show --id <id>`, run from the bare root. All three have status `approved`, category skill/workflow, `eval_gate_required: false`. Apply them per `soleur:heal-skill` Steps 5-6.

**Operator hard constraint.** The inngest host replace belongs to another session. Do NOT run `inngest-host-replace`, and do NOT run any `op=resume`, without the operator's explicit go. Nothing in this plan needs either.

## Enhancement Summary

**Deepened on:** 2026-12-03

**Passes:**

- Halt gates 4.6, 4.7, 4.8, 4.11 and 4.12 passed. Gates 4.55, 4.9, 4.10 and 4.13 did not trigger.
- Verify-the-negative and attribution sweep: the cited rule ids exist, and the commits cited in the learning are from the squash-merged #13353 branch, so they are not on main by design.
- Consumer census of the contract text.
- `soleur:engineering:review:test-design-reviewer` reviewed the prescribed pins.

The full all-agents fan-out was not run. This is a three-file prose-and-pin change, and the operator asked for a proportionate plan.

### Key Improvements

1. Pins normalize whitespace and match with here-strings, so a re-wrap cannot split a phrase and none of the checks uses the banned `printf | grep -q` under pipefail.
2. Guard 2 now pins "no red was printed" and "rc 1 stays stop-and-fix", the two clauses that keep a real failure from being paid with a CI run and keep the path out of repos that lack the workflow.
3. The 3b filter is narrowed to the arity message, and a source-parity assertion makes a second arity branch go RED. Floors are exact: `pr_exp` 506 (503 without `timeout`) and `:-512`.
4. The contract path resolves from `$REPO_ROOT`, not from `$SUT`.

### New Considerations Discovered

- `ship-battery-owed.test.sh` T19h keeps a CLOSED census of files naming `gate-or-skip` or `--token-only` under `plugins/soleur/skills`. The new compound reference file and the contract section must not name either token. The 2b text and the 1a text satisfy this.
- The backtick-file-reference rule (`components.test.ts`) applies to SKILL.md bodies only, so `references/route-budget-fit.md` may name `scripts/lint-skill-body-budget.py` in backticks.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

**Premise validation (Phase 0.6):**

- #6480 is OPEN, so the `battery-owed.sh` infra refusal stays.
- #13439 (the fourth proposal) is OPEN and out of scope.
- #12852 is OPEN (the general 50-byte headroom warning).
- #13353 is MERGED. It is this branch's namesake, not a blocker.
- The collision pre-check hit PR #13441, which is this branch's own WIP draft (`headRefName` = this branch), so it is not a duplicate. Its foreign `test-all.sh` processes belong to the `compound-13336-ship-segment` worktree. They are unrelated, but they mean the host is contended: run suites one at a time, not the full battery.
- Every cited path exists on `origin/main` at 221d1de613.

**Measured baselines** (merge base 221d1de6130d9674821fd942faf2d66c754e2be5):

- `plugins/soleur/skills/compound/SKILL.md` is 56960 bytes against a ceiling of 57000 (`plugins/soleur/test/skill-body-budget.json`), so 40 bytes are free. `python3 scripts/lint-skill-body-budget.py --base <merge-base>` passes (OK, 10 skills).
- The approved compound text adds 480 bytes (`printf '%s' '<text>' | wc -c`).
- `plugins/soleur/skills/work/SKILL.md` has 7 bytes free (359182 of 359189). It is not touched.
- The learning source sha256 is `f3284278cbe8c57b21fdf58a0e21d0eef244e8e9e494f1c4524bbf02301566aa` (5402 bytes). A durable copy is staged at `knowledge-base/project/specs/feat-one-shot-retro-proposals-13353/learning-source.md`, because the scratchpad can be cleared.

**Relevant files:**

- `plugins/soleur/skills/compound/SKILL.md` §Route Learning to Definition, step 3. It runs from the `3. **Default action (interactive and headless):**` item to `4. **File-issue exception:**`.
- `plugins/soleur/skills/ship/references/affected-gate-contract.md`: the `## Exit contract` table (rc 1 row) and the runner table (runner rc 3 maps to gate rc 1 `runner-signal`).
- `plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh`: the `bad-class` arity printf (anchor `the row must have exactly three cells`).
- `plugins/soleur/test/technical-ruling-gate.test.sh`: the table-driven `four-cell row|arity.md|1|bad-class` row, the "Row 1" file-line assertion, and the mutation control `killed_count ctrl "$pristine" bad-class 0 ...`.
- `plugins/soleur/scripts/affected-tests.test.sh`: the F4l and F4l2 header-contract parity greps (anchor `# header contract: the new reason is named`).
- `plugins/soleur/test/ship-battery-owed.test.sh`: T18e to T18i (`INFRA_REASON='operator ci-is-the-gate set, but the diff touches the infra surface'`) already pin the infra refusal by behaviour.
- `plugins/soleur/test/components.test.ts` §"references/ files are reachable from their skill". It checks that any file in the skill directory names a references file, and the new compound test sits inside that directory, so the pin itself must check the link inside SKILL.md (see the Guard Contract).
- `.github/workflows/infra-validation.yml`: `workflow_dispatch` exists, and so do the jobs `deploy-script-tests` (a 4-leg matrix running `apps/web-platform/infra/run-registered-suites.sh`), `deploy-script-tests-fixed` and `bastion-boot-rehearsal`.

**Applicable learnings:**

- `2026-09-23-compressing-prose-to-fit-a-byte-ceiling-dropped-the-conditions-that-made-it-correct.md`: the exact step-3 replacement text is fixed in this plan, so it is not compressed under a failing hook.
- Plan sharp edges: leave at least 50 bytes free on any byte-ceilinged SKILL.md the diff touches (#12821); pin the load-bearing clause, not a lead-in (#10499); register a new suite (#9307); rows in `decision-challenges.md` are machine-gated.

**Property List (Phase 0.6b):**

- P1. A bullet compound routes into a budgeted file is fitted, while the learning's Solution is in view, so the route commit itself passes the budget lint.
- P2. A fit that shortens a bullet keeps every rule clause or names the dropped one, and the bullet's learning pointer resolves to exactly one file.
- P3. A runner killed by host contention with no red printed is treated as a missing measurement. The pipeline gets a receipt from CI on the same SHA without asking the operator a technical question.
- P4. That CI receipt covers only the suites the run actually executed. Every other selected suite stays owed, and a new red still stops the pipeline.
- P5. The `ci-is-the-gate` infra refusal (#6480) is unchanged.
- P6. The arity FAIL remedy tells the agent to escape a pipe in prose and to rewrite one in a command or regex.
- P7. The learning lands byte-identical to the approved, redaction-checked source.

**Cut List:**

- The optional `work/SKILL.md` step-9 companion edit was cut. The operator's scope names three files, and work has 7 bytes of headroom.
- A new assertion on `battery-owed.sh` was cut. P5 is already covered by T18e to T18i, and this diff does not touch the file.
- A byte-size assertion in the compound test was cut. It would be a second ceiling beside `skill-body-budget.json`, and #12852 already tracks the general warning.
- A change to `lint-skill-body-budget.py` was cut. The proposal says the check belongs to the compound procedure, not to the lint.

**Local research** was done inline (direct greps and reads) rather than through the research agent fan-out, because this is a three-file prose-and-pin change on surfaces already read in full. External research is skipped: there are no external APIs and the repo patterns are clear. The functional-overlap check does not apply, since the work edits existing skill prose.

## Research Reconciliation: Proposal vs. Codebase

| Proposal claim | Reality | Plan response |
|---|---|---|
| Append 480 bytes to compound step 3 | compound has 40 bytes free, and the ceiling is read from the merge base | CTO F1: the full text goes to `references/route-budget-fit.md`, and a condensed step 3 keeps an imperative pointer that names both conditions. The net change is -16 bytes (56944) |
| "Pin test alongside affected-tests.test.sh or the contract's existing parity rows" | No test pins the contract's row text. F4l/F4l2 are the closest parity rows | CTO F3: add new rows after F4l2 |
| "Take its `deploy-script-tests` legs as the receipt" | Infra Validation also runs dedicated suites in `deploy-script-tests-fixed` and `bastion-boot-rehearsal`, and the path filter can skip legs | CTO F5: count receipts suite by suite under the operator amendment |
| The rc 1 row names Infra Validation verbatim | `affected-gate-contract.md` ships with the plugin and governs user repos | CTO F4: use generic wording with this repo's names in a parenthetical, and keep stop-and-fix when the repo has no such workflow |

## Proposed Solution

### 1. compound route budget fit (CTO F1, F2)

**1a. New file** `plugins/soleur/skills/compound/references/route-budget-fit.md`. It carries the full approved Corrected text as step-gated detail:

```markdown
# Fit a routed bullet to its file's byte budget

Read from compound's Route Learning to Definition step 3 when an append grows a byte-ceilinged file.

After the append, the routed file must still pass the body-budget lint: `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base HEAD origin/main)"`. Ceilings live in `plugins/soleur/test/skill-body-budget.json` and are read from the merge base, so the same diff cannot raise them. If it does not pass, fit the bullet HERE, before the route commit, by one of two routes:

1. Move the detail into a step-gated `references/` file of the target skill, and link it from the bullet.
2. Shorten the bullet. If you shorten it, list each rule clause of the learning's Solution that the bullet carried, and keep every clause or name the dropped one in the commit body.

Either way, the pointer must still match exactly one learning file: `git ls-files 'knowledge-base/project/learnings/**' | grep -cF '<pointer>'` prints `1`.

**Why:** #13353 — ship's merge-base lint found `work/SKILL.md` 601 bytes over after compound routed a bullet into it; the ship-time trim dropped the "hash-pin the prefix" step and left a pointer ("learning dated 2026-12-02") that matched 10 files, and a separate review round was needed to restore both. See `knowledge-base/project/learnings/2026-12-03-the-edits-i-made-to-pass-the-lints-changed-what-the-text-said.md`.
```

The pipes in that file's prose and fenced commands are fine: it is a skill reference, not a `decision-challenges.md` table. Work runs both literal commands once before committing.

**1b. Replace step 3** of `compound/SKILL.md` (the span from `3. **Default action` up to but excluding `4. **File-issue exception`, including its trailing blank line) with exactly this text. Measured on a full-file simulation: step 3 goes from 1579 to 1563 bytes, so the file goes from 56960 to **56944**, which is 56 bytes under the 57000 ceiling and satisfies the 50-byte floor. The simulation has no `` `scripts/...` `` backtick reference, which `components.test.ts` §"No backtick file references in skills" rejects.

````markdown
3. **Default action (interactive and headless):** Apply the edit directly to the target skill/agent/AGENTS.md file. **Always use worktree-absolute paths** (`<worktree-root>/plugins/soleur/skills/<skill>/SKILL.md`) for Edit/Write calls — never `../../plugins/...` relatives, which escape the worktree to the bare repo root's stale synced copies. Verify after the edit with `git status --short` in the worktree: if the file is not listed as modified, the edit landed outside the worktree; re-apply it. Commit with `skill: route <basename> <summary>`. Sanitize `<basename>` and `<summary>` before interpolation — `BASENAME=$(basename "$TARGET" | tr -cd '[:alnum:]._-')` — or pass the message via a heredoc (`git commit -m "$(cat <<EOF\nskill: route ...\nEOF\n)"`) so backticks or `$(...)` in a learning-file-derived basename cannot command-substitute.
   The edit surface is BOUNDED **per file**: each affected file gets a single bullet-point append, a single Sharp Edges entry, or a ≤3-line instruction clarification. After the append, run `lint-skill-body-budget.py --base <merge-base>` and confirm the bullet's pointer matches exactly one learning file; on FAIL, fit it before the route commit per [route-budget-fit.md](../references/route-budget-fit.md). Multi-file edits are allowed when the insight is **convergent** — one rule with parallel per-skill bullets. Each file's surface is still bounded on its own. Edits that change existing bullet semantics or modify AGENTS.md rule wording remain OUT OF SCOPE for direct edit — file an issue instead.
````

Convenience copies: the step text is at `/tmp/claude-1000/-data-git-repositories-jikig-ai-soleur/1bcdaf5c-841e-4b33-8af3-c0d692b397ff/scratchpad/step3-after.md` and the full-file simulation at `.../scratchpad/compound-sim2.md`. The block above is authoritative. Do not reword it at work time, because the byte margin is 6 bytes over the floor.

**Clause inventory**, to be reproduced in the commit body (this dogfoods P2). Every rule clause of the old step 3 survives:

- direct edit in both modes
- worktree-absolute paths
- never `../../` relatives (the reason is kept)
- `git status --short` verification and re-apply
- the commit subject
- sanitize, or use a heredoc (the example is kept)
- the per-file bound with its three shapes
- the convergent multi-file allowance
- each file bounded on its own
- semantic or AGENTS.md wording changes go OUT OF SCOPE (file an issue)

Condensed without loss: the stale-copy reason, the re-apply sentence, and "satisfy the bounded-surface budget on its own", which becomes "is still bounded on its own".

Dropped: the illustrative enum-gate example sentence. It carries no rule clause (taste row).

Changed in form: the approved "must still pass … after the append" is now an imperative, "After the append, run … and confirm …" (devex review). The lint is named by basename, because a `scripts/` backtick path is rejected by `components.test.ts`.

Lines are reflowed: each removed wrap saves 3 bytes, and the rendering is the same.

**1c. New suite** `plugins/soleur/skills/compound/test/route-budget-fit.test.sh` (CTO F2). Source `plugins/soleur/test/test-helpers.sh` for `assert_eq` / `print_results`, the repo standard, and run `set -euo pipefail`. Append `|| true` to every `grep -c`, so `set -e` cannot abort before the diagnostics print.

- Extract the slice with `awk '/^4\. \*\*File-issue exception/{exit} /^3\. \*\*Default action/{f=1} f'`. This excludes the step-4 line. Then assert:
  - the start anchor and the end anchor (`^4\. \*\*File-issue exception`) each occur exactly once in SKILL.md;
  - the slice is non-empty.

  A renamed anchor must go RED, not run on to EOF.
- Normalize whitespace before matching, so a later re-wrap cannot split a phrase: `slice="$(awk '…' "$F" | tr '\n' ' ' | tr -s ' ')"`. Do the same to the reference file. Match with a here-string (`grep -qF -- "$needle" <<<"$slice"`), never `printf | grep -q`, because this repo bans that under pipefail. In the slice, assert that each of `lint-skill-body-budget.py --base`, `exactly one learning file` and `](../references/route-budget-fit.md)` occurs at least once. The link must be checked inside SKILL.md step 3: the components reachability census also counts this test file's own mention, so that census cannot vouch for SKILL.md.
- In `references/route-budget-fit.md`, assert one clause: `name the dropped one in the commit body` (the P2 operator-relevant clause; DHH review trimmed the rest).
- End with `print_results <N>`, where N is the exact assertion count.
- Register the suite:
  - run `python3 scripts/regenerate-shard-manifest.py --incremental --write`;
  - declare `AFFECTED_PLUGINS_SOLEUR_SKILLS_COMPOUND_TEST_ROUTE_BUDGET_FIT_TEST_SH_PATHS` in `scripts/lib/test-affected-paths.sh`, listing `compound/SKILL.md`, the reference file and the suite itself;
  - once the suite is tracked, run `bash scripts/lint-orphan-test-suites.sh`;
  - if `scripts/suite-durations.tsv` or a census reports the suite as unclassified, add the row it names.

### 2. affected-gate contract: killed-runner receipt (CTO F3, F4, F5, F6)

**2a. rc 1 row.** In the `## Exit contract` table only, append this to the end of the rc 1 Skill-action cell, before the closing cell pipe:

```text
; `runner-signal` under contention with no red: see [rc 1 runner-signal under contention](#rc-1-runner-signal-under-contention)
```

The Meaning cell stays unchanged, and the added text contains no literal pipe.

**2b. New subsection**, placed directly after the paragraph that begins `Multi-stack aggregation:` and before `## Token-aware front door`:

```markdown
### rc 1 runner-signal under contention

A runner killed by the host is a missing measurement, not a verdict. This path applies only when all three hold: the gate exits rc 1 with `reason=runner-signal`; the runner was signal-killed (137/143) and no red was printed (no `[FAIL]` line, no completed suite with a non-zero `rc=`); and the host was contended, shown by printed evidence (a `[contention] BANNER CAPACITY_CONTENDED` line, or the run or kernel log shows the OOM killer). Then:

1. Do not retry locally on the same box, and do not ask the operator to free memory (`hr-technical-fork-is-not-an-operator-question`).
2. Push the branch to its draft PR.
3. Read the CI workflow run that runs the same suites on that exact SHA (in this repo: Infra Validation, `.github/workflows/infra-validation.yml`). If the push did not trigger one, dispatch it on the branch and arm a watch on the run (`hr-dispatch-async-must-arm-watch`).
4. The run is a receipt only for suites it actually ran: a suite the local shard selected counts only if that run's logs show it ran (in this repo: the `deploy-script-tests` legs, `deploy-script-tests-fixed`, `bastion-boot-rehearsal`). Any selected suite the run skipped, cancelled or does not include stays owed. Pay each owed suite with a CI run that includes it, or run it alone once the contention banner clears; until then the gate is not passed and ship does not mark the PR ready.
5. Compare each red leg to main's latest run by suite name. A red leg not also red on main stops the pipeline, the same as a local red.
6. Record in session-state and the PR Test plan: "local infra shard not completed (signal-killed under contention); receipt = <workflow> run <id> on <sha>" (in this repo: "receipt = Infra Validation run <id> on <sha>").

If the repo has no such workflow, rc 1 stays stop-and-fix. This path does not change `battery-owed.sh`: an operator `ci-is-the-gate` token still does not waive the infra surface while #6480 is open.
```

The record phrase keeps the operator-approved verbatim form ("receipt = Infra Validation run <id> on <sha>") as this repo's instance. The generic `<workflow>` form satisfies CTO F4 for user repos: three reviewers flagged the repo-specific name.

**2b-check.** Run `bash scripts/markdown-lint.sh plugins/soleur/skills/ship/references/affected-gate-contract.md plugins/soleur/skills/compound/references/route-budget-fit.md`. This is the repo's pinned markdownlint-cli runner; do not use an unpinned `npx` runner. The heading slugs to `#rc-1-runner-signal-under-contention`.

**2c. Pin rows** in `plugins/soleur/scripts/affected-tests.test.sh`, directly after the F4l2 line (CTO F3). Resolve the contract as `$REPO_ROOT/plugins/soleur/skills/ship/references/affected-gate-contract.md`. It is a repo document, not part of the gate, so do not derive it from `$SUT`, which `AFFECTED_TESTS_SUT` can relocate. Normalize each extracted section's whitespace (`tr '\n' ' ' | tr -s ' '`), and match with a here-string, `grep -qF -- "$needle" <<<"$sec"`. Never use `printf | grep -q`: the suite header bans it under pipefail. Then:

- **F4n1.** Extract the `## Exit contract` section (awk, up to the next level-2 heading). Inside it, anchor the rc 1 row with `^\| 1 \|`, which avoids the runner table's own `| 1 |` row, and use `grep -F` to check for `#rc-1-runner-signal-under-contention`.
- **F4n2.** Extract the `### rc 1 runner-signal under contention` section (awk, from that heading up to the next level-2 heading) and assert it is non-empty. Then run one loop over a needle array, printing one pass or fail line per needle:
  - `reason=runner-signal`
  - `137/143`
  - `no red was printed`
  - `CAPACITY_CONTENDED`
  - `only for suites it actually ran`
  - `stays owed`
  - `ship does not mark the PR ready`
  - `local infra shard not completed (signal-killed under contention)`
  - `receipt = Infra Validation run <id> on <sha>`
  - `not also red on main stops the pipeline`
  - `rc 1 stays stop-and-fix`

  The loop runs even when the section is empty, so a missing section reds every needle and the assertion count stays fixed.
- Add `plugins/soleur/skills/ship/references/affected-gate-contract.md` to `AFFECTED_PLUGINS_SOLEUR_SCRIPTS_AFFECTED_TESTS_TEST_SH_PATHS` in `scripts/lib/test-affected-paths.sh`, with a one-line comment, so that a contract edit selects this suite.
- Raise the `print_results "${AFFECTED_TESTS_MIN_ASSERTIONS:-499}"` floor to `:-512`, which is +13: 1 for F4n1, plus 1 non-empty check and 11 needles for F4n2. Recount against a live run.

**2d. No edits** to `plugins/soleur/skills/ship/scripts/battery-owed.sh` or `plugins/soleur/test/ship-battery-owed.test.sh`. Rows T18e to T18i stay green unchanged.

### 3. technical-ruling gate pipe hint

**3a.** In `technical-ruling-gate.sh`, change the arity printf to exactly the approved Corrected line:

```bash
      printf '[FAIL] %s:%s: bad-class - the row must have exactly three cells: Item | Class | Ruling (in prose write a literal pipe as \\|; inside a command or regex, rewrite it with no pipe, because a copied \\| is a literal pipe under grep -E, not alternation)\n' "$shown" "$ln" >&2
```

**3b.** In `technical-ruling-gate.test.sh`, directly after the "Row 1: the failing row is row 2" assertion, add one content-anchored assertion block. The clause match is fixed-string, so the assertion carries no pipe escape:

```bash
# arity remedy: every bad-class line separates the prose escape from the command/regex rewrite.
run "$GATE" "$FIXTURES/arity.md"
n_bad="$(grep -cE '^\[FAIL\] .*: bad-class - the row must have exactly three cells' "$TMP/last.err" || true)"
n_hint="$( { grep -E '^\[FAIL\] .*: bad-class - the row must have exactly three cells' "$TMP/last.err" || true; } | grep -cF 'inside a command or regex, rewrite it with no pipe' || true)"
assert_eq "$n_bad" "$n_hint" "arity: every bad-class line carries the command/regex rewrite clause"
assert_eq "1" "$(( n_bad >= 1 ? 1 : 0 ))" "arity: the fixture produced at least one bad-class line"
# source parity: every arity printf in the gate carries the clause (a second branch the fixture never fires).
assert_eq "$(grep -cF 'bad-class - the row must have exactly three cells' "$GATE" || true)" "$(grep -cF 'inside a command or regex, rewrite it with no pipe' "$GATE" || true)" "arity: every arity printf in the gate carries the rewrite clause"
```

Raise `pr_exp=503` to 506, and the value without `timeout` from 500 to 503. Extend its comment with `+ arity remedy clause, floor and source parity`. Verify the exact delta against a live run, because the harness counts `assert_eq` calls. The mutation control (`killed_count ctrl "$pristine" bad-class 0 "$FIXTURES/pass-mixed.md"`) must stay green.

### 4. Learning capture

The planning commit tracks the staged copy `knowledge-base/project/specs/feat-one-shot-retro-proposals-13353/learning-source.md`, so work can `git mv` it to `knowledge-base/project/learnings/2026-12-03-the-edits-i-made-to-pass-the-lints-changed-what-the-text-said.md`. If the copy is untracked for any reason, use `mv` plus `git add` instead.

After the move:

- Verify that `sha256sum` equals `f3284278cbe8c57b21fdf58a0e21d0eef244e8e9e494f1c4524bbf02301566aa`.
- Do not edit the content; it is approved and redaction-checked.
- Run `node apps/web-platform/scripts/lint-fixture-content.mjs <learning>`, the lefthook learnings hook.

The new `references/route-budget-fit.md` links this learning path, so the learning must land in the same PR.

## Files to Edit

- `plugins/soleur/skills/compound/SKILL.md`: replace step 3 (1b)
- `plugins/soleur/skills/ship/references/affected-gate-contract.md`: the rc 1 cell clause (2a) and the new subsection (2b)
- `plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh`: the arity printf (3a)
- `plugins/soleur/test/technical-ruling-gate.test.sh`: one assertion block and the `pr_exp` floor (3b)
- `plugins/soleur/scripts/affected-tests.test.sh`: F4n1/F4n2 and the `print_results` floor (2c)
- `scripts/lib/test-affected-paths.sh`: the contract path in the affected-tests array, plus a new array for the compound suite (1c, 2c)
- `scripts/suite-shard-legs.tsv`: the registration row (1c), and `scripts/suite-durations.tsv` only if a census names it

## Files to Create

- `plugins/soleur/skills/compound/references/route-budget-fit.md` (1a)
- `plugins/soleur/skills/compound/test/route-budget-fit.test.sh` (1c)
- `knowledge-base/project/learnings/2026-12-03-the-edits-i-made-to-pass-the-lints-changed-what-the-text-said.md` (4, moved from the staged spec copy)

## Open Code-Review Overlap

None. Open `code-review` issues were checked against every planned path on 2026-12-03, and none match.

## User-Brand Impact

- **If this lands broken, the user experiences:** an operator running Soleur's pipeline gets wrong process guidance in one of three places:
  - compound routes a bullet that later fails ship's budget lint;
  - an agent on a contended host stalls or asks a technical question instead of reading CI;
  - an agent escapes a regex pipe and ships a ruling command that checks nothing.

  No end-user product surface is touched.
- **If this leaks, the user's workflow is exposed via:** nothing new. The changes are prose and test assertions. The learning is redaction-checked and carries no credentials or PII.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** the changes are internal skill prose and test pins with no runtime, data or user-facing path. The worst case is one slower pipeline run, not a user incident.

`threshold: none, reason: the diff touches only plugin skill prose, a gate's stderr message text, test suites and a learning; no auth, data, schema, API or infra path is changed.`

## Observability

This plan edits a plugin CLI gate's stderr text and skill prose. No server, infra or runtime surface is introduced.

```yaml
liveness_signal:
  what: the technical-ruling gate's arity FAIL line on stderr, and the per-suite pass/fail lines of the three touched suites
  cadence: per gate run (ship Phase 6, plan and work runs) and per test-all run in CI
  alert_target: the CI test check on the PR (red on a pin regression)
  configured_in: plugins/soleur/test/technical-ruling-gate.test.sh, plugins/soleur/scripts/affected-tests.test.sh, plugins/soleur/skills/compound/test/route-budget-fit.test.sh
error_reporting:
  destination: CI test job log (no Sentry surface; local CLI gate on the operator's machine)
  fail_loud: "[FAIL] <file>:<line>: bad-class - ... inside a command or regex, rewrite it with no pipe ..."
failure_modes:
  - mode: the remedy clause is reverted or gutted in technical-ruling-gate.sh
    detection: technical-ruling-gate.test.sh arity assertion goes RED in CI
    alert_route: PR test check
  - mode: the contract section loses its receipt-scope or stop-on-new-red clause
    detection: affected-tests.test.sh rows F4n1 to F4n5 go RED in CI
    alert_route: PR test check
  - mode: the compound pointer or its two conditions disappear from step 3
    detection: route-budget-fit.test.sh goes RED in CI
    alert_route: PR test check
logs:
  where: GitHub Actions test job logs
  retention: GitHub default (90 days)
discoverability_test:
  command: grep -c 'inside a command or regex, rewrite it with no pipe' plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh
  expected_output: "1"
```

## Guard Contract

These pins are assertion-based CI checks. The gate itself changes only its message text, not its detection. The matrices below are design reasoning. Only the rows marked **(run)** are acceptance criteria. The rest are recorded, not drilled, to keep serial runs on a contended host to a minimum (DHH review).

### Guard 1 — compound route-step budget-fit pin

**Property.** Step 3 of compound's route in SKILL.md names the budget lint with `--base` and the exactly-one-learning-file condition, and links the fit procedure, which carries the commit-body clause.

**Assembly.** There is one chokepoint: the step-3 slice of `plugins/soleur/skills/compound/SKILL.md`. It is bounded by the `3. **Default action` start anchor and the `4. **File-issue exception` end anchor, the end being exclusive. Add the one reference file `plugins/soleur/skills/compound/references/route-budget-fit.md`. The components reachability census is NOT part of the assembly, because it counts the test file's own mention.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `lint-skill-body-budget.py --base` from step 3, leaving it in the reference file | RED |
| 2 | Delete the `[route-budget-fit.md](../references/route-budget-fit.md)` link from SKILL.md; the test file still names the basename **(run)** | RED |
| 3 | Rename the `3. **Default action` anchor so the slice comes out empty (the guard's own dispatch) **(run)** | RED |
| 4 | Rename the `4. **File-issue exception` anchor so an unbounded slice would run to EOF | RED (end-anchor count check) |
| 5 | Move the exactly-one-learning-file phrase onto step 4's first line, a second member just outside the slice | RED |

**Harness rows.** If `print_results <N>` is lowered or deleted, the repo's `print_results` floor stops catching a deleted assertion. That is the standard harness check, and it is recorded here, not drilled. A must-PASS row: reflow step 3 onto different line breaks with the same words, and the suite stays green.

### Guard 2 — affected-gate killed-runner receipt pin

**Property.** The contract's rc 1 path for a contended signal-kill names its trigger, the per-suite receipt scope with "stays owed" and how the debt is paid, the stop-on-new-red rule and the record phrase, and the Exit contract's rc 1 row links that path.

**Assembly.** One file, `plugins/soleur/skills/ship/references/affected-gate-contract.md`, with two sites inside it: the Exit contract rc 1 row (inside the extracted `## Exit contract` section, not the runner table's rc 1 row) and the `### rc 1 runner-signal under contention` section. The pins live only in `affected-tests.test.sh` F4n1/F4n2.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the "stays owed" sentence, which carries the operator amendment **(run)** | RED (F4n2) |
| 2 | Delete the section heading but keep the body, so the section extraction comes out empty | RED (F4n2 non-empty check) |
| 3 | Remove the link from the Exit contract rc 1 row while the runner table's rc 1 row stays intact | RED (F4n1) |
| 4 | Delete "not also red on main stops the pipeline" | RED (F4n2) |
| 5 | Delete the owed-debt payment sentence ("ship does not mark the PR ready") | RED (F4n2) |
| 6 | Delete "no red was printed", so a real failure could be paid with a CI run | RED (F4n2) |
| 7 | Delete "rc 1 stays stop-and-fix", so the path would apply in repos without the workflow | RED (F4n2) |

**Harness rows.** Point the contract path at a nonexistent file: the empty-section check must report RED, not skip. A must-PASS row: reorder the section's numbered steps, and the suite stays green.

### Guard 3 — ruling-gate arity remedy pin

**Property.** Every `bad-class` arity FAIL line tells the agent to escape a pipe only in prose and to rewrite a pipe inside a command or regex.

**Assembly.** There is one emit site, the arity printf in `technical-ruling-gate.sh`. It is the only `bad-class - the row must have exactly three cells` printf; `grep -c` prints `1`. The assertion runs the real gate on `fixtures/technical-ruling-gate/arity.md`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Revert the printf to the old `(write a literal pipe as \\|)` remedy **(run)** | RED |
| 2 | Keep "in prose write a literal pipe as \\|" and drop the "inside a command or regex" clause **(run)** | RED |
| 3 | Add a second arity printf branch without the clause, a second member after a compliant first that the fixture never fires | RED (source-parity assertion) |
| 4 | Make the arity fixture produce no bad-class line (the guard's dispatch) | RED (floor at least 1) |

**Harness rows.** The existing mutation control row (`killed_count ctrl ... bad-class 0 pass-mixed.md`) stays green, and the `pr_exp` floor catches a deleted assertion. A must-PASS row: the fixture's FAIL line number changes and the assertion still holds, because it anchors on content, not on a line number.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "compound-route-budget-fit: in plugins/soleur/skills/compound/SKILL.md ... require the routed file to still pass `scripts/lint-skill-body-budget.py --base <merge-base>` after the append, and fit the bullet at route time" | 1a, 1b | mapped |
| 2 | "Add a test pinning that the route step names lint-skill-body-budget.py and the exactly-one-learning-file condition" | 1c | mapped |
| 3 | "Mind compound/SKILL.md's own body budget (check its ceiling in the lint's ceiling file)" | 1b (56944 projected, ceiling 57000) | mapped |
| 4 | "infra-shard-killed-ci-fallback: ... the `## Exit contract` rc 1 row: add the signal-killed (137/143)-under-contention-with-no-red case" | 2a, 2b | mapped |
| 5 | "OPERATOR AMENDMENT: the CI run is a receipt only for suites it actually ran; any suite the local shard selected that the run skipped stays owed" | 2b step 4, F4n3 | mapped |
| 6 | "Do NOT change battery-owed.sh or weaken its ci-is-the-gate infra refusal (#6480 stays open)" | 2d | mapped |
| 7 | "Add a pin test for the new row text" | 2c | mapped |
| 8 | "ruling-gate-pipe-escape-hint: ... change the remedy to \"in prose write a literal pipe as \\|; inside a command or regex, rewrite it with no pipe ...\"" | 3a | mapped |
| 9 | "Add one content-anchored assertion in plugins/soleur/test/technical-ruling-gate.test.sh ... keep the mutation control row green" | 3b | mapped |
| 10 | "Learning capture: add knowledge-base/project/learnings/2026-12-03-the-edits-i-made-to-pass-the-lints-changed-what-the-text-said.md with the exact content of ... learning-format-fit.md" | 4 | mapped |
| 11 | "A fourth approved proposal (a slim fix-round entry skill) is filed as #13439 and is OUT of scope" | — | descoped — justification: operator-stated out of scope |
| 12 | "Do NOT run inngest-host-replace, and do NOT run any op=resume" | Overview constraint | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| 1a reference file | "move detail into a step-gated references/ file" | asked |
| 1b step-3 condensation | "Mind compound/SKILL.md's own body budget" | asked |
| 1c new suite and registration | "Add a test pinning that the route step names lint-skill-body-budget.py" | asked |
| 2a, 2b contract text | "the `## Exit contract` rc 1 row: add the signal-killed (137/143)-under-contention-with-no-red case" | asked |
| 2c F4n rows | "Add a pin test for the new row text (find where the affected-gate contract's rows are already pinned)" | asked |
| 3a, 3b | "change the remedy to ... Add one content-anchored assertion" | asked |
| 4 learning via staged copy | "with the exact content of ... learning-format-fit.md" | asked |
| Staged learning copy in specs/ | — | inferred — justification: the scratchpad source can be cleared before work runs; the copy is `git mv`d into place, so no duplicate remains |

### Split Assessment

- Subsystems touched: 3. The roots are `plugins/soleur/skills/compound`, `plugins/soleur/skills/ship` plus `plugins/soleur/scripts`/`test`, and `knowledge-base/project/learnings`.
- Planned files: 11 (including the shard manifest and affected-paths registry) | Estimated changed lines: about 150
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (the operator asked for ONE PR)

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

- [x] `wc -c < plugins/soleur/skills/compound/SKILL.md` prints at most 56950, which is at least 50 bytes under the compound ceiling in `skill-body-budget.json` read from the merge base. The projection is 56944. Ship re-measures on the head it readies.
- [x] `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base HEAD origin/main)"` prints OK.
- [x] The commit that touches compound/SKILL.md carries the 1b clause inventory in its body, including the dropped example.
- [x] `bun test plugins/soleur/test/components.test.ts` passes. This covers the backtick-reference rule and reference reachability. (CI receipt, operator directive)
- [x] `bash plugins/soleur/skills/compound/test/route-budget-fit.test.sh` passes, and Guard 1 rows 2 and 3 each turn it RED.
- [x] The new suite has a row in `scripts/suite-shard-legs.tsv` and an `AFFECTED_*_PATHS` declaration, and `bash scripts/lint-orphan-test-suites.sh` does not report it.
- [x] `bash plugins/soleur/scripts/affected-tests.test.sh` passes with F4n1/F4n2, and Guard 2 row 1 turns it RED. (F4n/F4n2 block 28/28 in an extracted harness; the whole suite is a CI receipt; the row is named F4n after review)
- [x] `git diff --quiet "$(git merge-base HEAD origin/main)" -- plugins/soleur/skills/ship/scripts/battery-owed.sh plugins/soleur/test/ship-battery-owed.test.sh` exits 0, and `bash plugins/soleur/test/ship-battery-owed.test.sh` passes. (diff quiet verified locally; the suite is a CI receipt)
- [x] `bash plugins/soleur/test/technical-ruling-gate.test.sh` passes with the mutation control green, and Guard 3 rows 1 and 2 each turn the new assertion RED.
- [x] `grep -c 'write a literal pipe as \\\\|)' plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh` prints `0`, meaning the old remedy is gone.
- [x] `sha256sum knowledge-base/project/learnings/2026-12-03-the-edits-i-made-to-pass-the-lints-changed-what-the-text-said.md` matches `f3284278cbe8c57b21fdf58a0e21d0eef244e8e9e494f1c4524bbf02301566aa` over its first 5402 bytes (the approved text, unchanged; review appended a dated addendum after it, #13441), and the staged spec copy no longer exists.
- [x] `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` passes.
- [x] `bash scripts/markdown-lint.sh` is clean on every touched `.md`.

## Test Scenarios

- Given the new step 3, when `route-budget-fit.test.sh` runs, then all clause pins pass (unit).
- Given step 3 with the budget-lint phrase removed, when the suite runs, then it is RED even though the reference file still names the lint (unit, Guard 1 row 1).
- Given the contract section without the "stays owed" sentence, when `affected-tests.test.sh` runs, then F4n2 is RED (unit).
- Given `arity.md`, when the gate runs, then every bad-class FAIL line carries the prose-vs-command clause (integration: the real gate on a fixture).
- Given the old printf restored, when `technical-ruling-gate.test.sh` runs, then the arity assertion is RED and the mutation control stays green (unit).
- Regression: `ship-battery-owed.test.sh` T18e to T18i stay green with `battery-owed.sh` untouched (integration).

## Plan Review Revisions (2026-12-03, headless)

The panel was DHH, Kieran, code-simplicity and the CTO (devex lens). The fixes below are Mechanical and were auto-applied. Taste rows went to `decision-challenges.md`.

- **Kieran P1:** the step-3 text used `` `scripts/lint-skill-body-budget.py` ``, which `components.test.ts` rejects as a backtick file reference. The `scripts/` prefix is gone, and the file was re-measured at 56944.
- **Kieran P2:** the awk range included step 4's line and ran to EOF when the end anchor was renamed. The plan now uses an exclusive end anchor plus an end-anchor count check.
- **Kieran P2:** the suite's `AFFECTED_*_PATHS` registration was missing. The contract path is now added to the affected-tests array, and the compound suite gets its own array.
- **Kieran P3:** markdownlint now runs through `scripts/markdown-lint.sh`. The `pr_exp` and `print_results` floors are raised. The F4n1 row anchor is scoped to the Exit contract section. The learning move works even when the staged copy is untracked.
- **CTO 1 and simplicity 4:** the 3b clause match is now fixed-string (`grep -F`) behind the ERE line filter, so the assertion carries no pipe escape. A replay of the original ERE did not match the mutant, but the fixed-string form removes the hazard.
- **CTO 2:** the owed-suite debt now has a defined payment path ("ship does not mark the PR ready" until it is paid). That clause is pinned.
- **CTO 3, DHH 5, simplicity 6:** the record phrase is now generic (`<workflow>`), and this repo's operator-approved verbatim instance sits in a parenthetical. Both forms are pinned.
- **CTO 4:** the contention evidence is now printed evidence (the banner, or the OOM killer in a run or kernel log), not "memory pressure".
- **CTO 5:** the step-3 pointer is now an imperative ("After the append, run …"). The reference file spells out the base ref, and every `grep -c` carries `|| true`.
- **DHH 1, 2, 4 and simplicity 2, 3:**
  - mutation drills are cut to the rows marked **(run)**;
  - F4n2 is one needle loop with no fence stripping;
  - reference-file pins are cut to one clause;
  - the false `PASS >= 7` harness row is removed;
  - the redundant §2d caller grep is removed.
- **Not applied:** folding the compound pins into `phase-16.test.sh` (DHH 3, simplicity 1 optional). That contradicts the CTO F2 ruling, which gives the route-step pins a separate subject.

## Domain Review

**Domains relevant:** none

No cross-domain implications were found. This is an internal tooling change to plugin skill prose, a gate's message text and test pins. There is no UI surface (no file matches the UI-surface terms), no regulated data, no new infrastructure, no new persistent store or connection, no new autonomous task, and no architectural decision.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, holds only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- compound/SKILL.md has 40 bytes free on main. If a sibling PR grows compound before this merges, re-measure at ship. The 50-byte floor applies to the head ship readies, not to this plan's projection.
- Do not paraphrase the approved texts: the 3a printf, the 2b record phrase and the 1a fit clauses are pinned verbatim.
- Keep every pipe out of `decision-challenges.md` rows (the gate counts cells). The reference file and the contract section are prose, so a pipe inside their fenced commands is fine.
- The components reachability census is satisfied by the new test file's own mention of `route-budget-fit.md`. That is why Guard 1 pins the link inside the SKILL.md slice.
- Host contention: other worktrees are running `test-all.sh`. Run touched suites individually.

## Addendum — 2026-12-03 (#13441 review)

> **Superseded 2026-12-03 (#13441):** review changed three things this plan fixed in place. (1) The contract section's text is now the reviewed version in `affected-gate-contract.md`: SHA binding, per-suite comparison against a main run at or after the merge base using full per-suite logs, a tracking issue for a pre-existing red, no local retry only while the contention banner holds, and commands for each step. The record phrase is generic only; the "receipt = Infra Validation run …" parenthetical (line 215's verbatim instance) was dropped. (2) The pins assert whole sentence fragments, exactly once, on comment-stripped text, not words (route-budget-fit 13 rows; F4n/F4n2 28 rows, floor 527). (3) The learning keeps its approved 5402 bytes (sha256 prefix `f3284278cbe8c57b`) and gains an appended addendum, because its Solution bullet stated the per-leg rule review rejected.
