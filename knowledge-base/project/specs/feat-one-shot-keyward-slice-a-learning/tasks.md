# Tasks: feat-one-shot-keyward-slice-a-learning

Plan: `knowledge-base/project/plans/2026-12-08-docs-keyward-slice-a-learning-plan.md`
Decisions: `knowledge-base/project/specs/feat-one-shot-keyward-slice-a-learning/decision-challenges.md`

## 1. Setup

- [x] 1.1 Confirm the branch base is `origin/main` (`64860a3213` or later) and that draft PR #13720 is this branch's PR.

## 2. Core Implementation

- [x] 2.1 Run `soleur:compound --headless` with the three lessons and the plan's Research Insights evidence.
  - [x] 2.1.1 Lesson 1. Cover the three-step diagnosis order (main's own run, then the in-flight ledger warning, then the test subject matched to a migration name). Name `plugins/soleur/scripts/check-red-on-main.sh` as step 1, plus the 2026-12-03 caveat to compare the failing assertion (main's run 47881391382 vs PR #13622's run 47886109595). Cite the `merging clears it` warning line. Explain why ADR-061's in-flight tolerance does not cover behaviour tests (CTO Item B wording). Add the "recurrence of" link to the 2026-07-03 learning, and links to 2026-05-21 and 2026-12-03.
  - [x] 2.1.2 Lesson 2. Frame it as a recurrence of 2026-10-06 item 3 (the contiguous-assignment rule) and add only what that learning lacks. Add a fenced bash example of the accepted floor shape: bound directly above, multi-line `if`, standalone `fi` at the same indent. Add the six disqualifiers, cite `build_mutant()`, and link the 2026-10-06 prefixed-assignment learning. State only the measured CONSTRUCTION outcome for a one-line `if`.
  - [x] 2.1.3 Lesson 3. Write the timeline (last ping no later than about 06:29:06, from Better Stack's documented period + grace rule), name both emitter sites (`ci-deploy.sh` and `web-platform-release.yml`), and use the CTO Item A wording (superseded at review by decision-challenges Addendum D1–D3: "correlated with a missed `inngest_prd` heartbeat"). Add the rule: re-run once after the mirror issue closes, never for a flag flip. Link the `inngest-server.md` runbook sections.
  - [x] 2.1.4 Add cross-links to the 2026-09-23, 2026-12-04 and 2026-12-07 sibling learnings. Add a note that #13670 and #13712 are context only and untouched.
  - [x] 2.1.5 Decline any `AGENTS.md`, skill or glossary edit that compound proposes, and disposition it as `file-tracked`.

## 3. Testing

- [x] 3.1 Run AC1–AC8 from the plan against the new learning (`F=$(git diff --name-only --diff-filter=A origin/main...HEAD -- knowledge-base/project/learnings/)`).
- [x] 3.2 Run `npx markdownlint-cli2 "$F"`.

## 4. Ship

- [ ] 4.1 Run `soleur:ship` on draft PR #13720. Reference #13620 with `Ref`, never `Closes`, and leave #13670 and #13712 out.
- [ ] 4.2 Run AC9: the PR's closing references exclude #13620, #13670 and #13712.
