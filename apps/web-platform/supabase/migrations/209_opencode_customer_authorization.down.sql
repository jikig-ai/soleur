-- 209_opencode_customer_authorization.down.sql
-- Reverts migration 209 (W42/W44). Refuses while any grant, WORM event, or WORM receipt exists.

BEGIN;

SET LOCAL lock_timeout = '5s';

DO $$
DECLARE
  v_grants bigint := 0;
  v_events bigint := 0;
  v_receipts bigint := 0;
BEGIN
  IF to_regclass('public.customer_authorization_grants') IS NOT NULL THEN
    SELECT count(*) INTO v_grants FROM public.customer_authorization_grants;
  END IF;
  IF to_regclass('public.customer_authorization_events') IS NOT NULL THEN
    SELECT count(*) INTO v_events FROM public.customer_authorization_events;
  END IF;
  IF to_regclass('public.customer_authorization_receipts') IS NOT NULL THEN
    SELECT count(*) INTO v_receipts FROM public.customer_authorization_receipts;
  END IF;

  IF v_grants > 0 OR v_events > 0 OR v_receipts > 0 THEN
    RAISE EXCEPTION '209 down refused: non-empty customer authorization history (grants=%, events=%, receipts=%)',
      v_grants, v_events, v_receipts;
  END IF;
END $$;

DO $$
DECLARE
  v_grants bigint := 0;
  v_events bigint := 0;
  v_receipts bigint := 0;
BEGIN
  IF to_regclass('public.customer_authorization_receipts') IS NOT NULL THEN
    LOCK TABLE public.customer_authorization_receipts IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_receipts FROM public.customer_authorization_receipts;
  END IF;
  IF to_regclass('public.customer_authorization_events') IS NOT NULL THEN
    LOCK TABLE public.customer_authorization_events IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_events FROM public.customer_authorization_events;
  END IF;
  IF to_regclass('public.customer_authorization_grants') IS NOT NULL THEN
    LOCK TABLE public.customer_authorization_grants IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_grants FROM public.customer_authorization_grants;
  END IF;

  IF v_grants > 0 OR v_events > 0 OR v_receipts > 0 THEN
    RAISE EXCEPTION '209 down refused: non-empty customer authorization history after lock (grants=%, events=%, receipts=%)',
      v_grants, v_events, v_receipts;
  END IF;
END $$;

DO $$
BEGIN
  IF to_regclass('public.customer_authorization_receipts') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS customer_authorization_receipts_worm ON public.customer_authorization_receipts;
  END IF;
  IF to_regclass('public.customer_authorization_events') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS customer_authorization_events_worm ON public.customer_authorization_events;
  END IF;
  IF to_regclass('public.customer_authorization_grants') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS customer_authorization_grants_monotonic ON public.customer_authorization_grants;
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.anonymise_opencode_customer_authorization(uuid);
DROP FUNCTION IF EXISTS public.withdraw_customer_authorization_grant(uuid, uuid, text, text, text);
DROP FUNCTION IF EXISTS public.record_customer_inference_instruction(uuid, uuid, uuid, integer, text, uuid, text, text, text);
DROP FUNCTION IF EXISTS public.issue_customer_authorization_grant(uuid, uuid, uuid, text, uuid, uuid, text, text, text[], text, text, text, text, text, timestamptz);
DROP FUNCTION IF EXISTS public.guard_customer_authorization_grant_monotonic();
DROP FUNCTION IF EXISTS public.guard_customer_authorization_worm();

DROP TABLE IF EXISTS public.customer_authorization_receipts;
DROP TABLE IF EXISTS public.customer_authorization_events;
DROP TABLE IF EXISTS public.customer_authorization_grants;

COMMIT;
