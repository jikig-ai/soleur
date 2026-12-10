---
title: "chore(infra-credentials): retire the R2-O4-window r2_broad_copies field and r2_broad_copy_differs warning; report a re-added broad copy"
date: 2026-12-10
slug: chore-remove-r2-broad-copy-notice-field-and-warning
branch: feat-one-shot-13623-r2-broad-copy-field-removal
issue: 13623
closes: none  # Ref #13623 only; #13623 closes after this PR merges AND verification (b) was observed before the merge
pr: 13909
type: chore
priority: p2
domain: engineering
lane: single-domain
brand_survival_threshold: none
---

# chore(infra-credentials): retire the R2-O4-window notice field and warning

## Enhancement Summary

**Deepened on:** 2026-12-10
**Sections enhanced:** Implementation Phases 0-4, Guard Contract, Observability, Acceptance Criteria, Test Scenarios, Research Insights
**Review agents used:** soleur:engineering:cto (rulings), soleur:engineering:review:code-simplicity-reviewer, soleur:engineering:review:architecture-strategist, soleur:engineering:review:security-sentinel (verify-the-negative pass), soleur:engineering:review:test-design-reviewer, soleur:engineering:research:learnings-researcher

### Key Improvements
1. The warning moved to the slot of the deleted `r2_differs` block (before the `dtf_aliased` / `doppler_token_tf_absent` / `privileged_empty` refusals), with an r2.6d placement pin and a reorder row.
2. Mutation battery grew from 3 to 8 registered mutants (w1-w7, w9), with unique one-line anchors, registered after `p_r2i_8` is defined; worlds added for the production state (`[clean]`), empty values, a near-miss key, and the lower-case equal alias.
3. The (b) checker paginates annotations and has a stop condition; the merge can never wait forever silently.
4. The runbook alias sweep reports re-added broad copies as `equal`/`differs` (rotate when `equal`), and no longer writes a fallback copy of both configs to disk (`--no-fallback`, `python3 -I`).
5. AC11 now fences `plugins/soleur/**` (push-deploy trigger of `web-platform-release.yml`), not only `apps/web-platform/infra/**`.

### New Considerations Discovered
- #13876 merged during deepen (ADR-241 gained a `2026-12-10 (#13824, #9294)` entry): rebase first (Phase 0.0).
- A broad copy under a different name is outside the warning's reach on non-opted runs (accepted ADR-241 residual; #13912).
- Phase 0.1 must never work around a Doppler hook; the owner runs the names-only command if refused.

## Overview

Owner step R2-O4 (issue #13623) deleted the two broad copies of the account-wide R2 tokens
(`CF_API_TOKEN_R2`, `CF_API_TOKEN_R2_SOLEUR`) from `soleur-infra-privileged/prd` on 2026-12-10. The
runbook's R2-O4 row names a follow-up change that deletes what only R2-O4's window needed:

- the loader's `r2_broad_copies=<present|partial|absent>` field on the final Tier-B notice;
- the loader's `::warning ... verdict=r2_broad_copy_differs` (a broad copy differs from the isolated one);
- their assertions in the loader test suite;
- the runbook prose on both, including the `r2_o4_precondition` fence, which requires
  `r2_broad_copies=present` and can never pass again.

Per the CTO ruling (Q3, below), the field is not dropped without a replacement: one names-only
warning, `verdict=r2_broad_copy_present names=<names>`, fires on the broad arm when either R2 name
(any letter case) holds a value there. Without it, this PR would make a re-added broad copy invisible
to every continuous signal.

**Ordering constraint, load-bearing.** The R2-O4 row's verification (b) needs a post-delete loader
notice that carries `r2_broad_copies=absent`. This PR removes that field, so (b) must be observed
**before** this PR merges. This PR's diff matches none of `apply-web-platform-infra.yml`'s push
`paths:`, so its own merge triggers no apply. Merge waits for (b) and for the owner's typed go
naming the merge command. Auto-merge is never armed. The PR body says `Ref #13623`, never `Closes`.

## Research Reconciliation — Brief vs. Codebase

| Brief claim | Reality | Plan response |
|---|---|---|
| "Delete ... the `r2_broad_copies` notice field and the `r2_broad_copy_differs` warning" | Deleting both leaves no continuous signal for a broad copy that is re-added (the alias check excludes the two names by name; the export skip is permanent). | CTO Q3: replace both with one `r2_broad_copy_present` names-only warning. Logged as a User-Challenge row in `decision-challenges.md` with the fallback (pure delete plus #13912). |
| "(b) the next push-triggered apply-web-platform-infra `apply` notice carrying `r2_broad_copies=absent`" | No push apply has run since the delete (latest: run 48561255537, 13:57Z, before the delete, printed `present`). Push applies need a merge under `apps/web-platform/infra/**`. The drift job's web leg runs the same loader step with the same opt-in twice a day. | CTO Q4: accept either a push `apply` or the drift web leg, `success`, both fields read from annotations. Never dispatch an apply for this. Logged as a User-Challenge row (the brief named push). |
| "the r2_o4_precondition function ... becomes historical" | Neither `r2_o4_precondition` nor `r2_premerge_checks` can pass after the delete; a "historical" label does not stop a paste-and-run. | CTO Q1: delete both fences; leave dated notes with a `git show` recovery ref. Keep the alias sweep, renamed and widened. |
| "#13623 ... R2-O4 ran 2026-12-10" | #13623 has no comment recording the delete or the names-only (a) result (last comment 08:28Z: precondition NOT READY). | Work Phase 0 posts the (a) names-only evidence on #13623 before any dated note cites it. |
| Consumer set = action.yml, test.sh, runbook | `git grep` also finds ADR-241 (2 lines in the 2026-12-08 entry), the follow-through `r2-soleur-token-expiry-13505.sh` (comment names the warning; its printed text tells the owner to re-create the broad copy from 2027-02-01), `scripts/lib/doppler-read.sh` comment, `model.c4` edge prose (+ generated `model.likec4.json`), `apps/web-platform/infra/variables.tf` comment. | CTO Q5: edit all but `variables.tf` (a comment edit there starts a production apply on merge); `variables.tf` deferred to #13912. |

## Research Insights

**Premise Validation (Phase 0.6).** #13623 OPEN (milestone Post-MVP / Later). PR #13909 OPEN, draft,
this branch. #13788 merged (0b59b99f87). The field and warning exist on `origin/main`
(`.github/actions/infra-credentials/action.yml`: warning in the `r2_differs` block after the alias
check; `r2_broad` jq computed after the R2 delivery block; printed on the final
`::notice title=infra-privileged::source=tier_b` line). R2-O4 delete: asserted by the brief; latest
push-apply annotation (run 48561255537, job 149206577340, started 13:57:11Z) still printed
`r2_broad_copies=present`, so the delete ran after that. Collision pre-check: `exit=10`, only hit is
this branch's own PR #13909 (foreign pids are unrelated `test-all.sh` runs in other worktrees).
Open PRs touching shared files: #13826 (comment-only hunk near the generic export loop of
`action.yml`, ~line 931, plus 2 files under `apps/web-platform/infra/` — its merge would trigger a
push apply, a possible (b) source) and #13876 (ADR-241; merged during deepen as d912d7651e, adding
`### 2026-12-10 (#13824, #9294)`). Both are rebase-level conflicts at most. The recovery ref
`2b999e179dd2` still holds both fences (`git show 2b999e179dd2:<runbook> | grep -c 'r2_o4_precondition()'`
prints 1) and no later `main` commit touched the runbook; if one does before work starts, use the
PR's merge-base instead.

**Property List (Phase 0.6b).**
- P1. No loader output names a state that can no longer change (`r2_broad_copies`, `r2_broad_copy_differs`).
- P2. A broad R2 copy re-added to `soleur-infra-privileged/prd` under an R2 name (any letter case) is named in the run that reads it. A copy under ANOTHER name is out of P2: on a non-opted run there is no isolated value to compare against, so it is exported until the next opted-in run refuses it as `r2_account_tokens_aliased` (accepted residual, ADR-241 2026-12-08 "The residual after R2-O4"; issue filing is #13912).
- P3. No runbook fence exists that can never pass; each retired fence leaves a dated record and a recovery ref.
- P4. No operator-facing text tells the owner to write an R2 token into `soleur-infra-privileged/prd`.
- P5. Verification (b) is observed and recorded before the field disappears from `main`.
- P6. Every row the removal touches keeps its other assertions (withheld across broad worlds; isolated values win; alias by-name exclusion).

**Cut List (Phase 0.6b).**
- Runbook-resident (b) checker → P5 → covered by a plan/tasks-only checker (a runbook one would read the field this PR deletes and become the next un-passable fence).
- Dropping the alias check's by-name exclusion (option c) → P2 → covered by the warning; (c) would stop all 48 broad jobs over a copy that is never exported.
- A new issue-filing check → P2 (strong form) → deferred to #13912 (matters once #13790 closes the two-hop route).

**Files and anchors (cite by content, not line).**
- `.github/actions/infra-credentials/action.yml`: the alias-check comment ("The broad R2 names themselves are excluded by name while their copies remain (until R2-O4)"); the `if [[ "$r2_opted" == true ]]; then r2_differs=...` block; the delivery-block comment "r2_broad_copies reports the broad copies R2-O4 deletes"; the `r2_broad="$(printf ...` jq; the final notice `... r2_account_tokens=${r2_state} r2_broad_copies=${r2_broad} doppler_token_tf=${dtf_state}`.
- `.github/actions/infra-credentials/infra-credentials.test.sh`: r2.6 (`said "r2_account_tokens=withheld r2_broad_copies=absent"`), `p_r2i_1` (last line), `p_r2i_7` (`[differs]`/`[equal]`), `p_r2i_8` (three broad worlds), `p_r2i_17` (field loop), the `r2_row` descriptions of r2i.7/r2i.8/r2i.17, the `MIN_ASSERTIONS=411` floor and its history comment. `said()` is `grep -qF` over the loader's stdout. `r2_mutant` edits exactly one line inside a named arm range (`tierb` = `# ---- Arm 2: Tier B` to EOF) and refuses undefined predicates.
- Runbook `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`: §R2 account tokens ("The `r2_broad_copies=` field (#13623-B)" paragraph; the `r2_broad_copy_differs` bullet in "Refusals, by verdict"; the one-field grep after "Reading the loader's notice"; the `r2_account_tokens=delivered` symptom bullet); the `doppler_token_tf_aliased` bullet ("the pre-merge alias sweep"); the `CF_API_TOKEN_R2` rotation-table row ("check 4 of `r2_premerge_checks`"); the #13623 residuals entry; the R2-O3 / R2-O4 rows; §The merging session's checks, before PR-B merges; §R2-O4: the alias sweep; §R2-O4: before the delete.
- `knowledge-base/engineering/architecture/decisions/ADR-241-...md`: amendment `### 2026-12-08 (#13623-B, #13626)` bullets "No fallback, every failure named" (warning sentence) and "The DOPPLER_TOKEN_TF withhold" (notice gains `r2_broad_copies=`). ADR-241 records changes as new dated entries plus pointer lines in older ones.
- `scripts/followthroughs/r2-soleur-token-expiry-13505.sh` + `.test.sh` (the printed body is pinned byte-for-byte in the test; wording changes go in both files).
- `scripts/lib/doppler-read.sh` (`tfapply` layer-order comment). `knowledge-base/engineering/architecture/diagrams/model.c4` (`github -> doppler "R2 account tokens (#13623-B ..."` edge) and generated `model.likec4.json` (`bash plugins/soleur/scripts/render-c4-model.sh`).
- Census `tests/scripts/test-infra-privileged-tier-census.sh`: G8c is the `DOPPLER_TOKEN_TF` opt-in map; no census row reads either string. No `r2_mutant` targets the removed lines.

**Institutional learnings applied.**
- `2026-12-10-the-reason-i-cut-the-assertion-was-a-property-of-one-spelling.md` — a change that removes what a check reads must list every state the old check stopped on. Here: `present`/`partial` (re-added copy) → the new warning; `differs` → subsumed (differs implies present); the lower-case spelling → the warning matches `ascii_upcase`, the same rule the export skip uses (`${k^^}`).
- `2026-12-09-hand-picked-suites-missed-three-readers-of-the-loader-prose.md` — three other suites read the loader's message text (`inngest-host-replace-preflight.test.sh` RUN_RE, `git-data-wipe-access.test.sh` mutant anchor, trio-baseline T1). New warning text avoids "terraform plan/apply", "doppler (" and duplicated loop text; CI's affected set is the gate.
- `2026-12-08-the-claims-my-fix-round-made-were-true-only-in-prose.md` — mutants must be driven red; undefined predicates are refused (`declare -F`).
- `2026-08-10-a-guard-that-cannot-be-driven-red-is-vacuous-...md` — `MIN_ASSERTIONS` is absolute and only ratchets up.
- `2026-08-06-i-deleted-the-measurement-that-was-my-own-evidence.md` and `2026-10-24-credential-tier-cutover-invalidates-recipes-asymmetrically.md` — dated records are append-only; retire a fence with a scoped dated note and a recovery ref, never a silent delete.
- `2026-10-04-the-credential-switch-was-small-...md` — read a notice from annotations, not a log grep.

**Conventions.** `hr-type-widening-cross-consumer-grep`, `cq-assert-anchor-not-bare-token` (absence checks name the full token, e.g. `r2_broad_copies=`, never `r2_broad_cop`, which would match the new warning), `cq-cite-content-anchor-not-line-number`, `wg-use-closes-n-in-pr-body-not-title-to` (here `Ref`), `hr-menu-option-ack-not-prod-write-auth`, `hr-monitor-not-run-in-background-for-polling`.

**External research.** Skipped: strong local context, no new library or API.

## Implementation Phases

### Phase 0 — Evidence before edits (read-only; no owner go needed)

0.0 Rebase on `origin/main` first (a temporary WIP commit, never `git stash`). Since this plan was
written, #13876 merged (d912d7651e) and appended an ADR-241 entry; #13826 (open) adds a comment hunk
near the generic export loop of `action.yml`. Re-read each target file after the rebase, before
editing.

0.1 Post on #13623 the R2-O4 (a) result, names only: run
`doppler secrets --only-names -p soleur-infra-privileged -c prd --json | jq -r 'keys[]' | grep -cx -e CF_API_TOKEN_R2 -e CF_API_TOKEN_R2_SOLEUR`
and record that it prints `0`, with the UTC time. Never print values. If a hook refuses the
command, do not work around the hook: ask the owner to run that names-only command and paste the
count (security review finding 2).

0.2 Run the (b) checker (§Verification (b) checker, below). Record its output; `NOT YET` is the
expected state until the next drift leg (~18:00Z and ~06:00Z UTC) or push apply. Do not dispatch.

### Phase 1 — Loader (`.github/actions/infra-credentials/action.yml`) — RED first

1.1 Tests first (Phase 2 edits), run the loader suite, confirm the new assertions are RED on the
unmodified loader.

1.2 Delete the `r2_differs` block (the `if [[ "$r2_opted" == true ]]; then r2_differs=... fi` after the
alias refusal).

1.3 Reword the alias-check comment (it spans two lines, so edit by reading, not by a one-string
grep): the by-name exclusion stays; "while their copies remain (until R2-O4)" becomes "a re-added
broad copy is never exported and is named by the `r2_broad_copy_present` warning below (#13623,
after R2-O4)", and the trailing clause "; a broad copy that differs from the isolated one is a
warning." is deleted. The by-name exclusion itself becomes case-insensitive, matching the export
skip (`${k^^}`) and the `DOPPLER_TOKEN_TF` alias check: `(.key | IN($names[]) | not)` →
`(.key | ascii_upcase | IN($names[]) | not)` (CTO Q6). `r2_unexpected` in the isolated read stays
case-sensitive.

1.4 Delete the `r2_broad=` computation and its delivery-block comment sentence ("r2_broad_copies
reports the broad copies R2-O4 deletes: ..."). Put the warning in the slot of the deleted
`r2_differs` block (1.2): right after the `r2_aliased` refusal, still in the Tier-B arm, outside any
opt-in `if`, and after `payload_shape_ok` has judged `$payload`. That slot precedes the
`dtf_aliased`, `doppler_token_tf_absent` and `privileged_empty` refusals, so the warning is printed
on runs those stop too (architecture review finding 6). It is NOT printed on runs stopped earlier by
the isolated-read refusals or the `r2_aliased` refusal. Delete the whole
`if [[ "$r2_opted" == true ]]; then ... fi` wrapper of the `r2_differs` block, not only its body,
or mutant w4's behaviour becomes the shipped code:

```bash
# (#13623, after R2-O4 on 2026-12-10) Neither R2 name belongs in soleur-infra-privileged/prd. A copy
# found here is never exported (the skip in the generic loop is permanent); this names it, by the
# same upper-cased match the skip uses, so a re-added copy is seen. Names only, never a value.
# Order: R2_NAMES order (CF_API_TOKEN_R2_SOLEUR first), then key order within one name.
r2_broad_present="$(printf '%s' "$payload" | jq -r --argjson names "$R2_NAMES_JSON" '
  . as $p | $names[] as $n | $p | to_entries[]
  | select((.key | ascii_upcase) == $n and .value != "") | .key' \
  | tr -c 'A-Za-z0-9_\n' '?' | paste -sd, -)"
[[ -z "$r2_broad_present" ]] || echo "::warning title=infra-privileged::verdict=r2_broad_copy_present names=${r2_broad_present} — soleur-infra-privileged/prd holds a copy of an R2 account token. It was not exported. The only copy belongs in soleur-r2-account-tokens/prd (R2-O4 deleted the broad ones). Fix: delete the named key(s) from soleur-infra-privileged/prd. See infra-credential-tiers-8209.md section \"R2 account tokens: withheld by default (#13199 P3)\"."
```

Emission order is deterministic (`R2_NAMES` order), so tests pin the exact joined list with a
trailing-space anchor: `names=CF_API_TOKEN_R2_SOLEUR,CF_API_TOKEN_R2 ` (both),
`names=CF_API_TOKEN_R2_SOLEUR ` (partial), `names=cf_api_token_r2 ` (lower). The `.value != ""`
comparison is safe: the payload already passed `payload_shape_ok` (object of strings). Key names
reaching the echo are already limited to `[A-Za-z0-9_]` by the `select` (only keys whose
`ascii_upcase` equals an `R2_NAMES` member pass); `tr -c` is a backstop, so no mutant targets it.

1.5 Final notice: remove ` r2_broad_copies=${r2_broad}`; the line becomes
`... r2_account_tokens=${r2_state} doppler_token_tf=${dtf_state}`.

### Phase 2 — Loader tests (`.github/actions/infra-credentials/infra-credentials.test.sh`)

Keep every row and its other assertions (CTO Q2). Per row:

- **r2.6** (not opted in, both absent): `said "r2_account_tokens=withheld doppler_token_tf="`, `! said "r2_broad_copies="`, `! said "verdict=r2_broad_copy_present"`, `r2_standin`. Update the comment above it and the pass label.
- **p_r2i_1**: last line → `said "r2_account_tokens=delivered doppler_token_tf="` and `! said "r2_broad_copies="`.
- **p_r2i_7**: alias half unchanged. `[differs]` becomes `[one-equal]`: rc 0, isolated values delivered, exactly one `::warning title=infra-privileged::verdict=r2_broad_copy_present names=CF_API_TOKEN_R2_SOLEUR,CF_API_TOKEN_R2 ` line (`grep -cF` == 1, full prefix pinned), `! said "verdict=r2_broad_copy_differs"` (the only world where that absence check can fail). `[equal]` control: rc 0, isolated delivered, warning present (labelled a control; no differs assertion there). New `[clean]` world — the real post-R2-O4 opted-in state, absent from every row today because `r2i_run` defaults to `full_payload`: `r2i_run "$(r2_iso_payload)" "$(r2_payload 'del(.CF_API_TOKEN_R2_SOLEUR, .CF_API_TOKEN_R2)')"` → rc 0, isolated values delivered, `! said "verdict=r2_broad_copy_present"`. New `[lower-equal]` world: broad `cf_api_token_r2` equal to `ISO_R2` on an opted-in run → rc 0, isolated values delivered, `r2_broad_copy_present` naming `cf_api_token_r2`, no `verdict=r2_account_tokens_aliased` (CTO Q6: the exclusion folds case like the export skip; a lower-case copy is never exported, so a refusal would stop three production jobs to protect nothing).
- **p_r2i_8**: worlds `present` (both names), `partial` (only `CF_API_TOKEN_R2_SOLEUR`, exactly), `absent` (both deleted plus a near-miss key `CF_API_TOKEN_R2_OLD` with a fresh value → `! said "verdict=r2_broad_copy_present"`), `lower` (both upper-case names deleted, `cf_api_token_r2` added with a fresh fixture value → warning names exactly `cf_api_token_r2`, and `r2_no_fixture <that value>`: it is not exported), and `empty` (`CF_API_TOKEN_R2_SOLEUR` deleted, `CF_API_TOKEN_R2: ""` → no warning; the old field counted an empty value as absent). Every world: rc 0, `r2_account_tokens=withheld doppler_token_tf=`, `! said "r2_broad_copies="`, isolated project never read, stand-ins.
- **r2.6d** (its first payload holds only the two R2 names and ends in `privileged_empty`): add `said "verdict=r2_broad_copy_present names=CF_API_TOKEN_R2_SOLEUR,CF_API_TOKEN_R2 "` — pins the placement before the `privileged_empty` refusal.
- **p_r2i_17**: field loop over `r2_account_tokens=delivered doppler_token_tf=delivered`; add `! said "r2_broad_copies="`.
- Comments made false by the change, rewritten in the same edit: the r2.6 comment, `p_r2i_7`'s header ("a differing broad R2 copy only warns") and its `# Control: ... -> no warning` line, and `p_r2i_8`'s header ("reports the broad copies").
- `r2_row` descriptions for r2i.7, r2i.8, r2i.17 rewritten to the new assertions.
- New mutants in the `tierb` arm (none exist today; each must change exactly one line and be caught). Register them in the post-r2i mutant block next to `(G2.5)` — NOT with mutants (a)-(m), which run before `p_r2i_8` is defined, so `declare -F` would refuse them as `HARNESS-BLIND`:
  - `(w1) broad-copy warning disarmed` — `[[ -z "$r2_broad_present" ]] ||` → `true ||` → `p_r2i_8`.
  - `(w2) broad-copy match case-sensitive` — `(.key | ascii_upcase) == $n` → `.key == $n` → `p_r2i_8` (`lower`).
  - `(w3) broad-copy warning names only the first` — anchor on the only `tierb` line that starts with `| tr` (three other `tierb` lines end `| paste -sd, -)"`): `'s/^(\s*\| tr -c .*) \| paste -sd, -\)"$/$1 | head -1)"/'` → `p_r2i_8` (`present`).
  - `(w4) broad-copy warning only on opt-in` — `[[ -z "$r2_broad_present" ]] ||` → `[[ -z "$r2_broad_present" || "$r2_opted" != true ]] ||` → `p_r2i_8` (non-opted worlds).
  - `(w5) broad-copy warning prints the value` — literal regex with the trailing-backslash anchor (without it, `| .key'` also matches a comment and the `r2_aliased`/`dtf_aliased` lines): `'s/\| \.key\x27 \\$/| .value\x27 \\/'` → `p_r2i_8` (names assertion).
  - `(w7) broad-copy warning always on opt-in` — `[[ -z "$r2_broad_present" ]] ||` → `[[ -z "$r2_broad_present" && "$r2_opted" != true ]] ||` → `p_r2i_7` (`[clean]`).
  - `(w9) alias exclusion case-sensitive again` — `(.key | ascii_upcase | IN($names[]) | not)` → `(.key | IN($names[]) | not)` on the `r2_aliased` jq line → `p_r2i_7` (`[lower-equal]`).
  - `(w8) broad-copy warning moved below privileged_empty` cannot be a one-line mutant; r2.6d's placement assertion is its guard (run once by hand during RED: move the block, see r2.6d go red).
  - `(w6) broad-copy warning counts an empty value` — drop ` and .value != ""` → `p_r2i_8` (`empty`).
  - Each mutant's regex is unique in the `tierb` range; if `r2_mutant` reports "changed N lines, want exactly 1", re-anchor, never loosen the helper.
- `MIN_ASSERTIONS` 411 → 419 expected (+8 mutants: w1-w7 and w9; the new worlds and r2.6d's clause are in-row, net 0), with a dated history line written AFTER a measured run:
  `# 411 -> <measured> (2026-12-10, #13623 R2-O4 follow-up): mutants w1-w7, w9 (8); r2.6, r2.6d, r2i.1, r2i.7, r2i.8, r2i.17 reshaped in place (net 0). Measured: <N> ran, rows 8.8 and 9 skipped.`
  Never lower the floor.

### Phase 3 — Runbook (`infra-credential-tiers-8209.md`)

3.1 §R2 account tokens: replace "The `r2_broad_copies=` field (#13623-B)" with "The `r2_broad_copy_present` warning (#13623, after R2-O4)": what it names, that it is not a refusal, the fix (delete the named key), and ONE dated sentence covering both removals: *Removed 2026-12-10 (#13909): the `r2_broad_copies=` field and the `r2_broad_copy_differs` warning (a differing copy is a present copy); a loader from before that merge still prints them.*

3.2 "Refusals, by verdict": replace the `r2_broad_copy_differs` bullet with the `r2_broad_copy_present` bullet (no separate dated note; 3.1 carries it).

3.3 The one-field grep → `grep -oE '(r2_account_tokens|doppler_token_tf)=[a-z]+'`.

3.4 Symptom map, `r2_account_tokens=delivered`: the only copy is in `soleur-r2-account-tokens/prd`; rotate it there and never re-create it in `soleur-infra-privileged/prd` (R2-O4, 2026-12-10).

3.5 `doppler_token_tf_aliased` bullet: replace the pointer to "the pre-merge alias sweep" with one line pointing at the R2-O4 Done record (3.8), which holds the recovery ref.

3.6 `CF_API_TOKEN_R2` rotation-table row: reduce the dated note to "set the new value only in `soleur-r2-account-tokens/prd`; never re-create the copy in `soleur-infra-privileged/prd` (R2-O4 deleted it, 2026-12-10)".

3.7 Residuals, #13623 entry: add `*Update 2026-12-10 (R2-O4):*` — the broad copies are deleted; #13623 closes after #13909 merges; the remaining Doppler-level route is the two-hop `DOPPLER_TOKEN_TF` route, #13790; the issue-filing check is #13912.

3.8 R2-O4 row: replace the step list (1)-(4) and "Its follow-up change ..." with a dated **Done** record: (a) printed `0` at <UTC> (#13623 comment <id>); (b) run <URL>, workflow, job, event, conclusion `success`, `r2_account_tokens=delivered r2_broad_copies=absent`, read from annotations; the follow-up change is #13909. Recovery ref for the retired procedure: `git show 2b999e179dd2:knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`. The (b) values are filled in only after the checker prints `OBSERVED` (Phase 6).

3.9 Delete §The merging session's checks, before PR-B merges (the `r2_premerge_checks` fence and its "Why each one" text) and §R2-O4: before the delete (the `r2_o4_precondition` fence and its trailing paragraph). Leave one short dated line per section: what it gated, that it passed (cite the #13623 comment of 2026-12-10T01:44Z for `r2_premerge_checks`; the Phase 0.1 comment for the delete), and "procedure and recovery ref: the R2-O4 Done record". The R2-O4 Done record (3.8) is the single place holding the `git show` ref and the note that check 2 (exactly one read token `gha-r2-account-tokens`) has no on-demand form any more while checks 1, 3 and 5 run on every opted-in job as loader refusals.

3.10 Rename §R2-O4: the alias sweep → §R2 alias sweep (names-only); drop "Before R2-O4" and the "same comparison as the `DOPPLER_TOKEN_TF` sweep above" reference. Print two lists: `r2-broad-copies:` — every broad key with `k.upper() in names and v` (non-empty, any case, as the loader warning), each tagged `equal` or `differs` against the isolated value of `k.upper()` — and `r2-aliases:` — every other broad key with `v in vals`. Clean config: `r2-broad-copies: none` and `r2-aliases: none`. Harden it: add `"--no-fallback"` to the `doppler secrets download` argv (no on-disk copy of either config) and run it as `python3 -I -c` (a stray `json.py` in the working directory cannot load into a process holding both tokens); apply the same `--no-fallback` to any other in-process download block left in the runbook. Wire it to the warning: 3.1/3.2 tell the operator to run the sweep after an `r2_broad_copy_present` warning, and to rotate the token in `soleur-r2-account-tokens/prd` (not only delete the broad key) when a copy is tagged `equal` — the live token was then readable by every holder of the broad project's read token (security review finding 3).

3.11 Re-grep every pointer to removed text: `git grep -n -E 'r2_premerge_checks|merging session.s checks|R2-O4: before the delete|R2-O4: the alias sweep|r2_o4_precondition|r2_broad_copies|r2_broad_copy_differs|checks below|re-run before the merge' -- knowledge-base/engineering scripts .github`; each remaining hit is either a dated note or rewritten (R2-O1+O2 and R2-O3 rows point at "the pre-merge checks below").

Leave as-is (CTO Q5): the already-conditional "until R2-O4" sentences (overview dated note, `tfapply` paragraph, the residual-ledger sentence, `scripts/encryption-posture-ledger.json`).

### Phase 4 — Other consumers

4.1 `scripts/followthroughs/r2-soleur-token-expiry-13505.sh`: header comment (authoritative copy; R2-O4 deleted the broad copy on 2026-12-10) and RE-MINT comment (drop the `r2_broad_copy_differs` clause); printed bullet becomes "Write the new value to soleur-r2-account-tokens/prd only: it is the one copy, and the infra jobs read it. Never re-create CF_API_TOKEN_R2_SOLEUR in soleur-infra-privileged/prd (R2-O4, #13623, deleted it there)." Same text in the pinned heredoc of `.test.sh`. Re-check the header-line rule (only comments and blank lines between line 1 and `set -uo pipefail`).

4.2 `scripts/lib/doppler-read.sh` `tfapply` comment: keep the order; "the isolated project is outermost so its values beat any copy in soleur-infra-privileged/prd; R2-O4 deleted the broad copies on 2026-12-10, and the order still guards against a re-added one". Comment only; `doppler-read.test.sh` reads the exec line, which does not change.

4.3 ADR-241: new amendment `### 2026-12-10 (#13623 R2-O4): the broad R2 copies are deleted; a re-added one is reported`, appended after the last entry on the rebased tree — since #13876 merged (d912d7651e) that is `### 2026-12-10 (#13824, #9294): native /rotate merged; ...` (chronological) — R2-O4 done (evidence refs), field and warning retired by #13909, `r2_broad_copy_present` replaces them (CTO ruling), the residual after R2-O4 is now in force and bounded by #13790's two-hop route, follow-up #13912. Pointer lines in the 2026-12-08 entry after the warning sentence ("No fallback, every failure named" bullet) and the notice-field sentence ("The DOPPLER_TOKEN_TF withhold" bullet), in the ADR's existing pointer format and indented as bullet continuations so the list does not break: `  > **Amended 2026-12-10 (#13909):** see the 2026-12-10 entry.` The 2026-12-08 body is otherwise unchanged. Status unchanged. If #13876 (also editing ADR-241) merges first, rebase and keep both entries in date order.

4.4 `model.c4` edge `github -> doppler "R2 account tokens (#13623-B, ADR-241 D11): ..."`: "which stay until owner step R2-O4" → "deleted at owner step R2-O4 (2026-12-10); a re-added copy is never exported and draws the loader's names-only broad-copy warning" (no loader verdict string in C4 prose: it would give the loader's message text another reader). Regenerate `model.likec4.json` with `bash plugins/soleur/scripts/render-c4-model.sh` and commit both; `git status` must then show no change under `plugins/soleur/`.

Not edited: `apps/web-platform/infra/variables.tf` (deferred to #13912: a comment edit there starts a production push apply on merge, which would run after the field is gone).

### Phase 5 — Gates (host is memory-contended: CI is the gate)

5.1 Locally, in the foreground, no `timeout` shorter than the suite, never as a harness background shell, `TMPDIR=/var/tmp`:
`bash .github/actions/infra-credentials/infra-credentials.test.sh` and
`bash scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh`.
5.2 Push; CI runs the affected set (`scripts/lib/test-affected-paths.sh` maps the loader to the three prose-reading suites, the census, the C4 render byte-diff). A red reader suite is fixed at its anchor, never by rewording the warning into ambiguity.

### Phase 6 — Pre-merge evidence and merge (owner-gated)

6.1 Re-run the (b) checker until it prints `R2-O4 (b): OBSERVED run=<id>`. If a candidate run concluded `failure`, read its annotations and wait for the next run; never dispatch to hurry it. Stop condition: after two candidate runs that show `r2_account_tokens=delivered r2_broad_copies=absent` but `conclusion=failure` (the drift web leg has `exit 1` steps unrelated to the loader), stop polling and put both run ids in front of the owner with the failing step names; the `success` bar does not drop.
6.2 Fill the R2-O4 row's Done record with the observed run (3.8); post the same evidence on #13623; push; CI green.
6.3 Mark ready. Ask the owner for a typed go naming the exact command `gh pr merge 13909 --squash`. No `--auto`, no auto-merge.
6.4 After merge: confirm on `main`; close #13623 with a comment citing (a), (b), and #13909 (verify state with `gh issue view 13623 --json state` before asserting it).

### Verification (b) checker (plan/tasks only — never copied into the runbook)

Read-only. Prints names and states only.

```bash
r2_o4_b_check() {
  local spec wf job ev run head jid c st
  git fetch -q origin main || { echo "R2-O4 (b): NOT YET (git fetch failed)"; return 1; }
  for spec in 'apply-web-platform-infra.yml|apply|push' \
              'scheduled-terraform-drift.yml|drift-check (apps/web-platform/infra)|workflow_dispatch'; do
    IFS='|' read -r wf job ev <<<"$spec"
    while read -r run head; do
      [ -n "$run" ] || continue
      git merge-base --is-ancestor 0b59b99f87 "$head" 2>/dev/null || continue
      jid=$(gh run view "$run" --repo jikig-ai/soleur --json jobs -q ".jobs[]|select(.name==\"$job\")|.databaseId" 2>/dev/null)
      [ -n "$jid" ] || continue
      c=$(gh api "repos/jikig-ai/soleur/actions/jobs/$jid" --jq .conclusion 2>/dev/null)
      st=$(gh api --paginate "repos/jikig-ai/soleur/check-runs/$jid/annotations?per_page=100" \
             --jq '.[]|select(.title=="infra-privileged")|.message|select(startswith("source="))' 2>/dev/null \
           | grep -oE '(r2_account_tokens|r2_broad_copies)=[a-z]+' | LC_ALL=C sort | paste -sd' ' -)
      echo "$wf::$job run=$run event=$ev conclusion=${c:-none} state=${st:-none}"
      if [ "$c" = success ] && [ "$st" = "r2_account_tokens=delivered r2_broad_copies=absent" ]; then
        echo "R2-O4 (b): OBSERVED run=$run"; return 0
      fi
    done < <(gh run list --repo jikig-ai/soleur --workflow "$wf" --branch main --event "$ev" \
               --status completed --limit 5 --json databaseId,headSha -q '.[]|"\(.databaseId) \(.headSha)"')
  done
  echo "R2-O4 (b): NOT YET"; return 1
}
```

`r2_broad_copies=absent` can only be printed after the delete and only by the #13788 loader, so no
time anchor is needed. The check must run before this PR merges; afterwards `main`'s loader no longer
prints the field and the checker can only say `NOT YET`.

## Files to Edit

- `.github/actions/infra-credentials/action.yml`
- `.github/actions/infra-credentials/infra-credentials.test.sh`
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`
- `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (regenerated)
- `scripts/followthroughs/r2-soleur-token-expiry-13505.sh`
- `scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh`
- `scripts/lib/doppler-read.sh` (comment only)

## Files to Create

None.

## Open Code-Review Overlap

None. (Open `code-review` issues were searched for each path above; no body names them.)

## Guard Contract

### Guard 1 — r2_broad_copy_present warning

**Property.** Every run of the loader's Tier-B arm whose `soleur-infra-privileged/prd` payload holds a non-empty value under a key whose upper-cased name is in `R2_NAMES` prints one `::warning title=infra-privileged::verdict=r2_broad_copy_present` line naming every such key and no value; a payload with no such key prints no such line.

**Assembly.** One chokepoint: the `r2_broad_present` jq over `$payload` in the Tier-B arm, right after the `r2_aliased` refusal (before the `dtf_aliased`, `doppler_token_tf_absent` and `privileged_empty` refusals), matched by `(.key | ascii_upcase) == $n` for each `$n` in `R2_NAMES` — the same name rule as the generic-export skip (`${k^^}` against `R2_NAMES`). `R2_NAMES`/`R2_NAMES_JSON` is the single name source; retiring `CF_API_TOKEN_R2` (runbook "Retiring a token") drops it from both the skip and this warning at once. The narrow (deploy-channel) and legacy arms never read the broad project and are out of the property. Pinned by `p_r2i_8` (five worlds), `p_r2i_7` (opted-in worlds) and `r2.6` (absent, not opted in). Every row below is a registered `r2_mutant`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `(w1)` the echo is disarmed (`[[ -z ... ]] ||` → `true ||`) — the guard's own dispatch | RED (`p_r2i_8` present/partial/lower) |
| 2 | `(w3)` the list keeps only the first match (`paste -sd, -` → `head -1`, anchored on the `\| tr` line) — a second member after a compliant first | RED (`p_r2i_8` present) |
| 3 | `(w2)` the match is case-sensitive (`(.key \| ascii_upcase) == $n` → `.key == $n`) — second spelling of a member | RED (`p_r2i_8` lower) |
| 4 | `(w4)` the warning fires only on opt-in (`\|\| "$r2_opted" != true` added to the `[[ -z ]]` test) | RED (`p_r2i_8`, non-opted worlds) |
| 5 | `(w5)` the value is printed instead of the key (`\| .key'` → `\| .value'`) | RED (`p_r2i_8` names assertion) |
| 6 | `(w6)` an empty value counts as a copy (drop ` and .value != ""`) | RED (`p_r2i_8` empty) |
| 7 | `(w7)` the warning fires on every opted-in run (`&& "$r2_opted" != true` added to the `[[ -z ]]` test) — must-stay-silent input | RED (`p_r2i_7` `[clean]`) |
| 9 | `(w9)` the alias by-name exclusion is case-sensitive again (a second spelling of an excluded member) | RED (`p_r2i_7` `[lower-equal]`) |
| 8 | (by hand, RED phase) the warning block moved below the `privileged_empty` refusal — an ORDER property, so a reorder row, not a delete row | RED (r2.6d) |

**Harness rows** (one-time checks during the RED phase, not registered rows; the generic `declare -F` refusal `HX.r2-dispatch` already covers an undefined predicate):

| # | Suite edit | Expected |
|---|---|---|
| H1 | `p_r2i_8`'s `absent` world temporarily asserts the warning IS present | RED on the real loader (proves the world can fail) |
| H2 | must-PASS non-canonical inputs: the `lower`, `partial` and `empty` worlds | GREEN on the real loader |

**Anchor.** `MIN_ASSERTIONS` moves 411 → 419 (measured) in the same diff as the eight mutants; a merge-base diff of the history comment shows the ratchet. The floor is absolute and only rises.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly — the change is in the operator's CI credential loader. A loader that exits non-zero would stop the three R2 jobs (push apply of the web-platform root, deploy-pipeline-fix apply, the web leg of the drift check), delaying infra changes that reach users.
- **If this leaks, the user's data is exposed via:** an R2 account token printed into a public Actions log would expose every R2 bucket (workspace LUKS headers among them). The warning prints key names only; values stay masked by the existing per-line mask loop, and the new jq emits only `.key` (it reads `.value` only for an emptiness test).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the diff removes an informational field and adds a names-only warning; no new value path, no new reader, no new delivery.

`threshold: none, reason: the touched loader path only removes a notice field and adds a names-only warning over an already-masked payload; no secret value is read into a new output.`

## Observability

```yaml
liveness_signal:
  what: the loader's final Tier-B notice (::notice title=infra-privileged::source=tier_b ...) and the new ::warning verdict=r2_broad_copy_present, posted as check-run annotations
  cadence: per run of every Tier-B loader job; the drift web leg twice daily
  alert_target: check-run annotations on the job (read with the runbook's annotations query); issue-filing follow-up is #13912
  configured_in: .github/actions/infra-credentials/action.yml
error_reporting:
  destination: GitHub Actions annotations on the job (no Sentry surface for this CI step)
  fail_loud: a refusal is an ::error annotation with verdict= and a non-zero step exit; the warning is a ::warning annotation naming the keys
failure_modes:
  - mode: a broad R2 copy is re-added to soleur-infra-privileged/prd
    detection: ::warning verdict=r2_broad_copy_present names=<keys> on the next Tier-B run; R2 alias sweep (names-only) on demand
    alert_route: annotations now; issue filing deferred to #13912
  - mode: an alias of an isolated R2 value appears in the broad project
    detection: existing ::error verdict=r2_account_tokens_aliased on every opted-in run (non-opted runs cannot compare and export it until then; accepted residual, ADR-241 2026-12-08, #13912)
    alert_route: failed job on main
  - mode: the warning is silently disarmed by a later edit
    detection: loader suite mutants w1-w7, w9 and the MIN_ASSERTIONS floor in CI
    alert_route: red required CI check
logs:
  where: GitHub Actions run logs and check-run annotations
  retention: GitHub Actions log retention for the repository (90 days default)
discoverability_test:
  command: grep -c verdict=r2_broad_copy_present .github/actions/infra-credentials/action.yml
  expected_output: "1"
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-241 with a new dated entry `2026-12-10 (#13623 R2-O4)` and two pointer lines in the
2026-12-08 entry (Phase 4.3). No new ADR: the decision (isolated project, no fallback) is unchanged;
this records that R2-O4 completed and how a re-added copy is reported. Status unchanged.

### C4 views

Container view: the `github -> doppler` "R2 account tokens" edge prose changes (Phase 4.4). Checked
against `model.c4`, `views.c4`, `spec.c4`: actors (operator, GitHub Actions), systems (Doppler,
Cloudflare R2) and the access relationship (three opted-in jobs read the isolated project) are
already modeled; no element, edge or view include is added, only the edge description that R2-O4
falsified. No cardinality in edge prose changes; `plugins/soleur/test/c4-count-parity.test.sh` and the
render byte-diff run in CI.

### Sequencing

Not applicable: the state the ADR entry describes is true at merge (R2-O4 already ran).

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling change (CI credential loader, runbook, follow-through probe text).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Delete ... the loader's `r2_broad_copies` notice field" [brief] | Phase 1.4-1.5 | mapped (field removed; replaced by a names-only warning per CTO Q3) |
| 2 | "and the `r2_broad_copy_differs` warning in .github/actions/infra-credentials/action.yml" [brief] | Phase 1.2 | mapped |
| 3 | "their rows in .github/actions/infra-credentials/infra-credentials.test.sh" [brief] | Phase 2 | mapped (assertions removed; rows kept per CTO Q2) |
| 4 | "and the runbook paragraphs on both (including the r2_o4_precondition function's dependence on r2_broad_copies=present, which becomes historical)" [brief] | Phase 3.1-3.4, 3.8-3.9 | mapped |
| 5 | "Use `Ref #13623` in the PR body, NOT Closes" [brief] | Phase 6, frontmatter `closes: none` | mapped |
| 6 | "that observation must happen BEFORE this PR merges" [brief] | Phase 0.2, 6.1, (b) checker | mapped |
| 7 | "the PR merge waits for that observation and for the owner's typed go naming the merge command" [brief] | Phase 6.3 | mapped |
| 8 | "never arm auto-merge; never print token values" [brief] | Phase 6.3, Phase 0.1, Guard 1 | mapped |
| 9 | "prefer CI as the gate over long local suites" [brief] | Phase 5 | mapped |
| 10 | "every other consumer of the two strings across the repo (hr-type-widening-cross-consumer-grep)" [brief] | Phase 4, Research Reconciliation | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Loader field + warning removal | "Delete what only R2-O4's window needed" | asked |
| `r2_broad_copy_present` warning | — | inferred — justification: CTO ruling Q3; removal alone makes a re-added copy invisible (learning 2026-12-10); User-Challenge row filed |
| Retire `r2_premerge_checks` fence | "the r2_o4_precondition function ... becomes historical" | inferred — justification: CTO Q1; same un-passable-fence class as the named function |
| Alias sweep rename + widened match | — | inferred — justification: CTO Q1; on-demand form of the new property |
| Follow-through probe text | "every other consumer of the two strings across the repo" | asked (comment names the warning); printed text: inferred — CTO Q5, it instructs re-creating the deleted copy from 2027-02-01 |
| doppler-read.sh comment, ADR-241, C4 | "every other consumer of the two strings across the repo" | asked (ADR names both strings); doppler-read/C4: inferred — CTO Q5, prose R2-O4 falsified |
| Phase 0.1 (a) evidence comment | — | inferred — justification: CTO found no record of the delete on #13623; dated notes must cite evidence |

### Split Assessment

- Subsystems touched: 3 — `.github/actions/`, `knowledge-base/engineering/`, `scripts/`
- Planned files: 9 | Estimated changed lines: ~300
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge

- [ ] AC1. `git grep -n -E 'r2_broad_copies|r2_broad_copy_differs|r2_differs' -- .github scripts` returns only absence assertions in `infra-credentials.test.sh` and nothing in `action.yml` (excluding this plan, its tasks file and archived specs).
- [ ] AC2. The final Tier-B notice line in `action.yml` ends `r2_account_tokens=${r2_state} doppler_token_tf=${dtf_state}"`.
- [ ] AC3. The Observability `discoverability_test` prints `1`; the warning sits right after the `r2_aliased` refusal, outside any opt-in `if`, and its jq selects `.key`, never `.value`.
- [ ] AC4. The loader suite exits 0 locally and in CI with `MIN_ASSERTIONS=419` (or the measured, higher value) and mutants w1-w7 and w9 each `caught`.
- [ ] AC5. Rows r2.6, r2i.1, r2i.7, r2i.8, r2i.17 still exist; r2i.8 runs five worlds (present, partial, absent with a near-miss key, lower, empty); r2i.7 adds `[clean]` and `[lower-equal]`; r2.6d pins the warning before `privileged_empty`; the warning line is pinned with its full `::warning title=infra-privileged::` prefix and a count of 1; every absence check names a full token (`r2_broad_copies=`, `verdict=r2_broad_copy_differs`, `verdict=r2_broad_copy_present`).
- [ ] AC6. The runbook contains no `r2_o4_precondition()` or `r2_premerge_checks()` definition; each retired section has a dated note with `git show 2b999e179dd2:knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`.
- [ ] AC7. The runbook's R2 alias sweep prints `r2-broad-copies:` (non-empty `k.upper() in names`, tagged `equal`/`differs`) and `r2-aliases:` lists, passes `--no-fallback`, runs under `python3 -I`, and its heading no longer starts `R2-O4:`.
- [ ] AC8. `git grep -n 'also set CF_API_TOKEN_R2_SOLEUR' scripts/` returns nothing; the follow-through suite exits 0.
- [ ] AC9. ADR-241 has a `### 2026-12-10 (#13623 R2-O4)` entry and two `Amended 2026-12-10 (#13909)` pointer lines in the 2026-12-08 entry; the 2026-12-08 body is otherwise byte-identical (`git diff` shows only the two added lines there).
- [ ] AC10. `model.c4` no longer contains `which stay until owner step R2-O4`; `model.likec4.json` is regenerated and the CI render byte-diff is green.
- [ ] AC11. `git diff --name-only origin/main...HEAD` lists exactly the 9 Files to Edit plus this plan and `knowledge-base/project/specs/feat-one-shot-13623-r2-broad-copy-field-removal/*` — nothing under `apps/web-platform/infra/` (push apply) or `plugins/soleur/` (`web-platform-release.yml` push deploy), so the merge alone mutates no production surface.
- [ ] AC12. #13623 carries a comment with the (a) names-only result (`0`) and a comment with the (b) checker's `OBSERVED` line and run URL, both posted before the merge go is requested.
- [ ] AC13. The runbook's R2-O4 row holds the dated Done record with the (b) run id, workflow, job, event, conclusion and both fields.
- [ ] AC14. PR body contains `Ref #13623` and no `Closes #13623` / `Fixes #13623`; auto-merge is not enabled (`gh pr view 13909 --json autoMergeRequest -q .autoMergeRequest` prints `null`).
- [ ] AC15. The owner's typed go names `gh pr merge 13909 --squash` before it runs.

### Post-merge

- [ ] AC16. `gh issue view 13623 --json state` shows `CLOSED` after a closing comment citing (a), (b) and #13909.
- [ ] AC17. The next Tier-B loader run on `main` prints a notice without `r2_broad_copies=` and no `r2_broad_copy_present` warning (read from annotations).

## Test Scenarios

1. Not opted in, broad copies absent → rc 0, `r2_account_tokens=withheld doppler_token_tf=`, no field, no warning, stand-ins.
2. Not opted in, both broad copies present → rc 0, withheld, warning names both, isolated project never read.
3. Not opted in, one present → warning names exactly that one.
3b. Not opted in, `CF_API_TOKEN_R2` present with an empty value → no warning.
4. Not opted in, only a lower-case `cf_api_token_r2` → warning names exactly `cf_api_token_r2`; it is not exported.
5. Opted in, broad copies differ from isolated → rc 0, isolated values delivered, warning names both, no `r2_broad_copy_differs`.
6. Opted in, broad copies equal isolated → rc 0 (by-name alias exclusion holds), isolated delivered, warning present.
6b. Opted in, broad copies absent (production today) → rc 0, isolated delivered, no warning.
6c. Opted in, lower-case `cf_api_token_r2` equal to the isolated value → rc 0, isolated delivered, warning names `cf_api_token_r2`, no `aliased` refusal (CTO Q6).
6d. Not opted in, payload of only the two R2 names → warning printed, then `privileged_empty`.
7. Opted in, another broad key equals an isolated value → `r2_account_tokens_aliased` refusal (unchanged).
8. Mutants w1-w7 and w9 → each caught.
9. Follow-through probe prints the new bullet, exits 5, stderr empty.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- Do not merge before the (b) checker prints `OBSERVED`. After the merge `main`'s loader cannot print `r2_broad_copies=absent` and (b) becomes unobservable for good.
- Do not edit anything under `apps/web-platform/infra/`: it would start a production apply on merge, running the field-less loader, which can never serve as (b).
- Do not dispatch an apply to produce (b); wait for the drift leg (~06:00Z and ~18:00Z) or a push apply. Any dispatch needs the owner's typed go naming it.
- The warning text is input to other suites (learning 2026-12-09). Avoid "terraform plan/apply", "doppler (" and copying an existing loop line into the warning block.
- An absence check on `r2_broad_cop` would match `r2_broad_copy_present`; always name the full token.
- Never print a value: the new jq selects keys; Phase 0.1 uses `--only-names`; the (b) checker greps state fields only.
- Do not cap the loader suite with a `timeout` below its runtime, and do not run it as a harness background shell; the host is contended, so CI is the gate.
- The PR body's first line answers "does merging this alone mutate production?": **No** — no file under `apps/web-platform/infra/**`, `plugins/soleur/**` or another loader workflow's push `paths:` changes (AC11). Running `render-c4-model.sh` must not leave a change under `plugins/soleur/`.
- The warning interpolates Doppler key NAMES into a `::warning` line. `tr -c 'A-Za-z0-9_\n' '?'` plus `paste -sd, -` leaves no CR or LF in the joined list, so a crafted key name cannot open a second annotation line. Keep both on the same pipeline.
- "Never arm auto-merge" covers inherited state too: read `autoMergeRequest` on #13909 before asking for the merge go (AC14) and disable it if a prior run left it armed.
