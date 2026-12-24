-- 212_opencode_offboarding_state.down.sql
-- Reverts migration 212 (W38). Refuses while any offboarding state or offboarding event exists.

BEGIN;

SET LOCAL lock_timeout = '5s';

DO $$
DECLARE
  v_states bigint := 0;
  v_events bigint := 0;
BEGIN
  IF to_regclass('public.opencode_offboarding_states') IS NOT NULL THEN
    SELECT count(*) INTO v_states FROM public.opencode_offboarding_states;
  END IF;
  IF to_regclass('public.opencode_offboarding_events') IS NOT NULL THEN
    SELECT count(*) INTO v_events FROM public.opencode_offboarding_events;
  END IF;

  IF v_states > 0 OR v_events > 0 THEN
    RAISE EXCEPTION '212 down refused: non-empty offboarding history (states=%, events=%)',
      v_states, v_events;
  END IF;
END $$;

DO $$
DECLARE
  v_states bigint := 0;
  v_events bigint := 0;
BEGIN
  IF to_regclass('public.opencode_offboarding_events') IS NOT NULL THEN
    LOCK TABLE public.opencode_offboarding_events IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_events FROM public.opencode_offboarding_events;
  END IF;
  IF to_regclass('public.opencode_offboarding_states') IS NOT NULL THEN
    LOCK TABLE public.opencode_offboarding_states IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_states FROM public.opencode_offboarding_states;
  END IF;

  IF v_states > 0 OR v_events > 0 THEN
    RAISE EXCEPTION '212 down refused: non-empty offboarding history after lock (states=%, events=%)',
      v_states, v_events;
  END IF;
END $$;

DO $$
BEGIN
  IF to_regclass('public.opencode_offboarding_events') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS opencode_offboarding_events_worm ON public.opencode_offboarding_events;
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.anonymise_opencode_all_with_legal_hold_guard(uuid);
DROP FUNCTION IF EXISTS public.set_opencode_legal_hold(uuid, uuid, boolean, text, text, text, text);
DROP FUNCTION IF EXISTS public.upsert_opencode_offboarding_state(uuid, uuid, uuid, text, text, text, text, text, text, text, timestamptz, timestamptz, text);
DROP FUNCTION IF EXISTS public.has_active_opencode_legal_hold_for_user(uuid);
DROP FUNCTION IF EXISTS public.read_opencode_offboarding_state(uuid);
DROP FUNCTION IF EXISTS public.read_opencode_cap_status(uuid, text);
DROP FUNCTION IF EXISTS public.read_opencode_authorization_grants(uuid, uuid);
DROP FUNCTION IF EXISTS public.read_opencode_active_residency_policy(uuid);
DROP FUNCTION IF EXISTS public.read_opencode_workspace_presence(uuid);
DROP FUNCTION IF EXISTS public.guard_opencode_offboarding_events_worm();

DROP TABLE IF EXISTS public.opencode_offboarding_events;
DROP TABLE IF EXISTS public.opencode_offboarding_states;

COMMIT;
