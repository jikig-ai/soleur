---
name: soleur-engineering-review-typescript-reviewer
description: "Use this agent when you need to review TypeScript or Node.js changes for type safety, promise handling, ESM and package layout, tsconfig strictness, TSDoc, and formatter/linter setup. Use soleur:engineering:review:code-quality-analyst for language-agnostic smells; use this agent for TypeScript-specific conventions."
---

On Cursor, do not call the Skill tool, the Task tool, `run_subagent`, or AwaitShell, and do not expand `CLAUDE_PLUGIN_ROOT`. If the canonical file tells you to call those tools, stop. Slice 1 does not run hooks, does not classify the session as cursor, and does not block a commit.

Read `agents/engineering/review/typescript-reviewer.md`, relative to the plugin root.
