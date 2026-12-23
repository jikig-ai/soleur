-- 211_opencode_request_cap_ledger.sql
-- Stage-2 PR C / W44 + W09 (CTO T29/T47a, CFO ARCH-07): Atomic tenant cap ledger, default-zero versioned
-- budget policies, T29 reservation/dispatch/settlement/unknown-exposure state machine, WORM cap events,
-- and sole financial usage event ledger (opencode_usage_events).
--
-- CFO canonical cap equation:
--   * Settled exposure = A (actual_micro_usd)
--   * Above-reservation component within A = A - R (above_reservation_micro_usd = actual - reserved)
--   * Headroom delta = R - A = -(A - R) (headroom_delta_micro_usd)
--   * Double-counting A + (A - R) is structurally forbidden.
--
-- LAWFUL_BASIS: Art. 6(1)(b) GDPR (customer spend-cap contract) & Art. 6(1)(c)/(f) GDPR (7-year financial/audit records).
-- RETENTION: Financial/cap/usage ledger retained up to 7 years (OD-12) with Art. 17 actor_user_id anonymization.
-- Transaction wrapping: NO top-level BEGIN/COMMIT.

SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.organizations') IS NULL
     OR to_regclass('public.workspaces') IS NULL
     OR to_regclass('public.users') IS NULL
     OR to_regclass('public.api_key_versions') IS NULL
     OR to_regclass('public.customer_authorization_grants') IS NULL
     OR to_regclass('public.agent_engine_runs') IS NULL THEN
    RAISE EXCEPTION USING
      MESSAGE = 'Migration 211 precondition failed: organizations, workspaces, users, api_key_versions (207), customer_authorization_grants (209), and agent_engine_runs (210) must exist before 211',
      HINT = 'Apply migrations 207, 209, and 210 before 211_opencode_request_cap_ledger.sql.';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.opencode_budget_policies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — budget policy version identifier
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — workspace tenancy binding
  policy_version integer NOT NULL CHECK (policy_version >= 1), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — monotonic version for optimistic lock
  is_active boolean NOT NULL DEFAULT false, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — active policy pointer
  currency text NOT NULL DEFAULT 'USD' CHECK (currency IN ('USD')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — billing currency (OD-10 USD)
  monthly_cap_micro_usd bigint NOT NULL DEFAULT 0 CHECK (monthly_cap_micro_usd >= 0), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — default-zero stop-new-requests cap in integer micro-USD
  cohort_ceiling_micro_usd bigint NOT NULL DEFAULT 0 CHECK (cohort_ceiling_micro_usd >= 0 AND monthly_cap_micro_usd <= cohort_ceiling_micro_usd), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — CFO/operator cohort ceiling
  updated_by uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — acting user identity; nulled on Art. 17 erasure
  payload_sha256 text NOT NULL CHECK (payload_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — canonical RFC 8785 budget digest
  created_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — policy version creation timestamp
  UNIQUE (workspace_id, policy_version)
);

CREATE UNIQUE INDEX IF NOT EXISTS opencode_budget_policies_one_active_uniq
  ON public.opencode_budget_policies (workspace_id)
  WHERE is_active = true;

CREATE INDEX IF NOT EXISTS opencode_budget_policies_updated_by_idx
  ON public.opencode_budget_policies (updated_by)
  WHERE updated_by IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.opencode_cap_reservations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — reservation identifier
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — workspace tenancy binding
  actor_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — acting user identity; nulled on Art. 17 erasure
  budget_policy_id uuid NOT NULL REFERENCES public.opencode_budget_policies(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — active budget policy snapshot
  api_key_version_id uuid NOT NULL REFERENCES public.api_key_versions(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — bound credential version (207)
  authorization_grant_id uuid NOT NULL REFERENCES public.customer_authorization_grants(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — bound inference grant (209)
  run_id uuid NULL REFERENCES public.agent_engine_runs(id) ON DELETE SET NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — bound engine run (210); de-linked to NULL on Art. 17 erasure cascade
  attempt_id text NOT NULL CHECK (length(attempt_id) BETWEEN 1 AND 128), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — single-attempt correlation
  operation_idempotency_key text NOT NULL CHECK (length(operation_idempotency_key) BETWEEN 1 AND 128), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — operation-scoped idempotency key
  billing_period_yyyymm text NOT NULL CHECK (billing_period_yyyymm ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — UTC calendar month bucket
  status text NOT NULL CHECK (status IN ('RESERVED', 'DISPATCHED', 'SETTLED', 'RELEASED', 'UNKNOWN_EXPOSURE')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — T29 transition state
  reserved_micro_usd bigint NOT NULL CHECK (reserved_micro_usd > 0), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — R: pre-dispatch estimated exposure
  actual_micro_usd bigint NULL CHECK (actual_micro_usd IS NULL OR actual_micro_usd >= 0), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — A: settled actual exposure
  above_reservation_micro_usd bigint NULL, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — A - R component within A
  headroom_delta_micro_usd bigint NULL, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — R - A = -(A - R)
  effective_exposure_micro_usd bigint NOT NULL CHECK (effective_exposure_micro_usd >= 0), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — current exposure contributing to monthly sum (R while open/unknown, A when settled, 0 when released)
  dispatched_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — upstream dispatch commit timestamp
  settled_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — financial settlement timestamp
  created_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — reservation creation timestamp
  updated_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — last transition timestamp
  UNIQUE (workspace_id, operation_idempotency_key),
  CONSTRAINT opencode_cap_reservations_cfo_equation_chk CHECK (
    (
      actual_micro_usd IS NULL
      AND above_reservation_micro_usd IS NULL
      AND headroom_delta_micro_usd IS NULL
      AND (
        (status = 'RELEASED' AND effective_exposure_micro_usd = 0)
        OR (status IN ('RESERVED', 'DISPATCHED', 'UNKNOWN_EXPOSURE') AND effective_exposure_micro_usd = reserved_micro_usd)
      )
    )
    OR (
      status = 'SETTLED'
      AND actual_micro_usd IS NOT NULL
      AND above_reservation_micro_usd IS NOT NULL
      AND headroom_delta_micro_usd IS NOT NULL
      AND above_reservation_micro_usd = actual_micro_usd - reserved_micro_usd
      AND headroom_delta_micro_usd = reserved_micro_usd - actual_micro_usd
      AND headroom_delta_micro_usd = -above_reservation_micro_usd
      AND effective_exposure_micro_usd = actual_micro_usd
    )
  )
);

CREATE INDEX IF NOT EXISTS opencode_cap_reservations_period_idx
  ON public.opencode_cap_reservations (workspace_id, billing_period_yyyymm, status)
  INCLUDE (effective_exposure_micro_usd)
  WHERE status <> 'RELEASED';

CREATE INDEX IF NOT EXISTS opencode_cap_reservations_unknown_exposure_idx
  ON public.opencode_cap_reservations (workspace_id)
  WHERE status = 'UNKNOWN_EXPOSURE';

CREATE INDEX IF NOT EXISTS opencode_cap_reservations_run_id_idx
  ON public.opencode_cap_reservations (run_id)
  WHERE run_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS opencode_cap_reservations_actor_user_idx
  ON public.opencode_cap_reservations (actor_user_id)
  WHERE actor_user_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.opencode_cap_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — WORM cap audit sequence
  reservation_id uuid NOT NULL REFERENCES public.opencode_cap_reservations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — parent cap reservation
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — workspace tenancy binding
  actor_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — actor identity; nulled under Art. 17 WORM carve-out
  event_type text NOT NULL CHECK (event_type IN (
    'RESERVED',
    'DISPATCHED',
    'SETTLED',
    'RELEASED',
    'MARKED_UNKNOWN_EXPOSURE',
    'LATE_CORRECTION'
  )), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — T29 transition event kind
  delta_micro_usd bigint NOT NULL, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — exposure delta
  payload_sha256 text NOT NULL CHECK (payload_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — canonical event digest
  created_at timestamptz NOT NULL DEFAULT now() -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — append-only timestamp
);

CREATE INDEX IF NOT EXISTS opencode_cap_events_res_idx
  ON public.opencode_cap_events (reservation_id, id DESC);

CREATE INDEX IF NOT EXISTS opencode_cap_events_actor_user_idx
  ON public.opencode_cap_events (actor_user_id)
  WHERE actor_user_id IS NOT NULL;

-- Sole financial usage store owned by W09 (DS-03 / CFO ARCH-07).
CREATE TABLE IF NOT EXISTS public.opencode_usage_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — authoritative financial usage event identifier
  reservation_id uuid NOT NULL REFERENCES public.opencode_cap_reservations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — bound cap reservation
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — workspace tenancy binding
  actor_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — actor identity; nulled under Art. 17 WORM carve-out
  run_id uuid NULL REFERENCES public.agent_engine_runs(id) ON DELETE SET NULL, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — bound engine run; de-linked to NULL on Art. 17 erasure cascade under WORM carve-out
  attempt_id text NOT NULL CHECK (length(attempt_id) BETWEEN 1 AND 128), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — original attempt identifier
  operation_idempotency_key text NOT NULL CHECK (length(operation_idempotency_key) BETWEEN 1 AND 128), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — operation-scoped idempotency key
  event_kind text NOT NULL CHECK (event_kind IN ('SETTLEMENT', 'LATE_CORRECTION')), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — primary settlement vs original-period correction
  billing_period_yyyymm text NOT NULL CHECK (billing_period_yyyymm ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — original period attribution
  usage_schema_version text NOT NULL DEFAULT 'opencode.usage.v1', -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — versioned usage provenance schema
  cost_provenance text NOT NULL CHECK (cost_provenance IN ('reported', 'estimated', 'unavailable')), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — per-metric cost provenance (unavailable != 0)
  tokens_provenance text NOT NULL CHECK (tokens_provenance IN ('reported', 'estimated', 'unavailable')), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — per-metric token provenance
  actual_cost_micro_usd bigint NULL CHECK (actual_cost_micro_usd IS NULL OR actual_cost_micro_usd >= 0), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — integer micro-USD cost (NULL when unavailable)
  input_tokens integer NULL CHECK (input_tokens IS NULL OR input_tokens >= 0), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — prompt tokens (NULL when unavailable)
  output_tokens integer NULL CHECK (output_tokens IS NULL OR output_tokens >= 0), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — completion tokens (NULL when unavailable)
  upstream_attempts integer NOT NULL DEFAULT 1 CHECK (upstream_attempts = 1), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — enforces single-attempt invariant (attempts>1 forbidden)
  payload_sha256 text NOT NULL CHECK (payload_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — canonical usage digest
  created_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — append-only timestamp
  UNIQUE (workspace_id, operation_idempotency_key, event_kind, payload_sha256),
  CONSTRAINT opencode_usage_events_cost_provenance_chk CHECK (
    (cost_provenance = 'unavailable' AND actual_cost_micro_usd IS NULL)
    OR (cost_provenance IN ('reported', 'estimated') AND actual_cost_micro_usd IS NOT NULL)
  ),
  CONSTRAINT opencode_usage_events_tokens_provenance_chk CHECK (
    (tokens_provenance = 'unavailable' AND input_tokens IS NULL AND output_tokens IS NULL)
    OR (tokens_provenance IN ('reported', 'estimated') AND input_tokens IS NOT NULL AND output_tokens IS NOT NULL)
  )
);

CREATE INDEX IF NOT EXISTS opencode_usage_events_period_idx
  ON public.opencode_usage_events (workspace_id, billing_period_yyyymm, created_at DESC);

CREATE INDEX IF NOT EXISTS opencode_usage_events_reservation_idx
  ON public.opencode_usage_events (reservation_id, payload_sha256);

CREATE INDEX IF NOT EXISTS opencode_usage_events_run_id_idx
  ON public.opencode_usage_events (run_id)
  WHERE run_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS opencode_usage_events_actor_user_idx
  ON public.opencode_usage_events (actor_user_id)
  WHERE actor_user_id IS NOT NULL;

ALTER TABLE public.opencode_budget_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.opencode_cap_reservations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.opencode_cap_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.opencode_usage_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.opencode_budget_policies FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.opencode_cap_reservations FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.opencode_cap_events FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.opencode_usage_events FROM PUBLIC, anon, authenticated, service_role;

-- soleur:no-data-api: public.opencode_budget_policies — service-role RPC-only budget authority; zero data-API privileges
-- soleur:no-data-api: public.opencode_cap_reservations — service-role RPC-only cap ledger; zero data-API privileges
-- soleur:no-data-api: public.opencode_cap_events — service-role RPC-only WORM cap audit log; zero data-API privileges
-- soleur:no-data-api: public.opencode_cap_events_id_seq — owned by RPC-only WORM cap events table; zero data-API sequence privileges
-- soleur:no-data-api: public.opencode_usage_events — service-role RPC-only WORM financial usage store; zero data-API privileges
REVOKE ALL ON SEQUENCE public.opencode_cap_events_id_seq FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.guard_opencode_cap_worm()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'opencode cap/usage ledger is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'UPDATE' THEN
    IF current_setting('app.worm_bypass', true) = '1'
       AND NEW.actor_user_id IS NULL
       AND (to_jsonb(NEW) - 'actor_user_id') = (to_jsonb(OLD) - 'actor_user_id') THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'opencode cap/usage ledger is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_opencode_cap_worm()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.guard_opencode_usage_events_worm()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'opencode cap/usage ledger is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'UPDATE' THEN
    IF current_setting('app.worm_bypass', true) = '1'
       AND NEW.actor_user_id IS NULL
       AND (to_jsonb(NEW) - 'actor_user_id') = (to_jsonb(OLD) - 'actor_user_id') THEN
      RETURN NEW;
    END IF;
    -- Art. 17 / deleted-parent RI cascade carve-out (mig 160 / mig 162 shape):
    -- admit only run_id NOT NULL -> NULL with every other column unchanged and
    -- the parent agent_engine_runs row already gone.
    IF OLD.run_id IS NOT NULL
       AND NEW.run_id IS NULL
       AND (to_jsonb(NEW) - 'run_id') = (to_jsonb(OLD) - 'run_id')
       AND NOT EXISTS (
         SELECT 1 FROM public.agent_engine_runs WHERE id = OLD.run_id
       ) THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'opencode cap/usage ledger is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_opencode_usage_events_worm()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS opencode_cap_events_worm ON public.opencode_cap_events;
CREATE TRIGGER opencode_cap_events_worm
  BEFORE UPDATE OR DELETE ON public.opencode_cap_events
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_opencode_cap_worm();

DROP TRIGGER IF EXISTS opencode_usage_events_worm ON public.opencode_usage_events;
CREATE TRIGGER opencode_usage_events_worm
  BEFORE UPDATE OR DELETE ON public.opencode_usage_events
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_opencode_usage_events_worm();

CREATE OR REPLACE FUNCTION public.upsert_opencode_budget_policy(
  p_organization_id uuid,
  p_workspace_id uuid,
  p_expected_version integer,
  p_monthly_cap_micro_usd bigint,
  p_cohort_ceiling_micro_usd bigint,
  p_actor_user_id uuid,
  p_payload_sha256 text
)
  RETURNS public.opencode_budget_policies
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_prev public.opencode_budget_policies;
  v_curr_ver integer := 0;
  v_row public.opencode_budget_policies;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_cap_ledger: service role only' USING ERRCODE = '42501';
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

  PERFORM pg_advisory_xact_lock(hashtext('opencode_budget:' || p_workspace_id::text));

  SELECT * INTO v_prev
    FROM public.opencode_budget_policies
   WHERE workspace_id = p_workspace_id
     AND is_active = true
   FOR UPDATE;

  IF FOUND THEN
    v_curr_ver := v_prev.policy_version;
  END IF;

  IF p_expected_version IS DISTINCT FROM v_curr_ver THEN
    RAISE EXCEPTION 'opencode_budget_policy: stale expected_version' USING ERRCODE = '40001';
  END IF;

  IF FOUND THEN
    UPDATE public.opencode_budget_policies
       SET is_active = false
     WHERE id = v_prev.id;
  END IF;

  INSERT INTO public.opencode_budget_policies (
    organization_id,
    workspace_id,
    policy_version,
    is_active,
    currency,
    monthly_cap_micro_usd,
    cohort_ceiling_micro_usd,
    updated_by,
    payload_sha256
  ) VALUES (
    p_organization_id,
    p_workspace_id,
    v_curr_ver + 1,
    true,
    'USD',
    p_monthly_cap_micro_usd,
    p_cohort_ceiling_micro_usd,
    p_actor_user_id,
    p_payload_sha256
  )
  RETURNING * INTO v_row;

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.upsert_opencode_budget_policy(uuid, uuid, integer, bigint, bigint, uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.upsert_opencode_budget_policy(uuid, uuid, integer, bigint, bigint, uuid, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.reserve_opencode_cap(
  p_organization_id uuid,
  p_workspace_id uuid,
  p_actor_user_id uuid,
  p_api_key_version_id uuid,
  p_authorization_grant_id uuid,
  p_run_id uuid,
  p_attempt_id text,
  p_operation_idempotency_key text,
  p_billing_period_yyyymm text,
  p_estimated_micro_usd bigint,
  p_payload_sha256 text
)
  RETURNS public.opencode_cap_reservations
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_existing public.opencode_cap_reservations;
  v_policy public.opencode_budget_policies;
  v_exposure bigint;
  v_row public.opencode_cap_reservations;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_cap_ledger: service role only' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.workspaces
     WHERE id = p_workspace_id
       AND organization_id = p_organization_id
  ) THEN
    RAISE EXCEPTION 'workspace does not belong to organization' USING ERRCODE = '42501';
  END IF;

  IF p_actor_user_id IS NULL OR NOT public.is_workspace_member(p_workspace_id, p_actor_user_id) THEN
    RAISE EXCEPTION 'workspace membership required' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.api_key_versions
     WHERE id = p_api_key_version_id
       AND workspace_id = p_workspace_id
       AND organization_id = p_organization_id
       AND status = 'ACTIVE'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.customer_authorization_grants
     WHERE id = p_authorization_grant_id
       AND workspace_id = p_workspace_id
       AND organization_id = p_organization_id
       AND status = 'ACTIVE'
       AND grant_scope = 'inference'
       AND expires_at > now()
       AND api_key_version_id = p_api_key_version_id
  ) OR NOT EXISTS (
    SELECT 1 FROM public.agent_engine_runs
     WHERE id = p_run_id
       AND workspace_id = p_workspace_id
  ) THEN
    RAISE EXCEPTION 'referenced active credential, active inference grant, or run is invalid for workspace/organization' USING ERRCODE = '42501';
  END IF;

  IF p_estimated_micro_usd IS NULL OR p_estimated_micro_usd <= 0 THEN
    RAISE EXCEPTION 'pre-dispatch unknown or non-positive estimate denied without hold' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('opencode_cap:' || p_workspace_id::text || ':' || p_billing_period_yyyymm));

  SELECT * INTO v_existing
    FROM public.opencode_cap_reservations
   WHERE workspace_id = p_workspace_id
     AND operation_idempotency_key = p_operation_idempotency_key;
  IF FOUND THEN
    IF v_existing.reserved_micro_usd IS DISTINCT FROM p_estimated_micro_usd
       OR v_existing.attempt_id IS DISTINCT FROM p_attempt_id
       OR v_existing.billing_period_yyyymm IS DISTINCT FROM p_billing_period_yyyymm
       OR v_existing.api_key_version_id IS DISTINCT FROM p_api_key_version_id
       OR v_existing.authorization_grant_id IS DISTINCT FROM p_authorization_grant_id
       OR v_existing.run_id IS DISTINCT FROM p_run_id THEN
      RAISE EXCEPTION 'reservation idempotency key conflict with distinct payload' USING ERRCODE = '23P01';
    END IF;
    RETURN v_existing;
  END IF;

  SELECT * INTO v_policy
    FROM public.opencode_budget_policies
   WHERE workspace_id = p_workspace_id
     AND is_active = true;

  IF NOT FOUND OR v_policy.monthly_cap_micro_usd <= 0 THEN
    RAISE EXCEPTION 'budget policy unconfigured or zero cap' USING ERRCODE = '42501';
  END IF;

  -- Post-dispatch UNKNOWN_EXPOSURE blocks all new requests for the affected workspace.
  IF EXISTS (
    SELECT 1
      FROM public.opencode_cap_reservations
     WHERE workspace_id = p_workspace_id
       AND status = 'UNKNOWN_EXPOSURE'
  ) THEN
    RAISE EXCEPTION 'workspace blocked by unreconciled unknown_exposure' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(SUM(effective_exposure_micro_usd), 0) INTO v_exposure
    FROM public.opencode_cap_reservations
   WHERE workspace_id = p_workspace_id
     AND billing_period_yyyymm = p_billing_period_yyyymm
     AND status IN ('RESERVED', 'DISPATCHED', 'SETTLED', 'UNKNOWN_EXPOSURE');

  IF v_exposure + p_estimated_micro_usd > v_policy.monthly_cap_micro_usd THEN
    RAISE EXCEPTION 'monthly spend cap reached' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.opencode_cap_reservations (
    organization_id,
    workspace_id,
    actor_user_id,
    budget_policy_id,
    api_key_version_id,
    authorization_grant_id,
    run_id,
    attempt_id,
    operation_idempotency_key,
    billing_period_yyyymm,
    status,
    reserved_micro_usd,
    effective_exposure_micro_usd
  ) VALUES (
    p_organization_id,
    p_workspace_id,
    p_actor_user_id,
    v_policy.id,
    p_api_key_version_id,
    p_authorization_grant_id,
    p_run_id,
    p_attempt_id,
    p_operation_idempotency_key,
    p_billing_period_yyyymm,
    'RESERVED',
    p_estimated_micro_usd,
    p_estimated_micro_usd
  )
  RETURNING * INTO v_row;

  INSERT INTO public.opencode_cap_events (
    reservation_id,
    organization_id,
    workspace_id,
    actor_user_id,
    event_type,
    delta_micro_usd,
    payload_sha256
  ) VALUES (
    v_row.id,
    p_organization_id,
    p_workspace_id,
    p_actor_user_id,
    'RESERVED',
    p_estimated_micro_usd,
    p_payload_sha256
  );

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.reserve_opencode_cap(uuid, uuid, uuid, uuid, uuid, uuid, text, text, text, bigint, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reserve_opencode_cap(uuid, uuid, uuid, uuid, uuid, uuid, text, text, text, bigint, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.mark_opencode_cap_dispatched(
  p_reservation_id uuid,
  p_payload_sha256 text
)
  RETURNS public.opencode_cap_reservations
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.opencode_cap_reservations;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_cap_ledger: service role only' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_row
    FROM public.opencode_cap_reservations
   WHERE id = p_reservation_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'cap reservation not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_row.status = 'DISPATCHED' THEN
    RETURN v_row;
  END IF;

  IF v_row.status <> 'RESERVED' THEN
    RAISE EXCEPTION 'invalid transition to DISPATCHED from %', v_row.status USING ERRCODE = '22023';
  END IF;

  UPDATE public.opencode_cap_reservations
     SET status = 'DISPATCHED',
         dispatched_at = now(),
         updated_at = now()
   WHERE id = v_row.id
   RETURNING * INTO v_row;

  INSERT INTO public.opencode_cap_events (
    reservation_id,
    organization_id,
    workspace_id,
    actor_user_id,
    event_type,
    delta_micro_usd,
    payload_sha256
  ) VALUES (
    v_row.id,
    v_row.organization_id,
    v_row.workspace_id,
    v_row.actor_user_id,
    'DISPATCHED',
    0,
    p_payload_sha256
  );

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.mark_opencode_cap_dispatched(uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mark_opencode_cap_dispatched(uuid, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.settle_opencode_cap(
  p_reservation_id uuid,
  p_cost_provenance text,
  p_tokens_provenance text,
  p_actual_micro_usd bigint,
  p_input_tokens integer,
  p_output_tokens integer,
  p_payload_sha256 text
)
  RETURNS public.opencode_cap_reservations
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_ws_id uuid;
  v_period text;
  v_row public.opencode_cap_reservations;
  v_delta bigint;
  v_event_kind text;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_cap_ledger: service role only' USING ERRCODE = '42501';
  END IF;

  -- Lock order parity with reserve_opencode_cap: acquire period advisory lock FIRST, then row FOR UPDATE.
  SELECT workspace_id, billing_period_yyyymm
    INTO v_ws_id, v_period
    FROM public.opencode_cap_reservations
   WHERE id = p_reservation_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'cap reservation not found' USING ERRCODE = 'P0002';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('opencode_cap:' || v_ws_id::text || ':' || v_period));

  SELECT * INTO v_row
    FROM public.opencode_cap_reservations
   WHERE id = p_reservation_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'cap reservation not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_row.status NOT IN ('DISPATCHED', 'UNKNOWN_EXPOSURE', 'SETTLED') THEN
    RAISE EXCEPTION 'cannot settle reservation in state %', v_row.status USING ERRCODE = '22023';
  END IF;

  -- Post-dispatch unknown cost retains DISPATCHED exposure (UNKNOWN_EXPOSURE) and never releases hold.
  -- Never regress an already-SETTLED reservation back to UNKNOWN_EXPOSURE.
  IF p_cost_provenance = 'unavailable' OR p_actual_micro_usd IS NULL THEN
    IF v_row.status = 'SETTLED' THEN
      RAISE EXCEPTION 'cannot regress SETTLED reservation to UNKNOWN_EXPOSURE' USING ERRCODE = '22023';
    END IF;
    IF v_row.status = 'UNKNOWN_EXPOSURE' THEN
      RETURN v_row;
    END IF;

    UPDATE public.opencode_cap_reservations
       SET status = 'UNKNOWN_EXPOSURE',
           effective_exposure_micro_usd = v_row.reserved_micro_usd,
           updated_at = now()
     WHERE id = v_row.id
     RETURNING * INTO v_row;

    INSERT INTO public.opencode_cap_events (
      reservation_id,
      organization_id,
      workspace_id,
      actor_user_id,
      event_type,
      delta_micro_usd,
      payload_sha256
    ) VALUES (
      v_row.id,
      v_row.organization_id,
      v_row.workspace_id,
      v_row.actor_user_id,
      'MARKED_UNKNOWN_EXPOSURE',
      0,
      p_payload_sha256
    );

    RETURN v_row;
  END IF;

  -- Short-circuit idempotent replay of an identical settlement or late correction.
  IF v_row.status = 'SETTLED' AND EXISTS (
    SELECT 1 FROM public.opencode_usage_events
     WHERE reservation_id = v_row.id
       AND payload_sha256 = p_payload_sha256
  ) THEN
    RETURN v_row;
  END IF;

  v_event_kind := CASE WHEN v_row.status = 'SETTLED' THEN 'LATE_CORRECTION' ELSE 'SETTLEMENT' END;
  v_delta := p_actual_micro_usd - v_row.effective_exposure_micro_usd;

  UPDATE public.opencode_cap_reservations
     SET status = 'SETTLED',
         actual_micro_usd = p_actual_micro_usd,
         above_reservation_micro_usd = p_actual_micro_usd - reserved_micro_usd,
         headroom_delta_micro_usd = reserved_micro_usd - p_actual_micro_usd,
         effective_exposure_micro_usd = p_actual_micro_usd,
         settled_at = COALESCE(settled_at, now()),
         updated_at = now()
   WHERE id = v_row.id
   RETURNING * INTO v_row;

  INSERT INTO public.opencode_cap_events (
    reservation_id,
    organization_id,
    workspace_id,
    actor_user_id,
    event_type,
    delta_micro_usd,
    payload_sha256
  ) VALUES (
    v_row.id,
    v_row.organization_id,
    v_row.workspace_id,
    v_row.actor_user_id,
    CASE WHEN v_event_kind = 'LATE_CORRECTION' THEN 'LATE_CORRECTION' ELSE 'SETTLED' END,
    v_delta,
    p_payload_sha256
  );

  INSERT INTO public.opencode_usage_events (
    reservation_id,
    organization_id,
    workspace_id,
    actor_user_id,
    run_id,
    attempt_id,
    operation_idempotency_key,
    event_kind,
    billing_period_yyyymm,
    cost_provenance,
    tokens_provenance,
    actual_cost_micro_usd,
    input_tokens,
    output_tokens,
    upstream_attempts,
    payload_sha256
  ) VALUES (
    v_row.id,
    v_row.organization_id,
    v_row.workspace_id,
    v_row.actor_user_id,
    v_row.run_id,
    v_row.attempt_id,
    v_row.operation_idempotency_key,
    v_event_kind,
    v_row.billing_period_yyyymm,
    p_cost_provenance,
    p_tokens_provenance,
    p_actual_micro_usd,
    p_input_tokens,
    p_output_tokens,
    1,
    p_payload_sha256
  );

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.settle_opencode_cap(uuid, text, text, bigint, integer, integer, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.settle_opencode_cap(uuid, text, text, bigint, integer, integer, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.release_opencode_cap(
  p_reservation_id uuid,
  p_payload_sha256 text
)
  RETURNS public.opencode_cap_reservations
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.opencode_cap_reservations;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_cap_ledger: service role only' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_row
    FROM public.opencode_cap_reservations
   WHERE id = p_reservation_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'cap reservation not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_row.status = 'RELEASED' THEN
    RETURN v_row;
  END IF;

  -- Strictly pre-dispatch release only (T29): dispatched reservations can NEVER be released to 0.
  IF v_row.status <> 'RESERVED' THEN
    RAISE EXCEPTION 'cannot release reservation after dispatch (state=%)', v_row.status USING ERRCODE = '22023';
  END IF;

  UPDATE public.opencode_cap_reservations
     SET status = 'RELEASED',
         effective_exposure_micro_usd = 0,
         updated_at = now()
   WHERE id = v_row.id
   RETURNING * INTO v_row;

  INSERT INTO public.opencode_cap_events (
    reservation_id,
    organization_id,
    workspace_id,
    actor_user_id,
    event_type,
    delta_micro_usd,
    payload_sha256
  ) VALUES (
    v_row.id,
    v_row.organization_id,
    v_row.workspace_id,
    v_row.actor_user_id,
    'RELEASED',
    -v_row.reserved_micro_usd,
    p_payload_sha256
  );

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.release_opencode_cap(uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_opencode_cap(uuid, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.anonymise_opencode_cap_ledger(p_user_id uuid)
  RETURNS integer
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_updated integer := 0;
  v_tmp integer := 0;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_cap_ledger: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RETURN 0;
  END IF;

  UPDATE public.opencode_budget_policies
     SET updated_by = NULL
   WHERE updated_by = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;

  UPDATE public.opencode_cap_reservations
     SET actor_user_id = NULL
   WHERE actor_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;

  PERFORM set_config('app.worm_bypass', '1', true);
  UPDATE public.opencode_cap_events
     SET actor_user_id = NULL
   WHERE actor_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;

  UPDATE public.opencode_usage_events
     SET actor_user_id = NULL
   WHERE actor_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;
  PERFORM set_config('app.worm_bypass', '', true);

  RETURN v_updated;
END;
$$;

REVOKE ALL ON FUNCTION public.anonymise_opencode_cap_ledger(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.anonymise_opencode_cap_ledger(uuid)
  TO service_role;
