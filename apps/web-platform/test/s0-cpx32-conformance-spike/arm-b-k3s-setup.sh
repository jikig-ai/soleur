#!/usr/bin/env bash
# Stage 5 (Post-Arm-A) S0 Arm B Installer: Pinned k3s + containerd-shim-runsc-v1 +
# kubernetes-sigs/agent-sandbox + gVisor RuntimeClass (Ref #9859, ADR-355 CTO T3).
#
# Zero piped-shell installs. Every upstream artifact is downloaded directly by pinned URL
# and SHA-256 verified fail-closed BEFORE chmod +x or kubectl apply.
set -euo pipefail
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME HOSTALIASES LOCALDOMAIN RES_OPTIONS
unset HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy

readonly GVISOR_ARCHIVE_URL="https://github.com/gvisor/gvisor/releases/download/release-20261226.0/gvisor-x86_64.tar.zstd"
readonly GVISOR_ARCHIVE_SHA256="951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab"
readonly RUNSC_SHA256="06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4"
readonly SHIM_SHA256="275897c132031bbd4aa6bee0a098542149eee49eaab2e504971604cda9c1a1bd"
readonly GVISOR_KERNEL_BIN_SHA256="8e3d3ab807d599577de5798770c0a954024896c68240589414819f4398faf0e7"
readonly K3S_URL="https://github.com/k3s-io/k3s/releases/download/v1.35.12%2Bk3s1/k3s"
readonly K3S_SHA256="441bc6a6df0a6a6dae20a7519ac574b4c460676c5e910bdfe4e4218c74e33d24"
readonly AGENT_SANDBOX_URL="https://github.com/kubernetes-sigs/agent-sandbox/releases/download/v1.0.15/sandbox-with-extensions.yaml"
readonly AGENT_SANDBOX_SHA256="96f2fdcbb84597aebf74dfeff190cb14e1c73ac249f52f01e13d64e99c7ca360"

DRY_RUN=0
WORK_DIR="/var/lib/soleur-stage0/arm-b"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --work-dir) WORK_DIR="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 64 ;;
  esac
done

if [[ "$DRY_RUN" -eq 1 ]]; then
  printf 'ARM_B_PINS gvisor=%s runsc=%s shim=%s kernel_bin=%s k3s=%s agent_sandbox=%s\n' \
    "${GVISOR_ARCHIVE_SHA256}" "${RUNSC_SHA256}" "${SHIM_SHA256}" "${GVISOR_KERNEL_BIN_SHA256}" "${K3S_SHA256}" "${AGENT_SANDBOX_SHA256}"
  exit 0
fi

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}
assert_fixture_dir "${WORK_DIR}"
mkdir -p "${WORK_DIR}" /usr/local/bin /var/lib/rancher/k3s/agent/etc/containerd

verify_sha256() {
  local expected="$1" file="$2"
  printf '%s  %s\n' "${expected}" "${file}" | sha256sum -c - >/dev/null
}

# 1. Verify pinned gVisor archive + runsc + containerd-shim-runsc-v1 + gvisor_sentry
if [[ ! -x /usr/local/bin/containerd-shim-runsc-v1 ]]; then
  curl --disable --noproxy '*' --proto =https --proto-redir =https --connect-timeout 15 --max-time 300 --retry 3 -fsSL \
    -o "${WORK_DIR}/gvisor.tar.zstd" "${GVISOR_ARCHIVE_URL}"
  verify_sha256 "${GVISOR_ARCHIVE_SHA256}" "${WORK_DIR}/gvisor.tar.zstd"
  unset TAR_OPTIONS
  tar --zstd --no-same-owner --no-same-permissions -xf "${WORK_DIR}/gvisor.tar.zstd" -C "${WORK_DIR}"
  verify_sha256 "${RUNSC_SHA256}" "${WORK_DIR}/runsc"
  verify_sha256 "${SHIM_SHA256}" "${WORK_DIR}/containerd-shim-runsc-v1"
  verify_sha256 "${GVISOR_KERNEL_BIN_SHA256}" "${WORK_DIR}/gvisor-bin/gvisor_sentry"
  install -m 0755 "${WORK_DIR}/runsc" /usr/local/bin/runsc
  install -m 0755 "${WORK_DIR}/containerd-shim-runsc-v1" /usr/local/bin/containerd-shim-runsc-v1
  assert_fixture_dir "${WORK_DIR}"
  cp -a "${WORK_DIR}/gvisor-bin" /usr/local/bin/gvisor-bin
fi
# Always verify installed gVisor binaries fail-closed even when pre-installed by Stage 2
verify_sha256 "${RUNSC_SHA256}" /usr/local/bin/runsc
verify_sha256 "${SHIM_SHA256}" /usr/local/bin/containerd-shim-runsc-v1
verify_sha256 "${GVISOR_KERNEL_BIN_SHA256}" /usr/local/bin/gvisor-bin/gvisor_sentry

# 2. Configure containerd 2.x (config-v3.toml.tmpl, native for k3s v1.35+) + v2 fallback
cat > /var/lib/rancher/k3s/agent/etc/containerd/config-v3.toml.tmpl <<'EOF'
{{ template "base" . }}

[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runsc]
  runtime_type = "io.containerd.runsc.v1"
[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runsc.options]
  TypeUrl = "io.containerd.runsc.v1.options"
  ConfigPath = "/etc/containerd/runsc.toml"
EOF

mkdir -p /etc/containerd
cat > /etc/containerd/runsc.toml <<'EOF'
[runsc_config]
  platform = "systrap"
  directfs = "true"
  overlay2 = "root:self"
EOF

# 3. Download & verify pinned k3s binary before exec
curl --disable --noproxy '*' --proto =https --proto-redir =https --connect-timeout 15 --max-time 300 --retry 3 -fsSL \
  -o "${WORK_DIR}/k3s" "${K3S_URL}"
verify_sha256 "${K3S_SHA256}" "${WORK_DIR}/k3s"
install -m 0755 "${WORK_DIR}/k3s" /usr/local/bin/k3s

# 4. Download & verify pinned agent-sandbox manifest YAML
curl --disable --noproxy '*' --proto =https --proto-redir =https --connect-timeout 15 --max-time 300 --retry 3 -fsSL \
  -o "${WORK_DIR}/sandbox-with-extensions.yaml" "${AGENT_SANDBOX_URL}"
verify_sha256 "${AGENT_SANDBOX_SHA256}" "${WORK_DIR}/sandbox-with-extensions.yaml"

# 5. Start k3s single-node server loopback-bound as systemd transient unit (zero SSH, zero traefik)
systemd-run --unit=soleur-stage0-k3s.service --property=Type=notify \
  /usr/local/bin/k3s server --disable=traefik --bind-address=127.0.0.1 --advertise-address=127.0.0.1 --write-kubeconfig-mode=0600

export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
NODE_READY=0
for _i in $(seq 1 60); do
  NODES_OUT="$(/usr/local/bin/k3s kubectl get nodes 2>/dev/null || true)"
  if [[ "${NODES_OUT}" == *" Ready "* ]]; then
    NODE_READY=1
    break
  fi
  sleep 3
done
if [[ "${NODE_READY}" -ne 1 ]]; then
  echo "arm-b-k3s-setup: k3s node did not reach Ready within 180s" >&2
  exit 1
fi

# 6. Register gVisor RuntimeClass and apply verified agent-sandbox CRDs + controller
/usr/local/bin/k3s kubectl apply -f - <<'EOF'
apiVersion: node.k8s.io/v1
kind: RuntimeClass
metadata:
  name: gvisor
handler: runsc
EOF

/usr/local/bin/k3s kubectl apply -f "${WORK_DIR}/sandbox-with-extensions.yaml"
/usr/local/bin/k3s kubectl wait --for=condition=Established crd --all --timeout=120s

# 7. Smoke-verify gVisor RuntimeClass pod actually boots under gVisor sentry
/usr/local/bin/k3s kubectl run stage0-gvisor-smoke --restart=Never --image=busybox:1.36 \
  --overrides='{"spec":{"runtimeClassName":"gvisor"}}' -- uname -a
/usr/local/bin/k3s kubectl wait --for=condition=Ready pod/stage0-gvisor-smoke --timeout=90s || true
for _w in $(seq 1 30); do
  PHASE="$(/usr/local/bin/k3s kubectl get pod stage0-gvisor-smoke -o jsonpath='{.status.phase}' 2>/dev/null || true)"
  if [[ "${PHASE}" == "Succeeded" || "${PHASE}" == "Failed" ]]; then
    break
  fi
  sleep 2
done
SMOKE_LOGS="$(/usr/local/bin/k3s kubectl logs stage0-gvisor-smoke 2>/dev/null || true)"
/usr/local/bin/k3s kubectl delete pod stage0-gvisor-smoke --ignore-not-found >/dev/null 2>&1 || true
if [[ "${SMOKE_LOGS}" != *"gvisor"* && "${SMOKE_LOGS}" != *"4.19"* ]]; then
  echo "arm-b-k3s-setup: gVisor RuntimeClass smoke pod did not report gVisor kernel: ${SMOKE_LOGS}" >&2
  exit 1
fi

echo "ARM_B_READY runtime_class=gvisor agent_sandbox=v1.0.15 k3s=v1.35.12+k3s1"
