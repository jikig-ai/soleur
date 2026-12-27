---
title: A length target tells a research agent when to stop; only questions tell it what to find
date: 2026-11-30
category: workflow-patterns
module: research briefs (plan / work / deepen-plan; plugins/soleur/skills/plan/references/research-brief-coverage.md)
tags: [research, subagent, brief, coverage, lint, review, workflow]
issues: [ISSUE_PENDING]
---

# Learning: brief research subagents with coverage questions, never a length

## Problem

A plan gave each research subagent "1,500–3,500 words per document". The documents reached
their length and dropped facts that comparable runs without the target kept. No skill set the
length; nothing forbade it, and nothing checked an output against what it was for.

## Fix

One contract (`research-brief-coverage.md`): a brief lists numbered COVERAGE QUESTIONS, sets no
length target, and asks for a coverage report (a `## Coverage` list, or the deepen-plan
workflow's structured `openQuestions` field); the orchestrator checks that report before
accepting the output, re-briefs once, then carries anything unanswered as an open question.
Pointers sit where briefs are written (plan §0.8 before the §1 spawns, work before Phase 2.5,
the Tier B template, deepen-plan §4 and §4.5). `research-brief-lint.mjs` + a bun suite pin the
templates, every prose carrier, and the workflow's rendered prompt.

## What review found that the author's 14/14 battery did not

The test-design seat re-ran 23 mutations outside the battery: 21 survived. The sharpest: ONE
leading space before `OUTPUT: …1,500–3,500 words per document.` made the linter read the line as
a continuation of the last question (question lines are exempt), reinstating the exact defect at
40/40 green. A coverage-request check that matched the bare word `## Coverage` accepted
"do NOT add a ## Coverage section". Fix: continuations must be indented deeper than their
number and a label line always ends the list; the coverage check requires an instruction to END
with the list. All re-driven survivors now red.

## Session Errors

- The Edit tool wrote `  ` in a new JS regex as raw separator characters, so
  `deepen-plan.workflow.js` stopped parsing (`cq-regex-unicode-separators-escape-only`, recurred).
  The whole-file parse test added in the same PR caught it; repaired by a Python script building
  the escapes from `chr(92)`. **Prevention:** after any edit that types ` `/` `, run a
  separator scan before the suite.
- A test sliced the parse prompt with `slice("STEP 3", …)`; the schema description written in the
  same fix round said "see parse STEP 3", so the slice started there and swallowed unrelated gate
  text (`cq-assert-anchor-not-bare-token`). **Prevention:** anchor a slice on the full heading.
- `deepen-plan.workflow.js` did not parse on `main` for two months (unescaped backticks inside a
  template literal, #8412); nothing executed its parse. Pinned by a whole-file `AsyncFunction` test.
