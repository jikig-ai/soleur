#!/usr/bin/env bash
# Node 24 runtime leg for apps/factory-runner (ADR-352 Guard 3; plan task 0.3).
#
# Runs test/node-runtime.driver.ts with `node` inside the digest-pinned node:24 image the
# runner ships on (apps/web-platform/Dockerfile's base), under the production container's
# confinement taken from host/factory-runner.service ExecStart: read-only root, uid 10001,
# --cap-drop ALL, no-new-privileges, tmpfs /tmp and /workspaces, repo bind-mounted read-only
# at /opt/factory-runner/repo as the workdir. Adds --network none: the leg is offline.
#
# The driver checks: Node major 24; WAL store + pragma read-back; contract via type stripping
# and every golden vector; src/main.ts boots and /health is ok; signed dispatch -> verified
# 202; durable commit across SIGKILL + restart; TLS 1.3 agent refuses a TLS 1.2-only server
# (certificate generated here with openssl, mounted read-only); `node --test
# test/store.node-check.ts`.
#
# Fallbacks: no docker but a local `node` v24 -> run the driver directly (no confinement).
# Neither -> a loud SKIP and exit 0 locally; under CI=true that is a failure (exit 1).
set -euo pipefail

IMAGE="mirror.gcr.io/library/node:24-trixie-slim@sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
DRIVER_REL="apps/factory-runner/test/node-runtime.driver.ts"

# The digest must stay in step with the web-platform base (one Node 24 pin in the repo).
if ! grep -qF "${IMAGE#mirror.gcr.io/library/}" "$REPO_ROOT/apps/web-platform/Dockerfile" \
   && ! grep -qF "${IMAGE##*@}" "$REPO_ROOT/apps/web-platform/Dockerfile"; then
  echo "FAIL: node-runtime image digest is not the one apps/web-platform/Dockerfile pins" >&2
  exit 1
fi

skip_or_fail() {
  if [[ "${CI:-}" == "true" ]]; then
    echo "FAIL: node-runtime leg cannot run: $1 (CI=true requires it)" >&2
    exit 1
  fi
  echo ""
  echo "SKIP: node-runtime leg NOT RUN: $1"
  echo "      Nothing here is evidence that the runner works on Node 24."
  echo "      Re-run with docker available: bash apps/factory-runner/test/node-runtime.test.sh"
  echo ""
  exit 0
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/factory-runner-node-runtime.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
CERT_DIR="$WORK/certs"
mkdir -p "$CERT_DIR"

have_cert=0
if command -v openssl >/dev/null 2>&1; then
  if openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
      -keyout "$CERT_DIR/key.pem" -out "$CERT_DIR/cert.pem" -days 1 \
      -subj "/CN=localhost" -addext "subjectAltName=IP:127.0.0.1" >/dev/null 2>&1; then
    chmod 0644 "$CERT_DIR/key.pem" "$CERT_DIR/cert.pem"
    have_cert=1
  fi
fi
if (( have_cert == 0 )); then
  # The driver fails its TLS case without a certificate; say why up front.
  echo "WARN: openssl unavailable: the TLS 1.3 refusal case will fail" >&2
fi

docker_usable() {
  command -v docker >/dev/null 2>&1 && timeout 20 docker info >/dev/null 2>&1
}

if docker_usable; then
  if ! timeout 20 docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "pulling $IMAGE"
    timeout 300 docker pull --quiet "$IMAGE" >/dev/null
  fi
  echo "node-runtime: running in $IMAGE (confined like factory-runner.service)"
  set +e
  timeout 300 docker run --rm \
    --network none \
    --init \
    --read-only \
    --cap-drop ALL \
    --security-opt no-new-privileges \
    --user 10001:10001 \
    --pids-limit 256 \
    --memory 1g \
    --tmpfs /workspaces:rw,noexec,nosuid,nodev,size=256m,mode=0700,uid=10001,gid=10001 \
    --tmpfs /tmp:rw,noexec,nosuid,nodev,size=256m,mode=1777 \
    --mount "type=bind,src=$REPO_ROOT,dst=/opt/factory-runner/repo,readonly" \
    --mount "type=bind,src=$CERT_DIR,dst=/certs,readonly" \
    --env NODE_RUNTIME_WORK=/tmp/node-runtime \
    --env NODE_RUNTIME_CERT_DIR=/certs \
    --workdir /opt/factory-runner/repo \
    "$IMAGE" \
    node "$DRIVER_REL"
  rc=$?
  set -e
  echo "node-runtime: docker leg exit $rc"
  exit "$rc"
fi

if command -v node >/dev/null 2>&1 && [[ "$(node -p 'process.versions.node.split(".")[0]')" == "24" ]]; then
  echo "node-runtime: docker unavailable; running the driver on local $(node --version) (unconfined)"
  set +e
  ( cd "$REPO_ROOT" && NODE_RUNTIME_WORK="$WORK/run" NODE_RUNTIME_CERT_DIR="$CERT_DIR" timeout 300 node "$DRIVER_REL" )
  rc=$?
  set -e
  echo "node-runtime: local leg exit $rc"
  exit "$rc"
fi

skip_or_fail "no usable docker and no local node v24 (found: $(command -v node >/dev/null 2>&1 && node --version || echo none))"
