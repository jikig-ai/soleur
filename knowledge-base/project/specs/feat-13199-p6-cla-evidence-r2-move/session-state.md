# Session state: feat-13199-p6-cla-evidence-r2-move

## Operator Constraints

- ci-is-the-gate: shall we rely on CI instead as the machine is contended?

## Progress (2026-12-18)

- soleur:review on the #14361 range 54dd61367e..87d0395c43: 14-seat class panel plus coverage consult; 1 P1 and 13 P2 fixed (47f8b965bd, 15cc516cb0, eabe541e23), P3 sweep b3edf72f83, capped verification seat 0 P1/P2. Attestations 7e30f14ce6 (escalated 14/14) and 88a3dca78e (capped 1/1).
- CLO rulings recorded in decision-challenges.md: R8 now ruled (ledger_pin sealed as the first JSONL row), R13 (null body + comment not in ledger = hard-abort phrase-unknown), R14, R15. Technical rulings R16 to R19 (lead).
- Still open on the owner: H1 go, H2 go (recreate prd_r2_move_13199), H3 re-mint, H4 go. #14284 stays a draft until H9.
- Local gate: the affected selection degrades to full (the branch edits scripts/lib/test-affected-paths.sh), so per ci-is-the-gate the dispatched CI run on the head is the gate.
