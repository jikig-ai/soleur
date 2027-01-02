-- Disposable Slice B clock, cleanup-health and notice renewal prototype.
-- Production still needs trusted subject eligibility and application binding of
-- issuance facts to authenticated renewal requests.
-- This is deliberately outside the migration directory.
CREATE FUNCTION codex_retention_fixture.write_notice(
  p_conversation_id uuid,
  p_auth_mode_generation bigint,
  p_member_user_id uuid,
  p_nonce_hash text,
  p_renewal boolean,
  p_previous_nonce_hash text,
  p_previous_issued_at timestamptz,
  p_previous_membership_created_at timestamptz
) RETURNS TABLE (recorded_issued_at timestamptz, recorded_membership_created_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_member_user_id uuid := p_member_user_id;
  v_workspace_id uuid;
  v_membership_created_at timestamptz;
  v_issued_at timestamptz;
  v_nonce_hash text;
  v_checked_at timestamptz;
BEGIN
  IF v_member_user_id IS NULL OR p_auth_mode_generation IS NULL OR p_auth_mode_generation <= 0
     OR p_nonce_hash IS NULL
     OR p_nonce_hash !~ '^[a-f0-9]{64}$' THEN
    RETURN;
  END IF;

  SELECT r.workspace_id INTO v_workspace_id
    FROM public.agent_engine_runs AS r
    JOIN public.conversations AS c
      ON c.id = r.conversation_id
     AND c.workspace_id = r.workspace_id
   WHERE r.conversation_id = p_conversation_id
     AND c.user_id = v_member_user_id
     AND r.execution_kind = 'conversation'
     AND r.engine_id = 'codex'
     AND r.auth_mode_generation = p_auth_mode_generation
   ORDER BY r.id
   LIMIT 1
   FOR UPDATE OF r, c;
  IF NOT FOUND THEN
    RETURN;
  END IF;

  SELECT m.created_at INTO v_membership_created_at
    FROM public.workspace_members AS m
   WHERE m.workspace_id = v_workspace_id
     AND m.user_id = v_member_user_id
   FOR UPDATE OF m;
  IF NOT FOUND OR NOT public.is_workspace_member(v_workspace_id, v_member_user_id) THEN
    RETURN;
  END IF;

  -- The sweep can hold an issuance row independently of the conversation.
  -- Sample health after that wait and before deleting or replacing a notice.
  PERFORM FROM public.codex_history_transfer_notice_issuances AS i
   WHERE i.conversation_id = p_conversation_id AND i.member_user_id = v_member_user_id
   ORDER BY i.auth_mode_generation, i.workspace_member_created_at
   FOR UPDATE OF i;
  IF (SELECT s.healthy FROM codex_retention_fixture.status() AS s) IS DISTINCT FROM true THEN
    RETURN;
  END IF;

  SELECT i.issued_at, i.nonce_hash INTO v_issued_at, v_nonce_hash
    FROM public.codex_history_transfer_notice_issuances AS i
   WHERE i.conversation_id = p_conversation_id
     AND i.workspace_id = v_workspace_id
     AND i.member_user_id = v_member_user_id
     AND i.auth_mode_generation = p_auth_mode_generation
     AND i.workspace_member_created_at = v_membership_created_at;
  -- The conversation and membership locks also serialize consumption.
  -- A delayed ordinary retry must not recreate a consumed issuance.
  IF EXISTS (
    SELECT FROM public.codex_history_transfer_acknowledgments AS a
     WHERE a.conversation_id = p_conversation_id
       AND a.member_user_id = v_member_user_id
       AND a.auth_mode_generation = p_auth_mode_generation
       AND a.workspace_member_created_at = v_membership_created_at
  ) THEN
    RETURN;
  END IF;
  v_checked_at := clock_timestamp();
  IF p_renewal THEN
    -- The fixture trusts the service caller to supply the exact previous
    -- issuance values from server-owned state. Its proof expires after ten
    -- minutes, before any receipt created by this renewal could be swept.
    IF p_previous_membership_created_at IS DISTINCT FROM v_membership_created_at
       OR p_previous_issued_at IS NULL
       OR p_previous_issued_at > v_checked_at - interval '30 minutes'
       OR p_previous_issued_at <= v_checked_at - interval '40 minutes'
       OR p_previous_nonce_hash IS NULL OR p_previous_nonce_hash !~ '^[a-f0-9]{64}$'
       OR p_previous_nonce_hash = p_nonce_hash
       OR (v_issued_at IS NOT NULL AND
         (v_issued_at IS DISTINCT FROM p_previous_issued_at OR v_nonce_hash IS DISTINCT FROM p_previous_nonce_hash)) THEN
      RETURN;
    END IF;
  ELSIF v_issued_at <= v_checked_at - interval '30 minutes' THEN
    RETURN;
  END IF;

  DELETE FROM public.codex_history_transfer_notice_issuances AS i
   WHERE i.conversation_id = p_conversation_id
     AND i.member_user_id = v_member_user_id
     AND (i.auth_mode_generation <> p_auth_mode_generation
       OR i.workspace_member_created_at <> v_membership_created_at);

  RETURN QUERY INSERT INTO public.codex_history_transfer_notice_issuances AS issuance (
    conversation_id, workspace_id, member_user_id, auth_mode_generation, workspace_member_created_at, nonce_hash, issued_at
  ) VALUES (
    p_conversation_id, v_workspace_id, v_member_user_id, p_auth_mode_generation, v_membership_created_at, p_nonce_hash, v_checked_at
  ) ON CONFLICT (conversation_id, member_user_id, auth_mode_generation, workspace_member_created_at)
    DO UPDATE
      SET nonce_hash = EXCLUDED.nonce_hash,
          issued_at = CASE WHEN issuance.nonce_hash = EXCLUDED.nonce_hash
            THEN issuance.issued_at ELSE EXCLUDED.issued_at END,
          delivered_at = CASE WHEN issuance.nonce_hash = EXCLUDED.nonce_hash
            THEN issuance.delivered_at END
    RETURNING issuance.issued_at, issuance.workspace_member_created_at;
END;
$$;
REVOKE ALL ON FUNCTION codex_retention_fixture.write_notice(
  uuid, bigint, uuid, text, boolean, text, timestamptz, timestamptz
) FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.issue_codex_history_transfer_notice(
  p_conversation_id uuid, p_auth_mode_generation bigint, p_member_user_id uuid, p_nonce_hash text
) RETURNS boolean
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (SELECT FROM codex_retention_fixture.write_notice(
    p_conversation_id, p_auth_mode_generation, p_member_user_id, p_nonce_hash, false, NULL, NULL, NULL
  ))
$$;

CREATE FUNCTION codex_retention_fixture.issue_notice(
  p_conversation_id uuid, p_auth_mode_generation bigint, p_member_user_id uuid, p_nonce_hash text
) RETURNS TABLE (issued_at timestamptz, workspace_member_created_at timestamptz)
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT f.recorded_issued_at, f.recorded_membership_created_at
  FROM codex_retention_fixture.write_notice(
    p_conversation_id, p_auth_mode_generation, p_member_user_id, p_nonce_hash, false, NULL, NULL, NULL
  ) AS f
$$;
REVOKE ALL ON FUNCTION codex_retention_fixture.issue_notice(uuid, bigint, uuid, text) FROM PUBLIC;
GRANT USAGE ON SCHEMA codex_retention_fixture TO service_role;
GRANT EXECUTE ON FUNCTION codex_retention_fixture.issue_notice(uuid, bigint, uuid, text) TO service_role;

CREATE FUNCTION codex_retention_fixture.renew_notice(
  p_conversation_id uuid,
  p_auth_mode_generation bigint,
  p_member_user_id uuid,
  p_nonce_hash text,
  p_previous_nonce_hash text,
  p_previous_issued_at timestamptz,
  p_previous_membership_created_at timestamptz
) RETURNS TABLE (issued_at timestamptz, workspace_member_created_at timestamptz)
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT f.recorded_issued_at, f.recorded_membership_created_at
  FROM codex_retention_fixture.write_notice(
    p_conversation_id, p_auth_mode_generation, p_member_user_id, p_nonce_hash, true,
    p_previous_nonce_hash, p_previous_issued_at, p_previous_membership_created_at
  ) AS f
$$;
REVOKE ALL ON FUNCTION codex_retention_fixture.renew_notice(
  uuid, bigint, uuid, text, text, timestamptz, timestamptz
) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION codex_retention_fixture.renew_notice(
  uuid, bigint, uuid, text, text, timestamptz, timestamptz
) TO service_role;

CREATE OR REPLACE FUNCTION public.mark_codex_history_transfer_notice_delivered(
  p_conversation_id uuid, p_auth_mode_generation bigint, p_member_user_id uuid, p_nonce_hash text
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_workspace_id uuid;
  v_membership_created_at timestamptz;
  v_nonce_hash text;
  v_delivered_at timestamptz;
  v_issued_at timestamptz;
  v_checked_at timestamptz;
BEGIN
  IF p_member_user_id IS NULL OR p_auth_mode_generation IS NULL OR p_auth_mode_generation <= 0
     OR p_nonce_hash IS NULL OR p_nonce_hash !~ '^[a-f0-9]{64}$' THEN
    RETURN false;
  END IF;

  -- Match issue/ack lock order: current Codex run, then the owner's current
  -- membership epoch, then the private issuance. Never trust stale client
  -- session state for a replacement socket's repair request.
  SELECT r.workspace_id INTO v_workspace_id
    FROM public.agent_engine_runs AS r
    JOIN public.conversations AS c
      ON c.id = r.conversation_id AND c.workspace_id = r.workspace_id
   WHERE r.conversation_id = p_conversation_id
     AND c.user_id = p_member_user_id
     AND r.execution_kind = 'conversation'
     AND r.engine_id = 'codex'
     AND r.auth_mode_generation = p_auth_mode_generation
   ORDER BY r.id
   LIMIT 1
   FOR UPDATE OF r, c;
  IF NOT FOUND THEN
    RETURN false;
  END IF;

  SELECT m.created_at INTO v_membership_created_at
    FROM public.workspace_members AS m
   WHERE m.workspace_id = v_workspace_id AND m.user_id = p_member_user_id
   FOR UPDATE OF m;
  IF NOT FOUND OR NOT public.is_workspace_member(v_workspace_id, p_member_user_id) THEN
    RETURN false;
  END IF;

  SELECT i.nonce_hash, i.delivered_at, i.issued_at INTO v_nonce_hash, v_delivered_at, v_issued_at
    FROM public.codex_history_transfer_notice_issuances AS i
   WHERE i.conversation_id = p_conversation_id
     AND i.workspace_id = v_workspace_id
     AND i.member_user_id = p_member_user_id
     AND i.auth_mode_generation = p_auth_mode_generation
     AND i.workspace_member_created_at = v_membership_created_at
   FOR UPDATE OF i;
  IF NOT FOUND OR v_nonce_hash <> p_nonce_hash THEN
    RETURN false;
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.codex_history_transfer_acknowledgments AS a
     WHERE a.conversation_id = p_conversation_id
       AND a.member_user_id = p_member_user_id
       AND a.auth_mode_generation = p_auth_mode_generation
       AND a.workspace_member_created_at = v_membership_created_at
  ) THEN
    RETURN false;
  END IF;

  v_checked_at := clock_timestamp();
  IF v_issued_at <= v_checked_at - interval '30 minutes' THEN
    RETURN false;
  END IF;

  UPDATE public.codex_history_transfer_notice_issuances AS i
     SET delivered_at = coalesce(v_delivered_at, v_checked_at)
   WHERE conversation_id = p_conversation_id
     AND member_user_id = p_member_user_id
     AND auth_mode_generation = p_auth_mode_generation
     AND workspace_member_created_at = v_membership_created_at
     AND nonce_hash = p_nonce_hash;
  RETURN FOUND;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_codex_history_transfer_acknowledgment(
  p_conversation_id uuid,
  p_auth_mode_generation bigint,
  p_nonce_hash text
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_member_user_id uuid := auth.uid();
  v_workspace_id uuid;
  v_membership_created_at timestamptz;
  v_issued_at timestamptz;
BEGIN
  IF v_member_user_id IS NULL OR p_auth_mode_generation IS NULL OR p_auth_mode_generation <= 0
     OR p_nonce_hash IS NULL OR p_nonce_hash !~ '^[a-f0-9]{64}$' THEN
    RETURN false;
  END IF;

  SELECT r.workspace_id INTO v_workspace_id
    FROM public.agent_engine_runs AS r
    JOIN public.conversations AS c
      ON c.id = r.conversation_id
     AND c.workspace_id = r.workspace_id
   WHERE r.conversation_id = p_conversation_id
     AND c.user_id = v_member_user_id
     AND r.execution_kind = 'conversation'
     AND r.engine_id = 'codex'
     AND r.auth_mode_generation = p_auth_mode_generation
   FOR UPDATE OF r, c;
  IF NOT FOUND THEN
    RETURN false;
  END IF;

  SELECT m.created_at INTO v_membership_created_at
    FROM public.workspace_members AS m
   WHERE m.workspace_id = v_workspace_id
     AND m.user_id = v_member_user_id
   FOR UPDATE OF m;
  IF NOT FOUND OR NOT public.is_workspace_member(v_workspace_id, v_member_user_id) THEN
    RETURN false;
  END IF;

  SELECT i.issued_at INTO v_issued_at
    FROM public.codex_history_transfer_notice_issuances AS i
   WHERE i.conversation_id = p_conversation_id
     AND i.member_user_id = v_member_user_id
     AND i.workspace_id = v_workspace_id
     AND i.auth_mode_generation = p_auth_mode_generation
     AND i.workspace_member_created_at = v_membership_created_at
     AND i.nonce_hash = p_nonce_hash
     AND i.delivered_at IS NOT NULL
   FOR UPDATE OF i;
  IF NOT FOUND OR v_issued_at <= clock_timestamp() - interval '30 minutes' THEN
    RETURN false;
  END IF;

  DELETE FROM public.codex_history_transfer_notice_issuances AS i
   WHERE i.conversation_id = p_conversation_id
     AND i.member_user_id = v_member_user_id
     AND i.auth_mode_generation = p_auth_mode_generation
     AND i.workspace_member_created_at = v_membership_created_at
     AND i.nonce_hash = p_nonce_hash
     AND i.delivered_at IS NOT NULL;
  IF NOT FOUND THEN
    RETURN false;
  END IF;

  INSERT INTO public.codex_history_transfer_acknowledgments (
    conversation_id, member_user_id, auth_mode_generation, workspace_member_created_at
  ) VALUES (
    p_conversation_id, v_member_user_id, p_auth_mode_generation, v_membership_created_at
  ) ON CONFLICT (
    conversation_id, member_user_id, auth_mode_generation, workspace_member_created_at
  ) DO NOTHING;

  RETURN true;
END;
$$;
