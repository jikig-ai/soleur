# Decision Challenges — `feat-one-shot-15081-01-variable-cd-deny`

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Change `unresolved-cd-before-destructive` from `ask` to `deny` (proposal `15081-01-variable-cd-delete-denies-not-asks`, Ref `#13233`) | technical | Ruled by CTO agent, 2027-01-01: Change `unresolved-cd-before-destructive` unconditionally from `ask` to `deny` in `plugins/soleur/hooks/destructive-command-guard.sh`, amending ADR-277 D1 and D3 (+ hook header + `plugins/soleur/README.md`). Binding Constraint 1: Keep `unresolved-cd-before-destructive` at rank 1 (`note 1 unresolved-cd-before-destructive`) and branch at the final decision block: `if (( BEST_RANK == 2 )) \|\| [[ "$BEST_RULE" == unresolved-cd-before-destructive ]]; then emit deny "$REASON"; else emit ask "$REASON"; fi` (so rank-2 `recursive-delete-home`, `WALK_FAIL`, and `BOUND_NOTE` still outrank/annotate it). Binding Constraint 2: Add an `unresolved-cd-before-destructive` arm in `emit_fallback` emitting `emit_fixed deny` with `CD_TAIL` instead of `"Do not retry this command"`, leaving `_CEN_DENY` / `bound-deadline` census lines untouched. Binding Constraint 3: Do NOT close `#13233` — use `Ref #13233` and post a status comment on `#13233` naming `unresolved-cd-before-destructive` closed and residual ask classes still open. Obtain CPO product sign-off (`soleur:product:cpo`) on the amended ADR-277/README wording before marking ready (matching PR `#13614`). |

## Verbatim CTO Ruling (2027-01-01)

- Class: `technical`
- Decision: Change `unresolved-cd-before-destructive` unconditionally from `ask` to `deny` in `plugins/soleur/hooks/destructive-command-guard.sh`, amending ADR-277 D1 and D3 (+ hook header + `plugins/soleur/README.md`).
- Binding Constraint 1: Keep `unresolved-cd-before-destructive` at rank 1 (`note 1 unresolved-cd-before-destructive`) and branch at the final decision block: `if (( BEST_RANK == 2 )) || [[ "$BEST_RULE" == unresolved-cd-before-destructive ]]; then emit deny "$REASON"; else emit ask "$REASON"; fi` (so rank-2 `recursive-delete-home`, `WALK_FAIL`, and `BOUND_NOTE` still outrank/annotate it).
- Binding Constraint 2: Add an `unresolved-cd-before-destructive` arm in `emit_fallback` emitting `emit_fixed deny` with `CD_TAIL` instead of `"Do not retry this command"`, leaving `_CEN_DENY` / `bound-deadline` census lines untouched.
- Binding Constraint 3: Do NOT close `#13233` — use `Ref #13233` and post a status comment on `#13233` naming `unresolved-cd-before-destructive` closed and residual ask classes still open. Obtain CPO product sign-off (`soleur:product:cpo`) on the amended ADR-277/README wording before marking ready (matching PR #13614).

## CPO Product Sign-Off (2027-01-01)

- **Reviewer:** `soleur:product:cpo`
- **Verdict:** `APPROVED` (2027-01-01, no required wording edits)
- **Rationale:** Converting `unresolved-cd-before-destructive` from `ask` to unconditional `deny` removes a documented unattended-run stall without weakening safety or surprising interactive users: both `emit` and `emit_fallback` deliver matching `systemMessage` text carrying `CD_TAIL` + `PERSON_TAIL` while preserving rank-1 precedence behind `recursive-delete-home`, `WALK_FAIL`, and `BOUND_NOTE`. `plugins/soleur/README.md`, `.claude/hooks/README.md`, the hook header, and the `ADR-277` D1/D3 amendments, Residuals, and Addendum 2027-01-01 accurately and clearly state the automatic refusal, the interactive-user trade-off, and that `#13233` stays open for the residual ask classes and same-command literal variable resolution.
