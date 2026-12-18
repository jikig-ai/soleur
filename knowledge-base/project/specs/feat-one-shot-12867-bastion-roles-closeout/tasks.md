---
title: "Tasks: docs(#12867) bastion connector activation status flip (PR 1)"
branch: feat-one-shot-12867-bastion-roles-closeout
plan: knowledge-base/project/plans/2026-12-17-docs-12867-bastion-connector-activation-status-flip-plan.md
issue: 12867
---

# Tasks

Source of truth: the plan's Proposed Solution (A-F), Acceptance Criteria (AC1-AC18) and Sharp Edges. Copy verbatim
text from the plan's fenced blocks and from `clo-ruling.md`.

## 1. Tracking issue and anchors

- [x] 1.1 File the CLO tracking issue (plan Phase 1.1; text from `clo-ruling.md` §L2(b)); record `<ISSUE>` (AC13).
- [x] 1.2 `git fetch origin main && git diff HEAD origin/main --stat -- <the eleven Files to Edit>`; rebase first if any moved.

## 2. ADRs

- [x] 2.1 ADR-327 A.1-A.4: four Status headers flipped, three Activation records added (AC1, AC2).
- [x] 2.2 ADR-327 A.5 M4 marker and A.6 J-b2 marker (AC3).
- [x] 2.3 ADR-114 B: three identical markers (AC4).

## 3. C4

- [x] 3.1 Four `model.c4` strings (C).
- [x] 3.2 `bash scripts/regenerate-c4-model.sh`; commit `model.likec4.json` with `model.c4` (AC5-AC7).

## 4. Ledger

- [ ] 4.1 D.1 bastion connector `pqc_evidence`; D.2 its `does_not_defend` (AC8). Edits done. AC8's literal `jq '.. | objects | select(.connection? | startswith(...))'` errors (`startswith() requires string inputs` on objects without `.connection`); the `## Observability` discoverability probe and the null-safe `(.connection? // "")` form print `Verified live post-replace on 2026-12-17:`; `grep -c '\[prod-unmeasured\]'` prints 2.
- [ ] 4.2 D.3 both zot rows: justification, reevaluate_when, pqc_evidence marker; `expires_on` untouched (AC10). Edits done. AC10's literal `git diff origin/main...HEAD -- <ledger> | grep -c expires_on` prints 2: both hits are unchanged context lines next to `reevaluate_when`; `git diff -U0` prints 0. The other AC10 checks pass.
- [x] 4.3 `jq empty` + `python3 scripts/lint-encryption-posture.py` (AC9).

## 5. Runbooks

- [x] 5.1 E.1 `bastion-host.md` "Once born" bullet; E.2 connector-section notes (AC12).
- [x] 5.2 E.3 `zot-registry-revert.md` in-place rewrite (AC12).

## 6. Legal records

- [ ] 6.1 F.1 #10136 record: frontmatter, two markers, addendum (AC11). Edits done verbatim from `clo-ruling.md` (`<D>` = 2026-12-18, `<ISSUE>` = 14368); two new `> **Superseded 2026-12-18` lines; append-only check prints nothing. AC11's clause "a heading starting `## Addendum — ` that names `2026-11-28`, `soleur-bastion` and `#<ISSUE>`" does not hold literally: the CLO's verbatim heading names only the date and #12867; the section body names all three.
- [x] 6.2 F.2 2026-11-17 renewal: frontmatter, one marker; wrapped-phrase check (AC11).
- [x] 6.3 F.3 (CLO L4): Markers 1-2 in `2026-12-counsel-review-12742.md`, Markers 3-4 in `article-30-register.md`, verbatim from `clo-ruling.md` §L4; anchor Marker 3 on the full unique string (AC11b).

## 7. Gates and PR

- [x] 7.1 Test Scenarios gates (markdown-lint with explicit paths, no-human-steps, ledger lint suite, `lint-legal-registers.sh`, `lint-art30-reverification.sh`, ruling gate) (AC15-AC17).
- [ ] 7.2 Rebase on `origin/main`, regenerate C4 and re-lint the ledger; AC14 diff path check.
- [ ] 7.3 PR body: `Ref #12867`, `Ref #10136`, `Ref #<ISSUE>`, evidence table, link to `decision-challenges.md`, `expires_on` caveat, follow-on sequence, `## Changelog`; CI green (AC18).
