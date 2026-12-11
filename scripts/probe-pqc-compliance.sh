#!/usr/bin/env bash
# Zero-secret TLS 1.3 (X25519MLKEM768) & SSH KEX (SSH_MSG_KEXINIT) post-quantum
# compliance probe against scripts/encryption-posture-ledger.json (ADR-343 / #13768).
#
# Dual TLS backend selection (fail-closed):
#   1. openssl s_client when local OpenSSL advertises X25519MLKEM768
#   2. Zero-dep Go >= 1.25 stdlib scripts/lib/pqc_probe/tls_probe.go
#      (CGO_ENABLED=0 GOWORK=off GOTOOLCHAIN=local GO111MODULE=off)
#   3. Otherwise emit structured verdict=probe-error (reason=no_pqc_tls_backend), exit 2
#
# Exit codes:
#   0  clean or upgrade (0 regressions, 0 probe-errors)
#   1  regression (active endpoint downgraded)
#   2  probe-error (no ML-KEM-capable backend, timeout/cert/DNS/parse error, 0 targets, bad args)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

LEDGER="$REPO_ROOT/scripts/encryption-posture-ledger.json"
HOST_TARGET=""
JSON_OUT=""
BACKEND="auto"
FIXTURE_FILE=""
CONCURRENCY=6
TIMEOUT=10
TODAY=""
CHECK_BACKEND=0

usage() {
  cat <<'EOF'
Usage: scripts/probe-pqc-compliance.sh [options]
  --ledger <path>          Ledger JSON path (default: scripts/encryption-posture-ledger.json)
  --host <host[:port]>     Ad-hoc single-target TLS 1.3 X25519MLKEM768 probe (default port 443)
  --json-out <path>        Write full JSON report to <path>
  --backend <mode>         auto, openssl, go, or fixture (default: auto)
  --fixture-file <path>    Fixture JSON map (required for --backend fixture)
  --concurrency <1..32>    Concurrent probe workers (default: 6)
  --timeout <1..120>       Per-endpoint timeout in seconds (default: 10)
  --today <YYYY-MM-DD>     Override date for verify_by checks
  --check-backend          Verify ML-KEM-768 backend availability without network calls
  -h, --help               Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ledger)
      [[ $# -ge 2 ]] || { echo "ERROR: --ledger requires a value" >&2; exit 2; }
      LEDGER="$2"; shift 2 ;;
    --host)
      [[ $# -ge 2 ]] || { echo "ERROR: --host requires a value" >&2; exit 2; }
      HOST_TARGET="$2"; shift 2 ;;
    --json-out)
      [[ $# -ge 2 ]] || { echo "ERROR: --json-out requires a value" >&2; exit 2; }
      JSON_OUT="$2"; shift 2 ;;
    --backend)
      [[ $# -ge 2 ]] || { echo "ERROR: --backend requires a value" >&2; exit 2; }
      BACKEND="$2"; shift 2 ;;
    --fixture-file)
      [[ $# -ge 2 ]] || { echo "ERROR: --fixture-file requires a value" >&2; exit 2; }
      FIXTURE_FILE="$2"; shift 2 ;;
    --concurrency)
      [[ $# -ge 2 ]] || { echo "ERROR: --concurrency requires a value" >&2; exit 2; }
      CONCURRENCY="$2"; shift 2 ;;
    --timeout)
      [[ $# -ge 2 ]] || { echo "ERROR: --timeout requires a value" >&2; exit 2; }
      TIMEOUT="$2"; shift 2 ;;
    --today)
      [[ $# -ge 2 ]] || { echo "ERROR: --today requires a value" >&2; exit 2; }
      TODAY="$2"; shift 2 ;;
    --check-backend)
      CHECK_BACKEND=1; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage >&2
      exit 2 ;;
  esac
done

case "$BACKEND" in
  auto|openssl|go|fixture) ;;
  *) echo "ERROR: invalid --backend '$BACKEND' (want auto, openssl, go, or fixture)" >&2; exit 2 ;;
esac

if [[ -n "$FIXTURE_FILE" && "$BACKEND" != "fixture" ]]; then
  echo "ERROR: --fixture-file requires --backend fixture (got --backend '$BACKEND')" >&2
  exit 2
fi
if [[ -n "$TODAY" && ! "$TODAY" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
  echo "ERROR: --today must be YYYY-MM-DD (got '$TODAY')" >&2
  exit 2
fi
if ! [[ "$CONCURRENCY" =~ ^[0-9]+$ ]] || [[ "$CONCURRENCY" -lt 1 ]] || [[ "$CONCURRENCY" -gt 32 ]]; then
  echo "ERROR: --concurrency must be an integer 1..32 (got '$CONCURRENCY')" >&2
  exit 2
fi
if ! [[ "$TIMEOUT" =~ ^[0-9]+$ ]] || [[ "$TIMEOUT" -lt 1 ]] || [[ "$TIMEOUT" -gt 120 ]]; then
  echo "ERROR: --timeout must be an integer 1..120 (got '$TIMEOUT')" >&2
  exit 2
fi

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

emit_backend_error() {
  local detail="$1"
  local ts
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [[ -n "$JSON_OUT" ]]; then
    python3 - "$ts" "$detail" "$JSON_OUT" <<'PY'
import json, sys
from pathlib import Path
out_path = Path(sys.argv[3])
out_path.parent.mkdir(parents=True, exist_ok=True)
payload = {
    "generated_at": sys.argv[1],
    "backend": "none",
    "verdict": "probe-error",
    "reason": "no_pqc_tls_backend",
    "error": sys.argv[2],
    "has_upgrade": False,
    "targets_probed": 0,
    "regression_count": 0,
    "probe_error_count": 1,
    "upgrade_count": 0,
    "newly_live_count": 0,
    "informational_count": 0,
    "expired_verify_by_count": 0,
    "expired_verify_by": [],
    "results": [],
}
out_path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
PY
  fi
  echo "pqc-provider-probe verdict: probe-error backend=none reason=no_pqc_tls_backend detail=${detail}"
  exit 2
}

openssl_supports_mlkem() {
  command -v openssl >/dev/null 2>&1 || return 1
  local kem_out=""
  kem_out="$(openssl list -kem-algorithms 2>/dev/null || true)"
  # Capture-then-grep (zero piped grep -q* — satisfies grep-q-pipe-guard and prevents SIGPIPE)
  if grep -qiE '\bX25519MLKEM768\b' <<<"$kem_out"; then
    return 0
  fi
  return 1
}

go_is_ge_125() {
  local bin="$1"
  [[ -x "$bin" ]] || return 1
  local ver=""
  ver="$(env -u GOROOT "$bin" env GOVERSION 2>/dev/null || env -u GOROOT "$bin" version 2>/dev/null || true)"
  if [[ "$ver" =~ go([0-9]+)\.([0-9]+) ]]; then
    local maj="${BASH_REMATCH[1]}"
    local min="${BASH_REMATCH[2]}"
    if (( maj > 1 )) || (( maj == 1 && min >= 25 )); then
      return 0
    fi
  fi
  return 1
}

find_go_bin() {
  local cand=""
  if command -v go >/dev/null 2>&1; then
    cand="$(command -v go)"
    if go_is_ge_125 "$cand"; then
      printf '%s\n' "$cand"
      return 0
    fi
  fi
  local tool_cands=() sorted_cand
  shopt -s nullglob
  tool_cands=(
    /opt/hostedtoolcache/go/1.2[5-9].*/x64/bin/go
    /opt/hostedtoolcache/go/1.2[5-9].*/arm64/bin/go
    /opt/hostedtoolcache/go/1.[3-9][0-9].*/x64/bin/go
    /opt/hostedtoolcache/go/1.[3-9][0-9].*/arm64/bin/go
    /opt/hostedtoolcache/go/2.*/x64/bin/go
    /opt/hostedtoolcache/go/2.*/arm64/bin/go
  )
  shopt -u nullglob
  if [[ "${#tool_cands[@]}" -gt 0 ]]; then
    cand=""
    while IFS= read -r sorted_cand; do
      if [[ -n "$sorted_cand" ]] && go_is_ge_125 "$sorted_cand"; then
        cand="$sorted_cand"
      fi
    done < <(printf '%s\n' "${tool_cands[@]}" | sort -V)
    if [[ -n "$cand" ]]; then
      printf '%s\n' "$cand"
      return 0
    fi
  fi
  return 1
}

build_go_probe() {
  local go_cmd="$1"
  local out_bin="$WORKDIR/tls_probe"
  local cache_env=()
  local def_cache=""
  def_cache="$(env -u GOROOT "$go_cmd" env GOCACHE 2>/dev/null || true)"
  if [[ -z "$def_cache" ]] || ! mkdir -p "$def_cache" 2>/dev/null || [[ ! -w "$def_cache" ]]; then
    cache_env=(GOCACHE="$WORKDIR/gocache")
  fi
  if env -u GOROOT "${cache_env[@]}" CGO_ENABLED=0 GOWORK=off GOTOOLCHAIN=local GO111MODULE=off \
    "$go_cmd" build -o "$out_bin" "$SCRIPT_DIR/lib/pqc_probe/tls_probe.go" 2>"$WORKDIR/go-build.err"; then
    GO_PROBE_BIN="$out_bin"
    return 0
  fi
  return 1
}

RESOLVED_BACKEND=""
GO_PROBE_BIN=""

if [[ "$BACKEND" == "fixture" ]]; then
  RESOLVED_BACKEND="fixture"
elif [[ "$BACKEND" == "openssl" ]]; then
  if openssl_supports_mlkem; then
    RESOLVED_BACKEND="openssl"
  else
    emit_backend_error "openssl lacks X25519MLKEM768 support"
  fi
elif [[ "$BACKEND" == "go" ]]; then
  GO_CMD="$(find_go_bin || true)"
  if [[ -z "$GO_CMD" ]]; then
    emit_backend_error "go >= 1.25 binary not found"
  fi
  if ! build_go_probe "$GO_CMD"; then
    build_err="$(tr '\n' ' ' < "$WORKDIR/go-build.err" | cut -c1-160)"
    emit_backend_error "go build tls_probe.go failed (Go >= 1.25 required): ${build_err}"
  fi
  RESOLVED_BACKEND="go"
else
  # auto: prefer local OpenSSL >= 3.5 with X25519MLKEM768, else compile Go >= 1.25 stdlib tls_probe.go
  if openssl_supports_mlkem; then
    RESOLVED_BACKEND="openssl"
  else
    GO_CMD="$(find_go_bin || true)"
    if [[ -n "$GO_CMD" ]]; then
      if build_go_probe "$GO_CMD"; then
        RESOLVED_BACKEND="go"
      else
        build_err="$(tr '\n' ' ' < "$WORKDIR/go-build.err" | cut -c1-160)"
        emit_backend_error "openssl lacks X25519MLKEM768 and go build failed (Go >= 1.25 required): ${build_err}"
      fi
    else
      emit_backend_error "neither OpenSSL with X25519MLKEM768 nor Go >= 1.25 is available"
    fi
  fi
fi

if [[ "$CHECK_BACKEND" -eq 1 ]]; then
  echo "pqc-provider-probe backend-ok: backend=${RESOLVED_BACKEND}"
  exit 0
fi

if [[ -z "$HOST_TARGET" && ! -f "$LEDGER" ]]; then
  echo "ERROR: ledger file not found: $LEDGER" >&2
  exit 2
fi

EVAL_ARGS=(
  "$SCRIPT_DIR/lib/pqc_probe/evaluate.py"
  --backend "$RESOLVED_BACKEND"
  --concurrency "$CONCURRENCY"
  --timeout "$TIMEOUT"
)
if [[ -n "$HOST_TARGET" ]]; then
  EVAL_ARGS+=(--host "$HOST_TARGET")
else
  EVAL_ARGS+=(--ledger "$LEDGER")
fi
[[ -n "$GO_PROBE_BIN" ]] && EVAL_ARGS+=(--go-bin "$GO_PROBE_BIN")
[[ -n "$FIXTURE_FILE" ]] && EVAL_ARGS+=(--fixture-file "$FIXTURE_FILE")
[[ -n "$JSON_OUT" ]] && EVAL_ARGS+=(--json-out "$JSON_OUT")
[[ -n "$TODAY" ]] && EVAL_ARGS+=(--today "$TODAY")

rc=0
python3 "${EVAL_ARGS[@]}" || rc=$?
exit "$rc"
