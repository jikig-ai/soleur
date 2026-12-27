---
title: GitHub's pull_request_target default block is lifted repo-wide by any Actions event policy
date: 2026-12-03
category: integration-issues
module: github-actions (Actions event policies; scripts/lint-actions-event-policy.py)
tags: [github-actions, pull_request_target, actions-policy, pyyaml, static-guard, terraform-provider-gap]
issue: 13445
---

# Learning: one path-scoped Actions policy lifts the `pull_request_target` block for the whole repo

## What happened

On 2026-12-02 GitHub started blocking `pull_request_target` on public repositories that have no Actions event
policy. From about 07:54Z on 2026-12-03 every `pull_request_target` workflow in jikig-ai/soleur (`cla.yml`,
`cla-evidence.yml`, `dev-ledger-reconcile.yml`) failed at startup. The runs end in `startup_failure`, and
the annotation on run 47079195740 reads:

> GitHub restricts `pull_request_target` on public repositories by default. To allow the event trigger, configure
> an Actions policy.

The repo had zero policies at the time (`GET repos/jikig-ai/soleur/actions/policies?has_parents=true` with
`X-GitHub-Api-Version: 2026-03-10` returned `total_count: 0`). Two of the three workflows back required CLA checks,
so no PR could merge. The fix was two repository policies, each one `restrict_action_events` rule scoped with
`conditions.workflow_path`: 20687 for the CLA pair and 20709 for `dev-ledger-reconcile.yml`.

## The surprise: the lift is repo-wide, not per path

`dev-ledger-reconcile.yml` started on `pull_request_target` (run 47081720184, 10:00:34Z, queued with a job, not
`startup_failure`) while only policy 20687 existed. 20687 was created at 10:00:22Z and its `workflow_path` covers
only `cla.yml` and `cla-evidence.yml`. So once any policy exists, GitHub no longer applies its default block to any
workflow in the repo, including a new one nobody reviewed.

GitHub's docs say the default applies to public repos "that do not already have an applicable Actions event
policy" and never define "applicable". They also say the default "currently runs in evaluate mode", so this can
change. That is why 20709 stays even though it is redundant today.

## Consequence: the static guard is the sole control

With the default lifted, GitHub stops nothing. The only thing that keeps an unreviewed `pull_request_target`
workflow off `main` is the required CI guard `scripts/lint-actions-event-policy.py`. It requires the set of workflows
that declare the event to equal the policies' `workflow_path.include` union, and each file's full trigger set to
equal its policy's `allowed_events`. Treat it as load-bearing: it is a required member of `guards-ruleset`, it has
its own mutation suite, and its input files have CODEOWNERS rows. The twice-daily live `--check` compares the
committed canonical with GitHub's state. It **detects** a canonical entry with no live policy within about 12 h, but
it cannot **prevent** that workflow from running in the meantime.

> **Superseded 2026-12-04 (#13457):** the "twice-daily live `--check`" above never worked and was removed. Its GET
> needs Administration: write for a GitHub App token, and the drift job minted a read-only Administration grant, so
> every run got HTTP 403. No automation compares the canonical with GitHub's state now; `--check` is a local
> maintainer tool, and the drift leg watches CLA run outcomes instead. See the 2026-12-04 section below.

## Parsing traps the guard had to close (all measured)

- **PyYAML reads the bare key `on` as boolean `True`.** `doc.get("on")` returns nothing for every workflow, and a
  guard built on it sees no triggers and passes. Read `doc.get("on", doc.get(True))`, and assert that at least
  one file declares the event, so a vacuous parse goes red.
- **A duplicate key is kept silently, last one wins.** `on: pull_request_target` followed by `on: push` parses to
  `{True: 'push'}` under `safe_load`. Parse with a `SafeLoader` subclass whose mapping constructor raises on a
  duplicate key at any depth.
- **A quoted `"on"` coexists with the bare `on`.** `"on": push` plus `on: pull_request_target` parses to
  `{'on': 'push', True: 'pull_request_target'}`, and `doc.get("on", doc.get(True))` sees only `push`. A document
  with both keys must fail closed (exit 2).
- **`glob` skips dotfiles.** `glob('*.yml')` does not return `.evil.yml`. Enumerate with `os.scandir`, match the
  extension case-insensitively, and fail closed on a symlink or a subdirectory holding YAML.
- **Never grep for the trigger.** A comment or a `run:` string that names `pull_request_target` is not a trigger,
  and a reflowed key is still one. Parse the YAML.

## Why this is not in Terraform

`integrations/github` has no Actions-policy resource: not in the locked 6.12.1, not in the latest 6.13.0, and the
upstream PR (integrations/terraform-provider-github#3725) closed unmerged on 2026-11-25. The policies are a canonical
JSON (`scripts/actions-event-policy-canonical.json`) plus `scripts/apply-actions-event-policy.sh --check|--apply`.
The `--apply` mode is an operator-authorized live write. Rationale, rejected alternatives, commands and rollback are
in `infra/github/README.md#actions-event-policies`, and ADR-032 carries a dated addendum.

## Rule

- When GitHub adds a default deny that any policy lifts, measure whether the lift is per scope or global before
  you rely on the scope. Here it was global, so the scoped policy is documentation, and the real control has to
  live in CI.
- A guard that reads workflow triggers must parse with duplicate-key rejection, handle both the `on` and `True`
  keys and refuse when both are present, enumerate with `os.scandir`, and fail on zero matches.

## Session Errors

1. **The `iac-plan-write-guard` hook flagged "out-of-band" wording in the plan.** Recovery: reworded it. **Prevention:** none needed; the hook did its job.
2. **`plan-sharp-edges.md` (275 KB) is too large to read whole.** Recovery: read it by heading index. **Prevention:** keep reading large references by heading.
3. **Plan-review item R8 was misfiled as technical, then reclassified as taste.** Recovery: reclassified. **Prevention:** classify each review item against the fork rule before answering it.
4. **markdownlint MD022/MD032 failures, and an ERR trap that did not fire under `set -u`.** Recovery: fixed the lint, and replaced the ERR trap with an EXIT trap plus a completion flag. **Prevention:** an EXIT trap is the default for a fail-closed verdict.
5. **The orphan-suite lint flagged the new suite as double-registered.** Recovery: added a `DOUBLE_COVERED_ACK` entry. **Prevention:** run the orphan lint whenever a suite is registered in `test-all.sh`.
6. **The local affected gate REFUSED (rc=4), and `npm ci` was OOM-killed (rc=137).** Recovery: the operator directed relying on CI. **Prevention:** on this host, treat CI as the gate and run only the hermetic suites the diff touches.
7. **The scan gate refused twice:** shellcheck takes more than 300s on `scripts/test-all.sh`, on main as well. Recovery: re-ran the gate excluding that file and disclosed the exclusion (#13222). **Prevention:** tracked in #13222.
8. **The new credential-handling script shipped without the #7797 xtrace refusal,** so CI `lint-bot-statuses` went red. Recovery: copied the block from `check-cloudflare-token-drift.sh`. **Prevention:** start a script that binds a live token from a sibling that already carries the refusal. The lint already covers this.
9. **Three prose claims were carried over from earlier artifacts without re-checking:**
   - "a widened policy reopens pwn-request exposure"
   - "deleting one policy re-blocks"
   - "ADR-282 forbids DELETE"

   The repo-wide lift measured in this same PR refutes the first two. Recovery: the review seats caught all three, and they were corrected. **Prevention:** for each causal claim the diff adds, name the falsifying command, as review's prose-claim rule already asks.
10. **A review seat claimed a fork PR targeting a non-default base runs that base branch's copy of the workflow.** Recovery: GitHub's 2025-11-07 changelog (effective 2025-12-08) says the default branch's copy always runs. **Prevention:** settle platform execution-model disputes against the vendor's docs before acting on them.
11. **`gh issue create` was blocked twice by a hook:**
    - the body file was written in the same command;
    - the body named no consequence.

    Recovery: wrote the file first and added `Mandated-By:`. **Prevention:** none needed; the hook messages give the remedy.
12. **The review fix push went unwatched until the operator asked "are we monitoring the CI?".** Recovery: read the finished run. The `test` red was the draft light battery, and the infra shards were red on main, now fixed by #13449 and #13451. **Prevention:** `hr-dispatch-async-must-arm-watch` covers this, but its hook (`post-dispatch-watch-gate.sh`) matches only `gh workflow run`, `gh run rerun` and `gh pr merge --auto`, not `git push`, so an unwatched push is still unenforced; #13506 tracks adding it. A review/SKILL.md sentence restating the rule was dropped before merge because review/SKILL.md sat 6 bytes under its body-budget ceiling and the sentence pushed it 355 over (`lint-skill-body-budget`, in `guards-ruleset`). A draft's red `test` is the light battery only when its log says `draft: full battery owed at ready` (ship/references/ready-run-wait.md).
13. **The stop hook caught a closing message that promised a next action without taking it.** Recovery: did the action in the same turn. **Prevention:** none needed; the hook enforces it.

## 2026-12-04: the policy GET needs Administration write

The first drift run after the policies PR merged, dispatched manually by an operator (run 47282951228, `workflow_dispatch`, 2026-12-04 06:39 UTC), reported
`verdict=unverifiable` with `http=403` on the `infra/github` leg, and filed #13520. GitHub's "Permissions required
for GitHub Apps" page lists repository **Administration: write** for `GET /repos/{owner}/{repo}/actions/policies`
and `.../{policy_id}`: reading these policies needs the write grant. The drift job minted an `administration` read
token, so the probe could never pass. A read-only `--check` with an operator's own token returned `clean`, which is
why the gap was not seen before merge: the operator's token is broad and proved nothing about the scoped one.

The CTO ruling (2026-12-04, recorded on #13520) removed the probe rather than widen the mint. An admin-write token
minted twice a day for a read with no security impact is the wrong trade: any one policy lifts the default block
repo-wide (above), so the policies are not the boundary; the required lint `scripts/lint-actions-event-policy.py` is.
The `infra/github` drift leg now runs `scripts/cla-startup-failure-check.sh` with the job's own `GITHUB_TOKEN`
(`actions: read`). It reports `drift` when a `cla.yml` or `cla-evidence.yml` `pull_request_target` run ended
`startup_failure` in the last 26h or the newest completed one did, when an `issue_comment` run ended
`startup_failure` in the last 26h (window only), when a watched workflow's state is not `active`, or when a
`pull_request_target` run concluded `skipped` in the last 26h or the newest completed one did (a skipped required
check counts as passing); `no-evidence` when a watched workflow has no completed run in 7 days; and `unverifiable` when a read fails or the
positive control on the `status=startup_failure` filter finds nothing (never clean). Non-clean verdicts file
`infra: CLA pull_request_target startup_failure check (jikig-ai/soleur)`, email ops and set the Sentry check-in to
`error` (that monitor slug is shared by the sibling drift legs, so a sibling's `ok` can resolve it; the issue and
email are the durable channels, #13538); a `clean` run closes the issue. ADR-032 carries the 2026-12-04 addendum
(#13457).

**Prevention.**

- Before choosing a mint shape for an endpoint, look up that endpoint's GitHub App permission on GitHub's
  "Permissions required for GitHub Apps" page. A GET is not evidence that a read grant suffices.
- Verify a scoped-token probe with that same principal and scope before merge: mint the exact token the workflow
  will hold and run the probe with it. An operator's broad token passing is not evidence.
