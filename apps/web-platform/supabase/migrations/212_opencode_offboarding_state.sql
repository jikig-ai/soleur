-- 212_opencode_offboarding_state.sql
-- Stage-2.5b / W38 (Ref #14404, ADR-349, CLO C1-C8): Dark-at-merge OpenCode offboarding state machine,
-- WORM offboarding audit events, 6 narrow service_role STABLE read-back RPCs across migrations 207-212,
-- CLO GDPR Art. 17(3)(e) legal-hold preservation across all 14 users-FK tables, and atomic advisory-locked
-- reverse-topological Art. 17 anonymisation (212 -> 211 -> 209 -> 208 -> 207).
--
-- LAWFUL_BASIS: Art. 6(1)(b)/(c)/(f) GDPR & Art. 17(3)(e) GDPR (offboarding lifecycle, legal-claims preservation, and 7-year pseudonymised audit).
-- RETENTION: opencode_offboarding_states retained for active/held lifecycle + 90-day post-completion/post-release operational window before pre-enablement purge job; opencode_offboarding_events retained up to 7 years pseudonymised (OD-12 / French Code civil Art. 2224 & LPF Art. L102 B). Zero rows while dark.
-- Transaction wrapping: NO top-level BEGIN/COMMIT.

SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.organizations') IS NULL
     OR to_regclass('public.workspaces') IS NULL
     OR to_regclass('public.users') IS NULL
     OR to_regclass('public.api_key_versions') IS NULL
     OR to_regclass('public.opencode_residency_policies') IS NULL
     OR to_regclass('public.customer_authorization_grants') IS NULL
     OR to_regclass('public.opencode_budget_policies') IS NULL
     OR to_regclass('public.opencode_cap_reservations') IS NULL
     OR to_regclass('public.opencode_usage_events') IS NULL THEN
    RAISE EXCEPTION USING
      MESSAGE = 'Migration 212 precondition failed: organizations, workspaces, users, and OpenCode migrations 207, 208, 209, and 211 must exist before 212',
      HINT = 'Apply migrations 207, 208, 209, and 211 before 212_opencode_offboarding_state.sql.';
  END IF;
END $$;

-- RETENTION: active/held lifecycle + 90-day post-completion/post-release operational window before pre-enablement purge job; zero rows while dark.
CREATE TABLE IF NOT EXISTS public.opencode_offboarding_states (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), -- LAWFUL_BASIS: Art. 6(1)(b)/(c) GDPR — offboarding state record identifier
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL UNIQUE REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — workspace tenancy binding (one authoritative state row per workspace)
  requested_by_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b)/(c) GDPR — requesting owner identity; nulled on Art. 17 anonymisation
  requested_by_pseudonym_hmac text NULL CHECK (requested_by_pseudonym_hmac IS NULL OR requested_by_pseudonym_hmac ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) & Art. 17(3)(b)/(e) GDPR — ADR-029 pseudonymised accountability digest
  overall_status text NOT NULL DEFAULT 'requested' CHECK (overall_status IN ('requested', 'pending', 'confirmed', 'failed', 'unknown')), -- LAWFUL_BASIS: Art. 6(1)(b)/(c) GDPR — 4-layer composite offboarding status
  layer1_local_state text NOT NULL DEFAULT 'pending' CHECK (layer1_local_state IN ('pending', 'confirmed', 'partial', 'unknown', 'failed')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — Layer 1 local credential/grant teardown status
  layer2_provider_state text NOT NULL DEFAULT 'unknown' CHECK (layer2_provider_state IN ('pending', 'confirmed', 'partial', 'unknown', 'failed')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — Layer 2 customer-direct OpenRouter key revocation checkpoint status
  layer3_settlement_state text NOT NULL DEFAULT 'pending' CHECK (layer3_settlement_state IN ('pending', 'confirmed', 'partial', 'unknown', 'failed')), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — Layer 3 cross-period cap settlement/unknown-exposure status
  layer4_retention_state text NOT NULL DEFAULT 'pending' CHECK (layer4_retention_state IN ('pending', 'confirmed', 'partial', 'unknown', 'failed')), -- LAWFUL_BASIS: Art. 6(1)(c)/(f) GDPR — Layer 4 retention & legal-hold posture
  provider_revocation_target_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — 300-second customer-direct OpenRouter revocation checkpoint target
  provider_revocation_confirmed_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — timestamp of explicit customer OpenRouter revocation confirmation
  legal_hold_active boolean NOT NULL DEFAULT false, -- LAWFUL_BASIS: Art. 6(1)(c)/(f) & Art. 17(3)(e) GDPR — CLO legal preservation hold flag
  legal_hold_reason_code text NULL CHECK (legal_hold_reason_code IS NULL OR legal_hold_reason_code IN ('litigation_hold', 'regulatory_inquiry', 'dispute_preservation', 'clo_hold')), -- LAWFUL_BASIS: Art. 6(1)(c)/(f) & Art. 17(3)(e) GDPR — closed enum legal-hold category (never exposed to customer DTO)
  legal_hold_reference_id text NULL CHECK (legal_hold_reference_id IS NULL OR legal_hold_reference_id ~ '^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$'), -- LAWFUL_BASIS: Art. 6(1)(c)/(f) & Art. 17(3)(e) GDPR — opaque internal matter reference (forbids whitespace, email, and narrative PII)
  legal_hold_set_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(c)/(f) & Art. 17(3)(e) GDPR — legal-hold activation timestamp
  legal_hold_released_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(c)/(f) & Art. 17(3)(e) GDPR — legal-hold release timestamp
  payload_sha256 text NOT NULL CHECK (payload_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — canonical RFC 8785 transition digest
  requested_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(b)/(c) GDPR — initial offboarding request timestamp
  updated_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — latest transition timestamp
  completed_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(b)/(c) GDPR — 4-layer confirmed completion timestamp
  CONSTRAINT opencode_offboarding_confirmed_guard_chk CHECK (
    overall_status <> 'confirmed'
    OR (
      legal_hold_active = false
      AND layer1_local_state = 'confirmed'
      AND layer2_provider_state = 'confirmed'
      AND layer3_settlement_state = 'confirmed'
      AND layer4_retention_state = 'confirmed'
      AND completed_at IS NOT NULL
    )
  ),
  CONSTRAINT opencode_offboarding_legal_hold_chk CHECK (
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
  )
);

CREATE INDEX IF NOT EXISTS opencode_offboarding_states_requested_by_idx
  ON public.opencode_offboarding_states (requested_by_user_id)
  WHERE requested_by_user_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS opencode_offboarding_states_legal_hold_idx
  ON public.opencode_offboarding_states (workspace_id)
  WHERE legal_hold_active = true;

-- RETENTION: 7 years pseudonymised per OD-12 / French Code civil Art. 2224 & LPF Art. L102 B; zero rows while dark.
CREATE TABLE IF NOT EXISTS public.opencode_offboarding_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — WORM offboarding audit sequence
  offboarding_state_id uuid NOT NULL REFERENCES public.opencode_offboarding_states(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — parent offboarding state record
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — workspace tenancy binding
  actor_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — acting user identity; nulled under Art. 17 WORM carve-out
  actor_pseudonym_hmac text NULL CHECK (actor_pseudonym_hmac IS NULL OR actor_pseudonym_hmac ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) & Art. 17(3)(b)/(e) GDPR — ADR-029 pseudonymised actor digest
  event_type text NOT NULL CHECK (event_type IN (
    'OFFBOARDING_REQUESTED',
    'LOCAL_TEARDOWN_RECORDED',
    'PROVIDER_CHECKPOINT_RECORDED',
    'PROVIDER_REVOCATION_FAILED',
    'SETTLEMENT_CHECKED',
    'LEGAL_HOLD_SET',
    'LEGAL_HOLD_RELEASED',
    'OFFBOARDING_CONFIRMED',
    'OFFBOARDING_FAILED',
    'ART17_ANONYMISED'
  )), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — offboarding lifecycle audit event type
  overall_status text NOT NULL CHECK (overall_status IN ('requested', 'pending', 'confirmed', 'failed', 'unknown')), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — composite status snapshot at transition time
  payload_sha256 text NOT NULL CHECK (payload_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — canonical event digest
  created_at timestamptz NOT NULL DEFAULT now() -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — append-only event timestamp
);

CREATE INDEX IF NOT EXISTS opencode_offboarding_events_state_idx
  ON public.opencode_offboarding_events (offboarding_state_id, id DESC);

CREATE INDEX IF NOT EXISTS opencode_offboarding_events_actor_user_idx
  ON public.opencode_offboarding_events (actor_user_id)
  WHERE actor_user_id IS NOT NULL;

ALTER TABLE public.opencode_offboarding_states ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.opencode_offboarding_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.opencode_offboarding_states FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.opencode_offboarding_events FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE public.opencode_offboarding_events_id_seq FROM PUBLIC, anon, authenticated, service_role;

-- soleur:no-data-api: public.opencode_offboarding_states — service-role RPC-only offboarding state machine; zero data-API privileges
-- soleur:no-data-api: public.opencode_offboarding_events — service-role RPC-only WORM offboarding audit log; zero data-API privileges
-- soleur:no-data-api: public.opencode_offboarding_events_id_seq — owned by RPC-only WORM offboarding events table; zero data-API sequence privileges

CREATE OR REPLACE FUNCTION public.guard_opencode_offboarding_events_worm()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'opencode offboarding events ledger is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'UPDATE' THEN
    IF current_setting('app.worm_bypass', true) = '1'
       AND NEW.actor_user_id IS NULL
       AND (to_jsonb(NEW) - 'actor_user_id') = (to_jsonb(OLD) - 'actor_user_id') THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'opencode offboarding events ledger is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_opencode_offboarding_events_worm()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS opencode_offboarding_events_worm ON public.opencode_offboarding_events;
CREATE TRIGGER opencode_offboarding_events_worm
  BEFORE UPDATE OR DELETE ON public.opencode_offboarding_events
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_opencode_offboarding_events_worm();

-- =============================================================================
-- 6 STABLE SECURITY DEFINER Read-Back RPCs (zero ciphertext, zero WAL writes)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.read_opencode_workspace_presence(p_workspace_id uuid)
  RETURNS jsonb
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_cred boolean := false;
  v_leases boolean := false;
  v_residency boolean := false;
  v_grants boolean := false;
  v_budget boolean := false;
  v_res boolean := false;
  v_usage boolean := false;
  v_offboard boolean := false;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_offboarding: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_workspace_id IS NULL THEN
    RETURN jsonb_build_object(
      'hasAnyRows', false,
      'hasCredentialVersions', false,
      'hasLeases', false,
      'hasResidencyPolicies', false,
      'hasAuthorizationGrants', false,
      'hasBudgetPolicies', false,
      'hasCapReservations', false,
      'hasUsageEvents', false,
      'hasOffboardingState', false
    );
  END IF;

  SELECT EXISTS (SELECT 1 FROM public.api_key_versions WHERE workspace_id = p_workspace_id) INTO v_cred;
  SELECT EXISTS (SELECT 1 FROM public.api_key_leases WHERE workspace_id = p_workspace_id) INTO v_leases;
  SELECT EXISTS (SELECT 1 FROM public.opencode_residency_policies WHERE workspace_id = p_workspace_id) INTO v_residency;
  SELECT EXISTS (SELECT 1 FROM public.customer_authorization_grants WHERE workspace_id = p_workspace_id) INTO v_grants;
  SELECT EXISTS (SELECT 1 FROM public.opencode_budget_policies WHERE workspace_id = p_workspace_id) INTO v_budget;
  SELECT EXISTS (SELECT 1 FROM public.opencode_cap_reservations WHERE workspace_id = p_workspace_id) INTO v_res;
  SELECT EXISTS (SELECT 1 FROM public.opencode_usage_events WHERE workspace_id = p_workspace_id) INTO v_usage;
  SELECT EXISTS (SELECT 1 FROM public.opencode_offboarding_states WHERE workspace_id = p_workspace_id) INTO v_offboard;

  RETURN jsonb_build_object(
    'hasAnyRows', (v_cred OR v_leases OR v_residency OR v_grants OR v_budget OR v_res OR v_usage OR v_offboard),
    'hasCredentialVersions', v_cred,
    'hasLeases', v_leases,
    'hasResidencyPolicies', v_residency,
    'hasAuthorizationGrants', v_grants,
    'hasBudgetPolicies', v_budget,
    'hasCapReservations', v_res,
    'hasUsageEvents', v_usage,
    'hasOffboardingState', v_offboard
  );
END;
$$;

REVOKE ALL ON FUNCTION public.read_opencode_workspace_presence(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.read_opencode_workspace_presence(uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.read_opencode_active_residency_policy(p_workspace_id uuid)
  RETURNS SETOF public.opencode_residency_policies
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_residency_policy: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_workspace_id IS NULL THEN
    RETURN;
  END IF;

  RETURN QUERY
    SELECT *
      FROM public.opencode_residency_policies
     WHERE workspace_id = p_workspace_id
       AND is_active = true
     LIMIT 1;
END;
$$;

REVOKE ALL ON FUNCTION public.read_opencode_active_residency_policy(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.read_opencode_active_residency_policy(uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.read_opencode_authorization_grants(
  p_workspace_id uuid,
  p_grant_id uuid DEFAULT NULL
)
  RETURNS SETOF public.customer_authorization_grants
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'customer_authorization: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_workspace_id IS NULL THEN
    RETURN;
  END IF;

  RETURN QUERY
    SELECT *
      FROM public.customer_authorization_grants
     WHERE workspace_id = p_workspace_id
       AND (p_grant_id IS NULL OR id = p_grant_id)
     ORDER BY created_at DESC;
END;
$$;

REVOKE ALL ON FUNCTION public.read_opencode_authorization_grants(uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.read_opencode_authorization_grants(uuid, uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.read_opencode_cap_status(
  p_workspace_id uuid,
  p_billing_period_yyyymm text
)
  RETURNS jsonb
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_policy public.opencode_budget_policies;
  v_has_policy boolean := false;
  v_effective_exposure bigint := 0;
  v_settled_actual bigint := 0;
  v_above_reservation bigint := 0;
  v_headroom_delta bigint := 0;
  v_period_reserved_count integer := 0;
  v_period_dispatched_count integer := 0;
  v_period_unknown_count integer := 0;
  v_cross_unsettled_count integer := 0;
  v_cross_unknown_count integer := 0;
  v_overage_above_cap bigint := 0;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_cap_ledger: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_workspace_id IS NULL OR p_billing_period_yyyymm IS NULL OR p_billing_period_yyyymm !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'invalid workspace or billing period' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_policy
    FROM public.opencode_budget_policies
   WHERE workspace_id = p_workspace_id
     AND is_active = true
   LIMIT 1;
  v_has_policy := FOUND;

  SELECT
    COALESCE(SUM(effective_exposure_micro_usd) FILTER (WHERE status <> 'RELEASED'), 0),
    COALESCE(SUM(actual_micro_usd) FILTER (WHERE status = 'SETTLED'), 0),
    COALESCE(SUM(above_reservation_micro_usd) FILTER (WHERE status = 'SETTLED'), 0),
    COALESCE(SUM(headroom_delta_micro_usd) FILTER (WHERE status = 'SETTLED'), 0),
    COUNT(*) FILTER (WHERE status = 'RESERVED')::integer,
    COUNT(*) FILTER (WHERE status = 'DISPATCHED')::integer,
    COUNT(*) FILTER (WHERE status = 'UNKNOWN_EXPOSURE')::integer
  INTO
    v_effective_exposure,
    v_settled_actual,
    v_above_reservation,
    v_headroom_delta,
    v_period_reserved_count,
    v_period_dispatched_count,
    v_period_unknown_count
  FROM public.opencode_cap_reservations
  WHERE workspace_id = p_workspace_id
    AND billing_period_yyyymm = p_billing_period_yyyymm;

  SELECT
    COUNT(*) FILTER (WHERE status IN ('RESERVED', 'DISPATCHED'))::integer,
    COUNT(*) FILTER (WHERE status = 'UNKNOWN_EXPOSURE')::integer
  INTO
    v_cross_unsettled_count,
    v_cross_unknown_count
  FROM public.opencode_cap_reservations
  WHERE workspace_id = p_workspace_id
    AND status IN ('RESERVED', 'DISPATCHED', 'UNKNOWN_EXPOSURE');

  IF v_has_policy THEN
    v_overage_above_cap := GREATEST(0, v_effective_exposure - v_policy.monthly_cap_micro_usd);
  END IF;

  RETURN jsonb_build_object(
    'billingPeriodYyyymm', p_billing_period_yyyymm,
    'policy', CASE WHEN v_has_policy THEN jsonb_build_object(
      'id', v_policy.id,
      'policyVersion', v_policy.policy_version,
      'currency', v_policy.currency,
      'monthlyCapMicroUsd', v_policy.monthly_cap_micro_usd,
      'cohortCeilingMicroUsd', v_policy.cohort_ceiling_micro_usd,
      'createdAt', v_policy.created_at
    ) ELSE NULL END,
    'effectiveExposureMicroUsd', v_effective_exposure,
    'settledActualMicroUsd', v_settled_actual,
    'aboveReservationMicroUsd', v_above_reservation,
    'headroomDeltaMicroUsd', v_headroom_delta,
    'overageAboveMonthlyCapMicroUsd', v_overage_above_cap,
    'periodReservedCount', v_period_reserved_count,
    'periodDispatchedCount', v_period_dispatched_count,
    'periodUnknownExposureCount', v_period_unknown_count,
    'crossPeriodUnsettledCount', v_cross_unsettled_count,
    'crossPeriodUnknownExposureCount', v_cross_unknown_count
  );
END;
$$;

REVOKE ALL ON FUNCTION public.read_opencode_cap_status(uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.read_opencode_cap_status(uuid, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.read_opencode_offboarding_state(p_workspace_id uuid)
  RETURNS SETOF public.opencode_offboarding_states
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_offboarding: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_workspace_id IS NULL THEN
    RETURN;
  END IF;

  RETURN QUERY
    SELECT *
      FROM public.opencode_offboarding_states
     WHERE workspace_id = p_workspace_id
     LIMIT 1;
END;
$$;

REVOKE ALL ON FUNCTION public.read_opencode_offboarding_state(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.read_opencode_offboarding_state(uuid)
  TO service_role;

-- Covers all 14 users-FK tables across migrations 207-212 plus workspace_members and personal workspace_id = p_user_id.
CREATE OR REPLACE FUNCTION public.has_active_opencode_legal_hold_for_user(p_user_id uuid)
  RETURNS boolean
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_offboarding: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RETURN false;
  END IF;

  RETURN EXISTS (
    SELECT 1
      FROM public.opencode_offboarding_states s
     WHERE s.legal_hold_active = true
       AND (
         s.workspace_id = p_user_id
         OR s.requested_by_user_id = p_user_id
         OR EXISTS (SELECT 1 FROM public.workspace_members wm WHERE wm.workspace_id = s.workspace_id AND wm.user_id = p_user_id)
         OR EXISTS (SELECT 1 FROM public.opencode_offboarding_events t WHERE t.workspace_id = s.workspace_id AND t.actor_user_id = p_user_id)
         OR EXISTS (SELECT 1 FROM public.api_key_versions t WHERE t.workspace_id = s.workspace_id AND t.credential_owner_user_id = p_user_id)
         OR EXISTS (SELECT 1 FROM public.api_key_leases t WHERE t.workspace_id = s.workspace_id AND t.actor_user_id = p_user_id)
         OR EXISTS (SELECT 1 FROM public.api_key_lifecycle_events t WHERE t.workspace_id = s.workspace_id AND t.actor_user_id = p_user_id)
         OR EXISTS (SELECT 1 FROM public.opencode_residency_policies t WHERE t.workspace_id = s.workspace_id AND t.updated_by = p_user_id)
         OR EXISTS (SELECT 1 FROM public.opencode_residency_events t WHERE t.workspace_id = s.workspace_id AND t.actor_user_id = p_user_id)
         OR EXISTS (SELECT 1 FROM public.customer_authorization_grants t WHERE t.workspace_id = s.workspace_id AND t.actor_user_id = p_user_id)
         OR EXISTS (SELECT 1 FROM public.customer_authorization_events t WHERE t.workspace_id = s.workspace_id AND t.actor_user_id = p_user_id)
         OR EXISTS (SELECT 1 FROM public.customer_authorization_receipts t WHERE t.workspace_id = s.workspace_id AND t.actor_user_id = p_user_id)
         OR EXISTS (SELECT 1 FROM public.opencode_budget_policies t WHERE t.workspace_id = s.workspace_id AND t.updated_by = p_user_id)
         OR EXISTS (SELECT 1 FROM public.opencode_cap_reservations t WHERE t.workspace_id = s.workspace_id AND t.actor_user_id = p_user_id)
         OR EXISTS (SELECT 1 FROM public.opencode_cap_events t WHERE t.workspace_id = s.workspace_id AND t.actor_user_id = p_user_id)
         OR EXISTS (SELECT 1 FROM public.opencode_usage_events t WHERE t.workspace_id = s.workspace_id AND t.actor_user_id = p_user_id)
       )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.has_active_opencode_legal_hold_for_user(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.has_active_opencode_legal_hold_for_user(uuid)
  TO service_role;

-- =============================================================================
-- 3 Mutating / Atomic SECURITY DEFINER RPCs (advisory-locked in workspace_id ASC)
-- =============================================================================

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

CREATE OR REPLACE FUNCTION public.set_opencode_legal_hold(
  p_organization_id uuid,
  p_workspace_id uuid,
  p_hold_active boolean,
  p_reason_code text,
  p_reference_id text,
  p_actor_pseudonym_hmac text,
  p_payload_sha256 text
)
  RETURNS public.opencode_offboarding_states
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_presence jsonb;
  v_existing public.opencode_offboarding_states;
  v_row public.opencode_offboarding_states;
  v_event_type text;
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

  PERFORM pg_advisory_xact_lock(hashtext('opencode_offboarding:' || p_workspace_id::text));

  v_presence := public.read_opencode_workspace_presence(p_workspace_id);
  IF COALESCE((v_presence->>'hasAnyRows')::boolean, false) = false THEN
    RAISE EXCEPTION 'opencode_offboarding: cannot set legal hold on empty dark workspace' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_existing
    FROM public.opencode_offboarding_states
   WHERE workspace_id = p_workspace_id
   FOR UPDATE;

  IF p_hold_active THEN
    v_event_type := 'LEGAL_HOLD_SET';
    IF FOUND THEN
      UPDATE public.opencode_offboarding_states
         SET legal_hold_active = true,
             legal_hold_reason_code = p_reason_code,
             legal_hold_reference_id = p_reference_id,
             legal_hold_set_at = COALESCE(v_existing.legal_hold_set_at, now()),
             legal_hold_released_at = NULL,
             overall_status = 'pending',
             layer4_retention_state = 'pending',
             completed_at = NULL,
             payload_sha256 = p_payload_sha256,
             updated_at = now()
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
        legal_hold_active,
        legal_hold_reason_code,
        legal_hold_reference_id,
        legal_hold_set_at,
        legal_hold_released_at,
        payload_sha256,
        requested_at,
        updated_at,
        completed_at
      ) VALUES (
        p_organization_id,
        p_workspace_id,
        NULL,
        p_actor_pseudonym_hmac,
        'pending',
        'pending',
        'unknown',
        'pending',
        'pending',
        true,
        p_reason_code,
        p_reference_id,
        now(),
        NULL,
        p_payload_sha256,
        now(),
        now(),
        NULL
      )
      RETURNING * INTO v_row;
    END IF;
  ELSE
    v_event_type := 'LEGAL_HOLD_RELEASED';
    IF NOT FOUND THEN
      RAISE EXCEPTION 'opencode_offboarding: no offboarding state row to release hold' USING ERRCODE = 'P0002';
    END IF;
    UPDATE public.opencode_offboarding_states
       SET legal_hold_active = false,
           legal_hold_released_at = now(),
           payload_sha256 = p_payload_sha256,
           updated_at = now()
     WHERE id = v_existing.id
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
    NULL,
    p_actor_pseudonym_hmac,
    v_event_type,
    v_row.overall_status,
    p_payload_sha256
  );

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.set_opencode_legal_hold(uuid, uuid, boolean, text, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_opencode_legal_hold(uuid, uuid, boolean, text, text, text, text)
  TO service_role;

-- Atomic Art. 17 anonymisation across migrations 212 -> 211 -> 209 -> 208 -> 207 under deterministic workspace advisory locks.
CREATE OR REPLACE FUNCTION public.anonymise_opencode_all_with_legal_hold_guard(p_user_id uuid)
  RETURNS integer
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_ws_id uuid;
  v_updated integer := 0;
  v_tmp integer := 0;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_offboarding: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RETURN 0;
  END IF;

  FOR v_ws_id IN
    SELECT DISTINCT workspace_id
      FROM (
        SELECT p_user_id AS workspace_id
        UNION ALL SELECT workspace_id FROM public.workspace_members WHERE user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.opencode_offboarding_states WHERE requested_by_user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.opencode_offboarding_events WHERE actor_user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.api_key_versions WHERE credential_owner_user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.api_key_leases WHERE actor_user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.api_key_lifecycle_events WHERE actor_user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.opencode_residency_policies WHERE updated_by = p_user_id
        UNION ALL SELECT workspace_id FROM public.opencode_residency_events WHERE actor_user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.customer_authorization_grants WHERE actor_user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.customer_authorization_events WHERE actor_user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.customer_authorization_receipts WHERE actor_user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.opencode_budget_policies WHERE updated_by = p_user_id
        UNION ALL SELECT workspace_id FROM public.opencode_cap_reservations WHERE actor_user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.opencode_cap_events WHERE actor_user_id = p_user_id
        UNION ALL SELECT workspace_id FROM public.opencode_usage_events WHERE actor_user_id = p_user_id
      ) ws_candidates
     WHERE workspace_id IS NOT NULL
     ORDER BY workspace_id ASC
  LOOP
    PERFORM pg_advisory_xact_lock(hashtext('opencode_offboarding:' || v_ws_id::text));
  END LOOP;

  IF public.has_active_opencode_legal_hold_for_user(p_user_id) THEN
    RAISE EXCEPTION 'opencode_legal_hold_active' USING ERRCODE = '42501';
  END IF;

  -- Inlined migration-212 anonymisation (reverse topological order: 212 -> 211 -> 209 -> 208 -> 207)
  UPDATE public.opencode_offboarding_states
     SET requested_by_user_id = NULL
   WHERE requested_by_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;

  PERFORM set_config('app.worm_bypass', '1', true);
  UPDATE public.opencode_offboarding_events
     SET actor_user_id = NULL
   WHERE actor_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;
  PERFORM set_config('app.worm_bypass', '', true);

  v_updated := v_updated + COALESCE(public.anonymise_opencode_cap_ledger(p_user_id), 0);
  v_updated := v_updated + COALESCE(public.anonymise_opencode_customer_authorization(p_user_id), 0);
  v_updated := v_updated + COALESCE(public.anonymise_opencode_residency_policy(p_user_id), 0);
  v_updated := v_updated + COALESCE(public.anonymise_opencode_credential_lifecycle(p_user_id), 0);

  RETURN v_updated;
END;
$$;

REVOKE ALL ON FUNCTION public.anonymise_opencode_all_with_legal_hold_guard(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.anonymise_opencode_all_with_legal_hold_guard(uuid)
  TO service_role;
