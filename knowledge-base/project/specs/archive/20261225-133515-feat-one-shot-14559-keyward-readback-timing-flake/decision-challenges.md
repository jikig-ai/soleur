# Decisions: keyward-enroll-readback timing flake (#14559)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 which design removes the R3g/R3h flake: accept 1 or 2 reads, widen the budget, or a fake clock | technical | Ruled by CTO agent, 2026-12-25: fake clock (design C) - it is the only option that keeps the exact count of 2 and takes runner speed out |
| T2 delete the unused `delay` shim line and inline `assert_fixture_dir` copy in this PR, or keep them | technical | Ruled by CTO agent, 2026-12-25: delete both in this PR - this change removes their only caller, so keeping them leaves dead code |
