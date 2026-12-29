#!/usr/bin/env bash
# Stage 5 (Post-Arm-A) S0 Arm B Installer: Pinned k3s + containerd-shim-runsc-v1 +
# kubernetes-sigs/agent-sandbox + gVisor RuntimeClass (Ref #9859, ADR-355 CTO T3).
#
# Zero piped-shell installs. Every upstream artifact is downloaded directly by pinned URL
# and SHA-256 verified fail-closed BEFORE chmod +x or kubectl apply.
set -euo pipefail

readonly GVISOR_ARCHIVE_URL="https://github.com/gvisor/gvisor/releases/download/release-20261226.0/gvisor-x86_64.tar.zstd"
readonly GVISOR_ARCHIVE_SHA256="951645b124c265c94cd2f4a97b5a9556d6b4701b7b1acab4944f28ca2ac628ab"
readonly RUNSC_SHA256="06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4"
readonly SHIM_SHA256="275897c132031bbd4aa6bee0a098542149eee49eaab2e504971604cda9c1a1bd"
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
  printf 'ARM_B_PINS gvisor=%s runsc=%s shim=%s k3s=%s agent_sandbox=%s\n' \
    "${GVISOR_ARCHIVE_SHA256}" "${RUNSC_SHA256}" "${SHIM_SHA256}" "${K3S_SHA256}" "${AGENT_SANDBOX_SHA256}"
  exit 0
fi

assert_fixture_dir() { case "${1-}" in /*) : ;; *) exit 2 ;; esac; }
assert_fixture_dir "${WORK_DIR}"
mkdir -p "${WORK_DIR}" /usr/local/bin /var/lib/rancher/k3s/agent/etc/containerd

verify_sha256() {
  local expected="$1" file="$2"
  printf '%s  %s\n' "${expected}" "${file}" | sha256sum -c - >/dev/null
}

# 1. Verify pinned gVisor archive + runsc + containerd-shim-runsc-v1
if [[ ! -x /usr/local/bin/containerd-shim-runsc-v1 ]]; then
  curl --disable --proto =https --proto-redir =https -fsSL -o "${WORK_DIR}/gvisor.tar.zstd" "${GVISOR_ARCHIVE_URL}"
  verify_sha256 "${GVISOR_ARCHIVE_SHA256}" "${WORK_DIR}/gvisor.tar.zstd"
  tar --zstd -xf "${WORK_DIR}/gvisor.tar.zstd" -C "${WORK_DIR}"
  verify_sha256 "${RUNSC_SHA256}" "${WORK_DIR}/runsc"
  verify_sha256 "${SHIM_SHA256}" "${WORK_DIR}/containerd-shim-runsc-v1"
  install -m 0755 "${WORK_DIR}/runsc" /usr/local/bin/runsc
  install -m 0755 "${WORK_DIR}/containerd-shim-runsc-v1" /usr/local/bin/containerd-shim-runsc-v1
  assert_fixture_dir "${WORK_DIR}"
  cp -a "${WORK_DIR}/gvisor-bin" /usr/local/bin/gvisor-bin
fi

# 2. Configure containerd runsc runtime with directfs = true
cat > /var/lib/rancher/k3s/agent/etc/containerd/config.toml.tmpl <<'EOF'
{{ template "base" . }}

[plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runsc]
  runtime_type = "io.containerd.runsc.v1"
[plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runsc.options]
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
curl --disable --proto =https --proto-redir =https -fsSL -o "${WORK_DIR}/k3s" "${K3S_URL}"
verify_sha256 "${K3S_SHA256}" "${WORK_DIR}/k3s"
install -m 0755 "${WORK_DIR}/k3s" /usr/local/bin/k3s

# 4. Download & verify pinned agent-sandbox manifest YAML
curl --disable --proto =https --proto-redir =https -fsSL -o "${WORK_DIR}/sandbox-with-extensions.yaml" "${AGENT_SANDBOX_URL}"
verify_sha256 "${AGENT_SANDBOX_SHA256}" "${WORK_DIR}/sandbox-with-extensions.yaml"

# 5. Start k3s single-node server as systemd transient unit (zero SSH, zero traefik)
systemd-run --unit=soleur-stage0-k3s.service --property=Type=notify \
  /usr/local/bin/k3s server --disable=traefik --write-kubeconfig-mode=0600

export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
for _i in $(seq 1 60); do
  NODES_OUT="$(/usr/local/bin/k3s kubectl get nodes 2>/dev/null || true)"
  if [[ "${NODES_OUT}" == *" Ready "* ]]; then
    break
  fi
  sleep 3
done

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
echo "ARM_B_READY runtime_class=gvisor agent_sandbox=v1.0.15"
