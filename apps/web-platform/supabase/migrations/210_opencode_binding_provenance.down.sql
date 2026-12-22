-- 210_opencode_binding_provenance.down.sql
-- Reverts migration 210 (W07/W19/W44). Refuses while any v2 binding or v2 projection row exists.

BEGIN;

SET LOCAL lock_timeout = '5s';

DO $$
DECLARE
  v_runs bigint := 0;
  v_events bigint := 0;
BEGIN
  -- Acquire ACCESS EXCLUSIVE locks before counting to eliminate TOCTOU races prior to DROP COLUMN.
  IF to_regclass('public.agent_engine_runs') IS NOT NULL THEN
    LOCK TABLE public.agent_engine_runs IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_runs
      FROM public.agent_engine_runs
     WHERE binding IS NOT NULL
        OR binding_schema_version IS NOT NULL
        OR binding_digest IS NOT NULL
        OR residency_policy_id IS NOT NULL
        OR authorization_grant_id IS NOT NULL;
  END IF;
  IF to_regclass('public.agent_engine_events') IS NOT NULL THEN
    LOCK TABLE public.agent_engine_events IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_events
      FROM public.agent_engine_events
     WHERE projection_schema_version IS NOT NULL
        OR attempt_id IS NOT NULL
        OR reservation_id IS NOT NULL
        OR usage_event_id IS NOT NULL
        OR payload_sha256 IS NOT NULL;
  END IF;

  IF v_runs > 0 OR v_events > 0 THEN
    RAISE EXCEPTION '210 down refused: dependent v2 binding/projection rows exist (runs=%, events=%)',
      v_runs, v_events;
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.append_agent_engine_event_v2(uuid, text, integer, jsonb, text, uuid, uuid, text, text);
DROP FUNCTION IF EXISTS public.bind_agent_engine_run_v2(uuid, text, uuid, text, text, uuid, text, text, text, jsonb, text, text, uuid, uuid);

DROP INDEX IF EXISTS public.agent_engine_events_projection_idempotency_uniq;

ALTER TABLE public.agent_engine_events
  DROP COLUMN IF EXISTS payload_sha256,
  DROP COLUMN IF EXISTS projection_schema_version,
  DROP COLUMN IF EXISTS usage_event_id,
  DROP COLUMN IF EXISTS reservation_id,
  DROP COLUMN IF EXISTS attempt_id;

ALTER TABLE public.agent_engine_runs
  DROP COLUMN IF EXISTS authorization_grant_id,
  DROP COLUMN IF EXISTS residency_policy_id,
  DROP COLUMN IF EXISTS binding_digest,
  DROP COLUMN IF EXISTS binding_schema_version,
  DROP COLUMN IF EXISTS binding;

COMMIT;
