---
title: "chore(infra): remove the leftovers of the destroyed Inngest arm token"
type: chore
date: 2026-12-27
slug: chore-inngest-arm-token-last-cleanup
branch: feat-one-shot-12158-last-cleanup
issue: 12158
lane: cross-domain
brand_survival_threshold: none
---

# chore(infra): remove the leftovers of the destroyed Inngest arm token

Ref #12158, Ref #10390 (never a closing keyword: #12158 stays open). Draft PR #14793. Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

Step 3 of 3 of the CTO ruling of 2026-12-24 (comment 8035344645 on #12158). PR #14722 destroyed the unused Inngest arm token:
its merge apply (run 52041368175, 2026-12-27) logged 2 destroyed. This PR removes what that apply still needed (two `-target`
lines and two census entries), the exemption that allowed one of those lines, and the reminder probe for the token. It also
corrects the comments and runbook text that this makes false, and one error in a learning file.

**It plans no destroy and must not carry the destroy ack.** Both addresses are out of the configuration and out of state. Run
52068351369, a later push apply with both lines still present, planned "No changes".

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A broken line continuation in the plan command would make the next infrastructure apply fail before it changes anything.
- **If this leaks, the user's data is exposed via:** no new route. No credential, permission or delivery path changes. Residual: if a forbidden re-run of an old apply creates the token again, no alert names it. The runbook check finds it.
- **Brand-survival threshold:** `none`
- `threshold: none, reason: the workflow edit removes two targets whose addresses are in neither the configuration nor the state, so no apply does anything different.`
- **Threshold decision (challengeable):** `none`, not `single-user incident`, because no user-facing surface, credential or host is touched.

## Research Insights

**Premise validation (2026-12-27).** #12158 is open, #12229 is closed and has lost its `follow-through` label, #14722 and #14682
are merged. The repo secret count for `DOPPLER_TOKEN_INNGEST_ARM` reads 0. The newest push apply, run 52082997142 at `3e57c592c6`, succeeded.

**Property list.** P1: the apply names no arm address. P2: the census tolerates no destroy that already happened. P3: nothing under
`.github` may name the arm secret, with no exception. P4: no probe, suite or registry row is left for a token that is gone. P5: no live
comment or runbook step relies on something this PR removes.

**Cut list.** No new guard (A12 stays, minus its exemption), no census change beyond the two entries, no ADR edit, no `.tf` edit.

**Measured in a scratch clone with the code edits applied** (`PU_TIERB=0`):

| Suite | Result | Floor change |
|---|---|---|
| `tests/scripts/test-cf-account-migration-scope.sh` | 88 passed, 0 failed (2.5 min) | `MIN_ASSERTIONS` 87 to 88 |
| `tests/scripts/test-infra-privileged-tier-census.sh` | 973 passed, 0 failed (5.3 min) | none |
| `plugins/soleur/test/terraform-target-parity.test.ts` | 622 pass, 0 fail (73 s) | none |
| `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` | 128 passed, 118 mutants | none |
| `scripts/guard-vacuity-floor.test.sh` | 32 passed; 515 firing suites, floor 80 (4.5 min) | none |
| `plugins/soleur/test/scripts-shard-totality.test.sh`, `scripts-shard-manifest.test.sh` | 63 and 54 passed | none |
| `scripts/lint-orphan-test-suites.sh` | none orphaned (over 100 s) | none |
| `scripts/followthrough-exec-bit.test.sh`, `scripts/followthrough-predicate-parity.test.sh`, `scripts/followthroughs/inngest-write-token-revisit-12738.test.sh` | passed | none |

So the two TSV rows can be deleted by hand: no suite count and no shard guard moves. #14682 did the same.
`scripts/sweep-followthroughs.test.sh` passes 382 of 382 in the worktree before the edits. In a scratch clone its four T18 rows fail, with
and without the edits, so that is the clone and not this change. Run it in the worktree after the edits. `scripts/test-affected-kb-consumers.test.sh`
passes 32 of 32 with the edits.

**The affected gate selects everything.** `scripts/test-all.sh` is in the diff, so `--print-selection` prints `selected=all`
(`fallback=runner-changed`). Run the suites above by name and let CI's required `test` check decide the rest.

**A12 bans one name.** It matches `DOPPLER_TOKEN_INNGEST_ARM`, in any letter case, so also the secret's Terraform address. It does not match
`doppler_service_token.inngest_arm_write`. The CTO accepted this: the preflight suite refuses that declaration in any `.tf` file.

**Overlaps.** Open PR #14706 (another session, not to be touched) rewrites the cache of `test-cf-account-migration-scope.sh`
and deletes the line right after `ARM_TOKEN, ARM_TARGET`. Whoever lands second gets a small conflict there: keep `ARM_TOKEN`
alone, `s.upper()` and the new row. Older open PRs that share files: #13557, #7390, #9640, #6778.

**Learnings applied.** Every site in the probe's `RETIREMENT` header, then a fresh search instead of trusting that list
(`followthrough-convention.md`). It found the preflight comment, now in scope by ruling.

**Reviews folded in (2026-12-27).** Plan review and the deepen pass ran as one round with two seats, correctness and simplicity; no P1. Both found that the
recovery text left out the assertion floor. They also corrected the OK message, the preflight comment, the concurrency-group list and the image-tag check.

**Proportion.** Research was done inline, with no agent fan-out: the change is small, and four archived rulings cover its shape. The sharp-edges
catalogue of `soleur:plan` was searched for entries about deletions, floors and sweeps, not read in full.

## Files to Edit

1. `.github/workflows/apply-web-platform-infra.yml`: delete the lines `-target=doppler_service_token.inngest_arm_write \` and
   `-target=github_actions_secret.doppler_token_inngest_arm \`. Nothing else.
2. `tests/scripts/test-infra-privileged-tier-census.sh`: delete the two `"#12158 revoke PR"` entries of `INTENDED_DESTROYS`. The four
   `ghcr_*` and the two `fr_s2_probe` entries stay.
3. `tests/scripts/test-cf-account-migration-scope.sh` (**amended after review by R1 and R2 of `decision-challenges.md`:** both names, two rows on a neutral anchor,
   a `mut_row` no-op control, floor 89 and a narrower message; the bullets below are the planning state):
   - header: "`A12-arm-token`: no parsed string of any workflow, and no other file under .github, names the retired Inngest arm token's
     repo secret. No exception: the token was destroyed on 2026-12-27 (#12158)."
   - `ARM_TOKEN = "DOPPLER_TOKEN_INNGEST_ARM"`, without `ARM_TARGET`; the check becomes `ARM_TOKEN in s.upper()`.
   - OK message: "nothing under .github names the retired Inngest arm token's repo secret" (the check does not see the token's own address).
   - one new row after the two existing arm rows:

     ```bash
     mut_row "the apply workflow targets the arm token's secret again" A12-arm-token apply-web-platform-infra.yml 's#^( +)-target=doppler_service_token\.inngest_cutover_write \\$#&\n\1-target=github_actions_secret.doppler_token_inngest_arm \\#'
     ```

   - `MIN_ASSERTIONS=88`, with a changelog line `# 87 -> 88 (#14793): the row that puts the arm secret's old -target line back. Measured: 88 ran.`
4. `scripts/test-all.sh`: delete the three-line #12229 comment and its `run_suite` line. In the #12738 comment, drop "the arm-token probe
   watches only the arm token, so the D2-2 replacement needs its own coverage".
5. `scripts/suite-shard-legs.tsv` and 6. `scripts/suite-durations.tsv`: delete the `scripts/arm-token-revisit-12229` row.
7. `scripts/followthroughs/inngest-write-token-revisit-12738.sh`, header only: from "The arm-token probe" to "still in config" becomes

   ```text
   This probe is that token's revisit coverage, date-only: from 2027-01-08 (the tracker's earliest=) the sweeper
   runs it daily, and it stays loud while the token is still in config. The older arm token was destroyed on
   2026-12-27, and its own probe (#12229) is deleted.
   ```

8. `apps/web-platform/infra/inngest-host-replace-preflight.test.sh`, comment only, at "Every name of the retired arm token":

   ```text
   # Every name of the retired arm token, bare, so that a declaration counts too. The token was destroyed on 2026-12-27 and the apply workflow
   # no longer targets it (#12158). If a block came back, terraform-target-parity.test.ts would demand its `-target` line, and the next merge
   # apply would then create the token.
   ```

9. `knowledge-base/engineering/operations/runbooks/inngest-server.md`:
   - The paragraph "**Removal of the arm token**". Keep that phrase, because eight places point to it by name. Keep the code block.

     ```text
     **Removal of the arm token** (2026-12-27). The merge apply of #14722 destroyed `doppler_service_token.inngest_arm_write` and its
     repo secret (run 52041368175, 2 destroyed; record on #12158). #14793 then removed both arm `-target` lines and the #12229 probe.
     `op=rollback` and `op=resume` have their own write credential and do not depend on any of this. To check that neither came
     back, read both names (names only, no value is printed; no output, or an error, means the read failed):
     ```

   - Step 3b: leave every dated note. Append after the 2026-12-26 note:
     `> **Done 2026-12-27 (#12158):** both are destroyed and #12229 is closed; see "Removal of the arm token" above.`
10. `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`, the paragraph "**The same holds for the Inngest arm token**":

    ```text
    **The same holds for the Inngest arm token (destroyed 2026-12-27, #14722).** Never re-run an apply run from before the merge of
    #14722, and never run `break-glass-apply.sh` from a checkout older than it: either can create
    `doppler_service_token.inngest_arm_write` and the repo secret `DOPPLER_TOKEN_INNGEST_ARM` again, and a create needs no
    `[ack-destroy]`. The command further down looks for the flip-read secret only. After such a run, do the two reads in "Removal of
    the arm token" (`inngest-server.md`). If either item is there, follow the recovery below with these changes: use the two arm reads
    wherever it says to run the command, and count the token as gone only when both reads are clean. #14793 removed both arm
    `-target` lines and the `A12-arm-token` exemption, so the recovery PR restores the lines and undoes all of #14793's changes to
    `tests/scripts/test-cf-account-migration-scope.sh` (exemption, row and floor). Once both reads are clean, the follow-up PR puts all of
    that back as #14793 left it. A revert of #14722 needs the same lines and exemption in the same push. If state does not hold an
    item, remove it by hand, each on its own owner go: the secret
    `DOPPLER_TOKEN_INNGEST_ARM` at GitHub, and the token `inngest-cutover-arm` at Doppler, by its slug.
    ```

11. `knowledge-base/project/learnings/2026-12-26-the-reviewers-fix-named-a-script-that-does-something-else.md`, Session Errors item 5:

    ```text
    5. **A loop that waited for the load to drop ended about 21 minutes after its deadline.** It had a 420 s deadline and ended by itself after 1668 s.
       The likely cause, not proven, is that the host was suspended: its journal shows two suspends that day. Recovery: none needed. **Prevention:** a
       loop checks its deadline only while it runs. After a wait, compare the elapsed time with the deadline; if it is far over, read every value again
       before using it.
    ```

    The journal lines are 11:12 to 12:10 and 12:34 to 13:00 CET on 2026-12-26. The loop's own start time was not found, so the cause stays "likely".

## Files to Delete

12. `scripts/followthroughs/arm-token-revisit-12229.sh`
13. `scripts/followthroughs/arm-token-revisit-12229.test.sh`

## Files to Create

None.

## References Checked, Left Alone

- **`apps/web-platform/infra/inngest-arm-write-token.tf`** (by ruling, no `.tf` file). The closing remark "the arm-token probe keeps watching only the arm
  token" goes stale. It is noted on #12158 for the next PR that edits the file. The dated history in its header stays true.
- **Amended after review (R4, R5):** ADR-282 gets one dated line on condition (7), and `inngest-luks-cutover-6894.md` one marker; the list below is the planning state.
- **Conditional or dated text that stays true:** ADR-100, ADR-241, ADR-282, `model.c4` and its JSON, `encryption-posture-ledger.json`, the Article 30 register and
  its audit, `inngest-luks-cutover-6894.md`, and the other places in the two runbooks. They say "removed from config by #14722" and point to
  the record or to "Removal of the arm token".
- **Older than this PR, noted on #12738 after the merge:** the ACTION REQUIRED message of the #12738 probe says to remove the write token's resource and its
  `-target` line together. `inngest-arm-write-token.tf` says to keep the line until the destroy is proven, and census row G4c agrees. The probe can first fire on 2027-01-08.
- **Fixtures that need the old names:** `cutover-inngest-workflow.test.sh`, `inngest-host-replace-preflight.test.sh`, `test-inngest-host-replace-gate.sh`.

## Guard Contract

The PR narrows an existing check; it adds no guard.

### Guard 1 — A12-arm-token

**Property (amended by R1 and R2 of `decision-challenges.md`, 2026-12-27).** No parsed workflow string and no other file under `.github` spells the secret
`DOPPLER_TOKEN_INNGEST_ARM` or the address `INNGEST_ARM_WRITE`, in any letter case.

**Assembly.** Two walks in the suite's analyzer that both feed `arm_bad`: every parsed string of every workflow (`strings(doc)`), and the raw text
of every other file under `.github` (`os.walk`). A file that does not parse is red through `A12-token`.

**Threat model.** Accidental drift: an old line or a reverted step comes back. Accepted residuals, by ruling: a YAML comment in a workflow, a
name escaped in a composite action or built from parts, a file behind a symlinked folder, and the same token under another resource name or in another root,
which at most the advisory infra suite refuses.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The secret's old `-target` line returns to the apply workflow, after a compliant neighbour (new row) | RED |
| 1b | The token's old `-target` line returns, at the same place (new row, R1) | RED |
| 2 | A workflow reads the secret through `secrets.` (existing row) | RED |
| 3 | A workflow reads it by an escaped name (existing row) | RED |
| 4 | An action's script and the loader's own folder name it (existing row) | RED |
| 5 | The analyzer never prints the check's line (the `never ran` loop over the check ids) | RED |
| 6 | Harness: the exemption is put back in the suite; the CTO's trial failed on the new row only | RED |

Must pass: the real tree, which still holds the similar names `inngest_cutover_write` and `inngest_flip_read`.

## Observability

No new signal. The existing ones cover this change.

```yaml
liveness_signal:
  what: the push apply of apply-web-platform-infra.yml that this merge starts
  cadence: per merge that touches the apply's push paths
  alert_target: ops email from the notify-apply-failure job
  configured_in: .github/workflows/apply-web-platform-infra.yml
error_reporting:
  destination: GitHub Actions run log and the ops email
  fail_loud: the terraform plan step exits non-zero with an ::error:: line
failure_modes:
  - mode: the plan command breaks after the lines are removed
    detection: the push apply is red before it applies anything
    alert_route: ops email from notify-apply-failure
  - mode: an old run creates the token again
    detection: the two reads in "Removal of the arm token"; no alert names it (accepted, as for the flip-read secret)
    alert_route: the standing drift issue may list it
logs:
  where: GitHub Actions run logs
  retention: the repository's Actions log retention
discoverability_test:
  command: git grep -hcF target=doppler_service_token.inngest_cutover_write -- .github/workflows/apply-web-platform-infra.yml
  expected_output: "1"
```

## Open Code-Review Overlap

None that matters: #7942 names `scripts/test-all.sh` for two unregistered batteries, a different concern. It stays open.

## Implementation Phases

1. **Red first.** In `test-cf-account-migration-scope.sh` drop the exemption and add the row. The live check goes red, naming `apply-web-platform-infra.yml`.
2. **Delete.** Files 1, 2, 4 to 6, 12 and 13. The check goes green. Set the floor from the measured count.
3. **Text.** Files 7 to 11.
4. **Check.** Export `PU_TIERB=0`. Run the suites in the table by name, at most three heavy ones at once. CI's required `test` check on the pushed head decides the rest.
5. **Ship** under the merge conditions below. The PR body uses `Ref #12158` and `Ref #10390`, names the `.tf` remark, the overlap with #14706 and the recreated-token residual.
   Before enqueueing, no run may be queued, waiting or in progress in the concurrency group `terraform-apply-web-platform-host`. Find its workflows with
   `git grep -l 'group: terraform-apply-web-platform-host' origin/main -- .github/workflows` (seven on 2026-12-27; `web1-mgmt-failover.yml` is the newest). The group keeps one pending run, and ours would evict it. If it is busy, wait.
6. **After the merge.** Watch the push apply and the `mint-inngest-bootstrap-tag.yml` run that file 8 starts. Then post the record on #12158 (this PR, the apply run, the `.tf`
   remark for the next PR on that file), note on #12738 that its probe's message contradicts the `.tf` text (below), and remove the directive line from the body of #12229, the last site of the probe's `RETIREMENT` list.

**Holds.** No relay stage, host replace, `op=resume`, `op=rollback` or workflow dispatch. Never re-run an apply run from before `bd84c4534e`. Do not add
the infra-credentials loader to any apply workflow's `on.push.paths`. No other worktree, no `cleanup-merged`, no `git stash`.

**Skipped sections.** Infrastructure, encryption posture, ADR/C4, downtime, task design and wireframes: the PR adds no resource, store, connection, scheduled task or
screen and changes no decision. `model.c4` already describes the token as removed.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "remove the two lines `-target=doppler_service_token.inngest_arm_write \` (~514) and `-target=github_actions_secret.doppler_token_inngest_arm \` (~571)" | File 1 | mapped |
| 2 | "remove the two `"#12158 revoke PR"` entries from INTENDED_DESTROYS" | File 2 | mapped |
| 3 | "remove the ARM_TARGET exemption of the A12-arm-token check" | File 3 | mapped |
| 4 | "add one mutant row proving the old -target line is now RED, and raise MIN_ASSERTIONS (87) by the measured count" | File 3 | mapped |
| 5 | "Delete the arm-token revisit probe at every site its RETIREMENT header names" | Files 4 to 6, 12, 13; phase 6 for the tracker body | mapped |
| 6 | "check whether removing a suite changes any suite-count or shard baseline" | Research Insights table | mapped |
| 7 | "Also fix live comments that point at the deleted probe or describe the arrangement in the present tense" | Files 4, 7, 9, 10 | mapped |
| 8 | "default is leave the .tf alone and record it" | References Checked; phase 6 | mapped |
| 9 | "correct it. The loop HAD a 420 s deadline and ended by itself after 1668 s, probably a host freeze." | File 11 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files 1 to 7 and 9 to 13 | asks 1 to 7 and 9 | asked |
| File 8 | "inngest-host-replace-preflight.test.sh ~436, NEW, comment only" (CTO ruling Q4) | asked |
| Merge conditions and the watch after the merge | "After merge the push apply must read 0/0/0 in both stages" (CTO ruling Q1) | asked |
| Record on #12158 and the #12229 body edit | asks 5 and 8 | asked |

### Split Assessment

- Subsystems touched: 5 — `.github`, `tests`, `scripts`, `apps`, `knowledge-base`
- Planned files: 13 | Estimated changed lines: 420 (331 of them the deleted probe and its suite)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The CTO defined it as one step, and the parts are true only together: the exemption cannot go before the line, and the probe reads both lines.

## Test Plan

no-test-scenarios: the change removes targets, census entries and a probe, and has no user interface or API. The suites in the table are the checks.

## Acceptance Criteria

### Pre-merge

- [x] `git diff --numstat "$(git merge-base origin/main HEAD)" HEAD` shows `0 2` for the workflow, `0 2` for the census and `0 1` for each TSV, and lists only the 13 files above, ADR-282 and the LUKS runbook (R4, R5) plus this branch's plan, spec and learning files.
- [x] `git diff --name-only "$(git merge-base origin/main HEAD)" HEAD -- '*.tf'` prints nothing.
- [x] `git grep -niE 'inngest_arm_write|doppler_token_inngest_arm' -- .github` prints nothing.
- [x] `git grep -n 'arm-token-revisit' -- . ':!knowledge-base/project'` and `git grep -n ARM_TARGET -- tests` print nothing.
- [ ] In CI at the final head: the scope suite ends with `89 passed, 0 failed (89 cases)` (88 before the review round), and its output has "the apply workflow targets the arm token's secret again: A12-arm-token RED" and the same for "the arm token again".
- [ ] In CI at the final head: the other suites in the table pass with unchanged floors.
- [ ] At the final head, after file 8 is committed and `git fetch --tags origin` has run, `bash .github/scripts/mint-inngest-bootstrap-tag.sh --dry-run` prints `result=noop` (it judges the commit, not the working tree, and exits 0 on `would-mint` too).

**Merge conditions (CTO ruling Q1, 2026-12-27).** With all five true this is an ordinary merge. If any one fails, the merge needs the owner's go.

- [ ] 1. The diff holds only the two `-target` lines, the two census entries, the A12 edit (both names) and its two rows, the `mut_row` control, the probe's deletion with its registrations, the ruled comments, docs and learnings, the dated line in ADR-282 and the marker in the LUKS runbook. No `.tf` file and no other workflow line.
- [ ] 2. The newest push apply on `main` covers every infrastructure commit, and each stage reads "No changes" or applied its whole plan with every change belonging to the merged PR. Run 52082997142 qualifies on 2026-12-27. Read it again just before merging.
- [ ] 3. No other infrastructure PR is ahead in the merge queue. If one lands, check condition 2 again.
- [ ] 4. No commit message and no PR body has `[ack-destroy]` or `[skip-web-platform-apply]` alone on a line. This prints `clean`, and the same filter over the PR body does too:

  ```bash
  git fetch origin main && msgs="$(git log --format=%B origin/main..HEAD)" && [ -n "$msgs" ] \
    && ! tr -d '\r' <<<"$msgs" | grep -xF -e '[ack-destroy]' -e '[skip-web-platform-apply]' && echo clean
  ```

- [ ] 5. Required checks, review and the arm check pass, and the merge is pinned with `--match-head-commit`.

### Post-merge

- [ ] The merge's own push apply reads 0 added, 0 changed, 0 destroyed in both stages. If not, stop and report; never re-run an older apply. If a newer push displaced it, read the first later successful push run that contains the merge commit.
- [ ] The `mint-inngest-bootstrap-tag.yml` run of the merge says `noop`.
- [ ] The record is on #12158, which stays open, and the body of #12229 has no `soleur:followthrough` directive.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO ruled the merge class, the census set, the mutant and the comment list on 2026-12-27 (`decision-challenges.md` of this branch).

Product, Legal, Finance, Marketing, Sales, Support and Operations: no implication. The Article 30 sentence of #14722 is conditional on the logged destroy and needs no edit.
