---
title: "Machinery findings are a separate ledger, and the filing lever moves to filing time"
status: accepted
date: 2026-09-10
issue: none
supersedes: null
---

# ADR-216: Machinery findings are a separate ledger, and the filing lever moves to filing time

## Context

Measured 2026-09-10 against `jikig-ai/soleur`:

| Quantity | Value | Command |
|---|---|---|
| Open issues | **1,455** | `gh api "search/issues?q=repo:jikig-ai/soleur+is:issue+is:open" --jq '.total_count'` |
| Opened, last 8 weeks | 1,134 | search API, `created:>=` window |
| Closed, last 8 weeks | 563 | search API, `closed:>=` window |
| Net, last 8 weeks | **+571** | derived |
| Older than 60 days | 841 (58%) | search API, `updated:<` window |
| Never commented | 330 | `comments:0` |
| `domain/engineering` : `domain/product` | **626 : 39** | 1,000-issue sample |
| PRs overriding net-issue-flow | 98 | PR-body marker scan |

The ratio is ~2 filed per 1 closed, every week, without exception.

**This is not technical debt.** Debt is the cost of shortcuts taken. This is
*audit exhaust*: the byproduct of running adversarial review agents over the
project's own verification machinery. Representative open titles are findings
about guards — "guard checks assertion SHAPE, not that a rehearsal passed",
"the live-arm ledger records reachability, not emission" — not about anything a
Soleur user receives. That is why product is 39 and engineering is 626.

It matters beyond housekeeping because **this machinery ships to customers**
(`hr-weigh-every-decision-against-target-user-impact`). A non-technical founder
running Soleur on their own repo will have work generated faster than they can
absorb it, and will read that as the tool being broken.

### Why it compounds

1. **Cost asymmetry, ~3 orders of magnitude.** Filing is one `gh issue create`.
   Closing is plan → work → review → ship.
2. **The drain is also a source.** Every closing PR runs the same review
   pipeline over itself and files new findings.
3. **The gate cannot drain.** `net-issue-flow.sh` is real and blocking (exit 1
   at `NET > 0`) but is per-PR **net-zero**. Perfectly enforced it holds 1,455
   forever. It also fails open on API error, deliberately and with telemetry,
   and has been overridden 98 times.
4. **Some filings are mandated.** `wg-block-pr-ready-on-undeferred-operator-steps`
   carries `[mandates-filing]`, so obeying one rule forces a filing.

## Decision

**1. Machinery findings are separated by a LABEL** (`meta/machinery`), excluded
from the operator digest, from `ticket-triage` domain routing, and from every
user-facing drain.

**2. The decisive check on filing moves from the merge boundary to the filing
site** — a blocking `PreToolUse` gate, `guardrails:require-filing-justification`.

### Rejected: a separate repo

It breaks the `Closes` link from the closing PR, and it breaks
`net-issue-flow.sh`'s own counting: the script's `FILED` arm matches issues in
*this* repo that reference the PR, so cross-repo filings become **invisible** to
the gate rather than merely re-scoped. That converts a visibility change into an
accountability hole.

### Rejected: a knowledge-base rolling audit log

It loses close-on-merge entirely, needs new tooling to write and to query, and
has no state model — an entry can never be "resolved", only appended to.

### Chosen: a label

One taxonomy addition, reversible by deleting the label, and it makes the ~39
product issues visible immediately without moving anything.

### Why the filing-site gate rather than a stricter merge-boundary gate

Per-PR net-zero, *perfectly enforced*, holds the backlog at its current size
forever. Only a check at the moment of filing moves the rate. The 2026-05-29
learning `net-issue-flow-gate-at-filing-site-not-just-ship` already recorded
this shape: `/ship` Phase 5.5's surfacing was bypassed precisely because filings
happen in `/work`. Enforce a discipline where the action is taken.

This ordering is binding and comes from the operator: *expiry drains the stock;
only the filing-time gate touches the rate.* At ~2:1, a 90-day sweep buys a
one-time drop and the curve then resumes its old slope.

### Four exits, one gate, and deliberately no fourth *narratable* exit

0. `--label <run-report-label>` where the label equals the `run-report-label`
   directive the substrate wrote into this spawn's `cron-allow.txt` — present
   only for the run-report crons, unreadable and unwritable by the agent
   (2026-09-11 addendum below)
1. `--label meta/machinery`
2. `User-Impact:` naming a surface from a shared closed taxonomy, **and**
   `Fix-Size: <N> lines / <M> files` measured — refused when inside the inline
   threshold
3. `Mandated-By: <rule-id>`

An earlier draft added a purpose-named bypass marker. **It is cut.** Exit 1 is
free and always available; name the filing that must bypass the gate, cannot be
labelled machinery, and cannot name a user impact — there isn't one. (> **Superseded
2026-09-11 (#8076):** there is one — the run-report a cron MUST file to verify
its own run, which is neither machinery nor a user impact; #8059 relabelled it
`meta/machinery` to comply. The addendum below is that filing's exit, and it
stays non-narratable.) A fourth
narratable exit on a gate that already has a universal one reproduces exactly the
reflexive-override pathology this repo has measured 98 times. Exit 0 is not
that exit: an agent cannot take it by writing anything, because the token it
must match is issued by the substrate per spawn and the agent never sees it.
The addendum below records why it exists and why it is not the cut marker.

### Addendum 2026-09-11 — the run-report population

**The population.** Every cron whose run completion is verified by its own
scheduled issue. Mechanically: the nine `resolveOutputAwareOk` callers —
architecture-diagram-sync, campaign-calendar, community-monitor,
competitive-analysis, content-generator, growth-audit, growth-execution,
roadmap-review, seo-aeo-audit — whose handlers call
`verifyScheduledIssueCreated` (eight of them persist through the
`safeCommitAndPr` handshake, which refuses to commit the run's artifacts until
the issue is seen; roadmap-review commits through its own hook-guarded path
and verifies the same way). Plus legal-audit, by operator
decision (D1, plan review 2026-09-11): its issues are per-gap findings rather
than reports, so it sits in the directive map and never in the sweep. The list
lives in one leaf, `RUN_REPORT_CRONS` in `_cron-run-reports.ts`; the
measurement script mirrors the label set and a parity test keeps the two in
lockstep. The population key is "calls `resolveOutputAwareOk`", NOT the
heartbeat's `TASK_INVENTORY` — the brainstorm keyed on that and was wrong by
four.

**First live contact: #8059.** Eleven hours after the gate merged,
cron-community-monitor was denied on its prescribed filing and complied via
exit 1 — a community digest relabelled `meta/machinery`. The gate did what it
says; the population was mis-specified. For these crons the issue *is* the
proof of output: a run that cannot file it is a heartbeat failure and a lost
artifact, not a saved filing.

**Why this is class-2 reasoning inside class 3.** The filing-surface table
exempts workflow-YAML filings (class 2) because they are "mandated by
construction" — a machine emits them on a schedule, no discretion is
exercised, and the gate never reached them anyway. The run-report crons are
mandated by construction in exactly that sense, but they file from inside the
Inngest substrate (class 3), which the gate DOES reach. The three exits were
designed for discretionary, LLM-authored findings; a filing whose absence fails
the run is not one. So the exemption is the class-2 exemption, applied to the
subset of class 3 that shares class 2's property, and to nothing else.

**The fourth exit.** A directive line `run-report-label <label>` written by the
substrate (`_cron-claude-eval-substrate.ts`) into the per-spawn
`cron-allow.txt` — the ADR-058 grammar, the third directive shape — and
honoured by the hook iff a REAL `--label` token (any of the six spellings,
comma-anchored, dequoted) equals it. **Label only.** A `[Scheduled]`-prefixed
title-half was considered and cut: campaign-calendar's REQUIRED filings are
`[Content] Overdue: …`, so a title shape would have re-denied the one cron
whose issue titles are not the report shape. The agent can neither read nor
write `cron-allow.txt`, and the line is absent for every cron outside the map,
so the exit is not narratable: nothing an interactive filer or an off-map cron
can type reaches it. That is what makes it not the cut marker.

**The file-and-vanish path is closed for non-report titles, and counted otherwise.** A finding that borrowed
the label to pass the gate would still be a `scheduled-*` issue authored by
`app/soleur-ai`. The sweeper closes only `[Scheduled]`-titled,
`app/soleur-ai`-authored issues after `closeAfterDays`, so a label-borrowing
finding with a non-report title is never swept and stays visible; and every
filing under these labels is counted by measurement line 1c as a second
irreducible floor — inside the gate's reach, not reducible by it — so a
residue shows in the weekly numbers rather than vanishing.

**`keep-open` carries one meaning on three surfaces.** It is the sweeper's
kill-switch (`KILLSWITCH_LABELS`); the machinery drain excludes it from both
pool counts and applies it to the standing measurement issue it creates; and
measurement line 1d (`meta/machinery` minus `keep-open`) subtracts EVERY
`keep-open` machinery filing in the window, not only the standing issue — a
machinery finding an operator protects from the sweeper also leaves the
exit-1 count. That is the intended reading: a filing a person chose to keep
is no longer machinery exhaust the lever is measured against.

**Rejected alternatives, each with its mechanical reason.**

- *Once-per-run marker* (allow the first filing, deny the rest): `PreToolUse`
  fires on allow, not on success. A denied-then-retried or failed first
  `gh issue create` would consume the run's one allowance and the real filing
  would be denied.
- *Handler-side filing* (the TypeScript handler files the issue, the agent
  never does): the issue is the proof-of-output. Moving it out of the agent's
  run makes the verify step attest to the handler's own action, which is the
  self-reported-success shape this repo keeps removing.
- *`cronName` in argv or env*: ADR-058 keys per-cron policy on directive lines
  in the file precisely so the hook never trusts a name the spawn could carry.
- *A new closer*: the sweeper already carries the human-triage, kill-switch,
  `action-required` and FAILED-report guards; a second closer would be a second
  pin on every one of them.
- *A hook-written deny log* (`.jsonl` under `.claude/`): `permission_denials[]`
  in the result event already carries every deny — measured 2026-09-11 — so
  the substrate reads it there and emits `SOLEUR_CRON_FILING_DENY`; a second
  log would be a second copy of the same fact on a surface no runner can read.

**Where the operative text lives.** The hook header
(`cron-bash-allowlist-hook.mjs`, the EXIT 0 block) is canonical. This addendum,
ADR-058's consequence bullet, and the `wg-defer-only-after-inline-triage` body
are pointers to it, not restatements.

### Reconciliation with ADR-155

The third exit is `Mandated-By: <rule-id>` — the same closed, human-gated
vocabulary ADR-155 established. This is what makes the gate that *mandates* a
filing and the gate that *restricts* filing **one** gate rather than two that
disagree. The hook does not re-derive the tagged set; that is `net-issue-flow.sh`'s
job, from the merge-base corpus. The hook accepts a well-formed claim and lets
the merge boundary adjudicate it. Two gates, one vocabulary, no second pin on
the same fact.

**This ADR adds, weakens, and drops no `[mandates-filing]` marker.** Verified:
`git diff origin/main -- AGENTS.rules.md | grep -c 'mandates-filing'` is 0.

### The threshold's provenance

`<=100 lines AND <=4 files` is **not invented here**. ADR-131 records it moving
from `<=30 lines/<=2 files` to `<=100/<=4` "with instrumentation", and
`.claude/hooks/ship-net-issue-flow-gate.sh` quotes the same pair as "the
cost-of-filing auto-flip" in its remediation text. The citation is part of the
refusal message: a gate that names a threshold nobody can trace is how the
override reflex gets trained.

### Relationship to ADR-131 — stated, because it is uncomfortable

ADR-131 ("Gate moratorium and a meta-work filing budget", 2026-07-20) diagnosed
this same root cause and is `status: proposed` — deliberately, because both its
proposals are the operator's call. **Its Proposal 1 is a moratorium on new
gates, linters, probes and scheduled checks.**

This ADR adds one gate. If Proposal 1 is adopted, this is exactly the kind of
addition it would have required an explicit exception for. Recorded here rather
than left for a reader to notice, with three points:

- The moratorium is not in force, so no exception is required today.
- ADR-131's own framing supports this change's *direction*: it says the two
  shipped mitigations "act on the rate", and names acting on the rate as the
  right axis.
- If the operator adopts Proposal 1, this gate should be counted against the
  budget retroactively rather than grandfathered.

### The filing surface, and which classes the gate actually covers

A gate is only worth the population it reaches. The filing surface has five
classes; this is what covers each, stated so the claim cannot be read wider than
the mechanism supports.

| # | Filing path | Covered by |
|---|---|---|
| 1 | Interactive / `/work` / `/review` Bash `gh issue create` | `guardrails:require-filing-justification` |
| 2 | `.github/workflows/*.yml` | **Not covered, deliberately.** Machine-authored infra alerts (drift, health, advisor scans) never traverse a `PreToolUse` hook and are mandated by construction. |
| 3 | Inngest cron agent substrate | `cron-bash-allowlist-hook.mjs` — the same three exits, plus the substrate-issued `run-report-label` directive (exit 0) for the run-report crons only (2026-09-11 addendum) |
| 4 | `gh api …/issues -X POST` | `guardrails:require-filing-justification` (trigger widened) |
| 5 | Octokit / MCP `create_issue` | **Not covered.** `github-tools.ts` and `mutate-workstream-issue.ts` call Octokit directly, and the hook's matcher is `Bash`. |

**Class 3 is the one that mattered and it is why this is not a single-hook
change.** `buildCronEvalSettings` returns a per-spawn settings overlay whose only
`PreToolUse` entry is `cron-bash-allowlist-hook.mjs`; the eight-deep chain in
`.claude/settings.json`, `guardrails.sh` included, is never loaded. Ten
scheduled agents carry `gh issue create` through
`ISSUE_CREATOR_BASH_ALLOWLIST` and file discretionary, LLM-authored findings —
precisely the audit-exhaust population behind the 626:39 skew. A gate covering
class 1 alone would have gone green while missing the majority of what it names.

The class-3 check runs AFTER the allowlist match, so it can only ever NARROW:
a cron whose allowlist omits the verb is already denied and never reaches it.
That property is contract-tested, not asserted.

**Two constraints specific to the cron surface, recorded because they are not
obvious.** The hook denies multiline commands as a pre-existing containment
rule, so exit 2 there is reachable only via `--body-file` — which is the shape
this repo prescribes anyway. And the shared taxonomy is resolved from the
module's own location rather than the CWD: a CWD-relative read silently returns
empty wherever the process did not start at the repo root, which degrades exit 2
out of existence while looking like a clean run.

### This is a SHAPE check, not a semantic one

The gate asserts that a filing *named* a surface and *measured* a size. It
cannot assert the named consequence is true. The design bet is that exit 1 makes
honest compliance cheaper than gaming, and that `Fix-Size:` is not gameable by
adjective.

**And a DIRECTIONAL limit, which is the sharper one.** `Fix-Size:` is
self-reported and unverified, and the escape from the refusal is to claim a
LARGER fix — an agent that wants to file rather than fix writes
`Fix-Size: 300 lines / 12 files` and passes. "Not gameable by adjective" is true
and answers a different objection; it is gameable by numeral, and the gradient
points the wrong way. Compounding it, the shared taxonomy admits generic tokens
(`CLI`, `command`, `page`, `report`, `document`), so a machinery finding about
`/ship` can satisfy exit 2 with "User-Impact: the `/ship` command blocks". Neither
is fixable inside a shape check. What bounds them is that metric 1 is a PURE
filing count with no machinery exclusion — taking exit 1 does not hide a filing
from the headline — so gaming shows up as a rate that does not fall, within four
weeks, which is the backstop this ADR already names.

**The derivable-inputs predicate is a deny-list, and this ADR's own taxonomy
argues against deny-lists.** `.claude/hooks/lib/user-surface-taxonomy.txt` says a
deny-list "can only ever catch phrasings already in it; it rots against whatever
wording the current review agent happens to use." That applies verbatim to the
missing-numbers trigger, which matches a fixed set of phrasings, and its accept
arm is one-token satisfiable. It is retained because the alternative — a third
required field — is the form this design already rejected as enforcing nothing,
and because its failure mode is silence rather than a false pass. Recorded as
the one place the design contradicts its own stated principle. The weekly rate measurement is the backstop: if the rate does not
fall, the gate is being gamed, and that is visible within four weeks.

### Addendum 2026-09-14 — the second instance: the per-PR workflow generator

The issue backlog was the first generator this ADR named. #8149 records a
second with the same shape, beside it:

| Generator | Finite resource | Symptom (measured) |
|---|---|---|
| Adversarial review agents filing issues | operator attention / closing capacity | 1,455 open, +571 net over 8 weeks (Context above) |
| 23 workflows declaring a `pull_request` trigger | the GitHub Free-plan runner pool (20 concurrent hosted jobs); runner availability binds 76% of `main` CI runs | 186 jobs queued / 6 running on 2026-09-10; ~56 declared jobs per PR push |

The merge queue was re-evaluated as the fix and re-rejected — ADR-032's
2026-09-14 amendment carries that ruling and the new capacity factor. What
ships instead follows this ADR's ordering: reduce the stock once, then move the
lever to the moment the generator acts.

**The one-time reductions.**

- *Fold.* `readme-counts`, `lint-conversations-update-callsites` and
  `rule-metrics-shape` — each checkout + one script, 0.2 m measured, no
  `needs:`, not a required context — become three steps of the existing
  `lint-bot-statuses` advisory-lint bucket: −3 declared jobs per push, PR and
  `main` alike; `ci.yml` 25 → 22 jobs. `encryption-posture` is deliberately
  kept standalone on its #6901 / #6907 soak.
- *PR-only `cancel-in-progress`.* `pr-quality-guards.yml`, `secret-scan.yml`,
  `dependency-review.yml`, `legal-doc-cross-document-gate.yml` and
  `skill-security-scan-pr-trailer.yml` had no concurrency block, so a
  superseded push left their runs orphaned on the pool; they now carry
  `ci.yml`'s exact block (per-ref on `pull_request`, per-SHA otherwise, cancel
  only on `pull_request`) — up to 19 orphaned jobs reclaimed per superseded
  push. Four workflows are excluded, each for a stated reason:
  `tenant-integration.yml` holds the dev-Supabase mutex and a mid-run cancel
  can leave fixture residue; `infra-validation.yml` and
  `apply-sentry-infra.yml` run terraform against a remote backend and a cancel
  mid-plan can leave a state lock; `constraint-gates.yml` is parity-locked to
  the constraint-scaffold template. One accepted cost, recorded only here and
  in the ledger row: `secret-scan.yml`'s weekly `schedule` arm keys on `main`
  HEAD's SHA and so shares the push-arm group, so a same-SHA re-run of the push
  run can drop a pending weekly scan (the workflow has no heartbeat; the next
  push or the next week re-covers it).

**The filing-time lever.** `scripts/pr-fanout-ledger.txt` lists every workflow
that fires on a PR push with its declared job count, path filter, cancel
behaviour and a consequence; `plugins/soleur/test/pr-fanout-ledger.test.sh`
enumerates the tree and reds the `test` check when a firing workflow has no
row, a row's workflow no longer fires, a declared job count exceeds its row,
a `paths` / `cancel` flag disagrees with the file, or a block copied with
`ci.yml`'s cancel ternary does not carry `ci.yml`'s group. "Fires on a PR
push" includes the transitive case — a `workflow_run` chained off a firing
workflow with no branch filter (`fix-constraints-stage-b.yml`) — and a
`uses:` job counts its local callee's jobs, since it dispatches them. The
ledger's column definitions are the single source; the test implements them. The discipline is the issue
gate's: a shape check — the consequence must be non-empty and at least four
words — not a semantic one. It cannot tell a true consequence from a written
one; what it removes is the free filing, so no workflow can add a per-PR trigger
without naming what it costs.

**Deliberately not done, and ledgered with the reason.**

- Path-filtering `constraint-gates.yml`. Its body is parity-locked to the
  constraint-scaffold template (`parity.test.sh` check 4), and always-run is
  the template's stated design — promotable to a required check without a
  pending-forever `paths:` deadlock.
- Deleting the disabled `claude-code-review.yml`. It has been
  `disabled_manually` on GitHub's side since 2026-02-12 — a state invisible in
  the tree — but `knowledge-base/legal/article-30-register.md` PA-33 carries a
  dated member snapshot that counts it, with no parity test to catch the
  stale. The ledger row makes the off-tree disablement visible instead.

### Addendum 2026-09-24 — superseded runs are reaped by head SHA, across workflows

The 2026-09-14 reductions left superseded runs orphaned wherever a workflow could
not carry a self-cancelling block. On 2026-09-23 the operator cancelled 17 such
runs by hand: `tenant-integration.yml`, `vendor-pin-verify.yml`,
`infra-validation.yml`, `constraint-gates.yml`, `cla-evidence.yml`, `cla.yml`
and CodeQL default-setup `dynamic` runs (which have no YAML file at all).

**Decision.** The ledger's `cancel` column keeps scoring a workflow's OWN
concurrency. Cross-workflow supersession is handled by one repo-wide reaper,
`.github/workflows/cancel-superseded-pr-runs.yml`: on every same-repo PR
`synchronize` / `reopened` it cancels this PR's runs whose `head_sha` is no
longer the PR head. The invariant every PR workflow now lives under: **a run on a
non-head SHA of a same-repo PR may be cancelled; a run on the head SHA never is.**
`cancel-in-progress: false` on `tenant-integration.yml` / `vendor-pin-verify.yml`
therefore stays: it guards a same-SHA cancellation (#5585 R3, a same-ref re-run
race; the aggregator pattern is ADR-032's "Amendment — 2026-06-29 (#5585)"), which
the reaper cannot produce. The selection rules live in one place, the header and
`SELECT_JQ` of `.github/scripts/cancel-superseded-pr-runs.sh`, pinned by
`.github/scripts/test/test-cancel-superseded-pr-runs.sh`. Two of them are policy
and belong here: a `pull_request` / `pull_request_target` run is reaped only if
its workflow is a row of **this ledger** (a row means it re-runs on the new head;
`board-status-sync.yml`, which fires on `opened`/`closed` only, would otherwise be
cancelled and never replaced), and a `pull_request_target` run (secrets, outside
writes) is re-read immediately before its cancel and spared once it has started.

**Trust boundary.** The workflow is `pull_request` and holds `actions: write` —
the first in this repo — so the executed script and this ledger are checked out
from the default branch, never from the PR (editing `.github/scripts/` needs no
`workflows` permission). The workflow YAML ↔ script env contract only grows.

**Corrections to the 2026-09-14 addendum above** (that text is left as recorded).
`infra-validation.yml` and `apply-sentry-infra.yml` cannot "leave a state lock":
every R2 backend runs `use_lockfile = false` (ADR-006). `tenant-integration.yml`'s
"fixture residue" is narrower than stated: `run-migrations.sh` applies each
migration with `psql --single-transaction`; the residual is per-run test rows,
the same state a `timeout-minutes` kill already produces. The three ledger rows
carry the corrected reasons.

**What still runs on a reaped run.** Graceful `/cancel` first, so `if: always()`
jobs and steps still execute and conclude on the OLD SHA: the
`tenant-integration-required` / `vendor-pin-required` / `sentry-destroy-required`
aggregators (the tenant verdict now names the reaper as the likely cause), the
drift re-probe, and `infra-validation.yml`'s "Post plan comment", which briefly
overwrites the sticky plan comment with a failure until the new head's plan runs.
Non-head SHAs never gate the PR, so no synthetic statuses are posted.
`fix-constraints-stage-b.yml` acts only on a stage-a `success`. A was-green
certificate `G` loses any run still in flight on it once the branch moves past
`G` (see `plugins/soleur/skills/ship/references/settle-then-admin-merge.md`).

**Force-cancel second pass (#8669 follow-up).** Measured after merge: a graceful
`/cancel` returns 202 yet can leave a run `queued` indefinitely. The operator's manual
reap had 10 of 31 still queued, and the first live reap (#8687, run 35989289752) had
2 of 3 still queued at 60 s. Each of those had 0 in_progress jobs, 1 queued job and
2 done. So after `CSPR_FORCE_DELAY` (45 s), the reaper re-reads each run it cancelled
itself and calls `/force-cancel` only when the run is still `queued` **and** its job
list is readable, non-empty and contains no `in_progress` job. A run with a job
executing is never force-cancelled, because force skips `always()` steps. A force
failure is a `::warning::`, never red.

**Rejected.** Flipping `cancel-in-progress` on tenant-integration /
vendor-pin-verify (cancels same-SHA runs); adding `concurrency:` blocks to
`cla*.yml` / `constraint-gates.yml` (privileged run shape kept on purpose;
template parity) — and CodeQL `dynamic` has no file; `styfle/cancel-workflow-action`
(no event filter, no `refs/pull/N/head` coverage, a third-party action holding
`actions: write`); a `pull_request_target` trigger (privileged, for a marginal
gain); synthetic statuses for cancelled contexts.

**Open measurements** (appended after the first post-merge reap): whether a
CodeQL `dynamic` cancel returns 202 or 403 for `GITHUB_TOKEN` (a 403 is a
`::warning::`, never red), and whether a reaped tenant-integration run released
the dev-suite mutex through its `if: always()` release step or through the
holder's socket death (the `tenant-integration.yml` comment says the step
"cannot run"; GitHub documents `always()` as running on a cancelled run).

## Consequences

- `--milestone` alone no longer allows a `gh issue create`. It is necessary but
  not sufficient. The fixtures asserting the old contract were migrated in the
  same change.
- `net-issue-flow.sh` is deliberately **unchanged**. The machinery ledger stays
  inside the gate's count: the label separates visibility, never accountability.
  Excluding it would let the machinery ledger grow with no rate gate at all.
- The user-surface taxonomy is a single shared file read by both the gate and
  the backfill classifier, so the two cannot drift into disagreeing.
- The backfill is title-scoped, high-precision and low-recall, on measured
  grounds recorded in `machinery-backfill-proposal.md`. Recall is recovered by
  the gate labelling new findings at source, not by widening the classifier.
- **The weekly cadence measures and enforces; it does not yet close.** Stated
  plainly because a green run would otherwise imply the opposite. The drain step
  invokes `/soleur:drain-labeled-backlog`, which delegates to `/soleur:one-shot`
  and closes issues through a merged PR carrying `Closes #N`. That needs
  branch-push and pull-request authority; the workflow deliberately runs with
  `contents: read` and `issues: write`, so the closing arm cannot fire. Widening
  an unattended weekly agent to `contents: write` is a privilege and spend
  decision, not an implementation detail, and it is not taken here.
  Consequently, on merge the pool is 0 (the backfill proposes, it never applies)
  and the floor is waived every week. What this change guarantees is that the
  waiver is **legible**: the floor step emits `WAIVED-EMPTY`, `WAIVED-SUPPLY`,
  `MET` or `BREACH` into the standing measurement issue, and `WAIVED-EMPTY`
  says in words that it is not evidence of a drained backlog. The failure this
  avoids is the one the change exists to remove — an instrument whose green is
  indistinguishable from its blind spot. Closing the loop means applying the
  backfill and granting the drain the authority to open its PR, in that order.
- Two of the three levers that reduce the RATE are therefore live on merge (the
  ledger and the filing-time gate); the sweeper reduces the STOCK from
  2026-10-10; the weekly cadence reports. The success criterion is stated against
  the filing rate precisely because that is what the live levers move.

## Measured corrections to the originating brief

Recorded so the next reader does not inherit them.

1. **The evidence rule as specified does not work.** The brief and plan
   specified "title or body" for both classifier conditions. Body scope is
   vacuous as a negative — 191 of 200 bodies (96%) name a surface token
   incidentally — admitting 3%. The hybrid admits 103/200 but proposes live
   incidents (a dead `SUPABASE_PAT`, a docker login failing every deploy) as
   machinery. Only title scope discriminates. The underlying reason: Soleur's
   real infrastructure *is* guards, gates and probes, so an outage and a
   finding-about-a-guard share a vocabulary.
2. **A `-label:` exclusion in `gh issue list` is a silent no-op.** Measured:
   `gh issue list` discards `--search` when `--label` is present, so the
   self-exclusion control returned the full 200 instead of 0. The REST search
   endpoint honours the negation; `gh issue list` does not. Every user-facing
   drain exclusion is therefore a `jq` post-filter over labels the query already
   returns.

## Addendum - 2026-10-06 (#7122)

Append-only; nothing above is edited. Source decision: ADR-273.

**The run-report population gains a second kind of filer.** The 2026-09-11 addendum defines the population as every cron whose run
completion is verified by its own scheduled issue, and describes the `run-report-label` exit (exit 0) as the substrate-issued
directive that lets the *agent's* `gh issue create` through the filing gate. For `cron-community-monitor` that premise no longer
holds: since #7122 the handler upserts the tracking issue from a validated closed-schema draft, and the agent holds no `gh`
verb at all. `RUN_REPORT_CRONS` therefore carries a `filer` field (`"agent"` for every other row, `"handler"` for community
monitor), and the substrate emits the `run-report-label` directive only for `filer: "agent"` rows. The row cannot stay an agent
row: `runHookSelfTest` probes the run-report filing for any spawn that carries the directive, and would abort every community
spawn on a filing the agent must not be able to make.

**What is unchanged.** The row stays in the population for the two consumers that key on the issue, not on who filed it: the
stale-run-report sweeper (the handler-created issue carries the same App author and the `[Scheduled]` title, closed after the
row's 9-day window) and the measurement mirror (`scripts/issue-flow-measure.sh`, kept in lockstep by the parity test). The other
eight crons that call `resolveOutputAwareOk` are unchanged, including the exit-0 route. The #8059 first-live-contact failure
(an agent relabelling a digest `meta/machinery` to pass the gate) cannot recur for this cron, because the agent files nothing.

**Two consequences to read with the sweeper.** The sweeper keys on the title, the author and an audit-stub body prefix, so the handler's
`not committed - see Sentry` notice line (the dangling-link repair in ADR-273, which replaces only the `Digest file:` line) does not exempt that issue: it is closed
at 9 days like any report, and the closing comment's wording ("the digest file it links is committed") does not describe a
notice issue. The `FAILED`-title and audit-self-report-body exemptions still protect the handler-authored failure issue.
`resolveOutputAwareOk` also changes role for this cron: it is advisory telemetry after a handler write and no longer a gate
(ADR-273, interaction with ADR-126).

## Addendum - 2026-12-17 (#14319)

Append-only; nothing above is edited.

**The ledger guard gains a cancellation census (row A8 of `plugins/soleur/test/pr-fanout-ledger.test.sh`).** A job
with job-level `always()` and no `!cancelled()` keeps running after its run is cancelled, and while it runs it holds
the workflow's concurrency lock, so the superseding run waits behind it (585 s and 618 s measured on
`pr-quality-guards.yml`). Step-level `!cancelled()` does not help: a job started through job-level `always()` runs
its guarded steps anyway.

- **Scope.** Every `pull_request`-firing workflow with a workflow-level `concurrency:` block, whatever
  `cancel-in-progress` says, because `cancel-superseded-pr-runs.yml` cancels superseded PR runs regardless (CTO T12).
  Job-level-only concurrency is out of scope: such a zombie burns runner minutes but holds no workflow lock.
- **Scope rule (T9).** A job is out of scope only when its `if:` (block-scalar aware, `${{ }}` stripped) has no
  top-level OR operator and has one top-level `&&` conjunct that excludes pull-request events. Anything the rule
  cannot prove out of scope stays in scope.
- **Compliance.** An in-scope `always()` job complies when `!cancelled()` is a top-level conjunct of its `if:`.
- **Exemptions.** Required branch-protection contexts must not take `!cancelled()` (ADR-032: a skipped required check
  passes fail-open); a few advisory aggregators are exempt for their own stated reasons. The `EXEMPT` literal in `pr-fanout-ledger.test.sh` is the single source
  of truth for the exemption list; it is not copied here. A stale exemption, for any reason, fails the census.
- **Shared splitter.** The census and `scripts/probe-merge-group-coverage.sh` parse `if:` expressions through one
  module, `scripts/lib/gha_if_split.py`.

Rulings: `knowledge-base/project/specs/archive/20261218-035029-feat-one-shot-14319-cancelled-run-concurrency-locks/decision-challenges.md`.

## Addendum - 2026-12-18 (#14320)

Append-only; nothing above is edited. The A8 exemption keys `apply-sentry-infra.yml:sentry-destroy-required` and `apply-rundevoo-infra.yml:rundevoo-destroy-required` are retired: both workflows left A8 scope when their `concurrency:` block moved from workflow level to the job-level `apply` group (ADR-032 Amendment 2026-12-18), and the `EXEMPT` literal in `pr-fanout-ledger.test.sh` stays the single source of truth for what remains. Where the 2026-09-24 text names the `vendor-pin-required` / `sentry-destroy-required` "aggregators" and `vendor-pin-verify.yml`'s `cancel-in-progress: false` block, read the collapsed single required jobs (their `if: always()` verdict step is what still runs on a reaped run) and no concurrency block on `vendor-pin-verify.yml`.
