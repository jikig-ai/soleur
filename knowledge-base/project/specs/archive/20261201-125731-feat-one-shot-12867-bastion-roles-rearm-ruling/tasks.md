---
lane: cross-domain
issue: 12867
plan: knowledge-base/project/plans/2026-12-01-infra-web-1-retirement-step-3-bastion-roles-rearm-ruling-plan.md
---

# Tasks: recovery-arm ruling before the first bastion dialer (Ref #12867, Ref #9421)

## 1. Setup

- 1.1 Re-read `origin/main` and the state of #12867, #13113 (PR 13154), #12931; re-run `collision-precheck.sh 12867`.
- 1.2 Re-read ADR-327's last addendum on the branch; confirm the append point is the end of the file.

## 2. Core

- 2.1 Append the ADR-327 addendum, four parts, numbers copied from the plan's tables (Phase 1).
- 2.2 Check AC1 to AC4 against the diff.

## 3. Testing

- 3.1 AC5: c4-count-parity, check-adr-ordinals, lint-cve-safe-status, lint-infra-no-human-steps on the changed files.
- 3.2 AC6: no closing keyword in any commit or the PR body.

## 4. After the merge (agent, `gh`)

- 4.1 #12867: ruling comment, input comment, two precondition lines. 4.2 #12871 comment. 4.3 #13113 comment. 4.4 M2 follow-up issue, linked from #12867. 4.6 #12880 comment. 4.7 #13116 and #13117, one order line each.
- 4.5 AC7, AC8.
