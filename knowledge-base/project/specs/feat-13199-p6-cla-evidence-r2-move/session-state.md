# Session state: feat-13199-p6-cla-evidence-r2-move

## Operator Constraints

- ci-is-the-gate: shall we rely on CI instead as the machine is contended?

## Progress (2026-12-18)

- soleur:review on the #14361 range 54dd61367e..87d0395c43: 14-seat class panel plus coverage consult; 1 P1 and 13 P2 fixed (47f8b965bd, 15cc516cb0, eabe541e23), P3 sweep b3edf72f83, capped verification seat 0 P1/P2. Attestations 7e30f14ce6 (escalated 14/14) and 88a3dca78e (capped 1/1).
- CLO rulings recorded in decision-challenges.md: R8 now ruled (ledger_pin sealed as the first JSONL row), R13 (null body + comment not in ledger = hard-abort phrase-unknown), R14, R15. Technical rulings R16 to R19 (lead).
- Still open on the owner: H1 go, H2 go (recreate prd_r2_move_13199), H3 re-mint, H4 go. #14284 stays a draft until H9.
- Local gate: the affected selection degrades to full (the branch edits scripts/lib/test-affected-paths.sh), so per ci-is-the-gate the dispatched CI run on the head is the gate.

## Progress (2026-12-20)

- Merged main into the branch (3 union conflicts) at 796eabc11a; dispatched full CI green.
- Owner holds discharged with a go each: H1 (run 50622026563, step1 manifest 91c6999f, timestamp workflow disabled), H2 (bucket already Soleur-tracked, branch config recreated), H3 (both mints via Playwright into Doppler, prefixes d2045bcd / 46442335; admin audit 0), H4 (37 copied, 6 excluded, strict-equal verify, scope-ok), H5 (Gate 0 re-pass, dead tokens forgotten, 10-year Lock Rule live, worm=ok; fix R20), H6 (T0 2026-12-20T12:33:06Z, dc314523 revoked, refused 401, frozen verify), H7 (both configs flipped, boundary and scope ok, admin names deleted, 2 gap runs rerun green), H8 (provenance 3f6d7fc2 / tsr 72506d56 sealed to R2 and merged to cla-signatures via #14446; R21).
- Receipts p6_step=4,5,6,7,8 posted on #13199. Step 9 pre-check: GDPR entry re-dated to December 20 (371667bff1).
- Next: H9 (mark #14284 ready, rerun its cla-evidence run, arm merge), then H10 and H11. The legacy read key expires 2026-12-21 12:09 UTC.
