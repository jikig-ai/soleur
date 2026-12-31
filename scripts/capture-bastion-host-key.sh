#!/usr/bin/env bash
# capture-bastion-host-key.sh --expect-fingerprint <SHA256:...> [--out <pin-file>]   (#12867 J-a, F5, T2; ADR-327)
#
# Writes the committed bastion host-key pin (default apps/web-platform/infra/bastion-ssh-host-key.pub): `#` header lines,
# then exactly one ssh-ed25519 key line. The key is the Terraform-minted tls_private_key.bastion_host_ssh, so it is read
# from Terraform state, not scanned: the bastion has no public inbound, and a scan through the tunnel would be circular.
#
#   1. Refuses under xtrace (-x / SHELLOPTS=xtrace / BASH_XTRACEFD) or TF_LOG* (exit 78) and under CI (CI or
#      GITHUB_ACTIONS set), and refuses when this root's `terraform init` recorded no state backend ("no state backend:
#      run from a session with soleur-infra-privileged/prd and prd_terraform access").
#   2. Scrubs Doppler/bash redirect env vars and fetches the Tier-B R2 state key pair (TF_STATE_AWS_ACCESS_KEY_ID /
#      TF_STATE_AWS_SECRET_ACCESS_KEY from soleur-infra-privileged/prd) via scripts/lib/doppler-read.sh get, then
#      scrubs ambient AWS_*, TF_WORKSPACE, TF_CLI_CONFIG_FILE, TF_CLI_ARGS*, TF_LOG*, BASH_ENV/ENV/PS4, and Doppler
#      override vars in a subshell before passing the Tier-B pair via envp (never argv) into ONE `terraform console`
#      expression, trimspace(tls_private_key.bastion_host_ssh.public_key_openssh), through scripts/lib/doppler-read.sh
#      tf (the R3 pattern). Never `terraform state show`, which prints the whole resource, private half included.
#      Refuses if the answer holds PRIVATE KEY or is not exactly one ssh-ed25519 line; the answer is never echoed.
#   3. Prints the three-way result: ssh-keygen -lf of that key, `terraform output -raw bastion_ssh_host_key_fingerprint`
#      (same wrapper and Tier-B state pair), and --expect-fingerprint (the published value: #12867 comment 7485856633).
#      Refuses unless all three are equal.
#   4. Runs the key through the shared pin writer (.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh), the shape
#      check every CI consumer applies, then writes the pin atomically.
#   5. Prints the next commands: the pin-shape test, then git add + commit.
#
# Run from an operator session that can read soleur-infra-privileged/prd (Tier-B TF_STATE_AWS_*) and prd_terraform,
# after `terraform init` of apps/web-platform/infra.
# Env overrides (tests): DOPPLER_READ (default scripts/lib/doppler-read.sh); TF_DATA_DIR is terraform's own.
#
# Exit: 0 written; 1 refused/failed; 2 usage; 78 refused under xtrace or TF_LOG*.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles live credentials and -x would print them (see #7797)\n' >&2; exit 78 ;;
esac
if [[ "${SHELLOPTS:-}" == *xtrace* || -n "${BASH_XTRACEFD:-}" ]]; then
  printf '[FATAL] refusing to run with xtrace/BASH_XTRACEFD set: this script handles live credentials (see #7797)\n' >&2; exit 78
fi
if [[ -n "${TF_LOG:-}${TF_LOG_CORE:-}${TF_LOG_PROVIDER:-}${TF_LOG_PATH:-}" ]]; then
  printf '[FATAL] refusing to run with TF_LOG* set: terraform trace logs could write state secrets to disk or stderr\n' >&2; exit 78
fi
set -euo pipefail

usage() { echo "usage: $0 --expect-fingerprint <SHA256:...> [--out <pin-file>]" >&2; exit 2; }
# The canonical fixture-dir assertion, byte-equal to plugins/soleur/test/test-helpers.sh
# (fixture-dir-operand-assert.test.sh compares every tracked copy against it). It refuses an
# empty, relative or `..`-bearing --out before the pin file is written.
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
die() { printf 'capture-bastion-host-key: %s\n' "$*" >&2; exit 1; }

if [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
  die "refusing to run under CI (CI/GITHUB_ACTIONS is set): the pin is captured from an operator session, reviewed and committed."
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INFRA="$REPO_ROOT/apps/web-platform/infra"
WRITER="$REPO_ROOT/.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh"
DOPPLER_READ="${DOPPLER_READ:-$REPO_ROOT/scripts/lib/doppler-read.sh}"
OUT="$REPO_ROOT/apps/web-platform/infra/bastion-ssh-host-key.pub"
EXPECT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --expect-fingerprint) [[ $# -ge 2 ]] || usage; EXPECT="$2"; shift 2 ;;
    --out) [[ $# -ge 2 ]] || usage; OUT="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ -n "$EXPECT" ]] || usage
[[ "$EXPECT" =~ ^SHA256:[A-Za-z0-9+/]{43}$ ]] || die "--expect-fingerprint must be a SHA256:<43 base64 characters> fingerprint"
[[ "$OUT" == /* ]] || OUT="$PWD/$OUT"   # a relative --out is relative to the caller's cwd
[[ -r "$WRITER" ]] || die "pin writer not found at $WRITER"
[[ -r "$DOPPLER_READ" ]] || die "doppler-read wrapper not found at $DOPPLER_READ"
command -v ssh-keygen >/dev/null || die "ssh-keygen is required"
command -v jq >/dev/null || die "jq is required"

# ── 1. a state backend must be configured (terraform init records it in <data dir>/terraform.tfstate) ──────────────
DATA_DIR="${TF_DATA_DIR:-.terraform}"
[[ "$DATA_DIR" == /* ]] || DATA_DIR="$INFRA/$DATA_DIR"
jq -e '(.backend.type // "") | type == "string" and length > 0' "$DATA_DIR/terraform.tfstate" >/dev/null 2>&1 \
  || die "no state backend: run from a session with soleur-infra-privileged/prd and prd_terraform access (terraform init of apps/web-platform/infra, with its backend)"

WORK="$(mktemp -d)"
OUT_TMP=""
# OUT_TMP sits beside the pin (outside WORK) so the final mv is a same-filesystem rename; a failed cp leaves it behind
# unless the trap removes it too (fix round 2: a stray .pin.* is not gitignored and could be committed).
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"; [[ -n "$OUT_TMP" ]] && rm -f -- "$OUT_TMP"' EXIT

# ── 2. Tier-B state pair + one console expression; neither credential nor key is echoed or placed on argv ──────
run_get() {
  (
    unset BASH_ENV ENV BASH_XTRACEFD PS4 \
          DOPPLER_API_HOST DOPPLER_VERIFY_TLS DOPPLER_NO_VERIFY_TLS DOPPLER_TOKEN_FILE
    exec bash "$DOPPLER_READ" get soleur-infra-privileged prd "$1"
  )
}
aws_id="$(run_get TF_STATE_AWS_ACCESS_KEY_ID 2>/dev/null)" \
  || die "Tier-B state key read failed (soleur-infra-privileged/prd TF_STATE_AWS_ACCESS_KEY_ID)"
aws_secret="$(run_get TF_STATE_AWS_SECRET_ACCESS_KEY 2>/dev/null)" \
  || die "Tier-B state secret read failed (soleur-infra-privileged/prd TF_STATE_AWS_SECRET_ACCESS_KEY)"
[[ -n "$aws_id" && -n "$aws_secret" ]] || die "Tier-B state pair read empty (soleur-infra-privileged/prd)"

run_tf() {
  (
    unset AWS_SESSION_TOKEN AWS_PROFILE AWS_DEFAULT_PROFILE \
          AWS_ENDPOINT_URL AWS_ENDPOINT_URL_S3 AWS_SHARED_CREDENTIALS_FILE AWS_CONFIG_FILE \
          AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN AWS_CONTAINER_CREDENTIALS_RELATIVE_URI \
          AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_CA_BUNDLE \
          TF_WORKSPACE TF_CLI_CONFIG_FILE \
          BASH_ENV ENV BASH_XTRACEFD PS4 \
          DOPPLER_API_HOST DOPPLER_VERIFY_TLS DOPPLER_NO_VERIFY_TLS DOPPLER_TOKEN_FILE
    for _v in $(compgen -v TF_CLI_ARGS 2>/dev/null || true) $(compgen -v TF_LOG 2>/dev/null || true); do
      unset "$_v"
    done
    AWS_ACCESS_KEY_ID="$aws_id" AWS_SECRET_ACCESS_KEY="$aws_secret" \
      exec bash "$DOPPLER_READ" tf "$@"
  )
}

rc=0
ANSWER="$(run_tf console <<<'trimspace(tls_private_key.bastion_host_ssh.public_key_openssh)' 2>/dev/null)" || rc=$?
[[ "$rc" -eq 0 ]] || die "console read failed (rc $rc, from doppler or terraform)"
[[ "$ANSWER" != *"PRIVATE KEY"* ]] || die "the console answer holds PRIVATE KEY; refusing (nothing is printed or written)"
lines="$(printf '%s\n' "$ANSWER" | awk 'NF' | wc -l | tr -d ' ')"
KEY="$(printf '%s\n' "$ANSWER" | awk 'NF' | sed -E 's/^"(.*)"$/\1/')"
if [[ "$lines" -ne 1 || "$KEY" != "ssh-ed25519 "* || "$KEY" == *$'\n'* ]]; then
  die "the console answer is not exactly one ssh-ed25519 line ($lines non-empty lines)"
fi

# ── 3. three-way fingerprint ──────────────────────────────────────────────────────────────────────────────────────
printf '%s\n' "$KEY" > "$WORK/candidate.pub"
FP_KEYGEN="$(ssh-keygen -lf "$WORK/candidate.pub" 2>/dev/null | awk '{ print $2 }')" || FP_KEYGEN=""
rc=0
FP_TF="$(run_tf output -raw bastion_ssh_host_key_fingerprint 2>/dev/null)" || rc=$?
[[ "$rc" -eq 0 ]] || FP_TF=""
echo "bastion host key fingerprint, three ways:"
echo "  ssh-keygen -lf:                      ${FP_KEYGEN:-<none>}"
echo "  terraform output (Terraform state): ${FP_TF:-<none>}"
echo "  --expect-fingerprint:               $EXPECT"
if [[ -z "$FP_KEYGEN" || "$FP_KEYGEN" != "$FP_TF" || "$FP_KEYGEN" != "$EXPECT" ]]; then
  die "the fingerprints differ; nothing written. Check that the state and the published value name the same bastion key."
fi

# ── 4. the shared pin writer, then an atomic write ───────────────────────────────────────────────────────────────
bash "$WRITER" bastion "$WORK/candidate.pub" "$WORK/kh" >/dev/null \
  || die "the key does not pass the pin writer's shape check"
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
{
  echo "# soleur-bastion SSH host-key pin (#12867 J-a, F5; ADR-327). ED25519: the Terraform-minted key"
  echo "# (bastion.tf tls_private_key.bastion_host_ssh), which a bastion replace does not rotate."
  echo "# Read by the hcloud_server.bastion precondition (it must equal the Terraform key) and, from J-b, by the"
  echo "# bridge's ssh_config generator as the jump hop's pin."
  echo "# capture method: scripts/capture-bastion-host-key.sh reads tls_private_key.bastion_host_ssh.public_key_openssh with one"
  echo "#   terraform console expression (never state show), cross-checks ssh-keygen -lf against terraform output"
  echo "#   bastion_ssh_host_key_fingerprint and --expect-fingerprint, and writes the key line below."
  echo "# fingerprint source: #12867 comment 7485856633 (replace run 47843776211, 2026-12-07T14:51Z)."
  echo "# captured: $NOW by scripts/capture-bastion-host-key.sh (three-way fingerprint check passed)."
  printf '%s\n' "$KEY"
} > "$WORK/pin"
assert_fixture_dir "$OUT"
mkdir -p "$(dirname "$OUT")"
OUT_TMP="$(mktemp "$(dirname "$OUT")/.pin.XXXXXX")"   # no predictable $$-suffixed write target
assert_fixture_dir "$WORK"
assert_fixture_dir "$OUT_TMP"
# Two statements, not an && list: under set -e a failing non-final member of an && list does not stop the script
# (review 2026-12-08, P3-b), which would then print "wrote" for a pin it never wrote.
cp "$WORK/pin" "$OUT_TMP"
mv -f "$OUT_TMP" "$OUT"

# ── 5. next commands ─────────────────────────────────────────────────────────────────────────────────────────────
echo "wrote $OUT"
echo "Next, from the repository root:"
echo "  bash apps/web-platform/infra/bastion-ssh-host-key.test.sh"
echo "  git add apps/web-platform/infra/bastion-ssh-host-key.pub && git commit"
