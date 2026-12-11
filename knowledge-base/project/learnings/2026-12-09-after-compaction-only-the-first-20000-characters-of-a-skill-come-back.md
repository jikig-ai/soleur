---
title: After a compaction only the first 20,000 characters of each big skill come back
date: 2026-12-09
category: workflow-patterns
module: plugins/soleur/skills/ship, plugins/soleur/skills/review, plugins/soleur/skills/work, plugins/soleur/skills/preflight
tags: [compaction, skill-body, one-shot]
issues: ["#13707", "#13818"]
---

# Learning: after a compaction, a big skill comes back as its first 20,000 characters

This note records a problem. It does not fix it. Learnings are read at plan time, not in the minutes
after a compaction, so this file cannot be the remedy. The fix vehicle is the phase-sliced skill bodies
proposal (`13751-06-new-component-phase-sliced-skill-bodies-and-run-health-checkpoints`), tracked in
#13818. The related proposals `fix-round-slim-entry` and `nc-review-fix-round-thin-entry`
describe the same compaction pressure. The byte-headroom pressure on these bodies is tracked by #12852.

## What happened

Session dda895b2 (PR #13707) compacted 8 times, each automatically at about 367-423k tokens. The
`compact_boundary` entries sit at transcript lines 1408, 2728, 3774, 6315, 9175, 10373, 12696 and 15402.
After each one, the `invoked_skills` attachment re-injected every large lifecycle skill cut to exactly
20,000 characters (lines 1415, 2738, 3788, 6330, 9186, 10386, 12708 and 15415). Smaller skills (compound,
qa, go) came back whole through `reloadTexts`.

Sizes on origin/main `5cdaf6959a`, measured with `wc -c` (bytes): work 358,854, review 475,920, ship
273,868, preflight 120,531. Each is more than 5 times the cutoff, so most of each body is absent after a
compaction.

Four of the eight compactions followed a load of at least 120 KB within about 55 lines: work at line 1353
then 1408; review at 2704 then 2728, with the highest preTokens, 422,762; ship at 9243 then 10373, 12
minutes after the previous compaction; preflight at 12682 then 12696. Two more followed bursts of
review-seat notifications.

The concrete harm: ship's step-4a rule ("Before 4a edits any file ... disarm") sits about 234,000
characters into `ship/SKILL.md`. When a red check arrived after the compaction at line 15402, the agent
held only the head of ship and the poll output, and it edited before disarming.

## The rule

1. After a compaction, any skill body over 20,000 characters is present only up to that offset. What
   comes back is the head of the skill, not the phase in progress.
2. Before acting in a phase of ship, review or work after a compaction, grep that phase's heading and
   re-read the whole section, not only its bash fence.
3. A rule that must hold at a moment the agent learns about from script output (a red check, a refusal)
   belongs in that output line as well as in the prose. Put the action in the event text. PR #13813's
   `shard_red` line, which now names the disarm, is the instance.

## Prevention

Rules in skill bodies are written on the assumption that the body stays in context. It does not. For a
rule tied to an event, change the script that reports the event so its output names the action. For a
rule tied to a phase, the durable fix is to load phases separately, which is the phase-sliced proposal
above.
