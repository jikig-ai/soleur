-- 204_factory_orchestrator_state.down.sql
-- Reverts migration 204 (Ref #14038, Ref #14053, PA-42): drops the twelve service_role-only
-- SECURITY DEFINER RPCs and the three Factory Orchestrator state tables in reverse FK order.
--
-- REFUSES while any row exists in any of the three tables so durable run state, ADR-309 approvals,
-- and AuthorizedActionIntent records are never dropped silently.
--
-- Order: revert app callers (account-delete.ts step 3.9996), run 205_factory_orchestrator_state_hardening.down.sql,
-- and delete supabase/verify/204_factory_orchestrator_state.sql first, then run:
-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 204_factory_orchestrator_state.down.sql
-- After a hand-run down, reload PostgREST schema cache: NOTIFY pgrst, 'reload schema';

BEGIN;

SET LOCAL lock_timeout = '5s';

-- 1. Fast unlocked pre-check across all 3 tables.
DO $$
DECLARE
  v_runs bigint := 0;
  v_approvals bigint := 0;
  v_intents bigint := 0;
BEGIN
  IF to_regclass('public.factory_runs') IS NOT NULL THEN
    SELECT count(*) INTO v_runs FROM public.factory_runs;
  END IF;
  IF to_regclass('public.factory_approvals') IS NOT NULL THEN
    SELECT count(*) INTO v_approvals FROM public.factory_approvals;
  END IF;
  IF to_regclass('public.factory_action_intents') IS NOT NULL THEN
    SELECT count(*) INTO v_intents FROM public.factory_action_intents;
  END IF;

  IF v_runs > 0 OR v_approvals > 0 OR v_intents > 0 THEN
    RAISE EXCEPTION '204 down refused: non-empty factory orchestrator store(s) (runs=%, approvals=%, intents=%)',
      v_runs, v_approvals, v_intents;
  END IF;
END $$;

-- 2. Lock all 3 tables in ACCESS EXCLUSIVE MODE and re-count atomically before dropping.
DO $$
DECLARE
  v_runs bigint := 0;
  v_approvals bigint := 0;
  v_intents bigint := 0;
BEGIN
  IF to_regclass('public.factory_action_intents') IS NOT NULL THEN
    LOCK TABLE public.factory_action_intents IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_intents FROM public.factory_action_intents;
  END IF;
  IF to_regclass('public.factory_approvals') IS NOT NULL THEN
    LOCK TABLE public.factory_approvals IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_approvals FROM public.factory_approvals;
  END IF;
  IF to_regclass('public.factory_runs') IS NOT NULL THEN
    LOCK TABLE public.factory_runs IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_runs FROM public.factory_runs;
  END IF;

  IF v_runs > 0 OR v_approvals > 0 OR v_intents > 0 THEN
    RAISE EXCEPTION '204 down refused: non-empty factory orchestrator store(s) (runs=%, approvals=%, intents=%)',
      v_runs, v_approvals, v_intents;
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.purge_expired_factory_orchestrator_state(integer);
DROP FUNCTION IF EXISTS public.factory_export_user_state(text);
DROP FUNCTION IF EXISTS public.factory_erase_tenant_state(text, text, boolean);
DROP FUNCTION IF EXISTS public.factory_transition_action_intent(text, text, bigint, bigint);
DROP FUNCTION IF EXISTS public.factory_consume_approval_and_create_intent(jsonb);
DROP FUNCTION IF EXISTS public.factory_invalidate_approvals_on_head_sha_change(text, text, timestamptz);
DROP FUNCTION IF EXISTS public.factory_decide_approval(text, text, text, timestamptz);
DROP FUNCTION IF EXISTS public.factory_create_approval(jsonb);
DROP FUNCTION IF EXISTS public.factory_list_active_runs_by_tenant(text, integer);
DROP FUNCTION IF EXISTS public.factory_transition_run(text, integer, jsonb);
DROP FUNCTION IF EXISTS public.factory_create_run(jsonb);
DROP FUNCTION IF EXISTS public.factory_get_run(text);

DROP TABLE IF EXISTS public.factory_action_intents;
DROP TABLE IF EXISTS public.factory_approvals;
DROP TABLE IF EXISTS public.factory_runs;

COMMIT;
