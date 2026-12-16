# Research Briefs: Coverage Questions, Not Word Counts

The contract for every brief that sends a subagent to research, investigate, survey or write
a research document. `soleur:plan`, `soleur:work` and `soleur:deepen-plan` point here.

**Why:** a plan once gave each research subagent a document length target instead of the
questions each document had to answer. The documents reached their length and left out facts
that comparable runs without the target included. A length target tells an agent when to stop
writing; only questions tell it what it has to find.

## When it applies

- Every research brief a skill sends to a subagent: plan §1 and §1.6b, work's Tier B fan-out
  and task-loop delegates, work Phase 2.5 validation runs, deepen-plan §4.
- Every research task a plan writes into tasks.md for `soleur:work` to run later. The task
  carries its questions; it never carries a length.
- Research the orchestrator does itself (no subagent, or a harness that runs roles inline).
  Its output also ends with a Coverage list and goes through the same check.

## The three rules

1. **List the coverage questions.** Name what the research feeds (a decision, a plan section,
   a document) and number the questions the output must answer.
2. **Set no length target.** No word, page, token, character, paragraph or sentence count,
   range, floor or cap on the output, and no "keep it short", "be concise", "TL;DR" or
   "one-pager". The output is as long as its answers need. An item count ("the top 5 risks")
   is not a length target. A limit on the prompt itself, or on user-facing copy such as a post
   or an email, is out of scope.
3. **Check the output against the questions before accepting it.** Accepting means merging it
   into a plan, writing it as a document, or acting on it.

## Brief template

Fill the angle-bracket slots and keep the four labelled lines.

```text
RESEARCH GOAL: <the decision or deliverable this research feeds>
COVERAGE QUESTIONS (answer every one; if you cannot, write "not found" and where you looked):
1. <a question the decision depends on>
2. <another question>
OUTPUT: <where to put it and in what shape>. No length target: as long as the answers need, no longer.
BEFORE YOU FINISH: end with a "## Coverage" section, one line per question: "<n>. answered — <where in the output>" or "<n>. not found — <where you looked>".
```

For structured output (a JSON schema instead of prose), replace the last line with the field
that carries unanswered questions, as the deepen-plan workflow does with `openQuestions`.

## Writing the questions

- Start from what the consumer must decide or produce, not from a generic category list
  ("best practices, pitfalls, performance"). A category is a topic, not a question.
- One fact per question where possible, so "answered" can be checked.
- If a comparable earlier document exists, include the questions it answered. Those are the
  facts a new run is most likely to drop.
- In plan Phase 1 no plan section exists yet: derive the questions from the Phase 0.6b
  Property List and the Phase 0.6 premise note.
- When several agents run side by side, either give each question to one agent, or judge
  coverage across the whole fan-out: a question counts as answered if any agent answered it.
  Otherwise an agent that rightly says "not found" outside its scope triggers a re-brief.

## The coverage check

Before accepting a research output:

1. Read its last `## Coverage` section. Every question number appears once, marked `answered`
   or `not found`, with a "where".
2. Spot-check each `answered — <where>`: the place it points to must hold the answer. A
   subagent's summary is a claim about its output, not proof of it.
3. Re-brief once for a missing line, an empty "where", or an answer that is not where it says.
   Resume the same agent when the harness allows it; otherwise brief a fresh agent with only
   the unanswered questions and a summary of the prior output. An honest `not found` with a
   plausible "where" is a final answer, not a reason to re-brief.
4. After the one re-brief, every remaining gap becomes `not found — agent did not answer`.
5. Carry every `not found` into the consumer's open questions. It is never dropped and never
   blocks the pipeline, headless runs included:
   - plan: an `**Open questions (research not found):**` line inside the single §1.7
     `## Research Insights` write;
   - deepen-plan: `**Open Questions:**` under the section's `### Research Insights`;
   - work: an `## Open Questions` section in the research document, and the Phase 2.5
     founder summary's remaining limitations.

In work's Tier B fan-out, a group carrying several research deliverables ends with one
Coverage list per deliverable, and the check runs before the lead commits the batch. Phase 2.5
validation rounds reuse the original questions plus one per applied recommendation; coverage
re-briefs do not count against its round cap.

## Anti-example

<!-- research-brief-anti-example:start -->
"Research the payment provider options. Write 1,500–3,500 words per document."
<!-- research-brief-anti-example:end -->

It names a topic and a length, and no question. Nothing can tell the agent, or whoever reads
the result, which facts the document had to contain.
