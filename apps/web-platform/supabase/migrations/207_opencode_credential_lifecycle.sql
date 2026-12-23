-- 207_opencode_credential_lifecycle.sql
-- Stage-2 PR C / W44 + W43 (CTO T44, T45, T47a): Sole OpenRouter credential version store
-- (api_key_versions), metadata-only leases (api_key_leases), and WORM lifecycle events
-- (api_key_lifecycle_events). No public.api_keys projection or api_keys_provider_check edit (T44).
--
-- LAWFUL_BASIS: Art. 6(1)(b) GDPR (customer-instructed BYOK execution) & Art. 6(1)(f) GDPR (security/audit lineage).
-- RETENTION:
--   * Ciphertext/iv/auth_tag NULLed immediately on promotion (SUPERSEDED), revocation, deletion, or candidate TTL expiry
--     (15 minutes CANDIDATE_UNVALIDATED; 24 hours STORED_INACTIVE per CTO T45).
--   * Immutable ARCH-06 metadata tombstones & WORM lifecycle events retained up to 7 years (OD-12) with Art. 17
--     actor/owner anonymization via anonymise_opencode_credential_lifecycle().
-- Transaction wrapping: NO top-level BEGIN/COMMIT (run-migrations.sh wraps body + _schema_migrations INSERT).

SET LOCAL lock_timeout = '5s';

-- =====================================================================
-- 0. Preconditions: foundational tables exist
-- =====================================================================

DO $$
BEGIN
  IF to_regclass('public.organizations') IS NULL
     OR to_regclass('public.workspaces') IS NULL
     OR to_regclass('public.users') IS NULL
     OR to_regclass('public.workspace_members') IS NULL THEN
    RAISE EXCEPTION USING
      MESSAGE = 'Migration 207 precondition failed: organizations, workspaces, users, and workspace_members must exist before 207',
      HINT = 'Verify prior migrations are applied before applying 207_opencode_credential_lifecycle.sql.';
  END IF;
END $$;

-- =====================================================================
-- 1. Tables (zero seed rows inserted; no public.api_keys edits per T44)
-- =====================================================================

CREATE TABLE IF NOT EXISTS public.api_key_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — immutable credential version row identifier
  credential_id uuid NOT NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — logical customer credential identifier shared across rotations
  credential_version integer NOT NULL CHECK (credential_version >= 1), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — monotonic version per logical credential
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — workspace tenancy binding
  credential_owner_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — credential owner identity; nulled by Art. 17 anonymise RPC
  provider text NOT NULL CHECK (provider IN ('openrouter')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — bounded provider identifier
  key_purpose text NOT NULL CHECK (key_purpose IN ('byok_inference', 'credential_validation', 'managed_model1')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — explicit processing purpose binding
  content_scope_id text NOT NULL CHECK (length(content_scope_id) BETWEEN 1 AND 256), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — server-derived fail-closed content scope binding
  encryption_envelope_version integer NOT NULL DEFAULT 1 CHECK (encryption_envelope_version >= 1), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — independent SBYK envelope selector
  status text NOT NULL CHECK (status IN (
    'CANDIDATE_UNVALIDATED',
    'STORED_INACTIVE',
    'ACTIVE',
    'SUPERSEDED',
    'SUPERSEDED_UNPROMOTED',
    'REVOKED_LOCAL',
    'EXPIRED_UNVALIDATED',
    'EXPIRED_INACTIVE',
    'DELETED'
  )), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — authoritative lifecycle state
  local_state text NOT NULL DEFAULT 'pending' CHECK (local_state IN ('pending', 'confirmed', 'partial', 'unknown', 'revoked', 'deleted')), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — local lifecycle read-back state
  provider_state text NOT NULL DEFAULT 'unknown' CHECK (provider_state IN ('unknown', 'validated', 'confirmed', 'partial', 'customer_managed_external')), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — independent provider read-back state
  encrypted_key text NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — base64 SBYK v1 broker-encrypted secret; NULLed on promotion/revocation/expiry
  iv text NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — base64 12-byte GCM IV; NULLed with ciphertext
  auth_tag text NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — base64 16-byte GCM auth tag; NULLed with ciphertext
  key_fingerprint_sha256 text NULL CHECK (key_fingerprint_sha256 IS NULL OR key_fingerprint_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — non-reversible HMAC/SHA-256 tombstone fingerprint
  candidate_expires_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — hard TTL (15m unvalidated / 24h stored_inactive per T45)
  validated_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — broker validation timestamp
  promoted_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — locked promotion timestamp
  ciphertext_nulled_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — timestamp ciphertext bytes were zeroed/NULLed
  created_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — version row creation timestamp
  updated_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — version row last transition timestamp
  UNIQUE (credential_id, key_purpose, credential_version),
  CONSTRAINT api_key_versions_ciphertext_tuple_chk CHECK (
    (encrypted_key IS NULL AND iv IS NULL AND auth_tag IS NULL)
    OR (encrypted_key IS NOT NULL AND iv IS NOT NULL AND auth_tag IS NOT NULL)
  ),
  CONSTRAINT api_key_versions_terminal_no_ciphertext_chk CHECK (
    status NOT IN ('SUPERSEDED', 'SUPERSEDED_UNPROMOTED', 'REVOKED_LOCAL', 'EXPIRED_UNVALIDATED', 'EXPIRED_INACTIVE', 'DELETED')
    OR encrypted_key IS NULL
  )
);

-- Single live candidate per (credential_id, key_purpose) per CTO T45.
CREATE UNIQUE INDEX IF NOT EXISTS api_key_versions_single_live_candidate_uniq
  ON public.api_key_versions (credential_id, key_purpose)
  WHERE status IN ('CANDIDATE_UNVALIDATED', 'STORED_INACTIVE');

-- Single ACTIVE version per (credential_id, key_purpose).
CREATE UNIQUE INDEX IF NOT EXISTS api_key_versions_single_active_uniq
  ON public.api_key_versions (credential_id, key_purpose)
  WHERE status = 'ACTIVE';

CREATE INDEX IF NOT EXISTS api_key_versions_workspace_status_idx
  ON public.api_key_versions (workspace_id, status, updated_at DESC);

CREATE INDEX IF NOT EXISTS api_key_versions_candidate_expiry_idx
  ON public.api_key_versions (candidate_expires_at)
  WHERE status IN ('CANDIDATE_UNVALIDATED', 'STORED_INACTIVE') AND candidate_expires_at IS NOT NULL;

CREATE INDEX IF NOT EXISTS api_key_versions_owner_user_idx
  ON public.api_key_versions (credential_owner_user_id)
  WHERE credential_owner_user_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.api_key_leases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — metadata-only lease identifier
  api_key_version_id uuid NOT NULL REFERENCES public.api_key_versions(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — bound credential version row
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — workspace tenancy binding
  actor_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — acting user identity; nulled on Art. 17 erasure
  attempt_id text NOT NULL CHECK (length(attempt_id) BETWEEN 1 AND 128), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR — single-use per-attempt correlation
  capability_id_sha256 text NOT NULL CHECK (capability_id_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — hash of single-use capability identifier (never raw token)
  status text NOT NULL CHECK (status IN ('ISSUED', 'CONSUMED', 'REVOKED', 'EXPIRED')), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — lease metadata state
  issued_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — lease issue timestamp
  expires_at timestamptz NOT NULL, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — lease hard expiry timestamp
  consumed_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — single-use consumption timestamp
  revoked_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — revocation timestamp
  UNIQUE (attempt_id)
);

CREATE INDEX IF NOT EXISTS api_key_leases_version_idx
  ON public.api_key_leases (api_key_version_id, status);

CREATE INDEX IF NOT EXISTS api_key_leases_actor_user_idx
  ON public.api_key_leases (actor_user_id)
  WHERE actor_user_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.api_key_lifecycle_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — WORM audit event sequence
  api_key_version_id uuid NOT NULL REFERENCES public.api_key_versions(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — credential version audited
  credential_id uuid NOT NULL, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — logical credential identifier
  credential_version integer NOT NULL CHECK (credential_version >= 1), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — version audited
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — organization tenancy binding
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — workspace tenancy binding
  actor_user_id uuid NULL REFERENCES public.users(id) ON DELETE RESTRICT, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — actor user id; nulled under Art. 17 WORM carve-out
  actor_pseudonym_hmac text NULL CHECK (actor_pseudonym_hmac IS NULL OR actor_pseudonym_hmac ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — ADR-029 pseudonymized actor hash
  event_type text NOT NULL CHECK (event_type IN (
    'CANDIDATE_MINTED',
    'CANDIDATE_STORED_INACTIVE',
    'CANDIDATE_SUPERSEDED_UNPROMOTED',
    'CANDIDATE_EXPIRED',
    'VERSION_PROMOTED_ACTIVE',
    'VERSION_SUPERSEDED',
    'VERSION_REVOKED_LOCAL',
    'VERSION_DELETED',
    'ART17_ANONYMISED'
  )), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — lifecycle transition kind
  payload_sha256 text NOT NULL CHECK (payload_sha256 ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — canonical event digest
  created_at timestamptz NOT NULL DEFAULT now() -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — append-only event timestamp
);

CREATE INDEX IF NOT EXISTS api_key_lifecycle_events_cred_idx
  ON public.api_key_lifecycle_events (credential_id, id DESC);

CREATE INDEX IF NOT EXISTS api_key_lifecycle_events_actor_user_idx
  ON public.api_key_lifecycle_events (actor_user_id)
  WHERE actor_user_id IS NOT NULL;

-- =====================================================================
-- 2. Deny-all RLS (never FORCE) & strict table/column/sequence grants (ADR-303)
-- =====================================================================

ALTER TABLE public.api_key_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.api_key_leases ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.api_key_lifecycle_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.api_key_versions FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.api_key_leases FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.api_key_lifecycle_events FROM PUBLIC, anon, authenticated, service_role;

-- DSAR Art. 15 metadata-only SELECT on non-ciphertext columns of api_key_versions (T44).
-- Ciphertext columns (encrypted_key, iv, auth_tag) are NEVER selectable via PostgREST/data API.
GRANT SELECT (
  id,
  credential_id,
  credential_version,
  organization_id,
  workspace_id,
  credential_owner_user_id,
  provider,
  key_purpose,
  content_scope_id,
  encryption_envelope_version,
  status,
  local_state,
  provider_state,
  key_fingerprint_sha256,
  candidate_expires_at,
  validated_at,
  promoted_at,
  ciphertext_nulled_at,
  created_at,
  updated_at
) ON TABLE public.api_key_versions TO service_role;

-- soleur:no-data-api: public.api_key_leases — service-role RPC-only metadata leases; zero data-API table privileges
-- soleur:no-data-api: public.api_key_lifecycle_events — service-role RPC-only WORM audit log; zero data-API table privileges
-- soleur:no-data-api: public.api_key_lifecycle_events_id_seq — owned by RPC-only WORM table; zero data-API sequence privileges
REVOKE ALL ON SEQUENCE public.api_key_lifecycle_events_id_seq FROM PUBLIC, anon, authenticated, service_role;

-- =====================================================================
-- 3. WORM trigger on api_key_lifecycle_events with Art. 17 column-nulling carve-out
-- =====================================================================

CREATE OR REPLACE FUNCTION public.guard_api_key_lifecycle_events_worm()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'api_key_lifecycle_events is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'UPDATE' THEN
    IF current_setting('app.worm_bypass', true) = '1'
       AND NEW.actor_user_id IS NULL
       AND (to_jsonb(NEW) - 'actor_user_id') = (to_jsonb(OLD) - 'actor_user_id') THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'api_key_lifecycle_events is append-only (WORM)' USING ERRCODE = '42501';
  END IF;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_api_key_lifecycle_events_worm()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS api_key_lifecycle_events_worm ON public.api_key_lifecycle_events;
CREATE TRIGGER api_key_lifecycle_events_worm
  BEFORE UPDATE OR DELETE ON public.api_key_lifecycle_events
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_api_key_lifecycle_events_worm();

-- =====================================================================
-- 4. Service-role-only SECURITY DEFINER RPCs
-- =====================================================================

CREATE OR REPLACE FUNCTION public.mint_opencode_credential_candidate(
  p_organization_id uuid,
  p_workspace_id uuid,
  p_actor_user_id uuid,
  p_credential_id uuid,
  p_key_purpose text,
  p_content_scope_id text,
  p_actor_pseudonym_hmac text,
  p_payload_sha256 text
)
  RETURNS public.api_key_versions
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_cred_id uuid := COALESCE(p_credential_id, gen_random_uuid());
  v_next_ver integer;
  v_row public.api_key_versions;
  v_sup public.api_key_versions;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_credential_lifecycle: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_actor_user_id IS NULL THEN
    RAISE EXCEPTION 'actor_user_id is required' USING ERRCODE = '42501';
  END IF;

  -- Bind workspace to its authoritative organization_id (prevents cross-org spoofing).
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

  -- Serialize candidate mint/rotation per logical credential.
  PERFORM pg_advisory_xact_lock(hashtext('opencode_cred:' || v_cred_id::text || ':' || p_key_purpose));

  -- Cross-tenant / cross-owner / cross-scope credential_id guard when rotating an existing logical credential.
  IF p_credential_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.api_key_versions
     WHERE credential_id = v_cred_id
       AND (
         organization_id IS DISTINCT FROM p_organization_id
         OR workspace_id IS DISTINCT FROM p_workspace_id
         OR credential_owner_user_id IS DISTINCT FROM p_actor_user_id
         OR content_scope_id IS DISTINCT FROM p_content_scope_id
       )
  ) THEN
    RAISE EXCEPTION 'credential_id belongs to another tenant, owner, or content_scope' USING ERRCODE = '42501';
  END IF;

  -- T45: Single-live-candidate supersession — expire/supersede any existing live candidate and NULL ciphertext.
  FOR v_sup IN
    UPDATE public.api_key_versions
       SET status = 'SUPERSEDED_UNPROMOTED',
           local_state = 'revoked',
           encrypted_key = NULL,
           iv = NULL,
           auth_tag = NULL,
           ciphertext_nulled_at = COALESCE(ciphertext_nulled_at, now()),
           updated_at = now()
     WHERE credential_id = v_cred_id
       AND organization_id = p_organization_id
       AND workspace_id = p_workspace_id
       AND key_purpose = p_key_purpose
       AND status IN ('CANDIDATE_UNVALIDATED', 'STORED_INACTIVE')
     RETURNING *
  LOOP
    INSERT INTO public.api_key_lifecycle_events (
      api_key_version_id,
      credential_id,
      credential_version,
      organization_id,
      workspace_id,
      actor_user_id,
      actor_pseudonym_hmac,
      event_type,
      payload_sha256
    ) VALUES (
      v_sup.id,
      v_sup.credential_id,
      v_sup.credential_version,
      v_sup.organization_id,
      v_sup.workspace_id,
      p_actor_user_id,
      p_actor_pseudonym_hmac,
      'CANDIDATE_SUPERSEDED_UNPROMOTED',
      p_payload_sha256
    );
  END LOOP;

  SELECT COALESCE(MAX(credential_version), 0) + 1
    INTO v_next_ver
    FROM public.api_key_versions
   WHERE credential_id = v_cred_id
     AND organization_id = p_organization_id
     AND workspace_id = p_workspace_id
     AND key_purpose = p_key_purpose;

  INSERT INTO public.api_key_versions (
    credential_id,
    credential_version,
    organization_id,
    workspace_id,
    credential_owner_user_id,
    provider,
    key_purpose,
    content_scope_id,
    encryption_envelope_version,
    status,
    local_state,
    provider_state,
    candidate_expires_at
  ) VALUES (
    v_cred_id,
    v_next_ver,
    p_organization_id,
    p_workspace_id,
    p_actor_user_id,
    'openrouter',
    p_key_purpose,
    p_content_scope_id,
    1,
    'CANDIDATE_UNVALIDATED',
    'pending',
    'unknown',
    now() + interval '15 minutes'
  )
  RETURNING * INTO v_row;

  INSERT INTO public.api_key_lifecycle_events (
    api_key_version_id,
    credential_id,
    credential_version,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    event_type,
    payload_sha256
  ) VALUES (
    v_row.id,
    v_row.credential_id,
    v_row.credential_version,
    v_row.organization_id,
    v_row.workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    'CANDIDATE_MINTED',
    p_payload_sha256
  );

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.mint_opencode_credential_candidate(uuid, uuid, uuid, uuid, text, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mint_opencode_credential_candidate(uuid, uuid, uuid, uuid, text, text, text, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.store_opencode_credential_candidate(
  p_api_key_version_id uuid,
  p_actor_user_id uuid,
  p_encrypted_key text,
  p_iv text,
  p_auth_tag text,
  p_key_fingerprint_sha256 text,
  p_actor_pseudonym_hmac text,
  p_payload_sha256 text
)
  RETURNS public.api_key_versions
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.api_key_versions;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_credential_lifecycle: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_actor_user_id IS NULL THEN
    RAISE EXCEPTION 'actor_user_id is required' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_row
    FROM public.api_key_versions
   WHERE id = p_api_key_version_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'credential candidate not found' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.is_workspace_member(v_row.workspace_id, p_actor_user_id) THEN
    RAISE EXCEPTION 'workspace membership required' USING ERRCODE = '42501';
  END IF;

  IF v_row.credential_owner_user_id IS DISTINCT FROM p_actor_user_id THEN
    RAISE EXCEPTION 'credential owner mismatch' USING ERRCODE = '42501';
  END IF;

  IF v_row.status <> 'CANDIDATE_UNVALIDATED' THEN
    RAISE EXCEPTION 'credential candidate is not in CANDIDATE_UNVALIDATED state' USING ERRCODE = '22023';
  END IF;

  IF v_row.candidate_expires_at IS NOT NULL AND v_row.candidate_expires_at <= now() THEN
    UPDATE public.api_key_versions
       SET status = 'EXPIRED_UNVALIDATED',
           local_state = 'revoked',
           encrypted_key = NULL,
           iv = NULL,
           auth_tag = NULL,
           ciphertext_nulled_at = COALESCE(ciphertext_nulled_at, now()),
           updated_at = now()
     WHERE id = v_row.id
     RETURNING * INTO v_row;

    INSERT INTO public.api_key_lifecycle_events (
      api_key_version_id,
      credential_id,
      credential_version,
      organization_id,
      workspace_id,
      actor_user_id,
      actor_pseudonym_hmac,
      event_type,
      payload_sha256
    ) VALUES (
      v_row.id,
      v_row.credential_id,
      v_row.credential_version,
      v_row.organization_id,
      v_row.workspace_id,
      p_actor_user_id,
      p_actor_pseudonym_hmac,
      'CANDIDATE_EXPIRED',
      p_payload_sha256
    );

    -- Return transitioned EXPIRED_UNVALIDATED metadata row without raising so ciphertext NULLing commits.
    v_row.encrypted_key := NULL;
    v_row.iv := NULL;
    v_row.auth_tag := NULL;
    RETURN v_row;
  END IF;

  UPDATE public.api_key_versions
     SET status = 'STORED_INACTIVE',
         local_state = 'confirmed',
         provider_state = 'validated',
         encrypted_key = p_encrypted_key,
         iv = p_iv,
         auth_tag = p_auth_tag,
         key_fingerprint_sha256 = p_key_fingerprint_sha256,
         validated_at = now(),
         candidate_expires_at = now() + interval '24 hours',
         updated_at = now()
   WHERE id = v_row.id
   RETURNING * INTO v_row;

  INSERT INTO public.api_key_lifecycle_events (
    api_key_version_id,
    credential_id,
    credential_version,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    event_type,
    payload_sha256
  ) VALUES (
    v_row.id,
    v_row.credential_id,
    v_row.credential_version,
    v_row.organization_id,
    v_row.workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    'CANDIDATE_STORED_INACTIVE',
    p_payload_sha256
  );

  -- Never echo ciphertext/iv/auth_tag back over PostgREST to the web container (T43/T44).
  v_row.encrypted_key := NULL;
  v_row.iv := NULL;
  v_row.auth_tag := NULL;
  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.store_opencode_credential_candidate(uuid, uuid, text, text, text, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.store_opencode_credential_candidate(uuid, uuid, text, text, text, text, text, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.promote_opencode_credential_version(
  p_api_key_version_id uuid,
  p_expected_credential_version integer,
  p_actor_user_id uuid,
  p_actor_pseudonym_hmac text,
  p_payload_sha256 text
)
  RETURNS public.api_key_versions
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_cred_id uuid;
  v_purpose text;
  v_row public.api_key_versions;
  v_prev public.api_key_versions;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_credential_lifecycle: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_actor_user_id IS NULL THEN
    RAISE EXCEPTION 'actor_user_id is required' USING ERRCODE = '42501';
  END IF;

  -- Lock order parity with mint_opencode_credential_candidate: read immutable key tuple without
  -- row lock, acquire advisory xact lock FIRST, then FOR UPDATE (prevents AB-BA deadlock 40P01).
  SELECT credential_id, key_purpose
    INTO v_cred_id, v_purpose
    FROM public.api_key_versions
   WHERE id = p_api_key_version_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'credential candidate not found' USING ERRCODE = 'P0002';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('opencode_cred:' || v_cred_id::text || ':' || v_purpose));

  SELECT * INTO v_row
    FROM public.api_key_versions
   WHERE id = p_api_key_version_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'credential candidate not found' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.is_workspace_member(v_row.workspace_id, p_actor_user_id) THEN
    RAISE EXCEPTION 'workspace membership required' USING ERRCODE = '42501';
  END IF;

  IF v_row.credential_owner_user_id IS DISTINCT FROM p_actor_user_id THEN
    RAISE EXCEPTION 'credential owner mismatch' USING ERRCODE = '42501';
  END IF;

  IF v_row.credential_version IS DISTINCT FROM p_expected_credential_version THEN
    RAISE EXCEPTION 'competing rotation version mismatch' USING ERRCODE = '40001';
  END IF;

  IF v_row.status <> 'STORED_INACTIVE' THEN
    RAISE EXCEPTION 'credential candidate must be STORED_INACTIVE to promote' USING ERRCODE = '22023';
  END IF;

  IF v_row.candidate_expires_at IS NOT NULL AND v_row.candidate_expires_at <= now() THEN
    UPDATE public.api_key_versions
       SET status = 'EXPIRED_INACTIVE',
           local_state = 'revoked',
           encrypted_key = NULL,
           iv = NULL,
           auth_tag = NULL,
           ciphertext_nulled_at = now(),
           updated_at = now()
     WHERE id = v_row.id
     RETURNING * INTO v_row;

    INSERT INTO public.api_key_lifecycle_events (
      api_key_version_id,
      credential_id,
      credential_version,
      organization_id,
      workspace_id,
      actor_user_id,
      actor_pseudonym_hmac,
      event_type,
      payload_sha256
    ) VALUES (
      v_row.id,
      v_row.credential_id,
      v_row.credential_version,
      v_row.organization_id,
      v_row.workspace_id,
      p_actor_user_id,
      p_actor_pseudonym_hmac,
      'CANDIDATE_EXPIRED',
      p_payload_sha256
    );

    -- Return transitioned EXPIRED_INACTIVE metadata row without raising so ciphertext NULLing commits.
    v_row.encrypted_key := NULL;
    v_row.iv := NULL;
    v_row.auth_tag := NULL;
    RETURN v_row;
  END IF;

  -- T45: Supersede prior ACTIVE row in the same tenant/workspace and NULL its ciphertext immediately.
  FOR v_prev IN
    SELECT * FROM public.api_key_versions
     WHERE credential_id = v_row.credential_id
       AND organization_id = v_row.organization_id
       AND workspace_id = v_row.workspace_id
       AND key_purpose = v_row.key_purpose
       AND status = 'ACTIVE'
       AND id <> v_row.id
     FOR UPDATE
  LOOP
    UPDATE public.api_key_versions
       SET status = 'SUPERSEDED',
           local_state = 'revoked',
           encrypted_key = NULL,
           iv = NULL,
           auth_tag = NULL,
           ciphertext_nulled_at = now(),
           updated_at = now()
     WHERE id = v_prev.id;

    INSERT INTO public.api_key_lifecycle_events (
      api_key_version_id,
      credential_id,
      credential_version,
      organization_id,
      workspace_id,
      actor_user_id,
      actor_pseudonym_hmac,
      event_type,
      payload_sha256
    ) VALUES (
      v_prev.id,
      v_prev.credential_id,
      v_prev.credential_version,
      v_prev.organization_id,
      v_prev.workspace_id,
      p_actor_user_id,
      p_actor_pseudonym_hmac,
      'VERSION_SUPERSEDED',
      p_payload_sha256
    );
  END LOOP;

  UPDATE public.api_key_versions
     SET status = 'ACTIVE',
         local_state = 'confirmed',
         promoted_at = now(),
         candidate_expires_at = NULL,
         updated_at = now()
   WHERE id = v_row.id
   RETURNING * INTO v_row;

  INSERT INTO public.api_key_lifecycle_events (
    api_key_version_id,
    credential_id,
    credential_version,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    event_type,
    payload_sha256
  ) VALUES (
    v_row.id,
    v_row.credential_id,
    v_row.credential_version,
    v_row.organization_id,
    v_row.workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    'VERSION_PROMOTED_ACTIVE',
    p_payload_sha256
  );

  -- Never echo ciphertext/iv/auth_tag back over PostgREST to the web container (T43/T44).
  v_row.encrypted_key := NULL;
  v_row.iv := NULL;
  v_row.auth_tag := NULL;
  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.promote_opencode_credential_version(uuid, integer, uuid, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.promote_opencode_credential_version(uuid, integer, uuid, text, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.revoke_opencode_credential_version(
  p_api_key_version_id uuid,
  p_actor_user_id uuid,
  p_target_status text,
  p_actor_pseudonym_hmac text,
  p_payload_sha256 text
)
  RETURNS public.api_key_versions
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.api_key_versions;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_credential_lifecycle: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_actor_user_id IS NULL THEN
    RAISE EXCEPTION 'actor_user_id is required' USING ERRCODE = '42501';
  END IF;

  IF p_target_status NOT IN ('REVOKED_LOCAL', 'DELETED') THEN
    RAISE EXCEPTION 'invalid target revocation status' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_row
    FROM public.api_key_versions
   WHERE id = p_api_key_version_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'credential version not found' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.is_workspace_member(v_row.workspace_id, p_actor_user_id) THEN
    RAISE EXCEPTION 'workspace membership required' USING ERRCODE = '42501';
  END IF;

  -- CTO T44 authorization: DELETED requires credential owner; REVOKED_LOCAL requires credential owner or workspace owner.
  IF p_target_status = 'DELETED'
     AND v_row.credential_owner_user_id IS DISTINCT FROM p_actor_user_id THEN
    RAISE EXCEPTION 'credential deletion requires credential owner' USING ERRCODE = '42501';
  END IF;
  IF p_target_status = 'REVOKED_LOCAL'
     AND v_row.credential_owner_user_id IS DISTINCT FROM p_actor_user_id
     AND NOT public.is_workspace_owner(v_row.workspace_id, p_actor_user_id) THEN
    RAISE EXCEPTION 'credential revocation requires credential owner or workspace owner' USING ERRCODE = '42501';
  END IF;

  -- Monotonic terminal-state guard: never regress DELETED, SUPERSEDED, or EXPIRED_* tombstones back to REVOKED_LOCAL.
  IF v_row.status IN ('DELETED', 'SUPERSEDED', 'SUPERSEDED_UNPROMOTED', 'EXPIRED_UNVALIDATED', 'EXPIRED_INACTIVE')
     AND p_target_status = 'REVOKED_LOCAL' THEN
    RAISE EXCEPTION 'cannot downgrade terminal credential version state % to REVOKED_LOCAL', v_row.status USING ERRCODE = '22023';
  END IF;
  IF v_row.status = 'DELETED' AND p_target_status = 'DELETED' THEN
    RETURN v_row;
  END IF;
  IF v_row.status = 'REVOKED_LOCAL' AND p_target_status = 'REVOKED_LOCAL' THEN
    RETURN v_row;
  END IF;

  UPDATE public.api_key_versions
     SET status = p_target_status,
         local_state = CASE WHEN p_target_status = 'DELETED' THEN 'deleted' ELSE 'revoked' END,
         encrypted_key = NULL,
         iv = NULL,
         auth_tag = NULL,
         ciphertext_nulled_at = COALESCE(ciphertext_nulled_at, now()),
         updated_at = now()
   WHERE id = v_row.id
   RETURNING * INTO v_row;

  UPDATE public.api_key_leases
     SET status = 'REVOKED',
         revoked_at = COALESCE(revoked_at, now())
   WHERE api_key_version_id = v_row.id
     AND status = 'ISSUED';

  INSERT INTO public.api_key_lifecycle_events (
    api_key_version_id,
    credential_id,
    credential_version,
    organization_id,
    workspace_id,
    actor_user_id,
    actor_pseudonym_hmac,
    event_type,
    payload_sha256
  ) VALUES (
    v_row.id,
    v_row.credential_id,
    v_row.credential_version,
    v_row.organization_id,
    v_row.workspace_id,
    p_actor_user_id,
    p_actor_pseudonym_hmac,
    CASE WHEN p_target_status = 'DELETED' THEN 'VERSION_DELETED' ELSE 'VERSION_REVOKED_LOCAL' END,
    p_payload_sha256
  );

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.revoke_opencode_credential_version(uuid, uuid, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.revoke_opencode_credential_version(uuid, uuid, text, text, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.expire_opencode_credential_candidates()
  RETURNS integer
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_count integer := 0;
  v_exp public.api_key_versions;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'opencode_credential_lifecycle: service role only' USING ERRCODE = '42501';
  END IF;

  FOR v_exp IN
    UPDATE public.api_key_versions
       SET status = CASE
             WHEN status = 'CANDIDATE_UNVALIDATED' THEN 'EXPIRED_UNVALIDATED'
             ELSE 'EXPIRED_INACTIVE'
           END,
           local_state = 'revoked',
           encrypted_key = NULL,
           iv = NULL,
           auth_tag = NULL,
           ciphertext_nulled_at = COALESCE(ciphertext_nulled_at, now()),
           updated_at = now()
     WHERE status IN ('CANDIDATE_UNVALIDATED', 'STORED_INACTIVE')
       AND candidate_expires_at IS NOT NULL
       AND candidate_expires_at <= now()
     RETURNING *
  LOOP
    v_count := v_count + 1;
    INSERT INTO public.api_key_lifecycle_events (
      api_key_version_id,
      credential_id,
      credential_version,
      organization_id,
      workspace_id,
      actor_user_id,
      actor_pseudonym_hmac,
      event_type,
      payload_sha256
    ) VALUES (
      v_exp.id,
      v_exp.credential_id,
      v_exp.credential_version,
      v_exp.organization_id,
      v_exp.workspace_id,
      NULL,
      repeat('0', 64),
      'CANDIDATE_EXPIRED',
      encode(sha256(convert_to('candidate_expired:' || v_exp.id::text || ':' || v_exp.status, 'UTF8')), 'hex')
    );
  END LOOP;

  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.expire_opencode_credential_candidates()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.expire_opencode_credential_candidates()
  TO service_role;

CREATE OR REPLACE FUNCTION public.anonymise_opencode_credential_lifecycle(p_user_id uuid)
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
    RAISE EXCEPTION 'opencode_credential_lifecycle: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RETURN 0;
  END IF;

  -- Revoke any live ISSUED leases (including co-members') on versions owned by p_user_id before nulling owner.
  UPDATE public.api_key_leases l
     SET status = 'REVOKED',
         revoked_at = COALESCE(l.revoked_at, now())
    FROM public.api_key_versions v
   WHERE l.api_key_version_id = v.id
     AND v.credential_owner_user_id = p_user_id
     AND l.status = 'ISSUED';
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;

  -- Preserve immutable ARCH-06 tombstones while NULLing ciphertext and owner identity.
  UPDATE public.api_key_versions
     SET status = CASE
           WHEN status IN ('CANDIDATE_UNVALIDATED', 'STORED_INACTIVE', 'ACTIVE') THEN 'DELETED'
           ELSE status
         END,
         local_state = CASE
           WHEN status IN ('CANDIDATE_UNVALIDATED', 'STORED_INACTIVE', 'ACTIVE') THEN 'deleted'
           ELSE local_state
         END,
         encrypted_key = NULL,
         iv = NULL,
         auth_tag = NULL,
         ciphertext_nulled_at = COALESCE(ciphertext_nulled_at, now()),
         credential_owner_user_id = NULL,
         updated_at = now()
   WHERE credential_owner_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;

  UPDATE public.api_key_leases
     SET status = CASE WHEN status = 'ISSUED' THEN 'REVOKED' ELSE status END,
         revoked_at = CASE WHEN status = 'ISSUED' THEN COALESCE(revoked_at, now()) ELSE revoked_at END,
         actor_user_id = NULL
   WHERE actor_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;

  PERFORM set_config('app.worm_bypass', '1', true);
  UPDATE public.api_key_lifecycle_events
     SET actor_user_id = NULL
   WHERE actor_user_id = p_user_id;
  GET DIAGNOSTICS v_tmp = ROW_COUNT;
  v_updated := v_updated + v_tmp;
  PERFORM set_config('app.worm_bypass', '', true);

  RETURN v_updated;
END;
$$;

REVOKE ALL ON FUNCTION public.anonymise_opencode_credential_lifecycle(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.anonymise_opencode_credential_lifecycle(uuid)
  TO service_role;
