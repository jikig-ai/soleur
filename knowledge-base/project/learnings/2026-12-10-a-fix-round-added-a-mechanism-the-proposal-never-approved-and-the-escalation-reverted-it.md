---
title: A fix round added a mechanism the proposal never approved, and the escalation reverted it
date: 2026-12-10
category: workflow-issues
module: review
tags: [review, fix-round, adr-267, scope, escalation, denylist, mutation-testing]
pr: 13916
issues: [13919, 9294]
---

# Learning: a fix round is not a place to add a mechanism

## Problem

PR #13916 implemented two approved retrospective proposals (a conditional
ratchet-lane member, and a derived `seats=` token for the Review-Evidence
comment). During review fix round 2, a finding about the second-pass count check
was "fixed" by adding a new producer mode, `emit-review-trailer.sh --supersede`,
plus a rewritten "Second pass" step in `review-evidence-comment.md`. Neither
proposal asked for it.

The verification pass then found three P2s in that new mode. Fixing them landed
after the verification pass, so ADR-267 item 4 forced an escalation: the full
class panel over the cumulative fix diff (8 seats). The escalation returned
0 P1 and about 10 P2s on `--supersede` alone — no idempotence, a bare `full`
written with no counts (which lifts ship's degraded block), a plain-path skip
that returns rc 0 while this pass's coverage differs, `review/SKILL.md` still
saying "supersede by hand", the `ci-red-reduced-eligible.sh` anchor re-based by a
supersede, a stacked-branch inherited trailer read as the PR's own. The CTO
ruled the mechanism out of scope and it was reverted; the design moved to #13919.

Cost: one escalation panel (8 seats), a delta panel (3 seats), four single-seat
delta reads, and roughly three extra CI cycles — for a mechanism that shipped
nowhere.

## Solution

- Revert the mechanism to main's behaviour; keep the in-scope fixes from the
  same rounds (the octal/overflow count gate, the fence's `missing=` bounding,
  the bash-3.2-safe lowercase).
- Document the remaining limitation in one sentence where the reader meets it
  (a second pass whose HEAD trailer carries an earlier pass's N posts honest
  `coverage=` and expects `bad: count`), with the tracker link.
- Route the design to the tracker with every consumer the escalation named
  (ship's evidence re-read, `completion-floor.sh`, `ci-red-reduced-eligible.sh`).

## Key Insight

A finding whose honest fix needs a NEW flag, mode, state carrier or producer is
a scope question, not a fix. Fix rounds are reviewed by targeted seats over a
narrow range; a new merge-gate attestation mode has consumers far outside that
range, and the only review that reads them is the full panel — which a fix round
does not run until it escalates. Ask the CTO "in scope, or tracker?" before
writing the mechanism, and default to documenting the limitation.

Second, smaller insight (already covered by
`2026-11-09-a-fix-round-closes-the-instance-the-reviewer-named-and-leaves-its-sibling-arms.md`
and `2026-12-08-a-wiring-test-that-reads-text-is-beaten-by-every-spelling-the-parser-accepts.md`):
a self-test of a denylist regex must carry one positive row per alternation arm,
proven by an arm-removal mutant per arm, in the FIRST fix. Adding arms
piecemeal produced four consecutive delta rounds, one of which regressed a
spelling (`${1,,}`) the previous regex had caught.

## Session Errors

1. **CI `test-bun` red on the harness-parity census** — review-evidence-comment.md named lens agents by bare leaf. Recovery: full registry ids (d72bf22b76). **Prevention:** run `bun test plugins/soleur/test/harness-parity-tree.test.ts` whenever a reference names an agent.
2. **Round-2 brief gave a reversed remedy wording** — a seat caught it (AN2-1). Recovery: 245a5cdbcb. **Prevention:** quote remedy text from the script's stderr, never paraphrase it into a brief.
3. **PreToolUse hook blocked `gh pr comment` with an unpushed commit** — Recovery: prepush-secret-scan, push, then comment. **Prevention:** already hook-enforced; push before posting evidence.
4. **seat-liveness marked returned seats `crash`** — seats never heartbeat. Recovery: `sweep --exited true`. **Prevention:** folded into #13919 (seat heartbeat or exited-on-return marking).
5. **format-lint-gate linter=FAIL** — eslint absent in apps/web-platform node_modules (environmental). Recovery: disclosed. **Prevention:** none locally; CI runs the linter.
6. **Fix agents edited with python instead of the Edit tool** — Recovery: disclosed; suites green. **Prevention:** brief fix agents "Edit tool after Read" explicitly (done in later briefs).
7. **A new mechanism added in a fix round forced an ADR-267 escalation and was reverted** — the core of this learning. **Prevention:** bullet routed to `review/references/risk-tier-and-fix-rounds.md`: a fix that needs a new flag/mode/producer goes to the CTO for a scope ruling before it is written.
8. **review-scan-gate `refuse unscannable=1` at load average 26.8** — a per-file timeout under host contention. Recovery: re-run returned `ok` with `unscannable=0`. **Prevention:** the gate's refuse is the designed answer; re-run when idle, never treat `refuse` as clean.
9. **Denylist self-test grew one arm per delta round (4 rounds), one regressed `${1,,}`** — Recovery: one positive row per arm, arm-removal mutant per arm (4a96c34af7, 39d92e4826). **Prevention:** see Key Insight; covered by the two learnings it cites.
10. **Mutant driver `sed` with `#` delimiters failed (`unknown option to s`)** — Recovery: python literal replacement scoped to the regex line. **Prevention:** drive literal-string mutants with python `str.replace`, never sed, when the pattern holds regex metacharacters.

## Tags
category: workflow-issues
module: review
