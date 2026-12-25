---
title: "chore(infra): stop exporting the Inngest arm token and settle the leftovers of #12158 (consumer PR, step 1 of 3)"
date: 2026-12-25
slug: chore-inngest-arm-token-consumer-removal
branch: feat-one-shot-12158-arm-token-consumer
issue: 12158
type: chore
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: aggregate pattern
---

# Stop exporting the Inngest arm token (consumer PR, step 1 of 3)

## Overview

The Inngest cutover workflow still hands an old read/write Doppler token to its rollback and resume jobs, and nothing
reads it. This change removes that hand-over, makes the tests fail if it comes back, and settles the small text and
wording leftovers recorded on #12158. The token, its repo secret and both Terraform resources stay as they are; removing
them is a later, owner-approved change.

One behavior changes: the check that runs first in `op=rollback` and `op=resume` now says whether the replacement token is
missing, was rejected by Doppler, or could not be checked. Today all three print the same verdict and exit code.

Draft PR #14686. The PR body says `Ref #12158` and `Ref #10390`, with no closing keyword. #12229 stays open.
Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-25. **Agents used:** correctness (architecture-strategist), simplicity, security, learnings, and the CTO for
rulings. The full agent fan-out of `soleur:deepen-plan` was not run, because the change is one deleted step, one rewritten
check and text. The sharp-edges catalogue was checked by the opening sentence of each entry, not read in full.

What the reviews changed:

1. The recovery text no longer ends in a bare "Replace it". The only command in the repo for that step was an untargeted apply,
   which plans the whole root and could replace the Inngest host.
2. Exit 5 no longer leads to replacing a good token when the runner or the network is at fault.
3. An empty Doppler read with exit code 0 passes the check today. It is refused now.
4. The Terraform text now says that the revoke PR keeps both `-target` lines. Removing them together with the resource blocks would
   leave the token alive.
5. A pinned count in `.claude/hooks/grep-q-pipe-guard.test.sh` moves when a suite gains a `doppler` stub. That file was missing.
6. The evidence for 0/0/0 changed: the PR's plan job covers the whole root and never reads 0/0/0.

## Research Insights

**Premise validation (2026-12-25).** #12158, #12229 and #12738 are open. No other open PR names #12158. The main premise
holds, read from the code: in `scripts/cutover-inngest.sh`, `op=rollback` and `op=resume` pass only
`DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE` to Doppler, for the names read, the flag read, the flag write and the heartbeat
delete. `DOPPLER_TOKEN_INNGEST_ARM` appears there once, in a header comment. The only reader of the repo secret under
`.github` is the export step.

**Property list.**

- P1: no job receives the arm token, and a change that hands it out again fails a test.
- P2: merging changes no cloud resource and revokes nothing.
- P3: a reader of a refused rollback or resume can tell a dead token from a Doppler fault.
- P4: every message or runbook step that tells the reader to replace the Inngest host now sends them to the hold lookup first, and
  any command it prints is one the job accepts. Text that only mentions a replace is out of this property (row L).
- P5: no text describes the export, the old exit behavior or the past merge as current.

**Cut list.** The fail-closed `hold` check in the replace preflight (P4) moves to its own PR (Q1). Cut because they buy no property
above: a new ADR, a change to `REPO_SCOPED_PRIV`, a new row in the `MIXED_OK` suite (an existing row proves that an unused extra goes
red), a new key-rotate row, write-token copies of rows that the D2-2 block already has, and a temp file for stderr.

**Measured on 2026-12-25, with a made-up token and unreachable hosts (Doppler CLI 3.77.1; CI pins 3.75.3).** Every failure
exits 1 and writes nothing to stdout. The last stderr line carries the cause:

| Case | Last stderr line |
|---|---|
| Bogus or malformed token | `Doppler Error: Invalid Auth token` |
| Connection refused | `Doppler Error: Get "<url>": dial tcp 127.0.0.1:9: connect: connection refused` |
| Unknown host | `Doppler Error: Get "<url>": dial tcp: lookup nohost.invalid on 127.0.0.53:53: no such host` |

`timeout` exits 124 when it stops a command, and 127 when the command is missing. The text for a revoked or misbound real token was
not measured; it lands on exit 5 unless it matches an auth pattern, and the exit 5 text covers that case. The check body below was
run as a prototype under `bash -e` with a stub: success with a warning, rejected, refused, empty, wrong project and missing CLI
gave 0, 4, 5, 5, 5 and 5.

**Traps found that the brief does not name.**

1. `apps/web-platform/infra/inngest-host-replace-preflight.test.sh`, `scan_viol()`, requires the arm secret's readers under
   `.github` to be exactly `cutover-inngest.yml`. It goes red when the step is deleted. That row is also the stated proof
   that the same search can find a reader at all, so the proof has to move to a token that still has one.
2. `tests/scripts/test-cf-account-migration-scope.sh`, row A12-mixed-ok, requires `MIXED_OK` to equal the job's references
   exactly, so an unused name is red.
3. In `cutover-inngest-workflow.test.sh`, the parity row between the `environment:` ops and the credentialed ops reads its op set from
   the arm expression. It has to read the write token's, with an anchored key: a plain search also matches
   `${DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE:-}` in the check body.
4. The same suite searches for the Doppler read as one unbroken string. The new read breaks that row.
5. The relay's plan digest includes the rollback text (`soleur_op_plan_digest`). Editing the text changes the digest that a
   later relay plan prints. No file stores a digest, and no approval is open, so nothing breaks.
6. `.claude/hooks/grep-q-pipe-guard.test.sh` derives every pair of a test file and a stubbed command that a named script pipes into.
   `scripts/cutover-inngest.sh` pipes into `doppler`, so a `doppler` stub in the workflow suite adds a pair. The pinned total
   `PJ_TRIPLES` (507) and one `PRODUCER_JOIN` row must follow.

**Learnings applied** (under `knowledge-base/project/learnings/`): an absence check needs a live control
(`2026-10-02-a-gates-locate-command-must-implement-its-own-semantics.md`); the stub copies the CLI's real multi-line output
(`2026-09-13-the-mock-that-answered-in-one-line-certified-a-constant-and-my-beacons-stdout-was-the-secret.md`); capture the exit code
with `|| rc=$?` (`2026-09-25-the-errexit-model-must-be-judged-at-the-commands-position-and-every-text-channel-is-an-fp-vector.md`);
sweep by claim, not by file (`2026-07-20-i-swept-by-file-when-the-unit-of-truth-was-the-claim.md`); regenerate the C4 JSON
(`2026-06-29-c4-source-edit-requires-regenerate-model-json-orphan-suite.md`).

**External research, community and functional overlap.** Skipped: this removes a step from this repo's own workflow, and no
library or stack choice is involved.

## Research Reconciliation — Spec vs. Codebase

| Claim in the brief | What the code shows | Plan response |
|---|---|---|
| Rollback and resume write through "the run_write paths" | No `run_write` exists; the Doppler calls are inline in the `rollback)` and `resume)` arms | The premise holds by another name; no change |
| Update the G2, C5 and ternary pins and `MIXED_OK` | A third suite pins the arm secret's reader (trap 1), and a hook suite counts the new stub (trap 6) | Added to the files to edit |
| Hold lookup on five remaining replace routes | More steps tell the reader to replace the host now: three in `inngest-server.md`, break-glass step 2 in `inngest-luks-cutover-6894.md`, `zot-registry-revert.md`, `host-kernel-patch-cadence.md`, and four script messages | Pointer there too (rows H and L) |
| Insert the clause with backticks around `-target` | Comment 8036471455 has it without backticks | Inserted without backticks, word for word as in the comment (CTO ruling, row "Backticks") |
| Drop the redelivery text from `scripts/key-rotate.sh` | `key-rotation.md` tells the reader to skip that text | That sentence goes as well |
| Edit the relay's rollback text | Stage lines are split on the pipe character and printed with `%s`; the new clause has no pipe | Safe to insert |

## Files to Edit

Text in quotes is final wording. Everything else is the constraint the edit must meet.

**Workflow and its suites**

1. `.github/workflows/cutover-inngest.yml`
   - Delete the step "Export Inngest arm token (gated ops only)" and its comment block. The write-token step's comment already
     explains the `if:` as the delivery gate; only "Same injection idiom as the arm export above" goes there.
   - Correct the job comment that calls `DOPPLER_TOKEN_INNGEST_ARM` the credential behind the reviewer gate, the "mirrors the
     arm-token injection idiom" comment, and "versus the arm token's repo scope". No comment may contain
     `secrets.DOPPLER_TOKEN_INNGEST_ARM`, because the preflight suite's search reads comments.
   - Replace the body of "Write-token freshness check" as specified below.
2. `apps/web-platform/infra/cutover-inngest-workflow.test.sh`: Guards 1 and 3. Correct the comments and labels that call rollback and
   resume consumers of the arm token, or say that it stays exported. Add a dated floor note that lists the rows deleted and added, and
   set `_EXACT_FLOOR` from a measured run.
3. `apps/web-platform/infra/inngest-host-replace-preflight.test.sh`: Guard 2, and the label "a second reader" on the arm row. Set the
   assertion and mutant floors from a measured run.
4. `tests/scripts/test-cf-account-migration-scope.sh`: remove the arm name from `MIXED_OK`, and correct both comments that say
   "two gated export steps". Its floor does not change.
5. `.claude/hooks/grep-q-pipe-guard.test.sh`: one `PRODUCER_JOIN` row for the `doppler` stub, `exempt | text-only`, because the suite
   runs only the check step's body, which pipes nothing into `doppler`. Set `PJ_TRIPLES` from a measured run.

**Terraform files, comments only**

6. `apps/web-platform/infra/inngest-arm-write-token.tf`
   - Header: since this PR no workflow reads the token; `op=rollback` and `op=resume` use `inngest_cutover_write`. The host boot
     token has been read-only since the replace of 2026-11-11 (run 43115757996). Replace "the tokens no longer differ by ACCESS" with
     the three read/write service tokens on this config: `inngest_arm_write`, `inngest_cutover_write` and `inngest_flip`.
   - "Rotation / revoke" of the arm token: "Do not rotate it. The revoke is the next PR of #12158." The untargeted command goes.
   - CONSUMERS item 1: "(RETIRED by #12158, consumer PR)". The items keep their numbers. The residual paragraph then says that no
     consumer is left, any workflow on a pushed branch can still read the repo secret with no reviewer, the key also sits in Terraform
     state that pull-request jobs can read, and the revoke is the next step, on the owner's go.
   - "it stays the live credential until ..." becomes: "It stays minted and published until the revoke PR. That PR removes the two
     resource blocks and keeps both `-target` lines, so that its acknowledged apply plans the destroy. A later cleanup PR removes the
     lines once the destroy is proven."
   - "Rotation / staleness" of the write token: the command gets `-target=doppler_service_token.inngest_cutover_write`. After a
     deliberate `-replace`, re-run the relay. For a refusal nobody caused, follow "Recovery order" in `inngest-server.md`; replacing the
     token is its last step. Name the second verdict.
7. `apps/web-platform/infra/inngest-flip-read-token.tf`, header: "Since the merge apply of PR 2 of #12158 destroyed the repo
   secret (run 51562837430, 2026-12-24), a workflow on a pushed branch can no longer resolve it by name."
8. `apps/web-platform/infra/inngest-host.tf` and 9. `apps/web-platform/infra/inngest-redis-luks.tf`, the "only opener" comments, and in
   the second file also the note "ONLY HOST-READ OPENER (#9879)" that its comment points to: it is the only opener that a first boot
   reads. A reboot reads the copy in `/etc/default/inngest-luks`.

**Scripts**

10. `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`, stage `relay-tierb-secret`, rollback text: after
    "(#12158 PR 2)" insert ", restore the secret's -target line in the same revert (Revert rule in infra-credential-tiers-8209.md),". No
    backticks (row "Backticks").
11. `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`, row w.19: extend the expected prefix through the new
    clause. The case count does not change.
12. `scripts/cutover-inngest.sh`: the header lines on the credentials, and seven messages.
    - The three `op=execute` refusals `silent`, `stale_schema` and `fsm_silent`: rehearse first ("Before any replace, rehearse" in
      `inngest-server.md`), then the command with `-f expected_inngest_server_id=<id the rehearsal printed>` directly after
      `-f confirm=REPLACE-INNGEST-HOST`. Parity test B10 requires `confirm` to stay directly after `apply_target`.
    - The `op=resume` refusals G3 and G4, and the `registry-probe` refusals `silent` and `stale_schema`: only the name of that section.
      No command, backtick or `$(` there, because the suite has mutants on those messages.
13. `scripts/followthroughs/inngest-private-nic-8539.sh`, 14. `scripts/followthroughs/inngest-zot-boot-7462.sh` (both messages that
    name the replace) and 15. `scripts/followthroughs/zot-soak-6122.sh` (`no-inngest-freshboot-evidence`): the section and the server id.
    In `zot-soak-6122.sh`, `FAIL(retired-names)` gets the section name for the Inngest host only, because it also covers web hosts.
    Exit codes and verdict tokens do not change.
16. `scripts/key-rotate.sh`, `owner_step_pending:github_webhook_secret`: end with "... with the new value of
    GITHUB_APP_WEBHOOK_SECRET, then close this issue." The customer App's message keeps its redelivery step.

**Runbooks and records** (`knowledge-base/engineering/operations/runbooks/` unless a path is given)

17. `inngest-server.md`
    - "The workflow still exports the read/write arm token ..." and "The arm token stays minted and exported until the step-4
      revoke change": no longer exported since this PR; still minted and published until the revoke PR.
    - "What blocks the arm-token revoke": nothing in the workflows any more; the revoke is the next PR of #12158 and needs the
      owner's go.
    - Dated note and "Recovery order": the text in the next section.
    - "Before any replace, rehearse": the hold sentence. The strict-SSL dispatch, the `INNGEST_DIAGNOSTIC_BOOT` remediation,
      "Clear the dark registry" and "Replace triggers" each get the pointer line.
    - The untargeted `-replace=doppler_service_token.inngest_arm_write` block in the post-cutover section: a dated marker above it,
      "Do not run. The revoke is the next PR of #12158."
18. `inngest-config-refresh.md`, "Static-key fallback residual": the pointer line.
19. `inngest-luks-cutover-6894.md`: the pointer line at "No rows at all", at the later "Dispatch
    `apply_target=inngest-host-replace`" step, and at step 2 of "Break-glass: a sanctioned host replace is blocked by the protection".
20. `zot-registry-revert.md`, "then run `inngest-host-replace` again", and 21. `host-kernel-patch-cadence.md`, inngest row: the pointer.
22. `infra-credential-tiers-8209.md`, step 5 of the replace sequence: "a Doppler fault prints that too" is false now. New text: "If it
    refuses, follow "Recovery order" in `inngest-server.md`."
23. `apply-web-platform-infra-job-rationale.md`, the bullet "Never ack while a reboot-forcing update or a host retirement is
    pending": "Web-platform apply: never ack while a reboot-forcing update or a host retirement is on its drift list and not
    marked "will not run". The exception below does not cover it."
24. `key-rotation.md`: remove "The issue text of `scripts/key-rotate.sh` still asks for a redelivery: skip that part."
25. `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`: the rule from comment 8037786223, verbatim, beside the
    paragraph on prose that prescribes work for a later PR.
26. `knowledge-base/project/learnings/2026-12-24-the-queue-gate-had-no-rule-for-a-pr-that-joins-behind-and-four-red-suites-were-my-host.md`:
    the replacement clause from comment 8038157523, verbatim.
27. `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`:
    one dated entry at the end of the log. No older entry is edited.
28. `knowledge-base/engineering/architecture/diagrams/model.c4`, the edge "CI credentials into the ISOLATED soleur-inngest/prd
    project": the arm sentence, and the clause "stops being a repo secret when ...", which happened in run 51562837430.
29. `knowledge-base/engineering/architecture/diagrams/model.likec4.json`, regenerated with `bash scripts/regenerate-c4-model.sh`.

**Do not touch.** `apply-web-platform-infra.yml`, both arm resource blocks, `REPO_SCOPED_PRIV`, `INTENDED_DESTROYS`, the G4f mutant,
`cloud-init-inngest.yml` and every file it embeds, `apps/web-platform/infra/inngest-cli.provenance.md`,
`scripts/followthroughs/arm-token-revisit-12229.sh`, and text that says the arm token exists, is a repo secret, or can be used for a
manual restore.

## Files to Create

None in the product tree. This branch's plan, `tasks.md` and `decision-challenges.md` are the only new files.

## The Write-Token Check

The step keeps its name, its `if:` and its place. Neither the value nor Doppler's output is ever printed.

| Outcome | Verdict | Exit | What the message tells the reader |
|---|---|---|---|
| The secret is empty | `write_token_stale` | 3 | The environment secret did not resolve. Approve the reviewer gate, or run the relay if the secret was never set |
| Doppler rejected the token | `write_token_stale` | 4 | The token is revoked, replaced or mistyped. Re-run the relay, then dispatch again |
| Anything else | `write_token_unverified` | 5 | Text E, below |
| Success | notice | 0 | The token reads `soleur-inngest/prd`. Write access was not tested |

**Text E:** "This read does not show whether the token is good (rc=<n>). rc 124, 126, 127 or 137 means the read did not run or did not
finish; it says nothing about the token. Dispatch again and do not touch the token. Otherwise dispatch again once; if it repeats while
Doppler is healthy, treat the token as stale and re-run the relay."

```bash
rc=0
out="$(DOPPLER_TOKEN="$DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE" timeout -k 5 30 doppler secrets get DOPPLER_PROJECT -p soleur-inngest -c prd --plain 2>&1)" || rc=$?
```

- Success needs `rc` 0 and a whole line equal to `soleur-inngest` (`grep -qxF`). Exit code 0 with an empty or other value is exit 5.
- Auth patterns, tested only when `rc` is not 0, case-insensitive: those of `read_cause` in
  `.github/actions/infra-credentials/action.yml`, plus `invalid service token`, which is not measured.
- Each `verdict=<name>` is written out in its own `echo` line, so a text search finds it. Every refusal ends with "Refusing BEFORE any
  write." as today.

**Amended after review (rulings R1 and R2 in `decision-challenges.md`):** step 1, step 3 and the three messages below are
superseded by the shipped text.

**Recovery order, new text for `inngest-server.md`** (the paragraph above it keeps its first sentence and names both verdicts):

```text
**Recovery order** (rewritten 2026-12-25, #12158). Each step needs its own owner go:

1. Read the verdict and the exit code.
   - `write_token_stale`, exit 3 or 4: the secret is empty, or Doppler rejected the token. Go to step 2.
   - `write_token_unverified`, exit 5: do what the message says for its `rc`. If a healthy token ever gives `rc=0` here,
     suspect the project-name comparison in the check first.
2. Re-run the relay script. <the existing text on copying it to a new folder and running `preflight` first>
   A fresh checkout needs `terraform init` before that. Without it `preflight` says that the output is not readable, which
   looks as if the token had never been created:
   `doppler run -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- terraform -chdir=apps/web-platform/infra init -input=false -lockfile=readonly`
   <the existing text on a relay that fails>
3. Only when the relay has reported its write, and the next dispatch refuses with exit 4, or with exit 5 and `rc=1`: the
   token is dead. The relay's `verify` reads names only and does not prove that the token works. Replace the token with the
   two-loader form of the flip-read repair above, with both `-replace=` and `-target=` on
   `doppler_service_token.inngest_cutover_write`. Never without `-target`: that plans the whole root and can replace the host.
   Stop unless the plan reads "Plan: 1 to add, 0 to change, 1 to destroy" on that address only. The old key dies at once, so
   rollback and resume refuse until the relay has run again. Then re-run the relay and dispatch again.
```

**Hold sentence**, once, at "Before any replace, rehearse": "First check that no open issue has a title that starts with "Inngest host
replace on hold". A failed lookup is not a clean one. If such an issue is open, stop and escalate to the owner: the replace can destroy
the last working volume key (`inngest-luks-cutover-6894.md`, "Before any host replace after a restore from state"). The rehearsal does
not check this."

**Pointer line**, at each other route: "First do "Before any replace, rehearse" in `inngest-server.md`: look for the hold issue, then
rehearse to get the server id."

## Guard Contract

Mutations marked "suite row" run on every test run. The others are run once by hand on a scratch copy during the work, and the result is
recorded in the PR.

### Guard 1 — the arm token is not handed out by the cutover workflow

**Property.** No non-comment line of `cutover-inngest.yml` or of `scripts/cutover-inngest.sh` names `DOPPLER_TOKEN_INNGEST_ARM`, in any
letter case, and the reviewer-gated op set equals the set of ops that receive a write credential.

**Assembly.** Two files, each read whole with full-line comments removed: the workflow is the only place that can resolve the secret for
this script, and the script is its only consumer. One function counts a bare name in a file; it is called for the arm name (0 in both
files) and for the write-token name (at least 1 in both). Ways to pass the token without naming it are covered by the existing rows for
`secrets: inherit`, `toJSON(secrets)`, `join(secrets` and `secrets[format(`, reworded for the write token. The op sets are three exact
literal sets (write-token ternary, Tier-B loader ternary, `environment:` ternary) plus the parity row, whose expression is read from the
comment-stripped YAML with an anchored key. The arm copies of the ternary, `if:`, C5 and "backup" rows and the `G2_UNGATED` loop are
deleted: the D2-2 rows and the three sets already imply them. The removed variables leave the anti-vacuity row.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Put the whole deleted step back into a copy of the workflow (suite row) | RED |
| 2 | Add `secrets['doppler_token_inngest_arm']` to a copy that keeps the compliant write-token line (suite row) | RED |
| 3 | Add a non-comment `$DOPPLER_TOKEN_INNGEST_ARM` read to a copy of the script | RED |
| 4 | Widen the write-token ternary to `backup` (existing D2-2 suite row) | RED |
| 5 | Own dispatch: point the count function at an empty file | RED, through the write-token count of at least 1 |

**Harness rows.** Must pass: a copy where only comments name the arm token (suite row, count 0). Suite edit that must go red: empty the
write-token op set (the D2-2 exact-set row fails).

**Anchor.** `_EXACT_FLOOR` sits in the same diff, so it proves consistency only. The independent witness is Guard 2, another suite that
searches the whole `.github` tree.

### Guard 2 — no workflow or action reads the arm secret

**Property.** No file under `.github` references the arm secret through the `secrets` context, and the search that says so can find a
reader.

**Assembly.** One function in `inngest-host-replace-preflight.test.sh` takes a secret name and returns the sorted reader files under
`.github`, which includes composite actions and reusable workflows. It is called for three names: arm (none), flip-read (none) and write
token (exactly `cutover-inngest.yml`). The third is the live positive control, and the comment "The arm row above proves ..." moves to
it. The pattern allows spaces around the dot. The dynamic row also allows spaces inside `toJSON(` and `join(`, and treats an unquoted
index into `secrets[` as a hit. None of these forms occurs today.

**Mutation matrix** (all suite rows except 3):

| # | Mutation | Expected |
|---|---|---|
| 1 | m19, now `need_only`: a new workflow reads the arm secret in lower-case bracket form | RED, only `arm-secret-readers` |
| 2 | A second workflow reads the write token, after the compliant first | RED |
| 3 | Own dispatch: the shared pattern matches nothing | RED, through the write-token row |
| 4 | m20 and d7, unchanged: a new reader of the flip-read secret | RED |
| 5 | `secrets . DOPPLER_TOKEN_INNGEST_ARM` with spaces | RED |
| 6 | `toJSON( secrets )` with spaces | RED |
| 7 | `secrets[inputs.name]`, an unquoted index | RED |

**Harness rows.** Must pass: the real tree. Suite edit that must go red: delete one mutant row (the mutant floor fails).

**Anchor.** The floors sit in the same diff. The independent witnesses are Guard 1 and `MIXED_OK` in
`tests/scripts/test-cf-account-migration-scope.sh`, which must equal the job's real references.

### Guard 3 — the write-token check tells its outcomes apart

**Property.** Each outcome of the check ends in its own verdict and exit code, and no byte of the token or of Doppler's output reaches the
log.

**Assembly.** One step body, taken from the parsed YAML by step name and run under `bash -e`, so the test judges the code that ships. It
runs under `env -i` with `PATH` set to one directory that holds the stub and links to the needed tools, so a real `doppler` on the
machine is never reached. The stub exits 1 on any other argument list or token, so the success case fails if the read changes. The gated
op set of the step stays pinned as today. The old search for the unbroken read string is deleted; one text row requires
`timeout -k 5 30 doppler`.

**Cases** (suite rows): empty secret (3); rejected, with the measured three-line output (4); unclassified error, connection refused, missing
CLI, exit code 0 with no output, and exit code 0 with another project name (5); success with a warning line on stderr (0). In every case
the log holds neither the token nor a marker string that the stub prints.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Give the auth branch exit code 5 | RED |
| 2 | Drop the exit-code capture after the read, or treat any result as success | RED |
| 3 | Print `$out` in the exit 5 message | RED |
| 4 | Print the token in the exit 4 message | RED |
| 5 | Own dispatch: rename the step, so the extraction is empty | RED, on a non-empty check |
| 6 | Add `dial tcp` to the auth patterns, so a second failure class falls in with the first | RED |
| 7 | Compare the project name as a substring | RED, on the other project name `soleur-inngest-x` |

**Harness rows.** Must pass: success with a warning on stderr. Suite edit that must go red: make the stub always exit 0.

**Anchor.** The expected exit codes are literals in the suite and also appear in the runbook's recovery order.

## Open Code-Review Overlap

112 open code-review issues were searched for each planned path. Three matches, all acknowledged and left open:

- #14365 (`scripts/cutover-inngest.sh`, a peer's 202 counted as success): another code path. This PR edits a header and seven messages.
- #14364 (`scripts/key-rotate.sh`, a missing peer passes): another function. This PR edits one message.
- #13789 (one lexer for the Inngest preflight): concerns the library, which this PR does not touch.

## Implementation Phases

**Phase 1, tests first.** Write Guards 1 to 3, the `MIXED_OK` change and the hook suite's row. Run the five suites and record which rows
fail against the unchanged workflow.

**Phase 2, workflow.** Delete the export step, rewrite the check, correct the comments. The five suites go green. Set floors from
measured runs.

**Phase 3, scripts and `.tf` comments.** Files 6 to 16, then their suites.

**Phase 4, runbooks and records.** Files 17 to 29. Regenerate the C4 JSON. Run `scripts/lint-infra-no-human-steps.py` on the edited
runbooks: the new Terraform text may need the ignore markers that the flip-read repair block has. Then sweep by claim: search the tree
outside `knowledge-base/project` for "still exports", "still exported", "exported until", "arm export", "consumers of the arm", "does not
keep the exit code" and "prints that too", and settle each hit.

**Phase 5, evidence and merge.** The acceptance criteria below, in order. Merge with `--match-head-commit`.

**Phase 6, after the merge.** Read the merge's own apply and the other runs it starts. Post one comment on #12158 with: the checklist
items settled here; the revoke PR as the next step; and the fail-closed `hold` check in its own PR, as a precondition for the next
replace or rehearsal. That PR needs `issues: read` on the replace job and an update of test I1 in `terraform-target-parity.test.ts`, must
treat an API error or `incomplete_results` as a fault and never as a pass, and covers the mentions this PR leaves alone
(`inngest-cli.provenance.md`, `inngest-server.md` near "G3" and in the re-provision note).

Always `export PU_TIERB=0` before any local test run. Bound output, and run independent suites in parallel.

## Rollback

Revert the PR. The token, the repo secret and both Terraform resources still exist, so the old export works again. This holds only
until the revoke PR has applied; after that the revert would restore a reference to a secret that is gone. The PR body says so.

## Observability

```yaml
liveness_signal:
  what: "The write-token check's own result line on each op=rollback and op=resume run"
  cadence: "per dispatch"
  alert_target: "the person who approved the dispatch, in the run's annotations"
  configured_in: ".github/workflows/cutover-inngest.yml, step Write-token freshness check"

error_reporting:
  destination: "GitHub Actions ::error:: annotation with a named verdict, and a failed run"
  fail_loud: "verdict=write_token_stale (exit 3 or 4) or verdict=write_token_unverified (exit 5)"

failure_modes:
  - mode: "The environment secret is empty"
    detection: "exit 3 before any write"
    alert_route: "failed run, annotation names the relay"
  - mode: "Doppler rejects the token"
    detection: "exit 4 before any write"
    alert_route: "failed run, annotation names the relay"
  - mode: "Doppler cannot be reached, times out, or gives an unknown answer"
    detection: "exit 5 before any write, with rc printed"
    alert_route: "failed run, annotation carries Text E"
  - mode: "The merge apply plans a change after all"
    detection: "the apply job's plan summary for the merge commit, read after the merge"
    alert_route: "the existing failure issue of apply-web-platform-infra.yml, and the post-merge criterion below"

logs:
  where: "GitHub Actions run log"
  retention: "the repository's Actions log retention"

discoverability_test:
  command: grep -o -m 1 verdict=write_token_unverified .github/workflows/cutover-inngest.yml
  expected_output: "verdict=write_token_unverified"
```

## Architecture Decision (ADR/C4)

No new decision. ADR-241 already chose the environment-secret path, and this PR completes the consumer side.

- **ADR-241**: one dated entry of two sentences, no status change. The arm export is gone, and the op-set parity is now write-token ops
  plus Tier-B loader ops. Both arm resources and the repo secret stay until the revoke PR.
- **C4**: `model.c4`, `views.c4` and `spec.c4` were read. No actor, system, container or edge is added or removed. One edge
  description is false after this PR ("is still exported by cutover-inngest.yml's op=rollback and op=resume but no longer read") and
  is corrected: the secret is published and no workflow reads it. A clause on the flip-read secret in the same edge is put in the past
  tense. The edge stays, because the credential still exists. `views.c4` and `spec.c4` do not mention it.

## Infrastructure (IaC)

No new infrastructure. **Does merging this alone change production infrastructure? No.** The `.tf` edits are comments and the apply must
plan nothing. The merge starts these workflows:

- `apply-web-platform-infra.yml`, which must read 0/0/0 in both stages, then its follower `apply-delivery-gap-follower.yml`;
- `mint-inngest-bootstrap-tag.yml`, which must decide `noop`;
- `web-platform-release.yml`, the normal release for a change under `apps/web-platform/`;
- `version-bump-and-release.yml`, `deploy-docs.yml` and `codex-marketplace.yml`, because file 25 is plugin text, and `npm-publish.yml`,
  its own workflow, after a successful release (row M: normal, no change to the merge class);
- `infra-validation.yml` and `validate-vector-config.yml`, checks only;
- `cutover-inngest.yml`, whose job is skipped on a push.

## Encryption Posture

No new store, connection or cryptography. The two edits near the LUKS key resource are comments, and they make the description
of where the key is read more accurate.

## User-Brand Impact

- **If this lands broken, the user experiences:** late reminders and scheduled runs. If the new check refused a good token,
  `op=resume` could not restart the scheduler after a host replace, and `op=rollback` could not re-enable the web scheduler, so no
  scheduler might run until the check was fixed. The rewritten replace instructions carry a second risk: a replace under an open
  hold can destroy the last working key of the redis volume, and with it queued jobs. Only prose guards that until the `hold` check PR.
- **If this leaks, the user's data is exposed via:** the replacement token in a workflow log, which reads the whole
  `soleur-inngest/prd` config (the volume key, the Postgres connection string, the signing and event keys) and can write to it. Guard 3 covers this: neither the token nor Doppler's stderr is printed.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** not `single-user incident`, because no user data path changes, the check refuses before any
  write, and its effect is a delay for all users. The one loss named above, a replace under an open hold, would hit every user with
  queued jobs, and no replace is allowed before the `hold` check PR. Not `none`, because the check guards a production recovery step.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO agent ruled on the hold lookup, the check's outcomes, the three guards, the records and the merge class on
2026-12-25. The rows are in `decision-challenges.md`. No UI file is touched, so there is no Product/UX gate. Legal: the register and
the encryption ledger still say that the arm token can write the key, which stays true until the revoke, so nothing changes there.

## Operator Holds

All stand, and no standing delegation is in force. This PR adds none of its own.

- No relay stage, not even a plan.
- No host replace, `op=resume`, `op=rollback`, arm-token revoke or workflow dispatch.
- Nobody runs `doppler configs tokens revoke` or `gh secret delete`.
- Never re-run an infra apply run from before merge `bf5d0914a7`.
- Leave other sessions' worktrees alone, and do not run cleanup-merged.
- Always `export PU_TIERB=0` for local test runs: Tier B of `cloud-init-inngest-provision-unit.test.sh` kills the desktop session.

The recovery-order and rehearsal text above describes later acts, each on its own owner go. Nothing in this plan runs them.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "delete the step "Export Inngest arm token (gated ops only)" and fix the comments that describe it" | File 1 | mapped |
| 2 | "change the G2 pins (and the C5 and arm-token-ternary asserts) to zero references, so that re-adding the reference goes red" | File 2, Guard 1 | mapped |
| 3 | "Update MIXED_OK. KEEP the name DOPPLER_TOKEN_INNGEST_ARM in REPO_SCOPED_PRIV." | File 4, "Do not touch" | mapped |
| 4 | "The Terraform plan must read 0/0/0. .tf edits are comments only." | Files 6 to 9, AC 5 and 6 | mapped |
| 5 | "runbook recovery-order terraform init note" | File 17 | mapped |
| 6 | ""Inngest host replace on hold" issue lookup on the remaining replace routes, or one check in the preflight" | Files 12 to 15, 17 to 21, Phase 6 | mapped |
| 7 | "the two "only opener" comments" | Files 8 and 9 | mapped |
| 8 | "inngest-arm-write-token.tf header, CONSUMERS and Rotation/staleness text" | File 6 | mapped |
| 9 | "separate exit codes and Doppler-fault wording in the write_token_stale check" | File 1, Guard 3 | mapped |
| 10 | "the server id in three messages of scripts/cutover-inngest.sh and in the follow-through scripts" | Files 12 to 15 | mapped |
| 11 | "the scripts/key-rotate.sh owner_step_pending:github_webhook_secret message" | Files 16, 24 | mapped |
| 12 | "8037621314 (job-rationale wording), 8037786223 (review-skill reference rule), 8038157523 (learning wording)" | Files 23, 25, 26 | mapped |
| 13 | "the stale header at apps/web-platform/infra/inngest-flip-read-token.tf:15-17" | File 7 | mapped |
| 14 | "rollback text of the relay-tierb-secret stage" and "keep the relay suite green" | Files 10 and 11, trap 5 | mapped |
| 15 | "Merging must not itself revoke the token. No [ack-destroy] anywhere in a commit message or the PR body." | AC 3, 5, 6, 9, 12, 13 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files 1, 2, 4, 6 to 19, 23, 25, 26 | asks 1–14 | asked |
| File 3 (preflight suite) | — | inferred — justification: it pins the deleted reader and goes red without the change |
| File 5 (hook suite) | — | inferred — justification: its pinned count goes red when Guard 3 adds a `doppler` stub |
| Files 20, 21 and the extra routes in files 12, 15, 17 and 19 | — | inferred — justification: they also tell the reader to replace the host now, and until the `hold` check exists only text protects the last volume key (rows H, L) |
| File 22 (credential tiers runbook) | — | inferred — justification: ask 9 makes its sentence false |
| File 24 (key-rotation runbook) | — | inferred — justification: ask 11 makes its sentence false |
| Files 27 to 29 (ADR-241, C4) | — | inferred — justification: ask 1 makes the C4 edge and the ADR's parity text false, and the repo requires the record in the same PR |
| `timeout -k 5 30` and the project-name comparison | — | inferred — justification: without them a hang gives no verdict and an empty read passes, so ask 9's outcomes would be wrong |

### Split Assessment

- Subsystems touched: 7 — `.claude`, `.github`, `apps/web-platform`, `tests`, `scripts`, `plugins/soleur`, `knowledge-base`
- Planned files: 29 | Estimated changed lines: 500
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — the preflight `hold` check is already split off (Q1). The rest stays one PR: the brief assigns these
  leftovers to it, most are one or two lines of text, and a second PR would mean a second infrastructure apply for comments.

## Test Scenarios

With `export PU_TIERB=0`, from the repository root:

| Scenario | Command |
|---|---|
| Workflow pins, check outcomes | `bash apps/web-platform/infra/cutover-inngest-workflow.test.sh` |
| Reader search | `bash apps/web-platform/infra/inngest-host-replace-preflight.test.sh` |
| Mixed-job list | `bash tests/scripts/test-cf-account-migration-scope.sh` |
| Privileged census, unchanged | `bash tests/scripts/test-infra-privileged-tier-census.sh` |
| Relay text | `bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh` |
| Stub census | `bash .claude/hooks/grep-q-pipe-guard.test.sh` |
| Key-rotate message | `bash apps/web-platform/infra/key-rotate-workflow.test.sh` (weight estimate 420 s; run it in the background) |
| Follow-through messages | `bash scripts/followthroughs/inngest-zot-boot-7462.test.sh` and `bash scripts/followthroughs/zot-soak-6122.test.sh` |
| Kernel cadence runbook | `bash scripts/followthroughs/host-kernel-cadence-12008.test.sh` |
| Review-skill text | `seat-brief-base.test.sh`, `seat-guard-preflight.test.sh` and `ci-red-reduced-eligible.test.sh` in `plugins/soleur/skills/review/test/`, and `plugins/soleur/test/changed-path-readers.test.sh` |
| Workflow syntax | `actionlint .github/workflows/cutover-inngest.yml` |
| Arm revisit probe, unchanged | `bash scripts/followthroughs/arm-token-revisit-12229.test.sh` |
| Replace recipes (B10) | `bun test plugins/soleur/test/terraform-target-parity.test.ts` |
| C4 | `bash plugins/soleur/test/c4-count-parity.test.sh` and `bash plugins/soleur/test/c4-model-freshness.test.sh` |

Then the affected gate that `soleur:work` runs, and CI's required `test` check on the pushed head.

## Acceptance Criteria

### Pre-merge

1. The commands in Test Scenarios pass. Every mutation in the Guard Contract was seen red, and the PR records the ones run by hand.
2. `git grep -n 'Export Inngest arm token' -- .github` prints nothing.
3. `REPO_SCOPED_PRIV` still holds `DOPPLER_TOKEN_INNGEST_ARM`. `git diff --stat origin/main...HEAD` lists none of
   `apply-web-platform-infra.yml`, `test-infra-privileged-tier-census.sh` and `cloud-init-inngest.yml`.
4. In the four scripts of files 12 to 15, every line with `confirm=REPLACE-INNGEST-HOST` also has `expected_inngest_server_id=`.

**Merge conditions (row M1).** With all five true this is an ordinary merge. If any one is false, it needs the owner's go.

5. Condition 1a: `.tf` edits are comments only. The changed `.tf` files are exactly the four of files 6 to 9, and each is equal to its
   merge-base version once full-line comments are removed. This prints four names and no `DIFFERS`:

   ```bash
   base="$(git merge-base origin/main HEAD)"
   git diff --name-only "$base" HEAD -- '*.tf' | while read -r f; do echo "$f"; cmp -s <(git show "$base:$f" | grep -vE '^[[:space:]]*#') <(git show "HEAD:$f" | grep -vE '^[[:space:]]*#') || echo "DIFFERS $f"; done
   ```

6. Condition 1b: the plan reads 0/0/0. The PR's plan job covers the whole root with placeholder values and does not show this, so the
   evidence is criterion 5, criterion 7, and this: no address in the PR's plan comment is in the `-target` list of the `apply` job, and
   neither arm address nor `inngest_cutover_write` appears in it. Name any older drift that it lists.
7. Condition 2: the newest push run of `apply-web-platform-infra.yml` on `main` says "No changes" in **both** apply stages and covers the
   newest infrastructure commit on `main`. Read it again just before arming. On 2026-12-25 it was run 51711676066, with 0/0/0 in both.
8. Condition 3: no other infrastructure PR is ahead in the merge queue. Read every entry. #14397, #14398 and #14688 were open on
   2026-12-25.
9. Condition 4: no commit message carries a destroy-ack or apply-skip marker, by the check below, and the merge uses
   `--match-head-commit`. The same filter over the PR body prints nothing:

   ```bash
   git fetch origin main && msgs="$(git log --format=%B origin/main..HEAD)" && [ -n "$msgs" ] \
     && ! tr -d '\r' <<<"$msgs" | grep -F -e 'ack-destroy' -e 'skip-web-platform-apply' && echo clean
   ```

10. Condition 5: after `git fetch --tags origin`, `bash .github/scripts/mint-inngest-bootstrap-tag.sh --dry-run` prints `result=noop` on
    the final head.
11. The PR body has `Ref #12158` and `Ref #10390`, no closing keyword, the answer "merging changes no production infrastructure", and the
    limit from "Rollback".

### Post-merge

12. The merge's own push apply reads 0 added, 0 changed, 0 destroyed in both stages. If it was displaced, the first later successful push
    run that contains the merge commit plans nothing for the two arm addresses.
13. `gh secret list` still lists `DOPPLER_TOKEN_INNGEST_ARM`.
14. The release, npm publish, docs and marketplace runs for the merge commit end in success, or each failure is explained.
15. The comment of Phase 6 is on #12158, and #12158 and #12229 are open.
