# Tasks: Better Stack entity in the Article 30 register

Plan: `knowledge-base/project/plans/2026-12-27-fix-art30-better-stack-entity-plan.md`. Lane: cross-domain (default).

## 1. Edit

- [x] 1.1 Merge `origin/main` if it moved; confirm the same nine register lines carry the old name.
- [x] 1.2 Insert brackets B1 to B6 verbatim, choosing each line by Processing Activity heading and row label.

## 2. Verify

- [x] 2.1 Run the plan's text check; expect `changed 6 old-name 15 -> 21`.
- [x] 2.2 Run the four local checks the plan names, under `systemd-run` limits.
- [ ] 2.3 CI's required `test` check on the pushed head.

## 3. Ship (parent session)

- [x] 3.1 PR body: `Ref #14460`, no closing keyword, why six brackets and not seven.
- [x] 3.2 File the transfer-memo follow-up as an issue linked to #14053: #14785.
- [x] 3.3 Record the low-priority housekeeping follow-up on #14460: comment 8114197835.
