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
channel is picked up by the next daily publisher run, which replaces its publish date.
To hold the file with channels filled in, park it. To publish, set status, date and channels in ONE edit
(`status: scheduled` with no channels passes CI, posts nothing, and is marked stale the next day).
The second Bluesky post is in its own section, because the publisher cuts the whole Bluesky section to
one 300-character post. Post it by script as a reply after the first one is live;
the reply needs post 1's uri and cid, which the publisher output and the public feed both carry.
Before publishing: re-check the latest gh release, and run an open-PR view with and without the agent
environment variables. If the hint is gone or has an off switch, say so or drop the post.
Keep at least 48 hours from the #13053 thread. The brief's window is merge of #13112
(2026-11-28) + 5 days, so 2026-12-03, and not after about 2026-12-12 at the latest.
-->

## X/Twitter Thread

**Tweet 1 (Hook):**
If your script captures GitHub CLI (gh) output with 2>&1, check it.

When gh detects an AI agent, gh pr view on an open PR prints an 8-line hint to stderr, before the real output, and exits 0.

A captured state now starts with "hint:", not "OPEN".

**Tweet 2 (The failure):**
2/ gh reports no error. Exact comparisons stop matching.

In our script that waits for a PR to merge, every if-test comparing gh's answer to OPEN failed. The merged/closed exit still worked and status lines kept printing.

The hint is in gh 2.105.0 and 2.106.0, not in 2.104.0.

**Tweet 3 (The fix):**
3/ Read stdout only. Send stderr to a file and open it when the command fails.

We looked for a documented off switch and we found none. Hiding the agent variables from that one call does stop the hint.

The change we made: https://github.com/jikig-ai/soleur/pull/13112

---

## Bluesky

If you capture GitHub CLI (gh) output with 2>&1, check it. When gh detects an AI agent, gh pr view on an open PR prints an 8-line hint to stderr, before the real output, and exits 0. The hint lands in the value you compare, so exact matches fail with no error from gh. (gh 2.105.0 and 2.106.0)

---

## Bluesky Reply

The fix for the gh stderr hint: read stdout only. Send stderr to a file and open it when the command fails. We looked for a documented off switch and we found none. Hiding the agent variables from that one call does stop it.

The change we made: https://github.com/jikig-ai/soleur/pull/13112

---

## Discord

**PSA: a gh hint on stderr can switch off your script's branches**

If a script captures GitHub CLI (`gh`) output with `2>&1` and runs where gh detects an AI agent (an agent's shell, or an environment gh takes for one, such as Replit), check it.

**What happens:** gh decides from environment variables that an agent is calling it, and some commands then print a "use this instead of polling" hint to stderr. The exit code stays 0. For `gh pr view`, `gh run view` and `gh run watch` the hint comes before the real output; for `gh api` and `gh pr create` it comes after. With `2>&1`, the hint becomes part of the value you compare. gh reports no error, and exact comparisons stop matching. In our script that waits for a PR to merge, every if-test comparing gh's answer to OPEN failed while its status lines kept printing.

**Which commands:** `gh pr view` (open PR), `gh pr create`, `gh run view` and `gh run watch` (unfinished run on a PR's branch), and a `gh api` GET on `/pulls/N` or below (any PR state). github.com only.

**Which versions:** the code is in 2.105.0 and 2.106.0 and not in 2.104.0. We ran 2.106.0. `gh pr create` and `gh run watch` we read in the source and did not run.

**The fix:** read stdout only, send stderr to a temp file (`mktemp`), and open that file when the command fails. gh prints login warnings to stderr too, even when the command succeeds, so do not throw the file away unread.

**Off switch:** we tried 8 environment variables and 5 config keys and none silenced it. We looked for a documented off switch and we found none. Hiding the agent variables from one call does stop it: `env -u CLAUDECODE -u AI_AGENT gh pr view <open PR>` printed no hint in our shell.

The change we made: https://github.com/jikig-ai/soleur/pull/13112
