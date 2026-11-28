---
feature: feat-one-shot-13137-cf-token-1011
issue: 13137
lane: cross-domain
plan: knowledge-base/project/plans/2026-11-28-fix-cf-phase5-account-owned-1011-plan.md
---

# Tasks

The plan is the contract; each task points at its phase. Write the failing rows before the code in every phase.

## 1. Browser bodies (plan Phase 1)

- [x] 1.1 Rows M18d, R4c, R8u, R14a to R14e, the retire rows and the changed user-scope fixtures (RED)
- [x] 1.2 `p5-mint.js`: user-owner group path and header
- [x] 1.3 `p5-revoke.js`: `name`, `new-token`, `old-name`; drop `unpinned`, `soleur-name`, `OLD_PINS`; retire `old_id`
- [x] 1.4 Mutants, `SCORED` and its count, exact floors
- [x] 1.5 Re-pin `p5-browser.sha256` and the four runbook quotes

## 2. Read wrapper (plan Phase 2)

- [x] 2.1 400-class cells (RED)
- [x] 2.2 `get_400`, the `400)` arm, header text
- [x] 2.3 Guard 4 mutants, censuses, floors

## 3. Bootstrap staged read (plan Phase 3)

- [x] 3.1 Stub endpoints and `staged-*` flags; rows (RED)
- [x] 3.2 `staged_read`, the GraphQL request split, the `plan_swap` call, the CONTRACT bullet
- [x] 3.3 Guard 1 mutants, URL pin, floors

## 4. Runbook (plan Phase 4)

- [x] 4.1 Sections 1, 4, 5
- [x] 4.2 Section 6 holds and placeholder text
- [x] 4.3 Sections 7, 11, 12

## 5. Guard on holds, records, sweep (plan Phase 5)

- [x] 5.1 Replace P-holds and XH1 (Guard 3)
- [x] 5.2 `scripts/lib/test-affected-paths.sh` and the kb-consumers baseline row
- [x] 5.3 `S/decision-challenges.md` rows; `infra-security.md` sentence
- [x] 5.4 Full test sweep and the sha sweep (AC1 to AC7)
- [ ] 5.5 At ship: the #13085 comment before merge; PR body per AC8
