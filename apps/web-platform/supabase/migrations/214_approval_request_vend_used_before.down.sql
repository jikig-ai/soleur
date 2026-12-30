-- 214_approval_request_vend_used_before.down.sql
-- Reverts 214: restores 198's create_vend_approval_request verbatim (no `used_before` in the answer; the application falls
-- back to `previous_status`). No data effect.
--
-- It refuses when the function does not exist. 198's down drops it, so running this file after that one would bring the
-- function back without 198's columns, and 180's down then refuses. Newest first: 214 before 199 and 198.
--
-- The migration runner never runs down files; this one is applied by hand as ONE transaction. Order, verify files to
-- delete and the run recipe: apps/web-platform/docs/migration-rollback.md, section
-- "Approval-request migrations (180, 189, 198, 199)". Keep 214_*.sql and its _schema_migrations row.
-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 214_approval_request_vend_used_before.down.sql

BEGIN;

SET LOCAL lock_timeout = '5s';

DO $$ BEGIN
  IF to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)') IS NULL THEN
    RAISE EXCEPTION '214 down refused: create_vend_approval_request does not exist (the 198 down has already run); there is nothing to restore';
  END IF;
END $$;

-- 198's function, verbatim but for CREATE OR REPLACE.
CREATE OR REPLACE FUNCTION public.create_vend_approval_request(
  p_workspace_id uuid,
  p_conversation_id uuid,
  p_requested_by uuid,
  p_action_sha256 text,
  p_canonical_action jsonb
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_conv    record;
  v_row     public.approval_request%ROWTYPE;
  v_created boolean := false;
  v_notify  boolean := false;
  v_count   bigint;
  v_stale   record;
  v_denied_at timestamptz;
  v_prev    text;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'approval: service role only' USING ERRCODE = '42501';
  END IF;
  PERFORM set_config('app.approval_rpc', 'on', true);

  -- This RPC creates credential vend rows and nothing else (Guard 2): it takes no tool name and inserts the vend name
  -- (CTO F56).

  IF p_action_sha256 IS NULL OR p_action_sha256 !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'approval: invalid action hash' USING ERRCODE = '22023';
  END IF;
  IF p_canonical_action IS NULL OR jsonb_typeof(p_canonical_action) <> 'object' THEN
    RAISE EXCEPTION 'approval: canonical action must be a json object' USING ERRCODE = '22023';
  END IF;

  SELECT c.workspace_id, c.archived_at INTO v_conv
    FROM public.conversations c
   WHERE c.id = p_conversation_id;
  IF NOT FOUND OR v_conv.workspace_id IS DISTINCT FROM p_workspace_id THEN
    RAISE EXCEPTION 'approval: conversation not found in workspace' USING ERRCODE = '22023';
  END IF;
  IF v_conv.archived_at IS NOT NULL THEN
    RAISE EXCEPTION 'approval: conversation closed' USING ERRCODE = 'P0001';
  END IF;
  IF NOT public.is_workspace_member(p_workspace_id, p_requested_by) THEN
    RAISE EXCEPTION 'approval: requester is not a workspace member' USING ERRCODE = '42501';
  END IF;

  -- Expire an overdue live request for the same action so it cannot block the unique index.
  FOR v_stale IN
    UPDATE public.approval_request
       SET status = 'expired', expired_at = now()
     WHERE conversation_id = p_conversation_id
       AND action_sha256 = p_action_sha256
       AND status IN ('pending', 'approved')
       AND expires_at <= now()
    RETURNING id, workspace_id
  LOOP
    PERFORM public.approval_request_inbox_settle(v_stale.workspace_id, v_stale.id, 'fyi');
  END LOOP;

  -- Only for a request that would be NEW (no live row for this exact action): deny stickiness, then the vend-class caps.
  IF NOT EXISTS (
    SELECT 1 FROM public.approval_request
     WHERE conversation_id = p_conversation_id
       AND action_sha256 = p_action_sha256
       AND status IN ('pending', 'approved')
  ) THEN
    -- Deny stickiness: a denied or revoked request for this exact action blocks a new one in this conversation for
    -- 3600 s from the decision (revoked_at for a revoke). No Owner override (CTO F33). approval_request_conv_hash_idx.
    -- HINT carries the instant the block lifts, ISO-8601 UTC (CTO F57).
    SELECT max(COALESCE(revoked_at, decided_at)) INTO v_denied_at
      FROM public.approval_request
     WHERE conversation_id = p_conversation_id
       AND action_sha256 = p_action_sha256
       AND tool_name = 'mcp__soleur_platform__credential_vend'
       AND status = 'rejected'
       AND COALESCE(revoked_at, decided_at) > now() - interval '3600 seconds';
    IF v_denied_at IS NOT NULL THEN
      RAISE EXCEPTION 'approval: this action was denied recently' USING ERRCODE = 'AP431',
        HINT = to_char((v_denied_at + interval '3600 seconds') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
    END IF;
    IF (SELECT count(*) FROM public.approval_request
         WHERE conversation_id = p_conversation_id AND status = 'pending' AND expires_at > now()
           AND tool_name = 'mcp__soleur_platform__credential_vend') >= 5 THEN
      RAISE EXCEPTION 'approval: too many pending requests' USING ERRCODE = 'AP429';
    END IF;
    IF (SELECT count(*) FROM public.approval_request
         WHERE workspace_id = p_workspace_id AND status = 'pending' AND expires_at > now()
           AND tool_name = 'mcp__soleur_platform__credential_vend') >= 20 THEN
      RAISE EXCEPTION 'approval: too many pending requests' USING ERRCODE = 'AP430';
    END IF;
  END IF;

  -- Notify (mig 198): only when no pending request of the same class in this workspace SENT a notification in the last
  -- 10 minutes. Measured from notify_sent_at, so a steady drip of new rows cannot keep the window sliding.
  v_notify := NOT EXISTS (
    SELECT 1 FROM public.approval_request x
     WHERE x.workspace_id = p_workspace_id
       AND x.tool_name = 'mcp__soleur_platform__credential_vend'
       AND x.status = 'pending'
       AND x.notify_sent_at > now() - interval '10 minutes'
  );

  INSERT INTO public.approval_request
    (workspace_id, requested_by_user_id, conversation_id, tool_name, action_sha256, canonical_action, status, expires_at,
     notify_sent_at)
  VALUES
    (p_workspace_id, p_requested_by, p_conversation_id, 'mcp__soleur_platform__credential_vend', p_action_sha256, p_canonical_action,
     'pending', now() + interval '3600 seconds', CASE WHEN v_notify THEN now() END)
  ON CONFLICT (conversation_id, action_sha256) WHERE status IN ('pending', 'approved') DO NOTHING
  RETURNING * INTO v_row;

  IF FOUND THEN
    v_created := true;
    -- The deny check above ran before the INSERT. A deny of the live row that committed while this INSERT waited on it
    -- freed the unique index and let this row through: re-check in a new statement, which sees that commit, and roll
    -- the insert back (CTO F55).
    SELECT max(COALESCE(revoked_at, decided_at)) INTO v_denied_at
      FROM public.approval_request
     WHERE conversation_id = p_conversation_id
       AND action_sha256 = p_action_sha256
       AND tool_name = 'mcp__soleur_platform__credential_vend'
       AND status = 'rejected'
       AND COALESCE(revoked_at, decided_at) > now() - interval '3600 seconds';
    IF v_denied_at IS NOT NULL THEN
      RAISE EXCEPTION 'approval: this action was denied recently' USING ERRCODE = 'AP431',
        HINT = to_char((v_denied_at + interval '3600 seconds') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
    END IF;
    -- Content-free by design (ADR-085): a static title and ids only. The deep link is built at render.
    INSERT INTO public.inbox_item (workspace_id, user_id, severity, source, title, source_ref, dedup_key)
    VALUES (p_workspace_id, NULL, 'action_required', 'approval_required', 'An action needs your approval',
            jsonb_build_object('approvalId', v_row.id, 'conversationId', p_conversation_id), v_row.id::text)
    ON CONFLICT (workspace_id, dedup_key) WHERE dedup_key IS NOT NULL DO NOTHING;
  ELSE
    v_notify := false;
    SELECT * INTO v_row
      FROM public.approval_request
     WHERE conversation_id = p_conversation_id
       AND action_sha256 = p_action_sha256
       AND status IN ('pending', 'approved');
    IF NOT FOUND THEN
      -- The live row changed state between the conflict and the read (a concurrent consume or expiry): retry.
      RAISE EXCEPTION 'approval: concurrent change, retry' USING ERRCODE = '40001';
    END IF;
  END IF;

  SELECT count(*) INTO v_count
    FROM public.approval_request
   WHERE conversation_id = p_conversation_id
     AND action_sha256 = p_action_sha256;

  -- The newest settled request for this exact action, so the caller can tell the agent an approval was already used
  -- (CTO F57). Rows of every status are settled except the live ones.
  SELECT status INTO v_prev
    FROM public.approval_request
   WHERE conversation_id = p_conversation_id
     AND action_sha256 = p_action_sha256
     AND status NOT IN ('pending', 'approved')
   ORDER BY created_at DESC, id DESC
   LIMIT 1;

  RETURN jsonb_build_object('approval', to_jsonb(v_row), 'created', v_created, 'request_count', v_count,
                            'notify', v_notify, 'expires_at', v_row.expires_at, 'previous_status', v_prev);
END;
$$;

REVOKE ALL ON FUNCTION public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)
  TO service_role;

COMMIT;
