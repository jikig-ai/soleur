#!/usr/bin/env bash
# Tests for scripts/lint-encryption-posture.py (the Layer A encryption-posture
# detector, ADR-140). This is a SECURITY GATE: the whole point is that a ledger
# row cannot false-PASS by citing a sibling volume's LUKS apparatus (the #6588
# class — see R1 in knowledge-base/project/plans/
# 2026-07-23-feat-encryption-posture-design-time-default-plan.md). Every fixture
# below is SYNTHESIZED under mktemp (cq-test-fixtures-synthesized-only) — no real
# secrets, no real device paths.
#
# Two kinds of proof:
#   1. TS-N fixture cases: exit code AND the exact FAIL-message needle (R10's
#      failure-message contract), not just pass/fail counts.
#   2. MB-N mutation battery: copy the SUT, sed-delete the marked branch, assert
#      the SAME fixture that FAILed at baseline PASSes after the deletion —
#      proving the branch was load-bearing, not vacuous. Diffed PER-CASE, never
#      by suite pass-count.
#
# Exit contract of the SUT: 0 PASS/skip, 1 FAIL, 2 argument/IO error.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/lint-encryption-posture.py"
SUT_PKG_DIR="$SCRIPT_DIR/lib/encryption_posture"
export PYTHONPATH="$SCRIPT_DIR/lib${PYTHONPATH:+:$PYTHONPATH}"

PASS=0
FAIL=0
TOTAL=0

pass() { echo "PASS: $1"; PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1)); }
fail() {
  echo "FAIL: $1"
  echo "  detail: ${2:-}"
  FAIL=$((FAIL + 1))
  TOTAL=$((TOTAL + 1))
}

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

# SUT_EXEC — what the fixture cases RUN; $SUT stays what the battery READS (sed mutants, cmp,
# hermeticity grep, HCL views). Python never caches bytecode for a script run as __main__, so
# each `python3 "$SUT"` recompiled the ~2k-line source: about a quarter of every call's CPU
# (Ref #13637). Compile it ONCE per run, fresh into this run's own tmpdir (no stale cache can
# exist), and run the bytecode. The SUT imports only the stdlib and reads no __file__/argv[0], so
# the moved sys.path[0] changes nothing; argparse's usage line names the .pyc, so no case may
# match on the script's file name. Both steps fail LOUD rather than falling back to the source: a
# SUT that does not compile stops the suite here with its own SyntaxError, and bytecode this
# interpreter cannot load (bad magic number) would otherwise exit 1 — the lint's own FAIL code —
# on every case.
SUT_EXEC="$TMPDIR_TEST/sut-bytecode/lint-encryption-posture.pyc"
python3 -c 'import py_compile, sys; py_compile.compile(sys.argv[1], cfile=sys.argv[2], doraise=True)' \
  "$SUT" "$SUT_EXEC" || { echo "FATAL: could not byte-compile $SUT (error above)" >&2; exit 1; }
python3 "$SUT_EXEC" --help >/dev/null \
  || { echo "FATAL: compiled $SUT_EXEC does not load under $(command -v python3)" >&2; exit 1; }

# Verify isolated PYTHONPATH overlay takes precedence over scripts/lib/ when loading $SUT itself
# (so mutant overlays can never be silently shadowed by $SUT's conditional sys.path bootstrap).
_OVERLAY_PROBE="$TMPDIR_TEST/overlay-probe"
mkdir -p "$_OVERLAY_PROBE/encryption_posture"
cp "$SUT_PKG_DIR"/*.py "$_OVERLAY_PROBE/encryption_posture/"
_RESOLVED_PKG="$(PYTHONPATH="$_OVERLAY_PROBE" PYTHONDONTWRITEBYTECODE=1 python3 -c '
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("sut_probe", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
import encryption_posture
print(os.path.realpath(encryption_posture.__file__))
' "$SUT")"
_EXPECTED_PKG="$(python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$_OVERLAY_PROBE/encryption_posture/__init__.py")"
if [[ "$_RESOLVED_PKG" != "$_EXPECTED_PKG" ]]; then
  echo "FATAL: isolated overlay PYTHONPATH did not shadow scripts/lib via $SUT (got=$_RESOLVED_PKG want=$_EXPECTED_PKG)" >&2
  exit 1
fi
rm -rf "$_OVERLAY_PROBE"

TODAY="2026-07-24"

# write_file <path> — writes stdin to <path>, creating parent dirs.
write_file() {
  local path="$1"
  mkdir -p "$(dirname "$path")"
  cat > "$path"
}

# The body below is a COPY of the canonical definition in plugins/soleur/test/test-helpers.sh
# (fixture-dir-operand-assert.test.sh asserts it is byte-equal). Every writing window below that
# edits a fixture copy calls it first, so a bad <root> refuses before any write retargets it.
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

# ---------------------------------------------------------------------------
# Fixture builders — repo trees (apps/*/infra/*) synthesized per scenario.
# ---------------------------------------------------------------------------

# mk_git_data_base <dir> — a correctly-wired git-data LUKS apparatus (mirrors
# git-data-luks.tf + cloud-init-git-data.yml's LUKS block, literal mapper
# "git-data").
mk_git_data_base() {
  local d="$1"
  write_file "$d/apps/web-platform/infra/git-data-luks.tf" <<'EOF'
resource "random_password" "git_data_luks" {
  length  = 40
  special = false
}

resource "doppler_secret" "git_data_luks_key" {
  project = "soleur"
  config  = "prd_git_data"
  name    = "GIT_DATA_LUKS_KEY"
  value   = random_password.git_data_luks.result
}

resource "hcloud_volume" "git_data_luks" {
  name = "soleur-git-data-luks-store"
}

resource "hcloud_volume_attachment" "git_data_luks" {
  volume_id = hcloud_volume.git_data_luks.id
  server_id = hcloud_server.git_data.id
}
EOF
  write_file "$d/apps/web-platform/infra/cloud-init-git-data.yml" <<'EOF'
runcmd:
  - |
    set -euo pipefail
    DEV="/dev/disk/by-id/scsi-0HC_Volume_x"
    if ! cryptsetup isLuks "$DEV"; then
      printf '%s' "$GIT_DATA_LUKS_KEY" | cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$DEV"
    fi
    if [ ! -e /dev/mapper/git-data ]; then
      printf '%s' "$GIT_DATA_LUKS_KEY" | cryptsetup luksOpen --key-file - "$DEV" git-data
    fi
    grep -q '/dev/mapper/git-data' /etc/fstab || echo '/dev/mapper/git-data /mnt/git-data-luks ext4 defaults,nofail 0 2' >> /etc/fstab
EOF
}

# mk_git_data_ledger <path> — the single-store ledger matching mk_git_data_base.
mk_git_data_ledger() {
  local out="$1"
  write_file "$out" <<EOF
{
  "schema_version": 1,
  "store_classes": {
    "hcloud_volume": { "kind": "guest-luks-volume", "mechanisms": ["luks"] }
  },
  "non_store_types": ["hcloud_volume_attachment", "random_password", "doppler_secret"],
  "non_iac_stores": [],
  "stores": [
    {
      "store": "hcloud_volume.git_data_luks",
      "kind": "guest-luks-volume",
      "device_binding": {
        "volume": "hcloud_volume.git_data_luks",
        "attachment": "hcloud_volume_attachment.git_data_luks",
        "mapper": "git-data"
      },
      "at_rest": {
        "mechanism": "luks",
        "evidence": "apps/web-platform/infra/cloud-init-git-data.yml",
        "defends_against": "a seized or RMA'd disk; a raw volume snapshot",
        "does_not_defend": "a leaked service-role credential or a compromised host with the volume already unlocked",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no host probe in this fixture"
      }
    }
  ],
  "connections": []
}
EOF
}

# mk_workspaces_repo <dir> — BOTH the plaintext hcloud_volume.workspaces (a
# real /mnt/data-shaped attachment, no key material) AND the encrypted sibling
# hcloud_volume.workspaces_luks — the adversarial namespace R1 exists for.
mk_workspaces_repo() {
  local d="$1"
  write_file "$d/apps/web-platform/infra/server.tf" <<'EOF'
resource "hcloud_volume" "workspaces" {
  name = "soleur-web-platform-data"
}

resource "hcloud_volume_attachment" "workspaces" {
  volume_id = hcloud_volume.workspaces.id
  server_id = hcloud_server.web.id
}
EOF
  write_file "$d/apps/web-platform/infra/workspaces-luks.tf" <<'EOF'
resource "random_password" "workspaces_luks" {
  length  = 40
  special = false
}

resource "doppler_secret" "workspaces_luks_key" {
  project = "soleur"
  config  = "prd_workspaces_luks"
  name    = "WORKSPACES_LUKS_KEY"
  value   = random_password.workspaces_luks.result
}

resource "hcloud_volume" "workspaces_luks" {
  name = "soleur-web-platform-data-luks"
}

resource "hcloud_volume_attachment" "workspaces_luks" {
  volume_id = hcloud_volume.workspaces_luks.id
  server_id = hcloud_server.web.id
}
EOF
  write_file "$d/apps/web-platform/infra/workspaces-cutover.sh" <<'EOF'
#!/usr/bin/env bash
MAPPER_NAME="${WORKSPACES_MAPPER_NAME:-workspaces}"
read_key() { doppler secrets get WORKSPACES_LUKS_KEY --plain --config prd_workspaces_luks; }
KEY="$(read_key)"
printf '%s' "$KEY" | cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$FRESH_DEV"
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$FRESH_DEV" "$MAPPER_NAME"
EOF
  write_file "$d/apps/web-platform/infra/soleur-host-bootstrap.sh" <<'EOF'
#!/bin/sh
MOUNT=/mnt/data
MAPPER=/dev/mapper/workspaces
EOF
}

# mk_workspaces_row <store> <attach> — one at_rest:luks row JSON fragment.
mk_workspaces_row() {
  local store="$1" attach="$2"
  cat <<EOF
    {
      "store": "$store",
      "kind": "guest-luks-volume",
      "device_binding": {
        "volume": "$store",
        "attachment": "$attach",
        "mapper": "workspaces"
      },
      "at_rest": {
        "mechanism": "luks",
        "evidence": "apps/web-platform/infra/workspaces-cutover.sh",
        "defends_against": "a seized or RMA'd disk; a raw volume snapshot",
        "does_not_defend": "a leaked service-role credential or a compromised host with the volume already unlocked",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no host probe in this fixture"
      }
    }
EOF
}

# ---------------------------------------------------------------------------
# TS-1: luks row with device_binding whose apparatus resolves -> PASS
# ---------------------------------------------------------------------------
REPO_TS1="$TMPDIR_TEST/ts1"
mk_git_data_base "$REPO_TS1"
LEDGER_TS1="$TMPDIR_TEST/ts1-ledger.json"
mk_git_data_ledger "$LEDGER_TS1"

run_case() {
  local name="$1" expected="$2"; shift 2
  local actual=0
  python3 "$SUT_EXEC" "$@" >/dev/null 2>&1 || actual=$?
  if [[ "$actual" == "$expected" ]]; then pass "$name"; else fail "$name" "expected exit=$expected actual=$actual"; fi
}

run_case_reports() {
  local name="$1" expected="$2" needle="$3"; shift 3
  local actual=0 out
  out="$(python3 "$SUT_EXEC" "$@" 2>&1)" || actual=$?
  if [[ "$actual" != "$expected" ]]; then
    fail "$name" "expected exit=$expected actual=$actual; output: $out"
    return
  fi
  if grep -qF "$needle" <<<"$out"; then pass "$name"; else fail "$name" "report did not mention '$needle'. output: $out"; fi
}

run_case_reports "TS-1 luks row resolves via device_binding -> PASS" 0 "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_TS1" --ledger "$LEDGER_TS1" --today "$TODAY"

# ---------------------------------------------------------------------------
# TS-2: the luksFormat site deleted -> FAIL unresolvable citation
# ---------------------------------------------------------------------------
REPO_TS2="$TMPDIR_TEST/ts2"
mk_git_data_base "$REPO_TS2"
sed -i '/luksFormat/d' "$REPO_TS2/apps/web-platform/infra/cloud-init-git-data.yml"
LEDGER_TS2="$LEDGER_TS1"  # same ledger; the apparatus is what's broken

run_case_reports "TS-2 luksFormat site deleted -> FAIL unresolvable" 1 \
  "does not resolve to any cryptsetup luksFormat+luksOpen apparatus" \
  --repo-sweep --repo-root "$REPO_TS2" --ledger "$LEDGER_TS2" --today "$TODAY"

# ---------------------------------------------------------------------------
# TS-3: mapper in the mount evidence != mapper in luksOpen -> FAIL mismatch
# ---------------------------------------------------------------------------
REPO_TS3="$TMPDIR_TEST/ts3"
mk_git_data_base "$REPO_TS3"
sed -i 's#/dev/mapper/git-data#/dev/mapper/git-data-old#g' "$REPO_TS3/apps/web-platform/infra/cloud-init-git-data.yml"
LEDGER_TS3="$LEDGER_TS1"

run_case_reports "TS-3 mount mapper != luksOpen mapper -> FAIL mismatch" 1 "mapper mismatch" \
  --repo-sweep --repo-root "$REPO_TS3" --ledger "$LEDGER_TS3" --today "$TODAY"

# ---------------------------------------------------------------------------
# TS-4: provider-managed "the provider handles it" -> FAIL boilerplate
#       (attestation_url + fresh retrieved_on ARE present, so the ONLY reason
#       this fixture fails is the ban-list — needed for MB-3 to cleanly flip it)
# ---------------------------------------------------------------------------
REPO_TS4="$TMPDIR_TEST/ts4"
write_file "$REPO_TS4/apps/web-platform/infra/r2.tf" <<'EOF'
resource "cloudflare_r2_bucket" "assets" {
  name = "soleur-assets"
}
EOF
LEDGER_TS4="$TMPDIR_TEST/ts4-ledger.json"
write_file "$LEDGER_TS4" <<EOF
{
  "schema_version": 1,
  "store_classes": { "cloudflare_r2_bucket": { "kind": "provider-bucket", "mechanisms": ["provider-managed"] } },
  "non_store_types": [],
  "non_iac_stores": [],
  "stores": [
    {
      "store": "cloudflare_r2_bucket.assets",
      "kind": "provider-bucket",
      "at_rest": {
        "mechanism": "provider-managed: the provider handles it",
        "evidence": "operator assertion, no citation",
        "attestation_url": "https://www.cloudflare.com/trust-hub/compliance-resources/",
        "retrieved_on": "2026-06-01",
        "defends_against": "a seized or decommissioned physical disk at the provider",
        "does_not_defend": "a leaked API token or a compromised application server",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no probe in this fixture"
      }
    }
  ],
  "connections": []
}
EOF

run_case_reports "TS-4 provider-managed boilerplate -> FAIL ban-list" 1 "boilerplate" \
  --repo-sweep --repo-root "$REPO_TS4" --ledger "$LEDGER_TS4" --today "$TODAY"

# ---------------------------------------------------------------------------
# TS-5: provider-managed named attestation + URL + fresh retrieved_on -> PASS
# ---------------------------------------------------------------------------
REPO_TS5="$REPO_TS4"
LEDGER_TS5="$TMPDIR_TEST/ts5-ledger.json"
write_file "$LEDGER_TS5" <<EOF
{
  "schema_version": 1,
  "store_classes": { "cloudflare_r2_bucket": { "kind": "provider-bucket", "mechanisms": ["provider-managed"] } },
  "non_store_types": [],
  "non_iac_stores": [],
  "stores": [
    {
      "store": "cloudflare_r2_bucket.assets",
      "kind": "provider-bucket",
      "at_rest": {
        "mechanism": "provider-managed:Cloudflare-R2-SOC2-Type-II",
        "evidence": "Cloudflare Trust Hub compliance resources page",
        "attestation_url": "https://www.cloudflare.com/trust-hub/compliance-resources/",
        "retrieved_on": "2026-06-01",
        "defends_against": "a seized or decommissioned physical disk at the provider",
        "does_not_defend": "a leaked API token or a compromised application server",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no probe in this fixture"
      }
    }
  ],
  "connections": []
}
EOF

run_case_reports "TS-5 provider-managed named attestation + url + fresh date -> PASS" 0 "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_TS5" --ledger "$LEDGER_TS5" --today "$TODAY"

# ---------------------------------------------------------------------------
# Shared exception-fixture repo (TS-6, TS-7, TS-16): a single plaintext-
# exception store, mirroring hcloud_volume.inngest_redis.
# ---------------------------------------------------------------------------
REPO_EXC="$TMPDIR_TEST/exc"
write_file "$REPO_EXC/apps/web-platform/infra/inngest-redis.tf" <<'EOF'
resource "hcloud_volume" "inngest_redis" {
  name = "soleur-inngest-redis"
}
EOF

mk_exception_ledger() {
  local out="$1" exception_json="$2"
  write_file "$out" <<EOF
{
  "schema_version": 1,
  "store_classes": { "hcloud_volume": { "kind": "guest-luks-volume", "mechanisms": ["luks", "plaintext-exception"] } },
  "non_store_types": [],
  "non_iac_stores": [],
  "stores": [
    {
      "store": "hcloud_volume.inngest_redis",
      "kind": "guest-luks-volume",
      "at_rest": {
        "mechanism": "plaintext-exception",
        "evidence": "no LUKS apparatus provisioned for this volume yet",
        "defends_against": "nothing at rest; the AOF is plaintext ext4",
        "does_not_defend": "a seized or RMA'd disk; a raw volume snapshot",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no probe in this fixture",
        "exception": $exception_json
      }
    }
  ],
  "connections": []
}
EOF
}

# ---------------------------------------------------------------------------
# TS-6: plaintext-exception, no tracking_issue -> FAIL
# ---------------------------------------------------------------------------
LEDGER_TS6="$TMPDIR_TEST/ts6-ledger.json"
mk_exception_ledger "$LEDGER_TS6" '{
          "justification": "Redis AOF encryption lands in a follow-up; the job payloads are short-lived",
          "reevaluate_when": "when the Redis-to-LUKS cutover (mirrors #6588) ships",
          "expires_on": "2026-09-01"
        }'

run_case_reports "TS-6 plaintext-exception missing tracking_issue -> FAIL" 1 "tracking_issue" \
  --repo-sweep --repo-root "$REPO_EXC" --ledger "$LEDGER_TS6" --today "$TODAY"

# ---------------------------------------------------------------------------
# TS-7: plaintext-exception, all four exception fields present, future
# expires_on -> PASS
# ---------------------------------------------------------------------------
LEDGER_TS7="$TMPDIR_TEST/ts7-ledger.json"
mk_exception_ledger "$LEDGER_TS7" '{
          "justification": "Redis AOF encryption lands in a follow-up; the job payloads are short-lived",
          "tracking_issue": "#6600",
          "reevaluate_when": "when the Redis-to-LUKS cutover (mirrors #6588) ships",
          "expires_on": "2026-09-01"
        }'

run_case_reports "TS-7 plaintext-exception all fields + future expires_on -> PASS" 0 "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_EXC" --ledger "$LEDGER_TS7" --today "$TODAY"

# An exception within 14 days of expiry WARNS and still passes (#6907). Once the
# sweep is merge-blocking, an expiry is a repo-wide merge freeze on the day it
# lands; the warning is the only advance notice. The far-future control proves
# the warning is date-driven rather than always printed.
run_case_reports "TS-7b exception expiring in 7 days -> PASS with an advance warning" 0 "expires in 7 day(s)" \
  --repo-sweep --repo-root "$REPO_EXC" --ledger "$LEDGER_TS7" --today "2026-08-25"
TS7C_OUT="$(python3 "$SUT_EXEC" --repo-sweep --repo-root "$REPO_EXC" --ledger "$LEDGER_TS7" --today "$TODAY" 2>&1)" || true
if grep -qF "expires in" <<<"$TS7C_OUT"; then fail "TS-7c exception beyond the warning window prints no expiry warning" "output: $TS7C_OUT"; else pass "TS-7c exception beyond the warning window prints no expiry warning"; fi

# ---------------------------------------------------------------------------
# TS-8: unknown resource type absent from store_classes/non_store_types
#       -> FAIL fail-closed
# ---------------------------------------------------------------------------
REPO_TS8="$TMPDIR_TEST/ts8"
write_file "$REPO_TS8/apps/web-platform/infra/mystery.tf" <<'EOF'
resource "cloudflare_r2_bucket" "mystery" {
  name = "soleur-mystery"
}
EOF
LEDGER_TS8="$TMPDIR_TEST/ts8-ledger.json"
write_file "$LEDGER_TS8" <<'EOF'
{
  "schema_version": 1,
  "store_classes": {},
  "non_store_types": [],
  "non_iac_stores": [],
  "stores": [],
  "connections": []
}
EOF

run_case_reports "TS-8 unknown resource type -> FAIL fail-closed" 1 "unknown resource type" \
  --repo-sweep --repo-root "$REPO_TS8" --ledger "$LEDGER_TS8" --today "$TODAY"

# R7 companion: a KNOWN non_store_type does NOT fail.
REPO_TS8B="$TMPDIR_TEST/ts8b"
write_file "$REPO_TS8B/apps/web-platform/infra/dns.tf" <<'EOF'
resource "cloudflare_record" "app" {
  name = "app"
}
EOF
LEDGER_TS8B="$TMPDIR_TEST/ts8b-ledger.json"
write_file "$LEDGER_TS8B" <<'EOF'
{
  "schema_version": 1,
  "store_classes": {},
  "non_store_types": ["cloudflare_record"],
  "non_iac_stores": [],
  "stores": [],
  "connections": []
}
EOF
run_case "TS-8 companion: known non_store_type does NOT fail" 0 \
  --repo-sweep --repo-root "$REPO_TS8B" --ledger "$LEDGER_TS8B" --today "$TODAY"

# ---------------------------------------------------------------------------
# TS-15 (R1 headline): row `store: hcloud_volume.workspaces, mechanism: luks`
# whose device_binding cites the workspaces_luks apparatus (mapper `workspaces`)
# but volume/attachment are the PLAINTEXT workspaces -> FAIL: citation belongs
# to a different volume.
# ---------------------------------------------------------------------------
REPO_TS15="$TMPDIR_TEST/ts15"
mk_workspaces_repo "$REPO_TS15"
LEDGER_TS15="$TMPDIR_TEST/ts15-ledger.json"
{
  echo '{'
  echo '  "schema_version": 1,'
  echo '  "store_classes": { "hcloud_volume": { "kind": "guest-luks-volume", "mechanisms": ["luks"] } },'
  echo '  "non_store_types": ["hcloud_volume_attachment", "random_password", "doppler_secret"],'
  echo '  "non_iac_stores": [],'
  echo '  "stores": ['
  mk_workspaces_row "hcloud_volume.workspaces_luks" "hcloud_volume_attachment.workspaces_luks"
  echo '    ,'
  mk_workspaces_row "hcloud_volume.workspaces" "hcloud_volume_attachment.workspaces"
  echo '  ],'
  echo '  "connections": []'
  echo '}'
} > "$LEDGER_TS15"

# ---------------------------------------------------------------------------
# AC33 (real-repo calibration): a synthetic mirror of workspaces-cutover.sh's
# ACTUAL two-hop shape, found by running the detector against the real seed
# ledger — TS-15/TS-1 used a literal mapper or a single luksOpen and missed
# this. The real file has: (1) a `MAPPER_NAME="${WORKSPACES_MAPPER_NAME:-
# workspaces}"` assignment on its own line, (2) the mapper-bearing luksOpen
# wrapped with a trailing shell line-continuation backslash, and (3) a SECOND,
# EARLIER-OR-LATER sibling `luksOpen --test-passphrase` escrow probe with NO
# mapper operand at all (device-only). A first-match-only scan either locks
# onto the wrong site or aborts entirely on the continuation backslash.
# ---------------------------------------------------------------------------
REPO_AC33="$TMPDIR_TEST/ac33"
write_file "$REPO_AC33/apps/web-platform/infra/workspaces-luks.tf" <<'EOF'
resource "random_password" "workspaces_luks" {
  length  = 40
  special = false
}

resource "doppler_secret" "workspaces_luks_key" {
  project = "soleur"
  config  = "prd_workspaces_luks"
  name    = "WORKSPACES_LUKS_KEY"
  value   = random_password.workspaces_luks.result
}

resource "hcloud_volume" "workspaces_luks" {
  name = "soleur-web-platform-data-luks"
}

resource "hcloud_volume_attachment" "workspaces_luks" {
  volume_id = hcloud_volume.workspaces_luks.id
  server_id = hcloud_server.web.id
}
EOF
write_file "$REPO_AC33/apps/web-platform/infra/workspaces-cutover.sh" <<'EOF'
#!/usr/bin/env bash
MAPPER_NAME="${WORKSPACES_MAPPER_NAME:-workspaces}"
MAPPER="/dev/mapper/${MAPPER_NAME}"

prepare_luks_target() {
  KEY="$(read_key)"
  [ "$DRY_RUN" = "1" ] || printf '%s' "$KEY" | cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$FRESH_DEV" \
    || die "luksFormat failed"
  printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$FRESH_DEV" "$MAPPER_NAME" \
    || die "luksOpen failed"
}

escrow_proof() {
  # A SIBLING luksOpen with NO mapper operand -- a passphrase test only.
  if printf '%s' "$KEY" | cryptsetup luksOpen --test-passphrase --key-file - "$FRESH_DEV" >/dev/null 2>&1; then
    log "escrow proof OK"
  fi
}
EOF
write_file "$REPO_AC33/apps/web-platform/infra/soleur-host-bootstrap.sh" <<'EOF'
#!/bin/sh
MOUNT=/mnt/data
MAPPER=/dev/mapper/workspaces
EOF
LEDGER_AC33="$TMPDIR_TEST/ac33-ledger.json"
write_file "$LEDGER_AC33" <<'EOF'
{
  "schema_version": 1,
  "store_classes": { "hcloud_volume": { "kind": "guest-luks-volume", "mechanisms": ["luks"] } },
  "non_store_types": ["hcloud_volume_attachment", "random_password", "doppler_secret"],
  "non_iac_stores": [],
  "stores": [
    {
      "store": "hcloud_volume.workspaces_luks",
      "kind": "guest-luks-volume",
      "device_binding": {
        "volume": "hcloud_volume.workspaces_luks",
        "attachment": "hcloud_volume_attachment.workspaces_luks",
        "mapper": "workspaces"
      },
      "at_rest": {
        "mechanism": "luks",
        "evidence": "apps/web-platform/infra/workspaces-cutover.sh",
        "defends_against": "a seized or RMA'd disk; a raw volume snapshot",
        "does_not_defend": "a leaked service-role credential or a compromised host with the volume already unlocked",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no host probe in this fixture"
      }
    }
  ],
  "connections": []
}
EOF
run_case_reports "AC33 real-repo-shaped two-hop mapper (line-continuation + sibling --test-passphrase) certifies" 0 \
  "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_AC33" --ledger "$LEDGER_AC33" --today "$TODAY"

run_case_reports "TS-15 plaintext workspaces citing workspaces_luks apparatus -> FAIL (different volume)" 1 \
  "citation belongs to a different volume" \
  --repo-sweep --repo-root "$REPO_TS15" --ledger "$LEDGER_TS15" --today "$TODAY"

# Companion: the REAL workspaces_luks row, in the SAME ledger, independently
# PASSes (proves the false-PASS blocker doesn't also false-FAIL the legitimate
# row) — exit is still 1 overall (the sibling row fails), but the failing-line
# set must NOT include a message naming workspaces_luks.
out_ts15="$(python3 "$SUT_EXEC" --repo-sweep --repo-root "$REPO_TS15" --ledger "$LEDGER_TS15" --today "$TODAY" 2>&1 || true)"
if grep -q 'FAIL:.*hcloud_volume\.workspaces_luks ' <<<"$out_ts15"; then
  fail "TS-15 companion: workspaces_luks row must not independently FAIL" "found a FAIL line naming workspaces_luks: $out_ts15"
else
  pass "TS-15 companion: workspaces_luks row must not independently FAIL"
fi

# TS-15b (Doppler-free disposable LUKS rehearsal): random_password explicitly wired into
# templatefile(..., luks_passphrase = random_password.<name>.result) passes; an unrelated
# random_password without that templatefile binding still fails closed.
REPO_TS15B="$TMPDIR_TEST/ts15b"
write_file "$REPO_TS15B/infra/rehearsal/rehearsal.tf" <<'EOF'
resource "random_password" "web1_rehearsal_luks" {
  length  = 48
  special = false
}
resource "hcloud_volume" "web1_rehearsal_luks" {
  name   = "soleur-web1-luks-rehearsal-1-luks"
  format = null
}
locals {
  ud = templatefile("${path.module}/cloud-init-seed.sh", {
    luks_passphrase = random_password.web1_rehearsal_luks.result
  })
}
resource "hcloud_volume_attachment" "web1_rehearsal_luks" {
  volume_id = hcloud_volume.web1_rehearsal_luks.id
  server_id = hcloud_server.rehearsal[0].id
}
EOF
write_file "$REPO_TS15B/apps/web-platform/infra/workspaces-cutover.sh" <<'EOF'
#!/usr/bin/env bash
cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$DEV"
cryptsetup luksOpen --key-file - "$DEV" workspaces
MAPPER=/dev/mapper/workspaces
MOUNT=/mnt/data
EOF
LEDGER_TS15B="$TMPDIR_TEST/ts15b-ledger.json"
write_file "$LEDGER_TS15B" <<'EOF'
{
  "schema_version": 1,
  "store_classes": { "hcloud_volume": { "kind": "guest-luks-volume", "mechanisms": ["luks"] } },
  "non_store_types": ["hcloud_volume_attachment", "random_password"],
  "non_iac_stores": [],
  "stores": [
    {
      "store": "hcloud_volume.web1_rehearsal_luks",
      "kind": "guest-luks-volume",
      "device_binding": {
        "volume": "hcloud_volume.web1_rehearsal_luks",
        "attachment": "hcloud_volume_attachment.web1_rehearsal_luks",
        "mapper": "workspaces"
      },
      "at_rest": {
        "mechanism": "luks",
        "evidence": "infra/rehearsal/rehearsal.tf",
        "defends_against": "seized rehearsal volume",
        "does_not_defend": "live unlocked rehearsal host",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:rehearsal not yet run"
      }
    }
  ],
  "connections": []
}
EOF
run_case_reports "TS-15b Doppler-free rehearsal random_password+templatefile luks_passphrase binding -> PASS" 0 \
  "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_TS15B" --ledger "$LEDGER_TS15B" --today "$TODAY"

REPO_TS15C="$TMPDIR_TEST/ts15c"
cp -R "$REPO_TS15B" "$REPO_TS15C"
write_file "$REPO_TS15C/infra/rehearsal/rehearsal.tf" <<'EOF'
resource "random_password" "unrelated_secret" {
  length = 32
}
resource "hcloud_volume" "web1_rehearsal_luks" {
  name = "soleur-web1-luks-rehearsal-1-luks"
}
resource "hcloud_volume_attachment" "web1_rehearsal_luks" {
  volume_id = hcloud_volume.web1_rehearsal_luks.id
  server_id = hcloud_server.rehearsal[0].id
}
EOF
run_case_reports "TS-15c unrelated random_password without doppler_secret or luks_passphrase templatefile -> FAIL" 1 \
  "citation belongs to a different volume" \
  --repo-sweep --repo-root "$REPO_TS15C" --ledger "$LEDGER_TS15B" --today "$TODAY"

# ---------------------------------------------------------------------------
# TS-16: plaintext-exception with expires_on in the PAST -> FAIL expired
# ---------------------------------------------------------------------------
LEDGER_TS16="$TMPDIR_TEST/ts16-ledger.json"
mk_exception_ledger "$LEDGER_TS16" '{
          "justification": "Redis AOF encryption lands in a follow-up; the job payloads are short-lived",
          "tracking_issue": "#6600",
          "reevaluate_when": "when the Redis-to-LUKS cutover (mirrors #6588) ships",
          "expires_on": "2020-01-01"
        }'

run_case_reports "TS-16 plaintext-exception expires_on in the past -> FAIL expired" 1 "is in the past" \
  --repo-sweep --repo-root "$REPO_EXC" --ledger "$LEDGER_TS16" --today "$TODAY"

# ---------------------------------------------------------------------------
# TS-17: plaintext-exception disclosed_as a docs/legal fixture asserting
# "LUKS-encrypted" -> FAIL disclosed-as-encrypted (the exact #6588 join gap)
# ---------------------------------------------------------------------------
REPO_TS17="$TMPDIR_TEST/ts17"
write_file "$REPO_TS17/apps/web-platform/infra/inngest-redis.tf" <<'EOF'
resource "hcloud_volume" "inngest_redis" {
  name = "soleur-inngest-redis"
}
EOF
write_file "$REPO_TS17/docs/legal/privacy-policy.md" <<'EOF'
# Privacy Policy

## Job Queue Storage

In-flight job payloads are held in a LUKS-encrypted volume before processing.
EOF
LEDGER_TS17="$TMPDIR_TEST/ts17-ledger.json"
write_file "$LEDGER_TS17" <<'EOF'
{
  "schema_version": 1,
  "store_classes": { "hcloud_volume": { "kind": "guest-luks-volume", "mechanisms": ["luks", "plaintext-exception"] } },
  "non_store_types": [],
  "non_iac_stores": [],
  "stores": [
    {
      "store": "hcloud_volume.inngest_redis",
      "kind": "guest-luks-volume",
      "at_rest": {
        "mechanism": "plaintext-exception",
        "evidence": "no LUKS apparatus provisioned for this volume yet",
        "defends_against": "nothing at rest; the AOF is plaintext ext4",
        "does_not_defend": "a seized or RMA'd disk; a raw volume snapshot",
        "disclosed_as": "docs/legal/privacy-policy.md:Job Queue Storage",
        "live_verification": "unavailable:no probe in this fixture",
        "exception": {
          "justification": "Redis AOF encryption lands in a follow-up; the job payloads are short-lived",
          "tracking_issue": "#6600",
          "reevaluate_when": "when the Redis-to-LUKS cutover (mirrors #6588) ships",
          "expires_on": "2026-09-01"
        }
      }
    }
  ],
  "connections": []
}
EOF

run_case_reports "TS-17 disclosed_as asserts encryption for a plaintext-exception -> FAIL" 1 \
  "asserts encryption" \
  --repo-sweep --repo-root "$REPO_TS17" --ledger "$LEDGER_TS17" --today "$TODAY"

# ---------------------------------------------------------------------------
# TS-18: plaintext-exception disclosed_as an UNRESOLVABLE docs/legal anchor
# -> FAIL closed (a moved/bogus disclosure anchor must not pass silently; the
# review-found fail-open where resolve_disclosed_as()==None short-circuited).
# ---------------------------------------------------------------------------
LEDGER_TS18="$TMPDIR_TEST/ts18-ledger.json"
sed 's#docs/legal/privacy-policy.md:Job Queue Storage#docs/legal/privacy-policy.md:No Such Anchor Xyzzy#' \
  "$LEDGER_TS17" > "$LEDGER_TS18"
run_case_reports "TS-18 disclosed_as anchor does not resolve for a plaintext-exception -> FAIL closed" 1 \
  "does not resolve" \
  --repo-sweep --repo-root "$REPO_TS17" --ledger "$LEDGER_TS18" --today "$TODAY"

# ===========================================================================
# Mutation battery — each MB copies the SUT, sed-deletes ONE marked branch,
# and asserts the paired fixture (already proven FAIL above) flips to PASS.
# A mutation that does NOT flip its fixture means the branch was vacuous.
# ===========================================================================

# _make_mutated_overlay <mode: marker|sed> <key> <spec>: builds a *.py-only copy of
# scripts/lib/encryption_posture/ under $TMPDIR_TEST/mut_overlay_<key>/encryption_posture
# (never copying __pycache__), locates the exact single target file matching <spec>,
# mutates and py_compiles it, and prints the overlay root path on stdout.
# Returns: 0 on success, 10 if 0 or >1 files matched, 11 on SyntaxError after mutation.
_make_mutated_overlay() {
  local mode="$1" key="$2" spec="$3"
  local overlay="$TMPDIR_TEST/mut_overlay_${key}"
  local pkg_dst="$overlay/encryption_posture"
  if [[ -f "$overlay/.ready" ]]; then
    printf '%s\n' "$overlay"
    return 0
  fi
  rm -rf "$overlay"
  mkdir -p "$pkg_dst"
  cp "$SUT_PKG_DIR"/*.py "$pkg_dst/"
  local matched_files=() f bn
  local cand=("$pkg_dst"/*.py)
  if [[ "$mode" == "marker" ]]; then
    mapfile -t cand < <(grep -lF "# MUTATION-TARGET: ${spec} start" "$pkg_dst"/*.py)
  fi
  for f in ${cand[@]+"${cand[@]}"}; do
    bn="${f##*/}"
    if [[ "$mode" == "marker" ]]; then
      if grep -qF "# MUTATION-TARGET: ${spec} start" "$f"; then
        if ! grep -qF "# MUTATION-TARGET: ${spec} end" "$f"; then
          rm -rf "$overlay"
          return 12
        fi
      fi
      sed "/# MUTATION-TARGET: ${spec} start/,/# MUTATION-TARGET: ${spec} end/d" "$f" > "$TMPDIR_TEST/mut_overlay_${key}/encryption_posture/${bn}.mut"
    else
      sed -e "$spec" "$f" > "$TMPDIR_TEST/mut_overlay_${key}/encryption_posture/${bn}.mut"
    fi
    if ! cmp -s "$f" "$TMPDIR_TEST/mut_overlay_${key}/encryption_posture/${bn}.mut"; then
      mv "$TMPDIR_TEST/mut_overlay_${key}/encryption_posture/${bn}.mut" "$TMPDIR_TEST/mut_overlay_${key}/encryption_posture/${bn}"
      matched_files+=("$TMPDIR_TEST/mut_overlay_${key}/encryption_posture/${bn}")
    else
      rm -f "$TMPDIR_TEST/mut_overlay_${key}/encryption_posture/${bn}.mut"
    fi
  done
  if [[ "${#matched_files[@]}" -ne 1 ]]; then
    rm -rf "$overlay"
    return 10
  fi
  if ! python3 -c "import py_compile,sys; py_compile.compile(sys.argv[1], doraise=True)" "${matched_files[0]}" >/dev/null 2>&1; then
    rm -rf "$overlay"
    return 11
  fi
  rm -rf "$pkg_dst/__pycache__"
  touch "$overlay/.ready"
  printf '%s\n' "$overlay"
  return 0
}

run_mutation() {
  local mb="$1" marker="$2" repo="$3" ledger="$4"
  local base_rc=0
  python3 "$SUT_EXEC" --repo-sweep --repo-root "$repo" --ledger "$ledger" --today "$TODAY" >/dev/null 2>&1 || base_rc=$?
  if [[ "$base_rc" != "1" ]]; then
    fail "$mb baseline must FAIL before mutation" "baseline exit=$base_rc (expected 1) for $ledger"
    return
  fi
  local overlay="" mk_rc=0
  overlay="$(_make_mutated_overlay marker "marker_${marker}" "$marker")" || mk_rc=$?
  if [[ "$mk_rc" == "10" ]]; then
    fail "$mb ($marker) mutation must land" "marker matched 0 or >1 files under $SUT_PKG_DIR"
    return
  elif [[ "$mk_rc" == "11" ]]; then
    fail "$mb mutated script must still compile" "syntax error after deleting the branch ($marker)"
    return
  elif [[ "$mk_rc" != "0" ]]; then
    fail "$mb ($marker) overlay build failed" "rc=$mk_rc"
    return
  fi
  score_mutant "$mb" "$marker" "deleting the branch" "$overlay" "$repo" "$ledger"
}

# score_mutant <mb> <marker> <how> <overlay> <repo> <ledger>: the shared tail of run_mutation and
# run_mutation_sed. The mutant must exit 0 on a fixture the baseline FAILs under isolated PYTHONPATH.
score_mutant() {
  local mb="$1" marker="$2" how="$3" overlay="$4" repo="$5" ledger="$6"
  local mut_rc=0
  PYTHONPATH="$overlay" PYTHONDONTWRITEBYTECODE=1 \
    python3 "$SUT_EXEC" --repo-sweep --repo-root "$repo" --ledger "$ledger" --today "$TODAY" >/dev/null 2>&1 || mut_rc=$?
  if [[ "$mut_rc" == "0" ]]; then
    pass "$mb ($marker): ${how} flips FAIL->PASS (branch is load-bearing)"
  else
    fail "$mb ($marker): ${how} flips FAIL->PASS (branch is load-bearing)" \
      "mutated exit=$mut_rc (expected 0) — branch may be VACUOUS, or another independent check still fails"
  fi
}

# run_mutation_sed <mb> <sed-program> <repo> <ledger>: for a mutation a marker-span deletion
# cannot express (a reorder, a constant change). Same checks as run_mutation, plus the
# mutation must land in exactly one module under scripts/lib/encryption_posture/.
run_mutation_sed() {
  local mb="$1" program="$2" repo="$3" ledger="$4"
  local base_rc=0
  python3 "$SUT_EXEC" --repo-sweep --repo-root "$repo" --ledger "$ledger" --today "$TODAY" >/dev/null 2>&1 || base_rc=$?
  if [[ "$base_rc" != "1" ]]; then
    fail "$mb baseline must FAIL before mutation" "baseline exit=$base_rc (expected 1) for $ledger"
    return
  fi
  local key="sed_${mb//[^A-Za-z0-9]/_}"
  rm -rf "$TMPDIR_TEST/mut_overlay_${key}"
  local overlay="" mk_rc=0
  overlay="$(_make_mutated_overlay sed "$key" "$program")" || mk_rc=$?
  if [[ "$mk_rc" == "10" ]]; then
    fail "$mb mutation must land" "the sed program changed 0 or >1 files under $SUT_PKG_DIR"
    return
  elif [[ "$mk_rc" == "11" ]]; then
    fail "$mb mutated script must still compile" "syntax error after the edit (sed)"
    return
  elif [[ "$mk_rc" != "0" ]]; then
    fail "$mb overlay build failed" "rc=$mk_rc"
    return
  fi
  score_mutant "$mb" "sed" "the edit" "$overlay" "$repo" "$ledger"
}

# --- MB-1: delete the unledgered-store branch -> a dedicated TS-1-derived
# fixture (a second, ledgered-under-the-wrong-address resource) must regress.
# The floor check is deliberately UNAFFECTED (same total counts) so this
# isolates the per-address branch specifically. ---
REPO_MB1="$TMPDIR_TEST/mb1"
mk_git_data_base "$REPO_MB1"
cat >> "$REPO_MB1/apps/web-platform/infra/git-data-luks.tf" <<'EOF'

resource "hcloud_volume" "orphan_luks" {
  name = "soleur-orphan-luks-store"
}
EOF
LEDGER_MB1="$TMPDIR_TEST/mb1-ledger.json"
write_file "$LEDGER_MB1" <<'EOF'
{
  "schema_version": 1,
  "store_classes": { "hcloud_volume": { "kind": "guest-luks-volume", "mechanisms": ["luks", "plaintext-exception"] } },
  "non_store_types": ["hcloud_volume_attachment", "random_password", "doppler_secret"],
  "non_iac_stores": [],
  "stores": [
    {
      "store": "hcloud_volume.git_data_luks",
      "kind": "guest-luks-volume",
      "device_binding": {
        "volume": "hcloud_volume.git_data_luks",
        "attachment": "hcloud_volume_attachment.git_data_luks",
        "mapper": "git-data"
      },
      "at_rest": {
        "mechanism": "luks",
        "evidence": "apps/web-platform/infra/cloud-init-git-data.yml",
        "defends_against": "a seized or RMA'd disk; a raw volume snapshot",
        "does_not_defend": "a leaked service-role credential or a compromised host with the volume already unlocked",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no host probe in this fixture"
      }
    },
    {
      "store": "hcloud_volume.nonexistent_luks",
      "kind": "guest-luks-volume",
      "at_rest": {
        "mechanism": "plaintext-exception",
        "evidence": "decoy row for the MB-1 fixture -- not a real *.tf resource",
        "defends_against": "n/a -- fixture decoy row exercising the count-only floor path",
        "does_not_defend": "a leaked service-role credential or a compromised host with the volume already unlocked",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:fixture decoy row",
        "exception": {
          "justification": "fixture decoy row exercising the count-only positive-work floor",
          "tracking_issue": "#1",
          "reevaluate_when": "never -- fixture decoy row",
          "expires_on": "2026-09-01"
        }
      }
    }
  ],
  "connections": []
}
EOF
run_case_reports "MB-1 fixture baseline: orphan_luks unledgered -> FAIL" 1 "unledgered store hcloud_volume.orphan_luks" \
  --repo-sweep --repo-root "$REPO_MB1" --ledger "$LEDGER_MB1" --today "$TODAY"
run_mutation "MB-1" "MB-1" "$REPO_MB1" "$LEDGER_MB1"

# --- MB-2: delete the citation-resolution step (accept the row's word) ->
# TS-2 AND TS-3 must both regress. ---
run_mutation "MB-2/TS-2" "MB-2" "$REPO_TS2" "$LEDGER_TS2"
run_mutation "MB-2/TS-3" "MB-2" "$REPO_TS3" "$LEDGER_TS3"

# --- MB-3: delete the boilerplate ban-list -> TS-4 must regress. ---
run_mutation "MB-3" "MB-3" "$REPO_TS4" "$LEDGER_TS4"

# --- MB-4: delete the tracking_issue requirement -> TS-6 must regress. ---
run_mutation "MB-4" "MB-4" "$REPO_EXC" "$LEDGER_TS6"

# --- MB-5: change unknown-type handling from FAIL to SKIP -> TS-8 must regress. ---
run_mutation "MB-5" "MB-5" "$REPO_TS8" "$LEDGER_TS8"

# --- MB-8: delete the volume-identity binding check -> TS-15 must regress
# (the R1 headline mutation: without it, the plaintext workspaces row
# false-PASSes on its sibling's apparatus). ---
run_mutation "MB-8" "MB-8" "$REPO_TS15" "$LEDGER_TS15"

# --- MB-9: delete the expires_on check -> TS-16 must regress. ---
run_mutation "MB-9" "MB-9" "$REPO_EXC" "$LEDGER_TS16"

# --- MB-11: delete the disclosed_as check -> TS-17 must regress. ---
run_mutation "MB-11" "MB-11" "$REPO_TS17" "$LEDGER_TS17"

# --- MB-12: delete a non-IaC floor row -> must red. This is a LEDGER
# mutation, not a script mutation: it proves the floor is computed from the
# committed non_iac_stores catalog, never from the ledger's own row count. ---
REPO_MB12="$TMPDIR_TEST/mb12"  # deliberately empty: no apps/ dir at all
mkdir -p "$REPO_MB12"
LEDGER_MB12_OK="$TMPDIR_TEST/mb12-ok-ledger.json"
write_file "$LEDGER_MB12_OK" <<'EOF'
{
  "schema_version": 1,
  "store_classes": {},
  "non_store_types": [],
  "non_iac_stores": ["supabase.prd"],
  "stores": [
    {
      "store": "supabase.prd",
      "kind": "provider-db",
      "at_rest": {
        "mechanism": "provider-managed:Supabase-SOC2-Type-II",
        "evidence": "Supabase trust center compliance page",
        "attestation_url": "https://supabase.com/security",
        "retrieved_on": "2026-06-01",
        "defends_against": "a seized or decommissioned physical disk at the provider",
        "does_not_defend": "a leaked service-role key or an RLS bypass",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no probe in this fixture"
      }
    }
  ],
  "connections": []
}
EOF
LEDGER_MB12_BAD="$TMPDIR_TEST/mb12-bad-ledger.json"
write_file "$LEDGER_MB12_BAD" <<'EOF'
{
  "schema_version": 1,
  "store_classes": {},
  "non_store_types": [],
  "non_iac_stores": ["supabase.prd"],
  "stores": [],
  "connections": []
}
EOF
run_case_reports "MB-12 baseline: non-IaC row present -> PASS" 0 "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_MB12" --ledger "$LEDGER_MB12_OK" --today "$TODAY"
run_case_reports "MB-12: deleting the non-IaC store row -> FAIL positive-work floor" 1 \
  "positive-work floor" \
  --repo-sweep --repo-root "$REPO_MB12" --ledger "$LEDGER_MB12_BAD" --today "$TODAY"

# ===========================================================================
# Live-coverage floor (#6902 / ADR-141): an OPTIONAL top-level
# `live_coverage_floor` integer. When >= 1, the ledger must retain at least
# that many stores whose at_rest.live_verification == "available" — the one
# coverage regression (zeroing out ALL live-measurable at-rest coverage) worth
# blocking at PR time. It is a COUNT floor keyed on the ledger's own declared
# value, NOT an identity pin, and it NO-OPs when the field is absent/0 — so
# every fixture above (which omits the field) is unaffected. Hermetic: reads
# only the committed ledger. CTO ruling (Option D) recorded in ADR-141.
# ---------------------------------------------------------------------------
REPO_LCF="$TMPDIR_TEST/lcf"  # deliberately empty: provider-managed store, no apps/ tree
mkdir -p "$REPO_LCF"

# AC3 pass-case: live_coverage_floor:1 AND one store with live_verification
# "available" -> floor satisfied -> PASS. (Mirrors the MB-12 supabase shape,
# which passes every other check; only live_verification differs.)
LEDGER_LCF_OK="$TMPDIR_TEST/lcf-ok-ledger.json"
write_file "$LEDGER_LCF_OK" <<'EOF'
{
  "schema_version": 1,
  "live_coverage_floor": 1,
  "store_classes": {},
  "non_store_types": [],
  "non_iac_stores": ["supabase.prd"],
  "stores": [
    {
      "store": "supabase.prd",
      "kind": "provider-db",
      "at_rest": {
        "mechanism": "provider-managed:Supabase-SOC2-Type-II",
        "evidence": "Supabase trust center compliance page",
        "attestation_url": "https://supabase.com/security",
        "retrieved_on": "2026-06-01",
        "defends_against": "a seized or decommissioned physical disk at the provider",
        "does_not_defend": "a leaked service-role key or an RLS bypass",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "available"
      }
    }
  ],
  "connections": []
}
EOF
run_case_reports "AC3 live-coverage floor: floor=1 with >=1 available -> PASS" 0 "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_LCF" --ledger "$LEDGER_LCF_OK" --today "$TODAY"

# AC2 fail-case: identical ledger EXCEPT the single available row is flipped to
# a valid "unavailable:<reason>" form -> 0 available < floor 1 -> FAIL. Because
# live_verification feeds no other check (only the format validator), this is a
# SINGLE-CAUSE failure — the exact-needle contract (R10) holds.
LEDGER_LCF_BAD="$TMPDIR_TEST/lcf-bad-ledger.json"
write_file "$LEDGER_LCF_BAD" <<'EOF'
{
  "schema_version": 1,
  "live_coverage_floor": 1,
  "store_classes": {},
  "non_store_types": [],
  "non_iac_stores": ["supabase.prd"],
  "stores": [
    {
      "store": "supabase.prd",
      "kind": "provider-db",
      "at_rest": {
        "mechanism": "provider-managed:Supabase-SOC2-Type-II",
        "evidence": "Supabase trust center compliance page",
        "attestation_url": "https://supabase.com/security",
        "retrieved_on": "2026-06-01",
        "defends_against": "a seized or decommissioned physical disk at the provider",
        "does_not_defend": "a leaked service-role key or an RLS bypass",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:coverage-regression-fixture"
      }
    }
  ],
  "connections": []
}
EOF
run_case_reports "AC2 live-coverage floor: floor=1 with 0 available -> FAIL" 1 \
  "live-coverage floor" \
  --repo-sweep --repo-root "$REPO_LCF" --ledger "$LEDGER_LCF_BAD" --today "$TODAY"

# MB-13 non-vacuity: deleting the floor's fail branch flips the AC2-bad ledger
# FAIL->PASS, proving the branch is load-bearing (not a vacuous assertion).
run_mutation "MB-13" "MB-13" "$REPO_LCF" "$LEDGER_LCF_BAD"

# Floor-absent no-op: a ledger that OMITS live_coverage_floor entirely with 0
# available rows still PASSES (the field defaults to 0 -> floor inactive). This
# is why the 7+ existing all-unavailable PASS fixtures are unaffected.
LEDGER_LCF_ABSENT="$TMPDIR_TEST/lcf-absent-ledger.json"
write_file "$LEDGER_LCF_ABSENT" <<'EOF'
{
  "schema_version": 1,
  "store_classes": {},
  "non_store_types": [],
  "non_iac_stores": ["supabase.prd"],
  "stores": [
    {
      "store": "supabase.prd",
      "kind": "provider-db",
      "at_rest": {
        "mechanism": "provider-managed:Supabase-SOC2-Type-II",
        "evidence": "Supabase trust center compliance page",
        "attestation_url": "https://supabase.com/security",
        "retrieved_on": "2026-06-01",
        "defends_against": "a seized or decommissioned physical disk at the provider",
        "does_not_defend": "a leaked service-role key or an RLS bypass",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no probe in this fixture"
      }
    }
  ],
  "connections": []
}
EOF
run_case_reports "live-coverage floor absent (field omitted) + 0 available -> PASS (no-op)" 0 \
  "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_LCF" --ledger "$LEDGER_LCF_ABSENT" --today "$TODAY"

# --- Boundary coverage: prove the guard is a FLOOR (`available < floor`), not
# an equality pin (`!=`), and that it reads the DECLARED value (not a hardcoded
# 1). Without these, `< floor` -> `!= floor` and `floor -> literal 1` mutants
# survive (the fixtures above only ever evaluate at (floor,available) in
# {(1,1),(1,0),(0,0)}, where `<` and `!=` are indistinguishable). Derived DRY
# from LEDGER_LCF_OK so the store shape stays identical.

# Over-coverage: floor=1 with TWO available stores -> PASS (kills `!= floor`,
# which would false-FAIL legitimate over-coverage). The 2nd store also lifts the
# positive-work floor to 2, so it needs a 2nd non_iac_stores catalog entry.
LEDGER_LCF_OVER="$TMPDIR_TEST/lcf-over-ledger.json"
python3 - "$LEDGER_LCF_OK" "$LEDGER_LCF_OVER" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["live_coverage_floor"] = 1
s2 = json.loads(json.dumps(d["stores"][0]))
s2["store"] = "supabase.dr"
d["non_iac_stores"] = ["supabase.prd", "supabase.dr"]
d["stores"] = [d["stores"][0], s2]  # both live_verification: available
json.dump(d, open(sys.argv[2], "w"))
PY
run_case_reports "live-coverage floor: floor=1 with 2 available (over-coverage) -> PASS" 0 \
  "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_LCF" --ledger "$LEDGER_LCF_OVER" --today "$TODAY"

# Magnitude: floor=2 with only 1 available -> FAIL (proves the guard reads the
# declared value, not a hardcoded 1).
LEDGER_LCF_FLOOR2="$TMPDIR_TEST/lcf-floor2-ledger.json"
python3 - "$LEDGER_LCF_OK" "$LEDGER_LCF_FLOOR2" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["live_coverage_floor"] = 2   # 1 available store < 2
json.dump(d, open(sys.argv[2], "w"))
PY
run_case_reports "live-coverage floor: floor=2 with 1 available -> FAIL (magnitude)" 1 \
  "live-coverage floor" \
  --repo-sweep --repo-root "$REPO_LCF" --ledger "$LEDGER_LCF_FLOOR2" --today "$TODAY"

# --- Validator coverage for the OPTIONAL_TOP type/range gate. Without these,
# deleting `isinstance(lcf, bool)` (a JSON `true` read as floor 1) or the whole
# non-negative-integer branch (a negative floor accepted) both survive.

# bool `true` must be rejected (bool is an int subclass; the explicit guard
# stops it being read as 1).
LEDGER_LCF_BOOL="$TMPDIR_TEST/lcf-bool-ledger.json"
python3 - "$LEDGER_LCF_OK" "$LEDGER_LCF_BOOL" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["live_coverage_floor"] = True
json.dump(d, open(sys.argv[2], "w"))
PY
run_case_reports "live-coverage floor: bool true -> FAIL (non-negative integer)" 1 \
  "non-negative integer" \
  --repo-sweep --repo-root "$REPO_LCF" --ledger "$LEDGER_LCF_BOOL" --today "$TODAY"

# negative must be rejected.
LEDGER_LCF_NEG="$TMPDIR_TEST/lcf-neg-ledger.json"
python3 - "$LEDGER_LCF_OK" "$LEDGER_LCF_NEG" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["live_coverage_floor"] = -1
json.dump(d, open(sys.argv[2], "w"))
PY
run_case_reports "live-coverage floor: -1 -> FAIL (non-negative integer)" 1 \
  "non-negative integer" \
  --repo-sweep --repo-root "$REPO_LCF" --ledger "$LEDGER_LCF_NEG" --today "$TODAY"

# floor=0 present-and-valid -> PASS (OPTIONAL_TOP allowance is reachable; 0 is
# inactive so 0 available is fine).
LEDGER_LCF_ZERO="$TMPDIR_TEST/lcf-zero-ledger.json"
python3 - "$LEDGER_LCF_ABSENT" "$LEDGER_LCF_ZERO" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["live_coverage_floor"] = 0   # explicit 0, 0 available -> inactive -> PASS
json.dump(d, open(sys.argv[2], "w"))
PY
run_case_reports "live-coverage floor: explicit 0 + 0 available -> PASS (positive control)" 0 \
  "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_LCF" --ledger "$LEDGER_LCF_ZERO" --today "$TODAY"

# ===========================================================================
# Mode coverage: --check-templates, --json, graceful ledger-absent degrade,
# explicit --ledger error, hermeticity.
# ===========================================================================

# --check-templates SKIPs gracefully (exit 0) when the templates file is
# entirely absent.
REPO_NOTPL="$TMPDIR_TEST/notpl"
mkdir -p "$REPO_NOTPL"
run_case_reports "--check-templates SKIPs when the templates file is absent" 0 "not yet present" \
  --check-templates --repo-root "$REPO_NOTPL"

# --check-templates SKIPs gracefully when the file exists but the heading
# hasn't landed yet (Phase 5).
REPO_NOTPL2="$TMPDIR_TEST/notpl2"
write_file "$REPO_NOTPL2/plugins/soleur/skills/plan/references/plan-issue-templates.md" <<'EOF'
# Plan Issue Templates

## Observability

no Encryption Posture section here yet
EOF
run_case_reports "--check-templates SKIPs when the heading is absent" 0 "not yet present" \
  --check-templates --repo-root "$REPO_NOTPL2"

# --json emits the schema-validated ledger.
run_case_reports "--json emits parsed ledger JSON" 0 '"schema_version": 1' \
  --json --repo-root "$REPO_TS1" --ledger "$LEDGER_TS1"

# --json FAILs on a schema-invalid ledger.
LEDGER_BADSCHEMA="$TMPDIR_TEST/badschema-ledger.json"
write_file "$LEDGER_BADSCHEMA" <<'EOF'
{ "schema_version": 1, "store_classes": {}, "stores": [], "connections": [] }
EOF
run_case_reports "--json FAILs on schema-invalid ledger" 1 "ledger schema" \
  --json --repo-root "$REPO_TS1" --ledger "$LEDGER_BADSCHEMA"

# A MISSING default ledger FAILs (#6907). It used to degrade to "not yet
# seeded -> PASS" while the real ledger was a separate deliverable; once the
# sweep blocks merge through `test`, that degrade made `git rm` of the ledger a
# one-line bypass of the gate.
REPO_NOLEDGER="$TMPDIR_TEST/noledger"
mkdir -p "$REPO_NOLEDGER/scripts"
run_case_reports "repo-sweep FAILs when the default ledger is missing" 1 "ledger missing" \
  --repo-sweep --repo-root "$REPO_NOLEDGER"

# An EXPLICIT --ledger that doesn't exist is a hard error (exit 2) — distinct
# from the graceful default-path skip above.
run_case "explicit --ledger missing file -> exit 2" 2 \
  --repo-sweep --repo-root "$REPO_NOLEDGER" --ledger "$TMPDIR_TEST/does-not-exist.json"

# --report prints the parity table (in addition to the summary).
run_case_reports "--report prints the parity table" 0 "encryption-posture parity" \
  --repo-sweep --report --repo-root "$REPO_TS1" --ledger "$LEDGER_TS1" --today "$TODAY"

# Live calibration: if the real plan-issue-templates.md already carries the
# heading (Phase 5 may have landed independently of this PR), --check-templates
# must validate it cleanly — a real-content smoke test alongside the synthetic
# SKIP-path fixtures above.
REPO_TRUE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
run_case "--check-templates against the real repo tree does not error" 0 \
  --check-templates --repo-root "$REPO_TRUE_ROOT"

# Hermeticity (h): the SUT entrypoint and every submodule under scripts/lib/encryption_posture/
# (recursively) must never shell out to gh/curl or hit the network (with explicit module-count floor >= 7).
H1_BANNED_RE='gh api|subprocess\.run\(\s*\[.?(gh|curl)|urllib\.request|requests\.(get|post)|http\.client|socket\.'
mapfile -t H1_FILES < <(printf '%s\n' "$SUT"; find "$SUT_PKG_DIR" -type f -name '*.py' | sort)
if [[ "${#H1_FILES[@]}" -lt 8 ]]; then
  fail "H1 hermeticity: SUT + submodules floor (>= 7 modules)" "found only ${#H1_FILES[@]} file(s)"
elif grep -qE "$H1_BANNED_RE" "${H1_FILES[@]}"; then
  fail "H1 hermeticity: SUT contains no network/gh/curl calls" "found a banned token across $SUT or $SUT_PKG_DIR/*.py"
else
  pass "H1 hermeticity: SUT contains no network/gh/curl calls"
fi
# H1b synthetic proof: injecting socket. into a copied submodule drives the same H1 grep RED.
H1_PROBE_DIR="$TMPDIR_TEST/h1-probe"
mkdir -p "$H1_PROBE_DIR"
cp "$SUT_PKG_DIR/guards_providers.py" "$H1_PROBE_DIR/guards_providers.py"
printf '\n# synthetic mutation\n_x = socket.socket\n' >> "$H1_PROBE_DIR/guards_providers.py"
if grep -qE "$H1_BANNED_RE" "$SUT" "$H1_PROBE_DIR/guards_providers.py"; then
  pass "H1b hermeticity synthetic check: submodule socket. injection caught"
else
  fail "H1b hermeticity synthetic check: submodule socket. injection caught" "grep missed injected socket."
fi
rm -rf "$H1_PROBE_DIR"

# ===========================================================================
# #9372 / #9572 — the web-class (indexed) luks row. A `for_each` volume with its
# attachment indexed by [each.key], a key chain through the fresh-boot token, a pinned
# apparatus file. Every case below is a synthesized
# fixture (cq-test-fixtures-synthesized-only); each variant changes exactly ONE thing
# from the canonical web-class repo so a FAIL is attributable to that one guard.
# ===========================================================================

# mk_webclass_repo <dir> — web-1 (singleton luks row's apparatus) + web-2 (indexed).
mk_webclass_repo() {
  local d="$1" i="$1/apps/web-platform/infra"
  write_file "$i/variables.tf" <<'EOF'
variable "web_hosts" {
  description = "fixture host map"
  # A long comment block before the default, with a } and a # and a decoy web-9 = { x }
  type = map(object({ location = string, private_ip = string }))
  default = {
    "web-1" = { location = "hel1", private_ip = "10.0.1.10" }
    "web-2" = { location = "hel1", private_ip = "10.0.1.11" }
  }
}
EOF
  write_file "$i/server.tf" <<'EOF'
locals {
  plaintext_workspaces_hosts = { for k, v in var.web_hosts : k => v if k != "web-1" }
  host_scripts = [
    "soleur-host.sh",
    "workspaces-luks-provision.sh",
  ]
}

resource "hcloud_server" "web" {
  for_each = var.web_hosts
  name     = "web-${each.key}"
  user_data = templatefile("${path.module}/cloud-init.yml", {
    workspaces_volume_id             = contains(keys(local.plaintext_workspaces_hosts), each.key) ? hcloud_volume.workspaces[each.key].id : "retired-6604"
    workspaces_luks_fresh_boot_token = doppler_service_token.workspaces_luks_fresh_boot_web.key
  })
}

resource "hcloud_volume" "workspaces" {
  for_each = local.plaintext_workspaces_hosts
  name     = "soleur-data-${each.key}"
  # for_each key churn must not drop a volume
  lifecycle {
    prevent_destroy = true
  }
}

resource "hcloud_volume_attachment" "workspaces" {
  for_each  = local.plaintext_workspaces_hosts
  volume_id = hcloud_volume.workspaces[each.key].id
  server_id = hcloud_server.web[each.key].id
}
EOF
  write_file "$i/workspaces-luks-fresh-boot.tf" <<'EOF'
resource "doppler_config" "workspaces_luks_web" {
  project     = "soleur"
  environment = "prd"
  name        = "prd_workspaces_luks_web"
}

resource "doppler_service_token" "workspaces_luks_fresh_boot_web" {
  project = "soleur"
  config  = doppler_config.workspaces_luks_web.name
  name    = "fresh-boot-web"
  access  = "read"
}
EOF
  write_file "$i/workspaces-luks-header-web.tf" <<'EOF'
resource "random_password" "workspaces_luks_web" {
  length  = 40
  special = false
}

resource "doppler_secret" "workspaces_luks_web_key" {
  project    = "soleur"
  config     = doppler_config.workspaces_luks_web.name
  name       = "WORKSPACES_LUKS_KEY"
  value      = random_password.workspaces_luks_web.result
  visibility = "masked"
}
EOF
  write_file "$i/workspaces-luks.tf" <<'EOF'
resource "random_password" "workspaces_luks" {
  length  = 40
  special = false
}

resource "doppler_secret" "workspaces_luks_key" {
  project = "soleur"
  config  = "prd_workspaces_luks"
  name    = "WORKSPACES_LUKS_KEY"
  value   = random_password.workspaces_luks.result
}

resource "hcloud_volume" "workspaces_luks" {
  name = "soleur-web-platform-data-luks"
}

resource "hcloud_volume_attachment" "workspaces_luks" {
  volume_id = hcloud_volume.workspaces_luks.id
  server_id = hcloud_server.web["web-1"].id
}
EOF
  write_file "$i/workspaces-cutover.sh" <<'EOF'
#!/usr/bin/env bash
MAPPER_NAME="${WORKSPACES_MAPPER_NAME:-workspaces}"
read_key() { doppler secrets get WORKSPACES_LUKS_KEY --plain --config prd_workspaces_luks; }
KEY="$(read_key)"
printf '%s' "$KEY" | cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$FRESH_DEV"
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$FRESH_DEV" "$MAPPER_NAME"
EOF
  write_file "$i/soleur-host-bootstrap.sh" <<'EOF'
#!/bin/sh
MOUNT=/mnt/data
MAPPER=/dev/mapper/workspaces
EOF
  write_file "$i/workspaces-luks-provision.sh" <<'EOF'
#!/usr/bin/env bash
# The format step (`cryptsetup luksFormat`) is reachable only through the chokepoints.
MAPPER_NAME=workspaces
MAPPER="/dev/mapper/$MAPPER_NAME"
FSTAB_LINE='/dev/mapper/workspaces /mnt/data ext4 defaults,nofail 0 2'
printf '%s' "$KEY" | cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$DEV" >/dev/null 2>"$ERRF"
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$DEV" "$MAPPER_NAME" >/dev/null 2>"$ERRF"
EOF
  write_file "$i/cloud-init.yml" <<'EOF'
runcmd:
  # the provisioner runs before anything writes under /mnt/data
  - /usr/local/bin/workspaces-luks-provision.sh
EOF
}

WC_APP='"apparatus": "apps/web-platform/infra/workspaces-luks-provision.sh",'
WC_KC='"key_chain": { "consumer": "hcloud_server.web", "token": "doppler_service_token.workspaces_luks_fresh_boot_web", "secret": "doppler_secret.workspaces_luks_web_key", "password": "random_password.workspaces_luks_web" },'

# mk_webclass_ledger <out> [apparatus] [key_chain] — an argument that is
# passed EMPTY is an omission; an argument that is not passed takes the canonical value.
mk_webclass_ledger() {
  local out="$1" app="${2-$WC_APP}" kc="${3-$WC_KC}"
  write_file "$out" <<EOF
{
  "schema_version": 1,
  "store_classes": { "hcloud_volume": { "kind": "guest-luks-volume", "mechanisms": ["luks"] } },
  "non_store_types": ["hcloud_volume_attachment", "random_password", "doppler_secret", "doppler_service_token", "doppler_config", "hcloud_server"],
  "non_iac_stores": [],
  "stores": [
$(mk_workspaces_row "hcloud_volume.workspaces_luks" "hcloud_volume_attachment.workspaces_luks"),
    {
      "store": "hcloud_volume.workspaces",
      "kind": "guest-luks-volume",
      "device_binding": {
        "volume": "hcloud_volume.workspaces",
        "attachment": "hcloud_volume_attachment.workspaces",
        $app
        $kc
        "mapper": "workspaces"
      },
      "at_rest": {
        "mechanism": "luks",
        "evidence": "apps/web-platform/infra/workspaces-luks-provision.sh",
        "defends_against": "a seized or RMA'd disk; a raw volume snapshot",
        "does_not_defend": "a leaked service-role credential or a compromised host with the volume already unlocked",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no host probe in this fixture"
      }
    }
  ],
  "connections": []
}
EOF
}

# wc_variant <name> — a copy of the canonical repo to edit in place.
wc_variant() {
  local dst="$TMPDIR_TEST/wc-$1"
  cp -r "$WC" "$dst"
  printf '%s' "$dst"
}
INFRA=apps/web-platform/infra

WC="$TMPDIR_TEST/wc-canonical"
mk_webclass_repo "$WC"
WC_LEDGER="$TMPDIR_TEST/wc-canonical-ledger.json"
mk_webclass_ledger "$WC_LEDGER"

run_case_reports "WC-1 canonical web-class row (indexed binding, key chain, apparatus) -> PASS" 0 \
  "encryption-posture:" --repo-sweep --repo-root "$WC" --ledger "$WC_LEDGER" --today "$TODAY"

# Guard 1 - indexed volume binding ------------------------------------------------
V="$(wc_variant lit-index)"
sed -i 's/^\(  volume_id = \)hcloud_volume.workspaces\[each.key\].id/\1hcloud_volume.workspaces["web-1"].id/' "$V/$INFRA/server.tf"
run_case_reports "WC-2 attachment indexed by a literal key -> FAIL does not attach" 1 "does not attach" \
  --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

V_FE="$(wc_variant foreach-differs)"
sed -i '/resource "hcloud_volume_attachment" "workspaces"/,/^}/ s/for_each  = local.plaintext_workspaces_hosts/for_each  = var.web_hosts/' "$V_FE/$INFRA/server.tf"
run_case_reports "WC-3 attachment and volume for_each differ -> FAIL identical for_each" 1 "make them the same expression" \
  --repo-sweep --repo-root "$V_FE" --ledger "$WC_LEDGER" --today "$TODAY"

V="$(wc_variant decoy-foreach)"
sed -i '/resource "hcloud_volume_attachment" "workspaces"/,/^}/ s|^  server_id = \(.*\)$|  server_id = \1\n  # for_each = local.some_other_expression\n  tags = "for_each = local.some_other_expression"|' "$V/$INFRA/server.tf"
run_case_reports "WC-4 a commented and a quoted for_each decoy do not count -> PASS" 0 "encryption-posture:" \
  --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

V="$(wc_variant nested-foreach)"
sed -i '/resource "hcloud_volume_attachment" "workspaces"/,/^}/ s|^  server_id = \(.*\)$|  server_id = \1\n  timeouts {\n    for_each = local.plaintext_workspaces_hosts\n  }|' "$V/$INFRA/server.tf"
run_case_reports "WC-5 a for_each inside a nested block -> FAIL fail closed" 1 "nested block" \
  --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

V="$(wc_variant dup-decl)"
write_file "$V/apps/aaa/infra/server.tf" <<'EOF'
resource "hcloud_volume_attachment" "workspaces" {
  for_each  = local.plaintext_workspaces_hosts
  volume_id = hcloud_volume.workspaces[each.key].id
  server_id = hcloud_server.web[each.key].id
}
EOF
run_case_reports "WC-6 a decoy attachment declared in an earlier directory -> FAIL declared more than once" 1 \
  "the binding is ambiguous" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

V="$(wc_variant renamed-local)"
sed -i 's/plaintext_workspaces_hosts/web2_only_hosts/g' "$V/$INFRA/server.tf"
run_case_reports "WC-7 a differently named for_each local, identical on both blocks -> PASS (non-canonical)" 0 \
  "encryption-posture:" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

# Guard 2 - key chain and password uniqueness --------------------------------------
V_TOK="$(wc_variant token-config)"
sed -i 's/config  = doppler_config.workspaces_luks_web.name/config  = "prd_workspaces_luks"/' "$V_TOK/$INFRA/workspaces-luks-fresh-boot.tf"
run_case_reports "WC-8 token config differs from the secret config -> FAIL key_chain token config" 1 \
  "key_chain token config" --repo-sweep --repo-root "$V_TOK" --ledger "$WC_LEDGER" --today "$TODAY"

V_SEC="$(wc_variant secret-value)"
sed -i 's/value      = random_password.workspaces_luks_web.result/value      = random_password.workspaces_luks_other.result/' "$V_SEC/$INFRA/workspaces-luks-header-web.tf"
run_case_reports "WC-9 secret value is not the keyed password -> FAIL key_chain secret value" 1 \
  "key_chain secret value" --repo-sweep --repo-root "$V_SEC" --ledger "$WC_LEDGER" --today "$TODAY"

V_UNI="$(wc_variant uniq)"
sed -i 's/random_password.workspaces_luks_web.result/random_password.workspaces_luks.result/' "$V_UNI/$INFRA/workspaces-luks-header-web.tf"
LEDGER_UNI="$TMPDIR_TEST/wc-uniq-ledger.json"
mk_webclass_ledger "$LEDGER_UNI" "$WC_APP" "${WC_KC//random_password.workspaces_luks_web/random_password.workspaces_luks}"
run_case_reports "WC-10 one random_password claimed by two luks rows -> FAIL claimed by more than one luks row" 1 \
  "claimed by more than one luks row" --repo-sweep --repo-root "$V_UNI" --ledger "$LEDGER_UNI" --today "$TODAY"

V="$(wc_variant chain-comment)"
sed -i 's|^\(    workspaces_volume_id .*\)"retired-6604"$|    # canonical: \1"retired-6604"\n    workspaces_volume_id = hcloud_volume.workspaces["web-2"].id|' "$V/$INFRA/server.tf"
run_case_reports "WC-11 the canonical consumer line only in a comment -> FAIL key_chain consumer" 1 \
  "user_data does not carry" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

# Guard 2/3/4 - mandatory when indexed ---------------------------------------------
V_NA="$(wc_variant no-apparatus)"
LEDGER_NA="$TMPDIR_TEST/wc-no-apparatus-ledger.json"
mk_webclass_ledger "$LEDGER_NA" ""
run_case_reports "WC-12 indexed row without apparatus -> FAIL requires apparatus" 1 "requires apparatus" \
  --repo-sweep --repo-root "$V_NA" --ledger "$LEDGER_NA" --today "$TODAY"

# The row without key_chain must be otherwise valid: a decoy secret pair sits in server.tf, so the
# same-file pair check alone would PASS it (the #6588 false-PASS shape).
V_NK="$(wc_variant no-keychain)"
assert_fixture_dir "$V_NK"
cat >> "$V_NK/$INFRA/server.tf" <<'EOF'

resource "random_password" "decoy" {
  length = 40
}

resource "doppler_secret" "decoy" {
  project = "soleur"
  config  = "prd_decoy"
  name    = "DECOY"
  value   = random_password.decoy.result
}
EOF
LEDGER_NK="$TMPDIR_TEST/wc-no-keychain-ledger.json"
mk_webclass_ledger "$LEDGER_NK" "$WC_APP" ""
run_case_reports "WC-13 indexed row without key_chain -> FAIL requires key_chain" 1 "requires key_chain" \
  --repo-sweep --repo-root "$V_NK" --ledger "$LEDGER_NK" --today "$TODAY"

# Guard 3 - apparatus pinned to the provisioner file --------------------------------
V="$(wc_variant app-cutover)"
sed -i 's|^    "workspaces-luks-provision.sh",|    "workspaces-luks-provision.sh",\n    "workspaces-cutover.sh",|' "$V/$INFRA/server.tf"
assert_fixture_dir "$V"
printf '  - /usr/local/bin/workspaces-cutover.sh\n' >> "$V/$INFRA/cloud-init.yml"
LEDGER_AC="$TMPDIR_TEST/wc-app-cutover-ledger.json"
mk_webclass_ledger "$LEDGER_AC" '"apparatus": "apps/web-platform/infra/workspaces-cutover.sh",'
run_case_reports "WC-15 apparatus pinned to web-1's cutover script -> FAIL no mount evidence in the pinned file" 1 \
  "mount evidence in the pinned apparatus" --repo-sweep --repo-root "$V" --ledger "$LEDGER_AC" --today "$TODAY"

V="$(wc_variant mapper-rename)"
sed -i 's/^MAPPER_NAME=workspaces$/MAPPER_NAME=other/' "$V/$INFRA/workspaces-luks-provision.sh"
run_case_reports "WC-16 the provisioner opens a different mapper -> FAIL pinned apparatus does not resolve" 1 \
  "does not resolve a cryptsetup luksFormat+luksOpen site" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

V="$(wc_variant decoy-apparatus)"
assert_fixture_dir "$V"
cp "$V/$INFRA/workspaces-luks-provision.sh" "$V/$INFRA/workspaces-luks-decoy.sh"
LEDGER_DA="$TMPDIR_TEST/wc-decoy-app-ledger.json"
mk_webclass_ledger "$LEDGER_DA" '"apparatus": "apps/web-platform/infra/workspaces-luks-decoy.sh",'
run_case_reports "WC-17 a decoy apparatus no host script list or cloud-init names -> FAIL not installed" 1 \
  "not installed by the consumer" --repo-sweep --repo-root "$V" --ledger "$LEDGER_DA" --today "$TODAY"

V="$(wc_variant comment-apparatus)"
write_file "$V/$INFRA/workspaces-luks-provision.sh" <<'EOF'
#!/usr/bin/env bash
# MAPPER_NAME=workspaces
# cryptsetup luksFormat --batch-mode "$DEV"
# cryptsetup luksOpen --key-file - "$DEV" "$MAPPER_NAME"
# FSTAB_LINE='/dev/mapper/workspaces /mnt/data ext4 defaults,nofail 0 2'
echo nothing
EOF
run_case_reports "WC-18 apparatus text only in comments -> FAIL pinned apparatus does not resolve" 1 \
  "does not resolve a cryptsetup luksFormat+luksOpen site" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

LEDGER_TWO="$TMPDIR_TEST/wc-two-pin-ledger.json"
mk_webclass_ledger "$LEDGER_TWO"
python3 - "$LEDGER_TWO" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["stores"][0]["device_binding"]["apparatus"] = "apps/web-platform/infra/workspaces-luks-provision.sh"
json.dump(d, open(p, "w"), indent=2)
PY
run_case_reports "WC-19 two rows pin one apparatus file -> FAIL pinned by more than one row" 1 \
  "pinned by more than one row" --repo-sweep --repo-root "$WC" --ledger "$LEDGER_TWO" --today "$TODAY"

# The #6588 false-PASS construction: the flipped row pointed at web-1's volume and attachment.
LEDGER_FP="$TMPDIR_TEST/wc-false-pass-ledger.json"
mk_webclass_ledger "$LEDGER_FP" "" ""
python3 - "$LEDGER_FP" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
db = d["stores"][1]["device_binding"]
db["volume"] = "hcloud_volume.workspaces_luks"
db["attachment"] = "hcloud_volume_attachment.workspaces_luks"
json.dump(d, open(p, "w"), indent=2)
PY
run_case_reports "WC-25 the flipped row pointed at web-1's volume and attachment -> FAIL volume must equal the store" 1 \
  "must equal the store" --repo-sweep --repo-root "$WC" --ledger "$LEDGER_FP" --today "$TODAY"

# Validator shape checks: a malformed new key FAILs instead of raising.
LEDGER_BAD="$TMPDIR_TEST/wc-bad-shape-ledger.json"
mk_webclass_ledger "$LEDGER_BAD" "$WC_APP" '"key_chain": "not-an-object",'
run_case_reports "WC-26 a malformed key_chain shape -> FAIL ledger schema (no traceback)" 1 \
  "ledger schema" --repo-sweep --repo-root "$WC" --ledger "$LEDGER_BAD" --today "$TODAY"

V_M3="$(wc_variant web3)"
sed -i 's|^    "web-2" = \(.*\)$|    "web-2" = \1\n    "web-3" = { location = "hel1", private_ip = "10.0.1.12" }|' "$V_M3/$INFRA/variables.tf"

# Host-map multiplicity. The row attests web-2 only; the linter does not parse the for_each
# comprehension (the plan's slim form: a resolver for it exceeded its 40-line budget), so THIS suite is
# what turns a new web host key red until the ledger row is re-attested for it. The extractor is
# proven on a fixture that adds web-3 (positive control) before it is trusted on the real tree.
HOST_MAP_PY="$TMPDIR_TEST/host-map-instances.py"
cat > "$HOST_MAP_PY" <<'PY'
import importlib.util, json, re, sys
from pathlib import Path
infra, sut = Path(sys.argv[1]), sys.argv[2]
spec = importlib.util.spec_from_file_location("sut", sut)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
code, skel = mod.hcl_views((infra / "variables.tf").read_text())
vm = re.search(r'variable\s+"web_hosts"\s*\{', code)
dm = re.compile(r"(?<![\w.])default\s*=\s*\{").search(skel, vm.end())
depth, flat = 0, []
for i in range(dm.end() - 1, len(skel)):
    depth += (skel[i] == "{") - (skel[i] == "}")
    if depth == 0:
        break
    flat.append(code[i] if depth == 1 else " ")
keys = {a or b for a, b in re.findall(r'"([^"]+)"\s*=|\b([A-Za-z_][\w-]*)\s*=', "".join(flat))}
srv = mod.hcl_views((infra / "server.tf").read_text())[0]
loc = re.search(
    r'(?m)^\s*plaintext_workspaces_hosts\s*=\s*\{\s*for\s+k\s*,\s*v\s+in\s+var\.web_hosts\s*:\s*k\s*=>\s*v\s+if\s+(.+?)\s*\}\s*$',
    srv,
)
excluded = set(re.findall(r'k\s*!=\s*"([^"]+)"', loc.group(1))) if loc else {"__shape_not_recognised__"}
print(json.dumps(sorted(keys - excluded)))
PY
host_map_instances() { python3 "$HOST_MAP_PY" "$1/apps/web-platform/infra" "$SUT"; }
HM_CANON="$(host_map_instances "$WC")"
if [[ "$HM_CANON" == '["web-2"]' ]]; then pass "WC-27 host-map extractor: the canonical fixture yields exactly web-2"; else fail "WC-27 host-map extractor: the canonical fixture yields exactly web-2" "got $HM_CANON"; fi
HM_WEB3="$(host_map_instances "$V_M3")"
if [[ "$HM_WEB3" == '["web-2", "web-3"]' ]]; then pass "WC-28 host-map extractor sees a new web-3 key (positive control)"; else fail "WC-28 host-map extractor sees a new web-3 key (positive control)" "got $HM_WEB3"; fi
HM_REAL="$(host_map_instances "$REPO_TRUE_ROOT")"
if [[ "$HM_REAL" == '["web-2"]' ]]; then
  pass "WC-29 the real host map minus web-1 is exactly web-2 (the instances the hcloud_volume.workspaces row attests)"
else
  fail "WC-29 the real host map minus web-1 is exactly web-2 (the instances the hcloud_volume.workspaces row attests)" \
    "got $HM_REAL -> a web host key was added or removed: re-attest the hcloud_volume.workspaces ledger row (apparatus, key_chain, probe coverage) for it before changing this expectation"
fi

# --- design-review round: the guards added after the simplicity and architecture seats ------------------

# WC-30 (real tree): the real ledger with the hcloud_volume.workspaces row flipped to luks passes the
# linter against the REAL Terraform and provisioner. This is the only case that exercises the key-chain
# seam (server.tf lines, the fresh-boot token, the cloud-init invocation) on the real files, so an
# innocent rename there turns THIS suite red instead of surprising the flip PR. After the flip it is
# idempotent (it rewrites the row to the same shape).
LEDGER_REALFLIP="$TMPDIR_TEST/real-flipped-ledger.json"
python3 - "$REPO_TRUE_ROOT/scripts/encryption-posture-ledger.json" "$LEDGER_REALFLIP" <<'PY'
import json, sys
ledger = json.load(open(sys.argv[1]))
found = 0
for row in ledger["stores"]:
    if row["store"] == "hcloud_volume.workspaces":
        found += 1
        row["device_binding"] = {
            "volume": "hcloud_volume.workspaces",
            "attachment": "hcloud_volume_attachment.workspaces",
            "mapper": "workspaces",
            "apparatus": "apps/web-platform/infra/workspaces-luks-provision.sh",
            "key_chain": {
                "consumer": "hcloud_server.web",
                "token": "doppler_service_token.workspaces_luks_fresh_boot_web",
                "secret": "doppler_secret.workspaces_luks_web_key",
                "password": "random_password.workspaces_luks_web",
            },
        }
        row["at_rest"]["mechanism"] = "luks"
        row["at_rest"]["live_verification"] = "available"
        row["at_rest"]["disclosed_as"] = "not-publicly-claimed"
        row["at_rest"].pop("exception", None)
if found != 1:
    sys.exit("WC-30: the hcloud_volume.workspaces row was not found exactly once in the real ledger")
json.dump(ledger, open(sys.argv[2], "w"), indent=2)
PY
# The sweep date is DERIVED from the real ledger: max(latest exception expires_on minus 90 days,
# latest stores[].at_rest.retrieved_on, latest providers[].retrieved_on). Whenever the CI sweep
# passes on the real date R, every expires_on is >= R and <= R+90 and every retrieved_on is <= R,
# so this date D satisfies max(expires_on - 90d, retrieved_on) <= D <= R <= min(expires_on).
# (#8620), and every check that tightens as the date moves later (R9's 365-day attestation age)
# is no stricter at D than at R. The suite never reads the wall clock, so it cannot redden by
# itself on an expiry day; --repo-sweep in ci.yml stays the only real-time gate. ::warning::
# lines may appear here, so the case asserts the rc and the count, not silence.
WC30_TODAY="$(python3 - "$REPO_TRUE_ROOT/scripts/encryption-posture-ledger.json" "$TODAY" <<'PY'
import datetime, json, sys
led = json.load(open(sys.argv[1]))
dates = [r["at_rest"]["exception"]["expires_on"] for r in led["stores"] if "exception" in r.get("at_rest", {})]
dates += [c["in_transit"]["exception"]["expires_on"] for c in led["connections"] if "exception" in c.get("in_transit", {})]
dates += [c["in_transit"]["pqc_exception"]["expires_on"] for c in led["connections"] if "pqc_exception" in c.get("in_transit", {})]
candidates = []
if dates:
    candidates.append(datetime.date.fromisoformat(max(dates)) - datetime.timedelta(days=90))
for r in led["stores"]:
    ro = r.get("at_rest", {}).get("retrieved_on")
    if ro:
        candidates.append(datetime.date.fromisoformat(ro))
for p in led.get("providers", []):
    ro = p.get("retrieved_on")
    if ro:
        candidates.append(datetime.date.fromisoformat(ro))
print(max(candidates).isoformat() if candidates else sys.argv[2])
PY
)"
run_case_reports "WC-30 the real ledger with the web-2 row flipped to luks passes on the REAL tree (--today $WC30_TODAY)" 0 \
  "0 failing checks" --repo-sweep --repo-root "$REPO_TRUE_ROOT" --ledger "$LEDGER_REALFLIP" --today "$WC30_TODAY"

# WC-31: the attachment binds a different host than the key chain's consumer.
V_SID="$(wc_variant server-id)"
sed -i 's/server_id = hcloud_server.web\[each.key\].id/server_id = hcloud_server.other[each.key].id/' "$V_SID/$INFRA/server.tf"
run_case_reports "WC-31 the attachment binds a different host than the consumer -> FAIL not the host the attachment binds" 1 \
  "is not the host the attachment binds" --repo-sweep --repo-root "$V_SID" --ledger "$WC_LEDGER" --today "$TODAY"

# WC-32: a commented-out singleton volume_id above a wrapped live one must not satisfy the singleton
# binding (the indexed arm is skipped for `try(...)`; the singleton arm reads the CODE view).
V_DECOY="$(wc_variant comment-volume-id)"
sed -i 's|^  volume_id = hcloud_volume.workspaces\[each.key\].id$|  # volume_id = hcloud_volume.workspaces.id\n  volume_id = try(hcloud_volume.workspaces[each.key].id, "")|' "$V_DECOY/$INFRA/server.tf"
assert_fixture_dir "$V_DECOY"
cat >> "$V_DECOY/$INFRA/server.tf" <<'EOF'

resource "random_password" "decoy" {
  length = 40
}

resource "doppler_secret" "decoy" {
  project = "soleur"
  config  = "prd_decoy"
  name    = "DECOY"
  value   = random_password.decoy.result
}
EOF
LEDGER_DECOY="$TMPDIR_TEST/wc-comment-volume-id-ledger.json"
mk_webclass_ledger "$LEDGER_DECOY" "" ""
run_case_reports "WC-32 a commented singleton volume_id above a wrapped live one -> FAIL does not attach" 1 \
  "does not attach" --repo-sweep --repo-root "$V_DECOY" --ledger "$LEDGER_DECOY" --today "$TODAY"

# WC-33: a singleton (web-1) row may not carry the indexed-only keys.
LEDGER_SING="$TMPDIR_TEST/wc-singleton-keys-ledger.json"
mk_webclass_ledger "$LEDGER_SING"
python3 - "$LEDGER_SING" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["stores"][0]["device_binding"]["key_chain"] = d["stores"][1]["device_binding"]["key_chain"]
json.dump(d, open(p, "w"), indent=2)
PY
run_case_reports "WC-33 a singleton row carrying key_chain -> FAIL indexed binding only" 1 \
  "apply to an indexed" --repo-sweep --repo-root "$WC" --ledger "$LEDGER_SING" --today "$TODAY"

# WC-34: the same file spelled two ways must not dodge the canonical-path rule.
LEDGER_SPELL="$TMPDIR_TEST/wc-spelling-ledger.json"
mk_webclass_ledger "$LEDGER_SPELL" '"apparatus": "apps/web-platform/infra/./workspaces-luks-provision.sh",'
run_case_reports "WC-34 a non-canonical apparatus spelling -> FAIL canonical relative path" 1 \
  "canonical relative path" --repo-sweep --repo-root "$WC" --ledger "$LEDGER_SPELL" --today "$TODAY"

# --- review round: guards for the findings the full panel measured ----------------------------------------

# WC-35: a singleton-shaped decoy attachment (and a secret pair) in an earlier-sorted root must not
# route the indexed row to the singleton name join - the row would resolve through web-1's cutover.
V_DUP="$(wc_variant singleton-decoy)"
write_file "$V_DUP/apps/aaa/infra/decoy.tf" <<'EOF'
resource "hcloud_volume_attachment" "workspaces" {
  volume_id = hcloud_volume.workspaces.id
  server_id = hcloud_server.web["web-2"].id
}

resource "random_password" "decoy" {
  length = 40
}

resource "doppler_secret" "decoy" {
  project = "soleur"
  config  = "prd_decoy"
  name    = "DECOY"
  value   = random_password.decoy.result
}
EOF
LEDGER_DUP="$TMPDIR_TEST/wc-singleton-decoy-ledger.json"
mk_webclass_ledger "$LEDGER_DUP" "" ""
run_case_reports "WC-35 a singleton-shaped decoy attachment in an earlier root -> FAIL declared more than once" 1 \
  "the binding is ambiguous" --repo-sweep --repo-root "$V_DUP" --ledger "$LEDGER_DUP" --today "$TODAY"

# WC-36: a fully commented-out copy of the attachment is not a declaration (positive control).
V_GHOST="$(wc_variant ghost-decl)"
write_file "$V_GHOST/apps/aaa/infra/ghost.tf" <<'EOF'
# resource "hcloud_volume_attachment" "workspaces" {
#   volume_id = hcloud_volume.workspaces.id
# }
EOF
run_case_reports "WC-36 a commented-out copy of the attachment is not a declaration -> PASS" 0 \
  "encryption-posture:" --repo-sweep --repo-root "$V_GHOST" --ledger "$WC_LEDGER" --today "$TODAY"

# WC-37/38: a multi-line for_each is compared whole. The two comprehensions share a first line.
mk_multiline_foreach() {
  python3 - "$1/$INFRA/server.tf" "$2" "$3" <<'PY'
import re, sys
p, vol_body, att_body = sys.argv[1:4]
t = open(p).read()
def swap(t, header, body):
    pat = re.compile(r'(resource "%s" "workspaces" \{\n)  for_each +\= +local.plaintext_workspaces_hosts\n' % header)
    assert pat.search(t), header
    return pat.sub(lambda m: m.group(1) + "  for_each = {\n    for k, v in var.web_hosts : k => v\n    " + body + "\n  }\n", t, count=1)
t = swap(t, "hcloud_volume", vol_body)
t = swap(t, "hcloud_volume_attachment", att_body)
open(p, "w").write(t)
PY
}
V_ML="$(wc_variant multiline-differs)"
mk_multiline_foreach "$V_ML" 'if k != "web-1"' 'if k == "web-2"'
run_case_reports "WC-37 two multi-line for_each comprehensions sharing a first line -> FAIL identical for_each" 1 \
  "make them the same expression" --repo-sweep --repo-root "$V_ML" --ledger "$WC_LEDGER" --today "$TODAY"
V_MLS="$(wc_variant multiline-same)"
mk_multiline_foreach "$V_MLS" 'if k != "web-1"' 'if k != "web-1"'
run_case_reports "WC-38 identical multi-line for_each on both blocks -> PASS (positive control)" 0 \
  "encryption-posture:" --repo-sweep --repo-root "$V_MLS" --ledger "$WC_LEDGER" --today "$TODAY"

# WC-39: the pinned file must be the one the host installs (same basename in another directory is not).
V_SB="$(wc_variant same-basename)"
assert_fixture_dir "$V_SB"
mkdir -p "$V_SB/$INFRA/decoy"
cp "$V_SB/$INFRA/workspaces-luks-provision.sh" "$V_SB/$INFRA/decoy/workspaces-luks-provision.sh"
# shellcheck disable=SC2016  # literal text for the fixture, nothing to expand
printf '#!/usr/bin/env bash\nmkfs.ext4 -F "$DEV"\nmount "$DEV" /mnt/data\n' > "$V_SB/$INFRA/workspaces-luks-provision.sh"
LEDGER_SB="$TMPDIR_TEST/wc-same-basename-ledger.json"
mk_webclass_ledger "$LEDGER_SB" '"apparatus": "apps/web-platform/infra/decoy/workspaces-luks-provision.sh",'
run_case_reports "WC-39 apparatus pinned to a same-basename file in another directory -> FAIL not installed" 1 \
  "not installed by the consumer" --repo-sweep --repo-root "$V_SB" --ledger "$LEDGER_SB" --today "$TODAY"

# WC-40: a `;#` comment is a comment (the shell starts one after a command separator).
V="$(wc_variant semicolon-comment)"
write_file "$V/$INFRA/workspaces-luks-provision.sh" <<'EOF'
#!/usr/bin/env bash
MAPPER_NAME=workspaces
FSTAB_LINE='/dev/mapper/workspaces /mnt/data ext4 defaults,nofail 0 2'
mkfs.ext4 -F "$DEV"
true;#cryptsetup luksFormat --batch-mode --type luks2 --key-file - "$DEV"
true;#cryptsetup luksOpen --key-file - "$DEV" "$MAPPER_NAME"
EOF
run_case_reports "WC-40 luksFormat/luksOpen after ';#' -> FAIL pinned apparatus does not resolve" 1 \
  "does not resolve a cryptsetup luksFormat+luksOpen site" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

# WC-41..43: the install hop has three halves; each alone is not an install.
V="$(wc_variant hop-list-only)"
sed -i '/^  - \/usr\/local\/bin\/workspaces-luks-provision.sh$/d' "$V/$INFRA/cloud-init.yml"
run_case_reports "WC-41 host-script list entry without the cloud-init invocation -> FAIL not installed" 1 \
  "not installed by the consumer" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant hop-init-only)"
sed -i '/^    "workspaces-luks-provision.sh",$/d' "$V/$INFRA/server.tf"
run_case_reports "WC-42 cloud-init invocation without the host-script list entry -> FAIL not installed" 1 \
  "not installed by the consumer" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant hop-outside-runcmd)"
printf 'write_files:\n  - /usr/local/bin/workspaces-luks-provision.sh\n' > "$V/$INFRA/cloud-init.yml"
run_case_reports "WC-43 the invocation line outside runcmd: -> FAIL not installed" 1 \
  "not installed by the consumer" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

# WC-44..47: the consumer's user_data must carry BOTH lines, as references (not strings), inside user_data.
V="$(wc_variant no-token-line)"
sed -i '/workspaces_luks_fresh_boot_token = /d' "$V/$INFRA/server.tf"
run_case_reports "WC-44 user_data without the token line -> FAIL key_chain consumer" 1 \
  "user_data does not carry" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant reversed-ternary)"
sed -i 's|? hcloud_volume.workspaces\[each.key\].id : "retired-6604"|? "retired-6604" : hcloud_volume.workspaces[each.key].id|' "$V/$INFRA/server.tf"
run_case_reports "WC-45 the volume reference on the false branch of a ternary -> FAIL key_chain consumer" 1 \
  "user_data does not carry" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant string-volume)"
sed -i 's|? hcloud_volume.workspaces\[each.key\].id : "retired-6604"|? "hcloud_volume.workspaces[each.key].id" : "retired-6604"|' "$V/$INFRA/server.tf"
run_case_reports "WC-46 the volume reference only inside a string literal -> FAIL key_chain consumer" 1 \
  "user_data does not carry" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant outside-user-data)"
sed -i '/^    workspaces_volume_id /d' "$V/$INFRA/server.tf"
# shellcheck disable=SC2016  # literal text for the fixture, nothing to expand
sed -i 's|^  name     = "web-${each.key}"|  name     = "web-${each.key}"\n  labels = { workspaces_volume_id = hcloud_volume.workspaces[each.key].id }|' "$V/$INFRA/server.tf"
run_case_reports "WC-47 the volume-id line outside the user_data argument -> FAIL key_chain consumer" 1 \
  "user_data does not carry" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

# WC-48..50: the pinned provisioner is read for what it does, not for its words.
V="$(wc_variant no-luksformat)"
sed -i '/cryptsetup luksFormat/d' "$V/$INFRA/workspaces-luks-provision.sh"
run_case_reports "WC-48 pinned provisioner with a luksOpen but no luksFormat -> FAIL does not resolve" 1 \
  "does not resolve a cryptsetup luksFormat+luksOpen site" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant no-mount-evidence)"
sed -i '/^FSTAB_LINE=/d' "$V/$INFRA/workspaces-luks-provision.sh"
run_case_reports "WC-49 pinned provisioner with a MAPPER path but no fstab line or MOUNT= -> FAIL no mount evidence" 1 \
  "no mount evidence in the pinned apparatus" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant symlink-pin)"
assert_fixture_dir "$V"
ln -s workspaces-luks-provision.sh "$V/$INFRA/workspaces-luks-link.sh"
LEDGER_LN="$TMPDIR_TEST/wc-symlink-ledger.json"
mk_webclass_ledger "$LEDGER_LN" '"apparatus": "apps/web-platform/infra/workspaces-luks-link.sh",'
run_case_reports "WC-50 apparatus pinned through a symlink -> FAIL canonical relative path" 1 \
  "canonical relative path" --repo-sweep --repo-root "$V" --ledger "$LEDGER_LN" --today "$TODAY"
LEDGER_OUT="$TMPDIR_TEST/wc-outside-infra-ledger.json"
mk_webclass_ledger "$LEDGER_OUT" '"apparatus": "scripts/lint-encryption-posture.py",'
run_case_reports "WC-51 apparatus pinned outside apps/*/infra -> FAIL canonical relative path" 1 \
  "canonical relative path" --repo-sweep --repo-root "$WC" --ledger "$LEDGER_OUT" --today "$TODAY"

# WC-52/53: the singleton (web-1) arm reads comment-stripped text too: commented-out apparatus or mount
# evidence certifies nothing (a tightening: origin/main's linter read these arms as raw text).
V="$(wc_variant comment-cutover)"
sed -i 's/^\(printf .*cryptsetup luksOpen.*\)$/# \1/' "$V/$INFRA/workspaces-cutover.sh"
run_case_reports "WC-52 web-1's luksOpen only in a comment -> FAIL does not resolve to any apparatus" 1 \
  "does not resolve to any cryptsetup luksFormat+luksOpen apparatus" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant comment-mount)"
sed -i 's/^MAPPER=/# MAPPER=/' "$V/$INFRA/soleur-host-bootstrap.sh"
run_case_reports "WC-53 web-1's mount evidence only in a comment -> FAIL no mount evidence" 1 \
  "no /etc/fstab or MAPPER=/MOUNT= gate evidence" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

# WC-54: the validator rejects a non-string binding field and an unknown device_binding key (no traceback).
LEDGER_TY="$TMPDIR_TEST/wc-type-ledger.json"
mk_webclass_ledger "$LEDGER_TY"
python3 - "$LEDGER_TY" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["stores"][1]["device_binding"]["attachment"] = 5
json.dump(d, open(p, "w"), indent=2)
PY
run_case_reports "WC-54 a non-string device_binding.attachment -> FAIL ledger schema (no traceback)" 1 \
  "device_binding.attachment must be a non-empty string" --repo-sweep --repo-root "$WC" --ledger "$LEDGER_TY" --today "$TODAY"

# WC-55: hcl_views blanks what it must (block comment, heredoc body, brace inside a string, # comment)
# and keeps strings in the code view. Drives the function directly.
HCL_VIEWS_PY="$TMPDIR_TEST/hcl-views-arms.py"
cat > "$HCL_VIEWS_PY" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sut", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
text = 'a = 1 /* x { */\nb = "}{"\nc = <<EOT\n}\nEOT\nd = 2 # }\n'
code, skel = mod.hcl_views(text)
ok = (
    len(code) == len(text) == len(skel)
    and "{" not in skel and "}" not in skel
    and '"}{"' in code and "<<EOT" in code and "d = 2" in code
    and "x {" not in code and "# }" not in code and code.count("}") == 1
)
print("ok" if ok else f"bad code={code!r} skel={skel!r}")
PY
HV_OUT="$(python3 "$HCL_VIEWS_PY" "$SUT" 2>&1)"
if [[ "$HV_OUT" == "ok" ]]; then pass "WC-55 hcl_views blanks block comments, heredoc bodies, string braces and # comments"; else fail "WC-55 hcl_views blanks block comments, heredoc bodies, string braces and # comments" "$HV_OUT"; fi

# WC-56..61: findings of the fix-round re-probe (the first line of an attribute must not vouch for the
# next, and a string must not stand in for a reference).
V="$(wc_variant n1-next-attr)"
sed -i 's|^\(    workspaces_volume_id  *= \).*$|\1"retired-6604"\n    decoy_attr = contains(keys(local.plaintext_workspaces_hosts), each.key) ? hcloud_volume.workspaces[each.key].id : "x"|' "$V/$INFRA/server.tf"
run_case_reports "WC-56 the volume reference only on a different user_data attribute -> FAIL user_data does not carry" 1 \
  "user_data does not carry" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant n2-token-string)"
sed -i 's|^\(    workspaces_luks_fresh_boot_token = \).*$|\1"none"\n    note = "workspaces_luks_fresh_boot_token = doppler_service_token.workspaces_luks_fresh_boot_web.key"|' "$V/$INFRA/server.tf"
run_case_reports "WC-57 the token line only inside a string literal -> FAIL user_data does not carry" 1 \
  "user_data does not carry" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant n2-token-compare)"
sed -i 's|^\(    workspaces_luks_fresh_boot_token = .*\.key\)$|\1 == "" ? "a" : "b"|' "$V/$INFRA/server.tf"
run_case_reports "WC-58 the token reference inside a comparison -> FAIL user_data does not carry" 1 \
  "user_data does not carry" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant n3-paren-comment)"
write_file "$V/$INFRA/workspaces-luks-provision.sh" <<'EOF'
#!/usr/bin/env bash
MAPPER_NAME=workspaces
FSTAB_LINE='/dev/mapper/workspaces /mnt/data ext4 defaults,nofail 0 2'
mkfs.ext4 -F "$DEV"
(true)#cryptsetup luksFormat --batch-mode --type luks2 --key-file - "$DEV"
(true)#cryptsetup luksOpen --key-file - "$DEV" "$MAPPER_NAME"
EOF
run_case_reports "WC-59 luksFormat/luksOpen after ')#' -> FAIL pinned apparatus does not resolve" 1 \
  "does not resolve a cryptsetup luksFormat+luksOpen site" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant n4-write-files)"
printf 'runcmd:\n  - echo hi\npower_state:\n  mode: reboot\nwrite_files:\n  - /usr/local/bin/workspaces-luks-provision.sh\n' > "$V/$INFRA/cloud-init.yml"
run_case_reports "WC-60 the invocation line after runcmd: but under another top-level key -> FAIL not installed" 1 \
  "not installed by the consumer" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant n6-string-volume-id)"
python3 - "$V/$INFRA/server.tf" <<'PY'
import re, sys
p = sys.argv[1]
t = open(p).read()
t = t.replace("  volume_id = hcloud_volume.workspaces[each.key].id\n  server_id = hcloud_server.web[each.key].id\n",
              '  volume_id = element([hcloud_volume.workspaces[each.key].id], 0)\n  server_id = hcloud_server.web[each.key].id\n  labels = { note = "volume_id = hcloud_volume.workspaces.id" }\n')
t += '\nresource "random_password" "decoy" {\n  length = 40\n}\n\nresource "doppler_secret" "decoy" {\n  project = "soleur"\n  config  = "prd_decoy"\n  name    = "DECOY"\n  value   = random_password.decoy.result\n}\n'
open(p, "w").write(t)
PY
LEDGER_N6="$TMPDIR_TEST/wc-n6-ledger.json"
mk_webclass_ledger "$LEDGER_N6" "" ""
run_case_reports "WC-61 a string spelling volume_id = <volume>.id beside a wrapped live one -> FAIL does not attach" 1 \
  "does not attach" --repo-sweep --repo-root "$V" --ledger "$LEDGER_N6" --today "$TODAY"

# WC-62..66: second fix-round re-probe (same-line commas, nested objects, multi-line ternary, YAML keys).
V="$(wc_variant n7-comma)"
sed -i 's|^\(    workspaces_volume_id  *= \).*$|\1"retired-6604", decoy = contains(keys(local.plaintext_workspaces_hosts), each.key) ? hcloud_volume.workspaces[each.key].id : "x"|' "$V/$INFRA/server.tf"
run_case_reports "WC-62 the volume reference on a comma-separated second attribute -> FAIL user_data does not carry" 1 \
  "user_data does not carry" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant n8-nested-object)"
sed -i 's|^\(    workspaces_volume_id  *= \).*$|\1"retired-6604"\n    unused = {\n      workspaces_volume_id = hcloud_volume.workspaces[each.key].id\n    }|' "$V/$INFRA/server.tf"
run_case_reports "WC-63 the volume line only inside a nested object -> FAIL user_data does not carry" 1 \
  "user_data does not carry" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant n9-multiline-ternary)"
sed -i 's|^\(    workspaces_volume_id  *= contains(keys(local.plaintext_workspaces_hosts), each.key) ?\) \(hcloud_volume.*\)$|\1\n      \2|' "$V/$INFRA/server.tf"
run_case_reports "WC-64 a ternary wrapped across lines (reference on the true branch) -> PASS (positive control)" 0 \
  "encryption-posture:" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant n10-nested-ternary)"
sed -i 's|^\(    workspaces_volume_id  *= \).*$|\1false ? "retired-6604" : var.x ? hcloud_volume.workspaces[each.key].id : "z"|' "$V/$INFRA/server.tf"
run_case_reports "WC-65 the reference on the false branch of a nested ternary -> FAIL user_data does not carry" 1 \
  "user_data does not carry" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"
V="$(wc_variant n11-quoted-key)"
printf 'runcmd:\n  - echo hi\n"write_files":\n  - /usr/local/bin/workspaces-luks-provision.sh\n' > "$V/$INFRA/cloud-init.yml"
run_case_reports "WC-66 the invocation line under a quoted top-level key after runcmd: -> FAIL not installed" 1 \
  "not installed by the consumer" --repo-sweep --repo-root "$V" --ledger "$WC_LEDGER" --today "$TODAY"

# --- mutation rows for the new guards ---------------------------------------
# run_mutation_inverse: for a PERMISSIVE arm. Baseline must PASS (exit 0) and the mutated
# SUT must FAIL (exit 1); a control proves the baseline really passes so the row cannot
# score a fixture that was never green.
run_mutation_inverse() {
  local mb="$1" marker="$2" repo="$3" ledger="$4"
  local base_rc=0
  python3 "$SUT_EXEC" --repo-sweep --repo-root "$repo" --ledger "$ledger" --today "$TODAY" >/dev/null 2>&1 || base_rc=$?
  if [[ "$base_rc" != "0" ]]; then
    fail "$mb instrument control: baseline must PASS before mutation" "baseline exit=$base_rc (expected 0)"
    return
  fi
  local key="inv_${mb//\//_}"
  local overlay="" mk_rc=0
  overlay="$(_make_mutated_overlay marker "$key" "$marker")" || mk_rc=$?
  if [[ "$mk_rc" == "10" ]]; then
    fail "$mb mutation must land" "marker ${marker} matched 0 or >1 files under $SUT_PKG_DIR"
    return
  elif [[ "$mk_rc" == "11" ]]; then
    fail "$mb mutated script must still compile" "syntax error after deleting $marker"
    return
  elif [[ "$mk_rc" != "0" ]]; then
    fail "$mb overlay build failed" "rc=$mk_rc"
    return
  fi
  local mut_rc=0 out
  out="$(PYTHONPATH="$overlay" PYTHONDONTWRITEBYTECODE=1 python3 "$SUT_EXEC" --repo-sweep --repo-root "$repo" --ledger "$ledger" --today "$TODAY" 2>&1)" || mut_rc=$?
  # exit 1 alone is not a lint FAIL: a crash or a .pyc the interpreter cannot load ("Bad magic
  # number", no Traceback line) also exits 1. Require the lint's own FAIL summary as well.
  if [[ "$mut_rc" == "1" ]] && grep -qF 'failing checks -> FAIL' <<<"$out" && ! grep -q Traceback <<<"$out"; then
    pass "$mb ($marker): deleting the permissive arm flips PASS->FAIL (arm is load-bearing)"
  else
    fail "$mb ($marker): deleting the permissive arm flips PASS->FAIL (arm is load-bearing)" \
      "mutated exit=$mut_rc (expected 1 with the lint's FAIL summary, no traceback)"
  fi
}

run_mutation "MB-L1" "MB-L1" "$V_FE" "$WC_LEDGER"
run_mutation_inverse "MB-L2" "MB-L2" "$WC" "$WC_LEDGER"
run_mutation "MB-L3" "MB-L3" "$V_TOK" "$WC_LEDGER"
run_mutation "MB-L4" "MB-L4" "$V_SEC" "$WC_LEDGER"
run_mutation "MB-L5" "MB-L5" "$V_UNI" "$LEDGER_UNI"
run_mutation_inverse "MB-L6" "MB-L6" "$WC" "$WC_LEDGER"
run_mutation "MB-L8a" "MB-L8a" "$V_NA" "$LEDGER_NA"
run_mutation "MB-L8b" "MB-L8b" "$V_NK" "$LEDGER_NK"
run_mutation "MB-L10" "MB-L10" "$V_SID" "$WC_LEDGER"
run_mutation "MB-L11" "MB-L11" "$V_DUP" "$LEDGER_DUP"

# ===========================================================================
# CTO ruling F25 (#14326) — the count-gated, wrapper-minted key chain arm. A volume whose
# attachment reads `volume_id = <volume>[0].id`: one host behind `count = <cond> ? 1 : 0`, its
# Doppler read token minted OUTSIDE Terraform by a wrapper script into a sensitive variable that
# user_data templates, the apparatus a host script under apps/<app>/host/. Every repo below is
# SYNTHESIZED (cq-test-fixtures-synthesized-only); each variant changes exactly ONE thing from the
# canonical count-arm repo, so a FAIL is attributable to that one check (C1-C11).
# ===========================================================================
CA_INFRA=apps/orch/infra
CA_HOST=apps/runner/host

# mk_countarm_repo <dir> — the canonical count-gated arm (mirrors the factory-runner shape).
mk_countarm_repo() {
  local i="$1/$CA_INFRA" h="$1/$CA_HOST"
  write_file "$i/variables.tf" <<'EOF'
locals {
  stage_ordinal   = 2
  host_count      = local.stage_ordinal >= 2 ? 1 : 0
  unstaged_count  = var.enabled ? 1 : 0
  doppler_project = "fixture-runner"
  doppler_config  = "stg"
}

variable "enabled" {
  type    = bool
  default = false
}

variable "read_token" {
  description = "minted outside Terraform by scripts/mint.sh"
  type        = string
  sensitive   = true
  default     = "UNMINTED"
}
EOF
  write_file "$i/volume.tf" <<'EOF'
resource "hcloud_volume" "state" {
  count = local.unstaged_count
  name  = "fixture-state"
}
EOF
  write_file "$i/host.tf" <<'EOF'
locals {
  init_inputs = {
    commit    = "fixture"
    volume_id = local.unstaged_count == 1 ? hcloud_volume.state[0].id : ""
  }

  init = templatefile("${path.module}/cloud-init.yml", merge(local.init_inputs, {
    read_token = var.read_token
  }))
}

resource "hcloud_server" "host" {
  count     = local.host_count
  name      = "fixture-host"
  user_data = base64gzip(local.init)
}

resource "hcloud_volume_attachment" "state" {
  count     = local.host_count
  volume_id = hcloud_volume.state[0].id
  server_id = hcloud_server.host[0].id
  automount = false
}
EOF
  write_file "$i/doppler.tf" <<'EOF'
resource "doppler_project" "runner" {
  count = local.unstaged_count
  name  = local.doppler_project
}

resource "doppler_environment" "stg" {
  count   = local.unstaged_count
  project = doppler_project.runner[0].name
  name    = "Staging"
  slug    = local.doppler_config
}

resource "random_password" "luks" {
  count   = local.unstaged_count
  length  = 64
  special = false
}

resource "doppler_secret" "luks" {
  count   = local.unstaged_count
  project = doppler_project.runner[0].name
  config  = doppler_environment.stg[0].slug
  name    = "FIXTURE_LUKS_KEY"
  value   = random_password.luks[0].result
}
EOF
  write_file "$i/cloud-init.yml" <<'EOF'
#cloud-config
# FIXTURE_READ_TOKEN=${read_token}
runcmd:
  - - env
    - -i
    - FIXTURE_VOLUME_ID=${volume_id}
    - /bin/bash
    - /opt/fixture/repo/apps/runner/host/bootstrap.sh
EOF
  write_file "$i/scripts/mint.sh" <<'EOF'
#!/usr/bin/env bash
API='https://api.example.invalid/tokens'
PROJECT='fixture-runner'
CONFIG='stg'
EOF
  write_file "$i/scripts/apply.sh" <<'EOF'
#!/usr/bin/env bash
MINT="$SCRIPT_DIR/mint.sh"
TOKEN="$(/bin/bash "$MINT" mint --fd 3 3>&1 1>/dev/null)"
TF_EXTRA_ENV=("TF_VAR_read_token=$TOKEN")
EOF
  write_file "$h/luks-open.sh" <<'EOF'
#!/bin/bash
MAPPER_NAME="fixture-state"
MAPPER=/dev/mapper/fixture-state
MOUNT=/var/lib/fixture
printf '%s' "$KEY" | "$R"/usr/sbin/cryptsetup luksFormat --batch-mode --type luks2 \
  --cipher aes-xts-plain64 --key-size 512 --key-file=- "$DEV" || exit 1
printf '%s' "$KEY" | "$R"/usr/sbin/cryptsetup luksOpen --key-file=- "$DEV" "$MAPPER_NAME" \
  || exit 1
EOF
  write_file "$h/bootstrap.sh" <<'EOF'
#!/bin/bash
for s in luks-open.sh other.sh; do
  install -m 0755 -o root -g root "$SRC/$s" "$LIBEXEC/$s" || exit 1
done
EOF
  write_file "$h/fixture-luks.service" <<'EOF'
[Service]
Type=oneshot
ExecStart=/usr/local/libexec/fixture/luks-open.sh
EOF
}

CA_APP='"apparatus": "apps/runner/host/luks-open.sh",'
CA_KC='"key_chain": { "consumer": "hcloud_server.host", "custody": "wrapper-minted", "token_variable": "read_token", "template_keys": { "volume": "volume_id", "token": "read_token" }, "secret": "doppler_secret.luks", "password": "random_password.luks", "mint_script": "apps/orch/infra/scripts/mint.sh", "wrapper": "apps/orch/infra/scripts/apply.sh" },'

# mk_countarm_ledger <out> [apparatus] [key_chain] — EMPTY argument omits the key, absent takes the canonical value.
mk_countarm_ledger() {
  local out="$1" app="${2-$CA_APP}" kc="${3-$CA_KC}"
  write_file "$out" <<EOF
{
  "schema_version": 1,
  "store_classes": { "hcloud_volume": { "kind": "guest-luks-volume", "mechanisms": ["luks"] } },
  "non_store_types": ["hcloud_volume_attachment", "random_password", "doppler_secret", "doppler_service_token", "doppler_project", "doppler_environment", "hcloud_server"],
  "non_iac_stores": [],
  "stores": [
    {
      "store": "hcloud_volume.state",
      "kind": "guest-luks-volume",
      "device_binding": {
        "volume": "hcloud_volume.state",
        "attachment": "hcloud_volume_attachment.state",
        $app
        $kc
        "mapper": "fixture-state"
      },
      "at_rest": {
        "mechanism": "luks",
        "evidence": "apps/runner/host/luks-open.sh",
        "defends_against": "a seized or RMA'd disk; a raw volume snapshot",
        "does_not_defend": "a compromised host with the volume already unlocked",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no host probe in this fixture"
      }
    }
  ],
  "connections": []
}
EOF
}

CA="$TMPDIR_TEST/ca-canonical"
mk_countarm_repo "$CA"
CA_LEDGER="$TMPDIR_TEST/ca-canonical-ledger.json"
mk_countarm_ledger "$CA_LEDGER"

# ca_variant <name> — a copy of the canonical count-arm repo to edit in place.
ca_variant() {
  local dst="$TMPDIR_TEST/ca-$1"
  assert_fixture_dir "$dst"
  cp -r "$CA" "$dst"
  printf '%s' "$dst"
}

# ca_case <name> <expect-exit> <needle> <repo> [ledger]
ca_case() {
  run_case_reports "$1" "$2" "$3" --repo-sweep --repo-root "$4" --ledger "${5:-$CA_LEDGER}" --today "$TODAY"
}

ca_case "CA-1 canonical count-gated row (wrapper-minted chain, host apparatus) -> PASS" 0 "encryption-posture:" "$CA"

# C1 count gate (MB-L15)
V_CA15A="$(ca_variant c1-count-2)"
sed -i 's/^  count = local.unstaged_count$/  count = 2/' "$V_CA15A/$CA_INFRA/volume.tf"
ca_case "CA-2 volume count = 2 -> FAIL count binding" 1 "count binding: the volume count = 2 does not resolve" "$V_CA15A"
V_CA15B="$(ca_variant c1-mismatch)"
sed -i 's/^  host_count      = .*$/&\n  other_count     = var.enabled ? 1 : 0/' "$V_CA15B/$CA_INFRA/variables.tf"
sed -i '/resource "hcloud_server" "host"/,/^}/ s/count     = local.host_count/count     = local.other_count/' "$V_CA15B/$CA_INFRA/host.tf"
ca_case "CA-3 attachment and server count differ -> FAIL" 1 "the attachment's count 'local.host_count' differs from the consumer's 'local.other_count'" "$V_CA15B"
V="$(ca_variant c1-foreach)"
sed -i 's/^  count = local.unstaged_count$/  count = local.unstaged_count\n  dynamic "x" {\n    for_each = []\n    content {}\n  }/' "$V/$CA_INFRA/volume.tf"
ca_case "CA-4 a for_each in a nested dynamic block of the volume -> FAIL count binding" 1 "count binding: the volume carries a for_each" "$V"
V="$(ca_variant c1-two-hops)"
sed -i 's/^  unstaged_count  = var.enabled ? 1 : 0$/  unstaged_count  = local.gate\n  gate            = var.enabled ? 1 : 0/' "$V/$CA_INFRA/variables.tf"
ca_case "CA-5 count reaching <cond> ? 1 : 0 only through a second local. hop -> FAIL" 1 "count binding: the volume count = local.unstaged_count does not resolve" "$V"

# C2 volume_id (MB-L16)
V_CA16="$(ca_variant c2-sibling)"
sed -i 's/^  volume_id = hcloud_volume.state\[0\].id$/  volume_id = hcloud_volume.sibling[0].id/' "$V_CA16/$CA_INFRA/host.tf"
ca_case "CA-6 attachment attaches a sibling's [0] -> FAIL does not attach" 1 "does not attach device_binding.volume hcloud_volume.state (volume_id = hcloud_volume.sibling[0].id)" "$V_CA16"
V="$(ca_variant c2-index-1)"
sed -i 's/^  volume_id = hcloud_volume.state\[0\].id$/  volume_id = hcloud_volume.state[1].id/' "$V/$CA_INFRA/host.tf"
ca_case "CA-7 attachment indexes the volume by [1] (any other indexed form) -> FAIL" 1 "indexed binding requires one identical for_each" "$V"

# C3 server_id (MB-L10c)
V_CA10C="$(ca_variant c3-server)"
sed -i 's/^  server_id = hcloud_server.host\[0\].id$/  server_id = hcloud_server.other[0].id/' "$V_CA10C/$CA_INFRA/host.tf"
ca_case "CA-8 attachment binds another server -> FAIL not the host the attachment binds" 1 "server_id must be hcloud_server.host[0].id" "$V_CA10C"

# C4 user_data -> templatefile (MB-L17 token, MB-L18 volume)
V_CA17="$(ca_variant c4-token)"
sed -i 's/^    read_token = var.read_token$/    read_token = var.other_token/' "$V_CA17/$CA_INFRA/host.tf"
ca_case "CA-9 the template's token key is not var.<token_variable> -> FAIL" 1 "key_chain token: the templatefile() map's read_token is ['var.other_token']" "$V_CA17"
V="$(ca_variant c4-token-escaped)"
sed -i 's/^# FIXTURE_READ_TOKEN=\${read_token}$/# FIXTURE_READ_TOKEN=$${read_token}/' "$V/$CA_INFRA/cloud-init.yml"
ca_case "CA-10 the template escapes the token interpolation (\$\${...}) -> FAIL" 1 "does not interpolate \${read_token}" "$V"
V_CA18="$(ca_variant c4-volume)"
sed -i 's/hcloud_volume.state\[0\].id : ""$/hcloud_volume.sibling[0].id : ""/' "$V_CA18/$CA_INFRA/host.tf"
ca_case "CA-11 the template's volume key references a sibling -> FAIL" 1 "key_chain volume: the templatefile() map's volume_id" "$V_CA18"
V="$(ca_variant c4-volume-comment)"
sed -i 's/^    - FIXTURE_VOLUME_ID=\${volume_id}$/    # FIXTURE_VOLUME_ID=${volume_id}/' "$V/$CA_INFRA/cloud-init.yml"
ca_case "CA-12 the template uses the volume key only on a comment line -> FAIL" 1 "has no non-comment \${volume_id}" "$V"
V="$(ca_variant c4-three-hops)"
sed -i 's/^  user_data = base64gzip(local.init)$/  user_data = base64gzip(local.init_outer)/' "$V/$CA_INFRA/host.tf"
sed -i 's/^  init_inputs = {$/  init_outer = local.init\n  init_inputs = {/' "$V/$CA_INFRA/host.tf"
ca_case "CA-13 user_data reaching templatefile() through three local. hops -> FAIL closed" 1 "does not resolve within two local. hops" "$V"
V="$(ca_variant c4-dup-token)"
sed -i 's/^    commit    = "fixture"$/    commit    = "fixture"\n    read_token = "dp.st.decoy"/' "$V/$CA_INFRA/host.tf"
ca_case "CA-14 the token key set twice across merge() maps -> FAIL" 1 "key_chain token: the templatefile() map's read_token is" "$V"

# C5 sensitive token variable (MB-L21)
V_CA21="$(ca_variant c5-sensitive)"
sed -i 's/^  sensitive   = true$/  sensitive   = false/' "$V_CA21/$CA_INFRA/variables.tf"
ca_case "CA-15 the token variable is not sensitive -> FAIL" 1 "is not sensitive = true" "$V_CA21"
V="$(ca_variant c5-undeclared)"
sed -i 's/^variable "read_token" {$/variable "read_token_x" {/' "$V/$CA_INFRA/variables.tf"
ca_case "CA-16 the token variable is not declared in the module -> FAIL" 1 "key_chain token_variable read_token is declared 0 time(s)" "$V"

# C6 static Guard 3 mirror (MB-L12)
V_CA12="$(ca_variant c6-token-resource)"
cat >> "$V_CA12/$CA_INFRA/doppler.tf" <<'EOF'

resource "doppler_service_token" "host" {
  count   = local.unstaged_count
  project = doppler_project.runner[0].name
  config  = doppler_environment.stg[0].slug
  name    = "fixture-host"
  access  = "read"
}
EOF
ca_case "CA-17 a doppler_service_token resource in the consumer's module -> FAIL" 1 'declares resource "doppler_service_token"' "$V_CA12"
V="$(ca_variant c6-data-secrets)"
printf '\ndata "doppler_secrets" "all" {\n  project = "fixture-runner"\n  config  = "stg"\n}\n' >> "$V/$CA_INFRA/doppler.tf"
ca_case "CA-18 a doppler_secrets data source in the consumer's module -> FAIL" 1 'declares data "doppler_secrets"' "$V"

# C7 mint script PROJECT/CONFIG (MB-L3c)
V_CA3C="$(ca_variant c7-config)"
sed -i "s/^CONFIG='stg'\$/CONFIG='prd'/" "$V_CA3C/$CA_INFRA/scripts/mint.sh"
ca_case "CA-19 the mint script mints for another config -> FAIL" 1 "mints for fixture-runner/prd but the secret is written to fixture-runner/stg" "$V_CA3C"
V="$(ca_variant c7-two-config)"
printf "CONFIG='stg'\n" >> "$V/$CA_INFRA/scripts/mint.sh"
ca_case "CA-20 the mint script assigns CONFIG twice -> FAIL closed" 1 "does not hold exactly one" "$V"
V="$(ca_variant c7-outside-scripts)"
mkdir -p "$V/$CA_INFRA/other" && mv "$V/$CA_INFRA/scripts/mint.sh" "$V/$CA_INFRA/other/mint.sh"
CA_LEDGER_MINT_PATH="$TMPDIR_TEST/ca-mint-path-ledger.json"
mk_countarm_ledger "$CA_LEDGER_MINT_PATH" "$CA_APP" "${CA_KC//scripts\/mint.sh/other\/mint.sh}"
ca_case "CA-21 the mint script outside <module>/scripts/ -> FAIL" 1 "is not a canonical relative path to a regular file in apps/orch/infra/scripts/" "$V" "$CA_LEDGER_MINT_PATH"
# The secret's project as a plain literal (the shape the narrow-D11 census G7c admits for a count-gated
# secret): resolved directly and still compared with the mint script's PROJECT; config stays reference-only;
# any other project shape (a local here) fails closed (MB-L3d).
V_CA3E="$(ca_variant c7-project-literal)"
sed -i '/resource "doppler_secret" "luks"/,/^}/ s/^  project = doppler_project.runner\[0\].name$/  project = "fixture-runner"/' "$V_CA3E/$CA_INFRA/doppler.tf"
# TD-6: the PASS below proves nothing unless the sed above actually rewrote the secret's project.
CA3E_LUKS_SECRET="$(sed -n '/resource "doppler_secret" "luks"/,/^}/p' "$V_CA3E/$CA_INFRA/doppler.tf")"
if grep -qx '  project = "fixture-runner"' <<<"$CA3E_LUKS_SECRET" \
  && ! grep -qF 'doppler_project.runner[0].name' <<<"$CA3E_LUKS_SECRET"; then
  pass "CA-21b-fixture the secret's project was rewritten to the literal"
else
  fail "CA-21b-fixture the secret's project was rewritten to the literal" "sed did not change $V_CA3E/$CA_INFRA/doppler.tf"
fi
ca_case "CA-21b the secret names its project by the mint script's literal -> PASS" 0 "encryption-posture:" "$V_CA3E"
V="$(ca_variant c7-project-literal-other)"
sed -i '/resource "doppler_secret" "luks"/,/^}/ s/^  project = doppler_project.runner\[0\].name$/  project = "other-runner"/' "$V/$CA_INFRA/doppler.tf"
ca_case "CA-21c the secret's literal project is not the mint script's -> FAIL" 1 "mints for fixture-runner/stg but the secret is written to other-runner/stg" "$V"
V_CA3D="$(ca_variant c7-project-local)"
sed -i '/resource "doppler_secret" "luks"/,/^}/ s/^  project = doppler_project.runner\[0\].name$/  project = local.doppler_project/' "$V_CA3D/$CA_INFRA/doppler.tf"
ca_case "CA-21d the secret's project is a local (neither reference nor literal) -> FAIL closed" 1 "key_chain secret project is 'local.doppler_project', not the" "$V_CA3D"
V="$(ca_variant c7-config-literal)"
sed -i '/resource "doppler_secret" "luks"/,/^}/ s/^  config  = doppler_environment.stg\[0\].slug$/  config  = "stg"/' "$V/$CA_INFRA/doppler.tf"
ca_case "CA-21e the secret's config as a literal (the literal arm is project-only) -> FAIL closed" 1 "key_chain secret config is '\"stg\"', not the" "$V"

# C8 wrapper (MB-L13)
V_CA13="$(ca_variant c8-wrapper)"
sed -i 's/^TF_EXTRA_ENV=/# TF_EXTRA_ENV=/' "$V_CA13/$CA_INFRA/scripts/apply.sh"
ca_case "CA-22 the wrapper sets TF_VAR_<token_variable> only on a comment line -> FAIL" 1 "does not name mint.sh and set TF_VAR_read_token=" "$V_CA13"

# C9 secret value (MB-L4c)
V_CA4C="$(ca_variant c9-value)"
sed -i 's/^  value   = random_password.luks\[0\].result$/  value   = random_password.other[0].result/' "$V_CA4C/$CA_INFRA/doppler.tf"
ca_case "CA-23 the secret is written from another password -> FAIL" 1 "secret value is not random_password.luks[0].result" "$V_CA4C"

# C10 apparatus install hop (MB-L19)
V_CA19="$(ca_variant c10-bootstrap)"
sed -i 's/^for s in luks-open.sh other.sh; do$/for s in other.sh; do/' "$V_CA19/$CA_HOST/bootstrap.sh"
ca_case "CA-24 bootstrap.sh does not install the pinned script -> FAIL not installed" 1 "bootstrap.sh installs luks-open.sh: False" "$V_CA19"
V="$(ca_variant c10-runcmd)"
sed -i 's|^    - /opt/fixture/repo/apps/runner/host/bootstrap.sh$|    - /opt/fixture/repo/apps/other/host/bootstrap.sh|' "$V/$CA_INFRA/cloud-init.yml"
ca_case "CA-25 runcmd runs another directory's bootstrap.sh -> FAIL not installed" 1 "under runcmd: in cloud-init.yml: False" "$V"
V="$(ca_variant c10-unit)"
sed -i 's|^ExecStart=.*$|ExecStart=/usr/local/libexec/fixture/other.sh|' "$V/$CA_HOST/fixture-luks.service"
ca_case "CA-26 no unit in the pin's directory runs it -> FAIL not installed" 1 "ExecStart=<...>/luks-open.sh: False" "$V"
CA_LEDGER_INFRA_PIN="$TMPDIR_TEST/ca-infra-pin-ledger.json"
V="$(ca_variant c10-infra-pin)"
cp "$V/$CA_HOST/luks-open.sh" "$V/$CA_INFRA/luks-open.sh"
mk_countarm_ledger "$CA_LEDGER_INFRA_PIN" '"apparatus": "apps/orch/infra/luks-open.sh",'
ca_case "CA-27 a count-gated row pinning a file outside apps/<app>/host/ -> FAIL" 1 "regular file directly under apps/<app>/host/" "$V" "$CA_LEDGER_INFRA_PIN"
V="$(ca_variant c10-weak-cipher)"
sed -i 's/--cipher aes-xts-plain64 --key-size 512/--cipher aes-cbc-essiv:sha256 --key-size 256/' "$V/$CA_HOST/luks-open.sh"
ca_case "CA-28 the pinned host apparatus formats with a weak cipher -> FAIL (Guard 4 reused)" 1 "cryptsetup luksFormat passes weak cipher" "$V"
V="$(ca_variant c10-no-mount-evidence)"
sed -i '/^MOUNT=/d' "$V/$CA_HOST/luks-open.sh"
ca_case "CA-29 the pinned host apparatus lost its MOUNT= line -> FAIL no mount evidence" 1 "has no mount evidence in the pinned apparatus" "$V"

# C11 routing exclusivity (MB-L20 one way; the reverse pinned by message, an equivalent mutant)
V_CA20="$(ca_variant c11-foreach)"
sed -i 's/^  stage_ordinal   = 2$/  stage_ordinal   = 2\n  hosts           = { a = 1 }/' "$V_CA20/$CA_INFRA/variables.tf"
sed -i 's/^  count = local.unstaged_count$/  for_each = local.hosts/' "$V_CA20/$CA_INFRA/volume.tf"
sed -i -e 's/^  count     = local.host_count$/  for_each  = local.hosts/' \
  -e 's/hcloud_volume.state\[0\].id/hcloud_volume.state[each.key].id/' \
  -e 's/hcloud_server.host\[0\].id/hcloud_server.host[each.key].id/' "$V_CA20/$CA_INFRA/host.tf"
ca_case "CA-30 a wrapper-minted key_chain on a for_each binding -> FAIL" 1 "key_chain custody 'wrapper-minted' on an indexed binding" "$V_CA20"
CA_LEDGER_TOKEN_KC="$TMPDIR_TEST/ca-token-kc-ledger.json"
mk_countarm_ledger "$CA_LEDGER_TOKEN_KC" "$CA_APP" '"key_chain": { "consumer": "hcloud_server.host", "token": "doppler_service_token.host", "secret": "doppler_secret.luks", "password": "random_password.luks" },'
ca_case "WC-F25-R a Terraform-token key_chain on a count-gated binding -> FAIL" 1 "requires key_chain custody 'wrapper-minted'" "$CA" "$CA_LEDGER_TOKEN_KC"
CA_LEDGER_NO_KC="$TMPDIR_TEST/ca-no-kc-ledger.json"
mk_countarm_ledger "$CA_LEDGER_NO_KC" "$CA_APP" ""
ca_case "CA-31 a count-gated row without key_chain -> FAIL requires key_chain" 1 "requires key_chain" "$CA" "$CA_LEDGER_NO_KC"
CA_LEDGER_NO_APP="$TMPDIR_TEST/ca-no-app-ledger.json"
mk_countarm_ledger "$CA_LEDGER_NO_APP" ""
ca_case "CA-32 a count-gated row without apparatus -> FAIL requires apparatus" 1 "requires apparatus" "$CA" "$CA_LEDGER_NO_APP"
CA_LEDGER_EXTRA="$TMPDIR_TEST/ca-extra-key-ledger.json"
mk_countarm_ledger "$CA_LEDGER_EXTRA" "$CA_APP" '"key_chain": { "consumer": "hcloud_server.host", "custody": "wrapper-minted", "token": "doppler_service_token.host", "token_variable": "read_token", "template_keys": { "volume": "volume_id", "token": "read_token" }, "secret": "doppler_secret.luks", "password": "random_password.luks", "mint_script": "apps/orch/infra/scripts/mint.sh", "wrapper": "apps/orch/infra/scripts/apply.sh" },'
ca_case "CA-33 a wrapper-minted key_chain carrying a token key (both oneOf branches) -> FAIL schema" 1 "key_chain has unexpected key 'token'" "$CA" "$CA_LEDGER_EXTRA"

run_mutation "MB-L15/count-2" "MB-L15" "$V_CA15A" "$CA_LEDGER"
run_mutation "MB-L15/mismatch" "MB-L15" "$V_CA15B" "$CA_LEDGER"
run_mutation "MB-L16" "MB-L16" "$V_CA16" "$CA_LEDGER"
run_mutation "MB-L10c" "MB-L10c" "$V_CA10C" "$CA_LEDGER"
run_mutation "MB-L17" "MB-L17" "$V_CA17" "$CA_LEDGER"
run_mutation "MB-L18" "MB-L18" "$V_CA18" "$CA_LEDGER"
run_mutation "MB-L21" "MB-L21" "$V_CA21" "$CA_LEDGER"
run_mutation "MB-L12" "MB-L12" "$V_CA12" "$CA_LEDGER"
run_mutation "MB-L3c" "MB-L3c" "$V_CA3C" "$CA_LEDGER"
run_mutation "MB-L3d" "MB-L3d" "$V_CA3D" "$CA_LEDGER"
run_mutation_inverse "MB-L3e" "MB-L3e" "$V_CA3E" "$CA_LEDGER"
run_mutation "MB-L13" "MB-L13" "$V_CA13" "$CA_LEDGER"
run_mutation "MB-L4c" "MB-L4c" "$V_CA4C" "$CA_LEDGER"
run_mutation "MB-L19" "MB-L19" "$V_CA19" "$CA_LEDGER"
run_mutation "MB-L20" "MB-L20" "$V_CA20" "$CA_LEDGER"

# C12 per-host totality (SA-B1, MB-L22): walk from the consumer to EVERY attachment targeting it.
V_CA22A="$(ca_variant c12-second-attachment)"
cat >>"$V_CA22A/$CA_INFRA/host.tf" <<'EOF'

resource "hcloud_volume_attachment" "extra" {
  count     = local.host_count
  volume_id = hcloud_volume.state[0].id
  server_id = hcloud_server.host[0].id
  automount = false
}
EOF
ca_case "CA-40 a second attachment to the count-gated host -> FAIL per-host totality" 1 "per-host totality: hcloud_volume_attachment.extra attaches a volume to the consumer" "$V_CA22A"
# A plaintext-exception volume (ledgered, so MB-1 stays quiet) that puts itself on the host through
# its own server_id with automount: no hcloud_volume_attachment at all.
V_CA22B="$(ca_variant c12-volume-server-id)"
cat >>"$V_CA22B/$CA_INFRA/volume.tf" <<'EOF'

resource "hcloud_volume" "scratch" {
  count     = local.host_count
  name      = "fixture-scratch"
  size      = 10
  format    = "ext4"
  automount = true
  server_id = hcloud_server.host[0].id
}
EOF
CA_LEDGER_SCRATCH="$TMPDIR_TEST/ca-scratch-exception-ledger.json"
python3 -I - "$CA_LEDGER" "$CA_LEDGER_SCRATCH" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["store_classes"]["hcloud_volume"]["mechanisms"] = ["luks", "plaintext-exception"]
d["stores"].append({
    "store": "hcloud_volume.scratch",
    "kind": "guest-luks-volume",
    "at_rest": {
        "mechanism": "plaintext-exception",
        "evidence": "synthetic fixture: scratch volume left plaintext",
        "defends_against": "nothing at rest; the scratch data is plaintext ext4",
        "does_not_defend": "a seized or RMA'd disk; a raw volume snapshot",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no probe in this fixture",
        "exception": {
            "justification": "synthetic fixture row for the per-host totality check",
            "tracking_issue": "#1",
            "reevaluate_when": "never: fixture only",
            "expires_on": "2026-09-30",
        },
    },
})
json.dump(d, open(sys.argv[2], "w"), indent=2)
PY
# The control: the same scratch volume WITHOUT server_id/automount is clean under the same ledger.
V_CA22C="$(ca_variant c12-volume-detached)"
cp "$V_CA22B/$CA_INFRA/volume.tf" "$V_CA22C/$CA_INFRA/volume.tf"
sed -i '/resource "hcloud_volume" "scratch"/,/^}/ { /^  automount = true$/d; /^  server_id = hcloud_server.host\[0\].id$/d }' "$V_CA22C/$CA_INFRA/volume.tf"
if grep -qE '^  (automount|server_id) ' "$V_CA22C/$CA_INFRA/volume.tf" || ! grep -q '"fixture-scratch"' "$V_CA22C/$CA_INFRA/volume.tf"; then
  fail "CA-41a-fixture the control's scratch volume lost server_id and automount" "sed did not change $V_CA22C/$CA_INFRA/volume.tf"
else
  pass "CA-41a-fixture the control's scratch volume lost server_id and automount"
fi
ca_case "CA-41a the plaintext-exception scratch volume, detached, is otherwise clean -> PASS" 0 "encryption-posture:" "$V_CA22C" "$CA_LEDGER_SCRATCH"
ca_case "CA-41 a plaintext-exception volume with server_id = <consumer>[0].id and automount -> FAIL" 1 "hcloud_volume.scratch attaches to the consumer through its own server_id (hcloud_server.host[0].id) with automount = true" "$V_CA22B" "$CA_LEDGER_SCRATCH"
# SA-B3 (MB-L24): the count-gated binding's directory called as a child module multiplies it.
V_CA24="$(ca_variant c12-module-call)"
write_file "$V_CA24/apps/orch/caller/main.tf" <<'EOF'
module "runner_twice" {
  source = "../infra"
}
EOF
ca_case "CA-42 the count-gated binding's directory called as a child module -> FAIL" 1 "per-host totality: infra/ is called as a child module" "$V_CA24"
# SA-B2 (MB-L23): a *.tf.json anywhere in the scan scope is refused (the inventory parses HCL only).
V_CA23="$(ca_variant c12-tf-json)"
write_file "$V_CA23/$CA_INFRA/extra.tf.json" <<'EOF'
{ "resource": { "hcloud_volume": { "json_store": { "size": 10 } } } }
EOF
ca_case "CA-43 a *.tf.json in the scan scope -> FAIL unparsed form" 1 "apps/orch/infra/extra.tf.json is a *.tf.json Terraform file" "$V_CA23"
run_mutation "MB-L22/second-attachment" "MB-L22" "$V_CA22A" "$CA_LEDGER"
run_mutation "MB-L22/volume-server-id" "MB-L22" "$V_CA22B" "$CA_LEDGER_SCRATCH"
run_mutation "MB-L24" "MB-L24" "$V_CA24" "$CA_LEDGER"
run_mutation "MB-L23" "MB-L23" "$V_CA23" "$CA_LEDGER"
# SB-3 (MB-L25, round 2): the per-host walk is lexical, so its input is confined to what it models: in the
# count-gated consumer's module every volume placement's server_id is a direct hcloud_server.<name>[<n>].id.
# Each fixture routes a SECOND attachment (or the scratch volume) to the host through an indirection the walk
# cannot see; with MB-L25 deleted each one goes green, so each row is a red of the confinement alone.
V_CA44="$(ca_variant c12-server-id-via-local)"
cat >>"$V_CA44/$CA_INFRA/host.tf" <<'TF'

locals {
  sid = hcloud_server.host[0].id
}

resource "hcloud_volume_attachment" "via_local" {
  count     = local.host_count
  volume_id = hcloud_volume.state[0].id
  server_id = local.sid
  automount = false
}
TF
ca_case "CA-44 an attachment whose server_id is a local -> FAIL not a direct reference" 1 "hcloud_volume_attachment.via_local server_id (local.sid) is not a direct hcloud_server" "$V_CA44"
V_CA45="$(ca_variant c12-server-id-via-var)"
cat >>"$V_CA45/$CA_INFRA/host.tf" <<'TF'

variable "host_id" {
  type = string
}

resource "hcloud_volume_attachment" "via_var" {
  count     = local.host_count
  volume_id = hcloud_volume.state[0].id
  server_id = var.host_id
  automount = false
}
TF
ca_case "CA-45 an attachment whose server_id is a variable -> FAIL not a direct reference" 1 "hcloud_volume_attachment.via_var server_id (var.host_id) is not a direct hcloud_server" "$V_CA45"
V_CA46="$(ca_variant c12-server-id-via-data)"
cat >>"$V_CA46/$CA_INFRA/host.tf" <<'TF'

data "hcloud_server" "by_name" {
  name = "fixture-host"
}

resource "hcloud_volume_attachment" "via_data" {
  count     = local.host_count
  volume_id = hcloud_volume.state[0].id
  server_id = data.hcloud_server.by_name.id
  automount = false
}
TF
ca_case "CA-46 an attachment whose server_id is a data source -> FAIL not a direct reference" 1 "hcloud_volume_attachment.via_data server_id (data.hcloud_server.by_name.id) is not a direct hcloud_server" "$V_CA46"
# The volume-level route through a local: the CA-41a control's scratch volume, given server_id = local.sid.
V_CA47="$(ca_variant c12-volume-server-id-via-local)"
cp "$V_CA22C/$CA_INFRA/volume.tf" "$V_CA47/$CA_INFRA/volume.tf"
sed -i 's/^  name      = "fixture-scratch"$/  name      = "fixture-scratch"\n  server_id = local.scratch_sid/' "$V_CA47/$CA_INFRA/volume.tf"
printf '\nlocals {\n  scratch_sid = hcloud_server.host[0].id\n}\n' >>"$V_CA47/$CA_INFRA/volume.tf"
if grep -q '^  server_id = local.scratch_sid$' "$V_CA47/$CA_INFRA/volume.tf"; then
  pass "CA-47-fixture the scratch volume gained server_id = local.scratch_sid"
else
  fail "CA-47-fixture the scratch volume gained server_id = local.scratch_sid" "sed did not change $V_CA47/$CA_INFRA/volume.tf"
fi
ca_case "CA-47 a plaintext-exception volume whose server_id is a local -> FAIL not a direct reference" 1 "hcloud_volume.scratch server_id (local.scratch_sid) is not a direct hcloud_server" "$V_CA47" "$CA_LEDGER_SCRATCH"
run_mutation "MB-L25/local" "MB-L25" "$V_CA44" "$CA_LEDGER"
run_mutation "MB-L25/var" "MB-L25" "$V_CA45" "$CA_LEDGER"
run_mutation "MB-L25/data" "MB-L25" "$V_CA46" "$CA_LEDGER"
run_mutation "MB-L25/volume-local" "MB-L25" "$V_CA47" "$CA_LEDGER_SCRATCH"
# Positive control on the REAL tree (SB-3 non-vacuity): with the runner row's attachment renamed in a scratch
# ledger, the walk must name the real runner attachment as the one (count == 1) volume on hcloud_server.factory_runner.
CA_REAL_LEDGER="$TMPDIR_TEST/ca-real-renamed-attachment-ledger.json"
jq '(.stores[] | select(.device_binding.key_chain.consumer == "hcloud_server.factory_runner") | .device_binding.attachment) = "hcloud_volume_attachment.not_the_real_one"' \
  "$SCRIPT_DIR/encryption-posture-ledger.json" >"$CA_REAL_LEDGER"
ca_real_out="$(python3 "$SUT_EXEC" --repo-sweep --repo-root "$SCRIPT_DIR/.." --ledger "$CA_REAL_LEDGER" 2>&1 || true)"
ca_real_n="$(grep -cE 'hcloud_server\.factory_runner per-host totality: hcloud_volume_attachment\.[A-Za-z0-9_]+ attaches a volume to the consumer' <<<"$ca_real_out" || true)"
if [[ "$ca_real_n" == "1" ]] && grep -qF 'per-host totality: hcloud_volume_attachment.factory_runner_state attaches a volume to the consumer' <<<"$ca_real_out"; then
  pass "CA-48 real tree: the walk finds exactly the runner attachment on hcloud_server.factory_runner (count == 1)"
else
  fail "CA-48 real tree: the walk finds exactly the runner attachment on hcloud_server.factory_runner (count == 1)" "found $ca_real_n targeting line(s)"
fi

# ---------------------------------------------------------------------------
# Redis client dependency without a redis.* ledger row (ADR-068 Phase 4a store):
# the session Redis has no *.tf anchor, so the resource partition cannot see it.
# ---------------------------------------------------------------------------
REPO_RD_BAD="$TMPDIR_TEST/rd-bad"
write_file "$REPO_RD_BAD/apps/web-platform/package.json" <<'EOF'
{ "name": "fixture", "dependencies": { "ioredis": "5.4.1" } }
EOF
LEDGER_RD_BAD="$TMPDIR_TEST/rd-bad-ledger.json"
write_file "$LEDGER_RD_BAD" <<'EOF'
{
  "schema_version": 1,
  "store_classes": {},
  "non_store_types": [],
  "non_iac_stores": [],
  "stores": [],
  "connections": []
}
EOF
REPO_RD_OTEL="$TMPDIR_TEST/rd-otel"
write_file "$REPO_RD_OTEL/apps/web-platform/package.json" <<'EOF'
{ "name": "fixture", "dependencies": { "@opentelemetry/instrumentation-ioredis": "0.40.0" } }
EOF
REPO_RD_OK="$TMPDIR_TEST/rd-ok"
write_file "$REPO_RD_OK/apps/web-platform/package.json" <<'EOF'
{ "name": "fixture", "dependencies": { "ioredis": "5.4.1" } }
EOF
LEDGER_RD_OK="$TMPDIR_TEST/rd-ok-ledger.json"
write_file "$LEDGER_RD_OK" <<'EOF'
{
  "schema_version": 1,
  "store_classes": {},
  "non_store_types": [],
  "non_iac_stores": ["redis.session_store"],
  "stores": [
    {
      "store": "redis.session_store",
      "kind": "provider-db",
      "at_rest": {
        "mechanism": "provider-managed:Fixture-SOC2-Type-II",
        "evidence": "fixture trust center compliance page",
        "attestation_url": "https://example.com/security",
        "retrieved_on": "2026-06-01",
        "defends_against": "a seized or decommissioned physical disk at the provider",
        "does_not_defend": "a leaked credential or a misconfigured ACL",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:no probe in this fixture"
      }
    }
  ],
  "connections": []
}
EOF
run_case_reports "RD-1 redis client dependency, no redis.* row -> FAIL" 1 "Redis client dependency ioredis" \
  --repo-sweep --repo-root "$REPO_RD_BAD" --ledger "$LEDGER_RD_BAD" --today "$TODAY"
run_case_reports "RD-2 redis client dependency WITH a redis.* row -> PASS" 0 "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_RD_OK" --ledger "$LEDGER_RD_OK" --today "$TODAY"
run_case_reports "RD-3 otel ioredis instrumentation is not a client -> PASS" 0 "encryption-posture:" \
  --repo-sweep --repo-root "$REPO_RD_OTEL" --ledger "$LEDGER_RD_BAD" --today "$TODAY"
run_mutation "MB-R1" "MB-R1" "$REPO_RD_BAD" "$LEDGER_RD_BAD"
# Every member of the client set, in every dependency section, in any manifest; an alias of a
# client; a malformed manifest. A `redis.*` row of any kind satisfies the check by design: it
# asserts that SOME Redis is accounted for, not which one (the row names the store).
rd_case() {  # <name> <expect-exit> <needle> <relative manifest path> <manifest body>
  local name="$1" expect="$2" needle="$3" rel="$4" body="$5" repo
  repo="$(mktemp -d "$TMPDIR_TEST/rd.XXXXXXXX")"
  assert_fixture_dir "$repo"
  mkdir -p "$(dirname "$repo/$rel")"
  printf '%s\n' "$body" > "$repo/$rel"
  run_case_reports "$name" "$expect" "$needle" \
    --repo-sweep --repo-root "$repo" --ledger "$LEDGER_RD_BAD" --today "$TODAY"
}
for rd_pkg in redis ioredis iovalkey @redis/client @valkey/client @upstash/redis @keyv/redis connect-redis bullmq; do
  rd_case "RD-4 client set member $rd_pkg -> FAIL" 1 "Redis client dependency $rd_pkg" \
    apps/web-platform/package.json "{ \"dependencies\": { \"$rd_pkg\": \"1.0.0\" } }"
done
rd_case "RD-5 devDependencies-only client -> FAIL" 1 "Redis client dependency ioredis" \
  apps/web-platform/package.json '{ "devDependencies": { "ioredis": "5.4.1" } }'
rd_case "RD-5b optionalDependencies-only client -> FAIL" 1 "Redis client dependency ioredis" \
  apps/web-platform/package.json '{ "optionalDependencies": { "ioredis": "5.4.1" } }'
rd_case "RD-5c peerDependencies-only client -> FAIL" 1 "Redis client dependency ioredis" \
  apps/web-platform/package.json '{ "peerDependencies": { "ioredis": "5.4.1" } }'
rd_case "RD-6 npm: alias of a client -> FAIL" 1 "alias of ioredis" \
  apps/web-platform/package.json '{ "dependencies": { "cache": "npm:ioredis@5.4.1" } }'
rd_case "RD-6b npm: alias of a scoped client -> FAIL" 1 "alias of @upstash/redis" \
  apps/web-platform/package.json '{ "dependencies": { "cache": "npm:@upstash/redis@1.0.0" } }'
rd_case "RD-7 client in a different manifest than apps/web-platform -> FAIL" 1 "Redis client dependency ioredis" \
  packages/session/package.json '{ "dependencies": { "ioredis": "5.4.1" } }'
rd_case "RD-8 malformed package.json -> FAIL" 1 "not a valid JSON object" \
  apps/web-platform/package.json '{bad'
rd_case "RD-8b package.json that is a JSON array -> FAIL, no traceback" 1 "not a valid JSON object" \
  apps/web-platform/package.json '[]'
rd_case "RD-9 client under node_modules is skipped -> PASS" 0 "encryption-posture:" \
  node_modules/somepkg/package.json '{ "dependencies": { "ioredis": "5.4.1" } }'

# ---------------------------------------------------------------------------
# Guard 1 (#8620, CTO ruling 2026-12-06): every disclosed_as other than
# not-publicly-claimed resolves, on EVERY store mechanism and on connections with
# either cert_verification value; a docs/legal/<file> citation also resolves in the
# published mirror plugins/soleur/docs/pages/legal/<file> when that file exists.
# Guard 2: no exception expires_on more than EXCEPTION_MAX_DAYS (90) after the
# sweep date (ADR-140 R3 horizon cap). Every fixture is written by the generator
# below (synthesized, no real values); boundary dates derive from $TODAY.
# ---------------------------------------------------------------------------
G_ROOT="$TMPDIR_TEST/g"
assert_fixture_dir "$G_ROOT"
D30="$(python3 -c 'import sys,datetime as d;print(d.date.fromisoformat(sys.argv[1])+d.timedelta(days=30))' "$TODAY")"
D45="$(python3 -c 'import sys,datetime as d;print(d.date.fromisoformat(sys.argv[1])+d.timedelta(days=45))' "$TODAY")"
D90="$(python3 -c 'import sys,datetime as d;print(d.date.fromisoformat(sys.argv[1])+d.timedelta(days=90))' "$TODAY")"
D91="$(python3 -c 'import sys,datetime as d;print(d.date.fromisoformat(sys.argv[1])+d.timedelta(days=91))' "$TODAY")"
python3 - "$G_ROOT" "$REPO_TS1" "$D30" "$D45" "$D90" "$D91" <<'PY'
import json, shutil, sys
from pathlib import Path
root, ts1, d30, d45, d90, d91 = Path(sys.argv[1]), Path(sys.argv[2]), *sys.argv[3:]
PP = "# Privacy Policy\n\n## Storage\n\nAnchor Alpha: a fixture disclosure sentence.\n\nTransport note: all traffic uses TLS with certificate verification.\n"
DPD = "# Data Protection Disclosure\n\nAnchor Beta: a second fixture disclosure sentence.\n"
def w(p, s):
    p.parent.mkdir(parents=True, exist_ok=True); p.write_text(s)
def legal(repo, mirror=None):
    w(repo / "docs/legal/privacy-policy.md", PP)
    w(repo / "docs/legal/data-protection-disclosure.md", DPD)
    if mirror is not None:
        w(repo / "plugins/soleur/docs/pages/legal/privacy-policy.md", mirror)
# repos
legal(root / "pm")                                   # canonical only, no mirror tree
w(root / "pm/apps/demo/conn.ts", "export const demoConn = true;\n")
legal(root / "mirror-bad", mirror="# Privacy Policy\n\nNo matching sentence here.\n")
legal(root / "mirror-ok", mirror=PP)
w(root / "mirror-ok/docs/other/privacy-policy.md", PP)  # same name, outside docs/legal/
legal(root / "mirror-enc", mirror=PP.replace("a fixture disclosure sentence.", "a fixture disclosure sentence; stored encrypted."))
legal(root / "multi")
w(root / "multi/docs/legal/privacy-policy.md", PP + "\n" + "filler line.\n" * 60 + "Anchor Alpha, restated: held on a LUKS volume.\n")
w(root / "outside.md", "Anchor Outside: present, but outside every fixture repo root.\n")
shutil.copytree(ts1, root / "luks")
legal(root / "luks")
def pm(name, disclosed):
    return {"store": name, "kind": "provider-db", "at_rest": {
        "mechanism": "provider-managed:Fixture-SOC2-Type-II",
        "evidence": "fixture trust center compliance page",
        "attestation_url": "https://example.invalid/security",
        "retrieved_on": "2026-06-01",
        "defends_against": "a seized or decommissioned physical disk at the provider",
        "does_not_defend": "a leaked service-role key or an RLS bypass",
        "disclosed_as": disclosed, "live_verification": "unavailable:no probe in this fixture"}}
def exc_store(name, expires, disclosed="not-publicly-claimed"):
    return {"store": name, "kind": "provider-db", "at_rest": {
        "mechanism": "plaintext-exception",
        "evidence": "fixture plaintext store",
        "defends_against": "nothing at rest in this fixture",
        "does_not_defend": "a seized or RMA'd disk; a raw volume snapshot",
        "disclosed_as": disclosed, "live_verification": "unavailable:no probe in this fixture",
        "exception": {"justification": "fixture exception row for the expiry ceiling", "tracking_issue": "#1",
                      "reevaluate_when": "never -- fixture row", "expires_on": expires}}}
def conn(name, cert, disclosed, expires=None):
    it = {"tls": "TLS 1.3", "cert_verification": cert,
          "does_not_defend": "a compromised endpoint holding the session keys", "disclosed_as": disclosed}
    if expires:
        it["exception"] = {"justification": "fixture exception row for a cert-off link", "tracking_issue": "#2",
                           "reevaluate_when": "never -- fixture row", "expires_on": expires}
    return {"connection": name, "enforced_at": "apps/demo/conn.ts", "in_transit": it}
def ledger(name, stores=(), conns=()):
    stores = list(stores)
    w(root / f"{name}.json", json.dumps({"schema_version": 1, "store_classes": {}, "non_store_types": [],
        "non_iac_stores": [s["store"] for s in stores], "stores": stores, "connections": list(conns)}, indent=1))
PPX = "docs/legal/privacy-policy.md:No Such Anchor Xyzzy"
PPA = "docs/legal/privacy-policy.md:Anchor Alpha"
ledger("g1-2", [pm("fixture.pm_bad", PPX)])
ledger("g1-3", conns=[conn("fixture link on", "on", PPX)])
ledger("g1-h2c", conns=[conn("fixture link on", "on", "not-publicly-claimed")])
ledger("g1-4", [pm("fixture.pm_first", PPA), pm("fixture.pm_second", PPX)])
ledger("g1-5", [pm("fixture.pm_outside", "../outside.md:Anchor Outside")])
ledger("g1-8", [pm("fixture.pm_mirror", PPA)])
ledger("g1-11a", conns=[conn("fixture link off", "off", PPX, d45)])
ledger("g1-11b", conns=[conn("fixture link off", "off", "docs/legal/privacy-policy.md:Transport note", d45)])
ledger("g2-2", conns=[conn("fixture link off", "off", "not-publicly-claimed", d91)])
ledger("g2-3", [exc_store("fixture.exc_first", d30), exc_store("fixture.exc_second", d91)])
ledger("g2-h2", conns=[conn("fixture link off", "off", "not-publicly-claimed", d45)])
ledger("g1-12", [pm("fixture.pm_empty", "")])
ledger("g1-12b", conns=[conn("fixture link blank", "on", "")])
ledger("g1-13", [pm("fixture.pm_trivial", "docs/legal/privacy-policy.md:")])
ledger("g1-14", [pm("fixture.pm_mirrorcite", "plugins/soleur/docs/pages/legal/privacy-policy.md:Anchor Alpha")])
ledger("g1-15", [pm("fixture.pm_other", "docs/other/privacy-policy.md:Anchor Alpha")])
ledger("g1-16", [pm("fixture.pm_nocolon", "docs/legal/privacy-policy.md")])
ledger("g1-19", [exc_store("fixture.exc_claim", d30, PPA)])
ledger("g2-8", [exc_store("fixture.exc_bad_date", "2027-02-30")])
ledger("g1-21", [pm("fixture.pm_dpd", "docs/legal/data-protection-disclosure.md:Anchor Beta")])
stray = pm("fixture.pm_stray", "not-publicly-claimed")
stray["at_rest"]["exception"] = exc_store("x", d45)["at_rest"]["exception"]
ledger("g1-22", [stray])
ledger("g1-23", conns=[conn("fixture link stray", "on", "not-publicly-claimed", d45)])
ledger("g1-24", [pm("fixture.pm_seven", "docs/legal/privacy-policy.md:Transpo")])
ledger("g1-h24", [pm("fixture.pm_eight", "docs/legal/privacy-policy.md:Transpor")])
ledger("g1-25", [pm("fixture.pm_padded", "docs/legal/privacy-policy.md:      Anchor")])
ledger("g1-26", [pm("fixture.pm_newline", "docs/legal/privacy-policy.md:Anchor Alpha\nfixture")])
ledger("g1-12c", conns=[conn("fixture link null", "on", None)])
nokey = conn("fixture link nokey", "on", "x"); del nokey["in_transit"]["disclosed_as"]
ledger("g1-27", conns=[nokey])
ledger("g1-30", [pm("fixture.pm_nofile", "docs/legal/no-such-file.md:Anchor Alpha")])
ledger("g1-31", [pm("fixture.pm_symdir", "docs/legal/sub/privacy-policy.md:Anchor Alpha")])
ledger("g1-32", [pm("fixture.pm_symleaf", "docs/legal/leaf.md:Anchor Alpha")])
import os
legal(root / "symdir")
w(root / "symdir/docs/notlegal/privacy-policy.md", PP)
os.symlink("../notlegal", root / "symdir/docs/legal/sub")
os.symlink("privacy-policy.md", root / "symdir/docs/legal/leaf.md")
# luks rows: the TS-1 ledger with only disclosed_as changed
base = json.loads((ts1.parent / "ts1-ledger.json").read_text())
for name, d in (("g1-1", PPX), ("g1-h1b", PPA)):
    b = json.loads(json.dumps(base)); b["stores"][0]["at_rest"]["disclosed_as"] = d
    w(root / f"{name}.json", json.dumps(b, indent=1))
b = json.loads(json.dumps(base))
b["stores"][0]["at_rest"]["exception"] = exc_store("x", d45)["at_rest"]["exception"]
w(root / "g1-29.json", json.dumps(b, indent=1))
PY

# run_case_counted <name> <exit> <needle> <n-failing> <args...>: exit code, needle AND the
# summary's failing-check count, so a fixture that FAILs for a second reason cannot pass.
run_case_counted() {
  local name="$1" expected="$2" needle="$3" nfail="$4"; shift 4
  local actual=0 out
  out="$(python3 "$SUT_EXEC" "$@" 2>&1)" || actual=$?
  if [[ "$actual" != "$expected" ]]; then fail "$name" "expected exit=$expected actual=$actual; output: $out"; return; fi
  if ! grep -qF -- "$needle" <<<"$out"; then fail "$name" "report did not mention '$needle'. output: $out"; return; fi
  if grep -qF -- " ${nfail} failing checks" <<<"$out"; then pass "$name"; else fail "$name" "expected ${nfail} failing checks. output: $out"; fi
}

# Guard 1 matrix
run_case_counted "G1-1 luks row with an unresolvable disclosed_as anchor -> FAIL" 1 \
  "hcloud_volume.git_data_luks disclosed_as docs/legal/privacy-policy.md:No Such Anchor Xyzzy does not resolve" 1 --repo-sweep --repo-root "$G_ROOT/luks" --ledger "$G_ROOT/g1-1.json" --today "$TODAY"
run_case_counted "G1-H1b control: the same luks row citing a present anchor -> PASS" 0 "encryption-posture:" 0 --repo-sweep --repo-root "$G_ROOT/luks" --ledger "$G_ROOT/g1-h1b.json" --today "$TODAY"
run_case_counted "G1-2 provider-managed row with an unresolvable anchor -> FAIL" 1 "fixture.pm_bad disclosed_as" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-2.json" --today "$TODAY"
run_case_counted "G1-H2c control: cert-on connection citing not-publicly-claimed is schema-valid -> PASS" 0 "encryption-posture:" 0 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-h2c.json" --today "$TODAY"
run_case_counted "G1-3 cert-on connection with an unresolvable anchor -> FAIL" 1 "fixture link on disclosed_as" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-3.json" --today "$TODAY"
run_case_counted "G1-4 second of two provider-managed rows unresolvable -> FAIL names the second" 1 \
  "fixture.pm_second disclosed_as docs/legal/privacy-policy.md:No Such Anchor Xyzzy does not resolve" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-4.json" --today "$TODAY"
run_case_counted "G1-5 a citation outside the repo root (file holds the anchor) -> FAIL hermetic" 1 "fixture.pm_outside disclosed_as" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-5.json" --today "$TODAY"
run_case_counted "G1-8 anchor absent from the published mirror -> FAIL" 1 "does not resolve in the published mirror plugins/soleur/docs/pages/legal/privacy-policy.md" 1 \
  --repo-sweep --repo-root "$G_ROOT/mirror-bad" --ledger "$G_ROOT/g1-8.json" --today "$TODAY"
python3 - "$G_ROOT/g1-8.json" "$G_ROOT/g1-8b.json" <<'PY'
import sys
s = open(sys.argv[1]).read()
assert s.count("docs/legal/privacy-policy.md:Anchor Alpha") == 1
open(sys.argv[2], "w").write(s.replace("docs/legal/privacy-policy.md:Anchor Alpha", "docs/legal//privacy-policy.md:Anchor Alpha"))
PY
# The anchor is in both files here, so only the normalisation check can FAIL this row (it kills
# the `norm = path_str` mutant, under which the doubled slash resolves in both files and PASSes).
run_case_counted "G1-8b a non-normalised docs/legal// spelling -> FAIL" 1 "must cite a regular file under docs/legal/" 1 \
  --repo-sweep --repo-root "$G_ROOT/mirror-ok" --ledger "$G_ROOT/g1-8b.json" --today "$TODAY"
run_case_counted "G1-H2b anchor in both the canonical file and its mirror -> PASS" 0 "encryption-posture:" 0 --repo-sweep --repo-root "$G_ROOT/mirror-ok" --ledger "$G_ROOT/g1-8.json" --today "$TODAY"
run_case_counted "G1-H2d no published mirror tree at all -> PASS" 0 "encryption-posture:" 0 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-8.json" --today "$TODAY"
G1_10_OUT="$(python3 "$SUT_EXEC" --repo-sweep --repo-root "$REPO_TS17" --ledger "$LEDGER_TS18" --today "$TODAY" 2>&1)" || true
G1_10_N="$(grep -c 'does not resolve' <<<"$G1_10_OUT" || true)"
if [[ "$G1_10_N" == "1" ]]; then pass "G1-10 TS-18 reports 'does not resolve' exactly once"; else fail "G1-10 TS-18 reports 'does not resolve' exactly once" "count=$G1_10_N output: $G1_10_OUT"; fi
G1_11_OUT="$(python3 "$SUT_EXEC" --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-11a.json" --today "$TODAY" 2>&1)" || true
G1_11_N="$(grep -c 'does not resolve' <<<"$G1_11_OUT" || true)"
if [[ "$G1_11_N" == "1" ]]; then pass "G1-11a cert-off connection, unresolvable anchor: 'does not resolve' exactly once"; else fail "G1-11a cert-off connection, unresolvable anchor: 'does not resolve' exactly once" "count=$G1_11_N output: $G1_11_OUT"; fi
run_case_counted "G1-11b cert-off connection whose resolvable anchor asserts TLS -> FAIL" 1 "asserts secure transport" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-11b.json" --today "$TODAY"
run_case_counted "G1-12 an empty disclosed_as on a store -> FAIL (not a silent not-claimed)" 1 "fixture.pm_empty disclosed_as is empty" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-12.json" --today "$TODAY"
run_case_counted "G1-12b a present-but-empty disclosed_as on a connection -> FAIL" 1 "fixture link blank disclosed_as is empty" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-12b.json" --today "$TODAY"
run_case_counted "G1-13 an empty anchor (matches at offset 0) -> FAIL" 1 "fixture.pm_trivial disclosed_as 'docs/legal/privacy-policy.md:' has an anchor shorter than 8" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-13.json" --today "$TODAY"
run_case_counted "G1-14 citing the published mirror instead of the canonical file -> FAIL" 1 "fixture.pm_mirrorcite disclosed_as plugins/soleur/docs/pages/legal/privacy-policy.md:Anchor Alpha must cite" 1 --repo-sweep --repo-root "$G_ROOT/mirror-ok" --ledger "$G_ROOT/g1-14.json" --today "$TODAY"
run_case_counted "G1-15 a file outside docs/legal/ whose name exists in the mirror -> FAIL" 1 "fixture.pm_other disclosed_as docs/other/privacy-policy.md:Anchor Alpha must cite" 1 --repo-sweep --repo-root "$G_ROOT/mirror-ok" --ledger "$G_ROOT/g1-15.json" --today "$TODAY"
run_case_counted "G1-16 a disclosed_as with no ':<anchor>' -> FAIL, no traceback" 1 "fixture.pm_nocolon disclosed_as docs/legal/privacy-policy.md has no ':<anchor>'" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-16.json" --today "$TODAY"
run_case_counted "G1-17 a canonical miss in a repo WITH the mirror is reported once" 1 "fixture.pm_bad disclosed_as" 1 --repo-sweep --repo-root "$G_ROOT/mirror-ok" --ledger "$G_ROOT/g1-2.json" --today "$TODAY"
run_case_counted "G1-19 plaintext row: only the published mirror asserts encryption -> FAIL" 1 "fixture.exc_claim disclosed_as docs/legal/privacy-policy.md:Anchor Alpha asserts encryption" 1 --repo-sweep --repo-root "$G_ROOT/mirror-enc" --ledger "$G_ROOT/g1-19.json" --today "$TODAY"
run_case_counted "G1-H19 control: the same row where neither copy asserts encryption -> PASS" 0 "encryption-posture:" 0 --repo-sweep --repo-root "$G_ROOT/mirror-ok" --ledger "$G_ROOT/g1-19.json" --today "$TODAY"
run_case_counted "G1-21 the mirror tree exists but this file has no mirror -> FAIL" 1 "fixture.pm_dpd disclosed_as docs/legal/data-protection-disclosure.md:Anchor Beta has no published mirror plugins/soleur/docs/pages/legal/data-protection-disclosure.md" 1 --repo-sweep --repo-root "$G_ROOT/mirror-bad" --ledger "$G_ROOT/g1-21.json" --today "$TODAY"
run_case_counted "G1-H21 control: the same citation with no mirror tree at all -> PASS" 0 "encryption-posture:" 0 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-21.json" --today "$TODAY"
run_case_counted "G1-22 an exception block on a provider-managed store (needs none) -> FAIL" 1 "fixture.pm_stray carries an exception block but needs none" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-22.json" --today "$TODAY"
run_case_counted "G1-23 an exception block on a cert-on connection (needs none) -> FAIL" 1 "fixture link stray in_transit carries an exception block but needs none" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-23.json" --today "$TODAY"
run_case_counted "G1-24 a 7-character anchor -> FAIL" 1 "fixture.pm_seven disclosed_as 'docs/legal/privacy-policy.md:Transpo' has an anchor shorter than 8" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-24.json" --today "$TODAY"
run_case_counted "G1-H24 control: an 8-character anchor present in the file -> PASS" 0 "encryption-posture:" 0 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-h24.json" --today "$TODAY"
run_case_counted "G1-25 a whitespace-padded 6-character anchor -> FAIL" 1 "fixture.pm_padded disclosed_as" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-25.json" --today "$TODAY"
run_case_counted "G1-26 an anchor spanning lines -> FAIL" 1 "fixture.pm_newline disclosed_as" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-26.json" --today "$TODAY"
run_case_counted "G1-12c a null disclosed_as on a connection -> FAIL, no traceback" 1 "fixture link null disclosed_as is empty or not a string" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-12c.json" --today "$TODAY"
run_case_counted "G1-27 a cert-on connection with NO disclosed_as key claims nothing -> PASS" 0 "encryption-posture:" 0 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-27.json" --today "$TODAY"
run_case_counted "G1-28 plaintext row whose anchor is missing from the mirror -> one FAIL, no traceback" 1 "fixture.exc_claim disclosed_as docs/legal/privacy-policy.md:Anchor Alpha does not resolve in the published mirror" 1 --repo-sweep --repo-root "$G_ROOT/mirror-bad" --ledger "$G_ROOT/g1-19.json" --today "$TODAY"
run_case_counted "G1-29 an exception block on a luks row (needs none) -> FAIL" 1 "hcloud_volume.git_data_luks carries an exception block but needs none (mechanism luks)" 1 --repo-sweep --repo-root "$G_ROOT/luks" --ledger "$G_ROOT/g1-29.json" --today "$TODAY"
run_case_counted "G1-30 a docs/legal file that does not exist -> FAIL names the path" 1 "docs/legal/no-such-file.md does not exist" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-30.json" --today "$TODAY"
# symdir holds two symlinks (sub + leaf.md), so Guard 1's fail-closed corpus symlink walk adds 2 FAILs alongside the 1 disclosed_as FAIL (total 3).
run_case_counted "G1-31 a citation through a symlinked directory under docs/legal/ -> FAIL" 1 "fixture.pm_symdir disclosed_as docs/legal/sub/privacy-policy.md:Anchor Alpha must cite" 3 --repo-sweep --repo-root "$G_ROOT/symdir" --ledger "$G_ROOT/g1-31.json" --today "$TODAY"
run_case_counted "G1-32 a citation of a symlinked file under docs/legal/ -> FAIL" 1 "fixture.pm_symleaf disclosed_as docs/legal/leaf.md:Anchor Alpha must cite" 3 --repo-sweep --repo-root "$G_ROOT/symdir" --ledger "$G_ROOT/g1-32.json" --today "$TODAY"
run_case_counted "G1-20 plaintext row: only a SECOND occurrence of the anchor asserts encryption -> FAIL" 1 "fixture.exc_claim disclosed_as docs/legal/privacy-policy.md:Anchor Alpha asserts encryption" 1 --repo-sweep --repo-root "$G_ROOT/multi" --ledger "$G_ROOT/g1-19.json" --today "$TODAY"

# Guard 2 matrix
LEDGER_G2_1="$G_ROOT/g2-1.json"
mk_exception_ledger "$LEDGER_G2_1" "{
          \"justification\": \"Redis AOF encryption lands in a follow-up; the job payloads are short-lived\",
          \"tracking_issue\": \"#6600\",
          \"reevaluate_when\": \"when the Redis-to-LUKS cutover (mirrors #6588) ships\",
          \"expires_on\": \"$D91\"
        }"
LEDGER_G2_4="$G_ROOT/g2-4.json"
sed "s/\"expires_on\": \"$D91\"/\"expires_on\": \"$D90\"/" "$LEDGER_G2_1" > "$LEDGER_G2_4"
run_case_counted "G2-1 store exception 91 days out -> FAIL" 1 "hcloud_volume.inngest_redis exception.expires_on $D91 is 91 days out (> 90" 1 --repo-sweep --repo-root "$REPO_EXC" --ledger "$LEDGER_G2_1" --today "$TODAY"
run_case_counted "G2-7 the FAIL line prints the latest allowed date" 1 "on or before $D90" 1 --repo-sweep --repo-root "$REPO_EXC" --ledger "$LEDGER_G2_1" --today "$TODAY"
run_case_counted "G2-4 store exception exactly 90 days out -> PASS (boundary)" 0 "encryption-posture:" 0 --repo-sweep --repo-root "$REPO_EXC" --ledger "$LEDGER_G2_4" --today "$TODAY"
run_case_counted "G2-2 cert-off connection exception 91 days out -> FAIL" 1 "fixture link off in_transit exception.expires_on $D91 is 91 days out" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g2-2.json" --today "$TODAY"
run_case_counted "G2-3 second of two store exceptions 91 days out -> FAIL names the second" 1 "fixture.exc_second exception.expires_on $D91 is 91 days out" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g2-3.json" --today "$TODAY"
run_case_counted "G2-H2 connection exception 45 days out -> PASS" 0 "encryption-posture:" 0 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g2-h2.json" --today "$TODAY"
run_case_counted "G2-8 an impossible calendar date (2027-02-30) -> FAIL line, no traceback" 1 "fixture.exc_bad_date exception.expires_on '2027-02-30' is missing or not a real YYYY-MM-DD date" 1 --repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g2-8.json" --today "$TODAY"

# IC-1 instrument control: run_case_counted itself must reject a wrong exit, a wrong needle and a
# wrong failing-check count (each row above relies on it; gutting it would leave every row green).
IC_OUT="$(p0=$PASS; f0=$FAIL
  G2A=(--repo-sweep --repo-root "$G_ROOT/pm" --ledger "$G_ROOT/g1-2.json" --today "$TODAY")
  run_case_counted "ic-exit" 0 "fixture.pm_bad disclosed_as" 1 "${G2A[@]}" >/dev/null
  run_case_counted "ic-needle" 1 "no such needle xyzzy" 1 "${G2A[@]}" >/dev/null
  run_case_counted "ic-count" 1 "fixture.pm_bad disclosed_as" 2 "${G2A[@]}" >/dev/null
  run_case_counted "ic-good" 1 "fixture.pm_bad disclosed_as" 1 "${G2A[@]}" >/dev/null
  echo "$((PASS - p0))/$((FAIL - f0))")"
if [[ "$IC_OUT" == "1/3" ]]; then pass "IC-1 run_case_counted rejects a wrong exit, needle and count (and accepts a right one)"; else fail "IC-1 run_case_counted rejects a wrong exit, needle and count (and accepts a right one)" "PASS/FAIL inside the control = $IC_OUT (expected 1/3)"; fi

# Guard 1 / Guard 2 mutation rows
run_mutation "MB-14/G1-1" "MB-14" "$G_ROOT/luks" "$G_ROOT/g1-1.json"
run_mutation "MB-14/G1-2" "MB-14" "$G_ROOT/pm" "$G_ROOT/g1-2.json"
run_mutation "MB-14/G1-3" "MB-14" "$G_ROOT/pm" "$G_ROOT/g1-3.json"
run_mutation "MB-14/G1-4" "MB-14" "$G_ROOT/pm" "$G_ROOT/g1-4.json"
run_mutation "MB-14/TS-18" "MB-14" "$REPO_TS17" "$LEDGER_TS18"
run_mutation "MB-16/G1-8" "MB-16" "$G_ROOT/mirror-bad" "$G_ROOT/g1-8.json"
run_mutation "MB-15/G2-1" "MB-15" "$REPO_EXC" "$LEDGER_G2_1"
# Reorder, not delete: the helper call moves below check_at_rest's luks early return
# (the range is scoped to check_at_rest because `if mech == "luks":` also occurs in run_sweep).
G17_PROG='/^def check_at_rest/,/^def /{/^    regions = check_disclosed_as_resolves(/d;/return  # resolved separately by check_luks_row()/a\
    regions = check_disclosed_as_resolves(store, ar.get("disclosed_as"), repo_root, fails)
}'
# Both halves must land: a reworded anchor would let only the delete land, and G1-7 would then
# silently test a deletion instead of the reorder it names.
sed -e "$G17_PROG" "$SUT_PKG_DIR/sweep.py" > "$TMPDIR_TEST/g17-probe.py"
if python3 - "$TMPDIR_TEST/g17-probe.py" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
body = src[src.index("def check_at_rest"):]
body = body[:body.index("\ndef ", 1)]
lines = body.splitlines()
calls = [i for i, l in enumerate(lines) if "check_disclosed_as_resolves(" in l]
ret = [i for i, l in enumerate(lines) if "return  # resolved separately by check_luks_row()" in l]
sys.exit(0 if len(calls) == 1 and len(ret) == 1 and calls[0] > ret[0] else 1)
PY
then pass "G1-7a the reorder mutation lands both halves (call moved below the luks return)"; else fail "G1-7a the reorder mutation lands both halves (call moved below the luks return)" "probe: $TMPDIR_TEST/g17-probe.py"; fi
run_mutation_sed "G1-7 reorder" "$G17_PROG" "$G_ROOT/luks" "$G_ROOT/g1-1.json"
run_mutation_sed "G2-6 ceiling 90->91" 's/^EXCEPTION_MAX_DAYS = 90$/EXCEPTION_MAX_DAYS = 91/' "$REPO_EXC" "$LEDGER_G2_1"

# ===========================================================================
# R-PR3C-LEDGER-LUKS (#13365): non-IaC bind_mounted_onto LUKS rows
# (BM-1..BM-12 + MB-B1..MB-B5 mutation battery). Synthesized fixtures only.
# ===========================================================================
BM_ROOT="$TMPDIR_TEST/bm"
assert_fixture_dir "$BM_ROOT"
mkdir -p "$BM_ROOT"

mk_bm_repo() {
  local dst="$1"
  assert_fixture_dir "$dst"
  cp -r "$WC" "$dst"
  cat >> "$dst/$INFRA/cloud-init.yml" <<'EOF'
  - mountpoint -q /mnt/data && [ "$(findmnt -no SOURCE /mnt/data)" = /dev/mapper/workspaces ] || poweroff -f
  - |
    docker run -d \
      -v /mnt/data/workspaces:/workspaces \
      -v /mnt/data/worktrees/first-boot/worktrees:/var/lib/soleur/worktrees \
      -v /mnt/data/worktrees/first-boot/claude:/home/soleur/.claude \
      soleur-web
EOF
  write_file "$dst/$INFRA/ci-deploy.sh" <<'EOF'
#!/usr/bin/env bash
WORKTREES_LUKS_EXPECTED_SOURCE="${WORKTREES_LUKS_EXPECTED_SOURCE:-/dev/mapper/workspaces}"
verify_worktrees_luks_mount() {
  [[ "$src" == "$WORKTREES_LUKS_EXPECTED_SOURCE" ]]
}
# canary container
docker run -d \
  -v /mnt/data/workspaces:/workspaces \
  -v "${CANARY_WORKTREE_DIR}/worktrees:/var/lib/soleur/worktrees" \
  -v "${CANARY_WORKTREE_DIR}/claude:/home/soleur/.claude" \
  soleur-web
# prod container
docker run -d \
  -v /mnt/data/workspaces:/workspaces \
  -v "${PROD_WORKTREE_DIR}/worktrees:/var/lib/soleur/worktrees" \
  -v "${PROD_WORKTREE_DIR}/claude:/home/soleur/.claude" \
  soleur-web
EOF
  write_file "$dst/apps/web-platform/server/readiness.ts" <<'EOF'
// Fixture readiness checks for R-PR3C-LEDGER-LUKS
const READY_URL = "https://example.invalid/internal/readyz";
export function buildReadiness() {
  return {
    url: READY_URL,
    worktrees_on_luks: true,
    worktrees_writable: true,
    transcripts_on_luks: true,
    transcripts_writable: true,
  };
}
EOF
}

BM_REPO="$BM_ROOT/canonical"
mk_bm_repo "$BM_REPO"

python3 - "$BM_ROOT" "$WC_LEDGER" "$INFRA" <<'PY'
import copy, json, sys
from pathlib import Path

root = Path(sys.argv[1])
wc_base = json.loads(Path(sys.argv[2]).read_text())
infra = sys.argv[3]

def write_json(name, obj):
    (root / f"{name}.json").write_text(json.dumps(obj, indent=2))

def bm_row(store="web_host.container_writable_layer", mapper="workspaces", stores=None, mount_points=None, enforced_by=None):
    return {
        "store": store,
        "kind": "guest-luks-volume",
        "bind_mounted_onto": {
            "mapper": mapper,
            "stores": stores if stores is not None else [
                "hcloud_volume.workspaces_luks",
                "hcloud_volume.workspaces",
            ],
            "mount_points": mount_points if mount_points is not None else [
                {
                    "file": f"{infra}/ci-deploy.sh",
                    "container_paths": [
                        "/var/lib/soleur/worktrees",
                        "/home/soleur/.claude",
                    ],
                    "min_occurrences": 2,
                },
                {
                    "file": f"{infra}/cloud-init.yml",
                    "container_paths": [
                        "/var/lib/soleur/worktrees",
                        "/home/soleur/.claude",
                    ],
                    "min_occurrences": 1,
                },
            ],
            "enforced_by": enforced_by if enforced_by is not None else [
                {
                    "file": f"{infra}/ci-deploy.sh",
                    "anchors": [
                        "verify_worktrees_luks_mount",
                        "WORKTREES_LUKS_EXPECTED_SOURCE",
                    ],
                },
                {
                    "file": "apps/web-platform/server/readiness.ts",
                    "anchors": [
                        "worktrees_on_luks",
                        "worktrees_writable",
                        "transcripts_on_luks",
                        "transcripts_writable",
                    ],
                },
            ],
        },
        "at_rest": {
            "mechanism": "luks",
            "evidence": "fixture bind_mounted_onto LUKS row",
            "defends_against": "a seized or RMA'd disk; a raw volume snapshot",
            "does_not_defend": "a leaked credential or root compromise on the unlocked host",
            "disclosed_as": "not-publicly-claimed",
            "live_verification": "unavailable:no probe in this fixture",
        },
    }

def mk_bm_ledger(extra_row=None):
    led = copy.deepcopy(wc_base)
    row = extra_row if extra_row is not None else bm_row()
    led["non_iac_stores"] = [row["store"]]
    led["stores"].append(row)
    return led

# BM-1: positive control
write_json("bm1", mk_bm_ledger())

# BM-2: IaC hcloud_volume.workspaces attempting bind_mounted_onto (paired with MB-B1)
led2 = copy.deepcopy(wc_base)
led2["stores"][1] = bm_row(
    store="hcloud_volume.workspaces",
    stores=["hcloud_volume.workspaces_luks"],
)
write_json("bm2", led2)

# BM-2b: Terraform-inventoried non-store resource (hcloud_server.web) attempting bind_mounted_onto
led2b = mk_bm_ledger(bm_row(store="hcloud_server.web"))
write_json("bm2b", led2b)

# BM-2c: undeclared store_classes address (not in .tf) attempting bind_mounted_onto
led2c = mk_bm_ledger(bm_row(store="hcloud_volume.phantom_unbuilt"))
write_json("bm2c", led2c)

# BM-3: row carrying BOTH device_binding and bind_mounted_onto -> FAIL schema
led3 = copy.deepcopy(wc_base)
led3["stores"][0]["bind_mounted_onto"] = bm_row()["bind_mounted_onto"]
write_json("bm3", led3)

# BM-4: plaintext-exception row carrying bind_mounted_onto -> FAIL schema
led4 = mk_bm_ledger()
led4["stores"][-1]["at_rest"]["mechanism"] = "plaintext-exception"
led4["stores"][-1]["at_rest"]["exception"] = {
    "justification": "fixture exception for bm4 schema test",
    "tracking_issue": "#13365",
    "reevaluate_when": "never -- fixture row",
    "expires_on": "2026-09-01",
}
write_json("bm4", led4)

# BM-4b: mechanism:luks with NEITHER device_binding nor bind_mounted_onto -> FAIL
led4b = mk_bm_ledger()
del led4b["stores"][-1]["bind_mounted_onto"]
write_json("bm4b", led4b)

# BM-5: backing store is plaintext-exception -> FAIL (paired with MB-B2)
led5 = mk_bm_ledger()
led5["store_classes"]["hcloud_volume"]["mechanisms"] = ["luks", "plaintext-exception"]
ws_row = led5["stores"][1]
del ws_row["device_binding"]
ws_row["at_rest"]["mechanism"] = "plaintext-exception"
ws_row["at_rest"]["exception"] = {
    "justification": "fixture plaintext backing store for bm5",
    "tracking_issue": "#13365",
    "reevaluate_when": "never -- fixture row",
    "expires_on": "2026-09-01",
}
write_json("bm5", led5)

# BM-5b: backing plaintext-exception row retaining bare device_binding (no apparatus/key_chain) -> FAIL
led5b = mk_bm_ledger()
led5b["store_classes"]["hcloud_volume"]["mechanisms"] = ["luks", "plaintext-exception"]
ws_row5b = led5b["stores"][1]
ws_row5b["device_binding"] = {
    "volume": ws_row5b["device_binding"]["volume"],
    "attachment": ws_row5b["device_binding"]["attachment"],
    "mapper": ws_row5b["device_binding"]["mapper"],
}
ws_row5b["at_rest"]["mechanism"] = "plaintext-exception"
ws_row5b["at_rest"]["exception"] = {
    "justification": "fixture plaintext backing store with bare device_binding for bm5b",
    "tracking_issue": "#13365",
    "reevaluate_when": "never -- fixture row",
    "expires_on": "2026-09-01",
}
write_json("bm5b", led5b)

# BM-6: backing store is itself bind_mounted_onto (transitive chain) -> FAIL (MB-B2)
led6 = mk_bm_ledger()
chain_row = bm_row(
    store="web_host.secondary_writable_layer",
    stores=["web_host.container_writable_layer"],
)
led6["non_iac_stores"].append(chain_row["store"])
led6["stores"].append(chain_row)
write_json("bm6", led6)

# BM-7: backing store device_binding.mapper != bind_mounted_onto.mapper -> FAIL (MB-B2)
led7 = mk_bm_ledger(bm_row(mapper="wrong-mapper"))
write_json("bm7", led7)

# BM-7b: backing store references itself -> FAIL (MB-B2)
led7b = mk_bm_ledger(bm_row(stores=["web_host.container_writable_layer"]))
write_json("bm7b", led7b)

# BM-7c: backing store missing from ledger -> FAIL (MB-B2)
led7c = mk_bm_ledger(bm_row(stores=["hcloud_volume.does_not_exist"]))
write_json("bm7c", led7c)

# BM-7d: duplicate backing-store rows (len(matches) > 1) -> FAIL (MB-B2)
led7d = mk_bm_ledger()
led7d["stores"].insert(1, copy.deepcopy(led7d["stores"][0]))
write_json("bm7d", led7d)

# BM-10e: URL inside JS string literal as enforcement anchor -> PASS (proves // inside string preserved)
led10e = mk_bm_ledger()
led10e["stores"][-1]["bind_mounted_onto"]["enforced_by"][1]["anchors"].append(
    "https://example.invalid/internal/readyz"
)
write_json("bm10e", led10e)

# BM-11 path confinement cases
# BM-11a: non-canonical path (./) in mount_points
led11a = mk_bm_ledger()
led11a["stores"][-1]["bind_mounted_onto"]["mount_points"][0]["file"] = f"./{infra}/ci-deploy.sh"
write_json("bm11a", led11a)

# BM-11b: .. traversal in enforced_by
led11b = mk_bm_ledger()
led11b["stores"][-1]["bind_mounted_onto"]["enforced_by"][1]["file"] = f"{infra}/../server/readiness.ts"
write_json("bm11b", led11b)

# BM-11c: symlink in mount_points
led11c = mk_bm_ledger()
led11c["stores"][-1]["bind_mounted_onto"]["mount_points"][0]["file"] = f"{infra}/ci-deploy-link.sh"
write_json("bm11c", led11c)

# BM-11d: symlink in enforced_by
led11d = mk_bm_ledger()
led11d["stores"][-1]["bind_mounted_onto"]["enforced_by"][1]["file"] = "apps/web-platform/server/readiness-link.ts"
write_json("bm11d", led11d)

# BM-11e: mount_points outside apps/*/infra/
led11e = mk_bm_ledger()
led11e["stores"][-1]["bind_mounted_onto"]["mount_points"][0]["file"] = "apps/web-platform/server/readiness.ts"
write_json("bm11e", led11e)

# BM-11f: enforced_by outside apps/
led11f = mk_bm_ledger()
led11f["stores"][-1]["bind_mounted_onto"]["enforced_by"][1]["file"] = "scripts/helper.ts"
write_json("bm11f", led11f)

# BM-11g: enforced_by directly under apps/ (< 3 path parts)
led11g = mk_bm_ledger()
led11g["stores"][-1]["bind_mounted_onto"]["enforced_by"][1]["file"] = "apps/top.ts"
write_json("bm11g", led11g)

# BM-11h: missing/non-existent enforced_by file -> clean FAIL (no traceback)
led11h = mk_bm_ledger()
led11h["stores"][-1]["bind_mounted_onto"]["enforced_by"][1]["file"] = "apps/web-platform/server/does-not-exist.ts"
write_json("bm11h", led11h)

# BM-11i: absolute path /etc/passwd in enforced_by -> FAIL
led11i = mk_bm_ledger()
led11i["stores"][-1]["bind_mounted_onto"]["enforced_by"][1]["file"] = "/etc/passwd"
write_json("bm11i", led11i)

# BM-12 malformed shapes -> FAIL schema (no traceback)
led12a = mk_bm_ledger()
led12a["stores"][-1]["bind_mounted_onto"]["stores"] = []
write_json("bm12a", led12a)

led12b = mk_bm_ledger()
led12b["stores"][-1]["bind_mounted_onto"]["stores"] = ["hcloud_volume.workspaces_luks", "hcloud_volume.workspaces_luks"]
write_json("bm12b", led12b)

led12c = mk_bm_ledger()
led12c["stores"][-1]["bind_mounted_onto"]["enforced_by"][1]["anchors"] = ["short77"]
write_json("bm12c", led12c)

led12d = mk_bm_ledger()
led12d["stores"][-1]["bind_mounted_onto"]["mount_points"][0]["min_occurrences"] = True
write_json("bm12d", led12d)

led12e = mk_bm_ledger()
led12e["stores"][-1]["bind_mounted_onto"]["mount_points"][0]["min_occurrences"] = 0
write_json("bm12e", led12e)

led12f = mk_bm_ledger()
led12f["stores"][-1]["bind_mounted_onto"]["unexpected_extra"] = "nope"
write_json("bm12f", led12f)

led12g = mk_bm_ledger()
led12g["stores"][-1]["bind_mounted_onto"]["mount_points"][0]["container_paths"] = ["relative/no/leading/slash"]
write_json("bm12g", led12g)

led12h = mk_bm_ledger()
led12h["stores"][-1]["bind_mounted_onto"]["enforced_by"][0]["extra_key"] = 1
write_json("bm12h", led12h)
PY

bm_variant() {
  local dst="$BM_ROOT/repo-$1"
  assert_fixture_dir "$dst"
  cp -r "$BM_REPO" "$dst"
  printf '%s' "$dst"
}

run_case_counted "BM-1 non-IaC bind_mounted_onto LUKS row backed by singleton+indexed device_binding -> PASS" 0 \
  "encryption-posture:" 0 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

run_case_counted "BM-2 IaC hcloud_volume attempting bind_mounted_onto -> FAIL hard IaC partition" 1 \
  "cannot use bind_mounted_onto" 1 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm2.json" --today "$TODAY"
run_case_counted "BM-2b Terraform-inventoried non-store resource attempting bind_mounted_onto -> FAIL hard IaC partition" 1 \
  "cannot use bind_mounted_onto" 1 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm2b.json" --today "$TODAY"
run_case_counted "BM-2c undeclared store_classes address attempting bind_mounted_onto -> FAIL hard IaC partition" 1 \
  "cannot use bind_mounted_onto" 1 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm2c.json" --today "$TODAY"

run_case_reports "BM-3 row carrying both device_binding and bind_mounted_onto -> FAIL schema" 1 \
  "ledger schema" --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm3.json" --today "$TODAY"
run_case_reports "BM-4 plaintext-exception row carrying bind_mounted_onto -> FAIL schema" 1 \
  "ledger schema" --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm4.json" --today "$TODAY"
run_case_counted "BM-4b mechanism:luks with neither device_binding nor bind_mounted_onto -> FAIL" 1 \
  "requires device_binding" 1 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm4b.json" --today "$TODAY"

run_case_counted "BM-5 backing store is plaintext-exception -> FAIL direct device_binding luks" 1 \
  "not a direct device_binding luks row" 1 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm5.json" --today "$TODAY"
run_case_counted "BM-5b backing plaintext-exception row retaining bare device_binding -> FAIL direct device_binding luks" 1 \
  "not a direct device_binding luks row" 1 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm5b.json" --today "$TODAY"
run_case_counted "BM-6 backing store is itself bind_mounted_onto (transitive chain) -> FAIL" 1 \
  "not a direct device_binding luks row" 1 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm6.json" --today "$TODAY"
run_case_counted "BM-7 backing store device_binding.mapper != bind_mounted_onto.mapper -> FAIL" 1 \
  "does not match backing store" 1 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm7.json" --today "$TODAY"
run_case_counted "BM-7b bind_mounted_onto.stores self-reference -> FAIL" 1 \
  "cannot reference itself" 1 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm7b.json" --today "$TODAY"
run_case_counted "BM-7c bind_mounted_onto.stores missing target -> FAIL" 1 \
  "resolved to 0 ledger row" 1 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm7c.json" --today "$TODAY"
run_case_counted "BM-7d duplicate backing-store rows -> FAIL" 1 \
  "resolved to 2 ledger row" 1 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm7d.json" --today "$TODAY"

# BM-8 / BM-8b / BM-8c / BM-8d / BM-8e: -v bind-mount hardening
BM_V8="$(bm_variant bm8-removed)"
sed -i '/PROD_WORKTREE_DIR.*\/home\/soleur\/.claude/d' "$BM_V8/$INFRA/ci-deploy.sh"
run_case_counted "BM-8 one -v ...:/home/soleur/.claude mount removed below min_occurrences -> FAIL" 1 \
  "bind-mount(s) (expected >= 2)" 1 --repo-sweep --repo-root "$BM_V8" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

BM_V8B="$(bm_variant bm8-commented)"
# shellcheck disable=SC2016  # literal ${PROD_WORKTREE_DIR} text in fixture sed pattern
sed -i 's|^\( *-v "\${PROD_WORKTREE_DIR}/claude:/home/soleur/.claude"\)|# \1|' "$BM_V8B/$INFRA/ci-deploy.sh"
run_case_counted "BM-8b one -v ...:/home/soleur/.claude mount #-commented below min_occurrences -> FAIL" 1 \
  "bind-mount(s) (expected >= 2)" 1 --repo-sweep --repo-root "$BM_V8B" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

BM_V8C="$(bm_variant bm8-prefix-decoy)"
# shellcheck disable=SC2016  # literal ${PROD_WORKTREE_DIR} text in fixture sed pattern
sed -i 's|-v "\${PROD_WORKTREE_DIR}/worktrees:/var/lib/soleur/worktrees"|-v /mnt/data/x:/var/lib/soleur/worktrees-other|' "$BM_V8C/$INFRA/ci-deploy.sh"
run_case_counted "BM-8c -v prefix decoy :/var/lib/soleur/worktrees-other rejected -> FAIL" 1 \
  "bind-mount(s) (expected >= 2)" 1 --repo-sweep --repo-root "$BM_V8C" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

BM_V8D="$(bm_variant bm8-named-volume)"
# shellcheck disable=SC2016  # literal ${PROD_WORKTREE_DIR} text in fixture sed pattern
sed -i 's|-v "\${PROD_WORKTREE_DIR}/worktrees:/var/lib/soleur/worktrees"|-v worktrees_vol:/var/lib/soleur/worktrees|' "$BM_V8D/$INFRA/ci-deploy.sh"
run_case_counted "BM-8d bare Docker named volume worktrees_vol rejected -> FAIL" 1 \
  "bind-mount(s) (expected >= 2)" 1 --repo-sweep --repo-root "$BM_V8D" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

BM_V8E="$(bm_variant bm8-partial-quote)"
# shellcheck disable=SC2016  # literal ${PROD_WORKTREE_DIR} and $HOST_DIR text in fixture sed pattern
sed -i 's|-v "\${PROD_WORKTREE_DIR}/worktrees:/var/lib/soleur/worktrees"|-v "$HOST_DIR":/var/lib/soleur/worktrees|' "$BM_V8E/$INFRA/ci-deploy.sh"
run_case_counted "BM-8e partially quoted host path -v \"\$HOST_DIR\":/var/lib/soleur/worktrees accepted -> PASS" 0 \
  "encryption-posture:" 0 --repo-sweep --repo-root "$BM_V8E" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

# BM-9 / BM-9b / BM-9c: /dev/mapper/workspaces removed, #-commented, or suffixed in cloud-init.yml
BM_V9="$(bm_variant bm9-removed)"
sed -i '/\/dev\/mapper\/workspaces/d' "$BM_V9/$INFRA/cloud-init.yml"
run_case_counted "BM-9 /dev/mapper/workspaces removed in cloud-init.yml -> FAIL" 1 \
  "does not reference '/dev/mapper/workspaces'" 1 --repo-sweep --repo-root "$BM_V9" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

BM_V9B="$(bm_variant bm9-commented)"
sed -i 's|^\( *- mountpoint -q /mnt/data.*\)$|  # \1|' "$BM_V9B/$INFRA/cloud-init.yml"
run_case_counted "BM-9b /dev/mapper/workspaces #-commented in cloud-init.yml -> FAIL" 1 \
  "does not reference '/dev/mapper/workspaces'" 1 --repo-sweep --repo-root "$BM_V9B" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

BM_V9C="$(bm_variant bm9-suffixed)"
sed -i 's|/dev/mapper/workspaces|/dev/mapper/workspaces-old|g' "$BM_V9C/$INFRA/cloud-init.yml"
run_case_counted "BM-9c suffixed mapper /dev/mapper/workspaces-old rejected by token boundary -> FAIL" 1 \
  "does not reference '/dev/mapper/workspaces'" 1 --repo-sweep --repo-root "$BM_V9C" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

# BM-10 / BM-10b..BM-10h: enforcement anchors + JS/TS comment, regex, and template scanning
BM_V10="$(bm_variant bm10-removed)"
sed -i '/transcripts_on_luks/d' "$BM_V10/apps/web-platform/server/readiness.ts"
run_case_counted "BM-10 transcripts_on_luks removed from readiness.ts -> FAIL" 1 \
  "missing anchor 'transcripts_on_luks'" 1 --repo-sweep --repo-root "$BM_V10" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

BM_V10B="$(bm_variant bm10-line-comment)"
sed -i 's|^\( *transcripts_on_luks: true,\)$|// \1|' "$BM_V10B/apps/web-platform/server/readiness.ts"
run_case_counted "BM-10b transcripts_on_luks only inside // comment in readiness.ts -> FAIL" 1 \
  "missing anchor 'transcripts_on_luks'" 1 --repo-sweep --repo-root "$BM_V10B" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

BM_V10C="$(bm_variant bm10-block-comment)"
sed -i 's|^\( *transcripts_on_luks: true,\)$|/* \1 */|' "$BM_V10C/apps/web-platform/server/readiness.ts"
run_case_counted "BM-10c transcripts_on_luks only inside /* */ comment in readiness.ts -> FAIL" 1 \
  "missing anchor 'transcripts_on_luks'" 1 --repo-sweep --repo-root "$BM_V10C" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

BM_V10D="$(bm_variant bm10-sh-comment)"
sed -i 's|^verify_worktrees_luks_mount()| # verify_worktrees_luks_mount()|' "$BM_V10D/$INFRA/ci-deploy.sh"
run_case_counted "BM-10d verify_worktrees_luks_mount only inside # comment in ci-deploy.sh -> FAIL" 1 \
  "missing anchor 'verify_worktrees_luks_mount'" 1 --repo-sweep --repo-root "$BM_V10D" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

run_case_counted "BM-10e URL containing // inside JS string literal preserved as anchor -> PASS" 0 \
  "encryption-posture:" 0 --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/bm10e.json" --today "$TODAY"

BM_V10F="$(bm_variant bm10-regex-quote-comment)"
write_file "$BM_V10F/apps/web-platform/server/readiness.ts" <<'EOF'
const READY_URL = "https://example.invalid/internal/readyz";
const QUOTE_RE = /[`'"]/; // transcripts_on_luks
export function buildReadiness() {
  return {
    url: READY_URL,
    re: QUOTE_RE,
    worktrees_on_luks: true,
    worktrees_writable: true,
    transcripts_writable: true,
  };
}
EOF
run_case_counted "BM-10f JS regex literal containing backtick/quote before // comment still strips comment -> FAIL" 1 \
  "missing anchor 'transcripts_on_luks'" 1 --repo-sweep --repo-root "$BM_V10F" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

BM_V10G="$(bm_variant bm10-regex-slash-star)"
write_file "$BM_V10G/apps/web-platform/server/readiness.ts" <<'EOF'
const READY_URL = "https://example.invalid/internal/readyz";
export function buildReadiness(p = "/mnt/data/") {
  const clean = p.replace(/\/*$/, "");
  return {
    url: READY_URL,
    clean,
    worktrees_on_luks: true,
    worktrees_writable: true,
    transcripts_on_luks: true,
    transcripts_writable: true,
  };
}
EOF
run_case_counted "BM-10g JS regex literal containing /* does not blank subsequent real anchor -> PASS" 0 \
  "encryption-posture:" 0 --repo-sweep --repo-root "$BM_V10G" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

BM_V10H="$(bm_variant bm10-template-interp-comment)"
write_file "$BM_V10H/apps/web-platform/server/readiness.ts" <<'EOF'
const READY_URL = "https://example.invalid/internal/readyz";
export function buildReadiness() {
  const tag = `${ /* transcripts_on_luks */ "ok" }`;
  return {
    url: READY_URL,
    tag,
    worktrees_on_luks: true,
    worktrees_writable: true,
    transcripts_writable: true,
  };
}
EOF
run_case_counted "BM-10h JS template literal interpolation /* */ comment stripped -> FAIL" 1 \
  "missing anchor 'transcripts_on_luks'" 1 --repo-sweep --repo-root "$BM_V10H" --ledger "$BM_ROOT/bm1.json" --today "$TODAY"

# BM-11: canonical hermetic path confinement
BM_V11="$(bm_variant bm11-paths)"
ln -s ci-deploy.sh "$BM_V11/$INFRA/ci-deploy-link.sh"
ln -s readiness.ts "$BM_V11/apps/web-platform/server/readiness-link.ts"
write_file "$BM_V11/scripts/helper.ts" <<'EOF'
export const worktrees_on_luks = true;
export const worktrees_writable = true;
export const transcripts_on_luks = true;
export const transcripts_writable = true;
EOF
write_file "$BM_V11/apps/top.ts" <<'EOF'
export const worktrees_on_luks = true;
export const worktrees_writable = true;
export const transcripts_on_luks = true;
export const transcripts_writable = true;
EOF
run_case_counted "BM-11a non-canonical ./ path in mount_points -> FAIL" 1 \
  "canonical relative path" 1 --repo-sweep --repo-root "$BM_V11" --ledger "$BM_ROOT/bm11a.json" --today "$TODAY"
run_case_counted "BM-11b .. traversal in enforced_by -> FAIL" 1 \
  "canonical relative path" 1 --repo-sweep --repo-root "$BM_V11" --ledger "$BM_ROOT/bm11b.json" --today "$TODAY"
run_case_counted "BM-11c symlink in mount_points -> FAIL" 1 \
  "canonical relative path" 1 --repo-sweep --repo-root "$BM_V11" --ledger "$BM_ROOT/bm11c.json" --today "$TODAY"
run_case_counted "BM-11d symlink in enforced_by -> FAIL" 1 \
  "canonical relative path" 1 --repo-sweep --repo-root "$BM_V11" --ledger "$BM_ROOT/bm11d.json" --today "$TODAY"
run_case_counted "BM-11e mount_points outside apps/*/infra/ -> FAIL" 1 \
  "canonical relative path" 1 --repo-sweep --repo-root "$BM_V11" --ledger "$BM_ROOT/bm11e.json" --today "$TODAY"
run_case_counted "BM-11f enforced_by outside apps/ -> FAIL" 1 \
  "canonical relative path" 1 --repo-sweep --repo-root "$BM_V11" --ledger "$BM_ROOT/bm11f.json" --today "$TODAY"
run_case_counted "BM-11g enforced_by directly under apps/ (<3 parts) -> FAIL" 1 \
  "canonical relative path" 1 --repo-sweep --repo-root "$BM_V11" --ledger "$BM_ROOT/bm11g.json" --today "$TODAY"
run_case_counted "BM-11h missing/non-existent enforced_by file -> clean FAIL (no traceback)" 1 \
  "canonical relative path" 1 --repo-sweep --repo-root "$BM_V11" --ledger "$BM_ROOT/bm11h.json" --today "$TODAY"
run_case_counted "BM-11i absolute path /etc/passwd in enforced_by -> FAIL" 1 \
  "canonical relative path" 1 --repo-sweep --repo-root "$BM_V11" --ledger "$BM_ROOT/bm11i.json" --today "$TODAY"

# BM-12: malformed shapes -> FAIL schema (no traceback)
for bm12_pair in \
  "bm12a|empty stores[]" \
  "bm12b|duplicate stores[]" \
  "bm12c|anchor shorter than 8 chars" \
  "bm12d|min_occurrences boolean true" \
  "bm12e|min_occurrences 0" \
  "bm12f|extra key on bind_mounted_onto" \
  "bm12g|container_paths without leading slash" \
  "bm12h|extra key on enforced_by item"
do
  IFS='|' read -r bm12_id bm12_desc <<<"$bm12_pair"
  run_case_reports "BM-12 (${bm12_id}) ${bm12_desc} -> FAIL schema (no traceback)" 1 \
    "ledger schema" --repo-sweep --repo-root "$BM_REPO" --ledger "$BM_ROOT/${bm12_id}.json" --today "$TODAY"
done

# Mutation battery for R-PR3C-LEDGER-LUKS (MB-B1..MB-B5)
run_mutation "MB-B1" "MB-B1" "$BM_REPO" "$BM_ROOT/bm2.json"
run_mutation "MB-B2" "MB-B2" "$BM_REPO" "$BM_ROOT/bm5.json"
run_mutation "MB-B3" "MB-B3" "$BM_V8" "$BM_ROOT/bm1.json"
run_mutation "MB-B4" "MB-B4" "$BM_V9" "$BM_ROOT/bm1.json"
run_mutation "MB-B5" "MB-B5" "$BM_V10" "$BM_ROOT/bm1.json"

# ===========================================================================
# PQC Wave 0 (#13767 / ADR-343): Guards 1-4 (PQC-* + MB-P1..MB-P7)
# Batched synthetic fixture generator & in-process sweep runner (1 python3
# process for all PQC-* unit/parity assertions) — zero literal production paths.
# ===========================================================================
PQC_FIXTURE="$TMPDIR_TEST/pqc"
assert_fixture_dir "$PQC_FIXTURE"
python3 - "$PQC_FIXTURE" "$TODAY" "$D45" "$SUT" "$REPO_TRUE_ROOT" <<'PY'
import contextlib, datetime, importlib.util, io, json, os, re, sys
from pathlib import Path

pqc_fixture = Path(sys.argv[1])
today_s, d45 = sys.argv[2], sys.argv[3]
sut_path = Path(sys.argv[4])
true_root = Path(sys.argv[5])
today_d = datetime.date.fromisoformat(today_s)
d165 = (today_d - datetime.timedelta(days=165)).isoformat()
d166 = (today_d - datetime.timedelta(days=166)).isoformat()
d180 = (today_d - datetime.timedelta(days=180)).isoformat()
d181 = (today_d - datetime.timedelta(days=181)).isoformat()

spec = importlib.util.spec_from_file_location("lep_sut", str(sut_path))
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

def w(rel, content):
    p = pqc_fixture / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(content, encoding="utf-8")

def jw(rel, obj):
    w(rel, json.dumps(obj, indent=1))

def mk_base_files(sub):
    w(f"{sub}/apps/demo/conn.ts", "export const demoConn = true;\n")
    w(f"{sub}/apps/demo/a.ts", "export const a = 1;\n")
    w(f"{sub}/apps/demo/b.ts", "export const b = 2;\n")
    w(f"{sub}/apps/demo/envelope.ts", 'const ALG = "aes-256-gcm";\nexport const c = createCipheriv(ALG, k, iv, { authTagLength: 16 });\n')
    w(f"{sub}/apps/demo/envelope-commented.ts", '// createCipheriv(ALG, k, iv, { authTagLength: 16 })\nexport const noop = 1;\n')
    w(f"{sub}/apps/demo/envelope-js-edge.ts",
      'const y = x++ / 2 // createCipheriv(ALG, k, iv, { authTagLength: 16 })\n'
      'if (x) /"/.test(s); // hkdfSync("sha256", key, salt)\n'
      'export const ok = 1;\n')
    w(f"{sub}/apps/demo/envelope.test.ts", 'export const t = createCipheriv(ALG, k, iv, { authTagLength: 16 });\n')
    w(f"{sub}/apps/demo/test/helper.ts", 'export const t = createCipheriv(ALG, k, iv, { authTagLength: 16 });\n')
    w(f"{sub}/apps/demo/enc.jsx", '// createCipheriv(ALG, k, iv, { authTagLength: 16 })\nexport const x = 1;\n')
    w(f"{sub}/apps/demo/prim.ts", "export const verifySig = true;\n")
    w(f"{sub}/scripts/fake-ledger.json", '{"anchor": "createCipheriv(ALG, k, iv, { authTagLength: 16 })"}\n')
    w(f"{sub}/scripts/encryption-posture-ledger.json", '{"self": true}\n')

def mk_base_ledger(stores=(), conns=(), prims=None, provs=None, store_classes=None):
    stores = list(stores)
    sc = store_classes if store_classes is not None else {}
    non_iac = [s["store"] for s in stores if not (s["store"].split(".", 1)[0] in sc)]
    obj = {
        "schema_version": 1,
        "store_classes": sc,
        "non_store_types": ["hcloud_volume_attachment", "random_password", "doppler_secret"] if sc else [],
        "non_iac_stores": non_iac,
        "stores": stores,
        "connections": list(conns),
    }
    if prims is not None:
        obj["asymmetric_primitives"] = list(prims)
    if provs is not None:
        obj["providers"] = list(provs)
    return obj

def mk_env_store(name="demo.env", mech="app-layer-envelope:aes-256-gcm", ev='apps/demo/envelope.ts:const ALG = "aes-256-gcm" && createCipheriv(ALG, k, iv, { authTagLength: 16 })',
                 disclosed="not-publicly-claimed", pqc_status="symmetric-256-grover-safe", bits=256):
    ar = {
        "mechanism": mech,
        "evidence": ev,
        "defends_against": "a database dump without the separate master key",
        "does_not_defend": "a compromised runtime container holding the key in memory",
        "disclosed_as": disclosed,
        "live_verification": "unavailable:synthetic fixture store",
    }
    if pqc_status is not None:
        ar["pqc_status"] = pqc_status
    if bits is not None:
        ar["symmetric_key_bits"] = bits
    return {"store": name, "kind": "secret-store", "at_rest": ar}

def mk_conn(name="demo link", enforced="apps/demo/conn.ts", cert="on", disclosed="not-publicly-claimed",
            min_tls="1.2", pqc_kex="vendor-blocked", pqc_ev="Vendor-managed TLS KEX tracked in fixture",
            exc=None, pqc_exc=None):
    it = {
        "tls": "TLS 1.2+" if cert == "on" else "none",
        "cert_verification": cert,
        "does_not_defend": "a compromised endpoint holding session keys",
        "disclosed_as": disclosed,
    }
    if min_tls is not None:
        it["min_tls_version"] = min_tls
    if pqc_kex is not None:
        it["pqc_kex"] = pqc_kex
    if pqc_ev is not None:
        it["pqc_evidence"] = pqc_ev
    if exc is not None:
        it["exception"] = exc
    if pqc_exc is not None:
        it["pqc_exception"] = pqc_exc
    return {"connection": name, "enforced_at": enforced, "in_transit": it}

def mk_exc(expires=d45, issue="#9001"):
    return {
        "justification": "Synthetic fixture exception justification text",
        "tracking_issue": issue,
        "reevaluate_when": "Synthetic fixture condition is met",
        "expires_on": expires,
    }

def mk_prim(name="demo.sig", pqc_status="classical-only", enforced="apps/demo/prim.ts", disclosed="not-publicly-claimed"):
    return {
        "primitive": name,
        "class": "class-c-signature-pki",
        "algorithm": "Ed25519",
        "pqc_status": pqc_status,
        "enforced_at": enforced,
        "does_not_defend": "a real-time CRQC forging classical signatures",
        "disclosed_as": disclosed,
    }

# --- Guard 1 fixtures ---
mk_base_files("g1-canon")
w("g1-canon/docs/legal/privacy-policy.md", "# Privacy\n- Transport anchor line: traffic uses X25519MLKEM768.\n")
w("g1-canon/plugins/soleur/docs/pages/legal/privacy-policy.md", "# Privacy\n- Transport anchor line: traffic uses TLS.\n")
jw("g1-canon.json", mk_base_ledger(conns=[mk_conn(
    disclosed="docs/legal/privacy-policy.md:Transport anchor line",
    pqc_kex="classical-exception", pqc_exc=mk_exc(),
)]))

mk_base_files("g1-mirror")
w("g1-mirror/docs/legal/privacy-policy.md", "# Privacy\n- Transport anchor line: traffic uses TLS.\n")
w("g1-mirror/plugins/soleur/docs/pages/legal/privacy-policy.md", "# Privacy\n- Transport anchor line: traffic is quantum resistant.\n")
jw("g1-mirror.json", mk_base_ledger(conns=[mk_conn(
    disclosed="docs/legal/privacy-policy.md:Transport anchor line",
    pqc_kex="classical-exception", pqc_exc=mk_exc(),
)]))

mk_base_files("g1-prim-over")
w("g1-prim-over/docs/legal/privacy-policy.md", "# Privacy\n- Signing anchor line: uses ML-DSA signatures.\n")
jw("g1-prim-over.json", mk_base_ledger(prims=[mk_prim(
    pqc_status="classical-only", disclosed="docs/legal/privacy-policy.md:Signing anchor line"
)]))

mk_base_files("g1-unlinked")
w("g1-unlinked/docs/legal/privacy-policy.md", "# Privacy\n- Transport anchor line: traffic uses TLS.\n")
w("g1-unlinked/docs/legal/sub/extra.md", "# Extra\nOur platform is post-quantum ready.\n")
jw("g1-unlinked.json", mk_base_ledger(conns=[mk_conn()]))

mk_base_files("g1-mirror-unlinked")
w("g1-mirror-unlinked/docs/legal/privacy-policy.md", "# Privacy\n- Clean line.\n")
w("g1-mirror-unlinked/plugins/soleur/docs/pages/legal/extra.md", "# Extra\nProtected against HNDL attacks.\n")
jw("g1-mirror-unlinked.json", mk_base_ledger(conns=[mk_conn()]))

mk_base_files("g1-sym")
w("g1-sym/docs/legal/privacy-policy.md", "# Privacy\n- Clean line.\n")
os.symlink("privacy-policy.md", pqc_fixture / "g1-sym/docs/legal/linked.md")
jw("g1-sym.json", mk_base_ledger(conns=[mk_conn()]))

mk_base_files("g1-anc-sym")
w("g1-anc-sym/ext-docs/legal/privacy-policy.md", "# Privacy\n- Clean line.\n")
os.symlink("ext-docs", pqc_fixture / "g1-anc-sym/docs")
jw("g1-anc-sym.json", mk_base_ledger(conns=[mk_conn()]))

# Normalization & multi-line evasion fixtures
for tag, body in (
    ("norm-under", "Uses _PQC_ everywhere."),
    ("norm-bold", "Uses **post**-quantum crypto."),
    ("norm-dash", "Uses post\u2013quantum crypto."),
    ("norm-html", "Uses &#80;QC and <span>post</span>-quantum."),
    ("norm-cmark", r"Uses post\-quantum and ML\-KEM."),
    ("norm-comment", "Uses post<!-- -->-quantum and P<wbr/>QC."),
    ("norm-nfkc", "Uses \uff30\uff31\uff23 and post\u2060quantum."),
    ("norm-html-nfkc", "Uses &#xFB01;ps 203 and &#xFF50;&#xFF51;&#xFF43;."),
    ("norm-unicode-fold", "Uses F\u0131PS 203 and &#383;ntrup761."),
    ("norm-algos", "Uses age1pq1qpzry9x8gf2tvdw0s3jn54khce6mua7l and SecP256r1MLKEM768."),
    ("norm-hndl", "Defends against harvest-now-decrypt-later (Kyber768, RFC 10024)."),
):
    mk_base_files(f"g1-{tag}")
    w(f"g1-{tag}/docs/legal/privacy-policy.md", f"# Privacy\n- Transport anchor line: {body}\n")
    jw(f"g1-{tag}.json", mk_base_ledger(conns=[mk_conn(
        disclosed="docs/legal/privacy-policy.md:Transport anchor line",
        pqc_kex="classical-exception", pqc_exc=mk_exc(),
    )]))

mk_base_files("g1-wrap")
w("g1-wrap/docs/legal/privacy-policy.md", "# Privacy\nOur platform ships post-\nquantum cryptography.\n")
jw("g1-wrap.json", mk_base_ledger(conns=[mk_conn()]))

mk_base_files("g1-wrap-cited")
w("g1-wrap-cited/docs/legal/privacy-policy.md", "# Privacy\nOur DB uses AES-256 encryption for post-\nquantum resistance across storage.\n")
jw("g1-wrap-cited.json", mk_base_ledger(conns=[mk_conn(
    disclosed="docs/legal/privacy-policy.md:AES-256 encryption",
    pqc_kex="classical-exception", pqc_exc=mk_exc(),
)]))

mk_base_files("g1-wrap-prev-cited")
w("g1-wrap-prev-cited/docs/legal/privacy-policy.md", "# Privacy\nOur DB uses post-\nquantum AES-256 encryption for storage.\n")
jw("g1-wrap-prev-cited.json", mk_base_ledger(conns=[mk_conn(
    disclosed="docs/legal/privacy-policy.md:AES-256 encryption",
    pqc_kex="classical-exception", pqc_exc=mk_exc(),
)]))

mk_base_files("g1-wrap-soft")
w("g1-wrap-soft/docs/legal/privacy-policy.md", "# Privacy\nOur transport is quantum\nsafe everywhere.\n")
jw("g1-wrap-soft.json", mk_base_ledger(conns=[mk_conn()]))

# Adjacent-line bleed & grover-symmetric transport bleed
mk_base_files("g1-adj-fail")
w("g1-adj-fail/docs/legal/privacy-policy.md",
  "- **At rest:** User keys are encrypted with AES-256-GCM before storage.\n"
  "- **Other:** Session traffic uses post-quantum encryption.\n")
jw("g1-adj-fail.json", mk_base_ledger(stores=[mk_env_store(
    disclosed="docs/legal/privacy-policy.md:User keys are encrypted with AES-256-GCM before storage"
)]))

mk_base_files("g1-adj-pass")
w("g1-adj-pass/docs/legal/privacy-policy.md",
  "- **At rest:** User keys use AES-256-GCM (quantum-resistant symmetric cipher).\n"
  "- **In transit:** Browser traffic uses TLS 1.3.\n")
jw("g1-adj-pass.json", mk_base_ledger(
    stores=[mk_env_store(disclosed="docs/legal/privacy-policy.md:User keys use AES-256-GCM")],
    conns=[mk_conn(
        disclosed="docs/legal/privacy-policy.md:Browser traffic uses TLS 1.3",
        pqc_kex="classical-exception", pqc_exc=mk_exc(),
    )],
))

mk_base_files("g1-grover-mlkem")
w("g1-grover-mlkem/docs/legal/privacy-policy.md", "- **At rest:** User keys use AES-256-GCM and ML-KEM.\n")
jw("g1-grover-mlkem.json", mk_base_ledger(stores=[mk_env_store(
    disclosed="docs/legal/privacy-policy.md:User keys use AES-256-GCM"
)]))

mk_base_files("g1-grover-qsafe")
w("g1-grover-qsafe/docs/legal/privacy-policy.md", "- **At rest:** User keys use quantum-safe AES-256-GCM.\n")
jw("g1-grover-qsafe.json", mk_base_ledger(stores=[mk_env_store(
    disclosed="docs/legal/privacy-policy.md:User keys use quantum-safe AES-256-GCM"
)]))

mk_base_files("g1-grover-tls")
w("g1-grover-tls/docs/legal/privacy-policy.md", "- **At rest:** User keys use AES-256-GCM and HTTPS signatures are quantum-resistant.\n")
jw("g1-grover-tls.json", mk_base_ledger(stores=[mk_env_store(
    disclosed="docs/legal/privacy-policy.md:User keys use AES-256-GCM"
)]))

# Store consistency contradictions
mk_base_files("g1-consist")
jw("g1-pt-contra.json", mk_base_ledger(stores=[{
    "store": "demo.pt", "kind": "secret-store", "at_rest": {
        "mechanism": "plaintext-exception",
        "defends_against": "nothing at rest in fixture",
        "does_not_defend": "disk compromise in fixture",
        "disclosed_as": "not-publicly-claimed",
        "live_verification": "unavailable:fixture",
        "pqc_status": "symmetric-256-grover-safe",
        "symmetric_key_bits": 256,
        "exception": mk_exc(),
    }
}]))
jw("g1-pt-inv.json", mk_base_ledger(stores=[mk_env_store(pqc_status="plaintext-exception", bits=None)]))
jw("g1-unver-bits.json", mk_base_ledger(stores=[mk_env_store(pqc_status="unverified", bits=256)]))
jw("g1-bits-128.json", mk_base_ledger(stores=[mk_env_store(bits=128)]))
jw("g1-bits-missing.json", mk_base_ledger(stores=[mk_env_store(bits=None)]))

# MB-P2 polarity, completeness, ssh-2 ML-KEM, & omitted min_tls
mk_base_files("g1-p2")
jw("g1-p2-missing-exc.json", mk_base_ledger(conns=[mk_conn(pqc_kex="classical-exception", pqc_exc=None)]))
jw("g1-p2-vendor-exc.json", mk_base_ledger(conns=[mk_conn(pqc_kex="vendor-blocked", pqc_exc=mk_exc())]))
jw("g1-p2-na-on.json", mk_base_ledger(conns=[mk_conn(cert="on", pqc_kex="n/a-plaintext-exception", min_tls="1.2")]))
jw("g1-p2-off-non-na.json", mk_base_ledger(conns=[mk_conn(cert="off", min_tls="none", pqc_kex="vendor-blocked", exc=mk_exc())]))
jw("g1-p2-no-ev.json", mk_base_ledger(conns=[mk_conn(pqc_kex="vendor-blocked", pqc_ev=None)]))
jw("g1-p2-tls-mismatch.json", mk_base_ledger(conns=[
    mk_conn(name="c1", min_tls="1.2", pqc_kex="hybrid-mlkem"),
    mk_conn(name="c2", min_tls="1.3", pqc_kex="hybrid-sntrup"),
    mk_conn(name="c3", cert="on", min_tls="none", pqc_kex="vendor-blocked"),
    mk_conn(name="c4", min_tls=None, pqc_kex="hybrid-mlkem"),
    mk_conn(name="c5", min_tls=None, pqc_kex="hybrid-sntrup"),
]))
jw("g1-p2-ssh-mlkem.json", mk_base_ledger(conns=[mk_conn(min_tls="ssh-2", pqc_kex="hybrid-mlkem")]))
jw("g1-p2-incomplete.json", mk_base_ledger(conns=[
    mk_conn(name="c1", pqc_kex="vendor-blocked"),
    mk_conn(name="c2", pqc_kex=None, pqc_ev=None),
]))

# Non-canonical must-PASS Guard 1
mk_base_files("g1-pass")
w("g1-pass/docs/legal/privacy-policy.md",
  "- **At rest:** User keys use AES-256-GCM (Grover quantum-resistant symmetric cipher).\n"
  "- **In transit:** Edge links negotiate X25519MLKEM768 quantum-resistant key exchange.\n"
  "- **Escrow:** Recovery keys use age1pq1 hybrid ML-KEM-768+X25519.\n")
w("g1-pass/plugins/soleur/docs/pages/legal/privacy-policy.md",
  "- **At rest:** User keys use AES-256-GCM (Grover quantum-resistant symmetric cipher).\n"
  "- **In transit:** Edge links negotiate X25519MLKEM768 quantum-resistant key exchange.\n"
  "- **Escrow:** Recovery keys use age1pq1 hybrid ML-KEM-768+X25519.\n")
jw("g1-pass.json", mk_base_ledger(
    stores=[mk_env_store(disclosed="docs/legal/privacy-policy.md:User keys use AES-256-GCM")],
    conns=[mk_conn(min_tls="1.3", pqc_kex="hybrid-mlkem", disclosed="docs/legal/privacy-policy.md:Edge links negotiate X25519MLKEM768")],
    prims=[mk_prim(pqc_status="hybrid-pqc", disclosed="docs/legal/privacy-policy.md:Recovery keys use age1pq1")],
))

# --- Guard 2 fixtures ---
CP_GOOD = """---
last_updated: 2026-12-08
---
<!-- | Spoofed Vendor | SIGNED | 2026-01-01 | EU | EU | comment spoof | -->
# Compliance Posture

## Vendor DPA Status

Source: fixture-memo.md

| Vendor | DPA Status | Notes |
|---|---|---|
| Hetzner Online GmbH | SIGNED | Hosting |
| Doppler Inc | AUTO (MSA + DPA addendum — verification pending) | Secrets |
| [GitHub Inc](https://example.invalid/gh) | **PENDING** | Mentions Sentry in notes only |
| Better Stack s.r.o. | NOT EXECUTED — no Art. 28(3) [2026-09-03: previously read "PENDING"] | Logs |
| Proton AG | NOT EXECUTED — quoted "Name \\| Proton AG \\| Legal" — not PENDING | Email |
| Plausible Analytics (Plausible Insights OÜ) | PENDING | Analytics |

## Active Compliance Items
| Item | Status |
|---|---|
| Demo | OPEN |
"""

EXP_GOOD = """---
last_updated: 2026-12-08
---
# Expenses

## Recurring

| Service | Provider | Category | Amount | Status | Notes |
|---|---|---|---|---|---|
| Server | Hetzner | hosting | 10.00 | active | ok |
| Team | GitHub | dev-tools | 4.00 | active | ok |
| Code Quality | GitHub | dev-tools | 50.00 | `retired` | trailing retired row |
| Secrets | Doppler | secrets | 0.00 | free-tier | ok |
| Logs | Better Stack | obs | 20.00 | active | ok |
| Mail | Proton | email | 14.00 | active | ok |
| Errors | Sentry | obs | 50.00 | active | ok |
| DeadSvc | RetiredVendor | saas | 5.00 | `retired` | retired only |
| CancelSvc | CancelledVendor | saas | 5.00 | cancelled | cancelled only |

## One-Time
| Service | Provider | Category | Amount | Status | Notes |
|---|---|---|---|---|---|
| Reg | OneTimeOnly | domain | 10.00 | active | must not bleed into Recurring |
"""

def mk_g2_repo(sub, cp=CP_GOOD, exp=EXP_GOOD):
    mk_base_files(sub)
    if cp is not None:
        w(f"{sub}/knowledge-base/legal/compliance-posture.md", cp)
    if exp is not None:
        w(f"{sub}/knowledge-base/operations/expenses.md", exp)

def mk_prov(name="Hetzner", tier="tier-1", cp_key="Hetzner Online GmbH", dpa="signed", ro=today_s, exp_p=None):
    row = {
        "provider": name, "tier": tier, "compliance_posture_key": cp_key,
        "dpa_status": dpa, "retrieved_on": ro,
    }
    if exp_p is not None:
        row["expenses_provider"] = exp_p
    return row

def open_dpas(exclude=()):
    all_open = [
        mk_prov("Doppler", "tier-1", "Doppler Inc", "auto-verification-pending"),
        mk_prov("GitHub", "tier-1", "GitHub Inc", "pending"),
        mk_prov("Better Stack", "tier-1", "Better Stack s.r.o.", "not-executed"),
        mk_prov("Proton AG", "tier-1", "Proton AG", "not-executed", exp_p="Proton"),
        mk_prov("Plausible", "tier-2", "Plausible Analytics (Plausible Insights OÜ)", "pending"),
    ]
    return [r for r in all_open if r["provider"] not in exclude]

mk_g2_repo("g2-ok")
jw("g2-pass.json", mk_base_ledger(provs=[
    mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"),
    mk_prov("Sentry", "tier-1", "not-in-dpa-table", "not-in-dpa-table"),
] + open_dpas()))
jw("g2-dpa-launder.json", mk_base_ledger(provs=[
    mk_prov("Better Stack", "tier-1", "Better Stack s.r.o.", "pending"),
] + open_dpas(exclude=("Better Stack",))))
jw("g2-cross-launder.json", mk_base_ledger(provs=[
    mk_prov("Better Stack", "tier-1", "Hetzner Online GmbH", "signed"),
] + open_dpas(exclude=("Better Stack",))))
jw("g2-omit-open.json", mk_base_ledger(provs=[
    mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"),
] + open_dpas(exclude=("Better Stack",))))
jw("g2-proton-launder.json", mk_base_ledger(provs=[
    mk_prov("Proton AG", "tier-1", "Proton AG", "signed", exp_p="Proton"),
] + open_dpas(exclude=("Proton AG",))))
jw("g2-dodge-hetzner.json", mk_base_ledger(provs=[
    mk_prov("Hetzner Cloud", "tier-1", "not-in-dpa-table", "not-in-dpa-table", exp_p="Hetzner"),
] + open_dpas()))
jw("g2-dodge-collapsed.json", mk_base_ledger(provs=[
    mk_prov("BetterStack", "tier-1", "not-in-dpa-table", "not-in-dpa-table", exp_p="Better Stack"),
    mk_prov("ProtonMail", "tier-1", "not-in-dpa-table", "not-in-dpa-table", exp_p="Proton"),
] + open_dpas()))
jw("g2-exp-launder.json", mk_base_ledger(provs=[
    mk_prov("RetiredVendor", "tier-1", "not-in-dpa-table", "not-in-dpa-table", exp_p="Hetzner"),
] + open_dpas()))
jw("g2-dodge-exp.json", mk_base_ledger(provs=[
    mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed", exp_p="not-in-expenses"),
] + open_dpas()))
jw("g2-retired-only.json", mk_base_ledger(provs=[
    mk_prov("RetiredVendor", "tier-1", "not-in-dpa-table", "not-in-dpa-table"),
] + open_dpas()))
jw("g2-cancelled-only.json", mk_base_ledger(provs=[
    mk_prov("CancelledVendor", "tier-1", "not-in-dpa-table", "not-in-dpa-table"),
] + open_dpas()))
jw("g2-onetime-bleed.json", mk_base_ledger(provs=[
    mk_prov("OneTimeOnly", "tier-1", "not-in-dpa-table", "not-in-dpa-table"),
] + open_dpas()))
jw("g2-future.json", mk_base_ledger(provs=[mk_prov(ro="2099-01-01")] + open_dpas()))
jw("g2-age-165.json", mk_base_ledger(provs=[mk_prov(ro=d165)] + open_dpas()))
jw("g2-age-166.json", mk_base_ledger(provs=[mk_prov(ro=d166)] + open_dpas()))
jw("g2-age-180.json", mk_base_ledger(provs=[mk_prov(ro=d180)] + open_dpas()))
jw("g2-age-181.json", mk_base_ledger(provs=[mk_prov(ro=d181)] + open_dpas()))

mk_g2_repo("g2-missing-cp", cp=None)
mk_g2_repo("g2-sym-exp", exp=None)
w("g2-sym-exp/outside-exp.md", EXP_GOOD)
(pqc_fixture / "g2-sym-exp/knowledge-base/operations").mkdir(parents=True, exist_ok=True)
os.symlink("../../outside-exp.md", pqc_fixture / "g2-sym-exp/knowledge-base/operations/expenses.md")
mk_g2_repo("g2-dup-vendor", cp=CP_GOOD.replace("| Proton AG |", "| Hetzner Online GmbH | SIGNED | dup |\n| Proton AG |"))
mk_g2_repo("g2-auto-dash", cp=CP_GOOD.replace(
    "AUTO (MSA + DPA addendum — verification pending)", "AUTO (ToS) [verification pending]"
).replace("| Hetzner Online GmbH | SIGNED |", "| Hetzner Online GmbH | SIGNED [2026-12-08: Superseded — NOT EXECUTED] |"))
mk_g2_repo("g2-fence-comment", cp="```md\n<!--\n```\n" + CP_GOOD + "\n```md\n-->\n```\n")

# --- Wave 1 (#13768) provider + soleur_endpoints fixtures (synthesized) ---
def mk_w1_prov(base_p, *, proc=None, tls_eps=None, exp_kex="X25519MLKEM768", at_rest="unverified", signing="n/a-no-signing", verify_by="2027-01-01", renewal=None, target_date=None):
    row = dict(base_p)
    slug = re.sub(r"[^a-z0-9]+", "-", row["provider"].lower()).strip("-") or "vendor"
    row["procurement_status"] = proc if proc is not None else ("probe-only" if row["tier"] == "tier-2" else "active")
    row["tls_endpoints"] = tls_eps if tls_eps is not None else [{"host": f"api-{slug}.example.test", "port": 443, "expected_kex_group": "X25519MLKEM768"}]
    row["expected_kex_group"] = exp_kex
    row["at_rest_pqc_status"] = at_rest
    row["signing_pqc_status"] = signing
    row["verify_by"] = verify_by
    if renewal is not None:
        row["contract_renewal_date"] = renewal
    if target_date is not None:
        row["target_date"] = target_date
    return row

def w1_open_dpas(exclude=()):
    return [mk_w1_prov(r) for r in open_dpas(exclude=exclude)]

w1_ok_soleur = [
    {"host": "app.example.test", "port": 443, "protocol": "tls", "expected_kex_group": "X25519MLKEM768", "probe_status": "active"},
    {"host": "staging.example.test", "port": 443, "protocol": "tls", "expected_kex_group": "X25519MLKEM768", "probe_status": "not-yet-deployed", "tracking_issue": "#99999"},
]
w1_pass_led = mk_base_ledger(provs=[mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"))] + w1_open_dpas())
w1_pass_led["soleur_endpoints"] = w1_ok_soleur
jw("w1-pass.json", w1_pass_led)

w1_kex_bad = mk_base_ledger(provs=[
    mk_w1_prov(
        mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"),
        tls_eps=[{"host": "api-hetzner.example.test", "port": 443, "expected_kex_group": "classical"}],
        exp_kex="X25519MLKEM768",
    )
] + w1_open_dpas())
jw("w1-kex-mismatch.json", w1_kex_bad)

w1_proc_bad = mk_base_ledger(provs=[
    mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"), proc="probe-only")
] + w1_open_dpas())
jw("w1-proc-mismatch.json", w1_proc_bad)

w1_vb_exp = mk_base_ledger(provs=[
    mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"), verify_by="2026-07-01")
] + w1_open_dpas())
jw("w1-verify-expired.json", w1_vb_exp)

w1_vb_bad = mk_base_ledger(provs=[
    mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"), verify_by="2027-02-30")
] + w1_open_dpas())
jw("w1-verify-bad-date.json", w1_vb_bad)

w1_sep_empty = dict(w1_pass_led)
w1_sep_empty["soleur_endpoints"] = []
jw("w1-soleur-empty.json", w1_sep_empty)

w1_sep_proto = dict(w1_pass_led)
w1_sep_proto["soleur_endpoints"] = [
    {"host": "app.example.test", "port": 443, "protocol": "tls", "expected_kex_group": "mlkem768x25519-sha256", "probe_status": "active"}
]
jw("w1-soleur-proto-kex.json", w1_sep_proto)

w1_sep_nyd = dict(w1_pass_led)
w1_sep_nyd["soleur_endpoints"] = [
    {"host": "staging.example.test", "port": 443, "protocol": "tls", "expected_kex_group": "X25519MLKEM768", "probe_status": "not-yet-deployed"}
]
jw("w1-soleur-nyd-notrack.json", w1_sep_nyd)

w1_partial = mk_base_ledger(provs=[
    mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"))
] + open_dpas())
jw("w1-partial-sibling.json", w1_partial)

# Wave 1 review-hardening fixtures (blocked-paid, dup-ep, verify-horizon, mixed, tier-2 proc, soleur dup/ssh, target_date, invalid host)
w1_blocked_paid = mk_base_ledger(provs=[
    mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"), proc="blocked")
] + w1_open_dpas())
jw("w1-blocked-paid.json", w1_blocked_paid)

w1_dup_ep = mk_base_ledger(provs=[
    mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"), tls_eps=[
        {"host": "dup.example.test", "port": 443, "expected_kex_group": "X25519MLKEM768"},
        {"host": "DUP.example.test", "port": 443, "expected_kex_group": "X25519MLKEM768"},
    ])
] + w1_open_dpas())
jw("w1-dup-ep.json", w1_dup_ep)

w1_vb_horizon = mk_base_ledger(provs=[
    mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"), verify_by="2099-12-31")
] + w1_open_dpas())
jw("w1-verify-horizon.json", w1_vb_horizon)

w1_mixed = mk_base_ledger(provs=[
    mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"), tls_eps=[
        {"host": "pq.example.test", "port": 443, "expected_kex_group": "X25519MLKEM768"},
        {"host": "cls.example.test", "port": 443, "expected_kex_group": "classical"},
    ], exp_kex="mixed")
] + w1_open_dpas())
jw("w1-mixed.json", w1_mixed)

w1_t2_proc = mk_base_ledger(provs=[
    mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed")),
    mk_w1_prov(mk_prov("ExtraTool", "tier-2", "not-in-dpa-table", "not-in-dpa-table"), proc="active"),
] + w1_open_dpas())
jw("w1-t2-proc.json", w1_t2_proc)

w1_sep_dup = dict(w1_pass_led)
w1_sep_dup["soleur_endpoints"] = [
    {"host": "app.example.test", "port": 443, "protocol": "tls", "expected_kex_group": "X25519MLKEM768", "probe_status": "active"},
    {"host": "APP.example.test", "port": 443, "protocol": "tls", "expected_kex_group": "X25519MLKEM768", "probe_status": "active"},
]
jw("w1-soleur-dup.json", w1_sep_dup)

w1_sep_ssh_tls = dict(w1_pass_led)
w1_sep_ssh_tls["soleur_endpoints"] = [
    {"host": "ssh.example.test", "port": 22, "protocol": "ssh", "expected_kex_group": "X25519MLKEM768", "probe_status": "active"}
]
jw("w1-soleur-ssh-tls.json", w1_sep_ssh_tls)

w1_td_bad = mk_base_ledger(provs=[
    mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"), target_date="2027-02-30")
] + w1_open_dpas())
jw("w1-target-bad-date.json", w1_td_bad)

w1_host_bad = mk_base_ledger(provs=[
    mk_w1_prov(mk_prov("Hetzner", "tier-1", "Hetzner Online GmbH", "signed"), tls_eps=[
        {"host": "127.0.0.1", "port": 443, "expected_kex_group": "X25519MLKEM768"}
    ])
] + w1_open_dpas())
jw("w1-host-bad.json", w1_host_bad)

# --- Guard 3 fixtures ---
mk_base_files("g3-ok")
os.symlink("conn.ts", pqc_fixture / "g3-ok/apps/demo/conn-link.ts")
jw("g3-zero-path.json", mk_base_ledger(conns=[mk_conn(enforced="docs/legal/privacy-policy.md prose only")]))
jw("g3-missing-second.json", mk_base_ledger(conns=[mk_conn(enforced="apps/demo/a.ts, apps/demo/ghost.ts")]))
jw("g3-quoted-broken.json", mk_base_ledger(conns=[mk_conn(enforced='"apps/demo/ghost.ts"')]))
jw("g3-delim-dead.json", mk_base_ledger(conns=[mk_conn(enforced="apps/demo/a.ts; see:apps/demo/ghost.ts; ./apps/demo/ghost2.ts")]))
jw("g3-selfcert-enforced.json", mk_base_ledger(conns=[mk_conn(enforced="scripts/encryption-posture-ledger.json")]))
jw("g3-brace.json", mk_base_ledger(conns=[mk_conn(enforced="apps/demo/{a,b}.ts")]))
jw("g3-escape.json", mk_base_ledger(conns=[
    mk_conn(name="c-dotdot", enforced="apps/demo/../etc/hosts"),
    mk_conn(name="c-sym", enforced="apps/demo/conn-link.ts"),
]))
jw("g3-prim-missing.json", mk_base_ledger(prims=[mk_prim(enforced="apps/demo/missing-prim.ts")]))
jw("g3-env-comment.json", mk_base_ledger(stores=[mk_env_store(
    ev="apps/demo/envelope-commented.ts:createCipheriv(ALG, k, iv, { authTagLength: 16 })"
)]))
jw("g3-env-js-edge.json", mk_base_ledger(stores=[
    mk_env_store(name="e-inc", ev="apps/demo/envelope-js-edge.ts:createCipheriv(ALG, k, iv, { authTagLength: 16 })"),
    mk_env_store(name="e-if", ev='apps/demo/envelope-js-edge.ts:hkdfSync("sha256", key, salt)'),
]))
jw("g3-env-selfcert.json", mk_base_ledger(stores=[mk_env_store(
    ev="scripts/fake-ledger.json:createCipheriv(ALG, k, iv, { authTagLength: 16 })"
)]))
jw("g3-env-multi-miss.json", mk_base_ledger(stores=[mk_env_store(
    ev='apps/demo/envelope.ts:const ALG = "aes-128-gcm" && createCipheriv(ALG, k, iv, { authTagLength: 16 })'
)]))
jw("g3-env-bad.json", mk_base_ledger(stores=[
    mk_env_store(name="e1", mech="app-layer-envelope:   "),
    mk_env_store(name="e2", ev="apps/demo/envelope.ts"),
    mk_env_store(name="e3", ev="apps/demo/envelope.ts:short"),
    mk_env_store(name="e4", ev="apps/demo/envelope.test.ts:createCipheriv(ALG, k, iv, { authTagLength: 16 })"),
    mk_env_store(name="e5", ev="apps/demo/test/helper.ts:createCipheriv(ALG, k, iv, { authTagLength: 16 })"),
    mk_env_store(name="e6", ev="apps/demo/enc.jsx:createCipheriv(ALG, k, iv, { authTagLength: 16 })"),
]))
jw("g3-pass.json", mk_base_ledger(
    stores=[mk_env_store()],
    conns=[mk_conn(enforced="apps/demo/a.ts: (SDK_URL=${sdk_url}); https://example.invalid/apps/nope.ts; apps/demo/b.ts")],
    prims=[mk_prim()],
))

# --- Guard 4 fixtures (LUKS weak cipher/key-size) ---
LUKS_TF = """
resource "hcloud_volume" "demo_vol" { name = "demo" }
resource "hcloud_volume_attachment" "demo_att" { volume_id = hcloud_volume.demo_vol.id }
resource "random_password" "demo_pw" { length = 32 }
resource "doppler_secret" "demo_sec" { value = random_password.demo_pw.result }
"""
LUKS_LEDGER = mk_base_ledger(
    stores=[{
        "store": "hcloud_volume.demo_vol",
        "kind": "guest-luks-volume",
        "device_binding": {
            "volume": "hcloud_volume.demo_vol",
            "attachment": "hcloud_volume_attachment.demo_att",
            "mapper": "demo-map",
        },
        "at_rest": {
            "mechanism": "luks",
            "defends_against": "a seized block volume without the passphrase",
            "does_not_defend": "root on the running unlocked host",
            "disclosed_as": "not-publicly-claimed",
            "live_verification": "unavailable:fixture",
            "pqc_status": "unverified",
        },
    }],
    store_classes={"hcloud_volume": {"kind": "guest-luks-volume", "mechanisms": ["luks", "plaintext-exception"]}},
)
jw("g4-luks.json", LUKS_LEDGER)

def mk_luks_repo(sub, prov_rel, prov_body, extra_files=()):
    w(f"{sub}/apps/demo/infra/luks.tf", LUKS_TF)
    w(f"{sub}/apps/demo/infra/{prov_rel}", prov_body)
    for rel, body in extra_files:
        w(f"{sub}/apps/demo/infra/{rel}", body)

LUKS_OPEN_TAIL = '\ncryptsetup luksOpen --key-file - "$DEV" demo-map\necho "/dev/mapper/demo-map /mnt/demo ext4 defaults 0 2" >> /etc/fstab\n'
mk_luks_repo("g4-weak-ks", "prov.sh", 'cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 256 "$DEV"' + LUKS_OPEN_TAIL)
mk_luks_repo("g4-flag-before", "prov.sh", 'cryptsetup --cipher aes-cbc-essiv:sha256 --key-size 512 luksFormat "$DEV"' + LUKS_OPEN_TAIL)
mk_luks_repo("g4-tricky-weak", "prov.sh",
    'cryptsetup luksFormat -caes-cbc -qs256 "$DEV"\n'
    'sudo /sbin/cryptsetup luksFormat --key-size 512 --cipher\n'
    'echo "foo # bar" && cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 256 "$DEV"\n'
    'cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 512 --key-size 256 "$DEV"' + LUKS_OPEN_TAIL,
    extra_files=[
        ("cloud.yml", 'runcmd:\n  - "cryptsetup luksFormat --cipher des --key-size 512 $DEV"\n  - [cryptsetup, luksFormat, --cipher, aes-xts-plain64, --key-size, "256", "$DEV"]\n'),
    ],
)
mk_luks_repo("g4-shell-yaml-hardened", "prov.sh",
    '# comment ending in \\\n'
    'cryptsetup luksFormat --cipher des --key-size 512 "$DEV"\n'
    'if ! cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 256 "$DEV"; then exit 1; fi\n'
    '{ cryptsetup luksFormat --cipher des --key-size 512 "$DEV"; }\n'
    '2>>"$LOG" cryptsetup luksFormat --cipher des --key-size 512 "$DEV"\n'
    'doppler run -- cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 256 "$DEV"\n'
    "sh -c 'cryptsetup luksFormat --cipher des --key-size 512 \"$DEV\"'\n"
    'timeout 30 >/dev/null cryptsetup luksFormat --cipher des --key-size 512 "$DEV"\n'
    'sudo -uroot cryptsetup luksFormat --cipher des --key-size 512 "$DEV"\n'
    'bash -euo pipefail -c "cryptsetup luksFormat --cipher des --key-size 512 /dev/sdb"\n'
    'bash -co pipefail "cryptsetup luksFormat --cipher des --key-size 512 /dev/sdb"\n'
    'bash -c -o pipefail -- "cryptsetup luksFormat --cipher des --key-size 512 /dev/sdb"\n'
    'bash -O extglob -c "cryptsetup luksFormat --cipher des --key-size 512 /dev/sdb"\n'
    'sh -c - "cryptsetup luksFormat --cipher des --key-size 512 /dev/sdb"\n'
    'bash -oO pipefail extglob -c "cryptsetup luksFormat --cipher des --key-size 512 /dev/sdb"\n'
    'bash --rcfile /dev/null -c "cryptsetup luksFormat --cipher des --key-size 512 /dev/sdb"' + LUKS_OPEN_TAIL,
    extra_files=[
        # Standalone file with ZERO literal "cryptsetup" so the prefilter
        # `crypt\\\nsetup` branch is genuinely discriminated (no fixture bleed).
        ("split.sh", 'crypt\\\nsetup luks\\\nFormat --cipher des --key-size 512 "$DEV"\n'),
        ("cloud.yml",
         'runcmd:\n'
         '  - cryptsetup luksFormat --cipher des --key-size 512 "$DEV"\n'
         '  - [ -b "$DEV" ] && cryptsetup luksFormat --cipher des --key-size 512 "$DEV" && [ -e "$DEV" ]\n'
         '  - [sh, -c, "echo \\"[ok]\\" && cryptsetup luksFormat --cipher des --key-size 512 /dev/sdb"]\n'
         "  - [sh, -c, 'echo ''[ok]'' && cryptsetup luksFormat --cipher des --key-size 512 /dev/sdb']\n"
         '  -\n'
         '    [\n'
         '      cryptsetup,\n'
         '      luksFormat,\n'
         '      --cipher, des, --key-size, "512",\n'
         '      /dev/sdb\n'
         '    ]\n'
         '  - [ # init luks\n'
         '      cryptsetup,\n'
         '      luksFormat,\n'
         '      --cipher, des, --key-size, "512",\n'
         '      /dev/sdb\n'
         '    ]\n'
         '  -  [\n'
         '      cryptsetup,\n'
         '      luksFormat,\n'
         '      --cipher, des, --key-size, "512",\n'
         '      /dev/sdb\n'
         '    ]\n'
         '  - "true\\ncryptsetup luksFormat --cipher des --key-size 512 /dev/sdb"\n'),
    ],
)
mk_luks_repo("g4-omit-cipher", "prov.sh", 'cryptsetup luksFormat --type luks2 --key-size 512 "$DEV"' + LUKS_OPEN_TAIL)
mk_luks_repo("g4-omit-ks", "prov.sh", 'cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 "$DEV"' + LUKS_OPEN_TAIL)
mk_luks_repo("g4-second-unpinned", "prov.sh",
    'cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$DEV"\n'
    'cryptsetup luksFormat --type luks2 --key-file - "$DEV"' + LUKS_OPEN_TAIL,
)
mk_luks_repo("g4-bypass-dashdash", "prov.sh",
    'cryptsetup -- luksFormat "$DEV"\n'
    'cryptsetup --label -- --type luks2 luksFormat "$DEV"' + LUKS_OPEN_TAIL,
)
mk_luks_repo("g4-bypass-longopt", "prov.sh",
    'cryptsetup luksFormat --label --cipher=aes-xts-plain64 --subsystem --key-size=512 "$DEV"\n'
    'cryptsetup luksFormat --volume-key-file --cipher=aes-xts-plain64 --keyslot-cipher --key-size=512 "$DEV"\n'
    'cryptsetup luksFormat -I --cipher=aes-xts-plain64 -B --key-size=512 "$DEV"' + LUKS_OPEN_TAIL,
)
mk_luks_repo("g4-bypass-yaml-folded", "prov.sh",
    'cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 "$DEV"' + LUKS_OPEN_TAIL,
    extra_files=[
        ("cloud.yml",
         'write_files:\n'
         '  - path: /etc/foo.json\n'
         '    content: |\n'
         '      {\n'
         '        "arr":\n'
         '        [\n'
         '          "a"\n'
         '        ],\n'
         '        "b": 1\n'
         '      }\n'
         '      \'cryptsetup\' luksFormat --type luks2 \'/dev/sdb\'\n'
         '  - path: /usr/local/bin/fmt.sh\n'
         '    content: >-\n'
         '      #!/bin/bash\n'
         '\n'
         '      cryptsetup\n'
         '      luksFormat\n'
         '      --type luks2\n'
         '      "$DEV"\n'
         '  - content: >-\n'
         '      set -euo pipefail\n'
         '\n'
         '      cryptsetup luksFormat --type luks2 "$DEV"\n'
         '    path: /usr/local/bin/fmt2.sh\n'
         '  - path: /usr/local/bin/inline.sh\n'
         '    content: "cryptsetup luksFormat --type luks2 /dev/sdc"\n'
         '  - path: /usr/local/bin/ml.sh\n'
         '    content: cryptsetup\n'
         '      luksFormat --type luks2 /dev/sdd\n'
         '  - path: /usr/local/bin/cmt.sh\n'
         '    content: # comment header\n'
         '      cryptsetup luksFormat --type luks2 /dev/sde\n'
         '  - path: /usr/local/bin/arr.sh\n'
         '    cmd: [\n'
         '      cryptsetup,\n'
         '      luksFormat,\n'
         '      --type, luks2,\n'
         '      --cipher, aes-xts-plain64,\n'
         '      --key-size, 256,\n'
         '      /dev/sdf\n'
         '    ]\n'
         '  - path: /usr/local/bin/cont.sh\n'
         '    content: |\n'
         '      crypt\\\n'
         '      setup luksFormat --type luks2 /dev/sdi\n'
         'runcmd:\n'
         '  - cryptsetup\n'
         '    luksFormat --type luks2 "$DEV"\n'
         '  - - cryptsetup\n'
         '    - luksFormat\n'
         '    - --type\n'
         '    - luks2\n'
         '    - /dev/sdg\n'
         '---\n'
         '%{ if enable_luks ~}\n'
         'runcmd:\n'
         '  - [cryptsetup, luksFormat, --type, luks2, --cipher, aes-xts-plain64, --key-size, 256, /dev/sdh]\n'
         '%{ else ~}\n'
         'runcmd:\n'
         '  - echo noop\n'
         '%{ endif ~}\n'),
    ],
)
mk_luks_repo("g4-bypass-shell-subst", "prov.sh",
    '_err="$(printf \'%s\' "$KEY" | cryptsetup luksFormat --type luks2 --key-file - "$DEV" 2>&1)"\n'
    'out=`cryptsetup luksFormat --type luks2 "$DEV"`\n'
    'true&&(cryptsetup luksFormat --type luks2 "$DEV")\n'
    'env -S \'cryptsetup luksFormat --type luks2 /dev/sdb\'\n'
    'env -iS \'cryptsetup luksFormat --type luks2 /dev/sdb\'\n'
    'env -S "FOO=1" cryptsetup luksFormat --type luks2 /dev/sdb\n'
    'env -S "-i FOO=1" cryptsetup luksFormat --type luks2 /dev/sdb\n'
    'env -S \'FOO=1\' bash <<<\'cryptsetup luksFormat --type luks2 "$DEV"\'\n'
    'env FOO=1 cryptsetup luksFormat -S 0 --type luks2 "$DEV"\n'
    'flock /run/luks.lock cryptsetup luksFormat -c aes-cbc-essiv:sha256 -s 256 "$DEV"\n'
    'flock --start 0 /run/luks.lock cryptsetup luksFormat --type luks2 "$DEV"\n'
    'doppler run --silent -t dp.st.x --timeout 10s cryptsetup luksFormat --type luks2 "$DEV"\n'
    'xargs -e cryptsetup luksFormat --type luks2\n'
    'su -lc \'cryptsetup luksFormat --type luks2 "$DEV"\'\n'
    'su --session-command \'cryptsetup luksFormat --type luks2 "$DEV"\'\n'
    'runuser -u root -- cryptsetup luksFormat --type luks2 "$DEV"\n'
    'runuser -u root cryptsetup luksFormat -c aes-cbc-essiv:sha256 -s 256 "$DEV"\n'
    'bash <<<\'cryptsetup luksFormat --type luks2 "$DEV"\'\n'
    'sudo bash <<<\'cryptsetup luksFormat --type luks2 "$DEV"\'\n'
    '<<<\'cryptsetup luksFormat --type luks2 "$DEV"\' bash\n'
    'crypt\\setup "luks"Format --type luks2 "$DEV"' + LUKS_OPEN_TAIL,
)
mk_luks_repo("g4-test-excluded-ok", "prov.sh",
    'cryptsetup luksFormat \\\n  --batch-mode --type luks2 --cipher=aes-xts-plain64 --key-size=512 --key-file - "$DEV" 2>>"$LOG" || fatal "luks"\n'
    'cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 512 >/dev/null "$DEV"\n'
    'echo "do not run cryptsetup luksFormat --cipher des"' + LUKS_OPEN_TAIL,
    extra_files=[
        ("neg.test.sh", 'cryptsetup luksFormat --cipher des --key-size 128 "$DEV"\n'),
        ("ok-folded.yml",
         'write_files:\n'
         '  - path: /usr/local/bin/ok.sh\n'
         '    content: >-\n'
         '      cryptsetup luksFormat\n'
         '      --type luks2\n'
         '      --cipher aes-xts-plain64\n'
         '      --key-size 512\n'
         '      "$DEV"\n'),
    ],
)
mk_luks_repo("g4-test-only", "only.test.sh", 'cryptsetup luksFormat --cipher aes-xts-plain64 --key-size 512 "$DEV"' + LUKS_OPEN_TAIL)

# --- Schema error sweep (11 distinct schema rules) ---
jw("pqc-schema-errs.json", {
    "schema_version": 1,
    "store_classes": {},
    "non_store_types": [],
    "non_iac_stores": ["s1"],
    "stores": [{
        "store": "s1", "kind": "secret-store", "at_rest": {
            "mechanism": "app-layer-envelope:aes-256-gcm",
            "defends_against": "disk theft in fixture",
            "does_not_defend": "compromised container memory",
            "disclosed_as": "not-publicly-claimed",
            "live_verification": "unavailable:fixture",
            "retrieved_on": None,
            "symmetric_key_bits": True,
            "pqc_status": "bogus-status",
            "unknown_at_rest_key": 1,
        }
    }],
    "connections": [{
        "connection": "c1", "enforced_at": ["not-a-string"], "in_transit": {
            "tls": "TLS 1.3", "cert_verification": "on",
            "does_not_defend": "compromised endpoint",
            "min_tls_version": "0.9",
            "pqc_kex": "bogus-kex",
            "unknown_it_key": 1,
            "pqc_exception": {**mk_exc(), "accepted_by": "forbidden"},
        }
    }],
    "asymmetric_primitives": [mk_prim(name="dup.p"), mk_prim(name="dup.p")],
    "providers": [mk_prov(name="DupP"), mk_prov(name="DupP")],
})

# --- In-process PQC-* assertion runner (1 Python process for all unit + parity checks) ---
results = []

def run_inproc(label, repo_sub, ledger_rel, exp_rc, needle, exp_nfail=None, warn_mode=None, all_match=False):
    led = json.loads((pqc_fixture / ledger_rel).read_text(encoding="utf-8"))
    out_buf = io.StringIO()
    with contextlib.redirect_stdout(out_buf):
        fails, summary = mod.run_sweep(led, pqc_fixture / repo_sub, today_d, report=False)
    rc = 0 if not fails else 1
    out = out_buf.getvalue() + "\n" + "\n".join(fails) + "\n" + summary
    errs = []
    if rc != exp_rc:
        errs.append(f"rc={rc} (exp {exp_rc})")
    if needle and needle not in out:
        errs.append(f"missing needle {needle!r}")
    if exp_nfail is not None and len(fails) != exp_nfail:
        errs.append(f"nfail={len(fails)} (exp {exp_nfail})")
    if all_match and needle and sum(needle in f for f in fails) != len(fails):
        errs.append(f"all_match failed: {sum(needle in f for f in fails)}/{len(fails)} matched {needle!r}")
    if warn_mode == "silent" and "::warning::" in out:
        errs.append("unexpected ::warning::")
    if warn_mode == "warn" and "::warning::" not in out:
        errs.append("missing ::warning::")
    if errs:
        results.append(("FAIL", label, "; ".join(errs) + f" | fails={fails[:3]}"))
    else:
        results.append(("PASS", label, ""))

# Guard 1
run_inproc("PQC-G1-2 mirror-only PQC overclaim -> FAIL", "g1-mirror", "g1-mirror.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-2b asymmetric_primitives classical PQC overclaim -> FAIL", "g1-prim-over", "g1-prim-over.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-3 unlinked recursive legal doc PQC overclaim -> FAIL", "g1-unlinked", "g1-unlinked.json", 1, "unlinked legal doc docs/legal/sub/extra.md:2 asserts PQC", 1)
run_inproc("PQC-G1-3b unlinked mirror-only PQC overclaim -> FAIL", "g1-mirror-unlinked", "g1-mirror-unlinked.json", 1, "unlinked legal doc plugins/soleur/docs/pages/legal/extra.md:2 asserts PQC", 1)
run_inproc("PQC-G1-4 symlink inside docs/legal/ -> FAIL closed", "g1-sym", "g1-sym.json", 1, "legal corpus file docs/legal/linked.md is a symlink", 1)
run_inproc("PQC-G1-4b symlinked ancestor dir docs/ -> FAIL closed", "g1-anc-sym", "g1-anc-sym.json", 1, "legal corpus root docs/legal/ is a symlink", 1)
run_inproc("PQC-G1-5a normalization defeats _PQC_ boundary -> FAIL", "g1-norm-under", "g1-norm-under.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5b normalization defeats **post**-quantum -> FAIL", "g1-norm-bold", "g1-norm-bold.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5c normalization defeats Unicode en-dash -> FAIL", "g1-norm-dash", "g1-norm-dash.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5d normalization defeats HTML entity & inline span -> FAIL", "g1-norm-html", "g1-norm-html.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5e normalization defeats CommonMark backslash escapes -> FAIL", "g1-norm-cmark", "g1-norm-cmark.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5f normalization defeats inline HTML comment & <wbr/> -> FAIL", "g1-norm-comment", "g1-norm-comment.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5g normalization defeats NFKC fullwidth & word joiner -> FAIL", "g1-norm-nfkc", "g1-norm-nfkc.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5g2 normalization defeats HTML-entity NFKC ligatures/fullwidth -> FAIL", "g1-norm-html-nfkc", "g1-norm-html-nfkc.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5g3 prefilter catches Unicode case-fold dotless-i & long-s -> FAIL", "g1-norm-unicode-fold", "g1-norm-unicode-fold.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5h detects age1pq1 Bech32 & SecP256r1MLKEM768 -> FAIL", "g1-norm-algos", "g1-norm-algos.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5i detects harvest-now-decrypt-later & Kyber768 & RFC 10024 -> FAIL", "g1-norm-hndl", "g1-norm-hndl.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5j detects hyphen-wrapped multi-line post-\\nquantum -> FAIL", "g1-wrap", "g1-wrap.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5j2 detects hyphen-wrap across cited unverified line (next) -> FAIL", "g1-wrap-cited", "g1-wrap-cited.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5j3 detects hyphen-wrap across cited unverified line (prev) -> FAIL", "g1-wrap-prev-cited", "g1-wrap-prev-cited.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-5k detects soft-wrapped multi-line quantum\\nsafe -> FAIL", "g1-wrap-soft", "g1-wrap-soft.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-6a adjacent-line unlinked PQC claim next to cited line -> FAIL", "g1-adj-fail", "g1-adj-fail.json", 1, "unlinked legal doc docs/legal/privacy-policy.md:2 asserts PQC", 1)
run_inproc("PQC-G1-6b Grover quantum-resistant on cited line 1 does not bleed into cited classical line 2 -> PASS", "g1-adj-pass", "g1-adj-pass.json", 0, "encryption-posture:", 0)
run_inproc("PQC-G1-7a symmetric-256-grover-safe citing ML-KEM -> FAIL", "g1-grover-mlkem", "g1-grover-mlkem.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-7b symmetric-256-grover-safe citing quantum-safe -> FAIL", "g1-grover-qsafe", "g1-grover-qsafe.json", 1, "asserts PQC", 1)
run_inproc("PQC-G1-7c symmetric-256-grover-safe citing quantum-resistant TLS -> FAIL", "g1-grover-tls", "g1-grover-tls.json", 1, "alongside transport/asymmetric wording", 1)
run_inproc("PQC-G1-8 plaintext-exception + symmetric-256-grover-safe + bits contradiction -> FAIL 2", "g1-consist", "g1-pt-contra.json", 1, "must not carry symmetric_key_bits", 2)
run_inproc("PQC-G1-8b pqc_status plaintext-exception on non-plaintext mechanism -> FAIL", "g1-consist", "g1-pt-inv.json", 1, "at_rest.pqc_status is 'plaintext-exception' but mechanism", 1)
run_inproc("PQC-G1-8c symmetric_key_bits forbidden on unverified store -> FAIL", "g1-consist", "g1-unver-bits.json", 1, "must not carry symmetric_key_bits", 1)
run_inproc("PQC-G1-9a symmetric-256-grover-safe with symmetric_key_bits 128 -> FAIL", "g1-consist", "g1-bits-128.json", 1, "requires symmetric_key_bits >= 256", 1)
run_inproc("PQC-G1-9b symmetric-256-grover-safe missing symmetric_key_bits -> FAIL", "g1-consist", "g1-bits-missing.json", 1, "requires symmetric_key_bits >= 256", 1)
run_inproc("PQC-G1-10 owned classical-exception missing pqc_exception -> FAIL", "g1-p2", "g1-p2-missing-exc.json", 1, "requires a pqc_exception block", 1)
run_inproc("PQC-G1-11 vendor-blocked carrying pqc_exception -> FAIL", "g1-p2", "g1-p2-vendor-exc.json", 1, "carries a pqc_exception block while pqc_kex is 'vendor-blocked'", 1)
run_inproc("PQC-G1-12 cert_verification on + n/a-plaintext-exception -> FAIL", "g1-p2", "g1-p2-na-on.json", 1, "sets pqc_kex 'n/a-plaintext-exception' while cert_verification is 'on'", 1)
run_inproc("PQC-G1-12b cert_verification off + non-n/a pqc_kex -> FAIL", "g1-p2", "g1-p2-off-non-na.json", 1, "has cert_verification 'off' but pqc_kex is 'vendor-blocked'", 1)
run_inproc("PQC-G1-12c vendor-blocked missing pqc_evidence -> FAIL", "g1-p2", "g1-p2-no-ev.json", 1, "requires pqc_evidence", 1)
run_inproc("PQC-G1-13 min_tls_version checks (mlkem/sntrup/none/omitted) -> FAIL 5", "g1-p2", "g1-p2-tls-mismatch.json", 1, "hybrid-mlkem requires min_tls_version '1.3' or 'ssh-2'", 5)
run_inproc("PQC-G1-13b OpenSSH ssh-2 + hybrid-mlkem allowed for Wave 1.4/3 -> PASS", "g1-p2", "g1-p2-ssh-mlkem.json", 0, "encryption-posture:", 0)
run_inproc("PQC-G1-13c all-or-nothing completeness rejects omitted pqc_kex on sibling -> FAIL", "g1-p2", "g1-p2-incomplete.json", 1, "omits pqc_kex while sibling connections populate PQC metadata", 1)

# Guard 2
run_inproc("PQC-G2-1a Better Stack DPA laundering (previously read PENDING) -> FAIL", "g2-ok", "g2-dpa-launder.json", 1, "claims dpa_status 'pending' but compliance-posture.md ('Better Stack s.r.o.') records 'not-executed'", 1)
run_inproc("PQC-G2-1b Proton AG escaped-pipe DPA laundering -> FAIL", "g2-ok", "g2-proton-launder.json", 1, "claims dpa_status 'signed' but compliance-posture.md ('Proton AG') records 'not-executed'", 1)
run_inproc("PQC-G2-1c cross-provider compliance_posture_key laundering -> FAIL 2", "g2-ok", "g2-cross-launder.json", 1, "does not match vendor name 'Better Stack'", 2)
run_inproc("PQC-G2-1d omitting open DPA vendor from providers[] -> FAIL", "g2-ok", "g2-omit-open.json", 1, "open DPA vendor 'Better Stack s.r.o.' (not-executed) is omitted", 1)
run_inproc("PQC-G2-2 duplicate Vendor row in compliance-posture.md -> FAIL", "g2-dup-vendor", "g2-pass.json", 1, "duplicate Vendor row", 1)
run_inproc("PQC-G2-3 Tier-1 retired-only provider in expenses.md -> FAIL", "g2-ok", "g2-retired-only.json", 1, "has no active status in expenses.md", 1)
run_inproc("PQC-G2-3b Tier-1 cancelled status rejected by expenses allowlist -> FAIL", "g2-ok", "g2-cancelled-only.json", 1, "has no active status in expenses.md", 1)
run_inproc("PQC-G2-3c Tier-1 not-in-expenses dodge guard -> FAIL", "g2-ok", "g2-dodge-exp.json", 1, "uses 'not-in-expenses' but matches Provider 'Hetzner'", 1)
run_inproc("PQC-G2-3d expenses_provider cross-vendor laundering -> FAIL", "g2-ok", "g2-exp-launder.json", 1, "does not match provider name 'RetiredVendor'", 1)
run_inproc("PQC-G2-4 One-Time section does not bleed into Recurring -> FAIL", "g2-ok", "g2-onetime-bleed.json", 1, "is missing from expenses.md '## Recurring'", 1)
run_inproc("PQC-G2-5a missing compliance-posture.md while providers[] non-empty -> FAIL closed", "g2-missing-cp", "g2-pass.json", 1, "cannot read compliance-posture.md", 1)
run_inproc("PQC-G2-5b symlinked expenses.md while providers[] non-empty -> FAIL closed", "g2-sym-exp", "g2-pass.json", 1, "cannot read expenses.md", 1)
run_inproc("PQC-G2-6a not-in-dpa-table dodge via Hetzner Cloud -> FAIL", "g2-ok", "g2-dodge-hetzner.json", 1, "matches Vendor 'Hetzner Online GmbH'", 1)
run_inproc("PQC-G2-6b not-in-dpa-table dodge via BetterStack/ProtonMail -> FAIL 2", "g2-ok", "g2-dodge-collapsed.json", 1, "matches Vendor", 2)
run_inproc("PQC-G2-6c AUTO [verification pending] & dated [Superseded] fail closed -> FAIL", "g2-auto-dash", "g2-pass.json", 1, "unrecognized DPA Status leading token", 2)
run_inproc("PQC-G2-6d fenced <!-- ... --> cannot swallow real table -> PASS", "g2-fence-comment", "g2-pass.json", 0, "encryption-posture:", 0)
run_inproc("PQC-G2-7 future retrieved_on 2099-01-01 -> FAIL", "g2-ok", "g2-future.json", 1, "is in the future", 1)
run_inproc("PQC-G2-8 non-canonical must-PASS (GitHub multi-row, Sentry in Notes, Proton escaped pipe, Doppler auto-verification-pending) -> PASS", "g2-ok", "g2-pass.json", 0, "encryption-posture:", 0)
run_inproc("PQC-G2-9a provider retrieved_on 165d -> silent PASS", "g2-ok", "g2-age-165.json", 0, "encryption-posture:", 0, warn_mode="silent")
run_inproc("PQC-G2-9b provider retrieved_on 166d -> ::warning:: + PASS", "g2-ok", "g2-age-166.json", 0, "encryption-posture:", 0, warn_mode="warn")
run_inproc("PQC-G2-9c provider retrieved_on 180d -> ::warning:: + PASS", "g2-ok", "g2-age-180.json", 0, "encryption-posture:", 0, warn_mode="warn")
run_inproc("PQC-G2-9d provider retrieved_on 181d -> FAIL without ::warning::", "g2-ok", "g2-age-181.json", 1, "181 days old (>180", 1, warn_mode="silent")

# Guard 3
run_inproc("PQC-G3-1 enforced_at with 0 code paths (docs/ doc-as-code) -> FAIL", "g3-ok", "g3-zero-path.json", 1, "cites 0 repo-relative code paths", 1)
run_inproc("PQC-G3-2a enforced_at missing second file -> FAIL", "g3-ok", "g3-missing-second.json", 1, "apps/demo/ghost.ts' does not resolve", 1)
run_inproc("PQC-G3-2b enforced_at quoted broken path -> FAIL", "g3-ok", "g3-quoted-broken.json", 1, "apps/demo/ghost.ts' does not resolve", 1)
run_inproc("PQC-G3-2c enforced_at catches dead paths after : and ./ -> FAIL 2", "g3-ok", "g3-delim-dead.json", 1, "does not resolve", 2)
run_inproc("PQC-G3-2d enforced_at blocks ledger self-certification -> FAIL", "g3-ok", "g3-selfcert-enforced.json", 1, "must cite production code/config", 1)
run_inproc("PQC-G3-3 enforced_at brace glob {a,b} rejected -> FAIL", "g3-ok", "g3-brace.json", 1, "no brace globs", 1)
run_inproc("PQC-G3-4 enforced_at .. traversal & symlink escape -> FAIL 2", "g3-ok", "g3-escape.json", 1, "enforced_at path", 2)
run_inproc("PQC-G3-5 asymmetric_primitives enforced_at missing file -> FAIL", "g3-ok", "g3-prim-missing.json", 1, "apps/demo/missing-prim.ts' does not resolve", 1)
run_inproc("PQC-G3-6 app-layer-envelope commented anchor -> FAIL", "g3-ok", "g3-env-comment.json", 1, "not found in comment-stripped apps/demo/envelope-commented.ts", 1)
run_inproc("PQC-G3-6b js_comment_view strips // after x++/2 and if(x)/regex/ -> FAIL 2", "g3-ok", "g3-env-js-edge.json", 1, "not found in comment-stripped apps/demo/envelope-js-edge.ts", 2)
run_inproc("PQC-G3-7 app-layer-envelope ledger self-certification blocked -> FAIL", "g3-ok", "g3-env-selfcert.json", 1, "confined non-test server code file under apps/", 1)
run_inproc("PQC-G3-7b app-layer-envelope multi-anchor && catches cipher downgrade -> FAIL", "g3-ok", "g3-env-multi-miss.json", 1, 'aes-128-gcm', 1)
run_inproc("PQC-G3-8 app-layer-envelope bare scheme / no colon / short anchor / test file / test dir / .jsx -> FAIL 6", "g3-ok", "g3-env-bad.json", 1, "app-layer-envelope", 6)
run_inproc("PQC-G3-9 non-canonical must-PASS (SDK_URL prose + URL + trailing punct + multi-anchor) -> PASS", "g3-ok", "g3-pass.json", 0, "encryption-posture:", 0)

# Guard 4
run_inproc("PQC-G4-1 weak LUKS --key-size 256 -> FAIL", "g4-weak-ks", "g4-luks.json", 1, "passes weak key-size '256'", 1)
run_inproc("PQC-G4-2 weak LUKS flag-before-subcommand --cipher aes-cbc-essiv:sha256 -> FAIL", "g4-flag-before", "g4-luks.json", 1, "passes weak cipher 'aes-cbc-essiv:sha256'", 1)
run_inproc("PQC-G4-3 short clusters, dangling flag, quoted #, conflicting --key-size, YAML list/array -> FAIL 7", "g4-tricky-weak", "g4-luks.json", 1, "passes weak", 7)
run_inproc("PQC-G4-3b unquoted YAML, shell [], escaped-quote/comment/double-space/dashless flow arrays, JSON \\n, standalone crypt\\nsetup, comment \\, if !, brace, 2>>, timeout 30 >/dev/null, sudo -uroot, doppler, sh/bash -c/-co/-oO/-O/--/- --rcfile -> FAIL 24", "g4-shell-yaml-hardened", "g4-luks.json", 1, "passes weak", 24, all_match=True)
run_inproc("PQC-G4-4a multiline compliant luksFormat + echo prose + sibling *.test.sh negative fixture -> PASS", "g4-test-excluded-ok", "g4-luks.json", 0, "encryption-posture:", 0)
run_inproc("PQC-G4-4b LUKS apparatus containing only *.test.sh -> FAIL closed", "g4-test-only", "g4-luks.json", 1, "contains only test files", 1)
run_inproc("PQC-G4-6 MB-P7b omits explicit --cipher -> FAIL", "g4-omit-cipher", "g4-luks.json", 1, "omits explicit --cipher", 1)
run_inproc("PQC-G4-7 MB-P7b omits explicit --key-size -> FAIL", "g4-omit-ks", "g4-luks.json", 1, "omits explicit --key-size", 1)
run_inproc("PQC-G4-8 MB-P7b second unpinned luksFormat after compliant first -> FAIL 2", "g4-second-unpinned", "g4-luks.json", 1, "omits explicit", 2, all_match=True)
run_inproc("PQC-G4-9 MB-P7b bypass cryptsetup -- luksFormat & --label -- -> FAIL 4", "g4-bypass-dashdash", "g4-luks.json", 1, "omits explicit", 4, all_match=True)
run_inproc("PQC-G4-10 MB-P7b bypass value-taking --label/--volume-key-file/-I/-B masking flags -> FAIL 6", "g4-bypass-longopt", "g4-luks.json", 1, "omits explicit", 6, all_match=True)
run_inproc("PQC-G4-11 MB-P7b bypass YAML literal-bracket + single-quoted shell + folded + comment-header + BaseLoader int/multidoc/cont/block execve -> FAIL 20", "g4-bypass-yaml-folded", "g4-luks.json", 1, "cryptsetup luksFormat", 20, all_match=True)
run_inproc("PQC-G4-12 MB-P7b bypass cmdsubst, backticks, adj subshell, env/flock/doppler/xargs/su/runuser wrappers, wrapped <<<, escaped -> FAIL 42", "g4-bypass-shell-subst", "g4-luks.json", 1, "cryptsetup luksFormat", 42, all_match=True)

# Schema error multi-row sweep (exact count 11)
run_inproc("PQC-SCHEMA 11 distinct schema rules (dup prim/prov, bool bits, null retrieved_on, non-str enforced_at, extra exception/store/conn keys, invalid enums) -> FAIL 11", "g3-ok", "pqc-schema-errs.json", 1, "schema invalid (11 error(s))", 11)

# Real-tree positive controls + schema<->linter + ledger<->affected-paths parity (via SUT)
legal_files = 0
for pref in (mod.LEGAL_CANONICAL_PREFIX, mod.LEGAL_MIRROR_PREFIX):
    base = true_root / pref.rstrip("/")
    for _dp, _dn, fns in os.walk(base, followlinks=False):
        legal_files += sum(1 for f in fns if f.lower().endswith(mod._LEGAL_CORPUS_EXTS))
legal_fails = []
mod.check_legal_corpus_unlinked_pqc(true_root, {}, legal_fails)
if legal_files >= 18 and not legal_fails:
    results.append(("PASS", "PQC-G1-15 real-tree positive control: SUT legal corpus walk scans >=18 files cleanly", ""))
else:
    results.append(("FAIL", "PQC-G1-15 real-tree positive control: SUT legal corpus walk scans >=18 files cleanly", f"files={legal_files} fails={legal_fails}"))

luks_hits = 0
luks_errs = 0
for f in [f for f in mod.find_infra_files(true_root) if not mod._is_test_file(f)]:
    invs, pe = mod._extract_luksformat_invocations(mod.read_text(f), is_yaml=f.suffix.lower() in (".yml", ".yaml"))
    luks_errs += len(pe)
    if invs:
        luks_hits += 1
if luks_hits >= 5 and luks_errs == 0:
    results.append(("PASS", "PQC-G4-5 real-tree positive control: SUT parses >=5 production luksFormat sites with 0 errors", ""))
else:
    results.append(("FAIL", "PQC-G4-5 real-tree positive control: SUT parses >=5 production luksFormat sites with 0 errors", f"hits={luks_hits} errs={luks_errs}"))

# Schema JSON <-> linter constants & real-ledger completeness & affected-paths parity
schema = json.loads((true_root / "scripts/encryption-posture-ledger.schema.json").read_text(encoding="utf-8"))
real_led = json.loads((true_root / "scripts/encryption-posture-ledger.json").read_text(encoding="utf-8"))
defs = schema["definitions"]
parity_errs = []
checks = [
    ("STORE_KIND_ENUM", mod.STORE_KIND_ENUM, set(defs["store"]["properties"]["kind"]["enum"])),
    ("STORE_CLASS_KIND_ENUM", mod.STORE_CLASS_KIND_ENUM, set(schema["properties"]["store_classes"]["additionalProperties"]["properties"]["kind"]["enum"])),
    ("CERT_VERIFICATION_VALUES", mod.CERT_VERIFICATION_VALUES, set(defs["connection"]["properties"]["in_transit"]["properties"]["cert_verification"]["enum"])),
    ("AT_REST_PQC_STATUS_VALUES", mod.AT_REST_PQC_STATUS_VALUES, set(defs["store"]["properties"]["at_rest"]["properties"]["pqc_status"]["enum"])),
    ("MIN_TLS_VERSION_VALUES", mod.MIN_TLS_VERSION_VALUES, set(defs["connection"]["properties"]["in_transit"]["properties"]["min_tls_version"]["enum"])),
    ("PQC_KEX_VALUES", mod.PQC_KEX_VALUES, set(defs["connection"]["properties"]["in_transit"]["properties"]["pqc_kex"]["enum"])),
    ("ASYM_CLASS_VALUES", mod.ASYM_CLASS_VALUES, set(defs["asymmetric_primitive"]["properties"]["class"]["enum"])),
    ("ASYM_PQC_STATUS_VALUES", mod.ASYM_PQC_STATUS_VALUES, set(defs["asymmetric_primitive"]["properties"]["pqc_status"]["enum"])),
    ("PROVIDER_TIER_VALUES", mod.PROVIDER_TIER_VALUES, set(defs["provider"]["properties"]["tier"]["enum"])),
    ("PROVIDER_DPA_STATUS_VALUES", mod.PROVIDER_DPA_STATUS_VALUES, set(defs["provider"]["properties"]["dpa_status"]["enum"])),
    ("PROVIDER_PROCUREMENT_STATUS_VALUES", mod.PROVIDER_PROCUREMENT_STATUS_VALUES, set(defs["provider"]["properties"]["procurement_status"]["enum"])),
    ("PROVIDER_EXPECTED_KEX_VALUES", mod.PROVIDER_EXPECTED_KEX_VALUES, set(defs["provider"]["properties"]["expected_kex_group"]["enum"])),
    ("TLS_ENDPOINT_KEX_VALUES", mod.TLS_ENDPOINT_KEX_VALUES, set(defs["provider"]["properties"]["tls_endpoints"]["items"]["properties"]["expected_kex_group"]["enum"])),
    ("SSH_ENDPOINT_KEX_VALUES", mod.SSH_ENDPOINT_KEX_VALUES, set(defs["provider"]["properties"]["ssh_endpoints"]["items"]["properties"]["expected_kex_group"]["enum"])),
    ("PROVIDER_AT_REST_PQC_VALUES", mod.PROVIDER_AT_REST_PQC_VALUES, set(defs["provider"]["properties"]["at_rest_pqc_status"]["enum"])),
    ("PROVIDER_SIGNING_PQC_VALUES", mod.PROVIDER_SIGNING_PQC_VALUES, set(defs["provider"]["properties"]["signing_pqc_status"]["enum"])),
    ("SOLEUR_ENDPOINT_PROTOCOL_VALUES", mod.SOLEUR_ENDPOINT_PROTOCOL_VALUES, set(defs["soleur_endpoint"]["properties"]["protocol"]["enum"])),
    ("SOLEUR_ENDPOINT_PROBE_STATUS_VALUES", mod.SOLEUR_ENDPOINT_PROBE_STATUS_VALUES, set(defs["soleur_endpoint"]["properties"]["probe_status"]["enum"])),
    ("SOLEUR_ENDPOINT_KEX_VALUES", mod.SOLEUR_ENDPOINT_KEX_VALUES, set(defs["soleur_endpoint"]["properties"]["expected_kex_group"]["enum"])),
    ("AT_REST_ALLOWED_KEYS", mod.AT_REST_ALLOWED_KEYS, set(defs["store"]["properties"]["at_rest"]["properties"].keys())),
    ("IN_TRANSIT_ALLOWED_KEYS", mod.IN_TRANSIT_ALLOWED_KEYS, set(defs["connection"]["properties"]["in_transit"]["properties"].keys())),
    ("ASYM_ALLOWED_KEYS", mod.ASYM_ALLOWED_KEYS, set(defs["asymmetric_primitive"]["properties"].keys())),
    ("PROVIDER_ALLOWED_KEYS", mod.PROVIDER_ALLOWED_KEYS, set(defs["provider"]["properties"].keys())),
    ("TLS_ENDPOINT_ALLOWED_KEYS", mod.TLS_ENDPOINT_ALLOWED_KEYS, set(defs["provider"]["properties"]["tls_endpoints"]["items"]["properties"].keys())),
    ("SSH_ENDPOINT_ALLOWED_KEYS", mod.SSH_ENDPOINT_ALLOWED_KEYS, set(defs["provider"]["properties"]["ssh_endpoints"]["items"]["properties"].keys())),
    ("SOLEUR_ENDPOINT_ALLOWED_KEYS", mod.SOLEUR_ENDPOINT_ALLOWED_KEYS, set(defs["soleur_endpoint"]["properties"].keys())),
    ("EXCEPTION_ALLOWED_KEYS", mod.EXCEPTION_ALLOWED_KEYS, set(defs["exception"]["properties"].keys())),
    ("STORE_ALLOWED_KEYS", mod.STORE_ALLOWED_KEYS, set(defs["store"]["properties"].keys())),
    ("CONNECTION_ALLOWED_KEYS", mod.CONNECTION_ALLOWED_KEYS, set(defs["connection"]["properties"].keys())),
]
for name, got, exp in checks:
    if got != exp:
        parity_errs.append(f"{name}: linter={sorted(got)} schema={sorted(exp)}")
for pat_name, pat_got, pat_exp in [
    ("ROADMAP_URL_RE", mod.ROADMAP_URL_RE.pattern, defs["provider"]["properties"]["roadmap_url"]["pattern"]),
    ("TARGET_DATE_RE", mod.TARGET_DATE_RE.pattern, defs["provider"]["properties"]["target_date"]["pattern"]),
    ("SAFE_HOST_RE(tls)", mod.SAFE_HOST_RE.pattern, defs["provider"]["properties"]["tls_endpoints"]["items"]["properties"]["host"]["pattern"]),
    ("SAFE_HOST_RE(ssh)", mod.SAFE_HOST_RE.pattern, defs["provider"]["properties"]["ssh_endpoints"]["items"]["properties"]["host"]["pattern"]),
    ("SAFE_HOST_RE(soleur)", mod.SAFE_HOST_RE.pattern, defs["soleur_endpoint"]["properties"]["host"]["pattern"]),
]:
    if pat_got != pat_exp:
        parity_errs.append(f"{pat_name}: linter={pat_got!r} schema={pat_exp!r}")
eval_spec = importlib.util.spec_from_file_location("pqc_eval_parity", true_root / "scripts/lib/pqc_probe/evaluate.py")
eval_mod = importlib.util.module_from_spec(eval_spec)
eval_spec.loader.exec_module(eval_mod)
if set(eval_mod.TLS_RANKS.keys()) != mod.TLS_ENDPOINT_KEX_VALUES:
    parity_errs.append(f"evaluate.TLS_RANKS={sorted(eval_mod.TLS_RANKS)} != {sorted(mod.TLS_ENDPOINT_KEX_VALUES)}")
if set(eval_mod.SSH_RANKS.keys()) != mod.SSH_ENDPOINT_KEX_VALUES:
    parity_errs.append(f"evaluate.SSH_RANKS={sorted(eval_mod.SSH_RANKS)} != {sorted(mod.SSH_ENDPOINT_KEX_VALUES)}")
if len(real_led.get("providers", [])) < 24:
    parity_errs.append(f"real providers={len(real_led.get('providers', []))} < 24")
for rp in real_led.get("providers", []):
    miss_w1 = sorted(k for k in mod.PROVIDER_WAVE1_REQUIRED_KEYS if k not in rp)
    if miss_w1:
        parity_errs.append(f"real provider '{rp.get('provider')}' missing Wave 1 keys: {miss_w1}")
if len(real_led.get("asymmetric_primitives", [])) < 8:
    parity_errs.append(f"real asymmetric_primitives={len(real_led.get('asymmetric_primitives', []))} < 8")
if len(real_led.get("soleur_endpoints", [])) < 4:
    parity_errs.append(f"real soleur_endpoints={len(real_led.get('soleur_endpoints', []))} < 4")
if not any(ep.get("host") == "api.soleur.ai" for ep in real_led.get("soleur_endpoints", [])):
    parity_errs.append("real soleur_endpoints missing api.soleur.ai")
if any("pqc_status" not in s["at_rest"] for s in real_led["stores"]):
    parity_errs.append("real ledger store missing pqc_status")
if any("pqc_kex" not in c["in_transit"] for c in real_led["connections"]):
    parity_errs.append("real ledger connection missing pqc_kex")
tap_text = (true_root / "scripts/lib/test-affected-paths.sh").read_text(encoding="utf-8")
m_arr = re.search(r"AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS=\((.*?)\n\)", tap_text, re.DOTALL)
if not m_arr:
    parity_errs.append("AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS missing")
else:
    entries = re.findall(r'"([^"]+)"', m_arr.group(1))
    def covered(p):
        for e in entries:
            if e == p:
                return True
            if e.endswith("/") and p.startswith(e):
                return True
            if e == "glob:apps/*/infra/**" and re.match(r"^apps/[^/]+/infra/", p):
                return True
            if e == "glob:apps/**.tf" and p.startswith("apps/") and p.endswith(".tf"):
                return True
        return False
    cited = set()
    for c in real_led["connections"]:
        san = re.sub(r"https?://\S+", " ", c["enforced_at"])
        for m in mod._ENFORCED_AT_PATH_RE.findall(san):
            cited.add(m.rstrip(mod._TRAILING_PATH_PUNCT))
    for pr in real_led.get("asymmetric_primitives", []):
        san = re.sub(r"https?://\S+", " ", pr["enforced_at"])
        for m in mod._ENFORCED_AT_PATH_RE.findall(san):
            cited.add(m.rstrip(mod._TRAILING_PATH_PUNCT))
    for s in real_led["stores"]:
        if s["at_rest"]["mechanism"].startswith("app-layer-envelope:"):
            cited.add(s["at_rest"]["evidence"].split(":", 1)[0])
    uncovered = sorted(p for p in cited if not covered(p))
    if uncovered:
        parity_errs.append(f"uncovered affected paths: {uncovered}")
if not parity_errs:
    results.append(("PASS", "PQC-PARITY schema<->linter constants, real ledger completeness, and affected-paths coverage", ""))
else:
    results.append(("FAIL", "PQC-PARITY schema<->linter constants, real ledger completeness, and affected-paths coverage", "; ".join(parity_errs)))

# Wave 1 (#13768) provider & soleur_endpoints checks (MB-P8, MB-P9, MB-P10, completeness)
run_inproc("PQC-W1-1 valid Wave 1 providers + soleur_endpoints -> PASS", "g2-ok", "w1-pass.json", 0, "encryption-posture:", 0)
run_inproc("PQC-W1-2 MB-P8 expected_kex_group vs tls_endpoints mismatch -> FAIL", "g2-ok", "w1-kex-mismatch.json", 1, "claims expected_kex_group 'X25519MLKEM768'", 1)
run_inproc("PQC-W1-3 MB-P8 tier-1 procurement_status probe-only -> FAIL", "g2-ok", "w1-proc-mismatch.json", 1, "invalid procurement_status 'probe-only'", 1)
run_inproc("PQC-W1-4 MB-P9 expired verify_by emits advisory ::warning:: and exits 0 -> PASS", "g2-ok", "w1-verify-expired.json", 0, "::warning::encryption-posture: provider 'Hetzner' verify_by 2026-07-01 is due/expired", 0)
run_inproc("PQC-W1-5 invalid verify_by calendar date 2027-02-30 -> FAIL schema", "g2-ok", "w1-verify-bad-date.json", 1, "verify_by must be a real YYYY-MM-DD date", 1)
run_inproc("PQC-W1-6 MB-P10 empty soleur_endpoints[] -> FAIL", "g2-ok", "w1-soleur-empty.json", 1, "soleur_endpoints[] is empty", 1)
run_inproc("PQC-W1-7 MB-P10 TLS soleur_endpoint with SSH KEX -> FAIL", "g2-ok", "w1-soleur-proto-kex.json", 1, "uses non-TLS expected_kex_group", 1)
run_inproc("PQC-W1-8 MB-P10 not-yet-deployed soleur_endpoint without tracking_issue -> FAIL", "g2-ok", "w1-soleur-nyd-notrack.json", 1, "omits tracking_issue", 1)
run_inproc("PQC-W1-9 Wave 1 all-or-nothing sibling completeness -> FAIL", "g2-ok", "w1-partial-sibling.json", 1, "omits Wave 1 PQC field(s)", 5)
run_inproc("PQC-W1-10 MB-P8 blocked status on paid/DPA tier-1 vendor -> FAIL", "g2-ok", "w1-blocked-paid.json", 1, "sets procurement_status='blocked'", 1)
run_inproc("PQC-W1-11 MB-P8 duplicate provider endpoint -> FAIL", "g2-ok", "w1-dup-ep.json", 1, "duplicates endpoint tls://DUP.example.test:443", 1)
run_inproc("PQC-W1-12 MB-P8 verify_by exceeding 180d horizon -> FAIL", "g2-ok", "w1-verify-horizon.json", 1, "verify_by 2099-12-31 exceeds retrieved_on", 1)
run_inproc("PQC-W1-13 MB-P8 mixed expected_kex_group with mixed tls_endpoints -> PASS", "g2-ok", "w1-mixed.json", 0, "encryption-posture:", 0)
run_inproc("PQC-W1-14 MB-P8 tier-2 invalid procurement_status active -> FAIL", "g2-ok", "w1-t2-proc.json", 1, "tier-2 provider 'ExtraTool' has invalid procurement_status 'active'", 1)
run_inproc("PQC-W1-15 MB-P10 duplicate soleur_endpoints -> FAIL", "g2-ok", "w1-soleur-dup.json", 1, "soleur_endpoints[] duplicate endpoint tls://APP.example.test:443", 1)
run_inproc("PQC-W1-16 MB-P10 SSH soleur_endpoint with TLS KEX -> FAIL", "g2-ok", "w1-soleur-ssh-tls.json", 1, "uses non-SSH expected_kex_group", 1)
run_inproc("PQC-W1-17 schema impossible target_date 2027-02-30 -> FAIL", "g2-ok", "w1-target-bad-date.json", 1, "target_date must be YYYY-MM-DD", 1)
run_inproc("PQC-W1-18 schema non-FQDN host 127.0.0.1 -> FAIL", "g2-ok", "w1-host-bad.json", 1, ".host invalid: '127.0.0.1'", 1)

with open(pqc_fixture / "batch-results.tsv", "w", encoding="utf-8") as fh:
    for st, lbl, det in results:
        fh.write(f"{st}\t{lbl}\t{det.replace(chr(10), ' ')}\n")
PY

# CLI end-to-end smoke checks for Guard 1 FAIL + non-canonical must-PASS
run_case_counted "PQC-G1-1 canonical PQC overclaim on classical-exception (CLI) -> FAIL" 1 "asserts PQC" 1 --repo-sweep --repo-root "$PQC_FIXTURE/g1-canon" --ledger "$PQC_FIXTURE/g1-canon.json" --today "$TODAY"
run_case_counted "PQC-G1-14 non-canonical must-PASS (hybrid-mlkem + grover-safe + hybrid-pqc, CLI) -> PASS" 0 "encryption-posture:" 0 --repo-sweep --repo-root "$PQC_FIXTURE/g1-pass" --ledger "$PQC_FIXTURE/g1-pass.json" --today "$TODAY"

# Emit batched in-process PQC-* verdicts directly in the main shell (accounting conservation)
while IFS=$'\t' read -r pqc_st pqc_lbl pqc_det; do
  if [[ "$pqc_st" == "PASS" ]]; then
    pass "$pqc_lbl"
  else
    fail "$pqc_lbl" "$pqc_det"
  fi
done < "$PQC_FIXTURE/batch-results.tsv"

# Bidirectional mutation battery for Guards 1-4 (MB-P1..MB-P7, real CLI subprocesses)
run_mutation "MB-P1/canon" "MB-P1" "$PQC_FIXTURE/g1-canon" "$PQC_FIXTURE/g1-canon.json"
run_mutation "MB-P1/mirror" "MB-P1" "$PQC_FIXTURE/g1-mirror" "$PQC_FIXTURE/g1-mirror.json"
run_mutation "MB-P1/prim" "MB-P1" "$PQC_FIXTURE/g1-prim-over" "$PQC_FIXTURE/g1-prim-over.json"
run_mutation "MB-P1/grover-asym" "MB-P1" "$PQC_FIXTURE/g1-grover-mlkem" "$PQC_FIXTURE/g1-grover-mlkem.json"
run_mutation "MB-P1b/unlinked" "MB-P1b" "$PQC_FIXTURE/g1-unlinked" "$PQC_FIXTURE/g1-unlinked.json"
run_mutation "MB-P1b/mirror" "MB-P1b" "$PQC_FIXTURE/g1-mirror-unlinked" "$PQC_FIXTURE/g1-mirror-unlinked.json"
run_mutation "MB-P2/missing-exc" "MB-P2" "$PQC_FIXTURE/g1-p2" "$PQC_FIXTURE/g1-p2-missing-exc.json"
run_mutation "MB-P2/vendor-exc" "MB-P2" "$PQC_FIXTURE/g1-p2" "$PQC_FIXTURE/g1-p2-vendor-exc.json"
run_mutation "MB-P2/na-on" "MB-P2" "$PQC_FIXTURE/g1-p2" "$PQC_FIXTURE/g1-p2-na-on.json"
run_mutation "MB-P3/dpa-launder" "MB-P3" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/g2-dpa-launder.json"
run_mutation "MB-P3/dodge" "MB-P3" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/g2-dodge-hetzner.json"
run_mutation "MB-P3b/omit-open-dpa" "MB-P3b" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/g2-omit-open.json"
run_mutation "MB-P4/retired-only" "MB-P4" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/g2-retired-only.json"
run_mutation "MB-P4b/stale" "MB-P4b" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/g2-age-181.json"
run_mutation "MB-P4b/future" "MB-P4b" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/g2-future.json"
run_mutation "MB-P5/zero-path" "MB-P5" "$PQC_FIXTURE/g3-ok" "$PQC_FIXTURE/g3-zero-path.json"
run_mutation "MB-P5/prim" "MB-P5" "$PQC_FIXTURE/g3-ok" "$PQC_FIXTURE/g3-prim-missing.json"
run_mutation "MB-P6/commented" "MB-P6" "$PQC_FIXTURE/g3-ok" "$PQC_FIXTURE/g3-env-comment.json"
run_mutation "MB-P6/self-cert" "MB-P6" "$PQC_FIXTURE/g3-ok" "$PQC_FIXTURE/g3-env-selfcert.json"
run_mutation "MB-P7/weak-ks" "MB-P7" "$PQC_FIXTURE/g4-weak-ks" "$PQC_FIXTURE/g4-luks.json"
run_mutation "MB-P7/flag-before" "MB-P7" "$PQC_FIXTURE/g4-flag-before" "$PQC_FIXTURE/g4-luks.json"
run_mutation "MB-P7b/omit-cipher" "MB-P7b" "$PQC_FIXTURE/g4-omit-cipher" "$PQC_FIXTURE/g4-luks.json"
run_mutation "MB-P7b/omit-ks" "MB-P7b" "$PQC_FIXTURE/g4-omit-ks" "$PQC_FIXTURE/g4-luks.json"
run_mutation "MB-P8/kex-mismatch" "MB-P8" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/w1-kex-mismatch.json"
run_mutation "MB-P8/proc-mismatch" "MB-P8" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/w1-proc-mismatch.json"
run_mutation "MB-P8/blocked-paid" "MB-P8" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/w1-blocked-paid.json"
run_mutation "MB-P8/dup-ep" "MB-P8" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/w1-dup-ep.json"
run_mutation "MB-P8/verify-horizon" "MB-P8" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/w1-verify-horizon.json"
run_mutation "MB-P10/soleur-empty" "MB-P10" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/w1-soleur-empty.json"
run_mutation "MB-P10/soleur-proto-kex" "MB-P10" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/w1-soleur-proto-kex.json"
run_mutation "MB-P10/soleur-nyd" "MB-P10" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/w1-soleur-nyd-notrack.json"
run_mutation "MB-P10/soleur-dup" "MB-P10" "$PQC_FIXTURE/g2-ok" "$PQC_FIXTURE/w1-soleur-dup.json"
# MB-P9 advisory-warning mutation check: deleting MB-P9 silences the expired verify_by ::warning::
# while still exiting 0 cleanly (-> PASS, no Traceback).
_MBP9_BASE_RC=0
_MBP9_BASE_OUT="$(python3 "$SUT_EXEC" --repo-sweep --repo-root "$PQC_FIXTURE/g2-ok" --ledger "$PQC_FIXTURE/w1-verify-expired.json" --today "$TODAY" 2>&1)" || _MBP9_BASE_RC=$?
_MBP9_OV="$(_make_mutated_overlay marker "marker_MB-P9" "MB-P9")" || _MBP9_OV=""
if [[ "$_MBP9_BASE_RC" -eq 0 && -n "$_MBP9_OV" ]] && grep -qF 'verify_by 2026-07-01 is due/expired' <<<"$_MBP9_BASE_OUT"; then
  _MBP9_MUT_RC=0
  _MBP9_MUT_OUT="$(PYTHONPATH="$_MBP9_OV" PYTHONDONTWRITEBYTECODE=1 python3 "$SUT_EXEC" --repo-sweep --repo-root "$PQC_FIXTURE/g2-ok" --ledger "$PQC_FIXTURE/w1-verify-expired.json" --today "$TODAY" 2>&1)" || _MBP9_MUT_RC=$?
  if [[ "$_MBP9_MUT_RC" -eq 0 ]] && grep -qF -- '-> PASS' <<<"$_MBP9_MUT_OUT" && ! grep -qF 'Traceback' <<<"$_MBP9_MUT_OUT" && ! grep -qF 'verify_by 2026-07-01 is due/expired' <<<"$_MBP9_MUT_OUT"; then
    pass "MB-P9/verify-by-warn (MB-P9): deleting the advisory warning silences expired verify_by cleanly (rc=0, -> PASS)"
  else
    fail "MB-P9/verify-by-warn (MB-P9): deleting the advisory warning silences expired verify_by" "mut_rc=$_MBP9_MUT_RC out=$_MBP9_MUT_OUT"
  fi
else
  fail "MB-P9/verify-by-warn (MB-P9): baseline warning & overlay setup" "base_rc=$_MBP9_BASE_RC missing baseline warning or overlay"
fi

# ---------------------------------------------------------------------------
# Minimum-cardinality guard (an empty/short run must not GREEN).
# ---------------------------------------------------------------------------
MIN_CASES=470  # measured TOTAL after TS-15b/TS-15c Doppler-free rehearsal binding cases (was 468); raise with every added case (slack is attack budget)
echo
echo "PASS=$PASS FAIL=$FAIL TOTAL=$TOTAL"
if [[ "$TOTAL" -lt "$MIN_CASES" ]]; then
  echo "GUARD FAIL: ran ${TOTAL} assertions, expected >= ${MIN_CASES}" >&2
  exit 2
fi
[[ "$FAIL" -eq 0 ]]
