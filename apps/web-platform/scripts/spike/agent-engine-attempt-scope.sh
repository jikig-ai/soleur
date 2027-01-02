#!/usr/bin/env bash
# Synthetic regression for the two historical installation orders. No host
# mounts, database URLs, ports, network access, or persistent database.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../supabase/migrations"
case "${1:-both}" in
  both) orders=(main_first codex_first) ;;
  emit_legacy_fixture) orders=(codex_first) ;;
  main_first|codex_first) orders=("$1") ;;
  *) exit 2 ;;
esac

apply_lifecycle_schema() {
  cat 219_agent_engine_attempts.sql 220_codex_auth_mode_rebind.sql \
    221_codex_auth_mode_rebind.sql 222_codex_terminal_lifecycle.sql \
    223_codex_lifecycle_state_sync.sql 224_codex_lifecycle_lock_order.sql \
    225_codex_history_transfer_ack.sql 226_codex_history_ack_owner_scope.sql \
    227_agent_engine_event_attempt_index.sql 228_agent_engine_erasure_lock_order.sql
}

emit_sql() {
  echo 'CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;'
  for name in "${orders[@]}"; do
    echo "CREATE DATABASE $name;"
    printf '\\connect %s\n' "$name"
    cat <<'SQL'
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE SCHEMA cron;
CREATE FUNCTION cron.schedule(text,text,text) RETURNS bigint LANGUAGE sql AS $$ SELECT 1::bigint $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS $$ SELECT NULL::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql AS $$ SELECT 'service_role'::text $$;
CREATE FUNCTION public.is_workspace_member(uuid, uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE TABLE public.workspaces (id uuid PRIMARY KEY);
CREATE TABLE public.users (id uuid PRIMARY KEY);
CREATE TABLE public.workspace_members (workspace_id uuid, user_id uuid, created_at timestamptz,
  PRIMARY KEY (workspace_id,user_id));
CREATE TABLE public.conversations (id uuid PRIMARY KEY, workspace_id uuid, user_id uuid);
CREATE TABLE public.opencode_residency_policies (id uuid PRIMARY KEY);
CREATE TABLE public.customer_authorization_grants (id uuid PRIMARY KEY);
SQL
    cat 041_dsar_export_jobs.sql 138_agent_engine_runs.sql
    cat <<'SQL'
ALTER TABLE public.dsar_export_jobs ADD COLUMN workspace_id uuid NOT NULL;
GRANT INSERT ON public.dsar_export_jobs TO service_role;
INSERT INTO public.workspaces VALUES (gen_random_uuid());
INSERT INTO public.agent_engine_runs
  (workspace_id, execution_kind, routine_id, routine_run_id, engine_id, auth_mode, adapter_version, status)
SELECT id, 'routine', 'test', 'run', 'synthetic', 'managed', '1', 'queued' FROM public.workspaces;
SQL
    if [[ "$name" == codex_first ]]; then
      apply_lifecycle_schema
      cat <<'SQL'
INSERT INTO public.agent_engine_attempts(run_id,attempt_key)
  SELECT id,'historical' FROM public.agent_engine_runs;
INSERT INTO public.agent_engine_events(run_id,attempt_id,event_id,sequence,payload)
  SELECT run_id,id,'existing',10,'{}' FROM public.agent_engine_attempts;
SQL
    fi
    echo 'BEGIN;'
    cat 210_opencode_binding_provenance.sql
    echo 'COMMIT;'
    if [[ "${1:-}" == emit_legacy_fixture ]]; then return; fi
    if [[ "$name" == main_first ]]; then
      cat <<'SQL'
SELECT (public.append_agent_engine_event_v2(id, 'original', 1, '{}', 'external-A',
  NULL, NULL, 'v1', repeat('a',64))).event_id FROM public.agent_engine_runs;
SQL
    fi
    echo 'BEGIN;'
    cat 218_agent_engine_event_attempt_scope.sql
    echo 'COMMIT;'
    if [[ "$name" == main_first ]]; then
      apply_lifecycle_schema
    fi
    cat 229_codex_history_notice_issuance.sql
    for migration in 230_dsar_export_claim_recovery.sql 231_dsar_notice_admission.sql \
        232_codex_dsar_column_grants.sql 233_dsar_notice_snapshot_bigint.sql \
        234_dsar_legacy_rollout_fence.sql; do
      echo 'BEGIN;'
      cat "$migration"
      echo 'COMMIT;'
    done
    echo 'CREATE TEMP TABLE attempt_checks AS'
    cat ../verify/218_agent_engine_event_attempt_scope.sql
    echo 'CREATE TEMP TABLE grant_checks AS'
    cat ../verify/232_codex_dsar_column_grants.sql
    cat <<'SQL'
DO $$
DECLARE
  run uuid := (SELECT id FROM public.agent_engine_runs);
  attempt uuid;
  receipt public.agent_engine_events;
  rpc regprocedure := 'public.append_agent_engine_event_v2(uuid,text,integer,jsonb,text,uuid,uuid,text,text)';
BEGIN
  IF EXISTS (SELECT FROM attempt_checks WHERE bad IS DISTINCT FROM 0) THEN
    RAISE EXCEPTION 'event key drift';
  END IF;
  IF (SELECT array_agg(check_name ORDER BY check_name) FROM grant_checks) IS DISTINCT FROM ARRAY[
      'codex_dsar_exact_effective_column_privileges',
      'codex_dsar_no_api_table_privileges',
      'codex_dsar_relation_shape',
      'codex_dsar_required_projection_columns'
    ] OR EXISTS (SELECT FROM grant_checks WHERE bad IS DISTINCT FROM 0) THEN
    RAISE EXCEPTION 'DSAR grant drift';
  END IF;
  IF current_database() = 'codex_first' THEN
    IF NOT EXISTS (SELECT FROM public.agent_engine_events e
        JOIN public.agent_engine_attempts a ON a.id = e.attempt_id
        WHERE e.event_id = 'existing' AND e.opencode_attempt_id IS NULL) THEN
      RAISE EXCEPTION 'lost historical lifecycle link';
    END IF;
    DELETE FROM public.agent_engine_attempts WHERE attempt_key = 'historical';
  END IF;
  IF has_function_privilege('authenticated',rpc,'EXECUTE')
    OR has_function_privilege('anon',rpc,'EXECUTE')
    OR NOT has_function_privilege('service_role',rpc,'EXECUTE') THEN
    RAISE EXCEPTION 'projection grants changed';
  END IF;
  receipt := public.append_agent_engine_event_v2(run,'retry',1,'{}','external-A',NULL,NULL,'v1',repeat('a',64));
  IF (current_database() = 'main_first' AND receipt.event_id <> 'original')
      OR receipt.opencode_attempt_id IS DISTINCT FROM 'external-A' OR receipt.attempt_id IS NOT NULL THEN
    RAISE EXCEPTION 'lost projection key or original receipt';
  END IF;
  BEGIN
    PERFORM public.append_agent_engine_event_v2(run,'conflict',1,'{}','external-A',NULL,NULL,'v1',repeat('b',64));
    RAISE EXCEPTION 'conflicting replay allowed';
  EXCEPTION WHEN exclusion_violation THEN NULL;
  END;
  PERFORM public.append_agent_engine_event_v2(run,'second',2,'{}','external-B',NULL,NULL,'v1',repeat('b',64));
  BEGIN
    PERFORM public.append_agent_engine_event_v2(run,'oversize',3,'{}',repeat('a',129),NULL,NULL,'v1',repeat('c',64));
    RAISE EXCEPTION 'oversize attempt key allowed';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  INSERT INTO public.agent_engine_attempts(run_id,attempt_key) VALUES (run,'local') RETURNING id INTO attempt;
  receipt := public.append_agent_engine_lifecycle_event(run,attempt,'{"type":"lifecycle","source_type":"status","status":"queued"}');
  IF receipt.attempt_id IS DISTINCT FROM attempt OR receipt.opencode_attempt_id IS NOT NULL THEN
    RAISE EXCEPTION 'incorrect lifecycle correlation';
  END IF;
  DELETE FROM public.agent_engine_attempts WHERE id = attempt;
  IF (SELECT count(*) FROM public.agent_engine_events) <> 2
     OR EXISTS (SELECT FROM public.agent_engine_events WHERE opencode_attempt_id IS NULL) THEN
    RAISE EXCEPTION 'incorrect lifecycle cascade';
  END IF;
END $$;
DROP INDEX public.agent_engine_events_projection_idempotency_uniq;
CREATE TEMP TABLE drift_checks AS
SQL
    cat ../verify/218_agent_engine_event_attempt_scope.sql
    cat <<'SQL'
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM drift_checks WHERE check_name = 'engine_projection_key' AND bad = 1) THEN
    RAISE EXCEPTION 'missing projection index passed verification';
  END IF;
END $$;
SELECT current_database() || ' passed';
SQL
  done
}
if [[ "${1:-}" == emit_legacy_fixture ]]; then
  emit_sql "$1"
  exit
fi
# The container shell expands the temporary path.
# shellcheck disable=SC2016
emit_sql | timeout --kill-after=5 100 docker run --pull=never --rm --network none --user postgres --interactive \
  --entrypoint /bin/bash public.ecr.aws/supabase/postgres:17.6.1.167 -euc '
    umask 077
    # initdb creates this directory on the private, auto-removed container filesystem.
    data=/tmp/attempt-scope-pgdata
    initdb -D "$data" -A trust >/dev/null
    pg_ctl -D "$data" -o "-k /tmp -c listen_addresses=" -l "$data/server.log" -w start >/dev/null
    psql -h /tmp --no-psqlrc --quiet --no-align --tuples-only -v ON_ERROR_STOP=1
  '
