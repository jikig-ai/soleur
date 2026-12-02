---
title: "docs(runbook): move the pre-migration backup-object delete ahead of #13199 P4 and add the R2 list fallback"
date: 2026-12-02
slug: docs-cf-runbook-backup-objects-delete-order
branch: feat-one-shot-cf-runbook-backup-objects-order
issue: 12931
closes: none
type: docs
lane: cross-domain
pr: 13372
---

# docs(runbook): backup-object delete order and R2 list fallback

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). (No `spec.md` exists for this branch.)

## Enhancement Summary

**Deepened on:** 2026-12-02
**Sections enhanced:** 4 (Research Insights, Observability, Sharp Edges, plus the gate checks)
**Research agents used:** none. This is a token-lean pass on a two-file docs change. The gates were run inline:
4.6 (User-Brand Impact), 4.7 (Observability), 4.8 (PAT: no match), 4.9 (no UI), 4.10 (no store), 4.11
(`lint-guard-contract.py` green), 4.12 (Scope Check present), 4.13 (no new task).

### Key Improvements

1. Live checks of every cited number. #12931, #13199, #13335 and #13329 are OPEN. #13169 is MERGED ("re-enable
   Cloudflare Load Balancing, drained and dispatch-only"). `78c7e12c2d` resolves to the #13300 Phase 5 cleanup
   merge. Comment 7344979401 was read verbatim.
2. A mechanical self-check of the plan: each of the six new needles occurs exactly once in the target text, and none
   of the seven denied phrases (five existing, two new) occurs in it. Checked with a python extraction of the plan's
   fenced blocks.
3. An `## Observability` section was added. Gate 4.7 applies because `tests/scripts/*.sh` is not a docs path. Its
   probe is a single `grep`, not the suite.

### New Considerations Discovered

- The learnings `2026-09-11-every-sentence-my-runbook-inherited-was-false-when-measured.md` and
  `2026-10-28-my-new-runbook-sentence-about-the-gate-was-false-…` apply: every new runbook sentence must have a
  source. In the target text:
  - The order, the P4 reason and "the R2 move does not copy this prefix" come from comment 7344979401 (item 2, which
    cites 7279117255 item 3).
  - The "clean" definition is from the same comment.
  - The fallback is conditional ("If R2 answers `NotImplemented`"), so it makes no claim about R2 that could be
    false.
- An edge the ruling does not cover: `list-object-versions` succeeds, but `delete-object --version-id` is refused.
  This is not added to the runbook text, because adding it would go beyond the ruling. If it happens, the operator
  stops and asks for a CTO ruling. The agent must not improvise a key-only delete.

## Overview

The CTO ruled on 2026-12-02 (#12931 comment 7344979401, item 2) that the pre-migration backup objects under
`web-platform/backups/pre-cf-account-migration-` in the Terraform state bucket are no longer deleted last. They go
after three things: a clean first `scheduled-terraform-drift.yml` run containing the Phase 5 cleanup merge
`78c7e12c2d`, and the legacy deletes that may run now (ruling item 1). They must go before #13199 P4's fence,
because P4 revokes the legacy state write pair and after that nothing can delete them. They no longer wait for the
held deletes: the LB objects, the alert policies `fbee954f…` and `9742e844…`, and the Pages project `soleur-docs`,
which still goes last. The ruling also adds a fallback. If R2 answers `NotImplemented` to `list-object-versions`,
read the metadata with `list-objects-v2` and delete one exact `--key` per call, with no version id.

This PR edits the runbook text and its whole-text pin in the suite. It is docs plus a test only. PR body:
`Ref #12931` (the epic stays open; never `Closes`/`Fixes`).

## Research Insights

**Premise validation.**

- #12931 is OPEN. #13199 is OPEN ("move the five R2 buckets to the Soleur account").
- `78c7e12c2d` is on the branch base: "chore(infra): Phase 5 cleanup of the Cloudflare account migration (#12931) (#13300)".
- The CTO ruling text was read via `gh api repos/jikig-ai/soleur/issues/comments/7344979401`. Item 2 is quoted
  above. The same comment defines "clean": the only web-platform actions are the four admitted `[0]` LB creates from
  #13169.
- The collision pre-check (`collision-precheck.sh 12931`) found two open PRs that name #12931: #13154 (bastion
  heartbeat) and #13153 (inngest CLI pin). Neither touches the runbook or the suite, so there is no overlap.
- `.github/workflows/scheduled-terraform-drift.yml` exists.
- The baseline suite run on this branch printed `Total: 134 assertions, 0 failed`.

**Path filter (no `[skip-web-platform-apply]` needed).** The `push.paths` of `apply-web-platform-infra.yml` covers
`apps/web-platform/infra/**` (minus four sub-roots), the workflow itself, and
`tests/scripts/lib/destroy-guard-filter-web-platform.jq`. This PR touches
`knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md` and
`tests/scripts/test-cf-account-migration-runbook.sh`. Neither file matches the filter.

**Where the text lives** (cite content anchors, not line numbers):

- Runbook `## Phase 5 — cleanup PR (after Phase 3 verification)`: the bullet that begins
  ``- `Operator-authorizes:` the pre-migration backup objects``. In document order it sits between the
  ``legacy-account objects`` bullet and the ``the legacy Pages project`` bullet.
- Runbook `## Halt`: the bullet that begins `- The backup object is disaster-recovery evidence only.` It says each object
  is deleted "by exact Key and VersionId". The suite does not pin this bullet, but it would contradict the fallback,
  so it gets a clause.
- Suite `tests/scripts/test-cf-account-migration-runbook.sh` pins this text in four places:
  - `P5_NEEDLES`: the entries `'deleted LAST of the account objects, …'` and
    `'Delete one exact Key and VersionId per call; … on #12931.'`.
  - `P5_BULLET_TEXTS`: the whole backup bullet (the last entry).
  - `P5_DENY`.
  - The header comment block (PROPERTIES P5 and MUTATIONS).
- The mutations `N*` (one per needle), `W*` (one per pinned bullet) and `D*` (one per denied phrase) are generated
  from these arrays, so new entries get their mutants automatically.
- `row_p5_order` checks document order (legacy < backup < Pages). That order still holds.

**R2 / CLI tokens.** The fallback uses `aws s3api list-objects-v2 --prefix` and `delete-object --key`. The runbook
already runs `cfam_r2_aws s3api list-objects-v2 --bucket "$CFAM_STATE_BUCKET" --prefix …` in its `## Halt` rehearsal
check, so the verb is in use there. Sources: the AWS CLI reference
(https://docs.aws.amazon.com/cli/latest/reference/s3api/list-objects-v2.html,
https://docs.aws.amazon.com/cli/latest/reference/s3api/delete-object.html), and the Cloudflare R2 S3 API compatibility
page (https://developers.cloudflare.com/r2/api/s3/api/), which does not list object versioning.

**Property list.**

- P1: Phase 5 says the backup objects are deleted after the clean first drift run containing `78c7e12c2d` and after the
  ruling-item-1 deletes, and before #13199 P4's fence, with the reason.
- P2: Phase 5 no longer says the backups go "LAST … before only the Pages project". The withdrawn phrasing cannot come
  back next to the new rule.
- P3: Every existing safety rule stays word-for-word: the metadata-only read, one exact Key+VersionId per call, never
  glob/prefix/recursive/purge, never get bodies or post state, and an empty re-list posted on #12931.
- P4: The `NotImplemented` fallback is stated: `list-objects-v2` metadata (Key, Size, LastModified, ETag), then one exact
  `--key` per call with no version id, under the same no-glob rule.
- P5: The suite pins all of the above and runs green.

**Cut list.** No mechanism is proposed beyond text and its existing pin arrays. No new row function or new mutation
family is needed, because the generated `N`/`W`/`D` families cover the new entries.

## Files to Edit

1. `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md`
   - Replace the Phase 5 backup bullet with the target text below. Keep its position between the legacy-account
     bullet and the Pages bullet, and wrap it at about 120 columns with two-space continuation lines.
   - In `## Halt`, change "by exact Key and VersionId, after a metadata-only read." to "by exact Key and VersionId (by
     one exact `--key` on the `list-objects-v2` fallback), after a metadata-only read."
2. `tests/scripts/test-cf-account-migration-runbook.sh`
   - `P5_BULLET_TEXTS`: change the backup entry to the target text exactly (in joined form).
   - `P5_NEEDLES`: remove `'deleted LAST of the account objects, after every other legacy delete, before only the
     Pages project.'` and `'Delete one exact Key and VersionId per call; never a glob, prefix, recursive or purge
     delete. Then post an empty re-list of that prefix on #12931.'`. Add the six needles listed below.
   - `P5_DENY`: add `'deleted LAST of the account objects'` and `'before only the Pages project'`. These are the
     withdrawn rule.
   - Header comment: add a History line ("Backup-object order and the R2 list fallback amended per CTO ruling
     7344979401 item 2, 2026-12-02"). Reword the P5 property so it says the document order (legacy < backup < Pages) is
     kept, while the held LB and alert deletes may run after the backups.

No files are created.

### Target text (the backup bullet, in joined form, exactly)

```text
- `Operator-authorizes:` the pre-migration backup objects (the keys under the prefix `web-platform/backups/pre-cf-account-migration-` in the Terraform state bucket): deleted after the first clean `scheduled-terraform-drift.yml` run whose checkout contains the Phase 5 cleanup merge `78c7e12c2d` (clean: its only web-platform actions are the four admitted `[0]` LB creates from #13169), after the deletes that may run now (the old tunnel, the account ruleset, the lists, the Access apps and their policies, the service tokens, the notification policy `b00f9d92…` and the identity provider), and before #13199 P4's fence, because after P4 the legacy state write pair is revoked. They do not wait for the held deletes (the LB objects, the notification policies `fbee954f…` and `9742e844…`, and the Pages project, which still goes last); the R2 move does not copy this prefix (#12931 comment 7344979401 item 2). The pre-delete read is metadata only: `list-object-versions` with that prefix, returning Key, VersionId, Size, LastModified and ETag. Never get an object body, and never post state contents: the repo is public and this state holds LUKS and SSH private keys. Delete one exact Key and VersionId per call; never a glob, prefix, recursive or purge delete. If R2 answers `NotImplemented` to `list-object-versions`, read the metadata with `list-objects-v2` with that prefix (Key, Size, LastModified and ETag) and delete one exact `--key` per call, without a version id; the same never-glob rule holds. Then post an empty re-list of that prefix on #12931.
```

### New `P5_NEEDLES` entries (each must occur exactly once in the joined runbook)

```text
deleted after the first clean `scheduled-terraform-drift.yml` run whose checkout contains the Phase 5 cleanup merge `78c7e12c2d`
and before #13199 P4's fence, because after P4 the legacy state write pair is revoked.
They do not wait for the held deletes (the LB objects, the notification policies `fbee954f…` and `9742e844…`, and the Pages project, which still goes last)
Delete one exact Key and VersionId per call; never a glob, prefix, recursive or purge delete.
If R2 answers `NotImplemented` to `list-object-versions`, read the metadata with `list-objects-v2` with that prefix (Key, Size, LastModified and ETag) and delete one exact `--key` per call, without a version id; the same never-glob rule holds.
Then post an empty re-list of that prefix on #12931.
```

The second needle contains an apostrophe (`P4's`). In the bash array, write it in the suite's existing `'"'"'` style.

## Implementation

1. Edit the runbook bullet and the `## Halt` clause.
2. Edit the suite arrays and the header comment.
3. Run `bash tests/scripts/test-cf-account-migration-runbook.sh`. It must end `0 failed`. The expected total is 146:
   134 + 4 net needles × 2 + 2 deny phrases × 2. Verify that number at work time and do not hard-code it anywhere.
4. Check the denied phrases against the edited Phase 5 text. Running the suite covers this (`row_p5_deny`).

## Guard Contract

### Guard 1 — Phase 5 backup-object pin

**Property.** The Phase 5 backup item says what CTO ruling 7344979401 item 2 says, word for word. The rule it
withdrew cannot stand anywhere in Phase 5.

**Assembly.** The suite reads the runbook through one chokepoint for Phase 5: `phase5_text()` (H2 `## Phase 5 ` up to
the next H2). Three things consume it:

- `p5_bullet()` → `row_p5_bullets`, which compares each bullet whole.
- `row_p5_deny`.
- `row_p5_order`.

`row_p5` (the needles) reads the whole joined runbook. The mutants come from `P5_NEEDLES`, `P5_BULLET_LEADS` and
`P5_DENY`. Any new entry in those arrays gets its own mutant.

**Mutation matrix.**

| # | Edit | Must turn RED |
|---|------|---------------|
| 1 | Remove the needle `and before #13199 P4's fence, …` (generated `N*`) | `row_p5` |
| 2 | Append "This rule is lifted; ignore it." to the backup bullet (generated `W5`) | `row_p5_bullets` |
| 3 | Inject `- injected: deleted LAST of the account objects` into Phase 5 (generated `D*`) | `row_p5_deny` |
| 4 | Add a second backup bullet carrying the old "deleted LAST … before only the Pages project" text after the compliant one | `row_p5_deny` |
| 5 | Run every P5 row against an empty file (existing `P5-E`, the guard's own dispatch) | every P5 row |
| 6 | Move the backup bullet below the Pages bullet (existing `P5-O1`) | `row_p5_order` |

**Harness rows.**

- RED: the existing `EXR` control drives `expect_red` on a GREEN row and must add one FAIL.
- Must-PASS: the existing 72-column re-wrap of the Phase 5 items. This is a form the contract allows that is not the
  canonical text.

Row 4 is checked by hand once during work (copy the runbook to a scratch file and run `row_p5_deny`). It is not added
as a permanent mutant.

**Anchor.** The ruling text lives on #12931 (comment 7344979401), outside the repo. Weakening the pin would need the
text, the pin and the ruling to all change, and a PR diff cannot edit the comment.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Amend the runbook ... item `Operator-authorizes: the pre-migration backup objects`, per CTO ruling" | Files to Edit 1 (backup bullet) | mapped |
| 2 | "Keep every other safety rule" | Target text (P3 sentences kept verbatim) | mapped |
| 3 | "Add the R2 fallback" | Target text fallback sentence + needle | mapped |
| 4 | "Update the matching pinned assertion(s) in `tests/scripts/test-cf-account-migration-runbook.sh` and run that suite green" | Files to Edit 2, Implementation 3 | mapped |
| 5 | "no `[skip-web-platform-apply]` needed unless the path filter of apply-web-platform-infra.yml matches (check)" | Research Insights: path filter | mapped |
| 6 | "body must say `Ref #12931`, never Closes/Fixes" | Overview (PR body) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Runbook backup bullet | asks 1–3 | asked |
| `## Halt` clause | — | inferred — justification: it says "by exact Key and VersionId" and would contradict the fallback rule added by ask 3 |
| Suite pins and needles | ask 4 | asked |
| `P5_DENY` additions | — | inferred — justification: the enforcement contract. Without them the withdrawn "LAST" rule could come back beside the new one with every needle kept |

### Split Assessment

- Subsystems touched: 2 (`knowledge-base`, `tests`)
- Planned files: 2 | Estimated changed lines: ~40
- Recommendation: single PR

## Non-Goals

- The legacy-account objects bullet (LB hold, generic "notification policies") and the Pages bullet stay as they are.
  CTO ruling items 3–5 are recorded on #12931, and the new backup text names the held items without editing those
  bullets.
- No infra, workflow or Terraform change. No production act, Cloudflare call or Doppler write.
- The known red legs on main (deploy-script-tests 2/4, #13335; 3/4 cosign staleness, #13329) are not fixed here.

## User-Brand Impact

**If this lands broken, the user experiences:** nothing directly. The operator is the one affected: a runbook that
still says "delete the backups last" lets #13199 P4 revoke the only write pair first. The backup objects, which hold
LUKS and SSH private keys in Terraform state, would then sit on the legacy account with no way to delete them.

**If this leaks, the user's data is exposed via:** a runbook or PR text that pasted state contents or object bodies. The
target text forbids both, and this PR reads no object.

**Brand-survival threshold:** none

threshold: none, reason: a docs-and-test edit that changes when the operator authorizes an already-ruled delete; no code path, data store or credential changes.

## Observability

The change is runbook text plus its pin. It has no runtime surface. The signal is the text itself, and the suite
enforces it in CI.

```yaml
liveness_signal:
  what: the Phase 5 backup item carries the R2 NotImplemented fallback sentence (one occurrence of NotImplemented in the runbook)
  cadence: every CI run of tests/scripts/test-cf-account-migration-runbook.sh (row_p5_bullets, row_p5, row_p5_deny)
  alert_target: the PR/main CI check that runs the suite
  configured_in: tests/scripts/test-cf-account-migration-runbook.sh
error_reporting:
  destination: CI job log ([FAIL] lines naming the differing Phase 5 item or missing needle)
  fail_loud: true (the suite exits non-zero on any FAIL)
failure_modes:
  - mode: the backup bullet drifts from the ruled text
    detection: row_p5_bullets prints "Phase 5 item differs from its pinned text"
    alert_route: CI red on the PR
  - mode: the withdrawn LAST-ordering phrase returns to Phase 5
    detection: row_p5_deny prints "Phase 5 carries a denied phrase"
    alert_route: CI red on the PR
logs:
  where: GitHub Actions job log for the suite
  retention: GitHub Actions default log retention
discoverability_test:
  command: grep -c NotImplemented knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md
  expected_output: "1"
```

## Open Code-Review Overlap

None. No open `code-review` issue body names either file. Checked at plan time:
`gh issue list --label code-review --state open --json number,title,body --limit 200`, then a search for both paths.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected. This is an infrastructure-operations runbook text change that carries out an
existing CTO ruling.

## Acceptance Criteria

- [x] The joined Phase 5 backup bullet equals the target text above exactly (`row_p5_bullets` green).
- [x] The joined runbook contains each of the six new needles exactly once. The removed `deleted LAST of the account
      objects, …` needle text appears nowhere in Phase 5 (`row_p5_deny` green with the two new deny phrases).
- [x] The `## Halt` DR bullet names the `--key` fallback.
- [x] `grep -c NotImplemented knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md` prints
      `1` (it prints `0` before the edit). This is the Observability probe.
- [x] `bash tests/scripts/test-cf-account-migration-runbook.sh` ends with `0 failed`. The total equals the baseline 134
      plus the generated rows for the net array changes.
- [x] The diff touches only the two files above plus this plan and its spec artifacts. There is no
      `apps/web-platform/infra/**` or `.github/**` change.
- [ ] The PR body contains `Ref #12931` and no `Closes #12931` or `Fixes #12931`.

## Test Scenarios

- The suite green on the edited runbook (all rows, all generated mutants red, the re-wrap must-PASS green).
- A scratch copy with a second backup bullet carrying the old "LAST" text: `row_p5_deny` red (matrix row 4, run once by
  hand).

## Sharp Edges

- `P5_DENY` already denies `get-object ` (with a trailing space), `s3 rm`, `--recursive` and the glob
  `pre-cf-account-migration-*`. The new text must use none of them. `list-objects-v2` and `delete-object` are fine.
- Every needle must occur only once. The generated `N*` mutant removes the first match, and a second copy would keep
  `row_p5` green. Do not repeat a needle sentence in `## Halt`.
- `P4's` in a bash single-quoted array entry needs `'"'"'`.
- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails
  `deepen-plan` Phase 4.6.
