-- 202_credential_broker_b1_b11_stores.down.sql
-- Reverts migration 202 (#11637 PR-3c): unschedules the daily B-11 retention cron job, drops the membership sync
-- trigger, drops the eight SECURITY DEFINER RPCs and validator function, and drops the three B-1/B-11 tables in
-- reverse FK order (dropping user-FK tables last to minimize hot-table lock hold).
--
-- NOT the broker's rollback: that is FLAG_CREDENTIAL_BROKER=0, which leaves these tables in place. This file REFUSES
-- while any row exists in any of the three tables (198 precedent) so B-11 prior-information evidence and B-1 lists
-- are never dropped silently.
--
-- Order: revert app callers (dsar-export.ts, account-delete.ts, b1-store.ts) and delete verify/202 first, then run:
-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 202_credential_broker_b1_b11_stores.down.sql
-- After a hand-run down, reload PostgREST schema cache: NOTIFY pgrst, 'reload schema';

BEGIN;

SET LOCAL lock_timeout = '5s';

-- 1. Fast unlocked pre-check across all 3 tables: fail immediately on non-empty stores without touching workspace_members.
DO $$
DECLARE
  v_workspaces bigint := 0;
  v_personnel bigint := 0;
  v_notices bigint := 0;
BEGIN
  IF to_regclass('public.credential_broker_b1_workspaces') IS NOT NULL THEN
    SELECT count(*) INTO v_workspaces FROM public.credential_broker_b1_workspaces;
  END IF;
  IF to_regclass('public.credential_broker_b1_personnel') IS NOT NULL THEN
    SELECT count(*) INTO v_personnel FROM public.credential_broker_b1_personnel;
  END IF;
  IF to_regclass('public.credential_broker_b11_notices') IS NOT NULL THEN
    SELECT count(*) INTO v_notices FROM public.credential_broker_b11_notices;
  END IF;

  IF v_workspaces > 0 OR v_personnel > 0 OR v_notices > 0 THEN
    RAISE EXCEPTION '202 down refused: non-empty B-1/B-11 store(s) (workspaces=%, personnel=%, notices=%); broker rollback is FLAG_CREDENTIAL_BROKER=0, not this down',
      v_workspaces, v_personnel, v_notices;
  END IF;
END $$;

-- 2. Drop workspace_members trigger BEFORE locking B-1/B-11 tables to avoid AB-BA deadlock with concurrent
--    workspace_members DML (which locks workspace_members then B-11 notices). Inside BEGIN ... COMMIT so any
--    refusal in step 3 rolls this trigger drop back atomically.
DROP TRIGGER IF EXISTS credential_broker_b11_sync_membership ON public.workspace_members;

-- 3. Lock all 3 tables in ACCESS EXCLUSIVE MODE and re-count in case a row arrived in the window before step 2.
DO $$
DECLARE
  v_workspaces bigint := 0;
  v_personnel bigint := 0;
  v_notices bigint := 0;
BEGIN
  IF to_regclass('public.credential_broker_b1_workspaces') IS NOT NULL THEN
    LOCK TABLE public.credential_broker_b1_workspaces IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_workspaces FROM public.credential_broker_b1_workspaces;
  END IF;
  IF to_regclass('public.credential_broker_b1_personnel') IS NOT NULL THEN
    LOCK TABLE public.credential_broker_b1_personnel IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_personnel FROM public.credential_broker_b1_personnel;
  END IF;
  IF to_regclass('public.credential_broker_b11_notices') IS NOT NULL THEN
    LOCK TABLE public.credential_broker_b11_notices IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_notices FROM public.credential_broker_b11_notices;
  END IF;

  IF v_workspaces > 0 OR v_personnel > 0 OR v_notices > 0 THEN
    RAISE EXCEPTION '202 down refused: non-empty B-1/B-11 store(s) (workspaces=%, personnel=%, notices=%); broker rollback is FLAG_CREDENTIAL_BROKER=0, not this down',
      v_workspaces, v_personnel, v_notices;
  END IF;
END $$;

DO $$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL AND to_regclass('cron.job') IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'credential_broker_b11_retention_purge') THEN
      PERFORM cron.unschedule('credential_broker_b11_retention_purge');
    END IF;
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.purge_credential_broker_b11_notices();
DROP FUNCTION IF EXISTS public.erase_credential_broker_b1_b11_user(uuid);
DROP FUNCTION IF EXISTS public.record_credential_broker_b11_notice(uuid, uuid, text);
DROP FUNCTION IF EXISTS public.remove_credential_broker_b1_personnel(uuid);
DROP FUNCTION IF EXISTS public.add_credential_broker_b1_personnel(uuid);
DROP FUNCTION IF EXISTS public.remove_credential_broker_b1_workspace(uuid);
DROP FUNCTION IF EXISTS public.upsert_credential_broker_b1_workspace(uuid, text[]);
DROP FUNCTION IF EXISTS public.check_credential_broker_b1_admission(uuid, uuid, text[], text);
DROP FUNCTION IF EXISTS public.credential_broker_b11_sync_membership();

-- Drop tables in reverse FK order (user-FK tables last to minimize hot-table lock hold).
DROP TABLE IF EXISTS public.credential_broker_b1_workspaces;
DROP TABLE IF EXISTS public.credential_broker_b11_notices;
DROP TABLE IF EXISTS public.credential_broker_b1_personnel;

DROP FUNCTION IF EXISTS public.credential_broker_repos_valid(text[]);

COMMIT;
