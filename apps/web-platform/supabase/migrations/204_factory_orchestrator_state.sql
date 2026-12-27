-- 204_factory_orchestrator_state.sql
-- Ref #14038, Ref #14053: ADR-344 Gate 3 offline runtime persistence for Factory Orchestrator
-- run state, ADR-309 typed approvals, and atomic AuthorizedActionIntent records.
--
-- GDPR Art. 30 Processing Activity: PA-42 (NOT LIVE for personal data pending #14053 L1a).
-- LAWFUL_BASIS:
--   * factory_runs: Art. 6(1)(b) GDPR (contract performance for autonomous workflow execution state).
--   * factory_approvals & factory_action_intents: Art. 6(1)(b) GDPR (contract performance) and
--     Art. 6(1)(f) GDPR (legitimate interest in tamper-resistant approval provenance & idempotent action execution;
--     standalone LIA tracked under #14053 EC-4 before Gate 3 activation).
-- RETENTION: 90 days post-terminal (reconciled via purge_expired_factory_orchestrator_state; pg_cron scheduling
--   deferred to Gate 3 live activation PR while tables remain dark/zero-row).
-- Access control (Art. 32): RLS enabled (never FORCE), zero policies, REVOKE ALL from PUBLIC, anon,
--   authenticated, and service_role; all reads and mutations execute exclusively through service_role-only
--   SECURITY DEFINER RPCs pinned with SET search_path = public, pg_temp and auth.uid() IS NOT NULL refusal.
-- Dark at merge: ZERO seed rows are inserted by this migration.
-- Transaction wrapping: NO top-level BEGIN/COMMIT (run-migrations.sh wraps body + _schema_migrations INSERT).

SET LOCAL lock_timeout = '5s';

-- =====================================================================
-- 0. Preconditions: referenced public tables and workspace auth helpers exist
-- =====================================================================

DO $$
BEGIN
  IF to_regclass('public.workspaces') IS NULL
     OR to_regclass('public.workspace_members') IS NULL
     OR to_regprocedure('public.is_workspace_owner(uuid, uuid)') IS NULL
     OR to_regprocedure('public.is_workspace_member(uuid, uuid)') IS NULL THEN
    RAISE EXCEPTION USING
      MESSAGE = 'Migration 204 precondition failed: public.workspaces, public.workspace_members, is_workspace_owner(uuid, uuid), and is_workspace_member(uuid, uuid) must exist before 204',
      DETAIL  = 'Schema-vs-ledger drift class.',
      HINT    = 'Verify prior migrations are applied before applying 204_factory_orchestrator_state.sql.';
  END IF;
END $$;

-- =====================================================================
-- 1. Tables (zero seed rows inserted; zero Art. 9 columns)
-- =====================================================================

CREATE TABLE IF NOT EXISTS public.factory_runs (
  run_id text PRIMARY KEY CHECK (run_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - run identifier for ADR-344 orchestration state [PA-42]
  tenant_id text NOT NULL CHECK (tenant_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - workspace/tenant isolation key [PA-42]
  project_id text NOT NULL CHECK (project_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - project scope identifier [PA-42]
  repo_id text NOT NULL CHECK (repo_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - repository scope identifier [PA-42]
  status text NOT NULL CHECK (status IN ('pending', 'running', 'waiting_approval', 'waiting_stage', 'queued_merge', 'succeeded', 'failed', 'timed_out', 'cancelled')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - workflow execution lifecycle state [PA-42]
  stage text NOT NULL CHECK (stage IN ('brainstorm', 'plan', 'implement', 'ci_gate', 'review', 'approval_wait', 'ship', 'main_repair')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - active orchestration stage [PA-42]
  stage_attempt integer NOT NULL CHECK (stage_attempt >= 1), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - stage attempt counter for retry idempotency [PA-42]
  execution_epoch integer NOT NULL CHECK (execution_epoch >= 1), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - monotonic fencing epoch preventing stale callbacks [PA-42]
  ship_substate text NOT NULL CHECK (ship_substate IN ('none', 'evaluating_admission', 'enqueued', 'merging', 'verifying_deploy', 'completed', 'remediation_required')), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - ship pipeline substate [PA-42]
  retry_count integer NOT NULL DEFAULT 0 CHECK (retry_count >= 0), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - bounded retry counter [PA-42]
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - optimistic concurrency control version [PA-42]
  termination_reason text NULL CHECK (termination_reason IS NULL OR char_length(termination_reason) BETWEEN 1 AND 128), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - bounded machine code explaining terminal status [PA-42]
  created_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - run creation timestamp [PA-42]
  updated_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - last state transition timestamp [PA-42]
  terminal_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(b) GDPR - terminal transition timestamp driving 90d Art. 5(1)(e) retention purge [PA-42]
  CONSTRAINT factory_runs_terminal_at_pairing_chk CHECK (
    (status IN ('succeeded', 'failed', 'timed_out', 'cancelled')) = (terminal_at IS NOT NULL)
  )
);

CREATE INDEX IF NOT EXISTS factory_runs_tenant_status_idx
  ON public.factory_runs (tenant_id, status);

CREATE INDEX IF NOT EXISTS factory_runs_terminal_at_idx
  ON public.factory_runs (terminal_at)
  WHERE terminal_at IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.factory_approvals (
  approval_id text PRIMARY KEY CHECK (approval_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - unique ADR-309 approval identifier [PA-42]
  tenant_id text NOT NULL CHECK (tenant_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - workspace/tenant isolation key [PA-42]
  project_id text NOT NULL CHECK (project_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - project scope identifier [PA-42]
  run_id text NOT NULL REFERENCES public.factory_runs(run_id) ON DELETE CASCADE, -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - parent run foreign key [PA-42]
  approval_type text NOT NULL CHECK (approval_type IN ('spec', 'implementation', 'deployment', 'spend_cap')), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - typed ADR-344 approval gate category [PA-42]
  status text NOT NULL CHECK (status IN ('pending', 'approved', 'consumed', 'rejected', 'expired')), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - approval lifecycle state [PA-42]
  artifact_digest text NOT NULL CHECK (artifact_digest ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - SHA-256 binding to reviewed artifact [PA-42]
  head_sha text NULL CHECK (head_sha IS NULL OR head_sha ~ '^[0-9a-f]{7,64}$'), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - commit SHA binding for implementation/deployment gates [PA-42]
  policy_version text NOT NULL CHECK (char_length(policy_version) BETWEEN 1 AND 64), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - policy version hash evaluated at approval time [PA-42]
  requested_by text NULL CHECK (requested_by IS NULL OR char_length(requested_by) BETWEEN 1 AND 128), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - requesting principal id, nulled on Art. 17 erasure [PA-42]
  approved_by text NULL CHECK (approved_by IS NULL OR char_length(approved_by) BETWEEN 1 AND 128), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - approving workspace owner id, nulled on Art. 17 erasure [PA-42]
  approved_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - approval decision timestamp [PA-42]
  consumed_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - single-use consume timestamp [PA-42]
  expires_at timestamptz NOT NULL, -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - hard approval expiry deadline [PA-42]
  revoked_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - owner revocation timestamp [PA-42]
  created_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - approval request timestamp [PA-42]
  updated_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - last approval mutation timestamp [PA-42]
  CONSTRAINT factory_approvals_expires_after_created_chk CHECK (expires_at > created_at),
  CONSTRAINT factory_approvals_consumed_pairing_chk CHECK ((status = 'consumed') = (consumed_at IS NOT NULL)),
  CONSTRAINT factory_approvals_revoked_status_chk CHECK (revoked_at IS NULL OR status = 'rejected'),
  CONSTRAINT factory_approvals_head_sha_required_chk CHECK (
    approval_type NOT IN ('implementation', 'deployment') OR head_sha IS NOT NULL
  )
);

CREATE INDEX IF NOT EXISTS factory_approvals_run_type_status_idx
  ON public.factory_approvals (run_id, approval_type, status);

CREATE INDEX IF NOT EXISTS factory_approvals_tenant_idx
  ON public.factory_approvals (tenant_id);

CREATE INDEX IF NOT EXISTS factory_approvals_requested_by_idx
  ON public.factory_approvals (requested_by)
  WHERE requested_by IS NOT NULL;

CREATE INDEX IF NOT EXISTS factory_approvals_approved_by_idx
  ON public.factory_approvals (approved_by)
  WHERE approved_by IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.factory_action_intents (
  operation_id text PRIMARY KEY CHECK (operation_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - idempotent AuthorizedActionIntent key [PA-42]
  approval_id text NOT NULL REFERENCES public.factory_approvals(approval_id) ON DELETE CASCADE, -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - consumed approval foreign key [PA-42]
  tenant_id text NOT NULL CHECK (tenant_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - workspace/tenant isolation key [PA-42]
  project_id text NOT NULL CHECK (project_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$'), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - project scope identifier [PA-42]
  run_id text NOT NULL REFERENCES public.factory_runs(run_id) ON DELETE CASCADE, -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - parent run foreign key [PA-42]
  action_type text NOT NULL CHECK (action_type IN ('merge_pr', 'deploy_release', 'raise_spend_cap')), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - authorized external side-effect category [PA-42]
  artifact_digest text NOT NULL CHECK (artifact_digest ~ '^[0-9a-f]{64}$'), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - SHA-256 binding matching approval [PA-42]
  head_sha text NULL CHECK (head_sha IS NULL OR head_sha ~ '^[0-9a-f]{7,64}$'), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - commit SHA binding matching approval [PA-42]
  policy_version text NOT NULL CHECK (char_length(policy_version) BETWEEN 1 AND 64), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - policy version binding matching approval [PA-42]
  status text NOT NULL CHECK (status IN ('pending', 'dispatched', 'reconciled', 'cancelled')), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - intent execution lifecycle state [PA-42]
  fencing_seq bigint NULL CHECK (fencing_seq IS NULL OR fencing_seq >= 0), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - MainGuardDO fencing sequence bound to dispatch [PA-42]
  guard_epoch bigint NULL CHECK (guard_epoch IS NULL OR guard_epoch >= 0), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - MainGuardDO guard epoch bound to dispatch [PA-42]
  created_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - intent creation timestamp [PA-42]
  updated_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - last intent update timestamp [PA-42]
  terminal_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(b) and Art. 6(1)(f) GDPR - terminal timestamp driving 90d Art. 5(1)(e) retention purge [PA-42]
  CONSTRAINT factory_action_intents_terminal_at_pairing_chk CHECK (
    (status IN ('reconciled', 'cancelled')) = (terminal_at IS NOT NULL)
  )
);

CREATE INDEX IF NOT EXISTS factory_action_intents_run_status_idx
  ON public.factory_action_intents (run_id, status);

CREATE INDEX IF NOT EXISTS factory_action_intents_tenant_idx
  ON public.factory_action_intents (tenant_id);

CREATE INDEX IF NOT EXISTS factory_action_intents_terminal_at_idx
  ON public.factory_action_intents (terminal_at)
  WHERE terminal_at IS NOT NULL;

-- =====================================================================
-- 2. Deny-all RLS (never FORCE) & strict zero-Data-API table grants
-- =====================================================================

ALTER TABLE public.factory_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.factory_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.factory_action_intents ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.factory_runs FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.factory_approvals FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.factory_action_intents FROM PUBLIC, anon, authenticated, service_role;

-- soleur:no-data-api: public.factory_runs — service-role RPC-only ADR-344 run state (PA-42, dark); zero api-role table privileges
-- soleur:no-data-api: public.factory_approvals — service-role RPC-only ADR-309 factory approvals (PA-42, dark); zero api-role table privileges
-- soleur:no-data-api: public.factory_action_intents — service-role RPC-only ADR-344 action intents (PA-42, dark); zero api-role table privileges

-- =====================================================================
-- 3. Service-role-only SECURITY DEFINER RPCs
-- =====================================================================

-- 3.1 factory_get_run (STABLE)
CREATE OR REPLACE FUNCTION public.factory_get_run(p_run_id text)
  RETURNS jsonb
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.factory_runs%ROWTYPE;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_run_id IS NULL OR p_run_id !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
    RETURN NULL;
  END IF;

  SELECT *
    INTO v_row
    FROM public.factory_runs r
   WHERE r.run_id = p_run_id;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  RETURN jsonb_build_object(
    'runId', v_row.run_id,
    'tenantId', v_row.tenant_id,
    'projectId', v_row.project_id,
    'repoId', v_row.repo_id,
    'status', v_row.status,
    'stage', v_row.stage,
    'stageAttempt', v_row.stage_attempt,
    'executionEpoch', v_row.execution_epoch,
    'shipSubstate', v_row.ship_substate,
    'retryCount', v_row.retry_count,
    'version', v_row.version,
    'terminationReason', v_row.termination_reason,
    'updatedAtIso', to_char(v_row.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
  );
END;
$$;

REVOKE ALL ON FUNCTION public.factory_get_run(text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_get_run(text)
  TO service_role;

-- 3.2 factory_create_run
CREATE OR REPLACE FUNCTION public.factory_create_run(p_run jsonb)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_run_id text;
  v_tenant_id text;
  v_project_id text;
  v_repo_id text;
  v_status text;
  v_stage text;
  v_stage_attempt integer;
  v_execution_epoch integer;
  v_ship_substate text;
  v_retry_count integer;
  v_termination_reason text;
  v_now timestamptz := now();
  v_terminal_at timestamptz;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_run IS NULL OR jsonb_typeof(p_run) <> 'object' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_payload');
  END IF;

  v_run_id := p_run->>'runId';
  v_tenant_id := p_run->>'tenantId';
  v_project_id := p_run->>'projectId';
  v_repo_id := p_run->>'repoId';
  v_status := p_run->>'status';
  v_stage := p_run->>'stage';
  v_stage_attempt := (p_run->>'stageAttempt')::integer;
  v_execution_epoch := (p_run->>'executionEpoch')::integer;
  v_ship_substate := p_run->>'shipSubstate';
  v_retry_count := coalesce((p_run->>'retryCount')::integer, 0);
  v_termination_reason := NULLIF(p_run->>'terminationReason', '');

  IF v_run_id IS NULL OR v_tenant_id IS NULL OR v_project_id IS NULL OR v_repo_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'missing_required_field');
  END IF;

  IF v_tenant_id !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_tenant_id');
  END IF;

  IF v_status IN ('succeeded', 'failed', 'timed_out', 'cancelled') THEN
    v_terminal_at := v_now;
  ELSE
    v_terminal_at := NULL;
  END IF;

  INSERT INTO public.factory_runs (
    run_id, tenant_id, project_id, repo_id,
    status, stage, stage_attempt, execution_epoch,
    ship_substate, retry_count, version, termination_reason,
    created_at, updated_at, terminal_at
  ) VALUES (
    v_run_id, v_tenant_id, v_project_id, v_repo_id,
    v_status, v_stage, v_stage_attempt, v_execution_epoch,
    v_ship_substate, v_retry_count, 1, v_termination_reason,
    v_now, v_now, v_terminal_at
  );

  RETURN jsonb_build_object(
    'ok', true,
    'state', jsonb_build_object(
      'runId', v_run_id,
      'tenantId', v_tenant_id,
      'projectId', v_project_id,
      'repoId', v_repo_id,
      'status', v_status,
      'stage', v_stage,
      'stageAttempt', v_stage_attempt,
      'executionEpoch', v_execution_epoch,
      'shipSubstate', v_ship_substate,
      'retryCount', v_retry_count,
      'version', 1,
      'terminationReason', v_termination_reason,
      'updatedAtIso', to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    )
  );
EXCEPTION
  WHEN unique_violation THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'run_already_exists');
END;
$$;

REVOKE ALL ON FUNCTION public.factory_create_run(jsonb)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_create_run(jsonb)
  TO service_role;

-- 3.3 factory_transition_run (atomic OCC + monotonic execution_epoch)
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
     AND r.version = p_expected_version
   RETURNING * INTO v_updated;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'version_conflict');
  END IF;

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

-- 3.4 factory_list_active_runs_by_tenant (STABLE)
CREATE OR REPLACE FUNCTION public.factory_list_active_runs_by_tenant(
  p_tenant_id text,
  p_limit integer DEFAULT 100
)
  RETURNS jsonb
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_limit integer;
  v_runs jsonb;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_tenant_id IS NULL OR p_tenant_id !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
    RETURN '[]'::jsonb;
  END IF;

  v_limit := LEAST(GREATEST(coalesce(p_limit, 100), 1), 500);

  SELECT coalesce(
    jsonb_agg(
      jsonb_build_object(
        'runId', sub.run_id,
        'tenantId', sub.tenant_id,
        'projectId', sub.project_id,
        'repoId', sub.repo_id,
        'status', sub.status,
        'stage', sub.stage,
        'stageAttempt', sub.stage_attempt,
        'executionEpoch', sub.execution_epoch,
        'shipSubstate', sub.ship_substate,
        'retryCount', sub.retry_count,
        'version', sub.version,
        'terminationReason', sub.termination_reason,
        'updatedAtIso', to_char(sub.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
      )
      ORDER BY sub.created_at ASC, sub.run_id ASC
    ),
    '[]'::jsonb
  )
    INTO v_runs
    FROM (
      SELECT r.*
        FROM public.factory_runs r
       WHERE r.tenant_id = p_tenant_id
         AND r.status NOT IN ('succeeded', 'failed', 'timed_out', 'cancelled')
       ORDER BY r.created_at ASC, r.run_id ASC
       LIMIT v_limit
    ) sub;

  RETURN v_runs;
END;
$$;

REVOKE ALL ON FUNCTION public.factory_list_active_runs_by_tenant(text, integer)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_list_active_runs_by_tenant(text, integer)
  TO service_role;

-- 3.5 factory_create_approval
CREATE OR REPLACE FUNCTION public.factory_create_approval(p_approval jsonb)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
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
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_approval IS NULL OR jsonb_typeof(p_approval) <> 'object' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_payload');
  END IF;

  v_approval_id := p_approval->>'approvalId';
  v_tenant_id := p_approval->>'tenantId';
  v_project_id := p_approval->>'projectId';
  v_run_id := p_approval->>'runId';
  v_approval_type := p_approval->>'approvalType';
  v_artifact_digest := p_approval->>'artifactDigest';
  v_head_sha := NULLIF(p_approval->>'headSha', '');
  v_policy_version := p_approval->>'policyVersion';
  v_requested_by := NULLIF(p_approval->>'requestedBy', '');
  v_expires_at := (p_approval->>'expiresAtIso')::timestamptz;

  SELECT r.tenant_id
    INTO v_run_tenant
    FROM public.factory_runs r
   WHERE r.run_id = v_run_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'run_not_found');
  END IF;

  IF v_run_tenant <> v_tenant_id THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'tenant_mismatch');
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

-- 3.6 factory_decide_approval (FOR UPDATE + live is_workspace_owner + synthetic staging allowlist)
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
  v_ts timestamptz := coalesce(p_now, now());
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

  SELECT *
    INTO v_row
    FROM public.factory_approvals a
   WHERE a.approval_id = p_approval_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_not_found');
  END IF;

  IF v_row.tenant_id ~* v_uuid_re THEN
    IF p_decided_by !~* v_uuid_re THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'not_workspace_owner');
    END IF;
    IF NOT public.is_workspace_owner(v_row.tenant_id::uuid, p_decided_by::uuid) THEN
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
           approved_by = p_decided_by,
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

-- 3.7 factory_invalidate_approvals_on_head_sha_change
CREATE OR REPLACE FUNCTION public.factory_invalidate_approvals_on_head_sha_change(
  p_run_id text,
  p_new_head_sha text,
  p_now timestamptz DEFAULT now()
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_ts timestamptz := coalesce(p_now, now());
  v_count integer := 0;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_run_id IS NULL OR p_new_head_sha IS NULL OR p_new_head_sha !~ '^[0-9a-f]{7,64}$' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_payload');
  END IF;

  UPDATE public.factory_approvals a
     SET status = 'expired',
         updated_at = v_ts
   WHERE a.run_id = p_run_id
     AND a.approval_type IN ('implementation', 'deployment')
     AND a.status IN ('pending', 'approved')
     AND a.head_sha IS DISTINCT FROM p_new_head_sha;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  RETURN jsonb_build_object('ok', true, 'invalidatedCount', v_count);
END;
$$;

REVOKE ALL ON FUNCTION public.factory_invalidate_approvals_on_head_sha_change(text, text, timestamptz)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_invalidate_approvals_on_head_sha_change(text, text, timestamptz)
  TO service_role;

-- 3.8 factory_consume_approval_and_create_intent (atomic ADR-344 R34 transaction)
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
  v_tenant_id := p_input->>'tenantId';
  v_project_id := p_input->>'projectId';
  v_run_id := p_input->>'runId';
  v_approval_type := p_input->>'approvalType';
  v_action_type := p_input->>'actionType';
  v_artifact_digest := p_input->>'artifactDigest';
  v_head_sha := NULLIF(p_input->>'headSha', '');
  v_policy_version := p_input->>'policyVersion';
  v_fencing_seq := CASE WHEN p_input ? 'fencingSeq' AND p_input->>'fencingSeq' IS NOT NULL THEN (p_input->>'fencingSeq')::bigint ELSE NULL END;
  v_guard_epoch := CASE WHEN p_input ? 'guardEpoch' AND p_input->>'guardEpoch' IS NOT NULL THEN (p_input->>'guardEpoch')::bigint ELSE NULL END;
  v_ts := coalesce((p_input->>'nowIso')::timestamptz, now());

  SELECT *
    INTO v_row
    FROM public.factory_approvals a
   WHERE a.approval_id = v_approval_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_not_found');
  END IF;

  IF v_row.tenant_id <> v_tenant_id
     OR v_row.project_id <> v_project_id
     OR v_row.run_id <> v_run_id
     OR v_row.approval_type <> v_approval_type
     OR v_row.artifact_digest <> v_artifact_digest
     OR v_row.head_sha IS DISTINCT FROM v_head_sha
     OR v_row.policy_version <> v_policy_version THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'approval_binding_mismatch');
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

  IF v_row.tenant_id ~* v_uuid_re THEN
    IF v_row.approved_by !~* v_uuid_re OR v_row.requested_by !~* v_uuid_re THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'approval_principal_unauthorized');
    END IF;
    IF NOT public.is_workspace_owner(v_row.tenant_id::uuid, v_row.approved_by::uuid)
       OR NOT public.is_workspace_member(v_row.tenant_id::uuid, v_row.requested_by::uuid) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'approval_principal_unauthorized');
    END IF;
  ELSIF v_row.tenant_id ~ v_staging_re THEN
    NULL;
  ELSE
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_tenant_scope');
  END IF;

  IF v_row.approval_type <> 'spec' THEN
    UPDATE public.factory_approvals
       SET status = 'consumed',
           consumed_at = v_ts,
           updated_at = v_ts
     WHERE approval_id = v_approval_id;
  END IF;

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

-- 3.9 factory_transition_action_intent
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

-- 3.10 factory_erase_tenant_state (Art. 17 co-member-safe user scrub + solo-tenant erase)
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

  -- Unconditional user-principal scrub across all workspaces (preserves co-member rows).
  IF p_user_id IS NOT NULL AND btrim(p_user_id) <> '' THEN
    UPDATE public.factory_approvals a
       SET status = 'expired',
           updated_at = v_now
     WHERE a.requested_by = p_user_id
       AND a.status IN ('pending', 'approved');
    GET DIAGNOSTICS v_expired_approvals = ROW_COUNT;

    UPDATE public.factory_approvals a
       SET requested_by = CASE WHEN a.requested_by = p_user_id THEN NULL ELSE a.requested_by END,
           approved_by = CASE WHEN a.approved_by = p_user_id THEN NULL ELSE a.approved_by END,
           updated_at = v_now
     WHERE a.requested_by = p_user_id
        OR a.approved_by = p_user_id;
    GET DIAGNOSTICS v_scrubbed_approvals = ROW_COUNT;
  END IF;

  -- Tenant-wide deletion strictly when caller asserts solo-workspace erase AND SQL confirms memberless or synthetic staging.
  IF coalesce(p_erase_tenant, false) AND p_tenant_id IS NOT NULL AND p_tenant_id ~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
    IF p_tenant_id ~ v_staging_re THEN
      v_can_erase_tenant := true;
    ELSIF p_tenant_id ~* v_uuid_re THEN
      IF NOT EXISTS (
        SELECT 1
          FROM public.workspace_members wm
         WHERE wm.workspace_id = p_tenant_id::uuid
      ) THEN
        v_can_erase_tenant := true;
      END IF;
    END IF;

    IF v_can_erase_tenant THEN
      DELETE FROM public.factory_action_intents i
       WHERE i.tenant_id = p_tenant_id;
      GET DIAGNOSTICS v_deleted_intents = ROW_COUNT;

      DELETE FROM public.factory_approvals a
       WHERE a.tenant_id = p_tenant_id;
      GET DIAGNOSTICS v_deleted_approvals = ROW_COUNT;

      DELETE FROM public.factory_runs r
       WHERE r.tenant_id = p_tenant_id;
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

-- 3.11 factory_export_user_state (STABLE; Art. 15 export with Art. 15(4) co-member pseudonymisation)
CREATE OR REPLACE FUNCTION public.factory_export_user_state(p_user_id text)
  RETURNS jsonb
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_runs jsonb;
  v_approvals jsonb;
  v_intents jsonb;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_user_id IS NULL OR btrim(p_user_id) = '' THEN
    RETURN jsonb_build_object('runs', '[]'::jsonb, 'approvals', '[]'::jsonb, 'intents', '[]'::jsonb);
  END IF;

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
      )
      ORDER BY r.created_at ASC, r.run_id ASC
    ),
    '[]'::jsonb
  )
    INTO v_runs
    FROM public.factory_runs r
   WHERE r.tenant_id = p_user_id;

  SELECT coalesce(
    jsonb_agg(
      jsonb_build_object(
        'approvalId', a.approval_id,
        'tenantId', a.tenant_id,
        'projectId', a.project_id,
        'runId', a.run_id,
        'approvalType', a.approval_type,
        'status', a.status,
        'artifactDigest', a.artifact_digest,
        'headSha', a.head_sha,
        'policyVersion', a.policy_version,
        'requestedBy', CASE
          WHEN a.requested_by IS NULL THEN NULL
          WHEN a.requested_by = p_user_id THEN a.requested_by
          ELSE 'co-member:' || substr(md5(a.requested_by), 1, 12)
        END,
        'approvedBy', CASE
          WHEN a.approved_by IS NULL THEN NULL
          WHEN a.approved_by = p_user_id THEN a.approved_by
          ELSE 'co-member:' || substr(md5(a.approved_by), 1, 12)
        END,
        'createdAtIso', to_char(a.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'expiresAtIso', to_char(a.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
      )
      ORDER BY a.created_at ASC, a.approval_id ASC
    ),
    '[]'::jsonb
  )
    INTO v_approvals
    FROM public.factory_approvals a
   WHERE a.tenant_id = p_user_id
      OR a.requested_by = p_user_id
      OR a.approved_by = p_user_id;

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
      )
      ORDER BY i.created_at ASC, i.operation_id ASC
    ),
    '[]'::jsonb
  )
    INTO v_intents
    FROM public.factory_action_intents i
   WHERE i.tenant_id = p_user_id;

  RETURN jsonb_build_object(
    'runs', v_runs,
    'approvals', v_approvals,
    'intents', v_intents
  );
END;
$$;

REVOKE ALL ON FUNCTION public.factory_export_user_state(text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.factory_export_user_state(text)
  TO service_role;

-- 3.12 purge_expired_factory_orchestrator_state (90-day post-terminal Art. 5(1)(e) retention purge)
CREATE OR REPLACE FUNCTION public.purge_expired_factory_orchestrator_state(
  p_retention_days integer DEFAULT 90
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_days integer := GREATEST(coalesce(p_retention_days, 90), 1);
  v_cutoff timestamptz := now() - make_interval(days => v_days);
  v_deleted_intents integer := 0;
  v_deleted_approvals integer := 0;
  v_deleted_runs integer := 0;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'factory_orchestrator: service role only' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.factory_action_intents i
   WHERE i.terminal_at IS NOT NULL
     AND i.terminal_at < v_cutoff;
  GET DIAGNOSTICS v_deleted_intents = ROW_COUNT;

  DELETE FROM public.factory_approvals a
   WHERE a.status IN ('consumed', 'rejected', 'expired')
     AND a.updated_at < v_cutoff
     AND NOT EXISTS (
       SELECT 1
         FROM public.factory_action_intents i
        WHERE i.approval_id = a.approval_id
     );
  GET DIAGNOSTICS v_deleted_approvals = ROW_COUNT;

  DELETE FROM public.factory_runs r
   WHERE r.terminal_at IS NOT NULL
     AND r.terminal_at < v_cutoff
     AND NOT EXISTS (
       SELECT 1
         FROM public.factory_approvals a
        WHERE a.run_id = r.run_id
     )
     AND NOT EXISTS (
       SELECT 1
         FROM public.factory_action_intents i
        WHERE i.run_id = r.run_id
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
