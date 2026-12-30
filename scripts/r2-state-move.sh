#!/usr/bin/env bash
# r2-state-move.sh -- copy-and-proof wrapper for #13199: moves Terraform state objects from the legacy
# Cloudflare account's R2 to the Soleur account's R2 bucket of the same name, proves the copy, probes
# the fence, reads the rollback boundary and deletes a bad copy. The required --group picks the set:
#   privileged (P3): the git-data root-key object in soleur-terraform-state-privileged;
#   shared (P4): the nine root keys of soleur-terraform-state, index 1-9 (CTO P4-1, P4-2, P4-4, P4-20,
#   P4-27), never a tenant key.
#
# Run only in the launch shape that `--help` prints (doppler run --no-fallback, then env -u ... bash
# --noprofile --norc -p). The runbook and the suite (whose header carries the mutation matrix):
#   knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md
#   plugins/soleur/test/r2-state-move.test.sh
#
# Rules this file keeps (each is a Guard 2 row):
#   * credentials reach curl only as one `user = "<id>:<secret>"` line on `-K /dev/fd/N` from a
#     process substitution: never argv, never a file, never stdin (the PUT's stdin is the body);
#   * curl, jq, the hashers, tee, base64 and wc are called by absolute path; the one test seam,
#     R2_STATE_MOVE_TOOLDIR, is honoured only when every credential carries the fixture prefix;
#   * object bytes never sit in a shell variable or a file: they stream through tee into process
#     substitutions whose pids are captured and waited on, and every hash is shape-checked;
#   * every line goes through `say`, which accepts only verdict words and bounded values; a shared
#     key is printed by its index only, and a tenant key is never printed, hashed or read;
#   * nothing is ever written to the legacy host.
# First statement, before `set`: without -p bash imports exported functions (BASH_FUNC_*%%), which
# shadow builtins such as printf and would see the -K credential line (CTO ruling Q-H, 2026-12-13).
# The xtrace refusal shares this first case block, ahead of the -p arm, so that no command runs traced
# before it (lint-shell-trace-credential-refusal Rule A, #7797); `set` adds no x, so one check suffices.
# shellcheck disable=SC2317  # the expansion after exit 78 runs only if an imported function shadows exit (R-8)
case "$-" in
  *x*) builtin printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
  *p*) ;;
  *) builtin printf '[FATAL] run only in the launch shape --help prints (/usr/bin/bash --noprofile --norc -p)\n' >&2; exit 78; : "${!:?refusal bypassed}" ;;
esac
# Each `exit 78` is followed by `: "${!:?...}"`: if an imported function shadows exit, that expansion
# ends the shell. `$!` stays unset until a background job or a process substitution starts, and no
# environment entry can set it, unlike a named variable; `$((1/0))` only aborts the enclosing compound
# command (R-8, measured). Every `exit 78` runs before the first process substitution; the pattern
# cannot extend into die(), which runs after them.
# Residual (CTO ruling R-8, 2026-12-13): an exported SHELLOPTS=privileged sets p in $- while bash still
# imports exported functions. The documented launch runs env -u SHELLOPTS; that shape is deliberate.
set -euo pipefail
if [[ -n "${BASH_XTRACEFD+x}" ]]; then
  printf '[FATAL] refusing to run with BASH_XTRACEFD set: this script handles a live credential (see #7797)\n' >&2
  exit 78
  # shellcheck disable=SC2317  # the expansion after exit 78 runs only if an imported function shadows exit (R-8)
  : "${!:?refusal bypassed}"
fi
# The bash floor: date_check reads EPOCHSECONDS (5.0) and stream_read waits on process-substitution
# pids (4.4). Below 5 the run would stop on an opaque "unbound variable", so it refuses by name here,
# before any of those constructs runs. BASH_VERSINFO is readonly, so no environment entry can raise it.
if ((BASH_VERSINFO[0] < 5)); then
  printf '[FATAL] refusing to run under bash %s: this script needs bash >= 5.0 (EPOCHSECONDS, wait on a process-substitution pid)\n' "${BASH_VERSION:-unknown}" >&2
  exit 78
  # shellcheck disable=SC2317  # the expansion after exit 78 runs only if an imported function shadows exit (R-8)
  : "${!:?refusal bypassed}"
fi
ulimit -c 0
export TZ=UTC0

# --- constants -------------------------------------------------------------------------------------
readonly SOLEUR_HOST="https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com"
readonly LEGACY_HOST="https://4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage.com"
# The privileged group (P3), unchanged in meaning.
readonly PRIVILEGED_BUCKET="soleur-terraform-state-privileged"
readonly PRIVILEGED_KEY="web-platform/git-data-root-key/terraform.tfstate"
readonly VALIDATOR_ADDRESS="tls_private_key.git_data_root"
# The shared group (P4). Its constants are reached only through the --group dispatch below. Guard 3 in
# the suite reads these literals: the backend keys on SHARED_BUCKET must equal SHARED_COPY_KEYS plus
# SHARED_NATIVE_KEYS, in both directions.
readonly SHARED_BUCKET="soleur-terraform-state"
# The copy set, index 1-9 in this order.
readonly -a SHARED_COPY_KEYS=(
  "web-platform/terraform.tfstate"
  "web-platform/sentry/terraform.tfstate"
  "web-platform/lb-staging/terraform.tfstate"
  "web-platform/rung2-rehearsal/terraform.tfstate"
  "web-platform/inngest-provision-rehearsal/terraform.tfstate"
  "github/terraform.tfstate"
  "rundevoo-run/terraform.tfstate"
  "cla-evidence/terraform.tfstate"
  "keyward/terraform.tfstate"
)
# One validator pin per index, same order: populated TYPE.NAME, a resource with no count or for_each in
# that root's .tf files, which the state must hold as exactly one instance; or empty, resources == [].
# No two indices share a populated pin, so a body swap between two populated indices is refused; the
# empty indices are interchangeable to the validator, which reads resources only (CTO P4-4 accepts the
# empty class; CTO DIG-1: outputs are printed, not validated, and step 0 reads them). The comment names the file.
# Re-pinned at P2 (2026-12-14T09:47Z Tier-A inventory, resource addresses read from main): indices 3, 4
# and 5 hold resources == [] (empty); index 8 then held the two cloudflare_api_token resources, not the bucket.
# Re-pinned at P6 (2026-12-21 Tier-A terraform state list of apps/cla-evidence/infra: the bucket and
# null_resource.cla_evidence_object_lock; the two cloudflare_api_token.cla_evidence_* resources were forgotten by
# apps/cla-evidence/infra/removed-legacy-tokens.tf). The pre-P6 legacy copy no longer validates at index 8.
readonly -a SHARED_VALIDATORS=(
  "populated hcloud_network.private"                            # 1 apps/web-platform/infra/network.tf
  "populated sentry_cron_monitor.scheduled_terraform_drift"     # 2 apps/web-platform/infra/sentry/cron-monitors.tf
  "empty"                                                       # 3 apps/web-platform/infra/lb-staging/, P2: resources == []
  "empty"                                                       # 4 apps/web-platform/infra/rung2-rehearsal/, P2: resources == []
  "empty"                                                       # 5 apps/web-platform/infra/inngest-provision-rehearsal/, P2: resources == []
  "populated github_repository_ruleset.ci_required"             # 6 infra/github/ruleset-ci-required.tf
  "populated cloudflare_zone.rundevoo_run"                      # 7 infra/rundevoo-run/zone.tf
  "populated cloudflare_r2_bucket.cla_evidence"                 # 8 apps/cla-evidence/infra/bucket.tf
  "populated cloudflare_account_token.keyward_watch"            # 9 apps/keyward/infra/tokens.tf
)
# Listed on the legacy side, never copied; index 10.
readonly -a SHARED_EXCLUDED_KEYS=(
  "telegram-bridge/terraform.tfstate"
)
# Ruled by CTO agent, 2026-12-14 (P4-27): keys born on the Soleur host, already in SHARED_BUCKET there.
# Never read, written or deleted; the Soleur-side checks treat them as absent. Index 11+.
readonly -a SHARED_NATIVE_KEYS=(
  "factory-orchestrator/terraform.tfstate"
  "stage0-cpx32-conformance/terraform.tfstate"
  "web-platform/cf-sandbox-trial/terraform.tfstate"
  "web1-luks-rehearsal/terraform.tfstate"
)
# Any listed key under this prefix stops inventory and copy-and-prove before any body is read (CTO
# P4-20). The broad prefix is matched, not the generators' slug shape, so a malformed tenant key cannot
# fall into unknown.
readonly SHARED_TENANT_PREFIX="tenants/"
# The personal-data scan (CTO P4-24): email-shaped strings whose domain is not one of these, or a
# subdomain of one, are counted in process; no match is ever printed. The operator domains, plus
# github.com (git@github.com clone URLs) and sentry.io (the key@host part of a Sentry DSN).
# dmarc.postmarkapp.com: the DMARC aggregate-report (rua) mailbox in cloudflare_record.dmarc, a vendor
# system address; added by the CLO ruling of 2026-12-14 (P2 pii index=1 count=1, disposition (a)).
readonly PII_ALLOW_DOMAINS="soleur.ai jikigai.com jikig.ai github.com sentry.io dmarc.postmarkapp.com"
readonly PII_EMAIL_RE='[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
# Every credential name either group reads; all are removed from the environment after the read.
readonly -a CRED_NAMES=(
  GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY
  TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY
  AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
  R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY
)
readonly SIGV4_SCOPE="aws:amz:auto:s3"
readonly FIXTURE_PREFIX="FXSYN"
readonly POLL_STEP_SECONDS=15
readonly POLL_CAP_MAX=300
readonly CLOCK_SKEW_MAX=300
readonly UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
readonly CRED_RE='^[A-Za-z0-9]{16,256}$'
readonly PREFIX_RE='^[A-Za-z0-9]{8}$'

T_CURL=/usr/bin/curl
T_JQ=/usr/bin/jq
T_SHA256SUM=/usr/bin/sha256sum
T_MD5SUM=/usr/bin/md5sum
T_TEE=/usr/bin/tee
T_BASE64=/usr/bin/base64
T_WC=/usr/bin/wc
POLL_SLEEP_SECONDS="$POLL_STEP_SECONDS"
# The object being read and its validator pin. Set here (never inherited from the environment) and
# changed only by the group dispatch and set_slot.
OBJ_KEY="" IDX="" V_CLASS="any" V_TYPE="" V_NAME="" MANIFEST=""

# --- output ----------------------------------------------------------------------------------------
SAY_WORDS=" loaded listing ok empty validated put sha256 lineage serial equal differ unchanged"
SAY_WORDS+=" copied verified open refused STILL-OPEN UNEXPECTED-REFUSED error before-boundary after-boundary"
SAY_WORDS+=" unknown deleted delete-allowed absent"
SAY_WORDS+=" inventory pii manifest UNEXPECTED-OPEN "
SAY_REASONS=" usage misfit credential-missing key-prefix test-seam legacy-listing destination-not-empty"
SAY_REASONS+=" malformed-listing hash-shape transfer size etag state validator clock control"
SAY_REASONS+=" destination-changed not-newer equal-sha256 lineage-differs destination-newer state-unreadable"
SAY_REASONS+=" delete-incomplete date-unreadable destination-invalid"
SAY_REASONS+=" unknown-key tenant-present "
readonly SAY_WORDS SAY_REASONS

# say <word>...: the only way this script prints. Every word is a verdict word or key=value with a
# bounded value class; anything else stops the run, so no credential, object byte, key name or
# response body can reach stdout through a formatting slip.
say() {
  local w k v ts
  local -a words
  read -r -a words <<<"$*"
  for w in "${words[@]}"; do
    if [[ "$w" != *=* ]]; then
      [[ "$SAY_WORDS" == *" $w "* ]] || say_refuse
      continue
    fi
    k="${w%%=*}"
    v="${w#*=}"
    case "$k" in
      code) [[ "$v" =~ ^[0-9]{3}$ ]] || say_refuse ;;
      r2code) [[ "$v" =~ ^[A-Za-z]{1,64}$ ]] || say_refuse ;;
      sha256 | manifest) [[ "$v" =~ ^[0-9a-f]{64}$ ]] || say_refuse ;;
      etag) [[ "$v" =~ ^[0-9a-f]{32}(-[0-9]{1,5})?$ ]] || say_refuse ;;
      serial | bytes) [[ "$v" =~ ^[0-9]{1,15}$ ]] || say_refuse ;;
      lineage) [[ "$v" =~ $UUID_RE ]] || say_refuse ;;
      key_prefix | new_key_prefix | legacy_read_prefix) [[ "$v" =~ $PREFIX_RE ]] || say_refuse ;;
      side) [[ "$v" == soleur || "$v" == legacy ]] || say_refuse ;;
      reason) [[ "$SAY_REASONS" == *" $v "* ]] || say_refuse ;;
      index) [[ "$v" =~ ^[0-9]{1,3}$ ]] || say_refuse ;;
      count) [[ "$v" =~ ^[0-9]{1,6}$ ]] || say_refuse ;;
      instances | outputs) [[ "$v" =~ ^[0-9]{1,9}$ ]] || say_refuse ;;
      group) [[ "$v" == privileged || "$v" == shared ]] || say_refuse ;;
      key_class) [[ "$v" == root || "$v" == excluded || "$v" == native ]] || say_refuse ;;
      *) say_refuse ;;
    esac
  done
  printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
  printf '%s %s\n' "$ts" "${words[*]}"
}
say_refuse() { printf 'SOLEUR_OUTPUT_REFUSED\n' >&2; exit 2; }
die() { say "$@"; exit 2; }
usage_error() { die "error reason=usage"; }

read -r -d '' HELP_TEXT <<'HELP' || true
r2-state-move.sh -- copy-and-proof wrapper for #13199, legacy account 4d5ba6f096b2686fbdd404167dd4e125
to Soleur account 66d4f93f7397f196544e9fe84c3557c2. Every mode takes --group, with no default:
  --group privileged (P3): bucket soleur-terraform-state-privileged, the git-data root-key object;
  --group shared (P4): bucket soleur-terraform-state, the nine root keys as index 1-9 (copy set),
    the excluded telegram-bridge key as index 10, the native factory-orchestrator key as index 11.
    Keys are printed by index only. A key under tenants/ stops inventory and copy-and-prove with
    refused reason=tenant-present count=<n> before any body is read.

Run every mode in exactly the launch shape below, from the repository root. Doppler's --no-fallback
keeps an encrypted snapshot of the pairs off disk; env -u drops the variables bash reads at startup.
<old_key_prefix>, <new_key_prefix>, <..._prefix>, <hex>, <n>, <s>, <l> and <id> are values printed by
earlier steps, never credentials. Runbook: knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md

== privileged group (P3) ==
MODE | CONFIG | EXACT COMMAND | EXPECTED OUTPUT

key-prefixes | prd_r2_move_13199 (no request)
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh key-prefixes --group privileged
  -> new_key_prefix=<8> legacy_read_prefix=<8>: two different prefixes; the first is <new_key_prefix>.

probe-legacy (control, before the copy) | prd
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group privileged --expect open --reject-key-prefix <new_key_prefix>
  -> loaded key_prefix=<old_key_prefix>, then open. Signed HEAD with -o /dev/null; never a GET.

copy-and-prove | prd_r2_move_13199
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh copy-and-prove --group privileged --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix>
  -> sha256 equal, lineage equal, serial equal, listing unchanged side=legacy, listing equal side=soleur,
     copied sha256=<hex> serial=<n> lineage=<id> new_key_prefix=<8> etag=<soleur etag>. On refused,
     error code=412 or exit 2: run verify (the validated line, if printed, carries the receipt sha256).

probe-legacy (after the revoke) | prd
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group privileged --expect refused --expect-key-prefix <old_key_prefix> --poll 300
  -> refused (401/403, R2 Date within 300 s). STILL-OPEN (exit 1): run once more; a dashboard look is
     diagnostic only, and only refused advances.
     error code=403 reason=clock: fix the workstation clock and re-run. reason=date-unreadable: R2 sent no
     readable Date header (or curl is older than 7.84); do not treat it as refused.

verify | prd_r2_move_13199
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh verify --group privileged --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex>
  -> sha256 equal, lineage equal, serial equal, listing equal side=legacy, listing equal side=soleur,
     verified sha256=<hex> serial=<n> lineage=<id> etag=<soleur etag>. No write request. On differ (exit 1): delete-destination, then copy-and-prove again.

delete-destination | prd_r2_move_13199 (only while it holds both pairs)
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh delete-destination --group privileged --reject-key-prefix <old_key_prefix> --expect-key-prefix <new_key_prefix>
  -> delete-allowed reason=equal-sha256|not-newer|destination-invalid, listing empty side=soleur, deleted;
     or absent, listing empty side=soleur (no object: nothing deleted, exit 0). Deletes the Soleur object
     only when its bytes equal a fresh legacy GET, or the legacy state holds the key and the destination
     is not newer (same lineage, serial not greater) or is not a valid state; the destination ETag must
     be unchanged. Otherwise refused (exit 2), e.g. reason=validator, destination-newer, lineage-differs.

probe-legacy (after the prd overwrite) | prd
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group privileged --expect refused --expect-key-prefix <new_key_prefix> --positive-control soleur
  -> refused: the new pair cannot reach the legacy account and the same pair HEADs the Soleur object (200).

state-meta (Soleur side) | prd
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID,GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh state-meta --group privileged --side soleur --expect-key-prefix <new_key_prefix> --receipt-sha256 <hex> --receipt-serial <n> --receipt-lineage <id>
  -> before-boundary etag=<etag> (SHA-256 equals the receipt; the ETag must equal the recorded Soleur
     ETag) or after-boundary serial=<n> (same lineage, higher serial); unknown (exit 1) goes to a CTO ruling.
  The legacy side (rollback reads while the old pair is live) is the same command with --side legacy
  and --expect-key-prefix <old_key_prefix>.

== shared group (P4) ==
Configs: BRANCH = soleur-infra-privileged/prd_r2_move_13199 (TF_STATE_AWS_* = mint (a), plus the
R2_MOVE_13199_LEGACY_READ_* pair = mint (b)); PRD = soleur-infra-privileged/prd (TF_STATE_AWS_*);
TIER-A = soleur/prd_terraform (AWS_*, taken with --pair tier-a). Every shared line other than
key-prefixes starts with loaded key_prefix=<8> group=shared.

inventory (P2 and step 0) | TIER-A, read-only: one listing, then one GET per root and excluded object
  doppler run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh inventory --group shared --pair tier-a --side legacy
  -> per object: pii index=<n> count=<c>, then inventory index=<n> key_class=root|excluded bytes=<b>
     etag=<e> serial=<s> lineage=<l> instances=<i> outputs=<o>. Exit 0 only when the listing is exactly the copy
     set plus the excluded key, every body is a state matching its index pin and every pii count is 0.
     Exit 1 on refused reason=tenant-present count=<n> or reason=unknown-key count=<n> (both before any
     GET), refused reason=legacy-listing (truncated), absent index=<n>, refused reason=state|validator
     index=<n>, or a non-zero pii count. --side soleur (PRD or TIER-A) also prints the native key as
     inventory index=11 key_class=native without reading it; absent is informational on that side.

probe-legacy (step 0 controls) | PRD, then TIER-A (HEAD of index 1)
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group shared --expect open --reject-key-prefix <new_tfs_prefix>
  doppler run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group shared --pair tier-a --expect open --reject-key-prefix <new_tfs_prefix>
  -> loaded key_prefix=<old_tfs_prefix> (or <old_tia_prefix>) group=shared, then open. Before mint (a)
     no <new_tfs_prefix> exists yet: pass any 8 characters that are not the loaded prefix.

key-prefixes (step 1) | BRANCH (no request)
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh key-prefixes --group shared --reject-key-prefix <old_tfs_prefix>
  -> new_key_prefix=<new_tfs_prefix> legacy_read_prefix=<legacy_read_prefix>; error reason=key-prefix
     when the new prefix equals <old_tfs_prefix> (D5).

copy-and-prove (step 2) | BRANCH
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh copy-and-prove --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix>
  -> listing ok side=legacy count=10, listing empty side=soleur (only native keys), then per index:
     validated index=<n> ..., put index=<n> code=200, sha256|lineage|serial equal index=<n>; then
     listing unchanged side=legacy, listing equal side=soleur, one copied index=<n> sha256=<hex>
     serial=<s> lineage=<l> etag=<etag> instances=<i> per index, and copied count=9 manifest=<hex>.
     Preconditions (no PUT): refused reason=tenant-present count=<n>, reason=legacy-listing,
     reason=destination-not-empty. The loop stops at the first failure and sends no further PUT; a
     partial copy is never resumed: delete-destination, then one fresh copy.

probe-legacy (step 3, after the revoke) | PRD, then TIER-A
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group shared --expect refused --expect-key-prefix <old_tfs_prefix> --poll 300
  doppler run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group shared --pair tier-a --expect refused --expect-key-prefix <old_tia_prefix> --poll 300
  -> refused, as in the privileged group; STILL-OPEN exits 1.

verify (step 4) | BRANCH
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh verify --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix> --receipt-manifest <hex>
  -> sha256|lineage|serial equal index=<n> for every index, manifest equal (both sides recompute the
     receipt), listing unchanged side=legacy, listing unchanged side=soleur (copy-set keys only; native
     keys ignored), verified count=9 manifest=<hex>. No write request. Any differ exits 1. A Soleur
     object that reads 404 prints sha256 differ absent side=soleur index=<n> (a measured differ, CTO
     P4-29; any other read failure still exits 2).

delete-destination | BRANCH (only while it holds both pairs)
  doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh delete-destination --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix>
  -> every copy-set index is decided first (the privileged rules, per index; a refusal sends no
     DELETE at all), then per index delete-allowed index=<n> reason=<r> and deleted index=<n>, or
     absent index=<n>; then listing empty side=soleur (only native keys remain) and deleted count=<n>.
     Never a DELETE for a key outside the copy set.

key-prefixes (step 5) | TIER-A (no request)
  doppler run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh key-prefixes --group shared --pair tier-a --reject-key-prefix <old_tia_prefix>
  -> new_key_prefix=<new_tia_prefix>.

probe-legacy (step 6) | PRD, then TIER-A
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group shared --expect refused --expect-key-prefix <new_tfs_prefix> --positive-control soleur
  doppler run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-legacy --group shared --pair tier-a --expect refused --expect-key-prefix <new_tia_prefix> --positive-control soleur
  -> refused (the positive control HEADs index 1 on the Soleur host).

state-meta (step 6, rollback reads) | PRD, once per index <n> with that index's receipt values
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh state-meta --group shared --side soleur --object <n> --expect-key-prefix <new_tfs_prefix> --receipt-sha256 <hex> --receipt-serial <s> --receipt-lineage <l>
  -> before-boundary index=<n> etag=<etag>, after-boundary index=<n> serial=<s>, or unknown index=<n> (exit 1).

probe-scope (step 6, scope probe) | PRD, then TIER-A
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-scope --group shared --expect-key-prefix <new_tfs_prefix>
  doppler run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh probe-scope --group shared --pair tier-a --expect-key-prefix <new_tia_prefix>
  -> refused: a signed listing of soleur-terraform-state-privileged on the Soleur host is refused
     (401/403, Date within 300 s) and a listing of soleur-terraform-state answers 200. UNEXPECTED-OPEN
     (exit 1) when the privileged listing answers 200; error code=<c> reason=control side=soleur when
     the positive control fails. No write request.

Flags: --expect-key-prefix <8> binds the loaded main pair's key id; --reject-key-prefix <8> refuses it.
copy-and-prove, verify and delete-destination take both; probe-legacy takes exactly one; state-meta and
probe-scope take --expect-key-prefix; inventory takes either or none; shared key-prefixes takes an
optional --reject-key-prefix. --poll <1-300> only with --expect refused (one HEAD every 15 s up to the
cap). --positive-control soleur only with --expect refused. --object <1-9> and --receipt-manifest
<hex> belong to the shared group; --receipt-sha256 on verify to the privileged group.
--pair tier-a (shared only) is accepted by probe-legacy, inventory, key-prefixes and probe-scope.

Config fit: copy-and-prove, verify, delete-destination and key-prefixes without --pair need the
R2_MOVE_13199_LEGACY_READ_* pair present, with a key id prefix different from the main pair's;
probe-legacy, state-meta, inventory, probe-scope and key-prefixes --pair tier-a need it absent. A
misfit (also --pair where it is not accepted) exits 2 with error reason=misfit before any request.

Exit codes: 0 pass; 1 differ, STILL-OPEN, UNEXPECTED-REFUSED, UNEXPECTED-OPEN, unknown or an inventory
refusal; 2 error, refused, usage, misfit or SOLEUR_CREDENTIAL_REFUSED; 78 xtrace, BASH_XTRACEFD or a
refused test seam. Never paste raw output into #13199: build comments from the matched fields only.
HELP

# --- arguments -------------------------------------------------------------------------------------
MODE="${1:-}"
case "$MODE" in
  -h | --help | help) printf '%s\n' "$HELP_TEXT"; exit 0 ;;
  key-prefixes | copy-and-prove | verify | probe-legacy | state-meta | delete-destination | inventory | probe-scope) shift ;;
  *) usage_error ;;
esac

A_EXPECT_PREFIX="" A_REJECT_PREFIX="" A_PROBE="" A_POLL="" A_CONTROL="" A_SIDE=""
A_RECEIPT_SHA="" A_RECEIPT_SERIAL="" A_RECEIPT_LINEAGE="" A_RECEIPT_MANIFEST=""
A_GROUP="" A_PAIR="" A_OBJECT=""
declare -A GIVEN=()
while (($#)); do
  flag="$1"
  case "$flag" in
    --expect-key-prefix | --reject-key-prefix | --expect | --poll | --positive-control | --side | \
      --receipt-sha256 | --receipt-serial | --receipt-lineage | --receipt-manifest | --group | --pair | --object) ;;
    *) usage_error ;;
  esac
  (($# >= 2)) || usage_error
  [[ -z "${GIVEN[$flag]:-}" ]] || usage_error
  GIVEN[$flag]=1
  value="$2"
  shift 2
  case "$flag" in
    --expect-key-prefix) [[ "$value" =~ $PREFIX_RE ]] || usage_error; A_EXPECT_PREFIX="$value" ;;
    --reject-key-prefix) [[ "$value" =~ $PREFIX_RE ]] || usage_error; A_REJECT_PREFIX="$value" ;;
    --expect) [[ "$value" == open || "$value" == refused ]] || usage_error; A_PROBE="$value" ;;
    --poll)
      if [[ ! "$value" =~ ^[1-9][0-9]{0,2}$ ]] || ((10#$value > POLL_CAP_MAX)); then usage_error; fi
      A_POLL="$value" ;;
    --positive-control) [[ "$value" == soleur ]] || usage_error; A_CONTROL="$value" ;;
    --side) [[ "$value" == soleur || "$value" == legacy ]] || usage_error; A_SIDE="$value" ;;
    --receipt-sha256) [[ "$value" =~ ^[0-9a-f]{64}$ ]] || usage_error; A_RECEIPT_SHA="$value" ;;
    --receipt-serial) [[ "$value" =~ ^[0-9]{1,15}$ ]] || usage_error; A_RECEIPT_SERIAL="$value" ;;
    --receipt-lineage) [[ "$value" =~ $UUID_RE ]] || usage_error; A_RECEIPT_LINEAGE="$value" ;;
    --receipt-manifest) [[ "$value" =~ ^[0-9a-f]{64}$ ]] || usage_error; A_RECEIPT_MANIFEST="$value" ;;
    --group) [[ "$value" == privileged || "$value" == shared ]] || usage_error; A_GROUP="$value" ;;
    --pair) [[ "$value" == tier-a ]] || usage_error; A_PAIR="$value" ;;
    --object) [[ "$value" =~ ^[1-9][0-9]{0,2}$ ]] || usage_error; A_OBJECT="$value" ;;
  esac
done
unset flag value

# only_flags <flag>...: the flags given are exactly a subset of these (plus --group and --pair, whose
# fit is decided below).
only_flags() {
  local f allowed=" --group --pair $* "
  for f in "${!GIVEN[@]}"; do [[ "$allowed" == *" $f "* ]] || usage_error; done
}
need_flags() {
  local f
  for f in "$@"; do [[ -n "${GIVEN[$f]:-}" ]] || usage_error; done
}
probe_flags() {
  only_flags --expect --expect-key-prefix --reject-key-prefix --poll --positive-control
  need_flags --expect
  # Exactly one prefix flag on a probe.
  [[ -n "$A_EXPECT_PREFIX" || -n "$A_REJECT_PREFIX" ]] || usage_error
  [[ -z "$A_EXPECT_PREFIX" || -z "$A_REJECT_PREFIX" ]] || usage_error
  if [[ "$A_PROBE" != refused ]]; then
    [[ -z "$A_POLL" && -z "$A_CONTROL" ]] || usage_error
  fi
}

# --- the group dispatch: the one place a group's bucket, key set and pair names come from -----------
case "$A_GROUP" in
  privileged)
    G_BUCKET="$PRIVILEGED_BUCKET"
    G_MAIN_ID_NAME="GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID"
    G_MAIN_SECRET_NAME="GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY"
    OBJ_KEY="$PRIVILEGED_KEY"
    case "$MODE" in
      key-prefixes) only_flags ;;
      copy-and-prove | delete-destination)
        only_flags --expect-key-prefix --reject-key-prefix
        need_flags --expect-key-prefix --reject-key-prefix ;;
      verify)
        only_flags --expect-key-prefix --reject-key-prefix --receipt-sha256
        need_flags --expect-key-prefix --reject-key-prefix --receipt-sha256 ;;
      probe-legacy) probe_flags ;;
      state-meta)
        only_flags --side --expect-key-prefix --receipt-sha256 --receipt-serial --receipt-lineage
        need_flags --side --expect-key-prefix --receipt-sha256 --receipt-serial --receipt-lineage ;;
      *) usage_error ;;
    esac
    [[ -z "$A_PAIR" ]] || die "error reason=misfit" ;;
  shared)
    G_BUCKET="$SHARED_BUCKET"
    if [[ "$A_PAIR" == tier-a ]]; then
      G_MAIN_ID_NAME="AWS_ACCESS_KEY_ID"
      G_MAIN_SECRET_NAME="AWS_SECRET_ACCESS_KEY"
    else
      G_MAIN_ID_NAME="TF_STATE_AWS_ACCESS_KEY_ID"
      G_MAIN_SECRET_NAME="TF_STATE_AWS_SECRET_ACCESS_KEY"
    fi
    # The probes HEAD index 1.
    OBJ_KEY="${SHARED_COPY_KEYS[0]}"
    case "$MODE" in
      key-prefixes) only_flags --reject-key-prefix ;;
      copy-and-prove | delete-destination)
        only_flags --expect-key-prefix --reject-key-prefix
        need_flags --expect-key-prefix --reject-key-prefix ;;
      verify)
        only_flags --expect-key-prefix --reject-key-prefix --receipt-manifest
        need_flags --expect-key-prefix --reject-key-prefix --receipt-manifest ;;
      probe-legacy) probe_flags ;;
      state-meta)
        only_flags --side --object --expect-key-prefix --receipt-sha256 --receipt-serial --receipt-lineage
        need_flags --side --object --expect-key-prefix --receipt-sha256 --receipt-serial --receipt-lineage
        ((10#$A_OBJECT <= ${#SHARED_COPY_KEYS[@]})) || usage_error ;;
      inventory)
        only_flags --side --expect-key-prefix --reject-key-prefix
        need_flags --side ;;
      probe-scope)
        only_flags --expect-key-prefix
        need_flags --expect-key-prefix ;;
    esac
    if [[ -n "$A_PAIR" ]]; then
      case "$MODE" in
        key-prefixes | probe-legacy | inventory | probe-scope) ;;
        *) die "error reason=misfit" ;;
      esac
    fi
    ((${#SHARED_VALIDATORS[@]} == ${#SHARED_COPY_KEYS[@]})) || die "error reason=validator" ;;
  *) usage_error ;;
esac
readonly G_BUCKET G_MAIN_ID_NAME G_MAIN_SECRET_NAME

# --- credentials -----------------------------------------------------------------------------------
# Read into shell variables, then removed from the exported environment, so tee, jq and the hashers
# never inherit them and curl receives them only through its -K channel.
MAIN_ID="${!G_MAIN_ID_NAME:-}"
MAIN_SECRET="${!G_MAIN_SECRET_NAME:-}"
READ_PRESENT=0
if [[ -n "${R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID+x}" || -n "${R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY+x}" ]]; then
  READ_PRESENT=1
fi
READ_ID="${R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID:-}"
READ_SECRET="${R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY:-}"
for cred_name in "${CRED_NAMES[@]}"; do
  export -n "${cred_name?}" 2>/dev/null || true
  unset "$cred_name"
done
unset cred_name

[[ -n "$MAIN_ID" && -n "$MAIN_SECRET" ]] || die "error reason=credential-missing"
need_read_pair() {
  [[ -n "$READ_ID" && -n "$READ_SECRET" ]] || die "error reason=misfit"
  [[ "${READ_ID:0:8}" != "${MAIN_ID:0:8}" ]] || die "error reason=misfit"
}
case "$MODE" in
  key-prefixes)
    if [[ "$A_PAIR" == tier-a ]]; then
      [[ "$READ_PRESENT" == 0 ]] || die "error reason=misfit"
    else
      need_read_pair
    fi ;;
  copy-and-prove | verify | delete-destination) need_read_pair ;;
  probe-legacy | state-meta | inventory | probe-scope)
    [[ "$READ_PRESENT" == 0 ]] || die "error reason=misfit" ;;
esac
LOADED=("$MAIN_ID" "$MAIN_SECRET")
if [[ "$READ_PRESENT" == 1 ]]; then LOADED+=("$READ_ID" "$READ_SECRET"); fi
# ADR-280's refusal marker, on stderr; the reason is a fixed word, never the value.
for cred in "${LOADED[@]}"; do
  if [[ ! "$cred" =~ $CRED_RE ]]; then
    if [[ "$cred" == *[[:cntrl:]]* ]]; then cred_reason=control_char; else cred_reason=token_shape; fi
    printf 'SOLEUR_CREDENTIAL_REFUSED script=r2-state-move reason=%s\n' "$cred_reason" >&2
    exit 2
  fi
done

# The one test seam. Honoured only when every loaded credential is a synthesized fixture, so a real
# credential never reaches a stub.
if [[ -n "${R2_STATE_MOVE_TOOLDIR+x}" ]]; then
  tooldir="$R2_STATE_MOVE_TOOLDIR"
  for cred in "${LOADED[@]}"; do
    if [[ "$cred" != "$FIXTURE_PREFIX"* ]]; then
      say "error reason=test-seam"
      exit 78
      # shellcheck disable=SC2317  # the expansion after exit 78 runs only if an imported function shadows exit (R-8)
      : "${!:?refusal bypassed}"
    fi
  done
  if [[ "$tooldir" != /* || ! -d "$tooldir" ]]; then
    say "error reason=test-seam"
    exit 78
    # shellcheck disable=SC2317  # the expansion after exit 78 runs only if an imported function shadows exit (R-8)
    : "${!:?refusal bypassed}"
  fi
  T_CURL="$tooldir/curl"
  T_JQ="$tooldir/jq"
  T_SHA256SUM="$tooldir/sha256sum"
  T_MD5SUM="$tooldir/md5sum"
  T_TEE="$tooldir/tee"
  T_BASE64="$tooldir/base64"
  T_WC="$tooldir/wc"
  if [[ "${R2_STATE_MOVE_POLL_INTERVAL:-}" =~ ^(0|[1-9][0-9]{0,2})$ ]]; then
    POLL_SLEEP_SECONDS="$R2_STATE_MOVE_POLL_INTERVAL"
  fi
  unset tooldir
fi
unset cred
readonly T_CURL T_JQ T_SHA256SUM T_MD5SUM T_TEE T_BASE64 T_WC POLL_SLEEP_SECONDS

if [[ "$MODE" == key-prefixes ]]; then
  # D5: the new pair's prefix must differ from the one it replaces.
  if [[ -n "$A_REJECT_PREFIX" && "${MAIN_ID:0:8}" == "$A_REJECT_PREFIX" ]]; then die "error reason=key-prefix"; fi
  if [[ "$A_PAIR" == tier-a ]]; then
    say "new_key_prefix=${MAIN_ID:0:8}"
  else
    say "new_key_prefix=${MAIN_ID:0:8} legacy_read_prefix=${READ_ID:0:8}"
  fi
  exit 0
fi

# Key-prefix binding: printed, then checked, before any request.
if [[ "$A_GROUP" == shared ]]; then
  say "loaded key_prefix=${MAIN_ID:0:8} group=shared"
else
  say "loaded key_prefix=${MAIN_ID:0:8}"
fi
if [[ -n "$A_EXPECT_PREFIX" && "${MAIN_ID:0:8}" != "$A_EXPECT_PREFIX" ]]; then die "error reason=key-prefix"; fi
if [[ -n "$A_REJECT_PREFIX" && "${MAIN_ID:0:8}" == "$A_REJECT_PREFIX" ]]; then die "error reason=key-prefix"; fi

# --- requests --------------------------------------------------------------------------------------
host_of() { if [[ "$1" == soleur ]]; then printf '%s' "$SOLEUR_HOST"; else printf '%s' "$LEGACY_HOST"; fi; }
object_url() { printf '%s/%s/%s' "$(host_of "$1")" "$G_BUCKET" "$OBJ_KEY"; }

# set_slot <index> <key> <pin>: the object the next read, write or delete names, and the validator pin
# its body is checked against ("populated TYPE.NAME", "empty" or "any"). IDX is the " index=<n>" suffix
# every shared-group line about that object carries; it stays empty in the privileged group.
set_slot() {
  local addr=""
  IDX=" index=$1"
  OBJ_KEY="$2"
  V_CLASS="${3%% *}"
  [[ "$3" == *" "* ]] && addr="${3#* }"
  V_TYPE="${addr%%.*}"
  V_NAME="${addr#*.}"
}
set_index() { set_slot "$1" "${SHARED_COPY_KEYS[$1 - 1]}" "${SHARED_VALIDATORS[$1 - 1]}"; }

# classify_key <key>: sets K_CLASS (tenant, root, excluded, native or unknown) and K_INDEX (1-9 roots,
# then the excluded keys, then the native keys).
classify_key() {
  local k="$1" j n_copy=${#SHARED_COPY_KEYS[@]} n_excl=${#SHARED_EXCLUDED_KEYS[@]}
  K_CLASS=unknown K_INDEX=""
  if [[ "$k" == "$SHARED_TENANT_PREFIX"* ]]; then K_CLASS=tenant; return 0; fi
  for ((j = 0; j < n_copy; j++)); do
    if [[ "$k" == "${SHARED_COPY_KEYS[j]}" ]]; then K_CLASS=root; K_INDEX=$((j + 1)); return 0; fi
  done
  for ((j = 0; j < n_excl; j++)); do
    if [[ "$k" == "${SHARED_EXCLUDED_KEYS[j]}" ]]; then K_CLASS=excluded; K_INDEX=$((n_copy + j + 1)); return 0; fi
  done
  for ((j = 0; j < ${#SHARED_NATIVE_KEYS[@]}; j++)); do
    if [[ "$k" == "${SHARED_NATIVE_KEYS[j]}" ]]; then K_CLASS=native; K_INDEX=$((n_copy + n_excl + j + 1)); return 0; fi
  done
}
# tenant_count: the number of keys in the last listing under the tenant prefix (names never printed).
tenant_count() {
  local k n=0
  for k in "${L_KEYS[@]}"; do [[ "$k" == "$SHARED_TENANT_PREFIX"* ]] && n=$((n + 1)); done
  printf '%s' "$n"
}

# r2_curl <id> <secret> <curl args>: the only curl call site. The pair goes on its own -K channel
# from a process substitution; env -i leaves curl nothing but PATH; --disable is first.
r2_curl() {
  local id="$1" secret="$2"
  shift 2
  /usr/bin/env -i PATH=/usr/bin:/bin "$T_CURL" --disable --proto =https --globoff --connect-timeout 10 --max-time 60 --noproxy '*' --aws-sigv4 "$SIGV4_SCOPE" -s \
    -K <(printf 'user = "%s:%s"\n' "$id" "$secret") "$@"
}

# The validator runs inside jq's try: a jq type error prints a prefix of the offending value, so
# errors are caught and stderr is discarded. It prints one line built only from checked shapes.
# shellcheck disable=SC2016  # $uuid, $vt, $vn, $l, $s and $v are jq variables, not shell ones
readonly JQ_VALIDATOR='try (
  if length != 1 or (.[0] | type) != "object" then "invalid"
  else .[0]
    | (if (.lineage | type) == "string" and (.lineage | test($uuid)) then .lineage else "bad" end) as $l
    | (if (.serial | type) == "number" and .serial >= 0 and .serial == (.serial | floor) and .serial < 1000000000000000
       then (.serial | tostring) else "bad" end) as $s
    | [.resources[] | select(.mode == "managed" and .type == $vt and .name == $vn and (has("module") | not))] as $r
    | (if ($r | length) == 1 and (($r[0].instances | length) == 1)
          and (($r[0].instances[0].attributes.private_key_pem | type) == "string")
       then "present" else "absent" end) as $v
    | "ok \($l) \($s) \($v)"
  end
) catch "invalid"'
# The shared group's generic validator (CTO P4-4): version 4, a string terraform_version, an array
# resources and an object outputs (any miss is "invalid", refused reason=state); the same lineage and
# serial checks; the index pin ($vc any, empty or populated $vt.$vn with exactly one instance and no
# index_key); the instance count terraform state list would print; the output count (printed only, never
# validated: an empty pin checks resources alone, CTO DIG-1, so step 0 reads outputs=0 on indices 3-5);
# and the personal-data count
# (email-shaped strings in any value or object key whose lowercased domain is not on the allowlist;
# only the count leaves jq).
# shellcheck disable=SC2016  # $uuid, $vc, $vt, $vn, $email, $allow and the rest are jq variables
readonly JQ_SHARED_VALIDATOR='try (
  if length != 1 or (.[0] | type) != "object" or (.[0].resources | type) != "array"
     or .[0].version != 4 or (.[0].terraform_version | type) != "string" or (.[0].outputs | type) != "object"
  then "invalid"
  else .[0] as $d
    | (if ($d.lineage | type) == "string" and ($d.lineage | test($uuid)) then $d.lineage else "bad" end) as $l
    | (if ($d.serial | type) == "number" and $d.serial >= 0 and $d.serial == ($d.serial | floor) and $d.serial < 1000000000000000
       then ($d.serial | tostring) else "bad" end) as $s
    | (if $vc == "any" then "present"
       elif $vc == "empty" then (if ($d.resources | length) == 0 then "present" else "absent" end)
       else ([$d.resources[] | select(.mode == "managed" and .type == $vt and .name == $vn and (has("module") | not))] as $r
         | if ($r | length) == 1 and ($r[0].instances | type) == "array" and ($r[0].instances | length) == 1
              and ($r[0].instances[0] | type) == "object" and ($r[0].instances[0] | has("index_key") | not)
           then "present" else "absent" end)
       end) as $v
    | ([$d.resources[] | (.instances // []) | length] | add // 0) as $i
    | ($d.outputs | length) as $o
    | ($allow | split(" ")) as $al
    | ([$d | (.. | strings), (.. | objects | keys[])]
       | map(scan($email) | ascii_downcase | split("@") | .[-1])
       | map(. as $dom | select(($al | any(. as $a | $dom == $a or ($dom | endswith("." + $a)))) | not))
       | length) as $p
    | "ok \($l) \($s) \($v) \($i) \($p) \($o)"
  end
) catch "invalid"'

hash_line() {
  local label="$1" tool="$2" h rc=0
  h="$("$tool")" || rc=$?
  printf '%s %s %s\n' "$label" "$rc" "${h%% *}"
}
count_line() {
  local n rc=0
  n="$("$T_WC" -c)" || rc=$?
  printf 'bytes %s %s\n' "$rc" "${n//[[:space:]]/}"
}
validate_line() {
  local out rc=0
  if [[ "$A_GROUP" == shared ]]; then
    out="$("$T_JQ" -r -s --arg uuid "$UUID_RE" --arg vc "$V_CLASS" --arg vt "$V_TYPE" --arg vn "$V_NAME" \
      --arg email "$PII_EMAIL_RE" --arg allow "$PII_ALLOW_DOMAINS" "$JQ_SHARED_VALIDATOR" 2>/dev/null)" || rc=$?
  else
    out="$("$T_JQ" -r -s --arg uuid "$UUID_RE" --arg vt "${VALIDATOR_ADDRESS%%.*}" --arg vn "${VALIDATOR_ADDRESS#*.}" "$JQ_VALIDATOR" 2>/dev/null)" || rc=$?
  fi
  [[ "$out" != *$'\n'* ]] || out="invalid"
  printf 'state %s %s\n' "$rc" "$out"
}

# stream_read <id> <secret> <url>: one GET whose bytes go straight into tee and from there into MD5,
# SHA-256, a byte count and the validator, each a process substitution whose pid is waited on.
# Prints labelled result lines only; run it inside a command substitution.
stream_read() {
  local id="$1" secret="$2" url="$3" w rc=0
  local f_md5 f_sha f_wc f_jq f_tee p_md5 p_sha p_wc p_jq p_tee tee_rc=0
  exec {f_md5}> >(hash_line md5 "$T_MD5SUM"); p_md5=$!
  exec {f_sha}> >(hash_line sha256 "$T_SHA256SUM"); p_sha=$!
  exec {f_wc}> >(count_line); p_wc=$!
  exec {f_jq}> >(validate_line); p_jq=$!
  exec {f_tee}> >("$T_TEE" "/dev/fd/$f_md5" "/dev/fd/$f_sha" "/dev/fd/$f_wc" "/dev/fd/$f_jq" >/dev/null); p_tee=$!
  w="$(r2_curl "$id" "$secret" --fail -o "/dev/fd/$f_tee" -w '%{http_code}|%header{etag}' "$url")" || rc=$?
  exec {f_tee}>&- {f_jq}>&- {f_wc}>&- {f_sha}>&- {f_md5}>&-
  # tee's status is reported: a tee killed by SIGPIPE (an early-exiting reader) leaves well-shaped
  # hashes of a truncated stream, so read_object refuses anything but 0.
  wait "$p_tee" || tee_rc=$?
  wait "$p_jq" || true
  wait "$p_wc" || true
  wait "$p_sha" || true
  wait "$p_md5" || true
  printf 'tee %s\n' "$tee_rc"
  printf 'curl %s %s\n' "$rc" "$w"
}

strip_etag() {
  local e="${1//&quot;/}"
  e="${e//\"/}"
  printf '%s' "$e"
}

# read_object <side> <id> <secret> [allow-404]: reads OBJ_KEY; sets O_MD5 O_SHA O_BYTES O_STATE
# O_LINEAGE O_SERIAL O_VALIDATOR O_ETAG (and, in the shared group, O_INSTANCES O_PII O_OUTPUTS). Anything but a
# complete 200 with well-shaped hashes exits 2, except that a caller passing allow-404 gets
# O_STATE=absent back for a clean 404 (delete-destination, ruling R-4; and shared verify's Soleur
# read, where a clean 404 is a measured miss, review finding D4).
# O_STATE is ok, invalid (the validator ran and said it is not a state: jq rc 0, or jq's input parse
# error rc 5 with no output; jq >= 1.7) or unreadable (any other jq outcome, including rc 2, a usage
# error, or no state line; rulings R-5, S-2).
read_object() {
  local side="$1" allow404="${4:-}" res rc=0 line code="000" etag="" curl_rc="" tee_rc="" f1 f2 f3
  local -a lines
  res="$(stream_read "$2" "$3" "$(object_url "$side")")" || rc=$?
  O_MD5="" O_SHA="" O_BYTES="" O_STATE="unreadable" O_LINEAGE="" O_SERIAL="" O_VALIDATOR="" O_ETAG=""
  O_INSTANCES="" O_PII="" O_OUTPUTS=""
  mapfile -t lines < <(printf '%s\n' "$res")
  for line in "${lines[@]}"; do
    read -r f1 f2 f3 _ <<<"$line"
    case "$f1" in
      md5) [[ "$f2" == 0 ]] && O_MD5="${f3:-}" ;;
      sha256) [[ "$f2" == 0 ]] && O_SHA="${f3:-}" ;;
      bytes) [[ "$f2" == 0 ]] && O_BYTES="${f3:-}" ;;
      tee) tee_rc="$f2" ;;
      curl)
        curl_rc="$f2"
        code="${f3%%|*}"
        etag="${f3#*|}" ;;
      state)
        if [[ "$f2" == 0 ]]; then
          O_STATE="invalid"
          if [[ "$line" =~ ^state\ 0\ ok\ ([0-9a-f-]{36})\ ([0-9]{1,15})\ (present|absent)(\ ([0-9]{1,9})\ ([0-9]{1,9})\ ([0-9]{1,9}))?$ ]]; then
            O_LINEAGE="${BASH_REMATCH[1]}"
            O_SERIAL="${BASH_REMATCH[2]}"
            O_VALIDATOR="${BASH_REMATCH[3]}"
            O_INSTANCES="${BASH_REMATCH[5]}"
            O_PII="${BASH_REMATCH[6]}"
            O_OUTPUTS="${BASH_REMATCH[7]}"
            if [[ "$O_LINEAGE" =~ $UUID_RE ]] && [[ "$A_GROUP" == privileged || -n "$O_INSTANCES" ]]; then O_STATE=ok; fi
          fi
        elif [[ "$f2" == 5 && -z "${f3:-}" ]]; then
          O_STATE="invalid"
        fi ;;
    esac
  done
  [[ "$code" =~ ^[0-9]{3}$ ]] || code="000"
  [[ "$rc" == 0 ]] || die "error code=$code reason=transfer side=$side$IDX"
  if [[ "$code" == 404 && "$allow404" == allow-404 && "$tee_rc" == 0 ]]; then O_STATE="absent"; return 0; fi
  if [[ "$code" != 200 ]]; then die "error code=$code side=$side$IDX"; fi
  [[ "$curl_rc" == 0 && "$tee_rc" == 0 ]] || die "error code=$code reason=transfer side=$side$IDX"
  if [[ ! "$O_MD5" =~ ^[0-9a-f]{32}$ || ! "$O_SHA" =~ ^[0-9a-f]{64}$ || ! "$O_BYTES" =~ ^[0-9]{1,15}$ ]]; then
    die "error reason=hash-shape side=$side$IDX"
  fi
  O_ETAG="$(strip_etag "$etag")"
}

# list_bucket <side> <id> <secret>: sets L_COUNT L_TRUNC L_KEYS L_SIZES L_ETAGS. The listing is not
# object bytes; a non-200 body is dropped except a bounded <Code>, because it can carry the full id.
list_bucket() {
  local side="$1" out rc=0 code body r2code=""
  out="$(r2_curl "$2" "$3" -o - -w '\n%{http_code}' "$(host_of "$side")/$G_BUCKET?list-type=2")" || rc=$?
  code="${out##*$'\n'}"
  body="${out%$'\n'*}"
  [[ "$code" =~ ^[0-9]{3}$ ]] || code="000"
  if [[ "$rc" != 0 || "$code" != 200 ]]; then
    if [[ "$body" =~ \<Code\>([A-Za-z]{1,64})\</Code\> ]]; then r2code=" r2code=${BASH_REMATCH[1]}"; fi
    die "error code=$code${r2code} side=$side"
  fi
  parse_listing "$body" || die "error code=200 reason=malformed-listing side=$side"
}

parse_listing() {
  local xml="$1" rest blk
  L_COUNT="" L_TRUNC="" L_KEYS=() L_SIZES=() L_ETAGS=()
  [[ "$xml" == *"<ListBucketResult"* && "$xml" == *"</ListBucketResult>" ]] || return 1
  [[ "$xml" =~ \<KeyCount\>([0-9]{1,6})\</KeyCount\> ]] || return 1
  L_COUNT="${BASH_REMATCH[1]}"
  [[ "$xml" =~ \<IsTruncated\>(true|false)\</IsTruncated\> ]] || return 1
  L_TRUNC="${BASH_REMATCH[1]}"
  rest="$xml"
  while [[ "$rest" == *"<Contents>"* ]]; do
    rest="${rest#*<Contents>}"
    [[ "$rest" == *"</Contents>"* ]] || return 1
    blk="${rest%%</Contents>*}"
    rest="${rest#*</Contents>}"
    [[ "$blk" =~ \<Key\>([^\<]{1,1024})\</Key\> ]] || return 1
    L_KEYS+=("${BASH_REMATCH[1]}")
    [[ "$blk" =~ \<Size\>([0-9]{1,15})\</Size\> ]] || return 1
    L_SIZES+=("${BASH_REMATCH[1]}")
    [[ "$blk" =~ \<ETag\>([^\<]{1,80})\</ETag\> ]] || return 1
    L_ETAGS+=("$(strip_etag "${BASH_REMATCH[1]}")")
  done
  ((${#L_KEYS[@]} == 10#$L_COUNT)) || return 1
}

# is_key_set: the last listing holds exactly the one state key and is not truncated (one object
# until P4, ruling R10).
is_key_set() {
  [[ "$L_TRUNC" == false && "${#L_KEYS[@]}" == 1 && "${L_KEYS[0]}" == "$PRIVILEGED_KEY" ]]
}
etag_ok() { [[ "$1" =~ ^[0-9a-f]{32}(-[0-9]{1,5})?$ ]]; }

# soleur_only_native: the last (Soleur) listing is untruncated and every key in it is native or, as
# for the legacy side, a tenant key: tenant keys are outside this PR (CTO P4-20), so on the Soleur side,
# where the flipped generators write them, they are never read, written or deleted and are reported by
# count only (tenant_note), never as an unknown key.
soleur_only_native() {
  local k
  [[ "$L_TRUNC" == false ]] || return 1
  for k in "${L_KEYS[@]}"; do
    classify_key "$k"
    [[ "$K_CLASS" == native || "$K_CLASS" == tenant ]] || return 1
  done
}
# tenant_note <side>: one count-only line when the last listing holds tenant keys (names never printed).
tenant_note() {
  local t
  t="$(tenant_count)"
  ((t == 0)) || say "listing ok side=$1 reason=tenant-present count=$t"
}
# legacy_exact: the last (legacy) listing is untruncated and is exactly the copy set plus the
# excluded set.
legacy_exact() {
  local k
  local -A seen=()
  [[ "$L_TRUNC" == false ]] || return 1
  ((${#L_KEYS[@]} == ${#SHARED_COPY_KEYS[@]} + ${#SHARED_EXCLUDED_KEYS[@]})) || return 1
  for k in "${L_KEYS[@]}"; do
    classify_key "$k"
    [[ "$K_CLASS" == root || "$K_CLASS" == excluded ]] || return 1
    [[ -z "${seen[$k]:-}" ]] || return 1
    seen[$k]=1
  done
}

# head_object <side>: sets H_CODE H_ETAG H_DATE (signed HEAD, -o /dev/null, main pair).
head_object() {
  local out rc=0
  out="$(r2_curl "$MAIN_ID" "$MAIN_SECRET" -I -o /dev/null -w '%{http_code}|%header{etag}|%header{date}' "$(object_url "$1")")" || rc=$?
  H_CODE="${out%%|*}"
  out="${out#*|}"
  H_ETAG="$(strip_etag "${out%%|*}")"
  H_DATE="${out#*|}"
  [[ "$H_CODE" =~ ^[0-9]{3}$ ]] || H_CODE="000"
  if [[ "$rc" != 0 ]]; then H_CODE="000"; fi
}

# http_date_epoch <IMF-fixdate>: sets DATE_EPOCH; returns 1 on any other shape.
http_date_epoch() {
  local re='^(Mon|Tue|Wed|Thu|Fri|Sat|Sun), ([0-9]{2}) (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) ([0-9]{4}) ([0-9]{2}):([0-9]{2}):([0-9]{2}) GMT$'
  local months=" Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec " d m y era yoe mp doy doe days
  [[ "$1" =~ $re ]] || return 1
  d=$((10#${BASH_REMATCH[2]}))
  m="${months%% "${BASH_REMATCH[3]}" *}"
  m=$(((${#m} + 4) / 4))
  y=$((10#${BASH_REMATCH[4]}))
  ((m <= 2)) && y=$((y - 1))
  era=$((y / 400))
  yoe=$((y - era * 400))
  mp=$(((m + 9) % 12))
  doy=$(((153 * mp + 2) / 5 + d - 1))
  doe=$((yoe * 365 + yoe / 4 - yoe / 100 + doy))
  days=$((era * 146097 + doe - 719468))
  DATE_EPOCH=$((days * 86400 + 10#${BASH_REMATCH[5]} * 3600 + 10#${BASH_REMATCH[6]} * 60 + 10#${BASH_REMATCH[7]}))
}
# date_check <code> <IMF-fixdate>: a refusal counts only with a readable Date within the skew bound.
date_check() {
  local now skew
  http_date_epoch "$2" || die "error code=$1 reason=date-unreadable"
  now="$EPOCHSECONDS"
  skew=$((now - DATE_EPOCH))
  ((skew < 0)) && skew=$((-skew))
  ((skew <= CLOCK_SKEW_MAX)) || die "error code=$1 reason=clock"
}

md5_base64() {
  local hex="$1" esc="" i
  for ((i = 0; i < 32; i += 2)); do esc+="\\x${hex:i:2}"; done
  printf '%b' "$esc" | "$T_BASE64"
}

# manifest_of <line>...: sets MANIFEST, the SHA-256 over the LC_ALL=C-sorted lines, each newline-ended.
# The lines are `<key> <sha256> <serial> <lineage>`: key names and hashes, never object bytes.
manifest_of() {
  local out rc=0
  out="$(printf '%s\n' "$@" | LC_ALL=C /usr/bin/sort | "$T_SHA256SUM")" || rc=$?
  out="${out%% *}"
  [[ "$rc" == 0 && "$out" =~ ^[0-9a-f]{64}$ ]] || die "error reason=hash-shape"
  MANIFEST="$out"
}

# --- step 5 and step 6, shared by copy-and-prove and verify ----------------------------------------
# prove <reference sha256> [<lineage> <serial>]: re-download both sides; each limb is equal only when
# the Soleur object matches the reference and the legacy re-download on that limb. copy-and-prove
# also binds lineage and serial to GET #1; verify passes none and relies on the SHA-256 binding (D2).
# Nothing is read from the environment (ruling Q-L).
prove() {
  local ref="$1" want_lin="${2:-}" want_ser="${3:-}" d_sha d_state d_lin d_ser fails=0
  read_object soleur "$MAIN_ID" "$MAIN_SECRET"
  d_sha="$O_SHA" d_state="$O_STATE" d_lin="$O_LINEAGE" d_ser="$O_SERIAL"
  P_LINEAGE="$d_lin" P_SERIAL="$d_ser"
  read_object legacy "$READ_ID" "$READ_SECRET"
  if [[ "$d_sha" == "$ref" && "$d_sha" == "$O_SHA" ]]; then say "sha256 equal$IDX"; else say "sha256 differ$IDX"; fails=1; fi
  if [[ "$d_state" == ok && "$O_STATE" == ok && "$d_lin" == "$O_LINEAGE" && ( -z "$want_lin" || "$d_lin" == "$want_lin" ) ]]; then
    say "lineage equal$IDX"
  else
    say "lineage differ$IDX"; fails=1
  fi
  if [[ "$d_state" == ok && "$O_STATE" == ok && "$d_ser" == "$O_SERIAL" && ( -z "$want_ser" || "$d_ser" == "$want_ser" ) ]]; then
    say "serial equal$IDX"
  else
    say "serial differ$IDX"; fails=1
  fi
  ((fails == 0)) || exit 1
}

# relist <legacy size> <legacy etag>: step 6. Empty arguments mean "no earlier listing" (verify).
relist() {
  local want_size="$1" want_etag="$2" leg_size fails=0
  list_bucket legacy "$READ_ID" "$READ_SECRET"
  if is_key_set && [[ -z "$want_size" || ( "${L_SIZES[0]}" == "$want_size" && "${L_ETAGS[0]}" == "$want_etag" ) ]]; then
    if [[ -n "$want_size" ]]; then say "listing unchanged side=legacy"; else say "listing equal side=legacy"; fi
  else
    say "listing differ side=legacy"; fails=1
  fi
  leg_size="${L_SIZES[0]:-}"
  list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
  if is_key_set && [[ "${L_SIZES[0]}" == "${want_size:-$leg_size}" ]]; then
    say "listing equal side=soleur"
  else
    say "listing differ side=soleur"; fails=1
  fi
  ((fails == 0)) || exit 1
}

# put_copy <GET #1 md5>: step 4. GET #2 streamed into a PUT that R2 refuses if any object appeared
# since the listing (If-None-Match: *), with GET #1's Content-MD5.
put_copy() {
  local b64 out rc=0 get2="" put="" pipe=""
  b64="$(md5_base64 "$1")" || die "error reason=hash-shape side=legacy$IDX"
  [[ "$b64" =~ ^[A-Za-z0-9+/]{22}==$ ]] || die "error reason=hash-shape side=legacy$IDX"
  out="$(copy_stream "$b64")" || rc=$?
  [[ "$out" =~ (^|$'\n')get2\ ([0-9]{3})($'\n'|$) ]] && get2="${BASH_REMATCH[2]}"
  [[ "$out" =~ (^|$'\n')put\ ([0-9]{3})($'\n'|$) ]] && put="${BASH_REMATCH[2]}"
  [[ "$out" =~ (^|$'\n')pipe\ ([0-9]+\ [0-9]+)($'\n'|$) ]] && pipe="${BASH_REMATCH[2]}"
  [[ -n "$put" ]] || put="000"
  if [[ "$put" != 200 ]]; then
    # A failed GET #2 sends an empty or short body, which R2 then rejects: name the read, not the 400.
    if [[ "$get2" != 200 ]]; then die "error code=${get2:-000} reason=transfer side=legacy$IDX"; fi
    die "error code=$put$IDX"
  fi
  say "put$IDX code=200"
  if [[ "$get2" != 200 || "$pipe" != "0 0" ]]; then die "error code=${get2:-000} reason=transfer side=legacy$IDX"; fi
}

copy_stream() {
  local b64="$1" ps
  {
    # Both curl statuses are read in either branch: the pipeline's outcome is decided below.
    if r2_curl "$READ_ID" "$READ_SECRET" --fail -o - -w '%{stderr}get2 %{http_code}\n' "$(object_url legacy)" 2>&3 \
      | r2_curl "$MAIN_ID" "$MAIN_SECRET" -X PUT --data-binary @- -H "Content-MD5: $b64" -H 'If-None-Match: *' \
        -H 'Content-Type: application/octet-stream' -o /dev/null -w '\nput %{http_code}\n' "$(object_url soleur)"; then
      ps="${PIPESTATUS[0]} ${PIPESTATUS[1]}"
    else
      ps="${PIPESTATUS[0]} ${PIPESTATUS[1]}"
    fi
    printf 'pipe %s\n' "$ps"
  } 3>&1
}

# --- modes -----------------------------------------------------------------------------------------
mode_copy_and_prove() {
  local leg_size leg_etag g1_sha g1_lin g1_ser
  # (1) The legacy listing is exactly the key set.
  list_bucket legacy "$READ_ID" "$READ_SECRET"
  is_key_set || die "refused reason=legacy-listing"
  leg_size="${L_SIZES[0]}"
  leg_etag="${L_ETAGS[0]}"
  etag_ok "$leg_etag" || die "refused reason=etag"
  say "listing ok side=legacy bytes=$leg_size etag=$leg_etag"
  # (2) The destination reads a positive KeyCount=0.
  list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
  if [[ "$L_TRUNC" != false || "$L_COUNT" != 0 ]]; then die "refused reason=destination-not-empty"; fi
  say "listing empty side=soleur"
  # (3) GET #1, validated.
  read_object legacy "$READ_ID" "$READ_SECRET"
  [[ "$O_STATE" == ok ]] || die "refused reason=state"
  [[ "$O_VALIDATOR" == present ]] || die "refused reason=validator"
  [[ "$O_BYTES" == "$leg_size" ]] || die "refused reason=size"
  if [[ "$leg_etag" =~ ^[0-9a-f]{32}$ && "$O_MD5" != "$leg_etag" ]]; then die "refused reason=etag"; fi
  g1_sha="$O_SHA" g1_lin="$O_LINEAGE" g1_ser="$O_SERIAL"
  say "validated bytes=$O_BYTES sha256=$g1_sha serial=$g1_ser lineage=$g1_lin"
  # (4) GET #2 streamed into the conditional PUT.
  put_copy "$O_MD5"
  # (5) Re-download both sides; bind to GET #1.
  prove "$g1_sha" "$g1_lin" "$g1_ser"
  # (6) Both listings again.
  relist "$leg_size" "$leg_etag"
  # (7) The receipt line. The last listing was the Soleur one, so its ETag is the copy's.
  etag_ok "${L_ETAGS[0]}" || die "error reason=etag side=soleur"
  say "copied sha256=$g1_sha serial=$g1_ser lineage=$g1_lin new_key_prefix=${MAIN_ID:0:8} etag=${L_ETAGS[0]}"
}

# The shared copy: the group preconditions, then per index in order P3's GET #1, validate, GET #2
# into the conditional PUT and the re-reads, stopping at the first failure with no further PUT; then
# both listings, one receipt line per index and the manifest. A partial copy is never resumed.
mode_copy_shared() {
  local i k n_copy=${#SHARED_COPY_KEYS[@]} tenants fails=0 roots
  local -A leg_size=() leg_etag=()
  local -a c_sha=() c_ser=() c_lin=() c_inst=() s_etag=() lines=()
  # (1) The legacy listing: no tenant key (counted before anything else), not truncated, exactly the
  # copy set plus the excluded set.
  list_bucket legacy "$READ_ID" "$READ_SECRET"
  tenants="$(tenant_count)"
  ((tenants == 0)) || die "refused reason=tenant-present count=$tenants"
  legacy_exact || die "refused reason=legacy-listing"
  for ((i = 0; i < ${#L_KEYS[@]}; i++)); do
    leg_size[${L_KEYS[i]}]="${L_SIZES[i]}"
    leg_etag[${L_KEYS[i]}]="${L_ETAGS[i]}"
    classify_key "${L_KEYS[i]}"
    if [[ "$K_CLASS" == root ]]; then etag_ok "${L_ETAGS[i]}" || die "refused reason=etag index=$K_INDEX"; fi
  done
  say "listing ok side=legacy count=${#L_KEYS[@]}"
  # (2) The destination holds no key but native ones (P4-27; replaces KeyCount=0).
  # A tenant key stops copy-and-prove on either side (CTO P4-20), counted before the other checks.
  list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
  tenants="$(tenant_count)"
  ((tenants == 0)) || die "refused reason=tenant-present side=soleur count=$tenants"
  soleur_only_native || die "refused reason=destination-not-empty"
  say "listing empty side=soleur"
  # (3)-(5) Per index.
  for ((i = 1; i <= n_copy; i++)); do
    set_index "$i"
    read_object legacy "$READ_ID" "$READ_SECRET"
    [[ "$O_STATE" == ok ]] || die "refused reason=state$IDX"
    [[ "$O_VALIDATOR" == present ]] || die "refused reason=validator$IDX"
    [[ "$O_BYTES" == "${leg_size[$OBJ_KEY]}" ]] || die "refused reason=size$IDX"
    if [[ "${leg_etag[$OBJ_KEY]}" =~ ^[0-9a-f]{32}$ && "$O_MD5" != "${leg_etag[$OBJ_KEY]}" ]]; then die "refused reason=etag$IDX"; fi
    c_sha[i]="$O_SHA" c_ser[i]="$O_SERIAL" c_lin[i]="$O_LINEAGE" c_inst[i]="$O_INSTANCES"
    say "validated$IDX bytes=$O_BYTES sha256=$O_SHA serial=$O_SERIAL lineage=$O_LINEAGE"
    put_copy "$O_MD5"
    prove "${c_sha[i]}" "${c_lin[i]}" "${c_ser[i]}"
  done
  IDX=""
  # (6) Both listings again: legacy unchanged; Soleur holds the copy set (legacy sizes) plus native keys.
  list_bucket legacy "$READ_ID" "$READ_SECRET"
  if [[ "$L_TRUNC" == false && "${#L_KEYS[@]}" == "${#leg_size[@]}" ]]; then
    for ((i = 0; i < ${#L_KEYS[@]}; i++)); do
      k="${L_KEYS[i]}"
      if [[ "${leg_size[$k]:-x}" != "${L_SIZES[i]}" || "${leg_etag[$k]:-x}" != "${L_ETAGS[i]}" ]]; then fails=1; fi
    done
  else
    fails=1
  fi
  if ((fails == 0)); then say "listing unchanged side=legacy"; else say "listing differ side=legacy"; fi
  list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
  roots=0
  local sol_ok=1
  [[ "$L_TRUNC" == false ]] || sol_ok=0
  for ((i = 0; i < ${#L_KEYS[@]}; i++)); do
    classify_key "${L_KEYS[i]}"
    case "$K_CLASS" in
      root)
        roots=$((roots + 1))
        [[ "${L_SIZES[i]}" == "${leg_size[${L_KEYS[i]}]}" ]] || sol_ok=0
        s_etag[K_INDEX]="${L_ETAGS[i]}" ;;
      native) ;;
      *) sol_ok=0 ;;
    esac
  done
  ((roots == n_copy)) || sol_ok=0
  if ((sol_ok == 1)); then say "listing equal side=soleur"; else say "listing differ side=soleur"; fails=1; fi
  ((fails == 0)) || exit 1
  # (7) The receipt: one line per index (its ETag from the last, Soleur, listing), then the manifest.
  for ((i = 1; i <= n_copy; i++)); do
    etag_ok "${s_etag[i]:-}" || die "error reason=etag side=soleur index=$i"
    lines+=("${SHARED_COPY_KEYS[i - 1]} ${c_sha[i]} ${c_ser[i]} ${c_lin[i]}")
  done
  manifest_of "${lines[@]}"
  for ((i = 1; i <= n_copy; i++)); do
    say "copied index=$i sha256=${c_sha[i]} serial=${c_ser[i]} lineage=${c_lin[i]} etag=${s_etag[i]} instances=${c_inst[i]}"
  done
  say "copied count=$n_copy manifest=$MANIFEST"
}

mode_verify() {
  prove "$A_RECEIPT_SHA"
  relist "" ""
  etag_ok "${L_ETAGS[0]}" || die "error reason=etag side=soleur"
  say "verified sha256=$A_RECEIPT_SHA serial=$P_SERIAL lineage=$P_LINEAGE etag=${L_ETAGS[0]}"
}

# The shared verify: every index recomputed on both sides (limbs), both sides' manifests against the
# receipt, then both listings, reading only copy-set keys on the Soleur side (native keys ignored).
mode_verify_shared() {
  local i k n_copy=${#SHARED_COPY_KEYS[@]} fails=0 s_sha s_state s_lin s_ser sm ok
  local -A s_bytes=() l_bytes=()
  local -a s_lines=() l_lines=()
  for ((i = 1; i <= n_copy; i++)); do
    set_index "$i"
    # A clean 404 on the Soleur side is a measured miss (a partial copy): it prints the absent index,
    # every limb differs and the loop goes on, so the run counts every missing index and exits 1. A
    # transport failure or any other status still stops the run with exit 2 (could not measure).
    read_object soleur "$MAIN_ID" "$MAIN_SECRET" allow-404
    s_sha="$O_SHA" s_state="$O_STATE" s_lin="$O_LINEAGE" s_ser="$O_SERIAL"
    s_bytes[$OBJ_KEY]="$O_BYTES"
    read_object legacy "$READ_ID" "$READ_SECRET"
    l_bytes[$OBJ_KEY]="$O_BYTES"
    if [[ "$s_state" == absent ]]; then say "sha256 differ absent side=soleur$IDX"; fails=1
    elif [[ "$s_sha" == "$O_SHA" ]]; then say "sha256 equal$IDX"; else say "sha256 differ$IDX"; fails=1; fi
    if [[ "$s_state" == ok && "$O_STATE" == ok && "$s_lin" == "$O_LINEAGE" ]]; then say "lineage equal$IDX"; else say "lineage differ$IDX"; fails=1; fi
    if [[ "$s_state" == ok && "$O_STATE" == ok && "$s_ser" == "$O_SERIAL" ]]; then say "serial equal$IDX"; else say "serial differ$IDX"; fails=1; fi
    s_lines+=("$OBJ_KEY $s_sha $s_ser $s_lin")
    l_lines+=("$OBJ_KEY $O_SHA $O_SERIAL $O_LINEAGE")
  done
  IDX=""
  manifest_of "${s_lines[@]}"
  sm="$MANIFEST"
  manifest_of "${l_lines[@]}"
  if [[ "$sm" == "$A_RECEIPT_MANIFEST" && "$MANIFEST" == "$A_RECEIPT_MANIFEST" ]]; then say "manifest equal"; else say "manifest differ"; fails=1; fi
  # Legacy: no tenant key, exactly the copy set plus the excluded set, each copy key at the size read.
  list_bucket legacy "$READ_ID" "$READ_SECRET"
  ok=1
  if [[ "$(tenant_count)" != 0 ]] || ! legacy_exact; then ok=0; fi
  for ((i = 0; i < ${#L_KEYS[@]}; i++)); do
    k="${L_KEYS[i]}"
    if [[ -n "${l_bytes[$k]:-}" && "${l_bytes[$k]}" != "${L_SIZES[i]}" ]]; then ok=0; fi
  done
  if ((ok == 1)); then say "listing unchanged side=legacy"; else say "listing differ side=legacy"; fails=1; fi
  # Soleur: every copy-set key present at the size read; any other key must be native or a tenant
  # key (counted, never read; CTO P4-20).
  list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
  tenant_note soleur
  ok=1
  local roots=0
  [[ "$L_TRUNC" == false ]] || ok=0
  for ((i = 0; i < ${#L_KEYS[@]}; i++)); do
    classify_key "${L_KEYS[i]}"
    case "$K_CLASS" in
      root) roots=$((roots + 1)); [[ "${s_bytes[${L_KEYS[i]}]}" == "${L_SIZES[i]}" ]] || ok=0 ;;
      native | tenant) ;;
      *) ok=0 ;;
    esac
  done
  ((roots == n_copy)) || ok=0
  if ((ok == 1)); then say "listing unchanged side=soleur"; else say "listing differ side=soleur"; fails=1; fi
  ((fails == 0)) || exit 1
  say "verified count=$n_copy manifest=$A_RECEIPT_MANIFEST"
}

# delete_decide: the P3 delete rules for OBJ_KEY. Sets D_REASON (absent, equal-sha256,
# destination-invalid or not-newer) and D_ETAG; any refusal exits 2 before a DELETE is sent.
delete_decide() {
  local d_sha d_state d_lin d_ser
  D_REASON="" D_ETAG=""
  # No destination object (the copy refused before its PUT): nothing to delete (ruling Q-E ii).
  # Any other non-200 exits 2 inside read_object.
  read_object soleur "$MAIN_ID" "$MAIN_SECRET" allow-404
  if [[ "$O_STATE" == absent ]]; then D_REASON=absent; return 0; fi
  d_sha="$O_SHA" d_state="$O_STATE" d_lin="$O_LINEAGE" d_ser="$O_SERIAL" D_ETAG="$O_ETAG"
  etag_ok "$D_ETAG" || die "refused reason=etag side=soleur$IDX"
  # A fresh legacy read; anything but a 200 has already exited 2.
  read_object legacy "$READ_ID" "$READ_SECRET"
  # Branch order (rulings R4, D1, Q-D, Q-E i, Q-F, R-5). Equal bytes delete nothing unique. A
  # destination the validator judged not a state is a broken copy, deletable only while legacy is a
  # state holding the key; an unreadable verdict on either side refuses. Otherwise same lineage, serial
  # not greater, and the legacy copy still holds the key.
  if [[ "$d_sha" == "$O_SHA" ]]; then
    D_REASON="equal-sha256"
  elif [[ "$d_state" == invalid && "$O_STATE" == ok ]]; then
    [[ "$O_VALIDATOR" == present ]] || die "refused reason=validator$IDX"
    D_REASON="destination-invalid"
  elif [[ "$O_STATE" != ok || "$d_state" != ok ]]; then
    die "refused reason=state-unreadable$IDX"
  elif [[ "$d_lin" != "$O_LINEAGE" ]]; then
    die "refused reason=lineage-differs$IDX"
  elif ((10#$d_ser > 10#$O_SERIAL)); then
    die "refused reason=destination-newer$IDX"
  else
    [[ "$O_VALIDATOR" == present ]] || die "refused reason=validator$IDX"
    D_REASON="not-newer"
  fi
}

# delete_one: re-read OBJ_KEY's ETag (R2 documents no conditional DeleteObject), then DELETE it.
delete_one() {
  local out rc=0 code
  head_object soleur
  if [[ "$H_CODE" != 200 || "$H_ETAG" != "$D_ETAG" ]]; then die "refused reason=destination-changed$IDX"; fi
  say "delete-allowed$IDX reason=$D_REASON"
  out="$(r2_curl "$MAIN_ID" "$MAIN_SECRET" -X DELETE -o /dev/null -w '%{http_code}' "$(object_url soleur)")" || rc=$?
  code="$out"
  [[ "$code" =~ ^[0-9]{3}$ && "$rc" == 0 ]] || code="000"
  if [[ "$code" != 204 && "$code" != 200 ]]; then die "error code=$code side=soleur$IDX"; fi
}

mode_delete_destination() {
  delete_decide
  if [[ "$D_REASON" == absent ]]; then
    list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
    if [[ "$L_TRUNC" != false || "$L_COUNT" != 0 ]]; then die "error reason=destination-not-empty side=soleur"; fi
    say "absent"
    say "listing empty side=soleur"
    exit 0
  fi
  delete_one
  list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
  if [[ "$L_TRUNC" != false || "$L_COUNT" != 0 ]]; then die "error reason=delete-incomplete side=soleur"; fi
  say "listing empty side=soleur"
  say "deleted"
}

# The shared delete iterates copy-set indices only, never the listing, and so never sends a DELETE for
# any other key (P4-27). Every index is decided before the first DELETE: one refusal deletes nothing.
mode_delete_shared() {
  local i n=0 n_copy=${#SHARED_COPY_KEYS[@]}
  local -a reasons=() etags=()
  for ((i = 1; i <= n_copy; i++)); do
    set_index "$i"
    delete_decide
    reasons[i]="$D_REASON" etags[i]="$D_ETAG"
  done
  for ((i = 1; i <= n_copy; i++)); do
    set_index "$i"
    if [[ "${reasons[i]}" == absent ]]; then say "absent$IDX"; continue; fi
    D_REASON="${reasons[i]}" D_ETAG="${etags[i]}"
    delete_one
    say "deleted$IDX"
    n=$((n + 1))
  done
  IDX=""
  list_bucket soleur "$MAIN_ID" "$MAIN_SECRET"
  tenant_note soleur
  if ! soleur_only_native; then
    if ((n == 0)); then die "error reason=destination-not-empty side=soleur"; fi
    die "error reason=delete-incomplete side=soleur"
  fi
  say "listing empty side=soleur"
  say "deleted count=$n"
}

mode_probe_legacy() {
  local attempts=1 i
  if [[ -n "$A_POLL" ]]; then attempts=$((10#$A_POLL / POLL_STEP_SECONDS + 1)); fi
  for ((i = 1; ; i++)); do
    head_object legacy
    case "$H_CODE" in
      200)
        if [[ "$A_PROBE" == open ]]; then say "open"; exit 0; fi
        if ((i >= attempts)); then say "STILL-OPEN"; exit 1; fi
        if ((POLL_SLEEP_SECONDS > 0)); then /usr/bin/sleep "$POLL_SLEEP_SECONDS"; fi ;;
      401 | 403)
        if [[ "$A_PROBE" == open ]]; then say "UNEXPECTED-REFUSED"; exit 1; fi
        date_check "$H_CODE" "$H_DATE"
        if [[ "$A_CONTROL" == soleur ]]; then
          head_object soleur
          [[ "$H_CODE" == 200 ]] || die "error code=$H_CODE reason=control side=soleur"
        fi
        say "refused"
        exit 0 ;;
      *) die "error code=$H_CODE" ;;
    esac
  done
}

# The scope probe (CTO P4-23): a signed listing of the privileged bucket on the Soleur host must be
# refused, and the same pair must list the shared bucket (the positive control). No write request.
mode_probe_scope() {
  local out rc=0 code date
  out="$(r2_curl "$MAIN_ID" "$MAIN_SECRET" -o /dev/null -w '%{http_code}|%header{date}' "$SOLEUR_HOST/$PRIVILEGED_BUCKET?list-type=2")" || rc=$?
  code="${out%%|*}"
  date="${out#*|}"
  [[ "$code" =~ ^[0-9]{3}$ && "$rc" == 0 ]] || code="000"
  case "$code" in
    200) say "UNEXPECTED-OPEN"; exit 1 ;;
    401 | 403)
      date_check "$code" "$date"
      rc=0
      out="$(r2_curl "$MAIN_ID" "$MAIN_SECRET" -o /dev/null -w '%{http_code}' "$SOLEUR_HOST/$SHARED_BUCKET?list-type=2")" || rc=$?
      [[ "$out" =~ ^[0-9]{3}$ && "$rc" == 0 ]] || out="000"
      [[ "$out" == 200 ]] || die "error code=$out reason=control side=soleur"
      say "refused"
      exit 0 ;;
    *) die "error code=$code" ;;
  esac
}

mode_state_meta() {
  local side="$A_SIDE"
  if [[ "$A_GROUP" == shared ]]; then set_index "$((10#$A_OBJECT))"; fi
  read_object "$side" "$MAIN_ID" "$MAIN_SECRET"
  if [[ "$O_SHA" == "$A_RECEIPT_SHA" ]]; then
    # The ETag is what the owner's dashboard quote is matched against before a delete (ruling Q-A).
    etag_ok "$O_ETAG" || die "error reason=etag side=$side$IDX"
    say "before-boundary$IDX etag=$O_ETAG"
    exit 0
  fi
  if [[ "$O_STATE" == ok && "$O_LINEAGE" == "$A_RECEIPT_LINEAGE" ]] && ((10#$O_SERIAL > 10#$A_RECEIPT_SERIAL)); then
    say "after-boundary$IDX serial=$O_SERIAL"
    exit 0
  fi
  say "unknown$IDX"
  exit 1
}

# inventory_read <key_class>: one GET of OBJ_KEY on A_SIDE with the main pair; prints the pii and
# inventory lines, or a state refusal; sets INV_RC=1 on any refusal or a non-zero pii count.
inventory_read() {
  read_object "$A_SIDE" "$MAIN_ID" "$MAIN_SECRET"
  if [[ "$O_STATE" != ok ]]; then say "refused reason=state$IDX"; INV_RC=1; return 0; fi
  etag_ok "$O_ETAG" || die "error reason=etag side=$A_SIDE$IDX"
  say "pii$IDX count=$O_PII"
  say "inventory$IDX key_class=$1 bytes=$O_BYTES etag=$O_ETAG serial=$O_SERIAL lineage=$O_LINEAGE instances=$O_INSTANCES outputs=$O_OUTPUTS"
  ((10#$O_PII == 0)) || INV_RC=1
  if [[ "$O_VALIDATOR" != present ]]; then say "refused reason=validator$IDX"; INV_RC=1; fi
}

# The read-only inventory (P2 and step 0): one listing (tenant keys counted first and never named,
# then truncation, then unknown keys, all before any GET), then one GET per root and excluded object.
# Legacy side: roots and the excluded key are expected; Soleur side: roots and native keys, the
# native ones printed by index without a read.
mode_inventory() {
  local side="$A_SIDE" k i j tenants unknown=0 n_copy=${#SHARED_COPY_KEYS[@]} n_excl=${#SHARED_EXCLUDED_KEYS[@]}
  local -A present=()
  INV_RC=0
  list_bucket "$side" "$MAIN_ID" "$MAIN_SECRET"
  tenants="$(tenant_count)"
  if ((tenants != 0)); then say "refused reason=tenant-present count=$tenants"; exit 1; fi
  if [[ "$L_TRUNC" != false ]]; then
    if [[ "$side" == legacy ]]; then say "refused reason=legacy-listing"; else say "refused reason=destination-not-empty"; fi
    exit 1
  fi
  for k in "${L_KEYS[@]}"; do
    classify_key "$k"
    case "$side:$K_CLASS" in
      legacy:root | legacy:excluded | soleur:root | soleur:native) present[$k]=1 ;;
      *) unknown=$((unknown + 1)) ;;
    esac
  done
  if ((unknown != 0)); then say "refused reason=unknown-key count=$unknown"; exit 1; fi
  for ((i = 1; i <= n_copy; i++)); do
    set_index "$i"
    if [[ -n "${present[$OBJ_KEY]:-}" ]]; then
      inventory_read root
    else
      say "absent$IDX"
      [[ "$side" == soleur ]] || INV_RC=1
    fi
  done
  if [[ "$side" == legacy ]]; then
    for ((j = 0; j < n_excl; j++)); do
      set_slot "$((n_copy + j + 1))" "${SHARED_EXCLUDED_KEYS[j]}" "any"
      if [[ -n "${present[$OBJ_KEY]:-}" ]]; then inventory_read excluded; else say "absent$IDX"; INV_RC=1; fi
    done
  else
    for ((j = 0; j < ${#SHARED_NATIVE_KEYS[@]}; j++)); do
      if [[ -n "${present[${SHARED_NATIVE_KEYS[j]}]:-}" ]]; then say "inventory index=$((n_copy + n_excl + j + 1)) key_class=native"; fi
    done
  fi
  exit "$INV_RC"
}

case "$A_GROUP:$MODE" in
  privileged:copy-and-prove) mode_copy_and_prove ;;
  privileged:verify) mode_verify ;;
  privileged:delete-destination) mode_delete_destination ;;
  shared:copy-and-prove) mode_copy_shared ;;
  shared:verify) mode_verify_shared ;;
  shared:delete-destination) mode_delete_shared ;;
  shared:inventory) mode_inventory ;;
  shared:probe-scope) mode_probe_scope ;;
  *:probe-legacy) mode_probe_legacy ;;
  *:state-meta) mode_state_meta ;;
esac
