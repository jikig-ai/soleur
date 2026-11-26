---
name: soleur-engineering-review-typescript-reviewer
description: "Use this agent when you need to review TypeScript or Node.js changes for type safety, promise handling, ESM and package layout, tsconfig strictness, TSDoc, and formatter/linter setup. Use soleur-engineering-review-code-quality-analyst for language-agnostic smells; use this agent for TypeScript-specific conventions."
model: inherit
---

Read and follow the instructions in ${GROK_PLUGIN_ROOT}/agents/engineering/review/typescript-reviewer.md.

In that file, a multi-segment `soleur:<domain>:<name>` id names an agent: spawn it with spawn_subagent using the id with its colons replaced by hyphens. A one-segment `soleur:<name>` names a skill: Read `${GROK_PLUGIN_ROOT}/skills/<name>/SKILL.md`.
