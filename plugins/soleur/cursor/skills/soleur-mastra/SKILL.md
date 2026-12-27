---
name: soleur-mastra
description: "This skill should be used when working on a Mastra (TypeScript AI agent framework) project: agents, tools, workflows, memory, and testing agents with evals."
---

On Cursor, do not call the Skill tool, the Task tool, `run_subagent`, or AwaitShell, and do not expand `CLAUDE_PLUGIN_ROOT`. If the canonical file tells you to call those tools, stop. Slice 1 does not run hooks, does not classify the session as cursor, and does not block a commit.

Read `skills/mastra/SKILL.md`, relative to the plugin root.
