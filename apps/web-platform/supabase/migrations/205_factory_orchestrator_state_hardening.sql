-- 205_factory_orchestrator_state_hardening.sql
-- Hardening follow-up to immutable dev-ledgered migration 204_factory_orchestrator_state.sql
-- (Ref #14038, Ref #14053, PA-42).
--
-- Preserves exact migration-204 column names, parameter names, and JSON return shapes while
-- closing every review P1/P2/P3 SQL defect without touching dev-applied 204_factory_orchestrator_state.sql:
--   1. Adds 3 missing performance indexes (FK cascade on factory_action_intents.approval_id,
--      partial index for active-run listing, partial index for retention purge).
--   2. Adds STABLE service_role-only RPC factory_can_erase_tenant(text) so the Worker
--      verifies memberless status BEFORE writing R2 tombstones, cancelling Workflows, or
--      purging R2 artifacts.
--   3. Hardens existing migration-204 RPCs (preserving exact signatures for verify/204 parity):
--      - factory_transition_run: enforces terminal-state immutability; removes dead trailing check.
--      - factory_create_approval: lowercases tenant/principal, verifies project_id match,
--        refuses terminal runs, and verifies is_workspace_member for UUID tenants.
--      - factory_decide_approval: lowercases p_decided_by; server-clock floor GREATEST(now(), v_ts).
--      - factory_consume_approval_and_create_intent: IS DISTINCT FROM on all binding fields,
--        explicit (approval_type, action_type) pairing blocking 'spec' reuse on side-effect
--        intents, server-clock floor GREATEST(now(), v_ts), always marks consumed.
--      - factory_transition_action_intent: refuses backward dispatched -> pending and stale
--        fencing_seq/guard_epoch overwrite; idempotent replay on dispatched -> dispatched.
--      - factory_erase_tenant_state: lowercases p_user_id/p_tenant_id, single-UPDATE scrub +
--        expiry covering approved_by as well as requested_by.
--      - factory_export_user_state: lowercases p_user_id, enforces solo-workspace membership
--        before returning workspace-wide rows, per-call ephemeral salted SHA-256 pseudonymisation
--        for co-member principals AND non-self tenant_id (Art. 15(4)), 5000-row per-array cap.
--      - purge_expired_factory_orchestrator_state: purges expired pending/approved/spec
--        approvals and orphaned intents under expired terminal runs with 5000-row batch cap.

SET LOCAL lock_timeout = '5s';

-- Preconditions: migration 204 tables and helpers must exist.
DO $$
BEGIN
  IF to_regclass('public.factory_runs') IS NULL
     OR to_regclass('public.factory_approvals') IS NULL
     OR to_regclass('public.factory_action_intents') IS NULL THEN
    RAISE EXCEPTION '205 precondition failed: migration 204 factory orchestrator tables are missing';
  END IF;
  IF to_regprocedure('public.is_workspace_owner(uuid, uuid)') IS NULL
     OR to_regprocedure('public.is_workspace_member(uuid, uuid)') IS NULL THEN
    RAISE EXCEPTION '205 precondition failed: workspace membership helpers are missing';
  END IF;
END $$;

-- =============================================================================
-- 1. Performance indexes (FK cascade, active-run listing, retention sweep)
-- =============================================================================

CREATE INDEX IF NOT EXISTS factory_action_intents_approval_id_idx
  ON public.factory_action_intents (approval_id);

CREATE INDEX IF NOT EXISTS factory_runs_tenant_active_created_idx
  ON public.factory_runs (tenant_id, created_at ASC, run_id ASC)
  WHERE status NOT IN ('succeeded', 'failed', 'timed_out', 'cancelled');

CREATE INDEX IF NOT EXISTS factory_approvals_terminal_updated_at_idx
  ON public.factory_approvals (updated_at)
  WHERE status IN ('consumed', 'rejected', 'expired');

CREATE INDEX IF NOT EXISTS factory_approvals_active_expires_at_idx
  ON public.factory_approvals (expires_at)
  WHERE status IN ('pending', 'approved');

-- =============================================================================
-- 2. New pre-flight RPC: factory_can_erase_tenant(text)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.factory_can_erase_tenant(
  p_tenant_id text
)
  RETURNS boolean
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_uuid_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_staging_re constant text := '^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$';
  v_tenant text;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_tenant_id IS NULL THEN
    RETURN false;
  END IF;

  v_tenant := lower(btrim(p_tenant_id));
  IF v_tenant = '' THEN
    RETURN false;
  END IF;

  IF v_tenant ~ v_staging_re THEN
    RETURN true;
  END IF;

  IF v_tenant ~ v_uuid_re THEN
    RETURN NOT EXISTS (
      SELECT 1
        FROM public.workspace_members wm
       WHERE wm.workspace_id = v_tenant::uuid
    );
  END IF;

  RETURN false;
END;
$$;

REVOKE ALL ON FUNCTION public.factory_can_erase_tenant(text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_can_erase_tenant(text)
  TO service_role;

-- =============================================================================
-- 3. Hardened factory_transition_run (terminal-state immutability)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.factory_transition_run(
  p_run_id text,
  p_expected_version integer,
  p_patch jsonb
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_cur public.factory_runs%ROWTYPE;
  v_next_status text;
  v_next_stage text;
  v_next_stage_attempt integer;
  v_next_execution_epoch integer;
  v_next_ship_substate text;
  v_next_retry_count integer;
  v_next_termination_reason text;
  v_now timestamptz := now();
  v_next_terminal_at timestamptz;
  v_updated public.factory_runs%ROWTYPE;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_run_id IS NULL OR p_expected_version IS NULL OR p_patch IS NULL OR jsonb_typeof(p_patch) <> 'object' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_payload');
  END IF;

  SELECT *
    INTO v_cur
    FROM public.factory_runs r
   WHERE r.run_id = p_run_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'run_not_found');
  END IF;

  IF v_cur.version <> p_expected_version THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'version_conflict');
  END IF;

  IF v_cur.status IN ('succeeded', 'failed', 'timed_out', 'cancelled') THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'run_already_terminal');
  END IF;

  v_next_status := coalesce(p_patch->>'status', v_cur.status);
  v_next_stage := coalesce(p_patch->>'stage', v_cur.stage);
  v_next_stage_attempt := coalesce((p_patch->>'stageAttempt')::integer, v_cur.stage_attempt);
  v_next_execution_epoch := coalesce((p_patch->>'executionEpoch')::integer, v_cur.execution_epoch);
  v_next_ship_substate := coalesce(p_patch->>'shipSubstate', v_cur.ship_substate);
  v_next_retry_count := coalesce((p_patch->>'retryCount')::integer, v_cur.retry_count);

  IF p_patch ? 'terminationReason' THEN
    v_next_termination_reason := NULLIF(p_patch->>'terminationReason', '');
  ELSE
    v_next_termination_reason := v_cur.termination_reason;
  END IF;

  IF v_next_execution_epoch < v_cur.execution_epoch THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'stale_execution_epoch');
  END IF;

  IF v_next_status IN ('succeeded', 'failed', 'timed_out', 'cancelled') THEN
    v_next_terminal_at := coalesce(v_cur.terminal_at, v_now);
  ELSE
    v_next_terminal_at := NULL;
  END IF;

  UPDATE public.factory_runs r
     SET status = v_next_status,
         stage = v_next_stage,
         stage_attempt = v_next_stage_attempt,
         execution_epoch = v_next_execution_epoch,
         ship_substate = v_next_ship_substate,
         retry_count = v_next_retry_count,
         version = r.version + 1,
         termination_reason = v_next_termination_reason,
         updated_at = v_now,
         terminal_at = v_next_terminal_at
   WHERE r.run_id = p_run_id
   RETURNING * INTO v_updated;

  RETURN jsonb_build_object(
    'ok', true,
    'state', jsonb_build_object(
      'runId', v_updated.run_id,
      'tenantId', v_updated.tenant_id,
      'projectId', v_updated.project_id,
      'repoId', v_updated.repo_id,
      'status', v_updated.status,
      'stage', v_updated.stage,
      'stageAttempt', v_updated.stage_attempt,
      'executionEpoch', v_updated.execution_epoch,
      'shipSubstate', v_updated.ship_substate,
      'retryCount', v_updated.retry_count,
      'version', v_updated.version,
      'terminationReason', v_updated.termination_reason,
      'updatedAtIso', to_char(v_updated.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.factory_transition_run(text, integer, jsonb)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_transition_run(text, integer, jsonb)
  TO service_role;

-- =============================================================================
-- 4. Hardened factory_create_approval (project match, non-terminal, membership, lowercase)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.factory_create_approval(p_approval jsonb)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_uuid_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_staging_re constant text := '^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$';
  v_approval_id text;
  v_tenant_id text;
  v_project_id text;
  v_run_id text;
  v_approval_type text;
  v_artifact_digest text;
  v_head_sha text;
  v_policy_version text;
  v_requested_by text;
  v_expires_at timestamptz;
  v_now timestamptz := now();
  v_run_tenant text;
  v_run_project text;
  v_run_status text;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_approval IS NULL OR jsonb_typeof(p_approval) <> 'object' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_payload');
  END IF;

  v_approval_id := p_approval->>'approvalId';
  v_tenant_id := NULLIF(lower(btrim(coalesce(p_approval->>'tenantId', ''))), '');
  v_project_id := NULLIF(btrim(coalesce(p_approval->>'projectId', '')), '');
  v_run_id := NULLIF(btrim(coalesce(p_approval->>'runId', '')), '');
  v_approval_type := p_approval->>'approvalType';
  v_artifact_digest := p_approval->>'artifactDigest';
  v_head_sha := NULLIF(p_approval->>'headSha', '');
  v_policy_version := p_approval->>'policyVersion';
  v_requested_by := NULLIF(lower(btrim(coalesce(p_approval->>'requestedBy', ''))), '');
  v_expires_at := (p_approval->>'expiresAtIso')::timestamptz;

  IF v_tenant_id IS NULL OR v_project_id IS NULL OR v_run_id IS NULL OR v_requested_by IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_payload');
  END IF;

  SELECT r.tenant_id, r.project_id, r.status
    INTO v_run_tenant, v_run_project, v_run_status
    FROM public.factory_runs r
   WHERE r.run_id = v_run_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'run_not_found');
  END IF;

  IF v_run_tenant IS DISTINCT FROM v_tenant_id THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'tenant_mismatch');
  END IF;

  IF v_run_project IS DISTINCT FROM v_project_id THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'project_mismatch');
  END IF;

  IF v_run_status IN ('succeeded', 'failed', 'timed_out', 'cancelled') THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'run_already_terminal');
  END IF;

  IF v_tenant_id ~ v_uuid_re THEN
    IF v_requested_by !~ v_uuid_re THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'not_workspace_member');
    END IF;
    IF NOT public.is_workspace_member(v_tenant_id::uuid, v_requested_by::uuid) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'not_workspace_member');
    END IF;
  ELSIF v_tenant_id !~ v_staging_re THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_tenant_scope');
  END IF;

  IF v_expires_at IS NULL OR v_expires_at <= v_now THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_expiry');
  END IF;

  INSERT INTO public.factory_approvals (
    approval_id, tenant_id, project_id, run_id,
    approval_type, status, artifact_digest, head_sha,
    policy_version, requested_by, approved_by, approved_at,
    consumed_at, expires_at, revoked_at, created_at, updated_at
  ) VALUES (
    v_approval_id, v_tenant_id, v_project_id, v_run_id,
    v_approval_type, 'pending', v_artifact_digest, v_head_sha,
    v_policy_version, v_requested_by, NULL, NULL,
    NULL, v_expires_at, NULL, v_now, v_now
  );

  RETURN jsonb_build_object(
    'ok', true,
    'approval', jsonb_build_object(
      'approvalId', v_approval_id,
      'tenantId', v_tenant_id,
      'projectId', v_project_id,
      'runId', v_run_id,
      'approvalType', v_approval_type,
      'status', 'pending',
      'artifactDigest', v_artifact_digest,
      'headSha', v_head_sha,
      'policyVersion', v_policy_version,
      'requestedBy', v_requested_by,
      'approvedBy', NULL,
      'approvedAtIso', NULL,
      'consumedAtIso', NULL,
      'expiresAtIso', to_char(v_expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
      'revokedAtIso', NULL
    )
  );
EXCEPTION
  WHEN unique_violation THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_already_exists');
END;
$$;

REVOKE ALL ON FUNCTION public.factory_create_approval(jsonb)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_create_approval(jsonb)
  TO service_role;

-- =============================================================================
-- 5. Hardened factory_decide_approval (lowercase p_decided_by + server clock floor)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.factory_decide_approval(
  p_approval_id text,
  p_decision text,
  p_decided_by text,
  p_now timestamptz DEFAULT now()
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.factory_approvals%ROWTYPE;
  v_decided_by text;
  v_ts timestamptz;
  v_uuid_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_staging_re constant text := '^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$';
  v_updated public.factory_approvals%ROWTYPE;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_approval_id IS NULL OR p_decision NOT IN ('approved', 'rejected') OR p_decided_by IS NULL OR btrim(p_decided_by) = '' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_payload');
  END IF;

  v_decided_by := lower(btrim(p_decided_by));
  v_ts := GREATEST(now(), coalesce(p_now, now()));

  SELECT *
    INTO v_row
    FROM public.factory_approvals a
   WHERE a.approval_id = p_approval_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_not_found');
  END IF;

  IF v_row.tenant_id ~ v_uuid_re THEN
    IF v_decided_by !~ v_uuid_re THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'not_workspace_owner');
    END IF;
    IF NOT public.is_workspace_owner(v_row.tenant_id::uuid, v_decided_by::uuid) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'not_workspace_owner');
    END IF;
  ELSIF v_row.tenant_id ~ v_staging_re THEN
    NULL;
  ELSE
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_tenant_scope');
  END IF;

  IF v_row.status = 'consumed' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'already_consumed_reconcile');
  END IF;

  IF v_row.status = 'expired' OR v_row.expires_at <= v_ts THEN
    IF v_row.status IN ('pending', 'approved') THEN
      UPDATE public.factory_approvals
         SET status = 'expired',
             updated_at = v_ts
       WHERE approval_id = p_approval_id;
    END IF;
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_expired');
  END IF;

  IF p_decision = 'approved' THEN
    IF v_row.status <> 'pending' THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'invalid_status_transition');
    END IF;

    UPDATE public.factory_approvals
       SET status = 'approved',
           approved_by = v_decided_by,
           approved_at = v_ts,
           updated_at = v_ts
     WHERE approval_id = p_approval_id
     RETURNING * INTO v_updated;
  ELSE
    IF v_row.status NOT IN ('pending', 'approved') THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'invalid_status_transition');
    END IF;

    UPDATE public.factory_approvals
       SET status = 'rejected',
           revoked_at = CASE WHEN v_row.status = 'approved' THEN v_ts ELSE revoked_at END,
           updated_at = v_ts
     WHERE approval_id = p_approval_id
     RETURNING * INTO v_updated;
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'approval', jsonb_build_object(
      'approvalId', v_updated.approval_id,
      'tenantId', v_updated.tenant_id,
      'projectId', v_updated.project_id,
      'runId', v_updated.run_id,
      'approvalType', v_updated.approval_type,
      'status', v_updated.status,
      'artifactDigest', v_updated.artifact_digest,
      'headSha', v_updated.head_sha,
      'policyVersion', v_updated.policy_version,
      'requestedBy', v_updated.requested_by,
      'approvedBy', v_updated.approved_by,
      'approvedAtIso', CASE WHEN v_updated.approved_at IS NULL THEN NULL ELSE to_char(v_updated.approved_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') END,
      'consumedAtIso', CASE WHEN v_updated.consumed_at IS NULL THEN NULL ELSE to_char(v_updated.consumed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') END,
      'expiresAtIso', to_char(v_updated.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
      'revokedAtIso', CASE WHEN v_updated.revoked_at IS NULL THEN NULL ELSE to_char(v_updated.revoked_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') END
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.factory_decide_approval(text, text, text, timestamptz)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_decide_approval(text, text, text, timestamptz)
  TO service_role;

-- =============================================================================
-- 6. Hardened factory_consume_approval_and_create_intent
--    (IS DISTINCT FROM, explicit approval_type <-> action_type pairing, server clock floor)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.factory_consume_approval_and_create_intent(p_input jsonb)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_approval_id text;
  v_operation_id text;
  v_tenant_id text;
  v_project_id text;
  v_run_id text;
  v_approval_type text;
  v_action_type text;
  v_artifact_digest text;
  v_head_sha text;
  v_policy_version text;
  v_fencing_seq bigint;
  v_guard_epoch bigint;
  v_ts timestamptz;
  v_row public.factory_approvals%ROWTYPE;
  v_uuid_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_staging_re constant text := '^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$';
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_input IS NULL OR jsonb_typeof(p_input) <> 'object' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_payload');
  END IF;

  v_approval_id := p_input->>'approvalId';
  v_operation_id := p_input->>'operationId';
  v_tenant_id := NULLIF(lower(btrim(coalesce(p_input->>'tenantId', ''))), '');
  v_project_id := p_input->>'projectId';
  v_run_id := p_input->>'runId';
  v_approval_type := p_input->>'approvalType';
  v_action_type := p_input->>'actionType';
  v_artifact_digest := p_input->>'artifactDigest';
  v_head_sha := NULLIF(p_input->>'headSha', '');
  v_policy_version := p_input->>'policyVersion';
  v_fencing_seq := CASE WHEN p_input ? 'fencingSeq' AND p_input->>'fencingSeq' IS NOT NULL THEN (p_input->>'fencingSeq')::bigint ELSE NULL END;
  v_guard_epoch := CASE WHEN p_input ? 'guardEpoch' AND p_input->>'guardEpoch' IS NOT NULL THEN (p_input->>'guardEpoch')::bigint ELSE NULL END;
  v_ts := GREATEST(now(), coalesce((p_input->>'nowIso')::timestamptz, now()));

  IF v_approval_id IS NULL OR v_operation_id IS NULL OR v_action_type IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_payload');
  END IF;

  SELECT *
    INTO v_row
    FROM public.factory_approvals a
   WHERE a.approval_id = v_approval_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_not_found');
  END IF;

  IF v_row.tenant_id IS DISTINCT FROM v_tenant_id
     OR v_row.project_id IS DISTINCT FROM v_project_id
     OR v_row.run_id IS DISTINCT FROM v_run_id
     OR v_row.approval_type IS DISTINCT FROM v_approval_type
     OR v_row.artifact_digest IS DISTINCT FROM v_artifact_digest
     OR v_row.head_sha IS DISTINCT FROM v_head_sha
     OR v_row.policy_version IS DISTINCT FROM v_policy_version THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_binding_mismatch');
  END IF;

  -- Enforce strict gate-to-action pairing so 'spec' (and mismatched gates) can never
  -- authorize irreversible side-effect intents (merge_pr, deploy_release, raise_spend_cap).
  IF NOT (
    (v_row.approval_type = 'implementation' AND v_action_type = 'merge_pr')
    OR (v_row.approval_type = 'deployment' AND v_action_type = 'deploy_release')
    OR (v_row.approval_type = 'spend_cap' AND v_action_type = 'raise_spend_cap')
  ) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_action_type_mismatch');
  END IF;

  IF v_row.revoked_at IS NOT NULL OR v_row.status = 'rejected' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_revoked');
  END IF;

  IF v_row.status = 'consumed' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_already_consumed');
  END IF;

  IF v_row.status <> 'approved' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_not_approved');
  END IF;

  IF v_row.expires_at <= v_ts THEN
    UPDATE public.factory_approvals
       SET status = 'expired',
           updated_at = v_ts
     WHERE approval_id = v_approval_id;
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_expired');
  END IF;

  IF v_row.requested_by IS NULL OR v_row.approved_by IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_principal_missing');
  END IF;

  IF v_row.tenant_id ~ v_uuid_re THEN
    IF lower(v_row.approved_by) !~ v_uuid_re OR lower(v_row.requested_by) !~ v_uuid_re THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'approval_principal_unauthorized');
    END IF;
    IF NOT public.is_workspace_owner(v_row.tenant_id::uuid, lower(v_row.approved_by)::uuid)
       OR NOT public.is_workspace_member(v_row.tenant_id::uuid, lower(v_row.requested_by)::uuid) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'approval_principal_unauthorized');
    END IF;
  ELSIF v_row.tenant_id ~ v_staging_re THEN
    NULL;
  ELSE
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_tenant_scope');
  END IF;

  -- Every side-effect-authorizing approval is single-use and marked consumed atomically.
  UPDATE public.factory_approvals
     SET status = 'consumed',
         consumed_at = v_ts,
         updated_at = v_ts
   WHERE approval_id = v_approval_id;

  INSERT INTO public.factory_action_intents (
    operation_id, approval_id, tenant_id, project_id, run_id,
    action_type, artifact_digest, head_sha, policy_version,
    status, fencing_seq, guard_epoch, created_at, updated_at, terminal_at
  ) VALUES (
    v_operation_id, v_approval_id, v_tenant_id, v_project_id, v_run_id,
    v_action_type, v_artifact_digest, v_head_sha, v_policy_version,
    'pending', v_fencing_seq, v_guard_epoch, v_ts, v_ts, NULL
  );

  RETURN jsonb_build_object(
    'ok', true,
    'intent', jsonb_build_object(
      'operationId', v_operation_id,
      'approvalId', v_approval_id,
      'tenantId', v_tenant_id,
      'projectId', v_project_id,
      'runId', v_run_id,
      'actionType', v_action_type,
      'artifactDigest', v_artifact_digest,
      'headSha', v_head_sha,
      'policyVersion', v_policy_version,
      'status', 'pending',
      'fencingSeq', v_fencing_seq,
      'guardEpoch', v_guard_epoch,
      'createdAtIso', to_char(v_ts AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    )
  );
EXCEPTION
  WHEN unique_violation THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'operation_already_exists');
END;
$$;

REVOKE ALL ON FUNCTION public.factory_consume_approval_and_create_intent(jsonb)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_consume_approval_and_create_intent(jsonb)
  TO service_role;

-- =============================================================================
-- 7. Hardened factory_transition_action_intent (forward-only + monotonic fencing)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.factory_transition_action_intent(
  p_operation_id text,
  p_next_status text,
  p_fencing_seq bigint DEFAULT NULL,
  p_guard_epoch bigint DEFAULT NULL
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_cur public.factory_action_intents%ROWTYPE;
  v_now timestamptz := now();
  v_terminal_at timestamptz;
  v_updated public.factory_action_intents%ROWTYPE;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_operation_id IS NULL OR p_next_status NOT IN ('pending', 'dispatched', 'reconciled', 'cancelled') THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_payload');
  END IF;

  SELECT *
    INTO v_cur
    FROM public.factory_action_intents i
   WHERE i.operation_id = p_operation_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'intent_not_found');
  END IF;

  -- Idempotent replay on reconciled terminal intent.
  IF v_cur.status = 'reconciled' AND p_next_status = 'reconciled' THEN
    RETURN jsonb_build_object(
      'ok', true,
      'idempotentReplay', true,
      'intent', jsonb_build_object(
        'operationId', v_cur.operation_id,
        'approvalId', v_cur.approval_id,
        'tenantId', v_cur.tenant_id,
        'projectId', v_cur.project_id,
        'runId', v_cur.run_id,
        'actionType', v_cur.action_type,
        'status', v_cur.status,
        'fencingSeq', v_cur.fencing_seq,
        'guardEpoch', v_cur.guard_epoch
      )
    );
  END IF;

  IF v_cur.status IN ('reconciled', 'cancelled') THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'intent_already_terminal');
  END IF;

  -- Refuse backward transition (dispatched -> pending) and no-op pending -> pending.
  IF p_next_status = 'pending' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_status_transition');
  END IF;

  -- Monotonic fencing/epoch guard: never allow stale regression.
  IF (p_fencing_seq IS NOT NULL AND v_cur.fencing_seq IS NOT NULL AND p_fencing_seq < v_cur.fencing_seq)
     OR (p_guard_epoch IS NOT NULL AND v_cur.guard_epoch IS NOT NULL AND p_guard_epoch < v_cur.guard_epoch) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'stale_fencing_token');
  END IF;

  -- Idempotent replay on dispatched -> dispatched without overwriting established fencing tokens.
  IF v_cur.status = 'dispatched' AND p_next_status = 'dispatched' THEN
    RETURN jsonb_build_object(
      'ok', true,
      'idempotentReplay', true,
      'intent', jsonb_build_object(
        'operationId', v_cur.operation_id,
        'approvalId', v_cur.approval_id,
        'tenantId', v_cur.tenant_id,
        'projectId', v_cur.project_id,
        'runId', v_cur.run_id,
        'actionType', v_cur.action_type,
        'status', v_cur.status,
        'fencingSeq', v_cur.fencing_seq,
        'guardEpoch', v_cur.guard_epoch
      )
    );
  END IF;

  IF p_next_status IN ('reconciled', 'cancelled') THEN
    v_terminal_at := v_now;
  ELSE
    v_terminal_at := NULL;
  END IF;

  UPDATE public.factory_action_intents i
     SET status = p_next_status,
         fencing_seq = coalesce(p_fencing_seq, i.fencing_seq),
         guard_epoch = coalesce(p_guard_epoch, i.guard_epoch),
         updated_at = v_now,
         terminal_at = v_terminal_at
   WHERE i.operation_id = p_operation_id
   RETURNING * INTO v_updated;

  RETURN jsonb_build_object(
    'ok', true,
    'idempotentReplay', false,
    'intent', jsonb_build_object(
      'operationId', v_updated.operation_id,
      'approvalId', v_updated.approval_id,
      'tenantId', v_updated.tenant_id,
      'projectId', v_updated.project_id,
      'runId', v_updated.run_id,
      'actionType', v_updated.action_type,
      'status', v_updated.status,
      'fencingSeq', v_updated.fencing_seq,
      'guardEpoch', v_updated.guard_epoch
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.factory_transition_action_intent(text, text, bigint, bigint)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_transition_action_intent(text, text, bigint, bigint)
  TO service_role;

-- =============================================================================
-- 8. Hardened factory_erase_tenant_state (lowercase normalization + single-UPDATE scrub/expiry)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.factory_erase_tenant_state(
  p_user_id text DEFAULT NULL,
  p_tenant_id text DEFAULT NULL,
  p_erase_tenant boolean DEFAULT false
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id text := CASE WHEN p_user_id IS NULL THEN NULL ELSE NULLIF(lower(btrim(p_user_id)), '') END;
  v_tenant_id text := CASE WHEN p_tenant_id IS NULL THEN NULL ELSE NULLIF(lower(btrim(p_tenant_id)), '') END;
  v_scrubbed_approvals integer := 0;
  v_expired_approvals integer := 0;
  v_deleted_intents integer := 0;
  v_deleted_approvals integer := 0;
  v_deleted_runs integer := 0;
  v_tenant_erased boolean := false;
  v_now timestamptz := now();
  v_uuid_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_staging_re constant text := '^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$';
  v_can_erase_tenant boolean := false;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  -- Unconditional Art. 17 user-principal scrub across all workspaces in a single UPDATE,
  -- expiring both requested_by (pending/approved) and approved_by (approved) rows so no
  -- unconsumable zombie 'approved' row with NULL approved_by survives.
  IF v_user_id IS NOT NULL THEN
    WITH to_update AS (
      SELECT a.approval_id,
             (
               (a.requested_by = v_user_id AND a.status IN ('pending', 'approved'))
               OR (a.approved_by = v_user_id AND a.status = 'approved')
             ) AS should_expire
        FROM public.factory_approvals a
       WHERE a.requested_by = v_user_id
          OR a.approved_by = v_user_id
       FOR UPDATE
    ),
    updated AS (
      UPDATE public.factory_approvals a
         SET status = CASE WHEN t.should_expire THEN 'expired' ELSE a.status END,
             requested_by = CASE WHEN a.requested_by = v_user_id THEN NULL ELSE a.requested_by END,
             approved_by = CASE WHEN a.approved_by = v_user_id THEN NULL ELSE a.approved_by END,
             updated_at = v_now
        FROM to_update t
       WHERE a.approval_id = t.approval_id
      RETURNING t.should_expire
    )
    SELECT count(*)::integer,
           count(*) FILTER (WHERE should_expire)::integer
      INTO v_scrubbed_approvals, v_expired_approvals
      FROM updated;
  END IF;

  IF coalesce(p_erase_tenant, false) AND v_tenant_id IS NOT NULL AND v_tenant_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
    IF v_tenant_id ~ v_staging_re THEN
      v_can_erase_tenant := true;
    ELSIF v_tenant_id ~ v_uuid_re THEN
      IF NOT EXISTS (
        SELECT 1
          FROM public.workspace_members wm
         WHERE wm.workspace_id = v_tenant_id::uuid
      ) THEN
        v_can_erase_tenant := true;
      END IF;
    END IF;

    IF v_can_erase_tenant THEN
      DELETE FROM public.factory_action_intents i
       WHERE i.tenant_id = v_tenant_id;
      GET DIAGNOSTICS v_deleted_intents = ROW_COUNT;

      DELETE FROM public.factory_approvals a
       WHERE a.tenant_id = v_tenant_id;
      GET DIAGNOSTICS v_deleted_approvals = ROW_COUNT;

      DELETE FROM public.factory_runs r
       WHERE r.tenant_id = v_tenant_id;
      GET DIAGNOSTICS v_deleted_runs = ROW_COUNT;

      v_tenant_erased := true;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'scrubbedApprovals', v_scrubbed_approvals,
    'expiredApprovals', v_expired_approvals,
    'deletedRuns', v_deleted_runs,
    'deletedApprovals', v_deleted_approvals,
    'deletedIntents', v_deleted_intents,
    'tenantErased', v_tenant_erased
  );
END;
$$;

REVOKE ALL ON FUNCTION public.factory_erase_tenant_state(text, text, boolean)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_erase_tenant_state(text, text, boolean)
  TO service_role;

-- =============================================================================
-- 9. Hardened factory_export_user_state
--    (solo-workspace membership check, per-call salted SHA-256 Art. 15(4) pseudonymisation
--     including non-self tenant_id, 5000-row cap)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.factory_export_user_state(p_user_id text)
  RETURNS jsonb
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_uuid_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_user_id text;
  v_is_solo_workspace boolean := false;
  v_salt text;
  v_max_rows constant integer := 5000;
  v_runs jsonb;
  v_approvals jsonb;
  v_intents jsonb;
  v_runs_truncated boolean := false;
  v_approvals_truncated boolean := false;
  v_intents_truncated boolean := false;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_user_id IS NULL OR btrim(p_user_id) = '' THEN
    RETURN jsonb_build_object(
      'runs', '[]'::jsonb,
      'approvals', '[]'::jsonb,
      'intents', '[]'::jsonb,
      'truncated', jsonb_build_object('runs', false, 'approvals', false, 'intents', false)
    );
  END IF;

  v_user_id := lower(btrim(p_user_id));
  v_salt := gen_random_uuid()::text || gen_random_uuid()::text;

  -- Only export workspace-wide rows for tenant_id = v_user_id when v_user_id is the SOLE
  -- surviving member of that workspace (prevents removed creators from reading surviving
  -- co-members' runs/approvals/intents under mig-053 N2 workspaces.id === creator_user_id).
  IF v_user_id ~ v_uuid_re THEN
    v_is_solo_workspace :=
      EXISTS (
        SELECT 1
          FROM public.workspace_members wm
         WHERE wm.workspace_id = v_user_id::uuid
           AND wm.user_id = v_user_id::uuid
      )
      AND NOT EXISTS (
        SELECT 1
          FROM public.workspace_members wm
         WHERE wm.workspace_id = v_user_id::uuid
           AND wm.user_id <> v_user_id::uuid
      );
  END IF;

  WITH limited_runs AS (
    SELECT r.*
      FROM public.factory_runs r
     WHERE v_is_solo_workspace
       AND r.tenant_id = v_user_id
     ORDER BY r.created_at ASC, r.run_id ASC
     LIMIT v_max_rows + 1
  )
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'runId', r.run_id,
               'tenantId', r.tenant_id,
               'projectId', r.project_id,
               'repoId', r.repo_id,
               'status', r.status,
               'stage', r.stage,
               'stageAttempt', r.stage_attempt,
               'executionEpoch', r.execution_epoch,
               'shipSubstate', r.ship_substate,
               'retryCount', r.retry_count,
               'version', r.version,
               'terminationReason', r.termination_reason,
               'createdAtIso', to_char(r.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
               'updatedAtIso', to_char(r.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
             ) ORDER BY r.created_at ASC, r.run_id ASC
           ) FILTER (WHERE rn <= v_max_rows),
           '[]'::jsonb
         ),
         (count(*) > v_max_rows)
    INTO v_runs, v_runs_truncated
    FROM (
      SELECT lr.*, row_number() OVER (ORDER BY lr.created_at ASC, lr.run_id ASC) AS rn
        FROM limited_runs lr
    ) r;

  WITH limited_approvals AS (
    SELECT a.*
      FROM public.factory_approvals a
     WHERE (v_is_solo_workspace AND a.tenant_id = v_user_id)
        OR a.requested_by = v_user_id
        OR a.approved_by = v_user_id
     ORDER BY a.created_at ASC, a.approval_id ASC
     LIMIT v_max_rows + 1
  )
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'approvalId', a.approval_id,
               'tenantId', CASE
                             WHEN a.tenant_id = v_user_id THEN a.tenant_id
                             ELSE 'workspace:' || substr(encode(sha256(convert_to(v_salt || ':' || a.tenant_id, 'UTF8')), 'hex'), 1, 12)
                           END,
               'projectId', a.project_id,
               'runId', a.run_id,
               'approvalType', a.approval_type,
               'status', a.status,
               'artifactDigest', a.artifact_digest,
               'headSha', a.head_sha,
               'policyVersion', a.policy_version,
               'requestedBy', CASE
                                WHEN a.requested_by IS NULL THEN NULL
                                WHEN lower(a.requested_by) = v_user_id THEN v_user_id
                                ELSE 'co-member:' || substr(encode(sha256(convert_to(v_salt || ':' || lower(a.requested_by), 'UTF8')), 'hex'), 1, 12)
                              END,
               'approvedBy', CASE
                               WHEN a.approved_by IS NULL THEN NULL
                               WHEN lower(a.approved_by) = v_user_id THEN v_user_id
                               ELSE 'co-member:' || substr(encode(sha256(convert_to(v_salt || ':' || lower(a.approved_by), 'UTF8')), 'hex'), 1, 12)
                             END,
               'createdAtIso', to_char(a.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
               'expiresAtIso', to_char(a.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
             ) ORDER BY a.created_at ASC, a.approval_id ASC
           ) FILTER (WHERE rn <= v_max_rows),
           '[]'::jsonb
         ),
         (count(*) > v_max_rows)
    INTO v_approvals, v_approvals_truncated
    FROM (
      SELECT la.*, row_number() OVER (ORDER BY la.created_at ASC, la.approval_id ASC) AS rn
        FROM limited_approvals la
    ) a;

  WITH limited_intents AS (
    SELECT i.*
      FROM public.factory_action_intents i
     WHERE v_is_solo_workspace
       AND i.tenant_id = v_user_id
     ORDER BY i.created_at ASC, i.operation_id ASC
     LIMIT v_max_rows + 1
  )
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'operationId', i.operation_id,
               'approvalId', i.approval_id,
               'tenantId', i.tenant_id,
               'projectId', i.project_id,
               'runId', i.run_id,
               'actionType', i.action_type,
               'artifactDigest', i.artifact_digest,
               'headSha', i.head_sha,
               'policyVersion', i.policy_version,
               'status', i.status,
               'createdAtIso', to_char(i.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
             ) ORDER BY i.created_at ASC, i.operation_id ASC
           ) FILTER (WHERE rn <= v_max_rows),
           '[]'::jsonb
         ),
         (count(*) > v_max_rows)
    INTO v_intents, v_intents_truncated
    FROM (
      SELECT li.*, row_number() OVER (ORDER BY li.created_at ASC, li.operation_id ASC) AS rn
        FROM limited_intents li
    ) i;

  RETURN jsonb_build_object(
    'runs', v_runs,
    'approvals', v_approvals,
    'intents', v_intents,
    'truncated', jsonb_build_object(
      'runs', v_runs_truncated,
      'approvals', v_approvals_truncated,
      'intents', v_intents_truncated
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.factory_export_user_state(text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_export_user_state(text)
  TO service_role;

-- =============================================================================
-- 10. Hardened purge_expired_factory_orchestrator_state
--     (90d ceiling for spec/unpolled expired approvals & orphaned intents + 5000-row batch cap)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.purge_expired_factory_orchestrator_state(
  p_retention_days integer DEFAULT 90
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_days integer := GREATEST(1, LEAST(coalesce(p_retention_days, 90), 90));
  v_cutoff timestamptz := now() - make_interval(days => v_days);
  v_batch_limit constant integer := 5000;
  v_deleted_intents integer := 0;
  v_deleted_approvals integer := 0;
  v_deleted_runs integer := 0;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.factory_action_intents i
   WHERE i.ctid IN (
     SELECT ctid
       FROM (
         (
           SELECT i2.ctid
             FROM public.factory_action_intents i2
            WHERE i2.terminal_at IS NOT NULL
              AND i2.terminal_at < v_cutoff
            LIMIT v_batch_limit
         )
         UNION
         (
           SELECT i2.ctid
             FROM public.factory_runs r
             JOIN public.factory_action_intents i2
               ON i2.run_id = r.run_id
            WHERE r.terminal_at IS NOT NULL
              AND r.terminal_at < v_cutoff
            LIMIT v_batch_limit
         )
       ) expired_intents
      LIMIT v_batch_limit
   );
  GET DIAGNOSTICS v_deleted_intents = ROW_COUNT;

  DELETE FROM public.factory_approvals a
   WHERE a.ctid IN (
     SELECT ctid
       FROM (
         (
           SELECT a2.ctid
             FROM public.factory_approvals a2
            WHERE a2.status IN ('consumed', 'rejected', 'expired')
              AND a2.updated_at < v_cutoff
              AND NOT EXISTS (
                SELECT 1
                  FROM public.factory_action_intents i
                 WHERE i.approval_id = a2.approval_id
              )
            LIMIT v_batch_limit
         )
         UNION
         (
           SELECT a2.ctid
             FROM public.factory_approvals a2
            WHERE a2.status IN ('pending', 'approved')
              AND a2.expires_at < v_cutoff
              AND NOT EXISTS (
                SELECT 1
                  FROM public.factory_action_intents i
                 WHERE i.approval_id = a2.approval_id
              )
            LIMIT v_batch_limit
         )
         UNION
         (
           SELECT a2.ctid
             FROM public.factory_runs r
             JOIN public.factory_approvals a2
               ON a2.run_id = r.run_id
            WHERE r.terminal_at IS NOT NULL
              AND r.terminal_at < v_cutoff
              AND NOT EXISTS (
                SELECT 1
                  FROM public.factory_action_intents i
                 WHERE i.approval_id = a2.approval_id
              )
            LIMIT v_batch_limit
         )
       ) expired_approvals
      LIMIT v_batch_limit
   );
  GET DIAGNOSTICS v_deleted_approvals = ROW_COUNT;

  DELETE FROM public.factory_runs r
   WHERE r.ctid IN (
     SELECT r2.ctid
       FROM public.factory_runs r2
      WHERE r2.terminal_at IS NOT NULL
        AND r2.terminal_at < v_cutoff
        AND NOT EXISTS (
          SELECT 1
            FROM public.factory_approvals a
           WHERE a.run_id = r2.run_id
        )
        AND NOT EXISTS (
          SELECT 1
            FROM public.factory_action_intents i
           WHERE i.run_id = r2.run_id
        )
      LIMIT v_batch_limit
   );
  GET DIAGNOSTICS v_deleted_runs = ROW_COUNT;

  RETURN jsonb_build_object(
    'retentionDays', v_days,
    'deletedIntents', v_deleted_intents,
    'deletedApprovals', v_deleted_approvals,
    'deletedRuns', v_deleted_runs
  );
END;
$$;

REVOKE ALL ON FUNCTION public.purge_expired_factory_orchestrator_state(integer)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.purge_expired_factory_orchestrator_state(integer)
  TO service_role;
GRANT EXECUTE ON FUNCTION public.purge_expired_factory_orchestrator_state(integer)
  TO postgres;
