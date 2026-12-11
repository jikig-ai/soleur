#!/usr/bin/env bash
# Host image/apply coherence preflight (LOAD-BEARING — spec-flow P1-2/P1-4, AC10b).
#
# HOST-AGNOSTIC as of #6575 (2026-07-20). Renamed from web2-recreate-preflight.sh when
# the web-2 dispatch jobs were deleted: the logic never had anything web-2-specific in
# it, only its name and its single call site did. It is RETAINED (not deleted with the
# rest of that surface) because it is named in a procedure an operator can execute
# today — the pinned-image chain in the host_creates HALT.
#
# Runs OFF-HOST, BEFORE the destructive `terraform apply -replace`, to prove the
# pinned `@sha256` image's baked /opt/soleur/host-scripts recompute to the SAME
# combined content-hash that Terraform applied (local.host_scripts_content_hash).
# If they diverge, recreating the host would RE-ABORT at cloud-init stage=verify
# (the `STAGE=verify` block in cloud-init.yml) — the exact ADR-080 stale-image
# trap the hash-verify surfaces. Catching it here means NO destruction happens
# on a doomed boot.
#
# The GOT recompute is BYTE-IDENTICAL to the boot check (the `GOT=$(cd "$SEED"`
# pipeline in cloud-init.yml):
#   find . -type f -exec sha256sum {} + | awk '{print $1}' | LC_ALL=C sort \
#     | tr -d '\n' | sha256sum | awk '{print $1}'
#
# Extracted + standalone (NOT inline workflow YAML) so a pre-merge test can drive
# it with a mismatching fixture and assert a non-zero exit without any prod write.
#
# Inputs (env):
#   PINNED                 REQUIRED. The frozen pinned image ref
#                          `ghcr.io/jikig-ai/soleur-web-platform@sha256:<64hex>`
#                          (resolved ONCE upstream; AC3b TOCTOU — this script does
#                          NOT re-resolve a tag).
#   INFRA_DIR              terraform root for the WANT hash (default: the script's
#                          ../  = apps/web-platform/infra). Used only when
#                          HOST_SCRIPTS_WANT_HASH is unset.
#
# Inputs/seams (env):
#   HOST_SCRIPTS_WANT_HASH   inject the applied hash instead of `terraform
#                              console local.host_scripts_content_hash`. The
#                              production workflows use this because they must
#                              evaluate Terraform under the canonical Doppler
#                              tf-var environment; it is also the test seam.
#                              An operator shell must NOT carry it: the
#                              break-glass line runs `env -u` on it, INFRA_DIR
#                              and HOST_SCRIPTS_SEED_DIR (#13737).
#   HOST_SCRIPTS_SEED_DIR    TEST ONLY. inject an already-extracted host-scripts
#                              dir instead of `docker create` + `docker cp` from
#                              $PINNED.
#
# Provenance (#13737 item 3): the run prints where WANT, INFRA_DIR and GOT came from, so a hash
# left in the operator's shell from an earlier session cannot pass as one this tree computed. The
# break-glass chain runs it with all three inputs unset (`env -u`). Under the HOST_SCRIPTS_SEED_DIR
# seam the verdict line says so and does not license an apply. Each refusal names the WANT/GOT
# source in its own text: the provenance lines go to the log only, and an `::error::` annotation
# reader never sees them. The verdict tail keys on the SEAM flag set where the seed seam is chosen,
# never on the display label.
#
# sha256 of empty content (e3b0c442…b855) is refused on either side: it is what the boot
# recompute prints over an EMPTY host-scripts tree and what a hash over no files evaluates to, so
# two empty sides agreeing proves nothing.
#
# Exit: 0 = coherent (safe to -replace); non-zero = ABORT (do NOT -replace).
set -euo pipefail

die() { echo "::error::host-image-coherence-preflight: $*" >&2; exit 1; }
EMPTY_SHA256=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855

: "${PINNED:?PINNED (pinned @sha256 image ref) is required}"

# 1. Validate the pinned ref shape and extract the digest. Format-validate BEFORE
#    any use (spec-flow P1-2): a moved/garbage tag can never slip through.
DIGEST="${PINNED##*@}"
if [[ "$DIGEST" == "$PINNED" ]]; then
  die "$(printf 'PINNED must be an immutable digest ref (repo@sha256:<64hex>), got %q (no @digest).' "$PINNED")"
fi
if [[ ! "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]]; then
  die "$(printf 'PINNED digest %q is not ^sha256:[0-9a-f]{64}$ — refusing to proceed.' "$DIGEST")"
fi

# 2. WANT = the applied combined content-hash (single source of truth: terraform
#    console local.host_scripts_content_hash — do NOT re-implement the file list
#    in bash, which would drift from server.tf's lockstep-with-Dockerfile list).
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -n "${INFRA_DIR:-}" ]]; then
  printf 'INFRA_DIR source: environment (%q)\n' "$INFRA_DIR"
else
  INFRA_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
  printf 'INFRA_DIR source: default (%q)\n' "$INFRA_DIR"
fi
if [[ -n "${HOST_SCRIPTS_WANT_HASH:-}" ]]; then
  WANT="$HOST_SCRIPTS_WANT_HASH"
  WANT_FROM="environment (HOST_SCRIPTS_WANT_HASH)"
  printf 'WANT source: environment (HOST_SCRIPTS_WANT_HASH=%q)\n' "$WANT"
else
  WANT_FROM="terraform console"
  printf 'WANT source: terraform console local.host_scripts_content_hash in %q\n' "$INFRA_DIR"
  WANT="$(cd "$INFRA_DIR" && terraform console -input=false <<<'local.host_scripts_content_hash' | tr -d '"')" \
    || die "$(printf 'terraform console failed to resolve local.host_scripts_content_hash (WANT from %s in INFRA_DIR %q).' "$WANT_FROM" "$INFRA_DIR")"
fi
# A malformed value is printed through %q only: a raw one could carry a newline, and the text after
# it would reach the runner as a second workflow command line (an injected annotation).
if [[ ! "$WANT" =~ ^[0-9a-f]{64}$ ]]; then
  die "$(printf 'applied hash WANT=%q is not ^[0-9a-f]{64}$ (WANT from %s).' "$WANT" "$WANT_FROM")"
fi
if [[ "$WANT" == "$EMPTY_SHA256" ]]; then
  die "applied hash WANT is the sha256 of empty content (${EMPTY_SHA256}): it was computed over no files, so it proves nothing about the host-scripts (WANT from ${WANT_FROM}). NOT proceeding."
fi

# 3. Extract the pinned image's baked host-scripts. In prod, docker-cp them out of
#    a `docker create` container; in tests, use the injected seed dir.
CLEANUP_DIR=""
SEAM=0
if [[ -n "${HOST_SCRIPTS_SEED_DIR:-}" ]]; then
  SEAM=1
  SEED="$HOST_SCRIPTS_SEED_DIR"
  [[ -d "$SEED" ]] || die "$(printf 'HOST_SCRIPTS_SEED_DIR=%q is not a directory.' "$SEED")"
  GOT_FROM="TEST SEAM HOST_SCRIPTS_SEED_DIR"
  printf 'GOT source: TEST SEAM HOST_SCRIPTS_SEED_DIR (%q)\n' "$SEED"
else
  command -v docker >/dev/null 2>&1 || die "docker not available to extract baked host-scripts."
  GOT_FROM="docker image"
  # %q: only the digest after the last `@` is validated, so a newline in the repo part would otherwise start a second
  # stdout line, which the runner parses as a workflow command. Every other value this script prints is either %q'd,
  # regex-validated (DIGEST, WANT, GOT) or a constant (WANT_FROM, GOT_FROM, EMPTY_SHA256).
  printf 'GOT source: docker image %q\n' "$PINNED"
  SEED="$(mktemp -d)"
  CLEANUP_DIR="$SEED"
  CNAME="host-image-coherence-preflight-seed-$$"
  docker rm -f "$CNAME" >/dev/null 2>&1 || true
  docker create --name "$CNAME" "$PINNED" >/dev/null \
    || { rm -rf "$CLEANUP_DIR"; die "$(printf 'docker create from %q failed.' "$PINNED")"; }
  if ! docker cp "$CNAME:/opt/soleur/host-scripts/." "$SEED/"; then
    docker rm -f "$CNAME" >/dev/null 2>&1 || true
    rm -rf "$CLEANUP_DIR"
    die "$(printf 'docker cp of /opt/soleur/host-scripts from %q failed.' "$PINNED")"
  fi
  docker rm -f "$CNAME" >/dev/null 2>&1 || true
fi

# 4. Recompute GOT — BYTE-IDENTICAL to the cloud-init boot check (the
#    `GOT=$(cd "$SEED"` pipeline in cloud-init.yml).
GOT="$(cd "$SEED" && find . -type f -exec sha256sum {} + | awk '{print $1}' | LC_ALL=C sort | tr -d '\n' | sha256sum | awk '{print $1}')" \
  || { [[ -n "$CLEANUP_DIR" ]] && rm -rf "$CLEANUP_DIR"; die "GOT recompute over the baked host-scripts failed."; }
[[ -n "$CLEANUP_DIR" ]] && rm -rf "$CLEANUP_DIR"

if [[ ! "$GOT" =~ ^[0-9a-f]{64}$ ]]; then
  die "$(printf 'recomputed hash GOT=%q is not ^[0-9a-f]{64}$ (GOT from %s: empty/garbage extraction).' "$GOT" "$GOT_FROM")"
fi
# One message for both GOT sources: GOT_FROM names which one was read, so under the seed seam the
# refusal never blames the pinned image (it was not read).
if [[ "$GOT" == "$EMPTY_SHA256" ]]; then
  die "recomputed hash GOT is the sha256 of empty content (${EMPTY_SHA256}): the host-scripts dir it was computed over holds no files (GOT from ${GOT_FROM}). A host booted on an image with no baked host-scripts aborts at cloud-init stage=verify. NOT proceeding."
fi

# 5. The load-bearing comparison.
if [[ "$GOT" != "$WANT" ]]; then
  die "COHERENCE MISMATCH: the pinned digest ${DIGEST} bakes host-scripts hashing to ${GOT}, but the applied local.host_scripts_content_hash is ${WANT} (WANT from ${WANT_FROM}; GOT from ${GOT_FROM}). Creating or replacing a host on this image would RE-ABORT at cloud-init stage=verify, leaving it dark (runcmd is once-per-instance; no reboot repairs it). The checkout has drifted from the pinned image — either pin an older digest whose baked scripts match this tree, or wait for the image rebuild that matches this commit (web-platform-release.yml rebuilds on every merge to main). NOT proceeding."
fi

if [[ "$SEAM" -eq 1 ]]; then
  VERDICT_TAIL="This is a TEST SEAM result: do NOT apply on it."
else
  VERDICT_TAIL="Safe to -replace."
fi
echo "host-image-coherence-preflight: COHERENT — pinned ${DIGEST} baked host-scripts hash == applied ${WANT} (WANT from ${WANT_FROM}; GOT from ${GOT_FROM}). ${VERDICT_TAIL}"
