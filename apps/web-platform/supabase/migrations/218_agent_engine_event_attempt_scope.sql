-- Forward-only. Keep OpenCode's opaque projection key separate from the
-- lifecycle UUID foreign key. Never cast, delete, or infer a historical key.
-- LAWFUL_BASIS: Art. 6(1)(f) GDPR, operational lineage as in migration 210.
-- RETENTION: unchanged. Events cascade with their bound run.
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.agent_engine_events') IS NULL
     OR to_regclass('public.agent_engine_events_projection_idempotency_uniq') IS NULL
     OR to_regprocedure('public.append_agent_engine_event_v2(uuid,text,integer,jsonb,text,uuid,uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'Apply OpenCode binding provenance (210) before separating attempt keys';
  END IF;
END $$;

LOCK TABLE public.agent_engine_events IN ACCESS EXCLUSIVE MODE;

DO $$
DECLARE
  key_type regtype;
  key_number smallint;
BEGIN
  SELECT atttypid, attnum INTO key_type, key_number FROM pg_catalog.pg_attribute
   WHERE attrelid = 'public.agent_engine_events'::regclass
     AND attname = 'attempt_id' AND NOT attisdropped;
  IF key_type = 'text'::regtype THEN
    -- PostgreSQL preserves the check, index and existing keys on rename.
    ALTER TABLE public.agent_engine_events RENAME COLUMN attempt_id TO opencode_attempt_id;
  ELSIF key_type = 'uuid'::regtype THEN
    -- A ledger with the legacy lifecycle migration may have run 210's
    -- ADD COLUMN IF NOT EXISTS against an existing UUID. Require its FK.
    IF NOT EXISTS (
      SELECT FROM pg_catalog.pg_constraint c
       WHERE c.conrelid = 'public.agent_engine_events'::regclass
         AND c.confrelid = to_regclass('public.agent_engine_attempts')
         AND c.contype = 'f' AND c.confdeltype = 'c' AND c.convalidated
         AND c.conkey = ARRAY[key_number]
         AND c.confkey = ARRAY[(SELECT attnum FROM pg_catalog.pg_attribute
                                 WHERE attrelid = c.confrelid AND attname = 'id')]
    ) OR EXISTS (
      SELECT FROM public.agent_engine_events
       WHERE attempt_id IS NOT NULL AND (projection_schema_version IS NOT NULL
         OR payload_sha256 IS NOT NULL OR reservation_id IS NOT NULL OR usage_event_id IS NOT NULL)
    ) THEN
      RAISE EXCEPTION 'Ambiguous lifecycle/projection keys, review schema and provenance before continuing';
    END IF;
    ALTER TABLE public.agent_engine_events ADD COLUMN opencode_attempt_id text
      CHECK (length(opencode_attempt_id) BETWEEN 1 AND 128);
    DROP INDEX public.agent_engine_events_projection_idempotency_uniq;
    CREATE UNIQUE INDEX agent_engine_events_projection_idempotency_uniq
      ON public.agent_engine_events (run_id, opencode_attempt_id, reservation_id, usage_event_id, projection_schema_version)
      NULLS NOT DISTINCT WHERE projection_schema_version IS NOT NULL;
  ELSE
    RAISE EXCEPTION 'Unknown agent_engine_events.attempt_id shape';
  END IF;
END $$;

-- Preserve the 210 RPC signature and replay semantics. Both lookup paths
-- and the insert must use the projection key, including after a unique race.
CREATE OR REPLACE FUNCTION public.append_agent_engine_event_v2(
  p_run_id uuid,
  p_event_id text,
  p_sequence integer,
  p_payload jsonb,
  p_attempt_id text,
  p_reservation_id uuid,
  p_usage_event_id uuid,
  p_projection_schema_version text,
  p_payload_sha256 text
)
  RETURNS public.agent_engine_events
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.agent_engine_events;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_binding_provenance: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_event_id IS NULL OR length(p_event_id) NOT BETWEEN 1 AND 256 THEN
    RAISE EXCEPTION 'event id is invalid' USING ERRCODE = '22023';
  END IF;
  IF p_sequence IS NULL OR p_sequence < 1 THEN
    RAISE EXCEPTION 'event sequence is invalid' USING ERRCODE = '22023';
  END IF;
  IF p_payload IS NULL OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'event payload object is required' USING ERRCODE = '22023';
  END IF;
  IF p_payload_sha256 IS NULL OR p_payload_sha256 !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'payload_sha256 must be a 64-char lowercase hex sha256' USING ERRCODE = '22023';
  END IF;

  -- Idempotent replay by exact projection key or event_id: identical (sequence, payload_sha256) returns existing receipt; conflict raises 23P01.
  IF p_projection_schema_version IS NOT NULL THEN
    SELECT e.* INTO v_row
      FROM public.agent_engine_events e
     WHERE e.run_id = p_run_id
       AND e.opencode_attempt_id IS NOT DISTINCT FROM p_attempt_id
       AND e.reservation_id IS NOT DISTINCT FROM p_reservation_id
       AND e.usage_event_id IS NOT DISTINCT FROM p_usage_event_id
       AND e.projection_schema_version = p_projection_schema_version;
    IF FOUND THEN
      IF v_row.sequence IS DISTINCT FROM p_sequence OR v_row.payload_sha256 IS DISTINCT FROM p_payload_sha256 THEN
        RAISE EXCEPTION 'projection key conflict with distinct sequence or payload digest' USING ERRCODE = '23P01';
      END IF;
      RETURN v_row;
    END IF;
  END IF;

  SELECT e.* INTO v_row
    FROM public.agent_engine_events e
   WHERE e.run_id = p_run_id
     AND e.event_id = p_event_id;
  IF FOUND THEN
    IF v_row.sequence IS DISTINCT FROM p_sequence OR v_row.payload_sha256 IS DISTINCT FROM p_payload_sha256 THEN
      RAISE EXCEPTION 'event key already maps to a different payload' USING ERRCODE = '23P01';
    END IF;
    RETURN v_row;
  END IF;

  BEGIN
    INSERT INTO public.agent_engine_events (
      run_id,
      event_id,
      sequence,
      payload,
      opencode_attempt_id,
      reservation_id,
      usage_event_id,
      projection_schema_version,
      payload_sha256
    ) VALUES (
      p_run_id,
      p_event_id,
      p_sequence,
      p_payload,
      p_attempt_id,
      p_reservation_id,
      p_usage_event_id,
      p_projection_schema_version,
      p_payload_sha256
    )
    RETURNING * INTO v_row;
  EXCEPTION WHEN unique_violation THEN
    IF p_projection_schema_version IS NOT NULL THEN
      SELECT e.* INTO v_row
        FROM public.agent_engine_events e
       WHERE e.run_id = p_run_id
         AND e.opencode_attempt_id IS NOT DISTINCT FROM p_attempt_id
         AND e.reservation_id IS NOT DISTINCT FROM p_reservation_id
         AND e.usage_event_id IS NOT DISTINCT FROM p_usage_event_id
         AND e.projection_schema_version = p_projection_schema_version;
      IF FOUND THEN
        IF v_row.sequence IS DISTINCT FROM p_sequence OR v_row.payload_sha256 IS DISTINCT FROM p_payload_sha256 THEN
          RAISE EXCEPTION 'projection key conflict with distinct sequence or payload digest' USING ERRCODE = '23P01';
        END IF;
        RETURN v_row;
      END IF;
    END IF;

    SELECT e.* INTO v_row
      FROM public.agent_engine_events e
     WHERE e.run_id = p_run_id
       AND e.event_id = p_event_id;
    IF FOUND THEN
      IF v_row.sequence IS DISTINCT FROM p_sequence OR v_row.payload_sha256 IS DISTINCT FROM p_payload_sha256 THEN
        RAISE EXCEPTION 'event key already maps to a different payload' USING ERRCODE = '23P01';
      END IF;
      RETURN v_row;
    END IF;

    RAISE EXCEPTION 'event key conflict with distinct sequence or payload digest' USING ERRCODE = '23P01';
  END;

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.append_agent_engine_event_v2(uuid, text, integer, jsonb, text, uuid, uuid, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.append_agent_engine_event_v2(uuid, text, integer, jsonb, text, uuid, uuid, text, text)
  TO service_role;
