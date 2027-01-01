---
lane: single-domain
plan: knowledge-base/project/plans/2027-01-01-fix-bastion-guard-refuse-contradictory-connector-ids-plan.md
---

# Tasks: the bastion guard refuses contradictory connector ids (Ref #14331, Ref #10390)

Every local run: `export PU_TIERB=0`. Touch nothing under `apps/web-platform/infra/`.

## 1. Rows first (RED)

- [x] 1.1 `cglive`: stub `_bhrg_cg_sent_other`; `cgread`: pass `CG_START`.
- [x] 1.2 Judge rows F8-L34 to F8-L45; `cglive`'s server stub answers `<id> <creation>` (`CG_BORN`); F8-R10.
- [x] 1.3 Reader rows F8-R19 (helper `cgother`).
- [x] 1.4 End-to-end rows F8-F1 to F8-F10 (helper `cgsim`), four `say` rows on the refusal text, two CONTROL lines for `cgsim`.
- [x] 1.5 Show RED on the unchanged gate: F1, F2, F3, F7, F8, F9 fail with rc=0; F4, F5, F6 pass.
- [x] 1.6 `test-bastion-boot-verify.sh`: the appended sentence in the alert body and the recovery line.

## 2. The gate (GREEN)

- [x] 2.1 `_bhrg_cg_sent_other`, `_bhrg_cg_contradicted`; `_bhrg_cg_bastion_sid` prints `<id> <creation>`.
- [x] 2.2 `_bhrg_cg_judge`: case 1 (with its own refusal in the `seen)` arm), check A (older than the server; both targets), a start
  after the census, and case 2 (earliest start).
- [x] 2.3 `BASTION ID UNREAD`: the two new causes. `SOLE LIVE CONNECTOR` (bastion): the condition before the web-2 command.
  `bastion-boot-verify.sh`: append the sentence to `route` and `recovery`.
- [x] 2.4 Update the pinned read counts (plan, Phase 2 table), F8-L26 included; its verdict stays PASS.
- [x] 2.5 Mutants G4-M51 to G4-M68; every older mutant still lands.
- [x] 2.6 Raise `MIN_CASES` to the printed count, with the dated reason.

## 3. Texts

- [x] 3.1 Gate: F8 header, `bastion_connector_guard_live`, `_bhrg_cg_judge`, `_bhrg_cg_id_page` comments, read counts and times.
- [x] 3.2 `bastion-host.md`: verdict table, "Which connector is the bastion's", "Restoring web-2's connector", "If any condition is missing",
  "When every route refuses"; `web-host-replace.md`: one sentence.
- [x] 3.3 ADR-327: addendum after the 2026-12-28 one, with the residuals in the CTO's words (until 2027-03-13, owner
  `deruelle`).

## 4. Check

- [ ] 4.1 The gate suite, in the background.
- [ ] 4.2 The dependent suites listed in the plan's Phase 4; `shellcheck`; markdown lint.
- [ ] 4.3 `git diff --name-only origin/main...HEAD` holds only the planned files.
- [ ] 4.4 PR body: `Ref`, never `Closes`; the time-budget numbers; the `kernel-currency.test.sh` wording left for PR C. One comment
  on #14331 with the items listed under the plan's Scope Check.
