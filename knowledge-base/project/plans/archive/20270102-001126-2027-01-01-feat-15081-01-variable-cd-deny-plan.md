---
title: "fix(hooks): deny unresolved-cd-before-destructive instead of asking (Ref #13233)"
date: 2027-01-01
slug: feat-15081-01-variable-cd-deny
branch: feat-one-shot-15081-01-variable-cd-deny
type: fix
lane: single-domain
domain: engineering
priority: p2
brand_survival_threshold: none
requires_cpo_signoff: true
issue: 13233
closes: none
related: ["#13233", "#13614"]
sources:
  - approved retrospective proposal 15081-01-variable-cd-delete-denies-not-asks
---

# fix(hooks): deny unresolved-cd-before-destructive instead of asking (Ref #13233)

## Enhancement Summary

**Deepened on:** 2027-01-01
**Sections enhanced:** 8 (Hook Decision & `emit_fallback`, Precedence Invariants, Test Suite Flip & Extension Audit, Mutation Suite `M10a`–`M10c` + `mk_t9_tree cut` Floor Sync, Documentation & ADR-277 Addendum, Guard Contract, Scope Check, Acceptance Criteria)
**Gates run:** User-Brand Impact (4.6), Observability (4.7), PAT (4.8), UI wireframe (4.9, not triggered), Encryption Posture (4.10, not triggered), Guard Contract (4.11, verified via `scripts/lint-guard-contract.py`), Scope Check (4.12), Task Design (4.13, not triggered), Technical Ruling Gate (`technical-ruling-gate.sh --branch`).

### Key Improvements from Deepening

1. **Exhaustive test-row audit:** enumerated all 26 `run_table` `L` rows and all 4 `rule_row` blocks in `plugins/soleur/test/destructive-command-guard-hook.test.sh` that currently expect `ask` via `unresolved-cd-before-destructive` (covering `cd "$VAR"`, `cd -`, `pushd $VAR`, `cd -- "$VAR"`, `pushd -- "$VAR"`, `popd`, `env -C "$VAR"`, `sudo -D "$VAR"`, `sudo --chd "$VAR"`, `env -C`/`sudo -D` wrapping shells, and relative `env -C` after an unresolved `cd`), plus the exact `rule_row` gap (`rule_row` checks only `permissionDecisionReason`, so explicit `permissionDecision == "deny"` and `systemMessage == permissionDecisionReason` assertions are required).
2. **`emit_fallback` JSON-safety pin on `CD_TAIL`:** adding the `unresolved-cd-before-destructive` branch in `emit_fallback` sends `CD_TAIL` through `emit_fixed deny` (raw JSON printf, no `jq`). Added a `constants:` check on `CD_TAIL` mirroring the existing `DEADLINE_TAIL` ASCII/JSON-safety pin so future edits to `CD_TAIL` cannot emit malformed JSON.
3. **Mutation-suite `mk_t9_tree cut` trap caught at plan time:** adding `M10a`–`M10c` raises `UNION_FLOOR` above `102`; `mk_t9_tree cut` in `destructive-command-guard-mutation.test.sh` hardcodes `selected=104`, which would void the unresolved self-test if `UNION_FLOOR` exceeds `104` without updating the stub's count alongside `UNION_FLOOR` and `MIN_CASES`.
4. **Precedence matrix verified across all four interactions:** keeping `unresolved-cd-before-destructive` at rank 1 (`note 1`) preserves strict outranking by rank-2 `recursive-delete-home`, override by `WALK_FAIL` (`BEST_RANK < 2`), and annotation by `BOUND_NOTE` (`BEST_RANK < 2`), all enforced by new hook rows and CI mutant `M10c`.
5. **`.claude/hooks/README.md` roster wording synced:** `roster_ids()` derives every rule id from hook source and checks its presence on the `destructive-command-guard.sh` row in `.claude/hooks/README.md`; moving `unresolved-cd-before-destructive` from `(asks)` to `(deny)` on that row keeps the roster truthful without changing `_RID_EXPECT`.

## Overview

Approved retrospective proposal `15081-01-variable-cd-delete-denies-not-asks` (`Ref #13233`), governed by the binding CTO ruling of 2027-01-01 recorded in `knowledge-base/project/specs/feat-one-shot-15081-01-variable-cd-deny/decision-challenges.md`.

In `plugins/soleur/hooks/destructive-command-guard.sh` (ADR-277), `unresolved-cd-before-destructive` fires when a recursive `rm` or a force/delete `git push` follows an unresolvable `cd`, `pushd`, `popd`, or wrapper directory option (`env -C`, `sudo -D`, or a chdir wrapper around a shell). Its existing agent tail (`CD_TAIL`) already instructs the agent to repair the command with a literal directory and resend it (`put a literal directory in the cd (not a variable or -) ... and send it again`). Because the hook currently emits `ask`, unattended sessions stall waiting for human approval on a command the agent already knows how to rewrite safely.

This change:

1. Changes `unresolved-cd-before-destructive` unconditionally from `ask` to `deny` at the final §6 decision branch while keeping it at rank 1 (`note 1 unresolved-cd-before-destructive`) so rank-2 `recursive-delete-home`, `WALK_FAIL`, and `BOUND_NOTE` keep their exact precedence (CTO Binding Constraint 1).
2. Adds an `unresolved-cd-before-destructive` arm in `emit_fallback` that emits `emit_fixed deny` with `CD_TAIL` instead of `"Do not retry this command"`, leaving `_CEN_DENY` and all `bound-deadline` census lines untouched (CTO Binding Constraint 2).
3. Amends ADR-277 D1 and D3 (with a dated addendum and updated Residuals), updates the hook header, `plugins/soleur/README.md` (with a new pinned sentence), and `.claude/hooks/README.md` (moving `unresolved-cd-before-destructive` to the `(deny)` list).
4. Updates all affected rows and adds new deny/precedence/fallback/`CD_TAIL`-safety/README-pin assertions in `plugins/soleur/test/destructive-command-guard-hook.test.sh`, and extends `plugins/soleur/test/destructive-command-guard-mutation.test.sh` with mutants `M10a`–`M10c`.
5. Does **not** close `#13233` (`Ref #13233` only); obtains CPO product sign-off (`soleur:product:cpo`) on the amended ADR-277 and README wording before marking the PR ready, and posts a status comment on `#13233` naming `unresolved-cd-before-destructive` closed and residual ask classes still open (CTO Binding Constraint 3).

## Research Reconciliation — Spec vs. Codebase

| Proposal / Issue #13233 claim | Reality on `origin/main` | Plan response |
|---|---|---|
| Issue #13233 proposes (1) resolving same-command literal variable assignments (`S=/abs; cd "$S"`) and (2) denying only when unattended, keeping `ask` interactively | Binding CTO ruling (2027-01-01) scopes approved proposal `15081-01` to changing `unresolved-cd-before-destructive` unconditionally from `ask` to `deny` with existing `CD_TAIL`; no variable-tracking engine and no interactive-vs-unattended fork | Implement the exact unconditional `deny` ruling; use `Ref #13233` (never `Closes #13233`) and post a status comment naming `unresolved-cd-before-destructive` resolved and residual items still open on `#13233`. |
| `rule_row` in `destructive-command-guard-hook.test.sh` tests `unresolved-cd-before-destructive` | `rule_row` checks only `.hookSpecificOutput.permissionDecisionReason` regex, NOT `.permissionDecision` or `.systemMessage` | Add explicit `permissionDecision == "deny"`, `systemMessage == permissionDecisionReason`, and no-`ASK_LEAD`/no-`If you are the agent:` checks alongside the flipped `rule_row` labels. |
| Hook header is read by static assertions (`head -n 200 "$GUARD_HOOK"`) | `SOLEUR_DISABLE_DESTRUCTIVE_GUARD`, `restart`, `settings`/`env`, `updatedInput`, and `User-facing statement:` currently sit at lines 110–174 (26 lines of headroom before line 200) | Keep header edits concise (replace `ask` with `deny` in place and update REASONS wording without pushing any pinned text past line 200). |
| `.claude/hooks/README.md` lists `unresolved-cd-before-destructive` under `(asks)` | `roster_verdict` enforces every rule id in `_RID_EXPECT` appears in backticks on the `destructive-command-guard.sh` row; prose groups them into `(deny)` vs `(asks)` | Move `unresolved-cd-before-destructive` into the `(deny)` group on that row; `_RID_EXPECT` stays unchanged (same 15 rule ids). |
| `destructive-command-guard-mutation.test.sh` `mk_t9_tree cut` stubs `selected=104` against `UNION_FLOOR=102` | Adding `M10a`–`M10c` increases `UNION_FLOOR` past `104`, which would trip `is_green "$UNION_FLOOR"` inside the unresolved meta-copy self-test | Update `UNION_FLOOR`, `MIN_CASES`, and `mk_t9_tree cut`'s canned `cases=`/`passes=`/`selected=` count together. |

## Research Insights

**Premise Validation (Phase 0.6).** Checked 2027-01-01:
- `#13233` is `OPEN` ("fix(hooks): destructive-command-guard asks for approval when nobody can answer") — remains open; this PR uses `Ref #13233`.
- PR `#13614` (`17b2f36693`) is `MERGED` and establishes the exact precedent for amending ADR-277 D3, updating `emit_fallback`, updating `plugins/soleur/README.md` with pinned `_readme_row` assertions, updating `.claude/hooks/README.md`, running CPO product sign-off before marking ready, and posting a status comment on `#13233` without closing it.
- Collision pre-check (`collision-precheck.sh 13233`): `prs=none` (no open PR references `#13233`); one foreign `test-all.sh` process (`pid 459155`) belongs to unrelated worktree `feat-one-shot-15060-store-shallow-push` — no file overlap.
- All target files exist on `origin/main` and in this worktree.
- ADR corpus check: ADR-277 D1 and D3 govern the ask/deny split; D3 was previously amended 2026-12-06 for `bound-deadline` with CPO sign-off, establishing the exact amendment path used here.

**Property List (Phase 0.6b).**
- P1. Every Bash command that matches `unresolved-cd-before-destructive` (via `cd`, `pushd`, `popd`, `env -C`, `sudo -D`, `--chd`/`--chdir`, or a chdir wrapper around a shell) receives `permissionDecision: "deny"` with `systemMessage == permissionDecisionReason`, opening with `This command was NOT run. unresolved-cd-before-destructive: ` (no `ASK_LEAD`, no `If you are the agent:`), carrying `CD_TAIL` (literal-directory repair + `PERSON_TAIL`).
- P2. `unresolved-cd-before-destructive` stays at rank 1 (`note 1`), so rank-2 `recursive-delete-home` outranks it (same record or later record), `WALK_FAIL` overrides it with `bound-deadline`, and `BOUND_NOTE` annotates it when a cap or clock trip stops reading/judging after the match.
- P3. When `jq` cannot build the output (`emit_fallback`) and the matched command carries `"`, `\`, or a control character, `unresolved-cd-before-destructive` stays `deny` (`guard-output-fallback`), carries `CD_TAIL` (never `"Do not retry this command"` and never `"asking instead of allowing"`), and repeats the reason in `systemMessage`.
- P4. `CD_TAIL` stays plain printable ASCII without `` ` ``, `$`, `"`, or `\` so `emit_fixed deny` always emits valid JSON.
- P5. `_CEN_DENY` and all `bound-deadline` census lines stay untouched and green; no other ask rule (`recursive-delete-workdir`, `infra-destroy`, `default-branch-force-push`, `unparsed-wrapper`, `wrapper-depth`, `bound`, `command-not-parsed`, `envelope-unreadable`, `lexer-empty`, degraded scans) changes decision.
- P6. Hook header, ADR-277 (D1, D3, addendum, Residuals), `plugins/soleur/README.md` (with pinned `_readme_row`), and `.claude/hooks/README.md` accurately state the `deny` behavior and pass CPO product sign-off before the PR is marked ready.
- P7. CI mutation suite (`destructive-command-guard-mutation.test.sh`) kills regressions in the §6 decision branch (`M10a`), `emit_fallback` `CD_TAIL` arm (`M10b`), and rank-1 precedence (`M10c`).

**Cut List (Phase 0.6b).**
- Same-command literal variable resolution (`S=/abs; cd "$S" && rm -rf sub`) → not in proposal `15081-01`; explicitly excluded by CTO ruling (stays open on `#13233`).
- Interactive-vs-unattended detection fork → cut by CTO ruling (unconditional `deny` with existing `CD_TAIL` is simpler and gives the agent an immediate self-repair path in both modes).
- New rule id for `unresolved-cd-before-destructive` → cut; rule id already exists and stays in `_RID_EXPECT` unchanged.
- Modifying `_CEN_DENY` or census regexes → cut by CTO Binding Constraint 2 (`_CEN_DENY` scopes strictly to `bound-deadline` / `deny_deadline`).
- Editing `scripts/verify-agent-security-slice1.sh`, `plugins/soleur/hooks/lib/shell-argv.pl`, or web-platform parity tests → checked via grep; none assert `ask` for `unresolved-cd-before-destructive` (`verify-agent-security-slice1.sh` probes `ls`, `terraform destroy`, and `rm -rf ~`; `destroy-ask-hook-parity.test.ts` probes hosted destroy families).

**Relevant code (content anchors).**
- `plugins/soleur/hooks/destructive-command-guard.sh`:
  - Header WHAT IT DECIDES bullet (`ask   an unresolvable \`cd\`/\`pushd\`...`), chdir-wrapper note (`a later recursive delete asks`), REASONS (`an unresolvable cd says put a literal directory in the cd`).
  - `CD_TAIL` definition (`CD_TAIL="${AMARK} If this is a command you meant to run, put a literal directory in the cd...`).
  - `emit_fallback`: `if [[ "$1" == deny && "$fid" == bound-deadline ]]; then` / `elif [[ "$1" == deny ]]; then` — insert `elif [[ "$1" == deny && "$fid" == unresolved-cd-before-destructive ]]; then` immediately after the `bound-deadline` arm.
  - `rule_rm`: `if (( UNRES )); then note 1 unresolved-cd-before-destructive; fi` (keep rank 1 unchanged).
  - `rule_git`: `if (( UNRES )); then note 1 unresolved-cd-before-destructive; return 0; fi` (keep rank 1 unchanged).
  - `decide_walk`: `WCD_RUNNER=1` comment (`over-ask, never an under-ask` -> update comment to `over-deny, never an under-deny`).
  - §6 final decision block:
    `if (( BEST_RANK == 2 )) || [[ "$BEST_RULE" == unresolved-cd-before-destructive ]]; then emit deny "$REASON"; else emit ask "$REASON"; fi`
- `plugins/soleur/test/destructive-command-guard-hook.test.sh`:
  - `README_SENT_*` definitions and `_readme_row` calls.
  - `constants:` `DEADLINE_TAIL` ASCII check -> add symmetric `CD_TAIL` ASCII check.
  - `_CEN_DENY` / `census_verdict` (untouched).
  - 26 `L` rows in `run_table` that currently assert `@@ ask @@` for unresolved `cd`/`pushd`/`popd`/wrapper-chdir cases.
  - 4 `rule_row` blocks (`unresolved-cd-before-destructive`) plus follow-up `jqchk` assertions.
  - `output fallback:` section (`JS="PATH=$WORK/shim-jqnc:$PATH"`).
  - `MIN_CASES=1355` floor directly above its `if`.
- `plugins/soleur/test/destructive-command-guard-mutation.test.sh`:
  - `M_IDS`, `mut_M10a`..`mut_M10c`, `mdef` arms, `UNION_FLOOR=102`, `mk_t9_tree cut` (`cases=`/`passes=`/`selected=`), `MIN_CASES=61`.
- `plugins/soleur/README.md`: `## Destructive-Command Guard` section (lines around `bound-deadline` paragraph).
- `.claude/hooks/README.md`: `destructive-command-guard.sh` roster table row.
- `knowledge-base/engineering/architecture/decisions/ADR-277-plugin-destructive-command-guard.md`: D1, D3, Residuals, Post-review hardening, new dated addendum `## Addendum 2027-01-01 — unresolved-cd-before-destructive denies: amends D1 and D3`.

**Institutional learnings applied.**
- `2026-10-08-a-fix-that-covers-the-instance-and-a-cap-that-asks-about-what-it-never-expands.md` (sweep every consumer and every test row that matches the changed branch).
- `2026-12-07-a-shape-row-anchored-on-the-effect-cannot-see-its-guard-disabled.md` (assert both decision AND rule id AND tail/systemMessage, not just a single symptom).
- `2026-12-16-guard-census-syntactic-shape-envelope-and-fixture-discrimination.md` (keep `_CEN_DENY` strictly scoped; do not loosen census regexes).
- `2026-07-19-a-self-graded-mutation-battery-went-vacuous-twice-in-one-pr-and-the-two-producer-count-that-fixed-it.md` (every new mutant has a landing proof, well-formedness check, selected-row floor, and designed detector).

**Conventions.** `cq-write-failing-tests-before`, `cq-test-fixtures-synthesized-only`, `cq-cite-content-anchor-not-line-number`, bash 3.2 portability (`BASH4_RE` count = 0), no `eval`, `semver:patch` label on plugin PR.

## Open Code-Review Overlap

None (queried `gh issue list --label code-review --state open --limit 200` on 2027-01-01 across all 6 planned files; 0 matches).

## Files to Edit

- `plugins/soleur/hooks/destructive-command-guard.sh` — §6 final decision branch (`BEST_RANK == 2` or `BEST_RULE == unresolved-cd-before-destructive` emits `deny`), `emit_fallback` `unresolved-cd-before-destructive` arm using `emit_fixed deny` with `CD_TAIL`, header and inline comments.
- `plugins/soleur/test/destructive-command-guard-hook.test.sh` — flip the 26 `run_table` `L` rows and 4 `rule_row` labels from `ask` to `deny`; add `deny` + `systemMessage` + no-`ASK_LEAD` checks on `unresolved-cd-before-destructive`; add rank-1 precedence rows (rank-2 `recursive-delete-home` same-record and later-record, `WALK_FAIL`, `BOUND_NOTE` via `TRIP_AT_REC=2`); add `emit_fallback` rows for `unresolved-cd-before-destructive` (plain and quote-bearing command with `CD_TAIL` and no `"Do not retry"`); add `constants:` `CD_TAIL` ASCII/JSON-safety pin; add `README_SENT_UNRES_CD` `_readme_row` pin; raise `MIN_CASES`.
- `plugins/soleur/test/destructive-command-guard-mutation.test.sh` — add `M10a` (§6 decision branch), `M10b` (`emit_fallback` `CD_TAIL` arm), `M10c` (rank-1 `note 1` -> `note 2` precedence mutant); update `M_IDS`, `UNION_FLOOR`, `mk_t9_tree cut` stub counts, and `MIN_CASES`.
- `plugins/soleur/README.md` — add the single-line `unresolved-cd-before-destructive` refusal paragraph in `## Destructive-Command Guard` (subject to CPO sign-off before marking ready).
- `.claude/hooks/README.md` — move `unresolved-cd-before-destructive` from `(asks)` to `(deny)` on the `destructive-command-guard.sh` roster row.
- `knowledge-base/engineering/architecture/decisions/ADR-277-plugin-destructive-command-guard.md` — add inline `Amended 2027-01-01` notes to D1 and D3, update Residuals (note `unresolved-cd-before-destructive` is now a `deny` and no longer stalls unattended runs under `#13233`; update the chdir-wrapper-around-shell note from over-ask to over-deny), and append `## Addendum 2027-01-01 — unresolved-cd-before-destructive denies: amends D1 and D3`.

## Files to Create

None.

Checked and not edited: `plugins/soleur/hooks/lib/shell-argv.pl`, `scripts/verify-agent-security-slice1.sh`, `apps/web-platform/test/plugin-pretooluse-hooks-web-parity.test.ts`, `apps/web-platform/test/destroy-ask-hook-parity.test.ts`.

## Implementation Phases

### Phase 0 — Baseline

0.1 Run `bash plugins/soleur/test/destructive-command-guard-hook.test.sh` and `bash plugins/soleur/test/destructive-command-guard-mutation.test.sh` on the unchanged tree (or record baseline wall time and `MIN_CASES` counts: `1355` hook / `61` mutation) for comparison after Phase 2.

### Phase 1 — RED: Failing Tests First (`cq-write-failing-tests-before`)

Edit ONLY `plugins/soleur/test/destructive-command-guard-hook.test.sh`; run a targeted subset (`DCG_ALLOW_REDUCED=1 DCG_ROWS=...`) to verify the new and flipped assertions fail against the unchanged hook for the exact expected reason (`want=deny got=ask`, missing `CD_TAIL` on fallback, missing README sentence), and commit as the RED commit before touching the hook.

1.1 **Flip the 26 `run_table` `L` rows from `ask` to `deny`** (update labels that say `asks` -> `denies` and `over-ask` -> `over-deny`):
- `an unresolvable cd, then a recursive rm` (`cd "$UNKNOWN_DIR" && rm -rf build`)
- `cd - then a recursive rm` (`cd - && rm -rf build`)
- `an unresolvable pushd, then a recursive rm` (`pushd $UNKNOWN_DIR && rm -rf out`)
- `an unresolvable cd, then a force push` (`cd "$UNKNOWN_DIR" && git push --force origin feature`)
- `cd - then a force push` (`cd - && git push -f`)
- `wrapper abbreviation: an unresolvable sudo --chd directory before a recursive rm denies` (`sudo --chd "$UNKNOWN_DIR" rm -rf build`)
- `wrapper chdir: an unresolvable env -C directory before a recursive rm denies` (`env -C "$UNKNOWN_DIR" rm -rf build`)
- `wrapper chdir: an unresolvable sudo -D directory before a force push denies` (`sudo -D "$UNKNOWN_DIR" git push --force origin feature`)
- 12 `wrapper chdir around a shell:` rows (`env -C ~ bash -c 'rm -rf ./*'`, `sudo -D ~ sh -c 'rm -rf *'`, `env -C ~ eval 'rm -rf *'`, `env --chdir=~ zsh -c 'rm -rf *'`, behind `sudo`/`nice`/`timeout`/`command`/`env`/`nohup`/`busybox`, and `env -C /tmp bash -c 'rm -rf ./x'`)
- `wrapper chdir: a RELATIVE env -C after an unresolvable cd stays unresolved and denies` (`cd "$UNKNOWN_DIR" && env -C sub rm -rf ./x`)
- `wrapper chdir: the known directory is for the wrapped command only (the next rm is still after the unresolvable cd and denies)` (`cd "$UNKNOWN_DIR" && env -C /tmp true; rm -rf ./x`)
- `state: cd -- "$X" is an unresolved cd, then rm -rf *` (`cd -- "$UNKNOWN_DIR" && rm -rf *`)
- `state: pushd -- "$X" is an unresolved pushd, then rm -rf out` (`pushd -- "$UNKNOWN_DIR" && rm -rf out`)
- `member: popd && rm -rf build (the directory popd returns to is unknown)` (`popd && rm -rf build`)
- `member: popd; rm -rf build` (`popd; rm -rf build`)

1.2 **Update the 4 `rule_row` blocks for `unresolved-cd-before-destructive`** (labels `asks` -> `denies`) and add `jqchk` assertions verifying:
- `.hookSpecificOutput.permissionDecision == "deny"`
- `.systemMessage == .hookSpecificOutput.permissionDecisionReason`
- `.hookSpecificOutput.permissionDecisionReason | startswith("This command was NOT run. unresolved-cd-before-destructive: ")`
- `.hookSpecificOutput.permissionDecisionReason | (contains("is asking you") | not) and (contains("If you are the agent") | not)`
- Existing `CD_TAIL` assertions (`literal directory in the cd`, `inside the inner command`, no `rephrase it to get around`, `SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1`, issues URL) stay intact.

1.3 **Add rank-1 precedence rows (`unresolved-cd precedence:` — designed detector for `M10c`):**
- Same-record rank-2 outranks rank-1: `cd "$UNKNOWN_DIR" && rm -rf ~` -> `deny`, rule id `recursive-delete-home`, carries `"Do not retry this command"`, does NOT carry `"literal directory in the cd"`.
- Later-record rank-2 outranks rank-1: `cd "$UNKNOWN_DIR" && rm -rf build; rm -rf ~` -> `deny`, rule id `recursive-delete-home` (proves main loop did not `break` early on rank-1 `unresolved-cd-before-destructive`).
- `WALK_FAIL` overrides rank-1: `cd "$UNKNOWN_DIR" && rm -rf $TREE/build` with `$_PWD_FAIL` -> `deny`, rule id `bound-deadline` with `"a path in it could not be resolved: a check process failed"` (not `unresolved-cd-before-destructive`).
- `BOUND_NOTE` annotates rank-1: `cd "$UNKNOWN_DIR" && rm -rf build; echo "a"` with `SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD=2` -> `deny`, rule id `unresolved-cd-before-destructive`, carries `"stopped checking the rest of this command because it ran out of time"`, carries `SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD is set`, carries `CD_TAIL`, and `systemMessage == permissionDecisionReason`.

1.4 **Add `emit_fallback` rows (`output fallback:.*unresolved-cd` — designed detector for `M10b`):**
- Plain command under `$JS`: `cd "$UNKNOWN_DIR" && rm -rf build` -> `deny`, starts with `This command was NOT run. unresolved-cd-before-destructive: `, `systemMessage == permissionDecisionReason`, carries `CD_TAIL`.
- Quote-bearing command under `$JS`: `cd "$UNKNOWN_DIR" && rm -rf 'x"y'` -> `deny`, starts with `This command was NOT run. guard-output-fallback: `, contains `unresolved-cd-before-destructive`, contains `literal directory in the cd`, does NOT contain `Do not retry`, does NOT contain `asking instead of allowing`, `systemMessage == permissionDecisionReason`, no doubled spaces.

1.5 **Add `constants:` `CD_TAIL` JSON-safety pin** directly below the `DEADLINE_TAIL` constants check:
- Exactly one `^CD_TAIL=` line, matching `CD_TAIL="${AMARK}*${PERSON_TAIL}"`, plain printable ASCII (`^[ -~]*$`) with no `` ` ``, `$`, `"`, or `\`.

1.6 **Add `README_SENT_UNRES_CD` and `_readme_row`** pinning the new single-line sentence in `plugins/soleur/README.md`:
- `README_SENT_UNRES_CD='It also refuses a recursive delete or a force or delete push that follows an unresolvable `cd`, `pushd`, `popd`, or wrapper directory option (`env -C`, `sudo -D`) (rule id `unresolved-cd-before-destructive`): the command was not run, and the agent is told to put a literal directory in the `cd` (or move the `cd` inside `sh -c`) and send it again.'`

1.7 **Raise `MIN_CASES`** by the exact count of newly added `chk` calls (measured from the full green run).

### Phase 2 — GREEN: Hook Implementation & Mutation Suite Extension

2.1 **Edit `plugins/soleur/hooks/destructive-command-guard.sh`:**
- **§6 final decision block** (CTO Binding Constraint 1):
  ```bash
  if (( BEST_RANK == 2 )) || [[ "$BEST_RULE" == unresolved-cd-before-destructive ]]; then emit deny "$REASON"; else emit ask "$REASON"; fi
  ```
  Keep `note 1 unresolved-cd-before-destructive` at rank 1 in both `rule_rm` and `rule_git`.
- **`emit_fallback`** (CTO Binding Constraint 2), directly after the `bound-deadline` branch:
  ```bash
      elif [[ "$1" == deny && "$fid" == unresolved-cd-before-destructive ]]; then
        # an unresolvable cd is repaired with a literal directory: keep CD_TAIL, never "Do not retry"
        emit_fixed deny "guard-output-fallback: the destructive-command guard matched rule unresolved-cd-before-destructive and blocked this command, but jq could not build the full message that quotes it.${CD_TAIL}"
  ```
  Leave the `bound-deadline` branch and all `_CEN_DENY` lines completely untouched.
- **Header & comments:**
  - Under `WHAT IT DECIDES`: change `ask   an unresolvable \`cd\`/\`pushd\`...` to `deny  an unresolvable \`cd\`/\`pushd\`...` (note it denies with the literal-directory repair tail while staying behind rank-2 `recursive-delete-home`, `WALK_FAIL`, and `BOUND_NOTE`).
  - Under chdir-wrapper prose and `decide_walk`: update `a later recursive delete asks` -> `a later recursive delete denies` and `over-ask, never an under-ask` -> `over-deny, never an under-deny`.
  - Under `REASONS`: note `unresolved-cd-before-destructive` (a deny) says to put a literal directory in the `cd`.
  - Verify all pinned header strings (`SOLEUR_DISABLE_DESTRUCTIVE_GUARD`, `restart`, `settings`/`env`, `updatedInput`, `User-facing statement:`) remain within the first 200 lines.

2.2 **Extend `plugins/soleur/test/destructive-command-guard-mutation.test.sh`:**
- Append `M10a M10b M10c` to `M_IDS`:
  - `mut_M10a`: replaces `if (( BEST_RANK == 2 )) || [[ "$BEST_RULE" == unresolved-cd-before-destructive ]]; then emit deny "$REASON"; else emit ask "$REASON"; fi` with `if (( BEST_RANK == 2 )); then emit deny "$REASON"; else emit ask "$REASON"; fi` (count 1).
    - `M_ROWS`: `^(an unresolvable (cd|pushd), then a (recursive rm|force push)|cd - then a (recursive rm|force push)|rule id:.*unresolved-cd)`
    - `M_DETECT`: `an unresolvable (cd|pushd), then|cd - then a (recursive rm|force push)|rule id:.*unresolved-cd`
  - `mut_M10b`: replaces `elif [[ "$1" == deny && "$fid" == unresolved-cd-before-destructive ]]; then` with `elif [[ "$1" == deny && "$fid" == __mut_disabled__ ]]; then` (count 1).
    - `M_ROWS`: `^output fallback:.*unresolved-cd`
    - `M_DETECT`: `output fallback:.*unresolved-cd`
  - `mut_M10c`: replaces `if (( UNRES )); then note 1 unresolved-cd-before-destructive; fi` with `if (( UNRES )); then note 2 unresolved-cd-before-destructive; fi` (count 1).
    - `M_ROWS`: `^unresolved-cd precedence:`
    - `M_DETECT`: `unresolved-cd precedence:`
- Update `UNION_FLOOR` to the measured union selected-row count (and bump `mk_t9_tree cut`'s canned `cases=`/`passes=`/`selected=` to match or exceed `UNION_FLOOR`).
- Update `MIN_CASES` from `61` to `70` (+9 checks: 3 mutants × 3 checks each).

2.3 **Run full verification:**
- `bash plugins/soleur/test/destructive-command-guard-hook.test.sh` (full gate, no `DCG_ROWS`)
- `bash plugins/soleur/test/destructive-command-guard-mutation.test.sh`
- `bash plugins/soleur/test/shell-argv-parity.test.sh`
- `bash scripts/verify-agent-security-slice1.test.sh`
- `shellcheck plugins/soleur/hooks/destructive-command-guard.sh plugins/soleur/test/destructive-command-guard-hook.test.sh plugins/soleur/test/destructive-command-guard-mutation.test.sh`

### Phase 3 — Documentation, ADR-277 Addendum, CPO Sign-Off, and Ship Follow-Through

3.1 **Edit `plugins/soleur/README.md`:** add the pinned `README_SENT_UNRES_CD` paragraph in `## Destructive-Command Guard` directly after the `bound-deadline` refusal paragraphs.

3.2 **Edit `.claude/hooks/README.md`:** move `` `unresolved-cd-before-destructive` `` from the `(asks)` list to the `(deny)` list on the `destructive-command-guard.sh` row (`recursive-delete-home`, `unresolved-cd-before-destructive` (deny), ...), keeping every rule id in backticks and preserving the quoted `DEADLINE_TAIL` text verbatim.

3.3 **Edit `knowledge-base/engineering/architecture/decisions/ADR-277-plugin-destructive-command-guard.md`:**
- Add inline `Amended 2027-01-01` note under **D1** (moving unresolvable `cd`/`pushd`/`popd`/wrapper-chdir before recursive `rm` or force/delete `git push` from `ask` to `deny`).
- Add inline `Amended 2027-01-01` note under **D3** (recording `unresolved-cd-before-destructive` as the third `deny` class alongside `recursive-delete-home` and `bound-deadline`, with rank-1 precedence and `CD_TAIL` on both direct and `emit_fallback` paths, and CPO sign-off citation).
- Update **Residuals**:
  - Update the chdir-wrapper-around-shell bullet (`env -C /tmp bash -c 'rm -rf ./x'` denies; over-deny, never under-deny).
  - Update the `#13233` "What still stalls an unattended run" bullet to state `unresolved-cd-before-destructive` is now a `deny` (closed as an unattended-stall source) while cap trips, rank-1 matches + clock trips, degraded scans, and the remaining ask classes (`recursive-delete-workdir`, `infra-destroy`, `default-branch-force-push`, `unparsed-wrapper`, `wrapper-depth`, `command-not-parsed`, `envelope-unreadable`, `lexer-empty`) stay open under `#13233`.
- Append `## Addendum 2027-01-01 — unresolved-cd-before-destructive denies: amends D1 and D3` documenting: Why, Decision, Precedence (rank-1 preservation vs `recursive-delete-home`, `WALK_FAIL`, `BOUND_NOTE`), `emit_fallback` `CD_TAIL` preservation, Rejected alternatives (rank-2 bump; interactive-vs-unattended split; same-command variable tracking left open on `#13233`), Mutation matrix (`M10a`–`M10c` in CI), and Sign-off (CTO ruling 2027-01-01 + CPO product sign-off).

3.4 **Run `bash scripts/markdown-lint.sh`** on the edited markdown files (`plugins/soleur/README.md`, `.claude/hooks/README.md`, `ADR-277-plugin-destructive-command-guard.md`).

3.5 **Obtain CPO product sign-off (`soleur:product:cpo`)** on the amended ADR-277 D1/D3 + `plugins/soleur/README.md` wording before marking the PR ready (CTO Binding Constraint 3; record the CPO sign-off verdict and date in `decision-challenges.md` and ADR-277 Addendum).

3.6 **Ship-phase `#13233` status comment:** PR body uses `Ref #13233` (NEVER `Closes #13233`), sets `semver:patch`, and posts a status comment on `#13233` stating that `unresolved-cd-before-destructive` is now a `deny` with `CD_TAIL` (closing that unattended-stall class) while same-command literal variable resolution and the remaining ask classes (`recursive-delete-workdir`, `infra-destroy`, `default-branch-force-push`, `unparsed-wrapper`, `wrapper-depth`, `bound`, `command-not-parsed`, `envelope-unreadable`, `lexer-empty`, degraded scans) remain open on `#13233`.

## Guard Contract

### Guard 1 — `unresolved-cd-before-destructive` denies with `CD_TAIL` while preserving rank-2, `WALK_FAIL`, and `BOUND_NOTE` precedence

**Property.** Every Bash tool call matching `unresolved-cd-before-destructive` receives `permissionDecision: "deny"` (with matching `systemMessage` and `CD_TAIL` on both the normal `emit` path and `emit_fallback`) while remaining at rank 1 so rank-2 `recursive-delete-home`, `WALK_FAIL`, and `BOUND_NOTE` outrank or annotate it identically to other rank-1 rules.

**Assembly.** Structural chokepoints across the guard pipeline: (1) emission sites `rule_rm` and `rule_git` both record `note 1 unresolved-cd-before-destructive` into the shared `REC_RANK`/`BEST_RANK` accumulator; (2) the single final §6 decision chokepoint (`if (( BEST_RANK == 2 )) || [[ "$BEST_RULE" == unresolved-cd-before-destructive ]]; then emit deny "$REASON"; else emit ask "$REASON"; fi`) routes it to `emit deny` after `WALK_FAIL` (`BEST_RANK < 2`) and `BOUND_NOTE` (`BEST_RANK < 2`) have already run; (3) `emit_fallback` intercepts `deny` + `unresolved-cd-before-destructive` before the generic `deny` fallback so `CD_TAIL` survives `jq` failure; (4) `destructive-command-guard-hook.test.sh` enforces the `CD_TAIL` JSON-safety pin, the `_RID_EXPECT` roster, the `README_SENT_UNRES_CD` pin, and `_CEN_DENY` isolation; and (5) `destructive-command-guard-mutation.test.sh` runs `M10a`–`M10c` in CI with landing proof, syntax check, and designed detectors.

**Threat model.** Accidental drift (reverting the §6 branch to `ask`, dropping the `emit_fallback` `CD_TAIL` arm, bumping `note 1` to `note 2` and breaking rank-2/`WALK_FAIL`/`BOUND_NOTE` precedence, or introducing a JSON-breaking character into `CD_TAIL`). Residuals accepted by design: `unresolved-cd-before-destructive` remains a seatbelt, not a security boundary (ADR-277 D2/D5); an earlier rank-1 match (`terraform destroy; cd "$UNKNOWN_DIR" && rm -rf build`) still wins first-match-wins at rank 1 (`ask` `infra-destroy`); and same-command literal variable resolution remains open under `#13233` (CTO ruling 2027-01-01).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `M10a`: drop `\|\| [[ "$BEST_RULE" == unresolved-cd-before-destructive ]]` from §6 so `unresolved-cd-before-destructive` reverts to `ask` | RED |
| 2 | `M10b`: disable the `unresolved-cd-before-destructive` branch in `emit_fallback` so quote-bearing commands fall through to generic `deny` (`"Do not retry this command"`) | RED |
| 3 | `M10c`: change `note 1 unresolved-cd-before-destructive` to `note 2` in `rule_rm` so it blocks rank-2 `recursive-delete-home`, `WALK_FAIL`, and `BOUND_NOTE` | RED |
| 4 | Insert a double quote into `CD_TAIL` so `emit_fixed deny` would produce malformed JSON on `emit_fallback` | RED |
| 5 | Remove `README_SENT_UNRES_CD` from `plugins/soleur/README.md` or duplicate it / hide it in a comment | RED |

## User-Brand Impact

- **If this lands broken, the user experiences:** either an unresolved `cd` before a destructive command continues to stall unattended sessions on an `ask` prompt, or a broken §6 branch/fallback emits invalid JSON (treated by the harness as an implicit allow) or masks a real `recursive-delete-home` / `WALK_FAIL` deny.
- **If this leaks, the user's workflow is exposed via:** no new secret, credential, network, or data surface is introduced; redaction (`redact_word`) runs identically before composing `BEST_QUOTE` for both `ask` and `deny`, and `emit_fallback` never quotes the raw command when escaping fails.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Narrow tightening of one existing local plugin guard rule from `ask` to `deny` using its existing `CD_TAIL` self-repair wording, touching no hosted runtime, auth, payment, legal, or sensitive path (`SENSITIVE_PATH_RE`), with CPO product sign-off gating PR readiness on the amended ADR-277/README text.

## Observability

```yaml
liveness_signal:
  what: "PreToolUse hook stdout JSON decision (`permissionDecision: deny`, `systemMessage`) persisted by Claude Code as `hook_success` transcript rows"
  cadence: "per Bash tool call matching unresolved-cd-before-destructive"
  alert_target: "calling agent (via permissionDecisionReason with CD_TAIL repair) and operator (via systemMessage and transcript)"
  configured_in: "plugins/soleur/hooks/hooks.json and plugins/soleur/hooks/destructive-command-guard.sh"

error_reporting:
  destination: "local harness transcript (`hook_success` stdout/stderr/exitCode); zero remote telemetry (ADR-277 D10 / Observability layer 7)"
  fail_loud: "when jq fails to format JSON, emit_fallback prints valid fixed JSON deny under guard-output-fallback with CD_TAIL and matching systemMessage"

failure_modes:
  - mode: "unresolved-cd-before-destructive silently reverts to ask or drops CD_TAIL on fallback"
    detection: "CI hook suite (`destructive-command-guard-hook.test.sh`) and mutation suite (`destructive-command-guard-mutation.test.sh` M10a-M10c)"
    alert_route: "GitHub Actions CI failure blocking merge"
  - mode: "CD_TAIL edit introduces JSON-breaking character into emit_fixed path"
    detection: "static constants check on CD_TAIL in `destructive-command-guard-hook.test.sh` plus `jqchk` on `output fallback` rows"
    alert_route: "GitHub Actions CI failure blocking merge"

logs:
  where: "local Claude Code session transcript JSONL (`hook_success` attachments on the customer machine)"
  retention: "governed by local Claude Code session transcript retention (Soleur stores nothing off-machine)"

discoverability_test:
  command: printf '%s\n' '{"tool_name":"Bash","tool_input":{"command":"cd \"$UNKNOWN_DIR\" && rm -rf build"},"cwd":"/tmp"}' | bash plugins/soleur/hooks/destructive-command-guard.sh | jq -r '.hookSpecificOutput.permissionDecision'
  expected_output: "deny"
```

## Domain Review

**Domains relevant:** engineering, product (CPO sign-off on amended ADR-277/README wording)

### Engineering

**Status:** reviewed (binding CTO ruling obtained 2027-01-01)
**Assessment:** CTO ruled unconditional `ask` -> `deny` for `unresolved-cd-before-destructive` with three binding constraints: (1) preserve rank 1 (`note 1`) and branch at §6; (2) add `emit_fallback` `CD_TAIL` arm leaving `_CEN_DENY` untouched; (3) `Ref #13233` + status comment + CPO sign-off before ready.

### Product (`requires_cpo_signoff: true`)

**Status:** pending CPO sign-off before marking PR ready (required by CTO Binding Constraint 3, matching PR #13614)
**Assessment:** Amending ADR-277 D1/D3 and adding the user-facing refusal sentence in `plugins/soleur/README.md` changes a human-prompt (`ask`) rule to an automatic refusal (`deny`) with self-repair instructions. Interactive users can no longer click Approve on an unresolved `cd` before a destructive command; instead, the agent rewrites the command with a literal directory, or the person runs it in their own terminal. CPO sign-off verifies the README and ADR-277 wording accurately explain this behavior before `gh pr ready`.

No marketing, legal, sales, finance, operations, or support implications: local CLI plugin hook only, no UI, no external vendor, no data processing change.

## Risks & Mitigations

### Precedent-Diff against PR #13614 (`bound-deadline` deny)

| Dimension | PR #13614 (`bound-deadline`) | This PR (`unresolved-cd-before-destructive`) |
|---|---|---|
| Decision routing | `deny_deadline` via `checked_emit deny` inside `BEST_RANK == 0` | §6 branch `(( BEST_RANK == 2 )) \|\| [[ "$BEST_RULE" == unresolved-cd-before-destructive ]]` via `emit deny` |
| Rank / precedence | Fires only when `BEST_RANK == 0` (or `WALK_FAIL && BEST_RANK < 2`) | Stays at rank 1 (`note 1`), so rank-2 `recursive-delete-home`, `WALK_FAIL`, and `BOUND_NOTE` outrank/annotate it |
| `emit_fallback` arm | `if [[ "$1" == deny && "$fid" == bound-deadline ]]` -> `emit_fixed deny` with `DEADLINE_TAIL` | `elif [[ "$1" == deny && "$fid" == unresolved-cd-before-destructive ]]` -> `emit_fixed deny` with `CD_TAIL` |
| Census (`_CEN_DENY`) | Added `_CEN_DENY` for `bound-deadline` / `deny_deadline` | Left completely untouched (CTO Binding Constraint 2) |
| Tail JSON-safety pin | `constants:` check on `DEADLINE_TAIL` | Mirror `constants:` check on `CD_TAIL` |
| README pin | `README_SENT_DEADLINE` + `_readme_row` | `README_SENT_UNRES_CD` + `_readme_row` |
| Issue handling | `Ref #13233` + ship comment, no `Closes` | `Ref #13233` + ship comment, no `Closes` |
| Sign-off gate | CTO rulings + CPO sign-off before ready | CTO ruling (2027-01-01) + CPO sign-off before ready |

### Other Risks

- **Header line-200 pin shift:** Adding lines to the top of `destructive-command-guard.sh` could push `SOLEUR_DISABLE_DESTRUCTIVE_GUARD` / `settings` past line 200 (`head -n 200`). Mitigation: edit existing lines in place; verified by the header static assertions in `destructive-command-guard-hook.test.sh`.
- **Mutation suite `mk_t9_tree cut` stub floor drift:** Raising `UNION_FLOOR` above `104` without updating `mk_t9_tree cut` breaks the unresolved self-test. Mitigation: update both together and run `destructive-command-guard-mutation.test.sh` end to end.
- **Interactive user surprise:** A person running interactively can no longer approve `cd "$VAR" && rm -rf build` at a prompt. Mitigation: `systemMessage` carries the full `CD_TAIL` + `PERSON_TAIL` (own terminal + kill switch + issues URL), README documents it, and CPO signs off before ready.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[brief] change `unresolved-cd-before-destructive` in `plugins/soleur/hooks/destructive-command-guard.sh` from `ask` to `deny` with the existing `CD_TAIL` repair text" | Phase 2.1 (§6 branch + `emit_fallback` arm) | mapped |
| 2 | "[brief] amend ADR-277 D1/D3, hook header, and `plugins/soleur/README.md`" | Phase 2.1 (header), Phase 3.1 (`plugins/soleur/README.md`), Phase 3.3 (`ADR-277`) | mapped |
| 3 | "[brief] update/extend `plugins/soleur/test/destructive-command-guard-hook.test.sh` and `plugins/soleur/test/destructive-command-guard-mutation.test.sh`" | Phase 1 (1.1–1.7), Phase 2.2 (`M10a`–`M10c`) | mapped |
| 4 | "[CTO ruling] Keep `unresolved-cd-before-destructive` at rank 1 (`note 1 unresolved-cd-before-destructive`) and branch at the final decision block" | Phase 2.1, Phase 1.3, Phase 2.2 (`M10c`) | mapped |
| 5 | "[CTO ruling] Add an `unresolved-cd-before-destructive` arm in `emit_fallback` emitting `emit_fixed deny` with `CD_TAIL` instead of \"Do not retry this command\", leaving `_CEN_DENY` / `bound-deadline` census lines untouched" | Phase 2.1, Phase 1.4, Phase 1.5, Phase 2.2 (`M10b`) | mapped |
| 6 | "[CTO ruling] Do NOT close `#13233` — use `Ref #13233` and post a status comment on `#13233` naming `unresolved-cd-before-destructive` closed and residual ask classes still open. Obtain CPO product sign-off (`soleur:product:cpo`) on the amended ADR-277/README wording before marking ready" | Phase 3.5, Phase 3.6, Acceptance Criteria | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `plugins/soleur/hooks/destructive-command-guard.sh` | asks 1, 2, 4, 5 | asked |
| `plugins/soleur/test/destructive-command-guard-hook.test.sh` | asks 3, 4, 5 | asked |
| `plugins/soleur/test/destructive-command-guard-mutation.test.sh` | asks 3, 4, 5 | asked |
| `plugins/soleur/README.md` | asks 2, 6 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-277-plugin-destructive-command-guard.md` | asks 2, 6 | asked |
| `.claude/hooks/README.md` | — | inferred — justification: `.claude/hooks/README.md` carries the `destructive-command-guard.sh` rule-id roster checked by `roster_verdict` and classifies `unresolved-cd-before-destructive` under `(asks)`; leaving it under `(asks)` would contradict the shipped hook and ADR-277. |
| `constants:` `CD_TAIL` ASCII/JSON-safety pin in `destructive-command-guard-hook.test.sh` | — | inferred — justification: CTO Binding Constraint 2 routes `CD_TAIL` through `emit_fixed deny` (raw JSON printf); without the drift pin (mirroring `DEADLINE_TAIL`), a future quote/backslash edit to `CD_TAIL` would silently emit malformed JSON. |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur`, `.claude`, `knowledge-base`
- Planned files: 6 | Estimated changed lines: ~210
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [ ] RED commit (Phase 1) precedes the GREEN commit and demonstrates failing assertions on the unchanged hook (`want=deny got=ask` on flipped rows, missing `CD_TAIL` fallback, missing `README_SENT_UNRES_CD`).
- [ ] `plugins/soleur/hooks/destructive-command-guard.sh` keeps `note 1 unresolved-cd-before-destructive` at rank 1 in `rule_rm` and `rule_git`, and branches at §6 via `if (( BEST_RANK == 2 )) || [[ "$BEST_RULE" == unresolved-cd-before-destructive ]]; then emit deny "$REASON"; else emit ask "$REASON"; fi`.
- [ ] `emit_fallback` has an `unresolved-cd-before-destructive` branch emitting `emit_fixed deny` with `CD_TAIL` (no `"Do not retry this command"`), and `_CEN_DENY` / `bound-deadline` census lines in `destructive-command-guard-hook.test.sh` are untouched.
- [ ] `bash plugins/soleur/test/destructive-command-guard-hook.test.sh` exits 0 at full gate (no `DCG_ROWS`), with `MIN_CASES` raised to the exact new check count, `BASH4_RE` count 0, census green, `CD_TAIL` ASCII pin green, and `README_SENT_UNRES_CD` pin green.
- [ ] `bash plugins/soleur/test/destructive-command-guard-mutation.test.sh` exits 0 with `M10a`, `M10b`, and `M10c` all landed, well-formed, and killed by their designed detectors, and `MIN_CASES` raised from `61` to `70`.
- [ ] `bash plugins/soleur/test/shell-argv-parity.test.sh` and `bash scripts/verify-agent-security-slice1.test.sh` exit 0.
- [ ] `shellcheck` is clean on `plugins/soleur/hooks/destructive-command-guard.sh`, `plugins/soleur/test/destructive-command-guard-hook.test.sh`, and `plugins/soleur/test/destructive-command-guard-mutation.test.sh`.
- [ ] ADR-277 D1, D3, Residuals, and 2027-01-01 Addendum, hook header, `plugins/soleur/README.md`, and `.claude/hooks/README.md` are updated and pass `bash scripts/markdown-lint.sh`.
- [ ] CPO product sign-off (`soleur:product:cpo`) is obtained and recorded on the amended ADR-277 and `plugins/soleur/README.md` wording before `gh pr ready`.
- [ ] PR body uses `Ref #13233` (never `Closes #13233`), carries `semver:patch`, and passes `technical-ruling-gate.sh --branch` and `--pr-body`.

### Post-merge

- [ ] Status comment posted on `#13233` naming `unresolved-cd-before-destructive` closed (now `deny` with `CD_TAIL`) and listing the residual ask classes and same-command variable resolution still open.

## Test Scenarios

- **unit:** Given an unresolvable `cd`/`pushd`/`popd` or wrapper directory option (`cd "$UNKNOWN_DIR" && rm -rf build`, `cd - && git push -f`, `popd && rm -rf build`, `env -C "$UNKNOWN_DIR" rm -rf build`, `env -C /tmp bash -c 'rm -rf ./x'`), when the hook runs, then it returns `permissionDecision: "deny"`, `systemMessage == permissionDecisionReason`, opens with `This command was NOT run. unresolved-cd-before-destructive: `, carries `CD_TAIL`, and contains neither `is asking you` nor `If you are the agent:`.
- **unit:** Given `cd "$UNKNOWN_DIR" && rm -rf ~` (same record) or `cd "$UNKNOWN_DIR" && rm -rf build; rm -rf ~` (later record), when the hook runs, then rank-2 `recursive-delete-home` wins with `REASON_TAIL` (not `unresolved-cd-before-destructive` / `CD_TAIL`).
- **unit:** Given `cd "$UNKNOWN_DIR" && rm -rf "$TREE/build"` with a failing `pwd` (`WALK_FAIL=1`), when the hook runs, then `bound-deadline` ("a path in it could not be resolved: a check process failed") overrides rank-1 `unresolved-cd-before-destructive`.
- **unit:** Given `cd "$UNKNOWN_DIR" && rm -rf build; echo "a"` with `SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD=2`, when the hook runs, then it returns `deny` under `unresolved-cd-before-destructive` with `BOUND_NOTE` ("ran out of time" + seam note), `CD_TAIL`, and matching `systemMessage`.
- **unit:** Given `cd "$UNKNOWN_DIR" && rm -rf 'x"y'` under the `-nc`-failing `jq` shim (`emit_fallback`), when the hook runs, then it returns valid JSON with `permissionDecision: "deny"`, `guard-output-fallback`, `unresolved-cd-before-destructive`, `CD_TAIL` (`literal directory in the cd`), matching `systemMessage`, and neither `Do not retry` nor `asking instead of allowing`.
- **unit:** Given `cd "$UNKNOWN_DIR" && ls` or `cd "$UNKNOWN_DIR" && git push origin feature`, when the hook runs, then it exits 0 silently (no decision).
- **integration:** Given the unedited plugin tree and each mutant `M10a`, `M10b`, `M10c` in `plugins/soleur/test/destructive-command-guard-mutation.test.sh`, when the mutation suite runs, then the unedited control is green and all three new mutants land, parse cleanly, and turn the hook suite RED on their designed detectors.
