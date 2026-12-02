# Decision challenges — feat-one-shot-cf-runbook-backup-objects-order

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| When the pre-migration backup objects are deleted | technical | Ruled by CTO agent, 2026-12-02: (#12931 comment 7344979401 item 2) after a clean first drift run containing `78c7e12c2d` and after the item-1 legacy deletes, before #13199 P4's fence; not held behind the LB objects, `fbee954f…`/`9742e844…` or Pages - after P4 the only legacy state write pair is gone, and the R2 move does not copy the prefix. Recorded, not re-litigated. |
| R2 `NotImplemented` fallback for `list-object-versions` | technical | Ruled by CTO agent, 2026-12-02: (same comment, item 2) read `list-objects-v2` metadata and delete one exact `--key` per call - R2 may not implement object versioning; the one-exact-object-per-call rule is kept. |
| Keep the backup bullet's position; amend its text and its pin (not split the legacy bullet) | technical | Ruled by CTO agent, 2026-12-02: keep the bullet's position and amend its text and pin - `row_p5_order` (legacy < backup < Pages) stays valid and the held items are named in the whole-text pin, so splitting or reordering only adds churn. |
| Deny the withdrawn phrasing in Phase 5 (`deleted LAST of the account objects`, `before only the Pages project`) | technical | Ruled by CTO agent, 2026-12-02: add both to `P5_DENY` - each gets its own generated mutant; the old `P5_NEEDLES` entry requiring the LAST phrase must be removed in the same change or the suite fails. |
