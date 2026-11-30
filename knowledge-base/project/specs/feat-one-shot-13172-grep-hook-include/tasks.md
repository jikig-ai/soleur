---
lane: cross-domain
---

# Tasks: feat-one-shot-13172-grep-hook-include

Plan: `knowledge-base/project/plans/2026-11-30-fix-grep-rewrite-hook-include-noop-plan.md`

- [x] 1.1 Add the Phase 1 rows to `grep-rewrite.test.sh`; confirm the fix rows fail and existing rows pass
- [x] 2.1 Replace `SGR_PREFIX` and its comment in `grep-rewrite.sh`
- [x] 2.2 Update `EXPECTED_PREFIX`, raise `MIN_ASSERTIONS`
- [x] 2.3 Replace the line-number citation in the `lib/hook-input.sh` comment with a content anchor
- [x] 3.1 Amend ADR-162 (dated section)
- [x] 3.2 Run the Guard 1 mutation matrix on a scratch copy
- [x] 3.3 Run the suites named in Acceptance Criteria, plus bash / `bash --posix` / dash parity
