# Decision Classes — feat-one-shot-ledger-renewal-doc-nits

Plan: `knowledge-base/project/plans/2026-12-07-docs-ledger-renewal-review-wording-nits-plan.md`.
Source: the #13621 review-evidence comment lists 3 P3 wording nits that the round cap left open.

| Item | Class | Ruling |
|---|---|---|
| Fix the T1 omission in place in the archived `specs/archive/20261207-070021-feat-one-shot-encryption-ledger-renewal-2026-12/decision-challenges.md` note, or leave the archive untouched and record the correction in this branch's spec | technical | Ruled by CTO agent, 2026-12-07: edit the archived note in place (option A) - a correction kept elsewhere never reaches the reader of the note; nothing makes archived specs read-only; the note was itself written after the archive commit (3961a0d717 before 8f8d4b6cbe); technical-ruling-gate.sh only shape-checks delegation rows, and the edit touches only the trailing note |
| Drop this decision-challenges.md and record the archive edit in the commit message only (DHH plan review) | taste | Declined by plan author, 2026-12-07: the brief for this run requires every decision to be persisted here, and the archive-edit question was ruled through the CTO, so the ruling needs a row the ruling gate can read; challengeable. |
| Brand-survival threshold `none` | taste | Applied by plan author, 2026-12-07: the PR changes wording in two internal docs and no runtime path; challengeable. |
| Review finding: an overwriting `git mv -f` onto an existing allowlisted path shows as M+D and passes rename-guard. File a defect, or correct the doc's "any `git mv`" claim | technical | Ruled by CTO agent, 2026-12-07: no defect; correct secret-scanning.md to "any rename or copy git detects (R/C)" and record the overwrite as an accepted residual - measured with gitleaks 8.30.1 that the overwrite and a plain paste into an allowlisted file are both skipped and both flagged without the allowlist, and no git -B/-M/-C setting reports it as a rename. |
