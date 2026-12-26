---
title: "chore(infra): remove the unused Inngest arm token (revoke PR, step 2 of 3)"
date: 2026-12-26
slug: chore-inngest-arm-token-revoke
branch: feat-one-shot-12158-arm-token-revoke
issue: 12158
closes: none
type: chore
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

<!-- iac-routing-ack: plan-phase-2-8-reviewed -->

# Remove the unused Inngest arm token (revoke PR, step 2 of 3)

**Does merging this alone change production? Yes.** The merge starts `apply-web-platform-infra.yml`, and that apply deletes
one Doppler token and one GitHub repo secret. The merge is the revoke, so it waits for the operator's typed go (`## Operator Holds`).

## Overview

An old Doppler token, "the arm token", can still read and write the whole `soleur-inngest/prd` config, which holds the disk
passphrase of the Inngest Redis volume. It is published as the repo secret `DOPPLER_TOKEN_INNGEST_ARM`, so a workflow on any
pushed branch can use it. Nothing has read it since PR #14686. This PR deletes both Terraform blocks, so that the merge apply
destroys the token and the secret, and corrects the tests and text that treat them as live.

Ref #12158, Ref #10390. Neither is closed by this PR.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-26. **Agents:** CTO (rulings), CLO (legal text), CPO (sign-off), architecture-strategist, test-design-reviewer. The panel was kept small on purpose, because the design is already ruled. The test edits were built and run on a scratch copy.

What the reviews changed:
1. The token block could have come back alone without any test noticing. The preflight check now matches the declaration, with its own row.
2. The ack also releases standing deletes, so Phase 4 must show that each of them is out of the merge apply's reach.
3. Leaving draft needs its own typed go: the merge hook holds it, and a draft's `test` check is red by design.
4. A new head goes back to step 1, not step 3, because the ack commit cites a plan of the tree below it.
5. A fix PR after a half-finished apply must change a file on the apply's push paths, and the heartbeat line is read first.
6. The kept header must not tell anyone to revoke the remaining write token.

## Research Reconciliation — Spec vs. Codebase

| Claim in the brief | What the tree or a test run shows (`08b3fb807b`) | Plan response |
|---|---|---|
| The named suites need edits: census and replace preflight | A third suite goes red: `scripts/followthroughs/arm-token-revisit-12229.test.sh` pins `resource declaration: 1` on the real tree | File 10. The probe itself is not touched |
| Measure the census floors again | They do not move: row 2j leaves (one mutant, two assertions) and the new G4f row arrives (the same). Measured: 973 assertions, 383 mutants, 0 failed | Keep the three numbers, add a changelog line |
| Preflight floors | Two more rows: 125 assertions, 115 mutants, 19 control rows. Measured, 0 failed | Raise two floors by two. They are minimums, so forgetting this would not fail the suite |
| Correct `apply-web-platform-infra-job-rationale.md` | It never mentions the arm token | No edit. Its queue rule is followed |
| Text to correct is in ADRs, C4 and runbooks | Two records outside that list also name the token as a live writer: `scripts/encryption-posture-ledger.json` and `knowledge-base/legal/article-30-register.md` | Files 21 and 22, conditional wording (CLO ruling) |
| The guard "reads the ack" | It reads every commit message of the push, needs the marker alone on a line, and counts deletes without comparing addresses. The repo squashes with `COMMIT_MESSAGES`, so the marker goes in the body of a branch commit. As a subject it becomes `* [ack-destroy]` and does not match (regex run on both forms) | Phase 4, step 3 |
| The apply "must read exactly 2 to destroy" | The guard does not enforce this: one ack releases every pending delete | Phase 4 checks before the merge, Phase 5 after it |

## Research Insights

**Premise validation (2026-12-26).** #12158, #12229, #14331, #10390 are open. The consumer PR #14686 is on `main`
(`0ee9ca54a1`), and its push apply (run 51892443151) read "No changes" in both stages. The replacement write token works:
`op=resume` run 48123101797 used it (comment 7967544516), so the design's precondition for a revoke is met. The CTO agent listed names
only on 2026-12-26: `soleur-inngest/prd` has one token `inngest-cutover-arm`, so no orphaned twin exists, and the repo secret is present.
The collision check found no other open PR for this step.

**Property list.**
- P1. After the merge apply, neither the token nor the repo secret exists.
- P2. That apply destroys those two resources and nothing else.
- P3. The tests go red if the token, its secret or a reader comes back, and if a protected address is listed as an intended destroy.
- P4. Every record is true before the apply and after it.
- P5. A failed, displaced or partial apply has a written way out.

**Cut list.**
- Removing the `-target` lines, the census entries, the A12-arm-token exemption or the #12229 probe: cleanup PR (ruling 8035344645).
- A `removed { destroy = false }` block: leaves a live token that Terraform no longer tracks (rejected in the same ruling).
- A new check that compares the acked deletes with a list of addresses: the queue rule and the two reads in Phases 4 and 5 cover P2.
- Editing the probe's message: it runs next on 2027-01-08 and leaves with the cleanup PR.

**Institutional learnings applied.**
- `knowledge-base/project/learnings/2026-12-24-the-queue-gate-had-no-rule-for-a-pr-that-joins-behind-and-four-red-suites-were-my-host.md`:
  follow the queue rule for an entry that joins behind, and re-check a red suite on an idle host before blaming the change.
- `knowledge-base/project/learnings/2026-12-25-draft-ci-hid-three-ratchets-again-because-i-kept-stopping-the-one-run-that-shows-them.md`:
  let one full CI run finish on the PR before asking for the go.

**Suites run on a scratch copy with the blocks deleted.**

| Suite | Result |
|---|---|
| `test-infra-privileged-tier-census.sh` | green after the file 8 edits: 973 assertions, 383 mutants |
| `inngest-host-replace-preflight.test.sh` | red (`openers-vacuous`) before the file 9 edits, green after: 125, 115 |
| `arm-token-revisit-12229.test.sh` | red before the file 10 edit, green after: 39 assertions |
| `luks-monitor-install`, `logs-alert-query-period-ceiling`, `inngest-luks-sole-copy`, `inngest-host`, `workspaces-luks-fresh-boot`, `fresh-boot-parity`, `cutover-inngest-workflow`, `inngest-flip-token`, `inngest-write-token-revisit-12738`, `test-relay-inngest-write-token-12158`, `test-cf-account-migration-scope`, `test-git-data-root-token-census`, `test-inngest-host-replace-gate` | green, no edit needed |
| `betterstack-alert-structure.test.sh` | the full run was cut off at 300 s on a loaded host. `--presence-only` is green (24 of 24). It only checks that the `INTENDED_DESTROYS` dict exists |
| `terraform-target-parity.test.ts` and the encryption-posture suite | not conclusive: the copy lacked files they read. The posture suite gave the same 466 passes and 2 failures with and without the ledger edit. CI decides |

## Files to Edit

"Keep" means do not touch in this PR.

**Terraform (`apps/web-platform/infra/`)**

1. `inngest-arm-write-token.tf`: delete the blocks `doppler_service_token.inngest_arm_write` and
   `github_actions_secret.doppler_token_inngest_arm`. Keep the environment, its deployment policy,
   `doppler_service_token.inngest_cutover_write` and its output. The file is never deleted whole. Comments:
   - Rewrite the header for what the file still holds, with a short dated history: the arm token was minted for the cutover, lost its last
     reader in #14686, and was removed from config by #14722, whose merge apply destroys it (proof: the record on #12158).
   - Keep the header parts that also apply to `inngest_cutover_write`: blast radius, by-reference edge, state storage, human ack.
     Drop "It MUST be revoked post-cutover", which would now point at the only token behind `op=rollback` and `op=resume`. Replace "This token is a repo-level github_actions_secret" with its real delivery: the relay writes it as an `inngest-cutover` environment secret.
     "Three read/write service tokens exist" becomes: this file and `inngest-host.tf` declare two, `inngest_cutover_write` and `inngest_flip`.
   - Move the 403 precedent above `inngest_cutover_write`, under the fixed phrase `THE 403 PRECEDENT`: the Terraform GitHub App cannot write
     environment secrets ("Resource not accessible by integration" on `environments/inngest-cutover/secrets/public-key`), but it can write repo secrets.
   - Delete the `CONSUMERS` list. Keep the note that `inngest_flip` is a different token.
   - Fix the sentences that point at the old text: "the 403 recorded above stands", "see the resource comment below", "Same blast radius as
     the arm token above", "The arm token above stays minted", "same dep edge as the arm token", "like the arm token's .key".
2. `token-drift-read-tokens.tf`: in the sibling list, drop `inngest_arm_write` and the word "eight". Under `PUBLICATION`, point the 403 note to
   `inngest-arm-write-token.tf`, "THE 403 PRECEDENT".
3. `web-arm-write-token.tf`: the same pointer. "mirrors inngest-arm-write-token.tf" becomes "the pattern first used for the Inngest arm token".
4. `workspaces-luks-fresh-boot.tf`: the same pointer in the write-token comment. The shape reference names `doppler_token_web_arm` only.
5. `workspaces-luks.tf`: "Mirrors github_actions_secret.doppler_token_inngest_arm" becomes `doppler_token_web_arm` (`web-arm-write-token.tf`).
6. `inngest-flip-read-token.tf`: "four sibling tokens on the same config" becomes "the three sibling tokens this root declares on the same config". "as inngest_arm_write" becomes "as `inngest_cutover_write`".
   Keep the history of the arm token in the first paragraph.
7. `inngest-host.tf`: "Same exposure class as doppler_service_token.inngest_arm_write" becomes `inngest_cutover_write`.

**Tests**

8. `tests/scripts/test-infra-privileged-tier-census.sh`:
   - Add both addresses to `INTENDED_DESTROYS["apps/web-platform/infra"]` with the reason `#12158 revoke PR`.
   - Drop `DOPPLER_TOKEN_INNGEST_ARM` from `REPO_SCOPED_PRIV`. Fix the two comments that list the names (the G1c note and the one above the
     regex). Say there why `DOPPLER_TOKEN_INNGEST_FLIP_READ` stays, and that `A12-arm-token` guards the arm name.
   - Delete row 2j (`g1-2j-empty-arm-inngest-arm-token`), which cannot go red any more.
   - Add row `g4-15-protected-in-intended-destroys`, placed before rows 13 and 14: copy the checker, insert `"doppler_project.inngest": "x",` as
     the first entry of `INTENDED_DESTROYS`, expect `G4f:` red. The sed is anchored on the dict's opening line, not on an entry, so it survives the cleanup PR:

     ```text
     /^INTENDED_DESTROYS = \{$/{n;s/$/\n        "doppler_project.inngest": "x",/}
     ```
   - Changelog lines at `MUTANT_FLOOR` and `FLOOR`: -1 and +1 mutant, -2 and +2 assertions, measured 383 and 973.
   - Draft PR #14682 also edits this dict. Whichever merges second resolves the conflict by keeping both sets of entries and measuring the floors again. Do not touch that PR.
9. `apps/web-platform/infra/inngest-host-replace-preflight.test.sh`:
   - `need`: replace the arm token with `doppler_service_token.inngest_cutover_write`.
   - Delete `ARM` and the exemption that let the arm secret publish its key.
   - `arm-key-elsewhere`: drop the file-name exclusion, so every file is judged, and match the bare name (CTO ruling T4b), not only the dotted reference. Otherwise the token block could come back alone, in HCL or in a `.tf.json` file, and the suite would stay green, while the kept
     `-target` line would mint it. This closes the residual written above `tf_refs`; delete that note. Tested check:

     ```python
     arm = re.compile(r"(?<![\w-])inngest_arm_write(?![\w-])")
     if any(arm.search(t) for t in wide.values()): v("arm-key-elsewhere")
     ```
   - Row `G3 m7`: use `inngest_cutover_write.key`. Row `G3 m38`: append both deleted blocks to the copied tree's own `inngest-arm-write-token.tf` (restore it afterwards, as the row does today) and expect exactly
     `opener-published` and `arm-key-elsewhere`. A new file would not prove that the exclusion is gone. New row `G3 m61`: the token block alone in a new file, exactly `arm-key-elsewhere`. New row `G3 m62`: the same block in a `.tf.json` file, exactly `arm-key-elsewhere`.
   - Floors: `MIN_ASSERTIONS` 125, `MIN_MUTANTS` 115.
   - Comments: the header clause "the arm secret may name only the arm token", "its revoke is a later PR", and "an inngest-arm-write-token.tf in another folder" in the header's "Not seen" list. The labels of m10 and m14 say "outside its own file": make that "in any file".
   - Keep `OLD_SECRET`, `arm-secret-readers` and rows m9, m10, m14 and m19.
10. `scripts/followthroughs/arm-token-revisit-12229.test.sh`, `case_real_tree`: expect `resource declaration: 0`. Fix its comment and its two labels,
    which say that the token is still in config and that all three members match.
11. `apps/web-platform/infra/cutover-inngest-workflow.test.sh`: one comment, "its revoke is a later PR".
12. `plugins/soleur/test/terraform-target-parity.test.ts`: two comments that cite `inngest_arm_write` as the precedent for a published token. Name `web_arm_write` instead, after
    checking that it is in neither exclusion set.

**Records**

13. `knowledge-base/engineering/operations/runbooks/inngest-server.md`:
    - The two passages that say the token stays minted, and "What blocks the arm-token revoke": say what #14722 does, using the wording rule below.
    - Step 3b: keep the dated notes. Delete the recipe: the "Rotate + revoke it" instruction, the code block, the notes on its flags, the sentence that calls the secret a "standing read+write handle", "Do not run. The revoke is the next PR", and the sentence on the "next per-merge apply". Add one dated line by the wording rule.
      Without the block, `-replace` has no target, and the command as written plans the whole root.
14. `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`: the "still a repo secret" clause. Next to the flip-read warning, add the same
    for this token: never re-run an apply from before this merge and never run `break-glass-apply.sh` from an older checkout, because both would create the token and
    the secret again and a create needs no ack.
15. `knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md`: "is not revoked by this retirement", the writers list under "Per-loss-mode owner and
    procedure" (dated marker), and the "Credentials." line, which must stop offering the arm token (ARCH-7): only the owner's own login remains.
16. `ADR-100-…`, 17. `ADR-241-…`, 18. `ADR-282-…` (in `knowledge-base/engineering/architecture/decisions/`): one dated entry each, at the end. Nothing above is edited. See `## Architecture Decision (ADR/C4)`.
19. `knowledge-base/engineering/architecture/diagrams/model.c4`: the comment, text and `technology` string of the edge "CI credentials into the ISOLATED soleur-inngest/prd project".
20. `knowledge-base/engineering/architecture/diagrams/model.likec4.json`: regenerate with `bash plugins/soleur/scripts/render-c4-model.sh`. Never edit by hand.
21. `scripts/encryption-posture-ledger.json`, row `hcloud_volume.inngest_redis_luks`, field `at_rest.does_not_defend`: insert the CLO's sentence after "the boot token still reads the passphrase."
22. `knowledge-base/legal/article-30-register.md`, PA-13 (g)(13): insert the CLO's sentence after "not an acceptance of this leg.]" (occurs once).

**Exact text for files 21 and 22 (Ruled by CLO agent, 2026-12-26).**

File 21:

```text
 SUPERSEDED 2026-12-26 (#12158), as to the arm token as a writer of the Doppler copy: takes effect only once #12158 logs that the apply following the merge of PR #14722 destroyed doppler_service_token.inngest_arm_write; until then the list above stands. The passphrase is not rotated, and the revoke does not undo any earlier read of it.
```

File 22:

```text
 **[Superseded 2026-12-26 (#12158), as to the arm token being able to write the Doppler copy, in the original sentence and in (ii) above. Takes effect only once #12158 logs that the apply following the merge of PR #14722 destroyed doppler_service_token.inngest_arm_write; until then the list above stands. From that apply the arm token is revoked and can no longer read or write soleur-inngest/prd. The other writers named in (ii) are unchanged. The passphrase is not rotated by this change, and the revoke does not undo any earlier read of it. The residuals in this item stand.]**
```

**Wording rule for every other record.** Say what the PR does and where the proof is: "removed from config by #14722; its merge apply destroys both; the proof is the record on
#12158; until that apply has logged 2 destroyed, the token is live". Never write "is revoked" without that condition.

**Keep:** both `-target` lines, `tests/scripts/test-cf-account-migration-scope.sh`, the probe script, the fixture address in `test-inngest-host-replace-gate.sh`,
`knowledge-base/legal/compliance-posture.md` (it already sends the reader to the register), the dated audit and post-mortem, ADR-307 (its argument still holds), and the readers of `INTENDED_DESTROYS`.

## Files to Create

None. The spec folder's `tasks.md` and `decision-challenges.md` are planning files.

## Implementation Phases

Run with `export PU_TIERB=0` for every local suite: Tier B of `cloud-init-inngest-provision-unit.test.sh` ends the desktop session.

**Phase 1. Red first.** Edit files 8 to 10 before the `.tf` file. With the blocks still present: the preflight suite is red (`opener-published`, `arm-key-elsewhere`), the probe suite is red
(declaration count 1), and the census is green, with `g4-15` red on its mutant. The preflight suite skips its mutants while the control is red and also reports its floor, so m7, m38, m61 and m62 first run in Phase 2. Record the output.

**Phase 2. Delete.** Edit file 1, then files 2 to 7, 11 and 12. Run `terraform fmt -check`, the three suites, and the green suites from the table that read an edited file.

**Phase 3. Records.** Files 13 to 22, then the C4 render, `plugins/soleur/test/c4-count-parity.test.sh`, and the posture lint.

**Phase 4. Before the merge, in this order.**

1. Archive the plan and spec, merge `main` and push. Let the draft's CI and the Terraform plan job finish (`test` stays red, because a draft skips five heavy job families), and run `scripts/test-all.sh --affected` to its end on this head.
2. Read that plan. This branch may add exactly the two deletes. The PR job covers the whole root, so it also lists `main`'s standing drift: compare with the newest drift report. Any other new delete stops the work.
   Both lists count only with their `Plan:` line; without it they were cut off, so stop. The PR plan does not refresh, so live drift is only in the drift report: find it by items 3 and 4 of "Re-running" in `apply-web-platform-infra-red-run.md`.
   Ten other targeted addresses can still have an object in state without a block, and the same ack would delete it, so look for each by name: `cloudflare_record.github_pages` (its `moved` block covers one key only), `doppler_secret.ghcr_minter_doppler_token`, `.ghcr_read_token`, `.ghcr_read_user`, `.zot_heartbeat_url_prd`,
   `doppler_service_token.ghcr_minter`, `doppler_project_member_service_account.token_drift`, `doppler_service_account.token_drift`, `doppler_service_account_token.token_drift`, `github_actions_secret.doppler_token_drift`.
   The ack also releases standing deletes, so for every standing delete, replacement, reboot-forcing update or nested-block removal (a rule, ingress, include or list item that goes away in an in-place update), show that the merge apply cannot reach it: it is outside the `-target` sets of both stages and nothing targeted depends on it. Otherwise stop.
3. Add an empty commit. Its subject is ordinary. Its body cites the SHA and run of steps 1 and 2, lists the two addresses, and has `[ack-destroy]` alone on a line. Push it. Then ask for a **first typed go** on
   `gh pr ready 14722`: a hold is recorded for this branch, and the merge hook refuses a ready run without a go, too. It cannot be skipped, because the `test` check of a draft is red by design. This go merges nothing. Afterwards wait for the required checks on
   this head and record its SHA. Push nothing more.
4. **No other root has a pending destroy.** The Sentry, GitHub and rundevoo applies read the same marker from every commit of a push. For each of `apply-web-platform-infra.yml`, `apply-sentry-infra.yml`,
   `apply-github-infra.yml` and `apply-rundevoo-infra.yml`, the `apply` **job** of the newest push run on `main` must be at `success`. Read the job, not the run:

   ```bash
   for w in apply-web-platform-infra apply-sentry-infra apply-github-infra apply-rundevoo-infra; do
     id="$(gh run list --repo jikig-ai/soleur --workflow "$w.yml" --branch main --event push --limit 1 --json databaseId --jq '.[0].databaseId')"
     printf '%s %s ' "$w" "$id"; gh api "repos/jikig-ai/soleur/actions/runs/$id/jobs?per_page=100" --jq '[.jobs[]|select(.name=="apply")|.conclusion]|join(",")'
   done
   ```

   On 2026-12-26 all of them were at `success` (51892443151, 51879391901, 49328883870, 50687742271; the first one by comment 8084129446). An empty answer is not a pass.
5. **Queue read**, by the rule in `apply-web-platform-infra-job-rationale.md` ("Enqueue read for an `[ack-destroy]` PR" and "An entry that joins BEHIND an acked PR"). An entry ahead that qualifies: wait. The
   concurrency group `terraform-apply-web-platform-host` must be idle.
6. Give the operator the go text below. After this **second typed go**, repeat steps 4 and 5, read the newest drift report as in step 2, run the command, and read the queue again at once. If the rule says dequeue, dequeue; to queue again, repeat this
   step from the start. A new head voids both goes: go back to step 1, and make the ack commit the tip again. If only `main` moves, repeating the reads is enough.
   The hook accepts only the operator's latest message, made of `go` and exactly the command that is run. Any later message from the operator voids it.

   > Merging PR #14722 permanently deletes two things: the Doppler token `inngest-cutover-arm` and the GitHub repo secret `DOPPLER_TOKEN_INNGEST_ARM`. Nothing uses them any more, and users should notice nothing.
   >
   > **Why:** today anyone who can push a branch can use this token to read and change the Inngest config, including the disk passphrase.
   >
   > **Cannot be undone:** the old token cannot come back. Going back means creating a new one, on a separate go from you. PR #14686, which stopped using the token, can no longer be reverted on its own.
   >
   > **Not fixed by this:** anything already read with the token stays known, because no password is changed. A second way to read these secrets stays open until #14331.
   >
   > **Checked:** the plan for this PR adds exactly these two deletes, and I checked that no other pending delete is within its reach. The merge approves every delete pending at that moment, so I check again right before it. If that check were wrong, the website or our email could stop until it is put back. The merge also starts a normal app release.
   >
   > To go ahead, reply here with exactly the line below, without the quote marks around it. Do not run it yourself: I repeat the checks, then run it. If the PR changes, I will ask you again.
   >
   > `go gh pr merge 14722 --repo jikig-ai/soleur --squash --auto --match-head-commit <sha from step 3>`

**Phase 5. After the merge.**

1. Check that the push carried one commit and that the apply is in progress, not pending: `gh run list --repo jikig-ai/soleur --workflow apply-web-platform-infra.yml --branch main --event push --limit 3 --json databaseId,status,headSha`. For the commit count, note `main`'s SHA just before the merge and run `gh api repos/jikig-ai/soleur/compare/<that sha>...<headSha> --jq .total_commits`: it must print `1`. If it carried more, do not cancel a running apply: read the destroy list of every apply the push started and report any delete the go did not name.
   Merge or dispatch nothing into the group until it has ended.
2. In the step `Terraform plan (allow-list, non-SSH resources only)` the plan must read `0 to add, 0 to change, 2 to destroy`. The log group "Acked destroy" must name exactly the two addresses, and the apply
   must end `2 destroyed` (once the run has ended: `gh run view <id> --repo jikig-ai/soleur --log | grep -E 'Plan:|will be destroyed|Apply complete|No changes'`). If the count is not 2, take the list from the plan output above that group, because the group leaves out replacements and nested-block removals. The later SSH stage must read "No changes"; if it was skipped, follow "Re-running". **A wrong number may already be applied**: stop other infra merges and take the list to the operator.
3. Read both names at the providers. A failed read is not a pass:

   ```bash
   gh secret list --repo jikig-ai/soleur --json name --jq '[.[]|select(.name=="DOPPLER_TOKEN_INNGEST_ARM")]|length'          # 0
   doppler configs tokens -p soleur-inngest -c prd --json | jq -r '.[].name' | sort   # no inngest-cutover-arm; inngest-cutover-write is listed
   ```
4. Check that `mint-inngest-bootstrap-tag.yml` decided `noop` (its path filter `inngest*` matches this PR): step `Decide`, `result=`. On `would-mint`, report it and dispatch nothing.
5. Record run, counts and both reads on #12158, with the cleanup PR as the next step. This record is what the conditional texts wait for. Then tell the operator in one plain message: both items are gone (or which one survived), nothing else was
   deleted, and the cleanup PR is next. Also note on #14331 that the values this token could read (see User-Brand Impact) are not rotated, so that the question is asked when that issue lands. If a wrong delete was applied, that message first says what users can no longer do.
6. Close #12229 as completed, before 2027-01-08: first remove its `follow-through` label, then close it with a link to the record. The sweeper looks at closed trackers for 14 days, and the probe exits 5 until the
   cleanup PR, so with the label it would post "still in config".

## Rollback

- **Before the merge:** close the PR. Nothing has changed.
- **After the apply:** the old key cannot come back. Reverting this whole PR creates a **new** token and secret under the same names. A create needs no ack, but it publishes a branch-readable
  read/write token again, so it needs its own operator go. Also reopen #12229 with its `follow-through` label. After the cleanup PR, the revert must also restore both `-target` lines and the `A12-arm-token` exemption. Reverting only the blocks leaves the preflight suite red.
- **The consumer PR #14686 cannot be reverted on its own:** its secret is gone. The old step would export an empty value, and `A12-arm-token` would be red.
- `op=rollback` and `op=resume` use another token, so no recovery step should need this rollback.
- **Something else was deleted too:** there is no general way back, so take the list to the CTO agent first. A plain DNS record or rule (the website's apex record included) comes back in one of two ways, on its own operator go; a create needs no ack.
  - Its block is still in config: the next apply creates it again. Get one through "Re-running" in `apply-web-platform-infra-red-run.md`.
  - Its block is gone: a PR that only puts the block back as it was.
  - The website's apex record, in both cases: do not use `generate-apex-rollback-pr.sh`, which moves the site back to GitHub Pages, and do not revert the Pages cutover commit, which plans two addresses at once and hits Cloudflare error 81053.
  - Servers and tunnels: the apply refuses to create them.
  - Tokens, keys and stores: a new one does not have the old value or content.

**If the apply is displaced, fails or stops half way.** Never press Re-run and never dispatch. The only way to a new apply is "Re-running" in `apply-web-platform-infra-red-run.md`. First its heartbeat line, because a failed
apply can leave a monitor armed. Then read what survived, with the two reads of Phase 5, step 3. A fix PR must change a file on this workflow's push paths, or it starts no apply, and its go also names the drift run id. A `manual-rerun` always halts while either item survives.

| Survived | Meaning | Fix PR |
|---|---|---|
| Both | Nothing was destroyed. Later infra applies stop at the destroy guard | Carries `[ack-destroy]` again, on a new go that names every pending destroy |
| Token only | The likely half state: Terraform deletes the secret first, because it depends on the token | The same |
| Secret only | Not expected. The secret holds a dead key | The same |
| None | The revoke is done. The run may not be: follow "Re-running" for the rest | No ack |

If a fix PR finishes the job, no single apply logs 2 destroyed, so that PR also changes the texts that wait for "2 destroyed" to name its own apply.

## Observability

```yaml
liveness_signal:
  what: "The merge apply's plan line and its 'Acked destroy' list; before that, both -target lines in the apply workflow"
  cadence: "once, on the merge push"
  alert_target: "the agent that lands the PR, then the record on #12158"
  configured_in: ".github/workflows/apply-web-platform-infra.yml, job apply"

error_reporting:
  destination: "failed GitHub Actions run with an ::error:: annotation, plus a failure email; an evicted run sends none and appears later as an apply-delivery-gap issue"
  fail_loud: "the destroy guard exits 1 when a delete is planned and no commit of the push carries the ack"

failure_modes:
  - mode: "The ack is missing or misplaced"
    detection: "the destroy guard stops the apply before anything is deleted"
    alert_route: "failed run and failure email"
  - mode: "The apply destroys more than the two resources"
    detection: "Phase 5 step 2 compares the 'Acked destroy' list with the two addresses"
    alert_route: "report to the operator; stop infra merges"
  - mode: "The apply is displaced or half done"
    detection: "both names read at GitHub and Doppler"
    alert_route: "the Rollback table"
  - mode: "An old run creates the token again"
    detection: "the drift report may list it; the two reads show it"
    alert_route: "the warning in infra-credential-tiers-8209.md"

logs:
  where: "GitHub Actions run log of the merge apply"
  retention: "the repository's Actions log retention; the result is copied to #12158"

discoverability_test:
  command: grep -c -e '^ *-target=doppler_service_token\.inngest_arm_write ' -e '^ *-target=github_actions_secret\.doppler_token_inngest_arm ' .github/workflows/apply-web-platform-infra.yml
  expected_output: "2"
```

## Encryption Posture

No new store, connection or cryptography. One credential that can read the passphrase of an encrypted volume goes away. The passphrase is not rotated.

```yaml
at_rest:
  - store: "hcloud_volume.inngest_redis_luks (existing, unchanged)"
    mechanism: "LUKS2 on the volume, passphrase INNGEST_REDIS_LUKS_KEY in soleur-inngest/prd"
    evidence: "scripts/encryption-posture-ledger.json, row hcloud_volume.inngest_redis_luks"
    defends_against: "reading a detached or discarded disk"
    does_not_defend: "holders of the remaining tokens on soleur-inngest/prd, of Terraform state (#14331), or anyone who read the passphrase earlier with the arm token"
    disclosed_as: "Article 30 register, PA-13 (g)(13)"
    live_verification: "unchanged by this PR; the volume's protection is read by the post-merge check"
in_transit: []
```

## Infrastructure (IaC)

- **Change:** two resource blocks removed from an existing root. No new root, variable, provider or vendor cost.
- **Apply path:** the merge push of `apply-web-platform-infra.yml`, through the two kept `-target` lines. A bare `-target` on an address without configuration plans its delete. Precedent: `bf5d0914a7`, "1 destroyed".
- **Other workflows on the merge:** `mint-inngest-bootstrap-tag.yml` (must decide `noop`), `web-platform-release.yml` (a normal release), `infra-validation.yml` and the plugin and docs jobs. The PR touches no push path of
  `apply-deploy-pipeline-fix.yml`, `apply-sentry-infra.yml`, `apply-github-infra.yml` or `apply-rundevoo-infra.yml`.
- **Forbidden by hand:** `doppler configs tokens revoke` and `gh secret delete`. Until the blocks are gone, the next apply would create both again.

## Architecture Decision (ADR/C4)

No new decision and no status change. Three dated entries, each using the wording rule:

- **ADR-100:** Decision 6b's token is removed. The no-SSH write path stays, now through `inngest_cutover_write` behind the `inngest-cutover` environment.
- **ADR-241:** what this PR removes, the ack and the queue rule used, and: **the cleanup PR, not this one, silences the #12229 probe** (R10), because the probe exits 5 while either `-target` line is present.
- **ADR-282:** one writer and one reader of the passphrase fewer. Remaining writers of the Doppler copy: `inngest-cutover-write`, `DOPPLER_TOKEN_TF`, any `DOPPLER_TOKEN_INFRA_PRIVILEGED` holder until #13790, and `inngest-flip`.
  Four service tokens on the config still have their key in Tier-A-readable state (#14331). The D2 deviation (a repo secret instead of an environment secret) ends with the arm token. The passphrase is not rotated.

**C4.** `model.c4`, `views.c4` and `spec.c4` hold no separate element for the token; the one place is the edge named in file 19. No element or view changes, so counts stay the same.

## Guard Contract

### Guard 1 — the arm token cannot return to Terraform unnoticed

**Property.** No `.tf` file of the repo declares or names `doppler_service_token.inngest_arm_write`, and no `github_actions_*` resource publishes a value that opens `soleur-inngest/prd`.

**Assembly.** `tf_refs` in the preflight suite walks every `.tf` and `.tf.json` file of the tree with whole-line comments removed. It finds the openers itself, by their `project = doppler_project.inngest.*` line, and
checks every `github_actions_*` block against them. The arm name is checked on the same file walk, now without a file exempted.

**Mutation matrix** (all suite rows):

| # | Mutation | Expected |
|---|---|---|
| 1 | Put both deleted blocks back in the file they came from (m38) | RED, exactly `opener-published` and `arm-key-elsewhere` |
| 1b | Put the token block back alone, in HCL (m61) or in a `.tf.json` file (m62) | RED, exactly `arm-key-elsewhere` |
| 2 | Name the arm key in another file (m10) or the whole resource (m14) | RED |
| 3 | A second file publishes the flip-read secret name, after the compliant first (m9) | RED |
| 4 | Own dispatch: the opener scan finds nothing (`need` not a subset) | RED, `openers-vacuous`. Seen on the scratch copy |
| 5 | The flip-read output carries the cutover-write key (m7) | RED |

**Harness rows.** Must pass: comments that name the token (existing prose row). Suite edit that must go red: delete one row (the mutant floor fails).

**Anchor.** The floors sit in the same diff. The independent witness is census row G4c, another suite, which compares deleted blocks with the merge base.

### Guard 2 — a protected address cannot be listed as an intended destroy

**Property.** No address of the protected set appears in `INTENDED_DESTROYS` or `RETIRED_STATE_ABSENT`, in any root.

**Assembly.** Census row G4f iterates over both dicts, all roots, and intersects them with the protected set defined once in the checker. This PR adds the missing mutant for the first dict; the row's logic is not changed.

**Mutation matrix** (all suite rows):

| # | Mutation | Expected |
|---|---|---|
| 1 | `g4-15`: a protected address as the first entry of `INTENDED_DESTROYS`, before the compliant ones | RED, `G4f:` |
| 2 | `g4-12`: a live store in `RETIRED_STATE_ABSENT` (existing) | RED, `G4f:` |
| 3 | `g4-10`: a protected address in `RETIRED_STATE_ABSENT` (existing) | RED, `G4f:` |
| 4 | Own dispatch: drop the two new entries while the blocks are gone | RED, `G4c:`. Run once by hand |
| 5 | Drop one kept `-target` line | RED, `G4c:`. Run once by hand |

**Harness rows.** Must pass: the real tree with six intended entries. Suite edit that must go red: remove `g4-15` (the exact mutant floor fails).

**Anchor.** The floors sit in the same diff. The independent witness is the destroy guard in the workflow, which counts real deletes at apply time.

### Guard 3 — no workflow reads the retired secret

**Property.** No file under `.github` names `DOPPLER_TOKEN_INNGEST_ARM`, except the one kept `-target` line.

**Assembly.** Row `A12-arm-token` in `tests/scripts/test-cf-account-migration-scope.sh` reads every parsed string of every workflow and every other file under `.github`, in any letter case. It replaces census row 2j,
which only looked at Tier-B jobs with an unbound dispatch. Unchanged here.

**Mutation matrix** (existing suite rows):

| # | Mutation | Expected |
|---|---|---|
| 1 | A workflow reads the secret in a top-level `env:` | RED |
| 2 | A script under `.github/actions` names it in lower case | RED |
| 3 | The preflight suite's m19: a new workflow reads it in bracket form | RED, `arm-secret-readers` |

**Harness rows.** Must pass: the real workflow with its `-target` line. Suite edit that must go red: delete a row (the suite's floor fails).

**Anchor.** Not edited by this PR, so `main`'s version judges the diff.

## Open Code-Review Overlap

One open issue names a file of this plan: #13854 (`terraform-target-parity.test.ts`, pinning graded apply lines). **Acknowledge:** this PR changes two comments there; the issue is about other lines.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing, if only the two intended items go, because no workflow reads them. The one ack covers every pending delete this apply can reach, so a merge at the wrong moment could also delete,
  for example, a DNS record: the website stops loading or our email stops arriving. The apply does not target the Inngest host directly, and a host replace is refused even with the ack. The Redis volume is behind `prevent_destroy` and Hetzner's delete protection.
- **If this leaks, the user's data is exposed via:** the arm token as it is today. Anyone who can push a branch can read and change the Inngest config with it (disk passphrase, database connection string, signing keys). The connection string gives read and write
  access to the Inngest database, and the passphrase opens the disk that holds users' prompts and agent output. This PR closes that path from the merge apply on. It does not undo an earlier read: the passphrase, the connection string and the signing keys are not rotated. A new passphrase or signing key would land in the same readable state, and a new connection string could be read with the service-token keys held there. So until #14331, rotating stops only someone who holds an old value and cannot push a branch; the question goes on that issue. The other
  known path, Terraform state readable from pull-request jobs, stays open until #14331. The change prints no secret value.
- **Brand-survival threshold:** `single-user incident`, as for the previous destroy PR (#14562).

CPO sign-off is required before work starts (recorded under `## Domain Review`). `soleur:engineering:review:user-impact-reviewer` runs at review time.

## Operator Holds

- Hold: Operator-authorizes: merge PR #14722; the merge is the revoke. Nobody merges, queues or arms auto-merge until the operator types a go quoting the exact `gh pr merge 14722 --repo jikig-ai/soleur --squash --auto --match-head-commit <sha>`. A menu pick does not authorize.

The post-merge steps (reads, the record on #12158, closing #12229) belong to the same go. Marking the PR ready needs its own earlier go (Phase 4, step 3), because the hook treats it like a merge.

**Not allowed in this work, with or without that go:** a relay stage, not even a plan; a host replace, `op=resume`, `op=rollback` or any workflow dispatch; `doppler configs tokens revoke`; `gh secret delete`; re-running an apply run
from before `bf5d0914a7` or, after this merge, from before this one; adding the infra-credentials loader to any apply workflow's push paths (V4); `git-data-cutover` and `workspaces-luks-cutover`; other sessions' worktrees; `cleanup-merged`.

## PR Body

The PR body must say, in this order: the merge **is** the revoke and needs the typed go; the apply must read exactly 2 to destroy, 0 to add, 0 to change; the consumer removal (#14686) cannot be reverted afterwards, because its secret is gone;
how to roll back (a revert of this PR mints a new token, on its own go); what stays for the cleanup PR; `Ref #12158, Ref #10390, Ref #12229`. No closing keyword: it would close at the merge, before the apply.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Delete both resource blocks in apps/web-platform/infra/inngest-arm-write-token.tf" | File 1 | mapped |
| 2 | "KEEP both -target lines in .github/workflows/apply-web-platform-infra.yml" | "Keep" list, AC 2 | mapped |
| 3 | "Add both addresses to INTENDED_DESTROYS" | File 8 | mapped |
| 4 | "drop the name from REPO_SCOPED_PRIV" | File 8 | mapped |
| 5 | "add the G4f mutant" and "measure the floors again" | File 8, Guard 2, AC 3 | mapped |
| 6 | "Update the `need` set and the arm-token rows in apps/web-platform/infra/inngest-host-replace-preflight.test.sh" | File 9, Guard 1 | mapped |
| 7 | "Sweep the other suites and the .tf comments that name the two resources as live or as a precedent" | Files 2 to 7, 10 to 12 | mapped |
| 8 | "plus the readers of INTENDED_DESTROYS" | Suite table; no edit needed | mapped |
| 9 | "Correct the text that says the token still exists: ADR-100, ADR-241, ADR-282 (dated appends, nothing above edited), model.c4 with regenerated model.likec4.json if affected, and the runbooks" | Files 13 to 20 | mapped |
| 10 | "ADR-241 must say that the cleanup PR, not this one, silences the #12229 probe (R10)" | File 17 | mapped |
| 11 | "Text must stay true both before the merge applies and after" | Wording rule, AC 8 | mapped |
| 12 | "Carry the [ack-destroy] marker where the destroy guard actually reads it" | Phase 4 step 3 | mapped |
| 13 | "plan a check that none of those roots has a pending destroy, and follow the queue rule" | Phase 4 steps 4 to 6 | mapped |
| 14 | "The PR body must say: the merge IS the revoke; the consumer removal (PR 14686) cannot be reverted afterwards because its secret is gone; how to roll back." | `## PR Body` | mapped |
| 15 | "nobody merges, queues or arms auto-merge until the operator types a go" | `## Operator Holds` | mapped |
| 16 | "After the merge the push apply must read exactly 2 to destroy, 0 to add, 0 to change; then record it on #12158 and close #12229 (bound 2027-01-08)." | Phase 5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files 1 to 9, 11 to 20; Phases 4 and 5 | asks 1–16 | asked |
| File 10 (probe suite) | — | inferred — justification: ask 1 turns it red (measured), and ask 2 keeps the probe |
| File 21 (posture ledger) | — | inferred — justification: ask 1 makes its writers list false; the CTO and CLO both ruled it belongs here |
| File 22 (Article 30 register) | — | inferred — justification: ask 1 makes a legal record false; the CLO ruled it belongs here, conditional on the apply |
| Removing the `follow-through` label from #12229 | — | inferred — justification: without it the sweeper comments on the closed issue that the token is still in config |
| The Doppler name listing after the apply | — | inferred — justification: the log proves what Terraform did, not what Doppler holds |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `tests`, `scripts`, `plugins/soleur`, `knowledge-base`
- Planned files: 22 | Estimated changed lines: 250
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the epic is already split in three by ruling 8035344645. The test and text edits become true through this delete, so they cannot land earlier, and a later PR would leave `main` red or false.

## Domain Review

**Domains relevant:** Engineering, Legal, Product (sign-off only)

### Engineering

**Status:** reviewed
**Assessment:** Ruled by CTO agent, 2026-12-26 (rows T1 to T10 in `decision-challenges.md`): the preflight check is widened to every file instead of removed; the 403 precedent keeps a fixed phrase; step 3b's recipe goes; the destroy apply needs a
read of both providers and a table for half states.

### Legal

**Status:** reviewed
**Assessment:** Ruled by CLO agent, 2026-12-26: one conditional sentence in the register and one in the posture ledger. `compliance-posture.md` and the dated audit stay as they are. No notification, impact assessment or outside counsel is needed for
removing a credential. This is not a finding that the token was never misused.

### Product

**Status:** reviewed
**Assessment:** CPO sign-off 2026-12-26: yes, with conditions, all applied: the worst case, the exposure, the go text and the closing message to the operator were rewritten. No user-facing copy, notice or changelog entry is needed.

## Acceptance Criteria

### Pre-merge

1. [x] `git grep -nE '^[^#]*(inngest_arm_write|doppler_token_inngest_arm)' -- '*.tf'` prints nothing. `git diff origin/main -- '*.tf'`, with comment lines dropped, removes only the two blocks.
2. [x] The command in `discoverability_test` prints `2`. `.github/` has no diff against `main`.
3. [x] `test-infra-privileged-tier-census.sh` passes with 973 assertions and 383 mutants, and lists `g4-15-protected-in-intended-destroys` as RED. If `main` has moved the floors, the net change of this PR is still 0.
4. [x] `inngest-host-replace-preflight.test.sh` passes with 128 assertions, 118 mutants and 19 control rows, and both floors say so (125 and 115 before the review; m63 to m65 were added by it).
5. [x] `arm-token-revisit-12229.test.sh` passes with 39 assertions. The probe script has no diff.
6. [x] Guard 2, rows 4 and 5, were run once by hand and went red; the output is in the PR.
7. [x] `git diff origin/main` on the three ADR files only adds lines at the end of each. The ADR-241 entry says that the cleanup PR silences the #12229 probe.
8. [x] No changed line says that the token is revoked or gone without the condition from the wording rule. Every hit of `git grep -niE 'arm[- ]token|inngest_arm_write|TOKEN_INNGEST_ARM' -- knowledge-base/engineering/operations/runbooks` was read, and none offers the token as live or tells the reader to rotate or revoke it, except the recovery paragraph in `infra-credential-tiers-8209.md` for a token that comes back.
9. [x] `render-c4-model.sh` leaves no diff, and `c4-count-parity.test.sh` passes.
10. [x] The posture lint and its suite pass in CI. The register and ledger sentences match the CLO text exactly.
11. [ ] All required checks are green on the approved head, and that head's commit body has `[ack-destroy]` alone on a line: `git log -1 --format=%b | grep -cx '\[ack-destroy\]'` prints `1`.
12. [ ] The PR plan adds exactly the two deletes to `main`'s standing drift, and every standing destructive entry (nested-block removals included) is shown to be out of the merge apply's reach.
13. [ ] The four `apply` jobs of Phase 4 step 4 are at `success`, and the queue read is recorded on the PR.
14. [ ] The operator typed two goes: one for leaving draft, one with the exact merge command and SHA.

### Post-merge

15. The push apply reads `0 to add, 0 to change, 2 to destroy`, names the two addresses and ends `2 destroyed`.
16. The repo secret count is `0`. The Doppler listing has no `inngest-cutover-arm` and still has `inngest-cutover-write`.
17. The result is recorded on #12158, which stays open for the cleanup PR.
18. #12229 has no `follow-through` label and is closed as completed, before 2027-01-08.

## Test Scenarios

| Scenario | Expected |
|---|---|
| Blocks deleted, no census entries | G4c red |
| Blocks and `-target` lines deleted together | G4c red |
| Blocks present, preflight edits in place | `opener-published` and `arm-key-elsewhere` red |
| Token block alone, preflight edits in place | `arm-key-elsewhere` red |
| Ack as a commit subject | the guard does not match; the apply stops |
| Ack alone on a line of a commit body | the guard matches |
| Probe on the merged tree | exit 5, `resource declaration: 0` |

## Risks

| Risk | Handling |
|---|---|
| The ack releases another pending delete | Phase 4 steps 2, 4 and 5 before the merge; the address list in Phase 5 |
| A second PR shares the push | The queue rule; one build at a time was measured on 2026-12-26 (`maximumEntriesToBuild` 1, `ALLGREEN`) |
| Someone re-runs an old apply within GitHub's 30 days | Warning in file 14. It would create both again without an ack |
| #14682 lands first | Rebase the dict and the floors, then repeat Phase 4 |
| #12229 is still open on 2027-01-08 | The probe comments at every sweep. Harmless, but close it earlier |

## Sharp Edges

- A comment inside the `-target` list ends the shell command. This PR does not touch that list.
- The word "exactly 2" is checked by a reader, not by the workflow.
- Suites time out on this host when other sessions run theirs. Repeat a red or cut-off run before treating it as a finding.
- A plan whose `## User-Brand Impact` section is empty or lacks the threshold fails `deepen-plan` Phase 4.6.

## Review Changes (2026-12-26)

The panel at `7d9ef5d9d7` found no P1. What it changed, where it differs from the text above:

- **Re-add check:** it judged one name, `inngest_arm_write`. The second address, a `removed` block for it, the secret name and the Doppler token name all passed. It now judges every name of the token, with rows m63 to m65 (128 assertions, 118 mutants). This widens ruling T4b; it takes nothing back.
- **Records:** whether the token is live, with the two reads, has one home: "Removal of the arm token" in `inngest-server.md`. The other runbooks point to it.
- **Not changed:** the 973 floor note stays, as planned. The guard gaps that `main` already had are in their own issue.
