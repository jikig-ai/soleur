---
title: "chore(runbook): repoint the old-login Origin CA census R2 read to soleur-r2-account-tokens/prd (R2-O4 precondition)"
date: 2026-12-10
slug: chore-census-r2-repoint
branch: feat-one-shot-13623-census-r2-repoint
issue: 13623
type: chore
lane: single-domain
closes: none (Ref #13623; the issue closes only after R2-O4 itself)
---

# chore(runbook): repoint the old-login census R2 read to soleur-r2-account-tokens/prd

## Enhancement Summary

**Deepened on:** 2026-12-10 (proportionate pass for a runbook-only change: halt gates plus targeted verification,
no broad agent fan-out).
**Sections enhanced:** Scope Check (rewritten to the Ask Mapping / Provenance / Split Assessment schema), Acceptance
Criteria (AC1/AC2 dry-run), Research Insights (negative-claim and citation checks).

### Key Improvements

1. `## Scope Check` now follows the deepen-plan 4.12 schema. All 10 asks are mapped. The one `inferred` item (the
   8209 amendment) carries its justification.
2. AC1/AC2 were dry-run against a simulated edit of the runbook (the sed form of Files to Edit 1). Results: the
   precondition literal count goes 1 → 0, and each of the three new-line greps prints `1`.
3. Negative claims were checked. The fence assigns `r2` only at its init and the one `case "$at"` arm. No suite pins
   the census lines: the only `CF_API_TOKEN_R2 is` hit in tests is an unrelated pass label in
   `scripts/check-cloudflare-token-drift.test.sh`.

### Gate results

- 4.6 User-Brand Impact: pass (threshold `none`, no sensitive path, scope-out reason present).
- 4.7 Observability: skipped (every Files-to-Edit path is under `knowledge-base/`).
- 4.8 PAT: no match. 4.9 UI wireframe: not applicable. 4.10 Encryption: no store or connection. 4.13 Task design:
  no new autonomous task.
- 4.11 Guard Contract: `lint-guard-contract.py` green. The Assembly names the chokepoint (the `case "$at"` arm), not
  members.
- 4.12 Scope Check: one unfenced section, all subsections present, `Recommendation: single PR`.
- Citations checked live: #13873 OPEN (this PR), #13788 MERGED, #13623 OPEN, #13199 OPEN, #13085 OPEN,
  #12931 OPEN. No AGENTS rule IDs are cited.

## Overview

The section 9 census in `knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md`
reads the R2 account token `bb4a334a` only from the broad Tier-B copy (`soleur-infra-privileged/prd`,
key `CF_API_TOKEN_R2`). Issue #13623's owner step R2-O4 will delete that copy (and `CF_API_TOKEN_R2_SOLEUR`)
from `soleur-infra-privileged/prd`. After that delete, the census as written leaves `r2=absent` and stops on
`CF_API_TOKEN_R2 is absent`, so no old-login revoke sitting could ever pass it again.

This plan repoints the census's R2 read to the isolated copy in `soleur-r2-account-tokens/prd` (which R2-O3
populated on 2026-12-08). The census then passes both before and after R2-O4. It also clears the census limb of
`r2_o4_precondition` in `infra-credential-tiers-8209.md`, which requires that the runbook on `origin/main` no
longer contains the literal `soleur-infra-privileged/prd/CF_API_TOKEN_R2)`.

The change is limited to the runbook's text (one fenced shell block plus three prose spots) and a one-sentence
dated amendment in the 8209 runbook's R2-O4 row. It touches no code, no infrastructure, no Doppler data and no
workflow.

Ruled by CTO agent, 2026-12-10: **repoint (option A), not retire** (see `## Decisions`).

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality (verified 2026-12-10) | Plan response |
|---|---|---|
| Census block "around line 674", assertion "near line 683", R2 bullet "near line 690", table rows "near 141/144" | Exact: case arm at line 674, assertion at 683, R2 bullet at 690-691, inventory row 141, holder-scope prose 143-145 | Edit those spots. Cite them by content anchor in tasks, not by line number. |
| Exact key name(s) in `soleur-r2-account-tokens/prd` | Names-only read (`doppler secrets --only-names --json -p soleur-r2-account-tokens -c prd`): `CF_API_TOKEN_R2`, `CF_API_TOKEN_R2_SOLEUR`, plus Doppler's 3 metadata names. The project has one config, `prd`. | Repoint to key `CF_API_TOKEN_R2` in `soleur-r2-account-tokens/prd`. The key name is unchanged. |
| Census has a `case "$seen"` assertion that might need the new project | Yes: line 680 requires `soleur-infra-privileged/prd` to be listed. The project floor comes from the archived, sha256-pinned `bootstrap.sh` (`# P5-PROJECT-FLOOR`). It does not include `soleur-r2-account-tokens`, and that file must not be edited. | Add a sibling `case "$seen"` line for `soleur-r2-account-tokens/prd`. Do not touch `bootstrap.sh`. |
| Tests or a P5 floor file might pin the census block | `SOLEUR_OCA_CENSUS` appears only in the runbook itself. `tests/scripts/test-cf-old-login-token-remint-browser.sh` reads the runbook, but only for `<file> sha256=` citations, `.run.js` compose lines and the section 6 holds. No `apps/web-platform/infra/` test or other suite pins section 9. Baseline run: `517 assertions, 0 failed`. | Re-run that suite after the edit as a regression check. No test changes. |
| `r2_o4_precondition` greps this runbook | Yes, at `infra-credential-tiers-8209.md`, `### R2-O4: before the delete`. It runs `git grep -qF 'soleur-infra-privileged/prd/CF_API_TOKEN_R2)' origin/main -- <remint runbook>`; a hit means `census check: NOT READY`. Fixed-string, with a trailing `)`. | The repointed arm removes the only hit (count today: 1, and 0 after the simulated edit). New prose must never contain that literal, i.e. the broad path immediately followed by `)`. |

## Research Insights

**Premise Validation.** #13623 is OPEN ("isolate the account-wide R2 tokens in their own Doppler project"). PR #13788
(the loader that reads the isolated project) MERGED on 2026-12-10T01:42:44Z. Draft PR #13873 is this branch's own PR.
`collision-precheck.sh 13623` exit=10: the one PR hit is #13873 (ours). The `foreign` pids are `test-all.sh` runs in
unrelated worktrees (`feat-12867-jump-b-flip`, `feat-one-shot-13737-...`), so they are not duplicates. Every
cited path exists on the branch base. The isolated project holds the expected names (names-only read, no values).
Nothing is stale.

**Property List.**

- P1: Before and after R2-O4, a census run in a world where `bb4a334a` is live in `soleur-r2-account-tokens/prd`
  prints `SOLEUR_OCA_CENSUS verdict=ok ... r2=bb4a334a:active`.
- P2: The absence of the broad `soleur-infra-privileged/prd` R2 keys is never a stop.
- P3: Losing the isolated copy is still a stop. That covers the project unlisted, the key absent, or the token not
  `bb4a334a:active`. The stop reason names the isolated holder.
- P4: `r2_o4_precondition`'s census limb prints `census check: ok` once this lands on `origin/main`.
- P5: The runbook's inventory and prose name the current holder and the R2-O4 handover. No reader is left
  believing the broad copy is canonical.

**Cut List.**

- Retire the R2 assertion (brief's alternative) → P1/P3 → rejected by the CTO ruling. It would drop the only check
  that `bb4a334a` survives an old-login revoke sitting.
- Edit the archived `bootstrap.sh` `# P5-PROJECT-FLOOR` to add the new project → P3 → already covered by a
  direct `case "$seen"` line. Editing the floor would also break the sha256 pins that the
  `test-cf-old-login-token-remint-*` suites check.
- *Superseded at review, 2026-12-10 (CTO re-ruling, decision-challenges.md): a key-name arm now asserts every `CF_API_TOKEN_R2` copy.* An assertion on the broad copy while it still exists → none of P1-P5 → cut (CTO (b)). Spelled literally, it would
  re-trip the precondition grep. The catch-all `*34acd675*` arm already scans it.
- An assertion on `CF_API_TOKEN_R2_SOLEUR` → outside the census's job (a new-account token whose expiry
  `scripts/followthroughs/r2-soleur-token-expiry-13505.sh` watches) → cut (CTO (c)).
- A new committed test suite for the census → P1/P3 → cut. The census is a runbook-embedded, operator-run
  check; there is no existing suite for it, and a one-off synthetic harness (below) proves the change. A permanent
  suite for a mostly-historical block is gold-plating.

**Value proposition.** No cost or performance claim is made, so Phase 0.6c does not apply.

**Relevant files.**

- `knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md`: `## 2. Facts` (inventory
  table row `bb4a334a`, "Holder search scope" paragraph); `## 9. Origin CA and R2` (fenced census block; R2 bullet).
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`: R2-O4 row in the owner-steps table
  (its "*Amended 2026-12-08 (#13623-B)* ... the census script is the fourth, and stays open" sentence);
  `### R2-O4: before the delete` (`r2_o4_precondition`).
- `knowledge-base/project/specs/archive/20261127-221105-feat-one-shot-12931-phase5-token-remint/bootstrap.sh`:
  `# P5-PROJECT-FLOOR` (read-only context, do not edit).
- `ADR-329` (R2 stays on the old account until #13199); `ADR-241` (tiered credentials).

**Synthetic harness (scratch, not committed).** The census block was extracted from the fence and run with stub
`doppler` and `curl` on `PATH`. The stubs serve a synthetic Doppler world and canned verify answers, with no
network and no real values. Results:

| Script | World | Result |
|---|---|---|
| current | pre-R2-O4 (both copies) | `verdict=ok ... r2=bb4a334a:active` |
| current | post-R2-O4 (isolated only) | `SOLEUR_OCA_STOP CF_API_TOKEN_R2 is absent`, `verdict=stop` (the defect, reproduced) |
| repointed | pre-R2-O4 | `verdict=ok ... r2=bb4a334a:active` |
| repointed | post-R2-O4 | `verdict=ok ... r2=bb4a334a:active` |
| repointed | post-R2-O4, isolated project not listed | `SOLEUR_OCA_STOP config not listed soleur-r2-account-tokens/prd` + `... CF_API_TOKEN_R2 is absent`, `verdict=stop` |

The work phase rebuilds this harness from the description in Phase 2. Its scratch files were in the planning
session's scratchpad, which is not durable.

**Learnings applied.** Sharp-edges: "an AC that sweeps for a retired phrase must exclude the plan that quotes it",
so the AC greps are scoped to the runbook path only. "Run every literal command the plan prescribes", which
was done for the precondition grep (1 → 0) and for the harness. "Inventory what exact-matches a line before
rewriting it": no test pins the census lines (grepped `tests/`, `plugins/soleur/test/`, `apps/web-platform/test/`).

**Research scope note.** The Phase 1 agent fan-out (repo-research, learnings, functional-discovery,
community-discovery) was replaced by direct grep/read research, in proportion to a runbook-only edit.
External research was skipped because there is no new technology.

## Decisions

- Ruled by CTO agent, 2026-12-10: **repoint, not retire.** Rationale: the census is still the documented pre/post
  check for any old-login revoke sitting. `bb4a334a` is the last live user token on that login, and R2 stays there
  under ADR-329 until #13199. Retiring the check at the moment its holder moves would remove the only check that the
  token survives. The precondition explicitly accepts "repointed".
- Ruled by CTO agent, 2026-12-10: add `case "$seen"` for `soleur-r2-account-tokens/prd`, so an unlisted project
  stops with a precise reason.
- Ruled by CTO agent, 2026-12-10: no assertion on the broad copy and none on `CF_API_TOKEN_R2_SOLEUR`.
- Ruled by CTO agent, 2026-12-10: rename the stop message to `soleur-r2-account-tokens/prd/CF_API_TOKEN_R2 is $r2`.
- Leave the dated historical "Expected" lines (section 9 "Completed 2026-11-29" paragraph and step 4) unchanged:
  they record what was printed then.

## Files to Edit

1. `knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md`
   - **Census fence, `case "$at"` arm**: `soleur-infra-privileged/prd/CF_API_TOKEN_R2) r2="$u" ;;` →
     `soleur-r2-account-tokens/prd/CF_API_TOKEN_R2) r2="$u" ;;` (keep the two-space fence indentation).
   - **Census fence, after the existing `case "$seen" in *" soleur-infra-privileged/prd "*) ...` line**: add
     `  case "$seen" in *" soleur-r2-account-tokens/prd "*) ;; *) stop "config not listed soleur-r2-account-tokens/prd" ;; esac`.
     This line changes only the stop REASON (`r2=absent` already stops). It tells "the identity cannot list the project"
     (an access problem) apart from "the isolated copy is gone" (the only delivered copy lost after R2-O4), because the project is not in
     the pinned `# P5-PROJECT-FLOOR` and the census prints only a config count. Ruled by CTO agent, 2026-12-10
     (re-ruled after the plan-review simplicity challenge: keep).
   - **Census fence, assertion**: `[ "$r2" = bb4a334a:active ] || stop "CF_API_TOKEN_R2 is $r2"` →
     `[ "$r2" = bb4a334a:active ] || stop "soleur-r2-account-tokens/prd/CF_API_TOKEN_R2 is $r2"`.
   - **R2 bullet** (`- **R2** (\`bb4a334a\`): held in ...`): name `CF_API_TOKEN_R2` in `soleur-r2-account-tokens/prd`
     as the holder the census reads (since #13873; the copy exists since R2-O3, 2026-12-08). Say the
     `soleur-infra-privileged/prd` copy is removed at R2-O4 (#13623). While it still exists, the census lists it as a
     `SOLEUR_OCA_KEY` row and asserts no value for it; read failures and the `34acd675` scan still apply to it, and
     its absence after R2-O4 is not a stop. Keep "It stays: the old account keeps R2 (ADR-329)." (No separate
     sentence below the fence: it would repeat this bullet.)
   - **`## 2. Facts` table, row `bb4a334a`**, Holder(s) cell: `CF_API_TOKEN_R2` in `soleur-r2-account-tokens/prd`
     (a user token, `status=active expires=none`). Add a note that the same value is in `soleur-infra-privileged/prd`
     until R2-O4 (#13623) deletes it.
   - **"Holder search scope" paragraph**: append a dated sentence. Since 2026-12-08 (R2-O3, #13623),
     `soleur-r2-account-tokens/prd` also holds `CF_API_TOKEN_R2` and `CF_API_TOKEN_R2_SOLEUR`, and R2-O4 deletes both
     names from `soleur-infra-privileged/prd`. Leave the original measured sentence intact: it is a dated measurement.
   - **Literal ban for all new prose**: never write the broad path `soleur-infra-privileged/prd/CF_API_TOKEN_R2`
     immediately followed by `)`. Use backticks, so a closing paren comes after a backtick, or use the
     "`CF_API_TOKEN_R2` in `soleur-infra-privileged/prd`" form.
2. `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`, R2-O4 row: after the existing
   "*Amended 2026-12-08 (#13623-B): ... the census script is the fourth, and stays open. ...*" sentence, append
   "*Amended 2026-12-10 (#13873): the census script is repointed to `soleur-r2-account-tokens/prd` (CTO ruling), so
   the fourth reader is closed and §R2-O4: before the delete's census check passes once this is on `origin/main`.*"
   In the same dated amendment, add (Ruled by CTO agent, 2026-12-10): right before step (4)'s delete, re-run
   check 4 of `r2_premerge_checks` (the in-memory per-name digest comparison) and delete only if both names print
   `equal`. Reason: R2-O4's own steps contain no digest comparison, so a later rotation that updated one copy only
   would go unnoticed before an irreversible delete.
   Change nothing else in that file. The `r2_o4_precondition` function is correct as written.

## Files to Create

None (the plan, `tasks.md` and `decision-challenges.md` are this feature's own planning artifacts).

## Open Code-Review Overlap

None. `gh issue list --label code-review --state open` was searched for both runbook paths (see Phase 1.7.5).

## Implementation Phases

### Phase 1: Edit the runbooks

Apply the `## Files to Edit` changes. Read each file before editing it. Keep the fence's indentation.

### Phase 2: Verify (scratch only, `TMPDIR=/var/tmp`)

1. Extract the census fence from the edited runbook: the `  ```bash` … `  ```` lines under `## 9. Origin CA and R2`,
   with the two-space indent stripped.
2. Build stub `doppler` and `curl` in a scratch `bin/`:
   - `doppler projects|configs|secrets --only-names|run --only-secrets K -p P -c C -- cmd` serves a directory
     world `W/<project>/<config>/<KEY>`, with synthetic values only.
   - `curl` reads `Authorization: Bearer` from stdin and answers canned verify JSON plus `\n<code>`. Synthetic R2
     maps to `bb4a334a…:active` at the user endpoint, synthetic Origin CA to `433ca7e7…:active` at the account
     endpoint, and anything else to `401 {"success":false}`.
   - The world includes every `# P5-PROJECT-FLOOR` project and every `doppler-config-inventory.txt` soleur config.
3. Run the census in three worlds and require:
   - pre-R2-O4 (both copies): `verdict=ok`, `r2=bb4a334a:active`.
   - post-R2-O4 (isolated only): `verdict=ok`, `r2=bb4a334a:active`, and no `SOLEUR_OCA_STOP` line.
   - post-R2-O4 with the isolated project unlisted: `verdict=stop`, plus
     `SOLEUR_OCA_STOP config not listed soleur-r2-account-tokens/prd`.
   - post-R2-O4 with the isolated token answering `denied`: `verdict=stop`, plus
     `SOLEUR_OCA_STOP soleur-r2-account-tokens/prd/CF_API_TOKEN_R2 is denied`.
   As a positive control, run the same harness against the pre-edit block (`git show origin/main:<runbook>`). It must
   reproduce `SOLEUR_OCA_STOP CF_API_TOKEN_R2 is absent` in the post-R2-O4 world.
4. `grep -cF 'soleur-infra-privileged/prd/CF_API_TOKEN_R2)' knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md`
   prints `0`, and `git grep -qF` (the precondition's own form) against `HEAD` for that path returns 1.
5. `TMPDIR=/var/tmp bash tests/scripts/test-cf-old-login-token-remint-browser.sh` → `0 failed` (baseline 517/0).

No live census run: it reads real token values through `doppler run`. It is not needed to prove a text change, and
the brief limits this pipeline to names-only Doppler reads.

### Phase 3: Ship

Normal `soleur:ship` flow. PR body: `Ref #13623` (NOT `Closes`). The issue closes only after R2-O4. Leave the PR
ready for the owner to merge. **Never arm auto-merge.** No Doppler write, no workflow dispatch, no apply, no secret
write, no revoke.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Repoint the Origin CA census script ... so the R2 account token (`bb4a334a`) is read from Doppler project `soleur-r2-account-tokens`, config `prd`" | Files to Edit 1 (census arm, assertion) | mapped |
| 2 | "Verify the exact key name(s) held in soleur-r2-account-tokens/prd with `doppler secrets --only-names`" | Research Reconciliation row 2 | mapped |
| 3 | "The alternative is to retire that read if the CTO rules it redundant." | Decisions (CTO ruled repoint) | mapped |
| 4 | "After R2-O4 deletes CF_API_TOKEN_R2 and CF_API_TOKEN_R2_SOLEUR from soleur-infra-privileged/prd, the census must still pass." | Phase 2 step 3 worlds; AC3 | mapped |
| 5 | "must not report a missing key as a failure" | Files to Edit 1 (no broad-copy arm); Phase 2 post-R2-O4 world | mapped |
| 6 | "check whether the `r2_o4_precondition` ... greps this runbook ... and make sure it passes" | Research Reconciliation row 5; Phase 2 step 4; AC1 | mapped |
| 7 | "the R2 bullet near line 690 and the inventory table rows near lines 141/144" | Files to Edit 1 (R2 bullet, Facts row, holder-scope prose) | mapped |
| 8 | "Check whether the census also has a `case \"$seen\"` assertion that should name soleur-r2-account-tokens/prd" | Files to Edit 1 (new `seen` line) | mapped |
| 9 | "whether `apps/web-platform/infra/` tests or a P5 floor file pin this runbook block" | Research Reconciliation row 4; Phase 2 step 5; AC4 | mapped |
| 10 | "never arm auto-merge (leave the PR ready for the owner to merge)" | Phase 3; AC7 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Census arm + assertion repoint | "so the R2 account token (`bb4a334a`) is read from Doppler project `soleur-r2-account-tokens`" | asked |
| New `case "$seen"` line | "whether the census also has a `case \"$seen\"` assertion that should name soleur-r2-account-tokens/prd" | asked |
| Renamed stop message | "It must not stop on \"CF_API_TOKEN_R2 is <empty>\"" | asked |
| R2 bullet, Facts row, holder-scope prose | "the R2 bullet near line 690 and the inventory table rows near lines 141/144" | asked |
| Scratch harness verification | "the census must still pass" | asked |
| 8209 R2-O4 row dated amendment | (none) | inferred - justification: the row says the census reader "stays open", which this PR makes false; the R2-O4 operator reads that row as the gate's status, so leaving it stale misleads an irreversible step |

### Split Assessment

- Subsystems touched: 1 - `knowledge-base/engineering/operations/runbooks/`
- Planned files: 2 | Estimated changed lines: ~15
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## User-Brand Impact

**If this lands broken, the user experiences:** nothing directly. Only the operator's old-login census changes.
If the repoint were wrong (wrong project or key), the census would stop at the next old-login revoke sitting
and block a credential cleanup. It could not wrongly pass, because the `bb4a334a:active` assertion is kept.

**If this leaks, the user's data / workflow / money is exposed via:** no new exposure. The census already reads every
`CF_API_TOKEN*` key through `doppler run` without printing values. It already visits `soleur-r2-account-tokens/prd`
through its all-project loop. The edit only changes which visit is asserted on.

**Brand-survival threshold:** none

- threshold: none, reason: a runbook-only text change to an operator-run read-only check; no runtime, data or
  credential surface changes, and the diff touches no sensitive path.

## Guard Contract

### Guard 1 — old-login census R2 survival assertion

**Property.** A census run prints `verdict=ok` only if the R2 token `bb4a334a` verifies `active` at the user
endpoint from its canonical holder, `soleur-r2-account-tokens/prd/CF_API_TOKEN_R2`. The presence or absence of the
broad `soleur-infra-privileged/prd` copy never decides the verdict.

**Assembly.** The single chokepoint is the census's `case "$at"` arm that assigns `r2`. Together with it go the
`[ "$r2" = bb4a334a:active ]` assertion, the `case "$seen"` listing assertions (existing `soleur-infra-privileged/prd`,
new `soleur-r2-account-tokens/prd`) and the `bad`→`verdict` fold. The census assigns `r2` nowhere else. The external
reader of this assembly's text is `r2_o4_precondition`'s fixed-string `git grep` in `infra-credential-tiers-8209.md`.

**Mutation matrix** (each must drive the scratch harness or the precondition grep RED):

| # | Mutation | Expected RED |
|---|---|---|
| M1 | Revert the arm to the broad path | post-R2-O4 world: `verdict=stop`, `... CF_API_TOKEN_R2 is absent`; precondition grep count 1 |
| M3 | Weaken the assertion to `[ -n "$r2" ]` | the world where the isolated token answers `denied` prints `verdict=ok` (must be stop) |
| M4 | Add a second, broad-path arm after the compliant one, such as `soleur-infra-privileged/prd/CF_API_TOKEN_R2) r2="$u" ;;` | precondition grep count 1 → `census check: NOT READY` |

Every row maps to a Phase 2 check: M1 is the positive control plus AC1, M3 is the `denied` world, M4 is AC1. The
matrix is kept to these three after plan review (DHH, code-simplicity): rows for lines this PR does not touch
(project listing, dispatch floor) were cut.

**Harness rows.** H1: the positive control. The pre-edit block must go `verdict=stop` in the post-R2-O4 world, which
proves the harness can fail. Must-PASS, non-canonical: the pre-R2-O4 world (both copies present) must still be
`verdict=ok`.

**Anchor.** The precondition grep runs against `origin/main`, read from the gate in `infra-credential-tiers-8209.md`.
A PR that weakens it would have to edit that function too, and the reviewer would see that edit in the same diff.
That is a known limit: this PR edits only the R2-O4 row's prose, not the function.

## Plan Review

Panel: DHH, Kieran, code-simplicity (2026-12-10). Applied (mechanical): the below-fence sentence was folded into the
R2 bullet, with its wording corrected (read failures and the `34acd675` scan still apply to the broad copy; Kieran
P1). Dropped "column alignment" (the arms have none). Dropped the `bash -n` step (running the block proves it
parses). Trimmed the Guard Contract matrix to rows that Phase 2 actually runs, and added the `denied` world to
Phase 2 and AC3. Widened AC5 to the files ship writes. The `case "$seen"` cut proposal went to the CTO, who re-ruled
keep (see Files to Edit). Not applied: a live pre-R2-O4 census run (Kieran P2). Ruled by CTO agent, 2026-12-10: a live run reads real
values; instead the R2-O4 amendment adds a re-run of `r2_premerge_checks` check 4 right before the delete (R2-O4 had
no per-name digest re-check of its own). Left as history: the "a user token in the same config"
wording in section 9 step 2, inside the completed 2026-11-29 procedure.

## Acceptance Criteria

- [x] AC1: `grep -cF 'soleur-infra-privileged/prd/CF_API_TOKEN_R2)' knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md` prints `0`.
- [x] AC2: `grep -cF 'soleur-r2-account-tokens/prd/CF_API_TOKEN_R2) r2="$u" ;;' <remint runbook>` prints `1`;
  `grep -cF 'stop "config not listed soleur-r2-account-tokens/prd"' <remint runbook>` prints `1`;
  `grep -cF '[ "$r2" = bb4a334a:active ] || stop "soleur-r2-account-tokens/prd/CF_API_TOKEN_R2 is $r2"' <remint runbook>` prints `1`.
- [x] AC3: Scratch harness (Phase 2): pre-R2-O4 and post-R2-O4 worlds print `verdict=ok ... r2=bb4a334a:active`. The
  unlisted-project world prints `verdict=stop` with `config not listed soleur-r2-account-tokens/prd`. The `denied`
  world prints `verdict=stop`. The pre-edit block reproduces `CF_API_TOKEN_R2 is absent` in the post-R2-O4 world.
- [x] AC4: `TMPDIR=/var/tmp bash tests/scripts/test-cf-old-login-token-remint-browser.sh` ends `0 failed`.
- [x] AC5: `git diff --name-only origin/main...HEAD` lists no file outside the two runbooks, this feature's
  `knowledge-base/project/plans/2026-12-10-chore-census-r2-repoint-plan.md`,
  `knowledge-base/project/specs/feat-one-shot-13623-census-r2-repoint/*`, and pipeline-written
  `knowledge-base/project/learnings/**` files. The archived `bootstrap.sh` is untouched:
  `git diff --quiet origin/main...HEAD -- knowledge-base/project/specs/archive/` exits 0.
- [x] AC6: The `infra-credential-tiers-8209.md` R2-O4 row carries the `Amended 2026-12-10 (#13873)` sentence.
  `r2_o4_precondition` is byte-identical to origin/main: `git diff origin/main...HEAD -- <8209 runbook>` shows only
  the one amended table row.
- [ ] AC7: No Doppler write, workflow dispatch, apply, secret write or revoke was run. No token value appears in
  any log, PR body or comment. The PR body says `Ref #13623`. Auto-merge is not armed.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected. This is an infrastructure/tooling runbook text change (engineering-only;
the CTO was consulted for the technical ruling).

## Test Scenarios

Covered by Phase 2 (scratch harness worlds, positive control, precondition grep, browser-suite regression). No
committed test is added (Cut List).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will
  fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- New runbook prose must never contain the broad path immediately followed by `)`. The precondition grep is a
  fixed string with that trailing paren, and a parenthetical like "(was soleur-infra-privileged/prd/CF_API_TOKEN_R2)"
  would turn `census check` back to `NOT READY`. AC1 catches it.
- The census precondition check reads `origin/main`, so it prints `ok` only after this PR merges. Locally,
  verify with AC1 (working tree) or with `git grep -qF … HEAD`.
- Do not "fix" the dated historical lines (`final census printed ... r2=bb4a334a:active`, step 4 "Expected"). They
  record the 2026-11-29 run, and the output field `r2=` is unchanged anyway.
- Do not edit the archived `bootstrap.sh`. Its `# P5-PROJECT-FLOOR` and `# P5-MANIFEST` sha256 pins are checked by
  the `test-cf-old-login-token-remint-*` suites.
