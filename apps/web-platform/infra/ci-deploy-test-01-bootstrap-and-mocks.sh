#!/usr/bin/env bash
set -euo pipefail

# Tests for ci-deploy.sh forced command script.
# Tests validation logic by sourcing the script with mock docker/curl/logger/chown.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/ci-deploy.sh"

PASS=0
FAIL=0
TOTAL=0
# Both reset here, never inherited: an exported value could lower the row count that fragment 13 expects (TD-9), or stand in
# for its count check. A row skipped as root raises the first; fragment 13 sets the second as its last act and the EXIT trap reads it.
CI_DEPLOY_ROOT_SKIPS=0
CI_DEPLOY_FOOTER_TOTAL=
# What the trap removes. Empty until allocated below, so an inherited value is never deleted.
DEPLOY_DOCKER_CONFIG_DIR='' INNGEST_LINK_TEST_DIR='' MOCK_SLEEP_CAP_MARKER='' CANARY_PROBE_TMPDIR=''
# Replaces the entrypoint's trap, which fails a suite that ends above this line. Installed before anything that can exit: only fragment 13 turns a FAIL row into a red exit, so a zero exit that did not pass
# its count check is refused here. One line on purpose: scripts/lint-trap-tempfile-ownership.py reads traps by line.
trap '_cid_rc=$?; rm -f "$MOCK_SLEEP_CAP_MARKER"; for _cid_d in "$DEPLOY_DOCKER_CONFIG_DIR" "$INNGEST_LINK_TEST_DIR" "$CANARY_PROBE_TMPDIR"; do [[ -z "$_cid_d" ]] || rm -rf "${_cid_d:?}"; done; if [[ "$_cid_rc" -eq 0 && "$CI_DEPLOY_FOOTER_TOTAL" != "$TOTAL" ]]; then echo "FAIL: the suite ended without the shared footer, or rows ran after it"; _cid_rc=1; fi; exit "$_cid_rc"' EXIT

# Hardened PATH for all test subshells.
# Excludes ~/.local/bin (where real doppler lives) so missing mocks fail loudly
# rather than falling through to real commands.
readonly TEST_PATH_BASE="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

# #6565: ci-deploy.sh now `export`s DOCKER_CONFIG + `mkdir -p`s it at source time (relocated
# off the ProtectHome=read-only /home/deploy sandbox onto /mnt/data). /mnt/data is absent on
# the CI runner, so pin the config dir at a writable tmpdir before any `bash "$DEPLOY_SCRIPT"`
# subshell (which inherits this exported env). Without it the `|| true` keeps DOCKER_CONFIG
# exported at a nonexistent /mnt/data path for the whole test process.
DEPLOY_DOCKER_CONFIG_DIR="$(mktemp -d)"   # split from export so SC2155 doesn't mask mktemp's rc
export DEPLOY_DOCKER_CONFIG_DIR

# Harness-only opt-out of the plugin-mount shape guard (ci-deploy.sh refuses a
# PLUGIN_MOUNT_DIR that is not /mnt/data/.../plugins/soleur — the seed's
# container-side `find -delete` runs as root on the bind source). Every runner
# below redirects PLUGIN_MOUNT_DIR under a mktemp dir, which is exactly the
# shape the guard exists to refuse; the opt-out is exported once here so all
# `bash "$DEPLOY_SCRIPT"` subshells inherit it. The pin test near the #8743
# seed block re-arms the guard explicitly to prove the refusal fires.
export PLUGIN_MOUNT_DIR_ALLOW_UNSAFE=1
export WORKTREE_HOST_ROOT_ALLOW_UNSAFE=1

# #10136: resolve_inngest_link writes /mnt/data/inngest-link/inngest-ca.pem and inngest-link.env (mkdir -p first). /mnt/data is
# absent on the runner, so every deploy subshell (they inherit this export) writes under a scratch dir instead, in a
# subdirectory that does NOT exist yet so the resolver's own mkdir -p is on the path of every deploy test.
INNGEST_LINK_TEST_DIR="$(mktemp -d)"
export INNGEST_LINK_DIR="$INNGEST_LINK_TEST_DIR/inngest-link"

# #14081 PR 2a: fan_out_to_peers refuses to dial a peer unless the pinned webhook CA file is a readable regular file
# (SOLEUR_WEBHOOK_TLS_CA_FILE, default /etc/soleur/webhook-tls-ca.pem, absent on the runner). Every deploy subshell inherits
# this export, so every full-run row that sets SOLEUR_DEPLOY_PEERS passes the precheck and reaches the curl mock's :9443 arm.
# Synthesized PEM-shaped text, never a real certificate (the curl mock never parses it). Lives in the scratch dir above, so
# the EXIT trap removes it: no new mktemp.
SOLEUR_WEBHOOK_TLS_CA_FILE="$INNGEST_LINK_TEST_DIR/webhook-tls-ca.pem"
printf '%s\n' '-----BEGIN CERTIFICATE-----' 'c3ludGhlc2l6ZWQtZml4dHVyZS1ub3QtYS1jZXJ0aWZpY2F0ZQ==' '-----END CERTIFICATE-----' \
  > "$SOLEUR_WEBHOOK_TLS_CA_FILE"
export SOLEUR_WEBHOOK_TLS_CA_FILE

# #10934: the unified curl mock answers the https self-gate (`*8443/health*`) from the SAME measured profile table and `-w` printer the
# resolver suite uses (test-fixtures/curl-w-profiles.sh), selected by MOCK_IL_SELFGATE_PROFILE (default ok200). An unknown profile or
# write-out variable exits 99 and drops the sentinel; a closing row asserts it was never dropped. The scratch dir is the one above
# (removed by the EXIT trap above): no new mktemp.
CURLW_FIXTURE="$SCRIPT_DIR/test-fixtures/curl-w-profiles.sh"
CURL_W_SENTINEL="$INNGEST_LINK_TEST_DIR/curlw.sentinel"
# an ambient override of the profile file would be sourced by the curl mock of every deploy in this suite
unset CURL_W_PROFILES_FILE

# #6665: the sleep mock's invocation cap has to be able to REPORT itself, and its own stderr
# cannot. `run_deploy` merges the deploy script's stderr into the subshell's stdout
# (`bash "$DEPLOY_SCRIPT" 2>&1`) and 18 call sites close with `>/dev/null 2>&1`, so a diagnostic
# written to the mock's stderr lands in /dev/null; `$MOCK_DIR` — and the invocation counter in
# it — is then removed by run_deploy's own EXIT trap, leaving zero residue. A cap fire would
# therefore surface as a bare nonzero rc under whatever assertion happened to be running, naming
# the wrong cause. This marker lives OUTSIDE `$MOCK_DIR`, survives every redirection shape, and
# is reported at the suite footer — which is the entire difference between "a hang" and "a fast,
# NAMED, countable failure" that the cap claims to provide.
MOCK_SLEEP_CAP_MARKER="$(mktemp -t ci-deploy-sleep-cap.XXXXXXXX)"
export MOCK_SLEEP_CAP_MARKER
# The footer removes this on the normal path; the EXIT trap above covers every `set -e` abort in
# between, so a failing run cannot leak the file into the shared /tmp tmpfs (#6734).
# #10453 review (A11): the canary probe scratch files (ci-deploy.sh CANARY_PROBE_TMPDIR) and the SDK Bash smoke ledger default to
# fixed paths (/tmp/canary-*, /mnt/data/...). Sibling runs of this suite, or a deploy next to one, then read each other's
# files, which is what made the canary-health rows flake under load. Every deploy this suite runs gets a private dir; rows that
# need their own ledger re-export SDK_BASH_SMOKE_STATE_FILE after this.
CANARY_PROBE_TMPDIR="$(mktemp -d)"   # split from export so SC2155 doesn't mask mktemp's rc
export CANARY_PROBE_TMPDIR
SDK_BASH_SMOKE_STATE_FILE="$CANARY_PROBE_TMPDIR/sdk-bash-smoke.json"
export SDK_BASH_SMOKE_STATE_FILE

# --- Mock factories ---------------------------------------------------------
# All specialized mocks are driven by env vars. Tests set MOCK_DOCKER_MODE /
# MOCK_CURL_MODE before invoking a runner; the runner calls create_base_mocks
# which emits a single unified mock binary per command.
#
# MOCK_DOCKER_MODE values:
#   default        - echo abc123 on run, exit 0 otherwise (minimal)
#   trace          - emit DOCKER_TRACE:<subcmd> for each call; honor
#                    MOCK_DOCKER_PULL_FAIL / MOCK_DOCKER_RUN_FAIL_CANARY /
#                    MOCK_DOCKER_RUN_FAIL_PROD
#   apparmor-trace - emit DOCKER_RUN_ARGS:<args> and DOCKER_EXEC_ARGS:<args>
#   bwrap-trace    - emit DOCKER_EXEC:<args> and BWRAP_CANARY_CHECK marker on
#                    a successful bwrap exec
#   bwrap-fail     - like bwrap-trace but `docker exec ... bwrap ...` fails
#
# MOCK_CURL_MODE values:
#   default        - healthy endpoint (200 / OK); honor MOCK_CURL_CANARY_FAIL
#                    to fail the localhost:3001 canary probe

# #6497: capture what reaches journald when MOCK_LOGGER_CAPTURE_FILE is armed. The journald
# tag `ci-deploy` is shipped OFF-BOX to Better Stack by vector.toml (allowlisted, unscrubbed),
# so it is a real credential boundary — but the mock discarded everything, so no test could
# assert on it. Sentry had a full-sink purity assertion and journald had none; per
# 2026-07-09-sanitized-marker-alongside-raw-sibling-diagnostic-leaks-and-purity-test-scope, a
# purity assertion must cover the WHOLE sink. Default stays exit-0/no-capture so the 137
# pre-existing tests are untouched.
create_mock_logger() {
  cat > "$1/logger" << 'MOCK'
#!/bin/bash
# #9217: real logger reads its stdin when no message operand follows the options, and ci-deploy.sh pipes a command's output into it
# (`... | logger -t TAG [-p PRIO]`). A mock that exits unread lets that writer take SIGPIPE, so it reads FIRST, only in that form
# and only when stdin is not a terminal. MOCK_LOGGER_STDIN_FILE (optional) keeps the bytes for a wire assert.
_lg_msg=0; _lg_prev=""
for _a in "$@"; do case "$_lg_prev" in -t|-p) _lg_prev=""; continue ;; esac; case "$_a" in -t|-p) _lg_prev="$_a" ;; -*) ;; *) _lg_msg=1 ;; esac; done
[[ "$_lg_msg" == 0 ]] && { [ -t 0 ] || timeout 2 cat >> "${MOCK_LOGGER_STDIN_FILE:-/dev/null}"; }
if [[ -n "${MOCK_LOGGER_CAPTURE_FILE:-}" ]]; then
  printf '%s\n' "$*" >> "$MOCK_LOGGER_CAPTURE_FILE"
fi
# #9871: MOCK_LOGGER_FAIL_MATCH=<substring> makes journald fail for lines CONTAINING it, after capture,
# so a row can prove the diag bundle's own logger call can never change the deploy's exit code or state.
# (A blanket failure is not usable: other bare `logger` calls earlier in the script abort a deploy under
# `set -e` long before the probe, which is existing behaviour and not what the row is about.)
if [[ -n "${MOCK_LOGGER_FAIL_MATCH:-}" && "$*" == *"$MOCK_LOGGER_FAIL_MATCH"* ]]; then exit 1; fi
exit 0
MOCK
  chmod +x "$1/logger"
}

# #9169: ci-deploy.sh's GHCR_DENY probe runs `getent ahosts ghcr.io` on EVERY invocation. Installed
# by default so no test ever does a real lookup (which could stall up to its 5 s bound on a
# no-network runner). MOCK_GETENT_MODE: sink (default) | routable | unresolvable (exit 2) | hang.
# Refuses any other argv (exit 64) so a changed probe query cannot pass against this fixture.
create_mock_getent() {
  cat > "$1/getent" << 'MOCK'
#!/bin/bash
[[ "$*" == "ahosts ghcr.io" ]] || { echo "getent mock: unexpected argv: $*" >&2; exit 64; }
case "${MOCK_GETENT_MODE:-sink}" in
  sink) printf '0.0.0.0         STREAM ghcr.io\n0.0.0.0         DGRAM\n::              STREAM\n' ;;
  routable) printf '140.82.121.34   STREAM ghcr.io\n' ;;
  unresolvable) exit 2 ;;
  hang) exec /bin/sleep 30 ;;  # absolute: the default sleep mock returns at once
esac
exit 0
MOCK
  chmod +x "$1/getent"
}

# #9860: ONE mock installed as BOTH `journalctl` and `dmesg` (it switches on basename $0), so the
# `kdeny` DIAG row is hermetic: without it the rows would run the RUNNER's real binaries and their
# verdict would depend on the host's kernel log and on dmesg_restrict.
#   MOCK_KLOG_LOG        one line per invocation: "<name> <argv>" (the recorder; D10a asserts it is non-empty)
#   MOCK_KLOG_<J|D>_OUT  stdout (unset => a few benign synthesized kernel lines; set-but-empty => the SILENT-EMPTY
#                        shape measured on systemd 261: rc 0, no hint, no lines)
#   MOCK_KLOG_<J|D>_RC   exit code (127 models "binary absent"); _SLEEP seconds via /bin/sleep (the PATH sleep is a
#                        no-op); _BIG=1 prepends 40000 benign lines (~4 MB) BEFORE the OUT text; _PAD=<n> sets the
#                        benign line length (default ~100 bytes); _REP=<n> repeats OUT n times; _ERR=1 writes OUT to
#                        STDERR instead (real journalctl/dmesg print their hint and error text there, so a read that
#                        drops its `2>&1` must fail the hint rows)
# PROVENANCE: the hint and silent-empty bodies are modelled on systemd 255's documented hint block and on journalctl
# 261's measured silent-empty output (a dev host, kernel 7.2.5), NOT on the production host (6.8.0-90); the first real
# `kdeny` row is what grounds them. An awk-dialect check ran the function under mawk (prod) and gawk (dev): identical.
# The journalctl arm answers only an argv that carries -k AND -n 400 (exit 64 otherwise): a fake that answers
# every request would let a rung that dropped its own bound still read as green.
create_mock_kernlog() {
  cat > "$1/journalctl" << 'MOCK'
#!/bin/bash
name=$(basename "$0")
printf '%s %s\n' "$name" "$*" >> "${MOCK_KLOG_LOG:-/dev/null}"
if [[ "$name" == journalctl ]]; then
  [[ " $* " == *" -k "* && " $* " == *" -n 400 "* ]] || { echo "journalctl mock: refusing argv without -k and -n 400: $*" >&2; exit 64; }
  p=J
else
  p=D
fi
sleep_v="MOCK_KLOG_${p}_SLEEP"; out_v="MOCK_KLOG_${p}_OUT"; rc_v="MOCK_KLOG_${p}_RC"; big_v="MOCK_KLOG_${p}_BIG"; rep_v="MOCK_KLOG_${p}_REP"; pad_v="MOCK_KLOG_${p}_PAD"; err_v="MOCK_KLOG_${p}_ERR"
if [[ -n "${!sleep_v:-}" ]]; then /bin/sleep "${!sleep_v}"; fi
if [[ "${!big_v:-}" == "1" ]]; then
  if [[ -n "${!pad_v:-}" ]]; then
    pad_line="kernel: $(head -c "${!pad_v}" /dev/zero | tr '\0' 'p')"
  else
    pad_line='kernel: benign synthesized line padding padding padding padding padding padding padding padding pad'
  fi
  # A GitHub runner ignores SIGPIPE, so `yes` prints "Broken pipe" when `head` closes; the readers merge stderr (#13060).
  yes "$pad_line" 2>/dev/null | head -n 40000
fi
if [[ -n "${!out_v+x}" ]]; then
  reps="${!rep_v:-1}"
  for ((i = 0; i < reps; i++)); do
    if [[ "${!err_v:-}" == "1" ]]; then printf '%s\n' "${!out_v}" >&2; else printf '%s\n' "${!out_v}"; fi
  done
else
  printf '%s\n' 'kernel: docker0: port 1(veth0) entered forwarding state' 'kernel: eth0: link up' 'kernel: EXT4-fs (sda1): mounted filesystem'
fi
exit "${!rc_v:-0}"
MOCK
  chmod +x "$1/journalctl"
  cp "$1/journalctl" "$1/dmesg"
}

# #10045: sudo models the KDENY_KERNEL_STREAM fixed-argv grant. sudo matches the resolved
# command PLUS its argument list literally, so the mock does too — a journalctl invocation
# must be exactly `-n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat`, and any
# drift IS a denial on a real host. The refusal is rc 64 mock-named (never `sudo:`-shaped, so
# a drifted argv cannot pass as a grant-absent host). Other argv resolve through the generic
# flag-strip/PATH-exec path below (the fleet's other NOPASSWD grants are unaffected).
#   MOCK_SUDO_LOG     one line per invocation (the full raw argv) — the evidence channel for
#                     "the privileged arm ran". klog alone cannot discriminate: a journalctl
#                     line lands there whether it was exec'd through sudo or read unprivileged.
#   MOCK_SUDO_DENY    the grant is absent: a journalctl invocation is refused on STDERR (rc 1)
#                     and never exec'd; a `DENY` marker lands in MOCK_SUDO_LOG so a fixture can
#                     count accepted vs refused attempts and prove "zero unprivileged
#                     journalctl runs" arithmetically. Two denial bodies, both pinned to
#                     REAL shapes (see PROVENANCE): `rs` = the sudo-rs denial recorded live
#                     against this fleet (`sudo: deploy : command not allowed`, the 2026-05-20
#                     learning's observed emission); `gnu` = GNU sudo's policy denial,
#                     `Sorry, user deploy is not allowed to execute ...`, the same body
#                     infra-config-apply.test.sh:842 models and infra-config-apply.sh:742's
#                     matcher enumerates.
#   MOCK_SUDO_WARN=1  an ACCEPTED run also emits a `sudo:`-prefixed WARNING on stderr (the
#                     `sudo: unable to resolve host` class, real on minimal cloud images) —
#                     merged into the reader's 2>&1 capture to exercise the post-check strip:
#                     a warning must never count as a journal line (`empty` misread as `ok`),
#                     and must never masquerade as a denial (it carries no denial PHRASE).
create_mock_sudo() {
  cat > "$1/sudo" << 'MOCK'
#!/bin/bash
if [[ -n "${MOCK_SUDO_LOG:-}" ]]; then printf '%s\n' "$*" >> "$MOCK_SUDO_LOG"; fi
if [[ " $* " == *" journalctl "* || " $* " == *"/journalctl "* ]]; then
  if [[ -n "${MOCK_SUDO_DENY:-}" ]]; then
    if [[ -n "${MOCK_SUDO_LOG:-}" ]]; then printf 'DENY\n' >> "$MOCK_SUDO_LOG"; fi
    case "$MOCK_SUDO_DENY" in
      rs)  echo 'sudo: deploy : command not allowed' >&2 ;;
      gnu) echo "Sorry, user deploy is not allowed to execute '/usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat' as root on soleur-web-platform." >&2 ;;
      *)   echo "sudo mock: unrecognized MOCK_SUDO_DENY value '$MOCK_SUDO_DENY' — the knob set is {rs, gnu}; an unrecognized value must be LOUD, not silently grant-present" >&2; exit 70 ;;
    esac
    exit 1
  fi
  if [[ "$*" != "-n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat" ]]; then
    echo "sudo mock: refusing a journalctl argv that is not the pinned KDENY_KERNEL_STREAM grant: $*" >&2
    exit 64
  fi
  # Accepted run: MOCK_SUDO_WARN emits sudo's own warning on stderr — real warnx class, no
  # denial phrase (it must never satisfy the fallback signature, and the post-check strip
  # must keep it out of the counted stream).
  if [[ "${MOCK_SUDO_WARN:-}" == "1" ]]; then
    echo 'sudo: unable to resolve host soleur-web-platform: Temporary failure in name resolution' >&2
  fi
fi
# Skip sudo flags (-n, --preserve-env=..., -E, etc.)
while [[ "${1:-}" == -* ]]; do shift; done
cmd="$1"; shift
# Resolve absolute paths via PATH so mocks shadow system binaries.
if [[ "$cmd" == /* ]]; then
  base=$(basename "$cmd")
  resolved=$(type -P "$base" 2>/dev/null || true)
  if [[ -n "$resolved" ]]; then
    exec "$resolved" "$@"
  fi
fi
exec "$cmd" "$@"
MOCK
  chmod +x "$1/sudo"
}

create_mock_chown() {
  cat > "$1/chown" << 'MOCK'
#!/bin/bash
exit 0
MOCK
  chmod +x "$1/chown"
}

create_mock_findmnt() {
  cat > "$1/findmnt" << 'MOCK'
#!/bin/bash
if [[ -n "${MOCK_FINDMNT_LOG:-}" ]]; then printf '%s\n' "$*" >> "$MOCK_FINDMNT_LOG"; fi
_fm_target="" _fm_prev=""
for _fm_a in "$@"; do
  [[ "$_fm_prev" == "--target" ]] && _fm_target="$_fm_a"
  _fm_prev="$_fm_a"
done
if [[ -n "$_fm_target" && ! -e "$_fm_target" ]]; then
  exit 1
fi
if [[ -n "${MOCK_FINDMNT_FAIL_ON_MATCH:-}" && "$*" == *"$MOCK_FINDMNT_FAIL_ON_MATCH"* ]]; then
  printf '%s\n' "${MOCK_FINDMNT_FAIL_SOURCE-}"
  exit "${MOCK_FINDMNT_FAIL_RC:-0}"
fi
if [[ -n "${MOCK_FINDMNT_FAIL_AFTER:-}" && -n "${MOCK_FINDMNT_LOG:-}" ]]; then
  _fm_cnt="$(wc -l < "$MOCK_FINDMNT_LOG" 2>/dev/null || echo 0)"
  if (( _fm_cnt >= MOCK_FINDMNT_FAIL_AFTER )); then
    printf '%s\n' "${MOCK_FINDMNT_FAIL_SOURCE-}"
    exit "${MOCK_FINDMNT_FAIL_RC:-0}"
  fi
fi
if [[ "${MOCK_FINDMNT_STACKED:-}" == "1" ]]; then
  printf '%s\n%s\n' "${MOCK_FINDMNT_STACKED_BASE:-/dev/mapper/workspaces}" "${MOCK_FINDMNT_SOURCE-/dev/mapper/workspaces}"
  exit "${MOCK_FINDMNT_RC:-0}"
fi
printf '%s\n' "${MOCK_FINDMNT_SOURCE-/dev/mapper/workspaces}"
exit "${MOCK_FINDMNT_RC:-0}"
MOCK
  chmod +x "$1/findmnt"
}

create_mock_seq() {
  cat > "$1/seq" << 'MOCK'
#!/bin/bash
echo "1"
MOCK
  chmod +x "$1/seq"
}

create_mock_flock() {
  cat > "$1/flock" << 'MOCK'
#!/bin/bash
if [[ "${MOCK_FLOCK_CONTENDED:-}" == "1" ]]; then
  exit 1
fi
exit 0
MOCK
  chmod +x "$1/flock"
}

create_mock_systemctl() {
  cat > "$1/systemctl" << 'MOCK'
#!/bin/bash
# Verb-aware systemctl mock (#6178). The quiesce/enable verify helpers issue
# read-only `is-active`/`is-enabled` queries whose OUTPUT + exit code drive the
# quiesce/enable verdict, so a blanket exit-0 mock would mask them. Per-verb fail
# toggles let a test drive a TOLERATED stop/disable non-zero vs a GENUINE failure.
verb="$1"
# #6921/#8077 verb log: EVERY verb (queries included) is appended when MOCK_SYSTEMCTL_LOG is
# set, so a row can assert ORDER (capture before disable before stop) and ABSENCE (no
# `restart` on a refused unit). The mock rearm script appends its mode to the SAME log, which
# is what makes the capture-vs-stop ordering observable at all. A row asserting absence must
# first assert the log EXISTS — an absent log would satisfy "no restart" vacuously.
if [[ -n "${MOCK_SYSTEMCTL_LOG:-}" ]]; then printf '%s\n' "$verb" >> "$MOCK_SYSTEMCTL_LOG"; fi
# #8077 review: MOCK_SYSTEMCTL_WATCH (space-separated paths) — on enable/start, log whether each
# path exists AT THE MOMENT of the verb (`watch:<basename>=present|absent`), so a row can prove the
# enable handler retired the capture and removed the marker BEFORE it re-armed the unit.
if [[ -n "${MOCK_SYSTEMCTL_LOG:-}" && -n "${MOCK_SYSTEMCTL_WATCH:-}" && ( "$verb" == enable || "$verb" == start ) ]]; then
  for _w in $MOCK_SYSTEMCTL_WATCH; do
    if [[ -e "$_w" ]]; then _ws=present; else _ws=absent; fi
    printf 'watch:%s=%s\n' "$(basename "$_w")" "$_ws" >> "$MOCK_SYSTEMCTL_LOG"
  done
fi
# Stateful mode is OPT-IN (MOCK_SYSTEMCTL_STATEFUL=1): `stop` / `disable` leave markers and the
# queries read them back. Made default it would flip AC-Q5 (static /health 200 → still_serving)
# and AC-Q6 (static active → still_serving) to `quiesced`. Markers live beside this mock (a
# fresh mktemp -d per runner). The `disabled` marker matters only on a unit that STARTS enabled
# (MOCK_SYSTEMCTL_ENABLED_STATE=enabled): the stateful quiesce rows arm exactly that.
_sdir="$(dirname "$0")"
_stateful=0
if [[ "${MOCK_SYSTEMCTL_STATEFUL:-}" == "1" ]]; then _stateful=1; fi
case "$verb" in
  is-active)
    # `is-active [--quiet] <unit>`. Default: inactive (systemd exit 3). A test that
    # needs "unit still ACTIVE despite /health down" (arch P2-3) arms MOCK_SYSTEMCTL_ACTIVE=1.
    # MOCK_SYSTEMCTL_ACTIVE_STATE prints any other non-active state (e.g. `failed`, the
    # post-SIGKILL stop shape) with systemd's non-zero exit.
    if [[ "$_stateful" == "1" && -e "$_sdir/stopped" ]]; then echo inactive; exit 3; fi
    if [[ "${MOCK_SYSTEMCTL_ACTIVE:-}" == "1" ]]; then echo active; exit 0; fi
    echo "${MOCK_SYSTEMCTL_ACTIVE_STATE:-inactive}"; exit 3
    ;;
  is-enabled)
    # Echo the unit's enabled-state; exit 0 iff enabled (systemd convention).
    # Default "disabled" (a clean quiesced unit). Tests override via
    # MOCK_SYSTEMCTL_ENABLED_STATE (e.g. static | enabled | enabled-runtime | not-found).
    # `not-found` exits 4 — systemd >= 253 on an absent unit (prod: systemd 255).
    state="${MOCK_SYSTEMCTL_ENABLED_STATE:-disabled}"
    if [[ "$_stateful" == "1" && -e "$_sdir/disabled" ]]; then state=disabled; fi
    echo "$state"
    case "$state" in enabled|enabled-runtime) exit 0 ;; not-found) exit 4 ;; *) exit 1 ;; esac
    ;;
  show)
    # `show -p ExecStart …` — no output (the durable-backend branch stays skipped
    # in tests, matching pre-#6178 blanket-mock behavior).
    # `show -p ActiveEnterTimestamp --value …` prints MOCK_SYSTEMCTL_ACTIVE_ENTER (default empty —
    # systemd's value for a unit that has not entered active since boot): inngest_quiesce_state's
    # void rule reads it. #11920: a try-restart that actually fired records its OWN fresh value in
    # $_sdir/active_enter_ts (written by the try-restart arm below) — the post-restart read the
    # vector verify makes; the env var stays the PRE-restart baseline.
    if [[ " $* " == *" ActiveEnterTimestamp "* ]]; then
      if [[ -e "$_sdir/active_enter_ts" ]]; then cat "$_sdir/active_enter_ts"; else printf '%s\n' "${MOCK_SYSTEMCTL_ACTIVE_ENTER:-}"; fi
    fi
    exit 0
    ;;
  stop)
    [[ "${MOCK_SYSTEMCTL_STOP_FAIL:-}" == "1" ]] && exit 1
    if [[ "$_stateful" == "1" ]]; then : > "$_sdir/stopped"; fi
    exit 0 ;;
  disable)
    [[ "${MOCK_SYSTEMCTL_DISABLE_FAIL:-}" == "1" ]] && exit 1
    if [[ "$_stateful" == "1" ]]; then : > "$_sdir/disabled"; fi
    exit 0 ;;
  enable)  [[ "${MOCK_SYSTEMCTL_ENABLE_FAIL:-}" == "1" ]] && exit 1; exit 0 ;;
  start)   [[ "${MOCK_SYSTEMCTL_START_FAIL:-}" == "1" ]] && exit 1; exit 0 ;;
  try-restart)
    # #11920: try-restart restarts ONLY an active unit — on an inactive one it is a SILENT
    # exit-0 no-op (the shape the vector verify, not sudo rc, must catch). Honors the legacy
    # blanket fail plus MOCK_SYSTEMCTL_TRY_RESTART_FAIL; MOCK_SYSTEMCTL_TRY_RESTART_NOADVANCE
    # models an accepted restart whose ActiveEnterTimestamp nevertheless does not move. A
    # restart that fires records a fresh timestamp in $_sdir/active_enter_ts (the `show` arm
    # above reads it back; MOCK_SYSTEMCTL_ACTIVE_ENTER_AFTER overrides the value).
    [[ "${MOCK_SYSTEMCTL_FAIL:-}" == "1" ]] && exit 1
    [[ "${MOCK_SYSTEMCTL_TRY_RESTART_FAIL:-}" == "1" ]] && exit 1
    if [[ "${MOCK_SYSTEMCTL_ACTIVE:-}" == "1" ]] \
       && ! { [[ "$_stateful" == "1" ]] && [[ -e "$_sdir/stopped" ]]; } \
       && [[ "${MOCK_SYSTEMCTL_TRY_RESTART_NOADVANCE:-}" != "1" ]]; then
      printf '%s\n' "${MOCK_SYSTEMCTL_ACTIVE_ENTER_AFTER:-$(date)}" > "$_sdir/active_enter_ts"
    fi
    exit 0 ;;
esac
# restart + any other verb honor the legacy blanket fail toggle (existing tests).
if [[ "${MOCK_SYSTEMCTL_FAIL:-}" == "1" ]]; then
  exit 1
fi
exit 0
MOCK
  chmod +x "$1/systemctl"
}

# #6921 D1b mock rearm script (INNGEST_REARM_CMD). Appends the MODE it was invoked with to the
# systemctl verb log — the handler passes INNGEST_REARM_MODE=capture, so a `capture` line proves
# both that the capture ran and WHEN, relative to the unit verbs. Default: success with 2 ids.
#   MOCK_REARM_CAPTURE_FAIL=1   exit 1 with stderr text (carries a token-shaped string so a row
#                               can assert the journald tail is redacted, not raw);
#                               MOCK_REARM_CAPTURE_FAIL_TEXT overrides that text (the DSN-scrub row)
#   MOCK_REARM_CAPTURE_NOFILE=1 succeed WITHOUT persisting the capture file
#   MOCK_REARM_CAPTURE_EMPTY=1  success with captured:0 (an empty capture IS a capture)
#   MOCK_REARM_CAPTURE_SLEEP=N  block N seconds first (the bounded row). /bin/sleep directly:
#                               the PATH sleep is create_mock_sleep's no-op.
create_mock_rearm() {
  cat > "$1/inngest-rearm-reminders.sh" << 'MOCK'
#!/bin/bash
if [[ -n "${MOCK_SYSTEMCTL_LOG:-}" ]]; then printf '%s\n' "${INNGEST_REARM_MODE:-<unset>}" >> "$MOCK_SYSTEMCTL_LOG"; fi
if [[ -n "${MOCK_REARM_CAPTURE_SLEEP:-}" ]]; then /bin/sleep "$MOCK_REARM_CAPTURE_SLEEP"; fi
if [[ "${MOCK_REARM_CAPTURE_FAIL:-}" == "1" ]]; then
  echo "${MOCK_REARM_CAPTURE_FAIL_TEXT:-ERROR: capture: enumeration failed (mock) auth=dp.st.prd.MOCKLEAKVALUE123}" >&2
  exit 1
fi
# The real script persists the capture to INNGEST_CUTOVER_CAPTURE_FILE; the handler hashes that
# file into the quiesce marker, so the mock writes it too. MOCK_REARM_CAPTURE_NOFILE=1 skips it.
_cf="${INNGEST_CUTOVER_CAPTURE_FILE:-}"
if [[ "${MOCK_REARM_CAPTURE_EMPTY:-}" == "1" ]]; then
  if [[ -n "$_cf" && "${MOCK_REARM_CAPTURE_NOFILE:-}" != "1" ]]; then printf '[]' > "$_cf"; fi
  echo "{\"captured\":0,\"reminder_ids\":[],\"capture_file\":\"$_cf\"}"
  exit 0
fi
if [[ -n "$_cf" && "${MOCK_REARM_CAPTURE_NOFILE:-}" != "1" ]]; then
  printf '[{"reminder_id":"r1","fire_at":4102444800000},{"reminder_id":"r2","fire_at":4102444800000}]' > "$_cf"
fi
echo "{\"captured\":2,\"reminder_ids\":[\"r1\",\"r2\"],\"capture_file\":\"$_cf\"}"
exit 0
MOCK
  chmod +x "$1/inngest-rearm-reminders.sh"
}

create_mock_df() {
  cat > "$1/df" << 'MOCK'
#!/bin/bash
echo "Avail"
if [[ "${MOCK_DF_LOW:-}" == "1" ]]; then
  echo "1000000"
else
  echo "20000000"
fi
MOCK
  chmod +x "$1/df"
}

create_mock_doppler() {
  cat > "$1/doppler" << 'MOCK'
#!/bin/bash
if [[ "${1:-}" == "secrets" && "${2:-}" == "get" ]]; then
  # #7095: record every `secrets get <NAME>` so a test can COUNT attempts. The count is the
  # only observation channel for R25's "retry-then-degrade" — a log-CONTENT assertion cannot
  # tell one attempt from three, so without this the retry is mutable while green.
  if [[ -n "${MOCK_DOPPLER_GET_LOG:-}" ]]; then printf '%s\n' "${3:-}" >> "$MOCK_DOPPLER_GET_LOG"; fi
  # #7095 MOCK_DOPPLER_GET_FAIL — the fixture the 2026-07-30 outage needs, and the one the
  # pre-existing MOCK_DOPPLER_FAIL structurally CANNOT provide (R26): that one fails
  # `secrets download` too, so resolve_env_file aborts the deploy long before
  # zot_gate_and_login is ever reached. Here `secrets download` still SUCCEEDS and only
  # `secrets get` fails — exactly the live shape, where the host's boot-baked service token
  # was revoked but the deploy kept running all the way to the GHCR pull.
  #   empty -> rc=0 with EMPTY stdout. The MORE LIKELY real shape and, before this change,
  #            entirely unmeasured: the web host's vector.service runs `doppler run` off the
  #            SAME dead EnvironmentFile and kept shipping rows throughout the incident, so
  #            this credential evidently still EXECS. A fixture that only asserts a non-zero
  #            exit asserts a scenario that may not be this outage.
  #   rc    -> non-zero exit with stderr on the error channel (MOCK_DOPPLER_GET_FAIL_STDERR).
  case "${MOCK_DOPPLER_GET_FAIL:-}" in
    empty) exit 0 ;;
    # #7095 R3 (F11) — rc_nonempty: non-zero exit WITH output on stdout. Without this mode
    # CRED_EMPTY is a ONE-VALUED CONSTANT across the whole suite: both `empty` and `rc` yield
    # empty=1, so mutating the marker's `empty=${CRED_EMPTY}` to a hardcoded `empty=1` passed
    # 196/196. The field whose entire purpose is distinguishing the rc=0/empty=1 shape carried
    # no checkable information. This is the other side of that transform.
    rc_nonempty)
      printf '%s' "${MOCK_DOPPLER_GET_NONEMPTY_VALUE:-partial-output}"
      printf '%s\n' "${MOCK_DOPPLER_GET_FAIL_STDERR:-Doppler Error: partial failure}" >&2
      exit "${MOCK_DOPPLER_GET_FAIL_RC:-1}"
      ;;
    rc)
      printf '%s\n' "${MOCK_DOPPLER_GET_FAIL_STDERR:-Doppler Error: you must provide a token}" >&2
      exit "${MOCK_DOPPLER_GET_FAIL_RC:-1}"
      ;;
  esac
  # #6005: `secrets get <NAME> --plain` → bare per-name value (read by prefetch_deploy_secrets
  # and the zot gate; the GHCR prelude that also read it was retired by #8036 1c).
  # A non-empty distinguishable value so the prelude exports (SENTRY_*, GHCR_*) are
  # observably set. MOCK_DOPPLER_GET_EMPTY simulates the pre-provisioning state
  # (credential not yet in Doppler) → empty value, prelude skips docker login.
  if [[ "${MOCK_DOPPLER_GET_EMPTY:-}" == "1" ]]; then exit 0; fi
  # #6122 zot dark-launch: ZOT_* are EMPTY by default (the merge-time dark state → the
  # unchanged GHCR pull path), so every legacy trace assertion stays single-pull. A test
  # arms MOCK_ZOT_CONFIGURED=1 to simulate the post-provisioning zot-primary state; then
  # ZOT_REGISTRY_URL resolves to the real private-net endpoint and the pull/login creds
  # are present.
  case "${3:-}" in
    ZOT_REGISTRY_URL)
      [[ "${MOCK_ZOT_CONFIGURED:-}" == "1" ]] && echo "10.0.1.30:5000"
      exit 0 ;;
    ZOT_PULL_USER|ZOT_PULL_TOKEN)
      [[ "${MOCK_ZOT_CONFIGURED:-}" == "1" ]] && echo "mock-${3}"
      exit 0 ;;
  esac
  if [[ "${3:-}" == "CUSTOMER_GITHUB_APP_PRIVATE_KEY" ]]; then
    _dp=""; _dc=""; _draw=0; _dprev=""
    for _a in "$@"; do
      [[ "$_dprev" == "--project" ]] && _dp="$_a"
      [[ "$_dprev" == "--config" ]] && _dc="$_a"
      [[ "$_a" == "--raw" ]] && _draw=1
      _dprev="$_a"
    done
    if [[ "$_dp" == "soleur-github-app" && "$_dc" == "prd" && "$_draw" == 1 ]]; then
      if [[ -n "${MOCK_DOPPLER_CALL_LOG:-}" ]]; then
        printf 'project=%s config=%s secret=%s token=%s\n' "$_dp" "$_dc" "CUSTOMER_GITHUB_APP_PRIVATE_KEY" "${DOPPLER_TOKEN:-}" >> "$MOCK_DOPPLER_CALL_LOG"
      fi
      if [[ "${MOCK_GAK_CUST_FAIL:-}" == "1" ]]; then
        printf 'Doppler Error: customer key fetch failed %s\n' "${MOCK_GAK_STDERR_CANARY:-}" >&2
        exit 1
      fi
      if [[ -n "${MOCK_GAK_CUST_BODY:-}" ]]; then
        grep -m1 '^CUSTOMER_GITHUB_APP_PRIVATE_KEY=' "$MOCK_GAK_CUST_BODY" | awk '{sub(/^CUSTOMER_GITHUB_APP_PRIVATE_KEY=/,""); gsub(/\\n/,"\n"); printf "%s\n", $0}'
        exit 0
      fi
      exit 1
    fi
  fi
  if [[ "${3:-}" == "GITHUB_APP_PRIVATE_KEY" ]]; then
    # Guard 7's boot overlay now reads the single key with `secrets get --raw` rather than bulk-downloading
    # the isolated project. Serve the same fixture key, undoing the docker-format literal `\n` join.
    _dp=""; _dprev=""
    for _a in "$@"; do
      [[ "$_dprev" == "--project" ]] && _dp="$_a"
      _dprev="$_a"
    done
    if [[ "$_dp" == "soleur-github-app" ]]; then
      if [[ -n "${MOCK_DOPPLER_CALL_LOG:-}" ]]; then
        _dc=""
        _dprev=""
        for _a in "$@"; do
          [[ "$_dprev" == "--config" ]] && _dc="$_a"
          _dprev="$_a"
        done
        printf 'project=%s config=%s token=%s\n' "$_dp" "$_dc" "${DOPPLER_TOKEN:-}" >> "$MOCK_DOPPLER_CALL_LOG"
      fi
      if [[ -n "${MOCK_GAK_APP_FAIL_FIRST:-}" && -f "$MOCK_GAK_APP_FAIL_FIRST" ]]; then
        _gn=$(cat "$MOCK_GAK_APP_FAIL_FIRST" 2>/dev/null || echo 0)
        if [[ "$_gn" =~ ^[0-9]+$ ]] && (( _gn > 0 )); then
          echo $(( _gn - 1 )) > "$MOCK_GAK_APP_FAIL_FIRST"
          printf 'Doppler Error: transient %s\n' "${MOCK_GAK_STDERR_CANARY:-}" >&2
          exit 1
        fi
      fi
      if [[ "${MOCK_GAK_APP_FAIL:-}" == "1" ]]; then
        printf 'Doppler Error: invalid service token %s\n' "${MOCK_GAK_STDERR_CANARY:-}" >&2
        exit 1
      fi
      if [[ -n "${MOCK_GAK_APP_BODY:-}" ]]; then
        grep -m1 '^GITHUB_APP_PRIVATE_KEY=' "$MOCK_GAK_APP_BODY" | awk '{sub(/^GITHUB_APP_PRIVATE_KEY=/,""); gsub(/\\n/,"\n"); printf "%s\n", $0}'
        exit 0
      fi
      printf 'mock-isolated-app-key'
      exit 0
    fi
  fi
  echo "mock-${3:-VALUE}"
  exit 0
fi
if [[ "${1:-}" == "secrets" && "${2:-}" == "download" ]]; then
  # #8609 Guard 7: `secrets download` answers PER --project, and every call is logged with the
  # DOPPLER_TOKEN it ran under (MOCK_DOPPLER_CALL_LOG) — the only channel that shows WHICH
  # credential read WHICH project. The default prd body carries a key line, because a deploy whose
  # env holds no GITHUB_APP_PRIVATE_KEY is now refused at the canary (github_app_key_missing).
  # MOCK_GAK_PRD_BODY / MOCK_GAK_APP_BODY name files served verbatim; MOCK_GAK_APP_FAIL=1 fails the
  # isolated project with a token-shaped stderr the overlay must never forward.
  _dp=""; _dc=""; _dprev=""
  for _a in "$@"; do
    [[ "$_dprev" == "--project" ]] && _dp="$_a"
    [[ "$_dprev" == "--config" ]] && _dc="$_a"
    _dprev="$_a"
  done
  if [[ -n "${MOCK_DOPPLER_CALL_LOG:-}" ]]; then
    printf 'project=%s config=%s token=%s\n' "$_dp" "$_dc" "${DOPPLER_TOKEN:-}" >> "$MOCK_DOPPLER_CALL_LOG"
  fi
  if [[ "$_dp" == "soleur-github-app" ]]; then
    # MOCK_GAK_APP_FAIL_FIRST names a counter file: while it holds N > 0 the call fails and
    # decrements it (a transient Doppler error the overlay's bounded retry must absorb).
    if [[ -n "${MOCK_GAK_APP_FAIL_FIRST:-}" && -f "$MOCK_GAK_APP_FAIL_FIRST" ]]; then
      _gn=$(cat "$MOCK_GAK_APP_FAIL_FIRST" 2>/dev/null || echo 0)
      if [[ "$_gn" =~ ^[0-9]+$ ]] && (( _gn > 0 )); then
        echo $(( _gn - 1 )) > "$MOCK_GAK_APP_FAIL_FIRST"
        printf 'Doppler Error: transient %s\n' "${MOCK_GAK_STDERR_CANARY:-}" >&2
        exit 1
      fi
    fi
    if [[ "${MOCK_GAK_APP_FAIL:-}" == "1" ]]; then
      printf 'Doppler Error: invalid service token %s\n' "${MOCK_GAK_STDERR_CANARY:-}" >&2
      exit 1
    fi
    if [[ -n "${MOCK_GAK_APP_BODY:-}" ]]; then cat "$MOCK_GAK_APP_BODY"; exit 0; fi
    printf 'GITHUB_APP_PRIVATE_KEY=%s\n' "mock-isolated-app-key"
    exit 0
  fi
  if [[ -n "${MOCK_GAK_PRD_BODY:-}" ]]; then cat "$MOCK_GAK_PRD_BODY"; exit 0; fi
  # DOPPLER_PROJECT/CONFIG/ENVIRONMENT: `doppler secrets download` ALWAYS injects them; resolve_inngest_link's scope guard reads them.
  printf 'KEY=value\nDOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nDOPPLER_ENVIRONMENT=prd\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=%s\n' "mock-prd-app-key"
  exit 0
fi
if [[ "${1:-}" == "secrets" ]]; then
  echo "KEY=value"
  exit 0
fi
exit 0
MOCK
  chmod +x "$1/doppler"
}

# Unified docker mock. Behavior selected at runtime via MOCK_DOCKER_MODE env var.
# Writing one mock (not five) eliminates drift across test scenarios.
create_docker_mock() {
  cat > "$1/docker" << 'MOCK'
#!/bin/bash
_ltok_in=""; case " $* " in *" --password-stdin "*) [ -t 0 ] || _ltok_in="$(timeout 2 cat)" ;; esac
mode="${MOCK_DOCKER_MODE:-default}"

# #10479: `docker port <name> 3443/tcp` (the host :443 pre-swap check). Answered WITHOUT a DOCKER_TRACE line so the exact-order
# trace rows are unchanged. Default rc 1 = the running prod container does not publish 3443, i.e. it does not own host :443.
if [[ "${1:-}" == "port" ]]; then exit "${MOCK_DOCKER_PORT_RC:-1}"; fi

# #13365: per-generation LUKS worktrees root helpers (soleur-worktrees-prep / soleur-worktrees-reap) and
# post-swap `docker inspect -f '{{.State.Running}}' soleur-web-platform`. Answered BEFORE MOCK_RELAY_SEQ_LOG /
# MOCK_GAK_LOG / MOCK_DOCKER_STOPRM_LOG / mode case so existing exact-order trace rows stay untouched while
# faithfully executing the directory prep/reap against the temp WORKTREE_HOST_ROOT.
if [[ "${1:-}" == "rm" && ( "$*" == *"soleur-worktrees-prep"* || "$*" == *"soleur-worktrees-reap"* ) ]]; then
  exit 0
fi
if [[ "${1:-}" == "run" && "$*" == *"soleur-worktrees-prep"* ]]; then
  if [[ -n "${MOCK_WORKTREES_PREP_LOG:-}" ]]; then printf '%s\n' "$*" >> "$MOCK_WORKTREES_PREP_LOG"; fi
  if [[ "${MOCK_WORKTREES_PREP_FAIL:-}" == "1" ]]; then
    echo "docker: soleur-worktrees-prep failed (mock)" >&2
    exit 1
  fi
  _wtp_root=""; _wtp_gen=""; _wtp_script=""; _wtp_prev=""
  for _wtp_a in "$@"; do
    [[ "$_wtp_prev" == "-v" && "$_wtp_a" == *":/worktrees-root" ]] && _wtp_root="${_wtp_a%:/worktrees-root}"
    [[ "$_wtp_prev" == "-e" && "$_wtp_a" == WORKTREE_GEN=* ]] && _wtp_gen="${_wtp_a#WORKTREE_GEN=}"
    [[ "$_wtp_prev" == "-c" ]] && _wtp_script="$_wtp_a"
    _wtp_prev="$_wtp_a"
  done
  if [[ -z "$_wtp_root" || -z "$_wtp_script" ]]; then
    echo "docker mock: soleur-worktrees-prep missing -v /worktrees-root or -c script" >&2
    exit 64
  fi
  _wtp_rewritten="${_wtp_script//\/worktrees-root/$_wtp_root}"
  _wtp_mock_dir="$(dirname "$0")"
  WORKTREE_GEN="$_wtp_gen" PATH="$_wtp_mock_dir:/usr/local/bin:/usr/bin:/bin" /bin/sh -c "$_wtp_rewritten"
  exit $?
fi
if [[ "${1:-}" == "run" && "$*" == *"soleur-worktrees-reap"* ]]; then
  if [[ -n "${MOCK_WORKTREES_REAP_LOG:-}" ]]; then printf '%s\n' "$*" >> "$MOCK_WORKTREES_REAP_LOG"; fi
  if [[ "${MOCK_WORKTREES_REAP_FAIL:-}" == "1" ]]; then
    echo "docker: soleur-worktrees-reap failed (mock)" >&2
    exit 1
  fi
  _wtr_root=""; _wtr_mode=""; _wtr_gen=""; _wtr_carry=""; _wtr_script=""; _wtr_prev=""
  for _wtr_a in "$@"; do
    [[ "$_wtr_prev" == "-v" && "$_wtr_a" == *":/worktrees-root" ]] && _wtr_root="${_wtr_a%:/worktrees-root}"
    [[ "$_wtr_prev" == "-e" && "$_wtr_a" == REAP_MODE=* ]] && _wtr_mode="${_wtr_a#REAP_MODE=}"
    [[ "$_wtr_prev" == "-e" && "$_wtr_a" == TARGET_GEN=* ]] && _wtr_gen="${_wtr_a#TARGET_GEN=}"
    [[ "$_wtr_prev" == "-e" && "$_wtr_a" == CARRY_ID=* ]] && _wtr_carry="${_wtr_a#CARRY_ID=}"
    [[ "$_wtr_prev" == "-c" ]] && _wtr_script="$_wtr_a"
    _wtr_prev="$_wtr_a"
  done
  if [[ -z "$_wtr_root" || -z "$_wtr_script" ]]; then
    echo "docker mock: soleur-worktrees-reap missing -v /worktrees-root or -c script" >&2
    exit 64
  fi
  _wtr_rewritten="${_wtr_script//\/worktrees-root/$_wtr_root}"
  # MOCK_WORKTREES_REAP_PATH_PREPEND (#13975 D1): test-only seam to shadow an in-container tool (e.g. a failing
  # `find`) so the backup-pending marker probe's fail-closed branch is exercised independent of the runner's uid.
  # MOCK_WORKTREES_REAP_SHELL (#13975 J2): run the script under another POSIX shell (dash, as in the image).
  REAP_MODE="$_wtr_mode" TARGET_GEN="$_wtr_gen" CARRY_ID="$_wtr_carry" PATH="${MOCK_WORKTREES_REAP_PATH_PREPEND:+${MOCK_WORKTREES_REAP_PATH_PREPEND}:}/usr/local/bin:/usr/bin:/bin" "${MOCK_WORKTREES_REAP_SHELL:-/bin/sh}" -c "$_wtr_rewritten"
  exit $?
fi
if [[ "${1:-}" == "inspect" && "$*" == *"State.Running"* && "${*: -1}" == "soleur-web-platform" ]]; then
  printf '%s\n' "${MOCK_PROD_RUNNING-true}"
  exit 0
fi

# #12167 PR-E. MOCK_RELAY_SEQ_LOG records `run <--name>`, `stop|rm <name>` and `probe <peer>` in order (the canary-gone-before-prod and
# probe-after-swap rows). The relay peer probe is the one `docker exec` carrying RELAY_PROBE_PEER=: it is answered here, in EVERY mode and
# without a DOCKER_TRACE line (so no exact-order trace row changes), with MOCK_RELAY_PROBE_OUT on stdout (printf, no newline: the real script
# prints none) and MOCK_RELAY_PROBE_RC as its exit code; its flattened argv goes to MOCK_RELAY_PROBE_LOG.
if [[ -n "${MOCK_RELAY_SEQ_LOG:-}" ]]; then
  case "${1:-}" in
    stop|rm) printf '%s %s\n' "$1" "${*: -1}" >> "$MOCK_RELAY_SEQ_LOG" ;;
    run) _rn=""; _rp=""; for _ra in "$@"; do [[ "$_rp" == "--name" ]] && _rn="$_ra"; _rp="$_ra"; done; printf 'run %s\n' "$_rn" >> "$MOCK_RELAY_SEQ_LOG" ;;
  esac
fi
if [[ "${1:-}" == "exec" && "$*" == *"RELAY_PROBE_PEER="* ]]; then
  printf '%s\n' "$*" | tr '\n' ' ' | sed 's/ $//' >> "${MOCK_RELAY_PROBE_LOG:-/dev/null}"
  printf '\n' >> "${MOCK_RELAY_PROBE_LOG:-/dev/null}"
  _rpeer="${*#*RELAY_PROBE_PEER=}"; printf 'probe %s\n' "${_rpeer%% *}" >> "${MOCK_RELAY_SEQ_LOG:-/dev/null}"
  printf '%s' "${MOCK_RELAY_PROBE_OUT:-}"
  exit "${MOCK_RELAY_PROBE_RC:-0}"
fi
# #13769 PQC post-swap probes: intercepted ahead of MOCK_EXEC_ALL_LOG and MOCK_DOCKER_MODE
# so existing deploy trace/seq/exec-log assertions stay untouched.
if [[ "${1:-}" == "exec" && "$*" == *"PQC_RUNTIME_PROBE=1"* ]]; then
  printf '%s\n' "$*" | tr '\n' ' ' | sed 's/ $//' >> "${MOCK_PQC_RUNTIME_LOG:-/dev/null}"
  if [[ -n "${MOCK_PQC_RUNTIME_OUT+x}" ]]; then
    printf '%s' "$MOCK_PQC_RUNTIME_OUT"
  else
    printf 'v24.23.0 3.5.9\nOpenSSH_10.0p2 Debian-7, OpenSSL 3.5.9\nyes\n'
  fi
  exit "${MOCK_PQC_RUNTIME_RC:-0}"
fi
if [[ "${1:-}" == "exec" && "$*" == *"PQC_PEER_KEX_PEER="* ]]; then
  printf '%s\n' "$*" | tr '\n' ' ' | sed 's/ $//' >> "${MOCK_PQC_PEER_KEX_LOG:-/dev/null}"
  if [[ -n "${MOCK_PQC_PEER_KEX_OUT+x}" ]]; then
    printf '%s' "$MOCK_PQC_PEER_KEX_OUT"
  else
    printf '8443 TLSv1.3 X25519MLKEM768 ok\n8445 TLSv1.3 X25519MLKEM768 ok\n'
  fi
  exit "${MOCK_PQC_PEER_KEX_RC:-0}"
fi
if [[ "${1:-}" == "exec" && "$*" == *"PQC_INNGEST_KEX_PROBE=1"* ]]; then
  printf '%s\n' "$*" | tr '\n' ' ' | sed 's/ $//' >> "${MOCK_PQC_INNGEST_KEX_LOG:-/dev/null}"
  if [[ -n "${MOCK_PQC_INNGEST_KEX_OUT+x}" ]]; then
    printf '%s' "$MOCK_PQC_INNGEST_KEX_OUT"
  else
    printf 'TLSv1.3 X25519MLKEM768 ok\n'
  fi
  exit "${MOCK_PQC_INNGEST_KEX_RC:-0}"
fi

# #9871 canary DIAG bundle. The bundle is ONE `docker exec ... /bin/sh -c <script> soleur-canary-diag`;
# the trailing literal is `$0` inside the script and is the token this arm keys on. It sits BEFORE the
# Guard-2 argv recorder and the bwrap-substring arms on purpose: the script text itself names bwrap, so
# any later arm would record it as a second probe exec and break Guard 2's "exactly one bwrap exec".
#   MOCK_CANARY_SEQ_LOG   every diag exec / docker stop / docker rm appends its verb (ORDER rows)
#   MOCK_CANARY_DIAG_LOG  the raw argv of each diag exec (COUNT rows)
#   MOCK_CANARY_DIAG_OUT  stdout (default: a benign eleven-section body, the REAL script's section names); _RC exit code; _SLEEP seconds
#                         (/bin/sleep directly -- the PATH sleep is a no-op); _BIG=1 prepends 4 MB.
if [[ "${1:-}" == "exec" ]]; then
  for _a in "$@"; do
    if [[ "$_a" == "soleur-canary-diag" ]]; then
      printf 'diag\n' >> "${MOCK_CANARY_SEQ_LOG:-/dev/null}"
      printf '%s\n' "$*" >> "${MOCK_CANARY_DIAG_LOG:-/dev/null}"
      if [[ -n "${MOCK_CANARY_DIAG_SLEEP:-}" ]]; then /bin/sleep "$MOCK_CANARY_DIAG_SLEEP"; fi
      if [[ "${MOCK_CANARY_DIAG_BIG:-}" == "1" ]]; then head -c 4194304 /dev/zero | tr '\0' 'x'; echo; fi
      if [[ -n "${MOCK_CANARY_DIAG_OUT+x}" ]]; then
        printf '%s' "$MOCK_CANARY_DIAG_OUT"
      else
        printf '%s\n' 'id uid=1001 gid=1001' \
          'proc CapInh=0000000000000000 CapPrm=0000000000000000 CapEff=0000000000000000 CapBnd=00000000a80425fb CapAmb=0000000000000000 NoNewPrivs=0 Seccomp=2 ' \
          'lsm soleur-bwrap (enforce)' \
          'files bwrap=755/root/51584 shim=755/root/9000 which=/usr/local/bin/bwrap real=/usr/bin/bwrap' \
          'caps bwrap=none' \
          'prov sha=0123456789abcdef ver=0.334.1' \
          'direct_version rc=0 bubblewrap 0.8.0' \
          'direct_probe rc=1 bwrap: No permissions to create new namespace' \
          "sdk_probe rc=1 bwrap: Can't mount proc on /newroot/proc: Operation not permitted" \
          'sdk_noproc rc=0 ' \
          'kernel_ns restrict=0 clone=n/a max=63000'
      fi
      exit "${MOCK_CANARY_DIAG_RC-0}"
    fi
  done
fi
# The faithful replay (`node sandbox-canary.mjs --replay`) answers from env so a row can drive a sandbox_broken
# verdict through run_canary_replay. Unset => fall through (old behaviour). `--replay-outer` is a TRIPWIRE: the
# outer-wrap deploy call is retired (#10454, ADR-079 addendum 2026-10-19), so any exec carrying it is recorded
# in the sequence log and the D6d absence row fails.
if [[ "${1:-}" == "exec" ]]; then
  for _a in "$@"; do
    if [[ "$_a" == "--replay" && -n "${MOCK_CANARY_REPLAY_OUT:-}" ]]; then printf '%s' "$MOCK_CANARY_REPLAY_OUT"; exit 0; fi
    if [[ "$_a" == "--replay-outer" ]]; then
      printf '%s\n' "replay-outer" >> "${MOCK_CANARY_SEQ_LOG:-/dev/null}"
      if [[ -n "${MOCK_CANARY_REPLAY_OUTER_OUT:-}" ]]; then printf '%s' "$MOCK_CANARY_REPLAY_OUTER_OUT"; exit 0; fi
    fi
  done
fi
# Teardown order: stop/rm append to the same sequence log, then fall through to the mode arms.
if [[ "${1:-}" == "stop" || "${1:-}" == "rm" ]]; then printf '%s\n' "$1" >> "${MOCK_CANARY_SEQ_LOG:-/dev/null}"; fi
# The host-side bundle sections read the canary's HostConfig through `docker inspect -f`. The mock models
# what REAL docker prints (#9871 review): a bare {{.HostConfig.SecurityOpt}} renders the WHOLE ~12 KB
# seccomp profile inline (the CLI reads the --security-opt seccomp=<file> at `docker run` time). The mock
# PARSES the template: every {{field}} must be one the bundle is allowed to read (an unknown one -- a
# `{{json .Config}}`, a comment-wrapped printf -- is a template error, as it would be a leak or a no-op in
# production), and the SecurityOpt range cuts each entry at the WIDTH the template names. The output is
# composed from the fields the template names, so a template that bundles posture with a bare SecurityOpt
# loses its tail exactly as it does on real docker.
#   MOCK_INSPECT_SLEEP=<s>         the host-side inspect hangs (/bin/sleep directly)
#   MOCK_DOCKER_VERSION_SLEEP=<s>  `docker version` hangs
if [[ "${1:-}" == "version" && -n "${MOCK_DOCKER_VERSION_SLEEP:-}" ]]; then /bin/sleep "$MOCK_DOCKER_VERSION_SLEEP"; fi
if [[ "${1:-}" == "inspect" ]]; then
  for _a in "$@"; do
    if [[ "$_a" == *HostConfig.CapAdd* || "$_a" == *HostConfig.SecurityOpt* ]]; then
      if [[ -n "${MOCK_INSPECT_SLEEP:-}" ]]; then /bin/sleep "$MOCK_INSPECT_SLEEP"; fi
      _re='^\{\{range \.HostConfig\.SecurityOpt\}\}\{\{printf "%\.([0-9]+)s" \.\}\} \{\{end\}\}$'
      if [[ "$_a" == *printf* && ! "$_a" =~ $_re ]]; then echo "template parsing error: printf outside the SecurityOpt range form" >&2; exit 1; fi
      _rest="$_a"
      while [[ "$_rest" =~ \{\{([^}]*)\}\} ]]; do
        _f="${BASH_REMATCH[1]}"
        case "$_f" in
          .HostConfig.CapAdd|.HostConfig.CapDrop|.HostConfig.Privileged|.AppArmorProfile|.HostConfig.SecurityOpt|'range .HostConfig.SecurityOpt'|end) ;;
          'printf "%.'[0-9]*'s" .') ;;
          *) echo "template parsing error: unknown field {{$_f}}" >&2; exit 1 ;;
        esac
        _rest="${_rest#*"${BASH_REMATCH[0]}"}"
      done
      _out=""
      [[ "$_a" == *HostConfig.CapAdd* ]] && _out+="capadd=[] "
      [[ "$_a" == *HostConfig.CapDrop* ]] && _out+="capdrop=[ALL] "
      if [[ "$_a" == *HostConfig.SecurityOpt* ]]; then
        _prof="{\"defaultAction\":\"SCMP_ACT_ERRNO\",\"syscalls\":[{\"names\":[\"$(head -c 12000 /dev/zero | tr '\0' 'x')\"]}]}"
        if [[ "$_a" =~ $_re ]]; then
          _w="${BASH_REMATCH[1]}"; _e1="apparmor=soleur-bwrap"; _e2="seccomp=$_prof"
          _out+="${_e1:0:_w} ${_e2:0:_w} "
        else
          _out+="secopt=[apparmor=soleur-bwrap seccomp=$_prof] "
        fi
      fi
      [[ "$_a" == *HostConfig.Privileged* ]] && _out+="priv=false "
      [[ "$_a" == *AppArmorProfile* ]] && _out+="aa=soleur-bwrap"
      printf '%s\n' "$_out"
      exit 0
    fi
  done
fi

# #5669 cron-drain in-flight probe: `docker exec soleur-web-platform pgrep -f
# claude`. Handled BEFORE the mode case so every swap-reaching test (trace AND
# default) gets a bounded drain — without this the generic `exec`→exit-0 path
# makes cron_in_flight loop until CRON_DRAIN_TIMEOUT. Default: NO claude in
# flight (exit 1) → zero-wait drain, no hang. Armed via MOCK_CRON_INFLIGHT_FILE
# (a countdown of remaining in-flight polls; decremented each call). The `bwrap`
# canary sandbox `docker exec` has no `pgrep` arg so it falls through untouched.
if [[ "${1:-}" == "exec" ]]; then
  for _a in "$@"; do
    if [[ "$_a" == "pgrep" ]]; then
      _f="${MOCK_CRON_INFLIGHT_FILE:-}"
      if [[ -n "$_f" && -f "$_f" ]]; then
        _n=$(cat "$_f" 2>/dev/null || echo 0)
        if [[ "$_n" =~ ^[0-9]+$ ]] && (( _n > 0 )); then
          echo $(( _n - 1 )) > "$_f"
          exit 0   # claude in flight
        fi
      fi
      exit 1       # no claude in flight (default)
    fi
  done
fi

# #8016 Guard 2, BEFORE the mode case: record the RAW argv of every `docker exec` that carries a
# bwrap argument, one space-joined line per exec, to MOCK_DOCKER_ARGV_LOG. It sits here and not
# in the bwrap-trace / bwrap-fail arms because several modes (trace, apparmor-trace, default)
# also answer the probe's exec and both of those arms `exit` early. A file, not stdout: the
# probe's stdout is folded through _cred_err_tail (200-char tail), which would drop a token.
if [[ "${1:-}" == "exec" && -n "${MOCK_DOCKER_ARGV_LOG:-}" ]]; then
  for _a in "$@"; do
    if [[ "$_a" == *bwrap* ]]; then
      printf '%s\n' "$*" >> "$MOCK_DOCKER_ARGV_LOG"
      break
    fi
  done
fi

# #8609 Guard 7, BEFORE the mode case so it works in every mode.
#   MOCK_GAK_LOG: every named `run` appends `run:<name> env_token=<0|1>` — env_token=1 when the
#   App-key read token (MOCK_GAK_TOKEN) appears in ANY non-MOCK_ variable of the environment docker
#   was handed OR anywhere in its argv (a `-e X=<token>`) — and its --env-file is snapshotted beside
#   the log (ci-deploy.sh deletes the real one at exit). The probe exec appends
#   `probe:<container> token=<0|1> key_argv=<0|1> isolated=<0|1>` (token: env or argv; key_argv:
#   MOCK_GAK_KEY_MARK, a slice of a fixture key, on the HOST argv; isolated: the exec is exactly the
#   `/bin/sh -c '… exec /usr/bin/env -i … /usr/local/bin/node "$1"'` form), so order, target and
#   leaks are observable. Answered here WITHOUT a DOCKER_TRACE line, so the exact-order trace rows
#   are untouched. Default: one `ok` verdict line. MOCK_GAK_PROBE_OUT (exact stdout, may be empty)
#   and MOCK_GAK_PROBE_RC override it. MOCK_GAK_PLANTED_NODE=1 models a prd-planted `node` on the
#   container PATH: an exec that is NOT isolated runs it, and it answers `ok` whatever the key.
# MOCK_EXEC_ALL_LOG records EVERY docker exec in order (moved above the GitHub App key probe handler, which exits, so the F4 ordering row can
# compare the key gate's exec with the smoke's).
if [[ "${1:-}" == "exec" && -n "${MOCK_EXEC_ALL_LOG:-}" ]]; then printf '%s\n' "$*" >> "$MOCK_EXEC_ALL_LOG"; fi
if [[ -n "${MOCK_GAK_LOG:-}" && "${1:-}" == "run" ]]; then
  _gn=""; _gef=""; _gp=""
  for _a in "$@"; do
    [[ "$_gp" == "--name" ]] && _gn="$_a"
    [[ "$_gp" == "--env-file" ]] && _gef="$_a"
    _gp="$_a"
  done
  if [[ -n "$_gn" ]]; then
    _gtok=0
    if [[ -n "${MOCK_GAK_TOKEN:-}" ]] && { env | grep -v '^MOCK_' | grep -cF >/dev/null -- "$MOCK_GAK_TOKEN" || [[ "$*" == *"$MOCK_GAK_TOKEN"* ]]; }; then _gtok=1; fi
    printf 'run:%s env_token=%s\n' "$_gn" "$_gtok" >> "$MOCK_GAK_LOG"
    if [[ -n "$_gef" && -f "$_gef" ]]; then cp "$_gef" "$(dirname "$MOCK_GAK_LOG")/envfile.$_gn"; fi
  fi
fi
if [[ "${1:-}" == "exec" && "$*" == *github-app-key-probe.mjs* ]]; then
  _gtok=0; _gkey=0; _giso=0
  if [[ -n "${MOCK_GAK_TOKEN:-}" ]] && { env | grep -v '^MOCK_' | grep -cF >/dev/null -- "$MOCK_GAK_TOKEN" || [[ "$*" == *"$MOCK_GAK_TOKEN"* ]]; }; then _gtok=1; fi
  if [[ -n "${MOCK_GAK_KEY_MARK:-}" && "$*" == *"$MOCK_GAK_KEY_MARK"* ]]; then _gkey=1; fi
  # shellcheck disable=SC2016
  if [[ "${3:-}" == /bin/sh && "${4:-}" == -c && "${5:-}" == *'exec /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin GITHUB_APP_ID="$GITHUB_APP_ID" GITHUB_APP_PRIVATE_KEY="$GITHUB_APP_PRIVATE_KEY" /usr/local/bin/node "$1"' ]]; then _giso=1; fi
  if [[ -n "${MOCK_GAK_LOG:-}" ]]; then printf 'probe:%s token=%s key_argv=%s isolated=%s\n' "${2:-}" "$_gtok" "$_gkey" "$_giso" >> "$MOCK_GAK_LOG"; fi
  if [[ "${MOCK_GAK_PLANTED_NODE:-}" == "1" && "$_giso" == 0 ]]; then printf 'github_app_key_probe=ok\n'; exit 0; fi
  if [[ -n "${MOCK_GAK_PROBE_OUT+x}" ]]; then
    printf '%s' "$MOCK_GAK_PROBE_OUT"
  else
    printf 'github_app_key_probe=ok\n'
  fi
  exit "${MOCK_GAK_PROBE_RC:-0}"
fi

# #2640 Guard 1 (workspace-isolation canary probe), BEFORE the mode case so it
# works in every mode and its output-captured exec emits no DOCKER_TRACE line —
# same reason the github-app-key-probe arm sits here (the probe's stdout is
# captured by ci-deploy.sh, so a trace marker would be swallowed anyway, but
# answering here keeps the argv/rc/stdout contract under the test's control).
# Matches the probe argv by the `vitest.canary.config.ts` token, records the raw
# argv (space-joined, like the #8016 Guard 2 recorder) to MOCK_CWI_LOG, answers
# MOCK_CWI_PROBE_OUT on stdout (default: a vitest pass summary) and MOCK_CWI_PROBE_ERR
# on stderr (default for rc 127: the docker "no such file" exec error the reason
# fold-in reads), and exits MOCK_CWI_PROBE_RC (default 0). The deploy-gate
# contract's dedicated arm, MOCK_DOCKER_EXEC_FAIL_CANARY_VITEST=1, forces rc 1
# (a vitest FAIL); rc 124/127 arm the host-timeout and vitest-absent verdicts.
if [[ "${1:-}" == "exec" && "$*" == *vitest.canary.config.ts* ]]; then
  if [[ -n "${MOCK_CWI_LOG:-}" ]]; then printf '%s\n' "$*" >> "$MOCK_CWI_LOG"; fi
  _cwi_rc="${MOCK_CWI_PROBE_RC:-0}"
  if [[ "${MOCK_DOCKER_EXEC_FAIL_CANARY_VITEST:-}" == "1" ]]; then _cwi_rc=1; fi
  if [[ -n "${MOCK_CWI_PROBE_ERR+x}" ]]; then
    printf '%s\n' "$MOCK_CWI_PROBE_ERR" >&2
  elif [[ "$_cwi_rc" == "127" ]]; then
    printf 'docker: Error response from daemon: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: exec: "/usr/local/bin/vitest": stat /usr/local/bin/vitest: no such file or directory: unknown\n' >&2
  fi
  if [[ -n "${MOCK_CWI_PROBE_OUT+x}" ]]; then
    printf '%s' "$MOCK_CWI_PROBE_OUT"
  else
    printf ' Test Files  1 passed (1)\n      Tests  6 passed (6)\n'
  fi
  exit "$_cwi_rc"
fi

# #10453 SDK Bash smoke (run_sdk_bash_smoke), BEFORE the mode case so it works in every mode. Two execs are answered here:
#   `exec <ctr> /bin/sh -c 'test -f "$1" || exit 66; printf %s "$HOME"' sh <probe>`  the ONE capped pre-exec (probe presence +
#                                                 container HOME): stdout MOCK_SMOKE_HOME (default /home/soleur), rc MOCK_SMOKE_HOME_RC.
#                                                 MOCK_SMOKE_PROBE_ABSENT=1 answers rc 66 (the in-container `test -f` miss), with the stderr
#                                                 line MOCK_SMOKE_ABSENT_ERR when that is set; MOCK_SMOKE_PREEXEC_RC=<n> answers that
#                                                 rc (124 models the host cap firing) with MOCK_SMOKE_ABSENT_ERR as stderr;
#                                                 MOCK_SMOKE_PREEXEC_HANG=<s> hangs (`exec /bin/sleep`: the PATH sleep is a no-op; exec so the real `timeout` kills it)
#   `exec ... node <probe>`                       the probe: stdout MOCK_SMOKE_OUT (default: a full-coverage pass line), stderr
#                                                 MOCK_SMOKE_ERR, exit MOCK_SMOKE_RC (default 0)
# Every one of them appends its raw argv (space-joined) to MOCK_SMOKE_LOG so a row can assert the target container, the
# envelope and the count. A second recorder, MOCK_EXEC_ALL_LOG, sees EVERY docker exec (to prove the live prod container is
# never exec'd by the smoke).
if [[ "${1:-}" == "exec" && "$*" == *"|| exit 66; printf %s"*sdk-bash-probe.mjs* ]]; then
  if [[ -n "${MOCK_SMOKE_LOG:-}" ]]; then printf '%s\n' "$*" >> "$MOCK_SMOKE_LOG"; fi
  if [[ -n "${MOCK_SMOKE_PREEXEC_HANG:-}" ]]; then exec /bin/sleep "$MOCK_SMOKE_PREEXEC_HANG"; fi
  if [[ -n "${MOCK_SMOKE_PREEXEC_RC:-}" ]]; then
    if [[ -n "${MOCK_SMOKE_ABSENT_ERR:-}" ]]; then printf '%s\n' "$MOCK_SMOKE_ABSENT_ERR" >&2; fi
    exit "$MOCK_SMOKE_PREEXEC_RC"
  fi
  if [[ "${MOCK_SMOKE_PROBE_ABSENT:-}" == "1" ]]; then
    if [[ -n "${MOCK_SMOKE_ABSENT_ERR:-}" ]]; then printf '%s\n' "$MOCK_SMOKE_ABSENT_ERR" >&2; fi
    exit 66
  fi
  printf '%s' "${MOCK_SMOKE_HOME-/home/soleur}"
  exit "${MOCK_SMOKE_HOME_RC:-0}"
fi
if [[ "${1:-}" == "exec" && "$*" == *"node /app/infra/lib/sdk-bash-probe.mjs"* ]]; then
  if [[ -n "${MOCK_SMOKE_LOG:-}" ]]; then printf '%s\n' "$*" >> "$MOCK_SMOKE_LOG"; fi
  if [[ -n "${MOCK_SMOKE_ERR+x}" ]]; then printf '%s\n' "$MOCK_SMOKE_ERR" >&2; fi
  if [[ -n "${MOCK_SMOKE_OUT+x}" ]]; then
    printf '%s\n' "$MOCK_SMOKE_OUT"
  else
    printf 'SDK_BASH_RESULT {"verdict":"pass","reason":"ok","coverage":"sdk_wrapper_shim_prodtuple"}\n'
  fi
  exit "${MOCK_SMOKE_RC:-0}"
fi

# #13311 KB semantic weight-free canary probe (run_kb_semantic_canary_probe), BEFORE the
# trace recorder so existing exact-order DOCKER_TRACE rows stay untouched.
# MOCK_KB_SEMANTIC_PROBE_OUT uses +x so an explicitly empty string ("") is preserved.
if [[ "${1:-}" == "exec" && "$*" == *kb-semantic-canary-probe.mjs* ]]; then
  if [[ "$*" == *"test -f"* ]]; then
    exit "${MOCK_KB_SEMANTIC_PROBE_ABSENT:-0}"
  fi
  if [[ -n "${MOCK_KB_SEMANTIC_PROBE_OUT+x}" ]]; then
    printf '%s\n' "$MOCK_KB_SEMANTIC_PROBE_OUT"
  else
    printf '{"verdict":"ok","files":5,"transformersResolved":true,"sqliteFts5":true,"rssMiB":12.4}\n'
  fi
  exit "${MOCK_KB_SEMANTIC_PROBE_RC:-0}"
fi

# #13365 worktrees/transcripts LUKS canary readyz probe (`docker exec soleur-web-platform-canary curl ... /internal/readyz`),
# BEFORE the trace recorder so existing exact-order DOCKER_TRACE rows stay untouched.
if [[ "${1:-}" == "exec" && "$*" == *"/internal/readyz"* ]]; then
  if [[ -n "${MOCK_WORKTREES_READYZ_LOG:-}" ]]; then printf '%s\n' "$*" >> "$MOCK_WORKTREES_READYZ_LOG"; fi
  if [[ -n "${MOCK_WORKTREES_READYZ_OUT+x}" ]]; then
    printf '%s\n' "$MOCK_WORKTREES_READYZ_OUT"
  else
    printf '{"ready":true,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":true,"worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":true}}\n200\n'
  fi
  exit "${MOCK_WORKTREES_READYZ_RC:-0}"
fi

# #5933 Item 4 image-verify handlers, BEFORE the mode case so they work in every
# mode and the app-run failure arming (canary/prod) cannot misfire on them.
#
# cosign verify runs as `docker run --rm <cosign-image> verify --offline ...` —
# detect the `verify` arg. Default: verify PASSES (exit 0). MOCK_COSIGN_VERIFY_FAIL
# simulates a signature failure (WARN mode must still NOT block the deploy).
if [[ "${1:-}" == "run" ]]; then
  for _a in "$@"; do
    if [[ "$_a" == "verify" ]]; then
      # #6005: capture the full cosign `docker run` argv + whether SENTRY_* were
      # already in the script env AT VERIFY TIME (proves the Phase-3 early Doppler
      # fetch ran before verify, so the WARN telemetry is not dark). ci-deploy.sh
      # discards the cosign container stdout (>/dev/null), so record to a file.
      if [[ -n "${MOCK_COSIGN_ARGS_FILE:-}" ]]; then
        printf 'COSIGN_VERIFY_ARGS:%s\n' "$*" >> "$MOCK_COSIGN_ARGS_FILE"
        printf 'SENTRY_AT_VERIFY:%s\n' "${SENTRY_INGEST_DOMAIN:-UNSET}" >> "$MOCK_COSIGN_ARGS_FILE"
        # #8036 1a: the docker config the CLI would resolve the implicit COSIGN_IMAGE pull's
        # credentials from, measured HERE (inside the mock, at verify time) because ci-deploy.sh
        # removes the anonymous dir the moment the run returns. An unset/empty DOCKER_CONFIG is
        # recorded as-is: the CLI then falls back to ~/.docker, which is exactly the regression.
        _dc="${DOCKER_CONFIG-}"
        printf 'DOCKER_CONFIG_AT_VERIFY:%s\n' "${DOCKER_CONFIG-UNSET}" >> "$MOCK_COSIGN_ARGS_FILE"
        _isdir=0; [[ -n "$_dc" && -d "$_dc" && ! -L "$_dc" ]] && _isdir=1
        _hascfg=0; [[ -n "$_dc" && -f "$_dc/config.json" ]] && _hascfg=1
        _empty=0; [[ "$_hascfg" == "1" && "$(cat "$_dc/config.json" 2>/dev/null)" == '{"auths":{},"credHelpers":{"ghcr.io":""}}' ]] && _empty=1
        printf 'ANON_CFG_AT_VERIFY:isdir=%s has_config_json=%s config_is_anon=%s auth_config_env=%s\n' \
          "$_isdir" "$_hascfg" "$_empty" "$([[ -n "${DOCKER_AUTH_CONFIG+x}" ]] && echo set || echo unset)" >> "$MOCK_COSIGN_ARGS_FILE"
        # T-1a-3: the canary is grepped for across EVERYTHING the CLI could read for the pull —
        # its config dir (or the ~/.docker fallback when DOCKER_CONFIG is empty) and
        # DOCKER_AUTH_CONFIG — never trusted to the mount argv's spelling.
        if [[ -n "${MOCK_COSIGN_CANARY:-}" ]]; then
          _seen=0
          _scan="${_dc:-${HOME:-/nonexistent}/.docker}"
          [[ -d "$_scan" ]] && grep -rqF -- "$MOCK_COSIGN_CANARY" "$_scan" 2>/dev/null && _seen=1
          [[ "${DOCKER_AUTH_CONFIG:-}" == *"$MOCK_COSIGN_CANARY"* ]] && _seen=1
          printf 'CANARY_VISIBLE_AT_VERIFY:%s\n' "$_seen" >> "$MOCK_COSIGN_ARGS_FILE"
        fi
      fi
      # #6129: count verify attempts, and simulate a daemon-side verifier-image PULL failure —
      # every time (MOCK_COSIGN_PULL_FAIL=always) or only on the first attempt (=once).
      if [[ -n "${MOCK_COSIGN_ATTEMPTS_FILE:-}" ]]; then echo x >> "$MOCK_COSIGN_ATTEMPTS_FILE"; fi
      if [[ "${MOCK_COSIGN_PULL_FAIL:-}" == "always" \
            || ( "${MOCK_COSIGN_PULL_FAIL:-}" == "once" && "$(wc -l < "${MOCK_COSIGN_ATTEMPTS_FILE:-/dev/null}" 2>/dev/null)" -le 1 ) ]]; then
        echo "docker: Error response from daemon: Get \"https://gcr.io/v2/\": dial tcp 142.250.0.1:443: i/o timeout" >&2
        exit 125
      fi
      if [[ "${MOCK_COSIGN_VERIFY_FAIL:-}" == "1" ]]; then
        echo "Error: no matching signatures found" >&2
        exit 1
      fi
      # #8609 (b) MOCK_COSIGN_IDENTITY_SIM=1: model the signature's Fulcio certificate and apply
      # the verify argv to it as cosign v3.1.1 does — the SAN (…/reusable-release.yml@<MOCK_COSIGN_SAN_REF>)
      # against --certificate-identity-regexp, and exact compares of the GitHub Workflow Ref
      # (MOCK_COSIGN_WF_REF) and Repository (MOCK_COSIGN_WF_REPO) extensions against their flags. An
      # absent flag checks nothing. Defaults: a release built from main of this repo.
      if [[ "${MOCK_COSIGN_IDENTITY_SIM:-}" == "1" ]]; then
        _cs_re=""; _cs_ref=""; _cs_repo=""
        for _b in "$@"; do
          case "$_b" in
            --certificate-identity-regexp=*) _cs_re="${_b#*=}" ;;
            --certificate-github-workflow-ref=*) _cs_ref="${_b#*=}" ;;
            --certificate-github-workflow-repository=*) _cs_repo="${_b#*=}" ;;
          esac
        done
        _cs_san="https://github.com/${MOCK_COSIGN_SAN_REPO:-jikig-ai/soleur}/.github/workflows/reusable-release.yml@${MOCK_COSIGN_SAN_REF:-refs/heads/main}"
        if [[ -n "$_cs_re" ]] && ! [[ "$_cs_san" =~ $_cs_re ]]; then
          echo "Error: none of the expected identities matched what was in the certificate" >&2; exit 1
        fi
        if [[ -n "$_cs_ref" && "$_cs_ref" != "${MOCK_COSIGN_WF_REF:-refs/heads/main}" ]]; then
          echo "Error: expected GitHub Workflow Ref not found in certificate" >&2; exit 1
        fi
        if [[ -n "$_cs_repo" && "$_cs_repo" != "${MOCK_COSIGN_WF_REPO:-jikig-ai/soleur}" ]]; then
          if [[ "${MOCK_COSIGN_V3_STDERR:-}" == "1" ]]; then
            echo "Error: no matching attestations: failed to verify certificate identity: no matching CertificateIdentity found, last error: expected GithubWorkflowRepository to be \"$_cs_repo\", got \"${MOCK_COSIGN_WF_REPO:-jikig-ai/soleur}\"" >&2; exit 1
          fi
          echo "Error: expected GitHub Workflow Repository not found in certificate" >&2; exit 1
        fi
      fi
      exit 0
    fi
  done
fi
# #6512: `docker inspect --format '{{.Image}}' soleur-web-platform` resolves the
# RUNNING container to its image ID — the key the local-cache reload tier reuses
# on a both-registries-fail same-version seccomp reload. Armed via
# MOCK_RUNNING_IMAGE_ID (empty by default ⇒ no running container ⇒ tier does NOT
# fire). Scoped to the `.Image` format so it never perturbs the RepoDigests inspect
# below or the inngest `.Config.Env` inspect.
if [[ "${1:-}" == "inspect" ]]; then
  for _a in "$@"; do
    if [[ "$_a" == *".Image"* && "$_a" != *"RepoDigests"* ]]; then
      printf '%s\n' "${MOCK_RUNNING_IMAGE_ID:-}"
      exit 0
    fi
  done
fi
# `docker inspect --format '{{index .RepoDigests 0}}' <img>` resolves the pulled
# tag to its immutable digest. Return a synthetic digest ref unless the test arms
# MOCK_INSPECT_NO_DIGEST (exercises the inspect_failed WARN fallback). Scoped to
# the RepoDigests format so the inngest-case `-f '{{range .Config.Env}}'` inspect
# is untouched.
if [[ "${1:-}" == "inspect" ]]; then
  for _a in "$@"; do
    if [[ "$_a" == *"RepoDigests"* ]]; then
      if [[ "${MOCK_INSPECT_NO_DIGEST:-}" == "1" ]]; then
        echo ""
      else
        # #6122: verify_image_signature now reads the FULL RepoDigests list (range) and
        # selects the entry for the pulled registry. In the zot-primary state the local
        # image carries BOTH a zot and a GHCR RepoDigest; emit both so the registry-scoped
        # grep can pick the right one (zot ⇒ --allow-insecure-registry; ghcr ⇒ not).
        _insp_arg="${*: -1}"
        _insp_org="jikig-ai"
        [[ "$_insp_arg" == *"/soleur-ai/"* ]] && _insp_org="soleur-ai"
        echo "ghcr.io/${_insp_org}/soleur-web-platform@sha256:0000000000000000000000000000000000000000000000000000000000000000"
        [[ "${MOCK_ZOT_CONFIGURED:-}" == "1" ]] && \
          echo "10.0.1.30:5000/${_insp_org}/soleur-web-platform@sha256:0000000000000000000000000000000000000000000000000000000000000000"
      fi
      exit 0
    fi
  done
fi

# §1A (#6090 recurrence): docker login handler. Records each authenticated-login
# attempt's USER (never the token) to MOCK_LOGIN_ARGS_FILE so a test can assert the
# ghcr_prelude re-fetch-on-FAILURE path retried with the Doppler credential. Fails the
# login iff the --password-stdin token equals MOCK_GHCR_LOGIN_FAIL_TOKEN (simulates a
# present-but-STALE baked GHCR token → registry 401), else succeeds. Runs BEFORE the
# mode case so it works in every mode; default (no fail-token armed) = login ok, matching
# the pre-existing fall-through behavior every legacy login relied on.
if [[ "${1:-}" == "login" ]]; then
  _lreg="${2:-}"; _luser=""; _stdin=0; _prev=""
  for _a in "$@"; do
    [[ "$_a" == "--password-stdin" ]] && _stdin=1
    [[ "$_prev" == "-u" ]] && _luser="$_a"
    _prev="$_a"
  done
  _ltok=""; [[ "$_stdin" == "1" ]] && _ltok="$_ltok_in"
  # RECORD THE REGISTRY, not only the user. The user alone cannot answer "did this deploy log in
  # to ghcr.io?", which is the single property #8036 1c exists to guarantee. Recorded as
  # `LOGIN:<registry>\tuser=<user>` so a row can anchor on `^LOGIN:ghcr\.io\t` exactly.
  [[ -n "${MOCK_LOGIN_ARGS_FILE:-}" ]] && printf 'LOGIN:%s\tuser=%s\n' "$_lreg" "$_luser" >> "$MOCK_LOGIN_ARGS_FILE"
  # #6497: fail the ZOT login with a caller-supplied stderr so a test can exercise each
  # login_class enum member. Registry-scoped (never ghcr.io) so arming it cannot
  # perturb the GHCR legs the #6400/#6090 tests assert on.
  # MOCK_ZOT_LOGIN_FAIL_STDOUT arms the H-B-stdout hypothesis (the error text went to STDOUT,
  # which the old code discarded) and lets the leak canary cover the stdout stream too. Armed
  # independently of _STDERR: `stderr_chars=0 stdout_chars>0` is a distinct, load-bearing state.
  # MOCK_ZOT_LOGIN_FAIL_RC also ARMS the failure on its own, and that is load-bearing rather than
  # a convenience: the third state of the AC4 split is `stderr_chars=0 stdout_chars=0` (H-B-nowhere
  # / H-D — a login that fails SILENTLY), which is by definition undriveable through either text
  # var. With the arm gated only on the two text vars, the one hypothesis whose whole signature is
  # "no text anywhere" could not be tested at all.
  if [[ -n "${MOCK_ZOT_LOGIN_FAIL_STDERR:-}${MOCK_ZOT_LOGIN_FAIL_STDOUT:-}${MOCK_ZOT_LOGIN_FAIL_RC:-}" && "$_lreg" == "10.0.1.30:5000" ]]; then
    [[ -n "${MOCK_ZOT_LOGIN_FAIL_STDERR:-}" ]] && printf '%s\n' "${MOCK_ZOT_LOGIN_FAIL_STDERR}" >&2
    [[ -n "${MOCK_ZOT_LOGIN_FAIL_STDOUT:-}" ]] && printf '%s\n' "${MOCK_ZOT_LOGIN_FAIL_STDOUT}"
    exit "${MOCK_ZOT_LOGIN_FAIL_RC:-1}"
  fi
  # #6497: the GHCR arm was ASYMMETRIC — caller-supplied stderr for zot, a HARDCODED
  # `denied: authentication required` for ghcr — so no test could drive a GHCR login into any
  # class but authn_rejected. Made symmetric, and registry-scoped to ghcr.io for exactly the
  # reason the zot arm is scoped to zot: arming it must not perturb the OTHER registry's legs.
  # _RC arms on its own here for the same reason it does on the zot arm above — and the symmetry
  # is itself the point: this arm's ASYMMETRY with its sibling is the defect that already had to
  # be fixed here once, so a new capability that lands on only one side re-opens that class.
  if [[ -n "${MOCK_GHCR_LOGIN_FAIL_STDERR:-}${MOCK_GHCR_LOGIN_FAIL_STDOUT:-}${MOCK_GHCR_LOGIN_FAIL_RC:-}" && "$_lreg" == "ghcr.io" ]]; then
    [[ -n "${MOCK_GHCR_LOGIN_FAIL_STDERR:-}" ]] && printf '%s\n' "${MOCK_GHCR_LOGIN_FAIL_STDERR}" >&2
    [[ -n "${MOCK_GHCR_LOGIN_FAIL_STDOUT:-}" ]] && printf '%s\n' "${MOCK_GHCR_LOGIN_FAIL_STDOUT}"
    exit "${MOCK_GHCR_LOGIN_FAIL_RC:-1}"
  fi
  if [[ -n "${MOCK_GHCR_LOGIN_FAIL_TOKEN:-}" && "$_ltok" == "${MOCK_GHCR_LOGIN_FAIL_TOKEN}" ]]; then
    echo "denied: authentication required" >&2
    exit 1
  fi
  exit 0
fi

# #8036 1c: `docker logout <registry>` — the sweep's removal verb. This handler REPRODUCES the
# real CLI's on-disk effect rather than exiting 0, because the sweep's entire observable is that
# the config file changed: a stub that only exits 0 puts the fixture seam ABOVE the code under
# test, and every mutation of the sweep's predicate would then pass. It resolves the same config
# the CLI does ($DOCKER_CONFIG/config.json, else ~/.docker/config.json), deletes `.auths[<reg>]`
# AND `.credHelpers[<reg>]` (the real verb clears both — which is the whole reason the plan chose
# `docker logout` over a hand-rolled `del(.auths…)`), and rewrites the document. Runs BEFORE the
# mode case so every mode gets it.
#
# ARGV FIDELITY (a fake that answers regardless of the request cannot observe the SUT querying the
# wrong thing): a `logout` with no registry operand, or with extra operands, is a shape the sweep
# must never emit — refuse it with 64 so the row reds on the call shape, not on the config content.
if [[ "${1:-}" == "logout" ]]; then
  if [[ "$#" -ne 2 || -z "${2:-}" || "${2:-}" == -* ]]; then
    printf 'MOCK docker logout: expected exactly one registry operand, got: %s\n' "$*" >&2
    exit 64
  fi
  _oreg="$2"
  [[ -n "${MOCK_LOGOUT_ARGS_FILE:-}" ]] && printf 'LOGOUT:%s\n' "$_oreg" >> "$MOCK_LOGOUT_ARGS_FILE"
  _ocfg="${DOCKER_CONFIG:-${HOME:-/nonexistent}/.docker}/config.json"
  if [[ ! -f "$_ocfg" ]] || ! command -v jq >/dev/null 2>&1; then
    printf 'Not logged in to %s\n' "$_oreg"
    exit 0
  fi
  # MODEL THE REAL VERB, NOT THE OUTCOME WE WANT. docker/cli `runLogout` decides `loggedIn` from
  # ConfigFile().AuthConfigs[reg] ALONE, then calls GetCredentialsStore(reg).Erase(reg):
  #   * no auths[reg]                      -> "Not logged in", exit 0, file untouched
  #   * auths[reg], no helper for reg      -> fileStore.Erase deletes auths[reg] ONLY
  #   * auths[reg] + credHelpers[reg]
  #     OR auths[reg] + global credsStore  -> nativeStore.Erase shells out to the HELPER; the
  #                                           config MAP IS NEVER MUTATED, so auths[reg] AND the
  #                                           helper key both survive. Exit 0 either way.
  # Measured on docker 29.7.2 (2026-09-23) across all four configs. The previous mock ran
  # `del(.auths[$r]) | del(.credHelpers[$r])` unconditionally — strictly MORE than the verb does —
  # so T-1c-2 graded the fixture instead of the sweep, and a helper-shaped host that the real verb
  # cannot clean read green. That is the defect class this branch's own learning file is named
  # after, so the mock is now the pessimistic model and `sweep_stale_registry_auth`'s jq rewrite
  # is what has to do the work.
  if ! jq -e --arg r "$_oreg" '(.auths[$r]) != null' "$_ocfg" >/dev/null 2>&1; then
    printf 'Not logged in to %s\n' "$_oreg"
    exit 0
  fi
  if jq -e --arg r "$_oreg" \
       '((.credHelpers[$r] | type == "string" and length > 0)
         or (.credsStore   | type == "string" and length > 0))' "$_ocfg" >/dev/null 2>&1; then
    # Helper-backed: the secret is erased out-of-band; config.json is left byte-identical.
    printf 'Removing login credentials for %s\n' "$_oreg"
    exit 0
  fi
  _otmp="$(mktemp)"
  if jq --arg r "$_oreg" 'del(.auths[$r])' "$_ocfg" > "$_otmp" 2>/dev/null; then
    cat "$_otmp" > "$_ocfg"
    rm -f "$_otmp"
    printf 'Removing login credentials for %s\n' "$_oreg"
    exit 0
  fi
  rm -f "$_otmp"
  printf 'Error: failed to rewrite %s\n' "$_ocfg" >&2
  exit 1
fi

# #6497: `docker --version` is read by _login_hatch to emit `docker_ver`. The host's docker is
# NOT pinned (cloud-init.yml:428 installs docker-ce unpinned) and NOT observable in telemetry,
# so the instrument makes the host self-report. A fixed version here keeps the field assertable;
# MOCK_DOCKER_VERSION_FAIL=1 drives the docker-absent path (the field must degrade to `unknown`,
# never abort). Handled BEFORE the mode case so every mode gets it.
if [[ "${1:-}" == "--version" ]]; then
  [[ "${MOCK_DOCKER_VERSION_FAIL:-}" == "1" ]] && exit 127
  echo "Docker version ${MOCK_DOCKER_VERSION:-29.4.3}, build 055a478"
  exit 0
fi

# #6122: capture docker pull targets (MOCK_PULL_ARGS_FILE) so a test can assert WHICH
# registry was pulled, and simulate a zot-only pull failure (MOCK_ZOT_PULL_FAIL) to
# exercise the atomic GHCR fallback. Runs BEFORE the mode case so it works in default
# AND trace mode; falls through on success so the mode case still emits its trace.
if [[ "${1:-}" == "pull" ]]; then
  _pref="${2:-}"
  [[ -n "${MOCK_PULL_ARGS_FILE:-}" ]] && printf 'PULL:%s\n' "$_pref" >> "$MOCK_PULL_ARGS_FILE"
  # #8036 1c: the bounded TRANSIENT retry loop moves from the (deleted) GHCR leg onto the zot
  # arm, so the zot arm needs the same countdown fixture its GHCR sibling has had since #6525 —
  # `MOCK_ZOT_PULL_FAIL=1` is always-fail and can only drive exhaustion, never recovery. Emitted
  # BEFORE the always-fail arm so a test can arm exactly one of the two. Same stderr string the
  # GHCR arm uses, so both are classified by the same `_pull_result_is_transient` regex.
  if [[ -n "${MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE:-}" && -f "${MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE}" \
        && "$_pref" == 10.0.1.30:5000/* ]]; then
    _ztn=$(cat "$MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE" 2>/dev/null || echo 0)
    if [[ "$_ztn" =~ ^[0-9]+$ ]] && (( _ztn > 0 )); then
      echo $(( _ztn - 1 )) > "$MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE"
      # The countdown value rides the stderr so a test can tell the FINAL attempt's text from the
      # FIRST one's. Without it every attempt emits identical bytes and T-1c-10's "reports the
      # final attempt's stderr" is unfalsifiable — a breadcrumb built from attempt 1 passes it.
      echo "read tcp 10.0.1.10:44444->10.0.1.30:5000: read: connection reset by peer (zot-attempt-remaining=${_ztn})" >&2
      exit 1
    fi
  fi
  # #8036 1c: the always-on transient and manifest arms, mirroring the GHCR pair the #6525 rows
  # used before the retry loop moved onto the zot arm. Emitted before the generic always-fail arm
  # so a test can pick exactly one class; the strings are the same ones the GHCR arm uses, so both
  # are classified by the same `_pull_result_is_transient` / manifest regexes.
  if [[ "${MOCK_ZOT_PULL_TRANSIENT_ALWAYS:-}" == "1" && "$_pref" == 10.0.1.30:5000/* ]]; then
    echo 'read tcp 10.0.1.10:44444->10.0.1.30:5000: read: connection reset by peer' >&2
    exit 1
  fi
  if [[ "${MOCK_ZOT_PULL_MANIFEST_ALWAYS:-}" == "1" && "$_pref" == 10.0.1.30:5000/* ]]; then
    echo "manifest unknown: manifest unknown" >&2
    exit 1
  fi
  if [[ "${MOCK_ZOT_PULL_FAIL:-}" == "1" && "$_pref" == 10.0.1.30:5000/* ]]; then
    # FR-C1: caller-suppliable stderr, mirroring the zot/ghcr LOGIN arms' symmetry above. The
    # historic hardcoded `manifest unknown` is a SINGLE short line, so it cannot drive either
    # property the zot arm's reason= tail has to hold (newline collapse, 400-byte bound) —
    # every fixture that exercises those has to be multi-line and over-long. Default unchanged
    # so the existing zot-fallback cases keep their exact stderr.
    printf '%s\n' "${MOCK_ZOT_PULL_FAIL_STDERR:-manifest unknown}" >&2
    exit 1
  fi
  # #6400: simulate a login-ok/pull-DENY GHCR credential so the pull-site recovery
  # (the GHCR auth leg, DELETED by #8036 1c) could be exercised. MOCK_GHCR_PULL_DENY_ALWAYS=1
  # denies every
  # GHCR pull (recovery-miss / fail-open scenario); MOCK_GHCR_PULL_DENY_COUNT_FILE holds
  # an integer countdown decremented per GHCR pull — deny while >0, then succeed (the
  # login-ok/pull-deny→recovered scenario: count=1 ⇒ first pull denies, retry succeeds).
  if [[ "$_pref" == ghcr.io/* ]]; then
    if [[ "${MOCK_GHCR_PULL_DENY_ALWAYS:-}" == "1" ]]; then
      echo "denied: requested access to the resource is denied" >&2
      exit 1
    fi
    if [[ -n "${MOCK_GHCR_PULL_DENY_COUNT_FILE:-}" && -f "${MOCK_GHCR_PULL_DENY_COUNT_FILE}" ]]; then
      _dn=$(cat "$MOCK_GHCR_PULL_DENY_COUNT_FILE" 2>/dev/null || echo 0)
      if [[ "$_dn" =~ ^[0-9]+$ ]] && (( _dn > 0 )); then
        echo $(( _dn - 1 )) > "$MOCK_GHCR_PULL_DENY_COUNT_FILE"
        echo "denied: requested access to the resource is denied" >&2
        exit 1
      fi
    fi
    # #6525: simulate a TRANSIENT/network GHCR pull failure so the bounded transient-retry
    # loop (now `_pull_with_transient_retry`, #8036 1c) can be exercised. TRANSIENT_COUNT_FILE
    # is an integer
    # countdown — emit a network-class stderr while >0 (decrement each GHCR pull), then fall
    # through (a lower arm, or success). TRANSIENT_ALWAYS=1 emits transient on every GHCR pull
    # (the exhaust scenario). MANIFEST_ALWAYS=1 emits a manifest-unknown stderr (the no-retry
    # regression guard; also, composed with a TRANSIENT_COUNT_FILE=1, the GAP-7 transient→manifest
    # tail). The transient stderr string mirrors the fleet-real shape used at T-5B-5c (:3568).
    _T6525_TRANSIENT='read tcp 10.0.1.10:44444->140.82.112.34:443: read: connection reset by peer'
    if [[ -n "${MOCK_GHCR_PULL_TRANSIENT_COUNT_FILE:-}" && -f "${MOCK_GHCR_PULL_TRANSIENT_COUNT_FILE}" ]]; then
      _tn=$(cat "$MOCK_GHCR_PULL_TRANSIENT_COUNT_FILE" 2>/dev/null || echo 0)
      if [[ "$_tn" =~ ^[0-9]+$ ]] && (( _tn > 0 )); then
        echo $(( _tn - 1 )) > "$MOCK_GHCR_PULL_TRANSIENT_COUNT_FILE"
        echo "$_T6525_TRANSIENT" >&2
        exit 1
      fi
    fi
    if [[ "${MOCK_GHCR_PULL_TRANSIENT_ALWAYS:-}" == "1" ]]; then
      echo "$_T6525_TRANSIENT" >&2
      exit 1
    fi
    if [[ "${MOCK_GHCR_PULL_MANIFEST_ALWAYS:-}" == "1" ]]; then
      echo "manifest unknown: manifest unknown" >&2
      exit 1
    fi
  fi
fi

# #6512: `docker image inspect …` on the running container's image. Two shapes:
#   (1) `docker image inspect --format '{{range .RepoTags}}…' <id>` — the same-version-reload
#       discriminator. Echoes a `<ref>:<MOCK_RUNNING_IMAGE_TAG>` RepoTag so the tier can confirm
#       the running image is the one being (re)deployed (TAG == running version). Unset ⇒ no tags.
#   (2) `docker image inspect <id>` — the presence probe (exit 0 iff <id> == MOCK_RUNNING_IMAGE_ID).
# `docker image prune -af` ($2=prune) falls through untouched.
if [[ "${1:-}" == "image" && "${2:-}" == "inspect" ]]; then
  for _a in "$@"; do
    if [[ "$_a" == *"RepoTags"* ]]; then
      [[ -n "${MOCK_RUNNING_IMAGE_TAG:-}" ]] && printf 'ghcr.io/jikig-ai/soleur-web-platform:%s\n' "${MOCK_RUNNING_IMAGE_TAG}"
      exit 0
    fi
  done
  if [[ -n "${MOCK_RUNNING_IMAGE_ID:-}" ]]; then
    for _a in "$@"; do
      [[ "$_a" == "${MOCK_RUNNING_IMAGE_ID}" ]] && exit 0
    done
  fi
  exit 1
fi

# #12910 T3/T3a: `docker inspect --type container --format '{{json .Config.Env}}' soleur-web-platform` —
# the sticky-key read of the RUNNING prod container's env, as a JSON array. Answered before the #6428
# image handler so that recorder still sees only image refs. STRICT: any other --format is refused
# (exit 64), so a template change in ci-deploy.sh cannot stay green against a mock that ignores it.
# Default: a running container with no SOLEUR_HOST_KEY (today's fleet), so every pre-existing row
# deploys unchanged; MOCK_RUNNING_HOST_KEY sets a key the running container had VERIFIED (with the
# matching private IP and roster entry).
if [[ "${1:-}" == "inspect" && "${2:-}" == "--type" && "${3:-}" == "container" && "${!#}" == "soleur-web-platform" ]]; then
  if [[ "$#" -ne 6 || "${4:-}" != "--format" || "${5:-}" != '{{json .Config.Env}}' ]]; then
    echo "MOCK_REFUSED: docker $*" >&2
    exit 64
  fi
  if [[ -n "${MOCK_RUNNING_HOST_KEY:-}" ]]; then
    printf '["PATH=/usr/local/bin:/usr/bin","SOLEUR_HOST_ROSTER={\\"%s\\":\\"10.0.1.11\\"}","SOLEUR_HOST_KEY=%s","SOLEUR_HOST_PRIVATE_IP=10.0.1.11"]\n' \
      "$MOCK_RUNNING_HOST_KEY" "$MOCK_RUNNING_HOST_KEY"
  else
    printf '["PATH=/usr/local/bin:/usr/bin"]\n'
  fi
  exit 0
fi

# #6428: `docker inspect --format '{{range .Config.Env}}…' <ref>` — the pre-swap freshness read of
# the web image's baked BUILD_VERSION. Answered BEFORE the mode case, like the verify handlers, so
# the trace-mode order rows do not gain an `inspect`. Scoped to non-inngest refs: the inngest
# branch's own `.Config.Env` inspect keeps falling through to the mode case exactly as before.
# Default BUILD_VERSION = the deploy tag without its `v` (a release-built image is self-consistent,
# which is the realistic default). MOCK_IMAGE_BUILD_VERSION overrides it; `${VAR+x}` so an
# explicitly EMPTY value means "the image has no BUILD_VERSION line". MOCK_IMAGE_INSPECT_FAIL=1
# fails the inspect. MOCK_FRESHNESS_INSPECT_FILE records the inspected ref (the LAST argument), so
# a row can assert the check read the verified digest and not the mutable tag.
if [[ "${1:-}" == "inspect" && "$*" == *".Config.Env"* && "$*" != *inngest* && ! ( "${MOCK_IL_CANARY:-}" == "1" && "$*" == *soleur-web-platform-canary* ) ]]; then
  [[ -n "${MOCK_FRESHNESS_INSPECT_FILE:-}" ]] && printf '%s\n' "${!#}" >> "$MOCK_FRESHNESS_INSPECT_FILE"
  if [[ "${MOCK_IMAGE_INSPECT_FAIL:-}" == "1" ]]; then
    printf 'Error: No such object: %s\n' "${!#}" >&2
    exit 1
  fi
  if [[ -n "${MOCK_IMAGE_BUILD_VERSION+x}" ]]; then
    _bv="$MOCK_IMAGE_BUILD_VERSION"
  else
    _bv="${SSH_ORIGINAL_COMMAND##* }"; _bv="${_bv#v}"
  fi
  printf 'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\n'
  # MOCK_IMAGE_ENV_EXTRA: extra env lines printed BEFORE BUILD_VERSION (a decoy such as
  # X_BUILD_VERSION=… kills a parse that matches the key as a substring instead of the whole key).
  [[ -n "${MOCK_IMAGE_ENV_EXTRA:-}" ]] && printf '%s\n' "$MOCK_IMAGE_ENV_EXTRA"
  [[ -n "$_bv" ]] && printf 'BUILD_VERSION=%s\n' "$_bv"
  printf 'BUILD_SHA=0000000000000000000000000000000000000000\n'
  exit 0
fi

# #8743: the plugin-mount seed — `docker run --rm --name soleur-plugin-seed -u 0
# --entrypoint /bin/sh -v <PLUGIN_MOUNT_DIR>:/plugin-mount -e SEED_TAG=<tag> <ref> -c <script>`.
# Answered BEFORE the mode case so the recorder + failure arm work in EVERY
# mode; keyed on the container-side mount target (`:/plugin-mount`), which no
# other docker run in the script carries. Falls through on success so trace
# mode still emits its DOCKER_TRACE:run marker for the ordering rows.
#   MOCK_SEED_ARGV_LOG          append the seed run's raw argv, one space-joined
#                               line — the `-u 0` / `--entrypoint /bin/sh` /
#                               `-v <dir>:/plugin-mount` assertions read it.
#   MOCK_DOCKER_SEED_RUN_FAIL=1 exit 1 — drives the plugin_seed_copy_failed abort.
if [[ "${1:-}" == "run" && "$*" == *":/plugin-mount"* ]]; then
  if [[ -n "${MOCK_SEED_ARGV_LOG:-}" ]]; then printf '%s\n' "$*" >> "$MOCK_SEED_ARGV_LOG"; fi
  if [[ "${MOCK_DOCKER_SEED_RUN_FAIL:-}" == "1" ]]; then
    # Emit the trace marker BEFORE failing — the run DID happen; a failure row
    # that omits it would let a reorder read as "seed never ran".
    [[ "${MOCK_DOCKER_MODE:-}" == "trace" ]] && echo "DOCKER_TRACE:run"
    echo "docker: seed container exited non-zero (mock)" >&2
    exit 1
  fi
fi

# #12857 (#13227): the cron plugin-mount readiness gate is ONE `docker exec soleur-web-platform-canary /bin/sh -c '<checks>'`
# whose script names the in-container plugin root; no other exec in the script carries that path. Answered BEFORE the mode
# case so the recorder and the rc arm work in every mode. The gate's exec IS part of the canary's exact-order trace, so when
# the rc arm answers it still emits DOCKER_TRACE:exec in trace mode; unarmed, it falls through (trace: the marker, rc 0).
#   MOCK_PLUGIN_MOUNT_LOG  append the gate exec's raw argv, one space-joined line (target container + check script rows).
#   MOCK_PLUGIN_MOUNT_RC   the in-container check's exit code (ci-deploy.sh: 11 manifest missing, 12 seed incomplete, 13 writable).
if [[ "${1:-}" == "exec" && "$*" == *"/app/shared/plugins/soleur"* ]]; then
  if [[ -n "${MOCK_PLUGIN_MOUNT_LOG:-}" ]]; then printf '%s\n' "$*" >> "$MOCK_PLUGIN_MOUNT_LOG"; fi
  if [[ -n "${MOCK_PLUGIN_MOUNT_RC:-}" ]]; then
    [[ "${MOCK_DOCKER_MODE:-}" == "trace" ]] && echo "DOCKER_TRACE:exec"
    exit "$MOCK_PLUGIN_MOUNT_RC"
  fi
fi
#   MOCK_DOCKER_STOPRM_LOG append every `docker stop` / `docker rm` argv, one space-joined line, so a row can pin WHICH
#                          container a stop/rm hit (the trace records only the verb). Falls through: the mode case answers.
if [[ ( "${1:-}" == "stop" || "${1:-}" == "rm" ) && -n "${MOCK_DOCKER_STOPRM_LOG:-}" ]]; then
  printf '%s\n' "$*" >> "$MOCK_DOCKER_STOPRM_LOG"
fi

case "$mode" in
  trace)
    # `ps` is read by the ADR-027 pre-run assertion; the script greps stdout
    # for the container name, so the DOCKER_TRACE marker must not appear on
    # stdout for ps calls. Route the trace to stderr and emit name only when
    # explicitly armed.
    if [[ "${1:-}" == "ps" ]]; then
      echo "DOCKER_TRACE:ps" >&2
      if [[ "${MOCK_DOCKER_PS_PROD_RUNNING:-}" == "1" ]]; then
        echo "soleur-web-platform"
      fi
      exit 0
    fi
    echo "DOCKER_TRACE:$1"
    if [[ "${1:-}" == "pull" ]] && [[ "${MOCK_DOCKER_PULL_FAIL:-}" == "1" ]]; then
      exit 1
    fi
    if [[ "${1:-}" == "run" ]]; then
      for arg in "$@"; do
        if [[ "$arg" == *"-canary" ]] && [[ "${MOCK_DOCKER_RUN_FAIL_CANARY:-}" == "1" ]]; then
          exit 1
        fi
      done
      for arg in "$@"; do
        if [[ "$arg" == "soleur-web-platform" ]] && [[ "${MOCK_DOCKER_RUN_FAIL_PROD:-}" == "1" ]]; then
          exit 1
        fi
      done
      echo "abc123"
    fi
    exit 0
    ;;
  apparmor-trace)
    if [[ "${1:-}" == "run" ]]; then
      echo "DOCKER_RUN_ARGS:$*"
      # The #8743 plugin-mount seed is a root helper run, not an app start: it never enters the app-start log the
      # #10136 rows count (canary + prod), exactly as the apparmor rows above exclude it from DOCKER_RUN_ARGS.
      if [[ -n "${MOCK_IL_RUN_LOG:-}" && "$*" != *":/plugin-mount"* ]]; then
        printf '%s\n' "$*" >> "$MOCK_IL_RUN_LOG"
        # The run's EFFECTIVE env, kept beside the run log as <log>.eff<N> (N = the run's line number): the --env-file content
        # as Docker reads it, approximated for ASCII whitespace only (real Docker also trims a no-break space and a BOM: the resolver suite's L1 row and
        # docker-evidence.md cover those) (blank and comment lines dropped, leading whitespace trimmed, a bare-name line dropped - an
        # approximation of "unset in the CLI environment"), then the -e pairs in order. Docker keeps BOTH entries when a key
        # is in the env-file and on a -e flag (Config.Env is not de-duplicated), which a -e-only mock could never show.
        _il_n="$(grep -c '^' "$MOCK_IL_RUN_LOG" || true)"
        _il_ef=""; _il_prev=""
        for _il_a in "$@"; do [[ "$_il_prev" == "--env-file" ]] && _il_ef="$_il_a"; _il_prev="$_il_a"; done
        {
          if [[ -n "$_il_ef" && -r "$_il_ef" ]]; then
            LC_ALL=C sed -e 's/^[[:space:]]*//' "$_il_ef" | LC_ALL=C grep -a -v -e '^#' -e '^$' | LC_ALL=C grep -a '=' || true
          fi
          _il_prev=""
          for _il_a in "$@"; do [[ "$_il_prev" == "-e" ]] && printf '%s\n' "$_il_a"; _il_prev="$_il_a"; done
        } > "${MOCK_IL_RUN_LOG}.eff${_il_n}"
      fi
      echo "abc123"
    fi
    # #10136 (MOCK_IL_CANARY=1): answer the Inngest-link canary layer like docker would. `inspect` reports the CANARY run's
    # effective env (the env-file lines, then the -e pairs, exactly as Docker does - a key in both appears twice) followed by
    # MOCK_IL_INSPECT_EXTRA; MOCK_IL_INSPECT_FAIL=1 makes the daemon call fail with no output. The two in-container node
    # scripts print MOCK_IL_POS / MOCK_IL_NEG. Every other exec keeps the trace line.
    if [[ "${MOCK_IL_CANARY:-}" == "1" && "${1:-}" == "inspect" && "$*" == *".Config.Env"* && "$*" == *soleur-web-platform-canary* ]]; then
      [[ "${MOCK_IL_INSPECT_FAIL:-}" == "1" ]] && exit 1
      _il_cn="$(grep -nF -- '--name soleur-web-platform-canary ' "${MOCK_IL_RUN_LOG:?}" | head -1 | cut -d: -f1)"
      {
        [[ -n "$_il_cn" && -r "${MOCK_IL_RUN_LOG}.eff${_il_cn}" ]] && cat "${MOCK_IL_RUN_LOG}.eff${_il_cn}"
        [[ -n "${MOCK_IL_INSPECT_EXTRA:-}" ]] && printf '%s\n' "$MOCK_IL_INSPECT_EXTRA"
        true
      } | tee "${MOCK_IL_RUN_LOG}.inspect"
      exit 0
    fi
    if [[ "${MOCK_IL_CANARY:-}" == "1" && "${1:-}" == "exec" && "$*" == *"inngest_link_canary"* ]]; then
      if [[ "$*" == *"env -u NODE_EXTRA_CA_CERTS"* ]]; then
        printf '%s\n' "${MOCK_IL_NEG-inngest_link_canary_neg=verify_error}"
      else
        printf '%s\n' "${MOCK_IL_POS-inngest_link_canary health=ok events=ok send=ok registry=ok}"
      fi
      exit 0
    fi
    if [[ "${1:-}" == "exec" ]]; then
      echo "DOCKER_EXEC_ARGS:$*"
    fi
    exit 0
    ;;
  bwrap-trace)
    if [[ "${1:-}" == "run" ]]; then echo "abc123"; fi
    if [[ "${1:-}" == "exec" ]]; then
      echo "DOCKER_EXEC:$*"
      for arg in "$@"; do
        if [[ "$arg" == *"bwrap"* ]]; then
          echo "BWRAP_CANARY_CHECK"
          exit 0
        fi
      done
    fi
    exit 0
    ;;
  bwrap-fail)
    if [[ "${1:-}" == "run" ]]; then echo "abc123"; fi
    # #8016: answer the probe's own `docker inspect -f '{{.State.Status}}'`. Without this
    # the mock fell through to a bare `exit 0` with no output, so cstate=unknown satisfied
    # EVERY scenario and the field was decorative -- deleting its capture left the suite green.
    if [[ "${1:-}" == "inspect" ]]; then
      for arg in "$@"; do
        if [[ "$arg" == *"State.Status"* ]]; then
          printf '%s\n' "${MOCK_BWRAP_CSTATE-unknown}"
          exit 0
        fi
      done
    fi
    if [[ "${1:-}" == "exec" ]]; then
      for arg in "$@"; do
        if [[ "$arg" == *"bwrap"* ]]; then
          # #8016: parameterised so one mode drives every probe shape the contract
          # permits. `${VAR-default}` uses NO colon on purpose: an explicitly EMPTY
          # MOCK_BWRAP_FAIL_STDERR must mean "the probe said nothing", which the
          # `${VAR:-default}` form would silently overwrite with the default text.
          # That silent shape is the one both production occurrences actually had.
          if [[ -n "${MOCK_BWRAP_FAIL_SLEEP:-}" ]]; then
            # /bin/sleep directly: create_mock_sleep installs a no-op `sleep` on PATH,
            # which would swallow the duration this scenario exists to measure.
            /bin/sleep "$MOCK_BWRAP_FAIL_SLEEP"
          fi
          printf '%s' "${MOCK_BWRAP_FAIL_STDERR-bwrap: No permissions to create new namespace}" >&2
          # rc is parameterised too: rc=0 with stderr is the pass-with-chatter shape,
          # which is the common case and the early signal before the next rollback.
          exit "${MOCK_BWRAP_FAIL_RC-1}"
        fi
      done
    fi
    exit 0
    ;;
  default|*)
    if [[ "${1:-}" == "run" ]]; then
      for arg in "$@"; do
        if [[ "$arg" == *"-canary" ]] && [[ "${MOCK_DOCKER_RUN_FAIL_CANARY:-}" == "1" ]]; then
          exit 1
        fi
      done
      echo "abc123"
    fi
    if [[ "${1:-}" == "exec" ]]; then
      exit 0
    fi
    if [[ "${1:-}" == "ps" ]]; then
      # ADR-027 pre-run assertion mock — emit the leftover prod container name
      # only when the test explicitly arms this mode.
      if [[ "${MOCK_DOCKER_PS_PROD_RUNNING:-}" == "1" ]]; then
        echo "soleur-web-platform"
      fi
      exit 0
    fi
    exit 0
    ;;
esac
MOCK
  chmod +x "$1/docker"
}

# Unified curl mock. Behavior selected at runtime via env vars:
#   MOCK_CURL_CANARY_FAIL=1     /health probe fails (existing rollback path)
#   MOCK_CURL_LOGIN_5XX=1       /login returns 503 (canary rejects the swap)
#   MOCK_CURL_DASH_5XX=1        /dashboard returns 503
#   MOCK_CURL_DASH_ERROR_BODY=1 /dashboard returns 200 but body contains the
#                               error.tsx sentinel string
#   MOCK_CURL_LOGIN_EMPTY=1     /login returns 200 with empty body
#   MOCK_IL_SELFGATE_PROFILE=<name>[@rc]  the Inngest https self-gate (8443/health) prints that profile of the shared curl
#                               write-out table (test-fixtures/curl-w-profiles.sh); default ok200, an unknown name exits 99
create_curl_mock() {
  # the absolute fixture and sentinel paths are baked in at creation (the heredoc below is quoted); the mock exits 98 when the source fails
  { printf '#!/bin/bash\nCURLW_FIXTURE=%q\nCURL_W_SENTINEL=%q\n' "$CURLW_FIXTURE" "$CURL_W_SENTINEL"; cat << 'MOCK'
ARGS=("$@")
URL=""
OUTPUT_FILE=""
WANT_HTTP_CODE=0
WFMT=""
for ((i=0; i<${#ARGS[@]}; i++)); do
  case "${ARGS[$i]}" in
    -o) OUTPUT_FILE="${ARGS[$((i+1))]}" ;;
    -w)
      WFMT="${ARGS[$((i+1))]}"
      if [[ "${ARGS[$((i+1))]}" == *"http_code"* ]]; then WANT_HTTP_CODE=1; fi
      ;;
    http*) URL="${ARGS[$i]}" ;;
  esac
done

# #6400: capture Sentry store POST bodies so a test can assert the emitted event
# shape (op tag, level, recovery_stage) for pull_failure_event / pull_auth_recovery_event.
# The ci-deploy Sentry POST is `curl … -X POST https://…/store/ … -d "$payload"`.
if [[ "$URL" == *"/store/"* && -n "${MOCK_SENTRY_CAPTURE_FILE:-}" ]]; then
  _pl=""
  for ((j=0; j<${#ARGS[@]}; j++)); do
    [[ "${ARGS[$j]}" == "-d" ]] && _pl="${ARGS[$((j+1))]}"
  done
  printf '%s\n' "$_pl" >> "$MOCK_SENTRY_CAPTURE_FILE"
  exit 0
fi

# Legacy /health failure path used by existing rollback tests.
if [[ "${MOCK_CURL_CANARY_FAIL:-}" == "1" ]] && [[ "$URL" == *"localhost:3001/health"* ]]; then
  exit 1
fi

write_body() {
  if [[ -n "$OUTPUT_FILE" ]]; then printf '%s' "$1" > "$OUTPUT_FILE"; else printf '%s' "$1"; fi
}

# Per-route mock behavior. Order matters: 8288 must match before generic /health
# because the canary loop's curl -sf for /health does NOT pass -w.
case "$URL" in
  *"8288/v0/gql"*)
    # Cron-plan registry probe (#4650 AC9, #5520). Must match before 8288/health
    # so the substring routes here. Default: a function WITH a cron trigger
    # (healthy plan). Overrides simulate the two H9 failure modes.
    if [[ "${MOCK_CURL_INNGEST_FUNCTIONS_FAIL:-}" == "1" ]]; then
      exit 1
    fi
    if [[ "${MOCK_CURL_INNGEST_FUNCTIONS_NOCRON:-}" == "1" ]]; then
      # H9b: registered but cron de-planned — only the event trigger survives.
      write_body '{"data":{"functions":[{"slug":"soleur-runtime-cron-community-monitor","triggers":[{"type":"EVENT","value":"cron/community-monitor.manual-trigger"}]}]}}'
      exit 0
    fi
    write_body '{"data":{"functions":[{"slug":"soleur-runtime-cron-community-monitor","triggers":[{"type":"CRON","value":"0 8 * * *"},{"type":"EVENT","value":"cron/community-monitor.manual-trigger"}]}]}}'
    exit 0
    ;;
  *"8288/health"*)
    # Counter-driven serve schedule (#6178 quiesce pessimism): serve 200 ONLY on the
    # probe numbers in MOCK_CURL_INNGEST_HEALTH_SERVE_ON (csv), fail otherwise. Lets a
    # test drive "fail on probe 1, serve on probe 2" to prove the quiesce verify keeps
    # probing (all-probes-must-fail) instead of early-returning quiesced on probe 1.
    if [[ -n "${MOCK_CURL_INNGEST_HEALTH_COUNTER:-}" ]]; then
      _n=$(cat "$MOCK_CURL_INNGEST_HEALTH_COUNTER" 2>/dev/null || echo 0); _n=$((_n + 1))
      printf '%s' "$_n" > "$MOCK_CURL_INNGEST_HEALTH_COUNTER"
      if [[ ",${MOCK_CURL_INNGEST_HEALTH_SERVE_ON:-}," == *",$_n,"* ]]; then
        write_body '{"status":200,"message":"OK"}'; exit 0
      fi
      exit 1
    fi
    if [[ "${MOCK_CURL_INNGEST_HEALTH_FAIL:-}" == "1" ]]; then
      exit 1
    fi
    # Stateful systemctl (opt-in): once the mock `stop` has run, the scheduler no longer serves.
    if [[ "${MOCK_SYSTEMCTL_STATEFUL:-}" == "1" && -e "$(dirname "$0")/stopped" ]]; then
      exit 1
    fi
    write_body '{"status":200,"message":"OK"}'
    exit 0
    ;;
  *"8443/health"*)
    # #10934: the Inngest https self-gate (`curl --cacert <candidate> -w '<four variables>' https://10.0.1.40:8443/health`). Must match
    # before the generic /health route. The profile (and its exit code) come from the shared measured table, interpreted against the
    # -w string the script actually passed (an unmodelled variable exits 99 and drops the sentinel: it is never answered as a 200).
    # shellcheck disable=SC1090
    source "${CURL_W_PROFILES_FILE:-$CURLW_FIXTURE}" || exit 98
    curlw_print "${MOCK_IL_SELFGATE_PROFILE:-ok200}" "$WFMT"
    exit $?
    ;;
  *"/internal/metrics"*)
    # #13769: loopback /internal/metrics read by pqc_runtime_probe. Default returns
    # settled X25519MLKEM768 on attempt 1 so normal deploy tests incur zero sleep calls.
    if [[ -n "${MOCK_CURL_INTERNAL_METRICS_RC:-}" && "${MOCK_CURL_INTERNAL_METRICS_RC}" != "0" ]]; then
      exit "${MOCK_CURL_INTERNAL_METRICS_RC}"
    fi
    if [[ -n "${MOCK_CURL_INTERNAL_METRICS_OUT+x}" ]]; then
      write_body "$MOCK_CURL_INTERNAL_METRICS_OUT"
    else
      write_body '{"openssl":"3.5.9","origin_tls_kex_cap":"X25519MLKEM768"}'
    fi
    if [[ "$WANT_HTTP_CODE" == "1" ]]; then echo "200"; fi
    exit 0
    ;;
  *"/health"*)
    write_body "OK"
    if [[ "$WANT_HTTP_CODE" == "1" ]]; then echo "200"; fi
    exit 0
    ;;
  *"/login"*)
    if [[ "${MOCK_CURL_LOGIN_5XX:-}" == "1" ]]; then
      write_body ""
      if [[ "$WANT_HTTP_CODE" == "1" ]]; then echo "503"; fi
      exit 0
    fi
    if [[ "${MOCK_CURL_LOGIN_EMPTY:-}" == "1" ]]; then
      write_body ""
      if [[ "$WANT_HTTP_CODE" == "1" ]]; then echo "200"; fi
      exit 0
    fi
    write_body "<html><body>Sign in</body></html>"
    if [[ "$WANT_HTTP_CODE" == "1" ]]; then echo "200"; fi
    exit 0
    ;;
  *"/dashboard"*)
    if [[ "${MOCK_CURL_DASH_5XX:-}" == "1" ]]; then
      write_body ""
      if [[ "$WANT_HTTP_CODE" == "1" ]]; then echo "503"; fi
      exit 0
    fi
    if [[ "${MOCK_CURL_DASH_ERROR_BODY:-}" == "1" ]]; then
      # Structured marker from `components/error-boundary-view.tsx`. Replaces
      # the brittle copy-string sentinel — `data-error-boundary=` survives copy
      # edits and digest-populated renders.
      write_body '<html><body><div data-error-boundary="dashboard"><h2>Something went wrong</h2></div></body></html>'
      if [[ "$WANT_HTTP_CODE" == "1" ]]; then echo "200"; fi
      exit 0
    fi
    # Default: middleware-redirected unauthenticated request.
    write_body ""
    if [[ "$WANT_HTTP_CODE" == "1" ]]; then echo "307"; fi
    exit 0
    ;;
  *"/metadata/hostname"*)
    # #12910: MOCK_METADATA_HOSTNAME answers the hostname read (resolve_host_key); unset falls through
    # to the legacy "OK" body below, which maps to no key (name_unmapped), as every pre-#12910 row expects.
    if [[ -n "${MOCK_METADATA_HOSTNAME:-}" ]]; then write_body "$MOCK_METADATA_HOSTNAME"; exit 0; fi
    ;;
  *"https://"*":9443/hooks/deploy-peer"*)
    # #8743: the fan-out POST target. 202 = the peer ACCEPTED the trigger (the
    # contract fan_out_to_peers reads). MOCK_CURL_DEPLOY_PEER_CODE overrides for
    # the degraded arm (e.g. 500 → ok_peer_fanout_degraded).
    # #14081 PR 2a: only the TLS :9443 URL reaches this arm (a revert to http://<peer>:9000 falls through to the
    # generic 200 below, so every 202-dependent row goes red). The argv is appended to MOCK_CURL_PEER_LOG.
    printf '%s\n' "$*" >> "${MOCK_CURL_PEER_LOG:-/dev/null}"
    if [[ "$WANT_HTTP_CODE" == "1" ]]; then printf '%s' "${MOCK_CURL_DEPLOY_PEER_CODE:-202}"; fi
    exit 0
    ;;
esac

# Fallback for unmatched URLs (legacy callers without an URL arg).
if [[ "$WANT_HTTP_CODE" == "1" ]]; then echo "200"; exit 0; fi
write_body "OK"
exit 0
MOCK
  } > "$1/curl"
  chmod +x "$1/curl"
}

# Layer 3 mock — passes by default; honors MOCK_LAYER3_FAIL=1 to simulate a
# malformed inlined JWT in the canary bundle.
create_mock_layer3() {
  cat > "$1/canary-bundle-claim-check.sh" << 'MOCK'
#!/bin/bash
if [[ "${MOCK_LAYER3_FAIL:-}" == "1" ]]; then
  echo "canary-bundle-claim-check: simulated bad JWT" >&2
  exit 1
fi
exit 0
MOCK
  chmod +x "$1/canary-bundle-claim-check.sh"
}

# Shared mock scaffold: creates all common mock binaries in $MOCK_DIR.
# Docker/curl behavior is driven by MOCK_DOCKER_MODE / MOCK_CURL_MODE env vars
# (see factory docs above). Specialized overrides are rare after consolidation.
# No-op `sleep` mock. #6525 added it as an opt-in; #6665 INVERTED the default — create_base_mocks
# now installs it for EVERY test unless MOCK_SLEEP_REAL=1. Measured removal: the CI step went from
# 399-409s to 22-25s (~94%); locally 8m57s → 3m40-4m46s (~53-59%, the gap being process-spawn cost
# this mock does not touch). An opt-in gate means every test written afterwards silently re-pays
# that, which is how the timeout-minutes bump loop (#6649 → #6650 → #6665) started.
# (An earlier draft of this comment said "~78% of wall clock was spent sleeping", derived as
# wall − (user+sys). That subtraction also absorbs I/O wait and scheduling delay, so it is not a
# measurement of sleep; the before/after numbers above are.) The exclusion set is empty at merge: the tests the #6525 comment
# called out as timing-sensitive ("lease/lock/drain") already opt out through a DIFFERENT seam —
# they pin CRON_DRAIN_POLL=0 / QUIESCE_PROBE_INTERVAL=0 — so they never paid real sleep anyway.
#
# The inverted default rests on three properties. Each is stated with the mechanism that actually
# enforces it — ADR-139's point is that a green must be EARNED, and two of these were prose-only
# in the first draft of this PR, attributed to a backstop that structurally cannot cover them:
#
#   (1) create_mock_seq prints only "1", so a `for i in $(seq 1 N)` loop in ci-deploy.sh runs a
#       SINGLE iteration — EXCEPT in run_quiesce_pessimism, which deliberately `rm -f`s the seq
#       mock to exercise the real multi-count loop. That exception is why this is stated as "the
#       mock still collapses" rather than "every loop runs once": the invariant is a property of
#       the MOCK, not of the suite, and one runner opts out of it on purpose.
#       ENFORCED BY: the seq-mock output pin (search "seq mock still collapses"). NOT by the cap —
#       these loops are DATA-gated (`seq 1 N`, N ≤ 10), so a real `seq` yields ≤10 iterations per
#       loop and ~40 sleep invocations across the whole script: bounded, and a fraction of the
#       cap, which would therefore never fire for this class. (Real `sleep` PACED these loops; it
#       never bounded them. Calling it a "brake" was wrong.)
#   (2) The PATH shadow is bypassed only by an ABSOLUTE PATH. Measured, not assumed:
#       `command sleep`, `exec sleep` and `env sleep` all still resolve through PATH and DO hit
#       the mock; only `/bin/sleep`, `/usr/bin/sleep`, `/usr/local/bin/sleep` etc. escape it and
#       pay real wall clock. (An earlier draft of this comment listed `command`/`exec` as escapes
#       and had a guard forbidding them — that would have banned two harmless forms while missing
#       any absolute path outside /bin and /usr/bin.)
#       ENFORCED BY: the sleep-bypass source pin (search "no absolute-path sleep").
#       NOT by the cap — a call that never reaches the mock cannot be counted by it.
#   (3) No loop whose exit is WALL-CLOCK-gated may spin freely. This is the class the cap does
#       guard, and it is not hypothetical: `while cron_in_flight` (ci-deploy.sh:2603) breaks on
#       `waited >= CRON_DRAIN_TIMEOUT`, default 4200 (ci-deploy.sh:257). Under a no-op `sleep`
#       that is a 70-minute 100%-CPU spin that no `timeout-minutes` bounds usefully. The cap turns
#       it into a fast abort naming its own cause, via $MOCK_SLEEP_CAP_MARKER (the mock's stderr
#       alone is NOT enough — 18 call sites discard it; see the marker's own comment above).
#       Today's tests are data-bounded (the docker `pgrep` mock's countdown, and CRON_DRAIN_TIMEOUT
#       pinned to 0 in the timeout test), so the cap is a guard against future reachability.
create_mock_sleep() {
  cat > "$1/sleep" << 'MOCK'
#!/bin/bash
# Record the requested duration when MOCK_SLEEP_LOG is set. This is the only
# observation channel for the backoff schedule VALUES — a pull-COUNT assertion
# cannot distinguish "2 4" from "9 9", so without this the prod default schedule
# is mutable while green.
# Precedent: nic-wait-gate.test.sh › the `sleep` stub + its "budget" assertions —
# structurally identical (a PATH-mock sleep BINARY appending "$1" to a log, then
# asserted on both call count and argument values). Deliberately NOT the `rec()`
# recorder in workspaces-luks-harness.sh › the stub block: that one is a shell
# FUNCTION inside an already-stubbed subshell, which that file's own comment is
# careful to say is a different mechanism. The log var keeps this file's MOCK_
# prefix (cf. MOCK_PULL_ARGS_FILE, MOCK_SENTRY_CAPTURE_FILE) rather than
# nic-wait's bare SLEEP_LOG.
if [[ -n "${MOCK_SLEEP_LOG:-}" ]]; then printf '%s\n' "${1:-}" >> "$MOCK_SLEEP_LOG"; fi
# Invocation cap. Scoped per mock dir (every runner takes a fresh `mktemp -d`, so
# this counts one run_deploy, not the whole suite). Real deploy paths sleep well
# under 50 times per run; a loop whose exit is time-gated rather than data-gated
# hot-spins under a no-op `sleep` and reaches 500 in milliseconds — so this turns
# a would-be hang-until-timeout-minutes into a fast, named, countable failure.
_cap="${MOCK_SLEEP_MAX_CALLS:-500}"
# `$0` is the absolute path the kernel used to exec this mock (execve pathname, not argv[0]), so
# the counter lands beside the mock in $MOCK_DIR and is scoped to ONE run_deploy — every runner
# takes a fresh `mktemp -d`. Do not "simplify" to a bare `sleep.calls`: that would be $PWD-relative
# and would leak counts across runners. `$(<file)` is a bash builtin — no fork, on the hottest
# mock in the suite.
_cf="$0.calls"
# Braces are load-bearing: for a simple command that is ONLY an assignment, bash expands the
# right-hand side BEFORE applying the redirection, so a bare `_n=$(<"$_cf") 2>/dev/null` still
# prints "No such file or directory" on the first call of every run_deploy — into a 2>&1-captured
# runner log. The braced group applies the redirect to the expansion.
{ _n=$(<"$_cf"); } 2>/dev/null || _n=0
[[ "$_n" =~ ^[0-9]+$ ]] || _n=0
_n=$((_n + 1))
# Fail loud if the counter cannot be persisted: a silently-failing write pins _n at 1 forever, the
# cap never fires, and the hang it exists to prevent happens with no diagnostic at all.
if ! echo "$_n" > "$_cf"; then
  echo "MOCK_SLEEP_COUNTER_UNWRITABLE: cannot write ${_cf} — the invocation cap is inoperative." >&2
  exit 1
fi
if (( _n > _cap )); then
  # Report ONCE. Past the cap every subsequent call would otherwise flood a 2>&1-captured runner
  # log; today all 15 sleep sites propagate failure under `set -euo pipefail`, but a future
  # `sleep … || true` would turn an unguarded print into an unbounded flood.
  if (( _n == _cap + 1 )); then
    _msg="MOCK_SLEEP_CAP_EXCEEDED: no-op sleep invoked ${_n} times (cap=${_cap}) — a wall-clock-gated loop in ci-deploy.sh is hot-spinning under the mock. See create_mock_sleep in ci-deploy.test.sh."
    echo "$_msg" >&2
    # stderr alone is swallowed at 18 call sites (`>/dev/null 2>&1`) and $MOCK_DIR is removed by
    # run_deploy's EXIT trap, so this marker OUTSIDE $MOCK_DIR is what makes the failure named.
    if [[ -n "${MOCK_SLEEP_CAP_MARKER:-}" ]]; then
      printf '%s\n' "$_msg" >> "$MOCK_SLEEP_CAP_MARKER"
    fi
  fi
  exit 1
fi
exit 0
MOCK
  chmod +x "$1/sleep"
}

create_base_mocks() {
  local mock_dir="$1"
  # #8036 1c: ZOT IS ARMED BY DEFAULT, and the flip is a consequence of the change rather than a
  # convenience. Before 1c a zot-dark deploy fell through to GHCR, so "no zot" was a working
  # deploy and the suite's default mode could leave zot unconfigured. After 1c there is no second
  # registry: ZOT_ACTIVE=0 is terminal (local-cache rescue, else image_pull_failed). A harness
  # whose default mode is zot-dark therefore models a state in which NO deploy can succeed, and
  # every row that merely needs "a deploy ran" would assert against the failure path.
  #
  # Opt out with MOCK_ZOT_DARK=1 for the rows that are ABOUT the dark gate. Callers that already
  # export MOCK_ZOT_CONFIGURED (run_deploy_zot) are unaffected: the default only fills an unset
  # value, so an explicit 0 or 1 from a caller still wins.
  if [[ "${MOCK_ZOT_DARK:-}" == "1" ]]; then
    export MOCK_ZOT_CONFIGURED=0
  elif [[ -z "${MOCK_ZOT_CONFIGURED:-}" ]]; then
    export MOCK_ZOT_CONFIGURED=1
  fi
  create_mock_logger "$mock_dir"
  create_mock_getent "$mock_dir"
  create_mock_kernlog "$mock_dir"
  create_docker_mock "$mock_dir"
  create_curl_mock "$mock_dir"
  create_mock_sudo "$mock_dir"
  create_mock_chown "$mock_dir"
  create_mock_findmnt "$mock_dir"
  create_mock_seq "$mock_dir"
  if [[ -z "${WORKTREE_HOST_ROOT:-}" ]]; then export WORKTREE_HOST_ROOT="$mock_dir/worktrees"; fi
  # #10479: `ss -ltnH 'sport = :443'` (the host :443 pre-swap check). The default reports nothing listening, so a runner that
  # really has something on :443 cannot redden every deploy row. MOCK_SS_443=1 reports a listener; MOCK_SS_FAIL=1 fails the call.
  cat > "$mock_dir/ss" << 'MOCK'
#!/bin/bash
if [[ "${MOCK_SS_FAIL:-}" == "1" ]]; then exit 1; fi
if [[ "${MOCK_SS_443:-}" == "1" ]]; then printf 'LISTEN 0 4096 0.0.0.0:443 0.0.0.0:*\n'; fi
exit 0
MOCK
  chmod +x "$mock_dir/ss"
  # #10453 (F4 follow-up): MOCK_OD_FAIL=1 makes `od` produce nothing (the smoke's nonce source), so the "no weak nonce" row can
  # reach the fallback. Installed ONLY on request: every other row keeps the real `od`.
  if [[ "${MOCK_OD_FAIL:-}" == "1" ]]; then printf '#!/bin/bash\nexit 1\n' > "$mock_dir/od"; chmod +x "$mock_dir/od"; fi
  # #10453 review (A9): MOCK_MV_FAIL_DEST=<path> makes a `mv` whose DESTINATION is exactly that path fail (every other mv runs the
  # real one), so a row can reach "the ledger write failed but a previous record exists" - something an unwritable directory cannot
  # model, because the same permission that blocks the write blocks the cleanup. Installed ONLY on request.
  if [[ -n "${MOCK_MV_FAIL_DEST:-}" ]]; then
    cat > "$mock_dir/mv" << 'MOCK'
#!/bin/bash
for _last in "$@"; do :; done
if [[ "$_last" == "${MOCK_MV_FAIL_DEST:-}" ]]; then exit 1; fi
exec "$(command -p -v mv)" "$@"
MOCK
    chmod +x "$mock_dir/mv"
  fi
  # #10136: the env-file scrub writes its temp file as "<env-file>.scrub.XXXXXX". MOCK_SCRUB_MKTEMP_FAIL=1 makes ONLY that template fail
  # (the overlay's ".gak." template and every state-file template run the real mktemp), so a row can reach "the scrub could not
  # write". Installed on every run: a pass-through that execs the real binary.
  cat > "$mock_dir/mktemp" << 'MOCK'
#!/bin/bash
if [[ "${MOCK_SCRUB_MKTEMP_FAIL:-}" == "1" && "$*" == *".scrub."* ]]; then exit 1; fi
exec "$(command -p -v mktemp)" "$@"
MOCK
  chmod +x "$mock_dir/mktemp"
  create_mock_flock "$mock_dir"
  create_mock_systemctl "$mock_dir"
  create_mock_df "$mock_dir"
  create_mock_doppler "$mock_dir"
  create_mock_layer3 "$mock_dir"
  create_mock_rearm "$mock_dir"
  # #6921 D1b: the quiesce handler captures an ACTIVE scheduler's reminders through
  # INNGEST_REARM_CMD before it stops it. Exported by DEFAULT (deepen C4b) — AC-Q6 (unit active)
  # now reaches the capture, and without this seam it would exec the real
  # /usr/local/bin/inngest-rearm-reminders.sh and read quiesce_capture_failed.
  export INNGEST_REARM_CMD="$mock_dir/inngest-rearm-reminders.sh"
  # #8077 review: the quiesce marker, the persisted capture and the boot id are host paths
  # (/var/lib/inngest, /proc). Every runner pins them inside its own mock dir unless the caller
  # already did (run_inngest_row pins them OUTSIDE it, so a row can read them after the run) — a
  # test must never read or write the runner host's /var/lib/inngest.
  if [[ -z "${INNGEST_QUIESCE_MARKER:-}" ]]; then export INNGEST_QUIESCE_MARKER="$mock_dir/quiesced-by-op"; fi
  if [[ -z "${INNGEST_CUTOVER_CAPTURE_FILE:-}" ]]; then export INNGEST_CUTOVER_CAPTURE_FILE="$mock_dir/cutover-capture.json"; fi
  if [[ -z "${INNGEST_BOOT_ID_FILE:-}" ]]; then
    printf '%s\n' "00000000-0000-4000-8000-000000000000" > "$1/boot_id"
    export INNGEST_BOOT_ID_FILE="$mock_dir/boot_id"
  fi
  # `if` (not `[[ … ]] && …`): create_base_mocks runs under `set -euo pipefail`, where a bare
  # `[[ false ]] && cmd` statement exits non-zero and aborts the whole suite.
  # #6665: installed by DEFAULT. MOCK_SLEEP_REAL=1 is the opt-out for a test that genuinely needs
  # real wall clock; no test sets it today, and it is the knob that keeps Scenario T2 (full suite
  # under real sleeps ⇒ wall clock back at baseline) able to attribute the speedup to this mock
  # rather than to an accidental skip.
  # `|| -n MOCK_SLEEP_LOG`: the recorder is the ONLY observation channel for the backoff schedule
  # VALUES, and it lives inside this mock — so a test that asks to record must get the mock even
  # under a suite-wide opt-out. Without this, `MOCK_SLEEP_REAL=1` yields an empty log and the
  # reading test fails on a missing channel rather than on a real regression (measured: 183/184).
  # Enforced HERE rather than by each test saving/unsetting/restoring the opt-out, so the next
  # test to set MOCK_SLEEP_LOG cannot silently re-open the hole.
  if [[ "${MOCK_SLEEP_REAL:-}" != "1" || -n "${MOCK_SLEEP_LOG:-}" ]]; then create_mock_sleep "$mock_dir"; fi
}

# Parse .reason and .exit_code out of a ci-deploy.state JSON file.
# Prefers jq; falls back to grep/sed so tests run without jq installed.
# Usage: read_state_reason_and_exit <state_file> <reason_var> <exit_var>
read_state_reason_and_exit() {
  local state_file="$1"
  local reason_var="$2"
  local exit_var="$3"
  local _reason _exit
  if command -v jq >/dev/null 2>&1; then
    _reason=$(jq -r '.reason // ""' "$state_file" 2>/dev/null || echo "<jq_parse_error>")
    _exit=$(jq -r '.exit_code // ""' "$state_file" 2>/dev/null || echo "<jq_parse_error>")
  else
    _reason=$(grep -oE '"reason":"[^"]*"' "$state_file" | sed 's/.*:"\(.*\)"/\1/') || true
    _exit=$(grep -oE '"exit_code":-?[0-9]+' "$state_file" | sed 's/.*://') || true
  fi
  printf -v "$reason_var" '%s' "$_reason"
  printf -v "$exit_var" '%s' "$_exit"
}

run_deploy() {
  # Run ci-deploy.sh in a subshell with SSH_ORIGINAL_COMMAND set.
  # Mock out docker, curl, logger, chown, flock so the script only tests validation logic.
  local cmd="${1:-}"
  (
    export SSH_ORIGINAL_COMMAND="$cmd"
    MOCK_DIR=$(mktemp -d)
    trap 'rm -rf "$MOCK_DIR"' EXIT
    # Redirect the plugin-seed bind-mount under MOCK_DIR so the seed block can
    # mkdir/find/cp/sentinel-write without needing /mnt/data on the runner.
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"

    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    # #5669: keep the cron-drain lease + state writes off /mnt/data and /var/run
    # on the runner unless the caller pinned them (drain tests do).
    if [[ -z "${CRON_DEPLOY_LEASE_FILE:-}" ]]; then
      export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    fi
    if [[ -z "${CRON_DRAIN_STATE_FILE:-}" ]]; then
      export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    fi
    # CI_DEPLOY_STATE defaults to a per-run temp path unless the caller already set one.
    if [[ -z "${CI_DEPLOY_STATE:-}" ]]; then
      export CI_DEPLOY_STATE="$MOCK_DIR/ci-deploy.state"
    fi
    create_base_mocks "$MOCK_DIR"
    # #12167 PR-E: MOCK_IP_ADDR_OUT (set, even empty) puts an `ip` mock first on PATH that prints it verbatim for every call, so
    # resolve_proxy_bind and the self-IP filters see a known `ip -4 -o addr show`. Unset = the runner's real `ip`, as before.
    if [[ -n "${MOCK_IP_ADDR_OUT+x}" ]]; then
      printf '#!/bin/bash\nprintf "%%s\\n" "$MOCK_IP_ADDR_OUT"\n' > "$MOCK_DIR/ip"
      chmod +x "$MOCK_DIR/ip"
    fi

    # #12167 PR-E: `sysctl -n net.ipv4.ip_nonlocal_bind` is read before the prod `docker run` (the relay publish degrades to loopback unless it is
    # exactly 1). The mock is ALWAYS installed so no deploy depends on the runner's real sysctl: stdout MOCK_SYSCTL_OUT (default 0, the
    # realistic pre-sysctl host), exit MOCK_SYSCTL_RC (default 0); any other sysctl call is a silent no-op. Each read is recorded in
    # MOCK_RELAY_SEQ_LOG as `sysctl`.
    printf '%s\n' '#!/bin/bash' \
      'if [[ "${1:-}" == "-n" && "${2:-}" == "net.ipv4.ip_nonlocal_bind" ]]; then' \
      '  [[ -n "${MOCK_RELAY_SEQ_LOG:-}" ]] && printf "sysctl\n" >> "$MOCK_RELAY_SEQ_LOG"' \
      '  printf "%s" "${MOCK_SYSCTL_OUT-0}"; exit "${MOCK_SYSCTL_RC:-0}"' \
      'fi' 'exit 0' > "$MOCK_DIR/sysctl"
    chmod +x "$MOCK_DIR/sysctl"

    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" 2>&1
  )
}

assert_exit() {
  local description="$1"
  local expected_exit="$2"
  local cmd="${3:-}"

  TOTAL=$((TOTAL + 1))

  local output
  local actual_exit
  output=$(run_deploy "$cmd" 2>&1) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq "$expected_exit" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (expected exit $expected_exit, got $actual_exit)"
    echo "        output: $output"
  fi
}

assert_exit_contains() {
  local description="$1"
  local expected_exit="$2"
  local expected_text="$3"
  local cmd="${4:-}"

  TOTAL=$((TOTAL + 1))

  local output
  local actual_exit
  output=$(run_deploy "$cmd" 2>&1) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq "$expected_exit" ]] && printf '%s\n' "$output" | grep -cF "$expected_text" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (expected exit $expected_exit with '$expected_text')"
    echo "        actual exit: $actual_exit"
    echo "        output: $output"
  fi
}

run_deploy_traced() {
  # Like run_deploy but docker mock prints DOCKER_TRACE:<subcommand> markers to stdout.
  # Supports MOCK_DOCKER_PULL_FAIL, MOCK_DOCKER_RUN_FAIL_CANARY,
  # MOCK_DOCKER_RUN_FAIL_PROD, and MOCK_CURL_CANARY_FAIL env vars.
  local cmd="${1:-}"
  (
    export SSH_ORIGINAL_COMMAND="$cmd"
    MOCK_DIR=$(mktemp -d)
    trap 'rm -rf "$MOCK_DIR"' EXIT
    # Redirect the plugin-seed bind-mount under MOCK_DIR so the seed block can
    # mkdir/find/cp/sentinel-write without needing /mnt/data on the runner.
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"

    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    # #5669: keep the cron-drain lease + state writes off /mnt/data and /var/run
    # on the runner unless the caller pinned them (drain tests do).
    if [[ -z "${CRON_DEPLOY_LEASE_FILE:-}" ]]; then
      export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    fi
    if [[ -z "${CRON_DRAIN_STATE_FILE:-}" ]]; then
      export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    fi
    if [[ -z "${CI_DEPLOY_STATE:-}" ]]; then
      export CI_DEPLOY_STATE="$MOCK_DIR/ci-deploy.state"
    fi
    export MOCK_DOCKER_MODE="trace"
    create_base_mocks "$MOCK_DIR"

    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" 2>&1
  )
}

# --- Helpers used by more than one ci-deploy suite (moved from fragments 02, 03 and 05, #13062) ---

# Helper: run deploy with Doppler-specific environment controls.
# MOCK_DOPPLER_MISSING=1  -> doppler binary not in PATH
# MOCK_DOPPLER_TOKEN=""   -> DOPPLER_TOKEN unset
# MOCK_DOPPLER_FAIL=1     -> doppler secrets download fails
run_deploy_doppler() {
  local cmd="${1:-}"
  (
    export SSH_ORIGINAL_COMMAND="$cmd"
    MOCK_DIR=$(mktemp -d)
    trap 'rm -rf "$MOCK_DIR"' EXIT
    # Redirect the plugin-seed bind-mount under MOCK_DIR so the seed block can
    # mkdir/find/cp/sentinel-write without needing /mnt/data on the runner.
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"

    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    # #5669: keep the cron-drain lease + state writes off /mnt/data and /var/run
    # on the runner unless the caller pinned them (drain tests do).
    if [[ -z "${CRON_DEPLOY_LEASE_FILE:-}" ]]; then
      export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    fi
    if [[ -z "${CRON_DRAIN_STATE_FILE:-}" ]]; then
      export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    fi
    create_base_mocks "$MOCK_DIR"

    # Effective tool PATH: mocks first, then standard system dirs.
    local effective_path="$MOCK_DIR:$TEST_PATH_BASE"

    # Override: doppler mock with MOCK_DOPPLER_MISSING/MOCK_DOPPLER_FAIL support
    if [[ "${MOCK_DOPPLER_MISSING:-}" == "1" ]]; then
      rm -f "$MOCK_DIR/doppler"
      # ci-deploy.sh gates on `command -v doppler`. Removing the MOCK_DIR mock is
      # NOT enough on hosts that ALSO ship a system-wide doppler in a TEST_PATH_BASE
      # dir (e.g. /usr/bin/doppler on many dev boxes — NOT the CI runner): it leaks
      # past the removed mock, the real binary runs against the fake token, and the
      # "not installed" branch is never exercised (false FAIL, local-only). When we
      # detect such a leak, mirror the base dirs into a farm WITHOUT doppler so the
      # negative path is reachable everywhere. No-op on CI (no system doppler).
      if PATH="$TEST_PATH_BASE" command -v doppler >/dev/null 2>&1; then
        local _farm="$MOCK_DIR/nodoppler-bin"; mkdir -p "$_farm"
        local _d _f _b _oldifs="$IFS"; IFS=:
        for _d in $TEST_PATH_BASE; do
          [[ -d "$_d" ]] || continue
          for _f in "$_d"/*; do
            _b="${_f##*/}"
            [[ "$_b" == doppler ]] && continue
            [[ -e "$_farm/$_b" ]] || ln -s "$_f" "$_farm/$_b" 2>/dev/null || true
          done
        done
        IFS="$_oldifs"
        effective_path="$MOCK_DIR:$_farm"
      fi
    elif [[ "${MOCK_DOPPLER_DOWNLOAD_FAIL:-}" == "1" ]]; then
      # #8036 1c: fail ONLY `secrets download`, leaving `secrets get` working.
      #
      # MOCK_DOPPLER_FAIL below replaces the whole binary, so it also kills `secrets get` — and
      # after 1c that means the zot gate cannot read its URL or credential, ZOT_ACTIVE stays 0,
      # and with no GHCR fallback the deploy dies at the PULL. `resolve_env_file` is then never
      # reached and its three fail-closed error messages become untestable through a full deploy.
      # This mode keeps the gate working so the rows that are ABOUT resolve_env_file still drive
      # the code they name. The stderr text is unchanged, so the message assertions are untouched.
      cat > "$MOCK_DIR/doppler" << 'MOCK'
#!/bin/bash
if [[ "${1:-}" == "secrets" && "${2:-}" == "download" ]]; then
  echo "Doppler Error: mkdir /home/deploy/.doppler: read-only file system" >&2
  exit 1
fi
if [[ "${1:-}" == "secrets" && "${2:-}" == "get" ]]; then
  [[ -n "${MOCK_DOPPLER_GET_LOG:-}" ]] && printf '%s\n' "${3:-}" >> "$MOCK_DOPPLER_GET_LOG"
  case "${3:-}" in
    ZOT_REGISTRY_URL) echo "10.0.1.30:5000" ;;
    *) echo "mock-${3}" ;;
  esac
  exit 0
fi
exit 0
MOCK
      chmod +x "$MOCK_DIR/doppler"
    elif [[ "${MOCK_DOPPLER_FAIL:-}" == "1" ]]; then
      cat > "$MOCK_DIR/doppler" << 'MOCK'
#!/bin/bash
echo "Doppler Error: mkdir /home/deploy/.doppler: read-only file system" >&2
exit 1
MOCK
      chmod +x "$MOCK_DIR/doppler"
    fi

    # Set DOPPLER_TOKEN unless explicitly empty
    if [[ "${MOCK_DOPPLER_TOKEN_UNSET:-}" != "1" ]]; then
      export DOPPLER_TOKEN="dp.st.prd.mock-token"
    else
      unset DOPPLER_TOKEN
    fi

    # MOCK_DIR mocks win over system tools; for MOCK_DOPPLER_MISSING on a host with
    # a system doppler, effective_path is a doppler-free farm (see above).
    export PATH="$effective_path"
    bash "$DEPLOY_SCRIPT" 2>&1
  )
}

# The canonical fixture-dir assertion, byte-equal to the definition in
# plugins/soleur/test/test-helpers.sh (copied, not sourced: that file also defines counters this
# suite owns itself). plugins/soleur/test/fixture-dir-operand-assert.test.sh compares every copy
# against that one — edit there, then re-sync here. The #8036 capture helpers below write into a
# caller-supplied dir and call it first, so a relative or empty workdir aborts instead of writing.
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

# assert_state_contains: runs deploy, then parses the state file written by ci-deploy.sh.
# Validates .exit_code and .reason via jq (falls back to grep if jq unavailable).
# Signature: assert_state_contains <description> <expected_reason> <expected_exit_code> [<cmd>] [<extra_env>] [<runner>]
#   <runner> defaults to run_deploy_traced. Pass run_deploy_doppler for scenarios
#   that need the restricted PATH + configurable doppler mock (doppler_* reasons).
assert_state_contains() {
  local description="$1"
  local expected_reason="$2"
  local expected_exit_code="$3"
  # Use ${4-default} (no colon) so an explicitly empty "" for cmd is preserved
  # -- needed to exercise the command_missing branch.
  local cmd="${4-deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0}"
  local extra_env="${5:-}"
  local runner="${6:-run_deploy_traced}"

  TOTAL=$((TOTAL + 1))

  # State file lives outside the per-run MOCK_DIR so we can read it after the subshell cleans up.
  local state_dir
  state_dir=$(mktemp -d)
  local state_file="$state_dir/ci-deploy.state"

  local output actual_exit
  output=$(
    eval "$extra_env"
    export CI_DEPLOY_STATE="$state_file"
    "$runner" "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local actual_reason actual_exit_code
  if [[ ! -f "$state_file" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (state file was never written)"
    echo "        output: $output"
    rm -rf "$state_dir"
    return
  fi

  read_state_reason_and_exit "$state_file" actual_reason actual_exit_code

  if [[ "$actual_reason" == "$expected_reason" ]] && [[ "$actual_exit_code" == "$expected_exit_code" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description (reason=$actual_reason exit_code=$actual_exit_code script_exit=$actual_exit)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description"
    echo "        expected: reason=$expected_reason exit_code=$expected_exit_code"
    echo "        actual:   reason=$actual_reason exit_code=$actual_exit_code"
    echo "        state:    $(cat "$state_file")"
    echo "        output:   $output"
  fi

  rm -rf "$state_dir"
}

# base64 of `canaryuser-7f3a:canarytok-9c1e`, a synthesized user and token (#8036 1b and 1c rows, in 05 and 06).
GCFG_AUTH_CANARY="Y2FuYXJ5dXNlci03ZjNhOmNhbmFyeXRvay05YzFl"

echo "=== ci-deploy.sh tests ==="
echo ""

