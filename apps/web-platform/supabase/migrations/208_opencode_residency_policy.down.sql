-- 208_opencode_residency_policy.down.sql
-- Reverts migration 208 (W11/W44). Refuses while any residency policy or audit event exists.

BEGIN;

SET LOCAL lock_timeout = '5s';

DO $$
DECLARE
  v_policies bigint := 0;
  v_events bigint := 0;
BEGIN
  IF to_regclass('public.opencode_residency_policies') IS NOT NULL THEN
    SELECT count(*) INTO v_policies FROM public.opencode_residency_policies;
  END IF;
  IF to_regclass('public.opencode_residency_events') IS NOT NULL THEN
    SELECT count(*) INTO v_events FROM public.opencode_residency_events;
  END IF;
  IF v_policies > 0 OR v_events > 0 THEN
    RAISE EXCEPTION '208 down refused: non-empty residency history (policies=%, events=%)',
      v_policies, v_events;
  END IF;
END $$;

DO $$
DECLARE
  v_policies bigint := 0;
  v_events bigint := 0;
BEGIN
  IF to_regclass('public.opencode_residency_events') IS NOT NULL THEN
    LOCK TABLE public.opencode_residency_events IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_events FROM public.opencode_residency_events;
  END IF;
  IF to_regclass('public.opencode_residency_policies') IS NOT NULL THEN
    LOCK TABLE public.opencode_residency_policies IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_policies FROM public.opencode_residency_policies;
  END IF;
  IF v_policies > 0 OR v_events > 0 THEN
    RAISE EXCEPTION '208 down refused: non-empty residency history after lock (policies=%, events=%)',
      v_policies, v_events;
  END IF;
END $$;

DO $$
BEGIN
  IF to_regclass('public.opencode_residency_events') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS opencode_residency_events_worm ON public.opencode_residency_events;
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.anonymise_opencode_residency_policy(uuid);
DROP FUNCTION IF EXISTS public.upsert_opencode_residency_policy(uuid, uuid, text, integer, text, text, boolean, text, uuid, text);
DROP FUNCTION IF EXISTS public.guard_opencode_residency_events_worm();

DROP TABLE IF EXISTS public.opencode_residency_events;
DROP TABLE IF EXISTS public.opencode_residency_policies;

COMMIT;
