---
title: My premise correction fixed the sentence, left its twins, and asserted leak surfaces it never measured
date: 2026-12-02
category: workflow-issues
tags: [adr, amendment, terraform, sensitive, logtail, review, prose-claims, stale-twins]
module: knowledge-base/engineering/architecture/decisions
issue: 8124
pr: 13338
---

# Learning: a premise correction must sweep the premise's subject, and its causal claims must be per-case

## Problem

#8124 declined `logtail_source` for Better Stack ingest tokens and corrected
ADR-198's false premise ("no other Better Stack provider exists in the Terraform
registry"). The first commit (639fea638c) added an addendum, repointed the one
italic note the brief named, and edited ADR-218, inngest.tf, variables.tf and the
plan, so the twins sat in files the sweep had already opened. The review panel (5 of 5 seats) found two classes:

1. **Unmeasured leak-surface claims (3 P2s at review, a 4th at ship).** The addendum said a managed
   resource "would also print [the token] in plan text on a destroy, a replace or
   an in-place change". That is wrong for one case and incomplete for two. An
   in-place change to *another* attribute shows the unchanged token hidden. A
   create shows `(known after apply)`. The in-place leak that does exist is the drift section's
   `"old" -> "new"` line, and that is the exact shape #13337's mask misses. The
   data-source path to plan text was also missing: a data source's token loses the
   variable's `sensitive = true` mark, so any resource argument it feeds prints it.
   Finally, the "would flip" line said one redaction chokepoint flips both forms.
   The review fix said it flips only the managed resource. That was also
   unmeasured, and so was round 3's first rewrite, which called the destroy line
   `- token = "…"`. Measured on Terraform 1.17.2: a destroy renders
   `- token = "…" -> null`, and a data-source-fed argument renders
   `+ value = "…"` on create. So a mask on one side of `->` flips neither form.
2. **Stale twins.** The premise was also stated or relied on in ADR-198's Status
   block, §Alternatives, and the rotation-procedure label. It was in ADR-218's
   References ("#8124 deferral", "stale premise, owned by #8124") and in
   inngest.tf's "migration tracked at #4273" line. None of them had been touched.
   The sweep was keyed on the sentence the brief quoted, not on the subject
   (the provider's existence).

## Solution

Review commit fdaaeaedae:

- Rewrote "Why decline" as a per-plan-action list: destroy, replace, drift,
  create, and in-place change to another attribute. Added the data-source path
  through a consuming argument.
- Split "Would flip": the Sensitive release flips both forms. A chokepoint
  flips a form only if it masks every plan-text line of that form (corrected at
  fix round 3; the first split claimed `->` alone flips the managed resource).
- Added a Status amendment, `related_adrs += ADR-218`, a superseded marker under
  §Alternatives, and a "false when written" clause in the italic note.
- Updated ADR-218's References. inngest.tf now gates migration on #13341 and
  restores the version anchor.
- Cited the 2021-06-23 first release and the `d5ef709b47` adoption commit instead
  of asserting either.
- At the fix round, marked the rotation-procedure label in place. The first
  commit had only reinterpreted it in the addendum's "What stays" paragraph.

## Key Insight

An amendment that corrects a premise is a **subject sweep**, not a sentence edit.
Before writing, grep the premise's noun (here: the provider, `logtail`, the
deferring issue number) across the ADR, its sibling ADRs and the code comments.
Then mark each peer block that states or depends on the premise: Status, the
Alternatives entry, procedure labels, the sibling ADR's Consequences and
References.

Separately, a claim of the form "Terraform prints X" is a claim per plan action.
Enumerate create, update (this attribute and another), replace, destroy, drift
and the data-source read, and check each against the provider schema
(`Computed`/`Sensitive`). A single sentence covering "destroy, replace or
in-place" is three claims, and one of them was false.

## Session Errors

1. **iac-plan-write-guard blocked the first plan write on "out-of-band" wording.** Recovery: iac-routing-ack comment (no provisioning step prescribed). **Prevention:** none needed. The guard worked as designed and its ack path is documented.
2. **deepen-plan PAT gate flagged a `var.`-prefixed Better Stack token name.** Recovery: reworded. **Prevention:** none needed (true-positive shape, cheap reword).
3. **soleur:plan push step not run.** Recovery: the parent pushed after work. **Prevention:** expected. The planning subagent is told not to push.
4. **The local affected gate exited rc=1, `reason=failed-before-budget`; last suite started was `.github/scripts/test/run-all.sh`.** Recovery: ran `run-registered-suites.sh` directly (207/211), then re-ran the gate. The re-run ended rc=1 with every red attributed: two reproduce on `origin/main` (#13363 filed, #12853 commented), one passes alone, and the KB-reading suite cut off at drain passed 32/32 alone. **Prevention:** cause not measured. #12728 (a sibling worktree's full run SIGTERM-kills in-flight suites) is a candidate, not a finding. Re-run the gate with no sibling full run active before attributing it.
5. **Infra shard reds: #13329, #13335, a cf-account-migrate-job load timeout, and the luks-monitor-install 360s bound.** Recovery: attributed to existing issues, and filed #13349 for the luks bound. **Prevention:** already tracked.
6. **A jq read of a seat's transcript failed ("Cannot iterate over null") because the seat's last block was a paused tool_use.** Recovery: resumed the seat with SendMessage. **Prevention:** before parsing a seat's output, check that its last block is text. A paused seat is not finished.
7. **emit-review-trailer.sh rejected a free-text `--risk-tier` (rc 2).** Recovery: passed `none`. **Prevention:** none needed. The script names the allowed values.
8. **Re-ran AC6 with a two-dot `git diff origin/main`, which pulled main's own `.tf` commits into the check and printed a false violation.** Recovery: re-ran against `git merge-base origin/main HEAD`. **Prevention:** copy the AC's command verbatim. The plan's form was three-dot `origin/main...HEAD`.
9. **The addendum asserted per-action plan-text leak surfaces without checking each action.** Recovery: per-action rewrite at review (above). **Prevention:** architecture skill Sharp Edge added in this PR. For a "prints X" claim, enumerate the plan actions and check each against the provider schema.
10. **The premise correction swept the quoted sentence, not its subject. Five peer sites stayed stale.** Recovery: subject sweep at review (above). **Prevention:** the same architecture Sharp Edge covers it: before writing a correcting addendum, grep the premise's noun across the ADR, its sibling ADRs and the code comments.
11. **The betterstack suite ran past the 120s foreground Bash timeout and was moved to the background.** Recovery: waited for its completion notification, then read the logged `RC=0` and the 110/110 line. **Prevention:** one-off. Long suites go to the background with an `RC=` line.
12. **A correction of an unmeasured claim was itself unmeasured, twice.** Fix round 1 replaced "flips both forms" with "flips only the managed resource", and round 3's first rewrite described the destroy line without its `-> null`. Recovery: the ship advisor caught the first, and a Terraform 1.17.2 render with `terraform_data`/`data.external` caught the second. **Prevention:** the architecture Sharp Edge's per-form rule applies to the correcting sentence too: render the plan before writing the line shape.
13. **The PR body's own merge-procedure note quoted the closing keyword it warned about.** Recovery: the git-history seat caught it, the line was reworded, and `closingIssuesReferences` went back to `[8124]`. **Prevention:** run `auto-close-scan.sh` on every PR body edit, not only the first, and name the issue in prose without a keyword next to it.

## Tags

category: workflow-issues
module: knowledge-base/engineering/architecture/decisions
