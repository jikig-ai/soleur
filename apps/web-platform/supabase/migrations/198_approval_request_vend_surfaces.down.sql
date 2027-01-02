-- 198_approval_request_vend_surfaces.down.sql
-- Reverts 198 to the 180/189 shape: 180's approval_request_guard, create_approval_request and two-argument
-- decide_approval (verbatim), no create_vend_approval_request, no shown_action_sha256 / notify_sent_at and their CHECKs.
--
-- NOT the broker's rollback: that is the credential-broker flag off, which leaves this schema in place. This file REFUSES
-- while any approval_request row carries the vend name: its shown_action_sha256 is the proof the Owner saw the action,
-- and 180's create path would again admit vend rows without the shown-hash CHECK. It REFUSES as well while any row of
-- another tool carries a shown hash (the merge tool's, 217), because this file drops that column. It never deletes rows.
--
-- Order (CTO F61): ONE rollback PR reverts the app (an app that sends p_shown_action_sha256 fails against the
-- two-argument function), DELETES supabase/verify/198_approval_request_vend_surfaces.sql and KEEPS verify/180 (its
-- decide_approval rows find the one function by name, whatever its arguments). Merge it; once its release has run
-- migrate, run this file (verify passes before and after it), then (only if wanted) 189's down. After a hand-run down,
-- reload the PostgREST schema cache (NOTIFY pgrst, 'reload schema'). The migration runner never runs down files; it is applied by hand as ONE
-- transaction (BEGIN ... COMMIT): the ACCESS EXCLUSIVE lock is taken before the vend-row count and held through the
-- swap, so a vend row cannot appear between the check and the drop. After a production down keep 198_*.sql and its
-- _schema_migrations row (precedent: 189 down header).
-- The order above is the case before 214. Once 214 is applied, this file never runs alone: the rollback PR also deletes
-- verify/199 and verify/214, and the 214 and 199 downs run first. The full chain of approval downs and the run recipe:
-- apps/web-platform/docs/migration-rollback.md, section "Approval-request migrations (180, 189, 198, 199)".
-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 198_approval_request_vend_surfaces.down.sql

BEGIN;

SET LOCAL lock_timeout = '5s';

DO $$
DECLARE
  v_vend  integer;
  v_shown integer;
BEGIN
  LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;
  SELECT count(*) INTO v_vend
    FROM public.approval_request
   WHERE tool_name = 'mcp__soleur_platform__credential_vend';
  IF v_vend > 0 THEN
    RAISE EXCEPTION '198 down refused: % approval_request row(s) carry mcp__soleur_platform__credential_vend; the credential broker rollback is the credential-broker flag off, not this down', v_vend;
  END IF;
  SELECT count(*) INTO v_shown
    FROM public.approval_request
   WHERE shown_action_sha256 IS NOT NULL
      OR tool_name = 'mcp__soleur_platform__github_merge_pull_request';
  IF v_shown > 0 THEN
    RAISE EXCEPTION '198 down refused: % approval_request row(s) carry a shown hash or the merge tool name; dropping shown_action_sha256 would lose the proof of what the Owner was shown', v_shown;
  END IF;
END $$;

DROP FUNCTION public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb);
DROP FUNCTION public.decide_approval(uuid, text, text);

-- 180 bodies, verbatim.

CREATE OR REPLACE FUNCTION public.decide_approval(
  p_id uuid,
  p_decision text
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_row    public.approval_request%ROWTYPE;
  v_ws     uuid;
  v_ok     boolean;
  v_closed boolean;
  v_same   boolean;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'approval: authenticated callers only' USING ERRCODE = '42501';
  END IF;
  IF public.is_jti_denied_from_jwt() THEN
    RAISE EXCEPTION 'approval: token denied' USING ERRCODE = '42501';
  END IF;
  IF p_decision IS NULL OR p_decision NOT IN ('approve', 'deny') THEN
    RAISE EXCEPTION 'approval: invalid decision' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.approval_rpc', 'on', true);

  -- Owner check first, WITHOUT a lock: the same error for a missing row and a non-owner; the Owner role is
  -- re-checked at decision time (an Owner who left or lost the role is refused).
  SELECT workspace_id INTO v_ws FROM public.approval_request WHERE id = p_id;
  v_ok := FOUND AND COALESCE(public.is_workspace_owner(v_ws, auth.uid()), false);
  IF NOT v_ok THEN
    RAISE EXCEPTION 'approval: not authorized' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_row FROM public.approval_request WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'approval: concurrent change, retry' USING ERRCODE = '40001';
  END IF;

  -- Already expired (by the sweep or an earlier overdue flip), including an approved-then-expired row.
  IF v_row.status = 'expired' THEN
    RETURN jsonb_build_object('outcome', 'expired', 'approval', to_jsonb(v_row) - 'canonical_action');
  END IF;

  -- Overdue live row (pending or approved): flip to expired inline; never record or keep an overdue approval.
  IF v_row.status IN ('pending', 'approved') AND v_row.expires_at <= now() THEN
    UPDATE public.approval_request
       SET status = 'expired', expired_at = now()
     WHERE id = v_row.id
    RETURNING * INTO v_row;
    PERFORM public.approval_request_inbox_settle(v_row.workspace_id, v_row.id, 'fyi');
    RETURN jsonb_build_object('outcome', 'expired', 'approval', to_jsonb(v_row) - 'canonical_action');
  END IF;

  -- Already used: no decision can change it.
  IF v_row.status = 'consumed' THEN
    RETURN jsonb_build_object('outcome', 'conflict', 'approval', to_jsonb(v_row) - 'canonical_action');
  END IF;

  -- Already denied (or revoked): idempotent for a repeated deny, a conflict for an approve.
  IF v_row.status = 'rejected' THEN
    v_same := p_decision = 'deny';
    RETURN jsonb_build_object(
      'outcome', CASE
                   WHEN NOT v_same THEN 'conflict'
                   WHEN COALESCE(v_row.revoked_by, v_row.decided_by) IS NOT DISTINCT FROM auth.uid() THEN 'unchanged'
                   ELSE 'already_decided'
                 END,
      'approval', to_jsonb(v_row) - 'canonical_action');
  END IF;

  -- Approved and unconsumed: a repeated approve is idempotent; a deny REVOKES the approval (approved -> rejected).
  -- The closed-conversation refusal below does not apply: withdrawing an approval only reduces authority.
  IF v_row.status = 'approved' THEN
    IF p_decision = 'approve' THEN
      RETURN jsonb_build_object(
        'outcome', CASE WHEN v_row.decided_by IS NOT DISTINCT FROM auth.uid() THEN 'unchanged' ELSE 'already_decided' END,
        'approval', to_jsonb(v_row) - 'canonical_action');
    END IF;
    UPDATE public.approval_request
       SET status = 'rejected', revoked_at = now(), revoked_by = auth.uid()
     WHERE id = v_row.id
       AND status = 'approved'
    RETURNING * INTO v_row;
    IF NOT FOUND THEN
      -- Lost the race to a consume (cannot happen under the row lock; kept as the safe reading).
      SELECT * INTO v_row FROM public.approval_request WHERE id = p_id;
      RETURN jsonb_build_object('outcome', 'conflict', 'approval', to_jsonb(v_row) - 'canonical_action');
    END IF;
    -- The inbox item was already settled by the approve; nothing to repeat.
    RETURN jsonb_build_object('outcome', 'revoked', 'approval', to_jsonb(v_row) - 'canonical_action');
  END IF;

  -- Pending. A closed (archived or deleted) conversation refuses the decision and records nothing.
  SELECT (c.archived_at IS NOT NULL) INTO v_closed
    FROM public.conversations c
   WHERE c.id = v_row.conversation_id;
  IF NOT FOUND OR v_closed THEN
    RETURN jsonb_build_object('outcome', 'closed', 'approval', to_jsonb(v_row) - 'canonical_action');
  END IF;

  UPDATE public.approval_request
     SET status = CASE WHEN p_decision = 'approve' THEN 'approved' ELSE 'rejected' END,
         decided_by = auth.uid(),
         decided_at = now()
   WHERE id = v_row.id
     AND status = 'pending'
  RETURNING * INTO v_row;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'approval: concurrent change, retry' USING ERRCODE = '40001';
  END IF;

  PERFORM public.approval_request_inbox_settle(v_row.workspace_id, v_row.id, 'acted');

  RETURN jsonb_build_object('outcome', 'decided', 'approval', to_jsonb(v_row) - 'canonical_action');
END;
$$;

REVOKE ALL ON FUNCTION public.decide_approval(uuid, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.decide_approval(uuid, text)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.create_approval_request(
  p_workspace_id uuid,
  p_conversation_id uuid,
  p_requested_by uuid,
  p_tool_name text,
  p_action_sha256 text,
  p_canonical_action jsonb,
  p_ttl_seconds integer DEFAULT 86400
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
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'approval: service role only' USING ERRCODE = '42501';
  END IF;
  PERFORM set_config('app.approval_rpc', 'on', true);

  IF p_action_sha256 IS NULL OR p_action_sha256 !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'approval: invalid action hash' USING ERRCODE = '22023';
  END IF;
  IF p_canonical_action IS NULL OR jsonb_typeof(p_canonical_action) <> 'object' THEN
    RAISE EXCEPTION 'approval: canonical action must be a json object' USING ERRCODE = '22023';
  END IF;
  IF p_ttl_seconds IS NULL OR p_ttl_seconds < 60 OR p_ttl_seconds > 172800 THEN
    RAISE EXCEPTION 'approval: ttl out of range' USING ERRCODE = '22023';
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

  -- Pending caps, only for a request that would be NEW (no live row for this exact action).
  IF NOT EXISTS (
    SELECT 1 FROM public.approval_request
     WHERE conversation_id = p_conversation_id
       AND action_sha256 = p_action_sha256
       AND status IN ('pending', 'approved')
  ) THEN
    IF (SELECT count(*) FROM public.approval_request
         WHERE conversation_id = p_conversation_id AND status = 'pending' AND expires_at > now()) >= 5 THEN
      RAISE EXCEPTION 'approval: too many pending requests' USING ERRCODE = 'AP429';
    END IF;
    IF (SELECT count(*) FROM public.approval_request
         WHERE workspace_id = p_workspace_id AND status = 'pending' AND expires_at > now()) >= 20 THEN
      RAISE EXCEPTION 'approval: too many pending requests' USING ERRCODE = 'AP430';
    END IF;
  END IF;

  INSERT INTO public.approval_request
    (workspace_id, requested_by_user_id, conversation_id, tool_name, action_sha256, canonical_action, status, expires_at)
  VALUES
    (p_workspace_id, p_requested_by, p_conversation_id, p_tool_name, p_action_sha256, p_canonical_action,
     'pending', now() + make_interval(secs => p_ttl_seconds))
  ON CONFLICT (conversation_id, action_sha256) WHERE status IN ('pending', 'approved') DO NOTHING
  RETURNING * INTO v_row;

  IF FOUND THEN
    v_created := true;
    -- Content-free by design (ADR-085): a static title and ids only. The deep link is built at render.
    INSERT INTO public.inbox_item (workspace_id, user_id, severity, source, title, source_ref, dedup_key)
    VALUES (p_workspace_id, NULL, 'action_required', 'approval_required', 'An action needs your approval',
            jsonb_build_object('approvalId', v_row.id, 'conversationId', p_conversation_id), v_row.id::text)
    ON CONFLICT (workspace_id, dedup_key) WHERE dedup_key IS NOT NULL DO NOTHING;

    v_notify := NOT EXISTS (
      SELECT 1 FROM public.approval_request x
       WHERE x.workspace_id = p_workspace_id
         AND x.status = 'pending'
         AND x.id <> v_row.id
         AND x.created_at > now() - interval '10 minutes'
    );
  ELSE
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

  RETURN jsonb_build_object('approval', to_jsonb(v_row), 'created', v_created, 'request_count', v_count,
                            'notify', v_notify, 'expires_at', v_row.expires_at);
END;
$$;

REVOKE ALL ON FUNCTION public.create_approval_request(uuid, uuid, uuid, text, text, jsonb, integer)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_approval_request(uuid, uuid, uuid, text, text, jsonb, integer)
  TO service_role;

CREATE OR REPLACE FUNCTION public.approval_request_guard()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_rpc   boolean := COALESCE(current_setting('app.approval_rpc', true), '') = 'on';
  v_scrub boolean := COALESCE(current_setting('app.approval_scrub', true), '') = 'on';
  v_erase boolean := COALESCE(current_setting('app.approval_erase', true), '') = 'on';
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NOT v_rpc THEN
      RAISE EXCEPTION 'approval_request: writes go through the approval RPCs; INSERT rejected' USING ERRCODE = 'P0001';
    END IF;
    IF NEW.status <> 'pending' OR NEW.decided_at IS NOT NULL OR NEW.decided_by IS NOT NULL
       OR NEW.consumed_at IS NOT NULL OR NEW.expired_at IS NOT NULL OR NEW.unanswered_flagged_at IS NOT NULL
       OR NEW.revoked_at IS NOT NULL OR NEW.revoked_by IS NOT NULL THEN
      RAISE EXCEPTION 'approval_request: a new request must be pending and undecided' USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    -- Workspace-cascade carve-out: the RI action fires after the parent workspace row is gone.
    IF NOT EXISTS (SELECT 1 FROM public.workspaces WHERE id = OLD.workspace_id) THEN
      RETURN OLD;
    END IF;
    -- Art. 17 erasure of a personal workspace (anonymise_approval_request only): the GUC is set only inside that
    -- function and the workspace must have no member left, so a team workspace's history can never be deleted here.
    IF v_erase
       AND NOT EXISTS (SELECT 1 FROM public.workspace_members WHERE workspace_id = OLD.workspace_id) THEN
      RETURN OLD;
    END IF;
    RAISE EXCEPTION 'approval_request: DELETE rejected' USING ERRCODE = 'P0001';
  END IF;

  -- UPDATE ------------------------------------------------------------------------------------------------------
  -- (a) Art. 17 SET NULL cascade carve-out (no GUC). Cheap column checks first; the jsonb compare last.
  IF (NEW.requested_by_user_id IS DISTINCT FROM OLD.requested_by_user_id
      OR NEW.decided_by IS DISTINCT FROM OLD.decided_by
      OR NEW.revoked_by IS DISTINCT FROM OLD.revoked_by)
     AND (NEW.requested_by_user_id IS NOT DISTINCT FROM OLD.requested_by_user_id
          OR (OLD.requested_by_user_id IS NOT NULL AND NEW.requested_by_user_id IS NULL
              AND NOT EXISTS (SELECT 1 FROM public.users WHERE id = OLD.requested_by_user_id)))
     AND (NEW.decided_by IS NOT DISTINCT FROM OLD.decided_by
          OR (OLD.decided_by IS NOT NULL AND NEW.decided_by IS NULL
              AND NOT EXISTS (SELECT 1 FROM public.users WHERE id = OLD.decided_by)))
     AND (NEW.revoked_by IS NOT DISTINCT FROM OLD.revoked_by
          OR (OLD.revoked_by IS NOT NULL AND NEW.revoked_by IS NULL
              AND NOT EXISTS (SELECT 1 FROM public.users WHERE id = OLD.revoked_by)))
     AND (to_jsonb(NEW) - 'requested_by_user_id' - 'decided_by' - 'revoked_by')
         = (to_jsonb(OLD) - 'requested_by_user_id' - 'decided_by' - 'revoked_by')
  THEN
    RETURN NEW;
  END IF;

  -- (b) Text scrub / anonymise path (GUC-gated).
  IF v_scrub
     AND (NEW.canonical_action IS NOT DISTINCT FROM OLD.canonical_action
          OR (NEW.canonical_action IS NULL AND OLD.status IN ('rejected', 'expired', 'consumed')))
     AND (NEW.requested_by_user_id IS NOT DISTINCT FROM OLD.requested_by_user_id OR NEW.requested_by_user_id IS NULL)
     AND (NEW.decided_by IS NOT DISTINCT FROM OLD.decided_by OR NEW.decided_by IS NULL)
     AND (NEW.revoked_by IS NOT DISTINCT FROM OLD.revoked_by OR NEW.revoked_by IS NULL)
     AND (to_jsonb(NEW) - 'canonical_action' - 'requested_by_user_id' - 'decided_by' - 'revoked_by')
         = (to_jsonb(OLD) - 'canonical_action' - 'requested_by_user_id' - 'decided_by' - 'revoked_by')
  THEN
    RETURN NEW;
  END IF;

  -- (c) State transition through an approval RPC.
  IF NOT v_rpc THEN
    RAISE EXCEPTION 'approval_request: writes go through the approval RPCs; UPDATE rejected' USING ERRCODE = 'P0001';
  END IF;

  -- Identity columns are write-once.
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.workspace_id IS DISTINCT FROM OLD.workspace_id
     OR NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
     OR NEW.tool_name IS DISTINCT FROM OLD.tool_name
     OR NEW.action_sha256 IS DISTINCT FROM OLD.action_sha256
     OR NEW.expires_at IS DISTINCT FROM OLD.expires_at
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
     OR NEW.requested_by_user_id IS DISTINCT FROM OLD.requested_by_user_id
     OR NEW.canonical_action IS DISTINCT FROM OLD.canonical_action THEN
    RAISE EXCEPTION 'approval_request: write-once column changed' USING ERRCODE = 'P0001';
  END IF;

  -- Status machine: forward-only, plus the Owner revoke (approved -> rejected).
  IF NEW.status IS DISTINCT FROM OLD.status
     AND (OLD.status, NEW.status) NOT IN (
       ('pending', 'approved'),
       ('pending', 'rejected'),
       ('pending', 'expired'),
       ('approved', 'consumed'),
       ('approved', 'expired'),
       ('approved', 'rejected')
     ) THEN
    RAISE EXCEPTION 'approval_request: illegal status transition % -> %', OLD.status, NEW.status USING ERRCODE = 'P0001';
  END IF;

  -- decided_at / decided_by are set once, together with a pending -> approved|rejected transition.
  IF OLD.decided_at IS NOT NULL AND (NEW.decided_at IS DISTINCT FROM OLD.decided_at OR NEW.decided_by IS DISTINCT FROM OLD.decided_by) THEN
    RAISE EXCEPTION 'approval_request: decision is write-once' USING ERRCODE = 'P0001';
  END IF;
  IF OLD.decided_at IS NULL AND (NEW.decided_at IS NOT NULL OR NEW.decided_by IS NOT NULL) THEN
    IF OLD.status <> 'pending' OR NEW.status NOT IN ('approved', 'rejected')
       OR NEW.decided_at IS NULL OR NEW.decided_by IS NULL THEN
      RAISE EXCEPTION 'approval_request: a decision is recorded only with pending -> approved|rejected' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  -- revoked_at / revoked_by are set once, together, and only with approved -> rejected; that transition requires them.
  IF (NEW.revoked_at IS DISTINCT FROM OLD.revoked_at OR NEW.revoked_by IS DISTINCT FROM OLD.revoked_by)
     AND (OLD.revoked_at IS NOT NULL OR OLD.status <> 'approved' OR NEW.status <> 'rejected'
          OR NEW.revoked_at IS NULL OR NEW.revoked_by IS NULL) THEN
    RAISE EXCEPTION 'approval_request: revoked_at/revoked_by are write-once with approved -> rejected' USING ERRCODE = 'P0001';
  END IF;
  IF OLD.status = 'approved' AND NEW.status = 'rejected' AND (NEW.revoked_at IS NULL OR NEW.revoked_by IS NULL) THEN
    RAISE EXCEPTION 'approval_request: a revoke records revoked_at and revoked_by' USING ERRCODE = 'P0001';
  END IF;

  -- consumed_at / expired_at are set once with their own transition.
  IF NEW.consumed_at IS DISTINCT FROM OLD.consumed_at
     AND (OLD.consumed_at IS NOT NULL OR OLD.status <> 'approved' OR NEW.status <> 'consumed') THEN
    RAISE EXCEPTION 'approval_request: consumed_at is write-once with approved -> consumed' USING ERRCODE = 'P0001';
  END IF;
  IF NEW.expired_at IS DISTINCT FROM OLD.expired_at
     AND (OLD.expired_at IS NOT NULL OR NEW.status <> 'expired') THEN
    RAISE EXCEPTION 'approval_request: expired_at is write-once with the expiry transition' USING ERRCODE = 'P0001';
  END IF;

  -- unanswered_flagged_at: set once, only while the request is still pending.
  IF NEW.unanswered_flagged_at IS DISTINCT FROM OLD.unanswered_flagged_at
     AND (OLD.unanswered_flagged_at IS NOT NULL OR OLD.status <> 'pending' OR NEW.status <> 'pending') THEN
    RAISE EXCEPTION 'approval_request: unanswered_flagged_at is write-once and only while pending' USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$fn$;

ALTER TABLE public.approval_request DROP CONSTRAINT approval_request_vend_shown_hash_check;
ALTER TABLE public.approval_request DROP CONSTRAINT approval_request_shown_action_sha256_format;
ALTER TABLE public.approval_request DROP COLUMN shown_action_sha256;
ALTER TABLE public.approval_request DROP COLUMN notify_sent_at;

COMMIT;
