---
title: "fix(test): make the bastion-jump-log SIGPIPE mutation rows deterministic and add the Guard Contract threat model"
type: fix
date: 2026-12-26
slug: fix-sigpipe-mutation-row-and-guard-threat-model
branch: feat-one-shot-14555-14550-sigpipe-row-and-guard-prose
issue: 14555
closes: [14555, 14550]
priority: p3-low
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

## Enhancement Summary

**Deepened on:** 2026-12-26. **Sections changed:** Phase 1 steps 1-2, Phase 2 steps 1-2, Phase 3 step 4, User-Brand Impact, Observability, both guard entries.

Agents: `soleur:engineering:review:test-design-reviewer` (prototypes on scratch copies) and one general agent that checked the plan's factual claims against the tree. The skill's "run all agents" step was scaled down to these two, as the brief asked for this size of change. All halt gates ran.

1. Guard 2 row 4 could not go red: by explicit path, a lost template field and a placeholder give the same message. It now runs the sweep. Both agents found this.
2. A new static row (Guard 1 row 8) goes red if the line-by-line read comes back. Without it, that edit stays green on a quiet machine.
3. Guard 1 row 4 now names a mask that also catches a judge comparing the whole mask.
4. `# MUT:threat` must be on every line of the check, or the mutant is a syntax error.
5. Corrected: which code reads the record file, what the merge ships, the field order of `/proc/<pid>/status`, and an `expected_output` the 4.7 gate would reject.

## Overview

Two SIGPIPE mutation rows in the bastion-jump-log suite sometimes report a mutant as not caught. This change makes them deterministic, and closes the prose items left open on issue 14550.

The issue's stated cause is wrong. The rows never look at whether the writer dies. They judge a signal mask that the fake `journalctl` records, and that recorder can lose its record. The fix is in the recorder, not in the writer. The endless stand-in writer named in the brief is therefore not built (CTO ruling, see Research Reconciliation).

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Research Reconciliation: Brief vs. Codebase

| Brief or issue claim | Reality on this tree | Plan response |
|---|---|---|
| `row_pipe` misses the mutant because the writer can finish before the reader closes the pipe | `row_pipe` ends in `pipe_ok`, which reads only the `SigIgn` masks in `$FX/journalctl.sigign`. The stub gets the mask with `while read ... done < /proc/$$/status`. The kernel rebuilds that file on every read, so a changing `SigQ` digit count can drop the `SigIgn` line. With the lookup's record lost and the read call's clean record present, `pipe_ok` returns 0 | Read the file once; require exactly two well-formed records |
| The stand-in writer should keep writing until it is killed | Measured: with that writer and the same verdict, the rows still fail under load, and each run takes about 5 s until `timeout` ends it | Not built. CTO ruling, 2026-12-26 |
| The sibling row may use a different stand-in | Same stub, same `row_pipe`, same `pipe_ok`. It was missed too (once in 20 runs on a quiet machine) | One fix covers both rows |
| The unmutated row must stay bounded | The stub has no loop that waits on a reader, and the emitter keeps `timeout -k 2 5` on both calls | Holds by construction |
| Item 3: `last_updated` in expenses.md is stale | It reads `2026-12-25`, bumped by later edits | Already closed; no edit |
| Items 1, 2, 4, 5 of the comment | All four still open | Phases 2 and 3 |

Measurements (scratch copies of the real rows; "jitter" is a helper that moves this user's `SigQ` count between one and two digits):

| Variant | Runs | Lookup mutant missed | Read mutant missed | Unmutated row failed |
|---|---|---|---|---|
| Current rows, jitter | 60 | 12 | 15 | 6 |
| Endless writer, same verdict, jitter | 15 | 2 | 3 | 4 |
| Endless writer, verdict from the write error, jitter | 60 | 0 | 60 (not covered) | 0 |
| This plan (one read, state judged per call), jitter | 60 | 0 | 0 | 0 |

In the last row a mutant run counted as missed unless it was caught and only the mutated call's record showed SIGPIPE ignored.

To rebuild the helper: a process that blocks `SIGRTMIN`, queues 10 of them to itself with `sigqueue`, drains them with `sigtimedwait`, and repeats for the whole run. The control is the first row: today's code must show misses under it, or a zero proves nothing.

The CI log of the original failure was not read, so "this is what failed in CI" is an inference from the code and these runs.

## Research Insights

**Premise Validation.** Checked on this tree: `row_pipe`, `pipe_ok` and the stub in `apps/web-platform/infra/bastion-jump-log.test.sh`; the five comment items (four open, one closed); that nothing names a threat-model field in plan SKILL.md 2.12, the three templates or the lint. Issue state comes from the saved copies. Not run, because planning seats run no `gh`: the collision pre-check and the open code-review overlap query (task 0.1).

**Property List.**

1. A mutant that lets either `journalctl` call inherit an ignored SIGPIPE is always caught.
2. The unmutated row always passes, in bounded time.
3. A plan with a guard names its threat model before the first review panel.
4. The four open records say what happened.

**Cut List.**

- Endless stand-in writer: buys property 1 for one row at most; one snapshot read plus an exact count covers both rows.
- Threat model required by the CI sweep: would turn main red for 26 existing entries in 13 plans.
- A committed jitter helper, or an acceptance criterion on it: its result depends on what else the machine runs. The table above is the evidence; the committed rows are deterministic.
- A baseline file of the 26 old entries for the lint (advisor's idea): an open sibling branch whose new plan lacks the field would still turn main red after its merge.
- A second threat-model fixture and a second lint arm: `compliant_guard` already lacks the field, and one condition covers both cases.

**Learnings that apply.**

- `knowledge-base/project/learnings/test-failures/2026-10-04-a-forced-test-condition-needs-a-negative-control-and-proc-status-is-read-once.md`: read `/proc/<pid>/status` once into a variable. `SIGPIPE_PROBE` in `cron-egress-self-heal.test.sh` is the precedent.
- `knowledge-base/project/learnings/2026-12-07-a-journald-id-copied-into-the-stub-and-three-systemd-facts-the-container-could-not-show.md`: parse the mask with bash builtins, not awk, which resets SIGPIPE itself.
- `knowledge-base/project/learnings/2026-12-22-my-review-fix-broke-the-byte-ceiling-and-two-prs-raised-one-baseline.md`: keep 50 bytes of headroom under a skill's byte ceiling.
- `knowledge-base/project/learnings/2026-12-22-a-guard-with-no-threat-model-grew-an-evasion-list-every-round.md`: source of the wording in item 2.

**Constraints found.**

- `plugins/soleur/skills/plan/SKILL.md` is 119,944 bytes; the ceiling is 120,000 and a raise cannot ride in the same PR. The edit in Phase 2 was measured at 119,861.
- `plugins/soleur/skills/deepen-plan/SKILL.md` is 78,664 bytes; its ceiling is 80,000. Keep the Phase 2 edit under 600 bytes.
- Merging any file under `apps/web-platform/infra/`, tests included, starts `apply-web-platform-infra.yml`, a real terraform apply. A commit-message line that is exactly `[skip-web-platform-apply]` skips it (precedent: `924acfb538`, also test-only).
- `plugins/soleur/test/review-tier-parity.test.ts` pins the "Constraint-first remediation fork" paragraph in 2.12 and both section markers. Do not touch them.
- `lint-guard-contract.py` judges a placeholder on the first line only, so the new template value must be one line that is entirely `<...>`.

**Research not run.** External research: strong local precedent. The Go stack has no built-in agent, but only `apps/keyward` uses Go and this plan does not touch it. Community registries: no overlap found.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform)

Neither changes this plan: one TypeScript comment and no React or Next.js source.

## Files to Edit

- `apps/web-platform/infra/bastion-jump-log.test.sh`
- `apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh`
- `scripts/lint-guard-contract.py`
- `scripts/lint-guard-contract.test.sh`
- `plugins/soleur/skills/plan/SKILL.md`
- `plugins/soleur/skills/plan/references/plan-issue-templates.md`
- `plugins/soleur/skills/plan/references/plan-sharp-edges.md`
- `plugins/soleur/skills/deepen-plan/SKILL.md`
- `plugins/soleur/test/preflight-discoverability-test.test.ts`
- `knowledge-base/engineering/architecture/decisions/ADR-180-guard-contract-as-plan-time-deliverable.md`
- `knowledge-base/project/specs/archive/20261222-161604-feat-one-shot-14504-factory-runner-heartbeat/tasks.md`

## Files to Create

None.

**Not to be edited:** `apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh` and `runner-apply.sh` (PR 14742 owns them, as of 2026-12-26 per the brief; the lead re-reads it at each sync with main); the branches and worktrees of PR 14706 and PR 14742; `knowledge-base/operations/expenses.md` (already current).

## Open Code-Review Overlap

Not queried: planning seats run no `gh`. Task 0.1 has the lead run it before work starts. Known from the saved copy: #14550 itself carries the `code-review` label and is folded in.

## Implementation Phases

### Phase 0: Preconditions

- 0.1 The lead runs the collision pre-check for 14555 and 14550 and the open code-review overlap query for the files above.

### Phase 1: The SIGPIPE rows (#14555)

1. In `bastion-jump-log.test.sh`, write the `pipe_ok` rows of Guard 1 first. After `reset_fx` they write synthesized records straight to `$FX/journalctl.sigign`, so they need no load and no new parameter. Against today's `pipe_ok`, exactly the one-record and three-record rows must fail. Add the static row for Guard 1 row 8 too; it must fail on today's stub:

   ```bash
   no "the recorder does not read /proc line by line (#14555)" "$(grep -qE 'done *< */proc/' "$STUBS/journalctl"; echo $?)"
   ```

   Review replaced this row with whole-line counts (TD-1): one read of `/proc`, and `unknown` for a lost mask.

2. Replace the recorder line in the `journalctl` stub, keeping the comment about builtins:

   ```bash
   # One read into a variable: /proc rebuilds the file on every read, so a line-by-line loop can lose SigIgn (#14555).
   st=""; { st="$(</proc/$$/status)"; } 2>/dev/null
   sig=""; while read -r k v; do [[ "$k" == SigIgn: ]] && sig="$v"; done <<< "$st"
   printf '%s\n' "${sig:-unknown}" >> "$BJL_FX/journalctl.sigign"
   ```

3. Replace `pipe_ok`, and after each of the two SIGPIPE `mut_row` calls assert which record changed. `caught` alone is also what a missing record would give.

   ```bash
   pipe_state() { # one word per recorded journalctl call, in order: default, ignored or unknown
     local m out=""
     while read -r m; do
       if ! [[ "$m" =~ ^[0-9a-f]{16}$ ]]; then out+="unknown "
       elif (( 16#$m & 0x1000 )); then out+="ignored "
       else out+="default "; fi
     done 2>/dev/null < "$FX/journalctl.sigign"
     printf '%s' "${out% }"
   }
   # 0 when both calls were seen with SIGPIPE at its default. Two calls: the fixture stores a cursor, so the emitter looks it up and then reads.
   pipe_ok() { [[ "$(pipe_state)" == "default default" ]]; }
   ```

   After the lookup mutant: `eq "the lookup mutant changed only the lookup" "$(pipe_state)" "ignored default"`. After the read mutant: the same with `default ignored`.
4. Raise `MIN_CASES` from 178 by exactly the number of rows added. Do not set it to the printed total: three catalog rows run only where the systemd catalog is readable.
5. In `cf-access-deploy-token-rotate.test.sh`, give the `qmask=` probe the same single read. A lost line there reads as "QUIT not ignored" and runs a row that cannot discriminate on bash 5.3.

   ```bash
   qmask="$(bash -c 'while read -r k v; do [[ $k == SigIgn: ]] && echo "$v"; done <<< "$(</proc/$$/status)"; :')"
   ```

6. The recorder and judge above are the code that was measured. If the final code differs in more than comments, repeat the 60 runs with the control and update the `decision-challenges.md` row "PR body facts", which `soleur:ship` folds into the PR body.
7. Put `[skip-web-platform-apply]` alone on its own line in the message of the commit that edits the two infra suites, and alone on its own line in the PR body, so it reaches the merge commit. The hold on applies (issue 14503) stands, and this diff has nothing to apply.

### Phase 2: The threat-model field (#14550 comment, items 1 and 2)

1. In `lint-guard-contract.test.sh`, write the rows of Guard 2 first. Leave `compliant_guard` without the field: TS-1 then is the row that proves the sweep still accepts an old plan (say so in its comment). Use the literal `**Threat model.**` as the needle, never `threat`: FAIL lines include the fixture's path. `assert_case` takes one needle, so row 1 needs one contiguous string, the entry name plus the start of the message. Raise `EXPECTED_MIN` (28) by the rows added.
2. In `lint-guard-contract.py`, pass an `explicit` flag (paths were given) into `check_file`. Use one condition, one message and one marker name, `# MUT:threat`. Put the marker on every physical line from the `if` through the closing `)` of `failures.append(`, as the Assembly check does, and leave the `threat = field_span(...)` line unmarked:

   | Mode | Field missing | Field is a placeholder |
   |---|---|---|
   | Explicit path (deepen-plan 4.11) | FAIL, every entry | FAIL |
   | No-argument sweep (CI) | pass | FAIL |

   The message says the entry has no usable threat model and prints the line to add: `**Threat model.** accidental drift` or `**Threat model.** deliberate evasion`, plus residuals by name. Do not check the wording against the two values. State the two modes in the docstring.
3. In plan SKILL.md 2.12 (measured result 119,861):
   - "each with three fields" becomes "with the fields below".
   - After item 5 add: `6. **Threat model** — accidental drift or deliberate evasion, in one line, before the first panel. A repo test cannot stop an evader who can edit it: list evasion residuals by name, do not chase them. **Why:** #14530.`
   - In the reject conditions, after the Property and Assembly clause, add: ``a placeholder `**Threat model.**`, or a missing one when the plan path is passed;``
   - Pay for it by cutting the two sentences of the #8299 "Why" from "Its marker block contains" up to "Separately, appending the revision". The learning linked in that paragraph holds that detail.
4. In `plan-issue-templates.md`, add this line between Assembly and Mutation matrix in all three `## Guard Contract` blocks, on one line:

   ```text
   **Threat model.** <accidental drift, or deliberate evasion; then the evasion residuals accepted, by name>
   ```

5. In deepen-plan SKILL.md 4.11, add the threat model to the Step 2 message and to the Step 3 "It rejects" list. In Step 4, add that the reader judges whether the stated threat model fits the guard.
6. In `plan-sharp-edges.md`, change "drew 11, then 8 P1 evasion shapes until a CTO ruling" to "drew about 11 evasion shapes, then 8 more P1s, until a CTO ruling". Add that it goes in the `**Threat model.**` field, which the lint checks at deepen-plan. In the same file, the #13665 bullet gives a three-field guard entry and says it passes the lint: insert `**Threat model.** accidental drift, plus residuals by name;` between its Assembly and Mutation matrix parts, so that stays true.
7. In ADR-180, leave the Decision text and table as they are. Under "Each entry carries three fields:" add "(Amended 2026-12-26: a threat model is also required; see the Amendment.)" and append:

   ```markdown
   ## Amendment (2026-12-26, #14550)

   Each entry also states its **Threat model**: accidental drift or deliberate evasion, with accepted evasion
   residuals by name. `scripts/lint-guard-contract.py` fails a placeholder in every mode. It fails a missing field
   only when plan paths are passed (deepen-plan 4.11). The CI sweep accepts older plans without it, so the rule
   cannot turn main red for a plan written before it. The lint does not judge whether the stated model fits;
   deepen-plan 4.11 Step 4 does.
   ```

### Phase 3: Records (#14550 comment, items 4 and 5)

1. Archived `tasks.md` 5.4: "the ratchet lane runs at the ready step" becomes "the ratchet lane passed at the ready step: 17 members, red=0". The source is the issue comment; the repo holds no other copy of the figure.
2. `preflight-discoverability-test.test.ts`, the 124 -> 125 comment: the basename becomes `archive/20261222-161604-2026-12-22-feat-factory-runner-stg-heartbeat-plan.md`. Comment only.
3. Item 3 needs no edit. The "PR body facts" row says so.
4. The lead files one tracking issue: `memory-backstop.sh` (in `.claude/hooks/` and `plugins/soleur/hooks/`) reads another process's `status` line by line to find `PPid`, the same fault class. It is a shipped hook with a mirrored copy, so it stays out of this change. There the `State:` text, which comes before `PPid:` and changes length, can shift the line (reasoned from the layout, not measured).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A broken suite or lint blocks merges for the Soleur team until it is reverted.
- **If this leaks, the user's data is exposed via:** no path. The change adds no runtime code, secret or data read.
- **What the merge does to production:** no web-platform runtime code changes. The merge starts `web-platform-release.yml` (a normal release and deploy), and the plugin tree copied into that image carries the edited skill and reference Markdown. It would also start a terraform apply, which Phase 1 step 7 skips.
- **Brand-survival threshold:** none
- threshold: none, reason: the only files under `apps/web-platform/infra/` are two test suites; the scripts they test do not change.

## Observability

```yaml
liveness_signal:
  what: the summary line "lint-guard-contract: scanned N plan file(s)" and the bastion suite's "bastion-jump-log: PASS"
  cadence: every CI run of the always-on lint, and every infra-validation run that selects the suite
  alert_target: the required CI checks on the PR
  configured_in: scripts/test-all.sh and .github/workflows/infra-validation.yml
error_reporting:
  destination: CI job log (stderr FAIL lines)
  fail_loud: true
failure_modes:
  - mode: the stub cannot read the signal mask
    detection: it records "unknown", and pipe_ok fails the unmutated row
    alert_route: red infra-validation job
  - mode: a new plan omits the threat model
    detection: lint-guard-contract.py exits 1 with the line to add
    alert_route: deepen-plan 4.11 halts
logs:
  where: GitHub Actions job logs
  retention: the repository's Actions log retention
discoverability_test:
  command: python3 scripts/lint-guard-contract.py
  expected_output: "lint-guard-contract:"
```

## Guard Contract

### Guard 1 — the SIGPIPE record check (`pipe_ok` and its recorder)

**Property.** `pipe_ok` succeeds only when both `journalctl` calls of one emitter run were observed, and neither inherited an ignored SIGPIPE.

**Assembly.** Every `journalctl` call the emitter makes goes through the one PATH-shimmed stub, which appends one record per call to `$FX/journalctl.sigign`. That file is the only input of `pipe_ok`. `pipe_state` turns it into words for `pipe_ok` and for the two state rows, and the existing `both journalctl calls (lookup and read) ran` row counts its lines. Besides the stub, only the synthesized Guard 1 rows write it. `pipe_ok` is used by the direct row and by `row_pipe`, which serves both mutation rows.

The fixture run takes one path through the emitter. A static row therefore reads the emitter's whole text and allows two shielded calls and one error message, no other mention of `journalctl` and no sourced file, so a call on another branch, by absolute path or in a sourced file is red. A second static row compares the recorder's three lines whole. Limit: the mask stands in for the behaviour, so no row proves the real lookup ends early on a large journal.

**Threat model.** Accidental drift. Accepted evasions: a stub line outside the recorder's three that rewrites the record, and a call whose command name is assembled at run time.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `env --default-signal=PIPE` removed from the cursor lookup | RED (existing row), and the state left is `ignored default` |
| 2 | `env --default-signal=PIPE` removed from the journal read | RED (existing row), and the state left is `default ignored` |
| 3 | One clean record only (a lost record; today this passes) | RED |
| 4 | A clean first record, then `0000000000001004` (SIGPIPE ignored together with another signal, so a judge that compares the whole mask is caught) | RED |
| 5 | A clean record, then `unknown` (the recorder could not read the mask) | RED |
| 6 | Three clean records (an unmodelled extra call) | RED |
| 7 | No record file at all (the check's own dispatch: nothing was observed) | RED |
| 8 | The recorder reads `/proc/$$/status` line by line again | RED (static row; by behaviour it shows only under load) |
| 9 | The recorder records a lost mask as clean (in place of `unknown`, or as the start value of `sig`) | RED (static row) |
| 10 | An extra `journalctl` call by absolute path, without the shield, or a file sourced by the emitter | RED (static row) |

Harness rows: two clean records must PASS. Two records with another signal ignored (`0000000000000004`) must also PASS, so a check that rejects every non-zero mask is caught. The two state rows after the mutants go red when a mutant is caught only because a record is missing.

### Guard 2 — the threat-model check in `lint-guard-contract.py`

**Property.** Every guard entry the parser recognises in a plan passed by path states a threat model; a path with no recognised entry, or with more field labels than entries, fails; no recognised entry in a swept plan holds a listed placeholder under a label spelled as in the template.

**Assembly.** All entries come from `split_entries` over every section `extract_sections` returns. The value comes from `field_span`, the reader that Property and Assembly already use; it runs to the next bold label, so text under an empty label is the value. The mode comes from the one place `main` tells explicit paths from the sweep. The templates are the source authors copy, so all three blocks belong to the assembly.

**Threat model.** Accidental drift. Residuals accepted by CTO rulings T2 and T3 (`decision-challenges.md`) and tracked in #14771: a plan that skips deepen-plan 4.11, is edited after it, or is archived before the merge gets no path check; a placeholder worded another way; a stray code fence inside the section; a folded entry with neither label in its plain form. In the sweep a misspelled threat-model label counts as a missing one, which T2 accepts. The lint does not judge whether the model fits; deepen-plan 4.11 Step 4 does.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Explicit path, the first entry has the field and the second does not | RED, message names "Guard 2" and the threat model |
| 2 | The field is `TBD`, once in the sweep and once by explicit path | RED in both modes, message names the threat model |
| 3 | The check deleted (`MUT:threat`) | the fixtures of rows 1 and 2 pass, so the check carries both |
| 4 | One template block loses the field | RED: the suite takes the body of the markdown fence under each of the three `## Guard Contract` headings, asserts there are three, writes each unfenced under a `## Guard Contract` heading into its own scratch plans tree, runs the no-argument sweep on it, and expects `**Threat model.**` in the output of each. Not by explicit path: there a missing field gives the same message, so the row would stay green |
| 5 | A placeholder variant (`**Threat model**: TBD`, `TBD, decide later`, `<...>.`, an empty value) | RED in the sweep, for Assembly too; `MUT:variant` deleted, `TBD, decide later` passes |
| 6 | An entry headed `### Gate 2` inside the section | RED by path only; `MUT:labels` deleted, it passes |
| 7 | `## Guard Contracts` as the section heading | RED by path only; `MUT:nosection` deleted, it passes |
| 8 | The template's three-line Assembly placeholder left unfilled, alone or with prose under it | RED in both modes; `MUT:wrapped` deleted, it passes |
| 9 | The template's three `<...>` matrix rows left unfilled | RED in both modes; `MUT:unfilled` deleted, it passes |

Harness rows that must PASS: explicit path with the field present; sweep with the field missing (TS-1; catches someone making the rule unconditional); a `### Notes` heading in the section, by path; a stated model after a dash; a value on the line after its label; values that only contain or resemble a placeholder (`Todoist ...`, `<plan>.md files ...`, `<50 ms ...`); a fenced sample of the fields.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "make the mutation row `the cursor lookup inherits an ignored SIGPIPE` (`row_pipe`) in apps/web-platform/infra/bastion-jump-log.test.sh deterministic" [brief] | Phase 1 steps 1-4 | mapped |
| 2 | "its stand-in writer keeps writing until it is killed" [brief] | none | descoped — justification: CTO ruling 2026-12-26; measured, it leaves the row flaky, and ask 1 is met without it |
| 3 | "Check whether the sibling row `the journal read inherits an ignored SIGPIPE` uses a different stand-in." [brief] | Research Reconciliation row 3 | mapped |
| 4 | "The unmutated row must stay bounded in time: a writer that ignores SIGPIPE must not hang the suite." [brief] | Research Reconciliation row 4; no waiting loop is added | mapped |
| 5 | "a `**Threat model.**` field in the Guard Contract of plan SKILL.md 2.12 and plan-issue-templates.md, optionally required by scripts/lint-guard-contract.py" [brief] | Phase 2 steps 1-5 | mapped |
| 6 | "the wording \"about 11 evasion shapes, then 8 more P1s\" in plan-sharp-edges.md" [brief] | Phase 2 step 6 | mapped |
| 7 | "`last_updated` in knowledge-base/operations/expenses.md" [brief] | Phase 3 step 3 (already `2026-12-25`; no edit) | mapped |
| 8 | "the ratchet-lane wording in the archived tasks.md 5.4 of spec 20261222-161604-feat-one-shot-14504-factory-runner-heartbeat" [brief] | Phase 3 step 1 | mapped |
| 9 | "the archive path in the 124 -> 125 comment of plugins/soleur/test/preflight-discoverability-test.test.ts" [brief] | Phase 3 step 2 | mapped |
| 10 | "First check on this tree which of the five are still open." [brief] | Research Reconciliation rows 5-6 | mapped |
| 11 | "this PR closes both issues" [brief] | AC9 | mapped |
| 12 | "No terraform apply, no plan against real state, no Hetzner resources and no Doppler secret reads" [brief] | Phase 1 step 7, AC9 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `bastion-jump-log.test.sh`, Phase 1 steps 1-4 | asks 1, 3, 4 | asked |
| `cf-access-deploy-token-rotate.test.sh`, Phase 1 step 5 | — | inferred — justification: the only other test with the same lossy read; one line, same directory, and leaving it keeps a known flake |
| `lint-guard-contract.py`, `lint-guard-contract.test.sh` | ask 5 | asked |
| plan `SKILL.md`, `plan-issue-templates.md` | ask 5 | asked |
| deepen-plan `SKILL.md` | — | inferred — justification: 4.11 restates what the lint rejects and would become false |
| ADR-180 | — | inferred — justification: it lists the required fields and what the lint catches; both lists become incomplete |
| `plan-sharp-edges.md` | ask 6 | asked |
| archived `tasks.md` | ask 8 | asked |
| `preflight-discoverability-test.test.ts` | ask 9 | asked |
| `[skip-web-platform-apply]` line | "No terraform apply" | asked |
| Tracking issue for `memory-backstop.sh` | — | inferred — justification: a found fault that this PR does not fix must stay visible |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `plugins/soleur`, `scripts`, `knowledge-base`
- Planned files: 11 | Estimated changed lines: 150
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — #14555 (`apps/web-platform`) in one PR and #14550 in another. Declined: the brief asks for one PR ("this PR closes both issues"), the diff is about 150 lines, and the two halves share no file.

## Acceptance Criteria

- [x] AC1 `bash apps/web-platform/infra/bastion-jump-log.test.sh` exits 0 and prints `bastion-jump-log: PASS`, with the Guard 1 rows and the two state rows present and `MIN_CASES` equal to 178 plus the rows added (after review: 192, which counts the three catalog rows, run or skipped).
- [x] AC2 With today's `pipe_ok` put back, exactly the one-record and three-record rows fail. With today's recorder line put back, the static row fails (both RED seen before the fix).
- [x] AC3 `git grep -nE 'done *< */proc/[^ ]*status' -- '*.test.sh'` prints nothing (it prints two lines today).
- [x] AC4 `bash scripts/lint-guard-contract.test.sh` exits 0 with the Guard 2 rows, and `EXPECTED_MIN` equals 28 plus the rows added (after review: 79).
- [x] AC5 `python3 scripts/lint-guard-contract.py` exits 0 on the whole tree, and exits 0 when given this plan's path.
- [x] AC6 `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` exits 0, with at least 50 bytes free under the plan ceiling.
- [x] AC7 `grep -c '^\*\*Threat model\.\*\* <' plugins/soleur/skills/plan/references/plan-issue-templates.md` prints 3, and `grep -F '#13665' plugins/soleur/skills/plan/references/plan-sharp-edges.md | grep -cF '**Threat model.**'` prints 1.
- [x] AC8 `git diff --name-only origin/main...HEAD` lists none of `runner-scripts.test.sh`, `runner-apply.sh` and `expenses.md`.
- [x] AC9 The PR body has `Closes #14555`, `Closes #14550` and a line that is exactly `[skip-web-platform-apply]`. It says that the merge starts a release, why no endless writer was built, and that item 3 was already done.
- [ ] AC10 CI's required `test` check and the infra-validation jobs pass on the pushed head.
- [ ] AC11 After the merge, the `apply-web-platform-infra.yml` run for the merge commit shows its apply skipped by the kill switch.

## Test Scenarios

- Given only one of the two records, when `pipe_ok` runs, then it fails.
- Given either SIGPIPE mutant, when it is caught, then only the mutated call's record shows SIGPIPE ignored.
- Given an old plan without the field, when CI sweeps, then the lint passes; when deepen-plan passes that plan by path, then it fails and prints the line to add.

Local runs stay light: the two edited shell suites, `lint-guard-contract.test.sh`, `bun test plugins/soleur/test/review-tier-parity.test.ts`, `bash scripts/markdown-lint.sh` on the edited files, and shellcheck, each under `systemd-run --user --scope -p CPUQuota=200% -p MemoryMax=4G`. CI runs the full battery.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled on both forks (see `decision-challenges.md`), reproduced the lost record on its own (153 of 1500 line-by-line reads, 0 of 1500 single reads), and rated the work small with no production, security or user-data risk. Main risk: the plan skill's byte ceiling, handled in Phase 2 step 3.

No other domain is affected: tests, one lint and internal documents.

## References

- Issues #14555, #14550; PRs #14530, #14561, #13671
- `apps/web-platform/infra/cron-egress-self-heal.test.sh`, `SIGPIPE_PROBE` (precedent)
- `knowledge-base/engineering/architecture/decisions/ADR-180-guard-contract-as-plan-time-deliverable.md`
