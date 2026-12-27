---
title: A recorded read proved less than my verification said it did
date: 2026-12-04
category: workflow-issues
module: bastion-host
tags: [bastion, verification, evidence, heartbeat, kernel-marker, skill-body-budget, merge-queue]
related_pr: 13560
---

# Learning: a recorded read proved less than my verification said it did

## Problem

PR #13560 verified task 5.5 of the bastion kernel-marker plan after replace run 47296484060
(server 178730068 destroyed, 178955730 created, READY 09:19:54Z). No prd secret could be read, so
5.5 rested on two reads a sibling session had recorded (#13540, commit 7add11fdb7):

- `arm-heartbeats.sh --status` at 09:21 UTC: `paused=false status=up period=60 grace=1200`
- `host-state.sh` at 09:25:17 UTC: `bastion fresh observed age_hours=0 uptime_s=76`

The first #12867 comment and the 5.5 tick claimed more than those reads carry. The four-seat
review panel found three overstatements:

1. **`uptime_s` was treated as read-time.** The marker samples `/proc/uptime` when it posts
   (`apps/web-platform/infra/bastion-kernel-marker.sh`), and `host-state.sh` prints no row
   timestamp. So 76 s dates the boot to about 09:18, not 09:24. The verdict held (only the new
   host can have that uptime), but the stated reasoning was wrong.
2. **The status read cannot tell the two hosts apart.** The old host's last beat was about
   09:18:49Z. With period 60 and grace 1,200 s the monitor cannot go `down` before about 09:39,
   so a 09:21 read is `up` whether or not the new host ever beats.
3. **A 4 B headroom gap was given a cause nobody measured.** The comment said the gap between
   the fixture render (26,508 B) and #13376's real render (26,512 B) was "how the minted URL
   compresses". `bastion.test.sh` generates a new host key per run; four runs at one commit
   stored 26,504 to 26,516 B. The gap is noise inside that spread.

## Solution

- The CTO agent ruled (R7, option A) that 5.5 stays ticked on evidence that needs no secret.
  Run 47296484060's strict boot trail shows the new host's own first beat: cloud-init's
  `heartbeat_timer` stage exits 1 on failure before `fresh_boot_ready`, and a failed first beat
  emits a `heartbeat_first_beat` warning that the trail reader would list. The real job's trail
  has exactly four events (runcmd_start, egress_load, cloud_init_complete, fresh_boot_ready). The
  six `heartbeat_first_beat` hits in the log are all rehearsal assertions.
- The 5.5 citation was rewritten and a correction was posted as a new comment on #12867
  (issuecomment-7416977623), leaving the original intact.
- Headroom of record is #13376's real render: 6,256 B.

## Key Insight

Before citing a recorded read as evidence, ask two questions about it:

- **When was each field sampled?** A row's read time and its fields' sample times differ
  whenever the producer posts and the reader lists. `uptime_s`, `age_hours` and any counter
  belong to the post, not to the read.
- **Would the read look the same if the claim were false?** A liveness read inside the grace
  window of the thing being replaced is `up` either way. Find the evidence that differs between
  the two worlds (here, the absence of a first-beat warning in a trail that would list it).

And a byte gap between two renders is noise until the run-to-run spread is measured.

## PR #13536's tail (captured here per the operator's brief)

- **guards-ruleset failed on `lint-skill-body-budget`.** `5fce72914d` grew
  `plugins/soleur/skills/ship/SKILL.md` from 273,882 B to 274,049 B, 94 B over the 273,955 B
  ceiling read at its merge base `85af3093c6`. CI caught it at `98ed1a68f5`; `9e6d12af78` trimmed
  it to 273,887 B. The lint is wired in `lefthook.yml` pre-commit (`skill-body-budget-lint`, glob
  `plugins/soleur/skills/*/SKILL.md`), so it should have refused `5fce72914d`; why it did not was
  not measured (that commit was made in another session). The operator's lesson stands: run
  `python3 scripts/lint-skill-body-budget.py --base origin/main` before pushing any lifecycle
  SKILL.md edit, because a later review fix-round can regrow a file an earlier round trimmed.
  The headroom warning is tracked in #12852. Related:
  [2026-09-23 compressing prose to fit a byte ceiling](2026-09-23-compressing-prose-to-fit-a-byte-ceiling-dropped-the-conditions-that-made-it-correct.md).
- **Runner under-assignment (#13555, closed) slowed the merge queue.** The metrics and monitor
  for this class are in
  [2026-09-22 actions-queue under-assignment](2026-09-22-actions-queue-under-assignment-metrics-and-monitor.md);
  nothing new to add beyond the recurrence.

## Session Errors

1. **The 5.5 tick and #12867 comment treated `uptime_s` as sampled at read time.** Recovery:
   review finding; citation rewritten, correction comment posted. **Prevention:** before citing a
   field from a listed row, read the producer to find when it samples that field (#13562 now
   carries this for runbook step 4).
2. **The 09:21 status read was cited as proof the new host beats.** Recovery: CTO ruling R7;
   first-beat evidence from the run's boot trail. **Prevention:** for every liveness read, write
   down what it would show if the claim were false; if the same, it is not evidence.
3. **The 4 B headroom gap was attributed to compression, twice reworded, never measured.**
   Recovery: four reruns measured a 12 B spread. **Prevention:** measure run-to-run spread before
   explaining a small delta between two renders.
4. **The ledger's `Hetzner Primary IPv4 (bastion)` row was not updated, though the 2026-12-02
   replace set that precedent in the same commit as the CPX12 row.** Recovery: pattern seat;
   row amended. **Prevention:** for a replace, `git log -S` the previous replace's ledger note
   and update every row that commit touched.
5. **MD034 bare URL in the archived tasks.md, plus MD012/MD034 in two session artifacts.**
   Recovery: wrapped/removed. **Prevention:** run markdownlint on every changed file, including
   `knowledge-base/project/` paths that `.markdownlintignore` exempts from the hook.
6. **The affected-tests gate was refused (rc=4): `npm ci` for apps/web-platform was SIGKILLed
   twice under host memory pressure.** Recovery: recorded as not-a-pass; CI's required test check
   was the gate for a markdown-only diff. **Prevention:** none new; one-off host contention.
7. **`gh run view 47303262624 --log` and the job-logs API returned nothing (rc=1).** Recovery:
   measured `ship/SKILL.md` bytes from the PR's commits instead. **Prevention:** when a run's logs
   are unavailable, measure the artifact at the commit SHAs rather than citing the brief's figures.
8. **Read `gh pr view --json commits` as newest-first and briefly mis-ordered #13536's
   commits.** Recovery: `git rev-list --reverse`. **Prevention:** order commits with git, not
   with a JSON array whose order was assumed.

## Tags

category: workflow-issues
module: bastion-host
