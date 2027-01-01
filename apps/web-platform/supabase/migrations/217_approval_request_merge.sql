-- 217_approval_request_merge.sql
-- #14893 Phase 3: the workspace Owner approves the merge of one exact pull request on a card (tool
-- github_merge_pull_request). Dark: no merge request is created while the `merge-tool` flag is off. ADR-309 (adding a gated
-- tool); CLO ruling knowledge-base/legal/audits/2027-01-01-clo-ruling-c3-merge-approval-on-soleur-card.md.
--
-- What changes:
--   * The tool_name CHECK admits the merge name as a tenth name.
--   * An approved or consumed merge row carries shown_action_sha256 equal to action_sha256, the rule 198 made for a credential
--     vend row. Three places say so together: the table CHECK, the guard trigger and decide_approval (AP409 without the
--     matching hash; deny and revoke need none; a hash on any other row stays a malformed call, 22023).
-- What does not change: a merge row is a tool-call row, so create_approval_request creates it, and the caps and the
-- notification window count it with the other tool calls. Its TTL is the default 24 hours.
--
-- approval_request_vend_shown_hash_check keeps its name although it now covers two names: verify/189 excludes it by name from
-- its count of tool_name CHECKs, and verify/198 reads it by name.
--
-- The guard and decide_approval bodies are 198's verbatim apart from the edits in
-- test/supabase-migrations/217-body-edits.ts. decide_approval keeps its signature, so it is replaced, not dropped.
--
-- Locking: the whole file runs in ONE transaction (run-migrations.sh); the ACCESS EXCLUSIVE lock is held through the VALIDATE
-- scans (approval_request is small). A 5 s lock_timeout hit fails the deploy instead of queueing readers, and the deploy is
-- retried (precedent: 189, 198).
--
-- Rollback: the merge tool's rollback is the merge-tool flag off. 217_approval_request_merge.down.sql restores 198's text and
-- refuses while any merge row exists.
--
-- Transaction wrapping: NO top-level BEGIN/COMMIT (run-migrations.sh wraps body + the _schema_migrations INSERT).

SET LOCAL lock_timeout = '5s';

-- =====================================================================
-- 0. Preconditions: 189 and 198 applied
-- =====================================================================

DO $$ BEGIN
  IF to_regprocedure('public.approval_request_guard()') IS NULL
     OR to_regprocedure('public.decide_approval(uuid, text, text)') IS NULL
     OR (SELECT count(*) FROM pg_constraint
          WHERE conrelid = to_regclass('public.approval_request')
            AND contype = 'c'
            AND conname IN ('approval_request_tool_name_check', 'approval_request_vend_shown_hash_check')) <> 2 THEN
    RAISE EXCEPTION 'Precondition failed: migrations 189 and 198 (approval_request vend name and shown hash) must be applied before 217';
  END IF;
END $$;

-- =====================================================================
-- 1. CHECKs
-- =====================================================================

ALTER TABLE public.approval_request DROP CONSTRAINT approval_request_tool_name_check;
ALTER TABLE public.approval_request
  ADD CONSTRAINT approval_request_tool_name_check
  CHECK (tool_name IN (
    'mcp__soleur_platform__email_send',
    'mcp__soleur_platform__email_reply',
    'mcp__soleur_platform__email_suppress',
    'mcp__soleur_platform__github_push_branch',
    'mcp__soleur_platform__create_pull_request',
    'mcp__soleur_platform__github_trigger_workflow',
    'mcp__soleur_platform__kb_share_create',
    'mcp__soleur_platform__workspace_set_autonomous',
    'mcp__soleur_platform__github_merge_pull_request',
    'mcp__soleur_platform__credential_vend'
  ))
  NOT VALID;
ALTER TABLE public.approval_request VALIDATE CONSTRAINT approval_request_tool_name_check;

-- The IS NOT NULL conjunct is load-bearing: a CHECK that evaluates to NULL passes (198).
ALTER TABLE public.approval_request DROP CONSTRAINT approval_request_vend_shown_hash_check;
ALTER TABLE public.approval_request
  ADD CONSTRAINT approval_request_vend_shown_hash_check
  CHECK (tool_name NOT IN ('mcp__soleur_platform__credential_vend', 'mcp__soleur_platform__github_merge_pull_request')
         OR status NOT IN ('approved', 'consumed')
         OR (shown_action_sha256 IS NOT NULL AND shown_action_sha256 = action_sha256))
  NOT VALID;
ALTER TABLE public.approval_request VALIDATE CONSTRAINT approval_request_vend_shown_hash_check;

-- =====================================================================
-- 2. Guard trigger function: shown_action_sha256 may also be set with the approve of a merge row
-- =====================================================================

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
       OR NEW.revoked_at IS NOT NULL OR NEW.revoked_by IS NOT NULL OR NEW.shown_action_sha256 IS NOT NULL THEN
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
     OR NEW.canonical_action IS DISTINCT FROM OLD.canonical_action
     OR NEW.notify_sent_at IS DISTINCT FROM OLD.notify_sent_at THEN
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

  -- shown_action_sha256 (mig 198, 217): set once, from NULL, only with pending -> approved on a credential vend or merge
  -- row, and never changed afterwards. It is NOT in the write-once identity list above: that would refuse every such approve.
  IF NEW.shown_action_sha256 IS DISTINCT FROM OLD.shown_action_sha256
     AND (OLD.shown_action_sha256 IS NOT NULL OR OLD.status <> 'pending' OR NEW.status <> 'approved'
          OR NEW.tool_name NOT IN ('mcp__soleur_platform__credential_vend', 'mcp__soleur_platform__github_merge_pull_request')) THEN
    RAISE EXCEPTION 'approval_request: shown_action_sha256 is set once, with pending -> approved on a credential vend or merge row' USING ERRCODE = 'P0001';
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

-- =====================================================================
-- 3. decide_approval: a merge row is approved only with the hash of the action the Owner was shown
-- =====================================================================

CREATE OR REPLACE FUNCTION public.decide_approval(
  p_id uuid,
  p_decision text,
  p_shown_action_sha256 text DEFAULT NULL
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
  IF p_shown_action_sha256 IS NOT NULL AND p_shown_action_sha256 !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'approval: invalid shown action hash' USING ERRCODE = '22023';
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

  -- A shown hash is sent only for a credential vend or merge row; on any other row it is a malformed call, whatever the
  -- decision.
  IF p_shown_action_sha256 IS NOT NULL AND v_row.tool_name NOT IN ('mcp__soleur_platform__credential_vend', 'mcp__soleur_platform__github_merge_pull_request') THEN
    RAISE EXCEPTION 'approval: a shown action hash applies to credential vend and merge requests only' USING ERRCODE = '22023';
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

  -- A credential vend or merge row is approved only with the hash of the action the Owner was shown (Guard 1; the table CHECK
  -- approval_request_vend_shown_hash_check is the backstop). Deny needs nothing. Nothing is recorded on a refusal.
  IF p_decision = 'approve' AND v_row.tool_name = ANY (ARRAY['mcp__soleur_platform__credential_vend', 'mcp__soleur_platform__github_merge_pull_request'])
     AND (p_shown_action_sha256 IS NULL OR p_shown_action_sha256 <> v_row.action_sha256) THEN
    RAISE EXCEPTION 'approval: approve the request that was shown' USING ERRCODE = 'AP409';
  END IF;

  UPDATE public.approval_request
     SET status = CASE WHEN p_decision = 'approve' THEN 'approved' ELSE 'rejected' END,
         decided_by = auth.uid(),
         decided_at = now(),
         shown_action_sha256 = CASE WHEN p_decision = 'approve' THEN p_shown_action_sha256 END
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

REVOKE ALL ON FUNCTION public.decide_approval(uuid, text, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.decide_approval(uuid, text, text)
  TO authenticated;
