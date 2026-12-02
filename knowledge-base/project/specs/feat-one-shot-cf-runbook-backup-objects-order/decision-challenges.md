# Decision challenges — feat-one-shot-cf-runbook-backup-objects-order

## Decision Classes

| Item | Class | Ruling |
|------|-------|--------|
| When the pre-migration backup objects are deleted | technical | Ruled by CTO agent, 2026-12-02 (#12931 comment 7344979401 item 2): after a clean first drift run containing `78c7e12c2d` and after the item-1 legacy deletes, before #13199 P4's fence; not held behind the LB objects, `fbee954f…`/`9742e844…` or Pages - after P4 the only legacy state write pair is gone, and the R2 move does not copy the prefix. Recorded, not re-litigated. |
| R2 `NotImplemented` fallback for `list-object-versions` | technical | Ruled by CTO agent, 2026-12-02 (same comment, item 2): read `list-objects-v2` metadata and delete one exact `--key` per call - R2 may not implement object versioning; the one-exact-object-per-call rule is kept. |
| Keep the backup bullet's position; amend its text and its pin (not split the legacy bullet) | technical | Within the same ruling's scope sentence ("a docs PR will amend the text and its pin in `tests/scripts/test-cf-account-migration-runbook.sh`"): the document-order row (legacy < backup < Pages) stays valid; the held items are named in the backup text instead. No new fork. |
| Deny the withdrawn phrasing in Phase 5 (`deleted LAST of the account objects`, `before only the Pages project`) | technical | No fork: follows the suite's existing `P5_DENY` convention so the withdrawn rule cannot stand beside the new one. |
