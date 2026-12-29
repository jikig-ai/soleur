# Tier B: Subagent Fan-Out Protocol

Independent subagents that execute in parallel without peer-to-peer communication. (fire-and-gather, moderate cost)

## Step B1: Offer subagent fan-out

"I found N independent tasks that could run in parallel via subagents.
This uses more tokens but completes faster. Run in parallel?"

- If No: fall through to Tier C
- If Yes: continue to Step B2

## Step B2: Group and spawn subagents

Group independent tasks into clusters (max 5 groups). Each group gets one Task
general-purpose agent. Minimize same-file assignments across groups — if two tasks
edit the same file (especially CSS with `@layer` blocks), assign them to the same
group to avoid placement conflicts. Spawn all groups in parallel using a single
message with multiple Task tool calls:

```text
Task general-purpose: "You are executing part of a work plan.

BRANCH: [current branch name]
WORKING DIRECTORY: [current working directory path]

YOUR TASKS:
[Task descriptions and relevant plan sections for this group]

REFERENCED FILES:
[List files this group needs to read or modify]

STACK SKILLS:
[The plan's ## Stack Skills bullets that name a skill in plan-community-discovery.md's Step 0 table, e.g. soleur:typescript-node — Read each SKILL.md before editing; omit when the plan has none]

INSTRUCTIONS:
- Read referenced files before modifying them
- Follow existing codebase patterns and conventions
- Write tests for new functionality
- Run tests relevant to your changes. If you create or edit a `*.test.sh` or a `tests/scripts/lib/*` file, ALSO run the repo-global ratchets no file-selected run can see: `plugins/soleur/test/fixture-relative-assert.test.sh`, `scripts/guard-vacuity-floor.test.sh`, `scripts/lint-trap-tempfile-ownership.test.sh`, `tests/scripts/test-plan-gate-preamble.sh`, and `scripts/markdown-lint.test.sh` (not registered in `scripts/test-all.sh`, so `--affected` never runs it; its M7 counts any file that names the linter in command position, #13707) (#8189: four agents each shipped a green own-suite and 15 ratchet sites + 3 red ratchets between them)
- For EVERY file you edit, also run each suite that `git grep -l <basename>` returns, not only the suites you wrote (#9098: a new alert moved a sibling battery's exact-count anchors in the same .tf file, and CI went red)
- Do NOT commit -- the lead will commit after reviewing all work
- Do NOT modify files outside your assigned scope
- Do NOT run package manager install commands (bun install, npm install) that create lockfiles
- If any task involves UI copy from an approved copy document, include the FULL VERBATIM text in the task description -- never summarize or paraphrase CMO-approved copy
- If a task asks for research or a research document, its description carries numbered COVERAGE QUESTIONS and no length target: answer every question, and end the report with a "## Coverage" list per research deliverable ("<n>. answered — <where>" or "<n>. not found — <where you looked>")
- Report back: what you completed, files modified, any issues encountered"
```

A research task that reaches this template without coverage questions (an older plan, a one-shot slice) gets them written by the lead before spawning, never a length target in their place.

**A brief written by hand (a review-fix round, a one-shot slice) still owes this template's INSTRUCTIONS block verbatim**, and a slice that WRITES records describing a pipeline step (an enrolment, a tracker, a close) must run after that step, not before it. **Why:** #8708 — four ad-hoc briefs omitted the ratchet line and 13 unguarded fixture sites reached the tree; a records slice wrote "enrolled on #6122" before the enrolment ran, and two review seats flagged it.

## Step B3: Collect results and integrate

Wait for all subagents to complete. Then:

- Review each subagent's report for completeness and issues
- If any subagent failed or reported issues: complete those tasks
  sequentially using the task loop below
- For each research deliverable, check its Coverage list against the task's questions
  before committing the batch (re-brief once, then carry gaps as open questions —
  [research-brief-coverage.md](../../plan/references/research-brief-coverage.md))
- Run the touched-file suites to verify integration across all parallel work — **full suite instead if the project has no CI-enforced full-suite gate on the merge branch; see **Full-suite fallback** in `work/SKILL.md` Phase 2 §9, and take that branch when in doubt**
- If tests pass: create an incremental commit for the parallel batch
- If tests fail: fix integration issues, then commit
- Update TaskList to mark all completed tasks

Then proceed to the remaining dependent tasks (if any) using the sequential loop,
or skip directly to Phase 3 if all tasks are done.

- **A fan-out or delegate prompt must carry the foreground clause.**
  The clause, and the lead's bounded deadline, live in one place: the "Fix agents obey the same rule as seats: finish in the foreground." bullet of [risk-tier-and-fix-rounds.md](../../review/references/risk-tier-and-fix-rounds.md).
  Copy the clause from there into the SPAWN prompt verbatim; do not restate it here.
  The prompt also says that the agent's final message is its report.
  An agent that starts a suite in the background and ends its turn on "waiting for my watcher" leaves uncommitted work and no report, and nothing resumes it.
  When a delegate does stop that way, check `git status`/`git log` first and resume it with `SendMessage` asking for a foreground run. **Why:** #11542 — three delegates and review seats stopped on interim status lines; one left three files uncommitted. See `knowledge-base/project/learnings/2026-10-30-the-required-set-check-passed-review-with-no-p1-and-its-own-fixes-needed-two-more-rounds.md`.
