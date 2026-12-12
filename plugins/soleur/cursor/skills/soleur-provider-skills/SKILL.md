---
name: soleur-provider-skills
description: "This skill should be used when working with official third-party cloud provider platforms (Cloudflare, AWS) via synced read-only skills."
---

On Cursor, do not call the Skill tool, the Task tool, `run_subagent`, or AwaitShell, and do not expand `CLAUDE_PLUGIN_ROOT`. If the canonical file tells you to call those tools, stop. Slice 1 does not run hooks, does not classify the session as cursor, and does not block a commit.

Read `skills/provider-skills/SKILL.md`, relative to the plugin root.
