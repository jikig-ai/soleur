#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
case "${1:-baseline}" in
  baseline|clock-candidate|sweep|health-admission) mode="${1:-baseline}" ;;
  *) printf 'Expected baseline, clock-candidate, sweep or health-admission\n' >&2; exit 2 ;;
esac
if [[ "$mode" == clock-candidate && ( $# != 2 || "$2" != /* || ! -r "$2" ) ]]; then
  printf 'Candidate mode requires an absolute path to a readable SQL file\n' >&2
  exit 2
fi
read -r suffix < /proc/sys/kernel/random/uuid
container="codex-retention-fixture-$suffix"
# The shell inside the disposable container expands these paths.
# shellcheck disable=SC2016
postgres_command='
  umask 077
  # initdb creates this directory on the private, auto-removed container filesystem.
  data=/tmp/notice-retention-pgdata
  cron_options=
  if [[ "$1" == health-admission ]]; then cron_options=" -c cron.launch_active_jobs=off"; fi
  initdb -D "$data" -A trust >/dev/null
  pg_ctl -D "$data" -o "-k /tmp -c listen_addresses= -c shared_preload_libraries=pg_cron -c cron.use_background_workers=on$cron_options" -l "$data/server.log" -w start >/dev/null
  psql -h /tmp --no-psqlrc --quiet --no-align --tuples-only -v ON_ERROR_STOP=1 -v mode="$1"
'

{
  cat <<'SQL'
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE TABLE public.users (id uuid PRIMARY KEY);
CREATE TABLE public.conversations (id uuid PRIMARY KEY, user_id uuid NOT NULL, workspace_id uuid NOT NULL);
CREATE TABLE public.workspace_members (
  workspace_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES public.users(id),
  created_at timestamptz NOT NULL,
  PRIMARY KEY (workspace_id, user_id)
);
CREATE TABLE public.agent_engine_runs (
  id uuid PRIMARY KEY,
  workspace_id uuid NOT NULL,
  execution_kind text NOT NULL,
  conversation_id uuid NOT NULL,
  engine_id text NOT NULL,
  auth_mode_generation bigint NOT NULL
);
CREATE FUNCTION public.is_workspace_member(uuid, uuid) RETURNS boolean
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT FROM public.workspace_members AS m WHERE m.workspace_id = $1 AND m.user_id = $2)
$$;
CREATE EXTENSION dblink;
CREATE EXTENSION pg_cron;
SQL
  cat ../../supabase/migrations/223_codex_history_transfer_ack.sql \
    ../../supabase/migrations/224_codex_history_ack_owner_scope.sql \
    ../../supabase/migrations/227_codex_history_notice_issuance.sql || exit 2
  if [[ "$mode" == sweep || "$mode" == health-admission ]]; then
    cat <<'SQL'
CREATE ROLE codex_fixture_sweeper LOGIN;
CREATE ROLE codex_fixture_observer LOGIN;
SQL
    cat codex-notice-sweep.sql || exit 2
  fi
  case "$mode" in
    sweep) cat codex-notice-sweep.test.sql || exit 2 ;;
    health-admission) cat codex-notice-clock-candidate.sql codex-notice-health-admission.test.sql || exit 2 ;;
    clock-candidate)
      # Keep the clock tests independent of the scheduler. The combined
      # admission test loads the real fixture status function instead.
      cat <<'SQL'
CREATE SCHEMA codex_retention_fixture;
REVOKE ALL ON SCHEMA codex_retention_fixture FROM PUBLIC;
CREATE FUNCTION codex_retention_fixture.status() RETURNS TABLE (healthy boolean)
LANGUAGE sql AS $$ SELECT true $$;
REVOKE ALL ON FUNCTION codex_retention_fixture.status() FROM PUBLIC;
SQL
      cat "$2" codex-notice-retention.test.sql || exit 2
      ;;
    baseline) cat codex-notice-retention.test.sql || exit 2 ;;
  esac
} | timeout --kill-after=5 100 docker run --pull=never --rm --network none --user postgres --interactive \
  --name "$container" --entrypoint /bin/bash public.ecr.aws/supabase/postgres:17.6.1.167 \
  -euc "$postgres_command" fixture "$mode"
