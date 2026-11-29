---
title: "A CLI Hint on Stderr Can Switch Off Your Script's Branches"
type: spoke
publish_date: ""
channels:
status: draft
issue_reference: "#13130"
---

<!--
NOT SCHEDULED. Intended channels when published: x, bluesky, discord.
The empty channel list above is what keeps this file from being posted. A draft that declares any
channel is picked up and dated by the next daily publisher run, whatever its publish date says.
To hold the file with channels filled in, park it. To publish, set status, date and channels in ONE edit.
The second Bluesky post is in its own section, because the publisher cuts the whole Bluesky section to
one 300-character post. Post it by script as a reply after the first one is live.
Before publishing: re-check the latest gh release, and run an open-PR view with and without the agent
environment variables. If the hint is gone or has an off switch, say so or drop the post.
Keep at least 48 hours from the #13053 thread. Not after about 2026-12-12.
-->

## X/Twitter Thread

**Tweet 1 (Hook):**
Does your script capture gh output with 2>&1? Check it.

When gh detects an AI agent, `gh pr view` on an open PR prints an 8-line hint to stderr, before the real output, and exits 0.

A captured state now starts with "hint:", not "OPEN".

**Tweet 2 (The failure):**
2/ gh reports no error. Exact comparisons just stop matching.

In our merge poll, every branch that matched on OPEN stopped firing. The merged/closed exit still worked and the heartbeats kept printing.

The hint is in gh 2.105.0 and 2.106.0, not in 2.104.0.

**Tweet 3 (The fix):**
3/ Read stdout only. Send stderr to a file and open it only when the command fails.

We looked for a documented off switch and we found none. Hiding the agent variables from that one call does stop the hint.

https://github.com/jikig-ai/soleur/pull/13112

---

## Bluesky

Do your scripts capture gh output with 2>&1? When gh detects an AI agent, `gh pr view` on an open PR prints an 8-line hint to stderr, before the real output, and exits 0. The hint lands in the value you compare, so exact matches fail with no error from gh. (gh 2.105.0 and 2.106.0)

---

## Bluesky Reply

The fix for the gh stderr hint: read stdout only. Send stderr to a file and open it only when the command fails. We looked for a documented off switch and we found none. Hiding the agent variables does stop it.

https://github.com/jikig-ai/soleur/pull/13112

---

## Discord

**PSA: a gh hint on stderr can switch off your script's branches**

If a script captures `gh` output with `2>&1` and runs where gh detects an AI agent (an agent's shell, or an environment gh takes for one, such as Replit), check it.

**What happens:** gh decides from environment variables that an agent is calling it, and some commands then print a "use this instead of polling" hint to stderr. The exit code stays 0. For `gh pr view`, `gh run view` and `gh run watch` the hint comes before the real output; for `gh api` and `gh pr create` it comes after. With `2>&1`, the hint becomes part of the value you compare. gh reports no error, and exact comparisons stop matching while the PR is open. In our merge poll, every branch that matched on OPEN stopped firing while the heartbeats kept printing.

**Which commands:** `gh pr view` (open PR), `gh pr create`, `gh run view` and `gh run watch` (unfinished run on a PR's branch), and a `gh api` GET on `/pulls/N` or below (any PR state). github.com only.

**Which versions:** the code is in 2.105.0 and 2.106.0 and not in 2.104.0. We ran 2.106.0. `gh pr create` and `gh run watch` we read in the source and did not run.

**The fix:** read stdout only, send stderr to a file, and open that file only when the command fails.

**Off switch:** we tried 8 environment variables and 5 config keys and we found none documented. Hiding the agent variables does stop it: `env -u CLAUDECODE -u AI_AGENT gh pr view 123` printed no hint in our shell.

The change we made: https://github.com/jikig-ai/soleur/pull/13112
