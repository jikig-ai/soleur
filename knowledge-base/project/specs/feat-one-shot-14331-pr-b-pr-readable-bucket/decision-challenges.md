# Decision Challenges: #14331 PR B (Ref #14331, Ref #12158, Ref #9927, Ref #10390)

Branch `feat-one-shot-14331-pr-b-pr-readable-bucket`, draft PR #14986. Written during planning, 2026-12-30.
The binding design is `cto-ruling-2026-12-28.md` in
`knowledge-base/project/specs/archive/20261229-112706-feat-one-shot-14331-inngest-tokens-out-of-state/`, with the rulings of PR A beside it. The rows
below add to it. Only F4 changes words of the PR B list.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| F1 Place of the `ship` bullet | technical | Ruled by CTO agent, 2026-12-30: `ship/references/unattended-waits.md`, after the paragraph "Only comments with `own` true and `edited` false are records" and before "1. **Merge order" - Phase 7 requires that file before any arm, the guards in `ready-run-wait.md` run for drafts only, and `SKILL.md` has 118 bytes left under a ceiling that may not rise. The file may quote the marker inside a line, never alone on one. |
| F2 Import blocks in modules (R4-TDR-3) | technical | Ruled by CTO agent, 2026-12-30: refuse one under `modules/` now with `import_not_stripped`, with a red row; the comment says that whoever raises the version may turn the refusal into a strip - a comment alone depends on someone reading it, and a version pin reddens every raise without closing the gap. `infra-validation.yml` stays unedited. |
| F3 How CQ4-1 is checked | technical | Ruled by CTO agent, 2026-12-30: a closed list per file, with two corrections: a comment line that holds `*/` is not dropped, and a reference may end at the end of the line, with `-` as an identifier character. The override is written only when the top-level declaration was found; the byte order mark check runs before the strip. The named unseen shape is a label with string escapes. The scan stays at the top level plus `modules/`. |
| F4 Refusal texts (AN-15, Z1) | technical | Ruled by CTO agent, 2026-12-30: one helper for all four refusals, one way out per verdict, paths relative to the root. The base sentence becomes "The head was not checked. If this pull request removes this from the file, merging it clears the refusal." - the base is checked first and the script stops, so an unconditional "merging clears it" is false when the head has the same shape. |
| F5 Stale "three buckets" texts in `variables.tf` | technical | Ruled by CTO agent, 2026-12-30: no edit; both are listed on #14331 for the next PR that edits the file anyway - its path wakes `registry-host-replace-dispatch.yml`. The comment in `main.tf` and the header of `r2-soleur-account.tf` are corrected here. |
| F6 Records | technical | Ruled by CTO agent, 2026-12-30: a dated entry in ADR-320, one clause in `model.c4` ("both Terraform state buckets in use"), the generated JSON and a ledger row; no ADR-241 entry, because no credential, tier or reader changes. Every claim is dated "from the merge of PR #14986". |
