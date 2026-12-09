#!/usr/bin/env bash
# Zero-secret TLS 1.3 (X25519MLKEM768) & SSH KEX (SSH_MSG_KEXINIT) post-quantum
# compliance probe against scripts/encryption-posture-ledger.json (ADR-343 / #13768).
#
# Dual TLS backend selection (fail-closed):
#   1. openssl s_client when local OpenSSL advertises MLKEM768 / X25519MLKEM768
#   2. Zero-dep Go >= 1.25 stdlib scripts/lib/pqc_probe/tls_probe.go (GOWORK=off)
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
JSON_OUT=""
BACKEND="auto"
FIXTURE_FILE=""
CONCURRENCY=6
TIMEOUT=10
TODAY=""
CHECK_BACKEND=0

usage() {
  cat >&2 <<'EOF'
Usage: scripts/probe-pqc-compliance.sh [options]
  --ledger <path>          Ledger JSON path (default: scripts/encryption-posture-ledger.json)
  --json-out <path>        Write full JSON report to <path>
  --backend <mode>         auto, openssl, go, or fixture (default: auto)
  --fixture-file <path>    Fixture JSON map (required for --backend fixture)
  --concurrency <1..32>    Concurrent probe workers (default: 6)
  --timeout <1..120>       Per-endpoint timeout in seconds (default: 10)
  --today <YYYY-MM-DD>     Override date for verify_by checks
  --check-backend          Verify ML-KEM-768 backend availability without network calls
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ledger)
      [[ $# -ge 2 ]] || { echo "ERROR: --ledger requires a value" >&2; exit 2; }
      LEDGER="$2"; shift 2 ;;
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
      usage
      exit 2 ;;
  esac
done

case "$BACKEND" in
  auto|openssl|go|fixture) ;;
  *) echo "ERROR: invalid --backend '$BACKEND' (want auto, openssl, go, or fixture)" >&2; exit 2 ;;
esac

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
  echo "pqc-provider-probe verdict: probe-error backend=none reason=no_pqc_tls_backend detail=${detail}" >&2
  exit 2
}

openssl_supports_mlkem() {
  command -v openssl >/dev/null 2>&1 || return 1
  local kem_out=""
  kem_out="$(openssl list -kem-algorithms 2>/dev/null || true)"
  # Capture-then-grep (zero piped grep -q* — satisfies grep-q-pipe-guard and prevents SIGPIPE)
  if grep -qiE 'MLKEM768|X25519MLKEM768' <<<"$kem_out"; then
    return 0
  fi
  return 1
}

find_go_bin() {
  local cand=""
  if command -v go >/dev/null 2>&1; then
    cand="$(command -v go)"
    printf '%s\n' "$cand"
    return 0
  fi
  local tool_cand
  for tool_cand in /opt/hostedtoolcache/go/1.2[5-9].*/x64/bin/go /opt/hostedtoolcache/go/1.[3-9][0-9].*/x64/bin/go; do
    if [[ -x "$tool_cand" ]]; then
      cand="$tool_cand"
    fi
  done
  if [[ -n "$cand" ]]; then
    printf '%s\n' "$cand"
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
    emit_backend_error "openssl lacks MLKEM768/X25519MLKEM768 support"
  fi
elif [[ "$BACKEND" == "go" ]]; then
  GO_CMD="$(find_go_bin || true)"
  if [[ -z "$GO_CMD" ]]; then
    emit_backend_error "go >= 1.25 binary not found"
  fi
  GO_PROBE_BIN="$WORKDIR/tls_probe"
  if ! GOWORK=off "$GO_CMD" build -o "$GO_PROBE_BIN" "$SCRIPT_DIR/lib/pqc_probe/tls_probe.go" 2>"$WORKDIR/go-build.err"; then
    build_err="$(tr '\n' ' ' < "$WORKDIR/go-build.err" | cut -c1-160)"
    emit_backend_error "go build tls_probe.go failed (Go >= 1.25 required): ${build_err}"
  fi
  RESOLVED_BACKEND="go"
else
  # auto: prefer local OpenSSL >= 3.5 with MLKEM768, else compile Go >= 1.25 stdlib tls_probe.go
  if openssl_supports_mlkem; then
    RESOLVED_BACKEND="openssl"
  else
    GO_CMD="$(find_go_bin || true)"
    if [[ -n "$GO_CMD" ]]; then
      GO_PROBE_BIN="$WORKDIR/tls_probe"
      if GOWORK=off "$GO_CMD" build -o "$GO_PROBE_BIN" "$SCRIPT_DIR/lib/pqc_probe/tls_probe.go" 2>"$WORKDIR/go-build.err"; then
        RESOLVED_BACKEND="go"
      else
        build_err="$(tr '\n' ' ' < "$WORKDIR/go-build.err" | cut -c1-160)"
        emit_backend_error "openssl lacks MLKEM768 and go build failed (Go >= 1.25 required): ${build_err}"
      fi
    else
      emit_backend_error "neither OpenSSL with MLKEM768 nor Go >= 1.25 is available"
    fi
  fi
fi

if [[ "$CHECK_BACKEND" -eq 1 ]]; then
  echo "pqc-provider-probe backend-ok: backend=${RESOLVED_BACKEND}"
  exit 0
fi

if [[ ! -f "$LEDGER" ]]; then
  echo "ERROR: ledger file not found: $LEDGER" >&2
  exit 2
fi

EVAL_ARGS=(
  "$SCRIPT_DIR/lib/pqc_probe/evaluate.py"
  --ledger "$LEDGER"
  --backend "$RESOLVED_BACKEND"
  --concurrency "$CONCURRENCY"
  --timeout "$TIMEOUT"
)
[[ -n "$GO_PROBE_BIN" ]] && EVAL_ARGS+=(--go-bin "$GO_PROBE_BIN")
[[ -n "$FIXTURE_FILE" ]] && EVAL_ARGS+=(--fixture-file "$FIXTURE_FILE")
[[ -n "$JSON_OUT" ]] && EVAL_ARGS+=(--json-out "$JSON_OUT")
[[ -n "$TODAY" ]] && EVAL_ARGS+=(--today "$TODAY")

rc=0
python3 "${EVAL_ARGS[@]}" || rc=$?
exit "$rc"
