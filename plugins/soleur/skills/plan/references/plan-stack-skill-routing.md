# Stack Skill Routing (Always Runs)

Plan Phase 1.5 reads this file on every run, before the community discovery check. It decides
which built-in Soleur stack skills the plan must load, so that work applies them in any
repository. A stack skill reaches work only through the plan's own tasks: write the task, not a
note.

**Plugin root in this file:** this file is Read, not delivered by the skill loader, so
`${CLAUDE_PLUGIN_ROOT}` below is not replaced for you. The root is the prefix of the path you
read this file from, cut at its last `/skills/`.

## AI chat and agent screens: `soleur:ai-elements`

1. Run the detector against the target repository root (the repository the plan changes):

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/skills/ai-elements/scripts/detect-ai-chat.mjs" --dir .
   ```

   It prints `AI_CHAT_SCREEN=yes reason=...` or `AI_CHAT_SCREEN=no reason=...`. `yes` means a
   package pairs React or Next.js with the AI SDK. No line at all (no `node`) counts as unknown.

2. Read the feature description yourself; the detector does not. Prescribe the skill when the
   feature builds or changes an AI chat or agent screen AND the project is React or Next.js
   (detector `yes` or unknown, `react`/`next` in a manifest, or the plan creates a new React or
   Next.js app). A detector `yes` on a feature that touches no chat or agent screen prescribes
   nothing.

3. To prescribe it, write this exact task as the first task of the plan's Implementation Phases:

   `Load skill soleur:ai-elements before writing any chat or agent UI.`

   If the plan carries a `## Stack Skills` section (one bullet per built-in stack skill), also
   add `- soleur:ai-elements` there, creating the section when other stack skills apply.

4. Record the detector line and the decision (prescribed or not, and why) in the plan's
   `## Research Insights`.

Ownership when several skills could apply: `soleur:ai-elements` owns the chat or agent screen,
`soleur:frontend-design` keeps brand and layout work around it.
