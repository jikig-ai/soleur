-- 210_opencode_binding_provenance.down.sql
-- Reverts migration 210 (W07/W19/W44). Refuses while any v2 binding or v2 projection row exists.

BEGIN;

SET LOCAL lock_timeout = '5s';

-- Unlocked pre-check first (checks information_schema.columns so re-runs are idempotent without blocking).
DO $$
DECLARE
  v_runs bigint := 0;
  v_events bigint := 0;
  v_runs_pred text;
  v_events_pred text;
BEGIN
  IF to_regclass('public.agent_engine_events') IS NOT NULL THEN
    SELECT string_agg(format('%I IS NOT NULL', column_name), ' OR ')
      INTO v_events_pred
      FROM information_schema.columns
     WHERE table_schema = 'public'
       AND table_name = 'agent_engine_events'
       AND column_name IN (
         'projection_schema_version',
         'attempt_id',
         'reservation_id',
         'usage_event_id',
         'payload_sha256'
       );
    IF v_events_pred IS NOT NULL THEN
      EXECUTE 'SELECT count(*) FROM public.agent_engine_events WHERE ' || v_events_pred INTO v_events;
    END IF;
  END IF;

  IF to_regclass('public.agent_engine_runs') IS NOT NULL THEN
    SELECT string_agg(format('%I IS NOT NULL', column_name), ' OR ')
      INTO v_runs_pred
      FROM information_schema.columns
     WHERE table_schema = 'public'
       AND table_name = 'agent_engine_runs'
       AND column_name IN (
         'binding',
         'binding_schema_version',
         'binding_digest',
         'residency_policy_id',
         'authorization_grant_id'
       );
    IF v_runs_pred IS NOT NULL THEN
      EXECUTE 'SELECT count(*) FROM public.agent_engine_runs WHERE ' || v_runs_pred INTO v_runs;
    END IF;
  END IF;

  IF v_runs > 0 OR v_events > 0 THEN
    RAISE EXCEPTION '210 down refused: dependent v2 binding/projection rows exist (runs=%, events=%)',
      v_runs, v_events;
  END IF;
END $$;

-- Locked re-check acquiring child (agent_engine_events) BEFORE parent (agent_engine_runs) to eliminate TOCTOU and deadlock risk.
DO $$
DECLARE
  v_runs bigint := 0;
  v_events bigint := 0;
  v_runs_pred text;
  v_events_pred text;
BEGIN
  IF to_regclass('public.agent_engine_events') IS NOT NULL THEN
    LOCK TABLE public.agent_engine_events IN ACCESS EXCLUSIVE MODE;
    SELECT string_agg(format('%I IS NOT NULL', column_name), ' OR ')
      INTO v_events_pred
      FROM information_schema.columns
     WHERE table_schema = 'public'
       AND table_name = 'agent_engine_events'
       AND column_name IN (
         'projection_schema_version',
         'attempt_id',
         'reservation_id',
         'usage_event_id',
         'payload_sha256'
       );
    IF v_events_pred IS NOT NULL THEN
      EXECUTE 'SELECT count(*) FROM public.agent_engine_events WHERE ' || v_events_pred INTO v_events;
    END IF;
  END IF;

  IF to_regclass('public.agent_engine_runs') IS NOT NULL THEN
    LOCK TABLE public.agent_engine_runs IN ACCESS EXCLUSIVE MODE;
    SELECT string_agg(format('%I IS NOT NULL', column_name), ' OR ')
      INTO v_runs_pred
      FROM information_schema.columns
     WHERE table_schema = 'public'
       AND table_name = 'agent_engine_runs'
       AND column_name IN (
         'binding',
         'binding_schema_version',
         'binding_digest',
         'residency_policy_id',
         'authorization_grant_id'
       );
    IF v_runs_pred IS NOT NULL THEN
      EXECUTE 'SELECT count(*) FROM public.agent_engine_runs WHERE ' || v_runs_pred INTO v_runs;
    END IF;
  END IF;

  IF v_runs > 0 OR v_events > 0 THEN
    RAISE EXCEPTION '210 down refused: dependent v2 binding/projection rows exist after lock (runs=%, events=%)',
      v_runs, v_events;
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.append_agent_engine_event_v2(uuid, text, integer, jsonb, text, uuid, uuid, text, text);
DROP FUNCTION IF EXISTS public.bind_agent_engine_run_v2(uuid, text, uuid, text, text, uuid, text, text, text, jsonb, text, text, uuid, uuid);

DROP INDEX IF EXISTS public.agent_engine_events_projection_idempotency_uniq;

ALTER TABLE IF EXISTS public.agent_engine_events
  DROP COLUMN IF EXISTS payload_sha256,
  DROP COLUMN IF EXISTS projection_schema_version,
  DROP COLUMN IF EXISTS usage_event_id,
  DROP COLUMN IF EXISTS reservation_id,
  DROP COLUMN IF EXISTS attempt_id;

ALTER TABLE IF EXISTS public.agent_engine_runs
  DROP COLUMN IF EXISTS authorization_grant_id,
  DROP COLUMN IF EXISTS residency_policy_id,
  DROP COLUMN IF EXISTS binding_digest,
  DROP COLUMN IF EXISTS binding_schema_version,
  DROP COLUMN IF EXISTS binding;

COMMIT;
