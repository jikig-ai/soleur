---
lane: single-domain
plan: knowledge-base/project/plans/2026-12-01-test-r2-legacy-endpoint-shrink-guard-plan.md
---

# Tasks: legacy R2 endpoint shrink guard (#13199 P1)

## 1. Guard (RED first)

- [x] 1.1 Create `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` with rows M1 to M11, C1 to C3 and the live assertion; `census` returns nothing; see them fail
- [x] 1.2 Implement `census` and `problems`; all rows pass; live census is 9 roots and 3 generators
- [x] 1.3 Header: ruling reference by issue number, declared residuals, how a phase shrinks the list
- [x] 1.4 Remove each predicate clause in a scratch copy; record which row fails

## 2. Learning and skill references

- [x] 2.1 Write the learning (seven errors, one prevention each)
- [x] 2.2 Add the bullet to `plugins/soleur/skills/ship/references/decision-challenges-render.md`
- [x] 2.3 Add the paragraph after the fence in `plugins/soleur/skills/review/references/review-evidence-comment.md`

## 3. Verify

- [x] 3.1 Stage, then run the suites in AC5
- [x] 3.2 Re-run the trigger proof on the final diff (AC4); repeat after every fix
- [x] 3.3 Run the enrollment detector over the plan and the PR body (AC6)

## 4. Ship (main session)

- [ ] 4.1 Re-read #12931; confirm the latest web release on main is green; announce the merge there before arming
- [ ] 4.2 Read the three push-triggered workflows after the merge; post the merge SHA on #12931
