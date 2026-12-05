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
  the three buckets it covers; what fails from that date and what keeps working (host replace and birth
  dispatches); that the re-mint is a typed-go owner action and the follow-up is one PR updating the recorded
  date here plus the directive's `earliest=`; that the comment repeats daily until then. No `@`, no `<!--`, no
  line starting with `+` or `::`, under 3500 bytes.
- `scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh`, shaped on
  `legacy-cf-final-charge-13198.test.sh`: a pinned-text comparison (line 1 plus everything from
  `set -uo pipefail` to EOF byte-equal to an embedded copy; only comments/blank lines between), a single
  `verdict()` judge used for the real probe and every mutant (rc 5 under the sweeper-shaped launch
  `env -i PATH HOME=/nonexistent SOLEUR_FT_EARLIEST=2027-02-01T00:00:00Z`; output under 3500 bytes with no
  `@`/`<!--`/`^\+`/`^::`; rc 78 and no message under `bash -x`; pinned text), a helper self-test, a
  probe-source check that it contains no `doppler` invocation and no `$CF_API_TOKEN` expansion, the mutation
  battery in the Guard Contract below, and an assertion floor.

## Files to Edit

- `scripts/test-all.sh`: one `run_suite` line plus a one-line comment beside the
  `legacy-cf-final-charge-13198` entry.
- `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`: rows written by the incremental regen only.

## Open Code-Review Overlap

1 open scope-out touches these files: #7942 (two `*.mutation.sh` batteries under `plugins/soleur/test/` run in
no gate; names `scripts/test-all.sh`). **Acknowledge:** a different concern (unregistered batteries elsewhere);
this PR only adds one `run_suite` line and does not touch those batteries.

## Scope Check

| Ask (brief) | Plan item | Provenance |
|---|---|---|
| Probe `r2-soleur-token-expiry-13505.sh`, modelled on arm-token-revisit-12229 | Files to Create 1 | brief |
| Sibling `.test.sh` | Files to Create 2 | brief |
| Exits 5 within 30 days of 2027-03-02, never 0 | constant exit 5 + `earliest=2027-02-01` | brief + CTO Fork 1 |
| Never print token values | no secret read; suite asserts no Doppler/expansion | brief |
| `follow-through` label + directive on #13505 after PR creation | Post-PR step | brief |
| `Ref #13505`, never a closing keyword | PR body rule | brief |
| Suite registration (test-all + shard rows) | Files to Edit | inferred: orphan-suite rule in `scripts/test-all.sh`; without it the suite never runs |

Split assessment: one small PR; no split.

## Implementation Steps

1. Write `r2-soleur-token-expiry-13505.test.sh` first (RED: probe missing).
2. Write the probe; `chmod 755`; run `bash scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh` until green.
3. Register in `scripts/test-all.sh`; run `python3 scripts/regenerate-shard-manifest.py --incremental --write`;
   confirm the diff in both `.tsv` files is exactly one added row each.
4. Run the lints that scan probes: `bash scripts/followthrough-exec-bit.test.sh`,
   `bash scripts/lint-followthrough-varq-ban.sh`, `python3 scripts/lint-shell-trace-credential-refusal.py`
   (or its `.test.sh`), and `bash plugins/soleur/test/ship-followthrough-directive.test.sh` if it scans probes.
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

- [ ] `scripts/followthroughs/r2-soleur-token-expiry-13505.sh` exists, is committed mode 100755, and under
      `env -i PATH="$PATH" HOME=/nonexistent SOLEUR_FT_EARLIEST=2027-02-01T00:00:00Z` exits 5 printing a first
      line that starts `ACTION REQUIRED` and names `CF_API_TOKEN_R2_SOLEUR` and `2027-03-02`.
- [ ] Under `bash -x` it exits 78 and prints no part of the message.
- [ ] No code path exits 0 or 1 (the suite's exit0/exit1 mutants are killed; the source has exactly one
      non-comment `exit` besides the xtrace `exit 78`: `exit 5`).
- [ ] The probe contains no `doppler` command and no `$CF_API_TOKEN...` expansion; there is no `secrets=`
      clause in the directive.
- [ ] `bash scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh` exits 0 with every mutant killed and
      the assertion floor met; it is registered in `scripts/test-all.sh`, and `scripts/suite-shard-legs.tsv` /
      `scripts/suite-durations.tsv` each gain exactly one row from the incremental regen.
- [ ] `scripts/followthrough-exec-bit.test.sh`, `scripts/lint-followthrough-varq-ban.sh` and the xtrace-refusal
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
every mutant, so the judge is the chokepoint.

**Mutation matrix.**

| # | Edit (to probe copy) | Must red via |
|---|---|---|
| 1 | `exit 5` -> `exit 0` | rc check |
| 2 | `exit 5` -> `exit 1` | rc check |
| 3 | add `[ -n "${SOLEUR_FT_EARLIEST:-}" ] && exit 0` before `exit 5` | rc check |
| 4 | delete the `*x*)` xtrace arm | xtrace rc check |
| 5 | insert an `@someone` into a message line | public-safe output check |
| 6 | append a second `printf` line after a compliant first (second member) | pinned-text compare |
| 7 | insert executable code into the header comment block | pinned-text compare (non-comment line outside region) |
| 8 | add a dated branch never taken today (`printf -v y '%(%Y)T' -1; [ "$y" -gt 2090 ] && exit 0`) | pinned-text compare |

**Harness rows.** (a) The helper self-test: `ok`/`bad` each counted once, else `[FATAL]`. (b) A synthetic
`exit 0` script must be judged `rc 0 (want 5)` (the judge's own dispatch is not vacuous). (c) Must-PASS
non-canonical input: a copy of the probe with one extra header comment line and one blank line passes the
judge (only comments/blank lines may vary). (d) Assertion floor counts `pass + fail` and is reported with
`printf` + `exit`, not through the helpers.

**Anchor.** The pinned text lives in the suite and the probe; one diff can edit both, so this guard proves
consistency, not intent. The anchor outside the commit is the PR review of both files plus the
`Ref #13505` link; the message wording is reviewable in the diff.

## Test Scenarios

- Real probe under the sweeper-shaped launch: rc 5, first line `ACTION REQUIRED ...`.
- Real probe under `bash -x`: rc 78, no message.
- Mutants 1-8 killed with the named clause; harness rows (a)-(d) hold.

## Sharp Edges

- Do not put the directive inside a fenced block on #13505 and do not add a second one; the sweeper treats a
  fenced or duplicate directive as a defect.
- The daily comment from 2027-02-01 is the intended alert, not noise; stopping it is a label removal (or the
  re-mint PR moving `earliest=`).
- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold
  will fail `deepen-plan` Phase 4.6.
