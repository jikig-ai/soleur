-- 208_opencode_residency_policy.sql
-- Stage-2 PR C / W44 + W11 (CTO T47a): Authoritative versioned residency and data-class policy store
-- (opencode_residency_policies) and append-only audit log (opencode_residency_events).
-- Missing or malformed records always resolve to UNKNOWN with eu_eligible = false.
--
-- LAWFUL_BASIS: Art. 6(1)(c) GDPR (Chapter V transfer compliance) & Art. 6(1)(f) GDPR (residency audit lineage).
-- RETENTION: Policy history and WORM events retained up to 7 years (OD-12) with Art. 17 actor anonymization.
-- Transaction wrapping: NO top-level BEGIN/COMMIT.

SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.organizations') IS NULL
     OR to_regclass('public.workspaces') IS NULL
     OR to_regclass('public.users') IS NULL THEN
    RAISE EXCEPTION USING
      MESSAGE = 'Migration 208 precondition failed: organizations, workspaces, and users must exist before 208',
      HINT = 'Verify prior migrations are applied before applying 208_opencode_residency_policy.sql.';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.opencode_residency_policies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — authoritative residency policy row identifier
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — workspace tenancy binding
  policy_type text NOT NULL CHECK (policy_type IN ('opencode_execution')), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — policy domain discriminator
  policy_version integer NOT NULL CHECK (policy_version >= 1), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — monotonic expected-version lock
  is_active boolean NOT NULL DEFAULT false, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — active policy pointer (at most one active per workspace/type)
  data_class text NOT NULL CHECK (data_class IN ('UNKNOWN', 'synthetic', 'customer_non_eu', 'customer_eu')), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — authoritative data classification
  allowed_region text NOT NULL CHECK (allowed_region IN ('UNKNOWN', 'NON_EU', 'EU_ONLY')), -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — authoritative region constraint
  eu_eligible boolean NOT NULL DEFAULT false, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — fail-closed EU eligibility flag (always default false)
  payload_sha256 text NOT NULL CHECK (payload_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — canonical RFC 8785 policy digest
  updated_by uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — privileged writer identity; nulled on Art. 17 erasure
  created_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — policy version creation timestamp
  UNIQUE (workspace_id, policy_type, policy_version),
  CONSTRAINT opencode_residency_policies_unknown_not_eu_chk CHECK (
    ((data_class <> 'UNKNOWN' AND allowed_region <> 'UNKNOWN') OR eu_eligible = false)
    AND (allowed_region <> 'NON_EU' OR eu_eligible = false)
  )
);

CREATE UNIQUE INDEX IF NOT EXISTS opencode_residency_policies_one_active_uniq
  ON public.opencode_residency_policies (workspace_id, policy_type)
  WHERE is_active = true;

CREATE INDEX IF NOT EXISTS opencode_residency_policies_updated_by_idx
  ON public.opencode_residency_policies (updated_by)
  WHERE updated_by IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.opencode_residency_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — WORM audit sequence
  policy_id uuid NOT NULL REFERENCES public.opencode_residency_policies(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — target residency policy version
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — workspace tenancy binding
  actor_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — privileged actor; nulled under Art. 17 WORM carve-out
  actor_pseudonym_hmac text NULL CHECK (actor_pseudonym_hmac IS NULL OR actor_pseudonym_hmac ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — ADR-029 pseudonymized actor hash
  old_payload_sha256 text NULL CHECK (old_payload_sha256 IS NULL OR old_payload_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — previous active policy digest
  new_payload_sha256 text NOT NULL CHECK (new_payload_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — new active policy digest
  created_at timestamptz NOT NULL DEFAULT now() -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — append-only event timestamp
);

CREATE INDEX IF NOT EXISTS opencode_residency_events_ws_idx
  ON public.opencode_residency_events (workspace_id, id DESC);

CREATE INDEX IF NOT EXISTS opencode_residency_events_actor_user_idx
  ON public.opencode_residency_events (actor_user_id)
  WHERE actor_user_id IS NOT NULL;

ALTER TABLE public.opencode_residency_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.opencode_residency_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.opencode_residency_policies FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.opencode_residency_events FROM PUBLIC, anon, authenticated, service_role;

-- soleur:no-data-api: public.opencode_residency_policies — service-role RPC-only residency policy store; zero data-API privileges
-- soleur:no-data-api: public.opencode_residency_events — service-role RPC-only WORM residency audit log; zero data-API privileges
-- soleur:no-data-api: public.opencode_residency_events_id_seq — owned by RPC-only WORM table; zero data-API sequence privileges
REVOKE ALL ON SEQUENCE public.opencode_residency_events_id_seq FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.guard_opencode_residency_events_worm()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'opencode_residency_events is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'UPDATE' THEN
    IF current_setting('app.worm_bypass', true) = '1'
       AND NEW.actor_user_id IS NULL
       AND (to_jsonb(NEW) - 'actor_user_id') = (to_jsonb(OLD) - 'actor_user_id') THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'opencode_residency_events is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_opencode_residency_events_worm()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS opencode_residency_events_worm ON public.opencode_residency_events;
CREATE TRIGGER opencode_residency_events_worm
  BEFORE UPDATE OR DELETE ON public.opencode_residency_events
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_opencode_residency_events_worm();

CREATE OR REPLACE FUNCTION public.upsert_opencode_residency_policy(
  p_organization_id uuid,
  p_workspace_id uuid,
  p_policy_type text,
  p_expected_version integer,
  p_data_class text,
  p_allowed_region text,
  p_eu_eligible boolean,
  p_payload_sha256 text,
  p_actor_user_id uuid,
  p_actor_pseudonym_hmac text
)
  RETURNS public.opencode_residency_policies
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_prev public.opencode_residency_policies;
  v_curr_ver integer := 0;
  v_row public.opencode_residency_policies;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_residency_policy: service role only' USING ERRCODE = '42501';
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

  IF p_allowed_region = 'NON_EU' AND p_eu_eligible IS TRUE THEN
    RAISE EXCEPTION 'contradictory residency policy: NON_EU cannot be eu_eligible' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('opencode_residency:' || p_workspace_id::text || ':' || p_policy_type));

  SELECT * INTO v_prev
    FROM public.opencode_residency_policies
   WHERE workspace_id = p_workspace_id
     AND policy_type = p_policy_type
     AND is_active = true
   FOR UPDATE;

  IF FOUND THEN
    v_curr_ver := v_prev.policy_version;
  END IF;

  IF p_expected_version IS DISTINCT FROM v_curr_ver THEN
    RAISE EXCEPTION 'opencode_residency_policy: stale expected_version (expected %, current %)',
      p_expected_version, v_curr_ver USING ERRCODE = '40001';
  END IF;

  IF FOUND THEN
    UPDATE public.opencode_residency_policies
       SET is_active = false
     WHERE id = v_prev.id;
  END IF;

  INSERT INTO public.opencode_residency_policies (
    organization_id,
    workspace_id,
    policy_type,
    policy_version,
    is_active,
    data_class,
    allowed_region,
    eu_eligible,
    payload_sha256,
    updated_by
  ) VALUES (
    p_organization_id,
    p_workspace_id,
    p_policy_type,
    v_curr_ver + 1,
    true,
    p_data_class,
    p_allowed_region,
    p_eu_eligible,
    p_payload_sha256,
    p_actor_user_id
  )
  RETURNING * INTO v_row;

  INSERT INTO public.opencode_residency_events (
    policy_id,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    old_payload_sha256,
    new_payload_sha256
  ) VALUES (
    v_row.id,
    p_organization_id,
    p_workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    v_prev.payload_sha256,
    p_payload_sha256
  );

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.upsert_opencode_residency_policy(uuid, uuid, text, integer, text, text, boolean, text, uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.upsert_opencode_residency_policy(uuid, uuid, text, integer, text, text, boolean, text, uuid, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.anonymise_opencode_residency_policy(p_user_id uuid)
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
    RAISE EXCEPTION 'opencode_residency_policy: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RETURN 0;
  END IF;

  UPDATE public.opencode_residency_policies
     SET updated_by = NULL
   WHERE updated_by = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;

  PERFORM set_config('app.worm_bypass', '1', true);
  UPDATE public.opencode_residency_events
     SET actor_user_id = NULL
   WHERE actor_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;
  PERFORM set_config('app.worm_bypass', '', true);

  RETURN v_updated;
END;
$$;

REVOKE ALL ON FUNCTION public.anonymise_opencode_residency_policy(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.anonymise_opencode_residency_policy(uuid)
  TO service_role;
