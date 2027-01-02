#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
mode=${1:-fenced}
case "$mode" in
  baseline|fenced|crash) ;;
  *) printf 'Expected baseline, fenced or crash\n' >&2; exit 2 ;;
esac
export LC_ALL=C
umask 077
read -r suffix < /proc/sys/kernel/random/uuid
db="dsar-fixture-db-$suffix"
storage="dsar-fixture-store-$suffix"
db_id=
storage_id=
volume=
crash_log=
cleanup() {
  local rc=$?
  trap - EXIT
  if [[ -n "$storage_id" ]]; then docker stop -t 2 "$storage_id" >/dev/null || rc=2; fi
  if [[ -n "$db_id" ]]; then docker stop -t 2 "$db_id" >/dev/null || rc=2; fi
  if [[ -n "$volume" ]]; then docker volume rm "$volume" >/dev/null || rc=2; fi
  if [[ -n "$crash_log" ]]; then rm -f -- "$crash_log" || rc=2; fi
  printf 'REPLAY_RC=%s\n' "$rc"
  exit "$rc"
}
trap cleanup EXIT
db_id=$(docker run --pull=never --rm -d --network none --user postgres --name "$db" \
  --entrypoint /bin/bash public.ecr.aws/supabase/postgres:17.6.1.167 -euc '
    data=$(mktemp -d)
    initdb -D "$data" -A trust
    exec postgres -D "$data" -k /tmp -h 127.0.0.1
  ')
for (( i=0; i < 40; i++ )); do
  if docker exec "$db_id" pg_isready -h /tmp >/dev/null 2>&1; then break; fi
  sleep 0.25
done
docker exec "$db_id" pg_isready -h /tmp
docker exec -i "$db_id" psql -h /tmp -v ON_ERROR_STOP=1 <<'SQL'
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT (nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'sub')::uuid
$$;
SQL
start_storage() {
  local mount=()
  if [[ -n "$volume" ]]; then
    mount=(--mount "type=volume,source=$volume,target=/tmp/dsar-storage-fixture")
  fi
  storage_id=$(docker run --pull=never --rm -d --network "container:$db_id" --name "$storage" "${mount[@]}" \
    -e 'DATABASE_URL=postgres://postgres@127.0.0.1/postgres' \
    -e 'DB_INSTALL_ROLES=true' -e 'MULTI_TENANT=false' -e 'STORAGE_BACKEND=file' \
    -e 'GLOBAL_S3_BUCKET=fixture' -e 'FILE_STORAGE_BACKEND_PATH=/tmp/dsar-storage-fixture' \
    -e 'UPLOAD_FILE_SIZE_LIMIT=1048576' -e 'UPLOAD_SIGNED_URL_EXPIRATION_TIME=5' \
    -e 'AUTH_JWT_SECRET=local-only-fixture-signing-material-not-a-credential' \
    -e 'PG_QUEUE_ENABLE=false' -e 'S3_PROTOCOL_ENABLED=false' -e 'SERVER_PORT=5000' -e 'SERVER_HOST=127.0.0.1' \
    public.ecr.aws/supabase/storage-api:v1.44.11)
  for (( i=0; i < 40; i++ )); do
    if docker exec "$storage_id" node -e "fetch('http://127.0.0.1:5000/status',{signal:AbortSignal.timeout(1000)}).then(r=>process.exit(r.ok ? 0 : 1)).catch(()=>process.exit(1))"; then break; fi
    sleep 0.25
  done
  docker exec "$storage_id" node -e "fetch('http://127.0.0.1:5000/status',{signal:AbortSignal.timeout(1000)}).then(r=>{ console.log('STORAGE_STATUS=' + r.status); process.exit(r.ok ? 0 : 1) }).catch(()=>process.exit(1))" || {
    docker logs --tail 24 "$storage_id"
    exit 2
  }
}
if [[ "$mode" = crash ]]; then
  volume=$(docker volume create "dsar-fixture-bytes-$suffix")
fi
start_storage
docker exec "$db_id" psql -h /tmp -v ON_ERROR_STOP=1 -Atqc "select count(*) from storage.migrations"
docker exec -i "$db_id" psql -h /tmp -v ON_ERROR_STOP=1 <<'SQL'
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
ALTER ROLE service_role BYPASSRLS;
INSERT INTO auth.users (id) VALUES ('00000000-0000-4000-8000-000000000001');
INSERT INTO storage.buckets (id, name, public) VALUES ('dsar-attempt-fixture', 'dsar-attempt-fixture', false);
SQL
docker exec -i "$db_id" psql -h /tmp -v ON_ERROR_STOP=1 < ../../supabase/migrations/042_dsar_exports_storage_bucket.sql
if [[ "$mode" != baseline ]]; then
  docker exec -i "$db_id" psql -h /tmp -v ON_ERROR_STOP=1 < dsar-storage-authority.sql
fi
run_probe() {
  timeout 35 docker exec -i "$storage_id" node --input-type=module - "$1" < dsar-storage-authority.mjs
}
if [[ "$mode" != crash ]]; then
  run_probe "$mode"
  exit
fi

crash_log=$(mktemp)
run_probe crash-start > "$crash_log" 2>&1 &
probe_pid=$!
for (( i=0; i < 40; i++ )); do
  if grep -Fxq INTERRUPTED_UPLOAD_READY "$crash_log"; then break; fi
  sleep 0.2
done
if ! grep -Fxq INTERRUPTED_UPLOAD_READY "$crash_log"; then
  cat "$crash_log"
  exit 1
fi

docker kill --signal KILL "$storage_id" >/dev/null
probe_rc=0
wait "$probe_pid" || probe_rc=$?
if [[ "$probe_rc" != 137 && "$probe_rc" != 1 ]]; then
  printf 'Interrupted client exit was %s\n' "$probe_rc" >&2
  exit 1
fi
for (( i=0; i < 40; i++ )); do
  if [[ -z "$(docker ps -aq --filter "id=$storage_id")" ]]; then break; fi
  sleep 0.2
done
test -z "$(docker ps -aq --filter "id=$storage_id")"
storage_id=
start_storage
run_probe crash-recover
