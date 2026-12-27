---
title: "keyward slice A: three reds to diagnose outside the diff first"
date: 2026-12-08
module: keyward, tenant-integration, guard-vacuity-floor, ci-deploy
category: workflow-issues
problem_type: workflow_issue
component: development_workflow
symptoms:
  - "required tenant-integration check red on main and on every PR based on it"
  - "guard-vacuity-floor scores a promoted floor as CONSTRUCTION instead of FIRES"
  - "ci-deploy.sh exited 1 (reason=inngest_link_selfgate_failed) with inngest_link_selfgate_phase request"
root_cause: config_error
resolution_type: documentation_update
severity: medium
tags: [keyward, tenant-integration, dev-supabase, migration-drift, guard-vacuity-floor, inngest-link, selfgate, betterstack-heartbeat]
issues: ["#13620", "#13695", "#13711", "#13692"]
pr: 13622
---

# Learning: keyward slice A — three reds to diagnose outside the diff first

Shipping keyward slice A (epic #13620, PR #13622, merge commit `64860a3213`, merged
2026-12-08T06:15:01Z) hit three red signals that pointed outside the PR's own code path. Each
lesson below is about where to look first, so the next session does not debug its own diff.

Sibling learning for the same PR (review fix rounds, a different topic):
[2026-12-07-keyward-review-every-fix-round-found-the-class-one-layer-out.md](2026-12-07-keyward-review-every-fix-round-found-the-class-one-layer-out.md).

## Lesson 1: shared dev Supabase carried an unmerged PR's migration

### Problem

PR #13692 (credential-broker PR-3a, a draft at the time) had
`198_approval_request_vend_surfaces.sql` applied to the shared dev Supabase project. That
migration moved the 10-minute notification window from `created_at` to `notify_sent_at`, while
`approval-request.tenant-isolation.test.ts` on `main` still forged only `created_at`. The required
`tenant-integration` check went red on main and on every PR based on it (#13695), PR #13622
included:

```text
approval-request.tenant-isolation.test.ts > migration 180 behaviour … only the first new request in 10 minutes has notify=true
expected false to be true
```

### Solution

The fix for shared state was the owning PR merging: #13692 merged 2026-12-07T21:53Z, which closed
#13695 and cleared the red. Nothing on the affected branch needed to change.

Diagnose in this order:

1. **Read main's OWN tenant-integration run first.** The existing probe is
   [check-red-on-main.sh](../../../plugins/soleur/scripts/check-red-on-main.sh), used by
   `soleur:ship` Phase 7 through
   [red-on-main-quarantine.md](../../../plugins/soleur/skills/ship/references/red-on-main-quarantine.md).
   A red on a docs-only push to main points to shared state, not your diff. Here main push
   `73590392b4` (docs-only) failed in Tenant integration run 47881391382. "Red on main" is a job
   verdict, so compare the failing assertion too
   ([2026-12-03-a-red-on-main-job-is-not-a-pre-existing-assertion.md](2026-12-03-a-red-on-main-job-is-not-a-pre-existing-assertion.md)).
   Main's run 47881391382 and PR #13622's run 47886109595 failed on the same test and the same
   `expected false to be true`. If main's own run is green, or fails on a different assertion, the
   red belongs to the PR's diff: stop here and debug the branch.
2. **Read that run's `in-flight` ledger warnings.** `dev-ledger-parity.sh` `classify-missing`
   printed `ledger-classify: in-flight=11 stale=0 merged=0 orphan=0 …`, and
   `.github/actions/dev-migration-drift-probe/action.yml` (anchor `inflight_lines+=`) printed this
   row:

   ```text
   198_approval_request_vend_surfaces.sql (in-flight: unmerged on live branch feat-credential-broker-pr3-11637 via exact name — merging clears it; deleting the branch unmerged turns main red)
   ```

3. **Match the failing test's subject to an in-flight migration name.** The test subject
   (`approval-request`) matches `198_approval_request_…`, which picks the owner out of the 11
   in-flight rows.

### Key Insight

ADR-061's per-ref classifier
([ADR-061](../../engineering/architecture/decisions/ADR-061-per-ref-behavioural-schema-gate-over-shared-dev.md))
detected it as a warning on main's run but does not block by design: an owned, unmerged row is an
`in-flight` warning. That per-ref scoping keeps "`main` and unrelated PRs … green despite the
leave-behind on shared dev" for the gates it names (WORM preflight, ledger classifier). It does not
reach the tenant-integration suite's own behaviour assertions against live RPC semantics, so an
owned, warned-about migration can still turn the required check red for everyone. This is an
observation, not a new check: no new check is in force.

### Prevention

Treat a tenant-integration red on unrelated PRs as shared-dev state until main's own run says
otherwise, and follow the three steps above before touching the branch.

This is the same class as
[2026-07-03-dev-apply-during-work-broke-shared-tenant-integration-and-sibling-collision.md](workflow-patterns/2026-07-03-dev-apply-during-work-broke-shared-tenant-integration-and-sibling-collision.md),
reached by a different path. Migration 198 got onto shared dev through #13692's own
tenant-integration CI run (run 47876641380, under `ALLOW_UNMERGED_DEV_APPLY=1`), not through an
agent during /work, so that learning's prevention would not have stopped it. ADR-061 says an open
PR's applied migrations do not red main while its branch still holds them. This incident is a
counterexample for the tenant-integration behaviour tests, and it meets ADR-061's own "Reconsider if
shared-dev coupling causes further incidents" trigger. Same class:
[2026-05-21-dev-supabase-drift-from-unmerged-feature-branch-migrations.md](2026-05-21-dev-supabase-drift-from-unmerged-feature-branch-migrations.md)
(its revert procedures are the background to #13695's resolution option 2). The classifier that printed the owner:
[2026-09-23-a-blocking-gate-over-shared-dev-must-say-who-owns-each-row.md](2026-09-23-a-blocking-gate-over-shared-dev-must-say-who-owns-each-row.md).

## Lesson 2: the guard-vacuity-floor slicer accepts one floor shape

### Problem

Promoting a suite's anti-vacuity floor into `PROMOTED_FILES` in `scripts/guard-vacuity-floor.test.sh`
only works when `build_mutant()` can slice the floor block. A floor in any other shape is scored
CONSTRUCTION instead of FIRES: either the slice leaves the bound out, so the mutant dies on an
unbound variable, or `build_mutant()` finds no closing `fi` and builds no mutant.

### Solution

`build_mutant()` (anchor `build_mutant() { # <suite> <floor-lineno> <out>`) walks BACKWARD over
contiguous simple assignments (its header comment: `The slice is widened BACKWARD over contiguous
simple assignments`) and FORWARD to the first bare `fi` at the `if`'s own indentation. Write the
floor like this:

```bash
EXPECTED=60
if [[ "$pass" -lt "$EXPECTED" ]]; then
  printf 'anti-vacuity: %s assertions ran, expected at least %s\n' "$pass" "$EXPECTED" >&2
  exit 1
fi
```

The `>&2` is ADR-193 Decision 1 (a floor reports with `printf >&2` and `exit 1`); the slicer
scores a stdout floor FIRES anyway, so it will not catch a missing `>&2`. Both slice A floors
follow the slicing shape: `apps/keyward/bin/keyward-custody-audit.test.sh` (anchor
``# The bound sits directly above a multi-line `if` ``, `EXPECTED=60`) and
`apps/keyward/infra/main.test.sh` (anchor ``# The bound sits directly above its `if`, as one
assignment``, `EXPECTED_OK=$(( ${GUARD3_ONLY:-0} == 1 ? 65 : 67 ))`). Only the first reports on stderr; the
second prints to stdout.

### Key Insight

The slicer has two tests. Going backward, its carry test is the regex
`^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=[^;]*$` plus a rejection of `$(` command substitution. Any of
these between the bound and the `if` stops the walk, so the bound is left out of the mutant:

- a comment line;
- a blank line;
- a prefixed assignment (`local`, `export`, `readonly` or `declare X=…`), because the name must
  start the line;
- a `;` in the assignment;
- `$(` command substitution in the assignment (`$((` arithmetic IS carried, which is why
  `EXPECTED_OK=$(( … ))` works).

Going forward, it looks for a bare `fi` on its own line at the `if`'s indentation. A one-line
`if …; then …; fi` has none: it scored CONSTRUCTION until it was split across lines (the history note
in `scripts/guard-vacuity-floor.test.sh` ``which build_mutant cannot slice (it needs a standalone `fi`)``). If a later block
at the same indentation does end in a bare `fi`, the slice runs on through that block instead.

### Prevention

Write the floor in the shape above from the start, then run `scripts/guard-vacuity-floor.test.sh`
locally before pushing. This is a recurrence of item 3 in
[2026-10-06-a-line-anchored-extractor-cannot-see-a-prefixed-assignment.md](2026-10-06-a-line-anchored-extractor-cannot-see-a-prefixed-assignment.md),
which already says the operands must sit on contiguous assignment lines directly above the `if`;
this learning adds the `fi`, one-line-`if`, `;`, `$(`, comment and blank-line conditions. See also
[2026-10-06-a-new-anti-vacuity-floor-joins-the-meta-guard-and-a-fix-pass-must-be-audited-in-every-run.md](test-failures/2026-10-06-a-new-anti-vacuity-floor-joins-the-meta-guard-and-a-fix-pass-must-be-audited-in-every-run.md).

## Lesson 3: the release self-gate failed during a missed Inngest host heartbeat

### Problem

Web Platform Release run 48001098569 (head `64860a3213`), attempt 1, failed the deploy job:

```text
##[error]ci-deploy.sh exited 1 (reason=inngest_link_selfgate_failed, tag=v0.425.0)
"inngest_link_selfgate_phase": "request"
```

Two sites produce that: `apps/web-platform/infra/ci-deploy.sh` sets the reason (anchor
`INNGEST_LINK_REASON=inngest_link_selfgate_failed; return 1;`, the `_inngest_link_selfgate` call
site), and `.github/workflows/web-platform-release.yml` prints the run-log line (anchor
`echo "::error::ci-deploy.sh exited $EXIT_CODE (reason=$REASON, tag=$TAG)"`).

### Solution

Timeline (UTC, 2026-12-08):

| Time | Event |
|---|---|
| 06:28:59 | deploy job starts |
| no later than about 06:29:06 | last `soleur-inngest-server-prd` heartbeat ping (inferred below) |
| 06:29:18 | "Pre-rerun lock probe" step, the job's first call to one of our hosts (the web host's `deploy-status` hook) |
| 06:30:35 | Better Stack incident 1064631366 "Missed heartbeat" opens, mirrored as #13711 |
| 06:30:39 | self-gate fails with `phase=request` |
| 06:32:06 | #13711 filed by the incident mirror |
| 06:46 | incident resolves (per #13711's resolve comment) |
| 06:46:43 | #13711 auto-closes |
| 06:57:35 | attempt 2 of the same run, same SHA, starts and passes |

The heartbeat is `resource "betteruptime_heartbeat" "inngest_prd"` in
`apps/web-platform/infra/inngest.tf` (a 60 s period and a 30 s grace). Better Stack's API docs say
a heartbeat "opens an incident when your cron job or service doesn't request its URL within the
specified period plus grace seconds". Inferred, not measured: the last ping arrived by about
06:29:06Z. That is about 7 s after the deploy job started (06:28:59Z) but about 12 s before its
first call to one of our hosts (Pre-rerun lock probe, 06:29:18Z, to the web host). The deploy reaches the
Inngest host only later, through `ci-deploy.sh`'s self-gate. So, on that inference, the beat stopped
before the deploy touched either host.

### Key Insight

The failure is correlated with a missed `inngest_prd` heartbeat. That heartbeat comes from a
systemd timer on our own Inngest host (the `inngest.tf` comment: it "asserts A TIMER FIRED"), so a
missed beat points to the host, its timer, its outbound path or Better Stack's side, not to serving. The
release's migrate step applied nothing (`0 applied, 202 skipped`). The same-SHA re-run passed after
the incident closed, so the failure did not reproduce on the same code. Slice A touched no
`ci-deploy.sh`, `inngest.tf` or stunnel file; its Inngest changes were app-side (functions under
`apps/web-platform/server/inngest/` and their registration in
`apps/web-platform/app/api/inngest/route.ts`). What made the beat stop is not established here.

### Prevention

On `inngest_link_selfgate_failed phase=request`, first read the `selfgate_failed` event as the
runbook says. Then check for a Better Stack incident on the `soleur-inngest-server-prd` heartbeat
open around the failure time. The `[ci/betterstack-incident]` mirror issue lags: #13711 was filed at
06:32:06, about 90 s after the failure, so no issue yet does not mean no incident. If an incident is
open, wait for it to close, then re-run the newest refused release once
(`gh run rerun <run-id> --failed`); older refused releases are superseded. If the re-run fails too,
waiting did not clear it: follow the runbook. If there is no incident, follow the runbook. Never apply this to an `inngest_link`
flag-flip deploy. The decode lives in the runbook and is not
copied here: [inngest-server.md](../../engineering/operations/runbooks/inngest-server.md),
§"Reading `selfgate_failed`" (the `phase=request` row: "TLS completed and verified, no HTTP response
came back" and "Do not re-flip on `phase=request` alone"; the section's own "Do not re-flip on the
run-log reason alone") and the paragraph "While the flag is on,
a broken gate blocks ordinary releases." Same refusal class during a host replace:
[2026-12-04-a-precondition-that-lives-in-a-comment-does-not-gate-a-dispatch.md](2026-12-04-a-precondition-that-lives-in-a-comment-does-not-gate-a-dispatch.md).

## Context only

Act 1 of the keyward rollout (#13670) stays held on the operator's typed go, and the keyward key
release health incident (#13712) keeps paging until then. This learning does not touch either.

## Session Errors

**Scratchpad directory absent on the first write.** A redirect into the session scratchpad failed
with `No such file or directory`.

- **Recovery:** `mkdir -p` the scratchpad, then re-ran the step.
- **Prevention:** `mkdir -p` any scratch destination in the same command that writes to it.

**Operator-constraint bullet written without its prefix.** The `## Operator Constraints` bullet in
`session-state.md` was first written without `constraint:`.

- **Recovery:** Rewritten to `- constraint: …` before anything read it.
- **Prevention:** Copy the bullet shape from the operator-constraints reference rather than writing
  it from memory.

**The brief called the migration-198 PR "closed"; it had merged.** PR #13692 merged
2026-12-07T21:53Z, and that merge closed #13695.

- **Recovery:** Caught by the plan's premise validation (`gh` state checks) before any text was
  written.
- **Prevention:** Already covered: treat a brief's state claims as preconditions and check each
  `#N` state with `gh` before writing it into an artifact.

**The plan-time rulings inherited the brief's framing.** The brief's exoneration of the code
(it called the heartbeat miss a passing upstream blip) carried into rulings A and B as a claim that
the PR's code was cleared, plus a framing of the miss as an upstream serving failure, a step start read as the job start (06:29:18), and the wrong gap
for lesson 1. Four review seats refuted each with one command.

- **Recovery:** The CTO agent re-ruled D1–D4 (decision-challenges.md Addendum); the learning, plan
  and tasks were amended.
- **Prevention:** Already covered: for each causal sentence a brief hands you, name and run the
  command that would falsify it before it reaches a ruling.

**The first fix commit added a new false claim, and the title kept the old one.** It named "Deploy via
webhook" (06:29:21) as the first host contact, although the lock probe (06:29:18) came first and hit a
different host. The title still exonerated the diff after the body had been hedged.

- **Recovery:** The fix-round seats caught both; the learning was retitled and renamed.
- **Prevention:** Already covered: grade a fix commit as its own change, and sweep a correction by
  the claim's subject (here, every exoneration, title included), not by its old wording.

**`gh issue create` was refused three times by the filing hook.** No milestone, no filing exit, and a
`--body-file` given as `$S/…`, which the hook cannot expand.

- **Recovery:** Re-filed with `--milestone "Post-MVP / Later"`, `--label meta/machinery` and a literal
  absolute body path (#13732, #13733).
- **Prevention:** Already hook-enforced; write the body file in its own step and pass its literal
  absolute path.

**The compound commit broke AC8 by quoting the banned phrases.** The Session Errors above first
quoted the rejected framing word for word three times; AC8's line-based negative grep returned 2,
because the third quote wrapped across a line where the grep could not see it. Ship's advisor consult
caught it; three sentences in Lesson 3 also dropped a hedge.

- **Recovery:** The quotes were paraphrased and the hedges restored; AC1–AC8 were re-run.
- **Prevention:** Re-run every acceptance-criterion grep after each commit that touches the
  deliverable, including the compound commit, which edits the file after review.
