#!/bin/bash
# Stage-0 bundled S2 Phase B + S0 (Arm A vs. Arm B) disposable Hetzner cpx32 bootstrap (Ref #9844, #9859).
#
# Zero SSH, zero production credentials, zero GitHub PATs (clones public jikig-ai/soleur at exact pinned
# repo_commit_sha), zero piped-shell installs. Emits compact secret-free SOLEUR_STAGE0_CPX32 JSON checkpoints directly
# to pinned Better Stack Logs (s2457081) via curl -K - stdin, shreds user-data/scripts, and powers off.
#
# Rendered by Terraform templatefile(): shell variable braces are written $${...}.
set -uo pipefail
case "$-" in
  *x*)
    printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
    exit 78
    ;;
esac
export LC_ALL=C
umask 077

unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME HOSTALIASES LOCALDOMAIN RES_OPTIONS TAR_OPTIONS
unset HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy

BS_URL='${betterstack_ingest_url}'
BS_TOKEN='${betterstack_logs_token}'
HOST_LABEL='${host_name}'
RUN_ID='${run_id}'
REPO_SHA='${repo_commit_sha}'
readonly BS_URL_PINNED="https://s2457081.eu-fsn-3.betterstackdata.com/"
readonly REPO_URL="https://github.com/jikig-ai/soleur.git"
readonly WORK_ROOT="/var/lib/soleur-stage0"
readonly REPO_DIR="$${WORK_ROOT}/repo"
readonly REPORT_FILE="$${WORK_ROOT}/report.json"
readonly REPORT_SHA_FILE="$${WORK_ROOT}/report.sha256"

cleanup() {
  local mode="$${1:-exit}"
  for _f in /var/lib/cloud/instances/*/user-data* /var/lib/cloud/instances/*/scripts/* /var/lib/cloud/instances/*/obj.pkl /var/lib/cloud/instances/*/cloud-config.txt; do
    [ -f "$${_f}" ] || continue
    if [ "$${mode}" = "startup" ] && [ "$${_f}" -ef "$0" ]; then
      continue
    fi
    shred -u "$${_f}" 2>/dev/null || rm -f "$${_f}"
  done
}
trap 'cleanup exit' EXIT

if [ "$${BS_URL}" != "$${BS_URL_PINNED}" ] || [[ ! "$${HOST_LABEL}" =~ ^soleur-stage0-cpx32-[0-9]{1,20}$ ]]; then
  echo "stage0-cpx32: refusing — ingest URL or host label violates pinned contract" >&2
  exit 1
fi
if [ -z "$${BS_TOKEN}" ] || [[ ! "$${BS_TOKEN}" =~ ^[A-Za-z0-9._~+/=-]+$ ]]; then
  echo "stage0-cpx32: refusing — invalid or empty Better Stack ingest token" >&2
  exit 1
fi
if [[ ! "$${RUN_ID}" =~ ^[0-9]{1,20}$ ]] || [[ ! "$${REPO_SHA}" =~ ^[0-9a-f]{40}$ ]]; then
  echo "stage0-cpx32: refusing — invalid run_id or repo_commit_sha" >&2
  exit 1
fi

emit() {
  local stage="$1" level="$2" detail="$3" payload="" http_code=""
  payload="$(python3 -c 'import json,sys; print(json.dumps({"message": f"SOLEUR_STAGE0_CPX32 run_id={sys.argv[1]} stage={sys.argv[2]} {sys.argv[3]}", "level": sys.argv[4], "host_name": sys.argv[5]}))' "$${RUN_ID}" "$${stage}" "$${detail}" "$${level}" "$${HOST_LABEL}")" || return 1
  http_code="$(curl --disable --noproxy '*' --proto =https --proto-redir =https --connect-timeout 5 -m 15 --retry 3 --retry-delay 2 --retry-all-errors -sS -o /dev/null -w '%%{http_code}' -X POST "$${BS_URL}" \
    -K - \
    -H 'Content-Type: application/json' \
    --data-raw "$${payload}" < <(printf 'header = "Authorization: Bearer %s"\n' "$${BS_TOKEN}"))" || {
      echo "stage0-cpx32: emit stage=$${stage} failed (http=$${http_code:-err})" >&2
      return 1
    }
  case "$${http_code}" in
    2??) return 0 ;;
    *) echo "stage0-cpx32: emit stage=$${stage} unexpected http=$${http_code}" >&2; return 1 ;;
  esac
}

emit_checkpoint_json() {
  local stage="$1" json_file="$2" payload="" http_code=""
  payload="$(python3 - "$${RUN_ID}" "$${stage}" "$${HOST_LABEL}" "$${json_file}" <<'PY'
import json, sys
run_id, stage, host_name, path = sys.argv[1:5]
with open(path, encoding="utf-8") as fh:
    body = json.load(fh)
status = body.get("status") if isinstance(body, dict) else None
allowed = ("ok", "failed") if stage == "summary" else ("ok",)
if status not in allowed:
    raise SystemExit(f"checkpoint {stage} status {status!r} not allowed")
compact = json.dumps(body, separators=(",", ":"), sort_keys=True, ensure_ascii=False)
if len(compact) > 15000:
    raise SystemExit(f"checkpoint {stage} exceeds 15000 bytes ({len(compact)})")
print(json.dumps({
    "message": f"SOLEUR_STAGE0_CPX32 run_id={run_id} stage={stage} status={status} json={compact}",
    "level": "info" if status == "ok" else "error",
    "host_name": host_name,
}))
PY
)" || return 1
  http_code="$(curl --disable --noproxy '*' --proto =https --proto-redir =https --connect-timeout 5 -m 15 --retry 3 --retry-delay 2 --retry-all-errors -sS -o /dev/null -w '%%{http_code}' -X POST "$${BS_URL}" \
    -K - \
    -H 'Content-Type: application/json' \
    --data-raw "$${payload}" < <(printf 'header = "Authorization: Bearer %s"\n' "$${BS_TOKEN}"))" || return 1
  case "$${http_code}" in
    2??) return 0 ;;
    *) return 1 ;;
  esac
}

main() {
cleanup startup
emit start info "status=started repo_sha=$${REPO_SHA}" || true

export DEBIAN_FRONTEND=noninteractive
if ! apt-get -o DPkg::Lock::Timeout=120 update -qq || ! apt-get -o DPkg::Lock::Timeout=120 install -y -qq git curl jq zstd socat nftables ca-certificates uidmap python3 nodejs bubblewrap; then
  emit deps fatal "status=failed reason=apt_install_failed" || true
  exit 1
fi

mkdir -p "$${WORK_ROOT}"
if ! git clone --filter=blob:none --no-checkout "$${REPO_URL}" "$${REPO_DIR}" || \
   ! git -C "$${REPO_DIR}" fetch --depth 1 origin "$${REPO_SHA}" || \
   ! git -C "$${REPO_DIR}" checkout --detach "$${REPO_SHA}"; then
  emit checkout fatal "status=failed reason=git_checkout_failed" || true
  exit 1
fi

ACTUAL_SHA="$(git -C "$${REPO_DIR}" rev-parse HEAD 2>/dev/null || true)"
if [ "$${ACTUAL_SHA}" != "$${REPO_SHA}" ]; then
  emit checkout fatal "status=failed reason=commit_sha_mismatch" || true
  exit 1
fi

RUNNER="$${REPO_DIR}/apps/web-platform/test/s0-cpx32-conformance-spike/run-cpx32-bundled.mjs"
if [ ! -f "$${RUNNER}" ]; then
  emit runner fatal "status=failed reason=runner_missing" || true
  exit 1
fi

STAGE_DIR="$${WORK_ROOT}/stages"
RUNNER_ERR="$${WORK_ROOT}/runner.err"
mkdir -p "$${STAGE_DIR}"
EMITTED_STAGES=""
EMIT_FAILED=0
exec 3< <(node "$${RUNNER}" \
  --work-dir "$${WORK_ROOT}" \
  --stage-dir "$${STAGE_DIR}" \
  --report-out "$${REPORT_FILE}" \
  --report-sha-out "$${REPORT_SHA_FILE}" \
  --stage-events-stdout \
  --run-id "$${RUN_ID}" \
  --repo-sha "$${REPO_SHA}" 2>"$${RUNNER_ERR}")
RUNNER_PID=$!
while IFS=$'\t' read -r _tag _sname _spath <&3; do
  if [ "$${_tag}" != "STAGE_READY" ] || [ ! -f "$${_spath}" ]; then
    continue
  fi
  if emit_checkpoint_json "$${_sname}" "$${_spath}"; then
    EMITTED_STAGES="$${EMITTED_STAGES} $${_sname} "
  else
    emit checkpoint fatal "status=failed reason=emit_stage_failed_$${_sname}" || true
    EMIT_FAILED=1
  fi
done
exec 3<&-
RUNNER_RC=0
wait "$${RUNNER_PID}" || RUNNER_RC=$?
if [ "$${RUNNER_RC}" -ne 0 ] || [ "$${EMIT_FAILED}" -ne 0 ]; then
  _err="$(tail -c 4096 "$${RUNNER_ERR}" 2>/dev/null | tr '\r\n' '  ' || true)"
  _err="$${_err//"$${BS_TOKEN}"/redacted}"
  _err="$(printf '%s' "$${_err}" | tr -cd 'A-Za-z0-9._:=/ -')"
  _tok_clean="$${BS_TOKEN//[+~]/}"
  [ "$${#_tok_clean}" -ge 6 ] && _err="$${_err//"$${_tok_clean}"/redacted}"
  _detail="$(printf '%s' "$${_err}" | tail -c 200)"
  emit benchmark fatal "status=failed reason=bundled_runner_nonzero detail=$${_detail:-none}" || true
  exit 1
fi

for _stage_name in baseline arm_a_s2 s5_nftables s6_parity arm_b_k3s summary; do
  if [[ "$${EMITTED_STAGES}" != *" $${_stage_name} "* ]]; then
    emit checkpoint fatal "status=failed reason=missing_stage_json_$${_stage_name}" || true
    exit 1
  fi
done

REPORT_SHA256="$(tr -d '\r\n' < "$${REPORT_SHA_FILE}" 2>/dev/null || true)"
if [[ ! "$${REPORT_SHA256}" =~ ^[0-9a-f]{64}$ ]]; then
  emit complete fatal "status=failed reason=report_sha256_invalid" || true
  exit 1
fi

if ! emit complete info "status=ok repo_sha=$${REPO_SHA} report_sha256=$${REPORT_SHA256}"; then
  echo "stage0-cpx32: fatal — failed to emit complete marker to Better Stack" >&2
  exit 1
fi

cleanup exit
systemctl poweroff --no-block 2>/dev/null || echo o > /proc/sysrq-trigger
exit 0
}
main "$@"
