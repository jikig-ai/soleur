#!/usr/bin/env bash
# Throwaway test harness for #12787. Test keys only; the network has no route out.
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"; N=rspk12787
docker network create --internal $N-net >/dev/null
for h in pga pgb; do docker run -d --name $N-$h --network $N-net --network-alias $h -e POSTGRES_HOST_AUTH_METHOD=trust postgres:16-alpine >/dev/null; done
docker run -d --name $N-redis --network $N-net --network-alias redis redis:7-alpine >/dev/null
mkdir -p "$R/out"; chmod 777 "$R/out"
docker run -d --name $N-box --network $N-net --add-host app.spike.test:127.0.0.1 \
  -v "$R/dl:/ing:ro" -v "$R/node_modules:/node_modules:ro" -v "$R/work:/work:ro" -v "$R/out:/out" -w /work node:22-slim sleep infinity >/dev/null
for h in pga pgb; do for i in $(seq 1 60); do docker exec $N-$h pg_isready -q -h 127.0.0.1 -U postgres && break; sleep 1; done; docker exec $N-$h pg_isready -h 127.0.0.1 -U postgres; done
docker ps --filter name=$N --format '{{.Names}} {{.Status}}'
