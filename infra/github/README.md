# infra/github/ -- GitHub branch-protection Terraform root

Companion to `apps/web-platform/infra/sentry/` — same auto-apply-on-merge
boundary per ADR-031 (revised in ADR-032 for this root). Structured as a
phased runbook for the one-time App-credential verification + import
bootstrap; the sibling Sentry README is structured as a reference doc
because cron-monitors + issue-alerts have parallel lifecycles. State key:
`github/terraform.tfstate` in R2 bucket `soleur-terraform-state`.

Managed resources (both on the `main` branch of `jikig-ai/soleur`, both adopted
via `terraform import` — idempotent, run in CI on first apply, see Phase 1):

- `github_repository_ruleset.ci_required` — ruleset 14145388 ("CI Required"),
  `ruleset-ci-required.tf`.
- `github_repository_ruleset.cla_required` — ruleset 13304872 ("CLA Required"),
  `ruleset-cla-required.tf` (Terraform-ified in #6072, mirroring CI per ADR-032;
  its enforced values are byte-identical to the former imperative
  `scripts/create-cla-required-ruleset.sh`, now a DR-only restore skeleton).

Per AGENTS.md `hr-all-infrastructure-provisioning-servers`, every change to
the required-status-check set must flow through this root. UI edits will
produce drift on the next `terraform plan` -- reconcile by editing this
config to match live state OR re-applying to restore the configured set.

## Authorization model: apply-on-merge

Apply runs **automatically in CI** when a PR touching `infra/github/*.tf`
merges to `main` -- see `.github/workflows/apply-github-infra.yml`. The PR
merge IS the human authorization (`hr-menu-option-ack-not-prod-write-auth`),
mirroring the ADR-031 boundary for `apps/web-platform/infra/sentry/`.

CODEOWNERS (`/.github/CODEOWNERS`) pins `/infra/github/` to `@deruelle` — a
PR cannot merge without code-owner review, so a leaked `DOPPLER_TOKEN` alone
is insufficient to push a ruleset change to production.

Kill switch: include `[skip-github-apply]` on its own line in the merge
commit message to skip the auto-apply for that merge. Destructive plans
(any `delete` action) additionally require `[ack-destroy]` in the merge
commit message, or the apply fails closed.

Manual escape hatch: `gh workflow run apply-github-infra.yml -f reason='...'`
for the first apply post-Phase-0 (when no `infra/github/*.tf` files have
changed yet) or for re-runs after a transient failure.

**Before any terminal-side state write, take a snapshot — there is no other
way back.** R2 does not implement object versioning, so the backend keeps no
history and a bad state write cannot be undone from it (ADR-006 as amended;
gap tracked at #7992). On the auto-apply path above this is moot — nobody is
present before the write, which is why §"Phase 5 -- Rollback" recovers by
reverting config rather than by restoring state. But if you are about to run
`terraform state push`, `state rm`, `state mv` or an `apply` from a terminal,
capture the current state first. Run the whole block — the exports and `init`
are part of it, because `state pull` talks to the R2 backend:

```bash
cd infra/github/
export AWS_ACCESS_KEY_ID=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain)
export AWS_SECRET_ACCESS_KEY=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain)
terraform init -input=false

umask 077                                  # state holds credentials in plaintext
SNAPDIR=$(mktemp -d)
terraform state pull > "$SNAPDIR/tfstate.pre-$(date -u +%Y%m%dT%H%M%SZ).json"
echo "snapshot: $SNAPDIR"                  # note this path; a new shell loses $SNAPDIR
```

Delete it when the operation closes (§5d has the removal step). A snapshot is
worth nothing if it is taken after the write, and this is the last section you
read before one.

## Merge queue (#5780, re-adopted #9454)

> **Status (2026-10-03): active, adopting.** A `merge_queue {}` block in
> `ruleset-ci-required.tf` has enabled the GitHub merge queue on `main` (#9454,
> [ADR-270](../../knowledge-base/engineering/architecture/decisions/ADR-270-merge-queue-with-advisory-codeql-and-post-merge-alert-gate.md),
> status `adopting` until the post-apply canary passes). The `CodeQL` required
> check was **removed** in the same apply: CodeQL cannot report a status context on
> `merge_group` temp refs ([`codeql-action#1537`](https://github.com/github/codeql-action/issues/1537),
> open since 2023, no ETA, true in every setup mode), so a blocking required `CodeQL`
> check and the queue are mutually exclusive. CodeQL is now **advisory**: the
> `pull_request` scan still runs, and `codeql-main-alert-gate.yml` turns the pushed
> commit's CodeQL result into a deduplicated issue about 9 to 11 minutes after each push
> to `main` (measured on one commit; nothing in the deploy chain waits for it, so a
> critical finding can deploy before anyone acts, an accepted residual: ADR-270 and
> its `decision-challenges.md`). History: the first adoption (#5800) deadlocked on exactly that required
> check and was reverted the same day (ADR-032 2026-07-01 amendment; PIR at
> `knowledge-base/engineering/operations/post-mortems/merge-queue-codeql-merge-group-deadlock-postmortem.md`).
> `codeql-1537-revisit-watch.yml` still watches the upstream issue; when it closes,
> re-tightening is one Terraform diff (see ADR-270).

The ruleset carries two rule types, `required_status_checks` (10 contexts at
integration id 15368 — 23 before the #12089 umbrella consolidation) and `merge_queue`. With `strict_required_status_checks_policy
= true`, a PR's CI cannot converge faster than `main` merges on an active day, so
under direct merge the PR is flipped `BEHIND` and restarts forever. The queue builds
each candidate against the projected post-merge state, so "up-to-date" is satisfied
**by construction** — no `update-branch` race. `gh pr merge --squash --auto`
**enqueues** the PR; never push `update-branch` or a merge of `origin/main` to a PR
that is in the queue (a push dequeues it; `plugins/soleur/scripts/sync-pr-behind.sh`
skips a queued PR). Full rationale lives in ADR-270, which supersedes in part the
ADR-032 2026-07-01 and 2026-09-14 rulings.

**Params** (all seven are set explicitly in the `.tf`; the DR skeleton in
`scripts/create-ci-required-ruleset.sh` and this table must carry the same values —
`tests/scripts/test-audit-ruleset-bypass.sh` (Guard 2) compares all three):

| Param | Value | Note |
| --- | --- | --- |
| `merge_method` | `SQUASH` | Matches `gh pr merge --squash`. |
| `grouping_strategy` | `ALLGREEN` | Safety-pinned to `ALLGREEN` by Guard 2 (`#13851` CTO + CLO rulings, ADR-270 / ADR-032): GitHub merge limits do not combine `merge_group` builds, so `HEADGREEN` is inert at `max_entries_to_build = 1` and at `>= 2` would let a deeper passing PR merge a shallower PR that failed single-PR `parked-hold` (`scripts/ci-parked-hold.sh`) or bypassed `kb-archive`'s exempt-label check (`scripts/ci-kb-archive-gate.sh`); CLA (`scripts/merge-queue-cla-verify.sh`) and `scripts/ci-oracle-review.sh` already enumerate members. |
| `max_entries_to_merge` | `3` | Raised 1→3 on #11678 under the ADR-270 raise checklist: batches merge LANDINGS, not `merge_group` builds. `merge-queue-cla-verify.sh` enumerates every member (head_ref names only the deepest). Sanctioned values per Guard 2: {1,3}. |
| `min_entries_to_merge` | `1` | Merge as soon as a candidate is green. |
| `min_entries_to_merge_wait_minutes` | `0` | The provider default (5) would add five minutes to every merge. |
| `max_entries_to_build` | `1` | Sanctioned values per Guard 2: {1,2}. Lowered 2→1 on #12269 (lever E, epic #11556): the 28-day decision window counted 27 cancelled `merge_group` ci.yml runs (FLIP threshold ≥2; clustered on the 2026-11-06/07 congestion burst) — queue-side speculation was discarding real runner-minutes. Revert recipe: restore `2` on all four surfaces (tf, DR skeleton, this table, `merge-queue-stall-check.yml`); soak verdict on #12269 via `scripts/followthroughs/mq-lever-e-verdict-12269.sh`. |
| `check_response_timeout_minutes` | `120` | **Must exceed the slowest required check on `merge_group` including runner start spread.** Canary item 5 (#9454, 2026-10-11) measured 240 `merge_group` CI runs: p50 25.0 min, p95 44.1, longest success 60.5 (above the previous 60), one `checks_timed_out` ejection. Under-setting it *dequeues a green PR*. The stall probe fires at 45 minutes, below it. Raised 60 to 75 on 2026-10-11; the cost is that a hung entry can hold the queue up to 15 minutes longer. Raise again if a success approaches the timeout. Raised again 75 to 120 on 2026-11-03 (#12030): under hosted-runner saturation a `merge_group` CI run took 79 minutes (shards waited 10-28 minutes for a runner) and the entry was ejected with `checks_timed_out`; a hung entry can now hold the queue 45 minutes longer than at 75. The demand side is #12030. |

### Sequencing (what landed together)

The queue dispatches a `merge_group` event against a temporary
`gh-readonly-queue/main/*` ref. A required context whose workflow never fires on
`merge_group` leaves the queue entry **pending forever → the queue stalls**. Everything
the queue needs ships in the same PR as the `.tf` change, and the merge of that PR is
the apply (`apply-github-infra.yml` runs after the files are on `main`, so there is no
window with a queue and no CLA synthetics):

- `merge_group:` is declared on every producer of the 23 CI contexts (PR-1, #5784),
  and `scripts/probe-merge-group-coverage.sh` (run by
  `plugins/soleur/test/required-checks-merge-group-coverage.test.sh`) proves it for
  **both** rulesets on `main`, not just this one.
- The CLA Required ruleset's `cla-check` and `cla-evidence` cannot run on
  `merge_group`; `merge-queue-cla-synthetics.yml` (restored from the pre-#5842
  history) posts them only after verifying the PR head's real contexts
  (`scripts/merge-queue-cla-verify.sh`).
- `merge-queue-stall-check.yml` (restored, `*/10` cron requested, 45-minute threshold)
  files a SUSPECTED-stall issue (verify first; false positives are possible) for an entry
  at `position <= max_entries_to_build` pending past the threshold. It is **best-effort**: GitHub `schedule:` delivery on this repo measured
  gaps of hours, so no issue is not proof of a healthy queue (ADR-270, "Stall probe";
  the dispatch-cron fix is a follow-up).
- `codeql-main-alert-gate.yml` is the post-merge CodeQL signal (page-and-continue; it
  is not a required check and no deploy depends on it).

`merge_group` only fires *after* the queue is live, so the first real exercise is the
post-apply canary below.

### Merge-time requirement: `[ack-destroy]`

Removing the `CodeQL` `required_check` is a nested-block shrink, so the destroy-guard
in `apply-github-infra.yml` blocks the apply unless the merge commit message carries a
line that is exactly `[ack-destroy]` (`workflow_dispatch` cannot carry it). Confirm the
plan shows exactly one `required_check` removal (`CodeQL`) before merging.

### Kill switch

Revert the queue in one Terraform diff and merge: remove the `merge_queue {}` block
from `ruleset-ci-required.tf` **and** re-add the `CodeQL` `required_check` (with
`integration_id = var.codeql_integration_id`). Auto-apply reverts to the pre-queue
behaviour. Adding a required check and dropping the queue block are both `0 destroy`, so
leave `[ack-destroy]` out: it would release any destroy still pending from an earlier
apply. If the apply stops at the destroy guard, that older destroy is why: see "Enqueue
read" in `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`.
The ADR-032 2026-06-30 kill switch ran in about
four minutes. If the queue is stalled, merge the rollback with `gh pr merge --admin`
(`plugins/soleur/scripts/admin-merge-ready.sh` is the readiness gate); if the admin
bypass also fails, PUT the queue-less payload (the DR script's jq-built payload minus the
`merge_queue` rule) to the EXISTING ruleset id: `gh api -X PUT
repos/jikig-ai/soleur/rulesets/14145388 --input <payload>`. Do not delete the live
ruleset first: that leaves `main` with no required checks until a POST lands. The PUT
is prose, not rehearsed, and it replaces the whole object, so keep `bypass_actors` and
`conditions` (ADR-270, "Rollback"). In the queue-off state the merge-group coverage
probe prints `SKIPPED` (queue off) and Guard 2 passes, but the suites that run them in CI
build their pristine from the live queue-ON files, so a queue-removing rollback PR still
reds those two suites and merges with `--admin` (ADR-270, "Rollback").

**Rollback file list** (revert exactly these hunks in one PR):

- `infra/github/ruleset-ci-required.tf` — remove the `merge_queue` block, re-add the
  `CodeQL` `required_check`.
- `scripts/ci-required-ruleset-canonical-required-status-checks.json` — re-add the
  `CodeQL` row.
- `scripts/create-ci-required-ruleset.sh` — restore the skeleton (no queue rule,
  `CodeQL` required).
- This README's params table (Guard 2's queue-off check requires it absent).
- The Guard 2 and `T-rsc` expectations in `tests/scripts/test-audit-ruleset-bypass.sh`
  and the queue-on pristine inputs of that suite and of
  `plugins/soleur/test/required-checks-merge-group-coverage.test.sh` (ADR-270, "Rollback").

### Admin-merge after the queue

`bypass_actors` is unchanged, so admins can still `gh pr merge --admin` past the
queue. Admin-merge is the **queue-bypass-of-last-resort**, not a routine workaround
(the queue removes the BEHIND race). Verifying that the bypass actually skips the queue
is a mandatory canary item, because the rollback depends on it.

### Drift detection

`scheduled-terraform-drift.yml` includes `infra/github` in its matrix, so the whole
ruleset — including the `merge_queue` rule — is drift-detected on a schedule. A
`terraform plan` there also catches a queue rule removed or edited outside Terraform.
The stall probe is blind to a disabled queue by design, so the drift cron's cadence is
the detection latency for a removed queue. One more window to know about: the canonical
JSON on `main` drops `CodeQL` before the live ruleset does (the safe "added" direction
for the daily audit); a rollback has the reverse order and could page a false "removed"
alert.

### DR-restore sync (P1-3)

`scripts/create-ci-required-ruleset.sh` (the documented from-scratch restore path)
carries the `merge_queue` rule in its skeleton and no `CodeQL` required check, with a
sync guard requiring its params to track the `.tf`. The REST API requires **all seven**
parameters together (a partial payload returns 422), and the POST (and the emergency PUT) replaces the whole
payload, so `bypass_actors` and `conditions` ride along too. Omitting the queue rule
would silently disable the queue after a from-scratch restore until the next apply;
the post-DR `terraform plan` is the authority on final values.

### Post-apply canary (flip ADR-270 `adopting` → `accepted`)

> 2026-10-09: ADR-270 was set `accepted` by operator direction ahead of this canary (see `## Amendment 2026-10-09
> (accepted by operator direction)` in ADR-270). The items below that are not yet recorded stay pending and are still
> recorded on #9454.

**First, before anything else (admin bypass):** run one `gh pr merge --admin` of a trivial PR and confirm it
merges past the queue (`bypass_actors` `RepositoryRole 5`, mode `pull_request`). The rollback
depends on this bypass; a failure is an **immediate rollback trigger**. Then:

```bash
# Rule is APPLIED (App-auth token; does NOT prove the queue drains):
gh api repos/jikig-ai/soleur/rulesets/14145388 \
  --jq '[.rules[] | select(.type=="merge_queue")] | length'
# Expected: 1.
# CodeQL is no longer required; the CI Required count is 23:
gh api repos/jikig-ai/soleur/rulesets/14145388 \
  --jq '[.rules[] | select(.type=="required_status_checks") | .parameters.required_status_checks[].context] | index("CodeQL")'
# Expected: null.
```

Then verify the queue *functions*: open a trivial human PR, `gh pr merge --squash
--auto`, confirm it ENTERS the queue (not direct-merge), all 12 contexts (10 CI plus
`cla-check` and `cla-evidence`) report on the `merge_group` temp ref, and it merges
without stalling; record enqueue-to-merge minutes and the observed `mergeStateStatus`.
Then confirm a `weakness-miner.yml` bot PR flows through (it is the only bot PR
workflow using the composite action; its CLA contexts are covered by the synthetic),
confirm every PR that was armed before the apply shows a `mergeQueueEntry`, and
dispatch `merge-queue-stall-check.yml` and `codeql-main-alert-gate.yml` (`dry_run=true`)
to completion. The full list is ADR-270's "Canary measurements"; beyond the above it
adds the `schedule`-event gap of the stall probe, the queue entry `state` and
`position` values and the candidate squash shape observed on a real entry, and the
count of sync pushes per merged PR. The apply workflow's verify step asserts neither
the `merge_queue` count nor the CI Required count (pre-existing), so the canary
commands above are the check.

<a id="actions-event-policies"></a>

## Actions event policies

Not Terraform-managed (#13445).

This section is the single source for why these policies exist, why they live outside
this Terraform root, and how to change them. ADR-032's 2026-12-03 addendum, the learnings
note and the comment lines in the three workflow files point here.

**What and why.** Since 2026-12-02 GitHub blocks the `pull_request_target` event on public
repositories that have no applicable Actions event policy. From about 07:54Z on 2026-12-03
every `pull_request_target` workflow here failed at startup (`startup_failure`, run
47079195740), and the required CLA checks never started, so no PR could merge. Two
repository-level policies, both `enforcement: active` and each with one
`restrict_action_events` rule scoped by `conditions.workflow_path`, fix it (live ids as of
2026-12-03; the script matches by name, so a re-created policy gets a new id):

| Live id (as of 2026-12-03) | Name | `workflow_path.include` | `allowed_events` |
|---|---|---|---|
| 20687 | `allow-pull_request_target-cla` | `.github/workflows/cla.yml`, `.github/workflows/cla-evidence.yml` | `pull_request_target`, `issue_comment` |
| 20709 | `allow-pull_request_target-dev-ledger-reconcile` | `.github/workflows/dev-ledger-reconcile.yml` | `pull_request_target`, `workflow_dispatch` |

Settings page: `https://github.com/jikig-ai/soleur/settings/actions/rules/<id>`. API:
`/repos/jikig-ai/soleur/actions/policies[/<id>]` with header
`X-GitHub-Api-Version: 2026-03-10` (the endpoint may 404 under the default version).
Writes and reads both need repository Administration: write for a GitHub App token; a repo
admin's user token works for a local `--check`.

**The committed form.**

- `scripts/actions-event-policy-canonical.json`: the canonical bodies (`name`, `target`,
  `enforcement`, `conditions`, `rules`), equal to the live policies above.
- `scripts/apply-actions-event-policy.sh`: `--check` (read-only drift check) or `--apply`
  (create or update by name). No argument is a usage error (exit 64).
- `scripts/lint-actions-event-policy.py`: the static guard, a member of the required
  `guards-ruleset` context in `ci.yml`.
- No workflow runs `--check` (#13457). The GET needs Administration: write for a GitHub App
  token, so the read-only Administration mint the drift job held got HTTP 403 on every run
  (run 47282951228, `unverifiable http=403`). The CTO ruling recorded on #13520 removed that
  probe rather than mint an admin-write token twice a day for a read with no security
  impact (any one policy lifts GitHub's default block repo-wide, so the policies are not the
  boundary; the required lint is).
- Instead, the `infra/github` leg of `scheduled-terraform-drift.yml` runs
  `scripts/cla-startup-failure-check.sh` with the job's own `GITHUB_TOKEN` (`actions: read`).
  It makes 11 GETs per run. For each of `cla.yml` and `cla-evidence.yml`: the workflow's
  `state`; its `pull_request_target` runs that ended `startup_failure` in the last 26h; its
  `pull_request_target` runs that ended `skipped` in the last 26h; its `issue_comment` runs
  that ended `startup_failure` in the last 26h; and its newest completed
  `pull_request_target` run. Plus one positive control (below). It returns one verdict:
  - `drift` when a workflow's state is not `active` (a disabled CLA workflow never starts);
    when a `pull_request_target` or `issue_comment` run ended `startup_failure` in the last
    26h (`past`: the finding gives the time it `ages out at`); when the newest completed
    `pull_request_target` run is a `startup_failure` (`ongoing`: it clears only when a newer
    completed run is not `startup_failure`); or when a `pull_request_target` run ended
    `skipped` in the last 26h or the newest completed one did (`skipped`: a skipped required
    check counts as passing, so a CLA job skipped on some PRs lets unsigned PRs merge; the
    window catches a skip limited to fork PRs that the next bot run would hide). `issue_comment` is covered by the 26h window only: there is no
    staleness or newest-run arm for it, because an `issue_comment` run only follows a PR
    comment.
  - `no-evidence` when a watched workflow has no completed `pull_request_target` run in 7
    days (`STALE_DAYS`; quiet gaps of 73h, 96h and 110h with nobody blocked were measured in
    2026, so a shorter window pages on quiet weeks; a disabled workflow is caught at once by
    the `state` read instead);
  - `unverifiable` when a read failed or a response was malformed (never clean);
  - otherwise `clean`.

  The **positive control** lists `cla.yml`'s `pull_request_target` runs with
  `status=startup_failure` and no date bound, and expects at least one, whose conclusion is
  `startup_failure`. It proves GitHub still honours that undocumented `status` filter (if
  the filter were silently ignored, the window reads would return other runs, or none, and
  read as clean). It depends on the historical 2026-12-03 `startup_failure` runs: once
  GitHub's run retention drops them, the control finds none and every run reports
  `unverifiable` (loud, never a silent clean). How long GitHub keeps those runs listed is
  unverified; when it happens, the control needs a new reference.

  Any non-clean verdict files or comments on
  `infra: CLA pull_request_target startup_failure check (jikig-ai/soleur)` (label
  `infra-drift`, verdict on the body's first line), sends the ops email and turns the Sentry
  check-in to `error`. That Sentry monitor slug is shared by the sibling drift legs, so a
  sibling leg's `ok` can resolve this leg's `error`; the issue and the email are the durable
  channels (per-leg liveness is #13538). A later `clean` run closes the
  open issue with a link to that run. A clean verdict means no refused CLA start in 26h; it
  does NOT recover PRs blocked earlier (see
  [CLA startup_failure recovery](#cla-startup-failure-recovery)).
  What this check protects is availability, not the `pull_request_target` boundary (see the
  next paragraph but one): a narrowed CLA policy, or removing all of them, makes the CLA
  runs fail at startup, so merges stop.

**Why not Terraform.** The `integrations/github` provider has no Actions-policy resource:
not in the locked 6.12.1 (`~> 6.10` in `versions.tf`), not in the latest 6.13.0. The
upstream PR (integrations/terraform-provider-github#3725) closed unmerged on 2026-11-25.
Rejected alternatives:

| Alternative | Why rejected |
|---|---|
| Generic REST provider (`Mastercard/restapi`) in this root | Third-party code in the process holding the soleur-infra App key (`administration:write` on the rulesets); no App auth, so a token would sit in state and in plan output that the drift leg posts to a public issue; weakens `-lockfile=readonly`. |
| `terraform_data` + `local-exec` | Runs the write with the apply credential and hides the API call inside HCL. |
| Auto-apply on merge | Needs a standing `administration:write` token on `soleur`. |
| One catch-all default-deny policy | Must enumerate every event of every workflow, and relies on an undocumented wildcard. |

**The default block is lifted repo-wide (measured).** `dev-ledger-reconcile.yml` started on
`pull_request_target` (run 47081720184, 10:00:34Z, queued with a job, not
`startup_failure`) while only the CLA-scoped policy 20687 existed (created 10:00:22Z).
Creating any policy lifted the default block for the whole repository, not per path. So
GitHub no longer stops a new `pull_request_target` workflow here, and
`scripts/lint-actions-event-policy.py` is the **sole control** that does. It reads the `on:`
block of the **entry-point workflows**, the top-level files in `.github/workflows/`. It fails
when:

- an entry-point workflow declares `pull_request_target` and no policy includes its path, or
  a policy includes a path whose file does not declare it;
- a covered file's full trigger set differs from its policy's `allowed_events`;
- a policy is not `active`, is not exact-path scoped, has a non-empty `exclude`, or carries
  any rule other than one `restrict_action_events`.

It judges triggers, not the code a trigger runs: a covered workflow that calls a reusable
workflow or a composite action runs code the guard does not see. Review those callees as part
of the covered workflow.

The 20709 policy is kept even though the lift makes it redundant today: GitHub documents the
default as running "in evaluate mode", so per-workflow scoping may still arrive.

**Residual paths** (not closed by the guard or the CLA run-outcome check):

- **Admin bypass merge.** The ruleset's bypass actors (`bypass_mode = pull_request`) can merge
  a PR whose `guards-ruleset` is red, landing an unlisted `pull_request_target` workflow.
- **Changing the repository default branch.** Since the GitHub changelog of 2025-11-07
  (effective 2025-12-08), `pull_request_target` always takes the workflow file and the
  checkout commit from the repository's default branch, whatever the PR's base. Stale
  branches carrying old workflow copies are therefore inert, but switching the default
  branch to one the guard never ran on brings its copies live.
- **Org-level required workflows** run outside this repository's `.github/workflows/` and are
  not read by the guard.
- **Policy configuration is not compared by automation.** The outcome check sees refused CLA
  starts within 26h (about two 12h runs), a disabled CLA workflow at once, and a CLA pair that
  stopped running for another reason within 7 days. It does not
  compare the live policies with the canonical, so a narrowed or removed
  `dev-ledger-reconcile` policy is unseen (that workflow is not watched, #13528), as is any
  change that leaves the CLA runs starting. A local `--check` shows the configuration
  (the outcome check replaced the probe in #13457).
- **Org or enterprise parent policies.** A local `--check` reads them (`has_parents=true`) and
  classifies each as `parent` drift until it is removed at the org or enterprise level; the
  script never deletes one. No automation reports them.

**Commands.**

```bash
# Read-only; prints verdict=clean|drift|unverifiable, exit 0|1|2. Needs a token that can read
# the policies: a repo admin's `gh auth token`, or an App token with Administration: write.
GH_TOKEN=$(gh auth token) bash scripts/apply-actions-event-policy.sh --check

# Read-only; the drift leg's CLA run-outcome check, run locally. Any token with Actions read works.
GH_TOKEN=$(gh auth token) GH_REPO=jikig-ai/soleur bash scripts/cla-startup-failure-check.sh   # exit 0 clean | 1 drift | 3 no-evidence | 2 unverifiable
```

`bash scripts/apply-actions-event-policy.sh --apply` is an **operator-authorized live write**.
No workflow runs it and an agent never runs it on its own. A PR that needs it carries the
line `- Hold: Operator-authorizes: bash scripts/apply-actions-event-policy.sh --apply`, so
the ship gate surfaces it. The apply is idempotent and re-checks itself afterwards. It
never deletes an unmanaged or org-level policy and never writes a name that appears twice.

**Order of operations for a canonical change.**

- **Widening** (a new `pull_request_target` workflow, or a new event on a covered one):
  run `--apply` after review, before or together with the merge. Otherwise, should GitHub
  ever scope the lift per workflow, the new trigger is blocked; `--check` reports drift
  until the merge lands.
- **Narrowing** (removing a path or an event): merge first, then `--apply`.
- Either way, a local `--check` confirms it.
- **Renaming a policy never settles by `--apply` alone.** `--apply` matches by name, so it
  creates the new name and leaves the old live policy in place, which `--check` then reports
  as `unmanaged` drift. After renaming, an operator deletes the old live policy id (see
  Rollback for the command and its effect).

**Rollback.**

```bash
gh api -X DELETE -H "X-GitHub-Api-Version: 2026-03-10" repos/jikig-ai/soleur/actions/policies/<id>
```

Deleting one policy only drops its event restriction: while any policy remains, GitHub's
default `pull_request_target` block stays lifted for the whole repository. Only deleting all
of them re-blocks `pull_request_target`, which brings the 2026-12-03 `startup_failure` back,
stops the CLA checks, and so **merges stop again**. This is a deliberate act, not a cleanup.
Re-create with `--apply`. The CLA startup_failure issue body points here instead of printing
this command: the drift workflow prints no runnable write (ADR-282 2026-10-15 addendum +
`plugins/soleur/test/token-drift-workflow-causes.test.sh` R1).

**Revisit when** `integrations/github` ships an Actions-policy resource (move these into
this root and retire the script), or GitHub ships a deny-list rule type (a repo-wide
"deny `pull_request_target` except" policy would move the control from the static guard to
GitHub itself). The follow-up to migrate off `pull_request_target` altogether is tracked
separately (filed at ship).

<a id="cla-startup-failure-recovery"></a>

### CLA startup_failure recovery

The single source of recovery steps for the
`infra: CLA pull_request_target startup_failure check (jikig-ai/soleur)` issue and its ops
email. A `startup_failure` creates no check run, so the PR it belonged to shows `cla-check`
or `cla-evidence` as absent and can never merge until the CLA pair runs again on it.

0. **Read the verdict first.** A `no-evidence` issue means no completed CLA run in
   `STALE_DAYS`; check whether any PR was opened in that window
   (`gh pr list --state all --search "created:>=<since>" -L 100`). None, or only
   `GITHUB_TOKEN`-created bot PRs (which trigger no workflows), means a quiet period, not an
   outage. `unverifiable control: no startup_failure run found at all` means the
   `status=startup_failure` filter stopped working, or every refused `cla.yml` run has left
   GitHub's retention: change the control in `scripts/cla-startup-failure-check.sh`, and
   never delete refused `cla.yml` runs (the control depends on them). `unverifiable control:
   control read failed` or `read shape`, like every other `unverifiable` finding, names a
   read that failed. Steps 1-2 apply to `past`/`ongoing` findings; a `skipped`
   finding means unsigned PRs may have MERGED: audit PRs merged since the skip (step 3).
1. **Enumerate every blocked PR.** The report shows only the newest run per workflow and
   event; other PRs may be blocked too. Branch names and PR titles are set by whoever opened
   the PR: never paste them into a shell. Match by commit SHA and title as data instead.
   Open PRs whose current head commit had a refused `pull_request_target` run:

   ```bash
   R=jikig-ai/soleur; t=$(mktemp -d)
   for w in cla.yml cla-evidence.yml; do
     gh run list -R "$R" -w "$w" -e pull_request_target -s startup_failure -L 1000 --json headSha --jq '.[].headSha'
   done | sort -u > "$t/shas"
   gh pr list -R "$R" --state open -L 1000 --json number,headRefOid \
     | jq -r --rawfile s "$t/shas" '($s | split("\n") | map(select(length > 0))) as $r
         | .[] | select(.headRefOid | IN($r[])) | .number'
   ```

   An `issue_comment` run attaches to main's commit (#12821), so its SHA names no PR; its
   `displayTitle` is the commented PR's title. Match titles as data:

   ```bash
   for w in cla.yml cla-evidence.yml; do
     gh run list -R "$R" -w "$w" -e issue_comment -s startup_failure -L 1000 --json displayTitle --jq '.[].displayTitle'
   done | jq -R . | jq -s 'unique' > "$t/titles.json"
   gh pr list -R "$R" --state open -L 1000 --json number,title \
     | jq -r --slurpfile x "$t/titles.json" '.[] | select(.title | IN($x[0][])) | .number'
   ```

   A listed PR may already have a successful CLA run at the same head (a re-run); step 2's
   detect command skips those.
2. **Recover each blocked PR** per `plugins/soleur/skills/ship/references/ready-run-wait.md`,
   the bullet "**An absent `cla-check` or `cla-evidence` that hit `startup_failure`**": it
   detects the refused run at the PR's head and re-fires the CLA pair on a PR event once (a PR
   comment does not re-fire it).
3. **Find the cause.** Compare the live Actions event policies with the canonical:
   `GH_TOKEN=$(gh auth token) bash scripts/apply-actions-event-policy.sh --check` (needs an
   admin-capable token: a repo admin's `gh auth token`, or an App token with Administration:
   write). For a `disabled` finding, re-enable the workflow: `gh workflow enable cla.yml` (or
   `cla-evidence.yml`). A `skipped` finding means the CLA job's `if:` skipped a PR run: read
   that run and the job condition in the workflow file, then list PRs merged since the skip
   (`gh pr list --state merged --search "merged:>=<time>" -L 100`) and confirm each author
   signed the CLA. Changing the policies is
   the operator-authorized `--apply` (see Commands above).
4. **Re-verify** after the finding's `ages out at` time (an `ongoing` finding has none: it
   clears only when a newer completed run is not `startup_failure`): run the local command in
   Commands above, or `gh workflow run scheduled-terraform-drift.yml`. A `clean` verdict
   closes the issue but does NOT recover PRs blocked earlier; step 2 does that.

## Phase 0 -- Doppler setup (one-time, App-auth)

The provider authenticates as a GitHub App per AGENTS.rules.md
`hr-github-app-auth-not-pat`. **Which** App is selected by which variables are
non-empty (#8209, ADR-241 D5): the dedicated `soleur-infra` App when
`GITHUB_INFRA_APP_PRIVATE_KEY` is set, the PR plan job's own read-only
`GITHUB_TOKEN` when only that is available, and otherwise the legacy
`soleur-ai` App (id `3261325`, org-wide installation `122213433` on `jikig-ai`).

The sentence here previously said the App credentials "are already mirrored from
`prd` to `prd_terraform` … so no fresh mint is needed". That mirroring is the
thing #8209 **removes**: the two `doppler_secret` resources are now `removed`
blocks (forget, not destroy), and after operator step O10 `prd_terraform`
resolves `GITHUB_APP_PRIVATE_KEY` to the non-PEM `EVICTED_SEE_ADR_241` sentinel,
which every consumer refuses with `verdict=legacy_app_key_evicted`. Reading the
old sentence after O10 would send someone to re-create exactly the branch-readable
copy this work exists to delete. The Tier-B key is delivered as a GitHub
environment secret on `infra-privileged`; see
knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md.

**In CI the apply runs infra mode only (2026-10-01, #9360).** Terraform has authenticated as
soleur-infra through the infra-credentials loader since #8209's O3; #9360 removed the last soleur-ai
read, the post-apply verify's fetch from `prd_terraform`. Rationale and evidence: ADR-241's Amendment
log, 2026-10-01. Removing the legacy arm from `main.tf` is tracked in #9361.

> **Superseded 2026-10-01 (#9360): do NOT run the two blocks below.** After #8209 O10,
> `GITHUB_APP_PRIVATE_KEY` in `prd_terraform` is the `EVICTED_SEE_ADR_241` sentinel, which the first
> check reports as non-empty, and the "mirror" block would re-create the branch-readable copy of the
> soleur-ai key that #8209 exists to delete. The CI key is `GITHUB_INFRA_APP_*` in
> `soleur-infra-privileged/prd`; the installation to check is soleur-infra's, 166065653. Remedies:
> knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md. The same holds for
> the backend's `AWS_*` leg: `github/terraform.tfstate` lives in `soleur-terraform-state`, which
> `prd_terraform`'s `AWS_*` pair loses read access to at `#14331` O3 (it reads only
> `soleur-terraform-state-pr-readable`), so every local backend operation (`init`, `plan`,
> `state pull`, `import`, `apply`, `state push`) exports `AWS_*` from `TF_STATE_AWS_*` in
> `soleur-infra-privileged/prd` (§Local Terraform invocation there; blocks updated to that form
> 2026-10-24).

Verify Doppler has both secrets:

```bash
doppler secrets get GITHUB_APP_ID -p soleur -c prd_terraform --plain | wc -c
doppler secrets get GITHUB_APP_PRIVATE_KEY -p soleur -c prd_terraform --plain | wc -c
# Both must be non-zero. PEM is ~1.7KB.
```

If either is empty, mirror from the source `prd` config:

```bash
doppler secrets set GITHUB_APP_ID="$(doppler secrets get GITHUB_APP_ID -p soleur -c prd --plain)" \
  -p soleur -c prd_terraform
doppler secrets set GITHUB_APP_PRIVATE_KEY="$(doppler secrets get GITHUB_APP_PRIVATE_KEY -p soleur -c prd --plain)" \
  -p soleur -c prd_terraform
```

The App MUST have `Administration: Write` permission on `jikig-ai/soleur`
(required for ruleset writes). Verify at
<https://github.com/organizations/jikig-ai/settings/installations/122213433>
if `terraform plan` errors with `401 "Resource not accessible by integration"`.

## Phase 1 -- First apply (one-time)

Merging a PR that touches `infra/github/*.tf` (e.g. this one, #4384) triggers
`apply-github-infra.yml` automatically — no manual `workflow_dispatch` needed.
The first apply is a **5 → 15 transition** (5 baseline imported + 9 from
PR #3891 Tier-1/Tier-2 widening + 1 from PR #4384 `enforce`). The 9 #3891
additions land in the same apply because the import-then-plan flow reconciles
the configured set against the live state.

The workflow performs:

1. `terraform init -lockfile=readonly`.
2. **Idempotent import**: if the resource is not in state, runs
   `terraform import github_repository_ruleset.ci_required soleur:14145388`.
   On subsequent applies, this step is a no-op.
3. `terraform plan -out=tfplan` with destroy-guard (`[ack-destroy]` required
   in commit message for any `delete` action).
4. `terraform apply tfplan` (auto-approved — PR merge is the human
   authorization).
5. **Post-apply verify**: `gh api .../rulesets/14145388` (CI) **and**
   `.../rulesets/13304872` (CLA) count probes, recorded in the workflow run
   summary.

The import step is **per-address** (`import_ruleset <addr> <id>` for each
resource), so both rulesets adopt independently — the CI resource being in state
does not skip the CLA import. The CLA first apply is a **no-op reconcile**: the
`.tf` values are byte-identical to the live ruleset (id 13304872), so
`terraform plan` shows no change once imported. To reproduce the CLA import
manually (mirrors the CI block below), run:

```bash
cd infra/github/
export AWS_ACCESS_KEY_ID=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain)
export AWS_SECRET_ACCESS_KEY=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain)
terraform init -input=false

doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
  doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
  terraform import github_repository_ruleset.cla_required soleur:13304872
```

The `AWS_*` exports sit **outside** `doppler run --name-transformer tf-var` deliberately: the
transformer rewrites Doppler's own `AWS_ACCESS_KEY_ID` to `TF_VAR_aws_access_key_id`, so a
command run entirely inside it reaches the R2 backend with no usable credentials. The
transformer is still required — this root needs `TF_VAR_github_app_id` and
`TF_VAR_github_app_private_key` — so the correct shape is two-layer, not one or the other.

> **Superseded 2026-10-01 (#9360):** after #8209 O10 that `prd_terraform` pair is the eviction
> sentinel, so a terminal run in this shape selects legacy mode and fails. Add a third layer: export
> `TF_VAR_github_infra_app_id`, `TF_VAR_github_infra_app_installation_id` and
> `TF_VAR_github_infra_app_private_key` from `soleur-infra-privileged/prd` before `doppler run
> --preserve-env`, so infra mode wins exactly as it does in CI. The backend's `AWS_*` pair moved
> too: `github/terraform.tfstate` lives in `soleur-terraform-state`, which `prd_terraform`'s
> `AWS_*` pair loses read access to at `#14331` O3 (it reads only
> `soleur-terraform-state-pr-readable`) — export `AWS_*` from `TF_STATE_AWS_*` in
> `soleur-infra-privileged/prd` for every local backend operation (`init`, `plan`, `state pull`,
> `import`, `apply`, `state push`; §Local Terraform invocation). The blocks below carry that form
> since 2026-10-24.

### Adopting `jikig-ai/soleur-marketplace` (#7471)

`repository-marketplace.tf` declares `github_repository.soleur_marketplace` — the public
repo that is the plugin's distribution channel (ADR-182). The repo was created out-of-band
with `gh repo create` as a one-time bootstrap and is adopted into state by
`import_repository` in `apply-github-infra.yml`, a sibling of `import_ruleset` with the same
`grep -qxF` exact-address guard.

**The import id shape differs from the ruleset one, and the difference is load-bearing.** A
`github_repository` imports by its bare **name**; the owner comes from the provider block.
Copying the ruleset's `owner:id` form fails at apply:

```bash
cd infra/github/
export AWS_ACCESS_KEY_ID=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain)
export AWS_SECRET_ACCESS_KEY=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain)
terraform init -input=false

doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
  doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
  terraform import github_repository.soleur_marketplace soleur-marketplace
```

**If the App installation is scoped to selected repositories**, the import fails with a 404
that reads like a missing repo rather than a missing grant. Widen the installation to include
the new repo before re-running; the failure aborts the step under `set -euo pipefail` rather
than falling through to a `plan` that would propose CREATE against a name that already exists.

Terraform owns the repo's settings — visibility, description, topics, `archive_on_destroy` —
**and, since #7493, its default-branch ruleset and the contents of
`.claude-plugin/marketplace.json`.** The sentence this paragraph used to carry ("deliberately
**not** its contents ... hand-maintained") is superseded.

### `ruleset-marketplace-pr-required.tf` (#7493)

Two resources, which must be read together:

- `github_repository_ruleset.marketplace_pr_required` — requires a PR with **one approval** on
  the default branch, and blocks deletion and force-push. A pure CREATE: that repo had zero
  rulesets, so there is nothing to import and `import_ruleset` is not involved. (It could not be,
  incidentally — that helper hardcodes `soleur:$id` and cannot express another repo's ruleset.)
- `github_repository_file.marketplace_manifest` — publishes
  `infra/github/soleur-marketplace-manifest.json` to that repo. Adopted via
  `overwrite_on_create = true` rather than a third import shape; at provider 6.12.1 the create
  path GETs the file first and reuses its SHA, so an existing byte-identical file takes an
  update-shaped path rather than 422-ing.

**The two are coupled by the bypass actor, not by ordering.** `bypass_actors` are attributes of
the ruleset resource and ship inside its own POST, so there is no window in which the ruleset
exists without them and a `depends_on` would buy nothing. What breaks is a WRONG bypass — the
App id `3261325` versus the installation id `122213433` — which leaves the file write rejected
and the run red. That is recoverable by a normal merge (the rulesets API is not gated by the
ruleset), so it is a red pipeline, not a deadlock.

**Known gap (2026-10-01, #9360): the bypass actor is still soleur-ai.** The CI apply runs as the
soleur-infra App (5118911), loader infra mode since #8209 O3, but `ruleset-marketplace-pr-required.tf`
still names the soleur-ai App (3261325) as its App bypass actor. A manifest write therefore fails with `409 Repository rule
violations`: the run goes red and the published file and state stay unchanged. Swapping the actor
(and `commit_author`) is a production ruleset write, tracked in #9361, which also carries the ordering
requirement between the two resources. Until then the apply step names it:
`::error title=known-gap-9361::`. It is not a credential fault; do not re-set any key.

**The human bypass actors use `bypass_mode = "always"`, unlike the two sibling rulesets.** This is
deliberate and was measured: in `pull_request` mode the sole maintainer's own merge is refused
(`reviewDecision: REVIEW_REQUIRED`) and requires an `--admin` override, which would make every
routine change an administrator action on the repo a broken install is fixed *through*.

**A destroy unpublishes the plugin.** `github_repository_file` has no `keep_on_destroy`, and
`archive_on_destroy` protects the repository rather than a file inside it. `tests/scripts/
test-destroy-guard-counter.sh` T8 pins that a replacement counts as a destroy.

### What guards what

| Guard | Where | Runs |
|---|---|---|
| `marketplace-manifest-guard` (source validity; member of `guards-ruleset`) | `scripts/marketplace-manifest-validate.sh` | every PR, blocking |
| ruleset matches its declaration | `scripts/verify-marketplace-ruleset.sh` | post-apply; fixtures on every PR |
| published bytes match source | `apply-github-infra.yml` verify step | post-apply (cache-busted body poll — the raw CDN caches 300 s) |
| published manifest still correct | `scheduled-marketplace-drift.yml` | daily; dispatches a reconcile on content drift |

The source gate and the drift gate are not redundant. The drift gate reads the PUBLISHED
artifact, so it can only report a bad manifest after it is live — and with the reconcile arm in
place, a bad SOURCE would be republished daily while a published-vs-source byte-diff reported
in-sync, because published genuinely does match source.

If you want to reproduce the local-terminal plan-diff probe before merge
(sanity check that the diff is the expected set of additions), the
canonical sequence is:

```bash
cd infra/github/
export AWS_ACCESS_KEY_ID=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain)
export AWS_SECRET_ACCESS_KEY=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain)
terraform init -input=false

# Skip the `terraform import` line below if the CI workflow has already
# applied at least once — the resource is already in R2 state and
# re-importing returns `Error: Resource already managed by Terraform`.
# Run `terraform state list | grep github_repository_ruleset` to check.
doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
  doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
  terraform import github_repository_ruleset.ci_required soleur:14145388

doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
  doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
  terraform plan
# Expected (first apply): 10 required_check additions (9 from #3891 + 1
# from #4384), no destroys.
# Expected (post-apply, idle): no changes.
```

(This is read-only against R2 state once import runs — apply still belongs in CI.)

## Phase 2 -- Subsequent applies (auto-on-merge)

Open a PR that edits `infra/github/*.tf` (e.g. adding a new required check
to `ruleset-ci-required.tf`). On merge to `main`, the `apply-github-infra`
workflow:

- Re-runs init + plan in CI.
- Aborts with `[ack-destroy]` guidance if the plan removes any required check
  without explicit acknowledgement in the commit message.
- Applies the change (PR merge is the human authorization per ADR-031).
- Records the post-apply ruleset count in the workflow run summary.

No terminal-side `terraform apply` is required for any normal flow.

## Phase 3 -- Manual verification (optional / debug)

The auto-apply workflow already runs a count probe and writes it to the run
summary. If you want to manually re-verify the live state:

```bash
gh api repos/jikig-ai/soleur/rulesets/14145388 \
  | jq '.rules[] | select(.type=="required_status_checks") | .parameters.required_status_checks | length'
# Expected: matches the current ruleset-ci-required.tf set
# (select-by-type, NOT .rules[0] — GitHub may return rules[] in any order, and the
#  merge_queue rule sits alongside this one as a sibling; see the .tf header.)
```

Spot-check the active contexts:

```bash
gh api repos/jikig-ai/soleur/rulesets/14145388 \
  | jq -r '.rules[] | select(.type=="required_status_checks") | .parameters.required_status_checks[].context' \
  | sort
```

## Phase 4 -- Rotation (App credentials -- none required operator-side)

> **Superseded 2026-10-01 (#9360):** CI applies authenticate as the Tier-B `soleur-infra` App, whose
> key lives in `soleur-infra-privileged/prd`; rotate it there (ADR-241 D5). The text below describes
> the soleur-ai key, which `prd_terraform` no longer holds after #8209 O10. Same for the backend
> `AWS_*` pair: `github/terraform.tfstate` lives in `soleur-terraform-state`, which
> `prd_terraform`'s `AWS_*` pair loses read access to at `#14331` O3 (it reads only
> `soleur-terraform-state-pr-readable`), so every local backend operation sources `AWS_*` from
> `TF_STATE_AWS_*` in `soleur-infra-privileged/prd` (§Local Terraform invocation).

The provider authenticates as the `soleur-ai` GitHub App. App credentials do
not rotate operator-side -- the App PEM lives in Doppler indefinitely.
Rotation cadence is the GitHub App admin UI (`Settings > Developer settings >
GitHub Apps > soleur-ai > Private keys`), with re-mirror to Doppler when a
new PEM is generated. The 90-day PAT rotation cadence documented prior to
PR #4384 is obsolete.

## Phase 5 -- Rollback

**R2 has no point-in-time recovery.** The bucket does not implement the S3 object-versioning
API, so there is no "restore the previous state file" gesture here and never has been. This
section used to open with one; it was inoperable from the day it was written. Measured
2026-09-09: `list-object-versions` returns `NotImplemented` (rc=254) while the control
`list-objects-v2` returns rc=0 on the same credential and endpoint, so this is a vendor
capability gap and not a token-scope problem. ADR-006 is amended accordingly, and the
automatic pre-apply snapshot that would close the gap is tracked at #7992.

**What this root manages — check this first.** Four rulesets are live across the two repos and
this root manages three of them:

| Ruleset | Live id | Managed here? |
|---|---|---|
| CI Required (`jikig-ai/soleur`) | `14145388` | yes — `ruleset-ci-required.tf` |
| CLA Required (`jikig-ai/soleur`) | `13304872` | yes — `ruleset-cla-required.tf` |
| Marketplace PR Required (`jikig-ai/soleur-marketplace`) | `20802604` | yes — `ruleset-marketplace-pr-required.tf` |
| Code Quality Copilot review (`jikig-ai/soleur`) | `19474295` | **no** — not Terraform-managed |
| Force Push Prevention (`jikig-ai/soleur`) | `13044280` | **no** — not Terraform-managed |

If the thing you lost is one of the last two, nothing in this section applies — none of it will
recreate them and `scripts/create-ci-required-ruleset.sh` will exit early reporting that "CI
Required" already exists.

**Route by which failure you actually have.** State records what exists; it is not a lever on
what exists. Restoring old state only makes Terraform *believe* the old set is live, and the
next apply reconciles against the current config — rewriting the damage. So for the common
case the recovery is a **config revert**, not a state operation.

| Failure | Recovery |
|---|---|
| Bad config applied, live ruleset wrong (**the common case**) | §5a — `git revert` and merge; auto-apply reconciles |
| A ruleset was deleted outright | §5b — recreate, then re-import under its **new** id |
| State lost or corrupted, resources intact | §5c — `terraform import` |
| State corrupted **and** config bad | §5a, then §5c |
| You took a snapshot before a terminal-side write and need it back | §5d — last resort |

### 5a. Bad config applied (start here)

`git revert` the commit that broke it and merge the revert. `apply-github-infra.yml` applies on
merge, so the revert reconciles the live ruleset with no terminal access.

**Two things will stop you, and neither is obvious at 3am.**

**The destroy guard fails the apply closed.** Reverting a commit that *added* a required check
removes a nested block, and the guard at `apply-github-infra.yml:360` counts nested deletes.
The apply aborts unless the **merge commit message** contains a line that is exactly
`[ack-destroy]`. Put it there when you open the revert, not after the apply has already failed.

**If the bad apply self-locked `main`, no PR can merge at all** — including the revert. That
happens when the apply added a required context nothing ever posts (the #5780 merge-queue
deadlock three sections above is this exact shape). The way through is the ruleset's own
bypass: `ruleset-ci-required.tf:73` grants `OrganizationAdmin` and `RepositoryRole 5` a
`bypass_mode = "pull_request"` bypass, so an org admin can merge the revert through a live
self-lock. Failing that, edit the rule directly at
<https://github.com/jikig-ai/soleur/rules/14145388> and let the next apply reconcile.

### 5b. A ruleset was deleted outright

`scripts/create-ci-required-ruleset.sh` is the documented disaster-recovery restore path: it
POSTs the full ruleset from the canonical JSON and exits early if one already exists. Run it
rather than rebuilding rules by hand — the CI ruleset carries **23** required contexts
(`grep -c 'context *=' infra/github/ruleset-ci-required.tf`), so hand-restoring a remembered
subset silently under-protects `main`.

> **The recreated ruleset gets a NEW id, and the old one is hardcoded in twelve places.**
> The script POSTs (`gh api "repos/${REPO}/rulesets" -X POST`), and GitHub assigns a fresh id on
> POST — it does not reuse `14145388`. The script prints the new id; write it down. Until every
> site below is updated, `terraform import` 404s, the post-apply verify errors on a deleted id,
> and the merge gate is orphaned:
>
> ```bash
> git grep -n '14145388' -- '*.yml' '*.sh' '*.tf'
> ```
>
> At minimum: `apply-github-infra.yml` (the `import_ruleset` line and the post-apply verify),
> `scripts/update-ci-required-ruleset.sh`, and `scripts/audit-ruleset-bypass.sh`. Substitute the
> new id there **before** running the import in §5c.

### 5c. State lost or corrupted, resources intact

Re-import. `apply-github-infra.yml` imports idempotently on every run, so merging any commit
that touches `infra/github/*.tf` recovers **part** of the state with no terminal access — but
only part, and the remainder fails loudly:

| Resource | Live id | Recovered by |
|---|---|---|
| `github_repository_ruleset.ci_required` | `soleur:14145388` | auto-import on merge |
| `github_repository_ruleset.cla_required` | `soleur:13304872` | auto-import on merge |
| `github_repository.soleur_marketplace` | `soleur-marketplace` | auto-import on merge |
| `github_repository_ruleset.marketplace_pr_required` | `soleur-marketplace:20802604` | **manual import — see below** |
| `github_branch_default.soleur_marketplace` | — | re-apply |
| `github_repository_file.marketplace_manifest` | — | re-apply (`overwrite_on_create = true`) |

**`marketplace_pr_required` is the one that bites.** The workflow does not import it, so after
a total state loss the plan computes a CREATE against a ruleset of that name that already
exists live — a name collision, and the apply dies there, leaving state *partially* restored.
Import it by hand first, then let the merge finish the rest.

See **Phase 1** for the full first-apply sequence — Phase 2 has no import step.

To do it from a terminal, run the whole sequence below as one block. The bare `AWS_*` exports
must sit **outside** `doppler run --name-transformer tf-var`: that transformer rewrites
`AWS_ACCESS_KEY_ID` to `TF_VAR_aws_access_key_id`, which the R2 backend cannot use. The
transformer is still required for the `terraform` calls, because this root needs
`TF_VAR_github_app_id` and `TF_VAR_github_app_private_key` — so the shape is two-layer.
(`state list`, `state pull` and `state push` need only the backend credentials and evaluate no
variables; only `plan`/`import`/`apply` need the `TF_VAR_*` layer.)

> **Superseded 2026-10-01 (#9360):** the same third layer as Phase 1's note applies here: the
> `prd_terraform` pair is the eviction sentinel after #8209 O10, so `plan`/`import`/`apply` also need
> the `TF_VAR_github_infra_app_*` exports from `soleur-infra-privileged/prd`. The `AWS_*` leg moved
> identically: `github/terraform.tfstate` lives in `soleur-terraform-state`, which
> `prd_terraform`'s `AWS_*` pair loses read access to at `#14331` O3 (it reads only
> `soleur-terraform-state-pr-readable`), so every local backend operation (`init`, `plan`,
> `state pull`, `import`, `apply`, `state push`) exports `AWS_*` from `TF_STATE_AWS_*` in
> `soleur-infra-privileged/prd` (§Local Terraform invocation); the blocks below carry that form
> since 2026-10-24.

```bash
cd infra/github/
export AWS_ACCESS_KEY_ID=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain)
export AWS_SECRET_ACCESS_KEY=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain)
terraform init -input=false

terraform state list | grep github_                      # what is already adopted

# Import only what is missing. Re-importing an adopted resource errors
# `Resource already managed by Terraform`. Substitute any id the DR script reissued (§5b).
doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
  doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
  terraform import github_repository_ruleset.marketplace_pr_required soleur-marketplace:20802604

doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
  doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
  terraform plan -out=tfplan-rollback.binary
doppler run -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
  doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
  terraform apply tfplan-rollback.binary
```

Use `apply`, **not** `apply -refresh-only`. After an import the live resources are the truth and
a refresh is harmless; the reason to avoid `-refresh-only` here is narrower — it only updates
state from the API and applies no configuration, so it cannot converge the drift you are
recovering from, and it will look like it succeeded.

### 5d. Restoring a snapshot you took earlier

There is no snapshot on the auto-apply path — no human is present before the write — so this
applies only if you took one before a terminal-side operation (see §"Authorization model:
apply-on-merge"). It is the last resort: prefer 5a–5c.

Read all four before running anything.

- **Try the push WITHOUT `-force` first.** Measured on Terraform v1.10.5: a snapshot whose
  `serial` *equals* the remote's and whose `lineage` matches pushes cleanly, rc=0. That is the
  common case when an apply failed *before* persisting — which is exactly what §"Authorization
  model" tells you to snapshot for. Only a genuinely **lower** serial is refused, with
  `cannot import state with serial N over newer state with serial M`. Reach for `-force` when
  you see that message, not before.
- **`-force` disables the wrong-root guard.** The bucket holds **six** state objects (five live
  roots plus one orphan). With `-force` the `lineage` check is skipped, so pushing another
  root's snapshot over `github/terraform.tfstate` **succeeds silently**.
- **`state push` has no `-backup` flag** (unlike `state mv` and `state rm`), so the restore is
  itself a one-way door. Pull the current bad state to a second file *first*.
- **A snapshot restores the record, not the world.** Terraform persists state incrementally, so
  a half-succeeded apply leaves real resources the restored state does not know about; the next
  apply duplicates them or errors `already exists`. Reconcile with `terraform plan` plus
  `import` / `state rm` before applying.

```bash
cd infra/github/
export AWS_ACCESS_KEY_ID=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain)
export AWS_SECRET_ACCESS_KEY=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain)
terraform init -input=false

SNAP=/path/to/your/snapshot.json          # the file from the §Authorization-model block
umask 077
SNAPDIR=$(mktemp -d)

# Keep a copy of the CURRENT (bad) state before overwriting it — state push has no -backup.
terraform state pull > "$SNAPDIR/current-bad.json"

# Identity check: lineage MUST match; note the two serials.
jq -r '"snapshot lineage=\(.lineage) serial=\(.serial)"' "$SNAP"
jq -r '"remote   lineage=\(.lineage) serial=\(.serial)"' "$SNAPDIR/current-bad.json"

# Equal serial + matching lineage: this succeeds as-is.
terraform state push "$SNAP"
# Only if it refuses with "cannot import state with serial N over newer state with serial M",
# and only after confirming the lineages above match:
#   terraform state push -force "$SNAP"
```

Terraform state holds provider credentials in **plaintext**. Clean up when the incident closes:

```bash
[ -n "${SNAPDIR:-}" ] && rm -f "$SNAPDIR"/*.json && rmdir "$SNAPDIR"
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
```

The `[ -n ... ]` guard matters: in a fresh shell `$SNAPDIR` is unset and `"$SNAPDIR"/*.json`
expands to `/*.json`. `rm` is used rather than `shred` deliberately — `mktemp -d` lands in
`/tmp`, which is tmpfs here, where `shred`'s overwrite guarantee does not hold; the file is
removed, not securely erased, so treat any snapshot as a live credential until the volume is
gone.

**Concurrency hazard.** There is no state lock (`use_lockfile = false` — R2 has no S3
conditional writes), and a terminal sits outside every GitHub Actions concurrency group by
construction, so a terminal-side push races any in-flight CI apply with no mutual exclusion.
`scheduled-terraform-drift.yml` runs in group `terraform-drift`, **disjoint** from
`terraform-apply-github-infra`, so it is not serialized against the apply either. Check both,
and keep the run handle so you can watch or cancel:

```bash
for wf in apply-github-infra.yml scheduled-terraform-drift.yml; do
  gh run list --workflow="$wf" --json status,headBranch,databaseId,url \
    --jq ".[] | select(.status != \"completed\") | \"$wf \(.databaseId) \(.status) \(.url)\""
done
```
