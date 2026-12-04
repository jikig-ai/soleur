#!/usr/bin/env bash
# Local-reprovisioning sync (#4177, #4195) — write the CF Access CI-SSH
# service-token credentials into Doppler `prd_terraform`. The canonical
# path is the `Sync CF Access CI-SSH service token to Doppler` step in
# `.github/workflows/apply-web-platform-infra.yml`, which runs post-apply
# on every infra merge and (post-#4195) consumes the in-band-minted
# `secrets.DOPPLER_TOKEN_WRITE` with `read/write` scope on
# `prd_terraform`. The canonical CI path now works end-to-end —
# Use this script only for local reprovisioning after a workstation
# `terraform apply` (or for rotating the token by tainting the
# resource). Idempotent (`doppler secrets set` overwrites in place).
#
# Pre-requisites:
#   - Operator has just run `terraform apply` against apps/web-platform/infra/.
#   - `doppler` CLI is authenticated against the soleur project.
#   - `terraform` CLI is on PATH and pointed at the same R2-backed state.
#
# Run from the worktree root:
#   bash apps/web-platform/infra/scripts/sync-ci-ssh-access-token.sh --apply
# Any other argv prints usage and exits 64 (--help exits 0) before terraform or doppler is
# touched (#13331): a bare invocation must never write to Doppler prd_terraform.
set -euo pipefail

# Refuse under xtrace: the service-token secret is bound to a variable below and -x would print it.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

usage() {
  cat <<'EOF'
usage: sync-ci-ssh-access-token.sh --apply
  Copy the CF Access CI-SSH service-token outputs from terraform state into
  Doppler soleur/prd_terraform (CI_SSH_ACCESS_TOKEN_ID / _SECRET). Run from the worktree root.
  --apply     perform the Doppler write (required; nothing is written without it)
  -h, --help  show this help
EOF
}
if [[ "$#" -eq 1 && ( "$1" == "-h" || "$1" == "--help" ) ]]; then
  usage
  exit 0
fi
if [[ "$#" -ne 1 || "$1" != "--apply" ]]; then
  usage >&2
  exit 64
fi

trap 'unset CLIENT_ID CLIENT_SECRET' EXIT

INFRA_DIR="apps/web-platform/infra"

if [[ ! -d "$INFRA_DIR" ]]; then
  echo "[sync-ci-ssh-access-token] not in soleur worktree root (expected $INFRA_DIR/)" >&2
  exit 1
fi

# `terraform output -raw <name>` exits non-zero when there's no state at
# all, but exits 0 with empty stdout when state exists but the named
# output isn't defined yet (e.g., apply ran with -target= excluding the
# SSH resources). The `-z` guard below catches both cases.
pushd "$INFRA_DIR" >/dev/null
CLIENT_ID=$(terraform output -raw ci_ssh_access_service_token_client_id 2>/dev/null || true)
CLIENT_SECRET=$(terraform output -raw ci_ssh_access_service_token_client_secret 2>/dev/null || true)
popd >/dev/null

if [[ -z "$CLIENT_ID" || -z "$CLIENT_SECRET" ]]; then
  echo "[sync-ci-ssh-access-token] ci_ssh_access_service_token outputs missing or empty." >&2
  echo "  Run \`terraform apply\` against $INFRA_DIR/ first, or trigger" >&2
  echo "  \`gh workflow run apply-web-platform-infra.yml --ref main -F reason=...\`." >&2
  exit 1
fi

# `doppler secrets set` overwrites in-place (idempotent). `--silent` suppresses
# the just-set value echo; `--no-interactive` skips the confirmation prompt.
# stdin write is safer than `--body "$VALUE"` (no argv exposure to `ps aux`).
printf '%s' "$CLIENT_ID" \
  | doppler secrets set CI_SSH_ACCESS_TOKEN_ID --silent --no-interactive -p soleur -c prd_terraform >/dev/null 2>&1

printf '%s' "$CLIENT_SECRET" \
  | doppler secrets set CI_SSH_ACCESS_TOKEN_SECRET --silent --no-interactive -p soleur -c prd_terraform >/dev/null 2>&1

echo "[sync-ci-ssh-access-token] OK — CI_SSH_ACCESS_TOKEN_ID/_SECRET written to doppler prd_terraform."
echo "  Next: re-fire apply-deploy-pipeline-fix.yml so the SSH bridge picks up the new creds:"
echo "    gh workflow run apply-deploy-pipeline-fix.yml --ref main -F reason='post-#4177 CF SSH tunnel bring-up'"
