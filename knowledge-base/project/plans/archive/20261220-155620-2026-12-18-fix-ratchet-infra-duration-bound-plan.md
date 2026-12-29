---
title: "fix: ratchet lane honors infra suite duration rows"
date: 2026-12-18
slug: ratchet-infra-duration-bound
branch: feat-one-shot-14399-ratchet-infra-duration-bound
issue: 14399
closes: 14399
type: fix
priority: P2
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
---

## Overview

The ratchet lane derives branch-member time limits from the wrong duration table for infra suites, causing a measured long-running suite to inherit the flat 300-second limit. Make path-specific duration evidence authoritative across every declared duration table (scripts/light, infra, heavy, in that order) and add regression coverage for an infra-only path row, without changing host credential call sites or dispatching infrastructure changes.

## Research Insights

**Reviewed-Coverage: sequential-fallback.** The depth-1 planning constraint forbids subagent fan-out. Repo research, learnings research, functional-overlap discovery, SpecFlow analysis, domain assessment, advisor review, and plan review are therefore performed sequentially inline; no independent review seat is claimed for planning. **Plan review [2026-12-20]:** an independent panel (architecture-strategist, code-simplicity-reviewer, CTO devex seat) ran under an active review-seat guard (preflight `SEAT_GUARD_ACTIVE`, canary `CANARY denied`); its findings and the CTO rulings R3-R6 are folded in below and recorded in `decision-challenges.md`.

### Premise Validation

- `gh issue view 14399` confirms the target is OPEN with no closing PR. `gh issue view 14319` confirms the earlier bound work is CLOSED by merged PR #14357; it is historical context, not an open blocker. Evidence PR #14358 is MERGED at commit `1921819ef80589a824c93931f58918fe2ce57fbf`.
- `git show origin/main:scripts/pre-push-ratchet-lane.sh` confirms `branch_bound` reads only `$SCRATCH/scripts/suite-durations.tsv`, tries exact path then `SUITE_LABEL`, and otherwise leaves the 300-second default. `git show origin/main:scripts/suite-durations.tsv` finds `scripts/inngest-provision-unit-8562<TAB>769<TAB>measured`; `git show origin/main:apps/web-platform/infra/suite-durations.tsv` finds `apps/web-platform/infra/cloud-init-inngest-provision-unit.test.sh<TAB>369500<TAB>measured`. The timeout and both values hold on `origin/main`. **Premise correction [Updated 2026-12-18]:** the issue's label-fallback mechanism does not reproduce on the current tree. `bash scripts/test-all.sh --enumerate-commands scripts` maps that label only to `scripts/followthroughs/inngest-provision-unit-8562.test.sh`; the scripts and infra probes return no `SUITE_COMMAND` naming `apps/web-platform/infra/cloud-init-inngest-provision-unit.test.sh`. With no exact scripts-table path row and no `SUITE_LABEL` for the infra file, the current code takes the flat 300-second default directly. The fix remains the same, but the regression fixture must pin the actual group-less shape as well as explicit cross-table path-over-label precedence.
- The collision precheck returned PR #14407 and foreign PID 3551343. `gh pr view 14407` proves the PR is this branch's own empty draft (`headRefName=feat-one-shot-14399-ratchet-infra-duration-bound`, zero files), not a competing implementation. The foreign process is a `test-all.sh` run in the unrelated `feat-one-shot-14383-relay-relative-stage` worktree and will not be touched.
- ADR-242's 2026-12-17 amendment (#14319) is the governing decision: measured rows drive `min(COND_TIMEOUT, max(B, ceil(1.5 x measured_s)))`, exact path beats label, and `floor`/`estimate` rows are ignored. Its single-table wording would become stale after this fix, so a focused amendment belongs in this PR. ADR-240 establishes per-group duration tables as checked-in derived data; no table regeneration or hand edit is needed for this consumer-only fix.
- No relevant recent brainstorm or branch `spec.md` exists. The issue and pipeline brief are the planning inputs. No operator clarification is needed because the issue explicitly offers the table-lookup fix and the brief selects the bounded outcome.

### Property List

1. A branch-tier suite with a measured path row in any declared duration table receives the existing derived bound instead of the flat 300-second default.
2. An exact path measurement wins over any `run_suite` label measurement across all declared tables, and duplicate keys resolve in declared order (scripts, infra, heavy).
3. Existing behavior remains unchanged for scripts-only rows, missing tables, missing rows, `floor`/`estimate` rows, explicit timeout seams, membership-probe degradation, rounding, and the conditional ceiling.
4. A group-less synthetic lane fixture whose exact path row exists only in the infra table fails before the production fix and passes after it; a separate enumerated fixture proves that an exact path row beats a larger scripts-table label measurement across tables.
6. Every tracked `*suite-durations*.tsv` file is in the lane's declared table list, so a new per-group table fails a test instead of silently taking the flat bound (CTO ruling R4).
5. The change is local and consumer-only: no host Doppler call site, deployment, host replacement, production mutation, or new timeout override is involved.

### Cut List

- **Implausibility heuristic for label rows → property 1 → cut.** The issue's first proposed option supplies authoritative path evidence directly; a threshold would remain heuristic and would not establish cross-table path precedence.
- **New or raised `PREPUSH_LANE_*` defaults/overrides → property 1 → cut.** Existing derivation already computes the required bound once the correct row is read; another operator knob would perpetuate the problem.
- **Editing or regenerating duration tables → properties 1 and 5 → cut.** Both authoritative rows already exist on `origin/main`; this is a reader defect.
- **A shared helper, dependency, or generalized duration-table discovery service → properties 1 and 5 → cut.** `branch_bound` is the only consumer in this fix and passes one declared array of explicit merged-scratch paths to its existing awk lookup. Runtime globbing for tables stays cut; the Arm 30 parity assertion (property 6) replaces it.
- **Host credential, cloud-init, Terraform, or dispatch edits → property 5 → cut.** They cannot affect local bound derivation and are expressly outside the brief.

### Repository and Prior Art

- `scripts/pre-push-ratchet-lane.sh` (`branch_bound`, `SUITE_LABEL`, and the branch dispatch loop) is the only production edit site. Its header and function comment must name the declared table array, its order, and global path-over-label precedence.
- `scripts/pre-push-ratchet-lane.test.sh` Arm 30 is the existing fixture harness: `a30_fixture`, `a30_suite`, `a30_table`, `a30_run`, and `a30_check` already observe the actual `timeout` argv. Extend that arm rather than creating a parallel harness. The `MIN_ASSERTED` floor and its derivation comment must move with the new assertion.
- Arm 30 fixtures, each its OWN fixture (never folded into a30s, whose `grep -c '^RATCHET_LANE bound ' == 6` count must stay unchanged). Expected values use `branch_bound`'s formula `(measured_s * 3 + 1) / 2`, floored at 300 and capped at `COND_TIMEOUT`.
  - (a) **Group-less, whole probe** (CTO ruling 2). `apps/web-platform/infra/a8-infra-only.test.sh`; a stub `scripts/test-all.sh` exits 0 for every group and under `scripts` emits only `SUITE_COMMAND<TAB>scripts/inngest-provision-unit-8562<TAB>bash<TAB>scripts/followthroughs/inngest-provision-unit-8562.test.sh`, so the label exists but names a different file; the scripts table holds only that label at `769` ms; the infra table holds the exact path at `369500` ms. RED 300, GREEN 554 with `measured_s=369`; assert `membership-probe=degraded` is absent from the lane output. It relies on: nothing enumerating the path in a non-scripts group, no fixture workflow naming it, and its directory existing before `a30_suite` writes it.
  - (b) **Cross-table precedence.** An infra path enumerated under a scripts-group label measuring `400000` ms, while the infra exact path measures `369500` ms. RED 600 (proves the label row is live), GREEN 554 with `measured_s=369`.
  - (c) **Scripts table present without the row** (CTO ruling R6). The scripts table holds unrelated rows only; the infra table holds the exact path at `363000` ms; no stub `test-all.sh`, so this runs the degraded probe and differs from (a). RED 300, GREEN 545. A second member `scripts/a8-heavy-only.test.sh` has its exact path only in `scripts/suite-durations-heavy.tsv` at `337082` ms: RED 300, GREEN 506 (CTO ruling R3).
  - (d) **Duplicate exact path.** Scripts table 363000 ms, infra table 900000 ms for the same path: 545 both before and after the fix; it goes RED (900) only under a reversed table order.
  - (e) **Scripts path vs infra label.** Scripts exact path 363000 ms, infra label row 400000 ms for the member's label: 545 both before and after; it goes RED (600) only under a per-table, infra-first lookup.
  - (f) **Table parity** (CTO ruling R4). The set from `git ls-files '*suite-durations*.tsv'` in the real repository equals the lane's declared array, read from its one anchored declaration line; the exclusion list starts empty. RED names the unlisted table.
  Existing Arm 30 rows already pin scripts-table-only operation with no infra table, the no-tables default, and `floor`/`estimate` exclusion (`a3-floor`; the awk filter applies to every input file, so no infra `floor` row is added).
- `scripts/test-all.sh` registers `scripts/pre-push-ratchet-lane` at its existing `run_suite` site; no registration or shard-manifest change is required because no suite is added or renamed.
- Open code-review issue #14072 mentions `scripts/pre-push-ratchet-lane.sh`; its residual selector/ready-flow P3s do not address this duration lookup and remain open. No open code-review issue names the test file or ADR-242 path.

### Institutional Learnings

- `knowledge-base/project/learnings/workflow-issues/2026-12-17-a-ratchet-lane-member-bounded-below-its-measured-runtime-is-never-measured.md`: a bound below measured runtime is unmeasurable by construction; retain the existing formula, explicit-override semantics, and separate bound receipt.
- `knowledge-base/project/learnings/2026-12-03-i-copied-the-runners-hit-step-and-called-it-parity.md`: test the whole lookup verdict, include positive and negative arms, and raise the assertion floor with every added assertion.
- `knowledge-base/project/learnings/2026-12-14-atomic-tempfiles-must-avoid-watched-globs-and-shared-log-dirs-need-local-receipts.md`: use fixture-local logs and avoid unscoped timeout-line assertions; Arm 30's member-suffixed shim query is the correct receipt.
- `knowledge-base/project/learnings/2026-12-06-shell-wrapper-fd-redirects-and-cross-subtree-affected-edges.md` and `2026-12-04-taking-mains-copy-of-a-generated-table-dropped-this-branchs-rows.md`: do not hand-seed generated duration data or merge generated tables by copying a side.

### Stack, Community, and External Research

- Built-in detectors: `stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=present`; Mastra returned `stack=none`. TypeScript signatures exist under `apps/web-platform` and `apps/factory-orchestrator`. The planned Bash/ADR diff does not touch Next.js or TypeScript source, so those skills add no implementation task.
- No uncovered community stack signature was found. A community-registry search for pre-push duration/timeout machinery found generic examples but none that understands this repository's path-versus-label TSV contract; install nothing.
- External best-practices/framework research is skipped: the defect, governing ADR, implementation, and fixture harness are all local and specific. The functional-overlap search produced no applicable external mechanism.

### Measured Baseline

The issue records a 300-second lane TIMEOUT against a 306-second standalone pass on the same head. The commands in Premise Validation independently confirm the committed 769 ms label row and 369500 ms infra path row. Applying the unchanged ADR-242 formula to 369500 ms yields a 554-second bound, sufficient for the observed 306-second standalone run without any override.

### Research Reconciliation — Spec vs. Codebase

| Spec/issue claim | Codebase reality | Plan response |
|---|---|---|
| `branch_bound` ignores the infra table | Confirmed on `origin/main`; only the scripts table is passed to awk | Pass both readable merged-scratch tables through one lookup |
| The scripts label says 769 ms while the infra path says 369500 ms | Both exact rows confirmed | Reproduce those values in Arm 30 and assert 554 seconds |
| Path rows must beat label rows across tables | Current awk exits on a path hit but cannot see a later infra file | Preserve one awk stream over both files so a path hit in either wins over a label seen earlier |
| No host-side change is needed | `branch_bound` is local consumer logic over `$SCRATCH` | Keep the diff to the lane, its test, ADR-242, and planning artifacts |

## Stack Skills

- soleur:typescript-node (repository TypeScript signatures detected; no TypeScript file is planned)
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present; no app source file is planned)

## Open Code-Review Overlap

- **Acknowledge:** #14072 touches `scripts/pre-push-ratchet-lane.sh`, but its open selector/ready-flow P3 residuals are a different concern from duration-table lookup. This PR does not fold them in; #14072 remains open.

## Hypotheses

The word `timeout` triggers the network-outage checklist, but the evidence is a local CI bounds defect, not a host connectivity symptom.

1. **L3 firewall allow-list — not verified; opted out.** Issue #14399 supplies a local `RATCHET_LANE member=cloud-init-inngest-provision-unit.test tier=branch verdict=TIMEOUT seconds=300` receipt and a standalone pass on the same head; no packet crosses a host firewall in `branch_bound`.
2. **L3 DNS/routing — not verified; opted out.** The same local lane receipt and the committed TSV rows are the verification artifacts; no hostname resolution or route is an input to the lookup.
3. **L7 TLS/proxy — not applicable; opted out.** The lookup reads two local files under `$SCRATCH`; there is no HTTPS path, certificate chain, SNI, or intermediary.
4. **L7 application layer — verified locally, with no host journal.** `branch_bound` in `scripts/pre-push-ratchet-lane.sh` and the two `suite-durations.tsv` rows identify the application-layer cause directly. No host service or `journalctl` stream exists for this local function; Arm 30 will reproduce the bound through the real lane dispatch.

## Files to Edit

- `scripts/pre-push-ratchet-lane.sh` — declare the duration-table array (scripts, infra, heavy) once near `MEMBER_TIMEOUT_DEFAULT`; `branch_bound` passes its readable members to the unchanged awk program; update header and function comments.
- `scripts/pre-push-ratchet-lane.test.sh` — give `a30_table` a table-path argument (default the scripts table) and make `a30_suite` create its parent directory; add fixtures (a)-(f); raise `MIN_ASSERTED` by the exact number of added assertions and itemize them.
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md` — add the #14399 amendment for the declared-table lookup contract.
- `knowledge-base/project/plans/2026-12-18-fix-ratchet-infra-duration-bound-plan.md` — finalize this plan and its verification contract.
- `knowledge-base/project/specs/feat-one-shot-14399-ratchet-infra-duration-bound/session-state.md` — record plan, implementation, review, and run-health state.

## Files to Create

- `knowledge-base/project/specs/feat-one-shot-14399-ratchet-infra-duration-bound/tasks.md` — derive the implementation checklist from the finalized plan.
- `knowledge-base/project/specs/feat-one-shot-14399-ratchet-infra-duration-bound/decision-challenges.md` — record the technical lookup ruling and any review dispositions.

## Technical Approach

`branch_bound` remains the single chokepoint for every branch-tier member. Declare one array of repo-relative table paths in this order: `scripts/suite-durations.tsv` (`group=light`), `apps/web-platform/infra/suite-durations.tsv` (`group=infra`), `scripts/suite-durations-heavy.tsv` (`group=heavy`). `branch_bound` keeps the members readable under `$SCRATCH`; if none is readable, it returns the existing flat `MEMBER_TIMEOUT`. It passes the readable list to the existing awk program as additional operands. The awk program text is unchanged: it already exits on an exact path and remembers the first label, so N operands give:

1. ignores non-`measured` rows and non-numeric millisecond values;
2. remembers the first eligible `run_suite` label row in table order;
3. returns an exact repo-path row from any table immediately, so a path row wins over a label seen earlier or later;
4. otherwise returns the remembered label row;
5. preserves the existing millisecond truncation, `ceil(1.5 x measured_s)` derivation, explicit-override floor/verbatim behavior, and `COND_TIMEOUT` ceiling.

Declared order deterministically resolves duplicate exact-path or duplicate-label rows: scripts, then infra, then heavy (heavy last keeps CTO ruling 1 intact). Only readable tables are passed, so one unreadable table does not hide a readable sibling (gawk exits 2 on a missing operand); an awk read failure retains the existing flat-bound fallback. No duration table is edited or regenerated.

## Implementation Phases

### Phase 1 — RED regression fixtures

- Add the table-path argument to `a30_table` and a `mkdir -p` of the parent to `a30_suite`; the caller `g add`s each table.
- Build fixtures (a)-(f) as listed in Repository and Prior Art, each in its own fixture.
- Run them against the unmodified lane and record the RED values: (a) 300, (b) 600, (c) 300 and 300, (f) RED once the array exists without heavy or infra. (d) and (e) pass before the fix by design: they guard order and per-table mutations, not the original defect.

### Phase 2 — Minimal production fix

- Declare the table array, pass its readable members to the unchanged awk program in `branch_bound`, and update the header and function comments to name the array, global path-over-label precedence, declared order, and missing-table behavior.
- Leave member selection, `member_line`, explicit `PREPUSH_LANE_*` semantics, the conditional ceiling, and every host/cloud-init/Doppler call site unchanged.
- Run the new Arm 30 rows GREEN, then run every row of the Guard 1 mutation matrix and confirm each named fixture goes RED.

### Phase 3 — Records and verification

- Amend ADR-242 in the same PR; do not defer the record to a follow-up.
- Raise `MIN_ASSERTED` by the measured number of new assertions and update its derivation comment. Run the complete `scripts/pre-push-ratchet-lane.test.sh`, `bash -n` on changed shell files, the affected-test gate prescribed by `soleur:work`, and CI's required `test` check on the pushed head.
- Re-run the post-planning collision and overlap probes. Push before any review seat spawns, run the required seat-guard preflight/canary, and attach this PR's own Review-Evidence. No host replace, O1/O3/O5, SSH, Doppler, Terraform, or production dispatch is part of this plan.

## Alternative Approaches Considered

| Alternative | Decision | Reason |
|---|---|---|
| Ignore implausibly small label rows | Rejected | A threshold remains heuristic; authoritative exact-path evidence decides the reported defect without guessing which label is wrong. |
| Raise or add `PREPUSH_LANE_*` defaults | Rejected | The existing formula derives 554 seconds once it reads the correct row; another override perpetuates the lookup defect. |
| Edit or regenerate duration tables | Rejected | Both authoritative rows already exist on `origin/main`; this is a consumer-only fix. |
| Add a generalized duration-table discovery service | Rejected | `branch_bound` is the only consumer in scope; two explicit merged-scratch paths are the minimal change. |

## User-Brand Impact

- **If this lands broken, the user experiences:** a contributor receives a false RED or UNMEASURED ready-lane result, or a long suite is killed before it can report, delaying an otherwise green pull request.
- **If this leaks, the user's [data / workflow / money] is exposed via:** no user data, workflow credential, or money is processed; the change reads committed duration TSVs and writes only timeout bounds to local lane and CI logs.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** this is internal CI tooling with no product-user data or production-resource surface, so a single product-user incident is not the failure mode; a contributor-facing CI delay is recoverable and visible.
- `threshold: none, reason: the diff changes local CI timeout derivation only and handles no user data, credentials, auth, payments, or production resources.`

## Observability

```yaml
liveness_signal:
  what: "lane member table plus one RATCHET_LANE bound member=<name> measured_s=<n> bound_s=<b> receipt per derived branch member"
  cadence: "per ratchet-lane run"
  alert_target: "local lane verdict and the required CI test check"
  configured_in: "scripts/pre-push-ratchet-lane.sh — branch_bound and the branch dispatch loop"
error_reporting:
  destination: "ratchet-lane stdout/stderr, retained member logs, and the GitHub required test check"
  fail_loud: "RATCHET_LANE verdict=RED or UNMEASURED, or an Arm 30 assertion failure"
failure_modes:
  - mode: "an infra exact-path measurement is ignored"
    detection: "the group-less Arm 30 fixture expects bound 554 and measured_s=369"
    alert_route: "required CI test check and the local lane verdict"
  - mode: "a label row overrides an exact path row across tables"
    detection: "the cross-table Arm 30 fixture expects 554 rather than the label-derived 600"
    alert_route: "required CI test check and the local lane verdict"
  - mode: "tables are read in the wrong order, or one table at a time"
    detection: "fixture (d) expects 545 not 900; fixture (e) expects 545 not 600"
    alert_route: "required CI test check and the local lane verdict"
  - mode: "a new per-group duration table is committed without a lane reader"
    detection: "fixture (f) parity assertion names the unlisted table"
    alert_route: "required CI test check"
  - mode: "the fixture measures no dispatch or fewer assertions than its floor"
    detection: "Arm 30 H1, member-suffixed shim queries, and MIN_ASSERTED"
    alert_route: "scripts/pre-push-ratchet-lane.test.sh failure"
logs:
  where: "local lane output and retained per-member logs; GitHub Actions job logs in CI"
  retention: "existing scratch-worktree and CI artifact retention policy; no new log store"
discoverability_test:
  command: "bash scripts/pre-push-ratchet-lane.test.sh"
  expected_output: "arm 30 PASS lines for fixtures (a)-(f), including RATCHET_LANE bound member=a8-infra-only.test measured_s=369 bound_s=554"
```

## Architecture Decision (ADR/C4)

### ADR

Amend `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md` with a 2026-12-18 #14399 amendment in the same PR. Record the declared table array with each table's group (`scripts/suite-durations.tsv` group=light, `apps/web-platform/infra/suite-durations.tsv` group=infra, `scripts/suite-durations-heavy.tsv` group=heavy), exact-path precedence over labels across all of them, declared order for duplicate keys, readable-only operands, the Arm 30 parity assertion, why heavy is included (every tracked table has a reader; measured at work time, it changes no current bound because `run-all.sh` is not suite-shaped and its other rows are labels of `needs-deps`-skipped heavy suites), and the unchanged formula/override/ceiling contract. State that the 1800-second `LANE_BUDGET` is unchanged: longer derived member bounds spend more of it, and `PREPUSH_LANE_BUDGET` stays the only budget knob.

### C4 views

No C4 edit. The actor/system/relationship enumeration checked against `model.c4`, `views.c4`, and `spec.c4` found no new external human actor (founder, contributor, public reader, support user, or correspondent), no new external system or vendor (GitHub, Doppler, Better Stack, Sentry), no new container or data store, and no changed actor-to-surface access relationship: the fix only changes how an existing local CI script reads three existing committed files. `bash plugins/soleur/test/c4-count-parity.test.sh` passed 13/13 on 2026-12-18; no cardinality-bearing edge changes.

### Sequencing

The ADR amendment lands with the code and fixtures in this PR. There is no adopt-then-soak transition and no follow-up issue for the architecture record.

## Guard Contract

### Guard 1 — cross-table branch-bound lookup

**Property.** Every branch-tier member with an eligible exact-path `measured` row in any declared merged-scratch duration table derives its bound from that path row before any `run_suite` label row.

**Assembly.** All branch-tier dispatches flow through `branch_bound` in `scripts/pre-push-ratchet-lane.sh`; the function reads the readable members of the declared table array in declared order and receives `SUITE_LABEL` only from the lane's membership probe. Arm 30 observes the real `timeout` argv for each member, so no second lookup path is outside the guard.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the infra table from the array | RED — (a) 300 not 554, (b) 600 not 554, (c) 300 not 545, (f) names the infra table |
| 2 | Remove the heavy table from the array | RED — (c) heavy member 300 not 506, (f) names the heavy table |
| 3 | Reverse the declared order | RED — (d) 900 not 545 |
| 4 | Look up one table at a time, infra first, returning the first non-empty answer | RED — (e) 600 not 545 |
| 5 | Exit on the first label row instead of remembering it | RED — (b) 600 not 554 |
| 6 | Hard-code the scripts and infra paths in `branch_bound` instead of reading the array | RED — (c) heavy member 300 not 506 |
| 7 | Make the lookup dispatch unreadable or empty while exiting 0 | RED — H1/member-suffixed shim queries and the bound-receipt rows fail |

Row eligibility (`floor`/`estimate`) is pinned by the existing `a3-floor` row; the awk filter is per-row across every operand, so this diff adds no eligibility mutation.

**Harness rows.** Removing the logging timeout shim from `PATH` must drive H1 RED. Must-PASS non-canonical inputs are the existing scripts-only path row, the scripts-only table with no infra file, the no-tables default, and the explicit-override rows; these prove the broader lookup does not simply reject every input.

**Anchor.** Expected bounds derive from independent fixture millisecond values, the bound receipt names the measured seconds, and `MIN_ASSERTED` is raised from the merge-base floor by the exact added assertion count. The production duration rows on `origin/main` are independently reviewed inputs and are not edited by the same diff.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[brief] Fix the bound so later lanes do not need the PREPUSH_LANE_* timeout overrides." | Technical Approach / Phase 2 / `scripts/pre-push-ratchet-lane.sh` | mapped |
| 2 | "[issue #14399] Have `branch_bound` also consult `apps/web-platform/infra/suite-durations.tsv` (path key), with path rows winning over label rows across both tables." | Technical Approach / Phase 2 / Guard 1 | mapped |
| 3 | "[issue #14399] Add a lane test row with a fixture where the path row lives only in the infra table." | Phase 1 / `scripts/pre-push-ratchet-lane.test.sh` | mapped |
| 4 | "[issue #14399] Or ignore a label row whose measured value is implausibly below the path's real cost, for example when the label row measures a light-group dispatch that skips the suite." | Alternative Approaches Considered | descoped — justification: authoritative exact-path evidence fixes the defect without an implausibility heuristic; the alternative remains recorded rather than implemented. |
| 5 | "[brief] Each item is its own PR through soleur:one-shot, and each needs its own Review-Evidence." | Phase 3 / PR #14407 Review-Evidence | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/pre-push-ratchet-lane.sh` | asks 1–2 | asked |
| `scripts/pre-push-ratchet-lane.test.sh` | "Add a lane test row with a fixture where the path row lives only in the infra table." | asked |
| ADR-242 amendment | — | inferred — justification: the existing ADR's single-table wording would contradict the fixed consumer and rot the architecture record. |
| Declared table array, heavy-table inclusion, and Arm 30 parity assertion | — | inferred — justification: CTO rulings R3 and R4 (2026-12-20); #14399 is itself a table the lane did not know about, so the parity assertion stops the next one. |
| Observability and Guard Contract | — | inferred — justification: mandatory plan-quality gates for production CI code and a guard-shaped timeout bound. |
| Plan, tasks, session-state, and decision-challenges artifacts | "Each item is its own PR through soleur:one-shot, and each needs its own Review-Evidence." | asked |

### Split Assessment

- Subsystems touched: 2 — `scripts`, `knowledge-base`
- Planned files: 7 | Estimated changed lines: 260
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] `branch_bound` reads every readable member of the declared table array (scripts, infra, heavy); an exact path row in any table wins over every label row, duplicate keys resolve in declared order, one missing table does not hide another, no readable table preserves the flat default, and `floor`/`estimate` rows remain ignored.
- [x] The actual group-less infra-file fixture is RED at 300 before the fix and GREEN at 554 with `measured_s=369` after it; the cross-table fixture is RED at 600 and GREEN at 554; fixture (c) derives 545 (infra) and 506 (heavy); fixtures (d) and (e) derive 545; fixture (f) passes; all pre-existing Arm 30 rows, including a30s's six bound lines, retain their expected values.
- [x] Bound receipts and `member_line` keep their existing shapes, explicit `PREPUSH_LANE_*` behavior and the `COND_TIMEOUT` ceiling are unchanged, and no new or raised timeout override is introduced.
- [x] Every new assertion has a Guard 1 mutation row that drives it RED, the timeout-shim dispatch has a positive control, and `MIN_ASSERTED` plus its derivation comment increase by the exact added count.
- [x] ADR-242 records the declared-table contract in this PR; no duration table, host Doppler call site, cloud-init template, Terraform file, or production dispatch changes.
- [x] The complete lane suite, changed-file syntax checks, the affected-test gate, and CI's required `test` check pass on the pushed head; PR #14407 carries its own Review-Evidence. (Evidence, ticked post-merge 2026-12-20, all at head 91e308e3ce: CI `test` = required `test` job success in run 50643037946 (https://github.com/jikig-ai/soleur/actions/runs/50643037946/job/156278020716); lane suite = that run's shard `test-scripts (9/12)` (https://github.com/jikig-ai/soleur/actions/runs/50643037946/job/156267534146) runner verdict "[ok] scripts/pre-push-ratchet-lane (112370ms)"; syntax checks = post-merge `bash -n` rc=0 on both changed .sh files; affected-test gate owned by CI at 91e308e3ce; Review-Evidence = https://github.com/jikig-ai/soleur/pull/14407#issuecomment-7889127493. Earlier run 50642236552 on the same head failed only because the draft PR skipped its test legs.)

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** error (the planning child hit the OpenCode usage limit; sequential inline assessment only)
**Assessment:** **Reviewed-Coverage: sequential-fallback.** The change is small and local but extends ADR-242's recorded lookup contract. Existing patterns cover the formula and fixture harness, so no new service or generalized discovery mechanism is warranted. Risks are cross-table precedence, missing-table behavior, and vacuous fixtures; the plan addresses each with explicit rows. No capability gap was identified. No independent domain-leader review is claimed.

No Marketing, Operations, Product, Legal, Sales, Finance, or Support implication was detected. There is no UI surface, regulated-data processing, vendor change, expense, or customer-support workflow.

## SpecFlow Analysis

**Reviewed-Coverage: sequential-fallback.** The SpecFlow agent definition was applied inline because the planning child could not spawn.

### User Flow Overview

1. A contributor pushes a branch and the ratchet lane selects a branch-touched suite.
2. `branch_bound` checks exact path rows in the readable declared tables (scripts, infra, heavy), then the member's label fallback.
3. The lane derives the member timeout, emits its bound receipt, and dispatches the suite.
4. The suite result and bound receipt produce PASS, RED, TIMEOUT, or UNMEASURED through the existing lane contract.

### Flow Permutations Matrix

| Input state | Path row | Label row | Expected flow |
|---|---|---|---|
| Scripts only | scripts exact path | optional | existing path derivation |
| Row only in a later table | infra or heavy exact path | optional | new derivation from that table |
| Several tables | exact path in any | competing label | exact path wins; duplicates resolve in declared order |
| No readable table | absent | absent | flat `MEMBER_TIMEOUT` |
| Non-measured row | `floor`/`estimate` | optional | row ignored; existing fallback |
| Explicit override | any | any | existing verbatim/floor and ceiling behavior |

### Missing Elements & Gaps

- **Duplicate-key ordering:** two exact-path or label rows can disagree. Resolved in the plan as declared order: scripts, infra, heavy; pinned by fixture (d).
- **Partial table availability:** one unreadable table must not hide its readable sibling. Resolved by building the readable list before awk.
- **Unlisted future table:** resolved by the fixture (f) parity assertion (CTO ruling R4).
- **Lookup failure:** an awk read failure retains the existing flat-bound fallback rather than inventing a measurement.
- **Actual membership shape:** the reported infra file has no current `SUITE_LABEL` mapping. Resolved by testing the group-less shape separately from explicit label precedence.

### Critical Questions Requiring Clarification

None. The remaining lookup-choice ruling is technical and is recorded in `decision-challenges.md` for the CTO gate, not for the operator.

### Recommended Next Steps

Write the RED fixtures first, implement the single-chokepoint lookup, mutation-test each new row, and amend ADR-242 with the same commit series.

## Test Scenarios

- **Integration — actual group-less infra shape:** Given no `SUITE_COMMAND` maps the infra test path and only the infra table carries its exact `369500` ms row, when the real lane dispatches it, then the pre-fix bound is 300 and the fixed bound is 554 with `measured_s=369`.
- **Integration — cross-table precedence:** Given a scripts-table label measures `400000` ms and the infra exact path measures `369500` ms, when `branch_bound` runs, then the result is 554, not 600, and the receipt identifies 369 measured seconds.
- **Integration — row only in a later table:** Given a scripts table without the row and an infra exact path at `363000` ms, the bound is 545; given a heavy-only exact path at `337082` ms, the bound is 506; given only a scripts table, existing rows stay unchanged; given no table, the bound remains 300.
- **Integration — order and per-table guards:** Given duplicate exact paths (scripts 363000, infra 900000), the bound is 545; given a scripts exact path at 363000 and an infra label at 400000, the bound is 545.
- **Unit — table parity:** Given the real repository, the tracked `*suite-durations*.tsv` set equals the lane's declared array.
- **Unit — row eligibility:** Given `floor` or `estimate` rows, when the lookup runs, then they are ignored exactly as before.
- **Integration — override compatibility:** Given explicit member timeouts below, at, and above the default, when derived bounds are computed, then the existing verbatim/floor/ceiling rows remain byte-for-byte compatible.
- **Integration — anti-vacuity:** Given the logging shim is absent or a new assertion's mutation is applied, when Arm 30 runs, then H1, the member-suffixed bound query, or `MIN_ASSERTED` fails.
- **Verification:** `bash scripts/pre-push-ratchet-lane.test.sh` exits 0 with zero failed assertions; changed shell files pass `bash -n`; the work-prescribed affected gate and CI required `test` check pass on the pushed head. No external service is involved.

## Success Metrics

- Fixture (a), a synthetic copy of the reported infra shape, derives 554 seconds without any `PREPUSH_LANE_*` override. (The live 369500 ms row is CI-regenerated data per ADR-240 and is rationale, not a verifiable metric.)
- Exact-path precedence is demonstrated against a larger label-derived bound, not only against the flat default.
- All pre-existing Arm 30 expectations remain unchanged and the assertion floor rises by the exact added count.

## Dependencies & Risks

- The issue's label-fallback explanation did not reproduce; implementation must not encode that unverified mechanism as fact. The actual group-less fixture is therefore mandatory.
- Duplicate path rows across tables need deterministic ordering; declared order (scripts, infra, heavy) is explicit and pinned by fixture (d) and mutation row 3.
- Longer derived member bounds spend more of the unchanged 1800-second lane budget; contributors may reach for `PREPUSH_LANE_BUDGET` instead of member overrides. This PR does not change the budget.
- A 554-second derived bound exceeds the observed 306-second standalone run but remains below the unchanged 900-second conditional ceiling; no claim is made that every loaded host will finish within it.
- Other worktrees are running unrelated `test-all.sh` processes. Targeted lane fixtures run independently; no foreign process or worktree is touched, and contention is reported rather than hidden.

## References & Research

- Issue: #14399; draft PR: #14407.
- Implementation anchors: `scripts/pre-push-ratchet-lane.sh` › `branch_bound()` and the branch dispatch loop; `scripts/pre-push-ratchet-lane.test.sh` › Arm 30.
- Architecture: ADR-242, especially its 2026-12-17 #14319 amendment.
- Evidence: `scripts/suite-durations.tsv` and `apps/web-platform/infra/suite-durations.tsv` on `origin/main`; local `--enumerate-commands scripts` and `infra` probes.
- Learnings: `2026-12-17-a-ratchet-lane-member-bounded-below-its-measured-runtime-is-never-measured.md`, `2026-12-03-i-copied-the-runners-hit-step-and-called-it-parity.md`, and `2026-12-14-atomic-tempfiles-must-avoid-watched-globs-and-shared-log-dirs-need-local-receipts.md`.
- Collision precheck: PR #14407 is this branch's own empty draft. Foreign `test-all.sh` processes belong to `feat-one-shot-14247-sentry-dataset-errors`, not this defect; they are reported and left untouched.
