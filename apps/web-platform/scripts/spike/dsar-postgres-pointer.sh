#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
case "${1:-candidate}" in
  baseline|candidate) ;;
  *) printf 'Expected baseline or candidate\n' >&2; exit 2 ;;
esac
read -r suffix < /proc/sys/kernel/random/uuid
container="dsar-pointer-fixture-$suffix"

# The container shell expands the database path.
# shellcheck disable=SC2016
{
  cat <<'SQL'
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid';
CREATE SCHEMA cron;
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS 'SELECT 1::bigint';
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
SQL
  cat ../../supabase/migrations/041_dsar_export_jobs.sql ../../supabase/migrations/230_dsar_export_claim_recovery.sql || exit 2
  cat <<'SQL'
ALTER TABLE public.dsar_export_jobs ADD COLUMN workspace_id uuid NOT NULL;
GRANT INSERT ON public.dsar_export_jobs TO service_role;
CREATE TABLE public.workspaces (id uuid PRIMARY KEY);
CREATE TABLE public.workspace_members (workspace_id uuid, user_id uuid, PRIMARY KEY (workspace_id, user_id));
CREATE FUNCTION public.is_workspace_member(p_workspace_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql AS $$
  SELECT EXISTS (SELECT FROM public.workspace_members WHERE workspace_id = p_workspace_id AND user_id = p_user_id)
$$;
CREATE TABLE public.codex_history_transfer_notice_issuances (
  conversation_id uuid, workspace_id uuid, member_user_id uuid, auth_mode_generation bigint,
  workspace_member_created_at timestamptz, nonce_hash text, delivered_at timestamptz, issued_at timestamptz
);
SQL
  cat ../../supabase/migrations/231_dsar_notice_admission.sql || exit 2
  if [[ "${1:-candidate}" == candidate ]]; then cat dsar-postgres-pointer.sql || exit 2; fi
  cat dsar-postgres-pointer.test.sql || exit 2
} | timeout --kill-after=5 55 docker run --pull=never --rm --network none --user postgres --interactive \
  --name "$container" --entrypoint /bin/bash public.ecr.aws/supabase/postgres:17.6.1.167 -euc '
    umask 077
    # initdb creates this directory on the private, auto-removed container filesystem.
    data=/tmp/dsar-pointer-pgdata
    initdb -D "$data" -A trust >/dev/null
    pg_ctl -D "$data" -o "-k /tmp -c listen_addresses=" -l "$data/server.log" -w start >/dev/null
    cd "$data"
    mkdir spool
    psql -h /tmp --no-psqlrc --quiet -v ON_ERROR_STOP=1
  '
