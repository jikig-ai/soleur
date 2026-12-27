-- 209_opencode_customer_authorization.sql
-- Stage-2 PR C / W44 + W42 (CTO T47a, ARCH-03, ARCH-04): Scoped customer authorization grants,
-- hash-chained WORM authorization events, and WORM authorization receipts with real FKs to 207 & 208.
--
-- LAWFUL_BASIS: Art. 6(1)(b) GDPR & Art. 7 GDPR (express customer instruction/authorization evidence).
-- RETENTION: WORM receipts & hash-chained events retained up to 7 years (OD-12) with Art. 17 actor_user_id
--   anonymization via anonymise_opencode_customer_authorization() while preserving HMAC-pseudonymized chain integrity.
-- Transaction wrapping: NO top-level BEGIN/COMMIT.

SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.organizations') IS NULL
     OR to_regclass('public.workspaces') IS NULL
     OR to_regclass('public.users') IS NULL
     OR to_regclass('public.api_key_versions') IS NULL
     OR to_regclass('public.opencode_residency_policies') IS NULL THEN
    RAISE EXCEPTION USING
      MESSAGE = 'Migration 209 precondition failed: organizations, workspaces, users, api_key_versions (207), and opencode_residency_policies (208) must exist before 209',
      HINT = 'Apply migrations 207 and 208 before 209_opencode_customer_authorization.sql.';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.customer_authorization_grants (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — authorization grant identifier
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — workspace tenancy binding
  actor_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — authorizing customer identity; nulled on Art. 17 erasure
  actor_pseudonym_hmac text NOT NULL CHECK (actor_pseudonym_hmac ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — ADR-029 pseudonymized actor hash
  api_key_version_id uuid NOT NULL REFERENCES public.api_key_versions(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — version-bound credential reference (207)
  residency_policy_id uuid NULL REFERENCES public.opencode_residency_policies(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(c) GDPR — authoritative residency policy reference (208)
  credential_id uuid NOT NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — logical credential identifier
  credential_version integer NOT NULL CHECK (credential_version >= 1), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — bound credential version
  encryption_envelope_version integer NOT NULL CHECK (encryption_envelope_version >= 1), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — bound SBYK envelope selector
  key_purpose text NOT NULL CHECK (key_purpose IN ('byok_inference', 'credential_validation', 'managed_model1')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — processing purpose
  grant_scope text NOT NULL CHECK (grant_scope IN ('credential_validation', 'inference')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — bounded two-scope model (credential_lifecycle excluded per ARCH-04)
  grant_version integer NOT NULL DEFAULT 1 CHECK (grant_version >= 1), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — grant schema/version
  content_scope_id text NOT NULL CHECK (length(content_scope_id) BETWEEN 1 AND 256), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — server-derived content scope
  allowed_boundaries text[] NOT NULL CHECK (cardinality(allowed_boundaries) >= 1), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — enumerated authorized content boundaries
  terms_version text NOT NULL CHECK (length(terms_version) BETWEEN 1 AND 64), -- LAWFUL_BASIS: Art. 7 GDPR — server-derived terms version
  terms_digest_sha256 text NOT NULL CHECK (terms_digest_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 7 GDPR — server-derived terms SHA-256
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 1 AND 128), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — replay-safe issuance key
  payload_sha256 text NOT NULL CHECK (payload_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 7 GDPR — canonical RFC 8785 grant digest
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'WITHDRAWN', 'EXPIRED', 'CONSUMED')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — grant lifecycle status
  expires_at timestamptz NOT NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — hard grant expiry
  withdrawn_at timestamptz NULL, -- LAWFUL_BASIS: Art. 7(3) GDPR — irreversible withdrawal timestamp (never cleared)
  created_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 7 GDPR — grant issuance timestamp
  UNIQUE (workspace_id, idempotency_key),
  CONSTRAINT customer_authorization_grants_withdrawn_chk CHECK (
    (status = 'WITHDRAWN') = (withdrawn_at IS NOT NULL)
  )
);

CREATE INDEX IF NOT EXISTS customer_authorization_grants_lookup_idx
  ON public.customer_authorization_grants (workspace_id, api_key_version_id, grant_scope, status);

CREATE INDEX IF NOT EXISTS customer_authorization_grants_actor_user_idx
  ON public.customer_authorization_grants (actor_user_id)
  WHERE actor_user_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.customer_authorization_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- LAWFUL_BASIS: Art. 7 GDPR — WORM event identifier
  grant_id uuid NOT NULL REFERENCES public.customer_authorization_grants(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 7 GDPR — parent authorization grant
  event_sequence integer NOT NULL CHECK (event_sequence >= 1), -- LAWFUL_BASIS: Art. 7 GDPR — monotonic per-grant sequence
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 7 GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 7 GDPR — workspace tenancy binding
  actor_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 7 GDPR — actor identity; nulled under Art. 17 WORM carve-out
  actor_pseudonym_hmac text NOT NULL CHECK (actor_pseudonym_hmac ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 7 GDPR — HMAC-pseudonymized hash-chain preimage actor
  event_type text NOT NULL CHECK (event_type IN (
    'GRANT_ISSUED',
    'INFERENCE_INSTRUCTION_RECORDED',
    'GRANT_WITHDRAWN',
    'GRANT_EXPIRED',
    'GRANT_CONSUMED'
  )), -- LAWFUL_BASIS: Art. 7 GDPR — authorization event kind
  previous_event_sha256 text NOT NULL CHECK (previous_event_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 7 GDPR — hash chain link (genesis 64x'0')
  event_sha256 text NOT NULL CHECK (event_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 7 GDPR — canonical HMAC-pseudonymized event hash
  created_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 7 GDPR — event timestamp
  UNIQUE (grant_id, event_sequence),
  UNIQUE (grant_id, previous_event_sha256)
);

CREATE INDEX IF NOT EXISTS customer_authorization_events_actor_user_idx
  ON public.customer_authorization_events (actor_user_id)
  WHERE actor_user_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.customer_authorization_receipts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), -- LAWFUL_BASIS: Art. 7 GDPR — WORM receipt identifier
  grant_id uuid NOT NULL REFERENCES public.customer_authorization_grants(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 7 GDPR — linked authorization grant
  event_id bigint NOT NULL REFERENCES public.customer_authorization_events(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 7 GDPR — linked authorization event
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 7 GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 7 GDPR — workspace tenancy binding
  actor_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 7 GDPR — actor identity; nulled under Art. 17 WORM carve-out
  actor_pseudonym_hmac text NOT NULL CHECK (actor_pseudonym_hmac ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 7 GDPR — ADR-029 pseudonymized actor hash
  receipt_kind text NOT NULL CHECK (receipt_kind IN (
    'VALIDATION_GRANT',
    'INFERENCE_INSTRUCTION',
    'INFERENCE_GRANT',
    'GRANT_WITHDRAWAL'
  )), -- LAWFUL_BASIS: Art. 7 GDPR — receipt category
  canonical_payload_sha256 text NOT NULL CHECK (canonical_payload_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 7 GDPR — canonical RFC 8785 receipt digest
  created_at timestamptz NOT NULL DEFAULT now() -- LAWFUL_BASIS: Art. 7 GDPR — receipt creation timestamp
);

CREATE INDEX IF NOT EXISTS customer_authorization_receipts_grant_idx
  ON public.customer_authorization_receipts (grant_id, created_at DESC);

CREATE INDEX IF NOT EXISTS customer_authorization_receipts_actor_user_idx
  ON public.customer_authorization_receipts (actor_user_id)
  WHERE actor_user_id IS NOT NULL;

ALTER TABLE public.customer_authorization_grants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_authorization_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_authorization_receipts ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.customer_authorization_grants FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.customer_authorization_events FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.customer_authorization_receipts FROM PUBLIC, anon, authenticated, service_role;

-- soleur:no-data-api: public.customer_authorization_grants — RPC-only authorization grants; zero direct data-API table privileges
-- soleur:no-data-api: public.customer_authorization_events — RPC-only WORM hash-chained events; zero data-API table privileges
-- soleur:no-data-api: public.customer_authorization_events_id_seq — owned by RPC-only WORM events table; zero data-API sequence privileges
-- soleur:no-data-api: public.customer_authorization_receipts — RPC-only WORM receipts; zero data-API table privileges
REVOKE ALL ON SEQUENCE public.customer_authorization_events_id_seq FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.guard_customer_authorization_worm()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'customer authorization ledger is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'UPDATE' THEN
    IF current_setting('app.worm_bypass', true) = '1'
       AND NEW.actor_user_id IS NULL
       AND (to_jsonb(NEW) - 'actor_user_id') = (to_jsonb(OLD) - 'actor_user_id') THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'customer authorization ledger is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_customer_authorization_worm()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS customer_authorization_events_worm ON public.customer_authorization_events;
CREATE TRIGGER customer_authorization_events_worm
  BEFORE UPDATE OR DELETE ON public.customer_authorization_events
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_customer_authorization_worm();

DROP TRIGGER IF EXISTS customer_authorization_receipts_worm ON public.customer_authorization_receipts;
CREATE TRIGGER customer_authorization_receipts_worm
  BEFORE UPDATE OR DELETE ON public.customer_authorization_receipts
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_customer_authorization_worm();

-- Never clear withdrawn_at on customer_authorization_grants once set.
CREATE OR REPLACE FUNCTION public.guard_customer_authorization_grant_monotonic()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF OLD.withdrawn_at IS NOT NULL AND NEW.withdrawn_at IS NULL THEN
    RAISE EXCEPTION 'withdrawn_at is immutable once set' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_customer_authorization_grant_monotonic()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS customer_authorization_grants_monotonic ON public.customer_authorization_grants;
CREATE TRIGGER customer_authorization_grants_monotonic
  BEFORE UPDATE ON public.customer_authorization_grants
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_customer_authorization_grant_monotonic();

CREATE OR REPLACE FUNCTION public.issue_customer_authorization_grant(
  p_organization_id uuid,
  p_workspace_id uuid,
  p_actor_user_id uuid,
  p_actor_pseudonym_hmac text,
  p_api_key_version_id uuid,
  p_residency_policy_id uuid,
  p_grant_scope text,
  p_content_scope_id text,
  p_allowed_boundaries text[],
  p_terms_version text,
  p_terms_digest_sha256 text,
  p_idempotency_key text,
  p_payload_sha256 text,
  p_event_sha256 text,
  p_expires_at timestamptz
)
  RETURNS public.customer_authorization_grants
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_kv public.api_key_versions;
  v_grant public.customer_authorization_grants;
  v_event_id bigint;
  v_genesis text := repeat('0', 64);
  v_chained_hash text;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'customer_authorization: service role only' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.workspaces
     WHERE id = p_workspace_id
       AND organization_id = p_organization_id
  ) THEN
    RAISE EXCEPTION 'workspace does not belong to organization' USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_workspace_member(p_workspace_id, p_actor_user_id) THEN
    RAISE EXCEPTION 'workspace membership required' USING ERRCODE = '42501';
  END IF;

  IF p_residency_policy_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.opencode_residency_policies
     WHERE id = p_residency_policy_id
       AND workspace_id = p_workspace_id
       AND organization_id = p_organization_id
  ) THEN
    RAISE EXCEPTION 'residency_policy_id does not belong to workspace/organization' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('opencode_auth_grant:' || p_workspace_id::text || ':' || p_idempotency_key));

  SELECT * INTO v_kv
    FROM public.api_key_versions
   WHERE id = p_api_key_version_id
     AND workspace_id = p_workspace_id
     AND organization_id = p_organization_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'credential version not found in workspace' USING ERRCODE = '42501';
  END IF;

  IF v_kv.credential_owner_user_id IS DISTINCT FROM p_actor_user_id THEN
    RAISE EXCEPTION 'credential owner authorization required' USING ERRCODE = '42501';
  END IF;

  IF p_grant_scope = 'credential_validation'
     AND v_kv.status NOT IN ('CANDIDATE_UNVALIDATED', 'STORED_INACTIVE') THEN
    RAISE EXCEPTION 'credential_validation grant requires a live candidate version' USING ERRCODE = '22023';
  END IF;

  IF p_grant_scope = 'inference'
     AND v_kv.status NOT IN ('STORED_INACTIVE', 'ACTIVE') THEN
    RAISE EXCEPTION 'inference grant requires a validated or active credential version' USING ERRCODE = '22023';
  END IF;

  IF v_kv.content_scope_id IS DISTINCT FROM p_content_scope_id THEN
    RAISE EXCEPTION 'content_scope_id mismatch with credential version' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_grant
    FROM public.customer_authorization_grants
   WHERE workspace_id = p_workspace_id
     AND idempotency_key = p_idempotency_key;

  IF FOUND THEN
    IF v_grant.payload_sha256 IS DISTINCT FROM p_payload_sha256 THEN
      RAISE EXCEPTION 'idempotency key conflict with distinct payload' USING ERRCODE = '23P01';
    END IF;
    RETURN v_grant;
  END IF;

  INSERT INTO public.customer_authorization_grants (
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    api_key_version_id,
    residency_policy_id,
    credential_id,
    credential_version,
    encryption_envelope_version,
    key_purpose,
    grant_scope,
    content_scope_id,
    allowed_boundaries,
    terms_version,
    terms_digest_sha256,
    idempotency_key,
    payload_sha256,
    status,
    expires_at
  ) VALUES (
    p_organization_id,
    p_workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    v_kv.id,
    p_residency_policy_id,
    v_kv.credential_id,
    v_kv.credential_version,
    v_kv.encryption_envelope_version,
    v_kv.key_purpose,
    p_grant_scope,
    p_content_scope_id,
    p_allowed_boundaries,
    p_terms_version,
    p_terms_digest_sha256,
    p_idempotency_key,
    p_payload_sha256,
    'ACTIVE',
    p_expires_at
  )
  RETURNING * INTO v_grant;

  v_chained_hash := encode(
    sha256(convert_to('1|' || v_genesis || '|GRANT_ISSUED|' || p_actor_pseudonym_hmac || '|' || p_payload_sha256 || '|' || p_event_sha256, 'UTF8')),
    'hex'
  );

  INSERT INTO public.customer_authorization_events (
    grant_id,
    event_sequence,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    event_type,
    previous_event_sha256,
    event_sha256
  ) VALUES (
    v_grant.id,
    1,
    p_organization_id,
    p_workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    'GRANT_ISSUED',
    v_genesis,
    v_chained_hash
  )
  RETURNING id INTO v_event_id;

  INSERT INTO public.customer_authorization_receipts (
    grant_id,
    event_id,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    receipt_kind,
    canonical_payload_sha256
  ) VALUES (
    v_grant.id,
    v_event_id,
    p_organization_id,
    p_workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    CASE WHEN p_grant_scope = 'inference' THEN 'INFERENCE_GRANT' ELSE 'VALIDATION_GRANT' END,
    p_payload_sha256
  );

  RETURN v_grant;
END;
$$;

REVOKE ALL ON FUNCTION public.issue_customer_authorization_grant(uuid, uuid, uuid, text, uuid, uuid, text, text, text[], text, text, text, text, text, timestamptz)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.issue_customer_authorization_grant(uuid, uuid, uuid, text, uuid, uuid, text, text, text[], text, text, text, text, text, timestamptz)
  TO service_role;

CREATE OR REPLACE FUNCTION public.record_customer_inference_instruction(
  p_grant_id uuid,
  p_workspace_id uuid,
  p_credential_id uuid,
  p_credential_version integer,
  p_content_scope_id text,
  p_actor_user_id uuid,
  p_actor_pseudonym_hmac text,
  p_payload_sha256 text,
  p_event_sha256 text
)
  RETURNS public.customer_authorization_receipts
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_grant public.customer_authorization_grants;
  v_last_seq integer;
  v_last_hash text;
  v_next_seq integer;
  v_prev_hash text;
  v_chained_hash text;
  v_event_id bigint;
  v_receipt public.customer_authorization_receipts;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'customer_authorization: service role only' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_grant
    FROM public.customer_authorization_grants
   WHERE id = p_grant_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'authorization grant not found' USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_workspace_member(v_grant.workspace_id, p_actor_user_id) THEN
    RAISE EXCEPTION 'workspace membership required' USING ERRCODE = '42501';
  END IF;

  IF v_grant.actor_user_id IS DISTINCT FROM p_actor_user_id THEN
    RAISE EXCEPTION 'grant owner mismatch' USING ERRCODE = '42501';
  END IF;

  IF v_grant.grant_scope IS DISTINCT FROM 'inference' THEN
    RAISE EXCEPTION 'instruction recording requires an inference grant' USING ERRCODE = '22023';
  END IF;

  IF v_grant.workspace_id IS DISTINCT FROM p_workspace_id
     OR v_grant.credential_id IS DISTINCT FROM p_credential_id
     OR v_grant.credential_version IS DISTINCT FROM p_credential_version
     OR v_grant.content_scope_id IS DISTINCT FROM p_content_scope_id THEN
    RAISE EXCEPTION 'grant tuple mismatch (workspace/credential/version/content_scope)' USING ERRCODE = '42501';
  END IF;

  IF v_grant.status <> 'ACTIVE' OR v_grant.expires_at <= now() THEN
    RAISE EXCEPTION 'grant is not active for instruction recording' USING ERRCODE = '22023';
  END IF;

  SELECT event_sequence, event_sha256
    INTO v_last_seq, v_last_hash
    FROM public.customer_authorization_events
   WHERE grant_id = v_grant.id
   ORDER BY event_sequence DESC
   LIMIT 1;

  v_next_seq := COALESCE(v_last_seq, 0) + 1;
  v_prev_hash := COALESCE(v_last_hash, repeat('0', 64));
  v_chained_hash := encode(
    sha256(convert_to(v_next_seq::text || '|' || v_prev_hash || '|INFERENCE_INSTRUCTION_RECORDED|' || p_actor_pseudonym_hmac || '|' || p_payload_sha256 || '|' || p_event_sha256, 'UTF8')),
    'hex'
  );

  INSERT INTO public.customer_authorization_events (
    grant_id,
    event_sequence,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    event_type,
    previous_event_sha256,
    event_sha256
  ) VALUES (
    v_grant.id,
    v_next_seq,
    v_grant.organization_id,
    v_grant.workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    'INFERENCE_INSTRUCTION_RECORDED',
    v_prev_hash,
    v_chained_hash
  )
  RETURNING id INTO v_event_id;

  INSERT INTO public.customer_authorization_receipts (
    grant_id,
    event_id,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    receipt_kind,
    canonical_payload_sha256
  ) VALUES (
    v_grant.id,
    v_event_id,
    v_grant.organization_id,
    v_grant.workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    'INFERENCE_INSTRUCTION',
    p_payload_sha256
  )
  RETURNING * INTO v_receipt;

  RETURN v_receipt;
END;
$$;

REVOKE ALL ON FUNCTION public.record_customer_inference_instruction(uuid, uuid, uuid, integer, text, uuid, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_customer_inference_instruction(uuid, uuid, uuid, integer, text, uuid, text, text, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.withdraw_customer_authorization_grant(
  p_grant_id uuid,
  p_actor_user_id uuid,
  p_actor_pseudonym_hmac text,
  p_payload_sha256 text,
  p_event_sha256 text
)
  RETURNS public.customer_authorization_grants
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_grant public.customer_authorization_grants;
  v_last_seq integer;
  v_last_hash text;
  v_next_seq integer;
  v_prev_hash text;
  v_chained_hash text;
  v_event_id bigint;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'customer_authorization: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_actor_user_id IS NULL THEN
    RAISE EXCEPTION 'actor_user_id is required' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_grant
    FROM public.customer_authorization_grants
   WHERE id = p_grant_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'authorization grant not found' USING ERRCODE = '42501';
  END IF;

  -- Unconditional membership + grant-owner/workspace-owner authorization against p_actor_user_id.
  IF NOT public.is_workspace_member(v_grant.workspace_id, p_actor_user_id) THEN
    RAISE EXCEPTION 'workspace membership required' USING ERRCODE = '42501';
  END IF;
  IF v_grant.actor_user_id IS DISTINCT FROM p_actor_user_id
     AND NOT public.is_workspace_owner(v_grant.workspace_id, p_actor_user_id) THEN
    RAISE EXCEPTION 'grant withdrawal requires grant owner or workspace owner' USING ERRCODE = '42501';
  END IF;

  IF v_grant.status = 'WITHDRAWN' THEN
    RETURN v_grant;
  END IF;

  UPDATE public.customer_authorization_grants
     SET status = 'WITHDRAWN',
         withdrawn_at = COALESCE(withdrawn_at, now())
   WHERE id = v_grant.id
   RETURNING * INTO v_grant;

  SELECT event_sequence, event_sha256
    INTO v_last_seq, v_last_hash
    FROM public.customer_authorization_events
   WHERE grant_id = v_grant.id
   ORDER BY event_sequence DESC
   LIMIT 1;

  v_next_seq := COALESCE(v_last_seq, 0) + 1;
  v_prev_hash := COALESCE(v_last_hash, repeat('0', 64));
  v_chained_hash := encode(
    sha256(convert_to(v_next_seq::text || '|' || v_prev_hash || '|GRANT_WITHDRAWN|' || p_actor_pseudonym_hmac || '|' || p_payload_sha256 || '|' || p_event_sha256, 'UTF8')),
    'hex'
  );

  INSERT INTO public.customer_authorization_events (
    grant_id,
    event_sequence,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    event_type,
    previous_event_sha256,
    event_sha256
  ) VALUES (
    v_grant.id,
    v_next_seq,
    v_grant.organization_id,
    v_grant.workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    'GRANT_WITHDRAWN',
    v_prev_hash,
    v_chained_hash
  )
  RETURNING id INTO v_event_id;

  INSERT INTO public.customer_authorization_receipts (
    grant_id,
    event_id,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    receipt_kind,
    canonical_payload_sha256
  ) VALUES (
    v_grant.id,
    v_event_id,
    v_grant.organization_id,
    v_grant.workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    'GRANT_WITHDRAWAL',
    p_payload_sha256
  );

  RETURN v_grant;
END;
$$;

REVOKE ALL ON FUNCTION public.withdraw_customer_authorization_grant(uuid, uuid, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.withdraw_customer_authorization_grant(uuid, uuid, text, text, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.anonymise_opencode_customer_authorization(p_user_id uuid)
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
    RAISE EXCEPTION 'opencode_customer_authorization: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RETURN 0;
  END IF;

  UPDATE public.customer_authorization_grants
     SET status = CASE WHEN status = 'ACTIVE' THEN 'WITHDRAWN' ELSE status END,
         withdrawn_at = CASE WHEN status = 'ACTIVE' THEN COALESCE(withdrawn_at, now()) ELSE withdrawn_at END,
         actor_user_id = NULL
   WHERE actor_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;

  PERFORM set_config('app.worm_bypass', '1', true);
  UPDATE public.customer_authorization_events
     SET actor_user_id = NULL
   WHERE actor_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;

  UPDATE public.customer_authorization_receipts
     SET actor_user_id = NULL
   WHERE actor_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;
  PERFORM set_config('app.worm_bypass', '', true);

  RETURN v_updated;
END;
$$;

REVOKE ALL ON FUNCTION public.anonymise_opencode_customer_authorization(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.anonymise_opencode_customer_authorization(uuid)
  TO service_role;
