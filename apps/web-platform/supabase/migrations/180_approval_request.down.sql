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
-- violate the restored CHECK), restore the narrower inbox_item.source CHECK, and drop the table and its guard trigger
-- function.
--
-- Locks. Applied by hand as TWO transactions. Tx1 takes brief ACCESS EXCLUSIVE locks: DROP TABLE also locks
-- public.users and public.workspaces (through the FK triggers), so it is the LAST lock tx1 takes: the inbox DELETE and
-- the NOT VALID re-add of the CHECK run before it, the guard-function drop and the COMMIT follow at once, and the
-- users/workspaces locks are held only until that COMMIT. Tx2's VALIDATE scans inbox_item under SHARE UPDATE
-- EXCLUSIVE, which blocks neither reads nor writes; run it off-peak anyway, for the I/O. If tx2 fails (a straggler
-- approval_required row), re-run the whole file: every statement is re-runnable, and the NOT VALID CHECK already
-- applies to new rows.
-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 180_approval_request.down.sql

BEGIN;

SET LOCAL lock_timeout = '5s';

-- Refuse before the first DROP. The newer downs run first (214, 199, 198, 189, then this one): 198's
-- create_vend_approval_request (any signature) would otherwise survive the table it writes to, and 198's three-argument
-- decide_approval is not one of the signatures dropped below. A source outside the three this CHECK lineage knows means
-- something else writes the inbox: the narrower CHECK could never validate, so tx2 would fail on every re-run.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
              WHERE n.nspname = 'public' AND p.proname = 'create_vend_approval_request') THEN
    RAISE EXCEPTION '180 down refused: public.create_vend_approval_request exists (a later migration is still applied); run the 198 and 189 downs first';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
              WHERE n.nspname = 'public' AND p.proname = 'decide_approval' AND p.pronargs <> 2) THEN
    RAISE EXCEPTION '180 down refused: a public.decide_approval without 180''s two arguments exists (a later migration is still applied); run the 198 and 189 downs first';
  END IF;
  IF EXISTS (SELECT 1 FROM public.inbox_item WHERE source NOT IN ('task_completed', 'system', 'approval_required')) THEN
    RAISE EXCEPTION '180 down refused: public.inbox_item has a row with an unexpected source (not task_completed, system or approval_required); the restored CHECK could never validate';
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

ALTER TABLE public.inbox_item DROP CONSTRAINT IF EXISTS inbox_item_source_check;
ALTER TABLE public.inbox_item
  ADD CONSTRAINT inbox_item_source_check
  CHECK (source IN ('task_completed', 'system'))
  NOT VALID;

-- Last: DROP TABLE locks public.users and public.workspaces through the FK triggers; the COMMIT releases them at once.
DROP TABLE IF EXISTS public.approval_request;
DROP FUNCTION IF EXISTS public.approval_request_guard();

COMMIT;

BEGIN;

SET LOCAL lock_timeout = '5s';

ALTER TABLE public.inbox_item VALIDATE CONSTRAINT inbox_item_source_check;

COMMIT;
