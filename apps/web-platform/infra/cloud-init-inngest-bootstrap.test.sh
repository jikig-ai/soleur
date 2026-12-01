#!/usr/bin/env bash
# Tests the Inngest bootstrap runcmd block added to cloud-init.yml in #4118.
#
# Asserts the structural invariants the runcmd block must satisfy:
#   - The pinned OCI image tag is present and well-formed (vX.Y.Z; the
#     bootstrap-script SHAPE version, NOT the inngest-cli version which is
#     sourced from Config.Env). The EXACT value is checked dynamically by the
#     AC6 drift-guard below (pin must equal the latest vinngest-v* git tag
#     merged into HEAD, #8782), so this file no longer hardcodes the current
#     version (#4675).
#   - The block sources INNGEST_CLI_VERSION + INNGEST_CLI_SHA256 via `docker
#     inspect ... Config.Env` (rather than hardcoding them in cloud-init.yml).
#   - The block uses `trap cleanup EXIT` so a partial failure does not leave an
#     orphan EXTRACT_DIR or docker container.
#   - The block is positioned BEFORE the final `docker run -d --name
#     soleur-web-platform` so Inngest is listening on :8288 when the
#     web-platform container first resolves INNGEST_BASE_URL=...:8288.
#   - The embedded shell snippet is `bash -n` AND `dash -n` clean (POSIX-
#     portable; cloud-init runs `- |` blocks under /bin/sh = dash on Ubuntu).
#
# Mostly static grep + AWK. Guard 4 and NIC-G1 (terraform-gated) execute rendered shell and a
# python checker; the Doppler download block (#12742) runs curl against a local stub and needs
# python3, curl and coreutils `timeout` on every host. No docker required.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLOUD_INIT="$SCRIPT_DIR/cloud-init.yml"

# NO `producer | grep -q` ANYWHERE IN THIS FILE. Under `set -o pipefail` (above) `grep -q`
# closes the pipe on its FIRST match, the producer takes SIGPIPE (141), and pipefail fails the
# pipeline EVEN THOUGH GREP MATCHED — a false NEGATIVE that fires only when the match is early
# enough for the producer to still be writing, so it presents as an unreproducible flake. Four
# sites carried it; one surfaced as the mutation battery's sandbox baseline going RED while the
# SAME assertion passed in the worktree seconds earlier. Use `grep -cE … -gt 0` (reads all
# input) or a herestring — never `| grep -q`. The same holds for ANY reader that can stop before
# EOF (`grep -q`/`-m`, `awk … exit`, `head`) behind a producer with multi-KB output: a piped
# `awk … exit` splitter killed this suite under load with no FAIL line (#8664). Feed such a reader
# a file operand or a variable. The remaining `| head -1` sites are exempt only because each
# producer is one short line written in a single call, or the capture carries `|| true`; a new
# site uses `grep -m1` on a file operand instead.
PASS=0
FAIL=0
TOTAL=0

assert() {
  local description="$1"
  local condition="$2"
  TOTAL=$((TOTAL + 1))
  if eval "$condition"; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description"
    echo "        condition: $condition"
  fi
}

# INSTRUMENT SELF-TEST (#7695). `assert` is the single point through which every claim in this
# file is dispatched. A vacuity audit neutered it -- `if eval "$condition"` -> `if true` -- and all
# 163 assertions passed with a summary byte-identical to green, WITH real defects present. No
# assertion here can catch that, because every assertion is downstream of it; and all five section
# floors (Guard 1, Row7, GuardA, GuardB, GuardD) are themselves `assert` calls, so one edit
# disarms the helper and every backstop at once. The bucket-swap variant
# (`fail() { PASS=$((PASS+1)); }`) is worse still: FAIL rows print on screen while the summary
# says 0 failed.
#
# So prove the dispatcher discriminates in BOTH directions, then reset. Reported with printf +
# exit (ADR-193), never through the helper it backstops. Both sibling suites already carry this.
assert "instrument self-test: a true condition must pass" "true" >/dev/null
assert "instrument self-test: a false condition must fail" "false" >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 || "$TOTAL" -ne 2 ]]; then
  printf 'FATAL: assertion dispatcher is broken (PASS=%s FAIL=%s TOTAL=%s, expected 1/1/2).\n' \
    "$PASS" "$FAIL" "$TOTAL" >&2
  exit 1
fi
PASS=0; FAIL=0; TOTAL=0
# COND_ASSERTIONS CONTRACT. Four blocks in this suite are gated on a tool being installed
# (`dash`, `visudo`, `terraform`, and `cloud-init` nested inside terraform), and AC6 is gated on
# a checkout with readable history and vinngest-v* tags (CI; a tagless local checkout SKIPs it),
# so they contribute assertions on some hosts and none on others. Every such block is bracketed by
#   _COND_BEFORE=$TOTAL   ...   COND_ASSERTIONS=$(( COND_ASSERTIONS + TOTAL - _COND_BEFORE ))
# and the end-of-run floor subtracts the accumulator, so it measures only what EVERY environment
# runs. Add a new tool-gated block => bracket it the same way, or the floor becomes host-dependent
# again. Do NOT replace this with a per-tool constant: that is the same defect with more places
# to forget.
COND_ASSERTIONS=0

# Refuses an empty, relative, `..`-bearing, synthetic-fs or root directory before an `rm -rf` is
# pointed at it (Guard 4's per-scenario fixture reset). Copied byte-identically from
# canary-bundle-claim-check.test.sh, the canonical body the fixture-dir scanners compare against.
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

echo "=== cloud-init Inngest bootstrap (#4118 Tier 1) tests ==="
echo ""

# --- File existence ---
echo "--- File existence ---"
assert "cloud-init.yml exists" "[[ -f '$CLOUD_INIT' ]]"

# --- AC1: pinned OCI image tag ---
echo ""
echo "--- AC1: pinned OCI image tag ---"
# Shape-match only (vX.Y.Z) — the exact value is owned by the AC6 drift-guard.
# #6122: the pin lives in the IREF assignment. #8036 1d: IREF is the pin CARRIER only (the bump
# bot and AC6 read it) and is never pulled — the one pull is the zot ref "$ZIREF", and on a hit
# IREF is re-pointed at it, so the create/inspect consumers still reference "$IREF". A code line
# pulling "$IREF" would be the retired GHCR leg (comment lines are stripped before that check).
assert "IREF pin for soleur-inngest-bootstrap:vX.Y.Z exists" \
  "grep -qE '^[[:space:]]+IREF=ghcr\.io/jikig-ai/soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+' '$CLOUD_INIT'"
assert "inngest image pulled from zot via \"\$ZIREF\", and no code line pulls the \$IREF pin carrier" \
  "grep -qF 'docker pull \"\$ZIREF\"' '$CLOUD_INIT' && (( \$(grep -vE '^[[:space:]]*#' '$CLOUD_INIT' | grep -cF 'docker pull \"\$IREF\"' || true) == 0 ))"

# --- AC1: Config.Env sourcing ---
echo ""
echo "--- AC1: Config.Env sourcing ---"
assert "docker inspect ... Config.Env line exists" \
  "grep -qE 'docker inspect.*Config\.Env' '$CLOUD_INIT'"
assert "INNGEST_CLI_VERSION extracted from image env" \
  "grep -qE 'INNGEST_CLI_VERSION=\\\$\\(printf.*grep.*INNGEST_CLI_VERSION' '$CLOUD_INIT'"
assert "INNGEST_CLI_SHA256 extracted from image env" \
  "grep -qE 'INNGEST_CLI_SHA256=\\\$\\(printf.*grep.*INNGEST_CLI_SHA256' '$CLOUD_INIT'"

# --- AC1: trap cleanup ---
echo ""
echo "--- AC1: trap still calls cleanup (composite form OK, #6090) ---"
# #6090 turned this into a COMPOSITE trap ('rc=$?; cleanup; … || soleur-boot-emit …' EXIT)
# so a downstream boot failure also emits a NAMED Sentry fatal. The invariant preserved
# here is that the EXIT trap STILL runs cleanup (no orphaned extract container) — assert
# the composite-or-plain shape, not the exact 'trap cleanup EXIT' literal.
assert "Inngest block EXIT trap still calls cleanup" \
  "[ \"\$(awk '/Bootstrap Inngest server on first boot/,/^[^[:space:]]/' '$CLOUD_INIT' | grep -cE 'trap .*cleanup.* EXIT' || true)\" -gt 0 ]"

# --- AC2: drift comment ---
echo ""
echo "--- AC2: drift sentinel comment ---"
# The pin's drift-sentinel comment must clarify that the tag is the
# bootstrap-image SHAPE version (NOT the inngest-cli version) and MUST be
# bumped on each bootstrap-script change. (#4667 corrected the prior comment
# which misleadingly claimed the pin "tracks ...inngest_cli_version".)
assert "drift comment clarifies pin is bootstrap-image version, not inngest-cli version" \
  "grep -qE 'NOT the inngest-cli version' '$CLOUD_INIT' && grep -qiE 'MUST be bumped' '$CLOUD_INIT'"

# --- AC4: positional ordering ---
echo ""
echo "--- AC4: positioned BEFORE soleur-web-platform docker run ---"
BOOTSTRAP_LINE=$(grep -nE '^[[:space:]]+IREF=ghcr\.io/jikig-ai/soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+' "$CLOUD_INIT" | head -1 | cut -d: -f1) || true
WEBPLATFORM_LINE=$(grep -nE '^[[:space:]]+--name soleur-web-platform' "$CLOUD_INIT" | head -1 | cut -d: -f1) || true
assert "bootstrap line found in cloud-init.yml"      "[[ -n '$BOOTSTRAP_LINE' ]]"
assert "soleur-web-platform run line found"          "[[ -n '$WEBPLATFORM_LINE' ]]"
assert "bootstrap block precedes web-platform start" "(( BOOTSTRAP_LINE < WEBPLATFORM_LINE ))"

# --- AC4: extracted shell snippet is POSIX clean ---
echo ""
echo "--- AC4: extracted shell snippet POSIX-portable ---"

# Session scratch root (#7004, ADR-250): bind one owned soleur-run.<pid>.* root
# under the effective TMPDIR and export TMPDIR at it, so every mktemp below —
# including strays the growing trap chain does not name — lands inside a root
# the reapers (tmpfs-guard Reaper 3, session-start sweep) can attribute and
# reclaim without name heuristics. Mirrors the scripts/test-all.sh adoption
# block. Opportunistic: an absent lib (e.g. the mutation battery's sandbox,
# which reproduces only infra/ + .github/) degrades to the pre-#7004 shape and
# never blocks the suite; under run-registered-suites.sh the parent's exported
# SOLEUR_SCRATCH_SESSION_ROOT makes begin a no-op. "${TMPDIR:-/tmp}" — not a
# bare "$TMPDIR" — because `set -u` aborts on the unbound expansion even under
# `|| true`, and /tmp is mktemp's own default when TMPDIR is unset. The
# explicit base is load-bearing a second way: an explicit arg is honored
# as-given (scratch-root.sh only normalizes /tmp-subdir bases it DERIVES), so
# the residue suite's private measured TMPDIR ($BASE/d.<leaf>) stays private —
# a no-arg or normalized call would lift the root to real /tmp and make that
# leaf's delta arm measure the wrong directory.
_SCRATCH_LIB="$SCRIPT_DIR/../../../scripts/lib/scratch-root.sh"
if [[ -f "$_SCRATCH_LIB" ]]; then
  # shellcheck source=scripts/lib/scratch-root.sh
  source "$_SCRATCH_LIB" || true
fi
if declare -F soleur_scratch_session_begin >/dev/null 2>&1; then
  soleur_scratch_session_begin "${TMPDIR:-/tmp}" || true
fi
# Defined unconditionally so every arm of the growing EXIT trap below can name
# the cleanup (ADR-129: spliced into the existing chain, never a second trap).
declare -F _soleur_scratch_cleanup >/dev/null 2>&1 || _soleur_scratch_cleanup() { :; }

SNIPPET_FILE=$(mktemp -t inngest-runcmd-XXXXXX.sh)
trap 'rm -f "$SNIPPET_FILE"; _soleur_scratch_cleanup || true' EXIT

# Extract the runcmd block following the Inngest bootstrap comment.
# The block ends at the next YAML sibling key (line starting with `  - |`
# at the same indent or any drop in indent below the 4-space body indent).
# Blank-line termination is too fragile — a future maintainer adding a blank
# line inside the block would truncate the snippet and bash -n would
# trivially pass on the prefix.
awk '
  /Bootstrap Inngest server on first boot/ { found = 1; next }
  found && /^[[:space:]]+- \|/ && !in_block { in_block = 1; next }
  in_block && /^[[:space:]]+- \|/ { exit }
  in_block && /^[^[:space:]]/ { exit }
  in_block { sub(/^    /, ""); print }
' "$CLOUD_INIT" > "$SNIPPET_FILE"

# Prepend shebang so the syntax-check tools have a clean target.
{ echo "#!/bin/sh"; cat "$SNIPPET_FILE"; } > "$SNIPPET_FILE.tmp" && mv "$SNIPPET_FILE.tmp" "$SNIPPET_FILE"

assert "extracted snippet is non-empty" "[[ -s '$SNIPPET_FILE' ]]"
assert "snippet passes bash -n"         "bash -n '$SNIPPET_FILE'"
_COND_BEFORE=$TOTAL
if command -v dash >/dev/null 2>&1; then
  assert "snippet passes dash -n (POSIX portability)" "dash -n '$SNIPPET_FILE'"
else
  echo "  SKIP: dash not installed (POSIX portability check skipped — CI will exercise it)"
fi
COND_ASSERTIONS=$(( COND_ASSERTIONS + TOTAL - _COND_BEFORE ))

# --- AC3: YAML round-trip (raw source, templatefile directives stripped) ---
# #6178: cloud-init.yml now carries col-0 `%{ if web_colocate_inngest ~}` / `%{ endif ~}`
# templatefile directives. YAML rejects `%` at column 0 (directive indicator → ScannerError),
# so strip those directive lines before parsing the NON-rendered source. Rendered-state YAML
# validity is asserted once, in the AC7 terraform-render leg — the single home for that property.
echo ""
echo "--- AC3: cloud-init.yml YAML round-trip (directives stripped) ---"
assert "cloud-init.yml (templatefile directives stripped) parses as valid YAML" \
  "grep -v '^%{' '$CLOUD_INIT' | python3 -c \"import sys,yaml; yaml.safe_load(sys.stdin)\""

# --- AC5: sudoers byte-parity between source file and cloud-init inline (#4144) ---
# The same Cmnd_Alias/Defaults/deploy lines live in three places:
#   (a) apps/web-platform/infra/deploy-inngest-bootstrap.sudoers
#   (b) apps/web-platform/infra/cloud-init.yml write_files inline (this file)
#   (c) apps/web-platform/infra/ci-deploy.sh exec path
# (a) and (b) MUST be byte-identical or fresh hosts drift from existing
# hosts on the next /etc/sudoers.d/ reload. (c) is checked by grep.
echo ""
echo "--- AC5: sudoers parity (deploy-inngest-bootstrap) ---"
SUDOERS_SRC="$SCRIPT_DIR/deploy-inngest-bootstrap.sudoers"
SUDOERS_CONTENT_ONLY=$(grep -vE '^\s*#|^\s*$' "$SUDOERS_SRC") || true
# Extract the inline sudoers body (#4665 fix). The prior version's two real
# defects: (1) it compared the raw inline block (WITH comments + blanks) against
# the source's content-only form (`grep -vE '^\s*#|^\s*$'` above) → never matched
# even though the alias content is byte-identical; (2) the non-empty assert
# value-embedded the block (`[[ -n '$VAR' ]]`), which the eval mishandles on
# special chars. Fix: pipe the extracted block through the SAME content-only
# filter, and assert by-name (`[[ -n "$VAR" ]]`) below. The added
# `^[[:space:]]*-[[:space:]]` exit (next write_files `- path:` item) is
# defense-in-depth — the existing `[a-z]+:` exit already stops at the entry's
# trailing `owner:`/`permissions:` keys.
CLOUD_INIT_SUDOERS=$(awk '
  /path: \/etc\/sudoers\.d\/deploy-inngest-bootstrap/ { found = 1; next }
  found && /^[[:space:]]+content:[[:space:]]*\|/      { in_body = 1; next }
  in_body && /^[[:space:]]*-[[:space:]]/              { exit }
  in_body && /^[[:space:]]+[a-z]+:/                   { exit }
  in_body { sub(/^      /, ""); print }
' "$CLOUD_INIT" | grep -vE '^\s*#|^\s*$')
assert "deploy-inngest-bootstrap.sudoers exists"         "[[ -s '$SUDOERS_SRC' ]]"
assert "cloud-init inline block is non-empty"            "[[ -n \"\$CLOUD_INIT_SUDOERS\" ]]"
assert "sudoers source and cloud-init inline match"      "[[ \"\$SUDOERS_CONTENT_ONLY\" == \"\$CLOUD_INIT_SUDOERS\" ]]"
assert "ci-deploy.sh invokes the sudoers-pinned path"    "grep -qE '/usr/bin/bash /tmp/inngest-extract/inngest-bootstrap.sh' '$SCRIPT_DIR/ci-deploy.sh'"

# --- #10045: KDENY_KERNEL_STREAM argv lockstep (plan Guard 1) -------------------------------
# sudo matches the resolved command PLUS argv literally, so four text surfaces must name the
# SAME byte string or the grant denies (fails closed — never widens): the Cmnd_Alias body in
# (a) the .sudoers source and (b) its comment-stripped cloud-init mirror, (c) the argv
# _canary_kdeny_read passes after `sudo -n` in ci-deploy.sh, and (d) the `runuser -u deploy --
# sudo -n …` execute probes in BOTH server.tf terraform_data bridges. The granted argv is
# pinned below, byte-exact, per the interface contract — pinning the literal (not just surface
# equality) also fails the all-surfaces-drift-together shape.
echo ""
echo "--- #10045: KDENY_KERNEL_STREAM argv lockstep ---"
CIDEPLOY="$SCRIPT_DIR/ci-deploy.sh"
SERVER_TF="$SCRIPT_DIR/server.tf"
KDENY_ARGV='/usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat'
# Alias body extraction: split the Cmnd_Alias line on its FIRST `=` only — the argv itself
# carries `=` inside `--since=-5min`, so `cut -d= -f2` would truncate mid-flag.
KDENY_ALIAS_SRC=$(sed -nE 's/^Cmnd_Alias KDENY_KERNEL_STREAM[[:space:]]*=[[:space:]]*//p' "$SUDOERS_SRC")
KDENY_ALIAS_CI=$(sed -nE 's/^Cmnd_Alias KDENY_KERNEL_STREAM[[:space:]]*=[[:space:]]*//p' <<<"$CLOUD_INIT_SUDOERS")
# Call-site extraction: everything after `sudo -n /usr/bin/journalctl ` up to a shell metachar,
# with the ` 2>&1` capture tail cut — the runuser probes are extracted the same way, from each
# `runuser -u deploy -- sudo -n …` line (one per terraform_data bridge).
KDENY_CALL_ARGV=$(grep -vE '^[[:space:]]*#' "$CIDEPLOY" | grep -oE 'sudo -n /usr/bin/journalctl [^|")]*' | sed -E 's/^sudo -n //; s/ *2>&1 *$//; s/ +$//' | sort -u || true)
KDENY_PROBE_ARGV=$(grep -vE '^[[:space:]]*#' "$SERVER_TF" | grep -oE 'runuser -u deploy -- sudo -n /usr/bin/journalctl [^"]*' | sed -E 's/^.*sudo -n //; s/ *>.*//; s/ +$//' | sort -u || true)
assert "KDENY_KERNEL_STREAM alias defined in the sudoers source" \
  "grep -qE '^Cmnd_Alias KDENY_KERNEL_STREAM = ' '$SUDOERS_SRC'"
assert "KDENY grant line is the ANCHORED whole line for deploy (no appended commands hide in the substring)" \
  "grep -qxF 'deploy ALL=(root) NOPASSWD: KDENY_KERNEL_STREAM' '$SUDOERS_SRC'"
assert "exactly ONE non-comment line in the sudoers source names journalctl at all — a direct grant, a space-less alias, an appended command, or an include directive cannot hide a wider argv" \
  "(( \$(grep -vE '^[[:space:]]*#|^[[:space:]]*$' '$SUDOERS_SRC' | grep -cF journalctl) == 1 ))"
assert "the sudoers source carries no include directive that could pull a grant from outside the file" \
  "! grep -qE '^[[:space:]]*[@#]include' '$SUDOERS_SRC'"
assert "the alias argv (first-= split) is identical across the sudoers source and the cloud-init inline copy, and is the pinned grant argv" \
  "[[ \"\$KDENY_ALIAS_SRC\" == \"\$KDENY_ARGV\" && \"\$KDENY_ALIAS_CI\" == \"\$KDENY_ARGV\" ]]"
assert "the cloud-init inline copy carries the ANCHORED grant line for deploy" \
  "grep -qxF 'deploy ALL=(root) NOPASSWD: KDENY_KERNEL_STREAM' <<<\"\$CLOUD_INIT_SUDOERS\""
assert "ci-deploy.sh attempts the privileged journal read exactly once, timeout-bounded outside sudo" \
  "(( \$(grep -cF 'timeout -k 1 3 sudo -n /usr/bin/journalctl' '$CIDEPLOY' || true) == 1 ))"
assert "the ci-deploy.sh call-site argv equals the pinned grant argv (alias<->caller lockstep)" \
  "[[ \"\$KDENY_CALL_ARGV\" == \"\$KDENY_ARGV\" ]]"
assert "both terraform_data bridges carry the runuser execute probe for the granted read" \
  "(( \$(grep -cF 'runuser -u deploy -- sudo -n /usr/bin/journalctl ' '$SERVER_TF' || true) == 2 ))"
assert "the execute-probe argv in server.tf is one identical string equal to the pinned grant argv" \
  "[[ \"\$KDENY_PROBE_ARGV\" == \"\$KDENY_ARGV\" ]]"
_COND_BEFORE=$TOTAL
if command -v visudo >/dev/null 2>&1; then
  assert "sudoers source parses via visudo -cf"          "visudo -cf '$SUDOERS_SRC' >/dev/null"
else
  echo "  SKIP: visudo not installed locally — CI will exercise the validation step"
fi
COND_ASSERTIONS=$(( COND_ASSERTIONS + TOTAL - _COND_BEFORE ))

# --- #6178 no-SSH web-host quiesce/enable grants (INNGEST_QUIESCE + INNGEST_ENABLE) ---
# The dedicated-host cutover 2.2 gap: operators have no SSH, so `op=quiesce-web`
# stop+disables the co-located web scheduler and `op=rollback` re-enables it, both via
# ci-deploy.sh handlers over the deploy webhook (mirrors INNGEST_RESTART #4538). Assert
# the two NEW verbs (disable via INNGEST_QUIESCE; enable via INNGEST_ENABLE) pin the EXACT
# fully-resolved /usr/bin/systemctl argv (no wildcards — sudo-rs safe) + NOPASSWD to deploy.
# `stop` reuses the pre-existing INNGEST_STOP (#5450) overlap; `start` (enable handler)
# reuses the pre-existing INNGEST_START (#5450) grant — no new start grant is added.
echo ""
echo "--- #6178 INNGEST_QUIESCE / INNGEST_ENABLE pinned grants ---"
assert "INNGEST_QUIESCE alias defined"                    "grep -qE '^Cmnd_Alias INNGEST_QUIESCE = ' '$SUDOERS_SRC'"
assert "INNGEST_QUIESCE pins exact stop argv (wildcard-free)"    "grep -qF '/usr/bin/systemctl stop inngest-server.service' '$SUDOERS_SRC'"
assert "INNGEST_QUIESCE pins exact disable argv (wildcard-free)" "grep -qF '/usr/bin/systemctl disable inngest-server.service' '$SUDOERS_SRC'"
assert "INNGEST_QUIESCE granted NOPASSWD to deploy"       "grep -qE '^deploy ALL=\\(root\\) NOPASSWD: INNGEST_QUIESCE\$' '$SUDOERS_SRC'"
assert "INNGEST_ENABLE alias pins exact enable argv"      "grep -qE '^Cmnd_Alias INNGEST_ENABLE = /usr/bin/systemctl enable inngest-server.service\$' '$SUDOERS_SRC'"
assert "INNGEST_ENABLE granted NOPASSWD to deploy"        "grep -qE '^deploy ALL=\\(root\\) NOPASSWD: INNGEST_ENABLE\$' '$SUDOERS_SRC'"
# sudo-rs rejects wildcards — the new alias lines must contain no literal '*'.
QE_LINES=$(grep -E '^Cmnd_Alias INNGEST_(QUIESCE|ENABLE) = ' "$SUDOERS_SRC" || true)
assert "new quiesce/enable alias argv are wildcard-free" "[[ -n \"\$QE_LINES\" ]] && ! grep -qF '*' <<<\"\$QE_LINES\""

# --- AC6: pin matches latest vinngest-v* git tag merged into HEAD (#4675 drift-guard) ---
# Durable mechanical replacement for the manual "bump the cloud-init pin on each
# bootstrap-image release" step — forgotten 10 consecutive times (v1.0.1…v1.1.10)
# before #4669. The pin MUST equal the semver-max `vinngest-v*` git tag MERGED
# INTO HEAD: that tag is the authoritative "a new soleur-inngest-bootstrap image
# was published" signal (build-inngest-bootstrap-image.yml publishes each tag once,
# dispatched from main; its `push: tags` trigger was removed in #9262). sort -V (semver), NOT lexicographic —
# plain `sort` ranks v1.1.9 above v1.1.10, the exact bug class that hid the drift.
# `--merged HEAD` (#8782): a tag cut on an unmerged branch is never a candidate,
# so it cannot turn main and every other PR red. The 3-line selector below is
# byte-identical to the bump writer's (ADR-232 §2) — test-bump-inngest-bootstrap-
# pin.sh's selector byte-equality rows fail on any one-sided edit.
echo ""
echo "--- AC6: pin drift-guard vs latest vinngest-v* tag merged into HEAD ---"
# `|| true`: under `set -euo pipefail` a zero-match grep exits 1 and pipefail
# would abort the whole script here (before AC6b + the results summary) if the
# image ref is ever renamed. Let the empty PIN fall through to a clean FAIL.
PIN=$(grep -oE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+' "$CLOUD_INIT" | sed -n '1p' | sed 's/.*://' || true)
# `--merged` fails OPEN on a shallow checkout (rc 0, tags below the graft simply
# vanish), so a lower-but-non-empty set would read as drift with the wrong cause.
# Refuse it first, exactly as the bump does. A subshell rather than `git -C`
# keeps this read out of the fixture-operand census (see the diagnostic below).
AC6_SHALLOW=$( (cd "$SCRIPT_DIR" && git rev-parse --is-shallow-repository) 2>/dev/null || true)
# The second fail-open shape: a missing mid-history object leaves --merged at
# rc 0 with a TRUNCATED set, reported only on stderr. Refuse it with the
# shallow case, as the bump's walk_err pre-walk does, so drift is never
# diagnosed from a partial set.
AC6_WALK_ERR=$( (cd "$SCRIPT_DIR" && git tag --merged HEAD --list 'vinngest-v*' 2>&1 >/dev/null) || true)
# git -C "$SCRIPT_DIR" (NOT `git rev-parse --show-toplevel`, which resolves to
# the bare-repo parent in a worktree). Any failure (no git, no tags, not a repo)
# collapses to an empty result → visible SKIP, never a false-green.
LATEST_TAG=$(git -C "$SCRIPT_DIR" tag --merged HEAD --list 'vinngest-v*' 2>/dev/null \
  | sed 's/^vinngest-//' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
  | sort -V | tail -1 || true)
_COND_BEFORE=$TOTAL
if [[ "$AC6_SHALLOW" != "false" || -n "$AC6_WALK_ERR" ]]; then
  if [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
    assert "vinngest-v* merged set readable in CI (history is not shallow or truncated)" "false"
    echo "        is-shallow-repository='${AC6_SHALLOW:-<empty>}': git tag --merged HEAD cannot see tags"
    echo "        below the graft — verify fetch-depth: 0 on deploy-script-tests in infra-validation.yml."
    [[ -z "$AC6_WALK_ERR" ]] \
      || echo "        walk stderr (unreadable history): $(tr '\n' ' ' <<<"$AC6_WALK_ERR" | cut -c1-200)"
  else
    echo "  SKIP: shallow or unreadable checkout (is-shallow-repository='${AC6_SHALLOW:-<empty>}');"
    echo "        drift comparison skipped (CI checks out full history via fetch-depth: 0)."
  fi
elif [[ -z "$LATEST_TAG" ]]; then
  if [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
    # In CI the deploy-script-tests checkout fetches tags (fetch-depth: 0 +
    # fetch-tags: true). An empty tag set in CI means that wiring regressed —
    # FAIL loudly rather than SKIP, so the guard can never silently disarm.
    assert "vinngest-v* tags merged into HEAD in CI (guard must not silently disarm)" "false"
    echo "        No vinngest-v* tags merged into HEAD in a CI checkout — verify fetch-tags: true"
    echo "        on deploy-script-tests in infra-validation.yml."
  else
    echo "  SKIP: no vinngest-v* git tag merged into HEAD (tagless checkout);"
    echo "        drift comparison skipped (CI fetches tags via fetch-tags: true)."
  fi
else
  assert "cloud-init pin ($PIN) matches latest vinngest-v* tag merged into HEAD ($LATEST_TAG)" \
    "[[ '$PIN' == '$LATEST_TAG' ]]"
  if [[ "$PIN" != "$LATEST_TAG" ]]; then
    echo "        DRIFT: cloud-init.yml pins $PIN but the latest tag merged into HEAD is $LATEST_TAG."
    # Three causes, three remedies (echo only — the assert above is the verdict).
    # (a) #8747: on a PR whose OWN commit carries the tag, --merged HEAD still
    #     sees it; the publish refuses it, the bump never selects it, and "bump to it" by hand
    #     would route around that gate. Judged against origin/main when the
    #     checkout has it, since HEAD would call that tag "merged".
    # (b) #8782: the pin sits ABOVE every merged tag — its tag is off main or
    #     deleted, and bumping DOWN would walk production back.
    # (c) otherwise, an ordinary missed bump.
    # A subshell rather than `git -C`: read-only, and it keeps this diagnostic
    # out of the fixture-operand census, whose verb list matches `merge-base`.
    anc_base=HEAD
    (cd "$SCRIPT_DIR" && git rev-parse -q --verify refs/remotes/origin/main >/dev/null 2>&1) \
      && anc_base=refs/remotes/origin/main
    if ! (cd "$SCRIPT_DIR" && git merge-base --is-ancestor "refs/tags/vinngest-$LATEST_TAG^{commit}" "$anc_base") 2>/dev/null; then
      echo "        #8747: vinngest-$LATEST_TAG is NOT on main (or its ancestry cannot be read) — do NOT"
      echo "        bump to it. Delete it (git push origin :refs/tags/vinngest-$LATEST_TAG) unless main"
      echo "        pins it, and tag a NEW version on main (runbook inngest-server.md, release step 1)."
    elif [[ "$(printf '%s\n%s\n' "$PIN" "$LATEST_TAG" | sort -V | tail -1)" != "$LATEST_TAG" ]]; then
      echo "        pin $PIN is ABOVE every vinngest-v* tag merged into HEAD — its tag is off main or"
      echo "        deleted; do NOT bump down to $LATEST_TAG (runbook inngest-server.md §Bootstrap-image release)."
    else
      echo "        Fix: bump every 'soleur-inngest-bootstrap:<tag>' ref in"
      echo "        apps/web-platform/infra/cloud-init.yml to $LATEST_TAG."
    fi
  fi

  # #6536: the DEDICATED host's pin was guarded by NOTHING. This guard read only
  # cloud-init.yml (the web host), so cloud-init-inngest.yml silently sat on v1.1.19
  # while the web host moved to v1.1.20 — and the two hosts extract inngest-bootstrap.sh
  # + vector.toml from whatever image THEIR OWN file pins.
  #
  # That gap is not cosmetic; it is how a fix reaches main and never reaches the host.
  # The dedicated host is delivered by `apply_target=inngest-host-replace`, whose
  # `terraform plan -replace=` force-replaces REGARDLESS of any user_data diff — so the
  # rebuild boots the pinned image whether or not the pin moved. #6539 measured v1.1.19
  # and v1.1.20 to contain NONE of the #6536 fix: dispatching the replace against a
  # stale pin would have rebuilt the dark host pre-fix, left the bug live, and spent the
  # zero-downtime window (free only while the host is dark, a cron outage after #6178
  # arms the flip). The guard above would have stayed green throughout — it was watching
  # the other file.
  #
  # Same authoritative signal (semver-max tag merged into HEAD), same failure text shape.
  # `|| true` mirrors the PIN extraction above: a rename must FAIL cleanly, not abort
  # the run under pipefail before the results summary.
  DED_CLOUD_INIT="$SCRIPT_DIR/cloud-init-inngest.yml"
  DED_PIN=$(grep -oE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+' "$DED_CLOUD_INIT" | sed -n '1p' | sed 's/.*://' || true)
  assert "dedicated-host cloud-init pin ($DED_PIN) matches latest vinngest-v* tag merged into HEAD ($LATEST_TAG)" \
    "[[ '$DED_PIN' == '$LATEST_TAG' ]]"
  if [[ "$DED_PIN" != "$LATEST_TAG" ]]; then
    echo "        DRIFT: cloud-init-inngest.yml pins $DED_PIN but the latest tag merged into HEAD is $LATEST_TAG."
    if [[ "$(printf '%s\n%s\n' "$DED_PIN" "$LATEST_TAG" | sort -V | tail -1)" != "$LATEST_TAG" ]]; then
      echo "        pin $DED_PIN is ABOVE every vinngest-v* tag merged into HEAD — its tag is off main or"
      echo "        deleted; do NOT bump down to $LATEST_TAG (runbook inngest-server.md §Bootstrap-image release)."
    else
      echo "        Fix: bump every 'soleur-inngest-bootstrap:<tag>' ref in"
      echo "        apps/web-platform/infra/cloud-init-inngest.yml to $LATEST_TAG (unless the web-host"
      echo "        diagnostic above names it off main)."
    fi
    echo "        This is the DEDICATED inngest host. Its replace is dispatch-only and"
    echo "        force-replaces regardless of user_data, so a stale pin here means the"
    echo "        rebuild boots a pre-fix image and the dispatch changes nothing (#6536)."
  fi
  AC6_RAN=$(( TOTAL - _COND_BEFORE ))
  assert "AC6 anti-vacuity: the tagged arm ran both pin checks (expected 2, ran $AC6_RAN)" \
    "(( AC6_RAN == 2 ))"
fi
COND_ASSERTIONS=$(( COND_ASSERTIONS + TOTAL - _COND_BEFORE ))

# --- AC6b: all pin refs present AND share one tag (catches a partial bump) ---
# #6122: the pin literal now appears in exactly 2 places — the IREF assignment (GHCR
# ref) and the ZIREF assignment (its zot equivalent, `$ZURL/jikig-ai/…:vX.Y.Z`); the
# create/inspect consumers follow "$IREF". Assert BOTH count==2 AND distinct==1: the
# count catches a partial bump (IREF bumped but ZIREF left stale → the fresh-boot zot
# pull would 404 a nonexistent tag), and distinct==1 catches a divergent value.
echo ""
echo "--- AC6b: pin-consistency (all soleur-inngest-bootstrap refs present + agree) ---"
PIN_REF_COUNT=$(grep -coE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+' "$CLOUD_INIT" || true)
DISTINCT_PINS=$(grep -oE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+' "$CLOUD_INIT" | sort -u | wc -l) || true
assert "both soleur-inngest-bootstrap pin refs (IREF + ZIREF) present and share one tag (found $PIN_REF_COUNT refs, $DISTINCT_PINS distinct)" \
  "(( PIN_REF_COUNT == 2 && DISTINCT_PINS == 1 ))"

# --- AC6c (#6780): CROSS-FILE pin consistency — AC6b's sibling binds to cloud-init.yml's
#     two refs only; the dedicated host's second ref pair (cloud-init-inngest.yml IREF +
#     ZIREF) was unguarded for agreement. A partial bump across the two files (web bumped,
#     dedicated left stale — or the reverse) red-lines nothing until this guard: count all
#     full `vX.Y.Z@sha256:<64hex>` refs across BOTH files — 4 expected (one IREF + one ZIREF
#     each) — and require ONE distinct tag+digest. Tag-only distinct would miss a same-tag
#     digest mismatch, so the tag@digest pair is compared whole.
echo ""
echo "--- AC6c: cross-file pin-consistency (all 4 bootstrap tag@digest refs across both cloud-init files agree) ---"
AC6C_REFS="$( { grep -ohE 'jikig-ai/soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+@sha256:[0-9a-f]{64}' \
    "$CLOUD_INIT" "$SCRIPT_DIR/cloud-init-inngest.yml" || true; } | sort -u)"
AC6C_TOTAL="$( { grep -oE 'jikig-ai/soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+@sha256:[0-9a-f]{64}' \
    "$CLOUD_INIT" "$SCRIPT_DIR/cloud-init-inngest.yml" || true; } | wc -l)"
AC6C_DISTINCT="$(printf '%s\n' "$AC6C_REFS" | grep -c . || true)"
assert "AC6c: all four tag+digest pin sites present (IREF+ZIREF in each cloud-init; found $AC6C_TOTAL)" \
  "(( AC6C_TOTAL == 4 ))"
assert "AC6c: one distinct tag@digest across both files (partial bump -> distinct 2; found $AC6C_DISTINCT)" \
  "(( AC6C_DISTINCT == 1 ))"
# --- AC6d: the scheduled published-digest reconciler's wiring (#4699) ---
# AC6 above asserts pin == semver-max tag NAME; it cannot see a tag's GHCR
# *content* move — a non-`mirror_only` workflow_dispatch re-publish of an
# existing tag (the designed CVE rebuild hatch) moves the tag's digest while
# "tag exists" stays true everywhere, and GuardA's own commentary names that
# residual. The scheduled reconciler —
# .github/workflows/scheduled-vinngest-digest-freshness.yml driving
# .github/scripts/vinngest-digest-freshness.sh — closes it: per merged tag,
# live `crane digest` vs the digest the pin history recorded. These are WIRING
# pins ("the check exists and is dispatched, the script carries the
# derivation + the selector"): the live resolution itself cannot run here —
# crane is not provisioned in this job (GuardA's commentary records why adding
# it would red every PR), so the behavioral half is
# .github/scripts/test/test-vinngest-digest-freshness.sh, which is
# merge-blocking via run-all.sh's `test-*.sh` glob while this suite stays
# advisory.
echo ""
echo "--- AC6d: scheduled published-digest reconciler — wiring pins (#4699) ---"
AC6D_WF="$SCRIPT_DIR/../../../.github/workflows/scheduled-vinngest-digest-freshness.yml"
AC6D_SH="$SCRIPT_DIR/../../../.github/scripts/vinngest-digest-freshness.sh"
assert "AC6d: the reconciler workflow is readable" "[[ -r '$AC6D_WF' ]]"
assert "AC6d: the workflow is scheduled AND dispatchable (a deleted schedule is a silent dead check)" \
  "grep -qE '^  schedule:' '$AC6D_WF' && grep -qF 'cron:' '$AC6D_WF' && grep -qF 'workflow_dispatch' '$AC6D_WF'"
assert "AC6d: the workflow invokes the comparator script" \
  "grep -qF 'vinngest-digest-freshness.sh' '$AC6D_WF'"
# The recorded digest is derived from git pin HISTORY — a shallow or tagless
# checkout silently empties it, so the fetch wiring is part of the contract.
assert "AC6d: the workflow checks out full history AND tags (fetch-depth: 0 + fetch-tags: true)" \
  "grep -qF 'fetch-depth: 0' '$AC6D_WF' && grep -qF 'fetch-tags: true' '$AC6D_WF'"
# crane reads GHCR through the docker login the bump job's recipe provisions;
# packages: read + docker/login-action are the auth the manifest HEADs need.
assert "AC6d: the workflow logs into GHCR with packages: read" \
  "grep -qF 'packages: read' '$AC6D_WF' && grep -qF 'docker/login-action' '$AC6D_WF'"
assert "AC6d: the comparator script is readable" "[[ -r '$AC6D_SH' ]]"
assert "AC6d: the script derives the recorded digest from git pin history (git log -G over the pin files)" \
  "grep -qE 'git .*log .*-G ' '$AC6D_SH' && grep -qF 'cloud-init' '$AC6D_SH'"
assert "AC6d: the script resolves the live digest through the crane seam" \
  "grep -qF 'VDF_CRANE' '$AC6D_SH' && grep -qE 'digest ' '$AC6D_SH'"

# Selector byte-equality, modulo the ONE intended delta: AC6 keeps `| tail -1`
# (semver-MAX only — the blind spot this whole check exists to close), the
# reconciler drops it so ALL merged tags are classified. Extract both blocks by
# structure (a `NAME=$(git -C ... tag --merged` START line that is a
# continuation — NOT a self-contained `|| true)` one-liner — through the line
# ending `|| true)`), normalize the variable name + dir operand, strip the
# tail -1 from the AC6 side, and require byte equality — a selector that
# re-imported the max-only truncation, or any other drift, differs here and
# reds. The variable names are deliberately NOT spelled below: the bump
# battery's `checker-one-write` pin counts LATEST_TAG writes in this file.
ac6d_slice() { # <file> — print the file's tag-selector block's lines
  awk '$0 ~ /^[A-Za-z_]+=\$\(git -C .*tag --merged HEAD --list/ && $0 !~ /\|\| true\)/ {on=1} on {print} on && /\|\| true\)[[:space:]]*$/ {exit}' "$1"
}
AC6D_SEL_A="$(ac6d_slice "${BASH_SOURCE[0]}" \
  | sed -e 's/^[A-Za-z_]*=/SEL=/' -e 's/"\$SCRIPT_DIR"/"$DIR"/' -e 's/ | tail -1//' -e 's/^[[:space:]]*//')"
AC6D_SEL_B="$(ac6d_slice "$AC6D_SH" \
  | sed -e 's/^[A-Za-z_]*=/SEL=/' -e 's/"\$REPO_DIR"/"$DIR"/' -e 's/^[[:space:]]*//')"
if [[ -n "$AC6D_SEL_A" && "$AC6D_SEL_A" == "$AC6D_SEL_B" ]]; then AC6D_SEL_EQ=1; else AC6D_SEL_EQ=0; fi
assert "AC6d: the reconciler's tag selector is AC6's selector MINUS the tail -1 (all merged tags, not semver-max only)" \
  "(( AC6D_SEL_EQ == 1 ))"

# --- AC7: web_colocate_inngest gate (#6178) — structural smoke ---
# The "Bootstrap Inngest server on first boot" runcmd item is wrapped in a col-0
# templatefile `%{ if web_colocate_inngest ~}` / `%{ endif ~}` directive pair so a
# freshly-created web host with the toggle false does NOT co-locate inngest.
echo ""
echo "--- AC7: web_colocate_inngest gate — structural ---"
VARS_TF="$SCRIPT_DIR/variables.tf"
assert "exactly one col-0 '%{ if web_colocate_inngest ~}' directive" \
  "(( \$(grep -cE '^%\{ if web_colocate_inngest ~\}$' '$CLOUD_INIT') == 1 ))"
# #6425 added a SECOND col-0 pair (web_tunnel_connector), so a global `endif == 1` count is
# no longer the invariant — BALANCE is. `%{ endif ~}` is anonymous, so per-block closure is
# pinned by locating this block's own endif relative to its if-line (below), not by counting.
assert "col-0 '%{ if ~}' / '%{ endif ~}' directives balance" \
  "(( \$(grep -cE '^%\{ if .+ ~\}$' '$CLOUD_INIT') == \$(grep -cE '^%\{ endif ~\}$' '$CLOUD_INIT') ))"
# #6425's connector gate — asserted here (not in the render block) so it still gates where
# terraform is absent. Column 0 is load-bearing: an indented directive leaves its leading
# spaces behind after the `~` trim and corrupts the runcmd: list.
assert "exactly one col-0 '%{ if web_tunnel_connector ~}' directive (#6425)" \
  "(( \$(grep -cE '^%\{ if web_tunnel_connector ~\}$' '$CLOUD_INIT') == 1 ))"
IF_LINE=$(grep -nE '^%\{ if web_colocate_inngest ~\}$' "$CLOUD_INIT" | head -1 | cut -d: -f1) || true
COMMENT_LINE=$(grep -nE 'Bootstrap Inngest server on first boot' "$CLOUD_INIT" | head -1 | cut -d: -f1) || true
# The first endif AT OR AFTER this block's if — `head -1` of the file would since #6425 return
# the web_tunnel_connector pair's endif (which sits earlier) and false-FAIL the ordering assert.
ENDIF_LINE=$(awk -v s="$IF_LINE" 'NR > s && /^%\{ endif ~\}$/ { print NR; exit }' "$CLOUD_INIT")
TRAP_DISARM_LINE=$(grep -nE 'disarm, else the composite trap' "$CLOUD_INIT" | head -1 | cut -d: -f1) || true
assert "if-directive precedes the bootstrap comment"        "(( IF_LINE < COMMENT_LINE ))"
assert "endif-directive follows the block's trap disarm"    "(( ENDIF_LINE > TRAP_DISARM_LINE ))"
# `type = bool` is LOAD-BEARING: Terraform's `%{ if }` directive HCL-bool-converts its
# operand — the canonical string "false" coerces to boolean false (the rollback route
# TF_VAR_web_colocate_inngest="false"), and a non-bool string fails CLOSED at plan time
# ("condition must be of type bool"). `type = bool` pins the variable-boundary contract;
# the render leg's "false" (string) case exercises the coercion end-to-end.
assert "web_colocate_inngest declared type = bool (load-bearing string→bool coercion)" \
  "[ \"\$(awk '/variable \"web_colocate_inngest\"/,/^}/' '$VARS_TF' | grep -cE 'type[[:space:]]*=[[:space:]]*bool' || true)\" -gt 0 ]"

# --- AC7: web_colocate_inngest gate — terraform render authority ---
# The single behavioral authority for the gate's effect. A real `terraform templatefile`
# render is the ONLY thing that exercises the load-bearing `~}` whitespace-strip; the
# rendered-YAML validity property also lives here (not duplicated in AC3). SKIP locally
# when terraform is absent — CI's deploy-script-tests job supplies it via setup-terraform.
echo ""
echo "--- AC7: web_colocate_inngest gate — terraform render authority ---"
# ENVIRONMENT-CONDITIONAL BLOCK (see the COND_ASSERTIONS contract near the top of this file).
_COND_BEFORE=$TOTAL
TF_AVAILABLE=0
if command -v terraform >/dev/null 2>&1; then
  TF_AVAILABLE=1
  RENDER_SCRATCH=$(mktemp -d)
  # Render the web cloud-init into $2. $1 = web_colocate_inngest; $3 = web_tunnel_connector
  # (defaults true = web-2, the connector host, so AC7's call sites stay two-arg).
  # All map vars are placeholders EXCEPT the toggles; keep in sync with server.tf's
  # templatefile map — a new map var breaks this render (the intended tripwire).
  # stderr is NOT swallowed: a render error must surface, not present as an empty file
  # whose assertions fail with a misleading "OMITS" pass (#6425).
  render_ci() {
    local colocate="$1" out="$2" connector="${3:-true}"
    printf 'templatefile("%s", { image_name="i", fail2ban_sshd_local_b64="x", host_scripts_content_hash="h", tunnel_token="TT_SENTINEL_6425", webhook_deploy_secret="w", doppler_token="d", sentry_dsn="s", resend_api_key="r", ci_ssh_public_key_openssh="k", workspaces_volume_id="v", workspaces_luks_fresh_boot_token="lt", registry_endpoint="reg", web_colocate_inngest=%s, web_tunnel_connector=%s, host_name="soleur-web-platform", private_ip="10.0.1.10", web_probes_token="t", expected_ip="10.0.1.10", web_host_key="hk", zot_probe_repo="zr", betterstack_ingest_url="bs", soleur_doppler_token_env_b64="RE9QUExFUl9UT0tFTj1k", zot_pull_user="zp", zot_pull_token="zt" })\n' \
      "$CLOUD_INIT" "$colocate" "$connector" | terraform -chdir="$RENDER_SCRATCH" console > "$out"
    # A truncated/empty render makes every `! grep` assertion pass vacuously.
    [[ -s "$out" ]] || { echo "  FATAL: render produced no output (colocate=$colocate connector=$connector)"; return 1; }
  }
  # yaml.safe_load a rendered doc, stripping terraform console's `<<EOT … EOT` heredoc wrapper.
  render_yaml_ok() {
    python3 - "$1" <<'PY'
import sys, yaml
L = open(sys.argv[1]).read().splitlines()
body = "\n".join(L[1:-1]) if (L and L[0].lstrip().startswith("<<")) else "\n".join(L)
yaml.safe_load(body)
PY
  }
  # --- #6446: the raw-source step is KEPT, and must stay directive-stripped ---
  # An earlier draft of this PR DELETED infra-validation.yml's raw-source step and guarded
  # its absence. #6426 landed on main mid-pipeline with a different fix for the same issue:
  # keep the step, strip the col-0 `%{` directive lines, validate the remainder. The two are
  # complementary, not competing, so both are kept (operator call) — main's step catches
  # schema errors in the non-gate body WITHOUT needing terraform; the rendered check below
  # catches what it structurally cannot see.
  #
  # So the invariant flipped: the guard is no longer "the step is gone" but "the step never
  # points at the UNSTRIPPED template again". Anchored on `-c <path>` so the workflow's own
  # explanatory comment (which names the old broken form) cannot satisfy it.
  INFRA_VALIDATION_WF="$SCRIPT_DIR/../../../.github/workflows/infra-validation.yml"
  assert "infra-validation.yml schema-checks the STRIPPED render, never the raw template (#6446/#6426)" \
    "! grep -qE '^[[:space:]]*cloud-init schema -c cloud-init\.yml[[:space:]]*$' '$INFRA_VALIDATION_WF'"
  # The POSITIVE half asserts schema coverage EXISTS. It is a two-item ALLOWLIST, NOT a general
  # "any mechanism" check — a workflow-text grep structurally cannot verify that a script it
  # merely CALLS performs the check, so an allowlist is the honest ceiling. It accepts main's
  # stripped step or a line-leading `bash …validate-infra-templates.sh` (#6458's current path).
  # A third mechanism, or #6458 renaming its script, reds this and must be added here.
  # Pinning `-c /tmp/cloud-init.stripped.yml` ALONE would pin main's *implementation* (a
  # temp-file path) and red #6458 for a deliberate UPGRADE of the coverage this guard protects.
  # A drift guard must fail on SILENT LOSS of coverage, never on an upgrade of it.
  #
  # Anchored on a line-leading command: prose cannot produce one, and BOTH workflows name these
  # tokens in explanatory comments (the instance-4 trap in 2026-07-15-narrowing-is-not-anchoring…
  # — a bare substring here would be vacuous). `[^-]` after `bash ` rejects lint-only decoys:
  # `bash -n <script>` syntax-checks and validates nothing.
  assert "infra-validation.yml still schema-checks a NON-raw cloud-init source (#6426 stripped | #6458 rendered)" \
    "grep -qE '^[[:space:]]*(cloud-init schema -c /tmp/cloud-init\.stripped\.yml|bash [^-].*validate-infra-templates\.sh)' '$INFRA_VALIDATION_WF'"
  # The second alternate is SELF-VALIDATING: naming the script is not evidence it schema-checks.
  # Without this, swapping the stripped step for a `bash …validate-infra-templates.sh` line
  # greens the guard while coverage is GONE (the script does not exist on this branch) — a
  # silent loss, the exact thing the contract above forbids. `bash <missing>` would red the
  # `validate` matrix job, but that job's check name is dynamic and cannot be a required
  # context — the "red for days, nobody blocked" pathology this guard backstops (see #6473).
  # Conditional, so it costs nothing until #6458 lands.
  VALIDATE_TEMPLATES_SH="$SCRIPT_DIR/../../../.github/scripts/validate-infra-templates.sh"
  if grep -qE '^[[:space:]]*bash [^-].*validate-infra-templates\.sh' "$INFRA_VALIDATION_WF"; then
    assert "validate-infra-templates.sh exists and actually runs cloud-init schema (#6458)" \
      "[[ -x '$VALIDATE_TEMPLATES_SH' ]] && grep -q 'cloud-init schema' '$VALIDATE_TEMPLATES_SH'"
  fi

  # --- #6446: cloud-init schema on the RENDERED doc ---
  # infra-validation.yml used to run `cloud-init schema -c cloud-init.yml` against the RAW
  # templatefile() source. That is structurally incapable: the file is a Terraform template,
  # not YAML. It survived for years only because `${...}` interpolations sit inside values and
  # parse as ordinary scalars — false-green. The first column-0 `%{ if ... ~}` directive turned
  # it false-RED (`%` is YAML's reserved directive indicator, so the parser aborts before
  # cloud-init ever sees the doc), and it stayed red on every infra PR because `validate` is
  # not a required check. This leg already holds the only real render, so the check belongs
  # here — the schema is a property of the RENDERED state, which is what boots a host.
  # Deleting the raw-source step without this would drop the coverage entirely.
  cloud_init_schema_ok() {
    local stripped="$1.schema.yml"
    # Same heredoc-strip as render_yaml_ok — terraform console wraps output in `<<EOT … EOT`.
    python3 - "$1" "$stripped" <<'PY'
import sys
L = open(sys.argv[1]).read().splitlines()
body = "\n".join(L[1:-1]) if (L and L[0].lstrip().startswith("<<")) else "\n".join(L)
open(sys.argv[2], "w").write(body + "\n")
PY
    # Warnings (e.g. no datasource) are expected; only a non-zero exit is a failure.
    cloud-init schema -c "$stripped"
  }
  # Resolve availability ONCE and SKIP visibly — never fold the absence into a passing
  # assert, which would read as coverage that never ran (the #6446 failure mode itself).
  HAVE_CLOUD_INIT=0
  if command -v cloud-init >/dev/null 2>&1; then
    HAVE_CLOUD_INIT=1
  elif [[ -n "${CI:-}" || -n "${GITHUB_ACTIONS:-}" ]]; then
    # In CI the binary is installed by deploy-script-tests, so its absence means that
    # wiring regressed — FAIL loudly rather than SKIP. A bare SKIP false-greens here:
    # proven by masking cloud-init off PATH with CI=true, which exited 0 ("50/50 passed,
    # OK") with the 3 schema asserts silently gone. "Visible in a green advisory job's
    # log" is not visible. That is #6446's own failure mode — coverage that isn't there —
    # reintroduced with a longer fuse, so this arm IS the drift guard for the install step.
    # Mirrors the AC6 tag-reachability precedent above.
    assert "cloud-init installed in CI (rendered-schema guard must not silently disarm)" "false"
    echo "        cloud-init absent in a CI run — verify the 'Install cloud-init' step on"
    echo "        deploy-script-tests in .github/workflows/infra-validation.yml."
  else
    echo "  SKIP: cloud-init not installed locally (rendered-schema checks skipped — CI installs it and FAILs if absent)"
  fi

  # false (bool) and "false" (string, the rollback route) must BOTH gate off.
  for CASE in 'false' '"false"'; do
    OUT="$RENDER_SCRATCH/render.txt"
    render_ci "$CASE" "$OUT"
    assert "render web_colocate_inngest=$CASE OMITS soleur-inngest-bootstrap image pull" \
      "! grep -qF 'soleur-inngest-bootstrap' '$OUT'"
    assert "render web_colocate_inngest=$CASE OMITS the inngest-bootstrap.sh invocation" \
      "! grep -qF 'EXTRACT_DIR/inngest-bootstrap.sh' '$OUT'"
    assert "render web_colocate_inngest=$CASE RETAINS --name soleur-web-platform (app bring-up)" \
      "grep -qF 'name soleur-web-platform' '$OUT'"
    assert "render web_colocate_inngest=$CASE RETAINS INNGEST_BASE_URL" \
      "grep -qF 'INNGEST_BASE_URL' '$OUT'"
    # Retention token = the poweroff item's UNIQUE fail-closed action string (cloud-init.yml
    # ~:710), NOT the bare 'soleur-hostscripts.ok' (which also appears in pre-gate comments
    # :440/:527 and would match regardless of endif placement — user-impact-review hardening
    # against a vacuous retention assertion).
    assert "render web_colocate_inngest=$CASE RETAINS fail-closed 'refusing to start app' poweroff gate" \
      "grep -qF 'refusing to start app' '$OUT'"
    # #6396: the Vector shipper is DECOUPLED from web_colocate_inngest — a fresh ungated web host
    # installs Vector via the end-of-chain soleur-vector-install runcmd (baked in
    # soleur-host-bootstrap.sh), NOT the gated inngest path. This RETAINS on the gated-OFF render.
    assert "render web_colocate_inngest=$CASE RETAINS ungated 'soleur-vector-install' (#6396)" \
      "grep -qF 'soleur-vector-install' '$OUT'"
    assert "render web_colocate_inngest=$CASE is valid YAML" "render_yaml_ok '$OUT'"
    # #6446: YAML-parseable is necessary but NOT sufficient — a doc can safe_load and
    # still be rejected by cloud-init's own schema (a malformed write_files entry, a
    # bad runcmd shape). This is the check infra-validation.yml was structurally unable
    # to perform against the raw template.
    if (( HAVE_CLOUD_INIT )); then
      assert "render web_colocate_inngest=$CASE passes cloud-init schema" \
        "cloud_init_schema_ok '$OUT'"
    fi
  done
  # true (bool) keeps the co-located bootstrap.
  TRUE_OUT="$RENDER_SCRATCH/render-true.txt"
  render_ci true "$TRUE_OUT"
  assert "render web_colocate_inngest=true INCLUDES soleur-inngest-bootstrap image pull" \
    "grep -qF 'soleur-inngest-bootstrap' '$TRUE_OUT'"
  assert "render web_colocate_inngest=true INCLUDES the inngest-bootstrap.sh invocation" \
    "grep -qF 'EXTRACT_DIR/inngest-bootstrap.sh' '$TRUE_OUT'"
  assert "render web_colocate_inngest=true is valid YAML" "render_yaml_ok '$TRUE_OUT'"
  if (( HAVE_CLOUD_INIT )); then
    assert "render web_colocate_inngest=true passes cloud-init schema" \
      "cloud_init_schema_ok '$TRUE_OUT'"
  fi

  # --- AC5 (#6425): web_tunnel_connector gate — terraform render authority ---
  # ONE connector per tunnel is the invariant (ADR-114 I1/I2). Cloudflare binds ingress
  # to a TUNNEL and then picks a connector per edge colo, so a second cloudflared replica
  # makes every `localhost:` / `ssh.` ingress mean "whichever replica answered" rather than
  # "this host". Gating registration to the designated ingress host makes it deterministic
  # BY CONSTRUCTION — this render is the only authority that exercises the `~}` trim.
  echo ""
  echo "--- AC5: web_tunnel_connector gate — terraform render authority (#6425) ---"
  CONN_ON="$RENDER_SCRATCH/render-conn-on.txt"
  render_ci false "$CONN_ON" true
  assert "render web_tunnel_connector=true INCLUDES the cloudflared service install" \
    "grep -qF 'cloudflared service install' '$CONN_ON'"
  assert "render web_tunnel_connector=true INCLUDES the tunnel token" \
    "grep -qF 'TT_SENTINEL_6425' '$CONN_ON'"
  assert "render web_tunnel_connector=true INCLUDES the cloudflared readiness poll" \
    "grep -qF 'soleur-wait-ready service cloudflared' '$CONN_ON'"
  assert "render web_tunnel_connector=true is valid YAML" "render_yaml_ok '$CONN_ON'"
  # #6441 (ADR-114 I1): the first-boot NIC gate. THIS is the only place the "inside the
  # `%{ if }` block" property is checkable — a raw-source grep passes identically if the line
  # lands OUTSIDE the directive pair, which would run a NIC wait on a future non-connector
  # host (waiting out the full budget on an address it will never hold, then emitting a
  # spurious private_nic_timeout). The sibling nic-wait-gate.test.sh owns the helper's
  # BEHAVIOUR; the gating is owned here, where the render actually happens.
  assert "render web_tunnel_connector=true INCLUDES the NIC wait with the interpolated IP" \
    "grep -qF 'soleur-wait-nic 10.0.1.10' '$CONN_ON'"
  # Adjacency, not mere presence: the wait must sit IMMEDIATELY before the install so its
  # budget is SEQUENTIAL with the downstream cloudflared_ready gate rather than nested inside
  # it. A wait that drifts below the install would spend cloudflared_ready's ~60 s budget and
  # detonate that gate's pre-existing `|| exit 1` — the CF-5 abort this gate exists to prevent.
  NIC_IDX=$(grep -nF 'soleur-wait-nic 10.0.1.10' "$CONN_ON" | sed -n '1p' | cut -d: -f1 || true)
  INS_IDX=$(grep -nF 'cloudflared service install' "$CONN_ON" | sed -n '1p' | cut -d: -f1 || true)
  assert "rendered NIC wait immediately precedes cloudflared service install" \
    "[[ -n '$NIC_IDX' && -n '$INS_IDX' && \$(( INS_IDX - NIC_IDX )) -eq 1 ]]"

  CONN_OFF="$RENDER_SCRATCH/render-conn-off.txt"
  render_ci false "$CONN_OFF" false
  assert "render web_tunnel_connector=false OMITS the cloudflared service install" \
    "! grep -qF 'cloudflared service install' '$CONN_OFF'"
  # The security half of the gate: a de-pooled host's rendered user_data must not carry
  # the live tunnel token at all (user_data is readable from the host's own metadata service).
  assert "render web_tunnel_connector=false OMITS the tunnel token entirely" \
    "! grep -qF 'TT_SENTINEL_6425' '$CONN_OFF'"
  assert "render web_tunnel_connector=false OMITS the cloudflared readiness poll" \
    "! grep -qF 'soleur-wait-ready service cloudflared' '$CONN_OFF'"
  # A non-connector host must not run the NIC wait at all: it never registers a connector, so
  # the gate has nothing to gate, and on a host that legitimately holds no private IP it would
  # burn the full budget and emit a false private_nic_timeout.
  assert "render web_tunnel_connector=false OMITS the NIC wait entirely (#6441)" \
    "! grep -qF 'soleur-wait-nic' '$CONN_OFF'"
  # The binary install stays UNGATED — only tunnel REGISTRATION is gated, so a de-pooled host
  # keeps the binary and stays promotable without an image change. The install is the pinned
  # .deb + sha256 fail-closed arm (eMudhra advisory: an unpinned apt install can resurrect a
  # below-floor binary on the next host birth), so BOTH its tokens must survive the render.
  assert "render web_tunnel_connector=false RETAINS the ungated pinned cloudflared .deb install" \
    "grep -qF 'cloudflared-linux-amd64.deb' '$CONN_OFF'"
  assert "render web_tunnel_connector=false RETAINS the cloudflared checksum fail-closed guard" \
    "grep -qF 'soleur-boot-emit cloudflared_checksum fatal' '$CONN_OFF'"
  assert "render web_tunnel_connector=false carries NO unpinned 'apt-get install -y cloudflared' (eMudhra)" \
    "! grep -qF 'apt-get install -y cloudflared' '$CONN_OFF'"
  # RETENTION TOKENS BELOW THE endif — the assertions above cannot constrain the gate's LOWER
  # boundary, because the .deb-install token sits ABOVE the `%{ if }`. Without these, moving the
  # `%{ endif ~}` DOWN swallows the webhook install + its fail-closed :9000 poll and every
  # assertion here still passes — a de-pooled host would boot permanently undeployable and
  # would not even fail closed (the poll it needs to fail on is inside the swallowed region).
  # AC7 gets this for free (all four of its retention tokens sit below its endif); this gate's
  # geometry does not, so the lower boundary must be pinned explicitly.
  assert "render web_tunnel_connector=false RETAINS the webhook install (gate must not over-reach)" \
    "grep -qF 'webhook-linux-amd64.tar.gz' '$CONN_OFF'"
  assert "render web_tunnel_connector=false RETAINS the webhook checksum fail-closed guard" \
    "grep -qF 'soleur-boot-emit webhook_checksum fatal' '$CONN_OFF'"
  # Column-0 hazard: an indented `%{ if ~}` leaves its leading spaces after the `~` trim and
  # corrupts runcmd: list indentation. safe_load is what catches it.
  assert "render web_tunnel_connector=false is valid YAML (column-0 directive hazard)" \
    "render_yaml_ok '$CONN_OFF'"
  # The render cannot see WHICH host maps to which toggle value — and that mapping is the
  # risk that darkens the connector host (AC5's inverted-predicate catastrophe). Pin it at
  # the source: the connector lives on web-2, the replaceable cattle standby — web-1 is
  # LUKS-pinned and `web-host-replace` refuses it, so it can never carry a binary fix. Since
  # #9421 Part 2a the predicate is the keyed tunnel_connector field (exactly one, validated).
  assert "server.tf reads the connector predicate from the keyed tunnel_connector field" \
    "grep -qE '^[[:space:]]*web_tunnel_connector[[:space:]]*=[[:space:]]*each\.value\.tunnel_connector[[:space:]]*\$' '$SCRIPT_DIR/server.tf'"
  assert "var.web_hosts gives the connector to web-2" \
    "grep -qE '^[[:space:]]*\"web-2\"[[:space:]]*=[[:space:]]*\{.*tunnel_connector[[:space:]]*=[[:space:]]*true' '$SCRIPT_DIR/variables.tf'"

  rm -rf "$RENDER_SCRATCH"
else
  echo "  SKIP: terraform not installed (render authority skipped — CI deploy-script-tests provides it via setup-terraform)"
fi

COND_ASSERTIONS=$(( COND_ASSERTIONS + TOTAL - _COND_BEFORE ))

echo ""
echo "--- The cosign correction comment must itself be true (#6617 / plan CF-2) ---"
# This PR exists because a false comment ("the cold-boot OCI pull is signature-verified")
# propagated into a plan and then into an acceptance criterion. The correction that replaced
# it introduced a NEW false claim in the same breath — that real verification exists in
# `cloud-init-registry.yml` — so the correction needs the same guard the original lacked.
#
# Ground truth: cloud-init-registry.yml contains ZERO cosign INVOCATIONS. Every `cosign`
# occurrence in it is a comment about zot's `sha256-*` tag RETENTION policy, i.e. keeping the
# signature tags around so ci-deploy.sh's verify can fetch them. Retaining a signature is not
# verifying one.
INNGEST_CI_YML="$SCRIPT_DIR/cloud-init-inngest.yml"
REGISTRY_CI_YML="$SCRIPT_DIR/cloud-init-registry.yml"
# Strip comments (full-line and trailing) before looking for an invocation, so the file's own
# prose about cosign cannot satisfy this (cq-assert-anchor-not-bare-token).
REGISTRY_COSIGN_CODE="$(sed -E 's/#.*$//' "$REGISTRY_CI_YML" | grep -c 'cosign' || true)"
assert "cloud-init-registry.yml runs cosign ZERO times (every occurrence is a retention comment)" \
  "[[ '$REGISTRY_COSIGN_CODE' -eq 0 ]]"
assert "cloud-init-registry.yml's cosign mentions are about sha256-* signature-tag retention" \
  "grep -qE '^[[:space:]]*#.*sha256-\*' '$REGISTRY_CI_YML'"
# The claim under guard. The sentence WRAPS across comment lines, so a line-based grep
# matches nothing and passes vacuously against the false text — measured. Flatten the comment
# prose to one line first, then assert on the joined sentence.
# `|| true` INSIDE the substitution, mirroring the convention AC6's PIN extraction already
# uses. Without it a zero-match grep exits 1, pipefail promotes the pipeline, the assignment
# fails and `set -e` kills the WHOLE script here — before the anti-vacuity accounting below and
# before the results summary, so the run exits 1 having printed no `=== Results ===` line and
# no failing assertion at all. Measured while mutation-proving Guard 1: pointing this file at
# an empty source produced exactly that silent abort, which is strictly worse than a named
# FAIL because it destroys the diagnosis rather than reporting it.
INNGEST_CI_PROSE="$(grep -E '^[[:space:]]*#' "$INNGEST_CI_YML" | sed -E 's/^[[:space:]]*#[[:space:]]?//' | tr '\n' ' ' | tr -s ' ' || true)"
assert "harness non-vacuity: the flattened prose carries the cosign correction sentence at all" \
  "grep -qF 'verification exists only in' <<<\"\$INNGEST_CI_PROSE\""
# Asserted on the false CONJUNCTION rather than on proximity: the corrected sentence still
# names cloud-init-registry.yml (to say what it actually does), so a distance-based regex
# would fire on the fix too. Listing it as a second place verification "exists" — "... and
# cloud-init-registry.yml" — is precisely the error.
assert "the cosign correction does NOT list cloud-init-registry.yml as a verification site" \
  "! grep -qF 'and cloud-init-registry.yml' <<<\"\$INNGEST_CI_PROSE\""
assert "the cosign correction names ci-deploy.sh as the sole real verification path" \
  "grep -qF 'verification exists only in ci-deploy.sh' <<<\"\$INNGEST_CI_PROSE\""
assert "the cosign correction states registry's role is RETAINING the sha256-* tags verify depends on" \
  "grep -qF 'cloud-init-registry.yml only retains the sha256-* signature tags' <<<\"\$INNGEST_CI_PROSE\""

# =========================================================================================
# GUARD 1 (#7462) — zot-primary bootstrap pull arm on the DEDICATED inngest host
# =========================================================================================
# PROPERTY. The dedicated inngest host resolves its bootstrap image from zot and from zot ONLY
# (#8036 item 1d / ADR-096 5.3b-i: the GHCR read leg is gone, because the read PAT it presented
# is revoked and no GHCR arm could succeed); every registry outcome is reported off-box; and a
# zot miss ENDS THE ATTEMPT (#8562: the provision unit then retries; before the unit it ended the
# boot) and pages as `inngest_pull_fatal` rather than falling through to a second registry that
# does not exist.
#
# ASSEMBLY. The chokepoint is the single ref-resolution region: `IREF=` (the digest-pin
# CARRIER, never pulled — the bump bot and the AC6 drift guard read it), `ZIREF=`, the one
# `docker pull "$ZIREF"`, and `IREF="$ZIREF"` on a hit. Every consumer of the image ref
# DOWNSTREAM of that point must read the resolved value rather than re-derive it: the extract
# container, the /etc/default record and `docker inspect "$IREF"` (which sources
# INNGEST_CLI_VERSION/SHA256 from the image env). A second consumer re-deriving the GHCR literal
# is precisely how a "zot-only" change ships while still reading from GHCR.
#
# WHY THE COUNT AND THE SET ARE BOTH ASSERTED. `GHCR_LITERAL_COUNT == 1` is blind to a rename
# (a consumer switched from "$IREF" to "$SOMETHING_ELSE" keeps the count at 1), so the
# per-consumer greps assert the SET. Neither alone is sufficient.
#
# WHAT IS NOT HERE. Order and LIFETIME of the miss arm (fatal emit, then a non-zero exit that
# ends the attempt, with no later pull/create) are asserted by EXECUTING the rendered script
# under stubs — Guard 4 below, and the whole-script Tier A of
# cloud-init-inngest-provision-unit.test.sh. A grep cannot see that an `exit` sits inside a subshell.
#
# ALL GREPS RUN OVER A COMMENT-STRIPPED COPY. This file's prose names `ghcr.io/jikig-ai/
# soleur-inngest-bootstrap`, `insecure-registries` and every stage literal below, so a
# body-grep over the raw source is satisfied by the explanation of the thing rather than the
# thing (cq-assert-anchor-not-bare-token). Line numbers survive the strip (`sed s/#.*$//`
# rewrites lines in place, never deletes them), so the ORDERING assertions below are computed
# against real file offsets.
echo ""
ZG_TOTAL_BEFORE="$TOTAL"
echo "--- Guard 1 (#7462): zot-primary bootstrap pull arm (dedicated host) ---"

DED_CODE_FILE="$(mktemp -t inngest-ci-code-XXXXXX.yml)"
DED_BLOCK_FILE="$(mktemp -t inngest-ci-block-XXXXXX.sh)"
# The existing EXIT trap already removes SNIPPET_FILE; extend it rather than replace it.
# `_soleur_scratch_cleanup` rides every arm of this growing chain — an arm left
# unspliced would leak the whole session root on a mid-chain failure exit.
trap 'rm -f "$SNIPPET_FILE" "$DED_CODE_FILE" "$DED_BLOCK_FILE"; _soleur_scratch_cleanup || true' EXIT
sed -E 's/^[[:space:]]*#.*$//' "$INNGEST_CI_YML" > "$DED_CODE_FILE"

# The bootstrap block, isolated. #8562 MOVED it out of runcmd into the write_files script that
# soleur-inngest-provision.service executes (/usr/local/bin/soleur-inngest-provision), so it is
# sliced from that entry's `content: |` body: from its `- path:` line to the next write_files
# entry. Used for the anti-vacuity floor and the Guard 1b arm split; every other assertion runs
# against the whole comment-stripped file. The docker-daemon allowlist still lives in an earlier
# runcmd item (it must precede the unit being armed).
awk '
  /^  - path: \/usr\/local\/bin\/soleur-inngest-provision$/ { in_block = 1; next }
  in_block && /^  - path: / { exit }
  in_block && /^[^[:space:]]/ { exit }
  in_block && /^    (owner|permissions):/ { next }
  in_block { print }
' "$INNGEST_CI_YML" > "$DED_BLOCK_FILE"

# --- Row 6 (anti-vacuity): the guard must be unable to certify zero input -----------------
# A guard whose extraction silently yields nothing reports a clean PASS on every assertion
# below (`grep -q` over an empty file is simply false, and a `! grep -q` NEGATIVE passes).
# So the input is accounted for explicitly, and the floor is a LINE COUNT rather than
# `-s`: a one-line extract is non-empty and still proves nothing.
ZG_FILES_CHECKED=0
for _zf in "$INNGEST_CI_YML" "$DED_CODE_FILE" "$DED_BLOCK_FILE"; do
  [[ -s "$_zf" ]] && ZG_FILES_CHECKED=$((ZG_FILES_CHECKED + 1))
done
ZG_BLOCK_LINES=$(wc -l < "$DED_BLOCK_FILE")
assert "Row6 anti-vacuity: the guard examined all 3 of its inputs (a guard over zero files certifies nothing)" \
  "(( ZG_FILES_CHECKED == 3 ))"
assert "Row6 anti-vacuity: the bootstrap block extraction is substantive (>=40 lines, found $ZG_BLOCK_LINES)" \
  "(( ZG_BLOCK_LINES >= 40 ))"
assert "Row6 anti-vacuity: the comment strip preserved line numbering (code file line count == source line count)" \
  "(( \$(wc -l < '$DED_CODE_FILE') == \$(wc -l < '$INNGEST_CI_YML') ))"

# --- Offsets the ordering rows are computed from ------------------------------------------
# `|| true` on every extraction: under `set -euo pipefail` a zero-match grep would abort the
# whole script here, before the results summary. Let an empty offset fall through to a
# clean FAIL (the same convention AC6 above already uses for PIN).
zg_line() { grep -nE "$1" "$DED_CODE_FILE" | sed -n '1p' | cut -d: -f1 || true; }
L_IREF_SEED=$(zg_line '^[[:space:]]*IREF=ghcr\.io/jikig-ai/soleur-inngest-bootstrap:')
L_ZLOGIN=$(zg_line 'docker login "\$ZOT_EP"')
L_ZPULL=$(zg_line 'docker pull "\$ZIREF"')
L_ZIREF=$(zg_line '^[[:space:]]*ZIREF=')
L_PREZOT=$(zg_line 'inngest-boot-phone-home\.sh pre-zot-pull')
L_RECORD=$(zg_line "INNGEST_BOOTSTRAP_IMAGE=%s")
L_DAEMON=$(zg_line 'insecure-registries')
# Anchored on the RESTART ITSELF, not on the runcmd-item form it happened to have. The restart
# was a bare `- systemctl restart docker` item until it was wrapped to report its own failure
# (it had no off-box channel: `cloud-init` is not in vector.toml's Source-4 allowlist and Vector
# ships inside the image this boot has not pulled). A `^\s*- ` anchor pinned the YAML shape
# rather than the command, so making the restart OBSERVABLE reddened the guard — the anchor
# tracked the wrong thing. `^\s*(- )?(if )?systemctl restart docker` accepts either form and
# still cannot be satisfied by a comment.
L_DOCKER_RESTART=$(zg_line '^[[:space:]]*(- )?(if )?systemctl restart docker')

assert "Row1 offsets: the IREF pin-carrier assignment was found" "[[ -n '$L_IREF_SEED' ]]"
assert "Row1 offsets: the zot ref assignment (ZIREF=) was found" "[[ -n '$L_ZIREF' ]]"
assert "Row1 offsets: the zot leg's docker pull was found" "[[ -n '$L_ZPULL' ]]"
assert "Row1 offsets: the pre-zot-pull emit was found" "[[ -n '$L_PREZOT' ]]"
assert "Row1 offsets: the INNGEST_BOOTSTRAP_IMAGE record was found" "[[ -n '$L_RECORD' ]]"

# --- Row 1: zot is the ONLY pull, bracketed by pre-zot-pull and an outcome emit -------------
# The pin carrier is assigned before the zot leg (so the hit is a single atomic reassignment,
# never a re-derivation), `pre-zot-pull` precedes the pull it brackets (a pre-zot-pull with no
# outcome marker = hung), and the pull precedes the record every consumer reads.
# EVERY arithmetic comparison is guarded on BOTH operands being non-empty. bash arithmetic
# coerces an empty string to 0, so a bare `(( L_ZPULL < L_PRE ))` with an unmatched L_ZPULL
# evaluates `0 < 583` and reports PASS — a guard that certifies an ordering between a line
# that exists and one that does not. Measured on this very suite's first RED run: two
# ordering rows passed while the code they order had not been written yet.
assert "Row1: the IREF pin carrier is assigned before the zot leg runs (atomic reassignment, not a re-derivation)" \
  "[[ -n '$L_IREF_SEED' && -n '$L_ZPULL' ]] && (( L_IREF_SEED < L_ZPULL ))"
assert "Row1: pre-zot-pull is emitted BEFORE the zot pull it brackets" \
  "[[ -n '$L_PREZOT' && -n '$L_ZPULL' ]] && (( L_PREZOT < L_ZPULL ))"
assert "Row1: the zot pull runs BEFORE the INNGEST_BOOTSTRAP_IMAGE record" \
  "[[ -n '$L_ZPULL' && -n '$L_RECORD' ]] && (( L_ZPULL < L_RECORD ))"
assert "Row1: the zot ref is ASSIGNED before it is pulled" \
  "[[ -n '$L_ZIREF' && -n '$L_ZPULL' ]] && (( L_ZIREF < L_ZPULL ))"
# Exactly ONE image pull in the whole file, and it is the zot ref. The retired shape pulled a
# second time on "$IREF" to reach the GHCR-seeded ref; any second pull is that leg coming back.
# EVERY SPELLING OF A PULL: `docker image pull`, `docker --config D pull` and the `container`
# form reach a registry exactly as `docker pull` does, and a counter anchored on the canonical
# spelling alone reads a second registry reached through any of them as zero pulls.
ZG_PULL_PFX='(^|[[:space:];|&(])docker[[:space:]]+(--config[[:space:]]+[^[:space:]]+[[:space:]]+)?(image[[:space:]]+|container[[:space:]]+)?pull[[:space:]]'
ZG_PULL_LINES=$(grep -cE "$ZG_PULL_PFX" "$DED_CODE_FILE" || true)
ZG_ZPULL_LINES=$(grep -cE "$ZG_PULL_PFX"'[[:space:]]*"\$ZIREF"' "$DED_CODE_FILE" || true)
assert "Row1: exactly ONE docker pull code line, and it pulls \"\$ZIREF\" (pulls $ZG_PULL_LINES, zot $ZG_ZPULL_LINES)" \
  "(( ZG_PULL_LINES == 1 && ZG_ZPULL_LINES == 1 ))"

# --- Row 2: the digest pin governs the carrier AND the zot ref -----------------------------
# `crane copy` is digest-preserving, so the SAME @sha256 the build signed resolves on zot. A
# mutable-tag zot ref would hand a root-executed shell script's identity back to whoever can
# re-point the tag, over plain HTTP — the pin is the only integrity control on that payload.
ZG_GHCR_REF=$(grep -oE 'ghcr\.io/jikig-ai/soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+@sha256:[0-9a-f]{64}' "$DED_CODE_FILE" | sed -n '1p' || true)
ZG_GHCR_DIGEST="${ZG_GHCR_REF##*@}"
ZG_ZOT_LINE=$(grep -E '^[[:space:]]*ZIREF=' "$DED_CODE_FILE" | sed -n '1p' || true)
ZG_ZOT_DIGEST=$(grep -oE 'sha256:[0-9a-f]{64}' <<<"$ZG_ZOT_LINE" | sed -n '1p' || true)
assert "Row2: the IREF pin carrier carries a full sha256 digest pin" \
  "[[ '$ZG_GHCR_DIGEST' =~ ^sha256:[0-9a-f]{64}$ ]]"
assert "Row2: the zot leg carries a full sha256 digest pin (no mutable-tag form)" \
  "[[ '$ZG_ZOT_DIGEST' =~ ^sha256:[0-9a-f]{64}$ ]]"
assert "Row2: the pin carrier and the zot ref pin the SAME digest (crane copy is digest-preserving)" \
  "[[ -n '$ZG_ZOT_DIGEST' && '$ZG_ZOT_DIGEST' == '$ZG_GHCR_DIGEST' ]]"

# --- Row 3: every registry outcome is reported off-box ------------------------------------
# The Better Stack half. inngest-boot-phone-home.sh's signature is `<stage> [detail] [marker]` with NO
# severity argument, so the STAGE NAME carries the whole signal. The same outcomes ALSO reach
# Sentry through a host-local soleur-boot-emit (#6500); that half is Guard 1b below, which pins
# the call sites per ARM rather than per file. No emitted stage begins with `inngest_zot` other
# than `inngest_zot` itself (`inngest_pull_fatal` does share the `inngest_` prefix): Better Stack
# greps are substring matches, so an `inngest_zot…` failure stage would count a dark boot as a
# zot-served one.
L_ZOTHIT=$(zg_line 'inngest-boot-phone-home\.sh inngest_zot')
L_MISS=$(zg_line 'inngest-boot-phone-home\.sh inngest_pull_fatal "zot miss')
assert "Row3: a zot HIT phone-homes inngest_zot" "[[ -n '$L_ZOTHIT' ]]"
assert "Row3: a zot MISS phone-homes inngest_pull_fatal (the terminal-boot signal)" "[[ -n '$L_MISS' ]]"
assert "Row3: both outcome emits sit AFTER the zot pull and BEFORE the INNGEST_BOOTSTRAP_IMAGE record" \
  "[[ -n '$L_ZOTHIT' && -n '$L_MISS' && -n '$L_ZPULL' && -n '$L_RECORD' ]] && (( L_ZPULL < L_ZOTHIT && L_ZOTHIT < L_RECORD && L_ZPULL < L_MISS && L_MISS < L_RECORD ))"
assert "Row3: the hit and the miss are DIFFERENT emit sites (one line cannot report both outcomes)" \
  "[[ -n '$L_ZOTHIT' && '$L_ZOTHIT' != '$L_MISS' ]]"
ZG_BAD_STAGE=$(grep -oE '(inngest-boot-phone-home\.sh|soleur-boot-emit)[[:space:]]+inngest_zot[A-Za-z0-9_]+' "$DED_CODE_FILE" | wc -l || true)
assert "Row3: no emitted stage EXTENDS inngest_zot (a substring-matched Better Stack grep would count it as served; found $ZG_BAD_STAGE)" \
  "(( ZG_BAD_STAGE == 0 ))"

# --- Row 4: one resolution, every consumer follows it -------------------------------------
# OCCURRENCES, not lines. `grep -c` counts matching LINES, so a second literal appended to the
# same line kept this at 1 and the whole "one resolution, every consumer follows it" property
# was evadable by a one-line edit. Measured: two literals on one line -> grep -c returns 1.
ZG_GHCR_LITERALS=$(grep -oE 'ghcr\.io/jikig-ai/soleur-inngest-bootstrap' "$DED_CODE_FILE" | wc -l || true)
assert "Row4: exactly ONE GHCR literal survives comment-stripping (the IREF pin carrier); found $ZG_GHCR_LITERALS" \
  "(( ZG_GHCR_LITERALS == 1 ))"
L_REPOINT=$(zg_line '^[[:space:]]*IREF="\$ZIREF"$')
assert "Row4: consumer 1/4 — IREF is re-pointed at the zot ref (IREF=\"\$ZIREF\") after the pull and before the record" \
  "[[ -n '$L_REPOINT' && -n '$L_ZPULL' && -n '$L_RECORD' ]] && (( L_ZPULL < L_REPOINT && L_REPOINT < L_RECORD ))"
assert "Row4: consumer 2/4 — the extract container reads \$IREF" \
  "grep -qF 'docker create --name soleur-inngest-bootstrap-extract \"\$IREF\"' '$DED_CODE_FILE'"
assert "Row4: consumer 3/4 — /etc/default/soleur-inngest-image records \$IREF" \
  "grep -qE 'INNGEST_BOOTSTRAP_IMAGE=%s.*\"\\\$IREF\".*/etc/default/soleur-inngest-image' '$DED_CODE_FILE'"
assert "Row4: consumer 4/4 — the Config.Env inspect reads \$IREF" \
  "grep -qF 'docker inspect \"\$IREF\"' '$DED_CODE_FILE'"

# --- Row 5 (#8036 1d): the retired GHCR leg is gone, as CODE -------------------------------
# Residual-zero over the comment-stripped file. Each token is the retired leg's own marker: the
# baked read credential and its file, the `docker login ghcr.io` item, the second pull's
# bracket, and the fallback stage. Comments may still NAME them (history); code may not.
for _rz in 'ghcr_read_' 'GHCR_READ_' 'soleur-ghcr-read' 'inngest_ghcr_fallback' 'pre-oci-pull' 'oci-pull-rc' 'oci-pull-ALL-LEGS-FAILED' 'ghcr-login-' 'ghcr-creds-EMPTY'; do
  _n=$(grep -cF -- "$_rz" "$DED_CODE_FILE" || true)
  assert "Row5 residual-zero: no code line carries '$_rz' (found $_n)" "(( _n == 0 ))"
done
# Any flag order: `docker login -u x --password-stdin ghcr.io` is the same credential presentation.
ZG_GHCR_LOGIN=$(grep -cE 'docker([[:space:]]+[^|;&]*)?[[:space:]]login([[:space:]][^|;&]*)?[[:space:]]"?ghcr\.io' "$DED_CODE_FILE" || true)
assert "Row5 residual-zero: no code line logs in to ghcr.io, in any flag order (found $ZG_GHCR_LOGIN)" \
  "(( ZG_GHCR_LOGIN == 0 ))"

# --- Phase 4: docker must be willing to talk to a plain-HTTP private-net registry ----------
# Without the allowlist the zot leg cannot succeed even with correct credentials, so a
# "zot-primary" arm would fall back on EVERY boot and the change would be inert-by-accident.
assert "Phase4: the docker daemon config allowlists an insecure registry" \
  "grep -qF 'insecure-registries' '$DED_CODE_FILE'"
assert "Phase4: the allowlisted entry is the BAKED endpoint, never a hardcoded address" \
  "[ \"\$(grep -E 'insecure-registries' '$DED_CODE_FILE' | grep -cF 'ZOT_EP' || true)\" -gt 0 ]"
# #8562: the pull now lives in the provision SCRIPT (a write_files entry, so EARLIER in the file
# than any runcmd item) and runs when the unit starts. The restart must therefore precede the
# runcmd item that STARTS the unit — the pull's first possible moment — not the pull's line.
L_PROVISION_START=$(zg_line '^[[:space:]]*- systemctl start --no-block soleur-inngest-provision\.service$')
assert "Phase4: docker is RESTARTED after the daemon config is written (the package starts it during \`packages:\`, before runcmd), and before the provision unit that pulls is started" \
  "[[ -n '$L_DAEMON' && -n '$L_DOCKER_RESTART' && -n '$L_PROVISION_START' ]] && (( L_DAEMON < L_DOCKER_RESTART && L_DOCKER_RESTART < L_PROVISION_START ))"

# --- Phase 5: the zot login must precede the pull it authorizes ----------------------------
# Load-bearing placement: the bootstrap image's OWN zot_login runs too late to authorize the
# pull that fetches that very image.
assert "Phase5: the host logs in to zot from the baked creds" "[[ -n '$L_ZLOGIN' ]]"
assert "Phase5: the zot login precedes the zot pull" \
  "[[ -n '$L_ZLOGIN' ]] && (( L_ZLOGIN < L_ZPULL ))"
for _zs in zot-login-ok zot-login-FAILED zot-creds-EMPTY; do
  assert "Phase5: phone-home stage '$_zs' is emitted (each login outcome reports its own stage)" \
    "grep -qF 'inngest-boot-phone-home.sh $_zs' '$DED_CODE_FILE'"
done

# --- The resolution gate: a CONFIGURED endpoint runs the zot leg --------------------------
# (#8036 1d: an UNCONFIGURED endpoint is no longer "today's path" — there is no second registry,
# so the gate's else arm is fatal `inngest_pull_fatal`; Guard 4 executes that arm.)
# ANCHORED TO THE GATE THAT GUARDS THE ARM, not to any occurrence of the token. `[ -n "$ZOT_EP" ]`
# appears three times (docker daemon config, zot login, ref resolution), so the previous
# whole-file grep was satisfied by any of them — and inverting the ONE that gates the resolution
# region to `[ -z ... ]`, which runs the zot leg only when zot is UNCONFIGURED and skips it
# exactly when zot is configured, left the ENTIRE suite green at 117/117 and the mutation
# battery at 9/9. Measured, not hypothesised. That inversion negates every property this arm
# claims, so the gate is pinned positionally: it must be the `if [` immediately preceding the
# ZIREF assignment. This is the placement-vs-behaviour class — the old assertion pinned that a
# token existed somewhere, never that the branch it controls has the right sense.
ZG_ARM_GATE="$(grep -B2 '^[[:space:]]*ZIREF=' "$DED_CODE_FILE" | grep -E '^[[:space:]]*if \[' | tail -1 || true)"
assert "Dark-safe: the resolution region's OWN gate was found (an unmatched gate must not pass vacuously)" \
  "[[ -n \"\$ZG_ARM_GATE\" ]]"
assert "Dark-safe: that gate is a NON-EMPTY test (an inverted gate runs the arm only when zot is unconfigured)" \
  "grep -qE '\\[ -n \"\\\$ZOT_EP\" \\]' <<<\"\$ZG_ARM_GATE\""

# --- The baked pull credential must be redactable ------------------------------------------
# The zot pull log tail is SHIPPED off-box by `inngest_pull_fatal`. inngest-redact.sh redacts by KNOWN
# VALUE, so a credential absent from its value list is a credential that ships in clear on an
# auth failure — which is exactly the failure mode that produces a log tail worth shipping.
# SCOPED to the script body, not the file. `ZOT_PULL_TOKEN` occurs 4x in the yml (the bake
# printf, the login item, the redact list), so a whole-file grep stayed green with the redact
# line deleted — a cq-assert-anchor-not-bare-token violation on SCOPE rather than on comments.
ZG_REDACT_BODY="$(awk '/^  - path: \/usr\/local\/bin\/inngest-redact\.sh$/{f=1;next} f&&/^  - path: /{f=0} f' "$INNGEST_CI_YML")"
assert "the zot pull token is in inngest-redact.sh's known-value list" \
  "grep -qF 'ZOT_PULL_TOKEN' <<<\"\$ZG_REDACT_BODY\""
# #8036 1d: the GHCR read file is no longer baked, so the redactor must not source it — a code
# line naming it is the retired leg's credential path surviving in a root-run script.
assert "the zot token reaches that list from the baked soleur-zot-read file, and no redactor CODE line still sources soleur-ghcr-read / GHCR_READ_TOKEN" \
  "grep -qE '^[^#]*\\. /etc/default/soleur-zot-read.*ZOT_PULL_TOKEN' <<<\"\$ZG_REDACT_BODY\" && ! grep -qE '^[^#]*(soleur-ghcr-read|GHCR_READ_TOKEN)' <<<\"\$ZG_REDACT_BODY\""

# --- Pin consistency on the DEDICATED file (AC6b's sibling) --------------------------------
# AC6b asserts count==2 && distinct==1 for cloud-init.yml (web host: IREF + ZIREF). The
# dedicated host now has the same two-ref shape, so it inherits the same partial-bump risk:
# bumping IREF and leaving ZIREF stale would 404 the zot leg on every fresh boot and fall
# back silently to GHCR forever.
DED_PIN_REF_COUNT=$(grep -coE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+' "$DED_CODE_FILE" || true)
DED_DISTINCT_PINS=$(grep -oE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+' "$DED_CODE_FILE" | sort -u | wc -l || true)
assert "dedicated-host pin-consistency: both refs (IREF + ZIREF) present and share one tag (found $DED_PIN_REF_COUNT refs, $DED_DISTINCT_PINS distinct)" \
  "(( DED_PIN_REF_COUNT == 2 && DED_DISTINCT_PINS == 1 ))"

# --- Guard B (#7695): tag<->digest binding across EVERY pin site -------------------------
# The block above pins the two DEDICATED-host legs. It could not see `cloud-init.yml`, whose
# two sites were TAG-ONLY -- the silent-downgrade state that let #7630 pin a v1.1.25 tag to
# v1.1.24's bytes. This extension quantifies over all four sites in one sweep.
#
# WHAT THIS GUARD DOES AND DOES NOT PROVE. It proves cross-site AGREEMENT: one tag, one
# digest, no tag-only site. Agreement alone would pass on four CONSISTENTLY WRONG digests.
# The correctness half is carried by Guard A (the pinned tag's tree IS HEAD's carriers) and
# by AC5 (the digest was read by command from the run that signed it). The three are sound
# only together; none of them is sufficient alone. See `## Guard Contract` row B6.
#
# Test fixtures fall outside the swept population; see the note below on exactly how, and on
# which assertion is the actual control:
# `cloud-init-inngest-zot-pull-mutation.test.sh` pins a deliberately stale
# v1.1.24@sha256:6cdaa63d... as a NEGATIVE CONTROL, and a sweep that "helpfully" updates it
# destroys the control.
GB_BEFORE="$TOTAL"
# THE POPULATION IS DERIVED, NOT ENUMERATED, and that is a correction. An earlier revision named
# two files explicitly (`--include='cloud-init.yml' --include='cloud-init-inngest.yml'`) with a
# hardcoded `== 4`. That does not quantify over pin sites -- it quantifies over two filenames, so
# a NEW `cloud-init-*.yml` carrying a stale tag-only pin was completely invisible (measured: an
# added cloud-init-inngest-worker.yml pinned to v1.1.19 produced zero delta). Four sibling
# cloud-init-*.yml already exist in this directory.
#
# So sweep the GLOB and derive the expected count from what was swept.
#
# HOW THE NEGATIVE CONTROL IS PROTECTED, STATED ACCURATELY. An earlier revision of this comment
# claimed an "explicit EXCLUDE, which is a rule" -- there is NO --exclude in this guard, and
# crediting a control that is not in the code is worse than crediting none, because the next
# reader who adds a `cloud-init-*.yml` fixture with a deliberately stale pin will trust a rule
# that does not exist. What actually keeps cloud-init-inngest-zot-pull-mutation.test.sh (pinning
# a deliberately stale v1.1.24@sha256:6cdaa63d...) out of the population is that a `.test.sh`
# cannot match the `cloud-init*.yml` glob. That is weak on its own, so the real guarantee is the
# POSITIVE assertion at the end of this block: it reds if the stale pin is ever "helpfully"
# updated, which is the failure that would destroy the control.
GB_SITES_FILE="$(mktemp -t inngest-pin-sites-XXXXXX.txt)"
GB_FILES="$(grep -rlE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+' \
             --include='cloud-init*.yml' "$SCRIPT_DIR" 2>/dev/null | sort -u || true)"
grep -rhoE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+(@sha256:[0-9a-f]{64})?' \
  --include='cloud-init*.yml' "$SCRIPT_DIR" > "$GB_SITES_FILE" 2>/dev/null || true
GB_SITE_COUNT=$(grep -c . "$GB_SITES_FILE" || true)
GB_FILE_COUNT=$(printf '%s\n' "$GB_FILES" | grep -c . || true)
# Own dispatch. A FLOOR of 4 (the two files known to carry pins, two legs each) catches a sweep
# that found too few; the assertions below then quantify over however many exist, so an added
# file is covered without a guard edit rather than being silently outside the population.
assert "GuardB dispatch: the pin sweep found at least the 4 known sites across $GB_FILE_COUNT file(s) (found $GB_SITE_COUNT)" \
  "[[ '$GB_SITE_COUNT' =~ ^[0-9]+$ ]] && (( GB_SITE_COUNT >= 4 ))"
# Row 4: a site carrying a tag but no digest is the silent downgrade. Counted directly.
GB_TAG_ONLY=$(grep -cE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+$' "$GB_SITES_FILE" || true)
assert "GuardB: no pin site is tag-only (found $GB_TAG_ONLY tag-only site(s))" \
  "(( GB_TAG_ONLY == 0 ))"
# Rows 1-3: one tag and one digest across every site. Distinctness catches a partial bump at
# ANY site, including a second site after a compliant first.
GB_DISTINCT_TAGS=$(grep -oE ':v[0-9]+\.[0-9]+\.[0-9]+' "$GB_SITES_FILE" | sort -u | wc -l || true)
GB_DISTINCT_DIGESTS=$(grep -oE 'sha256:[0-9a-f]{64}' "$GB_SITES_FILE" | sort -u | wc -l || true)
GB_DIGEST_COUNT=$(grep -coE 'sha256:[0-9a-f]{64}' "$GB_SITES_FILE" || true)
assert "GuardB: every pin site names the SAME tag ($GB_DISTINCT_TAGS distinct)" \
  "(( GB_DISTINCT_TAGS == 1 ))"
assert "GuardB: every pin site carries a digest ($GB_DIGEST_COUNT of $GB_SITE_COUNT)" \
  "(( GB_DIGEST_COUNT == GB_SITE_COUNT ))"
assert "GuardB: every pin site names the SAME digest ($GB_DISTINCT_DIGESTS distinct)" \
  "(( GB_DISTINCT_DIGESTS == 1 ))"
# H2 (must-PASS, non-canonical): the ZIREF legs' differing quoting and registry prefix
# ("$ZOT_EP/..." and "$ZURL/...") versus IREF's bare ghcr.io/... is a PERMITTED difference --
# the sweep matches from `soleur-inngest-bootstrap:` rightward, so prefix and quoting are out
# of scope by construction. It is the tag and the digest that must not differ.
GB_PREFIX_SHAPES=$(grep -rhoE '(ghcr\.io|\$ZOT_EP|\$ZURL)/jikig-ai/soleur-inngest-bootstrap:' \
  --include='cloud-init.yml' --include='cloud-init-inngest.yml' "$SCRIPT_DIR" 2>/dev/null | sort -u | wc -l || true)
assert "GuardB H2: differing registry prefixes across legs are permitted, not flagged ($GB_PREFIX_SHAPES shapes)" \
  "(( GB_PREFIX_SHAPES >= 2 ))"
# The negative control must stay stale. Asserted POSITIVELY so that "helpfully" bumping it
# reds here rather than silently removing the only fixture that proves the sweep discriminates.
GB_NEGCTL="$SCRIPT_DIR/cloud-init-inngest-zot-pull-mutation.test.sh"
assert "GuardB: the deliberately-stale negative control is untouched by the sweep" \
  "[[ ! -f '$GB_NEGCTL' ]] || (( \$(grep -cF 'soleur-inngest-bootstrap:v1.1.24@sha256:' '$GB_NEGCTL' || true) >= 1 ))"
rm -f "$GB_SITES_FILE"

# --- GuardB row 6 (#7695): the tag MOVED but the digest DID NOT --------------------------------
# THE MEASURED BYPASS THIS CLOSES. Guard A resolves the pinned TAG and compares its tree to HEAD;
# Guard B compares the four sites to EACH OTHER. So writing `v1.1.26@sha256:<v1.1.25's digest>` at
# all four sites satisfies both -- one tag, one digest, no tag-only site, and the tag's tree IS
# HEAD's carriers -- while the host boots the OLD bytes. Measured on this branch: 161/161 green.
# That is the #7630 shape verbatim, and it is the shape an operator produces by bumping the tag
# and forgetting to re-resolve the digest.
#
# Binding a digest to a tag needs a registry read, which no PR-gating job here can do. But the
# DEFECT is hermetically detectable: if this branch moves the tag relative to the merge base and
# leaves the digest untouched, that is the bug, and git can see it.
#
# origin/main is a moving ref. Post-merge it carries this same pin, so old == new and the check
# becomes a no-op rather than inverting -- the safe direction. If it is unresolvable the row
# SKIPs loudly rather than passing silently: "could not compare" must not read as "compared".
GB_BASE_PIN=""
if git -C "$SCRIPT_DIR" rev-parse -q --verify origin/main >/dev/null 2>&1; then
  GB_BASE_PIN="$(git -C "$SCRIPT_DIR" show origin/main:apps/web-platform/infra/cloud-init-inngest.yml 2>/dev/null \
    | grep -oE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+@sha256:[0-9a-f]{64}' | sed -n '1p' || true)"
fi
GB_HEAD_PIN="$(grep -ohE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+@sha256:[0-9a-f]{64}' \
  "$SCRIPT_DIR/cloud-init-inngest.yml" 2>/dev/null | sed -n '1p' || true)"
# THE ASSERTION COUNT MUST NOT DEPEND ON THE ENVIRONMENT. An earlier revision put the
# no-comparable-base case in its own branch emitting ONE assert where the live path emits TWO --
# so in the zot-pull mutation sandbox (a throwaway `git init` repo with no `origin/main`) the
# section ran 8 instead of 9, both anti-vacuity floors redded, and the battery's BASELINE went
# red. That turns a real verdict into the unresolved class and is exactly what an exact floor
# cannot tolerate. So: always two asserts, with unavailability carried as a VALUE in the message
# and short-circuited inside the condition, never as a different arm.
GB_ROW6_NOTE="base=${GB_BASE_PIN:-UNAVAILABLE} head=${GB_HEAD_PIN:-UNAVAILABLE}"
GB_BASE_TAG="${GB_BASE_PIN%%@*}"; GB_BASE_DIG="${GB_BASE_PIN##*@}"
GB_HEAD_TAG="${GB_HEAD_PIN%%@*}"; GB_HEAD_DIG="${GB_HEAD_PIN##*@}"
assert "GuardB row6: the tag moved only alongside a moved digest [$GB_ROW6_NOTE]" \
  "[[ -z '$GB_BASE_PIN' || -z '$GB_HEAD_PIN' ]] || [[ '$GB_BASE_TAG' == '$GB_HEAD_TAG' || '$GB_BASE_DIG' != '$GB_HEAD_DIG' ]]"
assert "GuardB row6: the digest moved only alongside a moved tag [$GB_ROW6_NOTE]" \
  "[[ -z '$GB_BASE_PIN' || -z '$GB_HEAD_PIN' ]] || [[ '$GB_BASE_DIG' == '$GB_HEAD_DIG' || '$GB_BASE_TAG' != '$GB_HEAD_TAG' ]]"

# GUARD B'S OWN ANTI-VACUITY FLOOR. Previously these asserts were pooled into the ZG span's
# floor of 47, of which only 7 belong to Guard B -- so deleting a Guard B assert and adding an
# unrelated filler anywhere in that 266-line span kept the floor green while a real production
# RED vanished. Measured. A floor that spans two unrelated inventories is fungible between them.
GUARDB_ASSERTIONS=$(( TOTAL - GB_BEFORE ))
assert "GuardB anti-vacuity: the section ran its full inventory (expected 9, ran $GUARDB_ASSERTIONS)" \
  "(( GUARDB_ASSERTIONS == 9 ))"

# --- Guard 1 anti-vacuity FLOOR: the section's own assertion count ------------------------
# Row6 above floors the guard's INPUTS. Nothing floored its ASSERTIONS, so deleting every
# `assert` in this section left the suite exit 0 with a clean summary — the headline claim
# ("the arm is pinned") resting on nothing. Measured. EXACT rather than `>=`: a `>=` floor with
# slack is attack budget, and one derived from what it guards descends with it. When you add an
# assertion here, bump this number in the same edit — that is the point, not friction.
# 50 -> 59 (#8036 1d): Row1 +1 (the one-pull row), Row3 +1 (no stage extends inngest_zot), Row5
# +7 (the all-legs rows became ten residual-zero rows for the retired GHCR leg).
ZG_SECTION_ASSERTIONS=$(( TOTAL - ZG_TOTAL_BEFORE ))
assert "Guard 1 anti-vacuity: the section ran its full assertion inventory (expected 59, ran $ZG_SECTION_ASSERTIONS)" \
  "(( ZG_SECTION_ASSERTIONS == 59 ))"

# --- Guard 1b (#6500): each pull-outcome ARM reports on the Sentry `stage:` schema ----------
# zot-soak-6122.sh counts `stage:"inngest_zot"`/`"inngest_pull_fatal"` in Sentry and anchors
# its #6500 corroboration on `^\s*soleur-boot-emit inngest_zot ` / `... inngest_pull_fatal `.
# (#8036 1d renamed the miss arm's stage from inngest_ghcr_fallback and raised it to FATAL: the
# miss is terminal now, not a fallback.)
# A file-level grep would accept both calls in ONE arm, so the zot `if` is split at its own
# `if [ "$zot_rc" -eq 0 ]` / `else` / `fi` and each ARM is asserted separately. The arms are
# comment-stripped: DED_BLOCK_FILE is extracted from the raw file, and a commented-out call must
# not count.
echo ""
echo "--- Guard 1b (#6500): per-arm Sentry stage emits (dedicated host) ---"
G1B_BEFORE="$TOTAL"
ARM_ZOT="$(mktemp -t inngest-arm-zot-XXXXXX)"
ARM_FB="$(mktemp -t inngest-arm-fb-XXXXXX)"
trap 'rm -f "$SNIPPET_FILE" "$DED_CODE_FILE" "$DED_BLOCK_FILE" "$ARM_ZOT" "$ARM_FB"; _soleur_scratch_cleanup || true' EXIT
# DEPTH-AWARE (review P1-2/P2-3): the split happens only at nesting depth 0, and only depth-0
# statements are emitted into an arm file, because a statement inside a nested block (`if false;
# then … fi`, a `case`, a loop) is not an unconditional statement of the arm. A nested `else` must
# not flip arms and a nested `fi` must not end the extraction. Heredoc bodies are data, not code,
# and are skipped whole (`: <<'OFF' … OFF` is the other way to write dead code).
# A file operand, not a pipe: awk exits at the missed arm's closing `fi` (see the header rule, #8664).
awk -v Z="$ARM_ZOT" -v F="$ARM_FB" '
  /^[[:space:]]*#/ { next }
  hd != "" { t = $0; sub(/^[[:space:]]+/, "", t); if (t == hd) hd = ""; next }
  !arm && /^[[:space:]]*if \[ "\$zot_rc" -eq 0 \]; then$/ { arm = "z"; d = 0; next }
  !arm { next }
  match($0, /<<-?[[:space:]]*\047?[A-Za-z_]+\047?/) {
    hd = substr($0, RSTART, RLENGTH); gsub(/[<\047 -]/, "", hd); next
  }
  /^[[:space:]]*(if|case|while|until|for)[[:space:]]/ { d++; next }
  /^[[:space:]]*(fi|esac|done)([[:space:]]|;|$)/ {
    if (d == 0) { if (arm == "f") exit; next }
    d--; next
  }
  d == 0 && arm == "z" && /^[[:space:]]*else$/ { arm = "f"; next }
  d > 0 { next }
  arm == "z" { print > Z }
  arm == "f" { print > F }
' "$DED_BLOCK_FILE"
G1B_ZOT_LINES=$(grep -c . "$ARM_ZOT" || true)
G1B_FB_LINES=$(grep -c . "$ARM_FB" || true)
# Dispatch floor (row 12): an anchor that drifted yields an EMPTY arm, and every negative below
# would then pass over nothing.
assert "G1b dispatch: the served (zot) arm was extracted (>=3 code lines, found $G1B_ZOT_LINES)" \
  "(( G1B_ZOT_LINES >= 3 ))"
assert "G1b dispatch: the missed (fatal) arm was extracted (>=3 code lines, found $G1B_FB_LINES)" \
  "(( G1B_FB_LINES >= 3 ))"
G1B_ZOT_OK=$(grep -cE '^[[:space:]]*soleur-boot-emit inngest_zot info "ep=\$ZOT_EP" \|\| true$' "$ARM_ZOT" || true)
G1B_FB_OK=$(grep -cE '^[[:space:]]*soleur-boot-emit inngest_pull_fatal fatal "rc=\$zot_rc" \|\| true$' "$ARM_FB" || true)
G1B_ZOT_ANY=$(grep -c 'soleur-boot-emit' "$ARM_ZOT" || true)
G1B_FB_ANY=$(grep -c 'soleur-boot-emit' "$ARM_FB" || true)
assert "G1b: the served arm emits inngest_zot exactly once, bare name, foreground, || true (found $G1B_ZOT_OK)" \
  "(( G1B_ZOT_OK == 1 ))"
assert "G1b: the missed arm emits inngest_pull_fatal at FATAL exactly once, bare name, foreground, || true (found $G1B_FB_OK)" \
  "(( G1B_FB_OK == 1 ))"
assert "G1b: each arm carries exactly ONE soleur-boot-emit call (served $G1B_ZOT_ANY, missed $G1B_FB_ANY)" \
  "(( G1B_ZOT_ANY == 1 && G1B_FB_ANY == 1 ))"
assert "G1b: no soleur-boot-emit call is backgrounded (it could outlive cloud-final and be killed with its cgroup)" \
  "! grep -qE '^[[:space:]]*soleur-boot-emit .*&[[:space:]]*\$' '$DED_CODE_FILE'"
# The write_files half: the emitter is delivered executable, the DSN file 0600, and the DSN file
# carries the templatefile variable. Each entry is sliced to its own `- path:` block so a
# permissions line from the NEXT entry cannot satisfy it.
wf_block() { awk -v p="  - path: $1" '$0==p{f=1;print;next} f&&/^  - path: /{f=0} f' "$INNGEST_CI_YML"; }
# Computed into variables BEFORE the asserts, never as an unescaped `$(wf_block …)` inside the
# eval'd condition (it would expand at the call site and splice block text into the eval string).
# An unreadable template yields an empty block, which fails the named asserts below rather than
# killing the suite under set -e with no FAIL line.
# shellcheck disable=SC2034  # both are read inside assert's eval'd condition strings
WF_EMIT="$(wf_block /usr/local/bin/soleur-boot-emit)" || WF_EMIT=""
# shellcheck disable=SC2034
WF_DSN="$(wf_block /etc/default/soleur-sentry-dsn)" || WF_DSN=""
assert "G1b: write_files delivers /usr/local/bin/soleur-boot-emit 0755" \
  "grep -qxF \"    permissions: '0755'\" <<<\"\$WF_EMIT\""
assert "G1b: write_files delivers /etc/default/soleur-sentry-dsn 0600 (the DSN never world-readable)" \
  "grep -qxF \"    permissions: '0600'\" <<<\"\$WF_DSN\""
assert "G1b: the DSN file is the templatefile sentry_dsn value" \
  "grep -qxF \"      SOLEUR_SENTRY_DSN='\\\${sentry_dsn}'\" <<<\"\$WF_DSN\""
assert "G1b: inngest-host.tf threads sentry_dsn = var.sentry_dsn into this template" \
  "grep -qE '^[[:space:]]*sentry_dsn[[:space:]]*=[[:space:]]*var\.sentry_dsn\$' '$SCRIPT_DIR/inngest-host.tf'"
G1B_ASSERTIONS=$(( TOTAL - G1B_BEFORE ))
assert "G1b anti-vacuity: the section ran its full inventory (expected 10, ran $G1B_ASSERTIONS)" \
  "(( G1B_ASSERTIONS == 10 ))"

# --- Row 7: a failed bootstrap must say WHY, on the one channel that still works -----------
# The failure that kills the bootstrap also kills Vector, which is installed BY the bootstrap. So
# on a non-zero exit the failing unit's stderr exists ONLY in journald on a host that
# hr-no-ssh-fallback-in-runbooks forbids logging into. Measured 2026-08-16 (#7462 delivery): the
# zot leg served the image, `bootstrap-exit-1` shipped systemd's generic "see journalctl", Better
# Stack held zero journald rows for the host, and the cause cost a full replace cycle to not learn.
R7_BEFORE="$TOTAL"
L_R7_EXIT=$(zg_line '^[[:space:]]*exit "\$boot_rc"')
L_R7_EMIT=$(zg_line 'inngest-boot-phone-home\.sh bootstrap-failure-journal')
L_R7_JOURNAL=$(zg_line 'journalctl -xu inngest-server\.service')
L_R7_FAILED=$(zg_line 'systemctl --failed')

assert "Row7: the failure path emits a bootstrap-failure-journal marker" \
  "[[ -n \"\$L_R7_EMIT\" ]]"
assert "Row7: it captures the failing unit's journal (journalctl -xu inngest-server.service)" \
  "[[ -n \"\$L_R7_JOURNAL\" ]]"
assert "Row7: it names WHICH unit failed (systemctl --failed), not only inngest-server" \
  "[[ -n \"\$L_R7_FAILED\" ]]"
# ORDERING IS THE PROPERTY, not presence. A capture emitted after `exit` is dead code that every
# presence-only assertion above would still certify green — the exact vacuity class #7516 shipped.
assert "Row7: the journal capture runs BEFORE exit \$boot_rc (after it is unreachable)" \
  "[[ -n \"\$L_R7_JOURNAL\" && -n \"\$L_R7_EXIT\" ]] && (( L_R7_JOURNAL < L_R7_EXIT ))"
assert "Row7: the marker is emitted BEFORE exit \$boot_rc" \
  "[[ -n \"\$L_R7_EMIT\" && -n \"\$L_R7_EXIT\" ]] && (( L_R7_EMIT < L_R7_EXIT ))"
# The journal carries env-delivered Postgres/Redis URIs and signing keys on a failed ExecStart,
# and this lands in a source the whole team reads.
assert "Row7: the journal is scrubbed through inngest-redact.sh before shipping" \
  "grep -qE 'journalctl -xu inngest-server\\.service.*inngest-redact\\.sh' \"\$DED_CODE_FILE\""
assert "Row7: both captures are BOUNDED (head -c), so one runaway unit cannot fill the channel" \
  "(( \$(grep -cE 'head -c (300|1200)' \"\$DED_CODE_FILE\") >= 2 ))"

R7_ASSERTIONS=$(( TOTAL - R7_BEFORE ))
assert "Row7 anti-vacuity: the section ran its full inventory (expected 7, ran $R7_ASSERTIONS)" \
  "(( R7_ASSERTIONS == 7 ))"


# =========================================================================================
# Guard A (#7695) — carrier coherence: the pinned tag's tree IS this tree's carriers
# =========================================================================================
# PROPERTY. Every file the image bakes is byte-identical, at the PINNED tag, to HEAD's copy.
#
# WHY THIS GUARD IS THE DURABLE ONE. The image is a CONTENT CARRIER: an edit to a baked file
# reaches the host only if the image was built from a commit that already contained it. Merge
# A (#7778) added the probe_schema=3 emitter to inngest-bootstrap.sh and bumped no pin, so the
# live host has run pre-emitter bytes ever since. This guard makes that state RED instead of
# silent.
#
# HERMETIC AND GIT-ONLY. No network, no registry auth, no new binary — `git show <tag>:<path>`
# against the working copy. deploy-script-tests checks out with fetch-depth: 0 and
# fetch-tags: true, so the tag is present. A live registry re-resolution CANNOT run here:
# `crane` is not provisioned in this job and adding it would red every PR permanently. The
# live arm lives on the apply path, which already holds GHCR credentials.
#
# WHAT IT PROVES, AND THE THREE RESIDUALS IT DOES NOT CLOSE. Soundness chain: pinned digest
# (immutable bytes) <- the build run of tag T <- the git tree at tag T <- byte-identical to
# HEAD's carriers. That binds TAG->SOURCE, never the registry bytes. Residuals, all requiring
# repo write: (1) a default workflow_dispatch re-runs docker build and re-pushes the same tag,
# so the tag's GHCR digest MOVES (only mirror_only cannot move it); (2) git tags are mutable
# and no ruleset here protects them; (3) actions/checkout resolves a bare ref: to a remote
# BRANCH before a tag, so a branch named vinngest-vX.Y.Z would build from the branch head.
# Cosign is NOT a mitigation: the workflow's own header says the signature is "not a provenance
# claim any consumer verifies", and the inngest deploy branch never calls verification.
GUARDA_BEFORE="$TOTAL"
GA_WF="$SCRIPT_DIR/../../../.github/workflows/build-inngest-bootstrap-image.yml"
assert "GuardA: the build workflow is readable" "[[ -r '$GA_WF' ]]"

# Repo paths come from the `cp` STAGING lines, which carry real paths. Deriving from COPY
# would smuggle in an unstated apps/web-platform/infra/ prefix assumption.
GA_CP_PATHS=$(grep -oE '^[[:space:]]*cp apps/web-platform/infra/[A-Za-z0-9._-]+ ' "$GA_WF" 2>/dev/null | awk '{print $2}' | sort -u || true)
# Baked basenames come from the COPY lines, parsed STRICTLY: exactly two operands. A third
# field (a --chmod flag, a second source) is a form the extractor must not silently accept.
GA_COPY_NAMES=$(grep -E '^[[:space:]]*COPY [^ ]+ [^ ]+[[:space:]]*$' "$GA_WF" 2>/dev/null | awk '{print $2}' | sort -u || true)
# Counted PERMISSIVELY. This is the load-bearing line: any COPY form the strict pattern cannot
# read shows up as "parsed 9 of 10" and REDS, rather than reporting ten-of-ten while quietly
# guarding one file fewer. An extractor that counted only what it could parse is structurally
# unable to report its own blindness.
GA_TOTAL_COPY=$(grep -cE '^[[:space:]]*COPY ' "$GA_WF" 2>/dev/null || true)
GA_N_COPY=$(printf '%s\n' "$GA_COPY_NAMES" | grep -c . || true)
GA_N_CP=$(printf '%s\n' "$GA_CP_PATHS" | grep -c . || true)
# `grep -c ... || true` yields "" on an unreadable file, and (( "" == "" )) is a vacuous 0 == 0
# that PASSES. Pin the count's own shape here rather than relying on a sibling assert to red.
assert "GuardA dispatch: the COPY count is a positive integer (got '$GA_TOTAL_COPY')" \
  "[[ '$GA_TOTAL_COPY' =~ ^[0-9]+$ ]] && (( GA_TOTAL_COPY > 0 ))"
assert "GuardA dispatch: every COPY form parsed (parsed $GA_N_COPY of $GA_TOTAL_COPY)" \
  "(( GA_N_COPY == GA_TOTAL_COPY ))"
assert "GuardA dispatch: cp/COPY cardinality agrees ($GA_N_CP staged vs $GA_TOTAL_COPY baked)" \
  "(( GA_N_CP == GA_TOTAL_COPY ))"
# Same FILES, not merely the same count — a swap keeps cardinality intact.
GA_CP_BASES=$(printf '%s\n' "$GA_CP_PATHS" | xargs -n1 basename 2>/dev/null | sort -u || true)
assert "GuardA: the staged set and the baked set name the SAME files" \
  "[[ \"\$(printf '%s\n' \"\$GA_CP_BASES\")\" == \"\$(printf '%s\n' \"\$GA_COPY_NAMES\")\" ]]"

# The tag is read from the pin literal, so the guard FOLLOWS the pin rather than a hardcoded
# version. A hardcoded tag would drift silently the first time the pin moved.
GA_PIN_TAG=$(grep -oE 'soleur-inngest-bootstrap:v[0-9]+\.[0-9]+\.[0-9]+' "$SCRIPT_DIR/cloud-init-inngest.yml" 2>/dev/null | sed -n '1p' | sed 's/.*://' || true)
assert "GuardA: the pinned tag was read from the pin literal (found '$GA_PIN_TAG')" \
  "[[ '$GA_PIN_TAG' =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]"
GA_TAG_REF="vinngest-$GA_PIN_TAG"
# Row 4: an unresolvable tag REDS naming itself. "Nothing to compare, pass" is the failure
# mode this row exists to make impossible — an unfetched tag and a nonexistent one take the
# same git show path and are one row deliberately.
# `git -C "$SCRIPT_DIR"`, NOT bare `git`: AC6 in this same file was deliberately hardened this way,
# and Guard A was not. Bare git resolves against the PROCESS CWD while the working-copy comparand
# is SCRIPT_DIR-relative, so a CWD/SCRIPT_DIR split silently pairs one repo's tag blobs with
# another tree's files and reports eleven greens assembled from two different trees.
git -C "$SCRIPT_DIR" rev-parse -q --verify "refs/tags/$GA_TAG_REF^{commit}" >/dev/null 2>&1 && GA_TAG_OK=1 || GA_TAG_OK=0
assert "GuardA: the pinned tag $GA_TAG_REF resolves in git (never 'nothing to compare, pass')" \
  "(( GA_TAG_OK == 1 ))"

# The comparison. CONTENT-ONLY: mtime and mode are permitted to differ (H2) — a guard that
# reds on mtime is a guard nobody keeps. Second-member-after-a-compliant-first is the failure
# this repo actually had, so the loop never stops at the first file.
# THE COMPARISON PRIMITIVE, AND ITS INSTRUMENT SELF-TEST.
#
# GA_COMPARED counts LOOP TRIPS, not comparisons performed, so on its own it is structurally
# incapable of witnessing a HOLLOWED comparison: replacing the body with `if false` keeps the
# count at ten while comparing nothing, and the section stays green. Measured -- an earlier
# revision of this guard claimed the exact count caught that, and it did not.
#
# The count is a DELETION floor. What catches HOLLOWING is driving the comparison primitive over
# a known-identical and a known-different pair and refusing to continue unless BOTH verdicts
# moved. Route the loop through the same function so the two cannot drift apart.
ga_cmp() { # ga_cmp <fileA> <fileB> -> "same" | "differs"
  if diff -q "$1" "$2" >/dev/null 2>&1; then printf 'same'; else printf 'differs'; fi
}
GA_ST="$(mktemp -d -t guarda-selftest-XXXXXX)"
printf 'alpha\n' > "$GA_ST/a"; printf 'alpha\n' > "$GA_ST/b"; printf 'beta\n' > "$GA_ST/c"
GA_ST_SAME="$(ga_cmp "$GA_ST/a" "$GA_ST/b")"
GA_ST_DIFF="$(ga_cmp "$GA_ST/a" "$GA_ST/c")"
rm -rf "$GA_ST"
assert "GuardA instrument self-test: the comparison reports BOTH verdicts (same=$GA_ST_SAME differs=$GA_ST_DIFF)" \
  "[[ '$GA_ST_SAME' == 'same' && '$GA_ST_DIFF' == 'differs' ]]"

GA_COMPARED=0
GA_DRIFTED=""
GA_UNRESOLVED=""
if (( GA_TAG_OK == 1 )); then
  _ga_tmp="$(mktemp -t guarda-blob-XXXXXX)"
  while IFS= read -r _p; do
    [[ -n "$_p" ]] || continue
    if ! git -C "$SCRIPT_DIR" show "$GA_TAG_REF:$_p" > "$_ga_tmp" 2>/dev/null; then
      GA_UNRESOLVED="$GA_UNRESOLVED $(basename "$_p")"
      continue
    fi
    GA_COMPARED=$((GA_COMPARED + 1))
    if [[ "$(ga_cmp "$_ga_tmp" "$SCRIPT_DIR/../../../$_p")" == "differs" ]]; then
      GA_DRIFTED="$GA_DRIFTED $(basename "$_p")"
    fi
  done <<< "$GA_CP_PATHS"
  rm -f "$_ga_tmp"
fi
# A carrier that exists at HEAD but not at the tag is NOT "nothing to compare, pass" -- it is a
# file the image cannot contain. Reported separately so the message does not misdirect.
assert "GuardA: every carrier resolves at $GA_TAG_REF (unresolved:${GA_UNRESOLVED:- none})" \
  "[[ -z '$GA_UNRESOLVED' ]]"
assert "GuardA: every baked carrier is byte-identical at $GA_TAG_REF (drifted:${GA_DRIFTED:- none})" \
  "[[ -z '$GA_DRIFTED' ]]"
# H1 (must-RED, mutates the SUITE): hollowing the comparison to return success must still red.
# An exact cross-derived count is what sees it; a >= 1 floor would not.
assert "GuardA anti-vacuity: compared exactly the cross-derived carrier set ($GA_COMPARED of $GA_TOTAL_COPY)" \
  "(( GA_COMPARED == GA_TOTAL_COPY ))"

GUARDA_ASSERTIONS=$(( TOTAL - GUARDA_BEFORE ))
assert "GuardA anti-vacuity: the section ran its full inventory (expected 11, ran $GUARDA_ASSERTIONS)" \
  "(( GUARDA_ASSERTIONS == 11 ))"

# =========================================================================================
# Guard A2 (#9082) — image-input drift beyond carriers: four pins + Dockerfile recipe
# =========================================================================================
# PROPERTY. Guard A binds the pinned tag to HEAD for the carrier FILES only. The mint's
# decide stage additionally compares the four image pins (inngest_cli_version /
# inngest_cli_sha256 / vector_version / vector_sha256) and the Dockerfile heredoc recipe.
# A merge that changes any of those while the mint run is skipped, dropped, or failed
# leaves the pinned tag behind HEAD and NOTHING reds — this block is that backstop,
# comparing each input at the pinned tag to HEAD byte-for-byte.
#
# EXTRACTOR REUSE. Every extractor below is token-identical to
# .github/scripts/mint-inngest-bootstrap-tag's extract_side modulo the variable and file
# operand — the ga2-pin-*/ga2-recipe-awk parity rows in
# the mint suite's own test battery (`.github/scripts/test/test-mint-inngest-bootstrap-tag`,
# named without the executable suffix deliberately: a `.sh` path literal would pull that
# file into `scripts/battery-tag-authorship`'s closure, where its sandbox tag-fixture
# commands exceed the ADR-207 per-line exemption-ledger ceiling — an ADR-level decision
# that needs a suite-level class, tracked in #9700) pin that
# shape, so a
# same-intent/different-tokens copy reds there.
#
# SAME KNOWN CAVEAT AS GUARD A. A PR that legitimately bumps a pin or the recipe reds this
# section pre-merge — the PR-context exemption is the open #9081, unchanged by this block.
# On main the red is the intended signal: pinned tag behind HEAD means a mint run was
# missed.
GUARDA2_BEFORE="$TOTAL"
# git-show the three input files at the pinned tag. GA_TAG_OK was already asserted by
# Guard A row 4; an unresolvable side is a FINDING here, never "nothing to compare, pass".
GA2_TMP="$(mktemp -d -t guarda2-XXXXXX)"
GA2_UNRESOLVED=""
GA2_T_ITF="$GA2_TMP/inngest.tf"; GA2_T_VTF="$GA2_TMP/vector.tf"; GA2_T_WF="$GA2_TMP/wf.yml"
if (( GA_TAG_OK == 1 )); then
  git -C "$SCRIPT_DIR" show "$GA_TAG_REF:apps/web-platform/infra/inngest.tf" > "$GA2_T_ITF" 2>/dev/null || GA2_UNRESOLVED="$GA2_UNRESOLVED inngest.tf"
  git -C "$SCRIPT_DIR" show "$GA_TAG_REF:apps/web-platform/infra/vector.tf" > "$GA2_T_VTF" 2>/dev/null || GA2_UNRESOLVED="$GA2_UNRESOLVED vector.tf"
  git -C "$SCRIPT_DIR" show "$GA_TAG_REF:.github/workflows/build-inngest-bootstrap-image.yml" > "$GA2_T_WF" 2>/dev/null || GA2_UNRESOLVED="$GA2_UNRESOLVED build-workflow"
else
  GA2_UNRESOLVED=" tag($GA_TAG_REF)"
fi
assert "GuardA2: all three input files resolve at $GA_TAG_REF (unresolved:${GA2_UNRESOLVED:- none})" \
  "[[ -z '$GA2_UNRESOLVED' ]]"

# Pin extraction — one line per pin per side, each byte-identical to the mint script's
# p_* lines modulo the lhs name and file operand (g3_parity ga2-pin-* rows enforce it).
# An EMPTY pin on either side is a finding: it makes the equality check fail below, so
# "unparseable at both sides" can never report green.
t_iv=$(grep -E '^\s*inngest_cli_version\s*=' "$GA2_T_ITF" | sed -E 's/.*"([^"]+)".*/\1/' || true)
t_is=$(grep -E '^\s*inngest_cli_sha256\s*=' "$GA2_T_ITF" | sed -E 's/.*"([^"]+)".*/\1/' || true)
t_vv=$(grep -E '^\s*vector_version\s*=' "$GA2_T_VTF" | sed -E 's/.*"([^"]+)".*/\1/' || true)
t_vs=$(grep -E '^\s*vector_sha256\s*=' "$GA2_T_VTF" | sed -E 's/.*"([^"]+)".*/\1/' || true)
h_iv=$(grep -E '^\s*inngest_cli_version\s*=' "$SCRIPT_DIR/inngest.tf" | sed -E 's/.*"([^"]+)".*/\1/' || true)
h_is=$(grep -E '^\s*inngest_cli_sha256\s*=' "$SCRIPT_DIR/inngest.tf" | sed -E 's/.*"([^"]+)".*/\1/' || true)
h_vv=$(grep -E '^\s*vector_version\s*=' "$SCRIPT_DIR/vector.tf" | sed -E 's/.*"([^"]+)".*/\1/' || true)
h_vs=$(grep -E '^\s*vector_sha256\s*=' "$SCRIPT_DIR/vector.tf" | sed -E 's/.*"([^"]+)".*/\1/' || true)
assert "GuardA2: inngest_cli_version identical at $GA_TAG_REF and HEAD (tag='$t_iv' head='$h_iv')" \
  "[[ -n '$t_iv' && '$t_iv' == '$h_iv' ]]"
assert "GuardA2: inngest_cli_sha256 identical at $GA_TAG_REF and HEAD (tag='$t_is' head='$h_is')" \
  "[[ -n '$t_is' && '$t_is' == '$h_is' ]]"
assert "GuardA2: vector_version identical at $GA_TAG_REF and HEAD (tag='$t_vv' head='$h_vv')" \
  "[[ -n '$t_vv' && '$t_vv' == '$h_vv' ]]"
assert "GuardA2: vector_sha256 identical at $GA_TAG_REF and HEAD (tag='$t_vs' head='$h_vs')" \
  "[[ -n '$t_vs' && '$t_vs' == '$h_vs' ]]"

# Recipe extraction — the mint's own awk, verbatim modulo the out=/operand (the
# ga2-recipe-awk parity row pins the program lines). recipe.n carries the block count the
# same way: `unterminated`, or the integer n, and n != 1 makes the comparison meaningless
# rather than an implicit pass.
awk -v out="$GA2_TMP/tag-recipe.txt" '
    /^[[:space:]]*cat > "\$BUILD_DIR\/Dockerfile" <<DOCKERFILE[[:space:]]*$/ { n++; on = 1; next }
    on && /^[[:space:]]*DOCKERFILE[[:space:]]*$/ { on = 0; closed++; next }
    on { print > out }
    END { if (n != closed) print "unterminated"; else print n + 0 }
  ' "$GA2_T_WF" > "$GA2_TMP/tag-recipe.n"
awk -v out="$GA2_TMP/head-recipe.txt" '
    /^[[:space:]]*cat > "\$BUILD_DIR\/Dockerfile" <<DOCKERFILE[[:space:]]*$/ { n++; on = 1; next }
    on && /^[[:space:]]*DOCKERFILE[[:space:]]*$/ { on = 0; closed++; next }
    on { print > out }
    END { if (n != closed) print "unterminated"; else print n + 0 }
  ' "$GA_WF" > "$GA2_TMP/head-recipe.n"
[[ -f "$GA2_TMP/tag-recipe.txt" ]] || : > "$GA2_TMP/tag-recipe.txt"
[[ -f "$GA2_TMP/head-recipe.txt" ]] || : > "$GA2_TMP/head-recipe.txt"
GA2_T_RECIPE_N="$(cat "$GA2_TMP/tag-recipe.n")"
GA2_H_RECIPE_N="$(cat "$GA2_TMP/head-recipe.n")"
assert "GuardA2: the pinned tag's build workflow carries exactly one terminated DOCKERFILE block (n=$GA2_T_RECIPE_N)" \
  "[[ '$GA2_T_RECIPE_N' == '1' ]]"
assert "GuardA2: HEAD's build workflow carries exactly one terminated DOCKERFILE block (n=$GA2_H_RECIPE_N)" \
  "[[ '$GA2_H_RECIPE_N' == '1' ]]"
# A recipe that extracted EMPTY on both sides compares same while guarding nothing —
# the body must carry content before the byte-parity row means anything.
assert "GuardA2: the extracted recipe body is non-empty on both sides" \
  "[[ -s '$GA2_TMP/tag-recipe.txt' && -s '$GA2_TMP/head-recipe.txt' ]]"
assert "GuardA2: the DOCKERFILE recipe is byte-identical at $GA_TAG_REF and HEAD" \
  "[[ '$(ga_cmp "$GA2_TMP/tag-recipe.txt" "$GA2_TMP/head-recipe.txt")' == 'same' ]]"

GUARDA2_ASSERTIONS=$(( TOTAL - GUARDA2_BEFORE ))
assert "GuardA2 anti-vacuity: the section ran its full inventory (expected 9, ran $GUARDA2_ASSERTIONS)" \
  "(( GUARDA2_ASSERTIONS == 9 ))"
rm -rf "$GA2_TMP"

# =========================================================================================
# Guard A3 (#7596) — the pinned image provably carries the boot-trace allowlist
# =========================================================================================
# Guard A byte-compares every baked carrier at the pinned tag, so the image's
# vector.toml IS HEAD's — but that is a structural binding, not the content
# claim #7596 needs. This block names it: the image the NEXT
# inngest-host-replace boots carries BOTH #7457 Source-4 identifiers,
# `inngest-boot-phone-home` and `inngest-bs-token-restage`, in the baked
# vector.toml. Asserted at the PINNED TAG's tree — HEAD's vector.toml is not
# the image, the pinned tag's tree is — and again at HEAD, so a HEAD-side
# removal reds too. A future pin to a tag lacking either entry reds HERE,
# before the bake, instead of shipping the allowlist-shaped silence #7596
# records. Green-guard today: vinngest-v1.1.52's tree carries both
# (journald-config.test.sh CF-4 covers the HEAD-side lockstep semantics).
#
# Own counted span, own floor — never folded into the GuardA `expected 11`
# inventory (a block inside that span is fungible against it; measured).
GUARDA3_BEFORE="$TOTAL"
GA3_VEC_TAG=""
GA3_HSJ_TAG=""
if (( GA_TAG_OK == 1 )); then
  GA3_VEC_TAG="$(git -C "$SCRIPT_DIR" show "$GA_TAG_REF:apps/web-platform/infra/vector.toml" 2>/dev/null || true)"
  # Same extractor shape as journald-config.test.sh's HSJ — scope membership to
  # Source 4's block, not the whole file.
  GA3_HSJ_TAG="$(awk '/^\[sources\.host_scripts_journald\]/{f=1;next} f&&/^\[[a-z]/{f=0} f' <<<"$GA3_VEC_TAG")"
fi
# An unresolvable pinned tag (or a vector.toml absent from its tree) yields an
# EMPTY blob — the named FAIL verdict below, never "nothing to compare, pass".
assert "GuardA3: vector.toml resolves at the pinned tag $GA_TAG_REF (non-empty blob)" \
  "[[ -n \"\$GA3_VEC_TAG\" ]]"
assert "GuardA3: the pinned tag's vector.toml carries the Source-4 (host_scripts_journald) block" \
  "[[ -n \"\$GA3_HSJ_TAG\" ]] && grep -qF 'include_matches.SYSLOG_IDENTIFIER' <<<\"\$GA3_HSJ_TAG\""
assert "GuardA3: the pinned tag allowlists \"inngest-boot-phone-home\"" \
  "grep -qE '^[[:space:]]*\"inngest-boot-phone-home\",\$' <<<\"\$GA3_HSJ_TAG\""
assert "GuardA3: the pinned tag allowlists \"inngest-bs-token-restage\"" \
  "grep -qE '^[[:space:]]*\"inngest-bs-token-restage\",\$' <<<\"\$GA3_HSJ_TAG\""

GA3_HSJ_HEAD="$(awk '/^\[sources\.host_scripts_journald\]/{f=1;next} f&&/^\[[a-z]/{f=0} f' "$SCRIPT_DIR/vector.toml")"
assert "GuardA3: HEAD's vector.toml carries the Source-4 block" \
  "[[ -n \"\$GA3_HSJ_HEAD\" ]] && grep -qF 'include_matches.SYSLOG_IDENTIFIER' <<<\"\$GA3_HSJ_HEAD\""
assert "GuardA3: HEAD allowlists \"inngest-boot-phone-home\"" \
  "grep -qE '^[[:space:]]*\"inngest-boot-phone-home\",\$' <<<\"\$GA3_HSJ_HEAD\""
assert "GuardA3: HEAD allowlists \"inngest-bs-token-restage\"" \
  "grep -qE '^[[:space:]]*\"inngest-bs-token-restage\",\$' <<<\"\$GA3_HSJ_HEAD\""

GUARDA3_ASSERTIONS=$(( TOTAL - GUARDA3_BEFORE ))
assert "GuardA3 anti-vacuity: the section ran its full inventory (expected 7, ran $GUARDA3_ASSERTIONS)" \
  "(( GUARDA3_ASSERTIONS == 7 ))"

# =========================================================================================
# Guard A4 (#11602) — the pinned image provably carries the host_metrics trim
# =========================================================================================
# Guard A byte-compares every baked carrier at the pinned tag, so the image's
# vector.toml IS HEAD's — but that is a structural binding, not the content
# claim #11602 needs. This block names it: the image the NEXT
# inngest-host-replace boots carries the trim — `scrape_interval_secs = 900`
# and the EXACT collector set {memory, filesystem} (cpu/disk/load dropped,
# #7577) — in the baked vector.toml's [sources.host_metrics] block. Asserted
# at the PINNED TAG's tree — HEAD's vector.toml is not the image, the pinned
# tag's tree is — and again at HEAD, so a HEAD-side revert reds too. A future
# pin to a pre-trim tag (e.g. vinngest-v1.1.61) reds HERE, before the bake,
# instead of shipping the ~17.8k-rows/day untrimmed set #11602 measured.
#
# Own counted span, own floor — never folded into the GuardA or GuardA3
# inventories (a block inside another span is fungible against it).
GUARDA4_BEFORE="$TOTAL"
GA4_VEC_TAG=""
GA4_HM_TAG=""
if (( GA_TAG_OK == 1 )); then
  GA4_VEC_TAG="$(git -C "$SCRIPT_DIR" show "$GA_TAG_REF:apps/web-platform/infra/vector.toml" 2>/dev/null || true)"
  # Same awk-window idiom as Guard A3's HSJ extraction — scope membership to
  # the host_metrics block, not the whole file. The end pattern stops at the
  # next section header, so the [sources.host_metrics.filesystem] subtable is
  # excluded — the excluded-collector check below reads only the block proper.
  GA4_HM_TAG="$(awk '/^\[sources\.host_metrics\]/{f=1;next} f&&/^\[[a-z]/{f=0} f' <<<"$GA4_VEC_TAG")"
fi
# An unresolvable pinned tag (or a vector.toml absent from its tree) yields an
# EMPTY blob — the named FAIL verdict below, never "nothing to compare, pass".
assert "GuardA4: vector.toml resolves at the pinned tag $GA_TAG_REF (non-empty blob)" \
  "[[ -n \"\$GA4_VEC_TAG\" ]]"
assert "GuardA4: the pinned tag's vector.toml carries the [sources.host_metrics] block" \
  "[[ -n \"\$GA4_HM_TAG\" ]]"
assert "GuardA4: the pinned tag scrapes host_metrics at 900s" \
  "grep -qE '^[[:space:]]*scrape_interval_secs[[:space:]]*=[[:space:]]*900[[:space:]]*\$' <<<\"\$GA4_HM_TAG\""
assert "GuardA4: the pinned tag collectors include \"memory\"" \
  "grep -qF '\"memory\"' <<<\"\$GA4_HM_TAG\""
assert "GuardA4: the pinned tag collectors include \"filesystem\"" \
  "grep -qF '\"filesystem\"' <<<\"\$GA4_HM_TAG\""
assert "GuardA4: the pinned tag collectors exclude cpu/disk/load" \
  "! grep -qE '\"(cpu|disk|load)\"' <<<\"\$GA4_HM_TAG\""
# Exclusions alone do not bound the set: a future "network" collector would
# pass them yet trip the #11602 probe's exact-set read. The literal whole-array
# match is the only assert that pins membership, not just non-membership.
assert "GuardA4: the pinned tag collectors array is literally [\"memory\", \"filesystem\"] (the exact set — no third member)" \
  "grep -qE '^[[:space:]]*collectors[[:space:]]*=[[:space:]]*\[\"memory\",[[:space:]]*\"filesystem\"\][[:space:]]*\$' <<<\"\$GA4_HM_TAG\""

GA4_HM_HEAD="$(awk '/^\[sources\.host_metrics\]/{f=1;next} f&&/^\[[a-z]/{f=0} f' "$SCRIPT_DIR/vector.toml")"
assert "GuardA4: HEAD's vector.toml carries the [sources.host_metrics] block" \
  "[[ -n \"\$GA4_HM_HEAD\" ]]"
assert "GuardA4: HEAD scrapes host_metrics at 900s" \
  "grep -qE '^[[:space:]]*scrape_interval_secs[[:space:]]*=[[:space:]]*900[[:space:]]*\$' <<<\"\$GA4_HM_HEAD\""
assert "GuardA4: HEAD collectors include \"memory\"" \
  "grep -qF '\"memory\"' <<<\"\$GA4_HM_HEAD\""
assert "GuardA4: HEAD collectors include \"filesystem\"" \
  "grep -qF '\"filesystem\"' <<<\"\$GA4_HM_HEAD\""
assert "GuardA4: HEAD collectors exclude cpu/disk/load" \
  "! grep -qE '\"(cpu|disk|load)\"' <<<\"\$GA4_HM_HEAD\""
assert "GuardA4: HEAD collectors array is literally [\"memory\", \"filesystem\"] (the exact set — no third member)" \
  "grep -qE '^[[:space:]]*collectors[[:space:]]*=[[:space:]]*\[\"memory\",[[:space:]]*\"filesystem\"\][[:space:]]*\$' <<<\"\$GA4_HM_HEAD\""

GUARDA4_ASSERTIONS=$(( TOTAL - GUARDA4_BEFORE ))
assert "GuardA4 anti-vacuity: the section ran its full inventory (expected 13, ran $GUARDA4_ASSERTIONS)" \
  "(( GUARDA4_ASSERTIONS == 13 ))"

# =========================================================================================
# Guard D (#7695) — quoted delimiters on generated artifacts
# =========================================================================================
# PROPERTY. Every heredoc that writes a generated host artifact uses a NON-EXPANDING
# delimiter, so no value in its body can be interpolated or executed at render time.
#
# ASSEMBLY IS ONE PASS OVER THE HEREDOC OPERATOR ITSELF, and that is a correction. An earlier
# revision used two greps -- one requiring the redirection `>` BEFORE the `<<` on the line, the
# other anchoring the delimiter word to end-of-line. Their blind spots intersected on the most
# idiomatic forms, and all three of these wrote a generated artifact with live command
# substitution while the section reported green (measured):
#     cat <<A > /etc/default/x          # redirect AFTER the operator
#     { cat <<B; } > /etc/default/x     # compound command
#     tee /etc/default/x <<C            # tee, which the old prose CLAIMED to cover
#     cat > /etc/default/x <<D  # note  # anything after the word hides it from an $ anchor
# So: find every `<<` / `<<-` operator ANYWHERE on a line and classify the delimiter as quoted or
# unquoted. Position of the redirection is not consulted at all, because it is not part of the
# property. `<<<` is neutralised first -- a herestring is not a heredoc and would otherwise be
# read as `<<` followed by `<`.
#
# SCOPED TO THIS ONE FILE. The build workflow's Dockerfile heredoc is legitimately unquoted --
# it must expand ${INNGEST_VERSION} -- so a repo-wide rule reds the build on day one.
#
# THIS GUARD'S GUARANTEE IS CONDITIONAL ON GUARD A BEING GREEN. It reads the WORKING COPY and
# says nothing about the bytes the pinned image actually carries: at vinngest-v1.1.25 this file
# still has the unquoted HEARTBEATEOF that HEAD fixed, so D is green on source while the
# deployed artifact violates its property. Only the composition (A green AND D green) covers the
# running host.
GUARDD_BEFORE="$TOTAL"
GD_SRC="$SCRIPT_DIR/inngest-bootstrap.sh"
assert "GuardD: the bootstrap script is readable" "[[ -r '$GD_SRC' ]]"
# Row 5 / own dispatch: an EXACT count. A pattern that matched nothing must RED reporting
# "0 heredocs found", never certify a scan that inspected nothing.
# THE PERMISSIVE/STRICT SPLIT, and why Guard D needs it as much as Guard A does. An earlier
# revision used ONE regex as both census and classifier, so a delimiter the alternation cannot
# read was subtracted from the inventory AND from the population in the same stroke -- it did not
# red, it disappeared. Measured: `cat > /usr/local/bin/soleur-injected.sh <<7EOF` with `$(id -un)`
# in the body is a live, expanding, root-executed render-time substitution, and it left all eight
# Guard D asserts green with the dispatch still reporting "found 10". A digit-initial delimiter is
# valid bash and is invisible to `[A-Za-z_][A-Za-z0-9_]*`.
#
# So count the OPERATOR permissively and parse the DELIMITER strictly, exactly as Guard A counts
# `COPY` permissively and parses its operands strictly. Any form the classifier cannot read now
# surfaces as "parsed 10 of 11" and reds.
GD_SRC_NOHERE="$(sed 's/<<</\x01/g' "$GD_SRC" 2>/dev/null || true)"
GD_ALL_PERMISSIVE=$(printf '%s\n' "$GD_SRC_NOHERE" | grep -coE '<<-?' || true)
GD_SCAN="$(printf '%s\n' "$GD_SRC_NOHERE" \
           | grep -oE "<<-?[[:space:]]*(\"[^\"]*\"|'[^']*'|[A-Za-z_][A-Za-z0-9_]*)" || true)"
GD_ALL=$(printf '%s\n' "$GD_SCAN" | grep -c . || true)
assert "GuardD dispatch: the operator count is a positive integer (got '$GD_ALL_PERMISSIVE')" \
  "[[ '$GD_ALL_PERMISSIVE' =~ ^[0-9]+$ ]] && (( GD_ALL_PERMISSIVE > 0 ))"
assert "GuardD dispatch: every heredoc operator parsed (parsed $GD_ALL of $GD_ALL_PERMISSIVE)" \
  "(( GD_ALL == GD_ALL_PERMISSIVE ))"
# #5150: two quoted heredocs (RETENTIONUNITEOF, RETENTIONTIMEREOF) raised the inventory 11 -> 13.
# #12007: three quoted heredocs (HKMSCRIPTEOF, HKMUNITEOF, HKMTIMEREOF: the byte-copied SOLEUR_HOST_KERNEL collector and its inngest unit pair) raised it 13 -> 16.
assert "GuardD dispatch: the heredoc scan found the full inventory (found $GD_ALL)" \
  "(( GD_ALL == 16 ))"
# Rows 1-3: the unquoted set. Row 2 (an unquoted delimiter AFTER several compliant ones) is
# why this counts every match rather than inspecting the first.
# Unquoted == the delimiter carries neither ' nor ". Derived from the SAME scan as the
# dispatch, so the two can never disagree about what was inspected.
# SITES, NOT NAMES. `sort -u` collapsed two unquoted heredocs sharing a delimiter into one
# member, so a SECOND `<<DOPPLEREOF` kept the count at 1, kept the name-based exemption satisfied,
# and redirected the content assertion below onto the FIRST body -- letting a live `$(id -un)` sit
# in the real /etc/default/inngest-server heredoc with every Guard D assert green. Measured.
# Count occurrences; dedupe only for the human-readable message.
GD_UNQ_SITES=$(printf '%s\n' "$GD_SCAN" | grep -vE "['\"]" | grep -c . || true)
GD_UNQ_NAMES=$(printf '%s\n' "$GD_SCAN" | grep -vE "['\"]" | sed -E "s/^<<-?[[:space:]]*//" | grep -E '.' | sort -u || true)
GD_UNQ_COUNT=$(printf '%s\n' "$GD_UNQ_NAMES" | grep -c . || true)
assert "GuardD: exactly one unquoted heredoc SITE remains (found $GD_UNQ_SITES)" \
  "(( GD_UNQ_SITES == 1 ))"
assert "GuardD: exactly one unquoted delimiter NAME remains (found $GD_UNQ_COUNT: ${GD_UNQ_NAMES:-none})" \
  "(( GD_UNQ_COUNT == 1 ))"
# THE ONE EXEMPTION, identified by NAME rather than by line. A line-anchored exemption breaks
# on any refactor that moves the write, turning an unrelated edit into a red suite.
#
# WHY DOPPLEREOF STAYS UNQUOTED, AND WHY "FIXING" IT WOULD BE A REGRESSION. It is unquoted
# deliberately, to interpolate $TOKEN and $DOPPLER_PROJECT into the env file. It is wrapped in
# ( umask 0137 && cat > ... ) precisely so the Doppler token never lands in a world-readable
# file even momentarily. A sentinel rewrite writes a temp file and renames it, destroying that
# guarantee -- it would regress CWE-732 to fix nothing. Do not "fix" this.
assert "GuardD: the sole unquoted delimiter is the named exemption (DOPPLEREOF)" \
  "[[ '$(printf '%s' "$GD_UNQ_NAMES" | tr -d '[:space:]')' == 'DOPPLEREOF' ]]"
# Row 4: the exemption grants "may interpolate", NEVER "may execute". The content assertion is
# what keeps it honest and stops it widening silently if that body later gains a backtick.
# The awk below stops at the FIRST DOPPLEREOF body, so it is only a statement about "the"
# exemption while exactly one exists. Pin that first.
GD_EXEMPT_SITES=$(grep -cE '<<-?DOPPLEREOF([[:space:]]|$)' "$GD_SRC" 2>/dev/null || true)
assert "GuardD: the exemption is a single site, so the body assertion cannot be redirected (found $GD_EXEMPT_SITES)" \
  "(( GD_EXEMPT_SITES == 1 ))"
GD_EXEMPT_BODY=$(awk '/<<-?DOPPLEREOF([[:space:]]|$)/{f=1;next} f&&/^[[:space:]]*DOPPLEREOF[[:space:]]*$/{exit} f' "$GD_SRC" 2>/dev/null || true)
GD_EXEMPT_LINES=$(printf '%s\n' "$GD_EXEMPT_BODY" | grep -c . || true)
# FLOOR THE EXTRACTION BEFORE COUNTING IN IT. Measured: rewriting the exemption as `<<-DOPPLEREOF`
# made the old awk match nothing, so the body came back EMPTY and `grep -c` over nothing returned
# 0 -- the assert written to catch an injected $( ) passed while one was sitting in the body.
# An empty extraction is a broken instrument, never a clean result.
assert "GuardD: the exempt body was actually extracted ($GD_EXEMPT_LINES lines)" \
  "(( GD_EXEMPT_LINES >= 3 ))"
GD_EXEC_CHARS=$(printf '%s' "$GD_EXEMPT_BODY" | grep -cE '`|\$\(' || true)
assert "GuardD: the exempt body can interpolate but NOT execute (no backtick, no \$( ) )" \
  "(( GD_EXEC_CHARS == 0 ))"
# H2 (must-PASS, non-canonical): the exempt write itself -- unquoted, the opposite of every
# other delimiter in the file -- must PASS. A real permitted difference, not a fixture.
assert "GuardD H2: the exempt DOPPLEREOF write is present and permitted" \
  "(( \$(grep -cF 'cat > /etc/default/inngest-server <<DOPPLEREOF' '$GD_SRC' || true) == 1 ))"

GUARDD_ASSERTIONS=$(( TOTAL - GUARDD_BEFORE ))
assert "GuardD anti-vacuity: the section ran its full inventory (expected 11, ran $GUARDD_ASSERTIONS)" \
  "(( GUARDD_ASSERTIONS == 11 ))"

# =======================================================================================
# NIC-G1 (#8539) — the private-NIC fallback is present, reloaded, and gates the zot login.
# (The plan names this "Guard 1"; prefixed NIC-G1 here because this file already has a
# Guard 1, #7462.)
#
# PROPERTY. Every rendered inngest user_data carries exactly one fallback `.network` file whose
# [Match] excludes eth0 and non-virtio links, a `networkctl reload` item that runs BEFORE the NIC
# wait, and exactly one NIC-wait call, carrying the templated `${inngest_private_ip}`, placed
# immediately before the FIRST private-net use in runcmd.
#
# WHICH COPY EACH ROW READS. Order, presence and the derived set (rows 1-4, 6-9, 11) read the
# RENDERED + STRIPPED user_data — the bytes that reach the host — produced by
# inngest-userdata-budget.sh (terraform's own templatefile + local.inngest_rationale_strip).
# Order is compared on PARSED runcmd LIST POSITIONS (yaml.safe_load), never line numbers: the zot
# login sits inside a multi-line `- |` item. Row 5 (templated, not literal) is a property of the
# SOURCE the render erases, so it reads cloud-init-inngest.yml raw, anchored on the call
# CONSTRUCT. Row 10 reads inngest-host.tf raw, scoped to the cloud-init-inngest.yml templatefile
# map (the budget render uses its own stub map and cannot see that binding).
#
# THE DERIVED "FIRST PRIVATE-NET USE". Private-net ACTIONS only: `docker login|pull`, or
# curl/nc/ping naming a 10.0.1.x address other than the host's own 10.0.1.40; the NIC-wait call
# line itself is excluded. Config WRITES that merely name the endpoint (the ZOT_EP daemon.json
# write, the soleur-zot-read creds bake) are NOT uses. One narrowing beyond the plan's wording:
# a `docker login|pull` whose target is an explicit PUBLIC hostname (`docker login ghcr.io`) is
# not a private-net use — scored literally, the GHCR login two items above the call would be the
# "first use" and the unchanged file would red. A variable target (`"$ZOT_EP"`, `"$IREF"`) is
# scored as a use, conservatively. It is derived, not assumed to be the zot login, so a future
# item that touches the private net earlier reds row 8.
# =======================================================================================
echo ""
echo "--- NIC-G1 (#8539): private-NIC fallback, reload, and the wait before the first private-net use ---"
NG1_BEFORE="$TOTAL"

# Row 5 (raw source): the call construct carries the template var, never a literal. Anchored on
# the runcmd list-item construct, so a comment naming the helper cannot satisfy it.
NG1_RAW_CALLS=$(grep -cE '^[[:space:]]*-[[:space:]]+/usr/local/bin/soleur-inngest-nic-wait ' "$INNGEST_CI_YML" || true)
NG1_RAW_TEMPLATED=$(grep -cE '^[[:space:]]*-[[:space:]]+/usr/local/bin/soleur-inngest-nic-wait \$\{inngest_private_ip\} \|\| true$' "$INNGEST_CI_YML" || true)
assert "NIC-G1 row5: the one NIC-wait call site passes \${inngest_private_ip}, not a literal (calls $NG1_RAW_CALLS, templated $NG1_RAW_TEMPLATED)" \
  "(( NG1_RAW_CALLS == 1 && NG1_RAW_TEMPLATED == 1 ))"
NG1_RAW_LITERAL=$(grep -v '^[[:space:]]*#' "$INNGEST_CI_YML" | grep -c '10\.0\.1\.40' || true)
assert "NIC-G1 row5: no CODE line of cloud-init-inngest.yml hardcodes 10.0.1.40 (found $NG1_RAW_LITERAL)" \
  "(( NG1_RAW_LITERAL == 0 ))"

# Row 10 (raw .tf): the templatefile map for cloud-init-inngest.yml binds the key to the single
# definition, local.inngest_private_ip. Scoped to that map so the `locals` literal and every
# other root's map cannot satisfy it.
NG1_TF_MAP="$(awk '/templatefile\("\$\{path\.module\}\/cloud-init-inngest\.yml"/ { f = 1 } f { print } f && /^[[:space:]]*\}\), local\.inngest_rationale_strip/ { exit }' "$SCRIPT_DIR/inngest-host.tf")"
NG1_TF_MAP_LINES=$(printf '%s\n' "$NG1_TF_MAP" | grep -c . || true)
NG1_TF_KEY=$(printf '%s\n' "$NG1_TF_MAP" | grep -cE '^[[:space:]]*inngest_private_ip[[:space:]]*=' || true)
NG1_TF_BOUND=$(printf '%s\n' "$NG1_TF_MAP" | grep -cE '^[[:space:]]*inngest_private_ip[[:space:]]*=[[:space:]]*local\.inngest_private_ip[[:space:]]*$' || true)
assert "NIC-G1 row10: the cloud-init-inngest.yml map binds inngest_private_ip = local.inngest_private_ip exactly once (map $NG1_TF_MAP_LINES lines, key $NG1_TF_KEY, bound $NG1_TF_BOUND)" \
  "(( NG1_TF_MAP_LINES >= 20 && NG1_TF_KEY == 1 && NG1_TF_BOUND == 1 ))"

# The rendered rows below run against inngest-userdata-budget.sh's STUB variable map, whose
# inngest_private_ip is a hand-written literal. Nothing compared it to the Terraform local, so
# changing local.inngest_private_ip to 10.0.1.41 left all 15 rendered rows GREEN while the bytes
# that boot the host carried the other address -- and check.py's own OWN_IP then excluded the
# wrong one. Measured at review. Pin the two copies to each other.
NG1_TF_IP=$(grep -oE '^[[:space:]]*inngest_private_ip[[:space:]]*=[[:space:]]*"[0-9.]+"' "$SCRIPT_DIR/inngest-host.tf" \
  | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | sed -n '1p' || true)
NG1_STUB_IP=$(grep -oE 'inngest_private_ip[[:space:]]*=[[:space:]]*"[0-9.]+"' "$SCRIPT_DIR/inngest-userdata-budget.sh" \
  | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | sed -n '1p' || true)
assert "NIC-G1 row10b: the budget stub's inngest_private_ip equals local.inngest_private_ip (tf=${NG1_TF_IP:-none} stub=${NG1_STUB_IP:-none})" \
  "[[ -n \"\$NG1_TF_IP\" && \"\$NG1_TF_IP\" == \"\$NG1_STUB_IP\" ]]"

# EMIT/ROUTE LOCKSTEP (#8539, mirroring nic-wait-gate.test.sh for the web host). An emitted
# stage that matches no alert filter is not a smaller version of observability -- it is the
# silence the emit was built to end. And the inverse matters here too: these two stage names are
# REUSED verbatim from web-1, and the rule they match carries no host condition, so the inngest
# host inherits its routing. That inheritance is the intended behaviour and must not be silently
# broken by a future edit to either side. Anchored on the HCL tagged_event CONSTRUCT, so the
# rule file's own prose cannot satisfy it.
NG1_ALERTS="$SCRIPT_DIR/sentry/issue-alerts.tf"
assert "NIC-G1 route: the Sentry issue-alert config is present" "[[ -f \"\$NG1_ALERTS\" ]]"
for _stage in private_nic_timeout private_nic_probe_fault; do
  _n=$(grep -cE "tagged_event[[:space:]]*=[[:space:]]*\{[^}]*key[[:space:]]*=[[:space:]]*\"stage\"[^}]*value[[:space:]]*=[[:space:]]*\"${_stage}\"" "$NG1_ALERTS" || true)
  assert "NIC-G1 route: stage '$_stage' is a live tagged_event filter, not prose (found $_n)" \
    "(( _n >= 1 ))"
  _m=$(grep -cE "^[[:space:]]*emit ${_stage}( |$)" "$INNGEST_CI_YML" || true)
  assert "NIC-G1 route: stage '$_stage' is actually emitted by the inngest helper (found $_m)" \
    "(( _m >= 1 ))"
done

NG1_RAW_ASSERTIONS=$(( TOTAL - NG1_BEFORE ))
assert "NIC-G1 anti-vacuity (raw rows): the section ran its full inventory (expected 9, ran $NG1_RAW_ASSERTIONS)" \
  "(( NG1_RAW_ASSERTIONS == 9 ))"

# Rendered rows. Tool-gated on terraform (the render is terraform's own templatefile), so the
# block is bracketed into COND_ASSERTIONS per the contract at the top of this file.
_COND_BEFORE=$TOTAL
if command -v terraform >/dev/null 2>&1; then
  NG1_DIR="$(mktemp -d -t nicg1-XXXXXX)"
  # Extends the Guard 1b trap rather than replacing it: a bare `rm -rf "$NG1_DIR"` here leaked
  # the five temp files above on every run wherever terraform is installed.
  trap 'rm -f "$SNIPPET_FILE" "$DED_CODE_FILE" "$DED_BLOCK_FILE" "$ARM_ZOT" "$ARM_FB"; rm -rf "$NG1_DIR"; _soleur_scratch_cleanup || true' EXIT
  NG1_RENDER="$NG1_DIR/rendered.yml"
  bash "$SCRIPT_DIR/inngest-userdata-budget.sh" "$NG1_RENDER" > "$NG1_DIR/budget.log" 2>&1 || true
  NG1_RENDER_BYTES=$(wc -c < "$NG1_RENDER" 2>/dev/null | tr -cd '0-9' || true)
  NG1_RENDER_BYTES=${NG1_RENDER_BYTES:-0}
  assert "NIC-G1 dispatch: the stripped render was produced ($NG1_RENDER_BYTES B)" \
    "(( NG1_RENDER_BYTES > 0 ))"
  # #12742: DD-R1..DD-R6 read the template SOURCE. This row parses what terraform renders, as
  # cloud-init will: exactly one runcmd item installs the CLI, its lines are the pinned ones (byte
  # for byte after indentation), and no write_files entry shadows a command it runs.
  # A `%{ if }`/`%{ for }` wrapper, a folded `- >` scalar or a dropped `- |` marker all change that.
  NG1_DD=$(python3 -I - "$NG1_RENDER" <<'PY' 2>/dev/null || true
import re, sys, yaml
try:
    d = yaml.safe_load(open(sys.argv[1])) or {}
except Exception:
    d = {}
rc = d.get("runcmd") if isinstance(d, dict) else None
items = [x for x in (rc or []) if isinstance(x, str) and re.search(r"doppler\.tar\.gz|/usr/local/bin/doppler|DopplerHQ", x)]
want = [r'DOPPLER_VERSION="[0-9]+\.[0-9]+\.[0-9]+"', r'DOPPLER_SHA256="[0-9a-f]{64}"',
        re.escape('curl -fsSL -m 60 --retry 5 --retry-all-errors "https://github.com/DopplerHQ/cli/releases/download/${DOPPLER_VERSION}/doppler_${DOPPLER_VERSION}_linux_') + r"(amd64|arm64)" + re.escape('.tar.gz" -o /tmp/doppler.tar.gz'),
        re.escape('echo "${DOPPLER_SHA256}  /tmp/doppler.tar.gz" | sha256sum -c - && tar xzf /tmp/doppler.tar.gz -C /usr/local/bin doppler'),
        re.escape("ln -sf /usr/local/bin/doppler /usr/bin/doppler"),
        re.escape("command -v doppler >/dev/null 2>&1 \\"),
        re.escape('&& /usr/local/bin/inngest-boot-phone-home.sh doppler-cli-installed "$(doppler --version 2>/dev/null | head -1)" \\'),
        re.escape("|| /usr/local/bin/inngest-boot-phone-home.sh doppler-cli-install-FAILED")]
wf = d.get("write_files") if isinstance(d, dict) else None
shadow = [w for w in (wf if isinstance(wf, list) else []) if isinstance(w, dict) and re.fullmatch(
    r"/(usr/(local/)?)?s?bin/(curl|tar|gzip|sha256sum|ln|head|doppler|sh|dash|env)|.*/\.curlrc",
    str(w.get("path", "")))]
if len(items) != 1:
    print(f"items={len(items)} shadows={len(shadow)}")
else:
    kept = [l.lstrip() for l in items[0].rstrip("\n").split("\n")]
    ok = len(kept) == len(want) and all(re.fullmatch(w, k) for w, k in zip(want, kept))
    print("items=1 " + ("ok" if ok else "differs") + f" shadows={len(shadow)}")
PY
)
  assert "NIC-G1 render (#12742): exactly one rendered runcmd item installs the Doppler CLI, and it is the pinned one (got: ${NG1_DD:-missing})" \
    "[[ \"\$NG1_DD\" == 'items=1 ok shadows=0' ]]"
  # The checker emits KEY=VALUE facts (shell-safe tokens only); every assertion below reads one.
  cat > "$NG1_DIR/check.py" <<'PY'
import re, sys, yaml
EXPECTED_FALLBACK = (
    "[Match]\nDriver=virtio_net\nName=!eth0\n\n[Link]\nRequiredForOnline=no\n\n"
    "[Network]\nDHCP=ipv4\nLinkLocalAddressing=no\nIPv6AcceptRA=no\n\n"
    "[DHCPv4]\nUseMTU=yes\nUseDNS=no\nUseDomains=no\nUseHostname=no\nUseNTP=no\n"
    "SendHostname=no\nRouteMetric=1024\n"
)
OWN_IP = "10.0.1.40"
try:
    d = yaml.safe_load(open(sys.argv[1])) or {}
except Exception:
    d = {}
if not isinstance(d, dict):
    d = {}
rc = d.get("runcmd") or []
wf = d.get("write_files") or []
def text(x):
    if isinstance(x, list):
        return " ".join(str(y) for y in x)
    return str(x)
def code(t):
    return [l for l in t.split("\n") if l.strip() and not l.lstrip().startswith("#")]
SCRIPTS = {str(w.get("path", "")): str(w.get("content", ""))
           for w in wf if isinstance(w, dict)}
INVOKE = re.compile(r"(^|[\s;&|(])(/usr/local/bin/[A-Za-z0-9._-]+)(\s|$)")
# #8562: a runcmd item can reach the private net INDIRECTLY, by starting a write_files unit whose
# ExecStart is a write_files script (soleur-inngest-provision.service runs the zot login and
# pull). Resolve `systemctl start|restart [--no-block] X.service` (and `enable --now`) to that
# unit's ExecStart script, so the start item is scored as the use it causes.
UNIT_EXEC = {}
for w in wf:
    if isinstance(w, dict) and re.match(r"^/etc/systemd/system/[^/]+\.service$", str(w.get("path", ""))):
        for l in str(w.get("content", "")).split("\n"):
            m = re.match(r"^\s*ExecStart=(\S+)", l)
            if m:
                UNIT_EXEC[str(w["path"]).rsplit("/", 1)[-1]] = m.group(1)
SYSTEMCTL_START = re.compile(r"\bsystemctl\b(?=.*\b(start|restart|try-restart|reload-or-restart)\b|.*\benable\b.*--now)[^\n]*?\b([A-Za-z0-9@._-]+\.service)\b")
def expand(t):
    seen, body = set(), [t]
    for l in t.split("\n"):
        for m in INVOKE.finditer(l):
            q = m.group(2)
            if q in SCRIPTS and q not in seen and q != "/usr/local/bin/soleur-inngest-nic-wait":
                seen.add(q)
                body.append(SCRIPTS[q])
        m = SYSTEMCTL_START.search(l)
        if m and not l.lstrip().startswith("#"):
            q = UNIT_EXEC.get(m.group(2), "")
            if q in SCRIPTS and q not in seen:
                seen.add(q)
                # The unit's own reboot-path NIC re-check (it calls the helper only when the address
                # is absent) is the UNIT's wait, not a runcmd call site: rows 1/4/5 are about runcmd.
                body.append("\n".join(x for x in SCRIPTS[q].split("\n")
                                      if not re.search(r"(^|[\s;&|(])/usr/local/bin/soleur-inngest-nic-wait(\s|$)", x)))
    return "\n".join(body)
BOOTN = len(d.get("bootcmd") or [])
items = [expand(text(x)) for x in (d.get("bootcmd") or [])] + [expand(text(x)) for x in rc]
CALL = re.compile(r"(^|[\s;&|(])(/usr/local/bin/)?soleur-inngest-nic-wait(\s|$)")
RELOAD = re.compile(r"^\s*networkctl\s+reload(\s|$)")
DOCKER = re.compile(r"\bdocker\b(?:\s+--?[^\s]+(?:\s+[^\s-][^\s]*)?)*\s+(?:image\s+|manifest\s+)?(login|pull|push|inspect)\b(.*)")
PROBE = re.compile(r"(^|[\s;&|(`$]|/)(curl|wget|nc|ncat|netcat|ping|ping6|getent|nslookup|dig|host|openssl|redis-cli|psql|mysql|mongosh|skopeo|crane|podman|nerdctl|rsync|scp|sftp|telnet|socat|nmap|showmount|mount\.nfs)(\s|$)")
ADDR = re.compile(r"(?<![0-9.])10\.0\.[0-9]{1,3}\.[0-9]{1,3}(?![0-9])")
PUBLIC = re.compile(r"^(ghcr\.io|docker\.io|registry-1\.docker\.io|index\.docker\.io|quay\.io|public\.ecr\.aws)([/:].*)?$")
VARTGT = re.compile(r"\$\{?(ZOT[A-Z_]*|[A-Z_]*ZOT|[A-Z_]*REGISTRY[A-Z_]*|[A-Z_]*ENDPOINT|Z?IREF|[A-Z_]*PRIVATE[A-Z_]*|SDK_URL)\b")
VALUE_FLAGS = {"-u", "--username", "-p", "--password", "--config", "-c"}


def docker_target(rest):
    skip = False
    for tok in rest.split():
        if skip:
            skip = False
            continue
        if tok in VALUE_FLAGS:
            skip = True
            continue
        if tok.startswith("-"):
            continue
        return tok.strip("\"'")
    return ""
calls, reloads, uses, config_writes = [], [], [], []
scanned = 0
for i, t in enumerate(items):
    scanned += 1
    is_use = False
    for l in code(t):
        if CALL.search(l):
            calls.append((i, l.strip()))
            continue
        if RELOAD.search(l):
            reloads.append(i)
        m = DOCKER.search(l)
        if m and not PUBLIC.match(docker_target(m.group(2))):
            is_use = True
        if PROBE.search(l) and (any(a != OWN_IP for a in ADDR.findall(l))
                                or VARTGT.search(l)):
            is_use = True
    if is_use:
        uses.append(i)
    elif any(a != OWN_IP for a in ADDR.findall(t)):
        config_writes.append(i)
# report every position in runcmd space so the adjacency row is unchanged by the bootcmd scan
calls = [(i - BOOTN, l) for i, l in calls]
reloads = [i - BOOTN for i in reloads]
uses = [i - BOOTN for i in uses]
config_writes = [i - BOOTN for i in config_writes]
call_pos = calls[0][0] if calls else -1
first_use = uses[0] if uses else -1
out = {
    "ITEMS": len(items) - BOOTN,
    "SCANNED": scanned - BOOTN,
    "CALLS": len(calls),
    "CALL_POS": call_pos,
    "CALL_EXACT": int(len(calls) == 1 and calls[0][1] == "/usr/local/bin/soleur-inngest-nic-wait " + OWN_IP + " || true"),
    "RELOADS": len(reloads),
    "RELOAD_POS": reloads[0] if reloads else -1,
    "USES": len(uses),
    "FIRST_USE": first_use,
    "USES_BEFORE_CALL": sum(1 for u in uses if call_pos < 0 or u < call_pos),
    "FIRST_USE_IS_ZOT_LOGIN": int(first_use >= 0 and 'docker login "$ZOT_EP"' in items[first_use]),
    "CONFIG_WRITES_BEFORE_CALL": sum(1 for c in config_writes if 0 <= call_pos and c < call_pos),
}
# Everything that can change what networkd does. /run and /usr/lib outrank /etc for the same
# basename, a `.network.d/*.conf` drop-in overrides the parent wholesale, and a `.link`
# renames the very link the fallback's [Match] is written against.
NETD = re.compile(r"^/(etc|run|usr/lib)/systemd/network/.+")
netd_all = [str(w.get("path", "")) for w in wf
            if isinstance(w, dict) and NETD.match(str(w.get("path", "")))]
nets = [w for w in wf if isinstance(w, dict)
        and re.match(r"^/etc/systemd/network/[^/]+\.network$", str(w.get("path", "")))]
netd_other = [q for q in netd_all
              if q != "/etc/systemd/network/99-soleur-private-fallback.network"]
out["NETWORK_FILES"] = len(nets)
out["NETD_OTHER"] = len(netd_other)
fb = nets[0] if len(nets) == 1 else {}
base = str(fb.get("path", "")).rsplit("/", 1)[-1]
out["FB_NAME_OK"] = int(base == "99-soleur-private-fallback.network")
out["FB_OWNER"] = str(fb.get("owner", "none")).replace(" ", "_") or "none"
out["FB_MODE"] = str(fb.get("permissions", "none")) or "none"
content = str(fb.get("content", ""))
match, sect = [], None
for l in content.split("\n"):
    s = l.strip()
    if s.startswith("[") and s.endswith("]"):
        sect = s
        continue
    if sect == "[Match]" and s:
        match.append(s)
out["MATCH_OK"] = int(match == ["Driver=virtio_net", "Name=!eth0"])
out["FB_BYTES_EQ"] = int(content == EXPECTED_FALLBACK)
helpers = [w for w in wf if isinstance(w, dict) and w.get("path") == "/usr/local/bin/soleur-inngest-nic-wait"]
out["HELPERS"] = len(helpers)
hp = helpers[0] if len(helpers) == 1 else {}
out["HELPER_OWNER"] = str(hp.get("owner", "none")).replace(" ", "_") or "none"
out["HELPER_MODE"] = str(hp.get("permissions", "none")) or "none"
for k, v in out.items():
    print("%s=%s" % (k, v))
PY
  declare -A NG1=()
  while IFS='=' read -r _k _v; do
    if [[ "$_k" =~ ^[A-Z_]+$ ]]; then NG1[$_k]="$_v"; fi
  done < <(python3 "$NG1_DIR/check.py" "$NG1_RENDER" 2>"$NG1_DIR/check.err" || true)
  NG1_ITEMS=${NG1[ITEMS]:-0};           NG1_SCANNED=${NG1[SCANNED]:--1}
  NG1_CALLS=${NG1[CALLS]:-0};           NG1_CALL_POS=${NG1[CALL_POS]:--1}
  NG1_CALL_EXACT=${NG1[CALL_EXACT]:-0}
  NG1_RELOADS=${NG1[RELOADS]:-0};       NG1_RELOAD_POS=${NG1[RELOAD_POS]:--1}
  NG1_USES=${NG1[USES]:-0};             NG1_FIRST_USE_POS=${NG1[FIRST_USE]:--1}
  NG1_USES_BEFORE_CALL=${NG1[USES_BEFORE_CALL]:--1}
  NG1_FIRST_USE_IS_ZOT=${NG1[FIRST_USE_IS_ZOT_LOGIN]:-0}
  NG1_CONFIG_WRITES=${NG1[CONFIG_WRITES_BEFORE_CALL]:-0}
  NG1_NETWORK_FILES=${NG1[NETWORK_FILES]:-0}; NG1_FB_NAME_OK=${NG1[FB_NAME_OK]:-0}
  NG1_NETD_OTHER=${NG1[NETD_OTHER]:--1}
  NG1_FB_OWNER=${NG1[FB_OWNER]:-none};  NG1_FB_MODE=${NG1[FB_MODE]:-none}
  NG1_MATCH_OK=${NG1[MATCH_OK]:-0};     NG1_FB_BYTES_EQ=${NG1[FB_BYTES_EQ]:-0}
  NG1_HELPERS=${NG1[HELPERS]:-0}
  NG1_HELPER_OWNER=${NG1[HELPER_OWNER]:-none}; NG1_HELPER_MODE=${NG1[HELPER_MODE]:-none}

  # Row 9 / own dispatch: an empty runcmd is a broken instrument, never a clean result. Every
  # item must have gone through the derived-set scan.
  assert "NIC-G1 anti-vacuity: $NG1_ITEMS runcmd items were scanned (must be > 0)" \
    "(( NG1_ITEMS > 0 ))"
  # The fallback is only the fallback if nothing else in write_files can outrank or override it.
  # /run and /usr/lib beat /etc for the same basename, a .network.d/*.conf drop-in overrides the
  # parent wholesale, and a .link renames the link the [Match] targets. All five shapes were
  # GREEN before this row (review, measured).
  assert "NIC-G1 row7b: write_files delivers NO other networkd file that could shadow the fallback (found $NG1_NETD_OTHER)" \
    "(( NG1_NETD_OTHER == 0 ))"
  # Row 4: exactly one NIC-wait call, and it is the exact rendered construct.
  assert "NIC-G1 row4: runcmd carries exactly ONE NIC-wait call (found $NG1_CALLS)" \
    "(( NG1_CALLS == 1 ))"
  assert "NIC-G1 row4: the call renders as '/usr/local/bin/soleur-inngest-nic-wait 10.0.1.40 || true'" \
    "(( NG1_CALL_EXACT == 1 ))"
  # Row 3: presence of the reload (a delete, distinct from the reorder in row 2).
  assert "NIC-G1 row3: runcmd carries exactly ONE networkctl reload item (found $NG1_RELOADS)" \
    "(( NG1_RELOADS == 1 ))"
  # Row 2: order of the reload against the call, by list position.
  assert "NIC-G1 row2: networkctl reload (pos $NG1_RELOAD_POS) runs BEFORE the NIC-wait call (pos $NG1_CALL_POS)" \
    "(( NG1_RELOAD_POS >= 0 && NG1_RELOAD_POS < NG1_CALL_POS ))"
  # Row 1: placement, by list position. THE ORDER COMPARISON the battery's harness row neuters.
  # #8562 RE-POINT: the first private-net use is no longer the zot-login ITEM right after the call;
  # it is the runcmd item that STARTS soleur-inngest-provision.service (resolved to its script
  # above), which sits at the end of runcmd behind the deploy-user and env-file items. So the
  # property is "the call precedes the first use", not adjacency; row 8 (no use before the call)
  # and AC2 (the first use IS the unit start, carrying the zot login) pin the rest.
  assert "NIC-G1 row1: the NIC-wait call (pos $NG1_CALL_POS) precedes the first private-net use (pos $NG1_FIRST_USE_POS)" \
    "(( NG1_CALL_POS >= 0 && NG1_CALL_POS < NG1_FIRST_USE_POS ))"
  # Row 8: the derived set. No private-net ACTION may precede the call.
  assert "NIC-G1 row8: no private-net action precedes the NIC-wait call ($NG1_USES uses derived, $NG1_USES_BEFORE_CALL before the call)" \
    "(( NG1_USES > 0 && NG1_USES_BEFORE_CALL == 0 ))"
  assert "NIC-G1 AC2: the first private-net use is the zot login (docker login \"\$ZOT_EP\"), reached through the start of the provision unit" \
    "(( NG1_FIRST_USE_IS_ZOT == 1 ))"
  # Must-PASS (ii), made non-vacuous: the endpoint-naming config writes DO precede the call and
  # were scanned and NOT scored as uses. If this count drops to 0 the exclusion is untested.
  assert "NIC-G1 must-PASS: >= 2 endpoint-naming config writes precede the call and are not uses (found $NG1_CONFIG_WRITES)" \
    "(( NG1_CONFIG_WRITES >= 2 ))"
  # Rows 6, 7, 11 and the write_files mode/owner asserts.
  assert "NIC-G1 row7: exactly one networkd file in write_files, named 99-soleur-private-fallback.network (sorts after 10-netplan-*) (files $NG1_NETWORK_FILES)" \
    "(( NG1_NETWORK_FILES == 1 && NG1_FB_NAME_OK == 1 ))"
  assert "NIC-G1 row6: the fallback [Match] is exactly Driver=virtio_net + Name=!eth0" \
    "(( NG1_MATCH_OK == 1 ))"
  assert "NIC-G1 row11: the fallback content equals the Phase 2 block byte-for-byte" \
    "(( NG1_FB_BYTES_EQ == 1 ))"
  assert "NIC-G1 write_files: the fallback .network is root:root 0644 (got $NG1_FB_OWNER $NG1_FB_MODE)" \
    "[[ \"\$NG1_FB_OWNER\" == 'root:root' && \"\$NG1_FB_MODE\" == '0644' ]]"
  assert "NIC-G1 write_files: /usr/local/bin/soleur-inngest-nic-wait is delivered once, root:root 0755 (count $NG1_HELPERS, got $NG1_HELPER_OWNER $NG1_HELPER_MODE)" \
    "(( NG1_HELPERS == 1 )) && [[ \"\$NG1_HELPER_OWNER\" == 'root:root' && \"\$NG1_HELPER_MODE\" == '0755' ]]"

  NG1_RENDER_ASSERTIONS=$(( TOTAL - _COND_BEFORE ))
  assert "NIC-G1 anti-vacuity (rendered rows): the section ran its full inventory (expected 17, ran $NG1_RENDER_ASSERTIONS)" \
    "(( NG1_RENDER_ASSERTIONS == 17 ))"
  rm -rf "$NG1_DIR"
else
  echo "  SKIP: terraform not installed (NIC-G1 rendered rows skipped — CI deploy-script-tests provides it via setup-terraform)"
fi
COND_ASSERTIONS=$(( COND_ASSERTIONS + TOTAL - _COND_BEFORE ))

# =======================================================================================
# GUARD 4 (#8036 item 1d) — a zot miss is TERMINAL and LOUD on the dedicated inngest host
# =======================================================================================
# PROPERTY. A failed zot attempt is retried up to 3 attempts 5s apart, except a timeout (rc 124),
# which is final after one; a success on any attempt is a hit, never a fatal. On any terminal
# bootstrap-pull failure (retries exhausted, a timeout, or no endpoint baked)
# the host emits `inngest_pull_fatal` to Better Stack (phone-home) AND to Sentry at level FATAL
# (soleur-boot-emit) BEFORE it exits non-zero; the exit ends the whole ATTEMPT (#8562: the block
# is now the script soleur-inngest-provision.service runs, and a non-zero exit from its top-level
# shell is what makes the unit retry — an `exit` in a subshell would let the next line run); and
# no further pull/create/run, in any docker spelling, is attempted — there is no second registry,
# and every pull is of the zot ref.
# A phone-home that fails must not cost the Sentry emit (both calls are `|| true` under set -e).
#
# WHY EXECUTED, NOT GREPPED. The property is about ORDER and LIFETIME. A grep sees that an emit
# line and an `exit` line exist; it cannot see the emit placed after the exit, an exit inside a
# subshell whose status is swallowed, or a fall-through into `docker create`. So the pull is
# taken from the TERRAFORM-RENDERED + STRIPPED user_data (inngest-userdata-budget.sh — the bytes
# that reach the host). #8562 RE-POINT: it is sliced from the write_files entry
# /usr/local/bin/soleur-inngest-provision (the script the unit runs; no runcmd item may carry the
# pull any more) from its first line through the `docker create --name
# soleur-inngest-bootstrap-extract` line, path-rewritten into a scratch root (one simultaneous
# pass; /var/lib/ and /tmp/ added for the script's state and staging paths), followed by a
# sentinel line standing for "any later script byte", and run under /bin/sh with stubbed
# docker/doppler/timeout/soleur-boot-emit/phone-home/redact that write one call log. The script's
# environment is the one its unit supplies (HOME + DOPPLER_TOKEN + DOPPLER_CONFIG_DIR), and the
# isolation self-check that now precedes the pull runs against a doppler stub that admits.
# Tier A of cloud-init-inngest-provision-unit.test.sh runs the WHOLE script; this row set keeps
# its focus on the pull arms.
#
# The colocated web-host block (cloud-init.yml, gated off by web_colocate_inngest=false) is the
# web template's own suite's concern; this section covers the dedicated host.
_COND_BEFORE=$TOTAL
if command -v terraform >/dev/null 2>&1; then
  echo ""
  echo "--- Guard 4 (#8036 1d): a zot miss is terminal and loud (executed rendered pull item) ---"
  G4_DIR="$(mktemp -d -t g4pull-XXXXXX)"
  G4_RENDER="$G4_DIR/rendered.yml"
  G4_FX="$G4_DIR/fx"
  assert_fixture_dir "$G4_DIR"
  bash "$SCRIPT_DIR/inngest-userdata-budget.sh" "$G4_RENDER" > "$G4_DIR/budget.log" 2>&1 || true
  # Slice + rewrite. Prints G4_ITEMS=<n> G4_SLICE_LINES=<n>; writes item.sh only on a clean slice.
  # G4_ITEMS counts the carriers of the pull: the write_files provision script (must be 1) PLUS
  # any runcmd item still carrying it (must be 0), so a pull restored to runcmd reds the dispatch.
  G4_FACTS="$(python3 - "$G4_RENDER" "$G4_DIR" "$G4_FX" 2>"$G4_DIR/slice.err" <<'PY' || true
import re, sys, yaml
try:
    d = yaml.safe_load(open(sys.argv[1])) or {}
except Exception:
    d = {}
d = d if isinstance(d, dict) else {}
rc = d.get("runcmd") or []
wf = [w for w in (d.get("write_files") or []) if isinstance(w, dict)
      and w.get("path") == "/usr/local/bin/soleur-inngest-provision"]
carriers = [str(w.get("content", "")) for w in wf] + [x for x in rc if isinstance(x, str)]
items = [x for x in carriers
         if "soleur-inngest-bootstrap-extract" in x and re.search(r"^\s*IREF=", x, re.M)]
print("G4_ITEMS=%d" % len(items))
if len(items) != 1 or len(wf) != 1 or items[0] != str(wf[0].get("content", "")):
    print("G4_SLICE_LINES=0"); sys.exit(0)
lines = items[0].split("\n")
end = next((i for i, l in enumerate(lines)
            if re.match(r'^\s*(cid="\$\()?docker create --name soleur-inngest-bootstrap-extract ', l)), -1)
if end < 0:
    print("G4_SLICE_LINES=0"); sys.exit(0)
fx = sys.argv[3]
body = "\n".join(lines[:end + 1]) + "\n"
table = {"/usr/local/bin/": fx + "/bin/", "/etc/default/": fx + "/etc/", "/var/log/": fx + "/log/",
         "/run/": fx + "/run/", "/var/lib/": fx + "/lib/", "/tmp/": fx + "/tmp/"}
# ONE simultaneous pass: a sequential replace would rewrite inside an already-substituted
# fixture path (the /tmp/ pair matching the scratch root's own /tmp/...).
body = re.sub("|".join(re.escape(k) for k in sorted(table, key=len, reverse=True)), lambda m: table[m.group(0)], body)
# tee, not an append redirect: the fixture-relative scanner cannot see a heredoc inside $(...)
# and would read a redirect in this Python string as a shell write.
body += 'echo ATTEMPT_CONTINUED | tee -a "$G4_LOG" >/dev/null\n'
open(sys.argv[2] + "/item.sh", "w").write(body)
print("G4_SLICE_LINES=%d" % (end + 1))
PY
)"
  G4_ITEMS="$(sed -n 's/^G4_ITEMS=//p' <<<"$G4_FACTS")"; G4_ITEMS="${G4_ITEMS:-0}"
  G4_SLICE_LINES="$(sed -n 's/^G4_SLICE_LINES=//p' <<<"$G4_FACTS")"; G4_SLICE_LINES="${G4_SLICE_LINES:-0}"
  # The shell cloud-init uses. `dash` where present (Ubuntu's /bin/sh), else sh.
  G4_SH="$(command -v dash || command -v sh)"
  mkdir -p "$G4_FX/bin"
  # G4_PULL_RC is a LIST of per-attempt exit codes ("1 0" = fail, then succeed); the Nth pull
  # takes the Nth entry and the last entry repeats. The stub normalizes the spellings docker
  # accepts for a pull (`--config DIR`, `image pull`), so a pull the item hides behind one of them
  # consumes an attempt and is logged like any other — it cannot slip past the counters below.
  cat > "$G4_FX/bin/docker" <<'STUB'
#!/bin/sh
printf 'docker %s\n' "$*" >> "$G4_LOG"
[ "$1" = --config ] && shift 2
case "$1" in image|container) shift ;; esac
case "$1" in
  pull)
    n=$(cat "$G4_LOG.pulls" 2>/dev/null || echo 0); n=$((n + 1))
    echo "$n" > "$G4_LOG.pulls"
    i=0; r=0
    for r in ${G4_PULL_RC:-0}; do i=$((i + 1)); [ "$i" -ge "$n" ] && break; done
    exit "$r" ;;
esac
exit 0
STUB
  # The retry's back-off, logged instead of slept: the call log is the evidence of the spacing.
  cat > "$G4_FX/bin/sleep" <<'STUB'
#!/bin/sh
printf 'sleep %s\n' "$*" >> "$G4_LOG"
exit 0
STUB
  cat > "$G4_FX/bin/timeout" <<'STUB'
#!/bin/sh
shift
exec "$@"
STUB
  cat > "$G4_FX/bin/soleur-boot-emit" <<'STUB'
#!/bin/sh
printf 'emit %s\n' "$*" >> "$G4_LOG"
exit 0
STUB
  cat > "$G4_FX/bin/inngest-boot-phone-home.sh" <<'STUB'
#!/bin/sh
printf 'phone %s\n' "$*" >> "$G4_LOG"
[ -n "${G4_PH_FAIL:-}" ] && [ "$1" = "$G4_PH_FAIL" ] && exit 3
exit 0
STUB
  printf '#!/bin/sh\ncat\n' > "$G4_FX/bin/inngest-redact.sh"
  # #8562: the isolation self-check now runs in the same script, BEFORE the pull. The stub runs
  # the check's heredoc for real (`doppler run … -- bash -s`) and answers its name listing with
  # the dark 6-name set (floor raised 5→6 by #10390 defect 3: INNGEST_CONFIG_DIGEST is an
  # admitted member, so the stub serves it — a 5-name set FATALs under the new floor and the
  # pull arms would be scored for a reason that is not their row), so the check PASSES and the
  # pull arms are what these rows exercise.
  cat > "$G4_FX/bin/doppler" <<'STUB'
#!/bin/sh
printf 'dop''pler %s\n' "$1" >> "$G4_LOG"
case "$1" in
  run) while [ "$#" -gt 0 ] && [ "$1" != -- ]; do shift; done; shift; exec "$@" ;;
  secrets) [ "$2" = --only-names ] && printf '{"INNGEST_SIGNING_KEY":{},"INNGEST_EVENT_KEY":{},"INNGEST_REDIS_PASSWORD":{},"INNGEST_POSTGRES_URI":{},"BETTERSTACK_LOGS_TOKEN":{},"INNGEST_CONFIG_DIGEST":{}}\n' ;;
esac
exit 0
STUB
  printf '#!/bin/sh\nexit 0\n' > "$G4_FX/bin/inngest-bs-token-restage.sh"
  # #8562 review: the script re-checks the private address before the zot login (the reboot path
  # has no runcmd NIC wait). Present here, so the helper is never called and the pull arms run.
  printf '#!/bin/sh\nprintf "3: enp7s0    inet 10.0.1.40/32 scope global enp7s0\\n"\n' > "$G4_FX/bin/ip"
  printf '#!/bin/sh\nexit 0\n' > "$G4_FX/bin/soleur-inngest-nic-wait"
  chmod +x "$G4_FX/bin/"*
  # g4_run <scenario> <endpoint> <pull rc list> <phone-home stage that fails, or ''>; echoes the
  # rc. env -i: the item sources files and reads variables; nothing from this shell may leak in.
  g4_run() {
    local n="$1"
    assert_fixture_dir "$G4_FX"
    rm -rf "${G4_FX:?}/run" "${G4_FX:?}/etc" "${G4_FX:?}/log" "${G4_FX:?}/tmp" "${G4_FX:?}/lib"
    mkdir -p "$G4_FX/run" "$G4_FX/etc" "$G4_FX/log" "$G4_FX/tmp" "$G4_FX/lib"
    # (#8562: the retired /run/soleur-inngest-doppler.ok sentinel fixture is gone — the script
    # re-proves isolation every attempt and reads no sentinel.)
    printf 'bs-token' > "$G4_FX/run/inngest-bs-logs-token"
    printf 'ZOT_REGISTRY_ENDPOINT=%s\nZOT_PULL_USER=zu\nZOT_PULL_TOKEN=zt\n' "$2" > "$G4_FX/etc/soleur-zot-read"
    : > "$G4_DIR/$n.log"
    rm -f "$G4_DIR/$n.log.pulls"
    ( cd "$G4_DIR" && env -i PATH="$G4_FX/bin:$PATH" HOME="$G4_DIR" TMPDIR="$G4_FX/tmp" \
        DOPPLER_TOKEN=dp.st.prd.g4fixture DOPPLER_CONFIG_DIR="$G4_FX/tmp/.doppler" \
        G4_LOG="$G4_DIR/$n.log" G4_PULL_RC="$3" G4_PH_FAIL="$4" "$G4_SH" "$G4_DIR/item.sh" ) \
      > "$G4_DIR/$n.out" 2>&1
    echo $?
  }
  g4_has() { grep -qE "$2" "$G4_DIR/$1.log"; }
  g4_count() { grep -cE "$2" "$G4_DIR/$1.log" || true; }
  # line number of the first / last match in a scenario's call log (empty when absent)
  g4_at() { grep -nE "$2" "$G4_DIR/$1.log" | sed -n '1p' | cut -d: -f1 || true; }
  g4_last() { grep -nE "$2" "$G4_DIR/$1.log" | tail -1 | cut -d: -f1 || true; }
  # EVERY SPELLING OF AN IMAGE OPERATION, not just the canonical one. `docker image pull`,
  # `docker --config DIR pull` and `docker container create` fetch or consume an image exactly as
  # `docker pull`/`docker create` do; a counter anchored on `^docker pull ` reads a second
  # registry reached through any of them as zero pulls.
  ZEP=10.0.1.30:5000
  ZEP_RE="${ZEP//./\\.}"
  G4_OP_RE='^docker[[:space:]]+(--config[[:space:]]+[^[:space:]]+[[:space:]]+)?(image[[:space:]]+|container[[:space:]]+)?'
  G4_PULL_RE="${G4_OP_RE}pull[[:space:]]"
  G4_IMGOP_RE="${G4_OP_RE}(pull|create|run)([[:space:]]|\$)"
  G4_ZPULL_RE="${G4_OP_RE}pull[[:space:]]+$ZEP_RE/jikig-ai/soleur-inngest-bootstrap:v[0-9.]+@sha256:[0-9a-f]{64}\$"
  # image operations (any spelling) logged AFTER the first inngest_pull_fatal line
  g4_after_fatal() {
    local f; f="$(g4_at "$1" 'inngest_pull_fatal')"
    [[ -n "$f" ]] || { echo 0; return; }
    { grep -nE "$G4_IMGOP_RE" "$G4_DIR/$1.log" || true; } | cut -d: -f1 | awk -v f="$f" '$1 > f { n++ } END { print n + 0 }'
  }

  assert "G4 dispatch: exactly ONE rendered carrier holds the bootstrap pull, and it is the provision unit's write_files script, not a runcmd item (found $G4_ITEMS)" \
    "(( G4_ITEMS == 1 ))"
  assert "G4 dispatch: the item was sliced through its docker create (>= 20 lines, found $G4_SLICE_LINES)" \
    "(( G4_SLICE_LINES >= 20 )) && [[ -s '$G4_DIR/item.sh' ]]"

  # --- hit (the must-PASS arm): served by zot on the first attempt, no fatal, extraction proceeds -
  G4_HIT_RC="$(g4_run hit "$ZEP" 0 '')"
  G4_H_PULLS="$(g4_count hit "$G4_PULL_RE")"; G4_H_ZPULLS="$(g4_count hit "$G4_ZPULL_RE")"
  G4_H_SLEEPS="$(g4_count hit '^sleep 5$')"
  # HARNESS LIVENESS, deliberately independent of the pull count: the docker AND phone-home stubs
  # both logged calls. The mutation battery requires this row (and "G4 hit: exits 0") to PASS
  # before it scores any G4 row KILLED, so it must not be a property a mutation targets.
  assert "G4 harness: the stubs are live — the hit scenario logged docker and phone-home calls (docker $(g4_count hit '^docker '), phone $(g4_count hit '^phone '))" \
    "(( \$(g4_count hit '^docker ') >= 1 && \$(g4_count hit '^phone ') >= 1 ))"
  assert "G4 hit: exits 0 and the attempt continues past the pull (rc=$G4_HIT_RC)" \
    "[[ '$G4_HIT_RC' == 0 ]] && g4_has hit '^ATTEMPT_CONTINUED$'"
  assert "G4 hit: exactly ONE image pull in ANY spelling (docker [--config D] [image] pull), it is the zot ref, and no back-off (pulls $G4_H_PULLS, zot $G4_H_ZPULLS, sleeps $G4_H_SLEEPS)" \
    "(( G4_H_PULLS == 1 && G4_H_ZPULLS == 1 && G4_H_SLEEPS == 0 ))"
  assert "G4 hit: emits inngest_zot info on both channels and NO inngest_pull_fatal" \
    "g4_has hit '^phone inngest_zot ' && g4_has hit '^emit inngest_zot info ' && ! g4_has hit 'inngest_pull_fatal'"
  assert "G4 hit: extraction proceeds on the ZOT ref (docker create + the INNGEST_BOOTSTRAP_IMAGE record both name $ZEP/...)" \
    "g4_has hit '^docker create --name soleur-inngest-bootstrap-extract $ZEP_RE/jikig-ai/soleur-inngest-bootstrap:v[0-9.]+@sha256:[0-9a-f]{64}$' && grep -qE '^INNGEST_BOOTSTRAP_IMAGE=$ZEP_RE/' '$G4_FX/etc/soleur-inngest-image'"

  # --- miss: rc=1 on every attempt -> 3 attempts 5s apart, then fatal ----------------------------
  G4_MISS_RC="$(g4_run miss "$ZEP" 1 '')"
  G4_M_PULLS="$(g4_count miss "$G4_PULL_RE")"; G4_M_ZPULLS="$(g4_count miss "$G4_ZPULL_RE")"
  G4_M_SLEEPS="$(g4_count miss '^sleep 5$')"
  G4_M_LASTPULL="$(g4_last miss "$G4_PULL_RE")"
  G4_M_PH="$(g4_at miss '^phone inngest_pull_fatal ')"
  G4_M_EMIT="$(g4_at miss '^emit inngest_pull_fatal fatal rc=1$')"
  G4_M_AFTER="$(g4_after_fatal miss)"
  assert "G4 miss: phone-home inngest_pull_fatal is sent (the Better Stack channel)" \
    "[[ -n '$G4_M_PH' ]]"
  assert "G4 miss: soleur-boot-emit inngest_pull_fatal fatal rc=1 is sent (the Sentry channel, level FATAL)" \
    "[[ -n '$G4_M_EMIT' ]]"
  assert "G4 miss: order — the LAST failed attempt, then the phone-home, then the Sentry emit (pull $G4_M_LASTPULL, phone $G4_M_PH, emit $G4_M_EMIT)" \
    "[[ -n '$G4_M_LASTPULL' && -n '$G4_M_PH' && -n '$G4_M_EMIT' ]] && (( G4_M_LASTPULL < G4_M_PH && G4_M_PH < G4_M_EMIT ))"
  assert "G4 miss: the item exits NON-ZERO (rc=$G4_MISS_RC)" \
    "[[ '$G4_MISS_RC' =~ ^[0-9]+$ ]] && (( G4_MISS_RC != 0 ))"
  assert "G4 miss: exactly 3 attempts, every one of the zot ref, with a 5s back-off between each (pulls $G4_M_PULLS, zot $G4_M_ZPULLS, sleeps $G4_M_SLEEPS)" \
    "(( G4_M_PULLS == 3 && G4_M_ZPULLS == 3 && G4_M_SLEEPS == 2 ))"
  assert "G4 miss: no docker pull/create/run in any spelling after the fatal (no second registry; found $G4_M_AFTER)" \
    "(( G4_M_AFTER == 0 ))"
  assert "G4 miss: the miss arm ends the ATTEMPT (nothing after the pull runs, no image record written)" \
    "! g4_has miss '^ATTEMPT_CONTINUED$' && [[ ! -e '$G4_FX/etc/soleur-inngest-image' ]]"

  # --- timeout: rc=124 is NOT retried (zot unreachable, not flaky) and takes the same fatal path --
  G4_TO_RC="$(g4_run timeout "$ZEP" 124 '')"
  G4_T_PULLS="$(g4_count timeout "$G4_PULL_RE")"; G4_T_SLEEPS="$(g4_count timeout '^sleep 5$')"
  assert "G4 timeout: rc=124 emits inngest_pull_fatal fatal rc=124, exits non-zero and ends the attempt (rc=$G4_TO_RC)" \
    "g4_has timeout '^emit inngest_pull_fatal fatal rc=124$' && (( G4_TO_RC != 0 )) && ! g4_has timeout '^ATTEMPT_CONTINUED$'"
  assert "G4 timeout: rc=124 stops the retry — exactly ONE attempt and no back-off, so the stall stays one 180s window (pulls $G4_T_PULLS, sleeps $G4_T_SLEEPS)" \
    "(( G4_T_PULLS == 1 && G4_T_SLEEPS == 0 ))"

  # --- transient: attempt 1 fails, attempt 2 is served -> a HIT, never a fatal --------------------
  G4_TR_RC="$(g4_run transient "$ZEP" '1 0' '')"
  G4_TR_PULLS="$(g4_count transient "$G4_PULL_RE")"; G4_TR_ZPULLS="$(g4_count transient "$G4_ZPULL_RE")"
  G4_TR_SLEEPS="$(g4_count transient '^sleep 5$')"
  assert "G4 transient: a failed first attempt then a served second is a HIT (pull tries inside ONE unit attempt) — 2 zot tries 5s apart, exit 0, the attempt continues (pulls $G4_TR_PULLS, zot $G4_TR_ZPULLS, sleeps $G4_TR_SLEEPS, rc=$G4_TR_RC)" \
    "(( G4_TR_PULLS == 2 && G4_TR_ZPULLS == 2 && G4_TR_SLEEPS == 1 )) && [[ '$G4_TR_RC' == 0 ]] && g4_has transient '^ATTEMPT_CONTINUED$'"
  assert "G4 transient: emits inngest_zot on both channels, NO inngest_pull_fatal, and extracts from the zot ref" \
    "g4_has transient '^phone inngest_zot ' && g4_has transient '^emit inngest_zot info ' && ! g4_has transient 'inngest_pull_fatal' && g4_has transient '^docker create --name soleur-inngest-bootstrap-extract $ZEP_RE/'"

  # --- phone-home fails: the Sentry emit must still happen ---------------------------------------
  G4_PH_RC="$(g4_run phfail "$ZEP" 1 inngest_pull_fatal)"
  assert "G4 phone-home-fails: the Sentry emit inngest_pull_fatal fatal still runs when the phone-home exits non-zero" \
    "g4_has phfail '^phone inngest_pull_fatal ' && g4_has phfail '^emit inngest_pull_fatal fatal rc=1$'"
  assert "G4 phone-home-fails: the script still exits non-zero and the attempt ends (rc=$G4_PH_RC)" \
    "(( G4_PH_RC != 0 )) && ! g4_has phfail '^ATTEMPT_CONTINUED$'"

  # --- no endpoint baked: fatal, never a pull ----------------------------------------------------
  G4_NE_RC="$(g4_run noep '' 0 '')"
  G4_NE_OPS="$(g4_count noep "$G4_IMGOP_RE")"
  assert "G4 noendpoint: phone-home + soleur-boot-emit inngest_pull_fatal fatal rc=noendpoint" \
    "g4_has noep '^phone inngest_pull_fatal ' && g4_has noep '^emit inngest_pull_fatal fatal rc=noendpoint$'"
  assert "G4 noendpoint: exits non-zero with NO docker pull/create/run in any spelling and the attempt ends (rc=$G4_NE_RC, image ops $G4_NE_OPS)" \
    "(( G4_NE_RC != 0 && G4_NE_OPS == 0 )) && ! g4_has noep '^ATTEMPT_CONTINUED$'"

  G4_ASSERTIONS=$(( TOTAL - _COND_BEFORE ))
  assert "G4 anti-vacuity: the section ran its full inventory (expected 22, ran $G4_ASSERTIONS)" \
    "(( G4_ASSERTIONS == 22 ))"
  rm -rf "$G4_DIR"
else
  echo "  SKIP: terraform not installed (Guard 4 executed rows skipped — CI deploy-script-tests provides it via setup-terraform)"
fi
COND_ASSERTIONS=$(( COND_ASSERTIONS + TOTAL - _COND_BEFORE ))

# ASSERTION-COUNT FLOOR (#7695). The five SECTION floors live INSIDE their sections, so deleting
# a whole section deletes its own floor: a vacuity audit removed the entire Guard A block and this
# suite reported `149/149 passed`, exit 0 -- and removed Guard A AND Guard D for `137/137 passed`.
# The zot-pull mutation battery does not backstop it either (it still reported 9/9 killed with
# Guard A gone). Reported with printf + exit (ADR-193), never through `assert`.
#
# THE FLOOR COUNTS UNCONDITIONAL ASSERTIONS ONLY. It was a flat `TOTAL >= 163`, which is the
# environment-varying-count defect this same PR fixed in Guard B row6 and then reintroduced here:
# four blocks in this file are gated on a tool being installed (`dash`, `visudo`, `terraform`,
# and `cloud-init` nested inside terraform), so TOTAL is a property of the HOST as much as of the
# suite. Measured: 164 with the full toolchain, 126 with terraform hidden and nothing else
# changed, 124 in /ship Check 10's bwrap sandbox (no terraform, no visudo) -- all three green
# suites, two of them failing a flat floor for a reason that has nothing to do with the code.
# Subtracting the measured conditional deltas makes the floor invariant WITHOUT hardcoding a
# per-tool number for each arm, which would only relocate the same defect.
# #8539: re-measured from a green run after NIC-G1 landed (134 unconditional before it, + its 4
# raw-source asserts = 138; the rendered NIC-G1 rows are terraform-gated and counted in
# COND_ASSERTIONS). The prior 123 had drifted 11 below the measured count.
# #8036 1d: 144 -> 153, re-measured from a green run (Guard 1 grew 50 -> 59; the executed Guard 4
# rows are terraform-gated and counted in COND_ASSERTIONS, like the rendered NIC-G1 rows).
# #9082: 153 -> 163, re-measured from a green run (Guard A2 added 10 unconditional rows).
# #10045: 163 -> 173 (the KDENY_KERNEL_STREAM argv-lockstep block added 10 unconditional rows in AC5).
# #6780: 173 -> 175 (the AC6c cross-file pin-consistency block added 2 unconditional rows).
# #4699/#7596: -> 192 (the AC6d wiring pins + GuardA3 at-tag block added 17 unconditional rows over 175).
# #5150: 192 -> 203 (trace retention: 6 bootstrap pins, 3 STAGED words, 2 image-build pins).
RETENTION_BOOTSTRAP="$SCRIPT_DIR/inngest-bootstrap.sh"
RETENTION_CLOUD_INIT="$SCRIPT_DIR/cloud-init-inngest.yml"
RETENTION_IMAGE_YML="$SCRIPT_DIR/../../../.github/workflows/build-inngest-bootstrap-image.yml"
assert "retention unit is rendered in the bootstrap" \
  "grep -qF 'inngest-trace-retention.service' '$RETENTION_BOOTSTRAP'"
assert "retention timer is OnCalendar=daily" \
  "grep -qF 'OnCalendar=daily' '$RETENTION_BOOTSTRAP'"
assert "retention timer is Persistent=false" \
  "grep -qF 'Persistent=false' '$RETENTION_BOOTSTRAP'"
assert "retention timer sets RandomizedDelaySec" \
  "grep -qF 'RandomizedDelaySec=30min' '$RETENTION_BOOTSTRAP'"
assert "retention ExecStart takes the flock lock" \
  "grep -qF 'flock -n /run/lock/inngest-trace-retention.lock' '$RETENTION_BOOTSTRAP'"
assert "retention ensure-indexes runs before the timer is enabled" \
  "awk '/--ensure-indexes/ && !e {e=NR} /systemctl enable --now inngest-trace-retention\\.timer/ && !t {t=NR} END {exit !(e>0 && t>0 && e<t)}' '$RETENTION_BOOTSTRAP'"
assert "STAGED names inngest-trace-retention.sh as a word" \
  "grep -qE '^[[:space:]]*STAGED=\"([^\"]*[[:space:]])?inngest-trace-retention\\.sh([[:space:]][^\"]*)?\"' '$RETENTION_CLOUD_INIT'"
assert "STAGED names inngest-trace-retention.sql as a word" \
  "grep -qE '^[[:space:]]*STAGED=\"([^\"]*[[:space:]])?inngest-trace-retention\\.sql([[:space:]][^\"]*)?\"' '$RETENTION_CLOUD_INIT'"
assert "STAGED names inngest-trace-retention.sqlite.sql as a word" \
  "grep -qE '^[[:space:]]*STAGED=\"([^\"]*[[:space:]])?inngest-trace-retention\\.sqlite\\.sql([[:space:]][^\"]*)?\"' '$RETENTION_CLOUD_INIT'"
assert "bootstrap image build copies inngest-trace-retention.sh into the build context" \
  "grep -qF 'cp apps/web-platform/infra/inngest-trace-retention.sh' '$RETENTION_IMAGE_YML'"
assert "bootstrap image copies inngest-trace-retention.sh to the image root" \
  "grep -qF 'COPY inngest-trace-retention.sh /inngest-trace-retention.sh' '$RETENTION_IMAGE_YML'"
# --- #12742: the Doppler CLI download on the dedicated host's first boot survives HTTP 618 ---
# GitHub release downloads answer 618 intermittently. curl does not count 618 as transient, so a
# plain `--retry 3` gives up after ONE request, AFTER the replace destroyed the old server.
# DD-R1 pins the whole runcmd item that installs the CLI (its `- |` marker and every code line),
# so nothing can be added inside it (only lines terraform's comment strip removes are skipped; a blank
# line or `#note` reaches the shell). DD-R2 is the closed set around it: no other line in the file
# writes the CLI's download or install paths (reading /usr/bin/doppler is fine), no write_files
# entry shadows a command the item runs or sets a .curlrc (also checked on the parsed render), /usr/bin/doppler is only read (ExecStart), and the runcmd items before it
# (cloud-init joins them all into ONE /bin/sh script) are pinned exactly. DD-R3 runs the download
# line against a local stub that redirects (as GitHub does) and then answers 618 twice, and
# asserts the REQUEST COUNT, because an exit code alone cannot say who refused. DD-R4 is the
# control: the old flags give up on the same stub. DD-R5 runs the joined line: a bad checksum
# must extract nothing (#10431: runcmd has no errexit). DD-R6 checks that each guard in the test's
# rewrite helper is the one refusing its own bad case, so nothing the test runs leaves its fixture.
# Residual, accepted: `bootcmd:` (runs before runcmd) is only scanned by the DD-R2 patterns, not
# pinned, and a call site could construct Script() directly. NIC-G1 checks the terraform render. A missing python3 leaves the facts at `missing`; a missing curl
# gives `rc=127 requests=0`; a missing coreutils `timeout` gives `rc=FileNotFoundError`. All FAIL.
echo ""
echo "--- Doppler first-boot download retry (#12742) ---"
DD_DIR="$(mktemp -d -t doppler-dl-XXXXXX)"
assert_fixture_dir "$DD_DIR"
DD_OUT="$(python3 -I - "$SCRIPT_DIR/cloud-init-inngest.yml" "$DD_DIR" <<'PY' || true
import hashlib, http.server, io, os, re, shlex, socketserver, subprocess, sys, tarfile, threading

src, root = sys.argv[1], sys.argv[2]
assert root.startswith("/")
facts = {k: "missing" for k in ("item", "outside", "new", "old", "join", "selftest")}

URL = ("https://github.com/DopplerHQ/cli/releases/download/$${DOPPLER_VERSION}/"
       "doppler_$${DOPPLER_VERSION}_linux_${doppler_arch}.tar.gz")
WANT = f'curl -fsSL -m 60 --retry 5 --retry-all-errors "{URL}" -o /tmp/doppler.tar.gz'
OLD = f'curl -fsSL --retry 3 "{URL}" -o /tmp/doppler.tar.gz'
WANT_JOIN = ('echo "$${DOPPLER_SHA256}  /tmp/doppler.tar.gz" | sha256sum -c - && '
             'tar xzf /tmp/doppler.tar.gz -C /usr/local/bin doppler')
VERSION_RE = re.compile(r'DOPPLER_VERSION="([0-9]+\.[0-9]+\.[0-9]+)"')
ITEM = [VERSION_RE, 'DOPPLER_SHA256="${doppler_sha256}"', WANT, WANT_JOIN,
        'ln -sf /usr/local/bin/doppler /usr/bin/doppler',
        'command -v doppler >/dev/null 2>&1 \\',
        '&& /usr/local/bin/inngest-boot-phone-home.sh doppler-cli-installed '
        '"$(doppler --version 2>/dev/null | head -1)" \\',
        '|| /usr/local/bin/inngest-boot-phone-home.sh doppler-cli-install-FAILED']
SURFACE = re.compile(r"(?i)doppler\.tar\.gz|/usr/local/bin/doppler|-C\s*/usr/(local/)?bin\b"
                     r"|dopplerhq|doppler\.com|\binstall\b.*\bdoppler\b|^-\s*[\"'\[]*doppler\b")
# /usr/bin/doppler outside the item may only be READ, in the one form the units use.
USR_BIN = re.compile(r"/usr/bin/doppler\b")
USR_BIN_READ = "ExecStart=/usr/bin/doppler run "
# A write_files entry (block, flow or commented form) shadowing a command the item runs.
FILE_DENY = re.compile(r"(?i)\.curlrc|CURL_HOME|\bpath:\s*[\"']?/\S*/"
                       r"(curl|tar|gzip|sha256sum|ln|head|doppler|sh|dash)(?![\w.-])")
# The runcmd items before it run in the same /bin/sh script, so they are pinned exactly: a deny
# list of shell constructs (exit, alias, set -n, an unclosed if/{, ...) is a bypass list.
PREFIX = ["- |", "set +e",
          "printf '%s' '${betterstack_logs_token}' > /run/inngest-bs-logs-token",
          "chmod 600 /run/inngest-bs-logs-token 2>/dev/null",
          '/usr/local/bin/inngest-boot-phone-home.sh runcmd-entered "host booted"',
          '- networkctl reload || /usr/local/bin/inngest-boot-phone-home.sh private_nic_reload_failed "rc=$?"',
          "- systemctl restart sshd", "- /usr/local/bin/inngest-boot-phone-home.sh sshd-restarted",
          "- mkdir -p /mnt/data"]
# terraform's inngest_rationale_strip removes exactly these lines before gzip (inngest-host.tf);
# every other line, blank or `#note`, reaches the shell and can break a `\` continuation.
STRIPPED = re.compile(r"^[ \t]*#([ \t].*)?$")
BODY = b"synthesized archive bytes\n" * 64

with open(src, encoding="utf-8") as fh:
    raw = fh.read().split("\n")
code = lambda l: bool(l.strip()) and not l.strip().startswith("#")
keys = [i for i, l in enumerate(raw) if re.match(r"^runcmd\s*:", l)]
rc0 = keys[0] if len(keys) == 1 and raw[keys[0]] == "runcmd:" else None
end = next((i for i in range(rc0 + 1, len(raw)) if re.match(r"^[a-z_]+:", raw[i])), len(raw)) \
    if rc0 is not None else 0
starts = [i for i in range(rc0 + 1, end) if raw[i].startswith("  - ")] if rc0 is not None else []
spans = [(s, (starts + [end])[k + 1]) for k, s in enumerate(starts)]
hit = [sp for sp in spans if any(code(l) and SURFACE.search(l.strip()) for l in raw[sp[0]:sp[1]])]
version = None
if rc0 is None:
    facts["item"] = f"runcmd-keys={len(keys)}"
elif len(hit) != 1:
    facts["item"] = f"items={len(hit)}"
else:
    s, e = hit[0]
    kept = [l.lstrip() for l in raw[s + 1:e] if not STRIPPED.match(l)]
    while kept and not kept[-1]:
        kept.pop()
    m = VERSION_RE.fullmatch(kept[0]) if kept else None
    same = len(kept) == len(ITEM) and bool(m) and kept[1:] == ITEM[1:]
    if raw[s] != "  - |":
        facts["item"] = "marker-differs"
    else:
        facts["item"] = "ok" if same else "differs"
    version = m.group(1) if m and same and raw[s] == "  - |" else None
inside = range(*hit[0]) if len(hit) == 1 else range(0)
bad = [i + 1 for i, l in enumerate(raw) if code(l) and i not in inside
       and (SURFACE.search(l.strip()) or FILE_DENY.search(l.strip())
            or (USR_BIN.search(l) and USR_BIN_READ not in l))]
prefix = [raw[i].strip() for i in range(rc0 + 1, hit[0][0])
          if raw[i].strip() and not STRIPPED.match(raw[i])] if rc0 is not None and len(hit) == 1 else None
if prefix != PREFIX:
    bad.append(f"prefix:{'none' if prefix is None else len(prefix)}")
facts["outside"] = "none" if not bad else "lines=" + ",".join(map(str, bad[:6]))

# An empty .curlrc in HOME: without one, curl falls back to the account's home directory.
ENV = {"PATH": os.environ["PATH"], "HOME": root}
with open(os.path.join(root, ".curlrc"), "w"):
    pass

class Script(str):
    """Only rewrite() makes these; run() refuses anything else, so every executed line is checked."""

def run(script):
    if type(script) is not Script:
        return "refused:unchecked"
    try:
        return subprocess.run(["timeout", "-k", "2", "30", "sh", "-c", script], env=ENV, cwd=root,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              timeout=40).returncode
    except (subprocess.TimeoutExpired, OSError) as e:
        return type(e).__name__

def rewrite(line, subs, absent, once, url=None):
    """Apply subs and return a Script, or "refused:<guard>" naming the FIRST guard that refused.
    Guards, in order: fixture paths are shell-safe (they are used raw; one sits inside a
    double-quoted echo, where quotes would be literal); no real target is left; each fixture path
    appears as often as expected; the download URL is exactly the stub plus a plain path; no `$`
    other than the two known variables, no backtick, `..`, `~` or `cd`; no extra network tool;
    every absolute path is inside the fixture dir."""
    if any(shlex.quote(p) != p for p, _ in once):
        return "refused:unsafe"
    out = line
    for a, b in subs:
        out = out.replace(a, b)
    if any(x in out for x in absent):
        return "refused:absent"
    if any(out.count(p) != n for p, n in once):
        return "refused:count"
    scan = out.replace("${DOPPLER_VERSION}", "").replace("${DOPPLER_SHA256}", "")
    if url:
        scan, n = re.subn(re.escape(url) + r'/[\w./-]*(?=")', "", scan)
        if n != 1 or url in scan:
            return "refused:url"
    for tok, name in (("$", "dollar"), ("`", "backtick"), ("..", "dotdot"), ("~", "tilde")):
        if tok in scan:
            return f"refused:{name}"
    if re.search(r"(^|[\s;&|(])cd(\s|$)", scan):
        return "refused:cd"
    if len(re.findall(r"\b(curl|wget|nc|ssh|scp)\b", scan)) != (1 if url else 0):
        return "refused:tool"
    if any(not x.startswith(root + "/") for x in re.findall(r"(?<![\w.])/[^\s'\"]+", scan)):
        return "refused:abs"
    return Script(out)

def dl_script(line, stub, out):
    return rewrite(f'DOPPLER_VERSION="{version}"\n' + line,
                   [("https://github.com", stub), ("/tmp/doppler.tar.gz", out),
                    ("$${DOPPLER_VERSION}", "${DOPPLER_VERSION}"), ("${doppler_arch}", "amd64")],
                   ["https://", "/tmp/doppler.tar.gz", "$${", "${doppler_arch}"],
                   [(out, 1)], url=stub)

def join_script(line, digest, tgz, dest):
    return rewrite(f"DOPPLER_SHA256={digest}\n" + line,
                   [("$${DOPPLER_SHA256}", "${DOPPLER_SHA256}"),
                    ("/tmp/doppler.tar.gz", tgz), ("/usr/local/bin", dest)],
                   ["/tmp/doppler.tar.gz", "/usr/local/bin", "$${"],
                   [(tgz, 2), (dest, 1)])

def download(line, name):
    """The release path answers 302 to /asset; /asset answers 618 twice, then the body."""
    seen = []
    out = os.path.join(root, name)
    want_path = f"/DopplerHQ/cli/releases/download/{version}/doppler_{version}_linux_amd64.tar.gz"

    class H(http.server.BaseHTTPRequestHandler):
        timeout = 5

        def do_GET(self):
            seen.append(self.path)
            if self.path != "/asset":
                self.send_response(302, "x")
                self.send_header("Location", "/asset")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            failed = seen.count("/asset") <= 2
            payload = b"" if failed else BODY
            self.send_response(618 if failed else 200, "x")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def log_message(self, *a):
            pass

    class S(socketserver.ThreadingTCPServer):
        daemon_threads = True

    with S(("127.0.0.1", 0), H) as srv:
        threading.Thread(target=srv.serve_forever, kwargs={"poll_interval": 0.02},
                         daemon=True).start()
        try:
            script = dl_script(line, f"http://127.0.0.1:{srv.server_address[1]}", out)
            if type(script) is not Script:
                return script
            rc = run(script)
        finally:
            srv.shutdown()
    body = "none"
    if os.path.exists(out):
        with open(out, "rb") as fh:
            body = "equal" if fh.read() == BODY else "differs"
    paths = "ok" if seen and all(p in (want_path, "/asset") for p in seen) else "wrong"
    return f"rc={rc} requests={len(seen)} paths={paths} body={body}"

def join():
    """The template's joined line, against a synthesized archive: good checksum, then a bad one."""
    tgz = os.path.join(root, "pkg.tgz")
    data = b"#!/bin/sh\necho synthesized\n"
    with tarfile.open(tgz, "w:gz") as tf:
        ti = tarfile.TarInfo("doppler")
        ti.size, ti.mode = len(data), 0o755
        tf.addfile(ti, io.BytesIO(data))
    with open(tgz, "rb") as fh:
        good = hashlib.sha256(fh.read()).hexdigest()
    res = []
    for label, digest in (("good", good), ("bad", "0" * 64)):
        dest = os.path.join(root, f"bin-{label}")
        os.mkdir(dest)
        script = join_script(WANT_JOIN, digest, tgz, dest)
        if type(script) is not Script:
            return script
        rc = run(script)
        res.append(f"{label}:rc={0 if rc == 0 else 'nonzero'},bin={int(os.path.exists(os.path.join(dest, 'doppler')))}")
    return " ".join(res)

def selftest():
    """One case per guard, each asserting WHICH guard refused it: with a guard removed, its case
    falls through to a later guard (or runs), so the reported guard changes and DD-R6 reds."""
    tgz, dest = os.path.join(root, "st.tgz"), os.path.join(root, "st-dest")
    j = lambda tail, t=tgz: join_script(WANT_JOIN + tail, "0" * 64, t, dest)
    cases = {
        "unsafe": j("", os.path.join(root, "st a.tgz")),
        "absent": dl_script(WANT + " $${UNREWRITTEN}", "http://127.0.0.1:9", os.path.join(root, "st.out")),
        "count": j(" /usr/local/bin"),
        "url": dl_script(WANT.replace("https://github.com", "https://github.com@127.0.0.2:9"),
                         "http://127.0.0.1:9", os.path.join(root, "st.out")),
        "dollar": j(' && touch "${PWD%-*}"-st-escape'),
        "backtick": j(" && touch `echo st-escape`"),
        "dotdot": j(" && touch ../st-escape"),
        "tilde": j(" && touch ~/st-escape"),
        "cd": j(" && cd / && touch usr/st-probe"),
        "tool": j(" && wget -q x.invalid"),
        "abs": j(" && touch /usr/bin/doppler-probe"),
    }
    bad = [f"{k}={v if type(v) is not Script else 'ran'}" for k, v in cases.items() if v != f"refused:{k}"]
    out = "guards=" + ("ok" if not bad else ",".join(bad))
    out += " control:" + ("ran" if type(j("")) is Script else "refused")
    return out + " unchecked:" + ("refused" if run("true") == "refused:unchecked" else "ran")

def guarded(fn):
    try:
        return fn()
    except Exception as e:
        return f"error:{e}"

# The shipped lines run only when the item IS the pinned one, so a changed line is never executed.
ok = facts["item"] == "ok" and version is not None
facts["new"] = guarded(lambda: download(WANT, "new.tgz")) if ok else "refused:item"
facts["old"] = guarded(lambda: download(OLD, "old.tgz")) if ok else "refused:item"
facts["join"] = guarded(join) if ok else "refused:item"
facts["selftest"] = guarded(selftest)
for k, v in facts.items():
    print(f"{k}={v}")
PY
)"
rm -rf "$DD_DIR"
dd_fact() { sed -n "s/^$1=//p" <<<"$DD_OUT"; }
DD_ITEM="$(dd_fact item)"; DD_OUTSIDE="$(dd_fact outside)"; DD_NEW="$(dd_fact new)"
DD_OLD="$(dd_fact old)"; DD_JOIN="$(dd_fact join)"; DD_SELF="$(dd_fact selftest)"
assert "DD-R1 the runcmd item installing the Doppler CLI is exactly the pinned one, marker and code lines (got: ${DD_ITEM:-missing})" \
  "[[ \"\$DD_ITEM\" == 'ok' ]]"
assert "DD-R2 nothing outside that item touches the CLI's download or install, and the runcmd items before it are the pinned ones (got: ${DD_OUTSIDE:-missing})" \
  "[[ \"\$DD_OUTSIDE\" == 'none' ]]"
assert "DD-R3 the shipped line follows the redirect and gets the served bytes after two HTTP 618s (got: ${DD_NEW:-missing})" \
  "[[ \"\$DD_NEW\" == 'rc=0 requests=6 paths=ok body=equal' ]]"
assert "DD-R4 control: --retry 3 gives up after the first 618; if a future curl retries 618 itself, pick a new stub status (got: ${DD_OLD:-missing})" \
  "[[ \"\$DD_OLD\" == 'rc=22 requests=2 paths=ok body=none' ]]"
assert "DD-R5 the joined line extracts on a good checksum and extracts NOTHING on a bad one (got: ${DD_JOIN:-missing})" \
  "[[ \"\$DD_JOIN\" == 'good:rc=0,bin=1 bad:rc=nonzero,bin=0' ]]"
assert "DD-R6 each rewrite guard is the one that refuses its own bad case, and a clean line passes (got: ${DD_SELF:-missing})" \
  "[[ \"\$DD_SELF\" == 'guards=ok control:ran unchecked:refused' ]]"
UNCONDITIONAL_ASSERTIONS=$(( TOTAL - COND_ASSERTIONS ))
# 203 -> 215 when Guard A4 (#11602) landed: 11 span asserts + the anti-vacuity row.
# 215 -> 221 (#12742): the Doppler first-boot download block added 6 unconditional rows, and
# the 2 AC6 tag rows moved into COND_ASSERTIONS (they were the floor's 2-row slack in CI).
BOOTSTRAP_MIN_ASSERTIONS=221
if [[ "$UNCONDITIONAL_ASSERTIONS" -lt "$BOOTSTRAP_MIN_ASSERTIONS" ]]; then
  printf 'FAIL: assertion-count floor: only %s unconditional assertions ran (%s total, %s from tool-gated blocks), expected >= %s — a block was skipped or emptied.\n' \
    "$UNCONDITIONAL_ASSERTIONS" "$TOTAL" "$COND_ASSERTIONS" "$BOOTSTRAP_MIN_ASSERTIONS" >&2
  exit 1
fi

if command -v terraform >/dev/null 2>&1; then
  BOOTSTRAP_GATED=ran
elif [[ -n "${CI:-}" ]]; then
  printf 'FAIL: terraform is absent under CI, so the rendered NIC-G1 and executed Guard 4 inventories did not run. This job pins the toolchain (setup-terraform); its absence is a broken runner, not a skip — and "OK" here would certify 38 assertions that never executed.\n' >&2
  exit 1
else
  BOOTSTRAP_GATED=SKIPPED-no-terraform
fi

echo ""
echo "=== Results: $PASS/$TOTAL passed ==="
if (( FAIL > 0 )); then
  echo "FAIL: $FAIL test(s) failed"
  exit 1
fi
echo "OK"
# Machine-readable success sentinel, printed ONLY on a fully green run and NOWHERE else in this
# file. `/ship` preflight Check 10 substring-matches the plan's `expected_output` against this
# suite's stdout, and every candidate token already present fails one of two ways: `163/163
# passed` is host-dependent (163 with the full toolchain, 125 without terraform), and a bare `OK`
# is not success-specific -- measured, it appears twice in a FAILING run ("composite form OK" in
# a section header, and inside GHCR_READ_TOKEN). Keep this line unique and keep it last.
echo "BOOTSTRAP_SUITE_OK unconditional=$UNCONDITIONAL_ASSERTIONS floor=$BOOTSTRAP_MIN_ASSERTIONS total=$TOTAL rendered=$BOOTSTRAP_GATED"
