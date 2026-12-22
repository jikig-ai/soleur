-- 210_opencode_binding_provenance.sql
-- Stage-2 PR C / W44 + W07 + W19 (CTO T47a): Additive canonical binding envelope on agent_engine_runs
-- and idempotent remote projection columns on agent_engine_events. Preserves legacy bind_agent_engine_run
-- and append_agent_engine_event RPCs unchanged during expand phase; preserves mig 141 soleur.engine_binding_rpc guard.
--
-- LAWFUL_BASIS: Art. 6(1)(b) GDPR (selected execution provenance) & Art. 6(1)(f) GDPR (operational lineage).
-- Transaction wrapping: NO top-level BEGIN/COMMIT.

SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.agent_engine_runs') IS NULL
     OR to_regclass('public.agent_engine_events') IS NULL
     OR to_regclass('public.conversations') IS NULL
     OR to_regclass('public.opencode_residency_policies') IS NULL
     OR to_regclass('public.customer_authorization_grants') IS NULL THEN
    RAISE EXCEPTION USING
      MESSAGE = 'Migration 210 precondition failed: agent_engine_runs, agent_engine_events, conversations, opencode_residency_policies (208), and customer_authorization_grants (209) must exist before 210',
      HINT = 'Apply migrations 138, 141, 208, and 209 before 210_opencode_binding_provenance.sql.';
  END IF;
END $$;

-- Additive nullable columns on agent_engine_runs (old rows remain readable for display/safe-lifecycle only).
ALTER TABLE public.agent_engine_runs
  ADD COLUMN IF NOT EXISTS binding jsonb NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — canonical RFC 8785 binding envelope
  ADD COLUMN IF NOT EXISTS binding_schema_version text NULL CHECK (binding_schema_version IS NULL OR length(binding_schema_version) BETWEEN 1 AND 64), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — binding envelope schema version
  ADD COLUMN IF NOT EXISTS binding_digest text NULL CHECK (binding_digest IS NULL OR binding_digest ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — domain-separated SHA-256 of binding JSON
  ADD COLUMN IF NOT EXISTS residency_policy_id uuid NULL REFERENCES public.opencode_residency_policies(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — authoritative residency policy reference
  ADD COLUMN IF NOT EXISTS authorization_grant_id uuid NULL REFERENCES public.customer_authorization_grants(id) ON DELETE RESTRICT; -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — bound customer authorization grant

-- Additive nullable projection columns on agent_engine_events (W19 idempotent non-financial remote projection).
ALTER TABLE public.agent_engine_events
  ADD COLUMN IF NOT EXISTS attempt_id text NULL CHECK (attempt_id IS NULL OR length(attempt_id) BETWEEN 1 AND 128), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — original attempt correlation
  ADD COLUMN IF NOT EXISTS reservation_id uuid NULL, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — original cap reservation correlation
  ADD COLUMN IF NOT EXISTS usage_event_id uuid NULL, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — authoritative usage event correlation
  ADD COLUMN IF NOT EXISTS projection_schema_version text NULL CHECK (projection_schema_version IS NULL OR length(projection_schema_version) BETWEEN 1 AND 64), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — projection schema version
  ADD COLUMN IF NOT EXISTS payload_sha256 text NULL CHECK (payload_sha256 IS NULL OR payload_sha256 ~ '^[0-9a-f]{64}$'); -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — canonical payload digest for replay idempotency

CREATE UNIQUE INDEX IF NOT EXISTS agent_engine_events_projection_idempotency_uniq
  ON public.agent_engine_events (run_id, attempt_id, reservation_id, usage_event_id, projection_schema_version)
  NULLS NOT DISTINCT
  WHERE projection_schema_version IS NOT NULL;

CREATE OR REPLACE FUNCTION public.bind_agent_engine_run_v2(
  p_workspace_id uuid,
  p_execution_kind text,
  p_conversation_id uuid,
  p_routine_id text,
  p_routine_run_id text,
  p_created_by uuid,
  p_engine_id text,
  p_auth_mode text,
  p_adapter_version text,
  p_binding jsonb,
  p_binding_schema_version text,
  p_binding_digest text,
  p_residency_policy_id uuid,
  p_authorization_grant_id uuid
)
  RETURNS public.agent_engine_runs
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.agent_engine_runs;
BEGIN
  IF auth.role() = 'service_role' THEN
    IF NOT public.is_workspace_member(p_workspace_id, p_created_by) THEN
      RAISE EXCEPTION 'workspace creator membership required' USING ERRCODE = '42501';
    END IF;
  ELSIF NOT public.is_workspace_member(p_workspace_id, auth.uid()) THEN
    RAISE EXCEPTION 'workspace membership required' USING ERRCODE = '42501';
  END IF;

  IF auth.role() <> 'service_role' AND p_created_by IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'created_by must match authenticated user' USING ERRCODE = '42501';
  END IF;

  IF p_conversation_id IS NOT NULL AND NOT EXISTS (
    SELECT 1
      FROM public.conversations
     WHERE id = p_conversation_id
       AND workspace_id = p_workspace_id
       AND user_id = p_created_by
  ) THEN
    RAISE EXCEPTION 'conversation ownership required' USING ERRCODE = '42501';
  END IF;

  IF p_residency_policy_id IS NOT NULL AND NOT EXISTS (
    SELECT 1
      FROM public.opencode_residency_policies
     WHERE id = p_residency_policy_id
       AND workspace_id = p_workspace_id
  ) THEN
    RAISE EXCEPTION 'residency_policy_id does not belong to workspace' USING ERRCODE = '42501';
  END IF;

  IF p_authorization_grant_id IS NOT NULL AND NOT EXISTS (
    SELECT 1
      FROM public.customer_authorization_grants
     WHERE id = p_authorization_grant_id
       AND workspace_id = p_workspace_id
  ) THEN
    RAISE EXCEPTION 'authorization_grant_id does not belong to workspace' USING ERRCODE = '42501';
  END IF;

  IF p_binding IS NULL OR jsonb_typeof(p_binding) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'binding envelope object is required' USING ERRCODE = '22023';
  END IF;

  IF p_binding_digest IS NULL OR p_binding_digest !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'binding_digest must be a 64-char lowercase hex sha256' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.agent_engine_runs (
    workspace_id,
    execution_kind,
    conversation_id,
    routine_id,
    routine_run_id,
    engine_id,
    auth_mode,
    adapter_version,
    status,
    created_by,
    binding,
    binding_schema_version,
    binding_digest,
    residency_policy_id,
    authorization_grant_id
  ) VALUES (
    p_workspace_id,
    p_execution_kind,
    p_conversation_id,
    p_routine_id,
    p_routine_run_id,
    p_engine_id,
    p_auth_mode,
    p_adapter_version,
    'queued',
    p_created_by,
    p_binding,
    p_binding_schema_version,
    p_binding_digest,
    p_residency_policy_id,
    p_authorization_grant_id
  )
  RETURNING * INTO v_row;

  -- Preserve migration 141's soleur.engine_binding_rpc guard when marking the conversation bound.
  IF p_conversation_id IS NOT NULL THEN
    PERFORM set_config('soleur.engine_binding_rpc', '1', true);
    UPDATE public.conversations
       SET engine_binding_state = 'bound'
     WHERE id = p_conversation_id
       AND user_id = p_created_by;
  END IF;

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.bind_agent_engine_run_v2(uuid, text, uuid, text, text, uuid, text, text, text, jsonb, text, text, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.bind_agent_engine_run_v2(uuid, text, uuid, text, text, uuid, text, text, text, jsonb, text, text, uuid, uuid)
  TO authenticated, service_role;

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

  IF auth.role() <> 'service_role' AND NOT EXISTS (
    SELECT 1
      FROM public.agent_engine_runs r
     WHERE r.id = p_run_id
       AND public.is_workspace_member(r.workspace_id, auth.uid())
  ) THEN
    RAISE EXCEPTION 'workspace membership required' USING ERRCODE = '42501';
  END IF;

  -- Idempotent replay by exact projection key or event_id: identical digest returns existing receipt; conflict raises 23P01.
  IF p_projection_schema_version IS NOT NULL THEN
    SELECT e.* INTO v_row
      FROM public.agent_engine_events e
     WHERE e.run_id = p_run_id
       AND e.attempt_id IS NOT DISTINCT FROM p_attempt_id
       AND e.reservation_id IS NOT DISTINCT FROM p_reservation_id
       AND e.usage_event_id IS NOT DISTINCT FROM p_usage_event_id
       AND e.projection_schema_version = p_projection_schema_version;
    IF FOUND THEN
      IF v_row.payload_sha256 IS DISTINCT FROM p_payload_sha256 THEN
        RAISE EXCEPTION 'projection key conflict with distinct payload digest' USING ERRCODE = '23P01';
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

  INSERT INTO public.agent_engine_events (
    run_id,
    event_id,
    sequence,
    payload,
    attempt_id,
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

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.append_agent_engine_event_v2(uuid, text, integer, jsonb, text, uuid, uuid, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.append_agent_engine_event_v2(uuid, text, integer, jsonb, text, uuid, uuid, text, text)
  TO authenticated, service_role;
