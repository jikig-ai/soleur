---
title: "chore: one shared infra trigger source for test-all's _infra_in_diff, the ship gates and the affected array"
type: chore
date: 2026-12-20
slug: chore-shared-infra-trigger-source
branch: feat-one-shot-14381-infra-trigger-source
issue: 14381
closes: 14381
priority: p3-low
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# chore: one shared infra trigger source for test-all's `_infra_in_diff` and its hand copies

## Enhancement Summary

**Deepened on:** 2026-12-20.

**Passes:**

- deepen-plan halts 4.6-4.13: all pass.
- A realism verification pass covering post-edit self-audit, verify-the-negative, citation checks and
  string-literal consistency.
- A test-design review of the Guard rows.

The plan had already been through repo research, learnings research, functional discovery, three
CTO rounds, a sharp-edges pass and a three-seat plan review. The deepen fan-out was therefore scoped
to those two passes rather than to every agent.

### Key Improvements

1. Plan-review cuts (D10-D13) removed Guard 1's census and text scans, the stale-base arms and the
   derived sentinel. battery-owed's repo probe now keys on the lib itself (D7a). The estimate fell from
   about 760 to about 600 lines.
2. Guard 2 rows now assert their cause as well as their exit code, and use a diff with no `apps/`
   substring. Before this, an exported stand-in list could satisfy them by matching.
3. Fixture lib variants now land in the seed commit on main, and rows that expect 42 assert that the
   lib is absent from the branch diff. Before this, the lib's self-entry made those rows unpassable.
4. The Guard 3 sandbox now copies `repo-write-boundary.sh`, runs under `ENV_SCRUB` and starts with an
   instrument-control row. The costly ready-path row moved into `test-all-affected.test.sh` as one
   assertion.
5. Line anchors were corrected:
   - battery-owed `:256-258`;
   - `build_repo` `:111-153`;
   - F13b `:635-637`;
   - T11 `:572-608`, plus the comments at `:493` and `:684`.

### New Considerations Discovered

- The `cat-file -e` mutant cannot be caught by a shim that fails only `ls-tree`. The shim fails both.
- `INFRA_RE` escaping uses `[.]`, because older bash handles a backslash in a quoted replacement
  differently.
- The state token `triggers-unreadable` (inside `infra_state()`) and the verdict reason
  `trigger-set-unreadable` are different strings on purpose.
- #7640 is the existing citation for apex-single-node-replace's `-target=` allow-list
  (`apex-single-node-replace.test.sh:3`). Its issue title is the Pages migration. The citation is
  inherited unchanged.

## Overview

The local infra-runner trigger set is the list of paths that make `scripts/test-all.sh` run
`apps/web-platform/infra/run-registered-suites.sh` when a diff touches them. Today it is written out
by hand in four shell files and one reference doc, and the copies have already drifted. This plan:

1. creates `scripts/lib/infra-triggers.sh`, one declarations-only list (`SOLEUR_INFRA_TRIGGER_PATHS`)
   with the trigger criterion in its header;
2. makes `test-all.sh`, `battery-refusal-wait.sh` and `battery-owed.sh` read that list, and pins
   `AFFECTED_INFRA_RUNNER_PATHS` to it by exact equality (CTO ruling D6);
3. makes each consumer fail toward running the battery when the list is missing, empty or malformed.
   In particular `battery-refusal-wait.sh` answers 12 and never 42;
4. settles the two disputed entries. `write-ssh-config.sh` is promoted to a trigger and
   `workspaces-luks-recut.yml` is dropped (CTO rulings D1, D2). `scripts/lib/bearer-curl.sh` and the
   lib's own path are added under the ruled criterion (D3);
5. replaces the per-copy literal parity rows (F-loop, F13, F13b, T11) with one parity row over every
   consumer, plus behavioural sentinel rows. Those sentinel rows close V2: each consumer's verdict
   is observed, not its spelling.

Workflow `on.push.paths` are not touched (CTO ruling, #14448). The list is the LOCAL test-selection
set, not the production trigger set.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / brief / comments) | Reality on disk (2026-12-20) | Plan response |
|---|---|---|
| `_infra_in_diff` has four paths since #12158, and the CTO noted it includes the infra-credentials loader | Verified. `scripts/test-all.sh:4293-4298` greps `apps/web-platform/infra/`, `.github/workflows/apply-web-platform-infra.yml`, `tests/scripts/lib/apply-refusals.sh` and `.github/actions/infra-credentials/action.yml`. The wait suite mirrors the same four at `ship-battery-refusal-wait.test.sh:610` | The lib starts from these four, then applies D1-D3 |
| `test-affected-paths.sh` comment: AFFECTED_INFRA_RUNNER_PATHS edges "are the same predicates `_infra_in_diff` checks" (`:423`, `:441`) | False. The array has six entries plus THIS FILE, two of which `_infra_in_diff` lacks, and nothing enforces parity | Comment rewritten. Exact-equality parity row added (Guard 1, row P4) |
| AFFECTED_INFRA_RUNNER_PATHS's extras give coverage | Inert locally. The runner runs only when `TEST_GROUP==infra \|\| _infra_in_diff==1 \|\| _FULL_GATE==1` (`test-all.sh:8080`). The affected decline in `run_suite` (`:1862-1868`) only narrows from there, so the effective local selection is the intersection | The lib makes the two sets the same, so the intersection equals the list |
| ADR-276 (`:438`): "a test asserts that every file test-all.sh sources matches the list" | Stale. That test (G2-2 in `scripts/ci-pr-selection.test.sh`) was deleted with the script in `b258336eb5` (#9729). The live analogue is `scripts/ci-oracle-lane.sh:187` (`scripts/lib/*) return 0`, pinned by `ci-oracle-lane.test.sh:894-895`) | A new `scripts/lib/infra-triggers.sh` falls in that arm, so a diff touching it runs the full battery. ADR-276's stale sentence is out of scope (noted under Sharp Edges, not fixed here) |
| F13/F13b/F13c guard the runner/script trigger parity | They read `grep -qF '<lit>'` text inside the block. They are blind to a condition that reads another variable or to a renamed block variable (V2, issue comment 2026-12-18). F13c (exactly three `_infra_in_diff` assignments) stays valid | F-loop, F13 and F13b are deleted. F13c is kept. V2 is closed by behavioural sentinel rows (Guard 3) |
| "Adding one trigger takes about seven hand edits" | After this PR: one edit to the lib plus one to AFFECTED_INFRA_RUNNER_PATHS, which the parity row enforces | Stated in the lib header |

## Research Insights

**Premise validation (Phase 0.6).**

- #14381 is OPEN, p3, `deferred-scope-out`.
- #14448 (V4) is OPEN, and this plan stays out of it.
- #6480 (infra-validate-required not required) is OPEN, so the local infra battery is still the only
  blocking gate for `apps/web-platform/infra/`.
- PR #14328 merged 2026-12-18.
- Collision pre-check: the only open PR naming #14381 is #14447, this branch's own draft. The foreign
  `test-all.sh` processes belong to unrelated worktrees (14399, wave-3b).
- ADR corpus: no ADR decides the trigger list (ADR-276's mention is the stale sentence above). No
  rejected-alternative conflict.

**Property List (Phase 0.6b).**

- P1. Adding or removing a local infra trigger takes one edit to the list, and any consumer still
  disagreeing with it goes red in CI.
- P2. No consumer can answer "no infra in this diff" because it failed to read the list. Missing,
  empty or malformed means "run the battery" (test-all.sh), 12 (the wait script) or UNDECIDABLE
  (battery-owed.sh in the Soleur repo).
- P3. Every entry in the list meets one written criterion, so the next addition can be decided from
  suite source alone.
- P4. The guard over consumer agreement observes each consumer's behaviour, so it cannot be fooled by
  a condition that reads another variable or by a renamed variable (V2).
- P5. Plugin users running `battery-owed.sh` in their own repos see no change in verdict.

**Cut List (Phase 0.6b).**

- Shared matcher function in the lib. It would serve P1, which the path array alone already serves;
  the input formats differ legitimately (D5). Cut.
- Live spread of the lib inside `test-affected-paths.sh`. It would serve P1, which the exact-parity
  row already serves at lower risk (derive-cache key `_ADC_CODEFILES`, scratch-repo fixtures; D6).
  Cut.
- A new test-only environment-variable seam in `battery-refusal-wait.sh` to point it at a fixture
  list. P4 is already served by the script's `git rev-parse --show-toplevel` resolution, because a
  fixture repo carries its own `scripts/lib/infra-triggers.sh`. The script's header also forbids env
  inputs ("Flags only"). Cut.
- Editing `infra-validation.yml` paths so CI matches the new local entries. Out of scope by the
  #14448 ruling. Recorded in #14449.
- A second "derive" patch mode in `scripts/test-all-infra-coverage-notice.test.sh`. It would serve P4,
  which the `INFRA_IN_DIFF` receipt on the existing `--print-selection --paths=` mode already serves.
  The receipt reads the real code path instead of a patched copy (D9, raised by the scoped advisor
  consult). Cut.
- A shared exact-or-prefix matcher (raised again by the advisor consult). Re-ruled as D8: keep D5.
  Cut.
- Plan-review cuts (D10-D13): Guard 1's co-occurrence census and its allowlist, and the P1-P3
  "zero entries in any spelling" text scans (behaviour rows already prove the scripts read the list);
  the stale-base probe arms in both scripts (no exit-code change, and the probe misfires); the second
  origin/main probe for the runner (D7a keys on the lib instead); the list-derived `INFRA_SENTINEL`
  (the hard-coded sentinel already fails toward OWED). Cut.

**Value-proposition (Phase 0.6c).** This is not a cost/performance plan, so the gate does not fire.
Side cost to measure: the Guard 3 receipt rows in `scripts/lib/infra-triggers.test.sh`. Each row runs
one `--print-selection` pre-pass in a sandbox, and nothing executes. Record that suite's wall time in
the PR. The notice suite (committed 466423 ms, from
`grep test-all-infra-coverage-notice scripts/suite-durations.tsv`) gains no arm. Only its lib copy
changes.

**Relevant files (verified on disk).**

- `scripts/test-all.sh`:
  - `:1097-1105` sources `_REL_LIB` fail-closed.
  - `:1116-1120` sources `_AFF_LIB` degrade-open.
  - `:4284-4303` holds the `_infra_in_diff` block and the `_diff_detect_ok` fail-safe.
  - `:8061-8104` gates the infra runner.
  - `set -euo pipefail` at `:2`.
- `plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh`:
  - `:58-70` header INFRA prose ("the same four triggers").
  - `:274-305` `infra_state()` with the `for lit in` copy at `:295`.
  - `:307-322` the chokepoint `case`.
- `plugins/soleur/skills/ship/scripts/battery-owed.sh`:
  - `:121` `_tp` (repo top).
  - `:242-248` prose ("four since #12158").
  - `:276-281` `INFRA_RE`.
  - `:306` token-arm sentinel grep.
  - `:475-481` condition-3 sentinel grep.
  - The sentinel literal is `apps/web-platform/infra/__sentinel__` at both sites.
- `scripts/lib/test-affected-paths.sh`:
  - `:421-424` CONSUMED_EDGES row.
  - `:441-446` false comment.
  - `:497-509` the array.
  - `:68-72` THIS-FILE rule, enforced by `scripts/lint-orphan-test-suites.sh:1468-1478` over the
    expanded elements.
- `plugins/soleur/skills/ship/references/battery-refusal-wait.md:49`: prose enumeration ("the other
  three infra triggers").
- Tests that anchor on the block's text:
  - `scripts/test-all-infra-coverage-notice.test.sh:85-86` expects `_infra_in_diff=0` exactly once.
  - `:115-118` uses the marker `then\n  _infra_in_diff=1\nfi` and walks back to the owning `if` keyword,
    whose condition must end in `;`.
  - `:129` expects `_diff_detect_ok=0` exactly once.
  - Its `build_sandbox` (`:57-69`) copies `test-relevance-paths.sh` and `repo-write-boundary.sh` into
    the sandbox `lib/`.
- Parity rows being replaced:
  - `plugins/soleur/test/ship-battery-refusal-wait.test.sh:610-613` (F literal loop), `:626-628`
    (F13), `:635-637` (F13b). `:638` (F13c) is kept.
  - `plugins/soleur/test/ship-battery-owed.test.sh:572-608` (T11, header through its last assert). The
    `T11` mentions in other tests' comments at `:493` and `:684` are reworded in the same edit.
- Sandboxes that relocate `test-all.sh` with an explicit lib list. Each must also copy the new lib,
  or it measures the fail-safe:
  - `scripts/test-all-infra-coverage-notice.test.sh`
  - `scripts/test-all-affected.test.sh` (`build_sandbox` `:133-146`)
  - `scripts/test-all-capacity-signal.test.sh`
  - `scripts/test-all-killed-classification.test.sh`
  - `scripts/test-all-weight-drift.test.sh`
  - `scripts/ci-oracle-lane.test.sh`
  - `scripts/lint-orphan-test-suites.test.sh`
  - `scripts/lib/repo-write-boundary.test.sh`
  - `plugins/soleur/test/fanout-suite-scope.test.sh`
  - `scripts/test-all-pr-battery-gate.test.sh` (`cp -R` of the whole lib dir) and
    `scripts/test-all-group-affected.test.sh` (`scripts/lib/*.sh` glob) already pick it up.
  - Census command for the work phase:
    `git grep -nE 'cp[^#]*(test-relevance-paths\.sh|test-all\.sh|\$RUNNER|\$TARGET)' -- '*.test.sh'`.
- Precedent for a plugin script reading a repo-root lib: `plugins/soleur/skills/cve-exposure/scripts/host-state.sh:236-283`
  (`TOP=$(git rev-parse --show-toplevel)`, then `. "$TOP/scripts/lib/betterstack-read-classify.sh"`).
- New suite registration: `scripts/lib/*.test.sh` is in `SUITE_GLOBS` (`test-all.sh:108`), so
  `scripts/lib/infra-triggers.test.sh` registers by presence. A missing `suite-shard-legs.tsv` row
  hashes to a leg, and a missing duration row reports `unmeasured`; neither fails. Registration is
  not classification, though. Once the suite is tracked, run `bash scripts/lint-orphan-test-suites.sh`
  and `bash scripts/test-all.sh --affected --print-affected-set`, and record the `AFFECTED_CLASS`
  receipt for `scripts/lib/infra-triggers`. Add a declared `AFFECTED_SCRIPTS_LIB_INFRA_TRIGGERS_TEST_SH_PATHS`
  edge in `scripts/lib/test-affected-paths.sh` in either of two cases: the receipt is `unclassified`,
  or a diff touching only `plugins/soleur/skills/ship/scripts/battery-owed.sh` does not select the
  suite. The edge lists the five consumers, the lib and THIS FILE.
- D1/D3 evidence:
  - `apps/web-platform/infra/web-hosts-generic.test.sh:28,313` executes
    `write-ssh-config.sh --print-web-targets`. So do `git-data-cutover-access.test.sh:1508,4173-4208`,
    `git-data-wipe-access.test.sh` and `scripts/jump-dial-probe.test.sh`.
  - `apps/web-platform/infra/git-data-wipe.sh:107` sources `scripts/lib/bearer-curl.sh`, and
    `git-data-wipe.test.sh:32` drives that helper.
  - `workspaces-luks-recut.yml` is named by no file under `apps/web-platform/infra/`.
    `infra-validation.yml:370-372` lists it for CI.

**Institutional learnings applied.**

- `2026-12-03-i-copied-the-runners-hit-step-and-called-it-parity.md`: compare behaviour, not text;
  every matcher arm gets a negative row. This gives the anti-re-inline rows in Guard 3 and Guard 4.
- `2026-05-22-ci-parity-test-docs-arrays-are-themselves-a-drift-surface.md` and
  `2026-07-05-extracted-specialized-shared-script-...md`: the consumer list in the parity row is
  itself a drift surface. Guard 1 pins a hard-coded five-consumer manifest, asserts an exact count of
  checks run, and leaves "does each script read the list" to behaviour rows (D10).
- `2026-07-15-a-guard-that-never-ran-...md` and `2026-03-03-set-euo-pipefail-upgrade-pitfalls.md`:
  a zero-iteration loop must never read as "no match". Every consumer checks the list is non-empty
  before matching.
- `2026-09-23-a-packed-string-searched-by-glob-...md` and `2026-09-19-cleanup-on-failure-...md`:
  bash 3.2 on macOS rules out `declare -A`. `"${arr[@]}"` on an empty array aborts under `set -u`, so
  use index loops or the `${arr[@]+...}` form.
- `2026-12-18-reverting-every-fixed-site-at-once-proves-only-one-of-them.md`: in the RED step,
  revert each consumer's wiring alone and name the row that reddens.
- `2026-12-17-a-withhold-by-stem-loader-needs-every-spelling-and-every-carrier.md` (#14328 ARCH-F1):
  the drift incident behind this issue. `INFRA_RE` lacked the loader.
- `2026-10-25-third-copy-of-a-security-guard-needs-a-parity-row.md`: one parity row covering every
  copy, the `.md` included.
- `plan-sharp-edges.md:226` (#7761/PR #8690): name the consumer that reads a selection list.
  Here `_infra_in_diff` is that consumer for the infra runner, and the list now feeds it directly.

**External research.** Skipped. This is repo-internal bash plumbing with strong local precedent and
no external API.

**CLAUDE.md / AGENTS conventions.** `cq-write-failing-tests-before` (RED first);
`hr-type-widening-cross-consumer-grep` and `hr-write-boundary-sentinel-sweep-all-write-sites` (the
sandbox sweep census); `wg-when-deferring-a-capability-create-a` (#14449);
`hr-technical-fork-is-not-an-operator-question` (all forks went to the CTO).

## Stack Skills

- `soleur:typescript-node`: matched repo-wide by `tsconfig.json`. No TypeScript file is edited here,
  so it governs nothing in this diff.
- `soleur:nextjs-react`: matched (`detect-nextjs-react.sh`: `stack=nextjs`, `app_dirs=apps/web-platform`).
  No web-platform file is edited.

## Proposed Solution

### The lib: `scripts/lib/infra-triggers.sh` (new)

Declarations only, in the same contract as `test-relevance-paths.sh`: no `set -e`, no `exit`, no
side effects. It holds one array, in this order:

```bash
SOLEUR_INFRA_TRIGGER_PATHS=(
  "apps/web-platform/infra/"                                   # (a) the runner's glob root
  ".github/workflows/apply-web-platform-infra.yml"             # (b) apex-single-node-replace reads its -target= allow-list (#7640)
  "tests/scripts/lib/apply-refusals.sh"                        # (b) pr-plan-inert-tfvars.test.sh reads it (#13826)
  ".github/actions/infra-credentials/action.yml"               # (b) the flip-read relay suite checks the REAL loader (#12158)
  ".github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh"   # (b) web-hosts-generic and three more execute it (D1)
  "scripts/lib/bearer-curl.sh"                                 # (b) git-data-wipe.sh:107 sources it; git-data-wipe.test.sh drives it (D3)
  "scripts/lib/infra-triggers.sh"                              # (c) this file: an edit changes what the only blocking gate selects
)
```

The header carries:

- the CTO criterion verbatim (D3);
- the entry grammar: a trailing `/` is a directory prefix, anything else is one exact file, and every
  entry matches `^[A-Za-z0-9._/-]+$`;
- the consumer list;
- the rule "adding a trigger = this file + `AFFECTED_INFRA_RUNNER_PATHS`; `scripts/lib/infra-triggers.test.sh` reds on any other disagreement";
- a pointer to #14449 for the by-name census;
- the criterion's practical trigger: an infra suite that starts reading a file outside
  `apps/web-platform/infra/` by name must add it here;
- the statement that `.` is the only metacharacter the charset admits, which battery-owed's ERE
  builder relies on.

No hand-written count appears anywhere.

### `scripts/test-all.sh`

1. **Load.** Beside `_REL_LIB` and before `_AFF_LIB`, set
   `_INFRA_TRIG_LIB="$(dirname "${BASH_SOURCE[0]}")/lib/infra-triggers.sh"` and `_INFRA_TRIG_OK=0`.
   Run `unset SOLEUR_INFRA_TRIGGER_PATHS` first, so an exported variable cannot stand in for an empty
   lib. Source the lib inside an `if` condition, so `set -e` cannot abort on a failed source. Set
   `_INFRA_TRIG_OK=1` only when:
   - the file is readable,
   - the source returned 0,
   - `declare -p SOLEUR_INFRA_TRIGGER_PATHS` output starts with `declare -a`, and
   - the array has at least one entry, and
   - every entry matches the charset `^[A-Za-z0-9._/-]+$` (the same definition of "unreadable" as the
     wait script and battery-owed).

   Otherwise print exactly this line on stderr, with `<cause>` one of `source failed`, `not an array`,
   `empty` or `entry '<x>' out of charset`:

   `ERROR: scripts/lib/infra-triggers.sh unreadable (<cause>); selecting the infra runner fail-safe and continuing. Fix the file, or restore it: git checkout origin/main -- scripts/lib/infra-triggers.sh`

   This is D4: degrade toward selecting, never refuse. "and continuing" matters: every other `ERROR:`
   line in test-all.sh (`:328`, `:388`, `:501`) comes before an exit. "Fix the file" comes first so a
   deliberate edit to the lib is not thrown away.
2. **Predicate.** Define `_infra_trigger_hit()` just above the block.
   - It returns 0 when `_INFRA_TRIG_OK != 1`. That is the fail-safe: select.
   - Otherwise it loops by index, running `grep -qF -- "$entry" <<<"$_diff_names"`.
   - rc 0 returns 0. rc 2 also returns 0 (fail-safe). Return 1 only when every entry answered rc 1.
   - The function body must not contain the strings `_infra_in_diff=0` or `_infra_in_diff=1`.
3. **Block.** Keep the shape the notice suite anchors on:

   ```bash
   _infra_in_diff=0
   # <comment: why the list lives in lib/infra-triggers.sh; no count>
   if _infra_trigger_hit; then
     _infra_in_diff=1
   fi
   ```

   The notice suite's step 1b wraps the condition into
   `if [[ -z "${_SANDBOX_FORCED_DIFF:-}" ]] && { _infra_trigger_hit; }; then`. It still parses, and
   F13c still counts three assignments.
4. Rewrite the "Four paths, not one" comment as a pointer to the lib header, which owns each entry's
   reason.
5. **Receipt line (D9).** Add `printf 'INFRA_IN_DIFF\t%s\n' "$_infra_in_diff"` as the FIRST statement
   inside the `if (( _AFFECTED == 1 && _ENUMERATE == 0 )) && [[ "$TEST_GROUP" == "all" ]]; then` report
   block (~`:4715`), guarded by `(( _PRINT_SELECTION == 1 ))`.
   - It sits before the `_aff_ready` branch, so the ready path, the fallback path and the no-fallback
     path all print it before `AFFECTED_SUMMARY`, and then reach the `exit 0` at `:4738`.
   - A normal affected run prints nothing new.
   - The prefix does not start with `AFFECTED_`, so `affected-prepass-bench.sh`'s
     `startswith("AFFECTED_…")` parser ignores it.
   - Document the line in `plugins/soleur/skills/ship/references/affected-gate-contract.md`.
   - Before merge, check `scripts/test-all-affected.test.sh` and `scripts/test-affected-derive.test.sh`
     for whole-stream equality or `wc -l` over `--print-selection` output, and fix any you find.
   - The receipt reads the real `_infra_in_diff` after both the trigger block and the
     `_diff_detect_ok` fail-safe. It is how Guard 3 observes test-all.sh. It also lets an operator ask
     "would this path select the infra runner?" without running anything.

### `plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh`

1. **Load the list in `infra_state()`.**
   - After the repo-top read, run
     `env -u SOLEUR_INFRA_TRIGGER_PATHS bash -c 'source "$1" || exit 3; [[ "$(declare -p SOLEUR_INFRA_TRIGGER_PATHS 2>/dev/null)" == "declare -a"* ]] || exit 4; (( ${#SOLEUR_INFRA_TRIGGER_PATHS[@]} > 0 )) || exit 5; printf "%s\n" "${SOLEUR_INFRA_TRIGGER_PATHS[@]}"' _ "$top/scripts/lib/infra-triggers.sh"`.
     - It runs in a subshell, so the lib cannot write the script's variables (D4).
     - `env -u` and the `declare -a` check mean a caller's exported string variable cannot stand in
       for an empty lib.
   - A non-zero exit means the list is unreadable. So does any line that is empty or fails the charset.
   - On unreadable, echo `triggers-unreadable`.
   - Detail: on `triggers-unreadable`, print one stderr line naming the cause: `source failed`
     (exit 3), `not an array` (exit 4), `empty` (exit 5) or `entry '<x>' out of charset`.
   - Then loop over the lines with the same `grep -qF` and rc handling as today.
2. **Chokepoint.** Add exactly one arm,
   `1:1:1:0:triggers-unreadable) verdict QUEUE_IN_LOCK "$RC_QUEUE" trigger-set-unreadable ;;`. There
   is no stale-base arm or probe (D11).

   The `*)` arm still answers 11. Six conjuncts still gate 42.
3. **Header.**
   - Exit contract: 12 now also covers an unreadable trigger set.
   - INFRA paragraph: point at the lib instead of "the same four triggers".
   - Drop "The suite pins both trigger literals against the live runner".
4. **`ship/SKILL.md` stays unchanged, by decision.** Its pointer lists the causes of exit 12 (pinned
   by F11), and the action for 12 is the same whatever the cause. The full cause list lives in
   `battery-refusal-wait.md`, which this plan updates. No SKILL.md bytes are added.

### `plugins/soleur/skills/ship/scripts/battery-owed.sh`

1. **Is this the Soleur repo? (D7a)** Set `_infra_lib=scripts/lib/infra-triggers.sh`. Run the probe
   only after the existing guard that `refs/remotes/origin/main` resolves (`:256-258`, already
   UNDECIDABLE). The repo is the Soleur repo when `[[ -f "$_tp/$_infra_lib" ]]` holds, or when
   `git -C "$_tp" ls-tree --name-only refs/remotes/origin/main -- "$_infra_lib"` prints the path.
   - A non-zero `ls-tree` exit is UNDECIDABLE. Do not use `cat-file -e`: it exits 128 both on
     "absent" and on a read error, so a failed read would reach the empty arm.
   - A branch that deletes the lib, or a branch cut before the lib existed and run with a newer
     plugin, sees the lib on origin/main, fails the list read below and answers UNDECIDABLE (OWED).
   - The probe keys on the very file the script reads. A customer repo that happens to hold a valid
     file at that path can only over-select.
2. **No lib anywhere.** Set `INFRA_RE=""`. This is a customer repo: no infra surface, so both infra
   checks are skipped.
3. **Lib on either side.** Load the list through the same `env -u … bash -c` subshell form as the
   wait script. If it is missing at HEAD, empty, non-zero or out of charset, call
   `undecidable "the infra trigger set (scripts/lib/infra-triggers.sh) is unreadable (<cause>); if this branch predates the lib, do not copy it in"` (D11).
   Then build `INFRA_RE` from the list:
   - escape every `.` as `[.]` (`${e//./[.]}`, no backslash);
   - leave a `/`-terminated entry open;
   - close any other entry with `$`;
   - join with `|` and wrap the result in `^( … )`.

   The sentinel at `:306` and `:478` stays the hard-coded `apps/web-platform/infra/__sentinel__`
   (D13). If a branch's list drops that entry, the sentinel count fails `(( _n >= 1 ))` and the script
   calls `undecidable` (`:307`, `:479`), so it fails toward OWED.
4. **Consumption sites.** Both sites run the sentinel grep only when `INFRA_RE` is non-empty. An empty
   `INFRA_RE` skips the block, and that skip appears in no verdict line as an infra claim.
5. **Comments.** Rewrite the `:242-248` and `:276-280` comments as pointers to the lib. Keep the
   "deliberately NARROWER than infra-validation.yml" rationale (#12332).

### `scripts/lib/test-affected-paths.sh`

AFFECTED_INFRA_RUNNER_PATHS becomes exactly the lib's seven entries, in the lib's order, plus
`"scripts/lib/test-affected-paths.sh"  # THIS FILE`. That drops `workspaces-luks-recut.yml` (D2) and
adds `bearer-curl.sh` and `infra-triggers.sh`. Rewrite `:423` and `:441-446` to say the array is a
pinned copy of the lib (D6), enforced by `scripts/lib/infra-triggers.test.sh`. Put a one-line comment
directly above `AFFECTED_INFRA_RUNNER_PATHS=(`: `# pinned copy of scripts/lib/infra-triggers.sh plus THIS FILE; edit both; infra-triggers.test.sh P4 enforces`.
The `:441-446` comment sits about 50 lines above the array, where an editor of the array never sees it. Every member stays a
plain quoted literal, so `ci-oracle-lane.sh:229` `ELEM_RE` still parses it.

### `plugins/soleur/skills/ship/references/battery-refusal-wait.md`

Line 49 drops the enumeration and the count. It names the shared trigger set
(`scripts/lib/infra-triggers.sh`; the `apps/web-platform/infra/` tree is one entry) and adds the
unreadable-list case to the list of things that never get 42. Its cause line for that case adds the
static hint (D11): "on a branch cut before scripts/lib/infra-triggers.sh existed (the plugin is newer
than the branch): the exit-12 action is unchanged, the queued --full run covers it; never copy the
lib into this branch."

### Tests (written RED first; see Guard Contract)

- **New `scripts/lib/infra-triggers.test.sh`.** It holds:
  - Guard 1, the one parity row over every consumer, plus the lib's own shape rows.
  - Guard 3's test-all.sh rows. These run `TEST_GROUP=all bash <sandbox>/test-all.sh --print-selection --paths=<p>`
    from `REPO_ROOT`, in a small sandbox that copies `test-all.sh`, `lib/test-relevance-paths.sh`,
    `lib/repo-write-boundary.sh` (test-all.sh exits 2 without it, `:1068-1076`) and a FIXTURE
    `lib/infra-triggers.sh`. Each row reads the `INFRA_IN_DIFF` receipt.
  - Every sandbox runs under the `ENV_SCRUB` list of `scripts/test-all-affected.test.sh:118`, so
    `SCRIPTS_SHARD` (exported by the CI test-scripts job), `CI`, `SOLEUR_TEST_FORCE_ALL` and
    `SOLEUR_SUBAGENT` cannot leak in.
  - An instrument-control row runs first: the real lib, `--paths=docs/zz-not-infra.md`, rc 0, and
    `grep -cxF $'INFRA_IN_DIFF\t0'` prints `1`. Every row expecting `0` asserts the `\t0` line is
    present exactly once, never that `\t1` is absent.
  - The sandbox deliberately omits `lib/test-affected-paths.sh`. That takes the `index-missing`
    fallback, which still prints the receipt and exits at `:4738`, and skips the enumerate child and
    the classification walk over every registration. The ready-path receipt is instead ONE added
    assertion (the `INFRA_IN_DIFF` line present exactly once, before `AFFECTED_SUMMARY`) on an existing
    ready-path `--print-selection` arm of `scripts/test-all-affected.test.sh`, which already pays
    that cost through its python keep-list patch (`:155+`).
  - `--paths=` rejects an element ending in `/` (`:382`, exit 2). A prefix entry is fed as a child
    path, for example `apps/web-platform/infra/x.tf`.
  - The below-floor and zero-selected refusals (`:4505`, `:4609`) exit 4 before the receipt. A row
    that reaches them is a harness defect, so each row asserts rc 0 before reading the receipt.
- **`plugins/soleur/test/ship-battery-refusal-wait.test.sh`.**
  - Delete the F literal loop, F13 and F13b. Keep F13c.
  - Delete mutants M8a (`:769`), M29 (`:808`) and M30 (`:809`). They edit the in-script trigger
    literals in a copy of the wait script; once the list leaves the script, `mutate` reports
    `did-not-land` (`:651-653`). Re-create each as an edit to the fixture repo's
    `scripts/lib/infra-triggers.sh` (drop an entry, empty the array, add an out-of-charset entry).
  - Add the Guard 2 and Guard 3 wait-script rows, using fixture repos that carry their own
    `scripts/lib/infra-triggers.sh`.
  - EVERY fixture gets the real lib, copied in `build_repo` (`:111-153`) and committed in the seed
    commit on main. Not on the feature branch: there, the lib's self-entry would match the branch diff
    and every row that expects 42 (`IW_SUBSTR_OUT`, `scn_ciyml`) would answer 12.
  - `build_repo` takes the lib CONTENTS as a parameter, so the sentinel, reduced and reordered
    variants also land in the seed commit on main. Every row that expects 42 (or, in battery-owed,
    not-infra) first asserts
    `git -C "$fx" diff --name-only origin/main...HEAD | grep -cxF scripts/lib/infra-triggers.sh`
    prints `0`. The only rows that change the lib on the branch are Guard 4 rows 4/4b and the Guard 2
    missing-at-HEAD rows.
- **`plugins/soleur/test/ship-battery-owed.test.sh`.**
  - Delete T11 (`:572-608`) and reword the `T11` mentions at `:493` and `:684`.
  - Add the Guard 4 rows. Existing fixtures that reach an infra check get a copy of the real lib in
    their seed commit on main.
  - Add the customer-shaped row: `scripts/test-all.sh` present, no lib, verdict unchanged.
- **`scripts/test-all-infra-coverage-notice.test.sh`.** `build_sandbox` copies
  `scripts/lib/infra-triggers.sh`. That is the only change: its text anchors and patch modes stay as
  they are (D9). No derive mode is added.
- **Sandbox sweep.** Every builder in the census above copies the lib, so no existing arm measures
  the fail-safe by accident. Re-run each touched suite.

## Files to Create

- `scripts/lib/infra-triggers.sh`
- `scripts/lib/infra-triggers.test.sh`

## Files to Edit

- `scripts/test-all.sh`
- `scripts/lib/test-affected-paths.sh`
- `plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh`
- `plugins/soleur/skills/ship/scripts/battery-owed.sh`
- `plugins/soleur/skills/ship/references/battery-refusal-wait.md`
- `plugins/soleur/skills/ship/references/affected-gate-contract.md` (document the `INFRA_IN_DIFF`
  receipt line, D9)
- `plugins/soleur/test/ship-battery-refusal-wait.test.sh`
- `plugins/soleur/test/ship-battery-owed.test.sh`
- `scripts/test-all-infra-coverage-notice.test.sh`
- Sandbox sweep. Add one `cp` of the lib beside the existing `test-relevance-paths.sh` copy in:
  - `scripts/test-all-affected.test.sh`
  - `scripts/test-all-capacity-signal.test.sh`
  - `scripts/test-all-killed-classification.test.sh`
  - `scripts/test-all-weight-drift.test.sh`
  - `scripts/ci-oracle-lane.test.sh`
  - `scripts/lint-orphan-test-suites.test.sh`
  - `scripts/lib/repo-write-boundary.test.sh`
  - `plugins/soleur/test/fanout-suite-scope.test.sh`
  - `scripts/test-all-runtime-ceiling.test.sh` (`:77-87`)
  - `scripts/test-all-parallel-contention.test.sh` (`:136-140`)
  - `scripts/test-all-orphan-log-retention.test.sh` (`:270-276`)
  - `scripts/test-all-parallel-scheduler.test.sh` (`:248-255`, `:1181`)
  - `scripts/test-all-parallel-benchmark.test.sh` (`:70-74`)

  A missed sandbox has `_infra_in_diff=1`, and under the `index-missing` or full path it can then
  execute the real infra runner relative to the current directory. The work-phase census command is authoritative. Drop a file it shows does not relocate
  `test-all.sh`, and add any it finds that this list misses.

## Open Code-Review Overlap

1 open code-review issue touches these files: #7942 (two `*.mutation.sh` batteries run in no gate;
names `scripts/test-all.sh`). **Acknowledge.** It is a different concern: registration of two plugin
mutation batteries, not the infra trigger block. It stays open.

## Technical Considerations

- **Fail direction, per consumer.**
  - test-all.sh: missing or empty list means select the runner, with an ERROR line.
  - Wait script: 12.
  - battery-owed: UNDECIDABLE (OWED) in the Soleur repo, and an empty set in a repo with no
    `scripts/lib/infra-triggers.sh` at HEAD or on origin/main (D7a).

  No path turns "could not read the list" into "no infra". This is P2.
- **bash 3.2 (macOS founder hosts, plugin users).**
  - No `declare -A`.
  - Empty-array expansion goes through index loops or `${arr[@]+"${arr[@]}"}`.
  - `${#arr[@]}` is read only after `declare -p` proves the array is set.
  - battery-owed.sh's ERE builder uses parameter expansion `${e//./[.]}`, not `sed -E`. It uses no
    backslash: older bash handles a backslash in a quoted pattern replacement differently, and a
    `\\.` result would make every exact-file entry miss, a fail-open on macOS that Linux CI cannot
    see. The builder relies on `.` being the only metacharacter the charset admits; the lib header
    states this beside the grammar.
- **A grep rc 2 now counts as a hit.** Today's `||` chain in test-all.sh treats it as no hit.
  `_infra_trigger_hit` returns 0 (select) on rc 2. This is a deliberate change toward running more,
  not drift.
- **The wait script has no customer-repo guard, by design.** A customer repo whose own
  `scripts/test-all.sh` prints `CAPACITY_OK` would get 12 instead of 42. In practice `poll_capacity`
  reads unreadable first and answers 11. P5 names battery-owed only.
- **The notice suite's anchors.** `_infra_in_diff=0` must occur exactly once in test-all.sh, and the
  `then\n  _infra_in_diff=1\nfi` marker must be owned by an `if` whose condition ends in `;`. The new
  block keeps both. `_infra_trigger_hit` must not contain either string.
- **Architecture decision gate (Phase 2.10): not triggered.** No ownership, substrate, trust or
  dispatch boundary moves, and no ADR is contradicted. An engineer reading only the ADRs and the C4
  model is not misled: neither documents the trigger list, and ADR-276's stale "sourced-file test"
  sentence predates this change. C4 check: the three `.c4` files model the deployed system (web
  platform, Supabase, vendors, CI). No local test-runner or ship-gate element is modelled, so there is
  no actor, external system, container or access relationship to add or change.
- **IaC routing, GDPR, encryption-posture and task-design gates: not triggered.** Nothing is
  provisioned, no regulated data is touched, no store or connection is added, and no autonomous task
  surface is created.

## User-Brand Impact

- **If this lands broken, the user experiences:** for a Soleur operator, `/ship` Phase 4 either skips
  the local infra battery on an infra-touching diff (`battery-refusal-wait.sh` 42 or `battery-owed.sh`
  SKIPPABLE when it should not), or always runs it. For a plugin user, `battery-owed.sh` could start
  answering UNDECIDABLE on every ship in their own repo. That costs local battery time; it does not
  break their workflow.
- **If this leaks, the user's data / workflow / money is exposed via:** nothing. The change reads and
  matches repo paths. It handles no credential, user data or network call.
- **Brand-survival threshold:** `none`.
- **Threshold decision (challengeable):** the change touches local test selection and the ship gate
  only, it fails toward running more, and CI plus review still bound every merge. A defect costs
  operator time, not a user-facing incident. The P5 customer-shaped row and the fail-closed rows are
  the mitigations.
- `threshold: none, reason: the diff touches local test-selection and ship-gate scripts only; no path matches preflight's sensitive-path regex and no user data, credential or deployed surface is involved.`

## Observability

```yaml
liveness_signal:
  what: "the trigger list itself, printed by sourcing scripts/lib/infra-triggers.sh; each consumer prints a verdict line naming the outcome (test-all ERROR line, BATTERY_REFUSAL_WAIT verdict=QUEUE_IN_LOCK reason=trigger-set-unreadable, battery-owed UNDECIDABLE reason)"
  cadence: "per run of test-all.sh / per /ship Phase 4 invocation"
  alert_target: "the operator's terminal and the /ship transcript; a red required CI test check when the parity row fails"
  configured_in: "scripts/lib/infra-triggers.sh, scripts/test-all.sh, plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh, plugins/soleur/skills/ship/scripts/battery-owed.sh"
error_reporting:
  destination: "stderr and the verdict line on stdout (local developer tooling; there is no Sentry surface)"
  fail_loud: "test-all.sh prints 'ERROR: scripts/lib/infra-triggers.sh unreadable (<cause>); selecting the infra runner fail-safe and continuing...' and selects the infra runner; the wait script prints verdict=QUEUE_IN_LOCK reason=trigger-set-unreadable and exits 12; battery-owed prints its UNDECIDABLE line and exits 2"
failure_modes:
  - mode: "lib missing, empty, unparseable or holding an out-of-charset entry"
    detection: "each consumer's fail-closed verdict line; Guard 2 rows in CI"
    alert_route: "operator terminal; red CI test check"
  - mode: "a consumer stops reading the list or re-inlines a literal"
    detection: "Guard 1 parity row and Guard 3/4 anti-re-inline sentinel rows in the scripts CI shard"
    alert_route: "red required CI test check on the PR"
  - mode: "AFFECTED_INFRA_RUNNER_PATHS drifts from the list"
    detection: "Guard 1 row P4 (exact set equality)"
    alert_route: "red required CI test check on the PR"
logs:
  where: "test-all.sh run log and the /ship transcript (verdict lines); CI job logs for the parity suite"
  retention: "CI job logs per GitHub Actions retention; local logs are ephemeral"
discoverability_test:
  command: grep -c -x -F -e 'SOLEUR_INFRA_TRIGGER_PATHS=(' scripts/lib/infra-triggers.sh
  expected_output: "1"
```

## Guard Contract

### Guard 1 — one parity row over every consumer (`scripts/lib/infra-triggers.test.sh`)

**Property.** Every consumer of the local infra trigger set takes its entries from
`scripts/lib/infra-triggers.sh` and from nowhere else. The one permitted copy,
`AFFECTED_INFRA_RUNNER_PATHS`, equals the list plus its THIS-FILE entry exactly.

**Assembly.** A hard-coded manifest of the five consumers: `scripts/test-all.sh`,
`plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh`,
`plugins/soleur/skills/ship/scripts/battery-owed.sh`, `scripts/lib/test-affected-paths.sh` and
`plugins/soleur/skills/ship/references/battery-refusal-wait.md`. The loop asserts that it ran exactly
five per-consumer checks. A file outside the manifest that names the lib is compliant (it reads the
source) and is not a consumer, so `affected-gate-contract.md` may name the lib path freely (D10).

**Per-consumer rows.**

- Existence: each manifest path exists.
- Names the lib: each of test-all.sh, the wait script, battery-owed and the `.md` contains
  `infra-triggers.sh` (`grep -c` > 0).
- P4: `AFFECTED_INFRA_RUNNER_PATHS`, read at runtime in a subshell that sources the lib, equals the
  list plus `scripts/lib/test-affected-paths.sh`. The check runs in both directions and compares
  counts. A red prints the entries missing from each side and names both files.
- P5: the `.md` contains no exact-file entry of the list, and matches nothing for the count pattern
  `\b(two|three|four|five|six|seven) (other )?(infra )?(triggers?|paths|literals|prefixes)\b|\b(two|three|four|five|six|seven) since #`.
  Every "zero" is `grep -c` output equal to `0`, after a guard confirms the pattern compiles
  (`grep -E '<re>' /dev/null` exits 1). Never `! grep -q`, which passes on grep rc 2.

No text scan looks for entries inside the scripts. Whether a script READS the list is proven by
behaviour: Guard 3 rows 1-3 for test-all.sh and the wait script, Guard 4 row 8 for battery-owed. A
literal re-inlined beside the list while still listed can only over-select, which is the safe
direction (D10).

**Lib shape rows.**

- Non-empty under `set -u`.
- Every entry matches the charset.
- No duplicates.
- Holds `apps/web-platform/infra/` and its own path.
- Declarations only: every non-comment, non-blank line belongs to the single
  `SOLEUR_INFRA_TRIGGER_PATHS=(` ... `)` assignment. test-all.sh sources the lib in-process, so a
  stray `exit 0` would end it with rc 0 and nothing run, and CI's `test` check would go green.

**Stated residual (D10).** A brand-new sixth file that hand-copies the list is caught only in review
until #14449 lands. Recorded as a comment on #14449.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add an entry to the lib only (not to AFFECTED_INFRA_RUNNER_PATHS) | RED (P4) |
| 2 | Add an entry to AFFECTED_INFRA_RUNNER_PATHS only | RED (P4, the reverse direction) |
| 3 | A listed consumer is renamed or missing | RED (existence row) |
| 4 | The wait script stops naming the lib (its load is deleted) | RED (names-the-lib row), and behaviourally Guard 2 mutation 1 and Guard 3 mutation 3 |
| 5 | A second consumer violates after a compliant first: the scripts pass and the `.md` regains "the other three infra triggers" | RED (P5; the loop does not stop at the first member) |
| 6 | The lib's array is emptied (`SOLEUR_INFRA_TRIGGER_PATHS=()`) | RED (shape row) |
| 7 | A lib entry gains a regex metacharacter (`apps/web-platform/infra/*`) | RED (charset row) |
| 8 | The lib gains a line `exit 0` after the array | RED (declarations-only row) |
| 9 | Corrupt the P5 pattern (drop the closing paren of its first group) so grep exits 2 | RED (pattern-compile guard; never read as "zero") |
| 10 | Weaken the P5 pattern so it matches nothing (for example a typo in `triggers?`) | RED: the known-positive control `printf 'the other three infra triggers\n' \| grep -cE "$P5_RE"` must print `1` |

**Harness rows.**

- Suite edit: make the per-consumer loop iterate a hard-coded one-element list. The exact-count row
  must go RED.
- Must-PASS: a fixture lib with the same entries in another order and a trailing comment line. P4 and
  the shape rows pass.

**Anchor.** The list and its copy live in the same commit, so this guard proves consistency, not
integrity. The thing outside the commit is review of `scripts/lib/**`, which runs the full CI battery
(`scripts/ci-oracle-lane.sh:187`), plus Guards 3 and 4, which observe behaviour rather than stored
text.

### Guard 2 — fail-closed on an unreadable list (wait script, test-all, battery-owed)

**Property.** No consumer turns "could not read the trigger list" into "this diff has no infra
change".

**Assembly.** The three load sites, each the only way into its consumer's trigger loop. Every Guard 2
row asserts its CAUSE as well as its code: the wait script's verdict line carries
`trigger-set-unreadable`; battery-owed's UNDECIDABLE text names `scripts/lib/infra-triggers.sh` and
ends with `; if this branch predates the lib, do not copy it in`; test-all prints exactly one
`ERROR: scripts/lib/infra-triggers.sh unreadable` line. Each row's diff (or `--paths=`) is
`docs/zz-not-infra.md`, which holds no list entry and no `apps/` substring, so an exported stand-in
such as `SOLEUR_INFRA_TRIGGER_PATHS=apps/` cannot produce the expected verdict by matching.

- the `_INFRA_TRIG_OK` load in test-all.sh, feeding `_infra_trigger_hit`;
- the subshell load in `infra_state()`, feeding the chokepoint `case`;
- the subshell load in battery-owed.sh, feeding `INFRA_RE`, which in turn feeds the `:306` and `:478`
  sites.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Wait script: map `triggers-unreadable` to `clean` (or drop its case arm so `*)` answers 11) in a mutant copy | RED: the missing-lib fixture row expects exactly 12 with reason `trigger-set-unreadable` |
| 2 | Wait script: skip the non-empty check, so an empty array loops zero times | RED: the empty-lib fixture row expects 12, not 42 |
| 3 | test-all.sh: `_infra_trigger_hit` returns 1 when `_INFRA_TRIG_OK=0` | RED: the lib-absent receipt row (Guard 3 row 5) expects `INFRA_IN_DIFF\t1` |
| 4 | battery-owed.sh: a lib that is present on origin/main but missing or empty at HEAD sets `INFRA_RE=""` instead of UNDECIDABLE | RED: that fixture expects exit 2 |
| 5 | Second member after a compliant first: the missing-lib row passes, and the out-of-charset-entry lib (`apps/web-platform/infra/*`) is accepted | RED: the charset row expects 12 (wait) and 2 (owed) |
| 6 | Guard dispatch: the fixture lib path is wrong, so every row measures "repo has no lib" | RED: a positive-control row with a valid fixture lib and a non-trigger diff must reach 42 (wait) or non-infra (owed) |
| 7 | Drop `env -u` / `unset` and the `declare -a` check: an empty lib file plus an exported `SOLEUR_INFRA_TRIGGER_PATHS=apps/` | RED: that fixture expects 12 (wait), exit 2 (owed) and `INFRA_IN_DIFF\t1` (test-all) |

**Harness rows.**

- Suite edit: replace the fixture's lib copy with the real repo path. The anti-re-inline sentinel
  rows (Guard 3) must go RED, because the sentinel is absent from the real list.
- Must-PASS: a fixture lib that is valid but ordered differently and carries a trailing comment line.
  It must behave like the real one.

### Guard 3 — behavioural sentinel parity (closes V2) for test-all.sh and the wait script

**Property.** Under the list held by the repo's `scripts/lib/infra-triggers.sh`, test-all.sh and the
wait script select on every list entry and every child of a prefix entry, and decline on a path that
contains no entry as a substring (D8). The verdict follows the list, whatever variable each
consumer's condition reads.

**Assembly.**

- test-all.sh's `_infra_in_diff`. It is observed through the `INFRA_IN_DIFF\t<0|1>` receipt of
  `--print-selection --paths=<p>` (D9), which is printed after both the trigger block and the
  `_diff_detect_ok` fail-safe.
- The wait script's verdict. It is observed through the exit code and the reason on the verdict line.

Both run against fixture lists. A sentinel list holds `zz-infra-sentinel/trigger.txt`, which is in no
real list. A reduced list is the real list minus `.github/actions/infra-credentials/action.yml`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | test-all.sh's block reads another variable (`if grep -qF ... <<<"$_names_other"`) or the block variable is renamed | RED: `--paths=zz-infra-sentinel/trigger.txt` with the sentinel list expects `INFRA_IN_DIFF\t1` |
| 2 | test-all.sh keeps a literal fallback (`\|\| grep -qF '.github/actions/infra-credentials/action.yml'`) | RED: the reduced list with `--paths=.github/actions/infra-credentials/action.yml` expects `INFRA_IN_DIFF\t0` |
| 3 | The wait script re-inlines `for lit in '<four literals>'` beside the lib loop | RED: the reduced-list fixture with a diff of the dropped path expects 42 |
| 4 | Second member: test-all.sh's predicate and the wait script's loop key on the first list entry only (stop at `${arr[0]}`) | RED: a sentinel placed LAST in the fixture list expects `INFRA_IN_DIFF\t1` and 12 |
| 5 | test-all.sh: `_infra_trigger_hit` returns 1 when the lib is missing or empty | RED: a sandbox with no `lib/infra-triggers.sh`, and one whose array is empty, each expect `INFRA_IN_DIFF\t1` plus one `ERROR:` line naming `infra-triggers.sh` (D9) |
| 6 | Guard dispatch: the receipt prints a constant, or prints before the block runs | RED: the sentinel-path call and the no-trigger-path call (`--paths=docs/zz-not-infra.md`) must print different receipts. The pair is the vacuity check |

**Harness rows.**

- Suite edit: the sandbox builder copies the REAL lib instead of the fixture list. Rows 1 and 2 must go
  RED, so the rows visibly depend on the fixture.
- Must-PASS: a fixture list holding the same entries in another order, plus a trailing comment line.
  Receipts and verdicts are identical.

### Guard 4 — battery-owed's generated ERE and repo detection

**Property.** In the Soleur repo, `battery-owed.sh` classifies a changed path as infra if and only if
the list holds it, with a `/` entry matching as a prefix and any other entry matching only that exact
path. In a repo with no `scripts/lib/infra-triggers.sh`, at HEAD or on origin/main, there is no infra
surface (D7a).

**Assembly.**

- The `INFRA_RE` builder.
- The two consumption sites (`:306` token arm, `:478` condition 3), each keeping the hard-coded
  `apps/web-platform/infra/__sentinel__` (D13).
- The lib-presence predicate (working tree OR origin/main, D7a).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The builder drops `$` on file entries | RED: a diff of `tests/scripts/lib/apply-refusals.sh.bak` must not classify as infra |
| 2 | The builder leaves `.` unescaped | RED: a diff of `tests/scripts/lib/apply-refusalsXsh` must not classify as infra |
| 3 | The builder anchors prefix entries with `$` | RED: a diff of `apps/web-platform/infra/main.tf` must give rc exactly 0 and a verdict line containing `diff touches the infra surface`. Rows 1-3 assert exact codes (0 or 42), never "not 42": the `$`-anchored mutant also breaks the hard-coded sentinel and exits 2 |
| 4 | Lib presence reads the working tree only | RED: a fixture whose branch deletes the lib (origin/main still has it) must exit 2, not take the empty arm |
| 4b | The origin/main probe uses `cat-file -e`, or treats a non-zero `ls-tree` exit as "absent" | RED: a fixture with the lib deleted on the branch and a PATH `git` shim that exits 128 for both `ls-tree` and `cat-file` (every other argv passes through) must exit 2 with UNDECIDABLE text naming the origin/main lib probe. A sibling row without the shim proves the fixture reaches the probe |
| 5 | Repo detection keys on `scripts/test-all.sh` | RED: the customer-shaped fixture (test-all.sh present, no lib) must keep its pre-change verdict |
| 7 | (row 6 was cut by D13) Guard dispatch: every fixture lacks the lib, so every row takes the empty arm | RED: a positive control with the lib must owe on an infra diff |
| 8 | battery-owed keeps a literal `INFRA_RE` (or a literal fallback alternative) instead of building from the list | RED: a fixture list minus `.github/actions/infra-credentials/action.yml`, with a diff of only that path, must not classify as infra (D10) |

**Harness rows.**

- Suite edit: make the fixture builder skip writing the lib. Rows 1-3 must go RED (they assert exact
  codes, so UNDECIDABLE cannot pass them).
- Must-PASS: a list with entries in another order, with a sentinel last. The classification is
  unchanged.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Put the trigger list in one sourced lib, for example `scripts/lib/infra-triggers.sh`." [issue #14381] | Files to Create: `scripts/lib/infra-triggers.sh`; Proposed Solution, The lib | mapped |
| 2 | "Have `test-all.sh`, `battery-refusal-wait.sh`, `battery-owed.sh` and `test-affected-paths.sh` all read that lib." [issue #14381] | Proposed Solution (test-all, wait, owed); test-affected-paths kept as an exact-parity copy per D6, with the override surfaced as D6a `operator (scope)` | mapped |
| 3 | "An empty or unreadable list must make the wait script answer 12, never 42." [issue #14381] | wait script: `triggers-unreadable` arm; Guard 2 | mapped |
| 4 | "Decide for each of the two extra `AFFECTED_INFRA_RUNNER_PATHS` entries whether it is an infra trigger." [issue #14381] | D1 (promote write-ssh-config.sh), D2 (drop workspaces-luks-recut.yml) | mapped |
| 5 | "Then add one parity row covering every consumer." [issue #14381] | Guard 1, `scripts/lib/infra-triggers.test.sh` | mapped |
| 6 | "The suite's own literal loop and the hand-written trigger counts in prose then go away." [issue #14381] | Delete the F loop, F13, F13b and T11; prose rewrites in test-all.sh, battery-owed.sh, battery-refusal-wait.sh and battery-refusal-wait.md; P5 count-phrase row | mapped |
| 7 | "close the V2 gap from the issue's 2026-12-18 comment (F13/F13b/F13c in ship-battery-refusal-wait.test.sh are blind to an infra-block condition reading a variable other than `_diff_names`, or a renamed block variable)" [brief] | Guard 3 behavioural sentinel rows | mapped |
| 8 | "do not touch any workflow's on.push.paths" [brief] | No workflow in Files to Edit; the CI-path gap is recorded in #14449 | mapped |
| 9 | "the shared trigger lib is the LOCAL test-selection set, not the production trigger set; its parity row covers only shell consumers, never workflow on.push.paths" [brief] | Lib header; Guard 1's manifest holds only the shell consumers and the `.md`, and no workflow is a consumer | mapped |
| 10 | "Note the CTO observed `_infra_in_diff` already includes the infra-credentials loader ... — verify on disk." [brief] | Research Reconciliation row 1 (verified at `test-all.sh:4296`) | mapped |
| 11 | "The per-entry decision on the two extra AFFECTED_INFRA_RUNNER_PATHS entries is technical: rule it via the CTO and record it." [brief] | `decision-challenges.md` D1, D2 | mapped |
| 12 | V4 (`apply-web-platform-infra.yml` on.push.paths and the loader) [issue comment] | descoped | descoped — justification: Ruled by CTO agent, 2026-12-20, filed as #14448; the brief puts V4 out of this PR |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/lib/infra-triggers.sh` | ask 1 | asked |
| `scripts/test-all.sh` edits | ask 2 | asked |
| `battery-refusal-wait.sh` edits | asks 2, 3 | asked |
| `battery-owed.sh` edits | ask 2 | asked |
| `scripts/lib/test-affected-paths.sh` edits | asks 2, 4 | asked |
| `battery-refusal-wait.md` edit | ask 6 | asked |
| `scripts/lib/infra-triggers.test.sh` (Guard 1) | ask 5 | asked |
| `ship-battery-refusal-wait.test.sh` edits (Guards 2, 3) | asks 3, 6, 7 | asked |
| `ship-battery-owed.test.sh` edits (Guard 4) | asks 5, 6 | asked |
| Guard 3 receipt rows in `scripts/lib/infra-triggers.test.sh` | ask 7 | asked |
| `INFRA_IN_DIFF` receipt line in test-all.sh `--print-selection` and its doc in `affected-gate-contract.md` | — | inferred — justification: ask 7 needs a way to observe test-all.sh's real `_infra_in_diff`. D9 rules the receipt over a second text-patch mode |
| `test-all-infra-coverage-notice.test.sh` lib copy | — | inferred — justification: sandbox sweep (see the row below) |
| Adding `scripts/lib/bearer-curl.sh` and the lib self-entry | — | inferred — justification: CTO ruling D3 applies the criterion that ask 4 needs in order to be decidable. bearer-curl meets clause (b) by a verified source at `git-data-wipe.sh:107`, and the self-entry (c) keeps an edit to the gate's own list from skipping the gate |
| battery-owed lib-presence detection (D4, D7a) | — | inferred — justification: reading the lib from battery-owed.sh (ask 2) would otherwise turn every plugin user's ship into UNDECIDABLE. This is the safety contract for P5 |
| Sandbox sweep (13 test files copy the lib) | — | inferred — justification: test-all.sh now reads a new sibling lib (ask 2). A sandbox without it measures the fail-safe instead of its subject (`hr-write-boundary-sentinel-sweep-all-write-sites`) |
| Follow-up issue #14449 | — | inferred — justification: D3 deferral; `wg-when-deferring-a-capability-create-a` |

### Split Assessment

- Subsystems touched: 2. `scripts/` and `plugins/soleur`.
- Planned files: 24 (2 to create, 22 to edit). Estimated changed lines: about 600 (lib about 60,
  parity suite and Guard 3 sandbox rows about 200, test-all about 45, wait script about 25, owed
  about 40, affected-paths about 15, md about 10, two ship suites about 180, sweep about 26). If the
  total passes 800 at work time, the PR body states the overrun.
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines.
- Recommendation: single PR. The consumers, their guards and the sandbox sweep must land together.
  A split would leave one side reading the lib while its parity row is still the literal F13 form.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

- [ ] AC1. `scripts/lib/infra-triggers.sh` exists, is declarations-only, and defines
  `SOLEUR_INFRA_TRIGGER_PATHS` with exactly the seven entries in Proposed Solution. Its header
  carries the D3 criterion and the entry grammar, and holds no hand-written count.
  Verify: `bash -c 'set -u; source scripts/lib/infra-triggers.sh; printf "%s\n" "${SOLEUR_INFRA_TRIGGER_PATHS[@]}"'`
  prints the seven lines.
- [ ] AC2. test-all.sh, battery-refusal-wait.sh and battery-owed.sh each select from the list, not
  from literals: Guard 3 rows 1-3 (test-all.sh, wait script) and Guard 4 row 8 (battery-owed) are
  green, and each goes RED against its literal-fallback mutant. battery-owed.sh holds no `INFRA_RE='`
  literal assignment (`grep -c -F -e "INFRA_RE='"` prints `0`). Guard 1 shows each names the lib.
- [ ] AC3. `AFFECTED_INFRA_RUNNER_PATHS` equals the list plus its THIS-FILE entry: no
  `workspaces-luks-recut.yml`, and `bearer-curl.sh` and `infra-triggers.sh` present. Guard 1 row P4.
- [ ] AC4. The wait script answers 12 with `reason=trigger-set-unreadable` for each of: lib missing,
  empty array, source failure, out-of-charset entry. It never answers 42 for any of them. Guard 2
  rows.
- [ ] AC5. test-all.sh with the lib missing or empty prints the one `ERROR:` line above and sets
  `_infra_in_diff=1`. Verified by the Guard 3 row 5 receipt (`INFRA_IN_DIFF\t1`). Under affected
  mode, local selection of the runner is then the intersection with `AFFECTED_INFRA_RUNNER_PATHS`
  (`:1862-1868`). A diff that touches the lib is always covered, because the lib is a member of that
  array.
- [ ] AC6. battery-owed.sh exits 2 in a fixture whose origin/main carries the lib while HEAD's lib is
  missing, empty or malformed, and its UNDECIDABLE text ends with the "do not copy it in" hint. In a
  customer-shaped fixture (own `scripts/test-all.sh`, no lib on either side) its verdict is identical
  to the pinned pre-change verdict. Guard 2 row 4, Guard 4 rows 4, 4b, 5 and 7.
- [ ] AC7. V2 is closed. Guard 3's sentinel rows go RED against a test-all.sh mutant whose block
  reads another variable, and against one with a renamed block variable. Both mutants are recorded in
  the PR body with the row that reddened.
- [ ] AC8. The F literal loop, F13, F13b and T11 are gone, and F13c is kept. Checks:
  - each of `grep -c -F -e 'F infra literal in the live runner'`, `grep -c -F -e 'F13 the live runner'`
    and `grep -c -F -e 'F13b every'` on `plugins/soleur/test/ship-battery-refusal-wait.test.sh`
    prints `0`;
  - `grep -c -F -e 'F13c the runner assigns'` on that file prints `1`;
  - `grep -c -F -e 'T11 ' plugins/soleur/test/ship-battery-owed.test.sh` prints `0`.
- [ ] AC9. No hand-written count of the infra set remains. Run
  `grep -nEi '\b(two|three|four|five|six|seven) (other )?(infra )?(triggers?|paths|literals|prefixes)\b|\b(two|three|four|five|six|seven) since #'`
  over `battery-owed.sh`, `battery-refusal-wait.sh` and `battery-refusal-wait.md`, and over
  test-all.sh's `_infra_trigger_hit` + `_infra_in_diff` region only. Extract that region with
  `awk '/^_infra_trigger_hit\(\)/{f=1} f{print} /^fi$/&&f{exit}' scripts/test-all.sh`; the rest of
  test-all.sh holds unrelated "two trigger files" and "not two literals" text at `:2980` and
  `:8522`. The extraction must be non-empty and contain `_infra_in_diff=1`, so a rename to
  `function _infra_trigger_hit {` cannot make the check pass on nothing. The grep must print nothing. Guard 1 row P5 applies the same pattern to the `.md`.
- [ ] AC10. Every builder in the sandbox census copies `scripts/lib/infra-triggers.sh`, and each
  touched suite passes. Check: the census command
  `git grep -lE 'cp[^#]*(test-relevance-paths\.sh|test-all\.sh|\$RUNNER|\$TARGET)' -- '*.test.sh'`,
  filtered to files that relocate test-all.sh and lack `infra-triggers.sh`, prints nothing.
- [ ] AC11. RED-first evidence. Each Guard 1-4 matrix row was run against its mutant before the fix.
  Per `2026-12-18-reverting-every-fixed-site-at-once...`, each consumer's wiring was reverted alone
  and the row that reddened was named in the PR body.
- [ ] AC12. No workflow file is in the diff:
  `git fetch origin main && git diff --name-only origin/main...HEAD -- .github/workflows` is empty.
- [ ] AC13. `--print-selection` prints exactly one `INFRA_IN_DIFF\t<0|1>` line, before
  `AFFECTED_SUMMARY`, on the ready, fallback and no-fallback paths. A run without `--print-selection`
  prints none. The line is documented in `affected-gate-contract.md`. No existing `--print-selection`
  consumer reddens: `scripts/test-all-affected.test.sh`, `scripts/test-affected-derive.test.sh`,
  `plugins/soleur/scripts/affected-tests.test.sh` and `scripts/affected-prepass-bench.sh` were checked
  for whole-stream equality and `wc -l`. The wall time of `scripts/lib/infra-triggers.test.sh` is
  recorded in the PR body.
- [ ] AC14. CI's required `test` check is green on the pushed head.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled the technical forks D1-D13 in `decision-challenges.md`: promote
write-ssh-config.sh, drop workspaces-luks-recut.yml, the trigger criterion plus bearer-curl and the
self-entry, lib location and fail directions per consumer, path-array-only matching, an exact-parity
literal for the affected array, the `INFRA_IN_DIFF` receipt, and the plan-review cuts (D10-D13). It
flagged one risk for plugin users: battery-owed.sh must key Soleur-ness on the lib itself (D7a),
never on `scripts/test-all.sh`. Guard 4 row 5 and AC6 cover that. No operator-only item was found.

No Product, Marketing, Legal, Finance, Sales, Operations or Support implications. This is internal
test-selection tooling with no user-facing surface. The mechanical UI-surface override did not fire:
no Files-to-Create or Files-to-Edit path matches the UI term list.

## Test Scenarios

Every row below is `unit` (a sourced lib or a fixture repo), except the Guard 3 receipt rows. Those
are `integration`: a sandboxed `test-all.sh --print-selection --paths=` run, in which no suite
executes.

- Given the real lib, when sourced under `set -u`, then the array is non-empty, in charset and
  duplicate-free, and holds the runner root and the lib's own path (Guard 1 shape).
- Given the hard-coded five-consumer manifest, when Guard 1 runs, then exactly five per-consumer
  checks ran and the P4, P5 and lib-shape rows pass. A sixth file with a hand copy is NOT detected
  (stated residual, D10, #14449).
- Given a wait-script fixture repo with a sentinel list, when the diff touches the sentinel, then 12
  `infra-diff`. When the diff touches a real-list path the fixture list omits, then 42 (no literal
  fallback).
- Given a wait-script fixture with no lib, an empty array, a failing source or an out-of-charset entry,
  then 12 `trigger-set-unreadable` in every case.
- Given a test-all.sh sandbox with a sentinel list, when run with `--print-selection --paths=<sentinel>`,
  then it prints `INFRA_IN_DIFF\t1`. For a non-trigger path it prints `INFRA_IN_DIFF\t0`. For the
  reduced list and the dropped real path it prints `INFRA_IN_DIFF\t0`. With no lib or an empty array
  it prints `INFRA_IN_DIFF\t1` plus one `ERROR:` line.
- Given a battery-owed Soleur fixture, when the diff touches each list entry (or a child of a prefix
  entry), then infra OWED. `apply-refusals.sh.bak` and `apply-refusalsXsh` are not infra.
- Given a battery-owed fixture whose branch deletes the lib while origin/main has it, then exit 2
  (D7a).
- Given a customer-shaped fixture (own `scripts/test-all.sh`, no lib), then the verdict
  equals the pre-change script's verdict on the same fixture. The oracle is pinned: the expected
  verdict is committed as a literal, recorded by running the blob at the plan's merge-base
  (`git show 92cc452a74:plugins/soleur/skills/ship/scripts/battery-owed.sh`). After merge,
  `origin/main` would hold the new script, and the row would compare it with itself.
- Regression: the PR #14328 drift class. Given a new list entry added only to the lib, then Guard 1
  P4 is RED until `AFFECTED_INFRA_RUNNER_PATHS` matches, and every behavioural consumer picks the
  entry up with no further edit.

## Alternative Approaches Considered

| Alternative | Why not | Tracking |
|---|---|---|
| Shared matcher function in the lib (D5, re-ruled as D8 after the advisor consult) | Substring matching only over-selects. Exact matching would add status, rename and quote parsing to two consumers | Rejected, no deferral |
| "Derive" patch mode in the notice suite (D9) | Tests a patched copy and adds an anchor. The `INFRA_IN_DIFF` receipt reads the real path | Rejected, no deferral |
| Live spread into `AFFECTED_INFRA_RUNNER_PATHS` (D6) | Derive-cache key and fixture copies would silently miss it | Rejected, no deferral |
| Lib under `plugins/soleur/scripts/lib/` (D4) | test-all.sh would depend on the plugin tree, outside the `scripts/lib/*` full-battery arm | Rejected, no deferral |
| Fold the list into `scripts/lib/test-relevance-paths.sh`, which every sandbox already copies (review SD-1) | That file is itself an infra trigger once it holds the list, so each of its frequent edits (22 commits in 3 months) would select the infra runner. A separate small lib keeps that cost to edits of the list itself | Rejected, no deferral |
| Full census of by-name infra reads now (D3) | About 283 tokens mixed with fixtures need triage | Deferred: #14449 |
| Matching CI's `infra-validation.yml` paths (V4 and the write-ssh-config CI gap) | Out of scope by the #14448 ruling | #14448, #14449 |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, holds only `TBD`/`TODO`/placeholder text, or
  omits the threshold fails `deepen-plan` Phase 4.6. This one declares `none` with a reason.
- `test-all.sh` runs under `set -euo pipefail`. Source the lib only inside an `if` condition, and read
  `${#SOLEUR_INFRA_TRIGGER_PATHS[@]}` only after `declare -p` proves the array exists. Bash older than
  4.4 errors on an unset array's length under `-u`.
- The notice suite asserts `_infra_in_diff=0` occurs exactly once in test-all.sh. A comment inside
  `_infra_trigger_hit` that quotes it would break the suite for an unrelated reason.
- The wait script's header forbids environment inputs. Fixture lists reach it only through the
  fixture repo's own `scripts/lib/infra-triggers.sh`, never through a new env seam.
- battery-owed.sh ships to customers. Every new branch in it must keep the "not 42 means run"
  contract. An abort under `set -u` exits 1, which callers already treat as OWED. Never route a
  lib-load failure to `skippable`.
- Do not reintroduce a text scan for entries inside the scripts. `apps/web-platform/infra/` occurs
  31 times in test-all.sh and 7 times in battery-owed.sh for unrelated reasons, and each consumer
  must name the lib's own path, which is itself an entry (D10).
- ADR-276 `:438` still claims a sourced-file test exists. It was deleted in `b258336eb5`. This plan
  does not fix that sentence: it is outside the issue, and editing an accepted ADR's body needs its
  own decision.
- Run the touched suites through the affected gate, plus CI's required `test` check on the pushed
  head. The notice suite is heavy (about 466 s committed).
