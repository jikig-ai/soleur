# Decision challenges — fix2-mastra-skill

## Decision Classes

| # | Class | Decision | Default taken (headless) | Why it is surfaced |
|---|-------|----------|--------------------------|--------------------|
| 1 | user-challenge | Work-time wiring is delivered by the sibling branch `fix2-typescript-node-skill-reviewer` (its `work/SKILL.md` line "load its `## Stack Skills`"); this branch edits no lifecycle SKILL.md. | Merge order typescript-node, then nextjs-react, then mastra. | The ask says a Mastra project gets the guidance "during plan and work"; on this branch alone, work reaches the skill only through the plan's `## Stack Skills` section and the skill's own description. |
| 2 | taste | The generic frontmatter-declared detector (v1) was cut for a skill-local `detect-mastra.sh` plus one Step 0 row, matching the nextjs-react branch. | Cut. | Plan review (DHH, code-simplicity, spec-flow) fired on both axes; CTO's earlier ruling favoured one generic detector. |
| 3 | taste | Plan-less `soleur:work` runs do not run the detector (work has 36 B of body headroom). | Accepted as a limitation; tracking issue to file when the GitHub token allows. | Narrows the "during work" guarantee for plan-less runs. |
