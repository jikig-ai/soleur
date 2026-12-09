-- 180_approval_request.down.sql
-- NOT A HOT ROLLBACK. Running this while the application that calls the approval RPCs is live breaks account
-- deletion (saga step 5.16 calls anonymise_approval_request and fails closed), strands supabase/verify/068 and
-- verify/180 (they assert this schema), and drops the audit table with every approval record. The production
-- rollback for the approval queue is: turn the `approval-queue` flag OFF and KEEP the schema. This file exists for
-- the DEV reset of an unmerged edit of 180 (DEV reset only: delete the _schema_migrations row, re-apply; never in
-- production, where a deleted row re-applies 180 on the next release) and for a full revert of the feature after the
-- application code is gone. Order, verify files to delete, the data snapshot and the run recipe: see
-- apps/web-platform/docs/migration-rollback.md, section "Approval-request migrations (180, 189, 198, 199)".
--
-- Reverse 180: drop the approval RPCs, delete the approval-sourced inbox rows (derived notifications; they would
-- violate the restored CHECK), drop the table and its guard trigger function, and restore the narrower
-- inbox_item.source CHECK.
--
-- Locks. Applied by hand as TWO transactions. Tx1 takes brief ACCESS EXCLUSIVE locks: DROP TABLE also locks
-- public.users and public.workspaces (through the FK triggers), so the inbox DELETE runs BEFORE it, and tx1 commits
-- right after the NOT VALID add. Tx2's VALIDATE scans inbox_item under SHARE UPDATE EXCLUSIVE, which blocks neither
-- reads nor writes; run it off-peak anyway, for the I/O. If tx2 fails (a straggler approval_required row), re-run the
-- whole file: every statement is re-runnable, and the NOT VALID CHECK already applies to new rows.
-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 180_approval_request.down.sql

BEGIN;

SET LOCAL lock_timeout = '5s';

-- The newer downs run first (199, 198, 189, then this one): 198's create_vend_approval_request would otherwise survive
-- the table it writes to.
DO $$
BEGIN
  IF to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)') IS NOT NULL THEN
    RAISE EXCEPTION '180 down refused: public.create_vend_approval_request exists; run the 198 and 189 downs first';
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.anonymise_approval_request(uuid);
DROP FUNCTION IF EXISTS public.sweep_approvals();
DROP FUNCTION IF EXISTS public.list_live_approvals(uuid);
DROP FUNCTION IF EXISTS public.get_approval_status(uuid);
DROP FUNCTION IF EXISTS public.consume_approval(uuid, text, uuid);
DROP FUNCTION IF EXISTS public.decide_approval(uuid, text);
DROP FUNCTION IF EXISTS public.create_approval_request(uuid, uuid, uuid, text, text, jsonb, integer);
DROP FUNCTION IF EXISTS public.approval_request_inbox_settle(uuid, uuid, text);
-- Pre-review signature (a DEV database that applied 180 before the settle function took the workspace id).
DROP FUNCTION IF EXISTS public.approval_request_inbox_settle(uuid, text);

DELETE FROM public.inbox_item
 WHERE source = 'approval_required';

DROP TABLE IF EXISTS public.approval_request;
DROP FUNCTION IF EXISTS public.approval_request_guard();

ALTER TABLE public.inbox_item DROP CONSTRAINT IF EXISTS inbox_item_source_check;
ALTER TABLE public.inbox_item
  ADD CONSTRAINT inbox_item_source_check
  CHECK (source IN ('task_completed', 'system'))
  NOT VALID;

COMMIT;

BEGIN;

SET LOCAL lock_timeout = '5s';

ALTER TABLE public.inbox_item VALIDATE CONSTRAINT inbox_item_source_check;

COMMIT;
