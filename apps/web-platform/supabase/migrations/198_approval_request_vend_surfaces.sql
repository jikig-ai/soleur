-- 198_approval_request_vend_surfaces.sql
-- #11637 PR-3a (credential broker approval surfaces; dark: nothing creates a vend row until PR-3b's hook calls the vend
-- RPC behind the credential-broker flag). Plan: knowledge-base/project/plans/2026-12-04-feat-credential-broker-pr3-session-topology-plan.md,
-- PR-3a item 1, Guards 1-2. Rulings: knowledge-base/project/specs/feat-credential-broker-pr3-11637/decision-challenges.md.
--
-- What changes:
--   * shown_action_sha256: the hash of the action the Owner was shown when approving a credential vend row. A table CHECK
--     makes an approved or consumed vend row carry it equal to action_sha256 (Guard 1, CTO F6). The `IS NOT NULL`
--     conjunct is load-bearing: a CHECK that evaluates to NULL passes. The guard trigger lets it be set once, from
--     NULL, only with pending -> approved on a vend row.
--   * decide_approval gains p_shown_action_sha256 text DEFAULT NULL (the two-argument function is DROPPED, so exactly one
--     decide_approval exists). A vend approve without the matching hash raises AP409 and records nothing; deny and
--     revoke need no hash; a hash on a non-vend row is a malformed call (22023). A two-argument call still resolves.
--   * create_approval_request refuses the vend name; create_vend_approval_request (service_role only) is the only
--     creator of vend rows and creates nothing else (Guard 2, CTO F11). Its TTL is fixed at 3600 s (CTO F19). A denied
--     or revoked vend action cannot be asked again in the same conversation for 3600 s (AP431, CTO F17, F33).
--   * Pending caps (5 per conversation AP429, 20 per workspace AP430) and notify coalescing are counted per class, vend
--     vs tool-call (CTO F7): a vend burst cannot cap or silence a tool-call request, and the reverse.
--   * notify_sent_at (write-once, set at insert when the request notifies): the 10-minute coalescing window is measured
--     from the last SENT notification of the class, not from the newest pending row, so a steady drip of requests still
--     notifies at least every 10 minutes instead of sliding forever (CTO F25, re-ruling F19).
-- The guard, create_approval_request and decide_approval bodies are 180's verbatim apart from the changes above.
--
-- Numbering: 198 re-probed free on origin/main, every origin/* ref, every worktree and the dev _schema_migrations ledger
-- on 2026-12-07.
--
-- Locking: the whole file runs in ONE transaction (run-migrations.sh); the ACCESS EXCLUSIVE lock taken by ADD COLUMN /
-- ADD CONSTRAINT is held through the VALIDATE scans (approval_request is small). A 5 s lock_timeout hit fails the
-- deploy instead of queueing readers, and the deploy is retried (precedent: 189).
--
-- Rollback: the broker's rollback is the credential-broker flag off. 198_approval_request_vend_surfaces.down.sql
-- restores 180's functions and drops the columns; it refuses while any vend row exists. Its header gives the order
-- (CTO F61): one rollback PR reverts the app and deletes verify/198, then the down.
--
-- Notifications at deploy (CTO F65): rows pending before this migration have no notify_sent_at, so the first request
-- per workspace and class after it may notify even if one went out under 10 minutes earlier: at most one extra
-- notification per workspace, once. No backfill (the write-once guard forbids it, for that cost).
--
-- Transaction wrapping: NO top-level BEGIN/COMMIT (run-migrations.sh wraps body + the _schema_migrations INSERT).

SET LOCAL lock_timeout = '5s';

-- =====================================================================
-- 0. Preconditions: 180 and 189 applied
-- =====================================================================

DO $$ BEGIN
  IF to_regclass('public.approval_request') IS NULL
     OR to_regprocedure('public.approval_request_guard()') IS NULL
     OR to_regprocedure('public.approval_request_inbox_settle(uuid, uuid, text)') IS NULL
     OR to_regprocedure('public.create_approval_request(uuid, uuid, uuid, text, text, jsonb, integer)') IS NULL
     OR to_regprocedure('public.decide_approval(uuid, text)') IS NULL THEN
    RAISE EXCEPTION 'Precondition failed: migration 180 (approval_request and its RPCs) must be applied before 198';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conrelid = 'public.approval_request'::regclass
       AND contype = 'c'
       AND conname = 'approval_request_tool_name_check'
       AND strpos(pg_get_constraintdef(oid), '''mcp__soleur_platform__credential_vend''') > 0
  ) THEN
    RAISE EXCEPTION 'Precondition failed: migration 189 (the vend name on approval_request.tool_name) must be applied before 198';
  END IF;
END $$;

-- =====================================================================
-- 1. Columns and CHECKs
-- =====================================================================

ALTER TABLE public.approval_request
  -- LAWFUL_BASIS: legitimate interest (Art. 6(1)(f)) - proof that the workspace Owner who approved a credential vend
  -- request was shown the exact action approved. A hash of the action, not the action text; kept with the metadata row
  -- and removed with it (personal-workspace erasure delete, workspace cascade).
  ADD COLUMN shown_action_sha256 text NULL,
  -- LAWFUL_BASIS: legitimate interest (Art. 6(1)(f)) - operational metadata: when this request sent the Owner a
  -- notification, so notifications are coalesced without silencing a steady stream. No content, no user id.
  ADD COLUMN notify_sent_at timestamptz NULL;

ALTER TABLE public.approval_request
  ADD CONSTRAINT approval_request_shown_action_sha256_format
  CHECK (shown_action_sha256 IS NULL OR shown_action_sha256 ~ '^[0-9a-f]{64}$')
  NOT VALID;
ALTER TABLE public.approval_request VALIDATE CONSTRAINT approval_request_shown_action_sha256_format;

-- Guard 1: an approved or consumed credential vend row carries the hash the Owner was shown, equal to its action hash.
ALTER TABLE public.approval_request
  ADD CONSTRAINT approval_request_vend_shown_hash_check
  CHECK (tool_name <> 'mcp__soleur_platform__credential_vend'
         OR status NOT IN ('approved', 'consumed')
         OR (shown_action_sha256 IS NOT NULL AND shown_action_sha256 = action_sha256))
  NOT VALID;
ALTER TABLE public.approval_request VALIDATE CONSTRAINT approval_request_vend_shown_hash_check;

-- =====================================================================
-- 2. Guard trigger function: shown_action_sha256 set once on a vend approve; notify_sent_at write-once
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

  -- shown_action_sha256 (mig 198): set once, from NULL, only with pending -> approved on a credential vend row, and never
  -- changed afterwards. It is NOT in the write-once identity list above: that would refuse every vend approve.
  IF NEW.shown_action_sha256 IS DISTINCT FROM OLD.shown_action_sha256
     AND (OLD.shown_action_sha256 IS NOT NULL OR OLD.status <> 'pending' OR NEW.status <> 'approved'
          OR NEW.tool_name <> 'mcp__soleur_platform__credential_vend') THEN
    RAISE EXCEPTION 'approval_request: shown_action_sha256 is set once, with pending -> approved on a credential vend row' USING ERRCODE = 'P0001';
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
-- 3. create_approval_request (service_role): tool-call class only
-- =====================================================================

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

  -- Credential vend rows are created only by create_vend_approval_request (mig 198, Guard 2).
  IF p_tool_name = 'mcp__soleur_platform__credential_vend' THEN
    RAISE EXCEPTION 'approval: credential vend requests are created by create_vend_approval_request' USING ERRCODE = '22023';
  END IF;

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

  -- Pending caps of the tool-call class, only for a request that would be NEW (no live row for this exact action).
  IF NOT EXISTS (
    SELECT 1 FROM public.approval_request
     WHERE conversation_id = p_conversation_id
       AND action_sha256 = p_action_sha256
       AND status IN ('pending', 'approved')
  ) THEN
    IF (SELECT count(*) FROM public.approval_request
         WHERE conversation_id = p_conversation_id AND status = 'pending' AND expires_at > now()
           AND tool_name <> 'mcp__soleur_platform__credential_vend') >= 5 THEN
      RAISE EXCEPTION 'approval: too many pending requests' USING ERRCODE = 'AP429';
    END IF;
    IF (SELECT count(*) FROM public.approval_request
         WHERE workspace_id = p_workspace_id AND status = 'pending' AND expires_at > now()
           AND tool_name <> 'mcp__soleur_platform__credential_vend') >= 20 THEN
      RAISE EXCEPTION 'approval: too many pending requests' USING ERRCODE = 'AP430';
    END IF;
  END IF;

  -- Notify (mig 198): only when no pending request of the same class in this workspace SENT a notification in the last
  -- 10 minutes. Measured from notify_sent_at, so a steady drip of new rows cannot keep the window sliding.
  v_notify := NOT EXISTS (
    SELECT 1 FROM public.approval_request x
     WHERE x.workspace_id = p_workspace_id
       AND x.tool_name <> 'mcp__soleur_platform__credential_vend'
       AND x.status = 'pending'
       AND x.notify_sent_at > now() - interval '10 minutes'
  );

  INSERT INTO public.approval_request
    (workspace_id, requested_by_user_id, conversation_id, tool_name, action_sha256, canonical_action, status, expires_at,
     notify_sent_at)
  VALUES
    (p_workspace_id, p_requested_by, p_conversation_id, p_tool_name, p_action_sha256, p_canonical_action,
     'pending', now() + make_interval(secs => p_ttl_seconds), CASE WHEN v_notify THEN now() END)
  ON CONFLICT (conversation_id, action_sha256) WHERE status IN ('pending', 'approved') DO NOTHING
  RETURNING * INTO v_row;

  IF FOUND THEN
    v_created := true;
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

  RETURN jsonb_build_object('approval', to_jsonb(v_row), 'created', v_created, 'request_count', v_count,
                            'notify', v_notify, 'expires_at', v_row.expires_at);
END;
$$;

REVOKE ALL ON FUNCTION public.create_approval_request(uuid, uuid, uuid, text, text, jsonb, integer)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_approval_request(uuid, uuid, uuid, text, text, jsonb, integer)
  TO service_role;

-- =====================================================================
-- 4. create_vend_approval_request (service_role): the only creator of credential vend rows
-- =====================================================================
-- Same shape and return value as create_approval_request, plus `previous_status`; no tool-name argument (it inserts the
-- vend name, CTO F56) and no TTL argument (3600 s); deny stickiness (AP431, its HINT the lift instant, re-checked after
-- the INSERT: CTO F55, F57).

CREATE FUNCTION public.create_vend_approval_request(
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

-- =====================================================================
-- 5. decide_approval (authenticated; actor = auth.uid()): the shown hash for a vend approve
-- =====================================================================
-- The two-argument function is dropped, so exactly one decide_approval exists (a two-argument call resolves to
-- this one through the DEFAULT). Outcomes are 180's; a refused vend approve raises AP409 and records nothing.

DROP FUNCTION public.decide_approval(uuid, text);

CREATE FUNCTION public.decide_approval(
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

  -- A shown hash is sent only for a credential vend row; on any other row it is a malformed call, whatever the decision.
  IF p_shown_action_sha256 IS NOT NULL AND v_row.tool_name <> 'mcp__soleur_platform__credential_vend' THEN
    RAISE EXCEPTION 'approval: a shown action hash applies to credential vend requests only' USING ERRCODE = '22023';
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

  -- A credential vend row is approved only with the hash of the action the Owner was shown (Guard 1; the table CHECK
  -- approval_request_vend_shown_hash_check is the backstop). Deny needs nothing. Nothing is recorded on a refusal.
  IF p_decision = 'approve' AND v_row.tool_name = 'mcp__soleur_platform__credential_vend'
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
