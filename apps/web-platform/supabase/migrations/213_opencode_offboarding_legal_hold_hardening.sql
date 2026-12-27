-- 213_opencode_offboarding_legal_hold_hardening.sql
-- Stage-3 dark prep (Ref #14404, §Stage-2.5b, W38): additive legal-hold & revocation timestamp
-- hardening on top of immutable migration 212_opencode_offboarding_state.sql (#8583).
--   1. Tightens opencode_offboarding_legal_hold_chk so legal_hold_active = true enforces
--      layer4_retention_state <> 'confirmed' at the schema layer.
--   2. Hardens public.upsert_opencode_offboarding_state under its workspace advisory lock +
--      FOR UPDATE row lock so a stale pre-lock read cannot overwrite an active legal hold's
--      layer4_retention_state = 'pending' or promote overall_status, and clears
--      provider_revocation_confirmed_at whenever p_layer2_provider_state <> 'confirmed'.

SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.opencode_offboarding_states') IS NULL
     OR to_regclass('public.opencode_offboarding_events') IS NULL THEN
    RAISE EXCEPTION 'Precondition failed: migration 212 opencode_offboarding tables must exist'
      USING ERRCODE = '42P01',
            HINT = 'Apply migration 212_opencode_offboarding_state.sql before 213_opencode_offboarding_legal_hold_hardening.sql.';
  END IF;
END;
$$;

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
      AND layer4_retention_state <> 'confirmed'
      AND legal_hold_reason_code IS NOT NULL
      AND legal_hold_reference_id IS NOT NULL
      AND legal_hold_set_at IS NOT NULL
      AND legal_hold_released_at IS NULL
    )
  );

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
  v_effective_layer4 text;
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
  v_effective_layer4 := p_layer4_retention_state;
  IF FOUND AND v_existing.legal_hold_active = true THEN
    IF v_effective_overall = 'confirmed' THEN
      RAISE EXCEPTION 'opencode_offboarding: cannot confirm while legal hold is active' USING ERRCODE = '42501';
    END IF;
    -- Under advisory lock + FOR UPDATE, never let a stale pre-lock read overwrite
    -- an active legal hold's layer4_retention_state='pending' or promote overall_status.
    v_effective_layer4 := 'pending';
    IF v_effective_overall <> 'failed' THEN
      v_effective_overall := 'pending';
    END IF;
  END IF;

  IF v_effective_overall = 'confirmed' THEN
    IF p_layer1_local_state <> 'confirmed'
       OR p_layer2_provider_state <> 'confirmed'
       OR p_layer3_settlement_state <> 'confirmed'
       OR v_effective_layer4 <> 'confirmed' THEN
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
           layer4_retention_state = v_effective_layer4,
           provider_revocation_target_at = COALESCE(v_existing.provider_revocation_target_at, p_provider_revocation_target_at),
           provider_revocation_confirmed_at = CASE
             WHEN p_layer2_provider_state = 'confirmed'
               THEN COALESCE(p_provider_revocation_confirmed_at, v_existing.provider_revocation_confirmed_at)
             ELSE NULL
           END,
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
      v_effective_layer4,
      COALESCE(p_provider_revocation_target_at, now() + interval '300 seconds'),
      CASE
        WHEN p_layer2_provider_state = 'confirmed' THEN p_provider_revocation_confirmed_at
        ELSE NULL
      END,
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
