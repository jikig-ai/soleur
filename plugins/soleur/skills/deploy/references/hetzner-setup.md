# Hetzner VM Setup Guide

First-time setup for deploying containerized applications to a Hetzner Cloud VM.

## Primary Path: Terraform

Always provision infrastructure via Terraform for reproducibility and cloud portability. See existing patterns:

- `apps/web-platform/infra/` — CPX21 server, 20GB volume, HTTP/HTTPS firewall

### Quick Start

```bash
cd apps/<app>/infra
terraform init
# Interactive shell: enter the token at the prompt (it stays off the argument list and out of shell history).
# An agent or CI run has no terminal: export TF_VAR_hcloud_token from its secret store before this block (the guard keeps it).
if [ -z "${TF_VAR_hcloud_token:-}" ]; then printf 'Hetzner API token: ' >&2; read -rs TF_VAR_hcloud_token && echo >&2 && export TF_VAR_hcloud_token; fi
terraform apply -var='admin_ips=["<your-ip>/32"]'
unset TF_VAR_hcloud_token
```

Terraform handles: server creation, SSH key upload, volume attachment, firewall rules, and cloud-init (Docker install, volume mount, container start, SSH hardening).

### Post-Terraform Steps

1. Create `.env` with app secrets
2. SCP `.env` to `root@<server-ip>:/mnt/data/.env`
3. Authenticate Docker with GHCR on the server (see below)
4. Restart container: `ssh root@<ip> "docker restart <container>"`

## Manual Steps (only when Terraform doesn't cover them)

### Authenticate with GHCR

Create a GitHub Personal Access Token (classic) with `read:packages` scope, then log in on the server:

```bash
echo "<ghcr-token>" | docker login ghcr.io -u <github-username> --password-stdin
```

Pipe the token via stdin — do not pass it as a command-line argument.

### SSH Key Setup

On the local machine, generate a deploy key and copy it to the server:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/deploy_key -N ""
ssh-copy-id -i ~/.ssh/deploy_key.pub root@<server-ip>
```

Verify passwordless access:

```bash
ssh -o BatchMode=yes -i ~/.ssh/deploy_key root@<server-ip> "echo OK"
```

#### Hybrid Post-Quantum SSH Key Exchange

Prefer hybrid PQ key exchange while preserving classical fallback for legacy or Terraform Go SSH clients:

- **OpenSSH 9.9+/10.0+ (default):** `mlkem768x25519-sha256` (ML-KEM-768 + X25519 hybrid)
- **OpenSSH 9.0–9.8 (e.g., Ubuntu 24.04):** `sntrup761x25519-sha512@openssh.com`
- **Classical compatibility fallback (keep enabled):** `curve25519-sha256`

Inspect the effective client KEX preference before deploying:

```bash
ssh -G <server-ip> | grep -i '^kexalgorithms '
```

### Health Endpoint

Add a `/health` endpoint to the application that returns HTTP 200 when the service is ready. The deploy skill checks this endpoint after deployment.

Set the `DEPLOY_HEALTH_URL` environment variable to enable automated health verification. Prefer HTTPS over a TLS 1.3-capable domain (with hybrid PQC KEX where supported), or loopback HTTP only when probing locally or through an SSH tunnel — avoid unencrypted `http://` over a public IP:

```bash
export DEPLOY_HEALTH_URL="https://<app-domain>/health"
# Local / SSH-tunneled loopback alternative:
# export DEPLOY_HEALTH_URL="http://127.0.0.1:<app-port>/health"
```
