---
title: "chore(ops): notify-only expiry warning for CF_API_TOKEN_R2_SOLEUR (Ref #13505)"
date: 2026-12-05
slug: chore-r2-soleur-token-expiry-followthrough
branch: feat-one-shot-r2-soleur-token-expiry-13505
issue: 13505
type: chore
lane: single-domain
domain: engineering
priority: p3
brand_survival_threshold: none
---

# chore(ops): notify-only expiry warning for CF_API_TOKEN_R2_SOLEUR

## Enhancement Summary

**Deepened on:** 2026-12-05
**Sections enhanced:** Files to Create, Acceptance Criteria, Guard Contract, Scope Check, Implementation Steps
**Agents used:** soleur:engineering:cto (forks 1-4), soleur:engineering:review:code-simplicity-reviewer,
soleur:engineering:review:test-design-reviewer

### Key Improvements
1. Suite is now specified as a copy of `legacy-cf-final-charge-13198.test.sh` (its full mutant battery,
   including `latetrace` and `stray`, which the first draft dropped), plus `expiry` and `credread` rows.
2. The separate "no doppler / no token expansion" source scan is cut; the pinned region is the closed set
   and the `credread` mutant proves it.
3. `verdict()` launches with the sweeper launcher's fixed PATH and requires empty stderr.
4. The public message drops bucket names and what-keeps-working (stale-prone pinned text).
5. Scope Check restructured to the Ask Mapping / Provenance / Split schema.

### Gates run
4.6 User-Brand Impact: pass (threshold none, scope-out bullet present, no sensitive path). 4.7 Observability:
pass (`grep` is an allowlisted verb, `probe-verb-gate.sh` rc 0; no shell metacharacters; literal "1").
4.11 Guard Contract: `lint-guard-contract.py` green. 4.12 Scope Check: one unfenced section, all three
subsections, `Recommendation:` present. 4.13 Task Design: no new autonomous surface (enrolls the existing
sweeper). 4.5/4.55/4.8/4.9/4.10: not triggered. Cited numbers checked live: #13199 open, #13416 merged
(`a74035757c`), #13211 merged (`ac626b2cde`), #7942 open, #7902 closed; label `follow-through` exists.

## Overview

Task 6.2c of the #13199 P2 work. Add a committed follow-through probe that warns on tracker #13505 while the
recorded expiry of the Soleur-account R2 token (2027-03-02) is 30 days away or less, plus its test suite and
registration, then enroll #13505 in the daily follow-through sweeper. The probe holds no credential, never
reads Doppler and never exits 0, so it can never close #13505.

Shape (CTO ruling 2026-12-05, below): a constant notify-only probe that prints a fixed message and exits 5.
The 30-day window is carried by the directive's `earliest=2027-02-01T00:00:00Z` (29 days before the
recorded expiry), which the sweeper checks before it even looks for the script. It follows the header and
exit-contract shape of `scripts/followthroughs/arm-token-revisit-12229.sh` (the brief's named model) and the
body and pinned-text test shape of `scripts/followthroughs/legacy-cf-final-charge-13198.sh` (the closest
sibling: a dated, input-free reminder from the same #13199 work).

## Research Insights

**Premise Validation.** #13505 is OPEN (labels `priority/p3-low,type/chore,domain/engineering,meta/machinery`,
no `follow-through` label yet); its body records the 2027-03-02 expiry and the 2026-12-04 CTO plan for this
probe. `a74035757c` is the #13199 P2 merge (#13416). The archived P2 tasks list this as open item 6.2c
(`knowledge-base/project/specs/archive/20261204-105440-feat-13199-p2-r2-soleur-buckets/tasks.md`) and the
ruling row "Review (architecture F1)" in that folder's `decision-challenges.md`. Collision pre-check: the only
open PR naming #13505 is #13579, this branch's own draft; one foreign `test-all.sh` process runs in another
worktree (do not run the full `scripts/test-all.sh` concurrently; run the single suite and the named lints).

**Sweeper exit contract** (`scripts/sweep-followthroughs.sh` header and its rc dispatch, plus
`knowledge-base/engineering/operations/runbooks/followthrough-convention.md` §notify-only sub-vocabulary):

| rc | open tracker | closed tracker |
|---|---|---|
| 0 | PASS: comments and **closes the issue** | no-op |
| 1 | FAIL comment, stays open | **reopens** |
| 2 / 3 / 5 | comment headed NOT YET / CANNOT ESTABLISH / ACTION REQUIRED, stays open | 5 comments without reopening; 2 and 3 silent |
| other (incl. 78 xtrace, 124 timeout -> 3) | TRANSIENT comment | silent |

So "never exits 0" is exactly the property that keeps the probe from closing #13505 (its drift-coverage ACs
are still open), and "never exits 1" keeps a closed #13505 from being reopened. The sweeper runs the
`earliest=` gate (sweep-followthroughs.sh, `earliest=... not yet reached -- skipping`) BEFORE the script
existence/exec-bit checks, so enrolling #13505 before this PR merges is safe. The probe runs under a launcher
that passes only `PATH`, `HOME` and `SOLEUR_FT_EARLIEST`; with no `secrets=` clause it holds no credential.

**Property List.**
1. From 2027-02-01 until a person acts, #13505 receives a daily ACTION REQUIRED comment naming the
   2027-03-02 expiry of `CF_API_TOKEN_R2_SOLEUR` and what breaks at expiry.
2. The probe can never close #13505 (no exit 0) and never reopen it (no exit 1).
3. The probe never reads Doppler or any secret and prints no token value (it prints only the variable NAME).
4. The probe's suite runs in CI (registered in `scripts/test-all.sh` and the shard manifest), so a regression
   of 2 or 3 reddens a required check.

**Cut List.**
- Date guard inside the probe (exit 2 before 2027-01-31, clock override, exit 3 on a bad clock) -> property 1
  -> already bought by the directive's `earliest=`; the runbook's "pin the window" rule targets probes that can
  exit 0. Cut by CTO ruling (Fork 1).
- Reading the live `expires_on` from Cloudflare/Doppler -> would need a privileged credential; that is
  #13505's own drift-coverage AC, out of scope here.
- Editing the "monitored nowhere yet" ledger comment in `apps/web-platform/infra/variables.tf` -> no property
  here; any merge under `apps/web-platform/infra/**` starts a production apply. Cut by CTO ruling (Fork 3); the
  #13505 drift-coverage PR updates it.

**Institutional learnings applied.**
- `2026-09-17-followthrough-directive-on-existing-issue-three-silent-traps.md`: the `follow-through` label is
  required, `script=` must be the full repo path, and a notify-only probe comments on every sweep (expected
  here: the daily repeat is the alert).
- `2026-06-05-followthrough-pr-body-prose-closes-keyword-autocloses-tracker.md`: the PR body must carry zero
  closing-keyword adjacencies to #13505 (`Ref #13505` only).
- `2026-12-01-a-reversible-follow-through-probe-got-a-full-guard-review.md`: keep the probe contract small
  (one exit code); no fix round on P3-only review findings.
- Convention: header states exit semantics, credential posture and a RETIREMENT census; the
  `# soleur:followthrough-stub v1` sentinel and the xtrace refusal (exit 78) directly below `set -uo pipefail`
  (`scripts/lint-shell-trace-credential-refusal.py`); mode 100755 (`scripts/followthrough-exec-bit.test.sh`);
  no `${VAR:?}` (`scripts/lint-followthrough-varq-ban.sh`).

**Registration mechanics.** `scripts/test-all.sh` enumerates suites by hand (an unregistered `.test.sh` is an
orphan); add a `run_suite "scripts/r2-soleur-token-expiry-13505" bash scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh`
line with a one-line comment next to the `legacy-cf-final-charge-13198` entry. Then
`python3 scripts/regenerate-shard-manifest.py --incremental --write` adds the paired rows to
`scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv` (floor weight; incumbents pinned verbatim),
per `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`. Consumer: `run_suite()` in
`scripts/test-all.sh` runs the suite, and the CI `test-scripts` matrix selects it per leg through
`SCRIPTS_SHARD=k/N` against `suite-shard-legs.tsv` (test-all.sh §"Shard partition: --enumerate and
SCRIPTS_SHARD (#7902)"); a registered label with no manifest row is what the incremental regen prevents.

## Decisions (CTO ruling, 2026-12-05)

Recorded in `knowledge-base/project/specs/feat-one-shot-r2-soleur-token-expiry-13505/decision-challenges.md`.

1. Unconditional `exit 5`, no in-probe date guard; `earliest=2027-02-01T00:00:00Z` is the only gate (an edited
   `earliest=` can only make it warn sooner, since it never exits 0).
2. One fixed message every day; it states the fixed date both ways (re-mint before 2027-03-02; from that date
   every default push-apply plan, its manual rerun and the scheduled drift plan fail).
3. Leave `apps/web-platform/infra/variables.tf` untouched in this PR.
4. Header names two triggers. On re-mint: one PR updates the recorded expiry (message and header) and the
   `earliest=` in the #13505 directive (new expiry minus 30 days). When #13505 closes: remove the label first,
   then delete every site (RETIREMENT census).

## Files to Create

- `scripts/followthroughs/r2-soleur-token-expiry-13505.sh` (mode 100755). Header: tracker, NOTIFY-ONLY,
  exit semantics (5 always, 78 under xtrace, never 0 or 1 and why), credential posture "none" (no arguments,
  files, environment reads, network, Doppler; no `secrets=`; the earliest= gate), the re-mint trigger, and the
  RETIREMENT census (this file, its `.test.sh`, the `run_suite` line and comment in `scripts/test-all.sh`, the
  rows in `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`, the directive and label on #13505;
  then `git grep r2-soleur-token-expiry-13505`). Body: `set -uo pipefail`, the xtrace refusal, the stub
  sentinel, one `printf '%s\n'` of the fixed message, `exit 5`. Message content: ACTION REQUIRED first line
  naming `CF_API_TOKEN_R2_SOLEUR` (Doppler `soleur-infra-privileged/prd`) and its recorded expiry 2027-03-02;
  one line on what fails from that date (every default push-apply plan, its manual rerun and the scheduled
  drift plan); that the re-mint is a typed-go owner action and the follow-up is one PR updating the recorded
  date here plus the directive's `earliest=`; that the comment repeats daily until then. (Bucket names and
  what-keeps-working are left to #13505's body: pinned public text that can go stale before it is read.) No `@`, no `<!--`, no
  line starting with `+` or `::`, under 3500 bytes.
- `scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh`: a copy of
  `legacy-cf-final-charge-13198.test.sh` with the probe name, the `SOLEUR_FT_EARLIEST` value
  (`2027-02-01T00:00:00Z`), the embedded pinned text and the word-matching mutants adapted. Same parts: the
  `pinned()` extractor (line 1 + `set -uo pipefail`..EOF, and `LC_ALL=C grep -a` over the header for
  non-comment lines), one `verdict()` judge for the real probe and every mutant, the helper self-test, the
  synthetic `exit 0` self-test, `mutate()` (a mutant that does not land is a failure; a kill counts only when
  `verdict()` prints exactly the row's expected clause), and the assertion floor. Two deltas from 13198
  (deepen review): `verdict()` launches with the sweeper launcher's fixed
  `PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin` (`scripts/sweep-followthroughs.sh`,
  `env = {b"PATH": ...}`) instead of the caller's `$PATH`, and captures stderr separately and requires it empty.
  No separate "no doppler / no token expansion" source scan: the pinned region is the closed set that enforces
  the no-credential property (the `credread` mutant proves a credential read fails it).

## Files to Edit

- `scripts/test-all.sh`: one `run_suite` line plus a one-line comment beside the
  `legacy-cf-final-charge-13198` entry.
- `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`: rows written by the incremental regen only.

## Open Code-Review Overlap

1 open scope-out touches these files: #7942 (two `*.mutation.sh` batteries under `plugins/soleur/test/` run in
no gate; names `scripts/test-all.sh`). **Acknowledge:** a different concern (unregistered batteries elsewhere);
this PR only adds one `run_suite` line and does not touch those batteries.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "adding the notify-only follow-through script scripts/followthroughs/r2-soleur-token-expiry-13505.sh" | Files to Create 1 | mapped |
| 2 | "(plus a sibling .test.sh)" | Files to Create 2 | mapped |
| 3 | "modelled on scripts/followthroughs/arm-token-revisit-12229.sh and its test" | header/exit contract from 12229; body and suite from 13198 (CTO Fork 1) | mapped |
| 4 | "It exits 5 within 30 days of 2027-03-02 ... and never exits 0" | constant `exit 5` + `earliest=2027-02-01T00:00:00Z`; exit0/exit1 mutants | mapped |
| 5 | "add the follow-through label and the directive ... to issue 13505" | Implementation Step 6 | mapped |
| 6 | "use "Ref #13505" in the PR body, never Closes" | Implementation Step 5, AC 7 | mapped |
| 7 | "Never print token values" | no secret read; suite source check; AC 4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Probe file | "notify-only follow-through script" | asked |
| Suite file | "plus a sibling .test.sh" | asked |
| `run_suite` line in `scripts/test-all.sh` + incremental shard rows | (none) | inferred — justification: `scripts/test-all.sh` enumerates suites by hand, so an unregistered `.test.sh` never runs in CI and the asked-for test would gate nothing; both precedents (12229, 13198) register the same way |
| Label + directive on #13505 | "add the follow-through label and the directive" | asked |

### Split Assessment

- Subsystems touched: 1 — `scripts/`
- Planned files: 5 (2 new, 3 edited) | Estimated changed lines: ~200 (probe ~50, suite ~130, registration ~5)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Implementation Steps

1. Write `r2-soleur-token-expiry-13505.test.sh` first (RED: probe missing).
2. Write the probe; `chmod 755`; run `bash scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh` until green.
3. Register in `scripts/test-all.sh`; run `python3 scripts/regenerate-shard-manifest.py --incremental --write`;
   confirm the diff in both `.tsv` files is exactly one added row each.
4. Run the lints that scan probes: `bash scripts/followthrough-exec-bit.test.sh`,
   `bash scripts/lint-followthrough-varq-ban.sh`, `python3 scripts/lint-shell-trace-credential-refusal.py`
   (or its `.test.sh`).
5. Ship the PR with body `Ref #13505` (and `Ref #13199`), no closing keyword anywhere.
6. Post-PR enrollment (no typed go needed; label and body edit only, no mint/revoke/Doppler/dispatch):
   `gh issue edit 13505 --add-label follow-through`, then rewrite the body via
   `gh issue view 13505 --json body --jq .body > <tmp>` + append the single line
   `<!-- soleur:followthrough script=scripts/followthroughs/r2-soleur-token-expiry-13505.sh earliest=2027-02-01T00:00:00Z -->`
   outside any code fence + `gh issue edit 13505 --body-file <tmp>`. Verify with
   `gh issue view 13505 --json labels,body` that the label is present and the directive appears exactly once.

## User-Brand Impact

**If this lands broken, the user experiences:** nothing directly; the owner gets no reminder, the R2 token
expires on 2027-03-02 unnoticed, and every default infra push-apply (plus its rerun and the scheduled drift
plan) fails until a re-mint, delaying fixes that ride infra merges.
**If this leaks, the user's data is exposed via:** no vector: the probe holds and reads no credential and prints
only the variable name and a date into a public issue comment.
**Brand-survival threshold:** none
- threshold: none, reason: an input-free reminder script with no credential, no network and no user data; no
  changed file matches the preflight sensitive-path regex.

## Acceptance Criteria

- [x] `scripts/followthroughs/r2-soleur-token-expiry-13505.sh` exists, is committed mode 100755, and under
      `env -i PATH="$PATH" HOME=/nonexistent SOLEUR_FT_EARLIEST=2027-02-01T00:00:00Z` exits 5 printing a first
      line that starts `ACTION REQUIRED` and names `CF_API_TOKEN_R2_SOLEUR` and `2027-03-02`.
- [x] Under `bash -x` it exits 78 and prints no part of the message.
- [x] No code path exits 0 or 1: the suite's `exit0`, `exit1`, `earliest` and `date` mutants are each killed
      with their exact expected clause.
- [x] The probe reads no credential: the pinned region contains no environment read, and the `credread` mutant
      (a `printenv CF_API_TOKEN_R2_SOLEUR` line before `exit 5`) is killed by the pin; the directive has no
      `secrets=` clause.
- [x] `bash scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh` exits 0 with every mutant killed and
      the assertion floor (1 probe row + one row per mutant) met; it is registered in `scripts/test-all.sh`, and `scripts/suite-shard-legs.tsv` /
      `scripts/suite-durations.tsv` each gain exactly one row from the incremental regen.
- [x] `scripts/followthrough-exec-bit.test.sh`, `scripts/lint-followthrough-varq-ban.sh` and the xtrace-refusal
      lint pass.
- [ ] PR body says `Ref #13505`; `gh pr view --json body` contains no closing keyword adjacent to `#13505`.
- [ ] After PR creation: #13505 carries the `follow-through` label and its body contains the directive exactly
      once, outside any code fence (`gh issue view 13505 --json labels,body`).

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling change (an input-free reminder probe for an
existing tracker).

## Observability

```yaml
liveness_signal:
  what: daily "Sweeper run: ACTION REQUIRED (exit 5, ...)" comment on #13505 from 2027-02-01
  cadence: every scheduled-followthrough-sweeper run after earliest=
  alert_target: issue #13505 comments (owner notifications)
  configured_in: "#13505 directive + .github/workflows/scheduled-followthrough-sweeper.yml"
error_reporting:
  destination: sweeper run log + #13505 comment (TRANSIENT / script-missing lines)
  fail_loud: true
failure_modes:
  - mode: probe deleted or not executable on main
    detection: sweeper's script-missing/exec-bit check after earliest; scripts/followthrough-exec-bit.test.sh in CI
    alert_route: sweeper run log + test-scripts shard red
  - mode: label or directive missing on #13505
    detection: gh issue view 13505 --json labels,body at enrollment time (post-PR step 6)
    alert_route: the implementer's verification step
  - mode: probe exits 0 and closes #13505
    detection: exit0 mutant in the suite (CI)
    alert_route: test-scripts shard red
logs:
  where: GitHub Actions logs of scheduled-followthrough-sweeper + #13505 comment history
  retention: Actions default (90 days); issue comments permanent
discoverability_test:
  command: grep -c -x 'exit 5' scripts/followthroughs/r2-soleur-token-expiry-13505.sh
  expected_output: "1"
```

## Guard Contract

### Guard 1 — r2-soleur-token-expiry-13505.test.sh

**Property.** As the sweeper launches it, the probe exits 5 with the pinned public-safe message, exits 78
without the message under xtrace, and has no path to exit 0 or 1.

**Assembly.** The single probe file: its shebang line, and everything from `set -uo pipefail` to EOF (the
pinned region); non-pinned lines may only be comments or blank. One `verdict()` judges the real probe and
every mutant, so the judge is the chokepoint; its clauses run in a fixed order (rc under the launcher, empty
stderr and public-safe output, rc and silence under xtrace, pinned text), and each clause has at least one
mutant whose expected text is that clause.

**Mutation matrix.** The 13198 battery, adapted, plus two rows from the deepen review. A row is killed only when
the copy differs from the probe AND `verdict()` prints exactly the expected clause.

| Mutant | Edit (to probe copy) | Expected clause |
|---|---|---|
| exit0 | `exit 5` -> `exit 0` | `rc 0 (want 5)` |
| exit1 | `exit 5` -> `exit 1` | `rc 1 (want 5)` |
| shebang | `bash` -> `bashh` on line 1 | `rc 127 (want 5)` |
| earliest | `[ -n "${SOLEUR_FT_EARLIEST:-}" ] && exit 0` directly before `exit 5` | `rc 0 (want 5)` |
| mention | `@someone` inserted into a message line | public-safe output clause |
| noxtrace | delete the `*x*)` arm | `rc 5 under xtrace (want 78)` |
| latetrace | move the xtrace refusal after the `printf` | `prints the message under xtrace` |
| date (dormant branch) | `printf -v n '%(%Y)T' -1; [ "$n" -gt 2090 ] && exit 0` before `exit 5` | pinned-text clause |
| evalword | an `eval` word smuggled into the printf argument list | pinned-text clause |
| noslash | drop one line-continuation backslash in the message | pinned-text clause |
| header | `: ok` inserted after the `# Credential posture:` line | pinned-text clause |
| stray | `: ok # \xff` inserted after the `# Credential posture:` line (needs `grep -a`) | pinned-text clause |
| expiry | `2027-03-02` -> `2027-03-20` in the message | pinned-text clause |
| credread | `printenv CF_API_TOKEN_R2_SOLEUR` directly before `exit 5` | pinned-text clause |
| appended | a second `printf` line after the compliant first (second member) | pinned-text clause |

**Harness rows.** (a) Helper self-test: `ok`/`bad` each counted once, else `[FATAL]`. (b) A synthetic `exit 0`
script must be judged exactly `rc 0 (want 5)`. (c) Every mutant row is matched on its exact clause, so a judge
that stops after its first clause leaves the `mention`, `latetrace` and pinned-text rows alive. (d) The
assertion floor equals 1 + the mutant count and is reported with `printf` + `exit`, not through the helpers.

**Anchor.** The pinned text lives in the suite and the probe; one diff can edit both, so this guard proves
consistency, not intent. The anchor outside the commit is PR review of both files; the message wording is
reviewable in the diff.

## Test Scenarios

- Real probe under the sweeper-shaped launch: rc 5, first line `ACTION REQUIRED ...`.
- Real probe under `bash -x`: rc 78, no message.
- Every mutant in the matrix killed with its exact clause; harness rows (a)-(d) hold.

## Sharp Edges

- Do not put the directive inside a fenced block on #13505 and do not add a second one; the sweeper treats a
  fenced or duplicate directive as a defect.
- The daily comment from 2027-02-01 is the intended alert, not noise; stopping it is a label removal (or the
  re-mint PR moving `earliest=`).
- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold
  will fail `deepen-plan` Phase 4.6.

## Addendum — 2026-12-05 review round (PR #13579)

The review panel corrected parts of this plan. Where this addendum and the text above disagree, this addendum
and the shipped files win; the per-decision record is row "Review round" of
`knowledge-base/project/specs/feat-one-shot-r2-soleur-token-expiry-13505/decision-challenges.md`.

- **Mutation matrix (Guard Contract).** Superseded by the `mutate` block in
  `scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh`, which is the record: 23 mutants plus the probe
  row (`WANT_ASSERTIONS=24`, an exact count). The output clause is split per part, each with a boundary or
  minimal mutant (`long`, `mention`, `comment`, `plusline`, `wfcmd`); `noslash` is judged by the stderr clause;
  `movedexit` records that code moved from the tail into the header is caught by the xtrace clause; and a
  self-test requires `mutate()` to report both a wrong-reason kill and a survivor as exact FAIL lines.
- **Launch.** `verdict()` runs the probe with the launcher's fixed PATH and forwarded `HOME` (both checked
  against the launcher code in `scripts/sweep-followthroughs.sh`) and `SOLEUR_FT_EARLIEST`, under `timeout -k 2 10` with stdin from
  `/dev/null` (not `env -i PATH="$PATH"` as the first acceptance criterion says).
- **Exit table.** A timeout (124) maps to 3, CANNOT ESTABLISH, not to the TRANSIENT row.
- **Ask Mapping row 7.** The "suite source check" was cut; the `credread` mutant (killed by the pin) and the
  directive having no `secrets=` stand in its place.
- **Decisions 1 and 4.** An edited `earliest=` cannot close #13505, but a later one delays or silences the
  warning. Re-mint is two steps: a PR updating every `git grep 2027-03-02 -- scripts apps` copy, then an edit of
  the directive in the #13505 body (the comments stop after the second). The lead time is "about a month"
  (2027-02-01 is 29 days before 2027-03-02). Retirement waits for another warning at least 30 days ahead or
  for revocation (none is planned); if #13505 closes first, the directive and label move to a dedicated
  tracker, with a PR changing "#13505" in the message, its pin and the header.
