-- 213_opencode_offboarding_legal_hold_hardening.down.sql
-- Reverts migration 213 back to the migration 212 constraint and upsert_opencode_offboarding_state body.
-- Apply in reverse migration order: run 213.down.sql BEFORE 212.down.sql.

BEGIN;

SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.opencode_offboarding_states') IS NULL THEN
    RAISE EXCEPTION '213 down precondition failed: public.opencode_offboarding_states does not exist (run 213.down.sql before 212.down.sql)'
      USING ERRCODE = '42P01';
  END IF;

  ALTER TABLE public.opencode_offboarding_states
    DROP CONSTRAINT IF EXISTS opencode_offboarding_legal_hold_chk;

  ALTER TABLE public.opencode_offboarding_states
    ADD CONSTRAINT opencode_offboarding_legal_hold_chk CHECK (
      (
        legal_hold_active = false
        AND (
          legal_hold_released_at IS NULL
          OR legal_hold_set_at IS NULL
          OR legal_hold_released_at >= legal_hold_set_at
        )
      )
      OR (
        legal_hold_active = true
        AND legal_hold_reason_code IS NOT NULL
        AND legal_hold_reference_id IS NOT NULL
        AND legal_hold_set_at IS NOT NULL
        AND legal_hold_released_at IS NULL
      )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.upsert_opencode_offboarding_state(
  p_organization_id uuid,
  p_workspace_id uuid,
  p_actor_user_id uuid,
  p_actor_pseudonym_hmac text,
  p_event_type text,
  p_overall_status text,
  p_layer1_local_state text,
  p_layer2_provider_state text,
  p_layer3_settlement_state text,
  p_layer4_retention_state text,
  p_provider_revocation_target_at timestamptz,
  p_provider_revocation_confirmed_at timestamptz,
  p_payload_sha256 text
)
  RETURNS public.opencode_offboarding_states
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_existing public.opencode_offboarding_states;
  v_row public.opencode_offboarding_states;
  v_effective_overall text;
  v_completed_at timestamptz;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_offboarding: service role only' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.workspaces
     WHERE id = p_workspace_id
       AND organization_id = p_organization_id
  ) THEN
    RAISE EXCEPTION 'workspace does not belong to organization' USING ERRCODE = '42501';
  END IF;

  IF p_actor_user_id IS NULL OR NOT public.is_workspace_owner(p_workspace_id, p_actor_user_id) THEN
    RAISE EXCEPTION 'workspace owner required' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('opencode_offboarding:' || p_workspace_id::text));

  SELECT * INTO v_existing
    FROM public.opencode_offboarding_states
   WHERE workspace_id = p_workspace_id
   FOR UPDATE;

  v_effective_overall := p_overall_status;
  IF FOUND AND v_existing.legal_hold_active = true AND v_effective_overall = 'confirmed' THEN
    RAISE EXCEPTION 'opencode_offboarding: cannot confirm while legal hold is active' USING ERRCODE = '42501';
  END IF;

  IF v_effective_overall = 'confirmed' THEN
    IF p_layer1_local_state <> 'confirmed'
       OR p_layer2_provider_state <> 'confirmed'
       OR p_layer3_settlement_state <> 'confirmed'
       OR p_layer4_retention_state <> 'confirmed' THEN
      RAISE EXCEPTION 'opencode_offboarding: all 4 layers must be confirmed' USING ERRCODE = '22023';
    END IF;
    v_completed_at := now();
  ELSE
    v_completed_at := NULL;
  END IF;

  IF FOUND THEN
    UPDATE public.opencode_offboarding_states
       SET overall_status = v_effective_overall,
           layer1_local_state = p_layer1_local_state,
           layer2_provider_state = p_layer2_provider_state,
           layer3_settlement_state = p_layer3_settlement_state,
           layer4_retention_state = p_layer4_retention_state,
           provider_revocation_target_at = COALESCE(v_existing.provider_revocation_target_at, p_provider_revocation_target_at),
           provider_revocation_confirmed_at = COALESCE(p_provider_revocation_confirmed_at, v_existing.provider_revocation_confirmed_at),
           payload_sha256 = p_payload_sha256,
           updated_at = now(),
           completed_at = v_completed_at
     WHERE id = v_existing.id
     RETURNING * INTO v_row;
  ELSE
    INSERT INTO public.opencode_offboarding_states (
      organization_id,
      workspace_id,
      requested_by_user_id,
      requested_by_pseudonym_hmac,
      overall_status,
      layer1_local_state,
      layer2_provider_state,
      layer3_settlement_state,
      layer4_retention_state,
      provider_revocation_target_at,
      provider_revocation_confirmed_at,
      payload_sha256,
      requested_at,
      updated_at,
      completed_at
    ) VALUES (
      p_organization_id,
      p_workspace_id,
      p_actor_user_id,
      p_actor_pseudonym_hmac,
      v_effective_overall,
      p_layer1_local_state,
      p_layer2_provider_state,
      p_layer3_settlement_state,
      p_layer4_retention_state,
      COALESCE(p_provider_revocation_target_at, now() + interval '300 seconds'),
      p_provider_revocation_confirmed_at,
      p_payload_sha256,
      now(),
      now(),
      v_completed_at
    )
    RETURNING * INTO v_row;
  END IF;

  INSERT INTO public.opencode_offboarding_events (
    offboarding_state_id,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    event_type,
    overall_status,
    payload_sha256
  ) VALUES (
    v_row.id,
    v_row.organization_id,
    v_row.workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    p_event_type,
    v_row.overall_status,
    p_payload_sha256
  );

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.upsert_opencode_offboarding_state(uuid, uuid, uuid, text, text, text, text, text, text, text, timestamptz, timestamptz, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.upsert_opencode_offboarding_state(uuid, uuid, uuid, text, text, text, text, text, text, text, timestamptz, timestamptz, text)
  TO service_role;

COMMIT;
