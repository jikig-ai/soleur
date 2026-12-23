-- 211_opencode_request_cap_ledger.down.sql
-- Reverts migration 211 (W09/W44). Refuses while any budget policy, active/settled/late reservation, cap event, or usage event exists.

BEGIN;

SET LOCAL lock_timeout = '5s';

DO $$
DECLARE
  v_policies bigint := 0;
  v_reservations bigint := 0;
  v_events bigint := 0;
  v_usage bigint := 0;
BEGIN
  IF to_regclass('public.opencode_budget_policies') IS NOT NULL THEN
    SELECT count(*) INTO v_policies FROM public.opencode_budget_policies;
  END IF;
  IF to_regclass('public.opencode_cap_reservations') IS NOT NULL THEN
    SELECT count(*) INTO v_reservations FROM public.opencode_cap_reservations;
  END IF;
  IF to_regclass('public.opencode_cap_events') IS NOT NULL THEN
    SELECT count(*) INTO v_events FROM public.opencode_cap_events;
  END IF;
  IF to_regclass('public.opencode_usage_events') IS NOT NULL THEN
    SELECT count(*) INTO v_usage FROM public.opencode_usage_events;
  END IF;

  IF v_policies > 0 OR v_reservations > 0 OR v_events > 0 OR v_usage > 0 THEN
    RAISE EXCEPTION '211 down refused: non-empty cap/usage exposure history (policies=%, reservations=%, events=%, usage=%)',
      v_policies, v_reservations, v_events, v_usage;
  END IF;
END $$;

DO $$
DECLARE
  v_policies bigint := 0;
  v_reservations bigint := 0;
  v_events bigint := 0;
  v_usage bigint := 0;
BEGIN
  IF to_regclass('public.opencode_usage_events') IS NOT NULL THEN
    LOCK TABLE public.opencode_usage_events IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_usage FROM public.opencode_usage_events;
  END IF;
  IF to_regclass('public.opencode_cap_events') IS NOT NULL THEN
    LOCK TABLE public.opencode_cap_events IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_events FROM public.opencode_cap_events;
  END IF;
  IF to_regclass('public.opencode_cap_reservations') IS NOT NULL THEN
    LOCK TABLE public.opencode_cap_reservations IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_reservations FROM public.opencode_cap_reservations;
  END IF;
  IF to_regclass('public.opencode_budget_policies') IS NOT NULL THEN
    LOCK TABLE public.opencode_budget_policies IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_policies FROM public.opencode_budget_policies;
  END IF;

  IF v_policies > 0 OR v_reservations > 0 OR v_events > 0 OR v_usage > 0 THEN
    RAISE EXCEPTION '211 down refused: non-empty cap/usage exposure history after lock (policies=%, reservations=%, events=%, usage=%)',
      v_policies, v_reservations, v_events, v_usage;
  END IF;
END $$;

DO $$
BEGIN
  IF to_regclass('public.opencode_usage_events') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS opencode_usage_events_worm ON public.opencode_usage_events;
  END IF;
  IF to_regclass('public.opencode_cap_events') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS opencode_cap_events_worm ON public.opencode_cap_events;
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.anonymise_opencode_cap_ledger(uuid);
DROP FUNCTION IF EXISTS public.release_opencode_cap(uuid, text);
DROP FUNCTION IF EXISTS public.settle_opencode_cap(uuid, text, text, bigint, integer, integer, text);
DROP FUNCTION IF EXISTS public.mark_opencode_cap_dispatched(uuid, text);
DROP FUNCTION IF EXISTS public.reserve_opencode_cap(uuid, uuid, uuid, uuid, uuid, uuid, text, text, text, bigint, text);
DROP FUNCTION IF EXISTS public.upsert_opencode_budget_policy(uuid, uuid, integer, bigint, bigint, uuid, text);
DROP FUNCTION IF EXISTS public.guard_opencode_usage_events_worm();
DROP FUNCTION IF EXISTS public.guard_opencode_cap_worm();

DROP TABLE IF EXISTS public.opencode_usage_events;
DROP TABLE IF EXISTS public.opencode_cap_events;
DROP TABLE IF EXISTS public.opencode_cap_reservations;
DROP TABLE IF EXISTS public.opencode_budget_policies;

COMMIT;
